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

# 2. meson64_android.h: overridable mmcdev, and DTB/DTBO index 2 for hk1box.
python3 - include/configs/meson64_android.h <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
s = s.replace('"mmcdev=2\\0"', '"mmcdev=" ANDROID_MMCDEV "\\0"', 1)
s = s.replace('#define CFG_EXTRA_ENV_SETTINGS',
              '#ifndef ANDROID_MMCDEV\n#define ANDROID_MMCDEV "2"\n#endif\n\n#define CFG_EXTRA_ENV_SETTINGS', 1)
for kind in ("dtb_index", "dtbo_index"):
    old = f'"elif test $board_name = vim3; then " \\\n\t\t"echo \\"  Reading {"DTB" if kind == "dtb_index" else "DTBO"} for vim3...\\"; " \\\n\t\t"setenv {kind} 1;" \\\n'
    new = old + f'\t"elif test $board_name = hk1box; then " \\\n\t\t"setenv {kind} 2;" \\\n'
    assert old in s, kind
    s = s.replace(old, new, 1)
open(p, "w").write(s)
PY

# 3. defconfig: SM1 generic board (sei610), environment never saved, fastboot on the TF card.
sed -e 's/^CONFIG_SYS_BOARD=.*/CONFIG_SYS_BOARD="sei610"/' \
    -e 's/^CONFIG_SYS_CONFIG_NAME=.*/CONFIG_SYS_CONFIG_NAME="hk1box_android"/' \
    -e 's/^CONFIG_DEFAULT_DEVICE_TREE=.*/CONFIG_DEFAULT_DEVICE_TREE="meson-sm1-sei610"/' \
    -e 's/^CONFIG_IDENT_STRING=.*/CONFIG_IDENT_STRING=" hk1box"/' \
    -e 's/^CONFIG_ENV_IS_IN_MMC=y/CONFIG_ENV_IS_NOWHERE=y/' \
    -e '/^CONFIG_SYS_MMC_ENV_DEV=/d' -e '/^CONFIG_SYS_MMC_ENV_PART=/d' \
    -e 's/^CONFIG_FASTBOOT_FLASH_MMC_DEV=.*/CONFIG_FASTBOOT_FLASH_MMC_DEV=1/' \
    configs/khadas-vim3l_android_ab_defconfig > configs/hk1box_android_ab_defconfig

export CROSS_COMPILE=aarch64-linux-gnu-
make -s hk1box_android_ab_defconfig
make -s -j"$(nproc)"
grep -q '^CONFIG_ENV_IS_NOWHERE=y' .config
! grep -q '^CONFIG_ENV_IS_IN_MMC=y' .config
mkdir -p "$OUT"
cp u-boot.bin "$OUT/u-boot.bin"
strings u-boot.bin | grep -E "^mmcdev=|board_name=" | head
ls -l "$OUT/u-boot.bin"
