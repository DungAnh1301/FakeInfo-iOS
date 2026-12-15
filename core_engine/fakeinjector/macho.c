#include "macho.h"

#include <arpa/inet.h>
#include <ctype.h>
#include <fcntl.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static uint8_t *read_file_all(const char *path, size_t *out_sz) {
    *out_sz = 0;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < (off_t)sizeof(struct mach_header_64) || st.st_size > 256 * 1024 * 1024) {
        close(fd);
        return NULL;
    }
    size_t sz = (size_t)st.st_size;
    uint8_t *buf = malloc(sz);
    if (!buf) {
        close(fd);
        return NULL;
    }
    size_t off = 0;
    while (off < sz) {
        ssize_t rd = read(fd, buf + off, sz - off);
        if (rd <= 0) {
            free(buf);
            close(fd);
            return NULL;
        }
        off += (size_t)rd;
    }
    close(fd);
    *out_sz = sz;
    return buf;
}

/* Locate ARM64 slice offset and size inside thin or fat Mach-O. Returns 0 on success. */
static int find_arm64_slice(const uint8_t *buf, size_t sz, size_t *slice_off, size_t *slice_sz) {
    if (sz < sizeof(struct mach_header_64)) return -1;
    uint32_t magic;
    memcpy(&magic, buf, 4);

    if (magic == MH_MAGIC_64) {
        const struct mach_header_64 *hdr = (const struct mach_header_64 *)buf;
        if (hdr->cputype == CPU_TYPE_ARM64) {
            *slice_off = 0;
            *slice_sz = sz;
            return 0;
        }
        return -1;
    }

    if (magic == FAT_MAGIC || magic == FAT_CIGAM) {
        if (sz < sizeof(struct fat_header)) return -1;
        const struct fat_header *fh = (const struct fat_header *)buf;
        uint32_t nfat = (magic == FAT_CIGAM) ? ntohl(fh->nfat_arch) : fh->nfat_arch;
        if (nfat > 64 || sizeof(struct fat_header) + nfat * sizeof(struct fat_arch) > sz) return -1;
        const struct fat_arch *archs = (const struct fat_arch *)(buf + sizeof(struct fat_header));
        for (uint32_t i = 0; i < nfat; i++) {
            uint32_t ct = (magic == FAT_CIGAM) ? ntohl((uint32_t)archs[i].cputype) : (uint32_t)archs[i].cputype;
            uint32_t off = (magic == FAT_CIGAM) ? ntohl(archs[i].offset) : archs[i].offset;
            uint32_t ssz = (magic == FAT_CIGAM) ? ntohl(archs[i].size) : archs[i].size;
            if ((cpu_type_t)ct == CPU_TYPE_ARM64 && (size_t)off + (size_t)ssz <= sz && ssz >= sizeof(struct mach_header_64)) {
                *slice_off = off;
                *slice_sz = ssz;
                return 0;
            }
        }
    }
    return -1;
}

static int str_contains_ci(const char *hay, const char *needle) {
    if (!hay || !needle) return 0;
    size_t nl = strlen(needle);
    if (nl == 0) return 1;
    for (const char *p = hay; *p; p++) {
        size_t i = 0;
        while (i < nl && p[i] && tolower((unsigned char)p[i]) == tolower((unsigned char)needle[i])) {
            i++;
        }
        if (i == nl) return 1;
    }
    return 0;
}

static int is_substrate_name(const char *path) {
    return str_contains_ci(path, "libsubstrate.dylib") ||
           str_contains_ci(path, "libsubstitute.dylib") ||
           str_contains_ci(path, "libellekit.dylib") ||
           str_contains_ci(path, "ellekit.framework") ||
           str_contains_ci(path, "CydiaSubstrate.framework");
}

int macho_is_arm64(const char *path) {
    size_t sz = 0;
    uint8_t *buf = read_file_all(path, &sz);
    if (!buf) return 0;
    size_t off = 0, ssz = 0;
    int ok = (find_arm64_slice(buf, sz, &off, &ssz) == 0);
    free(buf);
    return ok;
}

int macho_cryptid(const char *path) {
    size_t sz = 0;
    uint8_t *buf = read_file_all(path, &sz);
    if (!buf) return -1;
    size_t soff = 0, ssz = 0;
    if (find_arm64_slice(buf, sz, &soff, &ssz) != 0) {
        free(buf);
        return -1;
    }
    const uint8_t *s = buf + soff;
    const struct mach_header_64 *hdr = (const struct mach_header_64 *)s;
    size_t pos = sizeof(struct mach_header_64);
    int cryptid = 0;

    for (uint32_t i = 0; i < hdr->ncmds; i++) {
        if (pos + sizeof(struct load_command) > ssz) break;
        const struct load_command *lc = (const struct load_command *)(s + pos);
        if (lc->cmdsize < sizeof(struct load_command) || pos + lc->cmdsize > ssz) break;
        if (lc->cmd == LC_ENCRYPTION_INFO && lc->cmdsize >= sizeof(struct encryption_info_command)) {
            const struct encryption_info_command *ec = (const struct encryption_info_command *)(s + pos);
            cryptid = (int)ec->cryptid;
            break;
        } else if (lc->cmd == LC_ENCRYPTION_INFO_64 && lc->cmdsize >= sizeof(struct encryption_info_command_64)) {
            const struct encryption_info_command_64 *ec64 = (const struct encryption_info_command_64 *)(s + pos);
            cryptid = (int)ec64->cryptid;
            break;
        }
        pos += lc->cmdsize;
    }
    free(buf);
    return cryptid;
}

int macho_has_rpath(const char *path, const char *rpath) {
    if (!path || !rpath) return 0;
    size_t sz = 0;
    uint8_t *buf = read_file_all(path, &sz);
    if (!buf) return 0;
    size_t soff = 0, ssz = 0;
    if (find_arm64_slice(buf, sz, &soff, &ssz) != 0) {
        free(buf);
        return 0;
    }
    const uint8_t *s = buf + soff;
    const struct mach_header_64 *hdr = (const struct mach_header_64 *)s;
    size_t pos = sizeof(struct mach_header_64);
    int found = 0;

    for (uint32_t i = 0; i < hdr->ncmds; i++) {
        if (pos + sizeof(struct load_command) > ssz) break;
        const struct load_command *lc = (const struct load_command *)(s + pos);
        if (lc->cmdsize < sizeof(struct load_command) || pos + lc->cmdsize > ssz) break;
        if (lc->cmd == LC_RPATH && lc->cmdsize >= sizeof(struct rpath_command)) {
            const struct rpath_command *rc = (const struct rpath_command *)(s + pos);
            uint32_t noff = rc->path.offset;
            if (noff < lc->cmdsize) {
                size_t maxlen = lc->cmdsize - noff;
                const char *str = (const char *)(s + pos + noff);
                size_t slen = strnlen(str, maxlen);
                if (slen == strlen(rpath) && memcmp(str, rpath, slen) == 0) {
                    found = 1;
                    break;
                }
            }
        }
        pos += lc->cmdsize;
    }
    free(buf);
    return found;
}

int macho_has_dylib(const char *path, const char *load_name) {
    if (!path || !load_name) return 0;
    size_t sz = 0;
    uint8_t *buf = read_file_all(path, &sz);
    if (!buf) return 0;
    size_t soff = 0, ssz = 0;
    if (find_arm64_slice(buf, sz, &soff, &ssz) != 0) {
        free(buf);
        return 0;
    }
    const uint8_t *s = buf + soff;
    const struct mach_header_64 *hdr = (const struct mach_header_64 *)s;
    size_t pos = sizeof(struct mach_header_64);
    int found = 0;

    for (uint32_t i = 0; i < hdr->ncmds; i++) {
        if (pos + sizeof(struct load_command) > ssz) break;
        const struct load_command *lc = (const struct load_command *)(s + pos);
        if (lc->cmdsize < sizeof(struct load_command) || pos + lc->cmdsize > ssz) break;
        if ((lc->cmd == LC_LOAD_DYLIB || lc->cmd == LC_LOAD_WEAK_DYLIB || lc->cmd == LC_REEXPORT_DYLIB) &&
            lc->cmdsize >= sizeof(struct dylib_command)) {
            const struct dylib_command *dc = (const struct dylib_command *)(s + pos);
            uint32_t noff = dc->dylib.name.offset;
            if (noff < lc->cmdsize) {
                size_t maxlen = lc->cmdsize - noff;
                const char *str = (const char *)(s + pos + noff);
                size_t slen = strnlen(str, maxlen);
                if (slen == strlen(load_name) && memcmp(str, load_name, slen) == 0) {
                    found = 1;
                    break;
                }
            }
        }
        pos += lc->cmdsize;
    }
    free(buf);
    return found;
}

static int add_unique_str(char ***list, int *count, const char *str) {
    for (int i = 0; i < *count; i++) {
        if (strcmp((*list)[i], str) == 0) return 0;
    }
    char **nl = realloc(*list, (size_t)(*count + 1) * sizeof(char *));
    if (!nl) return -1;
    *list = nl;
    (*list)[*count] = strdup(str);
    if (!(*list)[*count]) return -1;
    (*count)++;
    return 0;
}

static int collect_dylibs_filtered(const char *path, int mode, char ***out_list, int *out_count) {
    *out_list = NULL;
    *out_count = 0;
    size_t sz = 0;
    uint8_t *buf = read_file_all(path, &sz);
    if (!buf) return -1;
    size_t soff = 0, ssz = 0;
    if (find_arm64_slice(buf, sz, &soff, &ssz) != 0) {
        free(buf);
        return -1;
    }
    const uint8_t *s = buf + soff;
    const struct mach_header_64 *hdr = (const struct mach_header_64 *)s;
    size_t pos = sizeof(struct mach_header_64);

    for (uint32_t i = 0; i < hdr->ncmds; i++) {
        if (pos + sizeof(struct load_command) > ssz) break;
        const struct load_command *lc = (const struct load_command *)(s + pos);
        if (lc->cmdsize < sizeof(struct load_command) || pos + lc->cmdsize > ssz) break;
        if ((lc->cmd == LC_LOAD_DYLIB || lc->cmd == LC_LOAD_WEAK_DYLIB || lc->cmd == LC_REEXPORT_DYLIB) &&
            lc->cmdsize >= sizeof(struct dylib_command)) {
            const struct dylib_command *dc = (const struct dylib_command *)(s + pos);
            uint32_t noff = dc->dylib.name.offset;
            if (noff < lc->cmdsize) {
                size_t maxlen = lc->cmdsize - noff;
                size_t slen = strnlen((const char *)(s + pos + noff), maxlen);
                char *copy = malloc(slen + 1);
                if (copy) {
                    memcpy(copy, s + pos + noff, slen);
                    copy[slen] = '\0';
                    int match = (mode == 0) ? is_substrate_name(copy) : (strncmp(copy, "@rpath/", 7) == 0);
                    if (match) add_unique_str(out_list, out_count, copy);
                    free(copy);
                }
            }
        }
        pos += lc->cmdsize;
    }
    free(buf);
    return 0;
}

int macho_list_substrate_dylibs(const char *path, char ***out_list, int *out_count) {
    return collect_dylibs_filtered(path, 0, out_list, out_count);
}

int macho_list_rpath_dylibs(const char *path, char ***out_list, int *out_count) {
    return collect_dylibs_filtered(path, 1, out_list, out_count);
}

char *macho_first_substrate_dylib(const char *path) {
    char **list = NULL;
    int count = 0;
    if (macho_list_substrate_dylibs(path, &list, &count) != 0 || count == 0) {
        macho_free_string_list(list, count);
        return NULL;
    }
    char *first = strdup(list[0]);
    macho_free_string_list(list, count);
    return first;
}

void macho_free_string_list(char **list, int count) {
    if (!list) return;
    for (int i = 0; i < count; i++) free(list[i]);
    free(list);
}

static uint32_t read_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

int macho_extract_team_id(const char *path, char *out, size_t out_sz) {
    if (!path || !out || out_sz < 2) return -1;
    out[0] = '\0';
    size_t sz = 0;
    uint8_t *buf = read_file_all(path, &sz);
    if (!buf) return -1;
    size_t soff = 0, ssz = 0;
    if (find_arm64_slice(buf, sz, &soff, &ssz) != 0) {
        free(buf);
        return -1;
    }
    const uint8_t *s = buf + soff;
    const struct mach_header_64 *hdr = (const struct mach_header_64 *)s;
    size_t pos = sizeof(struct mach_header_64);
    uint32_t sig_off = 0, sig_sz = 0;

    for (uint32_t i = 0; i < hdr->ncmds; i++) {
        if (pos + sizeof(struct load_command) > ssz) break;
        const struct load_command *lc = (const struct load_command *)(s + pos);
        if (lc->cmdsize < sizeof(struct load_command) || pos + lc->cmdsize > ssz) break;
        if (lc->cmd == LC_CODE_SIGNATURE && lc->cmdsize >= sizeof(struct linkedit_data_command)) {
            const struct linkedit_data_command *ld = (const struct linkedit_data_command *)(s + pos);
            sig_off = ld->dataoff;
            sig_sz = ld->datasize;
            break;
        }
        pos += lc->cmdsize;
    }

    int rc = -1;
    if (sig_off > 0 && sig_sz >= 12 && (size_t)sig_off + (size_t)sig_sz <= ssz) {
        const uint8_t *sb = s + sig_off;
        if (read_be32(sb) == 0xfade0cc0) { /* CSMAGIC_EMBEDDED_SIGNATURE */
            uint32_t count = read_be32(sb + 8);
            for (uint32_t i = 0; i < count && (12 + (i + 1) * 8) <= sig_sz; i++) {
                uint32_t boff = read_be32(sb + 12 + i * 8 + 4);
                if (boff + 52 > sig_sz) continue;
                const uint8_t *cd = sb + boff;
                if (read_be32(cd) == 0xfade0c02) { /* CSMAGIC_CODEDIRECTORY */
                    uint32_t cd_len = read_be32(cd + 4);
                    uint32_t ver = read_be32(cd + 8);
                    if (ver >= 0x20200 && boff + cd_len <= sig_sz && cd_len >= 52) {
                        uint32_t team_off = read_be32(cd + 48);
                        if (team_off > 0 && team_off < cd_len) {
                            const char *ts = (const char *)(cd + team_off);
                            size_t tlen = strnlen(ts, cd_len - team_off);
                            if (tlen > 0 && tlen < out_sz) {
                                memcpy(out, ts, tlen);
                                out[tlen] = '\0';
                                rc = 0;
                                break;
                            }
                        }
                    }
                }
            }
        }
    }
    free(buf);
    return rc;
}
