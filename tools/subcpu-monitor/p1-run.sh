#!/bin/sh
# P1 on-device: boot the OpenIRD monitor on the AV sub-CPU and watch its counter.
#
# Run on the YB1 (OpenIRD) AFTER booting with the vendor bring-up skipped
# (flag /etc/openird/no-subcpu set, S30tuner guard in place), so the sub-CPU is
# still held in reset.  Needs /tmp/monitor.bin and /tmp/yb1-mem.
#
# Writes RAM only (phys 0x30000 for the image; the sub-CPU writes the counter to
# phys 0x0a000000, held out of Linux).  No flash is touched.  Recovery: reboot.
MEM=/tmp/yb1-mem
BIN=/tmp/monitor.bin
APP=/vendor/app

[ -x "$MEM" ] || { echo "need $MEM"; exit 1; }
[ -f "$BIN" ] || { echo "need $BIN"; exit 1; }

echo "== sub-CPU reset BEFORE (want +0x180 = 00000003) =="
$MEM 0x10000180 4 words 1

grep -q " $APP " /proc/mounts || { mkdir -p "$APP"; mount -t squashfs -o ro /dev/mtdblock4 "$APP"; }
[ -f "$APP/drivers/csd.ko" ] || { echo "csd.ko not found under $APP"; exit 1; }

echo "== scratch page 0x0a000000 BEFORE (stale/zero) =="
$MEM 0x0a000000 16 words 4

echo "== dd monitor -> phys 0x30000, then flush dcache =="
dd if="$BIN" of=/dev/mem bs=1024 seek=192 conv=notrunc 2>/dev/null
dd if=/dev/zero of=/dev/null bs=256k count=1 2>/dev/null

echo "== insmod csd.ko (releases the sub-CPU at vector 0x80030000) =="
insmod "$APP/drivers/csd.ko" && echo "insmod ok" || echo "insmod rc=$? (maybe handshake timeout; sub-CPU may still run)"
sleep 1

echo "== sub-CPU reset AFTER (want +0x180 = 00000000) =="
$MEM 0x10000180 4 words 1
echo "== sub-CPU boot vector +0x190 (want 80030000) =="
$MEM 0x10000190 4 words 1

echo "== scratch sample 1 (word0=magic 0bada550, word1=counter) =="
$MEM 0x0a000000 16 words 4
sleep 1
echo "== scratch sample 2 (counter must have advanced) =="
$MEM 0x0a000000 16 words 4

echo "== rmmod csd (sub-CPU keeps running) =="
rmmod csd 2>/dev/null || true
echo "== done =="
