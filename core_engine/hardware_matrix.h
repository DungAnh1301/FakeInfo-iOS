#ifndef HARDWARE_MATRIX_H
#define HARDWARE_MATRIX_H

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <stdio.h>
#include <time.h>
#include <ctype.h>

#if defined(__GNUC__) || defined(__clang__)
#define HW_UNUSED __attribute__((unused))
#else
#define HW_UNUSED
#endif

typedef struct {
    const char *model;               // e.g. "iPhone13,2"
    const char *sale_name;           // e.g. "iPhone 12"
    const char *inter_model;         // e.g. "D53gAP"
    const char *chip;                // e.g. "T8101"
    const char *cores;               // e.g. "6"
    const char *cpul2;               // e.g. "4"
    const char *screen_w;            // UIKit bounds width pt, e.g. "390" ("375" on 12/13 mini)
    const char *screen_h;            // UIKit bounds height pt, e.g. "844" ("812" on 12/13 mini)
    const char *scale;               // UIKit scale, e.g. "3"
    const char *ram;                 // RAM GB, e.g. "4"
    int min_ios_code;                // e.g. 140100 for 14.1.0
    const char *imei_tac;            // Real 8-digit Apple GSMA TAC for this specific model
    int pos;                         // e.g. 36
    const char *udid_chip_prefix;    // 8-hex UDID chip prefix: 00008030..00008140
    int serial_format;               // 12 for pre-2021 discontinued (11 Pro / 11 PM), 10 for 2021+
    const char *serial_model_code;   // 4-char Apple config suffix for 12-char serials
    int disk_min_gb;                 // Minimum factory storage SKU: 64, 128, or 256 (15 PM / 16 PM)
    int screen_native_w;             // Physical OLED/LCD pixel width (1080 on 12/13 mini)
    int screen_native_h;             // Physical OLED/LCD pixel height (2340 on 12/13 mini)
    double screen_native_scale;      // Physical nativeScale (2.88 on 12/13 mini, 2.0/3.0 otherwise)
    double safe_area_top_pt;         // Portrait safeAreaInsets.top (0, 44, 47, 48, 50, 59, 62)
    int max_refresh_hz;              // 120 for ProMotion models, 60 otherwise
    int biometry_type;               // 1 = TouchID, 2 = FaceID
    int camera_count;                // Rear physical lens count: 1, 2, or 3
    int has_lidar;                   // 1 = rear LiDAR scanner present (12 Pro..16 Pro Max), 0 otherwise
    const char *agx_class;           // Real iOS IOGPUFamily class: AGXAcceleratorG12P..G17P
    const char *agx_metal;           // Real Metal bundle driver class: AGXMetalA13..AGXMetalG17P
    const char *agx_stats;           // Real Metal statistics class: AGXMetalStatisticsExternal*
    uint32_t cpufamily_override;     // Explicit XNU CPUFAMILY_ARM_* override (A18 TUPAI / A18 Pro TAHITI)
} DeviceModel;

typedef struct {
    const char *ver;                      // e.g. "17.5.1"
    int ver_code;                         // e.g. 170501
    const char *code;                     // e.g. "21F90"
    const char *darwin;                   // e.g. "Darwin/23.5.0"
    const char *cfnet;                    // e.g. "1496.0.7"
    int pos;                              // e.g. 138
    const char *xnu_tail;                 // Version-matched XNU build timestamp + root:xnu-.../RELEASE_ARM64_
    const char *webkit_bundle_ver;        // com.apple.WebKit CFBundleVersion (8613.* .. 8621.*)
    const char *build_code_override_ip15; // iPhone 15 series build override on 17.0..17.1 (NULL otherwise)
} IOSVersion;

typedef struct {
    const char *cc_upper;       // e.g. "US"
    const char *name;           // e.g. "AT&T"
    const char *mcc;            // e.g. "310"
    const char *mnc;            // e.g. "410"
    const char *iso_lower;      // e.g. "us"
    const char *tech;           // e.g. "CTRadioAccessTechnologyLTE"
} CarrierSpec;

static const DeviceModel g_models[] HW_UNUSED = {
    /* model        sale_name                     board     chip     cor l2  scrW   scrH   sc  ram  min_ios  imei_tac    pos udid_pfx    sf  scode   dmin natW  natH  natSc safeT  hz   bio cam lid agx_class             agx_metal       agx_stats                        cpufam_ovr */
    {"iPhone12,8", "iPhone SE (2nd generation)", "D79AP",  "T8030", "6", "4", "375", "667", "2", "3", 130400, "35649510", 30, "00008030", 10, "",      64,  750, 1334, 2.00,  0.0,  60,  1,  1,  0, "AGXAcceleratorG12P", "AGXMetalA13",  "AGXMetalStatisticsExternalA13",  0x00000000U},
    {"iPhone12,1", "iPhone 11",                  "N104AP", "T8030", "6", "4", "414", "896", "2", "4", 130000, "35656310", 31, "00008030", 10, "",      64,  828, 1792, 2.00, 48.0,  60,  2,  2,  0, "AGXAcceleratorG12P", "AGXMetalA13",  "AGXMetalStatisticsExternalA13",  0x00000000U},
    {"iPhone12,3", "iPhone 11 Pro",              "D421AP", "T8030", "6", "4", "375", "812", "3", "4", 130000, "35383510", 32, "00008030", 12, "N6Y6",  64, 1125, 2436, 3.00, 44.0,  60,  2,  3,  0, "AGXAcceleratorG12P", "AGXMetalA13",  "AGXMetalStatisticsExternalA13",  0x00000000U},
    {"iPhone12,5", "iPhone 11 Pro Max",          "D431AP", "T8030", "6", "4", "414", "896", "3", "4", 130000, "35391510", 33, "00008030", 12, "N70F",  64, 1242, 2688, 3.00, 44.0,  60,  2,  3,  0, "AGXAcceleratorG12P", "AGXMetalA13",  "AGXMetalStatisticsExternalA13",  0x00000000U},
    {"iPhone14,6", "iPhone SE (3rd generation)", "D49AP",  "T8110", "6", "4", "375", "667", "2", "4", 150400, "35234890", 34, "00008110", 10, "",      64,  750, 1334, 2.00,  0.0,  60,  1,  1,  0, "AGXAcceleratorG14P", "AGXMetalA15",  "AGXMetalStatisticsExternalA15",  0x00000000U},
    {"iPhone13,1", "iPhone 12 mini",             "D52gAP", "T8101", "6", "4", "375", "812", "3", "4", 140100, "35307111", 35, "00008101", 10, "",      64, 1080, 2340, 2.88, 50.0,  60,  2,  2,  0, "AGXAcceleratorG13P", "AGXMetalA14",  "AGXMetalStatisticsExternalA14",  0x00000000U},
    {"iPhone13,2", "iPhone 12",                  "D53gAP", "T8101", "6", "4", "390", "844", "3", "4", 140100, "35304711", 36, "00008101", 10, "",      64, 1170, 2532, 3.00, 47.0,  60,  2,  2,  0, "AGXAcceleratorG13P", "AGXMetalA14",  "AGXMetalStatisticsExternalA14",  0x00000000U},
    {"iPhone13,3", "iPhone 12 Pro",              "D53pAP", "T8101", "6", "4", "390", "844", "3", "6", 140100, "35668911", 37, "00008101", 10, "",     128, 1170, 2532, 3.00, 47.0,  60,  2,  3,  1, "AGXAcceleratorG13P", "AGXMetalA14",  "AGXMetalStatisticsExternalA14",  0x00000000U},
    {"iPhone13,4", "iPhone 12 Pro Max",          "D54pAP", "T8101", "6", "4", "428", "926", "3", "6", 140100, "35671911", 38, "00008101", 10, "",     128, 1284, 2778, 3.00, 47.0,  60,  2,  3,  1, "AGXAcceleratorG13P", "AGXMetalA14",  "AGXMetalStatisticsExternalA14",  0x00000000U},
    {"iPhone14,4", "iPhone 13 mini",             "D16AP",  "T8110", "6", "4", "375", "812", "3", "4", 150000, "35958442", 39, "00008110", 10, "",     128, 1080, 2340, 2.88, 50.0,  60,  2,  2,  0, "AGXAcceleratorG14P", "AGXMetalA15",  "AGXMetalStatisticsExternalA15",  0x00000000U},
    {"iPhone14,5", "iPhone 13",                  "D17AP",  "T8110", "6", "4", "390", "844", "3", "4", 150000, "35407368", 40, "00008110", 10, "",     128, 1170, 2532, 3.00, 47.0,  60,  2,  2,  0, "AGXAcceleratorG14P", "AGXMetalA15",  "AGXMetalStatisticsExternalA15",  0x00000000U},
    {"iPhone14,2", "iPhone 13 Pro",              "D63AP",  "T8110", "6", "4", "390", "844", "3", "6", 150000, "35156957", 41, "00008110", 10, "",     128, 1170, 2532, 3.00, 47.0, 120,  2,  3,  1, "AGXAcceleratorG14P", "AGXMetalA15",  "AGXMetalStatisticsExternalA15",  0x00000000U},
    {"iPhone14,3", "iPhone 13 Pro Max",          "D64AP",  "T8110", "6", "4", "428", "926", "3", "6", 150000, "35762469", 42, "00008110", 10, "",     128, 1284, 2778, 3.00, 47.0, 120,  2,  3,  1, "AGXAcceleratorG14P", "AGXMetalA15",  "AGXMetalStatisticsExternalA15",  0x00000000U},
    {"iPhone14,7", "iPhone 14",                  "D27AP",  "T8110", "6", "4", "390", "844", "3", "6", 160000, "35591862", 43, "00008110", 10, "",     128, 1170, 2532, 3.00, 47.0,  60,  2,  2,  0, "AGXAcceleratorG14P", "AGXMetalA15",  "AGXMetalStatisticsExternalA15",  0x00000000U},
    {"iPhone14,8", "iPhone 14 Plus",             "D28AP",  "T8110", "6", "4", "428", "926", "3", "6", 160002, "35164393", 44, "00008110", 10, "",     128, 1284, 2778, 3.00, 47.0,  60,  2,  2,  0, "AGXAcceleratorG14P", "AGXMetalA15",  "AGXMetalStatisticsExternalA15",  0x00000000U},
    {"iPhone15,2", "iPhone 14 Pro",              "D73AP",  "T8120", "6", "4", "393", "852", "3", "6", 160000, "35012098", 45, "00008120", 10, "",     128, 1179, 2556, 3.00, 59.0, 120,  2,  3,  1, "AGXAcceleratorG15P", "AGXMetalG15P", "AGXMetalStatisticsExternalG15P", 0x00000000U},
    {"iPhone15,3", "iPhone 14 Pro Max",          "D74AP",  "T8120", "6", "4", "430", "932", "3", "6", 160000, "35939952", 46, "00008120", 10, "",     128, 1290, 2796, 3.00, 59.0, 120,  2,  3,  1, "AGXAcceleratorG15P", "AGXMetalG15P", "AGXMetalStatisticsExternalG15P", 0x00000000U},
    {"iPhone15,4", "iPhone 15",                  "D37AP",  "T8120", "6", "4", "393", "852", "3", "6", 170000, "35659792", 47, "00008120", 10, "",     128, 1179, 2556, 3.00, 59.0,  60,  2,  2,  0, "AGXAcceleratorG15P", "AGXMetalG15P", "AGXMetalStatisticsExternalG15P", 0x00000000U},
    {"iPhone15,5", "iPhone 15 Plus",             "D38AP",  "T8120", "6", "4", "430", "932", "3", "6", 170000, "35415523", 48, "00008120", 10, "",     128, 1290, 2796, 3.00, 59.0,  60,  2,  2,  0, "AGXAcceleratorG15P", "AGXMetalG15P", "AGXMetalStatisticsExternalG15P", 0x00000000U},
    {"iPhone16,1", "iPhone 15 Pro",              "D83AP",  "T8130", "6", "4", "393", "852", "3", "8", 170000, "35572179", 49, "00008130", 10, "",     128, 1179, 2556, 3.00, 59.0, 120,  2,  3,  1, "AGXAcceleratorG16P", "AGXMetalG16P", "AGXMetalStatisticsExternalG16P", 0x00000000U},
    {"iPhone16,2", "iPhone 15 Pro Max",          "D84AP",  "T8130", "6", "4", "430", "932", "3", "8", 170000, "35674616", 50, "00008130", 10, "",     256, 1290, 2796, 3.00, 59.0, 120,  2,  3,  1, "AGXAcceleratorG16P", "AGXMetalG16P", "AGXMetalStatisticsExternalG16P", 0x00000000U},
    {"iPhone17,3", "iPhone 16",                  "D47AP",  "T8142", "6", "4", "393", "852", "3", "8", 180000, "35834162", 51, "00008140", 10, "",     128, 1179, 2556, 3.00, 59.0,  60,  2,  2,  0, "AGXAcceleratorG17P", "AGXMetalG17P", "AGXMetalStatisticsExternalG17P", 0x204526d0U},
    {"iPhone17,4", "iPhone 16 Plus",             "D48AP",  "T8142", "6", "4", "430", "932", "3", "8", 180000, "35270394", 52, "00008140", 10, "",     128, 1290, 2796, 3.00, 59.0,  60,  2,  2,  0, "AGXAcceleratorG17P", "AGXMetalG17P", "AGXMetalStatisticsExternalG17P", 0x204526d0U},
    {"iPhone17,1", "iPhone 16 Pro",              "D93AP",  "T8140", "6", "4", "402", "874", "3", "8", 180000, "35498532", 53, "00008140", 10, "",     128, 1206, 2622, 3.00, 62.0, 120,  2,  3,  1, "AGXAcceleratorG17P", "AGXMetalG17P", "AGXMetalStatisticsExternalG17P", 0x75d4acb9U},
    {"iPhone17,2", "iPhone 16 Pro Max",          "D94AP",  "T8140", "6", "4", "440", "956", "3", "8", 180000, "35002695", 54, "00008140", 10, "",     256, 1320, 2868, 3.00, 62.0, 120,  2,  3,  1, "AGXAcceleratorG17P", "AGXMetalG17P", "AGXMetalStatisticsExternalG17P", 0x75d4acb9U}
};
static const int g_models_count HW_UNUSED = (int)(sizeof(g_models) / sizeof(g_models[0]));

static const IOSVersion g_versions[] HW_UNUSED = {
    {"15.5",   150500, "19F77",   "Darwin/21.5.0", "1333.0.4",     103, "Thu Apr 21 21:51:27 PDT 2022; root:xnu-8020.121.3~4/RELEASE_ARM64_",         "8613.2.7.0.7",    NULL},
    {"15.6",   150600, "19G71",   "Darwin/21.6.0", "1335.0.3",     104, "Sat Jul  9 17:45:10 PDT 2022; root:xnu-8020.140.41~4/RELEASE_ARM64_",        "8613.3.9.0.16",   NULL},
    {"15.6.1", 150601, "19G82",   "Darwin/21.6.0", "1335.0.3",     105, "Tue Aug  9 19:12:04 PDT 2022; root:xnu-8020.141.5~2/RELEASE_ARM64_",         "8613.3.9.0.16",   NULL},
    {"16.0",   160000, "20A362",  "Darwin/22.0.0", "1390",         110, "Mon Aug 22 18:00:00 PDT 2022; root:xnu-8792.2.11~4/RELEASE_ARM64_",          "8614.1.25.0.30",  NULL},
    {"16.0.2", 160002, "20A380",  "Darwin/22.0.0", "1390",         111, "Fri Sep 16 20:14:12 PDT 2022; root:xnu-8792.3.9~2/RELEASE_ARM64_",           "8614.1.25.0.31",  NULL},
    {"16.1",   160100, "20B82",   "Darwin/22.1.0", "1399.4",       112, "Sun Oct  9 20:15:32 PDT 2022; root:xnu-8792.42.7~1/RELEASE_ARM64_",          "8614.2.9.0.11",   NULL},
    {"16.2",   160200, "20C65",   "Darwin/22.2.0", "1402.0.8",     114, "Fri Dec  2 20:38:22 PST 2022; root:xnu-8792.62.2~1/RELEASE_ARM64_",          "8614.3.7.0.6",    NULL},
    {"16.3",   160300, "20D47",   "Darwin/22.3.0", "1404.0.5",     116, "Thu Jan  5 20:49:18 PST 2023; root:xnu-8792.81.2~2/RELEASE_ARM64_",          "8614.4.6.0.5",    NULL},
    {"16.4",   160400, "20E247",  "Darwin/22.4.0", "1406.0.4",     118, "Mon Mar  6 20:59:28 PST 2023; root:xnu-8796.102.5~1/RELEASE_ARM64_",         "8615.1.26.0.23",  NULL},
    {"16.5",   160500, "20F66",   "Darwin/22.5.0", "1408.0.4",     123, "Mon Apr 24 21:08:15 PDT 2023; root:xnu-8796.122.4~1/RELEASE_ARM64_",         "8615.2.9.10.2",   NULL},
    {"16.5.1", 160501, "20F75",   "Darwin/22.5.0", "1408.0.4",     124, "Thu Jun  8 17:15:05 PDT 2023; root:xnu-8796.122.5~1/RELEASE_ARM64_",         "8615.2.9.10.6",   NULL},
    {"16.6",   160600, "20G75",   "Darwin/22.6.0", "1410.0.3",     125, "Wed Jul  5 18:42:10 PDT 2023; root:xnu-8796.142.1~1/RELEASE_ARM64_",         "8615.3.12.10.2",  NULL},
    {"16.6.1", 160601, "20G81",   "Darwin/22.6.0", "1410.0.3",     126, "Fri Aug 25 21:24:18 PDT 2023; root:xnu-8796.142.1.701.8~1/RELEASE_ARM64_",   "8615.3.12.10.2",  NULL},
    {"17.0",   170000, "21A329",  "Darwin/23.0.0", "1474",         127, "Sun Aug 27 20:10:42 PDT 2023; root:xnu-10002.1.13~16/RELEASE_ARM64_",        "8616.1.27.10.16", "21A326"},
    {"17.0.1", 170001, "21A340",  "Darwin/23.0.0", "1474",         128, "Sat Sep 16 19:44:10 PDT 2023; root:xnu-10002.2.8~2/RELEASE_ARM64_",          "8616.1.27.10.16", "21A342"},
    {"17.1",   170100, "21B74",   "Darwin/23.1.0", "1485",         129, "Wed Oct 18 22:15:00 PDT 2023; root:xnu-10002.41.9~6/RELEASE_ARM64_",         "8616.2.9.10.11",  "21B80"},
    {"17.1.1", 170101, "21B91",   "Darwin/23.1.0", "1485",         130, "Tue Oct 31 20:35:14 PDT 2023; root:xnu-10002.42.9~2/RELEASE_ARM64_",         "8616.2.9.10.11",  NULL},
    {"17.1.2", 170102, "21B101",  "Darwin/23.1.0", "1485",         131, "Mon Nov 20 21:05:40 PST 2023; root:xnu-10002.42.10~1/RELEASE_ARM64_",        "8616.2.9.10.13",  NULL},
    {"17.2",   170200, "21C62",   "Darwin/23.2.0", "1490.0.4",     132, "Mon Nov 27 20:18:55 PST 2023; root:xnu-10002.61.3~3/RELEASE_ARM64_",         "8617.1.17.10.9",  NULL},
    {"17.3",   170300, "21D50",   "Darwin/23.3.0", "1492.0.1",     133, "Wed Jan 10 20:48:12 PST 2024; root:xnu-10002.81.5~7/RELEASE_ARM64_",         "8617.2.4.10.7",   NULL},
    {"17.3.1", 170301, "21D61",   "Darwin/23.3.0", "1492.0.1",     134, "Wed Jan 31 21:04:30 PST 2024; root:xnu-10002.82.4~2/RELEASE_ARM64_",         "8617.2.4.10.8",   NULL},
    {"17.4",   170400, "21E219",  "Darwin/23.4.0", "1494.0.7",     135, "Tue Feb 27 20:30:00 PST 2024; root:xnu-10063.101.15~2/RELEASE_ARM64_",       "8618.1.15.10.15", NULL},
    {"17.4.1", 170401, "21E236",  "Darwin/23.4.0", "1494.0.7",     136, "Thu Mar 14 21:12:45 PDT 2024; root:xnu-10063.102.14~1/RELEASE_ARM64_",       "8618.1.15.10.15", NULL},
    {"17.5",   170500, "21F79",   "Darwin/23.5.0", "1496.0.7",     137, "Wed May  1 20:16:35 PDT 2024; root:xnu-10063.121.3~5/RELEASE_ARM64_",        "8618.2.12.10.9",  NULL},
    {"17.5.1", 170501, "21F90",   "Darwin/23.5.0", "1496.0.7",     138, "Wed May 29 19:20:00 PDT 2024; root:xnu-10063.121.3~5/RELEASE_ARM64_",        "8618.2.12.10.9",  NULL},
    {"17.6",   170600, "21G80",   "Darwin/23.6.0", "1498.700.2",   139, "Tue Jul 16 20:25:18 PDT 2024; root:xnu-10063.141.1~2/RELEASE_ARM64_",        "8618.3.11.10.5",  NULL},
    {"17.6.1", 170601, "21G93",   "Darwin/23.6.0", "1498.700.2",   140, "Thu Aug  1 21:10:44 PDT 2024; root:xnu-10063.141.1.700.5~1/RELEASE_ARM64_",  "8618.3.11.10.5",  NULL},
    {"17.7",   170700, "21H16",   "Darwin/23.6.0", "1498.700.2",   141, "Thu Sep  5 20:18:10 PDT 2024; root:xnu-10063.141.1.701.1~1/RELEASE_ARM64_",  "8618.3.11.10.7",  NULL},
    {"17.7.1", 170701, "21H216",  "Darwin/23.6.0", "1498.700.2",   142, "Thu Oct 17 20:52:14 PDT 2024; root:xnu-10063.141.1.702.7~1/RELEASE_ARM64_",  "8618.3.11.10.8",  NULL},
    {"17.7.2", 170702, "21H221",  "Darwin/23.6.0", "1498.700.2",   143, "Wed Nov 13 19:45:20 PST 2024; root:xnu-10063.141.1.702.8~1/RELEASE_ARM64_",  "8618.3.11.10.9",  NULL},
    {"18.0",   180000, "22A3354", "Darwin/24.0.0", "1568.100.1",   144, "Tue Sep  3 21:08:40 PDT 2024; root:xnu-11215.1.10~2/RELEASE_ARM64_",         "8619.1.26.30.5",  NULL},
    {"18.0.1", 180001, "22A3370", "Darwin/24.0.0", "1568.100.1",   145, "Thu Sep 26 20:14:28 PDT 2024; root:xnu-11215.2.7~2/RELEASE_ARM64_",          "8619.1.26.30.7",  NULL},
    {"18.1",   180100, "22B83",   "Darwin/24.1.0", "1568.200.51",  146, "Thu Oct 17 21:30:12 PDT 2024; root:xnu-11215.41.3~2/RELEASE_ARM64_",         "8619.2.8.10.9",   NULL},
    {"18.1.1", 180101, "22B91",   "Darwin/24.1.0", "1568.200.51",  147, "Wed Nov 13 20:05:18 PST 2024; root:xnu-11215.42.8~1/RELEASE_ARM64_",         "8619.2.8.10.10",  NULL},
    {"18.2",   180200, "22C152",  "Darwin/24.2.0", "1568.300.101", 148, "Thu Nov 14 18:10:00 PST 2024; root:xnu-11215.61.5~2/RELEASE_ARM64_",         "8620.1.16.10.11", NULL},
    {"18.2.1", 180201, "22C161",  "Darwin/24.2.0", "1568.300.101", 149, "Thu Dec 19 20:22:10 PST 2024; root:xnu-11215.62.4~1/RELEASE_ARM64_",         "8620.1.16.10.12", NULL},
    {"18.3",   180300, "22D63",   "Darwin/24.3.0", "1568.400.120", 150, "Wed Jan 15 21:08:30 PST 2025; root:xnu-11215.81.4~3/RELEASE_ARM64_",         "8620.2.4.10.5",   NULL},
    {"18.3.1", 180301, "22D72",   "Darwin/24.3.0", "1568.400.120", 151, "Tue Feb  4 20:15:44 PST 2025; root:xnu-11215.82.4~2/RELEASE_ARM64_",         "8620.2.4.10.6",   NULL},
    {"18.3.2", 180302, "22D82",   "Darwin/24.3.0", "1568.400.120", 152, "Tue Mar  4 21:10:12 PST 2025; root:xnu-11215.82.8~1/RELEASE_ARM64_",         "8620.2.4.10.7",   NULL},
    {"18.4",   180400, "22E240",  "Darwin/24.4.0", "1568.500.101", 153, "Thu Mar 20 20:40:18 PDT 2025; root:xnu-11417.101.15~2/RELEASE_ARM64_",       "8621.1.15.10.7",  NULL},
    {"18.4.1", 180401, "22E252",  "Darwin/24.4.0", "1568.500.101", 154, "Wed Apr  9 21:02:50 PDT 2025; root:xnu-11417.102.8~1/RELEASE_ARM64_",        "8621.1.15.10.8",  NULL},
    {"18.5",   180500, "22F76",   "Darwin/24.5.0", "1568.600.101", 155, "Thu May  1 20:32:15 PDT 2025; root:xnu-11417.121.6~2/RELEASE_ARM64_",        "8621.2.5.10.10",  NULL},
    {"18.6",   180600, "22G80",   "Darwin/24.6.0", "1568.700.2",   156, "Wed Jul 16 20:18:40 PDT 2025; root:xnu-11417.140.69~1/RELEASE_ARM64_",       "8621.3.11.10.3",  NULL}
};
static const int g_versions_count HW_UNUSED = (int)(sizeof(g_versions) / sizeof(g_versions[0]));

static inline int parse_ver_code(const char *v) {
    if (!v || !v[0]) return 0;
    int major = 0, minor = 0, patch = 0;
    const char *p = v;
    while (*p && !isdigit((unsigned char)*p)) p++;
    major = atoi(p);
    while (*p && isdigit((unsigned char)*p)) p++;
    if (*p == '.') {
        p++;
        minor = atoi(p);
        while (*p && isdigit((unsigned char)*p)) p++;
        if (*p == '.') {
            p++;
            patch = atoi(p);
        }
    }
    return major * 10000 + minor * 100 + patch;
}

static inline const DeviceModel *hw_find_model(const char *model_id) {
    if (!model_id || !model_id[0]) return NULL;
    for (int i = 0; i < g_models_count; i++) {
        if (strcmp(g_models[i].model, model_id) == 0) {
            return &g_models[i];
        }
    }
    return NULL;
}

static inline const IOSVersion *hw_find_version(const char *ver_str) {
    if (!ver_str || !ver_str[0]) return NULL;
    for (int i = 0; i < g_versions_count; i++) {
        if (strcmp(g_versions[i].ver, ver_str) == 0) {
            return &g_versions[i];
        }
    }
    return NULL;
}

static inline int hw_is_iphone15_series(const char *model_id) {
    if (!model_id || !model_id[0]) return 0;
    return (strcmp(model_id, "iPhone15,4") == 0 ||
            strcmp(model_id, "iPhone15,5") == 0 ||
            strcmp(model_id, "iPhone16,1") == 0 ||
            strcmp(model_id, "iPhone16,2") == 0);
}

static inline const char *hw_effective_build_code(const DeviceModel *m, const IOSVersion *v) {
    if (!v) return "21F90";
    if (m && v->build_code_override_ip15 && hw_is_iphone15_series(m->model)) {
        return v->build_code_override_ip15;
    }
    return v->code;
}

static inline uint64_t hw_select_disk_sku_bytes(int disk_min_gb, const char *model_id, uint64_t pick_bit) {
    const uint64_t k64  =  63966400512ULL;
    const uint64_t k128 = 127932801024ULL;
    const uint64_t k256 = 255865602048ULL;
    const uint64_t k512 = 511731204096ULL;
    if (disk_min_gb >= 256 ||
        (model_id && (strcmp(model_id, "iPhone16,2") == 0 || strcmp(model_id, "iPhone17,2") == 0))) {
        return ((pick_bit & 1ULL) == 0) ? k256 : k512;
    }
    if (disk_min_gb <= 64) {
        if (model_id && (strcmp(model_id, "iPhone12,3") == 0 || strcmp(model_id, "iPhone12,5") == 0)) {
            /* iPhone 11 Pro / 11 Pro Max shipped in 64GB / 256GB / 512GB SKUs (no 128GB SKU) */
            return ((pick_bit & 1ULL) == 0) ? k64 : k256;
        }
        return ((pick_bit & 1ULL) == 0) ? k64 : k128;
    }
    return ((pick_bit & 1ULL) == 0) ? k128 : k256;
}

static inline double hw_status_bar_height_for_safe_top(double safe_top) {
    if (safe_top <= 0.5) return 20.0;
    if (safe_top >= 61.5) return 62.0;
    if (safe_top >= 58.5) return 54.0;
    return safe_top;
}

static const CarrierSpec g_carriers[] HW_UNUSED = {
    {"US", "AT&T",          "310", "410", "us", "CTRadioAccessTechnologyLTE"},
    {"US", "Verizon",       "311", "480", "us", "CTRadioAccessTechnologyLTE"},
    {"US", "T-Mobile",      "310", "260", "us", "CTRadioAccessTechnologyLTE"},
    {"US", "US Cellular",   "311", "580", "us", "CTRadioAccessTechnologyLTE"},
    {"US", "Cricket",       "310", "150", "us", "CTRadioAccessTechnologyLTE"},

    {"VN", "Viettel",       "452", "04",  "vn", "CTRadioAccessTechnologyLTE"},
    {"VN", "Vinaphone",     "452", "02",  "vn", "CTRadioAccessTechnologyLTE"},
    {"VN", "Mobifone",      "452", "01",  "vn", "CTRadioAccessTechnologyLTE"},

    {"GB", "Vodafone",      "234", "15",  "gb", "CTRadioAccessTechnologyLTE"},
    {"GB", "EE",            "234", "30",  "gb", "CTRadioAccessTechnologyLTE"},
    {"GB", "O2",            "234", "10",  "gb", "CTRadioAccessTechnologyLTE"},

    {"CA", "Rogers",        "302", "720", "ca", "CTRadioAccessTechnologyLTE"},
    {"CA", "Bell",          "302", "610", "ca", "CTRadioAccessTechnologyLTE"},
    {"CA", "Telus",         "302", "220", "ca", "CTRadioAccessTechnologyLTE"},

    {"MX", "Telcel",        "334", "020", "mx", "CTRadioAccessTechnologyLTE"},
    {"MX", "Movistar",      "334", "030", "mx", "CTRadioAccessTechnologyLTE"},
    {"MX", "AT&T",          "334", "050", "mx", "CTRadioAccessTechnologyLTE"},

    {"JP", "KDDI",          "440", "50",  "jp", "CTRadioAccessTechnologyLTE"},
    {"JP", "NTT DOCOMO",    "440", "10",  "jp", "CTRadioAccessTechnologyLTE"},
    {"JP", "SoftBank",      "440", "20",  "jp", "CTRadioAccessTechnologyLTE"},

    {"SG", "Singtel",       "525", "01",  "sg", "CTRadioAccessTechnologyLTE"},
    {"SG", "StarHub",       "525", "05",  "sg", "CTRadioAccessTechnologyLTE"},

    {"DE", "Telekom.de",    "262", "01",  "de", "CTRadioAccessTechnologyLTE"},
    {"DE", "Vodafone.de",   "262", "02",  "de", "CTRadioAccessTechnologyLTE"},

    {"KR", "SKTelecom",     "450", "05",  "kr", "CTRadioAccessTechnologyLTE"},
    {"KR", "KT",            "450", "08",  "kr", "CTRadioAccessTechnologyLTE"},

    {"FR", "Orange F",      "208", "01",  "fr", "CTRadioAccessTechnologyLTE"},
    {"FR", "SFR",           "208", "10",  "fr", "CTRadioAccessTechnologyLTE"},

    {"AU", "Telstra",       "505", "01",  "au", "CTRadioAccessTechnologyLTE"},
    {"AU", "Optus",         "505", "02",  "au", "CTRadioAccessTechnologyLTE"},

    {"BR", "Vivo",          "724", "06",  "br", "CTRadioAccessTechnologyLTE"},
    {"BR", "Claro BR",      "724", "05",  "br", "CTRadioAccessTechnologyLTE"},

    {"TH", "AIS",           "520", "01",  "th", "CTRadioAccessTechnologyLTE"},
    {"TH", "TrueMove H",    "520", "04",  "th", "CTRadioAccessTechnologyLTE"},

    {"TW", "Chunghwa",      "466", "92",  "tw", "CTRadioAccessTechnologyLTE"},
    {"TW", "Taiwan Mobile", "466", "97",  "tw", "CTRadioAccessTechnologyLTE"},

    {"PH", "Globe",         "515", "02",  "ph", "CTRadioAccessTechnologyLTE"},
    {"PH", "Smart",         "515", "03",  "ph", "CTRadioAccessTechnologyLTE"}
};
static const int g_carriers_count HW_UNUSED = (int)(sizeof(g_carriers) / sizeof(g_carriers[0]));

static const char *g_first_names[] HW_UNUSED = {
    "Amare", "Jameson", "Lizbeth", "Ezra", "Emma", "Olivia", "Bronson", "Dennis",
    "Megan", "Tyson", "Leslie", "Nayeli", "Carley", "Ayaan", "Bristol", "Catherine",
    "Lilyanna", "Maximilian", "Edward", "Kendrick", "Kaylin", "Clarissa", "Deanna",
    "Jamie", "Logan", "Harper", "Elijah", "Sofia", "Lucas", "Amelia", "Mason",
    "Evelyn", "Ethan", "Abigail", "Aiden", "Emily", "Jackson", "Madison", "Caleb",
    "Scarlett", "Nathan", "Victoria", "Dylan", "Grace"
};
static const int g_first_names_count HW_UNUSED = (int)(sizeof(g_first_names) / sizeof(g_first_names[0]));

static const char *g_apple_mac_ouis[] HW_UNUSED = {
    "60:93:16", "3c:22:fb", "28:ff:3c", "f4:0f:24", "9c:20:7b", "ac:bc:32"
};
static const int g_apple_mac_ouis_count HW_UNUSED = (int)(sizeof(g_apple_mac_ouis) / sizeof(g_apple_mac_ouis[0]));

static inline uint32_t hw_rand_u32(uint32_t bound) {
    uint32_t r = arc4random();
    return bound > 0 ? (r % bound) : r;
}

static inline const CarrierSpec *pick_random_carrier_for_country(const char *cc) {
    const CarrierSpec *matches[16];
    int m_cnt = 0;
    if (cc && cc[0]) {
        for (int i = 0; i < g_carriers_count && m_cnt < 16; i++) {
            if (strcasecmp(g_carriers[i].cc_upper, cc) == 0) {
                matches[m_cnt++] = &g_carriers[i];
            }
        }
    }
    if (m_cnt > 0) {
        return matches[hw_rand_u32((uint32_t)m_cnt)];
    }
    // Fallback to US carriers if country not mapped
    for (int i = 0; i < g_carriers_count && m_cnt < 16; i++) {
        if (strcmp(g_carriers[i].cc_upper, "US") == 0) {
            matches[m_cnt++] = &g_carriers[i];
        }
    }
    return (m_cnt > 0) ? matches[hw_rand_u32((uint32_t)m_cnt)] : &g_carriers[0];
}

// Helper: Luhn 15-digit IMEI + XoaInfo spaced formatting ("35 234890 353515 4")
static inline void generate_formatted_imei(const char *tac_prefix, char *out_spaced, char *out_raw15) {
    char buf[16] = {0};
    int len = tac_prefix ? (int)strlen(tac_prefix) : 0;
    if (len > 8) len = 8;
    if (len > 0) memcpy(buf, tac_prefix, (size_t)len);
    for (int i = len; i < 14; i++) {
        buf[i] = '0' + (char)hw_rand_u32(10);
    }
    int sum = 0;
    for (int i = 0; i < 14; i++) {
        int d = buf[i] - '0';
        if (i % 2 == 1) {
            d *= 2;
            if (d > 9) d -= 9;
        }
        sum += d;
    }
    int check = (10 - (sum % 10)) % 10;
    buf[14] = '0' + (char)check;
    buf[15] = '\0';

    if (out_raw15) strcpy(out_raw15, buf);
    if (out_spaced) {
        snprintf(out_spaced, 32, "%.2s %.6s %.6s %.1s", buf, buf + 2, buf + 8, buf + 14);
    }
}

// Helper: Apple 10-char Serial Number (2021+ randomized format, omits I/O/Q/U)
static inline void generate_apple_serial_10(char *out_serial) {
    static const char valid_chars[] = "0123456789ABCDEFGHJKLMNPRSTVWXYZ";
    int n = (int)sizeof(valid_chars) - 1;
    for (int i = 0; i < 10; i++) {
        out_serial[i] = valid_chars[hw_rand_u32((uint32_t)n)];
    }
    out_serial[10] = '\0';
}

// Helper: Apple 12-char legacy Serial Number (PPPYWUUUMMMM for pre-2021 discontinued models)
static inline void generate_apple_serial_12(const char *model_code4, char *out_serial) {
    static const char * const factories[] = { "F17", "C39", "DNP", "FK1", "G6T" };
    static const char half_years[] = "ZCD"; /* 2019 H2, 2020 H1, 2020 H2 */
    static const char weeks[] = "123456789CDFGHJKLMNPQRTVWXY";
    static const char unit_chars[] = "0123456789ABCDEFGHJKLMNPQRSTUVWXYZ";
    const char *fac = factories[hw_rand_u32(5)];
    char hy = half_years[hw_rand_u32(3)];
    char wk = weeks[hw_rand_u32((uint32_t)(sizeof(weeks) - 1))];
    char u0 = unit_chars[hw_rand_u32((uint32_t)(sizeof(unit_chars) - 1))];
    char u1 = unit_chars[hw_rand_u32((uint32_t)(sizeof(unit_chars) - 1))];
    char u2 = unit_chars[hw_rand_u32((uint32_t)(sizeof(unit_chars) - 1))];
    const char *mc = (model_code4 && strlen(model_code4) == 4) ? model_code4 : "N6Y6";
    snprintf(out_serial, 16, "%s%c%c%c%c%c%s", fac, hy, wk, u0, u1, u2, mc);
}

static inline void generate_serial_for_model(const DeviceModel *m, char *out_serial) {
    if (m && m->serial_format == 12) {
        generate_apple_serial_12(m->serial_model_code, out_serial);
    } else {
        generate_apple_serial_10(out_serial);
    }
}

// Helper: Modern 25-char Apple Silicon UDID (<8-hex-chip>-00<14-hex-ECID>, uppercase)
static inline void generate_udid_25(const DeviceModel *m, const char *ecid_hex14, char *out_udid, size_t out_sz) {
    const char *pfx = (m && m->udid_chip_prefix && strlen(m->udid_chip_prefix) == 8)
        ? m->udid_chip_prefix
        : "00008110";
    char ebuf[16] = {0};
    if (ecid_hex14 && strlen(ecid_hex14) == 14) {
        for (int i = 0; i < 14; i++) {
            ebuf[i] = (char)toupper((unsigned char)ecid_hex14[i]);
        }
        ebuf[14] = '\0';
    } else {
        static const char hex_u[] = "0123456789ABCDEF";
        ebuf[0] = hex_u[1 + hw_rand_u32(15)];
        for (int i = 1; i < 14; i++) {
            ebuf[i] = hex_u[hw_rand_u32(16)];
        }
        ebuf[14] = '\0';
    }
    snprintf(out_udid, out_sz, "%s-00%s", pfx, ebuf);
}

// Helper: Apple MAC Triplet (Wi-Fi, Bluetooth = +1, IO = +2)
static inline void generate_apple_mac_triplet(char *wifi, char *bt, char *io) {
    const char *oui = g_apple_mac_ouis[hw_rand_u32((uint32_t)g_apple_mac_ouis_count)];
    unsigned int b4 = 1 + hw_rand_u32(0xee);
    unsigned int b5 = 1 + hw_rand_u32(0xee);
    unsigned int b6 = 0x10 + hw_rand_u32(0xdb);
    if (wifi) snprintf(wifi, 32, "%s:%02x:%02x:%02x", oui, b4, b5, b6);
    if (bt)   snprintf(bt,   32, "%s:%02x:%02x:%02x", oui, b4, b5, (b6 + 1) & 0xFF);
    if (io)   snprintf(io,   32, "%s:%02x:%02x:%02x", oui, b4, b5, (b6 + 2) & 0xFF);
}

// Helper: Random lowercase hex string of length `len` (e.g. 40 for PROIDHEX)
static inline void generate_hex_lower(char *out, int len) {
    static const char hex[] = "0123456789abcdef";
    for (int i = 0; i < len; i++) {
        out[i] = hex[hw_rand_u32(16)];
    }
    out[len] = '\0';
}

// Helper: Random uppercase UUID v4
static inline void generate_uuid_upper(char *out_uuid) {
    uint32_t a = arc4random();
    uint32_t b = arc4random();
    uint32_t c = arc4random();
    uint32_t d = arc4random();
    snprintf(out_uuid, 40, "%08X-%04X-4%03X-%04X-%04X%08X",
        a,
        (unsigned int)(b & 0xFFFF),
        (unsigned int)((b >> 16) & 0x0FFF),
        (unsigned int)(((c & 0x3FFF) | 0x8000)),
        (unsigned int)((c >> 16) & 0xFFFF),
        d);
}

#endif
