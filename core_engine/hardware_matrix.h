#ifndef HARDWARE_MATRIX_H
#define HARDWARE_MATRIX_H

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <stdio.h>
#include <time.h>
#include <ctype.h>

typedef struct {
    const char *model;          // e.g. "iPhone13,2"
    const char *sale_name;      // e.g. "iPhone 12"
    const char *inter_model;    // e.g. "D53gAP"
    const char *chip;           // e.g. "T8101"
    const char *cores;          // e.g. "6"
    const char *cpul2;          // e.g. "4"
    const char *screen_w;       // e.g. "390"
    const char *screen_h;       // e.g. "844"
    const char *scale;          // e.g. "3"
    const char *ram;            // e.g. "4"
    int min_ios_code;           // e.g. 140100 for 14.1.0
    const char *tac;            // 8 digits TAC IMEI
    int pos;                    // e.g. 36
} DeviceModel;

typedef struct {
    const char *ver;            // e.g. "17.5.1"
    int ver_code;               // e.g. 170501
    const char *code;           // e.g. "21F90"
    const char *darwin;         // e.g. "Darwin/23.5.0"
    const char *cfnet;          // e.g. "1496.0.7"
    int pos;                    // e.g. 138
} IOSVersion;

typedef struct {
    const char *cc_upper;       // e.g. "US"
    const char *name;           // e.g. "AT&T"
    const char *mcc;            // e.g. "310"
    const char *mnc;            // e.g. "410"
    const char *iso_lower;      // e.g. "us"
    const char *tech;           // e.g. "CTRadioAccessTechnologyLTE"
} CarrierSpec;

static const DeviceModel g_models[] = {
    {"iPhone12,8", "iPhone SE (2nd generation)", "D79AP",  "T8030", "6", "4", "375", "667", "2", "3", 130400, "35678911", 30},
    {"iPhone12,1", "iPhone 11",                  "N104AP", "T8030", "6", "4", "414", "896", "2", "4", 130000, "35681211", 31},
    {"iPhone12,3", "iPhone 11 Pro",              "D421AP", "T8030", "6", "4", "375", "812", "3", "4", 130000, "35681311", 32},
    {"iPhone12,5", "iPhone 11 Pro Max",          "D431AP", "T8030", "6", "4", "414", "896", "3", "4", 130000, "35681411", 33},
    {"iPhone14,6", "iPhone SE (3rd generation)", "D49AP",  "T8110", "6", "4", "375", "667", "2", "4", 150400, "35123412", 34},
    {"iPhone13,1", "iPhone 12 mini",             "D52gAP", "T8101", "6", "4", "360", "780", "3", "4", 140100, "35061198", 35},
    {"iPhone13,2", "iPhone 12",                  "D53gAP", "T8101", "6", "4", "390", "844", "3", "4", 140100, "35061198", 36},
    {"iPhone13,3", "iPhone 12 Pro",              "D53pAP", "T8101", "6", "4", "390", "844", "3", "6", 140100, "35061198", 37},
    {"iPhone13,4", "iPhone 12 Pro Max",          "D54pAP", "T8101", "6", "4", "428", "926", "3", "6", 140100, "35061198", 38},
    {"iPhone14,4", "iPhone 13 mini",             "D16AP",  "T8110", "6", "4", "360", "780", "3", "4", 150000, "35389113", 39},
    {"iPhone14,5", "iPhone 13",                  "D17AP",  "T8110", "6", "4", "390", "844", "3", "4", 150000, "35389213", 40},
    {"iPhone14,2", "iPhone 13 Pro",              "D63AP",  "T8110", "6", "4", "390", "844", "3", "6", 150000, "35389313", 41},
    {"iPhone14,3", "iPhone 13 Pro Max",          "D64AP",  "T8110", "6", "4", "428", "926", "3", "6", 150000, "35389413", 42},
    {"iPhone14,7", "iPhone 14",                  "D27AP",  "T8110", "6", "4", "390", "844", "3", "6", 160000, "35411114", 43},
    {"iPhone14,8", "iPhone 14 Plus",             "D28AP",  "T8110", "6", "4", "428", "926", "3", "6", 160000, "35411214", 44},
    {"iPhone15,2", "iPhone 14 Pro",              "D73AP",  "T8120", "6", "4", "393", "852", "3", "6", 160000, "35411314", 45},
    {"iPhone15,3", "iPhone 14 Pro Max",          "D74AP",  "T8120", "6", "4", "430", "932", "3", "6", 160000, "35411414", 46},
    {"iPhone15,4", "iPhone 15",                  "D37AP",  "T8120", "6", "4", "393", "852", "3", "6", 170000, "35722115", 47},
    {"iPhone15,5", "iPhone 15 Plus",             "D38AP",  "T8120", "6", "4", "430", "932", "3", "6", 170000, "35722215", 48},
    {"iPhone16,1", "iPhone 15 Pro",              "D83AP",  "T8130", "6", "4", "393", "852", "3", "8", 170000, "35722315", 49},
    {"iPhone16,2", "iPhone 15 Pro Max",          "D84AP",  "T8130", "6", "4", "430", "932", "3", "8", 170000, "35722415", 50},
    {"iPhone17,3", "iPhone 16",                  "D47AP",  "T8140", "6", "4", "393", "852", "3", "8", 180000, "35899116", 51},
    {"iPhone17,4", "iPhone 16 Plus",             "D48AP",  "T8140", "6", "4", "430", "932", "3", "8", 180000, "35899216", 52},
    {"iPhone17,1", "iPhone 16 Pro",              "D93AP",  "T8140", "6", "4", "402", "874", "3", "8", 180000, "35899316", 53},
    {"iPhone17,2", "iPhone 16 Pro Max",          "D94AP",  "T8140", "6", "4", "440", "956", "3", "8", 180000, "35899416", 54}
};
static const int g_models_count = sizeof(g_models) / sizeof(g_models[0]);

static const IOSVersion g_versions[] = {
    {"15.5",   150500, "19F77",   "Darwin/21.5.0", "1333.0.4",    103},
    {"15.6",   150600, "19G71",   "Darwin/21.6.0", "1335.0.3",    104},
    {"15.6.1", 150601, "19G82",   "Darwin/21.6.0", "1335.0.3",    105},
    {"16.0",   160000, "20A362",  "Darwin/22.0.0", "1404.0.5",    110},
    {"16.1",   160100, "20B82",   "Darwin/22.1.0", "1406.0.2",    112},
    {"16.2",   160200, "20C65",   "Darwin/22.2.0", "1408.0.4",    114},
    {"16.3",   160300, "20D47",   "Darwin/22.3.0", "1408.0.4",    116},
    {"16.4",   160400, "20E247",  "Darwin/22.4.0", "1440.0.6",    118},
    {"16.5",   160500, "20F66",   "Darwin/22.5.0", "1408.0.4",    123},
    {"16.5.1", 160501, "20F75",   "Darwin/22.5.0", "1408.0.4",    124},
    {"16.6",   160600, "20G75",   "Darwin/22.6.0", "1408.0.4",    125},
    {"16.6.1", 160601, "20G81",   "Darwin/22.6.0", "1408.0.4",    126},
    {"17.0",   170000, "21A329",  "Darwin/23.0.0", "1474",        127},
    {"17.0.1", 170001, "21A340",  "Darwin/23.0.0", "1474",        128},
    {"17.1",   170100, "21B74",   "Darwin/23.1.0", "1485",        129},
    {"17.1.1", 170101, "21B91",   "Darwin/23.1.0", "1485",        130},
    {"17.1.2", 170102, "21B101",  "Darwin/23.1.0", "1485",        131},
    {"17.2",   170200, "21C62",   "Darwin/23.2.0", "1490.0.4",    132},
    {"17.3",   170300, "21D50",   "Darwin/23.3.0", "1492.0.1",    133},
    {"17.3.1", 170301, "21D61",   "Darwin/23.3.0", "1492.0.1",    134},
    {"17.4",   170400, "21E219",  "Darwin/23.4.0", "1494.0.7",    135},
    {"17.4.1", 170401, "21E236",  "Darwin/23.4.0", "1494.0.7",    136},
    {"17.5",   170500, "21F79",   "Darwin/23.5.0", "1496.0.7",    137},
    {"17.5.1", 170501, "21F90",   "Darwin/23.5.0", "1496.0.7",    138},
    {"17.6",   170600, "21G80",   "Darwin/23.6.0", "1498.700.2",  139},
    {"17.6.1", 170601, "21G93",   "Darwin/23.6.0", "1498.700.2",  140},
    {"17.7",   170700, "21H16",   "Darwin/23.6.0", "1498.700.2",  141},
    {"17.7.1", 170701, "21H216",  "Darwin/23.6.0", "1498.700.2",  142},
    {"17.7.2", 170702, "21H221",  "Darwin/23.6.0", "1498.700.2",  143},
    {"18.0",   180000, "22A3354", "Darwin/24.0.0", "1568.100.1",  144},
    {"18.0.1", 180001, "22A3370", "Darwin/24.0.0", "1568.100.1",  145},
    {"18.1",   180100, "22B83",   "Darwin/24.1.0", "1568.200.51", 146},
    {"18.1.1", 180101, "22B91",   "Darwin/24.1.0", "1568.200.51", 147},
    {"18.2",   180200, "22C152",  "Darwin/24.2.0", "1568.300.101",148},
    {"18.2.1", 180201, "22C161",  "Darwin/24.2.0", "1568.300.101",149},
    {"18.3",   180300, "22D63",   "Darwin/24.3.0", "1568.400.120",150},
    {"18.3.1", 180301, "22D72",   "Darwin/24.3.0", "1568.400.120",151},
    {"18.3.2", 180302, "22D82",   "Darwin/24.3.0", "1568.400.120",152},
    {"18.4",   180400, "22E240",  "Darwin/24.4.0", "1568.500.101",153},
    {"18.4.1", 180401, "22E252",  "Darwin/24.4.0", "1568.500.101",154},
    {"18.5",   180500, "22F76",   "Darwin/24.5.0", "1568.600.101",155},
    {"18.6",   180600, "22G86",   "Darwin/24.6.0", "1568.700.101",156}
};
static const int g_versions_count = sizeof(g_versions) / sizeof(g_versions[0]);

static int parse_ver_code(const char *v) {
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

static const CarrierSpec g_carriers[] = {
    {"US", "AT&T",          "310", "410", "us", "CTRadioAccessTechnologyLTE"},
    {"US", "Verizon",       "310", "260", "us", "CTRadioAccessTechnologyLTE"},
    {"US", "T-Mobile",      "310", "260", "us", "CTRadioAccessTechnologyLTE"},
    {"US", "Sprint",        "312", "260", "us", "CTRadioAccessTechnologyLTE"},
    {"US", "C Spire",       "311", "230", "us", "CTRadioAccessTechnologyCDMAEVDORevA"},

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
static const int g_carriers_count = sizeof(g_carriers) / sizeof(g_carriers[0]);

static const char *g_first_names[] = {
    "Amare", "Jameson", "Lizbeth", "Ezra", "Emma", "Olivia", "Bronson", "Dennis",
    "Megan", "Tyson", "Leslie", "Nayeli", "Carley", "Ayaan", "Bristol", "Catherine",
    "Lilyanna", "Maximilian", "Edward", "Kendrick", "Kaylin", "Clarissa", "Deanna",
    "Jamie", "Logan", "Harper", "Elijah", "Sofia", "Lucas", "Amelia", "Mason",
    "Evelyn", "Ethan", "Abigail", "Aiden", "Emily", "Jackson", "Madison", "Caleb",
    "Scarlett", "Nathan", "Victoria", "Dylan", "Grace"
};
static const int g_first_names_count = sizeof(g_first_names) / sizeof(g_first_names[0]);

static const char *g_apple_mac_ouis[] = {
    "60:93:16", "3c:22:fb", "28:ff:3c", "f4:0f:24", "9c:20:7b", "ac:bc:32"
};
static const int g_apple_mac_ouis_count = sizeof(g_apple_mac_ouis) / sizeof(g_apple_mac_ouis[0]);

static uint32_t hw_rand_u32(uint32_t bound) {
    uint32_t r = arc4random();
    return bound > 0 ? (r % bound) : r;
}

static const CarrierSpec *pick_random_carrier_for_country(const char *cc) {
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

// Helper: Luhn 15-digit IMEI + XoaInfo spaced formatting ("35 061198 353515 4")
static void generate_formatted_imei(const char *tac_prefix, char *out_spaced, char *out_raw15) {
    char buf[16] = {0};
    int len = tac_prefix ? (int)strlen(tac_prefix) : 0;
    if (len > 8) len = 8;
    if (len > 0) memcpy(buf, tac_prefix, len);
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

// Helper: Apple 10-char Serial Number (modern randomized format, omits I/O/Q/U)
static void generate_apple_serial_10(char *out_serial) {
    static const char valid_chars[] = "0123456789ABCDEFGHJKLMNPRSTVWXYZ";
    int n = (int)sizeof(valid_chars) - 1;
    for (int i = 0; i < 10; i++) {
        out_serial[i] = valid_chars[hw_rand_u32((uint32_t)n)];
    }
    out_serial[10] = '\0';
}

// Helper: Apple MAC Triplet (Wi-Fi, Bluetooth = +1, IO = +2)
static void generate_apple_mac_triplet(char *wifi, char *bt, char *io) {
    const char *oui = g_apple_mac_ouis[hw_rand_u32((uint32_t)g_apple_mac_ouis_count)];
    unsigned int b4 = 1 + hw_rand_u32(0xee);
    unsigned int b5 = 1 + hw_rand_u32(0xee);
    unsigned int b6 = 0x10 + hw_rand_u32(0xdb);
    if (wifi) snprintf(wifi, 32, "%s:%02x:%02x:%02x", oui, b4, b5, b6);
    if (bt)   snprintf(bt,   32, "%s:%02x:%02x:%02x", oui, b4, b5, (b6 + 1) & 0xFF);
    if (io)   snprintf(io,   32, "%s:%02x:%02x:%02x", oui, b4, b5, (b6 + 2) & 0xFF);
}

// Helper: Random lowercase hex string of length `len` (e.g. 40 for UDID/PROIDHEX)
static void generate_hex_lower(char *out, int len) {
    static const char hex[] = "0123456789abcdef";
    for (int i = 0; i < len; i++) {
        out[i] = hex[hw_rand_u32(16)];
    }
    out[len] = '\0';
}

// Helper: Random uppercase UUID v4
static void generate_uuid_upper(char *out_uuid) {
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
