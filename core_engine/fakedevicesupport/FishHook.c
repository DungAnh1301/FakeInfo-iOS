#include "FishHook.h"
#include "Config.h"

#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <mach/vm_map.h>
#include <mach/vm_region.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/types.h>

#ifdef __LP64__
typedef struct mach_header_64 mach_header_t;
typedef struct segment_command_64 segment_command_t;
typedef struct section_64 section_t;
typedef struct nlist_64 nlist_t;
#define LC_SEGMENT_ARCH_DEPENDENT LC_SEGMENT_64
#else
typedef struct mach_header mach_header_t;
typedef struct segment_command segment_command_t;
typedef struct section section_t;
typedef struct nlist nlist_t;
#define LC_SEGMENT_ARCH_DEPENDENT LC_SEGMENT
#endif

#ifndef SEG_DATA_CONST
#define SEG_DATA_CONST "__DATA_CONST"
#endif

struct cds_rebindings_entry {
    struct cds_rebinding *rebindings;
    size_t rebindings_nel;
    struct cds_rebindings_entry *next;
};

static struct cds_rebindings_entry *g_rebindings_head = NULL;

static int prepend_rebindings(struct cds_rebindings_entry **head,
                              struct cds_rebinding rebindings[],
                              size_t nel) {
    struct cds_rebindings_entry *new_entry =
        (struct cds_rebindings_entry *)malloc(sizeof(struct cds_rebindings_entry));
    if (!new_entry) return -1;
    new_entry->rebindings =
        (struct cds_rebinding *)malloc(sizeof(struct cds_rebinding) * nel);
    if (!new_entry->rebindings) {
        free(new_entry);
        return -1;
    }
    memcpy(new_entry->rebindings, rebindings, sizeof(struct cds_rebinding) * nel);
    new_entry->rebindings_nel = nel;
    new_entry->next = *head;
    *head = new_entry;
    return 0;
}

static vm_prot_t get_protection(void *sectionStart) {
    mach_port_t task = mach_task_self();
    vm_size_t size = 0;
    vm_address_t address = (vm_address_t)sectionStart;
    memory_object_name_t object;
#if __LP64__
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    vm_region_basic_info_data_64_t info;
    kern_return_t kr = vm_region_64(task, &address, &size, VM_REGION_BASIC_INFO_64,
                                    (vm_region_info_64_t)&info, &count, &object);
#else
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT;
    vm_region_basic_info_data_t info;
    kern_return_t kr = vm_region(task, &address, &size, VM_REGION_BASIC_INFO,
                                 (vm_region_info_t)&info, &count, &object);
#endif
    if (kr == KERN_SUCCESS) {
        return info.protection;
    }
    return VM_PROT_READ;
}

static void perform_rebinding_with_section(struct cds_rebindings_entry *rebindings,
                                           section_t *section,
                                           intptr_t slide,
                                           nlist_t *symtab,
                                           char *strtab,
                                           uint32_t *indirect_symtab) {
    uint32_t *indirect_symbol_indices = indirect_symtab + section->reserved1;
    void **indirect_symbol_bindings = (void **)((uintptr_t)slide + section->addr);

    vm_prot_t old_prot = get_protection(indirect_symbol_bindings);
    bool is_data_const = (strcmp(section->segname, SEG_DATA_CONST) == 0);
    if (is_data_const || !(old_prot & VM_PROT_WRITE)) {
        kern_return_t kr = vm_protect(mach_task_self(),
                                      (vm_address_t)indirect_symbol_bindings,
                                      (vm_size_t)section->size,
                                      0,
                                      VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
        if (kr != KERN_SUCCESS) {
            return;
        }
    }

    uint32_t count = (uint32_t)(section->size / sizeof(void *));
    for (uint32_t i = 0; i < count; i++) {
        uint32_t symtab_index = indirect_symbol_indices[i];
        if (symtab_index == INDIRECT_SYMBOL_ABS ||
            symtab_index == INDIRECT_SYMBOL_LOCAL ||
            symtab_index == (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) {
            continue;
        }
        uint32_t strtab_offset = symtab[symtab_index].n_un.n_strx;
        char *symbol_name = strtab + strtab_offset;
        if (symbol_name[0] == '\0' || symbol_name[1] == '\0') {
            continue;
        }
        struct cds_rebindings_entry *cur = rebindings;
        while (cur) {
            for (size_t j = 0; j < cur->rebindings_nel; j++) {
                if (strcmp(&symbol_name[1], cur->rebindings[j].name) == 0) {
                    if (cur->rebindings[j].replaced != NULL &&
                        indirect_symbol_bindings[i] != cur->rebindings[j].replacement) {
                        *(cur->rebindings[j].replaced) = indirect_symbol_bindings[i];
                    }
                    indirect_symbol_bindings[i] = cur->rebindings[j].replacement;
                    goto symbol_loop;
                }
            }
            cur = cur->next;
        }
    symbol_loop:;
    }

    if (is_data_const) {
        vm_protect(mach_task_self(),
                   (vm_address_t)indirect_symbol_bindings,
                   (vm_size_t)section->size,
                   0,
                   old_prot & ~VM_PROT_WRITE);
    }
}

static void rebind_symbols_for_image(struct cds_rebindings_entry *rebindings,
                                     const struct mach_header *header,
                                     intptr_t slide) {
    if (g_cds_self_header != NULL && (const void *)header == g_cds_self_header) {
        return;
    }
    Dl_info info;
    if (dladdr(header, &info) == 0) {
        return;
    }
    if (info.dli_fname && cds_is_self_image_name_str(info.dli_fname)) {
        return;
    }

    segment_command_t *cur_seg_cmd = NULL;
    segment_command_t *linkedit_segment = NULL;
    struct symtab_command *symtab_cmd = NULL;
    struct dysymtab_command *dysymtab_cmd = NULL;

    uintptr_t cur = (uintptr_t)header + sizeof(mach_header_t);
    for (uint32_t i = 0; i < header->ncmds; i++, cur += cur_seg_cmd->cmdsize) {
        cur_seg_cmd = (segment_command_t *)cur;
        if (cur_seg_cmd->cmd == LC_SEGMENT_ARCH_DEPENDENT) {
            if (strcmp(cur_seg_cmd->segname, SEG_LINKEDIT) == 0) {
                linkedit_segment = cur_seg_cmd;
            }
        } else if (cur_seg_cmd->cmd == LC_SYMTAB) {
            symtab_cmd = (struct symtab_command *)cur_seg_cmd;
        } else if (cur_seg_cmd->cmd == LC_DYSYMTAB) {
            dysymtab_cmd = (struct dysymtab_command *)cur_seg_cmd;
        }
    }

    if (!symtab_cmd || !dysymtab_cmd || !linkedit_segment ||
        !dysymtab_cmd->nindirectsyms) {
        return;
    }

    uintptr_t linkedit_base =
        (uintptr_t)slide + linkedit_segment->vmaddr - linkedit_segment->fileoff;
    nlist_t *symtab = (nlist_t *)(linkedit_base + symtab_cmd->symoff);
    char *strtab = (char *)(linkedit_base + symtab_cmd->stroff);
    uint32_t *indirect_symtab = (uint32_t *)(linkedit_base + dysymtab_cmd->indirectsymoff);

    cur = (uintptr_t)header + sizeof(mach_header_t);
    for (uint32_t i = 0; i < header->ncmds; i++, cur += cur_seg_cmd->cmdsize) {
        cur_seg_cmd = (segment_command_t *)cur;
        if (cur_seg_cmd->cmd == LC_SEGMENT_ARCH_DEPENDENT) {
            if (strcmp(cur_seg_cmd->segname, SEG_DATA) != 0 &&
                strcmp(cur_seg_cmd->segname, SEG_DATA_CONST) != 0) {
                continue;
            }
            for (uint32_t j = 0; j < cur_seg_cmd->nsects; j++) {
                section_t *sect = (section_t *)(cur + sizeof(segment_command_t)) + j;
                uint32_t stype = sect->flags & SECTION_TYPE;
                if (stype == S_LAZY_SYMBOL_POINTERS ||
                    stype == S_NON_LAZY_SYMBOL_POINTERS) {
                    perform_rebinding_with_section(rebindings, sect, slide,
                                                   symtab, strtab, indirect_symtab);
                }
            }
        }
    }
}

static void _cds_rebind_for_image(const struct mach_header *header, intptr_t slide) {
    rebind_symbols_for_image(g_rebindings_head, header, slide);
}

int cds_rebind_symbols_image(void *header,
                             intptr_t slide,
                             struct cds_rebinding rebindings[],
                             size_t rebindings_nel) {
    struct cds_rebindings_entry *head = NULL;
    int retval = prepend_rebindings(&head, rebindings, rebindings_nel);
    if (retval < 0) return retval;
    rebind_symbols_for_image(head, (const struct mach_header *)header, slide);
    if (head) {
        free(head->rebindings);
        free(head);
    }
    return 0;
}

int cds_rebind_symbols(struct cds_rebinding rebindings[], size_t rebindings_nel) {
    int retval = prepend_rebindings(&g_rebindings_head, rebindings, rebindings_nel);
    if (retval < 0) return retval;

    if (!g_rebindings_head->next) {
        _dyld_register_func_for_add_image(_cds_rebind_for_image);
    } else {
        uint32_t c = _dyld_image_count();
        for (uint32_t i = 0; i < c; i++) {
            _cds_rebind_for_image(_dyld_get_image_header(i),
                                  _dyld_get_image_vmaddr_slide(i));
        }
    }
    return 0;
}
