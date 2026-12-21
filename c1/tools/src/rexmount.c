/* rexmount.c - mount the pseudo-filesystems /init needs, from userspace.
 *
 * WHY THIS EXISTS (task 306): the stock webOS busybox in our initramfs
 * (644912 B, 263 applets, BuildID aceccb31...) has NO `mount` and NO
 * `umount` applet, and NO `--install` support either:
 *
 *     $ ./busybox --list | grep -c '^mount$'   -> 0
 *     $ ./busybox mount                        -> mount: applet not found
 *     $ ./busybox --install -s /bin            -> --install: applet not found
 *
 * So every `busybox mount -t proc ...` in /init has ALWAYS failed, on QEMU
 * and on the TV. /dev survived only because CONFIG_DEVTMPFS_MOUNT=y makes
 * the kernel mount devtmpfs itself. /proc and /sys were simply never there,
 * which breaks wpa_supplicant, udhcpc, dropbear, /proc/usercalls,
 * /proc/rexpaint and every `cut -d' ' -f1 /proc/uptime` in the logger.
 *
 * This helper does exactly the mounts /init needs and nothing else.
 * Failures are printed to stderr (fd 2) as "rexmount: NAME failed", so a
 * missing mount shows up in the boot log instead of being swallowed.
 *
 * Build: aarch64-linux-gnu-gcc -nostdlib -static -O2 -o rexmount rexmount.c
 * No libc, no interpreter, ~2 KB: the kernel execs it directly.
 */

#define __NR_mount    40
#define __NR_mkdirat  34
#define __NR_write    64
#define __NR_exit     93
#define AT_FDCWD      (-100)

static long sys3(long n, long a, long b, long c)
{
	register long x8 __asm__("x8") = n;
	register long x0 __asm__("x0") = a;
	register long x1 __asm__("x1") = b;
	register long x2 __asm__("x2") = c;
	__asm__ __volatile__("svc #0"
			     : "+r"(x0)
			     : "r"(x8), "r"(x1), "r"(x2)
			     : "memory", "cc");
	return x0;
}

static long sys5(long n, long a, long b, long c, long d, long e)
{
	register long x8 __asm__("x8") = n;
	register long x0 __asm__("x0") = a;
	register long x1 __asm__("x1") = b;
	register long x2 __asm__("x2") = c;
	register long x3 __asm__("x3") = d;
	register long x4 __asm__("x4") = e;
	__asm__ __volatile__("svc #0"
			     : "+r"(x0)
			     : "r"(x8), "r"(x1), "r"(x2), "r"(x3), "r"(x4)
			     : "memory", "cc");
	return x0;
}

static long slen(const char *s)
{
	long n = 0;
	while (s[n])
		n++;
	return n;
}

static void eprint(const char *s)
{
	sys3(__NR_write, 2, (long)s, slen(s));
}

/* mount(2); returns 0 on success or the negative errno. */
static long domount(const char *src, const char *tgt, const char *type)
{
	return sys5(__NR_mount, (long)src, (long)tgt, (long)type, 0, 0);
}

void _start(void)
{
	long rc;

	/* /dev: already devtmpfs via CONFIG_DEVTMPFS_MOUNT. Mounting again
	 * returns EBUSY, which is fine - do not report it. */
	domount("devtmpfs", "/dev", "devtmpfs");

	/* devpts needs its mountpoint to exist; ignore EEXIST (-17). */
	sys3(__NR_mkdirat, AT_FDCWD, (long)"/dev/pts", 0755);

	rc = domount("proc", "/proc", "proc");
	if (rc) {
		eprint("rexmount: proc failed\n");
		sys3(__NR_exit, 1, 0, 0);
	}

	rc = domount("sysfs", "/sys", "sysfs");
	if (rc)
		eprint("rexmount: sysfs failed\n");

	rc = domount("devpts", "/dev/pts", "devpts");
	if (rc)
		eprint("rexmount: devpts failed\n");

	/* wpa_supplicant wants a writable /var/run for its control socket. */
	rc = domount("tmpfs", "/var/run", "tmpfs");
	if (rc)
		eprint("rexmount: tmpfs /var/run failed\n");

	sys3(__NR_exit, 0, 0, 0);
}
