#pragma once
#import <Foundation/Foundation.h>
#import "FakeInfoBridge.h"

static NSString * const kRRSFolderAll = @"__ALL__";
static NSString * const kRRSFolderUncategorized = @"__UNCATEGORIZED__";
static NSString * const kRRSFolderStoreDir = @"/private/var/mobile/Media/DelInfo";
static NSString * const kRRSFolderStorePath = @"/private/var/mobile/Media/DelInfo/rrs_folders.json";
static NSString * const kRRSFolderStoreTmpPath = @"/private/var/mobile/Media/.tmp_rrs_folders.json";

static inline NSMutableDictionary *RRSFolderStoreLoad(void) {
    NSData *data = [NSData dataWithContentsOfFile:kRRSFolderStorePath];
    NSDictionary *parsed = nil;
    if (data.length > 0) {
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([obj isKindOfClass:[NSDictionary class]]) {
            parsed = (NSDictionary *)obj;
        }
    }

    NSMutableDictionary *store = [NSMutableDictionary dictionary];
    store[@"version"] = @1;

    NSMutableArray<NSString *> *folders = [NSMutableArray array];
    if ([parsed[@"folders"] isKindOfClass:[NSArray class]]) {
        for (id f in (NSArray *)parsed[@"folders"]) {
            if ([f isKindOfClass:[NSString class]]) {
                NSString *trimmed = [(NSString *)f stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (trimmed.length > 0 &&
                    ![trimmed isEqualToString:kRRSFolderAll] &&
                    ![trimmed isEqualToString:kRRSFolderUncategorized] &&
                    ![folders containsObject:trimmed]) {
                    [folders addObject:trimmed];
                }
            }
        }
    }
    store[@"folders"] = folders;

    NSMutableDictionary<NSString *, NSString *> *mapping = [NSMutableDictionary dictionary];
    if ([parsed[@"mapping"] isKindOfClass:[NSDictionary class]]) {
        NSDictionary *rawMap = (NSDictionary *)parsed[@"mapping"];
        for (id k in rawMap) {
            id v = rawMap[k];
            if ([k isKindOfClass:[NSString class]] && [v isKindOfClass:[NSString class]]) {
                NSString *cat = [(NSString *)v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (cat.length > 0 && [folders containsObject:cat]) {
                    mapping[(NSString *)k] = cat;
                }
            }
        }
    }
    store[@"mapping"] = mapping;

    NSString *active = [parsed[@"active_folder"] isKindOfClass:[NSString class]] ? parsed[@"active_folder"] : kRRSFolderAll;
    if (![active isEqualToString:kRRSFolderAll] &&
        ![active isEqualToString:kRRSFolderUncategorized] &&
        ![folders containsObject:active]) {
        active = kRRSFolderAll;
    }
    store[@"active_folder"] = active;

    NSString *lastSave = [parsed[@"last_save_folder"] isKindOfClass:[NSString class]] ? parsed[@"last_save_folder"] : @"";
    if (lastSave.length > 0 && ![folders containsObject:lastSave]) {
        lastSave = @"";
    }
    store[@"last_save_folder"] = lastSave;

    store[@"sort_newest_first"] = [parsed[@"sort_newest_first"] respondsToSelector:@selector(boolValue)] ? @([parsed[@"sort_newest_first"] boolValue]) : @NO;
    store[@"filter_note"] = [parsed[@"filter_note"] isKindOfClass:[NSString class]] ? parsed[@"filter_note"] : @"";
    store[@"filter_date_mode"] = [parsed[@"filter_date_mode"] isKindOfClass:[NSString class]] ? parsed[@"filter_date_mode"] : @"";
    store[@"filter_from_ts"] = [parsed[@"filter_from_ts"] respondsToSelector:@selector(doubleValue)] ? @([parsed[@"filter_from_ts"] doubleValue]) : @0;
    store[@"filter_to_ts"] = [parsed[@"filter_to_ts"] respondsToSelector:@selector(doubleValue)] ? @([parsed[@"filter_to_ts"] doubleValue]) : @0;
    store[@"filter_date_label"] = [parsed[@"filter_date_label"] isKindOfClass:[NSString class]] ? parsed[@"filter_date_label"] : @"";
    store[@"search_text"] = [parsed[@"search_text"] isKindOfClass:[NSString class]] ? parsed[@"search_text"] : @"";

    return store;
}

static inline void RRSFolderStoreSave(NSDictionary *store, void (^completion)(BOOL ok)) {
    if (!store) {
        if (completion) completion(NO);
        return;
    }
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:store options:NSJSONWritingPrettyPrinted error:nil];
    if (!jsonData) {
        if (completion) completion(NO);
        return;
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:kRRSFolderStoreDir]) {
        [fm createDirectoryAtPath:kRRSFolderStoreDir withIntermediateDirectories:YES attributes:nil error:nil];
    }

    // Try direct write first (fast, synchronous when /private/var/mobile/Media/DelInfo is writable by mobile)
    if ([jsonData writeToFile:kRRSFolderStorePath options:NSDataWritingAtomic error:nil] ||
        [jsonData writeToFile:kRRSFolderStorePath options:0 error:nil]) {
        if (completion) completion(YES);
        return;
    }

    // Root fallback via write_file_mv: (if DelInfo directory is root-owned 0755)
    if ([jsonData writeToFile:kRRSFolderStoreTmpPath options:NSDataWritingAtomic error:nil]) {
        NSString *cmd = [NSString stringWithFormat:@"write_file_mv:%@|%@", kRRSFolderStoreTmpPath, kRRSFolderStorePath];
        [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
            BOOL ok = (result && [result[@"status"] isEqualToString:@"success"]);
            if (completion) completion(ok);
        }];
    } else {
        if (completion) completion(NO);
    }
}

static inline void RRSFolderStoreAssignFolderOnSave(NSString *rrsTimestampFolder, NSString *categoryName) {
    if (rrsTimestampFolder.length == 0) return;
    NSMutableDictionary *store = RRSFolderStoreLoad();
    NSMutableArray *folders = store[@"folders"];
    NSMutableDictionary *mapping = store[@"mapping"];
    NSString *trimmed = [categoryName ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length > 0 &&
        ![trimmed isEqualToString:kRRSFolderAll] &&
        ![trimmed isEqualToString:kRRSFolderUncategorized]) {
        if (![folders containsObject:trimmed]) {
            [folders addObject:trimmed];
        }
        mapping[rrsTimestampFolder] = trimmed;
        store[@"last_save_folder"] = trimmed;
    } else {
        [mapping removeObjectForKey:rrsTimestampFolder];
        store[@"last_save_folder"] = @"";
    }
    RRSFolderStoreSave(store, nil);
}
