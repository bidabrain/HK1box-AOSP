# Diagnostic script for our u-boot, run from the TF card FAT as hk1.scr (see CONFIG_PREBOOT
# in build_uboot_hk1.sh). Build: mkimage -A arm64 -T script -C none -d hk1_diag.cmd hk1.scr
# It only reads; on boot failure it halts so the screen can be photographed.
echo "=== HK1 diag: hk1.scr on mmc ${hk1dev}, mmcdev=${mmcdev} board=${board_name} ==="
mmc list
part list mmc ${mmcdev}
setenv bootcmd_panic 'echo "=== HK1: boot FAILED, halted. Please photograph this screen ==="; while true; do sleep 60; done'
echo "=== HK1 diag: continuing in 15 s ==="
sleep 15
