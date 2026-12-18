#import "IDFV.h"
#import "Config.h"
#import "CDSXorStrings.h"
#include <CommonCrypto/CommonDigest.h>
#include <string.h>

static NSString *cds_idfv_vendor_prefix(NSString *bid) {
    if (!bid || bid.length == 0) return @"default";
    NSRange hr = [bid rangeOfString:@"#"];
    NSString *clean = (hr.location != NSNotFound) ? [bid substringToIndex:hr.location] : bid;
    NSArray<NSString *> *segs = [clean componentsSeparatedByString:@"."];
    if (segs.count >= 2) {
        return [NSString stringWithFormat:@"%@.%@", segs[0], segs[1]];
    }
    return clean;
}

static NSUUID *cds_deterministic_vendor_uuid(NSString *profileKey, NSString *bid) {
    NSString *seed = [NSString stringWithFormat:@"cds-idfv-v4|%@|%@",
                      profileKey ?: @"default", cds_idfv_vendor_prefix(bid)];
    NSData *data = [seed dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    uuid_t u;
    memcpy(u, digest, 16);
    u[6] = (u[6] & 0x0F) | 0x40; /* RFC 4122 Version 4 (matches native Apple NSUUID) */
    u[8] = (u[8] & 0x3F) | 0x80; /* RFC 4122 Variant */
    return [[NSUUID alloc] initWithUUIDBytes:u];
}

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

        if (g_cds_cfg.savedIDFV[0] != '\0') {
            NSString *restoredStr = [NSString stringWithUTF8String:g_cds_cfg.savedIDFV];
            NSUUID *restoredUUID = restoredStr ? [[NSUUID alloc] initWithUUIDString:restoredStr] : nil;
            if (restoredUUID) {
                cachedUUID = restoredUUID;
            }
        }
        if (!cachedUUID) {
            cachedUUID = cds_deterministic_vendor_uuid(curProfileKey, bid);
        }
        if (cachedUUID && filePath.length > 0) {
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
