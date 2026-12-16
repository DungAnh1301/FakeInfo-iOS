#import <Foundation/Foundation.h>
#import "Config.h"
#import "IDFV.h"
#import "Hooks_C.h"
#import "Hooks_ObjC.h"
#import "WebKitUA.h"

__attribute__((constructor))
static void cds_framework_init(void) {
    @autoreleasepool {
        cds_load_config_once();
        if (!g_cds_cfg.enabled) {
            return;
        }
        (void)cds_get_or_create_idfv();
        cds_install_c_hooks();
        cds_install_objc_hooks();
        cds_install_webkit_ua_hooks();
    }
}
