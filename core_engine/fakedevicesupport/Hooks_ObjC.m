#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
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
#import "Hooks_ObjC.h"
#include <CommonCrypto/CommonDigest.h>
#include <dlfcn.h>
#include <math.h>
#include <os/lock.h>
#include <stdio.h>
#include <stdlib.h>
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
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeMemoryGB > 0) {
        return (unsigned long long)g_cds_cfg.fakeMemoryGB * 1024ULL * 1024ULL * 1024ULL;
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

#pragma mark - UIScreen, UIWindowScene, UIWindow (Virtual Viewport Downscale), UIStatusBarManager & UITouch

typedef struct {
    Class cls;
    IMP orig_bounds;
} CDSCoordSpaceSlot;

static IMP g_orig_scr_bounds = NULL;
static IMP g_orig_scr_scale = NULL;
static IMP g_orig_scr_nbounds = NULL;
static IMP g_orig_scr_nscale = NULL;
static IMP g_orig_scr_appframe = NULL;
static IMP g_orig_scrmode_size = NULL;
static IMP g_orig_view_safe_area = NULL;
static IMP g_orig_tc_dispscale = NULL;
static IMP g_orig_scr_maxfps = NULL;
static IMP g_orig_scr_coord = NULL;
static IMP g_orig_scr_fcoord = NULL;
static IMP g_orig_wscene_coord = NULL;
static IMP g_orig_win_setframe = NULL;
static IMP g_orig_win_frame = NULL;
static IMP g_orig_win_bounds = NULL;
static IMP g_orig_win_make_key_vis = NULL;
static IMP g_orig_win_set_wscene = NULL;
static IMP g_orig_win_did_move_win = NULL;
static IMP g_orig_win_layout_sub = NULL;
static IMP g_orig_view_transform = NULL;
static IMP g_orig_view_center = NULL;
static IMP g_orig_view_cscale = NULL;
static IMP g_orig_view_setframe = NULL;
static IMP g_orig_view_conv_pt_to = NULL;
static IMP g_orig_view_conv_pt_from = NULL;
static IMP g_orig_view_conv_rc_to = NULL;
static IMP g_orig_view_conv_rc_from = NULL;
static IMP g_orig_view_conv_pt_to_cs = NULL;
static IMP g_orig_view_conv_pt_from_cs = NULL;
static IMP g_orig_view_conv_rc_to_cs = NULL;
static IMP g_orig_view_conv_rc_from_cs = NULL;
static IMP g_orig_win_conv_pt_to = NULL;
static IMP g_orig_win_conv_pt_from = NULL;
static IMP g_orig_win_conv_rc_to = NULL;
static IMP g_orig_win_conv_rc_from = NULL;
static IMP g_orig_win_conv_pt_to_win = NULL;
static IMP g_orig_win_conv_pt_from_win = NULL;
static IMP g_orig_win_conv_rc_to_win = NULL;
static IMP g_orig_win_conv_rc_from_win = NULL;
static IMP g_orig_note_userinfo = NULL;
static IMP g_orig_note_name = NULL;
static IMP g_orig_layer_delegate = NULL;
static IMP g_orig_layer_frame = NULL;
static IMP g_orig_layer_position = NULL;
static IMP g_orig_layer_affine = NULL;
static IMP g_orig_layer_xform3d = NULL;
static IMP g_orig_layer_cscale = NULL;
static IMP g_orig_sbm_frame = NULL;
static IMP g_orig_app_sb_frame = NULL;
static IMP g_orig_touch_loc = NULL;
static IMP g_orig_touch_prev_loc = NULL;
static IMP g_orig_touch_prec_loc = NULL;
static IMP g_orig_touch_prec_prev_loc = NULL;

static CDSCoordSpaceSlot g_cs_slots[8];
static int g_cs_slot_cnt = 0;
static os_unfair_lock g_cs_lock = OS_UNFAIR_LOCK_INIT;

static Class g_win_cls = Nil;
static Class g_view_cls = Nil;
static Class g_vc_cls = Nil;
static Class g_cls_win_layer = Nil;
static Class g_cls_text_effects_win = Nil;
static Class g_cls_remote_kb_win = Nil;
static Class g_cls_sb_win = Nil;
static Class g_cls_priv_sb_win = Nil;
static _Thread_local bool g_in_win_xform = false;
static _Thread_local bool g_in_geom_hook = false;

static CGFloat g_cached_real_w = 0.0;
static CGFloat g_cached_real_h = 0.0;

static void cds_get_real_screen_size(CGFloat *outW, CGFloat *outH) {
    CGFloat rw = g_cached_real_w;
    CGFloat rh = g_cached_real_h;
    if ((rw <= 0.0 || rh <= 0.0) && [NSThread isMainThread] && g_orig_scr_bounds) {
        UIScreen *ms = [UIScreen mainScreen];
        if (ms) {
            CGRect r = ((CGRect (*)(id, SEL))g_orig_scr_bounds)(ms, @selector(bounds));
            if (r.size.width > 0.0 && r.size.height > 0.0) {
                rw = (r.size.width <= r.size.height) ? r.size.width : r.size.height;
                rh = (r.size.width <= r.size.height) ? r.size.height : r.size.width;
                g_cached_real_w = rw;
                g_cached_real_h = rh;
            }
        }
    }
    if (rw <= 0.0) rw = 375.0;
    if (rh <= 0.0) rh = 667.0;
    *outW = rw;
    *outH = rh;
}

static bool cds_has_dynamic_island(void) {
    const char *m = g_cds_cfg.fakeModel;
    if (strcmp(m, "iPhone17,5") == 0) {
        return false; /* iPhone 16e uses 390x844 notch */
    }
    if (strncmp(m, "iPhone15,", 9) == 0 ||
        strncmp(m, "iPhone16,", 9) == 0 ||
        strncmp(m, "iPhone17,", 9) == 0 ||
        strncmp(m, "iPhone18,", 9) == 0) {
        return true;
    }
    int h = (int)(g_cds_cfg.fakeScreenHeight + 0.5);
    return (h == 852 || h == 874 || h == 932 || h == 956);
}

static CGFloat cds_fake_statusbar_height(void) {
    if (cds_has_dynamic_island()) {
        return 54.0;
    }
    if (g_cds_cfg.fakeScreenHeight >= 844.0) {
        return 47.0;
    }
    if (g_cds_cfg.fakeScreenHeight >= 812.0) {
        return 44.0;
    }
    return 20.0;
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
        if (cds_has_dynamic_island()) {
            return UIEdgeInsetsMake(59.0, 0.0, 34.0, 0.0);
        } else if (g_cds_cfg.fakeScreenHeight >= 844.0) {
            return UIEdgeInsetsMake(47.0, 0.0, 34.0, 0.0);
        } else if (g_cds_cfg.fakeScreenHeight >= 780.0) {
            return UIEdgeInsetsMake(44.0, 0.0, 34.0, 0.0);
        }
    }
    return g_orig_view_safe_area
        ? ((UIEdgeInsets (*)(id, SEL))g_orig_view_safe_area)(self, _cmd)
        : UIEdgeInsetsMake(0.0, 0.0, 0.0, 0.0);
}

static CGFloat imp_tc_dispscale(id self, SEL _cmd) {
    CGFloat orig = g_orig_tc_dispscale ? ((CGFloat (*)(id, SEL))g_orig_tc_dispscale)(self, _cmd) : 0.0;
    if (orig > 0.0 && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize && g_cds_cfg.fakeScreenScale > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return (CGFloat)g_cds_cfg.fakeScreenScale;
    }
    return orig;
}

static NSInteger imp_scr_maxfps(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return 60;
    }
    return g_orig_scr_maxfps ? ((NSInteger (*)(id, SEL))g_orig_scr_maxfps)(self, _cmd) : 60;
}

static const CDSCoordSpaceSlot *cds_find_cs_slot(id self) {
    if (!self) return NULL;
    Class c = object_getClass(self);
    int cnt = g_cs_slot_cnt;
    for (int i = 0; i < cnt; i++) {
        if (g_cs_slots[i].cls == c) {
            return &g_cs_slots[i];
        }
    }
    for (int i = 0; i < cnt; i++) {
        if (g_cs_slots[i].cls && [c isSubclassOfClass:g_cs_slots[i].cls]) {
            return &g_cs_slots[i];
        }
    }
    return (cnt > 0) ? &g_cs_slots[0] : NULL;
}

static CGRect imp_cs_slot_bounds(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return CGRectMake(0, 0, g_cds_cfg.fakeScreenWidth, g_cds_cfg.fakeScreenHeight);
    }
    const CDSCoordSpaceSlot *slot = cds_find_cs_slot(self);
    return (slot && slot->orig_bounds)
        ? ((CGRect (*)(id, SEL))slot->orig_bounds)(self, _cmd)
        : CGRectMake(0, 0, 0, 0);
}

static void cds_hook_coord_space_cls(Class cls) {
    if (!cls || cls == [UIScreen class] || [cls isSubclassOfClass:[UIView class]]) return;
    os_unfair_lock_lock(&g_cs_lock);
    for (int i = 0; i < g_cs_slot_cnt; i++) {
        if (g_cs_slots[i].cls == cls) {
            os_unfair_lock_unlock(&g_cs_lock);
            return;
        }
    }
    if (g_cs_slot_cnt < 8) {
        IMP orig = cds_hook_inst(cls, @selector(bounds), (IMP)imp_cs_slot_bounds);
        if (orig) {
            int idx = g_cs_slot_cnt;
            g_cs_slots[idx].cls = cls;
            g_cs_slots[idx].orig_bounds = orig;
            g_cs_slot_cnt++;
        }
    }
    os_unfair_lock_unlock(&g_cs_lock);
}

static void cds_maybe_hook_coord_space_obj(id cs) {
    if (!cs) return;
    cds_hook_coord_space_cls(object_getClass(cs));
}

static id imp_scr_coord(id self, SEL _cmd) {
    id cs = g_orig_scr_coord ? ((id (*)(id, SEL))g_orig_scr_coord)(self, _cmd) : nil;
    if (cs && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize) {
        cds_maybe_hook_coord_space_obj(cs);
    }
    return cs;
}

static id imp_scr_fcoord(id self, SEL _cmd) {
    id cs = g_orig_scr_fcoord ? ((id (*)(id, SEL))g_orig_scr_fcoord)(self, _cmd) : nil;
    if (cs && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize) {
        cds_maybe_hook_coord_space_obj(cs);
    }
    return cs;
}

static id imp_wscene_coord(id self, SEL _cmd) {
    id cs = g_orig_wscene_coord ? ((id (*)(id, SEL))g_orig_wscene_coord)(self, _cmd) : nil;
    if (cs && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize) {
        cds_maybe_hook_coord_space_obj(cs);
    }
    return cs;
}

static inline bool cds_obj_is_kind_of(__unsafe_unretained id obj, Class targetCls) {
    if (!obj || !targetCls) return false;
    Class c = object_getClass(obj);
    while (c) {
        if (c == targetCls) return true;
        c = class_getSuperclass(c);
    }
    return false;
}

static bool cds_is_keyboard_or_effects_window(__unsafe_unretained id win) {
    if (!win) return false;
    if (g_cls_text_effects_win && cds_obj_is_kind_of(win, g_cls_text_effects_win)) return true;
    if (g_cls_remote_kb_win && cds_obj_is_kind_of(win, g_cls_remote_kb_win)) return true;
    return false;
}

static bool cds_is_system_overlay_window(__unsafe_unretained id win) {
    if (!win) return true;
    if (cds_is_keyboard_or_effects_window(win)) return true;
    if (g_cls_sb_win && cds_obj_is_kind_of(win, g_cls_sb_win)) return true;
    if (g_cls_priv_sb_win && cds_obj_is_kind_of(win, g_cls_priv_sb_win)) return true;
    return false;
}

static inline CGAffineTransform cds_xform_identity(void) {
    CGAffineTransform t = { 1.0, 0.0, 0.0, 1.0, 0.0, 0.0 };
    return t;
}

static inline CGAffineTransform cds_xform_scale(CGFloat sx, CGFloat sy) {
    CGAffineTransform t = { sx, 0.0, 0.0, sy, 0.0, 0.0 };
    return t;
}

static inline bool cds_xform_is_identity(CGAffineTransform t) {
    return (fabs(t.a - 1.0) < 0.0001 && fabs(t.b) < 0.0001 &&
            fabs(t.c) < 0.0001 && fabs(t.d - 1.0) < 0.0001 &&
            fabs(t.tx) < 0.0001 && fabs(t.ty) < 0.0001);
}

static inline CATransform3D cds_cat3d_identity(void) {
    CATransform3D t;
    memset(&t, 0, sizeof(t));
    t.m11 = 1.0;
    t.m22 = 1.0;
    t.m33 = 1.0;
    t.m44 = 1.0;
    return t;
}

static inline CGAffineTransform cds_raw_view_transform(__unsafe_unretained UIView *v) {
    if (!v) return cds_xform_identity();
    bool prev = g_in_geom_hook;
    g_in_geom_hook = true;
    CGAffineTransform t = g_orig_view_transform
        ? ((CGAffineTransform (*)(__unsafe_unretained id, SEL))g_orig_view_transform)(v, @selector(transform))
        : v.transform;
    g_in_geom_hook = prev;
    return t;
}

static inline CGPoint cds_raw_view_center(__unsafe_unretained UIView *v) {
    if (!v) return CGPointMake(0.0, 0.0);
    bool prev = g_in_geom_hook;
    g_in_geom_hook = true;
    CGPoint p = g_orig_view_center
        ? ((CGPoint (*)(__unsafe_unretained id, SEL))g_orig_view_center)(v, @selector(center))
        : v.center;
    g_in_geom_hook = prev;
    return p;
}

static inline CGRect cds_raw_win_bounds(__unsafe_unretained UIWindow *w) {
    if (!w) return CGRectMake(0.0, 0.0, 0.0, 0.0);
    bool prev = g_in_geom_hook;
    g_in_geom_hook = true;
    CGRect r = g_orig_win_bounds
        ? ((CGRect (*)(__unsafe_unretained id, SEL))g_orig_win_bounds)(w, @selector(bounds))
        : w.bounds;
    g_in_geom_hook = prev;
    return r;
}

static inline CGRect cds_raw_win_frame(__unsafe_unretained UIWindow *w) {
    if (!w) return CGRectMake(0.0, 0.0, 0.0, 0.0);
    bool prev = g_in_geom_hook;
    g_in_geom_hook = true;
    CGRect r = g_orig_win_frame
        ? ((CGRect (*)(__unsafe_unretained id, SEL))g_orig_win_frame)(w, @selector(frame))
        : w.frame;
    g_in_geom_hook = prev;
    return r;
}

static bool cds_is_active_downscaled_window(__unsafe_unretained id win, CGFloat *outFakeW, CGFloat *outFakeH) {
    if (!win || !g_win_cls || !cds_obj_is_kind_of(win, g_win_cls)) return false;
    if (cds_is_system_overlay_window(win)) return false;
    if (!g_cds_cfg.enabled || !g_cds_cfg.optFakeScreenSize ||
        g_cds_cfg.fakeScreenWidth <= 0.0 || g_cds_cfg.fakeScreenHeight <= 0.0) {
        return false;
    }
    CGAffineTransform tx = cds_raw_view_transform((UIView *)win);
    if (cds_xform_is_identity(tx)) return false;
    CGFloat realW = 375.0, realH = 667.0;
    cds_get_real_screen_size(&realW, &realH);
    CGFloat fakeW = (CGFloat)g_cds_cfg.fakeScreenWidth;
    CGFloat fakeH = (CGFloat)g_cds_cfg.fakeScreenHeight;
    if (fabs(tx.a - (realW / fakeW)) < 0.01 &&
        fabs(tx.d - (realH / fakeH)) < 0.01 &&
        fabs(tx.b) < 0.001 && fabs(tx.c) < 0.001) {
        if (outFakeW) *outFakeW = fakeW;
        if (outFakeH) *outFakeH = fakeH;
        return true;
    }
    return false;
}

static bool cds_is_fullscreen_target_rect(CGRect r, CGFloat realW, CGFloat realH, CGFloat fakeW, CGFloat fakeH) {
    if (fabs(r.origin.x) > 1.5 || fabs(r.origin.y) > 1.5) {
        return false;
    }
    CGFloat minW = (realW < fakeW ? realW : fakeW) - 2.0;
    CGFloat minH = (realH < fakeH ? realH : fakeH) - 2.0;
    return (r.size.width >= minW && r.size.height >= minH);
}

static bool cds_should_downscale_window(UIWindow *win, CGFloat realW, CGFloat realH, CGFloat fakeW, CGFloat fakeH) {
    if (!win || cds_is_system_overlay_window(win)) return false;
    if (fabs(fakeW - realW) < 0.5 && fabs(fakeH - realH) < 0.5) return false;
    CGAffineTransform tx = cds_raw_view_transform(win);
    if (!cds_xform_is_identity(tx)) {
        CGFloat sx = realW / fakeW;
        CGFloat sy = realH / fakeH;
        return (fabs(tx.a - sx) < 0.01 && fabs(tx.d - sy) < 0.01 &&
                fabs(tx.b) < 0.001 && fabs(tx.c) < 0.001);
    }
    CGRect b = cds_raw_win_bounds(win);
    if (win.isKeyWindow || win.rootViewController != nil) {
        if (b.size.width <= 0.5 && b.size.height <= 0.5) return true;
        CGFloat minW = (realW < fakeW ? realW : fakeW) - 2.0;
        CGFloat minH = (realH < fakeH ? realH : fakeH) - 2.0;
        if (b.size.width >= minW && b.size.height >= minH) return true;
    }
    CGRect f = cds_raw_win_frame(win);
    return cds_is_fullscreen_target_rect(f, realW, realH, fakeW, fakeH);
}

static void cds_apply_window_downscale(UIWindow *win) {
    if (!win || g_in_win_xform || ![NSThread isMainThread]) return;
    if (!g_cds_cfg.enabled || !g_cds_cfg.optFakeScreenSize ||
        g_cds_cfg.fakeScreenWidth <= 0.0 || g_cds_cfg.fakeScreenHeight <= 0.0) {
        return;
    }
    CGFloat realW = 375.0, realH = 667.0;
    cds_get_real_screen_size(&realW, &realH);
    CGFloat fakeW = (CGFloat)g_cds_cfg.fakeScreenWidth;
    CGFloat fakeH = (CGFloat)g_cds_cfg.fakeScreenHeight;
    if (!cds_should_downscale_window(win, realW, realH, fakeW, fakeH)) return;

    CGFloat sx = realW / fakeW;
    CGFloat sy = realH / fakeH;
    CGRect curB = cds_raw_win_bounds(win);
    CGPoint curC = cds_raw_view_center(win);
    CGAffineTransform curT = cds_raw_view_transform(win);
    if (fabs(curB.origin.x) < 0.5 && fabs(curB.origin.y) < 0.5 &&
        fabs(curB.size.width - fakeW) < 0.5 && fabs(curB.size.height - fakeH) < 0.5 &&
        fabs(curC.x - realW * 0.5) < 0.5 && fabs(curC.y - realH * 0.5) < 0.5 &&
        fabs(curT.a - sx) < 0.0005 && fabs(curT.d - sy) < 0.0005 &&
        fabs(curT.b) < 0.0005 && fabs(curT.c) < 0.0005) {
        return;
    }

    g_in_win_xform = true;
    win.transform = cds_xform_identity();
    if (g_orig_win_setframe) {
        ((void (*)(id, SEL, CGRect))g_orig_win_setframe)(win, @selector(setFrame:), CGRectMake(0.0, 0.0, fakeW, fakeH));
    }
    win.bounds = CGRectMake(0.0, 0.0, fakeW, fakeH);
    win.center = CGPointMake(realW * 0.5, realH * 0.5);
    win.transform = cds_xform_scale(sx, sy);
    g_in_win_xform = false;
}

static void imp_win_setframe(id self, SEL _cmd, CGRect frame) {
    if (!g_in_win_xform && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0.0 && g_cds_cfg.fakeScreenHeight > 0.0 &&
        [NSThread isMainThread] && !cds_is_system_overlay_window(self)) {
        CGFloat realW = 375.0, realH = 667.0;
        cds_get_real_screen_size(&realW, &realH);
        CGFloat fakeW = (CGFloat)g_cds_cfg.fakeScreenWidth;
        CGFloat fakeH = (CGFloat)g_cds_cfg.fakeScreenHeight;
        if ((fabs(fakeW - realW) >= 0.5 || fabs(fakeH - realH) >= 0.5) &&
            cds_is_fullscreen_target_rect(frame, realW, realH, fakeW, fakeH)) {
            g_in_win_xform = true;
            UIWindow *win = (UIWindow *)self;
            win.transform = cds_xform_identity();
            if (g_orig_win_setframe) {
                ((void (*)(id, SEL, CGRect))g_orig_win_setframe)(self, _cmd, CGRectMake(0.0, 0.0, fakeW, fakeH));
            }
            win.bounds = CGRectMake(0.0, 0.0, fakeW, fakeH);
            win.center = CGPointMake(realW * 0.5, realH * 0.5);
            win.transform = cds_xform_scale(realW / fakeW, realH / fakeH);
            g_in_win_xform = false;
            return;
        }
    }
    if (g_orig_win_setframe) {
        ((void (*)(id, SEL, CGRect))g_orig_win_setframe)(self, _cmd, frame);
    }
}

static CGRect imp_win_frame(__unsafe_unretained id self, SEL _cmd) {
    if (!g_in_win_xform && !g_in_geom_hook && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0.0 && g_cds_cfg.fakeScreenHeight > 0.0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        bool match = cds_is_active_downscaled_window(self, NULL, NULL) || cds_is_keyboard_or_effects_window(self);
        g_in_geom_hook = false;
        if (match) {
            return CGRectMake(0.0, 0.0, (CGFloat)g_cds_cfg.fakeScreenWidth, (CGFloat)g_cds_cfg.fakeScreenHeight);
        }
    }
    return g_orig_win_frame
        ? ((CGRect (*)(__unsafe_unretained id, SEL))g_orig_win_frame)(self, _cmd)
        : CGRectMake(0.0, 0.0, 0.0, 0.0);
}

static CGRect imp_win_bounds(__unsafe_unretained id self, SEL _cmd) {
    if (!g_in_win_xform && !g_in_geom_hook && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0.0 && g_cds_cfg.fakeScreenHeight > 0.0 &&
        cds_is_keyboard_or_effects_window(self) &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return CGRectMake(0.0, 0.0, (CGFloat)g_cds_cfg.fakeScreenWidth, (CGFloat)g_cds_cfg.fakeScreenHeight);
    }
    return g_orig_win_bounds
        ? ((CGRect (*)(__unsafe_unretained id, SEL))g_orig_win_bounds)(self, _cmd)
        : CGRectMake(0.0, 0.0, 0.0, 0.0);
}

static void imp_win_make_key_vis(id self, SEL _cmd) {
    if (g_orig_win_make_key_vis) {
        ((void (*)(id, SEL))g_orig_win_make_key_vis)(self, _cmd);
    }
    cds_apply_window_downscale((UIWindow *)self);
}

static void imp_win_set_wscene(id self, SEL _cmd, id scene) {
    if (g_orig_win_set_wscene) {
        ((void (*)(id, SEL, id))g_orig_win_set_wscene)(self, _cmd, scene);
    }
    cds_apply_window_downscale((UIWindow *)self);
}

static void imp_win_did_move_win(id self, SEL _cmd) {
    if (g_orig_win_did_move_win) {
        ((void (*)(id, SEL))g_orig_win_did_move_win)(self, _cmd);
    }
    cds_apply_window_downscale((UIWindow *)self);
}

static void imp_win_layout_sub(id self, SEL _cmd) {
    cds_apply_window_downscale((UIWindow *)self);
    if (g_orig_win_layout_sub) {
        ((void (*)(id, SEL))g_orig_win_layout_sub)(self, _cmd);
    }
}

/* Layer 1: UIView / UIWindow coordinate conversions when targetView == nil */
static inline void *cds_downscaled_owner_window_ptr(__unsafe_unretained id viewOrWin) {
    if (!viewOrWin || !g_win_cls) return NULL;
    __unsafe_unretained UIWindow *w = cds_obj_is_kind_of(viewOrWin, g_win_cls)
        ? (UIWindow *)viewOrWin
        : ((UIView *)viewOrWin).window;
    if (w && cds_is_active_downscaled_window(w, NULL, NULL)) {
        return (__bridge void *)w;
    }
    return NULL;
}

static CGPoint imp_view_conv_pt_to(__unsafe_unretained id self, SEL _cmd, CGPoint pt, __unsafe_unretained UIView *view) {
    if (view == nil && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        void *w_ptr = cds_downscaled_owner_window_ptr(self);
        if (w_ptr) {
            __unsafe_unretained UIWindow *w = (__bridge UIWindow *)w_ptr;
            if (self == w) {
                g_in_geom_hook = false;
                return pt;
            }
            CGPoint res = g_orig_view_conv_pt_to
                ? ((CGPoint (*)(__unsafe_unretained id, SEL, CGPoint, __unsafe_unretained UIView *))g_orig_view_conv_pt_to)(self, _cmd, pt, w)
                : pt;
            g_in_geom_hook = false;
            return res;
        }
        g_in_geom_hook = false;
    }
    return g_orig_view_conv_pt_to
        ? ((CGPoint (*)(__unsafe_unretained id, SEL, CGPoint, __unsafe_unretained UIView *))g_orig_view_conv_pt_to)(self, _cmd, pt, view)
        : pt;
}

static CGPoint imp_view_conv_pt_from(__unsafe_unretained id self, SEL _cmd, CGPoint pt, __unsafe_unretained UIView *view) {
    if (view == nil && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        void *w_ptr = cds_downscaled_owner_window_ptr(self);
        if (w_ptr) {
            __unsafe_unretained UIWindow *w = (__bridge UIWindow *)w_ptr;
            if (self == w) {
                g_in_geom_hook = false;
                return pt;
            }
            CGPoint res = g_orig_view_conv_pt_from
                ? ((CGPoint (*)(__unsafe_unretained id, SEL, CGPoint, __unsafe_unretained UIView *))g_orig_view_conv_pt_from)(self, _cmd, pt, w)
                : pt;
            g_in_geom_hook = false;
            return res;
        }
        g_in_geom_hook = false;
    }
    return g_orig_view_conv_pt_from
        ? ((CGPoint (*)(__unsafe_unretained id, SEL, CGPoint, __unsafe_unretained UIView *))g_orig_view_conv_pt_from)(self, _cmd, pt, view)
        : pt;
}

static CGRect imp_view_conv_rc_to(__unsafe_unretained id self, SEL _cmd, CGRect rect, __unsafe_unretained UIView *view) {
    if (view == nil && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        void *w_ptr = cds_downscaled_owner_window_ptr(self);
        if (w_ptr) {
            __unsafe_unretained UIWindow *w = (__bridge UIWindow *)w_ptr;
            if (self == w) {
                g_in_geom_hook = false;
                return rect;
            }
            CGRect res = g_orig_view_conv_rc_to
                ? ((CGRect (*)(__unsafe_unretained id, SEL, CGRect, __unsafe_unretained UIView *))g_orig_view_conv_rc_to)(self, _cmd, rect, w)
                : rect;
            g_in_geom_hook = false;
            return res;
        }
        g_in_geom_hook = false;
    }
    return g_orig_view_conv_rc_to
        ? ((CGRect (*)(__unsafe_unretained id, SEL, CGRect, __unsafe_unretained UIView *))g_orig_view_conv_rc_to)(self, _cmd, rect, view)
        : rect;
}

static CGRect imp_view_conv_rc_from(__unsafe_unretained id self, SEL _cmd, CGRect rect, __unsafe_unretained UIView *view) {
    if (view == nil && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        void *w_ptr = cds_downscaled_owner_window_ptr(self);
        if (w_ptr) {
            __unsafe_unretained UIWindow *w = (__bridge UIWindow *)w_ptr;
            if (self == w) {
                g_in_geom_hook = false;
                return rect;
            }
            CGRect res = g_orig_view_conv_rc_from
                ? ((CGRect (*)(__unsafe_unretained id, SEL, CGRect, __unsafe_unretained UIView *))g_orig_view_conv_rc_from)(self, _cmd, rect, w)
                : rect;
            g_in_geom_hook = false;
            return res;
        }
        g_in_geom_hook = false;
    }
    return g_orig_view_conv_rc_from
        ? ((CGRect (*)(__unsafe_unretained id, SEL, CGRect, __unsafe_unretained UIView *))g_orig_view_conv_rc_from)(self, _cmd, rect, view)
        : rect;
}

static CGPoint imp_win_conv_pt_to(__unsafe_unretained id self, SEL _cmd, CGPoint pt, __unsafe_unretained UIView *view) {
    if (view == nil && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        bool active = cds_is_active_downscaled_window(self, NULL, NULL);
        g_in_geom_hook = false;
        if (active) return pt;
    }
    return g_orig_win_conv_pt_to
        ? ((CGPoint (*)(__unsafe_unretained id, SEL, CGPoint, __unsafe_unretained UIView *))g_orig_win_conv_pt_to)(self, _cmd, pt, view)
        : pt;
}

static CGPoint imp_win_conv_pt_from(__unsafe_unretained id self, SEL _cmd, CGPoint pt, __unsafe_unretained UIView *view) {
    if (view == nil && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        bool active = cds_is_active_downscaled_window(self, NULL, NULL);
        g_in_geom_hook = false;
        if (active) return pt;
    }
    return g_orig_win_conv_pt_from
        ? ((CGPoint (*)(__unsafe_unretained id, SEL, CGPoint, __unsafe_unretained UIView *))g_orig_win_conv_pt_from)(self, _cmd, pt, view)
        : pt;
}

static CGRect imp_win_conv_rc_to(__unsafe_unretained id self, SEL _cmd, CGRect rect, __unsafe_unretained UIView *view) {
    if (view == nil && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        bool active = cds_is_active_downscaled_window(self, NULL, NULL);
        g_in_geom_hook = false;
        if (active) return rect;
    }
    return g_orig_win_conv_rc_to
        ? ((CGRect (*)(__unsafe_unretained id, SEL, CGRect, __unsafe_unretained UIView *))g_orig_win_conv_rc_to)(self, _cmd, rect, view)
        : rect;
}

static CGRect imp_win_conv_rc_from(__unsafe_unretained id self, SEL _cmd, CGRect rect, __unsafe_unretained UIView *view) {
    if (view == nil && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        bool active = cds_is_active_downscaled_window(self, NULL, NULL);
        g_in_geom_hook = false;
        if (active) return rect;
    }
    return g_orig_win_conv_rc_from
        ? ((CGRect (*)(__unsafe_unretained id, SEL, CGRect, __unsafe_unretained UIView *))g_orig_win_conv_rc_from)(self, _cmd, rect, view)
        : rect;
}

static CGPoint imp_win_conv_pt_to_win(__unsafe_unretained id self, SEL _cmd, CGPoint pt, __unsafe_unretained UIWindow *win) {
    if (win == nil && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        bool active = cds_is_active_downscaled_window(self, NULL, NULL);
        g_in_geom_hook = false;
        if (active) return pt;
    }
    return g_orig_win_conv_pt_to_win
        ? ((CGPoint (*)(__unsafe_unretained id, SEL, CGPoint, __unsafe_unretained UIWindow *))g_orig_win_conv_pt_to_win)(self, _cmd, pt, win)
        : pt;
}

static CGPoint imp_win_conv_pt_from_win(__unsafe_unretained id self, SEL _cmd, CGPoint pt, __unsafe_unretained UIWindow *win) {
    if (win == nil && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        bool active = cds_is_active_downscaled_window(self, NULL, NULL);
        g_in_geom_hook = false;
        if (active) return pt;
    }
    return g_orig_win_conv_pt_from_win
        ? ((CGPoint (*)(__unsafe_unretained id, SEL, CGPoint, __unsafe_unretained UIWindow *))g_orig_win_conv_pt_from_win)(self, _cmd, pt, win)
        : pt;
}

static CGRect imp_win_conv_rc_to_win(__unsafe_unretained id self, SEL _cmd, CGRect rect, __unsafe_unretained UIWindow *win) {
    if (win == nil && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        bool active = cds_is_active_downscaled_window(self, NULL, NULL);
        g_in_geom_hook = false;
        if (active) return rect;
    }
    return g_orig_win_conv_rc_to_win
        ? ((CGRect (*)(__unsafe_unretained id, SEL, CGRect, __unsafe_unretained UIWindow *))g_orig_win_conv_rc_to_win)(self, _cmd, rect, win)
        : rect;
}

static CGRect imp_win_conv_rc_from_win(__unsafe_unretained id self, SEL _cmd, CGRect rect, __unsafe_unretained UIWindow *win) {
    if (win == nil && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        bool active = cds_is_active_downscaled_window(self, NULL, NULL);
        g_in_geom_hook = false;
        if (active) return rect;
    }
    return g_orig_win_conv_rc_from_win
        ? ((CGRect (*)(__unsafe_unretained id, SEL, CGRect, __unsafe_unretained UIWindow *))g_orig_win_conv_rc_from_win)(self, _cmd, rect, win)
        : rect;
}

static inline bool cds_is_nonview_coord_space(__unsafe_unretained id cs) {
    if (!cs) return false;
    if (g_view_cls && cds_obj_is_kind_of(cs, g_view_cls)) return false;
    return true;
}

static CGPoint imp_view_conv_pt_to_cs(__unsafe_unretained id self, SEL _cmd, CGPoint pt, __unsafe_unretained id<UICoordinateSpace> cs) {
    if (cds_is_nonview_coord_space(cs) && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        void *w_ptr = cds_downscaled_owner_window_ptr(self);
        if (w_ptr) {
            __unsafe_unretained UIWindow *w = (__bridge UIWindow *)w_ptr;
            if (self == w) {
                g_in_geom_hook = false;
                return pt;
            }
            CGPoint res = g_orig_view_conv_pt_to_cs
                ? ((CGPoint (*)(__unsafe_unretained id, SEL, CGPoint, __unsafe_unretained id))g_orig_view_conv_pt_to_cs)(self, _cmd, pt, w)
                : pt;
            g_in_geom_hook = false;
            return res;
        }
        g_in_geom_hook = false;
    }
    return g_orig_view_conv_pt_to_cs
        ? ((CGPoint (*)(__unsafe_unretained id, SEL, CGPoint, __unsafe_unretained id))g_orig_view_conv_pt_to_cs)(self, _cmd, pt, cs)
        : pt;
}

static CGPoint imp_view_conv_pt_from_cs(__unsafe_unretained id self, SEL _cmd, CGPoint pt, __unsafe_unretained id<UICoordinateSpace> cs) {
    if (cds_is_nonview_coord_space(cs) && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        void *w_ptr = cds_downscaled_owner_window_ptr(self);
        if (w_ptr) {
            __unsafe_unretained UIWindow *w = (__bridge UIWindow *)w_ptr;
            if (self == w) {
                g_in_geom_hook = false;
                return pt;
            }
            CGPoint res = g_orig_view_conv_pt_from_cs
                ? ((CGPoint (*)(__unsafe_unretained id, SEL, CGPoint, __unsafe_unretained id))g_orig_view_conv_pt_from_cs)(self, _cmd, pt, w)
                : pt;
            g_in_geom_hook = false;
            return res;
        }
        g_in_geom_hook = false;
    }
    return g_orig_view_conv_pt_from_cs
        ? ((CGPoint (*)(__unsafe_unretained id, SEL, CGPoint, __unsafe_unretained id))g_orig_view_conv_pt_from_cs)(self, _cmd, pt, cs)
        : pt;
}

static CGRect imp_view_conv_rc_to_cs(__unsafe_unretained id self, SEL _cmd, CGRect rect, __unsafe_unretained id<UICoordinateSpace> cs) {
    if (cds_is_nonview_coord_space(cs) && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        void *w_ptr = cds_downscaled_owner_window_ptr(self);
        if (w_ptr) {
            __unsafe_unretained UIWindow *w = (__bridge UIWindow *)w_ptr;
            if (self == w) {
                g_in_geom_hook = false;
                return rect;
            }
            CGRect res = g_orig_view_conv_rc_to_cs
                ? ((CGRect (*)(__unsafe_unretained id, SEL, CGRect, __unsafe_unretained id))g_orig_view_conv_rc_to_cs)(self, _cmd, rect, w)
                : rect;
            g_in_geom_hook = false;
            return res;
        }
        g_in_geom_hook = false;
    }
    return g_orig_view_conv_rc_to_cs
        ? ((CGRect (*)(__unsafe_unretained id, SEL, CGRect, __unsafe_unretained id))g_orig_view_conv_rc_to_cs)(self, _cmd, rect, cs)
        : rect;
}

static CGRect imp_view_conv_rc_from_cs(__unsafe_unretained id self, SEL _cmd, CGRect rect, __unsafe_unretained id<UICoordinateSpace> cs) {
    if (cds_is_nonview_coord_space(cs) && !g_in_win_xform && !g_in_geom_hook &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        void *w_ptr = cds_downscaled_owner_window_ptr(self);
        if (w_ptr) {
            __unsafe_unretained UIWindow *w = (__bridge UIWindow *)w_ptr;
            if (self == w) {
                g_in_geom_hook = false;
                return rect;
            }
            CGRect res = g_orig_view_conv_rc_from_cs
                ? ((CGRect (*)(__unsafe_unretained id, SEL, CGRect, __unsafe_unretained id))g_orig_view_conv_rc_from_cs)(self, _cmd, rect, w)
                : rect;
            g_in_geom_hook = false;
            return res;
        }
        g_in_geom_hook = false;
    }
    return g_orig_view_conv_rc_from_cs
        ? ((CGRect (*)(__unsafe_unretained id, SEL, CGRect, __unsafe_unretained id))g_orig_view_conv_rc_from_cs)(self, _cmd, rect, cs)
        : rect;
}

static void imp_view_setframe(__unsafe_unretained id self, SEL _cmd, CGRect frame) {
    if (!g_in_win_xform && !g_in_geom_hook && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0.0 && g_cds_cfg.fakeScreenHeight > 0.0 &&
        (!g_win_cls || !cds_obj_is_kind_of(self, g_win_cls))) {
        CGFloat rw = g_cached_real_w > 0.0 ? g_cached_real_w : 375.0;
        CGFloat rh = g_cached_real_h > 0.0 ? g_cached_real_h : 667.0;
        CGFloat fw = (CGFloat)g_cds_cfg.fakeScreenWidth;
        CGFloat fh = (CGFloat)g_cds_cfg.fakeScreenHeight;
        if ((fabs(fw - rw) >= 1.0 || fabs(fh - rh) >= 1.0) &&
            fabs(frame.origin.x) < 0.5 && fabs(frame.origin.y) < 0.5 &&
            fabs(frame.size.width - rw) < 1.0 && fabs(frame.size.height - rh) < 1.0 &&
            [NSThread isMainThread] && g_vc_cls) {
            g_in_geom_hook = true;
            __unsafe_unretained UIResponder *nr = [((UIResponder *)self) nextResponder];
            if (nr && cds_obj_is_kind_of(nr, g_vc_cls)) {
                __unsafe_unretained UIViewController *vc = (UIViewController *)nr;
                if ([vc isViewLoaded] && vc.view == self) {
                    __unsafe_unretained UIWindow *ow = ((UIView *)self).window;
                    if (ow == nil || cds_is_active_downscaled_window(ow, NULL, NULL)) {
                        frame = CGRectMake(0.0, 0.0, fw, fh);
                    }
                }
            }
            g_in_geom_hook = false;
        }
    }
    if (g_orig_view_setframe) {
        ((void (*)(__unsafe_unretained id, SEL, CGRect))g_orig_view_setframe)(self, _cmd, frame);
    }
}

/* Keyboard notification frame scaling (ObjC + Swift Notification._unconditionallyBridgeFromObjectiveC) */
static bool cds_is_keyboard_frame_notification(__unsafe_unretained NSString *name) {
    if (!name || ![name hasPrefix:@"UIKeyboard"]) return false;
    return ([name isEqualToString:UIKeyboardWillShowNotification] ||
            [name isEqualToString:UIKeyboardDidShowNotification] ||
            [name isEqualToString:UIKeyboardWillChangeFrameNotification] ||
            [name isEqualToString:UIKeyboardDidChangeFrameNotification] ||
            [name isEqualToString:UIKeyboardWillHideNotification] ||
            [name isEqualToString:UIKeyboardDidHideNotification]);
}

static bool cds_is_kb_note_app_caller(const void *ret_addr) {
    if (!ret_addr) return false;
    if (cds_is_app_caller(ret_addr)) return true;
    Dl_info dli;
    memset(&dli, 0, sizeof(dli));
    if (dladdr(ret_addr, &dli) != 0) {
        if (dli.dli_fname != NULL) {
            if (strstr(dli.dli_fname, "UIKit") != NULL ||
                strstr(dli.dli_fname, "WebKit") != NULL ||
                strstr(dli.dli_fname, "TextInput") != NULL) {
                return false;
            }
            if (strstr(dli.dli_fname, "libswift") != NULL) {
                return true;
            }
        }
        if (dli.dli_sname != NULL &&
            strstr(dli.dli_sname, "BridgeFromObjectiveC") != NULL) {
            return true;
        }
    }
    return false;
}

static inline CGRect cds_scale_kb_rect_to_fake(CGRect r, CGFloat realW, CGFloat realH, CGFloat fakeW, CGFloat fakeH) {
    if (fabs(r.size.width - fakeW) < 0.5 && fabs(fakeW - realW) >= 2.0) {
        return r;
    }
    CGFloat sx = fakeW / realW;
    CGFloat sy = fakeH / realH;
    CGRect sr;
    sr.origin.x    = (fabs(r.origin.x) < 0.5) ? 0.0 : (r.origin.x * sx);
    sr.origin.y    = fakeH - (realH - r.origin.y) * sy;
    sr.size.width  = (fabs(r.size.width - realW) < 1.0) ? fakeW : (r.size.width * sx);
    sr.size.height = r.size.height * sy;
    return sr;
}

static NSDictionary *imp_note_userinfo(__unsafe_unretained id self, SEL _cmd) {
    NSDictionary *orig = g_orig_note_userinfo
        ? ((NSDictionary *(*)(__unsafe_unretained id, SEL))g_orig_note_userinfo)(self, _cmd)
        : nil;
    if (!orig || g_in_win_xform || g_in_geom_hook ||
        !g_cds_cfg.enabled || !g_cds_cfg.optFakeScreenSize ||
        g_cds_cfg.fakeScreenWidth <= 0.0 || g_cds_cfg.fakeScreenHeight <= 0.0) {
        return orig;
    }
    NSString *name = g_orig_note_name
        ? ((NSString *(*)(__unsafe_unretained id, SEL))g_orig_note_name)(self, @selector(name))
        : [((NSNotification *)self) name];
    if (!cds_is_keyboard_frame_notification(name)) {
        return orig;
    }
    if (!cds_is_kb_note_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return orig;
    }
    CGFloat realW = 375.0, realH = 667.0;
    cds_get_real_screen_size(&realW, &realH);
    CGFloat fakeW = (CGFloat)g_cds_cfg.fakeScreenWidth;
    CGFloat fakeH = (CGFloat)g_cds_cfg.fakeScreenHeight;
    if (realW <= 0.0 || realH <= 0.0 || (fabs(fakeW - realW) < 0.5 && fabs(fakeH - realH) < 0.5)) {
        return orig;
    }

    NSMutableDictionary *mut = nil;
    NSValue *vEnd = orig[UIKeyboardFrameEndUserInfoKey];
    if (vEnd && [vEnd isKindOfClass:[NSValue class]]) {
        CGRect r = [vEnd CGRectValue];
        CGRect sr = cds_scale_kb_rect_to_fake(r, realW, realH, fakeW, fakeH);
        if (!mut) mut = [orig mutableCopy];
        mut[UIKeyboardFrameEndUserInfoKey] = [NSValue valueWithCGRect:sr];
    }
    NSValue *vBeg = orig[UIKeyboardFrameBeginUserInfoKey];
    if (vBeg && [vBeg isKindOfClass:[NSValue class]]) {
        CGRect r = [vBeg CGRectValue];
        CGRect sr = cds_scale_kb_rect_to_fake(r, realW, realH, fakeW, fakeH);
        if (!mut) mut = [orig mutableCopy];
        mut[UIKeyboardFrameBeginUserInfoKey] = [NSValue valueWithCGRect:sr];
    }
    NSValue *vBnd = orig[@"UIKeyboardBoundsUserInfoKey"];
    if (vBnd && [vBnd isKindOfClass:[NSValue class]]) {
        CGRect br = [vBnd CGRectValue];
        if (fabs(br.size.width - realW) < 1.0) {
            if (!mut) mut = [orig mutableCopy];
            mut[@"UIKeyboardBoundsUserInfoKey"] = [NSValue valueWithCGRect:CGRectMake(0.0, 0.0, fakeW, br.size.height * (fakeH / realH))];
        }
    }
    return mut ? [mut copy] : orig;
}

/* Layer 2 & 4: UIView.transform / center / contentScaleFactor & CALayer.frame / position / affineTransform / transform / contentsScale */
static CGAffineTransform imp_view_transform(__unsafe_unretained id self, SEL _cmd) {
    if (!g_in_win_xform && !g_in_geom_hook && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_win_cls && cds_obj_is_kind_of(self, g_win_cls) &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        bool active = cds_is_active_downscaled_window(self, NULL, NULL);
        g_in_geom_hook = false;
        if (active) {
            return cds_xform_identity();
        }
    }
    return g_orig_view_transform
        ? ((CGAffineTransform (*)(__unsafe_unretained id, SEL))g_orig_view_transform)(self, _cmd)
        : cds_xform_identity();
}

static CGPoint imp_view_center(__unsafe_unretained id self, SEL _cmd) {
    if (!g_in_win_xform && !g_in_geom_hook && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_win_cls && cds_obj_is_kind_of(self, g_win_cls) &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        CGFloat fakeW = 0.0, fakeH = 0.0;
        if (cds_is_active_downscaled_window(self, &fakeW, &fakeH)) {
            g_in_geom_hook = false;
            return CGPointMake(fakeW * 0.5, fakeH * 0.5);
        }
        if (cds_is_keyboard_or_effects_window(self) &&
            g_cds_cfg.fakeScreenWidth > 0.0 && g_cds_cfg.fakeScreenHeight > 0.0) {
            g_in_geom_hook = false;
            return CGPointMake((CGFloat)g_cds_cfg.fakeScreenWidth * 0.5,
                               (CGFloat)g_cds_cfg.fakeScreenHeight * 0.5);
        }
        g_in_geom_hook = false;
    }
    return g_orig_view_center
        ? ((CGPoint (*)(__unsafe_unretained id, SEL))g_orig_view_center)(self, _cmd)
        : CGPointMake(0.0, 0.0);
}

static CGFloat imp_view_cscale(__unsafe_unretained id self, SEL _cmd) {
    if (!g_in_win_xform && !g_in_geom_hook && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenScale > 0.0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        CGFloat orig = g_orig_view_cscale
            ? ((CGFloat (*)(__unsafe_unretained id, SEL))g_orig_view_cscale)(self, _cmd)
            : 2.0;
        g_in_geom_hook = false;
        if (orig >= 1.9 && fabs(orig - (CGFloat)g_cds_cfg.fakeScreenScale) > 0.05) {
            return (CGFloat)g_cds_cfg.fakeScreenScale;
        }
        return orig;
    }
    return g_orig_view_cscale
        ? ((CGFloat (*)(__unsafe_unretained id, SEL))g_orig_view_cscale)(self, _cmd)
        : 2.0;
}

static inline void *cds_raw_layer_delegate_ptr(__unsafe_unretained id layer) {
    if (!layer || !g_orig_layer_delegate) return NULL;
    return ((void *(*)(__unsafe_unretained id, SEL))g_orig_layer_delegate)(layer, @selector(delegate));
}

static inline bool cds_is_window_root_layer_candidate(__unsafe_unretained id layer) {
    if (!layer || !g_win_cls) return false;
    if (g_cls_win_layer) {
        return cds_obj_is_kind_of(layer, g_cls_win_layer);
    }
    return true;
}

static CGRect imp_layer_frame(__unsafe_unretained id self, SEL _cmd) {
    if (!g_in_win_xform && !g_in_geom_hook && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_window_root_layer_candidate(self) &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        void *del_ptr = cds_raw_layer_delegate_ptr(self);
        if (del_ptr) {
            __unsafe_unretained id del = (__bridge id)del_ptr;
            if (cds_obj_is_kind_of(del, g_win_cls)) {
                CGFloat fakeW = 0.0, fakeH = 0.0;
                if (cds_is_active_downscaled_window(del, &fakeW, &fakeH)) {
                    g_in_geom_hook = false;
                    return CGRectMake(0.0, 0.0, fakeW, fakeH);
                }
                if (cds_is_keyboard_or_effects_window(del) &&
                    g_cds_cfg.fakeScreenWidth > 0.0 && g_cds_cfg.fakeScreenHeight > 0.0) {
                    g_in_geom_hook = false;
                    return CGRectMake(0.0, 0.0, (CGFloat)g_cds_cfg.fakeScreenWidth, (CGFloat)g_cds_cfg.fakeScreenHeight);
                }
            }
        }
        g_in_geom_hook = false;
    }
    return g_orig_layer_frame
        ? ((CGRect (*)(__unsafe_unretained id, SEL))g_orig_layer_frame)(self, _cmd)
        : CGRectMake(0.0, 0.0, 0.0, 0.0);
}

static CGPoint imp_layer_position(__unsafe_unretained id self, SEL _cmd) {
    if (!g_in_win_xform && !g_in_geom_hook && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_window_root_layer_candidate(self) &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        void *del_ptr = cds_raw_layer_delegate_ptr(self);
        if (del_ptr) {
            __unsafe_unretained id del = (__bridge id)del_ptr;
            if (cds_obj_is_kind_of(del, g_win_cls)) {
                CGFloat fakeW = 0.0, fakeH = 0.0;
                if (cds_is_active_downscaled_window(del, &fakeW, &fakeH)) {
                    g_in_geom_hook = false;
                    return CGPointMake(fakeW * 0.5, fakeH * 0.5);
                }
                if (cds_is_keyboard_or_effects_window(del) &&
                    g_cds_cfg.fakeScreenWidth > 0.0 && g_cds_cfg.fakeScreenHeight > 0.0) {
                    g_in_geom_hook = false;
                    return CGPointMake((CGFloat)g_cds_cfg.fakeScreenWidth * 0.5,
                                       (CGFloat)g_cds_cfg.fakeScreenHeight * 0.5);
                }
            }
        }
        g_in_geom_hook = false;
    }
    return g_orig_layer_position
        ? ((CGPoint (*)(__unsafe_unretained id, SEL))g_orig_layer_position)(self, _cmd)
        : CGPointMake(0.0, 0.0);
}

static CGAffineTransform imp_layer_affine(__unsafe_unretained id self, SEL _cmd) {
    if (!g_in_win_xform && !g_in_geom_hook && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_window_root_layer_candidate(self) &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        void *del_ptr = cds_raw_layer_delegate_ptr(self);
        if (del_ptr) {
            __unsafe_unretained id del = (__bridge id)del_ptr;
            if (cds_is_active_downscaled_window(del, NULL, NULL)) {
                g_in_geom_hook = false;
                return cds_xform_identity();
            }
        }
        g_in_geom_hook = false;
    }
    return g_orig_layer_affine
        ? ((CGAffineTransform (*)(__unsafe_unretained id, SEL))g_orig_layer_affine)(self, _cmd)
        : cds_xform_identity();
}

static CATransform3D imp_layer_xform3d(__unsafe_unretained id self, SEL _cmd) {
    if (!g_in_win_xform && !g_in_geom_hook && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        cds_is_window_root_layer_candidate(self) &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        void *del_ptr = cds_raw_layer_delegate_ptr(self);
        if (del_ptr) {
            __unsafe_unretained id del = (__bridge id)del_ptr;
            if (cds_is_active_downscaled_window(del, NULL, NULL)) {
                g_in_geom_hook = false;
                return cds_cat3d_identity();
            }
        }
        g_in_geom_hook = false;
    }
    return g_orig_layer_xform3d
        ? ((CATransform3D (*)(__unsafe_unretained id, SEL))g_orig_layer_xform3d)(self, _cmd)
        : cds_cat3d_identity();
}

static CGFloat imp_layer_cscale(__unsafe_unretained id self, SEL _cmd) {
    if (!g_in_win_xform && !g_in_geom_hook && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenScale > 0.0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        g_in_geom_hook = true;
        CGFloat orig = g_orig_layer_cscale
            ? ((CGFloat (*)(__unsafe_unretained id, SEL))g_orig_layer_cscale)(self, _cmd)
            : 1.0;
        g_in_geom_hook = false;
        if (orig >= 1.9 && fabs(orig - (CGFloat)g_cds_cfg.fakeScreenScale) > 0.05) {
            return (CGFloat)g_cds_cfg.fakeScreenScale;
        }
        return orig;
    }
    return g_orig_layer_cscale
        ? ((CGFloat (*)(__unsafe_unretained id, SEL))g_orig_layer_cscale)(self, _cmd)
        : 1.0;
}

static CGRect imp_sbm_frame(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return CGRectMake(0.0, 0.0,
                          (CGFloat)g_cds_cfg.fakeScreenWidth,
                          cds_fake_statusbar_height());
    }
    return g_orig_sbm_frame
        ? ((CGRect (*)(id, SEL))g_orig_sbm_frame)(self, _cmd)
        : CGRectMake(0.0, 0.0, 0.0, 0.0);
}

static CGRect imp_app_sb_frame(id self, SEL _cmd) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return CGRectMake(0.0, 0.0,
                          (CGFloat)g_cds_cfg.fakeScreenWidth,
                          cds_fake_statusbar_height());
    }
    return g_orig_app_sb_frame
        ? ((CGRect (*)(id, SEL))g_orig_app_sb_frame)(self, _cmd)
        : CGRectMake(0.0, 0.0, 0.0, 0.0);
}

static CGPoint cds_map_touch_point_for_caller(__unsafe_unretained UITouch *touch, CGPoint pt, __unsafe_unretained UIView *view, const void *ret_addr) {
    if (g_in_win_xform || g_in_geom_hook || !g_cds_cfg.enabled || !g_cds_cfg.optFakeScreenSize ||
        g_cds_cfg.fakeScreenWidth <= 0.0 || g_cds_cfg.fakeScreenHeight <= 0.0 ||
        !cds_is_app_caller(ret_addr)) {
        return pt;
    }
    g_in_geom_hook = true;
    /* When touch belongs to a downscaled app UIWindow, UIKitCore has ALREADY inverse-transformed
       pt into (0..fakeW, 0..fakeH) matching window.bounds — return as-is to prevent double-scaling. */
    __unsafe_unretained UIWindow *tw = touch ? touch.window : nil;
    if (tw != nil && !cds_xform_is_identity(cds_raw_view_transform(tw))) {
        g_in_geom_hook = false;
        return pt;
    }
    /* Unscaled system windows (UIRemoteKeyboardWindow / UITextEffectsWindow): always scale linearly
       unless caller explicitly requested conversion into an already-downscaled target UIView/UIWindow. */
    CGFloat realW = 375.0, realH = 667.0;
    cds_get_real_screen_size(&realW, &realH);
    CGFloat fakeW = (CGFloat)g_cds_cfg.fakeScreenWidth;
    CGFloat fakeH = (CGFloat)g_cds_cfg.fakeScreenHeight;
    if (fabs(fakeW - realW) < 0.5 && fabs(fakeH - realH) < 0.5) {
        g_in_geom_hook = false;
        return pt;
    }
    if (view != nil) {
        if (!cds_xform_is_identity(cds_raw_view_transform(view))) {
            g_in_geom_hook = false;
            return pt;
        }
        __unsafe_unretained UIWindow *vw = (g_win_cls && cds_obj_is_kind_of(view, g_win_cls))
            ? (UIWindow *)view
            : view.window;
        if (vw != nil && !cds_xform_is_identity(cds_raw_view_transform(vw))) {
            g_in_geom_hook = false;
            return pt;
        }
        if (g_win_cls && !cds_obj_is_kind_of(view, g_win_cls)) {
            CGRect vb = view.bounds;
            if (vb.size.width > 0.0 && vb.size.width < realW - 4.0 && vb.size.height < 120.0) {
                g_in_geom_hook = false;
                return pt;
            }
        }
    }
    g_in_geom_hook = false;
    pt.x = pt.x * (fakeW / realW);
    pt.y = pt.y * (fakeH / realH);
    return pt;
}

static CGPoint imp_touch_loc(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained UIView *view) {
    CGPoint pt = g_orig_touch_loc
        ? ((CGPoint (*)(__unsafe_unretained id, SEL, __unsafe_unretained UIView *))g_orig_touch_loc)(self, _cmd, view)
        : CGPointMake(0.0, 0.0);
    return cds_map_touch_point_for_caller((UITouch *)self, pt, view, __builtin_extract_return_addr(__builtin_return_address(0)));
}

static CGPoint imp_touch_prev_loc(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained UIView *view) {
    CGPoint pt = g_orig_touch_prev_loc
        ? ((CGPoint (*)(__unsafe_unretained id, SEL, __unsafe_unretained UIView *))g_orig_touch_prev_loc)(self, _cmd, view)
        : CGPointMake(0.0, 0.0);
    return cds_map_touch_point_for_caller((UITouch *)self, pt, view, __builtin_extract_return_addr(__builtin_return_address(0)));
}

static CGPoint imp_touch_prec_loc(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained UIView *view) {
    CGPoint pt = g_orig_touch_prec_loc
        ? ((CGPoint (*)(__unsafe_unretained id, SEL, __unsafe_unretained UIView *))g_orig_touch_prec_loc)(self, _cmd, view)
        : CGPointMake(0.0, 0.0);
    return cds_map_touch_point_for_caller((UITouch *)self, pt, view, __builtin_extract_return_addr(__builtin_return_address(0)));
}

static CGPoint imp_touch_prec_prev_loc(__unsafe_unretained id self, SEL _cmd, __unsafe_unretained UIView *view) {
    CGPoint pt = g_orig_touch_prec_prev_loc
        ? ((CGPoint (*)(__unsafe_unretained id, SEL, __unsafe_unretained UIView *))g_orig_touch_prec_prev_loc)(self, _cmd, view)
        : CGPointMake(0.0, 0.0);
    return cds_map_touch_point_for_caller((UITouch *)self, pt, view, __builtin_extract_return_addr(__builtin_return_address(0)));
}

#pragma mark - Metal (MTLCreateSystemDefaultDevice / MTLCopyAllDevices)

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
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize && g_cds_cfg.optFakeModel &&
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
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize && g_cds_cfg.optFakeModel) {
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
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize && g_cds_cfg.optFakeModel &&
        g_cds_cfg.fakeMemoryGB > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        if (orig > 0ULL) {
            double scaled = (double)orig * ((double)g_cds_cfg.fakeMemoryGB / 3.0);
            if (scaled > 134217728.0) {
                return ((uint64_t)scaled) & ~0x3FFFULL;
            }
        }
        return (((uint64_t)g_cds_cfg.fakeMemoryGB * 1073741824ULL * 2ULL) / 3ULL) & ~0x3FFFULL;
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
    if (raw && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize) {
        cds_hook_mtl_device_cls_once(object_getClass((__bridge id)raw));
    }
    return raw;
}

static CFArrayRef cds_wrap_mtl_all(void) {
    CFArrayRef raw = g_orig_mtl_all ? g_orig_mtl_all() : NULL;
    if (raw && g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize) {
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
    if (!symbol || !g_cds_cfg.enabled || !g_cds_cfg.optFakeScreenSize) return NULL;
    if (g_orig_mtl_default && strcmp(symbol, "MTLCreateSystemDefaultDevice") == 0) {
        return (void *)&cds_wrap_mtl_default;
    }
    if (g_orig_mtl_all && strcmp(symbol, "MTLCopyAllDevices") == 0) {
        return (void *)&cds_wrap_mtl_all;
    }
    return NULL;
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

#pragma mark - LocalAuthentication (LAContext biometryType alignment)

static IMP g_orig_la_biometry = NULL;
static IMP g_orig_la_caneval = NULL;

static NSInteger cds_fake_biometry_type(void) {
    const char *m = g_cds_cfg.fakeModel;
    if (!m[0] || strncmp(m, "iPhone", 6) != 0) return -1;
    int maj = 0, min = 0;
    if (sscanf(m + 6, "%d,%d", &maj, &min) != 2) return -1;
    if (maj < 6) return 0; /* LABiometryTypeNone */
    if (maj <= 9) return 1; /* LABiometryTypeTouchID (5s..7 Plus) */
    if (maj == 10) {
        /* iPhone10,3 & iPhone10,6 = iPhone X (Face ID); 10,1/10,2/10,4/10,5 = iPhone 8/8 Plus (Touch ID) */
        return (min == 3 || min == 6) ? 2 : 1;
    }
    if ((maj == 12 && min == 8) || (maj == 14 && min == 6)) {
        return 1; /* iPhone SE 2 (12,8) & iPhone SE 3 (14,6) -> LABiometryTypeTouchID */
    }
    return 2; /* All other iPhone X+ models -> LABiometryTypeFaceID */
}

static NSInteger imp_la_biometry(id self, SEL _cmd) {
    NSInteger orig = g_orig_la_biometry
        ? ((NSInteger (*)(id, SEL))g_orig_la_biometry)(self, _cmd)
        : 0;
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        NSInteger bio = cds_fake_biometry_type();
        if (bio >= 0) {
            return bio;
        }
    }
    return orig;
}

static BOOL imp_la_caneval(id self, SEL _cmd, NSInteger policy, NSError * __autoreleasing *error) {
    NSError *localErr = nil;
    BOOL ok = g_orig_la_caneval
        ? ((BOOL (*)(id, SEL, NSInteger, NSError * __autoreleasing *))g_orig_la_caneval)(self, _cmd, policy, &localErr)
        : NO;
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        NSInteger bio = cds_fake_biometry_type();
        if (!ok && bio > 0 && localErr && localErr.code == -6) {
            localErr = [NSError errorWithDomain:(localErr.domain ?: @"com.apple.LocalAuthentication")
                                           code:-7
                                       userInfo:nil];
        }
    }
    if (error) {
        *error = localErr;
    }
    return ok;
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
    return g_orig_data_file ? ((id (*)(id, SEL, NSString *))g_orig_data_file)(self, _cmd, path) : nil;
}

static id imp_data_file_opt(id self, SEL _cmd, NSString *path, NSDataReadingOptions opt, NSError **err) {
    path = cds_redirect_sysver_ns(path);
    return g_orig_data_file_opt ? ((id (*)(id, SEL, NSString *, NSDataReadingOptions, NSError **))g_orig_data_file_opt)(self, _cmd, path, opt, err) : nil;
}

static id imp_data_url(id self, SEL _cmd, NSURL *url) {
    url = cds_redirect_sysver_url(url);
    return g_orig_data_url ? ((id (*)(id, SEL, NSURL *))g_orig_data_url)(self, _cmd, url) : nil;
}

static id imp_data_url_opt(id self, SEL _cmd, NSURL *url, NSDataReadingOptions opt, NSError **err) {
    url = cds_redirect_sysver_url(url);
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
    if (res && g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        NSNumber *tot = res[NSFileSystemSize];
        if ([tot isKindOfClass:[NSNumber class]]) {
            uint64_t totBytes = [tot unsignedLongLongValue];
            uint32_t mult = cds_storage_scale_factor(totBytes);
            if (mult > 1u) {
                NSMutableDictionary *mut = [res mutableCopy];
                mut[NSFileSystemSize] = @(totBytes * (uint64_t)mult);
                NSNumber *freeNum = res[NSFileSystemFreeSize];
                if ([freeNum isKindOfClass:[NSNumber class]]) {
                    mut[NSFileSystemFreeSize] = @([freeNum unsignedLongLongValue] * (uint64_t)mult);
                }
                return mut;
            }
        }
    }
    return res;
}

static bool cds_is_volume_capacity_url_key(NSURLResourceKey key) {
    if (!key) return false;
    if ([key isEqualToString:NSURLVolumeTotalCapacityKey] ||
        [key isEqualToString:NSURLVolumeAvailableCapacityKey]) {
        return true;
    }
    if (@available(iOS 11.0, *)) {
        if ([key isEqualToString:NSURLVolumeAvailableCapacityForImportantUsageKey] ||
            [key isEqualToString:NSURLVolumeAvailableCapacityForOpportunisticUsageKey]) {
            return true;
        }
    }
    return false;
}

static BOOL imp_url_get_resval(id self, SEL _cmd, id *value, NSURLResourceKey key, NSError **error) {
    BOOL ok = g_orig_url_get_resval
        ? ((BOOL (*)(id, SEL, id *, NSURLResourceKey, NSError **))g_orig_url_get_resval)(self, _cmd, value, key, error)
        : NO;
    if (ok && value && [*value isKindOfClass:[NSNumber class]] &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        [((NSURL *)self) isFileURL] && cds_is_volume_capacity_url_key(key) &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        uint64_t hint = [key isEqualToString:NSURLVolumeTotalCapacityKey]
            ? [(NSNumber *)(*value) unsignedLongLongValue]
            : 0ULL;
        uint32_t mult = cds_storage_scale_factor(hint);
        if (mult > 1u) {
            *value = @([(NSNumber *)(*value) unsignedLongLongValue] * (uint64_t)mult);
        }
    }
    return ok;
}

static NSDictionary<NSURLResourceKey, id> *imp_url_resvals(id self, SEL _cmd, NSArray<NSURLResourceKey> *keys, NSError **error) {
    NSDictionary<NSURLResourceKey, id> *res = g_orig_url_resvals
        ? ((NSDictionary *(*)(id, SEL, NSArray *, NSError **))g_orig_url_resvals)(self, _cmd, keys, error)
        : nil;
    if (res && res.count > 0 && g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        [((NSURL *)self) isFileURL] &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        NSNumber *totN = res[NSURLVolumeTotalCapacityKey];
        uint64_t hint = [totN isKindOfClass:[NSNumber class]] ? [totN unsignedLongLongValue] : 0ULL;
        uint32_t mult = cds_storage_scale_factor(hint);
        if (mult > 1u) {
            NSMutableDictionary *mut = nil;
            for (NSURLResourceKey k in res) {
                if (cds_is_volume_capacity_url_key(k) && [res[k] isKindOfClass:[NSNumber class]]) {
                    if (!mut) mut = [res mutableCopy];
                    mut[k] = @([(NSNumber *)res[k] unsignedLongLongValue] * (uint64_t)mult);
                }
            }
            if (mut) return mut;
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

    /* UIScreen, UIWindowScene, UIWindow (Virtual Viewport Downscale), UIStatusBarManager & UITouch */
    if (g_cds_cfg.optFakeScreenSize) {
        Class scrCls = [UIScreen class];
        g_orig_scr_bounds   = cds_hook_inst(scrCls, @selector(bounds), (IMP)imp_scr_bounds);
        g_orig_scr_scale    = cds_hook_inst(scrCls, @selector(scale), (IMP)imp_scr_scale);
        g_orig_scr_nbounds  = cds_hook_inst(scrCls, @selector(nativeBounds), (IMP)imp_scr_nbounds);
        g_orig_scr_nscale   = cds_hook_inst(scrCls, @selector(nativeScale), (IMP)imp_scr_nscale);
        g_orig_scr_appframe = cds_hook_inst(scrCls, @selector(applicationFrame), (IMP)imp_scr_appframe);
        g_orig_scr_maxfps   = cds_hook_inst(scrCls, @selector(maximumFramesPerSecond), (IMP)imp_scr_maxfps);
        g_orig_scr_coord    = cds_hook_inst(scrCls, @selector(coordinateSpace), (IMP)imp_scr_coord);
        g_orig_scr_fcoord   = cds_hook_inst(scrCls, @selector(fixedCoordinateSpace), (IMP)imp_scr_fcoord);

        cds_hook_coord_space_cls(NSClassFromString(@"_UIScreenFixedCoordinateSpace"));
        cds_hook_coord_space_cls(NSClassFromString(@"_UIWindowSceneCoordinateSpace"));

        if (@available(iOS 13.0, *)) {
            Class wsceneCls = [UIWindowScene class];
            if (wsceneCls) {
                g_orig_wscene_coord = cds_hook_inst(wsceneCls, @selector(coordinateSpace), (IMP)imp_wscene_coord);
            }
            Class sbmCls = NSClassFromString(@"UIStatusBarManager");
            if (sbmCls) {
                g_orig_sbm_frame = cds_hook_inst(sbmCls, @selector(statusBarFrame), (IMP)imp_sbm_frame);
            }
        }

        Class appCls = [UIApplication class];
        if (appCls) {
            g_orig_app_sb_frame = cds_hook_inst(appCls, @selector(statusBarFrame), (IMP)imp_app_sb_frame);
        }

        g_cls_text_effects_win = NSClassFromString(@"UITextEffectsWindow");
        g_cls_remote_kb_win    = NSClassFromString(@"UIRemoteKeyboardWindow");
        g_cls_sb_win           = NSClassFromString(@"UIStatusBarWindow");
        g_cls_priv_sb_win      = NSClassFromString(@"_UIStatusBarWindow");
        Class winCls = [UIWindow class];
        Class viewCls = [UIView class];
        g_win_cls  = winCls;
        g_view_cls = viewCls;
        g_vc_cls   = [UIViewController class];
        if (winCls) {
            g_cls_win_layer = [winCls layerClass];
            g_orig_win_frame        = cds_hook_inst(winCls, @selector(frame), (IMP)imp_win_frame);
            g_orig_win_bounds       = cds_hook_inst(winCls, @selector(bounds), (IMP)imp_win_bounds);
            g_orig_win_setframe     = cds_hook_inst(winCls, @selector(setFrame:), (IMP)imp_win_setframe);
            g_orig_win_make_key_vis = cds_hook_inst(winCls, @selector(makeKeyAndVisible), (IMP)imp_win_make_key_vis);
            g_orig_win_did_move_win = cds_hook_inst(winCls, @selector(didMoveToWindow), (IMP)imp_win_did_move_win);
            g_orig_win_layout_sub   = cds_hook_inst(winCls, @selector(layoutSubviews), (IMP)imp_win_layout_sub);
            if (@available(iOS 13.0, *)) {
                g_orig_win_set_wscene = cds_hook_inst(winCls, @selector(setWindowScene:), (IMP)imp_win_set_wscene);
            }
            g_orig_win_conv_pt_to_win   = cds_hook_inst(winCls, @selector(convertPoint:toWindow:), (IMP)imp_win_conv_pt_to_win);
            g_orig_win_conv_pt_from_win = cds_hook_inst(winCls, @selector(convertPoint:fromWindow:), (IMP)imp_win_conv_pt_from_win);
            g_orig_win_conv_rc_to_win   = cds_hook_inst(winCls, @selector(convertRect:toWindow:), (IMP)imp_win_conv_rc_to_win);
            g_orig_win_conv_rc_from_win = cds_hook_inst(winCls, @selector(convertRect:fromWindow:), (IMP)imp_win_conv_rc_from_win);
        }
        if (viewCls) {
            g_orig_view_setframe        = cds_hook_inst(viewCls, @selector(setFrame:), (IMP)imp_view_setframe);
            g_orig_view_transform       = cds_hook_inst(viewCls, @selector(transform), (IMP)imp_view_transform);
            g_orig_view_center          = cds_hook_inst(viewCls, @selector(center), (IMP)imp_view_center);
            g_orig_view_cscale          = cds_hook_inst(viewCls, @selector(contentScaleFactor), (IMP)imp_view_cscale);
            g_orig_view_conv_pt_to      = cds_hook_inst(viewCls, @selector(convertPoint:toView:), (IMP)imp_view_conv_pt_to);
            g_orig_view_conv_pt_from    = cds_hook_inst(viewCls, @selector(convertPoint:fromView:), (IMP)imp_view_conv_pt_from);
            g_orig_view_conv_rc_to      = cds_hook_inst(viewCls, @selector(convertRect:toView:), (IMP)imp_view_conv_rc_to);
            g_orig_view_conv_rc_from    = cds_hook_inst(viewCls, @selector(convertRect:fromView:), (IMP)imp_view_conv_rc_from);
            g_orig_view_conv_pt_to_cs   = cds_hook_inst(viewCls, @selector(convertPoint:toCoordinateSpace:), (IMP)imp_view_conv_pt_to_cs);
            g_orig_view_conv_pt_from_cs = cds_hook_inst(viewCls, @selector(convertPoint:fromCoordinateSpace:), (IMP)imp_view_conv_pt_from_cs);
            g_orig_view_conv_rc_to_cs   = cds_hook_inst(viewCls, @selector(convertRect:toCoordinateSpace:), (IMP)imp_view_conv_rc_to_cs);
            g_orig_view_conv_rc_from_cs = cds_hook_inst(viewCls, @selector(convertRect:fromCoordinateSpace:), (IMP)imp_view_conv_rc_from_cs);
            if (@available(iOS 11.0, *)) {
                g_orig_view_safe_area = cds_hook_inst(viewCls, @selector(safeAreaInsets), (IMP)imp_view_safe_area);
            }
        }
        if (winCls) {
            Method m;
            m = class_getInstanceMethod(winCls, @selector(convertPoint:toView:));
            if (m && method_getImplementation(m) != (IMP)imp_view_conv_pt_to) {
                g_orig_win_conv_pt_to = cds_hook_inst(winCls, @selector(convertPoint:toView:), (IMP)imp_win_conv_pt_to);
            }
            m = class_getInstanceMethod(winCls, @selector(convertPoint:fromView:));
            if (m && method_getImplementation(m) != (IMP)imp_view_conv_pt_from) {
                g_orig_win_conv_pt_from = cds_hook_inst(winCls, @selector(convertPoint:fromView:), (IMP)imp_win_conv_pt_from);
            }
            m = class_getInstanceMethod(winCls, @selector(convertRect:toView:));
            if (m && method_getImplementation(m) != (IMP)imp_view_conv_rc_to) {
                g_orig_win_conv_rc_to = cds_hook_inst(winCls, @selector(convertRect:toView:), (IMP)imp_win_conv_rc_to);
            }
            m = class_getInstanceMethod(winCls, @selector(convertRect:fromView:));
            if (m && method_getImplementation(m) != (IMP)imp_view_conv_rc_from) {
                g_orig_win_conv_rc_from = cds_hook_inst(winCls, @selector(convertRect:fromView:), (IMP)imp_win_conv_rc_from);
            }
        }

        {
            NSNotification *probeNote = [NSNotification notificationWithName:@"_k" object:nil userInfo:@{}];
            Class noteCls = probeNote ? object_getClass(probeNote) : NSClassFromString(@"NSConcreteNotification");
            if (noteCls) {
                Method mName = class_getInstanceMethod(noteCls, @selector(name));
                if (mName) {
                    g_orig_note_name = method_getImplementation(mName);
                }
                g_orig_note_userinfo = cds_hook_inst(noteCls, @selector(userInfo), (IMP)imp_note_userinfo);
            }
        }

        Class layerCls = NSClassFromString(@"CALayer");
        if (layerCls) {
            Method mDel = class_getInstanceMethod(layerCls, @selector(delegate));
            if (mDel) {
                g_orig_layer_delegate = method_getImplementation(mDel);
            }
            g_orig_layer_frame    = cds_hook_inst(layerCls, @selector(frame), (IMP)imp_layer_frame);
            g_orig_layer_position = cds_hook_inst(layerCls, @selector(position), (IMP)imp_layer_position);
            g_orig_layer_affine   = cds_hook_inst(layerCls, @selector(affineTransform), (IMP)imp_layer_affine);
            g_orig_layer_xform3d  = cds_hook_inst(layerCls, @selector(transform), (IMP)imp_layer_xform3d);
            g_orig_layer_cscale   = cds_hook_inst(layerCls, @selector(contentsScale), (IMP)imp_layer_cscale);
        }

        Class touchCls = [UITouch class];
        if (touchCls) {
            g_orig_touch_loc           = cds_hook_inst(touchCls, @selector(locationInView:), (IMP)imp_touch_loc);
            g_orig_touch_prev_loc      = cds_hook_inst(touchCls, @selector(previousLocationInView:), (IMP)imp_touch_prev_loc);
            g_orig_touch_prec_loc      = cds_hook_inst(touchCls, @selector(preciseLocationInView:), (IMP)imp_touch_prec_loc);
            g_orig_touch_prec_prev_loc = cds_hook_inst(touchCls, @selector(precisePreviousLocationInView:), (IMP)imp_touch_prec_prev_loc);
        }

        Class tcCls = [UITraitCollection class];
        if (tcCls) {
            g_orig_tc_dispscale = cds_hook_inst(tcCls, @selector(displayScale), (IMP)imp_tc_dispscale);
        }

        Class modeCls = [UIScreenMode class];
        if (modeCls) {
            g_orig_scrmode_size = cds_hook_inst(modeCls, @selector(size), (IMP)imp_scrmode_size);
        }

        void *mtl_h = dlopen("/System/Library/Frameworks/Metal.framework/Metal", RTLD_LAZY);
        if (mtl_h) {
            g_orig_mtl_default = (mtl_create_def_fn)dlsym(mtl_h, "MTLCreateSystemDefaultDevice");
            g_orig_mtl_all     = (mtl_copy_all_fn)dlsym(mtl_h, "MTLCopyAllDevices");
            struct cds_rebinding mtl_rebinds[] = {
                { "MTLCreateSystemDefaultDevice", (void *)cds_wrap_mtl_default, (void **)&g_orig_mtl_default },
                { "MTLCopyAllDevices",            (void *)cds_wrap_mtl_all,     (void **)&g_orig_mtl_all },
            };
            cds_rebind_symbols(mtl_rebinds, sizeof(mtl_rebinds) / sizeof(mtl_rebinds[0]));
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

    /* LocalAuthentication LAContext biometryType (Face ID vs Touch ID alignment) */
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeModel) {
        dlopen("/System/Library/Frameworks/LocalAuthentication.framework/LocalAuthentication", RTLD_LAZY);
        Class laCls = NSClassFromString(@"LAContext");
        if (laCls) {
            g_orig_la_biometry = cds_hook_inst(laCls, @selector(biometryType), (IMP)imp_la_biometry);
            g_orig_la_caneval  = cds_hook_inst(laCls, @selector(canEvaluatePolicy:error:), (IMP)imp_la_caneval);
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

    /* NSDictionary & NSData (SystemVersion.plist) */
    if (g_cds_cfg.optFakeVersion) {
        Class dictCls = [NSDictionary class];
        g_orig_dict_file = cds_hook_cls(dictCls, @selector(dictionaryWithContentsOfFile:), (IMP)imp_dict_file);
        g_orig_dict_url  = cds_hook_cls(dictCls, @selector(dictionaryWithContentsOfURL:), (IMP)imp_dict_url);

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

    /* NSFileManager & NSURL volume capacity */
    Class fmCls = [NSFileManager class];
    g_orig_fm_exists        = cds_hook_inst(fmCls, @selector(fileExistsAtPath:), (IMP)imp_fm_exists);
    g_orig_fm_exists_dir    = cds_hook_inst(fmCls, @selector(fileExistsAtPath:isDirectory:), (IMP)imp_fm_exists_dir);
    g_orig_fm_contents_path = cds_hook_inst(fmCls, @selector(contentsOfDirectoryAtPath:error:), (IMP)imp_fm_contents_path);
    g_orig_fm_contents_url  = cds_hook_inst(fmCls, @selector(contentsOfDirectoryAtURL:includingPropertiesForKeys:options:error:), (IMP)imp_fm_contents_url);
    g_orig_fm_subpaths      = cds_hook_inst(fmCls, @selector(subpathsAtPath:), (IMP)imp_fm_subpaths);
    g_orig_fm_subpaths_err  = cds_hook_inst(fmCls, @selector(subpathsOfDirectoryAtPath:error:), (IMP)imp_fm_subpaths_err);
    g_orig_fm_attrs         = cds_hook_inst(fmCls, @selector(attributesOfItemAtPath:error:), (IMP)imp_fm_attrs);
    g_orig_fm_fs_attrs      = cds_hook_inst(fmCls, @selector(attributesOfFileSystemForPath:error:), (IMP)imp_fm_fs_attrs);

    Class urlCls = [NSURL class];
    g_orig_url_get_resval   = cds_hook_inst(urlCls, @selector(getResourceValue:forKey:error:), (IMP)imp_url_get_resval);
    g_orig_url_resvals      = cds_hook_inst(urlCls, @selector(resourceValuesForKeys:error:), (IMP)imp_url_resvals);
}
