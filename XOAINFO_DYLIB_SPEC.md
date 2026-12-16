# XOAINFO_DYLIB_SPEC.md — Reverse-Engineering Specification of `XoaInfo.dylib`

> **Scope & Constraints:** Read-only static reverse-engineering of `resources/XoaInfo_fixed.dylib` (`3,139,203` bytes, ARM64e Mach-O) combined with live `DeviceProbe` verification on iPhone SE 2 (iOS 16.0, `iPhone12,8`, `20A362`) and `core_engine/WebKitUAHook.m` + `resources/XoainfoConfig/*`. No dylib code written; no workspace source files modified.
> **Evidence Contract:** Every offset, symbol, and decrypted string below was extracted directly via `lief` + `capstone` + static emulation of Hikari's unrolled decryptor blocks (`0x156aa4..0x185800` and secondary function blocks, recovering **905 plaintext strings / 18,546 decrypted bytes**). Any inferred item is explicitly marked *(suy luận)*.

---

## 1. Metadata & Cấu Trúc Binary

### 1.1 Các bản `XoaInfo.dylib` trong repo

| Đường dẫn | Kích thước | SHA-256 | Ghi chú |
| :--- | ---: | :--- | :--- |
| `resources/XoaInfo_fixed.dylib` | `3,139,203` B | `e9fc0dbab4ac4643807c8b6dd897920fbfe7e61d63e08926ec9d3091a16b2c7f` | Bản đang dùng đóng gói vào `FakeInfo_WebKit.ipa` (weak-linked thêm `@loader_path/WebKitUAHook.dylib` lúc CI build) |
| `resources/XoaInfo.dylib` | `3,139,226` B | `a905c3afcf816b446e315f2ebb670d7fbb85153681d1e47160851f83d0e68e9f` | Bản gốc trước patch |
| `xoainfo_hook/Payload/XoaInfo.app/XoaInfo.dylib` | `3,076,096` B | `58483c91cfcd7a31ddd3db65bd63c59cc32c8439527b08d009259c6f6adc64fa` | Bản giải nén từ `XoaInfo.ipa` gốc |

### 1.2 Header & Kiến trúc (`resources/XoaInfo_fixed.dylib`)

- **Magic / Format:** `MH_MAGIC_64` (`FILE_TYPE.DYLIB`), single-arch (không fat).
- **CPU / Subtype:** `CPU_TYPE_ARM64`, subtype `0x80000002` (`CPU_SUBTYPE_ARM64E` với Pointer Authentication — `pacibsp`/`retab`/`braa`/`__auth_stubs`/`__auth_got`).
- **Flags:** `0x110085` (`MH_NOUNDEFS | MH_DYLDLINK | MH_TWOLEVEL | MH_NO_REEXPORTED_DYLIBS | MH_APP_EXTENSION_SAFE`...).
- **Build Version (`LC_BUILD_VERSION`):** `PLATFORM_IOS`, `minos = 14.0.0`, `sdk = 16.4.0`.
- **`LC_ID_DYLIB` (Install Name gốc bị sót):**
  `/Library/MobileSubstrate/DynamicLibraries/XoaKeyChain_Troll.dylib`
  *(Đây là dấu vết jailbreak lộ trực tiếp trong Mach-O header khi app đích duyệt `_dyld_get_image_name` / Mach-O headers).*
- **Nguồn gốc code:** Chuỗi giải mã tại `0x265c32`, `0x269782`, `0x270b72`, `0x274352` cho thấy file gốc viết bằng Logos/Theos tên **`XoaKeyChain.xm`**.
- **Obfuscation:** Bọc **Hikari / OLLVM** cực nặng:
  - Control-Flow Flattening (CFF) bằng bảng nhảy `braa x0, x17` + lời gọi giả `bl #0x224590` (`ret`, được gọi **14,465 lần** trong `__text`).
  - String Encryption: `__TEXT,__cstring` chỉ còn `0x7f3` (`2,035` B — chủ yếu từ thư viện C/C++ như Dobby, fishhook, Reachability, ASIHTTPRequest, RNCryptor), còn toàn bộ chuỗi logic của tweak bị mã hóa trong `__DATA,__data` (`565 KB`) và giải mã bằng các khối `ldrb -> ALU -> strb` trải phẳng lúc runtime.
  - Symbol renaming: các hàm C++ export bị đổi thành chuỗi ngẫu nhiên 32 ký tự (`_CIDVAzxbLNBFVkMEmSZNVnbUuMmOEtED`, `_CfgpqjoGSoEPSxTXmESiDBnOzdeFRFYC`, ...), nhưng **vẫn giữ nguyên C++ mangled type signature** và **không bị strip toàn bộ** (còn nhiều export của Dobby, PSHook, ProxyChains, WebRTC orig pointers).

### 1.3 Segments & Sections

| Segment | VA | Size | Sections đáng chú ý |
| :--- | :--- | :--- | :--- |
| `__TEXT` | `0x0` | `0x23c000` | `__text` (`0x224130`), `__auth_stubs` (`0xf90`, 249 stubs), `__init_offsets` (`0x10`, 4 constructors), `__objc_methlist` (`0x1070`), `__objc_methname` (`0x612b`, 959 selectors), `__cstring` (`0x7f3`, 95 strings), `__objc_classname` (`0x140`) |
| `__DATA_CONST` | `0x23c000` | `0x4000` | `__auth_got` (`0x7d8`), `__got` (`0x148`), `__const` (`0xbb8`), `__cfstring` (`0x420`), `__objc_classlist` (`0x50`), `__objc_catlist` (`0x18`), `__objc_protolist` (`0x28`), `__objc_const` (`0x2650`) |
| `__DATA` | `0x240000` | `0xd4000` | `__objc_selrefs` (`0x1570`, 686 entries), `__objc_classrefs` (`0x1d0`, 58 entries), `__objc_data` (`0x320`), `__data` (`0x89ffa`, chứa 905+ chuỗi mã hóa & biến global), `__bss` (`0xd30`), `__common` (`0x44b28`) |
| `__LINKEDIT` | `0x314000` | `0x30000` | `DYLD_CHAINED_FIXUPS` (`off=0x2d0000`), `DYLD_EXPORTS_TRIE` (`off=0x2d2158`), `CODE_SIGNATURE` (`off=0x2ef000`, `sz=0xf679`) |

### 1.4 Linked Libraries (`LC_LOAD_DYLIB` / `LC_LOAD_WEAK_DYLIB`)

Không có `LC_REEXPORT_DYLIB` hay `LC_RPATH`. Danh sách 18 thư viện liên kết:
1. `/usr/lib/libz.1.dylib`
2. **`@executable_path/Frameworks/CydiaSubstrate.framework/CydiaSubstrate`** *(phụ thuộc cứng vào CydiaSubstrate — bề mặt bị TikTok v48+ phát hiện)*
3. `/System/Library/Frameworks/AppTrackingTransparency.framework/AppTrackingTransparency` *(WEAK)*
4. `/System/Library/Frameworks/CFNetwork.framework/CFNetwork`
5. `/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation`
6. `/System/Library/Frameworks/SystemConfiguration.framework/SystemConfiguration`
7. `/System/Library/Frameworks/CoreTelephony.framework/CoreTelephony`
8. `/System/Library/Frameworks/IOKit.framework/Versions/A/IOKit`
9. `/System/Library/Frameworks/CoreLocation.framework/CoreLocation`
10. `/System/Library/Frameworks/Security.framework/Security`
11. `/System/Library/Frameworks/UIKit.framework/UIKit`
12. `/System/Library/PrivateFrameworks/AppSupport.framework/AppSupport`
13. `/System/Library/Frameworks/Foundation.framework/Foundation`
14. `/System/Library/Frameworks/Network.framework/Network`
15. `/System/Library/Frameworks/CoreMotion.framework/CoreMotion`
16. `/usr/lib/libobjc.A.dylib`
17. `/usr/lib/libc++.1.dylib`
18. `/usr/lib/libSystem.B.dylib`

### 1.5 Constructors (`__TEXT,__init_offsets`)

Binary dùng `__TEXT,__init_offsets` (chuẩn ARM64e thay cho `__mod_init_func`), gồm **4 hàm khởi tạo**:

| # | Offset VA | Vai trò (Verified từ disassembly) |
| :--- | :--- | :--- |
| 1 | `0x136828` | **Main `__attribute__((constructor))` (`0x136828..0x189804`, ~339 KB):** giải mã toàn bộ chuỗi config/class/symbol ở khối `0x156aa4..0x185800`, đọc `com.ienthach.XoaInfoConfig.plist`, kiểm tra `bundleIdentifier`, và cài toàn bộ hook (`MSHookMessageEx`, `fishhook`, `PSHookFunction`, `DobbyHook`). |
| 2 | `0x224594` | Constructor phụ (bọc CFF) khởi tạo biến trạng thái / ProxyChains. |
| 3 | `0x225fb8` | C++ static initializer đăng ký destructor `0x225bf4` qua `__cxa_atexit` (`0x22a150`) cho Dobby runtime. |
| 4 | `0x2269e0` | C++ static initializer đăng ký destructor `0x225fe4` qua `__cxa_atexit` (`0x22a150`) cho Dobby runtime. |

---

## 2. Cơ Chế Hook Bên Trong `XoaInfo.dylib`

`XoaInfo.dylib` nhúng **4 cơ chế hook song song** — đây là nguyên nhân chính khiến binary phình to `3.14 MB` và để lộ dấu vết rõ rệt trước anti-tamper của TikTok v48+:

| Cơ chế | Địa chỉ / Symbol bằng chứng | Số lần gọi | Phạm vi áp dụng thực tế |
| :--- | :--- | ---: | :--- |
| **1. CydiaSubstrate ObjC (`_MSHookMessageEx`)** | Stub `0x229fe0` (`_MSHookMessageEx`) | **121 calls** | Toàn bộ ObjC method hooks (`UIDevice`, `UIScreen`, `NSBundle`, `NSFileManager`, `CTCarrier`, `CTTelephonyNetworkInfo`, `CLLocationManager`, `WKWebView`, `UIWebView`, `NSProcessInfo`, `NSURLRequest`, `NSMutableURLRequest`, `NSURLConnection`, `NSUserDefaults`, `UIApplication`, `CMGyroData`, `CMAccelerometerData`, `LAContext`, `NSDictionary`, `NSString`, AppStore/Safari/anti-JB classes). |
| **2. Embedded `fishhook` (`rebind_symbols`)** | Export `_CfgpqjoGSoEPSxTXmESiDBnOzdeFRFYC @ 0x7443c`, core ở `0x520b0` (`__LINKEDIT`, `__DATA`, `__DATA_CONST`, `__auth_got`) | Nhiều calls trong `0x136828` | Hook C API qua GOT/PLT rebinding (`struct rebinding {name, replacement, replaced}`): `uname`, `sysctl`, `sysctlbyname`, `getifaddrs`, `CNCopyCurrentNetworkInfo`, `dladdr`, `lstat`, `gethostbyname`, `CFStreamCreatePairWithSocketToHost`, `CFNetworkCopySystemProxySettings`, `getenv`, `system`, `connect`, `SecItem*`... |
| **3. `PSHookFunction` (`libsubstitute` → `_MSHookFunction`)** | Exports `PSHookFunction @ 0x224874`, `PSHookFunction1..4 @ 0x224948..0x224a18`; gọi `_MSGetImageByName("/usr/lib/libsubstitute.dylib")` → `_substitute_hook_functions`, nếu không có thì fallback sang `_MSHookFunction @ 0x224928` | 4 wrappers, 17 `_MSFindSymbol`, 9 `_MSGetImageByName` | Inline hook cho C++ symbols trong `libwebrtc.dylib` (5 hàm `cricket::AllocationSequence` + `UDPPort::Init`), `WebCore` (`WebGLRenderingContext::getSupportedExtensions`, `HTMLCanvasElement::toDataURL`), và `MGCopyAnswer` / `libdyld`. |
| **4. Embedded `Dobby` inline hook** | Exports `_DobbyCodePatch @ 0x226b10`, `_DobbySymbolResolver @ 0x2289cc`, `_dobby_enable_near_branch_trampoline @ 0x2270bc` (4 calls: `0x129e54`, `0x129fc8`, `0x12a774`, `0x12ac94`), `_dobby_disable_near_branch_trampoline @ 0x227114` (4 calls) | 4 vùng cài hook quanh `0x129e54..0x12acc8` | Dùng để inline-patch `_MGCopyAnswer` (trong `libMobileGestalt.dylib`) và các hàm hệ thống C đặc biệt (như `MGCopyAnswer_internal` sau khi đọc 8 byte prologue tại `0x129cb0`). |

- **Không có** `method_exchangeImplementations` hay `class_replaceMethod` trong import table (mọi ObjC hook đều đi qua `_MSHookMessageEx`).
- **Không có** inline hook `__objc_msgSend` (nhưng có hook `class_getMethodImplementation`: export `_orig_class_getMethodImplementation` & `__Z32OzUngLXLyctPKKBLhxQqQqsTMHlyEQhaP10objc_classP13objc_selector`).
- **Chống debug / kiểm tra môi trường:** có tham chiếu `dlsym(..., "ptrace")` tại `0x2d580`, `0x2d7e8` (`0x24707f: "ptrace"`), kiểm tra `DYLD_INSERT_LIBRARIES` (`0x269a40`), `dladdr` (`0x13f99c`), `LookinLoader.dylib` (`0x26d2e0`), `SSLKillSwitch2.dylib` (`0x26d360`), và ẩn đường dẫn jailbreak theo `paths-deny`.

---

## 3. Danh Sách Đầy Đủ Các Hook (Core Spec)

### 3.1 Bảng chi tiết theo từng nhóm `DeviceProbe` + Hook mở rộng

| Nhóm | API / Hàm bị hook | Framework / Lib | Cơ chế trong `XoaInfo.dylib` | Config key (`com.ienthach.XoaInfoConfig.plist`) | Giá trị mẫu | Điều kiện | Bằng chứng (VA / String / Symbol) |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **uname / sysctl** | `uname` (`machine`, `release`, `version`, `nodename`) | `libsystem_c.dylib` | `fishhook` (`rebind_symbols`) | `fakeModel`, `fakeDarwin`, `fakeDarwinStr`, `fakeName` | `iPhone16,2`, `23.2.0`, `Darwin Kernel Version 23.2.0...` | `optionTrollFake`, `optionFakeModel`, `optionFakeVersion` | String `0x26f8b4` (`"uname"`), export `__Z32OtxnOLZMfabILDjPPnYZLUwAKZxdHUMiP7utsname`; DeviceProbe PASS |
| **uname / sysctl** | `sysctlbyname` (`hw.machine`, `hw.product`, `hw.model`, `hw.target`, `kern.osversion`, `kern.osrelease`, `kern.version`, `kern.hostname`, `kern.bootsessionuuid`, `kern.boottime`, `hw.ncpu`, `hw.physicalcpu`, `hw.physicalcpu_max`, `hw.logicalcpu`, `hw.logicalcpu_max`, `hw.cputype`, `hw.cpusubtype`, `hw.l2cachesize`, `hw.l1dcachesize`, `hw.l1icachesize`, `hw.memsize`) | `libsystem_c.dylib` | `fishhook` (`rebind_symbols` tại `0x148324`) | `fakeModel`, `fakeInterModel`, `fakeVersionCode`, `fakeDarwin`, `fakeDarwinStr`, `fakeName`, `fakeSession`, `fakeBootTimeInterval`, `fakeCPUCores`, `fakeCPUType`, `fakeCPUSubType`, `fakeCPUl2`, `fakeCPUld`, `fakeCPUli`, `fakeMemorySize` | `iPhone16,2`, `D84AP`, `21C62`, `23.2.0`, `6`, `16777228`, `2`, `4` MB, `64` KB, `128` KB, `8` GB | `optionTrollFake`, `optionFakeModel`, `optionFakeVersion` | Strings `0x26a31b..0x26a6ef` (`hw.cputype`..`hw.l1icachesize`), `0x26f8a1` (`"sysctlbyname"`), export `__Z32jJPtmROBDPzSUVWWEviQFzsYYSVeWNjdPKcPvPmS1_m`; `hw.memsize` ref `0xf3298`, `0xf54ac`, `0xf7bec` |
| **uname / sysctl** | `sysctl` (MIB `CTL_HW`/`CTL_KERN`, gồm `KERN_BOOTTIME`, `HW_MACHINE`, `HW_MODEL`, `HW_MEMSIZE`, `KERN_OSVERSION`...) | `libsystem_c.dylib` | `fishhook` (`rebind_symbols` tại `0x14a58c`) | Như `sysctlbyname` + `fakeBootTimeInterval` | `1791889944` | `optionTrollFake` | String `0x26f248` (`"sysctl"`), ref `0x14a58c`; DeviceProbe `sysctl kern.boottime` PASS |
| **OS Version** | `__isOSVersionAtLeast`, `__isPlatformVersionAtLeast` | `libSystem` / compiler-rt | `dlsym` (`0x139e08`, `0x14acf0`) + inline hook | `fakeVersion` | `17.2` | `optionFakeVersion` | Exports `__Z23hook_isOSVersionAtLeastiii`, `__Z29hook_isPlatformVersionAtLeastjjjj`, strings `0x26dae0`, `0x26db60` |
| **NSProcessInfo** | `operatingSystemVersion`, `operatingSystemVersionString`, `processorCount`, `activeProcessorCount`, `physicalMemory`, `systemUptime` | `Foundation` | `_MSHookMessageEx` (`objc_getClass("NSProcessInfo")` tại `0x148ed0`, `0x14c7ec`, `0x15676c`) | `fakeVersion`, `fakeVersionCode`, `fakeCPUCores`, `fakeMemorySize`, `fakeBootTimeInterval` | `17.2`, `6`, `8` GB | `optionFakeVersion`, `optionFakeModel` | Selectors trong `__objc_methname`: `operatingSystemVersion`, `operatingSystemVersionString`, `processorCount`, `activeProcessorCount`, `physicalMemory`, `systemUptime` |
| **UIDevice** | `name`, `systemVersion`, `identifierForVendor`, `batteryLevel`, `batteryState` | `UIKit` | `_MSHookMessageEx` (`objc_getClass("UIDevice")` tại `0x13a5e8`, `0x13a668`, `0x13f464`) | `fakeName`, `fakeVersion`, `fakeBatteryLevel`, `fakeBatteryState`, (IDFV per-app / Keychain) | `Natalya's iPhone`, `17.2`, `0.22`, `1` | `optionFakeName`, `optionFakeVersion` | `_MSHookMessageEx` `0x13a798` (`batteryLevel`), `0x13a8a0` (`batteryState`), string `0x26f258` (`"UIDevice"`), selectors `name`, `systemVersion`; DeviceProbe PASS |
| **UIScreen** | `bounds`, `nativeBounds`, `scale`, `nativeScale`, `applicationFrame` | `UIKit` | `_MSHookMessageEx` (`objc_getClass("UIScreen")` tại `0x14e090`) | `fakeScreenWidth`, `fakeScreenHeigh`, `fakeScreenScale` | `430`, `932`, `3` | `optionFakeScreenSize = YES` (mặc định nên để `NO`) | `_MSHookMessageEx` `0x13d4e8` (`applicationFrame`), `0x13d510` (`nativeBounds`), `0x13d62c` (`scale`), `0x13d750` (`nativeScale`), exports `_fakeWidth`/`_fakeHeigh`/`_fakeScale`, string `0x26f1fa` (`"UIScreen"`) |
| **CoreTelephony** | `CTCarrier`: `carrierName`, `mobileCountryCode`, `mobileNetworkCode`, `isoCountryCode` | `CoreTelephony` | `_MSHookMessageEx` (`objc_getClass("CTCarrier")` tại `0x142888`) | `fakeCarrier`, `fakeCarrierCountry`, `fakeCarrierNetwork`, `fakeCarrierISO` | `Verizon`, `311`, `04`, `us` | `optionFakeCarrier = YES` | Strings `0x26f290..0x26f421`, selectors `carrierName`, `mobileCountryCode`, `mobileNetworkCode`, `isoCountryCode`; DeviceProbe PASS |
| **CoreTelephony** | `CTTelephonyNetworkInfo`: `currentRadioAccessTechnology` *(CHỈ hook API cũ — **THIẾU `serviceCurrentRadioAccessTechnology`**)* | `CoreTelephony` | `_MSHookMessageEx` (`objc_getClass("CTTelephonyNetworkInfo")` tại `0x14cfd0`) | `fakeCarrierAccTech` | `CTRadioAccessTechnologyLTE` | `optionFakeCarrier = YES` | String `0x26f380` (`"fakeCarrierAccTech"`), `0x26f400` (`"CTTelephonyNetworkInfo"`), selector `currentRadioAccessTechnology` (không có `serviceCurrentRadioAccessTechnology` trong 959 `__objc_methname`!); DeviceProbe FAIL `(nil)` |
| **NSLocale / NSTimeZone** | `NSLocale` (`localeIdentifier`, `preferredLanguages`, `countryCode`), `NSTimeZone` (`localTimeZone`, `systemTimeZone`, `name`, `secondsFromGMT`) | `Foundation` | `_MSHookMessageEx` + `NSUserDefaults` (`AppleLanguages`, `AppleLocale`) | `fakeTimeZoneID`, `fakeTimeZone`, `optionFakeLocale`, `optionFakeLanguage` | `en_US`, `America/New_York`, `-14400` | `optionFakeTimeZone`, `optionFakeLocale`, `optionFakeLanguage` | Strings `0x26efe0..0x26f01c` (`optionFakeTimeZone`, `fakeTimeZone`, `fakeTimeZoneID`); DeviceProbe PASS |
| **getifaddrs** | `getifaddrs` (IPv4 `en0`/`pdp_ip0`, IPv4 netmask, IPv6 `en0`, IPv6 `awdl0`) | `libsystem_info.dylib` | `fishhook` (`rebind_symbols` tại `0x14ef18`) | `fakeIPv4`, `fakeIPv4Mask`, `fakeIPv6`, `fakeIPawdv6`, `fakeIPgw` | `172.19.197.24`, `255.240.0.0`, `fe80::2662...`, `fe80::9d31...` | `optionTrollFake` | String `0x26f20e` (`"getifaddrs"`), ref `0x14ef18`; DeviceProbe PASS |
| **Wi-Fi** | `CNCopyCurrentNetworkInfo`, `NEHotspotNetwork` (`SSID`, `BSSID`) | `SystemConfiguration`, `NetworkExtension` | `fishhook` (`0x138fc4..0x138ff4` -> `0x2071c0`) + `_MSHookMessageEx` (`0x138fc0` `BSSID`) | `fakeSSID`, `fakeBSSID` | `Maddison Brycenet`, `80:e8:6f:03:0e:83` | `optionTrollFake` | Strings `0x26f9a7` (`fakeSSID`), `0x26f9ba` (`fakeBSSID`), `0x26f9f0` (`NEHotspotNetwork`), `0x26fa30` (`CNCopyCurrentNetworkInfo`); DeviceProbe PASS |
| **ASIdentifierManager** | `advertisingIdentifier` (IDFA) / `ATTrackingManager` | `AdSupport`, `AppTrackingTransparency` | `_MSHookMessageEx` *(suy luận từ weak-link `AppTrackingTransparency` + `fakeSession`)* | `fakeSession` / `RePlaceIdfa` | `00000000-0000-0000-0000-000000000000` (hoặc UUID nếu ATT authorized) | `optionTrollFake` | Weak link `AppTrackingTransparency.framework`; DeviceProbe INFO |
| **CFNetwork / WebKit** | `NSURLRequest` / `NSMutableURLRequest` / `NSURLSessionTask` / `NSURLConnection` (chỉ sửa HTTP header `User-Agent` chứa `CFNetwork/` bằng format `%@/%@ CFNetwork/%@ %@`) — **KHÔNG hook `NSBundle` của `CFNetwork` / `WebKit`** | `Foundation`, `CFNetwork` | `_MSHookMessageEx` (`0x13a074`, `0x141e8c`, `0x141fc0`, `0x149c7c`, `0x1557f0`, `0x156a28`) | `fakeCFNetwork`, `fakeAppleWebKit`, `fakeDarwin`, `fakeUserAgent` | `1490.0.4`, `605.1.15` | `optionFakeVersion` | Strings `0x26a8a0` (`CFBundleVersion`, chỉ đọc từ mainBundle tại `0xfb3ac` để ghép `0x26a8d0`: `"%@/%@ CFNetwork/%@ %@"`), `0x26f502` (`fakeCFNetwork`), `0x26f4b8` (`fakeAppleWebKit`). **DeviceProbe `CFNetwork.CFBundleVersion` & `WebKit.CFBundleVersion` FAIL.** |
| **NSFileManager** | `fileExistsAtPath:`, `fileExistsAtPath:isDirectory:`, `contentsOfDirectoryAtPath:error:`, `attributesOfFileSystemForPath:error:` | `Foundation` | `_MSHookMessageEx` (`0x13bc7c`, `0x13bdd4`, `0x13bee0`, `0x13bfe0`) | `paths-deny`, `NSURLVolumeTotalCapacityKey` / `NSFileSystemSize` | Ẩn file JB trong `paths-deny`; có hook `attributesOfFileSystemForPath:error:` | Luôn bật (ẩn đường dẫn JB) | `_MSHookMessageEx` `0x13bdd4`, `0x13bee0`, `0x13bfe0`; import `_NSFileSystemSize`, `_NSURLVolumeTotalCapacityKey` |
| **MobileGestalt (`MGCopyAnswer`)** | `MGCopyAnswer`, `MGCopyAnswerWithError`, `IORegistryEntryCreateCFProperty`: `SerialNumber`, `IOPlatformSerialNumber`, `UniqueDeviceID`, `UniqueDeviceIDData`, `InternationalMobileEquipmentIdentity`, `InternationalMobileEquipmentIdentity2`, `UniqueChipID`, `WifiAddressData`, `BluetoothAddressData`, `ProductType`, `HWModelStr`, `HardwarePlatform`, `BuildVersion`, `ProductBuildVersion`, `IOPlatformUUID` | `libMobileGestalt.dylib`, `IOKit` | `_MSGetImageByName` + `_MSFindSymbol("_MGCopyAnswer")` (`0x129288`, `0x129c94`) + **Dobby inline hook** (`_dobby_enable_near_branch_trampoline` `0x129e54..0x12ac94`) | `fakeSerial`, `fakeUDID`, `fakeIMEI`, `fakeIMEI2`, `fakeMEID`, `fakeECID`, `fakeECIDHEX`, `fakeWifiMac`, `fakeBlueMac`, `fakeModel`, `fakeInterModel`, `fakeCPUPlatform`, `fakeVersionCode`, `fakePlatFormUUID` | `029ETLIBXF`, `e4d15753...`, `iPhone16,2`, `T8130`, `21C62` | Chỉ chạy trên Jailbreak có Substrate/Dobby patch dyld shared cache được (hoặc bị fail trên TrollStore — xem Mục 5.2!) | Strings `0x26b5af..0x26cc8e`, export `__Z32gRJTTGjtpHDQnPxfXNLvNIOOSKLthcguPK10__CFStringPj` (`MGCopyAnswerWithError`), `__Z32cEjXoOKfYBuqLvxgRIEmZeZWPeraaxMfjPK10__CFStringPK13__CFAllocatorj` (`IORegistryEntryCreateCFProperty`). **DeviceProbe 14/14 mục MG FAIL trên TrollStore SE 2.** |
| **WKWebView / WebGL** | `WKWebView` / `UIWebView` / `_SFWebView` (`customUserAgent`, `setCustomUserAgent:`, `navigator.userAgent`); `WebCore::WebGLRenderingContext::getSupportedExtensions`, `HTMLCanvasElement::toDataURL` | `WebKit`, `WebCore` | `_MSHookMessageEx` (`0x13c0c8`, `0x143004`, `0x145ff4`, `0x14ce18`) + `_MSFindSymbol` (`0x155278`) | `fakeUserAgent`, `optionBlockWebGL`, `optionJava` | `Mozilla/5.0... CPU iPhone OS 17_2...` | `optionFakeVersion`, `optionBlockWebGL` | Strings `0x26eb40..0x26ed30`, `0x272a20..0x272eb0`. **Trên iOS 16+, hook `WKWebView` cũ của `XoaInfo.dylib` bị hỏng** (chỉ ăn khi có `WebKitUAHook.dylib` bổ sung). |
| **Mở rộng: WebRTC / UDP** | `cricket::AllocationSequence::{CreateUDPPorts, CreateStunPorts, CreateTurnPort, CreateGturnPort, CreateRelayPorts}`, `cricket::UDPPort::Init`, `connect` | `libwebrtc.dylib`, `libsystem_kernel` | `_MSGetImageByName` (`0x1495e4`) + `_MSFindSymbol` (`0x139528`, `0x145720`, `0x147640`, `0x147878`, `0x148fc8`) + `PSHookFunction` | `optionBlockWebRTC`, `optionBlockUDP` | Chặn leak IP thật qua WebRTC/UDP | `optionBlockWebRTC = YES`, `optionBlockUDP = YES` | Strings `0x26d6f0`, `0x26e680..0x26eb00`, exports `_orig_AllocationSequence_*`, `_orig_UDPPort_Init`, `_blockUDP` |
| **Mở rộng: Location & Motion** | `CLLocationManager` (`location`, `locationManager:didUpdateLocations:`), `AZCoreLocationLocationSource`, `CMAccelerometerData` (`acceleration`), `CMGyroData` | `CoreLocation`, `CoreMotion` | `_MSHookMessageEx` (`0x140d28`, `0x140e24`, `0x140f84`, `0x141090`, `0x150d68`, `0x152014`) | `fakeipLat`, `fakeipLong`, `optionFakeLocation`, `optionRandomLocation`, `optionRandomRadius`, `optionFakeMotion` | `38.5023`, `-76.8819` | `optionFakeLocation`, `optionFakeMotion` | Strings `0x26e2c0`, `0x26e5e0`, `0x26e620`, exports `_gyroX`, `_gyroZ`, `_lastRanX/Y/Z` |
| **Mở rộng: Keychain & Proxy** | `SecItemAdd`, `SecItemCopyMatching`, `SecItemDelete`; `CFNetworkCopySystemProxySettings`, `CFStreamCreatePairWithSocketToHost`, `gethostbyname`, `SCNetworkReachabilityGetFlags` | `Security`, `CFNetwork`, `SystemConfiguration` | `fishhook` (`0x143678`, `0x14756c`, `0x15296c`) + proxy wrapper | `optionVPNProxy`, `/var/mobile/Library/Preferences/proxy.conf` | Cô lập Keychain theo app / định tuyến SOCKS5-HTTP proxy | `optionVPNProxy` | Imports `_SecItem*`, strings `0x26d470`, `0x26d510`, `0x26d570`, `0x26d5a9`, exports `_proxychains_*` |
| **Mở rộng: Anti-JB & AppStore** | `lstat`, `dladdr`, `dlopen`, `canOpenURL:`, `NSBundle.appStoreReceiptURL`, `NSBundle.infoDictionary`, `SecurityGuardRootDetect.isRoot`, `CBJBroken`, `SmSyscallUtil.analysisFunc:`, `AliyunFangYuDunSDK`, AppStore `Onboarding`/`OfferButton` | `libsystem_kernel`, `libdyld`, `UIKit`, `Foundation`, AppStore | `fishhook` (`0x13f99c`, `0x14acf4`) + `_MSHookMessageEx` (`0x138ca8`, `0x13a188`, `0x13a290`, `0x13ba30`, `0x13bb74`, `0x13bfec`, `0x13e614`) | `paths-deny`, `optionAppStoreDownload`, `optionDeleteAppReceipt` | Trả `ENOENT` cho đường dẫn trong `paths-deny`, ẩn `XoaInfo.dylib` khỏi `dladdr` | Luôn bật (hoặc theo `optionAppStoreDownload` cho AppStore) | Strings `0x26d3d0`, `0x26d675`, `0x26db7b`, `0x26dc10`, `0x26edd9`, `0x26fb80` |

### 3.2 Bảng tổng hợp tra nhanh (Output B)

| API / Nhóm | Cơ chế hiện tại (`XoaInfo.dylib`) | Config key chính |
| :--- | :--- | :--- |
| `uname` | `fishhook` | `fakeModel`, `fakeDarwin`, `fakeDarwinStr`, `fakeName` |
| `sysctl` / `sysctlbyname` | `fishhook` | `fakeModel`, `fakeInterModel`, `fakeVersionCode`, `fakeDarwin`, `fakeDarwinStr`, `fakeCPUCores`, `fakeCPUType`, `fakeCPUSubType`, `fakeCPUl2/ld/li`, `fakeMemorySize`, `fakeBootTimeInterval`, `fakeSession` |
| `__isOSVersionAtLeast` / `__isPlatformVersionAtLeast` | `dlsym` + inline | `fakeVersion` |
| `NSProcessInfo` (`operatingSystemVersion*`, `processorCount`, `physicalMemory`, `systemUptime`) | `_MSHookMessageEx` | `fakeVersion`, `fakeVersionCode`, `fakeCPUCores`, `fakeMemorySize`, `fakeBootTimeInterval` |
| `UIDevice` (`name`, `systemVersion`, `identifierForVendor`, `batteryLevel`, `batteryState`) | `_MSHookMessageEx` | `fakeName`, `fakeVersion`, `fakeBatteryLevel`, `fakeBatteryState` |
| `UIScreen` (`bounds`, `nativeBounds`, `scale`, `nativeScale`, `applicationFrame`) | `_MSHookMessageEx` | `fakeScreenWidth`, `fakeScreenHeigh`, `fakeScreenScale` (`optionFakeScreenSize`) |
| `CTCarrier` (`carrierName`, `MCC`, `MNC`, `ISO`) | `_MSHookMessageEx` | `fakeCarrier`, `fakeCarrierCountry`, `fakeCarrierNetwork`, `fakeCarrierISO` |
| `CTTelephonyNetworkInfo` (`currentRadioAccessTechnology`) | `_MSHookMessageEx` | `fakeCarrierAccTech` *(thiếu `serviceCurrentRadioAccessTechnology`)* |
| `NSLocale` / `NSTimeZone` | `_MSHookMessageEx` + `NSUserDefaults` | `fakeTimeZoneID`, `fakeTimeZone`, `optionFakeLocale`, `optionFakeLanguage` |
| `getifaddrs` (IPv4/Mask/IPv6 `en0`/`awdl0`) | `fishhook` | `fakeIPv4`, `fakeIPv4Mask`, `fakeIPv6`, `fakeIPawdv6`, `fakeIPgw` |
| `CNCopyCurrentNetworkInfo` + `NEHotspotNetwork` (SSID/BSSID) | `fishhook` + `_MSHookMessageEx` | `fakeSSID`, `fakeBSSID` |
| `ASIdentifierManager` (IDFA) | `_MSHookMessageEx` | `fakeSession` |
| `NSURLRequest` / `NSMutableURLRequest` / `NSURLSessionTask` (UA header) | `_MSHookMessageEx` | `fakeCFNetwork`, `fakeDarwin`, `fakeUserAgent` *(thiếu `NSBundle` `CFNetwork`/`WebKit` `CFBundleVersion`)* |
| `NSFileManager` + `lstat` + `dladdr` + `canOpenURL:` | `_MSHookMessageEx` + `fishhook` | `paths-deny` |
| `MGCopyAnswer` / `MGCopyAnswerWithError` / `IORegistryEntryCreateCFProperty` | `_MSGetImageByName` + `Dobby` inline *(FAIL trên TrollStore)* | `fakeSerial`, `fakeUDID`, `fakeIMEI`, `fakeIMEI2`, `fakeMEID`, `fakeECID`, `fakeECIDHEX`, `fakeWifiMac`, `fakeBlueMac`, `fakeModel`, `fakeInterModel`, `fakeCPUPlatform`, `fakeVersionCode`, `fakePlatFormUUID` |
| `WKWebView` / `UIWebView` / `WebCore` (UA, WebGL, Canvas) | `_MSHookMessageEx` + `PSHookFunction` *(UA hỏng trên iOS 16+)* | `fakeUserAgent`, `optionBlockWebGL` |
| `libwebrtc.dylib` (`cricket::*`) | `PSHookFunction` | `optionBlockWebRTC`, `optionBlockUDP` |
| `CLLocationManager` / `CMAccelerometerData` / `CMGyroData` | `_MSHookMessageEx` | `fakeipLat`, `fakeipLong`, `optionFakeLocation`, `optionFakeMotion` |
| `SecItem*` / `CFNetworkCopySystemProxySettings` / `gethostbyname` | `fishhook` | `optionVPNProxy`, `proxy.conf` |

---

## 4. File Cấu Hình Fake

### 4.1 Đường dẫn đọc (Verified từ chuỗi giải mã & `core_engine/WebKitUAHook.m`)

1. **Chính (trong sandbox của app đích — dùng trên TrollStore):**
   - `<AppContainer>/Documents/XoainfoConfig/com.ienthach.XoaInfoConfig.plist` (`0x266be0`, `0x26d5f0`)
   - `<AppContainer>/Documents/XoainfoConfig/RemoteClasses.plist` (`0x26da50`) — danh sách class cần bỏ qua/xử lý đặc biệt (`19` class patterns như `googlemac_iPhone...`, `ViewModel`, `River.MosaicFlowEngine`).
   - `<AppContainer>/Documents/XoainfoConfig/AppsCrash.plist` (`0x26daa0`) — danh sách bundle ID tránh crash (hiện chứa `['com.burbn.instagram']`).
   - `<AppContainer>/Documents/XoainfoConfig/DanhSachApps.txt` (`0x271d30`).
   - `<AppContainer>/Documents/XoainfoConfig/paths-deny` (fallback `/var/mobile/Library/Preferences/paths-deny`, `0x26d3d0`, `112` đường dẫn jailbreak).
2. **Fallback hệ thống (dùng trên Jailbreak):**
   - `/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist`
   - `/var/mobile/Library/Preferences/proxy.conf` (`0x26d570`)

### 4.2 Schema chính của `com.ienthach.XoaInfoConfig.plist` (125 keys)

| Nhóm | Keys & Giá trị mẫu (`resources/XoainfoConfig/com.ienthach.XoaInfoConfig.plist`) |
| :--- | :--- |
| **Device / OS** | `fakeModel` (`"iPhone16,2"`), `fakeInterModel` (`"D84AP"`), `fakeSaleName` (`"iPhone 15 Pro Max"`), `fakeVersion` (`"17.2"`), `fakeVersionCode` (`"21C62"`), `fakeDarwin` (`"Darwin/23.2.0"`), `fakeDarwinStr` (`"Darwin Kernel Version 23.2.0: ..."`), `fakeName` (`"Natalya's iPhone"`), `fakeBootTimeInterval` (`1791889944`) |
| **CPU / RAM / Screen** | `fakeCPUCores` (`6`), `fakeCPUPlatform` (`"T8130"`), `fakeCPUType` (`16777228`), `fakeCPUSubType` (`2`), `fakeCPUl2` (`4`), `fakeCPUld` (`64`), `fakeCPUli` (`128`), `fakeMemorySize` (`8`), `fakeScreenWidth` (`430`), `fakeScreenHeigh` (`932`), `fakeScreenScale` (`3`) |
| **Battery / Locale / TZ** | `fakeBatteryLevel` (`0.22`), `fakeBatteryState` (`1`), `fakeTimeZoneID` (`"America/New_York"`), `fakeTimeZone` (`-14400`), `fakeipLat` (`38.5023`), `fakeipLong` (`-76.8819`) |
| **Carrier / Network / Wi-Fi** | `fakeCarrier` (`"Verizon"`), `fakeCarrierCountry` (`"311"`), `fakeCarrierNetwork` (`"04"`), `fakeCarrierISO` (`"us"`), `fakeCarrierAccTech` (`"CTRadioAccessTechnologyLTE"`), `fakeIPv4` (`"172.19.197.24"`), `fakeIPv4Mask` (`"255.240.0.0"`), `fakeIPgw` (`"172.19.42.228"`), `fakeIPv6` (`"fe80::2662..."`), `fakeIPawdv6` (`"fe80::9d31..."`), `fakeSSID` (`"Maddison Brycenet"`), `fakeBSSID` (`"80:e8:6f:03:0e:83"`) |
| **Hardware IDs (MG)** | `fakeSerial` (`"029ETLIBXF"`), `fakeUDID` (`"e4d15753..."`), `fakeIMEI` (`"35 061198 389080 7"`), `fakeIMEI2` (`"35061198434257"`), `fakeMEID` (`""`), `fakeECID` (`1239541958763597`), `fakeECIDHEX` (`"04675B5A22E44D"`), `fakeWifiMac` (`"80:04:5f:d4:d0:44"`), `fakeBlueMac` (`"80:04:5f:d4:d0:45"`), `fakeIOMACADD` (`"80:04:5f:d4:d0:46"`), `fakePlatFormUUID` (`"853BAA1F-..."`), `fakeSession` (`"DDAF0F74-..."`) |
| **WebKit / CFNetwork** | `fakeAppleWebKit` (`"605.1.15"`), `fakeCFNetwork` (`"1490.0.4"`), `fakeUserAgent` (`"Mozilla/5.0 (iPhone; CPU iPhone OS 17_2 ...)"`) |
| **Feature Flags** | `optionTrollFake`, `optionFakeVersion`, `optionFakeModel`, `optionFakeName`, `optionFakeCarrier`, `optionFakeTimeZone`, `optionFakeLocale`, `optionFakeLanguage`, `optionFakeLocation`, `optionFakeScreenSize`, `optionFakeMotion`, `optionBlockWebGL`, `optionBlockWebRTC`, `optionBlockUDP`, `optionSerial`, `optionSerialSystem`, `optionVPNProxy` |

### 4.3 Cơ chế Reload
- Đọc **1 lần duy nhất lúc `Constructor 0x136828` khởi chạy** khi app đích mở (và lưu vào biến global/dictionary trong bộ nhớ; có export `_lastModified` để kiểm tra mtime nếu reload cấu hình động *(suy luận từ export `_lastModified`)*). Khi Reset / Restore RRS, `FakeInfoCore` kill app đích và ghi đè `Documents/XoainfoConfig/com.ienthach.XoaInfoConfig.plist`, nên lần mở tiếp theo app nạp bộ thông số mới.

---

## 5. Phân Tích Chuyên Sâu 3 Lỗ Hổng Đã Biết (Output C)

### Lỗ hổng 1: `CFNetwork.CFBundleVersion` (`1390`) & `WebKit.CFBundleVersion` (`8614.1.25.0.30`) bị lộ iOS 16.0 thật

- **Nguyên nhân (Verified tại `0xfb3ac` & `0xfb4f0`):**
  - `XoaInfo.dylib` **CÓ** đọc `fakeCFNetwork` (`0x26f502`) và `fakeAppleWebKit` (`0x26f4b8`), nhưng **chỉ dùng để ghép lại chuỗi header HTTP `User-Agent`** theo format `0x26a8d0` (`"%@/%@ CFNetwork/%@ %@"`) bên trong hook `NSURLRequest` / `NSMutableURLRequest`.
  - Tại `0x13a160` (`NSBundle`), `XoaInfo.dylib` chỉ hook `appStoreReceiptURL` (`0x13a188`) và `infoDictionary` (`0x13a290`) cho logic main bundle/app receipt — **hoàn toàn KHÔNG hook `NSBundle` của 2 system framework `com.apple.CFNetwork` và `com.apple.WebKit`** (`objectForInfoDictionaryKey:`, `infoDictionary`, `CFBundleGetValueForInfoDictionaryKey`, `CFBundleGetInfoDictionary`).
  - Hậu quả: app đọc `[NSBundle bundleWithIdentifier:@"com.apple.CFNetwork"].infoDictionary[@"CFBundleVersion"]` nhận thẳng `1390` (iOS 16.0 thật) → lệch chéo nghiêm trọng với `Darwin/24.6.0` (iOS 18.6 fake).
- **Hook cần thêm trong dylib mới:**
  1. ObjC swizzle `NSBundle`: `-infoDictionary` và `-objectForInfoDictionaryKey:` — khi `self.bundleIdentifier` là `"com.apple.CFNetwork"` và key `"CFBundleVersion"` → trả `fakeCFNetwork`; khi `"com.apple.WebKit"` và key `"CFBundleVersion"` → trả `fakeAppleWebKit` (hoặc ánh xạ chuẩn WebKit build theo iOS).
  2. `fishhook` `CFBundleGetValueForInfoDictionaryKey` và `CFBundleGetInfoDictionary` — kiểm tra `CFBundleGetIdentifier(bundle)` tương tự cho `com.apple.CFNetwork` / `com.apple.WebKit`.

### Lỗ hổng 2: `MGCopyAnswer` (`libMobileGestalt.dylib`) FAIL 14/14 mục trên TrollStore (lộ `iPhone12,8`, `t8030`, `20A362`)

- **Nguyên nhân (Verified tại `0x129280..0x129cd4` và `0x129e54..0x12acc8`):**
  - `XoaInfo.dylib` **CÓ** code hook `MGCopyAnswer` và `MGCopyAnswerWithError` (14+ keys từ `0x26b5af` đến `0x26c126`), nhưng cách cài đặt bị hỏng hoàn toàn trên TrollStore iOS 16+:
    1. Nó dùng `_MSGetImageByName("/usr/lib/libMobileGestalt.dylib")` + `_MSFindSymbol(..., "_MGCopyAnswer")` (`0x129288`, `0x129c94`), đọc 8 byte đầu prologue tại `0x129cb0` rồi so với chuỗi byte ARM64 cứng tại `0x26cca5` để dò nhảy vào `MGCopyAnswer_internal`.
    2. Sau đó nó cố dùng **Dobby inline code patch** (`_dobby_enable_near_branch_trampoline` + `DobbyCodePatch` → `vm_protect` ghi đè vùng code của `libMobileGestalt.dylib` nằm trong **dyld shared cache**).
    3. Trên **TrollStore (không jailbreak, không có kernel patch / ElleKit shared-cache remap)**, `vm_protect` lên trang code của dyld shared cache bị từ chối (hoặc `MSGetImageByName` không tìm thấy image ngoài dyld cache / prologue iOS 16 ARM64e có `pacibsp` khác byte cứng `0x26cca5`) → hook `MGCopyAnswer` im lặng thất bại 100%, để app gọi `dlopen("/usr/lib/libMobileGestalt.dylib") + dlsym("MGCopyAnswer")` đọc thẳng giá trị thật của SE 2 (`iPhone12,8`, `t8030`, `20A362`).
- **Hook cần thêm trong dylib mới (chạy 100% user-mode trên TrollStore không cần patch shared cache!):**
  1. `fishhook` **`MGCopyAnswer`** và **`MGCopyAnswerWithError`** trên toàn bộ binary/frameworks của app đích (bắt mọi lời gọi liên kết trực tiếp).
  2. `fishhook` **`dlsym`** — khi `symbol` là `"MGCopyAnswer"` hoặc `"MGCopyAnswerWithError"` (đúng cách `DeviceProbe` và các SDK anti-fraud gọi qua `dlopen("/usr/lib/libMobileGestalt.dylib") + dlsym(h, "MGCopyAnswer")`!) → trả thẳng con trỏ hàm `my_MGCopyAnswer` / `my_MGCopyAnswerWithError` của mình!
  3. Map đầy đủ các key từ `com.ienthach.XoaInfoConfig.plist`: `ProductType` (`fakeModel`), `HWModelStr` (`fakeInterModel`), `HardwarePlatform` (`fakeCPUPlatform`), `BuildVersion`/`ProductBuildVersion` (`fakeVersionCode`), `ProductVersion` (`fakeVersion`), `MarketingName` (`fakeSaleName`), `SerialNumber`/`IOPlatformSerialNumber` (`fakeSerial`), `UniqueDeviceID` (`fakeUDID`), `UniqueChipID` (`fakeECID` int64), `InternationalMobileEquipmentIdentity` (`fakeIMEI`), `InternationalMobileEquipmentIdentity2` (`fakeIMEI2`), `MobileEquipmentIdentifier` (`fakeMEID`), `WifiAddress` (`fakeWifiMac`), `BluetoothAddress` (`fakeBlueMac`), `IOPlatformUUID` (`fakePlatFormUUID`).

### Lỗ hổng 3: `CTRadioAccessTechnology` trả `(nil)` & `hw.memsize` hụt 1 GB (`7` thay vì `8`, `5` thay vì `6`)

- **Nguyên nhân:**
  1. **`CTRadioAccessTechnology`:** Trong toàn bộ 959 selector của `__objc_methname`, `XoaInfo.dylib` chỉ có `currentRadioAccessTechnology` (API bị Apple deprecate từ iOS 12), **hoàn toàn không có `serviceCurrentRadioAccessTechnology`**. `DeviceProbe` (và các app hiện đại như TikTok) gọi `netInfo.serviceCurrentRadioAccessTechnology.allValues.firstObject` nên nhận `(nil)` (khi máy đang bật Airplane Mode / không SIM).
  2. **`hw.memsize` hụt 1 GB:** `XoaInfo.dylib` trả số byte RAM mô phỏng không tròn bội số `1024^3` (ví dụ trừ hao ~200–300 MB RAM hệ thống như iOS thật `~7.5–7.8 GB` cho máy 8 GB), nên khi `DeviceProbe` chia nguyên `hw.memsize / (1024^3)` bị cắt xuống `7` (lệch so với `fakeMemorySize = 8`). *(Ghi chú kỹ thuật: trên iOS thật `hw.memsize` thường ~95% RAM vật lý, nhưng để nhất quán với `DeviceProbe` và `NSProcessInfo.physicalMemory`, có thể trả chính xác `(uint64_t)fakeMemorySize * 1024ULL * 1024ULL * 1024ULL` hoặc làm tròn lên bội số chuẩn theo bảng model thật).*
- **Hook cần thêm trong dylib mới:**
  1. ObjC swizzle `CTTelephonyNetworkInfo`:
     - `-serviceCurrentRadioAccessTechnology` → trả `@{ @"0000000100000001": fakeCarrierAccTech }` (mặc định `"CTRadioAccessTechnologyLTE"` nếu trống).
     - `-serviceSubscriberCellularProviders` → trả `@{ @"0000000100000001": fakeCTCarrier }`.
     - Giữ thêm `-currentRadioAccessTechnology` và `-subscriberCellularProvider` cho tương thích ngược.
  2. Trong `sysctl` (`HW_MEMSIZE`) + `sysctlbyname("hw.memsize")` + `NSProcessInfo.physicalMemory`: trả nhất quán `(uint64_t)fakeMemorySize << 30` (khớp đúng GB trong Plist).

---

## 6. Cơ Chế Tương Tác Với App Đích

- **Kiểm tra `bundleIdentifier` & `executablePath` lúc init (Verified từ `0x26d990`, `0x26d9f0`, `0x26dba2..0x26e500`):**
  - Bỏ qua không hook chính app quản lý (`com.ienthach`, `XoaInfo.app/XoaInfo`, `mapspushd`, `webbookmarksd`, `maild`, `MobileMail`, `Preferences`, `akd`, `accountsd`, `fairplayd.H2`...).
  - Phân nhánh logic riêng cho `com.apple.mobilesafari`, `com.apple.SafariViewService`, `com.apple.WebKit.WebContent`, `com.apple.WebKit.Networking`, và `com.apple.AppStore` / `com.apple.appstored` (các hook `SKUIItemOfferButton`, `_TtC8AppStore*`, `AMPOnboardingViewController`, `SSMemoryEntity` chỉ kích hoạt khi đang chạy trong tiến trình App Store + `optionAppStoreDownload = YES`).
  - Đọc `AppsCrash.plist` (`com.burbn.instagram`) để tắt một số hook gây crash trên Instagram.
  - Với mọi app user khác (như `TikTok1`, `DeviceProbe`), nếu tồn tại `com.ienthach.XoaInfoConfig.plist` và `optionTrollFake = YES` thì kích hoạt toàn bộ bộ hook fake.
- **Ẩn dấu vết Jailbreak / Sandbox / Anti-Tamper:**
  - Đọc `paths-deny` (`112` đường dẫn: `/Applications/Cydia.app`, `/Library/MobileSubstrate/...`, `/var/lib/apt`, `/bin/bash`, `/usr/sbin/sshd`...) → chặn qua `NSFileManager` (`fileExistsAtPath:`, `contentsOfDirectoryAtPath:`) và `lstat`.
  - Hook `dladdr` (`0x13f99c`) để ẩn tên image của chính dylib khỏi stack/image inspection.
  - Hook các class anti-JB phổ biến của SDK Trung Quốc/Mỹ: `AliyunFangYuDunSDK`, `SecurityGuardRootDetect.isRoot`, `CBJBroken`, `SmSyscallUtil.analysisFunc:`.
- **Anti-debug:** Có gọi `dlsym(RTLD_DEFAULT, "ptrace")` tại `0x2d580`/`0x2d7e8` (bảo vệ chính `XoaInfo.dylib` khỏi bị attach debugger, không cần thiết mang sang dylib mới).

---

## 7. Đề Xuất Kiến Trúc Cho `FakeInfoHook.dylib` Mới (Chỉ Thiết Kế — KHÔNG Code)

### 7.1 Nguyên tắc thiết kế (Tàng hình + Gọn + Đủ cho iOS 16+)
1. **Zero CydiaSubstrate / Zero Dobby / Zero Inline `.text` Patch:**
   - **Không liên kết** `CydiaSubstrate.framework` (xóa hoàn toàn dependency này khỏi `FakeInjector` lẫn app đích).
   - **Không nhúng** `Dobby`, `libsubstitute`, `ProxyChains`, `ASIHTTPRequest`, `RNCryptor`, hay `AppStore` onboarding hooks thừa thãi.
   - **Không ghi đè `.text`** của bất kỳ system library nào (`libsystem_kernel.dylib`, `libsystem_c.dylib`, `libMobileGestalt.dylib`) → vượt qua kiểm tra checksum vùng `.text` của TikTok v48+ (`Heimdallr/MetricKit/appImagesTextSegmentInfo.plist`).
   - **Install name & tên file trung tính:** ví dụ `@rpath/CoreDeviceSupport.framework/CoreDeviceSupport` hoặc `@rpath/libappmetrics.dylib` (không dùng chuỗi `XoaInfo`, `XoaKeyChain`, `CydiaSubstrate`, `Dobby`, `PSHook` ở bất kỳ symbol/header/string nào; compile với `-fvisibility=hidden` + `strip -x` để export table = 0 symbol thừa).
   - **Gộp trực tiếp `WebKitUAHook.m`** vào chung 1 dylib duy nhất → chỉ cần tiêm **1 load command duy nhất** (thay vì 2 dylib + `CydiaSubstrate.framework` = 3 thành phần như hiện tại).

### 7.2 Hai cơ chế hook duy nhất (100% User-Mode chuẩn Apple)
1. **C / POSIX / CoreFoundation / MobileGestalt hooks → `fishhook` (`rebind_symbols`):**
   - Chỉ sửa bảng `__DATA,__la_symbol_ptr` / `__DATA_CONST,__got` / `__auth_got` của main executable và các framework nội bộ trong bundle app đích (an toàn tuyệt đối với PAC trên ARM64e và không đụng dyld shared cache).
   - Danh sách C functions cần rebind:
     - `uname`, `sysctl`, `sysctlbyname`
     - `getifaddrs`
     - `CNCopyCurrentNetworkInfo`
     - `MGCopyAnswer`, `MGCopyAnswerWithError`, **`dlsym`** (chặn dynamic lookup `MGCopyAnswer` / `MGCopyAnswerWithError`)
     - `CFBundleGetValueForInfoDictionaryKey`, `CFBundleGetInfoDictionary` (vá `CFNetwork` & `WebKit` `CFBundleVersion`)
     - `lstat`, `stat`, `access` (ẩn đường dẫn trong `paths-deny`)
     - `_dyld_image_count`, `_dyld_get_image_name`, `_dyld_get_image_header`, `dladdr` (ẩn chính dylib mới khỏi bộ quét image list như `Heimdallr/MetricKit` của TikTok v48+!)
2. **Objective-C / UIKit / WebKit / CoreTelephony hooks → `method_exchangeImplementations` (`class_getInstanceMethod` / `class_getClassMethod`):**
   - Khởi chạy trong 1 `__attribute__((constructor))` duy nhất (kiểm tra `bundleIdentifier` không phải `com.fakeinfo.*` / `com.ienthach.*` và `optionTrollFake == YES`).
   - Danh sách ObjC classes cần swizzle:
     - `UIDevice`: `name`, `systemVersion`, `identifierForVendor`, `batteryLevel`, `batteryState`
     - `NSProcessInfo`: `operatingSystemVersion`, `operatingSystemVersionString`, `processorCount`, `activeProcessorCount`, `physicalMemory`, `systemUptime`
     - `UIScreen`: `bounds`, `nativeBounds`, `scale`, `nativeScale` *(chỉ bật khi `optionFakeScreenSize == YES`)*
     - `CTCarrier`: `carrierName`, `mobileCountryCode`, `mobileNetworkCode`, `isoCountryCode`
     - `CTTelephonyNetworkInfo`: **`serviceCurrentRadioAccessTechnology`**, **`serviceSubscriberCellularProviders`**, `currentRadioAccessTechnology`, `subscriberCellularProvider`
     - `NSTimeZone`: `localTimeZone`, `systemTimeZone`, `name`, `secondsFromGMT`
     - `NSLocale`: `currentLocale`, `autoupdatingCurrentLocale`, `preferredLanguages`, `localeIdentifier`, `countryCode`
     - `NSBundle`: `infoDictionary`, `objectForInfoDictionaryKey:` (vá `com.apple.CFNetwork` & `com.apple.WebKit` `CFBundleVersion`)
     - `WKWebView` + `NSUserDefaults`: toàn bộ logic đã kiểm chứng từ `core_engine/WebKitUAHook.m` (swizzle `initWithFrame:configuration:`, `initWithCoder:`, `customUserAgent`, `setCustomUserAgent:`, `_userAgent`, `evaluateJavaScript:...`, `callAsyncJavaScript:...`, `NSUserDefaults` `setObject:forKey:` / `objectForKey:` / `stringForKey:` + proactive sanitization `AWEWebViewDefaultUA`)
     - `NSURLRequest` / `NSMutableURLRequest`: chuẩn hóa header `User-Agent` chứa `CFNetwork/` theo `fakeCFNetwork` + `fakeDarwin`
     - `NEHotspotNetwork`: `SSID`, `BSSID`
     - `CLLocationManager`: `location`, delegate `locationManager:didUpdateLocations:` *(khi `optionFakeLocation == YES`)*
     - `NSFileManager`: `fileExistsAtPath:`, `fileExistsAtPath:isDirectory:`, `contentsOfDirectoryAtPath:error:` (lọc theo `paths-deny`)

### 7.3 Cấu hình (Giữ 100% tương thích ngược với `FakeInfo WK` + 35 RRS cũ)
- **Giữ nguyên đường dẫn & schema `com.ienthach.XoaInfoConfig.plist`** (`<AppContainer>/Documents/XoainfoConfig/com.ienthach.XoaInfoConfig.plist`, fallback `/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist`) để không phải sửa `FakeInfoCore` và tương thích 100% với toàn bộ RRS hiện có.
- Đọc 1 lần bằng `dispatch_once` trong constructor, cache ra struct C thuần (tránh gọi ObjC thừa trong các hàm C nóng như `sysctl`/`stat`/`dlsym`).

### 7.4 Kế hoạch kiểm thử đề xuất sau khi viết (không thực hiện ở bước này)
1. **A/B trên `DeviceProbe`:** kỳ vọng xanh toàn bộ các mục thật (gồm `CFNetwork.CFBundleVersion`, `WebKit.CFBundleVersion`, `CTRadioAccessTechnology`, `hw.memsize`, và 14/14 mục `MGCopyAnswer`) với 0 `CydiaSubstrate.framework`.
2. **A/B trên `TikTok v48.2.0` (App Store FairPlay):** test bấm Đăng ký khi đang tiêm dylib mới (kỳ vọng vượt `Maximum attempts` → hiện OTP nhờ bỏ `CydiaSubstrate`/`Dobby` + ẩn image khỏi `_dyld_get_image_name`).
3. **A/B trên `TikTok1` (`v39.5.0`):** test Reset + Restore RRS + up clip kiểm tra view.

---

## 8. Câu Hỏi Mở & Điểm Cần Lưu Ý

1. **Keychain isolation (`SecItem*`):** `XoaInfo.dylib` có import `_SecItemAdd`/`_SecItemCopyMatching`/`_SecItemDelete` (1 call mỗi hàm tại `0x9db88..0x9e1ac`), nhưng trong luồng Reset hiện tại của `FakeInfo WK`, `DelInfoKC` đã tự xóa Keychain ngoài tiến trình. Cần xác nhận xem `TikTok1` có cần hook `SecItem*` trong dylib mới hay chỉ cần `DelInfoKC` lúc Reset là đủ (không hook `SecItem*` giúp tránh rủi ro mất phiên đăng nhập khi Restore RRS).
2. **`identifierForVendor` (IDFV):** Trong `XoaInfoConfig.plist` không có key riêng tên `fakeIDFV` (`DeviceProbe` đánh dấu `[INFO]`, Plist `-`); `XoaInfo.dylib` có khả năng dùng `fakeSession` hoặc tự sinh & lưu UUID theo từng bundle ID *(suy luận)*. Dylib mới nên lưu 1 UUID per-bundle trong `Documents/XoainfoConfig/` (tự reset khi bấm Reset data) để IDFV ổn định giữa các lần mở app cùng 1 RRS nhưng đổi mới hoàn toàn sau Reset.
3. **WebRTC (`libwebrtc.dylib`):** `XoaInfo.dylib` dùng `PSHookFunction` inline-hook 6 hàm C++ mangled của `cricket::*` trong `libwebrtc.dylib`. Với dylib mới không dùng inline hook, cần xác định TikTok có dùng `libwebrtc.dylib` lúc up video/live không; nếu không cần chặn WebRTC ở mức C++ inline, tránh patch `libwebrtc.dylib` để giữ độ tàng hình tối đa.
4. **Dải `hw.memsize` thật vs `DeviceProbe`:** Trả chính xác `(uint64_t)fakeMemorySize << 30` sẽ PASS `DeviceProbe`, nhưng cần cân nhắc trên iOS thật `hw.memsize` của máy 8 GB là `~7.5–7.7 GB` — có thể quyết định theo ưu tiên độ giống máy thật hay khớp tuyệt đối bảng `DeviceProbe`.
