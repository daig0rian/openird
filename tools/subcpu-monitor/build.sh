#!/bin/sh
# Build the sub-CPU P1 monitor into a raw image (monitor.bin) to dd at phys
# 0x30000.  Uses the same GPL nolibc MIPS BE cross as the kernel build.
#   CROSS=<prefix> overrides (default: the kernel toolchain, else mips-linux-).
set -e
cd "$(dirname "$0")"

CROSS="${CROSS:-}"
if [ -z "$CROSS" ]; then
	for p in \
		"$HOME"/.cache/openird*/toolchain/gcc-4.9.4-nolibc/mips-linux/bin/mips-linux- \
		/opt/gcc-4.9.4-nolibc/mips-linux/bin/mips-linux- \
		gcc-4.9.4-nolibc/mips-linux/bin/mips-linux-; do
		if command -v "${p}gcc" >/dev/null 2>&1; then CROSS="$p"; break; fi
	done
	[ -z "$CROSS" ] && CROSS=mips-linux-
fi
echo "CROSS=$CROSS"

CFLAGS="-EB -march=mips32r2 -mabi=32 -msoft-float -mno-abicalls -fno-pic -G0 \
	-ffreestanding -nostdlib -nostartfiles -fno-builtin -Wall -Wextra"

"${CROSS}gcc" $CFLAGS -c monitor.S -o monitor.o
"${CROSS}ld" -EB -T monitor.ld monitor.o -o monitor.elf
"${CROSS}objcopy" -O binary monitor.elf monitor.bin
"${CROSS}objdump" -d monitor.elf
echo "--- monitor.bin ---"
ls -l monitor.bin
od -An -tx1 monitor.bin
