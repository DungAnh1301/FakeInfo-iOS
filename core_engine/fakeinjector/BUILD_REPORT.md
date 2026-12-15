# FakeInjector Build & Verification Report

## 1. Deliverables Created (Branch: `webkit-fix`)

| Artifact | Path | Purpose |
|---|---|---|
| CLI & arg parser | `core_engine/fakeinjector/main.c` | Manual arg parser (`inject` / `eject`, `--flag value` & `--flag=value`, flexible positional order, `--all` XOR `--path`, exit `0`/`1`/`64`) |
| Bundle & TeamID resolver | `core_engine/fakeinjector/resolve.h`, `resolve.c` | Exact `MCMMetadataIdentifier` match (preserving `#001`), CoreFoundation `Info.plist` parser, `TeamID` from `embedded.mobileprovision` -> Mach-O `CodeDirectory` fallback |
| Minimal Mach-O parser | `core_engine/fakeinjector/macho.h`, `macho.c` | Thin + Fat ARM64 parser: `macho_is_arm64`, `macho_cryptid` (`LC_ENCRYPTION_INFO`/`LC_ENCRYPTION_INFO_64`), `macho_has_rpath` (`LC_RPATH`), `macho_has_dylib`, substrate scan, `CodeDirectory` TeamID extraction |
| Subprocess wrapper | `core_engine/fakeinjector/exec.h`, `exec.c` | `posix_spawn` wrapper (`run_tool`, `run_tool_stdout`), `_NSGetExecutablePath()` dirname resolution (no 20-byte Bundle ID lookup) |
| Manifest manager | `core_engine/fakeinjector/manifest.h`, `manifest.c` | `<App>.app/.fakeinjector.manifest` (`type=...	name=...	path=...	timestamp=...`) |
| Inject pipeline + rollback | `core_engine/fakeinjector/inject.h`, `inject.c` | Conditional `CydiaSubstrate.framework` deployment (`need_substrate` check), FairPlay `cryptid != 0` fallback scan, `.troll-fools.bak` preservation, `install_name_tool` + `insert_dylib` + `ldid -e/-S` + `ct -r -i -t`, full rollback on error |
| Eject pipeline | `core_engine/fakeinjector/eject.h`, `eject.c` | `--all` restore + manifest/heuristic cleanup (idempotent); `--path` `optool uninstall` + re-sign + auto-restore when last plugin removed |
| File & logging utils | `core_engine/fakeinjector/util.h`, `util.c` | `mkdtemp`, recursive copy/remove/chown, `[FakeInjector] ` stderr logs, optional `shasum -a 256` logging |
| Build system & docs | `core_engine/fakeinjector/Makefile`, `core_engine/fakeinjector/README.md` | Cross-compile via `IPHONEOS_SDK` / `THEOS_SDK` / `xcrun --sdk iphoneos` |
| CI workflow | `.github/workflows/build_fakeinjector.yml` | Automated macOS ARM64 build on `macos-15-intel` |
| Built ARM64 binary | `resources/bin/FakeInjector` | Compiled, `0755`, ad-hoc signed |

## 2. Build & Binary Verification (Verified)

- **GitHub Actions Run:** `49500353982` (`Build FakeInjector (ARM64 C11)`, commit `40f7add`) — **PASS (22s)**
- **Compiler Flags:** `cc -std=c11 -arch arm64 -miphoneos-version-min=14.0 -O2 -Wall -Wextra -Werror -isysroot iPhoneOS18.5.sdk -framework CoreFoundation` (**0 warnings, 0 errors**)
- **Binary Inspection (`lief`):**
  - Path: `resources/bin/FakeInjector`
  - Size: `91,808` bytes (~89.7 KB vs `XoaInfocmd`'s 6,777,910 bytes)
  - SHA-256: `7398e7961297bb5ab831ae60ca40eea969d5896977a3d64ce0e7435d76e212a0`
  - Architecture: `CPU_TYPE.ARM64` (`MH_MAGIC_64`, `MH_EXECUTE`)
  - Linked libraries:
    - `/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation`
    - `/usr/lib/libSystem.B.dylib`
  - Code Signature: `LC_CODE_SIGNATURE` present (`18,848` bytes, ad-hoc signed)

## 3. Ready-to-Apply Swap Patch for `core_engine/loader_universal.c` (NOT applied yet)

Per constraints, `core_engine/loader_universal.c` was **not** modified in this step. When ready after on-device testing, swap `XoaInfocmd` -> `FakeInjector` at lines 1473, 1481, 1504, 1553, 1556, 1560:

```diff
- snprintf(tool_path, sizeof(tool_path), "%s/bin/XoaInfocmd", g_app_dir);
+ snprintf(tool_path, sizeof(tool_path), "%s/bin/FakeInjector", g_app_dir);
```
and change `run_tool_spawn("XoaInfocmd", ...)` -> `run_tool_spawn("FakeInjector", ...)`.

## 4. Verification Status & Remaining Live Device Checks

- **Verified:** Static compilation (`-Wall -Wextra -Werror`), ARM64 Mach-O structure, dependency purity (`CoreFoundation` + `libSystem` only), ad-hoc `LC_CODE_SIGNATURE`.
- **Pending on live SE 2 hardware:** On-device execution of Milestones 1–4 (`DeviceProbe`, `TikTok1`, `TikTok v48.2.0`, edge cases) once `resources/bin/FakeInjector` is deployed to the device.
