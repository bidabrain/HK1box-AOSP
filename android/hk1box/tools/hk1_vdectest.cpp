// HK1 Box: hardware video decode self-test (not shipped in the image by default).
// Decodes the first video track of a file with AMediaCodec into an AImageReader surface
// (like a player rendering to a SurfaceTexture) and prints per-frame timestamps + a summary.
//   hk1_vdectest <file.mp4> [codec-name]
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

static int64_t now_us() {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000000LL + ts.tv_nsec / 1000;
}

// gen mode: encode `frames` synthetic 1280x720 I420 frames (moving bars + frame counter
// blocks) with the software AVC encoder into an mp4, as a reproducible decoder test input.
static int generate(const char* path, int frames) {
    const int W = 1280, H = 720, FPS = 30;
    int fd = open(path, O_CREAT | O_TRUNC | O_RDWR, 0644);
    if (fd < 0) { perror("open"); return 1; }
    AMediaMuxer* mux = AMediaMuxer_new(fd, AMEDIAMUXER_OUTPUT_FORMAT_MPEG_4);
    AMediaCodec* enc = AMediaCodec_createCodecByName("c2.android.avc.encoder");
    AMediaFormat* f = AMediaFormat_new();
    AMediaFormat_setString(f, AMEDIAFORMAT_KEY_MIME, "video/avc");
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
    if (argc >= 3 && !strcmp(argv[1], "gen")) return generate(argv[2], argc > 3 ? atoi(argv[3]) : 300);
    if (argc < 2) {
        fprintf(stderr, "usage: %s file.mp4 [codec-name] | %s gen out.mp4 [frames]\n", argv[0],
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

    AImageReader* reader = nullptr;
    if (AImageReader_newWithUsage(w, h, AIMAGE_FORMAT_PRIVATE,
                                  AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE, 8, &reader) != AMEDIA_OK) {
        fprintf(stderr, "AImageReader failed\n");
        return 1;
    }
    ANativeWindow* win = nullptr;
    AImageReader_getWindow(reader, &win);

    AMediaCodec* codec = argc > 2 ? AMediaCodec_createCodecByName(argv[2])
                                  : AMediaCodec_createDecoderByType(mime);
    if (!codec) { fprintf(stderr, "no codec\n"); return 1; }
    char* name = nullptr;
    AMediaCodec_getName(codec, &name);
    printf("codec: %s\n", name ? name : "?");
    if (AMediaCodec_configure(codec, fmt, win, nullptr, 0) != AMEDIA_OK ||
        AMediaCodec_start(codec) != AMEDIA_OK) {
        fprintf(stderr, "configure/start failed\n");
        return 1;
    }

    int flushAt = argc > 3 ? atoi(argv[3]) : 0;  // optional: flush after this many frames
    bool inEos = false, outEos = false;
    int inFrames = 0, outFrames = 0, acquired = 0;
    int64_t lastPts = -1, start = now_us(), lastOut = now_us();
    while (!outEos && now_us() - lastOut < 5000000) {
        if (!inEos) {
            ssize_t ib = AMediaCodec_dequeueInputBuffer(codec, 2000);
            if (ib >= 0) {
                size_t cap;
                uint8_t* buf = AMediaCodec_getInputBuffer(codec, ib, &cap);
                ssize_t sz = AMediaExtractor_readSampleData(ex, buf, cap);
                if (sz < 0) {
                    AMediaCodec_queueInputBuffer(codec, ib, 0, 0, 0,
                                                 AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM);
                    inEos = true;
                } else {
                    AMediaCodec_queueInputBuffer(codec, ib, 0, sz,
                                                 AMediaExtractor_getSampleTime(ex), 0);
                    AMediaExtractor_advance(ex);
                    inFrames++;
                }
            }
        }
        AMediaCodecBufferInfo info;
        ssize_t ob = AMediaCodec_dequeueOutputBuffer(codec, &info, 2000);
        if (ob >= 0) {
            if (info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM) outEos = true;
            if (info.size > 0 || !(info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM)) {
                outFrames++;
                if (outFrames <= 5 || outFrames % 30 == 0)
                    printf("out #%d pts=%" PRId64 " %s\n", outFrames, info.presentationTimeUs,
                           info.presentationTimeUs <= lastPts ? "(NOT increasing)" : "");
                lastPts = info.presentationTimeUs;
            }
            AMediaCodec_releaseOutputBuffer(codec, ob, true);
            lastOut = now_us();
            // Like a player seeking / switching streams: flush, then restart from the start
            // (the first sample is a key frame).
            if (flushAt > 0 && outFrames == flushAt) {
                printf("flush at out #%d\n", outFrames);
                AMediaCodec_flush(codec);
                AMediaExtractor_seekTo(ex, 0, AMEDIAEXTRACTOR_SEEK_CLOSEST_SYNC);
                flushAt = -1;
                lastPts = -1;
            }
        } else if (ob == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED) {
            AMediaFormat* of = AMediaCodec_getOutputFormat(codec);
            printf("output format: %s\n", AMediaFormat_toString(of));
            AMediaFormat_delete(of);
        }
        AImage* img = nullptr;
        while (AImageReader_acquireLatestImage(reader, &img) == AMEDIA_OK && img) {
            acquired++;
            AImage_delete(img);
            img = nullptr;
        }
    }
    double secs = (now_us() - start) / 1e6;
    printf("in=%d out=%d displayed=%d eos=%s time=%.1fs fps=%.1f\n", inFrames, outFrames, acquired,
           outEos ? "yes" : "NO (stalled 5s)", secs, outFrames / secs);
    AMediaCodec_stop(codec);
    AMediaCodec_delete(codec);
    AImageReader_delete(reader);
    return 0;
}
