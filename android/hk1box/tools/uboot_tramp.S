/*
 * Start our u-boot from the stock u-boot's default "storeboot" (scripts/make_hk1_burn.sh).
 *
 * The stock boot partition holds an Android boot image whose kernel is this file: a Linux arm64
 * "Image" header, a small trampoline, then u-boot.bin. storeboot reads the boot image to
 * 0x01080000; bootm then loads the kernel to the header's kernel_addr, which must not overlap
 * that (bootm refuses), so kernel_addr = text_offset = 0x20080000. Our u-boot runs at
 * 0x01000000: the trampoline copies u-boot.bin there (memmove, either direction) and jumps to
 * it. bootm has already turned the MMU and caches off.
 */
	.text
	.globl	_start
_start:
	b	tramp				/* code0 */
	.word	0				/* code1 */
	.quad	0x20080000			/* text_offset: = kernel_addr in the boot image header */
	.quad	0x00200000			/* image_size (> trampoline + u-boot.bin) */
	.quad	0x0				/* flags: LE, 4K pages unspecified, base-relative */
	.quad	0, 0, 0
	.word	0x644d5241			/* "ARM\x64" */
	.word	0
size:	.quad	0				/* offset 0x40, patched: size of u-boot.bin */

tramp:
	adr	x1, payload
	ldr	x2, size
	mov	x0, #0x01000000
	cmp	x1, x0
	b.lo	2f
	/* source above destination: copy upwards */
	mov	x3, x0
1:	ldp	x4, x5, [x1], #16
	stp	x4, x5, [x3], #16
	subs	x2, x2, #16
	b.gt	1b
	b	3f
	/* source below destination: copy downwards */
2:	add	x2, x2, #15
	and	x2, x2, #~15
	add	x1, x1, x2
	add	x3, x0, x2
4:	ldp	x4, x5, [x1, #-16]!
	stp	x4, x5, [x3, #-16]!
	subs	x2, x2, #16
	b.gt	4b
3:	dsb	sy
	ic	iallu
	dsb	sy
	isb
	br	x0

	.balign	16
payload:
