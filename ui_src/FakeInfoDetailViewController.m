#import "FakeInfoDetailViewController.h"
#import "FakeInfoBridge.h"

@interface FakeInfoDetailViewController () <UISearchResultsUpdating>
@property (strong, nonatomic) NSArray<NSDictionary *> *allSections;
@property (strong, nonatomic) NSArray<NSDictionary *> *filteredSections;
@property (strong, nonatomic) UISearchController *searchController;
@end

@implementation FakeInfoDetailViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chi tiết Info Fake";

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Tìm thông số (Serial, IMEI, Model, IP...)";
    self.navigationItem.searchController = self.searchController;
    self.definesPresentationContext = YES;

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(reloadInfo)];
    [self reloadInfo];
}

- (NSString *)stringVal:(id)v {
    if (!v) return @"";
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    if ([v isKindOfClass:[NSArray class]]) return [NSString stringWithFormat:@"[%lu mục]", (unsigned long)[(NSArray *)v count]];
    if ([v isKindOfClass:[NSDictionary class]]) return [NSString stringWithFormat:@"{%lu mục}", (unsigned long)[(NSDictionary *)v count]];
    return [v description];
}

- (void)reloadInfo {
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

    // Các trường fake* khác chưa liệt kê ở trên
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

    self.allSections = sections;
    [self updateSearchResultsForSearchController:self.searchController];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *q = [searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (q.length == 0) {
        self.filteredSections = self.allSections;
    } else {
        NSMutableArray *out = [NSMutableArray array];
        for (NSDictionary *sec in self.allSections) {
            NSMutableArray *rows = [NSMutableArray array];
            for (NSDictionary *r in sec[@"rows"]) {
                if ([r[@"key"] localizedCaseInsensitiveContainsString:q] || [r[@"val"] localizedCaseInsensitiveContainsString:q]) {
                    [rows addObject:r];
                }
            }
            if (rows.count > 0) {
                [out addObject:@{@"title": sec[@"title"], @"rows": rows}];
            }
        }
        self.filteredSections = out;
    }
    [self.tableView reloadData];
}

#pragma mark - TableView

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.filteredSections.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    NSDictionary *sec = self.filteredSections[section];
    NSArray *rows = sec[@"rows"];
    return [NSString stringWithFormat:@"%@ (%lu)", sec[@"title"], (unsigned long)rows.count];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.filteredSections[section][@"rows"] count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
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
    NSDictionary *row = self.filteredSections[indexPath.section][@"rows"][indexPath.row];
    cell.textLabel.text = row[@"key"];
    cell.detailTextLabel.text = [row[@"val"] length] > 0 ? row[@"val"] : @"(trống)";
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *row = self.filteredSections[indexPath.section][@"rows"][indexPath.row];
    NSString *val = row[@"val"] ?: @"";
    [UIPasteboard generalPasteboard].string = val;

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Đã sao chép"
        message:[NSString stringWithFormat:@"%@:\n%@", row[@"key"], val]
        preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:ac animated:YES completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [ac dismissViewControllerAnimated:YES completion:nil];
        });
    }];
}

@end
