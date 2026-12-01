/*
 * hk1_ir: NEC IR remote -> key events, in userspace.
 *
 * The GKI 6.1 kernel has rc-core and the meson-ir receiver, but no NEC decoder
 * (CONFIG_IR_NEC_DECODER is off), so the remote only shows up as raw pulses on
 * /dev/lirc0. This daemon decodes NEC from those pulses and injects keys through
 * a uinput device named "hk1-ir", using the stock SlimBOX keymaps.
 *
 * Keymap lines: <nec_custom hex> <command hex> <linux keycode dec>
 *   nec_custom = (~address << 8) | address  (Amlogic style, e.g. 0xfe01)
 * Unknown codes are logged (logcat tag hk1_ir) so new remotes can be added.
 *
 * Usage: hk1_ir [-k keymap] [-d lirc_dev] [-v]
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <linux/lirc.h>
#include <linux/uinput.h>
#include <poll.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#ifdef __ANDROID__
#include <android/log.h>
#define LOG(...) __android_log_print(ANDROID_LOG_INFO, "hk1_ir", __VA_ARGS__)
#else
#define LOG(...) (fprintf(stderr, __VA_ARGS__), fputc('\n', stderr))
#endif

#define MAX_KEYS 512
#define RELEASE_MS 150 /* release the key if no frame/repeat arrives for this long */

struct key { uint16_t custom; uint8_t cmd; uint16_t code; };
static struct key keys[MAX_KEYS];
static int nkeys;
static int verbose;

static int load_keymap(const char *path) {
    FILE *f = fopen(path, "r");
    if (!f) { LOG("cannot open keymap %s: %s", path, strerror(errno)); return -1; }
    char line[256];
    while (fgets(line, sizeof line, f) && nkeys < MAX_KEYS) {
        unsigned custom, cmd, code;
        if (line[0] == '#') continue;
        if (sscanf(line, "%x %x %u", &custom, &cmd, &code) == 3 && code > 0 && code < KEY_MAX) {
            keys[nkeys++] = (struct key){ (uint16_t)custom, (uint8_t)cmd, (uint16_t)code };
        }
    }
    fclose(f);
    LOG("loaded %d keys from %s", nkeys, path);
    return nkeys;
}

static int lookup(uint16_t custom, uint8_t cmd) {
    for (int i = 0; i < nkeys; i++)
        if (keys[i].custom == custom && keys[i].cmd == cmd) return keys[i].code;
    return -1;
}

static int uinput_open(void) {
    int fd = open("/dev/uinput", O_WRONLY | O_NONBLOCK);
    if (fd < 0) { LOG("open /dev/uinput: %s", strerror(errno)); return -1; }
    ioctl(fd, UI_SET_EVBIT, EV_KEY);
    ioctl(fd, UI_SET_EVBIT, EV_SYN);
    for (int i = 0; i < nkeys; i++) ioctl(fd, UI_SET_KEYBIT, keys[i].code);
    struct uinput_setup us;
    memset(&us, 0, sizeof us);
    us.id.bustype = BUS_HOST;
    us.id.vendor = 0x1d6b;
    us.id.product = 0x4b31; /* "K1" */
    us.id.version = 1;
    snprintf(us.name, sizeof us.name, "hk1-ir");
    if (ioctl(fd, UI_DEV_SETUP, &us) < 0 || ioctl(fd, UI_DEV_CREATE) < 0) {
        LOG("uinput setup: %s", strerror(errno));
        close(fd);
        return -1;
    }
    return fd;
}

static void emit(int fd, int type, int code, int value) {
    struct input_event ev;
    memset(&ev, 0, sizeof ev);
    ev.type = type; ev.code = code; ev.value = value;
    if (write(fd, &ev, sizeof ev) < 0) LOG("uinput write: %s", strerror(errno));
}

static void key(int fd, int code, int value) {
    emit(fd, EV_KEY, code, value);
    emit(fd, EV_SYN, SYN_REPORT, 0);
}

static int64_t now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static int near(unsigned v, unsigned target, unsigned tol) {
    return v + tol >= target && v <= target + tol;
}

/* NEC decoder state machine fed with (pulse?, microseconds). */
enum { S_IDLE, S_LEADER_SPACE, S_BIT_PULSE, S_BIT_SPACE, S_TRAILER };
static int state = S_IDLE, nbits;
static uint32_t bits;

/* returns 1 = full frame in *frame, 2 = repeat, 0 = nothing yet */
static int nec_feed(int pulse, unsigned us, uint32_t *frame) {
    switch (state) {
    case S_IDLE:
        if (pulse && near(us, 9000, 1500)) state = S_LEADER_SPACE;
        return 0;
    case S_LEADER_SPACE:
        if (!pulse && near(us, 4500, 1000)) { state = S_BIT_PULSE; nbits = 0; bits = 0; return 0; }
        state = S_IDLE;
        if (!pulse && near(us, 2250, 600)) return 2;
        return 0;
    case S_BIT_PULSE:
        if (pulse && near(us, 560, 350)) {
            if (nbits == 32) { state = S_IDLE; *frame = bits; return 1; }
            state = S_BIT_SPACE;
            return 0;
        }
        state = S_IDLE;
        return 0;
    case S_BIT_SPACE:
        if (!pulse && near(us, 560, 350)) { nbits++; state = S_BIT_PULSE; return 0; }
        if (!pulse && near(us, 1690, 500)) { bits |= 1u << nbits; nbits++; state = S_BIT_PULSE; return 0; }
        state = S_IDLE;
        return 0;
    }
    state = S_IDLE;
    return 0;
}

int main(int argc, char **argv) {
    const char *keymap = "/vendor/etc/hk1_ir.keymap", *dev = "/dev/lirc0";
    int opt;
    while ((opt = getopt(argc, argv, "k:d:v")) != -1) {
        if (opt == 'k') keymap = optarg;
        else if (opt == 'd') dev = optarg;
        else if (opt == 'v') verbose = 1;
    }
    if (load_keymap(keymap) <= 0) return 1;

    int lirc = open(dev, O_RDONLY);
    if (lirc < 0) { LOG("open %s: %s", dev, strerror(errno)); return 1; }
    unsigned mode = LIRC_MODE_MODE2;
    if (ioctl(lirc, LIRC_SET_REC_MODE, &mode) < 0) LOG("LIRC_SET_REC_MODE: %s", strerror(errno));
    int ui = uinput_open();
    if (ui < 0) return 1;
    LOG("listening on %s", dev);

    int held = -1;           /* keycode currently down */
    int64_t last = 0;        /* time of last frame/repeat for the held key */
    for (;;) {
        struct pollfd p = { lirc, POLLIN, 0 };
        int timeout = held >= 0 ? (int)(RELEASE_MS - (now_ms() - last)) : -1;
        if (held >= 0 && timeout <= 0) { key(ui, held, 0); held = -1; continue; }
        int r = poll(&p, 1, timeout);
        if (r < 0) { if (errno == EINTR) continue; LOG("poll: %s", strerror(errno)); return 1; }
        if (r == 0) continue; /* release handled at loop top */

        uint32_t sample;
        if (read(lirc, &sample, sizeof sample) != sizeof sample) continue;
        unsigned m = LIRC_MODE2(sample), us = LIRC_VALUE(sample);
        if (m != LIRC_MODE2_PULSE && m != LIRC_MODE2_SPACE) { state = S_IDLE; continue; }

        uint32_t frame;
        int res = nec_feed(m == LIRC_MODE2_PULSE, us, &frame);
        if (res == 2) {
            if (held >= 0) last = now_ms();
        } else if (res == 1) {
            uint8_t addr = frame, naddr = frame >> 8, cmd = frame >> 16, ncmd = frame >> 24;
            if ((uint8_t)(cmd ^ ncmd) != 0xff) { if (verbose) LOG("bad frame %08x", frame); continue; }
            uint16_t custom = (uint16_t)naddr << 8 | addr;
            int code = lookup(custom, cmd);
            if (code < 0) { LOG("unmapped custom=0x%04x cmd=0x%02x", custom, cmd); continue; }
            if (verbose) LOG("custom=0x%04x cmd=0x%02x -> key %d", custom, cmd, code);
            if (held >= 0 && held != code) key(ui, held, 0);
            if (held != code) key(ui, code, 1);
            held = code;
            last = now_ms();
        }
    }
}
