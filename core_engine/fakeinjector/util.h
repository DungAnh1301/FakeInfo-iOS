#ifndef FAKEINJECTOR_UTIL_H
#define FAKEINJECTOR_UTIL_H

#include <stddef.h>
#include <sys/types.h>

void fi_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void fi_err(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

int fi_path_exists(const char *path);
int fi_is_dir(const char *path);
int fi_path_join(char *out, size_t out_sz, const char *a, const char *b);
const char *fi_basename_const(const char *path);
int fi_has_suffix_ci(const char *str, const char *suffix);

int fi_mkdtemp(char *out, size_t out_sz);
int fi_mkdir_p(const char *path, mode_t mode);
int fi_copy_file(const char *src, const char *dst, mode_t mode);
int fi_copy_recursive(const char *src, const char *dst);
int fi_remove_recursive(const char *path);
int fi_chown_recursive(const char *path, uid_t uid, gid_t gid);

int fi_write_all(const char *path, const char *data, size_t len, mode_t mode);
void fi_log_sha256_optional(const char *label, const char *path);

#endif
