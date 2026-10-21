// SPDX-License-Identifier: GPL-2.0-only
/*
 * subcpu-cmd - talk to the P2 proxy monitor running on the AV sub-CPU, from the
 * main CPU (Linux).  It maps the shared mailbox (mailbox.h) through /dev/mem and
 * drives the request/response protocol in one shot, so a PEEK or a DUMP is a
 * single on-device invocation rather than many SSH round-trips.
 *
 * Static, libc-free MIPS o32 (same build style as tools/yb1-mem).  Nothing here
 * is vendor code.  See docs/emma3sep-subcpu-fw-plan.md.
 *
 * Usage:
 *   subcpu-cmd hb                 magic + heartbeat (is the monitor alive?)
 *   subcpu-cmd ping [val]         round-trip test (result = val ^ "PING")
 *   subcpu-cmd peek <phys>        the sub-CPU's read of a physical address
 *   subcpu-cmd poke <phys> <val>  the sub-CPU writes, then reads back
 *   subcpu-cmd dump <phys> <n>    n words from <phys> (max 64)
 */
#include "mailbox.h"

#define SYS_write	4004
#define SYS_open	4005
#define SYS_close	4006
#define SYS_munmap	4091
#define SYS_nanosleep	4166
#define SYS_mmap2	4210

#define O_RDWR		0x0002
#define O_SYNC		0x0010
#define PROT_READ	0x1
#define PROT_WRITE	0x2
#define MAP_SHARED	0x001
#define PAGE_SHIFT	12
#define PAGE_SIZE	(1UL << PAGE_SHIFT)
#define STDOUT		1

typedef unsigned long u32;

long tr_syscall(long nr, long a, long b, long c, long d, long e, long f);

/* --- output (no libc) --------------------------------------------------- */
static char obuf[2048];
static int olen;
static void flushout(void)
{
	if (olen) {
		tr_syscall(SYS_write, STDOUT, (long)obuf, olen, 0, 0, 0);
		olen = 0;
	}
}
static void put(const char *s)
{
	while (*s) {
		if (olen >= (int)sizeof(obuf) - 1)
			flushout();
		obuf[olen++] = *s++;
	}
}
static void puthex(unsigned long v, int digits)
{
	char t[9];
	int i;

	if (digits < 1 || digits > 8)
		digits = 8;
	t[digits] = 0;
	for (i = digits - 1; i >= 0; i--, v >>= 4)
		t[i] = "0123456789abcdef"[v & 15];
	put(t);
}
static void putdec(long v)
{
	char t[12];
	int i = sizeof(t) - 1;
	unsigned long u = v < 0 ? -(unsigned long)v : (unsigned long)v;

	t[i] = 0;
	do {
		t[--i] = '0' + (char)(u % 10);
		u /= 10;
	} while (u && i > 1);
	if (v < 0)
		t[--i] = '-';
	put(t + i);
}
static int streq(const char *a, const char *b)
{
	while (*a && *a == *b)
		a++, b++;
	return *a == *b;
}
static int parse(const char *s, unsigned long *out)
{
	unsigned long v = 0;
	int hex = 0, any = 0;

	if (!s || !*s)
		return -1;
	if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) {
		hex = 1;
		s += 2;
	}
	while (*s) {
		int d;

		if (*s >= '0' && *s <= '9')
			d = *s - '0';
		else if (hex && *s >= 'a' && *s <= 'f')
			d = *s - 'a' + 10;
		else if (hex && *s >= 'A' && *s <= 'F')
			d = *s - 'A' + 10;
		else
			return -1;
		v = v * (hex ? 16 : 10) + d;
		any = 1;
		s++;
	}
	*out = v;
	return any ? 0 : -1;
}

/* --- timing / protocol -------------------------------------------------- */
static void sleep_ms(unsigned long ms)
{
	long ts[2];

	ts[0] = (long)(ms / 1000);
	ts[1] = (long)((ms % 1000) * 1000000ul);
	tr_syscall(SYS_nanosleep, (long)ts, 0, 0, 0, 0, 0);
}

static int wait_magic(volatile u32 *m)
{
	int i;

	for (i = 0; i < 200; i++) {		/* ~2 s */
		if (m[MB_MAGIC] == MB_MAGIC_VAL)
			return 0;
		sleep_ms(10);
	}
	put("monitor not alive: magic 0x");
	puthex(m[MB_MAGIC], 8);
	put(" (expected 0x");
	puthex(MB_MAGIC_VAL, 8);
	put(")\n");
	return -1;
}

/* Post one command and wait for the response.  Returns 0 and leaves the result
 * in the mailbox, or -1 on timeout. */
static int do_cmd(volatile u32 *m, u32 cmd, u32 a0, u32 a1)
{
	u32 next = m[MB_REQ] + 1;
	int i;

	m[MB_CMD]  = cmd;
	m[MB_ARG0] = a0;
	m[MB_ARG1] = a1;
	m[MB_REQ]  = next;		/* doorbell, last */

	for (i = 0; i < 1000; i++) {	/* ~1 s */
		if (m[MB_RESP] == next)
			return 0;
		sleep_ms(1);
	}
	put("no response (hb 0x");
	puthex(m[MB_HB], 8);
	put(", resp 0x");
	puthex(m[MB_RESP], 8);
	put(" != req 0x");
	puthex(next, 8);
	put(")\n");
	return -1;
}

static void usage(void)
{
	put("subcpu-cmd hb | ping [val] | peek <phys> | poke <phys> <val> | dump <phys> <n>\n");
}

int main(int argc, char **argv)
{
	static char dev[] = "/dev/mem";
	volatile u32 *m;
	long fd, r;
	unsigned long a0 = 0, a1 = 0;

	if (argc < 2) {
		usage();
		flushout();
		return 2;
	}

	fd = tr_syscall(SYS_open, (long)dev, O_RDWR | O_SYNC, 0, 0, 0, 0);
	if (fd < 0) {
		put("open /dev/mem failed: ");
		putdec(fd);
		put("\n");
		flushout();
		return 1;
	}
	r = tr_syscall(SYS_mmap2, 0, (long)PAGE_SIZE, PROT_READ | PROT_WRITE,
		       MAP_SHARED, fd, (long)(MB_PHYS >> PAGE_SHIFT));
	if (r < 0 && r > -4096) {
		put("mmap failed: ");
		putdec(r);
		put("\n");
		flushout();
		tr_syscall(SYS_close, fd, 0, 0, 0, 0, 0);
		return 1;
	}
	m = (volatile u32 *)r;

	if (streq(argv[1], "hb")) {
		u32 h0, h1;

		put("magic 0x");
		puthex(m[MB_MAGIC], 8);
		h0 = m[MB_HB];
		sleep_ms(20);
		h1 = m[MB_HB];
		put("  hb 0x");
		puthex(h0, 8);
		put(" -> 0x");
		puthex(h1, 8);
		put(m[MB_MAGIC] == MB_MAGIC_VAL && h1 != h0 ? "  ALIVE\n"
							   : "  (not running)\n");
	} else if (streq(argv[1], "ping")) {
		if (argc > 2)
			parse(argv[2], &a0);
		if (wait_magic(m))
			goto done;
		if (do_cmd(m, CMD_PING, a0, 0))
			goto done;
		put("ping result 0x");
		puthex(m[MB_RES], 8);
		put(m[MB_RES] == (a0 ^ PING_XOR) ? "  OK\n" : "  MISMATCH\n");
	} else if (streq(argv[1], "peek")) {
		if (argc < 3 || parse(argv[2], &a0)) {
			usage();
			goto done;
		}
		if (wait_magic(m))
			goto done;
		if (do_cmd(m, CMD_PEEK, a0, 0))
			goto done;
		put("peek 0x");
		puthex(a0, 8);
		put(" = 0x");
		puthex(m[MB_RES], 8);
		put("  (status 0x");
		puthex(m[MB_STAT], 8);
		put(")\n");
	} else if (streq(argv[1], "poke")) {
		if (argc < 4 || parse(argv[2], &a0) || parse(argv[3], &a1)) {
			usage();
			goto done;
		}
		if (wait_magic(m))
			goto done;
		if (do_cmd(m, CMD_POKE, a0, a1))
			goto done;
		put("poke 0x");
		puthex(a0, 8);
		put(" <- 0x");
		puthex(a1, 8);
		put("  readback 0x");
		puthex(m[MB_RES], 8);
		put("\n");
	} else if (streq(argv[1], "dump")) {
		unsigned long n, i;

		if (argc < 4 || parse(argv[2], &a0) || parse(argv[3], &a1)) {
			usage();
			goto done;
		}
		n = a1;
		if (n > MB_DUMP_MAX)
			n = MB_DUMP_MAX;
		if (wait_magic(m))
			goto done;
		if (do_cmd(m, CMD_DUMP, a0, n))
			goto done;
		put("dump 0x");
		puthex(a0, 8);
		put(" (");
		putdec((long)m[MB_RES]);
		put(" words)\n");
		for (i = 0; i < n; i++) {
			if ((i & 3) == 0) {
				if (i)
					put("\n");
				puthex(a0 + i * 4, 8);
				put(":");
			}
			put(" ");
			puthex(m[MB_DUMP + i], 8);
		}
		put("\n");
	} else {
		usage();
	}

done:
	flushout();
	tr_syscall(SYS_munmap, r, (long)PAGE_SIZE, 0, 0, 0, 0);
	tr_syscall(SYS_close, fd, 0, 0, 0, 0, 0);
	return 0;
}
