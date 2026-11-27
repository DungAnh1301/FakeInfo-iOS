#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface FakeInfoBridge : NSObject

+ (NSString *)coreBinaryPath;
+ (void)runCoreCommand:(NSString *)command completion:(void (^)(NSDictionary * _Nullable result, NSString * _Nullable rawOutput, NSError * _Nullable error))completion;
+ (nullable NSDictionary *)readMasterConfigPlist;

@end

NS_ASSUME_NONNULL_END
