#ifndef CORE_SAVE_RRS_H
#define CORE_SAVE_RRS_H

#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <dlfcn.h>
#include <unistd.h>
#include <time.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <dirent.h>
#include <zlib.h>

typedef void sqlite3;
typedef void sqlite3_stmt;

// ============================================================================
// 1. DYNAMIC ZLIB LOADER (/usr/lib/libz.dylib - Built into all iOS versions)
// ============================================================================
static struct {
    int ready;
    void *handle;
    gzFile (*p_gzopen)(const char *, const char *);
    int (*p_gzwrite)(gzFile, voidpc, unsigned);
    int (*p_gzread)(gzFile, voidp, unsigned);
    int (*p_gzclose)(gzFile);
    const char *(*p_zlibVersion)(void);
    int (*p_deflateInit2_)(z_streamp, int, int, int, int, int, const char *, int);
    int (*p_deflate)(z_streamp, int);
    int (*p_deflateEnd)(z_streamp);
    int (*p_inflateInit2_)(z_streamp, int, const char *, int);
    int (*p_inflate)(z_streamp, int);
    int (*p_inflateEnd)(z_streamp);
} g_rrs_z = {0};

static int init_rrs_zlib(void) {
    if (g_rrs_z.ready) return 1;
    g_rrs_z.handle = dlopen("/usr/lib/libz.dylib", RTLD_NOW);
    if (!g_rrs_z.handle) g_rrs_z.handle = dlopen("/usr/lib/libz.1.dylib", RTLD_NOW);
    if (!g_rrs_z.handle) return 0;

    g_rrs_z.p_gzopen        = (gzFile (*)(const char *, const char *))dlsym(g_rrs_z.handle, "gzopen");
    g_rrs_z.p_gzwrite       = (int (*)(gzFile, voidpc, unsigned))dlsym(g_rrs_z.handle, "gzwrite");
    g_rrs_z.p_gzread        = (int (*)(gzFile, voidp, unsigned))dlsym(g_rrs_z.handle, "gzread");
    g_rrs_z.p_gzclose       = (int (*)(gzFile))dlsym(g_rrs_z.handle, "gzclose");
    g_rrs_z.p_zlibVersion   = (const char *(*)(void))dlsym(g_rrs_z.handle, "zlibVersion");
    g_rrs_z.p_deflateInit2_ = (int (*)(z_streamp, int, int, int, int, int, const char *, int))dlsym(g_rrs_z.handle, "deflateInit2_");
    g_rrs_z.p_deflate       = (int (*)(z_streamp, int))dlsym(g_rrs_z.handle, "deflate");
    g_rrs_z.p_deflateEnd    = (int (*)(z_streamp))dlsym(g_rrs_z.handle, "deflateEnd");
    g_rrs_z.p_inflateInit2_ = (int (*)(z_streamp, int, const char *, int))dlsym(g_rrs_z.handle, "inflateInit2_");
    g_rrs_z.p_inflate       = (int (*)(z_streamp, int))dlsym(g_rrs_z.handle, "inflate");
    g_rrs_z.p_inflateEnd    = (int (*)(z_streamp))dlsym(g_rrs_z.handle, "inflateEnd");

    if (!g_rrs_z.p_gzopen || !g_rrs_z.p_gzwrite || !g_rrs_z.p_gzread || !g_rrs_z.p_gzclose ||
        !g_rrs_z.p_deflateInit2_ || !g_rrs_z.p_inflateInit2_ || !g_rrs_z.p_zlibVersion) {
        return 0;
    }
    g_rrs_z.ready = 1;
    return 1;
}

// ============================================================================
// 2. PKZIP CRC32 + TRADITIONAL ZIPCRYPTO (PASSWORD "2347612") READER & WRITER
// ============================================================================
static uint32_t g_rrs_crc_tab[256];
static int g_rrs_crc_ready = 0;

static void rrs_init_crc_tab(void) {
    if (g_rrs_crc_ready) return;
    for (uint32_t i = 0; i < 256; i++) {
        uint32_t c = i;
        for (int k = 0; k < 8; k++) {
            c = (c & 1U) ? (0xEDB88320U ^ (c >> 1)) : (c >> 1);
        }
        g_rrs_crc_tab[i] = c;
    }
    g_rrs_crc_ready = 1;
}

static uint32_t rrs_crc32_step(uint32_t crc, uint8_t b) {
    return (crc >> 8) ^ g_rrs_crc_tab[(crc ^ b) & 0xFFU];
}

static uint32_t rrs_crc32_calc(const uint8_t *buf, size_t len) {
    rrs_init_crc_tab();
    uint32_t c = 0xFFFFFFFFU;
    for (size_t i = 0; i < len; i++) {
        c = rrs_crc32_step(c, buf[i]);
    }
    return c ^ 0xFFFFFFFFU;
}

typedef struct {
    uint32_t k0, k1, k2;
} RrsZipCrypto;

static void rrs_zc_update(RrsZipCrypto *zc, uint8_t p) {
    zc->k0 = rrs_crc32_step(zc->k0, p);
    zc->k1 = (zc->k1 + (zc->k0 & 0xFFU)) * 134775813U + 1U;
    zc->k2 = rrs_crc32_step(zc->k2, (uint8_t)(zc->k1 >> 24));
}

static uint8_t rrs_zc_stream_byte(const RrsZipCrypto *zc) {
    uint16_t temp = (uint16_t)(zc->k2 | 2U);
    return (uint8_t)(((uint32_t)(temp * (temp ^ 1U)) >> 8) & 0xFFU);
}

static void rrs_zc_init(RrsZipCrypto *zc, const char *pwd) {
    rrs_init_crc_tab();
    zc->k0 = 305419896U;
    zc->k1 = 591751049U;
    zc->k2 = 878082192U;
    if (pwd) {
        for (size_t i = 0; pwd[i] != '\0'; i++) {
            rrs_zc_update(zc, (uint8_t)pwd[i]);
        }
    }
}

static int rrs_raw_deflate(const uint8_t *in_data, size_t in_len, uint8_t **out_data, size_t *out_len) {
    *out_data = NULL;
    *out_len = 0;
    if (!init_rrs_zlib()) return -1;

    size_t cap = in_len + (in_len / 8) + 128;
    uint8_t *buf = (uint8_t *)malloc(cap);
    if (!buf) return -1;

    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    static const uint8_t dummy_b = 0;
    strm.next_in = (Bytef *)(in_data ? in_data : &dummy_b);
    strm.avail_in = (uInt)in_len;
    strm.next_out = (Bytef *)buf;
    strm.avail_out = (uInt)cap;

    if (g_rrs_z.p_deflateInit2_(&strm, 6, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY,
                                g_rrs_z.p_zlibVersion(), (int)sizeof(z_stream)) != Z_OK) {
        free(buf);
        return -1;
    }
    int ret = g_rrs_z.p_deflate(&strm, Z_FINISH);
    size_t produced = (size_t)strm.total_out;
    g_rrs_z.p_deflateEnd(&strm);
    if (ret != Z_STREAM_END) {
        free(buf);
        return -1;
    }
    *out_data = buf;
    *out_len = produced;
    return 0;
}

static int rrs_raw_inflate(const uint8_t *in_data, size_t in_len, size_t expected_len, uint8_t **out_data, size_t *out_len) {
    *out_data = NULL;
    *out_len = 0;
    if (!init_rrs_zlib()) return -1;

    size_t cap = (expected_len > 0) ? (expected_len + 64) : 256;
    uint8_t *buf = (uint8_t *)calloc(1, cap);
    if (!buf) return -1;
    if (expected_len == 0 && in_len == 0) {
        *out_data = buf;
        *out_len = 0;
        return 0;
    }

    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    strm.next_in = (Bytef *)in_data;
    strm.avail_in = (uInt)in_len;

    if (g_rrs_z.p_inflateInit2_(&strm, -15, g_rrs_z.p_zlibVersion(), (int)sizeof(z_stream)) != Z_OK) {
        free(buf);
        return -1;
    }

    int status = Z_OK;
    while (status == Z_OK) {
        if (strm.total_out >= cap) {
            size_t new_cap = cap * 2 + 4096;
            uint8_t *nb = (uint8_t *)realloc(buf, new_cap);
            if (!nb) { g_rrs_z.p_inflateEnd(&strm); free(buf); return -1; }
            buf = nb;
            cap = new_cap;
        }
        strm.next_out = (Bytef *)(buf + strm.total_out);
        strm.avail_out = (uInt)(cap - strm.total_out);
        status = g_rrs_z.p_inflate(&strm, Z_NO_FLUSH);
        if (status == Z_STREAM_END) break;
        if (status != Z_OK) {
            g_rrs_z.p_inflateEnd(&strm);
            free(buf);
            return -1;
        }
    }
    *out_len = (size_t)strm.total_out;
    g_rrs_z.p_inflateEnd(&strm);
    *out_data = buf;
    return 0;
}

typedef struct {
    const char *name;
    const uint8_t *data;
    size_t len;
} RrsZipInputEntry;

static void rrs_put_u16(FILE *f, uint16_t v) {
    uint8_t b[2] = {(uint8_t)(v & 0xFFU), (uint8_t)((v >> 8) & 0xFFU)};
    fwrite(b, 1, 2, f);
}
static void rrs_put_u32(FILE *f, uint32_t v) {
    uint8_t b[4] = {(uint8_t)(v & 0xFFU), (uint8_t)((v >> 8) & 0xFFU), (uint8_t)((v >> 16) & 0xFFU), (uint8_t)((v >> 24) & 0xFFU)};
    fwrite(b, 1, 4, f);
}
static uint16_t rrs_get_u16(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}
static uint32_t rrs_get_u32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static int rrs_write_encrypted_sytemfile(const char *zip_path, const char *password, const RrsZipInputEntry *entries, int count) {
    FILE *f = fopen(zip_path, "wb");
    if (!f) return -1;

    typedef struct {
        uint32_t crc;
        uint32_t comp_sz;
        uint32_t uncomp_sz;
        uint32_t local_off;
        uint16_t name_len;
    } CdRec;

    CdRec *cds = (CdRec *)calloc((size_t)count, sizeof(CdRec));
    if (!cds) { fclose(f); return -1; }

    for (int i = 0; i < count; i++) {
        const uint8_t *plain = entries[i].data;
        size_t plain_len = entries[i].len;
        uint16_t nlen = (uint16_t)strlen(entries[i].name);
        uint32_t crc = rrs_crc32_calc(plain, plain_len);

        uint8_t *def_buf = NULL;
        size_t def_len = 0;
        if (rrs_raw_deflate(plain, plain_len, &def_buf, &def_len) != 0) {
            free(cds);
            fclose(f);
            return -1;
        }

        uint32_t comp_total = (uint32_t)(12 + def_len);
        uint32_t local_off = (uint32_t)ftell(f);

        // Local File Header (PK\x03\x04)
        rrs_put_u32(f, 0x04034B50U);
        rrs_put_u16(f, 20);          // version needed (2.0)
        rrs_put_u16(f, 0x0001U);     // GP flag: bit 0 = encrypted (check byte is CRC >> 24)
        rrs_put_u16(f, 8);           // compression method: Deflate (8), matching se2 XoaInfo.app
        rrs_put_u16(f, 0x6000U);     // DOS time
        rrs_put_u16(f, 0x5932U);     // DOS date
        rrs_put_u32(f, crc);
        rrs_put_u32(f, comp_total);
        rrs_put_u32(f, (uint32_t)plain_len);
        rrs_put_u16(f, nlen);
        rrs_put_u16(f, 0);
        fwrite(entries[i].name, 1, nlen, f);

        // Encrypt 12-byte PKZIP header + deflated payload
        RrsZipCrypto zc;
        rrs_zc_init(&zc, password);

        uint8_t hdr12[12];
        for (int b = 0; b < 11; b++) hdr12[b] = (uint8_t)(arc4random() & 0xFFU);
        hdr12[11] = (uint8_t)((crc >> 24) & 0xFFU);

        uint8_t enc_hdr[12];
        for (int b = 0; b < 12; b++) {
            uint8_t p = hdr12[b];
            enc_hdr[b] = (uint8_t)(p ^ rrs_zc_stream_byte(&zc));
            rrs_zc_update(&zc, p);
        }
        fwrite(enc_hdr, 1, 12, f);

        if (def_len > 0) {
            uint8_t *enc_body = (uint8_t *)malloc(def_len);
            if (!enc_body) { free(def_buf); free(cds); fclose(f); return -1; }
            for (size_t k = 0; k < def_len; k++) {
                uint8_t p = def_buf[k];
                enc_body[k] = (uint8_t)(p ^ rrs_zc_stream_byte(&zc));
                rrs_zc_update(&zc, p);
            }
            fwrite(enc_body, 1, def_len, f);
            free(enc_body);
        }
        free(def_buf);

        cds[i].crc = crc;
        cds[i].comp_sz = comp_total;
        cds[i].uncomp_sz = (uint32_t)plain_len;
        cds[i].local_off = local_off;
        cds[i].name_len = nlen;
    }

    uint32_t cd_start = (uint32_t)ftell(f);
    for (int i = 0; i < count; i++) {
        rrs_put_u32(f, 0x02014B50U);
        rrs_put_u16(f, 20);
        rrs_put_u16(f, 20);
        rrs_put_u16(f, 0x0001U);
        rrs_put_u16(f, 8);
        rrs_put_u16(f, 0x6000U);
        rrs_put_u16(f, 0x5932U);
        rrs_put_u32(f, cds[i].crc);
        rrs_put_u32(f, cds[i].comp_sz);
        rrs_put_u32(f, cds[i].uncomp_sz);
        rrs_put_u16(f, cds[i].name_len);
        rrs_put_u16(f, 0);
        rrs_put_u16(f, 0);
        rrs_put_u16(f, 0);
        rrs_put_u16(f, 0);
        rrs_put_u32(f, 0);
        rrs_put_u32(f, cds[i].local_off);
        fwrite(entries[i].name, 1, cds[i].name_len, f);
    }
    uint32_t cd_size = (uint32_t)ftell(f) - cd_start;

    // End of Central Directory (PK\x05\x06)
    rrs_put_u32(f, 0x06054B50U);
    rrs_put_u16(f, 0);
    rrs_put_u16(f, 0);
    rrs_put_u16(f, (uint16_t)count);
    rrs_put_u16(f, (uint16_t)count);
    rrs_put_u32(f, cd_size);
    rrs_put_u32(f, cd_start);
    rrs_put_u16(f, 0);

    free(cds);
    fclose(f);
    chmod(zip_path, 0644);
    chown(zip_path, 501, 501);
    return 0;
}

static int rrs_read_zip_member(const uint8_t *zbuf, size_t zlen, const char *member_name, const char *password, uint8_t **out_buf, size_t *out_len) {
    *out_buf = NULL;
    *out_len = 0;
    if (!zbuf || zlen < 22 || !member_name) return -1;

    ssize_t eocd = -1;
    size_t min_pos = (zlen > 65557) ? (zlen - 65557) : 0;
    for (ssize_t p = (ssize_t)zlen - 22; p >= (ssize_t)min_pos; p--) {
        if (rrs_get_u32(zbuf + p) == 0x06054B50U) {
            eocd = p;
            break;
        }
    }
    if (eocd < 0) return -1;

    uint16_t total_entries = rrs_get_u16(zbuf + eocd + 10);
    uint32_t cd_off = rrs_get_u32(zbuf + eocd + 16);
    size_t pos = cd_off;
    size_t target_nlen = strlen(member_name);

    for (uint16_t i = 0; i < total_entries && pos + 46 <= zlen; i++) {
        if (rrs_get_u32(zbuf + pos) != 0x02014B50U) break;
        uint16_t flags     = rrs_get_u16(zbuf + pos + 8);
        uint16_t method    = rrs_get_u16(zbuf + pos + 10);
        uint32_t comp_sz   = rrs_get_u32(zbuf + pos + 20);
        uint32_t uncomp_sz = rrs_get_u32(zbuf + pos + 24);
        uint16_t fn_len    = rrs_get_u16(zbuf + pos + 28);
        uint16_t ex_len    = rrs_get_u16(zbuf + pos + 30);
        uint16_t cm_len    = rrs_get_u16(zbuf + pos + 32);
        uint32_t loc_off   = rrs_get_u32(zbuf + pos + 42);

        if (pos + 46 + fn_len > zlen) break;
        const char *fn_ptr = (const char *)(zbuf + pos + 46);
        if (fn_len == target_nlen && memcmp(fn_ptr, member_name, target_nlen) == 0) {
            if (loc_off + 30 > zlen || rrs_get_u32(zbuf + loc_off) != 0x04034B50U) return -1;
            uint16_t l_fn = rrs_get_u16(zbuf + loc_off + 26);
            uint16_t l_ex = rrs_get_u16(zbuf + loc_off + 28);
            size_t data_off = (size_t)loc_off + 30 + l_fn + l_ex;
            if (data_off + comp_sz > zlen) return -1;

            const uint8_t *payload = zbuf + data_off;
            size_t payload_len = comp_sz;
            uint8_t *dec_buf = NULL;

            if (flags & 0x0001U) {
                if (payload_len < 12) return -1;
                RrsZipCrypto zc;
                rrs_zc_init(&zc, password ? password : "");
                for (int b = 0; b < 12; b++) {
                    uint8_t p = (uint8_t)(payload[b] ^ rrs_zc_stream_byte(&zc));
                    rrs_zc_update(&zc, p);
                }
                payload += 12;
                payload_len -= 12;
                dec_buf = (uint8_t *)malloc(payload_len > 0 ? payload_len : 1);
                if (!dec_buf) return -1;
                for (size_t k = 0; k < payload_len; k++) {
                    uint8_t p = (uint8_t)(payload[k] ^ rrs_zc_stream_byte(&zc));
                    rrs_zc_update(&zc, p);
                    dec_buf[k] = p;
                }
                payload = dec_buf;
            }

            int rc = -1;
            if (method == 0) {
                uint8_t *cp = (uint8_t *)calloc(1, payload_len + 1);
                if (cp) {
                    if (payload_len > 0) memcpy(cp, payload, payload_len);
                    *out_buf = cp;
                    *out_len = payload_len;
                    rc = 0;
                }
            } else if (method == 8) {
                rc = rrs_raw_inflate(payload, payload_len, uncomp_sz, out_buf, out_len);
            }
            if (dec_buf) free(dec_buf);
            return rc;
        }
        pos += 46 + fn_len + ex_len + cm_len;
    }
    return -1;
}

// ============================================================================
// 3. NATIVE USTAR .TAR.GZIP PACKER & EXTRACTOR (100% SE2 XOAINFO PATH COMPATIBLE)
// ============================================================================
static void rrs_write_octal(char *dst, size_t width, unsigned long long val) {
    memset(dst, '0', width);
    dst[width - 1] = '\0';
    size_t idx = width - 2;
    while (val > 0) {
        dst[idx] = (char)('0' + (val & 7ULL));
        val >>= 3ULL;
        if (idx == 0) break;
        idx--;
    }
}

static int rrs_emit_tar_header(gzFile gz, const char *tar_path, mode_t mode, unsigned long long fsize, time_t mtime, char typeflag) {
    size_t plen = strlen(tar_path);

    // Match XoaInfo.app (US-111 / bkt-*): any path > 100 chars uses GNU ././@LongLink ('L') with magic "ustar  \0"
    char name_field[100] = {0};
    char prefix_field[155] = {0};

    if (plen <= 100) {
        memcpy(name_field, tar_path, plen);
    } else {
        unsigned long long ll_len = (unsigned long long)(plen + 1);
        uint8_t ll_hdr[512];
        memset(ll_hdr, 0, sizeof(ll_hdr));
        strncpy((char *)ll_hdr, "././@LongLink", 99);
        rrs_write_octal((char *)ll_hdr + 100, 8, 0644);
        rrs_write_octal((char *)ll_hdr + 108, 8, 0);
        rrs_write_octal((char *)ll_hdr + 116, 8, 0);
        rrs_write_octal((char *)ll_hdr + 124, 12, ll_len);
        rrs_write_octal((char *)ll_hdr + 136, 12, (unsigned long long)mtime);
        memset(ll_hdr + 148, ' ', 8);
        ll_hdr[156] = 'L';
        memcpy(ll_hdr + 257, "ustar  ", 8);
        unsigned int csum = 0;
        for (int i = 0; i < 512; i++) csum += ll_hdr[i];
        snprintf((char *)ll_hdr + 148, 7, "%06o", csum);
        ll_hdr[154] = '\0';
        ll_hdr[155] = ' ';
        if (g_rrs_z.p_gzwrite(gz, ll_hdr, 512) != 512) return -1;

        size_t padded = ((size_t)ll_len + 511U) & ~511U;
        uint8_t *ll_data = (uint8_t *)calloc(1, padded);
        if (!ll_data) return -1;
        memcpy(ll_data, tar_path, plen + 1);
        g_rrs_z.p_gzwrite(gz, ll_data, (unsigned)padded);
        free(ll_data);

        memcpy(name_field, tar_path, 99);
    }

    uint8_t hdr[512];
    memset(hdr, 0, sizeof(hdr));
    memcpy(hdr, name_field, 100);
    rrs_write_octal((char *)hdr + 100, 8, (unsigned long long)(mode & 07777));
    rrs_write_octal((char *)hdr + 108, 8, 501ULL);
    rrs_write_octal((char *)hdr + 116, 8, 501ULL);
    rrs_write_octal((char *)hdr + 124, 12, fsize);
    rrs_write_octal((char *)hdr + 136, 12, (unsigned long long)mtime);
    memset(hdr + 148, ' ', 8);
    hdr[156] = (uint8_t)typeflag;
    memcpy(hdr + 257, "ustar  ", 8);
    strncpy((char *)hdr + 265, "mobile", 31);
    strncpy((char *)hdr + 297, "mobile", 31);
    memcpy(hdr + 345, prefix_field, 155);

    unsigned int csum = 0;
    for (int i = 0; i < 512; i++) csum += hdr[i];
    snprintf((char *)hdr + 148, 7, "%06o", csum);
    hdr[154] = '\0';
    hdr[155] = ' ';

    return (g_rrs_z.p_gzwrite(gz, hdr, 512) == 512) ? 0 : -1;
}

static void rrs_pack_single_file(gzFile gz, const char *full_disk, const char *full_tar, const struct stat *st, int *out_files) {
    FILE *fi = fopen(full_disk, "rb");
    if (!fi) return;
    unsigned long long fsz = (unsigned long long)st->st_size;
    if (rrs_emit_tar_header(gz, full_tar, st->st_mode, fsz, st->st_mtime, '0') == 0) {
        uint8_t chunk[32768];
        unsigned long long rem = fsz;
        while (rem > 0) {
            size_t to_rd = (rem > sizeof(chunk)) ? sizeof(chunk) : (size_t)rem;
            size_t rd = fread(chunk, 1, to_rd, fi);
            if (rd == 0) {
                memset(chunk, 0, to_rd);
                rd = to_rd;
            }
            g_rrs_z.p_gzwrite(gz, chunk, (unsigned)rd);
            rem -= rd;
        }
        size_t mod = (size_t)(fsz % 512ULL);
        if (mod != 0) {
            uint8_t pad[512] = {0};
            g_rrs_z.p_gzwrite(gz, pad, (unsigned)(512U - mod));
        }
        if (out_files) (*out_files)++;
    }
    fclose(fi);
}

static void rrs_pack_dir_recursive(gzFile gz, const char *disk_dir, const char *tar_prefix, int *out_files) {
    DIR *d = opendir(disk_dir);
    if (!d) return;

    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        const char *nm = de->d_name;
        if (strcmp(nm, ".") == 0 || strcmp(nm, "..") == 0) continue;
        // Match US-111 & bkt-* (XoaInfo.app): include Documents/XoainfoConfig inside .tar.gzip, only skip FakeInfoConfig & dyld cache
        if (strcmp(nm, ".cdscfg") == 0 || strcmp(nm, "XoainfoConfig") == 0 ||
            strcmp(nm, "FakeInfoConfig") == 0 || strcmp(nm, "com.apple.dyld") == 0) {
            continue;
        }

        char full_disk[1200], full_tar[1200];
        snprintf(full_disk, sizeof(full_disk), "%s/%s", disk_dir, nm);
        snprintf(full_tar, sizeof(full_tar), "%s/%s", tar_prefix, nm);

        struct stat st;
        if (lstat(full_disk, &st) != 0) continue;

        if (S_ISDIR(st.st_mode)) {
            rrs_pack_dir_recursive(gz, full_disk, full_tar, out_files);
        } else if (S_ISREG(st.st_mode)) {
            rrs_pack_single_file(gz, full_disk, full_tar, &st, out_files);
        }
    }
    closedir(d);
}

static int pack_container_tar_gzip_native(const char *container_path, const char *out_tar_gz_path, int *out_file_cnt) {
    if (out_file_cnt) *out_file_cnt = 0;
    if (!container_path || !container_path[0] || !out_tar_gz_path || !init_rrs_zlib()) return -1;

    // Normalize container prefix to "private/var/mobile/Containers/Data/Application/<UUID>" (exact 7 parts matching XoaInfo.app)
    char norm_prefix[512];
    if (strncmp(container_path, "/private/", 9) == 0) {
        snprintf(norm_prefix, sizeof(norm_prefix), "%s", container_path + 1);
    } else if (strncmp(container_path, "/var/", 5) == 0) {
        snprintf(norm_prefix, sizeof(norm_prefix), "private%s", container_path);
    } else if (container_path[0] == '/') {
        snprintf(norm_prefix, sizeof(norm_prefix), "%s", container_path + 1);
    } else {
        snprintf(norm_prefix, sizeof(norm_prefix), "%s", container_path);
    }
    size_t nlen = strlen(norm_prefix);
    if (nlen > 0 && norm_prefix[nlen - 1] == '/') norm_prefix[nlen - 1] = '\0';

    gzFile gz = g_rrs_z.p_gzopen(out_tar_gz_path, "wb6");
    if (!gz) return -1;

    int total_f = 0;

    // 1. Pack .com.apple.mobile_container_manager.metadata.plist at root of container (matching US-111 & bkt-*)
    char mcm_disk[1024], mcm_tar[1024];
    snprintf(mcm_disk, sizeof(mcm_disk), "%s/.com.apple.mobile_container_manager.metadata.plist", container_path);
    snprintf(mcm_tar, sizeof(mcm_tar), "%s/.com.apple.mobile_container_manager.metadata.plist", norm_prefix);
    struct stat st_mcm;
    if (lstat(mcm_disk, &st_mcm) == 0 && S_ISREG(st_mcm.st_mode)) {
        rrs_pack_single_file(gz, mcm_disk, mcm_tar, &st_mcm, &total_f);
    }

    // 2. Pack Documents (including Documents/XoainfoConfig) and Library
    const char *subs[2] = {"Documents", "Library"};
    for (int s = 0; s < 2; s++) {
        char d_sub[1024], t_sub[1024];
        snprintf(d_sub, sizeof(d_sub), "%s/%s", container_path, subs[s]);
        snprintf(t_sub, sizeof(t_sub), "%s/%s", norm_prefix, subs[s]);
        if (access(d_sub, F_OK) == 0) {
            rrs_pack_dir_recursive(gz, d_sub, t_sub, &total_f);
        }
    }

    uint8_t eof_blocks[1024] = {0};
    g_rrs_z.p_gzwrite(gz, eof_blocks, sizeof(eof_blocks));
    g_rrs_z.p_gzclose(gz);

    chmod(out_tar_gz_path, 0644);
    chown(out_tar_gz_path, 501, 501);
    if (out_file_cnt) *out_file_cnt = total_f;
    return 0;
}

static unsigned long long rrs_parse_tar_size(const uint8_t *field, size_t len) {
    if (field[0] & 0x80U) {
        unsigned long long v = 0;
        for (size_t i = 1; i < len; i++) {
            v = (v << 8ULL) | (unsigned long long)field[i];
        }
        return v;
    }
    unsigned long long v = 0;
    for (size_t i = 0; i < len && field[i] != '\0'; i++) {
        if (field[i] >= '0' && field[i] <= '7') {
            v = (v << 3ULL) | (unsigned long long)(field[i] - '0');
        }
    }
    return v;
}

static int extract_container_tar_gzip_native(const char *tar_gz_path, const char *target_container_path) {
    if (!tar_gz_path || !target_container_path || access(tar_gz_path, R_OK) != 0 || !init_rrs_zlib()) return -1;

    gzFile gz = g_rrs_z.p_gzopen(tar_gz_path, "rb");
    if (!gz) return -1;

    int extracted = 0;
    char long_name[1200] = {0};
    uint8_t hdr[512];

    while (g_rrs_z.p_gzread(gz, hdr, 512) == 512) {
        int all_zero = 1;
        for (int i = 0; i < 512; i++) {
            if (hdr[i] != 0) { all_zero = 0; break; }
        }
        if (all_zero) continue;

        char typeflag = (char)hdr[156];
        unsigned long long fsize = rrs_parse_tar_size(hdr + 124, 12);
        unsigned long long mode_oct = rrs_parse_tar_size(hdr + 100, 8);

        if (typeflag == 'L') {
            size_t padded = (size_t)((fsize + 511ULL) & ~511ULL);
            size_t copy_l = (fsize < sizeof(long_name) - 1) ? (size_t)fsize : (sizeof(long_name) - 1);
            size_t done = 0;
            uint8_t sink[512];
            while (done < padded) {
                int r = g_rrs_z.p_gzread(gz, sink, 512);
                if (r <= 0) break;
                if (done < copy_l) {
                    size_t n = (copy_l - done > (size_t)r) ? (size_t)r : (copy_l - done);
                    memcpy(long_name + done, sink, n);
                }
                done += (size_t)r;
            }
            long_name[copy_l] = '\0';
            continue;
        }

        if (typeflag == 'x' || typeflag == 'g') {
            unsigned long long padded = (fsize + 511ULL) & ~511ULL;
            char pax_buf[4096] = {0};
            size_t copy_l = (fsize < sizeof(pax_buf) - 1) ? (size_t)fsize : (sizeof(pax_buf) - 1);
            size_t done = 0;
            uint8_t sink[512];
            while (done < (size_t)padded) {
                int r = g_rrs_z.p_gzread(gz, sink, 512);
                if (r <= 0) break;
                if (done < copy_l) {
                    size_t n = (copy_l - done > (size_t)r) ? (size_t)r : (copy_l - done);
                    memcpy(pax_buf + done, sink, n);
                }
                done += (size_t)r;
            }
            pax_buf[copy_l] = '\0';
            if (typeflag == 'x') {
                const char *p_path = strstr(pax_buf, " path=");
                if (p_path) {
                    p_path += 6;
                    const char *nl = strchr(p_path, '\n');
                    size_t plen = nl ? (size_t)(nl - p_path) : strlen(p_path);
                    if (plen > 0 && plen < sizeof(long_name)) {
                        memcpy(long_name, p_path, plen);
                        long_name[plen] = '\0';
                    }
                }
            }
            continue;
        }

        char entry_path[1200] = {0};
        if (long_name[0] != '\0') {
            snprintf(entry_path, sizeof(entry_path), "%s", long_name);
            long_name[0] = '\0';
        } else if (hdr[345] != '\0') {
            char pref[156] = {0}, nm[101] = {0};
            memcpy(pref, hdr + 345, 155);
            memcpy(nm, hdr, 100);
            snprintf(entry_path, sizeof(entry_path), "%s/%s", pref, nm);
        } else {
            memcpy(entry_path, hdr, 100);
            entry_path[100] = '\0';
        }

        const char *rel = entry_path;
        while (*rel == '/' || (rel[0] == '.' && rel[1] == '/')) {
            if (*rel == '/') rel++;
            else rel += 2;
        }
        const char *marker = strstr(rel, "Containers/Data/Application/");
        if (marker) {
            const char *after_app = marker + strlen("Containers/Data/Application/");
            const char *slash = strchr(after_app, '/');
            rel = slash ? (slash + 1) : "";
        }

        int skip_entry = 0;
        if (!rel[0] || strstr(rel, "..") != NULL ||
            strstr(rel, ".cdscfg") != NULL ||
            strstr(rel, "XoainfoConfig") != NULL ||
            strstr(rel, "FakeInfoConfig") != NULL ||
            strstr(rel, "com.ienthach.XoaInfoConfig.plist") != NULL ||
            strstr(rel, "AppsCrash.plist") != NULL ||
            strstr(rel, ".com.apple.mobile_container_manager.metadata.plist") != NULL) {
            skip_entry = 1;
        }

        char dst_full[1400] = {0};
        if (!skip_entry) {
            snprintf(dst_full, sizeof(dst_full), "%s/%s", target_container_path, rel);
        }

        if (typeflag == '5') {
            if (!skip_entry) ensure_dir_exists(dst_full);
            continue;
        }

        unsigned long long padded = (fsize + 511ULL) & ~511ULL;
        if (skip_entry || !(typeflag == '0' || typeflag == '\0')) {
            uint8_t sink[4096];
            while (padded > 0) {
                unsigned chunk = (padded > sizeof(sink)) ? (unsigned)sizeof(sink) : (unsigned)padded;
                int r = g_rrs_z.p_gzread(gz, sink, chunk);
                if (r <= 0) break;
                padded -= (unsigned long long)r;
            }
            continue;
        }

        char parent_d[1400];
        snprintf(parent_d, sizeof(parent_d), "%s", dst_full);
        char *ls = strrchr(parent_d, '/');
        if (ls) {
            *ls = '\0';
            ensure_dir_exists(parent_d);
        }

        FILE *fo = fopen(dst_full, "wb");
        unsigned long long rem_file = fsize;
        unsigned long long rem_pad = padded - fsize;
        uint8_t buf[32768];
        while (rem_file > 0) {
            unsigned to_rd = (rem_file > sizeof(buf)) ? (unsigned)sizeof(buf) : (unsigned)rem_file;
            int r = g_rrs_z.p_gzread(gz, buf, to_rd);
            if (r <= 0) break;
            if (fo) fwrite(buf, 1, (size_t)r, fo);
            rem_file -= (unsigned long long)r;
        }
        if (fo) {
            fclose(fo);
            chmod(dst_full, mode_oct ? (mode_t)(mode_oct & 07777) : 0644);
            chown(dst_full, 501, 501);
            extracted++;
        }
        if (rem_pad > 0) {
            uint8_t pad_sink[512];
            g_rrs_z.p_gzread(gz, pad_sink, (unsigned)rem_pad);
        }
    }

    g_rrs_z.p_gzclose(gz);
    return extracted;
}

// ============================================================================
// 4. KEYCHAIN DUMP (JSON + BINARY PLIST FOR SYTEMFILE MEMBER 3)
// ============================================================================
static void rrs_build_keychain_where(const char *apps_input, char *where_clause, size_t max_sz) {
    strcpy(where_clause, "agrp LIKE '%TQ62GSZBBR%' OR agrp LIKE '%858FPG75R9%' OR agrp LIKE '%MJ797D8U6F%' OR agrp LIKE '%musically%' OR agrp LIKE '%bytedance%' OR agrp LIKE '%Bytemod%'");
    if (!apps_input || !apps_input[0]) return;

    char tmp_apps[2048];
    snprintf(tmp_apps, sizeof(tmp_apps), "%s", apps_input);
    where_clause[0] = '\0';
    int count_tok = 0;
    int added_tiktok = 0;
    char *sp = NULL;
    char *tok = strtok_r(tmp_apps, ",; \t\r\n", &sp);
    while (tok) {
        if (strstr(tok, "musically") || strstr(tok, "tiktok") || strstr(tok, "ss.iphone.ugc.Ame")) {
            if (!added_tiktok) {
                if (count_tok > 0) strncat(where_clause, " OR ", max_sz - strlen(where_clause) - 1);
                strncat(where_clause, "(agrp LIKE '%TQ62GSZBBR%' OR agrp LIKE '%858FPG75R9%' OR agrp LIKE '%MJ797D8U6F%' OR agrp LIKE '%musically%' OR agrp LIKE '%bytedance%' OR agrp LIKE '%Bytemod%')",
                        max_sz - strlen(where_clause) - 1);
                added_tiktok = 1;
                count_tok++;
            }
        } else {
            char clean_tok[128];
            snprintf(clean_tok, sizeof(clean_tok), "%s", tok);
            char *hash = strchr(clean_tok, '#');
            if (hash) *hash = '\0';
            if (clean_tok[0]) {
                if (count_tok > 0) strncat(where_clause, " OR ", max_sz - strlen(where_clause) - 1);
                char part[256];
                snprintf(part, sizeof(part), "agrp LIKE '%%%s%%'", clean_tok);
                strncat(where_clause, part, max_sz - strlen(where_clause) - 1);
                count_tok++;
            }
        }
        tok = strtok_r(NULL, ",; \t\r\n", &sp);
    }
    if (where_clause[0] == '\0') {
        strcpy(where_clause, "agrp LIKE '%TQ62GSZBBR%'");
    }
}

static int dump_keychain_to_json(const char *apps_input, const char *out_json_path, char *out_buf, size_t max_len) {
    void *sq = dlopen("/usr/lib/libsqlite3.dylib", RTLD_NOW);
    if (!sq) {
        if (out_buf) snprintf(out_buf, max_len, "{\"status\":\"error\",\"message\":\"dlopen libsqlite3 failed\"}");
        return -1;
    }

    int (*p_sqlite3_open)(const char *, sqlite3 **) = (int (*)(const char*, sqlite3**))dlsym(sq, "sqlite3_open");
    int (*p_sqlite3_prepare_v2)(sqlite3 *, const char *, int, sqlite3_stmt **, const char **) =
        (int (*)(sqlite3*, const char*, int, sqlite3_stmt**, const char**))dlsym(sq, "sqlite3_prepare_v2");
    int (*p_sqlite3_step)(sqlite3_stmt*) = (int (*)(sqlite3_stmt*))dlsym(sq, "sqlite3_step");
    int (*p_sqlite3_finalize)(sqlite3_stmt*) = (int (*)(sqlite3_stmt*))dlsym(sq, "sqlite3_finalize");
    int (*p_sqlite3_close)(sqlite3*) = (int (*)(sqlite3*))dlsym(sq, "sqlite3_close");
    double (*p_sqlite3_column_double)(sqlite3_stmt*, int) = (double (*)(sqlite3_stmt*, int))dlsym(sq, "sqlite3_column_double");
    int (*p_sqlite3_column_int)(sqlite3_stmt*, int) = (int (*)(sqlite3_stmt*, int))dlsym(sq, "sqlite3_column_int");
    const unsigned char *(*p_sqlite3_column_text)(sqlite3_stmt*, int) = (const unsigned char *(*)(sqlite3_stmt*, int))dlsym(sq, "sqlite3_column_text");

    if (!p_sqlite3_open || !p_sqlite3_prepare_v2 || !p_sqlite3_step || !p_sqlite3_finalize || !p_sqlite3_close) {
        if (out_buf) snprintf(out_buf, max_len, "{\"status\":\"error\",\"message\":\"dlsym sqlite3 functions failed\"}");
        dlclose(sq);
        return -2;
    }

    sqlite3 *db = NULL;
    int rc = p_sqlite3_open("/private/var/Keychains/keychain-2.db", &db);
    if (rc != 0 || !db) {
        if (out_buf) snprintf(out_buf, max_len, "{\"status\":\"error\",\"message\":\"Cannot open keychain-2.db: code %d\"}", rc);
        dlclose(sq);
        return -3;
    }

    char where_clause[1536];
    rrs_build_keychain_where(apps_input, where_clause, sizeof(where_clause));

    char sql[2048];
    snprintf(sql, sizeof(sql),
        "SELECT cdat, mdat, agrp, pdmn, sync, tomb, hex(sha1), hex(acct), hex(svce), hex(gena), hex(data) "
        "FROM genp WHERE %s;", where_clause);

    sqlite3_stmt *stmt = NULL;
    rc = p_sqlite3_prepare_v2(db, sql, -1, &stmt, NULL);
    if (rc != 0 || !stmt) {
        p_sqlite3_close(db);
        dlclose(sq);
        if (out_buf) snprintf(out_buf, max_len, "{\"status\":\"error\",\"message\":\"prepare_v2 failed: %d\"}", rc);
        return -4;
    }

    FILE *fout = fopen(out_json_path, "w");
    if (!fout) {
        p_sqlite3_finalize(stmt);
        p_sqlite3_close(db);
        dlclose(sq);
        if (out_buf) snprintf(out_buf, max_len, "{\"status\":\"error\",\"message\":\"Cannot write to %s\"}", out_json_path);
        return -5;
    }

    fputs("[\n", fout);
    int total_rows = 0;
    while (p_sqlite3_step(stmt) == 100) {
        double cdat = p_sqlite3_column_double ? p_sqlite3_column_double(stmt, 0) : 0.0;
        double mdat = p_sqlite3_column_double ? p_sqlite3_column_double(stmt, 1) : 0.0;
        const char *agrp = (const char*)(p_sqlite3_column_text ? p_sqlite3_column_text(stmt, 2) : (const unsigned char*)"");
        const char *pdmn = (const char*)(p_sqlite3_column_text ? p_sqlite3_column_text(stmt, 3) : (const unsigned char*)"");
        int sync = p_sqlite3_column_int ? p_sqlite3_column_int(stmt, 4) : 0;
        int tomb = p_sqlite3_column_int ? p_sqlite3_column_int(stmt, 5) : 0;
        const char *sha1_h = (const char*)(p_sqlite3_column_text ? p_sqlite3_column_text(stmt, 6) : (const unsigned char*)"");
        const char *acct_h = (const char*)(p_sqlite3_column_text ? p_sqlite3_column_text(stmt, 7) : (const unsigned char*)"");
        const char *svce_h = (const char*)(p_sqlite3_column_text ? p_sqlite3_column_text(stmt, 8) : (const unsigned char*)"");
        const char *gena_h = (const char*)(p_sqlite3_column_text ? p_sqlite3_column_text(stmt, 9) : (const unsigned char*)"");
        const char *data_h = (const char*)(p_sqlite3_column_text ? p_sqlite3_column_text(stmt, 10) : (const unsigned char*)"");

        if (total_rows > 0) fputs(",\n", fout);
        fprintf(fout,
            "  {\"cdat\": %.6f, \"mdat\": %.6f, \"agrp\": \"%s\", \"pdmn\": \"%s\", "
            "\"sync\": %d, \"tomb\": %d, \"sha1\": \"%s\", \"acct_hex\": \"%s\", "
            "\"svce_hex\": \"%s\", \"gena_hex\": \"%s\", \"v_Data\": \"%s\"}",
            cdat, mdat, agrp ? agrp : "", pdmn ? pdmn : "", sync, tomb,
            sha1_h ? sha1_h : "", acct_h ? acct_h : "", svce_h ? svce_h : "",
            gena_h ? gena_h : "", data_h ? data_h : "");
        total_rows++;
    }
    fputs("\n]\n", fout);
    fclose(fout);

    p_sqlite3_finalize(stmt);
    p_sqlite3_close(db);
    dlclose(sq);

    if (out_buf) snprintf(out_buf, max_len, "{\"status\":\"success\",\"count\":%d,\"file\":\"%s\"}", total_rows, out_json_path);
    return total_rows;
}

static uint8_t *rrs_read_file_bytes(const char *path, size_t *out_len) {
    *out_len = 0;
    if (!path || access(path, R_OK) != 0) return NULL;
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END);
    long sz = ftell(f);
    if (sz < 0) { fclose(f); return NULL; }
    fseek(f, 0, SEEK_SET);
    uint8_t *buf = (uint8_t *)malloc((size_t)sz + 1);
    if (!buf) { fclose(f); return NULL; }
    size_t rd = (sz > 0) ? fread(buf, 1, (size_t)sz, f) : 0;
    fclose(f);
    buf[rd] = '\0';
    *out_len = rd;
    return buf;
}

static void rrs_dict_set_safe_str(fg_id dict, const char *key, const char *val) {
    fg_id v = fg_nsstr(val ? val : "");
    if (!v) v = fg_nsstr("");
    if (v) nsdict_set_obj(dict, key, v);
}

static int rrs_is_devicecheck_kc_entry(const char *agrp_c, const char *svce_c, const char *acct_c) {
    if (agrp_c && strstr(agrp_c, "com.apple.appattest") != NULL) return 1;
    if (svce_c && (strstr(svce_c, "com.apple.DC.AppAttestAppUUID") != NULL ||
                   strstr(svce_c, "com.apple.DC.DeviceCheckToken") != NULL)) return 1;
    if (acct_c && (strstr(acct_c, "com.apple.DC.AppAttestAppUUID") != NULL ||
                   strstr(acct_c, "com.apple.DC.DeviceCheckToken") != NULL)) return 1;
    return 0;
}

static int rrs_agrp_matches_apps(const char *agrp_c, const char *apps_input) {
    if (!agrp_c || !agrp_c[0]) return 0;
    if (strstr(agrp_c, "TQ62GSZBBR") || strstr(agrp_c, "858FPG75R9") ||
        strstr(agrp_c, "MJ797D8U6F") || strstr(agrp_c, "Bytemod") ||
        strstr(agrp_c, "musically") || strstr(agrp_c, "bytedance") || strstr(agrp_c, "tiktok")) {
        return 1;
    }
    if (!apps_input || !apps_input[0]) return 0;
    char tmp[2048];
    snprintf(tmp, sizeof(tmp), "%s", apps_input);
    char *sp = NULL;
    char *tok = strtok_r(tmp, ",; \t\r\n", &sp);
    while (tok) {
        char clean[128];
        snprintf(clean, sizeof(clean), "%s", tok);
        char *h = strchr(clean, '#');
        if (h) *h = '\0';
        if (clean[0] && strstr(agrp_c, clean) != NULL) return 1;
        tok = strtok_r(NULL, ",; \t\r\n", &sp);
    }
    return 0;
}

// Build XML plist bytes for keychain.plist (Member 3 of SytemFile, 13-key US-110/US-111/bkt-* schema via Security.framework)
static uint8_t *rrs_build_keychain_bplist(const char *apps_input, size_t *out_len) {
    *out_len = 0;
    const char *live_kc_plist = "/private/var/mobile/Library/Preferences/keychain.plist";
    if (!init_foundation_objc()) return NULL;
    void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;

    fg_id clsData = g_fg_objc.getClass("NSData");
    fg_id clsDate = g_fg_objc.getClass("NSDate");
    fg_SEL selDataBytes = g_fg_objc.sel("dataWithBytes:length:");
    fg_SEL selDateRef   = g_fg_objc.sel("dateWithTimeIntervalSinceReferenceDate:");
    fg_SEL selBytes     = g_fg_objc.sel("bytes");
    fg_SEL selLen       = g_fg_objc.sel("length");

    fg_id root = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(g_fg_objc.clsMutDict, g_fg_objc.selDictEmpty);
    fg_id genp_arr = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(g_fg_objc.clsMutArr, g_fg_objc.selArrEmpty);
    fg_id empty_arr = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(g_fg_objc.clsArr, g_fg_objc.selArrEmpty);

    unsigned long db_rows_added = 0;

    // 0. Primary path via Xcode-signed DelInfoKC (real Security.framework + SecAccessControlCopyData)
    {
        char kc_bin[1024];
        snprintf(kc_bin, sizeof(kc_bin), "%s/DelInfoKC", g_app_dir);
        if (access(kc_bin, X_OK) == 0) {
            const char *tmp_dump = "/tmp/delinfokc_dump.plist";
            unlink(tmp_dump);
            char *dargs[] = {kc_bin, "dump", (char *)(apps_input ? apps_input : ""), (char *)tmp_dump, NULL};
            char dout[1024] = {0};
            if (run_child_plain(kc_bin, dargs, dout, sizeof(dout)) == 0 && strstr(dout, "\"status\":\"success\"")) {
                char *p_cnt = strstr(dout, "\"count\":");
                int kc_cnt = p_cnt ? atoi(p_cnt + 8) : 0;
                if (kc_cnt > 0) {
                    size_t dl = 0;
                    uint8_t *db = rrs_read_file_bytes(tmp_dump, &dl);
                    unlink(tmp_dump);
                    if (db && dl > 0) {
                        const char *live_kc = "/private/var/mobile/Library/Preferences/keychain.plist";
                        FILE *fk = fopen(live_kc, "wb");
                        if (fk) {
                            fwrite(db, 1, dl, fk);
                            fclose(fk);
                            chmod(live_kc, 0666);
                            chown(live_kc, 501, 501);
                        }
                        *out_len = dl;
                        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
                        return db;
                    }
                    if (db) free(db);
                } else {
                    unlink(tmp_dump);
                }
            }
        }
    }

    // 1. Fallback path: SecItemCopyMatching + SecAccessControlCopyData
    void *sec_fw = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW);
    if (sec_fw) {
        int (*p_SecItemCopyMatching)(fg_id, fg_id *) =
            (int (*)(fg_id, fg_id *))dlsym(sec_fw, "SecItemCopyMatching");
        fg_id (*p_SecAccessControlCopyData)(fg_id) =
            (fg_id (*)(fg_id))dlsym(sec_fw, "SecAccessControlCopyData");

        if (p_SecItemCopyMatching) {
            char groups[32][128];
            int num_groups = 0;
            strcpy(groups[num_groups++], "TQ62GSZBBR.*");
            strcpy(groups[num_groups++], "TQ62GSZBBR.com.zhiliaoapp.musically");
            strcpy(groups[num_groups++], "858FPG75R9.*");
            strcpy(groups[num_groups++], "MJ797D8U6F.com.ss.iphone.ugc.Ame");
            strcpy(groups[num_groups++], "MJ797D8U6F.com.chainlogin");
            strcpy(groups[num_groups++], "com.zhiliaoapp.musically");
            if (apps_input && apps_input[0]) {
                char tmp[2048];
                snprintf(tmp, sizeof(tmp), "%s", apps_input);
                char *sp = NULL;
                char *tok = strtok_r(tmp, ",; \t\r\n", &sp);
                while (tok && num_groups < 28) {
                    char clean_tok[128];
                    snprintf(clean_tok, sizeof(clean_tok), "%s", tok);
                    char *h = strchr(clean_tok, '#');
                    if (h) *h = '\0';
                    if (clean_tok[0] && strstr(clean_tok, "musically") == NULL) {
                        snprintf(groups[num_groups++], 128, "%s", clean_tok);
                        snprintf(groups[num_groups++], 128, "*.%s", clean_tok);
                    }
                    tok = strtok_r(NULL, ",; \t\r\n", &sp);
                }
            }
            strcpy(groups[num_groups++], ""); // Final pass without agrp filter

            fg_id yes_num = ((fg_id (*)(fg_id, fg_SEL, signed char))g_fg_objc.msg)(g_fg_objc.clsNum, g_fg_objc.selNumBool, 1);
            const char *copy_keys[12] = {
                "acct", "agrp", "cdat", "gena", "mdat", "musr",
                "pdmn", "sha1", "svce", "sync", "tomb", "v_Data"
            };

            for (int g = 0; g < num_groups; g++) {
                if (g == num_groups - 1 && db_rows_added > 0) break;
                fg_id query = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(g_fg_objc.clsMutDict, g_fg_objc.selDictEmpty);
                nsdict_set_str(query, "class", "genp");
                nsdict_set_str(query, "m_Limit", "m_LimitAll");
                nsdict_set_str(query, "sync", "syna");
                if (groups[g][0] != '\0') {
                    nsdict_set_str(query, "agrp", groups[g]);
                }
                if (yes_num) {
                    nsdict_set_obj(query, "r_Attributes", yes_num);
                    nsdict_set_obj(query, "r_Data", yes_num);
                }
                fg_id items = NULL;
                int s_rc = p_SecItemCopyMatching(query, &items);
                if (s_rc == 0 && items) {
                    unsigned long cnt = ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(items, g_fg_objc.selCount);
                    for (unsigned long i = 0; i < cnt; i++) {
                        fg_id it = ((fg_id (*)(fg_id, fg_SEL, unsigned long))g_fg_objc.msg)(items, g_fg_objc.selObjAtIdx, i);
                        if (!it) continue;
                        char agrp_buf[256] = {0}, svce_buf[256] = {0}, acct_buf[256] = {0};
                        nsdict_get_cstr(it, "agrp", agrp_buf, sizeof(agrp_buf));
                        nsdict_get_cstr(it, "svce", svce_buf, sizeof(svce_buf));
                        nsdict_get_cstr(it, "acct", acct_buf, sizeof(acct_buf));
                        if (rrs_is_devicecheck_kc_entry(agrp_buf, svce_buf, acct_buf)) continue;
                        if (!rrs_agrp_matches_apps(agrp_buf, apps_input)) continue;

                        fg_id row = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(g_fg_objc.clsMutDict, g_fg_objc.selDictEmpty);
                        fg_id accc_obj = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(it, g_fg_objc.selObjKey, fg_nsstr("accc"));
                        if (accc_obj && p_SecAccessControlCopyData) {
                            fg_id accc_bk = p_SecAccessControlCopyData(accc_obj);
                            if (accc_bk) nsdict_set_obj(row, "acccBK", accc_bk);
                        }
                        for (int k = 0; k < 12; k++) {
                            fg_id val = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(it, g_fg_objc.selObjKey, fg_nsstr(copy_keys[k]));
                            if (val) {
                                nsdict_set_obj(row, copy_keys[k], val);
                            }
                        }
                        ((void (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(genp_arr, g_fg_objc.selAddObj, row);
                        db_rows_added++;
                    }
                }
            }
        }
        dlclose(sec_fw);
    }

    // 2. Fallback to SQLite only if SecItemCopyMatching returned 0 rows
    void *sq = (db_rows_added == 0) ? dlopen("/usr/lib/libsqlite3.dylib", RTLD_NOW) : NULL;
    if (sq && clsData && clsDate) {
        int (*p_open)(const char *, sqlite3 **) = (int (*)(const char*, sqlite3**))dlsym(sq, "sqlite3_open");
        int (*p_prep)(sqlite3 *, const char *, int, sqlite3_stmt **, const char **) =
            (int (*)(sqlite3*, const char*, int, sqlite3_stmt**, const char**))dlsym(sq, "sqlite3_prepare_v2");
        int (*p_step)(sqlite3_stmt*) = (int (*)(sqlite3_stmt*))dlsym(sq, "sqlite3_step");
        int (*p_fin)(sqlite3_stmt*) = (int (*)(sqlite3_stmt*))dlsym(sq, "sqlite3_finalize");
        int (*p_close)(sqlite3*) = (int (*)(sqlite3*))dlsym(sq, "sqlite3_close");
        double (*p_col_dbl)(sqlite3_stmt*, int) = (double (*)(sqlite3_stmt*, int))dlsym(sq, "sqlite3_column_double");
        int (*p_col_int)(sqlite3_stmt*, int) = (int (*)(sqlite3_stmt*, int))dlsym(sq, "sqlite3_column_int");
        int (*p_col_type)(sqlite3_stmt*, int) = (int (*)(sqlite3_stmt*, int))dlsym(sq, "sqlite3_column_type");
        const unsigned char *(*p_col_txt)(sqlite3_stmt*, int) = (const unsigned char *(*)(sqlite3_stmt*, int))dlsym(sq, "sqlite3_column_text");
        const void *(*p_col_blob)(sqlite3_stmt*, int) = (const void *(*)(sqlite3_stmt*, int))dlsym(sq, "sqlite3_column_blob");
        int (*p_col_bytes)(sqlite3_stmt*, int) = (int (*)(sqlite3_stmt*, int))dlsym(sq, "sqlite3_column_bytes");

        sqlite3 *db = NULL;
        if (p_open && p_prep && p_step && p_fin && p_close && p_open("/private/var/Keychains/keychain-2.db", &db) == 0 && db) {
            char where_c[1536];
            rrs_build_keychain_where(apps_input, where_c, sizeof(where_c));
            char sql[2048];
            snprintf(sql, sizeof(sql),
                "SELECT cdat, mdat, agrp, pdmn, sync, tomb, sha1, acct, svce, gena, data, musr, prot "
                "FROM genp WHERE %s;", where_c);
            sqlite3_stmt *st = NULL;
            if (p_prep(db, sql, -1, &st, NULL) == 0 && st) {
                static const uint8_t zbyte = 0;
                while (p_step(st) == 100) {
                    fg_id row = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(g_fg_objc.clsMutDict, g_fg_objc.selDictEmpty);
                    double cdat = p_col_dbl ? p_col_dbl(st, 0) : 0.0;
                    double mdat = p_col_dbl ? p_col_dbl(st, 1) : 0.0;
                    const char *agrp = (const char *)(p_col_txt ? p_col_txt(st, 2) : NULL);
                    const char *pdmn = (const char *)(p_col_txt ? p_col_txt(st, 3) : NULL);
                    int sync_v = p_col_int ? p_col_int(st, 4) : 0;
                    int tomb_v = p_col_int ? p_col_int(st, 5) : 0;

                    const void *sha1_b = p_col_blob ? p_col_blob(st, 6) : NULL;
                    int sha1_l = p_col_bytes ? p_col_bytes(st, 6) : 0;
                    int acct_type = p_col_type ? p_col_type(st, 7) : 3;
                    const void *acct_b = p_col_blob ? p_col_blob(st, 7) : NULL;
                    int acct_l = p_col_bytes ? p_col_bytes(st, 7) : 0;
                    const char *acct_s = (const char *)(p_col_txt ? p_col_txt(st, 7) : NULL);
                    const char *svce_s = (const char *)(p_col_txt ? p_col_txt(st, 8) : NULL);
                    const char *gena_s = (const char *)(p_col_txt ? p_col_txt(st, 9) : NULL);
                    const void *data_b = p_col_blob ? p_col_blob(st, 10) : NULL;
                    int data_l = p_col_bytes ? p_col_bytes(st, 10) : 0;
                    const void *musr_b = p_col_blob ? p_col_blob(st, 11) : NULL;
                    int musr_l = p_col_bytes ? p_col_bytes(st, 11) : 0;
                    const void *prot_b = p_col_blob ? p_col_blob(st, 12) : NULL;
                    int prot_l = p_col_bytes ? p_col_bytes(st, 12) : 0;

                    fg_id d_cdat = ((fg_id (*)(fg_id, fg_SEL, double))g_fg_objc.msg)(clsDate, selDateRef, cdat);
                    fg_id d_mdat = ((fg_id (*)(fg_id, fg_SEL, double))g_fg_objc.msg)(clsDate, selDateRef, mdat);
                    fg_id d_sha1 = ((fg_id (*)(fg_id, fg_SEL, const void *, unsigned long))g_fg_objc.msg)(clsData, selDataBytes, sha1_b ? sha1_b : &zbyte, (unsigned long)(sha1_b ? sha1_l : 0));
                    fg_id d_data = ((fg_id (*)(fg_id, fg_SEL, const void *, unsigned long))g_fg_objc.msg)(clsData, selDataBytes, data_b ? data_b : &zbyte, (unsigned long)(data_b ? data_l : 0));
                    fg_id d_musr = ((fg_id (*)(fg_id, fg_SEL, const void *, unsigned long))g_fg_objc.msg)(clsData, selDataBytes, musr_b ? musr_b : &zbyte, (unsigned long)(musr_b ? musr_l : 0));
                    fg_id d_accc = ((fg_id (*)(fg_id, fg_SEL, const void *, unsigned long))g_fg_objc.msg)(clsData, selDataBytes, prot_b ? prot_b : &zbyte, (unsigned long)(prot_b ? prot_l : 0));

                    if (d_accc) nsdict_set_obj(row, "acccBK", d_accc);
                    if (acct_type == 4 && acct_b) {
                        fg_id d_acct = ((fg_id (*)(fg_id, fg_SEL, const void *, unsigned long))g_fg_objc.msg)(clsData, selDataBytes, acct_b, (unsigned long)acct_l);
                        if (d_acct) nsdict_set_obj(row, "acct", d_acct);
                    } else {
                        rrs_dict_set_safe_str(row, "acct", acct_s);
                    }
                    rrs_dict_set_safe_str(row, "agrp", agrp ? agrp : "TQ62GSZBBR.*");
                    if (d_cdat) nsdict_set_obj(row, "cdat", d_cdat);
                    rrs_dict_set_safe_str(row, "gena", gena_s);
                    if (d_mdat) nsdict_set_obj(row, "mdat", d_mdat);
                    if (d_musr) nsdict_set_obj(row, "musr", d_musr);
                    rrs_dict_set_safe_str(row, "pdmn", pdmn ? pdmn : "dku");
                    if (d_sha1) nsdict_set_obj(row, "sha1", d_sha1);
                    rrs_dict_set_safe_str(row, "svce", svce_s);
                    nsdict_set_ll(row,  "sync", (long long)sync_v);
                    nsdict_set_ll(row,  "tomb", (long long)tomb_v);
                    if (d_data) nsdict_set_obj(row, "v_Data", d_data);

                    ((void (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(genp_arr, g_fg_objc.selAddObj, row);
                    db_rows_added++;
                }
                p_fin(st);
            }
            p_close(db);
        }
        if (sq) dlclose(sq);
    }

    // Fallback to live /private/var/mobile/Library/Preferences/keychain.plist only if DB had 0 rows
    if (db_rows_added == 0 && access(live_kc_plist, R_OK) == 0) {
        fg_id nsP = fg_nsstr(live_kc_plist);
        fg_id dict = nsP ? ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(g_fg_objc.clsDict, g_fg_objc.selDictFile, nsP) : NULL;
        if (dict) {
            fg_id gArr = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(dict, g_fg_objc.selObjKey, fg_nsstr("genp"));
            unsigned long g_cnt = gArr ? ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(gArr, g_fg_objc.selCount) : 0;
            if (g_cnt > 0) {
                if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
                uint8_t *existing = rrs_read_file_bytes(live_kc_plist, out_len);
                if (existing && *out_len > 0) return existing;
                if (existing) free(existing);
                return NULL;
            }
        }
    }

    nsdict_set_obj(root, "cert", empty_arr);
    nsdict_set_obj(root, "genp", genp_arr);
    nsdict_set_obj(root, "inet", empty_arr);
    nsdict_set_obj(root, "keys", empty_arr);

    // Format 100UL = NSPropertyListXMLFormat_v1_0 matching US-111 & bkt-* XoaInfo.app!
    fg_id nsData = ((fg_id (*)(fg_id, fg_SEL, fg_id, unsigned long, unsigned long, void **))g_fg_objc.msg)(
        g_fg_objc.clsPropSer, g_fg_objc.selDataWithPlist, root, 100UL, 0UL, NULL);
    uint8_t *out = NULL;
    if (nsData && selBytes && selLen) {
        unsigned long l = ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(nsData, selLen);
        const void *ptr = ((const void *(*)(fg_id, fg_SEL))g_fg_objc.msg)(nsData, selBytes);
        if (ptr && l > 0) {
            out = (uint8_t *)malloc(l);
            if (out) {
                memcpy(out, ptr, l);
                *out_len = (size_t)l;
                // Also sync to /private/var/mobile/Library/Preferences/keychain.plist
                FILE *fk = fopen(live_kc_plist, "wb");
                if (fk) {
                    fwrite(out, 1, l, fk);
                    fclose(fk);
                    chmod(live_kc_plist, 0666);
                    chown(live_kc_plist, 501, 501);
                }
            }
        }
    }
    if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    return out;
}

static int restore_keychain_plist_to_db(const char *kc_plist_path, const char *apps_input) {
    if (!kc_plist_path || access(kc_plist_path, R_OK) != 0 || !init_foundation_objc()) return 0;

    void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
    fg_id nsP = fg_nsstr(kc_plist_path);
    fg_id dict = nsP ? ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(g_fg_objc.clsDict, g_fg_objc.selDictFile, nsP) : NULL;
    fg_id gArr = dict ? ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(dict, g_fg_objc.selObjKey, fg_nsstr("genp")) : NULL;
    unsigned long g_cnt = gArr ? ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(gArr, g_fg_objc.selCount) : 0;
    if (g_cnt == 0) {
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
        return 0;
    }

    // 1. Clean existing target app Keychain items first via DelInfoKC
    char kc_clean_buf[512];
    clean_apps_keychain(apps_input, kc_clean_buf, sizeof(kc_clean_buf));

    // 2. Primary Restore via Xcode-signed DelInfoKC (SecAccessControlCreateFromData + SecItemAdd)
    {
        char kc_bin[1024];
        snprintf(kc_bin, sizeof(kc_bin), "%s/DelInfoKC", g_app_dir);
        if (access(kc_bin, X_OK) == 0) {
            char *rargs[] = {kc_bin, "restore", (char *)kc_plist_path, NULL};
            char rout[1024] = {0};
            if (run_child_plain(kc_bin, rargs, rout, sizeof(rout)) == 0) {
                char *p_add = strstr(rout, "\"added\":");
                if (p_add) {
                    int n_add = atoi(p_add + 8);
                    if (n_add > 0) {
                        unlink(kc_plist_path);
                        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
                        return n_add;
                    }
                }
            }
        }
    }

    // 3. Fallback Restore via Security.framework
    int sec_added = 0;
    void *sec_fw = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW);
    if (sec_fw) {
        int (*p_SecItemAdd)(fg_id, fg_id *) =
            (int (*)(fg_id, fg_id *))dlsym(sec_fw, "SecItemAdd");
        int (*p_SecItemDelete)(fg_id) =
            (int (*)(fg_id))dlsym(sec_fw, "SecItemDelete");
        fg_id (*p_SecAccessControlCreateFromData)(void *, fg_id, void **) =
            (fg_id (*)(void *, fg_id, void **))dlsym(sec_fw, "SecAccessControlCreateFromData");

        if (p_SecItemAdd) {
            const char *add_keys[8] = {"acct", "agrp", "gena", "musr", "pdmn", "svce", "sync", "v_Data"};
            for (unsigned long i = 0; i < g_cnt; i++) {
                fg_id row = ((fg_id (*)(fg_id, fg_SEL, unsigned long))g_fg_objc.msg)(gArr, g_fg_objc.selObjAtIdx, i);
                if (!row) continue;
                {
                    char r_agrp[256] = {0}, r_svce[256] = {0}, r_acct[256] = {0};
                    nsdict_get_cstr(row, "agrp", r_agrp, sizeof(r_agrp));
                    nsdict_get_cstr(row, "svce", r_svce, sizeof(r_svce));
                    nsdict_get_cstr(row, "acct", r_acct, sizeof(r_acct));
                    if (rrs_is_devicecheck_kc_entry(r_agrp, r_svce, r_acct)) continue;
                }

                fg_id item_d = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(g_fg_objc.clsMutDict, g_fg_objc.selDictEmpty);
                nsdict_set_str(item_d, "class", "genp");
                for (int k = 0; k < 8; k++) {
                    fg_id v = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr(add_keys[k]));
                    if (v) nsdict_set_obj(item_d, add_keys[k], v);
                }

                if (p_SecItemDelete) {
                    fg_id del_q = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(g_fg_objc.clsMutDict, g_fg_objc.selDictEmpty);
                    nsdict_set_str(del_q, "class", "genp");
                    fg_id v_agrp = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr("agrp"));
                    fg_id v_svce = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr("svce"));
                    fg_id v_acct = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr("acct"));
                    if (v_agrp) nsdict_set_obj(del_q, "agrp", v_agrp);
                    if (v_svce) nsdict_set_obj(del_q, "svce", v_svce);
                    if (v_acct) nsdict_set_obj(del_q, "acct", v_acct);
                    p_SecItemDelete(del_q);
                }

                fg_id accc_bk = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr("acccBK"));
                int rc_add = -1;
                if (accc_bk && p_SecAccessControlCreateFromData) {
                    void *err_ref = NULL;
                    fg_id accc_ref = p_SecAccessControlCreateFromData(NULL, accc_bk, &err_ref);
                    if (accc_ref) {
                        nsdict_set_obj(item_d, "accc", accc_ref);
                        rc_add = p_SecItemAdd(item_d, NULL);
                        if (rc_add != 0 && g_fg_objc.selRemKey) {
                            ((void (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(item_d, g_fg_objc.selRemKey, fg_nsstr("accc"));
                        }
                    }
                }
                if (rc_add != 0) {
                    rc_add = p_SecItemAdd(item_d, NULL);
                }
                if (rc_add == 0) {
                    sec_added++;
                }
            }
        }
        dlclose(sec_fw);
    }

    if (sec_added > 0) {
        unlink(kc_plist_path);
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
        return sec_added;
    }

    void *sq = dlopen("/usr/lib/libsqlite3.dylib", RTLD_NOW);
    if (!sq) {
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
        return -1;
    }

    void *cc_lib = dlopen("/usr/lib/system/libcommonCrypto.dylib", RTLD_NOW);
    unsigned char *(*p_CC_SHA1)(const void *, uint32_t, unsigned char *) =
        cc_lib ? (unsigned char *(*)(const void *, uint32_t, unsigned char *))dlsym(cc_lib, "CC_SHA1") : NULL;

    int (*p_open)(const char *, sqlite3 **) = (int (*)(const char*, sqlite3**))dlsym(sq, "sqlite3_open");
    int (*p_exec)(sqlite3 *, const char *, void*, void*, char **) = (int (*)(sqlite3*, const char*, void*, void*, char**))dlsym(sq, "sqlite3_exec");
    int (*p_prep)(sqlite3 *, const char *, int, sqlite3_stmt **, const char **) =
        (int (*)(sqlite3*, const char*, int, sqlite3_stmt**, const char**))dlsym(sq, "sqlite3_prepare_v2");
    int (*p_step)(sqlite3_stmt*) = (int (*)(sqlite3_stmt*))dlsym(sq, "sqlite3_step");
    int (*p_reset)(sqlite3_stmt*) = (int (*)(sqlite3_stmt*))dlsym(sq, "sqlite3_reset");
    int (*p_fin)(sqlite3_stmt*) = (int (*)(sqlite3_stmt*))dlsym(sq, "sqlite3_finalize");
    int (*p_close)(sqlite3*) = (int (*)(sqlite3*))dlsym(sq, "sqlite3_close");
    int (*p_bind_dbl)(sqlite3_stmt*, int, double) = (int (*)(sqlite3_stmt*, int, double))dlsym(sq, "sqlite3_bind_double");
    int (*p_bind_int)(sqlite3_stmt*, int, int) = (int (*)(sqlite3_stmt*, int, int))dlsym(sq, "sqlite3_bind_int");
    int (*p_bind_txt)(sqlite3_stmt*, int, const char*, int, void(*)(void*)) =
        (int (*)(sqlite3_stmt*, int, const char*, int, void(*)(void*)))dlsym(sq, "sqlite3_bind_text");
    int (*p_bind_blob)(sqlite3_stmt*, int, const void*, int, void(*)(void*)) =
        (int (*)(sqlite3_stmt*, int, const void*, int, void(*)(void*)))dlsym(sq, "sqlite3_bind_blob");

    int inserted = 0;
    sqlite3 *db = NULL;
    if (p_open && p_exec && p_prep && p_step && p_reset && p_fin && p_close &&
        p_bind_dbl && p_bind_int && p_bind_txt && p_bind_blob &&
        p_open("/private/var/Keychains/keychain-2.db", &db) == 0 && db) {

        char where_c[1536];
        rrs_build_keychain_where(apps_input, where_c, sizeof(where_c));
        char del_sql[2048];
        snprintf(del_sql, sizeof(del_sql), "DELETE FROM genp WHERE %s;", where_c);
        p_exec(db, del_sql, NULL, NULL, NULL);

        const char *ins_sql =
            "INSERT OR REPLACE INTO genp "
            "(cdat, mdat, agrp, pdmn, sync, tomb, sha1, acct, svce, gena, data, musr, prot, persistref, clip, UUID) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?);";
        sqlite3_stmt *st = NULL;
        if (p_prep(db, ins_sql, -1, &st, NULL) == 0 && st) {
            fg_SEL selTimeRef = g_fg_objc.sel("timeIntervalSinceReferenceDate");
            fg_SEL selBytes   = g_fg_objc.sel("bytes");
            fg_SEL selLen     = g_fg_objc.sel("length");
            fg_SEL selIntVal  = g_fg_objc.sel("intValue");
            fg_SEL selResp    = g_fg_objc.sel("respondsToSelector:");
            static const uint8_t zbyte = 0;

            for (unsigned long i = 0; i < g_cnt; i++) {
                fg_id row = ((fg_id (*)(fg_id, fg_SEL, unsigned long))g_fg_objc.msg)(gArr, g_fg_objc.selObjAtIdx, i);
                if (!row) continue;

                fg_id o_cdat = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr("cdat"));
                fg_id o_mdat = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr("mdat"));
                double cdat = (o_cdat && selTimeRef && ((signed char (*)(fg_id, fg_SEL, fg_SEL))g_fg_objc.msg)(o_cdat, selResp, selTimeRef))
                              ? ((double (*)(fg_id, fg_SEL))g_fg_objc.msg)(o_cdat, selTimeRef) : 783190000.0;
                double mdat = (o_mdat && selTimeRef && ((signed char (*)(fg_id, fg_SEL, fg_SEL))g_fg_objc.msg)(o_mdat, selResp, selTimeRef))
                              ? ((double (*)(fg_id, fg_SEL))g_fg_objc.msg)(o_mdat, selTimeRef) : cdat;

                char agrp_s[128] = "TQ62GSZBBR.*", pdmn_s[32] = "dku", svce_s[256] = "", gena_s[256] = "";
                nsdict_get_cstr(row, "agrp", agrp_s, sizeof(agrp_s));
                nsdict_get_cstr(row, "pdmn", pdmn_s, sizeof(pdmn_s));
                nsdict_get_cstr(row, "svce", svce_s, sizeof(svce_s));
                nsdict_get_cstr(row, "gena", gena_s, sizeof(gena_s));
                if (rrs_is_devicecheck_kc_entry(agrp_s, svce_s, NULL)) continue;

                fg_id o_sync = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr("sync"));
                fg_id o_tomb = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr("tomb"));
                int sync_v = (o_sync && selIntVal && ((signed char (*)(fg_id, fg_SEL, fg_SEL))g_fg_objc.msg)(o_sync, selResp, selIntVal))
                             ? ((int (*)(fg_id, fg_SEL))g_fg_objc.msg)(o_sync, selIntVal) : 0;
                int tomb_v = (o_tomb && selIntVal && ((signed char (*)(fg_id, fg_SEL, fg_SEL))g_fg_objc.msg)(o_tomb, selResp, selIntVal))
                             ? ((int (*)(fg_id, fg_SEL))g_fg_objc.msg)(o_tomb, selIntVal) : 0;

                fg_id o_sha1 = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr("sha1"));
                fg_id o_acct = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr("acct"));
                fg_id o_data = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr("v_Data"));
                fg_id o_musr = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr("musr"));
                fg_id o_prot = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(row, g_fg_objc.selObjKey, fg_nsstr("acccBK"));

                const void *sha1_p = (o_sha1 && selBytes && ((signed char (*)(fg_id, fg_SEL, fg_SEL))g_fg_objc.msg)(o_sha1, selResp, selBytes))
                                     ? ((const void *(*)(fg_id, fg_SEL))g_fg_objc.msg)(o_sha1, selBytes) : &zbyte;
                int sha1_l = (o_sha1 && selLen && ((signed char (*)(fg_id, fg_SEL, fg_SEL))g_fg_objc.msg)(o_sha1, selResp, selLen))
                             ? (int)((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(o_sha1, selLen) : 0;

                const void *data_p = (o_data && selBytes && ((signed char (*)(fg_id, fg_SEL, fg_SEL))g_fg_objc.msg)(o_data, selResp, selBytes))
                                     ? ((const void *(*)(fg_id, fg_SEL))g_fg_objc.msg)(o_data, selBytes) : &zbyte;
                int data_l = (o_data && selLen && ((signed char (*)(fg_id, fg_SEL, fg_SEL))g_fg_objc.msg)(o_data, selResp, selLen))
                             ? (int)((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(o_data, selLen) : 0;

                const void *musr_p = (o_musr && selBytes && ((signed char (*)(fg_id, fg_SEL, fg_SEL))g_fg_objc.msg)(o_musr, selResp, selBytes))
                                     ? ((const void *(*)(fg_id, fg_SEL))g_fg_objc.msg)(o_musr, selBytes) : &zbyte;
                int musr_l = (o_musr && selLen && ((signed char (*)(fg_id, fg_SEL, fg_SEL))g_fg_objc.msg)(o_musr, selResp, selLen))
                             ? (int)((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(o_musr, selLen) : 0;

                const void *prot_p = (o_prot && selBytes && ((signed char (*)(fg_id, fg_SEL, fg_SEL))g_fg_objc.msg)(o_prot, selResp, selBytes))
                                     ? ((const void *(*)(fg_id, fg_SEL))g_fg_objc.msg)(o_prot, selBytes) : &zbyte;
                int prot_l = (o_prot && selLen && ((signed char (*)(fg_id, fg_SEL, fg_SEL))g_fg_objc.msg)(o_prot, selResp, selLen))
                             ? (int)((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(o_prot, selLen) : 0;

                uint32_t pref_blob[4] = {arc4random(), arc4random(), arc4random(), arc4random()};
                char uuid_s[40];
                snprintf(uuid_s, sizeof(uuid_s), "%08X-%04X-4%03X-%04X-%08X%04X",
                         arc4random(), arc4random() & 0xFFFF, arc4random() & 0xFFF,
                         (arc4random() & 0x3FFF) | 0x8000, arc4random(), arc4random() & 0xFFFF);

                p_reset(st);
                p_bind_dbl(st, 1, cdat);
                p_bind_dbl(st, 2, mdat);
                p_bind_txt(st, 3, agrp_s, -1, NULL);
                p_bind_txt(st, 4, pdmn_s, -1, NULL);
                p_bind_int(st, 5, sync_v);
                p_bind_int(st, 6, tomb_v);
                p_bind_blob(st, 7, sha1_p ? sha1_p : &zbyte, sha1_l, NULL);

                unsigned char acct_sha1[20] = {0}, svce_sha1[20] = {0}, gena_sha1[20] = {0};
                if (o_acct && selBytes && ((signed char (*)(fg_id, fg_SEL, fg_SEL))g_fg_objc.msg)(o_acct, selResp, selBytes)) {
                    const void *ab = ((const void *(*)(fg_id, fg_SEL))g_fg_objc.msg)(o_acct, selBytes);
                    int al = (int)((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(o_acct, selLen);
                    if (p_CC_SHA1 && ab && al > 0) {
                        p_CC_SHA1(ab, (uint32_t)al, acct_sha1);
                        p_bind_blob(st, 8, acct_sha1, 20, NULL);
                    } else {
                        p_bind_blob(st, 8, ab ? ab : &zbyte, al, NULL);
                    }
                } else {
                    char acct_s[256] = "";
                    nsdict_get_cstr(row, "acct", acct_s, sizeof(acct_s));
                    if (p_CC_SHA1) {
                        p_CC_SHA1(acct_s, (uint32_t)strlen(acct_s), acct_sha1);
                        p_bind_blob(st, 8, acct_sha1, 20, NULL);
                    } else {
                        p_bind_txt(st, 8, acct_s, -1, NULL);
                    }
                }

                if (p_CC_SHA1) {
                    p_CC_SHA1(svce_s, (uint32_t)strlen(svce_s), svce_sha1);
                    p_bind_blob(st, 9, svce_sha1, 20, NULL);
                    if (gena_s[0]) {
                        p_CC_SHA1(gena_s, (uint32_t)strlen(gena_s), gena_sha1);
                        p_bind_blob(st, 10, gena_sha1, 20, NULL);
                    } else {
                        p_bind_blob(st, 10, &zbyte, 0, NULL);
                    }
                } else {
                    p_bind_txt(st, 9, svce_s, -1, NULL);
                    p_bind_txt(st, 10, gena_s, -1, NULL);
                }
                p_bind_blob(st, 11, data_p ? data_p : &zbyte, data_l, NULL);
                p_bind_blob(st, 12, musr_p ? musr_p : &zbyte, musr_l, NULL);
                p_bind_blob(st, 13, prot_p ? prot_p : &zbyte, prot_l, NULL);
                p_bind_blob(st, 14, pref_blob, (int)sizeof(pref_blob), NULL);
                p_bind_txt(st, 15, uuid_s, -1, NULL);

                if (p_step(st) == 101) {
                    inserted++;
                }
            }
            p_fin(st);
        }
        p_exec(db, "PRAGMA wal_checkpoint(TRUNCATE);", NULL, NULL, NULL);
        p_close(db);
        fix_keychain_db_ownership();
    }
    unlink(kc_plist_path);
    if (cc_lib) dlclose(cc_lib);
    dlclose(sq);
    if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    if (inserted > 0) {
        kill_process_by_name("securityd");
    }
    return inserted;
}

static void rrs_find_lsd_plist_path(char *out_path, size_t max_sz) {
    snprintf(out_path, max_sz, "/private/var/containers/Shared/SystemGroup/3B78978B-78AC-41BB-8748-4F198DBB3D9A/Library/Caches/com.apple.lsdidentifiers.plist");
    if (access(out_path, R_OK) == 0) return;
    DIR *d = opendir("/private/var/containers/Shared/SystemGroup");
    if (!d) return;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (de->d_name[0] == '.') continue;
        char cand[512];
        snprintf(cand, sizeof(cand), "/private/var/containers/Shared/SystemGroup/%s/Library/Caches/com.apple.lsdidentifiers.plist", de->d_name);
        if (access(cand, R_OK) == 0) {
            snprintf(out_path, max_sz, "%s", cand);
            break;
        }
    }
    closedir(d);
}

static void rrs_get_lsd_advertiser_hex32(char *out_hex32, size_t max_sz) {
    out_hex32[0] = '\0';
    char lsd_p[512];
    rrs_find_lsd_plist_path(lsd_p, sizeof(lsd_p));
    if (access(lsd_p, R_OK) == 0 && init_foundation_objc()) {
        void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
        fg_id d = load_or_create_mutable_plist(lsd_p, NULL);
        char adv_uuid[64] = {0};
        if (d && nsdict_get_cstr(d, "LSAdvertiserIdentifier", adv_uuid, sizeof(adv_uuid))) {
            size_t j = 0;
            for (size_t i = 0; adv_uuid[i] != '\0' && j + 1 < max_sz; i++) {
                if (adv_uuid[i] != '-') {
                    out_hex32[j++] = (char)tolower((unsigned char)adv_uuid[i]);
                }
            }
            out_hex32[j] = '\0';
        }
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    }
    if (strlen(out_hex32) != 32) {
        snprintf(out_hex32, max_sz, "%08x%08x%08x%08x",
                 (unsigned int)arc4random(), (unsigned int)arc4random(),
                 (unsigned int)arc4random(), (unsigned int)arc4random());
    }
}

static int rrs_should_clear_lsd_vendor_key(const char *ks, int has_tiktok, const char *apps_csv, int *out_is_utility) {
    if (out_is_utility) *out_is_utility = 0;
    if (!ks || !ks[0]) return 0;
    if (strcasestr(ks, "ienthach") || strcasestr(ks, "opa334") || strcasestr(ks, "tigisoftware") ||
        strcasestr(ks, "muffinstore") || strcasestr(ks, "mineek") || strcasestr(ks, "fakeremote") ||
        strcasestr(ks, "Alfie") || strcasestr(ks, "Troll") || strcasestr(ks, "56655Y85AD") ||
        strcasestr(ks, "3QQM7N6NRR") || strcasestr(ks, "notes.3u") || strcasestr(ks, "chaoge") ||
        strcasestr(ks, "fakeinfo") || strcasestr(ks, "deviceprobe")) {
        if (out_is_utility) *out_is_utility = 1;
        return 1;
    }
    if (has_tiktok && (strcasestr(ks, "zhiliaoapp") || strcasestr(ks, "musically") || strcasestr(ks, "tiktok") ||
                       strcasestr(ks, "bytedance") || strcasestr(ks, "ss.iphone") ||
                       strcasestr(ks, "TQ62GSZBBR") || strcasestr(ks, "858FPG75R9") || strcasestr(ks, "MJ797D8U6F"))) {
        return 1;
    }
    if (apps_csv && apps_csv[0]) {
        char tmp_a[2048];
        snprintf(tmp_a, sizeof(tmp_a), "%s", apps_csv);
        char *sp = NULL;
        char *tk = strtok_r(tmp_a, ",; \t\r\n", &sp);
        while (tk) {
            char clean[128];
            snprintf(clean, sizeof(clean), "%s", tk);
            char *h = strchr(clean, '#');
            if (h) *h = '\0';
            char *d1 = strchr(clean, '.');
            char *d2 = d1 ? strchr(d1 + 1, '.') : NULL;
            if (d2) *d2 = '\0';
            if (strlen(clean) >= 5 && strncmp(clean, "com.apple", 9) != 0 && strcasestr(ks, clean) != NULL) {
                return 1;
            }
            tk = strtok_r(NULL, ",; \t\r\n", &sp);
        }
    }
    return 0;
}

// 1:1 XoaInfo.app native LaunchServices XPC rotation (clearAdvertisingIdentifier + removeDeviceIdentifierForVendorName:bundleIdentifier:)
static int rrs_xpc_clear_lsd_identifiers_current_persona(const char *apps_csv) {
    if (!init_foundation_objc()) return 0;
    dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW);
    dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_NOW);

    fg_id clsWS = g_fg_objc.getClass("LSApplicationWorkspace");
    fg_SEL selDefWS = g_fg_objc.sel("defaultWorkspace");
    fg_SEL selClearAd = g_fg_objc.sel("clearAdvertisingIdentifier");
    fg_SEL selRemVid = g_fg_objc.sel("removeDeviceIdentifierForVendorName:bundleIdentifier:");
    if (!clsWS || !selDefWS || !selClearAd || !selRemVid) return 0;

    void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
    fg_id ws = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(clsWS, selDefWS);
    if (!ws) {
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
        return 0;
    }

    // 1. Clear & rotate IDFA natively in lsd RAM + disk (exact XoaInfo.app 0x100322720 & 0x1003238a4)
    ((void (*)(fg_id, fg_SEL))g_fg_objc.msg)(ws, selClearAd);

    int has_tiktok = (!apps_csv || !apps_csv[0] || strstr(apps_csv, "musically") || strstr(apps_csv, "tiktok") || strstr(apps_csv, "ss.iphone")) ? 1 : 0;

    // 2. Enumerate LSVendors in com.apple.lsdidentifiers.plist and remove matching (vendorName, appBundleID) pairs via XPC (exact XoaInfo.app 0x100324e90)
    char lsd_p[512];
    rrs_find_lsd_plist_path(lsd_p, sizeof(lsd_p));
    if (access(lsd_p, R_OK) == 0) {
        fg_id d = load_or_create_mutable_plist(lsd_p, NULL);
        fg_id vendors = d ? ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(d, g_fg_objc.selObjKey, fg_nsstr("LSVendors")) : NULL;
        fg_SEL selAllKeys = g_fg_objc.sel("allKeys");
        fg_id keys_arr = (vendors && selAllKeys &&
                          ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(vendors, g_fg_objc.selIsKind, g_fg_objc.clsDict))
                         ? ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(vendors, selAllKeys) : NULL;
        unsigned long kcnt = keys_arr ? ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(keys_arr, g_fg_objc.selCount) : 0;
        for (unsigned long ki = 0; ki < kcnt; ki++) {
            fg_id kobj = ((fg_id (*)(fg_id, fg_SEL, unsigned long))g_fg_objc.msg)(keys_arr, g_fg_objc.selObjAtIdx, ki);
            const char *ks = kobj ? fg_cstr(kobj) : NULL;
            fg_id vsub = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(vendors, g_fg_objc.selObjKey, kobj);
            fg_id apps_arr = (vsub && ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(vsub, g_fg_objc.selIsKind, g_fg_objc.clsDict))
                             ? ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(vsub, g_fg_objc.selObjKey, fg_nsstr("LSApplications")) : NULL;

            int matched = rrs_should_clear_lsd_vendor_key(ks, has_tiktok, apps_csv, NULL);
            if (!matched && apps_arr && ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(apps_arr, g_fg_objc.selIsKind, g_fg_objc.clsArr)) {
                unsigned long acnt_chk = ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(apps_arr, g_fg_objc.selCount);
                for (unsigned long ai = 0; ai < acnt_chk && !matched; ai++) {
                    fg_id aobj = ((fg_id (*)(fg_id, fg_SEL, unsigned long))g_fg_objc.msg)(apps_arr, g_fg_objc.selObjAtIdx, ai);
                    const char *abid = aobj ? fg_cstr(aobj) : NULL;
                    if (!abid || !abid[0]) continue;
                    if (has_tiktok && (strcasestr(abid, "zhiliaoapp") || strcasestr(abid, "musically") || strcasestr(abid, "ss.iphone"))) {
                        matched = 1;
                    } else if (apps_csv && apps_csv[0] && strcasestr(apps_csv, abid) != NULL) {
                        matched = 1;
                    }
                }
            }
            if (!matched) continue;

            if (apps_arr && ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(apps_arr, g_fg_objc.selIsKind, g_fg_objc.clsArr)) {
                unsigned long acnt = ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(apps_arr, g_fg_objc.selCount);
                for (unsigned long ai = 0; ai < acnt; ai++) {
                    fg_id aobj = ((fg_id (*)(fg_id, fg_SEL, unsigned long))g_fg_objc.msg)(apps_arr, g_fg_objc.selObjAtIdx, ai);
                    if (aobj) {
                        ((void (*)(fg_id, fg_SEL, fg_id, fg_id))g_fg_objc.msg)(ws, selRemVid, kobj, aobj);
                    }
                }
            }
            ((void (*)(fg_id, fg_SEL, fg_id, fg_id))g_fg_objc.msg)(ws, selRemVid, kobj, NULL);
        }
    }

    // 3. Dynamically query LSApplicationProxy.vendorName (matching XoaInfoD) + fallback prefixes/TeamIDs
    fg_id clsProxy = g_fg_objc.getClass("LSApplicationProxy");
    fg_SEL selProxyForId = g_fg_objc.sel("applicationProxyForIdentifier:");
    fg_SEL selVendorName = g_fg_objc.sel("vendorName");
    if (apps_csv && apps_csv[0]) {
        char tmp_b[2048];
        snprintf(tmp_b, sizeof(tmp_b), "%s", apps_csv);
        char *sp = NULL;
        char *tk = strtok_r(tmp_b, ",; \t\r\n", &sp);
        while (tk) {
            while (*tk == ' ') tk++;
            if (tk[0] && strncmp(tk, "com.apple.", 10) != 0) {
                fg_id bidObj = fg_nsstr(tk);
                if (clsProxy && selProxyForId && selVendorName && bidObj) {
                    fg_id proxy = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(clsProxy, selProxyForId, bidObj);
                    fg_id dynVn = proxy ? ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(proxy, selVendorName) : NULL;
                    const char *dynVnStr = dynVn ? fg_cstr(dynVn) : NULL;
                    if (dynVn && dynVnStr && dynVnStr[0]) {
                        ((void (*)(fg_id, fg_SEL, fg_id, fg_id))g_fg_objc.msg)(ws, selRemVid, dynVn, bidObj);
                        ((void (*)(fg_id, fg_SEL, fg_id, fg_id))g_fg_objc.msg)(ws, selRemVid, dynVn, NULL);
                    }
                }
                char pref[128];
                snprintf(pref, sizeof(pref), "%s", tk);
                char *hp = strchr(pref, '#');
                if (hp) *hp = '\0';
                char *d1 = strchr(pref, '.');
                char *d2 = d1 ? strchr(d1 + 1, '.') : NULL;
                if (d2) *d2 = '\0';
                if (strlen(pref) >= 4) {
                    char vname[160];
                    snprintf(vname, sizeof(vname), "BundleID:%s", pref);
                    fg_id vnObj = fg_nsstr(vname);
                    if (vnObj && bidObj) {
                        ((void (*)(fg_id, fg_SEL, fg_id, fg_id))g_fg_objc.msg)(ws, selRemVid, vnObj, bidObj);
                    }
                    if (vnObj) {
                        ((void (*)(fg_id, fg_SEL, fg_id, fg_id))g_fg_objc.msg)(ws, selRemVid, vnObj, NULL);
                    }
                }
                if (has_tiktok) {
                    const char *tt_teams[4] = {"TikTok Ltd.", "TeamID:MJ797D8U6F", "TeamID:TQ62GSZBBR", "TeamID:858FPG75R9"};
                    for (int ti = 0; ti < 4; ti++) {
                        fg_id tnObj = fg_nsstr(tt_teams[ti]);
                        if (tnObj && bidObj) ((void (*)(fg_id, fg_SEL, fg_id, fg_id))g_fg_objc.msg)(ws, selRemVid, tnObj, bidObj);
                        if (tnObj) ((void (*)(fg_id, fg_SEL, fg_id, fg_id))g_fg_objc.msg)(ws, selRemVid, tnObj, NULL);
                    }
                }
            }
            tk = strtok_r(NULL, ",; \t\r\n", &sp);
        }
    }

    if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    return 1;
}

static void rrs_rotate_lsd_identifiers(const char *apps_csv) {
    int xpc_ok = 0;
    // Run under mobile persona (UID 501, persona 1000) matching XoaInfo.app UI process & user app session
    char exe_p[1024];
    snprintf(exe_p, sizeof(exe_p), "%s/FakeInfoCore", get_delinfo_bundle_dir());
    if (access(exe_p, X_OK) == 0) {
        char mout[256] = {0};
        char *margs[] = {exe_p, (char *)"reset_lsd_mobile", (char *)(apps_csv ? apps_csv : ""), NULL};
        if (run_self_mobile(margs, mout, sizeof(mout)) == 0 && strstr(mout, "\"xpc\":1") != NULL) {
            xpc_ok = 1;
        }
    }
    if (rrs_xpc_clear_lsd_identifiers_current_persona(apps_csv)) {
        xpc_ok = 1;
    }
    if (xpc_ok) {
        // Give lsd 50ms to flush its clean XPC update to com.apple.lsdidentifiers.plist without killing lsd!
        usleep(50000);
    }
}

static void rrs_format_ghichu_app_label(const char *bid, char *out_lbl, size_t max_sz) {
    if (strncmp(bid, "com.zhiliaoapp.musically#00", 27) == 0 && bid[27] >= '1' && bid[27] <= '9') {
        snprintf(out_lbl, max_sz, "TikTok%s", bid + 27);
        return;
    }
    if (strcmp(bid, "com.zhiliaoapp.musically") == 0) {
        snprintf(out_lbl, max_sz, "TikTok");
        return;
    }
    const char *hash = strchr(bid, '#');
    if (hash && hash[1]) {
        snprintf(out_lbl, max_sz, "%s", hash + 1);
        return;
    }
    const char *dot = strrchr(bid, '.');
    snprintf(out_lbl, max_sz, "%s", (dot && dot[1]) ? (dot + 1) : bid);
}

// Build authentic dynamic SytemFile (9 members 0..8 + list, ZIP Deflate + ZipCrypto pw "2347612")
static int rrs_build_dynamic_sytemfile(const char *out_sytem_path, const char *note_name, const char *folder_ts, const char *apps_csv, char *out_saved_ip, size_t ip_sz) {
    if (out_saved_ip && ip_sz > 0) out_saved_ip[0] = '\0';
    if (!init_foundation_objc()) return -1;

    const char *master_plist = "/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist";
    char tpl_plist[1024] = {0};
    snprintf(tpl_plist, sizeof(tpl_plist), "%s/XoainfoConfig/com.ienthach.XoaInfoConfig.plist", get_delinfo_bundle_dir());

    void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
    fg_id cfg_dict = load_or_create_mutable_plist(master_plist, tpl_plist);
    uint8_t *m2_cfg_bytes = NULL;
    size_t m2_cfg_len = 0;

    if (cfg_dict) {
        if (out_saved_ip && ip_sz > 0) {
            nsdict_get_cstr(cfg_dict, "IPReset", out_saved_ip, ip_sz);
        }
        nsdict_remove_key(cfg_dict, "SavedAppIDFVs");
        nsdict_set_str(cfg_dict, "GhiChu", note_name ? note_name : "");
        nsdict_set_str(cfg_dict, "LastSaveRRS", folder_ts ? folder_ts : "");
        save_nsdict_as_binary_plist(cfg_dict, master_plist);

        fg_SEL selBytes = g_fg_objc.sel("bytes");
        fg_SEL selLen   = g_fg_objc.sel("length");
        // Format 100UL = NSPropertyListXMLFormat_v1_0 matching US-111 & bkt-* XoaInfo.app!
        fg_id nsData = ((fg_id (*)(fg_id, fg_SEL, fg_id, unsigned long, unsigned long, void **))g_fg_objc.msg)(
            g_fg_objc.clsPropSer, g_fg_objc.selDataWithPlist, cfg_dict, 100UL, 0UL, NULL);
        if (nsData && selBytes && selLen) {
            unsigned long l = ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(nsData, selLen);
            const void *ptr = ((const void *(*)(fg_id, fg_SEL))g_fg_objc.msg)(nsData, selBytes);
            if (ptr && l > 0) {
                m2_cfg_bytes = (uint8_t *)malloc(l);
                if (m2_cfg_bytes) {
                    memcpy(m2_cfg_bytes, ptr, l);
                    m2_cfg_len = (size_t)l;
                }
            }
        }
    }
    if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    if (!m2_cfg_bytes) {
        m2_cfg_bytes = rrs_read_file_bytes(master_plist, &m2_cfg_len);
    }

    // Member 0: Safari Cookies
    char safari_data_p[512] = {0}, safari_cookie_p[1024];
    resolve_ios_app_paths("com.apple.mobilesafari", NULL, 0, safari_data_p, sizeof(safari_data_p), NULL, 0, NULL);
    if (safari_data_p[0]) {
        snprintf(safari_cookie_p, sizeof(safari_cookie_p), "%s/Library/Cookies/Cookies.binarycookies", safari_data_p);
    } else {
        strcpy(safari_cookie_p, "/private/var/mobile/Library/Cookies/Cookies.binarycookies");
    }
    size_t m0_len = 0;
    uint8_t *m0_bytes = rrs_read_file_bytes(safari_cookie_p, &m0_len);
    static const uint8_t empty_cookie[12] = {'c','o','o','k',0,0,0,1,0,0,0,0};

    // Member 1: lsdidentifiers.plist
    char lsd_p[512];
    rrs_find_lsd_plist_path(lsd_p, sizeof(lsd_p));
    size_t m1_len = 0;
    uint8_t *m1_bytes = rrs_read_file_bytes(lsd_p, &m1_len);

    // Member 3: keychain.plist
    size_t m3_len = 0;
    uint8_t *m3_bytes = rrs_build_keychain_bplist(apps_csv, &m3_len);

    // Members 4, 5, 6: Pasteboard
    const char *pb_schema_p = "/private/var/mobile/Library/Caches/com.apple.Pasteboard/Schema.plist";
    char pb_manifest_p[512] = "/private/var/mobile/Library/Caches/com.apple.Pasteboard/eb77e5f8f043896faf63b5041f0fbd121db984dd/Manifest.plist";
    char pb_blob_p[512]     = "/private/var/mobile/Library/Caches/com.apple.Pasteboard/eb77e5f8f043896faf63b5041f0fbd121db984dd/97155ebfbb63345a0ee5537e81a2f7a967d56251";
    DIR *dpb = opendir("/private/var/mobile/Library/Caches/com.apple.Pasteboard");
    if (dpb) {
        struct dirent *de;
        while ((de = readdir(dpb)) != NULL) {
            if (de->d_name[0] == '.' || strcmp(de->d_name, "Schema.plist") == 0) continue;
            char sub_d[512], cand_m[600];
            snprintf(sub_d, sizeof(sub_d), "/private/var/mobile/Library/Caches/com.apple.Pasteboard/%s", de->d_name);
            snprintf(cand_m, sizeof(cand_m), "%s/Manifest.plist", sub_d);
            if (access(cand_m, R_OK) == 0) {
                snprintf(pb_manifest_p, sizeof(pb_manifest_p), "%s", cand_m);
                DIR *d2 = opendir(sub_d);
                if (d2) {
                    struct dirent *de2;
                    while ((de2 = readdir(d2)) != NULL) {
                        if (de2->d_name[0] == '.' || strcmp(de2->d_name, "Manifest.plist") == 0) continue;
                        snprintf(pb_blob_p, sizeof(pb_blob_p), "%s/%s", sub_d, de2->d_name);
                        break;
                    }
                    closedir(d2);
                }
                break;
            }
        }
        closedir(dpb);
    }
    size_t m4_len = 0, m5_len = 0, m6_len = 0;
    uint8_t *m4_bytes = rrs_read_file_bytes(pb_manifest_p, &m4_len);
    uint8_t *m5_bytes = rrs_read_file_bytes(pb_blob_p, &m5_len);
    uint8_t *m6_bytes = rrs_read_file_bytes(pb_schema_p, &m6_len);

    // Members 7, 8: .GlobalPreferences.plist & .GlobalPreferences_m.plist
    const char *gp1_p = "/private/var/mobile/Library/Preferences/.GlobalPreferences.plist";
    const char *gp2_p = "/private/var/mobile/Library/Preferences/.GlobalPreferences_m.plist";
    size_t m7_len = 0, m8_len = 0;
    uint8_t *m7_bytes = rrs_read_file_bytes(gp1_p, &m7_len);
    uint8_t *m8_bytes = rrs_read_file_bytes(gp2_p, &m8_len);

    char list_txt[4096];
    snprintf(list_txt, sizeof(list_txt),
        "%s\n"
        "%s\n"
        "/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist\n"
        "/var/mobile/Library/Preferences/keychain.plist\n"
        "%s\n"
        "%s\n"
        "%s\n"
        "%s\n"
        "%s\n",
        safari_cookie_p, lsd_p, pb_manifest_p, pb_blob_p, pb_schema_p, gp1_p, gp2_p);

    static const uint8_t empty_bplist[42] = {
        'b','p','l','i','s','t','0','0',
        0xd0,0x08,0x00,0x00,0x00,0x00,0x00,0x00,
        0x01,0x01,0x00,0x00,0x00,0x00,0x00,0x00,
        0x00,0x01,0x00,0x00,0x00,0x00,0x00,0x00,
        0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,
        0x00,0x09
    };

    RrsZipInputEntry entries[10] = {
        {"0",    m0_bytes ? m0_bytes : empty_cookie, m0_bytes ? m0_len : sizeof(empty_cookie)},
        {"1",    m1_bytes ? m1_bytes : empty_bplist, m1_bytes ? m1_len : 42},
        {"2",    m2_cfg_bytes ? m2_cfg_bytes : empty_bplist, m2_cfg_bytes ? m2_cfg_len : 42},
        {"3",    m3_bytes ? m3_bytes : empty_bplist, m3_bytes ? m3_len : 42},
        {"4",    m4_bytes ? m4_bytes : empty_bplist, m4_bytes ? m4_len : 42},
        {"5",    m5_bytes ? m5_bytes : (const uint8_t *)"", m5_bytes ? m5_len : 0},
        {"6",    m6_bytes ? m6_bytes : empty_bplist, m6_bytes ? m6_len : 42},
        {"7",    m7_bytes ? m7_bytes : empty_bplist, m7_bytes ? m7_len : 42},
        {"8",    m8_bytes ? m8_bytes : (m7_bytes ? m7_bytes : empty_bplist), m8_bytes ? m8_len : (m7_bytes ? m7_len : 42)},
        {"list", (const uint8_t *)list_txt, strlen(list_txt)}
    };

    int zrc = rrs_write_encrypted_sytemfile(out_sytem_path, "2347612", entries, 10);
    unlink("/private/var/mobile/Library/Preferences/keychain.plist");
    unlink("/var/mobile/Library/Preferences/keychain.plist");

    if (m0_bytes) free(m0_bytes);
    if (m1_bytes) free(m1_bytes);
    if (m2_cfg_bytes) free(m2_cfg_bytes);
    if (m3_bytes) free(m3_bytes);
    if (m4_bytes) free(m4_bytes);
    if (m5_bytes) free(m5_bytes);
    if (m6_bytes) free(m6_bytes);
    if (m7_bytes) free(m7_bytes);
    if (m8_bytes) free(m8_bytes);

    return zrc;
}

static void rrs_graceful_flush_cfprefsd(void) {
    kill_process_by_name_sig("cfprefsd", SIGTERM);
}

static void rrs_heal_truncated_darwin_str(fg_id dict) {
    if (!dict) return;
    char dstr[512] = {0};
    if (!nsdict_get_cstr(dict, "fakeDarwinStr", dstr, sizeof(dstr)) || !dstr[0]) return;
    size_t dlen = strlen(dstr);
    if (dstr[dlen - 1] != '_') return;

    char fmod[64] = {0}, cplat[64] = {0};
    nsdict_get_cstr(dict, "fakeModel", fmod, sizeof(fmod));
    nsdict_get_cstr(dict, "fakeCPUPlatform", cplat, sizeof(cplat));
    const DeviceModel *hm = hw_find_model(fmod);
    const char *chip = (hm && hm->chip && hm->chip[0]) ? hm->chip : cplat;
    if (!chip || !chip[0]) return;

    char chip_up[32] = {0};
    for (size_t i = 0; chip[i] && i + 1 < sizeof(chip_up); i++) {
        chip_up[i] = (char)toupper((unsigned char)chip[i]);
    }
    if (dlen + strlen(chip_up) < sizeof(dstr)) {
        strcat(dstr, chip_up);
        nsdict_set_str(dict, "fakeDarwinStr", dstr);
    }
}

static int rrs_container_has_non_native_resolution(const char *data_p, const char *real_model_id) {
    if (!data_p || !data_p[0] || !init_foundation_objc()) return 0;
    char apm_p[1024];
    snprintf(apm_p, sizeof(apm_p), "%s/Library/Preferences/apm.Heimdallr.userdefaults.plist", data_p);
    if (access(apm_p, R_OK) != 0) return 0;

    int nat_w = 750, nat_h = 1334;
    const DeviceModel *rm = hw_find_model((real_model_id && real_model_id[0]) ? real_model_id : "iPhone12,8");
    if (rm && rm->screen_native_w > 0 && rm->screen_native_h > 0) {
        nat_w = rm->screen_native_w;
        nat_h = rm->screen_native_h;
    }
    char nat_wh[32], nat_hw[32];
    snprintf(nat_wh, sizeof(nat_wh), "%d*%d", nat_w, nat_h);
    snprintf(nat_hw, sizeof(nat_hw), "%d*%d", nat_h, nat_w);

    int non_native = 0;
    void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
    fg_id nsPath = fg_nsstr(apm_p);
    fg_id apmDict = nsPath ? ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(g_fg_objc.clsDict, g_fg_objc.selDictFile, nsPath) : NULL;
    fg_SEL selAllKeys = g_fg_objc.sel("allKeys");
    if (apmDict && selAllKeys) {
        fg_id keys = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(apmDict, selAllKeys);
        unsigned long cnt = keys ? ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(keys, g_fg_objc.selCount) : 0;
        for (unsigned long i = 0; i < cnt; i++) {
            fg_id kobj = ((fg_id (*)(fg_id, fg_SEL, unsigned long))g_fg_objc.msg)(keys, g_fg_objc.selObjAtIdx, i);
            if (!kobj || !((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(kobj, g_fg_objc.selIsKind, g_fg_objc.clsStr)) continue;
            const char *ks = fg_cstr(kobj);
            if (!ks || strncmp(ks, "HMDSDKConfigHeaderInfo_", 23) != 0) continue;
            fg_id sub = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(apmDict, g_fg_objc.selObjKey, kobj);
            if (!sub || !((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(sub, g_fg_objc.selIsKind, g_fg_objc.clsDict)) continue;
            char res_s[64] = {0};
            if (nsdict_get_cstr(sub, "resolution", res_s, sizeof(res_s)) && strchr(res_s, '*') != NULL) {
                if (strcmp(res_s, nat_wh) != 0 && strcmp(res_s, nat_hw) != 0) {
                    non_native = 1;
                    break;
                }
            }
        }
    }
    if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    return non_native;
}

// ============================================================================
// 5. SAVE RRS & SAVE RRS + RESET DATA (SINGLE BRAIN ON IOS)
// ============================================================================
static int execute_save_rrs_reset(const char *cmd, char *out_json, size_t out_sz) {
    // Syntax: "save_rrs:<note>|<retention_apps_csv>"
    //     or: "save_rrs_reset:<note>|<retention_apps_csv>|<reset_directives_kv>"
    int is_auto_reset = (strncmp(cmd, "save_rrs_reset", 14) == 0) ? 1 : 0;
    const char *args_ptr = strchr(cmd, ':');
    char note_name[128] = "US-1";
    char ret_apps_input[2048] = "";
    char settings_extra[4096] = "";

    if (args_ptr) {
        args_ptr++;
        const char *pipe = strchr(args_ptr, '|');
        if (pipe) {
            size_t name_len = (size_t)(pipe - args_ptr);
            if (name_len > sizeof(note_name) - 1) name_len = sizeof(note_name) - 1;
            memcpy(note_name, args_ptr, name_len);
            note_name[name_len] = '\0';

            const char *apps_start = pipe + 1;
            const char *pipe2 = strchr(apps_start, '|');
            if (pipe2) {
                size_t a_len = (size_t)(pipe2 - apps_start);
                if (a_len > sizeof(ret_apps_input) - 1) a_len = sizeof(ret_apps_input) - 1;
                memcpy(ret_apps_input, apps_start, a_len);
                ret_apps_input[a_len] = '\0';
                snprintf(settings_extra, sizeof(settings_extra), "%s", pipe2 + 1);
            } else {
                snprintf(ret_apps_input, sizeof(ret_apps_input), "%s", apps_start);
            }
        } else {
            snprintf(note_name, sizeof(note_name), "%s", args_ptr);
        }
    }

    // Read ListAppRetention (column 2) for RRS backup; fallback to ListAppReset
    if (ret_apps_input[0] == '\0') {
        read_managed_apps_csv(NULL, 0, ret_apps_input, sizeof(ret_apps_input));
        if (ret_apps_input[0] == '\0') {
            read_managed_apps_csv(ret_apps_input, sizeof(ret_apps_input), NULL, 0);
        }
    }

    // Read ListAppReset (column 1) for Reset Data if auto_reset is requested
    char reset_apps_csv[2048] = "";
    if (is_auto_reset) {
        get_kv(settings_extra, "apps", reset_apps_csv, sizeof(reset_apps_csv));
        if (reset_apps_csv[0] == '\0') {
            read_managed_apps_csv(reset_apps_csv, sizeof(reset_apps_csv), NULL, 0);
        }
        if (reset_apps_csv[0] == '\0') {
            snprintf(reset_apps_csv, sizeof(reset_apps_csv), "%s", ret_apps_input);
        }
    }

    // 1. Terminate target apps cleanly via CFBundleExecutable so SQLite WAL & cfprefsd flush to disk
    if (ret_apps_input[0] != '\0') {
        char tmp_k[2048];
        snprintf(tmp_k, sizeof(tmp_k), "%s", ret_apps_input);
        char *sp = NULL;
        char *ktok = strtok_r(tmp_k, ",; \t\r\n", &sp);
        while (ktok) {
            kill_app_by_bundle_id(ktok, NULL);
            ktok = strtok_r(NULL, ",; \t\r\n", &sp);
        }
        kill_webkit_xpc_helpers();
        usleep(120000);
        rrs_graceful_flush_cfprefsd();
        usleep(180000);
        sync();
    }

    // 2. Create timestamped RRS directory /private/var/mobile/Media/XoaInfo/<timestamp>
    struct timeval tv;
    gettimeofday(&tv, NULL);
    char folder_ts[64];
    snprintf(folder_ts, sizeof(folder_ts), "%ld.%06d", (long)tv.tv_sec, (int)tv.tv_usec);

    char profile_dir[512];
    snprintf(profile_dir, sizeof(profile_dir), "/private/var/mobile/Media/XoaInfo/%s", folder_ts);
    ensure_dir_exists(profile_dir);

    // 3. Build dynamic SytemFile (password 2347612) capturing Machine A's XoaInfoConfig + Keychain BEFORE Reset!
    char sytem_out[512], saved_ip_reset[64] = {0};
    snprintf(sytem_out, sizeof(sytem_out), "%s/SytemFile", profile_dir);
    rrs_build_dynamic_sytemfile(sytem_out, note_name, folder_ts, ret_apps_input, saved_ip_reset, sizeof(saved_ip_reset));
    if (saved_ip_reset[0] == '\0') {
        strcpy(saved_ip_reset, "(null)");
    }

    // 4. Pack each Retention App Container into <BundleID>.tar.gzip (exact 7-part USTAR path, excluding XoainfoConfig!)
    int packed_count = 0;
    int total_packed_files = 0;
    char packed_apps_list[2048] = "";
    if (ret_apps_input[0] != '\0') {
        char tmp_p[2048];
        snprintf(tmp_p, sizeof(tmp_p), "%s", ret_apps_input);
        char *sp = NULL;
        char *ptok = strtok_r(tmp_p, ",; \t\r\n", &sp);
        while (ptok) {
            while (*ptok == ' ') ptok++;
            char container_p[512] = {0};
            if (ptok[0] && resolve_ios_app_paths(ptok, NULL, 0, container_p, sizeof(container_p), NULL, 0, NULL) == 0 && container_p[0] != '\0') {
                char tar_out[600];
                snprintf(tar_out, sizeof(tar_out), "%s/%s.tar.gzip", profile_dir, ptok);
                int fcnt = 0;
                if (pack_container_tar_gzip_native(container_p, tar_out, &fcnt) == 0) {
                    if (packed_count > 0) strncat(packed_apps_list, ",", sizeof(packed_apps_list) - strlen(packed_apps_list) - 1);
                    strncat(packed_apps_list, ptok, sizeof(packed_apps_list) - strlen(packed_apps_list) - 1);
                    packed_count++;
                    total_packed_files += fcnt;
                }
                if (strcmp(ptok, "com.apple.mobilesafari") == 0 && access("/private/var/mobile/Library/Safari", F_OK) == 0) {
                    char saf_tar[600], tar_bin[1024];
                    snprintf(saf_tar, sizeof(saf_tar), "%s/SafariLib.tar.gzip", profile_dir);
                    snprintf(tar_bin, sizeof(tar_bin), "%s/bin/tar", get_delinfo_bundle_dir());
                    if (access(tar_bin, X_OK) == 0) {
                        char *const targv[] = {tar_bin, (char *)"-czf", saf_tar, (char *)"-C", (char *)"/", (char *)"private/var/mobile/Library/Safari", NULL};
                        pid_t tpid = -1;
                        extern char **environ;
                        if (posix_spawn(&tpid, tar_bin, NULL, NULL, targv, environ) == 0 && tpid > 0) {
                            int st = 0;
                            waitpid(tpid, &st, 0);
                            chown(saf_tar, 501, 501);
                            chmod(saf_tar, 0644);
                        }
                    }
                }
            }
            ptok = strtok_r(NULL, ",; \t\r\n", &sp);
        }
    }

    // 5. Write GhiChu, CreatedAt, LastRS.txt (100% se2 XoaInfo.app format)
    char ghichu_path[512], created_path[512], lastrs_path[512];
    snprintf(ghichu_path, sizeof(ghichu_path), "%s/GhiChu", profile_dir);
    snprintf(created_path, sizeof(created_path), "%s/CreatedAt", profile_dir);
    snprintf(lastrs_path, sizeof(lastrs_path), "%s/LastRS.txt", profile_dir);

    FILE *fg = fopen(ghichu_path, "w");
    if (fg) {
        char adv_hex32[64];
        rrs_get_lsd_advertiser_hex32(adv_hex32, sizeof(adv_hex32));
        fprintf(fg, "%s\n", note_name);
        fprintf(fg, "%s\n", adv_hex32);
        fprintf(fg, "ip reset: %s\n", saved_ip_reset);
        if (ret_apps_input[0] != '\0') {
            char tmp_a[2048];
            snprintf(tmp_a, sizeof(tmp_a), "%s", ret_apps_input);
            char *sp = NULL;
            char *tok = strtok_r(tmp_a, ",; \t\r\n", &sp);
            while (tok) {
                while (*tok == ' ') tok++;
                if (tok[0]) {
                    char lbl[128];
                    rrs_format_ghichu_app_label(tok, lbl, sizeof(lbl));
                    fprintf(fg, "%s\n", lbl);
                }
                tok = strtok_r(NULL, ",; \t\r\n", &sp);
            }
        }
        fclose(fg);
        chmod(ghichu_path, 0644);
        chown(ghichu_path, 501, 501);
    }

    FILE *fc = fopen(created_path, "w");
    if (fc) { fprintf(fc, "%s", folder_ts); fclose(fc); chmod(created_path, 0644); chown(created_path, 501, 501); }
    // Match US-110 (XoaInfo.app): do NOT create LastRS.txt on Save RRS; LastRS.txt is created only when Restore RRS runs!

    // 6. If save_rrs_reset -> Trigger full Reset Data into Machine B!
    char fake_summary[4096] = "{}";
    if (is_auto_reset) {
        char reset_cmd[6144];
        if (settings_extra[0]) {
            if (strstr(settings_extra, "apps=") != NULL) {
                snprintf(reset_cmd, sizeof(reset_cmd), "reset_data:%s", settings_extra);
            } else {
                snprintf(reset_cmd, sizeof(reset_cmd), "reset_data:apps=%s|%s", reset_apps_csv, settings_extra);
            }
        } else {
            snprintf(reset_cmd, sizeof(reset_cmd), "reset_data:apps=%s", reset_apps_csv);
        }
        execute_full_reset_data(reset_cmd, fake_summary, sizeof(fake_summary));
    }

    char j_note[160], j_ip[80];
    json_sanitize_str(note_name, j_note, sizeof(j_note));
    json_sanitize_str(saved_ip_reset, j_ip, sizeof(j_ip));

    snprintf(out_json, out_sz,
        "{\"status\":\"success\",\"action\":\"%s\",\"saved_folder\":\"%s\",\"note_name\":\"%s\","
        "\"saved_ip\":\"%s\",\"path\":\"%s\",\"packed_apps\":\"%s\",\"total_files\":%d,"
        "\"reset_done\":%d,\"new_profile\":%s}",
        is_auto_reset ? "save_rrs_reset" : "save_rrs",
        folder_ts, j_note, j_ip, profile_dir, packed_apps_list, total_packed_files,
        is_auto_reset, fake_summary);
    return 0;
}

// ============================================================================
// 6. NATIVE RESTORE RRS (0% FILZA WEBDAV DEPENDENCY - SINGLE BRAIN ON IOS)
// ============================================================================
static int execute_restore_rrs(const char *cmd, char *out_json, size_t out_sz) {
    // Syntax: "restore_rrs:<folder_ts>|<apps_csv>"
    const char *args_ptr = strchr(cmd, ':');
    if (!args_ptr || !args_ptr[1]) {
        snprintf(out_json, out_sz, "{\"status\":\"error\",\"message\":\"Missing folder_ts for restore_rrs\"}");
        return -1;
    }
    args_ptr++;

    char folder_ts[128] = {0};
    char apps_csv[2048] = {0};
    const char *pipe = strchr(args_ptr, '|');
    if (pipe) {
        size_t flen = (size_t)(pipe - args_ptr);
        if (flen > sizeof(folder_ts) - 1) flen = sizeof(folder_ts) - 1;
        memcpy(folder_ts, args_ptr, flen);
        folder_ts[flen] = '\0';
        snprintf(apps_csv, sizeof(apps_csv), "%s", pipe + 1);
    } else {
        snprintf(folder_ts, sizeof(folder_ts), "%s", args_ptr);
    }

    char profile_dir[512];
    snprintf(profile_dir, sizeof(profile_dir), "/private/var/mobile/Media/XoaInfo/%s", folder_ts);
    if (access(profile_dir, F_OK) != 0) {
        snprintf(out_json, out_sz, "{\"status\":\"error\",\"message\":\"Profile folder not found on iPhone: %s\"}", profile_dir);
        return -1;
    }

    // Read note_name from GhiChu
    char note_name[128];
    snprintf(note_name, sizeof(note_name), "%s", folder_ts);
    char ghichu_p[600];
    snprintf(ghichu_p, sizeof(ghichu_p), "%s/GhiChu", profile_dir);
    FILE *fg = fopen(ghichu_p, "r");
    if (fg) {
        char line1[128] = {0};
        if (fgets(line1, sizeof(line1), fg)) {
            line1[strcspn(line1, "\r\n")] = '\0';
            if (line1[0]) snprintf(note_name, sizeof(note_name), "%s", line1);
        }
        fclose(fg);
    }

    // Auto-discover *.tar.gzip inside profile_dir if apps_csv not specified
    if (apps_csv[0] == '\0') {
        DIR *dp = opendir(profile_dir);
        if (dp) {
            struct dirent *de;
            while ((de = readdir(dp)) != NULL) {
                size_t l = strlen(de->d_name);
                if (strcmp(de->d_name, "SafariLib.tar.gzip") == 0) continue;
                if (l > 9 && strcmp(de->d_name + l - 9, ".tar.gzip") == 0) {
                    char bid[256];
                    size_t bl = l - 9;
                    if (bl >= sizeof(bid)) bl = sizeof(bid) - 1;
                    memcpy(bid, de->d_name, bl);
                    bid[bl] = '\0';
                    if (apps_csv[0] != '\0') strncat(apps_csv, ",", sizeof(apps_csv) - strlen(apps_csv) - 1);
                    strncat(apps_csv, bid, sizeof(apps_csv) - strlen(apps_csv) - 1);
                }
            }
            closedir(dp);
        }
    }

    // 1. Terminate target apps + WebKit XPC + cfprefsd RAM cache & wipe Shared AppGroups before restoring
    if (apps_csv[0] != '\0') {
        char tmp_k[2048];
        snprintf(tmp_k, sizeof(tmp_k), "%s", apps_csv);
        char *sp = NULL;
        char *kt = strtok_r(tmp_k, ",; \t\r\n", &sp);
        while (kt) {
            kill_app_by_bundle_id(kt, NULL);
            kt = strtok_r(NULL, ",; \t\r\n", &sp);
        }
        kill_webkit_xpc_helpers();
        usleep(80000);
        kill_process_by_name("cfprefsd");
        usleep(80000);
        wipe_matching_shared_app_groups(apps_csv);
    }

    // 2. Decrypt & Restore SytemFile (pw "2347612"): XoaInfoConfig.plist, keychain.plist, Cookies, GlobalPreferences
    const char *master_plist = "/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist";
    char tpl_plist[1024] = {0};
    snprintf(tpl_plist, sizeof(tpl_plist), "%s/XoainfoConfig/com.ienthach.XoaInfoConfig.plist", get_delinfo_bundle_dir());

    char sytem_p[600];
    snprintf(sytem_p, sizeof(sytem_p), "%s/SytemFile", profile_dir);
    size_t zlen = 0;
    uint8_t *zbuf = rrs_read_file_bytes(sytem_p, &zlen);
    int restored_cfg = 0;
    int restored_gp = 0;
    int legacy_missing_opt_screen = 0;
    char restored_real_model[32] = {0};
    char restored_lsd_idfv[64] = {0};

    if (zbuf && zlen > 22 && init_foundation_objc()) {
        uint8_t *list_b = NULL;
        size_t list_l = 0;
        if (rrs_read_zip_member(zbuf, zlen, "list", "2347612", &list_b, &list_l) == 0 && list_b) {
            char *list_str = (char *)calloc(1, list_l + 1);
            if (list_str) {
                memcpy(list_str, list_b, list_l);
                char *sp = NULL;
                char *line = strtok_r(list_str, "\r\n", &sp);
                int idx = 0;
                while (line) {
                    char mname[16];
                    snprintf(mname, sizeof(mname), "%d", idx);
                    uint8_t *mbuf = NULL;
                    size_t mlen = 0;
                    if (rrs_read_zip_member(zbuf, zlen, mname, "2347612", &mbuf, &mlen) == 0 && mbuf) {
                        if (strstr(line, "com.ienthach.XoaInfoConfig.plist") != NULL) {
                            void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
                            fg_id cur_dict = load_or_create_mutable_plist(master_plist, tpl_plist);
                            char cur_p1[64]={0}, cur_p3[64]={0}, cur_p4[64]={0}, cur_p5[64]={0}, cur_p6[512]={0};
                            char cur_rm[32]={0}, cur_ri[32]={0}, cur_rv[32]={0};
                            char cur_r_csv[4096]={0}, cur_ret_csv[4096]={0};
                            if (cur_dict) {
                                nsdict_get_cstr(cur_dict, "Packaged", cur_p1, sizeof(cur_p1));
                                nsdict_get_cstr(cur_dict, "Packaged3", cur_p3, sizeof(cur_p3));
                                nsdict_get_cstr(cur_dict, "Packaged4", cur_p4, sizeof(cur_p4));
                                nsdict_get_cstr(cur_dict, "Packaged5", cur_p5, sizeof(cur_p5));
                                nsdict_get_cstr(cur_dict, "Packaged6", cur_p6, sizeof(cur_p6));
                                nsdict_get_cstr(cur_dict, "realModel", cur_rm, sizeof(cur_rm));
                                nsdict_get_cstr(cur_dict, "realInterModel", cur_ri, sizeof(cur_ri));
                                nsdict_get_cstr(cur_dict, "realVersionCode", cur_rv, sizeof(cur_rv));
                                nsdict_get_array_csv(cur_dict, "ListAppReset", cur_r_csv, sizeof(cur_r_csv));
                                nsdict_get_array_csv(cur_dict, "ListAppRetention", cur_ret_csv, sizeof(cur_ret_csv));
                            }

                            const char *tmp_cfg = "/private/var/mobile/Library/Preferences/.tmp_restore_xoainfo.plist";
                            FILE *ft = fopen(tmp_cfg, "wb");
                            if (ft) { fwrite(mbuf, 1, mlen, ft); fclose(ft); }
                            fg_id snap_dict = load_or_create_mutable_plist(tmp_cfg, NULL);
                            unlink(tmp_cfg);

                            if (snap_dict) {
                                // Preserve machine-specific & WK-isolated keys from cur_dict without leaking previous fake device keys
                                const char *preserve_keys[15] = {
                                    "FromModel", "ToModel", "FromVersion", "ToVersion",
                                    "ListAppResetWK", "ListAppRetentionWK", "ListIgnoreApps",
                                    "optionBlockWebGL", "optionSTT", "optionSerialSystem",
                                    "realInterModel", "realModel", "realSession", "realVersionCode",
                                    "OptionfilterDate"
                                };
                                if (cur_dict) {
                                    for (int pk = 0; pk < 15; pk++) {
                                        fg_id pv = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(cur_dict, g_fg_objc.selObjKey, fg_nsstr(preserve_keys[pk]));
                                        if (pv) nsdict_set_obj(snap_dict, preserve_keys[pk], pv);
                                    }
                                }
                                // Heal truncated fakeDarwinStr (".../RELEASE_ARM64_") on legacy XoaInfo.app RRS
                                rrs_heal_truncated_darwin_str(snap_dict);
                                // Legacy XoaInfo.app RRS always stored model dimensions even when Fake Screen Size was OFF:
                                // default to NO and verify ground truth from archived apm.Heimdallr.userdefaults.plist after extraction
                                fg_id optScrObj = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(snap_dict, g_fg_objc.selObjKey, fg_nsstr("optionFakeScreenSize"));
                                if (!optScrObj) {
                                    legacy_missing_opt_screen = 1;
                                    nsdict_set_str(snap_dict, "optionFakeScreenSize", "NO");
                                    fg_id optFullObj = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(snap_dict, g_fg_objc.selObjKey, fg_nsstr("optionFakeFullScreen"));
                                    if (!optFullObj) {
                                        nsdict_set_str(snap_dict, "optionFakeFullScreen", "NO");
                                    }
                                    // Legacy XoaInfo.app wrote optionBlockUDP=YES even though XoaInfo.dylib never hooked UDP connect()
                                    int keep_udp = 0;
                                    if (access(WK_USER_SETTINGS_PLIST, R_OK) == 0) {
                                        fg_id wu = load_or_create_mutable_plist(WK_USER_SETTINGS_PLIST, NULL);
                                        char ubuf[16] = {0};
                                        if (wu && nsdict_get_cstr(wu, "optionBlockUDP", ubuf, sizeof(ubuf)) &&
                                            (strcasecmp(ubuf, "YES") == 0 || strcmp(ubuf, "1") == 0)) {
                                            keep_udp = 1;
                                        }
                                    }
                                    nsdict_set_str(snap_dict, "optionBlockUDP", keep_udp ? "YES" : "NO");
                                }
                                if (cur_rm[0]) snprintf(restored_real_model, sizeof(restored_real_model), "%s", cur_rm);
                                if (cur_p1[0] && cur_p6[0] && strncmp(cur_p6, "AwEDHh/4Y+YC9DVO", 16) != 0) {
                                    nsdict_set_str(snap_dict, "Packaged", cur_p1);
                                    if (cur_p3[0]) nsdict_set_str(snap_dict, "Packaged3", cur_p3);
                                    if (cur_p4[0]) nsdict_set_str(snap_dict, "Packaged4", cur_p4);
                                    if (cur_p5[0]) nsdict_set_str(snap_dict, "Packaged5", cur_p5);
                                    nsdict_set_str(snap_dict, "Packaged6", cur_p6);
                                }
                                if (cur_rm[0]) nsdict_set_str(snap_dict, "realModel", cur_rm);
                                if (cur_ri[0]) nsdict_set_str(snap_dict, "realInterModel", cur_ri);
                                if (cur_rv[0]) nsdict_set_str(snap_dict, "realVersionCode", cur_rv);
                                if (cur_r_csv[0]) {
                                    fg_id ra = nsarray_from_csv(cur_r_csv);
                                    if (ra) nsdict_set_obj(snap_dict, "ListAppReset", ra);
                                }
                                if (cur_ret_csv[0]) {
                                    fg_id rta = nsarray_from_csv(cur_ret_csv);
                                    if (rta) nsdict_set_obj(snap_dict, "ListAppRetention", rta);
                                }
                                nsdict_set_str(snap_dict, "LastRestoreRRS", folder_ts);
                                nsdict_set_str(snap_dict, "GhiChu", "");
                                save_nsdict_as_binary_plist(snap_dict, master_plist);
                                restored_cfg = 1;
                            }
                            if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
                        } else if (strstr(line, "keychain.plist") != NULL) {
                            const char *kc_dst = "/private/var/mobile/Library/Preferences/keychain.plist";
                            FILE *fk = fopen(kc_dst, "wb");
                            if (fk) { fwrite(mbuf, 1, mlen, fk); fclose(fk); chmod(kc_dst, 0666); chown(kc_dst, 501, 501); }
                            restore_keychain_plist_to_db(kc_dst, apps_csv);
                        } else if (strstr(line, "Cookies.binarycookies") != NULL) {
                            if (csv_contains_exact_bid(apps_csv, "com.apple.mobilesafari")) {
                                char saf_d[512] = {0};
                                resolve_ios_app_paths("com.apple.mobilesafari", NULL, 0, saf_d, sizeof(saf_d), NULL, 0, NULL);
                                if (saf_d[0]) {
                                    char ck_dir[600], ck_dst[640];
                                    snprintf(ck_dir, sizeof(ck_dir), "%s/Library/Cookies", saf_d);
                                    ensure_dir_exists(ck_dir);
                                    snprintf(ck_dst, sizeof(ck_dst), "%s/Cookies.binarycookies", ck_dir);
                                    FILE *fck = fopen(ck_dst, "wb");
                                    if (fck) { fwrite(mbuf, 1, mlen, fck); fclose(fck); chmod(ck_dst, 0644); chown(ck_dst, 501, 501); }
                                }
                            }
                        } else if (strstr(line, "com.apple.lsdidentifiers.plist") != NULL) {
                            // Never SIGKILL lsd on TrollStore iOS 15/16 (preserves TrollStore System app registrations on SpringBoard).
                            // Extract saved LSVendorIdentifier from archived lsdidentifiers.plist into restored_lsd_idfv instead.
                            const char *tmp_lsd = "/private/var/mobile/Library/Preferences/.tmp_restore_lsd.plist";
                            FILE *flsd = fopen(tmp_lsd, "wb");
                            if (flsd) { fwrite(mbuf, 1, mlen, flsd); fclose(flsd); }
                            void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
                            fg_id lsd_d = load_or_create_mutable_plist(tmp_lsd, NULL);
                            unlink(tmp_lsd);
                            if (lsd_d) {
                                fg_id vendors = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(lsd_d, g_fg_objc.selObjKey, fg_nsstr("LSVendors"));
                                fg_SEL selAllKeys = g_fg_objc.sel("allKeys");
                                fg_id keys_arr = (vendors && selAllKeys &&
                                                  ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(vendors, g_fg_objc.selIsKind, g_fg_objc.clsDict))
                                                 ? ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(vendors, selAllKeys) : NULL;
                                unsigned long kcnt = keys_arr ? ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(keys_arr, g_fg_objc.selCount) : 0;
                                for (unsigned long ki = 0; ki < kcnt; ki++) {
                                    fg_id kobj = ((fg_id (*)(fg_id, fg_SEL, unsigned long))g_fg_objc.msg)(keys_arr, g_fg_objc.selObjAtIdx, ki);
                                    const char *ks = kobj ? fg_cstr(kobj) : NULL;
                                    if (!ks) continue;
                                    fg_id vd = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(vendors, g_fg_objc.selObjKey, kobj);
                                    int vmatch = (strcasestr(ks, "zhiliaoapp") || strcasestr(ks, "musically") ||
                                                  strcasestr(ks, "tiktok") || strcasestr(ks, "MJ797D8U6F") ||
                                                  strcasestr(ks, "TQ62GSZBBR") || strcasestr(ks, "ss.iphone")) ? 1 : 0;
                                    if (!vmatch && vd && ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(vd, g_fg_objc.selIsKind, g_fg_objc.clsDict)) {
                                        fg_id lsa = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(vd, g_fg_objc.selObjKey, fg_nsstr("LSApplications"));
                                        if (lsa && ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(lsa, g_fg_objc.selIsKind, g_fg_objc.clsArr)) {
                                            unsigned long lc = ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(lsa, g_fg_objc.selCount);
                                            for (unsigned long li = 0; li < lc; li++) {
                                                fg_id lo = ((fg_id (*)(fg_id, fg_SEL, unsigned long))g_fg_objc.msg)(lsa, g_fg_objc.selObjAtIdx, li);
                                                const char *ls = lo ? fg_cstr(lo) : NULL;
                                                if (ls && (strcasestr(ls, "zhiliaoapp") || strcasestr(ls, "musically") || strcasestr(ls, "ss.iphone"))) {
                                                    vmatch = 1;
                                                    break;
                                                }
                                            }
                                        }
                                    }
                                    if (vmatch && vd && ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(vd, g_fg_objc.selIsKind, g_fg_objc.clsDict)) {
                                        nsdict_get_cstr(vd, "LSVendorIdentifier", restored_lsd_idfv, sizeof(restored_lsd_idfv));
                                        if (restored_lsd_idfv[0]) break;
                                    }
                                }
                            }
                            if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
                        } else if (strstr(line, "com.apple.Pasteboard") != NULL) {
                            kill_process_by_name("pasted");
                            char pb_parent[512];
                            snprintf(pb_parent, sizeof(pb_parent), "%s", line);
                            char *ls_p = strrchr(pb_parent, '/');
                            if (ls_p) { *ls_p = '\0'; ensure_dir_exists(pb_parent); }
                            FILE *fpb = fopen(line, "wb");
                            if (fpb) { fwrite(mbuf, 1, mlen, fpb); fclose(fpb); chmod(line, 0644); chown(line, 501, 501); }
                        } else if (strstr(line, ".GlobalPreferences_m.plist") != NULL) {
                            if (!restored_gp) {
                                kill_process_by_name("/Preferences.app/Preferences");
                                kill_process_by_name("cfprefsd");
                                usleep(50000);
                            }
                            const char *gpm_dst = "/private/var/mobile/Library/Preferences/.GlobalPreferences_m.plist";
                            FILE *fgpm = fopen(gpm_dst, "wb");
                            if (fgpm) { fwrite(mbuf, 1, mlen, fgpm); fclose(fgpm); chmod(gpm_dst, 0644); chown(gpm_dst, 501, 501); restored_gp = 1; }
                        } else if (strstr(line, ".GlobalPreferences.plist") != NULL) {
                            if (!restored_gp) {
                                kill_process_by_name("/Preferences.app/Preferences");
                                kill_process_by_name("cfprefsd");
                                usleep(50000);
                            }
                            const char *gp_dst = "/private/var/mobile/Library/Preferences/.GlobalPreferences.plist";
                            FILE *fgp = fopen(gp_dst, "wb");
                            if (fgp) { fwrite(mbuf, 1, mlen, fgp); fclose(fgp); chmod(gp_dst, 0644); chown(gp_dst, 501, 501); restored_gp = 1; }
                        }
                        free(mbuf);
                    }
                    idx++;
                    line = strtok_r(NULL, "\r\n", &sp);
                }
                free(list_str);
            }
            free(list_b);
        }
    }
    if (zbuf) free(zbuf);

    // Fallback: if SytemFile wasn't present, check profile_config.plist if uploaded from PC
    if (!restored_cfg && init_foundation_objc()) {
        char pcfg[600];
        snprintf(pcfg, sizeof(pcfg), "%s/profile_config.plist", profile_dir);
        if (access(pcfg, R_OK) == 0) {
            void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
            fg_id snap = load_or_create_mutable_plist(pcfg, master_plist);
            if (snap) {
                nsdict_set_str(snap, "LastRestoreRRS", folder_ts);
                nsdict_set_str(snap, "GhiChu", note_name);
                save_nsdict_as_binary_plist(snap, master_plist);
                restored_cfg = 1;
            }
            if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
        }
    }

    // 2.2 Sync restored System TimeZone & mobile CFPreferences Locale/Language so iOS clock/region matches restored RRS
    if (init_foundation_objc()) {
        void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
        fg_id rmd = load_or_create_mutable_plist(master_plist, NULL);
        char r_tz[64] = {0}, r_opt_tz[16] = {0};
        if (rmd) {
            nsdict_set_str(rmd, "restoredIDFV", restored_lsd_idfv);
            save_nsdict_as_binary_plist(rmd, master_plist);
            nsdict_get_cstr(rmd, "fakeTimeZoneID", r_tz, sizeof(r_tz));
            nsdict_get_cstr(rmd, "optionFakeTimeZone", r_opt_tz, sizeof(r_opt_tz));
        }
        if (r_tz[0] && strcasecmp(r_opt_tz, "NO") != 0) {
            sync_system_timezone_ios(r_tz);
        }
        if (restored_gp) {
            fg_id gpd = load_or_create_mutable_plist("/private/var/mobile/Library/Preferences/.GlobalPreferences.plist", NULL);
            char g_loc[32] = {0}, g_langs_csv[128] = {0};
            if (gpd) {
                nsdict_get_cstr(gpd, "AppleLocale", g_loc, sizeof(g_loc));
                nsdict_get_array_csv(gpd, "AppleLanguages", g_langs_csv, sizeof(g_langs_csv));
            }
            if (g_loc[0] || g_langs_csv[0]) {
                char l1[32] = {0}, l2[32] = {0};
                if (g_langs_csv[0]) {
                    char *comma = strchr(g_langs_csv, ',');
                    if (comma) {
                        *comma = '\0';
                        snprintf(l2, sizeof(l2), "%s", comma + 1);
                        char *c2 = strchr(l2, ',');
                        if (c2) *c2 = '\0';
                    }
                    snprintf(l1, sizeof(l1), "%s", g_langs_csv);
                }
                char exe_p[1024];
                snprintf(exe_p, sizeof(exe_p), "%s/FakeInfoCore", get_delinfo_bundle_dir());
                if (access(exe_p, X_OK) == 0) {
                    char abuf[256], mout[256] = {0};
                    snprintf(abuf, sizeof(abuf), "%s|%s|%s|%d|%d",
                             g_loc[0] ? g_loc : "en_US", l1[0] ? l1 : "en-US", l2,
                             g_loc[0] ? 1 : 0, l1[0] ? 1 : 0);
                    char *margs[] = {exe_p, (char *)"sync_locale_mobile", abuf, NULL};
                    run_self_mobile(margs, mout, sizeof(mout));
                }
            }
        }
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    }

    // 3. Wipe & Extract each <BundleID>.tar.gzip into its live Container + Deploy 4 XoainfoConfig files
    int restored_app_cnt = 0;
    int total_extracted_files = 0;
    char restored_list[2048] = "";
    const char *app_dir = get_delinfo_bundle_dir();

    if (apps_csv[0] != '\0') {
        char tmp_p[2048];
        snprintf(tmp_p, sizeof(tmp_p), "%s", apps_csv);
        char *sp = NULL;
        char *tok = strtok_r(tmp_p, ",; \t\r\n", &sp);
        while (tok) {
            while (*tok == ' ') tok++;
            char tar_p[600];
            snprintf(tar_p, sizeof(tar_p), "%s/%s.tar.gzip", profile_dir, tok);
            if (tok[0] && access(tar_p, R_OK) == 0) {
                char bundle_p[1024] = {0};
                char data_p[512] = {0};
                char group_paths[16][512];
                int group_cnt = 0;
                if (resolve_ios_app_paths(tok, bundle_p, sizeof(bundle_p), data_p, sizeof(data_p), group_paths, 16, &group_cnt) == 0 && data_p[0]) {
                    wipe_single_container(data_p);
                    for (int g = 0; g < group_cnt; g++) wipe_shared_app_group(group_paths[g]);
                    int ext = extract_container_tar_gzip_native(tar_p, data_p);
                    if (legacy_missing_opt_screen == 1 && rrs_container_has_non_native_resolution(data_p, restored_real_model)) {
                        if (init_foundation_objc()) {
                            void *p2 = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
                            fg_id md_up = load_or_create_mutable_plist(master_plist, NULL);
                            if (md_up) {
                                nsdict_set_str(md_up, "optionFakeScreenSize", "YES");
                                save_nsdict_as_binary_plist(md_up, master_plist);
                            }
                            if (p2 && g_fg_objc.poolPop) g_fg_objc.poolPop(p2);
                        }
                        legacy_missing_opt_screen = 2;
                    }
                    deploy_xoainfo_4files_to_container(data_p, app_dir);
                    if (bundle_p[0] != '\0' && strncmp(bundle_p, "/Applications/", 14) != 0 && strcmp(tok, "com.apple.mobilesafari") != 0) {
                        char d0[1200], d1[1200], d2[1200];
                        snprintf(d0, sizeof(d0), "%s/Frameworks/CoreDeviceSupport.framework/CoreDeviceSupport", bundle_p);
                        snprintf(d1, sizeof(d1), "%s/Frameworks/XoaInfo.dylib", bundle_p);
                        snprintf(d2, sizeof(d2), "%s/Frameworks/FakeInfo.dylib", bundle_p);
                        int need_inj = (access(d0, F_OK) != 0 && access(d1, F_OK) != 0 && access(d2, F_OK) != 0);
                        if (!need_inj && access(d0, F_OK) == 0) {
                            char src_cds[1200];
                            snprintf(src_cds, sizeof(src_cds), "%s/CoreDeviceSupport.framework/CoreDeviceSupport", app_dir);
                            struct stat st_s, st_d;
                            if (stat(src_cds, &st_s) == 0 && stat(d0, &st_d) == 0) {
                                if (st_s.st_size != st_d.st_size) {
                                    need_inj = 1;
                                } else {
                                    FILE *fs = fopen(src_cds, "rb"), *fd = fopen(d0, "rb");
                                    if (fs && fd) {
                                        uint8_t bs[4096], bd[4096];
                                        size_t ns = fread(bs, 1, sizeof(bs), fs);
                                        size_t nd = fread(bd, 1, sizeof(bd), fd);
                                        if (ns != nd || memcmp(bs, bd, ns) != 0) need_inj = 1;
                                    }
                                    if (fs) fclose(fs);
                                    if (fd) fclose(fd);
                                }
                            }
                        }
                        if (need_inj) {
                            char tool_p[1024], fw_src[1024], inj_log[1024] = {0};
                            snprintf(tool_p, sizeof(tool_p), "%s/bin/FakeInjector", app_dir);
                            snprintf(fw_src, sizeof(fw_src), "%s/CoreDeviceSupport.framework", app_dir);
                            if (access(tool_p, X_OK) == 0 && access(fw_src, F_OK) == 0) {
                                char *inj_args[] = {tool_p, (char *)"inject", tok, (char *)"--path", fw_src, NULL};
                                if (run_tool_spawn("FakeInjector", inj_args, inj_log, sizeof(inj_log)) == 0 || access(d0, F_OK) == 0) {
                                    modify_single_app_in_managed_lists(tok, 1);
                                }
                            }
                        }
                    }
                    if (ext >= 0) {
                        if (restored_app_cnt > 0) strncat(restored_list, ",", sizeof(restored_list) - strlen(restored_list) - 1);
                        strncat(restored_list, tok, sizeof(restored_list) - strlen(restored_list) - 1);
                        restored_app_cnt++;
                        total_extracted_files += ext;
                    }
                }
            }
            tok = strtok_r(NULL, ",; \t\r\n", &sp);
        }
    }

    // 3.1 Restore SafariLib.tar.gzip (/private/var/mobile/Library/Safari) only if Safari is selected & archive exists
    if (csv_contains_exact_bid(apps_csv, "com.apple.mobilesafari")) {
        char saf_tar[600], tar_bin[1024];
        snprintf(saf_tar, sizeof(saf_tar), "%s/SafariLib.tar.gzip", profile_dir);
        snprintf(tar_bin, sizeof(tar_bin), "%s/bin/tar", app_dir);
        if (access(saf_tar, R_OK) == 0 && access(tar_bin, X_OK) == 0) {
            wipe_safari_system_traces();
            char *const targv[] = {tar_bin, (char *)"-xzf", saf_tar, (char *)"-C", (char *)"/", NULL};
            pid_t tpid = -1;
            extern char **environ;
            if (posix_spawn(&tpid, tar_bin, NULL, NULL, targv, environ) == 0 && tpid > 0) {
                int st = 0;
                waitpid(tpid, &st, 0);
            }
        }
    }

    // Also update 4 XoainfoConfig files for any other currently managed apps so device identity stays unified
    char managed_r[2048] = {0}, managed_ret[2048] = {0};
    read_managed_apps_csv(managed_r, sizeof(managed_r), managed_ret, sizeof(managed_ret));
    char all_m[4096];
    snprintf(all_m, sizeof(all_m), "%s,%s", managed_r, managed_ret);
    {
        char *sp = NULL;
        char *mt = strtok_r(all_m, ",; \t\r\n", &sp);
        while (mt) {
            while (*mt == ' ') mt++;
            if (*mt) copy_xoainfo_to_documents_for_app(mt, app_dir);
            mt = strtok_r(NULL, ",; \t\r\n", &sp);
        }
    }

    // 4. Update LastRS.txt, clean stale DeviceCheckInternal cache & fix itunesstored storefront, then Broadcast Reload
    clean_devicecheck_and_fix_itunesstored_root();
    struct timeval tv_now;
    gettimeofday(&tv_now, NULL);
    char lastrs_p[600];
    snprintf(lastrs_p, sizeof(lastrs_p), "%s/LastRS.txt", profile_dir);
    FILE *fl = fopen(lastrs_p, "w");
    if (fl) {
        fprintf(fl, "%ld.%06d", (long)tv_now.tv_sec, (int)tv_now.tv_usec);
        fclose(fl);
        chmod(lastrs_p, 0644);
        chown(lastrs_p, 501, 501);
    }

    post_xoainfo_reload_notifications();

    char res_model[64] = {0}, res_sale[64] = {0}, res_ver[32] = {0}, res_ser[32] = {0}, res_imei[32] = {0}, j_note[160];
    int rrs_key_valid = 0;
    if (init_foundation_objc()) {
        void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
        fg_id md = load_or_create_mutable_plist(master_plist, NULL);
        if (md) {
            char rp1[64] = {0}, rp6[512] = {0};
            nsdict_get_cstr(md, "fakeModel", res_model, sizeof(res_model));
            nsdict_get_cstr(md, "fakeSaleName", res_sale, sizeof(res_sale));
            nsdict_get_cstr(md, "fakeVersion", res_ver, sizeof(res_ver));
            nsdict_get_cstr(md, "fakeSerial", res_ser, sizeof(res_ser));
            nsdict_get_cstr(md, "fakeIMEI", res_imei, sizeof(res_imei));
            nsdict_get_cstr(md, "Packaged", rp1, sizeof(rp1));
            nsdict_get_cstr(md, "Packaged6", rp6, sizeof(rp6));
            rrs_key_valid = is_packaged_pair_valid_c(rp1, rp6);
        }
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    }
    json_sanitize_str(note_name, j_note, sizeof(j_note));

    snprintf(out_json, out_sz,
        "{\"status\":\"success\",\"key_valid\":%d,\"folder\":\"%s\",\"note_name\":\"%s\","
        "\"restored_apps\":\"%s\",\"total_files\":%d,"
        "\"fakeModel\":\"%s\",\"fakeSaleName\":\"%s\",\"fakeVersion\":\"%s\","
        "\"fakeSerial\":\"%s\",\"fakeIMEI\":\"%s\"}",
        rrs_key_valid, folder_ts, j_note, restored_list, total_extracted_files,
        res_model, res_sale, res_ver, res_ser, res_imei);
    return 0;
}

#endif // CORE_SAVE_RRS_H
