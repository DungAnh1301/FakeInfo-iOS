#import "FakeSettingsViewController.h"
#import "FakeInfoBridge.h"

@interface FakeSettingsViewController ()
@property (strong, nonatomic) NSArray<NSDictionary *> *toggleItems;
@property (strong, nonatomic) NSMutableDictionary *workingCfg;
@end

@implementation FakeSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Cài đặt Fake";
    self.toggleItems = @[
        @{@"key": @"optionFakeModel", @"title": @"Fake Model (Đời máy)"},
        @{@"key": @"optionFakeVersion", @"title": @"Fake iOS Version"},
        @{@"key": @"optionFakeName", @"title": @"Fake Device Name"},
        @{@"key": @"optionFakeCarrier", @"title": @"Fake Carrier (Nhà mạng)"},
        @{@"key": @"optionFakeTimeZone", @"title": @"Fake TimeZone"},
        @{@"key": @"optionFakeLocation", @"title": @"Fake GPS Location"},
        @{@"key": @"optionFakeLanguage", @"title": @"Fake Language"},
        @{@"key": @"optionFakeLocale", @"title": @"Fake Locale"},
        @{@"key": @"optionFakeECID", @"title": @"Fake ECID"},
        @{@"key": @"optionBlockWebGL", @"title": @"Block WebGL Fingerprint"},
        @{@"key": @"optionSerialSystem", @"title": @"Fake Serial System"},
        @{@"key": @"optionVPNProxy", @"title": @"VPN Proxy Mode"},
        @{@"key": @"optionTrollFake", @"title": @"TrollStore Fake Mode"}
    ];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(onSave)];
    [self loadConfig];
}

- (void)loadConfig {
    NSDictionary *cfg = [FakeInfoBridge readMasterConfigPlist];
    self.workingCfg = cfg ? [cfg mutableCopy] : [NSMutableDictionary dictionary];
    [self.tableView reloadData];
}

- (void)onSave {
    NSString *tmpPath = @"/private/var/mobile/Library/Preferences/.tmp_fakeinfo_cfg.plist";
    NSString *dstPath = @"/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist";
    NSError *err = nil;
    NSData *binData = [NSPropertyListSerialization dataWithPropertyList:self.workingCfg format:NSPropertyListBinaryFormat_v1_0 options:0 error:&err];
    if (!binData) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Lỗi" message:err.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    [binData writeToFile:tmpPath atomically:YES];
    NSString *cmd = [NSString stringWithFormat:@"exec:mv \"%@\" \"%@\" && chown 501:501 \"%@\" && chmod 644 \"%@\" && killall -9 cfprefsd", tmpPath, dstPath, dstPath, dstPath];
    [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Cài đặt Fake" message:@"Đã lưu cấu hình vào XoaInfoConfig.plist và làm mới cfprefsd." preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
    }];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.toggleItems.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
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

- (void)onToggle:(UISwitch *)sw {
    NSString *key = self.toggleItems[sw.tag][@"key"];
    self.workingCfg[key] = sw.isOn ? @"YES" : @"NO";
}

@end
