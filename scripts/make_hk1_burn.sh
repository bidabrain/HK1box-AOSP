#!/bin/bash
# Build a USB Burning Tool package (Amlogic v2 .img) that installs our AOSP 14 on the HK1 Box
# eMMC, for any eMMC size. Run in WSL after an HK1_STORAGE=emmc build of AOSP and u-boot:
#   wsl -d Ubuntu-24.04 --cd /mnt/e/MyRepo/hk1box -- bash scripts/make_hk1_burn.sh [stock.img]
# stock.img: SlimBOX AOSP 9.20 burn package (default rom/img/sbx_hk1_box_aosp_9_20.img); its
# bootloader, DDR init, env defaults, recovery, dtbo and vbmeta are kept as they are (the logo
# becomes the "android" wordmark).
# Output: out/burn/hk1box-aosp14-usbburn.img
#
# How the burned box boots, with the stock bootloader and its *default* environment:
#   stock u-boot: bootcmd=run storeboot -> imgread kernel boot; bootm
#   -> "boot" partition = Android boot image whose kernel is our u-boot (arm64 Image + trampoline)
#   -> our u-boot: no or wrong backup GPT -> writes it for this eMMC's size (backup GPT only,
#      HK1_GPT_BACKUP_ONLY) -> boot_a / dtbo_a / super as usual; userdata is formatted by Android.
# Partition table in the package's _aml_dtb (the stock u-boot builds its own table, MPT, from it
# at burn time): stock entries up to "tee" unchanged, then one partition "hk1aosp" from 1494 MiB
# to the end of the eMMC instead of vendor/odm/system/product/data. Its image is one sparse file
# with our partitions at their GPT offsets (hk1_partitions_emmc.txt).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
STOCK="${1:-$REPO/rom/img/sbx_hk1_box_aosp_9_20.img}"
P="${PRODUCT_OUT:-$HOME/android/aosp-yukawa/out/target/product/yukawa}"
UBOOT="$REPO/out/uboot-hk1-emmc/u-boot.bin"
TABLE="$REPO/scripts/hk1_partitions_emmc.txt"
OUT="$REPO/out/burn"
W="$HOME/android/burn"
PY="python3 $REPO/tools/hk1_burnpkg.py"
die() { echo "ERROR: $*" >&2; exit 1; }

# inputs must be the eMMC variants
grep -q '^require board=hk1box' "$P/android-info.txt" || die "not an hk1box AOSP build"
c=$(strings "$P/boot.img" | grep 'androidboot.boot_devices=' | head -1 || true)
case "$c" in *boot_devices=soc/ffe07000.mmc*) ;; *) die "AOSP is not an HK1_STORAGE=emmc build" ;; esac
ustr=$(strings "$UBOOT")   # (no "strings | grep -q": SIGPIPE under pipefail)
grep -qx 'mmcdev=2' <<<"$ustr" || die "$UBOOT is not the eMMC u-boot"
grep -q 'HK1: writing backup GPT only' <<<"$ustr" || die "$UBOOT lacks HK1_GPT_BACKUP_ONLY"

mkdir -p "$W" "$OUT"
cd "$W"
rm -rf stock && python3 "$REPO/tools/aml_unpack.py" "$STOCK" stock >/dev/null

# 1. partition table for the burn: drop vendor/odm/system/product, "data" -> "hk1aosp"
cp stock/_aml_dtb.PARTITION aml_dtb.dtb
n=$(fdtget -t u aml_dtb.dtb /partitions parts)
declare -A node_of
for node in $(fdtget -l aml_dtb.dtb /partitions); do
  node_of[$(fdtget -t u aml_dtb.dtb /partitions/$node phandle)]=$node
done
keep=()
for i in $(seq 0 $((n - 1))); do
  node=${node_of[$(fdtget -t u aml_dtb.dtb /partitions part-$i)]}
  case "$node" in vendor|odm|system|product) ;; *) keep+=("$node") ;; esac
done
[ "${keep[-1]}" = data ] || die "stock table does not end with data: ${keep[*]}"
for i in $(seq 0 $((n - 1))); do fdtput -d aml_dtb.dtb /partitions part-$i; done
for i in "${!keep[@]}"; do
  fdtput -t u aml_dtb.dtb /partitions part-$i "$(fdtget -t u aml_dtb.dtb /partitions/${keep[$i]} phandle)"
done
fdtput -t u aml_dtb.dtb /partitions parts ${#keep[@]}
fdtput -t s aml_dtb.dtb /partitions/data pname hk1aosp
fdtput -t u aml_dtb.dtb /partitions/data mask 1
for node in vendor odm system product; do fdtput -r aml_dtb.dtb /partitions/$node; done
echo "burn partition order: ${keep[*]}  (data -> hk1aosp)"

# 2. the stock "boot" partition: an Android boot image whose kernel is our u-boot behind a small
#    trampoline with an arm64 Image header (android/hk1box/tools/uboot_tramp.S), loaded at
#    kernel_addr 0x20080000: bootm refuses a kernel_addr overlapping the boot image it was read
#    into (storeboot: 0x1080000); the trampoline copies u-boot.bin to 0x1000000 and jumps there.
#    (A legacy uImage works only with a direct "bootm", not inside an Android boot image.)
aarch64-linux-gnu-as -o tramp.o "$REPO/android/hk1box/tools/uboot_tramp.S"
aarch64-linux-gnu-objcopy -O binary -j .text tramp.o tramp.bin
$PY tramp tramp.bin "$UBOOT" uboot_image.bin
$PY bootimg uboot_image.bin aml_dtb.dtb chain_boot.img

# 2b. boot logo: the "android" wordmark instead of the stock SlimBOX picture, in both the stock
#     'logo' partition (shown by the stock u-boot) and ours (shown by our u-boot). Made by
#     tools/aml_logo.py (needs Pillow) from the AOSP boot animation mask; without Pillow here,
#     the copies already in out/logo are used (make them on any machine with Pillow:
#     python tools/aml_logo.py android-logo-mask.png <stock logo.PARTITION> out/logo).
LOGOS="$REPO/out/logo"
MASK="$(dirname "$P")/../../../../frameworks/base/core/res/assets/images/android-logo-mask.png"
if python3 -c 'import PIL' 2>/dev/null; then
  mkdir -p "$LOGOS"
  python3 "$REPO/tools/aml_logo.py" "$MASK" stock/logo.PARTITION "$LOGOS"
fi
[ -s "$LOGOS/logo.PARTITION" ] && [ -s "$LOGOS/uboot_logo.bmp" ] ||
  die "no boot logo in $LOGOS (see tools/aml_logo.py)"
head -c 24 "$LOGOS/logo.PARTITION" | grep -q 'AML_RES!' || die "$LOGOS/logo.PARTITION: not an AML_RES image"

# 3. hk1aosp: our partitions at their offsets from 1494 MiB (sectors, from the table)
awk '{sub(/#.*/, "")} NF {print $1, $2, $3}' "$TABLE" | python3 -c '
import sys
unit = {"K": 2, "M": 2048, "G": 2048 * 1024}
pos = None
for name, size, *start in (l.split() for l in sys.stdin):
    if start: pos = int(start[0][:-1]) * unit[start[0][-1]]
    n = 1 << 40 if size == "-" else int(size[:-1]) * unit[size[-1]]
    print(name, pos, n); pos += n' > layout.txt
[ "$(awk 'NR==1{print $2}' layout.txt)" = $((1494 * 2048)) ] || die "first partition not at 1494 MiB"
$PY sparse layout.txt hk1aosp.simg \
  hk1uboot="$UBOOT" logo="$LOGOS/uboot_logo.bmp" misc=zero:524288 frp=zero:524288 \
  dtbo_a="$P/dtbo-unsigned.img" dtbo_b="$P/dtbo-unsigned.img" \
  vbmeta_a=zero:524288 vbmeta_b=zero:524288 \
  boot_a="$P/boot.img" boot_b="$P/boot.img" super="$P/super.img" \
  metadata=zero:1048576 userdata=zero:1048576

# 4. the package
$PY pack "$STOCK" "$OUT/hk1box-aosp14-usbburn.img" \
  -vendor.PARTITION -odm.PARTITION -system.PARTITION -product.PARTITION \
  _aml_dtb.PARTITION=aml_dtb.dtb boot.PARTITION=chain_boot.img logo.PARTITION="$LOGOS/logo.PARTITION" hk1aosp.PARTITION=hk1aosp.simg
cp layout.txt aml_dtb.dtb chain_boot.img "$OUT/"
ls -l "$OUT/hk1box-aosp14-usbburn.img"
