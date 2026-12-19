#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <pthread.h>
#include <dlfcn.h>
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <errno.h>
#include <mach-o/dyld.h>
#include <libgen.h>
#include <copyfile.h>

#include <stdint.h>
#include <signal.h>
#include <dirent.h>
#include <sys/stat.h>
#include <spawn.h>
#include <sys/wait.h>

static int kill_process_by_name_sig(const char *proc_name, int sig);
static int kill_process_by_name(const char *proc_name);
static int run_self_mobile(char *const argv[], char *out_buf, size_t out_max);
static int run_tool_spawn(const char *tool_name, char *const argv[], char *out_buf, size_t out_max);
#include "fake_generator.h"

typedef void sqlite3;
typedef void sqlite3_stmt;

static int kill_process_by_name_sig(const char *proc_name, int sig) {
    if (!proc_name || !proc_name[0]) return 0;
    typedef int (*proc_listpids_fn)(uint32_t, uint32_t, void *, int);
    typedef int (*proc_name_fn)(int, void *, uint32_t);
    typedef int (*proc_pidpath_fn)(int, void *, uint32_t);

    // On iOS, proc_listpids/proc_name/proc_pidpath reside in libsystem_kernel.dylib (RTLD_DEFAULT), NOT macOS-only /usr/lib/libproc.dylib
    proc_listpids_fn p_proc_listpids = (proc_listpids_fn)dlsym(RTLD_DEFAULT, "proc_listpids");
    proc_name_fn     p_proc_name     = (proc_name_fn)dlsym(RTLD_DEFAULT, "proc_name");
    proc_pidpath_fn  p_proc_pidpath  = (proc_pidpath_fn)dlsym(RTLD_DEFAULT, "proc_pidpath");
    void *lp = NULL;
    if (!p_proc_listpids || (!p_proc_name && !p_proc_pidpath)) {
        const char *libs[3] = {
            "/usr/lib/system/libsystem_kernel.dylib",
            "/usr/lib/libSystem.B.dylib",
            "/usr/lib/libproc.dylib"
        };
        for (int li = 0; li < 3 && !lp; li++) {
            lp = dlopen(libs[li], RTLD_NOW);
            if (lp) {
                if (!p_proc_listpids) p_proc_listpids = (proc_listpids_fn)dlsym(lp, "proc_listpids");
                if (!p_proc_name)     p_proc_name     = (proc_name_fn)dlsym(lp, "proc_name");
                if (!p_proc_pidpath)  p_proc_pidpath  = (proc_pidpath_fn)dlsym(lp, "proc_pidpath");
            }
        }
    }

    if (p_proc_listpids && (p_proc_name || p_proc_pidpath)) {
        pid_t self_pid = getpid();
        pid_t parent_pid = getppid();
        pid_t pids[4096];
        int bytes = p_proc_listpids(1, 0, pids, (int)sizeof(pids));
        if (bytes > 0) {
            int n = bytes / (int)sizeof(pid_t);
            int killed = 0;
            for (int i = 0; i < n; i++) {
                pid_t pid = pids[i];
                if (pid <= 1 || pid == self_pid || pid == parent_pid) continue;
                int matched = 0;
                if (p_proc_pidpath) {
                    char pathbuf[1024] = {0};
                    if (p_proc_pidpath(pid, pathbuf, sizeof(pathbuf)) > 0 && strstr(pathbuf, proc_name) != NULL) {
                        matched = 1;
                    }
                }
                if (!matched && p_proc_name) {
                    char name[256] = {0};
                    if (p_proc_name(pid, name, sizeof(name)) > 0 && strstr(name, proc_name) != NULL) {
                        matched = 1;
                    }
                }
                if (matched) {
                    if (kill(pid, sig) == 0) {
                        killed++;
                    }
                }
            }
            if (lp) dlclose(lp);
            return killed;
        }
    }
    if (lp) dlclose(lp);
    return 0;
}

static int kill_process_by_name(const char *proc_name) {
    return kill_process_by_name_sig(proc_name, SIGKILL);
}

extern int SecItemDelete(fg_id query);
extern int SecItemCopyMatching(fg_id query, fg_id *result);
extern int SecItemAdd(fg_id attributes, fg_id *result);
extern fg_id kSecClass;
extern fg_id kSecClassGenericPassword;
extern fg_id kSecAttrAccessGroup;
extern fg_id kSecMatchLimit;
extern fg_id kSecMatchLimitAll;
extern fg_id kSecReturnAttributes;
extern fg_id kSecReturnPersistentRef;
extern fg_id kSecValuePersistentRef;
extern fg_id kSecUseAuthenticationUI;
extern fg_id kSecUseAuthenticationUISkip;
extern fg_id kCFBooleanTrue;
extern fg_id CFDictionaryCreateMutable(fg_id allocator, long capacity, const void *keyCallBacks, const void *valueCallBacks);
extern void CFDictionarySetValue(fg_id theDict, const void *key, const void *value);
extern long CFArrayGetCount(fg_id theArray);
extern fg_id CFArrayGetValueAtIndex(fg_id theArray, long idx);
extern long CFDictionaryGetCount(fg_id theDict);
extern unsigned long CFGetTypeID(fg_id cf);
extern unsigned long CFDictionaryGetTypeID(void);
extern fg_id CFErrorCreate(fg_id allocator, fg_id domain, long code, fg_id userInfo);
extern fg_id kCFErrorDomainOSStatus;
extern const char kCFTypeDictionaryKeyCallBacks;
extern const char kCFTypeDictionaryValueCallBacks;
extern int UIApplicationMain(int argc, char *argv[], fg_id principalClassName, fg_id delegateClassName);

static int run_self_mobile(char *const argv[], char *out_buf, size_t out_max);
static int run_child_plain(const char *exe_path, char *const argv[], char *out_buf, size_t out_max);
static int run_tool_spawn(const char *tool_name, char *const argv[], char *out_buf, size_t out_max);

static void fix_keychain_db_ownership(void) {
    const char *kc_files[3] = {
        "/private/var/Keychains/keychain-2.db",
        "/private/var/Keychains/keychain-2.db-wal",
        "/private/var/Keychains/keychain-2.db-shm"
    };
    for (int i = 0; i < 3; i++) {
        if (access(kc_files[i], F_OK) == 0) {
            chown(kc_files[i], 64, 64);
        }
    }
}

static int clean_apps_keychain_sqlite_root(const char *apps_input) {
    if (getuid() != 0) return 0;
    const char *eff_input = (apps_input && apps_input[0]) ? apps_input : "com.zhiliaoapp.musically";
    void *sq = dlopen("/usr/lib/libsqlite3.dylib", RTLD_NOW);
    if (!sq) return 0;

    int (*p_open)(const char *, sqlite3 **) = (int (*)(const char*, sqlite3**))dlsym(sq, "sqlite3_open");
    int (*p_exec)(sqlite3 *, const char *, void*, void*, char **) = (int (*)(sqlite3*, const char*, void*, void*, char**))dlsym(sq, "sqlite3_exec");
    int (*p_changes)(sqlite3 *) = (int (*)(sqlite3*))dlsym(sq, "sqlite3_changes");
    int (*p_close)(sqlite3 *) = (int (*)(sqlite3*))dlsym(sq, "sqlite3_close");
    if (!p_open || !p_exec || !p_close) {
        dlclose(sq);
        return 0;
    }

    char where_clause[2560] = {0};
    char tmp[2048];
    snprintf(tmp, sizeof(tmp), "%s", eff_input);
    char *sp = NULL;
    char *tok = strtok_r(tmp, ",; \t\r\n", &sp);
    int cnt = 0;
    int added_tt_groups = 0;
    while (tok) {
        while (*tok == ' ') tok++;
        char clean[128];
        snprintf(clean, sizeof(clean), "%s", tok);
        char *h = strchr(clean, '#');
        if (h) *h = '\0';
        for (size_t i = 0; clean[i]; i++) {
            if (clean[i] == '\'' || clean[i] == '"' || clean[i] == ';') clean[i] = '\0';
        }
        if (strlen(clean) >= 4) {
            if (cnt > 0) strncat(where_clause, " OR ", sizeof(where_clause) - strlen(where_clause) - 1);
            char part[256];
            snprintf(part, sizeof(part), "agrp LIKE '%%%s%%'", clean);
            strncat(where_clause, part, sizeof(where_clause) - strlen(where_clause) - 1);
            cnt++;
            if (!added_tt_groups && (strstr(clean, "musically") || strstr(clean, "tiktok") || strstr(clean, "ss.iphone.ugc"))) {
                strncat(where_clause,
                        " OR agrp LIKE '%TQ62GSZBBR%' OR agrp LIKE '%858FPG75R9%' OR agrp LIKE '%MJ797D8U6F%'"
                        " OR agrp LIKE '%56655Y85AD%' OR agrp LIKE '%3QQM7N6NRR.notes.3u%'"
                        " OR agrp LIKE '%Bytemod%' OR agrp LIKE '%bytedance%' OR agrp LIKE '%zhiliaoapp%' OR agrp LIKE '%ss.iphone.ugc%'"
                        " OR agrp LIKE '%com.apple.appattest%'",
                        sizeof(where_clause) - strlen(where_clause) - 1);
                added_tt_groups = 1;
            }
        }
        tok = strtok_r(NULL, ",; \t\r\n", &sp);
    }

    if (where_clause[0] == '\0') {
        dlclose(sq);
        return 0;
    }

    sqlite3 *db = NULL;
    int total_deleted = 0;
    if (p_open("/private/var/Keychains/keychain-2.db", &db) == 0 && db) {
        const char *tables[4] = {"genp", "inet", "cert", "keys"};
        for (int t = 0; t < 4; t++) {
            char sql[3072];
            snprintf(sql, sizeof(sql), "DELETE FROM %s WHERE %s;", tables[t], where_clause);
            if (p_exec(db, sql, NULL, NULL, NULL) == 0 && p_changes) {
                total_deleted += p_changes(db);
            }
        }
        // Direct purge of com.apple.DC.AppAttestAppUUID (SHA1 F9ECAC2F4A0C425AC3B871AEDD3AEAE76E7792FD)
        // and com.apple.DC.DeviceCheckToken (SHA1 781350193C0624B35AF251EFA3B991E09CFFB773) + appattest identities
        const char *dc_sqls[3] = {
            "DELETE FROM genp WHERE agrp LIKE '%com.apple.appattest%'"
            " OR svce = X'F9ECAC2F4A0C425AC3B871AEDD3AEAE76E7792FD' OR acct = X'F9ECAC2F4A0C425AC3B871AEDD3AEAE76E7792FD'"
            " OR svce = X'781350193C0624B35AF251EFA3B991E09CFFB773' OR acct = X'781350193C0624B35AF251EFA3B991E09CFFB773'"
            " OR svce LIKE '%com.apple.DC.AppAttestAppUUID%' OR acct LIKE '%com.apple.DC.AppAttestAppUUID%'"
            " OR svce LIKE '%com.apple.DC.DeviceCheckToken%' OR acct LIKE '%com.apple.DC.DeviceCheckToken%';",
            "DELETE FROM inet WHERE svce = X'F9ECAC2F4A0C425AC3B871AEDD3AEAE76E7792FD' OR acct = X'F9ECAC2F4A0C425AC3B871AEDD3AEAE76E7792FD'"
            " OR svce = X'781350193C0624B35AF251EFA3B991E09CFFB773' OR acct = X'781350193C0624B35AF251EFA3B991E09CFFB773'"
            " OR svce LIKE '%com.apple.DC.%' OR acct LIKE '%com.apple.DC.%';",
            "DELETE FROM keys WHERE agrp LIKE '%com.apple.appattest%' OR agrp LIKE '%MJ797D8U6F%';"
        };
        for (int ds = 0; ds < 3; ds++) {
            if (p_exec(db, dc_sqls[ds], NULL, NULL, NULL) == 0 && p_changes) {
                total_deleted += p_changes(db);
            }
        }
        p_exec(db, "PRAGMA wal_checkpoint(TRUNCATE);", NULL, NULL, NULL);
        p_close(db);
    }
    dlclose(sq);
    fix_keychain_db_ownership();
    if (total_deleted > 0) {
        kill_process_by_name("securityd");
        usleep(40000);
    }
    return total_deleted;
}

static int clean_apps_keychain_impl(const char *apps_input, char *out_buf, size_t max_len) {
    char kc_path[1024];
    snprintf(kc_path, sizeof(kc_path), "%s/DelInfoKC", g_app_dir);
    int kc_ok = 0;
    char kc_out[1024] = {0};
    if (access(kc_path, X_OK) == 0) {
        char *args[] = {kc_path, "clean", (char *)(apps_input ? apps_input : ""), NULL};
        int rc = run_child_plain(kc_path, args, kc_out, sizeof(kc_out));
        size_t len = strlen(kc_out);
        while (len > 0 && (kc_out[len - 1] == '\n' || kc_out[len - 1] == '\r')) kc_out[--len] = '\0';
        if (rc == 0 && kc_out[0] == '{') {
            kc_ok = 1;
        }
    }

    int sql_del = clean_apps_keychain_sqlite_root(apps_input);
    if (kc_ok) {
        if (sql_del > 0) {
            char *p_sql = strstr(kc_out, "\"sql_deleted\":0");
            if (p_sql) {
                *p_sql = '\0';
                snprintf(out_buf, max_len, "%s\"sql_deleted\":%d}", kc_out, sql_del);
                return 0;
            }
        }
        snprintf(out_buf, max_len, "%s", kc_out);
        return 0;
    }
    if (sql_del >= 0 && getuid() == 0) {
        snprintf(out_buf, max_len, "{\"status\":\"success\",\"uid\":%d,\"euid\":%d,\"sec_deleted\":0,\"sql_deleted\":%d}",
                 (int)getuid(), (int)geteuid(), sql_del);
        return 0;
    }
    snprintf(out_buf, max_len, "{\"status\":\"error\",\"uid\":%d,\"euid\":%d,\"message\":\"DelInfoKC missing or failed\"}", (int)getuid(), (int)geteuid());
    return -1;
}

int clean_apps_keychain(const char *apps_input, char *out_buf, size_t max_len) {
    return clean_apps_keychain_impl(apps_input, out_buf, max_len);
}

static int repair_keychain_diag(char *out_buf, size_t max_len) {
    char clean_res[512] = {0};
    clean_apps_keychain("com.zhiliaoapp.musically,com.ss.iphone.ugc.Ame", clean_res, sizeof(clean_res));

    const char *kc_files[3] = {
        "/private/var/Keychains/keychain-2.db",
        "/private/var/Keychains/keychain-2.db-wal",
        "/private/var/Keychains/keychain-2.db-shm"
    };
    char perm_info[512] = {0};
    int fixed_owners = 0;
    for (int i = 0; i < 3; i++) {
        struct stat st;
        if (stat(kc_files[i], &st) == 0) {
            char one[128];
            snprintf(one, sizeof(one), "%s%d:%d(%o)", (i > 0 ? "," : ""), (int)st.st_uid, (int)st.st_gid, (unsigned int)(st.st_mode & 0777));
            strncat(perm_info, one, sizeof(perm_info) - strlen(perm_info) - 1);
            if (st.st_uid != 64 || st.st_gid != 64) {
                if (chown(kc_files[i], 64, 64) == 0) fixed_owners++;
            }
        } else {
            strncat(perm_info, (i > 0 ? ",missing" : "missing"), sizeof(perm_info) - strlen(perm_info) - 1);
        }
    }

    char integrity[64] = "unknown";
    int cnt_tq = -1, cnt_858 = -1, cnt_mj = -1;
    void *sq = dlopen("/usr/lib/libsqlite3.dylib", RTLD_NOW);
    if (sq) {
        int (*p_open_v2)(const char *, sqlite3 **, int, const char *) = dlsym(sq, "sqlite3_open_v2");
        int (*p_prep)(sqlite3 *, const char *, int, void **, const char **) = dlsym(sq, "sqlite3_prepare_v2");
        int (*p_step)(void *) = dlsym(sq, "sqlite3_step");
        int (*p_col_int)(void *, int) = dlsym(sq, "sqlite3_column_int");
        const unsigned char *(*p_col_txt)(void *, int) = dlsym(sq, "sqlite3_column_text");
        int (*p_fin)(void *) = dlsym(sq, "sqlite3_finalize");
        int (*p_close)(sqlite3 *) = dlsym(sq, "sqlite3_close");
        if (p_open_v2 && p_prep && p_step && p_col_int && p_col_txt && p_fin && p_close) {
            sqlite3 *db = NULL;
            if (p_open_v2("/private/var/Keychains/keychain-2.db", &db, 1 /* SQLITE_OPEN_READONLY */, NULL) == 0 && db) {
                void *st = NULL;
                if (p_prep(db, "PRAGMA integrity_check;", -1, &st, NULL) == 0 && st) {
                    if (p_step(st) == 100) {
                        const unsigned char *t = p_col_txt(st, 0);
                        if (t) { strncpy(integrity, (const char *)t, sizeof(integrity) - 1); integrity[sizeof(integrity) - 1] = '\0'; }
                    }
                    p_fin(st);
                }
                const char *qs[3] = {
                    "SELECT count(*) FROM genp WHERE agrp LIKE '%TQ62GSZBBR%';",
                    "SELECT count(*) FROM genp WHERE agrp LIKE '%858FPG75R9%';",
                    "SELECT count(*) FROM genp WHERE agrp LIKE '%MJ797D8U6F%';"
                };
                int *outs[3] = {&cnt_tq, &cnt_858, &cnt_mj};
                for (int q = 0; q < 3; q++) {
                    st = NULL;
                    if (p_prep(db, qs[q], -1, &st, NULL) == 0 && st) {
                        if (p_step(st) == 100) *outs[q] = p_col_int(st, 0);
                        p_fin(st);
                    }
                }
                p_close(db);
            }
        }
    }

    snprintf(out_buf, max_len,
             "{\"status\":\"success\",\"perms\":\"%s\",\"fixed_owners\":%d,\"integrity\":\"%s\",\"tq62\":%d,\"858fpg\":%d,\"mj797\":%d}",
             perm_info, fixed_owners, integrity, cnt_tq, cnt_858, cnt_mj);
    return 0;
}

int clean_tiktok_keychain(char *out_buf, size_t max_len) {
    return clean_apps_keychain("", out_buf, max_len);
}

int restore_tiktok_keychain(const char *path, char *out_buf, size_t max_len) {
    int uid = getuid();
    int euid = geteuid();

    const char *actual_path = path;
    if (!actual_path || strlen(actual_path) == 0 || strcmp(actual_path, "default") == 0) {
        if (access("/private/var/mobile/Media/restore.sql", F_OK) == 0) {
            actual_path = "/private/var/mobile/Media/restore.sql";
        } else if (access("/var/mobile/Media/restore.sql", F_OK) == 0) {
            actual_path = "/var/mobile/Media/restore.sql";
        } else if (access("/private/var/mobile/Documents/restore.sql", F_OK) == 0) {
            actual_path = "/private/var/mobile/Documents/restore.sql";
        }
    }

    FILE *f = fopen(actual_path, "rb");
    if (!f) {
        snprintf(out_buf, max_len, "{\"status\":\"error\",\"message\":\"Cannot open restore file %s\",\"uid\":%d}", actual_path ? actual_path : "null", uid);
        return -1;
    }
    fseek(f, 0, SEEK_END);
    long fsize = ftell(f);
    fseek(f, 0, SEEK_SET);

    char *buf = malloc(fsize + 1);
    if (!buf) {
        fclose(f);
        snprintf(out_buf, max_len, "{\"status\":\"error\",\"message\":\"malloc failed\"}");
        return -2;
    }
    fread(buf, 1, fsize, f);
    buf[fsize] = '\0';
    fclose(f);

    void *sq = dlopen("/usr/lib/libsqlite3.dylib", RTLD_NOW);
    if (!sq) {
        free(buf);
        snprintf(out_buf, max_len, "{\"status\":\"error\",\"message\":\"dlopen sqlite failed\"}");
        return -3;
    }

    int (*p_sqlite3_open)(const char *filename, sqlite3 **ppDb) = dlsym(sq, "sqlite3_open");
    int (*p_sqlite3_exec)(sqlite3*, const char *sql, int (*callback)(void*,int,char**,char**), void *, char **errmsg) = dlsym(sq, "sqlite3_exec");
    int (*p_sqlite3_close)(sqlite3*) = dlsym(sq, "sqlite3_close");

    if (!p_sqlite3_open || !p_sqlite3_exec || !p_sqlite3_close) {
        free(buf);
        snprintf(out_buf, max_len, "{\"status\":\"error\",\"message\":\"dlsym sqlite failed\"}");
        return -4;
    }

    sqlite3 *db = NULL;
    int rc = p_sqlite3_open("/private/var/Keychains/keychain-2.db", &db);
    if (rc != 0 || !db) {
        free(buf);
        snprintf(out_buf, max_len, "{\"status\":\"error\",\"message\":\"sqlite open failed: %d\",\"uid\":%d}", rc, uid);
        return -5;
    }

    char *errmsg = NULL;
    rc = p_sqlite3_exec(db, buf, NULL, NULL, &errmsg);
    p_sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE);", NULL, NULL, NULL);
    p_sqlite3_close(db);
    free(buf);
    fix_keychain_db_ownership();

    kill_process_by_name("securityd");
    usleep(50000);

    if (rc == 0) {
        snprintf(out_buf, max_len, "{\"status\":\"success\",\"restored\":true,\"uid\":%d,\"euid\":%d}", uid, euid);
        return 0;
    } else {
        snprintf(out_buf, max_len, "{\"status\":\"error\",\"rc\":%d,\"errmsg\":\"%s\",\"uid\":%d}", rc, errmsg ? errmsg : "unknown", uid);
        return -6;
    }
}

static int remove_dir_contents_recursive(const char *path, const char *keep_name1, const char *keep_name2) {
    DIR *d = opendir(path);
    if (!d) return -1;
    struct dirent *de;
    char subpath[1024];
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        if (keep_name1 && strcmp(de->d_name, keep_name1) == 0) continue;
        if (keep_name2 && strcmp(de->d_name, keep_name2) == 0) continue;
        
        snprintf(subpath, sizeof(subpath), "%s/%s", path, de->d_name);
        struct stat st;
        if (lstat(subpath, &st) == 0) {
            if (S_ISDIR(st.st_mode)) {
                remove_dir_contents_recursive(subpath, NULL, NULL);
                rmdir(subpath);
            } else {
                unlink(subpath);
            }
        }
    }
    closedir(d);
    return 0;
}

static int load_ignore_list_for_bundle(const char *bundle_id, char ignores[][256], int max_items) {
    if (!bundle_id || !bundle_id[0] || max_items <= 0) return 0;
    if (!init_foundation_objc()) return 0;
    fg_id (*m0)(fg_id, fg_SEL) = (fg_id(*)(fg_id, fg_SEL))g_fg_objc.msg;
    fg_id (*m1)(fg_id, fg_SEL, fg_id) = (fg_id(*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg;
    fg_id (*m1s)(fg_id, fg_SEL, const char *) = (fg_id(*)(fg_id, fg_SEL, const char *))g_fg_objc.msg;
    fg_id (*m1u)(fg_id, fg_SEL, unsigned long) = (fg_id(*)(fg_id, fg_SEL, unsigned long))g_fg_objc.msg;
    int (*m1i)(fg_id, fg_SEL, fg_id) = (int(*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg;
    unsigned long (*m0u)(fg_id, fg_SEL) = (unsigned long(*)(fg_id, fg_SEL))g_fg_objc.msg;
    const char *(*m0s)(fg_id, fg_SEL) = (const char *(*)(fg_id, fg_SEL))g_fg_objc.msg;
    void (*m0v)(fg_id, fg_SEL) = (void(*)(fg_id, fg_SEL))g_fg_objc.msg;

    fg_id pool = m0(m0(g_fg_objc.getClass("NSAutoreleasePool"), g_fg_objc.sel("alloc")), g_fg_objc.sel("init"));
    int count = 0;
    fg_id nsPath = m1s(g_fg_objc.getClass("NSString"), g_fg_objc.sel("stringWithUTF8String:"), "/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist");
    fg_id dict = m1(g_fg_objc.getClass("NSDictionary"), g_fg_objc.sel("dictionaryWithContentsOfFile:"), nsPath);
    if (dict) {
        fg_id kIg = m1s(g_fg_objc.getClass("NSString"), g_fg_objc.sel("stringWithUTF8String:"), "ListIgnoreApps");
        fg_id igMap = m1(dict, g_fg_objc.sel("objectForKey:"), kIg);
        if (igMap && m1i(igMap, g_fg_objc.sel("isKindOfClass:"), g_fg_objc.getClass("NSDictionary"))) {
            fg_id kBid = m1s(g_fg_objc.getClass("NSString"), g_fg_objc.sel("stringWithUTF8String:"), bundle_id);
            fg_id arr = m1(igMap, g_fg_objc.sel("objectForKey:"), kBid);
            if (arr && m1i(arr, g_fg_objc.sel("isKindOfClass:"), g_fg_objc.getClass("NSArray"))) {
                unsigned long n = m0u(arr, g_fg_objc.sel("count"));
                for (unsigned long i = 0; i < n && count < max_items; i++) {
                    fg_id item = m1u(arr, g_fg_objc.sel("objectAtIndex:"), i);
                    if (item && m1i(item, g_fg_objc.sel("isKindOfClass:"), g_fg_objc.getClass("NSString"))) {
                        const char *s = m0s(item, g_fg_objc.sel("UTF8String"));
                        if (s && s[0]) {
                            snprintf(ignores[count], 256, "%s", s);
                            count++;
                        }
                    }
                }
            }
        }
    }
    if (pool) m0v(pool, g_fg_objc.sel("drain"));
    return count;
}

static int path_match_mode(const char *rel, char ignores[][256], int ig_cnt) {
    // Returns: 2 = exact/inside ignored (keep completely), 1 = parent of an ignored path (recurse), 0 = safe to delete
    // Always keep essential metadata & XoaInfo config files
    static const char *always_keep[] = {
        ".com.apple.mobile_container_manager.metadata.plist",
        "Library/Caches/.cdscfg",
        "Library/Caches/com.apple.dyld"
    };
    int ak_cnt = (int)(sizeof(always_keep) / sizeof(always_keep[0]));
    size_t rlen = strlen(rel);
    int mode = 0;

    for (int i = 0; i < ak_cnt; i++) {
        const char *k = always_keep[i];
        size_t klen = strlen(k);
        if (strcmp(rel, k) == 0 || (rlen > klen && strncmp(rel, k, klen) == 0 && rel[klen] == '/')) return 2;
        if (klen > rlen && strncmp(k, rel, rlen) == 0 && k[rlen] == '/') mode = 1;
    }
    for (int i = 0; i < ig_cnt; i++) {
        const char *k = ignores[i];
        while (*k == '/') k++;
        size_t klen = strlen(k);
        while (klen > 0 && k[klen - 1] == '/') klen--;
        if (klen == 0) continue;
        if (rlen == klen && strncmp(rel, k, klen) == 0) return 2;
        if (rlen > klen && strncmp(rel, k, klen) == 0 && rel[klen] == '/') return 2;
        if (klen > rlen && strncmp(k, rel, rlen) == 0 && k[rlen] == '/') mode = 1;
    }
    return mode;
}

static void wipe_container_respecting_ignores(const char *root_path, const char *rel_prefix, char ignores[][256], int ig_cnt) {
    char dir_path[1024];
    if (rel_prefix && rel_prefix[0]) snprintf(dir_path, sizeof(dir_path), "%s/%s", root_path, rel_prefix);
    else snprintf(dir_path, sizeof(dir_path), "%s", root_path);

    DIR *d = opendir(dir_path);
    if (!d) return;
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
        char child_rel[512];
        if (rel_prefix && rel_prefix[0]) snprintf(child_rel, sizeof(child_rel), "%s/%s", rel_prefix, ent->d_name);
        else snprintf(child_rel, sizeof(child_rel), "%s", ent->d_name);

        char child_full[1024];
        snprintf(child_full, sizeof(child_full), "%s/%s", dir_path, ent->d_name);

        int m = path_match_mode(child_rel, ignores, ig_cnt);
        if (m == 2) continue;

        struct stat st;
        if (lstat(child_full, &st) != 0) continue;
        if (S_ISDIR(st.st_mode)) {
            if (m == 1) {
                wipe_container_respecting_ignores(root_path, child_rel, ignores, ig_cnt);
            } else {
                remove_dir_contents_recursive(child_full, NULL, NULL);
                rmdir(child_full);
            }
        } else {
            unlink(child_full);
        }
    }
    closedir(d);
}

static int wipe_single_container_ex(const char *container_path, const char *bundle_id) {
    if (!container_path || strlen(container_path) == 0 || access(container_path, F_OK) != 0) {
        return -1;
    }
    char ignores[64][256];
    int ig_cnt = load_ignore_list_for_bundle(bundle_id, ignores, 64);

    wipe_container_respecting_ignores(container_path, "", ignores, ig_cnt);

    // Ensure standard iOS container skeleton directories exist with mobile:mobile (501:501)
    const char *skeleton[] = {"Documents", "Library", "Library/Preferences", "Library/Caches", "tmp"};
    for (int i = 0; i < 5; i++) {
        char p[1024];
        snprintf(p, sizeof(p), "%s/%s", container_path, skeleton[i]);
        mkdir(p, 0755);
        chown(p, 501, 501);
    }
    return 0;
}

static int wipe_single_container(const char *container_path) {
    return wipe_single_container_ex(container_path, NULL);
}

static void wipe_shared_app_group(const char *group_path) {
    if (!group_path || !group_path[0] || access(group_path, F_OK) != 0) return;
    // Keep container metadata plist at root of AppGroup, clean all app data inside
    remove_dir_contents_recursive(group_path, ".com.apple.mobile_container_manager.metadata.plist", "Library");
    char p[1024];
    snprintf(p, sizeof(p), "%s/Library", group_path);
    if (access(p, F_OK) == 0) {
        remove_dir_contents_recursive(p, "Caches", "Preferences");
        char sub[1024];
        snprintf(sub, sizeof(sub), "%s/Library/Caches", group_path);
        remove_dir_contents_recursive(sub, NULL, NULL);
        snprintf(sub, sizeof(sub), "%s/Library/Preferences", group_path);
        remove_dir_contents_recursive(sub, NULL, NULL);
    }
}

static void kill_safari_processes(void) {
    kill_process_by_name("MobileSafari");
    kill_process_by_name("com.apple.WebKit.WebContent");
    kill_process_by_name("com.apple.WebKit.Networking");
    kill_process_by_name("com.apple.WebKit.GPU");
    kill_process_by_name("com.apple.Safari.History");
    kill_process_by_name("com.apple.Safari.SafeBrowsing");
    kill_process_by_name("SafariViewService");
    kill_process_by_name("SafariBookmarksSyncAgent");
    kill_process_by_name("webbookmarksd");
}

static void kill_webkit_xpc_helpers(void) {
    kill_process_by_name("com.apple.WebKit.WebContent");
    kill_process_by_name("com.apple.WebKit.Networking");
    kill_process_by_name("com.apple.WebKit.GPU");
}

static void wipe_safari_system_traces(void) {
    kill_safari_processes();
    usleep(150000);

    unlink("/private/var/mobile/Library/Cookies/Cookies.binarycookies");
    unlink("/private/var/mobile/Library/Cookies/HSTS.plist");
    remove_dir_contents_recursive("/private/var/mobile/Library/Caches/com.apple.mobilesafari", NULL, NULL);
    remove_dir_contents_recursive("/private/var/mobile/Library/Caches/com.apple.SafariViewService", NULL, NULL);
    remove_dir_contents_recursive("/private/var/mobile/Library/WebKit", NULL, NULL);
    remove_dir_contents_recursive("/private/var/mobile/Library/Saved Application State/com.apple.mobilesafari.savedState", NULL, NULL);

    // Wipe /private/var/mobile/Library/Safari/* keeping ONLY Bookmarks* (1:1 XoaInfo.app BT_02_AFTER_RESET)
    DIR *sd = opendir("/private/var/mobile/Library/Safari");
    if (sd) {
        struct dirent *ent;
        while ((ent = readdir(sd)) != NULL) {
            if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
            if (strncmp(ent->d_name, "Bookmarks", 9) == 0 || strcmp(ent->d_name, "com.apple.Bookmarks.lock") == 0) continue;
            char full[1024];
            snprintf(full, sizeof(full), "/private/var/mobile/Library/Safari/%s", ent->d_name);
            struct stat st;
            if (lstat(full, &st) == 0 && S_ISDIR(st.st_mode)) {
                remove_dir_contents_recursive(full, NULL, NULL);
                rmdir(full);
            } else {
                unlink(full);
            }
        }
        closedir(sd);
    }

    // Also wipe Safari Data Container & App Groups (History/Tabs/Cookies/WebKit/SavedState) respecting ListIgnoreApps
    char saf_data[512] = {0};
    char saf_groups[16][512];
    int saf_gcnt = 0;
    if (resolve_ios_app_paths("com.apple.mobilesafari", NULL, 0, saf_data, sizeof(saf_data), saf_groups, 16, &saf_gcnt) == 0) {
        if (saf_data[0]) {
            wipe_single_container_ex(saf_data, "com.apple.mobilesafari");
        }
        for (int g = 0; g < saf_gcnt; g++) {
            wipe_shared_app_group(saf_groups[g]);
        }
    }
}

static int find_container_by_bundle_id(const char *bundle_id, char *out_container_path, size_t max_len) {
    return resolve_ios_app_paths(bundle_id, NULL, 0, out_container_path, max_len, NULL, 0, NULL);
}

static int remove_app_fake_configs(const char *bundle_id) {
    char container_p[512] = {0};
    if (find_container_by_bundle_id(bundle_id, container_p, sizeof(container_p)) == 0 && container_p[0] != '\0') {
        char p[1024];
        snprintf(p, sizeof(p), "%s/Library/Caches/.cdscfg", container_p);
        remove_dir_contents_recursive(p, NULL, NULL);
        rmdir(p);

        snprintf(p, sizeof(p), "%s/Documents/XoainfoConfig", container_p);
        remove_dir_contents_recursive(p, NULL, NULL);
        rmdir(p);

        cleanup_legacy_fakeinfo_dir(container_p);
        return 0;
    }
    return -1;
}

static void scan_all_injected_apps(char *out_json, size_t max_len) {
    char json_buf[8192] = "{\"status\":\"success\",\"injected\":[";
    int first = 1;

    // 1. Scan Injectable App Bundles (/private/var/containers/Bundle/Application)
    DIR *d = opendir("/private/var/containers/Bundle/Application");
    if (d) {
        struct dirent *de;
        while ((de = readdir(d)) != NULL) {
            if (de->d_name[0] == '.') continue;
            char app_dir_p[512];
            snprintf(app_dir_p, sizeof(app_dir_p), "/private/var/containers/Bundle/Application/%s", de->d_name);
            DIR *ad = opendir(app_dir_p);
            if (ad) {
                struct dirent *ade;
                while ((ade = readdir(ad)) != NULL) {
                    size_t nlen = strlen(ade->d_name);
                    if (nlen > 4 && strcmp(ade->d_name + nlen - 4, ".app") == 0) {
                        char fw_p[1024], d0[1024], d1[1024], d2[1024];
                        snprintf(fw_p, sizeof(fw_p), "%s/%s/Frameworks", app_dir_p, ade->d_name);
                        snprintf(d0, sizeof(d0), "%s/CoreDeviceSupport.framework/CoreDeviceSupport", fw_p);
                        snprintf(d1, sizeof(d1), "%s/XoaInfo.dylib", fw_p);
                        snprintf(d2, sizeof(d2), "%s/FakeInfo.dylib", fw_p);
                        if (access(d0, F_OK) == 0 || access(d1, F_OK) == 0 || access(d2, F_OK) == 0) {
                            char bid[256] = {0};
                            // Primary: Container metadata (works cleanly on both App Store bplist00 & TrollStore clones!)
                            get_container_bundle_id(app_dir_p, bid, sizeof(bid));
                            if (bid[0] == '\0') {
                                char ip_p[1024];
                                snprintf(ip_p, sizeof(ip_p), "%s/%s/Info.plist", app_dir_p, ade->d_name);
                                read_bundle_id_from_info_plist(ip_p, bid, sizeof(bid));
                            }
                            if (bid[0] != '\0' && strchr(bid, '.') != NULL) {
                                if (!first) strcat(json_buf, ",");
                                strcat(json_buf, "\"");
                                strcat(json_buf, bid);
                                strcat(json_buf, "\"");
                                first = 0;
                            }
                        }
                    }
                }
                closedir(ad);
            }
        }
        closedir(d);
    }

    // 2. Scan Data Containers that have Documents/XoainfoConfig/com.ienthach.XoaInfoConfig.plist (including Safari!)
    strcat(json_buf, "],\"configured_containers\":[");
    int first_cfg = 1;
    DIR *dc = opendir("/private/var/mobile/Containers/Data/Application");
    if (dc) {
        struct dirent *de;
        while ((de = readdir(dc)) != NULL) {
            if (de->d_name[0] == '.') continue;
            char cp[512], cfg_plist[1024], legacy_plist[1024];
            snprintf(cp, sizeof(cp), "/private/var/mobile/Containers/Data/Application/%s", de->d_name);
            snprintf(cfg_plist, sizeof(cfg_plist), "%s/Library/Caches/.cdscfg/com.ienthach.XoaInfoConfig.plist", cp);
            snprintf(legacy_plist, sizeof(legacy_plist), "%s/Documents/XoainfoConfig/com.ienthach.XoaInfoConfig.plist", cp);
            if (access(cfg_plist, F_OK) == 0 || access(legacy_plist, F_OK) == 0) {
                char bid[256] = {0};
                get_container_bundle_id(cp, bid, sizeof(bid));
                if (bid[0] != '\0' && strchr(bid, '.') != NULL) {
                    if (!first_cfg) strcat(json_buf, ",");
                    strcat(json_buf, "\"");
                    strcat(json_buf, bid);
                    strcat(json_buf, "\"");
                    first_cfg = 0;
                }
            }
        }
        closedir(dc);
    }

    strcat(json_buf, "]}");
    strncpy(out_json, json_buf, max_len - 1);
    out_json[max_len - 1] = '\0';
}

static void bks_terminate_bundle_id(const char *bundle_id) {
    if (!bundle_id || !bundle_id[0] || !init_foundation_objc()) return;
    static void *s_bks = NULL;
    typedef void (*bks_term_fn)(fg_id, int, int, fg_id);
    static bks_term_fn s_term = NULL;
    static int s_init = 0;
    if (!s_init) {
        s_init = 1;
        s_bks = dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_NOW);
        if (s_bks) {
            s_term = (bks_term_fn)dlsym(s_bks, "BKSTerminateApplicationForReasonAndReportWithDescription");
        }
    }
    if (s_term) {
        void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
        fg_id nsBid = fg_nsstr(bundle_id);
        if (nsBid) {
            s_term(nsBid, 5, 0, NULL);
        }
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    }
}

static void kill_app_by_bundle_id(const char *bundle_id, const char *known_bundle_path) {
    if (!bundle_id || !bundle_id[0]) return;
    if (strcmp(bundle_id, "com.apple.mobilesafari") == 0) {
        bks_terminate_bundle_id(bundle_id);
        kill_safari_processes();
        return;
    }
    // 1. Cleanly tear down FrontBoard/BackBoard application scene & jetsam assertion by exact Bundle ID (supports #001..#005)
    bks_terminate_bundle_id(bundle_id);

    char bundle_p[1024] = {0};
    if (known_bundle_path && known_bundle_path[0]) {
        strncpy(bundle_p, known_bundle_path, sizeof(bundle_p) - 1);
    } else {
        resolve_ios_app_paths(bundle_id, bundle_p, sizeof(bundle_p), NULL, 0, NULL, 0, NULL);
    }
    if (bundle_p[0]) {
        // Kill main executable AND any running PlugIns/*.appex inside this exact bundle directory
        kill_process_by_name(bundle_p);
        char info_p[1024], exe_name[256] = {0};
        snprintf(info_p, sizeof(info_p), "%s/Info.plist", bundle_p);
        read_executable_from_info_plist(info_p, exe_name, sizeof(exe_name));
        if (exe_name[0]) {
            kill_process_by_name(exe_name);
        }
        const char *slash = strrchr(bundle_p, '/');
        if (slash && slash[1]) {
            char app_base[256];
            strncpy(app_base, slash + 1, sizeof(app_base) - 1);
            app_base[sizeof(app_base) - 1] = '\0';
            char *dot = strstr(app_base, ".app");
            if (dot) *dot = '\0';
            if (app_base[0] && (!exe_name[0] || strcmp(app_base, exe_name) != 0)) {
                kill_process_by_name(app_base);
            }
        }
    }
    if (strstr(bundle_id, "musically") != NULL || strstr(bundle_id, "tiktok") != NULL ||
        strstr(bundle_id, "ss.iphone.ugc") != NULL || strstr(bundle_id, "Ame") != NULL) {
        kill_process_by_name("TikTok");
        kill_process_by_name("Aweme");
    }
}

static void rrs_rotate_lsd_identifiers(const char *apps_csv);

static int wipe_matching_shared_app_groups(const char *apps_csv) {
    if (!apps_csv || !apps_csv[0]) return 0;
    int has_tiktok = (strstr(apps_csv, "musically") || strstr(apps_csv, "tiktok") || strstr(apps_csv, "ss.iphone.ugc")) ? 1 : 0;
    int wiped = 0;

    DIR *gd = opendir("/private/var/mobile/Containers/Shared/AppGroup");
    if (gd) {
        struct dirent *de;
        while ((de = readdir(gd)) != NULL) {
            if (de->d_name[0] == '.') continue;
            char gp[512], gid[256] = {0};
            snprintf(gp, sizeof(gp), "/private/var/mobile/Containers/Shared/AppGroup/%s", de->d_name);
            get_container_bundle_id(gp, gid, sizeof(gid));
            if (!gid[0]) continue;
            if (strncmp(gid, "group.com.apple.", 16) == 0 || strncmp(gid, "com.apple.", 10) == 0) continue;

            int match = 0;
            if (has_tiktok && (strstr(gid, "musically") || strstr(gid, "tiktok") || strstr(gid, "TikTok") ||
                               strstr(gid, "Bytemod") || strstr(gid, "bytedance") || strstr(gid, "ss.iphone") ||
                               strstr(gid, "zhiliaoapp"))) {
                match = 1;
            }
            if (!match) {
                char tmp[2048];
                snprintf(tmp, sizeof(tmp), "%s", apps_csv);
                char *sp = NULL;
                char *tk = strtok_r(tmp, ",; \t\r\n", &sp);
                while (tk) {
                    char clean[128];
                    snprintf(clean, sizeof(clean), "%s", tk);
                    char *h = strchr(clean, '#');
                    if (h) *h = '\0';
                    if (strlen(clean) >= 5 && strncmp(clean, "com.apple.", 10) != 0 && strstr(gid, clean) != NULL) {
                        match = 1;
                        break;
                    }
                    tk = strtok_r(NULL, ",; \t\r\n", &sp);
                }
            }
            if (match) {
                wipe_shared_app_group(gp);
                wiped++;
            }
        }
        closedir(gd);
    }

    DIR *pd = opendir("/private/var/mobile/Library/SpringBoard/PushStore");
    if (pd) {
        struct dirent *de;
        while ((de = readdir(pd)) != NULL) {
            if (de->d_name[0] == '.') continue;
            int pmatch = 0;
            if (has_tiktok && (strstr(de->d_name, "musically") || strstr(de->d_name, "tiktok") || strstr(de->d_name, "ss.iphone"))) {
                pmatch = 1;
            }
            if (!pmatch) {
                char tmp[2048];
                snprintf(tmp, sizeof(tmp), "%s", apps_csv);
                char *sp = NULL;
                char *tk = strtok_r(tmp, ",; \t\r\n", &sp);
                while (tk) {
                    char clean[128];
                    snprintf(clean, sizeof(clean), "%s", tk);
                    char *h = strchr(clean, '#');
                    if (h) *h = '\0';
                    if (strlen(clean) >= 5 && strstr(de->d_name, clean) != NULL) {
                        pmatch = 1;
                        break;
                    }
                    tk = strtok_r(NULL, ",; \t\r\n", &sp);
                }
            }
            if (pmatch) {
                char pf[600];
                snprintf(pf, sizeof(pf), "/private/var/mobile/Library/SpringBoard/PushStore/%s", de->d_name);
                unlink(pf);
            }
        }
        closedir(pd);
    }
    return wiped;
}

static void fakeinfo_trace_log(const char *msg) {
    if (!msg || !msg[0]) return;
    void (*p_syslog)(int, const char *, ...) = (void (*)(int, const char *, ...))dlsym(RTLD_DEFAULT, "syslog");
    if (p_syslog) {
        p_syslog(5 /* LOG_NOTICE */, "%s", msg);
    }
    mkdir("/private/var/mobile/Media/DelInfo", 0755);
    chown("/private/var/mobile/Media/DelInfo", 501, 501);
    const char *log_p = "/private/var/mobile/Media/DelInfo/fakeinfo_reset.log";
    FILE *fl = fopen(log_p, "a");
    if (fl) {
        time_t now_t = time(NULL);
        fprintf(fl, "[%lld] %s\n", (long long)now_t, msg);
        fclose(fl);
        chmod(log_p, 0644);
        chown(log_p, 501, 501);
    }
}

static void clean_devicecheck_cache_root(void) {
    kill_process_by_name("devicecheckd");
    usleep(30000);
    const char *dc_cache_dirs[2] = {
        "/private/var/mobile/Library/Caches/com.apple.DeviceCheckInternal",
        "/var/mobile/Library/Caches/com.apple.DeviceCheckInternal"
    };
    for (int i = 0; i < 2; i++) {
        if (access(dc_cache_dirs[i], F_OK) == 0) {
            remove_dir_contents_recursive(dc_cache_dirs[i], NULL, NULL);
            rmdir(dc_cache_dirs[i]);
            unlink(dc_cache_dirs[i]);
        }
    }
    fakeinfo_trace_log("[FakeInfo] Cleaned DeviceCheckInternal + AppAttest keys");
}

static int buf_contains_bytes(const uint8_t *buf, size_t len, const void *needle, size_t nlen) {
    if (!buf || !needle || nlen == 0 || len < nlen) return 0;
    const uint8_t *pat = (const uint8_t *)needle;
    size_t limit = len - nlen;
    for (size_t i = 0; i <= limit; i++) {
        if (buf[i] == pat[0] && memcmp(buf + i, pat, nlen) == 0) {
            return 1;
        }
    }
    return 0;
}

static int buf_replace_same_len(uint8_t *buf, size_t len, const void *needle, const void *repl, size_t nlen) {
    if (!buf || !needle || !repl || nlen == 0 || len < nlen) return 0;
    const uint8_t *pat = (const uint8_t *)needle;
    const uint8_t *rep = (const uint8_t *)repl;
    int hits = 0;
    size_t i = 0;
    while (i + nlen <= len) {
        if (buf[i] == pat[0] && memcmp(buf + i, pat, nlen) == 0) {
            memcpy(buf + i, rep, nlen);
            hits++;
            i += nlen;
        } else {
            i++;
        }
    }
    return hits;
}

static int blob_already_has_us_storefront(const uint8_t *blob, size_t len) {
    static const uint8_t u16le_us_6[12] = {'1', 0, '4', 0, '3', 0, '4', 0, '4', 0, '1', 0};
    static const uint8_t u16be_us_6[12] = {0, '1', 0, '4', 0, '3', 0, '4', 0, '4', 0, '1'};
    if (buf_contains_bytes(blob, len, "143441", 6)) return 1;
    if (buf_contains_bytes(blob, len, u16le_us_6, sizeof(u16le_us_6))) return 1;
    if (buf_contains_bytes(blob, len, u16be_us_6, sizeof(u16be_us_6))) return 1;
    return 0;
}

static int patch_accounts3_blob_bytes(uint8_t *blob, size_t len, int is_country_key) {
    if (!blob || len == 0) return 0;
    static const uint8_t u16le_vn_sf[22] = {
        '1', 0, '4', 0, '3', 0, '4', 0, '7', 0, '1', 0, '-', 0, '2', 0, ',', 0, '2', 0, '9', 0
    };
    static const uint8_t u16le_us_sf[22] = {
        '1', 0, '4', 0, '3', 0, '4', 0, '4', 0, '1', 0, '-', 0, '1', 0, ',', 0, '2', 0, '9', 0
    };
    static const uint8_t u16be_vn_sf[22] = {
        0, '1', 0, '4', 0, '3', 0, '4', 0, '7', 0, '1', 0, '-', 0, '2', 0, ',', 0, '2', 0, '9'
    };
    static const uint8_t u16be_us_sf[22] = {
        0, '1', 0, '4', 0, '3', 0, '4', 0, '4', 0, '1', 0, '-', 0, '1', 0, ',', 0, '2', 0, '9'
    };
    static const uint8_t u16le_vn_6[12] = {'1', 0, '4', 0, '3', 0, '4', 0, '7', 0, '1', 0};
    static const uint8_t u16le_us_6[12] = {'1', 0, '4', 0, '3', 0, '4', 0, '4', 0, '1', 0};
    static const uint8_t u16be_vn_6[12] = {0, '1', 0, '4', 0, '3', 0, '4', 0, '7', 0, '1'};
    static const uint8_t u16be_us_6[12] = {0, '1', 0, '4', 0, '3', 0, '4', 0, '4', 0, '1'};
    static const uint8_t u16le_vnm[6] = {'V', 0, 'N', 0, 'M', 0};
    static const uint8_t u16le_usa[6] = {'U', 0, 'S', 0, 'A', 0};
    static const uint8_t u16be_vnm[6] = {0, 'V', 0, 'N', 0, 'M'};
    static const uint8_t u16be_usa[6] = {0, 'U', 0, 'S', 0, 'A'};
    static const uint8_t bplist_vn2[3] = {0x52, 'V', 'N'};
    static const uint8_t bplist_us2[3] = {0x52, 'U', 'S'};
    static const uint8_t bplist_u16_vn2[5] = {0x62, 0, 'V', 0, 'N'};
    static const uint8_t bplist_u16_us2[5] = {0x62, 0, 'U', 0, 'S'};

    int hits = 0;
    hits += buf_replace_same_len(blob, len, "143471-2,29", "143441-1,29", 11);
    hits += buf_replace_same_len(blob, len, u16le_vn_sf, u16le_us_sf, sizeof(u16le_vn_sf));
    hits += buf_replace_same_len(blob, len, u16be_vn_sf, u16be_us_sf, sizeof(u16be_vn_sf));
    hits += buf_replace_same_len(blob, len, "143471", "143441", 6);
    hits += buf_replace_same_len(blob, len, u16le_vn_6, u16le_us_6, sizeof(u16le_vn_6));
    hits += buf_replace_same_len(blob, len, u16be_vn_6, u16be_us_6, sizeof(u16be_vn_6));
    hits += buf_replace_same_len(blob, len, "VNM", "USA", 3);
    hits += buf_replace_same_len(blob, len, u16le_vnm, u16le_usa, sizeof(u16le_vnm));
    hits += buf_replace_same_len(blob, len, u16be_vnm, u16be_usa, sizeof(u16be_vnm));
    hits += buf_replace_same_len(blob, len, bplist_vn2, bplist_us2, sizeof(bplist_vn2));
    hits += buf_replace_same_len(blob, len, bplist_u16_vn2, bplist_u16_us2, sizeof(bplist_u16_vn2));

    if (is_country_key) {
        static const uint8_t u16le_vn2[4] = {'V', 0, 'N', 0};
        static const uint8_t u16le_us2[4] = {'U', 0, 'S', 0};
        static const uint8_t u16be_vn2[4] = {0, 'V', 0, 'N'};
        static const uint8_t u16be_us2[4] = {0, 'U', 0, 'S'};
        if (len == 2 && memcmp(blob, "VN", 2) == 0) {
            memcpy(blob, "US", 2);
            hits++;
        } else if (len == 4 && memcmp(blob, u16le_vn2, 4) == 0) {
            memcpy(blob, u16le_us2, 4);
            hits++;
        } else if (len == 4 && memcmp(blob, u16be_vn2, 4) == 0) {
            memcpy(blob, u16be_us2, 4);
            hits++;
        }
    }
    return hits;
}

static void kill_storefront_accounts_daemons(void) {
    kill_process_by_name("accountsd");
    kill_process_by_name("accountsred");
    kill_process_by_name("storekitd");
    kill_process_by_name("appstored");
    kill_process_by_name("itunesstored");
    kill_process_by_name("cfprefsd");
}

typedef struct {
    int zpk;
    int is_storefront_id;
    int is_country_key;
    int needs_update;
    int needs_delete;
    uint8_t *blob;
    int len;
} acc3_prop_row_t;

static void patch_accounts3_storefront_usa_root(void) {
    const char *acc_db = "/private/var/mobile/Library/Accounts/Accounts3.sqlite";
    if (access(acc_db, F_OK) != 0 && access("/var/mobile/Library/Accounts/Accounts3.sqlite", F_OK) == 0) {
        acc_db = "/var/mobile/Library/Accounts/Accounts3.sqlite";
    }
    if (access(acc_db, R_OK | W_OK) != 0) {
        fakeinfo_trace_log("[FakeInfo] Accounts3.sqlite not accessible for storefrontID patch");
        return;
    }

    mkdir("/private/var/mobile/Media/DelInfo", 0755);
    chown("/private/var/mobile/Media/DelInfo", 501, 501);

    char wal_src[256];
    char shm_src[256];
    char jrn_src[256];
    snprintf(wal_src, sizeof(wal_src), "%s-wal", acc_db);
    snprintf(shm_src, sizeof(shm_src), "%s-shm", acc_db);
    snprintf(jrn_src, sizeof(jrn_src), "%s-journal", acc_db);

    const char *bak_db = "/private/var/mobile/Media/DelInfo/Accounts3.sqlite.bak";
    const char *bak_wal = "/private/var/mobile/Media/DelInfo/Accounts3.sqlite.bak-wal";
    const char *bak_shm = "/private/var/mobile/Media/DelInfo/Accounts3.sqlite.bak-shm";
    const char *last_db = "/private/var/mobile/Media/DelInfo/Accounts3.sqlite.last.bak";
    const char *last_wal = "/private/var/mobile/Media/DelInfo/Accounts3.sqlite.last.bak-wal";
    const char *last_shm = "/private/var/mobile/Media/DelInfo/Accounts3.sqlite.last.bak-shm";

    if (access(bak_db, F_OK) != 0) {
        if (copy_binary_file_501(acc_db, bak_db, 0644) != 0) {
            fakeinfo_trace_log("[FakeInfo] ERROR: Accounts3.sqlite backup failed, aborting patch");
            return;
        }
        if (access(wal_src, R_OK) == 0) copy_binary_file_501(wal_src, bak_wal, 0644);
        if (access(shm_src, R_OK) == 0) copy_binary_file_501(shm_src, bak_shm, 0644);
    }

    unlink(last_wal);
    unlink(last_shm);
    if (copy_binary_file_501(acc_db, last_db, 0644) != 0 && access(bak_db, R_OK) != 0) {
        fakeinfo_trace_log("[FakeInfo] ERROR: Accounts3.sqlite rolling backup failed, aborting patch");
        return;
    }
    if (access(wal_src, R_OK) == 0) copy_binary_file_501(wal_src, last_wal, 0644);
    if (access(shm_src, R_OK) == 0) copy_binary_file_501(shm_src, last_shm, 0644);

    void *sq = dlopen("/usr/lib/libsqlite3.dylib", RTLD_NOW);
    if (!sq) return;

    int (*p_open)(const char *, sqlite3 **) =
        (int (*)(const char *, sqlite3 **))dlsym(sq, "sqlite3_open");
    int (*p_busy_timeout)(sqlite3 *, int) =
        (int (*)(sqlite3 *, int))dlsym(sq, "sqlite3_busy_timeout");
    int (*p_prepare_v2)(sqlite3 *, const char *, int, sqlite3_stmt **, const char **) =
        (int (*)(sqlite3 *, const char *, int, sqlite3_stmt **, const char **))dlsym(sq, "sqlite3_prepare_v2");
    int (*p_step)(sqlite3_stmt *) =
        (int (*)(sqlite3_stmt *))dlsym(sq, "sqlite3_step");
    int (*p_col_int)(sqlite3_stmt *, int) =
        (int (*)(sqlite3_stmt *, int))dlsym(sq, "sqlite3_column_int");
    const unsigned char *(*p_col_text)(sqlite3_stmt *, int) =
        (const unsigned char *(*)(sqlite3_stmt *, int))dlsym(sq, "sqlite3_column_text");
    const void *(*p_col_blob)(sqlite3_stmt *, int) =
        (const void *(*)(sqlite3_stmt *, int))dlsym(sq, "sqlite3_column_blob");
    int (*p_col_bytes)(sqlite3_stmt *, int) =
        (int (*)(sqlite3_stmt *, int))dlsym(sq, "sqlite3_column_bytes");
    int (*p_bind_blob)(sqlite3_stmt *, int, const void *, int, void (*)(void *)) =
        (int (*)(sqlite3_stmt *, int, const void *, int, void (*)(void *)))dlsym(sq, "sqlite3_bind_blob");
    int (*p_bind_int)(sqlite3_stmt *, int, int) =
        (int (*)(sqlite3_stmt *, int, int))dlsym(sq, "sqlite3_bind_int");
    int (*p_finalize)(sqlite3_stmt *) =
        (int (*)(sqlite3_stmt *))dlsym(sq, "sqlite3_finalize");
    int (*p_exec)(sqlite3 *, const char *, void *, void *, char **) =
        (int (*)(sqlite3 *, const char *, void *, void *, char **))dlsym(sq, "sqlite3_exec");
    int (*p_close)(sqlite3 *) =
        (int (*)(sqlite3 *))dlsym(sq, "sqlite3_close");

    if (!p_open || !p_prepare_v2 || !p_step || !p_col_int || !p_col_text || !p_col_blob ||
        !p_col_bytes || !p_bind_blob || !p_bind_int || !p_finalize || !p_exec || !p_close) {
        dlclose(sq);
        return;
    }

    sqlite3 *db = NULL;
    int sf_total = 0;
    int sf_replaced = 0;
    int sf_already_us = 0;
    int sf_unmatched = 0;
    int sf_deleted = 0;
    int cc_replaced = 0;
    int used_delete_fallback = 0;

    if (p_open(acc_db, &db) == 0 && db) {
        if (p_busy_timeout) p_busy_timeout(db, 2000);

        size_t row_cnt = 0;
        size_t row_cap = 16;
        acc3_prop_row_t *rows = (acc3_prop_row_t *)calloc(row_cap, sizeof(acc3_prop_row_t));

        if (rows) {
            sqlite3_stmt *stmt = NULL;
            const char *sql_sf = "SELECT Z_PK, ZVALUE FROM ZACCOUNTPROPERTY WHERE ZKEY = 'storefrontID';";
            if (p_prepare_v2(db, sql_sf, -1, &stmt, NULL) == 0 && stmt) {
                while (p_step(stmt) == 100 /* SQLITE_ROW */) {
                    if (row_cnt >= 4096) break;
                    if (row_cnt == row_cap) {
                        size_t ncap = row_cap * 2;
                        acc3_prop_row_t * tmp_r = (acc3_prop_row_t *)realloc(rows, ncap * sizeof(acc3_prop_row_t));
                        if (!tmp_r) break;
                        memset(tmp_r + row_cap, 0, (ncap - row_cap) * sizeof(acc3_prop_row_t));
                        rows = tmp_r;
                        row_cap = ncap;
                    }
                    int zpk = p_col_int(stmt, 0);
                    int blen = p_col_bytes(stmt, 1);
                    const void *bptr = (blen > 0 && blen <= 1048576) ? p_col_blob(stmt, 1) : NULL;
                    uint8_t *bcopy = NULL;
                    if (bptr && blen > 0) {
                        bcopy = (uint8_t *)malloc((size_t)blen);
                        if (bcopy) memcpy(bcopy, bptr, (size_t)blen);
                    }
                    rows[row_cnt].zpk = zpk;
                    rows[row_cnt].is_storefront_id = 1;
                    rows[row_cnt].is_country_key = 0;
                    rows[row_cnt].blob = bcopy;
                    rows[row_cnt].len = bcopy ? blen : 0;
                    row_cnt++;
                }
                p_finalize(stmt);
                stmt = NULL;
            }

            const char *sql_cc =
                "SELECT Z_PK, ZKEY, ZVALUE FROM ZACCOUNTPROPERTY "
                "WHERE ZKEY != 'storefrontID' AND ("
                "ZKEY LIKE '%Country%' OR ZKEY LIKE '%country%' OR "
                "ZKEY LIKE '%Storefront%' OR ZKEY LIKE '%storefront%' OR "
                "ZKEY LIKE '%Region%' OR ZKEY LIKE '%region%');";
            if (p_prepare_v2(db, sql_cc, -1, &stmt, NULL) == 0 && stmt) {
                while (p_step(stmt) == 100 /* SQLITE_ROW */) {
                    if (row_cnt >= 4096) break;
                    if (row_cnt == row_cap) {
                        size_t ncap = row_cap * 2;
                        acc3_prop_row_t *tmp_r = (acc3_prop_row_t *)realloc(rows, ncap * sizeof(acc3_prop_row_t));
                        if (!tmp_r) break;
                        memset(tmp_r + row_cap, 0, (ncap - row_cap) * sizeof(acc3_prop_row_t));
                        rows = tmp_r;
                        row_cap = ncap;
                    }
                    int zpk = p_col_int(stmt, 0);
                    const unsigned char *ku = p_col_text(stmt, 1);
                    const char *ks = ku ? (const char *)ku : "";
                    int blen = p_col_bytes(stmt, 2);
                    const void *bptr = (blen > 0 && blen <= 1048576) ? p_col_blob(stmt, 2) : NULL;
                    uint8_t *bcopy = NULL;
                    if (bptr && blen > 0) {
                        bcopy = (uint8_t *)malloc((size_t)blen);
                        if (bcopy) memcpy(bcopy, bptr, (size_t)blen);
                    }
                    rows[row_cnt].zpk = zpk;
                    rows[row_cnt].is_storefront_id = 0;
                    rows[row_cnt].is_country_key = (strcasestr(ks, "country") != NULL) ? 1 : 0;
                    rows[row_cnt].blob = bcopy;
                    rows[row_cnt].len = bcopy ? blen : 0;
                    row_cnt++;
                }
                p_finalize(stmt);
                stmt = NULL;
            }

            for (size_t i = 0; i < row_cnt; i++) {
                int hits = (rows[i].blob && rows[i].len > 0)
                    ? patch_accounts3_blob_bytes(rows[i].blob, (size_t)rows[i].len, rows[i].is_country_key)
                    : 0;
                if (rows[i].is_storefront_id) {
                    sf_total++;
                    if (hits > 0) {
                        rows[i].needs_update = 1;
                        sf_replaced++;
                    } else if (rows[i].blob && rows[i].len > 0 &&
                               blob_already_has_us_storefront(rows[i].blob, (size_t)rows[i].len)) {
                        sf_already_us++;
                    } else {
                        rows[i].needs_delete = 1;
                        sf_unmatched++;
                    }
                } else if (hits > 0) {
                    rows[i].needs_update = 1;
                    cc_replaced++;
                }
            }

            p_exec(db, "BEGIN IMMEDIATE;", NULL, NULL, NULL);
            for (size_t i = 0; i < row_cnt; i++) {
                if (rows[i].needs_update && rows[i].blob && rows[i].len > 0) {
                    sqlite3_stmt *ustmt = NULL;
                    if (p_prepare_v2(db, "UPDATE ZACCOUNTPROPERTY SET ZVALUE = ? WHERE Z_PK = ?;", -1, &ustmt, NULL) == 0 && ustmt) {
                        p_bind_blob(ustmt, 1, rows[i].blob, rows[i].len, NULL /* SQLITE_STATIC */);
                        p_bind_int(ustmt, 2, rows[i].zpk);
                        p_step(ustmt);
                        p_finalize(ustmt);
                    }
                }
            }

            if (sf_unmatched > 0) {
                used_delete_fallback = 1;
                if (sf_replaced == 0 && sf_already_us == 0) {
                    if (p_exec(db, "DELETE FROM ZACCOUNTPROPERTY WHERE ZKEY = 'storefrontID';", NULL, NULL, NULL) == 0) {
                        sf_deleted = sf_unmatched;
                    }
                } else {
                    for (size_t i = 0; i < row_cnt; i++) {
                        if (rows[i].is_storefront_id && rows[i].needs_delete) {
                            sqlite3_stmt *dstmt = NULL;
                            if (p_prepare_v2(db, "DELETE FROM ZACCOUNTPROPERTY WHERE ZKEY = 'storefrontID' AND Z_PK = ?;", -1, &dstmt, NULL) == 0 && dstmt) {
                                p_bind_int(dstmt, 1, rows[i].zpk);
                                if (p_step(dstmt) == 101 /* SQLITE_DONE */) sf_deleted++;
                                p_finalize(dstmt);
                            }
                        }
                    }
                }
            }
            p_exec(db, "COMMIT;", NULL, NULL, NULL);

            for (size_t i = 0; i < row_cnt; i++) {
                if (rows[i].blob) free(rows[i].blob);
            }
            free(rows);
        }

        p_exec(db, "PRAGMA wal_checkpoint(TRUNCATE);", NULL, NULL, NULL);
        p_close(db);
    }
    dlclose(sq);

    chown("/private/var/mobile/Library/Accounts", 501, 501);
    const char *acc_files[4] = {acc_db, wal_src, shm_src, jrn_src};
    for (int i = 0; i < 4; i++) {
        if (access(acc_files[i], F_OK) == 0) {
            chmod(acc_files[i], 0644);
            chown(acc_files[i], 501, 501);
        }
    }

    // Clear storekitd & itunesstored NSURLCache so cached 143471 bag responses are evicted
    const char *sk_caches[6] = {
        "/private/var/mobile/Library/Caches/com.apple.storekitd/Cache.db",
        "/private/var/mobile/Library/Caches/com.apple.storekitd/Cache.db-wal",
        "/private/var/mobile/Library/Caches/com.apple.storekitd/Cache.db-shm",
        "/private/var/mobile/Library/Caches/com.apple.itunesstored/Cache.db",
        "/private/var/mobile/Library/Caches/com.apple.itunesstored/Cache.db-wal",
        "/private/var/mobile/Library/Caches/com.apple.itunesstored/Cache.db-shm"
    };
    for (int i = 0; i < 6; i++) {
        unlink(sk_caches[i]);
    }
    if (access("/private/var/mobile/Library/Caches/com.apple.storekitd/fsCachedData", F_OK) == 0) {
        remove_dir_contents_recursive("/private/var/mobile/Library/Caches/com.apple.storekitd/fsCachedData", NULL, NULL);
    }

    const char *branch_tag = used_delete_fallback ? "delete-storefrontID-rows" : "direct-blob-replace";
    char log_buf[320];
    snprintf(log_buf, sizeof(log_buf),
             "[FakeInfo] Patched Accounts3.sqlite storefrontID → 143441-1,29 (%s, sf_rows=%d, sf_patched=%d, sf_us=%d, sf_deleted=%d, cc_patched=%d)",
             branch_tag, sf_total, sf_replaced, sf_already_us, sf_deleted, cc_replaced);
    fakeinfo_trace_log(log_buf);
}

static int patch_single_itunes_metadata_plist_root(const char *meta_path, const char *fallback_tag) {
    if (!meta_path || access(meta_path, R_OK | W_OK) != 0 || !init_foundation_objc()) return 0;

    unsigned long fmt = 200UL;
    FILE *fp = fopen(meta_path, "rb");
    if (fp) {
        char hdr[8] = {0};
        size_t n = fread(hdr, 1, 6, fp);
        fclose(fp);
        if (n == 6 && memcmp(hdr, "<?xml ", 6) == 0) {
            fmt = 100UL;
        }
    }

    struct stat st;
    int has_st = (stat(meta_path, &st) == 0);

    int patched = 0;
    void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
    fg_id nsMeta = fg_nsstr(meta_path);
    fg_id mdict = nsMeta
        ? ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(g_fg_objc.clsMutDict, g_fg_objc.selDictFile, nsMeta)
        : NULL;
    if (!mdict) {
        mdict = load_or_create_mutable_plist(meta_path, NULL);
    }

    if (mdict && ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(mdict, g_fg_objc.selCount) > 0) {
        fg_SEL selLLVal = g_fg_objc.sel("longLongValue");
        const char *sf_keys[3] = {"s", "storeFront", "storefront"};
        int changed = 0;

        for (int ki = 0; ki < 3; ki++) {
            fg_id kobj = fg_nsstr(sf_keys[ki]);
            fg_id vobj = kobj ? ((fg_id (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(mdict, g_fg_objc.selObjKey, kobj) : NULL;
            if (!vobj) continue;

            if (g_fg_objc.clsNum && ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(vobj, g_fg_objc.selIsKind, g_fg_objc.clsNum)) {
                long long sval = selLLVal ? ((long long (*)(fg_id, fg_SEL))g_fg_objc.msg)(vobj, selLLVal) : 0;
                if (sval == 143471LL) {
                    nsdict_set_ll(mdict, sf_keys[ki], 143441LL);
                    changed = 1;
                }
            } else if (g_fg_objc.clsStr && ((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(vobj, g_fg_objc.selIsKind, g_fg_objc.clsStr)) {
                const char *sc = fg_cstr(vobj);
                if (sc && strncmp(sc, "143471", 6) == 0) {
                    if (strcmp(sc, "143471") == 0) {
                        nsdict_set_str(mdict, sf_keys[ki], "143441");
                    } else {
                        nsdict_set_str(mdict, sf_keys[ki], "143441-1,29");
                    }
                    changed = 1;
                }
            }
        }

        if (changed) {
            char bid_tag[160] = {0};
            if (!nsdict_get_cstr(mdict, "softwareVersionBundleId", bid_tag, sizeof(bid_tag)) || !bid_tag[0]) {
                snprintf(bid_tag, sizeof(bid_tag), "%s", (fallback_tag && fallback_tag[0]) ? fallback_tag : "app");
            }
            for (size_t i = 0; bid_tag[i]; i++) {
                char c = bid_tag[i];
                if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-')) {
                    bid_tag[i] = '_';
                }
            }

            mkdir("/private/var/mobile/Media/DelInfo", 0755);
            chown("/private/var/mobile/Media/DelInfo", 501, 501);
            char bak_p[320];
            char last_p[320];
            snprintf(bak_p, sizeof(bak_p), "/private/var/mobile/Media/DelInfo/iTunesMetadata_%s.plist.bak", bid_tag);
            snprintf(last_p, sizeof(last_p), "/private/var/mobile/Media/DelInfo/iTunesMetadata_%s.plist.last.bak", bid_tag);

            int bak_ok = 1;
            if (access(bak_p, F_OK) != 0) {
                if (copy_binary_file_501(meta_path, bak_p, 0644) != 0) {
                    bak_ok = 0;
                }
            }
            if (bak_ok) {
                if (copy_binary_file_501(meta_path, last_p, 0644) != 0 && access(bak_p, R_OK) != 0) {
                    bak_ok = 0;
                }
            }

            if (bak_ok) {
                mode_t orig_mode = has_st ? (st.st_mode & 0777) : 0644;
                if (save_nsdict_as_plist_format(mdict, meta_path, fmt, orig_mode) == 0) {
                    if (has_st) {
                        chmod(meta_path, orig_mode);
                        chown(meta_path, st.st_uid, st.st_gid);
                    }
                    patched = 1;
                }
            }
        }
    }

    if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    return patched;
}

static void patch_per_app_storefront_usa_root(void) {
    kill_process_by_name("appstored");
    kill_process_by_name("storekitd");
    kill_process_by_name("itunesstored");
    usleep(40000);

    int plists_patched = 0;
    int db_rows_patched = 0;

    const char *bundle_root = "/private/var/containers/Bundle/Application";
    if (access(bundle_root, R_OK) != 0 && access("/var/containers/Bundle/Application", R_OK) == 0) {
        bundle_root = "/var/containers/Bundle/Application";
    }

    DIR *bd = opendir(bundle_root);
    if (bd) {
        struct dirent *de;
        while ((de = readdir(bd)) != NULL) {
            if (de->d_name[0] == '.') continue;
            char uuid_dir[512];
            char root_meta[640];
            snprintf(uuid_dir, sizeof(uuid_dir), "%s/%s", bundle_root, de->d_name);
            snprintf(root_meta, sizeof(root_meta), "%s/iTunesMetadata.plist", uuid_dir);
            if (access(root_meta, R_OK | W_OK) == 0) {
                plists_patched += patch_single_itunes_metadata_plist_root(root_meta, de->d_name);
            }

            DIR *ad = opendir(uuid_dir);
            if (ad) {
                struct dirent *ade;
                while ((ade = readdir(ad)) != NULL) {
                    if (ade->d_name[0] == '.') continue;
                    size_t nlen = strlen(ade->d_name);
                    if (nlen > 4 && strcmp(ade->d_name + nlen - 4, ".app") == 0) {
                        char app_meta[768];
                        snprintf(app_meta, sizeof(app_meta), "%s/%s/iTunesMetadata.plist", uuid_dir, ade->d_name);
                        if (access(app_meta, R_OK | W_OK) == 0) {
                            plists_patched += patch_single_itunes_metadata_plist_root(app_meta, ade->d_name);
                        }
                    }
                }
                closedir(ad);
            }
        }
        closedir(bd);
    }

    const char *su_db = "/private/var/mobile/Library/Caches/com.apple.appstored/storeUser.db";
    if (access(su_db, F_OK) != 0 && access("/var/mobile/Library/Caches/com.apple.appstored/storeUser.db", F_OK) == 0) {
        su_db = "/var/mobile/Library/Caches/com.apple.appstored/storeUser.db";
    }

    if (access(su_db, R_OK | W_OK) == 0) {
        struct stat st_su;
        int has_su_st = (stat(su_db, &st_su) == 0);

        mkdir("/private/var/mobile/Media/DelInfo", 0755);
        chown("/private/var/mobile/Media/DelInfo", 501, 501);

        char su_wal[256];
        char su_shm[256];
        char su_jrn[256];
        snprintf(su_wal, sizeof(su_wal), "%s-wal", su_db);
        snprintf(su_shm, sizeof(su_shm), "%s-shm", su_db);
        snprintf(su_jrn, sizeof(su_jrn), "%s-journal", su_db);

        const char *bak_su = "/private/var/mobile/Media/DelInfo/storeUser.db.bak";
        const char *bak_su_wal = "/private/var/mobile/Media/DelInfo/storeUser.db.bak-wal";
        const char *bak_su_shm = "/private/var/mobile/Media/DelInfo/storeUser.db.bak-shm";
        const char *last_su = "/private/var/mobile/Media/DelInfo/storeUser.db.last.bak";
        const char *last_su_wal = "/private/var/mobile/Media/DelInfo/storeUser.db.last.bak-wal";
        const char *last_su_shm = "/private/var/mobile/Media/DelInfo/storeUser.db.last.bak-shm";

        int su_bak_ok = 1;
        if (access(bak_su, F_OK) != 0) {
            if (copy_binary_file_501(su_db, bak_su, 0644) != 0) {
                su_bak_ok = 0;
            } else {
                if (access(su_wal, R_OK) == 0) copy_binary_file_501(su_wal, bak_su_wal, 0644);
                if (access(su_shm, R_OK) == 0) copy_binary_file_501(su_shm, bak_su_shm, 0644);
            }
        }
        if (su_bak_ok) {
            unlink(last_su_wal);
            unlink(last_su_shm);
            if (copy_binary_file_501(su_db, last_su, 0644) != 0 && access(bak_su, R_OK) != 0) {
                su_bak_ok = 0;
            } else {
                if (access(su_wal, R_OK) == 0) copy_binary_file_501(su_wal, last_su_wal, 0644);
                if (access(su_shm, R_OK) == 0) copy_binary_file_501(su_shm, last_su_shm, 0644);
            }
        }

        if (su_bak_ok) {
            void *sq = dlopen("/usr/lib/libsqlite3.dylib", RTLD_NOW);
            if (sq) {
                int (*p_open)(const char *, sqlite3 **) =
                    (int (*)(const char *, sqlite3 **))dlsym(sq, "sqlite3_open");
                int (*p_busy_timeout)(sqlite3 *, int) =
                    (int (*)(sqlite3 *, int))dlsym(sq, "sqlite3_busy_timeout");
                int (*p_exec)(sqlite3 *, const char *, void *, void *, char **) =
                    (int (*)(sqlite3 *, const char *, void *, void *, char **))dlsym(sq, "sqlite3_exec");
                int (*p_changes)(sqlite3 *) =
                    (int (*)(sqlite3 *))dlsym(sq, "sqlite3_changes");
                int (*p_close)(sqlite3 *) =
                    (int (*)(sqlite3 *))dlsym(sq, "sqlite3_close");

                if (p_open && p_exec && p_close) {
                    sqlite3 *db = NULL;
                    if (p_open(su_db, &db) == 0 && db) {
                        if (p_busy_timeout) p_busy_timeout(db, 2000);
                        const char *upd_sqls[9] = {
                            "UPDATE current_apps SET storefront = 143441 WHERE storefront = 143471;",
                            "UPDATE current_apps_crossfire SET storefront = 143441 WHERE storefront = 143471;",
                            "UPDATE current_apps_personalization SET storefront = 143441 WHERE storefront = 143471;",
                            "UPDATE current_apps_ocelot SET storefront = 143441 WHERE storefront = 143471;",
                            "UPDATE current_apps_ocelot_payout SET storefront = 143441 WHERE storefront = 143471;",
                            "UPDATE app_events_crossfire SET storefront = 143441 WHERE storefront = 143471;",
                            "UPDATE app_events_personalization SET storefront = 143441 WHERE storefront = 143471;",
                            "UPDATE app_events_ocelot SET storefront = 143441 WHERE storefront = 143471;",
                            "UPDATE app_events_ocelot_payout SET storefront = 143441 WHERE storefront = 143471;"
                        };
                        for (int qi = 0; qi < 9; qi++) {
                            if (p_exec(db, upd_sqls[qi], NULL, NULL, NULL) == 0 && p_changes) {
                                db_rows_patched += p_changes(db);
                            }
                        }
                        p_exec(db, "PRAGMA wal_checkpoint(TRUNCATE);", NULL, NULL, NULL);
                        p_close(db);
                    }
                }
                dlclose(sq);
            }

            uid_t su_uid = has_su_st ? st_su.st_uid : 501;
            gid_t su_gid = has_su_st ? st_su.st_gid : 501;
            const char *su_files[4] = {su_db, su_wal, su_shm, su_jrn};
            for (int i = 0; i < 4; i++) {
                if (access(su_files[i], F_OK) == 0) {
                    chmod(su_files[i], 0644);
                    chown(su_files[i], su_uid, su_gid);
                }
            }
        }
    }

    // Evict appstored NSURLCache (which caches 143471 -> "VNM" storefront bag JSON)
    const char *as_caches[3] = {
        "/private/var/mobile/Library/Caches/com.apple.appstored/Cache.db",
        "/private/var/mobile/Library/Caches/com.apple.appstored/Cache.db-wal",
        "/private/var/mobile/Library/Caches/com.apple.appstored/Cache.db-shm"
    };
    for (int i = 0; i < 3; i++) {
        unlink(as_caches[i]);
    }
    if (access("/private/var/mobile/Library/Caches/com.apple.appstored/fsCachedData", F_OK) == 0) {
        remove_dir_contents_recursive("/private/var/mobile/Library/Caches/com.apple.appstored/fsCachedData", NULL, NULL);
    }

    kill_process_by_name("appstored");
    kill_process_by_name("storekitd");

    char log_buf[256];
    snprintf(log_buf, sizeof(log_buf),
             "[FakeInfo] Patched iTunesMetadata.plist + storeUser.db storefront → 143441 (plists=%d, db_rows=%d)",
             plists_patched, db_rows_patched);
    fakeinfo_trace_log(log_buf);
}

static void patch_itunesstored_region_usa_root(void) {
    // Detect target country from master config (supports GB/UK RRS profiles while keeping US default)
    int is_gb = 0;
    if (init_foundation_objc()) {
        void *cpool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
        fg_id mcfg = load_or_create_mutable_plist("/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist", NULL);
        char c_iso[32] = {0};
        if (mcfg && nsdict_get_cstr(mcfg, "fakeCarrierISO", c_iso, sizeof(c_iso))) {
            if (strcasecmp(c_iso, "gb") == 0 || strcasecmp(c_iso, "uk") == 0) {
                is_gb = 1;
            }
        }
        if (cpool && g_fg_objc.poolPop) g_fg_objc.poolPop(cpool);
    }
    const char *target_sf  = is_gb ? "143444-2,29" : "143441-1,29";
    const char *target_cc2 = is_gb ? "GB" : "US";
    const char *target_cc3 = is_gb ? "GBR" : "USA";

    const char *itunes_plist = "/private/var/mobile/Library/Preferences/com.apple.itunesstored.plist";
    if (access(itunes_plist, F_OK) != 0 && access("/var/mobile/Library/Preferences/com.apple.itunesstored.plist", F_OK) == 0) {
        itunes_plist = "/var/mobile/Library/Preferences/com.apple.itunesstored.plist";
    }

    // Fast path: check ALL storefront keys (including AccountsNotificationPlugin.ActiveStorefrontIdentifier
    // which iOS resets to e.g. 143471-2,29 VN when downloading from a VN App Store account).
    // Only skip if every storefront key already matches target.
    if (init_foundation_objc()) {
        void *chk_pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
        fg_id cur_dict = load_or_create_mutable_plist(itunes_plist, NULL);
        char cur_sf[64] = {0}, cur_anp_sf[64] = {0}, cur_cc[32] = {0};
        if (cur_dict &&
            nsdict_get_cstr(cur_dict, "ActiveStorefrontIdentifier", cur_sf, sizeof(cur_sf)) &&
            nsdict_get_cstr(cur_dict, "AccountsNotificationPlugin.ActiveStorefrontIdentifier", cur_anp_sf, sizeof(cur_anp_sf)) &&
            nsdict_get_cstr(cur_dict, "StorefrontCountryCode", cur_cc, sizeof(cur_cc)) &&
            strcmp(cur_sf, target_sf) == 0 &&
            strcmp(cur_anp_sf, target_sf) == 0 &&
            strcasecmp(cur_cc, target_cc2) == 0) {
            if (chk_pool && g_fg_objc.poolPop) g_fg_objc.poolPop(chk_pool);
            fakeinfo_trace_log(is_gb ? "[FakeInfo] Storefront already GBR (143444-2,29) — skipped"
                                     : "[FakeInfo] Storefront already USA (143441-1,29) — skipped");
            return;
        }
        if (chk_pool && g_fg_objc.poolPop) g_fg_objc.poolPop(chk_pool);
    }

    kill_storefront_accounts_daemons();
    usleep(60000);
    if (init_foundation_objc()) {
        void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
        fg_id dict = load_or_create_mutable_plist(itunes_plist, NULL);
        if (dict) {
            fg_SEL selAllKeys = g_fg_objc.sel("allKeys");
            fg_id keysArr = selAllKeys ? ((fg_id (*)(fg_id, fg_SEL))g_fg_objc.msg)(dict, selAllKeys) : NULL;
            unsigned long kcnt = keysArr ? ((unsigned long (*)(fg_id, fg_SEL))g_fg_objc.msg)(keysArr, g_fg_objc.selCount) : 0;
            for (unsigned long i = 0; i < kcnt; i++) {
                fg_id kobj = ((fg_id (*)(fg_id, fg_SEL, unsigned long))g_fg_objc.msg)(keysArr, g_fg_objc.selObjAtIdx, i);
                if (!kobj || !((signed char (*)(fg_id, fg_SEL, fg_id))g_fg_objc.msg)(kobj, g_fg_objc.selIsKind, g_fg_objc.clsStr)) continue;
                const char *ks = fg_cstr(kobj);
                if (!ks) continue;
                if (strcasestr(ks, "StorefrontIdentifier") != NULL) {
                    nsdict_set_str(dict, ks, target_sf);
                } else if (strcasestr(ks, "StorefrontCountryCode") != NULL) {
                    char cur_cc[32] = {0};
                    nsdict_get_cstr(dict, ks, cur_cc, sizeof(cur_cc));
                    nsdict_set_str(dict, ks, (strlen(cur_cc) == 2) ? target_cc2 : target_cc3);
                }
            }
            nsdict_set_str(dict, "AccountsNotificationPlugin.ActiveStorefrontIdentifier", target_sf);
            nsdict_set_str(dict, "ActiveStorefrontIdentifier", target_sf);
            nsdict_set_str(dict, "StorefrontCountryCode", target_cc2);
            save_nsdict_as_plist_format(dict, itunes_plist, 200UL, 0644);
        }
        if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
    }

    kill_storefront_accounts_daemons();
    usleep(30000);
    if (!is_gb) {
        patch_accounts3_storefront_usa_root();
        patch_per_app_storefront_usa_root();
    }

    kill_storefront_accounts_daemons();
    usleep(40000);

    // Sync via CFPreferences under mobile persona (UID 501) so cfprefsd reloads target storefront immediately
    char exe_p[1024];
    snprintf(exe_p, sizeof(exe_p), "%s/FakeInfoCore", get_delinfo_bundle_dir());
    if (access(exe_p, X_OK) == 0) {
        char *margs[] = {exe_p, (char *)"sync_itunesstored_mobile", (char *)target_sf, (char *)target_cc2, NULL};
        char mout[256] = {0};
        run_self_mobile(margs, mout, sizeof(mout));
    }

    kill_process_by_name("accountsd");
    kill_process_by_name("accountsred");
    kill_process_by_name("storekitd");
    kill_process_by_name("appstored");
    kill_process_by_name("itunesstored");
    fakeinfo_trace_log(is_gb ? "[FakeInfo] Patched itunesstored.plist region → GBR" : "[FakeInfo] Patched itunesstored.plist region → USA");
}

static void clean_devicecheck_and_fix_itunesstored_root(void) {
    clean_devicecheck_cache_root();
    patch_itunesstored_region_usa_root();
}

static void wipe_system_traces_root(const char *apps_csv) {
    int include_safari = csv_contains_exact_bid(apps_csv, "com.apple.mobilesafari");
    kill_process_by_name("pasted");
    if (include_safari) {
        wipe_safari_system_traces();
        unlink("/private/var/mobile/Library/Cookies/Cookies.binarycookies");
        unlink("/private/var/root/Library/Cookies/Cookies.binarycookies");
    }
    rrs_rotate_lsd_identifiers(apps_csv);
    kill_process_by_name("pasted");
    usleep(30000);
    remove_dir_contents_recursive("/private/var/mobile/Library/Caches/com.apple.Pasteboard", NULL, NULL);
    remove_dir_contents_recursive("/private/var/mobile/Library/Caches/com.apple.UIKit.pboard", NULL, NULL);
    kill_process_by_name("pasted");
    remove_dir_contents_recursive("/private/var/mobile/Library/Caches/com.apple.Safari.SafeBrowsing", NULL, NULL);
    remove_dir_contents_recursive("/private/var/mobile/Library/Caches/com.apple.itunesstored/fsCachedData", NULL, NULL);
    clean_devicecheck_and_fix_itunesstored_root();
    unlink("/private/var/mobile/Library/Preferences/keychain.plist");
    unlink("/var/mobile/Library/Preferences/keychain.plist");
    unlink("/private/var/mobile/Media/dump_keychain.json");
    unlink("/private/var/mobile/Media/XoaInfo/LastRS.txt");
    unlink("/var/mobile/Media/XoaInfo/LastRS.txt");
    unlink("/private/var/tmp/trollvnc-stderr.log");
    unlink("/private/var/tmp/trollvnc-stdout.log");
}

int wipe_containers_cmd(const char *paths_str, char *out_buf, size_t max_len) {
    if (!paths_str || strlen(paths_str) == 0) {
        if (out_buf && max_len > 0) snprintf(out_buf, max_len, "{\"status\":\"error\",\"message\":\"empty path\"}");
        return -1;
    }

    // Phase 1: Terminate all target apps, PlugIns/*.appex extensions, and WebKit XPC helpers FIRST
    {
        char kbuf[4096];
        strncpy(kbuf, paths_str, sizeof(kbuf) - 1);
        kbuf[sizeof(kbuf) - 1] = '\0';
        char *ksave = NULL;
        char *ktok = strtok_r(kbuf, ",; \t\r\n", &ksave);
        int any_killed = 0;
        while (ktok != NULL) {
            if (ktok[0] != '\0') {
                char bundle_p[1024] = {0};
                char eff_bid[256] = {0};
                if (ktok[0] == '/') {
                    get_container_bundle_id(ktok, eff_bid, sizeof(eff_bid));
                    if (eff_bid[0]) {
                        resolve_ios_app_paths(eff_bid, bundle_p, sizeof(bundle_p), NULL, 0, NULL, 0, NULL);
                    }
                } else {
                    strncpy(eff_bid, ktok, sizeof(eff_bid) - 1);
                    resolve_ios_app_paths(eff_bid, bundle_p, sizeof(bundle_p), NULL, 0, NULL, 0, NULL);
                }
                if (eff_bid[0]) {
                    kill_app_by_bundle_id(eff_bid, bundle_p);
                    any_killed = 1;
                }
            }
            ktok = strtok_r(NULL, ",; \t\r\n", &ksave);
        }
        kill_webkit_xpc_helpers();
        if (any_killed) {
            usleep(80000);
        }
    }

    // Phase 2: SIGKILL cfprefsd BEFORE touching disk so client-disconnect handlers cannot flush dirty RAM prefs onto wiped containers
    int cfp_pre = kill_process_by_name("cfprefsd");
    usleep(80000);

    // Phase 3: Wipe Data Containers and Shared AppGroups on disk
    char buf[4096];
    strncpy(buf, paths_str, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = '\0';

    int wiped_count = 0;
    int group_wiped = 0;
    char *saveptr = NULL;
    char *token = strtok_r(buf, ",; \t\r\n", &saveptr);
    while (token != NULL) {
        if (strlen(token) > 0) {
            char target_path[1024] = {0};
            char bundle_p[1024] = {0};
            char eff_bid[256] = {0};
            char group_paths[16][512];
            int group_cnt = 0;

            if (token[0] == '/') {
                strncpy(target_path, token, sizeof(target_path) - 1);
                get_container_bundle_id(target_path, eff_bid, sizeof(eff_bid));
                if (eff_bid[0]) {
                    resolve_ios_app_paths(eff_bid, bundle_p, sizeof(bundle_p), NULL, 0, group_paths, 16, &group_cnt);
                }
            } else {
                strncpy(eff_bid, token, sizeof(eff_bid) - 1);
                resolve_ios_app_paths(eff_bid, bundle_p, sizeof(bundle_p), target_path, sizeof(target_path), group_paths, 16, &group_cnt);
            }

            if (eff_bid[0] && strcmp(eff_bid, "com.apple.mobilesafari") == 0) {
                wipe_safari_system_traces();
            }
            if (target_path[0] != '\0' && wipe_single_container_ex(target_path, eff_bid) == 0) {
                wiped_count++;
            }
            for (int g = 0; g < group_cnt; g++) {
                wipe_shared_app_group(group_paths[g]);
                group_wiped++;
            }
        }
        token = strtok_r(NULL, ",; \t\r\n", &saveptr);
    }
    group_wiped += wipe_matching_shared_app_groups(paths_str);

    // Phase 4: Post-wipe cfprefsd SIGKILL + Library/Preferences verification sweep to purge any race-flushed plist
    int cfp_post = kill_process_by_name("cfprefsd");
    usleep(50000);
    {
        char vbuf[4096];
        strncpy(vbuf, paths_str, sizeof(vbuf) - 1);
        vbuf[sizeof(vbuf) - 1] = '\0';
        char *vsave = NULL;
        char *vtok = strtok_r(vbuf, ",; \t\r\n", &vsave);
        while (vtok != NULL) {
            if (vtok[0] != '\0') {
                char target_path[1024] = {0};
                char eff_bid[256] = {0};
                char group_paths[16][512];
                int group_cnt = 0;
                if (vtok[0] == '/') {
                    strncpy(target_path, vtok, sizeof(target_path) - 1);
                    get_container_bundle_id(target_path, eff_bid, sizeof(eff_bid));
                    if (eff_bid[0]) {
                        resolve_ios_app_paths(eff_bid, NULL, 0, NULL, 0, group_paths, 16, &group_cnt);
                    }
                } else {
                    strncpy(eff_bid, vtok, sizeof(eff_bid) - 1);
                    resolve_ios_app_paths(eff_bid, NULL, 0, target_path, sizeof(target_path), group_paths, 16, &group_cnt);
                }
                if (target_path[0] != '\0') {
                    char ignores[64][256];
                    int ig_cnt = load_ignore_list_for_bundle(eff_bid, ignores, 64);
                    wipe_container_respecting_ignores(target_path, "Library/Preferences", ignores, ig_cnt);
                }
                for (int g = 0; g < group_cnt; g++) {
                    char gp_pref[1024];
                    snprintf(gp_pref, sizeof(gp_pref), "%s/Library/Preferences", group_paths[g]);
                    remove_dir_contents_recursive(gp_pref, NULL, NULL);
                }
            }
            vtok = strtok_r(NULL, ",; \t\r\n", &vsave);
        }
    }

    {
        char tmsg[256];
        snprintf(tmsg, sizeof(tmsg), "[FakeInfo] wipe_containers: wiped=%d groups=%d cfprefsd_pre=%d cfprefsd_post=%d",
                 wiped_count, group_wiped, cfp_pre, cfp_post);
        fakeinfo_trace_log(tmsg);
    }
    if (out_buf && max_len > 0) {
        snprintf(out_buf, max_len, "{\"status\":\"success\",\"wiped\":true,\"count\":%d,\"groups_wiped\":%d,\"uid\":%d,\"euid\":%d}", wiped_count, group_wiped, getuid(), geteuid());
    }
    return 0;
}

static int execute_full_reset_data(const char *cmd, char *resp_out, size_t max_resp) {
    char apps[4096] = {0};
    get_kv(cmd, "apps", apps, sizeof(apps));
    if (apps[0] == '\0') {
        read_managed_apps_csv(apps, sizeof(apps), NULL, 0);
    }
    if (apps[0] == '\0') {
        strcpy(apps, "com.zhiliaoapp.musically#001,com.zhiliaoapp.musically#002,com.zhiliaoapp.musically#003,com.zhiliaoapp.musically#004,com.zhiliaoapp.musically#005");
    }

    char wipe_buf[1024] = {0};
    wipe_containers_cmd(apps, wipe_buf, sizeof(wipe_buf));
    usleep(120000);

    char kc_buf[1024] = {0};
    clean_apps_keychain(apps, kc_buf, sizeof(kc_buf));

    wipe_system_traces_root(apps);
    return execute_generate_and_apply_fake(cmd, resp_out, max_resp);
}

#include "core_save_rrs.h"


#define BUFFER_SIZE 65536
extern char **environ;

int fetch_live_ip(char *out_buffer, size_t max_len) {
    struct hostent *server = gethostbyname("ip-api.com");
    if (!server) {
        snprintf(out_buffer, max_len, "{\"status\":\"fail\",\"message\":\"DNS lookup failed\"}");
        return -1;
    }

    int sock = socket(AF_INET, SOCK_STREAM, 0);
    if (sock < 0) {
        snprintf(out_buffer, max_len, "{\"status\":\"fail\",\"message\":\"Socket error\"}");
        return -1;
    }

    struct timeval tv;
    tv.tv_sec = 4;
    tv.tv_usec = 0;
    setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, (const char*)&tv, sizeof tv);
    setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, (const char*)&tv, sizeof tv);

    struct sockaddr_in serv_addr;
    memset(&serv_addr, 0, sizeof(serv_addr));
    serv_addr.sin_family = AF_INET;
    memcpy(&serv_addr.sin_addr.s_addr, server->h_addr, server->h_length);
    serv_addr.sin_port = htons(80);

    if (connect(sock, (struct sockaddr *)&serv_addr, sizeof(serv_addr)) < 0) {
        close(sock);
        snprintf(out_buffer, max_len, "{\"status\":\"fail\",\"message\":\"Connect failed\"}");
        return -1;
    }

    const char *req = "GET /json/?fields=status,message,country,countryCode,regionName,city,lat,lon,timezone,offset,isp,query HTTP/1.1\r\nHost: ip-api.com\r\nUser-Agent: DelInfo/Universal-5.4\r\nConnection: close\r\n\r\n";
    send(sock, req, strlen(req), 0);

    const size_t raw_cap = 16384;
    char *raw_resp = (char *)calloc(1, raw_cap);
    if (!raw_resp) {
        close(sock);
        snprintf(out_buffer, max_len, "{\"status\":\"fail\",\"message\":\"Memory allocation failed\"}");
        return -1;
    }

    int total_bytes = 0;
    int n;
    while (total_bytes < (int)raw_cap - 1 &&
           (n = (int)recv(sock, raw_resp + total_bytes, raw_cap - (size_t)total_bytes - 1, 0)) > 0) {
        total_bytes += n;
    }
    raw_resp[total_bytes] = '\0';
    close(sock);

    char *body = strstr(raw_resp, "\r\n\r\n");
    if (body) {
        body += 4;
        strncpy(out_buffer, body, max_len - 1);
        out_buffer[max_len - 1] = '\0';
        free(raw_resp);
        return 0;
    } else {
        snprintf(out_buffer, max_len, "{\"status\":\"fail\",\"message\":\"No HTTP body\"}");
        free(raw_resp);
        return -1;
    }
}

// Helper to find executable path inside .app bundle (supports XML & bplist00)
void get_bundle_executable(const char *bundle_path, char *out_exe, size_t max_len) {
    char info_path[1024], exe_name[256] = {0};
    snprintf(info_path, sizeof(info_path), "%s/Info.plist", bundle_path);
    read_executable_from_info_plist(info_path, exe_name, sizeof(exe_name));
    if (exe_name[0]) {
        snprintf(out_exe, max_len, "%s/%s", bundle_path, exe_name);
        if (access(out_exe, F_OK) == 0) return;
    }

    // Fallback: check bundle_path/TikTok
    snprintf(out_exe, max_len, "%s/TikTok", bundle_path);
    if (access(out_exe, F_OK) == 0) return;

    // Fallback: folder name without .app
    char *bname = strrchr(bundle_path, '/');
    if (bname) {
        char name_no_app[256];
        strncpy(name_no_app, bname + 1, sizeof(name_no_app)-1);
        char *dot = strstr(name_no_app, ".app");
        if (dot) *dot = '\0';
        snprintf(out_exe, max_len, "%s/%s", bundle_path, name_no_app);
    }
}

// 1. PURE C NATIVE MACH-O INJECTOR
int native_inject(const char *bundle_path, const char *dylib_name, char *log_buf, size_t log_max) {
    char fw_dir[1024];
    snprintf(fw_dir, sizeof(fw_dir), "%s/Frameworks", bundle_path);
    mkdir(fw_dir, 0755);

    char src_dylib[1024], dst_dylib[1024];
    snprintf(src_dylib, sizeof(src_dylib), "%s/%s", g_app_dir, dylib_name);
    snprintf(dst_dylib, sizeof(dst_dylib), "%s/%s", fw_dir, dylib_name);
    
    unlink(dst_dylib);
    int cp_res = copyfile(src_dylib, dst_dylib, NULL, COPYFILE_ALL);
    if (cp_res != 0) {
        snprintf(log_buf, log_max, "{\"status\":\"error\",\"message\":\"copyfile dylib failed: %s (src:%s dst:%s)\"}", strerror(errno), src_dylib, dst_dylib);
        return -1;
    }
    chmod(dst_dylib, 0755);

    char exe_path[1024];
    get_bundle_executable(bundle_path, exe_path, sizeof(exe_path));

    FILE *f = fopen(exe_path, "r+b");
    if (!f) {
        snprintf(log_buf, log_max, "{\"status\":\"error\",\"message\":\"Cannot open executable %s: %s\"}", exe_path, strerror(errno));
        return -1;
    }

    fseek(f, 0, SEEK_END);
    long file_size = ftell(f);
    fseek(f, 0, SEEK_SET);

    uint8_t header[32];
    if (fread(header, 1, 32, f) != 32) {
        fclose(f);
        snprintf(log_buf, log_max, "{\"status\":\"error\",\"message\":\"Failed to read header\"}");
        return -1;
    }

    uint32_t magic = *(uint32_t*)&header[0];
    if (magic != 0xfeedfacf) {
        fclose(f);
        snprintf(log_buf, log_max, "{\"status\":\"error\",\"message\":\"Not 64-bit Mach-O magic: 0x%x\"}", magic);
        return -1;
    }

    uint32_t ncmds = *(uint32_t*)&header[16];
    uint32_t sizeofcmds = *(uint32_t*)&header[20];

    uint8_t *cmds = malloc(sizeofcmds);
    if (fread(cmds, 1, sizeofcmds, f) != sizeofcmds) {
        free(cmds); fclose(f);
        snprintf(log_buf, log_max, "{\"status\":\"error\",\"message\":\"Failed to read load commands\"}");
        return -1;
    }

    char load_path[512];
    snprintf(load_path, sizeof(load_path), "@executable_path/Frameworks/%s", dylib_name);
    uint32_t offset = 0;
    for (uint32_t i = 0; i < ncmds; i++) {
        uint32_t cmd = *(uint32_t*)&cmds[offset];
        uint32_t cmdsize = *(uint32_t*)&cmds[offset + 4];
        if (cmd == 0x0c || cmd == 0x80000018) {
            uint32_t stroff = *(uint32_t*)&cmds[offset + 8];
            char *name = (char*)&cmds[offset + stroff];
            if (strstr(name, dylib_name)) {
                free(cmds); fclose(f);
                snprintf(log_buf, log_max, "{\"status\":\"success\",\"message\":\"Already injected: %s\"}", name);
                return 0;
            }
        }
        offset += cmdsize;
    }

    uint32_t min_sect_off = (uint32_t)file_size;
    offset = 0;
    for (uint32_t i = 0; i < ncmds; i++) {
        uint32_t cmd = *(uint32_t*)&cmds[offset];
        uint32_t cmdsize = *(uint32_t*)&cmds[offset + 4];
        if (cmd == 0x19) {
            uint32_t nsects = *(uint32_t*)&cmds[offset + 64];
            uint32_t s_off = offset + 72;
            for (uint32_t j = 0; j < nsects; j++) {
                uint32_t sec_offset = *(uint32_t*)&cmds[s_off + 48];
                uint64_t sec_size = *(uint64_t*)&cmds[s_off + 40];
                if (sec_size > 0 && sec_offset > 0 && sec_offset < min_sect_off) {
                    min_sect_off = sec_offset;
                }
                s_off += 80;
            }
        }
        offset += cmdsize;
    }

    uint32_t cmd_end = 32 + sizeofcmds;
    uint32_t free_space = (min_sect_off > cmd_end) ? (min_sect_off - cmd_end) : 0;

    uint32_t str_len = strlen(load_path) + 1;
    uint32_t raw_cmdsize = 24 + str_len;
    uint32_t new_cmdsize = (raw_cmdsize + 7) & ~7;

    if (new_cmdsize > free_space) {
        free(cmds); fclose(f);
        snprintf(log_buf, log_max, "{\"status\":\"error\",\"message\":\"Not enough free space in Mach-O header\"}");
        return -1;
    }

    uint8_t *new_cmd = calloc(1, new_cmdsize);
    *(uint32_t*)&new_cmd[0] = 0x80000018; // LC_LOAD_WEAK_DYLIB
    *(uint32_t*)&new_cmd[4] = new_cmdsize;
    *(uint32_t*)&new_cmd[8] = 24;
    *(uint32_t*)&new_cmd[12] = 2;
    memcpy(&new_cmd[24], load_path, str_len);

    fseek(f, cmd_end, SEEK_SET);
    fwrite(new_cmd, 1, new_cmdsize, f);
    free(new_cmd);

    ncmds += 1;
    sizeofcmds += new_cmdsize;
    *(uint32_t*)&header[16] = ncmds;
    *(uint32_t*)&header[20] = sizeofcmds;

    fseek(f, 0, SEEK_SET);
    fwrite(header, 1, 32, f);
    fflush(f);
    fclose(f);
    free(cmds);

    snprintf(log_buf, log_max, "{\"status\":\"success\",\"injected\":\"%s\",\"ncmds\":%u,\"sizeofcmds\":%u}", load_path, ncmds, sizeofcmds);
    return 0;
}

// 2. PURE C NATIVE EJECTOR
int native_eject_all(const char *bundle_path, char *log_buf, size_t log_max) {
    char fw_dir[1024];
    snprintf(fw_dir, sizeof(fw_dir), "%s/Frameworks", bundle_path);
    char path1[1024], path2[1024], path3[1024], path4[1024];
    snprintf(path1, sizeof(path1), "%s/FakeInfo.dylib", fw_dir);
    snprintf(path2, sizeof(path2), "%s/XoaInfo.dylib", fw_dir);
    snprintf(path3, sizeof(path3), "%s/XoaKeyChain_Troll.dylib", fw_dir);
    snprintf(path4, sizeof(path4), "%s/MobileGestaltHook.dylib", fw_dir);
    unlink(path1);
    unlink(path2);
    unlink(path3);
    unlink(path4);

    char exe_path[1024];
    get_bundle_executable(bundle_path, exe_path, sizeof(exe_path));

    FILE *f = fopen(exe_path, "r+b");
    if (!f) {
        snprintf(log_buf, log_max, "{\"status\":\"success\",\"ejected_files_only\":true}");
        return 0;
    }

    uint8_t header[32];
    if (fread(header, 1, 32, f) != 32) {
        fclose(f);
        snprintf(log_buf, log_max, "{\"status\":\"success\",\"ejected_files_only\":true}");
        return 0;
    }

    uint32_t magic = *(uint32_t*)&header[0];
    if (magic != 0xfeedfacf) {
        fclose(f);
        snprintf(log_buf, log_max, "{\"status\":\"success\",\"ejected_files_only\":true}");
        return 0;
    }

    uint32_t ncmds = *(uint32_t*)&header[16];
    uint32_t sizeofcmds = *(uint32_t*)&header[20];

    uint8_t *cmds = malloc(sizeofcmds);
    fread(cmds, 1, sizeofcmds, f);

    uint32_t offset = 0;
    int ejected_count = 0;
    for (uint32_t i = 0; i < ncmds; i++) {
        uint32_t cmd = *(uint32_t*)&cmds[offset];
        uint32_t cmdsize = *(uint32_t*)&cmds[offset + 4];
        if (cmd == 0x0c || cmd == 0x80000018) {
            uint32_t stroff = *(uint32_t*)&cmds[offset + 8];
            char *name = (char*)&cmds[offset + stroff];
            if (strstr(name, "XoaInfo") || strstr(name, "FakeInfo") || strstr(name, "XoaKeyChain") || strstr(name, "MobileGestaltHook")) {
                *(uint32_t*)&cmds[offset] = 0;
                ejected_count++;
            }
        }
        offset += cmdsize;
    }

    if (ejected_count > 0) {
        fseek(f, 32, SEEK_SET);
        fwrite(cmds, 1, sizeofcmds, f);
        fflush(f);
    }
    free(cmds);
    fclose(f);

    snprintf(log_buf, log_max, "{\"status\":\"success\",\"ejected_count\":%d}", ejected_count);
    return 0;
}

#include <spawn.h>
#include <sys/wait.h>

#define POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE 1
extern int posix_spawnattr_set_persona_np(posix_spawnattr_t *attr, uid_t persona_id, uint32_t flags);
extern int posix_spawnattr_set_persona_uid_np(posix_spawnattr_t *attr, uid_t uid);
extern int posix_spawnattr_set_persona_gid_np(posix_spawnattr_t *attr, gid_t gid);


static char *const g_default_env[] = {"PATH=/usr/bin:/bin:/usr/sbin:/sbin", "HOME=/private/var/root", NULL};


static int run_tool_spawn(const char *tool_name, char *const argv[], char *out_buf, size_t out_max) {
    char tool_path[1024];
    snprintf(tool_path, sizeof(tool_path), "%s/bin/%s", g_app_dir, tool_name);

    if (access(tool_path, F_OK) != 0) {
        if (out_buf) snprintf(out_buf, out_max, "{\"status\":\"error\",\"message\":\"Tool not found: %s\"}", tool_path);
        return -1;
    }

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_set_persona_np(&attr, 99, 1);
    posix_spawnattr_set_persona_uid_np(&attr, 0);
    posix_spawnattr_set_persona_gid_np(&attr, 0);

    int pipe_fd[2];
    if (pipe(pipe_fd) != 0) {
        if (out_buf) snprintf(out_buf, out_max, "{\"status\":\"error\",\"message\":\"pipe failed\"}");
        posix_spawnattr_destroy(&attr);
        return -1;
    }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, pipe_fd[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, pipe_fd[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, pipe_fd[0]);

    char path_env[1536];
    snprintf(path_env, sizeof(path_env), "PATH=%s/bin:%s/bins/bin:%s:/var/jb/usr/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin", g_app_dir, g_app_dir, g_app_dir);
    char dyld_env[1536];
    snprintf(dyld_env, sizeof(dyld_env), "DYLD_LIBRARY_PATH=%s/bin:%s", g_app_dir, g_app_dir);
    char *tool_env[] = {
        path_env,
        dyld_env,
        "HOME=/var/root",
        "USER=root",
        NULL
    };

    pid_t pid = 0;
    int ret = posix_spawn(&pid, tool_path, &actions, &attr, argv, tool_env);
    close(pipe_fd[1]);

    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);

    if (ret != 0) {
        close(pipe_fd[0]);
        if (out_buf) snprintf(out_buf, out_max, "{\"status\":\"error\",\"code\":%d}", ret);
        return ret;
    }

    int status = 0;
    waitpid(pid, &status, 0);
    int exit_code = WIFEXITED(status) ? WEXITSTATUS(status) : (WIFSIGNALED(status) ? (128 + WTERMSIG(status)) : 1);

    if (out_buf) {
        memset(out_buf, 0, out_max);
        char cmd_output[1024] = {0};
        ssize_t rd = read(pipe_fd[0], cmd_output, sizeof(cmd_output) - 1);
        if (rd > 0) {
            cmd_output[rd] = '\0';
            for (int k = 0; k < rd; k++) {
                if (cmd_output[k] == '"' || cmd_output[k] == '\\') cmd_output[k] = 0x27;
                if (cmd_output[k] == '\r' || cmd_output[k] == '\n') cmd_output[k] = ' ';
            }
        }
        snprintf(out_buf, out_max, "{\"status\":\"%s\",\"exit_code\":%d,\"output\":\"%s\"}", 
                 (exit_code == 0) ? "success" : "error", exit_code, cmd_output);
    }
    close(pipe_fd[0]);
    return exit_code;
}


static int run_self_persona(char *const argv[], char *out_buf, size_t out_max, uid_t p_uid, gid_t p_gid) {
    char exe_path[1024];
    snprintf(exe_path, sizeof(exe_path), "%s/FakeInfoCore", g_app_dir);

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_set_persona_np(&attr, (p_uid == 501) ? 1000 : 99, 1);
    posix_spawnattr_set_persona_uid_np(&attr, p_uid);
    posix_spawnattr_set_persona_gid_np(&attr, p_gid);

    int pipe_fd[2];
    if (pipe(pipe_fd) != 0) {
        if (out_buf) snprintf(out_buf, out_max, "{\"status\":\"error\",\"message\":\"pipe failed\"}");
        posix_spawnattr_destroy(&attr);
        return -1;
    }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, pipe_fd[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, pipe_fd[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, pipe_fd[0]);

    pid_t pid = 0;
    int ret = posix_spawn(&pid, exe_path, &actions, &attr, argv, g_default_env);
    close(pipe_fd[1]);

    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);

    if (ret != 0) {
        close(pipe_fd[0]);
        if (out_buf) snprintf(out_buf, out_max, "{\"status\":\"error\",\"message\":\"spawn failed: %d\"}", ret);
        return ret;
    }

    if (out_buf && out_max > 0) {
        memset(out_buf, 0, out_max);
        size_t total_rd = 0;
        while (total_rd < out_max - 1) {
            ssize_t rd = read(pipe_fd[0], out_buf + total_rd, out_max - 1 - total_rd);
            if (rd <= 0) break;
            total_rd += (size_t)rd;
        }
        out_buf[total_rd] = '\0';
        while (total_rd > 0 && (out_buf[total_rd - 1] == '\n' || out_buf[total_rd - 1] == '\r')) {
            out_buf[--total_rd] = '\0';
        }
    }
    close(pipe_fd[0]);

    int status = 0;
    waitpid(pid, &status, 0);
    return WEXITSTATUS(status);
}

static int run_self_root(char *const argv[], char *out_buf, size_t out_max) {
    return run_self_persona(argv, out_buf, out_max, 0, 0);
}

static int run_self_mobile(char *const argv[], char *out_buf, size_t out_max) {
    return run_self_persona(argv, out_buf, out_max, 501, 501);
}

static int run_child_plain(const char *exe_path, char *const argv[], char *out_buf, size_t out_max) {
    int pipe_fd[2];
    if (pipe(pipe_fd) != 0) return -1;
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, pipe_fd[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, pipe_fd[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, pipe_fd[0]);
    pid_t pid = 0;
    int ret = posix_spawn(&pid, exe_path, &actions, NULL, argv, g_default_env);
    close(pipe_fd[1]);
    posix_spawn_file_actions_destroy(&actions);
    if (ret != 0) {
        close(pipe_fd[0]);
        return -1;
    }
    size_t total = 0;
    ssize_t n;
    while (total < out_max - 1 && (n = read(pipe_fd[0], out_buf + total, out_max - 1 - total)) > 0) {
        total += (size_t)n;
    }
    out_buf[total] = '\0';
    close(pipe_fd[0]);
    int status = 0;
    waitpid(pid, &status, 0);
    return WEXITSTATUS(status);
}



static void execute_delinfo_command(const char *cmd, char *resp_out, size_t max_resp) {
    // Ensure ALL commands execute under UID 0 (Root Persona 99) so keychain-2.db and containers are 100% accessible
    if (getuid() != 0) {
        char exe_path[1024];
        snprintf(exe_path, sizeof(exe_path), "%s/FakeInfoCore", g_app_dir);
        char *args[] = {exe_path, "exec_root_cmd", (char *)cmd, NULL};
        int rc = run_self_root(args, resp_out, max_resp);
        if (strncmp(cmd, "reset_data", 10) == 0 || strncmp(cmd, "save_rrs_reset:", 15) == 0) {
            char m_apps[4096] = {0}, kc_tmp[512] = {0};
            read_managed_apps_csv(m_apps, sizeof(m_apps), NULL, 0);
            if (m_apps[0]) clean_apps_keychain_impl(m_apps, kc_tmp, sizeof(kc_tmp));
        }
        if (rc == 0 && resp_out[0] != '\0') {
            return;
        }
    }

    if (strncmp(cmd, "inject:", 7) == 0) {
        char *target_bundle = (char*)cmd + 7;
        while (*target_bundle == ' ') target_bundle++;

        char bundle_p[1024] = {0}, data_p[512] = {0};
        resolve_ios_app_paths(target_bundle, bundle_p, sizeof(bundle_p), data_p, sizeof(data_p), NULL, 0, NULL);
        kill_app_by_bundle_id(target_bundle, bundle_p);

        // 1. Apple Protected System Apps (/Applications/...) -> Configure Data Container directly
        if (strncmp(bundle_p, "/Applications/", 14) == 0 || strcmp(target_bundle, "com.apple.mobilesafari") == 0) {
            int cfg_rc = copy_xoainfo_to_documents_for_app(target_bundle, g_app_dir);
            if (cfg_rc == 0) {
                modify_single_app_in_managed_lists(target_bundle, 1);
                snprintf(resp_out, max_resp, "{\"status\":\"success\",\"exit_code\":0,\"mode\":\"container\",\"injected\":1,\"output\":\"Configured Library/Caches/.cdscfg\"}");
            } else {
                snprintf(resp_out, max_resp, "{\"status\":\"error\",\"exit_code\":1,\"mode\":\"container\",\"injected\":0,\"output\":\"Data container not found\"}");
            }
            return;
        }

        // 2. Injectable App (/private/var/containers/Bundle/Application/...) -> Single unified framework
        char tool_path[1024], dylib_path[1024];
        snprintf(tool_path, sizeof(tool_path), "%s/bin/FakeInjector", g_app_dir);
        snprintf(dylib_path, sizeof(dylib_path), "%s/CoreDeviceSupport.framework", g_app_dir);
        if (access(dylib_path, F_OK) != 0) {
            snprintf(dylib_path, sizeof(dylib_path), "%s/XoaInfo.dylib", g_app_dir);
            if (access(dylib_path, F_OK) != 0) {
                snprintf(dylib_path, sizeof(dylib_path), "%s/FakeInfo.dylib", g_app_dir);
            }
        }

        char *args[] = {tool_path, "inject", target_bundle, "--path", dylib_path, NULL};
        char log_out[2048] = {0};
        int rc = run_tool_spawn("FakeInjector", args, log_out, sizeof(log_out));

        int physically_injected = 0;
        if (bundle_p[0] != '\0') {
            char d0[1200], d1[1200], d2[1200];
            snprintf(d0, sizeof(d0), "%s/Frameworks/CoreDeviceSupport.framework/CoreDeviceSupport", bundle_p);
            snprintf(d1, sizeof(d1), "%s/Frameworks/XoaInfo.dylib", bundle_p);
            snprintf(d2, sizeof(d2), "%s/Frameworks/FakeInfo.dylib", bundle_p);
            if (access(d0, F_OK) == 0 || access(d1, F_OK) == 0 || access(d2, F_OK) == 0) {
                physically_injected = 1;
            }
        } else {
            physically_injected = (rc == 0);
        }

        if (physically_injected) {
            copy_xoainfo_to_documents_for_app(target_bundle, g_app_dir);
            modify_single_app_in_managed_lists(target_bundle, 1);
            snprintf(resp_out, max_resp, "{\"status\":\"success\",\"exit_code\":0,\"injected\":1,\"output\":\"Injected CoreDeviceSupport & deployed config\"}");
        } else {
            for (size_t i = 0; log_out[i]; i++) {
                if (log_out[i] == '"' || log_out[i] == '\\' || log_out[i] == '\n' || log_out[i] == '\r') log_out[i] = ' ';
            }
            snprintf(resp_out, max_resp, "{\"status\":\"error\",\"exit_code\":1,\"injected\":0,\"output\":\"Inject failed (rc=%d): %.240s\"}", rc, log_out);
        }

    } else if (strncmp(cmd, "eject:", 6) == 0) {
        char *target_bundle = (char*)cmd + 6;
        while (*target_bundle == ' ') target_bundle++;

        char bundle_p[1024] = {0}, data_p[512] = {0};
        resolve_ios_app_paths(target_bundle, bundle_p, sizeof(bundle_p), data_p, sizeof(data_p), NULL, 0, NULL);
        kill_app_by_bundle_id(target_bundle, bundle_p);

        int rc = 0;
        if (bundle_p[0] != '\0' && strncmp(bundle_p, "/Applications/", 14) != 0 && strcmp(target_bundle, "com.apple.mobilesafari") != 0) {
            char d0_fw[1200], d0_bin[1200], d1[1200], d2[1200], fw_p[1200];
            snprintf(d0_fw, sizeof(d0_fw), "%s/Frameworks/CoreDeviceSupport.framework", bundle_p);
            snprintf(d0_bin, sizeof(d0_bin), "%s/Frameworks/CoreDeviceSupport.framework/CoreDeviceSupport", bundle_p);
            snprintf(d1, sizeof(d1), "%s/Frameworks/XoaInfo.dylib", bundle_p);
            snprintf(d2, sizeof(d2), "%s/Frameworks/FakeInfo.dylib", bundle_p);
            snprintf(fw_p, sizeof(fw_p), "%s/Frameworks", bundle_p);

            if (access(d0_bin, F_OK) == 0 || access(d1, F_OK) == 0 || access(d2, F_OK) == 0) {
                char tool_path[1024];
                snprintf(tool_path, sizeof(tool_path), "%s/bin/FakeInjector", g_app_dir);
                char log_out[2048] = {0};
                char d_wk[1200];
                snprintf(d_wk, sizeof(d_wk), "%s/WebKitUAHook.dylib", fw_p);

                /* Strictly eject ONLY files that FakeInfo/XoaInfo itself injected (never --all),
                   so pre-existing tweaks inside cloned IPAs (e.g. bhplusfix.dylib, BHTikTokPlus.dylib)
                   are never touched. */
                if (access(d0_bin, F_OK) == 0) {
                    char *args_cds[] = {tool_path, "eject", target_bundle, "--path", d0_fw, NULL};
                    memset(log_out, 0, sizeof(log_out));
                    rc = run_tool_spawn("FakeInjector", args_cds, log_out, sizeof(log_out));
                }
                if (access(d1, F_OK) == 0) {
                    char *args2[] = {tool_path, "eject", target_bundle, "--path", d1, NULL};
                    memset(log_out, 0, sizeof(log_out));
                    rc = run_tool_spawn("FakeInjector", args2, log_out, sizeof(log_out));
                }
                if (access(d2, F_OK) == 0) {
                    char *args3[] = {tool_path, "eject", target_bundle, "--path", d2, NULL};
                    memset(log_out, 0, sizeof(log_out));
                    rc = run_tool_spawn("FakeInjector", args3, log_out, sizeof(log_out));
                }
                if (access(d_wk, F_OK) == 0) {
                    char *args_wk[] = {tool_path, "eject", target_bundle, "--path", d_wk, NULL};
                    memset(log_out, 0, sizeof(log_out));
                    run_tool_spawn("FakeInjector", args_wk, log_out, sizeof(log_out));
                }
                if (access(d0_fw, F_OK) == 0) {
                    remove_dir_contents_recursive(d0_fw, NULL, NULL);
                    if (rmdir(d0_fw) == 0) rc = 0;
                }
                if (access(d1, F_OK) == 0) {
                    if (unlink(d1) == 0) rc = 0;
                }
                if (access(d2, F_OK) == 0) {
                    if (unlink(d2) == 0) rc = 0;
                }
                if (access(d_wk, F_OK) == 0) {
                    unlink(d_wk);
                }
                rmdir(fw_p); // Removes Frameworks/ only if empty
            }
        }

        int still_injected = 0;
        if (bundle_p[0] != '\0' && strncmp(bundle_p, "/Applications/", 14) != 0) {
            char d0[1200], d1[1200], d2[1200];
            snprintf(d0, sizeof(d0), "%s/Frameworks/CoreDeviceSupport.framework/CoreDeviceSupport", bundle_p);
            snprintf(d1, sizeof(d1), "%s/Frameworks/XoaInfo.dylib", bundle_p);
            snprintf(d2, sizeof(d2), "%s/Frameworks/FakeInfo.dylib", bundle_p);
            if (access(d0, F_OK) == 0 || access(d1, F_OK) == 0 || access(d2, F_OK) == 0) {
                still_injected = 1;
            }
        }

        if (!still_injected) {
            remove_app_fake_configs(target_bundle);
            modify_single_app_in_managed_lists(target_bundle, 0);
            snprintf(resp_out, max_resp, "{\"status\":\"success\",\"exit_code\":0,\"injected\":0,\"output\":\"Ejected & XoainfoConfig removed\"}");
        } else {
            snprintf(resp_out, max_resp, "{\"status\":\"error\",\"exit_code\":1,\"injected\":1,\"output\":\"Eject incomplete (rc=%d)\"}", rc);
        }

    } else if (strncmp(cmd, "check_inject:", 13) == 0 || strncmp(cmd, "is_injected:", 12) == 0) {
        char *target_bundle = (strncmp(cmd, "check_inject:", 13) == 0) ? ((char*)cmd + 13) : ((char*)cmd + 12);
        while (*target_bundle == ' ') target_bundle++;

        char bundle_p[1024] = {0}, data_p[512] = {0};
        resolve_ios_app_paths(target_bundle, bundle_p, sizeof(bundle_p), data_p, sizeof(data_p), NULL, 0, NULL);

        int is_inj = 0;
        const char *mode_str = "bundle";
        if (strncmp(bundle_p, "/Applications/", 14) == 0 || strcmp(target_bundle, "com.apple.mobilesafari") == 0) {
            mode_str = "container";
            if (data_p[0] != '\0') {
                char cfg_p[1024], leg_p[1024];
                snprintf(cfg_p, sizeof(cfg_p), "%s/Library/Caches/.cdscfg/com.ienthach.XoaInfoConfig.plist", data_p);
                snprintf(leg_p, sizeof(leg_p), "%s/Documents/XoainfoConfig/com.ienthach.XoaInfoConfig.plist", data_p);
                if (access(cfg_p, F_OK) == 0 || access(leg_p, F_OK) == 0) is_inj = 1;
            }
        } else if (bundle_p[0] != '\0') {
            char d0[1200], d1[1200], d2[1200];
            snprintf(d0, sizeof(d0), "%s/Frameworks/CoreDeviceSupport.framework/CoreDeviceSupport", bundle_p);
            snprintf(d1, sizeof(d1), "%s/Frameworks/XoaInfo.dylib", bundle_p);
            snprintf(d2, sizeof(d2), "%s/Frameworks/FakeInfo.dylib", bundle_p);
            if (access(d0, F_OK) == 0 || access(d1, F_OK) == 0 || access(d2, F_OK) == 0) {
                is_inj = 1;
            }
        }

        snprintf(resp_out, max_resp, "{\"status\":\"success\",\"bundle\":\"%s\",\"mode\":\"%s\",\"injected\":%d}",
                 target_bundle, mode_str, is_inj);

    } else if (strcmp(cmd, "scan_injected") == 0 || strcmp(cmd, "check_all_injected") == 0) {
        scan_all_injected_apps(resp_out, max_resp);

    } else if (strcmp(cmd, "check_fake_health") == 0) {
        check_fake_health_json(resp_out, max_resp);

    } else if (strcmp(cmd, "sync_configs") == 0) {
        sync_all_managed_configs_json(resp_out, max_resp);

    } else if (strcmp(cmd, "repair_keychain") == 0) {
        repair_keychain_diag(resp_out, max_resp);

    } else if (strstr(cmd, "clean_keychain") || strstr(cmd, "delete_keychain")) {
        const char *apps_arg = "";
        if (strncmp(cmd, "clean_keychain:", 15) == 0) apps_arg = cmd + 15;
        else if (strncmp(cmd, "delete_keychain:", 16) == 0) apps_arg = cmd + 16;
        char kc_buf[1024] = {0};
        char exe_path[1024];
        snprintf(exe_path, sizeof(exe_path), "%s/FakeInfoCore", g_app_dir);
        char *args[] = {exe_path, "clean_keychain", (char*)apps_arg, NULL};
        int rc = run_self_root(args, kc_buf, sizeof(kc_buf));
        if (rc != 0 || strlen(kc_buf) == 0) {
            clean_apps_keychain(apps_arg, kc_buf, sizeof(kc_buf));
        }
        snprintf(resp_out, max_resp, "%s", kc_buf);

    } else if (strstr(cmd, "restore_keychain")) {
        char *sql_path = "default";
        if (strncmp(cmd, "restore_keychain:", 17) == 0) {
            sql_path = (char*)cmd + 17;
        }
        char kc_buf[1024] = {0};
        char exe_path[1024];
        snprintf(exe_path, sizeof(exe_path), "%s/FakeInfoCore", g_app_dir);
        char *args[] = {exe_path, "restore_keychain", sql_path, NULL};
        int rc = run_self_root(args, kc_buf, sizeof(kc_buf));
        if (rc != 0 || strlen(kc_buf) == 0) {
            restore_tiktok_keychain(sql_path, kc_buf, sizeof(kc_buf));
        }
        snprintf(resp_out, max_resp, "%s", kc_buf);

    } else if (strncmp(cmd, "wipe_app:", 9) == 0 || strncmp(cmd, "wipe_container:", 15) == 0 || strncmp(cmd, "wipe_apps:", 10) == 0) {
        char *paths = (char*)cmd + 9;
        if (strncmp(cmd, "wipe_container:", 15) == 0) paths = (char*)cmd + 15;
        else if (strncmp(cmd, "wipe_apps:", 10) == 0) paths = (char*)cmd + 10;
        
        char wipe_buf[1024] = {0};
        char exe_path[1024];
        snprintf(exe_path, sizeof(exe_path), "%s/FakeInfoCore", g_app_dir);
        char *args[] = {exe_path, "wipe_containers", paths, NULL};
        int rc = run_self_root(args, wipe_buf, sizeof(wipe_buf));
        if (rc != 0 || strlen(wipe_buf) == 0) {
            wipe_containers_cmd(paths, wipe_buf, sizeof(wipe_buf));
        }
        snprintf(resp_out, max_resp, "%s", wipe_buf);

    } else if (strcmp(cmd, "ping") == 0 || strcmp(cmd, "get_ip") == 0) {
        fetch_live_ip(resp_out, max_resp);

    } else if (strcmp(cmd, "reset_data") == 0 || strncmp(cmd, "reset_data:", 11) == 0) {
        execute_full_reset_data(cmd, resp_out, max_resp);

    } else if (strncmp(cmd, "generate_fake:", 14) == 0 || strcmp(cmd, "generate_fake") == 0 || strncmp(cmd, "apply_fake:", 11) == 0) {
        execute_generate_and_apply_fake(cmd, resp_out, max_resp);

    } else if (strncmp(cmd, "save_rrs:", 9) == 0 || strncmp(cmd, "save_rrs_reset:", 15) == 0) {
        execute_save_rrs_reset(cmd, resp_out, max_resp);

    } else if (strncmp(cmd, "restore_rrs:", 12) == 0 || strncmp(cmd, "restore_rrs_spring:", 19) == 0) {
        execute_restore_rrs(cmd, resp_out, max_resp);

    } else if (strncmp(cmd, "dump_keychain", 13) == 0) {
        const char *apps_arg = (strncmp(cmd, "dump_keychain:", 14) == 0) ? (cmd + 14) : "";
        dump_keychain_to_json(apps_arg, "/private/var/mobile/Media/dump_keychain.json", resp_out, max_resp);

    } else if (strcmp(cmd, "get_apps") == 0) {
        if (access(MANAGED_APPS_WK_JSON, R_OK) != 0) {
            char tmp_r[4096] = {0}, tmp_ret[4096] = {0};
            read_managed_apps_csv(tmp_r, sizeof(tmp_r), tmp_ret, sizeof(tmp_ret));
        }
        FILE *fa = fopen(MANAGED_APPS_WK_JSON, "r");
        if (fa) {
            size_t rd = fread(resp_out, 1, max_resp - 1, fa);
            resp_out[rd] = '\0';
            fclose(fa);
            if (rd == 0) {
                get_apps_from_plist("/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist", resp_out, max_resp);
            }
        } else {
            get_apps_from_plist("/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist", resp_out, max_resp);
        }

    } else if (strncmp(cmd, "set_apps:", 9) == 0) {
        char apps_buf[4096];
        strncpy(apps_buf, cmd + 9, sizeof(apps_buf) - 1);
        apps_buf[sizeof(apps_buf) - 1] = '\0';
        char *pipe_sep = strchr(apps_buf, '|');
        const char *reset_csv = apps_buf;
        const char *ret_csv = NULL;
        if (pipe_sep) {
            *pipe_sep = '\0';
            ret_csv = pipe_sep + 1;
        }
        write_managed_apps_json(reset_csv, ret_csv ? ret_csv : "");
        update_app_lists_in_plist("/private/var/mobile/Library/Preferences/com.ienthach.XoaInfoConfig.plist", reset_csv, ret_csv);

        char union_buf[4096];
        if (ret_csv && ret_csv[0]) {
            snprintf(union_buf, sizeof(union_buf), "%s,%s", reset_csv, ret_csv);
        } else {
            snprintf(union_buf, sizeof(union_buf), "%s", reset_csv);
        }
        char *sp = NULL;
        char *tk = strtok_r(union_buf, ",;\t\r\n", &sp);
        while (tk) {
            while (*tk == ' ') tk++;
            if (*tk) copy_xoainfo_to_documents_for_app(tk, get_delinfo_bundle_dir());
            tk = strtok_r(NULL, ",;\t\r\n", &sp);
        }
        snprintf(resp_out, max_resp, "{\"status\":\"success\",\"exit_code\":0}");

    } else if (strstr(cmd, "respring")) {
        kill_process_by_name("SpringBoard");
        snprintf(resp_out, max_resp, "{\"status\":\"success\"}");

    } else if (strncmp(cmd, "write_file_mv:", 14) == 0) {
        const char *arg = cmd + 14;
        const char *pipe = strchr(arg, '|');
        if (!pipe) {
            snprintf(resp_out, max_resp, "{\"status\":\"error\",\"message\":\"Missing pipe separator\"}");
        } else {
            char src[1024] = {0}, dst[1024] = {0};
            size_t slen = (size_t)(pipe - arg);
            if (slen >= sizeof(src)) slen = sizeof(src) - 1;
            memcpy(src, arg, slen);
            src[slen] = '\0';
            snprintf(dst, sizeof(dst), "%s", pipe + 1);
            int mv_ok = (rename(src, dst) == 0);
            if (!mv_ok) {
                if (copyfile(src, dst, NULL, COPYFILE_DATA) == 0) {
                    unlink(src);
                    mv_ok = 1;
                }
            }
            if (mv_ok) {
                chown(dst, 501, 501);
                chmod(dst, 0644);
                if (strstr(dst, "XoaInfoConfig.plist") != NULL) {
                    mkdir("/private/var/mobile/Media/DelInfo", 0755);
                    chown("/private/var/mobile/Media/DelInfo", 501, 501);
                    if (copyfile(dst, WK_USER_SETTINGS_PLIST, NULL, COPYFILE_DATA) == 0) {
                        chown(WK_USER_SETTINGS_PLIST, 501, 501);
                        chmod(WK_USER_SETTINGS_PLIST, 0644);
                    }
                    char mr_csv[2048] = {0}, mret_csv[2048] = {0}, mall[4096] = {0};
                    read_managed_apps_csv(mr_csv, sizeof(mr_csv), mret_csv, sizeof(mret_csv));
                    snprintf(mall, sizeof(mall), "%s,%s", mr_csv, mret_csv);
                    const char *bdir = get_delinfo_bundle_dir();
                    char *sp_m = NULL;
                    char *mtk = strtok_r(mall, ",; \t\r\n", &sp_m);
                    while (mtk) {
                        while (*mtk == ' ') mtk++;
                        if (*mtk) copy_xoainfo_to_documents_for_app(mtk, bdir);
                        mtk = strtok_r(NULL, ",; \t\r\n", &sp_m);
                    }
                    post_xoainfo_reload_notifications();
                }
                snprintf(resp_out, max_resp, "{\"status\":\"success\"}");
            } else {
                snprintf(resp_out, max_resp, "{\"status\":\"error\",\"message\":\"rename failed errno=%d\"}", errno);
            }
        }

    } else if (strncmp(cmd, "delete_rrs:", 11) == 0) {
        const char *folder = cmd + 11;
        if (!folder[0] || strchr(folder, '/') != NULL || strstr(folder, "..") != NULL) {
            snprintf(resp_out, max_resp, "{\"status\":\"error\",\"message\":\"Invalid folder name\"}");
        } else {
            char target[1024];
            snprintf(target, sizeof(target), "/private/var/mobile/Media/XoaInfo/%s", folder);
            fg_remove_dir_recursive(target);
            snprintf(resp_out, max_resp, "{\"status\":\"success\",\"deleted\":\"%s\"}", folder);
        }

    } else if (strncmp(cmd, "exec:", 5) == 0) {
        const char *sh_cmd = cmd + 5;
        FILE *p = popen(sh_cmd, "r");
        if (p) {
            size_t rd = fread(resp_out, 1, max_resp - 1, p);
            resp_out[rd] = '\0';
            pclose(p);
        } else {
            snprintf(resp_out, max_resp, "{\"status\":\"error\",\"output\":\"popen failed\"}");
        }

    } else {
        fetch_live_ip(resp_out, max_resp);
    }
}

void *ipc_worker(void *arg) {
    (void)arg;
    char *home = getenv("HOME");
    char req_file[512], resp_file[512], status_file[512];
    
    if (home) {
        snprintf(req_file, sizeof(req_file), "%s/Documents/request.txt", home);
        snprintf(resp_file, sizeof(resp_file), "%s/Documents/response.json", home);
        snprintf(status_file, sizeof(status_file), "%s/Documents/status.txt", home);
    } else {
        snprintf(req_file, sizeof(req_file), "/private/var/mobile/Documents/request.txt");
        snprintf(resp_file, sizeof(resp_file), "/private/var/mobile/Documents/response.json");
        snprintf(status_file, sizeof(status_file), "/private/var/mobile/Documents/status.txt");
    }

    const char *media_req = "/private/var/mobile/Media/request.txt";
    const char *media_resp = "/private/var/mobile/Media/response.json";

    FILE *fs = fopen(status_file, "w");
    if (fs) {
        fprintf(fs, "DelInfo Active PID %d UID %d GID %d [Universal v5.4 Root/69-Entitlements]\n", getpid(), getuid(), getgid());
        fclose(fs);
    }

    if (access(media_req, F_OK) != 0 && access(req_file, F_OK) != 0) {
        char initial_ip[4096];
        if (fetch_live_ip(initial_ip, sizeof(initial_ip)) == 0) {
            FILE *fi = fopen(resp_file, "w");
            if (fi) {
                fputs(initial_ip, fi);
                fclose(fi);
            }
            FILE *fm = fopen(media_resp, "w");
            if (fm) {
                fputs(initial_ip, fm);
                fclose(fm);
            }
        }
    }

    while (1) {
        char cur_req[512] = {0};
        char cur_resp[512] = {0};

        if (access(media_req, F_OK) == 0) {
            strncpy(cur_req, media_req, sizeof(cur_req)-1);
            strncpy(cur_resp, media_resp, sizeof(cur_resp)-1);
        } else if (access(req_file, F_OK) == 0) {
            strncpy(cur_req, req_file, sizeof(cur_req)-1);
            strncpy(cur_resp, resp_file, sizeof(cur_resp)-1);
        }

        if (cur_req[0] != '\0') {
            FILE *f = fopen(cur_req, "r");
            char cmd[8192] = {0};
            if (f) {
                if (!fgets(cmd, sizeof(cmd), f)) cmd[0] = '\0';
                fclose(f);
            }
            unlink(cur_req);

            cmd[strcspn(cmd, "\r\n")] = 0;

            static char file_resp_buf[16384];
            memset(file_resp_buf, 0, sizeof(file_resp_buf));
            execute_delinfo_command(cmd, file_resp_buf, sizeof(file_resp_buf));

            FILE *fo = fopen(cur_resp, "w");
            if (fo) {
                fputs(file_resp_buf, fo);
                fclose(fo);
            }
        }
        usleep(80000); // 80ms
    }
    return NULL;
}

static void *tcp_server_worker(void *arg) {
    (void)arg;
    int srv = socket(AF_INET, SOCK_STREAM, 0);
    if (srv < 0) return NULL;
    int opt = 1;
    setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));
    
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(21115);
    addr.sin_addr.s_addr = htonl(INADDR_ANY);
    
    if (bind(srv, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(srv);
        return NULL;
    }
    listen(srv, 20);
    
    while (1) {
        struct sockaddr_in caddr;
        socklen_t clen = sizeof(caddr);
        int client = accept(srv, (struct sockaddr *)&caddr, &clen);
        if (client < 0) continue;
        
        struct timeval tv;
        tv.tv_sec = 5;
        tv.tv_usec = 0;
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, (const char*)&tv, sizeof(tv));
        
        char in_buf[8192] = {0};
        ssize_t total = 0;
        while (total < (ssize_t)sizeof(in_buf) - 1) {
            ssize_t n = recv(client, in_buf + total, sizeof(in_buf) - 1 - (size_t)total, 0);
            if (n <= 0) break;
            total += n;
            in_buf[total] = '\0';
            if (strchr(in_buf, '\n') != NULL) break;
        }
        if (total > 0) {
            in_buf[total] = '\0';
            in_buf[strcspn(in_buf, "\r\n")] = '\0';
            
            static char out_buf[16384];
            memset(out_buf, 0, sizeof(out_buf));
            execute_delinfo_command(in_buf, out_buf, sizeof(out_buf));
            
            size_t out_len = strlen(out_buf);
            send(client, out_buf, out_len, 0);
            send(client, "\n", 1, 0);
        }
        close(client);
    }
    return NULL;
}

int main(int argc, char *argv[]) {
    if (argc >= 2 && strcmp(argv[1], "clean_keychain_mobile") == 0) {
        get_delinfo_bundle_dir();
        char buf[1024] = {0};
        const char *p = (argc >= 3) ? argv[2] : "";
        clean_apps_keychain_impl(p, buf, sizeof(buf));
        printf("%s\n", buf);
        return 0;
    }

    if (argc >= 3 && strcmp(argv[1], "sync_locale_mobile") == 0) {
        // Runs under UID 501 (mobile persona) so kCFPreferencesCurrentUser targets mobile's cfprefsd
        char arg_cp[256] = {0};
        snprintf(arg_cp, sizeof(arg_cp), "%s", argv[2]);
        char *parts[5] = {NULL, NULL, NULL, NULL, NULL};
        int idx = 0;
        char *cur = arg_cp;
        while (idx < 5 && cur) {
            parts[idx++] = cur;
            char *bar = strchr(cur, '|');
            if (!bar) break;
            *bar = '\0';
            cur = bar + 1;
        }
        const char *locale = (parts[0] && parts[0][0]) ? parts[0] : "en_US";
        const char *lang1  = (parts[1] && parts[1][0]) ? parts[1] : "en-US";
        const char *lang2  = (parts[2] && parts[2][0]) ? parts[2] : NULL;
        int set_locale = parts[3] ? atoi(parts[3]) : 1;
        int set_lang   = parts[4] ? atoi(parts[4]) : 1;

        void *cf = dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", RTLD_NOW);
        if (cf && init_foundation_objc()) {
            void (*p_CFPrefSet)(fg_id, fg_id, fg_id, fg_id, fg_id) =
                (void (*)(fg_id, fg_id, fg_id, fg_id, fg_id))dlsym(cf, "CFPreferencesSetValue");
            unsigned char (*p_CFPrefSync)(fg_id, fg_id, fg_id) =
                (unsigned char (*)(fg_id, fg_id, fg_id))dlsym(cf, "CFPreferencesSynchronize");
            fg_id *p_anyApp = (fg_id *)dlsym(cf, "kCFPreferencesAnyApplication");
            fg_id *p_curUsr = (fg_id *)dlsym(cf, "kCFPreferencesCurrentUser");
            fg_id *p_anyHost = (fg_id *)dlsym(cf, "kCFPreferencesAnyHost");

            if (p_CFPrefSet && p_CFPrefSync && p_anyApp && p_curUsr && p_anyHost) {
                void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
                if (set_locale) {
                    fg_id kLoc = fg_nsstr("AppleLocale");
                    fg_id vLoc = fg_nsstr(locale);
                    if (kLoc && vLoc) p_CFPrefSet(kLoc, vLoc, *p_anyApp, *p_curUsr, *p_anyHost);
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
                        fg_id kLangs = fg_nsstr("AppleLanguages");
                        if (kLangs) p_CFPrefSet(kLangs, langs, *p_anyApp, *p_curUsr, *p_anyHost);
                    }
                }
                p_CFPrefSync(*p_anyApp, *p_curUsr, *p_anyHost);
                if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
            }
        }
        printf("{\"status\":\"success\",\"locale\":\"%s\"}\n", locale);
        return 0;
    }

    if (argc >= 3 && strcmp(argv[1], "sync_itunesstored_mobile") == 0) {
        const char *sf_val = argv[2][0] ? argv[2] : "143441-1,29";
        const char *cc_val = (argc >= 4 && argv[3][0]) ? argv[3] : (strncmp(sf_val, "143444", 6) == 0 ? "GB" : "US");
        void *cf = dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", RTLD_NOW);
        if (cf && init_foundation_objc()) {
            void (*p_CFPrefSet)(fg_id, fg_id, fg_id, fg_id, fg_id) =
                (void (*)(fg_id, fg_id, fg_id, fg_id, fg_id))dlsym(cf, "CFPreferencesSetValue");
            unsigned char (*p_CFPrefSync)(fg_id, fg_id, fg_id) =
                (unsigned char (*)(fg_id, fg_id, fg_id))dlsym(cf, "CFPreferencesSynchronize");
            fg_id *p_curUsr = (fg_id *)dlsym(cf, "kCFPreferencesCurrentUser");
            fg_id *p_anyHost = (fg_id *)dlsym(cf, "kCFPreferencesAnyHost");
            if (p_CFPrefSet && p_CFPrefSync && p_curUsr && p_anyHost) {
                void *pool = g_fg_objc.poolPush ? g_fg_objc.poolPush() : NULL;
                fg_id appId = fg_nsstr("com.apple.itunesstored");
                fg_id vSf   = fg_nsstr(sf_val);
                fg_id vCc   = fg_nsstr(cc_val);
                fg_id kAccSf = fg_nsstr("AccountsNotificationPlugin.ActiveStorefrontIdentifier");
                fg_id kRawSf = fg_nsstr("ActiveStorefrontIdentifier");
                fg_id kCc    = fg_nsstr("StorefrontCountryCode");
                if (appId && vSf && kAccSf) {
                    p_CFPrefSet(kAccSf, vSf, appId, *p_curUsr, *p_anyHost);
                }
                if (appId && vSf && kRawSf) {
                    p_CFPrefSet(kRawSf, vSf, appId, *p_curUsr, *p_anyHost);
                }
                if (appId && vCc && kCc) {
                    p_CFPrefSet(kCc, vCc, appId, *p_curUsr, *p_anyHost);
                }
                if (appId) {
                    p_CFPrefSync(appId, *p_curUsr, *p_anyHost);
                }
                if (pool && g_fg_objc.poolPop) g_fg_objc.poolPop(pool);
            }
        }
        printf("{\"status\":\"success\",\"storefront\":\"%s\"}\n", sf_val);
        return 0;
    }

    if (argc >= 2 && strcmp(argv[1], "reset_lsd_mobile") == 0) {
        const char *apps_arg = (argc >= 3) ? argv[2] : "";
        int ok = rrs_xpc_clear_lsd_identifiers_current_persona(apps_arg);
        printf("{\"status\":\"success\",\"xpc\":%d}\n", ok);
        return 0;
    }

    // 1. ELEVATE TO ROOT UID 0 & RESOLVE BUNDLE DIR IMMEDIATELY
    get_delinfo_bundle_dir();

    if (argc >= 2) {
        setuid(0);
        setgid(0);
        if (strcmp(argv[1], "exec_root_cmd") == 0) {
            static char root_resp[16384];
            memset(root_resp, 0, sizeof(root_resp));
            const char *full_c = (argc >= 3) ? argv[2] : "";
            execute_delinfo_command(full_c, root_resp, sizeof(root_resp));
            printf("%s\n", root_resp);
            fflush(stdout);
            return 0;
        } else if (strcmp(argv[1], "clean_keychain") == 0) {
            char buf[1024] = {0};
            const char *p = (argc >= 3) ? argv[2] : "";
            clean_apps_keychain(p, buf, sizeof(buf));
            printf("%s\n", buf);
            return 0;
        } else if (strcmp(argv[1], "restore_keychain") == 0) {
            char buf[1024] = {0};
            const char *p = (argc >= 3) ? argv[2] : "default";
            restore_tiktok_keychain(p, buf, sizeof(buf));
            printf("%s\n", buf);
            return 0;
        } else if (strcmp(argv[1], "wipe_containers") == 0 || strcmp(argv[1], "wipe_app") == 0) {
            char buf[1024] = {0};
            const char *p = (argc >= 3) ? argv[2] : "";
            wipe_containers_cmd(p, buf, sizeof(buf));
            printf("%s\n", buf);
            return 0;
        } else if (strncmp(argv[1], "reset_data", 10) == 0) {
            char buf[4096] = {0};
            const char *p = (argc >= 3) ? argv[2] : "";
            execute_full_reset_data(p, buf, sizeof(buf));
            printf("%s\n", buf);
            return 0;
        } else if (strncmp(argv[1], "generate_fake", 13) == 0) {
            char buf[4096] = {0};
            const char *p = (argc >= 3) ? argv[2] : "";
            execute_generate_and_apply_fake(p, buf, sizeof(buf));
            printf("%s\n", buf);
            return 0;
        } else if (strncmp(argv[1], "save_rrs", 8) == 0) {
            char buf[4096] = {0};
            const char *p = (argc >= 3) ? argv[2] : "";
            char full_cmd[2048];
            snprintf(full_cmd, sizeof(full_cmd), "%s:%s", argv[1], p);
            execute_save_rrs_reset(full_cmd, buf, sizeof(buf));
            printf("%s\n", buf);
            return 0;
        } else if (strncmp(argv[1], "restore_rrs", 11) == 0) {
            char buf[4096] = {0};
            const char *p = (argc >= 3) ? argv[2] : "";
            char full_cmd[2048];
            snprintf(full_cmd, sizeof(full_cmd), "%s:%s", argv[1], p);
            execute_restore_rrs(full_cmd, buf, sizeof(buf));
            printf("%s\n", buf);
            return 0;
        } else if (strcmp(argv[1], "dump_keychain") == 0) {
            char buf[1024] = {0};
            const char *p = (argc >= 3) ? argv[2] : "";
            dump_keychain_to_json(p, "/private/var/mobile/Media/dump_keychain.json", buf, sizeof(buf));
            printf("%s\n", buf);
            return 0;
        } else if (argc >= 3 && (strcmp(argv[1], "inject") == 0 || strcmp(argv[1], "eject") == 0)) {
            char cmd_buf[1024], resp_buf[2048] = {0};
            snprintf(cmd_buf, sizeof(cmd_buf), "%s:%s", argv[1], argv[2]);
            execute_delinfo_command(cmd_buf, resp_buf, sizeof(resp_buf));
            printf("%s\n", resp_buf);
            return 0;
        }
    }

    // 3. START WORKER THREADS (Direct TCP Socket on port 21115 + Fallback AFC file IPC, 2MB stack each)
    pthread_t tid_ipc, tid_tcp;
    pthread_attr_t tattr;
    pthread_attr_init(&tattr);
    pthread_attr_setstacksize(&tattr, 2 * 1024 * 1024);
    pthread_attr_setdetachstate(&tattr, PTHREAD_CREATE_DETACHED);
    pthread_create(&tid_ipc, &tattr, ipc_worker, NULL);
    pthread_create(&tid_tcp, &tattr, tcp_server_worker, NULL);
    pthread_attr_destroy(&tattr);

    void *uikit = dlopen("/System/Library/Frameworks/UIKit.framework/UIKit", RTLD_NOW);
    if (uikit) {
        int (*pUIApplicationMain)(int, char**, void*, void*) = dlsym(uikit, "UIApplicationMain");
        if (pUIApplicationMain) {
            return pUIApplicationMain(argc, argv, NULL, NULL);
        }
    }

    while (1) sleep(10);
    return 0;
}
