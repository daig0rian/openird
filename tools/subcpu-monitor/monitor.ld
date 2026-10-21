/* SPDX-License-Identifier: GPL-2.0-only */
/* Link the sub-CPU monitor to run where csd points the boot vector:
 * KSEG0 0x80030000 = physical 0x30000 (docs/emma3sep-subcpu-fw-plan.md). */
OUTPUT_ARCH(mips)
ENTRY(_start)
SECTIONS
{
	. = 0x80030000;
	.text : { *(.text.start) *(.text*) }
	.rodata : { *(.rodata*) }
	.data : { *(.data*) }
	/DISCARD/ : {
		*(.MIPS.abiflags) *(.reginfo) *(.comment) *(.note*)
		*(.pdr) *(.gnu.attributes) *(.eh_frame)
	}
}
