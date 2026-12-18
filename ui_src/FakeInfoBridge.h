#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface FakeInfoBridge : NSObject

+ (NSString *)coreBinaryPath;
+ (void)runCoreCommand:(NSString *)command completion:(void (^)(NSDictionary * _Nullable result, NSString * _Nullable rawOutput, NSError * _Nullable error))completion;
+ (void)runProbeHelperWithCompletion:(void (^)(NSDictionary * _Nullable result, NSString * _Nullable rawOutput, NSError * _Nullable error))completion;
+ (nullable NSDictionary *)readMasterConfigPlist;
+ (NSDictionary *)readManagedAppsWK;
+ (BOOL)isKeyDictValidForCurrentDevice:(nullable NSDictionary *)dict
                                reason:(NSString * _Nullable * _Nullable)outReason
                            expiryText:(NSString * _Nullable * _Nullable)outExpText;
+ (BOOL)validateMasterKeyWithReason:(NSString * _Nullable * _Nullable)outReason
                         expiryText:(NSString * _Nullable * _Nullable)outExpText;
+ (void)performCleanRespring;

@end

NS_ASSUME_NONNULL_END
