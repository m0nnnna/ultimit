/*
 * keys.c: every compositor keybinding, in one table.
 *
 * To add or change a shortcut edit `bindings` below; handling, the cheat
 * sheet (`ultimitctl keys`) and docs all come from it. Matching:
 *   - the modifiers must be exactly those listed (Shift/Ctrl/Alt/Super; Caps
 *     and Num Lock are ignored), unless KB_ANY_MODS;
 *   - the key matches case-insensitively (`sym`), or `sym2` (Shift+Tab can
 *     arrive as ISO_Left_Tab);
 *   - KB_ALWAYS bindings also work over the lock screen (media keys);
 *   - KB_DOC rows are not matched here: they document behaviour implemented
 *     elsewhere (Super tap, mouse gestures, VT switching).
 * The first matching row wins.
 *
 * The user's own shortcuts ([keys] in compositor.ini, parsed by config.c) are checked
 * before this table, so one can take over a built-in combo; they show up in the cheat
 * sheet under "Custom".
 *
 * While the Alt+Tab switcher is open its own keys (Tab, Shift+Tab, arrows,
 * Escape) are handled by alttab.c before this table is consulted.
 */

#include <stdlib.h>
#include <ctype.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <time.h>
#include <wlr/util/log.h>
#include <xkbcommon/xkbcommon.h>
#include "server.h"
#include "json.h"

enum act {
	ACT_NONE,
	ACT_QUIT,
	ACT_TERMINAL,
	ACT_TASKS,
	ACT_SPAWN,
	ACT_LAUNCHER,
	ACT_LOCK,
	ACT_ALTTAB_NEXT,
	ACT_ALTTAB_PREV,
	ACT_CLOSE,
	ACT_FULLSCREEN,
	ACT_MAXIMIZE_TOGGLE,
	ACT_MAXIMIZE,
	ACT_SNAP_LEFT,
	ACT_SNAP_RIGHT,
	ACT_DOWN,
	ACT_SHOW_DESKTOP,
	ACT_REEL_SEE_THROUGH,
	ACT_REEL_CLOSE,
};

#define KB_ANY_MODS (1 << 0)
#define KB_ALWAYS   (1 << 1)
#define KB_DOC      (1 << 2)

#define SHIFT WLR_MODIFIER_SHIFT
#define CTRL  WLR_MODIFIER_CTRL
#define ALT   WLR_MODIFIER_ALT
#define SUPER WLR_MODIFIER_LOGO

struct binding {
	uint32_t mods;
	xkb_keysym_t sym, sym2;
	enum act act;
	const char *arg;        /* ACT_SPAWN: the command */
	const char *label;      /* overrides the generated "Super+Left" for KB_DOC rows */
	const char *category;
	const char *action;     /* stable name for the cheat sheet */
	const char *desc;
	unsigned flags;
};

static const struct binding bindings[] = {
	/* ---- windows ---- */
	{ ALT, XKB_KEY_Tab, 0, ACT_ALTTAB_NEXT, NULL, NULL, "Windows", "switch-next",
		"Switch windows (hold Alt, Tab to step, release to go)", 0 },
	{ ALT | SHIFT, XKB_KEY_Tab, XKB_KEY_ISO_Left_Tab, ACT_ALTTAB_PREV, NULL, NULL, "Windows",
		"switch-prev", "Switch windows, backwards", 0 },
	{ SUPER, XKB_KEY_Tab, 0, ACT_ALTTAB_NEXT, NULL, NULL, "Windows", "switch-next",
		"Switch windows (same as Alt+Tab)", 0 },
	{ SUPER | SHIFT, XKB_KEY_Tab, XKB_KEY_ISO_Left_Tab, ACT_ALTTAB_PREV, NULL, NULL, "Windows",
		"switch-prev", "Switch windows, backwards", 0 },
	{ 0, XKB_KEY_Escape, 0, ACT_NONE, NULL, "Escape", "Windows", "switch-cancel",
		"Cancel the window switcher (while it is open)", KB_DOC },
	{ ALT, XKB_KEY_F4, 0, ACT_CLOSE, NULL, NULL, "Windows", "close", "Close window", 0 },
	{ SUPER, XKB_KEY_Left, 0, ACT_SNAP_LEFT, NULL, NULL, "Windows", "snap-left",
		"Snap left (repeat: next snap width, Settings > Windows; Super+Right restores)", 0 },
	{ SUPER, XKB_KEY_Right, 0, ACT_SNAP_RIGHT, NULL, NULL, "Windows", "snap-right",
		"Snap right (repeat: next snap width, Settings > Windows; Super+Left restores)", 0 },
	{ SUPER, XKB_KEY_Up, 0, ACT_MAXIMIZE, NULL, NULL, "Windows", "maximize", "Maximize", 0 },
	{ SUPER, XKB_KEY_Down, 0, ACT_DOWN, NULL, NULL, "Windows", "restore-minimize",
		"Restore a snapped/maximized window, otherwise minimize", 0 },
	{ ALT, XKB_KEY_F10, 0, ACT_MAXIMIZE_TOGGLE, NULL, NULL, "Windows", "maximize-toggle",
		"Maximize / restore", 0 },
	{ ALT, XKB_KEY_F11, 0, ACT_FULLSCREEN, NULL, NULL, "Windows", "fullscreen", "Fullscreen", 0 },
	{ SUPER, XKB_KEY_f, 0, ACT_FULLSCREEN, NULL, NULL, "Windows", "fullscreen", "Fullscreen", 0 },
	{ SUPER, XKB_KEY_d, 0, ACT_SHOW_DESKTOP, NULL, NULL, "Windows", "show-desktop",
		"Show desktop (minimize all; press again to restore)", 0 },
	{ 0, 0, 0, ACT_NONE, NULL, "Drag titlebar to a screen edge", "Windows", "drag-snap",
		"Snap to that side (first snap width); the top edge maximizes", KB_DOC },
	{ 0, 0, 0, ACT_NONE, NULL, "Alt/Super + left drag", "Windows", "drag-move",
		"Move a window from anywhere", KB_DOC },
	{ 0, 0, 0, ACT_NONE, NULL, "Alt/Super + right drag", "Windows", "drag-resize",
		"Resize a window from anywhere", KB_DOC },

	/* ---- apps and session ---- */
	{ CTRL | ALT, XKB_KEY_t, 0, ACT_TERMINAL, NULL, NULL, "Apps", "terminal", "Open a terminal", 0 },
	{ SUPER, XKB_KEY_e, 0, ACT_SPAWN, "ultimit-data", NULL, "Apps", "data",
		"Open DATA (files)", 0 },
	{ SUPER, XKB_KEY_r, 0, ACT_LAUNCHER, NULL, NULL, "Apps", "launcher", "Open the launcher", 0 },
	{ SUPER, XKB_KEY_v, 0, ACT_SPAWN, "ultimit-clipboard", NULL, "Apps", "clipboard",
		"Clipboard history (Enter pastes, P pins)", 0 },
	{ SUPER, XKB_KEY_p, 0, ACT_SPAWN, "ultimit-vault-fill", NULL, "Apps", "vaultfill",
		"Fill a saved login from VAULT into this window", 0 },
	{ SUPER, XKB_KEY_slash, 0, ACT_SPAWN, "ultimit-shortcuts", NULL, "Apps", "shortcuts",
		"Show these keyboard shortcuts", 0 },
	{ SUPER, XKB_KEY_Super_L, 0, ACT_NONE, NULL, "Super (tap)", "Apps", "launcher-tap",
		"Open the launcher when Super is tapped on its own", KB_DOC },
	{ SUPER, XKB_KEY_l, 0, ACT_LOCK, NULL, NULL, "Session", "lock", "Lock the screen", 0 },
	{ SUPER | SHIFT, XKB_KEY_s, 0, ACT_SPAWN, "ultimit-screenshot area", NULL, "Session",
		"screenshot-area", "Screenshot a region", 0 },
	{ SUPER | SHIFT, XKB_KEY_r, 0, ACT_SPAWN, "ultimit-screenshot record-area", NULL, "Session",
		"record-area", "Record a region (press again to stop and save)", 0 },
	{ SUPER | ALT, XKB_KEY_r, 0, ACT_SPAWN, "ultimit-screenshot record-full", NULL, "Session",
		"record-full", "Record the screen (press again to stop and save)", 0 },
	{ 0, XKB_KEY_Print, 0, ACT_SPAWN, "ultimit-screenshot full", NULL, "Session",
		"screenshot-full", "Screenshot the screen", KB_ANY_MODS },
	{ CTRL | ALT, XKB_KEY_Delete, 0, ACT_TASKS, NULL, NULL, "Session", "tasks",
		"Open TASKS, the task manager", 0 },
	{ CTRL | ALT, XKB_KEY_BackSpace, 0, ACT_QUIT, NULL, NULL, "Session", "quit",
		"Quit Ultimit (log out): press twice within 2 s", 0 },
	{ CTRL | ALT, 0, 0, ACT_NONE, NULL, "Ctrl+Alt+F1..F12", "Session", "vt",
		"Switch virtual terminal", KB_DOC },

	/* ---- REEL, the pinned video window ---- */
	{ 0, 0, 0, ACT_NONE, NULL, "Hold Super+Alt", "REEL", "reel-unlock",
		"Unlock the video: drag to move, right-drag to resize, titlebar to close", KB_DOC },
	{ SUPER | ALT, XKB_KEY_g, 0, ACT_REEL_SEE_THROUGH, NULL, NULL, "REEL", "reel-see-through",
		"See-through video on / off", 0 },
	{ SUPER | ALT, XKB_KEY_space, 0, ACT_SPAWN, "ultimit-reel ctl pause", NULL, "REEL",
		"reel-pause", "Play / pause the video", 0 },
	{ SUPER | ALT, XKB_KEY_Left, 0, ACT_SPAWN, "ultimit-reel ctl seek -10", NULL, "REEL",
		"reel-back", "Back 10 seconds", 0 },
	{ SUPER | ALT, XKB_KEY_Right, 0, ACT_SPAWN, "ultimit-reel ctl seek 10", NULL, "REEL",
		"reel-forward", "Forward 10 seconds", 0 },
	{ SUPER | ALT, XKB_KEY_Up, 0, ACT_SPAWN, "ultimit-reel ctl volume 5", NULL, "REEL",
		"reel-volume-up", "Video volume up", 0 },
	{ SUPER | ALT, XKB_KEY_Down, 0, ACT_SPAWN, "ultimit-reel ctl volume -5", NULL, "REEL",
		"reel-volume-down", "Video volume down", 0 },
	{ SUPER | ALT, XKB_KEY_m, 0, ACT_SPAWN, "ultimit-reel ctl mute", NULL, "REEL",
		"reel-mute", "Mute the video", 0 },
	{ SUPER | ALT, XKB_KEY_q, 0, ACT_REEL_CLOSE, NULL, NULL, "REEL", "reel-close",
		"Close the video", 0 },

	/* ---- media keys (work over the lock screen too) ---- */
	{ 0, XKB_KEY_XF86AudioRaiseVolume, 0, ACT_SPAWN, "ultimit-media volume up", NULL, "Media",
		"volume-up", "Volume up", KB_ANY_MODS | KB_ALWAYS },
	{ 0, XKB_KEY_XF86AudioLowerVolume, 0, ACT_SPAWN, "ultimit-media volume down", NULL, "Media",
		"volume-down", "Volume down", KB_ANY_MODS | KB_ALWAYS },
	{ 0, XKB_KEY_XF86AudioMute, 0, ACT_SPAWN, "ultimit-media volume mute", NULL, "Media",
		"volume-mute", "Mute", KB_ANY_MODS | KB_ALWAYS },
	{ 0, XKB_KEY_XF86AudioMicMute, 0, ACT_SPAWN, "ultimit-media mic mute", NULL, "Media",
		"mic-mute", "Mute microphone", KB_ANY_MODS | KB_ALWAYS },
	{ 0, XKB_KEY_XF86MonBrightnessUp, 0, ACT_SPAWN, "ultimit-media brightness up", NULL, "Media",
		"brightness-up", "Brightness up", KB_ANY_MODS | KB_ALWAYS },
	{ 0, XKB_KEY_XF86MonBrightnessDown, 0, ACT_SPAWN, "ultimit-media brightness down", NULL,
		"Media", "brightness-down", "Brightness down", KB_ANY_MODS | KB_ALWAYS },
	{ 0, XKB_KEY_XF86AudioPlay, 0, ACT_SPAWN, "ultimit-media play-pause", NULL, "Media",
		"play-pause", "Play / pause", KB_ANY_MODS | KB_ALWAYS },
	{ 0, XKB_KEY_XF86AudioPause, 0, ACT_SPAWN, "ultimit-media play-pause", NULL, "Media",
		"play-pause", "Play / pause", KB_ANY_MODS | KB_ALWAYS },
	{ 0, XKB_KEY_XF86AudioNext, 0, ACT_SPAWN, "ultimit-media next", NULL, "Media",
		"next-track", "Next track", KB_ANY_MODS | KB_ALWAYS },
	{ 0, XKB_KEY_XF86AudioPrev, 0, ACT_SPAWN, "ultimit-media prev", NULL, "Media",
		"prev-track", "Previous track", KB_ANY_MODS | KB_ALWAYS },
};

#define N_BINDINGS (sizeof(bindings) / sizeof(bindings[0]))
#define MOD_MASK (SHIFT | CTRL | ALT | SUPER)

/* ---- actions ---------------------------------------------------------------- */

static void snap_key(struct ul_view *view, enum ul_snap side) {
	if (!view || view->fullscreen) {
		return;
	}
	if (view->snapped == side) {
		view_snap(view, side, view->snap_step + 1);
	} else if (view->snapped) {
		view_restore(view); /* the opposite side */
	} else {
		view_snap(view, side, 0);
	}
}

/* Ctrl+Alt+Delete: TASKS is a keep-above window, so when it is already open bring it back (from
 * minimized too) onto the output under the cursor and focus it; otherwise start it. */
static void tasks_open(struct ul_server *server) {
	struct ul_view *view;
	wl_list_for_each(view, &server->views, link) {
		if (!view->above || view->pinned || !view->mapped) {
			continue;
		}
		struct ul_output *out = output_at(server, server->cursor->x, server->cursor->y);
		if (out && out != output_for_view(view) && !view->fullscreen) {
			struct wlr_box a = out->usable_area;
			view_set_position(view, a.x + (a.width - view->width) / 2,
				a.y + (a.height - view->height) / 2);
		}
		view_focus(view);
		return;
	}
	server_spawn("ultimit-tasks");
}

static void run(struct ul_server *server, const struct binding *b, uint32_t mods) {
	struct ul_view *view = server->focused_view;
	switch (b->act) {
	case ACT_QUIT: {
		/* Twice within 2 s: one stray press (a game or app hotkey with Ctrl+Alt) must not end
		 * the session and close everything. */
		static struct timespec armed;
		struct timespec now;
		clock_gettime(CLOCK_MONOTONIC, &now);
		long ms = (now.tv_sec - armed.tv_sec) * 1000 + (now.tv_nsec - armed.tv_nsec) / 1000000;
		if (armed.tv_sec == 0 || ms > 2000) {
			armed = now;
			wlr_log(WLR_INFO, "Ctrl+Alt+Backspace: press again within 2 s to log out");
			server_spawn("notify-send -a Ultimit -u critical -t 2000 'Log out?' "
				"'Press Ctrl+Alt+Backspace again to log out'");
			break;
		}
		wlr_log(WLR_INFO, "Quitting: Ctrl+Alt+Backspace pressed twice");
		wl_display_terminate(server->display);
		break;
	}
	case ACT_TERMINAL: {
		const char *term = getenv("ULTIMIT_TERMINAL");
		/* The first one installed. Not `kitty || foot || ...`: closing a terminal window ends it
		 * with SIGHUP, a non-zero exit, and the next terminal on the list opened right after. */
		server_spawn(term ? term : "for t in kitty foot 'ptyxis --new-window' xterm; do "
			"command -v \"${t%% *}\" >/dev/null && exec $t; done");
		break;
	}
	case ACT_TASKS:
		tasks_open(server);
		break;
	case ACT_SPAWN:
		server_spawn(b->arg);
		break;
	case ACT_LAUNCHER:
		keys_super_tap(server);
		break;
	case ACT_LOCK:
		server_spawn("ultimit-lock");
		break;
	case ACT_ALTTAB_NEXT:
		alttab_step(server, mods, 1);
		break;
	case ACT_ALTTAB_PREV:
		alttab_step(server, mods, -1);
		break;
	case ACT_CLOSE:
		if (view) view_close(view);
		break;
	case ACT_FULLSCREEN:
		if (view) view_set_fullscreen(view, !view->fullscreen);
		break;
	case ACT_MAXIMIZE_TOGGLE:
		if (view) view_set_maximized(view, !view->maximized);
		break;
	case ACT_MAXIMIZE:
		if (view && !view->fullscreen && !view->maximized) view_set_maximized(view, true);
		break;
	case ACT_SNAP_LEFT:
		snap_key(view, UL_SNAP_LEFT);
		break;
	case ACT_SNAP_RIGHT:
		snap_key(view, UL_SNAP_RIGHT);
		break;
	case ACT_DOWN:
		if (view && !view->fullscreen && (view->snapped || view->maximized)) {
			view_restore(view);
		} else if (view) {
			view_set_minimized(view, true);
		}
		break;
	case ACT_SHOW_DESKTOP:
		view_show_desktop(server);
		break;
	case ACT_REEL_SEE_THROUGH: {
		struct ul_view *reel = view_pinned(server);
		if (reel) {
			view_set_see_through(reel, !reel->see_through);
		}
		break;
	}
	case ACT_REEL_CLOSE: {
		struct ul_view *reel = view_pinned(server);
		if (reel) {
			view_close(reel);
		}
		break;
	}
	case ACT_NONE:
		break;
	}
}

/* Opens the launcher (the Super tap and Super+R). */
void keys_super_tap(struct ul_server *server) {
	ipc_emit_dismiss("launcher");
	const char *cmd = getenv("ULTIMIT_LAUNCHER");
	server_spawn(cmd ? cmd : "ultimit-launcher");
}

/* Returns true if the key press was consumed. */
bool keys_handle(struct ul_server *server, uint32_t mods, xkb_keysym_t sym) {
	/* Ctrl+Alt+Fn arrives as XF86Switch_VT_n. */
	if (sym >= XKB_KEY_XF86Switch_VT_1 && sym <= XKB_KEY_XF86Switch_VT_12) {
		if (server->session) {
			wlr_session_change_vt(server->session, sym - XKB_KEY_XF86Switch_VT_1 + 1);
		}
		return true;
	}
	/* Nothing but the media keys may get past the lock screen. */
	if (!server->locked && alttab_active(server) && alttab_key(server, sym)) {
		return true;
	}
	mods &= MOD_MASK;
	xkb_keysym_t lower = xkb_keysym_to_lower(sym);
	if (!server->locked) {
		const struct ul_config *c = &server->config;
		for (int i = 0; i < c->custom_key_count; i++) {
			const struct ul_custom_key *k = &c->custom_keys[i];
			if (mods == k->mods && lower == k->sym) {
				ipc_emit_dismiss("");
				server_spawn(k->cmd);
				return true;
			}
		}
	}
	for (size_t i = 0; i < N_BINDINGS; i++) {
		const struct binding *b = &bindings[i];
		if ((b->flags & KB_DOC) || (server->locked && !(b->flags & KB_ALWAYS))) {
			continue;
		}
		if (!(b->flags & KB_ANY_MODS) && mods != b->mods) {
			continue;
		}
		if (lower != b->sym && sym != b->sym2) {
			continue;
		}
		if (!(b->flags & KB_ALWAYS) && b->act != ACT_LAUNCHER) {
			/* Any shortcut but the media keys closes the shell's menus and
			 * flyouts; Super+V, Super+P and Super+/ keep the panel they toggle, and the
			 * screenshot / recording keys leave everything open (to capture it). */
			if (b->act == ACT_SPAWN && (strncmp(b->action, "screenshot", 10) == 0 ||
					strncmp(b->action, "record", 6) == 0)) {
				run(server, b, mods);
				return true;
			}
			bool panel = b->act == ACT_SPAWN && (strcmp(b->action, "clipboard") == 0 ||
				strcmp(b->action, "shortcuts") == 0 ||
				strcmp(b->action, "vaultfill") == 0);
			ipc_emit_dismiss(panel ? b->action : "");
		}
		run(server, b, mods);
		return true;
	}
	return false;
}

/* ---- `ultimitctl keys` --------------------------------------------------------- */

/* What the key says on a keyboard, for keysym names that don't. */
static const char *friendly_key(const char *name) {
	static const struct { const char *sym, *label; } names[] = {
		{ "slash", "/" }, { "BackSpace", "Backspace" }, { "Print", "PrtSc" },
		{ "AudioRaiseVolume", "Volume up key" }, { "AudioLowerVolume", "Volume down key" },
		{ "AudioMute", "Mute key" }, { "AudioMicMute", "Mic mute key" },
		{ "MonBrightnessUp", "Brightness up key" }, { "MonBrightnessDown", "Brightness down key" },
		{ "AudioPlay", "Play key" }, { "AudioPause", "Pause key" },
		{ "AudioNext", "Next track key" }, { "AudioPrev", "Previous track key" },
	};
	for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
		if (strcmp(name, names[i].sym) == 0) return names[i].label;
	}
	return name;
}

/* "Super+Shift+S" for a modifier set and keysym. */
static void combo_text(uint32_t mods, xkb_keysym_t sym, char *buf, size_t len) {
	buf[0] = '\0';
	if (mods & SUPER) strncat(buf, "Super+", len - strlen(buf) - 1);
	if (mods & CTRL) strncat(buf, "Ctrl+", len - strlen(buf) - 1);
	if (mods & ALT) strncat(buf, "Alt+", len - strlen(buf) - 1);
	if (mods & SHIFT) strncat(buf, "Shift+", len - strlen(buf) - 1);
	char key[64] = "";
	xkb_keysym_get_name(sym, key, sizeof(key));
	if (key[0] && !key[1]) key[0] = toupper((unsigned char)key[0]);
	if (strncmp(key, "XF86", 4) == 0) memmove(key, key + 4, strlen(key + 4) + 1);
	strncat(buf, friendly_key(key), len - strlen(buf) - 1);
}

static void combo_name(const struct binding *b, char *buf, size_t len) {
	if (b->label) {
		snprintf(buf, len, "%s", b->label);
		return;
	}
	combo_text(b->mods, b->sym, buf, len);
}

/* "Super+F9", "ctrl + alt + /", "Win+Shift+s" -> modifiers and a lower-case keysym.
 * Modifiers come in any order; the last part is the key: one character, a name the
 * cheat sheet uses (PrtSc, Backspace) or any xkb keysym name, case-insensitively. */
bool keys_parse_combo(const char *combo, uint32_t *mods_out, uint32_t *sym_out) {
	static const struct { const char *name; uint32_t bit; } mod_names[] = {
		{ "super", SUPER }, { "win", SUPER }, { "logo", SUPER }, { "meta", SUPER },
		{ "mod4", SUPER }, { "ctrl", CTRL }, { "control", CTRL }, { "alt", ALT },
		{ "mod1", ALT }, { "shift", SHIFT },
	};
	static const struct { const char *label, *sym; } key_names[] = {
		{ "PrtSc", "Print" }, { "Esc", "Escape" }, { "Enter", "Return" }, { "Del", "Delete" },
		{ "Space", "space" }, { "PgUp", "Prior" }, { "PgDn", "Next" },
	};
	char buf[128];
	snprintf(buf, sizeof(buf), "%s", combo);
	uint32_t mods = 0;
	char *part = buf, *key = NULL;
	for (;;) {
		char *plus = strchr(part, '+');
		/* a trailing "+" is the plus key itself ("Super++") */
		if (plus && plus[1] == '\0' && plus == part) plus = NULL;
		if (plus) *plus = '\0';
		while (isspace((unsigned char)*part)) part++;
		char *e = part + strlen(part);
		while (e > part && isspace((unsigned char)e[-1])) *--e = '\0';
		if (!plus) {
			key = part;
			break;
		}
		size_t m;
		for (m = 0; m < sizeof(mod_names) / sizeof(mod_names[0]); m++) {
			if (strcasecmp(part, mod_names[m].name) == 0) break;
		}
		if (m == sizeof(mod_names) / sizeof(mod_names[0])) return false;
		mods |= mod_names[m].bit;
		part = plus + 1;
	}
	if (!key || !*key) return false;
	xkb_keysym_t sym = XKB_KEY_NoSymbol;
	for (size_t i = 0; i < sizeof(key_names) / sizeof(key_names[0]); i++) {
		if (strcasecmp(key, key_names[i].label) == 0) key = (char *)key_names[i].sym;
	}
	if (key[1] == '\0') {
		sym = xkb_utf32_to_keysym((unsigned char)key[0]);
	} else {
		sym = xkb_keysym_from_name(key, XKB_KEYSYM_NO_FLAGS);
		if (sym == XKB_KEY_NoSymbol) sym = xkb_keysym_from_name(key, XKB_KEYSYM_CASE_INSENSITIVE);
		if (sym == XKB_KEY_NoSymbol) {   /* "AudioPlay" as the cheat sheet writes it */
			char x[80];
			snprintf(x, sizeof(x), "XF86%s", key);
			sym = xkb_keysym_from_name(x, XKB_KEYSYM_CASE_INSENSITIVE);
		}
	}
	if (sym == XKB_KEY_NoSymbol) return false;
	*mods_out = mods;
	*sym_out = xkb_keysym_to_lower(sym);
	return true;
}

static void put_mods(struct out *o, uint32_t mods) {
	static const struct { uint32_t bit; const char *name; } names[] = {
		{ CTRL, "ctrl" }, { ALT, "alt" }, { SHIFT, "shift" }, { SUPER, "super" },
	};
	put(o, "[");
	const char *sep = "";
	for (size_t m = 0; m < 4; m++) {
		if (mods & names[m].bit) {
			put(o, "%s\"%s\"", sep, names[m].name);
			sep = ",";
		}
	}
	put(o, "]");
}

void keys_write_json(struct ul_server *server, struct out *o) {
	put(o, "{\"bindings\":[");
	bool first = true;
	for (size_t i = 0; i < N_BINDINGS; i++) {
		const struct binding *b = &bindings[i];
		char combo[128];
		combo_name(b, combo, sizeof(combo));
		put(o, "%s{\"keys\":", first ? "" : ",");
		put_str(o, combo);
		put(o, ",\"mods\":");
		put_mods(o, b->mods);
		char key[64] = "";
		if (b->sym) xkb_keysym_get_name(b->sym, key, sizeof(key));
		put(o, ",\"key\":");
		if (b->label || !b->sym) put(o, "null"); else put_str(o, key);
		put(o, ",\"action\":");
		put_str(o, b->action);
		put(o, ",\"category\":");
		put_str(o, b->category);
		put(o, ",\"description\":");
		put_str(o, b->desc);
		put(o, ",\"gesture\":%s}", (b->flags & KB_DOC) ? "true" : "false");
		first = false;
	}
	const struct ul_config *c = &server->config;
	for (int i = 0; i < c->custom_key_count; i++) {
		const struct ul_custom_key *k = &c->custom_keys[i];
		char combo[128], key[64] = "";
		combo_text(k->mods, k->sym, combo, sizeof(combo));
		xkb_keysym_get_name(k->sym, key, sizeof(key));
		put(o, "%s{\"keys\":", first ? "" : ",");
		put_str(o, combo);
		put(o, ",\"mods\":");
		put_mods(o, k->mods);
		put(o, ",\"key\":");
		put_str(o, key);
		put(o, ",\"action\":\"custom\",\"category\":\"Custom\",\"description\":");
		put_str(o, k->name[0] ? k->name : k->cmd);
		put(o, ",\"command\":");
		put_str(o, k->cmd);
		put(o, ",\"gesture\":false,\"custom\":true}");
		first = false;
	}
	put(o, "]}");
}
