#import "FakeInfoDetailViewController.h"
#import "FakeInfoBridge.h"

@interface FakeInfoDetailViewController () <UISearchResultsUpdating>
@property (strong, nonatomic) UISegmentedControl *modeSegment;
@property (strong, nonatomic) UILabel *probeSummaryLabel;
@property (strong, nonatomic) UIActivityIndicatorView *probeSpinner;
@property (strong, nonatomic) NSArray<NSDictionary *> *probeAllSections;
@property (strong, nonatomic) NSArray<NSDictionary *> *probeFilteredSections;
@property (strong, nonatomic) NSArray<NSDictionary *> *probeRawRows;
@property (copy, nonatomic) NSString *probeSummaryText;
@property (strong, nonatomic) NSArray<NSDictionary *> *plistAllSections;
@property (strong, nonatomic) NSArray<NSDictionary *> *plistFilteredSections;
@property (strong, nonatomic) UISearchController *searchController;
@property (strong, nonatomic) UIBarButtonItem *btnCopy;
@end

@implementation FakeInfoDetailViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chi tiết Info Fake";

    self.probeAllSections = @[];
    self.probeFilteredSections = @[];
    self.probeRawRows = @[];
    self.probeSummaryText = @"Đang kiểm tra Hook (CoreDeviceSupport)...";
    self.plistAllSections = @[];
    self.plistFilteredSections = @[];

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Tìm thông số, PASS, FAIL, Serial, IMEI...";
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;

    self.probeSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.probeSpinner.hidesWhenStopped = YES;
    UIBarButtonItem *spinItem = [[UIBarButtonItem alloc] initWithCustomView:self.probeSpinner];
    UIBarButtonItem *refreshBtn = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(reloadAll)];
    self.btnCopy = [[UIBarButtonItem alloc] initWithTitle:@"Copy" style:UIBarButtonItemStylePlain target:self action:@selector(onCopyReport)];
    self.navigationItem.rightBarButtonItems = @[refreshBtn, self.btnCopy, spinItem];

    // Table header: SegmentedControl (Kiểm tra Hook | Toàn bộ Plist) + Summary banner
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 82)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    self.modeSegment = [[UISegmentedControl alloc] initWithItems:@[@"Kiểm tra Hook", @"Toàn bộ Plist"]];
    self.modeSegment.selectedSegmentIndex = 0;
    self.modeSegment.frame = CGRectMake(16, 8, self.view.bounds.size.width - 32, 32);
    self.modeSegment.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.modeSegment addTarget:self action:@selector(onModeChanged) forControlEvents:UIControlEventValueChanged];
    [header addSubview:self.modeSegment];

    self.probeSummaryLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 46, self.view.bounds.size.width - 32, 28)];
    self.probeSummaryLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.probeSummaryLabel.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightSemibold];
    self.probeSummaryLabel.textAlignment = NSTextAlignmentCenter;
    self.probeSummaryLabel.layer.cornerRadius = 8;
    self.probeSummaryLabel.clipsToBounds = YES;
    self.probeSummaryLabel.adjustsFontSizeToFitWidth = YES;
    self.probeSummaryLabel.minimumScaleFactor = 0.75;
    if (@available(iOS 13.0, *)) {
        self.probeSummaryLabel.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        self.probeSummaryLabel.textColor = [UIColor labelColor];
    } else {
        self.probeSummaryLabel.backgroundColor = [UIColor whiteColor];
    }
    self.probeSummaryLabel.text = self.probeSummaryText;
    [header addSubview:self.probeSummaryLabel];

    self.tableView.tableHeaderView = header;
    [self reloadAll];
}

- (void)onModeChanged {
    BOOL isProbe = (self.modeSegment.selectedSegmentIndex == 0);
    self.probeSummaryLabel.hidden = !isProbe;
    UIView *hdr = self.tableView.tableHeaderView;
    if (hdr) {
        CGRect f = hdr.frame;
        f.size.height = isProbe ? 82 : 48;
        hdr.frame = f;
        self.tableView.tableHeaderView = hdr;
    }
    [self updateSearchResultsForSearchController:self.searchController];
}

- (void)reloadAll {
    [self reloadPlistInfo];
    [self runHookProbe];
}

- (void)runHookProbe {
    [self.probeSpinner startAnimating];
    self.probeSummaryLabel.text = @"Đang kiểm tra API vs Plist qua CoreDeviceSupport...";

    [FakeInfoBridge runProbeHelperWithCompletion:^(NSDictionary *result, NSString *raw, NSError *error) {
        [self.probeSpinner stopAnimating];
        if (!result || ![result[@"status"] isEqualToString:@"success"]) {
            NSString *errMsg = error.localizedDescription ?: @"Không chạy được FakeProbeHelper";
            self.probeSummaryText = [NSString stringWithFormat:@"⚠️ Lỗi Probe: %@", errMsg];
            self.probeSummaryLabel.text = self.probeSummaryText;
            self.probeRawRows = @[];
            self.probeAllSections = @[@{
                @"title": @"Lỗi kiểm tra Hook",
                @"rows": @[@{
                    @"api": @"FakeProbeHelper",
                    @"actual": errMsg,
                    @"expected": @"-",
                    @"status": @"FAIL"
                }]
            }];
            [self updateSearchResultsForSearchController:self.searchController];
            return;
        }

        NSInteger pass = [result[@"pass"] integerValue];
        NSInteger fail = [result[@"fail"] integerValue];
        BOOL plistOk = [result[@"plist_ok"] boolValue];
        BOOL dylibLoaded = [result[@"dylib_loaded"] boolValue];
        NSString *dylibErr = [result[@"dylib_error"] isKindOfClass:[NSString class]] ? result[@"dylib_error"] : @"";
        NSString *dylibNote = dylibLoaded ? @"" : [NSString stringWithFormat:@"  |  ⚠️ No Dylib%@", dylibErr.length ? [NSString stringWithFormat:@" (%@)", dylibErr] : @""];

        self.probeSummaryText = [NSString stringWithFormat:@"✅ PASS: %ld  |  ❌ FAIL: %ld  |  Plist: %@%@",
            (long)pass, (long)fail, plistOk ? @"OK" : @"ERR", dylibNote];
        self.probeSummaryLabel.text = self.probeSummaryText;

        NSArray *rows = [result[@"rows"] isKindOfClass:[NSArray class]] ? result[@"rows"] : @[];
        self.probeRawRows = rows;

        NSMutableArray<NSString *> *groupOrder = [NSMutableArray array];
        NSMutableDictionary<NSString *, NSMutableArray *> *groupMap = [NSMutableDictionary dictionary];
        for (NSDictionary *r in rows) {
            NSString *g = [r[@"group"] isKindOfClass:[NSString class]] ? r[@"group"] : @"Khác";
            if (!groupMap[g]) {
                [groupOrder addObject:g];
                groupMap[g] = [NSMutableArray array];
            }
            [groupMap[g] addObject:r];
        }

        NSMutableArray *sections = [NSMutableArray array];
        for (NSString *g in groupOrder) {
            [sections addObject:@{@"title": g, @"rows": groupMap[g]}];
        }
        self.probeAllSections = sections;
        [self updateSearchResultsForSearchController:self.searchController];
    }];
}

- (void)onCopyReport {
    NSMutableString *out = [NSMutableString string];
    if (self.modeSegment.selectedSegmentIndex == 0 && self.probeRawRows.count > 0) {
        [out appendFormat:@"%@\n\n", self.probeSummaryText ?: @""];
        for (NSDictionary *r in self.probeRawRows) {
            [out appendFormat:@"[%@] %@\n  API  : %@\n  Plist: %@\n",
                r[@"status"] ?: @"INFO",
                r[@"api"] ?: @"",
                r[@"actual"] ?: @"(nil)",
                r[@"expected"] ?: @"-"];
        }
    } else {
        for (NSDictionary *sec in self.plistFilteredSections) {
            [out appendFormat:@"=== %@ ===\n", sec[@"title"]];
            for (NSDictionary *r in sec[@"rows"]) {
                [out appendFormat:@"%@: %@\n", r[@"key"], r[@"val"]];
            }
            [out appendString:@"\n"];
        }
    }
    [UIPasteboard generalPasteboard].string = out;
    self.btnCopy.title = @"Đã copy";
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.btnCopy.title = @"Copy";
    });
}

- (NSString *)stringVal:(id)v {
    if (!v) return @"";
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    if ([v isKindOfClass:[NSArray class]]) return [NSString stringWithFormat:@"[%lu mục]", (unsigned long)[(NSArray *)v count]];
    if ([v isKindOfClass:[NSDictionary class]]) return [NSString stringWithFormat:@"{%lu mục}", (unsigned long)[(NSDictionary *)v count]];
    return [v description];
}

- (void)reloadPlistInfo {
    NSDictionary *cfg = [FakeInfoBridge readMasterConfigPlist] ?: @{};
    NSMutableSet *used = [NSMutableSet set];

    NSArray *groups = @[
        @{@"title": @"Thiết bị & Đời máy", @"keys": @[
            @"fakeSaleName", @"fakeModel", @"fakeInterModel", @"fakeName", @"fakeModelPos",
            @"realModel", @"realInterModel", @"realVersionCode"
        ]},
        @{@"title": @"Hệ điều hành & Kernel", @"keys": @[
            @"fakeVersion", @"fakeVersionCode", @"fakeVersionPos", @"fakeDarwin", @"fakeDarwinStr",
            @"fakeCFNetwork", @"fakeAppleWebKit", @"fakeUserAgent", @"fakeBootTimeInterval"
        ]},
        @{@"title": @"Định danh (Serial / IMEI / UDID / MAC)", @"keys": @[
            @"fakeSerial", @"fakeIMEI", @"fakeIMEI2", @"fakeMEID", @"fakeUDID",
            @"fakeECID", @"fakeECIDHEX", @"fakePROIDHEX", @"fakePlatFormUUID", @"fakeSession",
            @"fakeWifiMac", @"fakeBlueMac", @"fakeIOMACADD", @"fakeBSSID", @"fakeSSID"
        ]},
        @{@"title": @"Mạng / IP / Vị trí / Nhà mạng", @"keys": @[
            @"IPReset", @"fakeCarrier", @"fakeCarrierISO", @"fakeCarrierCountry", @"fakeCarrierNetwork",
            @"fakeCarrierAccTech", @"fakeTimeZoneID", @"fakeTimeZone", @"fakeipLat", @"fakeipLong",
            @"fakeIPv4", @"fakeIPv4Mask", @"fakeIPgw", @"fakeIPv6", @"fakeIPawdv6", @"fakeLANClass"
        ]},
        @{@"title": @"Phần cứng / CPU / Màn hình / Pin", @"keys": @[
            @"fakeCPUPlatform", @"fakeCPUCores", @"fakeCPUType", @"fakeCPUSubType",
            @"fakeCPUl2", @"fakeCPUld", @"fakeCPUli", @"fakeMemorySize",
            @"fakeScreenWidth", @"fakeScreenHeigh", @"fakeScreenScale",
            @"fakeBatteryLevel", @"fakeBatteryState"
        ]},
        @{@"title": @"Trạng thái RRS & Hệ thống", @"keys": @[
            @"LastRestoreRRS", @"LastSaveRRS", @"FromModel", @"ToModel", @"FromVersion", @"ToVersion"
        ]}
    ];

    NSMutableArray *sections = [NSMutableArray array];
    for (NSDictionary *g in groups) {
        NSMutableArray *rows = [NSMutableArray array];
        for (NSString *k in g[@"keys"]) {
            [used addObject:k];
            if (cfg[k] != nil) {
                [rows addObject:@{@"key": k, @"val": [self stringVal:cfg[k]]}];
            }
        }
        if (rows.count > 0) {
            [sections addObject:@{@"title": g[@"title"], @"rows": rows}];
        }
    }

    NSMutableArray *otherRows = [NSMutableArray array];
    NSArray *sortedKeys = [[cfg allKeys] sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
    for (NSString *k in sortedKeys) {
        if ([used containsObject:k]) continue;
        if ([k hasPrefix:@"fake"] || [k hasPrefix:@"option"]) {
            [otherRows addObject:@{@"key": k, @"val": [self stringVal:cfg[k]]}];
        }
    }
    if (otherRows.count > 0) {
        [sections addObject:@{@"title": @"Thông số Fake & Tuỳ chọn khác", @"rows": otherRows}];
    }

    self.plistAllSections = sections;
    [self updateSearchResultsForSearchController:self.searchController];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *q = [searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (q.length == 0) {
        self.probeFilteredSections = self.probeAllSections;
        self.plistFilteredSections = self.plistAllSections;
    } else {
        NSMutableArray *pOut = [NSMutableArray array];
        for (NSDictionary *sec in self.probeAllSections) {
            NSMutableArray *rows = [NSMutableArray array];
            for (NSDictionary *r in sec[@"rows"]) {
                if ([r[@"api"] localizedCaseInsensitiveContainsString:q] ||
                    [r[@"actual"] localizedCaseInsensitiveContainsString:q] ||
                    [r[@"expected"] localizedCaseInsensitiveContainsString:q] ||
                    [r[@"status"] localizedCaseInsensitiveContainsString:q]) {
                    [rows addObject:r];
                }
            }
            if (rows.count > 0) [pOut addObject:@{@"title": sec[@"title"], @"rows": rows}];
        }
        self.probeFilteredSections = pOut;

        NSMutableArray *plOut = [NSMutableArray array];
        for (NSDictionary *sec in self.plistAllSections) {
            NSMutableArray *rows = [NSMutableArray array];
            for (NSDictionary *r in sec[@"rows"]) {
                if ([r[@"key"] localizedCaseInsensitiveContainsString:q] || [r[@"val"] localizedCaseInsensitiveContainsString:q]) {
                    [rows addObject:r];
                }
            }
            if (rows.count > 0) [plOut addObject:@{@"title": sec[@"title"], @"rows": rows}];
        }
        self.plistFilteredSections = plOut;
    }
    [self.tableView reloadData];
}

#pragma mark - TableView

- (NSArray<NSDictionary *> *)activeSections {
    return (self.modeSegment.selectedSegmentIndex == 0) ? self.probeFilteredSections : self.plistFilteredSections;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return [self activeSections].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    NSDictionary *sec = [self activeSections][section];
    NSArray *rows = sec[@"rows"];
    return [NSString stringWithFormat:@"%@ (%lu)", sec[@"title"], (unsigned long)rows.count];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [[self activeSections][section][@"rows"] count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BOOL isProbe = (self.modeSegment.selectedSegmentIndex == 0);
    if (isProbe) {
        static NSString *pcid = @"FakeProbeCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:pcid];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:pcid];
            cell.textLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
            cell.detailTextLabel.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightRegular];
            cell.detailTextLabel.numberOfLines = 0;
            if (@available(iOS 13.0, *)) {
                cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
            } else {
                cell.detailTextLabel.textColor = [UIColor darkGrayColor];
            }
        }
        NSDictionary *row = self.probeFilteredSections[indexPath.section][@"rows"][indexPath.row];
        NSString *st = row[@"status"] ?: @"INFO";
        NSString *icon = [st isEqualToString:@"PASS"] ? @"✅" : ([st isEqualToString:@"FAIL"] ? @"❌" : @"ℹ️");
        cell.textLabel.text = [NSString stringWithFormat:@"%@ %@", icon, row[@"api"] ?: @""];
        if ([st isEqualToString:@"PASS"]) {
            cell.textLabel.textColor = [UIColor systemGreenColor];
        } else if ([st isEqualToString:@"FAIL"]) {
            cell.textLabel.textColor = [UIColor systemRedColor];
        } else {
            if (@available(iOS 13.0, *)) cell.textLabel.textColor = [UIColor labelColor];
            else cell.textLabel.textColor = [UIColor darkGrayColor];
        }
        cell.detailTextLabel.text = [NSString stringWithFormat:@"API  : %@\nPlist: %@", row[@"actual"] ?: @"(nil)", row[@"expected"] ?: @"-"];
        return cell;
    }

    static NSString *cid = @"FakeDetailCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
        cell.textLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        cell.detailTextLabel.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
        cell.detailTextLabel.numberOfLines = 0;
        if (@available(iOS 13.0, *)) {
            cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
        } else {
            cell.detailTextLabel.textColor = [UIColor darkGrayColor];
        }
    }
    NSDictionary *row = self.plistFilteredSections[indexPath.section][@"rows"][indexPath.row];
    cell.textLabel.text = row[@"key"];
    cell.detailTextLabel.text = [row[@"val"] length] > 0 ? row[@"val"] : @"(trống)";
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    BOOL isProbe = (self.modeSegment.selectedSegmentIndex == 0);
    NSString *title = @"";
    NSString *val = @"";
    if (isProbe) {
        NSDictionary *row = self.probeFilteredSections[indexPath.section][@"rows"][indexPath.row];
        title = row[@"api"] ?: @"";
        val = [NSString stringWithFormat:@"[%@] %@\nAPI  : %@\nPlist: %@", row[@"status"], title, row[@"actual"], row[@"expected"]];
    } else {
        NSDictionary *row = self.plistFilteredSections[indexPath.section][@"rows"][indexPath.row];
        title = row[@"key"] ?: @"";
        val = row[@"val"] ?: @"";
    }
    [UIPasteboard generalPasteboard].string = val;

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Đã sao chép"
        message:[NSString stringWithFormat:@"%@\n%@", title, val]
        preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:ac animated:YES completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [ac dismissViewControllerAnimated:YES completion:nil];
        });
    }];
}

@end
