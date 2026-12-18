#ifndef CDS_CONFIG_H
#define CDS_CONFIG_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define CDS_MAX_DENY_PATHS 256

typedef struct {
    bool loaded;
    bool enabled;

    /* Feature flags */
    bool optFakeVersion;
    bool optFakeModel;
    bool optFakeName;
    bool optFakeCarrier;
    bool optFakeTimeZone;
    bool optFakeLocale;
    bool optFakeLanguage;
    bool optFakeLocation;
    bool optFakeScreenSize;
    bool optFakeFullScreen;
    bool optBlockUDP;

    /* Device / OS */
    char fakeModel[64];         /* e.g. iPhone17,2 */
    char fakeInterModel[64];    /* e.g. D94AP */
    char fakeSaleName[64];      /* e.g. iPhone 16 Pro Max */
    char fakeVersion[32];       /* e.g. 18.6 */
    char fakeVersionCode[32];   /* e.g. 22G80 */
    char fakeDarwin[64];        /* e.g. Darwin/24.6.0 */
    char fakeDarwinRel[32];     /* e.g. 24.6.0 */
    char fakeDarwinStr[256];    /* e.g. Darwin Kernel Version 24.6.0: ... RELEASE_ARM64_T8140 */
    char fakeName[128];         /* e.g. Evelyn's iPhone */
    int64_t fakeBootTime;
    int64_t fakeInstallTime;
    int32_t fakeInstallNsec;
    int majorVer;
    int minorVer;
    int patchVer;

    /* CPU / RAM / Screen */
    int32_t fakeCPUCores;
    int32_t fakeCPUType;
    int32_t fakeCPUSubType;
    int64_t fakeCPUl2MB;
    int64_t fakeCPUldKB;
    int64_t fakeCPUliKB;
    int64_t fakeMemoryGB;
    uint64_t fakeMemBytes;
    char fakeCPUPlatform[32];   /* e.g. T8140 */
    double fakeScreenWidth;
    double fakeScreenHeight;
    double fakeScreenScale;
    double fakeScreenNativeW;
    double fakeScreenNativeH;
    double fakeScreenNativeScale;
    double fakeSafeAreaTop;
    double fakeStatusBarHeight;
    int32_t fakeMaxRefreshHz;
    int32_t fakeBiometryType;
    int32_t fakeCameraCount;
    bool fakeHasLiDAR;
    uint32_t fakeCPUFamilyOverride;
    char fakeAGXClass[40];
    char fakeAGXMetal[40];
    char fakeAGXStats[48];

    /* Virtual APFS disk capacity & f_fsid derived from fakeUDID */
    uint64_t fakeDiskTotalBytes;
    uint64_t fakeDiskFreeBytes;
    int32_t fakeFsid0;
    int32_t fakeFsid1;

    /* Battery / Brightness / Audio / TimeZone / Location */
    float fakeBatteryLevel;
    float fakeBrightness;
    float fakeAudioVolume;
    int32_t fakeBatteryState;
    char fakeTimeZoneID[64];    /* e.g. America/New_York */
    int32_t fakeTimeZoneSec;
    double fakeLat;
    double fakeLon;

    /* Carrier / Network / Wi-Fi */
    char fakeCarrier[64];
    char fakeCarrierCountry[16];
    char fakeCarrierNetwork[16];
    char fakeCarrierISO[16];
    char fakeCarrierAccTech[64];
    char fakeIPv4[32];
    char fakeIPv4Mask[32];
    char fakeIPv6[64];
    char fakeIPawdv6[64];
    char fakeSSID[128];
    char fakeBSSID[32];

    /* Hardware IDs (MobileGestalt) */
    char fakeSerial[64];
    char fakeUDID[64];
    char fakeIMEI[64];
    char fakeIMEI2[64];
    char fakeIMEIRaw[32];
    char fakeIMEI2Raw[32];
    char fakeMEID[64];
    int64_t fakeECID;
    char fakeECIDHEX[32];
    char fakeWifiMac[32];
    char fakeBlueMac[32];
    char fakePlatformUUID[64];
    char fakeSession[64];
    bool callerHasMGEntitlement;

    /* CFNetwork / WebKit */
    char fakeCFNetwork[32];
    char fakeAppleWebKit[32];
    char fakeUserAgent[512];
    char fakeWebViewUA[256];
    char fakeVerUnderscored[32];

    /* Paths-deny */
    char denyPaths[CDS_MAX_DENY_PATHS][160];
    int denyPathCount;

    /* Config directory inside app container (for IDFV persistence) */
    char configDirPath[512];
    char savedIDFV[64];
} CDSConfig;

extern CDSConfig g_cds_cfg;
extern const void *g_cds_self_header;
extern uintptr_t g_cds_self_vm_start;
extern uintptr_t g_cds_self_vm_end;
extern char g_cds_self_path[512];

void cds_load_config_once(void);
void cds_capture_self_image_info(void);
bool cds_is_addr_in_self(const void *addr);
bool cds_is_app_caller(const void *ret_addr);
bool cds_is_self_image_name_str(const char *name);

bool cds_is_path_denied(const char *path);
bool cds_is_hidden_entry_name(const char *name);
bool cds_is_hidden_path(const char *path);

bool cds_is_system_version_plist_path(const char *path);
const char *cds_ensure_virtual_sysver_plist(void);
bool cds_resolve_clean_macho_backup(const char *path, char *out_bak, size_t out_sz);
void cds_begin_internal_bak_read(void);
void cds_end_internal_bak_read(void);
bool cds_is_app_container_or_bundle_path(const char *path);
int32_t cds_cpufamily_for_profile(void);
uint64_t cds_fnv1a64(const char *seed, const char *salt);

#ifdef __cplusplus
}
#endif

#endif /* CDS_CONFIG_H */
