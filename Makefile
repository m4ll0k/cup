# cup Makefile — debug (sanitizers), release (size-optimized), static (musl).

UNAME_S  := $(shell uname -s)
SRC      := cup.c
TARGET   := cup
DEBUG    := cup-debug

CSTD     := -std=c11 -pedantic
WARNINGS := -Wall -Wextra -Wpedantic -Wshadow -Wconversion \
            -Wstrict-prototypes -Wmissing-prototypes -Wcast-qual

SAN_FLAGS := -fsanitize=address,undefined -fno-omit-frame-pointer
SIZE_FLAGS := -ffunction-sections -fdata-sections

ifeq ($(UNAME_S),Darwin)
  GC_FLAG := -Wl,-dead_strip
else
  GC_FLAG := -Wl,--gc-sections
endif

# Default = debug build under sanitizers
all: $(DEBUG)

# Debug build: sanitizers, all warnings, no optimization
$(DEBUG): $(SRC)
	$(CC) $(CSTD) -O0 -g $(WARNINGS) $(SAN_FLAGS) -o $(DEBUG) $(SRC)

# Hardened release build: small, stripped, fortified.
release: $(SRC)
	$(CC) $(CSTD) -Os $(WARNINGS) \
	      -D_FORTIFY_SOURCE=2 -fstack-protector-strong \
	      -fno-asynchronous-unwind-tables -fno-unwind-tables \
	      $(SIZE_FLAGS) $(GC_FLAG) \
	      -o $(TARGET) $(SRC)
ifeq ($(UNAME_S),Darwin)
	strip $(TARGET)
else
	strip --strip-all $(TARGET)
endif
	@echo "size: $$(wc -c < $(TARGET)) bytes"

# Static build via musl-gcc (Linux). Or use Docker/Alpine.
static: $(SRC)
	@command -v musl-gcc >/dev/null 2>&1 || \
	  { echo "musl-gcc not found; use 'make static-docker' instead"; exit 1; }
	musl-gcc $(CSTD) -Os -static $(WARNINGS) \
	      -D_FORTIFY_SOURCE=2 -fstack-protector-strong \
	      -fno-asynchronous-unwind-tables -fno-unwind-tables \
	      $(SIZE_FLAGS) -Wl,--gc-sections \
	      -o $(TARGET)-static $(SRC)
	strip --strip-all $(TARGET)-static
	@echo "static size: $$(wc -c < $(TARGET)-static) bytes"

# Build static binary inside an Alpine container (cross-build).
static-docker: $(SRC)
	docker run --rm -v $(PWD):/src -w /src alpine:3.19 sh -c \
	  "apk add --no-cache musl-dev gcc make && \
	   gcc $(CSTD) -Os -static $(WARNINGS) \
	     -D_FORTIFY_SOURCE=2 -fstack-protector-strong \
	     -fno-asynchronous-unwind-tables -fno-unwind-tables \
	     $(SIZE_FLAGS) -Wl,--gc-sections \
	     -o $(TARGET)-static $(SRC) && \
	   strip --strip-all $(TARGET)-static && \
	   echo 'static size:' \$$(wc -c < $(TARGET)-static) 'bytes'"

# Run the test suite using the debug build.
test: $(DEBUG)
	./tests/run.sh

clean:
	rm -f $(TARGET) $(DEBUG) $(TARGET)-static
	rm -rf $(TARGET).dSYM $(DEBUG).dSYM $(TARGET)-static.dSYM

.PHONY: all release static static-docker test clean
