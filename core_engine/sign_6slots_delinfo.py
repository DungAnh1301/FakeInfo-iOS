import struct
import hashlib
import os

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
INFO_PLIST_PATH = os.path.join(os.path.dirname(BASE_DIR), "resources", "Info_FakeInfo.plist")
EMPTY_REQ_BLOB = struct.pack(">III", 0xfade0c01, 12, 0)

def make_cd(code_bytes, ident, hash_type, version, page_size_log2=14):
    page_size = 1 << page_size_log2 # 16384 bytes
    ncode = (len(code_bytes) + page_size - 1) // page_size
    nspecial = 7
    hash_size = 20 if hash_type == 1 else 32
    
    req_blob = EMPTY_REQ_BLOB
    with open(os.path.join(BASE_DIR, "blob_slot5_xml.bin"), "rb") as f:
        xml_blob = f.read()
    with open(os.path.join(BASE_DIR, "blob_slot7_der.bin"), "rb") as f:
        der_blob = f.read()
    with open(INFO_PLIST_PATH, "rb") as f:
        info_plist_bytes = f.read()

    def do_hash(data):
        return hashlib.sha1(data).digest() if hash_type == 1 else hashlib.sha256(data).digest()

    special_hashes = [b'\x00' * hash_size] * nspecial
    special_hashes[1 - 1] = do_hash(info_plist_bytes)
    special_hashes[2 - 1] = do_hash(req_blob)
    special_hashes[5 - 1] = do_hash(xml_blob)
    special_hashes[7 - 1] = do_hash(der_blob)

    code_hashes = []
    for i in range(ncode):
        chunk = code_bytes[i * page_size : (i + 1) * page_size]
        code_hashes.append(do_hash(chunk))

    ident_bytes = ident.encode('utf-8') + b'\x00'
    ident_offset = 88 # 88 bytes header
    
    pad_ident = (4 - (len(ident_bytes) % 4)) % 4
    ident_padded = ident_bytes + b'\x00' * pad_ident
    
    hash_offset = ident_offset + len(ident_padded) + nspecial * hash_size
    total_cd_len = hash_offset + ncode * hash_size

    cd_header = bytearray(88)
    struct.pack_into(">IIIIIIIIIBBBBI", cd_header, 0,
                     0xfade0c02, total_cd_len, version, 0x2,
                     hash_offset, ident_offset, nspecial, ncode, len(code_bytes),
                     hash_size, hash_type, 0, page_size_log2, 0)
    struct.pack_into(">IIIIQQQ", cd_header, 44,
                     0, 0, 0, 0,
                     0, len(code_bytes), 0x1)

    cd_blob = bytearray(cd_header)
    cd_blob.extend(ident_padded)

    for s in range(nspecial, 0, -1):
        cd_blob.extend(special_hashes[s - 1])

    for ch in code_hashes:
        cd_blob.extend(ch)

    return bytes(cd_blob)

def sign_delinfo_full_6_slots(src_bin, dst_bin, ident="com.ienthach.delinfo"):
    with open(src_bin, "rb") as f:
        data = bytearray(f.read())

    magic, cputype, cpusubtype, filetype, ncmds, sizeofcmds, flags, reserved = struct.unpack("<IIIIIIII", data[:32])
    offset = 32
    cs_offset = -1
    code_limit = len(data)

    for i in range(ncmds):
        cmd, cmdsize = struct.unpack("<II", data[offset:offset+8])
        if cmd == 0x1d: # LC_CODE_SIGNATURE
            cs_offset = offset
            dataoff, datasize = struct.unpack("<II", data[offset+8:offset+16])
            code_limit = dataoff
            break
        offset += cmdsize

    code_bytes = data[:code_limit]
    pad_code = (16 - (len(code_bytes) % 16)) % 16
    code_bytes += b'\x00' * pad_code

    cd_sha1 = make_cd(code_bytes, ident, hash_type=1, version=0x20400, page_size_log2=14)

    req_blob = EMPTY_REQ_BLOB
    with open(os.path.join(BASE_DIR, "blob_slot5_xml.bin"), "rb") as f:
        xml_blob = f.read()
    with open(os.path.join(BASE_DIR, "blob_slot7_der.bin"), "rb") as f:
        der_blob = f.read()

    cd_sha256 = make_cd(code_bytes, ident, hash_type=2, version=0x20400, page_size_log2=14)

    sb_magic = 0xfade0cc0
    sb_count = 5
    header_size = 12 + sb_count * 8

    off_0 = header_size
    off_2 = off_0 + len(cd_sha1)
    off_5 = off_2 + len(req_blob)
    off_7 = off_5 + len(xml_blob)
    off_1000 = off_7 + len(der_blob)
    total_sb_len = off_1000 + len(cd_sha256)

    sb_header = struct.pack(">III", sb_magic, total_sb_len, sb_count)
    indices = (struct.pack(">II", 0x0, off_0) +
               struct.pack(">II", 0x2, off_2) +
               struct.pack(">II", 0x5, off_5) +
               struct.pack(">II", 0x7, off_7) +
               struct.pack(">II", 0x1000, off_1000))

    superblob = sb_header + indices + cd_sha1 + req_blob + xml_blob + der_blob + cd_sha256
    pad_sb = (16 - (len(superblob) % 16)) % 16
    superblob += b'\x00' * pad_sb

    new_data = code_bytes + superblob
    new_dataoff = len(code_bytes)
    new_datasize = len(superblob)

    if cs_offset >= 0:
        struct.pack_into("<II", new_data, cs_offset + 8, new_dataoff, new_datasize)
    else:
        raise RuntimeError("Missing LC_CODE_SIGNATURE")

    with open(dst_bin, "wb") as f:
        f.write(new_data)

    print(f"Signed {dst_bin} with FULL 6 SLOTS (total: {len(new_data)} bytes)")

if __name__ == "__main__":
    src = r"e:\XoaInfo\delinfo\DelInfo_raw"
    dst = r"e:\XoaInfo\delinfo\package_universal\Payload\DelInfo.app\DelInfo"
    sign_delinfo_full_6_slots(src, dst)
