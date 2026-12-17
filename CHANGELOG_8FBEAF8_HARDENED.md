# CHANGELOG — `8fbeaf8-hardened` (`CoreDeviceSupport` P1–P7 + Phụ A + Phụ B)

- **Base Commit (`baseline-8fbeaf8`)**: `8fbeaf89500bfc3fecd917977b0c69ec5b8ae50a` (`8ddd25a` **NOT** merged)
- **Original Untouched Baseline Release**: `webkit-test` (`FakeInfo_WebKit.ipa`, `18,130,636` B, SHA-256 `48d71361e6569032fc2b678c0c88f1a938f95be69ac2a8caf2407d64038d38f8`, `CoreDeviceSupport` `LC_UUID = 536A0409-E3D6-3351-84AB-E9692CE23F20`)
- **Hardened Isolated Release Tag**: `webkit-hardened` (`https://github.com/DungAnh1301/FakeInfo-iOS/releases/download/webkit-hardened/FakeInfo_WebKit.ipa`)
- **68-Field Verifier Release Tag**: `probe` (`https://github.com/DungAnh1301/FakeInfo-iOS/releases/download/probe/DeviceProbe.tipa`, branch `device-probe`)

---

## Atomic Commit Ledger (1 Commit / Leak — Instant `git revert <SHA>` Isolation)

| # | Batch | Commit SHA | Leak ID | Files & Functions Modified | Verification Gate |
| :-: | :-: | :--- | :--- | :--- | :--- |
| **1** | Batch 1 | `8a8583c` | **`P1`** (`dladdr` ObjC/WK IMP) | `Hooks_C.h`, `Hooks_C.m` (`g_objc_imp_table[256]`, `cds_register_imp_pair`, `cds_map_wrapper_to_orig`), `Hooks_ObjC.m` (`cds_hook_inst`), `WebKitUA.m` (`cds_wk_hook_inst`) | `DeviceProbe #67`: `rc=1,1,1 \| UIKitCore / CoreFoundation / WebKit` (`STEALTH OK`) |
| **2** | Batch 1 | `31baa4b` | **`P2`** (`MTLDevice` GPU without screen gate) | `CDSXorStrings.h` (`K_LIB_METAL`, `K_SYM_MTL_*`), `Hooks_ObjC.m` (`cds_fake_mtl_gpu_name` w/ `iPhone12,8 -> Apple A13 GPU`, `imp_mtl_name`, `imp_mtl_supp_family` w/ `cds_is_ml_shader_caller`, `imp_mtl_workingset`, `cds_wrap_mtl_default/all`, `cds_mtl_dlsym_intercept`), `Hooks_C.m` (`cds_wrap_lookup_symbol`) | `DeviceProbe #63`: `Apple A15 GPU \| A8:1` (`FAKE OK`); `Ame.plist`: `gpu_vendor == "Apple A15 GPU"` with `optionFakeScreenSize == NO` |
| **3** | Batch 1 | `e92a9c9` | **`P3`** (XNU 16KB RAM Carveout + `os_proc_available_memory`) | `Config.h/.m` (`cds_fnv1a64`, `fakeMemBytes` 240–272 MiB 16KB-aligned carveout), `CDSXorStrings.h` (`K_SYM_OS_AVAIL_MEM`), `Hooks_C.m` (`hw.memsize`, `cds_wrap_host_stats64/stats`, `cds_wrap_os_proc_avail` w/ 62% cap & `cds_is_app_caller`), `Hooks_ObjC.m` (`imp_pi_physmem`, `imp_mtl_workingset`), `FakeProbeHelper.m:226` | `DeviceProbe #60/#61/#62`: `hw.memsize == physicalMemory`, `% 16384 == 0`, `< 4.096e9`; `heimdallr.db`: `device_physical_memory == "4096"` |
| **4** | Batch 1 | `370ec3a` | **`P4`** (`statfs` / `NSFileManager` / `NSURL` Disk & `f_fsid`) | `Config.h/.m` (`fakeDiskTotalBytes`, `fakeDiskFreeBytes`, `fakeFsid0/1` hashed per `fakeUDID`), `Hooks_C.m` (`cds_wrap_statfs/fstatfs/statvfs/fstatvfs` w/ `cds_is_app_caller` & `> 8 GiB`), `Hooks_ObjC.m` (`imp_fm_fs_attrs`, `imp_url_get_resval`, `imp_url_resvals`) | `DeviceProbe #42/#64`: rotated `free/total GB` & `f_fsid` (`FAKE OK`); `heimdallr.db`: new `freeDisk` per `RESET DATA` |
| **5** | Batch 1 | `cd8e2de` | **`Phụ A`** (`MGCopyAnswer` 15-digit unspaced IMEI) | `Config.h/.m` (`fakeIMEIRaw`, `fakeIMEI2Raw`, `cds_strip_digits_only`), `Hooks_C.m` (`cds_resolve_property_key`) | `DeviceProbe #45`: 15 contiguous digits (`strlen == 15`, no spaces) |
| **6** | Batch 2 | `dbad823` | **`P5`** (Bundle Mach-O read-only redirect -> `.troll-fools.bak`) | `Config.h/.m` (`cds_resolve_clean_macho_backup`, TLS `g_cds_bak_read_depth`), `Hooks_C.m` (`cds_wrap_open` `O_RDONLY`, `openat`, `fopen` `"r"`, `stat`, `lstat` — no `cds_is_app_caller`), `Hooks_ObjC.m` (`imp_data_file/_opt`, `imp_data_url/_opt` extracted out of `if (optFakeVersion)`) | `DeviceProbe #68`: `CLEAN (0 injected LC_LOAD_DYLIB on disk)` (`STEALTH OK`); direct `.troll-fools.bak` probes remain `ENOENT` |
| **7** | Batch 2 | `0206797` | **`P6`** (`IOKit` `IOAccelerator` & `IOPlatformExpertDevice`) | `CDSXorStrings.h` (`K_LIB_IOKIT`, `K_SYM_IO_*`), `Hooks_C.m` (`cds_wrap_io_get_cls`, `cds_wrap_io_copy_cls`, `cds_wrap_io_prop1`, `cds_wrap_io_prop2` via `dlopen+dlsym`, **0** added `LC_LOAD_DYLIB`, strict `cds_is_app_caller`) | `DeviceProbe #66`: `AGXAcceleratorG14P \| iPhone14,6` (`FAKE OK`); 60fps Feed video playback clean |
| **8** | Batch 2 | `175f4f3` | **`P7` + `Phụ B`** (VPN `utun*`/`__SCOPED__` filter + Protected MG Honeypot Guard) | `CDSXorStrings.h` (`K_LIB_CFNET`, `K_SYM_CFNET_PROXY`), `Config.h` (`callerHasMGEntitlement`), `Hooks_C.m` (`cds_wrap_getifaddrs` non-head `utun*/ppp*/ipsec*/tap*/tun*/wg*` filter, `cds_wrap_cfnet_proxy` `__SCOPED__` filter, `UniqueChipID` entitlement probe + `NULL` for unentitled callers) | `DeviceProbe #65`: `none (0) \| scoped=0` (`STEALTH OK`); `heimdallr.db`: `is_vpn_on == false`; unentitled sandbox gets `NULL` on protected MG keys |
| **9** | Fix 3-Fields | `2fbf4da` | **`hw.cpufamily` u32 + `P6` IOKit Search/GPU Hardening** | `Config.m` (`0x462504d2` A13 fallback), `CDSXorStrings.h` (`K_SYM_IO_SRCH`), `Hooks_C.m` (`cds_write_sysctl_i32` zero-extend on 8-byte buffer + `cds_write_sysctl_u32` for `hw.cpufamily`, `cds_wrap_io_srch` `IORegistryEntrySearchCFProperty`, `Apple A13 GPU` / `AGXMetalStatisticsExternalA13` / `t8030` sanitization; **0** touch on screen hooks) | `DeviceProbe #59`: `0xDA33D83D` (`FAKE OK`); `#63`: `Apple A15 GPU \| Apple8:YES` (`FAKE OK`); `#66`: `AGXAcceleratorG14P \| iPhone14,6` (`FAKE OK`) |

---

## Build & Binary Integrity Record (`webkit-hardened` — CI Run `50035871936`)

- **Compiler Gate (`-fsyntax-only -Wall -Wextra -Werror`)**: **PASS (`0` warnings, `0` errors)** across `Config.m`, `IDFV.m`, `WebKitUA.m`, `Hooks_C.m`, `Hooks_ObjC.m`, `CoreDeviceSupport.m`, `loader_universal.c`, `DelInfoKC.m`
- **Static Security Gate (`make -C core_engine/fakedevicesupport clean all verify`)**: **`STATIC VERIFY PASS`** (`0` `cds_*` symbols/strings, `0` substrate/hook/config plaintext tokens)
- **`CoreDeviceSupport` Mach-O Size & SHA-256**: `194,528` B — `572464ed79f8bfb70615c701267443cc53f6f8cb923a256dced3c1940d188876`
- **`CoreDeviceSupport` `LC_UUID`**: **`85B9455A-D4CF-31CA-876F-E90EEE8DB926`** *(previous Batch 1+2 build `c81d265`: `B8D09F65-6DA7-36F4-9EA5-F8C3928EC671`)*
- **`CoreDeviceSupport` `LC_LOAD_DYLIB` Count**: **`11`** Apple system frameworks/dylibs (`0` added `LC_LOAD_DYLIB`; `Metal` & `IOKit` bound purely via `dlopen + dlsym`)
- **`FakeInfo_WebKit.ipa` (`webkit-hardened`) Size & SHA-256**: `18,148,769` B — **`6ab77db8ec19d33261b73f4578daed6b2929cb9a6698ac8e8e9c2ee0c7c07cf2`**
- **`DeviceProbe.tipa` (`probe`, 68 fields + AGX GPU user-client + `u32` `cpufamily` + `IOGPU`, Commit `34ed6dc`, CI Run `50036097342`) Size & SHA-256**: `35,608` B — **`51c1ea53e2be8123f9ed663a3355efadcf7819d975dde0e6b607a1ce28711927`**
- **Runtime SE 2 Verification Status**: Ready for Operator SE 2 TrollStore install -> re-baseline `original_latest.json` (`TrollFake = OFF`) -> `TrollFake = ON` + `RESET DATA` (`Fake Screen Size = OFF`, `iPhone14,6`) -> verify `41 FAKE OK / 3 STEALTH OK`.
