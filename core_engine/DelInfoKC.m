#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include <dlfcn.h>
#include <stdio.h>
#include <syslog.h>
#include <unistd.h>

static void logResetTrace(const char *msg) {
    if (!msg || !msg[0]) return;
    syslog(LOG_NOTICE, "%s", msg);
    FILE *fl = fopen("/private/var/mobile/Media/DelInfo/fakeinfo_reset.log", "a");
    if (fl) {
        fprintf(fl, "%s\n", msg);
        fclose(fl);
    }
}

static void cleanDeviceCheckInternalCacheDir(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *dirs = @[
        @"/private/var/mobile/Library/Caches/com.apple.DeviceCheckInternal",
        @"/var/mobile/Library/Caches/com.apple.DeviceCheckInternal"
    ];
    for (NSString *d in dirs) {
        if ([fm fileExistsAtPath:d]) {
            [fm removeItemAtPath:d error:nil];
        }
    }
}

typedef CFDataRef (*SecACCopyDataFn)(SecAccessControlRef);
typedef SecAccessControlRef (*SecACCreateFromDataFn)(CFAllocatorRef, CFDataRef, CFErrorRef *);

static NSArray<NSString *> *buildPatterns(NSString *appsCsv) {
    NSMutableArray<NSString *> *pats = [NSMutableArray arrayWithArray:@[
        @"TQ62GSZBBR",
        @"858FPG75R9",
        @"MJ797D8U6F",
        @"com.zhiliaoapp.musically",
        @"com.ss.iphone.ugc.Ame",
        @"com.zhiliaoapp.shared",
        @"com.chainlogin",
        @"com.chainassociate",
        @"Bytemod",
        @"T7285ECWW9.com.ookla.speedtest",
        @"com.apple.DC.AppAttestAppUUID",
        @"com.apple.DC.DeviceCheckToken",
        @"com.apple.appattest.identities"
    ]];
    if (appsCsv.length > 0) {
        NSCharacterSet *sep = [NSCharacterSet characterSetWithCharactersInString:@",; \t\r\n"];
        for (NSString *rawTok in [appsCsv componentsSeparatedByCharactersInSet:sep]) {
            NSString *tok = rawTok;
            NSRange hashRange = [tok rangeOfString:@"#"];
            if (hashRange.location != NSNotFound) {
                tok = [tok substringToIndex:hashRange.location];
            }
            if (tok.length > 0 && ![pats containsObject:tok]) {
                [pats addObject:tok];
            }
        }
    }
    return pats;
}

static BOOL isDeviceCheckKeychainItem(NSDictionary *item) {
    if (![item isKindOfClass:[NSDictionary class]]) return NO;
    NSArray<NSString *> *dcTokens = @[
        @"com.apple.DC.AppAttestAppUUID",
        @"com.apple.DC.DeviceCheckToken",
        @"com.apple.appattest.identities"
    ];
    NSArray *fields = @[
        item[(__bridge id)kSecAttrAccessGroup] ?: @"",
        item[(__bridge id)kSecAttrService] ?: @"",
        item[(__bridge id)kSecAttrAccount] ?: @"",
        item[(__bridge id)kSecAttrLabel] ?: @""
    ];
    for (id f in fields) {
        if (![f isKindOfClass:[NSString class]]) continue;
        for (NSString *tok in dcTokens) {
            if ([(NSString *)f rangeOfString:tok options:NSCaseInsensitiveSearch].location != NSNotFound) {
                return YES;
            }
        }
    }
    return NO;
}

static BOOL itemMatchesPatterns(NSDictionary *item, NSArray<NSString *> *pats) {
    NSString *agrp = item[(__bridge id)kSecAttrAccessGroup];
    NSString *svce = item[(__bridge id)kSecAttrService];
    NSString *acct = item[(__bridge id)kSecAttrAccount];
    NSString *labl = item[(__bridge id)kSecAttrLabel];
    for (NSString *p in pats) {
        if ([agrp isKindOfClass:[NSString class]] && [agrp rangeOfString:p options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
        if ([svce isKindOfClass:[NSString class]] && [svce rangeOfString:p options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
        if ([acct isKindOfClass:[NSString class]] && [acct rangeOfString:p options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
        if ([labl isKindOfClass:[NSString class]] && [labl rangeOfString:p options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}

static int cmdClean(NSString *appsCsv) {
    NSArray<NSString *> *pats = buildPatterns(appsCsv);
    NSArray *classes = @[
        (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecClassInternetPassword,
        (__bridge id)kSecClassKey,
        (__bridge id)kSecClassCertificate,
        (__bridge id)kSecClassIdentity
    ];

    int matched = 0;
    int secDeleted = 0;
    OSStatus lastErr = errSecSuccess;
    OSStatus genpSt = -999;
    OSStatus emptyDelSt = SecItemDelete((__bridge CFDictionaryRef)@{});

    BOOL wantTikTok = (appsCsv.length == 0 ||
                       [appsCsv rangeOfString:@"musically" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                       [appsCsv rangeOfString:@"tiktok" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                       [appsCsv rangeOfString:@"ss.iphone.ugc" options:NSCaseInsensitiveSearch].location != NSNotFound);
    if (wantTikTok) {
        NSArray<NSString *> *ttGroups = @[
            @"MJ797D8U6F.com.ss.iphone.ugc.Ame",
            @"MJ797D8U6F.com.zhiliaoapp.musically",
            @"MJ797D8U6F.com.chainlogin",
            @"MJ797D8U6F.com.zhiliaoapp.shared",
            @"MJ797D8U6F.com.chainassociate",
            @"858FPG75R9.com.ss.iphone.ugc.Ame",
            @"858FPG75R9.com.zhiliaoapp.musically",
            @"TQ62GSZBBR.com.zhiliaoapp.musically",
            @"com.ss.iphone.ugc.Ame",
            @"com.zhiliaoapp.musically",
            @"group.com.ss.iphone.ugc.Ame.TikTok.Bytemod",
            @"com.apple.appattest.identities"
        ];
        for (id secClass in classes) {
            for (NSString *grp in ttGroups) {
                NSDictionary *dq1 = @{
                    (__bridge id)kSecClass: secClass,
                    (__bridge id)kSecAttrAccessGroup: grp,
                    (__bridge id)kSecAttrSynchronizable: (__bridge id)kSecAttrSynchronizableAny
                };
                if (SecItemDelete((__bridge CFDictionaryRef)dq1) == errSecSuccess) {
                    secDeleted++;
                }
                NSDictionary *dq2 = @{
                    (__bridge id)kSecClass: secClass,
                    (__bridge id)kSecAttrAccessGroup: grp
                };
                if (SecItemDelete((__bridge CFDictionaryRef)dq2) == errSecSuccess) {
                    secDeleted++;
                }
            }
        }
    }

    // Explicitly purge DeviceCheck / AppAttest entries (com.apple.DC.AppAttestAppUUID, com.apple.DC.DeviceCheckToken) in MJ797D8U6F.* and global scope
    NSArray<NSString *> *dcKeys = @[
        @"com.apple.DC.AppAttestAppUUID",
        @"com.apple.DC.DeviceCheckToken"
    ];
    NSArray<NSString *> *mjGroups = @[
        @"MJ797D8U6F.*",
        @"MJ797D8U6F.com.ss.iphone.ugc.Ame",
        @"MJ797D8U6F.com.zhiliaoapp.musically",
        @"MJ797D8U6F.com.zhiliaoapp.shared",
        @"MJ797D8U6F.com.chainlogin",
        @"MJ797D8U6F.com.chainassociate",
        @""
    ];
    NSArray *dcAttrKeys = @[
        (__bridge id)kSecAttrService,
        (__bridge id)kSecAttrAccount,
        (__bridge id)kSecAttrLabel
    ];
    for (id secClass in classes) {
        for (NSString *dcKey in dcKeys) {
            for (id attrKey in dcAttrKeys) {
                for (NSString *grp in mjGroups) {
                    NSMutableDictionary *dq = [NSMutableDictionary dictionary];
                    dq[(__bridge id)kSecClass] = secClass;
                    dq[attrKey] = dcKey;
                    if (grp.length > 0) {
                        dq[(__bridge id)kSecAttrAccessGroup] = grp;
                    }
                    dq[(__bridge id)kSecAttrSynchronizable] = (__bridge id)kSecAttrSynchronizableAny;
                    if (SecItemDelete((__bridge CFDictionaryRef)dq) == errSecSuccess) {
                        secDeleted++;
                    }
                    [dq removeObjectForKey:(__bridge id)kSecAttrSynchronizable];
                    if (SecItemDelete((__bridge CFDictionaryRef)dq) == errSecSuccess) {
                        secDeleted++;
                    }
                }
            }
        }
    }

    for (id secClass in classes) {
        NSDictionary *q = @{
            (__bridge id)kSecClass: secClass,
            (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll,
            (__bridge id)kSecReturnAttributes: @YES,
            (__bridge id)kSecReturnPersistentRef: @YES,
            (__bridge id)kSecAttrSynchronizable: (__bridge id)kSecAttrSynchronizableAny,
            (__bridge id)kSecUseAuthenticationUI: (__bridge id)kSecUseAuthenticationUISkip
        };
        CFTypeRef res = NULL;
        OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)q, &res);
        if (secClass == (__bridge id)kSecClassGenericPassword) {
            genpSt = st;
        }
        if (st != errSecSuccess) {
            lastErr = st;
        }
        if (st == errSecSuccess && res) {
            NSArray *items = CFBridgingRelease(res);
            if ([items isKindOfClass:[NSArray class]]) {
                for (NSDictionary *item in items) {
                    if (![item isKindOfClass:[NSDictionary class]]) continue;
                    if (!itemMatchesPatterns(item, pats)) continue;
                    matched++;
                    NSData *pref = item[(__bridge id)kSecValuePersistentRef];
                    if (pref) {
                        NSDictionary *delQ = @{
                            (__bridge id)kSecValuePersistentRef: pref
                        };
                        OSStatus dst = SecItemDelete((__bridge CFDictionaryRef)delQ);
                        if (dst == errSecSuccess) {
                            secDeleted++;
                            continue;
                        }
                    }
                    NSMutableDictionary *fbQ = [NSMutableDictionary dictionary];
                    fbQ[(__bridge id)kSecClass] = secClass;
                    if (item[(__bridge id)kSecAttrAccessGroup]) fbQ[(__bridge id)kSecAttrAccessGroup] = item[(__bridge id)kSecAttrAccessGroup];
                    if (item[(__bridge id)kSecAttrService]) fbQ[(__bridge id)kSecAttrService] = item[(__bridge id)kSecAttrService];
                    if (item[(__bridge id)kSecAttrAccount]) fbQ[(__bridge id)kSecAttrAccount] = item[(__bridge id)kSecAttrAccount];
                    fbQ[(__bridge id)kSecAttrSynchronizable] = (__bridge id)kSecAttrSynchronizableAny;
                    if (SecItemDelete((__bridge CFDictionaryRef)fbQ) == errSecSuccess) {
                        secDeleted++;
                    }
                }
            }
        }
    }

    cleanDeviceCheckInternalCacheDir();
    logResetTrace("[FakeInfo] Cleaned DeviceCheckInternal + AppAttest keys");

    printf("{\"status\":\"success\",\"uid\":%d,\"euid\":%d,\"sec_deleted\":%d,\"matched\":%d,\"copy_err\":%d,\"genp_st\":%d,\"empty_del_st\":%d,\"sql_deleted\":0}\n",
           (int)getuid(), (int)geteuid(), secDeleted, matched, (int)lastErr, (int)genpSt, (int)emptyDelSt);
    return 0;
}

static int cmdDump(NSString *appsCsv, NSString *outPath) {
    NSArray<NSString *> *pats = buildPatterns(appsCsv);
    NSMutableArray *genpItems = [NSMutableArray array];
    NSMutableArray *inetItems = [NSMutableArray array];
    NSMutableArray *keysItems = [NSMutableArray array];
    NSArray *classes = @[
        (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecClassInternetPassword,
        (__bridge id)kSecClassKey
    ];

    for (id secClass in classes) {
        NSDictionary *q = @{
            (__bridge id)kSecClass: secClass,
            (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll,
            (__bridge id)kSecReturnAttributes: @YES,
            (__bridge id)kSecReturnData: @YES,
            (__bridge id)kSecAttrSynchronizable: (__bridge id)kSecAttrSynchronizableAny,
            (__bridge id)kSecUseAuthenticationUI: (__bridge id)kSecUseAuthenticationUISkip
        };
        CFTypeRef res = NULL;
        OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)q, &res);
        if (st == errSecSuccess && res) {
            NSArray *items = CFBridgingRelease(res);
            if ([items isKindOfClass:[NSArray class]]) {
                for (NSDictionary *item in items) {
                    if (![item isKindOfClass:[NSDictionary class]]) continue;
                    if (isDeviceCheckKeychainItem(item)) continue;
                    if (!itemMatchesPatterns(item, pats)) continue;
                    NSMutableDictionary *d = [NSMutableDictionary dictionary];
                    NSArray<NSString *> *dumpAttrs = @[
                        @"agrp", @"svce", @"acct", @"v_Data", @"pdmn", @"sync", @"tomb",
                        @"cdat", @"mdat", @"sha1", @"musr", @"gena", @"desc", @"icmt",
                        @"type", @"crtr", @"labl", @"klbl", @"atag", @"kcls", @"bsiz",
                        @"esiz", @"perm", @"priv", @"modi", @"sens", @"asen", @"extr",
                        @"next", @"encr", @"decr", @"drve", @"sign", @"vrfy", @"wrap", @"unwp"
                    ];
                    for (NSString *k in dumpAttrs) {
                        id val = item[k];
                        if (val) d[k] = val;
                    }
                    id accc = item[(__bridge id)kSecAttrAccessControl];
                    if (accc) {
                        SecACCopyDataFn fnCopy = (SecACCopyDataFn)dlsym(RTLD_DEFAULT, "SecAccessControlCopyData");
                        if (fnCopy) {
                            CFDataRef acData = fnCopy((__bridge SecAccessControlRef)accc);
                            if (acData) {
                                d[@"accc"] = CFBridgingRelease(acData);
                            }
                        }
                    }
                    if ([secClass isEqual:(__bridge id)kSecClassInternetPassword]) {
                        [inetItems addObject:d];
                    } else if ([secClass isEqual:(__bridge id)kSecClassKey]) {
                        [keysItems addObject:d];
                    } else {
                        [genpItems addObject:d];
                    }
                }
            }
        }
    }

    NSDictionary *root = @{
        @"cert": @[],
        @"genp": genpItems,
        @"inet": inetItems,
        @"keys": keysItems
    };
    NSError *err = nil;
    NSData *plistData = [NSPropertyListSerialization dataWithPropertyList:root format:NSPropertyListXMLFormat_v1_0 options:0 error:&err];
    if (!plistData || ![plistData writeToFile:outPath atomically:YES]) {
        printf("{\"status\":\"error\",\"message\":\"write dump failed\"}\n");
        return 1;
    }
    printf("{\"status\":\"success\",\"count\":%lu,\"genp\":%lu,\"inet\":%lu,\"keys\":%lu}\n",
           (unsigned long)(genpItems.count + inetItems.count + keysItems.count),
           (unsigned long)genpItems.count,
           (unsigned long)inetItems.count,
           (unsigned long)keysItems.count);
    return 0;
}

static int addItemsForClass(NSArray *items, id secClass) {
    int added = 0;
    NSArray *copyKeys = @[
        @"acct", @"agrp", @"gena", @"musr", @"pdmn", @"svce", @"sync", @"v_Data",
        @"tomb", @"desc", @"icmt", @"type", @"crtr", @"labl", @"klbl", @"atag",
        @"kcls", @"bsiz", @"esiz", @"perm", @"priv", @"modi", @"sens", @"asen",
        @"extr", @"next", @"encr", @"decr", @"drve", @"sign", @"vrfy", @"wrap", @"unwp"
    ];
    for (NSDictionary *orig in items) {
        if (![orig isKindOfClass:[NSDictionary class]]) continue;
        if (isDeviceCheckKeychainItem(orig)) continue;
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        d[(__bridge id)kSecClass] = orig[@"class"] ?: secClass;
        for (NSString *k in copyKeys) {
            if (orig[k]) d[k] = orig[k];
        }
        NSData *acData = orig[@"accc"] ?: orig[@"acccBK"];
        if ([acData isKindOfClass:[NSData class]]) {
            SecACCreateFromDataFn fnCreate = (SecACCreateFromDataFn)dlsym(RTLD_DEFAULT, "SecAccessControlCreateFromData");
            if (fnCreate) {
                CFErrorRef cfErr = NULL;
                SecAccessControlRef ac = fnCreate(kCFAllocatorDefault, (__bridge CFDataRef)acData, &cfErr);
                if (ac) {
                    d[(__bridge id)kSecAttrAccessControl] = CFBridgingRelease(ac);
                }
                if (cfErr) CFRelease(cfErr);
            }
        }
        NSMutableDictionary *delQ = [NSMutableDictionary dictionary];
        delQ[(__bridge id)kSecClass] = d[(__bridge id)kSecClass];
        if (d[@"agrp"]) delQ[@"agrp"] = d[@"agrp"];
        if (d[@"svce"]) delQ[@"svce"] = d[@"svce"];
        if (d[@"acct"]) delQ[@"acct"] = d[@"acct"];
        if (d[@"klbl"]) delQ[@"klbl"] = d[@"klbl"];
        if (d[@"atag"]) delQ[@"atag"] = d[@"atag"];
        SecItemDelete((__bridge CFDictionaryRef)delQ);
        if (SecItemAdd((__bridge CFDictionaryRef)d, NULL) == errSecSuccess) {
            added++;
        }
    }
    return added;
}

static int cmdRestore(NSString *inPath) {
    NSData *raw = [NSData dataWithContentsOfFile:inPath];
    if (!raw) {
        printf("{\"status\":\"error\",\"message\":\"read restore file failed\"}\n");
        return 1;
    }
    id plist = [NSPropertyListSerialization propertyListWithData:raw options:NSPropertyListImmutable format:NULL error:nil];
    int added = 0;
    if ([plist isKindOfClass:[NSDictionary class]]) {
        NSDictionary *root = (NSDictionary *)plist;
        if ([root[@"genp"] isKindOfClass:[NSArray class]]) {
            added += addItemsForClass(root[@"genp"], (__bridge id)kSecClassGenericPassword);
        }
        if ([root[@"inet"] isKindOfClass:[NSArray class]]) {
            added += addItemsForClass(root[@"inet"], (__bridge id)kSecClassInternetPassword);
        }
        if ([root[@"keys"] isKindOfClass:[NSArray class]]) {
            added += addItemsForClass(root[@"keys"], (__bridge id)kSecClassKey);
        }
    } else if ([plist isKindOfClass:[NSArray class]]) {
        added += addItemsForClass((NSArray *)plist, (__bridge id)kSecClassGenericPassword);
    } else {
        printf("{\"status\":\"error\",\"message\":\"invalid plist\"}\n");
        return 1;
    }
    printf("{\"status\":\"success\",\"added\":%d}\n", added);
    return 0;
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        if (argc < 2) {
            printf("{\"status\":\"error\",\"message\":\"usage: DelInfoKC <clean|dump|restore> ...\"}\n");
            return 1;
        }
        NSString *cmd = [NSString stringWithUTF8String:argv[1]];
        if ([cmd isEqualToString:@"clean"]) {
            NSString *apps = (argc >= 3) ? [NSString stringWithUTF8String:argv[2]] : @"";
            return cmdClean(apps);
        } else if ([cmd isEqualToString:@"dump"] && argc >= 4) {
            return cmdDump([NSString stringWithUTF8String:argv[2]], [NSString stringWithUTF8String:argv[3]]);
        } else if ([cmd isEqualToString:@"restore"] && argc >= 3) {
            return cmdRestore([NSString stringWithUTF8String:argv[2]]);
        }
        printf("{\"status\":\"error\",\"message\":\"unknown command\"}\n");
        return 1;
    }
}
