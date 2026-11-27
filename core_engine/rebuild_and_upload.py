import os, sys, subprocess, zipfile, time
BASE_DIR = os.path.dirname(os.path.abspath(__file__))

ZIG_PATH = r"C:\Users\DungAnh\AppData\Local\Microsoft\WinGet\Packages\zig.zig_Microsoft.Winget.Source_8wekyb3d8bbwe\zig-x86_64-windows-0.17.0\zig.exe"
SRC_C = os.path.join(BASE_DIR, r"loader_universal.c")
RAW_BIN = os.path.join(BASE_DIR, r"DelInfo_raw")
SIGNED_BIN = os.path.join(BASE_DIR, r"package_universal\Payload\DelInfo.app\DelInfo")
PKG_DIR = os.path.join(BASE_DIR, r"package_universal\Payload\DelInfo.app")

# 1. Compile with Zig (link Security + CoreFoundation + Foundation .tbd stubs like XoaInfo_app_bin)
print("[1] Compiling with Zig...")
tbd_dir = os.path.join(BASE_DIR, r"ios_tbd")
os.makedirs(tbd_dir, exist_ok=True)
sec_tbd = os.path.join(tbd_dir, "Security.tbd")
cf_tbd = os.path.join(tbd_dir, "CoreFoundation.tbd")
uikit_tbd = os.path.join(tbd_dir, "UIKit.tbd")
with open(sec_tbd, "w") as f:
    f.write("""--- !tapi-tbd
tbd-version: 4
targets: [ arm64-macos, arm64-ios ]
install-name: '/System/Library/Frameworks/Security.framework/Security'
exports:
  - targets: [ arm64-macos, arm64-ios ]
    symbols:
      - _SecItemAdd
      - _SecItemCopyMatching
      - _SecItemDelete
      - _kSecAttrAccessGroup
      - _kSecAttrSynchronizable
      - _kSecAttrSynchronizableAny
      - _kSecClass
      - _kSecClassCertificate
      - _kSecClassGenericPassword
      - _kSecClassIdentity
      - _kSecClassInternetPassword
      - _kSecClassKey
      - _kSecMatchLimit
      - _kSecMatchLimitAll
      - _kSecReturnAttributes
      - _kSecReturnPersistentRef
      - _kSecUseAuthenticationUI
      - _kSecUseAuthenticationUISkip
      - _kSecValuePersistentRef
...
""")
with open(cf_tbd, "w") as f:
    f.write("""--- !tapi-tbd
tbd-version: 4
targets: [ arm64-macos, arm64-ios ]
install-name: '/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation'
exports:
  - targets: [ arm64-macos, arm64-ios ]
    symbols:
      - _CFArrayGetCount
      - _CFArrayGetValueAtIndex
      - _CFDictionaryCreateMutable
      - _CFDictionaryGetCount
      - _CFDictionarySetValue
      - _CFErrorCreate
      - _CFGetTypeID
      - _CFDictionaryGetTypeID
      - _kCFBooleanTrue
      - _kCFErrorDomainOSStatus
      - _kCFTypeDictionaryKeyCallBacks
      - _kCFTypeDictionaryValueCallBacks
...
""")
with open(uikit_tbd, "w") as f:
    f.write("""--- !tapi-tbd
tbd-version: 4
targets: [ arm64-macos, arm64-ios ]
install-name: '/System/Library/Frameworks/UIKit.framework/UIKit'
exports:
  - targets: [ arm64-macos, arm64-ios ]
    symbols:
      - _UIApplicationMain
...
""")
res = subprocess.run([ZIG_PATH, "cc", "-target", "aarch64-macos", "-O3", "-o", RAW_BIN, SRC_C, sec_tbd, cf_tbd],
                     capture_output=True, text=True)
if res.returncode != 0:
    print("[!] Zig error:", res.stderr)
    sys.exit(1)

# Patch Mach-O platform
import struct
with open(RAW_BIN, "rb") as f:
    data = bytearray(f.read())
magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, reserved = struct.unpack("<IIIIIIII", data[:32])
offset = 32
for i in range(ncmds):
    cmd, cmdsize = struct.unpack("<II", data[offset:offset+8])
    if cmd == 0x32: # LC_BUILD_VERSION
        struct.pack_into("<III", data, offset+8, 2, 0x000e0000, 0x00100400)
    offset += cmdsize
with open(RAW_BIN, "wb") as f:
    f.write(data)

# 2. Sign 6 Slots
print("[2] Signing with 6 Slots...")
sys.path.insert(0, BASE_DIR)
import sign_6slots_delinfo
sign_6slots_delinfo.sign_delinfo_full_6_slots(RAW_BIN, SIGNED_BIN)
kc_src = os.path.join(BASE_DIR, r"DelInfoKC")
kc_dst = os.path.join(PKG_DIR, "DelInfoKC")
if os.path.exists(kc_src):
    import shutil
    shutil.copy2(kc_src, kc_dst)
    print(f"Copied Xcode-signed {kc_dst} ({os.path.getsize(kc_dst)} bytes)")
root_bin = os.path.join(PKG_DIR, "DelInfoRoot")
if os.path.exists(root_bin):
    os.remove(root_bin)

# 3. Create TIPA
print("[3] Repackaging DelInfo.tipa...")
payload_root = os.path.join(BASE_DIR, r"package_universal")
tipa_out = os.path.join(BASE_DIR, "DelInfo_Universal_v5.4.tipa")
tipa_local = os.path.join(BASE_DIR, r"DelInfo.tipa")

for out_path in [tipa_out, tipa_local]:
    with zipfile.ZipFile(out_path, "w", zipfile.ZIP_DEFLATED) as zf:
        for root, dirs, files in os.walk(payload_root):
            for f in files:
                full_p = os.path.join(root, f)
                rel_p = os.path.relpath(full_p, payload_root)
                is_exe = (f in ("DelInfo", "DelInfoKC") or "bin" in root or f.endswith(".dylib"))
                zinfo = zipfile.ZipInfo(rel_p)
                zinfo.date_time = time.localtime(time.time())[:6]
                zinfo.compress_type = zipfile.ZIP_DEFLATED
                if is_exe:
                    zinfo.external_attr = (0o755 | 0o100000) << 16
                else:
                    zinfo.external_attr = (0o644 | 0o100000) << 16
                with open(full_p, "rb") as fp:
                    zf.writestr(zinfo, fp.read())

# 4. Upload
print("[4] Uploading to WebDAV and GitHub...")
import upload_tipa_all
print("[+] DONE REBUILD AND UPLOAD!")
