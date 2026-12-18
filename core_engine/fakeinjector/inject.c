#include "inject.h"
#include "exec.h"
#include "macho.h"
#include "manifest.h"
#include "resolve.h"
#include "util.h"

#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

static const char *SUBSTRATE_TARGET_PATH =
    "@executable_path/Frameworks/CydiaSubstrate.framework/CydiaSubstrate";

static int fi_ldid_pseudosign(const char *target_path, const char *tmp_dir, int preserve_entitlements) {
    char *out = NULL;
    int rc = 0;

    if (preserve_entitlements) {
        char *ent_argv[] = {"ldid", "-e", (char *)target_path, NULL};
        char *ent_xml = NULL;
        int erc = run_tool_stdout(ent_argv, &ent_xml);
        if (erc != 0) {
            fi_err("ldid -e failed (rc=%d): %s", erc, ent_xml ? ent_xml : "");
            free(ent_xml);
            return -1;
        }
        if (ent_xml && strstr(ent_xml, "<plist")) {
            char ent_file[1024];
            if (fi_path_join(ent_file, sizeof(ent_file), tmp_dir, "ent.xml") != 0 ||
                fi_write_all(ent_file, ent_xml, strlen(ent_xml), 0600) != 0) {
                free(ent_xml);
                fi_err("Failed to write extracted entitlements for %s", target_path);
                return -1;
            }
            char sflag[1040];
            snprintf(sflag, sizeof(sflag), "-S%s", ent_file);
            char *sign_argv[] = {"ldid", sflag, (char *)target_path, NULL};
            rc = run_tool(sign_argv, &out);
            unlink(ent_file);
            free(ent_xml);
            if (rc != 0) {
                fi_err("ldid -S<ent> failed (rc=%d): %s", rc, out ? out : "");
                free(out);
                return -1;
            }
            free(out);
            return 0;
        }
        /* Target has no embedded entitlements — ad-hoc sign is acceptable */
        free(ent_xml);
    }

    char *sign_argv[] = {"ldid", "-S", (char *)target_path, NULL};
    rc = run_tool(sign_argv, &out);
    if (rc != 0) {
        fi_err("ldid -S failed (rc=%d): %s", rc, out ? out : "");
        free(out);
        return -1;
    }
    free(out);
    return 0;
}

int fi_resign_macho(const char *target_path, const char *team_id, const char *tmp_dir, int preserve_entitlements) {
    if (fi_ldid_pseudosign(target_path, tmp_dir, preserve_entitlements) != 0) {
        return -1;
    }

    char *out = NULL;
    char *ct_argv[] = {"ct", "-r", "-i", (char *)target_path, "-t", (char *)team_id, NULL};
    int rc = run_tool(ct_argv, &out);
    if (rc != 0) {
        fi_err("ct bypass failed (rc=%d): %s", rc, out ? out : "");
        free(out);
        return -1;
    }
    free(out);
    return 0;
}

static int is_ignored_framework_entry(const char *name) {
    return strcasecmp(name, "CydiaSubstrate.framework") == 0 ||
           strcasecmp(name, "CoreDeviceSupport.framework") == 0 ||
           strcasecmp(name, "ellekit.framework") == 0 ||
           strcasecmp(name, "libsubstrate.dylib") == 0 ||
           strcasecmp(name, "libsubstitute.dylib") == 0 ||
           strcasecmp(name, "libellekit.dylib") == 0;
}

static int framework_candidate_priority(const char *name, off_t file_size) {
    /* Exclude giant monolithic core frameworks (> 32 MB, e.g. TikTokCore.framework) */
    if (strcasecmp(name, "TikTokCore.framework") == 0 || file_size > 32 * 1024 * 1024) {
        return -1;
    }
    /* Preferred third-party utility SDK frameworks */
    static const char * const k_preferred[] = {
        "SpotifyLogin.framework",
        "OMSDK_Bytedance1.framework",
        "ffmpeg_dashdec.framework",
        "SCSDKCoreKit.framework",
        "SCSDKCreativeKit.framework"
    };
    for (int i = 0; i < (int)(sizeof(k_preferred) / sizeof(k_preferred[0])); i++) {
        if (strcasecmp(name, k_preferred[i]) == 0) {
            return i; /* 0..4 */
        }
    }
    /* Deprioritize early-boot image/launch observer frameworks (AAAA* / AAWE*) */
    if (strncasecmp(name, "AAAA", 4) == 0 ||
        strncasecmp(name, "AAWE", 4) == 0 ||
        strcasecmp(name, "TTPOrbuService.framework") == 0) {
        return 900;
    }
    /* Standard bundled frameworks */
    return 100;
}

typedef struct {
    int priority;
    char sort_name[256];
    char full_path[1024];
} MachOCand;

static int cmp_cand(const void *a, const void *b) {
    const MachOCand *ca = (const MachOCand *)a;
    const MachOCand *cb = (const MachOCand *)b;
    if (ca->priority != cb->priority) {
        return (ca->priority < cb->priority) ? -1 : 1;
    }
    return strcmp(ca->sort_name, cb->sort_name);
}

static int select_target_macho(const AppBundleInfo *app,
                               const char *exclude_name,
                               char *out_target, size_t out_sz,
                               int *out_cryptid) {
    int main_crypt = macho_cryptid(app->executable_path);
    if (main_crypt < 0) {
        fi_err("Cannot read Mach-O header: %s", app->executable_path);
        return -1;
    }
    if (main_crypt == 0) {
        snprintf(out_target, out_sz, "%s", app->executable_path);
        *out_cryptid = 0;
        return 0;
    }

    fi_log("Main executable is FairPlay-protected (cryptid=%d), scanning Frameworks/", main_crypt);

    char fw_dir[1024];
    if (fi_path_join(fw_dir, sizeof(fw_dir), app->app_dir, "Frameworks") != 0 || !fi_is_dir(fw_dir)) {
        fi_err("No eligible Mach-O found. All executables in the app are protected.");
        return -1;
    }

    DIR *d = opendir(fw_dir);
    if (!d) {
        fi_err("No eligible Mach-O found. All executables in the app are protected.");
        return -1;
    }

    MachOCand *cands = NULL;
    int count = 0;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (de->d_name[0] == '.') continue;
        if (is_ignored_framework_entry(de->d_name)) continue;
        if (exclude_name && strcasecmp(de->d_name, exclude_name) == 0) continue;

        char entry_path[1024], bin_path[1024];
        if (fi_path_join(entry_path, sizeof(entry_path), fw_dir, de->d_name) != 0) continue;

        int have_bin = 0;
        if (fi_has_suffix_ci(de->d_name, ".framework") && fi_is_dir(entry_path)) {
            char ip[1024], exec_name[256] = {0};
            if (fi_path_join(ip, sizeof(ip), entry_path, "Info.plist") == 0 &&
                fi_plist_read_string(ip, "CFBundleExecutable", exec_name, sizeof(exec_name)) == 0 &&
                exec_name[0] != '\0') {
                if (fi_path_join(bin_path, sizeof(bin_path), entry_path, exec_name) == 0 && fi_path_exists(bin_path)) {
                    have_bin = 1;
                }
            }
            if (!have_bin) {
                size_t base_len = strlen(de->d_name) - strlen(".framework");
                char stem[256];
                if (base_len > 0 && base_len < sizeof(stem)) {
                    memcpy(stem, de->d_name, base_len);
                    stem[base_len] = '\0';
                    if (fi_path_join(bin_path, sizeof(bin_path), entry_path, stem) == 0 && fi_path_exists(bin_path)) {
                        have_bin = 1;
                    }
                }
            }
        } else if (fi_has_suffix_ci(de->d_name, ".dylib") && !fi_is_dir(entry_path)) {
            snprintf(bin_path, sizeof(bin_path), "%s", entry_path);
            have_bin = 1;
        }

        if (have_bin && macho_is_arm64(bin_path) && macho_cryptid(bin_path) == 0) {
            struct stat st_bin;
            off_t bin_sz = (stat(bin_path, &st_bin) == 0) ? st_bin.st_size : 0;
            int prio = framework_candidate_priority(de->d_name, bin_sz);
            if (prio < 0) continue;
            MachOCand *nc = realloc(cands, (size_t)(count + 1) * sizeof(MachOCand));
            if (!nc) break;
            cands = nc;
            cands[count].priority = prio;
            snprintf(cands[count].sort_name, sizeof(cands[count].sort_name), "%s", de->d_name);
            snprintf(cands[count].full_path, sizeof(cands[count].full_path), "%s", bin_path);
            count++;
        }
    }
    closedir(d);

    if (count == 0) {
        free(cands);
        fi_err("No eligible Mach-O found. All executables in the app are protected.");
        return -1;
    }

    qsort(cands, (size_t)count, sizeof(MachOCand), cmp_cand);
    snprintf(out_target, out_sz, "%s", cands[0].full_path);
    *out_cryptid = 0;
    free(cands);
    return 0;
}

int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak) {
    if (!fi_path_exists(plugin_path)) {
        fi_err("Plugin not found: %s", plugin_path);
        return 1;
    }

    AppBundleInfo app;
    if (fi_resolve_bundle(bundle_id, &app, 1) != 0) {
        return 1;
    }

    int is_fw = fi_is_dir(plugin_path) && fi_has_suffix_ci(plugin_path, ".framework");
    int is_dylib = !fi_is_dir(plugin_path) && fi_has_suffix_ci(plugin_path, ".dylib");
    if (!is_fw && !is_dylib) {
        fi_err("Unsupported plugin type (expected .dylib or .framework): %s", plugin_path);
        return 1;
    }

    char tmp_dir[128];
    if (fi_mkdtemp(tmp_dir, sizeof(tmp_dir)) != 0) {
        fi_err("Failed to create temporary directory");
        return 1;
    }

    int ret = 1;
    int target_modified = 0;
    int backup_created_here = 0;
    int deployed_plugin = 0;
    int deployed_substrate = 0;
    int plugin_preexisted = 0;
    int substrate_preexisted = 0;
    char target_path[1024] = {0};
    char backup_path[1060] = {0};
    char deployed_plugin_path[1024] = {0};
    char deployed_substrate_path[1024] = {0};

    const char *base_name = fi_basename_const(plugin_path);
    char tmp_plugin[1024], tmp_plugin_bin[1024], load_name[512];
    if (fi_path_join(tmp_plugin, sizeof(tmp_plugin), tmp_dir, base_name) != 0) {
        fi_err("Path too long: %s", base_name);
        goto cleanup;
    }

    /* 1. Copy plugin to tmp */
    if (fi_copy_recursive(plugin_path, tmp_plugin) != 0) {
        fi_err("Failed to copy plugin into tmp: %s", plugin_path);
        goto cleanup;
    }

    if (is_fw) {
        char ip[1024], fw_exec[256] = {0};
        if (fi_path_join(ip, sizeof(ip), tmp_plugin, "Info.plist") != 0 ||
            fi_plist_read_string(ip, "CFBundleExecutable", fw_exec, sizeof(fw_exec)) != 0 ||
            fw_exec[0] == '\0') {
            size_t stem_len = strlen(base_name) - strlen(".framework");
            if (stem_len >= sizeof(fw_exec)) stem_len = sizeof(fw_exec) - 1;
            memcpy(fw_exec, base_name, stem_len);
            fw_exec[stem_len] = '\0';
        }
        if (fi_path_join(tmp_plugin_bin, sizeof(tmp_plugin_bin), tmp_plugin, fw_exec) != 0 ||
            !fi_path_exists(tmp_plugin_bin)) {
            fi_err("Framework binary not found inside %s", tmp_plugin);
            goto cleanup;
        }
        snprintf(load_name, sizeof(load_name), "@rpath/%s/%s", base_name, fw_exec);
    } else {
        snprintf(tmp_plugin_bin, sizeof(tmp_plugin_bin), "%s", tmp_plugin);
        snprintf(load_name, sizeof(load_name), "@rpath/%s", base_name);
    }

    /* 2. Preprocess plugin: check substrate dependencies & rewrite via install_name_tool */
    char **sub_list = NULL;
    int sub_count = 0;
    int need_substrate = 0;
    if (macho_list_substrate_dylibs(tmp_plugin_bin, &sub_list, &sub_count) == 0 && sub_count > 0) {
        need_substrate = 1;
        int did_pseudo = 0;
        for (int i = 0; i < sub_count; i++) {
            if (strcmp(sub_list[i], SUBSTRATE_TARGET_PATH) != 0) {
                if (!did_pseudo) {
                    if (fi_ldid_pseudosign(tmp_plugin_bin, tmp_dir, 0) != 0) {
                        macho_free_string_list(sub_list, sub_count);
                        goto cleanup;
                    }
                    did_pseudo = 1;
                }
                char *out = NULL;
                char *argv[] = {"install_name_tool", "-change", sub_list[i],
                                (char *)SUBSTRATE_TARGET_PATH, tmp_plugin_bin, NULL};
                int rc = run_tool(argv, &out);
                if (rc != 0) {
                    fi_err("install_name_tool -change failed (rc=%d): %s", rc, out ? out : "");
                    free(out);
                    macho_free_string_list(sub_list, sub_count);
                    goto cleanup;
                }
                free(out);
            }
        }
    }
    macho_free_string_list(sub_list, sub_count);

    /* Sign plugin in tmp */
    if (fi_resign_macho(tmp_plugin_bin, app.team_id, tmp_dir, 0) != 0) {
        goto cleanup;
    }

    /* 3. Prepare CydiaSubstrate.framework ONLY if need_substrate == 1 */
    char tmp_sub_fw[1024] = {0};
    if (need_substrate) {
        char zip_path[1024];
        if (fi_find_resource_zip("CydiaSubstrate.framework.zip", zip_path, sizeof(zip_path)) != 0) {
            fi_err("Cannot locate CydiaSubstrate.framework.zip");
            goto cleanup;
        }
        char *out = NULL;
        char *uargv[] = {"unzip", "-o", zip_path, "-d", tmp_dir, NULL};
        int urc = run_tool(uargv, &out);
        if (urc != 0) {
            fi_err("unzip CydiaSubstrate failed (rc=%d): %s", urc, out ? out : "");
            free(out);
            goto cleanup;
        }
        free(out);

        char tmp_sub_bin[1024];
        if (fi_path_join(tmp_sub_fw, sizeof(tmp_sub_fw), tmp_dir, "CydiaSubstrate.framework") != 0 ||
            fi_path_join(tmp_sub_bin, sizeof(tmp_sub_bin), tmp_sub_fw, "CydiaSubstrate") != 0 ||
            !fi_path_exists(tmp_sub_bin)) {
            fi_err("CydiaSubstrate binary missing after unzip");
            goto cleanup;
        }
        if (fi_resign_macho(tmp_sub_bin, app.team_id, tmp_dir, 0) != 0) {
            goto cleanup;
        }
    }

    /* 4. Select target Mach-O */
    int target_cryptid = -1;
    if (select_target_macho(&app, base_name, target_path, sizeof(target_path), &target_cryptid) != 0) {
        goto cleanup;
    }
    fi_log("Target Mach-O: %s (cryptid=%d, teamID=%s, need_substrate=%d)",
           target_path, target_cryptid, app.team_id, need_substrate);

    /* 5. Backup (preserve existing .troll-fools.bak on 2nd+ inject) */
    snprintf(backup_path, sizeof(backup_path), "%s.troll-fools.bak", target_path);
    fi_log("Step 5: backup %s", backup_path);
    if (!fi_path_exists(backup_path)) {
        fi_log_sha256_optional("target_before", target_path);
        char *out = NULL;
        char *cp_argv[] = {"cp", "-rfp", target_path, backup_path, NULL};
        int cprc = run_tool(cp_argv, &out);
        if (cprc != 0) {
            fi_err("Failed to create backup %s (rc=%d): %s", backup_path, cprc, out ? out : "");
            free(out);
            goto cleanup;
        }
        free(out);
        backup_created_here = 1;
    }
    fi_log("Step 5: backup done");

    /* 6. Deploy into <App>.app/Frameworks/ */
    char fw_dir[1024];
    if (fi_path_join(fw_dir, sizeof(fw_dir), app.app_dir, "Frameworks") != 0) {
        fi_err("path too long: fw_dir");
        goto rollback;
    }
    fi_log("Step 6: mkdir %s", fw_dir);
    if (fi_mkdir_p(fw_dir, 0755) != 0) {
        fi_err("Failed to create Frameworks directory");
        goto rollback;
    }
    fi_log("Step 6: mkdir done");
    fi_chown_recursive(fw_dir, 33, 33);

    if (fi_path_join(deployed_plugin_path, sizeof(deployed_plugin_path), fw_dir, base_name) != 0) {
        fi_err("path too long: deployed_plugin_path");
        goto rollback;
    }
    fi_log("Step 6: copy plugin -> %s", deployed_plugin_path);
    plugin_preexisted = fi_path_exists(deployed_plugin_path);
    if (plugin_preexisted) {
        fi_remove_recursive(deployed_plugin_path);
    }
    if (fi_copy_recursive(tmp_plugin, deployed_plugin_path) != 0) {
        fi_err("Failed to deploy plugin to %s", deployed_plugin_path);
        goto rollback;
    }
    fi_log("Step 6: copy plugin done");
    deployed_plugin = 1;
    fi_chown_recursive(deployed_plugin_path, 33, 33);
    if (is_dylib) {
        chmod(deployed_plugin_path, 0755);
    } else {
        char dbin[1024];
        const char *slash = strrchr(tmp_plugin_bin, '/');
        if (slash && fi_path_join(dbin, sizeof(dbin), deployed_plugin_path, slash + 1) == 0) {
            chmod(dbin, 0755);
        }
    }

    if (need_substrate) {
        if (fi_path_join(deployed_substrate_path, sizeof(deployed_substrate_path), fw_dir, "CydiaSubstrate.framework") != 0) {
            fi_err("path too long: deployed_substrate_path");
            goto rollback;
        }
        fi_log("Step 6: copy substrate -> %s", deployed_substrate_path);
        substrate_preexisted = fi_path_exists(deployed_substrate_path);
        if (substrate_preexisted) {
            fi_remove_recursive(deployed_substrate_path);
        }
        if (fi_copy_recursive(tmp_sub_fw, deployed_substrate_path) != 0) {
            fi_err("Failed to deploy CydiaSubstrate.framework");
            goto rollback;
        }
        fi_log("Step 6: copy substrate done");
        deployed_substrate = 1;
        fi_chown_recursive(deployed_substrate_path, 33, 33);
        char sbin[1024];
        if (fi_path_join(sbin, sizeof(sbin), deployed_substrate_path, "CydiaSubstrate") == 0) {
            chmod(sbin, 0755);
        }
    }

    /* 7. Patch + re-sign target Mach-O */
    if (!macho_has_rpath(target_path, "@executable_path/Frameworks")) {
        fi_log("Step 7: patch rpath (pseudosign first to normalize __LINKEDIT)");
        if (fi_ldid_pseudosign(target_path, tmp_dir, 1) != 0) {
            goto rollback;
        }
        target_modified = 1;
        char *out = NULL;
        char *rargv[] = {"install_name_tool", "-add_rpath", "@executable_path/Frameworks", target_path, NULL};
        int rrc = run_tool(rargv, &out);
        if (rrc != 0) {
            fi_err("install_name_tool -add_rpath failed (rc=%d): %s", rrc, out ? out : "");
            free(out);
            goto rollback;
        }
        free(out);
        fi_log("Step 7: patch rpath done");
    }

    if (!macho_has_dylib(target_path, load_name)) {
        fi_log("Step 7: insert_dylib %s", load_name);
        char *out = NULL;
        char *iargv_strong[] = {"insert_dylib", load_name, target_path,
                                "--inplace", "--overwrite", "--no-strip-codesig", "--all-yes", NULL};
        char *iargv_weak[] = {"insert_dylib", load_name, target_path,
                              "--inplace", "--overwrite", "--no-strip-codesig", "--all-yes", "--weak", NULL};
        int irc = run_tool(use_weak ? iargv_weak : iargv_strong, &out);
        if (irc != 0) {
            fi_err("insert_dylib failed (rc=%d): %s", irc, out ? out : "");
            free(out);
            goto rollback;
        }
        free(out);
        fi_log("Step 7: insert_dylib done");
        target_modified = 1;
    }

    fi_log("Step 7: resign target");
    if (fi_resign_macho(target_path, app.team_id, tmp_dir, 1) != 0) {
        goto rollback;
    }
    fi_log("Step 7: resign done");
    chown(target_path, 33, 33);
    chmod(target_path, 0755);

    /* 8. Record in manifest */
    fi_log("Step 8: manifest");
    manifest_append_or_update(app.app_dir, is_fw ? "framework" : "dylib", base_name, load_name);
    if (deployed_substrate && !substrate_preexisted) {
        manifest_append_or_update(app.app_dir, "framework", "CydiaSubstrate.framework", SUBSTRATE_TARGET_PATH);
    }
    fi_log("Injected %s into %s (%s)", base_name, bundle_id, load_name);
    ret = 0;
    goto cleanup;

rollback:
    fi_err("Inject failed, rolling back changes for %s", bundle_id);
    if ((target_modified || backup_created_here) && backup_path[0] && fi_path_exists(backup_path)) {
        char *mv_argv[] = {"mv", "-f", backup_path, target_path, NULL};
        run_tool(mv_argv, NULL);
    }
    if (deployed_plugin && deployed_plugin_path[0] && !plugin_preexisted) {
        fi_remove_recursive(deployed_plugin_path);
    }
    if (deployed_substrate && deployed_substrate_path[0] && !substrate_preexisted) {
        fi_remove_recursive(deployed_substrate_path);
    }

cleanup:
    fi_remove_recursive(tmp_dir);
    return ret;
}
