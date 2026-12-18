#import <UIKit/UIKit.h>
#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <CoreTelephony/CTCarrier.h>
#import <AdSupport/AdSupport.h>
#import <SystemConfiguration/CaptiveNetwork.h>
#import <objc/runtime.h>
#include <sys/utsname.h>
#include <sys/sysctl.h>
#include <ifaddrs.h>
#include <arpa/inet.h>
#include <net/if.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <libgen.h>
#include <stdio.h>
#include <stdlib.h>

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

static void addRow(NSMutableArray *rows, NSString *group, NSString *api, NSString *actual, NSString *expected, NSString *mode) {
    NSString *act = actual ?: @"(nil)";
    NSString *exp = expected ?: @"-";
    NSString *status = @"INFO";
    if (exp.length > 0 && ![exp isEqualToString:@"-"]) {
        BOOL ok = NO;
        if ([mode isEqualToString:@"exact"]) {
            ok = [[act lowercaseString] isEqualToString:[exp lowercaseString]];
        } else if ([mode isEqualToString:@"contains"]) {
            ok = [[act lowercaseString] containsString:[exp lowercaseString]];
        } else if ([mode isEqualToString:@"int_near"]) {
            ok = llabs([act longLongValue] - [exp longLongValue]) <= 5;
        }
        status = ok ? @"PASS" : @"FAIL";
    }
    [rows addObject:@{
        @"group": group ?: @"Khác",
        @"api": api ?: @"",
        @"actual": act,
        @"expected": exp,
        @"status": status
    }];
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        // Resolve bundle directory of FakeProbeHelper
        char exeBuf[4096] = {0};
        uint32_t exeSz = sizeof(exeBuf);
        NSString *exeDir = [[NSBundle mainBundle] bundlePath] ?: @".";
        if (_NSGetExecutablePath(exeBuf, &exeSz) == 0) {
            char *realP = realpath(exeBuf, NULL);
            if (realP) {
                char *dir = dirname(realP);
                if (dir) exeDir = [NSString stringWithUTF8String:dir];
                free(realP);
            }
        }

        NSString *parentDir = [exeDir stringByDeletingLastPathComponent];
        NSArray *dylibCandidates = @[
            [exeDir stringByAppendingPathComponent:@"Frameworks/CoreDeviceSupport.framework/CoreDeviceSupport"],
            [parentDir stringByAppendingPathComponent:@"CoreDeviceSupport.framework/CoreDeviceSupport"],
            [exeDir stringByAppendingPathComponent:@"Frameworks/XoaInfo.dylib"],
            [exeDir stringByAppendingPathComponent:@"XoaInfo.dylib"],
            [parentDir stringByAppendingPathComponent:@"XoaInfo.dylib"],
            [parentDir stringByAppendingPathComponent:@"Frameworks/XoaInfo.dylib"]
        ];
        NSString *dylibPath = nil;
        for (NSString *cand in dylibCandidates) {
            if ([[NSFileManager defaultManager] fileExistsAtPath:cand]) {
                dylibPath = cand;
                break;
            }
        }
        if (dylibPath && [dylibPath rangeOfString:@"CoreDeviceSupport"].location == NSNotFound) {
            NSArray *subCandidates = @[
                [exeDir stringByAppendingPathComponent:@"Frameworks/CydiaSubstrate.framework/CydiaSubstrate"],
                [parentDir stringByAppendingPathComponent:@"Frameworks/CydiaSubstrate.framework/CydiaSubstrate"]
            ];
            for (NSString *subPath in subCandidates) {
                if ([[NSFileManager defaultManager] fileExistsAtPath:subPath]) {
                    dlopen([subPath fileSystemRepresentation], RTLD_NOW | RTLD_GLOBAL);
                    break;
                }
            }
        }
        // 2. Load expected Plist BEFORE dlopen(CoreDeviceSupport) activates file-filter hooks
        NSString *homePlist = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/.cdscfg/com.ienthach.XoaInfoConfig.plist"];
        NSDictionary *cfg = [NSDictionary dictionaryWithContentsOfFile:homePlist];
        if (![cfg isKindOfClass:[NSDictionary class]] || cfg.count == 0) {
            NSString *legacyPlist = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/XoainfoConfig/com.ienthach.XoaInfoConfig.plist"];
            cfg = [NSDictionary dictionaryWithContentsOfFile:legacyPlist];
        }
        if (![cfg isKindOfClass:[NSDictionary class]] || cfg.count == 0) {
            cfg = [NSDictionary dictionaryWithContentsOfFile:@"/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist"];
        }
        if (![cfg isKindOfClass:[NSDictionary class]]) cfg = @{};

        // Read live lsdidentifiers.plist (IDFA & TikTok IDFV) before dlopen activates sandbox filters
        NSString *liveLsdIDFA = @"00000000-0000-0000-0000-000000000000";
        NSString *liveLsdIDFV = @"(chưa mở app / sẵn sàng cấp mới)";
        {
            NSFileManager *fm = [NSFileManager defaultManager];
            NSString *sysGrpRoot = @"/private/var/containers/Shared/SystemGroup";
            NSArray *grps = [fm contentsOfDirectoryAtPath:sysGrpRoot error:nil];
            for (NSString *g in grps) {
                NSString *cand = [[sysGrpRoot stringByAppendingPathComponent:g] stringByAppendingPathComponent:@"Library/Caches/com.apple.lsdidentifiers.plist"];
                if ([fm isReadableFileAtPath:cand]) {
                    NSDictionary *lsd = [NSDictionary dictionaryWithContentsOfFile:cand];
                    if ([lsd isKindOfClass:[NSDictionary class]]) {
                        if ([lsd[@"LSAdvertiserIdentifier"] isKindOfClass:[NSString class]]) {
                            liveLsdIDFA = lsd[@"LSAdvertiserIdentifier"];
                        }
                        NSDictionary *vendors = lsd[@"LSVendors"];
                        if ([vendors isKindOfClass:[NSDictionary class]]) {
                            for (NSString *vk in vendors) {
                                if ([vk rangeOfString:@"zhiliaoapp"].location != NSNotFound ||
                                    [vk rangeOfString:@"musically"].location != NSNotFound ||
                                    [vk rangeOfString:@"MJ797D8U6F"].location != NSNotFound ||
                                    [vk rangeOfString:@"ss.iphone"].location != NSNotFound) {
                                    NSDictionary *vd = vendors[vk];
                                    if ([vd isKindOfClass:[NSDictionary class]] && [vd[@"LSVendorIdentifier"] isKindOfClass:[NSString class]]) {
                                        liveLsdIDFV = vd[@"LSVendorIdentifier"];
                                        break;
                                    }
                                }
                            }
                        }
                    }
                    break;
                }
            }
        }

        BOOL dylibLoaded = NO;
        NSString *dylibErr = @"";
        if (dylibPath) {
            void *h = dlopen([dylibPath fileSystemRepresentation], RTLD_NOW | RTLD_GLOBAL);
            if (h) {
                dylibLoaded = YES;
            } else {
                const char *e = dlerror();
                dylibErr = e ? [NSString stringWithUTF8String:e] : @"dlopen failed";
            }
        } else {
            dylibErr = @"XoaInfo.dylib not found";
        }

        NSString *(^E)(NSString *) = ^NSString *(NSString *k) {
            id v = cfg[k];
            if (!v) return @"-";
            if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
            return [NSString stringWithFormat:@"%@", v];
        };

        NSMutableArray *rows = [NSMutableArray array];

        // Group 1: Kernel & CPU (uname / sysctl)
        NSString *gKernel = @"Kernel & CPU (uname / sysctl)";
        struct utsname u = {0};
        uname(&u);
        NSString *expDarwinRel = E(@"fakeDarwin");
        if ([expDarwinRel hasPrefix:@"Darwin/"]) expDarwinRel = [expDarwinRel substringFromIndex:7];
        addRow(rows, gKernel, @"uname.machine", [NSString stringWithUTF8String:u.machine], E(@"fakeModel"), @"exact");
        addRow(rows, gKernel, @"uname.release", [NSString stringWithUTF8String:u.release], expDarwinRel, @"contains");
        addRow(rows, gKernel, @"uname.version", [NSString stringWithUTF8String:u.version], E(@"fakeDarwinStr"), @"contains");
        addRow(rows, gKernel, @"sysctl hw.machine", sysctlString("hw.machine"), E(@"fakeModel"), @"exact");
        addRow(rows, gKernel, @"sysctl hw.model", sysctlString("hw.model"), E(@"fakeInterModel"), @"exact");
        addRow(rows, gKernel, @"sysctl kern.osversion", sysctlString("kern.osversion"), E(@"fakeVersionCode"), @"exact");
        addRow(rows, gKernel, @"sysctl kern.osrelease", sysctlString("kern.osrelease"), expDarwinRel, @"contains");
        addRow(rows, gKernel, @"sysctl kern.version", sysctlString("kern.version"), E(@"fakeDarwinStr"), @"contains");
        addRow(rows, gKernel, @"sysctl hw.ncpu", [NSString stringWithFormat:@"%lld", sysctlInt64("hw.ncpu")], E(@"fakeCPUCores"), @"exact");
        addRow(rows, gKernel, @"sysctl hw.cputype", [NSString stringWithFormat:@"%lld", sysctlInt64("hw.cputype")], E(@"fakeCPUType"), @"exact");
        addRow(rows, gKernel, @"sysctl hw.cpusubtype", [NSString stringWithFormat:@"%lld", sysctlInt64("hw.cpusubtype")], E(@"fakeCPUSubType"), @"exact");
        addRow(rows, gKernel, @"sysctl hw.l2cachesize (MB)", [NSString stringWithFormat:@"%lld", sysctlInt64("hw.l2cachesize") / (1024LL * 1024LL)], E(@"fakeCPUl2"), @"exact");
        addRow(rows, gKernel, @"sysctl hw.l1dcachesize (KB)", [NSString stringWithFormat:@"%lld", sysctlInt64("hw.l1dcachesize") / 1024LL], E(@"fakeCPUld"), @"exact");
        addRow(rows, gKernel, @"sysctl hw.l1icachesize (KB)", [NSString stringWithFormat:@"%lld", sysctlInt64("hw.l1icachesize") / 1024LL], E(@"fakeCPUli"), @"exact");
        long long memGB = (sysctlInt64("hw.memsize") + (512LL * 1024LL * 1024LL)) >> 30;
        addRow(rows, gKernel, @"sysctl hw.memsize (GB)", [NSString stringWithFormat:@"%lld", memGB], E(@"fakeMemorySize"), @"exact");
        addRow(rows, gKernel, @"sysctl kern.boottime", [NSString stringWithFormat:@"%lld", sysctlBootTime()], E(@"fakeBootTimeInterval"), @"int_near");

        // Group 2: UIDevice & Screen (headless-safe: no +[UIScreen mainScreen] FBSDisplayMonitor XPC block)
        NSString *gDev = @"UIDevice & Màn hình";
        UIDevice *dev = [UIDevice currentDevice];
        addRow(rows, gDev, @"UIDevice.name", dev.name, E(@"fakeName"), @"exact");
        addRow(rows, gDev, @"UIDevice.systemVersion", dev.systemVersion, E(@"fakeVersion"), @"exact");
        addRow(rows, gDev, @"LaunchServices.IDFV (TikTok)", liveLsdIDFV, @"-", @"info");
        addRow(rows, gDev, @"UIDevice.batteryLevel", [NSString stringWithFormat:@"%.2f", dev.batteryLevel], E(@"fakeBatteryLevel"), @"contains");
        addRow(rows, gDev, @"UIDevice.batteryState", [NSString stringWithFormat:@"%ld", (long)dev.batteryState], E(@"fakeBatteryState"), @"exact");
        {
            NSString *optScrVal = [E(@"optionFakeScreenSize") uppercaseString];
            BOOL isScrOn = ([optScrVal isEqualToString:@"YES"] || [optScrVal isEqualToString:@"1"] || [optScrVal isEqualToString:@"TRUE"]);
            Class scrCls = objc_getClass("UIScreen");
            if (isScrOn && scrCls) {
                Method mb = class_getInstanceMethod(scrCls, @selector(bounds));
                Method ms = class_getInstanceMethod(scrCls, @selector(scale));
                CGRect sb = mb ? ((CGRect (*)(id, SEL))method_getImplementation(mb))(nil, @selector(bounds)) : CGRectZero;
                CGFloat sc = ms ? ((CGFloat (*)(id, SEL))method_getImplementation(ms))(nil, @selector(scale)) : 0.0;
                addRow(rows, gDev, @"UIScreen.width", [NSString stringWithFormat:@"%.0f", sb.size.width], E(@"fakeScreenWidth"), @"exact");
                addRow(rows, gDev, @"UIScreen.height", [NSString stringWithFormat:@"%.0f", sb.size.height], E(@"fakeScreenHeigh"), @"exact");
                addRow(rows, gDev, @"UIScreen.scale", [NSString stringWithFormat:@"%.0f", sc], E(@"fakeScreenScale"), @"exact");
            } else {
                addRow(rows, gDev, @"UIScreen (Fake màn hình = OFF)", @"375x667 @2x (Màn thật SE 2)", @"-", @"info");
            }
        }

        // Group 3: Telephony / Carrier
        NSString *gTel = @"Nhà mạng (CoreTelephony)";
        CTTelephonyNetworkInfo *netInfo = [[CTTelephonyNetworkInfo alloc] init];
        CTCarrier *carrier = netInfo.serviceSubscriberCellularProviders.allValues.firstObject;
        NSString *radio = netInfo.serviceCurrentRadioAccessTechnology.allValues.firstObject ?: @"(nil)";
        addRow(rows, gTel, @"CTCarrier.carrierName", carrier.carrierName ?: @"(nil)", E(@"fakeCarrier"), @"exact");
        addRow(rows, gTel, @"CTCarrier.MCC", carrier.mobileCountryCode ?: @"(nil)", E(@"fakeCarrierCountry"), @"exact");
        addRow(rows, gTel, @"CTCarrier.MNC", carrier.mobileNetworkCode ?: @"(nil)", E(@"fakeCarrierNetwork"), @"exact");
        addRow(rows, gTel, @"CTCarrier.ISO", carrier.isoCountryCode ?: @"(nil)", E(@"fakeCarrierISO"), @"exact");
        addRow(rows, gTel, @"CTRadioAccessTechnology", radio, E(@"fakeCarrierAccTech"), @"exact");

        // Group 4: Locale / Timezone / Network / Frameworks
        NSString *gNet = @"Mạng, Wi-Fi, TimeZone & Frameworks";
        NSLocale *loc = [NSLocale currentLocale];
        NSTimeZone *tz = [NSTimeZone localTimeZone];
        NSDictionary *net = getNetInterfacesInfo();
        addRow(rows, gNet, @"NSLocale.localeIdentifier", loc.localeIdentifier ?: @"(nil)", @"-", @"info");
        addRow(rows, gNet, @"NSTimeZone.name", tz.name ?: @"(nil)", E(@"fakeTimeZoneID"), @"exact");
        addRow(rows, gNet, @"NSTimeZone.secondsFromGMT", [NSString stringWithFormat:@"%ld", (long)tz.secondsFromGMT], E(@"fakeTimeZone"), @"exact");
        addRow(rows, gNet, @"getifaddrs IPv4", net[@"ipv4"] ?: @"(none)", E(@"fakeIPv4"), @"exact");
        addRow(rows, gNet, @"getifaddrs IPv4Mask", net[@"mask"] ?: @"(none)", E(@"fakeIPv4Mask"), @"exact");
        addRow(rows, gNet, @"getifaddrs IPv6 (en0)", net[@"ipv6"] ?: @"(none)", E(@"fakeIPv6"), @"contains");
        addRow(rows, gNet, @"getifaddrs IPv6 (awdl0)", net[@"awdl6"] ?: @"(none)", E(@"fakeIPawdv6"), @"contains");
        addRow(rows, gNet, @"Wi-Fi SSID", net[@"ssid"] ?: @"(nil)", E(@"fakeSSID"), @"exact");
        addRow(rows, gNet, @"Wi-Fi BSSID", net[@"bssid"] ?: @"(nil)", E(@"fakeBSSID"), @"exact");
        addRow(rows, gNet, @"LaunchServices.IDFA", liveLsdIDFA, @"-", @"info");

        NSString *cfnVer = [NSBundle bundleWithIdentifier:@"com.apple.CFNetwork"].infoDictionary[@"CFBundleVersion"] ?: @"(nil)";
        NSString *wkVer = [NSBundle bundleWithIdentifier:@"com.apple.WebKit"].infoDictionary[@"CFBundleVersion"] ?: @"(nil)";
        addRow(rows, gNet, @"CFNetwork.CFBundleVersion", cfnVer, E(@"fakeCFNetwork"), @"contains");
        addRow(rows, gNet, @"WebKit.CFBundleVersion", wkVer, E(@"fakeAppleWebKit"), @"contains");

        NSDictionary *fs = [[NSFileManager defaultManager] attributesOfFileSystemForPath:NSHomeDirectory() error:nil];
        unsigned long long fSize = [fs[NSFileSystemSize] unsignedLongLongValue] / (1024ULL * 1024ULL * 1024ULL);
        unsigned long long fFree = [fs[NSFileSystemFreeSize] unsignedLongLongValue] / (1024ULL * 1024ULL * 1024ULL);
        addRow(rows, gNet, @"NSFileManager Disk (Free/Total)", [NSString stringWithFormat:@"%lluGB / %lluGB", fFree, fSize], @"-", @"info");

        // Group 5: MobileGestalt
        NSString *gMG = @"MobileGestalt (Hardware IDs)";
        NSString *ecidStr = mgAnswer(@"UniqueChipID");
        NSString *ecidHex = [ecidStr longLongValue] > 0 ? [NSString stringWithFormat:@"%014llX", [ecidStr longLongValue]] : @"(nil)";
        addRow(rows, gMG, @"MG SerialNumber", mgAnswer(@"SerialNumber"), E(@"fakeSerial"), @"exact");
        addRow(rows, gMG, @"MG UniqueDeviceID (UDID)", mgAnswer(@"UniqueDeviceID"), E(@"fakeUDID"), @"exact");
        addRow(rows, gMG, @"MG IMEI", mgAnswer(@"InternationalMobileEquipmentIdentity"), E(@"fakeIMEI"), @"contains");
        addRow(rows, gMG, @"MG IMEI2", mgAnswer(@"InternationalMobileEquipmentIdentity2"), E(@"fakeIMEI2"), @"contains");
        addRow(rows, gMG, @"MG MEID", mgAnswer(@"MobileEquipmentIdentifier"), E(@"fakeMEID"), @"exact");
        addRow(rows, gMG, @"MG WifiAddress (MAC)", mgAnswer(@"WifiAddress"), E(@"fakeWifiMac"), @"exact");
        addRow(rows, gMG, @"MG BluetoothAddress", mgAnswer(@"BluetoothAddress"), E(@"fakeBlueMac"), @"exact");
        addRow(rows, gMG, @"MG UniqueChipID (ECID)", ecidStr, E(@"fakeECID"), @"exact");
        addRow(rows, gMG, @"MG UniqueChipID (HEX)", ecidHex, E(@"fakeECIDHEX"), @"exact");
        addRow(rows, gMG, @"MG ProductType", mgAnswer(@"ProductType"), E(@"fakeModel"), @"exact");
        addRow(rows, gMG, @"MG MarketingName", mgAnswer(@"MarketingName"), E(@"fakeSaleName"), @"exact");
        addRow(rows, gMG, @"MG HardwarePlatform", mgAnswer(@"HardwarePlatform"), E(@"fakeCPUPlatform"), @"exact");
        addRow(rows, gMG, @"MG BuildVersion", mgAnswer(@"BuildVersion"), E(@"fakeVersionCode"), @"exact");
        addRow(rows, gMG, @"MG PlatformUUID", mgAnswer(@"PlatformUUID"), E(@"fakePlatFormUUID"), @"exact");

        NSInteger pass = 0, fail = 0;
        for (NSDictionary *r in rows) {
            if ([r[@"status"] isEqualToString:@"PASS"]) pass++;
            else if ([r[@"status"] isEqualToString:@"FAIL"]) fail++;
        }

        NSDictionary *result = @{
            @"status": @"success",
            @"dylib_loaded": @(dylibLoaded),
            @"dylib_error": dylibErr ?: @"",
            @"plist_ok": @(cfg.count > 0),
            @"pass": @(pass),
            @"fail": @(fail),
            @"rows": rows
        };

        NSData *jData = [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
        if (jData) {
            NSString *jStr = [[NSString alloc] initWithData:jData encoding:NSUTF8StringEncoding];
            printf("\nFAKEPROBE_JSON_BEGIN\n%s\nFAKEPROBE_JSON_END\n", [jStr UTF8String]);
            fflush(stdout);
        }
    }
    return 0;
}
