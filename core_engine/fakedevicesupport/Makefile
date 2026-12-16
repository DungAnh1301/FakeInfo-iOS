SDK       := $(shell xcrun --sdk iphoneos --show-sdk-path)
CC        := xcrun --sdk iphoneos clang
ARCH      ?= arm64
MIN_IOS   ?= 14.0

FW_DIR    := build/CoreDeviceSupport.framework
OUT_BIN   := $(FW_DIR)/CoreDeviceSupport

CFLAGS    := -arch $(ARCH) -miphoneos-version-min=$(MIN_IOS) -isysroot $(SDK) \
             -O2 -fobjc-arc -fvisibility=hidden -Wall -Wextra \
             -Wno-deprecated-declarations

LDFLAGS   := -dynamiclib -install_name @rpath/CoreDeviceSupport.framework/CoreDeviceSupport \
             -framework Foundation \
             -framework UIKit \
             -framework WebKit \
             -framework CoreTelephony \
             -framework CoreLocation \
             -framework SystemConfiguration \
             -framework CFNetwork \
             -framework Security \
             -weak_framework NetworkExtension \
             -weak_framework AppTrackingTransparency \
             -lobjc

SRCS_C    := FishHook.c
SRCS_M    := Config.m IDFV.m WebKitUA.m Hooks_C.m Hooks_ObjC.m CoreDeviceSupport.m

.PHONY: all clean verify

all: $(OUT_BIN)

$(OUT_BIN): $(SRCS_C) $(SRCS_M) Info.plist
	mkdir -p $(FW_DIR)
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRCS_C) $(SRCS_M) -o $(OUT_BIN)
	strip -x $(OUT_BIN)
	cp Info.plist $(FW_DIR)/Info.plist
	codesign -f -s - $(OUT_BIN)

verify: $(OUT_BIN)
	lipo -info $(OUT_BIN)
	otool -L $(OUT_BIN)
	@echo "=== Checking forbidden symbols ==="
	@! nm -m $(OUT_BIN) | grep -Ei "MSHook|Dobby|PSHook|substitute|ellekit"
	@echo "=== Checking forbidden strings ==="
	@! strings -a $(OUT_BIN) | grep -Ei "XoaInfo|XoaKeyChain|CydiaSubstrate|Dobby|PSHook"
	@echo "=== STATIC VERIFY PASS ==="

clean:
	rm -rf build
