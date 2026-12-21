/* rexreset.c - PSCI 0.2 SYSTEM_RESET from userspace, for the
 * `rex_rebootat=init` stage of the display-free progress channel.
 *
 * The kernel-side stages reset the board from inside the kernel. This one has
 * to fire from /init, because "did /init actually start doing anything" is a
 * different question from "did the kernel hand control to /init" (the
 * `preinit` stage), and it is the one question the panel cannot answer.
 *
 * The call is byte-for-byte what stock's psci_sys_reset()
 * (0xffffffc000649b78 in the stock kernel) makes: x0 = 0x84000009,
 * x1..x3 = 0, `smc #0` - the stock DTB's psci node says method = "smc".
 * HVC #0 is tried afterwards in case the CPU came up at an exception level
 * where SMC is not handled.
 *
 * Build: aarch64-linux-gnu-gcc -nostdlib -static -O2 -o rexreset rexreset.c
 * No libc, no interpreter: the kernel execs it directly, so it does not
 * matter that the rest of the initramfs is arm32 stock webOS.
 */
static void __attribute__((noreturn)) reset(void)
{
	asm volatile(
		"movz	x0, #0x9\n\t"		/* PSCI_0_2_FN_SYSTEM_RESET */
		"movk	x0, #0x8400, lsl #16\n\t"
		"mov	x1, xzr\n\t"
		"mov	x2, xzr\n\t"
		"mov	x3, xzr\n\t"
		"smc	#0\n\t"
		: : : "memory");

	asm volatile(
		"movz	x0, #0x9\n\t"
		"movk	x0, #0x8400, lsl #16\n\t"
		"mov	x1, xzr\n\t"
		"mov	x2, xzr\n\t"
		"mov	x3, xzr\n\t"
		"hvc	#0\n\t"
		: : : "memory");

	/* Neither took. Hang: /init never returns, so the fire plan reads the
	 * missing port 2222 as "inconclusive", not as "reached the stage". */
	for (;;)
		asm volatile("wfi");
}

void _start(void)
{
	reset();
}
