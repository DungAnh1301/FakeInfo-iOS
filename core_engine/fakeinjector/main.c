#include "eject.h"
#include "inject.h"
#include "util.h"

#include <stdio.h>
#include <string.h>

static void print_usage(void) {
    fprintf(stderr,
            "Usage:\n"
            "  FakeInjector inject <bundle_id> --path <dylib_or_framework> [--weak]\n"
            "  FakeInjector eject  <bundle_id> --all\n"
            "  FakeInjector eject  <bundle_id> --path <dylib_or_framework>\n");
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fi_err("Missing subcommand (expected inject or eject)");
        print_usage();
        return 64;
    }

    const char *subcmd = argv[1];
    int is_inject = (strcmp(subcmd, "inject") == 0);
    int is_eject = (strcmp(subcmd, "eject") == 0);
    if (!is_inject && !is_eject) {
        fi_err("Unknown subcommand: %s", subcmd);
        print_usage();
        return 64;
    }

    const char *bundle_id = NULL;
    const char *plugin_path = NULL;
    int flag_weak = 0;
    int flag_all = 0;

    for (int i = 2; i < argc; i++) {
        const char *arg = argv[i];
        if (strcmp(arg, "--path") == 0 || strcmp(arg, "-p") == 0) {
            if (i + 1 >= argc) {
                fi_err("Missing value for %s", arg);
                return 64;
            }
            plugin_path = argv[++i];
        } else if (strncmp(arg, "--path=", 7) == 0) {
            plugin_path = arg + 7;
        } else if (strcmp(arg, "--weak") == 0) {
            flag_weak = 1;
        } else if (strcmp(arg, "--all") == 0) {
            flag_all = 1;
        } else if (strcmp(arg, "--fast") == 0) {
            /* Accepted for CLI compatibility with XoaInfocmd */
        } else if (arg[0] == '-') {
            fi_err("Unknown flag: %s", arg);
            return 64;
        } else {
            if (!bundle_id) {
                bundle_id = arg;
            } else {
                fi_err("Unexpected positional argument: %s", arg);
                return 64;
            }
        }
    }

    if (!bundle_id || !bundle_id[0]) {
        fi_err("Missing <bundle_id>");
        return 64;
    }

    if (is_inject) {
        if (!plugin_path || !plugin_path[0]) {
            fi_err("Missing --path for inject");
            return 64;
        }
        if (flag_all) {
            fi_err("--all is not valid for inject");
            return 64;
        }
        return fi_cmd_inject(bundle_id, plugin_path, flag_weak);
    }

    /* eject: --all XOR --path */
    int has_path = (plugin_path && plugin_path[0]);
    if (flag_weak) {
        fi_err("--weak is not valid for eject");
        return 64;
    }
    if ((flag_all && has_path) || (!flag_all && !has_path)) {
        fi_err("eject requires exactly one of --all or --path");
        return 64;
    }
    if (flag_all) {
        return fi_cmd_eject_all(bundle_id);
    }
    return fi_cmd_eject_path(bundle_id, plugin_path);
}
