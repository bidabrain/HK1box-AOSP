#!/bin/bash
# Install AOSP 14 (HK1 variant, HK1_STORAGE=emmc build) on the HK1 Box eMMC, keeping the stock
# Amlogic boot area (first 1494 MiB: bootloader, partition table, env, logo, recovery, ...).
#
#   stock u-boot (eMMC, unchanged) --bootcmd: mmc read hk1uboot--> our u-boot (RAM)
#   --> boot_a / dtbo_a / super on the eMMC (backup GPT only, kernel "gpt" parameter)
#
# The stock bootloader occupies LBA 1.., where the primary GPT would go, so the eMMC only gets
# a protective MBR in LBA 0 (unused, zero on the stock layout) and the backup GPT in its last
# 33 sectors. Linux ("gpt" on the command line) and u-boot both fall back to the backup GPT.
#
# Run on the PC (Git Bash), with the box running our Android 14 from the TF card:
#   bash scripts/make_hk1_emmc.sh prepare      build out/emmc/ (GPT sectors, images, scripts)
#   bash scripts/make_hk1_emmc.sh check        read-only checks on the box, print the plan
#   bash scripts/make_hk1_emmc.sh write  --go  write GPT + images to the eMMC   (ERASES SlimBOX)
#   bash scripts/make_hk1_emmc.sh verify       read back and compare md5s
#   bash scripts/make_hk1_emmc.sh update super [boot_a ...] --go
#                                              rewrite just these partitions (keeps GPT and /data)
# Without --go, "write" only prints what it would do.
#
# Then switch the stock bootcmd once (the stock u-boot writes its own env with saveenv):
#   mkimage -A arm -O linux -T script -C none -n aml_autoscript -d scripts/hk1_emmc_bootcmd.cmd \
#     aml_autoscript   -> put it on the TF card's FAT (keep the original), `adb shell reboot update`,
#   then restore the TF card's original aml_autoscript. Back up the stock env (8 MiB at 1236 MiB)
#   first; writing it back undoes the switch.
# Notes from the first install (2026-12-04):
#  - after saveenv the stock u-boot failed the following fatload from the TF card and fell back to
#    the SlimBOX recovery; the switch was saved anyway.
#  - the hold-reset-at-power-on "update" boot (aml_autoscript on the TF card) stays the rescue path.
#  - "prepare" makes new random GPT GUIDs every run; to update single partitions on an installed
#    box, write them by name from the running system instead of rerunning "write".
set -euo pipefail
export MSYS_NO_PATHCONV=1
REPO="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$REPO/out/emmc"
TABLE="$REPO/scripts/hk1_partitions_emmc.txt"
ADB="adb ${HK1_ADB:+-s $HK1_ADB}"   # HK1_ADB=<box-ip>:5555 for network adb
EMMC=/dev/block/mmcblk1            # eMMC in our 6.1 kernel (the TF card is mmcblk0)
EMMC_SECTORS=122142720             # 64 GB SK Hynix in this box
STOCK_KEEP_MIB=1494                # never write below this, except the protective MBR (LBA 0)
TMP=/data/local/tmp/hk1emmc        # staging on the TF card's /data (not the eMMC)
CHUNK_MIB=512

die() { echo "ERROR: $*" >&2; exit 1; }
wsl_run() { wsl -d Ubuntu-24.04 -- bash -c "$1"; }
part() { awk -v n="$1" '$1==n {print $2, $3}' "$OUT/layout.txt"; }   # name -> start count

prepare() {
  mkdir -p "$OUT"
  local w; w() { echo "/mnt/$(echo "${1:1:1}" | tr 'A-Z' 'a-z')${1:2}"; }   # /e/x -> /mnt/e/x
  wsl -d Ubuntu-24.04 -- bash "$(w "$REPO")/scripts/hk1_emmc_gpt.sh" "$(w "$TABLE")" "$EMMC_SECTORS" \
    "$(w "$OUT")" "$(w "$REPO")/out/uboot-hk1-emmc/u-boot.bin"
  local first; first=$(awk 'NR==1{print $2}' "$OUT/layout.txt")
  [ "$first" -eq $((STOCK_KEEP_MIB * 2048)) ] || die "first partition at sector $first, expected $((STOCK_KEEP_MIB * 2048))"
  # stock u-boot commands (block numbers in hex) for the chainload
  read -r s c < <(part hk1uboot)
  printf 'mmc dev 1; mmc read 0x1000000 0x%x 0x%x; go 0x1000000\n' "$s" "$c" > "$OUT/chain_emmc.cmd"
  cat "$OUT/chain_emmc.cmd"
}

check() {
  [ -s "$OUT/layout.txt" ] || die "run prepare first"
  local rel cmd sz typ mpt
  rel=$($ADB shell getprop ro.build.version.release | tr -d '\r')
  cmd=$($ADB shell cat /proc/cmdline | tr -d '\r')
  sz=$($ADB shell cat /sys/block/mmcblk1/size | tr -d '\r')
  typ=$($ADB shell cat /sys/block/mmcblk1/device/type | tr -d '\r')
  mpt=$($ADB shell "dd if=$EMMC bs=1048576 skip=36 count=1 2>/dev/null | head -c 3" | tr -d '\r')
  echo "android=$rel emmc_sectors=$sz type=$typ stock_table=$mpt"
  [ "$rel" = 14 ] || die "box is not running our Android 14"
  case "$cmd" in *androidboot.boot_devices=soc/ffe05000.sd*) ;; *) die "Android is not running from the TF card" ;; esac
  [ "$sz" = "$EMMC_SECTORS" ] && [ "$typ" = MMC ] || die "unexpected eMMC ($sz sectors, $typ)"
  [ "$mpt" = MPT ] || die "stock partition table not found at 36 MiB"
  echo "plan (sector start/count on $EMMC):"
  echo "  pmbr       0 1"
  echo "  gpt-backup $((EMMC_SECTORS - 33)) 33"
  awk '{printf "  %-10s %s %s\n", $1, $2, $3}' "$OUT/layout.txt"
}

dd_to() {  # local-file name-or-sector [dry]   write a file at a partition (or sector)
  local f="$1" start count bytes
  if [[ "$2" =~ ^[0-9]+$ ]]; then start=$2; count=$(( ($(stat -c %s "$f") + 511) / 512 ))
  else read -r start count < <(part "$2"); fi
  bytes=$(stat -c %s "$f")
  [ "$bytes" -le $((count * 512)) ] || die "$f ($bytes) larger than $2"
  [ "$start" -eq 0 ] || [ "$start" -ge $((STOCK_KEEP_MIB * 2048)) ] || die "refusing to write $2 below ${STOCK_KEEP_MIB} MiB"
  if [ -z "$GO" ]; then echo "  would write $(basename "$f") ($bytes B) at sector $start"; return; fi
  local off=0 n=0 csize=$((CHUNK_MIB * 1048576))
  $ADB shell "mkdir -p $TMP"
  while [ $off -lt "$bytes" ]; do
    local part_file="$OUT/.chunk"
    dd if="$f" of="$part_file" bs=1M skip=$((off / 1048576)) count=$CHUNK_MIB status=none 2>/dev/null \
      || dd if="$f" of="$part_file" bs=512 skip=$((off / 512)) count=$((csize / 512)) status=none
    $ADB push "$(cygpath -m "$part_file")" "$TMP/chunk" >/dev/null || die "adb push failed"
    $ADB shell "dd if=$TMP/chunk of=$EMMC bs=512 seek=$((start + off / 512)) conv=notrunc 2>/dev/null && sync" || die "dd failed"
    off=$((off + csize)); n=$((n + 1))
  done
  $ADB shell "rm -f $TMP/chunk"
  rm -f "$OUT/.chunk"
  echo "  wrote $(basename "$f") ($bytes B, $n chunk(s)) at sector $start"
}

zero() {  # name MiB   zero the first MiB of a partition (never past its end)
  local start count n; read -r start count < <(part "$1")
  [ "$start" -ge $((STOCK_KEEP_MIB * 2048)) ] || die "refusing to zero $1"
  n=$(( $2 * 2048 )); [ "$n" -le "$count" ] || n=$count
  if [ -z "$GO" ]; then echo "  would zero $n sectors of $1 (sector $start)"; return; fi
  $ADB shell "dd if=/dev/zero of=$EMMC bs=512 seek=$start count=$n 2>/dev/null && sync"
  echo "  zeroed $n sectors of $1"
}

write() {
  check
  echo "== writing to the eMMC ${GO:+(for real)}"
  dd_to "$OUT/u-boot.bin" hk1uboot
  dd_to "$OUT/boot.img" boot_a
  dd_to "$OUT/boot.img" boot_b
  dd_to "$OUT/dtbo-unsigned.img" dtbo_a
  dd_to "$OUT/dtbo-unsigned.img" dtbo_b
  zero misc 1 ; zero metadata 16 ; zero userdata 64
  dd_to "$OUT/super.raw" super
  # partition table last: until here the eMMC still has no GPT at all
  dd_to "$OUT/gpt-backup.bin" $((EMMC_SECTORS - 33))
  dd_to "$OUT/pmbr.bin" 0
  if [ -n "$GO" ]; then verify; fi
}

verify() {
  local name file start count bytes want got
  while read -r name file; do
    if [[ "$name" =~ ^[0-9]+$ ]]; then start=$name; else read -r start count < <(part "$name"); fi
    bytes=$(stat -c %s "$OUT/$file"); want=$(md5sum "$OUT/$file" | cut -d' ' -f1)
    got=$($ADB shell "dd if=$EMMC bs=512 skip=$start count=$(( (bytes + 511) / 512 )) 2>/dev/null | head -c $bytes | md5sum" </dev/null | cut -d' ' -f1)
    printf '  %-10s %s %s\n' "$name" "$([ "$want" = "$got" ] && echo OK || echo MISMATCH)" "$file"
    [ "$want" = "$got" ] || die "md5 mismatch on $name"
  done <<EOF
hk1uboot u-boot.bin
boot_a boot.img
boot_b boot.img
dtbo_a dtbo-unsigned.img
super super.raw
$((EMMC_SECTORS - 33)) gpt-backup.bin
0 pmbr.bin
EOF
  echo "eMMC contents verified"
}

update() {  # rewrite single partitions of an installed box (no GPT, /data kept)
  check
  local p f start count bytes want got
  for p in $PARTS; do
    case "$p" in
      super) f=super.raw ;; boot_a|boot_b) f=boot.img ;; dtbo_a|dtbo_b) f=dtbo-unsigned.img ;;
      hk1uboot) f=u-boot.bin ;; *) die "update: unsupported partition $p" ;;
    esac
    dd_to "$OUT/$f" "$p"
    [ -n "$GO" ] || continue
    read -r start count < <(part "$p")
    bytes=$(stat -c %s "$OUT/$f"); want=$(md5sum "$OUT/$f" | cut -d' ' -f1)
    got=$($ADB shell "dd if=$EMMC bs=512 skip=$start count=$(( (bytes + 511) / 512 )) 2>/dev/null | head -c $bytes | md5sum" </dev/null | cut -d' ' -f1)
    [ "$want" = "$got" ] || die "md5 mismatch on $p"
    echo "  $p verified"
  done
}

GO=""; PARTS=""
cmd="${1:-}"; shift || true
for a in "$@"; do case "$a" in --go) GO=1 ;; *) PARTS="$PARTS $a" ;; esac; done
case "$cmd" in
  prepare) prepare ;;
  check) check ;;
  write) write ;;
  verify) verify ;;
  update) [ -n "$PARTS" ] || die "update: name the partitions (e.g. super)"; update ;;
  *) sed -n '2,20p' "$0"; exit 1 ;;
esac
