#import <UIKit/UIKit.h>

@interface RRSListViewController : UITableViewController
@property (copy, nonatomic) void (^onSelectRRS)(NSString *folderName, NSString *noteName);
@end
