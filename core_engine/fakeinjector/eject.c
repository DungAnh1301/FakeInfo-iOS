#include "eject.h"
#include "exec.h"
#include "inject.h"
#include "macho.h"
#include "manifest.h"
#include "resolve.h"
#include "util.h"

#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    char target[1024];
    char backup[1060];
} BackupPair;

static void add_backup_pair(BackupPair **list, int *count, const char *target, const char *backup) {
    BackupPair *nl = realloc(*list, (size_t)(*count + 1) * sizeof(BackupPair));
    if (!nl) return;
    *list = nl;
    snprintf(nl[*count].target, sizeof(nl[*count].target), "%s", target);
    snprintf(nl[*count].backup, sizeof(nl[*count].backup), "%s", backup);
    (*count)++;
}

static void collect_backups_in_dir(const char *dir, BackupPair **list, int *count, int depth) {
    if (depth > 2) return;
    DIR *d = opendir(dir);
    if (!d) return;
    struct dirent *de;
    const char *suf = ".troll-fools.bak";
    size_t slen = strlen(suf);

    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        char full[1024];
        if (fi_path_join(full, sizeof(full), dir, de->d_name) != 0) continue;

        if (fi_is_dir(full)) {
            if (strcmp(de->d_name, "Frameworks") == 0 || fi_has_suffix_ci(de->d_name, ".framework")) {
                collect_backups_in_dir(full, list, count, depth + 1);
            }
        } else if (fi_has_suffix_ci(de->d_name, suf)) {
            size_t nlen = strlen(full);
            if (nlen > slen) {
                char orig[1024];
                memcpy(orig, full, nlen - slen);
                orig[nlen - slen] = '\0';
                add_backup_pair(list, count, orig, full);
            }
        }
    }
    closedir(d);
}

static void collect_machos_with_dylib(const char *dir, const char *load_name, char ***list, int *count, int depth) {
    if (depth > 2) return;
    DIR *d = opendir(dir);
    if (!d) return;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        char full[1024];
        if (fi_path_join(full, sizeof(full), dir, de->d_name) != 0) continue;
        if (fi_is_dir(full)) {
            if (strcmp(de->d_name, "Frameworks") == 0 || fi_has_suffix_ci(de->d_name, ".framework")) {
                collect_machos_with_dylib(full, load_name, list, count, depth + 1);
            }
        } else if (!fi_has_suffix_ci(de->d_name, ".troll-fools.bak")) {
            if (macho_is_arm64(full) && macho_has_dylib(full, load_name)) {
                char **nl = realloc(*list, (size_t)(*count + 1) * sizeof(char *));
                if (nl) {
                    *list = nl;
                    nl[*count] = strdup(full);
                    if (nl[*count]) (*count)++;
                }
            }
        }
    }
    closedir(d);
}

static void remove_rpath_entry_from_frameworks(const char *fw_dir, const char *rpath_str) {
    if (strncmp(rpath_str, "@rpath/", 7) != 0) return;
    const char *rel = rpath_str + 7;
    /* If "@rpath/Foo.framework/Foo", delete "Frameworks/Foo.framework"; else "Frameworks/Foo.dylib" */
    char top[256];
    const char *slash = strchr(rel, '/');
    if (slash) {
        size_t len = (size_t)(slash - rel);
        if (len >= sizeof(top)) len = sizeof(top) - 1;
        memcpy(top, rel, len);
        top[len] = '\0';
    } else {
        snprintf(top, sizeof(top), "%s", rel);
    }
    char target[1024];
    if (fi_path_join(target, sizeof(target), fw_dir, top) == 0 && fi_path_exists(target)) {
        fi_log("Removing injected plugin: %s", target);
        fi_remove_recursive(target);
    }
}

int fi_cmd_eject_all(const char *bundle_id) {
    AppBundleInfo app;
    if (fi_resolve_bundle(bundle_id, &app, 0) != 0) {
        return 1;
    }

    char fw_dir[1024];
    fi_path_join(fw_dir, sizeof(fw_dir), app.app_dir, "Frameworks");

    BackupPair *backups = NULL;
    int bcount = 0;
    collect_backups_in_dir(app.app_dir, &backups, &bcount, 0);

    ManifestEntry *entries = NULL;
    int mcount = 0;
    int has_manifest = (manifest_load(app.app_dir, &entries, &mcount) == 0);

    /* If no manifest (e.g. previously injected by XoaInfocmd), snapshot @rpath/ diffs BEFORE restoring backups */
    char **heuristic_plugins = NULL;
    int hcount = 0;
    if (!has_manifest && bcount > 0) {
        for (int i = 0; i < bcount; i++) {
            char **cur_rp = NULL, **orig_rp = NULL;
            int cur_n = 0, orig_n = 0;
            macho_list_rpath_dylibs(backups[i].target, &cur_rp, &cur_n);
            macho_list_rpath_dylibs(backups[i].backup, &orig_rp, &orig_n);
            for (int c = 0; c < cur_n; c++) {
                int in_orig = 0;
                for (int o = 0; o < orig_n; o++) {
                    if (strcmp(cur_rp[c], orig_rp[o]) == 0) {
                        in_orig = 1;
                        break;
                    }
                }
                if (!in_orig) {
                    char **nl = realloc(heuristic_plugins, (size_t)(hcount + 1) * sizeof(char *));
                    if (nl) {
                        heuristic_plugins = nl;
                        nl[hcount++] = strdup(cur_rp[c]);
                    }
                }
            }
            macho_free_string_list(cur_rp, cur_n);
            macho_free_string_list(orig_rp, orig_n);
        }
    }

    if (has_manifest && bcount == 0) {
        /* Scan BOTH main executable AND Frameworks/ for any @rpath/ load command.
           If any remain, we cannot safely restore target -> abort.
           If none remain (e.g. eject --path just uninstalled the last plugin),
           target is clean -> fall through to cleanup. */
        int any_rpath = 0;
        char **rp = NULL;
        int rpn = 0;
        macho_list_rpath_dylibs(app.executable_path, &rp, &rpn);
        macho_free_string_list(rp, rpn);
        if (rpn > 0) any_rpath = 1;

        if (!any_rpath) {
            char fw_dir_scan[1024];
            if (fi_path_join(fw_dir_scan, sizeof(fw_dir_scan), app.app_dir, "Frameworks") == 0) {
                DIR *d = opendir(fw_dir_scan);
                if (d) {
                    struct dirent *de;
                    while ((de = readdir(d)) != NULL) {
                        if (de->d_name[0] == '.') continue;
                        char ep[1024], bp[1024];
                        if (fi_path_join(ep, sizeof(ep), fw_dir_scan, de->d_name) != 0) continue;
                        int have_bin = 0;
                        if (fi_has_suffix_ci(de->d_name, ".framework") && fi_is_dir(ep)) {
                            char ip[1024], en[256] = {0};
                            if (fi_path_join(ip, sizeof(ip), ep, "Info.plist") == 0 &&
                                fi_plist_read_string(ip, "CFBundleExecutable", en, sizeof(en)) == 0 &&
                                en[0] != '\0' &&
                                fi_path_join(bp, sizeof(bp), ep, en) == 0 && fi_path_exists(bp)) {
                                have_bin = 1;
                            }
                        } else if (fi_has_suffix_ci(de->d_name, ".dylib") && !fi_is_dir(ep)) {
                            snprintf(bp, sizeof(bp), "%s", ep);
                            have_bin = 1;
                        }
                        if (have_bin && macho_is_arm64(bp)) {
                            char **rp2 = NULL;
                            int rpn2 = 0;
                            macho_list_rpath_dylibs(bp, &rp2, &rpn2);
                            macho_free_string_list(rp2, rpn2);
                            if (rpn2 > 0) { any_rpath = 1; break; }
                        }
                    }
                    closedir(d);
                }
            }
        }

        if (any_rpath) {
            fi_err("Manifest present but no .troll-fools.bak found — cannot restore "
                   "target Mach-O safely. Aborting eject to avoid bricking %s.", bundle_id);
            free(entries);
            free(backups);
            macho_free_string_list(heuristic_plugins, hcount);
            return 1;
        }
        /* Target is clean — fall through to cleanup */
    }

    /* 1. Restore all .troll-fools.bak files */
    for (int i = 0; i < bcount; i++) {
        char *out = NULL;
        char *mv_argv[] = {"mv", "-f", backups[i].backup, backups[i].target, NULL};
        int rc = run_tool(mv_argv, &out);
        if (rc != 0) {
            fi_err("Failed to restore %s (rc=%d): %s", backups[i].target, rc, out ? out : "");
            free(out);
            free(backups);
            free(entries);
            macho_free_string_list(heuristic_plugins, hcount);
            return 1;
        }
        free(out);
        fi_log("Restored original Mach-O: %s", backups[i].target);
        fi_log_sha256_optional("target_restored", backups[i].target);
    }
    free(backups);

    /* 2. Remove injected plugins */
    if (has_manifest) {
        for (int i = 0; i < mcount; i++) {
            char p[1024];
            if (fi_path_join(p, sizeof(p), fw_dir, entries[i].name) == 0 && fi_path_exists(p)) {
                fi_log("Removing manifest plugin: %s", p);
                fi_remove_recursive(p);
            }
        }
    } else {
        for (int i = 0; i < hcount; i++) {
            remove_rpath_entry_from_frameworks(fw_dir, heuristic_plugins[i]);
        }
    }
    free(entries);
    macho_free_string_list(heuristic_plugins, hcount);

    /* 3. Remove CydiaSubstrate.framework ONLY when no manifest existed (legacy XoaInfocmd);
          when manifest exists, CydiaSubstrate.framework is removed in Step 2 ONLY if we deployed it,
          preserving any pre-existing CydiaSubstrate.framework bundled by cloned IPAs. */
    if (!has_manifest) {
        char sub_fw[1024];
        if (fi_path_join(sub_fw, sizeof(sub_fw), fw_dir, "CydiaSubstrate.framework") == 0 && fi_path_exists(sub_fw)) {
            fi_log("Removing legacy CydiaSubstrate.framework");
            fi_remove_recursive(sub_fw);
        }
    }

    /* 4. Remove manifest */
    manifest_delete(app.app_dir);

    fi_log("Eject --all completed for %s", bundle_id);
    return 0;
}

int fi_cmd_eject_path(const char *bundle_id, const char *plugin_path) {
    AppBundleInfo app;
    if (fi_resolve_bundle(bundle_id, &app, 1) != 0) {
        return 1;
    }

    const char *base_name = fi_basename_const(plugin_path);
    if (!base_name[0]) {
        fi_err("Invalid plugin path: %s", plugin_path);
        return 1;
    }

    char fw_dir[1024], deployed_path[1024], load_name[512];
    fi_path_join(fw_dir, sizeof(fw_dir), app.app_dir, "Frameworks");
    fi_path_join(deployed_path, sizeof(deployed_path), fw_dir, base_name);

    if (fi_has_suffix_ci(base_name, ".framework")) {
        char ip[1024], exec_name[256] = {0};
        if (fi_path_join(ip, sizeof(ip), deployed_path, "Info.plist") != 0 ||
            fi_plist_read_string(ip, "CFBundleExecutable", exec_name, sizeof(exec_name)) != 0 ||
            exec_name[0] == '\0') {
            size_t stem_len = strlen(base_name) - strlen(".framework");
            if (stem_len >= sizeof(exec_name)) stem_len = sizeof(exec_name) - 1;
            memcpy(exec_name, base_name, stem_len);
            exec_name[stem_len] = '\0';
        }
        snprintf(load_name, sizeof(load_name), "@rpath/%s/%s", base_name, exec_name);
    } else {
        snprintf(load_name, sizeof(load_name), "@rpath/%s", base_name);
    }

    char **targets = NULL;
    int tcount = 0;
    collect_machos_with_dylib(app.app_dir, load_name, &targets, &tcount, 0);

    if (tcount == 0 && !fi_path_exists(deployed_path)) {
        fi_err("Plugin not found in %s: %s", bundle_id, base_name);
        macho_free_string_list(targets, tcount);
        return 1;
    }

    char tmp_dir[128];
    if (fi_mkdtemp(tmp_dir, sizeof(tmp_dir)) != 0) {
        fi_err("Failed to create temporary directory");
        macho_free_string_list(targets, tcount);
        return 1;
    }

    for (int i = 0; i < tcount; i++) {
        char *out = NULL;
        char *oargv[] = {"optool", "uninstall", "-p", load_name, "-t", targets[i], NULL};
        int orc = run_tool(oargv, &out);
        if (orc != 0) {
            fi_err("optool uninstall failed on %s (rc=%d): %s", targets[i], orc, out ? out : "");
            free(out);
            fi_remove_recursive(tmp_dir);
            macho_free_string_list(targets, tcount);
            return 1;
        }
        free(out);

        if (fi_resign_macho(targets[i], app.team_id, tmp_dir, 1) != 0) {
            fi_remove_recursive(tmp_dir);
            macho_free_string_list(targets, tcount);
            return 1;
        }
        chown(targets[i], 33, 33);
        chmod(targets[i], 0755);
    }

    fi_remove_recursive(tmp_dir);
    macho_free_string_list(targets, tcount);

    if (fi_path_exists(deployed_path)) {
        fi_remove_recursive(deployed_path);
    }

    int remaining = -1;
    manifest_remove_by_name(app.app_dir, base_name, &remaining);
    if (remaining == 1) {
        /* If only our own deployed CydiaSubstrate.framework remains in manifest, treat as 0 plugins left */
        ManifestEntry *rem_entries = NULL;
        int rem_count = 0;
        if (manifest_load(app.app_dir, &rem_entries, &rem_count) == 0 &&
            rem_count == 1 && strcmp(rem_entries[0].name, "CydiaSubstrate.framework") == 0) {
            remaining = 0;
        }
        free(rem_entries);
    }
    if (remaining == 0) {
        /* Last plugin removed -> restore original .troll-fools.bak & clean only our manifest entries */
        return fi_cmd_eject_all(bundle_id);
    }

    fi_log("Ejected %s from %s", base_name, bundle_id);
    return 0;
}
