# GIẢI THÍCH CHI TIẾT CÁCH HOẠT ĐỘNG & CÁC HÀM: `DelInfo` VÀ `XoaInfo.app`

> **Nguyên tắc tài liệu:** Chỉ ghi nhận những thành phần, hàm, symbol, import và hành vi đã kiểm tra trực tiếp từ mã nguồn, binary (`Mach-O`), và `syslog` thực tế tính đến thời điểm hiện tại (`2026-11-27`). Những class/hàm bị **obfuscated** hoặc **stripped** chưa dịch ngược phần thân được ghi rõ là **Không biết / Chưa dịch ngược được**, tuyệt đối không phỏng đoán.
>
> **Trạng thái chốt mốc (`2026-11-27`):** Tạm thời lưu chuẩn bộ kiến thức `DelInfo` + `XoaInfo.app` ở mức hiện tại để sử dụng và theo dõi thêm độ ổn định của `DelInfo` khi vận hành thực tế.

---

## PHẦN 1: KIẾN TRÚC & CÁCH HOẠT ĐỘNG CỦA `DelInfo` (TRÊN IPHONE + TOOL PC)

### 1.1. Tổng quan luồng hoạt động
`DelInfo` gồm 2 phần phối hợp với nhau:
1. **Trên iPhone (`DelInfo.app`)**:
   - `DelInfo` (`loader_universal.c`): app chạy UIKit + 2 luồng nền nhận lệnh từ Tool PC:
     - **File IPC (`ipc_worker`)**: poll `/private/var/mobile/Media/request.txt` (hoặc `Documents/request.txt`) mỗi `80ms`, chạy lệnh qua `execute_delinfo_command`, ghi kết quả ra `response.json`.
     - **TCP Socket Server (`tcp_server_worker`)**: lắng nghe cổng `21115` (`0.0.0.0:21115`), Tool PC kết nối qua USB tunnel (`usbmuxd` / `usb_tunnel.py`), gửi 1 dòng lệnh kết thúc bằng `\n`, nhận JSON trả về.
   - `DelInfoKC` (`DelInfoKC.m`): binary CLI độc lập biên dịch bằng Xcode iOS SDK, link `Foundation` + `Security.framework`, chuyên làm 3 việc với `securityd`: `clean`, `dump`, `restore` keychain qua Apple API chính thống (`SecItemCopyMatching`, `SecItemDelete`, `SecItemAdd`).
   - `bin/XoaInfocmd`: CLI phụ trách inject/eject `XoaInfo.dylib` vào `.app/Frameworks/` của app mục tiêu (như TikTok, SpeedTest).
2. **Trên Windows (`Tool PC`)**:
   - Điều phối qua các module Python: `delinfo_reset_data.py`, `delinfo_save_rrs.py`, `delinfo_injector.py`, `delinfo_managed_apps.py`, `xoainfo_engine.py`, `afc_manager.py`, `usb_tunnel.py`.

---

### 1.2. Chi tiết từng hàm trong `DelInfo` (`E:\XoaInfo\delinfo\`)

#### A. `DelInfoKC.m` (Helper thao tác Keychain qua `Security.framework`)
- `itemMatchesPatterns(NSDictionary *item, NSArray<NSString *> *pats)` (`L39`):
  - Kiểm tra 1 keychain item (`agrp`, `svce`, `acct`, `srvr`, `labl`, `desc`) có khớp với danh sách pattern truyền vào hay không (ví dụ `858FPG75R9`, `MJ797D8U6F`, `musically`, `tiktok`).
- `cmdClean(NSString *appsCsv)` (`L51`):
  - Duyệt qua các keychain class (`kSecClassGenericPassword`, `kSecClassInternetPassword`, `kSecClassCertificate`, `kSecClassKey`).
  - Dùng `SecItemCopyMatching` (kèm `kSecUseAuthenticationUISkip` chỉ cho bước đọc) lấy danh sách item thuộc các access group/pattern của app cần xoá (`TikTok`, `SpeedTest`, v.v.).
  - Xoá từng item khớp bằng `SecItemDelete` (không truyền `kSecUseAuthenticationUISkip` vì Apple cấm dùng key này cho `SecItemDelete`, gây lỗi `-50`).
  - Trả JSON thống kê: `uid`, `euid`, `sec_deleted`, `matched`, `copy_err`, `genp_st`, `empty_del_st`, `sql_deleted: 0`.
- `cmdDump(NSString *appsCsv, NSString *outPath)` (`L121`):
  - Gọi `SecItemCopyMatching` (kèm `kSecReturnAttributes` + `kSecReturnData`) để trích xuất toàn bộ item khớp app từ `securityd`.
  - Ghi ra file XML plist (`keychain.plist`) theo schema 4 key: `{"cert": [], "genp": [...], "inet": [...], "keys": []}` (trường dữ liệu binary `v_Data` được giữ dạng `NSData`).
- `addItemsForClass(NSArray *items, id secClass)` (`L191`):
  - Hàm nội bộ cho `cmdRestore`: lọc sạch các key hệ thống chỉ-đọc (`cdat`, `mdat`, `sha1`, `persistref`, `v_PersistentRef`, v.v.), đặt `kSecClass = secClass`, gọi `SecItemAdd` nạp từng item vào `securityd`. Nếu gặp `errSecDuplicateItem` (`-25299`), xoá bản cũ rồi add lại hoặc bỏ qua tuỳ logic hàm.
- `cmdRestore(NSString *inPath)` (`L226`):
  - Đọc `keychain.plist` (4 key `cert`, `genp`, `inet`, `keys`), gọi `addItemsForClass` cho từng lớp và trả JSON số lượng đã nạp.
- `main(int argc, char *argv[])` (`L252`):
  - Parse subcommand CLI: `clean <apps_csv>`, `dump <apps_csv> <out_plist>`, `restore <in_plist>`.

#### B. `loader_universal.c` (Daemon/App chính trên iPhone, cổng `21115`)
- **Quản lý tiến trình & quyền root:**
  - `kill_process_by_name(const char *proc_name)` (`L29`): tìm và kill tiến trình theo tên (ví dụ `SpringBoard`, `backboardd`).
  - `kill_app_by_bundle_id(const char *bundle_id, const char *known_bundle_path)` (`L466`): kill đúng app mục tiêu (hỗ trợ cả app clone có hậu tố `#001`, `#002`...).
  - `run_tool_spawn(const char *tool_name, ...)` (`L904`): spawn binary con (`XoaInfocmd`, `DelInfoKC`, v.v.) và thu stdout/stderr.
  - `run_self_persona(...)` (`L968`), `run_self_root(...)` (`L1024`), `run_self_mobile(...)` (`L1028`), `run_child_plain(...)` (`L1032`): cơ chế tự nâng/hạ quyền (Root Persona `99` UID `0` hoặc Mobile UID `501`) khi `DelInfo` cần chạy lệnh với quyền `root` hoặc `mobile`.
- **Keychain (gọi sang `DelInfoKC`):**
  - `clean_apps_keychain_impl(...)` (`L91`), `clean_apps_keychain(...)` (`L108`), `clean_tiktok_keychain(...)` (`L183`): spawn `DelInfoKC clean <apps>` để xoá keychain qua `securityd`.
  - `restore_tiktok_keychain(...)` (`L187`): spawn `DelInfoKC restore <path>` để nạp lại keychain.
  - `repair_keychain_diag(...)` (`L112`): chẩn đoán trạng thái keychain.
- **Xoá dữ liệu & dấu vết hệ thống:**
  - `remove_dir_contents_recursive(...)` (`L264`): xoá đệ quy nội dung thư mục, giữ lại tối đa 2 tên ngoại lệ (`keep_name1`, `keep_name2`).
  - `wipe_single_container(...)` (`L289`): làm sạch Data Container của 1 app (`/var/mobile/Containers/Data/Application/<UUID>/`), dọn `Documents/`, `Library/`, `tmp/`...
  - `wipe_shared_app_group(...)` (`L333`): dọn dữ liệu App Group dùng chung.
  - `wipe_safari_system_traces(...)` (`L349`): xoá dấu vết Safari/WebKit hệ thống.
  - `wipe_system_traces_root(...)` (`L507`): dọn các file cache/dấu vết hệ thống dưới quyền root.
  - `wipe_containers_cmd(...)` (`L522`): xử lý lệnh `wipe_app:` / `wipe_container:` / `wipe_apps:`.
  - `execute_full_reset_data(...)` (`L576`): thực thi chuỗi Reset Data hoàn chỉnh (kill app, wipe container, clean keychain qua `DelInfoKC`, dọn dấu vết hệ thống, rotate `lsd` identifiers, sinh cấu hình thiết bị fake mới).
- **Inject / Eject Dylib & Quản lý App:**
  - `find_container_by_bundle_id(...)` (`L363`): tìm đường dẫn Data Container theo bundle ID.
  - `remove_app_fake_configs(...)` (`L367`): xoá `Documents/XoainfoConfig` của app.
  - `scan_all_injected_apps(...)` (`L388`): quét toàn bộ app xem app nào đang có `XoaInfo.dylib`/`FakeInfo.dylib` hoặc `XoainfoConfig`.
  - `get_bundle_executable(...)` (`L667`): đọc `CFBundleExecutable` trong `Info.plist`.
  - `native_inject(...)` (`L692`) & `native_eject_all(...)` (`L824`): helper inject/eject native. Trong `execute_delinfo_command`, luồng `inject:` / `eject:` hiện gọi `XoaInfocmd` (với app user) hoặc copy thẳng `XoainfoConfig` vào `Documents/` (với app hệ thống như Safari).
- **Mạng & Bộ điều phối lệnh:**
  - `fetch_live_ip(...)` (`L601`): gọi `ip-api.com` trực tiếp từ iPhone (đi qua VPN đang bật trên máy) để lấy IP, quốc gia, múi giờ, toạ độ thật của VPN.
  - `execute_delinfo_command(...)` (`L1062`): router nhận chuỗi lệnh (`inject:`, `eject:`, `check_inject:`, `scan_injected`, `clean_keychain:`, `restore_keychain:`, `wipe_app:`, `reset_data`, `generate_fake:`, `save_rrs_reset:`, `restore_rrs:`, `restore_rrs_spring:`, `dump_keychain`, `get_apps`, `set_apps:`, `respring`, `exec:`) và điều phối thực thi.
  - `main(...)` (`L1463`): xử lý các chế độ CLI nội bộ (`exec_root_cmd`, `clean_keychain_mobile`, ...) hoặc khởi chạy UIKit + `ipc_worker` + `tcp_server_worker` (port `21115`).

#### C. `core_save_rrs.h` (Nén/Giải nén RRS, `SytemFile`, `keychain.plist`, `lsd`)
- **Nén ZIP mã hoá (`SytemFile`, mật khẩu `2347612`):**
  - `init_rrs_zlib` (`L38`), `rrs_init_crc_tab` (`L70`), `rrs_zc_update` (`L99`), `rrs_zc_init` (`L110`), `rrs_raw_deflate` (`L122`), `rrs_raw_inflate` (`L156`), `rrs_put_u16` (`L211`), `rrs_put_u32` (`L215`), `rrs_write_encrypted_sytemfile` (`L226`), `rrs_read_zip_member` (`L348`): tự cài đặt ZipCrypto + zlib để tạo và đọc file `SytemFile` (chứa các entry `0`, `1`, `2` [binary `profile.plist`], `list`, `keychain.plist`) chuẩn format XoaInfo.
- **Đóng gói / Bung `.tar.gz` Data Container:**
  - `rrs_write_octal` (`L435`), `rrs_emit_tar_header` (`L447`), `rrs_pack_single_file` (`L510`), `rrs_pack_dir_recursive` (`L537`), `pack_container_tar_gzip_native` (`L566`): đóng gói dữ liệu container app thành `<bundle_id>.tar.gz`.
  - `extract_container_tar_gzip_native` (`L636`): giải nén `<bundle_id>.tar.gz` về đúng Data Container hiện tại của app trên máy và khôi phục quyền sở hữu `mobile:mobile` (`501:501`).
- **Keychain & Matching:**
  - `rrs_build_keychain_where` (`L800`), `dump_keychain_to_json` (`L840`), `rrs_dict_set_safe_str` (`L951`), `rrs_agrp_matches_apps` (`L957`), `restore_keychain_plist_to_db` (`L1254`): các hàm xử lý dump/restore keychain trước đây và gọi sang `DelInfoKC` trong luồng Save RRS / Restore RRS.
- **Xoay vòng `lsd` & Tạo Note/RRS:**
  - `rrs_find_lsd_plist_path` (`L1530`), `rrs_get_lsd_advertiser_hex32` (`L1548`), `rrs_rotate_lsd_identifiers` (`L1574`): xoay vòng mã định danh quảng cáo/LaunchServices (`lsd`).
  - `rrs_format_ghichu_app_label` (`L1617`): format nhãn app ghi vào file `GhiChu`.
  - `rrs_build_dynamic_sytemfile` (`L1636`): dựng `SytemFile` động từ `profile.plist` + `keychain.plist`.
  - `execute_save_rrs_reset` (`L1788`): thực hiện **Lưu RRS + Reset Data** (dump keychain bằng `DelInfoKC dump`, đóng gói `.tar.gz` từng app, tạo `SytemFile` + `CreatedAt` + `GhiChu`, cập nhật `Notes.plist`, rồi chạy Reset Data sinh thông số máy mới + clean keychain).
  - `execute_restore_rrs` (`L1970`): thực hiện **Restore RRS (+ Respring)** (đọc `SytemFile`, khôi phục `profile.plist`, giải nén `.tar.gz` app, nạp `keychain.plist` qua `DelInfoKC restore`, cập nhật `LastRestoreRRS`, và kill `SpringBoard`/`backboardd` nếu là `restore_rrs_spring:`).

#### D. Các module trên Tool PC (`e:\ToolPC_XoaInfo\`)
- `delinfo_injector.py` (`DelInfoInjector`: `is_system_app`, `inject_app`, `eject_app`): tự động đánh thức `DelInfo` (`wake_up_delinfo()`) rồi gửi lệnh `inject:<bundle_id>` / `eject:<bundle_id>` qua TCP `21115`.
- `delinfo_reset_data.py` (`DelInfoResetData.reset_data`): gọi `DelInfo` thực hiện Reset Data.
- `delinfo_save_rrs.py` (`DelInfoSaveRRS`: `dump_keychain_for_apps`, `build_sytem_file`, `_normalize_saved_profile_like_xoainfo`, `_extract_cfg_from_sytemfile`, `save_rrs`, `backup_profile`): hỗ trợ thao tác Save RRS / chuẩn hoá `SytemFile` phía PC.
- `delinfo_managed_apps.py` (`load_managed_apps`, `save_managed_apps`): đọc/ghi danh sách app quản lý.

---

## PHẦN 2: KIẾN TRÚC & CÁC HÀM ĐÃ KIỂM TRA ĐƯỢC TRONG `XoaInfo.app`

### 2.1. Thành phần bên trong gói `XoaInfo.app` (`E:\XoaInfo\xoainfo_original_bundle\Payload\XoaInfo.app\`)
1. **`XoaInfo`** (`9,508,370` bytes): Ứng dụng giao diện chính (UIKit).
2. **`daemon/XoaInfoD`** (`2,882,426` bytes) và `XoaInfoD` (`2,866,9xx` bytes): Tiến trình daemon nền hỗ trợ quyền cao, container, keychain.
3. **`bins/bin/XoaInfocmd`** (`6,777,910` bytes): Công cụ dòng lệnh Swift (tích hợp `trollfoolscli` / `InjectorV3`) chuyên inject/eject `XoaInfo.dylib`.
4. **`XoaInfo.dylib`** (`3,139,226` bytes): Thư viện hook được inject trực tiếp vào `TikTok.app/Frameworks/`, `SpeedTest.app/Frameworks/`, v.v. để giả mạo thông số thiết bị/mạng/GPS/màn hình khi app mục tiêu chạy.
5. **`libdylib1.dylib` .. `libdylib4.dylib`**:
   - `libdylib1.dylib`: `libMobileGestalt` (Apple MobileGestalt cache/helper).
   - `libdylib2.dylib`: wrapper hệ thống (`Foundation`/`libSystem`) có chứa chuỗi `com.ienthach.XoaInfo`.
   - `libdylib3.dylib`: `libplatform` (`libplatform_init`).
   - `libdylib4.dylib`: `Libsyscall` / `libkern`.
6. **File dữ liệu đi kèm**: `CarrierList`, `MACVendor.txt`, `Model-*.plist`, `Agent-*.plist`, các file `.nib` giao diện, và bộ tool UNIX trong `bins/bin/` (`ldid`, `optool`, `insert_dylib`, `install_name_tool`, `tar`, `gzip`, `zip`, `unzip`...).

---

### 2.2. Giải thích từng binary & các hàm check được trong `XoaInfo.app`

#### A. Binary `XoaInfo` (App giao diện chính)
- **Trạng thái symbol:** Đã bị **strip** (`LC_SYMTAB` chỉ còn 1 symbol `__mh_execute_header`) và **obfuscated** tên phần lớn class/hàm nội bộ (ví dụ: `g4Yc1YTn`, `r55yKYiP`, `h2avOfbS`, `s5IP7Alc`, `m1GiAcWM`, `q1YV3lH3`, `w4Du9FzV`...).
- **Những gì kiểm tra chắc chắn từ Import Table (`LC_LOAD_DYLIB` & `N_UNDF`):**
  - Link tới `Security`, `libsqlite3.dylib`, `libMobileGestalt.dylib`, `CoreTelephony`, `IOKit`, `NetworkExtension`, `CoreLocation`, `AppTrackingTransparency`, `AdSupport`, `libz.1.dylib`.
  - Gọi trực tiếp `_SecItemCopyMatching`, `_SecItemDelete`, `_SecItemAdd` (thao tác Keychain qua `securityd`).
  - Gọi `_sqlite3_open`, `_sqlite3_prepare_v2`, `_sqlite3_exec` (thao tác SQLite DB).
  - Gọi `_MGCopyAnswer`, `_sysctl`, `_sysctlbyname` (đọc thông số phần cứng/hệ thống).
  - Gọi `_posix_spawn` kèm `_posix_spawnattr_set_persona_np` / `_uid_np` / `_gid_np` (chạy tiến trình con dưới Persona root/mobile).
- **Các Class & Selector chưa bị obfuscated (chủ yếu là UIViewController & IBOutlet/IBAction):**
  - `AppDelegate`: vòng đời app (`applicationWillEnterForeground:`, ...).
  - `MainViewController` (và các nút/biến liên quan):
    - `btnFake`, `btnNoFake`: bật/tắt chế độ fake.
    - `btnXoaHeThong`: kích hoạt xoá file/dấu vết hệ thống (khớp log `"Xoa file he thong"`, `"DONE xoá hệ thống"`).
    - `btnXoaDataApp`: xoá dữ liệu Data Container của các app đã chọn (khớp log `"Xoa du lieu App"`).
    - `btnXoaCache`, `btnKillAllApp`, `btnTatAppLanDau`, `btnDeleteAppReceipt`: dọn cache, kill app, xoá receipt.
    - `btnRespring`, `IPVNRespring`: respring máy (khớp thao tác check IP/VPN rồi respring).
    - `btnSelectRRS`, `btAutoSaveRRS`: chọn/lưu RRS.
    - `btnFakeModel`, `btnFakeVersion`, `btnFakeName`, `btnFakeCarrier`, `btnRandomCarrier`, `btnFakeTimeZone`, `btFakeLocation`, `btnOptionLatLong`, `btnOptionRandomGPS`, `btnFakeSerialSystem`, `btnSerialNgauNhien`, `btnSerialTuChon`, `btnFakeScreen`, `btnFakeFullScreen`, `btnFakeShake`, `btBlockWebGL`, `btChangeLocale`, `btnChangeLanguage`, `btOldIDFA`, `SetProxy:`, `OffProxy:`, `TrollStoreFakePressed:`, `btnOnOffAirplane`, `btCheckIP`: các tuỳ chọn fake từng nhóm thông số, proxy, chế độ TrollStore và kiểm tra mạng.
  - `ChonAppsViewController`, `CellAppListTableViewCell`: màn hình chọn danh sách app quản lý.
  - `FakeVersionViewController`: màn hình cấu hình giả lập phiên bản iOS / máy.
  - `FilterRRSController`, `RestoreRetentionViewControllerCell`, `PopupRetentionCell`: màn hình lọc, hiển thị và restore các bản RRS đã lưu.
  - `ThongBaoViewController`, `BrowserViewController`, `SettingViewController`, `OptionVC`, `Contact`: thông báo, trình duyệt nội bộ, cài đặt, tuỳ chọn, liên hệ.
  - `CreateZipFile2:append:`, `CreateZipFile2:Password:append:`, `UnzipOpenFile:Password:`, `UnzipFileTo:overWrite:`: đóng gói/giải nén file ZIP có mật khẩu (dùng cho `SytemFile`).
  - `_LSPrivateRebuildApplicationDatabasesForSystemApps:internal:user:`: gọi `LaunchServices` rebuild database ứng dụng.
- **Hành vi thực tế đã xác minh qua `xoainfo_full_syslog.log` (95,429 dòng):**
  - Khi chạy `Reset Data` -> `Lưu RRS + Reset` -> `Restore Spring`:
    - `XoaInfo` + `XoaInfoD` tạo `496` lần `SecItemCopyMatching`, `238` lần `SecItemDelete`, `22` lần `SecItemAdd` trên `securityd`.
    - Vẫn có các log đặc trưng: `"Xoa file keychain"`, `"Database returned error 1: no such table: idnt"`, `"Xoa file he thong"`, `"INSERT UNIQUE constraint failed: access.service..."`, `"DONE xoá hệ thống"`, `"Xoa du lieu App"`, `"10 entries in the zip file"`, `"unzipSystemFile UnzipOpenFile 1"`, `"DONE restore system"`, `"DONE restore apps"`.
- **Các class/hàm bị obfuscated trong `XoaInfo`** (`g4Yc1YTn`, `r55yKYiP`, `m1GiAcWM`...):
  - **Không biết / Chưa dịch ngược được** chi tiết logic bên trong từng hàm.

#### B. Binary `daemon/XoaInfoD`
- **Trạng thái symbol:** Đã bị **strip** (`LC_SYMTAB` chỉ còn `__mh_execute_header`).
- **15 ObjC Class tìm thấy:**
  - `RNCryptorEngine`, `RNCryptor_ConstantCompare`: thư viện mã hoá/giải mã AES (RNCryptor).
  - 8 class bị obfuscated: `q4zfgA4k`, `k7xWU9mO`, `u4IFn9S6`, `c2WyTsgj`, `r9O8mSXC`, `h1ZnYrLl`, `b2OM9j71`, `k7DprV2B`.
- **Imports đã xác minh:** `Security` (`_SecItemAdd`, `_SecItemCopyMatching`, `_SecItemDelete`), `libsqlite3.dylib` (`_sqlite3_open`, `_sqlite3_exec`, `_sqlite3_prepare_v2`, ...), `MobileContainerManager`, `SpringBoardServices`, `MobileCoreServices`, `libMobileGestalt.dylib`, `_posix_spawn`.
- **Hành vi thực tế thấy trong `syslog`:** In ra `credentialsDict {` và `Database returned error 1: no such table: idnt`.
- **Chức năng chi tiết của từng class/hàm obfuscated trong `XoaInfoD`:** **Không biết / Chưa dịch ngược được.**

#### C. Binary `bins/bin/XoaInfocmd`
- **Trạng thái symbol:** **Không strip** (`29,871` symbols), viết bằng **Swift** (`trollfoolscli`, `ArgumentParser`, `SWCompression`, `CocoaLumberjack`).
- **Các hàm/symbol chính đã check được:**
  - `AuxiliaryExecute.spawn(...)` với `PersonaOptions` (`_posix_spawnattr_set_persona_np`): chạy các tool con dưới persona root/installd.
  - `_TFUtilKillAll`: kill tiến trình theo tên/app.
  - `_TFGetDisplayVersion`: lấy phiên bản hiển thị của app.
- **Chức năng đã xác minh trực tiếp trong `xoainfo_full_syslog.log` (13,900 dòng):**
  - Chạy quy trình TrollFools `InjectorV3` gồm 4 bước để chèn/cập nhật `XoaInfo.dylib` vào `<App>.app/Frameworks/XoaInfo.dylib`:
    1. `Step 1: Standardizing load commands for Substrate`
    2. `Step 2: Applying CoreTrust bypass` (`CoreTrust bypass eta s0n!!`)
    3. `Step 3: Overwriting existing dylib at .../Frameworks/XoaInfo.dylib`
    4. `Step 4: Setting ownership to installd`

#### D. Thư viện `XoaInfo.dylib` (Dylib hook chạy bên trong app như TikTok, SpeedTest)
- **Trạng thái symbol:** **Không strip** (`1,483` defined symbols), link `CydiaSubstrate` (`_MSHookFunction`, `_MSHookMessageEx`), `Security`, `CoreTelephony`, `CoreLocation`, `IOKit`, `Network`, `CoreMotion`, `AppSupport`.
- **Các hàm đọc rõ tên & chức năng đã biết từ symbol/import:**
  - `PSHookFunction`, `PSHookFunction1`..`PSHookFunction4`, `_substitute_hook_functions`: các wrapper cài hook C/ObjC.
  - `hook_isOSVersionAtLeast`, `hook_isPlatformVersionAtLeast` (cùng `orig_isPlatformVersionAtLeast`): hook kiểm tra phiên bản iOS để giả mạo iOS version cho app.
  - `_logos_orig$FakeIPAdd$ioctl`: hook `ioctl` liên quan tới fake IP/interface mạng.
  - Nhóm hook WebRTC chống lộ IP thật (`_orig_AllocationSequence_CreateGturnPort`, `_orig_AllocationSequence_CreateRelayPorts`, `_orig_AllocationSequence_CreateStunPorts`, `_orig_AllocationSequence_CreateTurnPort`, `_orig_AllocationSequence_CreateUDPPorts`, `_orig_BasicPortAllocatorSession_AddAllocatedPort`, `_orig_NetworkRTCProvider_createUDPSocket`, `_orig_UDPPort_Init`, `_orig_cricket_StunPort_Create`): chặn/hook WebRTC STUN/TURN/UDP socket.
  - `_fakeWidth`, `_fakeHeigh`, `_fakeScale`: biến/hàm giả lập kích thước & tỷ lệ màn hình.
  - `UnloadView`, `viewForAppearance`, `p7SehQXO` (`_RN_CCKeyDerivationPBKDF`, `_PRF`): giải mã dữ liệu/cấu hình mã hoá kiểu RNCryptor.
  - `b6AzLsq1` (`createConnectionToHost:port:requiredInterface:`, `nwSendHTTPRequest`, `nwReceiveHTTPResponse`, `isUseProxy`, `tlsServerName`): class xử lý kết nối HTTP/Network.framework/proxy nội bộ.
  - `h8p5Rns8` (`reachabilityChanged:`, `_TMReachabilityCallback`): theo dõi trạng thái mạng.
  - `showNoAuthen`, `showTemporaryIcon`: hiển thị cảnh báo/icon trạng thái (ví dụ khi chưa xác thực).
  - `getListOfAllInstalledApp`, `cheackapp:`, `notiOpenApp:`, `appdata:`: kiểm tra app cài đặt / dữ liệu app / thông báo mở app.
  - `processDownloadAppStore`, `sendOpenStore:store:` (trên class `ftHJCIFlYpRGCdgtslmxuIoLSSspsPPx`): xử lý/giả lập luồng App Store.
- **Các class/hàm bị obfuscated trong `XoaInfo.dylib`** (`n5NZmYGI`, `u3WAV50q` [có `getRoutes`/`getRoute:`/`getDestination`], `f512AKdT`, `f4zgAS3E`, `p2Ds3HvZ`, `_ALrusQhyi...`, `_XnlWZhfR...`, `_cCyJCFTa...`, `_oBymyWSZ...`, `_MGNSielk...`, `_IgsfBejT...`, `_nhelhkWx...`...):
  - **Không biết / Chưa dịch ngược được** logic chi tiết bên trong từng hàm này (nhiều khả năng chứa các hook `MGCopyAnswer`, `CTTelephonyNetworkInfo`, `CLLocationManager`, `SecItem*`, v.v. dựa trên `LC_LOAD_DYLIB`, nhưng chưa disassemble để khẳng định từng hàm làm gì).

---

## PHẦN 3: NHỮNG HÀM TRƯỚC ĐÂY NGHĨ LÀ XỬ LÝ KEYCHAIN NHƯNG KHÔNG ĐƯỢC — CHỨC NĂNG THỰC SỰ LÀ GÌ?

Trong quá trình phát triển và sửa lỗi, có một số hàm mang tên liên quan đến Keychain nhưng chạy không đạt (hoặc không thể dùng để backup/restore token thật). Dưới đây là chức năng thực sự của từng hàm dựa trên mã nguồn hiện tại:

### 3.1. `restore_tiktok_keychain` (`E:\XoaInfo\delinfo\loader_universal.c`, dòng `187-262`)
- **Trước đây nghĩ gì:** Dùng để khôi phục keychain TikTok khi Restore RRS.
- **Vì sao không được:** Hàm này mở trực tiếp `/private/var/Keychains/keychain-2.db` bằng `sqlite3_open`, chạy câu SQL từ file `restore.sql` (`sqlite3_exec`), checkpoint WAL rồi gọi `kill_process_by_name("securityd")`. Trên iOS, cột `data` trong `keychain-2.db` đã bị `securityd` mã hoá theo keybag; chọc thẳng SQLite + kill `securityd` dễ gây kẹt/hỏng DB hoặc item nạp vào không giải mã được.
- **Chức năng thực sự hiện tại:** Là hàm legacy chạy file `restore.sql` trực tiếp vào `keychain-2.db` rồi kill `securityd`. Luồng chuẩn `execute_restore_rrs` không dùng hàm này mà dùng `restore_keychain_plist_to_db` -> `DelInfoKC restore`.

### 3.2. `dump_keychain_to_json` và `rrs_build_keychain_where` (`E:\XoaInfo\delinfo\core_save_rrs.h`, dòng `800-931`)
- **Trước đây nghĩ gì:** Dùng để trích xuất keychain của app ra file để backup RRS.
- **Vì sao không được:** Hàm mở trực tiếp `keychain-2.db` bằng `sqlite3_open` và query `SELECT cdat, mdat, agrp, pdmn, sync, tomb, hex(sha1), hex(acct), hex(svce), hex(gena), hex(data) FROM genp WHERE ...`. Do đọc thẳng từ SQLite nên trường `v_Data` chỉ là dữ liệu **đã mã hoá** (`hex(data)`), không phải dữ liệu giải mã từ `securityd`.
- **Chức năng thực sự hiện tại:** Chỉ là hàm đọc thô bảng `genp` trong `keychain-2.db` xuất ra JSON (`/private/var/mobile/Media/dump_keychain.json`) phục vụ lệnh `dump_keychain` để soi/debug; việc dump keychain thật để Save RRS hiện do `DelInfoKC dump` (`SecItemCopyMatching`) đảm nhiệm.

### 3.3. `repair_keychain_diag` (`E:\XoaInfo\delinfo\loader_universal.c`, dòng `112-181`)
- **Trước đây nghĩ gì:** Tên là `repair_keychain_diag` nên dễ hiểu nhầm là hàm tự sửa lỗi keychain ở tầng SQLite.
- **Chức năng thực sự hiện tại:**
  1. Gọi `clean_apps_keychain("com.zhiliaoapp.musically,com.ss.iphone.ugc.Ame", ...)` (tức uỷ quyền cho `DelInfoKC clean`).
  2. Kiểm tra permission 3 file `keychain-2.db`, `keychain-2.db-wal`, `keychain-2.db-shm`; nếu khác `64:64` (`_securityd:_securityd`) thì `chown` về `64:64`.
  3. Mở `keychain-2.db` ở chế độ **`SQLITE_OPEN_READONLY`** chỉ để chạy `PRAGMA integrity_check;` và đếm số dòng `TQ62GSZBBR`, `858FPG75R9`, `MJ797D8U6F` trả JSON chẩn đoán.

### 3.4. Nhánh fallback bên trong `restore_keychain_plist_to_db` (`E:\XoaInfo\delinfo\core_save_rrs.h`, dòng `1254-1360+`)
- **Trước đây nghĩ gì:** `DelInfo` tự gọi `SecItemAdd` / `SecItemDelete` trực tiếp từ trong binary `DelInfo` (hoặc fallback xuống `sqlite3_open` nếu fail).
- **Vì sao không được:** Binary `DelInfo` chính mang bộ entitlements cũ có wildcard `<string>*</string>` và `com.apple.keystore.*`, nên dưới TrollStore iOS 16 `App Store Fast Path` (`csflags = 0x22007305`) bị `securityd` từ chối XPC (`serverxpc: client is not a platform binary: 0x22007305`).
- **Chức năng thực sự hiện tại:** Bước 1 gọi `DelInfoKC clean`, Bước 2 gọi `DelInfoKC restore` (binary con ký explicit entitlements, không wildcard `*`). Nhánh tự `dlopen(Security.framework)` / `libsqlite3.dylib` phía dưới chỉ là code fallback dự phòng khi `DelInfoKC` không trả về `added > 0`.

### 3.5. `DelInfoSaveRRS.dump_keychain_for_apps` (`e:\ToolPC_XoaInfo\delinfo_save_rrs.py`, dòng `34-152`)
- **Trước đây nghĩ gì:** Tool PC tự kéo `keychain-2.db` qua WebDAV (hoặc đọc `live_kc.db` trên PC) bằng Python `sqlite3` để tạo `keychain.plist`.
- **Vì sao không được:** Cũng như `dump_keychain_to_json`, `sqlite3` đọc cột `data` từ file `keychain-2.db` chỉ lấy được ciphertext của `securityd`, không có `v_Data` đã giải mã và `accc` (`SecAccessControl`) chuẩn như `DelInfoKC dump` chạy trên iPhone.
- **Chức năng thực sự hiện tại:** Hàm phía PC tạo cấu trúc XML plist 4 key (`cert`, `genp`, `inet`, `keys`) từ `keychain-2.db` / `keychain.plist` / `live_kc.db` khi xử lý trên PC, còn luồng Save RRS chuẩn trên máy do `execute_save_rrs_reset` + `DelInfoKC dump` thực hiện.

---

## PHẦN 4: BẢN ĐỒ TÀI LIỆU ĐỂ TRA CỨU VỀ SAU

| Tài liệu | Nội dung chính |
| :--- | :--- |
| [HANDBOOK_XOAINFO_DELINFO.md](file:///e:/ToolPC_XoaInfo/HANDBOOK_XOAINFO_DELINFO.md) | Sổ tay tổng hợp lỗi gốc (`0x22007305`, `-50`, `wake_up_delinfo`), số liệu test A-Z, playbook xử lý sự cố tương lai. |
| [GIAI_THICH_DELINFO_VA_XOAINFO_APP.md](file:///e:/ToolPC_XoaInfo/GIAI_THICH_DELINFO_VA_XOAINFO_APP.md) | Giải thích chi tiết kiến trúc & từng hàm của `DelInfo` và `XoaInfo.app`, phần nào obfuscated chưa biết, và phân tích các hàm keychain cũ không dùng được. |
| [NOTES.md](file:///e:/ToolPC_XoaInfo/audit_backups/20261127_1315_XoaInfo_vs_DelInfo/NOTES.md) | Nhật ký backup & log đối chiếu chuẩn ngày `2026-11-27` giữa `XoaInfo.app` và `DelInfo`. |

