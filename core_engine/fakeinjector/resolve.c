#include "resolve.h"
#include "macho.h"
#include "util.h"

#include <CoreFoundation/CoreFoundation.h>
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int cf_data_read_string_key(CFDataRef data, const char *key, char *out, size_t out_sz) {
    if (!data || !key || !out || out_sz < 2) return -1;
    CFErrorRef err = NULL;
    CFPropertyListRef plist = CFPropertyListCreateWithData(
        kCFAllocatorDefault, data, kCFPropertyListImmutable, NULL, &err);
    if (err) CFRelease(err);
    if (!plist) return -1;

    int rc = -1;
    if (CFGetTypeID(plist) == CFDictionaryGetTypeID()) {
        CFStringRef cf_key = CFStringCreateWithCString(kCFAllocatorDefault, key, kCFStringEncodingUTF8);
        if (cf_key) {
            CFTypeRef val = CFDictionaryGetValue((CFDictionaryRef)plist, cf_key);
            if (val && CFGetTypeID(val) == CFStringGetTypeID()) {
                if (CFStringGetCString((CFStringRef)val, out, (CFIndex)out_sz, kCFStringEncodingUTF8)) {
                    rc = 0;
                }
            }
            CFRelease(cf_key);
        }
    }
    CFRelease(plist);
    return rc;
}

int fi_plist_read_string(const char *plist_path, const char *key, char *out, size_t out_sz) {
    if (!plist_path || !key || !out || out_sz < 2) return -1;
    out[0] = '\0';

    int fd = open(plist_path, O_RDONLY);
    if (fd < 0) return -1;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 0 || st.st_size > 16 * 1024 * 1024) {
        close(fd);
        return -1;
    }
    size_t sz = (size_t)st.st_size;
    uint8_t *buf = malloc(sz);
    if (!buf) {
        close(fd);
        return -1;
    }
    size_t off = 0;
    while (off < sz) {
        ssize_t rd = read(fd, buf + off, sz - off);
        if (rd <= 0) {
            free(buf);
            close(fd);
            return -1;
        }
        off += (size_t)rd;
    }
    close(fd);

    CFDataRef data = CFDataCreateWithBytesNoCopy(kCFAllocatorDefault, buf, (CFIndex)sz, kCFAllocatorNull);
    int rc = data ? cf_data_read_string_key(data, key, out, out_sz) : -1;
    if (data) CFRelease(data);
    free(buf);
    return rc;
}

static int extract_team_id_from_mobileprovision(const char *app_dir, char *out, size_t out_sz) {
    char mp_path[1024];
    if (fi_path_join(mp_path, sizeof(mp_path), app_dir, "embedded.mobileprovision") != 0) return -1;
    int fd = open(mp_path, O_RDONLY);
    if (fd < 0) return -1;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 0 || st.st_size > 4 * 1024 * 1024) {
        close(fd);
        return -1;
    }
    size_t sz = (size_t)st.st_size;
    char *buf = malloc(sz + 1);
    if (!buf) {
        close(fd);
        return -1;
    }
    size_t off = 0;
    while (off < sz) {
        ssize_t rd = read(fd, buf + off, sz - off);
        if (rd <= 0) {
            free(buf);
            close(fd);
            return -1;
        }
        off += (size_t)rd;
    }
    buf[sz] = '\0';
    close(fd);

    int rc = -1;
    const char *start = strstr(buf, "<?xml");
    const char *end = start ? strstr(start, "</plist>") : NULL;
    if (start && end) {
        size_t xlen = (size_t)((end + 8) - start);
        CFDataRef data = CFDataCreateWithBytesNoCopy(
            kCFAllocatorDefault, (const UInt8 *)start, (CFIndex)xlen, kCFAllocatorNull);
        if (data) {
            CFErrorRef err = NULL;
            CFPropertyListRef plist = CFPropertyListCreateWithData(
                kCFAllocatorDefault, data, kCFPropertyListImmutable, NULL, &err);
            if (err) CFRelease(err);
            if (plist && CFGetTypeID(plist) == CFDictionaryGetTypeID()) {
                CFTypeRef arr = CFDictionaryGetValue((CFDictionaryRef)plist, CFSTR("TeamIdentifier"));
                if (arr && CFGetTypeID(arr) == CFArrayGetTypeID() && CFArrayGetCount((CFArrayRef)arr) > 0) {
                    CFTypeRef first = CFArrayGetValueAtIndex((CFArrayRef)arr, 0);
                    if (first && CFGetTypeID(first) == CFStringGetTypeID()) {
                        if (CFStringGetCString((CFStringRef)first, out, (CFIndex)out_sz, kCFStringEncodingUTF8) &&
                            out[0] != '\0') {
                            rc = 0;
                        }
                    }
                }
            }
            if (plist) CFRelease(plist);
            CFRelease(data);
        }
    }
    free(buf);
    return rc;
}

static int find_dot_app_in_dir(const char *container_dir, char *out_app, size_t out_sz) {
    DIR *d = opendir(container_dir);
    if (!d) return -1;
    struct dirent *de;
    int rc = -1;
    while ((de = readdir(d)) != NULL) {
        if (fi_has_suffix_ci(de->d_name, ".app")) {
            char cand[1024];
            if (fi_path_join(cand, sizeof(cand), container_dir, de->d_name) == 0 && fi_is_dir(cand)) {
                snprintf(out_app, out_sz, "%s", cand);
                rc = 0;
                break;
            }
        }
    }
    closedir(d);
    return rc;
}

int fi_resolve_bundle(const char *bundle_id, AppBundleInfo *out_info, int require_team_id) {
    if (!bundle_id || !bundle_id[0] || !out_info) return -1;
    memset(out_info, 0, sizeof(*out_info));

    const char *roots[2] = {
        "/private/var/containers/Bundle/Application",
        "/var/containers/Bundle/Application"
    };

    int found = 0;
    for (int r = 0; r < 2 && !found; r++) {
        DIR *d = opendir(roots[r]);
        if (!d) continue;
        struct dirent *de;
        while ((de = readdir(d)) != NULL) {
            if (de->d_name[0] == '.') continue;
            char cdir[1024], mpath[1024];
            if (fi_path_join(cdir, sizeof(cdir), roots[r], de->d_name) != 0) continue;
            if (fi_path_join(mpath, sizeof(mpath), cdir, ".com.apple.mobile_container_manager.metadata.plist") != 0) continue;

            char mid[256] = {0};
            if (fi_plist_read_string(mpath, "MCMMetadataIdentifier", mid, sizeof(mid)) == 0 &&
                strcmp(mid, bundle_id) == 0) {
                if (find_dot_app_in_dir(cdir, out_info->app_dir, sizeof(out_info->app_dir)) == 0) {
                    snprintf(out_info->container_dir, sizeof(out_info->container_dir), "%s", cdir);
                    found = 1;
                    break;
                }
            }
        }
        closedir(d);
    }

    if (!found) {
        fi_err("App not found: %s", bundle_id);
        return -1;
    }

    char info_plist[1024];
    if (fi_path_join(info_plist, sizeof(info_plist), out_info->app_dir, "Info.plist") != 0) {
        fi_err("Invalid Info.plist path for %s", bundle_id);
        return -1;
    }

    if (fi_plist_read_string(info_plist, "CFBundleIdentifier", out_info->bundle_id, sizeof(out_info->bundle_id)) != 0) {
        snprintf(out_info->bundle_id, sizeof(out_info->bundle_id), "%s", bundle_id);
    }
    if (fi_plist_read_string(info_plist, "CFBundleExecutable", out_info->executable_name, sizeof(out_info->executable_name)) != 0 ||
        out_info->executable_name[0] == '\0') {
        fi_err("Missing CFBundleExecutable in %s", info_plist);
        return -1;
    }
    if (fi_path_join(out_info->executable_path, sizeof(out_info->executable_path),
                     out_info->app_dir, out_info->executable_name) != 0 ||
        !fi_path_exists(out_info->executable_path)) {
        fi_err("Main executable not found: %s", out_info->executable_path);
        return -1;
    }

    /* Extract TeamID: 1) embedded.mobileprovision, 2) Mach-O CodeDirectory, 3) .troll-fools.bak CodeDirectory */
    if (extract_team_id_from_mobileprovision(out_info->app_dir, out_info->team_id, sizeof(out_info->team_id)) != 0) {
        if (macho_extract_team_id(out_info->executable_path, out_info->team_id, sizeof(out_info->team_id)) != 0) {
            char bak[1060];
            snprintf(bak, sizeof(bak), "%s.troll-fools.bak", out_info->executable_path);
            macho_extract_team_id(bak, out_info->team_id, sizeof(out_info->team_id));
        }
    }

    if (require_team_id && out_info->team_id[0] == '\0') {
        fi_err("Cannot determine TeamID for %s", bundle_id);
        return -1;
    }
    return 0;
}
