#import "FakeSettingsViewController.h"
#import "FakeInfoBridge.h"

@interface FakeSettingsViewController ()
@property (strong, nonatomic) NSArray<NSDictionary *> *modelList;
@property (strong, nonatomic) NSArray<NSDictionary *> *versionList;
@property (strong, nonatomic) NSArray<NSDictionary *> *toggleItems;
@property (strong, nonatomic) NSMutableDictionary *workingCfg;
@end

@implementation FakeSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Cài đặt & Bộ lọc";

    self.modelList = @[
        @{@"pos": @30, @"name": @"iPhone SE (2nd)"},
        @{@"pos": @31, @"name": @"iPhone 11"},
        @{@"pos": @32, @"name": @"iPhone 11 Pro"},
        @{@"pos": @33, @"name": @"iPhone 11 Pro Max"},
        @{@"pos": @34, @"name": @"iPhone SE (3rd)"},
        @{@"pos": @35, @"name": @"iPhone 12 mini"},
        @{@"pos": @36, @"name": @"iPhone 12"},
        @{@"pos": @37, @"name": @"iPhone 12 Pro"},
        @{@"pos": @38, @"name": @"iPhone 12 Pro Max"},
        @{@"pos": @39, @"name": @"iPhone 13 mini"},
        @{@"pos": @40, @"name": @"iPhone 13"},
        @{@"pos": @41, @"name": @"iPhone 13 Pro"},
        @{@"pos": @42, @"name": @"iPhone 13 Pro Max"},
        @{@"pos": @43, @"name": @"iPhone 14"},
        @{@"pos": @44, @"name": @"iPhone 14 Plus"},
        @{@"pos": @45, @"name": @"iPhone 14 Pro"},
        @{@"pos": @46, @"name": @"iPhone 14 Pro Max"},
        @{@"pos": @47, @"name": @"iPhone 15"},
        @{@"pos": @48, @"name": @"iPhone 15 Plus"},
        @{@"pos": @49, @"name": @"iPhone 15 Pro"},
        @{@"pos": @50, @"name": @"iPhone 15 Pro Max"},
        @{@"pos": @51, @"name": @"iPhone 16"},
        @{@"pos": @52, @"name": @"iPhone 16 Plus"},
        @{@"pos": @53, @"name": @"iPhone 16 Pro"},
        @{@"pos": @54, @"name": @"iPhone 16 Pro Max"}
    ];

    self.versionList = @[
        @{@"pos": @103, @"name": @"15.5"}, @{@"pos": @104, @"name": @"15.6"}, @{@"pos": @105, @"name": @"15.6.1"},
        @{@"pos": @110, @"name": @"16.0"}, @{@"pos": @111, @"name": @"16.0.2"}, @{@"pos": @112, @"name": @"16.1"}, @{@"pos": @114, @"name": @"16.2"},
        @{@"pos": @116, @"name": @"16.3"}, @{@"pos": @118, @"name": @"16.4"}, @{@"pos": @123, @"name": @"16.5"},
        @{@"pos": @124, @"name": @"16.5.1"}, @{@"pos": @125, @"name": @"16.6"}, @{@"pos": @126, @"name": @"16.6.1"},
        @{@"pos": @127, @"name": @"17.0"}, @{@"pos": @128, @"name": @"17.0.1"}, @{@"pos": @129, @"name": @"17.1"},
        @{@"pos": @130, @"name": @"17.1.1"}, @{@"pos": @131, @"name": @"17.1.2"}, @{@"pos": @132, @"name": @"17.2"},
        @{@"pos": @133, @"name": @"17.3"}, @{@"pos": @134, @"name": @"17.3.1"}, @{@"pos": @135, @"name": @"17.4"},
        @{@"pos": @136, @"name": @"17.4.1"}, @{@"pos": @137, @"name": @"17.5"}, @{@"pos": @138, @"name": @"17.5.1"},
        @{@"pos": @139, @"name": @"17.6"}, @{@"pos": @140, @"name": @"17.6.1"}, @{@"pos": @141, @"name": @"17.7"},
        @{@"pos": @142, @"name": @"17.7.1"}, @{@"pos": @143, @"name": @"17.7.2"},
        @{@"pos": @144, @"name": @"18.0"}, @{@"pos": @145, @"name": @"18.0.1"}, @{@"pos": @146, @"name": @"18.1"},
        @{@"pos": @147, @"name": @"18.1.1"}, @{@"pos": @148, @"name": @"18.2"}, @{@"pos": @149, @"name": @"18.2.1"},
        @{@"pos": @150, @"name": @"18.3"}, @{@"pos": @151, @"name": @"18.3.1"}, @{@"pos": @152, @"name": @"18.3.2"},
        @{@"pos": @153, @"name": @"18.4"}, @{@"pos": @154, @"name": @"18.4.1"}, @{@"pos": @155, @"name": @"18.5"},
        @{@"pos": @156, @"name": @"18.6"}
    ];

    self.toggleItems = @[
        @{@"key": @"optionCheckIP", @"title": @"Kiểm tra IP VPN trước khi Reset"},
        @{@"key": @"optionFakeModel", @"title": @"Fake Model (Đời máy)"},
        @{@"key": @"optionFakeVersion", @"title": @"Fake iOS Version"},
        @{@"key": @"optionFakeName", @"title": @"Fake Device Name"},
        @{@"key": @"optionFakeCarrier", @"title": @"Fake Carrier (Nhà mạng)"},
        @{@"key": @"optionRandomCarrier", @"title": @"Random Carrier theo quốc gia"},
        @{@"key": @"optionFakeTimeZone", @"title": @"Đổi Múi giờ máy (TimeZone theo VPN)"},
        @{@"key": @"optionFakeLocation", @"title": @"Fake GPS Location"},
        @{@"key": @"optionFakeLanguage", @"title": @"Đổi Ngôn ngữ máy (theo VPN)"},
        @{@"key": @"optionFakeLocale", @"title": @"Đổi Region máy (theo VPN)"},
        @{@"key": @"optionFakeScreenSize", @"title": @"Fake Screen Size (Ảo hóa App/JS, giữ UI máy thật)"},
        @{@"key": @"optionFakeFullScreen", @"title": @"Fake Full Screen"},
        @{@"key": @"optionFakeMotion", @"title": @"Fake Motion Sensors"},
        @{@"key": @"optionFakeECID", @"title": @"Fake ECID"},
        @{@"key": @"optionSerial", @"title": @"Fake Serial"},
        @{@"key": @"optionSerialSystem", @"title": @"Fake Serial System"},
        @{@"key": @"optionBlockWebGL", @"title": @"Block WebGL Fingerprint"},
        @{@"key": @"optionVPNProxy", @"title": @"VPN Proxy Mode"},
        @{@"key": @"optionTrollFake", @"title": @"TrollStore Fake Mode"}
    ];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(onSave)];
    [self loadConfig];
}

- (void)loadConfig {
    NSDictionary *cfg = [FakeInfoBridge readMasterConfigPlist];
    self.workingCfg = cfg ? [cfg mutableCopy] : [NSMutableDictionary dictionary];
    if (!self.workingCfg[@"FromModel"]) self.workingCfg[@"FromModel"] = @30;
    if (!self.workingCfg[@"ToModel"]) self.workingCfg[@"ToModel"] = @54;
    if (!self.workingCfg[@"FromVersion"]) self.workingCfg[@"FromVersion"] = @123;
    if (!self.workingCfg[@"ToVersion"]) self.workingCfg[@"ToVersion"] = @150;
    if ([[NSFileManager defaultManager] fileExistsAtPath:@"/private/var/mobile/Media/DelInfo/user_screen_enabled.flag"]) {
        self.workingCfg[@"optionFakeScreenSize"] = @"YES";
    } else {
        self.workingCfg[@"optionFakeScreenSize"] = @"NO";
    }
    [self.tableView reloadData];
}

- (NSString *)nameForPos:(NSNumber *)pos inList:(NSArray<NSDictionary *> *)list {
    NSInteger target = pos ? [pos integerValue] : -1;
    for (NSDictionary *item in list) {
        if ([item[@"pos"] integerValue] == target) return item[@"name"];
    }
    return [NSString stringWithFormat:@"pos %ld", (long)target];
}

- (void)saveConfigSilently:(BOOL)silent {
    NSString *tmpPath = @"/private/var/mobile/Library/Preferences/.tmp_fakeinfo_cfg.plist";
    NSString *dstPath = @"/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist";
    NSError *err = nil;
    NSData *binData = [NSPropertyListSerialization dataWithPropertyList:self.workingCfg format:NSPropertyListBinaryFormat_v1_0 options:0 error:&err];
    if (!binData) {
        if (!silent) {
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Lỗi" message:err.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
        }
        return;
    }
    [binData writeToFile:tmpPath atomically:YES];
    NSString *cmd = [NSString stringWithFormat:@"write_file_mv:%@|%@", tmpPath, dstPath];
    [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        if (silent) return;
        BOOL ok = (result && [result[@"status"] isEqualToString:@"success"]);
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:(ok ? @"Cài đặt & Bộ lọc" : @"Lỗi lưu cài đặt")
            message:(ok ? @"Đã lưu và áp dụng ngay cấu hình vào các app đang quản lý." : (error.localizedDescription ?: raw))
            preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
    }];
}

- (void)onSave {
    [self saveConfigSilently:NO];
}

#pragma mark - TableView

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"Bộ lọc Đời máy (Random trong khoảng)";
    if (section == 1) return @"Bộ lọc Phiên bản iOS (Random trong khoảng)";
    return @"Tuỳ chọn Fake";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 2) {
        return @"Không nên bật trên SE 2 vì WebKit XPC vẫn báo kích thước thật. Khi tắt Fake Screen Size, bộ sinh cấu hình tự động chọn model khớp tỷ lệ màn hình vật lý của máy.";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0 || section == 1) return 2;
    return self.toggleItems.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0 || indexPath.section == 1) {
        static NSString *rid = @"RangeCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:rid];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:rid];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        if (indexPath.section == 0) {
            BOOL isFrom = (indexPath.row == 0);
            cell.textLabel.text = isFrom ? @"Từ đời máy" : @"Đến đời máy";
            NSNumber *pos = self.workingCfg[isFrom ? @"FromModel" : @"ToModel"];
            cell.detailTextLabel.text = [self nameForPos:pos inList:self.modelList];
        } else {
            BOOL isFrom = (indexPath.row == 0);
            cell.textLabel.text = isFrom ? @"Từ phiên bản iOS" : @"Đến phiên bản iOS";
            NSNumber *pos = self.workingCfg[isFrom ? @"FromVersion" : @"ToVersion"];
            cell.detailTextLabel.text = [self nameForPos:pos inList:self.versionList];
        }
        return cell;
    }

    static NSString *cid = @"SetCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    NSDictionary *item = self.toggleItems[indexPath.row];
    NSString *key = item[@"key"];
    cell.textLabel.text = item[@"title"];

    UISwitch *sw = [[UISwitch alloc] init];
    id val = self.workingCfg[key];
    BOOL isOn = ([val isKindOfClass:[NSString class]] && [[val uppercaseString] isEqualToString:@"YES"]) || ([val isKindOfClass:[NSNumber class]] && [val boolValue]);
    sw.on = isOn;
    sw.tag = indexPath.row;
    [sw addTarget:self action:@selector(onToggle:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 0 && indexPath.section != 1) return;

    NSArray<NSDictionary *> *list = (indexPath.section == 0) ? self.modelList : self.versionList;
    NSString *key = (indexPath.section == 0) ? (indexPath.row == 0 ? @"FromModel" : @"ToModel") : (indexPath.row == 0 ? @"FromVersion" : @"ToVersion");
    NSString *title = (indexPath.section == 0) ? (indexPath.row == 0 ? @"Chọn Từ đời máy" : @"Chọn Đến đời máy") : (indexPath.row == 0 ? @"Chọn Từ iOS" : @"Chọn Đến iOS");

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *item in list) {
        [sheet addAction:[UIAlertAction actionWithTitle:item[@"name"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            self.workingCfg[key] = item[@"pos"];
            [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
            [self saveConfigSilently:YES];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)onToggle:(UISwitch *)sw {
    NSString *key = self.toggleItems[sw.tag][@"key"];
    NSString *onFlagPath = @"/private/var/mobile/Media/DelInfo/user_screen_enabled.flag";
    NSString *offFlagPath = @"/private/var/mobile/Media/DelInfo/user_screen_disabled.flag";
    if ([key isEqualToString:@"optionFakeScreenSize"]) {
        if (!sw.isOn) {
            [[NSFileManager defaultManager] removeItemAtPath:onFlagPath error:nil];
            [[NSFileManager defaultManager] createDirectoryAtPath:@"/private/var/mobile/Media/DelInfo" withIntermediateDirectories:YES attributes:nil error:nil];
            [@"1" writeToFile:offFlagPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
            self.workingCfg[key] = @"NO";
            [self saveConfigSilently:YES];
        } else {
            UIAlertController *warn = [UIAlertController alertControllerWithTitle:@"Cảnh báo Fake Screen Size"
                message:@"Không nên bật trên SE 2 vì WebKit XPC vẫn báo kích thước thật."
                preferredStyle:UIAlertControllerStyleAlert];
            [warn addAction:[UIAlertAction actionWithTitle:@"Giữ TẮT" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
                [sw setOn:NO animated:YES];
                self.workingCfg[key] = @"NO";
            }]];
            [warn addAction:[UIAlertAction actionWithTitle:@"Vẫn bật" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
                [[NSFileManager defaultManager] removeItemAtPath:offFlagPath error:nil];
                [[NSFileManager defaultManager] createDirectoryAtPath:@"/private/var/mobile/Media/DelInfo" withIntermediateDirectories:YES attributes:nil error:nil];
                [@"1" writeToFile:onFlagPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
                self.workingCfg[key] = @"YES";
                [self saveConfigSilently:YES];
            }]];
            [self presentViewController:warn animated:YES completion:nil];
        }
        return;
    }
    self.workingCfg[key] = sw.isOn ? @"YES" : @"NO";
    [self saveConfigSilently:YES];
}

@end
