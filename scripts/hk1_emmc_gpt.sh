#!/bin/bash
# Helper for make_hk1_emmc.sh, run inside WSL: build the eMMC GPT pieces and copy the images.
# usage: hk1_emmc_gpt.sh <table> <emmc-sectors> <out-dir> <u-boot.bin>
set -euo pipefail
TABLE="$1"; SECTORS="$2"; OUT="$3"; UBOOT="$4"
P="${PRODUCT_OUT:-$HOME/android/aosp-yukawa/out/target/product/yukawa}"
W="$HOME/android/emmc"

grep -q '^require board=hk1box' "$P/android-info.txt"
c=$(cat "$P/boot.img" "$P/vendor_boot.img" 2>/dev/null | strings | grep -m1 'androidboot.boot_devices=' || true)
case "$c" in *boot_devices=soc/ffe07000.mmc*) ;; *) echo "not an HK1_STORAGE=emmc build" >&2; exit 1 ;; esac
case " $c " in *" gpt "*) ;; *) echo "kernel command line lacks gpt" >&2; exit 1 ;; esac

mkdir -p "$W" "$OUT"
rm -f "$W/disk.img"
truncate -s $((SECTORS * 512)) "$W/disk.img"
args=(--clear --set-alignment=1)
n=0
while read -r name size start _; do
  case "$name" in ''|\#*) continue ;; esac
  n=$((n + 1)); s=0
  if [ $n -eq 1 ]; then s=$(( ${start%M} * 2048 )); fi
  if [ "$size" = - ]; then e=0; else e="+$size"; fi
  args+=(--new="$n:$s:$e" --change-name="$n:$name" --typecode="$n:8300")
done < <(sed 's/#.*//' "$TABLE")
sgdisk "${args[@]}" "$W/disk.img" >/dev/null
sgdisk --print "$W/disk.img" | awk '/^ +[0-9]+ /{print $7, $2, $3-$2+1}' > "$OUT/layout.txt"
dd if="$W/disk.img" of="$OUT/pmbr.bin" bs=512 count=1 status=none
dd if="$W/disk.img" of="$OUT/gpt-backup.bin" bs=512 skip=$((SECTORS - 33)) count=33 status=none
rm -f "$W/disk.img"

cp "$P/boot.img" "$P/dtbo-unsigned.img" "$OUT/"
cp "$UBOOT" "$OUT/u-boot.bin"
simg2img "$P/super.img" "$OUT/super.raw"
cd "$OUT"
md5sum pmbr.bin gpt-backup.bin u-boot.bin boot.img dtbo-unsigned.img super.raw > md5.txt
cat layout.txt
