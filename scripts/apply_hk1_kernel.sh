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

# meson-vdec: single-buffer NV12 capture for H.264. Android's v4l2_codec2 hands the driver one
# gralloc (Mali) dmabuf per frame, but the driver only offered NV12M (separate Y and CbCr
# buffers), so QBUF failed ("invalid dmabuf fd for plane 1"). The NV12 layout matches Mali
# gralloc's NV12 for decoder buffers: stride ALIGN(w, 128), CbCr right after the luma.
# Coded height is ALIGN(h, 64) so the decoder's macroblock rows never spill into CbCr; the
# visible size is reported through G_SELECTION.
VDEC=drivers/staging/media/meson/vdec
git -C "$KERNEL/common" checkout -q -- $VDEC/vdec.c $VDEC/vdec.h $VDEC/vdec_helpers.c $VDEC/vdec_platform.c \
    $VDEC/esparser.c
python3 - "$KERNEL/common/$VDEC" <<'PY'
import sys
d = sys.argv[1]

def patch(name, old, new, count=1):
    p = f"{d}/{name}"
    s = open(p).read()
    assert s.count(old) == count, (name, old)
    open(p, "w").write(s.replace(old, new))

patch("vdec.h", "u32 amvdec_get_output_size(struct amvdec_session *sess);\n",
      "u32 amvdec_get_output_size(struct amvdec_session *sess);\n\n"
      "/* HK1 Box: single-buffer NV12, laid out like Mali gralloc's NV12 decoder buffers */\n"
      "static inline u32 amvdec_nv12_stride(u32 width) { return ALIGN(width, 128); }\n"
      "static inline u32 amvdec_nv12_height(u32 height) { return ALIGN(height, 64); }\n"
      "static inline u32 amvdec_nv12_size(u32 width, u32 height)\n"
      "{\n\treturn amvdec_nv12_stride(width) * amvdec_nv12_height(height) * 3 / 2;\n}\n")

# queue_setup: validate / report one plane
patch("vdec.c",
      "\t\t\tcase V4L2_PIX_FMT_YUV420M:\n\t\t\t\tif (*num_planes != 3 ||\n",
      "\t\t\tcase V4L2_PIX_FMT_NV12:\n"
      "\t\t\t\tif (*num_planes != 1 ||\n"
      "\t\t\t\t    sizes[0] < amvdec_nv12_size(sess->width, sess->height))\n"
      "\t\t\t\t\treturn -EINVAL;\n"
      "\t\t\t\tbreak;\n"
      "\t\t\tcase V4L2_PIX_FMT_YUV420M:\n\t\t\t\tif (*num_planes != 3 ||\n")
patch("vdec.c",
      "\t\tcase V4L2_PIX_FMT_YUV420M:\n\t\t\tsizes[0] = output_size;\n",
      "\t\tcase V4L2_PIX_FMT_NV12:\n"
      "\t\t\tsizes[0] = amvdec_nv12_size(sess->width, sess->height);\n"
      "\t\t\t*num_planes = 1;\n"
      "\t\t\tbreak;\n"
      "\t\tcase V4L2_PIX_FMT_YUV420M:\n\t\t\tsizes[0] = output_size;\n")
# try_fmt: NV12 plane format, coded height aligned
patch("vdec.c",
      "\t\t} else if (pixmp->pixelformat == V4L2_PIX_FMT_YUV420M) {\n",
      "\t\t} else if (pixmp->pixelformat == V4L2_PIX_FMT_NV12) {\n"
      "\t\t\tpfmt[0].bytesperline = amvdec_nv12_stride(pixmp->width);\n"
      "\t\t\tpfmt[0].sizeimage = amvdec_nv12_size(pixmp->width, pixmp->height);\n"
      "\t\t\tpixmp->height = amvdec_nv12_height(pixmp->height);\n"
      "\t\t\tpixmp->num_planes = 1;\n"
      "\t\t} else if (pixmp->pixelformat == V4L2_PIX_FMT_YUV420M) {\n")
# s_fmt: the NV12 capture format carries the aligned height; keep the real picture size
patch("vdec.c",
      "\tvdec_try_fmt_common(sess, num_formats, &format);\n\n"
      "\tsess->width = format.fmt.pix_mp.width;\n"
      "\tsess->height = format.fmt.pix_mp.height;\n",
      "\tvdec_try_fmt_common(sess, num_formats, &format);\n\n"
      "\tif (format.fmt.pix_mp.pixelformat != V4L2_PIX_FMT_NV12) {\n"
      "\t\tsess->width = format.fmt.pix_mp.width;\n"
      "\t\tsess->height = format.fmt.pix_mp.height;\n"
      "\t}\n")
# G_SELECTION: visible rectangle = real picture size
patch("vdec.c",
      "static const struct v4l2_ioctl_ops vdec_ioctl_ops = {\n",
      "static int vdec_g_selection(struct file *file, void *fh,\n"
      "\t\t\t    struct v4l2_selection *s)\n"
      "{\n"
      "\tstruct amvdec_session *sess =\n"
      "\t\tcontainer_of(file->private_data, struct amvdec_session, fh);\n\n"
      "\tif (s->type != V4L2_BUF_TYPE_VIDEO_CAPTURE &&\n"
      "\t    s->type != V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE)\n"
      "\t\treturn -EINVAL;\n\n"
      "\tswitch (s->target) {\n"
      "\tcase V4L2_SEL_TGT_COMPOSE:\n"
      "\tcase V4L2_SEL_TGT_COMPOSE_DEFAULT:\n"
      "\tcase V4L2_SEL_TGT_COMPOSE_BOUNDS:\n"
      "\tcase V4L2_SEL_TGT_CROP:\n"
      "\tcase V4L2_SEL_TGT_CROP_DEFAULT:\n"
      "\tcase V4L2_SEL_TGT_CROP_BOUNDS:\n"
      "\t\tbreak;\n"
      "\tdefault:\n"
      "\t\treturn -EINVAL;\n"
      "\t}\n\n"
      "\ts->r.left = 0;\n"
      "\ts->r.top = 0;\n"
      "\ts->r.width = sess->width;\n"
      "\ts->r.height = sess->height;\n"
      "\treturn 0;\n"
      "}\n\n"
      "static const struct v4l2_ioctl_ops vdec_ioctl_ops = {\n")
patch("vdec.c",
      "\t.vidioc_g_pixelaspect = vdec_g_pixelaspect,\n",
      "\t.vidioc_g_pixelaspect = vdec_g_pixelaspect,\n"
      "\t.vidioc_g_selection = vdec_g_selection,\n")

# canvases + payload
patch("vdec_helpers.c",
      "int amvdec_set_canvases(struct amvdec_session *sess,\n",
      "static int set_canvas_nv12(struct amvdec_session *sess,\n"
      "\t\t\t   struct vb2_buffer *vb, u32 stride,\n"
      "\t\t\t   u32 height, u32 reg)\n"
      "{\n"
      "\tstruct amvdec_core *core = sess->core;\n"
      "\tu8 canvas_id[NUM_CANVAS_NV12];\n"
      "\tdma_addr_t y_paddr = vb2_dma_contig_plane_dma_addr(vb, 0);\n"
      "\tint i, ret;\n\n"
      "\tfor (i = 0; i < NUM_CANVAS_NV12; ++i) {\n"
      "\t\tret = canvas_alloc(sess, &canvas_id[i]);\n"
      "\t\tif (ret)\n"
      "\t\t\treturn ret;\n"
      "\t}\n\n"
      "\t/* Y plane */\n"
      "\tmeson_canvas_config(core->canvas, canvas_id[0], y_paddr,\n"
      "\t\t\t    stride, height, MESON_CANVAS_WRAP_NONE,\n"
      "\t\t\t    MESON_CANVAS_BLKMODE_LINEAR,\n"
      "\t\t\t    MESON_CANVAS_ENDIAN_SWAP64);\n\n"
      "\t/* CbCr plane, right after the luma in the same buffer */\n"
      "\tmeson_canvas_config(core->canvas, canvas_id[1],\n"
      "\t\t\t    y_paddr + stride * height,\n"
      "\t\t\t    stride, height / 2, MESON_CANVAS_WRAP_NONE,\n"
      "\t\t\t    MESON_CANVAS_BLKMODE_LINEAR,\n"
      "\t\t\t    MESON_CANVAS_ENDIAN_SWAP64);\n\n"
      "\tamvdec_write_dos(core, reg,\n"
      "\t\t\t ((canvas_id[1]) << 16) |\n"
      "\t\t\t ((canvas_id[1]) << 8)  |\n"
      "\t\t\t (canvas_id[0]));\n\n"
      "\treturn 0;\n"
      "}\n\n"
      "int amvdec_set_canvases(struct amvdec_session *sess,\n")
patch("vdec_helpers.c",
      "\t\tswitch (pixfmt) {\n\t\tcase V4L2_PIX_FMT_NV12M:\n",
      "\t\tswitch (pixfmt) {\n"
      "\t\tcase V4L2_PIX_FMT_NV12:\n"
      "\t\t\tret = set_canvas_nv12(sess, &buf->vb.vb2_buf,\n"
      "\t\t\t\t\t      amvdec_nv12_stride(sess->width),\n"
      "\t\t\t\t\t      amvdec_nv12_height(sess->height),\n"
      "\t\t\t\t\t      reg_cur);\n"
      "\t\t\tif (ret)\n"
      "\t\t\t\treturn ret;\n"
      "\t\t\tbreak;\n"
      "\t\tcase V4L2_PIX_FMT_NV12M:\n")
patch("vdec_helpers.c",
      "\tswitch (sess->pixfmt_cap) {\n\tcase V4L2_PIX_FMT_NV12M:\n"
      "\t\tvb2_set_plane_payload(&vbuf->vb2_buf, 0, output_size);\n",
      "\tswitch (sess->pixfmt_cap) {\n"
      "\tcase V4L2_PIX_FMT_NV12:\n"
      "\t\tvb2_set_plane_payload(&vbuf->vb2_buf, 0,\n"
      "\t\t\t\t      amvdec_nv12_size(sess->width, sess->height));\n"
      "\t\tbreak;\n"
      "\tcase V4L2_PIX_FMT_NV12M:\n"
      "\t\tvb2_set_plane_payload(&vbuf->vb2_buf, 0, output_size);\n")

# Drain: LAST/EOS was only signalled on a frame finished after V4L2_DEC_CMD_STOP. When every
# frame was already out (no reordering, or a player draining an idle decoder) nothing ever
# completed the drain, and Android players waiting for EOS froze (YouTube in Fennec stopped
# after a quality switch). Finish the drain with an empty LAST buffer in that case.
patch("vdec.c",
      "\t\tesparser_queue_eos(sess->core, data, len);\n"
      "\t\tvdec_wait_inactive(sess);\n"
      "\t}\n\n"
      "\treturn ret;\n",
      "\t\tesparser_queue_eos(sess->core, data, len);\n"
      "\t\tvdec_wait_inactive(sess);\n"
      "\t}\n\n"
      "\tdev_dbg(dev, \"DEC_CMD_STOP: %d bufs in parser, dst %s\\n\",\n"
      "\t\t atomic_read(&sess->esparser_queued_bufs),\n"
      "\t\t v4l2_m2m_num_dst_bufs_ready(sess->m2m_ctx) ? \"ready\" : \"none\");\n"
      "\tif (sess->should_stop && !atomic_read(&sess->esparser_queued_bufs)) {\n"
      "\t\tstatic const struct v4l2_event ev = { .type = V4L2_EVENT_EOS };\n"
      "\t\tstruct vb2_v4l2_buffer *dst = v4l2_m2m_dst_buf_remove(sess->m2m_ctx);\n"
      "\t\tunsigned int i;\n\n"
      "\t\tif (dst) {\n"
      "\t\t\tdev_dbg(dev, \"Drain: no frame pending, sending empty LAST buffer\\n\");\n"
      "\t\t\tfor (i = 0; i < dst->vb2_buf.num_planes; i++)\n"
      "\t\t\t\tvb2_set_plane_payload(&dst->vb2_buf, i, 0);\n"
      "\t\t\tdst->flags |= V4L2_BUF_FLAG_LAST;\n"
      "\t\t\tdst->field = V4L2_FIELD_NONE;\n"
      "\t\t\tdst->sequence = sess->sequence_cap++;\n"
      "\t\t\tv4l2_event_queue_fh(&sess->fh, &ev);\n"
      "\t\t\tv4l2_m2m_buf_done(dst, VB2_BUF_STATE_DONE);\n"
      "\t\t}\n"
      "\t}\n\n"
      "\treturn ret;\n")

# esparser: the input buffers are now imported dmabufs (Codec2, CMA heap, cached), not the
# driver's own coherent memory. The CPU writes the padding + 000001ff search pattern (and the
# client wrote the bitstream) through cached mappings, so clean the caches before the parser
# DMA-reads the packet; otherwise it never finds the pattern ("input parsing error").
patch("esparser.c",
      "\tpad_size = esparser_pad_start_code(core, vb, payload_size);\n"
      "\tret = esparser_write_data(core, phy, payload_size + pad_size);\n",
      "\tpad_size = esparser_pad_start_code(core, vb, payload_size);\n"
      "\tdma_sync_single_for_device(core->dev, phy,\n"
      "\t\t\t\t   min_t(u32, payload_size + pad_size + SEARCH_PATTERN_LEN,\n"
      "\t\t\t\t\t vb2_plane_size(vb, 0)),\n"
      "\t\t\t\t   DMA_TO_DEVICE);\n"
      "\tret = esparser_write_data(core, phy, payload_size + pad_size);\n")

# esparser: Android sends H.264 SPS/PPS as separate codec-config buffers. They produce no
# picture, but were counted in esparser_queued_bufs and got a timestamp entry, so the count
# never got back to the "last frame" value (no LAST/EOS on drain) and output timestamps could
# be matched to the wrong input. Don't count / timestamp buffers without a slice NAL.
patch("esparser.c",
      "static int\nesparser_queue(struct amvdec_session *sess, struct vb2_v4l2_buffer *vbuf)\n",
      "/* HK1 Box: true if an H.264 Annex-B buffer contains a coded slice (NAL type 1..5) */\n"
      "static bool esparser_h264_has_picture(const u8 *p, u32 size)\n"
      "{\n"
      "\tu32 i;\n\n"
      "\tfor (i = 0; i + 3 < size; i++) {\n"
      "\t\tif (p[i] == 0 && p[i + 1] == 0 && p[i + 2] == 1) {\n"
      "\t\t\tu8 type = p[i + 3] & 0x1f;\n\n"
      "\t\t\tif (type >= 1 && type <= 5)\n"
      "\t\t\t\treturn true;\n"
      "\t\t\ti += 2;\n"
      "\t\t}\n"
      "\t}\n"
      "\treturn false;\n"
      "}\n\n"
      "static int\nesparser_queue(struct amvdec_session *sess, struct vb2_v4l2_buffer *vbuf)\n")
patch("esparser.c",
      "\tu32 offset;\n\tu32 pad_size;\n",
      "\tu32 offset;\n\tu32 pad_size;\n\tbool config_only;\n")
patch("esparser.c",
      "\toffset = esparser_get_offset(sess);\n\n"
      "\tret = amvdec_add_ts(sess, vb->timestamp, vbuf->timecode, offset, vbuf->flags);\n"
      "\tif (ret) {\n",
      "\toffset = esparser_get_offset(sess);\n\n"
      "\tconfig_only = sess->fmt_out->pixfmt == V4L2_PIX_FMT_H264 &&\n"
      "\t\t      !esparser_h264_has_picture(vb2_plane_vaddr(vb, 0), payload_size);\n"
      "\tret = config_only ? 0 :\n"
      "\t      amvdec_add_ts(sess, vb->timestamp, vbuf->timecode, offset, vbuf->flags);\n"
      "\tif (ret) {\n")
# Seek / flush: Android sends SPS/PPS only once (codec-config buffers) and never again after a
# flush, but the driver tears the whole decoder session down on STREAMOFF and the restarted
# firmware then has no parameter sets: nothing decodes after a seek or a YouTube stream switch.
# Keep the last codec-config bytes and feed them again when a restarted session starts with a
# picture instead of new parameter sets.
# The cache lives in the device (one decoder session at a time), so it also survives Codec2
# closing and reopening the decoder on flush (see apply_hk1_android.sh). A new stream always
# starts with its own config buffers, which replace the cache and cancel the replay.
patch("vdec.h", "\tstruct amvdec_session *cur_sess;\n\tstruct mutex lock;\n};\n",
      "\tstruct amvdec_session *cur_sess;\n\tstruct mutex lock;\n\n"
      "\t/* HK1 Box: last H.264 codec config (SPS/PPS), replayed to new sessions */\n"
      "\tu8 *hk1_csd;\n"
      "\tu32 hk1_csd_len;\n"
      "};\n")
patch("vdec.h", "\tu32 pixfmt_cap;\n\tu32 src_buffer_size;\n",
      "\tu32 pixfmt_cap;\n\tu32 src_buffer_size;\n"
      "\tbool hk1_csd_last;\n"
      "\tbool hk1_csd_replay;\n")
patch("vdec.c", "\tsess->should_stop = 0;\n\tsess->keyframe_found = 0;\n",
      "\tsess->should_stop = 0;\n\tsess->keyframe_found = 0;\n"
      "\tsess->hk1_csd_last = false;\n"
      "\tsess->hk1_csd_replay = core->hk1_csd_len > 0;\n")
patch("esparser.c",
      "/* HK1 Box: true if an H.264 Annex-B buffer contains a coded slice (NAL type 1..5) */\n",
      "#define HK1_CSD_MAX SZ_4K\n\n"
      "/* HK1 Box: remember codec config; consecutive config buffers (SPS, PPS) are joined */\n"
      "static void esparser_hk1_save_csd(struct amvdec_session *sess, const u8 *p, u32 len)\n"
      "{\n"
      "\tstruct amvdec_core *core = sess->core;\n"
      "\tu32 start = sess->hk1_csd_last ? core->hk1_csd_len : 0;\n\n"
      "\tif (!core->hk1_csd)\n"
      "\t\tcore->hk1_csd = devm_kmalloc(core->dev, HK1_CSD_MAX, GFP_KERNEL);\n"
      "\tif (!core->hk1_csd || start + len > HK1_CSD_MAX)\n"
      "\t\treturn;\n"
      "\tmemcpy(core->hk1_csd + start, p, len);\n"
      "\tcore->hk1_csd_len = start + len;\n"
      "\tsess->hk1_csd_last = true;\n"
      "}\n\n"
      "/* HK1 Box: feed the cached codec config to a restarted session */\n"
      "static void esparser_hk1_replay_csd(struct amvdec_session *sess)\n"
      "{\n"
      "\tstruct amvdec_core *core = sess->core;\n"
      "\tu32 len = max_t(u32, core->hk1_csd_len, ESPARSER_MIN_PACKET_SIZE);\n"
      "\tdma_addr_t paddr;\n"
      "\tu8 *vaddr;\n\n"
      "\tvaddr = dma_alloc_coherent(core->dev, len + SEARCH_PATTERN_LEN, &paddr, GFP_KERNEL);\n"
      "\tif (!vaddr)\n"
      "\t\treturn;\n"
      "\tmemset(vaddr, 0, len + SEARCH_PATTERN_LEN);\n"
      "\tmemcpy(vaddr, core->hk1_csd, core->hk1_csd_len);\n"
      "\tvaddr[len + 2] = 0x01;\n"
      "\tvaddr[len + 3] = 0xff;\n"
      "\tif (esparser_write_data(core, paddr, len) <= 0)\n"
      "\t\tdev_warn(core->dev, \"esparser: codec config replay failed\\n\");\n"
      "\telse\n"
      "\t\tdev_info(core->dev, \"esparser: replayed %u bytes of codec config\\n\",\n"
      "\t\t\t core->hk1_csd_len);\n"
      "\tdma_free_coherent(core->dev, len + SEARCH_PATTERN_LEN, vaddr, paddr);\n"
      "}\n\n"
      "/* HK1 Box: true if an H.264 Annex-B buffer contains a coded slice (NAL type 1..5) */\n")
patch("esparser.c",
      "\tret = config_only ? 0 :\n",
      "\tif (sess->fmt_out->pixfmt == V4L2_PIX_FMT_H264) {\n"
      "\t\tif (config_only) {\n"
      "\t\t\tesparser_hk1_save_csd(sess, vb2_plane_vaddr(vb, 0), payload_size);\n"
      "\t\t\tsess->hk1_csd_replay = false;\n"
      "\t\t} else {\n"
      "\t\t\tsess->hk1_csd_last = false;\n"
      "\t\t\tif (sess->hk1_csd_replay) {\n"
      "\t\t\t\tsess->hk1_csd_replay = false;\n"
      "\t\t\t\tesparser_hk1_replay_csd(sess);\n"
      "\t\t\t\toffset = esparser_get_offset(sess);\n"
      "\t\t\t}\n"
      "\t\t}\n"
      "\t}\n"
      "\tret = config_only ? 0 :\n")
patch("esparser.c",
      "\tatomic_inc(&sess->esparser_queued_bufs);\n\tv4l2_m2m_buf_done(vbuf, VB2_BUF_STATE_DONE);\n",
      "\tif (!config_only)\n"
      "\t\tatomic_inc(&sess->esparser_queued_bufs);\n"
      "\tv4l2_m2m_buf_done(vbuf, VB2_BUF_STATE_DONE);\n")

# After a flush the session restarts (STATUS_INIT) while CAPTURE is still streaming. The first
# parameter-set detection then took the "same size, just resume" shortcut and programmed the
# firmware with num_dst_bufs canvases while the client had only re-queued a few buffers ->
# "H.264 decoder fatal error" for every frame. On a fresh session always go through the
# SOURCE_CHANGE event, like at stream start (vb2 then waits until all buffers are queued).
patch("vdec_helpers.c",
      "\tif (sess->streamon_cap &&\n\t    sess->width == width &&\n",
      "\tif (sess->streamon_cap &&\n\t    sess->status != STATUS_INIT &&\n\t    sess->width == width &&\n")

# Offer NV12 first for H.264 on G12A/SM1 (v4l2_codec2 takes the first format it supports)
patch("vdec_platform.c",
      "\t\t.firmware_path = \"meson/vdec/g12a_h264.bin\",\n"
      "\t\t.pixfmts_cap = { V4L2_PIX_FMT_NV12M, 0 },\n",
      "\t\t.firmware_path = \"meson/vdec/g12a_h264.bin\",\n"
      "\t\t.pixfmts_cap = { V4L2_PIX_FMT_NV12, V4L2_PIX_FMT_NV12M, 0 },\n",
      count=2)
PY
git -C "$KERNEL/common" diff --stat -- $VDEC

grep -n hk1box "$DTS/Makefile" "$KERNEL/yukawa-device/BUILD.bazel"
grep -n "CPUFREQ_DT\|MESON_VDEC\|STAGING_MEDIA" "$FRAG"
grep -n meson-vdec "$KERNEL/yukawa-device/BUILD.bazel"
