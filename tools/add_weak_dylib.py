#!/usr/bin/env python3
"""Add LC_LOAD_WEAK_DYLIB to a 64-bit little-endian Mach-O binary safely in-place."""
import struct
import sys

LC_LOAD_WEAK_DYLIB = 0x80000018

def add_weak_dylib(bin_path: str, dylib_install_name: str) -> None:
    data = bytearray(open(bin_path, "rb").read())
    magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, reserved = struct.unpack_from("<8I", data, 0)
    if magic != 0xFEEDFACF:
        raise SystemExit(f"Not 64-bit LE Mach-O: 0x{magic:08x}")

    off = 32
    first_sect_off = len(data)
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<2I", data, off)
        if cmd in (0xC, 0x18, LC_LOAD_WEAK_DYLIB, 0x8000001F):
            s = data[off + 24 : off + cmdsize].split(b"\0")[0].decode("utf-8", "ignore")
            if s == dylib_install_name:
                print(f"[=] Already present: {dylib_install_name}")
                return
        elif cmd == 0x19:  # LC_SEGMENT_64
            nsects = struct.unpack_from("<I", data, off + 64)[0]
            soff = off + 72
            for _ in range(nsects):
                foff = struct.unpack_from("<I", data, soff + 48)[0]
                if 0 < foff < first_sect_off:
                    first_sect_off = foff
                soff += 80
        off += cmdsize

    name_bytes = dylib_install_name.encode("utf-8") + b"\0"
    cmd_size = (24 + len(name_bytes) + 7) & ~7
    header_end = 32 + sizeofcmds
    if header_end + cmd_size > first_sect_off:
        raise SystemExit(f"Insufficient Mach-O header padding: need {cmd_size}, have {first_sect_off - header_end}")

    # dylib_command: cmd(4), cmdsize(4), name_offset(4)=24, timestamp(4)=2, current_version(4)=0x10000, compat_version(4)=0x10000
    entry = struct.pack("<6I", LC_LOAD_WEAK_DYLIB, cmd_size, 24, 2, 0x00010000, 0x00010000) + name_bytes
    entry = entry.ljust(cmd_size, b"\0")
    data[header_end : header_end + cmd_size] = entry

    struct.pack_into("<II", data, 16, ncmds + 1, sizeofcmds + cmd_size)
    with open(bin_path, "wb") as f:
        f.write(data)
    print(f"[+] Added LC_LOAD_WEAK_DYLIB {dylib_install_name} ({cmd_size}B) -> ncmds={ncmds+1}")

if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Usage: add_weak_dylib.py <macho_bin> <@loader_path/Foo.dylib>")
    add_weak_dylib(sys.argv[1], sys.argv[2])
