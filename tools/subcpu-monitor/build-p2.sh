#!/bin/bash
# Build the P2 targets in WSL (the cross is a Linux x86_64 binary):
#   proxy.bin   - the sub-CPU proxy monitor (bare-metal, linked at KSEG1)
#   subcpu-cmd  - the main-CPU tool that drives the mailbox (static Linux o32)
# Reuses the GPL nolibc MIPS BE cross + libmpfr that the kernel build set up.
#   run:  wsl -e bash build-p2.sh
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"

CROSS=""; REPO=""
for R in ~/.cache/openird-wrip/repo ~/.cache/openird-subcpu/repo \
         /var/tmp/openird-build/openird ~/openird-repo; do
	C="$R/dl/toolchain/gcc-4.9.4-nolibc/mips-linux/bin/mips-linux-"
	if [ -x "${C}gcc" ]; then CROSS="$C"; REPO="$R"; break; fi
done
: "${CROSS:?no extracted mips cross found; run scripts/build-kernel.sh once}"
REAL="$(readlink -f "${CROSS}gcc")"
TCROOT="${REAL%/gcc-4.9.4-nolibc/*}"
HL="$TCROOT/hostlibs"
if ! ls "$HL"/libmpfr.so.4* >/dev/null 2>&1; then
	M="$(find "$TCROOT" "$REPO" -name 'libmpfr.so.4*' 2>/dev/null | head -1 || true)"
	[ -n "$M" ] && HL="$(dirname "$M")"
fi
export LD_LIBRARY_PATH="$HL${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
echo "CROSS=$CROSS"
"${CROSS}gcc" --version | head -1
cd "$HERE"

ARCH="-EB -march=mips32r2 -mabi=32 -msoft-float -mno-abicalls -fno-pic -G0"
BARE="$ARCH -ffreestanding -nostdlib -nostartfiles -fno-builtin -fno-stack-protector \
	-fno-tree-loop-distribute-patterns -Os -Wall -Wextra"

echo "== sub-CPU proxy (bare-metal, KSEG1) =="
"${CROSS}gcc" $BARE -c proxy.S -o proxy-ent.o
"${CROSS}gcc" $BARE -c proxy.c -o proxy-c.o
"${CROSS}ld" -EB -T proxy.ld proxy-ent.o proxy-c.o -o proxy.elf
"${CROSS}objcopy" -O binary proxy.elf proxy.bin
"${CROSS}objdump" -d proxy.elf
echo "proxy.bin:"; ls -l proxy.bin

echo "== main-CPU tool (static o32) =="
USER="$ARCH -Os -fno-stack-protector -ffreestanding -Wall -Wextra"
"${CROSS}gcc" $USER -c subcpu-cmd.c -o subcpu-cmd.o
"${CROSS}gcc" $ARCH -c cmd-syscall.S -o cmd-syscall.o
"${CROSS}gcc" $ARCH -nostdlib -static -Wl,-e,_start -o subcpu-cmd subcpu-cmd.o cmd-syscall.o
"${CROSS}strip" subcpu-cmd
echo "subcpu-cmd:"; ls -l subcpu-cmd; "${CROSS}readelf" -h subcpu-cmd | grep -E 'Class|Data|Machine|Type'
