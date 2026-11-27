# 🧠 CẨM NANG TOÀN TẬP KỸ THUẬT & TƯ DUY FIX LỖI (XOAINFO & TOOL PC)
*Tài liệu đúc kết toàn bộ bí quyết công nghệ, cấu trúc file, mật mã và kinh nghiệm thực chiến 1:1*

---

## 📌 PHẦN 1: BẢN ĐỒ CẤU TRÚC DỮ LIỆU CHUẨN XOAINFO (1:1)

### 1.1. Thư mục Profile RRS
- **Đường dẫn trên iPhone:** `/var/mobile/XoaInfo/<timestamp>/` (Ví dụ: `/var/mobile/XoaInfo/1794304651.533853/`).
- **Thư mục đồng bộ trên PC:** `profiles/<timestamp>/`.
- **Thành phần bắt buộc bên trong mỗi Profile:**
  1. `SytemFile` (Không có phần mở rộng): Lưu thông số phần cứng fake của iPhone.
  2. `<bundle_id>.tar.gz`: File nén dữ liệu của từng app clone (Ví dụ: `com.zhiliaoapp.musically.tar.gz`).
  - ⚠️ **LƯU Ý SỐNG CÒN:** **TUYỆT ĐỐI KHÔNG TẠO FILE `profile_config.plist`**. File này là file thừa của các tool mod lỗi, khiến hệ thống bị lộ dấu vết. XoaInfo gốc chỉ có duy nhất `SytemFile` và các file `.tar.gz`.

---

### 1.2. Giải mã tệp `SytemFile` (7z Password `2347612`)
- **Định dạng thực tế:** File nén **7-Zip (7z / zip archive)** được đổi tên thành `SytemFile`.
- **Mật khẩu giải mã & đóng gói:** **`2347612`**.
- **Cấu trúc bên trong `SytemFile`:**
  - `0`: Header nhị phân nhận diện.
  - `1`: Cấu hình hệ thống phụ trợ.
  - **`2`**: **TỆP QUAN TRỌNG NHẤT** - Đây chính là file `profile.plist` định dạng **Binary Plist (FMT_BINARY)** chứa toàn bộ thông số fake của máy:
    - `ProductType`: Đời máy (vd: `iPhone16,1` - iPhone 15 Pro).
    - `DeviceName`: Tên máy (vd: `Edith Forrest's iPhone`).
    - `SerialNumber`: Số sê-ri chuẩn Apple (vd: `TM0EM13ML0`).
    - `InternationalMobileEquipmentIdentity`: IMEI (vd: `35 061198 622658 7`).
    - `UniqueDeviceID`: UDID của máy.
    - `WiFiAddress` / `BluetoothAddress`: MAC Wifi & Bluetooth.
    - `CarrierBundleInfo`: Thông tin nhà mạng (CarrierName, MCC, MNC, ISO).
    - `Latitude` / `Longitude` / `TimeZone`: Toạ độ GPS và Múi giờ đồng bộ chuẩn theo IP.
  - `list`: Danh sách tệp kiểm tra tính toàn vẹn.

---

### 1.3. Cấu trúc đóng gói Data Container TikTok (`.tar.gz`)
Để tài khoản TikTok **KHÔNG BỊ VĂNG NICK (Logout/Checkpoint)** khi Restore:
- Phải nén trọn vẹn các thư mục con trong `/var/mobile/Containers/Data/Application/<UUID>/`:
  1. `Documents/`:
     - `Aweme.db`, `Aweme.db-shm`, `Aweme.db-wal` (Cơ sở dữ liệu lưu tài khoản và video cache).
     - `server.json`, `tt_net_config.config` (Token định danh thiết bị của ByteDance).
     - Toàn bộ thư mục `storage/`, `keva/`.
  2. `Library/`:
     - `Preferences/com.zhiliaoapp.musically.plist` (Toàn bộ token session, auth token, device id).
     - `Cookies/Cookies.binarycookies` (Cookie phiên đăng nhập web và API).
     - `Application Support/`: Dữ liệu phân quyền và tài khoản keychain nội bộ.
  3. Quyền hạn file (Permissions) khi bung nén trên iOS:
     - Bắt buộc phải là quyền **`mobile:mobile` (UID: 501, GID: 501)**. Nếu quyền bị gán thành `root:wheel` hoặc `mobile:wheel`, app TikTok sẽ bị crash ngay khi mở.

---

### 1.4. Quản lý Lịch sử Ghi Chú (`Notes.plist`)
Lưu tại `/var/mobile/XoaInfo/Notes.plist`, định dạng mảng các Dictionary chứa đủ 7 trường:
1. `ID`: Chuỗi timestamp định danh (vd: `"1794304651.533853"`).
2. `Note`: Tên ghi chú do người dùng đặt (vd: `"US-AccNuoi-01"`).
3. `IP`: IP Public lúc Reset/Lưu (vd: `"193.37.32.143"`).
4. `CreateTime`: Ngày giờ tạo chuẩn format `"DD-MM-YYYY HH:MM:SS"`.
5. `SizeApp`: Dung lượng hiển thị (vd: `"96.2 MB"`).
6. `OrgFolder`: Thư mục gốc tương ứng.
7. `AccountApp`: Tên app (vd: `"TikTok (5 acc)"`).

---

### 1.5. Cập nhật `LastRestoreRRS`
Khi thực hiện **Restore + Spring**:
- Sau khi bung data container và nạp `profile.plist`, hệ thống bắt buộc phải ghi:
  `LastRestoreRRS = "<timestamp_profile_vừa_bung>"`
  vào file `/var/mobile/XoaInfo/profile.plist`.
- Dylib hook khi app TikTok khởi động sẽ đọc giá trị này để kích hoạt profile tương ứng.

---

## 🛠️ PHẦN 2: KINH NGHIỆM XỬ LÝ LỖI THỰC CHIẾN (TROUBLESHOOTING)

| Lỗi gặp phải | Nguyên nhân gốc rễ | Cách xử lý triệt để |
| :--- | :--- | :--- |
| **`'XOAINFO' is not recognized`** | Trong file `.bat`, dấu `&` bị Windows hiểu là lệnh phân tách dòng. | Dùng `^&` hoặc bỏ hẳn ký tự `&` trong các lệnh `title` và `echo`. |
| **`pythonw` bấm vào không hiện gì** | Windows 10/11 tự động bắt bí danh 0-byte tại `WindowsApps\pythonw.exe` hoặc do `sys.stdout is None` khiến code crash âm thầm. | 1. Thêm đoạn redirect `sys.stdout` nếu là None.<br>2. Chạy trực tiếp bằng `python` thay vì `pythonw`. |
| **Filza WebDAV tắt sau Respring** | Filza là app giao diện người dùng, không có quyền daemon nền nên iOS kill khi SpringBoard tải lại. | 1. Gạt bật lại trong Cài đặt Filza.<br>2. Giải pháp vĩnh viễn: Chuyển sang **Native App** hoặc cài **Apple File Conduit 2 (AFC2)** qua Sileo. |
| **App TikTok bị crash sau khi Restore** | Do quyền sở hữu thư mục container bị chuyển thành `root`. | Chạy lệnh `chown -R 501:501 <container_path>` và `chmod -R 755`. |
| **Lỗi Unicode `charmap` trên Windows** | Python mặc định dùng bảng mã Windows-1252 in ra console. | Luôn đặt `sys.stdout.reconfigure(encoding='utf-8')` ở đầu tất cả các script. |
