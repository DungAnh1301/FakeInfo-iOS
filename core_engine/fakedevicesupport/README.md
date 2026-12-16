# CoreDeviceSupport.framework

Standalone ARM64 iOS framework (`@rpath/CoreDeviceSupport.framework/CoreDeviceSupport`) built in pure C11 / Objective-C ARC as a unified replacement for legacy device-profile libraries and `WebKitUAHook.dylib`.

## Directory Layout

- `CoreDeviceSupport.m` — Framework constructor entry point (`cds_framework_init`).
- `Config.h` / `Config.m` — Single-pass `dispatch_once` configuration loader into `CDSConfig` C struct (100% compatible with existing plist schema and `paths-deny` / `AppsCrash.plist`).
- `FishHook.h` / `FishHook.c` — Symbol pointer table rebinding (`__DATA` / `__DATA_CONST` lazy & non-lazy symbol pointers).
- `Hooks_C.h` / `Hooks_C.m` — C/POSIX/CoreFoundation/MobileGestalt/dyld wrappers (`cds_patch_c_apis`).
- `Hooks_ObjC.h` / `Hooks_ObjC.m` — Objective-C runtime method swizzles (`UIDevice`, `NSProcessInfo`, `UIScreen`, `CTCarrier`, `CTTelephonyNetworkInfo`, `NSTimeZone`, `NSLocale`, `NSBundle`, `NSMutableURLRequest`, `NEHotspotNetwork`, `CLLocationManager`, `NSFileManager`).
- `WebKitUA.h` / `WebKitUA.m` — Merged iOS 16+ `WKWebView` & `NSUserDefaults` User-Agent synchronization (`AWEWebViewDefaultUA`).
- `IDFV.h` / `IDFV.m` — Per-bundle persistent `identifierForVendor` UUID (`idfv_<bundleid>.txt`, automatically regenerated on container reset).
- `Info.plist` — Framework bundle metadata (`com.apple.CoreDeviceSupport`).
- `Makefile` — Builds, strips (`-fvisibility=hidden` + `strip -x`), ad-hoc signs, and verifies zero forbidden dependencies/symbols/strings.

## Build & Verify (macOS with Xcode iPhoneOS SDK)

```bash
cd core_engine/fakedevicesupport
make clean && make all && make verify
```

Output: `core_engine/fakedevicesupport/build/CoreDeviceSupport.framework/`

## Key Improvements Over Legacy Library

1. **Zero external runtime dependencies:** No `CydiaSubstrate.framework`, no inline `.text` patching, and `FakeInjector` automatically detects `need_substrate = 0`.
2. **Fixes all 3 `DeviceProbe` gaps:**
   - `CFNetwork.CFBundleVersion` & `WebKit.CFBundleVersion` via `NSBundle` + `CFBundleGetValueForInfoDictionaryKey` / `CFBundleGetInfoDictionary`.
   - `MobileGestalt` (`ProductType`, `HardwarePlatform`, `BuildVersion`, `MarketingName`, `SerialNumber`, `UniqueDeviceID`, `UniqueChipID`, `IMEI`, `IMEI2`, `MEID`, `WifiAddress`, `BluetoothAddress`, `PlatformUUID`) via GOT rebinding + dynamic lookup interception (100% user-mode on TrollStore).
   - `CTTelephonyNetworkInfo.serviceCurrentRadioAccessTechnology` + `serviceSubscriberCellularProviders` (iOS 12+ API) and exact `hw.memsize` (`fakeMemorySize * 1024^3`).
3. **Single unified framework:** Includes `WebKitUA` in-process, requiring only 1 load command instead of 2 dylibs + `CydiaSubstrate.framework`.
