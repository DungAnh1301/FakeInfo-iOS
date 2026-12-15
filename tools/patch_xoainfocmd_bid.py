#!/usr/bin/env python3
"""Extract embedded entitlements, strip LC_CODE_SIGNATURE, and patch Bundle ID in XoaInfocmd."""
import re
import struct
import sys

LC_SEGMENT_64 = 0x19
LC_CODE_SIGNATURE = 0x1D
OLD_BID = b"com.ienthach.XoaInfo"

def patch_xoainfocmd(bin_path: str, new_bid_str: str, ent_out_path: str) -> None:
    new_bid = new_bid_str.encode("ascii")
    if len(new_bid) == 0 or len(new_bid) > len(OLD_BID):
        raise SystemExit(f"New bundle ID must be 1..{len(OLD_BID)} ASCII chars, got {len(new_bid)}")

    data = bytearray(open(bin_path, "rb").read())
    magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, reserved = struct.unpack_from("<8I", data, 0)
    if magic != 0xFEEDFACF:
        raise SystemExit(f"Not 64-bit LE Mach-O: 0x{magic:08x}")

    # 1. Extract embedded entitlements plist before stripping signature
    ent_xml = None
    for m in re.finditer(rb"<\?xml.*?<!DOCTYPE plist.*?</plist>", data, re.S):
        blob = m.group(0)
        if b"com.apple." in blob:
            ent_xml = blob
            break
    if not ent_xml:
        raise SystemExit("Embedded entitlements plist not found in XoaInfocmd")
    with open(ent_out_path, "wb") as ef:
        ef.write(ent_xml)
    print(f"[+] Extracted entitlements ({len(ent_xml)}B) -> {ent_out_path}")

    # 2. Strip old LC_CODE_SIGNATURE
    off = 32
    codesig_pos = None
    codesig_cmdsize = 0
    codesig_dataoff = 0
    linkedit_pos = None
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<2I", data, off)
        if cmd == LC_SEGMENT_64:
            segname = data[off + 8 : off + 24].split(b"\0")[0].decode("utf-8", "ignore")
            if segname == "__LINKEDIT":
                linkedit_pos = off
        elif cmd == LC_CODE_SIGNATURE:
            codesig_pos = off
            codesig_cmdsize = cmdsize
            codesig_dataoff, _ = struct.unpack_from("<2I", data, off + 8)
        off += cmdsize

    if codesig_pos is not None:
        header_end = 32 + sizeofcmds
        tail = bytes(data[codesig_pos + codesig_cmdsize : header_end])
        data[codesig_pos : codesig_pos + len(tail)] = tail
        data[codesig_pos + len(tail) : header_end] = b"\0" * codesig_cmdsize
        ncmds -= 1
        sizeofcmds -= codesig_cmdsize
        if linkedit_pos is not None and 0 < codesig_dataoff <= len(data):
            if linkedit_pos > codesig_pos:
                linkedit_pos -= codesig_cmdsize
            le_fileoff = struct.unpack_from("<Q", data, linkedit_pos + 40)[0]
            new_filesize = codesig_dataoff - le_fileoff
            new_vmsize = (new_filesize + 0x3FFF) & ~0x3FFF
            struct.pack_into("<Q", data, linkedit_pos + 32, new_vmsize)
            struct.pack_into("<Q", data, linkedit_pos + 48, new_filesize)
            del data[codesig_dataoff:]
        struct.pack_into("<II", data, 16, ncmds, sizeofcmds)
        print(f"[+] Stripped old LC_CODE_SIGNATURE (truncated to {len(data)}B)")

    # 3. Patch OLD_BID\0 -> new_bid + NUL padding
    needle = OLD_BID + b"\x00"
    replacement = new_bid + b"\x00" * (len(needle) - len(new_bid))
    count = 0
    pos = 0
    while True:
        idx = data.find(needle, pos)
        if idx == -1:
            break
        data[idx : idx + len(needle)] = replacement
        print(f"[+] Patched {OLD_BID.decode()} -> {new_bid_str} at 0x{idx:x}")
        count += 1
        pos = idx + len(needle)

    if count == 0:
        raise SystemExit("Target bundle ID string not found in XoaInfocmd!")

    with open(bin_path, "wb") as f:
        f.write(data)
    print(f"[+] Saved patched XoaInfocmd ({count} replacement(s))")

if __name__ == "__main__":
    if len(sys.argv) != 4:
        raise SystemExit("Usage: patch_xoainfocmd_bid.py <XoaInfocmd> <new_bundle_id> <entitlements_out.plist>")
    patch_xoainfocmd(sys.argv[1], sys.argv[2], sys.argv[3])
