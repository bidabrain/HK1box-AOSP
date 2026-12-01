#!/bin/bash
# Build an HK1 Box variant of BayLibre's Android u-boot that boots Android from the TF card
# and never writes the eMMC. Output: out/uboot-hk1/u-boot.bin (raw, TEXT_BASE 0x01000000),
# meant to be chainloaded by the box's stock u-boot (like Armbian's u-boot.ext), not flashed.
# Run as the build user:  wsl -d Ubuntu-24.04 --cd /mnt/e/MyRepo/hk1box -- bash scripts/build_uboot_hk1.sh
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
UB="${UBOOT_SRC:-$HOME/android/u-boot}"
OUT="$REPO/out/uboot-hk1"

[ -d "$UB" ] || git clone --depth 1 -b u-boot/v2024.01-rc1/integ \
  https://gitlab.baylibre.com/baylibre/amlogic/atv/u-boot.git "$UB"
cd "$UB"
git checkout -q -- . && git clean -qfd configs include/configs

# 1. Board config header: same partition table as VIM3L, board name hk1box.
sed -e 's/khadas VIM3L Android/HK1 Box Android (boots from TF card)/' \
    -e 's/"board=vim3l\\0"/"board=hk1box\\0"/' \
    -e 's/"board_name=vim3l\\0"/"board_name=hk1box\\0"/' \
    include/configs/khadas-vim3l_android.h > include/configs/hk1box_android.h
sed -i 's/#include <configs\/meson64_android.h>/#define ANDROID_MMCDEV "1"\n#include <configs\/meson64_android.h>/' \
    include/configs/hk1box_android.h
# TF-card partition table (shared with make_hk1_sdcard.sh): FAT hk1boot first, then VIM3L's.
python3 "$REPO/scripts/hk1_uboot_parts.py" include/configs/hk1box_android.h "$REPO/scripts/hk1_partitions.txt"

# 2. meson64_android.h: overridable mmcdev, DTB/DTBO index 2 for hk1box, optional GPT check.
python3 "$REPO/scripts/hk1_uboot_patch.py" include/configs/meson64_android.h
sed -i 's/#define ANDROID_MMCDEV "1"/#define ANDROID_MMCDEV "1"\n#define ANDROID_SKIP_GPT_VERIFY/' \
    include/configs/hk1box_android.h

# 3. defconfig: SM1 generic board (sei610), environment never saved, fastboot on the TF card.
sed -e 's/^CONFIG_SYS_BOARD=.*/CONFIG_SYS_BOARD="sei610"/' \
    -e 's/^CONFIG_SYS_CONFIG_NAME=.*/CONFIG_SYS_CONFIG_NAME="hk1box_android"/' \
    -e 's/^CONFIG_DEFAULT_DEVICE_TREE=.*/CONFIG_DEFAULT_DEVICE_TREE="meson-sm1-sei610"/' \
    -e 's/^CONFIG_IDENT_STRING=.*/CONFIG_IDENT_STRING=" hk1box"/' \
    -e 's/^CONFIG_ENV_IS_IN_MMC=y/CONFIG_ENV_IS_NOWHERE=y/' \
    -e '/^CONFIG_SYS_MMC_ENV_DEV=/d' -e '/^CONFIG_SYS_MMC_ENV_PART=/d' \
    -e 's/^CONFIG_FASTBOOT_FLASH_MMC_DEV=.*/CONFIG_FASTBOOT_FLASH_MMC_DEV=1/' \
    configs/khadas-vim3l_android_ab_defconfig > configs/hk1box_android_ab_defconfig
# Debug hook (no serial port on the box): before booting, run hk1.scr from the TF card's
# FAT partition if present. Read-only on the card; edit hk1.scr to change diagnostics.
cat >> configs/hk1box_android_ab_defconfig <<'EOF'
CONFIG_USE_PREBOOT=y
CONFIG_PREBOOT="for d in 1 0; do if fatload mmc ${d}:1 0x8000000 hk1.scr; then echo hk1.scr from mmc ${d}; setenv hk1dev ${d}; source 0x8000000; fi; done"
EOF

export CROSS_COMPILE=aarch64-linux-gnu-
make -s hk1box_android_ab_defconfig
make -s -j"$(nproc)"
grep -q '^CONFIG_ENV_IS_NOWHERE=y' .config
! grep -q '^CONFIG_ENV_IS_IN_MMC=y' .config
mkdir -p "$OUT"
cp u-boot.bin "$OUT/u-boot.bin"
strings u-boot.bin | grep -E "^mmcdev=|board_name=|^partitions=" | head
ls -l "$OUT/u-boot.bin"
