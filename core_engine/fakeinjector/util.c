#include "util.h"
#include "exec.h"

#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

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

int fi_path_exists(const char *path) {
    struct stat st;
    return (path && lstat(path, &st) == 0);
}

int fi_is_dir(const char *path) {
    struct stat st;
    return (path && stat(path, &st) == 0 && S_ISDIR(st.st_mode));
}

int fi_path_join(char *out, size_t out_sz, const char *a, const char *b) {
    if (!out || out_sz == 0 || !a || !b) return -1;
    size_t la = strlen(a);
    while (la > 1 && a[la - 1] == '/') la--;
    while (*b == '/') b++;
    int n;
    if (la == 1 && a[0] == '/') {
        n = snprintf(out, out_sz, "/%s", b);
    } else {
        n = snprintf(out, out_sz, "%.*s/%s", (int)la, a, b);
    }
    return (n < 0 || (size_t)n >= out_sz) ? -1 : 0;
}

const char *fi_basename_const(const char *path) {
    if (!path) return "";
    const char *slash = strrchr(path, '/');
    return slash ? (slash + 1) : path;
}

int fi_has_suffix_ci(const char *str, const char *suffix) {
    if (!str || !suffix) return 0;
    size_t ls = strlen(str), lx = strlen(suffix);
    if (ls < lx) return 0;
    const char *p = str + (ls - lx);
    for (size_t i = 0; i < lx; i++) {
        if (tolower((unsigned char)p[i]) != tolower((unsigned char)suffix[i])) return 0;
    }
    return 1;
}

int fi_mkdtemp(char *out, size_t out_sz) {
    if (!out || out_sz < 32) return -1;
    snprintf(out, out_sz, "/tmp/fakeinjector_XXXXXX");
    return mkdtemp(out) ? 0 : -1;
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

int fi_copy_file(const char *src, const char *dst, mode_t mode) {
    int in_fd = open(src, O_RDONLY);
    if (in_fd < 0) return -1;

    struct stat st;
    if (fstat(in_fd, &st) != 0) {
        close(in_fd);
        return -1;
    }
    mode_t final_mode = (mode != 0) ? mode : (st.st_mode & 0777);

    unlink(dst);
    int out_fd = open(dst, O_WRONLY | O_CREAT | O_TRUNC, final_mode);
    if (out_fd < 0) {
        close(in_fd);
        return -1;
    }

    char buf[65536];
    ssize_t rd;
    int rc = 0;
    while ((rd = read(in_fd, buf, sizeof(buf))) > 0) {
        ssize_t off = 0;
        while (off < rd) {
            ssize_t wr = write(out_fd, buf + off, (size_t)(rd - off));
            if (wr <= 0) {
                if (errno == EINTR) continue;
                rc = -1;
                break;
            }
            off += wr;
        }
        if (rc != 0) break;
    }
    if (rd < 0) rc = -1;

    if (rc == 0) fchmod(out_fd, final_mode);
    close(in_fd);
    close(out_fd);
    return rc;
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

int fi_remove_recursive(const char *path) {
    struct stat st;
    if (lstat(path, &st) != 0) {
        return (errno == ENOENT) ? 0 : -1;
    }
    if (!S_ISDIR(st.st_mode)) {
        return unlink(path);
    }
    DIR *d = opendir(path);
    if (!d) return -1;
    int rc = 0;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        char sub[1024];
        if (fi_path_join(sub, sizeof(sub), path, de->d_name) != 0) {
            rc = -1;
            break;
        }
        if (fi_remove_recursive(sub) != 0) {
            rc = -1;
            break;
        }
    }
    closedir(d);
    if (rc == 0) rc = rmdir(path);
    return rc;
}

int fi_chown_recursive(const char *path, uid_t uid, gid_t gid) {
    struct stat st;
    if (lstat(path, &st) != 0) return -1;
    if (lchown(path, uid, gid) != 0) return -1;
    if (!S_ISDIR(st.st_mode)) return 0;

    DIR *d = opendir(path);
    if (!d) return -1;
    int rc = 0;
    struct dirent *de;
    while ((de = readdir(d)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        char sub[1024];
        if (fi_path_join(sub, sizeof(sub), path, de->d_name) == 0) {
            if (fi_chown_recursive(sub, uid, gid) != 0) rc = -1;
        }
    }
    closedir(d);
    return rc;
}

int fi_write_all(const char *path, const char *data, size_t len, mode_t mode) {
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, mode);
    if (fd < 0) return -1;
    size_t off = 0;
    while (off < len) {
        ssize_t wr = write(fd, data + off, len - off);
        if (wr <= 0) {
            if (errno == EINTR) continue;
            close(fd);
            return -1;
        }
        off += (size_t)wr;
    }
    close(fd);
    return 0;
}

void fi_log_sha256_optional(const char *label, const char *path) {
    if (!path) return;
    if (access("/usr/bin/shasum", X_OK) != 0) return;
    char *argv[] = {"/usr/bin/shasum", "-a", "256", (char *)path, NULL};
    char *out = NULL;
    if (run_tool_stdout(argv, &out) == 0 && out && out[0]) {
        char *nl = strchr(out, '\n');
        if (nl) *nl = '\0';
        fi_log("%s sha256: %s", label ? label : "file", out);
    }
    free(out);
}
