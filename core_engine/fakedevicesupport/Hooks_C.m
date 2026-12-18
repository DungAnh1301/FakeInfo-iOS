#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <SystemConfiguration/CaptiveNetwork.h>
#import "Config.h"
#import "CDSXorStrings.h"
#import "FishHook.h"
#import "Hooks_C.h"

#include <arpa/inet.h>
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <mach/mach_host.h>
#include <mach/task_info.h>
#include <objc/runtime.h>
#include <net/if.h>
#include <netinet/in.h>
#include <os/lock.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/utsname.h>
#include <time.h>
#include <unistd.h>

typedef void (*cds_dyld_image_cb_t)(const struct mach_header *, intptr_t);
typedef void (*cds_objc_loadimg_cb_t)(const struct mach_header *);
typedef mach_port_t cds_io_obj_t;
typedef char cds_io_name_t[128];

/* Original function pointers */
static int (*cds_orig_uname)(struct utsname *) = NULL;
static int (*cds_orig_sysctlbyname)(const char *, void *, size_t *, void *, size_t) = NULL;
static int (*cds_orig_sysctl)(int *, u_int, void *, size_t *, void *, size_t) = NULL;
static int (*cds_orig_sysctlnametomib)(const char *, int *, size_t *) = NULL;
static int (*cds_orig_getifaddrs)(struct ifaddrs **) = NULL;
static CFDictionaryRef (*cds_orig_cn_copy)(CFStringRef) = NULL;
static CFArrayRef (*cds_orig_cn_ifs)(void) = NULL;
static int (*cds_orig_lstat)(const char *, struct stat *) = NULL;
static int (*cds_orig_stat)(const char *, struct stat *) = NULL;
static int (*cds_orig_fstatat)(int, const char *, struct stat *, int) = NULL;
static int (*cds_orig_access)(const char *, int) = NULL;
static int (*cds_orig_faccessat)(int, const char *, int, int) = NULL;
static int (*cds_orig_open)(const char *, int, ...) = NULL;
static int (*cds_orig_openat)(int, const char *, int, ...) = NULL;
static FILE *(*cds_orig_fopen)(const char *, const char *) = NULL;
static struct dirent *(*cds_orig_readdir)(DIR *) = NULL;
static int (*cds_orig_connect)(int, const struct sockaddr *, socklen_t) = NULL;
static CFTypeRef (*cds_orig_cfbundle_get)(CFBundleRef, CFStringRef) = NULL;
static CFDictionaryRef (*cds_orig_cfbundle_dict)(CFBundleRef) = NULL;
static CFTypeRef (*cds_orig_mg_get)(CFStringRef) = NULL;
static CFTypeRef (*cds_orig_mg_get_err)(CFStringRef, int *) = NULL;
static void *(*cds_orig_lookup_symbol)(void *, const char *) = NULL;
static uint32_t (*cds_orig_image_count)(void) = NULL;
static const char *(*cds_orig_get_image_name)(uint32_t) = NULL;
static const struct mach_header *(*cds_orig_get_image_header)(uint32_t) = NULL;
static intptr_t (*cds_orig_get_image_slide)(uint32_t) = NULL;
static void (*cds_orig_reg_add_image)(cds_dyld_image_cb_t) = NULL;
static void (*cds_orig_objc_add_loadimg)(cds_objc_loadimg_cb_t) = NULL;
static const char * _Nonnull * _Nonnull (*cds_orig_objc_copy_imgs)(unsigned int * _Nullable) = NULL;
static const char * _Nullable (*cds_orig_cls_get_img)(Class _Nullable) = NULL;
static kern_return_t (*cds_orig_task_info)(task_name_t, task_flavor_t, task_info_t, mach_msg_type_number_t *) = NULL;
static int (*cds_orig_dladdr)(const void *, Dl_info *) = NULL;
static kern_return_t (*cds_orig_host_stats64)(host_t, host_flavor_t, host_info64_t, mach_msg_type_number_t *) = NULL;
static kern_return_t (*cds_orig_host_stats)(host_t, host_flavor_t, host_info_t, mach_msg_type_number_t *) = NULL;
static size_t (*cds_orig_os_proc_avail)(void) = NULL;
static int (*cds_orig_statfs)(const char *, struct statfs *) = NULL;
static int (*cds_orig_fstatfs)(int, struct statfs *) = NULL;
static int (*cds_orig_statvfs)(const char *, struct statvfs *) = NULL;
static int (*cds_orig_fstatvfs)(int, struct statvfs *) = NULL;
static kern_return_t (*cds_orig_io_get_cls)(cds_io_obj_t, cds_io_name_t) = NULL;
static CFStringRef (*cds_orig_io_copy_cls)(cds_io_obj_t) = NULL;
static CFTypeRef (*cds_orig_io_prop1)(cds_io_obj_t, CFStringRef, CFAllocatorRef, uint32_t) = NULL;
static kern_return_t (*cds_orig_io_prop2)(cds_io_obj_t, CFMutableDictionaryRef *, CFAllocatorRef, uint32_t) = NULL;
static CFTypeRef (*cds_orig_io_srch)(cds_io_obj_t, const char *, CFStringRef, CFAllocatorRef, uint32_t) = NULL;
static CFDictionaryRef (*cds_orig_cfnet_proxy)(void) = NULL;
static int (*cds_orig_clock_gettime)(clockid_t, struct timespec *) = NULL;
static CFTimeZoneRef (*cds_orig_cftz_sys)(void) = NULL;
static CFTimeZoneRef (*cds_orig_cftz_def)(void) = NULL;

static uint64_t g_real_memsize_bytes = 0;
static int64_t g_mono_delta_ns = 0;
static int64_t g_uptime_delta_ns = 0;
static bool g_clock_offset_ready = false;

/* Runtime-decoded symbol & property key buffers (zero plaintext in Mach-O) */
static char g_sym_mg1[32] = {0};
static char g_sym_mg2[32] = {0};
static char g_sym_objc_load[32] = {0};
static char g_sym_os_avail[32] = {0};
static char g_sym_io_getcls[24] = {0};
static char g_sym_io_cpycls[24] = {0};
static char g_sym_io_prop1[40] = {0};
static char g_sym_io_prop2[40] = {0};
static char g_sym_io_srch[40] = {0};
static char g_sym_cfnet_proxy[40] = {0};

static char g_mg_prodtype[24], g_mg_hwmodel[24], g_mg_hwplat[24], g_mg_mktname[24];
static char g_mg_buildver[24], g_mg_prodbuild[24], g_mg_prodver[24];
static char g_mg_serial[24], g_mg_ioserial[32], g_mg_udid[24];
static char g_mg_imei[48], g_mg_imei2[48], g_mg_meid[32];
static char g_mg_wifi[24], g_mg_bt[24], g_mg_iouuid[24], g_mg_platuuid[24], g_mg_ecid[24];
static char g_mg_scrw[24], g_mg_scrh[24], g_mg_scrs[24];

static void cds_decode_c_hook_tokens(void) {
    CDS_DEC_BUF(g_sym_mg1,       K_SYM_MG1);
    CDS_DEC_BUF(g_sym_mg2,       K_SYM_MG2);
    CDS_DEC_BUF(g_sym_objc_load, K_SYM_OBJC_LOADIMG);
    CDS_DEC_BUF(g_sym_os_avail,  K_SYM_OS_AVAIL_MEM);
    CDS_DEC_BUF(g_sym_io_getcls, K_SYM_IO_GETCLS);
    CDS_DEC_BUF(g_sym_io_cpycls, K_SYM_IO_CPYCLS);
    CDS_DEC_BUF(g_sym_io_prop1,  K_SYM_IO_PROP1);
    CDS_DEC_BUF(g_sym_io_prop2,  K_SYM_IO_PROP2);
    CDS_DEC_BUF(g_sym_io_srch,   K_SYM_IO_SRCH);
    CDS_DEC_BUF(g_sym_cfnet_proxy, K_SYM_CFNET_PROXY);

    CDS_DEC_BUF(g_mg_prodtype,  K_MG_PRODTYPE);
    CDS_DEC_BUF(g_mg_hwmodel,   K_MG_HWMODEL);
    CDS_DEC_BUF(g_mg_hwplat,    K_MG_HWPLAT);
    CDS_DEC_BUF(g_mg_mktname,   K_MG_MKTNAME);
    CDS_DEC_BUF(g_mg_buildver,  K_MG_BUILDVER);
    CDS_DEC_BUF(g_mg_prodbuild, K_MG_PRODBUILD);
    CDS_DEC_BUF(g_mg_prodver,   K_MG_PRODVER);
    CDS_DEC_BUF(g_mg_serial,    K_MG_SERIAL);
    CDS_DEC_BUF(g_mg_ioserial,  K_MG_IOSERIAL);
    CDS_DEC_BUF(g_mg_udid,      K_MG_UDID);
    CDS_DEC_BUF(g_mg_imei,      K_MG_IMEI);
    CDS_DEC_BUF(g_mg_imei2,     K_MG_IMEI2);
    CDS_DEC_BUF(g_mg_meid,      K_MG_MEID);
    CDS_DEC_BUF(g_mg_wifi,      K_MG_WIFI);
    CDS_DEC_BUF(g_mg_bt,        K_MG_BT);
    CDS_DEC_BUF(g_mg_iouuid,    K_MG_IOUUID);
    CDS_DEC_BUF(g_mg_platuuid,  K_MG_PLATUUID);
    CDS_DEC_BUF(g_mg_ecid,      K_MG_ECID);
    CDS_DEC_BUF(g_mg_scrw,      K_MG_SCRW);
    CDS_DEC_BUF(g_mg_scrh,      K_MG_SCRH);
    CDS_DEC_BUF(g_mg_scrs,      K_MG_SCRS);
}

/* 2.1 uname wrapper */
static int cds_wrap_uname(struct utsname *buf) {
    int rc = cds_orig_uname ? cds_orig_uname(buf) : -1;
    if (rc != 0 || !buf || !g_cds_cfg.enabled) {
        return rc;
    }
    if (g_cds_cfg.optFakeModel && g_cds_cfg.fakeModel[0]) {
        strlcpy(buf->machine, g_cds_cfg.fakeModel, sizeof(buf->machine));
    }
    if (g_cds_cfg.optFakeVersion) {
        if (g_cds_cfg.fakeDarwinRel[0]) {
            strlcpy(buf->release, g_cds_cfg.fakeDarwinRel, sizeof(buf->release));
        }
        if (g_cds_cfg.fakeDarwinStr[0]) {
            strlcpy(buf->version, g_cds_cfg.fakeDarwinStr, sizeof(buf->version));
        }
    }
    if (g_cds_cfg.optFakeName && g_cds_cfg.fakeName[0]) {
        strlcpy(buf->nodename, g_cds_cfg.fakeName, sizeof(buf->nodename));
    }
    return 0;
}

/* Helper writers for sysctl buffers */
static int cds_write_sysctl_str(const char *val, void *oldp, size_t *oldlenp) {
    if (!val || !val[0]) return -1;
    size_t need = strlen(val) + 1;
    if (!oldp) {
        if (oldlenp) *oldlenp = need;
        return 0;
    }
    if (!oldlenp || *oldlenp == 0) {
        errno = ENOMEM;
        return -1;
    }
    size_t avail = *oldlenp;
    size_t copy_len = (need <= avail) ? (need - 1) : (avail - 1);
    memcpy(oldp, val, copy_len);
    ((char *)oldp)[copy_len] = '\0';
    *oldlenp = copy_len + 1;
    if (need > avail) {
        errno = ENOMEM;
        return -1;
    }
    return 0;
}

static int cds_write_sysctl_i32(int32_t val, void *oldp, size_t *oldlenp) {
    if (!oldp) {
        if (oldlenp) *oldlenp = sizeof(int32_t);
        return 0;
    }
    if (!oldlenp || *oldlenp < sizeof(int32_t)) {
        errno = ENOMEM;
        return -1;
    }
    if (*oldlenp == sizeof(int64_t)) {
        /* Zero-extend lower 32 bits like XNU 4-byte CTLTYPE_INT write into zeroed 8-byte buffer */
        uint64_t z64 = (uint64_t)(uint32_t)val;
        memcpy(oldp, &z64, sizeof(uint64_t));
        *oldlenp = sizeof(int32_t);
        return 0;
    }
    memcpy(oldp, &val, sizeof(int32_t));
    *oldlenp = sizeof(int32_t);
    return 0;
}

static int cds_write_sysctl_u32(uint32_t val, void *oldp, size_t *oldlenp) {
    return cds_write_sysctl_i32((int32_t)val, oldp, oldlenp);
}

static int cds_write_sysctl_u64(uint64_t val, void *oldp, size_t *oldlenp) {
    if (!oldp) {
        if (oldlenp) *oldlenp = sizeof(uint64_t);
        return 0;
    }
    if (!oldlenp || *oldlenp < sizeof(uint64_t)) {
        if (oldlenp && *oldlenp == sizeof(uint32_t)) {
            uint32_t v32 = (uint32_t)val;
            memcpy(oldp, &v32, sizeof(uint32_t));
            return 0;
        }
        errno = ENOMEM;
        return -1;
    }
    memcpy(oldp, &val, sizeof(uint64_t));
    *oldlenp = sizeof(uint64_t);
    return 0;
}

static bool cds_is_tracked_sysctl_name(const char *name) {
    if (!name || !name[0]) return false;
    static const char * const k_names[] = {
        "hw.machine", "hw.product", "hw.model", "hw.target",
        "hw.ncpu", "hw.physicalcpu", "hw.physicalcpu_max",
        "hw.logicalcpu", "hw.logicalcpu_max", "hw.availcpu",
        "hw.cputype", "hw.cpusubtype", "hw.cpufamily", "hw.cpu64bit_capable",
        "hw.perflevel0.physicalcpu", "hw.perflevel0.physicalcpu_max",
        "hw.perflevel0.logicalcpu", "hw.perflevel0.logicalcpu_max",
        "hw.perflevel1.physicalcpu", "hw.perflevel1.physicalcpu_max",
        "hw.perflevel1.logicalcpu", "hw.perflevel1.logicalcpu_max",
        "hw.l2cachesize", "hw.l1dcachesize", "hw.l1icachesize", "hw.memsize",
        "kern.osversion", "kern.osrelease", "kern.version", "kern.osproductversion",
        "kern.hostname", "kern.bootsessionuuid", "kern.boottime"
    };
    for (size_t i = 0; i < sizeof(k_names) / sizeof(k_names[0]); i++) {
        if (strcmp(name, k_names[i]) == 0) return true;
    }
    return false;
}

static int cds_handle_sysctl_key(const char *name, void *oldp, size_t *oldlenp, bool *handled) {
    *handled = false;
    if (!name || !g_cds_cfg.enabled || (oldlenp == NULL && oldp != NULL)) {
        return -1;
    }

    if (g_cds_cfg.optFakeModel) {
        if ((strcmp(name, "hw.machine") == 0 || strcmp(name, "hw.product") == 0) && g_cds_cfg.fakeModel[0]) {
            *handled = true;
            return cds_write_sysctl_str(g_cds_cfg.fakeModel, oldp, oldlenp);
        }
        if ((strcmp(name, "hw.model") == 0 || strcmp(name, "hw.target") == 0) && g_cds_cfg.fakeInterModel[0]) {
            *handled = true;
            return cds_write_sysctl_str(g_cds_cfg.fakeInterModel, oldp, oldlenp);
        }
        if ((strcmp(name, "hw.ncpu") == 0 ||
             strcmp(name, "hw.physicalcpu") == 0 ||
             strcmp(name, "hw.physicalcpu_max") == 0 ||
             strcmp(name, "hw.logicalcpu") == 0 ||
             strcmp(name, "hw.logicalcpu_max") == 0 ||
             strcmp(name, "hw.availcpu") == 0) && g_cds_cfg.fakeCPUCores > 0) {
            *handled = true;
            return cds_write_sysctl_i32(g_cds_cfg.fakeCPUCores, oldp, oldlenp);
        }
        if (strcmp(name, "hw.cputype") == 0 && g_cds_cfg.fakeCPUType > 0) {
            *handled = true;
            return cds_write_sysctl_i32(g_cds_cfg.fakeCPUType, oldp, oldlenp);
        }
        if (strcmp(name, "hw.cpusubtype") == 0 && g_cds_cfg.fakeCPUSubType > 0) {
            *handled = true;
            return cds_write_sysctl_i32(g_cds_cfg.fakeCPUSubType, oldp, oldlenp);
        }
        if (strcmp(name, "hw.cpufamily") == 0) {
            *handled = true;
            return cds_write_sysctl_u32((uint32_t)cds_cpufamily_for_profile(), oldp, oldlenp);
        }
        if (strcmp(name, "hw.cpu64bit_capable") == 0) {
            *handled = true;
            return cds_write_sysctl_i32(1, oldp, oldlenp);
        }
        if (strcmp(name, "hw.perflevel0.physicalcpu") == 0 ||
            strcmp(name, "hw.perflevel0.physicalcpu_max") == 0 ||
            strcmp(name, "hw.perflevel0.logicalcpu") == 0 ||
            strcmp(name, "hw.perflevel0.logicalcpu_max") == 0) {
            int32_t total = g_cds_cfg.fakeCPUCores > 0 ? g_cds_cfg.fakeCPUCores : 6;
            int32_t p0 = (total > 4) ? (total - 4) : 2;
            *handled = true;
            return cds_write_sysctl_i32(p0, oldp, oldlenp);
        }
        if (strcmp(name, "hw.perflevel1.physicalcpu") == 0 ||
            strcmp(name, "hw.perflevel1.physicalcpu_max") == 0 ||
            strcmp(name, "hw.perflevel1.logicalcpu") == 0 ||
            strcmp(name, "hw.perflevel1.logicalcpu_max") == 0) {
            int32_t total = g_cds_cfg.fakeCPUCores > 0 ? g_cds_cfg.fakeCPUCores : 6;
            int32_t p0 = (total > 4) ? (total - 4) : 2;
            int32_t p1 = (total > p0) ? (total - p0) : 4;
            *handled = true;
            return cds_write_sysctl_i32(p1, oldp, oldlenp);
        }
        if (strcmp(name, "hw.l2cachesize") == 0 && g_cds_cfg.fakeCPUl2MB > 0) {
            *handled = true;
            return cds_write_sysctl_u64((uint64_t)g_cds_cfg.fakeCPUl2MB * 1024ULL * 1024ULL, oldp, oldlenp);
        }
        if (strcmp(name, "hw.l1dcachesize") == 0 && g_cds_cfg.fakeCPUldKB > 0) {
            *handled = true;
            return cds_write_sysctl_u64((uint64_t)g_cds_cfg.fakeCPUldKB * 1024ULL, oldp, oldlenp);
        }
        if (strcmp(name, "hw.l1icachesize") == 0 && g_cds_cfg.fakeCPUliKB > 0) {
            *handled = true;
            return cds_write_sysctl_u64((uint64_t)g_cds_cfg.fakeCPUliKB * 1024ULL, oldp, oldlenp);
        }
        if (strcmp(name, "hw.memsize") == 0 && g_cds_cfg.fakeMemBytes > 0) {
            *handled = true;
            return cds_write_sysctl_u64(g_cds_cfg.fakeMemBytes, oldp, oldlenp);
        }
    }

    if (g_cds_cfg.optFakeVersion) {
        if (strcmp(name, "kern.osversion") == 0 && g_cds_cfg.fakeVersionCode[0]) {
            *handled = true;
            return cds_write_sysctl_str(g_cds_cfg.fakeVersionCode, oldp, oldlenp);
        }
        if (strcmp(name, "kern.osproductversion") == 0 && g_cds_cfg.fakeVersion[0]) {
            *handled = true;
            return cds_write_sysctl_str(g_cds_cfg.fakeVersion, oldp, oldlenp);
        }
        if (strcmp(name, "kern.osrelease") == 0 && g_cds_cfg.fakeDarwinRel[0]) {
            *handled = true;
            return cds_write_sysctl_str(g_cds_cfg.fakeDarwinRel, oldp, oldlenp);
        }
        if (strcmp(name, "kern.version") == 0 && g_cds_cfg.fakeDarwinStr[0]) {
            *handled = true;
            return cds_write_sysctl_str(g_cds_cfg.fakeDarwinStr, oldp, oldlenp);
        }
    }

    if (g_cds_cfg.optFakeName && strcmp(name, "kern.hostname") == 0 && g_cds_cfg.fakeName[0]) {
        *handled = true;
        return cds_write_sysctl_str(g_cds_cfg.fakeName, oldp, oldlenp);
    }

    if (strcmp(name, "kern.bootsessionuuid") == 0 && g_cds_cfg.fakeSession[0]) {
        *handled = true;
        return cds_write_sysctl_str(g_cds_cfg.fakeSession, oldp, oldlenp);
    }

    if (strcmp(name, "kern.boottime") == 0 && g_cds_cfg.fakeBootTime > 0) {
        *handled = true;
        struct timeval bt;
        memset(&bt, 0, sizeof(bt));
        bt.tv_sec = (__darwin_time_t)g_cds_cfg.fakeBootTime;
        bt.tv_usec = 0;
        if (!oldp) {
            if (oldlenp) *oldlenp = sizeof(bt);
            return 0;
        }
        if (!oldlenp || *oldlenp < sizeof(bt)) {
            errno = ENOMEM;
            return -1;
        }
        memcpy(oldp, &bt, sizeof(bt));
        *oldlenp = sizeof(bt);
        return 0;
    }

    return -1;
}

/* Dynamic MIB cache for sysctlnametomib -> sysctl */
#define CDS_MIB_CACHE_MAX 40
typedef struct {
    int mib[6];
    u_int len;
    char key[48];
} CDSMibEntry;

static CDSMibEntry g_mib_cache[CDS_MIB_CACHE_MAX];
static int g_mib_cache_count = 0;
static os_unfair_lock g_mib_lock = OS_UNFAIR_LOCK_INIT;

static void cds_cache_mib(const char *name, const int *mib, u_int len) {
    if (!name || !mib || len < 2 || len > 6) return;
    os_unfair_lock_lock(&g_mib_lock);
    for (int i = 0; i < g_mib_cache_count; i++) {
        if (strcmp(g_mib_cache[i].key, name) == 0) {
            memcpy(g_mib_cache[i].mib, mib, len * sizeof(int));
            g_mib_cache[i].len = len;
            os_unfair_lock_unlock(&g_mib_lock);
            return;
        }
    }
    if (g_mib_cache_count < CDS_MIB_CACHE_MAX) {
        int idx = g_mib_cache_count++;
        memcpy(g_mib_cache[idx].mib, mib, len * sizeof(int));
        g_mib_cache[idx].len = len;
        strlcpy(g_mib_cache[idx].key, name, sizeof(g_mib_cache[idx].key));
    }
    os_unfair_lock_unlock(&g_mib_lock);
}

static bool cds_lookup_mib(const int *mib, u_int len, char *out_key, size_t out_sz) {
    if (!mib || len < 2 || len > 6 || !out_key) return false;
    bool found = false;
    os_unfair_lock_lock(&g_mib_lock);
    for (int i = 0; i < g_mib_cache_count; i++) {
        if (g_mib_cache[i].len == len && memcmp(g_mib_cache[i].mib, mib, len * sizeof(int)) == 0) {
            strlcpy(out_key, g_mib_cache[i].key, out_sz);
            found = true;
            break;
        }
    }
    os_unfair_lock_unlock(&g_mib_lock);
    return found;
}

static int cds_wrap_sysctlnametomib(const char *name, int *mibp, size_t *sizep) {
    int rc = cds_orig_sysctlnametomib ? cds_orig_sysctlnametomib(name, mibp, sizep) : -1;
    if (!g_cds_cfg.enabled || !name) return rc;

    if (cds_is_tracked_sysctl_name(name)) {
        if (rc == 0 && mibp && sizep && *sizep >= 2 && *sizep <= 6) {
            cds_cache_mib(name, mibp, (u_int)(*sizep));
        } else if (rc != 0 && mibp && sizep && *sizep >= 2) {
            int synth[2] = { CTL_HW, 0x7E00 };
            os_unfair_lock_lock(&g_mib_lock);
            synth[1] = 0x7E00 + g_mib_cache_count;
            os_unfair_lock_unlock(&g_mib_lock);
            mibp[0] = synth[0];
            mibp[1] = synth[1];
            *sizep = 2;
            cds_cache_mib(name, synth, 2);
            return 0;
        }
    }
    return rc;
}

/* 2.2 sysctlbyname + sysctl wrappers */
static int cds_wrap_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (g_cds_cfg.enabled && newp == NULL && newlen == 0) {
        bool handled = false;
        int rc = cds_handle_sysctl_key(name, oldp, oldlenp, &handled);
        if (handled) {
            return rc;
        }
    }
    return cds_orig_sysctlbyname ? cds_orig_sysctlbyname(name, oldp, oldlenp, newp, newlen) : -1;
}

static int cds_wrap_sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (g_cds_cfg.enabled && name != NULL && namelen >= 2 && newp == NULL && newlen == 0) {
        const char *mapped = NULL;
        if (namelen == 2 && name[0] == CTL_HW) {
            switch (name[1]) {
                case HW_MACHINE:      mapped = "hw.machine"; break;
                case HW_MODEL:        mapped = "hw.model"; break;
                case HW_NCPU:         mapped = "hw.ncpu"; break;
                case HW_AVAILCPU:     mapped = "hw.availcpu"; break;
                case HW_MEMSIZE:      mapped = "hw.memsize"; break;
                case HW_L1ICACHESIZE: mapped = "hw.l1icachesize"; break;
                case HW_L1DCACHESIZE: mapped = "hw.l1dcachesize"; break;
                case HW_L2CACHESIZE:  mapped = "hw.l2cachesize"; break;
                default: break;
            }
        } else if (namelen == 2 && name[0] == CTL_KERN) {
            switch (name[1]) {
                case KERN_OSRELEASE: mapped = "kern.osrelease"; break;
                case KERN_OSVERSION: mapped = "kern.osversion"; break;
                case KERN_VERSION:   mapped = "kern.version"; break;
                case KERN_HOSTNAME:  mapped = "kern.hostname"; break;
                case KERN_BOOTTIME:  mapped = "kern.boottime"; break;
                default: break;
            }
        }
        char dyn_key[48];
        if (!mapped && cds_lookup_mib(name, namelen, dyn_key, sizeof(dyn_key))) {
            mapped = dyn_key;
        }
        if (mapped) {
            bool handled = false;
            int rc = cds_handle_sysctl_key(mapped, oldp, oldlenp, &handled);
            if (handled) {
                return rc;
            }
        }
    }
    return cds_orig_sysctl ? cds_orig_sysctl(name, namelen, oldp, oldlenp, newp, newlen) : -1;
}

/* 2.3 getifaddrs wrapper & VPN interface / proxy filter */
static bool cds_is_vpn_ifname(const char *name) {
    if (!name || !name[0]) return false;
    return (strncmp(name, "utun", 4) == 0 ||
            strncmp(name, "ppp", 3) == 0 ||
            strncmp(name, "ipsec", 5) == 0 ||
            strncmp(name, "tap", 3) == 0 ||
            strncmp(name, "tun", 3) == 0 ||
            strncmp(name, "wg", 2) == 0);
}

static int cds_wrap_getifaddrs(struct ifaddrs **ifap) {
    int rc = cds_orig_getifaddrs ? cds_orig_getifaddrs(ifap) : -1;
    if (rc != 0 || !ifap || !(*ifap) || !g_cds_cfg.enabled) {
        return rc;
    }

    if (cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        /* Preserve *ifap head node (lo0) so freeifaddrs(*ifap) frees the base allocation cleanly */
        struct ifaddrs *prev = *ifap;
        struct ifaddrs *cur = prev ? prev->ifa_next : NULL;
        while (cur != NULL) {
            if (cur->ifa_name && cds_is_vpn_ifname(cur->ifa_name)) {
                prev->ifa_next = cur->ifa_next;
                cur = prev->ifa_next;
                continue;
            }
            prev = cur;
            cur = cur->ifa_next;
        }
    }

    for (struct ifaddrs *ifa = *ifap; ifa != NULL; ifa = ifa->ifa_next) {
        if (!ifa->ifa_name || !ifa->ifa_addr) continue;

        bool is_en0 = (strcmp(ifa->ifa_name, "en0") == 0);
        bool is_pdp = (strcmp(ifa->ifa_name, "pdp_ip0") == 0);
        bool is_awdl = (strcmp(ifa->ifa_name, "awdl0") == 0);

        if ((is_en0 || is_pdp) && ifa->ifa_addr->sa_family == AF_INET) {
            if (g_cds_cfg.fakeIPv4[0]) {
                struct sockaddr_in *sin = (struct sockaddr_in *)ifa->ifa_addr;
                inet_pton(AF_INET, g_cds_cfg.fakeIPv4, &sin->sin_addr);
            }
            if (g_cds_cfg.fakeIPv4Mask[0] && ifa->ifa_netmask && ifa->ifa_netmask->sa_family == AF_INET) {
                struct sockaddr_in *mask = (struct sockaddr_in *)ifa->ifa_netmask;
                inet_pton(AF_INET, g_cds_cfg.fakeIPv4Mask, &mask->sin_addr);
            }
        } else if (is_en0 && ifa->ifa_addr->sa_family == AF_INET6 && g_cds_cfg.fakeIPv6[0]) {
            struct sockaddr_in6 *sin6 = (struct sockaddr_in6 *)ifa->ifa_addr;
            inet_pton(AF_INET6, g_cds_cfg.fakeIPv6, &sin6->sin6_addr);
        } else if (is_awdl && ifa->ifa_addr->sa_family == AF_INET6 && g_cds_cfg.fakeIPawdv6[0]) {
            struct sockaddr_in6 *sin6 = (struct sockaddr_in6 *)ifa->ifa_addr;
            inet_pton(AF_INET6, g_cds_cfg.fakeIPawdv6, &sin6->sin6_addr);
        }
    }
    return 0;
}

/* 2.4 CNCopyCurrentNetworkInfo & CNCopySupportedInterfaces wrappers */
static CFArrayRef cds_wrap_cn_ifs(void) {
    if (g_cds_cfg.enabled && (g_cds_cfg.fakeSSID[0] || g_cds_cfg.fakeBSSID[0])) {
        NSArray *fakeIfs = @[ @"en0" ];
        return (__bridge_retained CFArrayRef)fakeIfs;
    }
    return cds_orig_cn_ifs ? cds_orig_cn_ifs() : NULL;
}

static CFDictionaryRef cds_wrap_cn_copy(CFStringRef interfaceName) {
    if (g_cds_cfg.enabled && (g_cds_cfg.fakeSSID[0] || g_cds_cfg.fakeBSSID[0])) {
        if (interfaceName && CFStringCompare(interfaceName, CFSTR("en0"), 0) != kCFCompareEqualTo) {
            return NULL;
        }
        NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithCapacity:3];
        if (g_cds_cfg.fakeSSID[0]) {
            NSString *ssid = [NSString stringWithUTF8String:g_cds_cfg.fakeSSID];
            if (ssid) {
                dict[@"SSID"] = ssid;
                NSData *ssidData = [ssid dataUsingEncoding:NSUTF8StringEncoding];
                if (ssidData) dict[@"SSIDDATA"] = ssidData;
            }
        }
        if (g_cds_cfg.fakeBSSID[0]) {
            NSString *bssid = [NSString stringWithUTF8String:g_cds_cfg.fakeBSSID];
            if (bssid) dict[@"BSSID"] = bssid;
        }
        return (__bridge_retained CFDictionaryRef)dict;
    }
    return cds_orig_cn_copy ? cds_orig_cn_copy(interfaceName) : NULL;
}

static CFDictionaryRef cds_wrap_cfnet_proxy(void) {
    CFDictionaryRef orig = cds_orig_cfnet_proxy ? cds_orig_cfnet_proxy() : NULL;
    if (!orig || !g_cds_cfg.enabled ||
        !cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return orig;
    }
    NSDictionary *nsOrig = (__bridge NSDictionary *)orig;
    NSDictionary *scoped = nsOrig[@"__SCOPED__"];
    if (![scoped isKindOfClass:[NSDictionary class]] || scoped.count == 0) {
        return orig;
    }
    BOOL hasVpnKey = NO;
    for (id k in scoped) {
        if ([k isKindOfClass:[NSString class]] && cds_is_vpn_ifname([(NSString *)k UTF8String])) {
            hasVpnKey = YES;
            break;
        }
    }
    if (!hasVpnKey) {
        return orig;
    }
    NSMutableDictionary *mut = [nsOrig mutableCopy];
    NSMutableDictionary *cleanScoped = [NSMutableDictionary dictionaryWithCapacity:scoped.count];
    for (id k in scoped) {
        if ([k isKindOfClass:[NSString class]] && cds_is_vpn_ifname([(NSString *)k UTF8String])) {
            continue;
        }
        cleanScoped[k] = scoped[k];
    }
    mut[@"__SCOPED__"] = cleanScoped;
    CFRelease(orig);
    return (__bridge_retained CFDictionaryRef)mut;
}

/* 2.5 File path filters, SystemVersion.plist virtualization, container birthtime rotation, and readdir filter */
static void cds_adjust_stat_timestamps(const char *path, struct stat *buf) {
    if (!buf || !cds_is_app_container_or_bundle_path(path)) return;
    if (buf->st_birthtimespec.tv_sec > 0 && buf->st_birthtimespec.tv_sec < g_cds_cfg.fakeInstallTime) {
        buf->st_birthtimespec.tv_sec = (time_t)g_cds_cfg.fakeInstallTime;
        buf->st_birthtimespec.tv_nsec = (long)g_cds_cfg.fakeInstallNsec;
    }
    if (buf->st_mtimespec.tv_sec > 0 && buf->st_mtimespec.tv_sec < g_cds_cfg.fakeInstallTime) {
        buf->st_mtimespec.tv_sec = (time_t)g_cds_cfg.fakeInstallTime;
        buf->st_mtimespec.tv_nsec = (long)g_cds_cfg.fakeInstallNsec;
    }
    if (buf->st_ctimespec.tv_sec > 0 && buf->st_ctimespec.tv_sec < g_cds_cfg.fakeInstallTime) {
        buf->st_ctimespec.tv_sec = (time_t)g_cds_cfg.fakeInstallTime;
        buf->st_ctimespec.tv_nsec = (long)g_cds_cfg.fakeInstallNsec;
    }
}

static int cds_wrap_lstat(const char *path, struct stat *buf) {
    if (cds_is_system_version_plist_path(path)) {
        const char *virt = cds_ensure_virtual_sysver_plist();
        if (virt && cds_orig_stat) {
            return cds_orig_stat(virt, buf);
        }
    }
    {
        char bak_path[1024];
        if (cds_resolve_clean_macho_backup(path, bak_path, sizeof(bak_path))) {
            int brc = cds_orig_lstat ? cds_orig_lstat(bak_path, buf) : -1;
            if (brc == 0) cds_adjust_stat_timestamps(path, buf);
            return brc;
        }
    }
    if (cds_is_path_denied(path)) {
        errno = ENOENT;
        return -1;
    }
    int rc = cds_orig_lstat ? cds_orig_lstat(path, buf) : -1;
    if (rc == 0) cds_adjust_stat_timestamps(path, buf);
    return rc;
}

static int cds_wrap_stat(const char *path, struct stat *buf) {
    if (cds_is_system_version_plist_path(path)) {
        const char *virt = cds_ensure_virtual_sysver_plist();
        if (virt && cds_orig_stat) {
            return cds_orig_stat(virt, buf);
        }
    }
    {
        char bak_path[1024];
        if (cds_resolve_clean_macho_backup(path, bak_path, sizeof(bak_path))) {
            int brc = cds_orig_stat ? cds_orig_stat(bak_path, buf) : -1;
            if (brc == 0) cds_adjust_stat_timestamps(path, buf);
            return brc;
        }
    }
    if (cds_is_path_denied(path)) {
        errno = ENOENT;
        return -1;
    }
    int rc = cds_orig_stat ? cds_orig_stat(path, buf) : -1;
    if (rc == 0) cds_adjust_stat_timestamps(path, buf);
    return rc;
}

static int cds_wrap_access(const char *path, int mode) {
    if (cds_is_system_version_plist_path(path)) {
        const char *virt = cds_ensure_virtual_sysver_plist();
        if (virt && cds_orig_access) {
            return cds_orig_access(virt, mode);
        }
    }
    if (cds_is_path_denied(path)) {
        errno = ENOENT;
        return -1;
    }
    return cds_orig_access ? cds_orig_access(path, mode) : -1;
}

static int cds_wrap_fstatat(int fd, const char *path, struct stat *buf, int flag) {
    if (cds_is_system_version_plist_path(path)) {
        const char *virt = cds_ensure_virtual_sysver_plist();
        if (virt && cds_orig_stat) {
            return cds_orig_stat(virt, buf);
        }
    }
    {
        char bak_path[1024];
        if (cds_resolve_clean_macho_backup(path, bak_path, sizeof(bak_path))) {
            int brc = cds_orig_fstatat ? cds_orig_fstatat(fd, bak_path, buf, flag) : -1;
            if (brc == 0) cds_adjust_stat_timestamps(path, buf);
            return brc;
        }
    }
    if (cds_is_path_denied(path)) {
        errno = ENOENT;
        return -1;
    }
    int rc = cds_orig_fstatat ? cds_orig_fstatat(fd, path, buf, flag) : -1;
    if (rc == 0) cds_adjust_stat_timestamps(path, buf);
    return rc;
}

static int cds_wrap_faccessat(int fd, const char *path, int mode, int flag) {
    if (cds_is_system_version_plist_path(path)) {
        const char *virt = cds_ensure_virtual_sysver_plist();
        if (virt && cds_orig_access) {
            return cds_orig_access(virt, mode);
        }
    }
    if (cds_is_path_denied(path)) {
        errno = ENOENT;
        return -1;
    }
    return cds_orig_faccessat ? cds_orig_faccessat(fd, path, mode, flag) : -1;
}

static int cds_wrap_open(const char *path, int flags, ...) {
    mode_t mode = 0;
    if (flags & O_CREAT) {
        va_list ap;
        va_start(ap, flags);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    if (!cds_orig_open) {
        errno = ENOSYS;
        return -1;
    }
    if (cds_is_system_version_plist_path(path) && (flags & O_ACCMODE) == O_RDONLY) {
        const char *virt = cds_ensure_virtual_sysver_plist();
        if (virt) {
            return cds_orig_open(virt, O_RDONLY);
        }
    }
    if ((flags & O_ACCMODE) == O_RDONLY && (flags & (O_CREAT | O_TRUNC)) == 0) {
        char bak_path[1024];
        if (cds_resolve_clean_macho_backup(path, bak_path, sizeof(bak_path))) {
            return cds_orig_open(bak_path, flags);
        }
    }
    if (cds_is_path_denied(path)) {
        errno = ENOENT;
        return -1;
    }
    if (flags & O_CREAT) {
        return cds_orig_open(path, flags, (int)mode);
    }
    return cds_orig_open(path, flags);
}

static int cds_wrap_openat(int dirfd, const char *path, int flags, ...) {
    mode_t mode = 0;
    if (flags & O_CREAT) {
        va_list ap;
        va_start(ap, flags);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    if (!cds_orig_openat) {
        errno = ENOSYS;
        return -1;
    }
    if (cds_is_system_version_plist_path(path) && (flags & O_ACCMODE) == O_RDONLY) {
        const char *virt = cds_ensure_virtual_sysver_plist();
        if (virt && cds_orig_open) {
            return cds_orig_open(virt, O_RDONLY);
        }
    }
    if ((flags & O_ACCMODE) == O_RDONLY && (flags & (O_CREAT | O_TRUNC)) == 0) {
        char bak_path[1024];
        if (cds_resolve_clean_macho_backup(path, bak_path, sizeof(bak_path))) {
            return cds_orig_openat(dirfd, bak_path, flags);
        }
    }
    if (cds_is_path_denied(path)) {
        errno = ENOENT;
        return -1;
    }
    if (flags & O_CREAT) {
        return cds_orig_openat(dirfd, path, flags, (int)mode);
    }
    return cds_orig_openat(dirfd, path, flags);
}

static FILE *cds_wrap_fopen(const char *path, const char *mode) {
    if (!cds_orig_fopen) return NULL;
    if (cds_is_system_version_plist_path(path) && mode && mode[0] == 'r') {
        const char *virt = cds_ensure_virtual_sysver_plist();
        if (virt) {
            return cds_orig_fopen(virt, mode);
        }
    }
    if (mode && mode[0] == 'r' && strchr(mode, '+') == NULL) {
        char bak_path[1024];
        if (cds_resolve_clean_macho_backup(path, bak_path, sizeof(bak_path))) {
            return cds_orig_fopen(bak_path, mode);
        }
    }
    if (cds_is_path_denied(path)) {
        errno = ENOENT;
        return NULL;
    }
    return cds_orig_fopen(path, mode);
}

static struct dirent *cds_wrap_readdir(DIR *dirp) {
    if (!cds_orig_readdir) return NULL;
    struct dirent *de = NULL;
    while ((de = cds_orig_readdir(dirp)) != NULL) {
        if (g_cds_cfg.enabled && cds_is_hidden_entry_name(de->d_name)) {
            continue;
        }
        return de;
    }
    return NULL;
}

/* 2.6 connect wrapper (UDP QUIC/STUN/TURN filter when optBlockUDP is set, preserving DNS & local/TUN routes) */
static int cds_wrap_connect(int fd, const struct sockaddr *addr, socklen_t addrlen) {
    if (g_cds_cfg.enabled && g_cds_cfg.optBlockUDP && addr != NULL) {
        if (addr->sa_family == AF_INET || addr->sa_family == AF_INET6) {
            int sock_type = 0;
            socklen_t opt_len = sizeof(sock_type);
            if (getsockopt(fd, SOL_SOCKET, SO_TYPE, &sock_type, &opt_len) == 0 &&
                sock_type == SOCK_DGRAM) {
                bool allow_udp = false;
                uint16_t port = 0;
                if (addr->sa_family == AF_INET && addrlen >= (socklen_t)sizeof(struct sockaddr_in)) {
                    const struct sockaddr_in *s4 = (const struct sockaddr_in *)addr;
                    port = ntohs(s4->sin_port);
                    uint32_t ip4 = ntohl(s4->sin_addr.s_addr);
                    if (ip4 == 0 ||
                        (ip4 >> 24) == 127 ||
                        (ip4 >> 24) == 10 ||
                        (ip4 & 0xFFF00000U) == 0xAC100000U ||
                        (ip4 & 0xFFFF0000U) == 0xC0A80000U ||
                        (ip4 & 0xFFFF0000U) == 0xA9FE0000U ||
                        (ip4 & 0xFFFE0000U) == 0xC6120000U) {
                        allow_udp = true;
                    }
                } else if (addr->sa_family == AF_INET6 && addrlen >= (socklen_t)sizeof(struct sockaddr_in6)) {
                    const struct sockaddr_in6 *s6 = (const struct sockaddr_in6 *)addr;
                    port = ntohs(s6->sin6_port);
                    if (IN6_IS_ADDR_UNSPECIFIED(&s6->sin6_addr) ||
                        IN6_IS_ADDR_LOOPBACK(&s6->sin6_addr) ||
                        IN6_IS_ADDR_LINKLOCAL(&s6->sin6_addr) ||
                        (s6->sin6_addr.s6_addr[0] & 0xFE) == 0xFC) {
                        allow_udp = true;
                    }
                }
                if (port == 53 || port == 123 || port == 5353) {
                    allow_udp = true;
                }
                if (!allow_udp) {
                    errno = ENETUNREACH;
                    return -1;
                }
            }
        }
    }
    return cds_orig_connect ? cds_orig_connect(fd, addr, addrlen) : -1;
}

/* 2.7 CFBundleGetValueForInfoDictionaryKey + CFBundleGetInfoDictionary */
static CFStringRef cds_raw_bundle_id(CFBundleRef bundle) {
    if (!bundle || !cds_orig_cfbundle_dict) return NULL;
    CFDictionaryRef orig = cds_orig_cfbundle_dict(bundle);
    if (!orig) return NULL;
    CFTypeRef val = CFDictionaryGetValue(orig, CFSTR("CFBundleIdentifier"));
    if (val && CFGetTypeID(val) == CFStringGetTypeID()) {
        return (CFStringRef)val;
    }
    return NULL;
}

static CFTypeRef cds_wrap_cfbundle_get(CFBundleRef bundle, CFStringRef key) {
    if (g_cds_cfg.enabled && g_cds_cfg.optFakeVersion && bundle && key) {
        if (CFStringCompare(key, CFSTR("CFBundleVersion"), 0) == kCFCompareEqualTo) {
            CFStringRef bid = cds_raw_bundle_id(bundle);
            if (bid) {
                if (CFStringCompare(bid, CFSTR("com.apple.CFNetwork"), 0) == kCFCompareEqualTo &&
                    g_cds_cfg.fakeCFNetwork[0]) {
                    static CFStringRef s_cfnVer = NULL;
                    static dispatch_once_t once;
                    dispatch_once(&once, ^{
                        s_cfnVer = CFStringCreateWithCString(kCFAllocatorDefault,
                                                             g_cds_cfg.fakeCFNetwork,
                                                             kCFStringEncodingUTF8);
                    });
                    if (s_cfnVer) return s_cfnVer;
                }
                if (CFStringCompare(bid, CFSTR("com.apple.WebKit"), 0) == kCFCompareEqualTo &&
                    g_cds_cfg.fakeAppleWebKit[0]) {
                    static CFStringRef s_wkVer = NULL;
                    static dispatch_once_t once;
                    dispatch_once(&once, ^{
                        s_wkVer = CFStringCreateWithCString(kCFAllocatorDefault,
                                                            g_cds_cfg.fakeAppleWebKit,
                                                            kCFStringEncodingUTF8);
                    });
                    if (s_wkVer) return s_wkVer;
                }
            }
        }
    }
    return cds_orig_cfbundle_get ? cds_orig_cfbundle_get(bundle, key) : NULL;
}

static CFDictionaryRef cds_wrap_cfbundle_dict(CFBundleRef bundle) {
    CFDictionaryRef orig = cds_orig_cfbundle_dict ? cds_orig_cfbundle_dict(bundle) : NULL;
    if (!g_cds_cfg.enabled || !g_cds_cfg.optFakeVersion || !bundle || !orig) {
        return orig;
    }
    CFTypeRef rawBid = CFDictionaryGetValue(orig, CFSTR("CFBundleIdentifier"));
    if (!rawBid || CFGetTypeID(rawBid) != CFStringGetTypeID()) return orig;
    CFStringRef bid = (CFStringRef)rawBid;

    if (CFStringCompare(bid, CFSTR("com.apple.CFNetwork"), 0) == kCFCompareEqualTo &&
        g_cds_cfg.fakeCFNetwork[0]) {
        static CFDictionaryRef s_cfnDict = NULL;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            CFMutableDictionaryRef mut = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, orig);
            if (mut) {
                CFStringRef v = CFStringCreateWithCString(kCFAllocatorDefault,
                                                          g_cds_cfg.fakeCFNetwork,
                                                          kCFStringEncodingUTF8);
                if (v) {
                    CFDictionarySetValue(mut, CFSTR("CFBundleVersion"), v);
                    CFRelease(v);
                }
                s_cfnDict = mut;
            }
        });
        if (s_cfnDict) return s_cfnDict;
    }

    if (CFStringCompare(bid, CFSTR("com.apple.WebKit"), 0) == kCFCompareEqualTo &&
        g_cds_cfg.fakeAppleWebKit[0]) {
        static CFDictionaryRef s_wkDict = NULL;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            CFMutableDictionaryRef mut = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, orig);
            if (mut) {
                CFStringRef v = CFStringCreateWithCString(kCFAllocatorDefault,
                                                          g_cds_cfg.fakeAppleWebKit,
                                                          kCFStringEncodingUTF8);
                if (v) {
                    CFDictionarySetValue(mut, CFSTR("CFBundleVersion"), v);
                    CFRelease(v);
                }
                s_wkDict = mut;
            }
        });
        if (s_wkDict) return s_wkDict;
    }

    return orig;
}

/* 2.8 Device property resolver wrappers */
static CFTypeRef cds_resolve_property_key(CFStringRef key, bool *matched, bool app_caller) {
    *matched = false;
    if (!key || !g_cds_cfg.enabled) return NULL;

    char kbuf[128] = {0};
    if (!CFStringGetCString(key, kbuf, sizeof(kbuf), kCFStringEncodingUTF8)) {
        return NULL;
    }

    const char *strVal = NULL;

    if (g_cds_cfg.optFakeModel) {
        if (strcmp(kbuf, g_mg_prodtype) == 0) strVal = g_cds_cfg.fakeModel;
        else if (strcmp(kbuf, g_mg_hwmodel) == 0) strVal = g_cds_cfg.fakeInterModel;
        else if (strcmp(kbuf, g_mg_hwplat) == 0) strVal = g_cds_cfg.fakeCPUPlatform;
        else if (strcmp(kbuf, g_mg_mktname) == 0) strVal = g_cds_cfg.fakeSaleName;
    }

    if (!strVal && g_cds_cfg.optFakeVersion) {
        if (strcmp(kbuf, g_mg_buildver) == 0 || strcmp(kbuf, g_mg_prodbuild) == 0) {
            strVal = g_cds_cfg.fakeVersionCode;
        } else if (strcmp(kbuf, g_mg_prodver) == 0) {
            strVal = g_cds_cfg.fakeVersion;
        }
    }

    if (!strVal && app_caller && g_cds_cfg.optFakeScreenSize &&
        g_cds_cfg.fakeScreenWidth > 0 && g_cds_cfg.fakeScreenHeight > 0 && g_cds_cfg.fakeScreenScale > 0) {
        if (strcmp(kbuf, g_mg_scrw) == 0) {
            int32_t pxW = (g_cds_cfg.fakeScreenNativeW > 0.0)
                ? (int32_t)(g_cds_cfg.fakeScreenNativeW + 0.5)
                : (int32_t)(g_cds_cfg.fakeScreenWidth * g_cds_cfg.fakeScreenScale);
            *matched = true;
            return CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &pxW);
        } else if (strcmp(kbuf, g_mg_scrh) == 0) {
            int32_t pxH = (g_cds_cfg.fakeScreenNativeH > 0.0)
                ? (int32_t)(g_cds_cfg.fakeScreenNativeH + 0.5)
                : (int32_t)(g_cds_cfg.fakeScreenHeight * g_cds_cfg.fakeScreenScale);
            *matched = true;
            return CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &pxH);
        } else if (strcmp(kbuf, g_mg_scrs) == 0) {
            float sc = (float)g_cds_cfg.fakeScreenScale;
            *matched = true;
            return CFNumberCreate(kCFAllocatorDefault, kCFNumberFloat32Type, &sc);
        }
    }

    if (!strVal) {
        bool is_protected_mg =
            (strcmp(kbuf, g_mg_serial) == 0 ||
             strcmp(kbuf, g_mg_ioserial) == 0 ||
             strcmp(kbuf, g_mg_udid) == 0 ||
             strcmp(kbuf, g_mg_imei) == 0 ||
             strcmp(kbuf, g_mg_imei2) == 0 ||
             strcmp(kbuf, g_mg_meid) == 0 ||
             strcmp(kbuf, g_mg_wifi) == 0 ||
             strcmp(kbuf, g_mg_bt) == 0 ||
             strcmp(kbuf, g_mg_iouuid) == 0 ||
             strcmp(kbuf, g_mg_platuuid) == 0 ||
             strcmp(kbuf, g_mg_ecid) == 0);
        if (is_protected_mg) {
            if (!g_cds_cfg.callerHasMGEntitlement) {
                *matched = true;
                return NULL;
            }
            if (strcmp(kbuf, g_mg_serial) == 0 || strcmp(kbuf, g_mg_ioserial) == 0) {
                strVal = g_cds_cfg.fakeSerial;
            } else if (strcmp(kbuf, g_mg_udid) == 0) {
                strVal = g_cds_cfg.fakeUDID;
            } else if (strcmp(kbuf, g_mg_imei) == 0) {
                strVal = g_cds_cfg.fakeIMEIRaw[0] ? g_cds_cfg.fakeIMEIRaw : g_cds_cfg.fakeIMEI;
            } else if (strcmp(kbuf, g_mg_imei2) == 0) {
                strVal = g_cds_cfg.fakeIMEI2Raw[0] ? g_cds_cfg.fakeIMEI2Raw : g_cds_cfg.fakeIMEI2;
            } else if (strcmp(kbuf, g_mg_meid) == 0) {
                strVal = g_cds_cfg.fakeMEID;
            } else if (strcmp(kbuf, g_mg_wifi) == 0) {
                strVal = g_cds_cfg.fakeWifiMac;
            } else if (strcmp(kbuf, g_mg_bt) == 0) {
                strVal = g_cds_cfg.fakeBlueMac;
            } else if (strcmp(kbuf, g_mg_iouuid) == 0 || strcmp(kbuf, g_mg_platuuid) == 0) {
                strVal = g_cds_cfg.fakePlatformUUID;
            } else if (strcmp(kbuf, g_mg_ecid) == 0 && g_cds_cfg.fakeECID > 0) {
                *matched = true;
                int64_t ecid = g_cds_cfg.fakeECID;
                return CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &ecid);
            }
        }
    }

    if (strVal && strVal[0] != '\0') {
        *matched = true;
        return CFStringCreateWithCString(kCFAllocatorDefault, strVal, kCFStringEncodingUTF8);
    }

    return NULL;
}

static CFTypeRef cds_wrap_mg_get(CFStringRef key) {
    bool matched = false;
    bool app_caller = cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)));
    CFTypeRef val = cds_resolve_property_key(key, &matched, app_caller);
    if (matched) {
        return val;
    }
    return cds_orig_mg_get ? cds_orig_mg_get(key) : NULL;
}

static CFTypeRef cds_wrap_mg_get_err(CFStringRef key, int *err) {
    bool matched = false;
    bool app_caller = cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)));
    CFTypeRef val = cds_resolve_property_key(key, &matched, app_caller);
    if (matched) {
        if (val != NULL) {
            if (err) *err = 0;
            return val;
        }
        if (err) {
            int real_err = 0;
            CFTypeRef tmp = cds_orig_mg_get_err ? cds_orig_mg_get_err(key, &real_err) : NULL;
            if (tmp) CFRelease(tmp);
            *err = (real_err != 0) ? real_err : -5;
        }
        return NULL;
    }
    return cds_orig_mg_get_err ? cds_orig_mg_get_err(key, err) : NULL;
}

/* 2.8b IOKit IOAccelerator & IOPlatformExpertDevice spoofing (dlopen/dlsym, 0 added LC_LOAD_DYLIB, app-caller only) */
static const char *cds_fake_agx_class_for_profile(void) {
    if (g_cds_cfg.fakeAGXClass[0] != '\0') {
        return g_cds_cfg.fakeAGXClass;
    }
    const char *chip = g_cds_cfg.fakeCPUPlatform;
    const char *model = g_cds_cfg.fakeModel;
    if ((chip[0] && (strncmp(chip, "T8140", 5) == 0 || strncmp(chip, "T8142", 5) == 0)) ||
        strncmp(model, "iPhone17,", 9) == 0) {
        return "AGXAcceleratorG17P";
    }
    if ((chip[0] && strncmp(chip, "T8130", 5) == 0) || strncmp(model, "iPhone16,", 9) == 0) {
        return "AGXAcceleratorG16P";
    }
    if ((chip[0] && strncmp(chip, "T8120", 5) == 0) || strncmp(model, "iPhone15,", 9) == 0) {
        return "AGXAcceleratorG15P";
    }
    if ((chip[0] && strncmp(chip, "T8110", 5) == 0) || strncmp(model, "iPhone14,", 9) == 0) {
        return "AGXAcceleratorG14P";
    }
    if ((chip[0] && strncmp(chip, "T8101", 5) == 0) || strncmp(model, "iPhone13,", 9) == 0) {
        return "AGXAcceleratorG13P";
    }
    return "AGXAcceleratorG12P";
}

static const char *cds_fake_agx_metal_for_profile(void) {
    if (g_cds_cfg.fakeAGXMetal[0] != '\0') {
        return g_cds_cfg.fakeAGXMetal;
    }
    const char *chip = g_cds_cfg.fakeCPUPlatform;
    const char *model = g_cds_cfg.fakeModel;
    if ((chip[0] && (strncmp(chip, "T8140", 5) == 0 || strncmp(chip, "T8142", 5) == 0)) ||
        strncmp(model, "iPhone17,", 9) == 0) {
        return "AGXMetalG17P";
    }
    if ((chip[0] && strncmp(chip, "T8130", 5) == 0) || strncmp(model, "iPhone16,", 9) == 0) {
        return "AGXMetalG16P";
    }
    if ((chip[0] && strncmp(chip, "T8120", 5) == 0) || strncmp(model, "iPhone15,", 9) == 0) {
        return "AGXMetalG15P";
    }
    if ((chip[0] && strncmp(chip, "T8110", 5) == 0) || strncmp(model, "iPhone14,", 9) == 0) {
        return "AGXMetalA15";
    }
    if ((chip[0] && strncmp(chip, "T8101", 5) == 0) || strncmp(model, "iPhone13,", 9) == 0) {
        return "AGXMetalA14";
    }
    return "AGXMetalA13";
}

static const char *cds_fake_gpu_display_for_profile(void) {
    const char *chip = g_cds_cfg.fakeCPUPlatform;
    const char *model = g_cds_cfg.fakeModel;
    if ((chip[0] && strncmp(chip, "T8140", 5) == 0) ||
        strncmp(model, "iPhone17,1", 10) == 0 ||
        strncmp(model, "iPhone17,2", 10) == 0) {
        return "Apple A18 Pro GPU";
    }
    if ((chip[0] && strncmp(chip, "T8142", 5) == 0) || strncmp(model, "iPhone17,", 9) == 0) {
        return "Apple A18 GPU";
    }
    if ((chip[0] && strncmp(chip, "T8130", 5) == 0) || strncmp(model, "iPhone16,", 9) == 0) {
        return "Apple A17 Pro GPU";
    }
    if ((chip[0] && strncmp(chip, "T8120", 5) == 0) || strncmp(model, "iPhone15,", 9) == 0) {
        return "Apple A16 GPU";
    }
    if ((chip[0] && strncmp(chip, "T8110", 5) == 0) || strncmp(model, "iPhone14,", 9) == 0) {
        return "Apple A15 GPU";
    }
    if ((chip[0] && strncmp(chip, "T8101", 5) == 0) || strncmp(model, "iPhone13,", 9) == 0) {
        return "Apple A14 GPU";
    }
    return "Apple A13 GPU";
}

static const char *cds_fake_agx_stats_for_profile(void) {
    if (g_cds_cfg.fakeAGXStats[0] != '\0') {
        return g_cds_cfg.fakeAGXStats;
    }
    const char *chip = g_cds_cfg.fakeCPUPlatform;
    const char *model = g_cds_cfg.fakeModel;
    if ((chip[0] && (strncmp(chip, "T8140", 5) == 0 || strncmp(chip, "T8142", 5) == 0)) ||
        strncmp(model, "iPhone17,", 9) == 0) {
        return "AGXMetalStatisticsExternalG17P";
    }
    if ((chip[0] && strncmp(chip, "T8130", 5) == 0) || strncmp(model, "iPhone16,", 9) == 0) {
        return "AGXMetalStatisticsExternalG16P";
    }
    if ((chip[0] && strncmp(chip, "T8120", 5) == 0) || strncmp(model, "iPhone15,", 9) == 0) {
        return "AGXMetalStatisticsExternalG15P";
    }
    if ((chip[0] && strncmp(chip, "T8110", 5) == 0) || strncmp(model, "iPhone14,", 9) == 0) {
        return "AGXMetalStatisticsExternalA15";
    }
    if ((chip[0] && strncmp(chip, "T8101", 5) == 0) || strncmp(model, "iPhone13,", 9) == 0) {
        return "AGXMetalStatisticsExternalA14";
    }
    return "AGXMetalStatisticsExternalA13";
}

static CFTypeRef cds_sanitize_iokit_value(CFStringRef key, CFTypeRef val) {
    if (!val) return NULL;
    char kbuf[128] = {0};
    if (key) {
        CFStringGetCString(key, kbuf, sizeof(kbuf), kCFStringEncodingUTF8);
    }

    if (strcmp(kbuf, "IOPlatformUUID") == 0 && g_cds_cfg.fakePlatformUUID[0]) {
        CFStringRef rep = CFStringCreateWithCString(kCFAllocatorDefault, g_cds_cfg.fakePlatformUUID, kCFStringEncodingUTF8);
        if (rep) {
            CFRelease(val);
            return rep;
        }
    }
    if (strcmp(kbuf, "IOPlatformSerialNumber") == 0 && g_cds_cfg.fakeSerial[0]) {
        CFStringRef rep = CFStringCreateWithCString(kCFAllocatorDefault, g_cds_cfg.fakeSerial, kCFStringEncodingUTF8);
        if (rep) {
            CFRelease(val);
            return rep;
        }
    }
    if (strcmp(kbuf, "serial-number") == 0 && g_cds_cfg.fakeSerial[0] && CFGetTypeID(val) == CFDataGetTypeID()) {
        CFDataRef rep = CFDataCreate(kCFAllocatorDefault,
                                     (const UInt8 *)g_cds_cfg.fakeSerial,
                                     (CFIndex)(strlen(g_cds_cfg.fakeSerial) + 1));
        if (rep) {
            CFRelease(val);
            return rep;
        }
    }
    if (strcmp(kbuf, "model") == 0 && g_cds_cfg.fakeModel[0]) {
        const char *gpuDisp = cds_fake_gpu_display_for_profile();
        if (CFGetTypeID(val) == CFDataGetTypeID()) {
            const UInt8 *ptr = CFDataGetBytePtr((CFDataRef)val);
            CFIndex dlen = CFDataGetLength((CFDataRef)val);
            if (ptr && dlen >= 6 && memcmp(ptr, "iPhone", 6) == 0) {
                CFDataRef rep = CFDataCreate(kCFAllocatorDefault,
                                             (const UInt8 *)g_cds_cfg.fakeModel,
                                             (CFIndex)(strlen(g_cds_cfg.fakeModel) + 1));
                if (rep) {
                    CFRelease(val);
                    return rep;
                }
            }
            if (ptr && dlen >= 13 && memcmp(ptr, "Apple A13 GPU", 13) == 0) {
                CFDataRef rep = CFDataCreate(kCFAllocatorDefault,
                                             (const UInt8 *)gpuDisp,
                                             (CFIndex)(strlen(gpuDisp) + 1));
                if (rep) {
                    CFRelease(val);
                    return rep;
                }
            }
        } else if (CFGetTypeID(val) == CFStringGetTypeID()) {
            NSString *ms = (__bridge NSString *)val;
            if ([ms hasPrefix:@"iPhone"]) {
                CFStringRef rep = CFStringCreateWithCString(kCFAllocatorDefault, g_cds_cfg.fakeModel, kCFStringEncodingUTF8);
                if (rep) {
                    CFRelease(val);
                    return rep;
                }
            }
            if ([ms isEqualToString:@"Apple A13 GPU"]) {
                CFStringRef rep = CFStringCreateWithCString(kCFAllocatorDefault, gpuDisp, kCFStringEncodingUTF8);
                if (rep) {
                    CFRelease(val);
                    return rep;
                }
            }
        }
    }
    if (strcmp(kbuf, "compatible") == 0 && strlen(g_cds_cfg.fakeCPUPlatform) == 5 && CFGetTypeID(val) == CFDataGetTypeID()) {
        const UInt8 *ptr = CFDataGetBytePtr((CFDataRef)val);
        CFIndex dlen = CFDataGetLength((CFDataRef)val);
        if (ptr && dlen >= 5 && dlen <= 512) {
            UInt8 tmp[512];
            memcpy(tmp, ptr, (size_t)dlen);
            char lowPlat[8] = {0};
            for (int i = 0; i < 5; i++) {
                char c = g_cds_cfg.fakeCPUPlatform[i];
                lowPlat[i] = (c >= 'A' && c <= 'Z') ? (char)(c + 32) : c;
            }
            bool patched = false;
            for (CFIndex i = 0; i + 5 <= dlen; i++) {
                if (memcmp(tmp + i, "t8030", 5) == 0) {
                    memcpy(tmp + i, lowPlat, 5);
                    patched = true;
                }
            }
            if (patched) {
                CFDataRef rep = CFDataCreate(kCFAllocatorDefault, tmp, dlen);
                if (rep) {
                    CFRelease(val);
                    return rep;
                }
            }
        }
    }
    if (strcmp(kbuf, "target-type") == 0 && g_cds_cfg.fakeInterModel[0] && CFGetTypeID(val) == CFDataGetTypeID()) {
        CFDataRef rep = CFDataCreate(kCFAllocatorDefault,
                                     (const UInt8 *)g_cds_cfg.fakeInterModel,
                                     (CFIndex)(strlen(g_cds_cfg.fakeInterModel) + 1));
        if (rep) {
            CFRelease(val);
            return rep;
        }
    }

    if (CFGetTypeID(val) == CFStringGetTypeID()) {
        NSString *s = (__bridge NSString *)val;
        NSString *out = s;
        NSString *agxCls = [NSString stringWithUTF8String:cds_fake_agx_class_for_profile()];
        NSString *agxMtl = [NSString stringWithUTF8String:cds_fake_agx_metal_for_profile()];
        NSString *agxSt  = [NSString stringWithUTF8String:cds_fake_agx_stats_for_profile()];
        NSString *gpuDsp = [NSString stringWithUTF8String:cds_fake_gpu_display_for_profile()];
        if (agxCls && [out rangeOfString:@"AGXAcceleratorG12"].location != NSNotFound) {
            out = [out stringByReplacingOccurrencesOfString:@"AGXAcceleratorG12P" withString:agxCls];
            out = [out stringByReplacingOccurrencesOfString:@"AGXAcceleratorG12"  withString:agxCls];
        }
        if (agxSt && [out rangeOfString:@"AGXMetalStatisticsExternalA13"].location != NSNotFound) {
            out = [out stringByReplacingOccurrencesOfString:@"AGXMetalStatisticsExternalA13" withString:agxSt];
        }
        if (agxMtl && ([out rangeOfString:@"AGXMetalA13"].location != NSNotFound ||
                       [out rangeOfString:@"AGXMetalG12"].location != NSNotFound)) {
            out = [out stringByReplacingOccurrencesOfString:@"AGXMetalA13"  withString:agxMtl];
            out = [out stringByReplacingOccurrencesOfString:@"AGXMetalG12P" withString:agxMtl];
            out = [out stringByReplacingOccurrencesOfString:@"AGXMetalG12"  withString:agxMtl];
        }
        if (gpuDsp && [out rangeOfString:@"Apple A13 GPU"].location != NSNotFound) {
            out = [out stringByReplacingOccurrencesOfString:@"Apple A13 GPU" withString:gpuDsp];
        }
        if (g_cds_cfg.fakeCPUPlatform[0]) {
            NSString *upPlat = [[NSString stringWithUTF8String:g_cds_cfg.fakeCPUPlatform] uppercaseString];
            NSString *loPlat = [upPlat lowercaseString];
            if (upPlat && [out rangeOfString:@"T8030"].location != NSNotFound) {
                out = [out stringByReplacingOccurrencesOfString:@"T8030" withString:upPlat];
            }
            if (loPlat && [out rangeOfString:@"t8030"].location != NSNotFound) {
                out = [out stringByReplacingOccurrencesOfString:@"t8030" withString:loPlat];
            }
        }
        if (g_cds_cfg.fakeInterModel[0] && [out rangeOfString:@"D79AP"].location != NSNotFound) {
            NSString *im = [NSString stringWithUTF8String:g_cds_cfg.fakeInterModel];
            if (im) out = [out stringByReplacingOccurrencesOfString:@"D79AP" withString:im];
        }
        if (g_cds_cfg.fakeModel[0] && [out isEqualToString:@"iPhone12,8"]) {
            NSString *fm = [NSString stringWithUTF8String:g_cds_cfg.fakeModel];
            if (fm) out = fm;
        }
        if (out != s && ![out isEqualToString:s]) {
            CFRelease(val);
            return (__bridge_retained CFStringRef)out;
        }
    }
    return val;
}

static kern_return_t cds_wrap_io_get_cls(cds_io_obj_t object, cds_io_name_t className) {
    kern_return_t kr = cds_orig_io_get_cls ? cds_orig_io_get_cls(object, className) : KERN_FAILURE;
    if (kr == KERN_SUCCESS && className && g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        if (strncmp(className, "AGXAcceleratorG12", 17) == 0) {
            strlcpy(className, cds_fake_agx_class_for_profile(), sizeof(cds_io_name_t));
        }
    }
    return kr;
}

static CFStringRef cds_wrap_io_copy_cls(cds_io_obj_t object) {
    CFStringRef orig = cds_orig_io_copy_cls ? cds_orig_io_copy_cls(object) : NULL;
    if (orig && g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return (CFStringRef)cds_sanitize_iokit_value(NULL, orig);
    }
    return orig;
}

static CFTypeRef cds_wrap_io_prop1(cds_io_obj_t entry, CFStringRef key, CFAllocatorRef allocator, uint32_t options) {
    CFTypeRef orig = cds_orig_io_prop1 ? cds_orig_io_prop1(entry, key, allocator, options) : NULL;
    if (orig && g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return cds_sanitize_iokit_value(key, orig);
    }
    return orig;
}

static kern_return_t cds_wrap_io_prop2(cds_io_obj_t entry, CFMutableDictionaryRef *properties, CFAllocatorRef allocator, uint32_t options) {
    kern_return_t kr = cds_orig_io_prop2 ? cds_orig_io_prop2(entry, properties, allocator, options) : KERN_FAILURE;
    if (kr == KERN_SUCCESS && properties && *properties && g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        NSMutableDictionary *dict = (__bridge NSMutableDictionary *)(*properties);
        NSArray *keys = [dict allKeys];
        for (id k in keys) {
            if (![k isKindOfClass:[NSString class]]) continue;
            CFTypeRef rawVal = CFDictionaryGetValue(*properties, (__bridge const void *)k);
            if (!rawVal) continue;
            CFRetain(rawVal);
            CFTypeRef cleanVal = cds_sanitize_iokit_value((__bridge CFStringRef)k, rawVal);
            if (cleanVal) {
                CFDictionarySetValue(*properties, (__bridge const void *)k, cleanVal);
                CFRelease(cleanVal);
            }
        }
    }
    return kr;
}

static CFTypeRef cds_wrap_io_srch(cds_io_obj_t entry, const char *plane, CFStringRef key, CFAllocatorRef allocator, uint32_t options) {
    CFTypeRef orig = cds_orig_io_srch ? cds_orig_io_srch(entry, plane, key, allocator, options) : NULL;
    if (orig && g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return cds_sanitize_iokit_value(key, orig);
    }
    return orig;
}

extern void *cds_mtl_dlsym_intercept(const char *symbol);

static size_t cds_wrap_os_proc_avail(void);
static int cds_wrap_statfs(const char *path, struct statfs *buf);
static int cds_wrap_fstatfs(int fd, struct statfs *buf);
static int cds_wrap_statvfs(const char *path, struct statvfs *buf);
static int cds_wrap_fstatvfs(int fd, struct statvfs *buf);
static int cds_wrap_clock_gettime(clockid_t clk_id, struct timespec *tp);
static CFTimeZoneRef cds_wrap_cftz_sys(void);
static CFTimeZoneRef cds_wrap_cftz_def(void);
static const char * _Nonnull * _Nonnull cds_wrap_objc_copy_imgs(unsigned int * _Nullable outCount);
static const char * _Nullable cds_wrap_cls_get_img(Class _Nullable cls);
static kern_return_t cds_wrap_task_info(task_name_t target_task, task_flavor_t flavor, task_info_t task_info_out, mach_msg_type_number_t *task_info_outCnt);

/* 2.9 Symbol lookup wrapper */
static void *cds_wrap_lookup_symbol(void *handle, const char *symbol) {
    if (symbol && g_cds_cfg.enabled) {
        if (g_sym_mg1[0] && strcmp(symbol, g_sym_mg1) == 0) {
            return (void *)&cds_wrap_mg_get;
        }
        if (g_sym_mg2[0] && strcmp(symbol, g_sym_mg2) == 0) {
            return (void *)&cds_wrap_mg_get_err;
        }
        if (cds_orig_os_proc_avail && g_sym_os_avail[0] && strcmp(symbol, g_sym_os_avail) == 0) {
            return (void *)&cds_wrap_os_proc_avail;
        }
        if (cds_orig_statfs && strcmp(symbol, "statfs") == 0) {
            return (void *)&cds_wrap_statfs;
        }
        if (cds_orig_fstatfs && strcmp(symbol, "fstatfs") == 0) {
            return (void *)&cds_wrap_fstatfs;
        }
        if (cds_orig_statvfs && strcmp(symbol, "statvfs") == 0) {
            return (void *)&cds_wrap_statvfs;
        }
        if (cds_orig_fstatvfs && strcmp(symbol, "fstatvfs") == 0) {
            return (void *)&cds_wrap_fstatvfs;
        }
        if (cds_orig_clock_gettime && strcmp(symbol, "clock_gettime") == 0) {
            return (void *)&cds_wrap_clock_gettime;
        }
        if (cds_orig_cftz_sys && strcmp(symbol, "CFTimeZoneCopySystem") == 0) {
            return (void *)&cds_wrap_cftz_sys;
        }
        if (cds_orig_cftz_def && strcmp(symbol, "CFTimeZoneCopyDefault") == 0) {
            return (void *)&cds_wrap_cftz_def;
        }
        if (cds_orig_io_get_cls && g_sym_io_getcls[0] && strcmp(symbol, g_sym_io_getcls) == 0) {
            return (void *)&cds_wrap_io_get_cls;
        }
        if (cds_orig_io_copy_cls && g_sym_io_cpycls[0] && strcmp(symbol, g_sym_io_cpycls) == 0) {
            return (void *)&cds_wrap_io_copy_cls;
        }
        if (cds_orig_io_prop1 && g_sym_io_prop1[0] && strcmp(symbol, g_sym_io_prop1) == 0) {
            return (void *)&cds_wrap_io_prop1;
        }
        if (cds_orig_io_prop2 && g_sym_io_prop2[0] && strcmp(symbol, g_sym_io_prop2) == 0) {
            return (void *)&cds_wrap_io_prop2;
        }
        if (cds_orig_io_srch && g_sym_io_srch[0] && strcmp(symbol, g_sym_io_srch) == 0) {
            return (void *)&cds_wrap_io_srch;
        }
        if (cds_orig_cfnet_proxy && g_sym_cfnet_proxy[0] && strcmp(symbol, g_sym_cfnet_proxy) == 0) {
            return (void *)&cds_wrap_cfnet_proxy;
        }
        if (cds_orig_fstatat && strcmp(symbol, "fstatat") == 0) {
            return (void *)&cds_wrap_fstatat;
        }
        if (cds_orig_faccessat && strcmp(symbol, "faccessat") == 0) {
            return (void *)&cds_wrap_faccessat;
        }
        if (cds_orig_objc_copy_imgs && strcmp(symbol, "objc_copyImageNames") == 0) {
            return (void *)&cds_wrap_objc_copy_imgs;
        }
        if (cds_orig_cls_get_img && strcmp(symbol, "class_getImageName") == 0) {
            return (void *)&cds_wrap_cls_get_img;
        }
        if (cds_orig_task_info && strcmp(symbol, "task_info") == 0) {
            return (void *)&cds_wrap_task_info;
        }
        void *mtl_fn = cds_mtl_dlsym_intercept(symbol);
        if (mtl_fn != NULL) {
            return mtl_fn;
        }
    }
    return cds_orig_lookup_symbol ? cds_orig_lookup_symbol(handle, symbol) : NULL;
}

/* 2.10 Image list filters + _dyld_register_func_for_add_image + objc_addLoadImageFunc */
static bool cds_is_self_header(const struct mach_header *mh) {
    if (!mh) return false;
    if (g_cds_self_header && (const void *)mh == g_cds_self_header) return true;
    return cds_is_addr_in_self((const void *)mh);
}

static os_unfair_lock g_vis_img_lock = OS_UNFAIR_LOCK_INIT;
static uint32_t g_vis_cached_real_total = 0;
static uint32_t g_vis_cached_count = 0;
static uint16_t g_vis_to_real_map[2048];

static void cds_refresh_visible_image_map_locked(uint32_t real_total) {
    if (real_total == g_vis_cached_real_total && g_vis_cached_real_total != 0) {
        return;
    }
    uint32_t vis = 0;
    uint32_t cap = (uint32_t)(sizeof(g_vis_to_real_map) / sizeof(g_vis_to_real_map[0]));
    for (uint32_t i = 0; i < real_total; i++) {
        const struct mach_header *mh = cds_orig_get_image_header ? cds_orig_get_image_header(i) : NULL;
        const char *nm = cds_orig_get_image_name ? cds_orig_get_image_name(i) : NULL;
        if (cds_is_self_header(mh) || cds_is_self_image_name_str(nm)) {
            continue;
        }
        if (vis < cap) {
            g_vis_to_real_map[vis] = (uint16_t)i;
        }
        vis++;
    }
    g_vis_cached_count = vis;
    g_vis_cached_real_total = real_total;
}

static uint32_t cds_map_visible_image_index(uint32_t virtual_idx) {
    if (!cds_orig_image_count || !cds_orig_get_image_name) return virtual_idx;
    uint32_t real_total = cds_orig_image_count();
    if (!g_cds_cfg.enabled || real_total == 0) return virtual_idx;

    os_unfair_lock_lock(&g_vis_img_lock);
    cds_refresh_visible_image_map_locked(real_total);
    uint32_t cap = (uint32_t)(sizeof(g_vis_to_real_map) / sizeof(g_vis_to_real_map[0]));
    uint32_t mapped = 0;
    if (virtual_idx < g_vis_cached_count && virtual_idx < cap) {
        mapped = (uint32_t)g_vis_to_real_map[virtual_idx];
    }
    os_unfair_lock_unlock(&g_vis_img_lock);
    return mapped;
}

static uint32_t cds_wrap_image_count(void) {
    if (!cds_orig_image_count) return 0;
    uint32_t real_total = cds_orig_image_count();
    if (!g_cds_cfg.enabled || !cds_orig_get_image_name || real_total == 0) return real_total;

    os_unfair_lock_lock(&g_vis_img_lock);
    cds_refresh_visible_image_map_locked(real_total);
    uint32_t vis = g_vis_cached_count;
    os_unfair_lock_unlock(&g_vis_img_lock);
    return vis;
}

static const char *cds_wrap_get_image_name(uint32_t idx) {
    if (!cds_orig_get_image_name) return NULL;
    return cds_orig_get_image_name(cds_map_visible_image_index(idx));
}

static const struct mach_header *cds_wrap_get_image_header(uint32_t idx) {
    if (!cds_orig_get_image_header) return NULL;
    return cds_orig_get_image_header(cds_map_visible_image_index(idx));
}

static intptr_t cds_wrap_get_image_slide(uint32_t idx) {
    if (!cds_orig_get_image_slide) return 0;
    return cds_orig_get_image_slide(cds_map_visible_image_index(idx));
}

/* Static trampoline tables for _dyld_register_func_for_add_image (32 slots) */
static cds_dyld_image_cb_t g_dyld_add_cbs[32];
static int g_dyld_add_cb_cnt = 0;

#define CDS_DYLD_TRAMP(N) \
    static void cds_dyld_tramp_##N(const struct mach_header *mh, intptr_t slide) { \
        if (g_cds_cfg.enabled && cds_is_self_header(mh)) return; \
        cds_dyld_image_cb_t cb = g_dyld_add_cbs[N]; \
        if (cb) cb(mh, slide); \
    }

CDS_DYLD_TRAMP(0)  CDS_DYLD_TRAMP(1)  CDS_DYLD_TRAMP(2)  CDS_DYLD_TRAMP(3)
CDS_DYLD_TRAMP(4)  CDS_DYLD_TRAMP(5)  CDS_DYLD_TRAMP(6)  CDS_DYLD_TRAMP(7)
CDS_DYLD_TRAMP(8)  CDS_DYLD_TRAMP(9)  CDS_DYLD_TRAMP(10) CDS_DYLD_TRAMP(11)
CDS_DYLD_TRAMP(12) CDS_DYLD_TRAMP(13) CDS_DYLD_TRAMP(14) CDS_DYLD_TRAMP(15)
CDS_DYLD_TRAMP(16) CDS_DYLD_TRAMP(17) CDS_DYLD_TRAMP(18) CDS_DYLD_TRAMP(19)
CDS_DYLD_TRAMP(20) CDS_DYLD_TRAMP(21) CDS_DYLD_TRAMP(22) CDS_DYLD_TRAMP(23)
CDS_DYLD_TRAMP(24) CDS_DYLD_TRAMP(25) CDS_DYLD_TRAMP(26) CDS_DYLD_TRAMP(27)
CDS_DYLD_TRAMP(28) CDS_DYLD_TRAMP(29) CDS_DYLD_TRAMP(30) CDS_DYLD_TRAMP(31)

static const cds_dyld_image_cb_t g_dyld_tramp_table[32] = {
    cds_dyld_tramp_0,  cds_dyld_tramp_1,  cds_dyld_tramp_2,  cds_dyld_tramp_3,
    cds_dyld_tramp_4,  cds_dyld_tramp_5,  cds_dyld_tramp_6,  cds_dyld_tramp_7,
    cds_dyld_tramp_8,  cds_dyld_tramp_9,  cds_dyld_tramp_10, cds_dyld_tramp_11,
    cds_dyld_tramp_12, cds_dyld_tramp_13, cds_dyld_tramp_14, cds_dyld_tramp_15,
    cds_dyld_tramp_16, cds_dyld_tramp_17, cds_dyld_tramp_18, cds_dyld_tramp_19,
    cds_dyld_tramp_20, cds_dyld_tramp_21, cds_dyld_tramp_22, cds_dyld_tramp_23,
    cds_dyld_tramp_24, cds_dyld_tramp_25, cds_dyld_tramp_26, cds_dyld_tramp_27,
    cds_dyld_tramp_28, cds_dyld_tramp_29, cds_dyld_tramp_30, cds_dyld_tramp_31
};

static void cds_wrap_reg_add_image(cds_dyld_image_cb_t func) {
    if (!cds_orig_reg_add_image || !func) return;
    if (!g_cds_cfg.enabled) {
        cds_orig_reg_add_image(func);
        return;
    }
    int slot = __atomic_fetch_add(&g_dyld_add_cb_cnt, 1, __ATOMIC_RELAXED);
    if (slot >= 0 && slot < 32) {
        __atomic_store_n(&g_dyld_add_cbs[slot], func, __ATOMIC_RELEASE);
        cds_orig_reg_add_image(g_dyld_tramp_table[slot]);
        return;
    }
    cds_orig_reg_add_image(func);
}

/* Static trampoline tables for objc_addLoadImageFunc (16 slots) */
static cds_objc_loadimg_cb_t g_objc_load_cbs[16];
static int g_objc_load_cb_cnt = 0;

#define CDS_OBJC_LOAD_TRAMP(N) \
    static void cds_objc_load_tramp_##N(const struct mach_header *mh) { \
        if (g_cds_cfg.enabled && cds_is_self_header(mh)) return; \
        cds_objc_loadimg_cb_t cb = g_objc_load_cbs[N]; \
        if (cb) cb(mh); \
    }

CDS_OBJC_LOAD_TRAMP(0)  CDS_OBJC_LOAD_TRAMP(1)  CDS_OBJC_LOAD_TRAMP(2)  CDS_OBJC_LOAD_TRAMP(3)
CDS_OBJC_LOAD_TRAMP(4)  CDS_OBJC_LOAD_TRAMP(5)  CDS_OBJC_LOAD_TRAMP(6)  CDS_OBJC_LOAD_TRAMP(7)
CDS_OBJC_LOAD_TRAMP(8)  CDS_OBJC_LOAD_TRAMP(9)  CDS_OBJC_LOAD_TRAMP(10) CDS_OBJC_LOAD_TRAMP(11)
CDS_OBJC_LOAD_TRAMP(12) CDS_OBJC_LOAD_TRAMP(13) CDS_OBJC_LOAD_TRAMP(14) CDS_OBJC_LOAD_TRAMP(15)

static const cds_objc_loadimg_cb_t g_objc_load_tramp_table[16] = {
    cds_objc_load_tramp_0,  cds_objc_load_tramp_1,  cds_objc_load_tramp_2,  cds_objc_load_tramp_3,
    cds_objc_load_tramp_4,  cds_objc_load_tramp_5,  cds_objc_load_tramp_6,  cds_objc_load_tramp_7,
    cds_objc_load_tramp_8,  cds_objc_load_tramp_9,  cds_objc_load_tramp_10, cds_objc_load_tramp_11,
    cds_objc_load_tramp_12, cds_objc_load_tramp_13, cds_objc_load_tramp_14, cds_objc_load_tramp_15
};

static void cds_wrap_objc_add_loadimg(cds_objc_loadimg_cb_t func) {
    if (!cds_orig_objc_add_loadimg || !func) return;
    if (!g_cds_cfg.enabled) {
        cds_orig_objc_add_loadimg(func);
        return;
    }
    int slot = __atomic_fetch_add(&g_objc_load_cb_cnt, 1, __ATOMIC_RELAXED);
    if (slot >= 0 && slot < 16) {
        __atomic_store_n(&g_objc_load_cbs[slot], func, __ATOMIC_RELEASE);
        cds_orig_objc_add_loadimg(g_objc_load_tramp_table[slot]);
        return;
    }
    cds_orig_objc_add_loadimg(func);
}

static const char * _Nonnull * _Nonnull cds_wrap_objc_copy_imgs(unsigned int * _Nullable outCount) {
    unsigned int real_cnt = 0;
    const char **arr = cds_orig_objc_copy_imgs ? (const char **)cds_orig_objc_copy_imgs(&real_cnt) : NULL;
    if (!arr || !g_cds_cfg.enabled) {
        if (outCount) *outCount = real_cnt;
        return (const char * _Nonnull * _Nonnull)arr;
    }
    unsigned int w = 0;
    for (unsigned int i = 0; i < real_cnt; i++) {
        const char *p = arr[i];
        if (p && (cds_is_self_image_name_str(p) || cds_is_hidden_path(p))) {
            continue;
        }
        arr[w++] = p;
    }
    arr[w] = NULL;
    if (outCount) *outCount = w;
    return (const char * _Nonnull * _Nonnull)arr;
}

static const char * _Nullable cds_wrap_cls_get_img(Class _Nullable cls) {
    const char *nm = cds_orig_cls_get_img ? cds_orig_cls_get_img(cls) : NULL;
    if (nm && g_cds_cfg.enabled && (cds_is_self_image_name_str(nm) || cds_is_hidden_path(nm))) {
        Class avCls = objc_getClass("AVCaptureDevice");
        if (avCls && cds_orig_cls_get_img) {
            return cds_orig_cls_get_img(avCls);
        }
        return cds_orig_cls_get_img ? cds_orig_cls_get_img([NSObject class]) : NULL;
    }
    return nm;
}

struct cds_dyld_img_entry {
    const struct mach_header *load_addr;
    const char *file_path;
    uintptr_t mod_date;
};

struct cds_dyld_aii_prefix {
    uint32_t version;
    uint32_t infoArrayCount;
    const struct cds_dyld_img_entry *infoArray;
};

static os_unfair_lock g_aii_shadow_lock = OS_UNFAIR_LOCK_INIT;
static uint8_t *g_aii_shadow_buf = NULL;
static size_t g_aii_shadow_buf_cap = 0;
static struct cds_dyld_img_entry *g_aii_shadow_arr = NULL;
static uint32_t g_aii_shadow_arr_cap = 0;

static kern_return_t cds_wrap_task_info(task_name_t target_task,
                                        task_flavor_t flavor,
                                        task_info_t task_info_out,
                                        mach_msg_type_number_t *task_info_outCnt) {
    kern_return_t kr = cds_orig_task_info
        ? cds_orig_task_info(target_task, flavor, task_info_out, task_info_outCnt)
        : KERN_FAILURE;
    if (kr == KERN_SUCCESS && flavor == TASK_DYLD_INFO &&
        target_task == mach_task_self() && task_info_out != NULL &&
        g_cds_cfg.enabled &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        task_dyld_info_t tdi = (task_dyld_info_t)task_info_out;
        size_t aii_sz = (size_t)tdi->all_image_info_size;
        const struct cds_dyld_aii_prefix *real_aii =
            (const struct cds_dyld_aii_prefix *)(uintptr_t)tdi->all_image_info_addr;
        if (real_aii != NULL && aii_sz >= sizeof(struct cds_dyld_aii_prefix) && aii_sz <= 8192 &&
            real_aii->infoArray != NULL && real_aii->infoArrayCount > 0 && real_aii->infoArrayCount <= 4096) {
            os_unfair_lock_lock(&g_aii_shadow_lock);
            if (aii_sz > g_aii_shadow_buf_cap) {
                uint8_t *nb = (uint8_t *)realloc(g_aii_shadow_buf, aii_sz);
                if (nb) {
                    g_aii_shadow_buf = nb;
                    g_aii_shadow_buf_cap = aii_sz;
                }
            }
            uint32_t rcnt = real_aii->infoArrayCount;
            if (rcnt > g_aii_shadow_arr_cap) {
                struct cds_dyld_img_entry *na = (struct cds_dyld_img_entry *)realloc(
                    g_aii_shadow_arr, (size_t)rcnt * sizeof(struct cds_dyld_img_entry));
                if (na) {
                    g_aii_shadow_arr = na;
                    g_aii_shadow_arr_cap = rcnt;
                }
            }
            if (g_aii_shadow_buf && g_aii_shadow_arr &&
                g_aii_shadow_buf_cap >= aii_sz && g_aii_shadow_arr_cap >= rcnt) {
                memcpy(g_aii_shadow_buf, real_aii, aii_sz);
                uint32_t w = 0;
                const struct cds_dyld_img_entry *src = real_aii->infoArray;
                for (uint32_t i = 0; i < rcnt; i++) {
                    if (cds_is_self_header(src[i].load_addr) ||
                        cds_is_self_image_name_str(src[i].file_path) ||
                        cds_is_hidden_path(src[i].file_path)) {
                        continue;
                    }
                    g_aii_shadow_arr[w++] = src[i];
                }
                struct cds_dyld_aii_prefix *sh = (struct cds_dyld_aii_prefix *)g_aii_shadow_buf;
                sh->infoArrayCount = w;
                sh->infoArray = g_aii_shadow_arr;
                tdi->all_image_info_addr = (mach_vm_address_t)(uintptr_t)g_aii_shadow_buf;
            }
            os_unfair_lock_unlock(&g_aii_shadow_lock);
        }
    }
    return kr;
}

/* 2.11 host_statistics64 & host_statistics VM page scaling */
static uint32_t cds_scale_vm_u32(uint32_t v, double ratio) {
    double s = (double)v * ratio;
    if (s < 0.0) return 0;
    if (s > (double)UINT32_MAX) return UINT32_MAX;
    return (uint32_t)(s + 0.5);
}

static kern_return_t cds_wrap_host_stats64(host_t host_priv,
                                           host_flavor_t flavor,
                                           host_info64_t host_info64_out,
                                           mach_msg_type_number_t *host_info64_outCnt) {
    kern_return_t kr = cds_orig_host_stats64
        ? cds_orig_host_stats64(host_priv, flavor, host_info64_out, host_info64_outCnt)
        : KERN_FAILURE;
    if (kr == KERN_SUCCESS && flavor == HOST_VM_INFO64 && host_info64_out != NULL &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        g_cds_cfg.fakeMemBytes > 0 && g_real_memsize_bytes > 0) {
        double fake_bytes = (double)g_cds_cfg.fakeMemBytes;
        double ratio = fake_bytes / (double)g_real_memsize_bytes;
        if (ratio > 0.25 && ratio < 16.0) {
            vm_statistics64_t st = (vm_statistics64_t)host_info64_out;
            st->free_count            = cds_scale_vm_u32(st->free_count, ratio);
            st->active_count          = cds_scale_vm_u32(st->active_count, ratio);
            st->inactive_count        = cds_scale_vm_u32(st->inactive_count, ratio);
            st->wire_count            = cds_scale_vm_u32(st->wire_count, ratio);
            st->compressor_page_count = cds_scale_vm_u32(st->compressor_page_count, ratio);
            st->internal_page_count   = cds_scale_vm_u32(st->internal_page_count, ratio);
            st->external_page_count   = cds_scale_vm_u32(st->external_page_count, ratio);
            st->purgeable_count       = cds_scale_vm_u32(st->purgeable_count, ratio);
            st->speculative_count     = cds_scale_vm_u32(st->speculative_count, ratio);
        }
    }
    return kr;
}

static kern_return_t cds_wrap_host_stats(host_t host_priv,
                                         host_flavor_t flavor,
                                         host_info_t host_info_out,
                                         mach_msg_type_number_t *host_info_outCnt) {
    kern_return_t kr = cds_orig_host_stats
        ? cds_orig_host_stats(host_priv, flavor, host_info_out, host_info_outCnt)
        : KERN_FAILURE;
    if (kr == KERN_SUCCESS && flavor == HOST_VM_INFO && host_info_out != NULL &&
        g_cds_cfg.enabled && g_cds_cfg.optFakeModel &&
        g_cds_cfg.fakeMemBytes > 0 && g_real_memsize_bytes > 0) {
        double fake_bytes = (double)g_cds_cfg.fakeMemBytes;
        double ratio = fake_bytes / (double)g_real_memsize_bytes;
        if (ratio > 0.25 && ratio < 16.0) {
            vm_statistics_t st = (vm_statistics_t)host_info_out;
            st->free_count        = cds_scale_vm_u32(st->free_count, ratio);
            st->active_count      = cds_scale_vm_u32(st->active_count, ratio);
            st->inactive_count    = cds_scale_vm_u32(st->inactive_count, ratio);
            st->wire_count        = cds_scale_vm_u32(st->wire_count, ratio);
            st->purgeable_count   = cds_scale_vm_u32(st->purgeable_count, ratio);
            st->speculative_count = cds_scale_vm_u32(st->speculative_count, ratio);
        }
    }
    return kr;
}

static size_t cds_wrap_os_proc_avail(void) {
    size_t orig = cds_orig_os_proc_avail ? cds_orig_os_proc_avail() : 0;
    if (orig == 0 || !g_cds_cfg.enabled || !g_cds_cfg.optFakeModel ||
        g_cds_cfg.fakeMemBytes == 0 || g_real_memsize_bytes == 0 ||
        !cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        return orig;
    }
    double ratio = (double)g_cds_cfg.fakeMemBytes / (double)g_real_memsize_bytes;
    if (ratio <= 0.25 || ratio >= 16.0) return orig;
    uint64_t scaled = ((uint64_t)((double)orig * ratio)) & ~16383ULL;
    uint64_t cap = ((g_cds_cfg.fakeMemBytes * 62ULL) / 100ULL) & ~16383ULL;
    if (scaled > cap) scaled = cap;
    if (scaled < (128ULL << 20)) return orig;
    return (size_t)scaled;
}

/* 2.11b statfs / fstatfs / statvfs / fstatvfs disk capacity & f_fsid virtualization */
static void cds_apply_virtual_statfs(struct statfs *buf) {
    if (!buf || buf->f_bsize == 0 || buf->f_blocks == 0) return;
    uint64_t bsz = (uint64_t)buf->f_bsize;
    uint64_t real_bytes = (uint64_t)buf->f_blocks * bsz;
    if (real_bytes < (8ULL << 30)) return;
    uint64_t tot = g_cds_cfg.fakeDiskTotalBytes / bsz;
    uint64_t avail = g_cds_cfg.fakeDiskFreeBytes / bsz;
    uint64_t rsv = (64ULL << 20) / bsz;
    if (rsv == 0) rsv = 1;
    if (avail == 0 || avail + rsv >= tot) avail = tot / 3;
    buf->f_blocks      = tot;
    buf->f_bavail      = avail;
    buf->f_bfree       = avail + rsv;
    buf->f_fsid.val[0] = g_cds_cfg.fakeFsid0;
    buf->f_fsid.val[1] = g_cds_cfg.fakeFsid1;
}

static void cds_apply_virtual_statvfs(struct statvfs *buf) {
    if (!buf || buf->f_blocks == 0) return;
    uint64_t unit = (buf->f_frsize > 0) ? (uint64_t)buf->f_frsize : (uint64_t)buf->f_bsize;
    if (unit == 0) return;
    uint64_t real_bytes = (uint64_t)buf->f_blocks * unit;
    if (real_bytes < (8ULL << 30)) return;
    uint64_t tot = g_cds_cfg.fakeDiskTotalBytes / unit;
    uint64_t avail = g_cds_cfg.fakeDiskFreeBytes / unit;
    uint64_t rsv = (64ULL << 20) / unit;
    if (rsv == 0) rsv = 1;
    if (avail == 0 || avail + rsv >= tot) avail = tot / 3;
    buf->f_blocks = (fsblkcnt_t)tot;
    buf->f_bavail = (fsblkcnt_t)avail;
    buf->f_bfree  = (fsblkcnt_t)(avail + rsv);
    buf->f_fsid   = ((unsigned long)(uint32_t)g_cds_cfg.fakeFsid0) |
                    (((unsigned long)(uint32_t)g_cds_cfg.fakeFsid1) << 32);
}

static int cds_wrap_statfs(const char *path, struct statfs *buf) {
    if (cds_is_path_denied(path)) {
        errno = ENOENT;
        return -1;
    }
    int rc = cds_orig_statfs ? cds_orig_statfs(path, buf) : -1;
    if (rc == 0 && g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeDiskTotalBytes > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        cds_apply_virtual_statfs(buf);
    }
    return rc;
}

static int cds_wrap_fstatfs(int fd, struct statfs *buf) {
    int rc = cds_orig_fstatfs ? cds_orig_fstatfs(fd, buf) : -1;
    if (rc == 0 && g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeDiskTotalBytes > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        cds_apply_virtual_statfs(buf);
    }
    return rc;
}

static int cds_wrap_statvfs(const char *path, struct statvfs *buf) {
    if (cds_is_path_denied(path)) {
        errno = ENOENT;
        return -1;
    }
    int rc = cds_orig_statvfs ? cds_orig_statvfs(path, buf) : -1;
    if (rc == 0 && g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeDiskTotalBytes > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        cds_apply_virtual_statvfs(buf);
    }
    return rc;
}

static int cds_wrap_fstatvfs(int fd, struct statvfs *buf) {
    int rc = cds_orig_fstatvfs ? cds_orig_fstatvfs(fd, buf) : -1;
    if (rc == 0 && g_cds_cfg.enabled && g_cds_cfg.optFakeModel && g_cds_cfg.fakeDiskTotalBytes > 0 &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        cds_apply_virtual_statvfs(buf);
    }
    return rc;
}

/* 2.11c clock_gettime monotonic offset synced to kern.boottime + CFTimeZoneCopySystem/Default */
static int cds_wrap_clock_gettime(clockid_t clk_id, struct timespec *tp) {
    int rc = cds_orig_clock_gettime ? cds_orig_clock_gettime(clk_id, tp) : -1;
    if (rc == 0 && tp && g_cds_cfg.enabled && g_clock_offset_ready &&
        cds_is_app_caller(__builtin_extract_return_addr(__builtin_return_address(0)))) {
        int64_t delta_ns = 0;
        bool apply = false;
        switch (clk_id) {
            case CLOCK_MONOTONIC:
            case CLOCK_MONOTONIC_RAW:
#ifdef CLOCK_MONOTONIC_RAW_APPROX
            case CLOCK_MONOTONIC_RAW_APPROX:
#endif
                delta_ns = g_mono_delta_ns;
                apply = true;
                break;
            case CLOCK_UPTIME_RAW:
#ifdef CLOCK_UPTIME_RAW_APPROX
            case CLOCK_UPTIME_RAW_APPROX:
#endif
                delta_ns = g_uptime_delta_ns;
                apply = true;
                break;
            default:
                break;
        }
        if (apply) {
            int64_t raw_ns = ((int64_t)tp->tv_sec * 1000000000LL) + (int64_t)tp->tv_nsec;
            int64_t adj_ns = raw_ns + delta_ns;
            if (adj_ns > 0) {
                tp->tv_sec  = (__darwin_time_t)(adj_ns / 1000000000LL);
                tp->tv_nsec = (long)(adj_ns % 1000000000LL);
            }
        }
    }
    return rc;
}

static CFTimeZoneRef cds_create_fake_cftz(void) {
    if (!g_cds_cfg.enabled || !g_cds_cfg.optFakeTimeZone || !g_cds_cfg.fakeTimeZoneID[0]) {
        return NULL;
    }
    CFStringRef tzName = CFStringCreateWithCString(kCFAllocatorDefault,
                                                   g_cds_cfg.fakeTimeZoneID,
                                                   kCFStringEncodingUTF8);
    if (!tzName) return NULL;
    CFTimeZoneRef tz = CFTimeZoneCreateWithName(kCFAllocatorDefault, tzName, true);
    CFRelease(tzName);
    return tz;
}

static CFTimeZoneRef cds_wrap_cftz_sys(void) {
    CFTimeZoneRef fakeTz = cds_create_fake_cftz();
    if (fakeTz) return fakeTz;
    return cds_orig_cftz_sys ? cds_orig_cftz_sys() : NULL;
}

static CFTimeZoneRef cds_wrap_cftz_def(void) {
    CFTimeZoneRef fakeTz = cds_create_fake_cftz();
    if (fakeTz) return fakeTz;
    return cds_orig_cftz_def ? cds_orig_cftz_def() : NULL;
}

/* 2.12 dladdr wrapper — maps wrapper pointers back to genuine Apple system dylibs, hides internal addresses */
static int cds_wrap_dladdr(const void *addr, Dl_info *info);

#define CDS_MAX_OBJC_IMP_PAIRS 256
typedef struct {
    uintptr_t wrap_stripped;
    const void *orig_imp;
} CDSObjCImpMapEntry;

static CDSObjCImpMapEntry g_objc_imp_table[CDS_MAX_OBJC_IMP_PAIRS];
static uint32_t g_objc_imp_count = 0;

void cds_register_imp_pair(const void *new_imp, const void *orig_imp) {
    if (!new_imp || !orig_imp || new_imp == orig_imp) return;
    uintptr_t w = ((uintptr_t)new_imp) & 0x0000007fffffffffULL;
    uint32_t n = __atomic_load_n(&g_objc_imp_count, __ATOMIC_RELAXED);
    for (uint32_t i = 0; i < n; i++) {
        if (g_objc_imp_table[i].wrap_stripped == w) return;
    }
    if (n < CDS_MAX_OBJC_IMP_PAIRS) {
        g_objc_imp_table[n].wrap_stripped = w;
        g_objc_imp_table[n].orig_imp = orig_imp;
        __atomic_store_n(&g_objc_imp_count, n + 1, __ATOMIC_RELEASE);
    }
}

static const void *cds_map_wrapper_to_orig(const void *addr) {
    if (!addr) return NULL;
    uintptr_t needle = ((uintptr_t)addr) & 0x0000007fffffffffULL;
    struct {
        const void *wrap;
        const void *orig;
    } table[] = {
        { (const void *)&cds_wrap_uname,            (const void *)cds_orig_uname },
        { (const void *)&cds_wrap_sysctlbyname,     (const void *)cds_orig_sysctlbyname },
        { (const void *)&cds_wrap_sysctl,           (const void *)cds_orig_sysctl },
        { (const void *)&cds_wrap_sysctlnametomib,  (const void *)cds_orig_sysctlnametomib },
        { (const void *)&cds_wrap_getifaddrs,       (const void *)cds_orig_getifaddrs },
        { (const void *)&cds_wrap_cn_copy,          (const void *)cds_orig_cn_copy },
        { (const void *)&cds_wrap_cn_ifs,           (const void *)cds_orig_cn_ifs },
        { (const void *)&cds_wrap_cfnet_proxy,      (const void *)cds_orig_cfnet_proxy },
        { (const void *)&cds_wrap_lstat,            (const void *)cds_orig_lstat },
        { (const void *)&cds_wrap_stat,             (const void *)cds_orig_stat },
        { (const void *)&cds_wrap_fstatat,          (const void *)cds_orig_fstatat },
        { (const void *)&cds_wrap_access,           (const void *)cds_orig_access },
        { (const void *)&cds_wrap_faccessat,        (const void *)cds_orig_faccessat },
        { (const void *)&cds_wrap_open,             (const void *)cds_orig_open },
        { (const void *)&cds_wrap_openat,           (const void *)cds_orig_openat },
        { (const void *)&cds_wrap_fopen,            (const void *)cds_orig_fopen },
        { (const void *)&cds_wrap_readdir,          (const void *)cds_orig_readdir },
        { (const void *)&cds_wrap_connect,          (const void *)cds_orig_connect },
        { (const void *)&cds_wrap_cfbundle_get,     (const void *)cds_orig_cfbundle_get },
        { (const void *)&cds_wrap_cfbundle_dict,    (const void *)cds_orig_cfbundle_dict },
        { (const void *)&cds_wrap_mg_get,           (const void *)cds_orig_mg_get },
        { (const void *)&cds_wrap_mg_get_err,       (const void *)cds_orig_mg_get_err },
        { (const void *)&cds_wrap_lookup_symbol,    (const void *)cds_orig_lookup_symbol },
        { (const void *)&cds_wrap_image_count,      (const void *)cds_orig_image_count },
        { (const void *)&cds_wrap_get_image_name,   (const void *)cds_orig_get_image_name },
        { (const void *)&cds_wrap_get_image_header, (const void *)cds_orig_get_image_header },
        { (const void *)&cds_wrap_get_image_slide,  (const void *)cds_orig_get_image_slide },
        { (const void *)&cds_wrap_reg_add_image,    (const void *)cds_orig_reg_add_image },
        { (const void *)&cds_wrap_objc_add_loadimg, (const void *)cds_orig_objc_add_loadimg },
        { (const void *)&cds_wrap_objc_copy_imgs,   (const void *)cds_orig_objc_copy_imgs },
        { (const void *)&cds_wrap_cls_get_img,      (const void *)cds_orig_cls_get_img },
        { (const void *)&cds_wrap_task_info,        (const void *)cds_orig_task_info },
        { (const void *)&cds_wrap_host_stats64,     (const void *)cds_orig_host_stats64 },
        { (const void *)&cds_wrap_host_stats,       (const void *)cds_orig_host_stats },
        { (const void *)&cds_wrap_os_proc_avail,    (const void *)cds_orig_os_proc_avail },
        { (const void *)&cds_wrap_statfs,           (const void *)cds_orig_statfs },
        { (const void *)&cds_wrap_fstatfs,          (const void *)cds_orig_fstatfs },
        { (const void *)&cds_wrap_statvfs,          (const void *)cds_orig_statvfs },
        { (const void *)&cds_wrap_fstatvfs,         (const void *)cds_orig_fstatvfs },
        { (const void *)&cds_wrap_io_get_cls,       (const void *)cds_orig_io_get_cls },
        { (const void *)&cds_wrap_io_copy_cls,      (const void *)cds_orig_io_copy_cls },
        { (const void *)&cds_wrap_io_prop1,         (const void *)cds_orig_io_prop1 },
        { (const void *)&cds_wrap_io_prop2,         (const void *)cds_orig_io_prop2 },
        { (const void *)&cds_wrap_io_srch,          (const void *)cds_orig_io_srch },
        { (const void *)&cds_wrap_clock_gettime,    (const void *)cds_orig_clock_gettime },
        { (const void *)&cds_wrap_cftz_sys,         (const void *)cds_orig_cftz_sys },
        { (const void *)&cds_wrap_cftz_def,         (const void *)cds_orig_cftz_def },
        { (const void *)&cds_wrap_dladdr,           (const void *)cds_orig_dladdr },
    };
    for (size_t i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
        uintptr_t w = ((uintptr_t)table[i].wrap) & 0x0000007fffffffffULL;
        if (w == needle && table[i].orig != NULL) {
            return table[i].orig;
        }
    }
    uint32_t imp_n = __atomic_load_n(&g_objc_imp_count, __ATOMIC_ACQUIRE);
    for (uint32_t i = 0; i < imp_n; i++) {
        if (g_objc_imp_table[i].wrap_stripped == needle && g_objc_imp_table[i].orig_imp != NULL) {
            return g_objc_imp_table[i].orig_imp;
        }
    }
    return NULL;
}

static int cds_wrap_dladdr(const void *addr, Dl_info *info) {
    if (!cds_orig_dladdr) return 0;
    if (g_cds_cfg.enabled && addr != NULL) {
        const void *orig_fn = cds_map_wrapper_to_orig(addr);
        if (orig_fn != NULL) {
            return cds_orig_dladdr(orig_fn, info);
        }
        if (cds_is_addr_in_self(addr)) {
            if (info) memset(info, 0, sizeof(*info));
            return 0;
        }
    }
    int rc = cds_orig_dladdr(addr, info);
    if (rc != 0 && info != NULL && g_cds_cfg.enabled) {
        if ((g_cds_self_header && info->dli_fbase == g_cds_self_header) ||
            cds_is_self_image_name_str(info->dli_fname)) {
            memset(info, 0, sizeof(*info));
            return 0;
        }
    }
    return rc;
}

/* 3. Entry point */
void cds_patch_c_apis(void) {
    if (!g_cds_cfg.enabled) return;

    cds_capture_self_image_info();
    cds_decode_c_hook_tokens();

    /* Pre-populate original pointers before rebinding */
    cds_orig_uname            = uname;
    cds_orig_sysctlbyname     = sysctlbyname;
    cds_orig_sysctl           = sysctl;
    cds_orig_sysctlnametomib  = sysctlnametomib;
    cds_orig_getifaddrs       = getifaddrs;
    cds_orig_cn_copy          = CNCopyCurrentNetworkInfo;
    cds_orig_cn_ifs           = CNCopySupportedInterfaces;
    cds_orig_lstat            = lstat;
    cds_orig_stat             = stat;
    cds_orig_fstatat          = fstatat;
    cds_orig_access           = access;
    cds_orig_faccessat        = faccessat;
    cds_orig_open             = open;
    cds_orig_openat           = openat;
    cds_orig_fopen            = fopen;
    cds_orig_readdir          = readdir;
    cds_orig_connect          = connect;
    cds_orig_cfbundle_get     = CFBundleGetValueForInfoDictionaryKey;
    cds_orig_cfbundle_dict    = CFBundleGetInfoDictionary;
    cds_orig_lookup_symbol    = dlsym;
    cds_orig_image_count      = _dyld_image_count;
    cds_orig_get_image_name   = _dyld_get_image_name;
    cds_orig_get_image_header = _dyld_get_image_header;
    cds_orig_get_image_slide  = _dyld_get_image_vmaddr_slide;
    cds_orig_reg_add_image    = _dyld_register_func_for_add_image;
    cds_orig_objc_copy_imgs   = objc_copyImageNames;
    cds_orig_cls_get_img      = class_getImageName;
    cds_orig_task_info        = task_info;
    cds_orig_dladdr           = dladdr;
    cds_orig_host_stats64     = host_statistics64;
    cds_orig_host_stats       = host_statistics;
    cds_orig_statfs           = statfs;
    cds_orig_fstatfs          = fstatfs;
    cds_orig_statvfs          = statvfs;
    cds_orig_fstatvfs         = fstatvfs;
    cds_orig_clock_gettime    = clock_gettime;
    cds_orig_cftz_sys         = CFTimeZoneCopySystem;
    cds_orig_cftz_def         = CFTimeZoneCopyDefault;

    /* Compute single fixed monotonic offset synced to kern.boottime (invariant t_end - t_start) */
    if (g_cds_cfg.fakeBootTime > 0 && cds_orig_clock_gettime) {
        struct timeval now_tv;
        if (gettimeofday(&now_tv, NULL) == 0 && (int64_t)now_tv.tv_sec > g_cds_cfg.fakeBootTime + 60) {
            int64_t target_ns = ((int64_t)now_tv.tv_sec - g_cds_cfg.fakeBootTime) * 1000000000LL +
                                ((int64_t)now_tv.tv_usec * 1000LL);
            struct timespec ts_m = {0, 0};
            struct timespec ts_u = {0, 0};
            if (cds_orig_clock_gettime(CLOCK_MONOTONIC, &ts_m) == 0) {
                int64_t rm_ns = ((int64_t)ts_m.tv_sec * 1000000000LL) + (int64_t)ts_m.tv_nsec;
                g_mono_delta_ns = target_ns - rm_ns;
                g_uptime_delta_ns = g_mono_delta_ns;
                if (cds_orig_clock_gettime(CLOCK_UPTIME_RAW, &ts_u) == 0) {
                    int64_t ru_ns = ((int64_t)ts_u.tv_sec * 1000000000LL) + (int64_t)ts_u.tv_nsec;
                    g_uptime_delta_ns = target_ns - ru_ns;
                }
                g_clock_offset_ready = true;
            }
        }
    }

    /* Capture genuine physical memory size before rebinding sysctlbyname */
    {
        uint64_t real_mem = 0;
        size_t msz = sizeof(real_mem);
        if (cds_orig_sysctlbyname && cds_orig_sysctlbyname("hw.memsize", &real_mem, &msz, NULL, 0) == 0 && real_mem > 0) {
            g_real_memsize_bytes = real_mem;
        }
    }

    char mg_lib_path[64] = {0};
    CDS_DEC_BUF(mg_lib_path, K_LIB_MG);
    void *gestalt = dlopen(mg_lib_path, RTLD_LAZY);
    if (gestalt) {
        cds_orig_mg_get     = (CFTypeRef (*)(CFStringRef))cds_orig_lookup_symbol(gestalt, g_sym_mg1);
        cds_orig_mg_get_err = (CFTypeRef (*)(CFStringRef, int *))cds_orig_lookup_symbol(gestalt, g_sym_mg2);
        if (cds_orig_mg_get && g_mg_ecid[0]) {
            CFStringRef probeKey = CFStringCreateWithCString(kCFAllocatorDefault, g_mg_ecid, kCFStringEncodingUTF8);
            if (probeKey) {
                CFTypeRef probeVal = cds_orig_mg_get(probeKey);
                g_cds_cfg.callerHasMGEntitlement = (probeVal != NULL);
                if (probeVal) CFRelease(probeVal);
                CFRelease(probeKey);
            }
        }
    }

    char cfnet_lib_path[64] = {0};
    CDS_DEC_BUF(cfnet_lib_path, K_LIB_CFNET);
    void *cfnet_h = dlopen(cfnet_lib_path, RTLD_LAZY);
    if (cfnet_h && g_sym_cfnet_proxy[0]) {
        cds_orig_cfnet_proxy = (CFDictionaryRef (*)(void))cds_orig_lookup_symbol(cfnet_h, g_sym_cfnet_proxy);
    }

    char objc_lib_path[64] = {0};
    CDS_DEC_BUF(objc_lib_path, K_LIB_OBJC);
    void *objc_h = dlopen(objc_lib_path, RTLD_LAZY);
    if (objc_h && g_sym_objc_load[0]) {
        cds_orig_objc_add_loadimg = (void (*)(cds_objc_loadimg_cb_t))cds_orig_lookup_symbol(objc_h, g_sym_objc_load);
    }
    if (g_sym_os_avail[0]) {
        cds_orig_os_proc_avail = (size_t (*)(void))cds_orig_lookup_symbol(RTLD_DEFAULT, g_sym_os_avail);
    }

    char iokit_lib_path[64] = {0};
    CDS_DEC_BUF(iokit_lib_path, K_LIB_IOKIT);
    void *iokit_h = dlopen(iokit_lib_path, RTLD_LAZY);
    if (iokit_h) {
        if (g_sym_io_getcls[0]) {
            cds_orig_io_get_cls = (kern_return_t (*)(cds_io_obj_t, cds_io_name_t))cds_orig_lookup_symbol(iokit_h, g_sym_io_getcls);
        }
        if (g_sym_io_cpycls[0]) {
            cds_orig_io_copy_cls = (CFStringRef (*)(cds_io_obj_t))cds_orig_lookup_symbol(iokit_h, g_sym_io_cpycls);
        }
        if (g_sym_io_prop1[0]) {
            cds_orig_io_prop1 = (CFTypeRef (*)(cds_io_obj_t, CFStringRef, CFAllocatorRef, uint32_t))cds_orig_lookup_symbol(iokit_h, g_sym_io_prop1);
        }
        if (g_sym_io_prop2[0]) {
            cds_orig_io_prop2 = (kern_return_t (*)(cds_io_obj_t, CFMutableDictionaryRef *, CFAllocatorRef, uint32_t))cds_orig_lookup_symbol(iokit_h, g_sym_io_prop2);
        }
        if (g_sym_io_srch[0]) {
            cds_orig_io_srch = (CFTypeRef (*)(cds_io_obj_t, const char *, CFStringRef, CFAllocatorRef, uint32_t))cds_orig_lookup_symbol(iokit_h, g_sym_io_srch);
        }
    }

    struct cds_rebinding rebinds[] = {
        { "uname",                                (void *)cds_wrap_uname,            (void **)&cds_orig_uname },
        { "sysctlbyname",                         (void *)cds_wrap_sysctlbyname,     (void **)&cds_orig_sysctlbyname },
        { "sysctl",                               (void *)cds_wrap_sysctl,           (void **)&cds_orig_sysctl },
        { "sysctlnametomib",                      (void *)cds_wrap_sysctlnametomib,  (void **)&cds_orig_sysctlnametomib },
        { "getifaddrs",                           (void *)cds_wrap_getifaddrs,       (void **)&cds_orig_getifaddrs },
        { "CNCopyCurrentNetworkInfo",             (void *)cds_wrap_cn_copy,          (void **)&cds_orig_cn_copy },
        { "CNCopySupportedInterfaces",            (void *)cds_wrap_cn_ifs,           (void **)&cds_orig_cn_ifs },
        { g_sym_cfnet_proxy,                      (void *)cds_wrap_cfnet_proxy,      (void **)&cds_orig_cfnet_proxy },
        { "lstat",                                (void *)cds_wrap_lstat,            (void **)&cds_orig_lstat },
        { "stat",                                 (void *)cds_wrap_stat,             (void **)&cds_orig_stat },
        { "fstatat",                              (void *)cds_wrap_fstatat,          (void **)&cds_orig_fstatat },
        { "access",                               (void *)cds_wrap_access,           (void **)&cds_orig_access },
        { "faccessat",                            (void *)cds_wrap_faccessat,        (void **)&cds_orig_faccessat },
        { "open",                                 (void *)cds_wrap_open,             (void **)&cds_orig_open },
        { "openat",                               (void *)cds_wrap_openat,           (void **)&cds_orig_openat },
        { "fopen",                                (void *)cds_wrap_fopen,            (void **)&cds_orig_fopen },
        { "readdir",                              (void *)cds_wrap_readdir,          (void **)&cds_orig_readdir },
        { "connect",                              (void *)cds_wrap_connect,          (void **)&cds_orig_connect },
        { "CFBundleGetValueForInfoDictionaryKey", (void *)cds_wrap_cfbundle_get,     (void **)&cds_orig_cfbundle_get },
        { "CFBundleGetInfoDictionary",            (void *)cds_wrap_cfbundle_dict,    (void **)&cds_orig_cfbundle_dict },
        { g_sym_mg1,                              (void *)cds_wrap_mg_get,           (void **)&cds_orig_mg_get },
        { g_sym_mg2,                              (void *)cds_wrap_mg_get_err,       (void **)&cds_orig_mg_get_err },
        { "dlsym",                                (void *)cds_wrap_lookup_symbol,    (void **)&cds_orig_lookup_symbol },
        { "_dyld_image_count",                    (void *)cds_wrap_image_count,      (void **)&cds_orig_image_count },
        { "_dyld_get_image_name",                 (void *)cds_wrap_get_image_name,   (void **)&cds_orig_get_image_name },
        { "_dyld_get_image_header",               (void *)cds_wrap_get_image_header, (void **)&cds_orig_get_image_header },
        { "_dyld_get_image_vmaddr_slide",         (void *)cds_wrap_get_image_slide,  (void **)&cds_orig_get_image_slide },
        { "_dyld_register_func_for_add_image",    (void *)cds_wrap_reg_add_image,    (void **)&cds_orig_reg_add_image },
        { g_sym_objc_load,                        (void *)cds_wrap_objc_add_loadimg, (void **)&cds_orig_objc_add_loadimg },
        { "objc_copyImageNames",                  (void *)cds_wrap_objc_copy_imgs,   (void **)&cds_orig_objc_copy_imgs },
        { "class_getImageName",                   (void *)cds_wrap_cls_get_img,      (void **)&cds_orig_cls_get_img },
        { "task_info",                            (void *)cds_wrap_task_info,        (void **)&cds_orig_task_info },
        { "host_statistics64",                    (void *)cds_wrap_host_stats64,     (void **)&cds_orig_host_stats64 },
        { "host_statistics",                      (void *)cds_wrap_host_stats,       (void **)&cds_orig_host_stats },
        { g_sym_os_avail,                         (void *)cds_wrap_os_proc_avail,    (void **)&cds_orig_os_proc_avail },
        { "statfs",                               (void *)cds_wrap_statfs,           (void **)&cds_orig_statfs },
        { "fstatfs",                              (void *)cds_wrap_fstatfs,          (void **)&cds_orig_fstatfs },
        { "statvfs",                              (void *)cds_wrap_statvfs,          (void **)&cds_orig_statvfs },
        { "fstatvfs",                             (void *)cds_wrap_fstatvfs,         (void **)&cds_orig_fstatvfs },
        { g_sym_io_getcls,                        (void *)cds_wrap_io_get_cls,       (void **)&cds_orig_io_get_cls },
        { g_sym_io_cpycls,                        (void *)cds_wrap_io_copy_cls,      (void **)&cds_orig_io_copy_cls },
        { g_sym_io_prop1,                         (void *)cds_wrap_io_prop1,         (void **)&cds_orig_io_prop1 },
        { g_sym_io_prop2,                         (void *)cds_wrap_io_prop2,         (void **)&cds_orig_io_prop2 },
        { g_sym_io_srch,                          (void *)cds_wrap_io_srch,          (void **)&cds_orig_io_srch },
        { "clock_gettime",                        (void *)cds_wrap_clock_gettime,    (void **)&cds_orig_clock_gettime },
        { "CFTimeZoneCopySystem",                 (void *)cds_wrap_cftz_sys,         (void **)&cds_orig_cftz_sys },
        { "CFTimeZoneCopyDefault",                (void *)cds_wrap_cftz_def,         (void **)&cds_orig_cftz_def },
        { "dladdr",                               (void *)cds_wrap_dladdr,           (void **)&cds_orig_dladdr },
    };

    cds_rebind_symbols(rebinds, sizeof(rebinds) / sizeof(rebinds[0]));
}
