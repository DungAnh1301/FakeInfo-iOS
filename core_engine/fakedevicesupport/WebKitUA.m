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

static BOOL cds_wk_screen_active(void) {
    return (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
            g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0 && g_cds_cfg.fakeScreenScale > 0);
}

static const char g_wk_ucc_cached_us_key = 0;
static const char g_wk_internal_us_key = 0;

static NSString *cds_wk_screen_js(void) {
    if (!cds_wk_screen_active()) return nil;
    static NSString *s_js = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        int w = (int)(g_cds_cfg.fakeScreenWidth + 0.5);
        int h = (int)(g_cds_cfg.fakeScreenHeight + 0.5);
        double sc = g_cds_cfg.fakeScreenScale;
        int cores = (g_cds_cfg.optFakeModel && g_cds_cfg.fakeCPUCores > 0) ? (int)g_cds_cfg.fakeCPUCores : 6;
        if (w > 0 && h > 0 && sc > 0.0) {
            s_js = [NSString stringWithFormat:
                @"(function(){try{"
                @"var w=%d,h=%d,s=%.4g,c=%d,d=Object.defineProperty,gOPD=Object.getOwnPropertyDescriptor;"
                @"var wm=new WeakMap(),fts=Function.prototype.toString,ftsStr=fts.call(fts);"
                @"var odTS=gOPD(Function.prototype,'toString');"
                @"var nts=function toString(){return wm.has(this)?wm.get(this):fts.call(this);};"
                @"wm.set(nts,ftsStr);"
                @"d(Function.prototype,'toString',{value:nts,writable:odTS?odTS.writable:true,enumerable:odTS?odTS.enumerable:false,configurable:odTS?odTS.configurable:true});"
                @"function defG(obj,prop,getter){if(!obj)return;var od=gOPD(obj,prop);"
                @"var rawS=(od&&od.get)?fts.call(od.get):'';"
                @"var ns=(rawS.indexOf('[native code]')!==-1)?rawS:('function get '+prop+'() {\\n    [native code]\\n}');"
                @"var gName=(od&&od.get&&od.get.name)?od.get.name:('get '+prop);"
                @"try{d(getter,'name',{value:gName,configurable:true});d(getter,'length',{value:0,configurable:true});}catch(_){}"
                @"wm.set(getter,ns);"
                @"d(obj,prop,{get:getter,set:(od&&od.set)?od.set:undefined,enumerable:od?od.enumerable:true,configurable:od?od.configurable:true});}"
                @"function defM(obj,prop,fn,arity){if(!obj)return;var od=gOPD(obj,prop);"
                @"var rawS=(od&&typeof od.value==='function')?fts.call(od.value):'';"
                @"var ns=(rawS.indexOf('[native code]')!==-1)?rawS:('function '+prop+'() {\\n    [native code]\\n}');"
                @"try{d(fn,'name',{value:prop,configurable:true});if(typeof arity==='number')d(fn,'length',{value:arity,configurable:true});}catch(_){}"
                @"wm.set(fn,ns);"
                @"d(obj,prop,{value:fn,writable:od?od.writable:true,enumerable:od?od.enumerable:false,configurable:od?od.configurable:true});}"
                @"var sp=(window.Screen&&Screen.prototype)||window.screen;"
                @"defG(sp,'width',function(){return w;});defG(sp,'height',function(){return h;});"
                @"defG(sp,'availWidth',function(){return w;});defG(sp,'availHeight',function(){return h;});"
                @"defG(sp,'colorDepth',function(){return 24;});defG(sp,'pixelDepth',function(){return 24;});"
                @"var sop=(window.ScreenOrientation&&ScreenOrientation.prototype)||(window.screen&&window.screen.orientation);"
                @"if(sop){defG(sop,'type',function(){return 'portrait-primary';});defG(sop,'angle',function(){return 0;});}"
                @"var dIW=gOPD(window,'innerWidth'),dIH=gOPD(window,'innerHeight');"
                @"var rawIW=(dIW&&dIW.get)?dIW.get:null,rawIH=(dIH&&dIH.get)?dIH.get:null;"
                @"function oIW(){return rawIW?rawIW.call(window):w;}"
                @"function oIH(){return rawIH?rawIH.call(window):h;}"
                @"function isFS(){if(window.top&&window!==window.top)return false;var ow=oIW(),oh=oIH();return(ow>=370&&oh>=600);}"
                @"defG(window,'devicePixelRatio',function(){return s;});"
                @"defG(window,'outerWidth',function(){return w;});defG(window,'outerHeight',function(){return h;});"
                @"if(rawIW&&rawIH){"
                @"defG(window,'innerWidth',function(){return isFS()?w:oIW();});"
                @"defG(window,'innerHeight',function(){return isFS()?h:oIH();});}"
                @"if(window.VisualViewport&&VisualViewport.prototype){"
                @"var vvp=VisualViewport.prototype,dVW=gOPD(vvp,'width'),dVH=gOPD(vvp,'height');"
                @"var rawVW=(dVW&&dVW.get)?dVW.get:null,rawVH=(dVH&&dVH.get)?dVH.get:null;"
                @"if(rawVW&&rawVH){"
                @"defG(vvp,'width',function(){return isFS()?w:rawVW.call(this);});"
                @"defG(vvp,'height',function(){return isFS()?h:rawVH.call(this);});}"
                @"defG(vvp,'scale',function(){return 1;});}"
                @"var np=(window.Navigator&&Navigator.prototype)||window.navigator;"
                @"if(np){defG(np,'hardwareConcurrency',function(){return c;});"
                @"defG(np,'maxTouchPoints',function(){return 5;});"
                @"defG(np,'platform',function(){return 'iPhone';});}"
                @"function patchGL(ctx){if(!ctx||!ctx.prototype)return;var gpD=gOPD(ctx.prototype,'getParameter');"
                @"var rawGP=(gpD&&typeof gpD.value==='function')?gpD.value:ctx.prototype.getParameter;"
                @"if(typeof rawGP!=='function')return;"
                @"defM(ctx.prototype,'getParameter',function getParameter(p){"
                @"var v=rawGP.call(this,p);"
                @"if(p===37446&&typeof v==='string')return 'Apple GPU';"
                @"if(p===37445&&typeof v==='string')return 'Apple Inc.';"
                @"return v;},1);}"
                @"patchGL(window.WebGLRenderingContext);patchGL(window.WebGL2RenderingContext);"
                @"if(window.matchMedia){"
                @"var rawMM=window.matchMedia,om=rawMM.bind(window),mqlMap=new WeakMap();"
                @"var mqlP=(window.MediaQueryList&&MediaQueryList.prototype)||null;"
                @"if(mqlP){var dMat=gOPD(mqlP,'matches'),rawMat=(dMat&&dMat.get)?dMat.get:null;"
                @"if(rawMat){defG(mqlP,'matches',function(){return mqlMap.has(this)?mqlMap.get(this):rawMat.call(this);});}}"
                @"var reTest=/device-(?:width|height)|device-pixel-ratio|resolution/i;"
                @"var reTok=/\\(\\s*(?:-webkit-)?(min-|max-)?(device-width|device-height|device-pixel-ratio|resolution)\\s*:\\s*([0-9]*\\.?[0-9]+)\\s*(px|dppx|dpi|x)?\\s*\\)/gi;"
                @"function evalFeat(pfx,feat,numS,unitS){"
                @"var qv=parseFloat(numS);if(isNaN(qv))return null;"
                @"var f=feat.toLowerCase(),u=(unitS||'').toLowerCase(),tv;"
                @"if(f==='device-width')tv=w;else if(f==='device-height')tv=h;"
                @"else if(f==='device-pixel-ratio')tv=s;"
                @"else if(f==='resolution')tv=(u==='dpi')?(s*96):s;else return null;"
                @"var p=(pfx||'').toLowerCase();"
                @"if(p==='min-')return(tv+1e-6>=qv);if(p==='max-')return(tv-1e-6<=qv);"
                @"return(Math.abs(tv-qv)<0.02);}"
                @"defM(window,'matchMedia',function matchMedia(q){"
                @"var r=om(q);"
                @"if(typeof q==='string'&&reTest.test(q)){"
                @"var changed=false,rq=q.replace(reTok,function(full,pfx,feat,numS,unitS){"
                @"var ok=evalFeat(pfx,feat,numS,unitS);if(ok===null)return full;"
                @"changed=true;return ok?'(min-device-width:1px)':'(max-device-width:1px)';});"
                @"if(changed){var m=om(rq).matches;"
                @"if(mqlP)mqlMap.set(r,m);else defG(r,'matches',function(){return m;});}}"
                @"return r;},1);}"
                @"}catch(e){}})();",
                w, h, sc, cores];
        }
    });
    return s_js;
}

/* WKUserContentController persistence & stealth hooks */
typedef NSArray<WKUserScript *> *(*ucc_scripts_fn)(id, SEL);
typedef void (*ucc_remove_fn)(id, SEL);

static IMP g_orig_ucc_user_scripts = NULL;
static IMP g_orig_ucc_remove_all   = NULL;

static BOOL cds_is_internal_user_script(WKUserScript *us) {
    if (!us) return NO;
    return (objc_getAssociatedObject(us, &g_wk_internal_us_key) != nil);
}

static WKUserScript *cds_make_screen_user_script(void) {
    NSString *js = cds_wk_screen_js();
    if (js.length == 0) return nil;
    WKUserScript *us = nil;
    if (@available(iOS 14.0, *)) {
        us = [[WKUserScript alloc] initWithSource:js
                                    injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                 forMainFrameOnly:NO
                                   inContentWorld:WKContentWorld.pageWorld];
    } else {
        us = [[WKUserScript alloc] initWithSource:js
                                    injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                 forMainFrameOnly:NO];
    }
    if (us) {
        objc_setAssociatedObject(us, &g_wk_internal_us_key, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return us;
}

static NSArray<WKUserScript *> *cds_raw_ucc_scripts(WKUserContentController *ucc) {
    if (!ucc) return nil;
    if (g_orig_ucc_user_scripts) {
        return ((ucc_scripts_fn)g_orig_ucc_user_scripts)(ucc, @selector(userScripts));
    }
    return ucc.userScripts;
}

static void cds_ensure_ucc_screen_script(WKUserContentController *ucc) {
    if (!ucc || !cds_wk_screen_active()) return;
    NSArray<WKUserScript *> *raw = cds_raw_ucc_scripts(ucc);
    for (WKUserScript *u in raw) {
        if (cds_is_internal_user_script(u)) {
            return;
        }
    }
    WKUserScript *us = objc_getAssociatedObject(ucc, &g_wk_ucc_cached_us_key);
    if (![us isKindOfClass:[WKUserScript class]]) {
        us = cds_make_screen_user_script();
        if (us) {
            objc_setAssociatedObject(ucc, &g_wk_ucc_cached_us_key, us, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    if (us) {
        [ucc addUserScript:us];
    }
}

static void cds_attach_screen_script(WKWebViewConfiguration *cfg) {
    if (!cfg || !cds_wk_screen_active()) return;
    WKUserContentController *ucc = cfg.userContentController;
    if (!ucc) {
        ucc = [[WKUserContentController alloc] init];
        cfg.userContentController = ucc;
    }
    cds_ensure_ucc_screen_script(ucc);
}

static NSArray<WKUserScript *> *imp_ucc_user_scripts(id self, SEL _cmd) {
    NSArray<WKUserScript *> *raw = g_orig_ucc_user_scripts
        ? ((ucc_scripts_fn)g_orig_ucc_user_scripts)(self, _cmd)
        : nil;
    if (!raw || raw.count == 0 || !cds_wk_screen_active()) {
        return raw;
    }
    NSMutableArray<WKUserScript *> *filtered = nil;
    for (NSUInteger i = 0; i < raw.count; i++) {
        WKUserScript *u = raw[i];
        if (cds_is_internal_user_script(u)) {
            if (!filtered) {
                filtered = [NSMutableArray arrayWithCapacity:raw.count];
                for (NSUInteger j = 0; j < i; j++) {
                    [filtered addObject:raw[j]];
                }
            }
        } else if (filtered) {
            [filtered addObject:u];
        }
    }
    return filtered ? [filtered copy] : raw;
}

static void imp_ucc_remove_all(id self, SEL _cmd) {
    if (g_orig_ucc_remove_all) {
        ((ucc_remove_fn)g_orig_ucc_remove_all)(self, _cmd);
    }
    if (cds_wk_screen_active() && [self isKindOfClass:[WKUserContentController class]]) {
        cds_ensure_ucc_screen_script((WKUserContentController *)self);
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
        Class uccCls = [WKUserContentController class];
        if (uccCls) {
            g_orig_ucc_user_scripts = cds_wk_hook_inst(uccCls, @selector(userScripts), (IMP)imp_ucc_user_scripts);
            g_orig_ucc_remove_all   = cds_wk_hook_inst(uccCls, @selector(removeAllUserScripts), (IMP)imp_ucc_remove_all);
        }
    }

    Class wkCls = [WKWebView class];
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
