#import "MainViewController.h"
#import "FakeInfoBridge.h"
#import "FakeInfoDetailViewController.h"
#import "AppListViewController.h"
#import "RRSListViewController.h"
#import "RRSFolderStore.h"
#import "FakeSettingsViewController.h"
#include <sys/utsname.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <arpa/inet.h>
#include <dlfcn.h>

static NSString *const kCloudKeySheetURL   = @"https://script.google.com/macros/s/AKfycbwcniJbNdK3T6s5PBXGlYTFDcymnghPXTuyX60zVAEAT5rt3HRhdconJCe54J_CXvHVEg/exec";
static NSString *const kCloudKeySheetToken = @"FI_KEY_2026_9xK7pL2mQ8vR4nW";

@interface MainViewController ()
@property (strong, nonatomic) UIView *vpnDot;
@property (strong, nonatomic) UILabel *ipLabel;
@property (strong, nonatomic) UIButton *btnCheckIP;
@property (strong, nonatomic) UILabel *hookBadgeLabel;
@property (strong, nonatomic) UILabel *rrsStatusLabel;
@property (strong, nonatomic) UILabel *infoModelLabel;
@property (strong, nonatomic) UILabel *infoCarrierLabel;
@property (strong, nonatomic) UILabel *infoSerialLabel;
@property (strong, nonatomic) UILabel *infoImeiLabel;
@property (strong, nonatomic) UIButton *btnMoreInfo;
@property (strong, nonatomic) UIButton *btnAppReset;
@property (strong, nonatomic) UIButton *btnAppRRS;
@property (strong, nonatomic) UIButton *btnVaultRRS;
@property (strong, nonatomic) UILabel *vaultCountLabel;
@property (strong, nonatomic) UIBarButtonItem *settingBarBtn;
@property (strong, nonatomic) UIButton *btnCopyLog;
@property (strong, nonatomic) UITextView *logView;
@property (strong, nonatomic) UIActivityIndicatorView *spinner;
@property (strong, nonatomic) NSArray<UIButton *> *allButtons;
@property (copy, nonatomic) NSString *selectedRRSFolder;
@property (copy, nonatomic) NSString *selectedRRSNote;
@property (copy, nonatomic) NSString *currentRRSDisplay;
@property (copy, nonatomic) NSString *lastHealthAlertSig;
@property (assign, nonatomic) BOOL hasShownKeyWarningPopup;
@property (copy, nonatomic) NSString *containerHealthWarning;
@end

@implementation MainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"FakeInfo";

    // Custom Nav Bar TitleView: Logo FakeInfo (AppIcon) + "FakeInfo"
    UIImage *logoImg = [UIImage imageNamed:@"AppIcon60x60"];
    if (!logoImg) {
        NSString *p3 = [[NSBundle mainBundle] pathForResource:@"AppIcon60x60@3x" ofType:@"png"];
        NSString *p2 = [[NSBundle mainBundle] pathForResource:@"AppIcon60x60@2x" ofType:@"png"];
        if (p3) logoImg = [UIImage imageWithContentsOfFile:p3];
        else if (p2) logoImg = [UIImage imageWithContentsOfFile:p2];
    }
    if (!logoImg) {
        if (@available(iOS 13.0, *)) {
            logoImg = [UIImage systemImageNamed:@"shield.lefthalf.filled"];
        }
    }
    UIImageView *logoView = [[UIImageView alloc] initWithImage:logoImg];
    logoView.contentMode = UIViewContentModeScaleAspectFill;
    logoView.layer.cornerRadius = 6;
    logoView.clipsToBounds = YES;
    logoView.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [logoView.widthAnchor constraintEqualToConstant:24],
        [logoView.heightAnchor constraintEqualToConstant:24]
    ]];

    UILabel *brandLabel = [[UILabel alloc] init];
    brandLabel.text = @"FakeInfo";
    brandLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightBold];
    if (@available(iOS 13.0, *)) {
        brandLabel.textColor = [UIColor labelColor];
    }

    UIStackView *titleStack = [[UIStackView alloc] initWithArrangedSubviews:@[logoView, brandLabel]];
    titleStack.axis = UILayoutConstraintAxisHorizontal;
    titleStack.alignment = UIStackViewAlignmentCenter;
    titleStack.spacing = 6;
    self.navigationItem.titleView = titleStack;
    if (@available(iOS 13.0, *)) {
        self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    } else {
        self.view.backgroundColor = [UIColor colorWithWhite:0.95 alpha:1.0];
    }

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.hidesWhenStopped = YES;
    UIBarButtonItem *spinItem = [[UIBarButtonItem alloc] initWithCustomView:self.spinner];

    if (@available(iOS 13.0, *)) {
        UIImage *gearImg = [UIImage systemImageNamed:@"gearshape"];
        self.settingBarBtn = [[UIBarButtonItem alloc] initWithImage:gearImg style:UIBarButtonItemStylePlain target:self action:@selector(onOpenSettings)];
    } else {
        self.settingBarBtn = [[UIBarButtonItem alloc] initWithTitle:@"Cài đặt" style:UIBarButtonItemStylePlain target:self action:@selector(onOpenSettings)];
    }
    self.navigationItem.rightBarButtonItems = @[self.settingBarBtn, spinItem];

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
    leftInfo.text = [NSString stringWithFormat:@"%@ · %@", realSale, [[UIDevice currentDevice] systemVersion]];
    [leftInfo sizeToFit];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:leftInfo];

    // Full-screen Auto Layout: compact top controls + auto-expanding log console
    UIStackView *topStack = [[UIStackView alloc] init];
    topStack.axis = UILayoutConstraintAxisVertical;
    topStack.spacing = 7;
    topStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:topStack];

    // 1. Thanh IP VPN gọn + nút Check IP
    UIView *ipCard = [self makeCard];
    self.vpnDot = [[UIView alloc] init];
    self.vpnDot.layer.cornerRadius = 4;
    self.vpnDot.backgroundColor = [UIColor systemGrayColor];
    self.vpnDot.translatesAutoresizingMaskIntoConstraints = NO;

    self.ipLabel = [[UILabel alloc] init];
    self.ipLabel.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightMedium];
    self.ipLabel.numberOfLines = 2;
    self.ipLabel.text = @"IP VPN: Chưa kiểm tra";
    self.ipLabel.translatesAutoresizingMaskIntoConstraints = NO;

    self.btnCheckIP = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.btnCheckIP setTitle:@"Check IP" forState:UIControlStateNormal];
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightSemibold];
        [self.btnCheckIP setImage:[UIImage systemImageNamed:@"globe" withConfiguration:cfg] forState:UIControlStateNormal];
        self.btnCheckIP.imageEdgeInsets = UIEdgeInsetsMake(0, -3, 0, 3);
    }
    self.btnCheckIP.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    self.btnCheckIP.translatesAutoresizingMaskIntoConstraints = NO;
    [self.btnCheckIP setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.btnCheckIP setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.btnCheckIP addTarget:self action:@selector(onCheckIP) forControlEvents:UIControlEventTouchUpInside];

    [ipCard addSubview:self.vpnDot];
    [ipCard addSubview:self.ipLabel];
    [ipCard addSubview:self.btnCheckIP];
    [NSLayoutConstraint activateConstraints:@[
        [self.vpnDot.leadingAnchor constraintEqualToAnchor:ipCard.leadingAnchor constant:10],
        [self.vpnDot.centerYAnchor constraintEqualToAnchor:ipCard.centerYAnchor],
        [self.vpnDot.widthAnchor constraintEqualToConstant:8],
        [self.vpnDot.heightAnchor constraintEqualToConstant:8],

        [self.ipLabel.topAnchor constraintEqualToAnchor:ipCard.topAnchor constant:7],
        [self.ipLabel.bottomAnchor constraintEqualToAnchor:ipCard.bottomAnchor constant:-7],
        [self.ipLabel.leadingAnchor constraintEqualToAnchor:self.vpnDot.trailingAnchor constant:7],

        [self.btnCheckIP.leadingAnchor constraintEqualToAnchor:self.ipLabel.trailingAnchor constant:8],
        [self.btnCheckIP.trailingAnchor constraintEqualToAnchor:ipCard.trailingAnchor constant:-10],
        [self.btnCheckIP.centerYAnchor constraintEqualToAnchor:ipCard.centerYAnchor]
    ]];
    [topStack addArrangedSubview:ipCard];

    // 2. Card Thông tin Fake gọn dạng 2 cột + Hook Pill + nút "Chi tiết ›"
    UIView *devCard = [self makeCard];

    self.hookBadgeLabel = [[UILabel alloc] init];
    self.hookBadgeLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightBold];
    self.hookBadgeLabel.textAlignment = NSTextAlignmentCenter;
    self.hookBadgeLabel.layer.cornerRadius = 5;
    self.hookBadgeLabel.clipsToBounds = YES;
    self.hookBadgeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.hookBadgeLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.hookBadgeLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    self.rrsStatusLabel = [[UILabel alloc] init];
    self.rrsStatusLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    self.rrsStatusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.rrsStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;

    self.btnMoreInfo = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.btnMoreInfo setTitle:@"Chi tiết ›" forState:UIControlStateNormal];
    self.btnMoreInfo.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    self.btnMoreInfo.translatesAutoresizingMaskIntoConstraints = NO;
    [self.btnMoreInfo setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.btnMoreInfo setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.btnMoreInfo addTarget:self action:@selector(onOpenFullFakeInfo) forControlEvents:UIControlEventTouchUpInside];

    UIView *divider = [[UIView alloc] init];
    if (@available(iOS 13.0, *)) {
        divider.backgroundColor = [UIColor separatorColor];
    } else {
        divider.backgroundColor = [UIColor colorWithWhite:0.85 alpha:1.0];
    }
    divider.translatesAutoresizingMaskIntoConstraints = NO;

    self.infoModelLabel = [self makeInfoGridLabel];
    self.infoCarrierLabel = [self makeInfoGridLabel];
    self.infoSerialLabel = [self makeInfoGridLabel];
    self.infoImeiLabel = [self makeInfoGridLabel];

    UIStackView *infoRow1 = [[UIStackView alloc] initWithArrangedSubviews:@[self.infoModelLabel, self.infoCarrierLabel]];
    infoRow1.axis = UILayoutConstraintAxisHorizontal;
    infoRow1.distribution = UIStackViewDistributionFillEqually;
    infoRow1.spacing = 8;

    UIStackView *infoRow2 = [[UIStackView alloc] initWithArrangedSubviews:@[self.infoSerialLabel, self.infoImeiLabel]];
    infoRow2.axis = UILayoutConstraintAxisHorizontal;
    infoRow2.distribution = UIStackViewDistributionFillEqually;
    infoRow2.spacing = 8;

    UIStackView *infoGrid = [[UIStackView alloc] initWithArrangedSubviews:@[infoRow1, infoRow2]];
    infoGrid.axis = UILayoutConstraintAxisVertical;
    infoGrid.spacing = 3;
    infoGrid.translatesAutoresizingMaskIntoConstraints = NO;

    [devCard addSubview:self.hookBadgeLabel];
    [devCard addSubview:self.rrsStatusLabel];
    [devCard addSubview:self.btnMoreInfo];
    [devCard addSubview:divider];
    [devCard addSubview:infoGrid];

    [NSLayoutConstraint activateConstraints:@[
        [self.hookBadgeLabel.topAnchor constraintEqualToAnchor:devCard.topAnchor constant:8],
        [self.hookBadgeLabel.leadingAnchor constraintEqualToAnchor:devCard.leadingAnchor constant:10],
        [self.hookBadgeLabel.heightAnchor constraintEqualToConstant:19],

        [self.rrsStatusLabel.centerYAnchor constraintEqualToAnchor:self.hookBadgeLabel.centerYAnchor],
        [self.rrsStatusLabel.leadingAnchor constraintEqualToAnchor:self.hookBadgeLabel.trailingAnchor constant:6],
        [self.rrsStatusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.btnMoreInfo.leadingAnchor constant:-6],

        [self.btnMoreInfo.centerYAnchor constraintEqualToAnchor:self.hookBadgeLabel.centerYAnchor],
        [self.btnMoreInfo.trailingAnchor constraintEqualToAnchor:devCard.trailingAnchor constant:-10],

        [divider.topAnchor constraintEqualToAnchor:self.hookBadgeLabel.bottomAnchor constant:7],
        [divider.leadingAnchor constraintEqualToAnchor:devCard.leadingAnchor constant:10],
        [divider.trailingAnchor constraintEqualToAnchor:devCard.trailingAnchor constant:-10],
        [divider.heightAnchor constraintEqualToConstant:0.5],

        [infoGrid.topAnchor constraintEqualToAnchor:divider.bottomAnchor constant:6],
        [infoGrid.leadingAnchor constraintEqualToAnchor:devCard.leadingAnchor constant:10],
        [infoGrid.trailingAnchor constraintEqualToAnchor:devCard.trailingAnchor constant:-10],
        [infoGrid.bottomAnchor constraintEqualToAnchor:devCard.bottomAnchor constant:-8]
    ]];
    [topStack addArrangedSubview:devCard];

    // 3. Hàng 1: 2 nút quản lý App gọn (34pt)
    self.btnAppReset = [self makeSmallButton:@"App Reset" symbol:@"apps.iphone" action:@selector(onOpenAppReset)];
    self.btnAppRRS = [self makeSmallButton:@"App Lưu RRS" symbol:@"bookmark.fill" action:@selector(onOpenAppRRS)];

    UIStackView *row1 = [[UIStackView alloc] initWithArrangedSubviews:@[self.btnAppReset, self.btnAppRRS]];
    row1.axis = UILayoutConstraintAxisHorizontal;
    row1.distribution = UIStackViewDistributionFillEqually;
    row1.spacing = 8;
    [topStack addArrangedSubview:row1];

    // 4. Hàng 2: 2 nút hành động chính đặt ngang (40pt)
    UIButton *btnReset = [self makePrimaryButton:@"RESET DATA" symbol:@"arrow.triangle.2.circlepath" color:[UIColor systemBlueColor] action:@selector(onResetData)];
    UIButton *btnSaveReset = [self makePrimaryButton:@"LƯU RRS + RESET" symbol:@"externaldrive.badge.plus" color:[UIColor systemIndigoColor] action:@selector(onSaveRRSAndReset)];

    UIStackView *row2 = [[UIStackView alloc] initWithArrangedSubviews:@[btnReset, btnSaveReset]];
    row2.axis = UILayoutConstraintAxisHorizontal;
    row2.distribution = UIStackViewDistributionFillEqually;
    row2.spacing = 8;
    [topStack addArrangedSubview:row2];

    // 5. Hàng 3: Thanh điều hướng Kho Lưu RRS riêng (38pt) với badge số lượng + chevron
    self.btnVaultRRS = [self makeVaultRowButton];
    [topStack addArrangedSubview:self.btnVaultRRS];

    self.allButtons = @[self.btnCheckIP, self.btnMoreInfo, self.btnAppReset, self.btnAppRRS, btnReset, btnSaveReset, self.btnVaultRRS];

    // 6. Header Nhật ký + icon terminal + nút Copy / Xoá log
    UIView *logHeader = [[UIView alloc] init];
    logHeader.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:logHeader];

    UIImageView *logIcon = [[UIImageView alloc] init];
    logIcon.contentMode = UIViewContentModeScaleAspectFit;
    logIcon.translatesAutoresizingMaskIntoConstraints = NO;
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *lcfg = [UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightSemibold];
        logIcon.image = [UIImage systemImageNamed:@"terminal" withConfiguration:lcfg];
        logIcon.tintColor = [UIColor secondaryLabelColor];
    }

    UILabel *logTitle = [[UILabel alloc] init];
    logTitle.text = @"Nhật ký hoạt động";
    logTitle.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    if (@available(iOS 13.0, *)) logTitle.textColor = [UIColor secondaryLabelColor];
    logTitle.translatesAutoresizingMaskIntoConstraints = NO;

    self.btnCopyLog = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.btnCopyLog setTitle:@"Copy" forState:UIControlStateNormal];
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *ccfg = [UIImageSymbolConfiguration configurationWithPointSize:10.5 weight:UIImageSymbolWeightMedium];
        [self.btnCopyLog setImage:[UIImage systemImageNamed:@"doc.on.doc" withConfiguration:ccfg] forState:UIControlStateNormal];
        self.btnCopyLog.imageEdgeInsets = UIEdgeInsetsMake(0, -3, 0, 3);
    }
    self.btnCopyLog.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    self.btnCopyLog.translatesAutoresizingMaskIntoConstraints = NO;
    [self.btnCopyLog addTarget:self action:@selector(onCopyLog) forControlEvents:UIControlEventTouchUpInside];

    UIButton *btnClearLog = [UIButton buttonWithType:UIButtonTypeSystem];
    [btnClearLog setTitle:@"Xoá" forState:UIControlStateNormal];
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *tcfg = [UIImageSymbolConfiguration configurationWithPointSize:10.5 weight:UIImageSymbolWeightMedium];
        [btnClearLog setImage:[UIImage systemImageNamed:@"trash" withConfiguration:tcfg] forState:UIControlStateNormal];
        btnClearLog.imageEdgeInsets = UIEdgeInsetsMake(0, -3, 0, 3);
    }
    btnClearLog.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
    btnClearLog.translatesAutoresizingMaskIntoConstraints = NO;
    [btnClearLog addTarget:self action:@selector(onClearLog) forControlEvents:UIControlEventTouchUpInside];

    [logHeader addSubview:logIcon];
    [logHeader addSubview:logTitle];
    [logHeader addSubview:self.btnCopyLog];
    [logHeader addSubview:btnClearLog];
    [NSLayoutConstraint activateConstraints:@[
        [logIcon.leadingAnchor constraintEqualToAnchor:logHeader.leadingAnchor constant:2],
        [logIcon.centerYAnchor constraintEqualToAnchor:logTitle.centerYAnchor],
        [logIcon.widthAnchor constraintEqualToConstant:14],
        [logIcon.heightAnchor constraintEqualToConstant:14],

        [logTitle.leadingAnchor constraintEqualToAnchor:logIcon.trailingAnchor constant:4],
        [logTitle.topAnchor constraintEqualToAnchor:logHeader.topAnchor],
        [logTitle.bottomAnchor constraintEqualToAnchor:logHeader.bottomAnchor],

        [btnClearLog.trailingAnchor constraintEqualToAnchor:logHeader.trailingAnchor constant:-2],
        [btnClearLog.centerYAnchor constraintEqualToAnchor:logTitle.centerYAnchor],

        [self.btnCopyLog.trailingAnchor constraintEqualToAnchor:btnClearLog.leadingAnchor constant:-14],
        [self.btnCopyLog.centerYAnchor constraintEqualToAnchor:logTitle.centerYAnchor]
    ]];

    // 7. Khung Log tự giãn kín toàn bộ phần màn hình còn lại
    self.logView = [[UITextView alloc] init];
    self.logView.editable = NO;
    self.logView.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    self.logView.layer.cornerRadius = 10;
    self.logView.layer.borderWidth = 0.5;
    self.logView.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);
    if (@available(iOS 13.0, *)) {
        self.logView.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        self.logView.textColor = [UIColor labelColor];
        self.logView.layer.borderColor = [UIColor separatorColor].CGColor;
    } else {
        self.logView.backgroundColor = [UIColor whiteColor];
        self.logView.layer.borderColor = [UIColor colorWithWhite:0.85 alpha:1.0].CGColor;
    }
    self.logView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.logView];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [topStack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [topStack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [topStack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],

        [logHeader.topAnchor constraintEqualToAnchor:topStack.bottomAnchor constant:8],
        [logHeader.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [logHeader.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],

        [self.logView.topAnchor constraintEqualToAnchor:logHeader.bottomAnchor constant:4],
        [self.logView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [self.logView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [self.logView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8]
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onAppDidBecomeActive)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (@available(iOS 13.0, *)) {
        if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
            self.logView.layer.borderColor = [UIColor separatorColor].CGColor;
        }
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)onAppDidBecomeActive {
    self.lastHealthAlertSig = nil;
    [self refreshDashboard];
    [self checkAndAlertFakeHealth:YES];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshDashboard];
    [self checkAndAlertFakeHealth:YES];
}

- (UIView *)makeCard {
    UIView *v = [[UIView alloc] init];
    if (@available(iOS 13.0, *)) {
        v.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    } else {
        v.backgroundColor = [UIColor whiteColor];
    }
    v.layer.cornerRadius = 10;
    return v;
}

- (UILabel *)makeInfoGridLabel {
    UILabel *lb = [[UILabel alloc] init];
    lb.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    lb.lineBreakMode = NSLineBreakByTruncatingTail;
    return lb;
}

- (NSAttributedString *)attributedKey:(NSString *)key value:(NSString *)val {
    UIColor *keyColor = [UIColor darkGrayColor];
    UIColor *valColor = [UIColor blackColor];
    if (@available(iOS 13.0, *)) {
        keyColor = [UIColor secondaryLabelColor];
        valColor = [UIColor labelColor];
    }
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] initWithString:key attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular],
        NSForegroundColorAttributeName: keyColor
    }];
    [out appendAttributedString:[[NSAttributedString alloc] initWithString:(val.length ? val : @"-") attributes:@{
        NSFontAttributeName: [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightMedium],
        NSForegroundColorAttributeName: valColor
    }]];
    return out;
}

- (UIButton *)makeSmallButton:(NSString *)title symbol:(NSString *)symbolName action:(SEL)sel {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    if (@available(iOS 13.0, *)) {
        if (symbolName.length > 0) {
            UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightSemibold];
            [btn setImage:[UIImage systemImageNamed:symbolName withConfiguration:cfg] forState:UIControlStateNormal];
            btn.imageEdgeInsets = UIEdgeInsetsMake(0, -4, 0, 4);
        }
        btn.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    } else {
        btn.backgroundColor = [UIColor whiteColor];
    }
    btn.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    btn.layer.cornerRadius = 9;
    [btn.heightAnchor constraintEqualToConstant:34].active = YES;
    [btn addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UIButton *)makePrimaryButton:(NSString *)title symbol:(NSString *)symbolName color:(UIColor *)color action:(SEL)sel {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.tintColor = [UIColor whiteColor];
    if (@available(iOS 13.0, *)) {
        if (symbolName.length > 0) {
            UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:12.5 weight:UIImageSymbolWeightBold];
            [btn setImage:[UIImage systemImageNamed:symbolName withConfiguration:cfg] forState:UIControlStateNormal];
            btn.imageEdgeInsets = UIEdgeInsetsMake(0, -4, 0, 4);
        }
    }
    btn.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold];
    btn.titleLabel.adjustsFontSizeToFitWidth = YES;
    btn.titleLabel.minimumScaleFactor = 0.8;
    btn.backgroundColor = color;
    btn.layer.cornerRadius = 10;
    [btn.heightAnchor constraintEqualToConstant:40].active = YES;
    [btn addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UIButton *)makeVaultRowButton {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    if (@available(iOS 13.0, *)) {
        btn.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    } else {
        btn.backgroundColor = [UIColor whiteColor];
    }
    btn.layer.cornerRadius = 10;
    [btn.heightAnchor constraintEqualToConstant:38].active = YES;
    [btn addTarget:self action:@selector(onOpenVaultRRS) forControlEvents:UIControlEventTouchUpInside];

    UIView *iconBox = [[UIView alloc] init];
    iconBox.userInteractionEnabled = NO;
    iconBox.backgroundColor = [[UIColor systemGreenColor] colorWithAlphaComponent:0.15];
    iconBox.layer.cornerRadius = 6;
    iconBox.translatesAutoresizingMaskIntoConstraints = NO;

    UIImageView *iconImg = [[UIImageView alloc] init];
    iconImg.userInteractionEnabled = NO;
    iconImg.tintColor = [UIColor systemGreenColor];
    iconImg.contentMode = UIViewContentModeScaleAspectFit;
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold];
        iconImg.image = [UIImage systemImageNamed:@"folder.fill" withConfiguration:cfg];
    }
    iconImg.translatesAutoresizingMaskIntoConstraints = NO;
    [iconBox addSubview:iconImg];

    UILabel *titleLbl = [[UILabel alloc] init];
    titleLbl.userInteractionEnabled = NO;
    titleLbl.text = @"Kho Lưu RRS";
    titleLbl.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
    if (@available(iOS 13.0, *)) {
        titleLbl.textColor = [UIColor labelColor];
    }
    titleLbl.translatesAutoresizingMaskIntoConstraints = NO;

    self.vaultCountLabel = [[UILabel alloc] init];
    self.vaultCountLabel.userInteractionEnabled = NO;
    self.vaultCountLabel.text = @" 0 ";
    self.vaultCountLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
    self.vaultCountLabel.textColor = [UIColor systemGreenColor];
    self.vaultCountLabel.backgroundColor = [[UIColor systemGreenColor] colorWithAlphaComponent:0.15];
    self.vaultCountLabel.textAlignment = NSTextAlignmentCenter;
    self.vaultCountLabel.layer.cornerRadius = 9;
    self.vaultCountLabel.clipsToBounds = YES;
    self.vaultCountLabel.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *chevron = [[UILabel alloc] init];
    chevron.userInteractionEnabled = NO;
    chevron.text = @"›";
    chevron.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightMedium];
    if (@available(iOS 13.0, *)) {
        chevron.textColor = [UIColor tertiaryLabelColor];
    } else {
        chevron.textColor = [UIColor lightGrayColor];
    }
    chevron.translatesAutoresizingMaskIntoConstraints = NO;

    [btn addSubview:iconBox];
    [btn addSubview:titleLbl];
    [btn addSubview:self.vaultCountLabel];
    [btn addSubview:chevron];

    [NSLayoutConstraint activateConstraints:@[
        [iconBox.leadingAnchor constraintEqualToAnchor:btn.leadingAnchor constant:10],
        [iconBox.centerYAnchor constraintEqualToAnchor:btn.centerYAnchor],
        [iconBox.widthAnchor constraintEqualToConstant:24],
        [iconBox.heightAnchor constraintEqualToConstant:24],

        [iconImg.centerXAnchor constraintEqualToAnchor:iconBox.centerXAnchor],
        [iconImg.centerYAnchor constraintEqualToAnchor:iconBox.centerYAnchor],

        [titleLbl.leadingAnchor constraintEqualToAnchor:iconBox.trailingAnchor constant:8],
        [titleLbl.centerYAnchor constraintEqualToAnchor:btn.centerYAnchor],

        [chevron.trailingAnchor constraintEqualToAnchor:btn.trailingAnchor constant:-10],
        [chevron.centerYAnchor constraintEqualToAnchor:btn.centerYAnchor constant:-1],

        [self.vaultCountLabel.trailingAnchor constraintEqualToAnchor:chevron.leadingAnchor constant:-6],
        [self.vaultCountLabel.centerYAnchor constraintEqualToAnchor:btn.centerYAnchor],
        [self.vaultCountLabel.heightAnchor constraintEqualToConstant:20],
        [self.vaultCountLabel.widthAnchor constraintGreaterThanOrEqualToConstant:26]
    ]];
    return btn;
}

- (void)setBusy:(BOOL)busy {
    if (busy) [self.spinner startAnimating];
    else [self.spinner stopAnimating];
    self.settingBarBtn.enabled = !busy;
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

- (void)onCopyLog {
    NSString *txt = self.logView.text ?: @"";
    if (txt.length == 0) return;
    [UIPasteboard generalPasteboard].string = txt;
    [self.btnCopyLog setTitle:@"Đã copy" forState:UIControlStateNormal];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self.btnCopyLog setTitle:@"Copy" forState:UIControlStateNormal];
    });
}

- (void)onClearLog {
    self.logView.text = @"";
}

- (void)refreshDashboard {
    NSDictionary *cfg = [FakeInfoBridge readMasterConfigPlist];
    NSDictionary *wkApps = [FakeInfoBridge readManagedAppsWK];
    NSArray *rApps = [wkApps[@"reset_apps"] isKindOfClass:[NSArray class]] ? wkApps[@"reset_apps"] : @[];
    NSArray *retApps = [wkApps[@"retention_apps"] isKindOfClass:[NSArray class]] ? wkApps[@"retention_apps"] : @[];
    [self.btnAppReset setTitle:[NSString stringWithFormat:@"App Reset (%lu)", (unsigned long)rApps.count] forState:UIControlStateNormal];
    [self.btnAppRRS setTitle:[NSString stringWithFormat:@"App Lưu RRS (%lu)", (unsigned long)retApps.count] forState:UIControlStateNormal];

    NSArray *rrsDirs = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@"/private/var/mobile/Media/XoaInfo" error:nil] ?: @[];
    NSUInteger rrsCount = 0;
    for (NSString *d in rrsDirs) {
        NSString *sf = [[@"/private/var/mobile/Media/XoaInfo" stringByAppendingPathComponent:d] stringByAppendingPathComponent:@"SytemFile"];
        if ([[NSFileManager defaultManager] fileExistsAtPath:sf]) rrsCount++;
    }
    self.vaultCountLabel.text = [NSString stringWithFormat:@" %lu ", (unsigned long)rrsCount];

    BOOL vpn = [self isVPNConnected];
    self.vpnDot.backgroundColor = vpn ? [UIColor systemGreenColor] : [UIColor systemRedColor];
    if ([self.ipLabel.text hasPrefix:@"IP VPN: Chưa"] || [self.ipLabel.text hasPrefix:@"VPN ON"] || [self.ipLabel.text hasPrefix:@"VPN OFF"]) {
        self.ipLabel.text = vpn ? @"VPN ON · Bấm Check IP để xem IP" : @"VPN OFF · Chưa kết nối VPN";
    }

    if (!cfg) {
        self.hookBadgeLabel.text = @" Chưa cấu hình ";
        self.hookBadgeLabel.textColor = [UIColor systemOrangeColor];
        self.hookBadgeLabel.backgroundColor = [[UIColor systemOrangeColor] colorWithAlphaComponent:0.15];
        self.rrsStatusLabel.text = @"Bấm RESET DATA để tạo máy mới";
        self.rrsStatusLabel.textColor = [UIColor systemOrangeColor];
        self.infoModelLabel.attributedText = [self attributedKey:@"Model: " value:@"-"];
        self.infoCarrierLabel.attributedText = [self attributedKey:@"Mạng: " value:@"-"];
        self.infoSerialLabel.attributedText = [self attributedKey:@"SN: " value:@"-"];
        self.infoImeiLabel.attributedText = [self attributedKey:@"IMEI: " value:@"-"];
        return;
    }

    NSArray *resetApps = rApps;
    NSInteger hookedCount = 0;
    NSInteger totalTracked = 0;
    [self checkHookStatusForApps:resetApps hookedCount:&hookedCount totalCount:&totalTracked];
    BOOL hookMissing = (totalTracked > 0 && hookedCount < totalTracked);

    if (totalTracked == 0) {
        self.hookBadgeLabel.text = @" Chưa chọn App ";
        self.hookBadgeLabel.textColor = [UIColor systemOrangeColor];
        self.hookBadgeLabel.backgroundColor = [[UIColor systemOrangeColor] colorWithAlphaComponent:0.15];
    } else if (hookMissing) {
        self.hookBadgeLabel.text = [NSString stringWithFormat:@" Thiếu Hook %ld/%ld ", (long)hookedCount, (long)totalTracked];
        self.hookBadgeLabel.textColor = [UIColor systemRedColor];
        self.hookBadgeLabel.backgroundColor = [[UIColor systemRedColor] colorWithAlphaComponent:0.15];
    } else {
        self.hookBadgeLabel.text = [NSString stringWithFormat:@" Hook %ld/%ld ", (long)hookedCount, (long)totalTracked];
        self.hookBadgeLabel.textColor = [UIColor systemGreenColor];
        self.hookBadgeLabel.backgroundColor = [[UIColor systemGreenColor] colorWithAlphaComponent:0.15];
    }

    NSString *lastRRS = [cfg[@"LastRestoreRRS"] isKindOfClass:[NSString class]] ? cfg[@"LastRestoreRRS"] : @"";
    NSString *rrsDisplay = @"";
    if (hookMissing) {
        self.currentRRSDisplay = nil;
        self.rrsStatusLabel.text = [NSString stringWithFormat:@"Thiếu CoreDeviceSupport (%ld/%ld app)", (long)(totalTracked - hookedCount), (long)totalTracked];
        self.rrsStatusLabel.textColor = [UIColor systemRedColor];
    } else if (lastRRS.length > 0) {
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
        self.rrsStatusLabel.text = [NSString stringWithFormat:@"RRS: %@", noteName.length ? noteName : lastRRS];
        self.rrsStatusLabel.textColor = [UIColor systemGreenColor];
    } else {
        self.currentRRSDisplay = nil;
        self.rrsStatusLabel.text = @"Máy mới (Chưa restore RRS)";
        if (@available(iOS 13.0, *)) {
            self.rrsStatusLabel.textColor = [UIColor secondaryLabelColor];
        } else {
            self.rrsStatusLabel.textColor = [UIColor darkGrayColor];
        }
    }

    NSString *sale = [cfg[@"fakeSaleName"] isKindOfClass:[NSString class]] ? cfg[@"fakeSaleName"] : @"-";
    if ([sale hasPrefix:@"iPhone "]) sale = [sale substringFromIndex:7];
    NSString *ver = [cfg[@"fakeVersion"] isKindOfClass:[NSString class]] ? cfg[@"fakeVersion"] : @"-";
    NSString *carrier = [cfg[@"fakeCarrier"] isKindOfClass:[NSString class]] ? cfg[@"fakeCarrier"] : @"-";
    NSString *ipReset = [cfg[@"IPReset"] isKindOfClass:[NSString class]] ? cfg[@"IPReset"] : @"";
    NSString *carrierVal = ipReset.length ? [NSString stringWithFormat:@"%@ · %@", carrier, ipReset] : carrier;

    self.infoModelLabel.attributedText = [self attributedKey:@"Model: " value:[NSString stringWithFormat:@"%@ · %@", sale, ver]];
    self.infoCarrierLabel.attributedText = [self attributedKey:@"Mạng: " value:carrierVal];
    self.infoSerialLabel.attributedText = [self attributedKey:@"SN: " value:cfg[@"fakeSerial"] ?: @"-"];
    self.infoImeiLabel.attributedText = [self attributedKey:@"IMEI: " value:cfg[@"fakeIMEI"] ?: @"-"];
}

- (NSString *)checkHookStatusForApps:(NSArray *)resetApps hookedCount:(NSInteger *)outHooked totalCount:(NSInteger *)outTotal {
    NSMutableSet *targetBids = [NSMutableSet set];
    for (id item in resetApps) {
        if ([item isKindOfClass:[NSString class]]) {
            NSString *bid = (NSString *)item;
            if (bid.length > 0 && ![bid hasPrefix:@"com.apple."] && ![bid hasPrefix:@"group."]) {
                [targetBids addObject:bid];
            }
        }
    }
    if (targetBids.count == 0) {
        if (outHooked) *outHooked = 0;
        if (outTotal) *outTotal = 0;
        return @"⚪️ Chưa chọn App Reset";
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *bundleRoot = @"/var/containers/Bundle/Application";
    NSArray *uuids = [fm contentsOfDirectoryAtPath:bundleRoot error:nil];
    NSInteger hooked = 0;
    NSInteger found = 0;

    for (NSString *u in uuids) {
        NSString *uDir = [bundleRoot stringByAppendingPathComponent:u];
        NSArray *subs = [fm contentsOfDirectoryAtPath:uDir error:nil];
        for (NSString *sub in subs) {
            if (![sub hasSuffix:@".app"]) continue;
            NSString *appDir = [uDir stringByAppendingPathComponent:sub];
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[appDir stringByAppendingPathComponent:@"Info.plist"]];
            NSString *bid = info[@"CFBundleIdentifier"];
            if (![bid isKindOfClass:[NSString class]] || ![targetBids containsObject:bid]) continue;
            found++;
            NSString *fwDir = [appDir stringByAppendingPathComponent:@"Frameworks"];
            BOOL hasCDS = [fm fileExistsAtPath:[fwDir stringByAppendingPathComponent:@"CoreDeviceSupport.framework/CoreDeviceSupport"]];
            BOOL hasDylib = [fm fileExistsAtPath:[fwDir stringByAppendingPathComponent:@"XoaInfo.dylib"]];
            BOOL hasSub = [fm fileExistsAtPath:[fwDir stringByAppendingPathComponent:@"CydiaSubstrate.framework"]];
            if (hasCDS || (hasDylib && hasSub)) {
                hooked++;
            }
        }
    }

    if (outHooked) *outHooked = hooked;
    if (outTotal) *outTotal = found;
    if (found == 0) {
        return @"⚪️ Không tìm thấy app đã chọn";
    }
    if (hooked == found) {
        return [NSString stringWithFormat:@"✅ Đã Hook (%ld/%ld app sẵn sàng)", (long)hooked, (long)found];
    }
    return [NSString stringWithFormat:@"⚠️ Thiếu Hook (%ld/%ld app đã tiêm CoreDeviceSupport)", (long)hooked, (long)found];
}

- (NSString *)friendlyAppName:(NSString *)bid {
    if ([bid hasPrefix:@"com.zhiliaoapp.musically#"]) {
        NSString *numStr = [bid substringFromIndex:[@"com.zhiliaoapp.musically#" length]];
        NSInteger n = [numStr integerValue];
        if (n > 0) return [NSString stringWithFormat:@"TikTok%ld (%@)", (long)n, bid];
    }
    if ([bid isEqualToString:@"com.zhiliaoapp.musically"]) return @"TikTok";
    if ([bid isEqualToString:@"com.apple.mobilesafari"]) return @"Safari";
    return bid;
}

- (NSString *)formatBidArray:(NSArray *)arr {
    NSMutableArray *names = [NSMutableArray array];
    for (id item in arr) {
        if ([item isKindOfClass:[NSString class]] && [item length] > 0) {
            [names addObject:[self friendlyAppName:item]];
        }
    }
    return [names componentsJoinedByString:@", "];
}

- (void)checkAndAlertFakeHealth:(BOOL)allowPopup {
    [FakeInfoBridge runCoreCommand:@"check_fake_health" completion:^(NSDictionary *result, NSString *raw, NSError *error) {
        if (!result || ![result[@"status"] isEqualToString:@"success"]) return;

        NSString *localReason = nil;
        BOOL localKeyOk = [FakeInfoBridge validateMasterKeyWithReason:&localReason expiryText:NULL];
        BOOL coreKeyOk = [result[@"key_valid"] intValue] == 1;
        BOOL hasBackup = [result[@"has_backup_key"] intValue] == 1;

        NSArray *notInj = [result[@"not_injected"] isKindOfClass:[NSArray class]] ? result[@"not_injected"] : @[];
        NSArray *missCfg = [result[@"missing_cfg"] isKindOfClass:[NSArray class]] ? result[@"missing_cfg"] : @[];
        NSArray *desyncCfg = [result[@"desynced_cfg"] isKindOfClass:[NSArray class]] ? result[@"desynced_cfg"] : @[];

#ifdef FAKEINFO_TEST_BUILD
        BOOL isTestApp = YES;
#else
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        BOOL isTestApp = ([bid hasSuffix:@".test"] || [bid hasSuffix:@".FakePro"]);
#endif
        if (!isTestApp && (!localKeyOk || !coreKeyOk)) {
            NSString *reason = localReason ?: @"Key Packaged không hợp lệ hoặc đã bị xoá";
            self.containerHealthWarning = nil;
            [self refreshDashboard];
            [self appendLog:[NSString stringWithFormat:@"[CẢNH BÁO KEY] %@", reason]];

            NSString *sig = [NSString stringWithFormat:@"KEY:%@", reason];
            if (allowPopup && !self.presentedViewController && !self.hasShownKeyWarningPopup) {
                self.hasShownKeyWarningPopup = YES;
                self.lastHealthAlertSig = sig;
                NSString *backupHint = hasBackup
                    ? @"Đã có bản sao lưu Key trên máy — bấm '🔑 Lấy lại Key ngay' để khôi phục lập tức."
                    : @"Bấm '🔑 Lấy lại Key ngay' để tải lại Key theo UDID của máy.";
                NSString *msg = [NSString stringWithFormat:
                    @"%@\n\n⚠️ Nếu mở ứng dụng lúc này, XoaInfo.dylib sẽ KHÔNG fake info (thường gặp khi vừa bấm Đăng nhập trên XoaInfo.app gốc bị xoá mất Key).\n\n%@",
                    reason, backupHint];
                UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"⁉️ Cảnh báo lỗi Key Fake!"
                                                                             message:msg
                                                                      preferredStyle:UIAlertControllerStyleAlert];
                [ac addAction:[UIAlertAction actionWithTitle:@"Để sau" style:UIAlertActionStyleCancel handler:nil]];
                [ac addAction:[UIAlertAction actionWithTitle:@"🔑 Lấy lại Key ngay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                    self.lastHealthAlertSig = nil;
                    [self onGetKey];
                }]];
                [self presentViewController:ac animated:YES completion:nil];
            }
            return;
        }

        NSArray *effDesync = isTestApp ? @[] : desyncCfg;
        if (notInj.count > 0 || missCfg.count > 0 || effDesync.count > 0) {
            NSMutableArray *parts = [NSMutableArray array];
            if (notInj.count > 0) {
                [parts addObject:[NSString stringWithFormat:@"• Chưa tiêm CoreDeviceSupport/Dylib: %@", [self formatBidArray:notInj]]];
            }
            if (missCfg.count > 0) {
                [parts addObject:[NSString stringWithFormat:@"• Thiếu cấu hình (.cdscfg) trong container: %@", [self formatBidArray:missCfg]]];
            }
            if (effDesync.count > 0) {
                [parts addObject:[NSString stringWithFormat:@"• Lệch/lỗi Key Packaged trong container: %@", [self formatBidArray:effDesync]]];
            }
            NSUInteger badCount = notInj.count + missCfg.count + effDesync.count;
            self.containerHealthWarning = [NSString stringWithFormat:@"%lu mục app thiếu/lệch cấu hình Fake!", (unsigned long)badCount];
            [self refreshDashboard];

            NSString *detailStr = [parts componentsJoinedByString:@"\n"];
            [self appendLog:[NSString stringWithFormat:@"[CẢNH BÁO APP] %@", [parts componentsJoinedByString:@" | "]]];

            NSString *sig = [NSString stringWithFormat:@"APP:%@", detailStr];
            if (allowPopup && !self.presentedViewController && ![self.lastHealthAlertSig isEqualToString:sig]) {
                self.lastHealthAlertSig = sig;
                NSString *msg = [NSString stringWithFormat:
                    @"Phát hiện ứng dụng đang quản lý sẽ KHÔNG được fake info đúng:\n\n%@\n\nHãy đồng bộ lại cấu hình (hoặc tiêm lại dylib) trước khi mở app!",
                    detailStr];
                UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"⚠️ Cảnh báo App chưa Fake chuẩn!"
                                                                             message:msg
                                                                      preferredStyle:UIAlertControllerStyleAlert];
                if (missCfg.count > 0 || desyncCfg.count > 0) {
                    [ac addAction:[UIAlertAction actionWithTitle:@"🔄 Đồng bộ lại Config ngay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                        [self setBusy:YES];
                        [FakeInfoBridge runCoreCommand:@"sync_configs" completion:^(NSDictionary *res2, NSString *r2, NSError *e2) {
                            [self setBusy:NO];
                            self.lastHealthAlertSig = nil;
                            self.containerHealthWarning = nil;
                            [self refreshDashboard];
                            [self appendLog:@"[SYNC OK] Đã đồng bộ lại XoaInfoConfig cho toàn bộ app"];
                            [self checkAndAlertFakeHealth:YES];
                        }];
                    }]];
                }
                if (notInj.count > 0) {
                    [ac addAction:[UIAlertAction actionWithTitle:@"📱 Mở App Reset (Tiêm Dylib)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                        [self onOpenAppReset];
                    }]];
                }
                [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
                [self presentViewController:ac animated:YES completion:nil];
            }
            return;
        }

        if (self.containerHealthWarning != nil) {
            self.containerHealthWarning = nil;
            [self refreshDashboard];
        }
        self.lastHealthAlertSig = nil;
    }];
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
    NSString *masterPath = @"/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *keyNames = @[@"Packaged", @"Packaged2", @"Packaged3", @"Packaged4", @"Packaged5", @"Packaged6", @"realModel", @"realInterModel", @"realVersionCode"];
    NSString *udid = [self realHardwareUDID];

    // 1. Kiểm tra file Key backup hợp lệ trong /var/mobile/Media/XoaInfo/
    NSDictionary *backupKeyDict = nil;
    NSDate *backupMtime = nil;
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
        if ([FakeInfoBridge isKeyDictValidForCurrentDevice:d reason:NULL expiryText:NULL]) {
            backupKeyDict = d;
            backupMtime = [[fm attributesOfItemAtPath:p error:nil] fileModificationDate];
            break;
        }
    }

    // 2. Kiểm tra XoaInfoConfig.plist hiện tại (ưu tiên nếu vừa đăng nhập thành công Key mới trên XoaInfo.app)
    NSDictionary *curCfg = [FakeInfoBridge readMasterConfigPlist];
    BOOL curValid = [FakeInfoBridge isKeyDictValidForCurrentDevice:curCfg reason:NULL expiryText:NULL];
    NSDictionary *foundKeyDict = backupKeyDict;
    if (curValid) {
        NSDate *curMtime = [[fm attributesOfItemAtPath:masterPath error:nil] fileModificationDate];
        BOOL isDifferentPack = backupKeyDict && ![curCfg[@"Packaged6"] isEqualToString:(backupKeyDict[@"Packaged6"] ?: @"")];
        if (!backupKeyDict || (isDifferentPack && curMtime && backupMtime && [curMtime compare:backupMtime] == NSOrderedDescending)) {
            foundKeyDict = curCfg;
        }
    }

    if (foundKeyDict) {
        NSMutableDictionary *cleanDict = [NSMutableDictionary dictionary];
        for (NSString *k in keyNames) {
            if (foundKeyDict[k]) cleanDict[k] = foundKeyDict[k];
        }
        [self setBusy:YES];
        [self appendLog:@"[LẤY KEY] Đang nạp & đồng bộ Key vào toàn bộ app..."];
        [self applyKeyDictToMaster:cleanDict keyNames:keyNames completion:^(BOOL ok) {
            [self uploadKeyDictToCloud:cleanDict udid:udid completion:^(NSString *cloudNote) {
                [self setBusy:NO];
                self.lastHealthAlertSig = nil;
                self.containerHealthWarning = nil;
                [self refreshDashboard];
                [self checkAndAlertFakeHealth:NO];
                NSString *expStr = nil;
                [FakeInfoBridge isKeyDictValidForCurrentDevice:cleanDict reason:NULL expiryText:&expStr];
                [self appendLog:[NSString stringWithFormat:@"[LẤY KEY OK] Đã kích hoạt Key (HSD: %@)", expStr ?: @"-"]];
                UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"🔑 Lấy Key thành công"
                    message:[NSString stringWithFormat:@"Đã khôi phục và đồng bộ Key hợp lệ (HSD: %@) vào toàn bộ app đang quản lý.", expStr ?: @"-"]
                    preferredStyle:UIAlertControllerStyleAlert];
                [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:ac animated:YES completion:nil];
            }];
        }];
        return;
    }

    // 3. Cục bộ chưa có Key hợp lệ -> Tự động tải Key từ Cloud theo UDID
    [self setBusy:YES];
    [self appendLog:@"[LẤY KEY] Đang tải Key từ Cloud theo UDID..."];
    NSString *encUdid = [udid stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]] ?: udid;
    NSString *urlStr = [NSString stringWithFormat:@"%@?token=%@&udid=%@", kCloudKeySheetURL, kCloudKeySheetToken, encUdid];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
    req.timeoutInterval = 15;

    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSDictionary *cloudKey = nil;
        NSString *cloudInvalidReason = nil;
        NSString *errMsg = nil;
        if (err) {
            errMsg = err.localizedDescription;
        } else if (data) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]] && [obj[@"status"] isEqualToString:@"found"] && [obj[@"data"] isKindOfClass:[NSDictionary class]]) {
                NSDictionary *d = obj[@"data"];
                if ([FakeInfoBridge isKeyDictValidForCurrentDevice:d reason:&cloudInvalidReason expiryText:NULL]) {
                    cloudKey = d;
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cloudKey) {
                [self applyKeyDictToMaster:cloudKey keyNames:keyNames completion:^(BOOL ok) {
                    [self setBusy:NO];
                    self.lastHealthAlertSig = nil;
                    self.containerHealthWarning = nil;
                    [self refreshDashboard];
                    [self checkAndAlertFakeHealth:NO];
                    NSString *expStr = nil;
                    [FakeInfoBridge isKeyDictValidForCurrentDevice:cloudKey reason:NULL expiryText:&expStr];
                    [self appendLog:[NSString stringWithFormat:@"[LẤY KEY OK] Đã tải & kích hoạt Key từ Cloud (HSD: %@)", expStr ?: @"-"]];
                    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"🔑 Lấy Key thành công"
                        message:[NSString stringWithFormat:@"Đã tải từ Cloud và đồng bộ Key (HSD: %@) cho thiết bị này.", expStr ?: @"-"]
                        preferredStyle:UIAlertControllerStyleAlert];
                    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                    [self presentViewController:ac animated:YES completion:nil];
                }];
            } else {
                [self setBusy:NO];
                [self appendLog:[NSString stringWithFormat:@"[LẤY KEY LỖI] %@", cloudInvalidReason ?: (errMsg ?: @"Chưa có Key hợp lệ")]];
                NSString *m = errMsg
                    ? @"Không kết nối được máy chủ Key. Vui lòng kiểm tra mạng rồi thử lại."
                    : (cloudInvalidReason ?: @"Chưa tìm thấy Key Packaged hợp lệ cho thiết bị này.");
                UIAlertController *errAc = [UIAlertController alertControllerWithTitle:@"❌ Chưa có Key hợp lệ" message:m preferredStyle:UIAlertControllerStyleAlert];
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
        self.lastHealthAlertSig = nil;
        [self refreshDashboard];
        if (result && [result[@"status"] isEqualToString:@"success"]) {
            [self appendLog:[NSString stringWithFormat:@"[RESET OK] %@ | iOS %@ | %@ | IP:%@", result[@"fakeSaleName"] ?: @"", result[@"fakeVersion"] ?: @"", result[@"fakeSerial"] ?: @"", result[@"IPReset"] ?: @"-"]];
            [self checkAndAlertFakeHealth:YES];
        } else {
            NSString *errMsg = result[@"message"] ?: (error.localizedDescription ?: (raw ?: @"Lỗi không xác định"));
            [self appendLog:[NSString stringWithFormat:@"[RESET ERR] %@", errMsg]];
            [self checkAndAlertFakeHealth:NO];
            UIAlertController *errAc = [UIAlertController alertControllerWithTitle:@"❌ Reset Data thất bại!"
                message:[NSString stringWithFormat:@"%@\n\n⚠️ Các app vừa xoá chưa được cấp cấu hình Fake mới — vui lòng xử lý lỗi rồi bấm Reset Data lại trước khi mở app!", errMsg]
                preferredStyle:UIAlertControllerStyleAlert];
            [errAc addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:errAc animated:YES completion:nil];
        }
    }];
}

- (void)onSaveRRSAndReset {
    NSString *lastNote = [[NSUserDefaults standardUserDefaults] stringForKey:@"FakeInfo_LastRRSNote"] ?: @"";
    NSDictionary *fStore = RRSFolderStoreLoad();
    NSArray<NSString *> *folders = [fStore[@"folders"] isKindOfClass:[NSArray class]] ? fStore[@"folders"] : @[];
    NSString *lastFolder = [fStore[@"last_save_folder"] isKindOfClass:[NSString class]] ? fStore[@"last_save_folder"] : @"";
    if (lastFolder.length > 0 && ![folders containsObject:lastFolder]) lastFolder = @"";

    NSString *msg = (folders.count > 0)
        ? @"Nhập tên ghi chú rồi bấm chọn thư mục muốn lưu vào:"
        : @"Nhập tên ghi chú cho bản RRS này:";
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Lưu RRS + Reset Data" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Ví dụ: BKT-1-acc";
        tf.text = lastNote;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];

    void (^executeSave)(NSString *) = ^(NSString *targetCategory) {
        NSString *note = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (note.length == 0) note = @"FakeInfo-RRS";
        [[NSUserDefaults standardUserDefaults] setObject:note forKey:@"FakeInfo_LastRRSNote"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        NSString *cmd = [NSString stringWithFormat:@"save_rrs_reset:%@", note];
        [self setBusy:YES];
        [self appendLog:[NSString stringWithFormat:@"[LƯU RRS + RESET] Note=%@%@...", note, targetCategory.length ? [NSString stringWithFormat:@" -> 📁 %@", targetCategory] : @""]];
        [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
            [self setBusy:NO];
            self.lastHealthAlertSig = nil;
            [self refreshDashboard];
            if (result && [result[@"status"] isEqualToString:@"success"]) {
                NSString *savedId = [result[@"saved_folder"] isKindOfClass:[NSString class]] ? result[@"saved_folder"] : @"";
                if (savedId.length > 0) {
                    RRSFolderStoreAssignFolderOnSave(savedId, targetCategory);
                }
                self.selectedRRSFolder = savedId;
                self.selectedRRSNote = note;
                [self refreshDashboard];
                [self appendLog:[NSString stringWithFormat:@"[OK] Folder=%@%@ Files=%@", savedId, targetCategory.length ? [NSString stringWithFormat:@" [📁 %@]", targetCategory] : @"", result[@"total_files"] ?: @0]];
                [self checkAndAlertFakeHealth:YES];
            } else {
                NSString *errMsg = result[@"message"] ?: (error.localizedDescription ?: (raw ?: @"Lỗi không xác định"));
                [self appendLog:[NSString stringWithFormat:@"[ERR] %@", errMsg]];
                [self checkAndAlertFakeHealth:NO];
                UIAlertController *errAc = [UIAlertController alertControllerWithTitle:@"❌ Lưu RRS + Reset thất bại!"
                    message:[NSString stringWithFormat:@"%@\n\n⚠️ Vui lòng kiểm tra lại kết nối VPN/mạng và chạy lại Reset Data trước khi mở app!", errMsg]
                    preferredStyle:UIAlertControllerStyleAlert];
                [errAc addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:errAc animated:YES completion:nil];
            }
        }];
    };

    if (folders.count == 0) {
        [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:@"Lưu & Reset" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            executeSave(@"");
        }]];
    } else {
        if (lastFolder.length > 0) {
            [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"💾 Lưu vào: 📁 %@", lastFolder] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                executeSave(lastFolder);
            }]];
        }
        for (NSString *f in folders) {
            if ([f isEqualToString:lastFolder]) continue;
            [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"📁 Lưu vào: %@", f] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                executeSave(f);
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"📄 Lưu (Chưa phân loại)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            executeSave(@"");
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    }
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)onRestoreSpring {
    if (self.selectedRRSFolder.length == 0) {
        [self onOpenVaultRRS];
        return;
    }
    NSString *msg = [NSString stringWithFormat:@"Khôi phục bản RRS \"%@\" (%@)?", self.selectedRRSNote ?: self.selectedRRSFolder, self.selectedRRSFolder];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Restore RRS" message:msg preferredStyle:UIAlertControllerStyleAlert];
    void (^runRestore)(BOOL) = ^(BOOL doRespring) {
        NSString *cmd = [NSString stringWithFormat:@"restore_rrs:%@", self.selectedRRSFolder];
        [self setBusy:YES];
        [self appendLog:[NSString stringWithFormat:@"[%@] %@...", doRespring ? @"RESTORE + RESPRING" : @"RESTORE", self.selectedRRSFolder]];
        [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
            [self setBusy:NO];
            [self refreshDashboard];
            if (error || ![result[@"status"] isEqualToString:@"success"]) {
                NSString *errMsg = result[@"message"] ?: (error.localizedDescription ?: (raw ?: @"Lỗi Restore"));
                [self appendLog:[NSString stringWithFormat:@"[RESTORE ERR] %@", errMsg]];
                UIAlertController *errAc = [UIAlertController alertControllerWithTitle:@"❌ Lỗi Restore RRS" message:errMsg preferredStyle:UIAlertControllerStyleAlert];
                [errAc addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:errAc animated:YES completion:nil];
            } else if (doRespring) {
                [self appendLog:@"[RESTORE OK] Đang Respring sạch qua FrontBoardServices..."];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                    [FakeInfoBridge performCleanRespring];
                });
            } else {
                [self appendLog:[NSString stringWithFormat:@"[RESTORE OK] %@ (%@)", result[@"note_name"] ?: self.selectedRRSFolder, result[@"fakeSaleName"] ?: @""]];
                UIAlertController *okAc = [UIAlertController alertControllerWithTitle:@"✅ Restore thành công"
                    message:@"Đã khôi phục xong dữ liệu, Keychain & cấu hình máy. Bạn có thể mở thẳng TikTok / App ngay."
                    preferredStyle:UIAlertControllerStyleAlert];
                [okAc addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:okAc animated:YES completion:nil];
            }
        }];
    };
    [ac addAction:[UIAlertAction actionWithTitle:@"Restore" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        runRestore(NO);
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Restore + Respring" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        runRestore(YES);
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Chọn bản khác" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self onOpenVaultRRS];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
