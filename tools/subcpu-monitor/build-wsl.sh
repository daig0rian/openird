#!/bin/bash
# Build the sub-CPU P1 monitor in WSL, reusing the GPL nolibc MIPS BE cross and
# libmpfr already set up by the kernel build (the toolchain is a Linux x86_64
# binary, so this cannot run on Windows).  Run:  wsl -e bash build-wsl.sh
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"

CROSS=""; REPO=""
for R in ~/.cache/openird-wrip/repo ~/.cache/openird-subcpu/repo \
         /var/tmp/openird-build/openird ~/openird-build/repo; do
	C="$R/dl/toolchain/gcc-4.9.4-nolibc/mips-linux/bin/mips-linux-"
	if [ -x "${C}gcc" ]; then CROSS="$C"; REPO="$R"; break; fi
done
: "${CROSS:?no extracted mips cross found; run scripts/build-kernel.sh once}"

# libmpfr.so.4 lives in the toolchain's hostlibs dir (scripts/build-kernel.sh
# extracts it there).  Derive it from the gcc's real path (follow symlinks).
REAL="$(readlink -f "${CROSS}gcc")"
TCROOT="${REAL%/gcc-4.9.4-nolibc/*}"
HL="$TCROOT/hostlibs"
if ! ls "$HL"/libmpfr.so.4* >/dev/null 2>&1; then
	M="$(find "$TCROOT" "$REPO" -name 'libmpfr.so.4*' 2>/dev/null | head -1 || true)"
	[ -n "$M" ] && HL="$(dirname "$M")"
fi
export LD_LIBRARY_PATH="$HL${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
echo "LD_LIBRARY_PATH=$LD_LIBRARY_PATH"
echo "CROSS=$CROSS"
"${CROSS}gcc" --version | head -1

cd "$HERE"
CFLAGS="-EB -march=mips32r2 -mabi=32 -msoft-float -mno-abicalls -fno-pic -G0 \
	-ffreestanding -nostdlib -nostartfiles -fno-builtin -Wall -Wextra"
"${CROSS}gcc" $CFLAGS -c monitor.S -o monitor.o
"${CROSS}ld" -EB -T monitor.ld monitor.o -o monitor.elf
"${CROSS}objcopy" -O binary monitor.elf monitor.bin
echo "--- disassembly ---"
"${CROSS}objdump" -d monitor.elf
echo "--- monitor.bin ---"
ls -l monitor.bin
od -An -tx1 monitor.bin
