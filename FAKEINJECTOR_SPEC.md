# FakeInjector Technical Specification (Reverse-Engineered from `XoaInfocmd`)

> **Trạng thái xác minh:** Toàn bộ thông số, địa chỉ hàm, chuỗi lệnh, cờ (flag), và bố cục bundle trong tài liệu này được trích xuất trực tiếp từ binary `resources/bin/XoaInfocmd` (6,777,910 bytes, ARM64 Mach-O, unstripped Swift `trollfoolscli`), `resources/bin/ct`, `core_engine/loader_universal.c`, và 2 sample bundle thực tế trên iPhone SE 2 (`com.local.deviceprobe` và `com.zhiliaoapp.musically#001`).

---

## 0. Tổng quan Binary `XoaInfocmd` & Môi trường

- **Đường dẫn:** `resources/bin/XoaInfocmd` (chỉ có binary, không có source trong repo).
- **Kiến trúc & SDK:** `MH_MAGIC_64` (`0xfeedfacf`), `CPU_TYPE_ARM64` (`0x100000c`), `MH_EXECUTE`, `LC_BUILD_VERSION`: iOS `14.0.0`, SDK `26.2.0`.
- **Nguồn gốc biên dịch (debug symbols còn nguyên):** Swift CLI `trollfoolscli` (fork từ TrollFools v4.2, build 227), liên kết `ArgumentParser`, `MachOKit`, `CocoaLumberjack`, `OrderedCollections`, `SWCompression`, `ZIPFoundation`, `CoreServices` (private `LSApplicationProxy` / `LSApplicationWorkspace`).
- **Entitlements nhúng trong `XoaInfocmd`:** 69 keys (`5,545` bytes, `CSSLOT_ENTITLEMENTS` `0xfade7171`), quan trọng nhất:
  - `platform-application`, `com.apple.private.security.no-sandbox`, `run-unsigned-code`, `get-task-allow`
  - `com.apple.private.security.storage.AppBundles`, `com.apple.private.security.storage.AppDataContainers`, `com.apple.private.security.container-manager`
  - `com.apple.coreservices.lsd`, `com.apple.private.persona-mgmt`, `com.apple.private.MobileContainerManager.otherIdLookup`
- **Các helper binary đã có sẵn trong `resources/bin/`:**
  - Patch Mach-O: `insert_dylib`, `optool`, `install_name_tool`
  - Ký & CoreTrust bypass: `ldid`, `ct` (ChOma CoreTrust bypass kèm `libcrypto.3.dylib`)
  - Runtime phụ thuộc của `XoaInfo.dylib`: `CydiaSubstrate.framework.zip`, `unzip`
  - File utils: `cp`, `mv`, `rm`, `mkdir`, `rmdir`, `chown`, `chmod`, `find`, `ln`

---

## 1. CLI Surface (`ArgumentParser` — `trollfoolscli`)

### 1.1 Danh sách đầy đủ Subcommands (`Entry.configuration_WZ` @ `0x100028d6c`)

Root command: `trollfoolscli` — `"In-place tweak injection with insert_dylib and ChOma."`

| Subcommand | Struct Swift | Positional Arguments | Options / Flags | Ghi chú |
|---|---|---|---|---|
| `list` | `CmdList` (`0x100010590`) | *(không)* | `--user-only` (in user apps only) | Liệt kê app qua `LSApplicationWorkspace.defaultWorkspace.allApplications` |
| `view` | `CmdView` (`0x100036044`) | `<bundle-id>` (bắt buộc) | *(không)* | Xem chi tiết app & danh sách plugin đã tiêm |
| `inject` | `CmdInject` (`0x10000a79c`) | `<bundle-id>` (bắt buộc) | `--path <file>` (bắt buộc, hỗ trợ `.dylib`, `.framework`, `.deb`, `.bundle`), `--fast` (optional, dùng fast strategy), `--weak` (optional, dùng `LC_LOAD_WEAK_DYLIB`) | **Được `loader_universal.c` gọi** |
| `inject-binary` | `CmdInjectBinary` (`0x10001e9c0`) | `<binary-or-bundle-path>` (bắt buộc) | `--path <file>` (bắt buộc), `--app-id <id>` (optional), `--team-id <id>` (optional), `--fast`, `--weak` | Tiêm trực tiếp theo đường dẫn file/bundle thay vì Bundle ID |
| `update` | `CmdUpdate` (`0x100040360`) | `<bundle-id>` (bắt buộc) | `--path <new-dylib-or-framework>` (bắt buộc) | Cập nhật dylib/framework đã tiêm sẵn (tự fallback sang inject nếu chưa có) |
| `update-binary` | `CmdUpdateBinary` (`0x10001bb68`) | `<binary-or-bundle-path>` (bắt buộc) | `--path <file>`, `--app-id`, `--team-id` | Cập nhật theo đường dẫn trực tiếp |
| `eject` | `CmdEject` (`0x100015008`) | `<bundle-id>` (bắt buộc) | `--all` **XOR** `--path <plugin-path>` (bắt buộc chọn đúng 1 trong 2; kiểm tra tại `CmdEject.validate` @ `0x100015b08`) | **Được `loader_universal.c` gọi** |

### 1.2 Quy tắc Validate & Exit Codes

| Nhánh / Trạng thái | Exit Code | Output / Hành vi |
|---|---|---|
| Thành công (`inject` / `eject` / `list`...) | `0` | In stdout (ví dụ `✓ Successfully injected ...`) hoặc im lặng nếu không lỗi |
| Sai cú pháp CLI / thiếu arg / dùng đồng thời `--all` và `--path` | `64` (`EX_USAGE` của `ArgumentParser`) | In stderr thông báo `ValidationError` (ví dụ `"Either --all flag or --path option must be specified."` hoặc `"The --all flag and --path option cannot be used at the same time."`) |
| Không tìm thấy app / plugin không tồn tại / tất cả Mach-O bị mã hóa / lệnh con (`insert_dylib`, `ldid`, `ct`, `optool`, `cp`, `mv`, `chown`) trả mã lỗi khác 0 | `1` | Ném `InjectorV3.Error` / `ValidationError`, in mô tả lỗi ra stderr (ví dụ `"The specified application does not exist."`, `"No eligible Mach-O found."`, `"%@ exited with code %d"`) |
| `findExecutable` không tìm thấy helper binary (`ldid`, `ct`...) | `133` (`128 + SIGTRAP(5)`) | Swift `fatalError("Unable to locate executable <name>")` tại `InjectorV3+Command.swift` (`0x10002b180`) |

### 1.3 Logging
- Dùng `CocoaLumberjack` (`DDLog` + `DDTTYLogger` + `DDFileLogger` ghi vào `logsDirectoryURL`).
- Kết hợp `print()` ra stdout/stderr cho tiến độ và lỗi.

---

## 2. Resolve Bundle & Giới hạn 20 ký tự Bundle ID

### 2.1 Cách map `<bundle_id>` → `*.app`
- `CmdInject.run` (`0x10000a860`) và `CmdEject.run` (`0x1000150cc`) **không** tự quét `/var/containers/Bundle/Application/` mà gọi thẳng LaunchServices private API (ObjC selectors xác minh trong `__objc_methname`):
  1. `LSApplicationProxy.applicationProxyForIdentifier:(bundleIdentifier)`
  2. Lấy `proxy.bundleURL` → đường dẫn `/private/var/containers/Bundle/Application/<UUID>/<App>.app`
  3. Lấy `proxy.teamID` và `proxy.applicationIdentifier` (truyền vào `InjectorV3` để dùng cho `ct -t <teamID>`).
- **Đối với `FakeInjector` (viết bằng C):** có thể dùng `LSApplicationProxy` qua `objc_msgSend` **hoặc** dùng chính hàm `resolve_ios_app_paths()` đã có sẵn trong `loader_universal.c` (đọc `.com.apple.mobile_container_manager.metadata.plist` → `MCMMetadataIdentifier` kết hợp tìm `*.app` bên trong UUID container, đọc `Info.plist` và lấy `TeamID` từ Mach-O `CodeDirectory` / `embedded.mobileprovision`).

### 2.2 Xử lý suffix `#001` (TikTok TrollStore clones)
- **Không cắt bỏ `#001`.**
- Xác minh trực tiếp trên SE 2 (`com.zhiliaoapp.musically#001`):
  - `.com.apple.mobile_container_manager.metadata.plist`: `MCMMetadataIdentifier = "com.zhiliaoapp.musically#001"`
  - `TikTok.app/Info.plist`: `CFBundleIdentifier = "com.zhiliaoapp.musically#001"`, `CFBundleExecutable = "TikTok"`, `CFBundleVersion = "395014"`.
- `XoaInfocmd` so khớp nguyên chuỗi exact match `bundleIdentifier`.

### 2.3 Đọc `Info.plist` (`InjectorV3+Bundle.swift`)
- `identifierOfBundle(_:)` (`0x100033ab0`): đọc `Info.plist` → bắt buộc có `CFBundleIdentifier`, nếu thiếu báo `"Failed to find entry CFBundleIdentifier in: %@"`.
- `locateExecutableInBundle(_:)` (`0x10002ddd4`): đọc `Info.plist` → bắt buộc có `CFBundleExecutable`, ghép `<bundleURL>/<CFBundleExecutable>`, kiểm tra tồn tại, nếu thiếu báo `"Failed to find entry CFBundleExecutable in: %@" / "Failed to locate main executable: %@"`.

### 2.4 Bản chất thực sự của giới hạn 20 ký tự Bundle ID
- **Vị trí:** `InjectorV3.findExecutable(_:)` tại `0x10002ab58` (`trollfoolscli/InjectorV3+Command.swift`), tham chiếu chuỗi `__TEXT,__cstring` tại `0x100219230` (`"com.ienthach.XoaInfo"`).
- **Không phải lỗi `strncpy` hay buffer cố định:** Đây là **Swift static `String` literal** có độ dài cứng `20` được trình biên dịch Swift nhúng trực tiếp vào thanh ghi imm64 (count = 20, small/immortal string header) khi gọi `LSApplicationProxy.applicationProxyForIdentifier:("com.ienthach.XoaInfo")` để tìm thư mục `bin/` (và `bins/bin/`) chứa `ldid`, `ct`, `insert_dylib`, `optool`, `install_name_tool`.
- **Hậu quả khi binary-patch sai độ dài:** Nếu ghi chuỗi ngắn hơn 20 byte (ví dụ `com.fakeinfo.pro` 16 byte) vào `0x100219230`, Swift vẫn đọc đủ 20 byte (kèm byte `\0` + rác), `LSApplicationProxy` trả `nil` → `tfBundleURL` rỗng → `fatalError("Unable to locate executable ldid")` (`exit_code = 133`).
- **Trong `FakeInjector`:** Loại bỏ hoàn toàn cơ chế lookup theo Bundle ID; tự xác định thư mục chứa helper binaries từ `_NSGetExecutablePath()` (cùng thư mục `bin/` chứa chính `FakeInjector`).

---

## 3. Inject Path (`InjectorV3+Inject.swift` & `InjectorV3+Command.swift`)

### 3.1 Cơ chế gọi External Tool
- Gọi qua `Execute.rootSpawn` (`0x100005208`) và `Execute.rootSpawnWithOutputs` (`0x100006878`) → bọc `AuxiliaryExecute.spawn(...)` (`0x10002460c`).
- Bên dưới dùng **`posix_spawn`** với `PersonaOptions` (chạy dưới quyền root `uid=0, gid=0`), bắt `stdout`/`stderr` qua pipe, hỗ trợ timeout.

### 3.2 Chuỗi lệnh chính xác của từng External Tool (xác minh từ ARM64 disassembly)

| Tool | Hàm trong `XoaInfocmd` | Argv chính xác | Mục đích |
|---|---|---|---|
| `cp` | `makeAlternate` (`0x100029574`) | `cp -rfp <target_macho> <target_macho>.troll-fools.bak` | Tạo bản backup giữ nguyên quyền/timestamp trước khi sửa |
| `install_name_tool` | `cmdChangeLoadCommandDylib` (`0x10002a300`) | `install_name_tool -change <old_path> @executable_path/Frameworks/CydiaSubstrate.framework/CydiaSubstrate <dylib>` | Chuẩn hóa đường dẫn link tới Substrate/Substitute/ElleKit trong dylib đầu vào |
| `install_name_tool` | `cmdInsertLoadCommandRuntimePath` (`0x10002a4fc`) | `install_name_tool -add_rpath @executable_path/Frameworks <target_macho>` | Đảm bảo target Mach-O có `@rpath` trỏ vào `Frameworks/` (bỏ qua nếu đã có) |
| `insert_dylib` | `cmdInsertLoadCommandDylib` (`0x10002a7e0`) | `insert_dylib <load_name> <target_macho> --inplace --overwrite --no-strip-codesig --all-yes [--weak]` | Chèn `LC_LOAD_DYLIB` (hoặc `LC_LOAD_WEAK_DYLIB` nếu `--weak`); `<load_name>` là `@rpath/<name>.dylib` hoặc `@rpath/<name>.framework/<name>` (`loadCommandNameOfAsset` @ `0x100016e0c`) |
| `ldid` (bước 1) | `cmdPseudoSign` (`0x10002b1dc`) | `ldid -e <target>` | Trích xuất entitlements XML hiện có ra stdout |
| `ldid` (bước 2a) | `cmdPseudoSign` (`0x10002b860`) | `ldid -S<tmp_dir>/<uuid>_<filename>.xml <target>` | Ký giả lại với entitlements gốc (nếu bước 1 có XML) |
| `ldid` (bước 2b) | `cmdPseudoSign` (`0x10002bad0`) | `ldid -S <target>` | Ký ad-hoc không entitlements (nếu bước 1 rỗng) |
| `ct` | `cmdCoreTrustBypass` (`0x100029dec`) | `ct -r -i <target> -t <teamID>` | Áp dụng ChOma CoreTrust bypass (ghi đè in-place `-r`, gán TeamID của app `-t`) |
| `chown` | `cmdChangeOwnerToInstalld` (`0x100029fd8`) | `chown [-R] 33:33 <target>` | Đổi chủ sở hữu sang `_installd` (`33:33`); nếu đang chạy privileged có nhánh `rootChangeOwner` trực tiếp |
| `mv` | `cmdMove` (`0x1000299a0`) / `restoreAlternate` (`0x1000293d0`) | `mv -f <src> <dst>` | Khôi phục `.troll-fools.bak` về file gốc hoặc di chuyển file |
| `rm` | `cmdRemove` (`0x100029c04`) | `rm [-rf] <target>` | Xóa plugin / file tạm |
| `optool` | `ejectDylibsAndFrameworks` (`0x100013a00`) | `optool uninstall -p <load_name> -t <target_macho>` | **Chỉ dùng trong `eject`** để gỡ load command dylib khỏi Mach-O |

### 3.3 Thứ tự thực thi & Rollback (`injectDylibsAndFrameworks` @ `0x100017b28`)
1. **Tiền xử lý (`preprocessAssets` @ `0x100037190`):** Nếu input là `.deb` thì giải nén qua `SWCompression`; copy payload vào thư mục tạm `temporaryDirectoryURL`.
2. **Chuẩn bị từng plugin:**
   - Gọi `standardizeLoadCommandDylibToSubstrate` (`0x100018dd8`): đọc load commands của plugin; nếu link tới `libsubstrate.dylib`, `libsubstitute.dylib`, `libellekit.dylib`, `ellekit.framework`, hoặc đường dẫn `CydiaSubstrate.framework` khác → gọi `cmdPseudoSign` + `install_name_tool -change <old> @executable_path/Frameworks/CydiaSubstrate.framework/CydiaSubstrate <plugin>`.
   - Gọi `cmdCoreTrustBypass(plugin, teamID)` (`ldid` + `ct -r -i <plugin> -t <teamID>`).
   - Gọi `cmdChangeOwnerToInstalld(plugin, recursively)`.
3. **Chuẩn bị `CydiaSubstrate.framework` (`prepareSubstrate` @ `0x10001920c`):**
   - Tìm `CydiaSubstrate.framework.zip` trong bundle/resources, giải nén vào `temporaryDirectoryURL/CydiaSubstrate.framework`, chạy `applyCoreTrustBypass` cho binary `CydiaSubstrate` bên trong.
   - *(Lưu ý cải tiến cho `FakeInjector`: chỉ copy `CydiaSubstrate.framework` khi plugin thực sự có load command phụ thuộc Substrate — tránh kéo `CydiaSubstrate` thừa vào RAM đối với dylib thuần như `WebKitUAHook.dylib`!)*
4. **Chọn Mach-O mục tiêu (`locateAvailableMachO` @ `0x100019568`):** xem Mục 4.
5. **Backup Mach-O mục tiêu (`makeAlternate` @ `0x100029574`):** tạo `<target>.troll-fools.bak` (nếu chưa có).
6. **Copy plugin + `CydiaSubstrate.framework` vào `<App>.app/Frameworks/` (`copyfiles` @ `0x100019810`):** tạo thư mục `Frameworks/` nếu chưa có, copy file, đổi owner `33:33`.
7. **Patch Mach-O mục tiêu:**
   - `cmdInsertLoadCommandRuntimePath(target, "@executable_path/Frameworks")` (`install_name_tool -add_rpath`).
   - `cmdInsertLoadCommandDylib(target, "@rpath/<plugin>", weak: useWeakReference)` (`insert_dylib`).
   - `standardizeLoadCommandDylib` nếu cần.
8. **Ký lại Mach-O mục tiêu:** `applyCoreTrustBypass(target)` → `cmdPseudoSign` (`ldid -e` + `ldid -S[xml]`) → `ct -r -i <target> -t <teamID>` → `chown 33:33`.
9. **Rollback khi có lỗi (nhánh `catch` @ `0x100018d18`):**
   - Gọi `restoreAlternate(target)` (`mv -f <target>.troll-fools.bak <target>`).
   - Gọi `batchRemove(copiedFiles)` xóa các dylib/framework vừa copy vào `Frameworks/`.

---

## 4. Xử lý Executable bị FairPlay (`cryptid == 1`)

- **Hàm kiểm tra mã hóa:** `InjectorV3.isProtectedMachO(_:)` (`0x100008ebc`) dùng `MachOKit` đọc cả 2 load command:
  - `LC_ENCRYPTION_INFO` (`EncryptionInfoCommand`, 32-bit)
  - `LC_ENCRYPTION_INFO_64` (`EncryptionInfoCommand64`, 64-bit)
  - Nếu `cryptid != 0` → trả `true` (đang bị FairPlay mã hóa, **không được phép patch**).
- **Thuật toán chọn Mach-O mục tiêu (`locateAvailableMachO` @ `0x100019568` + `frameworkMachOsInBundle` @ `0x10002cfcc`):**
  1. Kiểm tra main executable (`<App>.app/<CFBundleExecutable>`): nếu `preferMainExecutable == true` và `isProtectedMachO == false` (`cryptid == 0`, ví dụ `DeviceProbe`, `TikTok1` TrollStore) → **chọn ngay main executable**.
  2. Nếu main executable bị FairPlay (`cryptid == 1`, ví dụ `TikTok v48.2.0` App Store):
     - Quét `<App>.app/Frameworks/` tìm tất cả các Mach-O trong `*.framework/*` và `*.dylib`.
     - Loại bỏ các tên trong `ignoredDylibAndFrameworkNames`: `cydiasubstrate.framework`, `ellekit.framework`, `libsubstrate.dylib`, `libsubstitute.dylib`, `libellekit.dylib`.
     - Sắp xếp danh sách ứng viên theo `InjectorV3.Strategy` (`lexicographic`, `fast`, `preorder`, `postorder`).
     - Chọn Mach-O đầu tiên thỏa mãn `isProtectedMachO == false` (`cryptid == 0`) và được liên kết trong cây load của app.
  3. **Fallback khi tất cả đều bị mã hóa:** dừng và ném lỗi `"No eligible Mach-O found.\n\nAll executables in the app are protected and cannot be injected."` (`exit_code = 1`).
- **Kiểm tra sau khi patch:**
  - `XoaInfocmd` **không** đọc lại `cryptid` sau khi patch.
  - Xác minh ký bằng cách kiểm tra `TerminationReason == .exit(0)` của cả `ldid` và `ct`; nếu khác `0` hoặc chết vì signal → `throwCommandFailure` → kích hoạt rollback.

---

## 5. Backup / Restore & Eject (`InjectorV3+Eject.swift`)

- **Vị trí & Naming convention của backup:**
  - Đặt ngay cạnh file Mach-O bị sửa với hậu tố cố định **`.troll-fools.bak`**.
  - Ví dụ xác minh trực tiếp trên SE 2 (`DeviceProbe.app`):
    - File đã patch: `DeviceProbe.app/DeviceProbe` (`157,187` bytes)
    - File backup gốc: `DeviceProbe.app/DeviceProbe.troll-fools.bak` (`157,203` bytes)
- **Khi tiêm nhiều lần (inject lần 2 trở đi):**
  - `makeAlternate` (`0x100029574`) kiểm tra `fileExists` của `<target>.troll-fools.bak` trước khi copy.
  - Nếu đã tồn tại → **giữ nguyên bản backup đầu tiên**, không ghi đè!
- **Restore (`restoreAlternate` @ `0x1000293d0`):**
  - Dùng `cmdMove` → `mv -f <target>.troll-fools.bak <target>` (di chuyển ghi đè trực tiếp, không chạy `shasum -a 256`).
- **Luồng `eject` (`ejectDylibsAndFrameworks` @ `0x100012f54`):**
  1. Tìm các Mach-O trong bundle đang có load command trỏ tới plugin cần gỡ (`loadedDylibsOfMachO`).
  2. Với mỗi plugin cần gỡ trên mỗi Mach-O bị sửa:
     - Chạy `optool uninstall -p <load_name> -t <target_macho>`.
     - Xóa file/thư mục plugin khỏi `<App>.app/Frameworks/` bằng `cmdRemove` (`rm -rf`).
  3. Ký lại `<target_macho>`: `cmdPseudoSign` (`ldid`) + `ct -r -i <target_macho> -t <teamID>` + `chown 33:33`.
  4. Kiểm tra số plugin còn lại trong bundle (`injectedAssetURLsInBundle`):
     - Nếu **còn 0 plugin** (hoặc chạy `--all`):
       - Xóa `Frameworks/CydiaSubstrate.framework`.
       - Gọi `restoreAlternate` (`mv -f <target_macho>.troll-fools.bak <target_macho>`) để trả file Mach-O về **nguyên bản 100% có chữ ký Apple gốc** (đã xác minh thực tế trên SE 2: sau khi eject `TikTok v48.2.0`, file backup biến mất, `Frameworks/` sạch 0 file thừa, app vượt qua check chữ ký và hiện OTP khi đăng ký).

---

## 6. Entitlements & CoreTrust Signing (`ldid` + `ct`)

- **Nguồn Entitlements của target app:**
  - Trích xuất động từ chính binary gốc bằng `ldid -e <target>` (`0x10002b608`).
  - **Không** dùng plist cố định trong repo, **không** gộp (merge) entitlements của dylib vào app.
- **Cách gọi `ldid`:**
  - Có entitlements XML → ghi ra `<tmp>/<uuid>_<name>.xml` → chạy `ldid -S<xml_path> <target>` → xóa file XML tạm.
  - Không có entitlements (ví dụ `.dylib` thông thường) → chạy `ldid -S <target>` (ad-hoc).
- **Certificate của `ct` (`resources/bin/ct`):**
  - `ct` (ChOma) **nhúng sẵn chuỗi chứng chỉ CoreTrust Bypass của TrollStore 2** ngay trong binary (`_CACert`, `TrollStore 2 iPhone Certification Authority`, `Apple iPhone OS Application Signing`, identifier mẫu `com.icraze.gtatracker`).
  - Không cần truyền `--cert` ngoài; chỉ cần truyền `-r -i <target> -t <teamID>` (trong đó `<target>` **bắt buộc phải đã được fake-sign bằng `ldid -S` trước**, nếu không `ct` sẽ báo `"Error: no code signature found, please fake-sign the binary at minimum before running the bypass."`).

---

## 7. Điểm gọi từ `core_engine/loader_universal.c`

### 7.1 Hàm spawn chung (`run_tool_spawn` @ dòng 1264–1337)
- Khai báo:
  ```c
  static int run_tool_spawn(const char *tool_name, char *const argv[], char *out_buf, size_t out_max);
  ```
- Cơ chế: `posix_spawn` với `posix_spawnattr_set_persona_np(&attr, 99, 1)`, `uid=0`, `gid=0`; thiết lập `PATH` (`<g_app_dir>/bin:...`) và `DYLD_LIBRARY_PATH=<g_app_dir>/bin:<g_app_dir>`; gộp `stdout` + `stderr` qua pipe; `waitpid` trả về exit code (`WEXITSTATUS` hoặc `128 + WTERMSIG`); bọc output thành JSON `{"status":"...","exit_code":...,"output":"..."}` vào `out_buf`.

### 7.2 Các điểm gọi `XoaInfocmd` trong `handle_cmd`

| Vị trí (`loader_universal.c`) | Nhánh lệnh | Argv truyền vào | Cách kiểm tra kết quả |
|---|---|---|---|
| Dòng 1479–1481 | `inject:<bundle>` | `{tool_path, "inject", target_bundle, "--path", dylib_path, NULL}` | Kiểm tra file vật lý `<bundle_p>/Frameworks/XoaInfo.dylib` (hoặc `FakeInfo.dylib`) tồn tại (`access == 0`), fallback kiểm tra `rc == 0` |
| Dòng 1503–1504 | `inject:<bundle>` | `{tool_path, "inject", target_bundle, "--path", wk_src, NULL}` | Kiểm tra `<bundle_p>/Frameworks/WebKitUAHook.dylib` tồn tại; nếu chưa thì fallback tự copy + `ldid -S` + `ct -i <wk_dst> -r` |
| Dòng 1554–1556 | `eject:<bundle>` | `{tool_path, "eject", target_bundle, "--all", NULL}` | Kiểm tra `access(d1, F_OK) == 0`; nếu vẫn còn thì gọi dòng 1558 |
| Dòng 1558–1560 | `eject:<bundle>` | `{tool_path, "eject", target_bundle, "--path", d1, NULL}` | Nếu vẫn còn thì fallback `unlink()` trực tiếp |

### 7.3 Giao diện cần giữ nguyên để swap 1 dòng sang `FakeInjector`
- Chỉ cần đổi tên binary trong `snprintf(tool_path, sizeof(tool_path), "%s/bin/FakeInjector", g_app_dir)` và `run_tool_spawn("FakeInjector", ...)`.
- `FakeInjector` **không cần** implement 5 subcommand phụ (`list`, `view`, `update`, `inject-binary`, `update-binary`); chỉ bắt buộc hỗ trợ chuẩn 100%:
  1. `FakeInjector inject <bundle_id> --path <dylib_or_framework_path> [--weak]`
  2. `FakeInjector eject <bundle_id> --all`
  3. `FakeInjector eject <bundle_id> --path <dylib_path>`
  4. Exit code `0` khi thành công, `!= 0` + thông báo ngắn gọn ra stdout/stderr khi lỗi.

---

## Output A. Bảng hành vi tổng hợp

| Subcommand | Tool gọi | Arg chính xác | File bị sửa | Backup | Verify |
|---|---|---|---|---|---|
| `inject` | `install_name_tool` (nếu dylib link Substrate) | `-change <old_substrate> @executable_path/Frameworks/CydiaSubstrate.framework/CydiaSubstrate <tmp_dylib>` | `<tmp_dylib>` | Không (trên bản copy tạm) | `exit_code == 0` |
| `inject` | `ldid` + `ct` + `chown` (cho plugin & Substrate) | `ldid -S <tmp_dylib>` → `ct -r -i <tmp_dylib> -t <teamID>` → `chown [-R] 33:33 <dst>` | `<App>.app/Frameworks/<plugin>`, `CydiaSubstrate.framework` | Không | `exit_code == 0` |
| `inject` | `cp` | `cp -rfp <target_macho> <target_macho>.troll-fools.bak` | Tạo `<target_macho>.troll-fools.bak` | **Có** (giữ nguyên nếu đã có từ lần tiêm trước) | `exit_code == 0` |
| `inject` | `install_name_tool` | `-add_rpath @executable_path/Frameworks <target_macho>` | `<target_macho>` (main exe hoặc framework không mã hóa) | Đã tạo ở bước trên | Bỏ qua nếu đã có rpath; `exit_code == 0` |
| `inject` | `insert_dylib` | `insert_dylib @rpath/<name> <target_macho> --inplace --overwrite --no-strip-codesig --all-yes [--weak]` | `<target_macho>` | Đã tạo ở bước trên | `exit_code == 0` (fail → rollback) |
| `inject` | `ldid` (trích & ký) | `ldid -e <target_macho>` → `ldid -S<tmp.xml> <target_macho>` (hoặc `ldid -S`) | `<target_macho>` | Đã tạo ở bước trên | `exit_code == 0` (fail → rollback) |
| `inject` | `ct` + `chown` | `ct -r -i <target_macho> -t <teamID>` → `chown 33:33 <target_macho>` | `<target_macho>` | Đã tạo ở bước trên | `exit_code == 0` (fail → rollback) |
| `eject` | `optool` | `optool uninstall -p @rpath/<name> -t <target_macho>` | `<target_macho>` | Đang giữ `.troll-fools.bak` | `exit_code == 0` |
| `eject` | `rm` | `rm [-rf] <App>.app/Frameworks/<plugin>` (+ `CydiaSubstrate.framework` nếu hết plugin) | Xóa file trong `Frameworks/` | Đang giữ `.troll-fools.bak` | `exit_code == 0` |
| `eject` | `ldid` + `ct` + `chown` | `ldid -e` → `ldid -S[xml]` → `ct -r -i <target_macho> -t <teamID>` → `chown 33:33` | `<target_macho>` (nếu còn plugin khác) | Giữ nguyên nếu còn plugin | `exit_code == 0` |
| `eject` (khi hết plugin / `--all`) | `mv` (`restoreAlternate`) | `mv -f <target_macho>.troll-fools.bak <target_macho>` | Khôi phục `<target_macho>` về bản gốc nguyên vẹn | Xóa file `.troll-fools.bak` sau khi move | `exit_code == 0` |

---

## Output B. Sơ đồ luồng `inject` & `eject`

```text
[loader_universal.c]
  run_tool_spawn("FakeInjector", ["inject", <bundle_id>, "--path", <dylib>], ...)
        │  (posix_spawn, root persona 99 / uid=0 / gid=0)
        ▼
  1. Resolve <bundle_id> (giữ nguyên hậu tố #001 nếu có)
        ├── Quét /var/containers/Bundle/Application/*/.com.apple.mobile_container_manager.metadata.plist
        │   (hoặc LSApplicationProxy.applicationProxyForIdentifier:)
        └── Đọc <App>.app/Info.plist -> CFBundleExecutable, CFBundleIdentifier + lấy TeamID
        │
        ▼
  2. Tiền xử lý plugin đầu vào (trong /tmp/fakeinjector_XXXX/)
        ├── Copy <dylib> vào thư mục tạm
        ├── Quét LC_LOAD_DYLIB của <dylib>:
        │     └── Nếu link libsubstrate/libsubstitute/libellekit/CydiaSubstrate:
        │           ├── đánh dấu need_substrate = true
        │           └── install_name_tool -change <old> @executable_path/Frameworks/CydiaSubstrate.framework/CydiaSubstrate <tmp_dylib>
        ├── ldid -S <tmp_dylib>
        └── ct -r -i <tmp_dylib> -t <teamID>
        │
        ▼
  3. Nếu need_substrate == true (CHỈ khi dylib thực sự cần Substrate)
        ├── unzip CydiaSubstrate.framework.zip -> <tmp>/CydiaSubstrate.framework
        └── ldid -S + ct -r -i <tmp>/CydiaSubstrate.framework/CydiaSubstrate -t <teamID>
        │
        ▼
  4. Chọn target Mach-O (kiểm tra LC_ENCRYPTION_INFO / LC_ENCRYPTION_INFO_64)
        ├── Main executable có cryptid == 0 (TrollStore app: DeviceProbe, TikTok1)?
        │     └── YES -> target = <App>.app/<CFBundleExecutable>
        └── NO (App Store FairPlay cryptid == 1: TikTok v48.2.0):
              ├── Quét <App>.app/Frameworks/* (bỏ qua Substrate/ElleKit)
              ├── Chọn framework Mach-O đầu tiên có cryptid == 0
              └── Nếu tất cả đều cryptid != 0 -> EXIT 1 ("All Mach-Os are protected")
        │
        ▼
  5. Backup nguyên bản (KHÔNG ghi đè nếu đã tồn tại)
        └── Nếu chưa có <target>.troll-fools.bak:
              cp -rfp <target> <target>.troll-fools.bak
        │
        ▼
  6. Triển khai vào <App>.app/Frameworks/
        ├── mkdir -p <App>.app/Frameworks
        ├── Copy <tmp_dylib> -> <App>.app/Frameworks/<name>.dylib
        ├── (Nếu need_substrate) Copy CydiaSubstrate.framework -> <App>.app/Frameworks/
        └── chown -R 33:33 & chmod 0755 cho các file vừa copy
        │
        ▼
  7. Patch & Ký lại <target>  (bất kỳ bước nào fail -> nhảy sang ROLLBACK)
        ├── (Nếu chưa có rpath @executable_path/Frameworks)
        │     install_name_tool -add_rpath @executable_path/Frameworks <target>
        ├── (Nếu chưa có LC_LOAD_DYLIB @rpath/<name>)
        │     insert_dylib @rpath/<name> <target> --inplace --overwrite --no-strip-codesig --all-yes [--weak]
        ├── ldid -e <target> -> <tmp>/ent.xml
        ├── Nếu ent.xml không rỗng: ldid -S<tmp>/ent.xml <target>
        │   Ngược lại:              ldid -S <target>
        ├── ct -r -i <target> -t <teamID>
        └── chown 33:33 <target> && chmod 0755 <target>
        │
        ├── [THÀNH CÔNG] -> dọn /tmp -> EXIT 0
        └── [ROLLBACK nếu lỗi] -> mv -f <target>.troll-fools.bak <target>
                               -> rm -rf các file vừa copy vào Frameworks/
                               -> EXIT 1

--------------------------------------------------------------------------------
Luồng EJECT (`FakeInjector eject <bundle_id> --all | --path <dylib>`):
  1. Resolve <bundle_id> -> <App>.app/
  2. Tìm tất cả Mach-O có file `.troll-fools.bak` (hoặc có load command `@rpath/<name>`)
  3. Nếu `--all` (hoặc gỡ hết plugin còn lại):
        ├── mv -f <target>.troll-fools.bak <target>   (khôi phục nguyên bản 100% chữ ký gốc)
        └── rm -rf các dylib đã tiêm + CydiaSubstrate.framework trong Frameworks/
  4. Nếu `--path <single_dylib>` mà vẫn còn plugin khác:
        ├── optool uninstall -p @rpath/<name> -t <target>
        ├── rm -rf <App>.app/Frameworks/<name>
        └── ldid -e/-S + ct -r -i <target> -t <teamID> + chown 33:33 <target>
  5. EXIT 0
```
