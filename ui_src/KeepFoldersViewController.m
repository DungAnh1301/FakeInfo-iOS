#import "KeepFoldersViewController.h"
#import "FakeInfoBridge.h"

@interface FolderEntry : NSObject
@property (copy, nonatomic) NSString *name;
@property (copy, nonatomic) NSString *relPath;
@property (assign, nonatomic) BOOL isDir;
@property (assign, nonatomic) unsigned long long sizeBytes;
@end

@implementation FolderEntry
@end

@interface KeepFoldersViewController ()
@property (copy, nonatomic) NSString *bundleId;
@property (copy, nonatomic) NSString *displayName;
@property (copy, nonatomic) NSString *containerPath;
@property (copy, nonatomic) NSString *relativeDir;
@property (strong, nonatomic) NSMutableSet<NSString *> *sharedKeeps;
@property (assign, nonatomic) BOOL isRoot;
@property (strong, nonatomic) NSArray<FolderEntry *> *entries;
@end

@implementation KeepFoldersViewController

- (instancetype)initWithBundleId:(NSString *)bundleId
                     displayName:(NSString *)displayName
                   containerPath:(NSString *)containerPath
                     relativeDir:(NSString *)relativeDir
                     sharedKeeps:(NSMutableSet<NSString *> *)sharedKeeps
                          isRoot:(BOOL)isRoot {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _bundleId = [bundleId copy];
        _displayName = [displayName copy];
        _containerPath = [containerPath copy];
        _relativeDir = [relativeDir copy] ?: @"";
        _sharedKeeps = sharedKeeps ?: [NSMutableSet set];
        _isRoot = isRoot;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.isRoot ? (self.displayName ?: self.bundleId) : [self.relativeDir lastPathComponent];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Done" style:UIBarButtonItemStyleDone target:self action:@selector(onDone)];

    if (self.isRoot) {
        NSDictionary *cfg = [FakeInfoBridge readMasterConfigPlist];
        NSDictionary *igMap = [cfg[@"ListIgnoreApps"] isKindOfClass:[NSDictionary class]] ? cfg[@"ListIgnoreApps"] : @{};
        NSArray *saved = [igMap[self.bundleId] isKindOfClass:[NSArray class]] ? igMap[self.bundleId] : @[];
        [self.sharedKeeps removeAllObjects];
        for (id it in saved) {
            if ([it isKindOfClass:[NSString class]] && [it length] > 0) {
                [self.sharedKeeps addObject:it];
            }
        }
    }

    // Banner hướng dẫn "Chọn thư mục cần giữ." + đường dẫn container
    UIView *hdr = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 64)];
    UIView *banner = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 36)];
    banner.backgroundColor = [UIColor systemBlueColor];
    banner.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UILabel *blbl = [[UILabel alloc] initWithFrame:CGRectMake(14, 0, self.view.bounds.size.width - 28, 36)];
    blbl.text = @"Chọn thư mục cần giữ khi Reset Data";
    blbl.textColor = [UIColor whiteColor];
    blbl.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    blbl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [banner addSubview:blbl];

    UILabel *plbl = [[UILabel alloc] initWithFrame:CGRectMake(14, 38, self.view.bounds.size.width - 28, 22)];
    NSString *fullDir = self.relativeDir.length > 0 ? [self.containerPath stringByAppendingPathComponent:self.relativeDir] : self.containerPath;
    plbl.text = fullDir ?: @"(Không có Data Container)";
    plbl.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    plbl.lineBreakMode = NSLineBreakByTruncatingHead;
    plbl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    if (@available(iOS 13.0, *)) plbl.textColor = [UIColor secondaryLabelColor];
    else plbl.textColor = [UIColor grayColor];

    [hdr addSubview:banner];
    [hdr addSubview:plbl];
    self.tableView.tableHeaderView = hdr;

    [self loadDirectory];
}

- (unsigned long long)folderSizeAtPath:(NSString *)path {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDir]) return 0;
    if (!isDir) {
        return [[fm attributesOfItemAtPath:path error:nil][NSFileSize] unsignedLongLongValue];
    }
    unsigned long long total = 0;
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:path];
    NSString *sub = nil;
    NSUInteger limit = 0;
    while ((sub = [en nextObject]) != nil && limit < 1500) {
        limit++;
        NSDictionary *at = [en fileAttributes];
        if ([at[NSFileType] isEqualToString:NSFileTypeRegular]) {
            total += [at[NSFileSize] unsignedLongLongValue];
        }
    }
    return total;
}

- (NSString *)formatSize:(unsigned long long)bytes {
    if (bytes == 0) return @"Zero KB";
    if (bytes < 1024) return [NSString stringWithFormat:@"%llu bytes", bytes];
    if (bytes < 1024 * 1024) return [NSString stringWithFormat:@"%.1f KB", (double)bytes / 1024.0];
    return [NSString stringWithFormat:@"%.1f MB", (double)bytes / (1024.0 * 1024.0)];
}

- (void)loadDirectory {
    if (self.containerPath.length == 0) {
        self.entries = @[];
        [self.tableView reloadData];
        return;
    }
    NSString *fullDir = self.relativeDir.length > 0 ? [self.containerPath stringByAppendingPathComponent:self.relativeDir] : self.containerPath;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *names = [[fm contentsOfDirectoryAtPath:fullDir error:nil] ?: @[] sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];

    NSMutableArray *list = [NSMutableArray array];
    for (NSString *n in names) {
        NSString *fp = [fullDir stringByAppendingPathComponent:n];
        BOOL isDir = NO;
        [fm fileExistsAtPath:fp isDirectory:&isDir];
        FolderEntry *e = [[FolderEntry alloc] init];
        e.name = n;
        e.relPath = self.relativeDir.length > 0 ? [self.relativeDir stringByAppendingPathComponent:n] : n;
        e.isDir = isDir;
        e.sizeBytes = [self folderSizeAtPath:fp];
        [list addObject:e];
    }
    self.entries = list;
    [self.tableView reloadData];
}

- (void)onToggleKeep:(UIButton *)sender {
    NSInteger row = sender.tag;
    if (row < 0 || row >= (NSInteger)self.entries.count) return;
    FolderEntry *e = self.entries[row];
    if ([self.sharedKeeps containsObject:e.relPath]) {
        [self.sharedKeeps removeObject:e.relPath];
    } else {
        [self.sharedKeeps addObject:e.relPath];
    }
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:row inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)onDone {
    NSMutableDictionary *cfg = [[FakeInfoBridge readMasterConfigPlist] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableDictionary *igMap = [cfg[@"ListIgnoreApps"] isKindOfClass:[NSDictionary class]]
        ? [cfg[@"ListIgnoreApps"] mutableCopy]
        : [NSMutableDictionary dictionary];
    NSArray *sortedKeeps = [[self.sharedKeeps allObjects] sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
    igMap[self.bundleId] = sortedKeeps;
    cfg[@"ListIgnoreApps"] = igMap;

    NSString *tmpPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@".tmp_fakeinfo_ignore.plist"];
    NSString *dstPath = @"/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist";
    NSData *binData = [NSPropertyListSerialization dataWithPropertyList:cfg format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    if (binData && [binData writeToFile:tmpPath atomically:YES]) {
        NSString *cmd = [NSString stringWithFormat:@"write_file_mv:%@|%@", tmpPath, dstPath];
        [FakeInfoBridge runCoreCommand:cmd completion:^(NSDictionary *result, NSString *raw, NSError *error) {
            if (result && [result[@"status"] isEqualToString:@"success"]) {
                // Pop back to AppListViewController
                NSArray *vcs = self.navigationController.viewControllers;
                UIViewController *target = nil;
                for (UIViewController *vc in vcs) {
                    if (![vc isKindOfClass:[KeepFoldersViewController class]]) target = vc;
                }
                if (target) [self.navigationController popToViewController:target animated:YES];
                else [self.navigationController popViewControllerAnimated:YES];
            } else {
                UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Lỗi lưu thư mục giữ" message:(error.localizedDescription ?: raw) preferredStyle:UIAlertControllerStyleAlert];
                [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:ac animated:YES completion:nil];
            }
        }];
    }
}

#pragma mark - TableView

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.entries.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"KeepFolderCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
    }
    FolderEntry *e = self.entries[indexPath.row];
    BOOL kept = [self.sharedKeeps containsObject:e.relPath];

    cell.textLabel.text = [NSString stringWithFormat:@"%@ %@", e.isDir ? @"📁" : @"📄", e.name];
    cell.detailTextLabel.text = [self formatSize:e.sizeBytes];
    if (@available(iOS 13.0, *)) {
        cell.detailTextLabel.textColor = e.sizeBytes > 0 ? [UIColor systemBlueColor] : [UIColor systemOrangeColor];
    }

    UIButton *chk = [UIButton buttonWithType:UIButtonTypeSystem];
    chk.frame = CGRectMake(0, 0, 38, 38);
    chk.tag = indexPath.row;
    [chk setTitle:(kept ? @"☑️" : @"⬜️") forState:UIControlStateNormal];
    chk.titleLabel.font = [UIFont systemFontOfSize:22];
    [chk addTarget:self action:@selector(onToggleKeep:) forControlEvents:UIControlEventTouchUpInside];

    cell.accessoryView = chk;
    cell.selectionStyle = e.isDir ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    FolderEntry *e = self.entries[indexPath.row];
    if (!e.isDir) return;
    KeepFoldersViewController *sub = [[KeepFoldersViewController alloc] initWithBundleId:self.bundleId
                                                                            displayName:self.displayName
                                                                          containerPath:self.containerPath
                                                                            relativeDir:e.relPath
                                                                            sharedKeeps:self.sharedKeeps
                                                                                 isRoot:NO];
    [self.navigationController pushViewController:sub animated:YES];
}

@end
