#import "IDFV.h"
#import "Config.h"

NSUUID *cds_get_or_create_idfv(void) {
    static NSUUID *cachedUUID = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"default";
        NSString *safeBid = [[bid componentsSeparatedByCharactersInSet:
            [[NSCharacterSet alphanumericCharacterSet] invertedSet]] componentsJoinedByString:@"_"];
        NSString *fileName = [NSString stringWithFormat:@"idfv_%@.txt", safeBid];

        NSString *cfgDir = nil;
        if (g_cds_cfg.configDirPath[0] != '\0') {
            cfgDir = [NSString stringWithUTF8String:g_cds_cfg.configDirPath];
        } else {
            NSString *docDir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
            cfgDir = docDir;
        }

        NSString *filePath = cfgDir ? [cfgDir stringByAppendingPathComponent:fileName] : nil;
        if (filePath.length > 0) {
            NSString *stored = [NSString stringWithContentsOfFile:filePath encoding:NSUTF8StringEncoding error:nil];
            stored = [stored stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (stored.length >= 32) {
                NSUUID *parsed = [[NSUUID alloc] initWithUUIDString:stored];
                if (parsed) {
                    cachedUUID = parsed;
                    return;
                }
            }
        }

        cachedUUID = [NSUUID UUID];
        if (filePath.length > 0) {
            NSFileManager *fm = [NSFileManager defaultManager];
            if (cfgDir.length > 0 && ![fm fileExistsAtPath:cfgDir]) {
                [fm createDirectoryAtPath:cfgDir withIntermediateDirectories:YES attributes:nil error:nil];
            }
            [cachedUUID.UUIDString writeToFile:filePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
    });
    return cachedUUID ?: [NSUUID UUID];
}
