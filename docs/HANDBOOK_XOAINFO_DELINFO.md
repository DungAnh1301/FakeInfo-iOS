# SỔ TAY KỸ THUẬT & XỬ LÝ SỰ CỐ: TOOL PC + DELINFO + KEYCHAIN (iOS 16 / TrollStore)

> **Cập nhật lần cuối:** 2026-11-27  
> **Thiết bị kiểm chứng:** `00008030-000C559E1A3B402E` (`zũn’s iPhone`, iOS `16.0` `20A362`, `iPhone12,8`, TrollStore)  
> **Thư mục audit chuẩn:** `e:\ToolPC_XoaInfo\audit_backups\20261127_1315_XoaInfo_vs_DelInfo\` ([NOTES.md](file:///e:/ToolPC_XoaInfo/audit_backups/20261127_1315_XoaInfo_vs_DelInfo/NOTES.md))

---

## PHẦN 1: KIẾN TRÚC TỔNG THỂ HỆ THỐNG

### 1.1. Luồng giao tiếp giữa Tool PC và iPhone
1. **Tool PC** (`e:\ToolPC_XoaInfo\`):
   - Giao diện: [app_pyqt.py](file:///e:/ToolPC_XoaInfo/app_pyqt.py)
   - Engine chính: [xoainfo_engine.py](file:///e:/ToolPC_XoaInfo/xoainfo_engine.py)
   - Lưu/khôi phục RRS: [delinfo_save_rrs.py](file:///e:/ToolPC_XoaInfo/delinfo_save_rrs.py)
   - Inject/Eject dylib: [delinfo_injector.py](file:///e:/ToolPC_XoaInfo/delinfo_injector.py)
   - Đường truyền USB:
     - **Socket TCP port `21115`** (qua `usbmuxd` -> `DelInfo` daemon trên iPhone).
     - **Filza WebDAV port `21112`** (qua [usb_tunnel.py](file:///e:/ToolPC_XoaInfo/usb_tunnel.py) `UsbTunnelManager` -> đọc/ghi file trên iPhone, kiểm tra `keychain-2.db`).
     - **DVT (`pymobiledevice3`)**: dùng trong `wake_up_delinfo()` để đánh thức app `com.ienthach.delinfo` khi socket `21115` bị iOS đóng/ngủ.
2. **DelInfo trên iPhone** (`E:\XoaInfo\delinfo\`):
   - **`DelInfo`** ([loader_universal.c](file:///e:/XoaInfo/delinfo/loader_universal.c) + [core_save_rrs.h](file:///e:/XoaInfo/delinfo/core_save_rrs.h)):
     - Biên dịch bằng Zig (`aarch64-macos` patch Mach-O `platform=2`).
     - Có trong `TSRootBinaries` của [Info.plist](file:///e:/XoaInfo/delinfo/package_universal/Payload/DelInfo.app/Info.plist).
     - Khi nhận lệnh qua cổng `21115` (`uid=501`), tự spawn lại chính nó với `exec_root_cmd` dưới quyền `root (uid=0, persona 99)` để thao tác container, AppGroup, preferences, inject/eject, respring.
   - **`DelInfoKC`** ([DelInfoKC.m](file:///e:/XoaInfo/delinfo/DelInfoKC.m) + [delinfokc_ent.plist](file:///e:/XoaInfo/delinfo/delinfokc_ent.plist)):
     - Biên dịch bằng **Apple Xcode iOS SDK thật** (`xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=14.0 -fobjc-arc -O2 -framework Foundation -framework Security`) trên GitHub Actions `macos-latest` (repo `DungAnh1301/iproxy`, workflow `.github/workflows/build_delinfokc.yml`).
     - Chịu trách nhiệm **toàn bộ thao tác Keychain** qua Apple `Security.framework` (`clean`, `dump`, `restore`), tuyệt đối **không** dùng `sqlite3_open` lên `keychain-2.db` và **không** `killall -9 securityd`.

---

## PHẦN 2: CÁC LỖI GỐC ĐÃ TÌM RA & CÁCH ĐÃ FIX DỨT ĐIỂM

### 2.1. Lỗi 1: Inject/Eject dylib (`XoaInfo.dylib`) bị timeout / không đánh thức `DelInfo`
- **Triệu chứng:** Bấm Inject/Eject trên Tool PC không nhận phản hồi hoặc fail khi `DelInfo` đang ngủ.
- **Nguyên nhân:** `wake_up_delinfo()` chưa kích hoạt cho lệnh `inject`/`eject` và timeout quá ngắn.
- **Cách fix:** Thêm `"inject"` / `"eject"` vào danh sách trigger `wake_up_delinfo()` và tăng timeout (`25s`/`15s`) trong [xoainfo_engine.py](file:///e:/ToolPC_XoaInfo/xoainfo_engine.py), [app_pyqt.py](file:///e:/ToolPC_XoaInfo/app_pyqt.py), [delinfo_injector.py](file:///e:/ToolPC_XoaInfo/delinfo_injector.py).
- **Kết quả kiểm chứng:** Cả 5 clone TikTok (`com.zhiliaoapp.musically#001`..`#005`) đều xác nhận `injected: 1`.

### 2.2. Lỗi 2 (Nghiêm trọng nhất): `SecItemCopyMatching` / `SecItemDelete` / `SecItemAdd` trả về `0` giả (`NULL`) và không đụng được Keychain
- **Triệu chứng:**
  - Gọi `clean_keychain` trả về `sec_deleted: 0, matched: 0, copy_err: 0` (hoặc `56` giả khi gọi dict chuỗi, nhưng `keychain-2.db` vẫn còn nguyên `12` dòng `858FPG75R9.*`).
  - Thậm chí gọi `SecItemDelete(@{})` (dict rỗng, chuẩn Apple phải trả `-50` `errSecParam`) cũng trả về **`0`**!
- **Quá trình loại trừ sai lầm:**
  - Không phải do Zig compiler (`DelInfoKC` compile bằng Xcode iOS SDK thật cũng bị y hệt).
  - Không phải do `flags = 0x2` (`CS_ADHOC`) hay `5-slot` vs `6-slot` (`slot 0x10000`).
  - Không phải do `Info.plist` hash lệch từ `fakeinfo` (đã tách hoàn toàn khỏi `e:\XoaInfo\fakeinfo`).
- **Nguyên nhân gốc tìm được từ `syslog` thực tế trên iPhone:**
  1. Trên iOS 16.0 chạy TrollStore, kernel kích hoạt **`App Store Fast Path`**, chỉ cấp `csflags = 0x22007305` — **không có cờ `CS_PLATFORM_BINARY` (`0x04000000`)**.
  2. Khi binary mang các entitlement đặc quyền cao như **wildcard `<string>*</string>` trong `keychain-access-groups`** hoặc nhóm **`com.apple.keystore.*`** (`access-keychain-keys`, `lockassertion`, `sik.access`), `securityd` kiểm tra `CS_PLATFORM_BINARY`. Vì thiếu cờ này, `securityd` chặn ngay tại cổng XPC:
     ```text
     securityd{securityd}[137]: serverxpc: client is not a platform binary: 0x22007305
     ```
     → Mọi lệnh `SecItem*` bị từ chối ở tầng XPC và trả `0` rỗng (`NULL`).
  3. Đối chiếu `syslog` khi bấm `Xóa Data` trên `XoaInfo.app`: chính `XoaInfo.app/XoaInfo` cũng bị `0x22007305`, nhưng `XoaInfo.app/daemon/XoaInfoD` lại chạy được `copy_matching (1)` và `delete (3)` qua `securityd` vì nó **không dùng `<string>*</string>`** và **không có `com.apple.keystore.*`**, mà liệt kê danh sách group cụ thể kèm `com.apple.private.system-keychain` và `com.apple.private.syncbubble-keychain`.
- **Lỗi phụ phát hiện ngay sau khi thông XPC `securityd`:**
  - Khi thông được `securityd` (`empty_del_st: -50`, `matched: 53`), lệnh `SecItemDelete` báo lỗi `-50`:
    ```text
    "kSecUseAuthenticationUISkip is allowed only for SecItemCopyMatching"
    ```
  - Apple chỉ cho phép key `kSecUseAuthenticationUI: kSecUseAuthenticationUISkip` trong `SecItemCopyMatching`, cấm truyền vào `SecItemDelete`.
- **Cách fix triệt để:**
  1. Tạo [delinfokc_ent.plist](file:///e:/XoaInfo/delinfo/delinfokc_ent.plist): bỏ `<string>*</string>` và bỏ `com.apple.keystore.*`, giữ `com.apple.private.system-keychain`, `com.apple.private.syncbubble-keychain`, `com.apple.networkextension.keychain`, và liệt kê cụ thể các group TikTok (`858FPG75R9.*`, `MJ797D8U6F.*`, `TQ62GSZBBR.*`, `com.zhiliaoapp.musically`, `com.ss.iphone.ugc.Ame`, `Bytemod`, v.v.).
  2. Ký `DelInfoKC` trực tiếp trên macOS runner bằng `codesign -f -s - --entitlements delinfokc_ent.plist DelInfoKC` (để Apple `codesign` sinh chuẩn cả `slot 0x5` XML lẫn `slot 0x7` DER), và trong [rebuild_and_upload.py](file:///e:/XoaInfo/delinfo/rebuild_and_upload.py) copy thẳng `DelInfoKC` vào `.app` (không dùng `sign_6slots_delinfo.py` đè lên `DelInfoKC`).
  3. Xóa `kSecUseAuthenticationUISkip` khỏi mọi query `SecItemDelete` trong [DelInfoKC.m](file:///e:/XoaInfo/delinfo/DelInfoKC.m).

### 2.3. Lỗi 3: Đồng bộ Keychain cho `save_rrs` & `restore_rrs` / `restore_rrs_spring`
- **Vấn đề:** `rrs_build_keychain_bplist` và `restore_keychain_plist_to_db` trong [core_save_rrs.h](file:///e:/XoaInfo/delinfo/core_save_rrs.h) trước đây gọi `SecItemCopyMatching` / `SecItemAdd` trực tiếp trong binary Zig `DelInfo` (vốn mang `slot 5` cũ bị `securityd` chặn `0x22007305`).
- **Cách fix:**
  - Cập nhật `cmdDump` và `cmdRestore` trong [DelInfoKC.m](file:///e:/XoaInfo/delinfo/DelInfoKC.m) theo đúng schema XML 4-key của `keychain.plist` (`{"cert": [], "genp": [...], "inet": [...], "keys": []}`, có `SecAccessControlCopyData` / `SecAccessControlCreateFromData`).
  - Nối `DelInfoKC dump` vào `rrs_build_keychain_bplist` và `DelInfoKC restore` vào `restore_keychain_plist_to_db` trong [core_save_rrs.h](file:///e:/XoaInfo/delinfo/core_save_rrs.h).

---

## PHẦN 3: KẾT QUẢ KIỂM CHỨNG THỰC TẾ ĐÃ ĐẠT

1. **Test `clean_keychain` độc lập:**
   - Response: `{'status': 'success', 'uid': 0, 'euid': 0, 'sec_deleted': 53, 'matched': 53, 'copy_err': -25300, 'genp_st': 0, 'empty_del_st': -50, 'sql_deleted': 0}`
   - `keychain-2.db`: `858FPG75R9`: `12 -> 0`, `MJ797D8U6F`: `33 -> 0`, `HMA`: `17` (nguyên), `ExpressVPN`: `16` (nguyên).
2. **Test trên Tool PC với nick TikTok#1 đăng nhập thật:**
   - Sau khi đăng nhập `TikTok#1`: `keychain-2.db` ghi nhận `858FPG75R9 = 20`, `total_genp = 389`.
   - Bấm **Lưu RRS + Reset Data**: `858FPG75R9` giảm **`20 -> 0`**, `total_genp = 369`.
   - Bấm **Restore + Respring**: `858FPG75R9` tăng **`0 -> 12`**, `total_genp = 382`, mở `TikTok#1` vào lại đúng nick mượt mà.
   - `HMA = 17` và `ExpressVPN = 16` giữ nguyên trong suốt toàn bộ chu trình.
3. **Bộ `Packaged`..`Packaged6`:** giữ nguyên trong [00008030-000C559E1A3B402E.json](file:///e:/ToolPC_XoaInfo/device_packs/00008030-000C559E1A3B402E.json).

---

## PHẦN 4: QUY TRÌNH CHẨN ĐOÁN NHANH KHI GẶP LỖI SAU NÀY

### Tình huống A: Sau này có clone mới / app mới mà Keychain không xóa hoặc không lưu được
1. **Kiểm tra `agrp` thực tế trong `keychain-2.db`:**
   - Mở Filza WebDAV + chạy `UsbTunnelManager` (`127.0.0.1:21112`), kéo `/private/var/Keychains/keychain-2.db` (+ `-wal`, `-shm`) về máy.
   - Chạy SQLite đọc: `SELECT agrp, count(*) FROM genp GROUP BY agrp;`
   - Nếu thấy `agrp` mới chưa có trong danh sách:
     1. Thêm `agrp` đó vào [delinfokc_ent.plist](file:///e:/XoaInfo/delinfo/delinfokc_ent.plist) (**TUYỆT ĐỐI KHÔNG thêm `<string>*</string>`**).
     2. Thêm pattern nhận diện vào `buildPatterns` trong [DelInfoKC.m](file:///e:/XoaInfo/delinfo/DelInfoKC.m) (nếu chưa có).
     3. Build lại `DelInfoKC` trên GitHub Actions -> chạy `python E:\XoaInfo\delinfo\rebuild_and_upload.py` -> cài lại `DelInfo.tipa` qua TrollStore.

### Tình huống B: Nghi ngờ `DelInfoKC` mất kết nối `securityd`
1. **Test nhanh không cần đọc DB:** Gọi `clean_keychain` và nhìn 2 trường:
   - `empty_del_st` phải là **`-50`** (`errSecParam`). Nếu `empty_del_st == 0` là bị `securityd` chặn ở cổng XPC!
   - `genp_st` phải là **`0`** (nếu có item) hoặc **`-25300`** (`errSecItemNotFound`, nếu sạch).
2. **Bắt `syslog` trực tiếp để soi lỗi trong 5 giây:**
   - Chạy `pymobiledevice3 syslog live --udid <UDID>` và lọc từ khóa `DelInfoKC`, `securityd{`, `serverxpc`, `AppleMobileFileIntegrity`.
   - Nếu thấy `serverxpc: client is not a platform binary: 0x22007305` -> kiểm tra lại xem trong entitlement có lỡ dính `<string>*</string>` hoặc `com.apple.keystore.*` không.

### Tình huống C: Cẩn tắc khi dùng `Restore + Respring` với nhiều clone TikTok (`#1..#5`)
- `Restore + Respring` khôi phục toàn bộ `com.ienthach.XoaInfoConfig.plist` (máy fake) cho cả 5 clone dùng chung.
- Sau khi Restore 1 bản RRS cũ (ví dụ mới chỉ có TikTok 1) rồi đăng nhập tiếp TikTok 2, 3, 4, 5: cả 5 clone vẫn dùng **cùng 1 bộ thông số máy fake**, không bị lệch máy.
- Khi đăng nhập đủ cả 5 nick xong, nhớ tick đủ cả 5 app rồi bấm **Lưu RRS + Reset Data** sang note mới để tránh mất nick 2..5.

### Tình huống D: Tuyệt đối tránh để không hỏng `keychain-2.db`
- **Không** chạy `sqlite3_open` sửa trực tiếp `/private/var/Keychains/keychain-2.db` và **không** `killall -9 securityd` (vì mở DB dưới quyền `root` rất dễ đổi owner `-wal`/`-shm` từ `64:64` `_securityd` sang `0:0`, làm `securityd` mất quyền ghi và hỏng toàn bộ keychain của máy).
- Toàn bộ thao tác `clean` / `dump` / `restore` keychain phải đi qua `DelInfoKC` (`Security.framework`).

---

## PHẦN 5: BẢN ĐỒ FILE QUAN TRỌNG CẦN NHỚ

| Thành phần | Đường dẫn | Vai trò |
| :--- | :--- | :--- |
| Keychain Helper (Xcode) | [DelInfoKC.m](file:///e:/XoaInfo/delinfo/DelInfoKC.m) | Binary iOS SDK thật gọi `SecItemCopyMatching` / `SecItemDelete` / `SecItemAdd` |
| Entitlements của `DelInfoKC` | [delinfokc_ent.plist](file:///e:/XoaInfo/delinfo/delinfokc_ent.plist) | Danh sách group tường minh (không `*`, không `com.apple.keystore.*`) |
| Daemon chính trên iPhone | [loader_universal.c](file:///e:/XoaInfo/delinfo/loader_universal.c) | Server cổng `21115`, gọi `DelInfoKC clean` |
| Logic Save/Restore RRS | [core_save_rrs.h](file:///e:/XoaInfo/delinfo/core_save_rrs.h) | Gọi `DelInfoKC dump` & `DelInfoKC restore` |
| Script build & upload | [rebuild_and_upload.py](file:///e:/XoaInfo/delinfo/rebuild_and_upload.py) | Compile Zig `DelInfo`, copy `DelInfoKC` Xcode, đóng gói & upload `v5.4/DelInfo.tipa` |
| Ký số 5-slot cho `DelInfo` | [sign_6slots_delinfo.py](file:///e:/XoaInfo/delinfo/sign_6slots_delinfo.py) | Ký 5-slot (không gắn `slot 0x10000` giả) cho `DelInfo` |
| Engine Tool PC | [xoainfo_engine.py](file:///e:/ToolPC_XoaInfo/xoainfo_engine.py) | Điều phối `reset_data`, `clean_keychain`, `wake_up_delinfo` |
| Device Pack cố định | [00008030-000C559E1A3B402E.json](file:///e:/ToolPC_XoaInfo/device_packs/00008030-000C559E1A3B402E.json) | Lưu `Packaged`..`Packaged6` chuẩn của máy |
