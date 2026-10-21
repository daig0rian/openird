/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * OpenIRD AV sub-CPU bring-up monitor, step P1.
 *
 * Goal: prove our own code can run on the EMMA3SE/P AV sub-CPU (MIPS32 4KEc,
 * big-endian).  The owner's csd.ko releases the sub-CPU from reset and points
 * its boot vector at 0x80030000 (= KSEG0 of physical 0x30000), where this
 * image is loaded raw, with no header.  See docs/emma3sep-subcpu-fw-plan.md
 * section 3.0 and docs/specs/poe-br100-yb1-subcpu-control.md section 3/5.
 *
 * It runs ENTIRELY UNCACHED (KSEG1), so it needs no cache initialisation and
 * its writes reach DRAM at once -- the main CPU reads them back through
 * /dev/mem (opened O_SYNC, i.e. uncached) with no cache flush on either side.
 * It writes a magic word, then an ever-incrementing counter, to a scratch page
 * in the DRAM that Linux is kept out of (physical 0x0a000000; System RAM ends
 * at 0x08ffffff, mem=144m).  The main CPU sees the counter climb -> our code
 * runs on the sub-CPU.
 *
 * Clean-room: written from GPL register facts only (asm/emma, U-Boot MIPS
 * start.S conventions).  No vendor binary was read or disassembled.
 *
 * MIPS GPRs used: $8/$9 (t0/t1) scratch, $10 (t2) scratch base, $11 (t3)
 * magic, $12 (t4) counter.  (CP0 register 12 is Status; a GPR of the same
 * number is unrelated.)
 */

	.set	noreorder
	.set	noat
	.section .text.start,"ax"
	.globl	_start
	.ent	_start
_start:
	/* A known, quiet CP0 state: interrupts off, kernel mode. */
	mtc0	$zero, $12		/* CP0 Status = 0 */
	ehb
	mtc0	$zero, $13		/* CP0 Cause  = 0 */
	ehb

	/* Continue uncached: jump to the KSEG1 alias of the code below.
	 * KSEG0 (0x80......) OR 0x20000000 -> KSEG1 (0xa0......), same phys. */
	lui	$8, %hi(1f)
	addiu	$8, $8, %lo(1f)
	lui	$9, 0x2000		/* 0x20000000 */
	or	$8, $8, $9
	jr	$8
	nop
1:
	/* Scratch page: KSEG1 of physical 0x0a000000 (held out of Linux). */
	lui	$10, 0xaa00		/* 0xaa000000 */
	lui	$11, 0x0bad
	ori	$11, $11, 0xa550	/* magic 0x0bada550 */
	sw	$11, 0($10)		/* [0x0a000000] = magic */
	sync
	move	$12, $zero		/* counter = 0 */
2:
	addiu	$12, $12, 1
	sw	$12, 4($10)		/* [0x0a000004] = counter */
	sync
	b	2b
	nop
	.end	_start
