#ifndef CDS_HOOKS_C_H
#define CDS_HOOKS_C_H

#ifdef __cplusplus
extern "C" {
#endif

void cds_patch_c_apis(void);
void cds_register_imp_pair(const void *new_imp, const void *orig_imp);

#define cds_install_c_hooks cds_patch_c_apis

#ifdef __cplusplus
}
#endif

#endif /* CDS_HOOKS_C_H */
