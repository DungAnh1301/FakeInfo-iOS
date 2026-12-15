# FakeInjector

Pure C11 ARM64 Mach-O CLI replacement for `XoaInfocmd` (`trollfoolscli`), built strictly to [FAKEINJECTOR_SPEC.md](../../FAKEINJECTOR_SPEC.md).

## Build

Requires macOS Xcode (`xcrun --sdk iphoneos`) or a Theos iPhoneOS SDK:

```bash
cd core_engine/fakeinjector
make                                     # auto-detects Xcode iPhoneOS SDK
# or explicitly:
IPHONEOS_SDK=/path/to/iPhoneOS.sdk make
# or:
THEOS_SDK=/path/to/iPhoneOS.sdk make
```

Output: `resources/bin/FakeInjector` (`arm64`, `0755`, ad-hoc signed).

## CLI Usage

```bash
FakeInjector inject <bundle_id> --path <dylib_or_framework> [--weak]
FakeInjector eject  <bundle_id> --all
FakeInjector eject  <bundle_id> --path <dylib_or_framework>
```

- Exit codes: `0` success, `1` runtime error, `64` usage/argument error.
- Supports `--flag value`, `--flag=value`, and flexible positional order (`inject --path X <bundle>`).
- `eject` enforces `--all` XOR `--path`.

## 4-Milestone Test Plan (on iPhone SE 2)

1. **DeviceProbe (`com.local.deviceprobe`, `cryptid == 0`):**
   - `FakeInjector inject com.local.deviceprobe --path XoaInfo.dylib` → app launches cleanly; `Frameworks/XoaInfo.dylib`, `DeviceProbe.troll-fools.bak`, and `@rpath/XoaInfo.dylib` exist.
   - `FakeInjector eject com.local.deviceprobe --all` → `Frameworks/` clean, `.troll-fools.bak` removed, `DeviceProbe` SHA-256 matches original.
2. **TikTok1 (`com.zhiliaoapp.musically#001`, `cryptid == 0`):**
   - Inject `XoaInfo.dylib` then `WebKitUAHook.dylib` (2 sequential calls).
   - Verify `#001` suffix preserved, entitlements intact, `HMD.os_version` & `AWEWebViewDefaultUA` match config.
   - `eject --all` → clean restore.
3. **TikTok v48.2.0 (`com.ss.iphone.ugc.Ame`, App Store FairPlay `cryptid == 1`):**
   - Inject `XoaInfo.dylib` + `WebKitUAHook.dylib` → verify log selects an unencrypted framework in `Frameworks/`.
   - App launches without crash; `AWEWebViewDefaultUA` matches fake version.
   - `eject --all` → framework binary SHA-256 matches pre-inject original 100%, sign-up shows OTP.
4. **Edge Cases:**
   - Inject twice in a row → `.troll-fools.bak` is NOT overwritten; no duplicate `LC_LOAD_DYLIB`.
   - Eject `--all` twice in a row → 2nd call exits `0` (idempotent).
   - Path with spaces (`/tmp/my dylib/XoaInfo.dylib`) → handled safely via `posix_spawn` (no `system()`).

## Key Differences vs `XoaInfocmd`

| Aspect | `XoaInfocmd` | `FakeInjector` |
|---|---|---|
| Language / size | Swift (`~6.8 MB`) | Pure C11 + CoreFoundation (`~50 KB`) |
| Helper bin lookup | Hardcoded 20-byte `com.ienthach.XoaInfo` via `LSApplicationProxy` | Dynamic `_NSGetExecutablePath()` dirname (zero Bundle ID limit) |
| `CydiaSubstrate.framework` | Always deployed on every inject | Deployed **only** when plugin actually links Substrate/Substitute/ElleKit |
| Plugin tracking | Heuristic Mach-O scan | Explicit `.fakeinjector.manifest` (with `@rpath/` diff fallback for legacy apps) |
| Scope | 7 subcommands (`list`, `view`, `update`, ...) | Focused 2 subcommands (`inject`, `eject`) matching `loader_universal.c` |

## Known Limitations

- **Inject over existing plugin + mid-flight failure:** if a plugin with the
  same basename already exists in `Frameworks/` and inject fails after
  deployment, rollback removes the new copy without restoring the previous
  one. Re-inject to recover. (Catch 10, accepted risk — rare scenario.)
- **Backups in `PlugIns/` / `Watch/`:** `collect_backups_in_dir` recurses only
  into `Frameworks/` and `*.framework`. Apps with `.troll-fools.bak` inside
  `PlugIns/` or `Watch/` are not handled by `eject --all`.
