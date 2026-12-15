#!/usr/bin/env python3
"""Strip old LC_CODE_SIGNATURE (if any) and add LC_LOAD_WEAK_DYLIB to a 64-bit LE Mach-O."""
import struct
import sys

LC_SEGMENT_64 = 0x19
LC_CODE_SIGNATURE = 0x1D
LC_LOAD_WEAK_DYLIB = 0x80000018

def add_weak_dylib(bin_path: str, dylib_install_name: str) -> None:
    data = bytearray(open(bin_path, "rb").read())
    magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, reserved = struct.unpack_from("<8I", data, 0)
    if magic != 0xFEEDFACF:
        raise SystemExit(f"Not 64-bit LE Mach-O: 0x{magic:08x}")

    # Pass 1: locate LC_CODE_SIGNATURE, __LINKEDIT, existing dylibs, and first section offset
    off = 32
    first_sect_off = len(data)
    codesig_pos = None
    codesig_cmdsize = 0
    codesig_dataoff = 0
    linkedit_pos = None
    already_present = False

    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<2I", data, off)
        if cmd in (0xC, 0x18, LC_LOAD_WEAK_DYLIB, 0x8000001F):
            s = data[off + 24 : off + cmdsize].split(b"\0")[0].decode("utf-8", "ignore")
            if s == dylib_install_name:
                already_present = True
        elif cmd == LC_SEGMENT_64:
            segname = data[off + 8 : off + 24].split(b"\0")[0].decode("utf-8", "ignore")
            if segname == "__LINKEDIT":
                linkedit_pos = off
            nsects = struct.unpack_from("<I", data, off + 64)[0]
            soff = off + 72
            for _ in range(nsects):
                foff = struct.unpack_from("<I", data, soff + 48)[0]
                if 0 < foff < first_sect_off:
                    first_sect_off = foff
                soff += 80
        elif cmd == LC_CODE_SIGNATURE:
            codesig_pos = off
            codesig_cmdsize = cmdsize
            codesig_dataoff, _ = struct.unpack_from("<2I", data, off + 8)
        off += cmdsize

    # Strip old LC_CODE_SIGNATURE so Apple codesign -f -s - can re-sign cleanly
    if codesig_pos is not None:
        header_end = 32 + sizeofcmds
        tail = bytes(data[codesig_pos + codesig_cmdsize : header_end])
        data[codesig_pos : codesig_pos + len(tail)] = tail
        data[codesig_pos + len(tail) : header_end] = b"\0" * codesig_cmdsize
        ncmds -= 1
        sizeofcmds -= codesig_cmdsize
        if linkedit_pos is not None and codesig_dataoff > 0 and codesig_dataoff <= len(data):
            if linkedit_pos > codesig_pos:
                linkedit_pos -= codesig_cmdsize
            le_fileoff = struct.unpack_from("<Q", data, linkedit_pos + 40)[0]
            new_filesize = codesig_dataoff - le_fileoff
            new_vmsize = (new_filesize + 0x3FFF) & ~0x3FFF
            struct.pack_into("<Q", data, linkedit_pos + 32, new_vmsize)
            struct.pack_into("<Q", data, linkedit_pos + 48, new_filesize)
            del data[codesig_dataoff:]
        print(f"[+] Stripped old LC_CODE_SIGNATURE (truncated to {len(data)}B)")

    if not already_present:
        name_bytes = dylib_install_name.encode("utf-8") + b"\0"
        cmd_size = (24 + len(name_bytes) + 7) & ~7
        header_end = 32 + sizeofcmds
        if header_end + cmd_size > first_sect_off:
            raise SystemExit(f"Insufficient Mach-O header padding: need {cmd_size}, have {first_sect_off - header_end}")
        entry = struct.pack("<6I", LC_LOAD_WEAK_DYLIB, cmd_size, 24, 2, 0x00010000, 0x00010000) + name_bytes
        entry = entry.ljust(cmd_size, b"\0")
        data[header_end : header_end + cmd_size] = entry
        ncmds += 1
        sizeofcmds += cmd_size
        print(f"[+] Added LC_LOAD_WEAK_DYLIB {dylib_install_name} ({cmd_size}B) -> ncmds={ncmds}")

    struct.pack_into("<II", data, 16, ncmds, sizeofcmds)
    with open(bin_path, "wb") as f:
        f.write(data)

if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Usage: add_weak_dylib.py <macho_bin> <@loader_path/Foo.dylib>")
    add_weak_dylib(sys.argv[1], sys.argv[2])
