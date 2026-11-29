#!/bin/bash
# Add an HK1 Box variant (TARGET_HK1BOX=true) to BayLibre's device/amlogic/yukawa:
#  - DTB/DTBO index 2 = HK1 Box (matches the hk1box u-boot from build_uboot_hk1.sh)
#  - Android boots from the TF card (sd_emmc_b, soc/ffe05000.mmc), eMMC is left alone
#  - AP6335 Wi-Fi/BT firmware from the stock image (extract_hk1_firmware.sh)
# Idempotent: resets the touched files from git first.
# Run:  wsl -d Ubuntu-24.04 --cd /mnt/e/MyRepo/hk1box -- bash scripts/apply_hk1_android.sh
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
AOSP="${AOSP_SRC:-$HOME/android/aosp-yukawa}"
DEV="$AOSP/device/amlogic/yukawa"
FW="$REPO/out/hk1-firmware/brcm"
SD_DEV="soc/ffe05000.mmc"

[ -s "$FW/brcmfmac4339-sdio.bin" ] || bash "$REPO/scripts/extract_hk1_firmware.sh"

cd "$DEV"
git checkout -q -- yukawa.mk device.mk BoardConfig.mk build/tasks/dtimages.mk
rm -rf hk1box && mkdir -p hk1box/brcm
cp "$FW"/* hk1box/brcm/
# android-info.txt for fastboot update checks (TARGET_BOARD_INFO_FILE uses the board name)
printf 'require board=hk1box\n' > board-info/board-info-hk1box.txt
# device.mk copies bootloader/u-boot_k$(TARGET_DEV_BOARD)_ab.bin into the product output.
UBOOT="$REPO/out/uboot-hk1/u-boot.bin"
[ -s "$UBOOT" ] || bash "$REPO/scripts/build_uboot_hk1.sh"
cp "$UBOOT" bootloader/u-boot_khk1box_ab.bin
# Headless box: trust this PC's adb key and listen for adb on TCP 5555 from first boot.
ADBKEY="${ADB_PUBKEY:-/mnt/c/Users/$(cmd.exe /c echo %USERNAME% 2>/dev/null | tr -d '\r')/.android/adbkey.pub}"
[ -s "$ADBKEY" ] || { echo "adb public key not found: $ADBKEY (set ADB_PUBKEY)" >&2; exit 1; }
cp "$ADBKEY" hk1box/adb_keys

# fstab for the TF card: same layout, other controller; no vold-managed SD (it is the system disk).
sed -e "s#/dev/block/platform/soc/ffe07000.mmc/#/dev/block/platform/$SD_DEV/#" \
    -e '/^\*\/block\/mmcblk0/d' fstab.yukawa.ab > hk1box/fstab.hk1box.ab
sed -e "s#/dev/block/platform/soc/ffe07000.mmc/#/dev/block/platform/$SD_DEV/#" \
    -e '/^\*\/block\/mmcblk0/d' fstab.yukawa > hk1box/fstab.hk1box

python3 - "$SD_DEV" <<'PY'
import sys
sd = sys.argv[1]

def patch(path, old, new, count=1):
    s = open(path).read()
    assert old in s, (path, old)
    open(path, "w").write(s.replace(old, new, count))

# Board selection
patch("yukawa.mk", "else ifeq ($(TARGET_VIM3L), true)\n",
      "else ifeq ($(TARGET_HK1BOX), true)\nTARGET_DEV_BOARD := hk1box\nelse ifeq ($(TARGET_VIM3L), true)\n")

# DTB / DTBO lists: append so the existing indexes (0 vim3l, 1 vim3) do not move.
patch("build/tasks/dtimages.mk",
      "\t$(LOCAL_DTB)/meson-g12b-a311d-khadas-vim3.dtb\n",
      "\t$(LOCAL_DTB)/meson-g12b-a311d-khadas-vim3.dtb \\\n\t$(LOCAL_DTB)/meson-sm1-hk1box-vontar-x3.dtb\n")
patch("build/tasks/dtimages.mk",
      "\t$(LOCAL_DTB)/meson-g12b-a311d-khadas-vim3-android.dtb\n",
      "\t$(LOCAL_DTB)/meson-g12b-a311d-khadas-vim3-android.dtb \\\n\t$(LOCAL_DTB)/meson-sm1-hk1box-android.dtb\n")

# Boot device on the kernel command line
patch("BoardConfig.mk",
      "BOARD_KERNEL_CMDLINE += androidboot.boot_devices=soc/ffe07000.mmc \n",
      "ifeq ($(TARGET_HK1BOX), true)\nBOARD_KERNEL_CMDLINE += androidboot.boot_devices=" + sd + "\n"
      "else\nBOARD_KERNEL_CMDLINE += androidboot.boot_devices=soc/ffe07000.mmc\nendif\n")
patch("BoardConfig.mk",
      "TARGET_RECOVERY_FSTAB := device/amlogic/yukawa/fstab.yukawa\nendif\n",
      "TARGET_RECOVERY_FSTAB := device/amlogic/yukawa/fstab.yukawa\nendif\n"
      "ifeq ($(TARGET_HK1BOX), true)\nTARGET_RECOVERY_FSTAB := device/amlogic/yukawa/hk1box/fstab.hk1box\nendif\n")

# fstab + firmware in device.mk
patch("device.mk",
      "ifeq ($(TARGET_AVB_ENABLE), true)\nPRODUCT_COPY_FILES += \\\n    $(LOCAL_PATH)/fstab.yukawa.avb.ab",
      "ifeq ($(TARGET_HK1BOX), true)\nPRODUCT_COPY_FILES += \\\n"
      "    $(LOCAL_PATH)/hk1box/fstab.hk1box.ab:$(TARGET_COPY_OUT_RECOVERY)/root/first_stage_ramdisk/fstab.yukawa \\\n"
      "    $(LOCAL_PATH)/hk1box/fstab.hk1box.ab:$(TARGET_COPY_OUT_VENDOR)/etc/fstab.yukawa \\\n"
      "    $(LOCAL_PATH)/hk1box/fstab.hk1box.ab:$(TARGET_COPY_OUT_VENDOR_RAMDISK)/etc/fstab.yukawa\n"
      "else ifeq ($(TARGET_AVB_ENABLE), true)\nPRODUCT_COPY_FILES += \\\n    $(LOCAL_PATH)/fstab.yukawa.avb.ab")
patch("device.mk", "# BT and Wifi FW\n",
      "# BT and Wifi FW\nifeq ($(TARGET_HK1BOX), true)\nPRODUCT_COPY_FILES += \\\n"
      "    $(LOCAL_PATH)/hk1box/brcm/brcmfmac4339-sdio.bin:$(TARGET_COPY_OUT_VENDOR)/firmware/brcm/brcmfmac4339-sdio.bin \\\n"
      "    $(LOCAL_PATH)/hk1box/brcm/brcmfmac4339-sdio.txt:$(TARGET_COPY_OUT_VENDOR)/firmware/brcm/brcmfmac4339-sdio.txt \\\n"
      "    $(LOCAL_PATH)/hk1box/brcm/BCM4335C0.hcd:$(TARGET_COPY_OUT_VENDOR)/firmware/brcm/BCM4335C0.hcd\n"
      "# No screen: pre-authorize the build PC and start adbd on TCP 5555\n"
      "PRODUCT_ADB_KEYS := $(LOCAL_PATH)/hk1box/adb_keys\n"
      "PRODUCT_PRODUCT_PROPERTIES += service.adb.tcp.port=5555 persist.adb.tcp.port=5555\n"
      "endif\n")
PY

git diff --stat
grep -n hk1box BoardConfig.mk device.mk yukawa.mk build/tasks/dtimages.mk
head -6 hk1box/fstab.hk1box.ab
