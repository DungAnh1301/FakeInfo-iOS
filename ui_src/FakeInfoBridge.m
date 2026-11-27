#import "FakeInfoBridge.h"
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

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

@end
