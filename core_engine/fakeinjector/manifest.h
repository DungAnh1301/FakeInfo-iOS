#ifndef FAKEINJECTOR_MANIFEST_H
#define FAKEINJECTOR_MANIFEST_H

#include <time.h>

typedef struct {
    char type[16];      /* "dylib" or "framework" */
    char name[256];     /* basename, e.g. "XoaInfo.dylib" */
    char path[512];     /* "@rpath/XoaInfo.dylib" */
    long long timestamp;
} ManifestEntry;

int manifest_path_for_app(const char *app_dir, char *out, size_t out_sz);
int manifest_load(const char *app_dir, ManifestEntry **out_entries, int *out_count);
int manifest_append_or_update(const char *app_dir, const char *type, const char *name, const char *load_path);
int manifest_remove_by_name(const char *app_dir, const char *name, int *remaining_out);
int manifest_delete(const char *app_dir);

#endif
