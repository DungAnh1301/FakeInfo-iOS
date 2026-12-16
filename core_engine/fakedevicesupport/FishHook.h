#ifndef CDS_FISHHOOK_H
#define CDS_FISHHOOK_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

struct cds_rebinding {
    const char *name;
    void *replacement;
    void **replaced;
};

int cds_rebind_symbols(struct cds_rebinding rebindings[], size_t rebindings_nel);
int cds_rebind_symbols_image(void *header,
                             intptr_t slide,
                             struct cds_rebinding rebindings[],
                             size_t rebindings_nel);

#ifdef __cplusplus
}
#endif

#endif /* CDS_FISHHOOK_H */
