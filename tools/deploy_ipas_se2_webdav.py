#!/usr/bin/env python3
"""
Automated SE 2 WebDAV Deployer for FakeInfo_WebKit.ipa & DeviceProbe.tipa
Fixed target directory on SE 2: /var/mobile/Media/DelInfo/ (/private/var/mobile/Media/DelInfo/)

Standing rules enforced automatically on every run:
1. Delete /private/var/mobile/Media/DelInfo/DeviceProbe/original_latest.json and original_*.json
   (preserving fake_latest.json / fake_*.json if present).
2. Delete old FakeInfo_WebKit*.ipa and DeviceProbe*.(tipa|ipa) in /private/var/mobile/Media/DelInfo/
   and stray copies in /private/var/mobile/Media/.
3. Never touch fakeinfo_reset.log, /private/var/mobile/Media/XoaInfo/ (RRS), or .bak backups.
4. Download latest assets from GitHub Releases (webkit-hardened & probe), verify SHA-256,
   PUT into /private/var/mobile/Media/DelInfo/, and GET back from SE 2 to verify post-upload SHA-256.
"""
import argparse
import fnmatch
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

FIXED_DELINFO_DIR = "/private/var/mobile/Media/DelInfo"
FIXED_PROBE_DIR   = "/private/var/mobile/Media/DelInfo/DeviceProbe"
MEDIA_ROOT_DIR    = "/private/var/mobile/Media"


def propfind_dir(base_url, folder):
    url = base_url.rstrip("/") + "/" + folder.strip("/") + "/"
    req = urllib.request.Request(url, method="PROPFIND", headers={"Depth": "1"})
    xml_bytes = urllib.request.urlopen(req, timeout=15).read()
    tree = ET.fromstring(xml_bytes)
    entries = []
    norm_self = "/" + folder.strip("/")
    for resp in tree.findall(".//{DAV:}response"):
        raw_href = urllib.parse.unquote(resp.findtext("{DAV:}href") or "")
        is_dir = raw_href.endswith("/") or (resp.find(".//{DAV:}collection") is not None)
        clean = raw_href.rstrip("/")
        if clean == norm_self:
            continue
        name = clean.split("/")[-1]
        sz = resp.findtext(".//{DAV:}getcontentlength") or "0"
        lm = resp.findtext(".//{DAV:}getlastmodified") or ""
        entries.append({
            "name": name,
            "path": clean + ("/" if is_dir else ""),
            "is_dir": is_dir,
            "size": int(sz) if sz.isdigit() else 0,
            "mtime": lm,
        })
    return entries


def webdav_delete(base_url, remote_path):
    url = base_url.rstrip("/") + "/" + urllib.parse.quote(remote_path.lstrip("/"), safe="/")
    pre_sha = None
    if remote_path.lower().endswith((".ipa", ".tipa")):
        try:
            raw = urllib.request.urlopen(url, timeout=30).read()
            pre_sha = hashlib.sha256(raw).hexdigest()
        except Exception:
            pre_sha = None
    req = urllib.request.Request(url, method="DELETE")
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            del_code = r.status
    except urllib.error.HTTPError as e:
        return {"path": remote_path, "deleted": False, "http_status": e.code, "error": str(e), "pre_sha256": pre_sha}

    post_code = None
    try:
        urllib.request.urlopen(url, timeout=10).read(16)
        post_code = 200
    except urllib.error.HTTPError as e:
        post_code = e.code
    return {
        "path": remote_path,
        "deleted": (post_code == 404),
        "http_status": del_code,
        "post_check_status": post_code,
        "pre_sha256": pre_sha,
    }


def resolve_release_asset(repo, tag, asset_name):
    out = subprocess.check_output(
        ["gh", "release", "view", tag, "--repo", repo, "--json", "assets"],
        encoding="utf-8",
    )
    assets = json.loads(out).get("assets", [])
    for a in assets:
        if a.get("name") == asset_name:
            digest = str(a.get("digest") or "")
            exp_sha = digest.split("sha256:")[-1] if "sha256:" in digest else ""
            return a["url"], int(a["size"]), exp_sha
    raise RuntimeError(f"Asset {asset_name} not found in release {tag}")


def download_and_verify(url, dst_path, expected_sha):
    subprocess.check_call(["curl.exe", "-fsSL", "-o", dst_path, url])
    raw = open(dst_path, "rb").read()
    sha = hashlib.sha256(raw).hexdigest()
    if expected_sha and sha.lower() != expected_sha.lower():
        raise RuntimeError(f"Local SHA-256 mismatch for {dst_path}: got {sha}, expected {expected_sha}")
    return raw, sha


def webdav_put_and_verify(base_url, remote_path, payload, expected_sha):
    url = base_url.rstrip("/") + "/" + urllib.parse.quote(remote_path.lstrip("/"), safe="/")
    req = urllib.request.Request(
        url,
        data=payload,
        method="PUT",
        headers={"Content-Type": "application/octet-stream", "Content-Length": str(len(payload))},
    )
    with urllib.request.urlopen(req, timeout=90) as r:
        put_status = r.status
    readback = urllib.request.urlopen(url, timeout=90).read()
    rb_sha = hashlib.sha256(readback).hexdigest()
    if len(readback) != len(payload) or rb_sha.lower() != expected_sha.lower():
        raise RuntimeError(
            f"Post-upload verification failed for {remote_path}: "
            f"size={len(readback)}/{len(payload)}, sha={rb_sha}/{expected_sha}"
        )
    return {"path": remote_path, "size": len(readback), "put_status": put_status, "post_sha256": rb_sha}


def main():
    ap = argparse.ArgumentParser(description="Clean old baselines/IPAs & deploy latest IPAs to SE 2 /var/mobile/Media/DelInfo/")
    ap.add_argument("--url", default="http://192.168.1.3:11111", help="SE 2 Filza WebDAV URL")
    ap.add_argument("--repo", default="DungAnh1301/FakeInfo-iOS", help="GitHub repo")
    ap.add_argument("--ipa-tag", default="webkit-hardened", help="Release tag for FakeInfo_WebKit.ipa")
    ap.add_argument("--probe-tag", default="probe", help="Release tag for DeviceProbe.tipa")
    ap.add_argument("--ipa-sha", default="", help="Optional explicit expected SHA-256 for FakeInfo_WebKit.ipa")
    ap.add_argument("--probe-sha", default="", help="Optional explicit expected SHA-256 for DeviceProbe.tipa")
    args = ap.parse_args()

    deleted_records = []

    # 1a. Delete original_latest.json and original_*.json in /private/var/mobile/Media/DelInfo/DeviceProbe/
    try:
        probe_entries = propfind_dir(args.url, FIXED_PROBE_DIR)
    except urllib.error.HTTPError as e:
        probe_entries = [] if e.code == 404 else (_ for _ in ()).throw(e)

    for e in probe_entries:
        if e["is_dir"]:
            continue
        nm = e["name"]
        if nm == "original_latest.json" or fnmatch.fnmatch(nm, "original_*.json"):
            res = webdav_delete(args.url, e["path"])
            res["old_size"] = e["size"]
            res["old_mtime"] = e["mtime"]
            deleted_records.append(res)

    # 1b. Delete old FakeInfo_WebKit*.ipa & DeviceProbe*.(tipa|ipa) in DelInfo/ and stray copies in Media/
    for folder in (FIXED_DELINFO_DIR, MEDIA_ROOT_DIR):
        for e in propfind_dir(args.url, folder):
            if e["is_dir"]:
                continue
            low = e["name"].lower()
            if (fnmatch.fnmatch(low, "fakeinfo_webkit*.ipa") or
                fnmatch.fnmatch(low, "deviceprobe*.tipa") or
                fnmatch.fnmatch(low, "deviceprobe*.ipa")):
                res = webdav_delete(args.url, e["path"])
                res["old_size"] = e["size"]
                res["old_mtime"] = e["mtime"]
                deleted_records.append(res)

    # 2. Download & verify both new IPAs from GitHub Releases
    ipa_url, _, gh_ipa_sha = resolve_release_asset(args.repo, args.ipa_tag, "FakeInfo_WebKit.ipa")
    prb_url, _, gh_prb_sha = resolve_release_asset(args.repo, args.probe_tag, "DeviceProbe.tipa")
    exp_ipa_sha = args.ipa_sha or gh_ipa_sha
    exp_prb_sha = args.probe_sha or gh_prb_sha

    uploaded_records = []
    with tempfile.TemporaryDirectory(prefix="se2_deploy_") as tmp:
        ipa_local = os.path.join(tmp, "FakeInfo_WebKit.ipa")
        prb_local = os.path.join(tmp, "DeviceProbe.tipa")

        ipa_bytes, ipa_sha = download_and_verify(ipa_url, ipa_local, exp_ipa_sha)
        prb_bytes, prb_sha = download_and_verify(prb_url, prb_local, exp_prb_sha)

        # 3. PUT to /private/var/mobile/Media/DelInfo/ & GET back to verify SHA-256
        r1 = webdav_put_and_verify(args.url, f"{FIXED_DELINFO_DIR}/FakeInfo_WebKit.ipa", ipa_bytes, ipa_sha)
        r1["release_tag"] = args.ipa_tag
        uploaded_records.append(r1)

        r2 = webdav_put_and_verify(args.url, f"{FIXED_DELINFO_DIR}/DeviceProbe.tipa", prb_bytes, prb_sha)
        r2["release_tag"] = args.probe_tag
        uploaded_records.append(r2)

    # 4. Final inventory of DelInfo/, DeviceProbe/, and XoaInfo/
    final_delinfo = propfind_dir(args.url, FIXED_DELINFO_DIR)
    try:
        final_probe = propfind_dir(args.url, FIXED_PROBE_DIR)
    except Exception:
        final_probe = []
    try:
        final_rrs = propfind_dir(args.url, f"{MEDIA_ROOT_DIR}/XoaInfo")
    except Exception:
        final_rrs = []

    report = {
        "target_directory": FIXED_DELINFO_DIR,
        "deleted": deleted_records,
        "uploaded": uploaded_records,
        "final_delinfo_count": len(final_delinfo),
        "final_delinfo_entries": final_delinfo,
        "final_deviceprobe_entries": final_probe,
        "preserved_rrs_entry_count": len(final_rrs),
    }
    print(json.dumps(report, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
