#import "AppListViewController.h"
#import "FakeInfoBridge.h"
#import <objc/runtime.h>

@interface AppEntry : NSObject
@property (copy, nonatomic) NSString *bundleId;
@property (copy, nonatomic) NSString *displayName;
@property (assign, nonatomic) BOOL inReset;
@property (assign, nonatomic) BOOL inRetention;
@property (assign, nonatomic) BOOL isInjected;
@end

@implementation AppEntry
@end

@interface AppListViewController () <UISearchResultsUpdating>
@property (assign, nonatomic) AppListMode mode;
@property (strong, nonatomic) NSMutableArray<AppEntry *> *allApps;
@property (strong, nonatomic) NSArray<AppEntry *> *filteredApps;
@property (strong, nonatomic) UISearchController *searchController;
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

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(onSaveLists)];
    [self reloadAll];
}

- (void)reloadAll {
    [self.allApps removeAllObjects];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSMutableDictionary<NSString *, NSString *> *names = [NSMutableDictionary dictionary];

    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    if (wsCls && [wsCls respondsToSelector:@selector(defaultWorkspace)]) {
        id ws = [wsCls performSelector:@selector(defaultWorkspace)];
        if ([ws respondsToSelector:@selector(allApplications)]) {
            NSArray *apps = [ws performSelector:@selector(allApplications)];
            for (id proxy in apps) {
                NSString *bid = [proxy respondsToSelector:@selector(applicationIdentifier)] ? [proxy performSelector:@selector(applicationIdentifier)] : nil;
                NSString *atype = [proxy respondsToSelector:@selector(applicationType)] ? [proxy performSelector:@selector(applicationType)] : @"";
                if (!bid.length) continue;
                if ([atype isEqualToString:@"User"] || [bid isEqualToString:@"com.apple.mobilesafari"]) {
                    NSString *name = [proxy respondsToSelector:@selector(localizedName)] ? [proxy performSelector:@selector(localizedName)] : bid;
                    [seen addObject:bid];
                    names[bid] = name.length ? name : bid;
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
            e.inReset = [resetSet containsObject:bid];
            e.inRetention = [retSet containsObject:bid];
            e.isInjected = [injSet containsObject:bid];
            [self.allApps addObject:e];
        }
        [self updateSearchResultsForSearchController:self.searchController];
    }];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *q = [searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (q.length == 0) {
        self.filteredApps = [self.allApps copy];
    } else {
        NSMutableArray *arr = [NSMutableArray array];
        for (AppEntry *e in self.allApps) {
            if ([e.bundleId localizedCaseInsensitiveContainsString:q] || [e.displayName localizedCaseInsensitiveContainsString:q]) {
                [arr addObject:e];
            }
        }
        self.filteredApps = arr;
    }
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
    cell.textLabel.text = e.displayName;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ | Dylib:%@", e.bundleId, e.isInjected ? @"YES" : @"NO"];
    cell.accessoryType = checked ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    AppEntry *e = self.filteredApps[indexPath.row];
    if (self.mode == AppListModeReset) {
        e.inReset = !e.inReset;
        if (e.inReset && !e.isInjected) {
            NSString *cmd = [NSString stringWithFormat:@"inject:%@", e.bundleId];
            [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
                if (result && [result[@"status"] isEqualToString:@"success"]) {
                    e.isInjected = YES;
                    [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
                }
            }];
        }
    } else {
        e.inRetention = !e.inRetention;
    }
    [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

@end
