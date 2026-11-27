#import "MainViewController.h"
#import "FakeInfoBridge.h"
#import "AppListViewController.h"
#import "RRSListViewController.h"
#import "FakeSettingsViewController.h"
#include <sys/utsname.h>

@interface MainViewController ()
@property (strong, nonatomic) UILabel *ipLabel;
@property (strong, nonatomic) UILabel *deviceInfoLabel;
@property (strong, nonatomic) UIButton *btnAppReset;
@property (strong, nonatomic) UIButton *btnAppRRS;
@property (strong, nonatomic) UIButton *btnVaultRRS;
@property (strong, nonatomic) UIButton *btnSetting;
@property (strong, nonatomic) UITextView *logView;
@property (strong, nonatomic) UIActivityIndicatorView *spinner;
@property (strong, nonatomic) NSArray<UIButton *> *allButtons;
@property (copy, nonatomic) NSString *selectedRRSFolder;
@property (copy, nonatomic) NSString *selectedRRSNote;
@end

@implementation MainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"FakeInfo";
    if (@available(iOS 13.0, *)) {
        self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    } else {
        self.view.backgroundColor = [UIColor colorWithWhite:0.95 alpha:1.0];
    }

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.hidesWhenStopped = YES;
    UIBarButtonItem *spinItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];
    self.navigationItem.rightBarButtonItem = spinItem;

    struct utsname sysInfo;
    uname(&sysInfo);
    NSString *hwModel = [NSString stringWithCString:sysInfo.machine encoding:NSUTF8StringEncoding] ?: @"iPhone";
    NSDictionary *realNames = @{
        @"iPhone12,8": @"SE 2", @"iPhone14,6": @"SE 3",
        @"iPhone12,1": @"11", @"iPhone12,3": @"11 Pro", @"iPhone12,5": @"11 Pro Max",
        @"iPhone13,1": @"12 mini", @"iPhone13,2": @"12", @"iPhone13,3": @"12 Pro", @"iPhone13,4": @"12 Pro Max",
        @"iPhone14,4": @"13 mini", @"iPhone14,5": @"13", @"iPhone14,2": @"13 Pro", @"iPhone14,3": @"13 Pro Max",
        @"iPhone14,7": @"14", @"iPhone14,8": @"14 Plus", @"iPhone15,2": @"14 Pro", @"iPhone15,3": @"14 Pro Max"
    };
    NSString *realSale = realNames[hwModel] ?: hwModel;
    UILabel *leftInfo = [[UILabel alloc] init];
    leftInfo.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
    if (@available(iOS 13.0, *)) {
        leftInfo.textColor = [UIColor secondaryLabelColor];
    } else {
        leftInfo.textColor = [UIColor darkGrayColor];
    }
    leftInfo.text = [NSString stringWithFormat:@"TrollStore · %@ (%@)", realSale, [[UIDevice currentDevice] systemVersion]];
    [leftInfo sizeToFit];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:leftInfo];

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:scroll];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:12],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-20]
    ]];

    // 2. Card Thông số thiết bị & RRS đang chọn
    UIView *devCard = [self makeCard];
    self.deviceInfoLabel = [[UILabel alloc] init];
    self.deviceInfoLabel.numberOfLines = 0;
    self.deviceInfoLabel.font = [UIFont monospacedSystemFontOfSize:12.0 weight:UIFontWeightRegular];
    self.deviceInfoLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [devCard addSubview:self.deviceInfoLabel];
    [self pinLabel:self.deviceInfoLabel inCard:devCard];
    [stack addArrangedSubview:devCard];

    // 3. Hàng nút phụ trợ 2x2: App Reset | App Lưu RRS / Lấy Key | Setting
    self.btnAppReset = [self makeSmallButton:@"📱 App Reset" action:@selector(onOpenAppReset)];
    self.btnAppRRS = [self makeSmallButton:@"📌 App Lưu RRS" action:@selector(onOpenAppRRS)];
    UIButton *btnGetKey = [self makeSmallButton:@"🔑 Lấy Key" action:@selector(onGetKey)];
    self.btnSetting = [self makeSmallButton:@"⚙️ Setting" action:@selector(onOpenSettings)];

    UIStackView *row1 = [[UIStackView alloc] initWithArrangedSubviews:@[self.btnAppReset, self.btnAppRRS]];
    row1.axis = UILayoutConstraintAxisHorizontal;
    row1.distribution = UIStackViewDistributionFillEqually;
    row1.spacing = 10;

    UIStackView *row2 = [[UIStackView alloc] initWithArrangedSubviews:@[btnGetKey, self.btnSetting]];
    row2.axis = UILayoutConstraintAxisHorizontal;
    row2.distribution = UIStackViewDistributionFillEqually;
    row2.spacing = 10;

    [stack addArrangedSubview:row1];
    [stack addArrangedSubview:row2];

    // 4. 3 NÚT CHỦ ĐẠO: RESET DATA | LƯU RRS + RESET DATA | KHO LƯU RRS
    UIButton *btnReset = [self makePrimaryButton:@"🔄 RESET DATA" color:[UIColor systemBlueColor] action:@selector(onResetData)];
    UIButton *btnSaveReset = [self makePrimaryButton:@"💾 LƯU RRS + RESET DATA" color:[UIColor systemIndigoColor] action:@selector(onSaveRRSAndReset)];
    self.btnVaultRRS = [self makePrimaryButton:@"📂 KHO LƯU RRS" color:[UIColor systemGreenColor] action:@selector(onOpenVaultRRS)];

    [stack addArrangedSubview:btnReset];
    [stack addArrangedSubview:btnSaveReset];
    [stack addArrangedSubview:self.btnVaultRRS];

    self.allButtons = @[self.btnAppReset, self.btnAppRRS, btnGetKey, self.btnSetting, btnReset, btnSaveReset, self.btnVaultRRS];

    // 5. Log mini
    self.logView = [[UITextView alloc] init];
    self.logView.editable = NO;
    self.logView.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightRegular];
    self.logView.layer.cornerRadius = 10;
    [self.logView.heightAnchor constraintEqualToConstant:130].active = YES;
    [stack addArrangedSubview:self.logView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshDashboard];
}

- (UIView *)makeCard {
    UIView *v = [[UIView alloc] init];
    if (@available(iOS 13.0, *)) {
        v.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    } else {
        v.backgroundColor = [UIColor whiteColor];
    }
    v.layer.cornerRadius = 12;
    return v;
}

- (void)pinLabel:(UILabel *)lbl inCard:(UIView *)card {
    [NSLayoutConstraint activateConstraints:@[
        [lbl.topAnchor constraintEqualToAnchor:card.topAnchor constant:11],
        [lbl.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:13],
        [lbl.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-13],
        [lbl.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-11]
    ]];
}

- (UIButton *)makeSmallButton:(NSString *)title action:(SEL)sel {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
    if (@available(iOS 13.0, *)) {
        btn.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    } else {
        btn.backgroundColor = [UIColor whiteColor];
    }
    btn.layer.cornerRadius = 10;
    [btn.heightAnchor constraintEqualToConstant:42].active = YES;
    [btn addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UIButton *)makePrimaryButton:(NSString *)title color:(UIColor *)color action:(SEL)sel {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    btn.backgroundColor = color;
    btn.layer.cornerRadius = 12;
    [btn.heightAnchor constraintEqualToConstant:52].active = YES;
    [btn addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)setBusy:(BOOL)busy {
    if (busy) [self.spinner startAnimating];
    else [self.spinner stopAnimating];
    for (UIButton *b in self.allButtons) {
        b.enabled = !busy;
        b.alpha = busy ? 0.6 : 1.0;
    }
}

- (void)appendLog:(NSString *)line {
    NSString *cur = self.logView.text ?: @"";
    self.logView.text = [cur stringByAppendingFormat:@"%@\n", line];
    if (self.logView.text.length > 0) {
        [self.logView scrollRangeToVisible:NSMakeRange(self.logView.text.length - 1, 1)];
    }
}

- (void)refreshDashboard {
    NSDictionary *cfg = [FakeInfoBridge readMasterConfigPlist];
    NSArray *rApps = [cfg[@"ListAppReset"] isKindOfClass:[NSArray class]] ? cfg[@"ListAppReset"] : @[];
    NSArray *retApps = [cfg[@"ListAppRetention"] isKindOfClass:[NSArray class]] ? cfg[@"ListAppRetention"] : @[];
    [self.btnAppReset setTitle:[NSString stringWithFormat:@"📱 App Reset (%lu)", (unsigned long)rApps.count] forState:UIControlStateNormal];
    [self.btnAppRRS setTitle:[NSString stringWithFormat:@"📌 App Lưu RRS (%lu)", (unsigned long)retApps.count] forState:UIControlStateNormal];

    NSArray *rrsDirs = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@"/private/var/mobile/Media/XoaInfo" error:nil] ?: @[];
    NSUInteger rrsCount = 0;
    for (NSString *d in rrsDirs) {
        NSString *sf = [[@"/private/var/mobile/Media/XoaInfo" stringByAppendingPathComponent:d] stringByAppendingPathComponent:@"SytemFile"];
        if ([[NSFileManager defaultManager] fileExistsAtPath:sf]) rrsCount++;
    }
    [self.btnVaultRRS setTitle:[NSString stringWithFormat:@"📂 KHO LƯU RRS (%lu)", (unsigned long)rrsCount] forState:UIControlStateNormal];

    if (!cfg) {
        self.deviceInfoLabel.text = @"Chưa đọc được XoaInfoConfig.plist";
        return;
    }
    BOOL hasKey = ([cfg[@"Packaged"] length] > 0 && [cfg[@"Packaged6"] length] > 0);
    NSString *lastRRS = [cfg[@"LastRestoreRRS"] isKindOfClass:[NSString class]] ? cfg[@"LastRestoreRRS"] : @"";
    NSString *rrsDisplay = @"(Máy mới - Chưa restore RRS)";
    if (lastRRS.length > 0) {
        NSString *ghichuPath = [[@"/private/var/mobile/Media/XoaInfo" stringByAppendingPathComponent:lastRRS] stringByAppendingPathComponent:@"GhiChu"];
        NSString *ghichu = [NSString stringWithContentsOfFile:ghichuPath encoding:NSUTF8StringEncoding error:nil];
        NSString *noteName = @"";
        if (ghichu.length > 0) {
            NSArray *lines = [ghichu componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
            if (lines.count > 0) noteName = [lines[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        }
        rrsDisplay = noteName.length > 0
            ? [NSString stringWithFormat:@"%@ (%@)", noteName, lastRRS]
            : lastRRS;
    }
    self.deviceInfoLabel.text = [NSString stringWithFormat:
        @"Model: %@ (%@) | iOS %@\nCarrier: %@ | IP Reset: %@\nSerial: %@ | IMEI: %@\nĐang chạy RRS: %@\nKey Packaged: %@",
        cfg[@"fakeSaleName"] ?: @"-",
        cfg[@"fakeModel"] ?: @"-",
        cfg[@"fakeVersion"] ?: @"-",
        cfg[@"fakeCarrier"] ?: @"-",
        cfg[@"IPReset"] ?: @"-",
        cfg[@"fakeSerial"] ?: @"-",
        cfg[@"fakeIMEI"] ?: @"-",
        rrsDisplay,
        hasKey ? @"✅ Đã có" : @"❌ Chưa có (Bấm Lấy Key)"
    ];
}

- (void)onGetKey {
    NSString *xoaDir = @"/private/var/mobile/Media/XoaInfo";
    NSString *masterPath = @"/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist";
    NSFileManager *fm = [NSFileManager defaultManager];

    // 1. Kiểm tra thư mục /var/mobile/Media/XoaInfo xem đã có file Key từ PC bắn vào chưa
    NSDictionary *foundKeyDict = nil;
    NSString *foundSource = nil;
    NSArray *files = [fm contentsOfDirectoryAtPath:xoaDir error:nil] ?: @[];
    NSMutableArray *candidates = [NSMutableArray arrayWithObjects:@"device_key.json", @"device_key.plist", @"Packaged.plist", nil];
    for (NSString *fn in files) {
        if (([fn hasSuffix:@".json"] || [fn hasSuffix:@".plist"]) && ![candidates containsObject:fn]) {
            [candidates addObject:fn];
        }
    }

    for (NSString *fn in candidates) {
        NSString *p = [xoaDir stringByAppendingPathComponent:fn];
        if (![fm fileExistsAtPath:p]) continue;
        NSDictionary *d = nil;
        if ([fn hasSuffix:@".json"]) {
            NSData *jd = [NSData dataWithContentsOfFile:p];
            if (jd) {
                id obj = [NSJSONSerialization JSONObjectWithData:jd options:0 error:nil];
                if ([obj isKindOfClass:[NSDictionary class]]) d = obj;
            }
        } else {
            d = [NSDictionary dictionaryWithContentsOfFile:p];
        }
        if ([d[@"Packaged"] length] > 0 && [d[@"Packaged6"] length] > 0) {
            foundKeyDict = d;
            foundSource = fn;
            break;
        }
    }

    NSArray *keyNames = @[@"Packaged", @"Packaged2", @"Packaged3", @"Packaged4", @"Packaged5", @"Packaged6", @"realModel", @"realInterModel", @"realVersionCode"];

    if (foundKeyDict) {
        // Nạp key từ thư mục XoaInfo vào com.ienthach.XoaInfoConfig.plist
        NSMutableDictionary *master = [[FakeInfoBridge readMasterConfigPlist] mutableCopy] ?: [NSMutableDictionary dictionary];
        for (NSString *k in keyNames) {
            if (foundKeyDict[k]) master[k] = foundKeyDict[k];
        }
        NSString *tmpPath = @"/private/var/mobile/Library/Preferences/.tmp_fakeinfo_key.plist";
        NSData *binData = [NSPropertyListSerialization dataWithPropertyList:master format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        if (binData && [binData writeToFile:tmpPath atomically:YES]) {
            NSString *cmd = [NSString stringWithFormat:@"exec:mv \"%@\" \"%@\" && chown 501:501 \"%@\" && chmod 644 \"%@\" && killall -9 cfprefsd", tmpPath, masterPath, masterPath, masterPath];
            [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
                [self refreshDashboard];
                [self appendLog:[NSString stringWithFormat:@"[LẤY KEY OK] Đã nạp Key từ /var/mobile/Media/XoaInfo/%@", foundSource]];
                UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"🔑 Lấy Key thành công"
                    message:[NSString stringWithFormat:@"Đã nạp Key (Packaged..Packaged6) từ file \"%@\" trong thư mục XoaInfo.", foundSource]
                    preferredStyle:UIAlertControllerStyleAlert];
                [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:ac animated:YES completion:nil];
            }];
            return;
        }
    }

    // 2. Nếu thư mục XoaInfo chưa có file Key, kiểm tra trong XoaInfoConfig.plist (lấy từ XoaInfo.app sau Reset Data)
    NSDictionary *curCfg = [FakeInfoBridge readMasterConfigPlist];
    if ([curCfg[@"Packaged"] length] > 0 && [curCfg[@"Packaged6"] length] > 0) {
        NSMutableDictionary *exportDict = [NSMutableDictionary dictionary];
        for (NSString *k in keyNames) {
            if (curCfg[k]) exportDict[k] = curCfg[k];
        }
        NSData *jOut = [NSJSONSerialization dataWithJSONObject:exportDict options:NSJSONWritingPrettyPrinted error:nil];
        NSString *backupPath = [xoaDir stringByAppendingPathComponent:@"device_key.json"];
        if (jOut) [jOut writeToFile:backupPath atomically:YES];
        [self refreshDashboard];
        [self appendLog:@"[LẤY KEY OK] Đã lấy Key từ XoaInfo.app và lưu thành device_key.json"];
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"🔑 Lấy Key thành công"
            message:@"Đã lấy Key từ XoaInfo.app (com.ienthach.XoaInfoConfig.plist) và lưu dự phòng tại:\n/var/mobile/Media/XoaInfo/device_key.json"
            preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }

    // 3. Cả 2 nơi đều chưa có -> báo Không kết nối / Chưa có Key
    [self appendLog:@"[LẤY KEY] Không tìm thấy Packaged trong XoaInfo hoặc XoaInfoConfig.plist"];
    UIAlertController *errAc = [UIAlertController alertControllerWithTitle:@"❌ Không kết nối / Chưa có Key"
        message:@"Không tìm thấy Key (Packaged..Packaged6) trong thư mục /var/mobile/Media/XoaInfo/ cũng như từ XoaInfo.app.\n\nVui lòng chép file key (device_key.json) từ máy tính vào /var/mobile/Media/XoaInfo/ hoặc bấm Reset Data 1 lần trên XoaInfo.app rồi thử lại."
        preferredStyle:UIAlertControllerStyleAlert];
    [errAc addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:errAc animated:YES completion:nil];
}

#pragma mark - Navigation

- (void)onOpenAppReset {
    AppListViewController *vc = [[AppListViewController alloc] initWithMode:AppListModeReset];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)onOpenAppRRS {
    AppListViewController *vc = [[AppListViewController alloc] initWithMode:AppListModeRetention];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)onOpenVaultRRS {
    RRSListViewController *vc = [[RRSListViewController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)onOpenSettings {
    FakeSettingsViewController *vc = [[FakeSettingsViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    [self.navigationController pushViewController:vc animated:YES];
}

#pragma mark - Core Actions

- (void)onCheckIP {
    [self setBusy:YES];
    [FakeInfoBridge runCoreCommand:@"ping" completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        [self setBusy:NO];
        if (result && [result[@"status"] isEqualToString:@"success"]) {
            self.ipLabel.text = [NSString stringWithFormat:@"IP VPN: %@\n%@, %@ (%@)",
                result[@"query"] ?: @"-",
                result[@"city"] ?: @"",
                result[@"countryCode"] ?: @"",
                result[@"isp"] ?: @""];
            [self appendLog:[NSString stringWithFormat:@"[IP] %@ (%@)", result[@"query"] ?: @"-", result[@"isp"] ?: @"-"]];
        } else {
            self.ipLabel.text = [NSString stringWithFormat:@"IP VPN lỗi: %@", error.localizedDescription ?: raw];
            [self appendLog:[NSString stringWithFormat:@"[IP ERR] %@", error.localizedDescription ?: raw]];
        }
    }];
}

- (void)onResetData {
    [self setBusy:YES];
    [self appendLog:@"[RESET DATA] Đang xoá dữ liệu & sinh máy mới..."];
    [FakeInfoBridge runCoreCommand:@"reset_data" completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        [self setBusy:NO];
        [self refreshDashboard];
        if (result && [result[@"status"] isEqualToString:@"success"]) {
            [self appendLog:[NSString stringWithFormat:@"[RESET OK] %@ | iOS %@ | %@", result[@"fakeSaleName"] ?: @"", result[@"fakeVersion"] ?: @"", result[@"fakeSerial"] ?: @""]];
        } else {
            [self appendLog:[NSString stringWithFormat:@"[RESET ERR] %@", error.localizedDescription ?: raw]];
        }
    }];
}

- (void)onSaveRRSAndReset {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Lưu RRS + Reset Data" message:@"Nhập tên ghi chú cho bản RRS này:" preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Ví dụ: US-Acc-01";
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Lưu & Reset" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *note = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (note.length == 0) note = @"FakeInfo-RRS";
        NSString *cmd = [NSString stringWithFormat:@"save_rrs_reset:%@", note];
        [self setBusy:YES];
        [self appendLog:[NSString stringWithFormat:@"[LƯU RRS + RESET] Note=%@...", note]];
        [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
            [self setBusy:NO];
            [self refreshDashboard];
            if (result && [result[@"status"] isEqualToString:@"success"]) {
                self.selectedRRSFolder = result[@"saved_folder"];
                self.selectedRRSNote = note;
                [self refreshDashboard];
                [self appendLog:[NSString stringWithFormat:@"[OK] Folder=%@ Files=%@", result[@"saved_folder"] ?: @"", result[@"total_files"] ?: @0]];
            } else {
                [self appendLog:[NSString stringWithFormat:@"[ERR] %@", error.localizedDescription ?: raw]];
            }
        }];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)onRestoreSpring {
    if (self.selectedRRSFolder.length == 0) {
        [self onOpenVaultRRS];
        return;
    }
    NSString *msg = [NSString stringWithFormat:@"Khôi phục bản \"%@\" (%@) và Respring máy?", self.selectedRRSNote ?: self.selectedRRSFolder, self.selectedRRSFolder];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Restore + Spring" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Chọn bản khác" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self onOpenVaultRRS];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Restore + Spring" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        NSString *cmd = [NSString stringWithFormat:@"restore_rrs_spring:%@", self.selectedRRSFolder];
        [self setBusy:YES];
        [self appendLog:[NSString stringWithFormat:@"[RESTORE + SPRING] %@...", self.selectedRRSFolder]];
        [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
            [self setBusy:NO];
            if (error || ![result[@"status"] isEqualToString:@"success"]) {
                [self appendLog:[NSString stringWithFormat:@"[RESTORE ERR] %@", error.localizedDescription ?: raw]];
            }
        }];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
