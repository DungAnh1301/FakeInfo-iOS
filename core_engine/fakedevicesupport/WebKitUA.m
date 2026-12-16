#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#import "Config.h"
#import "WebKitUA.h"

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

static BOOL cds_is_ua_key(NSString *key) {
    if (![key isKindOfClass:[NSString class]] || key.length == 0) return NO;
    return ([key isEqualToString:@"AWEWebViewDefaultUA"] ||
            [key rangeOfString:@"WebViewDefaultUA" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [key rangeOfString:@"UserAgent" options:NSCaseInsensitiveSearch].location != NSNotFound);
}

@implementation WKWebView (CDSWebKitUA)

- (instancetype)cds_initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration {
    WKWebView *wv = [self cds_initWithFrame:frame configuration:configuration];
    if (wv && cds_wk_active()) {
        NSString *stdUA = cds_standard_wk_ua();
        NSString *cur = [wv cds_customUserAgent];
        if (cur.length == 0 && stdUA.length > 0) {
            [wv cds_setCustomUserAgent:stdUA];
        } else if (cur.length > 0) {
            NSString *rw = cds_rewrite_ua(cur);
            if (![rw isEqualToString:cur]) {
                [wv cds_setCustomUserAgent:rw];
            }
        }
    }
    return wv;
}

- (instancetype)cds_initWithCoder:(NSCoder *)coder {
    WKWebView *wv = [self cds_initWithCoder:coder];
    if (wv && cds_wk_active()) {
        NSString *stdUA = cds_standard_wk_ua();
        NSString *cur = [wv cds_customUserAgent];
        if (cur.length == 0 && stdUA.length > 0) {
            [wv cds_setCustomUserAgent:stdUA];
        } else if (cur.length > 0) {
            NSString *rw = cds_rewrite_ua(cur);
            if (![rw isEqualToString:cur]) {
                [wv cds_setCustomUserAgent:rw];
            }
        }
    }
    return wv;
}

- (NSString *)cds_customUserAgent {
    NSString *val = [self cds_customUserAgent];
    if (cds_wk_active() && [val isKindOfClass:[NSString class]]) {
        return cds_rewrite_ua(val);
    }
    return val;
}

- (void)cds_setCustomUserAgent:(NSString *)customUserAgent {
    if (cds_wk_active() && [customUserAgent isKindOfClass:[NSString class]]) {
        customUserAgent = cds_rewrite_ua(customUserAgent);
    }
    [self cds_setCustomUserAgent:customUserAgent];
}

- (NSString *)cds_privateUserAgent {
    NSString *val = [self cds_privateUserAgent];
    if (cds_wk_active() && [val isKindOfClass:[NSString class]]) {
        return cds_rewrite_ua(val);
    }
    return val;
}

- (void)cds_evaluateJavaScript:(NSString *)javaScriptString
             completionHandler:(void (^)(id, NSError *))completionHandler {
    if (!completionHandler || !cds_wk_active()) {
        [self cds_evaluateJavaScript:javaScriptString completionHandler:completionHandler];
        return;
    }
    [self cds_evaluateJavaScript:javaScriptString completionHandler:^(id res, NSError *err) {
        if ([res isKindOfClass:[NSString class]]) {
            res = cds_rewrite_ua((NSString *)res);
        }
        completionHandler(res, err);
    }];
}

- (void)cds_evaluateJavaScript:(NSString *)javaScriptString
                       inFrame:(WKFrameInfo *)frame
                inContentWorld:(WKContentWorld *)contentWorld
             completionHandler:(void (^)(id, NSError *))completionHandler API_AVAILABLE(ios(14.0)) {
    if (!completionHandler || !cds_wk_active()) {
        [self cds_evaluateJavaScript:javaScriptString inFrame:frame inContentWorld:contentWorld completionHandler:completionHandler];
        return;
    }
    [self cds_evaluateJavaScript:javaScriptString
                         inFrame:frame
                  inContentWorld:contentWorld
               completionHandler:^(id res, NSError *err) {
        if ([res isKindOfClass:[NSString class]]) {
            res = cds_rewrite_ua((NSString *)res);
        }
        completionHandler(res, err);
    }];
}

- (void)cds_callAsyncJavaScript:(NSString *)functionBody
                      arguments:(NSDictionary<NSString *, id> *)arguments
                        inFrame:(WKFrameInfo *)frame
                 inContentWorld:(WKContentWorld *)contentWorld
              completionHandler:(void (^)(id, NSError *))completionHandler API_AVAILABLE(ios(14.0)) {
    if (!completionHandler || !cds_wk_active()) {
        [self cds_callAsyncJavaScript:functionBody arguments:arguments inFrame:frame inContentWorld:contentWorld completionHandler:completionHandler];
        return;
    }
    [self cds_callAsyncJavaScript:functionBody
                        arguments:arguments
                          inFrame:frame
                   inContentWorld:contentWorld
                completionHandler:^(id res, NSError *err) {
        if ([res isKindOfClass:[NSString class]]) {
            res = cds_rewrite_ua((NSString *)res);
        }
        completionHandler(res, err);
    }];
}

@end

@implementation NSUserDefaults (CDSWebKitUA)

- (void)cds_setObject:(id)value forKey:(NSString *)defaultName {
    if (cds_wk_active() && [value isKindOfClass:[NSString class]] &&
        (cds_is_ua_key(defaultName) || cds_looks_like_wk_ua(value))) {
        value = cds_rewrite_ua((NSString *)value);
    }
    [self cds_setObject:value forKey:defaultName];
}

- (void)cds_setValue:(id)value forKey:(NSString *)key {
    if (cds_wk_active() && [value isKindOfClass:[NSString class]] &&
        (cds_is_ua_key(key) || cds_looks_like_wk_ua(value))) {
        value = cds_rewrite_ua((NSString *)value);
    }
    [self cds_setValue:value forKey:key];
}

- (id)cds_objectForKey:(NSString *)defaultName {
    id val = [self cds_objectForKey:defaultName];
    if (cds_wk_active() && [val isKindOfClass:[NSString class]] &&
        (cds_is_ua_key(defaultName) || cds_looks_like_wk_ua(val))) {
        return cds_rewrite_ua((NSString *)val);
    }
    return val;
}

- (NSString *)cds_stringForKey:(NSString *)defaultName {
    NSString *val = [self cds_stringForKey:defaultName];
    if (cds_wk_active() && [val isKindOfClass:[NSString class]] &&
        (cds_is_ua_key(defaultName) || cds_looks_like_wk_ua(val))) {
        return cds_rewrite_ua(val);
    }
    return val;
}

@end

static void cds_swizzle_inst(Class cls, SEL origSel, SEL swizSel) {
    if (!cls || !origSel || !swizSel) return;
    Method m1 = class_getInstanceMethod(cls, origSel);
    Method m2 = class_getInstanceMethod(cls, swizSel);
    if (m1 && m2) {
        method_exchangeImplementations(m1, m2);
    }
}

void cds_install_webkit_ua_hooks(void) {
    if (!cds_wk_active()) return;

    Class wkCls = [WKWebView class];
    cds_swizzle_inst(wkCls, @selector(initWithFrame:configuration:), @selector(cds_initWithFrame:configuration:));
    cds_swizzle_inst(wkCls, @selector(initWithCoder:), @selector(cds_initWithCoder:));
    cds_swizzle_inst(wkCls, @selector(customUserAgent), @selector(cds_customUserAgent));
    cds_swizzle_inst(wkCls, @selector(setCustomUserAgent:), @selector(cds_setCustomUserAgent:));
    cds_swizzle_inst(wkCls, NSSelectorFromString(@"_userAgent"), @selector(cds_privateUserAgent));
    cds_swizzle_inst(wkCls, @selector(evaluateJavaScript:completionHandler:), @selector(cds_evaluateJavaScript:completionHandler:));
    if (@available(iOS 14.0, *)) {
        cds_swizzle_inst(wkCls,
                         @selector(evaluateJavaScript:inFrame:inContentWorld:completionHandler:),
                         @selector(cds_evaluateJavaScript:inFrame:inContentWorld:completionHandler:));
        cds_swizzle_inst(wkCls,
                         @selector(callAsyncJavaScript:arguments:inFrame:inContentWorld:completionHandler:),
                         @selector(cds_callAsyncJavaScript:arguments:inFrame:inContentWorld:completionHandler:));
    }

    Class udCls = [NSUserDefaults class];
    cds_swizzle_inst(udCls, @selector(setObject:forKey:), @selector(cds_setObject:forKey:));
    cds_swizzle_inst(udCls, @selector(setValue:forKey:), @selector(cds_setValue:forKey:));
    cds_swizzle_inst(udCls, @selector(objectForKey:), @selector(cds_objectForKey:));
    cds_swizzle_inst(udCls, @selector(stringForKey:), @selector(cds_stringForKey:));

    /* Proactively sanitize any cached AWEWebViewDefaultUA */
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSString *existing = [ud cds_stringForKey:@"AWEWebViewDefaultUA"];
    if (existing.length > 0) {
        NSString *rw = cds_rewrite_ua(existing);
        if (![rw isEqualToString:existing]) {
            [ud cds_setObject:rw forKey:@"AWEWebViewDefaultUA"];
            [ud synchronize];
        }
    }
}
