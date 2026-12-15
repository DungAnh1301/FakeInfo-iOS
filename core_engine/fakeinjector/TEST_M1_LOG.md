# FakeInjector — Milestone 1 Live Verification Log (`com.local.deviceprobe`)

## 1. Round 7 IPA Verification (PASS)

- **IPA staged on SE 2:** `/var/mobile/Media/FakeInfo_WebKit.ipa` (`18,030,922` bytes, Release `webkit-test`, run `49515610803`)
- **`Payload/FakeInfoWK.app/bin/FakeInjector` inside IPA:**
  - Size: `101,984` bytes
  - SHA-256: `12afeee2e6a5ec9f173b2a0940d662f3ca150147b958730b8d9d821116fda1ec`
  - Changed vs round 5 IPA (`5224370d...`): **True**
  - Contains `"ldid -e failed"` (round 7): **True**
  - Contains `"fakeinjector_last.log"` (round 6): **True**

## 2. Live SE 2 WebDAV Snapshot — Step 4/5 (`eject --all` Baseline) **PASS 100%**

- **`DeviceProbe.app/`** (`/var/containers/Bundle/Application/590D7936-D263-4072-B1C4-8991D66C81FE/DeviceProbe.app`):
  - Listing: `_CodeSignature`, `Frameworks`, `Info.plist`, `DeviceProbe` (`157,203` bytes)
  - `DeviceProbe` SHA-256: **`c3ab5dcda12de81e47d555a8523adf71a449d3f083cf1f847af9f316f2539c65`** (**100% exact match to original unpatched binary**)
  - `DeviceProbe.troll-fools.bak`: **NOT PRESENT** (restored & removed)
  - `.fakeinjector.manifest`: **NOT PRESENT**
  - `Frameworks/`: **`[]`** (0 files — `XoaInfo.dylib`, `WebKitUAHook.dylib`, `CydiaSubstrate.framework` all cleanly removed)
- **`/var/mobile/Media/fakeinjector_last.log`:** `404 Not Found` (SE 2 still has the earlier pre-round-6 `FakeInfoWK` installed; round 7 IPA is staged at `/var/mobile/Media/FakeInfo_WebKit.ipa` ready to install over via TrollStore).

## 3. `fakeinjector_last.log` (Full Untruncated — Captured via WebDAV)

```text
[FakeInjector] Target Mach-O: /private/var/containers/Bundle/Application/590D7936-D263-4072-B1C4-8991D66C81FE/DeviceProbe.app/DeviceProbe (cryptid=0, teamID=T8ALTGMVXN, need_substrate=1)
[FakeInjector] Step 5: backup /private/var/containers/Bundle/Application/590D7936-D263-4072-B1C4-8991D66C81FE/DeviceProbe.app/DeviceProbe.troll-fools.bak
[FakeInjector] Step 5: backup done
[FakeInjector] Step 6: mkdir /private/var/containers/Bundle/Application/590D7936-D263-4072-B1C4-8991D66C81FE/DeviceProbe.app/Frameworks
[FakeInjector] Step 6: mkdir done
[FakeInjector] Step 6: copy plugin -> /private/var/containers/Bundle/Application/590D7936-D263-4072-B1C4-8991D66C81FE/DeviceProbe.app/Frameworks/XoaInfo.dylib
[FakeInjector] Step 6: copy plugin done
[FakeInjector] Step 6: copy substrate -> /private/var/containers/Bundle/Application/590D7936-D263-4072-B1C4-8991D66C81FE/DeviceProbe.app/Frameworks/CydiaSubstrate.framework
[FakeInjector] Step 6: copy substrate done
[FakeInjector] Step 7: patch rpath
[FakeInjector] install_name_tool -add_rpath failed (rc=1): install_name_tool: fatal error: file not in an order that can be processed (link edit information does not fill the __LINKEDIT segment): /private/var/containers/Bundle/Application/590D7936-D263-4072-B1C4-8991D66C81FE/DeviceProbe.app/DeviceProbe

[FakeInjector] Inject failed, rolling back changes for com.local.deviceprobe
```

### Root-Cause Analysis
- **Steps 1–6:** All succeeded (`select_target_macho`, `backup`, `mkdir Frameworks`, `copy XoaInfo.dylib`, `copy CydiaSubstrate.framework`).
- **Exact failure (Step 7):** `install_name_tool -add_rpath @executable_path/Frameworks <DeviceProbe>` exited `rc=1` with:
  `fatal error: file not in an order that can be processed (link edit information does not fill the __LINKEDIT segment)`.
- **Why:** TrollStore's ChOma CoreTrust signature pads `__LINKEDIT` in a way Apple's `install_name_tool` rejects. `XoaInfocmd` avoids this by calling `cmdPseudoSign` (`ldid -e` + `ldid -S[<ent>]`) **before** `install_name_tool` (which normalizes `LC_CODE_SIGNATURE` to fill `__LINKEDIT`).
- **Fix (Round 8, commit `748119a`):** Extracted `fi_ldid_pseudosign()` in `core_engine/fakeinjector/inject.c` and invoked it right before `install_name_tool -add_rpath` (Step 7, preserving target entitlements) and `install_name_tool -change` (Step 2).

## 4. Next Action on SE 2 (Round 8 IPA)

1. Install `/var/mobile/Media/FakeInfo_WebKit.ipa` (round 8) via TrollStore.
2. Open **FakeInfo WK -> Chọn App Reset -> tick `DeviceProbe` -> Lưu**.
3. Verify `DeviceProbe.app/` (`Frameworks/`, `.fakeinjector.manifest`, `DeviceProbe.troll-fools.bak`) + launch `DeviceProbe`.
