#import "IDFV.h"
#import "Config.h"
#import "CDSXorStrings.h"

NSUUID *cds_get_or_create_idfv(void) {
    static NSUUID *cachedUUID = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"default";
        NSString *safeBid = [[bid componentsSeparatedByCharactersInSet:
            [[NSCharacterSet alphanumericCharacterSet] invertedSet]] componentsJoinedByString:@"_"];
        NSString *fileName = [NSString stringWithFormat:@"%@%@%@",
                              CDS_NS(K_IDFV_PFX1), safeBid, CDS_NS(K_TXT_SFX)];

        NSString *cfgDir = nil;
        if (g_cds_cfg.configDirPath[0] != '\0') {
            cfgDir = [NSString stringWithUTF8String:g_cds_cfg.configDirPath];
        } else {
            NSString *cachesDir = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
            cfgDir = cachesDir ? [cachesDir stringByAppendingPathComponent:CDS_NS(K_DIR_CDSCFG)] : nil;
        }

        NSString *curProfileKey = g_cds_cfg.fakeUDID[0]
            ? [NSString stringWithUTF8String:g_cds_cfg.fakeUDID]
            : (g_cds_cfg.fakeSession[0] ? [NSString stringWithUTF8String:g_cds_cfg.fakeSession] : @"default");

        NSString *filePath = cfgDir ? [cfgDir stringByAppendingPathComponent:fileName] : nil;
        if (filePath.length > 0) {
            NSString *stored = [NSString stringWithContentsOfFile:filePath encoding:NSUTF8StringEncoding error:nil];
            stored = [stored stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            NSArray<NSString *> *parts = [stored componentsSeparatedByString:@"|"];
            if (parts.count == 2 && [parts[0] isEqualToString:curProfileKey] && parts[1].length >= 32) {
                NSUUID *parsed = [[NSUUID alloc] initWithUUIDString:parts[1]];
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
            NSString *payload = [NSString stringWithFormat:@"%@|%@", curProfileKey, cachedUUID.UUIDString];
            [payload writeToFile:filePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
    });
    return cachedUUID ?: [NSUUID UUID];
}
