#ifndef FAKEINJECTOR_EJECT_H
#define FAKEINJECTOR_EJECT_H

int fi_cmd_eject_all(const char *bundle_id);
int fi_cmd_eject_path(const char *bundle_id, const char *plugin_path);

#endif
