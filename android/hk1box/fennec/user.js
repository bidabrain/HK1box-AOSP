// HK1 Box defaults for the bundled Fennec, copied into its profile on first boot (hk1_setup.sh).
// Hardware decodes H.264 and VP9 (1080p max); AV1 would fall back to software.
user_pref("media.av1.enabled", false);
user_pref("media.mediasource.webm.enabled", true);
user_pref("media.webm.enabled", true);
// Hand video/layers to Android's compositor (SurfaceControl) instead of GL-compositing every
// frame in Firefox's GPU process; keep hardware WebRender + HW video decoding on.
user_pref("gfx.webrender.compositor.force-enabled", true);
user_pref("gfx.webrender.software", false);
user_pref("media.hardware-video-decoding.force-enabled", true);
