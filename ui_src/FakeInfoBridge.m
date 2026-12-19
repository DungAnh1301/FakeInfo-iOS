#import "FakeInfoBridge.h"
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <spawn.h>
#include <sys/wait.h>
#include <sys/utsname.h>
#include <unistd.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <errno.h>

extern char **environ;

@implementation FakeInfoBridge

+ (NSString *)coreBinaryPath {
    NSString *bundleDir = [[NSBundle mainBundle] bundlePath];
    NSString *corePath = [bundleDir stringByAppendingPathComponent:@"FakeInfoCore"];
    if ([[NSFileManager defaultManager] isExecutableFileAtPath:corePath]) {
        return corePath;
    }
    return [bundleDir stringByAppendingPathComponent:@"DelInfo"];
}

+ (void)runCoreCommand:(NSString *)command completion:(void (^)(NSDictionary * _Nullable, NSString * _Nullable, NSError * _Nullable))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *binPath = [self coreBinaryPath];
        if (![[NSFileManager defaultManager] isExecutableFileAtPath:binPath]) {
            NSError *err = [NSError errorWithDomain:@"FakeInfo" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"Không tìm thấy FakeInfoCore trong bundle"}];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, nil, err);
            });
            return;
        }

        int pipefd[2];
        if (pipe(pipefd) != 0) {
            NSError *err = [NSError errorWithDomain:@"FakeInfo" code:-2 userInfo:@{NSLocalizedDescriptionKey: @"pipe() thất bại"}];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, nil, err);
            });
            return;
        }
        fcntl(pipefd[0], F_SETFD, FD_CLOEXEC);
        fcntl(pipefd[1], F_SETFD, FD_CLOEXEC);

        posix_spawn_file_actions_t actions;
        posix_spawn_file_actions_init(&actions);
        posix_spawn_file_actions_addclose(&actions, pipefd[0]);
        posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDOUT_FILENO);
        posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDERR_FILENO);
        posix_spawn_file_actions_addclose(&actions, pipefd[1]);

        const char *cBin = [binPath fileSystemRepresentation];
        const char *cCmd = [command UTF8String] ?: "";
        char *const argv[] = {(char *)cBin, (char *)"exec_root_cmd", (char *)cCmd, NULL};

        pid_t pid = -1;
        int rc = posix_spawn(&pid, cBin, &actions, NULL, argv, environ);
        posix_spawn_file_actions_destroy(&actions);
        close(pipefd[1]);

        NSMutableData *outData = [NSMutableData data];
        if (rc == 0 && pid > 0) {
            char buf[4096];
            ssize_t n;
            while ((n = read(pipefd[0], buf, sizeof(buf))) > 0) {
                [outData appendBytes:buf length:(NSUInteger)n];
            }
            int status = 0;
            waitpid(pid, &status, 0);
        }
        close(pipefd[0]);

        NSString *raw = [[NSString alloc] initWithData:outData encoding:NSUTF8StringEncoding] ?: @"";
        NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

        NSDictionary *parsed = nil;
        NSError *jsonErr = nil;
        NSRange braceRange = [trimmed rangeOfString:@"{"];
        if (braceRange.location != NSNotFound) {
            NSString *jsonSub = [trimmed substringFromIndex:braceRange.location];
            NSData *jData = [jsonSub dataUsingEncoding:NSUTF8StringEncoding];
            if (jData) {
                id obj = [NSJSONSerialization JSONObjectWithData:jData options:0 error:&jsonErr];
                if ([obj isKindOfClass:[NSDictionary class]]) {
                    parsed = (NSDictionary *)obj;
                }
            }
        }

        NSError *finalErr = nil;
        if (rc != 0) {
            finalErr = [NSError errorWithDomain:@"FakeInfo" code:rc userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"posix_spawn lỗi %d", rc]}];
        } else if (!parsed) {
            finalErr = jsonErr ?: [NSError errorWithDomain:@"FakeInfo" code:-3 userInfo:@{NSLocalizedDescriptionKey: trimmed.length > 0 ? trimmed : @"Không có dữ liệu JSON trả về"}];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(parsed, trimmed, finalErr);
        });
    });
}

+ (nullable NSDictionary *)readMasterConfigPlist {
    NSString *path = @"/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist";
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:path];
    return [dict isKindOfClass:[NSDictionary class]] ? dict : nil;
}

+ (NSDictionary *)readManagedAppsWK {
    NSString *wkPath = @"/private/var/mobile/Media/DelInfo/managed_apps_wk.json";
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:wkPath]) {
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        [self runCoreCommand:@"get_apps" completion:^(NSDictionary * _Nullable result, NSString * _Nullable rawOutput, NSError * _Nullable error) {
            (void)result;
            (void)rawOutput;
            (void)error;
            dispatch_semaphore_signal(sem);
        }];
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)));
    }
    NSData *data = [NSData dataWithContentsOfFile:wkPath];
    if (data.length > 0) {
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([obj isKindOfClass:[NSDictionary class]]) {
            NSDictionary *d = (NSDictionary *)obj;
            NSArray *r = [d[@"reset_apps"] isKindOfClass:[NSArray class]] ? d[@"reset_apps"] : @[];
            NSArray *ret = [d[@"retention_apps"] isKindOfClass:[NSArray class]] ? d[@"retention_apps"] : @[];
            return @{@"reset_apps": r, @"retention_apps": ret};
        }
    }
    NSDictionary *cfg = [self readMasterConfigPlist];
    NSArray *r = [cfg[@"ListAppResetWK"] isKindOfClass:[NSArray class]] ? cfg[@"ListAppResetWK"] : @[];
    NSArray *ret = [cfg[@"ListAppRetentionWK"] isKindOfClass:[NSArray class]] ? cfg[@"ListAppRetentionWK"] : @[];
    return @{@"reset_apps": r, @"retention_apps": ret};
}

+ (BOOL)isKeyDictValidForCurrentDevice:(nullable NSDictionary *)dict
                                reason:(NSString * _Nullable * _Nullable)outReason
                            expiryText:(NSString * _Nullable * _Nullable)outExpText {
    if (![dict isKindOfClass:[NSDictionary class]]) {
        if (outReason) *outReason = @"Chưa đọc được file cấu hình XoaInfoConfig.plist";
        if (outExpText) *outExpText = nil;
        return NO;
    }

    id rawP1 = dict[@"Packaged"];
    long long expTs = [rawP1 respondsToSelector:@selector(longLongValue)] ? [rawP1 longLongValue] : 0;
    NSString *p6 = [dict[@"Packaged6"] isKindOfClass:[NSString class]] ? dict[@"Packaged6"] : @"";

    if (expTs <= 0 || p6.length < 40) {
        if (outReason) *outReason = @"Key Packaged đang trống hoặc đã bị XoaInfo.app xoá mất";
        if (outExpText) *outExpText = nil;
        return NO;
    }

    if ([p6 hasPrefix:@"AwEDHh/4Y+YC9DVO"]) {
        if (outReason) *outReason = @"Đang là Key mẫu mặc định (chưa kích hoạt Key cho máy)";
        if (outExpText) *outExpText = nil;
        return NO;
    }

    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"dd/MM/yyyy";
    NSString *expStr = [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)expTs]] ?: @"";
    if (outExpText) *outExpText = expStr;

    long long nowTs = (long long)[[NSDate date] timeIntervalSince1970];
    if (expTs <= nowTs) {
        if (outReason) *outReason = [NSString stringWithFormat:@"Key Packaged đã hết hạn (%@)", expStr];
        return NO;
    }

    struct utsname sysInfo;
    if (uname(&sysInfo) == 0) {
        NSString *hwModel = [NSString stringWithCString:sysInfo.machine encoding:NSUTF8StringEncoding] ?: @"";
        NSString *rm = [dict[@"realModel"] isKindOfClass:[NSString class]] ? dict[@"realModel"] : @"";
        if (([hwModel hasPrefix:@"iPhone"] || [hwModel hasPrefix:@"iPad"]) &&
            rm.length > 0 && ![rm isEqualToString:hwModel]) {
            if (outReason) *outReason = [NSString stringWithFormat:@"Key Packaged đang thuộc máy khác (%@ ≠ %@)", rm, hwModel];
            return NO;
        }
    }

    if (outReason) *outReason = nil;
    return YES;
}

+ (BOOL)validateMasterKeyWithReason:(NSString * _Nullable * _Nullable)outReason
                         expiryText:(NSString * _Nullable * _Nullable)outExpText {
    NSDictionary *cfg = [self readMasterConfigPlist];
    return [self isKeyDictValidForCurrentDevice:cfg reason:outReason expiryText:outExpText];
}

+ (void)runProbeHelperWithCompletion:(void (^)(NSDictionary * _Nullable, NSString * _Nullable, NSError * _Nullable))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *bundleDir = [[NSBundle mainBundle] bundlePath];
        NSString *binPath = [bundleDir stringByAppendingPathComponent:@"ProbeHelper.app/FakeProbeHelper"];
        if (![fm isExecutableFileAtPath:binPath]) {
            binPath = [bundleDir stringByAppendingPathComponent:@"FakeProbeHelper"];
        }
        if (![fm isExecutableFileAtPath:binPath]) {
            NSError *err = [NSError errorWithDomain:@"FakeInfo" code:-10 userInfo:@{NSLocalizedDescriptionKey: @"Không tìm thấy FakeProbeHelper trong bundle"}];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, nil, err);
            });
            return;
        }

        // Prepare isolated HOME sandbox with .cdscfg files so CoreDeviceSupport activates hooks cleanly
        NSString *probeHome = [NSTemporaryDirectory() stringByAppendingPathComponent:@"fakeprobe_home"];
        [fm removeItemAtPath:[probeHome stringByAppendingPathComponent:@"Documents/XoainfoConfig"] error:nil];
        NSString *cfgDir = [probeHome stringByAppendingPathComponent:@"Library/Caches/.cdscfg"];
        [fm createDirectoryAtPath:cfgDir withIntermediateDirectories:YES attributes:nil error:nil];

        NSDictionary *masterCfg = [self readMasterConfigPlist];
        NSMutableDictionary *tmpCfg = ([masterCfg isKindOfClass:[NSDictionary class]] && masterCfg.count > 0)
            ? [masterCfg mutableCopy] : [NSMutableDictionary dictionary];
        if (tmpCfg.count > 0) {
            NSMutableArray *rList = [tmpCfg[@"ListAppReset"] isKindOfClass:[NSArray class]]
                ? [tmpCfg[@"ListAppReset"] mutableCopy] : [NSMutableArray array];
            if (![rList containsObject:@"com.local.fakeprobehelper"]) {
                [rList addObject:@"com.local.fakeprobehelper"];
            }
            tmpCfg[@"ListAppReset"] = rList;
            NSData *binPlist = [NSPropertyListSerialization dataWithPropertyList:tmpCfg format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
            if (binPlist) {
                [binPlist writeToFile:[cfgDir stringByAppendingPathComponent:@"com.ienthach.XoaInfoConfig.plist"] atomically:YES];
            }
        }

        // Read live lsdidentifiers.plist (IDFA & TikTok IDFV) in unhooked parent process
        NSString *liveLsdIDFA = @"00000000-0000-0000-0000-000000000000";
        NSString *liveLsdIDFV = @"(chưa mở app / sẵn sàng cấp mới)";
        NSString *sysGrpRoot = @"/private/var/containers/Shared/SystemGroup";
        NSArray *grps = [fm contentsOfDirectoryAtPath:sysGrpRoot error:nil];
        for (NSString *g in grps) {
            NSString *cand = [[sysGrpRoot stringByAppendingPathComponent:g] stringByAppendingPathComponent:@"Library/Caches/com.apple.lsdidentifiers.plist"];
            if ([fm isReadableFileAtPath:cand]) {
                NSDictionary *lsd = [NSDictionary dictionaryWithContentsOfFile:cand];
                if ([lsd isKindOfClass:[NSDictionary class]]) {
                    if ([lsd[@"LSAdvertiserIdentifier"] isKindOfClass:[NSString class]]) {
                        liveLsdIDFA = lsd[@"LSAdvertiserIdentifier"];
                    }
                    NSDictionary *vendors = lsd[@"LSVendors"];
                    if ([vendors isKindOfClass:[NSDictionary class]]) {
                        for (NSString *vk in vendors) {
                            NSDictionary *vd = vendors[vk];
                            BOOL vmatch = ([vk rangeOfString:@"zhiliaoapp" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                                           [vk rangeOfString:@"musically" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                                           [vk rangeOfString:@"tiktok" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                                           [vk rangeOfString:@"MJ797D8U6F" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                                           [vk rangeOfString:@"ss.iphone" options:NSCaseInsensitiveSearch].location != NSNotFound);
                            if (!vmatch && [vd isKindOfClass:[NSDictionary class]] && [vd[@"LSApplications"] isKindOfClass:[NSArray class]]) {
                                for (id appBid in (NSArray *)vd[@"LSApplications"]) {
                                    if ([appBid isKindOfClass:[NSString class]] &&
                                        ([(NSString *)appBid rangeOfString:@"zhiliaoapp" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                                         [(NSString *)appBid rangeOfString:@"musically" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                                         [(NSString *)appBid rangeOfString:@"ss.iphone" options:NSCaseInsensitiveSearch].location != NSNotFound)) {
                                        vmatch = YES;
                                        break;
                                    }
                                }
                            }
                            if (vmatch && [vd isKindOfClass:[NSDictionary class]] && [vd[@"LSVendorIdentifier"] isKindOfClass:[NSString class]]) {
                                liveLsdIDFV = vd[@"LSVendorIdentifier"];
                                break;
                            }
                        }
                    }
                }
                break;
            }
        }
        NSDictionary *probeRef = @{
            @"cfg": tmpCfg,
            @"lsd_idfa": liveLsdIDFA,
            @"lsd_idfv": liveLsdIDFV
        };
        NSData *refData = [NSPropertyListSerialization dataWithPropertyList:probeRef format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        if (refData) {
            [refData writeToFile:[probeHome stringByAppendingPathComponent:@"Library/Caches/probe_expected.plist"] atomically:YES];
        }
        NSString *tplDir = [bundleDir stringByAppendingPathComponent:@"XoainfoConfig"];
        for (NSString *fn in @[@"paths-deny", @"AppsCrash.plist", @"RemoteClasses.plist"]) {
            NSString *src = [tplDir stringByAppendingPathComponent:fn];
            if ([fm fileExistsAtPath:src]) {
                NSString *dst = [cfgDir stringByAppendingPathComponent:fn];
                [fm removeItemAtPath:dst error:nil];
                [fm copyItemAtPath:src toPath:dst error:nil];
            }
        }

        int pipefd[2];
        if (pipe(pipefd) != 0) {
            NSError *err = [NSError errorWithDomain:@"FakeInfo" code:-11 userInfo:@{NSLocalizedDescriptionKey: @"pipe() thất bại"}];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, nil, err);
            });
            return;
        }
        fcntl(pipefd[0], F_SETFD, FD_CLOEXEC);
        fcntl(pipefd[1], F_SETFD, FD_CLOEXEC);

        // Build envp with isolated HOME + CFFIXED_USER_HOME
        NSMutableArray<NSString *> *envList = [NSMutableArray array];
        if (environ) {
            for (char **e = environ; *e != NULL; e++) {
                NSString *s = [NSString stringWithUTF8String:*e];
                if (!s) continue;
                if ([s hasPrefix:@"HOME="] || [s hasPrefix:@"CFFIXED_USER_HOME="]) continue;
                [envList addObject:s];
            }
        }
        [envList addObject:[NSString stringWithFormat:@"HOME=%@", probeHome]];
        [envList addObject:[NSString stringWithFormat:@"CFFIXED_USER_HOME=%@", probeHome]];

        char **envp = (char **)calloc(envList.count + 1, sizeof(char *));
        for (NSUInteger i = 0; i < envList.count; i++) {
            envp[i] = strdup([envList[i] UTF8String]);
        }

        posix_spawn_file_actions_t actions;
        posix_spawn_file_actions_init(&actions);
        posix_spawn_file_actions_addclose(&actions, pipefd[0]);
        posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDOUT_FILENO);
        posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDERR_FILENO);
        posix_spawn_file_actions_addclose(&actions, pipefd[1]);

        const char *cBin = [binPath fileSystemRepresentation];
        char *const argv[] = {(char *)cBin, NULL};

        pid_t pid = -1;
        int rc = posix_spawn(&pid, cBin, &actions, NULL, argv, envp);
        posix_spawn_file_actions_destroy(&actions);
        close(pipefd[1]);

        for (NSUInteger i = 0; i < envList.count; i++) free(envp[i]);
        free(envp);

        NSMutableData *outData = [NSMutableData data];
        BOOL timedOut = NO;
        if (rc == 0 && pid > 0) {
            int fl = fcntl(pipefd[0], F_GETFL, 0);
            if (fl >= 0) fcntl(pipefd[0], F_SETFL, fl | O_NONBLOCK);
            CFAbsoluteTime deadline = CFAbsoluteTimeGetCurrent() + 6.0;
            char buf[4096];
            while (1) {
                double remMs = (deadline - CFAbsoluteTimeGetCurrent()) * 1000.0;
                if (remMs <= 0.0) {
                    timedOut = YES;
                    kill(pid, SIGKILL);
                    break;
                }
                struct pollfd pfd;
                pfd.fd = pipefd[0];
                pfd.events = POLLIN | POLLHUP;
                pfd.revents = 0;
                int pr = poll(&pfd, 1, (int)(remMs > 250.0 ? 250 : remMs));
                if (pr > 0) {
                    ssize_t n = read(pipefd[0], buf, sizeof(buf));
                    if (n > 0) {
                        [outData appendBytes:buf length:(NSUInteger)n];
                    } else if (n == 0) {
                        break;
                    }
                } else if (pr < 0 && errno != EINTR) {
                    break;
                }
            }
            int status = 0;
            waitpid(pid, &status, 0);
        }
        close(pipefd[0]);

        NSString *raw = [[NSString alloc] initWithData:outData encoding:NSUTF8StringEncoding] ?: @"";
        NSDictionary *parsed = nil;
        NSError *jsonErr = nil;

        NSRange startR = [raw rangeOfString:@"FAKEPROBE_JSON_BEGIN"];
        NSRange endR = [raw rangeOfString:@"FAKEPROBE_JSON_END"];
        if (startR.location != NSNotFound && endR.location != NSNotFound && endR.location > NSMaxRange(startR)) {
            NSString *jsonSub = [[raw substringWithRange:NSMakeRange(NSMaxRange(startR), endR.location - NSMaxRange(startR))]
                                 stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            NSData *jData = [jsonSub dataUsingEncoding:NSUTF8StringEncoding];
            if (jData) {
                id obj = [NSJSONSerialization JSONObjectWithData:jData options:0 error:&jsonErr];
                if ([obj isKindOfClass:[NSDictionary class]]) {
                    parsed = (NSDictionary *)obj;
                }
            }
        }

        NSError *finalErr = nil;
        if (rc != 0) {
            finalErr = [NSError errorWithDomain:@"FakeInfo" code:rc userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"posix_spawn FakeProbeHelper lỗi %d", rc]}];
        } else if (!parsed) {
            NSString *reason = timedOut
                ? [NSString stringWithFormat:@"FakeProbeHelper quá thời gian (6s): %@", raw]
                : (raw.length > 0 ? raw : @"FakeProbeHelper không trả JSON");
            finalErr = jsonErr ?: [NSError errorWithDomain:@"FakeInfo" code:-12 userInfo:@{NSLocalizedDescriptionKey: reason}];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(parsed, raw, finalErr);
        });
    });
}

+ (void)performCleanRespring {
    // Official TrollStore / iOS 15-17 clean FrontBoardServices respring (never touches lsd or kills backboardd)
    dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_NOW);
    dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_NOW);
    Class clsRelaunch = objc_getClass("SBSRelaunchAction");
    Class clsFBS = objc_getClass("FBSSystemService");
    SEL selAction = NSSelectorFromString(@"actionWithReason:options:targetURL:");
    SEL selShared = NSSelectorFromString(@"sharedService");
    SEL selSend   = NSSelectorFromString(@"sendActions:withResult:");
    BOOL sentFBS = NO;
    if (clsRelaunch && clsFBS &&
        [(id)clsRelaunch respondsToSelector:selAction] &&
        [(id)clsFBS respondsToSelector:selShared]) {
        id action = ((id (*)(id, SEL, id, NSUInteger, id))objc_msgSend)(
            (id)clsRelaunch, selAction, @"respring", (NSUInteger)1, nil);
        id fbs = ((id (*)(id, SEL))objc_msgSend)((id)clsFBS, selShared);
        if (action && fbs && [fbs respondsToSelector:selSend]) {
            NSSet *actions = [NSSet setWithObject:action];
            ((void (*)(id, SEL, id, id))objc_msgSend)(fbs, selSend, actions, nil);
            sentFBS = YES;
        }
    }
    // 1.0s fallback to clean SpringBoard-only restart (0 lsd kill, 0 backboardd kill) if FrontBoard did not relaunch yet
    NSTimeInterval delaySec = sentFBS ? 1.0 : 0.05;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delaySec * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self runCoreCommand:@"respring" completion:^(NSDictionary * _Nullable r, NSString * _Nullable s, NSError * _Nullable e) {
            (void)r;
            (void)s;
            (void)e;
        }];
    });
}

@end
