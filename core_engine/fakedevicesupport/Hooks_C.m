#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <SystemConfiguration/CaptiveNetwork.h>
#import "Config.h"
#import "FishHook.h"
#import "Hooks_C.h"

#include <arpa/inet.h>
#include <dlfcn.h>
#include <errno.h>
#include <ifaddrs.h>
#include <mach-o/dyld.h>
#include <net/if.h>
#include <netinet/in.h>
#include <stdint.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/utsname.h>
#include <unistd.h>

/* Original function pointers */
static int (*cds_orig_uname)(struct utsname *) = NULL;
static int (*cds_orig_sysctlbyname)(const char *, void *, size_t *, void *, size_t) = NULL;
static int (*cds_orig_sysctl)(int *, u_int, void *, size_t *, void *, size_t) = NULL;
static int (*cds_orig_getifaddrs)(struct ifaddrs **) = NULL;
static CFDictionaryRef (*cds_orig_cn_copy)(CFStringRef) = NULL;
static CFArrayRef (*cds_orig_cn_ifs)(void) = NULL;
static int (*cds_orig_lstat)(const char *, struct stat *) = NULL;
static int (*cds_orig_stat)(const char *, struct stat *) = NULL;
static int (*cds_orig_access)(const char *, int) = NULL;
static int (*cds_orig_connect)(int, const struct sockaddr *, socklen_t) = NULL;
static CFTypeRef (*cds_orig_cfbundle_get)(CFBundleRef, CFStringRef) = NULL;
static CFDictionaryRef (*cds_orig_cfbundle_dict)(CFBundleRef) = NULL;
static CFTypeRef (*cds_orig_mg_get)(CFStringRef) = NULL;
static CFTypeRef (*cds_orig_mg_get_err)(CFStringRef, int *) = NULL;
static void *(*cds_orig_lookup_symbol)(void *, const char *) = NULL;
static uint32_t (*cds_orig_image_count)(void) = NULL;
static const char *(*cds_orig_get_image_name)(uint32_t) = NULL;
static const struct mach_header *(*cds_orig_get_image_header)(uint32_t) = NULL;
static intptr_t (*cds_orig_get_image_slide)(uint32_t) = NULL;
static int (*cds_orig_dladdr)(const void *, Dl_info *) = NULL;

/* 2.1 uname wrapper */
static int cds_wrap_uname(struct utsname *buf) {
    int rc = cds_orig_uname ? cds_orig_uname(buf) : -1;
    if (rc != 0 || !buf || !g_cds_cfg.enabled) {
        return rc;
    }
    if (g_cds_cfg.optFakeModel && g_cds_cfg.fakeModel[0]) {
        strlcpy(buf->machine, g_cds_cfg.fakeModel, sizeof(buf->machine));
    }
    if (g_cds_cfg.optFakeVersion) {
        if (g_cds_cfg.fakeDarwinRel[0]) {
            strlcpy(buf->release, g_cds_cfg.fakeDarwinRel, sizeof(buf->release));
        }
        if (g_cds_cfg.fakeDarwinStr[0]) {
            strlcpy(buf->version, g_cds_cfg.fakeDarwinStr, sizeof(buf->version));
        }
    }
    if (g_cds_cfg.optFakeName && g_cds_cfg.fakeName[0]) {
        strlcpy(buf->nodename, g_cds_cfg.fakeName, sizeof(buf->nodename));
    }
    return 0;
}

/* Helper writers for sysctl buffers */
static int cds_write_sysctl_str(const char *val, void *oldp, size_t *oldlenp) {
    if (!val || !val[0]) return -1;
    size_t need = strlen(val) + 1;
    if (!oldp) {
        if (oldlenp) *oldlenp = need;
        return 0;
    }
    if (!oldlenp || *oldlenp == 0) {
        errno = ENOMEM;
        return -1;
    }
    size_t avail = *oldlenp;
    size_t copy_len = (need <= avail) ? (need - 1) : (avail - 1);
    memcpy(oldp, val, copy_len);
    ((char *)oldp)[copy_len] = '\0';
    *oldlenp = copy_len + 1;
    if (need > avail) {
        errno = ENOMEM;
        return -1;
    }
    return 0;
}

static int cds_write_sysctl_i32(int32_t val, void *oldp, size_t *oldlenp) {
    if (!oldp) {
        if (oldlenp) *oldlenp = sizeof(int32_t);
        return 0;
    }
    if (!oldlenp || *oldlenp < sizeof(int32_t)) {
        errno = ENOMEM;
        return -1;
    }
    if (*oldlenp == sizeof(int64_t)) {
        int64_t v64 = (int64_t)val;
        memcpy(oldp, &v64, sizeof(int64_t));
        *oldlenp = sizeof(int32_t);
        return 0;
    }
    memcpy(oldp, &val, sizeof(int32_t));
    *oldlenp = sizeof(int32_t);
    return 0;
}

static int cds_write_sysctl_u64(uint64_t val, void *oldp, size_t *oldlenp) {
    if (!oldp) {
        if (oldlenp) *oldlenp = sizeof(uint64_t);
        return 0;
    }
    if (!oldlenp || *oldlenp < sizeof(uint64_t)) {
        if (oldlenp && *oldlenp == sizeof(uint32_t)) {
            uint32_t v32 = (uint32_t)val;
            memcpy(oldp, &v32, sizeof(uint32_t));
            return 0;
        }
        errno = ENOMEM;
        return -1;
    }
    memcpy(oldp, &val, sizeof(uint64_t));
    *oldlenp = sizeof(uint64_t);
    return 0;
}

static int cds_handle_sysctl_key(const char *name, void *oldp, size_t *oldlenp, bool *handled) {
    *handled = false;
    if (!name || !g_cds_cfg.enabled || (oldlenp == NULL && oldp != NULL)) {
        return -1;
    }

    if (g_cds_cfg.optFakeModel) {
        if ((strcmp(name, "hw.machine") == 0 || strcmp(name, "hw.product") == 0) && g_cds_cfg.fakeModel[0]) {
            *handled = true;
            return cds_write_sysctl_str(g_cds_cfg.fakeModel, oldp, oldlenp);
        }
        if ((strcmp(name, "hw.model") == 0 || strcmp(name, "hw.target") == 0) && g_cds_cfg.fakeInterModel[0]) {
            *handled = true;
            return cds_write_sysctl_str(g_cds_cfg.fakeInterModel, oldp, oldlenp);
        }
        if ((strcmp(name, "hw.ncpu") == 0 ||
             strcmp(name, "hw.physicalcpu") == 0 ||
             strcmp(name, "hw.physicalcpu_max") == 0 ||
             strcmp(name, "hw.logicalcpu") == 0 ||
             strcmp(name, "hw.logicalcpu_max") == 0 ||
             strcmp(name, "hw.availcpu") == 0) && g_cds_cfg.fakeCPUCores > 0) {
            *handled = true;
            return cds_write_sysctl_i32(g_cds_cfg.fakeCPUCores, oldp, oldlenp);
        }
        if (strcmp(name, "hw.cputype") == 0 && g_cds_cfg.fakeCPUType > 0) {
            *handled = true;
            return cds_write_sysctl_i32(g_cds_cfg.fakeCPUType, oldp, oldlenp);
        }
        if (strcmp(name, "hw.cpusubtype") == 0 && g_cds_cfg.fakeCPUSubType > 0) {
            *handled = true;
            return cds_write_sysctl_i32(g_cds_cfg.fakeCPUSubType, oldp, oldlenp);
        }
        if (strcmp(name, "hw.l2cachesize") == 0 && g_cds_cfg.fakeCPUl2MB > 0) {
            *handled = true;
            return cds_write_sysctl_u64((uint64_t)g_cds_cfg.fakeCPUl2MB * 1024ULL * 1024ULL, oldp, oldlenp);
        }
        if (strcmp(name, "hw.l1dcachesize") == 0 && g_cds_cfg.fakeCPUldKB > 0) {
            *handled = true;
            return cds_write_sysctl_u64((uint64_t)g_cds_cfg.fakeCPUldKB * 1024ULL, oldp, oldlenp);
        }
        if (strcmp(name, "hw.l1icachesize") == 0 && g_cds_cfg.fakeCPUliKB > 0) {
            *handled = true;
            return cds_write_sysctl_u64((uint64_t)g_cds_cfg.fakeCPUliKB * 1024ULL, oldp, oldlenp);
        }
        if (strcmp(name, "hw.memsize") == 0 && g_cds_cfg.fakeMemoryGB > 0) {
            *handled = true;
            return cds_write_sysctl_u64((uint64_t)g_cds_cfg.fakeMemoryGB * 1024ULL * 1024ULL * 1024ULL, oldp, oldlenp);
        }
    }

    if (g_cds_cfg.optFakeVersion) {
        if (strcmp(name, "kern.osversion") == 0 && g_cds_cfg.fakeVersionCode[0]) {
            *handled = true;
            return cds_write_sysctl_str(g_cds_cfg.fakeVersionCode, oldp, oldlenp);
        }
        if (strcmp(name, "kern.osrelease") == 0 && g_cds_cfg.fakeDarwinRel[0]) {
            *handled = true;
            return cds_write_sysctl_str(g_cds_cfg.fakeDarwinRel, oldp, oldlenp);
        }
        if (strcmp(name, "kern.version") == 0 && g_cds_cfg.fakeDarwinStr[0]) {
            *handled = true;
            return cds_write_sysctl_str(g_cds_cfg.fakeDarwinStr, oldp, oldlenp);
        }
    }

    if (g_cds_cfg.optFakeName && strcmp(name, "kern.hostname") == 0 && g_cds_cfg.fakeName[0]) {
        *handled = true;
        return cds_write_sysctl_str(g_cds_cfg.fakeName, oldp, oldlenp);
    }

    if (strcmp(name, "kern.bootsessionuuid") == 0 && g_cds_cfg.fakeSession[0]) {
        *handled = true;
        return cds_write_sysctl_str(g_cds_cfg.fakeSession, oldp, oldlenp);
    }

    if (strcmp(name, "kern.boottime") == 0 && g_cds_cfg.fakeBootTime > 0) {
        *handled = true;
        struct timeval bt;
        memset(&bt, 0, sizeof(bt));
        bt.tv_sec = (__darwin_time_t)g_cds_cfg.fakeBootTime;
        bt.tv_usec = 0;
        if (!oldp) {
            if (oldlenp) *oldlenp = sizeof(bt);
            return 0;
        }
        if (!oldlenp || *oldlenp < sizeof(bt)) {
            errno = ENOMEM;
            return -1;
        }
        memcpy(oldp, &bt, sizeof(bt));
        *oldlenp = sizeof(bt);
        return 0;
    }

    return -1;
}

/* 2.2 sysctlbyname + sysctl wrappers */
static int cds_wrap_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (g_cds_cfg.enabled && newp == NULL && newlen == 0) {
        bool handled = false;
        int rc = cds_handle_sysctl_key(name, oldp, oldlenp, &handled);
        if (handled) {
            return rc;
        }
    }
    return cds_orig_sysctlbyname ? cds_orig_sysctlbyname(name, oldp, oldlenp, newp, newlen) : -1;
}

static int cds_wrap_sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (g_cds_cfg.enabled && name != NULL && namelen >= 2 && newp == NULL && newlen == 0) {
        const char *mapped = NULL;
        if (name[0] == CTL_HW) {
            switch (name[1]) {
                case HW_MACHINE:      mapped = "hw.machine"; break;
                case HW_MODEL:        mapped = "hw.model"; break;
                case HW_NCPU:         mapped = "hw.ncpu"; break;
                case HW_AVAILCPU:     mapped = "hw.availcpu"; break;
                case HW_MEMSIZE:      mapped = "hw.memsize"; break;
                case HW_L1ICACHESIZE: mapped = "hw.l1icachesize"; break;
                case HW_L1DCACHESIZE: mapped = "hw.l1dcachesize"; break;
                case HW_L2CACHESIZE:  mapped = "hw.l2cachesize"; break;
                default: break;
            }
        } else if (name[0] == CTL_KERN) {
            switch (name[1]) {
                case KERN_OSRELEASE: mapped = "kern.osrelease"; break;
                case KERN_OSVERSION: mapped = "kern.osversion"; break;
                case KERN_VERSION:   mapped = "kern.version"; break;
                case KERN_HOSTNAME:  mapped = "kern.hostname"; break;
                case KERN_BOOTTIME:  mapped = "kern.boottime"; break;
                default: break;
            }
        }
        if (mapped) {
            bool handled = false;
            int rc = cds_handle_sysctl_key(mapped, oldp, oldlenp, &handled);
            if (handled) {
                return rc;
            }
        }
    }
    return cds_orig_sysctl ? cds_orig_sysctl(name, namelen, oldp, oldlenp, newp, newlen) : -1;
}

/* 2.3 getifaddrs wrapper */
static int cds_wrap_getifaddrs(struct ifaddrs **ifap) {
    int rc = cds_orig_getifaddrs ? cds_orig_getifaddrs(ifap) : -1;
    if (rc != 0 || !ifap || !(*ifap) || !g_cds_cfg.enabled) {
        return rc;
    }

    for (struct ifaddrs *ifa = *ifap; ifa != NULL; ifa = ifa->ifa_next) {
        if (!ifa->ifa_name || !ifa->ifa_addr) continue;

        bool is_en0 = (strcmp(ifa->ifa_name, "en0") == 0);
        bool is_pdp = (strcmp(ifa->ifa_name, "pdp_ip0") == 0);
        bool is_awdl = (strcmp(ifa->ifa_name, "awdl0") == 0);

        if ((is_en0 || is_pdp) && ifa->ifa_addr->sa_family == AF_INET) {
            if (g_cds_cfg.fakeIPv4[0]) {
                struct sockaddr_in *sin = (struct sockaddr_in *)ifa->ifa_addr;
                inet_pton(AF_INET, g_cds_cfg.fakeIPv4, &sin->sin_addr);
            }
            if (g_cds_cfg.fakeIPv4Mask[0] && ifa->ifa_netmask && ifa->ifa_netmask->sa_family == AF_INET) {
                struct sockaddr_in *mask = (struct sockaddr_in *)ifa->ifa_netmask;
                inet_pton(AF_INET, g_cds_cfg.fakeIPv4Mask, &mask->sin_addr);
            }
        } else if (is_en0 && ifa->ifa_addr->sa_family == AF_INET6 && g_cds_cfg.fakeIPv6[0]) {
            struct sockaddr_in6 *sin6 = (struct sockaddr_in6 *)ifa->ifa_addr;
            inet_pton(AF_INET6, g_cds_cfg.fakeIPv6, &sin6->sin6_addr);
        } else if (is_awdl && ifa->ifa_addr->sa_family == AF_INET6 && g_cds_cfg.fakeIPawdv6[0]) {
            struct sockaddr_in6 *sin6 = (struct sockaddr_in6 *)ifa->ifa_addr;
            inet_pton(AF_INET6, g_cds_cfg.fakeIPawdv6, &sin6->sin6_addr);
        }
    }
    return 0;
}

/* 2.4 CNCopyCurrentNetworkInfo & CNCopySupportedInterfaces wrappers */
static CFArrayRef cds_wrap_cn_ifs(void) {
    CFArrayRef orig = cds_orig_cn_ifs ? cds_orig_cn_ifs() : NULL;
    if (!g_cds_cfg.enabled || !g_cds_cfg.fakeSSID[0]) {
        return orig;
    }
    if (orig && CFArrayGetCount(orig) > 0) {
        return orig;
    }
    if (orig) CFRelease(orig);
    NSArray *fallback = @[ @"en0" ];
    return (__bridge_retained CFArrayRef)fallback;
}

static CFDictionaryRef cds_wrap_cn_copy(CFStringRef interfaceName) {
    CFDictionaryRef orig = cds_orig_cn_copy ? cds_orig_cn_copy(interfaceName) : NULL;
    if (!g_cds_cfg.enabled || (!g_cds_cfg.fakeSSID[0] && !g_cds_cfg.fakeBSSID[0])) {
        return orig;
    }

    NSMutableDictionary *dict = nil;
    if (orig) {
        dict = [(__bridge NSDictionary *)orig mutableCopy];
        CFRelease(orig);
    } else {
        dict = [NSMutableDictionary dictionary];
    }

    if (g_cds_cfg.fakeSSID[0]) {
        NSString *ssid = [NSString stringWithUTF8String:g_cds_cfg.fakeSSID];
        if (ssid) {
            dict[@"SSID"] = ssid;
            NSData *ssidData = [ssid dataUsingEncoding:NSUTF8StringEncoding];
            if (ssidData) dict[@"SSIDDATA"] = ssidData;
        }
    }
    if (g_cds_cfg.fakeBSSID[0]) {
        NSString *bssid = [NSString stringWithUTF8String:g_cds_cfg.fakeBSSID];
        if (bssid) dict[@"BSSID"] = bssid;
    }

    return (__bridge_retained CFDictionaryRef)dict;
}

/* 2.5 File path filters (lstat, stat, access) */
static int cds_wrap_lstat(const char *path, struct stat *buf) {
    if (cds_is_path_denied(path)) {
        errno = ENOENT;
        return -1;
    }
    return cds_orig_lstat ? cds_orig_lstat(path, buf) : -1;
}

static int cds_wrap_stat(const char *path, struct stat *buf) {
    if (cds_is_path_denied(path)) {
        errno = ENOENT;
        return -1;
    }
    return cds_orig_stat ? cds_orig_stat(path, buf) : -1;
}

static int cds_wrap_access(const char *path, int mode) {
    if (cds_is_path_denied(path)) {
        errno = ENOENT;
        return -1;
    }
    return cds_orig_access ? cds_orig_access(path, mode) : -1;
}

/* 2.6 connect wrapper (UDP filter when optBlockUDP is set) */
static int cds_wrap_connect(int fd, const struct sockaddr *addr, socklen_t addrlen) {
    if (g_cds_cfg.enabled && g_cds_cfg.optBlockUDP && addr != NULL) {
        if (addr->sa_family == AF_INET || addr->sa_family == AF_INET6) {
            int sock_type = 0;
            socklen_t opt_len = sizeof(sock_type);
            if (getsockopt(fd, SOL_SOCKET, SO_TYPE, &sock_type, &opt_len) == 0 &&
                sock_type == SOCK_DGRAM) {
                /* Allow loopback DNS/local IPC if needed; filter external datagrams */
                bool is_loopback = false;
                if (addr->sa_family == AF_INET) {
                    const struct sockaddr_in *s4 = (const struct sockaddr_in *)addr;
                    is_loopback = (ntohl(s4->sin_addr.s_addr) >> 24) == 127;
                } else if (addr->sa_family == AF_INET6) {
                    const struct sockaddr_in6 *s6 = (const struct sockaddr_in6 *)addr;
                    is_loopback = IN6_IS_ADDR_LOOPBACK(&s6->sin6_addr);
                }
                if (!is_loopback) {
                    errno = EACCES;
                    return -1;
                }
            }
        }
    }
    return cds_orig_connect ? cds_orig_connect(fd, addr, addrlen) : -1;
}

/* 2.7 CFBundleGetValueForInfoDictionaryKey + CFBundleGetInfoDictionary */
static CFStringRef cds_raw_bundle_id(CFBundleRef bundle) {
    if (!bundle || !cds_orig_cfbundle_dict) return NULL;
    CFDictionaryRef orig = cds_orig_cfbundle_dict(bundle);
    if (!orig) return NULL;
    CFTypeRef val = CFDictionaryGetValue(orig, CFSTR("CFBundleIdentifier"));
    if (val && CFGetTypeID(val) == CFStringGetTypeID()) {
        return (CFStringRef)val;
    }
    return NULL;
}

static CFTypeRef cds_wrap_cfbundle_get(CFBundleRef bundle, CFStringRef key) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeVersion && bundle && key) {
        if (CFStringCompare(key, CFSTR("CFBundleVersion"), 0) == kCFCompareEqualTo) {
            CFStringRef bid = cds_raw_bundle_id(bundle);
            if (bid) {
                if (CFStringCompare(bid, CFSTR("com.apple.CFNetwork"), 0) == kCFCompareEqualTo &&
                    g_cds_cfg.fakeCFNetwork[0]) {
                    static CFStringRef s_cfnVer = NULL;
                    static dispatch_once_t once;
                    dispatch_once(&once, ^{
                        s_cfnVer = CFStringCreateWithCString(kCFAllocatorDefault,
                                                             g_cds_cfg.fakeCFNetwork,
                                                             kCFStringEncodingUTF8);
                    });
                    if (s_cfnVer) return s_cfnVer;
                }
                if (CFStringCompare(bid, CFSTR("com.apple.WebKit"), 0) == kCFCompareEqualTo &&
                    g_cds_cfg.fakeAppleWebKit[0]) {
                    static CFStringRef s_wkVer = NULL;
                    static dispatch_once_t once;
                    dispatch_once(&once, ^{
                        s_wkVer = CFStringCreateWithCString(kCFAllocatorDefault,
                                                            g_cds_cfg.fakeAppleWebKit,
                                                            kCFStringEncodingUTF8);
                    });
                    if (s_wkVer) return s_wkVer;
                }
            }
        }
    }
    return cds_orig_cfbundle_get ? cds_orig_cfbundle_get(bundle, key) : NULL;
}

static CFDictionaryRef cds_wrap_cfbundle_dict(CFBundleRef bundle) {
    CFDictionaryRef orig = cds_orig_cfbundle_dict ? cds_orig_cfbundle_dict(bundle) : NULL;
    if (!g_cds_cfg.enabled || !g_cds_cfg.optFakeVersion || !bundle || !orig) {
        return orig;
    }
    CFTypeRef rawBid = CFDictionaryGetValue(orig, CFSTR("CFBundleIdentifier"));
    if (!rawBid || CFGetTypeID(rawBid) != CFStringGetTypeID()) return orig;
    CFStringRef bid = (CFStringRef)rawBid;

    if (CFStringCompare(bid, CFSTR("com.apple.CFNetwork"), 0) == kCFCompareEqualTo &&
        g_cds_cfg.fakeCFNetwork[0]) {
        static CFDictionaryRef s_cfnDict = NULL;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            CFMutableDictionaryRef mut = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, orig);
            if (mut) {
                CFStringRef v = CFStringCreateWithCString(kCFAllocatorDefault,
                                                          g_cds_cfg.fakeCFNetwork,
                                                          kCFStringEncodingUTF8);
                if (v) {
                    CFDictionarySetValue(mut, CFSTR("CFBundleVersion"), v);
                    CFRelease(v);
                }
                s_cfnDict = mut;
            }
        });
        if (s_cfnDict) return s_cfnDict;
    }

    if (CFStringCompare(bid, CFSTR("com.apple.WebKit"), 0) == kCFCompareEqualTo &&
        g_cds_cfg.fakeAppleWebKit[0]) {
        static CFDictionaryRef s_wkDict = NULL;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            CFMutableDictionaryRef mut = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, orig);
            if (mut) {
                CFStringRef v = CFStringCreateWithCString(kCFAllocatorDefault,
                                                          g_cds_cfg.fakeAppleWebKit,
                                                          kCFStringEncodingUTF8);
                if (v) {
                    CFDictionarySetValue(mut, CFSTR("CFBundleVersion"), v);
                    CFRelease(v);
                }
                s_wkDict = mut;
            }
        });
        if (s_wkDict) return s_wkDict;
    }

    return orig;
}

/* 2.8 Device property resolver wrappers */
static CFTypeRef cds_resolve_property_key(CFStringRef key, bool *matched) {
    *matched = false;
    if (!key || !g_cds_cfg.enabled) return NULL;

    char kbuf[128] = {0};
    if (!CFStringGetCString(key, kbuf, sizeof(kbuf), kCFStringEncodingUTF8)) {
        return NULL;
    }

    const char *strVal = NULL;

    if (g_cds_cfg.optFakeModel) {
        if (strcmp(kbuf, "ProductType") == 0) strVal = g_cds_cfg.fakeModel;
        else if (strcmp(kbuf, "HWModelStr") == 0) strVal = g_cds_cfg.fakeInterModel;
        else if (strcmp(kbuf, "HardwarePlatform") == 0) strVal = g_cds_cfg.fakeCPUPlatform;
        else if (strcmp(kbuf, "MarketingName") == 0) strVal = g_cds_cfg.fakeSaleName;
    }

    if (!strVal && g_cds_cfg.optFakeVersion) {
        if (strcmp(kbuf, "BuildVersion") == 0 || strcmp(kbuf, "ProductBuildVersion") == 0) {
            strVal = g_cds_cfg.fakeVersionCode;
        } else if (strcmp(kbuf, "ProductVersion") == 0) {
            strVal = g_cds_cfg.fakeVersion;
        }
    }

    if (!strVal) {
        if (strcmp(kbuf, "SerialNumber") == 0 || strcmp(kbuf, "IOPlatformSerialNumber") == 0) {
            strVal = g_cds_cfg.fakeSerial;
        } else if (strcmp(kbuf, "UniqueDeviceID") == 0) {
            strVal = g_cds_cfg.fakeUDID;
        } else if (strcmp(kbuf, "InternationalMobileEquipmentIdentity") == 0) {
            strVal = g_cds_cfg.fakeIMEI;
        } else if (strcmp(kbuf, "InternationalMobileEquipmentIdentity2") == 0) {
            strVal = g_cds_cfg.fakeIMEI2;
        } else if (strcmp(kbuf, "MobileEquipmentIdentifier") == 0) {
            strVal = g_cds_cfg.fakeMEID;
        } else if (strcmp(kbuf, "WifiAddress") == 0) {
            strVal = g_cds_cfg.fakeWifiMac;
        } else if (strcmp(kbuf, "BluetoothAddress") == 0) {
            strVal = g_cds_cfg.fakeBlueMac;
        } else if (strcmp(kbuf, "IOPlatformUUID") == 0 || strcmp(kbuf, "PlatformUUID") == 0) {
            strVal = g_cds_cfg.fakePlatformUUID;
        } else if (strcmp(kbuf, "UniqueChipID") == 0 && g_cds_cfg.fakeECID > 0) {
            *matched = true;
            int64_t ecid = g_cds_cfg.fakeECID;
            return CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &ecid);
        }
    }

    if (strVal && strVal[0] != '\0') {
        *matched = true;
        return CFStringCreateWithCString(kCFAllocatorDefault, strVal, kCFStringEncodingUTF8);
    }

    return NULL;
}

static CFTypeRef cds_wrap_mg_get(CFStringRef key) {
    bool matched = false;
    CFTypeRef val = cds_resolve_property_key(key, &matched);
    if (matched) {
        return val;
    }
    return cds_orig_mg_get ? cds_orig_mg_get(key) : NULL;
}

static CFTypeRef cds_wrap_mg_get_err(CFStringRef key, int *err) {
    bool matched = false;
    CFTypeRef val = cds_resolve_property_key(key, &matched);
    if (matched) {
        if (err) *err = 0;
        return val;
    }
    return cds_orig_mg_get_err ? cds_orig_mg_get_err(key, err) : NULL;
}

/* 2.9 Symbol lookup wrapper */
static void *cds_wrap_lookup_symbol(void *handle, const char *symbol) {
    if (symbol && g_cds_cfg.enabled) {
        if (strcmp(symbol, "MGCopyAnswer") == 0) {
            return (void *)&cds_wrap_mg_get;
        }
        if (strcmp(symbol, "MGCopyAnswerWithError") == 0) {
            return (void *)&cds_wrap_mg_get_err;
        }
    }
    return cds_orig_lookup_symbol ? cds_orig_lookup_symbol(handle, symbol) : NULL;
}

/* 2.10 Image list filters (consistent 4-way index remapping, never NULL or empty) */
static bool cds_is_self_image_name(const char *name) {
    return (name != NULL && strstr(name, "CoreDeviceSupport") != NULL);
}

static uint32_t cds_map_visible_image_index(uint32_t virtual_idx) {
    if (!cds_orig_image_count || !cds_orig_get_image_name) return virtual_idx;
    uint32_t real_total = cds_orig_image_count();
    if (!g_cds_cfg.enabled || real_total == 0) return virtual_idx;

    uint32_t vis = 0;
    for (uint32_t i = 0; i < real_total; i++) {
        const char *nm = cds_orig_get_image_name(i);
        if (cds_is_self_image_name(nm)) {
            continue;
        }
        if (vis == virtual_idx) {
            return i;
        }
        vis++;
    }
    return 0;
}

static uint32_t cds_wrap_image_count(void) {
    if (!cds_orig_image_count) return 0;
    uint32_t real_total = cds_orig_image_count();
    if (!g_cds_cfg.enabled || !cds_orig_get_image_name) return real_total;

    uint32_t vis = 0;
    for (uint32_t i = 0; i < real_total; i++) {
        if (!cds_is_self_image_name(cds_orig_get_image_name(i))) {
            vis++;
        }
    }
    return vis;
}

static const char *cds_wrap_get_image_name(uint32_t idx) {
    if (!cds_orig_get_image_name) return NULL;
    return cds_orig_get_image_name(cds_map_visible_image_index(idx));
}

static const struct mach_header *cds_wrap_get_image_header(uint32_t idx) {
    if (!cds_orig_get_image_header) return NULL;
    return cds_orig_get_image_header(cds_map_visible_image_index(idx));
}

static intptr_t cds_wrap_get_image_slide(uint32_t idx) {
    if (!cds_orig_get_image_slide) return 0;
    return cds_orig_get_image_slide(cds_map_visible_image_index(idx));
}

static int cds_wrap_dladdr(const void *addr, Dl_info *info) {
    int rc = cds_orig_dladdr ? cds_orig_dladdr(addr, info) : 0;
    if (rc != 0 && info != NULL && g_cds_cfg.enabled && cds_is_self_image_name(info->dli_fname)) {
        const char *main_name = cds_orig_get_image_name ? cds_orig_get_image_name(0) : NULL;
        const struct mach_header *main_hdr = cds_orig_get_image_header ? cds_orig_get_image_header(0) : NULL;
        if (main_name && main_hdr) {
            info->dli_fname = main_name;
            info->dli_fbase = (void *)main_hdr;
            info->dli_sname = NULL;
            info->dli_saddr = NULL;
            return 1;
        }
    }
    return rc;
}

/* 3. Entry point */
void cds_patch_c_apis(void) {
    if (!g_cds_cfg.enabled) return;

    /* Pre-populate original pointers before rebinding */
    cds_orig_uname              = uname;
    cds_orig_sysctlbyname       = sysctlbyname;
    cds_orig_sysctl             = sysctl;
    cds_orig_getifaddrs         = getifaddrs;
    cds_orig_cn_copy            = CNCopyCurrentNetworkInfo;
    cds_orig_cn_ifs             = CNCopySupportedInterfaces;
    cds_orig_lstat              = lstat;
    cds_orig_stat               = stat;
    cds_orig_access             = access;
    cds_orig_connect            = connect;
    cds_orig_cfbundle_get       = CFBundleGetValueForInfoDictionaryKey;
    cds_orig_cfbundle_dict      = CFBundleGetInfoDictionary;
    cds_orig_lookup_symbol      = dlsym;
    cds_orig_image_count        = _dyld_image_count;
    cds_orig_get_image_name     = _dyld_get_image_name;
    cds_orig_get_image_header   = _dyld_get_image_header;
    cds_orig_get_image_slide    = _dyld_get_image_vmaddr_slide;
    cds_orig_dladdr             = dladdr;

    void *gestalt = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
    if (gestalt) {
        cds_orig_mg_get     = (CFTypeRef (*)(CFStringRef))cds_orig_lookup_symbol(gestalt, "MGCopyAnswer");
        cds_orig_mg_get_err = (CFTypeRef (*)(CFStringRef, int *))cds_orig_lookup_symbol(gestalt, "MGCopyAnswerWithError");
    }

    struct cds_rebinding rebinds[] = {
        { "uname",                                (void *)cds_wrap_uname,            (void **)&cds_orig_uname },
        { "sysctlbyname",                         (void *)cds_wrap_sysctlbyname,     (void **)&cds_orig_sysctlbyname },
        { "sysctl",                               (void *)cds_wrap_sysctl,           (void **)&cds_orig_sysctl },
        { "getifaddrs",                           (void *)cds_wrap_getifaddrs,       (void **)&cds_orig_getifaddrs },
        { "CNCopyCurrentNetworkInfo",             (void *)cds_wrap_cn_copy,          (void **)&cds_orig_cn_copy },
        { "CNCopySupportedInterfaces",            (void *)cds_wrap_cn_ifs,           (void **)&cds_orig_cn_ifs },
        { "lstat",                                (void *)cds_wrap_lstat,            (void **)&cds_orig_lstat },
        { "stat",                                 (void *)cds_wrap_stat,             (void **)&cds_orig_stat },
        { "access",                               (void *)cds_wrap_access,           (void **)&cds_orig_access },
        { "connect",                              (void *)cds_wrap_connect,          (void **)&cds_orig_connect },
        { "CFBundleGetValueForInfoDictionaryKey", (void *)cds_wrap_cfbundle_get,     (void **)&cds_orig_cfbundle_get },
        { "CFBundleGetInfoDictionary",            (void *)cds_wrap_cfbundle_dict,    (void **)&cds_orig_cfbundle_dict },
        { "MGCopyAnswer",                         (void *)cds_wrap_mg_get,           (void **)&cds_orig_mg_get },
        { "MGCopyAnswerWithError",                (void *)cds_wrap_mg_get_err,       (void **)&cds_orig_mg_get_err },
        { "dlsym",                                (void *)cds_wrap_lookup_symbol,    (void **)&cds_orig_lookup_symbol },
        { "_dyld_image_count",                    (void *)cds_wrap_image_count,      (void **)&cds_orig_image_count },
        { "_dyld_get_image_name",                 (void *)cds_wrap_get_image_name,   (void **)&cds_orig_get_image_name },
        { "_dyld_get_image_header",               (void *)cds_wrap_get_image_header, (void **)&cds_orig_get_image_header },
        { "_dyld_get_image_vmaddr_slide",         (void *)cds_wrap_get_image_slide,  (void **)&cds_orig_get_image_slide },
        { "dladdr",                               (void *)cds_wrap_dladdr,           (void **)&cds_orig_dladdr },
    };

    cds_rebind_symbols(rebinds, sizeof(rebinds) / sizeof(rebinds[0]));
}
