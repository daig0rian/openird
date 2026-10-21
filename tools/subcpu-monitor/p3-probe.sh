#!/bin/sh
# P3 read-only probe: with the proxy running (see p2-run.sh), (1) re-validate
# PEEK/DUMP against the main CPU's direct read, and (2) look for addresses the
# sub-CPU sees differently from the main CPU -- e.g. the SUB_PADR window-0 remap
# that moves the sub-CPU's low addresses off the main CPU's phys-0 vectors
# (docs/specs/poe-br100-yb1-subcpu-control.md#4).
#
# READ ONLY -- no POKE, and it touches no forbidden address (the GIO window at
# 0x11000000 is never read; reading it hangs the board).  Needs /tmp/{subcpu-cmd,
# yb1-mem} and a proxy already booted.
MEM=/tmp/yb1-mem
CMD=/tmp/subcpu-cmd
# subcpu-cmd prints "peek 0xADDR = 0xVALUE  (status ...)"; keep just 0xVALUE.
peek() { $CMD peek "$1" | sed 's/.*= //; s/ .*//'; }
main() { $MEM "$1" 4 words 1 | sed -n 's/^000000: //p'; }

echo "== proxy alive? =="
$CMD hb

echo
echo "== re-validate: proxy PEEK vs main read (want equal) =="
for A in 0x10000000 0x10000004 0x10000180 0x10000190; do
	P=$(peek $A); M=0x$(main $A)
	echo "  $A  proxy=$P  main=$M  $([ "$P" = "$M" ] && echo ok || echo MISMATCH)"
done

echo
echo "== DUMP BHIF 0x10000000 x16: proxy vs main (want identical) =="
$CMD dump 0x10000000 16
$MEM 0x10000000 0x40 words 16

echo
echo "== sub-view vs main-view, low DRAM (window-0 region) =="
echo "   expect a difference at phys 0x0 (main has its exception vectors there,"
echo "   the sub-CPU does not); elsewhere low DRAM is zero in both (ambiguous)."
a=0
while [ $a -lt 20480 ]; do
	h=$(printf 0x%x $a)
	P=$(peek $h); M=0x$(main $h)
	echo "  $h  sub=$P  main=$M  $([ "$P" = "$M" ] && echo same || echo DIFF)"
	a=$((a + 2048))
done
echo DONE
