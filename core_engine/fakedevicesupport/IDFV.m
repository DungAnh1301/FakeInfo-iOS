#import "IDFV.h"
#import <UIKit/UIKit.h>

/* 1:1 XoaInfo.app parity: IDFV is managed natively by iOS LaunchServices (lsd)
 * via LSApplicationWorkspace XPC without swizzling UIDevice.identifierForVendor. */
NSUUID *cds_get_or_create_idfv(void) {
    return [[UIDevice currentDevice] identifierForVendor];
}
