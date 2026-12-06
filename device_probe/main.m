#import <UIKit/UIKit.h>
#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <CoreTelephony/CTCarrier.h>
#import <AdSupport/AdSupport.h>
#import <WebKit/WebKit.h>
#import <SystemConfiguration/CaptiveNetwork.h>
#include <sys/utsname.h>
#include <sys/sysctl.h>
#include <ifaddrs.h>
#include <arpa/inet.h>
#include <net/if.h>
#include <dlfcn.h>

typedef CFTypeRef (*MGCopyAnswerFn)(CFStringRef);

static NSString *mgAnswer(NSString *key) {
    static MGCopyAnswerFn fn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *h = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
        if (h) fn = (MGCopyAnswerFn)dlsym(h, "MGCopyAnswer");
    });
    if (!fn) return @"(no MGCopyAnswer)";
    CFTypeRef ref = fn((__bridge CFStringRef)key);
    if (!ref) return @"(nil)";
    id obj = CFBridgingRelease(ref);
    if ([obj isKindOfClass:[NSString class]]) return (NSString *)obj;
    return [NSString stringWithFormat:@"%@", obj];
}

static NSString *sysctlString(const char *name) {
    size_t sz = 0;
    if (sysctlbyname(name, NULL, &sz, NULL, 0) != 0 || sz == 0) return @"(err)";
    char *buf = (char *)calloc(1, sz + 1);
    if (!buf) return @"(err)";
    NSString *res = @"(err)";
    if (sysctlbyname(name, buf, &sz, NULL, 0) == 0) {
        res = [NSString stringWithUTF8String:buf] ?: @"(err)";
    }
    free(buf);
    return res;
}

static long long sysctlInt64(const char *name) {
    int64_t v = 0;
    size_t sz = sizeof(v);
    if (sysctlbyname(name, &v, &sz, NULL, 0) == 0) return (long long)v;
    int32_t v32 = 0;
    sz = sizeof(v32);
    if (sysctlbyname(name, &v32, &sz, NULL, 0) == 0) return (long long)v32;
    return -1;
}

static long long sysctlBootTime(void) {
    struct timeval bt = {0};
    size_t sz = sizeof(bt);
    int mib[2] = {CTL_KERN, KERN_BOOTTIME};
    if (sysctl(mib, 2, &bt, &sz, NULL, 0) == 0) return (long long)bt.tv_sec;
    return -1;
}

static NSDictionary *getNetInterfacesInfo(void) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    struct ifaddrs *ifas = NULL;
    if (getifaddrs(&ifas) == 0 && ifas) {
        for (struct ifaddrs *ifa = ifas; ifa; ifa = ifa->ifa_next) {
            if (!ifa->ifa_addr || !ifa->ifa_name) continue;
            NSString *ifn = [NSString stringWithUTF8String:ifa->ifa_name];
            if (ifa->ifa_addr->sa_family == AF_INET) {
                if ([ifn isEqualToString:@"en0"] || [ifn isEqualToString:@"pdp_ip0"]) {
                    char ip[INET_ADDRSTRLEN] = {0}, mask[INET_ADDRSTRLEN] = {0};
                    inet_ntop(AF_INET, &((struct sockaddr_in *)ifa->ifa_addr)->sin_addr, ip, sizeof(ip));
                    if (ifa->ifa_netmask) inet_ntop(AF_INET, &((struct sockaddr_in *)ifa->ifa_netmask)->sin_addr, mask, sizeof(mask));
                    if (!out[@"ipv4"]) out[@"ipv4"] = [NSString stringWithUTF8String:ip];
                    if (!out[@"mask"]) out[@"mask"] = [NSString stringWithUTF8String:mask];
                }
            } else if (ifa->ifa_addr->sa_family == AF_INET6) {
                char ip6[INET6_ADDRSTRLEN] = {0};
                inet_ntop(AF_INET6, &((struct sockaddr_in6 *)ifa->ifa_addr)->sin6_addr, ip6, sizeof(ip6));
                if ([ifn isEqualToString:@"en0"] && !out[@"ipv6"]) out[@"ipv6"] = [NSString stringWithUTF8String:ip6];
                if ([ifn isEqualToString:@"awdl0"] && !out[@"awdl6"]) out[@"awdl6"] = [NSString stringWithUTF8String:ip6];
            }
        }
        freeifaddrs(ifas);
    }
    CFArrayRef ifs = CNCopySupportedInterfaces();
    if (ifs) {
        for (NSString *ifn in (__bridge NSArray *)ifs) {
            CFDictionaryRef info = CNCopyCurrentNetworkInfo((__bridge CFStringRef)ifn);
            if (info) {
                NSDictionary *d = (__bridge_transfer NSDictionary *)info;
                if (d[@"SSID"]) out[@"ssid"] = d[@"SSID"];
                if (d[@"BSSID"]) out[@"bssid"] = d[@"BSSID"];
            }
        }
        CFRelease(ifs);
    }
    return out;
}

@interface ProbeViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, WKNavigationDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *rows;
@property (nonatomic, strong) WKWebView *hiddenWebView;
@property (nonatomic, copy) NSString *webUA;
@property (nonatomic, copy) NSString *webGLInfo;
@end

@implementation ProbeViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"DeviceProbe";
    self.view.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.12 alpha:1.0];
    self.rows = [NSMutableArray array];
    self.webUA = @"(loading...)";
    self.webGLInfo = @"(loading...)";

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Copy" style:UIBarButtonItemStylePlain target:self action:@selector(onCopy)];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Re-check" style:UIBarButtonItemStylePlain target:self action:@selector(runProbe)];

    self.summaryLabel = [[UILabel alloc] init];
    self.summaryLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.summaryLabel.numberOfLines = 0;
    self.summaryLabel.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightBold];
    self.summaryLabel.textColor = [UIColor whiteColor];
    self.summaryLabel.backgroundColor = [UIColor colorWithRed:0.10 green:0.14 blue:0.20 alpha:1.0];
    self.summaryLabel.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:self.summaryLabel];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.12 alpha:1.0];
    self.tableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    [self.view addSubview:self.tableView];

    [NSLayoutConstraint activateConstraints:@[
        [self.summaryLabel.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.summaryLabel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.summaryLabel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.summaryLabel.heightAnchor constraintEqualToConstant:52],

        [self.tableView.topAnchor constraintEqualToAnchor:self.summaryLabel.bottomAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    WKWebViewConfiguration *wcfg = [[WKWebViewConfiguration alloc] init];
    self.hiddenWebView = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 1, 1) configuration:wcfg];
    self.hiddenWebView.navigationDelegate = self;
    [self.hiddenWebView loadHTMLString:@"<html><body></body></html>" baseURL:nil];

    [self runProbe];
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    [webView evaluateJavaScript:@"navigator.userAgent" completionHandler:^(id res, NSError *err) {
        if ([res isKindOfClass:[NSString class]]) self.webUA = res;
        [webView evaluateJavaScript:@"(function(){try{var c=document.createElement('canvas');var g=c.getContext('webgl')||c.getContext('experimental-webgl');if(!g)return 'NO_WEBGL';var d=g.getExtension('WEBGL_debug_renderer_info');return d?(g.getParameter(d.UNMASKED_VENDOR_WEBGL)+' | '+g.getParameter(d.UNMASKED_RENDERER_WEBGL)):g.getParameter(g.RENDERER);}catch(e){return 'ERR:'+e;}})()" completionHandler:^(id gl, NSError *e2) {
            if ([gl isKindOfClass:[NSString class]]) self.webGLInfo = gl;
            [self runProbe];
        }];
    }];
}

- (void)addRow:(NSString *)api actual:(NSString *)actual expected:(NSString *)expected matchMode:(NSString *)mode {
    NSString *status = @"INFO";
    if (expected.length > 0 && ![expected isEqualToString:@"-"]) {
        BOOL ok = NO;
        if ([mode isEqualToString:@"exact"]) {
            ok = [[actual lowercaseString] isEqualToString:[expected lowercaseString]];
        } else if ([mode isEqualToString:@"contains"]) {
            ok = [[actual lowercaseString] containsString:[expected lowercaseString]];
        } else if ([mode isEqualToString:@"int_near"]) {
            ok = llabs([actual longLongValue] - [expected longLongValue]) <= 5;
        }
        status = ok ? @"PASS" : @"FAIL";
    }
    [self.rows addObject:@{
        @"api": api ?: @"",
        @"actual": actual ?: @"(nil)",
        @"expected": expected ?: @"-",
        @"status": status
    }];
}

- (NSDictionary *)loadExpectedPlist {
    NSArray *paths = @[
        @"/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist",
        [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject ?: @"" stringByAppendingPathComponent:@"XoainfoConfig/com.ienthach.XoaInfoConfig.plist"] copy]
    ];
    for (NSString *p in paths) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
        if ([d isKindOfClass:[NSDictionary class]] && d.count > 0) return d;
    }
    return @{};
}

- (void)runProbe {
    [self.rows removeAllObjects];
    NSDictionary *cfg = [self loadExpectedPlist];
    NSString *(^E)(NSString *) = ^NSString *(NSString *k) {
        id v = cfg[k];
        if (!v) return @"-";
        if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
        return [NSString stringWithFormat:@"%@", v];
    };

    // 1. uname & sysctl (C / Kernel)
    struct utsname u = {0};
    uname(&u);
    [self addRow:@"uname.machine" actual:[NSString stringWithUTF8String:u.machine] expected:E(@"fakeModel") matchMode:@"exact"];
    [self addRow:@"uname.release" actual:[NSString stringWithUTF8String:u.release] expected:E(@"fakeDarwin") matchMode:@"contains"];
    [self addRow:@"uname.version" actual:[NSString stringWithUTF8String:u.version] expected:E(@"fakeDarwinStr") matchMode:@"contains"];
    [self addRow:@"sysctl hw.machine" actual:sysctlString("hw.machine") expected:E(@"fakeModel") matchMode:@"exact"];
    [self addRow:@"sysctl hw.model" actual:sysctlString("hw.model") expected:E(@"fakeInterModel") matchMode:@"exact"];
    [self addRow:@"sysctl kern.osversion" actual:sysctlString("kern.osversion") expected:E(@"fakeVersionCode") matchMode:@"exact"];
    [self addRow:@"sysctl kern.osrelease" actual:sysctlString("kern.osrelease") expected:E(@"fakeDarwin") matchMode:@"contains"];
    [self addRow:@"sysctl kern.version" actual:sysctlString("kern.version") expected:E(@"fakeDarwinStr") matchMode:@"contains"];
    [self addRow:@"sysctl hw.ncpu" actual:[NSString stringWithFormat:@"%lld", sysctlInt64("hw.ncpu")] expected:E(@"fakeCPUCores") matchMode:@"exact"];
    [self addRow:@"sysctl hw.cputype" actual:[NSString stringWithFormat:@"%lld", sysctlInt64("hw.cputype")] expected:E(@"fakeCPUType") matchMode:@"exact"];
    [self addRow:@"sysctl hw.cpusubtype" actual:[NSString stringWithFormat:@"%lld", sysctlInt64("hw.cpusubtype")] expected:E(@"fakeCPUSubType") matchMode:@"exact"];
    [self addRow:@"sysctl hw.l2cachesize (MB)" actual:[NSString stringWithFormat:@"%lld", sysctlInt64("hw.l2cachesize") / (1024LL * 1024LL)] expected:E(@"fakeCPUl2") matchMode:@"exact"];
    [self addRow:@"sysctl hw.l1dcachesize (KB)" actual:[NSString stringWithFormat:@"%lld", sysctlInt64("hw.l1dcachesize") / 1024LL] expected:E(@"fakeCPUld") matchMode:@"exact"];
    [self addRow:@"sysctl hw.l1icachesize (KB)" actual:[NSString stringWithFormat:@"%lld", sysctlInt64("hw.l1icachesize") / 1024LL] expected:E(@"fakeCPUli") matchMode:@"exact"];
    long long memGB = sysctlInt64("hw.memsize") / (1024LL * 1024LL * 1024LL);
    [self addRow:@"sysctl hw.memsize (GB)" actual:[NSString stringWithFormat:@"%lld", memGB] expected:E(@"fakeMemorySize") matchMode:@"exact"];
    [self addRow:@"sysctl kern.boottime" actual:[NSString stringWithFormat:@"%lld", sysctlBootTime()] expected:E(@"fakeBootTimeInterval") matchMode:@"int_near"];

    // 2. UIDevice & UIScreen
    UIDevice *dev = [UIDevice currentDevice];
    dev.batteryMonitoringEnabled = YES;
    [self addRow:@"UIDevice.name" actual:dev.name expected:E(@"fakeName") matchMode:@"exact"];
    [self addRow:@"UIDevice.systemVersion" actual:dev.systemVersion expected:E(@"fakeVersion") matchMode:@"exact"];
    [self addRow:@"UIDevice.identifierForVendor" actual:(dev.identifierForVendor.UUIDString ?: @"(nil)") expected:@"-" matchMode:@"info"];
    [self addRow:@"UIDevice.batteryLevel" actual:[NSString stringWithFormat:@"%.2f", dev.batteryLevel] expected:E(@"fakeBatteryLevel") matchMode:@"contains"];
    [self addRow:@"UIDevice.batteryState" actual:[NSString stringWithFormat:@"%ld", (long)dev.batteryState] expected:E(@"fakeBatteryState") matchMode:@"exact"];
    CGRect sb = [UIScreen mainScreen].bounds;
    [self addRow:@"UIScreen.width" actual:[NSString stringWithFormat:@"%.0f", sb.size.width] expected:E(@"fakeScreenWidth") matchMode:@"exact"];
    [self addRow:@"UIScreen.height" actual:[NSString stringWithFormat:@"%.0f", sb.size.height] expected:E(@"fakeScreenHeigh") matchMode:@"exact"];
    [self addRow:@"UIScreen.scale" actual:[NSString stringWithFormat:@"%.0f", [UIScreen mainScreen].scale] expected:E(@"fakeScreenScale") matchMode:@"exact"];

    // 3. Telephony / Carrier
    CTTelephonyNetworkInfo *netInfo = [[CTTelephonyNetworkInfo alloc] init];
    CTCarrier *carrier = netInfo.serviceSubscriberCellularProviders.allValues.firstObject;
    NSString *radio = netInfo.serviceCurrentRadioAccessTechnology.allValues.firstObject ?: @"(nil)";
    [self addRow:@"CTCarrier.carrierName" actual:(carrier.carrierName ?: @"(nil)") expected:E(@"fakeCarrier") matchMode:@"exact"];
    [self addRow:@"CTCarrier.MCC" actual:(carrier.mobileCountryCode ?: @"(nil)") expected:E(@"fakeCarrierCountry") matchMode:@"exact"];
    [self addRow:@"CTCarrier.MNC" actual:(carrier.mobileNetworkCode ?: @"(nil)") expected:E(@"fakeCarrierNetwork") matchMode:@"exact"];
    [self addRow:@"CTCarrier.ISO" actual:(carrier.isoCountryCode ?: @"(nil)") expected:E(@"fakeCarrierISO") matchMode:@"exact"];
    [self addRow:@"CTRadioAccessTechnology" actual:radio expected:E(@"fakeCarrierAccTech") matchMode:@"exact"];

    // 4. Locale / Timezone / Network / IDFA / Storage / Frameworks
    NSLocale *loc = [NSLocale currentLocale];
    NSTimeZone *tz = [NSTimeZone localTimeZone];
    NSDictionary *net = getNetInterfacesInfo();
    [self addRow:@"NSLocale.localeIdentifier" actual:(loc.localeIdentifier ?: @"(nil)") expected:@"-" matchMode:@"info"];
    [self addRow:@"NSTimeZone.name" actual:(tz.name ?: @"(nil)") expected:E(@"fakeTimeZoneID") matchMode:@"exact"];
    [self addRow:@"NSTimeZone.secondsFromGMT" actual:[NSString stringWithFormat:@"%ld", (long)tz.secondsFromGMT] expected:E(@"fakeTimeZone") matchMode:@"exact"];
    [self addRow:@"getifaddrs IPv4" actual:(net[@"ipv4"] ?: @"(none)") expected:E(@"fakeIPv4") matchMode:@"exact"];
    [self addRow:@"getifaddrs IPv4Mask" actual:(net[@"mask"] ?: @"(none)") expected:E(@"fakeIPv4Mask") matchMode:@"exact"];
    [self addRow:@"getifaddrs IPv6 (en0)" actual:(net[@"ipv6"] ?: @"(none)") expected:E(@"fakeIPv6") matchMode:@"contains"];
    [self addRow:@"getifaddrs IPv6 (awdl0)" actual:(net[@"awdl6"] ?: @"(none)") expected:E(@"fakeIPawdv6") matchMode:@"contains"];
    [self addRow:@"Wi-Fi SSID" actual:(net[@"ssid"] ?: @"(nil)") expected:E(@"fakeSSID") matchMode:@"exact"];
    [self addRow:@"Wi-Fi BSSID" actual:(net[@"bssid"] ?: @"(nil)") expected:E(@"fakeBSSID") matchMode:@"exact"];
    [self addRow:@"ASIdentifierManager.IDFA" actual:([[ASIdentifierManager sharedManager].advertisingIdentifier UUIDString] ?: @"(nil)") expected:@"-" matchMode:@"info"];

    NSString *cfnVer = [NSBundle bundleWithIdentifier:@"com.apple.CFNetwork"].infoDictionary[@"CFBundleVersion"] ?: @"(nil)";
    NSString *wkVer = [NSBundle bundleWithIdentifier:@"com.apple.WebKit"].infoDictionary[@"CFBundleVersion"] ?: @"(nil)";
    [self addRow:@"CFNetwork.CFBundleVersion" actual:cfnVer expected:E(@"fakeCFNetwork") matchMode:@"contains"];
    [self addRow:@"WebKit.CFBundleVersion" actual:wkVer expected:E(@"fakeAppleWebKit") matchMode:@"contains"];

    NSDictionary *fs = [[NSFileManager defaultManager] attributesOfFileSystemForPath:NSHomeDirectory() error:nil];
    unsigned long long fSize = [fs[NSFileSystemSize] unsignedLongLongValue] / (1024ULL * 1024ULL * 1024ULL);
    unsigned long long fFree = [fs[NSFileSystemFreeSize] unsignedLongLongValue] / (1024ULL * 1024ULL * 1024ULL);
    [self addRow:@"NSFileManager Disk (Free/Total)" actual:[NSString stringWithFormat:@"%lluGB / %lluGB", fFree, fSize] expected:@"-" matchMode:@"info"];

    // 5. MobileGestalt (TrollStore full entitlements)
    NSString *ecidStr = mgAnswer(@"UniqueChipID");
    NSString *ecidHex = [ecidStr longLongValue] > 0 ? [NSString stringWithFormat:@"%014llX", [ecidStr longLongValue]] : @"(nil)";
    [self addRow:@"MG SerialNumber" actual:mgAnswer(@"SerialNumber") expected:E(@"fakeSerial") matchMode:@"exact"];
    [self addRow:@"MG UniqueDeviceID (UDID)" actual:mgAnswer(@"UniqueDeviceID") expected:E(@"fakeUDID") matchMode:@"exact"];
    [self addRow:@"MG IMEI" actual:mgAnswer(@"InternationalMobileEquipmentIdentity") expected:E(@"fakeIMEI") matchMode:@"contains"];
    [self addRow:@"MG IMEI2" actual:mgAnswer(@"InternationalMobileEquipmentIdentity2") expected:E(@"fakeIMEI2") matchMode:@"contains"];
    [self addRow:@"MG MEID" actual:mgAnswer(@"MobileEquipmentIdentifier") expected:E(@"fakeMEID") matchMode:@"exact"];
    [self addRow:@"MG WifiAddress (MAC)" actual:mgAnswer(@"WifiAddress") expected:E(@"fakeWifiMac") matchMode:@"exact"];
    [self addRow:@"MG BluetoothAddress" actual:mgAnswer(@"BluetoothAddress") expected:E(@"fakeBlueMac") matchMode:@"exact"];
    [self addRow:@"MG UniqueChipID (ECID)" actual:ecidStr expected:E(@"fakeECID") matchMode:@"exact"];
    [self addRow:@"MG UniqueChipID (HEX)" actual:ecidHex expected:E(@"fakeECIDHEX") matchMode:@"exact"];
    [self addRow:@"MG ProductType" actual:mgAnswer(@"ProductType") expected:E(@"fakeModel") matchMode:@"exact"];
    [self addRow:@"MG MarketingName" actual:mgAnswer(@"MarketingName") expected:E(@"fakeSaleName") matchMode:@"exact"];
    [self addRow:@"MG HardwarePlatform" actual:mgAnswer(@"HardwarePlatform") expected:E(@"fakeCPUPlatform") matchMode:@"exact"];
    [self addRow:@"MG BuildVersion" actual:mgAnswer(@"BuildVersion") expected:E(@"fakeVersionCode") matchMode:@"exact"];
    [self addRow:@"MG PlatformUUID" actual:mgAnswer(@"PlatformUUID") expected:E(@"fakePlatFormUUID") matchMode:@"exact"];

    // 6. WebView
    [self addRow:@"WKWebView navigator.userAgent" actual:self.webUA expected:E(@"fakeUserAgent") matchMode:@"exact"];
    [self addRow:@"WKWebView WebGL Renderer" actual:self.webGLInfo expected:@"-" matchMode:@"info"];

    NSInteger pass = 0, fail = 0;
    for (NSDictionary *r in self.rows) {
        if ([r[@"status"] isEqualToString:@"PASS"]) pass++;
        else if ([r[@"status"] isEqualToString:@"FAIL"]) fail++;
    }
    NSString *plistState = cfg.count > 0 ? @"Plist: OK" : @"Plist: KHÔNG ĐỌC ĐƯỢC";
    self.summaryLabel.text = [NSString stringWithFormat:@"✅ PASS: %ld  |  ❌ FAIL: %ld  |  %@", (long)pass, (long)fail, plistState];
    self.summaryLabel.textColor = (fail == 0 && pass > 0) ? [UIColor systemGreenColor] : [UIColor systemOrangeColor];
    [self.tableView reloadData];
}

- (void)onCopy {
    NSMutableString *out = [NSMutableString stringWithFormat:@"%@\n\n", self.summaryLabel.text];
    for (NSDictionary *r in self.rows) {
        [out appendFormat:@"[%@] %@\n  API  : %@\n  Plist: %@\n", r[@"status"], r[@"api"], r[@"actual"], r[@"expected"]];
    }
    [UIPasteboard generalPasteboard].string = out;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Đã copy" message:@"Đã sao chép toàn bộ báo cáo vào Clipboard." preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.rows.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"c"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
        cell.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.12 alpha:1.0];
        cell.textLabel.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightBold];
        cell.detailTextLabel.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
        cell.detailTextLabel.numberOfLines = 0;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    NSDictionary *r = self.rows[indexPath.row];
    NSString *st = r[@"status"];
    NSString *icon = [st isEqualToString:@"PASS"] ? @"✅" : ([st isEqualToString:@"FAIL"] ? @"❌" : @"ℹ️");
    cell.textLabel.text = [NSString stringWithFormat:@"%@ %@", icon, r[@"api"]];
    cell.textLabel.textColor = [st isEqualToString:@"PASS"] ? [UIColor systemGreenColor] : ([st isEqualToString:@"FAIL"] ? [UIColor systemRedColor] : [UIColor systemTealColor]);
    cell.detailTextLabel.text = [NSString stringWithFormat:@"API  : %@\nPlist: %@", r[@"actual"], r[@"expected"]];
    cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.86 alpha:1.0];
    return cell;
}

@end

@interface ProbeAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation ProbeAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[[ProbeViewController alloc] init]];
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([ProbeAppDelegate class]));
    }
}
