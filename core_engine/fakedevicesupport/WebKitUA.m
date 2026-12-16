#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#import "Config.h"
#import "CDSXorStrings.h"
#import "WebKitUA.h"

static IMP cds_wk_hook_inst(Class cls, SEL sel, IMP newImp) {
    if (!cls || !sel || !newImp) return NULL;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NULL;
    IMP orig = method_getImplementation(m);
    if (!class_addMethod(cls, sel, newImp, method_getTypeEncoding(m))) {
        orig = method_setImplementation(m, newImp);
    }
    return orig;
}

static BOOL cds_wk_active(void) {
    return (g_cds_cfg.enabled && g_cds_cfg.optFakeVersion && g_cds_cfg.fakeVerUnderscored[0] != '\0');
}

static NSString *cds_standard_wk_ua(void) {
    if (g_cds_cfg.fakeWebViewUA[0] == '\0') return nil;
    return [NSString stringWithUTF8String:g_cds_cfg.fakeWebViewUA];
}

static BOOL cds_looks_like_wk_ua(id val) {
    if (![val isKindOfClass:[NSString class]]) return NO;
    NSString *s = (NSString *)val;
    if (s.length < 30) return NO;
    return ([s rangeOfString:@"CPU iPhone OS "].location != NSNotFound &&
            [s rangeOfString:@"AppleWebKit/"].location != NSNotFound);
}

static NSString *cds_rewrite_ua(NSString *input) {
    if (!cds_wk_active()) return input;
    if (![input isKindOfClass:[NSString class]] || input.length < 20) return input;
    if ([input rangeOfString:@"CPU iPhone OS "].location == NSNotFound) return input;

    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = [NSRegularExpression regularExpressionWithPattern:@"CPU iPhone OS [0-9_]+" options:0 error:nil];
    });
    if (!regex) return input;
    NSString *rep = [NSString stringWithFormat:@"CPU iPhone OS %s", g_cds_cfg.fakeVerUnderscored];
    return [regex stringByReplacingMatchesInString:input
                                           options:0
                                             range:NSMakeRange(0, input.length)
                                      withTemplate:rep];
}

static NSString *g_ns_awe_ua_key = nil;
static NSString *g_ns_def_ua_key = nil;

static BOOL cds_is_ua_key(NSString *key) {
    if (![key isKindOfClass:[NSString class]] || key.length == 0) return NO;
    if (g_ns_awe_ua_key && [key isEqualToString:g_ns_awe_ua_key]) return YES;
    if (g_ns_def_ua_key && [key rangeOfString:g_ns_def_ua_key options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    return ([key rangeOfString:@"UserAgent" options:NSCaseInsensitiveSearch].location != NSNotFound);
}

/* WKWebView IMPs (zero custom Objective-C selectors) */
typedef id (*wk_init_frame_fn)(__attribute__((ns_consumed)) id, SEL, CGRect, WKWebViewConfiguration *) __attribute__((ns_returns_retained));
typedef id (*wk_init_coder_fn)(__attribute__((ns_consumed)) id, SEL, NSCoder *) __attribute__((ns_returns_retained));
typedef NSString *(*wk_get_str_fn)(id, SEL);
typedef void (*wk_set_str_fn)(id, SEL, NSString *);
typedef void (*wk_eval1_fn)(id, SEL, NSString *, void (^)(id, NSError *));
typedef void (*wk_eval2_fn)(id, SEL, NSString *, WKFrameInfo *, WKContentWorld *, void (^)(id, NSError *));
typedef void (*wk_async_fn)(id, SEL, NSString *, NSDictionary<NSString *, id> *, WKFrameInfo *, WKContentWorld *, void (^)(id, NSError *));

static IMP g_orig_wk_init_frame = NULL;
static IMP g_orig_wk_init_coder = NULL;
static IMP g_orig_wk_get_ua     = NULL;
static IMP g_orig_wk_set_ua     = NULL;
static IMP g_orig_wk_priv_ua    = NULL;
static IMP g_orig_wk_eval1      = NULL;
static IMP g_orig_wk_eval2      = NULL;
static IMP g_orig_wk_async      = NULL;

static id imp_wk_init_frame(__attribute__((ns_consumed)) id self, SEL _cmd, CGRect frame, WKWebViewConfiguration *configuration) __attribute__((ns_returns_retained)) {
    WKWebView *wv = ((wk_init_frame_fn)g_orig_wk_init_frame)(self, _cmd, frame, configuration);
    if (wv && cds_wk_active() && g_orig_wk_get_ua && g_orig_wk_set_ua) {
        NSString *stdUA = cds_standard_wk_ua();
        NSString *cur = ((wk_get_str_fn)g_orig_wk_get_ua)(wv, @selector(customUserAgent));
        if (cur.length == 0 && stdUA.length > 0) {
            ((wk_set_str_fn)g_orig_wk_set_ua)(wv, @selector(setCustomUserAgent:), stdUA);
        } else if (cur.length > 0) {
            NSString *rw = cds_rewrite_ua(cur);
            if (![rw isEqualToString:cur]) {
                ((wk_set_str_fn)g_orig_wk_set_ua)(wv, @selector(setCustomUserAgent:), rw);
            }
        }
    }
    return wv;
}

static id imp_wk_init_coder(__attribute__((ns_consumed)) id self, SEL _cmd, NSCoder *coder) __attribute__((ns_returns_retained)) {
    WKWebView *wv = ((wk_init_coder_fn)g_orig_wk_init_coder)(self, _cmd, coder);
    if (wv && cds_wk_active() && g_orig_wk_get_ua && g_orig_wk_set_ua) {
        NSString *stdUA = cds_standard_wk_ua();
        NSString *cur = ((wk_get_str_fn)g_orig_wk_get_ua)(wv, @selector(customUserAgent));
        if (cur.length == 0 && stdUA.length > 0) {
            ((wk_set_str_fn)g_orig_wk_set_ua)(wv, @selector(setCustomUserAgent:), stdUA);
        } else if (cur.length > 0) {
            NSString *rw = cds_rewrite_ua(cur);
            if (![rw isEqualToString:cur]) {
                ((wk_set_str_fn)g_orig_wk_set_ua)(wv, @selector(setCustomUserAgent:), rw);
            }
        }
    }
    return wv;
}

static NSString *imp_wk_get_ua(id self, SEL _cmd) {
    NSString *val = g_orig_wk_get_ua ? ((wk_get_str_fn)g_orig_wk_get_ua)(self, _cmd) : nil;
    if (cds_wk_active() && [val isKindOfClass:[NSString class]]) {
        return cds_rewrite_ua(val);
    }
    return val;
}

static void imp_wk_set_ua(id self, SEL _cmd, NSString *customUserAgent) {
    if (cds_wk_active() && [customUserAgent isKindOfClass:[NSString class]]) {
        customUserAgent = cds_rewrite_ua(customUserAgent);
    }
    if (g_orig_wk_set_ua) {
        ((wk_set_str_fn)g_orig_wk_set_ua)(self, _cmd, customUserAgent);
    }
}

static NSString *imp_wk_priv_ua(id self, SEL _cmd) {
    NSString *val = g_orig_wk_priv_ua ? ((wk_get_str_fn)g_orig_wk_priv_ua)(self, _cmd) : nil;
    if (cds_wk_active() && [val isKindOfClass:[NSString class]]) {
        return cds_rewrite_ua(val);
    }
    return val;
}

static void imp_wk_eval1(id self, SEL _cmd, NSString *js, void (^completionHandler)(id, NSError *)) {
    if (!g_orig_wk_eval1) return;
    if (!completionHandler || !cds_wk_active()) {
        ((wk_eval1_fn)g_orig_wk_eval1)(self, _cmd, js, completionHandler);
        return;
    }
    ((wk_eval1_fn)g_orig_wk_eval1)(self, _cmd, js, ^(id res, NSError *err) {
        if ([res isKindOfClass:[NSString class]]) {
            res = cds_rewrite_ua((NSString *)res);
        }
        completionHandler(res, err);
    });
}

static void imp_wk_eval2(id self, SEL _cmd, NSString *js, WKFrameInfo *frame, WKContentWorld *world, void (^completionHandler)(id, NSError *)) {
    if (!g_orig_wk_eval2) return;
    if (!completionHandler || !cds_wk_active()) {
        ((wk_eval2_fn)g_orig_wk_eval2)(self, _cmd, js, frame, world, completionHandler);
        return;
    }
    ((wk_eval2_fn)g_orig_wk_eval2)(self, _cmd, js, frame, world, ^(id res, NSError *err) {
        if ([res isKindOfClass:[NSString class]]) {
            res = cds_rewrite_ua((NSString *)res);
        }
        completionHandler(res, err);
    });
}

static void imp_wk_async(id self, SEL _cmd, NSString *body, NSDictionary<NSString *, id> *args, WKFrameInfo *frame, WKContentWorld *world, void (^completionHandler)(id, NSError *)) {
    if (!g_orig_wk_async) return;
    if (!completionHandler || !cds_wk_active()) {
        ((wk_async_fn)g_orig_wk_async)(self, _cmd, body, args, frame, world, completionHandler);
        return;
    }
    ((wk_async_fn)g_orig_wk_async)(self, _cmd, body, args, frame, world, ^(id res, NSError *err) {
        if ([res isKindOfClass:[NSString class]]) {
            res = cds_rewrite_ua((NSString *)res);
        }
        completionHandler(res, err);
    });
}

/* NSUserDefaults IMPs */
typedef void (*ud_set_fn)(id, SEL, id, NSString *);
typedef id (*ud_get_obj_fn)(id, SEL, NSString *);
typedef NSString *(*ud_get_str_fn)(id, SEL, NSString *);

static IMP g_orig_ud_set_obj = NULL;
static IMP g_orig_ud_set_val = NULL;
static IMP g_orig_ud_obj_key = NULL;
static IMP g_orig_ud_str_key = NULL;

static void imp_ud_set_obj(id self, SEL _cmd, id value, NSString *defaultName) {
    if (cds_wk_active() && [value isKindOfClass:[NSString class]] &&
        (cds_is_ua_key(defaultName) || cds_looks_like_wk_ua(value))) {
        value = cds_rewrite_ua((NSString *)value);
    }
    if (g_orig_ud_set_obj) ((ud_set_fn)g_orig_ud_set_obj)(self, _cmd, value, defaultName);
}

static void imp_ud_set_val(id self, SEL _cmd, id value, NSString *key) {
    if (cds_wk_active() && [value isKindOfClass:[NSString class]] &&
        (cds_is_ua_key(key) || cds_looks_like_wk_ua(value))) {
        value = cds_rewrite_ua((NSString *)value);
    }
    if (g_orig_ud_set_val) ((ud_set_fn)g_orig_ud_set_val)(self, _cmd, value, key);
}

static id imp_ud_obj_key(id self, SEL _cmd, NSString *defaultName) {
    id val = g_orig_ud_obj_key ? ((ud_get_obj_fn)g_orig_ud_obj_key)(self, _cmd, defaultName) : nil;
    if (cds_wk_active() && [val isKindOfClass:[NSString class]] &&
        (cds_is_ua_key(defaultName) || cds_looks_like_wk_ua(val))) {
        return cds_rewrite_ua((NSString *)val);
    }
    return val;
}

static NSString *imp_ud_str_key(id self, SEL _cmd, NSString *defaultName) {
    NSString *val = g_orig_ud_str_key ? ((ud_get_str_fn)g_orig_ud_str_key)(self, _cmd, defaultName) : nil;
    if (cds_wk_active() && [val isKindOfClass:[NSString class]] &&
        (cds_is_ua_key(defaultName) || cds_looks_like_wk_ua(val))) {
        return cds_rewrite_ua(val);
    }
    return val;
}

void cds_install_webkit_ua_hooks(void) {
    if (!cds_wk_active()) return;

    g_ns_awe_ua_key = CDS_NS(K_WK_AWEUA);
    g_ns_def_ua_key = CDS_NS(K_WK_DEFUA);

    Class wkCls = [WKWebView class];
    /* Install getter/setter IMPs first so init hooks can invoke g_orig_wk_get_ua / g_orig_wk_set_ua */
    g_orig_wk_get_ua     = cds_wk_hook_inst(wkCls, @selector(customUserAgent), (IMP)imp_wk_get_ua);
    g_orig_wk_set_ua     = cds_wk_hook_inst(wkCls, @selector(setCustomUserAgent:), (IMP)imp_wk_set_ua);
    g_orig_wk_priv_ua    = cds_wk_hook_inst(wkCls, NSSelectorFromString(@"_userAgent"), (IMP)imp_wk_priv_ua);
    g_orig_wk_init_frame = cds_wk_hook_inst(wkCls, @selector(initWithFrame:configuration:), (IMP)imp_wk_init_frame);
    g_orig_wk_init_coder = cds_wk_hook_inst(wkCls, @selector(initWithCoder:), (IMP)imp_wk_init_coder);
    g_orig_wk_eval1      = cds_wk_hook_inst(wkCls, @selector(evaluateJavaScript:completionHandler:), (IMP)imp_wk_eval1);
    if (@available(iOS 14.0, *)) {
        g_orig_wk_eval2 = cds_wk_hook_inst(wkCls,
                                           @selector(evaluateJavaScript:inFrame:inContentWorld:completionHandler:),
                                           (IMP)imp_wk_eval2);
        g_orig_wk_async = cds_wk_hook_inst(wkCls,
                                           @selector(callAsyncJavaScript:arguments:inFrame:inContentWorld:completionHandler:),
                                           (IMP)imp_wk_async);
    }

    Class udCls = [NSUserDefaults class];
    g_orig_ud_set_obj = cds_wk_hook_inst(udCls, @selector(setObject:forKey:), (IMP)imp_ud_set_obj);
    g_orig_ud_set_val = cds_wk_hook_inst(udCls, @selector(setValue:forKey:), (IMP)imp_ud_set_val);
    g_orig_ud_obj_key = cds_wk_hook_inst(udCls, @selector(objectForKey:), (IMP)imp_ud_obj_key);
    g_orig_ud_str_key = cds_wk_hook_inst(udCls, @selector(stringForKey:), (IMP)imp_ud_str_key);

    if (g_ns_awe_ua_key.length > 0 && g_orig_ud_str_key && g_orig_ud_set_obj) {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSString *existing = ((ud_get_str_fn)g_orig_ud_str_key)(ud, @selector(stringForKey:), g_ns_awe_ua_key);
        if (existing.length > 0) {
            NSString *rw = cds_rewrite_ua(existing);
            if (![rw isEqualToString:existing]) {
                ((ud_set_fn)g_orig_ud_set_obj)(ud, @selector(setObject:forKey:), rw, g_ns_awe_ua_key);
                [ud synchronize];
            }
        }
    }
}
