// SPDX-License-Identifier: GPL-2.0-only
/*
 * P2 proxy monitor: runs on the AV sub-CPU and serves PEEK/POKE/DUMP/PING
 * commands from the main CPU through the shared mailbox (mailbox.h).  This turns
 * "our code runs on the sub-CPU" (P1) into "we can read/write any address from
 * the sub-CPU's point of view", which is what lets us map the AV space the main
 * CPU cannot reach.  See docs/emma3sep-subcpu-fw-plan.md.
 *
 * Everything is accessed uncached: the image is linked at KSEG1 (0xa0030000),
 * the mailbox and all targets are reached through KSEG1 pointers.  No globals,
 * so no BSS to clear; all state is on the stack or in the mailbox.
 */
#include "mailbox.h"

#define MB ((volatile unsigned int *)MB_KSEG1)

/* The sub-CPU's uncached view of a 512 MB-range physical address. */
static inline volatile unsigned int *k1(unsigned int phys)
{
	return (volatile unsigned int *)(0xa0000000u | (phys & 0x1fffffffu));
}

void mon_main(void)
{
	unsigned int hb = 0;
	unsigned int last;

	MB[11] = 0x3c3c3c3cu;		/* word 11: mon_main was entered (diagnostic) */
	MB[MB_MAGIC] = MB_MAGIC_VAL;	/* "the monitor is alive" */
	last = MB[MB_REQ];		/* ignore whatever is there at boot */
	MB[MB_RESP] = last;

	for (;;) {
		unsigned int req, cmd, a0, a1, st, res, i, n;
		volatile unsigned int *p;

		MB[MB_HB] = ++hb;	/* liveness */
		req = MB[MB_REQ];
		if (req == last)
			continue;

		cmd = MB[MB_CMD];
		a0  = MB[MB_ARG0];
		a1  = MB[MB_ARG1];
		st = 0;
		res = 0;

		switch (cmd) {
		case CMD_PING:
			res = a0 ^ PING_XOR;
			break;
		case CMD_PEEK:
			res = *k1(a0);
			break;
		case CMD_POKE:
			*k1(a0) = a1;
			res = *k1(a0);	/* read back */
			break;
		case CMD_DUMP:
			n = a1;
			if (n > MB_DUMP_MAX)
				n = MB_DUMP_MAX;
			p = k1(a0);
			for (i = 0; i < n; i++)
				MB[MB_DUMP + i] = p[i];
			res = n;
			break;
		default:
			st = 0xffffffffu;
			break;
		}

		MB[MB_RES]  = res;
		MB[MB_STAT] = st;
		MB[MB_RESP] = req;	/* signal done, last of all */
		last = req;
	}
}
