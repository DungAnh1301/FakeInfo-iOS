#import <UIKit/UIKit.h>

@interface KeepFoldersViewController : UITableViewController
- (instancetype)initWithBundleId:(NSString *)bundleId
                     displayName:(NSString *)displayName
                   containerPath:(NSString *)containerPath
                     relativeDir:(NSString *)relativeDir
                     sharedKeeps:(NSMutableSet<NSString *> *)sharedKeeps
                          isRoot:(BOOL)isRoot;
@end
