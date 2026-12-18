#import <UIKit/UIKit.h>
#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <CoreTelephony/CTCarrier.h>
#import <AdSupport/AdSupport.h>
#import <WebKit/WebKit.h>
#import <SystemConfiguration/CaptiveNetwork.h>
#import <CFNetwork/CFNetwork.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <sys/utsname.h>
#include <sys/sysctl.h>
#include <sys/mount.h>
#include <ifaddrs.h>
#include <arpa/inet.h>
#include <net/if.h>
#include <mach-o/loader.h>
#include <os/proc.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <unistd.h>

static NSString *const kMasterPlistPath    = @"/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist";
static NSString *const kProbeOutputDir     = @"/var/mobile/Media/DelInfo/DeviceProbe";
static NSString *const kOriginalLatestPath = @"/var/mobile/Media/DelInfo/DeviceProbe/original_latest.json";
static NSString *const kFakeLatestPath     = @"/private/var/mobile/Media/DelInfo/DeviceProbe/fake_latest.json";

typedef CFTypeRef (*MGCopyAnswerFn)(CFStringRef);
typedef int (*OpenFn)(const char *, int, ...);
typedef int (*AccessFn)(const char *, int);
typedef int (*UnameFn)(struct utsname *);
typedef int (*SysctlByNameFn)(const char *, void *, size_t *, void *, size_t);
typedef int (*SysctlFn)(int *, u_int, void *, size_t *, void *, size_t);
typedef int (*StatfsFn)(const char *, struct statfs *);
typedef int (*GetIfAddrsFn)(struct ifaddrs **);
typedef void (*FreeIfAddrsFn)(struct ifaddrs *);
typedef CFArrayRef (*CNCopyIfsFn)(void);
typedef CFDictionaryRef (*CNCopyNetFn)(CFStringRef);
typedef CFDictionaryRef (*CFNetCopyProxyFn)(void);
typedef size_t (*OsProcAvailFn)(void);

typedef mach_port_t io_object_t;
typedef io_object_t io_registry_entry_t;
typedef CFMutableDictionaryRef (*IOServiceMatchingFn)(const char *);
typedef io_object_t (*IOServiceGetMatchingServiceFn)(mach_port_t, CFDictionaryRef);
typedef CFStringRef (*IOObjectCopyClassFn)(io_object_t);
typedef CFTypeRef (*IORegCreateCFPropFn)(io_registry_entry_t, CFStringRef, CFAllocatorRef, uint32_t);
typedef kern_return_t (*IOObjectReleaseFn)(io_object_t);

static OpenFn cdsRealOpen(void) {
    static OpenFn fn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        fn = (OpenFn)dlsym(RTLD_DEFAULT, "open");
    });
    return fn;
}

static AccessFn cdsRealAccess(void) {
    static AccessFn fn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        fn = (AccessFn)dlsym(RTLD_DEFAULT, "access");
    });
    return fn;
}

static BOOL cdsIsHookActiveInProcess(void) {
    const char *p = [kMasterPlistPath fileSystemRepresentation];
    AccessFn realAcc = cdsRealAccess();
    if (realAcc && realAcc(p, R_OK) == 0 && access(p, R_OK) != 0) {
        return YES;
    }
    UnameFn realUname = (UnameFn)dlsym(RTLD_DEFAULT, "uname");
    if (realUname) {
        struct utsname uHook = {0}, uReal = {0};
        uname(&uHook);
        realUname(&uReal);
        if (strcmp(uHook.machine, uReal.machine) != 0 || strcmp(uHook.release, uReal.release) != 0) {
            return YES;
        }
    }
    return NO;
}

static NSDictionary *loadMasterConfigPlist(void) {
    OpenFn realOpen = cdsRealOpen();
    if (realOpen) {
        int fd = realOpen([kMasterPlistPath fileSystemRepresentation], O_RDONLY, 0);
        if (fd >= 0) {
            NSMutableData *data = [NSMutableData data];
            uint8_t buf[4096];
            ssize_t n = 0;
            while ((n = read(fd, buf, sizeof(buf))) > 0) {
                [data appendBytes:buf length:(NSUInteger)n];
            }
            close(fd);
            if (data.length > 0) {
                id obj = [NSPropertyListSerialization propertyListWithData:data
                                                                   options:NSPropertyListImmutable
                                                                    format:NULL
                                                                     error:NULL];
                if ([obj isKindOfClass:[NSDictionary class]] && [(NSDictionary *)obj count] > 0) {
                    return (NSDictionary *)obj;
                }
            }
        }
    }
    CFDictionaryRef cfDict = CFPreferencesCopyMultiple(NULL,
                                                       CFSTR("com.ienthach.XoaInfoConfig"),
                                                       CFSTR("mobile"),
                                                       kCFPreferencesAnyHost);
    if (cfDict) {
        NSDictionary *nsDict = CFBridgingRelease(cfDict);
        if ([nsDict isKindOfClass:[NSDictionary class]] && nsDict.count > 0) {
            return nsDict;
        }
    }
    return @{};
}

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

static void unameProbe(struct utsname *u, BOOL bypassHook) {
    if (bypassHook) {
        UnameFn fn = (UnameFn)dlsym(RTLD_DEFAULT, "uname");
        if (fn) {
            fn(u);
            return;
        }
    }
    uname(u);
}

static NSString *sysctlStringProbe(const char *name, BOOL bypassHook) {
    SysctlByNameFn fn = bypassHook ? (SysctlByNameFn)dlsym(RTLD_DEFAULT, "sysctlbyname") : NULL;
    size_t sz = 0;
    int rc1 = fn ? fn(name, NULL, &sz, NULL, 0) : sysctlbyname(name, NULL, &sz, NULL, 0);
    if (rc1 != 0 || sz == 0) return @"(err)";
    char *buf = (char *)calloc(1, sz + 1);
    if (!buf) return @"(err)";
    NSString *res = @"(err)";
    int rc2 = fn ? fn(name, buf, &sz, NULL, 0) : sysctlbyname(name, buf, &sz, NULL, 0);
    if (rc2 == 0) {
        res = [NSString stringWithUTF8String:buf] ?: @"(err)";
    }
    free(buf);
    return res;
}

static long long sysctlInt64Probe(const char *name, BOOL bypassHook) {
    SysctlByNameFn fn = bypassHook ? (SysctlByNameFn)dlsym(RTLD_DEFAULT, "sysctlbyname") : NULL;
    int64_t v = 0;
    size_t sz = sizeof(v);
    if ((fn ? fn(name, &v, &sz, NULL, 0) : sysctlbyname(name, &v, &sz, NULL, 0)) == 0) return (long long)v;
    int32_t v32 = 0;
    sz = sizeof(v32);
    if ((fn ? fn(name, &v32, &sz, NULL, 0) : sysctlbyname(name, &v32, &sz, NULL, 0)) == 0) return (long long)v32;
    return -1;
}

static BOOL sysctlUInt32Probe(const char *name, BOOL bypassHook, uint32_t *outVal) {
    SysctlByNameFn fn = bypassHook ? (SysctlByNameFn)dlsym(RTLD_DEFAULT, "sysctlbyname") : NULL;
    uint32_t v32 = 0;
    size_t sz = sizeof(v32);
    if ((fn ? fn(name, &v32, &sz, NULL, 0) : sysctlbyname(name, &v32, &sz, NULL, 0)) == 0) {
        if (outVal) *outVal = v32;
        return YES;
    }
    uint64_t v64 = 0;
    sz = sizeof(v64);
    if ((fn ? fn(name, &v64, &sz, NULL, 0) : sysctlbyname(name, &v64, &sz, NULL, 0)) == 0) {
        if (outVal) *outVal = (uint32_t)v64;
        return YES;
    }
    return NO;
}

static long long sysctlBootTimeProbe(BOOL bypassHook) {
    SysctlFn fn = bypassHook ? (SysctlFn)dlsym(RTLD_DEFAULT, "sysctl") : NULL;
    struct timeval bt = {0};
    size_t sz = sizeof(bt);
    int mib[2] = {CTL_KERN, KERN_BOOTTIME};
    if ((fn ? fn(mib, 2, &bt, &sz, NULL, 0) : sysctl(mib, 2, &bt, &sz, NULL, 0)) == 0) return (long long)bt.tv_sec;
    return -1;
}

static BOOL isVpnIfName(const char *ifn) {
    if (!ifn) return NO;
    return (strncmp(ifn, "utun", 4) == 0 ||
            strncmp(ifn, "ppp", 3) == 0 ||
            strncmp(ifn, "ipsec", 5) == 0 ||
            strncmp(ifn, "tap", 3) == 0 ||
            strncmp(ifn, "tun", 3) == 0 ||
            strncmp(ifn, "wg", 2) == 0);
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static NSDictionary *getNetInterfacesInfoProbe(BOOL bypassHook) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    GetIfAddrsFn getFn = bypassHook ? (GetIfAddrsFn)dlsym(RTLD_DEFAULT, "getifaddrs") : NULL;
    FreeIfAddrsFn freeFn = bypassHook ? (FreeIfAddrsFn)dlsym(RTLD_DEFAULT, "freeifaddrs") : NULL;
    struct ifaddrs *ifas = NULL;
    int vpnRoutedCount = 0;
    NSMutableArray<NSString *> *vpnNames = [NSMutableArray array];

    int rc = getFn ? getFn(&ifas) : getifaddrs(&ifas);
    if (rc == 0 && ifas) {
        for (struct ifaddrs *ifa = ifas; ifa; ifa = ifa->ifa_next) {
            if (!ifa->ifa_addr || !ifa->ifa_name) continue;
            NSString *ifn = [NSString stringWithUTF8String:ifa->ifa_name];
            if (isVpnIfName(ifa->ifa_name)) {
                if (ifa->ifa_addr->sa_family == AF_INET) {
                    vpnRoutedCount++;
                    if (![vpnNames containsObject:ifn]) [vpnNames addObject:ifn];
                } else if (ifa->ifa_addr->sa_family == AF_INET6) {
                    struct sockaddr_in6 *s6 = (struct sockaddr_in6 *)ifa->ifa_addr;
                    // Ignore stock iOS link-local fe80:: IDS utun0/utun1 sockets; flag global IPv6 tunnel
                    if (!(s6->sin6_addr.s6_addr[0] == 0xfe && (s6->sin6_addr.s6_addr[1] & 0xc0) == 0x80)) {
                        vpnRoutedCount++;
                        if (![vpnNames containsObject:ifn]) [vpnNames addObject:ifn];
                    }
                }
            }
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
        if (freeFn) freeFn(ifas);
        else freeifaddrs(ifas);
    }

    int scopedVpnCount = 0;
    CFDictionaryRef proxyRef = CFNetworkCopySystemProxySettings();
    if (proxyRef) {
        NSDictionary *proxyDict = CFBridgingRelease(proxyRef);
        NSDictionary *scoped = proxyDict[@"__SCOPED__"];
        if ([scoped isKindOfClass:[NSDictionary class]]) {
            for (NSString *k in scoped) {
                if (isVpnIfName([k UTF8String])) {
                    scopedVpnCount++;
                    if (![vpnNames containsObject:k]) [vpnNames addObject:k];
                }
            }
        }
    }
    NSString *vpnDesc = (vpnRoutedCount == 0 && scopedVpnCount == 0)
        ? @"none (0) | scoped=0"
        : [NSString stringWithFormat:@"%@ (%d) | scoped=%d", [vpnNames componentsJoinedByString:@","], vpnRoutedCount, scopedVpnCount];
    out[@"vpn_summary"] = vpnDesc;

    CNCopyIfsFn cnIfsFn = bypassHook ? (CNCopyIfsFn)dlsym(RTLD_DEFAULT, "CNCopySupportedInterfaces") : NULL;
    CNCopyNetFn cnNetFn = bypassHook ? (CNCopyNetFn)dlsym(RTLD_DEFAULT, "CNCopyCurrentNetworkInfo") : NULL;
    CFArrayRef ifs = cnIfsFn ? cnIfsFn() : CNCopySupportedInterfaces();
    if (ifs) {
        for (NSString *ifn in (__bridge NSArray *)ifs) {
            CFDictionaryRef info = cnNetFn ? cnNetFn((__bridge CFStringRef)ifn) : CNCopyCurrentNetworkInfo((__bridge CFStringRef)ifn);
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
#pragma clang diagnostic pop

static NSString *probeStatfsDiskAndFsid(BOOL bypassHook) {
    struct statfs sfs;
    memset(&sfs, 0, sizeof(sfs));
    StatfsFn fn = bypassHook ? (StatfsFn)dlsym(RTLD_DEFAULT, "statfs") : NULL;
    int rc = fn ? fn("/var/mobile", &sfs) : statfs("/var/mobile", &sfs);
    if (rc != 0 || sfs.f_bsize == 0) return @"(err)";
    unsigned long long totGB  = ((unsigned long long)sfs.f_blocks * (unsigned long long)sfs.f_bsize) >> 30;
    unsigned long long freeGB = ((unsigned long long)sfs.f_bavail * (unsigned long long)sfs.f_bsize) >> 30;
    return [NSString stringWithFormat:@"%lluGB / %lluGB | %08X:%08X",
            freeGB, totGB, (uint32_t)sfs.f_fsid.val[0], (uint32_t)sfs.f_fsid.val[1]];
}

static NSString *probeIOKitAcceleratorAndModel(void) {
    void *h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
    if (!h) return @"(no IOKit)";
    IOServiceMatchingFn fnMatch = (IOServiceMatchingFn)dlsym(h, "IOServiceMatching");
    IOServiceMatchingFn fnNameMatch = (IOServiceMatchingFn)dlsym(h, "IOServiceNameMatching");
    IOServiceGetMatchingServiceFn fnGetSvc = (IOServiceGetMatchingServiceFn)dlsym(h, "IOServiceGetMatchingService");
    IOObjectCopyClassFn fnCopyCls = (IOObjectCopyClassFn)dlsym(h, "IOObjectCopyClass");
    IORegCreateCFPropFn fnProp = (IORegCreateCFPropFn)dlsym(h, "IORegistryEntryCreateCFProperty");
    IOObjectReleaseFn fnRel = (IOObjectReleaseFn)dlsym(h, "IOObjectRelease");
    if (!fnMatch || !fnGetSvc || !fnCopyCls || !fnProp || !fnRel) return @"(err)";

    NSString *agxClass = @"(none)";
    io_object_t acc = 0;
    const char * const kGpuClasses[] = { "IOGPU", "AGXAccelerator", "IOAcceleratorES", "IOAccelerator" };
    for (size_t i = 0; i < sizeof(kGpuClasses) / sizeof(kGpuClasses[0]) && !acc; i++) {
        CFMutableDictionaryRef m = fnMatch(kGpuClasses[i]);
        if (m) acc = fnGetSvc(0, m);
    }
    if (!acc && fnNameMatch) {
        const char * const kGpuNames[] = { "sgx", "gpu" };
        for (size_t i = 0; i < sizeof(kGpuNames) / sizeof(kGpuNames[0]) && !acc; i++) {
            CFMutableDictionaryRef m = fnNameMatch(kGpuNames[i]);
            if (m) acc = fnGetSvc(0, m);
        }
    }
    if (acc) {
        CFStringRef clsRef = fnCopyCls(acc);
        if (clsRef) {
            agxClass = CFBridgingRelease(clsRef);
        }
        fnRel(acc);
    }

    NSString *ioModel = @"(none)";
    io_object_t plat = fnGetSvc(0, fnMatch("IOPlatformExpertDevice"));
    if (plat) {
        CFTypeRef mRef = fnProp(plat, CFSTR("model"), kCFAllocatorDefault, 0);
        if (mRef) {
            if (CFGetTypeID(mRef) == CFDataGetTypeID()) {
                const char *bytes = (const char *)CFDataGetBytePtr((CFDataRef)mRef);
                if (bytes && bytes[0]) ioModel = [NSString stringWithUTF8String:bytes] ?: @"(data)";
                CFRelease(mRef);
            } else if (CFGetTypeID(mRef) == CFStringGetTypeID()) {
                ioModel = CFBridgingRelease(mRef);
            } else {
                CFRelease(mRef);
            }
        }
        fnRel(plat);
    }
    return [NSString stringWithFormat:@"%@ | %@", agxClass, ioModel];
}

static NSString *probeStealthDladdrImps(void) {
    Method m1 = class_getInstanceMethod([UIDevice class], @selector(systemVersion));
    Method m2 = class_getClassMethod([NSTimeZone class], @selector(localTimeZone));
    Method m3 = class_getInstanceMethod([WKWebView class], @selector(customUserAgent));
    IMP imps[3] = {
        m1 ? method_getImplementation(m1) : NULL,
        m2 ? method_getImplementation(m2) : NULL,
        m3 ? method_getImplementation(m3) : NULL
    };
    int rcs[3] = {0, 0, 0};
    NSMutableArray<NSString *> *libs = [NSMutableArray arrayWithCapacity:3];
    BOOL allSystem = YES;
    for (int i = 0; i < 3; i++) {
        Dl_info info;
        memset(&info, 0, sizeof(info));
        int rc = imps[i] ? dladdr((const void *)imps[i], &info) : 0;
        rcs[i] = (rc != 0) ? 1 : 0;
        NSString *fn = (rc != 0 && info.dli_fname) ? [NSString stringWithUTF8String:info.dli_fname] : @"(null)";
        BOOL isSys = (rc != 0 && ([fn hasPrefix:@"/System/Library/"] || [fn hasPrefix:@"/usr/lib/"]) &&
                      ![fn localizedCaseInsensitiveContainsString:@"CoreDeviceSupport"]);
        if (!isSys) allSystem = NO;
        [libs addObject:[fn lastPathComponent] ?: @"(null)"];
    }
    return [NSString stringWithFormat:@"%@ | rc=%d,%d,%d | %@",
            allSystem ? @"CLEAN" : @"EXPOSED",
            rcs[0], rcs[1], rcs[2],
            [libs componentsJoinedByString:@","]];
}

static NSString *probeStealthDiskMachO(void) {
    NSString *exePath = [[NSBundle mainBundle] executablePath];
    if (!exePath.length) return @"ERR: no executablePath";
    NSData *data = [NSData dataWithContentsOfFile:exePath];
    if (!data || data.length < sizeof(struct mach_header_64)) return @"ERR: read failed";

    const uint8_t *bytes = (const uint8_t *)data.bytes;
    const struct mach_header_64 *mh = (const struct mach_header_64 *)bytes;
    if (mh->magic != MH_MAGIC_64) return @"ERR: not MH_MAGIC_64";

    NSMutableArray<NSString *> *bad = [NSMutableArray array];
    size_t off = sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < mh->ncmds && off + sizeof(struct load_command) <= data.length; i++) {
        const struct load_command *lc = (const struct load_command *)(bytes + off);
        if (lc->cmdsize < sizeof(struct load_command) || off + lc->cmdsize > data.length) break;
        if (lc->cmd == LC_LOAD_DYLIB || lc->cmd == LC_LOAD_WEAK_DYLIB || lc->cmd == LC_REEXPORT_DYLIB) {
            const struct dylib_command *dc = (const struct dylib_command *)lc;
            uint32_t stroff = dc->dylib.name.offset;
            if (stroff < lc->cmdsize) {
                size_t maxLen = lc->cmdsize - stroff;
                char buf[512] = {0};
                size_t cpy = maxLen < sizeof(buf) - 1 ? maxLen : sizeof(buf) - 1;
                memcpy(buf, (const char *)lc + stroff, cpy);
                NSString *dname = [NSString stringWithUTF8String:buf] ?: @"";
                if ([dname localizedCaseInsensitiveContainsString:@"CoreDeviceSupport"] ||
                    [dname localizedCaseInsensitiveContainsString:@"XoaInfo"] ||
                    [dname localizedCaseInsensitiveContainsString:@"Substrate"]) {
                    [bad addObject:[dname lastPathComponent]];
                }
            }
        }
        off += lc->cmdsize;
    }
    if (bad.count > 0) {
        return [NSString stringWithFormat:@"EXPOSED (%@) | %luB",
                [bad componentsJoinedByString:@","], (unsigned long)data.length];
    }
    return [NSString stringWithFormat:@"CLEAN (0 injected LC_LOAD_DYLIB) | %luB",
            (unsigned long)data.length];
}

static BOOL isUnreadableValue(NSString *v) {
    if (![v isKindOfClass:[NSString class]]) return YES;
    NSString *t = [v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (t.length == 0) return YES;
    return ([t isEqualToString:@"-"] ||
            [t isEqualToString:@"(nil)"] ||
            [t isEqualToString:@"(err)"] ||
            [t isEqualToString:@"(none)"] ||
            [t isEqualToString:@"(loading...)"] ||
            [t isEqualToString:@"(no MGCopyAnswer)"] ||
            [t isEqualToString:@"(no IOKit)"] ||
            [t isEqualToString:@"-1"] ||
            [t isEqualToString:@"-1.00"] ||
            [t isEqualToString:@"00000000-0000-0000-0000-000000000000"] ||
            [t isEqualToString:@"NO_WEBGL"] ||
            [t hasPrefix:@"ERR:"]);
}

static BOOL isStealthField(NSString *api) {
    return ([api hasPrefix:@"Stealth: "] || [api isEqualToString:@"VPN Tunnel (utun* / __SCOPED__)"]);
}

static NSString *evaluateFieldStatus(NSString *api, NSString *origVal, NSString *currVal) {
    if ([api isEqualToString:@"VPN Tunnel (utun* / __SCOPED__)"]) {
        return [currVal hasPrefix:@"none (0) | scoped=0"] ? @"STEALTH OK" : @"DETECTABLE";
    }
    if ([api hasPrefix:@"Stealth: "]) {
        if ([currVal hasPrefix:@"CLEAN"]) return @"STEALTH OK";
        if ([currVal hasPrefix:@"ERR:"]) return @"N/A";
        return @"DETECTABLE";
    }
    if (isUnreadableValue(currVal)) return @"N/A";
    if ([api isEqualToString:@"ASIdentifierManager.IDFA"] &&
        [origVal isEqualToString:@"00000000-0000-0000-0000-000000000000"] &&
        !isUnreadableValue(currVal)) {
        return @"FAKE OK";
    }
    if (isUnreadableValue(origVal)) return @"N/A";
    if ([[currVal lowercaseString] isEqualToString:[origVal lowercaseString]]) {
        return @"FAKE MISSING";
    }
    return @"FAKE OK";
}

@interface ProbeViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, WKNavigationDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *rows;
@property (nonatomic, strong) WKWebView *hiddenWebView;
@property (nonatomic, copy) NSString *webUA;
@property (nonatomic, copy) NSString *webGLInfo;
@property (nonatomic, assign) BOOL isFirstLaunchSession;
@property (nonatomic, assign) BOOL baselineSavedThisLaunch;
@property (nonatomic, assign) BOOL hookDetectedOnFirstLaunch;
@property (nonatomic, assign) BOOL didShowHookAlert;
@property (nonatomic, assign) BOOL viewHasAppeared;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *lastFakeFields;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *lastFakeCounts;
@end

@implementation ProbeViewController

- (BOOL)hasSavedOriginalBaseline {
    AccessFn realAcc = cdsRealAccess();
    if (realAcc) {
        return (realAcc([kOriginalLatestPath fileSystemRepresentation], R_OK) == 0);
    }
    return [[NSFileManager defaultManager] fileExistsAtPath:kOriginalLatestPath];
}

- (NSDictionary<NSString *, NSString *> *)loadSavedOriginalFields {
    NSData *data = nil;
    OpenFn realOpen = cdsRealOpen();
    if (realOpen) {
        int fd = realOpen([kOriginalLatestPath fileSystemRepresentation], O_RDONLY, 0);
        if (fd >= 0) {
            NSMutableData *m = [NSMutableData data];
            uint8_t buf[4096];
            ssize_t n = 0;
            while ((n = read(fd, buf, sizeof(buf))) > 0) {
                [m appendBytes:buf length:(NSUInteger)n];
            }
            close(fd);
            data = m;
        }
    }
    if (!data || data.length == 0) {
        data = [NSData dataWithContentsOfFile:kOriginalLatestPath];
    }
    if (!data || data.length == 0) return @{};
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if ([obj isKindOfClass:[NSDictionary class]]) {
        id fields = ((NSDictionary *)obj)[@"fields"];
        if ([fields isKindOfClass:[NSDictionary class]]) {
            return (NSDictionary *)fields;
        }
    }
    return @{};
}

- (BOOL)savePermanentOriginalBaseline:(NSDictionary<NSString *, NSString *> *)fields
                                 rows:(NSArray<NSDictionary *> *)rows {
    if ([self hasSavedOriginalBaseline]) {
        return NO; // Never overwrite permanent baseline
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:kProbeOutputDir withIntermediateDirectories:YES attributes:nil error:nil];

    NSDictionary *masterCfg = loadMasterConfigPlist();
    long long ts = (long long)[[NSDate date] timeIntervalSince1970];
    NSDictionary *payload = @{
        @"mode": @"original",
        @"timestamp": @(ts),
        @"hook_active_on_capture": @(self.hookDetectedOnFirstLaunch),
        @"plist_readable": @(masterCfg.count > 0),
        @"plist_option_trollfake": @([masterCfg[@"optionTrollFake"] boolValue]),
        @"field_count": @(rows.count),
        @"fields": fields ?: @{},
        @"rows": rows ?: @[]
    };

    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingPrettyPrinted error:nil];
    if (!jsonData) return NO;
    return [jsonData writeToFile:kOriginalLatestPath options:NSDataWritingWithoutOverwriting error:nil];
}

- (BOOL)saveFakeSnapshotJSON:(NSDictionary<NSString *, NSString *> *)fields
                        rows:(NSArray<NSDictionary *> *)rows
                      counts:(NSDictionary<NSString *, NSNumber *> *)counts {
    if (self.isFirstLaunchSession || rows.count == 0) {
        return NO;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:kProbeOutputDir withIntermediateDirectories:YES attributes:nil error:nil];

    NSDictionary *masterCfg = loadMasterConfigPlist();
    long long ts = (long long)[[NSDate date] timeIntervalSince1970];
    CGFloat brt = [UIScreen mainScreen].brightness;
    NSDictionary *payload = @{
        @"mode": @"fake",
        @"timestamp": @(ts),
        @"hook_active_on_capture": @(cdsIsHookActiveInProcess()),
        @"plist_readable": @(masterCfg.count > 0),
        @"plist_option_trollfake": @([masterCfg[@"optionTrollFake"] boolValue]),
        @"field_count": @(rows.count),
        @"status_counts": counts ?: @{},
        @"screen_brightness_extra": [NSString stringWithFormat:@"%.6f", (double)brt],
        @"fields": fields ?: @{},
        @"rows": rows ?: @[]
    };

    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingPrettyPrinted error:nil];
    if (!jsonData || jsonData.length == 0) return NO;

    OpenFn realOpen = cdsRealOpen();
    if (realOpen) {
        int fd = realOpen([kFakeLatestPath fileSystemRepresentation], O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (fd >= 0) {
            const uint8_t *bytes = (const uint8_t *)jsonData.bytes;
            NSUInteger rem = jsonData.length;
            NSUInteger off = 0;
            while (rem > 0) {
                ssize_t w = write(fd, bytes + off, rem);
                if (w <= 0) break;
                off += (NSUInteger)w;
                rem -= (NSUInteger)w;
            }
            close(fd);
            if (rem == 0) return YES;
        }
    }
    return [jsonData writeToFile:kFakeLatestPath options:NSDataWritingAtomic error:nil];
}

- (void)onAppDidEnterBackground {
    if (!self.isFirstLaunchSession && self.rows.count > 0) {
        [self saveFakeSnapshotJSON:self.lastFakeFields rows:self.rows counts:self.lastFakeCounts];
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"DeviceProbe (68)";
    self.view.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.12 alpha:1.0];
    self.rows = [NSMutableArray array];
    self.webUA = @"(loading...)";
    self.webGLInfo = @"(loading...)";

    self.isFirstLaunchSession = ![self hasSavedOriginalBaseline];
    if (self.isFirstLaunchSession) {
        self.hookDetectedOnFirstLaunch = cdsIsHookActiveInProcess();
    }

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                                                          target:self
                                                                                          action:@selector(onReloadTapped)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Copy"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(onCopy)];

    self.summaryLabel = [[UILabel alloc] init];
    self.summaryLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.summaryLabel.numberOfLines = 0;
    self.summaryLabel.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightBold];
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

    [self runProbeAllowBaselineSave:NO];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onAppDidEnterBackground)
                                                 name:UIApplicationDidEnterBackgroundNotification
                                               object:nil];

    if (self.isFirstLaunchSession) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf && strongSelf.isFirstLaunchSession && !strongSelf.baselineSavedThisLaunch) {
                [strongSelf runProbeAllowBaselineSave:YES];
            }
        });
    } else {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf && !strongSelf.isFirstLaunchSession) {
                [strongSelf runProbeAllowBaselineSave:YES];
            }
        });
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    self.viewHasAppeared = YES;
    [self presentFirstLaunchHookWarningIfNeeded];
}

- (void)presentFirstLaunchHookWarningIfNeeded {
    if (!self.isFirstLaunchSession || !self.hookDetectedOnFirstLaunch || self.didShowHookAlert || !self.viewHasAppeared) {
        return;
    }
    self.didShowHookAlert = YES;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"⚠️ Hook đang bật khi lấy máy gốc!"
        message:@"Phát hiện CoreDeviceSupport đang hoạt động, nên baseline máy gốc vừa lưu có thể bị nhiễm giá trị fake.\n\nVui lòng tắt TrollFake, xoá file:\n/var/mobile/Media/DelInfo/DeviceProbe/original_latest.json\nrồi mở lại DeviceProbe."
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đã hiểu" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    [webView evaluateJavaScript:@"navigator.userAgent" completionHandler:^(id res, NSError *err) {
        if ([res isKindOfClass:[NSString class]]) self.webUA = res;
        [webView evaluateJavaScript:@"(function(){try{var c=document.createElement('canvas');var g=c.getContext('webgl')||c.getContext('experimental-webgl');if(!g)return 'NO_WEBGL';var d=g.getExtension('WEBGL_debug_renderer_info');return d?(g.getParameter(d.UNMASKED_VENDOR_WEBGL)+' | '+g.getParameter(d.UNMASKED_RENDERER_WEBGL)):g.getParameter(g.RENDERER);}catch(e){return 'ERR:'+e;}})()" completionHandler:^(id gl, NSError *e2) {
            if ([gl isKindOfClass:[NSString class]]) self.webGLInfo = gl;
            [self runProbeAllowBaselineSave:YES];
        }];
    }];
}

- (void)onReloadTapped {
    if ([self hasSavedOriginalBaseline]) {
        self.isFirstLaunchSession = NO;
    }
    [self.hiddenWebView loadHTMLString:@"<html><body></body></html>" baseURL:nil];
    [self runProbeAllowBaselineSave:NO];
}

- (NSArray<NSDictionary *> *)collectAllFieldsBypassHook:(BOOL)bypassHook
                                                 outMap:(NSMutableDictionary<NSString *, NSString *> *)outMap {
    NSMutableArray<NSDictionary *> *collected = [NSMutableArray arrayWithCapacity:68];
    void (^addField)(NSString *, NSString *) = ^(NSString *api, NSString *val) {
        NSString *safeVal = val ?: @"(nil)";
        [collected addObject:@{@"api": api, @"actual": safeVal}];
        if (outMap) outMap[api] = safeVal;
    };

    // 1. uname, sysctl, RAM Jetsam & Metal GPU (16 + 5 = 21 fields)
    struct utsname u = {0};
    unameProbe(&u, bypassHook);
    addField(@"uname.machine", [NSString stringWithUTF8String:u.machine]);
    addField(@"uname.release", [NSString stringWithUTF8String:u.release]);
    addField(@"uname.version", [NSString stringWithUTF8String:u.version]);
    addField(@"sysctl hw.machine", sysctlStringProbe("hw.machine", bypassHook));
    addField(@"sysctl hw.model", sysctlStringProbe("hw.model", bypassHook));
    addField(@"sysctl kern.osversion", sysctlStringProbe("kern.osversion", bypassHook));
    addField(@"sysctl kern.osrelease", sysctlStringProbe("kern.osrelease", bypassHook));
    addField(@"sysctl kern.version", sysctlStringProbe("kern.version", bypassHook));
    addField(@"sysctl hw.ncpu", [NSString stringWithFormat:@"%lld", sysctlInt64Probe("hw.ncpu", bypassHook)]);
    addField(@"sysctl hw.cputype", [NSString stringWithFormat:@"%lld", sysctlInt64Probe("hw.cputype", bypassHook)]);
    addField(@"sysctl hw.cpusubtype", [NSString stringWithFormat:@"%lld", sysctlInt64Probe("hw.cpusubtype", bypassHook)]);
    uint32_t cpuFam = 0;
    BOOL hasCpuFam = sysctlUInt32Probe("hw.cpufamily", bypassHook, &cpuFam);
    addField(@"sysctl hw.cpufamily (HEX)", hasCpuFam ? [NSString stringWithFormat:@"0x%08X", cpuFam] : @"(err)");
    addField(@"sysctl hw.l2cachesize (MB)", [NSString stringWithFormat:@"%lld", sysctlInt64Probe("hw.l2cachesize", bypassHook) / (1024LL * 1024LL)]);
    addField(@"sysctl hw.l1dcachesize (KB)", [NSString stringWithFormat:@"%lld", sysctlInt64Probe("hw.l1dcachesize", bypassHook) / 1024LL]);
    addField(@"sysctl hw.l1icachesize (KB)", [NSString stringWithFormat:@"%lld", sysctlInt64Probe("hw.l1icachesize", bypassHook) / 1024LL]);
    long long rawMem = sysctlInt64Probe("hw.memsize", bypassHook);
    long long memGB = (rawMem > 0) ? ((rawMem + (512LL * 1024LL * 1024LL)) >> 30) : -1;
    addField(@"sysctl hw.memsize (GB)", [NSString stringWithFormat:@"%lld", memGB]);
    addField(@"sysctl hw.memsize (Bytes)", [NSString stringWithFormat:@"%lld", rawMem]);
    addField(@"NSProcessInfo.physicalMemory (Bytes)", [NSString stringWithFormat:@"%llu", [NSProcessInfo processInfo].physicalMemory]);
    size_t availBytes = os_proc_available_memory();
    addField(@"os_proc_available_memory (MB)", [NSString stringWithFormat:@"%llu", (unsigned long long)(availBytes >> 20)]);
    addField(@"sysctl kern.boottime", [NSString stringWithFormat:@"%lld", sysctlBootTimeProbe(bypassHook)]);
    id<MTLDevice> mtlDev = MTLCreateSystemDefaultDevice();
    NSString *mtlInfo = mtlDev
        ? [NSString stringWithFormat:@"%@ | Apple8:%@", mtlDev.name ?: @"(nil)", [mtlDev supportsFamily:(MTLGPUFamily)1008] ? @"YES" : @"NO"]
        : @"(nil)";
    addField(@"MTLDevice.name | Apple8", mtlInfo);

    // 2. UIDevice & UIScreen (8 fields)
    UIDevice *dev = [UIDevice currentDevice];
    dev.batteryMonitoringEnabled = YES;
    addField(@"UIDevice.name", dev.name);
    addField(@"UIDevice.systemVersion", dev.systemVersion);
    addField(@"UIDevice.identifierForVendor", dev.identifierForVendor.UUIDString ?: @"(nil)");
    addField(@"UIDevice.batteryLevel", [NSString stringWithFormat:@"%.2f", dev.batteryLevel]);
    addField(@"UIDevice.batteryState", [NSString stringWithFormat:@"%ld", (long)dev.batteryState]);
    CGRect sb = [UIScreen mainScreen].bounds;
    addField(@"UIScreen.width", [NSString stringWithFormat:@"%.0f", sb.size.width]);
    addField(@"UIScreen.height", [NSString stringWithFormat:@"%.0f", sb.size.height]);
    addField(@"UIScreen.scale", [NSString stringWithFormat:@"%.0f", [UIScreen mainScreen].scale]);

    // 3. Telephony / Carrier (5 fields)
    CTTelephonyNetworkInfo *netInfo = [[CTTelephonyNetworkInfo alloc] init];
    CTCarrier *carrier = netInfo.serviceSubscriberCellularProviders.allValues.firstObject;
    NSString *radio = netInfo.serviceCurrentRadioAccessTechnology.allValues.firstObject ?: @"(nil)";
    addField(@"CTCarrier.carrierName", carrier.carrierName ?: @"(nil)");
    addField(@"CTCarrier.MCC", carrier.mobileCountryCode ?: @"(nil)");
    addField(@"CTCarrier.MNC", carrier.mobileNetworkCode ?: @"(nil)");
    addField(@"CTCarrier.ISO", carrier.isoCountryCode ?: @"(nil)");
    addField(@"CTRadioAccessTechnology", radio);

    // 4. Locale / Timezone / Network / IDFA / Storage / Frameworks (13 + 2 = 15 fields)
    NSLocale *loc = [NSLocale currentLocale];
    NSTimeZone *tz = [NSTimeZone localTimeZone];
    NSDictionary *net = getNetInterfacesInfoProbe(bypassHook);
    addField(@"NSLocale.localeIdentifier", loc.localeIdentifier ?: @"(nil)");
    addField(@"NSTimeZone.name", tz.name ?: @"(nil)");
    addField(@"NSTimeZone.secondsFromGMT", [NSString stringWithFormat:@"%ld", (long)tz.secondsFromGMT]);
    addField(@"getifaddrs IPv4", net[@"ipv4"] ?: @"(none)");
    addField(@"getifaddrs IPv4Mask", net[@"mask"] ?: @"(none)");
    addField(@"getifaddrs IPv6 (en0)", net[@"ipv6"] ?: @"(none)");
    addField(@"getifaddrs IPv6 (awdl0)", net[@"awdl6"] ?: @"(none)");
    addField(@"Wi-Fi SSID", net[@"ssid"] ?: @"(nil)");
    addField(@"Wi-Fi BSSID", net[@"bssid"] ?: @"(nil)");
    addField(@"VPN Tunnel (utun* / __SCOPED__)", net[@"vpn_summary"] ?: @"none (0) | scoped=0");
    addField(@"ASIdentifierManager.IDFA", [[ASIdentifierManager sharedManager].advertisingIdentifier UUIDString] ?: @"(nil)");

    NSString *cfnVer = [NSBundle bundleWithIdentifier:@"com.apple.CFNetwork"].infoDictionary[@"CFBundleVersion"] ?: @"(nil)";
    NSString *wkVer = [NSBundle bundleWithIdentifier:@"com.apple.WebKit"].infoDictionary[@"CFBundleVersion"] ?: @"(nil)";
    addField(@"CFNetwork.CFBundleVersion", cfnVer);
    addField(@"WebKit.CFBundleVersion", wkVer);

    NSDictionary *fs = [[NSFileManager defaultManager] attributesOfFileSystemForPath:NSHomeDirectory() error:nil];
    unsigned long long fSize = [fs[NSFileSystemSize] unsignedLongLongValue] / (1024ULL * 1024ULL * 1024ULL);
    unsigned long long fFree = [fs[NSFileSystemFreeSize] unsignedLongLongValue] / (1024ULL * 1024ULL * 1024ULL);
    addField(@"NSFileManager Disk (Free/Total)", [NSString stringWithFormat:@"%lluGB / %lluGB", fFree, fSize]);
    addField(@"statfs Disk & f_fsid (HEX)", probeStatfsDiskAndFsid(bypassHook));

    // 5. MobileGestalt & IOKit (14 + 1 = 15 fields)
    NSString *ecidStr = mgAnswer(@"UniqueChipID");
    NSString *ecidHex = [ecidStr longLongValue] > 0 ? [NSString stringWithFormat:@"%014llX", [ecidStr longLongValue]] : @"(nil)";
    addField(@"MG SerialNumber", mgAnswer(@"SerialNumber"));
    addField(@"MG UniqueDeviceID (UDID)", mgAnswer(@"UniqueDeviceID"));
    addField(@"MG IMEI", mgAnswer(@"InternationalMobileEquipmentIdentity"));
    addField(@"MG IMEI2", mgAnswer(@"InternationalMobileEquipmentIdentity2"));
    addField(@"MG MEID", mgAnswer(@"MobileEquipmentIdentifier"));
    addField(@"MG WifiAddress (MAC)", mgAnswer(@"WifiAddress"));
    addField(@"MG BluetoothAddress", mgAnswer(@"BluetoothAddress"));
    addField(@"MG UniqueChipID (ECID)", ecidStr);
    addField(@"MG UniqueChipID (HEX)", ecidHex);
    addField(@"MG ProductType", mgAnswer(@"ProductType"));
    addField(@"MG MarketingName", mgAnswer(@"MarketingName"));
    addField(@"MG HardwarePlatform", mgAnswer(@"HardwarePlatform"));
    addField(@"MG BuildVersion", mgAnswer(@"BuildVersion"));
    addField(@"MG PlatformUUID", mgAnswer(@"PlatformUUID"));
    addField(@"IOKit IOAccelerator | model", probeIOKitAcceleratorAndModel());

    // 6. WebView (2 fields)
    addField(@"WKWebView navigator.userAgent", self.webUA);
    addField(@"WKWebView WebGL Renderer", self.webGLInfo);

    // 7. Stealth & Anti-Tamper Integrity (2 fields -> Total = 68 fields)
    addField(@"Stealth: dladdr(UIDevice+WKWebView IMP)", probeStealthDladdrImps());
    addField(@"Stealth: Disk Mach-O LC_LOAD_DYLIB", probeStealthDiskMachO());

    return collected;
}

- (void)runProbeAllowBaselineSave:(BOOL)allowSave {
    [self.rows removeAllObjects];

    if (self.isFirstLaunchSession) {
        NSMutableDictionary<NSString *, NSString *> *firstMap = [NSMutableDictionary dictionary];
        NSArray<NSDictionary *> *collected = [self collectAllFieldsBypassHook:YES outMap:firstMap];

        for (NSDictionary *item in collected) {
            NSString *api = item[@"api"];
            NSString *val = item[@"actual"];
            [self.rows addObject:@{
                @"api": api,
                @"actual": val,
                @"original": val,
                @"status": @"ORIGINAL"
            }];
        }

        if (allowSave && !self.baselineSavedThisLaunch) {
            if ([self savePermanentOriginalBaseline:firstMap rows:self.rows]) {
                self.baselineSavedThisLaunch = YES;
            }
            [self presentFirstLaunchHookWarningIfNeeded];
        }

        if (self.baselineSavedThisLaunch) {
            self.summaryLabel.text = [NSString stringWithFormat:@"📥 Đã lưu máy gốc lần đầu | %lu trường",
                                      (unsigned long)self.rows.count];
            self.summaryLabel.textColor = [UIColor systemCyanColor];
        } else if (!allowSave) {
            self.summaryLabel.text = [NSString stringWithFormat:@"⏳ Đang lấy máy gốc lần đầu | %lu trường...",
                                      (unsigned long)self.rows.count];
            self.summaryLabel.textColor = [UIColor systemCyanColor];
        } else {
            self.summaryLabel.text = @"❌ Lỗi lưu original_latest.json (kiểm tra no-sandbox)";
            self.summaryLabel.textColor = [UIColor systemRedColor];
        }
        [self.tableView reloadData];
        return;
    }

    NSDictionary<NSString *, NSString *> *origFields = [self loadSavedOriginalFields];
    NSMutableDictionary<NSString *, NSString *> *currMap = [NSMutableDictionary dictionary];
    NSArray<NSDictionary *> *collected = [self collectAllFieldsBypassHook:NO outMap:currMap];

    NSInteger cntOK = 0, cntStealthOK = 0, cntMissing = 0, cntDetectable = 0, cntNA = 0;
    for (NSDictionary *item in collected) {
        NSString *api = item[@"api"];
        NSString *currVal = item[@"actual"];
        NSString *origVal = origFields[api] ?: @"-";
        NSString *status = evaluateFieldStatus(api, origVal, currVal);

        if ([status isEqualToString:@"FAKE OK"]) cntOK++;
        else if ([status isEqualToString:@"STEALTH OK"]) cntStealthOK++;
        else if ([status isEqualToString:@"FAKE MISSING"]) cntMissing++;
        else if ([status isEqualToString:@"DETECTABLE"]) cntDetectable++;
        else cntNA++;

        [self.rows addObject:@{
            @"api": api,
            @"actual": currVal,
            @"original": origVal,
            @"status": status
        }];
    }

    NSDictionary<NSString *, NSNumber *> *countsDict = @{
        @"FAKE_OK": @(cntOK),
        @"STEALTH_OK": @(cntStealthOK),
        @"FAKE_MISSING": @(cntMissing),
        @"DETECTABLE": @(cntDetectable),
        @"NA": @(cntNA)
    };
    self.lastFakeFields = currMap;
    self.lastFakeCounts = countsDict;

    self.summaryLabel.text = [NSString stringWithFormat:@"✅ OK: %ld  |  🛡️ STEALTH: %ld  |  ❌ MISS: %ld (🚨%ld)  |  ⚪ N/A: %ld",
                              (long)cntOK, (long)cntStealthOK, (long)(cntMissing + cntDetectable), (long)cntDetectable, (long)cntNA];
    self.summaryLabel.textColor = (cntDetectable == 0 && cntOK > 0)
        ? [UIColor systemGreenColor]
        : (cntDetectable > 0 ? [UIColor systemRedColor] : [UIColor systemYellowColor]);
    [self.tableView reloadData];

    if (allowSave) {
        [self saveFakeSnapshotJSON:self.lastFakeFields rows:self.rows counts:countsDict];
    }
}

- (void)onCopy {
    NSMutableString *out = [NSMutableString stringWithFormat:@"%@\n\n", self.summaryLabel.text ?: @""];
    for (NSDictionary *r in self.rows) {
        [out appendFormat:@"[%@] %@\n  API     : %@\n  Original: %@  |  Kết quả: %@\n",
            r[@"status"], r[@"api"], r[@"actual"], r[@"original"], r[@"status"]];
    }
    [UIPasteboard generalPasteboard].string = out;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Đã copy"
                                                                message:@"Đã sao chép toàn bộ báo cáo 68 trường vào Clipboard."
                                                         preferredStyle:UIAlertControllerStyleAlert];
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
    NSString *icon = @"⚪";
    UIColor *color = [UIColor systemGrayColor];
    if ([st isEqualToString:@"FAKE OK"]) {
        icon = @"✅";
        color = [UIColor systemGreenColor];
    } else if ([st isEqualToString:@"STEALTH OK"]) {
        icon = @"🛡️";
        color = [UIColor systemGreenColor];
    } else if ([st isEqualToString:@"FAKE MISSING"]) {
        icon = @"❌";
        color = [UIColor systemOrangeColor];
    } else if ([st isEqualToString:@"DETECTABLE"]) {
        icon = @"🚨";
        color = [UIColor systemRedColor];
    } else if ([st isEqualToString:@"ORIGINAL"]) {
        icon = @"📥";
        color = [UIColor systemCyanColor];
    }
    cell.textLabel.text = [NSString stringWithFormat:@"%@ [%@] %@", icon, st, r[@"api"]];
    cell.textLabel.textColor = color;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"API     : %@\nOriginal: %@  |  Kết quả: %@",
                                 r[@"actual"], r[@"original"], st];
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
