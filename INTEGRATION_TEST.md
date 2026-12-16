# CoreDeviceSupport.framework — Integration & Live Hardware Test Plan (`INTEGRATION_TEST.md`)

## 1. Tóm Tắt Tích Hợp (`webkit-fix` branch -> Release `webkit-test`)

- **IPA Link:** `https://github.com/DungAnh1301/FakeInfo-iOS/releases/download/webkit-test/FakeInfo_WebKit.ipa`
  *(Cô lập hoàn toàn khỏi branch `test` và `FakeInfo_Test.ipa`.)*
- **Plugin chính đang dùng:** `Payload/FakeInfoWK.app/CoreDeviceSupport.framework` (`CFBundleIdentifier = com.apple.CoreDeviceSupport`, thin `arm64`, ~124 KB, `0` exported symbols, `need_substrate = 0`).
- **Thay đổi trong `core_engine/loader_universal.c`:**
  - `inject:<bundle>`: gọi **`FakeInjector` đúng 1 lần duy nhất** với `--path <g_app_dir>/CoreDeviceSupport.framework` (đã bỏ call thứ 2 cho `WebKitUAHook.dylib` vì logic WebKit UA đã gộp trong `CoreDeviceSupport`).
  - `eject:<bundle>`: gọi `FakeInjector eject <bundle> --all` (tự động khôi phục `.troll-fools.bak`, gỡ `@rpath/CoreDeviceSupport.framework/CoreDeviceSupport`, xóa `Frameworks/CoreDeviceSupport.framework` và `.fakeinjector.manifest`; đồng thời tương thích ngược để gỡ sạch các app từng tiêm `XoaInfo.dylib` + `WebKitUAHook.dylib` + `CydiaSubstrate.framework` cũ).
  - Cập nhật `scan_all_injected_apps`, `check_inject:`, `core_engine/fake_generator.h`, `ui_src/MainViewController.m`, và `core_engine/FakeProbeHelper.m` để nhận diện `CoreDeviceSupport.framework/CoreDeviceSupport` mà không yêu cầu `CydiaSubstrate.framework`.
- **Đường lùi (Rollback Safety):**
  - `Payload/FakeInfoWK.app/XoaInfo.dylib`, `Payload/FakeInfoWK.app/WebKitUAHook.dylib`, và `Payload/FakeInfoWK.app/bin/XoaInfocmd` **vẫn được giữ nguyên trong gói IPA**. Nếu cần rollback về bộ dylib cũ, chỉ cần revert 1 commit tích hợp trên `webkit-fix`.

---

## 2. Hướng Dẫn Test 4 Mốc Trên iPhone SE 2 (`iPhone12,8`, iOS 16.0)

### Chuẩn bị trước khi test
1. Cài đặt `FakeInfo_WebKit.ipa` mới qua **TrollStore** (cài đè trực tiếp lên app `FakeInfo WK` hiện tại).
2. Nếu trên máy có app (`DeviceProbe`, `TikTok1`, `TikTok`) đang được tiêm bộ `XoaInfo.dylib` cũ: vào **Chọn App Reset** → **bỏ tích** app đó → bấm **Lưu** (để `eject --all` dọn sạch `XoaInfo.dylib` + `WebKitUAHook.dylib` + `CydiaSubstrate.framework` cũ trước), rồi mới tích lại để tiêm `CoreDeviceSupport.framework` mới.

---

### Milestone 1 (M1) — `DeviceProbe` (`com.local.deviceprobe`, TrollStore `cryptid == 0`)
1. Mở **FakeInfo WK** → **Chọn App Reset** → **tích `DeviceProbe`** → bấm **Lưu**.
2. Kiểm tra qua Filza / WebDAV (`DeviceProbe.app/`):
   - `Frameworks/` chỉ chứa **`CoreDeviceSupport.framework/`** (**KHÔNG có** `CydiaSubstrate.framework`, `XoaInfo.dylib`, `WebKitUAHook.dylib`).
   - `.fakeinjector.manifest` chỉ có 1 dòng: `type=framework	name=CoreDeviceSupport.framework	path=@rpath/CoreDeviceSupport.framework/CoreDeviceSupport`.
3. Mở **DeviceProbe** → đối chiếu bảng kết quả (kỳ vọng tăng mạnh số mục **PASS** so với `32 PASS / 21 FAIL` cũ):
   - `CFNetwork.CFBundleVersion`: **PASS** (khớp `fakeCFNetwork`, không còn lộ `1390`).
   - `WebKit.CFBundleVersion`: **PASS** (khớp `fakeAppleWebKit`, không còn lộ `8614.1.25.0.30`).
   - `CTRadioAccessTechnology`: **PASS** (`CTRadioAccessTechnologyLTE`, không còn `(nil)`).
   - `sysctl hw.memsize (GB)`: **PASS** (tròn GB khớp `fakeMemorySize`, không còn bị hụt 1 GB).
   - **14/14 mục `MG *` (`SerialNumber`, `UniqueDeviceID`, `IMEI`, `IMEI2`, `MEID`, `WifiAddress`, `BluetoothAddress`, `UniqueChipID (ECID)`, `UniqueChipID (HEX)`, `ProductType`, `MarketingName`, `HardwarePlatform`, `BuildVersion`, `PlatformUUID`)**: **PASS** (trừ `IMEI2`/`MEID` nếu Plist để rỗng).
   - `WKWebView navigator.userAgent`: API hiện đúng `CPU iPhone OS <fake_ver>` chuẩn `WKWebView` trong app.
4. Vào **FakeInfo WK** → **bỏ tích `DeviceProbe`** → **Lưu** → xác nhận `Frameworks/` trống sạch, `.troll-fools.bak` & `.fakeinjector.manifest` đã xóa, SHA-256 `DeviceProbe` về đúng `c3ab5dcda12de81e47d555a8523adf71a449d3f083cf1f847af9f316f2539c65`.

---

### Milestone 2 (M2) — `TikTok1` (`com.zhiliaoapp.musically#001`, TrollStore `v39.5.0`)
1. Nếu `TikTok1` đang tiêm bản cũ: bỏ tích → **Lưu** → tích lại `TikTok1` → **Lưu**.
2. Mở **`TikTok1`** (chờ vào màn hình chính ~5 giây, không crash).
3. Kiểm tra qua WebDAV:
   - `TikTok.app/Frameworks/`: có `CoreDeviceSupport.framework`, **không còn** `CydiaSubstrate.framework` / `XoaInfo.dylib` / `WebKitUAHook.dylib`.
   - `Documents/XoainfoConfig/idfv_com_zhiliaoapp_musically_001.txt`: đã tự sinh UUID ổn định.
   - `Library/Preferences/com.zhiliaoapp.musically#001.plist`: `AWEWebViewDefaultUA` khớp `fakeVersion`, `kTTInstallAppRegion = US`.
   - `Library/Heimdallr/heimdallr.db`: `osVersion` khớp `fakeVersion`.
4. Test **Bỏ tích `TikTok1` → Lưu** (xác nhận gỡ sạch) rồi **Tích lại → Lưu**.

---

### Milestone 3 (M3) — `TikTok v48.2.0` (`com.ss.iphone.ugc.Ame`, App Store FairPlay `cryptid == 1`)
1. Tích **TikTok** (`com.ss.iphone.ugc.Ame`) → **Lưu** (`FakeInjector` tự chọn `AAAASingularity.framework/AAAASingularity` và chèn `@rpath/CoreDeviceSupport.framework/CoreDeviceSupport`, **0 `CydiaSubstrate.framework`**).
2. Mở **TikTok v48.2.0**:
   - Xác nhận mở mượt không crash, `AWEWebViewDefaultUA` khớp `fakeVersion`.
   - **Test nâng cao:** thử bấm **Đăng ký tài khoản** ngay khi đang tiêm `CoreDeviceSupport.framework` để xem việc loại bỏ `CydiaSubstrate` + `Dobby` + lọc `_dyld_get_image_name` có vượt luôn `Maximum attempts` → hiện OTP trực tiếp khi đang fake không!
3. Bỏ tích **TikTok** → **Lưu** (`eject --all`) → xác nhận `AAAASingularity` về đúng 100% SHA-256 gốc (`88651c5576f250f9e58da6a724723d7c23b7f9aad0bab92d1c63f5c1c259a6c6`), `Frameworks/` sạch 0 file thừa, mở app bấm Đăng ký hiện OTP.

---

### Milestone 4 (M4) — Edge Cases
1. **Inject 2 lần liên tiếp:** giữ tích `DeviceProbe` / chạy `inject:com.local.deviceprobe` 2 lần → `.troll-fools.bak` giữ nguyên SHA-256 gốc, `.fakeinjector.manifest` không bị nhân đôi dòng.
2. **Eject 2 lần liên tiếp:** bỏ tích → **Lưu** 2 lần → exit `0`, không báo lỗi UI.
3. **Reset Data (IDFV rotation):** bấm **Reset / Fake mới** → xác nhận `idfv_<bundleid>.txt` cũ bị xóa cùng container và lần mở app kế tiếp sinh IDFV mới.
