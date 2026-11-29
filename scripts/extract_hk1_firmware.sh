#!/bin/bash
# Pull the AP6335 (BCM4339 Wi-Fi + BCM4335C0 BT) firmware out of the stock SlimBOX vendor
# image and name it the way mainline brcmfmac / hci_bcm look for it.
# Output: out/hk1-firmware/brcm/ (not committed: vendor blobs).
# Run:  wsl -d Ubuntu-24.04 --cd /mnt/e/MyRepo/hk1box -- bash scripts/extract_hk1_firmware.sh
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="${1:-$REPO/rom/unpacked/vendor.raw}"
OUT="$REPO/out/hk1-firmware/brcm"
mkdir -p "$OUT"

grab() {  # path-in-image dest-name
  debugfs -R "dump -p $1 $OUT/$2" "$VENDOR" 2>/dev/null
  [ -s "$OUT/$2" ] || { echo "missing $1 in $VENDOR" >&2; exit 1; }
}
grab /etc/wifi/6335/fw_bcm4339a0_ag.bin brcmfmac4339-sdio.bin
grab /etc/wifi/6335/nvram_ap6335.txt    brcmfmac4339-sdio.txt
grab /etc/bluetooth/bcm4335c0.hcd       BCM4335C0.hcd
chmod 0644 "$OUT"/*
sha1sum "$OUT"/*
