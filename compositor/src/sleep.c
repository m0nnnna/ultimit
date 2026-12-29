/*
 * sleep.c: monitors off before the PC sleeps. logind announces sleep
 * (PrepareForSleep) and waits for whoever holds a "delay" lock; we hold one,
 * switch every monitor off while the graphics card is still ours, and let go.
 * Otherwise the card is taken away in the middle of drawing. The shell holds
 * its own lock until the screen is locked (LockScreen.qml).
 */

#include "server.h"

#ifdef HAVE_LIBSYSTEMD

#include <fcntl.h>
#include <poll.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <systemd/sd-bus.h>
#include <wlr/backend/session.h>

#define LOGIN "org.freedesktop.login1"
#define LOGIN_PATH "/org/freedesktop/login1"
#define LOGIN_MANAGER "org.freedesktop.login1.Manager"

/* logind waits 5 s by default, so all of this has to fit in less. */
#define LOCK_POLL_MS 50
#define LOCK_WAIT_MS 1500   /* for the lock screen; locking on sleep can be off */
#define LOCK_SETTLE_MS 300  /* for it to be drawn */

struct ul_sleep {
	struct ul_server *server;
	sd_bus *bus;
	struct wl_event_source *io;
	struct wl_event_source *timeout; /* sd-bus call timeouts */
	struct wl_event_source *step;    /* waiting for the lock screen */
	int waited_ms;
	bool settling;
	int inhibit_fd;
};

static void let_go(struct ul_sleep *s) {
	if (s->inhibit_fd >= 0) {
		close(s->inhibit_fd);
		s->inhibit_fd = -1;
	}
}

static int handle_inhibited(sd_bus_message *m, void *data, sd_bus_error *error) {
	struct ul_sleep *s = data;
	int fd;
	if (sd_bus_message_is_method_error(m, NULL)) {
		wlr_log(WLR_ERROR, "Sleep: no delay lock from logind: %s",
			sd_bus_message_get_error(m)->message);
	} else if (sd_bus_message_read(m, "h", &fd) >= 0 && !s->server->sleeping) {
		let_go(s);
		s->inhibit_fd = fcntl(fd, F_DUPFD_CLOEXEC, 3);   /* fd belongs to the message */
	}
	return 0;
}

static void inhibit(struct ul_sleep *s) {
	int r = sd_bus_call_method_async(s->bus, NULL, LOGIN, LOGIN_PATH, LOGIN_MANAGER, "Inhibit",
		handle_inhibited, s, "ssss", "sleep", "Ultimit", "Turn the monitors off", "delay");
	if (r < 0) {
		wlr_log(WLR_ERROR, "Sleep: can't ask logind for a delay lock: %s", strerror(-r));
	}
}

static int handle_step(void *data) {
	struct ul_sleep *s = data;
	struct ul_server *server = s->server;
	if (!s->settling) {
		if (server->locked) {
			s->settling = true;
			wl_event_source_timer_update(s->step, LOCK_SETTLE_MS);
			return 0;
		}
		if (s->waited_ms < LOCK_WAIT_MS) {
			s->waited_ms += LOCK_POLL_MS;
			wl_event_source_timer_update(s->step, LOCK_POLL_MS);
			return 0;
		}
	}
	if (server->session->active) {
		output_sleep(server);
	}
	wlr_log(WLR_INFO, "Sleep: ready (%s)", server->locked ? "locked" : "not locked");
	let_go(s);
	return 0;
}

static void wake(struct ul_sleep *s) {
	wl_event_source_timer_update(s->step, 0);
	if (s->server->sleeping) {
		output_wake(s->server);
	}
}

static int handle_prepare(sd_bus_message *m, void *data, sd_bus_error *error) {
	struct ul_sleep *s = data;
	int before;
	if (sd_bus_message_read(m, "b", &before) < 0) {
		return 0;
	}
	if (before) {
		wlr_log(WLR_INFO, "Sleep: the PC is going to sleep");
		s->waited_ms = 0;
		s->settling = false;
		handle_step(s);
	} else {
		wlr_log(WLR_INFO, "Sleep: the PC is awake");
		wake(s);
		if (s->inhibit_fd < 0) {
			inhibit(s);
		}
	}
	return 0;
}

static void bus_close(struct ul_sleep *s) {
	if (s->io) wl_event_source_remove(s->io);
	s->io = NULL;
	wl_event_source_timer_update(s->timeout, 0);
	let_go(s);
	s->bus = sd_bus_close_unref(s->bus);
}

/* Handle what has arrived, then wait for whatever sd-bus needs next. */
static void bus_pump(struct ul_sleep *s) {
	int r;
	while ((r = sd_bus_process(s->bus, NULL)) > 0) {
	}
	int events = r < 0 ? r : sd_bus_get_events(s->bus);
	if (events < 0) {
		wlr_log(WLR_ERROR, "Sleep: lost the system bus: %s", strerror(-events));
		bus_close(s);
		wake(s);
		return;
	}
	wl_event_source_fd_update(s->io, (events & POLLIN ? WL_EVENT_READABLE : 0) |
		(events & POLLOUT ? WL_EVENT_WRITABLE : 0));
	uint64_t until;
	int ms = 0;   /* 0 = no timer */
	if (sd_bus_get_timeout(s->bus, &until) >= 0 && until != UINT64_MAX) {
		struct timespec ts;
		clock_gettime(CLOCK_MONOTONIC, &ts);
		uint64_t now = (uint64_t)ts.tv_sec * 1000000 + ts.tv_nsec / 1000;
		ms = until > now ? (int)((until - now) / 1000) + 1 : 1;
	}
	wl_event_source_timer_update(s->timeout, ms);
}

static int handle_io(int fd, uint32_t mask, void *data) {
	bus_pump(data);
	return 0;
}

static int handle_timeout(void *data) {
	bus_pump(data);
	return 0;
}

void sleep_init(struct ul_server *server) {
	if (!server->session) {
		return;   /* nested in another desktop: not our monitors */
	}
	sd_bus *bus = NULL;
	int r = sd_bus_open_system(&bus);
	if (r < 0) {
		wlr_log(WLR_ERROR, "Sleep: no system bus: %s", strerror(-r));
		return;
	}
	struct ul_sleep *s = calloc(1, sizeof(*s));
	s->server = server;
	s->bus = bus;
	s->inhibit_fd = -1;
	struct wl_event_loop *loop = wl_display_get_event_loop(server->display);
	s->timeout = wl_event_loop_add_timer(loop, handle_timeout, s);
	s->step = wl_event_loop_add_timer(loop, handle_step, s);
	s->io = wl_event_loop_add_fd(loop, sd_bus_get_fd(bus), WL_EVENT_READABLE, handle_io, s);
	server->sleep = s;
	r = sd_bus_match_signal_async(bus, NULL, LOGIN, LOGIN_PATH, LOGIN_MANAGER,
		"PrepareForSleep", handle_prepare, NULL, s);
	if (r < 0) {
		wlr_log(WLR_ERROR, "Sleep: can't listen to logind: %s", strerror(-r));
	}
	inhibit(s);
	bus_pump(s);
}

void sleep_finish(struct ul_server *server) {
	struct ul_sleep *s = server->sleep;
	if (!s) {
		return;
	}
	server->sleep = NULL;
	if (s->bus) bus_close(s);
	wl_event_source_remove(s->timeout);
	wl_event_source_remove(s->step);
	free(s);
}

#else

void sleep_init(struct ul_server *server) {
}

void sleep_finish(struct ul_server *server) {
}

#endif
