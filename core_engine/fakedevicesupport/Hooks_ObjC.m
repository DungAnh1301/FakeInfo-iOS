#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreTelephony/CTCarrier.h>
#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <CoreLocation/CoreLocation.h>
#import <NetworkExtension/NetworkExtension.h>
#import <objc/runtime.h>
#import "Config.h"
#import "IDFV.h"
#import "Hooks_ObjC.h"
#include <time.h>

static void cds_swizzle_instance(Class cls, SEL origSel, SEL swizSel) {
    if (!cls || !origSel || !swizSel) return;
    Method m1 = class_getInstanceMethod(cls, origSel);
    Method m2 = class_getInstanceMethod(cls, swizSel);
    if (m1 && m2) {
        method_exchangeImplementations(m1, m2);
    }
}

static void cds_swizzle_class(Class cls, SEL origSel, SEL swizSel) {
    if (!cls || !origSel || !swizSel) return;
    Method m1 = class_getClassMethod(cls, origSel);
    Method m2 = class_getClassMethod(cls, swizSel);
    if (m1 && m2) {
        method_exchangeImplementations(m1, m2);
    }
}

#pragma mark - UIDevice

@implementation UIDevice (CDSDeviceProfile)

- (NSString *)cds_name {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeName && g_cds_cfg.fakeName[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeName];
    }
    return [self cds_name];
}

- (NSString *)cds_systemVersion {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeVersion && g_cds_cfg.fakeVersion[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeVersion];
    }
    return [self cds_systemVersion];
}

- (NSUUID *)cds_identifierForVendor {
    if (g_cds_cfg.enabled) {
        return cds_get_or_create_idfv();
    }
    return [self cds_identifierForVendor];
}

- (float)cds_batteryLevel {
    if (g_cds_cfg.enabled && g_cds_cfg.fakeBatteryLevel >= 0.0f) {
        return g_cds_cfg.fakeBatteryLevel;
    }
    return [self cds_batteryLevel];
}

- (UIDeviceBatteryState)cds_batteryState {
    if (g_cds_cfg.enabled && g_cds_cfg.fakeBatteryState > 0) {
        return (UIDeviceBatteryState)g_cds_cfg.fakeBatteryState;
    }
    return [self cds_batteryState];
}

@end

#pragma mark - NSProcessInfo

@implementation NSProcessInfo (CDSDeviceProfile)

- (NSOperatingSystemVersion)cds_operatingSystemVersion {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeVersion && g_cds_cfg.majorVer > 0) {
        NSOperatingSystemVersion v;
        v.majorVersion = g_cds_cfg.majorVer;
        v.minorVersion = g_cds_cfg.minorVer;
        v.patchVersion = g_cds_cfg.patchVer;
        return v;
    }
    return [self cds_operatingSystemVersion];
}

- (NSString *)cds_operatingSystemVersionString {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeVersion && g_cds_cfg.fakeVersion[0]) {
        if (g_cds_cfg.fakeVersionCode[0]) {
            return [NSString stringWithFormat:@"Version %s (Build %s)",
                    g_cds_cfg.fakeVersion, g_cds_cfg.fakeVersionCode];
        }
        return [NSString stringWithFormat:@"Version %s", g_cds_cfg.fakeVersion];
    }
    return [self cds_operatingSystemVersionString];
}

- (NSUInteger)cds_processorCount {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeCPUCores > 0) {
        return (NSUInteger)g_cds_cfg.fakeCPUCores;
    }
    return [self cds_processorCount];
}

- (NSUInteger)cds_activeProcessorCount {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeCPUCores > 0) {
        return (NSUInteger)g_cds_cfg.fakeCPUCores;
    }
    return [self cds_activeProcessorCount];
}

- (unsigned long long)cds_physicalMemory {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeMemoryGB > 0) {
        return (unsigned long long)g_cds_cfg.fakeMemoryGB * 1024ULL * 1024ULL * 1024ULL;
    }
    return [self cds_physicalMemory];
}

- (NSTimeInterval)cds_systemUptime {
    if (g_cds_cfg.enabled && g_cds_cfg.fakeBootTime > 0) {
        double now = (double)time(NULL);
        double up = now - (double)g_cds_cfg.fakeBootTime;
        if (up > 60.0) return up;
    }
    return [self cds_systemUptime];
}

@end

#pragma mark - UIScreen

@implementation UIScreen (CDSDeviceProfile)

- (CGRect)cds_bounds {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0) {
        return CGRectMake(0, 0, g_cds_cfg.fakeScreenWidth, g_cds_cfg.fakeScreenHeight);
    }
    return [self cds_bounds];
}

- (CGFloat)cds_scale {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize && g_cds_cfg.fakeScreenScale > 0) {
        return (CGFloat)g_cds_cfg.fakeScreenScale;
    }
    return [self cds_scale];
}

- (CGRect)cds_nativeBounds {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0 && g_cds_cfg.fakeScreenScale > 0) {
        return CGRectMake(0, 0,
                          g_cds_cfg.fakeScreenWidth * g_cds_cfg.fakeScreenScale,
                          g_cds_cfg.fakeScreenHeight * g_cds_cfg.fakeScreenScale);
    }
    return [self cds_nativeBounds];
}

- (CGFloat)cds_nativeScale {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeScreenSize && g_cds_cfg.fakeScreenScale > 0) {
        return (CGFloat)g_cds_cfg.fakeScreenScale;
    }
    return [self cds_nativeScale];
}

@end

#pragma mark - CTCarrier & CTTelephonyNetworkInfo

@interface CDSVirtualCarrier : CTCarrier
@end

@implementation CDSVirtualCarrier
- (NSString *)carrierName {
    return g_cds_cfg.fakeCarrier[0] ? [NSString stringWithUTF8String:g_cds_cfg.fakeCarrier] : nil;
}
- (NSString *)mobileCountryCode {
    return g_cds_cfg.fakeCarrierCountry[0] ? [NSString stringWithUTF8String:g_cds_cfg.fakeCarrierCountry] : nil;
}
- (NSString *)mobileNetworkCode {
    return g_cds_cfg.fakeCarrierNetwork[0] ? [NSString stringWithUTF8String:g_cds_cfg.fakeCarrierNetwork] : nil;
}
- (NSString *)isoCountryCode {
    return g_cds_cfg.fakeCarrierISO[0] ? [NSString stringWithUTF8String:g_cds_cfg.fakeCarrierISO] : nil;
}
- (BOOL)allowsVOIP {
    return YES;
}
@end

@implementation CTCarrier (CDSDeviceProfile)

- (NSString *)cds_carrierName {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrier[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeCarrier];
    }
    return [self cds_carrierName];
}

- (NSString *)cds_mobileCountryCode {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrierCountry[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeCarrierCountry];
    }
    return [self cds_mobileCountryCode];
}

- (NSString *)cds_mobileNetworkCode {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrierNetwork[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeCarrierNetwork];
    }
    return [self cds_mobileNetworkCode];
}

- (NSString *)cds_isoCountryCode {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrierISO[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeCarrierISO];
    }
    return [self cds_isoCountryCode];
}

@end

@implementation CTTelephonyNetworkInfo (CDSDeviceProfile)

- (NSDictionary<NSString *, NSString *> *)cds_serviceCurrentRadioAccessTechnology {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrierAccTech[0]) {
        NSString *tech = [NSString stringWithUTF8String:g_cds_cfg.fakeCarrierAccTech];
        return @{ @"0000000100000001": tech };
    }
    return [self cds_serviceCurrentRadioAccessTechnology];
}

- (NSString *)cds_currentRadioAccessTechnology {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrierAccTech[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeCarrierAccTech];
    }
    return [self cds_currentRadioAccessTechnology];
}

- (NSDictionary<NSString *, CTCarrier *> *)cds_serviceSubscriberCellularProviders {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrier[0]) {
        static CDSVirtualCarrier *carrier = nil;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            carrier = [[CDSVirtualCarrier alloc] init];
        });
        if (carrier) {
            return @{ @"0000000100000001": carrier };
        }
    }
    return [self cds_serviceSubscriberCellularProviders];
}

- (CTCarrier *)cds_subscriberCellularProvider {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeCarrier && g_cds_cfg.fakeCarrier[0]) {
        static CDSVirtualCarrier *carrier = nil;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            carrier = [[CDSVirtualCarrier alloc] init];
        });
        if (carrier) return carrier;
    }
    return [self cds_subscriberCellularProvider];
}

@end

#pragma mark - NSTimeZone & NSLocale

@implementation NSTimeZone (CDSDeviceProfile)

+ (NSTimeZone *)cds_localTimeZone {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeTimeZone && g_cds_cfg.fakeTimeZoneID[0]) {
        NSString *tzName = [NSString stringWithUTF8String:g_cds_cfg.fakeTimeZoneID];
        NSTimeZone *tz = [NSTimeZone timeZoneWithName:tzName];
        if (tz) return tz;
    }
    return [self cds_localTimeZone];
}

+ (NSTimeZone *)cds_systemTimeZone {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeTimeZone && g_cds_cfg.fakeTimeZoneID[0]) {
        NSString *tzName = [NSString stringWithUTF8String:g_cds_cfg.fakeTimeZoneID];
        NSTimeZone *tz = [NSTimeZone timeZoneWithName:tzName];
        if (tz) return tz;
    }
    return [self cds_systemTimeZone];
}

@end

@implementation NSLocale (CDSDeviceProfile)

+ (NSArray<NSString *> *)cds_preferredLanguages {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeLanguage && g_cds_cfg.fakeCarrierISO[0]) {
        NSString *iso = [[NSString stringWithUTF8String:g_cds_cfg.fakeCarrierISO] uppercaseString];
        return @[ [NSString stringWithFormat:@"en-%@", iso] ];
    }
    return [self cds_preferredLanguages];
}

- (NSString *)cds_localeIdentifier {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeLocale && g_cds_cfg.fakeCarrierISO[0]) {
        NSString *iso = [[NSString stringWithUTF8String:g_cds_cfg.fakeCarrierISO] uppercaseString];
        if ([iso isEqualToString:@"US"]) return @"en_US";
        return [NSString stringWithFormat:@"en_%@", iso];
    }
    return [self cds_localeIdentifier];
}

- (NSString *)cds_countryCode {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeLocale && g_cds_cfg.fakeCarrierISO[0]) {
        return [[NSString stringWithUTF8String:g_cds_cfg.fakeCarrierISO] uppercaseString];
    }
    return [self cds_countryCode];
}

@end

#pragma mark - NSBundle (CFNetwork & WebKit CFBundleVersion fix)

@implementation NSBundle (CDSDeviceProfile)

- (NSDictionary<NSString *, id> *)cds_infoDictionary {
    NSDictionary<NSString *, id> *orig = [self cds_infoDictionary];
    if (!g_cds_cfg.enabled || !g_cds_cfg.optFakeVersion || ![orig isKindOfClass:[NSDictionary class]]) {
        return orig;
    }

    NSString *bid = orig[@"CFBundleIdentifier"];
    if ([bid isKindOfClass:[NSString class]]) {
        if ([bid isEqualToString:@"com.apple.CFNetwork"] && g_cds_cfg.fakeCFNetwork[0]) {
            NSMutableDictionary *mut = [orig mutableCopy];
            mut[@"CFBundleVersion"] = [NSString stringWithUTF8String:g_cds_cfg.fakeCFNetwork];
            return mut;
        }
        if ([bid isEqualToString:@"com.apple.WebKit"] && g_cds_cfg.fakeAppleWebKit[0]) {
            NSMutableDictionary *mut = [orig mutableCopy];
            mut[@"CFBundleVersion"] = [NSString stringWithUTF8String:g_cds_cfg.fakeAppleWebKit];
            return mut;
        }
    }
    return orig;
}

- (id)cds_objectForInfoDictionaryKey:(NSString *)key {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeVersion &&
        [key isKindOfClass:[NSString class]] && [key isEqualToString:@"CFBundleVersion"]) {
        NSDictionary<NSString *, id> *orig = [self cds_infoDictionary];
        NSString *bid = [orig isKindOfClass:[NSDictionary class]] ? orig[@"CFBundleIdentifier"] : nil;
        if ([bid isKindOfClass:[NSString class]]) {
            if ([bid isEqualToString:@"com.apple.CFNetwork"] && g_cds_cfg.fakeCFNetwork[0]) {
                return [NSString stringWithUTF8String:g_cds_cfg.fakeCFNetwork];
            }
            if ([bid isEqualToString:@"com.apple.WebKit"] && g_cds_cfg.fakeAppleWebKit[0]) {
                return [NSString stringWithUTF8String:g_cds_cfg.fakeAppleWebKit];
            }
        }
    }
    return [self cds_objectForInfoDictionaryKey:key];
}

@end

#pragma mark - NSMutableURLRequest (CFNetwork User-Agent header consistency)

static NSString *cds_rewrite_cfnetwork_ua(NSString *ua) {
    if (!g_cds_cfg.enabled || !g_cds_cfg.optFakeVersion || ![ua isKindOfClass:[NSString class]]) return ua;
    if ([ua rangeOfString:@"CFNetwork/"].location == NSNotFound) return ua;

    static NSRegularExpression *reCFN = nil;
    static NSRegularExpression *reDar = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        reCFN = [NSRegularExpression regularExpressionWithPattern:@"CFNetwork/[0-9.]+" options:0 error:nil];
        reDar = [NSRegularExpression regularExpressionWithPattern:@"Darwin/[0-9.]+" options:0 error:nil];
    });

    NSString *res = ua;
    if (reCFN && g_cds_cfg.fakeCFNetwork[0]) {
        NSString *rep = [NSString stringWithFormat:@"CFNetwork/%s", g_cds_cfg.fakeCFNetwork];
        res = [reCFN stringByReplacingMatchesInString:res options:0 range:NSMakeRange(0, res.length) withTemplate:rep];
    }
    if (reDar && g_cds_cfg.fakeDarwinRel[0]) {
        NSString *rep = [NSString stringWithFormat:@"Darwin/%s", g_cds_cfg.fakeDarwinRel];
        res = [reDar stringByReplacingMatchesInString:res options:0 range:NSMakeRange(0, res.length) withTemplate:rep];
    }
    return res;
}

@implementation NSMutableURLRequest (CDSDeviceProfile)

- (void)cds_setValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    if (field && [field caseInsensitiveCompare:@"User-Agent"] == NSOrderedSame && value) {
        value = cds_rewrite_cfnetwork_ua(value);
    }
    [self cds_setValue:value forHTTPHeaderField:field];
}

@end

#pragma mark - NEHotspotNetwork & CLLocationManager & NSFileManager

@implementation NEHotspotNetwork (CDSDeviceProfile)

- (NSString *)cds_SSID {
    if (g_cds_cfg.enabled && g_cds_cfg.fakeSSID[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeSSID];
    }
    return [self cds_SSID];
}

- (NSString *)cds_BSSID {
    if (g_cds_cfg.enabled && g_cds_cfg.fakeBSSID[0]) {
        return [NSString stringWithUTF8String:g_cds_cfg.fakeBSSID];
    }
    return [self cds_BSSID];
}

@end

@implementation CLLocationManager (CDSDeviceProfile)

- (CLLocation *)cds_location {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeLocation &&
        (g_cds_cfg.fakeLat != 0.0 || g_cds_cfg.fakeLon != 0.0)) {
        return [[CLLocation alloc] initWithLatitude:g_cds_cfg.fakeLat longitude:g_cds_cfg.fakeLon];
    }
    return [self cds_location];
}

@end

@implementation NSFileManager (CDSDeviceProfile)

- (BOOL)cds_fileExistsAtPath:(NSString *)path {
    if (path.length > 0 && cds_is_path_denied([path UTF8String])) {
        return NO;
    }
    return [self cds_fileExistsAtPath:path];
}

- (BOOL)cds_fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)isDirectory {
    if (path.length > 0 && cds_is_path_denied([path UTF8String])) {
        if (isDirectory) *isDirectory = NO;
        return NO;
    }
    return [self cds_fileExistsAtPath:path isDirectory:isDirectory];
}

- (NSArray<NSString *> *)cds_contentsOfDirectoryAtPath:(NSString *)path error:(NSError **)error {
    if (path.length > 0 && cds_is_path_denied([path UTF8String])) {
        if (error) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:nil];
        }
        return nil;
    }
    return [self cds_contentsOfDirectoryAtPath:path error:error];
}

@end

void cds_install_objc_hooks(void) {
    if (!g_cds_cfg.enabled) return;

    /* UIDevice */
    Class devCls = [UIDevice class];
    cds_swizzle_instance(devCls, @selector(name), @selector(cds_name));
    cds_swizzle_instance(devCls, @selector(systemVersion), @selector(cds_systemVersion));
    cds_swizzle_instance(devCls, @selector(identifierForVendor), @selector(cds_identifierForVendor));
    cds_swizzle_instance(devCls, @selector(batteryLevel), @selector(cds_batteryLevel));
    cds_swizzle_instance(devCls, @selector(batteryState), @selector(cds_batteryState));

    /* NSProcessInfo */
    Class piCls = [NSProcessInfo class];
    cds_swizzle_instance(piCls, @selector(operatingSystemVersion), @selector(cds_operatingSystemVersion));
    cds_swizzle_instance(piCls, @selector(operatingSystemVersionString), @selector(cds_operatingSystemVersionString));
    cds_swizzle_instance(piCls, @selector(processorCount), @selector(cds_processorCount));
    cds_swizzle_instance(piCls, @selector(activeProcessorCount), @selector(cds_activeProcessorCount));
    cds_swizzle_instance(piCls, @selector(physicalMemory), @selector(cds_physicalMemory));
    cds_swizzle_instance(piCls, @selector(systemUptime), @selector(cds_systemUptime));

    /* UIScreen (only when optFakeScreenSize is explicitly enabled) */
    if (g_cds_cfg.optFakeScreenSize) {
        Class scrCls = [UIScreen class];
        cds_swizzle_instance(scrCls, @selector(bounds), @selector(cds_bounds));
        cds_swizzle_instance(scrCls, @selector(scale), @selector(cds_scale));
        cds_swizzle_instance(scrCls, @selector(nativeBounds), @selector(cds_nativeBounds));
        cds_swizzle_instance(scrCls, @selector(nativeScale), @selector(cds_nativeScale));
    }

    /* CoreTelephony */
    if (g_cds_cfg.optFakeCarrier) {
        Class carCls = [CTCarrier class];
        cds_swizzle_instance(carCls, @selector(carrierName), @selector(cds_carrierName));
        cds_swizzle_instance(carCls, @selector(mobileCountryCode), @selector(cds_mobileCountryCode));
        cds_swizzle_instance(carCls, @selector(mobileNetworkCode), @selector(cds_mobileNetworkCode));
        cds_swizzle_instance(carCls, @selector(isoCountryCode), @selector(cds_isoCountryCode));

        Class netCls = [CTTelephonyNetworkInfo class];
        cds_swizzle_instance(netCls, @selector(serviceCurrentRadioAccessTechnology), @selector(cds_serviceCurrentRadioAccessTechnology));
        cds_swizzle_instance(netCls, @selector(currentRadioAccessTechnology), @selector(cds_currentRadioAccessTechnology));
        cds_swizzle_instance(netCls, @selector(serviceSubscriberCellularProviders), @selector(cds_serviceSubscriberCellularProviders));
        cds_swizzle_instance(netCls, @selector(subscriberCellularProvider), @selector(cds_subscriberCellularProvider));
    }

    /* NSTimeZone & NSLocale */
    if (g_cds_cfg.optFakeTimeZone) {
        Class tzCls = [NSTimeZone class];
        cds_swizzle_class(tzCls, @selector(localTimeZone), @selector(cds_localTimeZone));
        cds_swizzle_class(tzCls, @selector(systemTimeZone), @selector(cds_systemTimeZone));
    }
    if (g_cds_cfg.optFakeLocale || g_cds_cfg.optFakeLanguage) {
        Class locCls = [NSLocale class];
        cds_swizzle_class(locCls, @selector(preferredLanguages), @selector(cds_preferredLanguages));
        cds_swizzle_instance(locCls, @selector(localeIdentifier), @selector(cds_localeIdentifier));
        cds_swizzle_instance(locCls, @selector(countryCode), @selector(cds_countryCode));
    }

    /* NSBundle (CFNetwork + WebKit CFBundleVersion) */
    Class bndCls = [NSBundle class];
    cds_swizzle_instance(bndCls, @selector(infoDictionary), @selector(cds_infoDictionary));
    cds_swizzle_instance(bndCls, @selector(objectForInfoDictionaryKey:), @selector(cds_objectForInfoDictionaryKey:));

    /* NSMutableURLRequest */
    Class reqCls = [NSMutableURLRequest class];
    cds_swizzle_instance(reqCls, @selector(setValue:forHTTPHeaderField:), @selector(cds_setValue:forHTTPHeaderField:));

    /* NEHotspotNetwork */
    Class hsCls = NSClassFromString(@"NEHotspotNetwork");
    if (hsCls) {
        cds_swizzle_instance(hsCls, @selector(SSID), @selector(cds_SSID));
        cds_swizzle_instance(hsCls, @selector(BSSID), @selector(cds_BSSID));
    }

    /* CLLocationManager */
    if (g_cds_cfg.optFakeLocation) {
        Class locMgr = [CLLocationManager class];
        cds_swizzle_instance(locMgr, @selector(location), @selector(cds_location));
    }

    /* NSFileManager */
    Class fmCls = [NSFileManager class];
    cds_swizzle_instance(fmCls, @selector(fileExistsAtPath:), @selector(cds_fileExistsAtPath:));
    cds_swizzle_instance(fmCls, @selector(fileExistsAtPath:isDirectory:), @selector(cds_fileExistsAtPath:isDirectory:));
    cds_swizzle_instance(fmCls, @selector(contentsOfDirectoryAtPath:error:), @selector(cds_contentsOfDirectoryAtPath:error:));
}
