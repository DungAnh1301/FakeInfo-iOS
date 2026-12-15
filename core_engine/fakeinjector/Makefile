CC       ?= clang
SDK      := $(or $(IPHONEOS_SDK),$(THEOS_SDK),$(shell xcrun --sdk iphoneos --show-sdk-path 2>/dev/null))
OUT      := ../../resources/bin/FakeInjector
SRCS     := main.c resolve.c macho.c inject.c eject.c exec.c manifest.c util.c
CFLAGS   := -std=c11 -arch arm64 -miphoneos-version-min=14.0 -O2 -Wall -Wextra -Werror
LDFLAGS  := -framework CoreFoundation

.PHONY: all clean check-sdk

all: check-sdk $(OUT)

check-sdk:
	@if [ -z "$(SDK)" ] || [ ! -d "$(SDK)" ]; then \
		echo "Error: iPhoneOS SDK not found. Set IPHONEOS_SDK or THEOS_SDK." >&2; \
		exit 1; \
	fi

$(OUT): $(SRCS)
	@mkdir -p $(dir $(OUT))
	$(CC) $(CFLAGS) -isysroot "$(SDK)" $(SRCS) $(LDFLAGS) -o "$(OUT)"
	chmod 0755 "$(OUT)"
	@if command -v ldid >/dev/null 2>&1; then \
		ldid -S "$(OUT)"; \
	elif command -v codesign >/dev/null 2>&1; then \
		codesign -f -s - "$(OUT)"; \
	fi

clean:
	rm -f "$(OUT)"
