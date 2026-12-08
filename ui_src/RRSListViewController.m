#import "RRSListViewController.h"
#import "FakeInfoBridge.h"

@interface RRSItem : NSObject
@property (copy, nonatomic) NSString *folderName;
@property (copy, nonatomic) NSString *noteName;
@property (copy, nonatomic) NSString *ipLine;
@property (copy, nonatomic) NSString *appsSummary;
@property (copy, nonatomic) NSString *rawGhiChu;
@property (copy, nonatomic) NSString *createdAt;
@property (copy, nonatomic) NSString *lastRS;
@property (assign, nonatomic) NSTimeInterval createdTs;
@property (assign, nonatomic) unsigned long long totalBytes;
@end

@implementation RRSItem
@end

@interface RRSDetailViewController : UIViewController
@property (strong, nonatomic) RRSItem *item;
@property (strong, nonatomic) UITextView *textView;
@end

@implementation RRSDetailViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.item.noteName ?: @"Chi tiết RRS";
    if (@available(iOS 13.0, *)) {
        self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    } else {
        self.view.backgroundColor = [UIColor whiteColor];
    }

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"✏️ Sửa Note" style:UIBarButtonItemStylePlain target:self action:@selector(onEditNote)];

    self.textView = [[UITextView alloc] initWithFrame:self.view.bounds];
    self.textView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.textView.editable = NO;
    self.textView.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
    [self.view addSubview:self.textView];

    [self renderDetail];
}

- (void)renderDetail {
    self.title = self.item.noteName ?: @"Chi tiết RRS";
    NSString *dirPath = [@"/private/var/mobile/Media/XoaInfo" stringByAppendingPathComponent:self.item.folderName];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *files = [[fm contentsOfDirectoryAtPath:dirPath error:nil] ?: @[] sortedArrayUsingSelector:@selector(compare:)];

    NSMutableString *detail = [NSMutableString string];
    [detail appendFormat:@"📁 Folder: %@\n", self.item.folderName];
    [detail appendFormat:@"📝 Note: %@\n", self.item.noteName ?: @"-"];
    if (self.item.ipLine.length) [detail appendFormat:@"🌐 %@\n", self.item.ipLine];
    [detail appendFormat:@"🕒 CreatedAt: %@\n", self.item.createdAt.length ? self.item.createdAt : @"-"];
    [detail appendFormat:@"♻️ LastRS: %@\n", self.item.lastRS.length ? self.item.lastRS : @"(Chưa restore lần nào)"];
    [detail appendFormat:@"💾 Tổng dung lượng: %.2f MB\n\n", (double)self.item.totalBytes / (1024.0 * 1024.0)];
    [detail appendString:@"--- Nội dung bên trong RRS ---\n"];
    for (NSString *fn in files) {
        NSString *fp = [dirPath stringByAppendingPathComponent:fn];
        NSDictionary *attrs = [fm attributesOfItemAtPath:fp error:nil];
        unsigned long long sz = [attrs[NSFileSize] unsignedLongLongValue];
        [detail appendFormat:@"• %@ (%.2f MB / %llu B)\n", fn, (double)sz / (1024.0 * 1024.0), sz];
    }
    if (self.item.rawGhiChu.length) {
        [detail appendFormat:@"\n--- Nội dung GhiChu ---\n%@\n", self.item.rawGhiChu];
    }
    self.textView.text = detail;
}

- (void)onEditNote {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Sửa tên Ghi chú" message:@"Nhập tên ghi chú mới (giữ nguyên IP & danh sách app bên dưới):" preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = self.item.noteName ?: @"";
        tf.placeholder = @"Tên ghi chú mới";
        tf.clearButtonMode = UITextFieldViewModeAlways;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *newNote = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (newNote.length == 0) return;

        NSMutableArray *lines = [[(self.item.rawGhiChu ?: @"") componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] mutableCopy];
        if (lines.count == 0) [lines addObject:newNote];
        else lines[0] = newNote;
        NSString *updatedContent = [lines componentsJoinedByString:@"\n"];

        NSString *dirPath = [@"/private/var/mobile/Media/XoaInfo" stringByAppendingPathComponent:self.item.folderName];
        NSString *dstPath = [dirPath stringByAppendingPathComponent:@"GhiChu"];
        NSString *tmpPath = @"/private/var/mobile/Media/XoaInfo/.tmp_ghichu";
        NSError *wErr = nil;
        if ([updatedContent writeToFile:tmpPath atomically:YES encoding:NSUTF8StringEncoding error:&wErr]) {
            NSString *cmd = [NSString stringWithFormat:@"write_file_mv:%@|%@", tmpPath, dstPath];
            [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
                if (result && [result[@"status"] isEqualToString:@"success"]) {
                    self.item.noteName = newNote;
                    self.item.rawGhiChu = updatedContent;
                    [self renderDetail];
                } else {
                    UIAlertController *errAc = [UIAlertController alertControllerWithTitle:@"Lỗi sửa Note" message:(error.localizedDescription ?: raw) preferredStyle:UIAlertControllerStyleAlert];
                    [errAc addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                    [self presentViewController:errAc animated:YES completion:nil];
                }
            }];
        }
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end

@interface RRSListViewController () <UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating>
@property (strong, nonatomic) UITableView *tableView;
@property (strong, nonatomic) UIButton *btnRestoreSpring;
@property (strong, nonatomic) UIButton *btnDelete;
@property (strong, nonatomic) UIActivityIndicatorView *spinner;
@property (strong, nonatomic) UIBarButtonItem *sortBtn;
@property (strong, nonatomic) NSMutableArray<RRSItem *> *allItems;
@property (strong, nonatomic) NSArray<RRSItem *> *filteredItems;
@property (strong, nonatomic) UISearchController *searchController;
@property (copy, nonatomic) NSString *selectedFolder;
@property (copy, nonatomic) NSString *activeRRSFolder;
@property (copy, nonatomic) NSString *customNoteFilter;
@property (assign, nonatomic) NSTimeInterval filterFromTs;
@property (assign, nonatomic) NSTimeInterval filterToTs;
@property (copy, nonatomic) NSString *dateFilterLabel;
@property (assign, nonatomic) BOOL sortNewestFirst;
@end

@implementation RRSListViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Kho Lưu RRS";
    if (@available(iOS 13.0, *)) {
        self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    } else {
        self.view.backgroundColor = [UIColor whiteColor];
    }

    self.allItems = [NSMutableArray array];
    self.filteredItems = @[];
    self.sortNewestFirst = NO;

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Tìm theo ghi chú, IP, ngày...";
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.hidesWhenStopped = YES;
    UIBarButtonItem *spinItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];
    self.sortBtn = [[UIBarButtonItem alloc] initWithTitle:@"Cũ ↑" style:UIBarButtonItemStylePlain target:self action:@selector(onToggleSort)];
    UIBarButtonItem *filterBtn = [[UIBarButtonItem alloc] initWithTitle:@"Lọc" style:UIBarButtonItemStylePlain target:self action:@selector(onOpenFilterMenu)];
    self.navigationItem.rightBarButtonItems = @[self.sortBtn, filterBtn, spinItem];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.rowHeight = 38.0;
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 12, 0, 12);
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.tableView];

    UIView *bottomBar = [[UIView alloc] init];
    if (@available(iOS 13.0, *)) {
        bottomBar.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    } else {
        bottomBar.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1.0];
    }
    bottomBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:bottomBar];

    self.btnRestoreSpring = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.btnRestoreSpring setTitle:@"♻️ RESTORE + SPRING" forState:UIControlStateNormal];
    [self.btnRestoreSpring setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.btnRestoreSpring.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    self.btnRestoreSpring.backgroundColor = [UIColor systemGreenColor];
    self.btnRestoreSpring.layer.cornerRadius = 10;
    [self.btnRestoreSpring addTarget:self action:@selector(onRestoreSpringTapped) forControlEvents:UIControlEventTouchUpInside];

    self.btnDelete = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.btnDelete setTitle:@"🗑 Xoá" forState:UIControlStateNormal];
    [self.btnDelete setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.btnDelete.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    self.btnDelete.backgroundColor = [UIColor systemRedColor];
    self.btnDelete.layer.cornerRadius = 10;
    [self.btnDelete addTarget:self action:@selector(onDeleteTapped) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *bStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.btnRestoreSpring, self.btnDelete]];
    bStack.axis = UILayoutConstraintAxisHorizontal;
    bStack.spacing = 10;
    bStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.btnDelete.widthAnchor constraintEqualToConstant:88].active = YES;
    [bottomBar addSubview:bStack];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:bottomBar.topAnchor],

        [bottomBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [bottomBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [bottomBar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [bStack.topAnchor constraintEqualToAnchor:bottomBar.topAnchor constant:6],
        [bStack.leadingAnchor constraintEqualToAnchor:bottomBar.leadingAnchor constant:12],
        [bStack.trailingAnchor constraintEqualToAnchor:bottomBar.trailingAnchor constant:-12],
        [bStack.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-6],
        [bStack.heightAnchor constraintEqualToConstant:38]
    ]];

    [self reloadRRS];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadRRS];
}

- (void)onToggleSort {
    self.sortNewestFirst = !self.sortNewestFirst;
    self.sortBtn.title = self.sortNewestFirst ? @"Mới ↓" : @"Cũ ↑";
    [self sortAndFilter];
}

- (void)sortAndFilter {
    [self.allItems sortUsingComparator:^NSComparisonResult(RRSItem *a, RRSItem *b) {
        if (a.createdTs != b.createdTs) {
            if (self.sortNewestFirst) {
                return (a.createdTs > b.createdTs) ? NSOrderedAscending : NSOrderedDescending;
            }
            return (a.createdTs < b.createdTs) ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a.folderName compare:b.folderName];
    }];
    [self applyFilter];
}

- (void)reloadRRS {
    [self.allItems removeAllObjects];
    NSDictionary *cfg = [FakeInfoBridge readMasterConfigPlist];
    self.activeRRSFolder = [cfg[@"LastRestoreRRS"] isKindOfClass:[NSString class]] ? cfg[@"LastRestoreRRS"] : @"";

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
        item.rawGhiChu = ghichu ?: @"";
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
        item.createdAt = [NSString stringWithContentsOfFile:[dirPath stringByAppendingPathComponent:@"CreatedAt"] encoding:NSUTF8StringEncoding error:nil];
        item.lastRS = [NSString stringWithContentsOfFile:[dirPath stringByAppendingPathComponent:@"LastRS.txt"] encoding:NSUTF8StringEncoding error:nil];

        unsigned long long tot = 0;
        for (NSString *fn in [fm contentsOfDirectoryAtPath:dirPath error:nil] ?: @[]) {
            NSDictionary *at = [fm attributesOfItemAtPath:[dirPath stringByAppendingPathComponent:fn] error:nil];
            tot += [at[NSFileSize] unsignedLongLongValue];
        }
        item.totalBytes = tot;

        [self.allItems addObject:item];
    }

    [self sortAndFilter];
}

- (void)onOpenFilterMenu {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Bộ lọc Kho RRS" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📝 Lọc theo Ghi chú" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self onFilterByNote];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📅 Lọc: Hôm nay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSCalendar *cal = [NSCalendar currentCalendar];
        NSDate *start = [cal startOfDayForDate:[NSDate date]];
        self.filterFromTs = [start timeIntervalSince1970];
        self.filterToTs = 0;
        self.dateFilterLabel = @"Hôm nay";
        [self applyFilter];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📅 Lọc: 3 ngày gần đây" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        self.filterFromTs = [[NSDate date] timeIntervalSince1970] - 3 * 86400;
        self.filterToTs = 0;
        self.dateFilterLabel = @"3 ngày";
        [self applyFilter];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📅 Lọc: 7 ngày gần đây" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        self.filterFromTs = [[NSDate date] timeIntervalSince1970] - 7 * 86400;
        self.filterToTs = 0;
        self.dateFilterLabel = @"7 ngày";
        [self applyFilter];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📅 Lọc: 30 ngày gần đây" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        self.filterFromTs = [[NSDate date] timeIntervalSince1970] - 30 * 86400;
        self.filterToTs = 0;
        self.dateFilterLabel = @"30 ngày";
        [self applyFilter];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📆 Nhập khoảng ngày (DD/MM/YYYY)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self onFilterCustomDateRange];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"🧹 Xoá tất cả bộ lọc" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        self.customNoteFilter = @"";
        self.filterFromTs = 0;
        self.filterToTs = 0;
        self.dateFilterLabel = nil;
        [self applyFilter];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)onFilterCustomDateRange {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Lọc theo khoảng ngày" message:@"Định dạng DD/MM/YYYY (để trống = không giới hạn):" preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Từ ngày (vd: 01/11/2026)";
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Đến ngày (vd: 30/11/2026)";
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Áp dụng" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"dd/MM/yyyy";
        NSString *sFrom = [ac.textFields[0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *sTo = [ac.textFields[1].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSDate *dFrom = sFrom.length ? [df dateFromString:sFrom] : nil;
        NSDate *dTo = sTo.length ? [df dateFromString:sTo] : nil;
        self.filterFromTs = dFrom ? [dFrom timeIntervalSince1970] : 0;
        self.filterToTs = dTo ? ([dTo timeIntervalSince1970] + 86399) : 0;
        self.dateFilterLabel = (dFrom || dTo) ? [NSString stringWithFormat:@"%@..%@", sFrom.length ? sFrom : @"*", sTo.length ? sTo : @"*"] : nil;
        [self applyFilter];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)onFilterByNote {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Lọc theo Ghi chú" message:@"Nhập từ khoá ghi chú để lọc (để trống = hiện tất cả):" preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Ví dụ: US-Acc";
        tf.text = self.customNoteFilter ?: @"";
        tf.clearButtonMode = UITextFieldViewModeAlways;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xoá lọc" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        self.customNoteFilter = @"";
        [self applyFilter];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Áp dụng" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        self.customNoteFilter = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        [self applyFilter];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self applyFilter];
}

- (void)applyFilter {
    NSString *sq = [self.searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *nq = self.customNoteFilter ?: @"";

    NSMutableArray *arr = [NSMutableArray array];
    for (RRSItem *it in self.allItems) {
        if (nq.length > 0 && ![it.noteName localizedCaseInsensitiveContainsString:nq] && ![it.rawGhiChu localizedCaseInsensitiveContainsString:nq]) {
            continue;
        }
        if (self.filterFromTs > 0 && it.createdTs < self.filterFromTs) {
            continue;
        }
        if (self.filterToTs > 0 && it.createdTs > self.filterToTs) {
            continue;
        }
        if (sq.length > 0 && ![it.noteName localizedCaseInsensitiveContainsString:sq] && ![it.folderName localizedCaseInsensitiveContainsString:sq] && ![it.ipLine localizedCaseInsensitiveContainsString:sq]) {
            continue;
        }
        [arr addObject:it];
    }
    self.filteredItems = arr;
    if (self.dateFilterLabel.length > 0 || nq.length > 0) {
        self.title = [NSString stringWithFormat:@"Kho RRS (%lu · lọc)", (unsigned long)arr.count];
    } else {
        self.title = [NSString stringWithFormat:@"Kho Lưu RRS (%lu)", (unsigned long)arr.count];
    }
    [self.tableView reloadData];
}

- (void)onToggleSelect:(UIButton *)sender {
    NSInteger row = sender.tag;
    if (row < 0 || row >= (NSInteger)self.filteredItems.count) return;
    RRSItem *it = self.filteredItems[row];
    if ([self.selectedFolder isEqualToString:it.folderName]) {
        self.selectedFolder = nil;
    } else {
        self.selectedFolder = it.folderName;
    }
    [self.tableView reloadData];
}

- (void)onRestoreSpringTapped {
    if (self.selectedFolder.length == 0) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Chưa tích chọn RRS" message:@"Hãy tích vào ô vuông bên phải bản RRS rồi bấm RESTORE + SPRING." preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    NSString *folder = self.selectedFolder;
    self.btnRestoreSpring.enabled = NO;
    self.btnDelete.enabled = NO;
    self.btnRestoreSpring.alpha = 0.6;
    [self.spinner startAnimating];
    [self.btnRestoreSpring setTitle:@"⏳ Đang Restore + Spring..." forState:UIControlStateNormal];
    NSString *cmd = [NSString stringWithFormat:@"restore_rrs_spring:%@", folder];
    [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        [self.spinner stopAnimating];
        self.btnRestoreSpring.enabled = YES;
        self.btnDelete.enabled = YES;
        self.btnRestoreSpring.alpha = 1.0;
        [self.btnRestoreSpring setTitle:@"♻️ RESTORE + SPRING" forState:UIControlStateNormal];
        if (error || ![result[@"status"] isEqualToString:@"success"]) {
            UIAlertController *err = [UIAlertController alertControllerWithTitle:@"Lỗi Restore" message:(error.localizedDescription ?: raw) preferredStyle:UIAlertControllerStyleAlert];
            [err addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:err animated:YES completion:nil];
        } else {
            UIAlertController *ok = [UIAlertController alertControllerWithTitle:@"Restore thành công" message:@"Đang Respring máy..." preferredStyle:UIAlertControllerStyleAlert];
            [ok addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:ok animated:YES completion:nil];
        }
    }];
}

- (void)onDeleteTapped {
    if (self.selectedFolder.length == 0) return;
    NSString *folder = self.selectedFolder;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Xoá RRS" message:[NSString stringWithFormat:@"Xoá bản %@?", folder] preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        NSString *cmd = [NSString stringWithFormat:@"delete_rrs:%@", folder];
        [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
            self.selectedFolder = nil;
            [self reloadRRS];
        }];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - TableView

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
    BOOL isSel = [self.selectedFolder isEqualToString:it.folderName];
    BOOL isActive = (self.activeRRSFolder.length > 0 && [self.activeRRSFolder isEqualToString:it.folderName]);

    UIButton *chk = [UIButton buttonWithType:UIButtonTypeSystem];
    chk.frame = CGRectMake(0, 0, 28, 28);
    chk.tag = indexPath.row;
    [chk setTitle:(isSel ? @"☑️" : @"⬜️") forState:UIControlStateNormal];
    chk.titleLabel.font = [UIFont systemFontOfSize:18];
    [chk addTarget:self action:@selector(onToggleSelect:) forControlEvents:UIControlEventTouchUpInside];

    cell.accessoryView = chk;
    NSString *rsLabel = @"";
    NSString *rawRS = [it.lastRS stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (rawRS.length > 0) {
        double ts = [rawRS doubleValue];
        if (ts > 1000000000.0) {
            static NSDateFormatter *rsFmt = nil;
            if (!rsFmt) {
                rsFmt = [[NSDateFormatter alloc] init];
                rsFmt.dateFormat = @"dd/MM HH:mm";
            }
            rsLabel = [NSString stringWithFormat:@" · ♻️%@", [rsFmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:ts]]];
        } else {
            rsLabel = [NSString stringWithFormat:@" · ♻️%@", rawRS];
        }
    }
    cell.textLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    cell.textLabel.adjustsFontSizeToFitWidth = YES;
    cell.textLabel.minimumScaleFactor = 0.72;
    cell.textLabel.text = isActive
        ? [NSString stringWithFormat:@"🟢 %@%@", it.noteName, rsLabel.length ? rsLabel : @" (Đang chạy)"]
        : [NSString stringWithFormat:@"%@%@", it.noteName, rsLabel];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:10.5];
    if (@available(iOS 13.0, *)) {
        cell.textLabel.textColor = isActive ? [UIColor systemGreenColor] : [UIColor labelColor];
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    }
    NSString *ipShort = [it.ipLine stringByReplacingOccurrencesOfString:@"ip reset: " withString:@""];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%.1f MB · %@", (double)it.totalBytes / (1024.0 * 1024.0), ipShort.length ? ipShort : it.folderName];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    RRSItem *it = self.filteredItems[indexPath.row];
    RRSDetailViewController *vc = [[RRSDetailViewController alloc] init];
    vc.item = it;
    [self.navigationController pushViewController:vc animated:YES];
}

@end
