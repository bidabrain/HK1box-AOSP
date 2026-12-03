// HK1 Box: hardware video decode self-test (not shipped in the image by default).
// Decodes the first video track of a file with AMediaCodec into an AImageReader surface
// (like a player rendering to a SurfaceTexture) and prints per-frame timestamps + a summary.
//   hk1_vdectest <file> [codec-name|-] [flushAt] [dumpFrame dump.pgm]
//   hk1_vdectest gen <out.mp4|out.webm> [frames] [WxH]   (.webm = VP9, else H.264)
// With dumpFrame the decoder outputs to ByteBuffers (no surface) and the luma plane of that
// output frame is written as a PGM, to check the picture layout (stride / plane offsets).
#include <fcntl.h>
#include <inttypes.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include <media/NdkImageReader.h>
#include <media/NdkMediaCodec.h>
#include <media/NdkMediaExtractor.h>
#include <media/NdkMediaFormat.h>
#include <media/NdkMediaMuxer.h>
#include <stdlib.h>
#include <vector>

static int64_t now_us() {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000000LL + ts.tv_nsec / 1000;
}

// gen mode: encode `frames` synthetic 1280x720 I420 frames (moving bars + frame counter
// blocks) with the software AVC encoder into an mp4, as a reproducible decoder test input.
static int generate(const char* path, int frames, int W, int H) {
    const int FPS = 30;
    const size_t plen = strlen(path);
    const bool vp9 = plen > 5 && !strcmp(path + plen - 5, ".webm");
    int fd = open(path, O_CREAT | O_TRUNC | O_RDWR, 0644);
    if (fd < 0) { perror("open"); return 1; }
    AMediaMuxer* mux = AMediaMuxer_new(
            fd, vp9 ? AMEDIAMUXER_OUTPUT_FORMAT_WEBM : AMEDIAMUXER_OUTPUT_FORMAT_MPEG_4);
    AMediaCodec* enc = AMediaCodec_createCodecByName(vp9 ? "c2.android.vp9.encoder"
                                                         : "c2.android.avc.encoder");
    AMediaFormat* f = AMediaFormat_new();
    AMediaFormat_setString(f, AMEDIAFORMAT_KEY_MIME, vp9 ? "video/x-vnd.on2.vp9" : "video/avc");
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_WIDTH, W);
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_HEIGHT, H);
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_COLOR_FORMAT, 19 /* YUV420Planar */);
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_BIT_RATE, 4000000);
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_FRAME_RATE, FPS);
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_I_FRAME_INTERVAL, 2);
    if (!enc || AMediaCodec_configure(enc, f, nullptr, nullptr,
                                      AMEDIACODEC_CONFIGURE_FLAG_ENCODE) != AMEDIA_OK ||
        AMediaCodec_start(enc) != AMEDIA_OK) {
        fprintf(stderr, "encoder setup failed\n");
        return 1;
    }
    int track = -1, in = 0;
    bool done = false;
    while (!done) {
        if (in <= frames) {
            ssize_t ib = AMediaCodec_dequeueInputBuffer(enc, 10000);
            if (ib >= 0) {
                size_t cap;
                uint8_t* b = AMediaCodec_getInputBuffer(enc, ib, &cap);
                if (in == frames) {
                    AMediaCodec_queueInputBuffer(enc, ib, 0, 0, 0,
                                                 AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM);
                } else {
                    uint8_t* y = b;
                    uint8_t* u = b + W * H;
                    uint8_t* v = u + W * H / 4;
                    for (int r = 0; r < H; r++)
                        for (int c = 0; c < W; c++)
                            y[r * W + c] = (uint8_t)(((c + in * 8) / 64 % 2) ? 220 : 40) ^
                                           (r / 90 == (in / 10) % 8 ? 0x60 : 0);
                    memset(u, 64 + (in % 64), W * H / 4);
                    memset(v, 192 - (in % 64), W * H / 4);
                    AMediaCodec_queueInputBuffer(enc, ib, 0, W * H * 3 / 2,
                                                 (int64_t)in * 1000000 / FPS, 0);
                }
                in++;
            }
        }
        AMediaCodecBufferInfo info;
        ssize_t ob = AMediaCodec_dequeueOutputBuffer(enc, &info, 10000);
        if (ob == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED) {
            AMediaFormat* of = AMediaCodec_getOutputFormat(enc);
            track = AMediaMuxer_addTrack(mux, of);
            AMediaMuxer_start(mux);
            AMediaFormat_delete(of);
        } else if (ob >= 0) {
            size_t cap;
            uint8_t* b = AMediaCodec_getOutputBuffer(enc, ob, &cap);
            if (track >= 0 && info.size > 0 &&
                !(info.flags & AMEDIACODEC_BUFFER_FLAG_CODEC_CONFIG))
                AMediaMuxer_writeSampleData(mux, track, b, &info);
            if (info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM) done = true;
            AMediaCodec_releaseOutputBuffer(enc, ob, false);
        }
    }
    AMediaMuxer_stop(mux);
    AMediaMuxer_delete(mux);
    AMediaCodec_stop(enc);
    AMediaCodec_delete(enc);
    close(fd);
    printf("wrote %s (%d frames)\n", path, frames);
    return 0;
}

int main(int argc, char** argv) {
    if (argc >= 3 && !strcmp(argv[1], "gen")) {
        int W = 1280, H = 720;
        if (argc > 4) sscanf(argv[4], "%dx%d", &W, &H);
        return generate(argv[2], argc > 3 ? atoi(argv[3]) : 300, W, H);
    }
    if (argc < 2) {
        fprintf(stderr, "usage: %s file [codec|-] [flushAt] [dumpFrame out.pgm] | %s gen out.mp4|out.webm "
                        "[frames] [WxH]\n", argv[0],
                argv[0]);
        return 1;
    }
    int fd = open(argv[1], O_RDONLY);
    struct stat st;
    if (fd < 0 || fstat(fd, &st)) { perror("open"); return 1; }

    AMediaExtractor* ex = AMediaExtractor_new();
    if (AMediaExtractor_setDataSourceFd(ex, fd, 0, st.st_size) != AMEDIA_OK) {
        fprintf(stderr, "extractor failed\n");
        return 1;
    }
    AMediaFormat* fmt = nullptr;
    const char* mime = nullptr;
    int32_t w = 0, h = 0;
    size_t n = AMediaExtractor_getTrackCount(ex);
    for (size_t i = 0; i < n; i++) {
        AMediaFormat* f = AMediaExtractor_getTrackFormat(ex, i);
        const char* m;
        if (AMediaFormat_getString(f, AMEDIAFORMAT_KEY_MIME, &m) && !strncmp(m, "video/", 6)) {
            AMediaExtractor_selectTrack(ex, i);
            fmt = f;
            mime = m;
            AMediaFormat_getInt32(f, AMEDIAFORMAT_KEY_WIDTH, &w);
            AMediaFormat_getInt32(f, AMEDIAFORMAT_KEY_HEIGHT, &h);
            break;
        }
        AMediaFormat_delete(f);
    }
    if (!fmt) { fprintf(stderr, "no video track\n"); return 1; }
    printf("track: %s %dx%d\n", mime, w, h);

    // HK1_SURFHASH=1: decode to the surface (the path players use) with CPU-readable buffers,
    // and print pts + luma checksum of every frame that reaches it.
    const bool surfHash = getenv("HK1_SURFHASH");
    AImageReader* reader = nullptr;
    if (AImageReader_newWithUsage(w, h, surfHash ? AIMAGE_FORMAT_YUV_420_888 : AIMAGE_FORMAT_PRIVATE,
                                  surfHash ? (AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE |
                                              AHARDWAREBUFFER_USAGE_CPU_READ_OFTEN)
                                           : AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE,
                                  8, &reader) != AMEDIA_OK) {
        fprintf(stderr, "AImageReader failed\n");
        return 1;
    }
    ANativeWindow* win = nullptr;
    AImageReader_getWindow(reader, &win);

    const int dumpFrame = argc > 5 ? atoi(argv[4]) : 0;
    const char* dumpPath = argc > 5 ? argv[5] : nullptr;
    AMediaCodec* codec = argc > 2 && strcmp(argv[2], "-") ? AMediaCodec_createCodecByName(argv[2])
                                                          : AMediaCodec_createDecoderByType(mime);
    if (!codec) { fprintf(stderr, "no codec\n"); return 1; }
    char* name = nullptr;
    AMediaCodec_getName(codec, &name);
    printf("codec: %s\n", name ? name : "?");
    if (AMediaCodec_configure(codec, fmt, dumpPath ? nullptr : win, nullptr, 0) != AMEDIA_OK ||
        AMediaCodec_start(codec) != AMEDIA_OK) {
        fprintf(stderr, "configure/start failed\n");
        return 1;
    }

    int flushAt = argc > 3 ? atoi(argv[3]) : 0;  // optional: flush after this many frames
    bool inEos = false, outEos = false, drained = false, draining = false;
    int inFrames = 0, outFrames = 0, acquired = 0;
    int64_t lastPts = -1, start = now_us(), lastOut = now_us();
    int64_t ptsBase = 0, lastInPts = 0, rtStart = -1;
    std::vector<ssize_t> held;
    std::vector<AImage*> onScreen;
    while (!outEos && now_us() - lastOut < 5000000) {
        if (!inEos && !draining) {
            ssize_t ib = AMediaCodec_dequeueInputBuffer(codec, 2000);
            if (ib >= 0) {
                size_t cap;
                uint8_t* buf = AMediaCodec_getInputBuffer(codec, ib, &cap);
                ssize_t sz = AMediaExtractor_readSampleData(ex, buf, cap);
                // HK1_NEXT=<file>: like an adaptive stream switching quality, keep feeding the
                // same codec from a second file (possibly another resolution), no reconfigure.
                const char* next = getenv("HK1_NEXT");
                if (sz < 0 && next && *next) {
                    int nfd = open(next, O_RDONLY);
                    struct stat nst;
                    AMediaExtractor* nex = AMediaExtractor_new();
                    if (nfd >= 0 && !fstat(nfd, &nst) &&
                        AMediaExtractor_setDataSourceFd(nex, nfd, 0, nst.st_size) == AMEDIA_OK) {
                        for (size_t i = 0; i < AMediaExtractor_getTrackCount(nex); i++) {
                            AMediaFormat* f = AMediaExtractor_getTrackFormat(nex, i);
                            const char* m;
                            bool vid = AMediaFormat_getString(f, AMEDIAFORMAT_KEY_MIME, &m) &&
                                       !strncmp(m, "video/", 6);
                            AMediaFormat_delete(f);
                            if (vid) { AMediaExtractor_selectTrack(nex, i); break; }
                        }
                        AMediaExtractor_delete(ex);
                        ex = nex;
                        ptsBase = lastInPts + 33333;
                        printf("switching input to %s at in #%d\n", next, inFrames);
                        unsetenv("HK1_NEXT");
                        sz = AMediaExtractor_readSampleData(ex, buf, cap);
                    }
                }
                // HK1_DRAIN_AT=N: like a player that ran out of downloaded data, send EOS after
                // N input frames, wait for it, flush, then carry on with the next samples.
                const char* da = getenv("HK1_DRAIN_AT");
                if (sz >= 0 && da && inFrames == atoi(da) && !drained) {
                    AMediaCodec_queueInputBuffer(codec, ib, 0, 0, 0,
                                                 AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM);
                    printf("drain at in #%d\n", inFrames);
                    drained = draining = true;
                    continue;
                }
                if (sz < 0) {
                    AMediaCodec_queueInputBuffer(codec, ib, 0, 0, 0,
                                                 AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM);
                    inEos = true;
                } else {
                    lastInPts = ptsBase + AMediaExtractor_getSampleTime(ex);
                    AMediaCodec_queueInputBuffer(codec, ib, 0, sz, lastInPts, 0);
                    AMediaExtractor_advance(ex);
                    inFrames++;
                }
            }
        }
        AMediaCodecBufferInfo info;
        ssize_t ob = AMediaCodec_dequeueOutputBuffer(codec, &info, 2000);
        if (ob >= 0) {
            if ((info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM) && draining) {
                printf("drain done after out #%d, flushing and continuing\n", outFrames);
                AMediaCodec_releaseOutputBuffer(codec, ob, false);
                AMediaCodec_flush(codec);
                // With HK1_SEEK_US, resume from a sync frame like a real player would.
                for (ssize_t h : held) AMediaCodec_releaseOutputBuffer(codec, h, false);
                held.clear();
                if (const char* su = getenv("HK1_SEEK_US")) {
                    AMediaExtractor_seekTo(ex, atoll(su), AMEDIAEXTRACTOR_SEEK_PREVIOUS_SYNC);
                    lastPts = -1;
                }
                draining = false;
                lastOut = now_us();
                continue;
            }
            if (info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM) outEos = true;
            if (info.size > 0 || !(info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM)) {
                outFrames++;
                if (outFrames <= 5 || outFrames % 30 == 0)
                    printf("out #%d pts=%" PRId64 " %s\n", outFrames, info.presentationTimeUs,
                           info.presentationTimeUs <= lastPts ? "(NOT increasing)" : "");
                lastPts = info.presentationTimeUs;
            }
            // HK1_HASH=1 (with a dump path): print pts and a luma checksum for every frame.
            if (dumpPath && getenv("HK1_HASH") && info.size > 0) {
                AMediaFormat* of = AMediaCodec_getOutputFormat(codec);
                int32_t ow = w, oh = h, stride = w;
                AMediaFormat_getInt32(of, AMEDIAFORMAT_KEY_WIDTH, &ow);
                AMediaFormat_getInt32(of, AMEDIAFORMAT_KEY_HEIGHT, &oh);
                AMediaFormat_getInt32(of, AMEDIAFORMAT_KEY_STRIDE, &stride);
                AMediaFormat_delete(of);
                size_t cap;
                uint8_t* b = AMediaCodec_getOutputBuffer(codec, ob, &cap);
                uint32_t sum = 2166136261u;  // FNV-1a over the visible luma
                for (int r = 0; b && r < oh; r++)
                    for (int c = 0; c < ow; c++)
                        sum = (sum ^ b[info.offset + r * stride + c]) * 16777619u;
                printf("hash %" PRId64 " %08x\n", info.presentationTimeUs, sum);
            }
            if (dumpPath && outFrames == dumpFrame && info.size > 0) {
                AMediaFormat* of = AMediaCodec_getOutputFormat(codec);
                int32_t ow = w, oh = h, stride = w, sh = h;
                AMediaFormat_getInt32(of, AMEDIAFORMAT_KEY_WIDTH, &ow);
                AMediaFormat_getInt32(of, AMEDIAFORMAT_KEY_HEIGHT, &oh);
                AMediaFormat_getInt32(of, AMEDIAFORMAT_KEY_STRIDE, &stride);
                AMediaFormat_getInt32(of, AMEDIAFORMAT_KEY_SLICE_HEIGHT, &sh);
                AMediaFormat_delete(of);
                size_t cap;
                uint8_t* b = AMediaCodec_getOutputBuffer(codec, ob, &cap);
                FILE* fp = fopen(dumpPath, "wb");
                if (b && fp) {
                    fprintf(fp, "P5\n%d %d\n255\n", ow, oh);
                    for (int r = 0; r < oh; r++) fwrite(b + info.offset + r * stride, 1, ow, fp);
                    printf("dumped frame %d (%dx%d stride %d slice %d) to %s\n", outFrames, ow, oh,
                           stride, sh, dumpPath);
                }
                if (fp) fclose(fp);
            }
            // HK1_RT=1: release (render) each frame at its presentation time, like a player
            // does, instead of as fast as possible.
            if (getenv("HK1_RT") && info.size > 0) {
                if (rtStart < 0) rtStart = now_us() - info.presentationTimeUs;
                int64_t wait = rtStart + info.presentationTimeUs - now_us();
                if (wait > 0) usleep(wait);
            }
            // HK1_HOLD=n: keep up to n decoded frames before rendering, like a player's queue
            // of frames waiting for their display time.
            const char* hold = getenv("HK1_HOLD");
            if (hold && atoi(hold) > 0) {
                held.push_back(ob);
                if ((int)held.size() > atoi(hold)) {
                    AMediaCodec_releaseOutputBuffer(codec, held.front(), true);
                    held.erase(held.begin());
                }
            } else {
                AMediaCodec_releaseOutputBuffer(codec, ob, !dumpPath);
            }
            lastOut = now_us();
            // Like a player seeking / switching streams: flush, then restart from the start
            // (the first sample is a key frame).
            if (flushAt > 0 && outFrames == flushAt) {
                printf("flush at out #%d\n", outFrames);
                AMediaCodec_flush(codec);
                // A flush returns every output buffer to the codec; drop our references.
                for (ssize_t h : held)
                    AMediaCodec_releaseOutputBuffer(codec, h, false);  // like Gecko: "discarded"
                held.clear();
                const char* seekUs = getenv("HK1_SEEK_US");
                AMediaExtractor_seekTo(ex, seekUs ? atoll(seekUs) : 0,
                                       AMEDIAEXTRACTOR_SEEK_PREVIOUS_SYNC);
                flushAt = -1;
                lastPts = -1;
            }
        } else if (ob == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED) {
            AMediaFormat* of = AMediaCodec_getOutputFormat(codec);
            printf("output format: %s\n", AMediaFormat_toString(of));
            AMediaFormat_delete(of);
        }
        // HK1_SCREEN=n: the display side keeps the last n frames acquired (on screen), like a
        // compositor does; they stay held across a flush.
        const char* scr = getenv("HK1_SCREEN");
        size_t screenHold = scr ? atoi(scr) : 0;
        AImage* img = nullptr;
        while (AImageReader_acquireNextImage(reader, &img) == AMEDIA_OK && img) {
            acquired++;
            if (surfHash) {
                uint8_t* y = nullptr;
                int len = 0, stride = 0;
                int64_t ts = 0;
                AImage_getTimestamp(img, &ts);
                AImage_getPlaneData(img, 0, &y, &len);
                AImage_getPlaneRowStride(img, 0, &stride);
                uint32_t sum = 2166136261u;
                for (int r = 0; y && r < h; r++)
                    for (int c = 0; c < w; c++) sum = (sum ^ y[r * stride + c]) * 16777619u;
                printf("hash %" PRId64 " %08x\n", ts / 1000, sum);
            }
            onScreen.push_back(img);
            img = nullptr;
            while (onScreen.size() > screenHold) {
                AImage_delete(onScreen.front());
                onScreen.erase(onScreen.begin());
            }
        }
    }
    double secs = (now_us() - start) / 1e6;
    printf("in=%d out=%d displayed=%d eos=%s time=%.1fs fps=%.1f\n", inFrames, outFrames, acquired,
           outEos ? "yes" : "NO (stalled 5s)", secs, outFrames / secs);
    for (AImage* i : onScreen) AImage_delete(i);
    AMediaCodec_stop(codec);
    AMediaCodec_delete(codec);
    AImageReader_delete(reader);
    return 0;
}
