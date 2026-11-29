#!/bin/bash
# Build BayLibre's yukawa 6.1 kernel (with the HK1 Box DTBs) and copy the results into the
# AOSP tree's device/amlogic/yukawa-kernel/6.1, where boot.img and vendor.img pick them up.
# Run as the build user:  wsl -d Ubuntu-24.04 --cd /mnt/e/MyRepo/hk1box -- bash scripts/build_kernel_yukawa.sh
set -o pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
KERNEL="${KERNEL_SRC:-$HOME/android/kernel-yukawa}"
AOSP="${AOSP_SRC:-$HOME/android/aosp-yukawa}"
DIST_DIR="$AOSP/device/amlogic/yukawa-kernel/6.1"
LOG="$HOME/android/kernel-$(date +%Y%m%d-%H%M).log"

bash "$REPO/scripts/apply_hk1_kernel.sh" || exit 1
cd "$KERNEL" || exit 1
echo "== kernel build start $(date), log $LOG ==" | tee "$LOG"
start=$(date +%s)
# BTF is off: resolve_btfids links host glibc 2.39 headers against the old
# hermetic sysroot (__isoc23_strtol undefined) on Ubuntu 24.04.
tools/bazel run --btf_debug_info=disable //yukawa-device:yukawa_dist -- --dist_dir="$DIST_DIR" 2>&1 | tee -a "$LOG"
rc=${PIPESTATUS[0]}
mins=$(( ($(date +%s) - start) / 60 ))
if [ "$rc" -eq 0 ]; then
  echo "== kernel build OK in ${mins} min $(date) ==" | tee -a "$LOG"
  ls -l "$DIST_DIR"/*hk1box* "$DIST_DIR"/Image* | tee -a "$LOG"
else
  echo "== kernel build FAILED (rc=$rc) after ${mins} min $(date) ==" | tee -a "$LOG"
fi
exit "$rc"
