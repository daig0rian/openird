/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * Entry for the P2 proxy monitor on the AV sub-CPU.  csd enters at 0x80030000
 * (KSEG0 of physical 0x30000) after reset.  The image is LINKED AT 0xa0030000
 * (KSEG1), which is unconditionally uncached, so all absolute references the C
 * emits stay uncached.
 *
 * Reliability note (measured): clearing CP0 Status (ERL/BEV from the reset
 * state) as the FIRST instruction makes the sub-CPU start reliably; moving it
 * after an early KSEG1 jump made bring-up flaky.  So Status is zeroed first,
 * then we hop to the KSEG1 alias and do the rest uncached.  Clean-room: GPL
 * register facts and U-Boot conventions only.
 */
	.set	mips32r2
	.set	noreorder
	.set	noat
	.section .text.start,"ax"
	.globl	_start
	.ent	_start
_start:
	mtc0	$zero, $12		/* Status = 0: clear ERL/BEV/IE, kernel mode */
	ehb
	mtc0	$zero, $13		/* Cause = 0 */
	ehb
	/* hop to the KSEG1 alias (1f is linked at 0xa00300xx) */
	lui	$8, %hi(1f)
	addiu	$8, $8, %lo(1f)
	jr	$8
	nop
1:
	/* uncached from here. stage markers in unused mailbox words. */
	lui	$9, 0xaa00		/* mailbox base 0xaa000000 */
	li	$10, 0x5a5a0001
	sw	$10, 0x24($9)		/* word 9: reached uncached entry */
	lui	$11, 0x0bad
	ori	$11, $11, 0xa552
	sw	$11, 0($9)		/* word 0: magic (early liveness) */
	li	$10, 0xe2e2e2e2
	sw	$10, 0x28($9)		/* word 10: about to call mon_main */

	/* diagnostics: reset CP0 state, to explain the flaky bring-up. */
	mfc0	$8, $16			/* Config (sel 0); K0 = bits 2:0 */
	sw	$8, 0x30($9)		/* word 12 */
	mfc0	$8, $16, 1		/* Config1 (sel 1): cache geometry */
	sw	$8, 0x34($9)		/* word 13 */
	mfc0	$8, $15			/* PRId */
	sw	$8, 0x38($9)		/* word 14 */

	/* stack in the mailbox's own (confirmed-good) page, above the fields. */
	lui	$29, 0xaa00
	ori	$29, $29, 0x0ff0	/* sp = 0xaa000ff0 */
	jal	mon_main
	nop
2:
	b	2b			/* mon_main never returns */
	nop
	.end	_start
