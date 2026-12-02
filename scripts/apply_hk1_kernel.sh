#!/bin/bash
# Add the HK1 Box DTBs to BayLibre's yukawa 6.1 kernel tree. Idempotent.
# Run as the build user:  wsl -d Ubuntu-24.04 --cd /mnt/e/MyRepo/hk1box -- bash scripts/apply_hk1_kernel.sh
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
KERNEL="${KERNEL_SRC:-$HOME/android/kernel-yukawa}"
DTS="$KERNEL/common/arch/arm64/boot/dts/amlogic"

cp "$REPO/hk1-dts/meson-sm1-hk1box-vontar-x3.dts" "$REPO/hk1-dts/meson-sm1-hk1box-android.dts" "$DTS/"

python3 - "$DTS/Makefile" "$KERNEL/yukawa-device/BUILD.bazel" <<'PY'
import sys, re
mk, bazel = sys.argv[1], sys.argv[2]

s = open(mk).read()
for name in ("meson-sm1-hk1box-vontar-x3", "meson-sm1-hk1box-android"):
    line = f"dtb-$(CONFIG_ARCH_MESON) += {name}.dtb\n"
    if line not in s:
        anchor = "dtb-$(CONFIG_ARCH_MESON) += meson-sm1-khadas-vim3l-android.dtb\n"
        s = s.replace(anchor, anchor + line, 1)
open(mk, "w").write(s)

b = open(bazel).read()
out_anchor = '"arch/arm64/boot/dts/amlogic/meson-sm1-khadas-vim3l-android.dtb",\n'
for name in ("meson-sm1-hk1box-vontar-x3", "meson-sm1-hk1box-android"):
    entry = f'"arch/arm64/boot/dts/amlogic/{name}.dtb",\n'
    if entry not in b:
        i = b.index(out_anchor)
        indent = b[b.rindex("\n", 0, i) + 1:i]
        b = b.replace(out_anchor, out_anchor + indent + entry, 1)
        out_anchor = entry
dtbo_anchor = '":yukawa/meson-g12b-a311d-khadas-vim3-android.dtb",\n'
dtbo_entry = '":yukawa/meson-sm1-hk1box-android.dtb",\n'
if dtbo_entry not in b:
    i = b.index(dtbo_anchor)
    indent = b[b.rindex("\n", 0, i) + 1:i]
    b = b.replace(dtbo_anchor, dtbo_anchor + indent + dtbo_entry, 1)
open(bazel, "w").write(b)
PY

# CPU frequency scaling: BayLibre's config has no cpufreq driver, so the A55s stay at the
# 1.2 GHz u-boot left them at. cpufreq-dt (built in: no KMI symbol-list changes) uses the
# DT opp-table + the PWM vddcpu regulator; cpufreq-dt-platdev creates its device for any
# CPU node with operating-points-v2.
FRAG="$KERNEL/common/arch/arm64/configs/amlogic_gki.fragment"
grep -q '^CONFIG_CPUFREQ_DT=y' "$FRAG" || printf '\n# HK1 Box: CPU DVFS\nCONFIG_CPUFREQ_DT=y\n' >> "$FRAG"

# Hardware video decoding: mainline's staging Amlogic vdec (H.264 / VP9 on SM1) as a module,
# used by Android through external/v4l2_codec2. Firmware ships in yukawa's video_firmware.
grep -q '^CONFIG_VIDEO_MESON_VDEC=m' "$FRAG" || \
  printf '\n# HK1 Box: hardware video decoder (V4L2 stateful)\nCONFIG_STAGING_MEDIA=y\nCONFIG_VIDEO_MESON_VDEC=m\n' >> "$FRAG"
python3 - "$KERNEL/yukawa-device/BUILD.bazel" <<'PY'
import sys
p = sys.argv[1]
b = open(p).read()
entry = '"drivers/staging/media/meson/vdec/meson-vdec.ko",\n'
anchor = '"drivers/spi/spi-meson-spicc.ko",\n'
if entry not in b:
    i = b.index(anchor)
    indent = b[b.rindex("\n", 0, i) + 1:i]
    b = b.replace(anchor, anchor + indent + entry, 1)
    open(p, "w").write(b)
PY

grep -n hk1box "$DTS/Makefile" "$KERNEL/yukawa-device/BUILD.bazel"
grep -n "CPUFREQ_DT\|MESON_VDEC\|STAGING_MEDIA" "$FRAG"
grep -n meson-vdec "$KERNEL/yukawa-device/BUILD.bazel"
