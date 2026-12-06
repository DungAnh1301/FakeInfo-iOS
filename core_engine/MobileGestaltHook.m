#import <Foundation/Foundation.h>
#include <dlfcn.h>

typedef CFTypeRef (*MGCopyAnswerFn)(CFStringRef);
typedef void (*MSHookFunctionFn)(void *symbol, void *replace, void **result);

static MGCopyAnswerFn orig_MGCopyAnswer = NULL;
static NSDictionary *g_fakeCfg = nil;

static NSDictionary *loadFakeConfigOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *docDir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        NSArray *paths = @[
            docDir ? [docDir stringByAppendingPathComponent:@"XoainfoConfig/com.ienthach.XoaInfoConfig.plist"] : @"",
            @"/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist",
        ];
        for (NSString *p in paths) {
            if (p.length == 0) continue;
            NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
            if ([d isKindOfClass:[NSDictionary class]] && d.count > 0) {
                g_fakeCfg = d;
                break;
            }
        }
    });
    return g_fakeCfg;
}

static CFTypeRef hooked_MGCopyAnswer(CFStringRef key) {
    if (key) {
        NSDictionary *cfg = loadFakeConfigOnce();
        if (cfg) {
            NSString *k = (__bridge NSString *)key;
            NSString *mapped = nil;
            if ([k isEqualToString:@"UniqueDeviceID"]) {
                mapped = cfg[@"fakeUDID"];
            } else if ([k isEqualToString:@"SerialNumber"]) {
                mapped = cfg[@"fakeSerial"];
            } else if ([k isEqualToString:@"WifiAddress"]) {
                mapped = cfg[@"fakeWifiMac"];
            } else if ([k isEqualToString:@"BluetoothAddress"]) {
                mapped = cfg[@"fakeBlueMac"];
            } else if ([k isEqualToString:@"ProductType"]) {
                mapped = cfg[@"fakeModel"];
            } else if ([k isEqualToString:@"HardwarePlatform"]) {
                mapped = cfg[@"fakeCPUPlatform"];
            } else if ([k isEqualToString:@"BuildVersion"]) {
                mapped = cfg[@"fakeVersionCode"];
            } else if ([k isEqualToString:@"InternationalMobileEquipmentIdentity"]) {
                mapped = cfg[@"fakeIMEI"];
            } else if ([k isEqualToString:@"UniqueChipID"]) {
                id ecid = cfg[@"fakeECID"];
                if ([ecid isKindOfClass:[NSNumber class]]) {
                    return CFBridgingRetain(ecid);
                } else if ([ecid isKindOfClass:[NSString class]] && [ecid length] > 0) {
                    return CFBridgingRetain(@([ecid longLongValue]));
                }
            }
            if ([mapped isKindOfClass:[NSString class]] && mapped.length > 0) {
                return CFBridgingRetain([mapped copy]);
            }
        }
    }
    return orig_MGCopyAnswer ? orig_MGCopyAnswer(key) : NULL;
}

__attribute__((constructor))
static void init_mg_hook(void) {
    void *mg = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
    if (!mg) return;
    void *sym = dlsym(mg, "MGCopyAnswer");
    if (!sym) return;

    MSHookFunctionFn hookFn = (MSHookFunctionFn)dlsym(RTLD_DEFAULT, "MSHookFunction");
    if (!hookFn) {
        void *sub = dlopen("@rpath/CydiaSubstrate.framework/CydiaSubstrate", RTLD_LAZY);
        if (sub) hookFn = (MSHookFunctionFn)dlsym(sub, "MSHookFunction");
    }
    if (hookFn) {
        hookFn(sym, (void *)hooked_MGCopyAnswer, (void **)&orig_MGCopyAnswer);
    }
}
