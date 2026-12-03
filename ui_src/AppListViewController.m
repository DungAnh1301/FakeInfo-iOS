#import "AppListViewController.h"
#import "KeepFoldersViewController.h"
#import "FakeInfoBridge.h"
#import <objc/runtime.h>

@interface AppEntry : NSObject
@property (copy, nonatomic) NSString *bundleId;
@property (copy, nonatomic) NSString *displayName;
@property (copy, nonatomic) NSString *containerPath;
@property (assign, nonatomic) BOOL isSystem;
@property (assign, nonatomic) BOOL inReset;
@property (assign, nonatomic) BOOL inRetention;
@property (assign, nonatomic) BOOL isInjected;
@property (assign, nonatomic) BOOL isBusy;
@property (assign, nonatomic) NSUInteger keepCount;
@property (copy, nonatomic) NSString *sizeText;
@end

@implementation AppEntry
@end

@interface AppListViewController () <UISearchResultsUpdating>
@property (assign, nonatomic) AppListMode mode;
@property (strong, nonatomic) NSMutableArray<AppEntry *> *allApps;
@property (strong, nonatomic) NSArray<AppEntry *> *filteredApps;
@property (strong, nonatomic) UISearchController *searchController;
@property (strong, nonatomic) UISegmentedControl *filterSegment;
@end

@implementation AppListViewController

- (instancetype)initWithMode:(AppListMode)mode {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _mode = mode;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = (self.mode == AppListModeReset) ? @"Chọn App Reset" : @"Chọn App Lưu RRS";
    self.allApps = [NSMutableArray array];
    self.filteredApps = @[];

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Tìm app hoặc bundle ID...";
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 46)];
    self.filterSegment = [[UISegmentedControl alloc] initWithItems:@[@"Tất cả", @"Đã chọn", @"Hệ thống"]];
    self.filterSegment.selectedSegmentIndex = 0;
    self.filterSegment.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.filterSegment.frame = CGRectMake(14, 7, self.view.bounds.size.width - 28, 32);
    [self.filterSegment addTarget:self action:@selector(onFilterChanged) forControlEvents:UIControlEventValueChanged];
    [header addSubview:self.filterSegment];
    self.tableView.tableHeaderView = header;

    UIBarButtonItem *saveBtn = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(onSaveLists)];
    UIBarButtonItem *scanBtn = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(reloadAll)];
    self.navigationItem.rightBarButtonItems = @[saveBtn, scanBtn];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadAll];
}

- (void)onFilterChanged {
    [self updateSearchResultsForSearchController:self.searchController];
}

- (void)reloadAll {
    [self.allApps removeAllObjects];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSMutableDictionary<NSString *, NSString *> *names = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *containers = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *sysSet = [NSMutableSet set];

    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    if (wsCls && [wsCls respondsToSelector:@selector(defaultWorkspace)]) {
        id ws = [wsCls performSelector:@selector(defaultWorkspace)];
        if ([ws respondsToSelector:@selector(allApplications)]) {
            NSArray *apps = [ws performSelector:@selector(allApplications)];
            for (id proxy in apps) {
                NSString *bid = [proxy respondsToSelector:@selector(applicationIdentifier)] ? [proxy performSelector:@selector(applicationIdentifier)] : nil;
                NSString *atype = [proxy respondsToSelector:@selector(applicationType)] ? [proxy performSelector:@selector(applicationType)] : @"";
                if (!bid.length) continue;
                if ([bid isEqualToString:@"com.ienthach.fakeinfo"]) continue;

                NSURL *cURL = [proxy respondsToSelector:@selector(dataContainerURL)] ? [proxy performSelector:@selector(dataContainerURL)] : nil;
                NSString *cPath = cURL.path ?: @"";

                BOOL isAppleSys = [bid hasPrefix:@"com.apple."];
                BOOL isUserOrTrollStore = [atype isEqualToString:@"User"] || !isAppleSys;
                // Include ALL Apple system apps that have a real Data Container (1:1 XoaInfo.app: Safari, App Store, Calendar, Mail, Maps, Notes, Weather, etc.)
                BOOL includeAppleSys = isAppleSys && (cPath.length > 0 || [bid isEqualToString:@"com.apple.mobilesafari"]);
                if (isUserOrTrollStore || includeAppleSys) {
                    NSString *name = [proxy respondsToSelector:@selector(localizedName)] ? [proxy performSelector:@selector(localizedName)] : bid;
                    [seen addObject:bid];
                    names[bid] = name.length ? name : bid;
                    if (cPath.length > 0) containers[bid] = cPath;
                    if (isAppleSys) [sysSet addObject:bid];
                }
            }
        }
    }

    NSDictionary *cfg = [FakeInfoBridge readMasterConfigPlist];
    NSSet *resetSet = [NSSet setWithArray:([cfg[@"ListAppReset"] isKindOfClass:[NSArray class]] ? cfg[@"ListAppReset"] : @[])];
    NSSet *retSet = [NSSet setWithArray:([cfg[@"ListAppRetention"] isKindOfClass:[NSArray class]] ? cfg[@"ListAppRetention"] : @[])];
    NSDictionary *igMap = [cfg[@"ListIgnoreApps"] isKindOfClass:[NSDictionary class]] ? cfg[@"ListIgnoreApps"] : @{};
    for (NSString *b in resetSet) [seen addObject:b];
    for (NSString *b in retSet) [seen addObject:b];

    [FakeInfoBridge runCoreCommand:@"scan_injected" completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        NSSet *injSet = [NSSet setWithArray:([result[@"injected"] isKindOfClass:[NSArray class]] ? result[@"injected"] : @[])];
        for (NSString *b in injSet) [seen addObject:b];

        NSArray *sorted = [[seen allObjects] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            BOOL aTick = (self.mode == AppListModeReset) ? [resetSet containsObject:a] : [retSet containsObject:a];
            BOOL bTick = (self.mode == AppListModeReset) ? [resetSet containsObject:b] : [retSet containsObject:b];
            if (aTick != bTick) return aTick ? NSOrderedAscending : NSOrderedDescending;
            BOOL aSys = [sysSet containsObject:a] || [a hasPrefix:@"com.apple."];
            BOOL bSys = [sysSet containsObject:b] || [b hasPrefix:@"com.apple."];
            if (aSys != bSys) return aSys ? NSOrderedDescending : NSOrderedAscending;
            NSString *na = names[a] ?: a;
            NSString *nb = names[b] ?: b;
            return [na caseInsensitiveCompare:nb];
        }];

        [self.allApps removeAllObjects];
        for (NSString *bid in sorted) {
            AppEntry *e = [[AppEntry alloc] init];
            e.bundleId = bid;
            e.displayName = names[bid] ?: bid;
            e.containerPath = containers[bid] ?: @"";
            e.isSystem = [sysSet containsObject:bid] || [bid hasPrefix:@"com.apple."];
            e.inReset = [resetSet containsObject:bid];
            e.inRetention = [retSet containsObject:bid];
            e.isInjected = [injSet containsObject:bid];
            e.isBusy = NO;
            NSArray *igArr = [igMap[bid] isKindOfClass:[NSArray class]] ? igMap[bid] : @[];
            e.keepCount = igArr.count;
            e.sizeText = @"";
            [self.allApps addObject:e];
        }
        [self updateSearchResultsForSearchController:self.searchController];

        // Tính dung lượng Data Container ở nền để danh sách mở tức thì không bị khựng
        NSArray<AppEntry *> *snapshot = [self.allApps copy];
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            NSFileManager *fm = [NSFileManager defaultManager];
            for (AppEntry *e in snapshot) {
                if (e.containerPath.length == 0) continue;
                unsigned long long total = 0;
                NSDirectoryEnumerator *en = [fm enumeratorAtPath:e.containerPath];
                NSString *sub = nil;
                NSUInteger lim = 0;
                while ((sub = [en nextObject]) != nil && lim < 1200) {
                    lim++;
                    NSDictionary *at = [en fileAttributes];
                    if ([at[NSFileType] isEqualToString:NSFileTypeRegular]) {
                        total += [at[NSFileSize] unsignedLongLongValue];
                    }
                }
                NSString *sz;
                if (total == 0) sz = @"0 KB";
                else if (total < 1024) sz = [NSString stringWithFormat:@"%llu B", total];
                else if (total < 1024 * 1024) sz = [NSString stringWithFormat:@"%.0f KB", (double)total / 1024.0];
                else sz = [NSString stringWithFormat:@"%.1f MB", (double)total / (1024.0 * 1024.0)];
                e.sizeText = sz;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [self.tableView reloadData];
            });
        });
    }];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *q = [searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSInteger seg = self.filterSegment ? self.filterSegment.selectedSegmentIndex : 0;

    NSMutableArray *arr = [NSMutableArray array];
    for (AppEntry *e in self.allApps) {
        BOOL checked = (self.mode == AppListModeReset) ? e.inReset : e.inRetention;
        if (seg == 1 && !checked) continue;
        if (seg == 2 && !e.isSystem) continue;
        if (q.length > 0 && ![e.bundleId localizedCaseInsensitiveContainsString:q] && ![e.displayName localizedCaseInsensitiveContainsString:q]) {
            continue;
        }
        [arr addObject:e];
    }
    self.filteredApps = arr;
    [self.tableView reloadData];
}

- (void)onSaveLists {
    NSMutableArray *rList = [NSMutableArray array];
    NSMutableArray *retList = [NSMutableArray array];
    for (AppEntry *e in self.allApps) {
        if (e.inReset) [rList addObject:e.bundleId];
        if (e.inRetention) [retList addObject:e.bundleId];
    }
    NSString *cmd = [NSString stringWithFormat:@"set_apps:%@|%@", [rList componentsJoinedByString:@","], [retList componentsJoinedByString:@","]];
    [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        if (result && [result[@"status"] isEqualToString:@"success"]) {
            [self.navigationController popViewControllerAnimated:YES];
        } else {
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Lỗi lưu danh sách" message:(error.localizedDescription ?: raw) preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
        }
    }];
}

- (void)showAlertTitle:(NSString *)title msg:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)onOpenKeepFolders:(UIButton *)sender {
    NSInteger row = sender.tag;
    if (row < 0 || row >= (NSInteger)self.filteredApps.count) return;
    AppEntry *e = self.filteredApps[row];
    if (e.containerPath.length == 0) {
        [self showAlertTitle:@"Không có Data Container" msg:[NSString stringWithFormat:@"%@ không có thư mục dữ liệu riêng.", e.displayName]];
        return;
    }
    KeepFoldersViewController *vc = [[KeepFoldersViewController alloc] initWithBundleId:e.bundleId
                                                                            displayName:e.displayName
                                                                          containerPath:e.containerPath
                                                                            relativeDir:@""
                                                                            sharedKeeps:[NSMutableSet set]
                                                                                 isRoot:YES];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)onVerifyApp:(UIButton *)sender {
    NSInteger row = sender.tag;
    if (row < 0 || row >= (NSInteger)self.filteredApps.count) return;
    AppEntry *e = self.filteredApps[row];

    NSString *repPath = e.containerPath.length > 0 ? [e.containerPath stringByAppendingPathComponent:@"Documents/fake_verify.json"] : @"";
    NSData *repData = (repPath.length > 0) ? [NSData dataWithContentsOfFile:repPath] : nil;
    NSDictionary *rep = repData ? [NSJSONSerialization JSONObjectWithData:repData options:0 error:nil] : nil;

    if ([rep isKindOfClass:[NSDictionary class]]) {
        NSDictionary *cfg = [FakeInfoBridge readMasterConfigPlist] ?: @{};
        NSString *expModel = cfg[@"fakeModel"] ?: @"-";
        NSString *expVer = cfg[@"fakeVersion"] ?: @"-";
        NSString *expName = cfg[@"fakeName"] ?: @"-";
        NSString *expTz = cfg[@"fakeTimeZoneID"] ?: @"-";

        NSString *gotMac = rep[@"unameMachine"] ?: @"-";
        NSString *gotSys = rep[@"sysctlMachine"] ?: @"-";
        NSString *gotVer = rep[@"systemVersion"] ?: @"-";
        NSString *gotName = rep[@"deviceName"] ?: @"-";
        NSString *gotTz = rep[@"timeZone"] ?: @"-";
        NSString *gotLoc = rep[@"locale"] ?: @"-";
        NSString *gotIdfv = rep[@"idfv"] ?: @"-";

        BOOL mOk = [gotMac isEqualToString:expModel] || [gotSys isEqualToString:expModel];
        BOOL vOk = [gotVer isEqualToString:expVer];
        BOOL nOk = [gotName isEqualToString:expName];
        BOOL tOk = [gotTz isEqualToString:expTz];

        NSString *msg = [NSString stringWithFormat:
            @"App tự đọc được bên trong process:\n\n"
            @"%@ Model: %@ (Fake: %@)\n"
            @"%@ iOS: %@ (Fake: %@)\n"
            @"%@ Tên: %@\n"
            @"%@ TimeZone: %@\n"
            @"• Locale: %@\n"
            @"• IDFV: %@\n"
            @"• Màn hình: %@x%@ (@%@x)",
            mOk ? @"✅" : @"❌", gotMac, expModel,
            vOk ? @"✅" : @"❌", gotVer, expVer,
            nOk ? @"✅" : @"❌", gotName,
            tOk ? @"✅" : @"❌", gotTz,
            gotLoc,
            gotIdfv,
            rep[@"screenWidth"] ?: @"-", rep[@"screenHeight"] ?: @"-", rep[@"screenScale"] ?: @"-"
        ];

        UIAlertController *ac = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"🔍 Kết quả: %@", e.displayName]
                                                                    message:msg
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"🔄 Đo lại (Gắn FakeVerify)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self runVerifyInjectForEntry:e];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"🧹 Gỡ FakeVerify.dylib" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            [self runVerifyEjectForEntry:e];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
    } else {
        NSString *msg = [NSString stringWithFormat:
            @"Chưa có dữ liệu đo từ bên trong %@.\n\n"
            @"Bấm \"Gắn FakeVerify.dylib\" rồi mở %@ lên 2 giây, sau đó quay lại đây bấm 🔍 để xem thông số app thực sự đọc được.",
            e.displayName, e.displayName];
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"🔍 Kiểm tra %@", e.displayName]
                                                                    message:msg
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"🔌 Gắn FakeVerify.dylib" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self runVerifyInjectForEntry:e];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
    }
}

- (void)runVerifyInjectForEntry:(AppEntry *)e {
    e.isBusy = YES;
    [self.tableView reloadData];
    NSString *cmd = [NSString stringWithFormat:@"inject_verify:%@", e.bundleId];
    [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        e.isBusy = NO;
        [self.tableView reloadData];
        if (result && [result[@"status"] isEqualToString:@"success"]) {
            [self showAlertTitle:@"Đã gắn FakeVerify.dylib ✅"
                             msg:[NSString stringWithFormat:@"Hãy mở %@ lên khoảng 2 giây rồi quay lại bấm 🔍 để xem thông số thực tế!", e.displayName]];
        } else {
            [self showAlertTitle:@"Lỗi gắn FakeVerify" msg:(error.localizedDescription ?: raw)];
        }
    }];
}

- (void)runVerifyEjectForEntry:(AppEntry *)e {
    e.isBusy = YES;
    [self.tableView reloadData];
    NSString *cmd = [NSString stringWithFormat:@"eject_verify:%@", e.bundleId];
    [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        e.isBusy = NO;
        [self.tableView reloadData];
        [self showAlertTitle:@"Đã gỡ FakeVerify.dylib" msg:[NSString stringWithFormat:@"Đã xoá FakeVerify.dylib khỏi %@.", e.displayName]];
    }];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.filteredApps.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"AppCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
    }
    AppEntry *e = self.filteredApps[indexPath.row];
    BOOL checked = (self.mode == AppListModeReset) ? e.inReset : e.inRetention;

    NSString *prefix = checked ? @"☑️ " : @"⬜️ ";
    cell.textLabel.text = [NSString stringWithFormat:@"%@%@%@", prefix, e.isSystem ? @"🌐 " : @"", e.displayName];

    NSString *statusStr;
    if (e.isBusy) {
        statusStr = @"Đang xử lý...";
    } else if (e.isSystem) {
        statusStr = @"Hệ thống (Data Container)";
    } else {
        statusStr = e.isInjected ? @"Dylib: ON ✅" : @"Dylib: OFF";
    }
    NSString *keepStr = (e.keepCount > 0) ? [NSString stringWithFormat:@" · Giữ:%lu", (unsigned long)e.keepCount] : @"";
    NSString *szStr = (e.sizeText.length > 0) ? [NSString stringWithFormat:@" · %@", e.sizeText] : @"";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@%@%@", e.bundleId, statusStr, szStr, keepStr];
    if (@available(iOS 13.0, *)) {
        if (e.isSystem) cell.detailTextLabel.textColor = [UIColor systemBlueColor];
        else cell.detailTextLabel.textColor = e.isInjected ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor];
    }

    if (e.isBusy) {
        UIActivityIndicatorView *sp = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [sp startAnimating];
        cell.accessoryView = sp;
    } else if (e.containerPath.length > 0) {
        if (!e.isSystem) {
            UIView *accWrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 78, 34)];
            UIButton *verifyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
            verifyBtn.frame = CGRectMake(0, 0, 36, 34);
            verifyBtn.tag = indexPath.row;
            [verifyBtn setTitle:@"🔍" forState:UIControlStateNormal];
            verifyBtn.titleLabel.font = [UIFont systemFontOfSize:18];
            [verifyBtn addTarget:self action:@selector(onVerifyApp:) forControlEvents:UIControlEventTouchUpInside];

            UIButton *folderBtn = [UIButton buttonWithType:UIButtonTypeSystem];
            folderBtn.frame = CGRectMake(40, 0, 38, 34);
            folderBtn.tag = indexPath.row;
            [folderBtn setTitle:@"📁" forState:UIControlStateNormal];
            folderBtn.titleLabel.font = [UIFont systemFontOfSize:19];
            [folderBtn addTarget:self action:@selector(onOpenKeepFolders:) forControlEvents:UIControlEventTouchUpInside];

            [accWrap addSubview:verifyBtn];
            [accWrap addSubview:folderBtn];
            cell.accessoryView = accWrap;
        } else {
            UIButton *folderBtn = [UIButton buttonWithType:UIButtonTypeSystem];
            folderBtn.frame = CGRectMake(0, 0, 38, 34);
            folderBtn.tag = indexPath.row;
            [folderBtn setTitle:@"📁" forState:UIControlStateNormal];
            folderBtn.titleLabel.font = [UIFont systemFontOfSize:19];
            [folderBtn addTarget:self action:@selector(onOpenKeepFolders:) forControlEvents:UIControlEventTouchUpInside];
            cell.accessoryView = folderBtn;
        }
    } else {
        cell.accessoryView = nil;
    }
    cell.accessoryType = UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    AppEntry *e = self.filteredApps[indexPath.row];
    if (e.isBusy) return;

    BOOL nowChecked = NO;
    if (self.mode == AppListModeReset) {
        e.inReset = !e.inReset;
        nowChecked = e.inReset;
    } else {
        e.inRetention = !e.inRetention;
        nowChecked = e.inRetention;
    }

    // Apple system apps (/Applications/...) are read-only SSV -> never inject/eject dylib, only manage Data Container & SafariLib!
    if (e.isSystem) {
        [self.tableView reloadData];
        return;
    }

    if (nowChecked && !e.isInjected) {
        e.isBusy = YES;
        [self.tableView reloadData];
        NSString *cmd = [NSString stringWithFormat:@"inject:%@", e.bundleId];
        [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
            e.isBusy = NO;
            if (result && [result[@"status"] isEqualToString:@"success"]) {
                e.isInjected = YES;
            } else {
                [self showAlertTitle:@"Lỗi tiêm Dylib" msg:[NSString stringWithFormat:@"Không tiêm được vào %@:\n%@", e.bundleId, error.localizedDescription ?: (raw ?: @"Unknown error")]];
            }
            [self.tableView reloadData];
        }];
    } else if (!nowChecked && !e.inReset && !e.inRetention && e.isInjected) {
        e.isBusy = YES;
        [self.tableView reloadData];
        NSString *cmd = [NSString stringWithFormat:@"eject:%@", e.bundleId];
        [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
            e.isBusy = NO;
            if (result && [result[@"status"] isEqualToString:@"success"]) {
                e.isInjected = NO;
            } else {
                [self showAlertTitle:@"Lỗi gỡ Dylib" msg:[NSString stringWithFormat:@"Không gỡ được dylib khỏi %@:\n%@", e.bundleId, error.localizedDescription ?: (raw ?: @"Unknown error")]];
            }
            [self.tableView reloadData];
        }];
    } else {
        [self.tableView reloadData];
    }
}

@end
