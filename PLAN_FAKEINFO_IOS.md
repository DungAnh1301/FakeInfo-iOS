# KẾ HOẠCH XÂY DỰNG DỰ ÁN `FakeInfo.app` (CHẠY ĐỘC LẬP TRÊN IPHONE, KHÔNG CẦN TOOL PC)

## 1. Mục tiêu
Xây dựng ứng dụng iOS TrollStore mang tên **`FakeInfo.app`** (`com.ienthach.fakeinfo` hoặc giữ tương thích config `com.ienthach.XoaInfoConfig.plist`) có **giao diện UIKit trực tiếp trên iPhone** giống `XoaInfo.app`, sử dụng toàn bộ phần lõi đã kiểm chứng từ `DelInfo` + `DelInfoKC` để người dùng thao tác 1 chạm ngay trên điện thoại, không cần Tool PC.

---

## 2. Cấu trúc thư mục dự án `E:\FakeInfo_iOS\`
- `core_engine/`: Toàn bộ đầu não C/ObjC đã chạy ổn từ `DelInfo` (`loader_universal.c`, `core_save_rrs.h`, `fake_generator.h`, `hardware_matrix.h`, `DelInfoKC.m`, entitlements & script sign/build).
- `ui_src/`: Mã nguồn giao diện UIKit (`Objective-C`) của `FakeInfo.app` (sẽ phát triển ở các bước tiếp theo).
- `resources/`: Tài nguyên nhúng vào `FakeInfo.app` (`XoaInfo.dylib`, `bin/XoaInfocmd`, `XoainfoConfig/`, `DelInfoKC`, `Info.plist`).
- `docs/`: Toàn bộ sổ tay kỹ thuật & bài học kinh nghiệm (`HANDBOOK_XOAINFO_DELINFO.md`, `GIAI_THICH_DELINFO_VA_XOAINFO_APP.md`, ...).
- `build/` & `releases/`: Thư mục chứa file biên dịch trung gian và `.tipa` đầu ra.

---

## 3. Nguyên tắc kỹ thuật bắt buộc (rút ra từ quá trình xử lý `DelInfo`)
1. **Keychain qua `Security.framework` (`DelInfoKC` / `FakeInfoKC`):**
   - Tuyệt đối **không** dùng `sqlite3_open` ghi/xoá trực tiếp `/private/var/Keychains/keychain-2.db` và **không** `killall -9 securityd`.
   - Helper Keychain phải biên dịch bằng **Apple Xcode iOS SDK** (qua GitHub Actions `macos-latest` hoặc máy Mac) và ký **explicit `keychain-access-groups`** (không dùng wildcard `*`, không dùng `com.apple.keystore.*`) để tránh lỗi `serverxpc: client is not a platform binary: 0x22007305` dưới TrollStore iOS 16.
   - Không truyền `kSecUseAuthenticationUISkip` vào `SecItemDelete` (chỉ dùng cho `SecItemCopyMatching`, tránh lỗi `-50`).
2. **Xả RAM triệt để khi Reset Data & Save/Restore RRS:**
   - **Reset Data:** kill app mục tiêu → clean keychain (`DelInfoKC`) → wipe container + AppGroup → `kill_process_by_name("pasted")` → `rrs_rotate_lsd_identifiers()` + **`kill_process_by_name("lsd")`** → ghi `com.ienthach.XoaInfoConfig.plist` + 4 file `Documents/XoainfoConfig/` → `kill_process_by_name("cfprefsd")` + bắn Darwin Notification (`com.ienthach.XoaInfo`, `com.ienthach.XoaInfoConfig.reload`).
   - **Save RRS:** kill app retention (`150ms` flush WAL) → `DelInfoKC dump` → nén `.tar.gzip` + `SytemFile` (7z pass `2347612`) → nếu `Lưu + Reset` thì chạy Reset Data ngay sau đó.
   - **Restore RRS:** kill app mục tiêu → giải mã `SytemFile` → nạp `keychain.plist` qua `DelInfoKC restore` → `kill_process_by_name("pasted")` trước khi ghi Pasteboard → ghi `lsdidentifiers.plist` + **`kill_process_by_name("lsd")`** → giải nén `.tar.gzip` (chown `501:501`) + rải 4 file `XoainfoConfig` → `kill_process_by_name("cfprefsd")` + Darwin reload (và kill `SpringBoard` + `backboardd` nếu chọn `Restore + Respring`).
3. **Nâng quyền Root Persona ngay trong app UIKit:**
   - App UIKit chạy dưới `mobile` (`UID 501`) sẽ gọi binary/chế độ `exec_root_cmd` (qua `posix_spawnattr_set_persona_np` UID `0`) cho các thao tác cần root (`wipe`, `lsd`, `cfprefsd`, `XoaInfocmd`, `DelInfoKC`), tách biệt hẳn luồng UI (không làm đơ giao diện).
4. **Phát hành `.tipa`:**
   - Luôn đóng gói thành `FakeInfo.tipa` và upload lên GitHub Release để cài qua TrollStore (không đẩy trực tiếp vào iPhone).

---

## 4. Lộ trình triển khai từng giai đoạn
- **Giai đoạn 1 — Khung dự án & Build Pipeline (Xcode / GitHub Actions):**
  - Tách `loader_universal.c` thành thư viện/CLI lõi (`FakeInfoCore`) không phụ thuộc socket PC, giữ nguyên engine `execute_full_reset_data`, `execute_save_rrs_reset`, `execute_restore_rrs`, `inject/eject` (`XoaInfocmd`).
  - Tạo workflow GitHub Actions compile `FakeInfo` (UIKit) + `FakeInfoKC` bằng `xcrun -sdk iphoneos clang` → ký entitlements → đóng gói `FakeInfo.tipa`.
- **Giai đoạn 2 — Màn hình chính (`MainViewController`):**
  - Hiển thị thông số fake hiện tại (`Model`, `iOS`, `Serial`, `IMEI`, `UDID`, `IP VPN` live từ `fetch_live_ip`, `Carrier`, `Timezone`).
  - Các nút thao tác chính: **Reset Data**, **Lưu RRS**, **Lưu RRS + Reset Data**, **Respring**, **Check IP VPN**.
- **Giai đoạn 3 — Màn hình Quản lý App (`AppListViewController`):**
  - Quét app cài đặt trên máy (`scan_all_injected_apps` + `LSApplicationWorkspace`).
  - Cho phép tick chọn `ListAppReset`, `ListAppRetention` và bấm **Inject / Eject `XoaInfo.dylib`** trực tiếp trên iPhone.
- **Giai đoạn 4 — Màn hình Quản lý RRS (`RRSListViewController`):**
  - Đọc danh sách profile trong `/private/var/mobile/Media/XoaInfo/` (`GhiChu`, `CreatedAt`, `LastRS.txt`, dung lượng).
  - Hỗ trợ tìm kiếm, xem chi tiết, xoá RRS, **Restore RRS**, **Restore + Respring**.
- **Giai đoạn 5 — Màn hình Cài đặt (`FakeSettingsViewController`):**
  - Cấu hình khoảng đời máy (`FromModel`–`ToModel`), dải iOS (`FromVersion`–`ToVersion`), bật/tắt các tuỳ chọn fake (`optionFakeModel`, `optionFakeVersion`, `optionFakeCarrier`, `optionFakeLocation`, `optionFakeTimeZone`, `optionBlockWebGL`, `optionSerialSystem`, ...), lưu thẳng vào `com.ienthach.XoaInfoConfig.plist` và bảo toàn `Packaged`..`Packaged6`.
