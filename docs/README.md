# CLEAN_BASE — BỘ NÃO CHUẨN TOOL PC + DELINFO & KHO KIẾN THỨC (2026-11-27)

Thư mục này gom toàn bộ các file nguồn "bộ não" đang chạy thực tế và toàn bộ tài liệu kỹ thuật đã kiểm chứng, loại bỏ hoàn toàn các file rác (`check_*`, `test_*`, ảnh chụp màn hình, DB tạm) để sau này đọc lại và xử lý nhanh gọn.

---

## 1. Cấu trúc thư mục

- **`01_ToolPC_Core/`**: Toàn bộ mã nguồn lõi của Tool PC (`app_pyqt.py`, `xoainfo_engine.py`, `afc_manager.py`, `usb_tunnel.py`, `delinfo_*.py`, `config/`, `templates/`, `device_packs/00008030-000C559E1A3B402E.json`).
- **`02_DelInfo_iOS_Core/`**: Toàn bộ mã nguồn C/Objective-C + script build/sign của `DelInfo` và `DelInfoKC` (`loader_universal.c`, `core_save_rrs.h`, `fake_generator.h`, `hardware_matrix.h`, `DelInfoKC.m`, `delinfokc_ent.plist`, `sign_6slots_delinfo.py`, `rebuild_and_upload.py`, `upload_tipa_all.py`).
- **`03_Docs_Knowledge/`**: Hệ thống tài liệu đối chiếu & xử lý sự cố:
  1. `HANDBOOK_XOAINFO_DELINFO.md`: Sổ tay tổng hợp lỗi gốc, số liệu test A-Z và playbook xử lý sự cố.
  2. `GIAI_THICH_DELINFO_VA_XOAINFO_APP.md`: Giải thích chi tiết từng hàm của `DelInfo`, các hàm đọc được trong `XoaInfo.app` (và phần obfuscated), cùng danh sách các hàm keychain cũ không dùng được.
  3. `CAM_NANG_KY_THUAT_VA_FIX_LOI.md`: Cấu trúc `SytemFile` (7z pass `2347612`), `.tar.gzip`, `Notes.plist`, `LastRestoreRRS`.
  4. `NOTES_AUDIT_20261127.md`: Nhật ký backup & đối chiếu `XoaInfo.app` vs `DelInfo` ngày `2026-11-27`.

---

## 2. Tóm tắt kiến thức cốt lõi (đặc biệt 3 điểm xả RAM & Keychain)

### A. 3 kiến thức xả RAM / daemon trên iOS khi Reset Data & Save/Restore RRS
1. **`lsd` (LaunchServices — giữ `IDFV` / `IDFA` trong RAM):**
   - `rrs_rotate_lsd_identifiers()` (Reset Data) và `execute_restore_rrs()` (Restore RRS) ghi file `/private/var/containers/Shared/SystemGroup/.../Library/Caches/com.apple.lsdidentifiers.plist` xuống đĩa.
   - Bắt buộc phải gọi **`kill_process_by_name("lsd")`** ngay sau khi ghi file để `lsd` khởi động lại và nạp `LSVendorIdentifier` (`IDFV`) + `LSAdvertiserIdentifier` (`IDFA`) mới vào RAM (nếu không kill `lsd`, `lsd` vẫn trả `IDFV`/`IDFA` cũ trong RAM khi app mở lại).
2. **`cfprefsd` + Darwin Notification (giữ cấu hình `XoaInfoConfig` trong RAM):**
   - `post_xoainfo_reload_notifications()` trong `fake_generator.h` gọi **`kill_process_by_name("cfprefsd")`** và bắn 2 Darwin Notification (`com.ienthach.XoaInfo`, `com.ienthach.XoaInfoConfig.reload`) để `cfprefsd` và `XoaInfo.dylib` nạp lại cấu hình mới.
3. **`pasted` (Pasteboard — giữ clipboard trong RAM):**
   - Trong `wipe_system_traces_root()` (Reset Data) và `execute_restore_rrs()` (Restore RRS), gọi **`kill_process_by_name("pasted")`** trước khi xoá/ghi đè `/private/var/mobile/Library/Caches/com.apple.Pasteboard` để tránh `pasted` giữ clipboard cũ trong RAM hoặc ghi đè ngược lại đĩa.
   - Ngoài ra, lúc **Save RRS** (`execute_save_rrs_reset`), phải kill toàn bộ app retention (`kill_app_by_bundle_id` + `usleep(150000)`) trước khi nén `.tar.gzip` để SQLite WAL flush hết xuống đĩa; lúc **Restore + Respring** (`restore_rrs_spring:`), kill thêm `SpringBoard` và `backboardd`.

### B. Keychain (`Security.framework`) & Entitlements trên iOS 16 TrollStore
- **Không** dùng `sqlite3_open` ghi/xoá trực tiếp `/private/var/Keychains/keychain-2.db` và **không** `killall -9 securityd`. Mọi thao tác `clean`, `dump`, `restore` chạy qua binary **`DelInfoKC`** dùng Apple `Security.framework` (`SecItemCopyMatching`, `SecItemDelete`, `SecItemAdd`).
- Dưới TrollStore iOS 16 (`App Store Fast Path`, `csflags = 0x22007305`), **không** được để wildcard `<string>*</string>` trong `keychain-access-groups` hay `com.apple.keystore.*` trong `delinfokc_ent.plist`, nếu không `securityd` chặn với lỗi `serverxpc: client is not a platform binary: 0x22007305`. Phải liệt kê explicit các access group (`858FPG75R9.*`, `MJ797D8U6F.*`, ...).
- **Không** truyền `kSecUseAuthenticationUISkip` vào query `SecItemDelete` (chỉ dùng cho `SecItemCopyMatching`, truyền vào `SecItemDelete` sẽ bị lỗi `-50`).

### C. Quy tắc vận hành bắt buộc
1. **Không đẩy file `DelInfo.tipa` trực tiếp vào iPhone** — luôn build qua `rebuild_and_upload.py` để đẩy lên GitHub release (`https://github.com/DungAnh1301/iproxy/releases/download/v5.4/DelInfo.tipa`).
2. **Giữ nguyên bộ `Packaged`..`Packaged6`** trong `device_packs/00008030-000C559E1A3B402E.json`.
3. **Khi `WKWebView` / TikTok gặp giới hạn xác minh:** luôn kiểm tra song song 3 lớp: (1) `DelInfoKC` (`858FPG75R9: 0`), (2) `lsd` / `cfprefsd` / `pasted` đã restart, và (3) IP/VPN sạch + đối chứng với `XoaInfo.app`.
