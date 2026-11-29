#!/bin/bash
# Sync LineageOS 21 (Android 14) source into the Ubuntu-24.04 WSL distro.
# Run as the build user:  wsl -d Ubuntu-24.04 --cd /mnt/e/MyRepo/hk1box -- bash scripts/sync_lineage.sh
# Safe to re-run: repo resumes where it stopped.
set -uo pipefail
export PATH="$HOME/bin:$PATH"
SRC="${LINEAGE_SRC:-$HOME/android/lineage}"
JOBS="${JOBS:-8}"
LOG="$HOME/android/sync.log"

mkdir -p "$SRC"
cd "$SRC"

git config --global user.name >/dev/null || git config --global user.name "builder"
git config --global user.email >/dev/null || git config --global user.email "builder@localhost"
git config --global color.ui false
git lfs install --skip-repo >/dev/null

if [ ! -d .repo ]; then
  # --depth=1 keeps history out, roughly halving the download.
  repo init -u https://github.com/LineageOS/android.git -b lineage-21.0 \
    --git-lfs --depth=1 --no-clone-bundle || exit 1
fi

for attempt in 1 2 3 4 5; do
  echo "== repo sync attempt $attempt $(date) ==" | tee -a "$LOG"
  if repo sync -c -j"$JOBS" --no-tags --no-clone-bundle --optimized-fetch --prune 2>&1 | tee -a "$LOG"; then
    echo "== sync finished $(date) ==" | tee -a "$LOG"
    du -sh "$SRC" | tee -a "$LOG"
    exit 0
  fi
  echo "== sync failed, retrying in 60s ==" | tee -a "$LOG"
  sleep 60
done
echo "== sync gave up after 5 attempts ==" | tee -a "$LOG"
exit 1
