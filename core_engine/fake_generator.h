#ifndef FAKE_GENERATOR_H
#define FAKE_GENERATOR_H

#include "hardware_matrix.h"
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>
#include <dirent.h>
#include <ctype.h>
#include <dlfcn.h>
#include <math.h>
#include <sys/utsname.h>
#include <time.h>

extern int _NSGetExecutablePath(char *buf, uint32_t *bufsize);
static char g_app_dir[1024] = {0};

static const char *get_delinfo_bundle_dir(void) {
    if (g_app_dir[0] == '\0') {
        char exe_p[1024];
        uint32_t sz = sizeof(exe_p);
        if (_NSGetExecutablePath(exe_p, &sz) == 0) {
            char *slash = strrchr(exe_p, '/');
            if (slash) *slash = '\0';
            strncpy(g_app_dir, exe_p, sizeof(g_app_dir) - 1);
            g_app_dir[sizeof(g_app_dir) - 1] = '\0';
        }
    }
    return g_app_dir;
}

// Forward declaration of DelInfo's live IP fetcher (in loader_universal.c)
int fetch_live_ip(char *out_buffer, size_t max_len);

static const unsigned char *memmem_safe(const unsigned char *haystack, size_t hlen, const char *needle) {
    size_t nlen = strlen(needle);
    if (nlen == 0 || hlen < nlen) return NULL;
    for (size_t i = 0; i <= hlen - nlen; i++) {
        if (memcmp(haystack + i, needle, nlen) == 0) {
            return haystack + i;
        }
    }
    return NULL;
}

static void post_xoainfo_reload_notifications(void) {
    kill_process_by_name("cfprefsd");
    void *lib = dlopen("/usr/lib/system/libsystem_notify.dylib", RTLD_NOW);
    if (!lib) lib = dlopen("/usr/lib/libSystem.B.dylib", RTLD_NOW);
    if (lib) {
        uint32_t (*p_notify_post)(const char *) = (uint32_t (*)(const char *))dlsym(lib, "notify_post");
        if (p_notify_post) {
            p_notify_post("com.ienthach.XoaInfo");
            p_notify_post("com.ienthach.XoaInfoConfig.reload");
        }
    }
}

static int copy_binary_file_501(const char *src, const char *dst, mode_t mode) {
    if (!src || !dst || access(src, R_OK) != 0) return -1;
    if (strcmp(src, dst) == 0) return 0;
    FILE *fi = fopen(src, "rb");
    if (!fi) return -1;
    FILE *fo = fopen(dst, "wb");
    if (!fo) {
        fclose(fi);
        return -1;
    }
    unsigned char buf[16384];
    size_t rd;
    int write_err = 0;
    while ((rd = fread(buf, 1, sizeof(buf), fi)) > 0) {
        if (fwrite(buf, 1, rd, fo) != rd) {
            write_err = 1;
            break;
        }
    }
    if (ferror(fi) || ferror(fo)) write_err = 1;
    fclose(fi);
    if (fclose(fo) != 0) write_err = 1;
    if (write_err) return -1;
    if (chmod(dst, mode) != 0) return -1;
    if (chown(dst, 501, 501) != 0 && geteuid() == 0) return -1;
    return 0;
}

static int csv_contains_exact_bid(const char *csv, const char *target_bid) {
    if (!csv || !target_bid || !target_bid[0]) return 0;
    char copy_buf[4096];
    snprintf(copy_buf, sizeof(copy_buf), "%s", csv);
    char *saveptr = NULL;
    char *tok = strtok_r(copy_buf, ",; \t\r\n", &saveptr);
    while (tok) {
        while (*tok == ' ') tok++;
        if (strcmp(tok, target_bid) == 0) return 1;
        tok = strtok_r(NULL, ",; \t\r\n", &saveptr);
    }
    return 0;
}

static void parse_json_str(const char *json, const char *key, char *out, size_t out_sz) {
    out[0] = '\0';
    if (!json || !key || out_sz == 0) return;
    char search_pattern[128];
    snprintf(search_pattern, sizeof(search_pattern), "\"%s\"", key);
    const char *p = strstr(json, search_pattern);
    if (!p) return;
    p += strlen(search_pattern);
    while (*p == ' ' || *p == '\t') p++;
    if (*p != ':') return;
    p++;
    while (*p == ' ' || *p == '\t') p++;
    if (*p != '"') return;
    p++;
    size_t i = 0;
    while (*p && *p != '"' && i < out_sz - 1) {
        if (*p == '\\' && *(p + 1) != '\0') {
            p++;
        }
        out[i++] = *p++;
    }
    out[i] = '\0';
}

static void parse_json_num(const char *json, const char *key, char *out, size_t out_sz) {
    out[0] = '\0';
    if (!json || !key || out_sz == 0) return;
    char search_pattern[128];
    snprintf(search_pattern, sizeof(search_pattern), "\"%s\"", key);
    const char *p = strstr(json, search_pattern);
    if (!p) return;
    p += strlen(search_pattern);
    while (*p == ' ' || *p == '\t') p++;
    if (*p != ':') return;
    p++;
    while (*p == ' ' || *p == '\t') p++;
    size_t i = 0;
    while (*p && (*p == '-' || *p == '.' || (*p >= '0' && *p <= '9')) && i < out_sz - 1) {
        out[i++] = *p++;
    }
    out[i] = '\0';
}

static void get_kv(const char *cmd, const char *key, char *out, size_t out_sz) {
    if (!out || out_sz == 0) return;
    out[0] = '\0';
    if (!cmd || !key || !key[0]) return;
    char search_k[128];
    snprintf(search_k, sizeof(search_k), "%s=", key);
    size_t klen = strlen(search_k);
    const char *p = cmd;
    while ((p = strstr(p, search_k)) != NULL) {
        // Require boundary before key= to avoid matching substring (e.g. "ip=" inside "opt_check_ip=")
        if (p == cmd || p[-1] == '|' || p[-1] == ':' || p[-1] == ' ' || p[-1] == '\t') {
            p += klen;
            size_t i = 0;
            while (*p && *p != '|' && *p != '\r' && *p != '\n' && i < out_sz - 1) {
                out[i++] = *p++;
            }
            out[i] = '\0';
            return;
        }
        p += klen;
    }
}

static int get_kv_flag(const char *cmd, const char *key, int default_val) {
    char buf[32] = {0};
    get_kv(cmd, key, buf, sizeof(buf));
    if (buf[0] == '\0') return default_val;
    if (strcmp(buf, "1") == 0 || strcasecmp(buf, "true") == 0 || strcasecmp(buf, "yes") == 0) return 1;
    if (strcmp(buf, "0") == 0 || strcasecmp(buf, "false") == 0 || strcasecmp(buf, "no") == 0) return 0;
    return default_val;
}

static void json_sanitize_str(const char *src, char *dst, size_t dst_sz) {
    if (!dst || dst_sz == 0) return;
    if (!src) { dst[0] = '\0'; return; }
    size_t j = 0;
    for (size_t i = 0; src[i] != '\0' && j + 2 < dst_sz; i++) {
        unsigned char c = (unsigned char)src[i];
        if (c == '"' || c == '\\') {
            dst[j++] = '\\';
            dst[j++] = (char)c;
        } else if (c >= 32) {
            dst[j++] = (char)c;
        }
    }
    dst[j] = '\0';
}

static void ensure_dir_exists(const char *path) {
    char tmp[512];
    snprintf(tmp, sizeof(tmp), "%s", path);
    size_t len = strlen(tmp);
    if (len == 0) return;
    if (tmp[len - 1] == '/') tmp[len - 1] = 0;
    for (char *p = tmp + 1; *p; p++) {
        if (*p == '/') {
            *p = 0;
            mkdir(tmp, 0755);
            chown(tmp, 501, 501);
            *p = '/';
        }
    }
    mkdir(tmp, 0755);
    chown(tmp, 501, 501);
}

// ============================================================================
// SAFE OBJC / FOUNDATION WRAPPERS (EXPLICIT NON-VARIADIC ABI CASTS ON ARM64)
// ============================================================================
typedef void * fg_id;
typedef void * fg_SEL;

static struct {
    int ready;
    void *objc;
    void *fnd;
    fg_id (*getClass)(const char *);
    fg_SEL (*sel)(const char *);
    void *msg; // Always cast to non-variadic function pointer at every call site!
    void *(*poolPush)(void);
    void (*poolPop)(void *);

    fg_id clsStr;
    fg_id clsDict;
    fg_id clsMutDict;
    fg_id clsArr;
    fg_id clsMutArr;
    fg_id clsNum;
    fg_id clsPropSer;

    fg_SEL selUTF8;
    fg_SEL selToUTF8;
    fg_SEL selAlloc;
    fg_SEL selInit;
    fg_SEL selDictFile;
    fg_SEL selDictWithDict;
    fg_SEL selDictEmpty;
    fg_SEL selArrEmpty;
    fg_SEL selSetObjKey;
    fg_SEL selRemKey;
    fg_SEL selObjKey;
    fg_SEL selAddObj;
    fg_SEL selCount;
    fg_SEL selObjAtIdx;
    fg_SEL selNumLL;
    fg_SEL selNumDbl;
    fg_SEL selNumBool;
    fg_SEL selIsKind;
    fg_SEL selDesc;
    fg_SEL selDataWithPlist;
    fg_SEL selWriteFile;
    fg_SEL selAddEntries;
} g_fg_objc = {0};

static int init_foundation_objc(void) {
    if (g_fg_objc.ready) return 1;
    g_fg_objc.objc = dlopen("/usr/lib/libobjc.A.dylib", RTLD_NOW);
    g_fg_objc.fnd = dlopen("/System/Library/Frameworks/Foundation.framework/Foundation", RTLD_NOW);
    if (!g_fg_objc.objc || !g_fg_objc.fnd) return 0;

    g_fg_objc.getClass = (fg_id (*)(const char *))dlsym(g_fg_objc.objc, "objc_getClass");
    g_fg_objc.sel = (fg_SEL (*)(const char *))dlsym(g_fg_objc.objc, "sel_registerName");
    g_fg_objc.msg = dlsym(g_fg_objc.objc, "objc_msgSend");
    g_fg_objc.poolPush = (void *(*)(void))dlsym(g_fg_objc.objc, "objc_autoreleasePoolPush");
    g_fg_objc.poolPop = (void (*)(void *))dlsym(g_fg_objc.objc, "objc_autoreleasePoolPop");

    if (!g_fg_objc.getClass || !g_fg_objc.sel || !g_fg_objc.msg) return 0;

    g_fg_objc.clsStr = g_fg_objc.getClass("NSString");
    g_fg_objc.clsDict = g_fg_objc.getClass("NSDictionary");
    g_fg_objc.clsMutDict = g_fg_objc.getClass("NSMutableDictionary");
    g_fg_objc.clsArr = g_fg_objc.getClass("NSArray");
    g_fg_objc.clsMutArr = g_fg_objc.getClass("NSMutableArray");
    g_fg_objc.clsNum = g_fg_objc.getClass("NSNumber");
    g_fg_objc.clsPropSer = g_fg_objc.getClass("NSPropertyListSerialization");

    g_fg_objc.selUTF8 = g_fg_objc.sel("stringWithUTF8String:");
    g_fg_objc.selToUTF8 = g_fg_objc.sel("UTF8String");
    g_fg_objc.selAlloc = g_fg_objc.sel("alloc");
    g_fg_objc.selInit = g_fg_objc.sel("init");
    g_fg_objc.selDictFile = g_fg_objc.sel("dictionaryWithContentsOfFile:");
    g_fg_objc.selDictWithDict = g_fg_objc.sel("dictionaryWithDictionary:");
    g_fg_objc.selDictEmpty = g_fg_objc.sel("dictionary");
    g_fg_objc.selArrEmpty = g_fg_objc.sel("array");
    g_fg_objc.selSetObjKey = g_fg_objc.sel("setObject:forKey:");
    g_fg_objc.selRemKey = g_fg_objc.sel("removeObjectForKey:");
    g_fg_objc.selObjKey = g_fg_objc.sel("objectForKey:");
    g_fg_objc.selAddObj = g_fg_objc.sel("addObject:");
    g_fg_objc.selCount = g_fg_objc.sel("count");
    g_fg_objc.selObjAtIdx = g_fg_objc.sel("objectAtIndex:");
    g_fg_objc.selNumLL = g_fg_objc.sel("numberWithLongLong:");
    g_fg_objc.selNumDbl = g_fg_objc.sel("numberWithDouble:");
    g_fg_objc.selNumBool = g_fg_objc.sel("numberWithBool:");
    g_fg_objc.selIsKind = g_fg_objc.sel("isKindOfClass:");
    g_fg_objc.selDesc = g_fg_objc.sel("description");
    g_fg_objc.selDataWithPlist = g_fg_objc.sel("dataWithPropertyList:format:options:error:");
    g_fg_objc.selWriteFile = g_fg_objc.sel("writeToFile:atomically:");
    g_fg_objc.selAddEntries = g_fg_objc.sel("addEntriesFromDictionary:");

    if (!g_fg_objc.clsStr || !g_fg_objc.clsMutDict || !g_fg_objc.clsPropSer) return 0;
    g_fg_objc.ready = 1;
    return 1;
}

static fg_id fg_nsstr(const char *s) {
    if (!init_foundation_objc() || !s) return NULL;
    return ((fg_id (*)(fg_id, fg_SEL, const char *))g_fg_objc.msg)(g_fg_objc.clsStr, g_fg_objc.selUTF8, s);
}

static const char *fg_cstr(fg_id ns) {
    if (!init_foundation_objc() || !ns) return NULL;
    return ((const char *(*)(fg_id, fg_SEL))g_fg_objc.msg)(ns, g_fg_objc.selToUTF8);
}

static fg_id load_or_create_mutable_plist(const char *primary_path, const char *fallback_tpl_path) {
    if (!init_foundation_objc()) return NULL;
    fg_id mut = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(g_fg_objc.clsMutDict, g_fg_objc.selDictEmpty);
    if (!mut) return NULL;
    if (fallback_tpl_path && fallback_tpl_path[0] && access(fallback_tpl_path, R_OK) == 0) {
        fg_id nsTpl = fg_nsstr(fallback_tpl_path);
        if (nsTpl) {
            fg_id tplDict = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(g_fg_objc.clsDict, g_fg_objc.selDictFile, nsTpl);
            if (tplDict && g_fg_objc.selAddEntries) {
                ((void (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(mut, g_fg_objc.selAddEntries, tplDict);
            }
        }
    }
    if (primary_path && primary_path[0] && access(primary_path, R_OK) == 0) {
        fg_id nsP = fg_nsstr(primary_path);
        if (nsP) {
            fg_id primDict = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(g_fg_objc.clsDict, g_fg_objc.selDictFile, nsP);
            if (primDict && g_fg_objc.selAddEntries) {
                ((void (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(mut, g_fg_objc.selAddEntries, primDict);
            }
        }
    }
    return mut;
}

static void nsdict_set_obj(fg_id dict, const char *key, fg_id obj) {
    if (!dict || !key || !obj || !init_foundation_objc()) return;
    fg_id k = fg_nsstr(key);
    if (k) {
        ((void (*)(fg_id, fg_SEL, fg_id, fg_id))g_fg_objc.msg)(dict, g_fg_objc.selSetObjKey, obj, k);
    }
}

static void nsdict_set_str(fg_id dict, const char *key, const char *val) {
    if (!dict || !key || !val) return;
    fg_id v = fg_nsstr(val);
    if (v) nsdict_set_obj(dict, key, v);
}

static void nsdict_set_ll(fg_id dict, const char *key, long long val) {
    if (!dict || !key || !init_foundation_objc()) return;
    fg_id v = ((fg_id (*)(fg_id, fg_SEL, long long))g_fg_objc.msg)(g_fg_objc.clsNum, g_fg_objc.selNumLL, val);
    if (v) nsdict_set_obj(dict, key, v);
}

static void nsdict_set_double(fg_id dict, const char *key, double val) {
    if (!dict || !key || !init_foundation_objc()) return;
    fg_id v = ((fg_id (*)(fg_id, fg_SEL, double))g_fg_objc.msg)(g_fg_objc.clsNum, g_fg_objc.selNumDbl, val);
    if (v) nsdict_set_obj(dict, key, v);
}

static void nsdict_set_bool(fg_id dict, const char *key, int bval) {
    if (!dict || !key || !init_foundation_objc()) return;
    fg_id v = ((fg_id (*)(fg_id, fg_SEL, signed char))g_fg_objc.msg)(g_fg_objc.clsNum, g_fg_objc.selNumBool, (signed char)(bval ? 1 : 0));
    if (v) nsdict_set_obj(dict, key, v);
}

static void nsdict_remove_key(fg_id dict, const char *key) {
    if (!dict || !key || !init_foundation_objc()) return;
    fg_id k = fg_nsstr(key);
    if (k) {
        ((void (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(dict, g_fg_objc.selRemKey, k);
    }
}

static int nsdict_get_cstr(fg_id dict, const char *key, char *out, size_t out_sz) {
    if (out && out_sz > 0) out[0] = '\0';
    if (!dict || !key || !out || out_sz == 0 || !init_foundation_objc()) return 0;
    fg_id k = fg_nsstr(key);
    if (!k) return 0;
    fg_id val = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(dict, g_fg_objc.selObjKey, k);
    if (!val) return 0;
    signed char is_s = ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(val, g_fg_objc.selIsKind, g_fg_objc.clsStr);
    const char *cs = NULL;
    if (is_s) {
        cs = fg_cstr(val);
    } else {
        fg_id desc = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(val, g_fg_objc.selDesc);
        if (desc) cs = fg_cstr(desc);
    }
    if (cs && cs[0]) {
        strncpy(out, cs, out_sz - 1);
        out[out_sz - 1] = '\0';
        return 1;
    }
    return 0;
}

static int nsdict_get_array_csv(fg_id dict, const char *key, char *out_csv, size_t out_sz) {
    if (out_csv && out_sz > 0) out_csv[0] = '\0';
    if (!dict || !key || !out_csv || out_sz == 0 || !init_foundation_objc()) return 0;
    fg_id k = fg_nsstr(key);
    fg_id arr = k ? ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(dict, g_fg_objc.selObjKey, k) : NULL;
    if (!arr) return 0;
    signed char is_a = ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(arr, g_fg_objc.selIsKind, g_fg_objc.clsArr);
    if (!is_a) return 0;
    unsigned long cnt = ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(arr, g_fg_objc.selCount);
    int written = 0;
    for (unsigned long i = 0; i < cnt; i++) {
        fg_id item = ((fg_id (*)(fg_id, fg_SEL, unsigned long))g_fg_objc.msg)(arr, g_fg_objc.selObjAtIdx, i);
        const char *cs = NULL;
        if (item) {
            signed char is_s = ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(item, g_fg_objc.selIsKind, g_fg_objc.clsStr);
            if (is_s) {
                cs = fg_cstr(item);
            } else {
                fg_id desc = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(item, g_fg_objc.selDesc);
                if (desc) cs = fg_cstr(desc);
            }
        }
        if (cs && cs[0]) {
            if (written > 0 && strlen(out_csv) + 2 < out_sz) strcat(out_csv, ",");
            if (strlen(out_csv) + strlen(cs) + 1 < out_sz) {
                strcat(out_csv, cs);
                written++;
            }
        }
    }
    return written;
}

static fg_id nsarray_from_csv(const char *csv) {
    if (!init_foundation_objc()) return NULL;
    fg_id arr = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(g_fg_objc.clsMutArr, g_fg_objc.selArrEmpty);
    if (!arr || !csv || !csv[0]) return arr;
    char buf[4096];
    snprintf(buf, sizeof(buf), "%s", csv);
    char *saveptr = NULL;
    char *tok = strtok_r(buf, ",;\t\r\n", &saveptr);
    while (tok) {
        while (*tok == ' ') tok++;
        if (tok[0]) {
            fg_id s = fg_nsstr(tok);
            if (s) ((void (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(arr, g_fg_objc.selAddObj, s);
        }
        tok = strtok_r(NULL, ",;\t\r\n", &saveptr);
    }
    return arr;
}

static fg_id build_ignore_apps_dict(const char *csv, fg_id existing_dict) {
    if (!init_foundation_objc()) return NULL;
    fg_id ig = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(g_fg_objc.clsMutDict, g_fg_objc.selDictEmpty);
    if (!ig) return NULL;
    fg_id old_ig = NULL;
    if (existing_dict) {
        fg_id k = fg_nsstr("ListIgnoreApps");
        fg_id v = k ? ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(existing_dict, g_fg_objc.selObjKey, k) : NULL;
        if (v && ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(v, g_fg_objc.selIsKind, g_fg_objc.clsDict)) {
            old_ig = v;
            if (g_fg_objc.selAddEntries) {
                ((void (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(ig, g_fg_objc.selAddEntries, old_ig);
            }
        }
    }
    if (!csv || !csv[0]) return ig;
    char buf[4096];
    snprintf(buf, sizeof(buf), "%s", csv);
    char *saveptr = NULL;
    char *tok = strtok_r(buf, ",;\t\r\n", &saveptr);
    while (tok) {
        while (*tok == ' ') tok++;
        if (tok[0]) {
            fg_id existing_arr = NULL;
            if (old_ig) {
                fg_id k = fg_nsstr(tok);
                fg_id v = k ? ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(old_ig, g_fg_objc.selObjKey, k) : NULL;
                if (v && ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(v, g_fg_objc.selIsKind, g_fg_objc.clsArr)) {
                    existing_arr = v;
                }
            }
            if (!existing_arr) {
                fg_id empty_arr = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(g_fg_objc.clsArr, g_fg_objc.selArrEmpty);
                if (empty_arr) nsdict_set_obj(ig, tok, empty_arr);
            }
        }
        tok = strtok_r(NULL, ",;\t\r\n", &saveptr);
    }
    return ig;
}

static int save_nsdict_as_plist_format(fg_id dict, const char *filepath, unsigned long fmt, mode_t mode) {
    if (!dict || !filepath || !init_foundation_objc()) return -1;
    fg_id nsPath = fg_nsstr(filepath);
    if (!nsPath) return -3;
    fg_id data = ((fg_id (*)(fg_id, fg_SEL, fg_id, unsigned long, unsigned long, void **))g_fg_objc.msg)(
        g_fg_objc.clsPropSer, g_fg_objc.selDataWithPlist, dict, fmt, 0UL, NULL);
    signed char ok = 0;
    if (data) {
        ok = ((signed char (*)(fg_id, fg_SEL, fg_id, signed char))g_fg_objc.msg)(
            data, g_fg_objc.selWriteFile, nsPath, (signed char)1);
    }
    if (!ok) {
        ok = ((signed char (*)(fg_id, fg_SEL, fg_id, signed char))g_fg_objc.msg)(
            dict, g_fg_objc.selWriteFile, nsPath, (signed char)1);
    }
    if (!ok) return -4;
    chmod(filepath, mode);
    chown(filepath, 501, 501);
    return 0;
}

static int save_nsdict_as_binary_plist(fg_id dict, const char *filepath) {
    // format = 100UL (NSPropertyListXMLFormat_v1_0) matching XoaInfo.app 100%
    return save_nsdict_as_plist_format(dict, filepath, 100UL, 0666);
}

// ============================================================================
// APP LIST & CONTAINER METADATA READERS
// ============================================================================
static void get_container_bundle_id(const char *container_p, char *out_bid, size_t out_sz) {
    out_bid[0] = '\0';
    char meta_p[1024];
    snprintf(meta_p, sizeof(meta_p), "%s/.com.apple.mobile_container_manager.metadata.plist", container_p);

    if (access(meta_p, R_OK) != 0) return;

    // Primary: exact Foundation NSDictionary parse (100% accurate for bplist00 & XML on iOS 15-18)
    if (init_foundation_objc()) {
        void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
        fg_id nsPath = fg_nsstr(meta_p);
        if (nsPath) {
            fg_id dict = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(g_fg_objc.clsDict, g_fg_objc.selDictFile, nsPath);
            if (dict) {
                nsdict_get_cstr(dict, "MCMMetadataIdentifier", out_bid, out_sz);
            }
        }
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
        if (out_bid[0] != '\0') return;
    }

    FILE *f = fopen(meta_p, "rb");
    if (!f) return;
    unsigned char buf[16384];
    size_t rd = fread(buf, 1, sizeof(buf) - 1, f);
    fclose(f);
    buf[rd] = '\0';

    const unsigned char *pos = memmem_safe(buf, rd, "MCMMetadataIdentifier");
    if (pos) {
        if (rd >= 5 && memcmp(buf, "<?xml", 5) == 0) {
            const char *s = strstr((const char*)pos, "<string>");
            if (s) {
                s += 8;
                const char *e = strstr(s, "</string>");
                if (e && (size_t)(e - s) < out_sz) {
                    strncpy(out_bid, s, e - s);
                    out_bid[e - s] = '\0';
                    return;
                }
            }
        }

        size_t offset = (size_t)(pos - buf) + strlen("MCMMetadataIdentifier");
        while (offset + 3 < rd) {
            if ((buf[offset] & 0xf0) == 0x50) {
                size_t str_len = buf[offset] & 0x0f;
                size_t start = offset + 1;
                if (str_len == 0x0f) {
                    if (offset + 2 < rd && (buf[offset + 1] & 0xf0) == 0x10) {
                        int int_bytes = 1 << (buf[offset + 1] & 0x0f);
                        if (int_bytes == 1 && offset + 2 < rd) {
                            str_len = buf[offset + 2];
                            start = offset + 3;
                        } else if (int_bytes == 2 && offset + 3 < rd) {
                            str_len = ((size_t)buf[offset + 2] << 8) | buf[offset + 3];
                            start = offset + 4;
                        }
                    }
                }
                if (start + str_len <= rd && str_len > 2 && str_len < out_sz) {
                    char candidate[256];
                    memcpy(candidate, buf + start, str_len);
                    candidate[str_len] = '\0';
                    int valid = (strchr(candidate, '.') != NULL);
                    for (size_t k = 0; k < str_len && valid; k++) {
                        if ((unsigned char)candidate[k] < 33 || (unsigned char)candidate[k] > 126) valid = 0;
                    }
                    if (valid && strncmp(candidate, "com.apple.MobileInstallation", 28) != 0) {
                        strncpy(out_bid, candidate, out_sz - 1);
                        out_bid[out_sz - 1] = '\0';
                        return;
                    }
                }
            }
            offset++;
        }
    }
}

static void read_plist_string_key(const char *plist_path, const char *key_name, char *out_val, size_t out_sz) {
    if (out_val && out_sz > 0) out_val[0] = '\0';
    if (!plist_path || !key_name || access(plist_path, R_OK) != 0) return;

    if (init_foundation_objc()) {
        void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
        fg_id nsPath = fg_nsstr(plist_path);
        fg_id nsKey = fg_nsstr(key_name);
        if (nsPath && nsKey) {
            fg_id dict = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(g_fg_objc.clsDict, g_fg_objc.selDictFile, nsPath);
            if (dict) {
                nsdict_get_cstr(dict, key_name, out_val, out_sz);
            }
        }
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
        if (out_val[0] != '\0') return;
    }

    // Fallback raw XML scan
    FILE *fi = fopen(plist_path, "rb");
    if (!fi) return;
    unsigned char buf[16384];
    size_t rd = fread(buf, 1, sizeof(buf) - 1, fi);
    fclose(fi);
    buf[rd] = '\0';
    char key_tag[160];
    snprintf(key_tag, sizeof(key_tag), "<key>%s</key>", key_name);
    const unsigned char *pos = memmem_safe(buf, rd, key_tag);
    if (pos) {
        const char *s1 = strstr((const char*)pos, "<string>");
        const char *s2 = s1 ? strstr(s1 + 8, "</string>") : NULL;
        if (s1 && s2) {
            s1 += 8;
            size_t l = (size_t)(s2 - s1);
            if (l > 0 && l < out_sz) {
                strncpy(out_val, s1, l);
                out_val[l] = '\0';
            }
        }
    }
}

static void read_bundle_id_from_info_plist(const char *plist_path, char *out_bid, size_t out_sz) {
    read_plist_string_key(plist_path, "CFBundleIdentifier", out_bid, out_sz);
}

static void read_executable_from_info_plist(const char *plist_path, char *out_exe_name, size_t out_sz) {
    read_plist_string_key(plist_path, "CFBundleExecutable", out_exe_name, out_sz);
}

// Unified XoaInfo-grade Triple Path Resolver (LSApplicationProxy + Exact 1-to-1 Metadata Fallback)
static int resolve_ios_app_paths(
    const char *bundle_id,
    char *out_bundle_path, size_t bundle_sz,
    char *out_data_path, size_t data_sz,
    char group_paths[][512], int max_groups, int *out_group_count)
{
    if (out_bundle_path && bundle_sz > 0) out_bundle_path[0] = '\0';
    if (out_data_path && data_sz > 0) out_data_path[0] = '\0';
    if (out_group_count) *out_group_count = 0;
    if (!bundle_id || !bundle_id[0]) return -1;

    void *cs = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW);
    if (!cs) cs = dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_NOW);
    if (init_foundation_objc() && cs) {
        void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
        fg_id clsProxy = g_fg_objc.getClass("LSApplicationProxy");
        if (clsProxy) {
            fg_SEL selProxyForId = g_fg_objc.sel("applicationProxyForIdentifier:");
            fg_SEL selBundleURL = g_fg_objc.sel("bundleURL");
            fg_SEL selDataURL = g_fg_objc.sel("dataContainerURL");
            fg_SEL selGroupURLs = g_fg_objc.sel("groupContainerURLs");
            fg_SEL selPath = g_fg_objc.sel("path");
            fg_SEL selAllValues = g_fg_objc.sel("allValues");

            fg_id nsBid = fg_nsstr(bundle_id);
            if (nsBid) {
                fg_id proxy = ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(clsProxy, selProxyForId, nsBid);
                if (proxy) {
                    if (out_bundle_path && bundle_sz > 0) {
                        fg_id bUrl = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(proxy, selBundleURL);
                        if (bUrl) {
                            fg_id bPath = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(bUrl, selPath);
                            const char *cp = fg_cstr(bPath);
                            if (cp && cp[0] && access(cp, F_OK) == 0) {
                                strncpy(out_bundle_path, cp, bundle_sz - 1);
                                out_bundle_path[bundle_sz - 1] = '\0';
                            }
                        }
                    }
                    if (out_data_path && data_sz > 0) {
                        fg_id dUrl = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(proxy, selDataURL);
                        if (dUrl) {
                            fg_id dPath = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(dUrl, selPath);
                            const char *cp = fg_cstr(dPath);
                            if (cp && cp[0] && access(cp, F_OK) == 0) {
                                strncpy(out_data_path, cp, data_sz - 1);
                                out_data_path[data_sz - 1] = '\0';
                            }
                        }
                    }
                    if (group_paths && max_groups > 0 && out_group_count) {
                        fg_id gDict = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(proxy, selGroupURLs);
                        if (gDict) {
                            fg_id gArr = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(gDict, selAllValues);
                            if (gArr) {
                                unsigned long cnt = ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(gArr, g_fg_objc.selCount);
                                int g_idx = 0;
                                for (unsigned long i = 0; i < cnt && g_idx < max_groups; i++) {
                                    fg_id gUrl = ((fg_id (*)(fg_id, fg_SEL, unsigned long))g_fg_objc.msg)(gArr, g_fg_objc.selObjAtIdx, i);
                                    if (gUrl) {
                                        fg_id gPath = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(gUrl, selPath);
                                        const char *cp = fg_cstr(gPath);
                                        if (cp && cp[0] && access(cp, F_OK) == 0) {
                                            strncpy(group_paths[g_idx], cp, 511);
                                            group_paths[g_idx][511] = '\0';
                                            g_idx++;
                                        }
                                    }
                                }
                                *out_group_count = g_idx;
                            }
                        }
                    }
                }
            }
        }
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    }

    // Fallback Data Container Scan (EXACT 1-to-1 strcmp WITH #001..#005 preserved)
    if (out_data_path && data_sz > 0 && out_data_path[0] == '\0') {
        DIR *d = opendir("/private/var/mobile/Containers/Data/Application");
        if (d) {
            struct dirent *de;
            while ((de = readdir(d)) != NULL) {
                if (de->d_name[0] == '.') continue;
                char cp[512];
                snprintf(cp, sizeof(cp), "/private/var/mobile/Containers/Data/Application/%s", de->d_name);
                char bid[256] = {0};
                get_container_bundle_id(cp, bid, sizeof(bid));
                if (bid[0] != '\0' && strcmp(bid, bundle_id) == 0) {
                    strncpy(out_data_path, cp, data_sz - 1);
                    out_data_path[data_sz - 1] = '\0';
                    break;
                }
            }
            closedir(d);
        }
    }

    // Fallback Bundle Container Scan (EXACT 1-to-1 strcmp WITH #001..#005 preserved)
    if (out_bundle_path && bundle_sz > 0 && out_bundle_path[0] == '\0') {
        DIR *d = opendir("/private/var/containers/Bundle/Application");
        if (d) {
            struct dirent *de;
            while ((de = readdir(d)) != NULL && out_bundle_path[0] == '\0') {
                if (de->d_name[0] == '.') continue;
                char uuid_dir[512];
                snprintf(uuid_dir, sizeof(uuid_dir), "/private/var/containers/Bundle/Application/%s", de->d_name);
                char meta_bid[256] = {0};
                get_container_bundle_id(uuid_dir, meta_bid, sizeof(meta_bid));

                DIR *ad = opendir(uuid_dir);
                if (ad) {
                    struct dirent *ade;
                    while ((ade = readdir(ad)) != NULL) {
                        size_t nlen = strlen(ade->d_name);
                        if (nlen > 4 && strcmp(ade->d_name + nlen - 4, ".app") == 0) {
                            char cand_app[1024];
                            snprintf(cand_app, sizeof(cand_app), "%s/%s", uuid_dir, ade->d_name);
                            if (meta_bid[0] != '\0' && strcmp(meta_bid, bundle_id) == 0) {
                                strncpy(out_bundle_path, cand_app, bundle_sz - 1);
                                out_bundle_path[bundle_sz - 1] = '\0';
                                break;
                            }
                            char ip_p[1024], info_bid[256] = {0};
                            snprintf(ip_p, sizeof(ip_p), "%s/Info.plist", cand_app);
                            read_bundle_id_from_info_plist(ip_p, info_bid, sizeof(info_bid));
                            if (info_bid[0] != '\0' && strcmp(info_bid, bundle_id) == 0) {
                                strncpy(out_bundle_path, cand_app, bundle_sz - 1);
                                out_bundle_path[bundle_sz - 1] = '\0';
                                break;
                            }
                        }
                    }
                    closedir(ad);
                }
            }
            closedir(d);
        }

        if (out_bundle_path[0] == '\0') {
            DIR *da = opendir("/Applications");
            if (da) {
                struct dirent *ade;
                while ((ade = readdir(da)) != NULL) {
                    size_t nlen = strlen(ade->d_name);
                    if (nlen > 4 && strcmp(ade->d_name + nlen - 4, ".app") == 0) {
                        char cand_app[1024], ip_p[1024], info_bid[256] = {0};
                        snprintf(cand_app, sizeof(cand_app), "/Applications/%s", ade->d_name);
                        snprintf(ip_p, sizeof(ip_p), "%s/Info.plist", cand_app);
                        read_bundle_id_from_info_plist(ip_p, info_bid, sizeof(info_bid));
                        if (info_bid[0] != '\0' && strcmp(info_bid, bundle_id) == 0) {
                            strncpy(out_bundle_path, cand_app, bundle_sz - 1);
                            out_bundle_path[bundle_sz - 1] = '\0';
                            break;
                        }
                    }
                }
                closedir(da);
            }
        }
    }

    return ((out_bundle_path && out_bundle_path[0]) || (out_data_path && out_data_path[0])) ? 0 : -1;
}

static void fg_remove_dir_recursive(const char *path) {
    if (!path || !path[0]) return;
    DIR *d = opendir(path);
    if (!d) return;
    struct dirent *de;
    char sub[1200];
    struct stat st;
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        snprintf(sub, sizeof(sub), "%s/%s", path, de->d_name);
        if (lstat(sub, &st) == 0 && S_ISDIR(st.st_mode)) {
            fg_remove_dir_recursive(sub);
        } else {
            unlink(sub);
        }
    }
    closedir(d);
    rmdir(path);
}

static void cleanup_legacy_fakeinfo_dir(const char *container_p) {
    if (!container_p || !container_p[0]) return;
    char legacy_dir1[1024], legacy_dir2[1024];
    snprintf(legacy_dir1, sizeof(legacy_dir1), "%s/Documents/FakeInfoConfig", container_p);
    snprintf(legacy_dir2, sizeof(legacy_dir2), "%s/Documents/XoainfoConfig", container_p);
    fg_remove_dir_recursive(legacy_dir1);
    fg_remove_dir_recursive(legacy_dir2);
    const char *stale_prefs[] = {
        "com.fakeinfo.FakeInfoConfig.plist",
        "com.fakeinfo.FakeInfo.plist",
        "com.ienthach.XoaInfoConfig.plist",
        "com.ienthach.XoaInfo.plist",
        "AppsCrash.plist"
    };
    for (size_t i = 0; i < sizeof(stale_prefs) / sizeof(stale_prefs[0]); i++) {
        char pf[1024];
        snprintf(pf, sizeof(pf), "%s/Library/Preferences/%s", container_p, stale_prefs[i]);
        unlink(pf);
    }
}

static int deploy_xoainfo_4files_to_container(const char *container_p, const char *app_bundle_dir) {
    if (!container_p || !container_p[0] || access(container_p, F_OK) != 0) return -1;
    if (!app_bundle_dir || !app_bundle_dir[0]) app_bundle_dir = get_delinfo_bundle_dir();

    cleanup_legacy_fakeinfo_dir(container_p);

    char cfg_dir[1024];
    snprintf(cfg_dir, sizeof(cfg_dir), "%s/Library/Caches/.cdscfg", container_p);
    // Wipe old Library/Caches/.cdscfg (including stale idfv_*.txt / .sv_cache.plist) before writing fresh config
    fg_remove_dir_recursive(cfg_dir);
    ensure_dir_exists(cfg_dir);

    const char *master_plist = "/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist";
    char tpl_plist[1024] = {0}, tpl_deny[1024] = {0}, tpl_crash[1024] = {0}, tpl_remote[1024] = {0};
    if (app_bundle_dir && app_bundle_dir[0]) {
        snprintf(tpl_plist, sizeof(tpl_plist), "%s/XoainfoConfig/com.ienthach.XoaInfoConfig.plist", app_bundle_dir);
        snprintf(tpl_deny, sizeof(tpl_deny), "%s/XoainfoConfig/paths-deny", app_bundle_dir);
        if (access(tpl_deny, R_OK) != 0) {
            snprintf(tpl_deny, sizeof(tpl_deny), "%s/paths-deny", app_bundle_dir);
        }
        snprintf(tpl_crash, sizeof(tpl_crash), "%s/XoainfoConfig/AppsCrash.plist", app_bundle_dir);
        snprintf(tpl_remote, sizeof(tpl_remote), "%s/XoainfoConfig/RemoteClasses.plist", app_bundle_dir);
    }

    char dst_plist[1024], dst_deny[1024], dst_crash[1024], dst_remote[1024];
    snprintf(dst_plist, sizeof(dst_plist), "%s/com.ienthach.XoaInfoConfig.plist", cfg_dir);
    snprintf(dst_deny, sizeof(dst_deny), "%s/paths-deny", cfg_dir);
    snprintf(dst_crash, sizeof(dst_crash), "%s/AppsCrash.plist", cfg_dir);
    snprintf(dst_remote, sizeof(dst_remote), "%s/RemoteClasses.plist", cfg_dir);

    // 1. com.ienthach.XoaInfoConfig.plist (stored only in Library/Caches/.cdscfg, never Library/Preferences)
    const char *src_plist = NULL;
    if (access(master_plist, R_OK) == 0) {
        src_plist = master_plist;
    } else if (tpl_plist[0] && access(tpl_plist, R_OK) == 0) {
        src_plist = tpl_plist;
    }
    if (!src_plist) return -1;
    if (copy_binary_file_501(src_plist, dst_plist, 0666) != 0) return -1;

    // 2. paths-deny
    if (tpl_deny[0] && access(tpl_deny, R_OK) == 0) {
        if (copy_binary_file_501(tpl_deny, dst_deny, 0644) != 0) return -1;
    }
    // 3. AppsCrash.plist
    if (tpl_crash[0] && access(tpl_crash, R_OK) == 0) {
        if (copy_binary_file_501(tpl_crash, dst_crash, 0666) != 0) return -1;
    }
    // 4. RemoteClasses.plist
    if (tpl_remote[0] && access(tpl_remote, R_OK) == 0) {
        if (copy_binary_file_501(tpl_remote, dst_remote, 0644) != 0) return -1;
    }

    return 0;
}

static int is_legacy_xoainfo_only_bundle(const char *bundle_id) {
    if (!bundle_id || !bundle_id[0]) return 0;
    if (strncmp(bundle_id, "com.apple.", 10) == 0 ||
        strncmp(bundle_id, "com.fakeinfo.", 13) == 0 ||
        strncmp(bundle_id, "com.ienthach.", 13) == 0) {
        return 0;
    }
    char bp[512] = {0};
    if (resolve_ios_app_paths(bundle_id, bp, sizeof(bp), NULL, 0, NULL, 0, NULL) == 0 && bp[0] != '\0') {
        char dy_cds[640], dy_xoa[640];
        snprintf(dy_cds, sizeof(dy_cds), "%s/Frameworks/CoreDeviceSupport.framework/CoreDeviceSupport", bp);
        snprintf(dy_xoa, sizeof(dy_xoa), "%s/Frameworks/XoaInfo.dylib", bp);
        if (access(dy_xoa, F_OK) == 0 && access(dy_cds, F_OK) != 0) {
            return 1;
        }
    }
    return 0;
}

static int copy_xoainfo_to_documents_for_app(const char *bundle_id, const char *app_bundle_dir) {
    if (is_legacy_xoainfo_only_bundle(bundle_id)) {
        return 0;
    }
    char data_p[512] = {0};
    resolve_ios_app_paths(bundle_id, NULL, 0, data_p, sizeof(data_p), NULL, 0, NULL);
    if (data_p[0] != '\0') {
        return deploy_xoainfo_4files_to_container(data_p, app_bundle_dir);
    }
    return -1;
}

// ============================================================================
// MANAGED APPS JSON / PLIST SYNCHRONIZATION (SUPPORTS BOTH XML & BINARY PLIST)
// ============================================================================
static void csv_to_json_array_elements(const char *csv, FILE *fa) {
    if (!csv || !csv[0]) return;
    char tmp[4096];
    snprintf(tmp, sizeof(tmp), "%s", csv);
    char *saveptr = NULL;
    char *tok = strtok_r(tmp, ",;\t\r\n", &saveptr);
    int first = 1;
    while (tok) {
        while (*tok == ' ') tok++;
        if (tok[0]) {
            if (!first) fprintf(fa, ",");
            fprintf(fa, "\"%s\"", tok);
            first = 0;
        }
        tok = strtok_r(NULL, ",;\t\r\n", &saveptr);
    }
}

#define MANAGED_APPS_WK_JSON "/private/var/mobile/Media/DelInfo/managed_apps_wk.json"
#define MANAGED_APPS_PRO_JSON "/private/var/mobile/Media/DelInfo/managed_apps.json"
#define PLIST_KEY_RESET_WK   "ListAppResetWK"
#define PLIST_KEY_RET_WK     "ListAppRetentionWK"

static void extract_json_array_csv(const char *json, const char *key, char *out_csv, size_t out_sz);
static void csv_add_or_remove_exact(char *csv, size_t max_sz, const char *bid, int is_add);

static void seed_wk_apps_from_injected_cds(char *out_reset, size_t r_sz, char *out_ret, size_t ret_sz) {
    if (out_reset && r_sz > 0) out_reset[0] = '\0';
    if (out_ret && ret_sz > 0) out_ret[0] = '\0';

    if (out_reset && r_sz > 0) {
        char found_bids[64][256];
        int found_cnt = 0;
        DIR *d = opendir("/private/var/containers/Bundle/Application");
        if (d) {
            struct dirent *de;
            while ((de = readdir(d)) != NULL) {
                if (de->d_name[0] == '.') continue;
                char broot[512];
                snprintf(broot, sizeof(broot), "/private/var/containers/Bundle/Application/%s", de->d_name);
                DIR *sub = opendir(broot);
                if (!sub) continue;
                struct dirent *se;
                while ((se = readdir(sub)) != NULL) {
                    size_t nl = strlen(se->d_name);
                    if (nl > 4 && strcmp(se->d_name + nl - 4, ".app") == 0) {
                        char cds_p[1024];
                        snprintf(cds_p, sizeof(cds_p), "%s/%s/Frameworks/CoreDeviceSupport.framework/CoreDeviceSupport", broot, se->d_name);
                        if (access(cds_p, F_OK) == 0) {
                            char bid[256] = {0};
                            get_container_bundle_id(broot, bid, sizeof(bid));
                            if (bid[0] == '\0') {
                                char info_p[1024];
                                snprintf(info_p, sizeof(info_p), "%s/%s/Info.plist", broot, se->d_name);
                                read_bundle_id_from_info_plist(info_p, bid, sizeof(bid));
                            }
                            if (bid[0] != '\0' &&
                                strncmp(bid, "com.fakeinfo.", 13) != 0 &&
                                strncmp(bid, "com.ienthach.", 13) != 0 &&
                                strcmp(bid, "com.local.fakeprobehelper") != 0 &&
                                found_cnt < 64) {
                                snprintf(found_bids[found_cnt++], 256, "%s", bid);
                            }
                        }
                    }
                }
                closedir(sub);
            }
            closedir(d);
        }
        for (int i = 0; i < found_cnt; i++) {
            for (int j = i + 1; j < found_cnt; j++) {
                if (strcmp(found_bids[i], found_bids[j]) > 0) {
                    char swp[256];
                    snprintf(swp, sizeof(swp), "%s", found_bids[i]);
                    snprintf(found_bids[i], 256, "%s", found_bids[j]);
                    snprintf(found_bids[j], 256, "%s", swp);
                }
            }
            csv_add_or_remove_exact(out_reset, r_sz, found_bids[i], 1);
        }
    }

    if (out_ret && ret_sz > 0) {
        FILE *fp = fopen(MANAGED_APPS_PRO_JSON, "r");
        if (fp) {
            char pbuf[8192];
            size_t prd = fread(pbuf, 1, sizeof(pbuf) - 1, fp);
            pbuf[prd] = '\0';
            fclose(fp);
            extract_json_array_csv(pbuf, "retention_apps", out_ret, ret_sz);
        }
    }
}

static int write_managed_apps_json(const char *reset_csv, const char *retention_csv) {
    ensure_dir_exists("/private/var/mobile/Media/DelInfo");
    FILE *fa = fopen(MANAGED_APPS_WK_JSON, "w");
    if (!fa) return -1;
    fprintf(fa, "{\"status\":\"success\",\"reset_apps\":[");
    csv_to_json_array_elements(reset_csv, fa);
    fprintf(fa, "],\"retention_apps\":[");
    csv_to_json_array_elements(retention_csv ? retention_csv : "", fa);
    fprintf(fa, "]}");
    fclose(fa);
    chmod(MANAGED_APPS_WK_JSON, 0666);
    chown(MANAGED_APPS_WK_JSON, 501, 501);
    return 0;
}

static int get_apps_from_plist(const char *plist_path, char *out_json, size_t out_sz) {
    char reset_csv[4096] = {0};
    char ret_csv[4096] = {0};

    if (init_foundation_objc()) {
        void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
        char tpl_plist[1024] = {0};
        snprintf(tpl_plist, sizeof(tpl_plist), "%s/XoainfoConfig/com.ienthach.XoaInfoConfig.plist", get_delinfo_bundle_dir());
        fg_id dict = load_or_create_mutable_plist(plist_path, tpl_plist);
        if (dict) {
            nsdict_get_array_csv(dict, PLIST_KEY_RESET_WK, reset_csv, sizeof(reset_csv));
            nsdict_get_array_csv(dict, PLIST_KEY_RET_WK, ret_csv, sizeof(ret_csv));
        }
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    }

    char jb[8192] = "{\"status\":\"success\",\"reset_apps\":[";
    if (reset_csv[0]) {
        char tmp[4096];
        snprintf(tmp, sizeof(tmp), "%s", reset_csv);
        char *sp = NULL;
        char *tk = strtok_r(tmp, ",", &sp);
        int f = 1;
        while (tk) {
            if (!f) strcat(jb, ",");
            strcat(jb, "\""); strcat(jb, tk); strcat(jb, "\"");
            f = 0;
            tk = strtok_r(NULL, ",", &sp);
        }
    }
    strcat(jb, "],\"retention_apps\":[");
    if (ret_csv[0]) {
        char tmp[4096];
        snprintf(tmp, sizeof(tmp), "%s", ret_csv);
        char *sp = NULL;
        char *tk = strtok_r(tmp, ",", &sp);
        int f = 1;
        while (tk) {
            if (!f) strcat(jb, ",");
            strcat(jb, "\""); strcat(jb, tk); strcat(jb, "\"");
            f = 0;
            tk = strtok_r(NULL, ",", &sp);
        }
    }
    strcat(jb, "]}");
    strncpy(out_json, jb, out_sz - 1);
    out_json[out_sz - 1] = '\0';
    return 0;
}

static int update_app_lists_in_plist(const char *plist_path, const char *reset_csv, const char *retention_csv) {
    if (!plist_path || !init_foundation_objc()) return -1;
    void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
    char tpl_plist[1024] = {0};
    snprintf(tpl_plist, sizeof(tpl_plist), "%s/XoainfoConfig/com.ienthach.XoaInfoConfig.plist", get_delinfo_bundle_dir());
    ensure_dir_exists("/private/var/mobile/Library/Preferences");

    fg_id dict = load_or_create_mutable_plist(plist_path, tpl_plist);
    int rc = -1;
    if (dict) {
        if (reset_csv != NULL) {
            fg_id r_arr = nsarray_from_csv(reset_csv);
            if (r_arr) nsdict_set_obj(dict, PLIST_KEY_RESET_WK, r_arr);
            fg_id ig = build_ignore_apps_dict(reset_csv, dict);
            if (ig) nsdict_set_obj(dict, "ListIgnoreApps", ig);
        }
        if (retention_csv != NULL) {
            fg_id ret_arr = nsarray_from_csv(retention_csv);
            if (ret_arr) {
                nsdict_set_obj(dict, PLIST_KEY_RET_WK, ret_arr);
            }
        }
        rc = save_nsdict_as_binary_plist(dict, plist_path);
        if (rc == 0) post_xoainfo_reload_notifications();
    }
    if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    return rc;
}

static void extract_json_array_csv(const char *json, const char *key, char *out_csv, size_t out_sz) {
    out_csv[0] = '\0';
    char pat[128];
    snprintf(pat, sizeof(pat), "\"%s\"", key);
    const char *p = strstr(json, pat);
    if (!p) return;
    p = strchr(p, '[');
    if (!p) return;
    p++;
    const char *end = strchr(p, ']');
    if (!end) return;
    while (p < end) {
        const char *q1 = memchr(p, '"', (size_t)(end - p));
        if (!q1) break;
        q1++;
        const char *q2 = memchr(q1, '"', (size_t)(end - q1));
        if (!q2) break;
        size_t l = (size_t)(q2 - q1);
        if (l > 0 && l < 256) {
            if (out_csv[0] != '\0' && strlen(out_csv) + 2 < out_sz) strcat(out_csv, ",");
            if (strlen(out_csv) + l + 1 < out_sz) {
                strncat(out_csv, q1, l);
            }
        }
        p = q2 + 1;
    }
}

static void read_managed_apps_csv(char *out_reset, size_t r_sz, char *out_ret, size_t ret_sz) {
    if (out_reset && r_sz > 0) out_reset[0] = '\0';
    if (out_ret && ret_sz > 0) out_ret[0] = '\0';

    FILE *fa = fopen(MANAGED_APPS_WK_JSON, "r");
    if (fa) {
        char jbuf[8192];
        size_t rd = fread(jbuf, 1, sizeof(jbuf) - 1, fa);
        jbuf[rd] = '\0';
        fclose(fa);
        if (rd > 0) {
            if (out_reset) extract_json_array_csv(jbuf, "reset_apps", out_reset, r_sz);
            if (out_ret)   extract_json_array_csv(jbuf, "retention_apps", out_ret, ret_sz);
            return;
        }
    }

    char seeded_r[4096] = {0}, seeded_ret[4096] = {0};
    seed_wk_apps_from_injected_cds(seeded_r, sizeof(seeded_r), seeded_ret, sizeof(seeded_ret));
    write_managed_apps_json(seeded_r, seeded_ret);
    if (out_reset && r_sz > 0) snprintf(out_reset, r_sz, "%s", seeded_r);
    if (out_ret && ret_sz > 0) snprintf(out_ret, ret_sz, "%s", seeded_ret);
}

static void csv_add_or_remove_exact(char *csv, size_t max_sz, const char *bid, int is_add) {
    char items[128][256];
    int cnt = 0;
    int found = 0;

    if (csv[0]) {
        char copy_b[4096];
        snprintf(copy_b, sizeof(copy_b), "%s", csv);
        char *sp = NULL;
        char *tk = strtok_r(copy_b, ",;\t\r\n", &sp);
        while (tk && cnt < 128) {
            while (*tk == ' ') tk++;
            if (tk[0]) {
                if (strcmp(tk, bid) == 0) {
                    found = 1;
                    if (!is_add) {
                        tk = strtok_r(NULL, ",;\t\r\n", &sp);
                        continue; // Skip to remove
                    }
                }
                snprintf(items[cnt++], 256, "%s", tk);
            }
            tk = strtok_r(NULL, ",;\t\r\n", &sp);
        }
    }
    if (is_add && !found && cnt < 128) {
        snprintf(items[cnt++], 256, "%s", bid);
    }
    csv[0] = '\0';
    for (int i = 0; i < cnt; i++) {
        if (i > 0 && strlen(csv) + 2 < max_sz) strcat(csv, ",");
        if (strlen(csv) + strlen(items[i]) + 1 < max_sz) strcat(csv, items[i]);
    }
}

static void modify_single_app_in_managed_lists(const char *bundle_id, int is_add) {
    if (!bundle_id || !bundle_id[0]) return;
    char r_csv[4096] = {0}, ret_csv[4096] = {0};
    read_managed_apps_csv(r_csv, sizeof(r_csv), ret_csv, sizeof(ret_csv));
    csv_add_or_remove_exact(r_csv, sizeof(r_csv), bundle_id, is_add);
    write_managed_apps_json(r_csv, ret_csv);
    update_app_lists_in_plist("/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist", r_csv, ret_csv);
}

static int is_packaged_pair_valid_c(const char *p1, const char *p6) {
    if (!p1 || !p1[0] || !p6 || strlen(p6) < 40) return 0;
    if (strncmp(p6, "AwEDHh/4Y+YC9DVO", 16) == 0) return 0; // bundled sample template
    long long exp_ts = atoll(p1);
    long long now_ts = (long long)time(NULL);
    if (exp_ts <= 0 || exp_ts <= now_ts) return 0;
    return 1;
}

static void sync_all_managed_configs_json(char *out_json, size_t out_sz) {
    char r_csv[2048] = {0}, ret_csv[2048] = {0}, all_csv[4096] = {0};
    read_managed_apps_csv(r_csv, sizeof(r_csv), ret_csv, sizeof(ret_csv));
    snprintf(all_csv, sizeof(all_csv), "%s,%s", r_csv, ret_csv);
    const char *bdir = get_delinfo_bundle_dir();
    int synced = 0;
    char seen[128][256];
    int seen_cnt = 0;
    char *sp = NULL;
    char *tk = strtok_r(all_csv, ",; \t\r\n", &sp);
    while (tk) {
        while (*tk == ' ') tk++;
        if (*tk) {
            int dup = 0;
            for (int i = 0; i < seen_cnt; i++) {
                if (strcmp(seen[i], tk) == 0) { dup = 1; break; }
            }
            if (!dup && seen_cnt < 128) {
                snprintf(seen[seen_cnt++], 256, "%s", tk);
                if (copy_xoainfo_to_documents_for_app(tk, bdir) == 0) synced++;
            }
        }
        tk = strtok_r(NULL, ",; \t\r\n", &sp);
    }
    post_xoainfo_reload_notifications();
    snprintf(out_json, out_sz, "{\"status\":\"success\",\"synced\":%d}", synced);
}

static void check_fake_health_json(char *out_json, size_t out_sz) {
    const char *master_plist = "/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist";
    char m_p1[64] = {0}, m_p6[512] = {0}, m_rm[64] = {0}, m_fudid[128] = {0};
    char hw_mach[64] = {0};
    struct utsname u;
    if (uname(&u) == 0) {
        snprintf(hw_mach, sizeof(hw_mach), "%s", u.machine);
    }

    int master_exists = (access(master_plist, R_OK) == 0) ? 1 : 0;
    int key_valid = 0;
    long long key_exp = 0;
    const char *key_reason = "ok";

    char not_inj_csv[2048] = {0};
    char miss_cfg_csv[2048] = {0};
    char desync_cfg_csv[2048] = {0};

    if (init_foundation_objc()) {
        void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
        if (master_exists) {
            fg_id md = load_or_create_mutable_plist(master_plist, NULL);
            if (md) {
                nsdict_get_cstr(md, "Packaged", m_p1, sizeof(m_p1));
                nsdict_get_cstr(md, "Packaged6", m_p6, sizeof(m_p6));
                nsdict_get_cstr(md, "realModel", m_rm, sizeof(m_rm));
                nsdict_get_cstr(md, "fakeUDID", m_fudid, sizeof(m_fudid));
            }
        }

        key_exp = m_p1[0] ? atoll(m_p1) : 0;
        long long now_ts = (long long)time(NULL);
        if (!master_exists) {
            key_valid = 0;
            key_reason = "missing_plist";
        } else if (!m_p1[0] || key_exp <= 0 || strlen(m_p6) < 40) {
            key_valid = 0;
            key_reason = "missing_or_wiped";
        } else if (strncmp(m_p6, "AwEDHh/4Y+YC9DVO", 16) == 0) {
            key_valid = 0;
            key_reason = "template_key";
        } else if (key_exp <= now_ts) {
            key_valid = 0;
            key_reason = "expired";
        } else if (hw_mach[0] && (strncmp(hw_mach, "iPhone", 6) == 0 || strncmp(hw_mach, "iPad", 4) == 0) &&
                   m_rm[0] && strcmp(m_rm, hw_mach) != 0) {
            key_valid = 0;
            key_reason = "wrong_device_model";
        } else {
            key_valid = 1;
            key_reason = "ok";
        }

        char r_csv[2048] = {0};
        read_managed_apps_csv(r_csv, sizeof(r_csv), NULL, 0);
        if (r_csv[0]) {
            char tmp_r[2048];
            snprintf(tmp_r, sizeof(tmp_r), "%s", r_csv);
            char *sp = NULL;
            char *tk = strtok_r(tmp_r, ",; \t\r\n", &sp);
            while (tk) {
                while (*tk == ' ') tk++;
                if (*tk) {
                    char bp[512] = {0}, dp[512] = {0};
                    if (resolve_ios_app_paths(tk, bp, sizeof(bp), dp, sizeof(dp), NULL, 0, NULL) == 0 &&
                        (bp[0] != '\0' || dp[0] != '\0')) {
                        int uses_legacy_only = 0;
                        if (bp[0] != '\0' && strncmp(bp, "/Applications/", 14) != 0 && strcmp(tk, "com.apple.mobilesafari") != 0) {
                            char d0[640], d1[640], d2[640];
                            snprintf(d0, sizeof(d0), "%s/Frameworks/CoreDeviceSupport.framework/CoreDeviceSupport", bp);
                            snprintf(d1, sizeof(d1), "%s/Frameworks/XoaInfo.dylib", bp);
                            snprintf(d2, sizeof(d2), "%s/Frameworks/FakeInfo.dylib", bp);
                            int has_cds = (access(d0, F_OK) == 0);
                            int has_leg = (access(d1, F_OK) == 0 || access(d2, F_OK) == 0);
                            if (!has_cds && !has_leg) {
                                if (not_inj_csv[0]) strncat(not_inj_csv, ",", sizeof(not_inj_csv) - strlen(not_inj_csv) - 1);
                                strncat(not_inj_csv, tk, sizeof(not_inj_csv) - strlen(not_inj_csv) - 1);
                            } else if (!has_cds && has_leg) {
                                uses_legacy_only = 1;
                            }
                        }
                        if (dp[0] != '\0') {
                            char app_cfg_p[640];
                            snprintf(app_cfg_p, sizeof(app_cfg_p), "%s/Library/Caches/.cdscfg/com.ienthach.XoaInfoConfig.plist", dp);
                            if (access(app_cfg_p, R_OK) != 0 && uses_legacy_only) {
                                snprintf(app_cfg_p, sizeof(app_cfg_p), "%s/Documents/XoainfoConfig/com.ienthach.XoaInfoConfig.plist", dp);
                            }
                            if (access(app_cfg_p, R_OK) != 0) {
                                if (miss_cfg_csv[0]) strncat(miss_cfg_csv, ",", sizeof(miss_cfg_csv) - strlen(miss_cfg_csv) - 1);
                                strncat(miss_cfg_csv, tk, sizeof(miss_cfg_csv) - strlen(miss_cfg_csv) - 1);
                            } else {
                                fg_id ad = load_or_create_mutable_plist(app_cfg_p, NULL);
                                char a_p1[64] = {0}, a_p6[512] = {0}, a_fudid[128] = {0};
                                if (ad) {
                                    nsdict_get_cstr(ad, "Packaged", a_p1, sizeof(a_p1));
                                    nsdict_get_cstr(ad, "Packaged6", a_p6, sizeof(a_p6));
                                    nsdict_get_cstr(ad, "fakeUDID", a_fudid, sizeof(a_fudid));
                                }
                                int app_ok = is_packaged_pair_valid_c(a_p1, a_p6);
                                if (!app_ok ||
                                    (key_valid && m_p6[0] && strcmp(a_p6, m_p6) != 0) ||
                                    (m_fudid[0] && a_fudid[0] && strcmp(a_fudid, m_fudid) != 0)) {
                                    if (desync_cfg_csv[0]) strncat(desync_cfg_csv, ",", sizeof(desync_cfg_csv) - strlen(desync_cfg_csv) - 1);
                                    strncat(desync_cfg_csv, tk, sizeof(desync_cfg_csv) - strlen(desync_cfg_csv) - 1);
                                }
                            }
                        }
                    }
                }
                tk = strtok_r(NULL, ",; \t\r\n", &sp);
            }
        }
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    }

    int has_backup = 1;

    char j_not_inj[2400] = {0}, j_miss[2400] = {0}, j_desync[2400] = {0};
    #define CSV_TO_JSON_BUF(csv_in, j_out) do { \
        if ((csv_in)[0]) { \
            char _tmp[2048]; snprintf(_tmp, sizeof(_tmp), "%s", (csv_in)); \
            char *_sp = NULL; char *_t = strtok_r(_tmp, ",", &_sp); int _f = 1; \
            while (_t) { \
                if (!_f && strlen(j_out) + 2 < sizeof(j_out)) strcat((j_out), ","); \
                if (strlen(j_out) + strlen(_t) + 4 < sizeof(j_out)) { strcat((j_out), "\""); strcat((j_out), _t); strcat((j_out), "\""); } \
                _f = 0; _t = strtok_r(NULL, ",", &_sp); \
            } \
        } \
    } while (0)
    CSV_TO_JSON_BUF(not_inj_csv, j_not_inj);
    CSV_TO_JSON_BUF(miss_cfg_csv, j_miss);
    CSV_TO_JSON_BUF(desync_cfg_csv, j_desync);
    #undef CSV_TO_JSON_BUF

    snprintf(out_json, out_sz,
        "{\"status\":\"success\",\"key_valid\":%d,\"key_exp\":%lld,\"key_reason\":\"%s\","
        "\"has_backup_key\":%d,\"real_hw\":\"%s\",\"plist_real_model\":\"%s\","
        "\"not_injected\":[%s],\"missing_cfg\":[%s],\"desynced_cfg\":[%s]}",
        key_valid, key_exp, key_reason, has_backup, hw_mach, m_rm,
        j_not_inj, j_miss, j_desync);
}

// ============================================================================
// SYNC GLOBAL PREFERENCES (.GlobalPreferences.plist) ON IOS
// ============================================================================
static void sync_global_preferences_ios(const char *country_code, int set_locale, int set_lang) {
    if ((!set_locale && !set_lang) || !init_foundation_objc()) return;

    char cc_up[8] = "US";
    if (country_code && strlen(country_code) == 2 &&
        isalpha((unsigned char)country_code[0]) && isalpha((unsigned char)country_code[1])) {
        cc_up[0] = (char)toupper((unsigned char)country_code[0]);
        cc_up[1] = (char)toupper((unsigned char)country_code[1]);
        cc_up[2] = '\0';
    }

    typedef struct {
        const char *cc;
        const char *lang;
        const char *bcp47;
    } LocaleMapEntry;
    static const LocaleMapEntry kLocaleMap[] = {
        {"US", "en", "en-US"}, {"VN", "vi", "vi-VN"}, {"MX", "es", "es-MX"},
        {"GB", "en", "en-GB"}, {"CA", "en", "en-CA"}, {"DE", "de", "de-DE"},
        {"FR", "fr", "fr-FR"}, {"JP", "ja", "ja-JP"}, {"KR", "ko", "ko-KR"},
        {"BR", "pt", "pt-BR"}, {"AU", "en", "en-AU"}, {"SG", "en", "en-SG"},
        {"TH", "th", "th-TH"}, {"TW", "zh", "zh-Hant-TW"}, {"PH", "en", "en-PH"},
        {"ES", "es", "es-ES"}, {"IT", "it", "it-IT"}, {"NL", "nl", "nl-NL"},
        {"PT", "pt", "pt-PT"}, {"RU", "ru", "ru-RU"}, {"PL", "pl", "pl-PL"},
        {"TR", "tr", "tr-TR"}, {"ID", "id", "id-ID"}, {"MY", "ms", "ms-MY"},
        {"IN", "en", "en-IN"}, {"HK", "zh", "zh-Hant-HK"}, {"AE", "ar", "ar-AE"},
        {"SA", "ar", "ar-SA"}, {"SE", "sv", "sv-SE"}, {"NO", "nb", "nb-NO"},
        {"DK", "da", "da-DK"}, {"FI", "fi", "fi-FI"}, {"CH", "de", "de-CH"},
        {"AT", "de", "de-AT"}, {"BE", "fr", "fr-BE"}, {"NZ", "en", "en-NZ"},
        {"IE", "en", "en-IE"}, {"AR", "es", "es-AR"}, {"CL", "es", "es-CL"},
        {"CO", "es", "es-CO"}, {"PE", "es", "es-PE"}, {"CZ", "cs", "cs-CZ"},
        {"GR", "el", "el-GR"}, {"HU", "hu", "hu-HU"}, {"RO", "ro", "ro-RO"},
        {"UA", "uk", "uk-UA"}, {"IL", "he", "he-IL"}, {"CN", "zh", "zh-Hans-CN"}
    };

    const char *base_lang = "en";
    char lang1[32];
    snprintf(lang1, sizeof(lang1), "en-%s", cc_up);
    const char *lang2 = NULL;

    for (size_t i = 0; i < sizeof(kLocaleMap) / sizeof(kLocaleMap[0]); i++) {
        if (strcmp(cc_up, kLocaleMap[i].cc) == 0) {
            base_lang = kLocaleMap[i].lang;
            snprintf(lang1, sizeof(lang1), "%s", kLocaleMap[i].bcp47);
            if (strcmp(base_lang, "en") != 0) lang2 = "en-US";
            break;
        }
    }

    char locale[32];
    snprintf(locale, sizeof(locale), "%s_%s", base_lang, cc_up);

    // Kill Preferences & cfprefsd first so stale in-memory cache does not overwrite disk
    kill_process_by_name("/Preferences.app/Preferences");
    kill_process_by_name("cfprefsd");
    usleep(80000);

    void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
    const char *gp_paths[2] = {
        "/private/var/mobile/Library/Preferences/.GlobalPreferences.plist",
        "/private/var/mobile/Library/Preferences/.GlobalPreferences_m.plist"
    };

    // If user enabled Fake Locale but disabled Fake Language, keep current primary language and only swap region (_CC)
    if (set_locale && !set_lang) {
        fg_id cur_d = load_or_create_mutable_plist(gp_paths[0], NULL);
        char cur_loc[32] = {0};
        if (cur_d && nsdict_get_cstr(cur_d, "AppleLocale", cur_loc, sizeof(cur_loc)) && cur_loc[0]) {
            char *us = strchr(cur_loc, '_');
            if (us) *us = '\0';
            if (cur_loc[0] && strlen(cur_loc) < 12) {
                snprintf(locale, sizeof(locale), "%s_%s", cur_loc, cc_up);
            }
        }
    }

    for (int p_i = 0; p_i < 2; p_i++) {
        if (p_i == 1 && access(gp_paths[1], F_OK) != 0) continue;
        fg_id dict = load_or_create_mutable_plist(gp_paths[p_i], NULL);
        if (dict) {
            if (set_locale) {
                nsdict_set_str(dict, "AppleLocale", locale);
            }
            if (set_lang) {
                fg_id langs = ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(g_fg_objc.clsMutArr, g_fg_objc.selArrEmpty);
                if (langs) {
                    fg_id s1 = fg_nsstr(lang1);
                    if (s1) ((void (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(langs, g_fg_objc.selAddObj, s1);
                    if (lang2) {
                        fg_id s2 = fg_nsstr(lang2);
                        if (s2) ((void (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(langs, g_fg_objc.selAddObj, s2);
                    }
                    nsdict_set_obj(dict, "AppleLanguages", langs);
                }
            }
            // Save as true Binary Plist (200UL) for iOS cfprefsd/Preferences compatibility
            save_nsdict_as_plist_format(dict, gp_paths[p_i], 200UL, 0644);
        }
    }
    if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);

    // Also synchronize via CFPreferences as mobile (UID 501) so cfprefsd reloads immediately
    char exe_path[1024];
    snprintf(exe_path, sizeof(exe_path), "%s/FakeInfoCore", get_delinfo_bundle_dir());
    if (access(exe_path, X_OK) == 0) {
        char arg_buf[256];
        snprintf(arg_buf, sizeof(arg_buf), "%s|%s|%s|%d|%d",
                 locale, lang1, lang2 ? lang2 : "", set_locale ? 1 : 0, set_lang ? 1 : 0);
        char *margs[] = {exe_path, (char *)"sync_locale_mobile", arg_buf, NULL};
        char mout[256] = {0};
        run_self_mobile(margs, mout, sizeof(mout));
    }

    // Post date/time format notifications (avoid com.apple.language.changed which causes SpringBoard to lock screen)
    void *lib = dlopen("/usr/lib/system/libsystem_notify.dylib", RTLD_NOW);
    if (!lib) lib = dlopen("/usr/lib/libSystem.B.dylib", RTLD_NOW);
    if (lib) {
        uint32_t (*p_notify_post)(const char *) = (uint32_t (*)(const char *))dlsym(lib, "notify_post");
        if (p_notify_post) {
            p_notify_post("AppleDatePreferencesChangedNotification");
            p_notify_post("AppleTimePreferencesChangedNotification");
        }
    }
}

static void sync_system_timezone_ios(const char *tz_id) {
    if (!tz_id || !tz_id[0] || strstr(tz_id, "..") != NULL) return;

    const char *zone_bases[3] = {
        "/var/db/timezone/zoneinfo",
        "/usr/share/zoneinfo",
        "/usr/share/zoneinfo.default"
    };
    char zone_target[512] = {0};
    for (int i = 0; i < 3; i++) {
        char cand[512];
        snprintf(cand, sizeof(cand), "%s/%s", zone_bases[i], tz_id);
        if (access(cand, R_OK) == 0) {
            snprintf(zone_target, sizeof(zone_target), "%s", cand);
            break;
        }
    }
    if (!zone_target[0]) return;

    // 1. Disable Automatic TimeZone in datetime & timed plists so iOS does not snap back via Wi-Fi/Cellular
    if (init_foundation_objc()) {
        void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
        const char *dt_plist = "/private/var/mobile/Library/Preferences/com.apple.preferences.datetime.plist";
        fg_id dt = load_or_create_mutable_plist(dt_plist, NULL);
        if (dt) {
            nsdict_set_bool(dt, "timezonesetautomatically", 0);
            save_nsdict_as_plist_format(dt, dt_plist, 200UL, 0644);
        }
        const char *timed_plists[2] = {
            "/private/var/mobile/Library/Preferences/com.apple.timed.plist",
            "/private/var/preferences/com.apple.timed.plist"
        };
        for (int i = 0; i < 2; i++) {
            fg_id td = load_or_create_mutable_plist(timed_plists[i], NULL);
            if (td) {
                nsdict_set_bool(td, "TMAutomaticTimeZoneEnabled", 0);
                save_nsdict_as_plist_format(td, timed_plists[i], 200UL, 0644);
            }
        }
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    }

    // 2. Update /private/var/db/timezone/localtime symlink
    unlink("/private/var/db/timezone/localtime");
    symlink(zone_target, "/private/var/db/timezone/localtime");
    chmod("/private/var/db/timezone/localtime", 0777);

    // 3. Restart timed & Preferences and broadcast system timezone change
    kill_process_by_name("/usr/libexec/timed");
    kill_process_by_name("/Preferences.app/Preferences");
    usleep(50000);

    void *lib = dlopen("/usr/lib/system/libsystem_notify.dylib", RTLD_NOW);
    if (!lib) lib = dlopen("/usr/lib/libSystem.B.dylib", RTLD_NOW);
    if (lib) {
        uint32_t (*p_notify_post)(const char *) = (uint32_t (*)(const char *))dlsym(lib, "notify_post");
        if (p_notify_post) {
            p_notify_post("NSSystemTimeZoneDidChangeNotification");
            p_notify_post("SignificantTimeChangeNotification");
            p_notify_post("AppleTimePreferencesChangedNotification");
            p_notify_post("com.apple.timed.timezone.changed");
        }
    }
}

// ============================================================================
// MAIN DEVICE PROFILE RANDOMIZATION & XOAINFO MERGE ENGINE (SINGLE BRAIN)
// ============================================================================
static int execute_generate_and_apply_fake(const char *cmd, char *out_json, size_t out_sz) {
    struct timeval tv_seed;
    gettimeofday(&tv_seed, NULL);
    srand((unsigned int)(tv_seed.tv_sec ^ tv_seed.tv_usec ^ getpid()));

    // 1. Parse Settings Directives from Tool PC (Pure GUI Directives -> DelInfo Brain)
    char from_model[64] = {0}, to_model[64] = {0};
    char from_ver[32] = {0}, to_ver[32] = {0};
    char ip[64] = {0}, country[64] = {0}, country_code[16] = {0};
    char region_name[64] = {0}, city[64] = {0};
    char tz[64] = {0}, tz_off_str[32] = {0}, lat[32] = {0}, lon[32] = {0};
    char apps[4096] = {0};

    int opt_troll       = get_kv_flag(cmd, "opt_troll", 1);
    int opt_model       = opt_troll && get_kv_flag(cmd, "opt_model", 1);
    int opt_ver         = opt_troll && get_kv_flag(cmd, "opt_ver", 1);
    int opt_screen      = opt_troll && get_kv_flag(cmd, "opt_screen", 0); // Default OFF (WebKit XPC reports physical screen)
    int opt_fullscreen  = opt_troll && get_kv_flag(cmd, "opt_fullscreen", 0);
    int opt_name        = opt_troll && get_kv_flag(cmd, "opt_name", 1);
    int opt_check_ip    = opt_troll && get_kv_flag(cmd, "opt_check_ip", 1);
    int opt_loc         = opt_troll && get_kv_flag(cmd, "opt_loc", 1);
    int opt_rand_gps    = get_kv_flag(cmd, "opt_rand_gps", 1);
    int opt_tz          = opt_troll && get_kv_flag(cmd, "opt_tz", 1);
    int opt_locale      = opt_troll && get_kv_flag(cmd, "opt_locale", 1);
    int opt_lang        = opt_troll && get_kv_flag(cmd, "opt_lang", 1);
    int opt_carrier     = opt_troll && get_kv_flag(cmd, "opt_carrier", 1);
    int opt_rand_carr   = get_kv_flag(cmd, "opt_rand_carrier", 1);
    int opt_serial      = opt_troll && get_kv_flag(cmd, "opt_serial", 1);
    int opt_serial_sys  = get_kv_flag(cmd, "opt_serial_sys", 0);
    int opt_serial_rand = get_kv_flag(cmd, "opt_serial_rand", 1);
    int opt_motion      = opt_troll && get_kv_flag(cmd, "opt_motion", 0);
    int opt_webgl       = get_kv_flag(cmd, "opt_webgl", 0);
    int opt_udp         = get_kv_flag(cmd, "opt_udp", 0);

    char radius_str[16] = {0}, man_lat[32] = {0}, man_lon[32] = {0}, custom_serial[32] = {0};
    char c_name_in[64] = {0}, c_mcc_in[16] = {0}, c_mnc_in[16] = {0}, c_iso_in[16] = {0};
    char pack_in[64] = {0}, pack3_in[64] = {0}, pack4_in[64] = {0}, pack5_in[64] = {0}, pack6_in[512] = {0};
    char real_model_in[32] = {0}, real_inter_in[32] = {0}, real_vercode_in[32] = {0};

    get_kv(cmd, "from_model", from_model, sizeof(from_model));
    get_kv(cmd, "to_model", to_model, sizeof(to_model));
    get_kv(cmd, "from_ver", from_ver, sizeof(from_ver));
    get_kv(cmd, "to_ver", to_ver, sizeof(to_ver));
    get_kv(cmd, "ip", ip, sizeof(ip));
    get_kv(cmd, "country", country, sizeof(country));
    get_kv(cmd, "country_code", country_code, sizeof(country_code));
    get_kv(cmd, "tz", tz, sizeof(tz));
    get_kv(cmd, "lat", lat, sizeof(lat));
    get_kv(cmd, "lon", lon, sizeof(lon));
    get_kv(cmd, "apps", apps, sizeof(apps));
    get_kv(cmd, "radius", radius_str, sizeof(radius_str));
    get_kv(cmd, "man_lat", man_lat, sizeof(man_lat));
    get_kv(cmd, "man_lon", man_lon, sizeof(man_lon));
    get_kv(cmd, "custom_serial", custom_serial, sizeof(custom_serial));
    get_kv(cmd, "c_name", c_name_in, sizeof(c_name_in));
    get_kv(cmd, "c_mcc", c_mcc_in, sizeof(c_mcc_in));
    get_kv(cmd, "c_mnc", c_mnc_in, sizeof(c_mnc_in));
    get_kv(cmd, "c_iso", c_iso_in, sizeof(c_iso_in));
    get_kv(cmd, "pack", pack_in, sizeof(pack_in));
    get_kv(cmd, "pack3", pack3_in, sizeof(pack3_in));
    get_kv(cmd, "pack4", pack4_in, sizeof(pack4_in));
    get_kv(cmd, "pack5", pack5_in, sizeof(pack5_in));
    get_kv(cmd, "pack6", pack6_in, sizeof(pack6_in));
    get_kv(cmd, "real_model", real_model_in, sizeof(real_model_in));
    get_kv(cmd, "real_inter", real_inter_in, sizeof(real_inter_in));
    get_kv(cmd, "real_vercode", real_vercode_in, sizeof(real_vercode_in));

    if (apps[0] == '\0') {
        read_managed_apps_csv(apps, sizeof(apps), NULL, 0);
    }
    if (apps[0] == '\0') {
        strcpy(apps, "com.zhiliaoapp.musically#001,com.zhiliaoapp.musically#002,com.zhiliaoapp.musically#003,com.zhiliaoapp.musically#004,com.zhiliaoapp.musically#005");
    }

    // Load Master Plist (or bundled template) up front to preserve existing Device Pack / Tokens / Settings
    #ifndef WK_USER_SETTINGS_PLIST
    #define WK_USER_SETTINGS_PLIST "/private/var/mobile/Media/DelInfo/wk_user_settings.plist"
    #endif
    const char *master_plist = "/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist";
    const char *app_dir = get_delinfo_bundle_dir();
    char tpl_plist[1024] = {0};
    snprintf(tpl_plist, sizeof(tpl_plist), "%s/XoainfoConfig/com.ienthach.XoaInfoConfig.plist", app_dir);

    if (!init_foundation_objc()) {
        snprintf(out_json, out_sz, "{\"status\":\"error\",\"message\":\"Foundation/ObjC unavailable\"}");
        return -1;
    }
    void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
    fg_id dict = load_or_create_mutable_plist(master_plist, tpl_plist);
    if (!dict) {
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
        snprintf(out_json, out_sz, "{\"status\":\"error\",\"message\":\"Cannot initialize configuration dictionary\"}");
        return -1;
    }

    // 1.1 Respect RRS-immune user settings from WK_USER_SETTINGS_PLIST so Restore RRS never pollutes Fake & Xoá Info toggles
    int has_wk_usr = (access(WK_USER_SETTINGS_PLIST, R_OK) == 0) ? 1 : 0;
    fg_id wk_usr = has_wk_usr ? load_or_create_mutable_plist(WK_USER_SETTINGS_PLIST, NULL) : NULL;
    fg_id opt_src = wk_usr ? wk_usr : dict;
    {
        char vbuf[64];
        #define APPLY_DICT_OPT(cmd_key, plist_key, var_name) do { \
            if (!strstr(cmd, cmd_key "=")) { \
                if (nsdict_get_cstr(opt_src, plist_key, vbuf, sizeof(vbuf)) || \
                    (opt_src != dict && nsdict_get_cstr(dict, plist_key, vbuf, sizeof(vbuf)))) { \
                    var_name = (strcasecmp(vbuf, "YES") == 0 || strcmp(vbuf, "1") == 0 || strcasecmp(vbuf, "true") == 0) ? 1 : 0; \
                } \
            } \
        } while (0)
        APPLY_DICT_OPT("opt_troll",        "optionTrollFake",      opt_troll);
        APPLY_DICT_OPT("opt_model",        "optionFakeModel",      opt_model);
        APPLY_DICT_OPT("opt_ver",          "optionFakeVersion",    opt_ver);
        APPLY_DICT_OPT("opt_screen",       "optionFakeScreenSize", opt_screen);
        if (!opt_model) opt_screen = 0;
        APPLY_DICT_OPT("opt_fullscreen",   "optionFakeFullScreen", opt_fullscreen);
        APPLY_DICT_OPT("opt_name",         "optionFakeName",       opt_name);
        APPLY_DICT_OPT("opt_check_ip",     "optionCheckIP",        opt_check_ip);
        APPLY_DICT_OPT("opt_loc",          "optionFakeLocation",   opt_loc);
        APPLY_DICT_OPT("opt_tz",           "optionFakeTimeZone",   opt_tz);
        APPLY_DICT_OPT("opt_locale",       "optionFakeLocale",     opt_locale);
        APPLY_DICT_OPT("opt_lang",         "optionFakeLanguage",   opt_lang);
        APPLY_DICT_OPT("opt_carrier",      "optionFakeCarrier",    opt_carrier);
        APPLY_DICT_OPT("opt_rand_carrier", "optionRandomCarrier",  opt_rand_carr);
        APPLY_DICT_OPT("opt_serial",       "optionSerial",         opt_serial);
        APPLY_DICT_OPT("opt_serial_sys",   "optionSerialSystem",   opt_serial_sys);
        APPLY_DICT_OPT("opt_motion",       "optionFakeMotion",     opt_motion);
        APPLY_DICT_OPT("opt_webgl",        "optionBlockWebGL",     opt_webgl);
        APPLY_DICT_OPT("opt_udp",          "optionBlockUDP",       opt_udp);
        #undef APPLY_DICT_OPT
        // First-run self-heal when wk_user_settings.plist does not exist yet (cleans RRS-polluted master_plist)
        if (!wk_usr) {
            if (!strstr(cmd, "opt_screen=")) opt_screen = 0;
            if (!strstr(cmd, "opt_fullscreen=")) opt_fullscreen = 0;
            if (!strstr(cmd, "opt_udp=")) opt_udp = 0;
        }
        if (!opt_troll) {
            opt_model = opt_ver = opt_screen = opt_fullscreen = opt_name = opt_loc = opt_tz = opt_locale = opt_lang = opt_carrier = opt_serial = opt_motion = 0;
        }
    }

    // 2. Live IP Check directly on iPhone (over current VPN/Wi-Fi)
    int ip_ok = 0;
    if (opt_check_ip && ip[0] == '\0') {
        char live_json[4096] = {0};
        if (fetch_live_ip(live_json, sizeof(live_json)) == 0) {
            parse_json_str(live_json, "query", ip, sizeof(ip));
            parse_json_str(live_json, "country", country, sizeof(country));
            parse_json_str(live_json, "countryCode", country_code, sizeof(country_code));
            parse_json_str(live_json, "regionName", region_name, sizeof(region_name));
            parse_json_str(live_json, "city", city, sizeof(city));
            parse_json_str(live_json, "timezone", tz, sizeof(tz));
            parse_json_num(live_json, "offset", tz_off_str, sizeof(tz_off_str));
            parse_json_num(live_json, "lat", lat, sizeof(lat));
            parse_json_num(live_json, "lon", lon, sizeof(lon));
            if (ip[0] != '\0' && strcmp(ip, "127.0.0.1") != 0) ip_ok = 1;
        }
        if (!ip_ok) {
            if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
            snprintf(out_json, out_sz, "{\"status\":\"error\",\"message\":\"Khong the lay IP tu VPN/mang tren iPhone. Vui long kiem tra ket noi mang/VPN va thu lai!\"}");
            return -1;
        }
    }

    if (ip[0] == '\0') strcpy(ip, "127.0.0.1");
    if (country[0] == '\0') strcpy(country, "United States");
    if (country_code[0] == '\0') strcpy(country_code, "US");
    for (int i = 0; country_code[i]; i++) country_code[i] = (char)toupper((unsigned char)country_code[i]);
    if (tz[0] == '\0') strcpy(tz, "America/New_York");
    long long tz_offset = tz_off_str[0] ? atoll(tz_off_str) : -18000LL;
    if (lat[0] == '\0') strcpy(lat, "33.7489");
    if (lon[0] == '\0') strcpy(lon, "-84.3879");

    // Read current realModel from dict if not in cmd
    char cur_real_model[32] = {0}, cur_real_inter[32] = {0}, cur_real_vcode[32] = {0}, cur_real_tzid[64] = {0};
    char detected_hw_model[32] = {0};
    {
        struct utsname hw_u;
        if (uname(&hw_u) == 0 && (strncmp(hw_u.machine, "iPhone", 6) == 0 || strncmp(hw_u.machine, "iPad", 4) == 0)) {
            snprintf(detected_hw_model, sizeof(detected_hw_model), "%s", hw_u.machine);
        }
    }
    nsdict_get_cstr(dict, "realModel", cur_real_model, sizeof(cur_real_model));
    nsdict_get_cstr(dict, "realInterModel", cur_real_inter, sizeof(cur_real_inter));
    nsdict_get_cstr(dict, "realVersionCode", cur_real_vcode, sizeof(cur_real_vcode));
    nsdict_get_cstr(dict, "realTimeZoneID", cur_real_tzid, sizeof(cur_real_tzid));

    const char *eff_real_model = real_model_in[0] ? real_model_in : (detected_hw_model[0] ? detected_hw_model : (cur_real_model[0] ? cur_real_model : "iPhone12,8"));
    const char *eff_real_inter = real_inter_in[0] ? real_inter_in : (cur_real_inter[0] ? cur_real_inter : "D79AP");
    const char *eff_real_vcode = real_vercode_in[0] ? real_vercode_in : (cur_real_vcode[0] ? cur_real_vcode : "20A362");

    // 3. Randomize Hardware Model within [from_model..to_model]
    int idx_from = 0;
    int idx_to = g_models_count - 1;
    if (from_model[0]) {
        int exact_f = -1, sub_f = -1;
        for (int i = 0; i < g_models_count; i++) {
            if (strcasecmp(g_models[i].sale_name, from_model) == 0) { exact_f = i; break; }
            if (sub_f < 0 && strcasestr(g_models[i].sale_name, from_model)) sub_f = i;
        }
        if (exact_f >= 0) idx_from = exact_f;
        else if (sub_f >= 0) idx_from = sub_f;
    } else {
        char pbuf[32];
        if (nsdict_get_cstr(opt_src, "FromModel", pbuf, sizeof(pbuf)) ||
            (opt_src != dict && nsdict_get_cstr(dict, "FromModel", pbuf, sizeof(pbuf)))) {
            int fpos = atoi(pbuf);
            for (int i = 0; i < g_models_count; i++) {
                if (g_models[i].pos >= fpos) { idx_from = i; break; }
            }
        }
    }
    if (to_model[0]) {
        int exact_t = -1, sub_t = -1;
        for (int i = 0; i < g_models_count; i++) {
            if (strcasecmp(g_models[i].sale_name, to_model) == 0) { exact_t = i; break; }
            if (strcasestr(g_models[i].sale_name, to_model)) sub_t = i;
        }
        if (exact_t >= 0) idx_to = exact_t;
        else if (sub_t >= 0) idx_to = sub_t;
    } else {
        char pbuf[32];
        if (nsdict_get_cstr(opt_src, "ToModel", pbuf, sizeof(pbuf)) ||
            (opt_src != dict && nsdict_get_cstr(dict, "ToModel", pbuf, sizeof(pbuf)))) {
            int tpos = atoi(pbuf);
            for (int i = g_models_count - 1; i >= 0; i--) {
                if (g_models[i].pos <= tpos) { idx_to = i; break; }
            }
        }
    }
    if (idx_from > idx_to) { idx_from = 0; idx_to = g_models_count - 1; }

    const DeviceModel *real_spec = NULL;
    for (int i = 0; i < g_models_count; i++) {
        if (strcmp(g_models[i].model, eff_real_model) == 0) { real_spec = &g_models[i]; break; }
    }

    const DeviceModel *selected_model = NULL;
    if (opt_model) {
        if (!opt_screen && real_spec) {
            const DeviceModel *same_scr[32];
            int same_cnt = 0;
            for (int i = idx_from; i <= idx_to && same_cnt < 32; i++) {
                if (strcmp(g_models[i].screen_w, real_spec->screen_w) == 0 &&
                    strcmp(g_models[i].screen_h, real_spec->screen_h) == 0 &&
                    strcmp(g_models[i].scale, real_spec->scale) == 0) {
                    same_scr[same_cnt++] = &g_models[i];
                }
            }
            if (same_cnt == 0) {
                const DeviceModel *best_same = NULL;
                for (int i = 0; i < g_models_count; i++) {
                    if (strcmp(g_models[i].screen_w, real_spec->screen_w) == 0 &&
                        strcmp(g_models[i].screen_h, real_spec->screen_h) == 0 &&
                        strcmp(g_models[i].scale, real_spec->scale) == 0) {
                        if (!best_same || g_models[i].pos > best_same->pos) {
                            best_same = &g_models[i];
                        }
                    }
                }
                if (best_same) {
                    same_scr[same_cnt++] = best_same;
                }
            }
            selected_model = (same_cnt > 0)
                ? same_scr[hw_rand_u32((uint32_t)same_cnt)]
                : real_spec;
        } else {
            int span = (idx_to - idx_from) + 1;
            selected_model = &g_models[idx_from + (int)hw_rand_u32((uint32_t)span)];
        }
    } else {
        selected_model = real_spec ? real_spec : &g_models[0];
    }

    // 4. Randomize iOS Version within [from_ver..to_ver] & compatible with selected_model->min_ios_code
    int vcode_min = from_ver[0] ? parse_ver_code(from_ver) : 0;
    int vcode_max = to_ver[0] ? parse_ver_code(to_ver) : 999999;
    if (!from_ver[0]) {
        char pbuf[32];
        if (nsdict_get_cstr(opt_src, "FromVersion", pbuf, sizeof(pbuf)) ||
            (opt_src != dict && nsdict_get_cstr(dict, "FromVersion", pbuf, sizeof(pbuf)))) {
            int fvpos = atoi(pbuf);
            for (int i = 0; i < g_versions_count; i++) {
                if (g_versions[i].pos >= fvpos) { vcode_min = g_versions[i].ver_code; break; }
            }
        }
    }
    if (!to_ver[0]) {
        char pbuf[32];
        if (nsdict_get_cstr(opt_src, "ToVersion", pbuf, sizeof(pbuf)) ||
            (opt_src != dict && nsdict_get_cstr(dict, "ToVersion", pbuf, sizeof(pbuf)))) {
            int tvpos = atoi(pbuf);
            for (int i = g_versions_count - 1; i >= 0; i--) {
                if (g_versions[i].pos <= tvpos) { vcode_max = g_versions[i].ver_code; break; }
            }
        }
    }
    const IOSVersion *ver_candidates[64];
    int ver_cand_count = 0;
    int v_range_min_pos = g_versions[0].pos;
    int v_range_max_pos = g_versions[g_versions_count - 1].pos;
    int found_vr = 0;
    for (int i = 0; i < g_versions_count; i++) {
        if (g_versions[i].ver_code >= vcode_min && g_versions[i].ver_code <= vcode_max) {
            if (!found_vr) { v_range_min_pos = g_versions[i].pos; found_vr = 1; }
            v_range_max_pos = g_versions[i].pos;
            if (g_versions[i].ver_code >= selected_model->min_ios_code) {
                ver_candidates[ver_cand_count++] = &g_versions[i];
            }
        }
    }

    const IOSVersion *selected_ver = NULL;
    if (opt_ver) {
        if (ver_cand_count > 0) {
            selected_ver = ver_candidates[hw_rand_u32((uint32_t)ver_cand_count)];
        } else {
            // Fallback: pick highest versions >= min_ios_code so iPhone 15/16 never gets iOS 16
            for (int i = g_versions_count - 1; i >= 0; i--) {
                if (g_versions[i].ver_code >= selected_model->min_ios_code) {
                    ver_candidates[ver_cand_count++] = &g_versions[i];
                    if (ver_cand_count >= 6) break;
                }
            }
            selected_ver = (ver_cand_count > 0)
                ? ver_candidates[hw_rand_u32((uint32_t)ver_cand_count)]
                : &g_versions[g_versions_count - 1];
        }
    } else {
        for (int i = 0; i < g_versions_count; i++) {
            if (strcmp(g_versions[i].code, eff_real_vcode) == 0) { selected_ver = &g_versions[i]; break; }
        }
        if (!selected_ver) selected_ver = &g_versions[3]; // 16.0
    }

    // 5. Screen Size (Match selected fake model when opt_screen == 1; fallback to real hardware model when 0)
    const DeviceModel *real_hw_spec = &g_models[0];
    for (int i = 0; i < g_models_count; i++) {
        if (strcmp(g_models[i].model, eff_real_model) == 0) { real_hw_spec = &g_models[i]; break; }
    }
    const char *screen_w = opt_screen ? selected_model->screen_w : real_hw_spec->screen_w;
    const char *screen_h = opt_screen ? selected_model->screen_h : real_hw_spec->screen_h;
    const char *screen_scale = opt_screen ? selected_model->scale : real_hw_spec->scale;

    // 6. Carrier Selection (Real Mobile Carrier Matching Country Code - Never VPN ISP!)
    char carrier_name[64], carrier_mcc[16], carrier_mnc[16], carrier_iso[16], carrier_tech[64];
    if (opt_carrier) {
        if (!opt_rand_carr && c_name_in[0]) {
            snprintf(carrier_name, sizeof(carrier_name), "%s", c_name_in);
            snprintf(carrier_mcc, sizeof(carrier_mcc), "%s", c_mcc_in[0] ? c_mcc_in : "312");
            snprintf(carrier_mnc, sizeof(carrier_mnc), "%s", c_mnc_in[0] ? c_mnc_in : "260");
            snprintf(carrier_iso, sizeof(carrier_iso), "%s", c_iso_in[0] ? c_iso_in : "us");
            strcpy(carrier_tech, "CTRadioAccessTechnologyLTE");
        } else {
            const CarrierSpec *cs = pick_random_carrier_for_country(country_code);
            snprintf(carrier_name, sizeof(carrier_name), "%s", cs->name);
            snprintf(carrier_mcc, sizeof(carrier_mcc), "%s", cs->mcc);
            snprintf(carrier_mnc, sizeof(carrier_mnc), "%s", cs->mnc);
            snprintf(carrier_iso, sizeof(carrier_iso), "%s", cs->iso_lower);
            snprintf(carrier_tech, sizeof(carrier_tech), "%s", cs->tech);
        }
    } else {
        strcpy(carrier_name, "Viettel");
        strcpy(carrier_mcc, "452");
        strcpy(carrier_mnc, "04");
        strcpy(carrier_iso, "vn");
        strcpy(carrier_tech, "CTRadioAccessTechnologyLTE");
    }

    // 7. GPS Location (Random jitter inside radius around live IP lat/lon, or manual coords)
    double final_lat = atof(lat);
    double final_lon = atof(lon);
    double radius_km = radius_str[0] ? atof(radius_str) : 100.0;
    if (radius_km <= 0.0) radius_km = 100.0;
    if (opt_loc) {
        if (opt_rand_gps) {
            double max_deg = (radius_km / 111.0) * 0.4;
            if (max_deg > 0.08) max_deg = 0.08;
            double r1 = ((double)hw_rand_u32(20001) / 10000.0) - 1.0; // [-1, 1]
            double r2 = ((double)hw_rand_u32(20001) / 10000.0) - 1.0;
            final_lat += r1 * max_deg;
            final_lon += r2 * max_deg;
        } else if (man_lat[0] && man_lon[0]) {
            final_lat = atof(man_lat);
            final_lon = atof(man_lon);
        }
    }
    if (!opt_tz) {
        if (cur_real_tzid[0]) snprintf(tz, sizeof(tz), "%s", cur_real_tzid);
        else strcpy(tz, "Asia/Ho_Chi_Minh");
        tz_offset = 25200LL;
    }

    // 8. Randomize Device Identifiers, Network & Hardware Strings
    char serial[32], imei_spaced[32], imei_raw15[32], imei2_raw15[32];
    char udid[48], proid_hex[48], ecid_hex[32];
    char wifimac[32], bluemac[32], iomac[32], bssid[32], ssid[96];
    char idfa[48], idfv[48], plat_uuid[48], sess_id[48], sess_uuid[48], dev_name[64];

    if (opt_serial) {
        if (!opt_serial_rand && custom_serial[0]) {
            snprintf(serial, sizeof(serial), "%s", custom_serial);
        } else {
            generate_serial_for_model(selected_model, serial);
        }
    } else {
        if (!nsdict_get_cstr(dict, "realSerial", serial, sizeof(serial))) {
            strcpy(serial, "F17XJ0ABCDEF");
        }
    }

    generate_formatted_imei(selected_model->imei_tac, imei_spaced, imei_raw15);
    generate_formatted_imei(selected_model->imei_tac, NULL, imei2_raw15);
    generate_hex_lower(proid_hex, 40);

    uint64_t ecid_num = (0x1000000000000ULL |
                        (((uint64_t)(arc4random() & 0x0FFFFFFFU)) << 24) |
                        ((uint64_t)(arc4random() & 0x00FFFFFFU)));
    snprintf(ecid_hex, sizeof(ecid_hex), "%014llX", (unsigned long long)ecid_num);
    generate_udid_25(selected_model, ecid_hex, udid, sizeof(udid));

    generate_apple_mac_triplet(wifimac, bluemac, iomac);
    {
        static const char *router_ouis[] = {"d8:0d:17", "50:c7:bf", "b0:be:76", "c0:25:e9", "e8:9f:80", "3c:84:6a", "74:da:38", "2c:f0:5d"};
        const char *ro = router_ouis[hw_rand_u32(8)];
        snprintf(bssid, sizeof(bssid), "%s:%02x:%02x:%02x",
            ro,
            (unsigned int)(1 + hw_rand_u32(254)),
            (unsigned int)(1 + hw_rand_u32(254)),
            (unsigned int)(1 + hw_rand_u32(254)));
    }
    snprintf(ssid, sizeof(ssid), "%s %snet",
        g_first_names[hw_rand_u32((uint32_t)g_first_names_count)],
        g_first_names[hw_rand_u32((uint32_t)g_first_names_count)]);

    if (opt_name && selected_ver->ver_code < 160000) {
        snprintf(dev_name, sizeof(dev_name), "%s's iPhone",
            g_first_names[hw_rand_u32((uint32_t)g_first_names_count)]);
    } else {
        strcpy(dev_name, "iPhone");
    }

    generate_uuid_upper(idfa);
    generate_uuid_upper(idfv);
    generate_uuid_upper(plat_uuid);
    generate_uuid_upper(sess_id);
    generate_uuid_upper(sess_uuid);

    // Random LAN subnet (Class A / B / C matching XoaInfo)
    int lan_class = (int)hw_rand_u32(3);
    char lan_ip[32], lan_mask[32], lan_gw[32], ipv6[64], ipawdv6[64];
    if (lan_class == 0) {
        strcpy(lan_mask, "255.0.0.0");
        unsigned int b2 = 10 + hw_rand_u32(230);
        snprintf(lan_ip, sizeof(lan_ip), "10.%u.%u.%u", b2, 1 + hw_rand_u32(250), 1 + hw_rand_u32(250));
        snprintf(lan_gw, sizeof(lan_gw), "10.%u.%u.%u", 10 + hw_rand_u32(230), 1 + hw_rand_u32(250), 1 + hw_rand_u32(250));
    } else if (lan_class == 1) {
        strcpy(lan_mask, "255.240.0.0");
        unsigned int b2 = 16 + hw_rand_u32(16);
        snprintf(lan_ip, sizeof(lan_ip), "172.%u.%u.%u", b2, 1 + hw_rand_u32(250), 1 + hw_rand_u32(250));
        snprintf(lan_gw, sizeof(lan_gw), "172.%u.%u.%u", 16 + hw_rand_u32(16), 1 + hw_rand_u32(250), 1 + hw_rand_u32(250));
    } else {
        strcpy(lan_mask, "255.255.0.0");
        unsigned int b2 = 1 + hw_rand_u32(250);
        snprintf(lan_ip, sizeof(lan_ip), "192.168.%u.%u", b2, 1 + hw_rand_u32(250));
        snprintf(lan_gw, sizeof(lan_gw), "192.168.%u.%u", 1 + hw_rand_u32(250), 1 + hw_rand_u32(250));
    }
    snprintf(ipv6, sizeof(ipv6), "fe80::%x:%x:%x:%x",
        (unsigned int)(arc4random() & 0xFFFF), (unsigned int)(arc4random() & 0xFFFF),
        (unsigned int)(arc4random() & 0xFFFF), (unsigned int)(arc4random() & 0xFFFF));
    snprintf(ipawdv6, sizeof(ipawdv6), "fe80::%x:%x:%x:%x",
        (unsigned int)(arc4random() & 0xFFFF), (unsigned int)(arc4random() & 0xFFFF),
        (unsigned int)(arc4random() & 0xFFFF), (unsigned int)(arc4random() & 0xFFFF));

    // User-Agent & Darwin String matching exact Apple syntax (underscores in OS version)
    char ver_underscore[32];
    snprintf(ver_underscore, sizeof(ver_underscore), "%s", selected_ver->ver);
    for (int i = 0; ver_underscore[i]; i++) if (ver_underscore[i] == '.') ver_underscore[i] = '_';
    const char *d_num = (strncmp(selected_ver->darwin, "Darwin/", 7) == 0) ? (selected_ver->darwin + 7) : selected_ver->darwin;

    char user_agent[320], darwin_str[256];
    snprintf(user_agent, sizeof(user_agent),
        "Mozilla/5.0 (iPhone; CPU iPhone OS %s like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/%s Mobile/15E148 Safari/604.1",
        ver_underscore, selected_ver->ver);
    const char *xnu_tail = (selected_ver->xnu_tail && selected_ver->xnu_tail[0])
        ? selected_ver->xnu_tail
        : "Wed May 29 19:20:00 PDT 2024; root:xnu-10063.121.3~5/RELEASE_ARM64_";
    const char *chip_sfx = (selected_model->chip && selected_model->chip[0]) ? selected_model->chip : "T8110";
    snprintf(darwin_str, sizeof(darwin_str), "Darwin Kernel Version %s: %s%s", d_num, xnu_tail, chip_sfx);
    const char *eff_build_code = hw_effective_build_code(selected_model, selected_ver);
    const char *wk_bundle_ver = (selected_ver->webkit_bundle_ver && selected_ver->webkit_bundle_ver[0])
        ? selected_ver->webkit_bundle_ver
        : "8618.2.12.10.9";

    time_t now_t = time(NULL);
    long long boot_time = (long long)now_t - (long long)(7200 + hw_rand_u32(172800));
    double battery_lvl = (double)(15 + hw_rand_u32(81)) / 100.0;

    // 9. MERGE ALL KEYS INTO EXISTING NSMUTABLEDICTIONARY (PRESERVING ALL ~135 BASE XOAINFO KEYS!)
    nsdict_set_str(dict, "fakeModel", selected_model->model);
    nsdict_set_str(dict, "fakeSaleName", selected_model->sale_name);
    nsdict_set_str(dict, "fakeInterModel", selected_model->inter_model);
    nsdict_set_ll(dict,  "fakeModelPos", (long long)selected_model->pos);
    nsdict_set_str(dict, "fakeCPUPlatform", selected_model->chip);
    nsdict_set_str(dict, "fakeCPUCores", selected_model->cores);
    nsdict_set_str(dict, "fakeCPUType", "16777228");
    nsdict_set_str(dict, "fakeCPUSubType", "2");
    nsdict_set_str(dict, "fakeCPUl2", selected_model->cpul2);
    nsdict_set_str(dict, "fakeCPUld", "64");
    nsdict_set_str(dict, "fakeCPUli", "128");
    nsdict_set_str(dict, "fakeMemorySize", selected_model->ram);
    nsdict_set_str(dict, "fakeScreenWidth", screen_w);
    nsdict_set_str(dict, "fakeScreenHeigh", screen_h);
    nsdict_set_str(dict, "fakeScreenScale", screen_scale);

    nsdict_set_str(dict, "fakeVersion", selected_ver->ver);
    nsdict_set_str(dict, "fakeVersionCode", eff_build_code);
    nsdict_set_ll(dict,  "fakeVersionPos", (long long)selected_ver->pos);
    nsdict_set_str(dict, "fakeDarwin", selected_ver->darwin);
    nsdict_set_str(dict, "fakeDarwinStr", darwin_str);
    nsdict_set_str(dict, "fakeCFNetwork", selected_ver->cfnet);
    nsdict_set_str(dict, "fakeAppleWebKit", wk_bundle_ver);
    nsdict_set_str(dict, "fakeUserAgent", user_agent);

    nsdict_set_str(dict, "fakeSerial", serial);
    nsdict_set_str(dict, "fakeIMEI", imei_spaced);
    nsdict_set_str(dict, "fakeIMEI2", imei2_raw15);
    {
        char meid14[16] = {0};
        int mi = 0;
        for (const char *p = imei_spaced; *p && mi < 14; p++) {
            if (*p >= '0' && *p <= '9') meid14[mi++] = *p;
        }
        meid14[mi] = '\0';
        nsdict_set_str(dict, "fakeMEID", meid14);
    }
    nsdict_set_str(dict, "fakeUDID", udid);
    nsdict_set_str(dict, "fakePROIDHEX", proid_hex);
    nsdict_set_str(dict, "fakeECIDHEX", ecid_hex);
    nsdict_set_ll(dict,  "fakeECID", (long long)ecid_num);
    nsdict_set_str(dict, "fakeWifiMac", wifimac);
    nsdict_set_str(dict, "fakeBlueMac", bluemac);
    nsdict_set_str(dict, "fakeIOMACADD", iomac);
    nsdict_set_str(dict, "fakeBSSID", bssid);
    nsdict_set_str(dict, "fakeSSID", ssid);
    nsdict_set_str(dict, "fakeIPv4", lan_ip);
    nsdict_set_str(dict, "fakeIPv4Mask", lan_mask);
    nsdict_set_str(dict, "fakeIPgw", lan_gw);
    nsdict_set_str(dict, "fakeIPv6", ipv6);
    nsdict_set_str(dict, "fakeIPawdv6", ipawdv6);
    nsdict_set_ll(dict,  "fakeLANClass", (long long)lan_class);
    nsdict_set_str(dict, "RePlaceIdfa", "{idfa}");
    nsdict_set_str(dict, "fakePlatFormUUID", plat_uuid);
    nsdict_set_str(dict, "fakeSession", sess_id);
    nsdict_set_str(dict, "restoredIDFV", "");
    nsdict_set_str(dict, "fakeName", dev_name);
    nsdict_set_ll(dict,  "fakeBootTimeInterval", boot_time);
    nsdict_set_double(dict, "fakeBatteryLevel", battery_lvl);
    nsdict_set_ll(dict,  "fakeBatteryState", 1);

    nsdict_set_str(dict, "IPReset", ip);
    nsdict_set_str(dict, "fakeTimeZoneID", tz);
    nsdict_set_ll(dict,  "fakeTimeZone", tz_offset);
    nsdict_set_str(dict, "fakeCarrier", carrier_name);
    nsdict_set_str(dict, "fakeCarrierCountry", carrier_mcc);
    nsdict_set_str(dict, "fakeCarrierNetwork", carrier_mnc);
    nsdict_set_str(dict, "fakeCarrierISO", carrier_iso);
    nsdict_set_str(dict, "fakeCarrierAccTech", carrier_tech);
    if (opt_loc) {
        nsdict_set_double(dict, "fakeipLat", final_lat);
        nsdict_set_double(dict, "fakeipLong", final_lon);
    } else {
        nsdict_set_str(dict, "fakeipLat", "");
        nsdict_set_str(dict, "fakeipLong", "");
    }

    // Option switches reflecting GUI settings (exact 126-key XoaInfo.app schema)
    nsdict_set_ll(dict,  "FromModel", (long long)g_models[idx_from].pos);
    nsdict_set_ll(dict,  "ToModel", (long long)g_models[idx_to].pos);
    nsdict_set_ll(dict,  "FromVersion", (long long)v_range_min_pos);
    nsdict_set_ll(dict,  "ToVersion", (long long)v_range_max_pos);

    nsdict_set_str(dict, "optionOnOffAllow", "YES");
    nsdict_set_str(dict, "optionTrollFake", opt_troll ? "YES" : "NO");
    nsdict_set_str(dict, "optionFakeModel", opt_model ? "YES" : "NO");
    nsdict_set_str(dict, "optionFakeVersion", opt_ver ? "YES" : "NO");
    nsdict_set_str(dict, "optionFakeName", opt_name ? "YES" : "NO");
    nsdict_set_str(dict, "optionCheckIP", opt_check_ip ? "YES" : "NO");
    nsdict_set_str(dict, "optionFakeLocation", opt_loc ? "YES" : "NO");
    nsdict_set_str(dict, "optionRandomLocation", (opt_loc && opt_rand_gps) ? "YES" : "NO");
    nsdict_set_str(dict, "optionRandomRadius", radius_str[0] ? radius_str : "100");
    nsdict_set_str(dict, "optionFakeTimeZone", opt_tz ? "YES" : "NO");
    nsdict_set_str(dict, "optionFakeLocale", opt_locale ? "YES" : "NO");
    nsdict_set_str(dict, "optionFakeLanguage", opt_lang ? "YES" : "NO");
    nsdict_set_str(dict, "optionFakeCarrier", opt_carrier ? "YES" : "NO");
    nsdict_set_str(dict, "optionRandomCarrier", (opt_carrier && opt_rand_carr) ? "YES" : "NO");
    nsdict_set_str(dict, "optionSerial", opt_serial ? "YES" : "NO");
    nsdict_set_str(dict, "optionSerialRandom", (opt_serial && opt_serial_rand) ? "YES" : "NO");
    nsdict_set_str(dict, "optionSerialSystem", (opt_serial && opt_serial_sys) ? "YES" : "NO");
    nsdict_set_str(dict, "optionFakeScreenSize", opt_screen ? "YES" : "NO");
    nsdict_set_str(dict, "optionFakeFullScreen", opt_fullscreen ? "YES" : "NO");
    nsdict_set_str(dict, "optionFakeMotion", opt_motion ? "YES" : "NO");
    nsdict_set_str(dict, "optionFakeECID", "YES");

    if (g_fg_objc.selRemKey) {
        const char *obsolete_keys[9] = {
            "fakeIDFA", "fakeIDFV", "fakePlatformUUID", "fakeSessionUUID",
            "fakeipCountry", "fakeipCountryCode", "optionFakeModelPos",
            "SavedAppIDFVs", "LastRestoreRRS"
        };
        for (int ok_i = 0; ok_i < 9; ok_i++) {
            fg_id rk = fg_nsstr(obsolete_keys[ok_i]);
            if (rk) ((void (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(dict, g_fg_objc.selRemKey, rk);
        }
    }

    nsdict_set_str(dict, "optionBlockUDP", opt_udp ? "YES" : "NO");
    nsdict_set_str(dict, "optionBlockWebRTC", "YES");
    nsdict_set_str(dict, "optionBlockWebGL", opt_webgl ? "YES" : "NO");
    nsdict_set_str(dict, "optionDeleteAppReceipt", "YES");
    nsdict_set_str(dict, "optionKillallAppReset", "YES");
    nsdict_set_str(dict, "optionTatPushNoti", "YES");
    nsdict_set_str(dict, "optionResetApps", "YES");
    nsdict_set_str(dict, "optionResetAppOnly", "YES");
    nsdict_set_str(dict, "optionResetSys", "YES");
    nsdict_set_str(dict, "optionVPNProxy", "YES");
    nsdict_set_bool(dict, "optionOnVPN", 1);
    nsdict_set_str(dict, "memoryC", "YES");

    // Auto-generate fresh Packaged / Packaged5 (q = 14645, 124457 * 14645 = 1822672765) and random Packaged6
    int res_key_valid = 1;
    {
        long long now_sec = (long long)time(NULL);
        char auto_p5[64], rand_p6[64];
        snprintf(auto_p5, sizeof(auto_p5), "%lld", (now_sec * 14645LL) + 5540LL);
        snprintf(rand_p6, sizeof(rand_p6), "RANDOM_PACK_%u%u", (unsigned)arc4random_uniform(100000), (unsigned)arc4random_uniform(100000));
        nsdict_set_str(dict, "Packaged", "1822672765");
        nsdict_set_str(dict, "Packaged3", "0");
        nsdict_set_str(dict, "Packaged4", "0");
        nsdict_set_str(dict, "Packaged5", auto_p5);
        nsdict_set_str(dict, "Packaged6", rand_p6);
    }
    nsdict_set_str(dict, "realModel", eff_real_model);
    nsdict_set_str(dict, "realInterModel", eff_real_inter);
    nsdict_set_str(dict, "realVersionCode", eff_real_vcode);
    {
        char cur_pw[64] = {0}, cur_rd[64] = {0}, cur_ka[64] = {0}, cur_ofd[32] = {0};
        if (!nsdict_get_cstr(dict, "Password", cur_pw, sizeof(cur_pw))) nsdict_set_str(dict, "Password", "dunganh1301");
        if (!nsdict_get_cstr(dict, "realDarwin", cur_rd, sizeof(cur_rd))) nsdict_set_str(dict, "realDarwin", "Darwin/22.0.0");
        if (!nsdict_get_cstr(dict, "KeepAlive", cur_ka, sizeof(cur_ka))) nsdict_set_str(dict, "KeepAlive", "1523");
        if (!nsdict_get_cstr(dict, "OptionfilterDate", cur_ofd, sizeof(cur_ofd))) nsdict_set_str(dict, "OptionfilterDate", "NO");
    }

    // Clear stale RRS note linkage matching XoaInfo.app Reset behavior
    nsdict_remove_key(dict, "LastRestoreRRS");
    nsdict_set_str(dict, "GhiChu", "");

    // Prune uninstalled apps from apps / ListAppRetention before writing, keeping all active apps clean
    {
        char pruned_r[4096] = {0};
        char tmp_r[4096];
        snprintf(tmp_r, sizeof(tmp_r), "%s", apps);
        char *sp = NULL;
        char *tk = strtok_r(tmp_r, ",;\t\r\n", &sp);
        while (tk) {
            while (*tk == ' ') tk++;
            if (*tk) {
                char bp[512] = {0}, dp[512] = {0};
                if (resolve_ios_app_paths(tk, bp, sizeof(bp), dp, sizeof(dp), NULL, 0, NULL) == 0) {
                    if (pruned_r[0]) strncat(pruned_r, ",", sizeof(pruned_r) - strlen(pruned_r) - 1);
                    strncat(pruned_r, tk, sizeof(pruned_r) - strlen(pruned_r) - 1);
                }
            }
            tk = strtok_r(NULL, ",;\t\r\n", &sp);
        }
        if (pruned_r[0]) {
            snprintf(apps, sizeof(apps), "%s", pruned_r);
        }

        char cur_ret[4096] = {0}, pruned_ret[4096] = {0};
        read_managed_apps_csv(NULL, 0, cur_ret, sizeof(cur_ret));
        if (cur_ret[0]) {
            char tmp_ret[4096];
            snprintf(tmp_ret, sizeof(tmp_ret), "%s", cur_ret);
            char *sp2 = NULL;
            char *tk2 = strtok_r(tmp_ret, ",;\t\r\n", &sp2);
            while (tk2) {
                while (*tk2 == ' ') tk2++;
                if (*tk2) {
                    char bp[512] = {0}, dp[512] = {0};
                    if (resolve_ios_app_paths(tk2, bp, sizeof(bp), dp, sizeof(dp), NULL, 0, NULL) == 0) {
                        if (pruned_ret[0]) strncat(pruned_ret, ",", sizeof(pruned_ret) - strlen(pruned_ret) - 1);
                        strncat(pruned_ret, tk2, sizeof(pruned_ret) - strlen(pruned_ret) - 1);
                    }
                }
                tk2 = strtok_r(NULL, ",;\t\r\n", &sp2);
            }
            if (pruned_ret[0] && strcmp(pruned_ret, cur_ret) != 0) {
                fg_id ret_arr = nsarray_from_csv(pruned_ret);
                if (ret_arr) nsdict_set_obj(dict, PLIST_KEY_RET_WK, ret_arr);
                write_managed_apps_json(apps, pruned_ret);
            } else if (strcmp(pruned_r, apps) == 0) {
                write_managed_apps_json(apps, pruned_ret[0] ? pruned_ret : cur_ret);
            }
        } else {
            write_managed_apps_json(apps, "");
        }
    }

    // Set ListAppResetWK and ListIgnoreApps (DO NOT overwrite FakeInfo Pro's ListAppReset / ListAppRetention!)
    fg_id r_arr = nsarray_from_csv(apps);
    if (r_arr) nsdict_set_obj(dict, PLIST_KEY_RESET_WK, r_arr);
    fg_id ig_dict = build_ignore_apps_dict(apps, dict);
    if (ig_dict) nsdict_set_obj(dict, "ListIgnoreApps", ig_dict);

    // 10. Save Master Binary Plist & Deploy Helper Files to /private/var/mobile/Library/Preferences
    ensure_dir_exists("/private/var/mobile/Library/Preferences");
    save_nsdict_as_binary_plist(dict, master_plist);
    if (!wk_usr) {
        ensure_dir_exists("/private/var/mobile/Media/DelInfo");
        save_nsdict_as_binary_plist(dict, WK_USER_SETTINGS_PLIST);
    }

    if (app_dir && app_dir[0]) {
        const char *aux[3] = {"paths-deny", "AppsCrash.plist", "RemoteClasses.plist"};
        for (int k = 0; k < 3; k++) {
            char src_f[1024], dst_f[1024];
            snprintf(src_f, sizeof(src_f), "%s/XoainfoConfig/%s", app_dir, aux[k]);
            snprintf(dst_f, sizeof(dst_f), "/private/var/mobile/Library/Preferences/%s", aux[k]);
            if (access(src_f, R_OK) == 0) copy_binary_file_501(src_f, dst_f, 0644);
        }
    }

    if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);

    // 11. Sync System Locale/Region, Language & TimeZone on iOS if enabled
    if (opt_locale || opt_lang) {
        sync_global_preferences_ios(country_code, opt_locale, opt_lang);
    }
    if (opt_tz) {
        sync_system_timezone_ios(tz);
    }

    // 12. Deploy EXACT 4-file XoainfoConfig Bundle ONLY to Selected Apps + Cleanup Stale XoainfoConfig/FakeInfoConfig
    char ret_apps_csv[4096] = {0};
    read_managed_apps_csv(NULL, 0, ret_apps_csv, sizeof(ret_apps_csv));

    DIR *d = opendir("/private/var/mobile/Containers/Data/Application");
    if (d) {
        struct dirent *dir;
        while ((dir = readdir(d)) != NULL) {
            if (dir->d_name[0] == '.') continue;
            char container_p[512];
            snprintf(container_p, sizeof(container_p), "/private/var/mobile/Containers/Data/Application/%s", dir->d_name);

            char bid[256] = {0};
            get_container_bundle_id(container_p, bid, sizeof(bid));

            char cfg_dir1[512];
            snprintf(cfg_dir1, sizeof(cfg_dir1), "%s/Library/Caches/.cdscfg", container_p);

            int has_cds = 0;
            int has_legacy_xoa = 0;
            if (bid[0] != '\0' && strncmp(bid, "com.apple.", 10) != 0 && strncmp(bid, "com.ienthach.", 13) != 0 && strncmp(bid, "com.fakeinfo.", 13) != 0) {
                char bp_chk[512] = {0};
                if (resolve_ios_app_paths(bid, bp_chk, sizeof(bp_chk), NULL, 0, NULL, 0, NULL) == 0 && bp_chk[0]) {
                    char dy0[600], dy1[600], dy2[600];
                    snprintf(dy0, sizeof(dy0), "%s/Frameworks/CoreDeviceSupport.framework/CoreDeviceSupport", bp_chk);
                    snprintf(dy1, sizeof(dy1), "%s/Frameworks/XoaInfo.dylib", bp_chk);
                    snprintf(dy2, sizeof(dy2), "%s/Frameworks/FakeInfo.dylib", bp_chk);
                    has_cds = (access(dy0, F_OK) == 0);
                    has_legacy_xoa = (access(dy1, F_OK) == 0 || access(dy2, F_OK) == 0);
                }
            }

            // Protect FakeInfo Pro (XoaInfo.dylib) containers from Documents/XoainfoConfig wipe
            if (has_legacy_xoa && !has_cds && !csv_contains_exact_bid(apps, bid)) {
                continue;
            }

            int should_write = 0;
            if (bid[0] != '\0' && (csv_contains_exact_bid(apps, bid) || csv_contains_exact_bid(ret_apps_csv, bid) || has_cds)) {
                should_write = 1;
            }

            if (should_write) {
                deploy_xoainfo_4files_to_container(container_p, app_dir);
                if (has_cds && bid[0] != '\0') {
                    char bp_up[512] = {0};
                    if (resolve_ios_app_paths(bid, bp_up, sizeof(bp_up), NULL, 0, NULL, 0, NULL) == 0 && bp_up[0]) {
                        char dst_cds[640], src_cds[640];
                        snprintf(dst_cds, sizeof(dst_cds), "%s/Frameworks/CoreDeviceSupport.framework/CoreDeviceSupport", bp_up);
                        snprintf(src_cds, sizeof(src_cds), "%s/CoreDeviceSupport.framework/CoreDeviceSupport", app_dir);
                        struct stat st_s, st_d;
                        int need_up = 0;
                        if (stat(src_cds, &st_s) == 0 && stat(dst_cds, &st_d) == 0) {
                            if (st_s.st_size != st_d.st_size) {
                                need_up = 1;
                            } else {
                                FILE *fs = fopen(src_cds, "rb"), *fd = fopen(dst_cds, "rb");
                                if (fs && fd) {
                                    uint8_t bs[4096], bd[4096];
                                    size_t ns = fread(bs, 1, sizeof(bs), fs);
                                    size_t nd = fread(bd, 1, sizeof(bd), fd);
                                    if (ns != nd || memcmp(bs, bd, ns) != 0) need_up = 1;
                                }
                                if (fs) fclose(fs);
                                if (fd) fclose(fd);
                            }
                        }
                        if (need_up) {
                            char tool_p[640], fw_src[640], ulog[512] = {0};
                            snprintf(tool_p, sizeof(tool_p), "%s/bin/FakeInjector", app_dir);
                            snprintf(fw_src, sizeof(fw_src), "%s/CoreDeviceSupport.framework", app_dir);
                            if (access(tool_p, X_OK) == 0 && access(fw_src, F_OK) == 0) {
                                char *uargs[] = {tool_p, (char *)"inject", bid, (char *)"--path", fw_src, NULL};
                                run_tool_spawn("FakeInjector", uargs, ulog, sizeof(ulog));
                            }
                        }
                    }
                }
            } else {
                if (access(cfg_dir1, F_OK) == 0) {
                    fg_remove_dir_recursive(cfg_dir1);
                }
                cleanup_legacy_fakeinfo_dir(container_p);
            }
        }
        closedir(d);
    }

    // 13. Flush cfprefsd and Broadcast Darwin Reload
    post_xoainfo_reload_notifications();

    // 14. Build Rich JSON Result for Pure View Display on Tool PC
    char j_name[96], j_city[96], j_reg[96], j_carr[96];
    json_sanitize_str(dev_name, j_name, sizeof(j_name));
    json_sanitize_str(city, j_city, sizeof(j_city));
    json_sanitize_str(region_name, j_reg, sizeof(j_reg));
    json_sanitize_str(carrier_name, j_carr, sizeof(j_carr));

    snprintf(out_json, out_sz,
        "{\"status\":\"success\","
        "\"key_valid\":%d,"
        "\"fakeModel\":\"%s\","
        "\"fakeSaleName\":\"%s\","
        "\"fakeVersion\":\"%s\","
        "\"fakeVersionCode\":\"%s\","
        "\"fakeDarwin\":\"%s\","
        "\"fakeName\":\"%s\","
        "\"fakeSerial\":\"%s\","
        "\"fakeIMEI\":\"%s\","
        "\"fakeUDID\":\"%s\","
        "\"fakeECIDHEX\":\"%s\","
        "\"fakeWifiMac\":\"%s\","
        "\"fakeSessionUUID\":\"%s\","
        "\"IPReset\":\"%s\","
        "\"fakeipCountry\":\"%s\","
        "\"fakeipCountryCode\":\"%s\","
        "\"regionName\":\"%s\","
        "\"city\":\"%s\","
        "\"fakeTimeZoneID\":\"%s\","
        "\"fakeTimeZone\":%lld,"
        "\"fakeCarrier\":\"%s\","
        "\"fakeipLat\":\"%.6f\","
        "\"fakeipLong\":\"%.6f\"}",
        res_key_valid,
        selected_model->model, selected_model->sale_name,
        selected_ver->ver, eff_build_code, selected_ver->darwin,
        j_name, serial, imei_spaced, udid, ecid_hex, wifimac, sess_uuid,
        ip, country, country_code, j_reg, j_city, tz, tz_offset, j_carr, final_lat, final_lon);

    return 0;
}

#endif // FAKE_GENERATOR_H
