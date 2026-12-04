#!/bin/bash
# Build a TF-card image that boots AOSP 14 (yukawa, HK1 variant) on the HK1 Box without
# touching its eMMC:
#   stock u-boot (eMMC) --autoscript on TF FAT--> u-boot.ext (our u-boot, RAM only)
#   --> boot_a/dtbo_a/super on the TF card.
# Output: out/hk1box-aosp14-sdcard.img.xz (write it to the card with balenaEtcher/Rufus).
# Run:  wsl -d Ubuntu-24.04 --cd /mnt/e/MyRepo/hk1box -- bash scripts/make_hk1_sdcard.sh [size]
#   size: image size, default 28G (fits a 32 GB card; userdata gets what is left).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
PRODUCT="${PRODUCT_OUT:-$HOME/android/aosp-yukawa/out/target/product/yukawa}"
UBOOT="$REPO/out/uboot-hk1-tf/u-boot.bin"
TABLE="$REPO/scripts/hk1_partitions.txt"
SIZE="${1:-28G}"
WORK="$HOME/android/sdcard"
IMG="$WORK/hk1box-aosp14-sdcard.img"
OUT="$REPO/out/hk1box-aosp14-sdcard.img.xz"

for f in "$PRODUCT/boot.img" "$PRODUCT/dtbo-unsigned.img" "$PRODUCT/super.img" "$UBOOT"; do
  [ -s "$f" ] || { echo "missing $f" >&2; exit 1; }
done
grep -q "^require board=hk1box" "$PRODUCT/android-info.txt" \
  || { echo "$PRODUCT is not a TARGET_HK1BOX build" >&2; exit 1; }

mkdir -p "$WORK"
rm -f "$IMG"
truncate -s "$SIZE" "$IMG"

# --- GPT, same order and sizes as u-boot's ${partitions} (hk1_uboot_parts.py) -------------
args=(--clear --set-alignment=1)
n=0
while read -r name size _; do
  case "$name" in ''|\#*) continue ;; esac
  n=$((n + 1))
  start=0; [ $n -eq 1 ] && start=2048          # first partition at 1 MiB
  if [ "$size" = "-" ]; then end=0; else end="+$size"; fi
  type=8300; [ "$name" = hk1boot ] && type=0700
  args+=(--new="$n:$start:$end" --change-name="$n:$name" --typecode="$n:$type")
done < <(sed 's/#.*//' "$TABLE")
sgdisk "${args[@]}" "$IMG" >/dev/null
# Hybrid MBR so the stock (2015) u-boot can fatload from partition 1.
sgdisk --hybrid=1:EE "$IMG" >/dev/null   # FAT = MBR entry 1, protective EE last
sgdisk --print "$IMG"

part_offset() {  # name -> "start_sector size_sectors"
  sgdisk --print "$IMG" | awk -v n="$1" '$7==n {print $2, $3-$2+1}'
}
write_part() {  # name file
  read -r start count < <(part_offset "$1")
  local bytes; bytes=$(stat -c %s "$2")
  if [ "$bytes" -gt $((count * 512)) ]; then echo "$2 too big for $1" >&2; exit 1; fi
  dd if="$2" of="$IMG" bs=512 seek="$start" conv=notrunc,sparse status=none
  echo "  $1 <- $(basename "$2") ($bytes bytes)"
}

# --- hk1boot: FAT32 with u-boot.ext and autoscripts for the stock u-boot ------------------
cat > "$WORK/chain.cmd" <<'EOF'
echo "HK1 Box: chainloading AOSP 14 u-boot from TF card"
if fatload mmc 0 0x1000000 u-boot.ext; then go 0x1000000; fi;
if fatload mmc 0:1 0x1000000 u-boot.ext; then go 0x1000000; fi;
EOF
# aml_autoscript runs from the reset-button "update" boot; it only chainloads (no saveenv).
for s in s905_autoscript emmc_autoscript aml_autoscript; do
  mkimage -A arm -O linux -T script -C none -n "$s" -d "$WORK/chain.cmd" "$WORK/$s" >/dev/null
done
read -r start count < <(part_offset hk1boot)
rm -f "$WORK/hk1boot.vfat"
mkfs.vfat -F 32 -n HK1BOOT -C "$WORK/hk1boot.vfat" $((count / 2)) >/dev/null
mcopy -i "$WORK/hk1boot.vfat" "$UBOOT" ::u-boot.ext
mcopy -i "$WORK/hk1boot.vfat" "$WORK/s905_autoscript" "$WORK/emmc_autoscript" "$WORK/aml_autoscript" ::
write_part hk1boot "$WORK/hk1boot.vfat"

# --- Android partitions -------------------------------------------------------------------
write_part boot_a "$PRODUCT/boot.img"
write_part boot_b "$PRODUCT/boot.img"
write_part dtbo_a "$PRODUCT/dtbo-unsigned.img"
write_part dtbo_b "$PRODUCT/dtbo-unsigned.img"
if [ "$(od -An -tx4 -N4 "$PRODUCT/super.img" | tr -d ' ')" = "ed26ff3a" ]; then
  simg2img "$PRODUCT/super.img" "$WORK/super.raw"
  write_part super "$WORK/super.raw"
  rm -f "$WORK/super.raw"
else
  write_part super "$PRODUCT/super.img"
fi
# misc, metadata, userdata stay zero: u-boot sets up slot a, Android formats the rest.

echo "== compressing to $OUT"
xz -T0 -3 -c "$IMG" > "$OUT.tmp" && mv "$OUT.tmp" "$OUT"
ls -l "$OUT"
sha256sum "$OUT"
