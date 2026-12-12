/*
 * gamepad.c: controller input counts as activity for idle (dim, lock, suspend).
 *
 * Emulators and games read a controller straight from /dev/input/event*, and
 * libinput ignores gamepads, so the compositor never saw that input and the
 * screen locked mid-game unless the window was fullscreen or inhibiting.
 * This watches every gamepad-like evdev node and reports activity for button
 * presses and real stick/trigger/hat movement (not resting drift).
 * Hotplug is a slow rescan: no udev dependency.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <wayland-server-core.h>
#include <wlr/backend/session.h>
#include <wlr/util/log.h>
#include "server.h"

#define BITS_PER_LONG (sizeof(unsigned long) * 8)
#define NBITS(x) (((x) + BITS_PER_LONG - 1) / BITS_PER_LONG)

struct ul_pad {
	struct wl_list link;
	struct ul_server *server;
	char path[64];
	dev_t rdev;
	int fd;
	struct wlr_device *dev; /* when opened through the session */
	struct wl_event_source *source;
	int anchor[ABS_CNT]; /* value at the last reported movement, per axis */
	bool anchored[ABS_CNT];
	int min[ABS_CNT], max[ABS_CNT];
};

static struct wl_list pads = {&pads, &pads};

/* Nodes already looked at that are not gamepads (or could not be opened, e.g. libinput
 * holds them): remembered by identity so the rescan does not ask logind for them again.
 * Re-asking every 5 s meant ~20 blocking TakeDevice calls on the main loop, each failing
 * with "Device already taken" and two log lines. A replugged device gets a new inode. */
struct ul_seen {
	struct wl_list link;
	char path[64];
	dev_t rdev;
	ino_t ino;
	bool present;
};
static struct wl_list seen = {&seen, &seen};
static struct wl_event_source *rescan_timer;

static bool test_bit(int bit, const unsigned long *array) {
	return (array[bit / BITS_PER_LONG] >> (bit % BITS_PER_LONG)) & 1;
}

static void pad_destroy(struct ul_pad *pad) {
	wl_list_remove(&pad->link);
	if (pad->source) wl_event_source_remove(pad->source);
	if (pad->dev) wlr_session_close_file(pad->server->session, pad->dev);
	else if (pad->fd >= 0) close(pad->fd);
	free(pad);
}

static int pad_readable(int fd, uint32_t mask, void *data) {
	struct ul_pad *pad = data;
	if (mask & (WL_EVENT_HANGUP | WL_EVENT_ERROR)) {
		wlr_log(WLR_INFO, "Gamepad %s gone", pad->path);
		pad_destroy(pad);
		return 0;
	}
	struct input_event ev[32];
	bool active = false;
	ssize_t n;
	while ((n = read(fd, ev, sizeof(ev))) > 0) {
		for (size_t i = 0; i < (size_t)n / sizeof(ev[0]); i++) {
			struct input_event *e = &ev[i];
			if (e->type == EV_KEY && e->value == 1) {
				active = true;
			} else if (e->type == EV_ABS && e->code < ABS_CNT) {
				int range = pad->max[e->code] - pad->min[e->code];
				if (range <= 0) continue;
				if (!pad->anchored[e->code]) {
					/* First sight of this axis is its resting value. */
					pad->anchored[e->code] = true;
					pad->anchor[e->code] = e->value;
					continue;
				}
				int d = abs(e->value - pad->anchor[e->code]);
				/* A hat (range 2) or a move of >= 12% of the travel is intent; less is drift. */
				if (range <= 2 ? d >= 1 : d * 100 >= range * 12) {
					pad->anchor[e->code] = e->value;
					active = true;
				}
			}
		}
	}
	if (n < 0 && errno != EAGAIN && errno != EINTR) {
		wlr_log(WLR_INFO, "Gamepad %s read failed: %s", pad->path, strerror(errno));
		pad_destroy(pad);
		return 0;
	}
	if (active) idle_activity(pad->server);
	return 0;
}

static bool is_gamepad(int fd) {
	unsigned long evbits[NBITS(EV_MAX + 1)] = {0};
	unsigned long keybits[NBITS(KEY_MAX + 1)] = {0};
	if (ioctl(fd, EVIOCGBIT(0, sizeof(evbits)), evbits) < 0) return false;
	if (!test_bit(EV_KEY, evbits)) return false;
	if (ioctl(fd, EVIOCGBIT(EV_KEY, sizeof(keybits)), keybits) < 0) return false;
	/* Joystick/gamepad buttons live at BTN_JOYSTICK..BTN_THUMBR (0x120-0x13f); a mouse's
	 * BTN_LEFT range and a keyboard's keys do not. Touchpads report BTN_TOUCH (0x14a): not here. */
	for (int b = BTN_JOYSTICK; b < BTN_DIGI; b++) {
		if (test_bit(b, keybits)) return test_bit(EV_ABS, evbits);
	}
	return false;
}

static void scan(struct ul_server *server) {
	DIR *d = opendir("/dev/input");
	if (!d) return;
	struct ul_seen *sn, *stmp;
	wl_list_for_each(sn, &seen, link) sn->present = false;
	struct dirent *de;
	while ((de = readdir(d))) {
		if (strncmp(de->d_name, "event", 5) != 0) continue;
		char path[64];
		snprintf(path, sizeof(path), "/dev/input/%s", de->d_name);
		bool known = false;
		struct ul_pad *p;
		wl_list_for_each(p, &pads, link) {
			if (!strcmp(p->path, path)) { known = true; break; }
		}
		if (known) continue;
		struct stat st;
		if (stat(path, &st) != 0) continue;
		struct ul_seen *sn, *hit = NULL;
		wl_list_for_each(sn, &seen, link) {
			if (!strcmp(sn->path, path)) { hit = sn; break; }
		}
		if (hit && hit->rdev == st.st_rdev && hit->ino == st.st_ino) {
			hit->present = true;
			continue;
		}
		if (!hit && (hit = calloc(1, sizeof(*hit)))) {
			snprintf(hit->path, sizeof(hit->path), "%s", path);
			wl_list_insert(&seen, &hit->link);
		}
		if (hit) {
			hit->rdev = st.st_rdev;
			hit->ino = st.st_ino;
			hit->present = true;
		}
		/* Through the session when there is one (seatd/logind grants the node), else directly. */
		struct wlr_device *dev = server->session ? wlr_session_open_file(server->session, path) : NULL;
		int fd = dev ? dev->fd : open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
		if (fd < 0) continue;
		if (!is_gamepad(fd)) {
			if (dev) wlr_session_close_file(server->session, dev);
			else close(fd);
			continue;
		}
		struct ul_pad *pad = calloc(1, sizeof(*pad));
		if (!pad) {
			if (dev) wlr_session_close_file(server->session, dev);
			else close(fd);
			continue;
		}
		if (hit) { wl_list_remove(&hit->link); free(hit); }
		pad->server = server;
		pad->fd = fd;
		pad->dev = dev;
		snprintf(pad->path, sizeof(pad->path), "%s", path);
		for (int a = 0; a < ABS_CNT; a++) {
			struct input_absinfo info;
			if (ioctl(fd, EVIOCGABS(a), &info) == 0) {
				pad->min[a] = info.minimum;
				pad->max[a] = info.maximum;
				pad->anchor[a] = info.value;
				pad->anchored[a] = true;
			}
		}
		pad->source = wl_event_loop_add_fd(wl_display_get_event_loop(server->display), fd,
			WL_EVENT_READABLE, pad_readable, pad);
		wl_list_insert(&pads, &pad->link);
		wlr_log(WLR_INFO, "Watching gamepad %s for idle", path);
	}
	closedir(d);
	wl_list_for_each_safe(sn, stmp, &seen, link) {
		if (!sn->present) { wl_list_remove(&sn->link); free(sn); }
	}
}

static int rescan(void *data) {
	scan(data);
	wl_event_source_timer_update(rescan_timer, 5000);
	return 0;
}

void gamepad_init(struct ul_server *server) {
	scan(server);
	rescan_timer = wl_event_loop_add_timer(wl_display_get_event_loop(server->display), rescan, server);
	wl_event_source_timer_update(rescan_timer, 5000);
}

void gamepad_finish(struct ul_server *server) {
	if (rescan_timer) wl_event_source_remove(rescan_timer);
	rescan_timer = NULL;
	struct ul_pad *pad, *tmp;
	wl_list_for_each_safe(pad, tmp, &pads, link) pad_destroy(pad);
	struct ul_seen *sn, *stmp;
	wl_list_for_each_safe(sn, stmp, &seen, link) { wl_list_remove(&sn->link); free(sn); }
}
