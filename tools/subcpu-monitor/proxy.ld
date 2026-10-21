/* SPDX-License-Identifier: GPL-2.0-only */
/* Link the P2 proxy at KSEG1 (0xa0030000) so all absolute references the C
 * emits are uncached.  The image is still loaded raw at physical 0x30000 and
 * entered at 0x80030000 (same bytes); proxy.S jumps to the KSEG1 alias at once.
 */
OUTPUT_ARCH(mips)
ENTRY(_start)
SECTIONS
{
	. = 0xa0030000;
	.text   : { *(.text.start) *(.text*) }
	.rodata : { *(.rodata*) }
	.data   : { *(.data*) }
	. = ALIGN(16);
	_bss_start = .;
	.bss    : { *(.bss*) *(COMMON) }
	_bss_end = .;
	/DISCARD/ : {
		*(.MIPS.abiflags) *(.reginfo) *(.comment) *(.note*)
		*(.pdr) *(.gnu.attributes) *(.eh_frame)
	}
}
