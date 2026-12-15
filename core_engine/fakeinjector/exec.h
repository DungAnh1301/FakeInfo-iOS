#ifndef FAKEINJECTOR_EXEC_H
#define FAKEINJECTOR_EXEC_H

#include <stddef.h>

int fi_get_self_bin_dir(char *out, size_t out_sz);
int fi_find_resource_zip(const char *zip_name, char *out, size_t out_sz);

/* Spawns argv[0] (resolved via self bin dir first, then PATH), merges stdout+stderr.
   If out_buf != NULL, caller must free(*out_buf). Returns WEXITSTATUS or 128+sig. */
int run_tool(char *const argv[], char **out_buf);

/* Same as run_tool, but captures ONLY stdout into *out_buf (stderr discarded).
   Used for `ldid -e` so stderr warnings do not corrupt extracted entitlements XML. */
int run_tool_stdout(char *const argv[], char **out_buf);

#endif
