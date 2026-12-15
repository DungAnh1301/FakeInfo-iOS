#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#include <unistd.h>

static NSString *g_fakeVerUnderscored = nil;
static NSString *g_standardWebViewUA = nil;
static NSString *g_statusLogPath = nil;
static BOOL g_shouldHookWebKitUA = NO;

static void logHookEvent(NSString *msg) {
#ifdef WK_HOOK_DEBUG
    if (!g_statusLogPath.length || !msg.length) return;
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSDictionary *attrs = [fm attributesOfItemAtPath:g_statusLogPath error:nil];
        if (attrs && [attrs fileSize] > 4096) return;
        NSString *line = [NSString stringWithFormat:@"%@\n", msg];
        if (![fm fileExistsAtPath:g_statusLogPath]) {
            [line writeToFile:g_statusLogPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        } else {
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:g_statusLogPath];
            if (fh) {
                [fh seekToEndOfFile];
                [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
                [fh closeFile];
            }
        }
    } @catch (__unused NSException *e) {}
#else
    (void)msg;
    (void)g_statusLogPath;
#endif
}

static BOOL isFlagEnabled(id val, BOOL defaultVal) {
    if (!val) return defaultVal;
    if ([val isKindOfClass:[NSNumber class]]) return [val boolValue];
    if ([val isKindOfClass:[NSString class]]) {
        NSString *u = [(NSString *)val uppercaseString];
        return ([u isEqualToString:@"YES"] || [u isEqualToString:@"1"] || [u isEqualToString:@"TRUE"]);
    }
    return defaultVal;
}

static void loadWebKitFakeConfigOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
        if ([bid hasPrefix:@"com.ienthach."] || [bid hasPrefix:@"com.fakeinfo."]) return;

        NSString *docDir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        if (docDir.length > 0) {
            NSString *cfgDir = [docDir stringByAppendingPathComponent:@"XoainfoConfig"];
            if ([[NSFileManager defaultManager] fileExistsAtPath:cfgDir]) {
                g_statusLogPath = [cfgDir stringByAppendingPathComponent:@"wk_hook_status.txt"];
            }
        }

        NSArray<NSString *> *paths = @[
            docDir ? [docDir stringByAppendingPathComponent:@"XoainfoConfig/com.ienthach.XoaInfoConfig.plist"] : @"",
            @"/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist"
        ];
        NSDictionary *cfg = nil;
        for (NSString *p in paths) {
            if (p.length == 0) continue;
            NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
            if ([d isKindOfClass:[NSDictionary class]] && d.count > 0) {
                cfg = d;
                break;
            }
        }
        if (!cfg) {
            logHookEvent([NSString stringWithFormat:@"INIT pid=%d bid=%@ cfg=MISSING", (int)getpid(), bid]);
            return;
        }

        BOOL optTroll = isFlagEnabled(cfg[@"optionTrollFake"], YES);
        BOOL optVer = isFlagEnabled(cfg[@"optionFakeVersion"], YES);
        if (!optTroll || !optVer) {
            logHookEvent([NSString stringWithFormat:@"INIT pid=%d bid=%@ disabled troll=%d ver=%d", (int)getpid(), bid, optTroll, optVer]);
            return;
        }

        NSString *fakeVer = [cfg[@"fakeVersion"] isKindOfClass:[NSString class]] ? cfg[@"fakeVersion"] : nil;
        fakeVer = [fakeVer stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (fakeVer.length < 3) return;

        g_fakeVerUnderscored = [fakeVer stringByReplacingOccurrencesOfString:@"." withString:@"_"];
        g_standardWebViewUA = [NSString stringWithFormat:
            @"Mozilla/5.0 (iPhone; CPU iPhone OS %@ like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
            g_fakeVerUnderscored];
        g_shouldHookWebKitUA = YES;
        logHookEvent([NSString stringWithFormat:@"INIT pid=%d bid=%@ OK fakeVer=%@", (int)getpid(), bid, fakeVer]);
    });
}

static BOOL looksLikeWebKitUA(id val) {
    if (![val isKindOfClass:[NSString class]]) return NO;
    NSString *s = (NSString *)val;
    if (s.length < 30) return NO;
    return ([s rangeOfString:@"CPU iPhone OS "].location != NSNotFound &&
            [s rangeOfString:@"AppleWebKit/"].location != NSNotFound);
}

static NSString *rewriteUAString(NSString *input) {
    if (!g_shouldHookWebKitUA || !g_fakeVerUnderscored.length) return input;
    if (![input isKindOfClass:[NSString class]] || input.length < 20) return input;
    if ([input rangeOfString:@"CPU iPhone OS "].location == NSNotFound) return input;

    static NSRegularExpression *regex = nil;
    static dispatch_once_t reOnce;
    dispatch_once(&reOnce, ^{
        regex = [NSRegularExpression regularExpressionWithPattern:@"CPU iPhone OS [0-9_]+" options:0 error:nil];
    });
    if (!regex) return input;
    NSString *rep = [NSString stringWithFormat:@"CPU iPhone OS %@", g_fakeVerUnderscored];
    return [regex stringByReplacingMatchesInString:input options:0 range:NSMakeRange(0, input.length) withTemplate:rep];
}

static BOOL isUAStorageKey(NSString *key) {
    if (![key isKindOfClass:[NSString class]] || key.length == 0) return NO;
    return ([key isEqualToString:@"AWEWebViewDefaultUA"] ||
            [key rangeOfString:@"WebViewDefaultUA" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [key rangeOfString:@"UserAgent" options:NSCaseInsensitiveSearch].location != NSNotFound);
}

#pragma mark - WKWebView Swizzles

@implementation WKWebView (FakeInfoWebKitUA)

- (instancetype)fi_initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration {
    WKWebView *wv = [self fi_initWithFrame:frame configuration:configuration];
    if (wv && g_shouldHookWebKitUA && g_standardWebViewUA.length > 0) {
        NSString *cur = [wv fi_customUserAgent];
        if (cur.length == 0) {
            [wv fi_setCustomUserAgent:g_standardWebViewUA];
        } else {
            NSString *rewritten = rewriteUAString(cur);
            if (![rewritten isEqualToString:cur]) {
                [wv fi_setCustomUserAgent:rewritten];
            }
        }
        logHookEvent(@"HOOK WKWebView:initWithFrame");
    }
    return wv;
}

- (instancetype)fi_initWithCoder:(NSCoder *)coder {
    WKWebView *wv = [self fi_initWithCoder:coder];
    if (wv && g_shouldHookWebKitUA && g_standardWebViewUA.length > 0) {
        NSString *cur = [wv fi_customUserAgent];
        if (cur.length == 0) {
            [wv fi_setCustomUserAgent:g_standardWebViewUA];
        } else {
            NSString *rewritten = rewriteUAString(cur);
            if (![rewritten isEqualToString:cur]) {
                [wv fi_setCustomUserAgent:rewritten];
            }
        }
    }
    return wv;
}

- (NSString *)fi_customUserAgent {
    NSString *val = [self fi_customUserAgent];
    if (g_shouldHookWebKitUA && [val isKindOfClass:[NSString class]]) {
        return rewriteUAString(val);
    }
    return val;
}

- (void)fi_setCustomUserAgent:(NSString *)customUserAgent {
    if (g_shouldHookWebKitUA && [customUserAgent isKindOfClass:[NSString class]]) {
        customUserAgent = rewriteUAString(customUserAgent);
    }
    [self fi_setCustomUserAgent:customUserAgent];
}

- (NSString *)fi_privateUserAgent {
    NSString *val = [self fi_privateUserAgent];
    if (g_shouldHookWebKitUA && [val isKindOfClass:[NSString class]]) {
        NSString *rw = rewriteUAString(val);
        if (![rw isEqualToString:val]) {
            logHookEvent(@"HOOK WKWebView:_userAgent");
        }
        return rw;
    }
    return val;
}

- (void)fi_evaluateJavaScript:(NSString *)javaScriptString completionHandler:(void (^)(id, NSError *))completionHandler {
    if (!completionHandler || !g_shouldHookWebKitUA) {
        [self fi_evaluateJavaScript:javaScriptString completionHandler:completionHandler];
        return;
    }
    [self fi_evaluateJavaScript:javaScriptString completionHandler:^(id res, NSError *err) {
        if ([res isKindOfClass:[NSString class]]) {
            NSString *rw = rewriteUAString((NSString *)res);
            if (![rw isEqualToString:(NSString *)res]) {
                logHookEvent(@"HOOK WKWebView:evalJS");
            }
            res = rw;
        }
        completionHandler(res, err);
    }];
}

- (void)fi_evaluateJavaScript:(NSString *)javaScriptString
                      inFrame:(WKFrameInfo *)frame
               inContentWorld:(WKContentWorld *)contentWorld
            completionHandler:(void (^)(id, NSError *))completionHandler API_AVAILABLE(ios(14.0)) {
    if (!completionHandler || !g_shouldHookWebKitUA) {
        [self fi_evaluateJavaScript:javaScriptString inFrame:frame inContentWorld:contentWorld completionHandler:completionHandler];
        return;
    }
    [self fi_evaluateJavaScript:javaScriptString inFrame:frame inContentWorld:contentWorld completionHandler:^(id res, NSError *err) {
        if ([res isKindOfClass:[NSString class]]) {
            NSString *rw = rewriteUAString((NSString *)res);
            if (![rw isEqualToString:(NSString *)res]) {
                logHookEvent(@"HOOK WKWebView:evalJS_world");
            }
            res = rw;
        }
        completionHandler(res, err);
    }];
}

- (void)fi_callAsyncJavaScript:(NSString *)functionBody
                     arguments:(NSDictionary<NSString *, id> *)arguments
                       inFrame:(WKFrameInfo *)frame
                inContentWorld:(WKContentWorld *)contentWorld
             completionHandler:(void (^)(id, NSError *))completionHandler API_AVAILABLE(ios(14.0)) {
    if (!completionHandler || !g_shouldHookWebKitUA) {
        [self fi_callAsyncJavaScript:functionBody arguments:arguments inFrame:frame inContentWorld:contentWorld completionHandler:completionHandler];
        return;
    }
    [self fi_callAsyncJavaScript:functionBody arguments:arguments inFrame:frame inContentWorld:contentWorld completionHandler:^(id res, NSError *err) {
        if ([res isKindOfClass:[NSString class]]) {
            NSString *rw = rewriteUAString((NSString *)res);
            if (![rw isEqualToString:(NSString *)res]) {
                logHookEvent(@"HOOK WKWebView:callAsyncJS");
            }
            res = rw;
        }
        completionHandler(res, err);
    }];
}

@end

#pragma mark - NSUserDefaults Swizzles

@implementation NSUserDefaults (FakeInfoWebKitUA)

- (void)fi_setObject:(id)value forKey:(NSString *)defaultName {
    if (g_shouldHookWebKitUA && [value isKindOfClass:[NSString class]] &&
        (isUAStorageKey(defaultName) || looksLikeWebKitUA(value))) {
        NSString *rw = rewriteUAString((NSString *)value);
        if (![rw isEqualToString:(NSString *)value]) {
            logHookEvent([NSString stringWithFormat:@"HOOK NSUD:setObject key=%@", defaultName ?: @""]);
        }
        value = rw;
    }
    [self fi_setObject:value forKey:defaultName];
}

- (void)fi_setValue:(id)value forKey:(NSString *)key {
    if (g_shouldHookWebKitUA && [value isKindOfClass:[NSString class]] &&
        (isUAStorageKey(key) || looksLikeWebKitUA(value))) {
        NSString *rw = rewriteUAString((NSString *)value);
        if (![rw isEqualToString:(NSString *)value]) {
            logHookEvent([NSString stringWithFormat:@"HOOK NSUD:setValue key=%@", key ?: @""]);
        }
        value = rw;
    }
    [self fi_setValue:value forKey:key];
}

- (id)fi_objectForKey:(NSString *)defaultName {
    id val = [self fi_objectForKey:defaultName];
    if (g_shouldHookWebKitUA && [val isKindOfClass:[NSString class]] &&
        (isUAStorageKey(defaultName) || looksLikeWebKitUA(val))) {
        return rewriteUAString((NSString *)val);
    }
    return val;
}

- (NSString *)fi_stringForKey:(NSString *)defaultName {
    NSString *val = [self fi_stringForKey:defaultName];
    if (g_shouldHookWebKitUA && [val isKindOfClass:[NSString class]] &&
        (isUAStorageKey(defaultName) || looksLikeWebKitUA(val))) {
        return rewriteUAString(val);
    }
    return val;
}

@end

static void swizzleMethod(Class cls, SEL origSel, SEL swizSel) {
    if (!cls || !origSel || !swizSel) return;
    Method m1 = class_getInstanceMethod(cls, origSel);
    Method m2 = class_getInstanceMethod(cls, swizSel);
    if (m1 && m2) {
        method_exchangeImplementations(m1, m2);
    }
}

__attribute__((constructor))
static void init_webkit_ua_hook(void) {
    @autoreleasepool {
        loadWebKitFakeConfigOnce();
        if (!g_shouldHookWebKitUA) return;

        Class wkCls = [WKWebView class];
        swizzleMethod(wkCls, @selector(initWithFrame:configuration:), @selector(fi_initWithFrame:configuration:));
        swizzleMethod(wkCls, @selector(initWithCoder:), @selector(fi_initWithCoder:));
        swizzleMethod(wkCls, @selector(customUserAgent), @selector(fi_customUserAgent));
        swizzleMethod(wkCls, @selector(setCustomUserAgent:), @selector(fi_setCustomUserAgent:));
        swizzleMethod(wkCls, NSSelectorFromString(@"_userAgent"), @selector(fi_privateUserAgent));
        swizzleMethod(wkCls, @selector(evaluateJavaScript:completionHandler:), @selector(fi_evaluateJavaScript:completionHandler:));
        if (@available(iOS 14.0, *)) {
            swizzleMethod(wkCls,
                          @selector(evaluateJavaScript:inFrame:inContentWorld:completionHandler:),
                          @selector(fi_evaluateJavaScript:inFrame:inContentWorld:completionHandler:));
            swizzleMethod(wkCls,
                          @selector(callAsyncJavaScript:arguments:inFrame:inContentWorld:completionHandler:),
                          @selector(fi_callAsyncJavaScript:arguments:inFrame:inContentWorld:completionHandler:));
        }

        Class udCls = [NSUserDefaults class];
        swizzleMethod(udCls, @selector(setObject:forKey:), @selector(fi_setObject:forKey:));
        swizzleMethod(udCls, @selector(setValue:forKey:), @selector(fi_setValue:forKey:));
        swizzleMethod(udCls, @selector(objectForKey:), @selector(fi_objectForKey:));
        swizzleMethod(udCls, @selector(stringForKey:), @selector(fi_stringForKey:));

        // Proactively sanitize any cached AWEWebViewDefaultUA from before hook loaded
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSString *existing = [ud fi_stringForKey:@"AWEWebViewDefaultUA"];
        if (existing.length > 0) {
            NSString *rw = rewriteUAString(existing);
            if (![rw isEqualToString:existing]) {
                [ud fi_setObject:rw forKey:@"AWEWebViewDefaultUA"];
                logHookEvent(@"SANITIZED cached AWEWebViewDefaultUA");
            }
        }
    }
}
