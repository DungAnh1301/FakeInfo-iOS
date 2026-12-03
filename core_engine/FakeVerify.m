#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <sys/utsname.h>
#include <sys/sysctl.h>

static NSString *sysctlString(const char *name) {
    size_t size = 0;
    if (sysctlbyname(name, NULL, &size, NULL, 0) != 0 || size == 0) return @"";
    char *buf = (char *)calloc(1, size + 1);
    if (!buf) return @"";
    NSString *res = @"";
    if (sysctlbyname(name, buf, &size, NULL, 0) == 0) {
        res = [NSString stringWithUTF8String:buf] ?: @"";
    }
    free(buf);
    return res;
}

static void writeVerifyReport(void) {
    @autoreleasepool {
        struct utsname u;
        memset(&u, 0, sizeof(u));
        uname(&u);

        UIDevice *dev = [UIDevice currentDevice];
        NSString *idfv = dev.identifierForVendor.UUIDString ?: @"";
        NSString *tz = [NSTimeZone systemTimeZone].name ?: @"";
        NSInteger tzOff = [NSTimeZone systemTimeZone].secondsFromGMT;
        NSString *loc = [NSLocale currentLocale].localeIdentifier ?: @"";
        NSString *lang = [NSLocale preferredLanguages].firstObject ?: @"";
        NSString *bid = [NSBundle mainBundle].bundleIdentifier ?: @"";

        CGRect bounds = [UIScreen mainScreen].bounds;
        CGFloat scale = [UIScreen mainScreen].scale;

        NSDictionary *report = @{
            @"bundleId": bid,
            @"unameMachine": [NSString stringWithUTF8String:u.machine] ?: @"",
            @"unameRelease": [NSString stringWithUTF8String:u.release] ?: @"",
            @"sysctlMachine": sysctlString("hw.machine"),
            @"sysctlModel": sysctlString("hw.model"),
            @"deviceModel": dev.model ?: @"",
            @"systemVersion": dev.systemVersion ?: @"",
            @"deviceName": dev.name ?: @"",
            @"idfv": idfv,
            @"timeZone": tz,
            @"timeZoneOffset": @(tzOff),
            @"locale": loc,
            @"language": lang,
            @"screenWidth": @((NSInteger)bounds.size.width),
            @"screenHeight": @((NSInteger)bounds.size.height),
            @"screenScale": @((NSInteger)scale),
            @"timestamp": @((long long)[[NSDate date] timeIntervalSince1970])
        };

        NSArray<NSString *> *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
        NSString *docDir = docs.firstObject;
        if (!docDir.length) return;
        NSString *outPath = [docDir stringByAppendingPathComponent:@"fake_verify.json"];
        NSData *jsonData = [NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:nil];
        if (jsonData) {
            [jsonData writeToFile:outPath atomically:YES];
        }
    }
}

__attribute__((constructor))
static void fake_verify_init(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        writeVerifyReport();
    });
}
