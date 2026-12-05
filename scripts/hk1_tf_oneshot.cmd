# One-shot "boot the TF card" for our u-boot (hk1.scr on the TF card's FAT, run by CONFIG_PREBOOT).
# Used to test a TF system from an eMMC install without the reset button: put osd2.flag
# containing "1" next to hk1.scr; the next boot flips it to "0" and boots Android from the TF
# card (mmc 1), every later boot goes to the eMMC again.
# Build: mkimage -A arm64 -T script -C none -d hk1_tf_oneshot.cmd hk1.scr
if fatload mmc 1:1 0x9000000 osd2.flag 1; then
	if itest.b *0x9000000 == 0x31; then
		echo "HK1: one-shot boot from the TF card"
		mw.b 0x9000000 0x30 1
		fatwrite mmc 1:1 0x9000000 osd2.flag 1
		setenv mmcdev 1
	fi
fi
