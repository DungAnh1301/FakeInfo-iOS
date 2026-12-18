#import <UIKit/UIKit.h>
#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <CoreTelephony/CTCarrier.h>
#import <SystemConfiguration/CaptiveNetwork.h>
#import <objc/runtime.h>
#include <sys/utsname.h>
#include <sys/sysctl.h>
#include <ifaddrs.h>
#include <arpa/inet.h>
#include <net/if.h>
#include <dlfcn.h>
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
    (void)argc;
    (void)argv;
    setvbuf(stderr, NULL, _IONBF, 0);
    fprintf(stderr, "[probe:start]\n");

    @autoreleasepool {
        NSString *refPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/probe_expected.plist"];
        NSDictionary *refDict = [NSDictionary dictionaryWithContentsOfFile:refPath];
        NSDictionary *cfg = ([refDict isKindOfClass:[NSDictionary class]] && [refDict[@"cfg"] isKindOfClass:[NSDictionary class]])
            ? refDict[@"cfg"] : @{};
        NSString *liveLsdIDFA = ([refDict isKindOfClass:[NSDictionary class]] && [refDict[@"lsd_idfa"] isKindOfClass:[NSString class]])
            ? refDict[@"lsd_idfa"] : @"00000000-0000-0000-0000-000000000000";
        NSString *liveLsdIDFV = ([refDict isKindOfClass:[NSDictionary class]] && [refDict[@"lsd_idfv"] isKindOfClass:[NSString class]])
            ? refDict[@"lsd_idfv"] : @"(chưa mở app / sẵn sàng cấp mới)";
        if ([cfg[@"restoredIDFV"] isKindOfClass:[NSString class]] && [(NSString *)cfg[@"restoredIDFV"] length] >= 32) {
            liveLsdIDFV = [NSString stringWithFormat:@"%@ (RRS)", cfg[@"restoredIDFV"]];
        }

        NSString *(^E)(NSString *) = ^NSString *(NSString *k) {
            id v = cfg[k];
            if (!v) return @"-";
            if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
            return [NSString stringWithFormat:@"%@", v];
        };

        fprintf(stderr, "[probe:g1_kernel]\n");
        struct utsname u = {0};
        uname(&u);
        NSString *uMachine = [NSString stringWithUTF8String:u.machine] ?: @"";
        NSString *probeSerial = mgAnswer(@"SerialNumber");
        BOOL dylibLoaded = (cfg.count > 0) &&
            ([[uMachine lowercaseString] isEqualToString:[E(@"fakeModel") lowercaseString]] ||
             [[probeSerial lowercaseString] isEqualToString:[E(@"fakeSerial") lowercaseString]]);
        NSString *dylibErr = dylibLoaded ? @"" : (cfg.count == 0 ? @"Chưa có cấu hình Plist" : @"CoreDeviceSupport chưa kích hoạt hook");

        NSMutableArray *rows = [NSMutableArray array];

        // Group 1: Kernel & CPU (uname / sysctl)
        NSString *gKernel = @"Kernel & CPU (uname / sysctl)";
        NSString *expDarwinRel = E(@"fakeDarwin");
        if ([expDarwinRel hasPrefix:@"Darwin/"]) expDarwinRel = [expDarwinRel substringFromIndex:7];
        NSString *expDarwinStr = E(@"fakeDarwinStr");
        if ([expDarwinStr hasSuffix:@"_"] && [E(@"fakeCPUPlatform") length] > 0) {
            expDarwinStr = [expDarwinStr stringByAppendingString:[E(@"fakeCPUPlatform") uppercaseString]];
        }
        addRow(rows, gKernel, @"uname.machine", uMachine, E(@"fakeModel"), @"exact");
        addRow(rows, gKernel, @"uname.release", [NSString stringWithUTF8String:u.release], expDarwinRel, @"contains");
        addRow(rows, gKernel, @"uname.version", [NSString stringWithUTF8String:u.version], expDarwinStr, @"contains");
        addRow(rows, gKernel, @"sysctl hw.machine", sysctlString("hw.machine"), E(@"fakeModel"), @"exact");
        addRow(rows, gKernel, @"sysctl hw.model", sysctlString("hw.model"), E(@"fakeInterModel"), @"exact");
        addRow(rows, gKernel, @"sysctl kern.osversion", sysctlString("kern.osversion"), E(@"fakeVersionCode"), @"exact");
        addRow(rows, gKernel, @"sysctl kern.osrelease", sysctlString("kern.osrelease"), expDarwinRel, @"contains");
        addRow(rows, gKernel, @"sysctl kern.version", sysctlString("kern.version"), expDarwinStr, @"contains");
        addRow(rows, gKernel, @"sysctl hw.ncpu", [NSString stringWithFormat:@"%lld", sysctlInt64("hw.ncpu")], E(@"fakeCPUCores"), @"exact");
        addRow(rows, gKernel, @"sysctl hw.cputype", [NSString stringWithFormat:@"%lld", sysctlInt64("hw.cputype")], E(@"fakeCPUType"), @"exact");
        addRow(rows, gKernel, @"sysctl hw.cpusubtype", [NSString stringWithFormat:@"%lld", sysctlInt64("hw.cpusubtype")], E(@"fakeCPUSubType"), @"exact");
        addRow(rows, gKernel, @"sysctl hw.l2cachesize (MB)", [NSString stringWithFormat:@"%lld", sysctlInt64("hw.l2cachesize") / (1024LL * 1024LL)], E(@"fakeCPUl2"), @"exact");
        addRow(rows, gKernel, @"sysctl hw.l1dcachesize (KB)", [NSString stringWithFormat:@"%lld", sysctlInt64("hw.l1dcachesize") / 1024LL], E(@"fakeCPUld"), @"exact");
        addRow(rows, gKernel, @"sysctl hw.l1icachesize (KB)", [NSString stringWithFormat:@"%lld", sysctlInt64("hw.l1icachesize") / 1024LL], E(@"fakeCPUli"), @"exact");
        long long memGB = (sysctlInt64("hw.memsize") + (512LL * 1024LL * 1024LL)) >> 30;
        addRow(rows, gKernel, @"sysctl hw.memsize (GB)", [NSString stringWithFormat:@"%lld", memGB], E(@"fakeMemorySize"), @"exact");
        addRow(rows, gKernel, @"sysctl kern.boottime", [NSString stringWithFormat:@"%lld", sysctlBootTime()], E(@"fakeBootTimeInterval"), @"int_near");

        // Group 2: UIDevice & Screen (100% headless-safe IMP invocation: 0 backboardd / FBSDisplayMonitor XPC)
        fprintf(stderr, "[probe:g2_uidevice]\n");
        NSString *gDev = @"UIDevice & Màn hình";
        Class devCls = objc_getClass("UIDevice");
        Method mDevName = devCls ? class_getInstanceMethod(devCls, @selector(name)) : NULL;
        Method mDevVer  = devCls ? class_getInstanceMethod(devCls, @selector(systemVersion)) : NULL;
        Method mDevBatL = devCls ? class_getInstanceMethod(devCls, @selector(batteryLevel)) : NULL;
        Method mDevBatS = devCls ? class_getInstanceMethod(devCls, @selector(batteryState)) : NULL;
        NSString *devName = (dylibLoaded && mDevName) ? ((NSString *(*)(id, SEL))method_getImplementation(mDevName))(nil, @selector(name)) : @"(unhooked)";
        NSString *devVer  = (dylibLoaded && mDevVer)  ? ((NSString *(*)(id, SEL))method_getImplementation(mDevVer))(nil, @selector(systemVersion)) : @"(unhooked)";
        float devBatL     = (dylibLoaded && mDevBatL) ? ((float (*)(id, SEL))method_getImplementation(mDevBatL))(nil, @selector(batteryLevel)) : -1.0f;
        NSInteger devBatS = (dylibLoaded && mDevBatS) ? (NSInteger)((UIDeviceBatteryState (*)(id, SEL))method_getImplementation(mDevBatS))(nil, @selector(batteryState)) : -1;

        NSString *expDevName = ([E(@"fakeVersion") intValue] >= 16) ? @"iPhone" : E(@"fakeName");
        addRow(rows, gDev, @"UIDevice.name", devName, expDevName, @"exact");
        addRow(rows, gDev, @"UIDevice.systemVersion", devVer, E(@"fakeVersion"), @"exact");
        addRow(rows, gDev, @"LaunchServices.IDFV (TikTok)", liveLsdIDFV, @"-", @"info");
        addRow(rows, gDev, @"UIDevice.batteryLevel", [NSString stringWithFormat:@"%.2f", devBatL], E(@"fakeBatteryLevel"), @"contains");
        addRow(rows, gDev, @"UIDevice.batteryState", [NSString stringWithFormat:@"%ld", (long)devBatS], E(@"fakeBatteryState"), @"exact");
        {
            NSString *optScrVal = [E(@"optionFakeScreenSize") uppercaseString];
            NSString *optFullVal = [E(@"optionFakeFullScreen") uppercaseString];
            BOOL isScrOn = ([optScrVal isEqualToString:@"YES"] || [optScrVal isEqualToString:@"1"] || [optScrVal isEqualToString:@"TRUE"]) &&
                           ([optFullVal isEqualToString:@"YES"] || [optFullVal isEqualToString:@"1"] || [optFullVal isEqualToString:@"TRUE"]);
            Class scrCls = objc_getClass("UIScreen");
            if (dylibLoaded && isScrOn && scrCls) {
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

        // Group 3: Telephony / Carrier (100% headless-safe IMP invocation: 0 CommCenter XPC in Airplane Mode)
        fprintf(stderr, "[probe:g3_carrier]\n");
        NSString *gTel = @"Nhà mạng (CoreTelephony)";
        Class netCls = objc_getClass("CTTelephonyNetworkInfo");
        Method mSvcProv = netCls ? class_getInstanceMethod(netCls, @selector(serviceSubscriberCellularProviders)) : NULL;
        Method mSvcTech = netCls ? class_getInstanceMethod(netCls, @selector(serviceCurrentRadioAccessTechnology)) : NULL;
        NSDictionary *provDict = (dylibLoaded && mSvcProv)
            ? ((NSDictionary *(*)(id, SEL))method_getImplementation(mSvcProv))(nil, @selector(serviceSubscriberCellularProviders))
            : nil;
        NSDictionary *techDict = (dylibLoaded && mSvcTech)
            ? ((NSDictionary *(*)(id, SEL))method_getImplementation(mSvcTech))(nil, @selector(serviceCurrentRadioAccessTechnology))
            : nil;
        CTCarrier *carrier = [provDict isKindOfClass:[NSDictionary class]] ? provDict.allValues.firstObject : nil;
        NSString *radio = ([techDict isKindOfClass:[NSDictionary class]] ? techDict.allValues.firstObject : nil) ?: @"(nil)";
        addRow(rows, gTel, @"CTCarrier.carrierName", carrier ? (carrier.carrierName ?: @"(nil)") : @"(nil)", E(@"fakeCarrier"), @"exact");
        addRow(rows, gTel, @"CTCarrier.MCC", carrier ? (carrier.mobileCountryCode ?: @"(nil)") : @"(nil)", E(@"fakeCarrierCountry"), @"exact");
        addRow(rows, gTel, @"CTCarrier.MNC", carrier ? (carrier.mobileNetworkCode ?: @"(nil)") : @"(nil)", E(@"fakeCarrierNetwork"), @"exact");
        addRow(rows, gTel, @"CTCarrier.ISO", carrier ? (carrier.isoCountryCode ?: @"(nil)") : @"(nil)", E(@"fakeCarrierISO"), @"exact");
        addRow(rows, gTel, @"CTRadioAccessTechnology", radio, E(@"fakeCarrierAccTech"), @"exact");

        // Group 4: Locale / Timezone / Network / Frameworks (0 cfprefsd / 0 nehelper XPC)
        fprintf(stderr, "[probe:g4_network]\n");
        NSString *gNet = @"Mạng, Wi-Fi, TimeZone & Frameworks";
        NSLocale *loc = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US"];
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
        fprintf(stderr, "[probe:g5_gestalt]\n");
        NSString *gMG = @"MobileGestalt (Hardware IDs)";
        NSString *ecidStr = mgAnswer(@"UniqueChipID");
        NSString *ecidHex = [ecidStr longLongValue] > 0 ? [NSString stringWithFormat:@"%014llX", [ecidStr longLongValue]] : @"(nil)";
        addRow(rows, gMG, @"MG SerialNumber", probeSerial, E(@"fakeSerial"), @"exact");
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

        fprintf(stderr, "[probe:done]\n");
        NSData *jData = [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
        if (jData) {
            NSString *jStr = [[NSString alloc] initWithData:jData encoding:NSUTF8StringEncoding];
            printf("\nFAKEPROBE_JSON_BEGIN\n%s\nFAKEPROBE_JSON_END\n", [jStr UTF8String]);
            fflush(stdout);
        }
    }
    return 0;
}
