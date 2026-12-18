#import "RRSListViewController.h"
#import "FakeInfoBridge.h"
#import "RRSFolderStore.h"

@interface RRSItem : NSObject
@property (copy, nonatomic) NSString *folderName;
@property (copy, nonatomic) NSString *noteName;
@property (copy, nonatomic) NSString *categoryName;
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
@property (copy, nonatomic) void (^onChanged)(void);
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

    UIBarButtonItem *editBtn = [[UIBarButtonItem alloc] initWithTitle:@"✏️ Note" style:UIBarButtonItemStylePlain target:self action:@selector(onEditNote)];
    UIBarButtonItem *folderBtn = [[UIBarButtonItem alloc] initWithTitle:@"📁 Thư mục" style:UIBarButtonItemStylePlain target:self action:@selector(onChangeFolder)];
    self.navigationItem.rightBarButtonItems = @[editBtn, folderBtn];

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
    [detail appendFormat:@"📂 Thư mục phân loại: %@\n", self.item.categoryName.length ? self.item.categoryName : @"(Chưa phân loại)"];
    [detail appendFormat:@"📁 ID RRS: %@\n", self.item.folderName];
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

- (void)onChangeFolder {
    NSMutableDictionary *store = RRSFolderStoreLoad();
    NSArray<NSString *> *folders = store[@"folders"] ?: @[];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Chuyển vào Thư mục"
                                                                   message:self.item.noteName
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"➕ Tạo thư mục mới & chuyển vào" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Tạo thư mục mới" message:@"Nhập tên thư mục (vd: Kênh BKT, Kênh Nuôi):" preferredStyle:UIAlertControllerStyleAlert];
        [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"Tên thư mục";
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:@"Tạo & Chuyển" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
            NSString *name = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (name.length == 0) return;
            RRSFolderStoreAssignFolderOnSave(self.item.folderName, name);
            self.item.categoryName = name;
            [self renderDetail];
            if (self.onChanged) self.onChanged();
        }]];
        [self presentViewController:ac animated:YES completion:nil];
    }]];
    for (NSString *f in folders) {
        NSString *title = [f isEqualToString:self.item.categoryName] ? [NSString stringWithFormat:@"✅ 📁 %@", f] : [NSString stringWithFormat:@"📁 %@", f];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            RRSFolderStoreAssignFolderOnSave(self.item.folderName, f);
            self.item.categoryName = f;
            [self renderDetail];
            if (self.onChanged) self.onChanged();
        }]];
    }
    if (self.item.categoryName.length > 0) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"📤 Bỏ khỏi thư mục (Chưa phân loại)" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            RRSFolderStoreAssignFolderOnSave(self.item.folderName, @"");
            self.item.categoryName = @"";
            [self renderDetail];
            if (self.onChanged) self.onChanged();
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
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
                    if (self.onChanged) self.onChanged();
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
@property (strong, nonatomic) UIScrollView *folderChipScroll;
@property (strong, nonatomic) UIStackView *folderChipStack;
@property (strong, nonatomic) NSArray<NSString *> *chipFolderKeys;
@property (strong, nonatomic) UITableView *tableView;
@property (strong, nonatomic) UIButton *btnRestoreSpring;
@property (strong, nonatomic) UIButton *btnMoveFolder;
@property (strong, nonatomic) UIButton *btnDelete;
@property (strong, nonatomic) UIActivityIndicatorView *spinner;
@property (strong, nonatomic) UIBarButtonItem *sortBtn;
@property (strong, nonatomic) UIBarButtonItem *filterBtn;
@property (strong, nonatomic) NSMutableArray<RRSItem *> *allItems;
@property (strong, nonatomic) NSArray<RRSItem *> *filteredItems;
@property (strong, nonatomic) UISearchController *searchController;
@property (strong, nonatomic) NSMutableSet<NSString *> *selectedFolders;
@property (strong, nonatomic) NSMutableDictionary *folderStore;
@property (copy, nonatomic) NSString *activeCategory;
@property (copy, nonatomic) NSString *activeRRSFolder;
@property (copy, nonatomic) NSString *customNoteFilter;
@property (copy, nonatomic) NSString *dateFilterMode;
@property (assign, nonatomic) NSTimeInterval filterFromTs;
@property (assign, nonatomic) NSTimeInterval filterToTs;
@property (copy, nonatomic) NSString *dateFilterLabel;
@property (assign, nonatomic) BOOL sortNewestFirst;
@property (assign, nonatomic) BOOL isRestoringState;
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
    self.selectedFolders = [NSMutableSet set];

    // Load persisted folder + filter + sort state
    self.isRestoringState = YES;
    self.folderStore = RRSFolderStoreLoad();
    self.activeCategory = self.folderStore[@"active_folder"] ?: kRRSFolderAll;
    self.sortNewestFirst = [self.folderStore[@"sort_newest_first"] boolValue];
    self.customNoteFilter = self.folderStore[@"filter_note"] ?: @"";
    self.dateFilterMode = self.folderStore[@"filter_date_mode"] ?: @"";
    [self recomputeDateWindowFromStoredMode];

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Tìm theo ghi chú, IP, ngày...";
    NSString *savedSearch = self.folderStore[@"search_text"] ?: @"";
    if (savedSearch.length > 0) {
        self.searchController.searchBar.text = savedSearch;
    }
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.hidesWhenStopped = YES;
    UIBarButtonItem *spinItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];
    self.sortBtn = [[UIBarButtonItem alloc] initWithTitle:(self.sortNewestFirst ? @"Mới ↓" : @"Cũ ↑")
                                                    style:UIBarButtonItemStylePlain
                                                   target:self
                                                   action:@selector(onToggleSort)];
    self.filterBtn = [[UIBarButtonItem alloc] initWithTitle:@"Lọc"
                                                      style:UIBarButtonItemStylePlain
                                                     target:self
                                                     action:@selector(onOpenFilterMenu)];
    self.navigationItem.rightBarButtonItems = @[self.sortBtn, self.filterBtn, spinItem];

    // Compact 36pt horizontal folder chip bar
    UIView *chipContainer = [[UIView alloc] init];
    if (@available(iOS 13.0, *)) {
        chipContainer.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    } else {
        chipContainer.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1.0];
    }
    chipContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:chipContainer];

    self.folderChipScroll = [[UIScrollView alloc] init];
    self.folderChipScroll.showsHorizontalScrollIndicator = NO;
    self.folderChipScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [chipContainer addSubview:self.folderChipScroll];

    self.folderChipStack = [[UIStackView alloc] init];
    self.folderChipStack.axis = UILayoutConstraintAxisHorizontal;
    self.folderChipStack.spacing = 6;
    self.folderChipStack.alignment = UIStackViewAlignmentCenter;
    self.folderChipStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.folderChipScroll addSubview:self.folderChipStack];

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
    [self.btnRestoreSpring setTitle:@"♻️ RESTORE" forState:UIControlStateNormal];
    [self.btnRestoreSpring setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.btnRestoreSpring.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightBold];
    self.btnRestoreSpring.backgroundColor = [UIColor systemGreenColor];
    self.btnRestoreSpring.layer.cornerRadius = 9;
    [self.btnRestoreSpring addTarget:self action:@selector(onRestoreSpringTapped) forControlEvents:UIControlEventTouchUpInside];

    self.btnMoveFolder = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.btnMoveFolder setTitle:@"📁 Chuyển" forState:UIControlStateNormal];
    [self.btnMoveFolder setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.btnMoveFolder.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    self.btnMoveFolder.backgroundColor = [UIColor systemBlueColor];
    self.btnMoveFolder.layer.cornerRadius = 9;
    [self.btnMoveFolder addTarget:self action:@selector(onMoveSelectedTapped) forControlEvents:UIControlEventTouchUpInside];

    self.btnDelete = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.btnDelete setTitle:@"🗑 Xoá" forState:UIControlStateNormal];
    [self.btnDelete setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.btnDelete.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    self.btnDelete.backgroundColor = [UIColor systemRedColor];
    self.btnDelete.layer.cornerRadius = 9;
    [self.btnDelete addTarget:self action:@selector(onDeleteTapped) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *bStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.btnRestoreSpring, self.btnMoveFolder, self.btnDelete]];
    bStack.axis = UILayoutConstraintAxisHorizontal;
    bStack.spacing = 8;
    bStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.btnMoveFolder.widthAnchor constraintEqualToConstant:96].active = YES;
    [self.btnDelete.widthAnchor constraintEqualToConstant:72].active = YES;
    [bottomBar addSubview:bStack];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [chipContainer.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [chipContainer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [chipContainer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [chipContainer.heightAnchor constraintEqualToConstant:36],

        [self.folderChipScroll.topAnchor constraintEqualToAnchor:chipContainer.topAnchor],
        [self.folderChipScroll.bottomAnchor constraintEqualToAnchor:chipContainer.bottomAnchor],
        [self.folderChipScroll.leadingAnchor constraintEqualToAnchor:chipContainer.leadingAnchor],
        [self.folderChipScroll.trailingAnchor constraintEqualToAnchor:chipContainer.trailingAnchor],

        [self.folderChipStack.topAnchor constraintEqualToAnchor:self.folderChipScroll.topAnchor constant:4],
        [self.folderChipStack.bottomAnchor constraintEqualToAnchor:self.folderChipScroll.bottomAnchor constant:-4],
        [self.folderChipStack.leadingAnchor constraintEqualToAnchor:self.folderChipScroll.leadingAnchor constant:10],
        [self.folderChipStack.trailingAnchor constraintEqualToAnchor:self.folderChipScroll.trailingAnchor constant:-10],
        [self.folderChipStack.heightAnchor constraintEqualToConstant:28],

        [self.tableView.topAnchor constraintEqualToAnchor:chipContainer.bottomAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:bottomBar.topAnchor],

        [bottomBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [bottomBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [bottomBar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [bStack.topAnchor constraintEqualToAnchor:bottomBar.topAnchor constant:6],
        [bStack.leadingAnchor constraintEqualToAnchor:bottomBar.leadingAnchor constant:10],
        [bStack.trailingAnchor constraintEqualToAnchor:bottomBar.trailingAnchor constant:-10],
        [bStack.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-6],
        [bStack.heightAnchor constraintEqualToConstant:38]
    ]];

    self.isRestoringState = NO;
    [self reloadRRS];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadRRS];
}

#pragma mark - State Persistence

- (void)recomputeDateWindowFromStoredMode {
    NSString *mode = self.dateFilterMode ?: @"";
    if ([mode isEqualToString:@"today"]) {
        NSDate *start = [[NSCalendar currentCalendar] startOfDayForDate:[NSDate date]];
        self.filterFromTs = [start timeIntervalSince1970];
        self.filterToTs = 0;
        self.dateFilterLabel = @"Hôm nay";
    } else if ([mode isEqualToString:@"3d"]) {
        self.filterFromTs = [[NSDate date] timeIntervalSince1970] - 3 * 86400;
        self.filterToTs = 0;
        self.dateFilterLabel = @"3 ngày";
    } else if ([mode isEqualToString:@"7d"]) {
        self.filterFromTs = [[NSDate date] timeIntervalSince1970] - 7 * 86400;
        self.filterToTs = 0;
        self.dateFilterLabel = @"7 ngày";
    } else if ([mode isEqualToString:@"30d"]) {
        self.filterFromTs = [[NSDate date] timeIntervalSince1970] - 30 * 86400;
        self.filterToTs = 0;
        self.dateFilterLabel = @"30 ngày";
    } else if ([mode isEqualToString:@"custom"]) {
        self.filterFromTs = [self.folderStore[@"filter_from_ts"] doubleValue];
        self.filterToTs = [self.folderStore[@"filter_to_ts"] doubleValue];
        NSString *lbl = self.folderStore[@"filter_date_label"];
        self.dateFilterLabel = ([lbl isKindOfClass:[NSString class]] && lbl.length > 0) ? lbl : @"Tuỳ chọn";
    } else {
        self.dateFilterMode = @"";
        self.filterFromTs = 0;
        self.filterToTs = 0;
        self.dateFilterLabel = nil;
    }
}

- (void)saveViewStateToStore {
    if (self.isRestoringState) return;
    if (!self.folderStore) self.folderStore = RRSFolderStoreLoad();
    self.folderStore[@"active_folder"] = self.activeCategory ?: kRRSFolderAll;
    self.folderStore[@"sort_newest_first"] = @(self.sortNewestFirst);
    self.folderStore[@"filter_note"] = self.customNoteFilter ?: @"";
    self.folderStore[@"filter_date_mode"] = self.dateFilterMode ?: @"";
    self.folderStore[@"filter_from_ts"] = @(self.filterFromTs);
    self.folderStore[@"filter_to_ts"] = @(self.filterToTs);
    self.folderStore[@"filter_date_label"] = self.dateFilterLabel ?: @"";
    NSString *sq = [self.searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    self.folderStore[@"search_text"] = sq ?: @"";
    RRSFolderStoreSave(self.folderStore, nil);
}

#pragma mark - Folder Chips & CRUD

- (void)rebuildFolderChips {
    for (UIView *sub in [self.folderChipStack.arrangedSubviews copy]) {
        [self.folderChipStack removeArrangedSubview:sub];
        [sub removeFromSuperview];
    }

    NSArray<NSString *> *folders = self.folderStore[@"folders"] ?: @[];
    NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary dictionary];
    NSUInteger uncategorizedCount = 0;
    for (RRSItem *it in self.allItems) {
        if (it.categoryName.length > 0 && [folders containsObject:it.categoryName]) {
            counts[it.categoryName] = @([counts[it.categoryName] unsignedIntegerValue] + 1);
        } else {
            uncategorizedCount++;
        }
    }

    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    NSMutableArray<NSString *> *titles = [NSMutableArray array];

    [keys addObject:kRRSFolderAll];
    [titles addObject:[NSString stringWithFormat:@"Tất cả (%lu)", (unsigned long)self.allItems.count]];

    for (NSString *f in folders) {
        [keys addObject:f];
        [titles addObject:[NSString stringWithFormat:@"📁 %@ (%lu)", f, (unsigned long)[counts[f] unsignedIntegerValue]]];
    }

    if (folders.count > 0) {
        [keys addObject:kRRSFolderUncategorized];
        [titles addObject:[NSString stringWithFormat:@"Chưa phân loại (%lu)", (unsigned long)uncategorizedCount]];
    }

    self.chipFolderKeys = keys;

    for (NSUInteger i = 0; i < keys.count; i++) {
        NSString *key = keys[i];
        BOOL active = [key isEqualToString:self.activeCategory];
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.tag = (NSInteger)i;
        [btn setTitle:titles[i] forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:12 weight:(active ? UIFontWeightBold : UIFontWeightMedium)];
        btn.contentEdgeInsets = UIEdgeInsetsMake(4, 10, 4, 10);
        btn.layer.cornerRadius = 13;
        if (active) {
            btn.backgroundColor = [UIColor systemBlueColor];
            [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        } else {
            if (@available(iOS 13.0, *)) {
                btn.backgroundColor = [UIColor tertiarySystemFillColor];
                [btn setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
            } else {
                btn.backgroundColor = [UIColor colorWithWhite:0.9 alpha:1.0];
                [btn setTitleColor:[UIColor darkTextColor] forState:UIControlStateNormal];
            }
        }
        [btn addTarget:self action:@selector(onTapFolderChip:) forControlEvents:UIControlEventTouchUpInside];

        // Long-press on custom folder chips opens Rename / Auto-group / Delete menu
        if (![key isEqualToString:kRRSFolderAll] && ![key isEqualToString:kRRSFolderUncategorized]) {
            UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onLongPressFolderChip:)];
            lp.minimumPressDuration = 0.45;
            [btn addGestureRecognizer:lp];
        }
        [self.folderChipStack addArrangedSubview:btn];
    }

    // "+ Thư mục" button
    UIButton *addBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [addBtn setTitle:@"＋ Thư mục" forState:UIControlStateNormal];
    addBtn.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    addBtn.contentEdgeInsets = UIEdgeInsetsMake(4, 10, 4, 10);
    addBtn.layer.cornerRadius = 13;
    addBtn.layer.borderWidth = 1.0;
    addBtn.layer.borderColor = [UIColor systemGreenColor].CGColor;
    [addBtn setTitleColor:[UIColor systemGreenColor] forState:UIControlStateNormal];
    [addBtn addTarget:self action:@selector(onCreateFolderTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.folderChipStack addArrangedSubview:addBtn];
}

- (void)onTapFolderChip:(UIButton *)sender {
    NSInteger idx = sender.tag;
    if (idx < 0 || idx >= (NSInteger)self.chipFolderKeys.count) return;
    NSString *chosen = self.chipFolderKeys[idx];
    if ([chosen isEqualToString:self.activeCategory]) {
        // Tapping active custom folder chip again opens quick management menu
        if (![chosen isEqualToString:kRRSFolderAll] && ![chosen isEqualToString:kRRSFolderUncategorized]) {
            [self presentManageMenuForFolder:chosen];
        }
        return;
    }
    self.activeCategory = chosen;
    [self saveViewStateToStore];
    [self applyFilter];
}

- (void)onLongPressFolderChip:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan) return;
    NSInteger idx = gr.view.tag;
    if (idx < 0 || idx >= (NSInteger)self.chipFolderKeys.count) return;
    NSString *folderName = self.chipFolderKeys[idx];
    if ([folderName isEqualToString:kRRSFolderAll] || [folderName isEqualToString:kRRSFolderUncategorized]) return;
    [self presentManageMenuForFolder:folderName];
}

- (void)onCreateFolderTapped {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Tạo Thư Mục RRS"
                                                                message:@"Nhập tên thư mục phân loại (vd: Kênh BKT, Kênh Nuôi):"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Ví dụ: Kênh BKT";
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Tạo thư mục" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *name = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length == 0 || [name isEqualToString:kRRSFolderAll] || [name isEqualToString:kRRSFolderUncategorized]) return;
        NSMutableArray *folders = self.folderStore[@"folders"];
        if (![folders containsObject:name]) {
            [folders addObject:name];
        }
        self.activeCategory = name;
        [self saveViewStateToStore];
        [self applyFilter];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)presentManageMenuForFolder:(NSString *)folderName {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"📁 %@", folderName]
                                                                   message:@"Chạm giữ (hoặc chạm lần 2) vào thư mục để quản lý"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"⚡️ Gom nhanh RRS theo từ khoá Note" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self promptAutoGroupIntoFolder:folderName];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"✏️ Đổi tên thư mục" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self promptRenameFolder:folderName];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"🗑 Xoá thư mục (Giữ nguyên 100% RRS)" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [self confirmDeleteFolder:folderName];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)promptAutoGroupIntoFolder:(NSString *)folderName {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Gom nhanh vào \"%@\"", folderName]
                                                                message:@"Nhập từ khoá trong tên Note (vd: BKT-) để tự động chuyển tất cả RRS khớp từ khoá vào thư mục này:"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Ví dụ: BKT-";
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Gom ngay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *kw = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (kw.length == 0) return;
        NSMutableDictionary *mapping = self.folderStore[@"mapping"];
        NSUInteger moved = 0;
        for (RRSItem *it in self.allItems) {
            if ([it.noteName localizedCaseInsensitiveContainsString:kw]) {
                mapping[it.folderName] = folderName;
                it.categoryName = folderName;
                moved++;
            }
        }
        [self saveViewStateToStore];
        [self applyFilter];
        UIAlertController *ok = [UIAlertController alertControllerWithTitle:@"Đã gom xong"
                                                                    message:[NSString stringWithFormat:@"Đã chuyển %lu bản RRS chứa \"%@\" vào thư mục \"%@\".", (unsigned long)moved, kw, folderName]
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ok addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ok animated:YES completion:nil];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)promptRenameFolder:(NSString *)oldName {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Đổi tên thư mục"
                                                                message:oldName
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = oldName;
        tf.clearButtonMode = UITextFieldViewModeAlways;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *newName = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (newName.length == 0 || [newName isEqualToString:oldName] ||
            [newName isEqualToString:kRRSFolderAll] || [newName isEqualToString:kRRSFolderUncategorized]) return;
        NSMutableArray *folders = self.folderStore[@"folders"];
        NSUInteger idx = [folders indexOfObject:oldName];
        if (idx != NSNotFound) {
            if ([folders containsObject:newName]) {
                [folders removeObjectAtIndex:idx];
            } else {
                folders[idx] = newName;
            }
        }
        NSMutableDictionary *mapping = self.folderStore[@"mapping"];
        for (NSString *k in [mapping allKeys]) {
            if ([mapping[k] isEqualToString:oldName]) {
                mapping[k] = newName;
            }
        }
        for (RRSItem *it in self.allItems) {
            if ([it.categoryName isEqualToString:oldName]) it.categoryName = newName;
        }
        if ([self.activeCategory isEqualToString:oldName]) self.activeCategory = newName;
        if ([self.folderStore[@"last_save_folder"] isEqualToString:oldName]) self.folderStore[@"last_save_folder"] = newName;
        [self saveViewStateToStore];
        [self applyFilter];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)confirmDeleteFolder:(NSString *)folderName {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Xoá thư mục phân loại?"
                                                                message:[NSString stringWithFormat:@"Xoá nhãn thư mục \"%@\"?\n(Toàn bộ dữ liệu RRS bên trong được giữ nguyên 100%% và chuyển về Chưa phân loại.)", folderName]
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xoá thư mục" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        NSMutableArray *folders = self.folderStore[@"folders"];
        [folders removeObject:folderName];
        NSMutableDictionary *mapping = self.folderStore[@"mapping"];
        for (NSString *k in [mapping allKeys]) {
            if ([mapping[k] isEqualToString:folderName]) {
                [mapping removeObjectForKey:k];
            }
        }
        for (RRSItem *it in self.allItems) {
            if ([it.categoryName isEqualToString:folderName]) it.categoryName = @"";
        }
        if ([self.activeCategory isEqualToString:folderName]) self.activeCategory = kRRSFolderAll;
        if ([self.folderStore[@"last_save_folder"] isEqualToString:folderName]) self.folderStore[@"last_save_folder"] = @"";
        [self saveViewStateToStore];
        [self applyFilter];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)presentMoveSheetForRRSFolders:(NSArray<NSString *> *)rrsFolders {
    if (rrsFolders.count == 0) return;
    NSArray<NSString *> *folders = self.folderStore[@"folders"] ?: @[];
    NSString *title = (rrsFolders.count == 1) ? @"Chuyển 1 bản RRS vào thư mục" : [NSString stringWithFormat:@"Chuyển %lu bản RRS vào thư mục", (unsigned long)rrsFolders.count];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleActionSheet];

    [sheet addAction:[UIAlertAction actionWithTitle:@"➕ Tạo thư mục mới & chuyển vào" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Tạo thư mục mới" message:@"Nhập tên thư mục đích:" preferredStyle:UIAlertControllerStyleAlert];
        [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"Ví dụ: Kênh Nuôi";
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:@"Tạo & Chuyển" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
            NSString *name = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (name.length == 0 || [name isEqualToString:kRRSFolderAll] || [name isEqualToString:kRRSFolderUncategorized]) return;
            NSMutableArray *fArr = self.folderStore[@"folders"];
            if (![fArr containsObject:name]) [fArr addObject:name];
            [self assignRRSFolders:rrsFolders toCategory:name];
        }]];
        [self presentViewController:ac animated:YES completion:nil];
    }]];

    for (NSString *f in folders) {
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"📁 %@", f] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self assignRRSFolders:rrsFolders toCategory:f];
        }]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"📤 Đưa về Chưa phân loại" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [self assignRRSFolders:rrsFolders toCategory:@""];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)assignRRSFolders:(NSArray<NSString *> *)rrsFolders toCategory:(NSString *)cat {
    NSMutableDictionary *mapping = self.folderStore[@"mapping"];
    NSSet *targetSet = [NSSet setWithArray:rrsFolders];
    for (NSString *rf in rrsFolders) {
        if (cat.length > 0) mapping[rf] = cat;
        else [mapping removeObjectForKey:rf];
    }
    for (RRSItem *it in self.allItems) {
        if ([targetSet containsObject:it.folderName]) {
            it.categoryName = cat ?: @"";
        }
    }
    if (cat.length > 0) {
        self.folderStore[@"last_save_folder"] = cat;
    }
    [self.selectedFolders removeAllObjects];
    [self saveViewStateToStore];
    [self applyFilter];
}

#pragma mark - Sorting, Loading & Filtering

- (void)onToggleSort {
    self.sortNewestFirst = !self.sortNewestFirst;
    self.sortBtn.title = self.sortNewestFirst ? @"Mới ↓" : @"Cũ ↑";
    [self saveViewStateToStore];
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
    self.folderStore = RRSFolderStoreLoad();
    NSArray<NSString *> *folders = self.folderStore[@"folders"] ?: @[];
    NSDictionary<NSString *, NSString *> *mapping = self.folderStore[@"mapping"] ?: @{};
    if (![self.activeCategory isEqualToString:kRRSFolderAll] &&
        ![self.activeCategory isEqualToString:kRRSFolderUncategorized] &&
        ![folders containsObject:self.activeCategory]) {
        self.activeCategory = self.folderStore[@"active_folder"] ?: kRRSFolderAll;
    }
    [self recomputeDateWindowFromStoredMode];

    [self.allItems removeAllObjects];
    NSDictionary *cfg = [FakeInfoBridge readMasterConfigPlist];
    self.activeRRSFolder = [cfg[@"LastRestoreRRS"] isKindOfClass:[NSString class]] ? cfg[@"LastRestoreRRS"] : @"";

    NSString *base = @"/private/var/mobile/Media/XoaInfo";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *dirs = [fm contentsOfDirectoryAtPath:base error:nil] ?: @[];
    NSMutableSet *existingIds = [NSMutableSet set];

    for (NSString *name in dirs) {
        NSString *dirPath = [base stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:dirPath isDirectory:&isDir] || !isDir) continue;
        if (![fm fileExistsAtPath:[dirPath stringByAppendingPathComponent:@"SytemFile"]]) continue;

        [existingIds addObject:name];
        RRSItem *item = [[RRSItem alloc] init];
        item.folderName = name;
        item.createdTs = [name doubleValue];
        item.noteName = name;
        NSString *cat = mapping[name];
        item.categoryName = (cat.length > 0 && [folders containsObject:cat]) ? cat : @"";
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

    // Prune any selection that no longer exists on disk
    NSMutableSet *keptSel = [NSMutableSet set];
    for (NSString *sf in self.selectedFolders) {
        if ([existingIds containsObject:sf]) [keptSel addObject:sf];
    }
    self.selectedFolders = keptSel;

    [self sortAndFilter];
}

- (void)onOpenFilterMenu {
    BOOL hasFilter = (self.customNoteFilter.length > 0 || self.dateFilterLabel.length > 0 || self.searchController.searchBar.text.length > 0);
    NSString *filterState = hasFilter
        ? [NSString stringWithFormat:@"Đang lọc: %@%@",
           self.customNoteFilter.length ? [NSString stringWithFormat:@"Note=\"%@\" ", self.customNoteFilter] : @"",
           self.dateFilterLabel.length ? [NSString stringWithFormat:@"Ngày=%@", self.dateFilterLabel] : @""]
        : @"Bộ lọc được tự động lưu lại cho các lần mở sau";

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Bộ lọc & Thao tác RRS" message:filterState preferredStyle:UIAlertControllerStyleActionSheet];

    if (self.filteredItems.count > 0) {
        BOOL allSelected = (self.selectedFolders.count >= self.filteredItems.count);
        NSString *selTitle = allSelected
            ? @"⬜️ Bỏ chọn tất cả đang hiện"
            : [NSString stringWithFormat:@"☑️ Chọn tất cả đang hiện (%lu)", (unsigned long)self.filteredItems.count];
        [sheet addAction:[UIAlertAction actionWithTitle:selTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            if (allSelected) {
                [self.selectedFolders removeAllObjects];
            } else {
                for (RRSItem *it in self.filteredItems) [self.selectedFolders addObject:it.folderName];
            }
            [self updateActionButtons];
            [self.tableView reloadData];
        }]];
    }

    if (![self.activeCategory isEqualToString:kRRSFolderAll] && ![self.activeCategory isEqualToString:kRRSFolderUncategorized]) {
        NSString *fName = self.activeCategory;
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"📁 Quản lý thư mục \"%@\"", fName] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self presentManageMenuForFolder:fName];
        }]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"📝 Lọc theo Ghi chú" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self onFilterByNote];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📅 Lọc: Hôm nay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        self.dateFilterMode = @"today";
        [self recomputeDateWindowFromStoredMode];
        [self saveViewStateToStore];
        [self applyFilter];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📅 Lọc: 3 ngày gần đây" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        self.dateFilterMode = @"3d";
        [self recomputeDateWindowFromStoredMode];
        [self saveViewStateToStore];
        [self applyFilter];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📅 Lọc: 7 ngày gần đây" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        self.dateFilterMode = @"7d";
        [self recomputeDateWindowFromStoredMode];
        [self saveViewStateToStore];
        [self applyFilter];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📅 Lọc: 30 ngày gần đây" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        self.dateFilterMode = @"30d";
        [self recomputeDateWindowFromStoredMode];
        [self saveViewStateToStore];
        [self applyFilter];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📆 Nhập khoảng ngày (DD/MM/YYYY)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self onFilterCustomDateRange];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"🧹 Xoá tất cả bộ lọc" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        self.customNoteFilter = @"";
        self.dateFilterMode = @"";
        self.filterFromTs = 0;
        self.filterToTs = 0;
        self.dateFilterLabel = nil;
        self.searchController.searchBar.text = @"";
        [self saveViewStateToStore];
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
        if (dFrom || dTo) {
            self.dateFilterMode = @"custom";
            self.dateFilterLabel = [NSString stringWithFormat:@"%@..%@", sFrom.length ? sFrom : @"*", sTo.length ? sTo : @"*"];
        } else {
            self.dateFilterMode = @"";
            self.dateFilterLabel = nil;
        }
        [self saveViewStateToStore];
        [self applyFilter];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)onFilterByNote {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Lọc theo Ghi chú" message:@"Nhập từ khoá ghi chú để lọc (tự động lưu lại cho lần sau):" preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Ví dụ: BKT-1";
        tf.text = self.customNoteFilter ?: @"";
        tf.clearButtonMode = UITextFieldViewModeAlways;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xoá lọc" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        self.customNoteFilter = @"";
        [self saveViewStateToStore];
        [self applyFilter];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Áp dụng" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        self.customNoteFilter = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        [self saveViewStateToStore];
        [self applyFilter];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self saveViewStateToStore];
    [self applyFilter];
}

- (void)applyFilter {
    NSString *sq = [self.searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *nq = self.customNoteFilter ?: @"";

    NSMutableArray *arr = [NSMutableArray array];
    for (RRSItem *it in self.allItems) {
        if ([self.activeCategory isEqualToString:kRRSFolderUncategorized]) {
            if (it.categoryName.length > 0) continue;
        } else if (self.activeCategory.length > 0 && ![self.activeCategory isEqualToString:kRRSFolderAll]) {
            if (![it.categoryName isEqualToString:self.activeCategory]) continue;
        }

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

    BOOL hasExtraFilter = (self.dateFilterLabel.length > 0 || nq.length > 0 || sq.length > 0);
    self.filterBtn.title = hasExtraFilter ? @"Lọc●" : @"Lọc";

    NSString *catTitle = @"Kho RRS";
    if ([self.activeCategory isEqualToString:kRRSFolderUncategorized]) {
        catTitle = @"Chưa phân loại";
    } else if (self.activeCategory.length > 0 && ![self.activeCategory isEqualToString:kRRSFolderAll]) {
        catTitle = self.activeCategory;
    }
    if (hasExtraFilter) {
        self.title = [NSString stringWithFormat:@"%@ (%lu·lọc)", catTitle, (unsigned long)arr.count];
    } else {
        self.title = [NSString stringWithFormat:@"%@ (%lu)", catTitle, (unsigned long)arr.count];
    }

    [self rebuildFolderChips];
    [self updateActionButtons];
    [self.tableView reloadData];
}

- (void)updateActionButtons {
    NSUInteger selCount = self.selectedFolders.count;
    if (selCount <= 1) {
        self.btnRestoreSpring.alpha = 1.0;
        [self.btnRestoreSpring setTitle:@"♻️ RESTORE" forState:UIControlStateNormal];
    } else {
        self.btnRestoreSpring.alpha = 0.45;
        [self.btnRestoreSpring setTitle:[NSString stringWithFormat:@"♻️ (Chọn %lu)", (unsigned long)selCount] forState:UIControlStateNormal];
    }
    if (selCount > 0) {
        [self.btnMoveFolder setTitle:[NSString stringWithFormat:@"📁 Chuyển(%lu)", (unsigned long)selCount] forState:UIControlStateNormal];
        [self.btnDelete setTitle:[NSString stringWithFormat:@"🗑 (%lu)", (unsigned long)selCount] forState:UIControlStateNormal];
    } else {
        [self.btnMoveFolder setTitle:@"📁 Chuyển" forState:UIControlStateNormal];
        [self.btnDelete setTitle:@"🗑 Xoá" forState:UIControlStateNormal];
    }
}

#pragma mark - Actions

- (void)onToggleSelect:(UIButton *)sender {
    NSInteger row = sender.tag;
    if (row < 0 || row >= (NSInteger)self.filteredItems.count) return;
    RRSItem *it = self.filteredItems[row];
    if ([self.selectedFolders containsObject:it.folderName]) {
        [self.selectedFolders removeObject:it.folderName];
    } else {
        [self.selectedFolders addObject:it.folderName];
    }
    [self updateActionButtons];
    [self.tableView reloadData];
}

- (void)onMoveSelectedTapped {
    if (self.selectedFolders.count == 0) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Chưa tích chọn RRS"
                                                                    message:@"Hãy tích vào ô vuông bên phải 1 hoặc nhiều bản RRS (hoặc vuốt trái dòng RRS) để chuyển thư mục."
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    [self presentMoveSheetForRRSFolders:[self.selectedFolders allObjects]];
}

- (void)onRestoreSpringTapped {
    if (self.selectedFolders.count == 0) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Chưa tích chọn RRS" message:@"Hãy tích vào ô vuông bên phải 1 bản RRS rồi bấm RESTORE." preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    if (self.selectedFolders.count > 1) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Đang chọn nhiều bản RRS" message:@"Chỉ tích chọn đúng 1 bản RRS khi muốn Restore máy (chọn nhiều chỉ dùng để Chuyển thư mục hoặc Xoá)." preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"Bỏ chọn hết" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            [self.selectedFolders removeAllObjects];
            [self updateActionButtons];
            [self.tableView reloadData];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    NSString *folder = [self.selectedFolders anyObject];
    void (^executeVaultRestore)(BOOL) = ^(BOOL doRespring) {
        self.btnRestoreSpring.enabled = NO;
        self.btnMoveFolder.enabled = NO;
        self.btnDelete.enabled = NO;
        self.btnRestoreSpring.alpha = 0.6;
        [self.spinner startAnimating];
        [self.btnRestoreSpring setTitle:@"⏳ Đang Restore..." forState:UIControlStateNormal];
        NSString *cmd = [NSString stringWithFormat:@"restore_rrs:%@", folder];
        [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
            [self.spinner stopAnimating];
            self.btnRestoreSpring.enabled = YES;
            self.btnMoveFolder.enabled = YES;
            self.btnDelete.enabled = YES;
            [self updateActionButtons];
            if (error || ![result[@"status"] isEqualToString:@"success"]) {
                UIAlertController *err = [UIAlertController alertControllerWithTitle:@"Lỗi Restore" message:(error.localizedDescription ?: raw) preferredStyle:UIAlertControllerStyleAlert];
                [err addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:err animated:YES completion:nil];
            } else if (doRespring) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                    [FakeInfoBridge performCleanRespring];
                });
            } else {
                [self reloadRRS];
                UIAlertController *ok = [UIAlertController alertControllerWithTitle:@"✅ Restore thành công"
                    message:@"Đã khôi phục xong dữ liệu, Keychain & cấu hình máy. Bạn có thể mở thẳng TikTok / App ngay."
                    preferredStyle:UIAlertControllerStyleAlert];
                [ok addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:ok animated:YES completion:nil];
            }
        }];
    };

    UIAlertController *ask = [UIAlertController alertControllerWithTitle:@"Chọn chế độ Restore"
        message:[NSString stringWithFormat:@"Khôi phục bản RRS: %@", folder]
        preferredStyle:UIAlertControllerStyleAlert];
    [ask addAction:[UIAlertAction actionWithTitle:@"Restore" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        executeVaultRestore(NO);
    }]];
    [ask addAction:[UIAlertAction actionWithTitle:@"Restore + Respring" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        executeVaultRestore(YES);
    }]];
    [ask addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ask animated:YES completion:nil];
}

- (void)deleteFoldersSequentially:(NSArray<NSString *> *)folders index:(NSUInteger)idx {
    if (idx >= folders.count) {
        NSMutableDictionary *mapping = self.folderStore[@"mapping"];
        for (NSString *f in folders) [mapping removeObjectForKey:f];
        [self.selectedFolders removeAllObjects];
        [self saveViewStateToStore];
        [self reloadRRS];
        return;
    }
    NSString *cmd = [NSString stringWithFormat:@"delete_rrs:%@", folders[idx]];
    [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        [self deleteFoldersSequentially:folders index:(idx + 1)];
    }];
}

- (void)onDeleteTapped {
    if (self.selectedFolders.count == 0) return;
    NSArray<NSString *> *targets = [self.selectedFolders allObjects];
    NSString *msg = (targets.count == 1)
        ? [NSString stringWithFormat:@"Xoá vĩnh viễn bản RRS %@?", targets.firstObject]
        : [NSString stringWithFormat:@"Xoá vĩnh viễn %lu bản RRS đã chọn?", (unsigned long)targets.count];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Xoá RRS" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [self deleteFoldersSequentially:targets index:0];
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
    BOOL isSel = [self.selectedFolders containsObject:it.folderName];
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
    BOOL showCatBadge = ([self.activeCategory isEqualToString:kRRSFolderAll] && it.categoryName.length > 0);
    if (showCatBadge) {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"[%@] · %.1f MB · %@", it.categoryName, (double)it.totalBytes / (1024.0 * 1024.0), ipShort.length ? ipShort : it.folderName];
    } else {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%.1f MB · %@", (double)it.totalBytes / (1024.0 * 1024.0), ipShort.length ? ipShort : it.folderName];
    }
    return cell;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath API_AVAILABLE(ios(11.0)) {
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)self.filteredItems.count) return nil;
    RRSItem *it = self.filteredItems[indexPath.row];
    UIContextualAction *moveAct = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                          title:@"📁 Thư mục"
                                                                        handler:^(UIContextualAction *action, UIView *sourceView, void (^completionHandler)(BOOL)) {
        [self presentMoveSheetForRRSFolders:@[it.folderName]];
        completionHandler(YES);
    }];
    moveAct.backgroundColor = [UIColor systemBlueColor];
    UISwipeActionsConfiguration *cfg = [UISwipeActionsConfiguration configurationWithActions:@[moveAct]];
    cfg.performsFirstActionWithFullSwipe = NO;
    return cfg;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    RRSItem *it = self.filteredItems[indexPath.row];
    RRSDetailViewController *vc = [[RRSDetailViewController alloc] init];
    vc.item = it;
    __weak typeof(self) weakSelf = self;
    vc.onChanged = ^{
        [weakSelf reloadRRS];
    };
    [self.navigationController pushViewController:vc animated:YES];
}

@end
