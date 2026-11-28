#import "AppListViewController.h"
#import "FakeInfoBridge.h"
#import <objc/runtime.h>

@interface AppEntry : NSObject
@property (copy, nonatomic) NSString *bundleId;
@property (copy, nonatomic) NSString *displayName;
@property (assign, nonatomic) BOOL isSystem;
@property (assign, nonatomic) BOOL inReset;
@property (assign, nonatomic) BOOL inRetention;
@property (assign, nonatomic) BOOL isInjected;
@property (assign, nonatomic) BOOL isBusy;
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

    [self reloadAll];
}

- (void)onFilterChanged {
    [self updateSearchResultsForSearchController:self.searchController];
}

- (void)reloadAll {
    [self.allApps removeAllObjects];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSMutableDictionary<NSString *, NSString *> *names = [NSMutableDictionary dictionary];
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
                BOOL isAppleSys = [bid hasPrefix:@"com.apple."];
                BOOL isUserOrTrollStore = [atype isEqualToString:@"User"] || !isAppleSys;
                BOOL includeAppleSys = [bid isEqualToString:@"com.apple.mobilesafari"] ||
                                       [bid isEqualToString:@"com.apple.AppStore"] ||
                                       [bid isEqualToString:@"com.apple.Preferences"];
                if (isUserOrTrollStore || includeAppleSys) {
                    NSString *name = [proxy respondsToSelector:@selector(localizedName)] ? [proxy performSelector:@selector(localizedName)] : bid;
                    [seen addObject:bid];
                    names[bid] = name.length ? name : bid;
                    if (isAppleSys) [sysSet addObject:bid];
                }
            }
        }
    }

    NSDictionary *cfg = [FakeInfoBridge readMasterConfigPlist];
    NSSet *resetSet = [NSSet setWithArray:([cfg[@"ListAppReset"] isKindOfClass:[NSArray class]] ? cfg[@"ListAppReset"] : @[])];
    NSSet *retSet = [NSSet setWithArray:([cfg[@"ListAppRetention"] isKindOfClass:[NSArray class]] ? cfg[@"ListAppRetention"] : @[])];
    for (NSString *b in resetSet) [seen addObject:b];
    for (NSString *b in retSet) [seen addObject:b];

    [FakeInfoBridge runCoreCommand:@"scan_injected" completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        NSSet *injSet = [NSSet setWithArray:([result[@"injected"] isKindOfClass:[NSArray class]] ? result[@"injected"] : @[])];
        for (NSString *b in injSet) [seen addObject:b];

        NSArray *sorted = [[seen allObjects] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            BOOL aTick = (self.mode == AppListModeReset) ? [resetSet containsObject:a] : [retSet containsObject:a];
            BOOL bTick = (self.mode == AppListModeReset) ? [resetSet containsObject:b] : [retSet containsObject:b];
            if (aTick != bTick) return aTick ? NSOrderedAscending : NSOrderedDescending;
            return [a caseInsensitiveCompare:b];
        }];

        [self.allApps removeAllObjects];
        for (NSString *bid in sorted) {
            AppEntry *e = [[AppEntry alloc] init];
            e.bundleId = bid;
            e.displayName = names[bid] ?: bid;
            e.isSystem = [sysSet containsObject:bid] || [bid hasPrefix:@"com.apple."];
            e.inReset = [resetSet containsObject:bid];
            e.inRetention = [retSet containsObject:bid];
            e.isInjected = [injSet containsObject:bid];
            e.isBusy = NO;
            [self.allApps addObject:e];
        }
        [self updateSearchResultsForSearchController:self.searchController];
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
    cell.textLabel.text = e.isSystem ? [NSString stringWithFormat:@"🌐 %@", e.displayName] : e.displayName;

    NSString *statusStr = e.isBusy ? @"Đang xử lý..." : (e.isInjected ? @"Dylib: ON ✅" : @"Dylib: OFF");
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@", e.bundleId, statusStr];
    if (@available(iOS 13.0, *)) {
        cell.detailTextLabel.textColor = e.isInjected ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor];
    } else {
        cell.detailTextLabel.textColor = e.isInjected ? [UIColor colorWithRed:0 green:0.55 blue:0.2 alpha:1] : [UIColor grayColor];
    }

    if (e.isBusy) {
        UIActivityIndicatorView *sp = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [sp startAnimating];
        cell.accessoryView = sp;
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else {
        cell.accessoryView = nil;
        cell.accessoryType = checked ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    }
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

    if (nowChecked && !e.isInjected) {
        // Tự động tiêm dylib khi tích chọn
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
        // Tự động gỡ tiêm dylib khi bỏ tích hoàn toàn khỏi cả Reset & Lưu RRS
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
