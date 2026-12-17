#!/usr/bin/env python3
"""
Read-only WebDAV Disk Log Verifier for TikTok (com.ss.iphone.ugc.Ame)
Evaluates 7 disk criteria covering P1-P7 on 8fbeaf8-hardened via http://192.168.1.3:11111.
"""
import argparse
import email.utils
import json
import os
import plistlib
import re
import sqlite3
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

EXPECTED_GPU_BY_MODEL = {
    "iPhone12,8": "Apple A13 GPU",
    "iPhone13,": "Apple A14 GPU",
    "iPhone14,": "Apple A15 GPU",
    "iPhone15,": "Apple A16 GPU",
    "iPhone16,": "Apple A17 Pro GPU",
    "iPhone17,1": "Apple A18 Pro GPU",
    "iPhone17,2": "Apple A18 Pro GPU",
    "iPhone17,": "Apple A18 GPU",
}


def webdav_request(base_url, rel_path, method="GET", headers=None, timeout=15):
    url = base_url.rstrip("/") + "/" + urllib.parse.quote(rel_path.lstrip("/"), safe="/")
    req = urllib.request.Request(url, method=method, headers=headers or {})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, resp.read()


def find_latest_tiktok_data_container(base_url, target_bid="com.ss.iphone.ugc.Ame"):
    roots = [
        "/private/var/mobile/Containers/Data/Application",
        "/var/mobile/Containers/Data/Application",
    ]
    for root in roots:
        try:
            _, xml_bytes = webdav_request(base_url, root + "/", method="PROPFIND", headers={"Depth": "1"})
        except Exception:
            continue
        tree = ET.fromstring(xml_bytes)
        candidates = []
        for resp in tree.findall(".//{DAV:}response"):
            href_el = resp.find("{DAV:}href")
            lm_el = resp.find(".//{DAV:}getlastmodified")
            if href_el is None or not href_el.text:
                continue
            href = urllib.parse.unquote(href_el.text).rstrip("/")
            uuid_part = href.split("/")[-1]
            if len(uuid_part) != 36 or uuid_part.count("-") != 4:
                continue
            ts = 0.0
            if lm_el is not None and lm_el.text:
                try:
                    ts = email.utils.parsedate_to_datetime(lm_el.text).timestamp()
                except Exception:
                    ts = 0.0
            candidates.append((ts, f"{root}/{uuid_part}"))
        candidates.sort(reverse=True)
        matches = []
        for ts, cpath in candidates:
            try:
                _, meta_raw = webdav_request(base_url, f"{cpath}/.com.apple.mobile_container_manager.metadata.plist")
                meta = plistlib.loads(meta_raw)
                if meta.get("MCMMetadataIdentifier") == target_bid:
                    matches.append((ts, cpath))
            except Exception:
                continue
        if matches:
            matches.sort(reverse=True)
            return matches[0][1]
    return None


def download_optional(base_url, remote_path, local_path):
    try:
        _, data = webdav_request(base_url, remote_path)
        os.makedirs(os.path.dirname(local_path), exist_ok=True)
        with open(local_path, "wb") as f:
            f.write(data)
        return data
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return None
        return None
    except Exception:
        return None


def expected_gpu_for_model(model_str):
    if not model_str:
        return "Apple A15 GPU"
    for pfx, gpu in EXPECTED_GPU_BY_MODEL.items():
        if model_str == pfx or model_str.startswith(pfx):
            return gpu
    return "Apple A15 GPU"


def verify_container(base_url, container_override=None):
    cpath = container_override or find_latest_tiktok_data_container(base_url)
    if not cpath:
        print("[ERROR] Could not locate com.ss.iphone.ugc.Ame Data Container via WebDAV.")
        return 2

    print(f"[INFO] TikTok Data Container: {cpath}")
    results = []

    with tempfile.TemporaryDirectory(prefix="tt_verify_") as tmp:
        cfg_raw = download_optional(
            base_url,
            f"{cpath}/Library/Caches/.cdscfg/com.ienthach.XoaInfoConfig.plist",
            os.path.join(tmp, "cfg.plist"),
        )
        cfg = plistlib.loads(cfg_raw) if cfg_raw else {}
        fake_model = str(cfg.get("fakeModel", "iPhone14,6"))
        fake_mem_gb = int(cfg.get("fakeMemorySize", 4) or 4)
        exp_gpu = expected_gpu_for_model(fake_model)
        exp_mem_bucket = str(fake_mem_gb * 1024)

        # 1. Ame.plist -> GPU vendor & device_type
        ame_raw = download_optional(
            base_url,
            f"{cpath}/Library/Preferences/com.ss.iphone.ugc.Ame.plist",
            os.path.join(tmp, "Ame.plist"),
        )
        ame = plistlib.loads(ame_raw) if ame_raw else {}
        gpu_info = ame.get("bytebench_gpu_info") or {}
        if isinstance(gpu_info, str):
            try:
                gpu_info = json.loads(gpu_info)
            except Exception:
                gpu_info = {}
        gpu_vendor = str(gpu_info.get("gpu_vendor", "(not_written_yet)"))
        pns_region = str(ame.get("PNSAppStoreRegion", ""))
        c1_ok = (gpu_vendor == exp_gpu)
        results.append(("1. P2 Ame.plist GPU Vendor", "PASS" if c1_ok else "FAIL",
                        f"gpu_vendor={gpu_vendor!r} (expected {exp_gpu!r}), region={pns_region!r}"))

        # Pull heimdallr.db + -wal + -shm together so SQLite merges uncheckpointed WAL frames
        hmd_db = os.path.join(tmp, "heimdallr.db")
        has_hmd = download_optional(base_url, f"{cpath}/Library/Heimdallr/heimdallr.db", hmd_db) is not None
        download_optional(base_url, f"{cpath}/Library/Heimdallr/heimdallr.db-wal", hmd_db + "-wal")
        download_optional(base_url, f"{cpath}/Library/Heimdallr/heimdallr.db-shm", hmd_db + "-shm")

        tot_mem, avail_mem, mem_bucket = 0.0, 0.0, "(none)"
        free_disk_mb = None
        vpn_flags = []
        if has_hmd:
            conn = sqlite3.connect(hmd_db)
            cur = conn.cursor()
            try:
                cur.execute("SELECT totalMemory, availableMemory, filters FROM HMDMemoryMonitorRecord ORDER BY rowid DESC LIMIT 1")
                row = cur.fetchone()
                if row:
                    tot_mem = float(row[0] or 0)
                    avail_mem = float(row[1] or 0)
                    flt = row[2]
                    if isinstance(flt, bytes):
                        flt = flt.decode("utf-8", "ignore")
                    m = re.search(r'"device_physical_memory"\s*:\s*"?(\d+)"?', str(flt))
                    if m:
                        mem_bucket = m.group(1)
            except Exception:
                pass
            try:
                cur.execute("SELECT freeDisk FROM HMDApplicationSession ORDER BY rowid DESC LIMIT 1")
                row = cur.fetchone()
                if row and row[0] is not None:
                    free_disk_mb = float(row[0])
            except Exception:
                pass
            try:
                cur.execute("SELECT Data FROM TTServiceEvent WHERE log_type='ws_all' ORDER BY rowid DESC LIMIT 20")
                for (blob,) in cur.fetchall():
                    txt = blob.decode("utf-8", "ignore") if isinstance(blob, bytes) else str(blob)
                    for m in re.finditer(r'"is_vpn_on"\s*:\s*(true|false|1|0)', txt, re.I):
                        vpn_flags.append(m.group(1).lower() in ("true", "1"))
            except Exception:
                pass
            conn.close()

        # 2. P3 RAM Carveout & Bucket
        raw_ceil = fake_mem_gb * (1024 ** 3)
        c2_ok = (mem_bucket == exp_mem_bucket and 0 < int(tot_mem) < raw_ceil and (int(tot_mem) % 16384 == 0))
        results.append(("2. P3 Heimdallr RAM Bucket", "PASS" if c2_ok else "FAIL",
                        f"totalMemory={int(tot_mem)} (align16k={int(tot_mem)%16384==0}), bucket={mem_bucket!r} (exp {exp_mem_bucket!r})"))

        # 3. P3 Available Memory & MMKV eventV3
        ev3_raw = download_optional(base_url, f"{cpath}/Documents/mmkv/eventV3", os.path.join(tmp, "eventV3")) or b""
        ev3_matches = [int(x) for x in re.findall(rb'"free_physical_memory"\s*:\s*(\d+)', ev3_raw)]
        ev3_last = ev3_matches[-1] if ev3_matches else None
        avail_mb = avail_mem / (1024 * 1024) if avail_mem else 0.0
        c3_ok = (avail_mb >= 1800.0) or (ev3_last is not None and ev3_last >= 1800)
        results.append(("3. P3 Available/Jetsam Mem", "PASS" if c3_ok else "FAIL",
                        f"HMD.availableMemory={avail_mb:.1f} MB, eventV3.free_physical_memory={ev3_last}"))

        # 4. P4 Disk Free & tracker_v3.sqlite
        trk_db = os.path.join(tmp, "tracker_v3.sqlite")
        download_optional(base_url, f"{cpath}/Library/tracker_v3.sqlite", trk_db)
        trk_wal = download_optional(base_url, f"{cpath}/Library/tracker_v3.sqlite-wal", trk_db + "-wal") or b""
        download_optional(base_url, f"{cpath}/Library/tracker_v3.sqlite-shm", trk_db + "-shm")
        trk_blob = (open(trk_db, "rb").read() if os.path.exists(trk_db) else b"") + trk_wal
        st_tot = re.findall(rb'"storage_total_internal_size"\s*:\s*(\d+)', trk_blob)
        st_avl = re.findall(rb'"storage_available_internal_size"\s*:\s*(\d+)', trk_blob)
        tot_v = int(st_tot[-1]) if st_tot else None
        avl_v = int(st_avl[-1]) if st_avl else None
        not_static_se2 = (free_disk_mb is not None and abs(free_disk_mb - 33033.9) > 150.0)
        c4_ok = not_static_se2 or (avl_v is not None and abs((avl_v / (1024 * 1024)) - 33033.9) > 150.0)
        results.append(("4. P4 Virtual Disk Capacity", "PASS" if c4_ok else "FAIL",
                        f"HMD.freeDisk={free_disk_mb} MB, TEA.total={tot_v}, TEA.avail={avl_v}"))

        # 5. P7 VPN Tunnel Flag
        c5_ok = (len(vpn_flags) == 0) or (not any(vpn_flags))
        results.append(("5. P7 ws_all is_vpn_on", "PASS" if c5_ok else "FAIL",
                        f"samples={len(vpn_flags)}, any_vpn_true={any(vpn_flags) if vpn_flags else False}"))

        # 6. Heimdallr / MSSDK is_env_abnormal
        hmd_ud_raw = download_optional(
            base_url,
            f"{cpath}/Library/Preferences/apm.Heimdallr.userdefaults.plist",
            os.path.join(tmp, "hmd_ud.plist"),
        )
        hmd_ud = plistlib.loads(hmd_ud_raw) if hmd_ud_raw else {}
        env_flags = {}
        for k, v in hmd_ud.items():
            if k.startswith("HMDSDKConfigHeaderInfo_") and isinstance(v, dict) and "is_env_abnormal" in v:
                env_flags[k.split("_")[-1]] = str(v["is_env_abnormal"])
        bad_env = {k: v for k, v in env_flags.items() if v != "0"}
        c6_ok = (len(env_flags) > 0 and len(bad_env) == 0)
        results.append(("6. Heimdallr is_env_abnormal", "PASS" if c6_ok else "FAIL",
                        f"modules_checked={len(env_flags)}, abnormal={bad_env}"))

        # 7. MetricKit appImagesTextSegmentInfo.plist
        img_raw = download_optional(
            base_url,
            f"{cpath}/Library/Heimdallr/MetricKit/appImagesTextSegmentInfo.plist",
            os.path.join(tmp, "images.plist"),
        )
        img_plist = plistlib.loads(img_raw) if img_raw else {}
        if isinstance(img_plist, dict) and isinstance(img_plist.get("images"), list):
            images = img_plist["images"]
            names = [str(it.get("binaryName") or it.get("name") or "") for it in images if isinstance(it, dict)]
        elif isinstance(img_plist, dict):
            images = list(img_plist.values())
            names = [
                str((v.get("binaryName") or v.get("name") or k) if isinstance(v, dict) else k)
                for k, v in img_plist.items()
            ]
        elif isinstance(img_plist, list):
            images = img_plist
            names = [str(it.get("binaryName") or it.get("name") or "") for it in images if isinstance(it, dict)]
        else:
            images, names = [], []
        leaked = [n for n in names if any(tok in n for tok in ("CoreDeviceSupport", "XoaInfo", "Substrate", "WebKitUAHook"))]
        tt_dups = sum(1 for n in names if n == "TikTok" or n.endswith("/TikTok"))
        c7_ok = (len(images) == 17 and len(leaked) == 0 and tt_dups <= 1)
        results.append(("7. MetricKit Loaded Images", "PASS" if c7_ok else "FAIL",
                        f"count={len(images)} (exp 17), TikTok_entries={tt_dups}, leaked={leaked}"))

    print("\n" + "=" * 96)
    print(f"{'CRITERION':<30} | {'STATUS':<6} | EVIDENCE")
    print("-" * 96)
    all_pass = True
    for name, st, ev in results:
        if st != "PASS":
            all_pass = False
        print(f"{name:<30} | {st:<6} | {ev}")
    print("=" * 96)
    print(f"OVERALL DISK VERIFICATION: {'PASS (7/7)' if all_pass else 'CHECK REQUIRED'}")
    return 0 if all_pass else 1


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description="Verify 6 leaks on TikTok disk logs via WebDAV")
    ap.add_argument("--url", default="http://192.168.1.3:11111", help="WebDAV base URL on iPhone SE 2")
    ap.add_argument("--container", default=None, help="Optional explicit Data Container path")
    args = ap.parse_args()
    sys.exit(verify_container(args.url, args.container))
