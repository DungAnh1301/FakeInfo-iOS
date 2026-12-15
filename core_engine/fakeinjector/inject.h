#ifndef FAKEINJECTOR_INJECT_H
#define FAKEINJECTOR_INJECT_H

/* Shared signing helper used by both inject and eject. */
int fi_resign_macho(const char *target_path, const char *team_id, const char *tmp_dir, int preserve_entitlements);

int fi_cmd_inject(const char *bundle_id, const char *plugin_path, int use_weak);

#endif
