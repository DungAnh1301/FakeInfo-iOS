#ifndef FAKEINJECTOR_RESOLVE_H
#define FAKEINJECTOR_RESOLVE_H

#include <stddef.h>

typedef struct {
    char bundle_id[256];
    char container_dir[1024];
    char app_dir[1024];
    char executable_name[256];
    char executable_path[1024];
    char team_id[64];
} AppBundleInfo;

/* Read a string key from a plist file (XML or binary) using CoreFoundation. Returns 0 on success. */
int fi_plist_read_string(const char *plist_path, const char *key, char *out, size_t out_sz);

/* Resolve bundle_id (exact match, preserving #001) to AppBundleInfo.
   require_team_id: if non-zero, returns -1 with error when TeamID cannot be determined. */
int fi_resolve_bundle(const char *bundle_id, AppBundleInfo *out_info, int require_team_id);

#endif
