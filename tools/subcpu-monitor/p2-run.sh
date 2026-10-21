#!/bin/sh
# P2 on-device: boot the proxy monitor on the AV sub-CPU and check it answers.
# Preconditions: booted with the vendor bring-up skipped (flag
# /etc/openird/no-subcpu), so the sub-CPU is still in reset.  Needs in /tmp:
# proxy.bin, subcpu-cmd, yb1-mem.  Writes RAM only; recovery is a reboot.
#
# Reliability (measured 2026-10-21): the sub-CPU starts reliably only if the
# board was RESTED before this boot -- power it OFF and wait ~60 s before ON.
# Rapid consecutive power cycles (~10 s off) fail nearly every time (the entry
# runs but the C main never does).  One rested cycle is enough.
MEM=/tmp/yb1-mem
BIN=/tmp/proxy.bin
CMD=/tmp/subcpu-cmd
APP=/vendor/app

[ -f "$BIN" ] && [ -x "$CMD" ] && [ -x "$MEM" ] || { echo "need /tmp/{proxy.bin,subcpu-cmd,yb1-mem}"; exit 1; }

echo "== sub-CPU reset BEFORE (want +0x180 = 00000003) =="
$MEM 0x10000180 4 words 1

grep -q " $APP " /proc/mounts || { mkdir -p "$APP"; mount -t squashfs -o ro /dev/mtdblock4 "$APP"; }
[ -f "$APP/drivers/csd.ko" ] || { echo "csd.ko not found"; exit 1; }

echo "== dd proxy -> phys 0x30000, flush dcache =="
dd if="$BIN" of=/dev/mem bs=1024 seek=192 conv=notrunc 2>/dev/null
dd if=/dev/zero of=/dev/null bs=256k count=1 2>/dev/null

echo "== insmod csd.ko (releases the sub-CPU) =="
insmod "$APP/drivers/csd.ko" && echo "insmod ok" || echo "insmod rc=$?"
sleep 1

echo "== sub-CPU reset AFTER (want +0x180 = 00000000) =="
$MEM 0x10000180 4 words 1

echo "== mailbox raw: word0=magic(0bada552), word9=entry-marker(5a5a0001) =="
$MEM 0x0a000000 0x30 words 12

echo "== proxy liveness =="
$CMD hb
echo "== ping =="
$CMD ping 0x12345678
echo "== peek BHIF version 0x10000000 (expect 0000f011) =="
$CMD peek 0x10000000

echo "== rmmod csd (sub-CPU keeps running) =="
rmmod csd 2>/dev/null || true
echo "== done =="
