#import "RRSListViewController.h"
#import "FakeInfoBridge.h"

@interface RRSItem : NSObject
@property (copy, nonatomic) NSString *folderName;
@property (copy, nonatomic) NSString *noteName;
@property (copy, nonatomic) NSString *ipLine;
@property (copy, nonatomic) NSString *appsSummary;
@property (assign, nonatomic) NSTimeInterval createdTs;
@end

@implementation RRSItem
@end

@interface RRSListViewController () <UISearchResultsUpdating>
@property (strong, nonatomic) NSMutableArray<RRSItem *> *allItems;
@property (strong, nonatomic) NSArray<RRSItem *> *filteredItems;
@property (strong, nonatomic) UISearchController *searchController;
@end

@implementation RRSListViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Kho Lưu RRS";
    self.allItems = [NSMutableArray array];
    self.filteredItems = @[];

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Tìm note, IP hoặc timestamp...";
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;

    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(reloadRRS) forControlEvents:UIControlEventValueChanged];
    [self reloadRRS];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadRRS];
}

- (void)reloadRRS {
    [self.allItems removeAllObjects];
    NSString *base = @"/private/var/mobile/Media/XoaInfo";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *dirs = [fm contentsOfDirectoryAtPath:base error:nil] ?: @[];

    for (NSString *name in dirs) {
        NSString *dirPath = [base stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:dirPath isDirectory:&isDir] || !isDir) continue;
        if (![fm fileExistsAtPath:[dirPath stringByAppendingPathComponent:@"SytemFile"]]) continue;

        RRSItem *item = [[RRSItem alloc] init];
        item.folderName = name;
        item.createdTs = [name doubleValue];
        item.noteName = name;
        item.ipLine = @"";

        NSString *ghichu = [NSString stringWithContentsOfFile:[dirPath stringByAppendingPathComponent:@"GhiChu"] encoding:NSUTF8StringEncoding error:nil];
        if (ghichu.length > 0) {
            NSArray *lines = [ghichu componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
            if (lines.count > 0 && [lines[0] length] > 0) item.noteName = lines[0];
            NSMutableArray *apps = [NSMutableArray array];
            for (NSUInteger i = 1; i < lines.count; i++) {
                NSString *l = lines[i];
                if ([l hasPrefix:@"ip reset:"]) item.ipLine = l;
                else if (l.length > 0 && i >= 3) [apps addObject:l];
            }
            item.appsSummary = [apps componentsJoinedByString:@", "];
        }
        [self.allItems addObject:item];
    }

    [self.allItems sortUsingComparator:^NSComparisonResult(RRSItem *a, RRSItem *b) {
        if (a.createdTs > b.createdTs) return NSOrderedAscending;
        if (a.createdTs < b.createdTs) return NSOrderedDescending;
        return [b.folderName compare:a.folderName];
    }];

    [self.refreshControl endRefreshing];
    [self updateSearchResultsForSearchController:self.searchController];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *q = [searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (q.length == 0) {
        self.filteredItems = [self.allItems copy];
    } else {
        NSMutableArray *arr = [NSMutableArray array];
        for (RRSItem *it in self.allItems) {
            if ([it.noteName localizedCaseInsensitiveContainsString:q] ||
                [it.folderName localizedCaseInsensitiveContainsString:q] ||
                [it.ipLine localizedCaseInsensitiveContainsString:q]) {
                [arr addObject:it];
            }
        }
        self.filteredItems = arr;
    }
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.filteredItems.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"RRSCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
    }
    RRSItem *it = self.filteredItems[indexPath.row];
    cell.textLabel.text = it.noteName;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ | %@ %@", it.folderName, it.ipLine ?: @"", it.appsSummary ?: @""];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    RRSItem *it = self.filteredItems[indexPath.row];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:it.noteName message:it.folderName preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📌 Chọn làm bản RRS hiện tại" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        if (self.onSelectRRS) self.onSelectRRS(it.folderName, it.noteName);
        [self.navigationController popViewControllerAnimated:YES];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"♻️ Restore + Spring ngay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        if (self.onSelectRRS) self.onSelectRRS(it.folderName, it.noteName);
        NSString *cmd = [NSString stringWithFormat:@"restore_rrs_spring:%@", it.folderName];
        [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
            if (error || ![result[@"status"] isEqualToString:@"success"]) {
                UIAlertController *err = [UIAlertController alertControllerWithTitle:@"Lỗi Restore" message:(error.localizedDescription ?: raw) preferredStyle:UIAlertControllerStyleAlert];
                [err addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:err animated:YES completion:nil];
            }
        }];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"🗑 Xoá bản RRS này" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        NSString *path = [@"/private/var/mobile/Media/XoaInfo" stringByAppendingPathComponent:it.folderName];
        NSString *cmd = [NSString stringWithFormat:@"exec:rm -rf \"%@\"", path];
        [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
            [self reloadRRS];
        }];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

@end
