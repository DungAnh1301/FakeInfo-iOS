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
    bool optBlockUDP;

    /* Device / OS */
    char fakeModel[64];         /* e.g. iPhone16,2 */
    char fakeInterModel[64];    /* e.g. D84AP */
    char fakeSaleName[64];      /* e.g. iPhone 15 Pro Max */
    char fakeVersion[32];       /* e.g. 17.2 */
    char fakeVersionCode[32];   /* e.g. 21C62 */
    char fakeDarwin[64];        /* e.g. Darwin/23.2.0 */
    char fakeDarwinRel[32];     /* e.g. 23.2.0 */
    char fakeDarwinStr[256];    /* e.g. Darwin Kernel Version 23.2.0: ... */
    char fakeName[128];         /* e.g. Natalya's iPhone */
    int64_t fakeBootTime;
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
    char fakeCPUPlatform[32];   /* e.g. T8130 */
    double fakeScreenWidth;
    double fakeScreenHeight;
    double fakeScreenScale;

    /* Battery / TimeZone / Location */
    float fakeBatteryLevel;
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
    char fakeMEID[64];
    int64_t fakeECID;
    char fakeECIDHEX[32];
    char fakeWifiMac[32];
    char fakeBlueMac[32];
    char fakePlatformUUID[64];
    char fakeSession[64];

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
} CDSConfig;

extern CDSConfig g_cds_cfg;

void cds_load_config_once(void);
bool cds_is_path_denied(const char *path);

#ifdef __cplusplus
}
#endif

#endif /* CDS_CONFIG_H */
