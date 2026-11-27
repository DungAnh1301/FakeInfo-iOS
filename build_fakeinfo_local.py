import os, sys, subprocess, struct, shutil

ROOT = os.path.dirname(os.path.abspath(__file__))
CORE_DIR = os.path.join(ROOT, "core_engine")
BUILD_DIR = os.path.join(ROOT, "build")
os.makedirs(BUILD_DIR, exist_ok=True)

ZIG_PATH = r"C:\Users\DungAnh\AppData\Local\Microsoft\WinGet\Packages\zig.zig_Microsoft.Winget.Source_8wekyb3d8bbwe\zig-x86_64-windows-0.17.0\zig.exe"
SRC_C = os.path.join(CORE_DIR, "loader_universal.c")
RAW_BIN = os.path.join(BUILD_DIR, "FakeInfoCore_raw")
SIGNED_BIN = os.path.join(BUILD_DIR, "FakeInfoCore")

tbd_dir = os.path.join(BUILD_DIR, "ios_tbd")
os.makedirs(tbd_dir, exist_ok=True)
sec_tbd = os.path.join(tbd_dir, "Security.tbd")
cf_tbd = os.path.join(tbd_dir, "CoreFoundation.tbd")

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

print("[1] Compiling FakeInfoCore with Zig...")
res = subprocess.run([ZIG_PATH, "cc", "-target", "aarch64-macos", "-O3", "-o", RAW_BIN, SRC_C, sec_tbd, cf_tbd],
                     capture_output=True, text=True)
if res.returncode != 0:
    print("[!] Zig error:", res.stderr)
    sys.exit(1)

with open(RAW_BIN, "rb") as f:
    data = bytearray(f.read())
magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, reserved = struct.unpack("<IIIIIIII", data[:32])
offset = 32
for i in range(ncmds):
    cmd, cmdsize = struct.unpack("<II", data[offset:offset+8])
    if cmd == 0x32:
        struct.pack_into("<III", data, offset + 8, 2, 0x000e0000, 0x00100400)
    offset += cmdsize
with open(RAW_BIN, "wb") as f:
    f.write(data)

sys.path.insert(0, CORE_DIR)
import sign_6slots_delinfo
sign_6slots_delinfo.sign_delinfo_full_6_slots(RAW_BIN, SIGNED_BIN, ident="com.ienthach.fakeinfo.core")
print(f"[+] Built & signed FakeInfoCore: {SIGNED_BIN} ({os.path.getsize(SIGNED_BIN)} bytes)")
