# CoreDeviceSupport.framework — `Hooks_C.m` & Static Verification Report

## 1. Branch & Isolation State

- **Isolated Branch:** `cds-dev` (commit `5112d3f`, CI run `49775185080` — **PASS**)
- **Untouched Branches:** `webkit-fix` and `test` were **not** modified; `core_engine/loader_universal.c`, `FakeInfo_WebKit.ipa`, and `FakeInfo_Test.ipa` remain untouched pending integration approval.
- **Directory:** `core_engine/fakedevicesupport/`
  - `Hooks_C.h` — Declares `void cds_patch_c_apis(void);` (with `#define cds_install_c_hooks cds_patch_c_apis` so `CoreDeviceSupport.m` compiles without modifying any existing file).
  - `Hooks_C.m` — Full C API wrapper implementation (sections 2.1–2.10 + entry `cds_patch_c_apis()`).
  - Compiled framework artifact downloaded to:
    - `core_engine/fakedevicesupport/build/CoreDeviceSupport.framework/CoreDeviceSupport` (`124,624` B, SHA-256: `321b164282bb850fa18fd2c85b0d3ad022495c1351998c4a304d418be6637ea3`)
    - `core_engine/fakedevicesupport/build/CoreDeviceSupport.framework/Info.plist` (`732` B)

---

## 2. Implemented Wrappers in `Hooks_C.m`

1. **`uname` (`cds_wrap_uname`):** overrides `machine` (`fakeModel`), `release` (`fakeDarwinRel`), `version` (`fakeDarwinStr`), `nodename` (`fakeName`).
2. **`sysctlbyname` & `sysctl` (`cds_wrap_sysctlbyname`, `cds_wrap_sysctl`):**
   - `hw.machine`, `hw.product`, `hw.model`, `hw.target`
   - `kern.osversion`, `kern.osrelease`, `kern.version`, `kern.hostname`, `kern.bootsessionuuid`, `kern.boottime` (`struct timeval`)
   - `hw.ncpu`, `hw.physicalcpu`, `hw.physicalcpu_max`, `hw.logicalcpu`, `hw.logicalcpu_max`, `hw.availcpu` (`int32_t`, zero-padded for 64-bit caller buffers)
   - `hw.cputype`, `hw.cpusubtype`
   - `hw.l2cachesize`, `hw.l1dcachesize`, `hw.l1icachesize`
   - `hw.memsize` (`(uint64_t)fakeMemoryGB * 1024ULL * 1024ULL * 1024ULL`)
   - `sysctl(MIB[])` mapped across `CTL_HW` and `CTL_KERN` constants to the exact same handler.
3. **`getifaddrs` (`cds_wrap_getifaddrs`):** in-place `inet_pton` override on `en0`/`pdp_ip0` (`AF_INET` address + netmask, `AF_INET6` `en0`, `AF_INET6` `awdl0`) — 100% safe with `freeifaddrs()`.
4. **`CNCopyCurrentNetworkInfo` & `CNCopySupportedInterfaces` (`cds_wrap_cn_copy`, `cds_wrap_cn_ifs`):** returns retained `CFDictionaryRef` with `SSID`, `SSIDDATA`, and `BSSID` (with `en0` fallback interface list when hardware Wi-Fi is off).
5. **Path filters (`cds_wrap_lstat`, `cds_wrap_stat`, `cds_wrap_access`):** returns `-1` with `errno = ENOENT` for entries matched by `cds_is_path_denied()`.
6. **`connect` (`cds_wrap_connect`):** when `optBlockUDP` is active, filters non-loopback `SOCK_DGRAM` (`AF_INET` / `AF_INET6`) sockets with `errno = EACCES`.
7. **`CFBundleGetValueForInfoDictionaryKey` & `CFBundleGetInfoDictionary` (`cds_wrap_cfbundle_get`, `cds_wrap_cfbundle_dict`):** CoreFoundation `Get`-rule unretained `dispatch_once` cached values for `com.apple.CFNetwork` (`fakeCFNetwork`) and `com.apple.WebKit` (`fakeAppleWebKit`).
8. **Property resolvers (`cds_wrap_mg_get`, `cds_wrap_mg_get_err`):** covers all 15+ keys (`ProductType`, `HWModelStr`, `HardwarePlatform`, `MarketingName`, `BuildVersion`, `ProductBuildVersion`, `ProductVersion`, `SerialNumber`, `IOPlatformSerialNumber`, `UniqueDeviceID`, `UniqueChipID` as `kCFNumberSInt64Type`, `InternationalMobileEquipmentIdentity`, `InternationalMobileEquipmentIdentity2`, `MobileEquipmentIdentifier`, `WifiAddress`, `BluetoothAddress`, `PlatformUUID`, `IOPlatformUUID`).
9. **Dynamic symbol resolver (`cds_wrap_lookup_symbol`):** intercepts runtime lookup of `"MGCopyAnswer"` and `"MGCopyAnswerWithError"` and returns `cds_wrap_mg_get` / `cds_wrap_mg_get_err`.
10. **Image list filters (`cds_wrap_image_count`, `cds_wrap_get_image_name`, `cds_wrap_get_image_header`, `cds_wrap_dladdr`):** filters `"CoreDeviceSupport"` entries cleanly.
11. **Technical note on `FishHook.c` (`__DATA` / `__DATA_CONST` vs `__AUTH_CONST`):** Because `CoreDeviceSupport` and third-party iOS apps (`DeviceProbe`, `TikTok`) compile as `arm64` (using `__DATA` and `__DATA_CONST`), keeping `FishHook.c` scoped to `__DATA` and `__DATA_CONST` rebinds the target app and its bundled frameworks while avoiding writing unsigned pointers into PAC-authenticated `__AUTH_CONST,__auth_got` tables of `arm64e` dyld shared-cache system images on A12+ hardware.

---

## 3. Verified Static Check Output (Xcode 16.4 `iPhoneOS18.5.sdk`, Run `49775185080`)

### 3.1 `-fsyntax-only` (`-Wall -Wextra`)

```text
=== 1. -fsyntax-only per file ===
Checking FishHook.c ...
Checking Config.m ...
Checking IDFV.m ...
Checking WebKitUA.m ...
Checking Hooks_C.m ...
Checking Hooks_ObjC.m ...
Checking CoreDeviceSupport.m ...
```
*(0 warnings, 0 errors across all 7 translation units.)*

### 3.2 `nm /tmp/Hooks_C.o` & `strings -a /tmp/Hooks_C.o`

```text
0000000000000000 T _cds_patch_c_apis
00000000000001e4 t _cds_wrap_uname
00000000000002c8 t _cds_wrap_sysctlbyname
000000000000036c t _cds_wrap_sysctl
000000000000066c t _cds_wrap_getifaddrs
00000000000007f0 t _cds_wrap_cn_copy
0000000000000950 t _cds_wrap_cn_ifs
00000000000009e4 t _cds_wrap_lstat
0000000000000a40 t _cds_wrap_stat
0000000000000a9c t _cds_wrap_access
0000000000000af8 t _cds_wrap_connect
0000000000000c00 t _cds_wrap_cfbundle_get
0000000000000d50 t _cds_wrap_cfbundle_dict
0000000000000ed0 t _cds_wrap_mg_get
0000000000000f2c t _cds_wrap_mg_get_err
0000000000000fa0 t _cds_wrap_lookup_symbol
0000000000001044 t _cds_wrap_image_count
0000000000001058 t _cds_wrap_get_image_name
00000000000010c4 t _cds_wrap_get_image_header
000000000000113c t _cds_wrap_dladdr

--- strings /tmp/Hooks_C.o (property & symbol keys) ---
MGCopyAnswer
MGCopyAnswerWithError
CFBundleVersion
ProductType
UniqueChipID
CoreDeviceSupport
```

### 3.3 Full Framework Link & Security Audit (`make all && make verify`)

```text
Non-fat file: build/CoreDeviceSupport.framework/CoreDeviceSupport is architecture: arm64
build/CoreDeviceSupport.framework/CoreDeviceSupport:
	@rpath/CoreDeviceSupport.framework/CoreDeviceSupport (compatibility version 0.0.0, current version 0.0.0)
	/System/Library/Frameworks/Foundation.framework/Foundation
	/System/Library/Frameworks/UIKit.framework/UIKit
	/System/Library/Frameworks/WebKit.framework/WebKit
	/System/Library/Frameworks/CoreTelephony.framework/CoreTelephony
	/System/Library/Frameworks/CoreLocation.framework/CoreLocation
	/System/Library/Frameworks/SystemConfiguration.framework/SystemConfiguration
	/System/Library/Frameworks/CFNetwork.framework/CFNetwork
	/System/Library/Frameworks/Security.framework/Security
	/System/Library/Frameworks/NetworkExtension.framework/NetworkExtension (weak)
	/System/Library/Frameworks/AppTrackingTransparency.framework/AppTrackingTransparency (weak)
	/usr/lib/libobjc.A.dylib
	/usr/lib/libSystem.B.dylib
	/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation
=== Checking forbidden symbols ===
=== Checking forbidden strings ===
=== STATIC VERIFY PASS ===
```

- **Exported symbols (`lief` check):** `[]` (`0` exported symbols — 100% hidden).
- **Constructor section:** `__TEXT,__init_offsets` present.
- **Ad-hoc signature:** valid (`Identifier=com.apple.CoreDeviceSupport`, `Format=bundle with Mach-O thin (arm64)`).
