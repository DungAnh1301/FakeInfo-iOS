#import "MainViewController.h"
#import "FakeInfoBridge.h"
#import "FakeInfoDetailViewController.h"
#import "AppListViewController.h"
#import "RRSListViewController.h"
#import "FakeSettingsViewController.h"
#include <sys/utsname.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <arpa/inet.h>
#include <dlfcn.h>

static NSString *const kCloudKeySheetURL   = @"https://script.google.com/macros/s/AKfycbwcniJbNdK3T6s5PBXGlYTFDcymnghPXTuyX60zVAEAT5rt3HRhdconJCe54J_CXvHVEg/exec";
static NSString *const kCloudKeySheetToken = @"FI_KEY_2026_9xK7pL2mQ8vR4nW";

@interface MainViewController ()
@property (strong, nonatomic) UILabel *ipLabel;
@property (strong, nonatomic) UIButton *btnCheckIP;
@property (strong, nonatomic) UILabel *deviceInfoLabel;
@property (strong, nonatomic) UILabel *rrsStatusLabel;
@property (strong, nonatomic) UIButton *btnMoreInfo;
@property (strong, nonatomic) UIButton *btnAppReset;
@property (strong, nonatomic) UIButton *btnAppRRS;
@property (strong, nonatomic) UIButton *btnVaultRRS;
@property (strong, nonatomic) UIButton *btnSetting;
@property (strong, nonatomic) UITextView *logView;
@property (strong, nonatomic) UIActivityIndicatorView *spinner;
@property (strong, nonatomic) NSArray<UIButton *> *allButtons;
@property (copy, nonatomic) NSString *selectedRRSFolder;
@property (copy, nonatomic) NSString *selectedRRSNote;
@property (copy, nonatomic) NSString *currentRRSDisplay;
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
    stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:10],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:14],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-14],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-20]
    ]];

    // 1. Thanh IP VPN nhanh + nút Check IP
    UIView *ipCard = [self makeCard];
    self.ipLabel = [[UILabel alloc] init];
    self.ipLabel.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightMedium];
    self.ipLabel.numberOfLines = 2;
    self.ipLabel.text = @"IP VPN: Chưa kiểm tra";
    self.ipLabel.translatesAutoresizingMaskIntoConstraints = NO;

    self.btnCheckIP = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.btnCheckIP setTitle:@"🌐 Check IP" forState:UIControlStateNormal];
    self.btnCheckIP.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    self.btnCheckIP.translatesAutoresizingMaskIntoConstraints = NO;
    [self.btnCheckIP setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.btnCheckIP setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.btnCheckIP addTarget:self action:@selector(onCheckIP) forControlEvents:UIControlEventTouchUpInside];

    [ipCard addSubview:self.ipLabel];
    [ipCard addSubview:self.btnCheckIP];
    [NSLayoutConstraint activateConstraints:@[
        [self.ipLabel.topAnchor constraintEqualToAnchor:ipCard.topAnchor constant:9],
        [self.ipLabel.bottomAnchor constraintEqualToAnchor:ipCard.bottomAnchor constant:-9],
        [self.ipLabel.leadingAnchor constraintEqualToAnchor:ipCard.leadingAnchor constant:12],
        [self.btnCheckIP.leadingAnchor constraintEqualToAnchor:self.ipLabel.trailingAnchor constant:8],
        [self.btnCheckIP.trailingAnchor constraintEqualToAnchor:ipCard.trailingAnchor constant:-12],
        [self.btnCheckIP.centerYAnchor constraintEqualToAnchor:ipCard.centerYAnchor]
    ]];
    [stack addArrangedSubview:ipCard];

    // 2. Card Thông số thiết bị Fake + nút "Xem thêm ›"
    UIView *devCard = [self makeCard];

    UILabel *cardTitle = [[UILabel alloc] init];
    cardTitle.text = @"Thông tin Fake";
    cardTitle.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightBold];
    cardTitle.translatesAutoresizingMaskIntoConstraints = NO;

    self.btnMoreInfo = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.btnMoreInfo setTitle:@"Xem thêm ›" forState:UIControlStateNormal];
    self.btnMoreInfo.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    self.btnMoreInfo.translatesAutoresizingMaskIntoConstraints = NO;
    [self.btnMoreInfo addTarget:self action:@selector(onOpenFullFakeInfo) forControlEvents:UIControlEventTouchUpInside];

    self.rrsStatusLabel = [[UILabel alloc] init];
    self.rrsStatusLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    self.rrsStatusLabel.numberOfLines = 2;
    self.rrsStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;

    self.deviceInfoLabel = [[UILabel alloc] init];
    self.deviceInfoLabel.numberOfLines = 0;
    self.deviceInfoLabel.font = [UIFont monospacedSystemFontOfSize:11.8 weight:UIFontWeightRegular];
    self.deviceInfoLabel.translatesAutoresizingMaskIntoConstraints = NO;

    [devCard addSubview:cardTitle];
    [devCard addSubview:self.btnMoreInfo];
    [devCard addSubview:self.rrsStatusLabel];
    [devCard addSubview:self.deviceInfoLabel];

    [NSLayoutConstraint activateConstraints:@[
        [cardTitle.topAnchor constraintEqualToAnchor:devCard.topAnchor constant:10],
        [cardTitle.leadingAnchor constraintEqualToAnchor:devCard.leadingAnchor constant:12],
        [self.btnMoreInfo.centerYAnchor constraintEqualToAnchor:cardTitle.centerYAnchor],
        [self.btnMoreInfo.trailingAnchor constraintEqualToAnchor:devCard.trailingAnchor constant:-12],

        [self.rrsStatusLabel.topAnchor constraintEqualToAnchor:cardTitle.bottomAnchor constant:6],
        [self.rrsStatusLabel.leadingAnchor constraintEqualToAnchor:devCard.leadingAnchor constant:12],
        [self.rrsStatusLabel.trailingAnchor constraintEqualToAnchor:devCard.trailingAnchor constant:-12],

        [self.deviceInfoLabel.topAnchor constraintEqualToAnchor:self.rrsStatusLabel.bottomAnchor constant:6],
        [self.deviceInfoLabel.leadingAnchor constraintEqualToAnchor:devCard.leadingAnchor constant:12],
        [self.deviceInfoLabel.trailingAnchor constraintEqualToAnchor:devCard.trailingAnchor constant:-12],
        [self.deviceInfoLabel.bottomAnchor constraintEqualToAnchor:devCard.bottomAnchor constant:-10]
    ]];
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

    self.allButtons = @[self.btnCheckIP, self.btnMoreInfo, self.btnAppReset, self.btnAppRRS, btnGetKey, self.btnSetting, btnReset, btnSaveReset, self.btnVaultRRS];

    // 5. Log mini + nút Xoá log
    UIView *logHeader = [[UIView alloc] init];
    UILabel *logTitle = [[UILabel alloc] init];
    logTitle.text = @"Nhật ký hoạt động";
    logTitle.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    if (@available(iOS 13.0, *)) logTitle.textColor = [UIColor secondaryLabelColor];
    logTitle.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *btnClearLog = [UIButton buttonWithType:UIButtonTypeSystem];
    [btnClearLog setTitle:@"Xoá log" forState:UIControlStateNormal];
    btnClearLog.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    btnClearLog.translatesAutoresizingMaskIntoConstraints = NO;
    [btnClearLog addTarget:self action:@selector(onClearLog) forControlEvents:UIControlEventTouchUpInside];

    [logHeader addSubview:logTitle];
    [logHeader addSubview:btnClearLog];
    [NSLayoutConstraint activateConstraints:@[
        [logTitle.leadingAnchor constraintEqualToAnchor:logHeader.leadingAnchor constant:4],
        [logTitle.topAnchor constraintEqualToAnchor:logHeader.topAnchor],
        [logTitle.bottomAnchor constraintEqualToAnchor:logHeader.bottomAnchor],
        [btnClearLog.trailingAnchor constraintEqualToAnchor:logHeader.trailingAnchor constant:-4],
        [btnClearLog.centerYAnchor constraintEqualToAnchor:logTitle.centerYAnchor]
    ]];
    [stack addArrangedSubview:logHeader];

    self.logView = [[UITextView alloc] init];
    self.logView.editable = NO;
    self.logView.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    self.logView.layer.cornerRadius = 10;
    [self.logView.heightAnchor constraintEqualToConstant:115].active = YES;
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
    [btn.heightAnchor constraintEqualToConstant:40].active = YES;
    [btn addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UIButton *)makePrimaryButton:(NSString *)title color:(UIColor *)color action:(SEL)sel {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightBold];
    btn.backgroundColor = color;
    btn.layer.cornerRadius = 12;
    [btn.heightAnchor constraintEqualToConstant:48].active = YES;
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

- (void)onClearLog {
    self.logView.text = @"";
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

    if ([self.ipLabel.text hasPrefix:@"IP VPN: Chưa"] || [self.ipLabel.text hasPrefix:@"🟢 VPN"] || [self.ipLabel.text hasPrefix:@"🔴 VPN"]) {
        BOOL vpn = [self isVPNConnected];
        self.ipLabel.text = vpn ? @"🟢 VPN ON · Bấm Check IP để xem IP" : @"🔴 VPN OFF · Chưa kết nối VPN";
    }

    if (!cfg) {
        self.rrsStatusLabel.text = @"Chưa đọc được XoaInfoConfig.plist";
        self.deviceInfoLabel.text = @"";
        return;
    }
    BOOL hasKey = ([cfg[@"Packaged"] length] > 0 && [cfg[@"Packaged6"] length] > 0);
    NSString *lastRRS = [cfg[@"LastRestoreRRS"] isKindOfClass:[NSString class]] ? cfg[@"LastRestoreRRS"] : @"";
    NSString *rrsDisplay = @"";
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
        self.currentRRSDisplay = rrsDisplay;
        self.rrsStatusLabel.text = [NSString stringWithFormat:@"🟢 Đang chạy RRS: %@", rrsDisplay];
        self.rrsStatusLabel.textColor = [UIColor systemGreenColor];
    } else {
        self.currentRRSDisplay = nil;
        self.rrsStatusLabel.text = @"⚪️ Đang chạy: Máy mới (Chưa restore RRS)";
        if (@available(iOS 13.0, *)) {
            self.rrsStatusLabel.textColor = [UIColor secondaryLabelColor];
        } else {
            self.rrsStatusLabel.textColor = [UIColor darkGrayColor];
        }
    }

    self.deviceInfoLabel.text = [NSString stringWithFormat:
        @"Model: %@ (%@) | iOS %@\nCarrier: %@ | IP Reset: %@\nSerial: %@ | IMEI: %@\nKey Packaged: %@",
        cfg[@"fakeSaleName"] ?: @"-",
        cfg[@"fakeModel"] ?: @"-",
        cfg[@"fakeVersion"] ?: @"-",
        cfg[@"fakeCarrier"] ?: @"-",
        cfg[@"IPReset"] ?: @"-",
        cfg[@"fakeSerial"] ?: @"-",
        cfg[@"fakeIMEI"] ?: @"-",
        hasKey ? @"✅ Đã có" : @"❌ Chưa có (Bấm Lấy Key)"
    ];
}

- (NSString *)realHardwareUDID {
    void *h = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
    if (h) {
        typedef CFTypeRef (*MGCopyAnswerFn)(CFStringRef);
        MGCopyAnswerFn fn = (MGCopyAnswerFn)dlsym(h, "MGCopyAnswer");
        if (fn) {
            CFTypeRef val = fn(CFSTR("UniqueDeviceID"));
            if (val && CFGetTypeID(val) == CFStringGetTypeID()) {
                NSString *udid = [(__bridge_transfer NSString *)val copy];
                if (udid.length > 0) return udid;
            } else if (val) {
                CFRelease(val);
            }
            CFTypeRef ser = fn(CFSTR("SerialNumber"));
            if (ser && CFGetTypeID(ser) == CFStringGetTypeID()) {
                NSString *s = [(__bridge_transfer NSString *)ser copy];
                if (s.length > 0) return s;
            } else if (ser) {
                CFRelease(ser);
            }
        }
    }
    return [[[UIDevice currentDevice] identifierForVendor] UUIDString] ?: @"UNKNOWN-DEVICE";
}

- (void)uploadKeyDictToCloud:(NSDictionary *)keyDict udid:(NSString *)udid completion:(void (^)(NSString *cloudNote))completion {
    struct utsname sysInfo;
    uname(&sysInfo);
    NSString *hwModel = [NSString stringWithCString:sysInfo.machine encoding:NSUTF8StringEncoding] ?: @"iPhone";
    NSDictionary *body = @{
        @"token": kCloudKeySheetToken,
        @"udid": udid ?: @"",
        @"device_name": [[UIDevice currentDevice] name] ?: @"iPhone",
        @"model": hwModel,
        @"ios": [[UIDevice currentDevice] systemVersion] ?: @"",
        @"data": keyDict ?: @{}
    };
    NSData *jsonBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    if (!jsonBody) {
        if (completion) completion(@"Không mã hoá được JSON");
        return;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:kCloudKeySheetURL]];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = jsonBody;
    req.timeoutInterval = 15;

    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSString *msg = @"Chưa đẩy được lên Sheet";
        if (!err && data) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) {
                NSString *st = obj[@"status"] ?: @"";
                if ([st isEqualToString:@"created"] || [st isEqualToString:@"updated"]) {
                    msg = [NSString stringWithFormat:@"☁️ Đã đồng bộ lên Google Sheet (%@)", st];
                } else {
                    msg = [NSString stringWithFormat:@"Sheet báo: %@", obj[@"message"] ?: st];
                }
            }
        } else if (err) {
            msg = [NSString stringWithFormat:@"Lỗi mạng Sheet: %@", err.localizedDescription];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(msg);
        });
    }] resume];
}

- (void)applyKeyDictToMaster:(NSDictionary *)keyDict keyNames:(NSArray *)keyNames completion:(void (^)(BOOL ok))completion {
    NSString *xoaDir = @"/private/var/mobile/Media/XoaInfo";
    NSString *masterPath = @"/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist";
    NSMutableDictionary *exportDict = [NSMutableDictionary dictionary];
    NSMutableDictionary *master = [[FakeInfoBridge readMasterConfigPlist] mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSString *k in keyNames) {
        if (keyDict[k]) {
            master[k] = keyDict[k];
            exportDict[k] = keyDict[k];
        }
    }
    NSData *jOut = [NSJSONSerialization dataWithJSONObject:exportDict options:NSJSONWritingPrettyPrinted error:nil];
    if (jOut) [jOut writeToFile:[xoaDir stringByAppendingPathComponent:@"device_key.json"] atomically:YES];

    NSString *tmpPath = @"/private/var/mobile/Library/Preferences/.tmp_fakeinfo_key.plist";
    NSData *binData = [NSPropertyListSerialization dataWithPropertyList:master format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (binData && [binData writeToFile:tmpPath atomically:YES]) {
        NSString *cmd = [NSString stringWithFormat:@"write_file_mv:%@|%@", tmpPath, masterPath];
        [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
            BOOL ok = (result && [result[@"status"] isEqualToString:@"success"]);
            if (completion) completion(ok);
        }];
    } else {
        if (completion) completion(NO);
    }
}

- (void)onGetKey {
    NSString *xoaDir = @"/private/var/mobile/Media/XoaInfo";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *keyNames = @[@"Packaged", @"Packaged2", @"Packaged3", @"Packaged4", @"Packaged5", @"Packaged6", @"realModel", @"realInterModel", @"realVersionCode"];
    NSString *udid = [self realHardwareUDID];

    // 1. Kiểm tra file Key cục bộ trong /var/mobile/Media/XoaInfo/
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

    // 2. Nếu chưa có file trong XoaInfo, kiểm tra trong XoaInfoConfig.plist hiện tại
    if (!foundKeyDict) {
        NSDictionary *curCfg = [FakeInfoBridge readMasterConfigPlist];
        if ([curCfg[@"Packaged"] length] > 0 && [curCfg[@"Packaged6"] length] > 0) {
            foundKeyDict = curCfg;
            foundSource = @"XoaInfoConfig.plist";
        }
    }

    if (foundKeyDict) {
        NSMutableDictionary *cleanDict = [NSMutableDictionary dictionary];
        for (NSString *k in keyNames) {
            if (foundKeyDict[k]) cleanDict[k] = foundKeyDict[k];
        }
        [self setBusy:YES];
        [self appendLog:[NSString stringWithFormat:@"[LẤY KEY] Đang nạp từ %@ & đẩy lên Sheet (UDID: %@)...", foundSource, udid]];
        [self applyKeyDictToMaster:cleanDict keyNames:keyNames completion:^(BOOL ok) {
            [self uploadKeyDictToCloud:cleanDict udid:udid completion:^(NSString *cloudNote) {
                [self setBusy:NO];
                [self refreshDashboard];
                [self appendLog:[NSString stringWithFormat:@"[LẤY KEY OK] %@ | %@", foundSource, cloudNote]];
                UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"🔑 Lấy Key thành công"
                    message:[NSString stringWithFormat:@"Nguồn: %@\nUDID: %@\n%@", foundSource, udid, cloudNote]
                    preferredStyle:UIAlertControllerStyleAlert];
                [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:ac animated:YES completion:nil];
            }];
        }];
        return;
    }

    // 3. Cục bộ chưa có -> Tự động kiểm tra & tải về từ Google Sheet theo UDID thật
    [self setBusy:YES];
    [self appendLog:[NSString stringWithFormat:@"[CLOUD KEY] Đang kiểm tra UDID %@ trên Google Sheet...", udid]];
    NSString *encUdid = [udid stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]] ?: udid;
    NSString *urlStr = [NSString stringWithFormat:@"%@?token=%@&udid=%@", kCloudKeySheetURL, kCloudKeySheetToken, encUdid];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
    req.timeoutInterval = 15;

    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSDictionary *cloudKey = nil;
        NSString *errMsg = nil;
        if (err) {
            errMsg = err.localizedDescription;
        } else if (data) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]] && [obj[@"status"] isEqualToString:@"found"] && [obj[@"data"] isKindOfClass:[NSDictionary class]]) {
                NSDictionary *d = obj[@"data"];
                if ([d[@"Packaged"] length] > 0 && [d[@"Packaged6"] length] > 0) {
                    cloudKey = d;
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cloudKey) {
                [self applyKeyDictToMaster:cloudKey keyNames:keyNames completion:^(BOOL ok) {
                    [self setBusy:NO];
                    [self refreshDashboard];
                    [self appendLog:[NSString stringWithFormat:@"[CLOUD KEY OK] Đã tải Key từ Google Sheet cho UDID %@", udid]];
                    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"☁️ Tải Key từ Sheet thành công!"
                        message:[NSString stringWithFormat:@"Đã nhận diện máy UDID:\n%@\nvà nạp tự động Packaged..Packaged6 + lưu device_key.json.", udid]
                        preferredStyle:UIAlertControllerStyleAlert];
                    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                    [self presentViewController:ac animated:YES completion:nil];
                }];
            } else {
                [self setBusy:NO];
                [self appendLog:[NSString stringWithFormat:@"[LẤY KEY] Chưa có Key trên máy & chưa có trên Sheet (UDID: %@)", udid]];
                NSString *m = errMsg
                    ? [NSString stringWithFormat:@"Không kết nối được Google Sheet: %@\nUDID máy: %@", errMsg, udid]
                    : [NSString stringWithFormat:@"Chưa tìm thấy Key trên máy và UDID này chưa có trên Google Sheet:\n%@\n\nHãy lấy Key 1 lần đầu (từ XoaInfo.app hoặc device_key.json) rồi bấm Lấy Key để tự lưu lên Sheet.", udid];
                UIAlertController *errAc = [UIAlertController alertControllerWithTitle:@"❌ Chưa có Key" message:m preferredStyle:UIAlertControllerStyleAlert];
                [errAc addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:errAc animated:YES completion:nil];
            }
        });
    }] resume];
}

#pragma mark - Navigation

- (void)onOpenFullFakeInfo {
    FakeInfoDetailViewController *vc = [[FakeInfoDetailViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    [self.navigationController pushViewController:vc animated:YES];
}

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
    self.ipLabel.text = @"IP VPN: Đang kiểm tra...";
    [FakeInfoBridge runCoreCommand:@"ping" completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        [self setBusy:NO];
        if (result && [result[@"status"] isEqualToString:@"success"]) {
            self.ipLabel.text = [NSString stringWithFormat:@"IP VPN: %@\n%@, %@ (%@)",
                result[@"query"] ?: @"-",
                result[@"city"] ?: @"",
                result[@"countryCode"] ?: @"",
                result[@"isp"] ?: @""];
            [self appendLog:[NSString stringWithFormat:@"[IP] %@ · %@, %@ (%@)", result[@"query"] ?: @"-", result[@"city"] ?: @"", result[@"countryCode"] ?: @"", result[@"isp"] ?: @"-"]];
        } else {
            self.ipLabel.text = [NSString stringWithFormat:@"IP VPN lỗi: %@", error.localizedDescription ?: (result[@"message"] ?: raw)];
            [self appendLog:[NSString stringWithFormat:@"[IP ERR] %@", error.localizedDescription ?: raw]];
        }
    }];
}

- (BOOL)isVPNConnected {
    struct ifaddrs *interfaces = NULL;
    BOOL vpnUp = NO;
    if (getifaddrs(&interfaces) == 0) {
        for (struct ifaddrs *ifa = interfaces; ifa != NULL; ifa = ifa->ifa_next) {
            if (!ifa->ifa_name || !ifa->ifa_addr) continue;
            unsigned int flags = ifa->ifa_flags;
            if (!(flags & IFF_UP) || !(flags & IFF_RUNNING)) continue;
            if (strncmp(ifa->ifa_name, "utun", 4) == 0 || strncmp(ifa->ifa_name, "ipsec", 5) == 0 || strncmp(ifa->ifa_name, "ppp", 3) == 0) {
                if (ifa->ifa_addr->sa_family == AF_INET) {
                    char ip[INET_ADDRSTRLEN] = {0};
                    struct sockaddr_in *sin = (struct sockaddr_in *)ifa->ifa_addr;
                    inet_ntop(AF_INET, &sin->sin_addr, ip, sizeof(ip));
                    if (ip[0] && strncmp(ip, "127.", 4) != 0 && strncmp(ip, "169.254.", 8) != 0) {
                        vpnUp = YES;
                        break;
                    }
                }
            }
        }
        freeifaddrs(interfaces);
    }
    return vpnUp;
}

- (BOOL)shouldWarnMissingVPN {
    NSDictionary *cfg = [FakeInfoBridge readMasterConfigPlist];
    id val = cfg[@"optionCheckIP"];
    BOOL checkEnabled = ([val isKindOfClass:[NSString class]] && [[val uppercaseString] isEqualToString:@"YES"]) ||
                        ([val isKindOfClass:[NSNumber class]] && [val boolValue]);
    return checkEnabled && ![self isVPNConnected];
}

- (void)onResetData {
    BOOL missingVPN = [self shouldWarnMissingVPN];
    NSString *title = missingVPN ? @"⚠️ Chưa bật VPN!" : @"Xác nhận Reset Data";
    NSString *msg;
    if (missingVPN) {
        msg = @"Không phát hiện kết nối VPN (utun/ipsec) trong khi đang bật 'Kiểm tra IP VPN'.\nBạn nên bật VPN trước khi Reset Data để tránh lộ IP thật!";
    } else if (self.currentRRSDisplay.length > 0) {
        msg = [NSString stringWithFormat:@"Máy đang chạy RRS \"%@\".\nReset Data sẽ XOÁ dữ liệu các app đã chọn mà KHÔNG lưu RRS mới. Bạn chắc chắn muốn tiếp tục?", self.currentRRSDisplay];
    } else {
        msg = @"Xoá sạch dữ liệu các app đã chọn và sinh máy fake mới theo IP VPN hiện tại?";
    }
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:(missingVPN ? @"Vẫn Reset" : @"Reset Data") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [self executeResetDataNow];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)executeResetDataNow {
    [self setBusy:YES];
    [self appendLog:@"[RESET DATA] Đang xoá dữ liệu & sinh máy mới..."];
    [FakeInfoBridge runCoreCommand:@"reset_data" completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        [self setBusy:NO];
        [self refreshDashboard];
        if (result && [result[@"status"] isEqualToString:@"success"]) {
            [self appendLog:[NSString stringWithFormat:@"[RESET OK] %@ | iOS %@ | %@ | IP:%@", result[@"fakeSaleName"] ?: @"", result[@"fakeVersion"] ?: @"", result[@"fakeSerial"] ?: @"", result[@"IPReset"] ?: @"-"]];
        } else {
            [self appendLog:[NSString stringWithFormat:@"[RESET ERR] %@", error.localizedDescription ?: raw]];
        }
    }];
}

- (void)onSaveRRSAndReset {
    NSString *lastNote = [[NSUserDefaults standardUserDefaults] stringForKey:@"FakeInfo_LastRRSNote"] ?: @"";
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Lưu RRS + Reset Data" message:@"Nhập tên ghi chú cho bản RRS này:" preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Ví dụ: US-132";
        tf.text = lastNote;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Lưu & Reset" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *note = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (note.length == 0) note = @"FakeInfo-RRS";
        [[NSUserDefaults standardUserDefaults] setObject:note forKey:@"FakeInfo_LastRRSNote"];
        [[NSUserDefaults standardUserDefaults] synchronize];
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
