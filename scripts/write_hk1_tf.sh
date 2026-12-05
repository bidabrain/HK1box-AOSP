#!/usr/bin/env bash
# Write single partitions of the TF card's Android over adb while the box runs from the eMMC
# (the TF super is busy while the TF system runs). Only ever targets the TF controller
# (ffe05000.sd); refuses anything else. Git Bash on Windows.
#
# usage: scripts/write_hk1_tf.sh <dir> <part>=<file> [<part>=<file> ...]
#   e.g. scripts/write_hk1_tf.sh out/tf-osd2 super=super.raw boot_a=boot.img dtbo_a=dtbo-unsigned.img
# Files must be raw (simg2img a sparse super first). Each is verified by md5 after writing.
set -euo pipefail
export MSYS_NO_PATHCONV=1
ADB="adb ${ADB_SERIAL:+-s $ADB_SERIAL}"
DIR=$1; shift
CHUNK_MIB=64
TMP=/dev/hk1tf.chunk
die() { echo "error: $*" >&2; exit 1; }

$ADB shell 'cat /proc/cmdline' | grep -q 'boot_devices=soc/ffe05000.sd' \
  && die "the box runs from the TF card; boot the eMMC system first"

for spec in "$@"; do
  part=${spec%%=*}; f="$DIR/${spec#*=}"
  [ -f "$f" ] || die "no file $f"
  T=/dev/block/platform/soc/ffe05000.sd/by-name/$part
  dev=$($ADB shell "readlink -f $T" | tr -d '\r')
  [ -n "$dev" ] && [ "$dev" != "$T" ] || die "no TF partition $part"
  sys=$($ADB shell "readlink -f /sys/class/block/${dev##*/}" | tr -d '\r')
  case "$sys" in *ffe05000.sd*) ;; *) die "$part -> $dev is not on the TF card ($sys)";; esac
  psize=$(( $($ADB shell "cat /sys/class/block/${dev##*/}/size" | tr -d '\r') * 512 ))
  bytes=$(stat -c %s "$f")
  [ "$bytes" -le "$psize" ] || die "$f ($bytes B) larger than $part ($psize B)"
  echo "== $part ($dev, $sys): $bytes B"
  n=$(( (bytes + CHUNK_MIB * 1048576 - 1) / (CHUNK_MIB * 1048576) ))
  for ((i = 0; i < n; i++)); do
    dd if="$f" of="$DIR/.chunk" bs=1M skip=$((i * CHUNK_MIB)) count=$CHUNK_MIB status=none
    $ADB push "$(cygpath -m "$DIR/.chunk")" $TMP >/dev/null || die "push failed"
    $ADB shell "dd if=$TMP of=$dev bs=1048576 seek=$((i * CHUNK_MIB)) conv=notrunc,fsync 2>/dev/null" \
      </dev/null || die "dd failed"
    printf '\r  %d/%d' $((i + 1)) $n
  done
  echo
  $ADB shell "rm -f $TMP"; rm -f "$DIR/.chunk"
  want=$(md5sum "$f" | cut -d' ' -f1)
  got=$($ADB shell "head -c $bytes $dev | md5sum" </dev/null | cut -d' ' -f1)
  [ "$want" = "$got" ] || die "$part verify failed ($got != $want)"
  echo "  verified $want"
done
