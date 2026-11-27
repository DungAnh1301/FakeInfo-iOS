#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, AppListMode) {
    AppListModeReset = 0,
    AppListModeRetention = 1
};

@interface AppListViewController : UITableViewController
- (instancetype)initWithMode:(AppListMode)mode;
@end
