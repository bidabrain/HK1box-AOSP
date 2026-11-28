#!/usr/bin/env bash
# Build the tablet-mod USB Burning Tool image from the stock SlimBOX AOSP 9.20 image.
# Runs in Git Bash on Windows: Python on the Windows side, debugfs/e2fsck inside WSL (no sudo needed).
#
# usage: scripts/build_tablet.sh [stock.img] [out.img]
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
STOCK=${1:-$ROOT/rom/img/sbx_hk1_box_aosp_9_20.img}
OUT=${2:-$ROOT/out/hk1box_slimbox_aosp9.20_tablet.img}
WORK=$ROOT/rom/work
UNP=$ROOT/rom/unpacked
PY=${PY:-python}

to_wsl() { # /e/foo -> /mnt/e/foo
  local p; p=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
  echo "/mnt/${p:1:1}${p:2}"
}
wsl_run() { MSYS_NO_PATHCONV=1 wsl.exe -d "${WSL_DISTRO:-Ubuntu}" -- bash -c "$1"; }

mkdir -p "$WORK" "$UNP" "$(dirname "$OUT")"

echo "== unpack"
"$PY" "$ROOT/tools/aml_unpack.py" "$STOCK" "$UNP" >/dev/null
"$PY" "$ROOT/tools/simg2img.py" "$UNP/system.PARTITION" "$WORK/system.raw"

echo "== extract and patch build.prop"
SYS_W=$(to_wsl "$WORK/system.raw")
wsl_run "/usr/sbin/debugfs -R 'cat /system/build.prop' '$SYS_W' 2>/dev/null" > "$WORK/build.prop.orig"
sed -e 's/^ro\.build\.characteristics=.*/ro.build.characteristics=tablet/' \
    -e 's/^ro\.product\.version=\(.*\)$/ro.product.version=\1 tablet-mod/' \
    "$WORK/build.prop.orig" > "$WORK/build.prop"
grep -q '^ro.build.characteristics=tablet$' "$WORK/build.prop"
printf 'u:object_r:system_file:s0\0' > "$WORK/selinux_system_file.bin"

echo "== apply changes with debugfs"
cat > "$WORK/mod.cmds" <<EOF
rm /system/build.prop
write $(to_wsl "$WORK/build.prop") /system/build.prop
set_inode_field /system/build.prop mode 0100600
set_inode_field /system/build.prop uid 0
set_inode_field /system/build.prop gid 0
set_inode_field /system/build.prop flags 0x80080
ea_set -f $(to_wsl "$WORK/selinux_system_file.bin") /system/build.prop security.selinux
rm /system/priv-app/SBXlauncher_9/oat/arm/SBXlauncher_9.odex
rm /system/priv-app/SBXlauncher_9/oat/arm/SBXlauncher_9.vdex
rmdir /system/priv-app/SBXlauncher_9/oat/arm
rmdir /system/priv-app/SBXlauncher_9/oat
rm /system/priv-app/SBXlauncher_9/SBXlauncher_9.apk
rmdir /system/priv-app/SBXlauncher_9
EOF
wsl_run "/usr/sbin/debugfs -w -f '$(to_wsl "$WORK/mod.cmds")' '$SYS_W' >/dev/null 2>&1"

echo "== vendor: report USB camera as back-facing"
"$PY" "$ROOT/tools/simg2img.py" "$UNP/vendor.PARTITION" "$WORK/vendor.raw"
VEN_W=$(to_wsl "$WORK/vendor.raw")
wsl_run "/usr/sbin/debugfs -R 'cat /build.prop' '$VEN_W' 2>/dev/null" > "$WORK/vendor.build.prop.orig"
sed -e 's/^ro\.media\.camera_usb\.faceback=.*/ro.media.camera_usb.faceback=true/' \
    "$WORK/vendor.build.prop.orig" > "$WORK/vendor.build.prop"
grep -q '^ro.media.camera_usb.faceback=true$' "$WORK/vendor.build.prop"
printf 'u:object_r:vendor_file:s0\0' > "$WORK/selinux_vendor_file.bin"

echo "== vendor: show status/navigation bars on first boot"
wsl_run "/usr/sbin/debugfs -R 'cat /bin/factoryreset.sh' '$VEN_W' 2>/dev/null" > "$WORK/factoryreset.sh.orig"
sed -e 's/^settings put system hide_bar_status 1$/settings put system hide_bar_status 0/' \
    -e 's/^settings put system hide_nav_bar_status 1$/settings put system hide_nav_bar_status 0/' \
    "$WORK/factoryreset.sh.orig" > "$WORK/factoryreset.sh"
grep -q '^settings put system hide_bar_status 0$' "$WORK/factoryreset.sh"
grep -q '^settings put system hide_nav_bar_status 0$' "$WORK/factoryreset.sh"

cat > "$WORK/vendor.cmds" <<EOF
rm /build.prop
write $(to_wsl "$WORK/vendor.build.prop") /build.prop
set_inode_field /build.prop mode 0100600
set_inode_field /build.prop uid 0
set_inode_field /build.prop gid 0
set_inode_field /build.prop flags 0x80080
ea_set -f $(to_wsl "$WORK/selinux_vendor_file.bin") /build.prop security.selinux
rm /bin/factoryreset.sh
write $(to_wsl "$WORK/factoryreset.sh") /bin/factoryreset.sh
set_inode_field /bin/factoryreset.sh mode 0100755
set_inode_field /bin/factoryreset.sh uid 0
set_inode_field /bin/factoryreset.sh gid 2000
set_inode_field /bin/factoryreset.sh flags 0x80080
ea_set -f $(to_wsl "$WORK/selinux_vendor_file.bin") /bin/factoryreset.sh security.selinux
EOF
wsl_run "/usr/sbin/debugfs -w -f '$(to_wsl "$WORK/vendor.cmds")' '$VEN_W' >/dev/null 2>&1"

echo "== fsck"
for IMG in "$SYS_W" "$VEN_W"; do
  wsl_run "cp '$IMG' /tmp/hk1_fsck.img && /usr/sbin/e2fsck -fn /tmp/hk1_fsck.img; rc=\$?; rm -f /tmp/hk1_fsck.img; exit \$rc"
done

echo "== sparse + repack"
"$PY" "$ROOT/tools/img2simg.py" --like "$UNP/system.PARTITION" "$WORK/system.raw" "$WORK/system.simg"
"$PY" "$ROOT/tools/img2simg.py" --like "$UNP/vendor.PARTITION" "$WORK/vendor.raw" "$WORK/vendor.simg"
"$PY" "$ROOT/tools/aml_repack.py" "$STOCK" "$OUT" \
  "system.PARTITION=$WORK/system.simg" "vendor.PARTITION=$WORK/vendor.simg"
echo "done: $OUT"
