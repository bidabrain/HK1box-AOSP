/*
 * hk1_vfd: HK1 Box front-panel LED clock.
 *
 * The 4-digit display is driven by an FD655 controller (2-wire, I2C-like: start, command byte,
 * ack, data byte, ack, stop) on GPIOA_15 (clock) and GPIOA_14 (data). SlimBOX used Amlogic's
 * vendor driver (aml_fd655, DT node "fd628_dev"); here we bit-bang the protocol from user space
 * through the GPIO character device, so no kernel driver is needed.
 *
 *   hk1_vfd probe                      try the candidate pin pairs, report which one acks
 *   hk1_vfd raw  <clk> <dat> <cmd> <data> [...]   send command/data pairs (hex)
 *   hk1_vfd text <clk> <dat> <4 chars> [colon]    show 4 characters (0-9, space, -)
 *   hk1_vfd clock [clk dat]             daemon: show HH:MM (colon blinking), network/Wi-Fi icons
 * Pins are GPIO line names (e.g. GPIOA_15) of the SoC's peripheral GPIO chip.
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/gpio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#define DEFAULT_CLK "GPIOA_15"
#define DEFAULT_DAT "GPIOA_14"

/* FD655 (SlimBOX: Amlogic aml_fd655): control command 0x48, then one command per digit
 * address; segment bits a..g = bit 0..6. On the HK1 Box panel (tested): the four digits left
 * to right are addresses 0x6e 0x6c 0x6a 0x68, and 0x66 holds the icons (bit 7 unused). */
#define CMD_CTRL  0x48
#define CMD_ICONS 0x66
#define ICON_ALARM 0x01
#define ICON_USB   0x02
#define ICON_PAUSE 0x04
#define ICON_PLAY  0x08
#define ICON_COLON 0x10
#define ICON_LAN   0x20
#define ICON_WIFI  0x40
static const unsigned char DIGIT_ADDR[4] = {0x6e, 0x6c, 0x6a, 0x68};
static const unsigned char DIGITS[10] = {0x3f, 0x06, 0x5b, 0x4f, 0x66, 0x6d, 0x7d, 0x07, 0x7f, 0x6f};

static int chip_fd = -1, req_fd = -1;
static unsigned clk_off, dat_off;

/* Line offset of a pin name on the G12A/SM1 "periphs-banks" chip (the kernel gives the lines
 * no names; offsets follow dt-bindings/gpio/meson-g12a-gpio.h). */
static int periphs_offset(const char *name)
{
	static const struct { const char *bank; int base, n; } banks[] = {
		{"GPIOZ_", 0, 16}, {"GPIOH_", 16, 9}, {"BOOT_", 25, 16},
		{"GPIOC_", 41, 8}, {"GPIOA_", 49, 16}, {"GPIOX_", 65, 20},
	};
	for (unsigned i = 0; i < sizeof banks / sizeof banks[0]; i++) {
		size_t l = strlen(banks[i].bank);
		if (!strncmp(name, banks[i].bank, l)) {
			int k = atoi(name + l);
			return k >= 0 && k < banks[i].n ? banks[i].base + k : -1;
		}
	}
	return -1;
}

static int find_line(const char *name, unsigned *off)
{
	char path[32];
	int po = periphs_offset(name);
	for (int c = 0; po >= 0 && c < 8; c++) {
		snprintf(path, sizeof path, "/dev/gpiochip%d", c);
		int fd = open(path, O_RDWR | O_CLOEXEC);
		if (fd < 0)
			continue;
		struct gpiochip_info ci;
		if (ioctl(fd, GPIO_GET_CHIPINFO_IOCTL, &ci) == 0 && !strcmp(ci.label, "periphs-banks")) {
			if (chip_fd >= 0 && chip_fd != fd)
				close(chip_fd);
			chip_fd = fd;
			*off = po;
			return 0;
		}
		close(fd);
	}
	for (int c = 0; c < 8; c++) {
		snprintf(path, sizeof path, "/dev/gpiochip%d", c);
		int fd = open(path, O_RDWR | O_CLOEXEC);
		if (fd < 0)
			continue;
		struct gpiochip_info ci;
		if (ioctl(fd, GPIO_GET_CHIPINFO_IOCTL, &ci) == 0) {
			for (unsigned i = 0; i < ci.lines; i++) {
				struct gpio_v2_line_info li = {.offset = i};
				if (ioctl(fd, GPIO_V2_GET_LINEINFO_IOCTL, &li) == 0 && !strcmp(li.name, name)) {
					if (chip_fd >= 0 && chip_fd != fd)
						close(chip_fd);
					chip_fd = fd;
					*off = i;
					return 0;
				}
			}
		}
		if (fd != chip_fd)
			close(fd);
	}
	return -1;
}

static int open_pins(const char *clk, const char *dat)
{
	if (req_fd >= 0) {
		close(req_fd);
		req_fd = -1;
	}
	if (find_line(clk, &clk_off) || find_line(dat, &dat_off)) {
		fprintf(stderr, "GPIO line %s or %s not found\n", clk, dat);
		return -1;
	}
	struct gpio_v2_line_request r;
	memset(&r, 0, sizeof r);
	r.offsets[0] = clk_off;
	r.offsets[1] = dat_off;
	r.num_lines = 2;
	r.config.flags = GPIO_V2_LINE_FLAG_OUTPUT;
	r.config.num_attrs = 1;
	r.config.attrs[0].attr.id = GPIO_V2_LINE_ATTR_ID_OUTPUT_VALUES;
	r.config.attrs[0].attr.values = 3;
	r.config.attrs[0].mask = 3;
	strcpy(r.consumer, "hk1_vfd");
	if (ioctl(chip_fd, GPIO_V2_GET_LINE_IOCTL, &r) < 0) {
		fprintf(stderr, "request %s/%s: %s\n", clk, dat, strerror(errno));
		return -1;
	}
	req_fd = r.fd;
	return 0;
}

static void delay(void)
{
	struct timespec ts = {0, 5000};
	nanosleep(&ts, NULL);
}

static void set(int clk, int dat)  /* -1 = leave as is */
{
	struct gpio_v2_line_values v = {0, 0};
	if (clk >= 0) { v.mask |= 1; v.bits |= clk ? 1 : 0; }
	if (dat >= 0) { v.mask |= 2; v.bits |= dat ? 2 : 0; }
	ioctl(req_fd, GPIO_V2_LINE_SET_VALUES_IOCTL, &v);
	delay();
}

static void dat_dir(int input)
{
	struct gpio_v2_line_config c;
	memset(&c, 0, sizeof c);
	c.flags = GPIO_V2_LINE_FLAG_OUTPUT;
	c.num_attrs = 1;
	c.attrs[0].attr.id = GPIO_V2_LINE_ATTR_ID_FLAGS;
	c.attrs[0].attr.flags = input ? (GPIO_V2_LINE_FLAG_INPUT | GPIO_V2_LINE_FLAG_BIAS_PULL_UP)
				      : GPIO_V2_LINE_FLAG_OUTPUT;
	c.attrs[0].mask = 2;
	ioctl(req_fd, GPIO_V2_LINE_SET_CONFIG_IOCTL, &c);
	delay();
}

static int get_dat(void)
{
	struct gpio_v2_line_values v = {0, 2};
	ioctl(req_fd, GPIO_V2_LINE_GET_VALUES_IOCTL, &v);
	return !!(v.bits & 2);
}

static void start(void) { set(1, 1); set(-1, 0); set(0, -1); }
static void stop(void)  { set(-1, 0); set(1, -1); set(-1, 1); }

static int write_byte(unsigned char b)  /* returns 1 if acked */
{
	for (int i = 7; i >= 0; i--) {
		set(-1, (b >> i) & 1);
		set(1, -1);
		set(0, -1);
	}
	dat_dir(1);
	set(1, -1);
	int ack = !get_dat();
	set(0, -1);
	dat_dir(0);
	return ack;
}

static int send(unsigned char cmd, unsigned char data)
{
	start();
	int a1 = write_byte(cmd);
	int a2 = write_byte(data);
	stop();
	return a1 && a2;
}

static unsigned char seg(char ch)
{
	if (ch >= '0' && ch <= '9')
		return DIGITS[ch - '0'];
	if (ch == '-')
		return 0x40;
	return 0;
}

/* 1 if a network interface is up with a carrier (Ethernet: eth0, Wi-Fi: wlan0) */
static int link_up(const char *ifname)
{
	char path[64], c = '0';
	snprintf(path, sizeof path, "/sys/class/net/%s/carrier", ifname);
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return 0;
	if (read(fd, &c, 1) != 1)
		c = '0';
	close(fd);
	return c == '1';
}

static int show_icons(const char *s, unsigned char icons)
{
	send(CMD_CTRL, 0x01 | (2 << 4));  /* display on, brightness 2 of 8 */
	for (int i = 0; i < 4; i++)
		send(DIGIT_ADDR[i], seg(s[i]));
	send(CMD_ICONS, icons);
	return 1;
}

static int show(const char *s, int colon)
{
	/* the chip does not reliably ack, so the result is not checked */
	send(CMD_CTRL, 0x01 | (2 << 4));  /* display on, brightness 2 of 8 */
	for (int i = 0; i < 4; i++)
		send(DIGIT_ADDR[i], seg(s[i]));
	send(CMD_ICONS, colon ? ICON_COLON : 0);
	return 1;
}

int main(int argc, char **argv)
{
	if (argc < 2) {
		fprintf(stderr, "usage: hk1_vfd probe | raw clk dat cmd data... | text clk dat CCCC [colon] | clock [clk dat]\n");
		return 2;
	}
	if (!strcmp(argv[1], "probe")) {
		/* note: the FD655 on the HK1 Box does not ack reliably; "no ack" proves nothing */
		static const char *pairs[][2] = {
			{"GPIOA_15", "GPIOA_14"}, {"GPIOA_14", "GPIOA_15"},
		};
		for (unsigned i = 0; i < sizeof pairs / sizeof pairs[0]; i++) {
			if (open_pins(pairs[i][0], pairs[i][1]))
				continue;
			int ack = send(CMD_CTRL, 0x01 | (2 << 4));
			printf("clk=%s dat=%s: %s\n", pairs[i][0], pairs[i][1], ack ? "ACK" : "no ack");
		}
		return 0;
	}
	if (!strcmp(argv[1], "raw") && argc >= 6) {
		if (open_pins(argv[2], argv[3]))
			return 1;
		for (int i = 4; i + 1 < argc; i += 2) {
			int ack = send(strtoul(argv[i], NULL, 16), strtoul(argv[i + 1], NULL, 16));
			printf("%s %s: %s\n", argv[i], argv[i + 1], ack ? "ack" : "no ack");
		}
		return 0;
	}
	if (!strcmp(argv[1], "text") && argc >= 5) {
		if (open_pins(argv[2], argv[3]))
			return 1;
		return show(argv[4], argc > 5) ? 0 : 1;
	}
	if (!strcmp(argv[1], "clock")) {
		const char *clk = argc > 3 ? argv[2] : DEFAULT_CLK, *dat = argc > 3 ? argv[3] : DEFAULT_DAT;
		while (open_pins(clk, dat))
			sleep(10);
		for (int tick = 0;; tick++) {
			time_t t = time(NULL);
			struct tm tm;
			localtime_r(&t, &tm);
			char buf[8];
			snprintf(buf, sizeof buf, "%02d%02d", tm.tm_hour, tm.tm_min);
			unsigned char icons = (tick & 1) ? ICON_COLON : 0;
			if (link_up("eth0"))
				icons |= ICON_LAN;
			if (link_up("wlan0"))
				icons |= ICON_WIFI;
			show_icons(buf, icons);
			sleep(1);
		}
	}
	fprintf(stderr, "bad arguments\n");
	return 2;
}
