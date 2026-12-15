#include "exec.h"
#include "util.h"

#include <errno.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

int fi_get_self_bin_dir(char *out, size_t out_sz) {
    if (!out || out_sz < 4) return -1;
    char raw[1024];
    uint32_t rsz = sizeof(raw);
    if (_NSGetExecutablePath(raw, &rsz) != 0) return -1;

    char resolved[1024];
    const char *src = realpath(raw, resolved) ? resolved : raw;
    if (strlen(src) >= out_sz) return -1;
    strcpy(out, src);
    char *slash = strrchr(out, '/');
    if (slash) {
        if (slash == out) slash[1] = '\0';
        else *slash = '\0';
    } else {
        strcpy(out, ".");
    }
    return 0;
}

int fi_find_resource_zip(const char *zip_name, char *out, size_t out_sz) {
    char bin_dir[1024];
    if (fi_get_self_bin_dir(bin_dir, sizeof(bin_dir)) != 0) return -1;

    /* 1. Same directory as FakeInjector (<app>/bin/CydiaSubstrate.framework.zip) */
    if (fi_path_join(out, out_sz, bin_dir, zip_name) == 0 && access(out, R_OK) == 0) {
        return 0;
    }

    /* 2. Parent directory (<app>/CydiaSubstrate.framework.zip) */
    char parent[1024];
    snprintf(parent, sizeof(parent), "%s", bin_dir);
    char *slash = strrchr(parent, '/');
    if (slash && slash != parent) {
        *slash = '\0';
        if (fi_path_join(out, out_sz, parent, zip_name) == 0 && access(out, R_OK) == 0) {
            return 0;
        }
    }
    return -1;
}

static int resolve_tool_path(const char *cmd, char *out, size_t out_sz) {
    if (!cmd || !cmd[0]) return -1;
    if (strchr(cmd, '/')) {
        if (strlen(cmd) >= out_sz) return -1;
        strcpy(out, cmd);
        return (access(out, X_OK) == 0) ? 0 : -1;
    }

    char bin_dir[1024];
    if (fi_get_self_bin_dir(bin_dir, sizeof(bin_dir)) == 0) {
        if (fi_path_join(out, out_sz, bin_dir, cmd) == 0 && access(out, X_OK) == 0) {
            return 0;
        }
    }

    const char *path_env = getenv("PATH");
    if (!path_env || !path_env[0]) {
        path_env = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";
    }
    const char *p = path_env;
    while (*p) {
        const char *colon = strchr(p, ':');
        size_t len = colon ? (size_t)(colon - p) : strlen(p);
        if (len > 0 && len < 800) {
            char dir[800];
            memcpy(dir, p, len);
            dir[len] = '\0';
            if (fi_path_join(out, out_sz, dir, cmd) == 0 && access(out, X_OK) == 0) {
                return 0;
            }
        }
        if (!colon) break;
        p = colon + 1;
    }
    return -1;
}

static int run_tool_internal(char *const argv[], char **out_buf, int merge_stderr) {
    if (!argv || !argv[0]) return 1;
    if (out_buf) *out_buf = NULL;

    char tool_path[1024];
    int has_abs = (resolve_tool_path(argv[0], tool_path, sizeof(tool_path)) == 0);

    int pipe_fd[2] = {-1, -1};
    if (pipe(pipe_fd) != 0) {
        fi_err("pipe failed for %s: %s", argv[0], strerror(errno));
        return 1;
    }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, pipe_fd[1], STDOUT_FILENO);
    if (merge_stderr) {
        posix_spawn_file_actions_adddup2(&actions, pipe_fd[1], STDERR_FILENO);
    } else {
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
    }
    posix_spawn_file_actions_addclose(&actions, pipe_fd[0]);
    posix_spawn_file_actions_addclose(&actions, pipe_fd[1]);

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
#ifdef __APPLE__
    extern int posix_spawnattr_set_persona_np(posix_spawnattr_t *, int, uint32_t);
    posix_spawnattr_set_persona_np(&attr, 99, 1);
#endif
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP);

    pid_t pid = 0;
    int sret;
    if (has_abs) {
        sret = posix_spawn(&pid, tool_path, &actions, &attr, argv, environ);
    } else {
        sret = posix_spawnp(&pid, argv[0], &actions, &attr, argv, environ);
    }
    posix_spawnattr_destroy(&attr);
    posix_spawn_file_actions_destroy(&actions);
    close(pipe_fd[1]);

    if (sret != 0) {
        close(pipe_fd[0]);
        fi_err("posix_spawn(%s) failed: %s", argv[0], strerror(sret));
        return 127;
    }

    int fl = fcntl(pipe_fd[0], F_GETFL, 0);
    if (fl >= 0) fcntl(pipe_fd[0], F_SETFL, fl | O_NONBLOCK);

    size_t cap = 4096, len = 0;
    char *buf = malloc(cap);
    int child_done = 0;
    int status = 0;
    time_t deadline = time(NULL) + 60;
    while (!child_done) {
        if (buf) {
            ssize_t rd;
            while ((rd = read(pipe_fd[0], buf + len, cap - len - 1)) > 0) {
                len += (size_t)rd;
                if (cap - len - 1 < 1024) {
                    size_t ncap = cap * 2;
                    if (ncap > 2 * 1024 * 1024) break;
                    char *nb = realloc(buf, ncap);
                    if (!nb) break;
                    buf = nb;
                    cap = ncap;
                }
            }
        }
        if (time(NULL) > deadline) {
            fi_err("Tool %s timed out after 60s", argv[0]);
            kill(pid, SIGKILL);
            waitpid(pid, &status, 0);
            free(buf);
            close(pipe_fd[0]);
            return 124;
        }
        pid_t wr = waitpid(pid, &status, WNOHANG);
        if (wr == pid) {
            if (buf) {
                ssize_t rd;
                while ((rd = read(pipe_fd[0], buf + len, cap - len - 1)) > 0) {
                    len += (size_t)rd;
                    if (cap - len - 1 < 1024) {
                        size_t ncap = cap * 2;
                        if (ncap > 2 * 1024 * 1024) break;
                        char *nb = realloc(buf, ncap);
                        if (!nb) break;
                        buf = nb;
                        cap = ncap;
                    }
                }
            }
            child_done = 1;
        } else if (wr < 0 && errno != EINTR) {
            child_done = 1;
        } else {
            struct pollfd pfd = { .fd = pipe_fd[0], .events = POLLIN };
            poll(&pfd, 1, 50);
        }
    }
    if (buf) buf[len] = '\0';
    close(pipe_fd[0]);

    int exit_code = WIFEXITED(status) ? WEXITSTATUS(status)
                  : (WIFSIGNALED(status) ? (128 + WTERMSIG(status)) : 1);

    if (out_buf) {
        *out_buf = buf;
    } else {
        free(buf);
    }
    return exit_code;
}

int run_tool(char *const argv[], char **out_buf) {
    return run_tool_internal(argv, out_buf, 1);
}

int run_tool_stdout(char *const argv[], char **out_buf) {
    return run_tool_internal(argv, out_buf, 0);
}
