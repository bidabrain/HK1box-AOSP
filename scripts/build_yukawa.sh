#!/bin/bash
# Build BayLibre AOSP 14 yukawa (64-bit) with the tablet launcher.
# Run as the build user:  wsl -d Ubuntu-24.04 --cd /mnt/e/MyRepo/hk1box -- bash scripts/build_yukawa.sh [target...]
# BOARD=hk1box (default) applies scripts/apply_hk1_android.sh and boots from the TF card;
# BOARD=vim3l builds BayLibre's stock VIM3L config.
set -o pipefail
AOSP="${AOSP_SRC:-$HOME/android/aosp-yukawa}"
VARIANT="${VARIANT:-userdebug}"
LOG="$HOME/android/build-$(date +%Y%m%d-%H%M).log"

BOARD="${BOARD:-hk1box}"
case "$BOARD" in
  hk1box) bash "$(dirname "$0")/apply_hk1_android.sh" || exit 1; export TARGET_HK1BOX=true ;;
  vim3l)  export TARGET_VIM3L=true ;;
  *) echo "unknown BOARD=$BOARD" >&2; exit 1 ;;
esac
export TARGET_USE_TABLET_LAUNCHER=true
# HK1_PUBLIC=1: a neutral build user and host (otherwise the build machine's user and host
# names go into the fingerprint, ro.build.user and ro.build.host).
if [ "${HK1_PUBLIC:-0}" = 1 ]; then
  export BUILD_USERNAME=hk1box BUILD_HOSTNAME=hk1box
fi
# ccache must stay off: AOSP 14's build sandbox makes its cache dir read-only.
unset USE_CCACHE CCACHE_EXEC

cd "$AOSP" || exit 1
source build/envsetup.sh
lunch "yukawa-$VARIANT" || lunch "yukawa-trunk_staging-$VARIANT" || exit 1

# An earlier private build leaves its adb key (with user@host) in the output tree, and an
# incremental build packs it into boot.img's recovery ramdisk again: drop it and what holds it.
if [ "${HK1_PUBLIC:-0}" = 1 ]; then
  for k in "$ANDROID_PRODUCT_OUT"/{recovery/root,root,system/etc/security}/adb_keys; do
    [ -e "$k" ] || continue
    echo "public build: removing stale $k"
    rm -f "$k" "$ANDROID_PRODUCT_OUT"/{ramdisk-recovery,boot,ramdisk-debug,boot-debug,ramdisk-test-harness,boot-test-harness}.img
  done
fi

echo "== build start $(date), log $LOG ==" | tee "$LOG"
start=$(date +%s)
m -j"$(nproc)" "$@" 2>&1 | tee -a "$LOG"
rc=${PIPESTATUS[0]}
mins=$(( ($(date +%s) - start) / 60 ))
if [ "$rc" -eq 0 ]; then
  echo "== build OK in ${mins} min $(date) ==" | tee -a "$LOG"
  ls -lh "$ANDROID_PRODUCT_OUT"/*.img | tee -a "$LOG"
else
  echo "== build FAILED (rc=$rc) after ${mins} min $(date) ==" | tee -a "$LOG"
fi
exit "$rc"
