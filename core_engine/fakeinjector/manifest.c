#include "manifest.h"
#include "util.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int manifest_path_for_app(const char *app_dir, char *out, size_t out_sz) {
    return fi_path_join(out, out_sz, app_dir, ".fakeinjector.manifest");
}

static int parse_line(const char *line, ManifestEntry *e) {
    memset(e, 0, sizeof(*e));
    char buf[1024];
    snprintf(buf, sizeof(buf), "%s", line);
    char *nl = strpbrk(buf, "\r\n");
    if (nl) *nl = '\0';
    if (buf[0] == '\0') return -1;

    char *save = NULL;
    for (char *tok = strtok_r(buf, "\t", &save); tok; tok = strtok_r(NULL, "\t", &save)) {
        if (strncmp(tok, "type=", 5) == 0) {
            snprintf(e->type, sizeof(e->type), "%s", tok + 5);
        } else if (strncmp(tok, "name=", 5) == 0) {
            snprintf(e->name, sizeof(e->name), "%s", tok + 5);
        } else if (strncmp(tok, "path=", 5) == 0) {
            snprintf(e->path, sizeof(e->path), "%s", tok + 5);
        } else if (strncmp(tok, "timestamp=", 10) == 0) {
            e->timestamp = strtoll(tok + 10, NULL, 10);
        }
    }
    return (e->name[0] && e->path[0]) ? 0 : -1;
}

int manifest_load(const char *app_dir, ManifestEntry **out_entries, int *out_count) {
    *out_entries = NULL;
    *out_count = 0;

    char mpath[1024];
    if (manifest_path_for_app(app_dir, mpath, sizeof(mpath)) != 0) return -1;
    FILE *f = fopen(mpath, "r");
    if (!f) return -1;

    ManifestEntry *arr = NULL;
    int cnt = 0;
    char line[1024];
    while (fgets(line, sizeof(line), f)) {
        ManifestEntry e;
        if (parse_line(line, &e) == 0) {
            ManifestEntry *na = realloc(arr, (size_t)(cnt + 1) * sizeof(ManifestEntry));
            if (!na) break;
            arr = na;
            arr[cnt++] = e;
        }
    }
    fclose(f);
    *out_entries = arr;
    *out_count = cnt;
    return 0;
}

static int manifest_write(const char *app_dir, const ManifestEntry *entries, int count) {
    char mpath[1024];
    if (manifest_path_for_app(app_dir, mpath, sizeof(mpath)) != 0) return -1;
    FILE *f = fopen(mpath, "w");
    if (!f) return -1;
    for (int i = 0; i < count; i++) {
        fprintf(f, "type=%s\tname=%s\tpath=%s\ttimestamp=%lld\n",
                entries[i].type, entries[i].name, entries[i].path, entries[i].timestamp);
    }
    fclose(f);
    fi_chown_recursive(mpath, 33, 33);
    return 0;
}

int manifest_append_or_update(const char *app_dir, const char *type, const char *name, const char *load_path) {
    ManifestEntry *entries = NULL;
    int count = 0;
    manifest_load(app_dir, &entries, &count);

    long long now = (long long)time(NULL);
    int updated = 0;
    for (int i = 0; i < count; i++) {
        if (strcmp(entries[i].name, name) == 0) {
            snprintf(entries[i].type, sizeof(entries[i].type), "%s", type);
            snprintf(entries[i].path, sizeof(entries[i].path), "%s", load_path);
            entries[i].timestamp = now;
            updated = 1;
            break;
        }
    }
    if (!updated) {
        ManifestEntry *na = realloc(entries, (size_t)(count + 1) * sizeof(ManifestEntry));
        if (!na) {
            free(entries);
            return -1;
        }
        entries = na;
        memset(&entries[count], 0, sizeof(ManifestEntry));
        snprintf(entries[count].type, sizeof(entries[count].type), "%s", type);
        snprintf(entries[count].name, sizeof(entries[count].name), "%s", name);
        snprintf(entries[count].path, sizeof(entries[count].path), "%s", load_path);
        entries[count].timestamp = now;
        count++;
    }
    int rc = manifest_write(app_dir, entries, count);
    free(entries);
    return rc;
}

int manifest_remove_by_name(const char *app_dir, const char *name, int *remaining_out) {
    ManifestEntry *entries = NULL;
    int count = 0;
    if (manifest_load(app_dir, &entries, &count) != 0) {
        if (remaining_out) *remaining_out = -1;
        return -1;
    }

    int new_cnt = 0;
    for (int i = 0; i < count; i++) {
        if (strcmp(entries[i].name, name) != 0) {
            entries[new_cnt++] = entries[i];
        }
    }

    int rc = 0;
    if (new_cnt == 0) {
        rc = manifest_delete(app_dir);
    } else {
        rc = manifest_write(app_dir, entries, new_cnt);
    }
    free(entries);
    if (remaining_out) *remaining_out = new_cnt;
    return rc;
}

int manifest_delete(const char *app_dir) {
    char mpath[1024];
    if (manifest_path_for_app(app_dir, mpath, sizeof(mpath)) != 0) return -1;
    unlink(mpath);
    return 0;
}
