#ifndef FAKEINJECTOR_MACHO_H
#define FAKEINJECTOR_MACHO_H

#include <stddef.h>

int macho_is_arm64(const char *path);
int macho_cryptid(const char *path);
int macho_has_rpath(const char *path, const char *rpath);
int macho_has_dylib(const char *path, const char *load_name);
char *macho_first_substrate_dylib(const char *path);

/* Collect all unique substrate-matching load command strings (caller frees each + array). */
int macho_list_substrate_dylibs(const char *path, char ***out_list, int *out_count);

/* Collect all @rpath/... load command strings (for fallback eject heuristic). */
int macho_list_rpath_dylibs(const char *path, char ***out_list, int *out_count);

/* Extract TeamID from LC_CODE_SIGNATURE -> CS_SuperBlob -> CodeDirectory. Returns 0 on success. */
int macho_extract_team_id(const char *path, char *out, size_t out_sz);

void macho_free_string_list(char **list, int count);

#endif
