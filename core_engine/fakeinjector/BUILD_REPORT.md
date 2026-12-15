# FakeInjector Build & Verification Report

## 1. Deliverables Created (Branch: `webkit-fix`)

| Artifact | Path | Purpose |
|---|---|---|
| CLI & arg parser | `core_engine/fakeinjector/main.c` | Manual arg parser (`inject` / `eject`, `--flag value` & `--flag=value`, flexible positional order, `--all` XOR `--path`, exit `0`/`1`/`64`) |
| Bundle & TeamID resolver | `core_engine/fakeinjector/resolve.h`, `resolve.c` | Exact `MCMMetadataIdentifier` match (preserving `#001`), CoreFoundation `Info.plist` parser, `TeamID` from `embedded.mobileprovision` -> Mach-O `CodeDirectory` fallback |
| Minimal Mach-O parser | `core_engine/fakeinjector/macho.h`, `macho.c` | Thin + Fat ARM64 parser: `macho_is_arm64`, `macho_cryptid` (`LC_ENCRYPTION_INFO`/`LC_ENCRYPTION_INFO_64`), `macho_has_rpath` (`LC_RPATH`), `macho_has_dylib`, substrate scan, `CodeDirectory` TeamID extraction |
| Subprocess wrapper | `core_engine/fakeinjector/exec.h`, `exec.c` | `posix_spawn` wrapper (`run_tool`, `run_tool_stdout`) with persona 99 + `POSIX_SPAWN_SETPGROUP` + non-blocking `poll()` pipe drain, `_NSGetExecutablePath()` dirname resolution |
| Manifest manager | `core_engine/fakeinjector/manifest.h`, `manifest.c` | `<App>.app/.fakeinjector.manifest` (`type=...	name=...	path=...	timestamp=...`) |
| Inject pipeline + rollback | `core_engine/fakeinjector/inject.h`, `inject.c` | Conditional `CydiaSubstrate.framework` deployment, FairPlay `cryptid != 0` fallback scan (`cryptid < 0` error guard + `exclude_name` self-patch guard), `.troll-fools.bak` preservation, `install_name_tool` + `insert_dylib` + `ldid -e/-S` + `ct -r -i -t`, preexistence-aware rollback |
| Eject pipeline | `core_engine/fakeinjector/eject.h`, `eject.c` | `--all` idempotent guard + restore + manifest/heuristic cleanup; `--path` `optool uninstall` + re-sign + auto-restore when last plugin removed |
| File & logging utils | `core_engine/fakeinjector/util.h`, `util.c` | `mkdtemp`, recursive copy/remove/chown, `[FakeInjector] ` stderr logs, optional `shasum -a 256` logging |
| Build system & docs | `core_engine/fakeinjector/Makefile`, `core_engine/fakeinjector/README.md` | Cross-compile via `IPHONEOS_SDK` / `THEOS_SDK` / `xcrun --sdk iphoneos` |
| CI workflow | `.github/workflows/build_fakeinjector.yml` | Automated macOS ARM64 clean build (`make clean && make`) on `macos-15-intel` |
| Built ARM64 binary | `resources/bin/FakeInjector` | Compiled, `0755`, ad-hoc signed |

## 2. Build & Binary Verification (Verified — round 8: pseudosign before install_name_tool to normalize TrollStore __LINKEDIT)

- **Status:** **round 8: pseudosign before `install_name_tool` to normalize TrollStore `__LINKEDIT`** (fixes M1 Step 7 `install_name_tool` fatal error captured in `/var/mobile/Media/fakeinjector_last.log`)
- **GitHub Actions Run:** `49516863591` (`Build FakeInjector (ARM64 C11)`, commit `748119a`) — **PASS (32s)**
- **Compiler Flags:** `cc -std=c11 -arch arm64 -miphoneos-version-min=14.0 -O2 -Wall -Wextra -Werror -isysroot iPhoneOS18.5.sdk -framework CoreFoundation` (**0 warnings, 0 errors**)
- **Binary Inspection (`lief`):**
  - Path: `resources/bin/FakeInjector`
  - Size: `92,336` bytes
  - SHA-256: `cd351d2653adf68b234dd35035dee4fa4468bb14a32e44388147f60dfbf43b32`
  - Architecture: `CPU_TYPE.ARM64` (`MH_MAGIC_64`, `MH_EXECUTE`)
  - Linked libraries:
    - `/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation`
    - `/usr/lib/libSystem.B.dylib`
  - Verified strings: `"normalize __LINKEDIT"`, `"ldid -e failed"`, `"Step 5: backup"`, `"fakeinjector_last.log"`

### Unified Diff — Round 8 (commit `748119a`)

```diff
diff --git a/core_engine/fakeinjector/inject.c b/core_engine/fakeinjector/inject.c
index 08f9cd5..17709ac 100644
--- a/core_engine/fakeinjector/inject.c
+++ b/core_engine/fakeinjector/inject.c
@@ -15,7 +15,7 @@
 static const char *SUBSTRATE_TARGET_PATH =
     "@executable_path/Frameworks/CydiaSubstrate.framework/CydiaSubstrate";
 
-int fi_resign_macho(const char *target_path, const char *team_id, const char *tmp_dir, int preserve_entitlements) {
+static int fi_ldid_pseudosign(const char *target_path, const char *tmp_dir, int preserve_entitlements) {
     char *out = NULL;
     int rc = 0;
 
@@ -48,34 +48,31 @@ int fi_resign_macho(const char *target_path, const char *team_id, const char *tm
                 return -1;
             }
             free(out);
-            out = NULL;
-        } else {
-            /* Target has no embedded entitlements — ad-hoc sign is acceptable */
-            free(ent_xml);
-            char *sign_argv[] = {"ldid", "-S", (char *)target_path, NULL};
-            rc = run_tool(sign_argv, &out);
-            if (rc != 0) {
-                fi_err("ldid -S failed (rc=%d): %s", rc, out ? out : "");
-                free(out);
-                return -1;
-            }
-            free(out);
-            out = NULL;
-        }
-    } else {
-        char *sign_argv[] = {"ldid", "-S", (char *)target_path, NULL};
-        rc = run_tool(sign_argv, &out);
-        if (rc != 0) {
-            fi_err("ldid -S failed (rc=%d): %s", rc, out ? out : "");
-            free(out);
-            return -1;
+            return 0;
         }
+        /* Target has no embedded entitlements — ad-hoc sign is acceptable */
+        free(ent_xml);
+    }
+
+    char *sign_argv[] = {"ldid", "-S", (char *)target_path, NULL};
+    rc = run_tool(sign_argv, &out);
+    if (rc != 0) {
+        fi_err("ldid -S failed (rc=%d): %s", rc, out ? out : "");
         free(out);
-        out = NULL;
+        return -1;
+    }
+    free(out);
+    return 0;
+}
+
+int fi_resign_macho(const char *target_path, const char *team_id, const char *tmp_dir, int preserve_entitlements) {
+    if (fi_ldid_pseudosign(target_path, tmp_dir, preserve_entitlements) != 0) {
+        return -1;
     }
 
+    char *out = NULL;
     char *ct_argv[] = {"ct", "-r", "-i", (char *)target_path, "-t", (char *)team_id, NULL};
-    rc = run_tool(ct_argv, &out);
+    int rc = run_tool(ct_argv, &out);
     if (rc != 0) {
         fi_err("ct bypass failed (rc=%d): %s", rc, out ? out : "");
         free(out);
@@ -270,8 +267,16 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
     int need_substrate = 0;
     if (macho_list_substrate_dylibs(tmp_plugin_bin, &sub_list, &sub_count) == 0 && sub_count > 0) {
         need_substrate = 1;
+        int did_pseudo = 0;
         for (int i = 0; i < sub_count; i++) {
             if (strcmp(sub_list[i], SUBSTRATE_TARGET_PATH) != 0) {
+                if (!did_pseudo) {
+                    if (fi_ldid_pseudosign(tmp_plugin_bin, tmp_dir, 0) != 0) {
+                        macho_free_string_list(sub_list, sub_count);
+                        goto cleanup;
+                    }
+                    did_pseudo = 1;
+                }
                 char *out = NULL;
                 char *argv[] = {"install_name_tool", "-change", sub_list[i],
                                 (char *)SUBSTRATE_TARGET_PATH, tmp_plugin_bin, NULL};
@@ -414,7 +419,11 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
 
     /* 7. Patch + re-sign target Mach-O */
     if (!macho_has_rpath(target_path, "@executable_path/Frameworks")) {
-        fi_log("Step 7: patch rpath");
+        fi_log("Step 7: patch rpath (pseudosign first to normalize __LINKEDIT)");
+        if (fi_ldid_pseudosign(target_path, tmp_dir, 1) != 0) {
+            goto rollback;
+        }
+        target_modified = 1;
         char *out = NULL;
         char *rargv[] = {"install_name_tool", "-add_rpath", "@executable_path/Frameworks", target_path, NULL};
         int rrc = run_tool(rargv, &out);
@@ -424,7 +433,7 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
             goto rollback;
         }
         free(out);
-        target_modified = 1;
+        fi_log("Step 7: patch rpath done");
     }
 
     if (!macho_has_dylib(target_path, load_name)) {
```

### Unified Diff — Round 7 (commit `1618701`)

```diff
diff --git a/core_engine/fakeinjector/inject.c b/core_engine/fakeinjector/inject.c
index 364f1c1..08f9cd5 100644
--- a/core_engine/fakeinjector/inject.c
+++ b/core_engine/fakeinjector/inject.c
@@ -23,7 +23,12 @@ int fi_resign_macho(const char *target_path, const char *team_id, const char *tm
         char *ent_argv[] = {"ldid", "-e", (char *)target_path, NULL};
         char *ent_xml = NULL;
         int erc = run_tool_stdout(ent_argv, &ent_xml);
-        if (erc == 0 && ent_xml && strstr(ent_xml, "<plist")) {
+        if (erc != 0) {
+            fi_err("ldid -e failed (rc=%d): %s", erc, ent_xml ? ent_xml : "");
+            free(ent_xml);
+            return -1;
+        }
+        if (ent_xml && strstr(ent_xml, "<plist")) {
             char ent_file[1024];
             if (fi_path_join(ent_file, sizeof(ent_file), tmp_dir, "ent.xml") != 0 ||
                 fi_write_all(ent_file, ent_xml, strlen(ent_xml), 0600) != 0) {
@@ -45,6 +50,7 @@ int fi_resign_macho(const char *target_path, const char *team_id, const char *tm
             free(out);
             out = NULL;
         } else {
+            /* Target has no embedded entitlements — ad-hoc sign is acceptable */
             free(ent_xml);
             char *sign_argv[] = {"ldid", "-S", (char *)target_path, NULL};
             rc = run_tool(sign_argv, &out);
```
- **Root-cause note on M1 truncated `[FakeInjector]` output:**
  - `core_engine/loader_universal.c:1533` formats `log_out` with `%.240s` (`"Inject failed (rc=%d): %.240s"`), which truncated the stderr output right after the second `[FakeInjector]` prefix!
  - In round 6, `util.c` adds `fflush(stderr)` AND mirrors every `fi_log`/`fi_err` line to `/var/mobile/Media/fakeinjector_last.log` so the complete untruncated failure message can be read directly via Filza WebDAV.

### `util.c` Review Extracts (`fi_log`, `fi_err`, `fi_mkdir_p`, `fi_copy_recursive`)

- `fi_mkdir_p` **already handles `EEXIST`** (`if (mkdir(tmp, mode) != 0 && errno != EEXIST) return -1;`).
- `fi_copy_recursive` **already handles symlinks** (`S_ISLNK` via `readlink` + `symlink`).
- `fi_log` & `fi_err` now call `fflush(stderr)` and append to `/var/mobile/Media/fakeinjector_last.log`:

```c
static void fi_log_file_append(const char *msg) {
    FILE *f = fopen("/var/mobile/Media/fakeinjector_last.log", "a");
    if (f) {
        fprintf(f, "[FakeInjector] %s\n", msg);
        fclose(f);
    }
}

void fi_log(const char *fmt, ...) {
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    fprintf(stderr, "[FakeInjector] %s\n", buf);
    fflush(stderr);
    fi_log_file_append(buf);
}

void fi_err(const char *fmt, ...) {
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    fprintf(stderr, "[FakeInjector] %s\n", buf);
    fflush(stderr);
    fi_log_file_append(buf);
}

int fi_mkdir_p(const char *path, mode_t mode) {
    if (!path || !path[0]) return -1;
    char tmp[1024];
    if (strlen(path) >= sizeof(tmp)) return -1;
    strcpy(tmp, path);
    for (char *p = tmp + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            if (mkdir(tmp, mode) != 0 && errno != EEXIST) return -1;
            *p = '/';
        }
    }
    if (mkdir(tmp, mode) != 0 && errno != EEXIST) return -1;
    return 0;
}

int fi_copy_recursive(const char *src, const char *dst) {
    struct stat st;
    if (lstat(src, &st) != 0) return -1;

    if (S_ISLNK(st.st_mode)) {
        char link_tgt[1024];
        ssize_t len = readlink(src, link_tgt, sizeof(link_tgt) - 1);
        if (len < 0) return -1;
        link_tgt[len] = '\0';
        unlink(dst);
        return symlink(link_tgt, dst);
    }

    if (!S_ISDIR(st.st_mode)) {
        return fi_copy_file(src, dst, st.st_mode & 0777);
    }

    if (fi_mkdir_p(dst, st.st_mode & 0777) != 0) return -1;
    DIR *d = opendir(src);
    if (!d) return -1;

    int rc = 0;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        char s_sub[1024], d_sub[1024];
        if (fi_path_join(s_sub, sizeof(s_sub), src, de->d_name) != 0 ||
            fi_path_join(d_sub, sizeof(d_sub), dst, de->d_name) != 0) {
            rc = -1;
            break;
        }
        if (fi_copy_recursive(s_sub, d_sub) != 0) {
            rc = -1;
            break;
        }
    }
    closedir(d);
    return rc;
}
```

### Unified Diff — Round 6 (commit `ed52938`)

```diff
diff --git a/core_engine/fakeinjector/inject.c b/core_engine/fakeinjector/inject.c
index 9839494..364f1c1 100644
--- a/core_engine/fakeinjector/inject.c
+++ b/core_engine/fakeinjector/inject.c
@@ -327,6 +327,7 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
 
     /* 5. Backup (preserve existing .troll-fools.bak on 2nd+ inject) */
     snprintf(backup_path, sizeof(backup_path), "%s.troll-fools.bak", target_path);
+    fi_log("Step 5: backup %s", backup_path);
     if (!fi_path_exists(backup_path)) {
         fi_log_sha256_optional("target_before", target_path);
         char *out = NULL;
@@ -340,19 +341,27 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
         free(out);
         backup_created_here = 1;
     }
+    fi_log("Step 5: backup done");
 
     /* 6. Deploy into <App>.app/Frameworks/ */
     char fw_dir[1024];
-    if (fi_path_join(fw_dir, sizeof(fw_dir), app.app_dir, "Frameworks") != 0 ||
-        fi_mkdir_p(fw_dir, 0755) != 0) {
+    if (fi_path_join(fw_dir, sizeof(fw_dir), app.app_dir, "Frameworks") != 0) {
+        fi_err("path too long: fw_dir");
+        goto rollback;
+    }
+    fi_log("Step 6: mkdir %s", fw_dir);
+    if (fi_mkdir_p(fw_dir, 0755) != 0) {
         fi_err("Failed to create Frameworks directory");
         goto rollback;
     }
+    fi_log("Step 6: mkdir done");
     fi_chown_recursive(fw_dir, 33, 33);
 
     if (fi_path_join(deployed_plugin_path, sizeof(deployed_plugin_path), fw_dir, base_name) != 0) {
+        fi_err("path too long: deployed_plugin_path");
         goto rollback;
     }
+    fi_log("Step 6: copy plugin -> %s", deployed_plugin_path);
     plugin_preexisted = fi_path_exists(deployed_plugin_path);
     if (plugin_preexisted) {
         fi_remove_recursive(deployed_plugin_path);
@@ -361,6 +370,7 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
         fi_err("Failed to deploy plugin to %s", deployed_plugin_path);
         goto rollback;
     }
+    fi_log("Step 6: copy plugin done");
     deployed_plugin = 1;
     fi_chown_recursive(deployed_plugin_path, 33, 33);
     if (is_dylib) {
@@ -375,8 +385,10 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
 
     if (need_substrate) {
         if (fi_path_join(deployed_substrate_path, sizeof(deployed_substrate_path), fw_dir, "CydiaSubstrate.framework") != 0) {
+            fi_err("path too long: deployed_substrate_path");
             goto rollback;
         }
+        fi_log("Step 6: copy substrate -> %s", deployed_substrate_path);
         substrate_preexisted = fi_path_exists(deployed_substrate_path);
         if (substrate_preexisted) {
             fi_remove_recursive(deployed_substrate_path);
@@ -385,6 +397,7 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
             fi_err("Failed to deploy CydiaSubstrate.framework");
             goto rollback;
         }
+        fi_log("Step 6: copy substrate done");
         deployed_substrate = 1;
         fi_chown_recursive(deployed_substrate_path, 33, 33);
         char sbin[1024];
@@ -395,6 +408,7 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
 
     /* 7. Patch + re-sign target Mach-O */
     if (!macho_has_rpath(target_path, "@executable_path/Frameworks")) {
+        fi_log("Step 7: patch rpath");
         char *out = NULL;
         char *rargv[] = {"install_name_tool", "-add_rpath", "@executable_path/Frameworks", target_path, NULL};
         int rrc = run_tool(rargv, &out);
@@ -408,6 +422,7 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
     }
 
     if (!macho_has_dylib(target_path, load_name)) {
+        fi_log("Step 7: insert_dylib %s", load_name);
         char *out = NULL;
         char *iargv_strong[] = {"insert_dylib", load_name, target_path,
                                 "--inplace", "--overwrite", "--no-strip-codesig", "--all-yes", NULL};
@@ -420,16 +435,20 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
             goto rollback;
         }
         free(out);
+        fi_log("Step 7: insert_dylib done");
         target_modified = 1;
     }
 
+    fi_log("Step 7: resign target");
     if (fi_resign_macho(target_path, app.team_id, tmp_dir, 1) != 0) {
         goto rollback;
     }
+    fi_log("Step 7: resign done");
     chown(target_path, 33, 33);
     chmod(target_path, 0755);
 
     /* 8. Record in manifest */
+    fi_log("Step 8: manifest");
     manifest_append_or_update(app.app_dir, is_fw ? "framework" : "dylib", base_name, load_name);
     fi_log("Injected %s into %s (%s)", base_name, bundle_id, load_name);
     ret = 0;
diff --git a/core_engine/fakeinjector/util.c b/core_engine/fakeinjector/util.c
index 6b887af..b6c1f64 100644
--- a/core_engine/fakeinjector/util.c
+++ b/core_engine/fakeinjector/util.c
@@ -12,22 +12,34 @@
 #include <sys/stat.h>
 #include <unistd.h>
 
+static void fi_log_file_append(const char *msg) {
+    FILE *f = fopen("/var/mobile/Media/fakeinjector_last.log", "a");
+    if (f) {
+        fprintf(f, "[FakeInjector] %s\n", msg);
+        fclose(f);
+    }
+}
+
 void fi_log(const char *fmt, ...) {
+    char buf[1024];
     va_list ap;
-    fprintf(stderr, "[FakeInjector] ");
     va_start(ap, fmt);
-    vfprintf(stderr, fmt, ap);
+    vsnprintf(buf, sizeof(buf), fmt, ap);
     va_end(ap);
-    fputc('\n', stderr);
+    fprintf(stderr, "[FakeInjector] %s\n", buf);
+    fflush(stderr);
+    fi_log_file_append(buf);
 }
 
 void fi_err(const char *fmt, ...) {
+    char buf[1024];
     va_list ap;
-    fprintf(stderr, "[FakeInjector] ");
     va_start(ap, fmt);
-    vfprintf(stderr, fmt, ap);
+    vsnprintf(buf, sizeof(buf), fmt, ap);
     va_end(ap);
-    fputc('\n', stderr);
+    fprintf(stderr, "[FakeInjector] %s\n", buf);
+    fflush(stderr);
+    fi_log_file_append(buf);
 }
```

## 2.0.0 Unified Diff — Round 5 (commit `0922826`)

```diff
diff --git a/core_engine/fakeinjector/eject.c b/core_engine/fakeinjector/eject.c
index 6e2976c..49d291d 100644
--- a/core_engine/fakeinjector/eject.c
+++ b/core_engine/fakeinjector/eject.c
@@ -153,14 +153,54 @@ int fi_cmd_eject_all(const char *bundle_id) {
     }
 
     if (has_manifest && bcount == 0) {
-        /* Check if any target Mach-O still has @rpath/ dylib load commands.
-           If none, target is already clean (e.g. eject --path just uninstalled
-           the last plugin), so proceed with cleanup only. */
+        /* Scan BOTH main executable AND Frameworks/ for any @rpath/ load command.
+           If any remain, we cannot safely restore target -> abort.
+           If none remain (e.g. eject --path just uninstalled the last plugin),
+           target is clean -> fall through to cleanup. */
+        int any_rpath = 0;
         char **rp = NULL;
         int rpn = 0;
         macho_list_rpath_dylibs(app.executable_path, &rp, &rpn);
         macho_free_string_list(rp, rpn);
-        if (rpn > 0) {
+        if (rpn > 0) any_rpath = 1;
+
+        if (!any_rpath) {
+            char fw_dir_scan[1024];
+            if (fi_path_join(fw_dir_scan, sizeof(fw_dir_scan), app.app_dir, "Frameworks") == 0) {
+                DIR *d = opendir(fw_dir_scan);
+                if (d) {
+                    struct dirent *de;
+                    while ((de = readdir(d)) != NULL) {
+                        if (de->d_name[0] == '.') continue;
+                        char ep[1024], bp[1024];
+                        if (fi_path_join(ep, sizeof(ep), fw_dir_scan, de->d_name) != 0) continue;
+                        int have_bin = 0;
+                        if (fi_has_suffix_ci(de->d_name, ".framework") && fi_is_dir(ep)) {
+                            char ip[1024], en[256] = {0};
+                            if (fi_path_join(ip, sizeof(ip), ep, "Info.plist") == 0 &&
+                                fi_plist_read_string(ip, "CFBundleExecutable", en, sizeof(en)) == 0 &&
+                                en[0] != '\0' &&
+                                fi_path_join(bp, sizeof(bp), ep, en) == 0 && fi_path_exists(bp)) {
+                                have_bin = 1;
+                            }
+                        } else if (fi_has_suffix_ci(de->d_name, ".dylib") && !fi_is_dir(ep)) {
+                            snprintf(bp, sizeof(bp), "%s", ep);
+                            have_bin = 1;
+                        }
+                        if (have_bin && macho_is_arm64(bp)) {
+                            char **rp2 = NULL;
+                            int rpn2 = 0;
+                            macho_list_rpath_dylibs(bp, &rp2, &rpn2);
+                            macho_free_string_list(rp2, rpn2);
+                            if (rpn2 > 0) { any_rpath = 1; break; }
+                        }
+                    }
+                    closedir(d);
+                }
+            }
+        }
+
+        if (any_rpath) {
             fi_err("Manifest present but no .troll-fools.bak found — cannot restore "
                    "target Mach-O safely. Aborting eject to avoid bricking %s.", bundle_id);
             free(entries);
```

## 2.0.1 Unified Diff — Round 4 (commit `11f3f97`)

```diff
diff --git a/core_engine/fakeinjector/eject.c b/core_engine/fakeinjector/eject.c
index 9809bdf..6e2976c 100644
--- a/core_engine/fakeinjector/eject.c
+++ b/core_engine/fakeinjector/eject.c
@@ -153,12 +153,22 @@ int fi_cmd_eject_all(const char *bundle_id) {
     }
 
     if (has_manifest && bcount == 0) {
-        fi_err("Manifest present but no .troll-fools.bak found — cannot restore "
-               "target Mach-O safely. Aborting eject to avoid bricking %s.", bundle_id);
-        free(entries);
-        free(backups);
-        macho_free_string_list(heuristic_plugins, hcount);
-        return 1;
+        /* Check if any target Mach-O still has @rpath/ dylib load commands.
+           If none, target is already clean (e.g. eject --path just uninstalled
+           the last plugin), so proceed with cleanup only. */
+        char **rp = NULL;
+        int rpn = 0;
+        macho_list_rpath_dylibs(app.executable_path, &rp, &rpn);
+        macho_free_string_list(rp, rpn);
+        if (rpn > 0) {
+            fi_err("Manifest present but no .troll-fools.bak found — cannot restore "
+                   "target Mach-O safely. Aborting eject to avoid bricking %s.", bundle_id);
+            free(entries);
+            free(backups);
+            macho_free_string_list(heuristic_plugins, hcount);
+            return 1;
+        }
+        /* Target is clean — fall through to cleanup */
     }
 
     /* 1. Restore all .troll-fools.bak files */
```

## 2.0 Unified Diff — Round 3 (commit `53ca09a`)

```diff
diff --git a/core_engine/fakeinjector/eject.c b/core_engine/fakeinjector/eject.c
index 291b8fc..9809bdf 100644
--- a/core_engine/fakeinjector/eject.c
+++ b/core_engine/fakeinjector/eject.c
@@ -152,6 +152,15 @@ int fi_cmd_eject_all(const char *bundle_id) {
         }
     }
 
+    if (has_manifest && bcount == 0) {
+        fi_err("Manifest present but no .troll-fools.bak found — cannot restore "
+               "target Mach-O safely. Aborting eject to avoid bricking %s.", bundle_id);
+        free(entries);
+        free(backups);
+        macho_free_string_list(heuristic_plugins, hcount);
+        return 1;
+    }
+
     /* 1. Restore all .troll-fools.bak files */
     for (int i = 0; i < bcount; i++) {
         char *out = NULL;
```

## 2.1 Unified Diff — Round 2 (commit `5cf5bb8`)

```diff
diff --git a/core_engine/fakeinjector/README.md b/core_engine/fakeinjector/README.md
index 074bce0..aac3360 100644
--- a/core_engine/fakeinjector/README.md
+++ b/core_engine/fakeinjector/README.md
@@ -56,3 +56,13 @@ FakeInjector eject  <bundle_id> --path <dylib_or_framework>
 | `CydiaSubstrate.framework` | Always deployed on every inject | Deployed **only** when plugin actually links Substrate/Substitute/ElleKit |
 | Plugin tracking | Heuristic Mach-O scan | Explicit `.fakeinjector.manifest` (with `@rpath/` diff fallback for legacy apps) |
 | Scope | 7 subcommands (`list`, `view`, `update`, ...) | Focused 2 subcommands (`inject`, `eject`) matching `loader_universal.c` |
+
+## Known Limitations
+
+- **Inject over existing plugin + mid-flight failure:** if a plugin with the
+  same basename already exists in `Frameworks/` and inject fails after
+  deployment, rollback removes the new copy without restoring the previous
+  one. Re-inject to recover. (Catch 10, accepted risk — rare scenario.)
+- **Backups in `PlugIns/` / `Watch/`:** `collect_backups_in_dir` recurses only
+  into `Frameworks/` and `*.framework`. Apps with `.troll-fools.bak` inside
+  `PlugIns/` or `Watch/` are not handled by `eject --all`.
diff --git a/core_engine/fakeinjector/eject.c b/core_engine/fakeinjector/eject.c
index ed70e64..291b8fc 100644
--- a/core_engine/fakeinjector/eject.c
+++ b/core_engine/fakeinjector/eject.c
@@ -111,22 +111,6 @@ int fi_cmd_eject_all(const char *bundle_id) {
         return 1;
     }
 
-    /* Idempotent guard: nothing to eject */
-    {
-        BackupPair *probe = NULL;
-        int pcount = 0;
-        collect_backups_in_dir(app.app_dir, &probe, &pcount, 0);
-        free(probe);
-        ManifestEntry *ment = NULL;
-        int mcount_probe = 0;
-        int has_m = (manifest_load(app.app_dir, &ment, &mcount_probe) == 0);
-        free(ment);
-        if (pcount == 0 && !has_m) {
-            fi_log("Nothing to eject for %s (idempotent)", bundle_id);
-            return 0;
-        }
-    }
-
     char fw_dir[1024];
     fi_path_join(fw_dir, sizeof(fw_dir), app.app_dir, "Frameworks");
 
diff --git a/core_engine/fakeinjector/exec.c b/core_engine/fakeinjector/exec.c
index 2feb512..67964e9 100644
--- a/core_engine/fakeinjector/exec.c
+++ b/core_engine/fakeinjector/exec.c
@@ -5,12 +5,14 @@
 #include <fcntl.h>
 #include <mach-o/dyld.h>
 #include <poll.h>
+#include <signal.h>
 #include <spawn.h>
 #include <stdint.h>
 #include <stdio.h>
 #include <stdlib.h>
 #include <string.h>
 #include <sys/wait.h>
+#include <time.h>
 #include <unistd.h>
 
 extern char **environ;
@@ -150,6 +152,7 @@ static int run_tool_internal(char *const argv[], char **out_buf, int merge_stder
     char *buf = malloc(cap);
     int child_done = 0;
     int status = 0;
+    time_t deadline = time(NULL) + 60;
     while (!child_done) {
         if (buf) {
             ssize_t rd;
@@ -165,6 +168,14 @@ static int run_tool_internal(char *const argv[], char **out_buf, int merge_stder
                 }
             }
         }
+        if (time(NULL) > deadline) {
+            fi_err("Tool %s timed out after 60s", argv[0]);
+            kill(pid, SIGKILL);
+            waitpid(pid, &status, 0);
+            free(buf);
+            close(pipe_fd[0]);
+            return 124;
+        }
         pid_t wr = waitpid(pid, &status, WNOHANG);
         if (wr == pid) {
             if (buf) {
```

## 3. Unified Diff of 6 Review Catches (round 1, commit `38cf0be`; catch 4 reverted in round 2)

> Note: catch 4 (eject.c idempotent guard) was reverted in round 2 (commit `5cf5bb8`).
> The diff below shows the round 1 state for historical reference.

```diff
diff --git a/core_engine/fakeinjector/eject.c b/core_engine/fakeinjector/eject.c
index 291b8fc..ed70e64 100644
--- a/core_engine/fakeinjector/eject.c
+++ b/core_engine/fakeinjector/eject.c
@@ -111,6 +111,22 @@ int fi_cmd_eject_all(const char *bundle_id) {
         return 1;
     }
 
+    /* Idempotent guard: nothing to eject */
+    {
+        BackupPair *probe = NULL;
+        int pcount = 0;
+        collect_backups_in_dir(app.app_dir, &probe, &pcount, 0);
+        free(probe);
+        ManifestEntry *ment = NULL;
+        int mcount_probe = 0;
+        int has_m = (manifest_load(app.app_dir, &ment, &mcount_probe) == 0);
+        free(ment);
+        if (pcount == 0 && !has_m) {
+            fi_log("Nothing to eject for %s (idempotent)", bundle_id);
+            return 0;
+        }
+    }
+
     char fw_dir[1024];
     fi_path_join(fw_dir, sizeof(fw_dir), app.app_dir, "Frameworks");
 
diff --git a/core_engine/fakeinjector/exec.c b/core_engine/fakeinjector/exec.c
index 40d34e8..2feb512 100644
--- a/core_engine/fakeinjector/exec.c
+++ b/core_engine/fakeinjector/exec.c
@@ -4,7 +4,9 @@
 #include <errno.h>
 #include <fcntl.h>
 #include <mach-o/dyld.h>
+#include <poll.h>
 #include <spawn.h>
+#include <stdint.h>
 #include <stdio.h>
 #include <stdlib.h>
 #include <string.h>
@@ -116,13 +118,22 @@ static int run_tool_internal(char *const argv[], char **out_buf, int merge_stder
     posix_spawn_file_actions_addclose(&actions, pipe_fd[0]);
     posix_spawn_file_actions_addclose(&actions, pipe_fd[1]);
 
+    posix_spawnattr_t attr;
+    posix_spawnattr_init(&attr);
+#ifdef __APPLE__
+    extern int posix_spawnattr_set_persona_np(posix_spawnattr_t *, int, uint32_t);
+    posix_spawnattr_set_persona_np(&attr, 99, 1);
+#endif
+    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP);
+
     pid_t pid = 0;
     int sret;
     if (has_abs) {
-        sret = posix_spawn(&pid, tool_path, &actions, NULL, argv, environ);
+        sret = posix_spawn(&pid, tool_path, &actions, &attr, argv, environ);
     } else {
-        sret = posix_spawnp(&pid, argv[0], &actions, NULL, argv, environ);
+        sret = posix_spawnp(&pid, argv[0], &actions, &attr, argv, environ);
     }
+    posix_spawnattr_destroy(&attr);
     posix_spawn_file_actions_destroy(&actions);
     close(pipe_fd[1]);
 
@@ -132,27 +143,55 @@ static int run_tool_internal(char *const argv[], char **out_buf, int merge_stder
         return 127;
     }
 
+    int fl = fcntl(pipe_fd[0], F_GETFL, 0);
+    if (fl >= 0) fcntl(pipe_fd[0], F_SETFL, fl | O_NONBLOCK);
+
     size_t cap = 4096, len = 0;
     char *buf = malloc(cap);
-    if (buf) {
-        ssize_t rd;
-        while ((rd = read(pipe_fd[0], buf + len, cap - len - 1)) > 0) {
-            len += (size_t)rd;
-            if (cap - len - 1 < 1024) {
-                size_t ncap = cap * 2;
-                if (ncap > 2 * 1024 * 1024) break;
-                char *nb = realloc(buf, ncap);
-                if (!nb) break;
-                buf = nb;
-                cap = ncap;
+    int child_done = 0;
+    int status = 0;
+    while (!child_done) {
+        if (buf) {
+            ssize_t rd;
+            while ((rd = read(pipe_fd[0], buf + len, cap - len - 1)) > 0) {
+                len += (size_t)rd;
+                if (cap - len - 1 < 1024) {
+                    size_t ncap = cap * 2;
+                    if (ncap > 2 * 1024 * 1024) break;
+                    char *nb = realloc(buf, ncap);
+                    if (!nb) break;
+                    buf = nb;
+                    cap = ncap;
+                }
             }
         }
-        buf[len] = '\0';
+        pid_t wr = waitpid(pid, &status, WNOHANG);
+        if (wr == pid) {
+            if (buf) {
+                ssize_t rd;
+                while ((rd = read(pipe_fd[0], buf + len, cap - len - 1)) > 0) {
+                    len += (size_t)rd;
+                    if (cap - len - 1 < 1024) {
+                        size_t ncap = cap * 2;
+                        if (ncap > 2 * 1024 * 1024) break;
+                        char *nb = realloc(buf, ncap);
+                        if (!nb) break;
+                        buf = nb;
+                        cap = ncap;
+                    }
+                }
+            }
+            child_done = 1;
+        } else if (wr < 0 && errno != EINTR) {
+            child_done = 1;
+        } else {
+            struct pollfd pfd = { .fd = pipe_fd[0], .events = POLLIN };
+            poll(&pfd, 1, 50);
+        }
     }
+    if (buf) buf[len] = '\0';
     close(pipe_fd[0]);
 
-    int status = 0;
-    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
     int exit_code = WIFEXITED(status) ? WEXITSTATUS(status)
                   : (WIFSIGNALED(status) ? (128 + WTERMSIG(status)) : 1);
 
diff --git a/core_engine/fakeinjector/inject.c b/core_engine/fakeinjector/inject.c
index 5809db5..9839494 100644
--- a/core_engine/fakeinjector/inject.c
+++ b/core_engine/fakeinjector/inject.c
@@ -98,8 +98,15 @@ static int cmp_cand(const void *a, const void *b) {
     return strcmp(ca->sort_name, cb->sort_name);
 }
 
-static int select_target_macho(const AppBundleInfo *app, char *out_target, size_t out_sz, int *out_cryptid) {
+static int select_target_macho(const AppBundleInfo *app,
+                               const char *exclude_name,
+                               char *out_target, size_t out_sz,
+                               int *out_cryptid) {
     int main_crypt = macho_cryptid(app->executable_path);
+    if (main_crypt < 0) {
+        fi_err("Cannot read Mach-O header: %s", app->executable_path);
+        return -1;
+    }
     if (main_crypt == 0) {
         snprintf(out_target, out_sz, "%s", app->executable_path);
         *out_cryptid = 0;
@@ -126,6 +133,7 @@ static int select_target_macho(const AppBundleInfo *app, char *out_target, size_
     while ((de = readdir(d)) != NULL) {
         if (de->d_name[0] == '.') continue;
         if (is_ignored_framework_entry(de->d_name)) continue;
+        if (exclude_name && strcasecmp(de->d_name, exclude_name) == 0) continue;
 
         char entry_path[1024], bin_path[1024];
         if (fi_path_join(entry_path, sizeof(entry_path), fw_dir, de->d_name) != 0) continue;
@@ -209,6 +217,8 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
     int backup_created_here = 0;
     int deployed_plugin = 0;
     int deployed_substrate = 0;
+    int plugin_preexisted = 0;
+    int substrate_preexisted = 0;
     char target_path[1024] = {0};
     char backup_path[1060] = {0};
     char deployed_plugin_path[1024] = {0};
@@ -309,7 +319,7 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
 
     /* 4. Select target Mach-O */
     int target_cryptid = -1;
-    if (select_target_macho(&app, target_path, sizeof(target_path), &target_cryptid) != 0) {
+    if (select_target_macho(&app, base_name, target_path, sizeof(target_path), &target_cryptid) != 0) {
         goto cleanup;
     }
     fi_log("Target Mach-O: %s (cryptid=%d, teamID=%s, need_substrate=%d)",
@@ -343,7 +353,8 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
     if (fi_path_join(deployed_plugin_path, sizeof(deployed_plugin_path), fw_dir, base_name) != 0) {
         goto rollback;
     }
-    if (fi_path_exists(deployed_plugin_path)) {
+    plugin_preexisted = fi_path_exists(deployed_plugin_path);
+    if (plugin_preexisted) {
         fi_remove_recursive(deployed_plugin_path);
     }
     if (fi_copy_recursive(tmp_plugin, deployed_plugin_path) != 0) {
@@ -366,7 +377,8 @@ int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak)
         if (fi_path_join(deployed_substrate_path, sizeof(deployed_substrate_path), fw_dir, "CydiaSubstrate.framework") != 0) {
             goto rollback;
         }
-        if (fi_path_exists(deployed_substrate_path)) {
+        substrate_preexisted = fi_path_exists(deployed_substrate_path);
+        if (substrate_preexisted) {
             fi_remove_recursive(deployed_substrate_path);
         }
         if (fi_copy_recursive(tmp_sub_fw, deployed_substrate_path) != 0) {
@@ -429,10 +441,10 @@ rollback:
         char *mv_argv[] = {"mv", "-f", backup_path, target_path, NULL};
         run_tool(mv_argv, NULL);
     }
-    if (deployed_plugin && deployed_plugin_path[0]) {
+    if (deployed_plugin && deployed_plugin_path[0] && !plugin_preexisted) {
         fi_remove_recursive(deployed_plugin_path);
     }
-    if (deployed_substrate && deployed_substrate_path[0] && backup_created_here) {
+    if (deployed_substrate && deployed_substrate_path[0] && !substrate_preexisted) {
         fi_remove_recursive(deployed_substrate_path);
     }
 
diff --git a/core_engine/fakeinjector/macho.c b/core_engine/fakeinjector/macho.c
index 50fe72a..c154e7c 100644
--- a/core_engine/fakeinjector/macho.c
+++ b/core_engine/fakeinjector/macho.c
@@ -168,7 +168,8 @@ int macho_has_rpath(const char *path, const char *rpath) {
             if (noff < lc->cmdsize) {
                 size_t maxlen = lc->cmdsize - noff;
                 const char *str = (const char *)(s + pos + noff);
-                if (strnlen(str, maxlen) == strlen(rpath) && strncmp(str, rpath, maxlen) == 0) {
+                size_t slen = strnlen(str, maxlen);
+                if (slen == strlen(rpath) && memcmp(str, rpath, slen) == 0) {
                     found = 1;
                     break;
                 }
@@ -206,7 +207,8 @@ int macho_has_dylib(const char *path, const char *load_name) {
             if (noff < lc->cmdsize) {
                 size_t maxlen = lc->cmdsize - noff;
                 const char *str = (const char *)(s + pos + noff);
-                if (strnlen(str, maxlen) == strlen(load_name) && strncmp(str, load_name, maxlen) == 0) {
+                size_t slen = strnlen(str, maxlen);
+                if (slen == strlen(load_name) && memcmp(str, load_name, slen) == 0) {
                     found = 1;
                     break;
                 }
```

## 4. Ready-to-Apply Swap Patch for `core_engine/loader_universal.c` (NOT applied yet)

Per constraints, `core_engine/loader_universal.c` was **not** modified in this step. When ready after on-device testing, swap `XoaInfocmd` -> `FakeInjector` at lines 1473, 1481, 1504, 1553, 1556, 1560:

```diff
- snprintf(tool_path, sizeof(tool_path), "%s/bin/XoaInfocmd", g_app_dir);
+ snprintf(tool_path, sizeof(tool_path), "%s/bin/FakeInjector", g_app_dir);
```
and change `run_tool_spawn("XoaInfocmd", ...)` -> `run_tool_spawn("FakeInjector", ...)`.

## 5. Verification Status & Remaining Live Device Checks

- **Verified:** Static compilation (`-Wall -Wextra -Werror`, 0 warnings, 0 errors), ARM64 Mach-O structure, dependency purity (`CoreFoundation` + `libSystem` only), ad-hoc `LC_CODE_SIGNATURE`, round 1 catches (2/3/5/6; catch 4 reverted), round 2 (catch 8 timeout), round 3 (catch 13 eject guard), round 4 (catch 15 refined guard), round 5 (catch 17 Frameworks/ scan) all present in compiled binary.
- **Pending on live SE 2 hardware:** On-device execution of Milestones 1–4 (`DeviceProbe`, `TikTok1`, `TikTok v48.2.0`, edge cases) once `resources/bin/FakeInjector` is deployed to the device.
