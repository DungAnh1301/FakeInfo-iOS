#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#import "Config.h"
#import "CDSXorStrings.h"
#import "Hooks_C.h"
#import "WebKitUA.h"

static IMP cds_wk_hook_inst(Class cls, SEL sel, IMP newImp) {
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

static BOOL cds_wk_active(void) {
    return (g_cds_cfg.enabled && g_cds_cfg.optFakeVersion && g_cds_cfg.fakeVerUnderscored[0] != '\0');
}

static BOOL cds_wk_screen_active(void) {
    return (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
            g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0 && g_cds_cfg.fakeScreenScale > 0);
}

static const char g_wk_ucc_scr_tag = 0;
static const char g_wk_internal_us_key = 0;

typedef NSArray<WKUserScript *> *(*ucc_scripts_fn)(id, SEL);
typedef void (*ucc_remove_fn)(id, SEL);
static IMP g_orig_ucc_user_scripts = NULL;
static IMP g_orig_ucc_remove_all   = NULL;

static NSString *cds_wk_screen_js(void) {
    if (!cds_wk_screen_active()) return nil;
    static NSString *s_js = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        int w = (int)(g_cds_cfg.fakeScreenWidth + 0.5);
        int h = (int)(g_cds_cfg.fakeScreenHeight + 0.5);
        int sc = (int)(g_cds_cfg.fakeScreenScale + 0.5);
        if (w > 0 && h > 0 && sc > 0) {
            s_js = [NSString stringWithFormat:
                @"(function(){try{"
                @"var w=%d,h=%d,s=%d,d=Object.defineProperty,gOPD=Object.getOwnPropertyDescriptor;"
                @"var wm=new WeakMap(),fts=Function.prototype.toString;"
                @"var nts=function toString(){return wm.has(this)?wm.get(this):fts.call(this);};"
                @"wm.set(nts,fts.call(fts));"
                @"d(Function.prototype,'toString',{value:nts,writable:true,configurable:true});"
                @"function defG(obj,prop,val){if(!obj)return;var od=gOPD(obj,prop);"
                @"var ns=(od&&od.get)?fts.call(od.get):('function '+prop+'() {\\n    [native code]\\n}');"
                @"var fn=function(){return val;};wm.set(fn,ns);"
                @"d(obj,prop,{get:fn,enumerable:od?od.enumerable:true,configurable:true});}"
                @"var sp=(window.Screen&&Screen.prototype)||window.screen;"
                @"defG(sp,'width',w);defG(sp,'height',h);defG(sp,'availWidth',w);defG(sp,'availHeight',h);"
                @"defG(window,'devicePixelRatio',s);defG(window,'outerWidth',w);defG(window,'outerHeight',h);"
                @"if(window.matchMedia){var rawMM=window.matchMedia,om=rawMM.bind(window),mmStr=fts.call(rawMM);"
                @"function cmpMM(op,actual,target){if(op==='min-')return actual>=target;if(op==='max-')return actual<=target;return actual===target;}"
                @"var nmm=function matchMedia(q){var r=om(q);"
                @"if(typeof q==='string'&&/device-(width|height)|device-pixel-ratio|resolution/i.test(q)){"
                @"var m=r.matches,mt;"
                @"if((mt=/(min-|max-)?device-width\\s*:\\s*(\\d+(?:\\.\\d+)?)px/i.exec(q)))m=cmpMM(mt[1]||'',w,parseFloat(mt[2]));"
                @"else if((mt=/(min-|max-)?device-height\\s*:\\s*(\\d+(?:\\.\\d+)?)px/i.exec(q)))m=cmpMM(mt[1]||'',h,parseFloat(mt[2]));"
                @"else if((mt=/(?:-webkit-)?(min-|max-)?device-pixel-ratio\\s*:\\s*(\\d+(?:\\.\\d+)?)/i.exec(q)))m=cmpMM(mt[1]||'',s,parseFloat(mt[2]));"
                @"else if((mt=/(min-|max-)?resolution\\s*:\\s*(\\d+(?:\\.\\d+)?)dppx/i.exec(q)))m=cmpMM(mt[1]||'',s,parseFloat(mt[2]));"
                @"if(m!==r.matches){var p=Object.create(r);defG(p,'matches',m);defG(p,'media',r.media);return p;}}"
                @"return r;};wm.set(nmm,mmStr);"
                @"d(window,'matchMedia',{value:nmm,writable:true,configurable:true});}"
                @"}catch(e){}})();",
                w, h, sc];
        }
    });
    return s_js;
}

static void cds_attach_screen_script(WKWebViewConfiguration *cfg) {
    if (!cfg || !cds_wk_screen_active()) return;
    WKUserContentController *ucc = cfg.userContentController;
    if (!ucc) {
        ucc = [[WKUserContentController alloc] init];
        cfg.userContentController = ucc;
    }
    NSArray<WKUserScript *> *raw = g_orig_ucc_user_scripts
        ? ((ucc_scripts_fn)g_orig_ucc_user_scripts)(ucc, @selector(userScripts))
        : ucc.userScripts;
    for (WKUserScript *u in raw) {
        if (objc_getAssociatedObject(u, &g_wk_internal_us_key) != nil) return;
    }
    NSString *js = cds_wk_screen_js();
    if (js.length > 0) {
        WKUserScript *us = [[WKUserScript alloc] initWithSource:js
                                                  injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                               forMainFrameOnly:NO];
        objc_setAssociatedObject(us, &g_wk_internal_us_key, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [ucc addUserScript:us];
        objc_setAssociatedObject(ucc, &g_wk_ucc_scr_tag, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static NSArray<WKUserScript *> *imp_ucc_user_scripts(id self, SEL _cmd) {
    NSArray<WKUserScript *> *raw = g_orig_ucc_user_scripts
        ? ((ucc_scripts_fn)g_orig_ucc_user_scripts)(self, _cmd)
        : nil;
    if (!raw || raw.count == 0 || !cds_wk_screen_active()) return raw;
    NSMutableArray<WKUserScript *> *out = nil;
    for (NSUInteger i = 0; i < raw.count; i++) {
        WKUserScript *u = raw[i];
        if (objc_getAssociatedObject(u, &g_wk_internal_us_key) != nil) {
            if (!out) {
                out = [NSMutableArray arrayWithCapacity:raw.count];
                for (NSUInteger j = 0; j < i; j++) [out addObject:raw[j]];
            }
        } else if (out) {
            [out addObject:u];
        }
    }
    return out ? [out copy] : raw;
}

static void imp_ucc_remove_all(id self, SEL _cmd) {
    if (g_orig_ucc_remove_all) ((ucc_remove_fn)g_orig_ucc_remove_all)(self, _cmd);
    if (cds_wk_screen_active() && [self isKindOfClass:[WKUserContentController class]]) {
        WKWebViewConfiguration *tmp = [[WKWebViewConfiguration alloc] init];
        tmp.userContentController = (WKUserContentController *)self;
        cds_attach_screen_script(tmp);
    }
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
    static NSRegularExpression *verRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = [NSRegularExpression regularExpressionWithPattern:@"CPU iPhone OS [0-9_]+" options:0 error:nil];
        verRegex = [NSRegularExpression regularExpressionWithPattern:@"Version/[0-9.]+" options:0 error:nil];
    });
    if (!regex) return input;
    NSString *rep = [NSString stringWithFormat:@"CPU iPhone OS %s", g_cds_cfg.fakeVerUnderscored];
    NSString *out = [regex stringByReplacingMatchesInString:input
                                                    options:0
                                                      range:NSMakeRange(0, input.length)
                                               withTemplate:rep];
    /* Preserve AppleWebKit/605.1.15 in Safari/WKWebView UA while keeping Version/X.Y aligned with fakeVersion */
    if (verRegex && g_cds_cfg.fakeVersion[0] && [out rangeOfString:@"Version/"].location != NSNotFound) {
        NSString *vrep = [NSString stringWithFormat:@"Version/%s", g_cds_cfg.fakeVersion];
        out = [verRegex stringByReplacingMatchesInString:out
                                                 options:0
                                                   range:NSMakeRange(0, out.length)
                                            withTemplate:vrep];
    }
    return out;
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
typedef WKNavigation *(*wk_load_req_fn)(id, SEL, NSURLRequest *);
typedef WKNavigation *(*wk_load_html_fn)(id, SEL, NSString *, NSURL *);
typedef WKNavigation *(*wk_load_file_fn)(id, SEL, NSURL *, NSURL *);
typedef NSString *(*wk_get_str_fn)(id, SEL);
typedef void (*wk_set_str_fn)(id, SEL, NSString *);
typedef void (*wk_eval1_fn)(id, SEL, NSString *, void (^)(id, NSError *));
typedef void (*wk_eval2_fn)(id, SEL, NSString *, WKFrameInfo *, WKContentWorld *, void (^)(id, NSError *));
typedef void (*wk_async_fn)(id, SEL, NSString *, NSDictionary<NSString *, id> *, WKFrameInfo *, WKContentWorld *, void (^)(id, NSError *));

static IMP g_orig_wk_init_frame = NULL;
static IMP g_orig_wk_init_coder = NULL;
static IMP g_orig_wk_load_req   = NULL;
static IMP g_orig_wk_load_html  = NULL;
static IMP g_orig_wk_load_file  = NULL;
static IMP g_orig_wk_get_ua     = NULL;
static IMP g_orig_wk_set_ua     = NULL;
static IMP g_orig_wk_priv_ua    = NULL;
static IMP g_orig_wk_eval1      = NULL;
static IMP g_orig_wk_eval2      = NULL;
static IMP g_orig_wk_async      = NULL;

static id imp_wk_init_frame(__attribute__((ns_consumed)) id self, SEL _cmd, CGRect frame, WKWebViewConfiguration *configuration) __attribute__((ns_returns_retained)) {
    if (cds_wk_screen_active()) {
        if (!configuration) {
            configuration = [[WKWebViewConfiguration alloc] init];
        }
        cds_attach_screen_script(configuration);
    }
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
    if (wv && cds_wk_screen_active()) {
        cds_attach_screen_script(wv.configuration);
    }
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

static WKNavigation *imp_wk_load_req(id self, SEL _cmd, NSURLRequest *request) {
    if (cds_wk_screen_active() && [self isKindOfClass:[WKWebView class]]) {
        cds_attach_screen_script(((WKWebView *)self).configuration);
    }
    return g_orig_wk_load_req ? ((wk_load_req_fn)g_orig_wk_load_req)(self, _cmd, request) : nil;
}

static WKNavigation *imp_wk_load_html(id self, SEL _cmd, NSString *string, NSURL *baseURL) {
    if (cds_wk_screen_active() && [self isKindOfClass:[WKWebView class]]) {
        cds_attach_screen_script(((WKWebView *)self).configuration);
    }
    return g_orig_wk_load_html ? ((wk_load_html_fn)g_orig_wk_load_html)(self, _cmd, string, baseURL) : nil;
}

static WKNavigation *imp_wk_load_file(id self, SEL _cmd, NSURL *URL, NSURL *readAccessURL) {
    if (cds_wk_screen_active() && [self isKindOfClass:[WKWebView class]]) {
        cds_attach_screen_script(((WKWebView *)self).configuration);
    }
    return g_orig_wk_load_file ? ((wk_load_file_fn)g_orig_wk_load_file)(self, _cmd, URL, readAccessURL) : nil;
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
    if (!cds_wk_active() && !cds_wk_screen_active()) return;

    g_ns_awe_ua_key = CDS_NS(K_WK_AWEUA);
    g_ns_def_ua_key = CDS_NS(K_WK_DEFUA);

    if (cds_wk_screen_active()) {
        Class uccCls = objc_getClass("WKUserContentController");
        if (uccCls) {
            g_orig_ucc_user_scripts = cds_wk_hook_inst(uccCls, @selector(userScripts), (IMP)imp_ucc_user_scripts);
            g_orig_ucc_remove_all   = cds_wk_hook_inst(uccCls, @selector(removeAllUserScripts), (IMP)imp_ucc_remove_all);
        }
    }

    Class wkCls = objc_getClass("WKWebView");
    /* Install getter/setter IMPs first so init hooks can invoke g_orig_wk_get_ua / g_orig_wk_set_ua */
    g_orig_wk_get_ua     = cds_wk_hook_inst(wkCls, @selector(customUserAgent), (IMP)imp_wk_get_ua);
    g_orig_wk_set_ua     = cds_wk_hook_inst(wkCls, @selector(setCustomUserAgent:), (IMP)imp_wk_set_ua);
    g_orig_wk_priv_ua    = cds_wk_hook_inst(wkCls, NSSelectorFromString(@"_userAgent"), (IMP)imp_wk_priv_ua);
    g_orig_wk_init_frame = cds_wk_hook_inst(wkCls, @selector(initWithFrame:configuration:), (IMP)imp_wk_init_frame);
    g_orig_wk_init_coder = cds_wk_hook_inst(wkCls, @selector(initWithCoder:), (IMP)imp_wk_init_coder);
    if (cds_wk_screen_active()) {
        g_orig_wk_load_req  = cds_wk_hook_inst(wkCls, @selector(loadRequest:), (IMP)imp_wk_load_req);
        g_orig_wk_load_html = cds_wk_hook_inst(wkCls, @selector(loadHTMLString:baseURL:), (IMP)imp_wk_load_html);
        g_orig_wk_load_file = cds_wk_hook_inst(wkCls, @selector(loadFileURL:allowingReadAccessToURL:), (IMP)imp_wk_load_file);
    }
    g_orig_wk_eval1      = cds_wk_hook_inst(wkCls, @selector(evaluateJavaScript:completionHandler:), (IMP)imp_wk_eval1);
    if (@available(iOS 14.0, *)) {
        g_orig_wk_eval2 = cds_wk_hook_inst(wkCls,
                                           @selector(evaluateJavaScript:inFrame:inContentWorld:completionHandler:),
                                           (IMP)imp_wk_eval2);
        g_orig_wk_async = cds_wk_hook_inst(wkCls,
                                           @selector(callAsyncJavaScript:arguments:inFrame:inContentWorld:completionHandler:),
                                           (IMP)imp_wk_async);
    }

    Class udCls = objc_getClass("NSUserDefaults");
    g_orig_ud_set_obj = cds_wk_hook_inst(udCls, @selector(setObject:forKey:), (IMP)imp_ud_set_obj);
    g_orig_ud_set_val = cds_wk_hook_inst(udCls, @selector(setValue:forKey:), (IMP)imp_ud_set_val);
    g_orig_ud_obj_key = cds_wk_hook_inst(udCls, @selector(objectForKey:), (IMP)imp_ud_obj_key);
    g_orig_ud_str_key = cds_wk_hook_inst(udCls, @selector(stringForKey:), (IMP)imp_ud_str_key);

    if (g_ns_awe_ua_key.length > 0 && g_orig_ud_str_key && g_orig_ud_set_obj) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
            NSString *existing = ((ud_get_str_fn)g_orig_ud_str_key)(ud, @selector(stringForKey:), g_ns_awe_ua_key);
            if (existing.length > 0) {
                NSString *rw = cds_rewrite_ua(existing);
                if (![rw isEqualToString:existing]) {
                    ((ud_set_fn)g_orig_ud_set_obj)(ud, @selector(setObject:forKey:), rw, g_ns_awe_ua_key);
                    [ud synchronize];
                }
            }
        });
    }
}
