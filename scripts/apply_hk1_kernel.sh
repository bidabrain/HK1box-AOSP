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
# gralloc's NV12 for decoder buffers: stride ALIGN(w, 32) (the pitch the VP9/HEVC core always
# writes; gralloc is patched to match), CbCr right after the luma.
# Coded height is ALIGN(h, 64) so the decoder's macroblock rows never spill into CbCr; the
# visible size is reported through G_SELECTION.
VDEC=drivers/staging/media/meson/vdec
git -C "$KERNEL/common" checkout -q -- $VDEC/vdec.c $VDEC/vdec.h $VDEC/vdec_helpers.c $VDEC/vdec_platform.c \
    $VDEC/esparser.c $VDEC/codec_vp9.c $VDEC/codec_hevc_common.c $VDEC/codec_hevc_common.h \
    $VDEC/vdec_1.c $VDEC/vdec_hevc.c $VDEC/codec_h264.c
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
      "static inline u32 amvdec_nv12_stride(u32 width) { return ALIGN(width, 32); }\n"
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

# VP9 (HEVC core) with single-buffer NV12 too. The HEVC core takes explicit luma and chroma
# addresses (SAO write pointers, reference table), so the CbCr address is derived from the one
# buffer with the same layout as H.264 / gralloc.
patch("codec_hevc_common.h", "#include \"vdec.h\"\n",
      "#include <media/videobuf2-dma-contig.h>\n\n#include \"vdec.h\"\n\n"
      "/* HK1 Box: CbCr address of a capture buffer (second plane, or inside the NV12 buffer) */\n"
      "static inline dma_addr_t codec_hevc_uv_paddr(struct amvdec_session *sess,\n"
      "\t\t\t\t\t     struct vb2_buffer *vb)\n"
      "{\n"
      "\tif (sess->pixfmt_cap == V4L2_PIX_FMT_NV12)\n"
      "\t\treturn vb2_dma_contig_plane_dma_addr(vb, 0) +\n"
      "\t\t       amvdec_nv12_stride(sess->width) * amvdec_nv12_height(sess->height);\n"
      "\treturn vb2_dma_contig_plane_dma_addr(vb, 1);\n"
      "}\n")
patch("codec_hevc_common.c", "buf_uv_paddr = vb2_dma_contig_plane_dma_addr(vb, 1);",
      "buf_uv_paddr = codec_hevc_uv_paddr(sess, vb);", count=2)
patch("codec_hevc_common.c", "\tif (sess->pixfmt_cap == V4L2_PIX_FMT_NV12M)\n\t\tfirst_page",
      "\tif (sess->pixfmt_cap == V4L2_PIX_FMT_NV12M ||\n"
      "\t    sess->pixfmt_cap == V4L2_PIX_FMT_NV12)\n\t\tfirst_page")
patch("codec_vp9.c",
      "\tif (sess->pixfmt_cap == V4L2_PIX_FMT_NV12M) {\n"
      "\t\tbuf_y_paddr =\n\t\t       vb2_dma_contig_plane_dma_addr(vb, 0);\n"
      "\t\tbuf_u_v_paddr =\n\t\t       vb2_dma_contig_plane_dma_addr(vb, 1);\n",
      "\tif (sess->pixfmt_cap == V4L2_PIX_FMT_NV12M ||\n"
      "\t    sess->pixfmt_cap == V4L2_PIX_FMT_NV12) {\n"
      "\t\tbuf_y_paddr =\n\t\t       vb2_dma_contig_plane_dma_addr(vb, 0);\n"
      "\t\tbuf_u_v_paddr = codec_hevc_uv_paddr(sess, vb);\n")
patch("codec_vp9.c",
      "\t\tif (sess->pixfmt_cap == V4L2_PIX_FMT_NV12M)\n"
      "\t\t\tamvdec_write_dos_bits(core, HEVC_DBLK_CFGB, BIT(9));\n",
      "\t\tif (sess->pixfmt_cap == V4L2_PIX_FMT_NV12M ||\n"
      "\t\t    sess->pixfmt_cap == V4L2_PIX_FMT_NV12)\n"
      "\t\t\tamvdec_write_dos_bits(core, HEVC_DBLK_CFGB, BIT(9));\n")
# The H.264 core needs its two-plane (Y + interleaved CbCr) output mode for single-buffer NV12
# too. It is programmed at OUTPUT stream-on, before the client picks the capture format, from
# the session's default capture format (formats[0], the VP9 entry). That default used to be
# NV12M, which hid this; with VP9 offering NV12 first H.264 wrote 3-plane output and stalled.
patch("vdec_1.c",
      "\tif (sess->pixfmt_cap == V4L2_PIX_FMT_NV12M)\n"
      "\t\tamvdec_write_dos_bits(core, MDEC_PIC_DC_CTRL, BIT(17));\n",
      "\tif (sess->pixfmt_cap == V4L2_PIX_FMT_NV12M ||\n"
      "\t    sess->pixfmt_cap == V4L2_PIX_FMT_NV12)\n"
      "\t\tamvdec_write_dos_bits(core, MDEC_PIC_DC_CTRL, BIT(17));\n")
for fw in ("g12a_vp9.bin", "sm1_vp9_mmu.bin"):
    patch("vdec_platform.c",
          "\t\t.firmware_path = \"meson/vdec/" + fw + "\",\n"
          "\t\t.pixfmts_cap = { V4L2_PIX_FMT_NV12M, 0 },\n",
          "\t\t.firmware_path = \"meson/vdec/" + fw + "\",\n"
          "\t\t.pixfmts_cap = { V4L2_PIX_FMT_NV12, V4L2_PIX_FMT_NV12M, 0 },\n")
# Drain with input still queued: VP9 holds OUTPUT buffers back from the parser (the
# num_dst_bufs throttle) so its hidden reference frames can't starve CAPTURE. When the client
# sends V4L2_DEC_CMD_STOP while some are still waiting, upstream drains right away and the
# parser worker then stops on should_stop, so those last frames are never decoded, LAST/EOS
# never comes, and the player waits forever (YouTube in Fennec froze a few seconds in, at the
# first drain). Keep feeding the queued input, and drain once it has all gone to the parser.
patch("vdec.h", "\tbool hk1_csd_replay;\n",
      "\tbool hk1_csd_replay;\n\tbool hk1_drain_pending;\n")
patch("vdec.h", "u32 amvdec_get_output_size(struct amvdec_session *sess);\n",
      "u32 amvdec_get_output_size(struct amvdec_session *sess);\n"
      "void vdec_hk1_drain(struct amvdec_session *sess);\n")
patch("vdec.c", "\tsess->hk1_csd_last = false;\n\tsess->hk1_csd_replay",
      "\tsess->hk1_csd_last = false;\n\tsess->hk1_drain_pending = false;\n\tsess->hk1_csd_replay")
patch("vdec.c",
      "\tstruct vb2_v4l2_buffer *buf;\n\n\tif (sess->status == STATUS_RUNNING ||\n",
      "\tstruct vb2_v4l2_buffer *buf;\n\n\tsess->hk1_drain_pending = false;\n"
      "\tif (sess->status == STATUS_RUNNING ||\n")
patch("vdec.c",
      "\t\tv4l2_m2m_clear_state(sess->m2m_ctx);\n\t\tsess->should_stop = 0;\n",
      "\t\tv4l2_m2m_clear_state(sess->m2m_ctx);\n\t\tsess->should_stop = 0;\n"
      "\t\tsess->hk1_drain_pending = false;\n")
patch("vdec.c",
      "\tsess->should_stop = 1;\n\n\tv4l2_m2m_mark_stopped(sess->m2m_ctx);\n\n",
      "\tsess->should_stop = 1;\n\n\tv4l2_m2m_mark_stopped(sess->m2m_ctx);\n\n"
      "\t/*\n"
      "\t * Drain from the parser worker once all queued input is in: it serialises\n"
      "\t * with a parser write still in flight (the buffer leaves the queue before it\n"
      "\t * is written), and runs under sess->lock so stream-off can't race it.\n"
      "\t */\n"
      "\tsess->hk1_drain_pending = true;\n"
      "\tschedule_work(&sess->esparser_queue_work);\n"
      "\treturn 0;\n"
      "}\n\n"
      "void vdec_hk1_drain(struct amvdec_session *sess)\n"
      "{\n"
      "\tstruct amvdec_codec_ops *codec_ops = sess->fmt_out->codec_ops;\n"
      "\tstruct device *dev = sess->core->dev;\n\n")
# At a drain the last VP9 frame can stay inside the parser (it keeps ~6 KiB until more data
# pushes it out; padding didn't flush it), so its input never completes and LAST/EOS never
# comes. Give pending frames a moment, drain, then write off anything still stuck so the drain
# always completes (worst case one frame lost, instead of a frozen player).
patch("vdec.c",
      "\tif (codec_ops->drain) {\n\t\tvdec_wait_inactive(sess);\n\t\tcodec_ops->drain(sess);\n",
      "\tif (codec_ops->drain) {\n"
      "\t\tint i;\n\n"
      "\t\t/* The last shown frame is only output by drain() itself */\n"
      "\t\tfor (i = 0; i < 10 && atomic_read(&sess->esparser_queued_bufs) > 1; i++)\n"
      "\t\t\tmsleep(10);\n"
      "\t\tvdec_wait_inactive(sess);\n\t\tcodec_ops->drain(sess);\n"
      "\t\tif (atomic_read(&sess->esparser_queued_bufs)) {\n"
      "\t\t\tstruct amvdec_timestamp *ts, *tmp;\n"
      "\t\t\tunsigned long flags;\n\n"
      "\t\t\tdev_warn(dev, \"drain: %d frame(s) stuck in the parser, dropped\\n\",\n"
      "\t\t\t\t atomic_read(&sess->esparser_queued_bufs));\n"
      "\t\t\tspin_lock_irqsave(&sess->ts_spinlock, flags);\n"
      "\t\t\tlist_for_each_entry_safe(ts, tmp, &sess->timestamps, list) {\n"
      "\t\t\t\tlist_del(&ts->list);\n"
      "\t\t\t\tkfree(ts);\n"
      "\t\t\t}\n"
      "\t\t\tspin_unlock_irqrestore(&sess->ts_spinlock, flags);\n"
      "\t\t\tatomic_set(&sess->esparser_queued_bufs, 0);\n"
      "\t\t}\n")
patch("vdec.c",
      "\t\t\tv4l2_m2m_buf_done(dst, VB2_BUF_STATE_DONE);\n\t\t}\n\t}\n\n\treturn ret;\n}\n",
      "\t\t\tv4l2_m2m_buf_done(dst, VB2_BUF_STATE_DONE);\n\t\t}\n\t}\n}\n")
patch("vdec.c",
      "\tstruct amvdec_session *sess =\n"
      "\t\tcontainer_of(file->private_data, struct amvdec_session, fh);\n"
      "\tstruct amvdec_codec_ops *codec_ops = sess->fmt_out->codec_ops;\n"
      "\tstruct device *dev = sess->core->dev;\n\tint ret;\n",
      "\tstruct amvdec_session *sess =\n"
      "\t\tcontainer_of(file->private_data, struct amvdec_session, fh);\n"
      "\tstruct device *dev = sess->core->dev;\n\tint ret;\n")
patch("esparser.c",
      "\t\tif (sess->should_stop)\n\t\t\tbreak;\n",
      "\t\tif (sess->should_stop && !sess->hk1_drain_pending)\n\t\t\tbreak;\n")
patch("esparser.c",
      "\t\tif (esparser_queue(sess, &buf->vb) < 0)\n\t\t\tbreak;\n\t}\n\tmutex_unlock(&sess->lock);\n",
      "\t\tif (esparser_queue(sess, &buf->vb) < 0)\n\t\t\tbreak;\n\t}\n"
      "\tif (sess->hk1_drain_pending && !v4l2_m2m_num_src_bufs_ready(sess->m2m_ctx)) {\n"
      "\t\tsess->hk1_drain_pending = false;\n"
      "\t\tvdec_hk1_drain(sess);\n"
      "\t}\n"
      "\tmutex_unlock(&sess->lock);\n")
patch("vdec_helpers.c",
      "\tif (sess->should_stop &&\n\t    atomic_read(&sess->esparser_queued_bufs) <= 1) {\n",
      "\tif (sess->should_stop && !sess->hk1_drain_pending &&\n"
      "\t    atomic_read(&sess->esparser_queued_bufs) <= 1) {\n")
# No CAPTURE buffer for a parsed VP9 frame: upstream logs "No dst buffer available" and drops
# the frame without telling the firmware, so decoding stops for good. It happens right after a
# flush (streamoff/streamon of both queues): the first header is parsed before the client has
# queued its CAPTURE buffers again, e.g. Fennec flushing after each drain. This runs in the
# threaded IRQ, so wait a little for the client instead.
patch("codec_vp9.c",
      "\tnew_frame = kzalloc(sizeof(*new_frame), GFP_KERNEL);\n\tif (!new_frame)\n\t\treturn NULL;\n\n"
      "\tvbuf = v4l2_m2m_dst_buf_remove(sess->m2m_ctx);\n",
      "\tnew_frame = kzalloc(sizeof(*new_frame), GFP_KERNEL);\n\tif (!new_frame)\n\t\treturn NULL;\n\n"
      "\tfor (i = 0; i < 400 && !sess->should_stop &&\n"
      "\t     !codec_vp9_hk1_free_dst(sess, vp9); i++)\n"
      "\t\tusleep_range(2500, 5000);\n"
      "\tvbuf = v4l2_m2m_dst_buf_remove(sess->m2m_ctx);\n")
patch("codec_vp9.c",
      "\tstruct vb2_v4l2_buffer *vbuf;\n\tstruct vp9_frame *new_frame;\n\n\tnew_frame = kzalloc",
      "\tstruct vb2_v4l2_buffer *vbuf;\n\tstruct vp9_frame *new_frame;\n\tint i;\n\n\tnew_frame = kzalloc")
# The frame needs a buffer that isn't still a reference (those are skipped below); with few
# buffers in flight the only queued one can be a reference, so wait for a usable one.
patch("codec_vp9.c",
      "static struct vp9_frame *codec_vp9_get_new_frame(struct amvdec_session *sess)\n{\n",
      "static bool codec_vp9_hk1_free_dst(struct amvdec_session *sess, struct codec_vp9 *vp9)\n"
      "{\n"
      "\tstruct v4l2_m2m_queue_ctx *q_ctx = &sess->m2m_ctx->cap_q_ctx;\n"
      "\tstruct v4l2_m2m_buffer *b;\n"
      "\tunsigned long flags;\n"
      "\tbool found = false;\n\n"
      "\tspin_lock_irqsave(&q_ctx->rdy_spinlock, flags);\n"
      "\tlist_for_each_entry(b, &q_ctx->rdy_queue, list) {\n"
      "\t\tif (!codec_vp9_get_frame_by_idx(vp9, b->vb.vb2_buf.index)) {\n"
      "\t\t\tfound = true;\n"
      "\t\t\tbreak;\n"
      "\t\t}\n"
      "\t}\n"
      "\tspin_unlock_irqrestore(&q_ctx->rdy_spinlock, flags);\n"
      "\treturn found;\n"
      "}\n\n"
      "static struct vp9_frame *codec_vp9_get_new_frame(struct amvdec_session *sess)\n{\n")
# VP9 restarts need every CAPTURE buffer: start_streaming programs the HEVC reference table
# (ANC2AXI, entry 2*idx = Y and 2*idx+1 = CbCr of buffer idx, which is how set_refs() points
# at references) from the buffers queued at that moment, so vb2 waits for all of them. After a
# flush Codec2 reuses the same buffer set while the player (Fennec) still holds a frame or two
# on screen, so the last ones never arrive and decoding never restarts. Remember each buffer's
# address when it is queued, rewrite the table by index before every frame, and let VP9 start
# with a few buffers. (8-bit output only; 10-bit uses FBC/MMU and keeps the old path.)
patch("vdec.h", "\tbool hk1_drain_pending;\n",
      "\tbool hk1_drain_pending;\n"
      "\tdma_addr_t hk1_cap_y[VB2_MAX_FRAME];\n"
      "\tdma_addr_t hk1_cap_uv[VB2_MAX_FRAME];\n")
patch("vdec.c",
      "\tq->min_buffers_needed = max(fmt_out->min_buffers, sess->num_dst_bufs);\n}\n",
      "\tq->min_buffers_needed = max(fmt_out->min_buffers, sess->num_dst_bufs);\n"
      "\tif (fmt_out->pixfmt == V4L2_PIX_FMT_VP9) {\n"
      "\t\t/* HK1 Box: the table is rewritten per frame (codec_hevc_hk1_write_table) */\n"
      "\t\tq->min_buffers_needed = min_t(unsigned int, q->min_buffers_needed, 4);\n"
      "\t\tmemset(sess->hk1_cap_y, 0, sizeof(sess->hk1_cap_y));\n"
      "\t\tmemset(sess->hk1_cap_uv, 0, sizeof(sess->hk1_cap_uv));\n"
      "\t}\n}\n")
patch("vdec.c",
      "\tv4l2_m2m_buf_queue(m2m_ctx, vbuf);\n\n\tif (!sess->streamon_out)\n\t\treturn;\n",
      "\tv4l2_m2m_buf_queue(m2m_ctx, vbuf);\n\n"
      "\tif (vb->type == V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE && vb->index < VB2_MAX_FRAME) {\n"
      "\t\tdma_addr_t y = vb2_dma_contig_plane_dma_addr(vb, 0);\n\n"
      "\t\tsess->hk1_cap_uv[vb->index] = sess->pixfmt_cap == V4L2_PIX_FMT_NV12 ?\n"
      "\t\t\ty + amvdec_nv12_stride(sess->width) * amvdec_nv12_height(sess->height) :\n"
      "\t\t\tvb->num_planes > 1 ? vb2_dma_contig_plane_dma_addr(vb, 1) : 0;\n"
      "\t\tsess->hk1_cap_y[vb->index] = y;\n"
      "\t}\n\n"
      "\tif (!sess->streamon_out)\n\t\treturn;\n")
patch("codec_hevc_common.h",
      "void codec_hevc_setup_decode_head(struct amvdec_session *sess, int is_10bit);\n",
      "void codec_hevc_setup_decode_head(struct amvdec_session *sess, int is_10bit);\n"
      "void codec_hevc_hk1_write_table(struct amvdec_session *sess);\n")
patch("codec_hevc_common.c",
      "void codec_hevc_free_fbc_buffers(struct amvdec_session *sess,\n",
      "/*\n"
      " * HK1 Box: (re)write the 8-bit reference table by buffer index, from the address\n"
      " * each CAPTURE buffer was last queued with; buffers not seen yet get the first known\n"
      " * one (they can't be a reference before they have been decoded into).\n"
      " */\n"
      "void codec_hevc_hk1_write_table(struct amvdec_session *sess)\n"
      "{\n"
      "\tstruct amvdec_core *core = sess->core;\n"
      "\tstruct vb2_queue *q = v4l2_m2m_get_dst_vq(sess->m2m_ctx);\n"
      "\tu32 n = min_t(u32, q->num_buffers, VB2_MAX_FRAME);\n"
      "\tdma_addr_t y0 = 0, uv0 = 0;\n"
      "\tu32 i;\n\n"
      "\tfor (i = 0; i < n; i++) {\n"
      "\t\tif (sess->hk1_cap_y[i]) {\n"
      "\t\t\ty0 = sess->hk1_cap_y[i];\n"
      "\t\t\tuv0 = sess->hk1_cap_uv[i];\n"
      "\t\t\tbreak;\n"
      "\t\t}\n"
      "\t}\n\n"
      "\tamvdec_write_dos(core, HEVCD_MPP_ANC2AXI_TBL_CONF_ADDR, BIT(2) | BIT(1));\n"
      "\tfor (i = 0; i < n; i++) {\n"
      "\t\tbool known = sess->hk1_cap_y[i];\n\n"
      "\t\tamvdec_write_dos(core, HEVCD_MPP_ANC2AXI_TBL_DATA,\n"
      "\t\t\t\t (known ? sess->hk1_cap_y[i] : y0) >> 5);\n"
      "\t\tamvdec_write_dos(core, HEVCD_MPP_ANC2AXI_TBL_DATA,\n"
      "\t\t\t\t (known ? sess->hk1_cap_uv[i] : uv0) >> 5);\n"
      "\t}\n"
      "\tamvdec_write_dos(core, HEVCD_MPP_ANC2AXI_TBL_CONF_ADDR, 1);\n"
      "}\n"
      "EXPORT_SYMBOL_GPL(codec_hevc_hk1_write_table);\n\n"
      "void codec_hevc_free_fbc_buffers(struct amvdec_session *sess,\n")
patch("codec_vp9.c",
      "\tif (codec_hevc_use_mmu(core->platform->revision, sess->pixfmt_cap,\n"
      "\t\t\t       vp9->is_10bit))\n"
      "\t\tcodec_hevc_fill_mmu_map(sess, &vp9->common,\n"
      "\t\t\t\t\t&vp9->cur_frame->vbuf->vb2_buf);\n",
      "\tif (codec_hevc_use_mmu(core->platform->revision, sess->pixfmt_cap,\n"
      "\t\t\t       vp9->is_10bit))\n"
      "\t\tcodec_hevc_fill_mmu_map(sess, &vp9->common,\n"
      "\t\t\t\t\t&vp9->cur_frame->vbuf->vb2_buf);\n"
      "\telse if (!vp9->is_10bit && core->platform->revision >= VDEC_REVISION_GXL)\n"
      "\t\tcodec_hevc_hk1_write_table(sess);\n")
# VP9 mid-stream corruption: the HEVC core followed the parser's write pointer live
# (HEVC_STREAM_CONTROL bit 3, Amlogic's use_parser_vbuf_wp), so when it sat waiting for input it
# started on a packet the parser was still writing and took a part-written frame for the whole
# one, e.g. dropping the hidden reference frame of a 200 KB superframe; the picture stayed
# wrong until the next key frame (verified against c2.android.vp9.decoder frame by frame).
# For VP9, move the HEVC write pointer by hand, and only once a packet is written. The parser
# keeps up to ~6 KiB back until more data pushes it on, so pad every VP9 packet with at least
# 8 KiB of zeros (the firmware skips them) so all of its data is in the VIFIFO by then.
patch("vdec_hevc.c",
      "\tamvdec_write_dos(core, HEVC_STREAM_CONTROL,\n"
      "\t\t\t amvdec_read_dos(core, HEVC_STREAM_CONTROL) | BIT(3));\n",
      "\tif (sess->fmt_out->pixfmt != V4L2_PIX_FMT_VP9)\n"
      "\t\tamvdec_write_dos(core, HEVC_STREAM_CONTROL,\n"
      "\t\t\t\t amvdec_read_dos(core, HEVC_STREAM_CONTROL) | BIT(3));\n")
patch("esparser.c", "#include \"dos_regs.h\"\n", "#include \"dos_regs.h\"\n#include \"hevc_regs.h\"\n")
patch("esparser.c",
      "\tif (!config_only)\n\t\tatomic_inc(&sess->esparser_queued_bufs);\n",
      "\tif (sess->fmt_out->pixfmt == V4L2_PIX_FMT_VP9)\n"
      "\t\tamvdec_write_dos(core, HEVC_STREAM_WR_PTR,\n"
      "\t\t\t\t amvdec_read_parser(core, PARSER_VIDEO_WP));\n"
      "\tif (!config_only)\n\t\tatomic_inc(&sess->esparser_queued_bufs);\n")
patch("esparser.c",
      "\t\t\t\t   struct vb2_buffer *vb,\n\t\t\t\t   u32 payload_size)\n{\n"
      "\tu32 pad_size = 0;\n\tu8 *vaddr = vb2_plane_vaddr(vb, 0);\n\n"
      "\tif (payload_size < ESPARSER_MIN_PACKET_SIZE) {\n"
      "\t\tpad_size = ESPARSER_MIN_PACKET_SIZE - payload_size;\n",
      "\t\t\t\t   struct vb2_buffer *vb,\n\t\t\t\t   u32 payload_size, u32 min_size)\n{\n"
      "\tu32 pad_size = 0;\n\tu8 *vaddr = vb2_plane_vaddr(vb, 0);\n\n"
      "\tif (min_size + SEARCH_PATTERN_LEN > vb2_plane_size(vb, 0))\n"
      "\t\tmin_size = ESPARSER_MIN_PACKET_SIZE;\n"
      "\tif (payload_size < min_size) {\n"
      "\t\tpad_size = min_size - payload_size;\n")
patch("esparser.c",
      "\tpad_size = esparser_pad_start_code(core, vb, payload_size);\n",
      "\tpad_size = esparser_pad_start_code(core, vb, payload_size,\n"
      "\t\t\t\t\t   sess->fmt_out->pixfmt == V4L2_PIX_FMT_VP9 ?\n"
      "\t\t\t\t\t   max_t(u32, SZ_16K, payload_size + SZ_8K) :\n"
      "\t\t\t\t\t   ESPARSER_MIN_PACKET_SIZE);\n")
# H.264 freeze after a flush while the player keeps frames on screen: the driver wanted every
# CAPTURE buffer queued before starting (canvases for all of them are programmed at resume),
# but after a flush Codec2 reuses the same buffer set and the 1-2 frames still on screen
# never come back until new frames are shown. Start with what is queued, minus up to three:
# the firmware gets only the buffers queued at resume (their count in AV_SCRATCH_0) and the
# driver maps vb2 index <-> firmware index both ways; buffers queued later are not given to
# the firmware for the rest of the session (they just stay in the queue).
patch("vdec.h", "\tu32 fw_idx_to_vb2_idx[32];\n",
      "\tu32 fw_idx_to_vb2_idx[32];\n"
      "\tu8 hk1_vb2_to_fw[VB2_MAX_FRAME];\n"
      "\tu32 hk1_fw_bufs;\n")
patch("vdec_helpers.c",
      "\tint i = 0;\n\tint ret;\n\n\tv4l2_m2m_for_each_dst_buf(sess->m2m_ctx, buf) {\n",
      "\tint i = 0;\n\tint ret;\n\n"
      "\tmemset(sess->hk1_vb2_to_fw, 0xff, sizeof(sess->hk1_vb2_to_fw));\n"
      "\tv4l2_m2m_for_each_dst_buf(sess->m2m_ctx, buf) {\n")
patch("vdec_helpers.c",
      "\t\tsess->fw_idx_to_vb2_idx[i++] = buf->vb.vb2_buf.index;\n\t}\n\n\treturn 0;\n}\n"
      "EXPORT_SYMBOL_GPL(amvdec_set_canvases);\n",
      "\t\tif (buf->vb.vb2_buf.index < VB2_MAX_FRAME)\n"
      "\t\t\tsess->hk1_vb2_to_fw[buf->vb.vb2_buf.index] = i;\n"
      "\t\tsess->fw_idx_to_vb2_idx[i++] = buf->vb.vb2_buf.index;\n\t}\n"
      "\tsess->hk1_fw_bufs = i;\n\n"
      "\t/* The firmware starts with all of these free: drop pending recycles. */\n"
      "\tmutex_lock(&sess->bufs_recycle_lock);\n"
      "\twhile (!list_empty(&sess->bufs_recycle)) {\n"
      "\t\tstruct amvdec_buffer *rb = list_first_entry(&sess->bufs_recycle,\n"
      "\t\t\t\t\t\t\t    struct amvdec_buffer, list);\n\n"
      "\t\tlist_del(&rb->list);\n"
      "\t\tkfree(rb);\n"
      "\t}\n"
      "\tmutex_unlock(&sess->bufs_recycle_lock);\n"
      "\tdev_dbg(sess->core->dev, \"canvases for %d of %u buffers\\n\", i, sess->num_dst_bufs);\n\n"
      "\treturn 0;\n}\nEXPORT_SYMBOL_GPL(amvdec_set_canvases);\n")
patch("vdec.c",
      "\t\t\tcodec_ops->recycle(core, tmp->vb->index);\n",
      "\t\t\tif (tmp->vb->index < VB2_MAX_FRAME &&\n"
      "\t\t\t    sess->hk1_vb2_to_fw[tmp->vb->index] != 0xff)\n"
      "\t\t\t\tcodec_ops->recycle(core, sess->hk1_vb2_to_fw[tmp->vb->index]);\n")
patch("vdec.c",
      "\tif (fmt_out->pixfmt == V4L2_PIX_FMT_VP9) {\n",
      "\tmemset(sess->hk1_vb2_to_fw, 0xff, sizeof(sess->hk1_vb2_to_fw));\n"
      "\tif (fmt_out->pixfmt == V4L2_PIX_FMT_H264 && sess->num_dst_bufs > fmt_out->min_buffers + 3)\n"
      "\t\tq->min_buffers_needed = sess->num_dst_bufs - 3;\n"
      "\tif (fmt_out->pixfmt == V4L2_PIX_FMT_VP9) {\n")
patch("codec_h264.c",
      "\t\t\t\t\t     (sess->num_dst_bufs << 16) |\n",
      "\t\t\t\t\t     (sess->hk1_fw_bufs << 16) |\n")
# H.264: the first GOP after every start / seek came out wrong (the first IDR with a constant
# luma offset, then smeared until the next IDR; any encoder, any profile), frame-exact with
# c2.android.avc only from the second IDR on. The firmware stops on the first slice for the
# CAPTURE setup and resumes ~200 ms later, and the core's VLD / MC / IQIDCT blocks were never
# reset since power-up. Reset them before starting the firmware, as Amlogic's vh264 does
# (DOS_SW_RESET0 bits 7, 6, 4): every frame then matches the software decoder.
patch("codec_h264.c",
      "\tamvdec_write_dos_bits(core, POWER_CTL_VLD, BIT(9) | BIT(6));\n",
      "\tamvdec_write_dos(core, DOS_SW_RESET0, BIT(7) | BIT(6) | BIT(4));\n"
      "\tamvdec_write_dos(core, DOS_SW_RESET0, 0);\n"
      "\tamvdec_read_dos(core, DOS_SW_RESET0);\n\n"
      "\tamvdec_write_dos_bits(core, POWER_CTL_VLD, BIT(9) | BIT(6));\n")
PY
git -C "$KERNEL/common" diff --stat -- $VDEC

grep -n hk1box "$DTS/Makefile" "$KERNEL/yukawa-device/BUILD.bazel"
grep -n "CPUFREQ_DT\|MESON_VDEC\|STAGING_MEDIA" "$FRAG"
grep -n meson-vdec "$KERNEL/yukawa-device/BUILD.bazel"
