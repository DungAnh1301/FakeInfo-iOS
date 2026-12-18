#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreTelephony/CTCarrier.h>
#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <CoreLocation/CoreLocation.h>
#import <NetworkExtension/NetworkExtension.h>
#import <StoreKit/StoreKit.h>
#import <DeviceCheck/DeviceCheck.h>
#import <objc/runtime.h>
#import "Config.h"
#import "CDSXorStrings.h"
#import "FishHook.h"
#import "IDFV.h"
#import "Hooks_C.h"
#import "Hooks_ObjC.h"
#include <CommonCrypto/CommonDigest.h>
#include <dlfcn.h>
#include <os/lock.h>
#include <string.h>
#include <strings.h>
#include <time.h>

static IMP cds_hook_inst(Class cls, SEL sel, IMP newImp) {
    if (!cls || !sel || !newImp) return NULL;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NULL;
    IMP orig = method_getImplementation(m);
    if (!class_addMethod(cls, sel, newImp, method_getTypeEncoding(m))) {
        orig = method_setImplementation(m, newImp);
    }
    if (orig && orig != newImp) {
        cds_register_imp_pair((const void *)newImp, (const void *)orig);
    }
    return orig;
}

static IMP cds_hook_cls(Class cls, SEL sel, IMP newImp) {
    if (!cls) return NULL;
    return cds_hook_inst(object_getClass((id)cls), sel, newImp);
}

#pragma mark - UIDevice

static IMP g_orig_dev_name = NULL;
static IMP g_orig_dev_sysver = NULL;
static IMP g_orig_dev_idfv = NULL;
static IMP g_orig_dev_batlvl = NULL;
static IMP g_orig_dev_batst = NULL;

static NSString *imp_dev_name(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeName && g_cds_cfg.fakeName[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeName];
    }
    return g_orig_dev_name ? ((NSString *(*)(id, SEL))g_orig_dev_name)(self, _cmd) : nil;
}

static NSString *imp_dev_sysver(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeVersion && g_cds_cfg.fakeVersion[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeVersion];
    }
    return g_orig_dev_sysver ? ((NSString *(*)(id, SEL))g_orig_dev_sysver)(self, _cmd) : nil;
}

static NSUUID *imp_dev_idfv(id self, SEL _cmd) {
    if (g_cds_cfg.enabled) {
        return cds_get_or_create_idfv();
    }
    return g_orig_dev_idfv ? ((NSUUID *(*)(id, SEL))g_orig_dev_idfv)(self, _cmd) : nil;
}

static float imp_dev_batlvl(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.fakeBatteryLevel >= 0.0f) {
        return g_cds_cfg.fakeBatteryLevel;
    }
    return g_orig_dev_batlvl ? ((float (*)(id, SEL))g_orig_dev_batlvl)(self, _cmd) : -1.0f;
}

static UIDeviceBatteryState imp_dev_batst(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.fakeBatteryState > 0) {
        return (UIDeviceBatteryState)g_cds_cfg.fakeBatteryState;
    }
    return g_orig_dev_batst ? ((UIDeviceBatteryState (*)(id, SEL))g_orig_dev_batst)(self, _cmd) : UIDeviceBatteryStateUnknown;
}

#pragma mark - NSProcessInfo

static IMP g_orig_pi_osver = NULL;
static IMP g_orig_pi_osverstr = NULL;
static IMP g_orig_pi_procs = NULL;
static IMP g_orig_pi_actprocs = NULL;
static IMP g_orig_pi_physmem = NULL;
static IMP g_orig_pi_uptime = NULL;

static NSOperatingSystemVersion imp_pi_osver(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeVersion && g_cds_cfg.majorVer > 0) {
        NSOperatingSystemVersion v;
        v.majorVersion = g_cds_cfg.majorVer;
        v.minorVersion = g_cds_cfg.minorVer;
        v.patchVersion = g_cds_cfg.patchVer;
        return v;
    }
    if (g_orig_pi_osver) {
        return ((NSOperatingSystemVersion (*)(id, SEL))g_orig_pi_osver)(self, _cmd);
    }
    NSOperatingSystemVersion z = {0, 0, 0};
    return z;
}

static NSString *imp_pi_osverstr(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeVersion && g_cds_cfg.fakeVersion[0]) {
        if (g_cds_cfg.fakeVersionCode[0]) {
            return [NSString stringWithFormat:@"Version %s (Build %s)",
                    g_cds_cfg.fakeVersion, g_cds_cfg.fakeVersionCode];
        }
        return [NSString stringWithFormat:@"Version %s", g_cds_cfg.fakeVersion];
    }
    return g_orig_pi_osverstr ? ((NSString *(*)(id, SEL))g_orig_pi_osverstr)(self, _cmd) : nil;
}

static NSUInteger imp_pi_procs(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeCPUCores > 0) {
        return (NSUInteger)g_cds_cfg.fakeCPUCores;
    }
    return g_orig_pi_procs ? ((NSUInteger (*)(id, SEL))g_orig_pi_procs)(self, _cmd) : 6;
}

static NSUInteger imp_pi_actprocs(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeCPUCores > 0) {
        return (NSUInteger)g_cds_cfg.fakeCPUCores;
    }
    return g_orig_pi_actprocs ? ((NSUInteger (*)(id, SEL))g_orig_pi_actprocs)(self, _cmd) : 6;
}

static unsigned long long imp_pi_physmem(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeMemBytes > 0) {
        return (unsigned long long)g_cds_cfg.fakeMemBytes;
    }
    return g_orig_pi_physmem ? ((unsigned long long (*)(id, SEL))g_orig_pi_physmem)(self, _cmd) : 0ULL;
}

static NSTimeInterval imp_pi_uptime(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.fakeBootTime > 0) {
        double now = (double)time(NULL);
        double up = now - (double)g_cds_cfg.fakeBootTime;
        if (up > 60.0) return up;
    }
    return g_orig_pi_uptime ? ((NSTimeInterval (*)(id, SEL))g_orig_pi_uptime)(self, _cmd) : 0.0;
}

#pragma mark - Metal (MTLCreateSystemDefaultDevice / MTLCopyAllDevices — gated by optFakeModel)

typedef void *(*mtl_create_def_fn)(void);
typedef CFArrayRef (*mtl_copy_all_fn)(void);

typedef struct {
    Class cls;
    IMP orig_name;
    IMP orig_supp_fam;
    IMP orig_workset;
} CDSMtlClassSlot;

static mtl_create_def_fn g_orig_mtl_default = NULL;
static mtl_copy_all_fn   g_orig_mtl_all     = NULL;
static CDSMtlClassSlot   g_mtl_slots[2];
static int               g_mtl_slot_cnt     = 0;
static os_unfair_lock    g_mtl_lock         = OS_UNFAIR_LOCK_INIT;
static char              g_sym_mtl_def[36]  = {0};
static char              g_sym_mtl_all[24]  = {0};

static const CDSMtlClassSlot *cds_find_mtl_slot(id self) {
    if (!self) return NULL;
    Class c = object_getClass(self);
    for (int i = 0; i < g_mtl_slot_cnt; i++) {
        if (g_mtl_slots[i].cls == c || [c isSubclassOfClass:g_mtl_slots[i].cls]) {
            return &g_mtl_slots[i];
        }
    }
    return (g_mtl_slot_cnt > 0) ? &g_mtl_slots[0] : NULL;
}

static NSString *cds_fake_mtl_gpu_name(void) {
    const char *chip = g_cds_cfg.fakeCPUPlatform;
    const char *model = g_cds_cfg.fakeModel;
    if ((chip[0] && strncmp(chip, "T8140", 5) == 0) ||
        strncmp(model, "iPhone17,1", 10) == 0 ||
        strncmp(model, "iPhone17,2", 10) == 0) {
        return @"Apple A18 Pro GPU";
    }
    if ((chip[0] && strncmp(chip, "T8142", 5) == 0) ||
        strncmp(model, "iPhone17,", 9) == 0) {
        return @"Apple A18 GPU";
    }
    if ((chip[0] && strncmp(chip, "T8130", 5) == 0) ||
        strncmp(model, "iPhone16,", 9) == 0) {
        return @"Apple A17 Pro GPU";
    }
    if ((chip[0] && strncmp(chip, "T8120", 5) == 0) ||
        strncmp(model, "iPhone15,", 9) == 0) {
        return @"Apple A16 GPU";
    }
    if ((chip[0] && strncmp(chip, "T8110", 5) == 0) ||
        strncmp(model, "iPhone14,", 9) == 0) {
        return @"Apple A15 GPU";
    }
    if ((chip[0] && strncmp(chip, "T8101", 5) == 0) ||
        strncmp(model, "iPhone13,", 9) == 0) {
        return @"Apple A14 GPU";
    }
    if ((chip[0] && strncmp(chip, "T8030", 5) == 0) ||
        strncmp(model, "iPhone12,", 9) == 0) {
        return @"Apple A13 GPU";
    }
    return nil;
}

static NSInteger cds_fake_mtl_max_apple_family(void) {
    const char *chip = g_cds_cfg.fakeCPUPlatform;
    const char *model = g_cds_cfg.fakeModel;
    if ((chip[0] && (strncmp(chip, "T8140", 5) == 0 ||
                     strncmp(chip, "T8142", 5) == 0 ||
                     strncmp(chip, "T8130", 5) == 0)) ||
        strncmp(model, "iPhone17,", 9) == 0 ||
        strncmp(model, "iPhone16,", 9) == 0) {
        return 1009; /* MTLGPUFamilyApple9 */
    }
    if ((chip[0] && (strncmp(chip, "T8120", 5) == 0 ||
                     strncmp(chip, "T8110", 5) == 0)) ||
        strncmp(model, "iPhone15,", 9) == 0 ||
        strncmp(model, "iPhone14,", 9) == 0) {
        return 1008; /* MTLGPUFamilyApple8 */
    }
    if ((chip[0] && strncmp(chip, "T8101", 5) == 0) ||
        strncmp(model, "iPhone13,", 9) == 0) {
        return 1007; /* MTLGPUFamilyApple7 */
    }
    return 1006; /* MTLGPUFamilyApple6 */
}

static bool cds_is_ml_shader_caller(const void *ret_addr) {
    if (!ret_addr) return false;
    Dl_info dli;
    memset(&dli, 0, sizeof(dli));
    if (dladdr(ret_addr, &dli) != 0 && dli.dli_sname != NULL) {
        if (strstr(dli.dli_sname, "BuildDecoderLayer") != NULL ||
            strstr(dli.dli_sname, "MNNMetal") != NULL ||
            strstr(dli.dli_sname, "ByteNN") != NULL) {
            return true;
        }
    }
    return false;
}

static NSString *imp_mtl_name(id self, SEL _cmd) {
    const CDSMtlClassSlot *slot = cds_find_mtl_slot(self);
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        NSString *gpu = cds_fake_mtl_gpu_name();
        if (gpu) return gpu;
    }
    return (slot && slot->orig_name) ? ((NSString *(*)(id, SEL))slot->orig_name)(self, _cmd) : nil;
}

static BOOL imp_mtl_supp_family(id self, SEL _cmd, NSInteger family) {
    const CDSMtlClassSlot *slot = cds_find_mtl_slot(self);
    BOOL orig = (slot && slot->orig_supp_fam)
        ? ((BOOL (*)(id, SEL, NSInteger))slot->orig_supp_fam)(self, _cmd, family)
        : NO;
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeModel) {
        const void *ret = __builtin_extract_return_addr(__builtin_return_address(0));
        if (cds_is_app_caller(ret) && !cds_is_ml_shader_caller(ret)) {
            NSInteger maxFam = cds_fake_mtl_max_apple_family();
            if (family >= 1001 && family <= maxFam) {
                return YES;
            }
            if (family == 5001 && maxFam >= 1007 &&
                (g_cds_cfg.majorVer == 0 || g_cds_cfg.majorVer >= 16)) {
                return YES; /* MTLGPUFamilyMetal3 */
            }
        }
    }
    return orig;
}

static uint64_t imp_mtl_workingset(id self, SEL _cmd) {
    const CDSMtlClassSlot *slot = cds_find_mtl_slot(self);
    uint64_t orig = (slot && slot->orig_workset)
        ? ((uint64_t (*)(id, SEL))slot->orig_workset)(self, _cmd)
        : 0ULL;
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        (g_cds_cfg.fakeMemBytes > 0 || g_cds_cfg.fakeMemoryGB > 0) &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        uint64_t target_mem = (g_cds_cfg.fakeMemBytes > 0)
            ? g_cds_cfg.fakeMemBytes
            : ((uint64_t)g_cds_cfg.fakeMemoryGB * 1073741824ULL);
        if (orig > 0ULL) {
            double scaled = (double)orig * ((double)target_mem / 3093299200.0);
            if (scaled > 134217728.0) {
                return ((uint64_t)scaled) & ~0x3FFFULL;
            }
        }
        return ((target_mem * 2ULL) / 3ULL) & ~0x3FFFULL;
    }
    return orig;
}

static void cds_hook_mtl_device_cls_once(Class cls) {
    if (!cls) return;
    os_unfair_lock_lock(&g_mtl_lock);
    for (int i = 0; i < g_mtl_slot_cnt; i++) {
        if (g_mtl_slots[i].cls == cls) {
            os_unfair_lock_unlock(&g_mtl_lock);
            return;
        }
    }
    if (g_mtl_slot_cnt < 2) {
        int idx = g_mtl_slot_cnt;
        g_mtl_slots[idx].cls           = cls;
        g_mtl_slots[idx].orig_name     = cds_hook_inst(cls, @selector(name), (IMP)imp_mtl_name);
        g_mtl_slots[idx].orig_supp_fam = cds_hook_inst(cls, @selector(supportsFamily:), (IMP)imp_mtl_supp_family);
        g_mtl_slots[idx].orig_workset  = cds_hook_inst(cls, @selector(recommendedMaxWorkingSetSize), (IMP)imp_mtl_workingset);
        g_mtl_slot_cnt++;
    }
    os_unfair_lock_unlock(&g_mtl_lock);
}

static void *cds_wrap_mtl_default(void) {
    void *raw = g_orig_mtl_default ? g_orig_mtl_default() : NULL;
    if (raw && g_cds_cfg.enabled && g_cds_cfg.optFakeModel) {
        cds_hook_mtl_device_cls_once(object_getClass((__bridge id)raw));
    }
    return raw;
}

static CFArrayRef cds_wrap_mtl_all(void) {
    CFArrayRef raw = g_orig_mtl_all ? g_orig_mtl_all() : NULL;
    if (raw && g_cds_cfg.enabled && g_cds_cfg.optFakeModel) {
        CFIndex cnt = CFArrayGetCount(raw);
        for (CFIndex i = 0; i < cnt; i++) {
            const void *item = CFArrayGetValueAtIndex(raw, i);
            if (item) {
                cds_hook_mtl_device_cls_once(object_getClass((__bridge id)item));
            }
        }
    }
    return raw;
}

void *cds_mtl_dlsym_intercept(const char *symbol) {
    if (!symbol || !g_cds_cfg.enabled || !g_cds_cfg.optFakeModel) return NULL;
    if (g_orig_mtl_default && g_sym_mtl_def[0] && strcmp(symbol, g_sym_mtl_def) == 0) {
        return (void *)&cds_wrap_mtl_default;
    }
    if (g_orig_mtl_all && g_sym_mtl_all[0] && strcmp(symbol, g_sym_mtl_all) == 0) {
        return (void *)&cds_wrap_mtl_all;
    }
    return NULL;
}

#pragma mark - UIScreen

static IMP g_orig_scr_bounds = NULL;
static IMP g_orig_scr_scale = NULL;
static IMP g_orig_scr_nbounds = NULL;
static IMP g_orig_scr_nscale = NULL;
static IMP g_orig_scr_appframe = NULL;
static IMP g_orig_scr_brightness = NULL;
static IMP g_orig_scrmode_size = NULL;
static IMP g_orig_view_safe_area = NULL;

static CGFloat imp_scr_brightness(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.fakeBrightness >= 0.05f &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return (CGFloat)g_cds_cfg.fakeBrightness;
    }
    return g_orig_scr_brightness ? ((CGFloat (*)(id, SEL))g_orig_scr_brightness)(self, _cmd) : (CGFloat)0.5;
}

static CGRect imp_scr_bounds(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return CGRectMake(0, 0, g_cds_cfg.fakeScreenWidth, g_cds_cfg.fakeScreenHeight);
    }
    return g_orig_scr_bounds ? ((CGRect (*)(id, SEL))g_orig_scr_bounds)(self, _cmd) : CGRectMake(0, 0, 0, 0);
}

static CGFloat imp_scr_scale(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize && g_cds_cfg.fakeScreenScale > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return (CGFloat)g_cds_cfg.fakeScreenScale;
    }
    return g_orig_scr_scale ? ((CGFloat (*)(id, SEL))g_orig_scr_scale)(self, _cmd) : 2.0;
}

static CGRect imp_scr_nbounds(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0 && g_cds_cfg.fakeScreenScale > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return CGRectMake(0, 0,
                          g_cds_cfg.fakeScreenWidth * g_cds_cfg.fakeScreenScale,
                          g_cds_cfg.fakeScreenHeight * g_cds_cfg.fakeScreenScale);
    }
    return g_orig_scr_nbounds ? ((CGRect (*)(id, SEL))g_orig_scr_nbounds)(self, _cmd) : CGRectMake(0, 0, 0, 0);
}

static CGFloat imp_scr_nscale(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize && g_cds_cfg.fakeScreenScale > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return (CGFloat)g_cds_cfg.fakeScreenScale;
    }
    return g_orig_scr_nscale ? ((CGFloat (*)(id, SEL))g_orig_scr_nscale)(self, _cmd) : 2.0;
}

static CGRect imp_scr_appframe(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return CGRectMake(0, 0, g_cds_cfg.fakeScreenWidth, g_cds_cfg.fakeScreenHeight);
    }
    return g_orig_scr_appframe ? ((CGRect (*)(id, SEL))g_orig_scr_appframe)(self, _cmd) : CGRectMake(0, 0, 0, 0);
}

static CGSize imp_scrmode_size(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0 && g_cds_cfg.fakeScreenScale > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return CGSizeMake(g_cds_cfg.fakeScreenWidth * g_cds_cfg.fakeScreenScale,
                          g_cds_cfg.fakeScreenHeight * g_cds_cfg.fakeScreenScale);
    }
    return g_orig_scrmode_size ? ((CGSize (*)(id, SEL))g_orig_scrmode_size)(self, _cmd) : CGSizeMake(0, 0);
}

static UIEdgeInsets imp_view_safe_area(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize && g_cds_cfg.fakeScreenHeight > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0))) &&
        [self isKindOfClass:[UIWindow class]]) {
        if (g_cds_cfg.fakeScreenHeight >= 852.0) {
            return UIEdgeInsetsMake(59.0, 0.0, 34.0, 0.0);
        } else if (g_cds_cfg.fakeScreenHeight >= 780.0) {
            return UIEdgeInsetsMake(47.0, 0.0, 34.0, 0.0);
        }
    }
    return g_orig_view_safe_area
        ? ((UIEdgeInsets (*)(id, SEL))g_orig_view_safe_area)(self, _cmd)
        : UIEdgeInsetsMake(0.0, 0.0, 0.0, 0.0);
}

#pragma mark - CTCarrier & CTTelephonyNetworkInfo

static IMP g_orig_car_name = NULL;
static IMP g_orig_car_mcc = NULL;
static IMP g_orig_car_mnc = NULL;
static IMP g_orig_car_iso = NULL;
static IMP g_orig_car_voip = NULL;

static IMP g_orig_net_svctech = NULL;
static IMP g_orig_net_curtech = NULL;
static IMP g_orig_net_svcprov = NULL;
static IMP g_orig_net_subprov = NULL;

static NSString *imp_car_name(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrier[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeCarrier];
    }
    return g_orig_car_name ? ((NSString *(*)(id, SEL))g_orig_car_name)(self, _cmd) : nil;
}

static NSString *imp_car_mcc(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrierCountry[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeCarrierCountry];
    }
    return g_orig_car_mcc ? ((NSString *(*)(id, SEL))g_orig_car_mcc)(self, _cmd) : nil;
}

static NSString *imp_car_mnc(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrierNetwork[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeCarrierNetwork];
    }
    return g_orig_car_mnc ? ((NSString *(*)(id, SEL))g_orig_car_mnc)(self, _cmd) : nil;
}

static NSString *imp_car_iso(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrierISO[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeCarrierISO];
    }
    return g_orig_car_iso ? ((NSString *(*)(id, SEL))g_orig_car_iso)(self, _cmd) : nil;
}

static BOOL imp_car_voip(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrier[0]) {
        return YES;
    }
    return g_orig_car_voip ? ((BOOL (*)(id, SEL))g_orig_car_voip)(self, _cmd) : YES;
}

static CTCarrier *cds_shared_carrier_instance(void) {
    static CTCarrier *s_carrier = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s_carrier = [[CTCarrier alloc] init];
    });
    return s_carrier;
}

static NSDictionary<NSString *, NSString *> *imp_net_svctech(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrierAccTech[0]) {
        NSString *tech = [NSString stringWithUTF8String:g_cds_cfg.fakeCarrierAccTech];
        return @{ @"0000000100000001": tech };
    }
    return g_orig_net_svctech ? ((NSDictionary *(*)(id, SEL))g_orig_net_svctech)(self, _cmd) : nil;
}

static NSString *imp_net_curtech(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrierAccTech[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeCarrierAccTech];
    }
    return g_orig_net_curtech ? ((NSString *(*)(id, SEL))g_orig_net_curtech)(self, _cmd) : nil;
}

static NSDictionary<NSString *, CTCarrier *> *imp_net_svcprov(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrier[0]) {
        CTCarrier *c = cds_shared_carrier_instance();
        if (c) return @{ @"0000000100000001": c };
    }
    return g_orig_net_svcprov ? ((NSDictionary *(*)(id, SEL))g_orig_net_svcprov)(self, _cmd) : nil;
}

static CTCarrier *imp_net_subprov(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrier[0]) {
        CTCarrier *c = cds_shared_carrier_instance();
        if (c) return c;
    }
    return g_orig_net_subprov ? ((CTCarrier *(*)(id, SEL))g_orig_net_subprov)(self, _cmd) : nil;
}

#pragma mark - StoreKit (SKStorefront countryCode & identifier alignment)

static IMP g_orig_sf_country = NULL;
static IMP g_orig_sf_ident = NULL;

static NSString *cds_iso2_to_storefront_alpha3(const char *iso2) {
    if (!iso2 || !iso2[0]) return nil;
    static const struct { const char *a2; const char *a3; } k_map[] = {
        { "US", "USA" }, { "VN", "VNM" }, { "GB", "GBR" }, { "UK", "GBR" },
        { "CA", "CAN" }, { "AU", "AUS" }, { "JP", "JPN" }, { "KR", "KOR" },
        { "SG", "SGP" }, { "DE", "DEU" }, { "FR", "FRA" }, { "MX", "MEX" },
        { "BR", "BRA" }, { "TH", "THA" }, { "TW", "TWN" }, { "PH", "PHL" },
        { "ID", "IDN" }, { "MY", "MYS" }, { "IN", "IND" }, { "IT", "ITA" },
        { "ES", "ESP" }, { "NL", "NLD" }, { "CH", "CHE" }, { "SE", "SWE" },
        { "NO", "NOR" }, { "DK", "DNK" }, { "FI", "FIN" }, { "PL", "POL" },
        { "AT", "AUT" }, { "BE", "BEL" }, { "IE", "IRL" }, { "NZ", "NZL" },
        { "HK", "HKG" }, { "AE", "ARE" }, { "SA", "SAU" }
    };
    for (size_t i = 0; i < sizeof(k_map) / sizeof(k_map[0]); i++) {
        if (strcasecmp(iso2, k_map[i].a2) == 0) {
            return [NSString stringWithUTF8String:k_map[i].a3];
        }
    }
    return nil;
}

static NSString *imp_sf_country(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && (g_cds_cfg.optFakeLocale || g_cds_cfg.optFakeCarrier) && g_cds_cfg.fakeCarrierISO[0]) {
        NSString *mapped = cds_iso2_to_storefront_alpha3(g_cds_cfg.fakeCarrierISO);
        if (mapped) return mapped;
    }
    return g_orig_sf_country ? ((NSString *(*)(id, SEL))g_orig_sf_country)(self, _cmd) : nil;
}

static NSString *imp_sf_ident(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && (g_cds_cfg.optFakeLocale || g_cds_cfg.optFakeCarrier) && g_cds_cfg.fakeCarrierISO[0]) {
        if (strcasecmp(g_cds_cfg.fakeCarrierISO, "US") == 0) {
            return @"143441-1,29";
        }
    }
    return g_orig_sf_ident ? ((NSString *(*)(id, SEL))g_orig_sf_ident)(self, _cmd) : nil;
}

#pragma mark - DeviceCheck & AppAttest (DCAppAttestService / DCDevice unsupported state)

static IMP g_orig_dca_cls_supp = NULL;
static IMP g_orig_dca_inst_supp = NULL;
static IMP g_orig_dca_genkey = NULL;
static IMP g_orig_dca_attest = NULL;
static IMP g_orig_dca_assert = NULL;
static IMP g_orig_dcd_cls_supp = NULL;
static IMP g_orig_dcd_inst_supp = NULL;
static IMP g_orig_dcd_gentok = NULL;

static const char k_dc_err_unsupp_str[] __attribute__((used)) = "DCErrorFeatureUnsupported";

static NSError *imp_dc_unsupported_error(void) {
    return [NSError errorWithDomain:(DCErrorDomain ?: @"com.apple.devicecheck.error")
                               code:DCErrorFeatureUnsupported
                           userInfo:nil];
}

static BOOL imp_dca_cls_supp(id self, SEL _cmd) {
    if (g_cds_cfg.enabled) {
        return NO;
    }
    return g_orig_dca_cls_supp ? ((BOOL (*)(id, SEL))g_orig_dca_cls_supp)(self, _cmd) : NO;
}

static BOOL imp_dca_inst_supp(id self, SEL _cmd) {
    if (g_cds_cfg.enabled) {
        return NO;
    }
    return g_orig_dca_inst_supp ? ((BOOL (*)(id, SEL))g_orig_dca_inst_supp)(self, _cmd) : NO;
}

static void imp_dca_genkey(id self, SEL _cmd, void (^completionHandler)(NSString *, NSError *)) {
    if (g_cds_cfg.enabled) {
        if (completionHandler) {
            NSError *err = imp_dc_unsupported_error();
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
                completionHandler(nil, err);
            });
        }
        return;
    }
    if (g_orig_dca_genkey) {
        ((void (*)(id, SEL, void (^)(NSString *, NSError *)))g_orig_dca_genkey)(self, _cmd, completionHandler);
    }
}

static void imp_dca_attest(id self, SEL _cmd, NSString *keyId, NSData *clientDataHash, void (^completionHandler)(NSData *, NSError *)) {
    if (g_cds_cfg.enabled) {
        if (completionHandler) {
            NSError *err = imp_dc_unsupported_error();
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
                completionHandler(nil, err);
            });
        }
        return;
    }
    if (g_orig_dca_attest) {
        ((void (*)(id, SEL, NSString *, NSData *, void (^)(NSData *, NSError *)))g_orig_dca_attest)(self, _cmd, keyId, clientDataHash, completionHandler);
    }
}

static void imp_dca_assert(id self, SEL _cmd, NSString *keyId, NSData *clientDataHash, void (^completionHandler)(NSData *, NSError *)) {
    if (g_cds_cfg.enabled) {
        if (completionHandler) {
            NSError *err = imp_dc_unsupported_error();
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
                completionHandler(nil, err);
            });
        }
        return;
    }
    if (g_orig_dca_assert) {
        ((void (*)(id, SEL, NSString *, NSData *, void (^)(NSData *, NSError *)))g_orig_dca_assert)(self, _cmd, keyId, clientDataHash, completionHandler);
    }
}

static BOOL imp_dcd_cls_supp(id self, SEL _cmd) {
    if (g_cds_cfg.enabled) {
        return NO;
    }
    return g_orig_dcd_cls_supp ? ((BOOL (*)(id, SEL))g_orig_dcd_cls_supp)(self, _cmd) : NO;
}

static BOOL imp_dcd_inst_supp(id self, SEL _cmd) {
    if (g_cds_cfg.enabled) {
        return NO;
    }
    return g_orig_dcd_inst_supp ? ((BOOL (*)(id, SEL))g_orig_dcd_inst_supp)(self, _cmd) : NO;
}

static void imp_dcd_gentok(id self, SEL _cmd, void (^completionHandler)(NSData *, NSError *)) {
    if (g_cds_cfg.enabled) {
        if (completionHandler) {
            NSError *err = imp_dc_unsupported_error();
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
                completionHandler(nil, err);
            });
        }
        return;
    }
    if (g_orig_dcd_gentok) {
        ((void (*)(id, SEL, void (^)(NSData *, NSError *)))g_orig_dcd_gentok)(self, _cmd, completionHandler);
    }
}

#pragma mark - PushKit (Per-profile VoIP credential token derivation)

static IMP g_orig_pk_token = NULL;

static NSData *imp_pk_token(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.fakeUDID[0] != '\0') {
        char seed[128] = {0};
        snprintf(seed, sizeof(seed), "pk:%s:%s", g_cds_cfg.fakeUDID, g_cds_cfg.fakeSerial);
        uint8_t digest[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256(seed, (CC_LONG)strlen(seed), digest);
        return [NSData dataWithBytes:digest length:CC_SHA256_DIGEST_LENGTH];
    }
    return g_orig_pk_token ? ((NSData *(*)(id, SEL))g_orig_pk_token)(self, _cmd) : nil;
}

#pragma mark - NSTimeZone & NSLocale

static IMP g_orig_tz_local = NULL;
static IMP g_orig_tz_system = NULL;
static IMP g_orig_loc_pref = NULL;
static IMP g_orig_loc_id = NULL;
static IMP g_orig_loc_cc = NULL;

static NSTimeZone *imp_tz_local(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeTimeZone && g_cds_cfg.fakeTimeZoneID[0]) {
        NSString *tzName = [NSString stringWithUTF8String:g_cds_cfg.fakeTimeZoneID];
        NSTimeZone *tz = [NSTimeZone timeZoneWithName:tzName];
        if (tz) return tz;
    }
    return g_orig_tz_local ? ((NSTimeZone *(*)(id, SEL))g_orig_tz_local)(self, _cmd) : nil;
}

static NSTimeZone *imp_tz_system(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeTimeZone && g_cds_cfg.fakeTimeZoneID[0]) {
        NSString *tzName = [NSString stringWithUTF8String:g_cds_cfg.fakeTimeZoneID];
        NSTimeZone *tz = [NSTimeZone timeZoneWithName:tzName];
        if (tz) return tz;
    }
    return g_orig_tz_system ? ((NSTimeZone *(*)(id, SEL))g_orig_tz_system)(self, _cmd) : nil;
}

static NSArray<NSString *> *imp_loc_pref(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeLanguage && g_cds_cfg.fakeCarrierISO[0]) {
        NSString *iso = [[NSString stringWithUTF8String:g_cds_cfg.fakeCarrierISO] uppercaseString];
        return @[ [NSString stringWithFormat:@"en-%@", iso] ];
    }
    return g_orig_loc_pref ? ((NSArray *(*)(id, SEL))g_orig_loc_pref)(self, _cmd) : @[];
}

static NSString *imp_loc_id(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeLocale && g_cds_cfg.fakeCarrierISO[0]) {
        NSString *iso = [[NSString stringWithUTF8String:g_cds_cfg.fakeCarrierISO] uppercaseString];
        if ([iso isEqualToString:@"US"]) return @"en_US";
        return [NSString stringWithFormat:@"en_%@", iso];
    }
    return g_orig_loc_id ? ((NSString *(*)(id, SEL))g_orig_loc_id)(self, _cmd) : nil;
}

static NSString *imp_loc_cc(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeLocale && g_cds_cfg.fakeCarrierISO[0]) {
        return [[NSString stringWithUTF8String:g_cds_cfg.fakeCarrierISO] uppercaseString];
    }
    return g_orig_loc_cc ? ((NSString *(*)(id, SEL))g_orig_loc_cc)(self, _cmd) : nil;
}

#pragma mark - NSBundle (CFNetwork/WebKit version + allFrameworks filter)

static IMP g_orig_bnd_info = NULL;
static IMP g_orig_bnd_objkey = NULL;
static IMP g_orig_bnd_allfw = NULL;

static NSDictionary<NSString *, id> *imp_bnd_info(id self, SEL _cmd) {
    NSDictionary<NSString *, id> *orig = g_orig_bnd_info ? ((NSDictionary *(*)(id, SEL))g_orig_bnd_info)(self, _cmd) : nil;
    if (!g_cds_cfg.enabled || !g_cds_cfg.optFakeVersion || ![orig isKindOfClass:[NSDictionary class]]) {
        return orig;
    }
    NSString *bid = orig[@"CFBundleIdentifier"];
    if ([bid isKindOfClass:[NSString class]]) {
        if ([bid isEqualToString:@"com.apple.CFNetwork"] && g_cds_cfg.fakeCFNetwork[0]) {
            NSMutableDictionary *mut = [orig mutableCopy];
            mut[@"CFBundleVersion"] = [NSString stringWithUTF8String:g_cds_cfg.fakeCFNetwork];
            return mut;
        }
        if ([bid isEqualToString:@"com.apple.WebKit"] && g_cds_cfg.fakeAppleWebKit[0]) {
            NSMutableDictionary *mut = [orig mutableCopy];
            mut[@"CFBundleVersion"] = [NSString stringWithUTF8String:g_cds_cfg.fakeAppleWebKit];
            return mut;
        }
    }
    return orig;
}

static id imp_bnd_objkey(id self, SEL _cmd, NSString *key) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeVersion &&
        [key isKindOfClass:[NSString class]] && [key isEqualToString:@"CFBundleVersion"]) {
        NSDictionary<NSString *, id> *orig = g_orig_bnd_info ? ((NSDictionary *(*)(id, SEL))g_orig_bnd_info)(self, @selector(infoDictionary)) : nil;
        NSString *bid = [orig isKindOfClass:[NSDictionary class]] ? orig[@"CFBundleIdentifier"] : nil;
        if ([bid isKindOfClass:[NSString class]]) {
            if ([bid isEqualToString:@"com.apple.CFNetwork"] && g_cds_cfg.fakeCFNetwork[0]) {
                return [NSString stringWithUTF8String:g_cds_cfg.fakeCFNetwork];
            }
            if ([bid isEqualToString:@"com.apple.WebKit"] && g_cds_cfg.fakeAppleWebKit[0]) {
                return [NSString stringWithUTF8String:g_cds_cfg.fakeAppleWebKit];
            }
        }
    }
    return g_orig_bnd_objkey ? ((id (*)(id, SEL, NSString *))g_orig_bnd_objkey)(self, _cmd, key) : nil;
}

static NSArray<NSBundle *> *imp_bnd_allfw(id self, SEL _cmd) {
    NSArray<NSBundle *> *orig = g_orig_bnd_allfw ? ((NSArray *(*)(id, SEL))g_orig_bnd_allfw)(self, _cmd) : nil;
    if (!g_cds_cfg.enabled || ![orig isKindOfClass:[NSArray class]] || orig.count == 0) {
        return orig;
    }
    NSMutableArray<NSBundle *> *filtered = nil;
    for (NSUInteger i = 0; i < orig.count; i++) {
        NSBundle *b = orig[i];
        const char *bp = [b isKindOfClass:[NSBundle class]] ? [b.bundlePath UTF8String] : NULL;
        bool hide = (bp && (cds_is_self_image_name_str(bp) || cds_is_hidden_path(bp)));
        if (hide) {
            if (!filtered) {
                filtered = [NSMutableArray arrayWithCapacity:orig.count];
                for (NSUInteger j = 0; j < i; j++) [filtered addObject:orig[j]];
            }
        } else if (filtered) {
            [filtered addObject:b];
        }
    }
    return filtered ?: orig;
}

#pragma mark - NSDictionary & NSData (SystemVersion.plist virtualization)

static IMP g_orig_dict_file = NULL;
static IMP g_orig_dict_url = NULL;
static IMP g_orig_data_file = NULL;
static IMP g_orig_data_file_opt = NULL;
static IMP g_orig_data_url = NULL;
static IMP g_orig_data_url_opt = NULL;

static NSString *cds_redirect_sysver_ns(NSString *path) {
    if ([path isKindOfClass:[NSString class]] && path.length > 0 &&
        cds_is_system_version_plist_path([path UTF8String])) {
        const char *virt = cds_ensure_virtual_sysver_plist();
        if (virt) return [NSString stringWithUTF8String:virt];
    }
    return path;
}

static NSURL *cds_redirect_sysver_url(NSURL *url) {
    if ([url isKindOfClass:[NSURL class]] && url.isFileURL) {
        NSString *p = url.path;
        if (p.length > 0 && cds_is_system_version_plist_path([p UTF8String])) {
            const char *virt = cds_ensure_virtual_sysver_plist();
            if (virt) return [NSURL fileURLWithPath:[NSString stringWithUTF8String:virt]];
        }
    }
    return url;
}

static id imp_dict_file(id self, SEL _cmd, NSString *path) {
    path = cds_redirect_sysver_ns(path);
    return g_orig_dict_file ? ((id (*)(id, SEL, NSString *))g_orig_dict_file)(self, _cmd, path) : nil;
}

static id imp_dict_url(id self, SEL _cmd, NSURL *url) {
    url = cds_redirect_sysver_url(url);
    return g_orig_dict_url ? ((id (*)(id, SEL, NSURL *))g_orig_dict_url)(self, _cmd, url) : nil;
}

static id imp_data_file(id self, SEL _cmd, NSString *path) {
    path = cds_redirect_sysver_ns(path);
    if ([path isKindOfClass:[NSString class]] && path.length > 0) {
        const char *cp = [path UTF8String];
        char bak[1024];
        if (cds_resolve_clean_macho_backup(cp, bak, sizeof(bak))) {
            NSString *bakNs = [NSString stringWithUTF8String:bak];
            if (bakNs && g_orig_data_file) {
                cds_begin_internal_bak_read();
                id res = ((id (*)(id, SEL, NSString *))g_orig_data_file)(self, _cmd, bakNs);
                cds_end_internal_bak_read();
                return res;
            }
        }
        if (cds_is_path_denied(cp)) {
            return nil;
        }
    }
    return g_orig_data_file ? ((id (*)(id, SEL, NSString *))g_orig_data_file)(self, _cmd, path) : nil;
}

static id imp_data_file_opt(id self, SEL _cmd, NSString *path, NSDataReadingOptions opt, NSError **err) {
    path = cds_redirect_sysver_ns(path);
    if ([path isKindOfClass:[NSString class]] && path.length > 0) {
        const char *cp = [path UTF8String];
        char bak[1024];
        if (cds_resolve_clean_macho_backup(cp, bak, sizeof(bak))) {
            NSString *bakNs = [NSString stringWithUTF8String:bak];
            if (bakNs && g_orig_data_file_opt) {
                cds_begin_internal_bak_read();
                id res = ((id (*)(id, SEL, NSString *, NSDataReadingOptions, NSError **))g_orig_data_file_opt)(self, _cmd, bakNs, opt, err);
                cds_end_internal_bak_read();
                return res;
            }
        }
        if (cds_is_path_denied(cp)) {
            if (err) {
                *err = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:nil];
            }
            return nil;
        }
    }
    return g_orig_data_file_opt ? ((id (*)(id, SEL, NSString *, NSDataReadingOptions, NSError **))g_orig_data_file_opt)(self, _cmd, path, opt, err) : nil;
}

static id imp_data_url(id self, SEL _cmd, NSURL *url) {
    url = cds_redirect_sysver_url(url);
    if ([url isKindOfClass:[NSURL class]] && url.isFileURL && url.path.length > 0) {
        const char *cp = [url.path UTF8String];
        char bak[1024];
        if (cds_resolve_clean_macho_backup(cp, bak, sizeof(bak))) {
            NSString *bakNs = [NSString stringWithUTF8String:bak];
            if (bakNs && g_orig_data_url) {
                NSURL *bakUrl = [NSURL fileURLWithPath:bakNs];
                cds_begin_internal_bak_read();
                id res = ((id (*)(id, SEL, NSURL *))g_orig_data_url)(self, _cmd, bakUrl);
                cds_end_internal_bak_read();
                return res;
            }
        }
        if (cds_is_path_denied(cp)) {
            return nil;
        }
    }
    return g_orig_data_url ? ((id (*)(id, SEL, NSURL *))g_orig_data_url)(self, _cmd, url) : nil;
}

static id imp_data_url_opt(id self, SEL _cmd, NSURL *url, NSDataReadingOptions opt, NSError **err) {
    url = cds_redirect_sysver_url(url);
    if ([url isKindOfClass:[NSURL class]] && url.isFileURL && url.path.length > 0) {
        const char *cp = [url.path UTF8String];
        char bak[1024];
        if (cds_resolve_clean_macho_backup(cp, bak, sizeof(bak))) {
            NSString *bakNs = [NSString stringWithUTF8String:bak];
            if (bakNs && g_orig_data_url_opt) {
                NSURL *bakUrl = [NSURL fileURLWithPath:bakNs];
                cds_begin_internal_bak_read();
                id res = ((id (*)(id, SEL, NSURL *, NSDataReadingOptions, NSError **))g_orig_data_url_opt)(self, _cmd, bakUrl, opt, err);
                cds_end_internal_bak_read();
                return res;
            }
        }
        if (cds_is_path_denied(cp)) {
            if (err) {
                *err = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:nil];
            }
            return nil;
        }
    }
    return g_orig_data_url_opt ? ((id (*)(id, SEL, NSURL *, NSDataReadingOptions, NSError **))g_orig_data_url_opt)(self, _cmd, url, opt, err) : nil;
}

#pragma mark - NSMutableURLRequest (CFNetwork User-Agent header consistency)

static IMP g_orig_req_setval = NULL;

static NSString *cds_rewrite_cfnetwork_ua(NSString *ua) {
    if (!g_cds_cfg.enabled || !g_cds_cfg.optFakeVersion || ![ua isKindOfClass:[NSString class]]) return ua;
    if ([ua rangeOfString:@"CFNetwork/"].location == NSNotFound) return ua;

    static NSRegularExpression *reCFN = nil;
    static NSRegularExpression *reDar = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        reCFN = [NSRegularExpression regularExpressionWithPattern:@"CFNetwork/[0-9.]+" options:0 error:nil];
        reDar = [NSRegularExpression regularExpressionWithPattern:@"Darwin/[0-9.]+" options:0 error:nil];
    });

    NSString *res = ua;
    if (reCFN && g_cds_cfg.fakeCFNetwork[0]) {
        NSString *rep = [NSString stringWithFormat:@"CFNetwork/%s", g_cds_cfg.fakeCFNetwork];
        res = [reCFN stringByReplacingMatchesInString:res options:0 range:NSMakeRange(0, res.length) withTemplate:rep];
    }
    if (reDar && g_cds_cfg.fakeDarwinRel[0]) {
        NSString *rep = [NSString stringWithFormat:@"Darwin/%s", g_cds_cfg.fakeDarwinRel];
        res = [reDar stringByReplacingMatchesInString:res options:0 range:NSMakeRange(0, res.length) withTemplate:rep];
    }
    return res;
}

static void imp_req_setval(id self, SEL _cmd, NSString *value, NSString *field) {
    if (field && [field caseInsensitiveCompare:@"User-Agent"] == NSOrderedSame && value) {
        value = cds_rewrite_cfnetwork_ua(value);
    }
    if (g_orig_req_setval) {
        ((void (*)(id, SEL, NSString *, NSString *))g_orig_req_setval)(self, _cmd, value, field);
    }
}

#pragma mark - NEHotspotNetwork & CLLocationManager & NSFileManager

static IMP g_orig_hs_ssid = NULL;
static IMP g_orig_hs_bssid = NULL;
static IMP g_orig_loc_mgr = NULL;

static NSString *imp_hs_ssid(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.fakeSSID[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeSSID];
    }
    return g_orig_hs_ssid ? ((NSString *(*)(id, SEL))g_orig_hs_ssid)(self, _cmd) : nil;
}

static NSString *imp_hs_bssid(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.fakeBSSID[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeBSSID];
    }
    return g_orig_hs_bssid ? ((NSString *(*)(id, SEL))g_orig_hs_bssid)(self, _cmd) : nil;
}

static CLLocation *imp_loc_mgr(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeLocation &&
        (g_cds_cfg.fakeLat != 0.0 || g_cds_cfg.fakeLon != 0.0)) {
        return [[CLLocation alloc] initWithLatitude:g_cds_cfg.fakeLat longitude:g_cds_cfg.fakeLon];
    }
    return g_orig_loc_mgr ? ((CLLocation *(*)(id, SEL))g_orig_loc_mgr)(self, _cmd) : nil;
}

static IMP g_orig_fm_exists = NULL;
static IMP g_orig_fm_exists_dir = NULL;
static IMP g_orig_fm_contents_path = NULL;
static IMP g_orig_fm_contents_url = NULL;
static IMP g_orig_fm_subpaths = NULL;
static IMP g_orig_fm_subpaths_err = NULL;

static BOOL cds_should_filter_ns_entry(NSString *item) {
    if (![item isKindOfClass:[NSString class]] || item.length == 0) return NO;
    const char *base = [item.lastPathComponent UTF8String];
    if (base && cds_is_hidden_entry_name(base)) return YES;
    const char *full = [item UTF8String];
    if (full && cds_is_hidden_path(full)) return YES;
    return NO;
}

static NSArray<NSString *> *cds_filter_string_entries(NSArray<NSString *> *items) {
    if (!g_cds_cfg.enabled || ![items isKindOfClass:[NSArray class]] || items.count == 0) {
        return items;
    }
    NSMutableArray<NSString *> *out = nil;
    for (NSUInteger i = 0; i < items.count; i++) {
        NSString *s = items[i];
        if (cds_should_filter_ns_entry(s)) {
            if (!out) {
                out = [NSMutableArray arrayWithCapacity:items.count];
                for (NSUInteger j = 0; j < i; j++) [out addObject:items[j]];
            }
        } else if (out) {
            [out addObject:s];
        }
    }
    return out ?: items;
}

static BOOL imp_fm_exists(id self, SEL _cmd, NSString *path) {
    if ([path isKindOfClass:[NSString class]] && path.length > 0 && cds_is_path_denied([path UTF8String])) {
        return NO;
    }
    return g_orig_fm_exists ? ((BOOL (*)(id, SEL, NSString *))g_orig_fm_exists)(self, _cmd, path) : NO;
}

static BOOL imp_fm_exists_dir(id self, SEL _cmd, NSString *path, BOOL *isDirectory) {
    if ([path isKindOfClass:[NSString class]] && path.length > 0 && cds_is_path_denied([path UTF8String])) {
        if (isDirectory) *isDirectory = NO;
        return NO;
    }
    return g_orig_fm_exists_dir ? ((BOOL (*)(id, SEL, NSString *, BOOL *))g_orig_fm_exists_dir)(self, _cmd, path, isDirectory) : NO;
}

static NSArray<NSString *> *imp_fm_contents_path(id self, SEL _cmd, NSString *path, NSError **error) {
    if ([path isKindOfClass:[NSString class]] && path.length > 0 && cds_is_path_denied([path UTF8String])) {
        if (error) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:nil];
        }
        return nil;
    }
    NSArray<NSString *> *res = g_orig_fm_contents_path
        ? ((NSArray *(*)(id, SEL, NSString *, NSError **))g_orig_fm_contents_path)(self, _cmd, path, error)
        : nil;
    return cds_filter_string_entries(res);
}

static NSArray<NSURL *> *imp_fm_contents_url(id self, SEL _cmd, NSURL *url, NSArray<NSURLResourceKey> *keys, NSDirectoryEnumerationOptions mask, NSError **error) {
    if ([url isKindOfClass:[NSURL class]] && url.isFileURL && url.path.length > 0 &&
        cds_is_path_denied([url.path UTF8String])) {
        if (error) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:nil];
        }
        return nil;
    }
    NSArray<NSURL *> *res = g_orig_fm_contents_url
        ? ((NSArray *(*)(id, SEL, NSURL *, NSArray *, NSDirectoryEnumerationOptions, NSError **))g_orig_fm_contents_url)(self, _cmd, url, keys, mask, error)
        : nil;
    if (!g_cds_cfg.enabled || ![res isKindOfClass:[NSArray class]] || res.count == 0) {
        return res;
    }
    NSMutableArray<NSURL *> *out = nil;
    for (NSUInteger i = 0; i < res.count; i++) {
        NSURL *u = res[i];
        BOOL hide = NO;
        if ([u isKindOfClass:[NSURL class]]) {
            const char *base = [u.lastPathComponent UTF8String];
            const char *full = u.isFileURL ? [u.path UTF8String] : NULL;
            hide = (base && cds_is_hidden_entry_name(base)) || (full && cds_is_hidden_path(full));
        }
        if (hide) {
            if (!out) {
                out = [NSMutableArray arrayWithCapacity:res.count];
                for (NSUInteger j = 0; j < i; j++) [out addObject:res[j]];
            }
        } else if (out) {
            [out addObject:u];
        }
    }
    return out ?: res;
}

static NSArray<NSString *> *imp_fm_subpaths(id self, SEL _cmd, NSString *path) {
    if ([path isKindOfClass:[NSString class]] && path.length > 0 && cds_is_path_denied([path UTF8String])) {
        return nil;
    }
    NSArray<NSString *> *res = g_orig_fm_subpaths
        ? ((NSArray *(*)(id, SEL, NSString *))g_orig_fm_subpaths)(self, _cmd, path)
        : nil;
    return cds_filter_string_entries(res);
}

static NSArray<NSString *> *imp_fm_subpaths_err(id self, SEL _cmd, NSString *path, NSError **error) {
    if ([path isKindOfClass:[NSString class]] && path.length > 0 && cds_is_path_denied([path UTF8String])) {
        if (error) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:nil];
        }
        return nil;
    }
    NSArray<NSString *> *res = g_orig_fm_subpaths_err
        ? ((NSArray *(*)(id, SEL, NSString *, NSError **))g_orig_fm_subpaths_err)(self, _cmd, path, error)
        : nil;
    return cds_filter_string_entries(res);
}

static IMP g_orig_fm_attrs = NULL;
static IMP g_orig_fm_fs_attrs = NULL;
static IMP g_orig_url_get_resval = NULL;
static IMP g_orig_url_resvals = NULL;

static NSDictionary<NSFileAttributeKey, id> *imp_fm_fs_attrs(id self, SEL _cmd, NSString *path, NSError **error) {
    if ([path isKindOfClass:[NSString class]] && path.length > 0 && cds_is_path_denied([path UTF8String])) {
        if (error) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:nil];
        }
        return nil;
    }
    NSDictionary<NSFileAttributeKey, id> *res = g_orig_fm_fs_attrs
        ? ((NSDictionary *(*)(id, SEL, NSString *, NSError **))g_orig_fm_fs_attrs)(self, _cmd, path, error)
        : nil;
    if (res && g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeDiskTotalBytes > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        NSNumber *origSz = res[NSFileSystemSize];
        if (![origSz isKindOfClass:[NSNumber class]] || [origSz unsignedLongLongValue] >= (8ULL << 30)) {
            NSMutableDictionary<NSFileAttributeKey, id> *mut = [res mutableCopy];
            mut[NSFileSystemSize]     = @(g_cds_cfg.fakeDiskTotalBytes);
            mut[NSFileSystemFreeSize] = @(g_cds_cfg.fakeDiskFreeBytes);
            mut[NSFileSystemNumber]   = @((NSInteger)(uint32_t)g_cds_cfg.fakeFsid0);
            return mut;
        }
    }
    return res;
}

static BOOL imp_url_get_resval(id self, SEL _cmd, id *value, NSURLResourceKey key, NSError **error) {
    BOOL ok = g_orig_url_get_resval
        ? ((BOOL (*)(id, SEL, id *, NSURLResourceKey, NSError **))g_orig_url_get_resval)(self, _cmd, value, key, error)
        : NO;
    if (ok && value && g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeDiskTotalBytes > 0 &&
        [self isKindOfClass:[NSURL class]] && [(NSURL *)self isFileURL] &&
        [key isKindOfClass:[NSString class]] &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        if ([key isEqualToString:NSURLVolumeTotalCapacityKey]) {
            *value = @(g_cds_cfg.fakeDiskTotalBytes);
        } else if ([key isEqualToString:NSURLVolumeAvailableCapacityKey] ||
                   [key isEqualToString:NSURLVolumeAvailableCapacityForImportantUsageKey] ||
                   [key isEqualToString:NSURLVolumeAvailableCapacityForOpportunisticUsageKey]) {
            *value = @(g_cds_cfg.fakeDiskFreeBytes);
        }
    }
    return ok;
}

static NSDictionary<NSURLResourceKey, id> *imp_url_resvals(id self, SEL _cmd, NSArray<NSURLResourceKey> *keys, NSError **error) {
    NSDictionary<NSURLResourceKey, id> *res = g_orig_url_resvals
        ? ((NSDictionary *(*)(id, SEL, NSArray *, NSError **))g_orig_url_resvals)(self, _cmd, keys, error)
        : nil;
    if (res && g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeDiskTotalBytes > 0 &&
        [self isKindOfClass:[NSURL class]] && [(NSURL *)self isFileURL] &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        BOOL hasTot  = (res[NSURLVolumeTotalCapacityKey] != nil);
        BOOL hasFree = (res[NSURLVolumeAvailableCapacityKey] != nil);
        BOOL hasImp  = (res[NSURLVolumeAvailableCapacityForImportantUsageKey] != nil);
        BOOL hasOpp  = (res[NSURLVolumeAvailableCapacityForOpportunisticUsageKey] != nil);
        if (hasTot || hasFree || hasImp || hasOpp) {
            NSMutableDictionary<NSURLResourceKey, id> *mut = [res mutableCopy];
            if (hasTot)  mut[NSURLVolumeTotalCapacityKey] = @(g_cds_cfg.fakeDiskTotalBytes);
            if (hasFree) mut[NSURLVolumeAvailableCapacityKey] = @(g_cds_cfg.fakeDiskFreeBytes);
            if (hasImp)  mut[NSURLVolumeAvailableCapacityForImportantUsageKey] = @(g_cds_cfg.fakeDiskFreeBytes);
            if (hasOpp)  mut[NSURLVolumeAvailableCapacityForOpportunisticUsageKey] = @(g_cds_cfg.fakeDiskFreeBytes);
            return mut;
        }
    }
    return res;
}

static NSDictionary<NSFileAttributeKey, id> *imp_fm_attrs(id self, SEL _cmd, NSString *path, NSError **error) {
    if ([path isKindOfClass:[NSString class]] && path.length > 0 && cds_is_path_denied([path UTF8String])) {
        if (error) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:nil];
        }
        return nil;
    }
    NSDictionary<NSFileAttributeKey, id> *res = g_orig_fm_attrs
        ? ((NSDictionary *(*)(id, SEL, NSString *, NSError **))g_orig_fm_attrs)(self, _cmd, path, error)
        : nil;
    if (res && [path isKindOfClass:[NSString class]] && path.length > 0 &&
        cds_is_app_container_or_bundle_path([path UTF8String])) {
        NSTimeInterval instTs = (NSTimeInterval)g_cds_cfg.fakeInstallTime + ((NSTimeInterval)g_cds_cfg.fakeInstallNsec / 1000000000.0);
        NSDate *instDate = [NSDate dateWithTimeIntervalSince1970:instTs];
        NSDate *cDate = res[NSFileCreationDate];
        NSDate *mDate = res[NSFileModificationDate];
        BOOL needPatch = ([cDate isKindOfClass:[NSDate class]] && [cDate timeIntervalSince1970] < instTs) ||
                         ([mDate isKindOfClass:[NSDate class]] && [mDate timeIntervalSince1970] < instTs);
        if (needPatch) {
            NSMutableDictionary *mut = [res mutableCopy];
            if ([cDate isKindOfClass:[NSDate class]] && [cDate timeIntervalSince1970] < instTs) {
                mut[NSFileCreationDate] = instDate;
            }
            if ([mDate isKindOfClass:[NSDate class]] && [mDate timeIntervalSince1970] < instTs) {
                mut[NSFileModificationDate] = instDate;
            }
            return mut;
        }
    }
    return res;
}

void cds_install_objc_hooks(void) {
    if (!g_cds_cfg.enabled) return;

    /* UIDevice */
    Class devCls = [UIDevice class];
    g_orig_dev_name   = cds_hook_inst(devCls, @selector(name), (IMP)imp_dev_name);
    g_orig_dev_sysver = cds_hook_inst(devCls, @selector(systemVersion), (IMP)imp_dev_sysver);
    g_orig_dev_idfv   = cds_hook_inst(devCls, @selector(identifierForVendor), (IMP)imp_dev_idfv);
    g_orig_dev_batlvl = cds_hook_inst(devCls, @selector(batteryLevel), (IMP)imp_dev_batlvl);
    g_orig_dev_batst  = cds_hook_inst(devCls, @selector(batteryState), (IMP)imp_dev_batst);

    /* NSProcessInfo */
    Class piCls = [NSProcessInfo class];
    g_orig_pi_osver    = cds_hook_inst(piCls, @selector(operatingSystemVersion), (IMP)imp_pi_osver);
    g_orig_pi_osverstr = cds_hook_inst(piCls, @selector(operatingSystemVersionString), (IMP)imp_pi_osverstr);
    g_orig_pi_procs    = cds_hook_inst(piCls, @selector(processorCount), (IMP)imp_pi_procs);
    g_orig_pi_actprocs = cds_hook_inst(piCls, @selector(activeProcessorCount), (IMP)imp_pi_actprocs);
    g_orig_pi_physmem  = cds_hook_inst(piCls, @selector(physicalMemory), (IMP)imp_pi_physmem);
    g_orig_pi_uptime   = cds_hook_inst(piCls, @selector(systemUptime), (IMP)imp_pi_uptime);

    /* UIScreen.brightness always active (even when optFakeScreenSize == NO) to rotate static physical brightness per fakeUDID */
    g_orig_scr_brightness = cds_hook_inst([UIScreen class], @selector(brightness), (IMP)imp_scr_brightness);

    /* UIScreen & UIWindow safeAreaInsets (caller-aware: system layout gets native SE 2 geometry, app code gets virtual geometry) */
    if (g_cds_cfg.optFakeScreenSize) {
        Class scrCls = [UIScreen class];
        g_orig_scr_bounds   = cds_hook_inst(scrCls, @selector(bounds), (IMP)imp_scr_bounds);
        g_orig_scr_scale    = cds_hook_inst(scrCls, @selector(scale), (IMP)imp_scr_scale);
        g_orig_scr_nbounds  = cds_hook_inst(scrCls, @selector(nativeBounds), (IMP)imp_scr_nbounds);
        g_orig_scr_nscale   = cds_hook_inst(scrCls, @selector(nativeScale), (IMP)imp_scr_nscale);
        g_orig_scr_appframe = cds_hook_inst(scrCls, @selector(applicationFrame), (IMP)imp_scr_appframe);

        Class modeCls = [UIScreenMode class];
        if (modeCls) {
            g_orig_scrmode_size = cds_hook_inst(modeCls, @selector(size), (IMP)imp_scrmode_size);
        }

        if (@available(iOS 11.0, *)) {
            Class viewCls = [UIView class];
            g_orig_view_safe_area = cds_hook_inst(viewCls, @selector(safeAreaInsets), (IMP)imp_view_safe_area);
        }
    }

    /* Metal GPU spoofing (active under optFakeModel even when optFakeScreenSize == NO) */
    if (g_cds_cfg.optFakeModel) {
        char mtl_lib[64] = {0};
        CDS_DEC_BUF(mtl_lib, K_LIB_METAL);
        CDS_DEC_BUF(g_sym_mtl_def, K_SYM_MTL_DEF);
        CDS_DEC_BUF(g_sym_mtl_all, K_SYM_MTL_ALL);
        void *mtl_h = dlopen(mtl_lib, RTLD_LAZY);
        if (mtl_h) {
            g_orig_mtl_default = (mtl_create_def_fn)dlsym(mtl_h, g_sym_mtl_def);
            g_orig_mtl_all     = (mtl_copy_all_fn)dlsym(mtl_h, g_sym_mtl_all);
            if (g_orig_mtl_default) {
                cds_register_imp_pair((const void *)&cds_wrap_mtl_default, (const void *)g_orig_mtl_default);
            }
            if (g_orig_mtl_all) {
                cds_register_imp_pair((const void *)&cds_wrap_mtl_all, (const void *)g_orig_mtl_all);
            }
            struct cds_rebinding mtl_rebinds[2];
            size_t mtl_rcnt = 0;
            if (g_sym_mtl_def[0]) {
                mtl_rebinds[mtl_rcnt].name        = g_sym_mtl_def;
                mtl_rebinds[mtl_rcnt].replacement = (void *)cds_wrap_mtl_default;
                mtl_rebinds[mtl_rcnt].replaced    = (void **)&g_orig_mtl_default;
                mtl_rcnt++;
            }
            if (g_sym_mtl_all[0]) {
                mtl_rebinds[mtl_rcnt].name        = g_sym_mtl_all;
                mtl_rebinds[mtl_rcnt].replacement = (void *)cds_wrap_mtl_all;
                mtl_rebinds[mtl_rcnt].replaced    = (void **)&g_orig_mtl_all;
                mtl_rcnt++;
            }
            if (mtl_rcnt > 0) {
                cds_rebind_symbols(mtl_rebinds, mtl_rcnt);
            }
            if (g_orig_mtl_default) {
                void *dev0 = g_orig_mtl_default();
                if (dev0) {
                    cds_hook_mtl_device_cls_once(object_getClass((__bridge id)dev0));
                    CFRelease(dev0);
                }
            }
        }
    }

    /* CoreTelephony */
    if (g_cds_cfg.optFakeCarrier) {
        Class carCls = [CTCarrier class];
        g_orig_car_name = cds_hook_inst(carCls, @selector(carrierName), (IMP)imp_car_name);
        g_orig_car_mcc  = cds_hook_inst(carCls, @selector(mobileCountryCode), (IMP)imp_car_mcc);
        g_orig_car_mnc  = cds_hook_inst(carCls, @selector(mobileNetworkCode), (IMP)imp_car_mnc);
        g_orig_car_iso  = cds_hook_inst(carCls, @selector(isoCountryCode), (IMP)imp_car_iso);
        g_orig_car_voip = cds_hook_inst(carCls, @selector(allowsVOIP), (IMP)imp_car_voip);

        Class netCls = [CTTelephonyNetworkInfo class];
        g_orig_net_svctech = cds_hook_inst(netCls, @selector(serviceCurrentRadioAccessTechnology), (IMP)imp_net_svctech);
        g_orig_net_curtech = cds_hook_inst(netCls, @selector(currentRadioAccessTechnology), (IMP)imp_net_curtech);
        g_orig_net_svcprov = cds_hook_inst(netCls, @selector(serviceSubscriberCellularProviders), (IMP)imp_net_svcprov);
        g_orig_net_subprov = cds_hook_inst(netCls, @selector(subscriberCellularProvider), (IMP)imp_net_subprov);
    }

    /* StoreKit SKStorefront (ensure framework is loaded before class lookup) */
    {
        char sk_p[96] = {0};
        CDS_DEC_BUF(sk_p, K_PATH_STOREKIT);
        dlopen(sk_p, RTLD_LAZY);
        Class sfCls = NSClassFromString(CDS_NS(K_CLS_SKSTOREFRONT));
        if (sfCls) {
            g_orig_sf_country = cds_hook_inst(sfCls, @selector(countryCode), (IMP)imp_sf_country);
            g_orig_sf_ident   = cds_hook_inst(sfCls, @selector(identifier), (IMP)imp_sf_ident);
        }
    }

    /* DeviceCheck & AppAttest (DCAppAttestService / DCDevice unsupported state) */
    if (g_cds_cfg.enabled) {
        dlopen("/System/Library/Frameworks/DeviceCheck.framework/DeviceCheck", RTLD_LAZY);
        Class dcaCls = NSClassFromString(@"DCAppAttestService");
        if (dcaCls) {
            g_orig_dca_cls_supp  = cds_hook_cls(dcaCls, @selector(isSupported), (IMP)imp_dca_cls_supp);
            g_orig_dca_inst_supp = cds_hook_inst(dcaCls, @selector(isSupported), (IMP)imp_dca_inst_supp);
            g_orig_dca_genkey    = cds_hook_inst(dcaCls, @selector(generateKeyWithCompletionHandler:), (IMP)imp_dca_genkey);
            g_orig_dca_attest    = cds_hook_inst(dcaCls, @selector(attestKey:clientDataHash:completionHandler:), (IMP)imp_dca_attest);
            g_orig_dca_assert    = cds_hook_inst(dcaCls, @selector(generateAssertion:clientDataHash:completionHandler:), (IMP)imp_dca_assert);
        }
        Class dcdCls = NSClassFromString(@"DCDevice");
        if (dcdCls) {
            g_orig_dcd_cls_supp  = cds_hook_cls(dcdCls, @selector(isSupported), (IMP)imp_dcd_cls_supp);
            g_orig_dcd_inst_supp = cds_hook_inst(dcdCls, @selector(isSupported), (IMP)imp_dcd_inst_supp);
            g_orig_dcd_gentok    = cds_hook_inst(dcdCls, @selector(generateTokenWithCompletionHandler:), (IMP)imp_dcd_gentok);
        }
    }

    /* PushKit PKPushCredentials token rotation per profile */
    if (g_cds_cfg.enabled) {
        dlopen("/System/Library/Frameworks/PushKit.framework/PushKit", RTLD_LAZY);
        Class pkCls = NSClassFromString(@"PKPushCredentials");
        if (pkCls) {
            g_orig_pk_token = cds_hook_inst(pkCls, @selector(token), (IMP)imp_pk_token);
        }
    }

    /* NSTimeZone & NSLocale */
    if (g_cds_cfg.optFakeTimeZone) {
        Class tzCls = [NSTimeZone class];
        g_orig_tz_local  = cds_hook_cls(tzCls, @selector(localTimeZone), (IMP)imp_tz_local);
        g_orig_tz_system = cds_hook_cls(tzCls, @selector(systemTimeZone), (IMP)imp_tz_system);
    }
    if (g_cds_cfg.optFakeLocale || g_cds_cfg.optFakeLanguage) {
        Class locCls = [NSLocale class];
        g_orig_loc_pref = cds_hook_cls(locCls, @selector(preferredLanguages), (IMP)imp_loc_pref);
        g_orig_loc_id   = cds_hook_inst(locCls, @selector(localeIdentifier), (IMP)imp_loc_id);
        g_orig_loc_cc   = cds_hook_inst(locCls, @selector(countryCode), (IMP)imp_loc_cc);
    }

    /* NSBundle */
    Class bndCls = [NSBundle class];
    g_orig_bnd_info   = cds_hook_inst(bndCls, @selector(infoDictionary), (IMP)imp_bnd_info);
    g_orig_bnd_objkey = cds_hook_inst(bndCls, @selector(objectForInfoDictionaryKey:), (IMP)imp_bnd_objkey);
    g_orig_bnd_allfw  = cds_hook_cls(bndCls, @selector(allFrameworks), (IMP)imp_bnd_allfw);

    /* NSDictionary (SystemVersion.plist) */
    if (g_cds_cfg.optFakeVersion) {
        Class dictCls = [NSDictionary class];
        g_orig_dict_file = cds_hook_cls(dictCls, @selector(dictionaryWithContentsOfFile:), (IMP)imp_dict_file);
        g_orig_dict_url  = cds_hook_cls(dictCls, @selector(dictionaryWithContentsOfURL:), (IMP)imp_dict_url);
    }

    /* NSData (always active when enabled: redirects injected bundle Mach-O -> .troll-fools.bak & SystemVersion.plist) */
    {
        Class dataCls = [NSData class];
        g_orig_data_file     = cds_hook_cls(dataCls, @selector(dataWithContentsOfFile:), (IMP)imp_data_file);
        g_orig_data_file_opt = cds_hook_cls(dataCls, @selector(dataWithContentsOfFile:options:error:), (IMP)imp_data_file_opt);
        g_orig_data_url      = cds_hook_cls(dataCls, @selector(dataWithContentsOfURL:), (IMP)imp_data_url);
        g_orig_data_url_opt  = cds_hook_cls(dataCls, @selector(dataWithContentsOfURL:options:error:), (IMP)imp_data_url_opt);
    }

    /* NSMutableURLRequest */
    Class reqCls = [NSMutableURLRequest class];
    g_orig_req_setval = cds_hook_inst(reqCls, @selector(setValue:forHTTPHeaderField:), (IMP)imp_req_setval);

    /* NEHotspotNetwork */
    Class hsCls = NSClassFromString(@"NEHotspotNetwork");
    if (hsCls) {
        g_orig_hs_ssid  = cds_hook_inst(hsCls, @selector(SSID), (IMP)imp_hs_ssid);
        g_orig_hs_bssid = cds_hook_inst(hsCls, @selector(BSSID), (IMP)imp_hs_bssid);
    }

    /* CLLocationManager */
    if (g_cds_cfg.optFakeLocation) {
        Class locMgr = [CLLocationManager class];
        g_orig_loc_mgr = cds_hook_inst(locMgr, @selector(location), (IMP)imp_loc_mgr);
    }

    /* NSFileManager */
    Class fmCls = [NSFileManager class];
    g_orig_fm_exists        = cds_hook_inst(fmCls, @selector(fileExistsAtPath:), (IMP)imp_fm_exists);
    g_orig_fm_exists_dir    = cds_hook_inst(fmCls, @selector(fileExistsAtPath:isDirectory:), (IMP)imp_fm_exists_dir);
    g_orig_fm_contents_path = cds_hook_inst(fmCls, @selector(contentsOfDirectoryAtPath:error:), (IMP)imp_fm_contents_path);
    g_orig_fm_contents_url  = cds_hook_inst(fmCls, @selector(contentsOfDirectoryAtURL:includingPropertiesForKeys:options:error:), (IMP)imp_fm_contents_url);
    g_orig_fm_subpaths      = cds_hook_inst(fmCls, @selector(subpathsAtPath:), (IMP)imp_fm_subpaths);
    g_orig_fm_subpaths_err  = cds_hook_inst(fmCls, @selector(subpathsOfDirectoryAtPath:error:), (IMP)imp_fm_subpaths_err);
    g_orig_fm_attrs         = cds_hook_inst(fmCls, @selector(attributesOfItemAtPath:error:), (IMP)imp_fm_attrs);
    g_orig_fm_fs_attrs      = cds_hook_inst(fmCls, @selector(attributesOfFileSystemForPath:error:), (IMP)imp_fm_fs_attrs);

    /* NSURL volume capacity keys */
    Class urlCls = [NSURL class];
    g_orig_url_get_resval = cds_hook_inst(urlCls, @selector(getResourceValue:forKey:error:), (IMP)imp_url_get_resval);
    g_orig_url_resvals    = cds_hook_inst(urlCls, @selector(resourceValuesForKeys:error:), (IMP)imp_url_resvals);
}
