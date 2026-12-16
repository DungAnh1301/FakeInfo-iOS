#import <Foundation/Foundation.h>
#import "Config.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

CDSConfig g_cds_cfg;

/* Decode small XOR-masked path tokens at runtime (key = 0x5A) */
static void cds_dec(char *out, size_t out_sz, const uint8_t *enc, size_t len) {
    volatile uint8_t mask = 0x5A;
    size_t n = (len < out_sz - 1) ? len : (out_sz - 1);
    for (size_t i = 0; i < n; i++) {
        out[i] = (char)(enc[i] ^ mask);
    }
    out[n] = '\0';
}

static bool cds_flag(NSDictionary *d, NSString *key, bool defVal) {
    id v = d[key];
    if (!v) return defVal;
    if ([v isKindOfClass:[NSNumber class]]) return [v boolValue];
    if ([v isKindOfClass:[NSString class]]) {
        NSString *u = [(NSString *)v uppercaseString];
        return ([u isEqualToString:@"YES"] || [u isEqualToString:@"1"] || [u isEqualToString:@"TRUE"]);
    }
    return defVal;
}

static void cds_copy_str(char *dst, size_t dst_sz, NSDictionary *d, NSString *key) {
    id v = d[key];
    if (!v) return;
    NSString *s = [v isKindOfClass:[NSString class]] ? (NSString *)v : [NSString stringWithFormat:@"%@", v];
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (s.length == 0) return;
    const char *utf8 = [s UTF8String];
    if (utf8) {
        strlcpy(dst, utf8, dst_sz);
    }
}

static int64_t cds_int64(NSDictionary *d, NSString *key, int64_t defVal) {
    id v = d[key];
    if (!v) return defVal;
    if ([v isKindOfClass:[NSNumber class]]) return [v longLongValue];
    if ([v isKindOfClass:[NSString class]]) return strtoll([(NSString *)v UTF8String], NULL, 10);
    return defVal;
}

static double cds_double(NSDictionary *d, NSString *key, double defVal) {
    id v = d[key];
    if (!v) return defVal;
    if ([v isKindOfClass:[NSNumber class]]) return [v doubleValue];
    if ([v isKindOfClass:[NSString class]]) return strtod([(NSString *)v UTF8String], NULL);
    return defVal;
}

static void cds_load_deny_paths(NSString *cfgDir) {
    NSArray<NSString *> *cands = @[
        cfgDir ? [cfgDir stringByAppendingPathComponent:@"paths-deny"] : @"",
        @"/private/var/mobile/Library/Preferences/paths-deny"
    ];
    NSString *content = nil;
    for (NSString *p in cands) {
        if (p.length == 0) continue;
        content = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil];
        if (content.length > 0) break;
    }
    if (!content.length) return;
    NSArray<NSString *> *lines = [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    int count = 0;
    for (NSString *rawLine in lines) {
        if (count >= CDS_MAX_DENY_PATHS) break;
        NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (line.length < 2) continue;
        const char *u = [line UTF8String];
        if (!u) continue;
        /* Never block /System or /System/Library outright (breaks iOS frameworks) */
        if (strcmp(u, "/System") == 0 || strcmp(u, "/System/") == 0 || strcmp(u, "/System/Library") == 0) {
            continue;
        }
        strlcpy(g_cds_cfg.denyPaths[count], u, sizeof(g_cds_cfg.denyPaths[0]));
        count++;
    }
    g_cds_cfg.denyPathCount = count;
}

bool cds_is_path_denied(const char *path) {
    if (!path || !path[0] || !g_cds_cfg.enabled) return false;
    for (int i = 0; i < g_cds_cfg.denyPathCount; i++) {
        if (strcmp(path, g_cds_cfg.denyPaths[i]) == 0) {
            return true;
        }
    }
    return false;
}

void cds_load_config_once(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        memset(&g_cds_cfg, 0, sizeof(g_cds_cfg));

        /* XOR 0x5A encoded tokens:
         * cfg_dir_name = "XoainfoConfig"
         * plist_name   = "com.ienthach.XoaInfoConfig.plist"
         * skip_pfx1    = "com.ienthach."
         * skip_pfx2    = "com.fakeinfo."
         */
        static const uint8_t k_cfg_dir[] = {
            0x02, 0x35, 0x3b, 0x33, 0x34, 0x3c, 0x35, 0x19, 0x35, 0x34, 0x3c, 0x33, 0x3d
        };
        static const uint8_t k_plist_name[] = {
            0x39, 0x35, 0x37, 0x74, 0x33, 0x3f, 0x34, 0x2e, 0x32, 0x3b, 0x39, 0x32, 0x74,
            0x02, 0x35, 0x3b, 0x13, 0x34, 0x3c, 0x35, 0x19, 0x35, 0x34, 0x3c, 0x33, 0x3d,
            0x74, 0x2a, 0x36, 0x33, 0x29, 0x2e
        };
        static const uint8_t k_skip1[] = {
            0x39, 0x35, 0x37, 0x74, 0x33, 0x3f, 0x34, 0x2e, 0x32, 0x3b, 0x39, 0x32, 0x74
        };
        static const uint8_t k_skip2[] = {
            0x39, 0x35, 0x37, 0x74, 0x3c, 0x3b, 0x31, 0x3f, 0x33, 0x34, 0x3c, 0x35, 0x74
        };

        char dirName[32], plistName[64], skip1[32], skip2[32];
        cds_dec(dirName, sizeof(dirName), k_cfg_dir, sizeof(k_cfg_dir));
        cds_dec(plistName, sizeof(plistName), k_plist_name, sizeof(k_plist_name));
        cds_dec(skip1, sizeof(skip1), k_skip1, sizeof(k_skip1));
        cds_dec(skip2, sizeof(skip2), k_skip2, sizeof(k_skip2));

        NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
        NSString *nsSkip1 = [NSString stringWithUTF8String:skip1];
        NSString *nsSkip2 = [NSString stringWithUTF8String:skip2];
        if ((nsSkip1.length && [bid hasPrefix:nsSkip1]) ||
            (nsSkip2.length && [bid hasPrefix:nsSkip2])) {
            return;
        }

        NSString *docDir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        NSString *nsDirName = [NSString stringWithUTF8String:dirName];
        NSString *nsPlistName = [NSString stringWithUTF8String:plistName];
        NSString *cfgDir = docDir ? [docDir stringByAppendingPathComponent:nsDirName] : nil;

        if (cfgDir.length > 0) {
            strlcpy(g_cds_cfg.configDirPath, [cfgDir UTF8String], sizeof(g_cds_cfg.configDirPath));
            /* Check AppsCrash.plist skip list */
            NSString *crashPlistPath = [cfgDir stringByAppendingPathComponent:@"AppsCrash.plist"];
            NSArray *crashApps = [NSArray arrayWithContentsOfFile:crashPlistPath];
            if ([crashApps isKindOfClass:[NSArray class]] && bid.length > 0 && [crashApps containsObject:bid]) {
                return;
            }
        }

        NSArray<NSString *> *plistPaths = @[
            cfgDir ? [cfgDir stringByAppendingPathComponent:nsPlistName] : @"",
            [@"/private/var/mobile/Library/Preferences" stringByAppendingPathComponent:nsPlistName]
        ];

        NSDictionary *cfg = nil;
        for (NSString *p in plistPaths) {
            if (p.length == 0) continue;
            NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
            if ([d isKindOfClass:[NSDictionary class]] && d.count > 0) {
                cfg = d;
                break;
            }
        }
        if (!cfg) return;

        g_cds_cfg.loaded = true;
        g_cds_cfg.enabled = cds_flag(cfg, @"optionTrollFake", YES);
        if (!g_cds_cfg.enabled) return;

        g_cds_cfg.optFakeVersion    = cds_flag(cfg, @"optionFakeVersion", YES);
        g_cds_cfg.optFakeModel      = cds_flag(cfg, @"optionFakeModel", YES);
        g_cds_cfg.optFakeName       = cds_flag(cfg, @"optionFakeName", YES);
        g_cds_cfg.optFakeCarrier    = cds_flag(cfg, @"optionFakeCarrier", YES);
        g_cds_cfg.optFakeTimeZone   = cds_flag(cfg, @"optionFakeTimeZone", YES);
        g_cds_cfg.optFakeLocale     = cds_flag(cfg, @"optionFakeLocale", YES);
        g_cds_cfg.optFakeLanguage   = cds_flag(cfg, @"optionFakeLanguage", NO);
        g_cds_cfg.optFakeLocation   = cds_flag(cfg, @"optionFakeLocation", NO);
        g_cds_cfg.optFakeScreenSize = cds_flag(cfg, @"optionFakeScreenSize", NO);
        g_cds_cfg.optBlockUDP       = cds_flag(cfg, @"optionBlockUDP", NO);

        cds_copy_str(g_cds_cfg.fakeModel, sizeof(g_cds_cfg.fakeModel), cfg, @"fakeModel");
        cds_copy_str(g_cds_cfg.fakeInterModel, sizeof(g_cds_cfg.fakeInterModel), cfg, @"fakeInterModel");
        cds_copy_str(g_cds_cfg.fakeSaleName, sizeof(g_cds_cfg.fakeSaleName), cfg, @"fakeSaleName");
        cds_copy_str(g_cds_cfg.fakeVersion, sizeof(g_cds_cfg.fakeVersion), cfg, @"fakeVersion");
        cds_copy_str(g_cds_cfg.fakeVersionCode, sizeof(g_cds_cfg.fakeVersionCode), cfg, @"fakeVersionCode");
        cds_copy_str(g_cds_cfg.fakeDarwin, sizeof(g_cds_cfg.fakeDarwin), cfg, @"fakeDarwin");
        cds_copy_str(g_cds_cfg.fakeDarwinStr, sizeof(g_cds_cfg.fakeDarwinStr), cfg, @"fakeDarwinStr");
        cds_copy_str(g_cds_cfg.fakeName, sizeof(g_cds_cfg.fakeName), cfg, @"fakeName");
        g_cds_cfg.fakeBootTime = cds_int64(cfg, @"fakeBootTimeInterval", 0);

        if (strncmp(g_cds_cfg.fakeDarwin, "Darwin/", 7) == 0) {
            strlcpy(g_cds_cfg.fakeDarwinRel, g_cds_cfg.fakeDarwin + 7, sizeof(g_cds_cfg.fakeDarwinRel));
        } else {
            strlcpy(g_cds_cfg.fakeDarwinRel, g_cds_cfg.fakeDarwin, sizeof(g_cds_cfg.fakeDarwinRel));
        }

        if (g_cds_cfg.fakeVersion[0]) {
            sscanf(g_cds_cfg.fakeVersion, "%d.%d.%d",
                   &g_cds_cfg.majorVer, &g_cds_cfg.minorVer, &g_cds_cfg.patchVer);
            NSString *fv = [NSString stringWithUTF8String:g_cds_cfg.fakeVersion];
            NSString *fu = [fv stringByReplacingOccurrencesOfString:@"." withString:@"_"];
            strlcpy(g_cds_cfg.fakeVerUnderscored, [fu UTF8String], sizeof(g_cds_cfg.fakeVerUnderscored));
            snprintf(g_cds_cfg.fakeWebViewUA, sizeof(g_cds_cfg.fakeWebViewUA),
                     "Mozilla/5.0 (iPhone; CPU iPhone OS %s like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
                     g_cds_cfg.fakeVerUnderscored);
        }

        g_cds_cfg.fakeCPUCores   = (int32_t)cds_int64(cfg, @"fakeCPUCores", 6);
        g_cds_cfg.fakeCPUType    = (int32_t)cds_int64(cfg, @"fakeCPUType", 16777228);
        g_cds_cfg.fakeCPUSubType = (int32_t)cds_int64(cfg, @"fakeCPUSubType", 2);
        g_cds_cfg.fakeCPUl2MB    = cds_int64(cfg, @"fakeCPUl2", 4);
        g_cds_cfg.fakeCPUldKB    = cds_int64(cfg, @"fakeCPUld", 64);
        g_cds_cfg.fakeCPUliKB    = cds_int64(cfg, @"fakeCPUli", 128);
        g_cds_cfg.fakeMemoryGB   = cds_int64(cfg, @"fakeMemorySize", 4);
        cds_copy_str(g_cds_cfg.fakeCPUPlatform, sizeof(g_cds_cfg.fakeCPUPlatform), cfg, @"fakeCPUPlatform");

        g_cds_cfg.fakeScreenWidth  = cds_double(cfg, @"fakeScreenWidth", 0.0);
        g_cds_cfg.fakeScreenHeight = cds_double(cfg, @"fakeScreenHeigh", 0.0);
        g_cds_cfg.fakeScreenScale  = cds_double(cfg, @"fakeScreenScale", 0.0);

        g_cds_cfg.fakeBatteryLevel = (float)cds_double(cfg, @"fakeBatteryLevel", 0.5);
        g_cds_cfg.fakeBatteryState = (int32_t)cds_int64(cfg, @"fakeBatteryState", 1);
        cds_copy_str(g_cds_cfg.fakeTimeZoneID, sizeof(g_cds_cfg.fakeTimeZoneID), cfg, @"fakeTimeZoneID");
        g_cds_cfg.fakeTimeZoneSec  = (int32_t)cds_int64(cfg, @"fakeTimeZone", 0);
        g_cds_cfg.fakeLat          = cds_double(cfg, @"fakeipLat", 0.0);
        g_cds_cfg.fakeLon          = cds_double(cfg, @"fakeipLong", 0.0);

        cds_copy_str(g_cds_cfg.fakeCarrier, sizeof(g_cds_cfg.fakeCarrier), cfg, @"fakeCarrier");
        cds_copy_str(g_cds_cfg.fakeCarrierCountry, sizeof(g_cds_cfg.fakeCarrierCountry), cfg, @"fakeCarrierCountry");
        cds_copy_str(g_cds_cfg.fakeCarrierNetwork, sizeof(g_cds_cfg.fakeCarrierNetwork), cfg, @"fakeCarrierNetwork");
        cds_copy_str(g_cds_cfg.fakeCarrierISO, sizeof(g_cds_cfg.fakeCarrierISO), cfg, @"fakeCarrierISO");
        cds_copy_str(g_cds_cfg.fakeCarrierAccTech, sizeof(g_cds_cfg.fakeCarrierAccTech), cfg, @"fakeCarrierAccTech");
        if (g_cds_cfg.fakeCarrierAccTech[0] == '\0') {
            strlcpy(g_cds_cfg.fakeCarrierAccTech, "CTRadioAccessTechnologyLTE", sizeof(g_cds_cfg.fakeCarrierAccTech));
        }

        cds_copy_str(g_cds_cfg.fakeIPv4, sizeof(g_cds_cfg.fakeIPv4), cfg, @"fakeIPv4");
        cds_copy_str(g_cds_cfg.fakeIPv4Mask, sizeof(g_cds_cfg.fakeIPv4Mask), cfg, @"fakeIPv4Mask");
        cds_copy_str(g_cds_cfg.fakeIPv6, sizeof(g_cds_cfg.fakeIPv6), cfg, @"fakeIPv6");
        cds_copy_str(g_cds_cfg.fakeIPawdv6, sizeof(g_cds_cfg.fakeIPawdv6), cfg, @"fakeIPawdv6");
        cds_copy_str(g_cds_cfg.fakeSSID, sizeof(g_cds_cfg.fakeSSID), cfg, @"fakeSSID");
        cds_copy_str(g_cds_cfg.fakeBSSID, sizeof(g_cds_cfg.fakeBSSID), cfg, @"fakeBSSID");

        cds_copy_str(g_cds_cfg.fakeSerial, sizeof(g_cds_cfg.fakeSerial), cfg, @"fakeSerial");
        cds_copy_str(g_cds_cfg.fakeUDID, sizeof(g_cds_cfg.fakeUDID), cfg, @"fakeUDID");
        cds_copy_str(g_cds_cfg.fakeIMEI, sizeof(g_cds_cfg.fakeIMEI), cfg, @"fakeIMEI");
        cds_copy_str(g_cds_cfg.fakeIMEI2, sizeof(g_cds_cfg.fakeIMEI2), cfg, @"fakeIMEI2");
        cds_copy_str(g_cds_cfg.fakeMEID, sizeof(g_cds_cfg.fakeMEID), cfg, @"fakeMEID");
        g_cds_cfg.fakeECID = cds_int64(cfg, @"fakeECID", 0);
        cds_copy_str(g_cds_cfg.fakeECIDHEX, sizeof(g_cds_cfg.fakeECIDHEX), cfg, @"fakeECIDHEX");
        cds_copy_str(g_cds_cfg.fakeWifiMac, sizeof(g_cds_cfg.fakeWifiMac), cfg, @"fakeWifiMac");
        cds_copy_str(g_cds_cfg.fakeBlueMac, sizeof(g_cds_cfg.fakeBlueMac), cfg, @"fakeBlueMac");
        cds_copy_str(g_cds_cfg.fakePlatformUUID, sizeof(g_cds_cfg.fakePlatformUUID), cfg, @"fakePlatFormUUID");
        cds_copy_str(g_cds_cfg.fakeSession, sizeof(g_cds_cfg.fakeSession), cfg, @"fakeSession");

        cds_copy_str(g_cds_cfg.fakeCFNetwork, sizeof(g_cds_cfg.fakeCFNetwork), cfg, @"fakeCFNetwork");
        cds_copy_str(g_cds_cfg.fakeAppleWebKit, sizeof(g_cds_cfg.fakeAppleWebKit), cfg, @"fakeAppleWebKit");
        cds_copy_str(g_cds_cfg.fakeUserAgent, sizeof(g_cds_cfg.fakeUserAgent), cfg, @"fakeUserAgent");

        cds_load_deny_paths(cfgDir);
    });
}
