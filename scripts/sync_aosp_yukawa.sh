#!/bin/bash
# Sync BayLibre's AOSP 14 tree for Amlogic yukawa (VIM3L = S905D3, same SM1 family as the
# HK1 Box's S905X3) plus its Android 14 kernel tree, into the Ubuntu-24.04 WSL distro.
# Run as the build user:  wsl -d Ubuntu-24.04 --cd /mnt/e/MyRepo/hk1box -- bash scripts/sync_aosp_yukawa.sh
# Safe to re-run: repo resumes where it stopped.
set -uo pipefail
export PATH="$HOME/bin:$PATH"
AOSP="${AOSP_SRC:-$HOME/android/aosp-yukawa}"
KERNEL="${KERNEL_SRC:-$HOME/android/kernel-yukawa}"
JOBS="${JOBS:-8}"
LOG="$HOME/android/sync.log"
MANIFEST=https://gitlab.baylibre.com/baylibre/amlogic/atv/aosp/manifest.git
KMANIFEST=https://gitlab.baylibre.com/baylibre/amlogic/atv/aosp/kernel/manifest.git

git config --global user.name >/dev/null || git config --global user.name "builder"
git config --global user.email >/dev/null || git config --global user.email "builder@localhost"
git config --global color.ui false
git lfs install --skip-repo >/dev/null

sync_tree() {  # dir manifest branch
  mkdir -p "$1" && cd "$1" || return 1
  [ -d .repo ] || repo init -u "$2" -b "$3" --depth=1 --git-lfs --no-clone-bundle || return 1
  for attempt in 1 2 3 4 5; do
    echo "== $1 sync attempt $attempt $(date) ==" | tee -a "$LOG"
    if repo sync -c -j"$JOBS" --no-tags --no-clone-bundle --optimized-fetch --prune 2>&1 | tee -a "$LOG"; then
      echo "== $1 sync finished $(date) ==" | tee -a "$LOG"
      du -sh "$1" | tee -a "$LOG"
      return 0
    fi
    echo "== sync failed, retrying in 60s ==" | tee -a "$LOG"; sleep 60
  done
  return 1
}

sync_tree "$AOSP" "$MANIFEST" yukawa-android-14 || { echo "== AOSP sync gave up ==" | tee -a "$LOG"; exit 1; }
sync_tree "$KERNEL" "$KMANIFEST" yukawa-android14-6.1 || { echo "== kernel sync gave up ==" | tee -a "$LOG"; exit 1; }
echo "== all done $(date) ==" | tee -a "$LOG"
