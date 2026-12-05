#!/bin/bash
# Build an HK1 Box variant of BayLibre's Android u-boot. It is chainloaded by the box's stock
# u-boot (like Armbian's u-boot.ext), never flashed as the bootloader, and its environment is
# never saved.
#   HK1_STORAGE=tf (default): boots Android from the TF card (u-boot mmc 1); never writes the eMMC.
#   HK1_STORAGE=emmc: boots Android from the eMMC (u-boot mmc 2), partitions after the stock
#                     bootloader area (hk1_partitions_emmc.txt, make_hk1_emmc.sh).
# Output: out/uboot-hk1-$HK1_STORAGE/u-boot.bin (raw, TEXT_BASE 0x01000000).
# Run as the build user:
#   wsl -d Ubuntu-24.04 --cd /mnt/e/MyRepo/hk1box -- env HK1_STORAGE=tf bash scripts/build_uboot_hk1.sh
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
UB="${UBOOT_SRC:-$HOME/android/u-boot}"
HK1_STORAGE="${HK1_STORAGE:-tf}"
case "$HK1_STORAGE" in
  tf)   MMCDEV=1; TABLE="$REPO/scripts/hk1_partitions.txt";      WHERE="TF card" ;;
  emmc) MMCDEV=2; TABLE="$REPO/scripts/hk1_partitions_emmc.txt"; WHERE="eMMC" ;;
  *) echo "unknown HK1_STORAGE=$HK1_STORAGE" >&2; exit 1 ;;
esac
OUT="$REPO/out/uboot-hk1-$HK1_STORAGE"

[ -d "$UB" ] || git clone --depth 1 -b u-boot/v2024.01-rc1/integ \
  https://gitlab.baylibre.com/baylibre/amlogic/atv/u-boot.git "$UB"
cd "$UB"
git checkout -q -- . && git clean -qfd configs include/configs

# 1. Board config header: VIM3L's, board name hk1box, Android on mmc $MMCDEV.
sed -e "s/khadas VIM3L Android/HK1 Box Android (boots from $WHERE)/" \
    -e 's/"board=vim3l\\0"/"board=hk1box\\0"/' \
    -e 's/"board_name=vim3l\\0"/"board_name=hk1box\\0"/' \
    include/configs/khadas-vim3l_android.h > include/configs/hk1box_android.h
sed -i "s|#include <configs/meson64_android.h>|#define ANDROID_MMCDEV \"$MMCDEV\"\n#define ANDROID_SKIP_GPT_VERIFY\n#include <configs/meson64_android.h>|" \
    include/configs/hk1box_android.h
# Partition table (shared with make_hk1_sdcard.sh / make_hk1_emmc.sh).
python3 "$REPO/scripts/hk1_uboot_parts.py" include/configs/hk1box_android.h "$TABLE"

# 2. meson64_android.h: overridable mmcdev, DTB/DTBO index 2 for hk1box, optional GPT check.
python3 "$REPO/scripts/hk1_uboot_patch.py" include/configs/meson64_android.h

# 3. defconfig: SM1 generic board (sei610), environment never saved, fastboot on the boot device.
sed -e 's/^CONFIG_SYS_BOARD=.*/CONFIG_SYS_BOARD="sei610"/' \
    -e 's/^CONFIG_SYS_CONFIG_NAME=.*/CONFIG_SYS_CONFIG_NAME="hk1box_android"/' \
    -e 's/^CONFIG_DEFAULT_DEVICE_TREE=.*/CONFIG_DEFAULT_DEVICE_TREE="meson-sm1-sei610"/' \
    -e 's/^CONFIG_IDENT_STRING=.*/CONFIG_IDENT_STRING=" hk1box"/' \
    -e 's/^CONFIG_ENV_IS_IN_MMC=y/CONFIG_ENV_IS_NOWHERE=y/' \
    -e '/^CONFIG_SYS_MMC_ENV_DEV=/d' -e '/^CONFIG_SYS_MMC_ENV_PART=/d' \
    -e "s/^CONFIG_FASTBOOT_FLASH_MMC_DEV=.*/CONFIG_FASTBOOT_FLASH_MMC_DEV=$MMCDEV/" \
    configs/khadas-vim3l_android_ab_defconfig > configs/hk1box_android_ab_defconfig
# Quiet boot: no u-boot text on the HDMI screen (serial only; the box has no serial port).
sed -i 's/#define STDOUT_CFG "vidconsole,serial"/#define STDOUT_CFG "serial"/' include/configs/meson64.h
grep -q '#define STDOUT_CFG "serial"' include/configs/meson64.h
# preboot: 1. show the boot logo (BMP in the 'logo' partition, centred; no GPT check, which
#             fails with the backup-GPT-only eMMC layout);
#          2. debug hook: run hk1.scr from the TF card's FAT partition if present, with the u-boot
#             console back on the screen (read-only on the card).
cat >> configs/hk1box_android_ab_defconfig <<'EOF'
CONFIG_USE_PREBOOT=y
CONFIG_PREBOOT="if part start mmc ${mmcdev} logo hk1_ls && part size mmc ${mmcdev} logo hk1_lz && mmc dev ${mmcdev} && mmc read 0x10000000 ${hk1_ls} ${hk1_lz}; then bmp display 0x10000000 m m; fi; for d in 1 0; do if fatload mmc ${d}:1 0x8000000 hk1.scr; then setenv stdout serial,vidconsole; setenv stderr serial,vidconsole; echo hk1.scr from mmc ${d}; setenv hk1dev ${d}; source 0x8000000; fi; done"
EOF

export CROSS_COMPILE=aarch64-linux-gnu-
make -s hk1box_android_ab_defconfig
make -s -j"$(nproc)"
grep -q '^CONFIG_ENV_IS_NOWHERE=y' .config
! grep -q '^CONFIG_ENV_IS_IN_MMC=y' .config
grep -q "^CONFIG_FASTBOOT_FLASH_MMC_DEV=$MMCDEV" .config
mkdir -p "$OUT"
cp u-boot.bin "$OUT/u-boot.bin"
strings u-boot.bin | grep -E "^mmcdev=|board_name=|^partitions=" | head
ls -l "$OUT/u-boot.bin"
