#!/bin/bash
# Build BayLibre AOSP 14 yukawa (64-bit) with the tablet launcher.
# Run as the build user:  wsl -d Ubuntu-24.04 --cd /mnt/e/MyRepo/hk1box -- bash scripts/build_yukawa.sh [target...]
# Default board is VIM3L (S905D3, SM1 family, closest to the HK1 Box's S905X3).
set -o pipefail
AOSP="${AOSP_SRC:-$HOME/android/aosp-yukawa}"
VARIANT="${VARIANT:-userdebug}"
LOG="$HOME/android/build-$(date +%Y%m%d-%H%M).log"

export TARGET_VIM3L=true
export TARGET_USE_TABLET_LAUNCHER=true
# ccache must stay off: AOSP 14's build sandbox makes its cache dir read-only.
unset USE_CCACHE CCACHE_EXEC

cd "$AOSP" || exit 1
source build/envsetup.sh
lunch "yukawa-$VARIANT" || lunch "yukawa-trunk_staging-$VARIANT" || exit 1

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
