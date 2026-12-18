#import <Foundation/Foundation.h>
#import "Config.h"
#import "CDSXorStrings.h"
#include "../hardware_matrix.h"

#include <dlfcn.h>
#include <mach-o/loader.h>
#include <mach/machine.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

CDSConfig g_cds_cfg;
const void *g_cds_self_header = NULL;
uintptr_t g_cds_self_vm_start = 0;
uintptr_t g_cds_self_vm_end = 0;
char g_cds_self_path[512] = {0};

static uintptr_t g_cds_sc_vm_start = 0;
static uintptr_t g_cds_sc_vm_end = 0;

static char g_self_tok[32] = {0};
static char g_sysver_full[64] = {0};
static char g_sysver_name[32] = {0};
static char g_virt_sysver_path[512] = {0};

/* Pre-decoded hidden entry tokens */
static char g_hid_exact[12][48];
static int g_hid_exact_cnt = 0;
static char g_hid_idfv1[12] = {0};
static char g_hid_idfv2[12] = {0};
static char g_hid_txt[8] = {0};
static char g_hid_bak[24] = {0};
static _Thread_local int g_cds_bak_read_depth = 0;

void cds_begin_internal_bak_read(void) {
    g_cds_bak_read_depth++;
}

void cds_end_internal_bak_read(void) {
    if (g_cds_bak_read_depth > 0) {
        g_cds_bak_read_depth--;
    }
}

static void cds_init_runtime_tokens_once(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CDS_DEC_BUF(g_self_tok, K_SELF_NAME);
        CDS_DEC_BUF(g_sysver_full, K_PATH_SYSVER);
        CDS_DEC_BUF(g_sysver_name, K_NAME_SYSVER);

        CDS_DEC_BUF(g_hid_exact[0],  K_DIR_CDSCFG);
        CDS_DEC_BUF(g_hid_exact[1],  K_DIR_LEGACY_CFG);
        CDS_DEC_BUF(g_hid_exact[2],  K_PLIST_CFG);
        CDS_DEC_BUF(g_hid_exact[3],  K_FILE_CRASH);
        CDS_DEC_BUF(g_hid_exact[4],  K_FILE_DENY);
        CDS_DEC_BUF(g_hid_exact[5],  K_FILE_REMOTE);
        CDS_DEC_BUF(g_hid_exact[6],  K_FILE_SVCACHE);
        CDS_DEC_BUF(g_hid_exact[7],  K_SELF_FW);
        CDS_DEC_BUF(g_hid_exact[8],  K_SUB_FW);
        CDS_DEC_BUF(g_hid_exact[9],  K_LEGACY_DY1);
        CDS_DEC_BUF(g_hid_exact[10], K_LEGACY_DY2);
        CDS_DEC_BUF(g_hid_exact[11], K_MANIFEST);
        g_hid_exact_cnt = 12;

        CDS_DEC_BUF(g_hid_idfv1, K_IDFV_PFX1);
        CDS_DEC_BUF(g_hid_idfv2, K_IDFV_PFX2);
        CDS_DEC_BUF(g_hid_txt,   K_TXT_SFX);
        CDS_DEC_BUF(g_hid_bak,   K_BAK_SFX);
    });
}

void cds_capture_self_image_info(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cds_init_runtime_tokens_once();
        Dl_info info;
        memset(&info, 0, sizeof(info));
        if (dladdr((const void *)&cds_capture_self_image_info, &info) != 0 && info.dli_fbase != NULL) {
            g_cds_self_header = info.dli_fbase;
            if (info.dli_fname) {
                strlcpy(g_cds_self_path, info.dli_fname, sizeof(g_cds_self_path));
            }
            const struct mach_header_64 *mh = (const struct mach_header_64 *)info.dli_fbase;
            if (mh->magic == MH_MAGIC_64) {
                intptr_t slide = 0;
                bool have_slide = false;
                uintptr_t cur = (uintptr_t)mh + sizeof(struct mach_header_64);
                for (uint32_t i = 0; i < mh->ncmds; i++) {
                    const struct load_command *lc = (const struct load_command *)cur;
                    if (lc->cmd == LC_SEGMENT_64) {
                        const struct segment_command_64 *seg = (const struct segment_command_64 *)cur;
                        if (strcmp(seg->segname, SEG_TEXT) == 0) {
                            slide = (intptr_t)((uintptr_t)mh - (uintptr_t)seg->vmaddr);
                            have_slide = true;
                            break;
                        }
                    }
                    cur += lc->cmdsize;
                }
                if (have_slide) {
                    uintptr_t lo = UINTPTR_MAX;
                    uintptr_t hi = 0;
                    cur = (uintptr_t)mh + sizeof(struct mach_header_64);
                    for (uint32_t i = 0; i < mh->ncmds; i++) {
                        const struct load_command *lc = (const struct load_command *)cur;
                        if (lc->cmd == LC_SEGMENT_64) {
                            const struct segment_command_64 *seg = (const struct segment_command_64 *)cur;
                            if (strcmp(seg->segname, SEG_PAGEZERO) != 0 && seg->vmsize > 0) {
                                uintptr_t s = (uintptr_t)((intptr_t)seg->vmaddr + slide);
                                uintptr_t e = s + (uintptr_t)seg->vmsize;
                                if (s < lo) lo = s;
                                if (e > hi) hi = e;
                            }
                        }
                        cur += lc->cmdsize;
                    }
                    if (lo < hi) {
                        g_cds_self_vm_start = lo;
                        g_cds_self_vm_end = hi;
                    }
                }
            }
        }
        char sc_sym[48] = {0};
        CDS_DEC_BUF(sc_sym, K_SYM_DYLD_SC_RANGE);
        typedef const void *(*dyld_sc_range_fn)(size_t *);
        dyld_sc_range_fn fn_sc = (dyld_sc_range_fn)dlsym(RTLD_DEFAULT, sc_sym);
        if (fn_sc) {
            size_t sc_len = 0;
            const void *sc_base = fn_sc(&sc_len);
            if (sc_base && sc_len > 0) {
                g_cds_sc_vm_start = (uintptr_t)sc_base;
                g_cds_sc_vm_end = (uintptr_t)sc_base + (uintptr_t)sc_len;
            }
        }
    });
}

bool cds_is_addr_in_self(const void *addr) {
    if (!addr || g_cds_self_vm_start == 0 || g_cds_self_vm_end <= g_cds_self_vm_start) return false;
    uintptr_t raw = (uintptr_t)addr;
    if (raw >= g_cds_self_vm_start && raw < g_cds_self_vm_end) return true;
    uintptr_t stripped = raw & 0x0000007fffffffffULL;
    uintptr_t s_lo = g_cds_self_vm_start & 0x0000007fffffffffULL;
    uintptr_t s_hi = g_cds_self_vm_end & 0x0000007fffffffffULL;
    return (stripped >= s_lo && stripped < s_hi);
}

bool cds_is_app_caller(const void *ret_addr) {
    if (!ret_addr) return false;
    if (cds_is_addr_in_self(ret_addr)) return false;
    if (g_cds_sc_vm_start != 0 && g_cds_sc_vm_end > g_cds_sc_vm_start) {
        uintptr_t raw = (uintptr_t)ret_addr;
        if (raw >= g_cds_sc_vm_start && raw < g_cds_sc_vm_end) return false;
        uintptr_t stripped = raw & 0x0000007fffffffffULL;
        uintptr_t s_lo = g_cds_sc_vm_start & 0x0000007fffffffffULL;
        uintptr_t s_hi = g_cds_sc_vm_end & 0x0000007fffffffffULL;
        if (stripped >= s_lo && stripped < s_hi) return false;
        return true;
    }
    Dl_info info;
    memset(&info, 0, sizeof(info));
    if (dladdr(ret_addr, &info) != 0 && info.dli_fname != NULL) {
        if (strncmp(info.dli_fname, "/System/", 8) == 0 ||
            strncmp(info.dli_fname, "/usr/", 5) == 0 ||
            strncmp(info.dli_fname, "/Library/Apple/", 15) == 0) {
            return false;
        }
        return true;
    }
    return false;
}

bool cds_is_self_image_name_str(const char *name) {
    if (!name || !name[0]) return false;
    if (g_cds_self_path[0] && strcmp(name, g_cds_self_path) == 0) return true;
    if (g_self_tok[0] && strstr(name, g_self_tok) != NULL) return true;
    return false;
}

static bool cds_has_suffix(const char *s, size_t slen, const char *sfx) {
    size_t xlen = strlen(sfx);
    if (xlen == 0 || slen < xlen) return false;
    return memcmp(s + (slen - xlen), sfx, xlen) == 0;
}

bool cds_is_hidden_entry_name(const char *name) {
    if (!name || !name[0]) return false;
    cds_init_runtime_tokens_once();
    for (int i = 0; i < g_hid_exact_cnt; i++) {
        if (g_hid_exact[i][0] && strcmp(name, g_hid_exact[i]) == 0) {
            return true;
        }
    }
    size_t nlen = strlen(name);
    if (g_hid_bak[0] && cds_has_suffix(name, nlen, g_hid_bak)) {
        return true;
    }
    if (g_hid_txt[0] && cds_has_suffix(name, nlen, g_hid_txt)) {
        size_t l1 = strlen(g_hid_idfv1);
        size_t l2 = strlen(g_hid_idfv2);
        if ((l1 > 0 && strncmp(name, g_hid_idfv1, l1) == 0) ||
            (l2 > 0 && strncmp(name, g_hid_idfv2, l2) == 0)) {
            return true;
        }
    }
    return false;
}

bool cds_is_hidden_path(const char *path) {
    if (!path || !path[0]) return false;
    cds_init_runtime_tokens_once();
    /* Never block our virtual SystemVersion.plist cache file on direct stat/open */
    if (g_virt_sysver_path[0] && strcmp(path, g_virt_sysver_path) == 0) {
        return false;
    }
    const char *base = strrchr(path, '/');
    base = base ? (base + 1) : path;
    if (g_hid_exact[6][0] && strcmp(base, g_hid_exact[6]) == 0) {
        /* Allow direct open/stat on .sv_cache.plist; hidden only in directory listings */
        return false;
    }
    if (cds_is_hidden_entry_name(base)) {
        return true;
    }
    /* Also check intermediate components /.cdscfg/ or /XoainfoConfig/ or /CoreDeviceSupport.framework/ */
    const char *p = path;
    while (*p) {
        while (*p == '/') p++;
        if (!*p) break;
        const char *slash = strchr(p, '/');
        size_t clen = slash ? (size_t)(slash - p) : strlen(p);
        if (clen > 0 && clen < 64) {
            char comp[64];
            memcpy(comp, p, clen);
            comp[clen] = '\0';
            if ((g_hid_exact[0][0] && strcmp(comp, g_hid_exact[0]) == 0) ||
                (g_hid_exact[1][0] && strcmp(comp, g_hid_exact[1]) == 0) ||
                (g_hid_exact[7][0] && strcmp(comp, g_hid_exact[7]) == 0) ||
                (g_hid_exact[8][0] && strcmp(comp, g_hid_exact[8]) == 0)) {
                return true;
            }
        }
        if (!slash) break;
        p = slash + 1;
    }
    return false;
}

bool cds_is_system_version_plist_path(const char *path) {
    if (!path || !path[0] || !g_cds_cfg.enabled || !g_cds_cfg.optFakeVersion || !g_cds_cfg.fakeVersion[0]) {
        return false;
    }
    cds_init_runtime_tokens_once();
    if (!g_sysver_full[0]) return false;
    if (strcmp(path, g_sysver_full) == 0) return true;
    /* Handle /private/System/... or trailing resolved symlinks ending in /CoreServices/SystemVersion.plist */
    size_t plen = strlen(path);
    size_t slen = strlen(g_sysver_full);
    if (plen > slen && strcmp(path + (plen - slen), g_sysver_full) == 0) {
        return true;
    }
    return false;
}

bool cds_is_app_container_or_bundle_path(const char *path) {
    if (!path || !path[0] || !g_cds_cfg.enabled || g_cds_cfg.fakeInstallTime <= 0) return false;
    return (strncmp(path, "/var/mobile/Containers/", 23) == 0 ||
            strncmp(path, "/private/var/mobile/Containers/", 31) == 0 ||
            strncmp(path, "/var/containers/Bundle/Application/", 35) == 0 ||
            strncmp(path, "/private/var/containers/Bundle/Application/", 43) == 0);
}

const char *cds_ensure_virtual_sysver_plist(void) {
    if (!g_cds_cfg.enabled || !g_cds_cfg.optFakeVersion || !g_cds_cfg.fakeVersion[0]) {
        return NULL;
    }
    cds_init_runtime_tokens_once();
    if (g_virt_sysver_path[0] && access(g_virt_sysver_path, R_OK) == 0) {
        return g_virt_sysver_path;
    }
    @autoreleasepool {
        NSString *tmpDir = NSTemporaryDirectory();
        if (!tmpDir.length) return NULL;
        NSString *fn = [NSString stringWithUTF8String:g_hid_exact[6]];
        if (!fn.length) return NULL;
        NSString *fullPath = [tmpDir stringByAppendingPathComponent:fn];
        const char *ver = g_cds_cfg.fakeVersion;
        const char *build = g_cds_cfg.fakeVersionCode[0] ? g_cds_cfg.fakeVersionCode : "22G80";
        int copy_year = 2025;
        if (g_cds_cfg.majorVer == 15) copy_year = 2022;
        else if (g_cds_cfg.majorVer == 16) copy_year = 2023;
        else if (g_cds_cfg.majorVer == 17) copy_year = 2024;
        NSString *xml = [NSString stringWithFormat:
            @"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
             "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
             "<plist version=\"1.0\">\n"
             "<dict>\n"
             "\t<key>ProductBuildVersion</key>\n"
             "\t<string>%s</string>\n"
             "\t<key>ProductCopyright</key>\n"
             "\t<string>1983-%d Apple Inc.</string>\n"
             "\t<key>ProductName</key>\n"
             "\t<string>iPhone OS</string>\n"
             "\t<key>ProductVersion</key>\n"
             "\t<string>%s</string>\n"
             "</dict>\n"
             "</plist>\n",
            build, copy_year, ver];
        NSData *xmlData = [xml dataUsingEncoding:NSUTF8StringEncoding];
        if (xmlData && [xmlData writeToFile:fullPath atomically:YES]) {
            strlcpy(g_virt_sysver_path, [fullPath UTF8String], sizeof(g_virt_sysver_path));
            return g_virt_sysver_path;
        }
    }
    return NULL;
}

bool cds_resolve_clean_macho_backup(const char *path, char *out_bak, size_t out_sz) {
    if (!path || !path[0] || !out_bak || out_sz < 32 || !g_cds_cfg.enabled) {
        return false;
    }
    if (strstr(path, "/containers/Bundle/Application/") == NULL) {
        return false;
    }
    cds_init_runtime_tokens_once();
    size_t blen = strlen(g_hid_bak);
    size_t plen = strlen(path);
    if (blen == 0 || plen <= blen || path[plen - 1] == '/') {
        return false;
    }
    if (cds_has_suffix(path, plen, g_hid_bak)) {
        return false;
    }
    if (plen + blen + 1 > out_sz) {
        return false;
    }
    memcpy(out_bak, path, plen);
    memcpy(out_bak + plen, g_hid_bak, blen + 1);
    return (access(out_bak, R_OK) == 0);
}

int32_t cds_cpufamily_for_profile(void) {
    if (g_cds_cfg.fakeCPUFamilyOverride != 0U) {
        return (int32_t)g_cds_cfg.fakeCPUFamilyOverride;
    }

    const char *chip = g_cds_cfg.fakeCPUPlatform;
    const char *model = g_cds_cfg.fakeModel;

    /* Apple Silicon A18 Pro (T8140, iPhone17,1 / iPhone17,2) */
    if ((chip[0] && strncmp(chip, "T8140", 5) == 0) ||
        strncmp(model, "iPhone17,1", 10) == 0 ||
        strncmp(model, "iPhone17,2", 10) == 0) {
#ifdef CPUFAMILY_ARM_TAHITI
        return (int32_t)CPUFAMILY_ARM_TAHITI;
#else
        return (int32_t)0x75d4acb9;
#endif
    }
    /* Apple Silicon A18 (T8142, iPhone17,3 / iPhone17,4) */
    if ((chip[0] && strncmp(chip, "T8142", 5) == 0) ||
        strncmp(model, "iPhone17,", 9) == 0) {
#ifdef CPUFAMILY_ARM_TUPAI
        return (int32_t)CPUFAMILY_ARM_TUPAI;
#else
        return (int32_t)0x204526d0;
#endif
    }
    /* A17 Pro (T8130, iPhone16,*) */
    if ((chip[0] && strncmp(chip, "T8130", 5) == 0) ||
        strncmp(model, "iPhone16,", 9) == 0) {
#ifdef CPUFAMILY_ARM_COLL
        return (int32_t)CPUFAMILY_ARM_COLL;
#else
        return (int32_t)0x2876f5b5;
#endif
    }
    /* A16 Bionic (T8120, iPhone15,*) */
    if ((chip[0] && strncmp(chip, "T8120", 5) == 0) ||
        strncmp(model, "iPhone15,", 9) == 0) {
#ifdef CPUFAMILY_ARM_EVEREST_SAWBLADE
        return (int32_t)CPUFAMILY_ARM_EVEREST_SAWBLADE;
#else
        return (int32_t)0x8765edea;
#endif
    }
    /* A15 Bionic (T8110, iPhone14,*) */
    if ((chip[0] && strncmp(chip, "T8110", 5) == 0) ||
        strncmp(model, "iPhone14,", 9) == 0) {
#ifdef CPUFAMILY_ARM_AVALANCHE_BLIZZARD
        return (int32_t)CPUFAMILY_ARM_AVALANCHE_BLIZZARD;
#else
        return (int32_t)0xda33d83d;
#endif
    }
    /* A14 Bionic (T8101, iPhone13,*) */
    if ((chip[0] && strncmp(chip, "T8101", 5) == 0) ||
        strncmp(model, "iPhone13,", 9) == 0) {
#ifdef CPUFAMILY_ARM_FIRESTORM_ICESTORM
        return (int32_t)CPUFAMILY_ARM_FIRESTORM_ICESTORM;
#else
        return (int32_t)0x1b588bb3;
#endif
    }
    /* A13 Bionic (T8030, iPhone12,*) */
#ifdef CPUFAMILY_ARM_LIGHTNING_THUNDER
    return (int32_t)CPUFAMILY_ARM_LIGHTNING_THUNDER;
#else
    return (int32_t)0x462504d2;
#endif
}

uint64_t cds_fnv1a64(const char *seed, const char *salt) {
    uint64_t h = 14695981039346656037ULL;
    if (seed) {
        for (const unsigned char *p = (const unsigned char *)seed; *p; p++) {
            h ^= (uint64_t)(*p);
            h *= 1099511628211ULL;
        }
    }
    h ^= 0xFFULL;
    h *= 1099511628211ULL;
    if (salt) {
        for (const unsigned char *p = (const unsigned char *)salt; *p; p++) {
            h ^= (uint64_t)(*p);
            h *= 1099511628211ULL;
        }
    }
    return h;
}

static bool cds_flag_x(NSDictionary *d, const uint8_t *enc, size_t len, bool defVal) {
    id v = d[cds_ns_tok(enc, len)];
    if (!v) return defVal;
    if ([v isKindOfClass:[NSNumber class]]) return [v boolValue];
    if ([v isKindOfClass:[NSString class]]) {
        NSString *u = [(NSString *)v uppercaseString];
        return ([u isEqualToString:@"YES"] || [u isEqualToString:@"1"] || [u isEqualToString:@"TRUE"]);
    }
    return defVal;
}

static void cds_copy_str_x(char *dst, size_t dst_sz, NSDictionary *d, const uint8_t *enc, size_t len) {
    id v = d[cds_ns_tok(enc, len)];
    if (!v) return;
    NSString *s = [v isKindOfClass:[NSString class]] ? (NSString *)v : [NSString stringWithFormat:@"%@", v];
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (s.length == 0) return;
    const char *utf8 = [s UTF8String];
    if (utf8) {
        strlcpy(dst, utf8, dst_sz);
    }
}

static int64_t cds_int64_x(NSDictionary *d, const uint8_t *enc, size_t len, int64_t defVal) {
    id v = d[cds_ns_tok(enc, len)];
    if (!v) return defVal;
    if ([v isKindOfClass:[NSNumber class]]) return [v longLongValue];
    if ([v isKindOfClass:[NSString class]]) return strtoll([(NSString *)v UTF8String], NULL, 10);
    return defVal;
}

static double cds_double_x(NSDictionary *d, const uint8_t *enc, size_t len, double defVal) {
    id v = d[cds_ns_tok(enc, len)];
    if (!v) return defVal;
    if ([v isKindOfClass:[NSNumber class]]) return [v doubleValue];
    if ([v isKindOfClass:[NSString class]]) return strtod([(NSString *)v UTF8String], NULL);
    return defVal;
}

#define CDS_FLAG(d, arr, def)       cds_flag_x((d), (arr), sizeof(arr), (def))
#define CDS_STR(dst, d, arr)        cds_copy_str_x((dst), sizeof(dst), (d), (arr), sizeof(arr))
#define CDS_I64(d, arr, def)        cds_int64_x((d), (arr), sizeof(arr), (def))
#define CDS_DBL(d, arr, def)        cds_double_x((d), (arr), sizeof(arr), (def))

static void cds_load_deny_paths(NSString *primaryDir, NSString *legacyDir) {
    NSString *denyFile = CDS_NS(K_FILE_DENY);
    NSArray<NSString *> *cands = @[
        primaryDir.length ? [primaryDir stringByAppendingPathComponent:denyFile] : @"",
        legacyDir.length ? [legacyDir stringByAppendingPathComponent:denyFile] : @"",
        CDS_NS(K_PREF_DENY)
    ];
    NSString *content = nil;
    for (NSString *p in cands) {
        if (p.length == 0) continue;
        content = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil];
        if (content.length > 0) break;
    }
    if (!content.length) return;
    NSArray<NSString *> *lines = [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    int count = 0;
    for (NSString *rawLine in lines) {
        if (count >= CDS_MAX_DENY_PATHS) break;
        NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (line.length < 2) continue;
        const char *u = [line UTF8String];
        if (!u) continue;
        if (strcmp(u, "/System") == 0 || strcmp(u, "/System/") == 0 || strcmp(u, "/System/Library") == 0) {
            continue;
        }
        strlcpy(g_cds_cfg.denyPaths[count], u, sizeof(g_cds_cfg.denyPaths[0]));
        count++;
    }
    g_cds_cfg.denyPathCount = count;
}

bool cds_is_path_denied(const char *path) {
    if (!path || !path[0] || !g_cds_cfg.enabled) return false;
    if (g_cds_bak_read_depth > 0 && g_hid_bak[0]) {
        size_t plen = strlen(path);
        if (cds_has_suffix(path, plen, g_hid_bak)) {
            return false;
        }
    }
    if (cds_is_hidden_path(path)) return true;
    for (int i = 0; i < g_cds_cfg.denyPathCount; i++) {
        if (strcmp(path, g_cds_cfg.denyPaths[i]) == 0) {
            return true;
        }
    }
    return false;
}

static void cds_strip_digits_only(char *dst, size_t dst_sz, const char *src) {
    if (!dst || dst_sz == 0) return;
    dst[0] = '\0';
    if (!src || !src[0]) return;
    size_t j = 0;
    for (size_t i = 0; src[i] != '\0' && j + 1 < dst_sz; i++) {
        if (src[i] >= '0' && src[i] <= '9') {
            dst[j++] = src[i];
        }
    }
    dst[j] = '\0';
}

void cds_load_config_once(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        memset(&g_cds_cfg, 0, sizeof(g_cds_cfg));
        cds_capture_self_image_info();

        NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
        NSString *nsSkip1 = CDS_NS(K_SKIP_PFX1);
        NSString *nsSkip2 = CDS_NS(K_SKIP_PFX2);
        if ((nsSkip1.length && [bid hasPrefix:nsSkip1]) ||
            (nsSkip2.length && [bid hasPrefix:nsSkip2])) {
            return;
        }

        NSString *cachesDir = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
        NSString *docDir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        NSString *primaryCfgDir = cachesDir ? [cachesDir stringByAppendingPathComponent:CDS_NS(K_DIR_CDSCFG)] : nil;
        NSString *legacyCfgDir = docDir ? [docDir stringByAppendingPathComponent:CDS_NS(K_DIR_LEGACY_CFG)] : nil;

        NSString *nsPlistName = CDS_NS(K_PLIST_CFG);
        NSString *nsCrashName = CDS_NS(K_FILE_CRASH);

        if (primaryCfgDir.length > 0) {
            strlcpy(g_cds_cfg.configDirPath, [primaryCfgDir UTF8String], sizeof(g_cds_cfg.configDirPath));
        }

        NSArray<NSString *> *crashPaths = @[
            primaryCfgDir.length ? [primaryCfgDir stringByAppendingPathComponent:nsCrashName] : @"",
            legacyCfgDir.length ? [legacyCfgDir stringByAppendingPathComponent:nsCrashName] : @""
        ];
        for (NSString *cp in crashPaths) {
            if (!cp.length) continue;
            NSArray *crashApps = [NSArray arrayWithContentsOfFile:cp];
            if ([crashApps isKindOfClass:[NSArray class]] && bid.length > 0 && [crashApps containsObject:bid]) {
                return;
            }
        }

        NSArray<NSString *> *plistPaths = @[
            primaryCfgDir.length ? [primaryCfgDir stringByAppendingPathComponent:nsPlistName] : @"",
            legacyCfgDir.length ? [legacyCfgDir stringByAppendingPathComponent:nsPlistName] : @"",
            [CDS_NS(K_PREF_ROOT) stringByAppendingPathComponent:nsPlistName]
        ];

        NSDictionary *cfg = nil;
        NSString *loadedPath = nil;
        for (NSString *p in plistPaths) {
            if (p.length == 0) continue;
            NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
            if ([d isKindOfClass:[NSDictionary class]] && d.count > 0) {
                cfg = d;
                loadedPath = p;
                break;
            }
        }
        if (!cfg) return;

        g_cds_cfg.loaded = true;
        g_cds_cfg.enabled = CDS_FLAG(cfg, K_OPT_TROLL, true);
        if (!g_cds_cfg.enabled) return;

        if (loadedPath.length > 0) {
            struct stat st_cfg;
            if (stat([loadedPath fileSystemRepresentation], &st_cfg) == 0 && st_cfg.st_mtime > 0) {
                g_cds_cfg.fakeInstallTime = (int64_t)st_cfg.st_mtime;
            }
        }

        g_cds_cfg.optFakeVersion    = CDS_FLAG(cfg, K_OPT_VER, true);
        g_cds_cfg.optFakeModel      = CDS_FLAG(cfg, K_OPT_MODEL, true);
        g_cds_cfg.optFakeName       = CDS_FLAG(cfg, K_OPT_NAME, true);
        g_cds_cfg.optFakeCarrier    = CDS_FLAG(cfg, K_OPT_CARRIER, true);
        g_cds_cfg.optFakeTimeZone   = CDS_FLAG(cfg, K_OPT_TZ, true);
        g_cds_cfg.optFakeLocale     = CDS_FLAG(cfg, K_OPT_LOCALE, true);
        g_cds_cfg.optFakeLanguage   = CDS_FLAG(cfg, K_OPT_LANG, false);
        g_cds_cfg.optFakeLocation   = CDS_FLAG(cfg, K_OPT_LOC, false);
        g_cds_cfg.optFakeScreenSize = CDS_FLAG(cfg, K_OPT_SCREEN, false);
        g_cds_cfg.optFakeFullScreen = CDS_FLAG(cfg, K_OPT_FULLSCR, false);
        g_cds_cfg.optBlockUDP       = CDS_FLAG(cfg, K_OPT_UDP, false);

        CDS_STR(g_cds_cfg.fakeModel,      cfg, K_CFG_MODEL);
        CDS_STR(g_cds_cfg.fakeInterModel, cfg, K_CFG_IMODEL);
        CDS_STR(g_cds_cfg.fakeSaleName,   cfg, K_CFG_SALE);
        CDS_STR(g_cds_cfg.fakeVersion,    cfg, K_CFG_VER);
        CDS_STR(g_cds_cfg.fakeVersionCode,cfg, K_CFG_VERCODE);
        CDS_STR(g_cds_cfg.fakeDarwin,     cfg, K_CFG_DARWIN);
        CDS_STR(g_cds_cfg.fakeDarwinStr,  cfg, K_CFG_DARWINSTR);
        CDS_STR(g_cds_cfg.fakeName,       cfg, K_CFG_NAME);
        g_cds_cfg.fakeBootTime = CDS_I64(cfg, K_CFG_BOOT, 0);

        if (strncmp(g_cds_cfg.fakeDarwin, "Darwin/", 7) == 0) {
            strlcpy(g_cds_cfg.fakeDarwinRel, g_cds_cfg.fakeDarwin + 7, sizeof(g_cds_cfg.fakeDarwinRel));
        } else {
            strlcpy(g_cds_cfg.fakeDarwinRel, g_cds_cfg.fakeDarwin, sizeof(g_cds_cfg.fakeDarwinRel));
        }

        if (g_cds_cfg.fakeVersion[0]) {
            sscanf(g_cds_cfg.fakeVersion, "%d.%d.%d",
                   &g_cds_cfg.majorVer, &g_cds_cfg.minorVer, &g_cds_cfg.patchVer);
            NSString *fv = [NSString stringWithUTF8String:g_cds_cfg.fakeVersion];
            NSString *fu = [fv stringByReplacingOccurrencesOfString:@"." withString:@"_"];
            strlcpy(g_cds_cfg.fakeVerUnderscored, [fu UTF8String], sizeof(g_cds_cfg.fakeVerUnderscored));
            snprintf(g_cds_cfg.fakeWebViewUA, sizeof(g_cds_cfg.fakeWebViewUA),
                     "Mozilla/5.0 (iPhone; CPU iPhone OS %s like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
                     g_cds_cfg.fakeVerUnderscored);
        }

        g_cds_cfg.fakeCPUCores   = (int32_t)CDS_I64(cfg, K_CFG_CORES, 6);
        g_cds_cfg.fakeCPUType    = (int32_t)CDS_I64(cfg, K_CFG_CPUTYPE, 16777228);
        g_cds_cfg.fakeCPUSubType = (int32_t)CDS_I64(cfg, K_CFG_CPUSUB, 2);
        g_cds_cfg.fakeCPUl2MB    = CDS_I64(cfg, K_CFG_CPUL2, 4);
        g_cds_cfg.fakeCPUldKB    = CDS_I64(cfg, K_CFG_CPULD, 64);
        g_cds_cfg.fakeCPUliKB    = CDS_I64(cfg, K_CFG_CPULI, 128);
        g_cds_cfg.fakeMemoryGB   = CDS_I64(cfg, K_CFG_MEM, 4);
        CDS_STR(g_cds_cfg.fakeCPUPlatform, cfg, K_CFG_CPUPLAT);

        g_cds_cfg.fakeScreenWidth  = CDS_DBL(cfg, K_CFG_SCRW, 0.0);
        g_cds_cfg.fakeScreenHeight = CDS_DBL(cfg, K_CFG_SCRH, 0.0);
        g_cds_cfg.fakeScreenScale  = CDS_DBL(cfg, K_CFG_SCRS, 0.0);

        if (cfg[CDS_NS(K_OPT_SCREEN)] == nil) {
            /* Legacy XoaInfo.app RRS lacks optionFakeScreenSize key: infer from saved resolution vs native SE 2 (375x667 @2x) */
            double fw0 = g_cds_cfg.fakeScreenWidth;
            double fh0 = g_cds_cfg.fakeScreenHeight;
            double fs0 = g_cds_cfg.fakeScreenScale;
            g_cds_cfg.optFakeScreenSize = (fw0 > 0.0 && fh0 > 0.0 &&
                                           (fabs(fw0 - 375.0) > 0.5 ||
                                            fabs(fh0 - 667.0) > 0.5 ||
                                            (fs0 > 0.0 && fabs(fs0 - 2.0) > 0.1)));
        }

        id savedIdfvsObj = cfg[CDS_NS(K_CFG_SAVED_IDFVS)];
        if ([savedIdfvsObj isKindOfClass:[NSDictionary class]] && bid.length > 0) {
            NSDictionary *idMap = (NSDictionary *)savedIdfvsObj;
            id foundUuid = idMap[bid];
            if (!foundUuid) {
                NSRange hr = [bid rangeOfString:@"#"];
                NSString *cleanBid = (hr.location != NSNotFound) ? [bid substringToIndex:hr.location] : bid;
                foundUuid = idMap[cleanBid];
                if (!foundUuid) {
                    NSArray<NSString *> *segs = [cleanBid componentsSeparatedByString:@"."];
                    if (segs.count >= 2) {
                        NSString *vp = [NSString stringWithFormat:@"%@.%@", segs[0], segs[1]];
                        foundUuid = idMap[vp];
                    }
                }
            }
            if ([foundUuid isKindOfClass:[NSString class]] && ((NSString *)foundUuid).length == 36) {
                strlcpy(g_cds_cfg.savedIDFV, [(NSString *)foundUuid UTF8String], sizeof(g_cds_cfg.savedIDFV));
            }
        }

        const DeviceModel *hm = hw_find_model(g_cds_cfg.fakeModel);
        const IOSVersion  *hv = hw_find_version(g_cds_cfg.fakeVersion);

        if (hm) {
            double hmW = atof(hm->screen_w);
            double hmH = atof(hm->screen_h);
            double hmS = atof(hm->scale);
            if (g_cds_cfg.optFakeScreenSize) {
                if (g_cds_cfg.fakeScreenWidth <= 0.0 || g_cds_cfg.fakeScreenHeight <= 0.0) {
                    g_cds_cfg.fakeScreenWidth  = hmW;
                    g_cds_cfg.fakeScreenHeight = hmH;
                }
                if (g_cds_cfg.fakeScreenScale <= 0.0) {
                    g_cds_cfg.fakeScreenScale  = hmS;
                }
                if (fabs(g_cds_cfg.fakeScreenWidth - hmW) < 0.5 &&
                    fabs(g_cds_cfg.fakeScreenHeight - hmH) < 0.5) {
                    g_cds_cfg.fakeScreenNativeW     = (double)hm->screen_native_w;
                    g_cds_cfg.fakeScreenNativeH     = (double)hm->screen_native_h;
                    g_cds_cfg.fakeScreenNativeScale = hm->screen_native_scale;
                } else {
                    g_cds_cfg.fakeScreenNativeW     = g_cds_cfg.fakeScreenWidth * g_cds_cfg.fakeScreenScale;
                    g_cds_cfg.fakeScreenNativeH     = g_cds_cfg.fakeScreenHeight * g_cds_cfg.fakeScreenScale;
                    g_cds_cfg.fakeScreenNativeScale = g_cds_cfg.fakeScreenScale;
                }
            } else if (g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0 && g_cds_cfg.fakeScreenScale > 0) {
                g_cds_cfg.fakeScreenNativeW     = g_cds_cfg.fakeScreenWidth * g_cds_cfg.fakeScreenScale;
                g_cds_cfg.fakeScreenNativeH     = g_cds_cfg.fakeScreenHeight * g_cds_cfg.fakeScreenScale;
                g_cds_cfg.fakeScreenNativeScale = g_cds_cfg.fakeScreenScale;
            }
            g_cds_cfg.fakeSafeAreaTop       = hm->safe_area_top_pt;
            g_cds_cfg.fakeStatusBarHeight   = hw_status_bar_height_for_safe_top(hm->safe_area_top_pt);
            g_cds_cfg.fakeMaxRefreshHz      = hm->max_refresh_hz;
            g_cds_cfg.fakeBiometryType      = hm->biometry_type;
            g_cds_cfg.fakeCameraCount       = hm->camera_count;
            g_cds_cfg.fakeHasLiDAR          = (hm->has_lidar != 0);
            g_cds_cfg.fakeCPUFamilyOverride = hm->cpufamily_override;
            if (hm->agx_class) strlcpy(g_cds_cfg.fakeAGXClass, hm->agx_class, sizeof(g_cds_cfg.fakeAGXClass));
            if (hm->agx_metal) strlcpy(g_cds_cfg.fakeAGXMetal, hm->agx_metal, sizeof(g_cds_cfg.fakeAGXMetal));
            if (hm->agx_stats) strlcpy(g_cds_cfg.fakeAGXStats, hm->agx_stats, sizeof(g_cds_cfg.fakeAGXStats));
        } else {
            if (g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0 && g_cds_cfg.fakeScreenScale > 0) {
                g_cds_cfg.fakeScreenNativeW     = g_cds_cfg.fakeScreenWidth * g_cds_cfg.fakeScreenScale;
                g_cds_cfg.fakeScreenNativeH     = g_cds_cfg.fakeScreenHeight * g_cds_cfg.fakeScreenScale;
                g_cds_cfg.fakeScreenNativeScale = g_cds_cfg.fakeScreenScale;
            }
            g_cds_cfg.fakeSafeAreaTop     = (g_cds_cfg.fakeScreenHeight >= 852.0) ? 59.0 : ((g_cds_cfg.fakeScreenHeight >= 780.0) ? 47.0 : 0.0);
            g_cds_cfg.fakeStatusBarHeight = hw_status_bar_height_for_safe_top(g_cds_cfg.fakeSafeAreaTop);
            g_cds_cfg.fakeMaxRefreshHz    = 60;
            g_cds_cfg.fakeBiometryType    = 1;
            g_cds_cfg.fakeCameraCount     = 1;
            g_cds_cfg.fakeHasLiDAR        = false;
        }

        if (hm && hv && hv->build_code_override_ip15 && hw_is_iphone15_series(hm->model) &&
            (g_cds_cfg.fakeVersionCode[0] == '\0' || strcmp(g_cds_cfg.fakeVersionCode, hv->code) == 0)) {
            strlcpy(g_cds_cfg.fakeVersionCode, hv->build_code_override_ip15, sizeof(g_cds_cfg.fakeVersionCode));
        }

        g_cds_cfg.fakeBatteryLevel = (float)CDS_DBL(cfg, K_CFG_BATL, 0.5);
        g_cds_cfg.fakeBatteryState = (int32_t)CDS_I64(cfg, K_CFG_BATS, 1);
        CDS_STR(g_cds_cfg.fakeTimeZoneID, cfg, K_CFG_TZID);
        g_cds_cfg.fakeTimeZoneSec  = (int32_t)CDS_I64(cfg, K_CFG_TZSEC, 0);
        g_cds_cfg.fakeLat          = CDS_DBL(cfg, K_CFG_LAT, 0.0);
        g_cds_cfg.fakeLon          = CDS_DBL(cfg, K_CFG_LON, 0.0);

        CDS_STR(g_cds_cfg.fakeCarrier,        cfg, K_CFG_CARR);
        CDS_STR(g_cds_cfg.fakeCarrierCountry, cfg, K_CFG_CARRCC);
        CDS_STR(g_cds_cfg.fakeCarrierNetwork, cfg, K_CFG_CARRNET);
        CDS_STR(g_cds_cfg.fakeCarrierISO,     cfg, K_CFG_CARRISO);
        CDS_STR(g_cds_cfg.fakeCarrierAccTech, cfg, K_CFG_CARRTECH);
        if (g_cds_cfg.fakeCarrierAccTech[0] == '\0') {
            strlcpy(g_cds_cfg.fakeCarrierAccTech, "CTRadioAccessTechnologyLTE", sizeof(g_cds_cfg.fakeCarrierAccTech));
        }

        CDS_STR(g_cds_cfg.fakeIPv4,     cfg, K_CFG_IPV4);
        CDS_STR(g_cds_cfg.fakeIPv4Mask, cfg, K_CFG_IPV4M);
        CDS_STR(g_cds_cfg.fakeIPv6,     cfg, K_CFG_IPV6);
        CDS_STR(g_cds_cfg.fakeIPawdv6,  cfg, K_CFG_AWDL6);
        CDS_STR(g_cds_cfg.fakeSSID,     cfg, K_CFG_SSID);
        CDS_STR(g_cds_cfg.fakeBSSID,    cfg, K_CFG_BSSID);

        CDS_STR(g_cds_cfg.fakeSerial,       cfg, K_CFG_SERIAL);
        CDS_STR(g_cds_cfg.fakeUDID,         cfg, K_CFG_UDID);
        if (g_cds_cfg.fakeUDID[0]) {
            uint32_t h = 2166136261u;
            for (const char *c = g_cds_cfg.fakeUDID; *c; c++) {
                h ^= (uint8_t)(*c);
                h *= 16777619u;
            }
            g_cds_cfg.fakeInstallNsec = (int32_t)(10000000 + (h % 980000000u));
            if (g_cds_cfg.fakeInstallTime > 60) {
                g_cds_cfg.fakeInstallTime -= (int64_t)(5 + (h % 45u));
            }
        }
        if (g_cds_cfg.fakeMemoryGB > 0) {
            const char *mseed = g_cds_cfg.fakeUDID[0]
                ? g_cds_cfg.fakeUDID
                : (g_cds_cfg.fakeSerial[0] ? g_cds_cfg.fakeSerial : g_cds_cfg.fakeModel);
            uint64_t h_mem = cds_fnv1a64(mseed, "xnu_mem_v1");
            uint64_t base_pages = (g_cds_cfg.fakeMemoryGB <= 3) ? 13312ULL : 15360ULL;
            uint64_t span_pages = (g_cds_cfg.fakeMemoryGB <= 3) ? 1537ULL  : 2049ULL;
            uint64_t carve_bytes = (base_pages + (h_mem % span_pages)) * 16384ULL;
            uint64_t raw_mem = (uint64_t)g_cds_cfg.fakeMemoryGB * 1073741824ULL;
            g_cds_cfg.fakeMemBytes = (raw_mem > carve_bytes) ? (raw_mem - carve_bytes) : raw_mem;
        }
        {
            const char *dseed = g_cds_cfg.fakeUDID[0]
                ? g_cds_cfg.fakeUDID
                : (g_cds_cfg.fakeSerial[0] ? g_cds_cfg.fakeSerial : "apfs_def");
            uint64_t hd1 = cds_fnv1a64(dseed, "apfs_cap_v1");
            uint64_t hd2 = cds_fnv1a64(dseed, "apfs_fsid_v1");
            int disk_min_gb = hm ? hm->disk_min_gb : 128;
            if (!hm && (strcmp(g_cds_cfg.fakeModel, "iPhone12,8") == 0 ||
                        strcmp(g_cds_cfg.fakeModel, "iPhone14,6") == 0 ||
                        strncmp(g_cds_cfg.fakeModel, "iPhone12,", 9) == 0 ||
                        strcmp(g_cds_cfg.fakeModel, "iPhone13,1") == 0 ||
                        strcmp(g_cds_cfg.fakeModel, "iPhone13,2") == 0)) {
                disk_min_gb = 64;
            }
            uint64_t sku_bytes = hw_select_disk_sku_bytes(disk_min_gb, g_cds_cfg.fakeModel, hd1 & 1ULL);
            double free_pct = 0.25 + ((double)((hd1 >> 8) % 47001ULL) / 100000.0);
            g_cds_cfg.fakeDiskTotalBytes = sku_bytes & ~4095ULL;
            g_cds_cfg.fakeDiskFreeBytes  = ((uint64_t)((double)g_cds_cfg.fakeDiskTotalBytes * free_pct)) & ~4095ULL;
            g_cds_cfg.fakeFsid0 = (int32_t)(((uint32_t)(hd2 & 0x7FFFFFFFULL)) | 0x01000000U);
            g_cds_cfg.fakeFsid1 = (int32_t)(((uint32_t)((hd2 >> 32) & 0x7FFFFFFFULL)) | 0x00020000U);
        }
        {
            const char *bseed = g_cds_cfg.fakeUDID[0]
                ? g_cds_cfg.fakeUDID
                : (g_cds_cfg.fakeSerial[0] ? g_cds_cfg.fakeSerial : "scr_brt_def");
            uint64_t hb = cds_fnv1a64(bseed, "uiscreen_brightness_v1");
            uint32_t bstep = (uint32_t)(hb % 513ULL);
            g_cds_cfg.fakeBrightness = 0.25f + ((float)bstep / 1024.0f);

            uint64_t hv_vol = cds_fnv1a64(bseed, "avaudio_vol_v1");
            /* 8 authentic iOS hardware 1/16 volume steps: 3/16 (0.1875) .. 10/16 (0.6250), inside [0.15, 0.65] */
            uint32_t vstep = 3u + (uint32_t)(hv_vol % 8ULL);
            g_cds_cfg.fakeAudioVolume = (float)vstep / 16.0f;
        }
        CDS_STR(g_cds_cfg.fakeIMEI,         cfg, K_CFG_IMEI);
        CDS_STR(g_cds_cfg.fakeIMEI2,        cfg, K_CFG_IMEI2);
        cds_strip_digits_only(g_cds_cfg.fakeIMEIRaw,  sizeof(g_cds_cfg.fakeIMEIRaw),  g_cds_cfg.fakeIMEI);
        cds_strip_digits_only(g_cds_cfg.fakeIMEI2Raw, sizeof(g_cds_cfg.fakeIMEI2Raw), g_cds_cfg.fakeIMEI2);
        CDS_STR(g_cds_cfg.fakeMEID,         cfg, K_CFG_MEID);
        g_cds_cfg.fakeECID = CDS_I64(cfg, K_CFG_ECID, 0);
        CDS_STR(g_cds_cfg.fakeECIDHEX,      cfg, K_CFG_ECIDHEX);
        CDS_STR(g_cds_cfg.fakeWifiMac,      cfg, K_CFG_WIFIMAC);
        CDS_STR(g_cds_cfg.fakeBlueMac,      cfg, K_CFG_BLUEMAC);
        CDS_STR(g_cds_cfg.fakePlatformUUID, cfg, K_CFG_PLATUUID);
        CDS_STR(g_cds_cfg.fakeSession,      cfg, K_CFG_SESSION);

        CDS_STR(g_cds_cfg.fakeCFNetwork,   cfg, K_CFG_CFNET);
        CDS_STR(g_cds_cfg.fakeAppleWebKit, cfg, K_CFG_WEBKIT);
        if (hv && hv->webkit_bundle_ver &&
            (g_cds_cfg.fakeAppleWebKit[0] == '\0' || strcmp(g_cds_cfg.fakeAppleWebKit, "605.1.15") == 0)) {
            strlcpy(g_cds_cfg.fakeAppleWebKit, hv->webkit_bundle_ver, sizeof(g_cds_cfg.fakeAppleWebKit));
        }
        CDS_STR(g_cds_cfg.fakeUserAgent,   cfg, K_CFG_UA);

        cds_load_deny_paths(primaryCfgDir, legacyCfgDir);
        (void)cds_ensure_virtual_sysver_plist();
    });
}
