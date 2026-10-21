/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * Shared mailbox between the main CPU and the AV sub-CPU, for the P2 proxy
 * monitor (docs/emma3sep-subcpu-fw-plan.md).  It lives in the DRAM that Linux
 * is kept out of (physical 0x0a000000; System RAM ends at 0x08ffffff).  Both
 * sides touch it UNCACHED: the sub-CPU via KSEG1, the main CPU via /dev/mem
 * opened O_SYNC.  So no cache flush is needed on either side.
 *
 * Protocol: the main CPU owns REQ (a counter it only ever increments).  It
 * writes CMD/ARG0/ARG1 first, then bumps REQ.  The sub-CPU polls REQ; when it
 * differs from the request it last served it runs the command, writes
 * RESULT/STATUS (and DUMP for a dump), then sets RESP = REQ last of all.  The
 * main CPU waits for RESP == its REQ.  One command is in flight at a time.
 */
#ifndef _SUBCPU_MAILBOX_H
#define _SUBCPU_MAILBOX_H

#define MB_PHYS		0x0a000000u	/* physical base (held out of Linux) */
#define MB_KSEG1	0xaa000000u	/* the sub-CPU's uncached view of it */
#define MB_MAGIC_VAL	0x0bada552u	/* sub-CPU writes this once it is alive */

/* 32-bit word indices into the mailbox */
#define MB_MAGIC	0
#define MB_HB		1		/* heartbeat: sub-CPU bumps it forever */
#define MB_REQ		2		/* request seq (main writes) */
#define MB_CMD		3
#define MB_ARG0		4
#define MB_ARG1		5
#define MB_RESP		6		/* response seq (sub-CPU writes = REQ) */
#define MB_STAT		7		/* 0 = ok, else error */
#define MB_RES		8		/* result word (PEEK/PING/POKE readback) */
#define MB_DUMP		16		/* +0x40: dump output buffer */
#define MB_DUMP_MAX	64		/* words */

/* commands */
#define CMD_PING	1		/* RESULT = ARG0 ^ 0x50494e47 ("PING") */
#define CMD_PEEK	2		/* RESULT = sub-CPU's read of ARG0 (phys) */
#define CMD_POKE	3		/* [ARG0] = ARG1; RESULT = readback */
#define CMD_DUMP	4		/* DUMP[0..ARG1) = [ARG0..]; RESULT = count */

#define PING_XOR	0x50494e47u

#endif /* _SUBCPU_MAILBOX_H */
