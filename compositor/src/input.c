/*
 * input.c: keyboards, pointers and the cursor. Games need two things from
 * here beyond the basics: relative pointer motion (mouse-look) and pointer
 * constraints (locking or confining the cursor to the game window).
 */

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <linux/input-event-codes.h>
#include <wlr/interfaces/wlr_keyboard.h>
#include <wlr/types/wlr_cursor_shape_v1.h>
#include <wlr/types/wlr_data_device.h>
#include <wlr/types/wlr_keyboard.h>
#include <wlr/types/wlr_keyboard_group.h>
#include <wlr/types/wlr_pointer.h>
#include <wlr/types/wlr_primary_selection.h>
#include <wlr/types/wlr_virtual_keyboard_v1.h>
#include <wlr/types/wlr_virtual_pointer_v1.h>
#include <wlr/util/region.h>
#include <xkbcommon/xkbcommon.h>
#include "server.h"
#include "theme.h"

struct ul_keyboard {
	struct wl_list link;
	struct ul_server *server;
	struct wlr_keyboard *wlr_keyboard;
	bool virtual; /* wtype etc.: keeps the keymap it uploads */
	bool grouped; /* a member of server->keyboard_group: its keys reach us through the group */
	struct wl_listener modifiers;
	struct wl_listener key;
	struct wl_listener destroy;
};

/* ---- focus helpers ------------------------------------------------------- */

void input_focus_layer(struct ul_server *server, struct wlr_layer_surface_v1 *layer_surface) {
	if (server->locked) {
		return;
	}
	server->focused_layer = layer_surface;
	if (!layer_surface) {
		if (server->focused_view) {
			struct ul_view *view = server->focused_view;
			server->focused_view = NULL;
			view_focus(view);
		} else {
			wlr_seat_keyboard_notify_clear_focus(server->seat);
		}
		return;
	}
	struct wlr_keyboard *keyboard = wlr_seat_get_keyboard(server->seat);
	wlr_seat_keyboard_notify_enter(server->seat, layer_surface->surface,
		keyboard ? keyboard->keycodes : NULL, keyboard ? keyboard->num_keycodes : 0,
		keyboard ? &keyboard->modifiers : NULL);
}

/* Finds the surface under the cursor, and the view it belongs to if any. */
static struct wlr_surface *surface_at(struct ul_server *server, double lx, double ly,
		double *sx, double *sy, struct ul_view **view_out, struct wlr_scene_node **node_out) {
	*view_out = NULL;
	/* While locked, only the lock screen can be hit. */
	struct wlr_scene_node *root = server->locked ?
		&server->layers[UL_LAYER_LOCK]->node : &server->scene->tree.node;
	/* A drag icon sits right under the cursor: look through it. */
	bool icons = !wl_list_empty(&server->drag_icons->children);
	if (icons) wlr_scene_node_set_enabled(&server->drag_icons->node, false);
	/* A locked pinned window (REEL) lets clicks through: hidden from the hit test only.
	 * The flag is flipped directly, not with wlr_scene_node_set_enabled, which would
	 * damage the screen on every pointer motion; nothing draws in between. */
	struct ul_view *pv;
	wl_list_for_each(pv, &server->views, link) {
		if (view_pin_locked(pv) && pv->tree->node.enabled) {
			pv->tree->node.enabled = false;
			pv->pin_hidden = true;
		}
	}
	struct wlr_scene_node *node = wlr_scene_node_at(root, lx, ly, sx, sy);
	wl_list_for_each(pv, &server->views, link) {
		if (pv->pin_hidden) {
			pv->tree->node.enabled = true;
			pv->pin_hidden = false;
		}
	}
	if (icons) wlr_scene_node_set_enabled(&server->drag_icons->node, true);
	if (node_out) *node_out = node;
	if (!node) {
		return NULL;
	}
	*view_out = view_from_node(node);
	if (node->type != WLR_SCENE_NODE_BUFFER) {
		return NULL;
	}
	struct wlr_scene_surface *scene_surface =
		wlr_scene_surface_try_from_buffer(wlr_scene_buffer_from_node(node));
	return scene_surface ? scene_surface->surface : NULL;
}

/* Edges of a view the cursor is grabbing: the drawn frame border plus a band
 * just outside it, with wider corners so they are easy to hit. *inside is
 * set when the point is anywhere within the view's frame + band. */
#define UL_RESIZE_OUTSIDE 8  /* grab band past the drawn frame */
#define UL_RESIZE_CORNER  20 /* corner grab length along each side */
static uint32_t resize_edges_at(struct ul_view *view, double lx, double ly, bool *inside) {
	*inside = false;
	if (!view || !view->mapped) {
		return 0;
	}
	/* A fullscreen view has no edges, but it still hides those under it. */
	if (view->fullscreen) {
		*inside = lx >= view->x && lx < view->x + view->width &&
			ly >= view->y && ly < view->y + view->height;
		return 0;
	}
	int bar = view->ssd ? UL_TITLEBAR_H : 0;
	int o = UL_RESIZE_OUTSIDE;
	double left = view->x - UL_BORDER, right = view->x + view->width + UL_BORDER;
	double top = view->y - bar - UL_BORDER, bottom = view->y + view->height + UL_BORDER;
	if (lx < left - o || lx >= right + o || ly < top - o || ly >= bottom + o) {
		return 0;
	}
	*inside = true;
	if (view->maximized) {
		return 0;
	}
	/* Band: outside the frame, or on its border (the strip around the content;
	 * along the top, just the titlebar's top few pixels). */
	int in = UL_BORDER;
	bool l = lx < left + in, r = lx >= right - in;
	bool t = ly < top + in, b = ly >= bottom - in;
	if (!(l || r || t || b)) {
		return 0;
	}
	/* Near a corner, grab both edges. */
	int c = UL_RESIZE_CORNER;
	if (l || r) {
		t = t || ly < top + c;
		b = b || ly >= bottom - c;
	}
	if (t || b) {
		l = l || lx < left + c;
		r = r || lx >= right - c;
	}
	uint32_t edges = 0;
	if (l) edges |= WLR_EDGE_LEFT;
	else if (r) edges |= WLR_EDGE_RIGHT;
	if (t) edges |= WLR_EDGE_TOP;
	else if (b) edges |= WLR_EDGE_BOTTOM;
	return edges;
}

/* The topmost view whose frame (+ grab band) holds the point, if the point is
 * on its resize band: a window on top hides the edges of those under it. */
static struct ul_view *view_edge_at(struct ul_server *server, double lx, double ly,
		uint32_t *edges) {
	*edges = 0;
	struct ul_view *view;
	wl_list_for_each(view, &server->views, link) {
		if (view->minimized || view_pin_locked(view)) continue;
		bool inside;
		*edges = resize_edges_at(view, lx, ly, &inside);
		if (*edges) return view;
		if (inside) return NULL;
	}
	return NULL;
}

/* A resize band applies unless the cursor is over a surface that isn't a
 * managed window (a shell panel, a menu). */
static struct ul_view *edge_under_cursor(struct ul_server *server,
		struct wlr_surface *surface, struct ul_view *view, uint32_t *edges) {
	*edges = 0;
	if (surface && !view) {
		return NULL;
	}
	return view_edge_at(server, server->cursor->x, server->cursor->y, edges);
}

static const char *edge_cursor(uint32_t edges) {
	switch (edges) {
	case WLR_EDGE_TOP: return "n-resize";
	case WLR_EDGE_BOTTOM: return "s-resize";
	case WLR_EDGE_LEFT: return "w-resize";
	case WLR_EDGE_RIGHT: return "e-resize";
	case WLR_EDGE_TOP | WLR_EDGE_LEFT: return "nw-resize";
	case WLR_EDGE_TOP | WLR_EDGE_RIGHT: return "ne-resize";
	case WLR_EDGE_BOTTOM | WLR_EDGE_LEFT: return "sw-resize";
	case WLR_EDGE_BOTTOM | WLR_EDGE_RIGHT: return "se-resize";
	default: return "default";
	}
}

/* ---- pointer constraints ------------------------------------------------- */

/* Layout position of the active constraint's surface, taken while the pointer is on it. */
static double constraint_ox, constraint_oy;

static void track_constraint_origin(struct ul_server *server) {
	struct wlr_pointer_constraint_v1 *constraint = server->active_constraint;
	struct wlr_seat *seat = server->seat;
	if (constraint && seat->pointer_state.focused_surface == constraint->surface) {
		constraint_ox = server->cursor->x - seat->pointer_state.sx;
		constraint_oy = server->cursor->y - seat->pointer_state.sy;
	}
}

/* Like sway: when a lock ends, put the cursor where the client says its pointer
 * is (Xwayland keeps the hint at its X pointer), so the cursor doesn't reappear
 * where the lock began. */
static void warp_to_cursor_hint(struct ul_server *server,
		struct wlr_pointer_constraint_v1 *constraint) {
	if (constraint->type != WLR_POINTER_CONSTRAINT_V1_LOCKED ||
			!constraint->current.cursor_hint.enabled) {
		return;
	}
	wlr_cursor_warp_closest(server->cursor, NULL,
		constraint_ox + constraint->current.cursor_hint.x,
		constraint_oy + constraint->current.cursor_hint.y);
	wlr_scene_node_set_position(&server->drag_icons->node,
		(int)server->cursor->x, (int)server->cursor->y);
	if (server->seat->pointer_state.focused_surface == constraint->surface) {
		/* No event; the next motion carries the new position. */
		wlr_seat_pointer_warp(server->seat, server->cursor->x - constraint_ox,
			server->cursor->y - constraint_oy);
	}
}

static void constraint_destroy(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, constraint_destroy);
	struct wlr_pointer_constraint_v1 *constraint = data;
	if (server->active_constraint == constraint) {
		warp_to_cursor_hint(server, constraint);
		wl_list_remove(&server->constraint_destroy.link);
		wl_list_init(&server->constraint_destroy.link);
		server->active_constraint = NULL;
		wlr_log(WLR_INFO, "pointer released");
	}
}

static void activate_constraint(struct ul_server *server,
		struct wlr_pointer_constraint_v1 *constraint) {
	struct wlr_pointer_constraint_v1 *old = server->active_constraint;
	if (old == constraint) {
		return;
	}
	if (old) {
		if (!constraint) {
			warp_to_cursor_hint(server, old);
		}
		wl_list_remove(&server->constraint_destroy.link);
		wl_list_init(&server->constraint_destroy.link);
		server->active_constraint = NULL;
		/* May destroy a oneshot constraint; we no longer listen to it. */
		wlr_pointer_constraint_v1_send_deactivated(old);
	}
	wlr_log(WLR_INFO, "pointer %s", !constraint ? "released" :
		constraint->type == WLR_POINTER_CONSTRAINT_V1_LOCKED ? "locked" : "confined");
	if (constraint) {
		server->active_constraint = constraint;
		track_constraint_origin(server);
		server->constraint_destroy.notify = constraint_destroy;
		wl_signal_add(&constraint->events.destroy, &server->constraint_destroy);
		wlr_pointer_constraint_v1_send_activated(constraint);
	}
}

/* Activates the constraint of the surface under the pointer at (sx, sy). Never
 * deactivates: as in sway, a constraint follows keyboard focus (see
 * release_unfocused_constraint), not the hit test, so a panel or overlay above
 * the game doesn't let the pointer go. */
static void check_constraint(struct ul_server *server, struct wlr_surface *surface,
		double sx, double sy) {
	struct wlr_pointer_constraint_v1 *c = wlr_pointer_constraints_v1_constraint_for_surface(
		server->pointer_constraints, surface, server->seat);
	/* Only the window with keyboard focus may grab the pointer. */
	if (!c || c == server->active_constraint ||
			server->seat->keyboard_state.focused_surface != surface) {
		return;
	}
	/* As sway does: wlroots computes the region only on the next commit, and
	 * Xwayland passes none, so an empty region would let the cursor out. */
	if (pixman_region32_not_empty(&c->current.region)) {
		pixman_region32_intersect(&c->region, &surface->input_region, &c->current.region);
	} else {
		pixman_region32_copy(&c->region, &surface->input_region);
	}
	double cx, cy;
	if (c->type == WLR_POINTER_CONSTRAINT_V1_CONFINED &&
			!wlr_region_confine(&c->region, sx, sy, sx, sy, &cx, &cy)) {
		return; /* outside the region: confine once the pointer enters it */
	}
	activate_constraint(server, c);
}

/* Like sway, a constraint follows keyboard focus: alt-tab lets go of the pointer. */
static void release_unfocused_constraint(struct ul_server *server) {
	struct wlr_pointer_constraint_v1 *c = server->active_constraint;
	if (c && server->seat->keyboard_state.focused_surface != c->surface) {
		activate_constraint(server, NULL);
	}
}

static void new_constraint(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, new_constraint);
	struct wlr_pointer_constraint_v1 *constraint = data;
	struct wlr_seat *seat = server->seat;
	if (seat->pointer_state.focused_surface == constraint->surface) {
		check_constraint(server, constraint->surface,
			seat->pointer_state.sx, seat->pointer_state.sy);
	}
}

/* ---- cursor -------------------------------------------------------------- */

/* The titlebar button (0 minimize, 1 maximize, 2 close) of view under the cursor, or -1. */
static int button_at(struct ul_server *server, struct ul_view *view) {
	if (!view) return -1;
	switch (decoration_hit(view, server->cursor->x, server->cursor->y)) {
	case UL_HIT_MINIMIZE: return 0;
	case UL_HIT_MAXIMIZE: return 1;
	case UL_HIT_CLOSE: return 2;
	default: return -1;
	}
}

/* Recheck which titlebar button is under the cursor after windows moved,
 * resized or (un)minimized under a still cursor; otherwise the button that
 * was clicked stays lit until the pointer moves. Only the chrome redraws:
 * clients get no motion. */
void input_update_hover(struct ul_server *server) {
	if (server->cursor_mode != UL_CURSOR_PASSTHROUGH) {
		decoration_set_hover(server, NULL, -1);
		return;
	}
	double sx, sy;
	struct ul_view *view;
	struct wlr_surface *surface = surface_at(server, server->cursor->x, server->cursor->y,
		&sx, &sy, &view, NULL);
	decoration_set_hover(server, view, surface ? -1 : button_at(server, view));
}

void input_update_pointer_focus(struct ul_server *server, uint32_t time_msec) {
	if (time_msec == 0) {
		struct timespec now;
		clock_gettime(CLOCK_MONOTONIC, &now);
		time_msec = now.tv_sec * 1000 + now.tv_nsec / 1000000;
	}
	struct wlr_seat *seat = server->seat;
	release_unfocused_constraint(server);
	struct wlr_pointer_constraint_v1 *lock = server->active_constraint;
	if (lock && lock->type == WLR_POINTER_CONSTRAINT_V1_LOCKED && !server->locked &&
			seat->pointer_state.focused_surface == lock->surface) {
		/* A locked pointer stays on the game, which only gets relative motion: the
		 * cursor is frozen, a panel showing under it must not take the pointer, and
		 * Xwayland moves its X pointer to the spot of every enter and of any motion
		 * that comes without relative motion, which a mouse-look game reads as a turn. */
		return;
	}
	if (server->press_surface && !seat->drag && seat->pointer_state.button_count > 0 &&
			seat->pointer_state.focused_surface == server->press_surface &&
			server->press_surface->mapped) {
		/* Implicit grab: the pressed surface keeps the pointer until release
		 * (still focused, so not destroyed; one that unmaps lets go). */
		wlr_seat_pointer_notify_motion(seat, time_msec,
			server->press_sx + server->cursor->x - server->press_lx,
			server->press_sy + server->cursor->y - server->press_ly);
		return;
	}
	double sx, sy;
	struct ul_view *view;
	struct wlr_surface *surface = surface_at(server, server->cursor->x, server->cursor->y,
		&sx, &sy, &view, NULL);
	uint32_t edges = 0;
	edge_under_cursor(server, surface, view, &edges);
	decoration_set_hover(server, view, surface || edges ? -1 : button_at(server, view));
	if (surface && !edges) {
		wlr_seat_pointer_notify_enter(server->seat, surface, sx, sy);
		wlr_seat_pointer_notify_motion(server->seat, time_msec, sx, sy);
		check_constraint(server, surface, sx, sy);
	} else {
		input_set_xcursor(server, edge_cursor(edges));
		/* notify_: a drag in progress also leaves the surface it was over. */
		wlr_seat_pointer_notify_clear_focus(server->seat);
	}
	track_constraint_origin(server);
}

/* ---- drag-to-snap ----------------------------------------------------------- */

static void preview_rects(struct ul_server *server, struct wlr_box box) {
	/* The accent, premultiplied at 22% (fill) and 85% (edges). */
	const float *a = server->skin.accent;
	const float fill[4] = { a[0] * 0.22f, a[1] * 0.22f, a[2] * 0.22f, 0.22f };
	const float edge[4] = { a[0] * 0.85f, a[1] * 0.85f, a[2] * 0.85f, 0.85f };
	const int t = 2;
	if (!server->snap_preview) {
		server->snap_preview = wlr_scene_tree_create(server->layers[UL_LAYER_GHOSTS]);
		server->snap_preview_rects[0] = wlr_scene_rect_create(server->snap_preview, 1, 1, fill);
		for (int i = 1; i < 5; i++) {
			server->snap_preview_rects[i] = wlr_scene_rect_create(server->snap_preview, 1, 1, edge);
		}
	}
	wlr_scene_node_set_position(&server->snap_preview->node, box.x, box.y);
	struct { int x, y, w, h; } r[5] = {
		{ 0, 0, box.width, box.height },
		{ 0, 0, box.width, t }, { 0, box.height - t, box.width, t },
		{ 0, 0, t, box.height }, { box.width - t, 0, t, box.height },
	};
	for (int i = 0; i < 5; i++) {
		wlr_scene_rect_set_color(server->snap_preview_rects[i], i ? edge : fill);
		wlr_scene_rect_set_size(server->snap_preview_rects[i], r[i].w, r[i].h);
		wlr_scene_node_set_position(&server->snap_preview_rects[i]->node, r[i].x, r[i].y);
	}
	wlr_scene_node_set_enabled(&server->snap_preview->node, true);
}

void input_snap_preview_hide(struct ul_server *server) {
	server->snap_zone = UL_ZONE_NONE;
	server->snap_zone_output = NULL;
	if (server->snap_preview) {
		wlr_scene_node_set_enabled(&server->snap_preview->node, false);
	}
}

/* Where would the dragged window land if released now? Left/right screen
 * edge: that half of the output; top edge: maximized. Edges shared with
 * another output only count while the edge barrier holds the pointer there. */
static void update_snap_zone(struct ul_server *server) {
	double cx = server->cursor->x, cy = server->cursor->y;
	struct ul_output *out = output_at(server, cx, cy);
	enum ul_snap_zone zone = UL_ZONE_NONE;
	if (out && server->grabbed_view && !server->grabbed_view->fullscreen) {
		struct wlr_box a = out->full_area;
		/* A shared edge arms only while the pointer is held there by the barrier. */
		bool st = server->edge_stuck;
		if (cx <= a.x + UL_SNAP_EDGE && (st || !output_at(server, a.x - 1, cy))) {
			zone = UL_ZONE_LEFT;
		} else if (cx >= a.x + a.width - 1 - UL_SNAP_EDGE &&
				(st || !output_at(server, a.x + a.width, cy))) {
			zone = UL_ZONE_RIGHT;
		} else if (cy <= a.y + UL_SNAP_EDGE && (st || !output_at(server, cx, a.y - 1))) {
			zone = UL_ZONE_MAXIMIZE;
		}
	}
	if (zone == server->snap_zone && out == server->snap_zone_output) {
		return;
	}
	if (zone == UL_ZONE_NONE) {
		input_snap_preview_hide(server);
		return;
	}
	server->snap_zone = zone;
	server->snap_zone_output = out;
	struct wlr_box box = out->usable_area;
	if (zone != UL_ZONE_MAXIMIZE) {
		box = view_snap_frame(box, zone == UL_ZONE_LEFT ? UL_SNAP_LEFT : UL_SNAP_RIGHT,
			view_snap_width(server, 0));
	}
	preview_rects(server, box);
}

static void apply_snap_zone(struct ul_server *server) {
	struct ul_view *view = server->grabbed_view;
	enum ul_snap_zone zone = server->snap_zone;
	struct ul_output *out = server->snap_zone_output;
	input_snap_preview_hide(server);
	if (!view || !out || zone == UL_ZONE_NONE || !view->mapped) {
		return;
	}
	/* What Restore returns to should be on screen, on the target output. */
	if (!view->maximized && !view->snapped) {
		view_clamp_into(view, out->usable_area);
	}
	if (zone == UL_ZONE_MAXIMIZE) {
		view_set_maximized(view, true);
	} else {
		view_snap(view, zone == UL_ZONE_LEFT ? UL_SNAP_LEFT : UL_SNAP_RIGHT, 0);
	}
}

/* Resizing the top or bottom edge onto the screen's top or bottom edge (one
 * not shared with another output) arms a full-height stretch, as on Windows. */
static void update_resize_zone(struct ul_server *server) {
	struct ul_view *view = server->grabbed_view;
	double cx = server->cursor->x, cy = server->cursor->y;
	struct ul_output *out = output_at(server, cx, cy);
	uint32_t edges = server->resize_edges;
	bool armed = false;
	if (out && view && !view->fullscreen) {
		struct wlr_box a = out->full_area;
		if (edges & WLR_EDGE_TOP) {
			armed = cy <= a.y + UL_SNAP_EDGE && !output_at(server, cx, a.y - 1);
		} else if (edges & WLR_EDGE_BOTTOM) {
			armed = cy >= a.y + a.height - 1 - UL_SNAP_EDGE &&
				!output_at(server, cx, a.y + a.height);
		}
	}
	if (!armed) {
		if (server->snap_zone != UL_ZONE_NONE) input_snap_preview_hide(server);
		return;
	}
	server->snap_zone = UL_ZONE_VERTICAL;
	server->snap_zone_output = out;
	struct wlr_box u = out->usable_area;
	preview_rects(server, (struct wlr_box){ view->x - UL_BORDER, u.y,
		view->width + 2 * UL_BORDER, u.height });
}

static void end_interactive(struct ul_server *server);

static void apply_resize_zone(struct ul_server *server) {
	struct ul_view *view = server->grabbed_view;
	struct ul_output *out = server->snap_zone_output;
	bool armed = server->snap_zone == UL_ZONE_VERTICAL;
	end_interactive(server); /* stop anchoring the grabbed edge first */
	if (!armed || !view || !out || !view->mapped || view->fullscreen) {
		return;
	}
	int bar = view->ssd ? UL_TITLEBAR_H : 0;
	struct wlr_box u = out->usable_area;
	view_set_position(view, view->x, u.y + bar + UL_BORDER);
	view_request_size(view, view->width, u.height - bar - 2 * UL_BORDER);
}

static void process_move(struct ul_server *server) {
	struct ul_view *view = server->grabbed_view;
	if (server->restore_on_drag) {
		double dx = server->cursor->x - server->press_x;
		double dy = server->cursor->y - server->press_y;
		if (dx * dx + dy * dy < 8 * 8) {
			return; /* still a click, not a drag */
		}
		/* Restore under the pointer, keeping the same relative grab point. */
		server->restore_on_drag = false;
		double rel = (server->press_x - view->x) / (double)(view->width ? view->width : 1);
		int grab_y = server->press_y - view->y;
		view_restore(view);
		server->grab_x = rel * view->saved.width;
		server->grab_y = grab_y;
	}
	view_set_position(view, server->cursor->x - server->grab_x,
		server->cursor->y - server->grab_y);
	update_snap_zone(server);
}

static void process_resize(struct ul_server *server) {
	struct ul_view *view = server->grabbed_view;
	double bx = server->cursor->x - server->grab_x;
	double by = server->cursor->y - server->grab_y;
	struct wlr_box *g = &server->grab_box;
	int left = g->x, right = g->x + g->width, top = g->y, bottom = g->y + g->height;
	uint32_t edges = server->resize_edges;
	if (edges & WLR_EDGE_TOP) {
		top = by < bottom - 1 ? by : bottom - 1;
	} else if (edges & WLR_EDGE_BOTTOM) {
		bottom = by > top + 1 ? by : top + 1;
	}
	if (edges & WLR_EDGE_LEFT) {
		left = bx < right - 1 ? bx : right - 1;
	} else if (edges & WLR_EDGE_RIGHT) {
		right = bx > left + 1 ? bx : left + 1;
	}
	if (view->type == UL_VIEW_XWAYLAND) {
		/* X clients take position and size together. */
		view->x = left;
		view->y = top;
	}
	view_request_size(view, right - left, bottom - top);
	update_resize_zone(server);
}

/* Top-edge reveal: tell the shell when the pointer touches or leaves the top edge of an output
 * (within UL_EDGE_PX), so its bar can slide over a fullscreen window. Only transitions are sent,
 * from pointer motion itself: nothing polls, and no surface sits over the fullscreen window. */
#define UL_EDGE_PX 2
static void edge_check(struct ul_server *server) {
	const char *now = "";
	struct wlr_output *out = wlr_output_layout_output_at(server->output_layout,
		server->cursor->x, server->cursor->y);
	if (out) {
		struct wlr_box box;
		wlr_output_layout_get_box(server->output_layout, out, &box);
		if (server->cursor->y - box.y < UL_EDGE_PX) now = out->name;
	}
	if (strcmp(now, server->edge_output) == 0) return;
	if (server->edge_output[0]) ipc_emit_edge(server->edge_output, false);
	snprintf(server->edge_output, sizeof server->edge_output, "%s", now);
	if (now[0]) ipc_emit_edge(now, true);
}

static void process_motion(struct ul_server *server, uint32_t time_msec) {
	if (server->cursor_mode == UL_CURSOR_MOVE) {
		process_move(server);
		return;
	}
	if (server->cursor_mode == UL_CURSOR_RESIZE) {
		process_resize(server);
		return;
	}
	input_update_pointer_focus(server, time_msec);
	edge_check(server);
}

/* Dragging a window across an edge shared with another output: hold the pointer at the
 * edge until it has been pushed UL_SNAP_BARRIER px past it, so the edge snap zone has
 * time to arm (and a deliberate push still crosses to the next monitor). */
static void edge_barrier(struct ul_server *server, double *dx, double *dy) {
	double cx = server->cursor->x, cy = server->cursor->y;
	struct ul_output *from = output_at(server, cx, cy);
	struct ul_output *to = output_at(server, cx + *dx, cy + *dy);
	if (!from || !to || from == to) {
		server->edge_push = 0;
		server->edge_stuck = false;
		return;
	}
	server->edge_push += hypot(*dx, *dy);
	if (server->edge_push >= UL_SNAP_BARRIER) {
		server->edge_push = 0;
		server->edge_stuck = false;
		return; /* pushed through */
	}
	struct wlr_box a = from->full_area;
	double nx = cx + *dx, ny = cy + *dy;
	if (nx < a.x) nx = a.x;
	if (nx > a.x + a.width - 1) nx = a.x + a.width - 1;
	if (ny < a.y) ny = a.y;
	if (ny > a.y + a.height - 1) ny = a.y + a.height - 1;
	*dx = nx - cx;
	*dy = ny - cy;
	server->edge_stuck = true;
}

static void handle_motion(struct ul_server *server, struct wlr_input_device *device,
		uint32_t time_msec, double dx, double dy, double udx, double udy) {
	idle_activity(server);
	wlr_relative_pointer_manager_v1_send_relative_motion(server->relative_pointer,
		server->seat, (uint64_t)time_msec * 1000, dx, dy, udx, udy);

	release_unfocused_constraint(server);
	struct wlr_pointer_constraint_v1 *constraint = server->active_constraint;
	if (constraint && server->cursor_mode == UL_CURSOR_PASSTHROUGH) {
		bool x11 = wlr_xwayland_surface_try_from_wlr_surface(constraint->surface) != NULL;
		if (constraint->type == WLR_POINTER_CONSTRAINT_V1_LOCKED && !x11) {
			/* Locked: the game only gets relative motion. */
			return;
		}
		/* Confined: clamp in the surface's own coordinates, also where a panel
		 * covers it; a hit test that misses the game must not let the cursor out. */
		double sx, sy;
		struct ul_view *view;
		if (surface_at(server, server->cursor->x, server->cursor->y,
				&sx, &sy, &view, NULL) == constraint->surface) {
			constraint_ox = server->cursor->x - sx;
			constraint_oy = server->cursor->y - sy;
		}
		sx = server->cursor->x - constraint_ox;
		sy = server->cursor->y - constraint_oy;
		double cx, cy;
		if (!wlr_region_confine(&constraint->region, sx, sy, sx + dx, sy + dy, &cx, &cy)) {
			return;
		}
		dx = cx - sx;
		dy = cy - sy;
		if (constraint->type == WLR_POINTER_CONSTRAINT_V1_LOCKED) {
			/* Xwayland's lock: it ignores locked/unlocked and steers its X pointer
			 * from relative motion. Freezing the cursor makes mouse-look stutter
			 * (Proton games); move it inside the game instead, sending motion with
			 * the relative motion as before locks were enforced. Straight to the
			 * game, no hit test: a panel under the cursor must not take it. */
			wlr_cursor_move(server->cursor, device, dx, dy);
			wlr_scene_node_set_position(&server->drag_icons->node,
				(int)server->cursor->x, (int)server->cursor->y);
			if (server->seat->pointer_state.focused_surface == constraint->surface) {
				wlr_seat_pointer_notify_motion(server->seat, time_msec,
					server->cursor->x - constraint_ox, server->cursor->y - constraint_oy);
			}
			return;
		}
	}
	if (server->cursor_mode == UL_CURSOR_MOVE) {
		edge_barrier(server, &dx, &dy);
	}
	wlr_cursor_move(server->cursor, device, dx, dy);
	wlr_scene_node_set_position(&server->drag_icons->node,
		(int)server->cursor->x, (int)server->cursor->y);
	process_motion(server, time_msec);
}

static void cursor_motion(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, cursor_motion);
	struct wlr_pointer_motion_event *event = data;
	handle_motion(server, &event->pointer->base, event->time_msec,
		event->delta_x, event->delta_y, event->unaccel_dx, event->unaccel_dy);
}

static void cursor_motion_absolute(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, cursor_motion_absolute);
	struct wlr_pointer_motion_absolute_event *event = data;
	double lx, ly;
	wlr_cursor_absolute_to_layout_coords(server->cursor, &event->pointer->base,
		event->x, event->y, &lx, &ly);
	double dx = lx - server->cursor->x, dy = ly - server->cursor->y;
	handle_motion(server, &event->pointer->base, event->time_msec, dx, dy, dx, dy);
}

static void end_interactive(struct ul_server *server) {
	struct ul_view *view = server->grabbed_view;
	if (view && server->cursor_mode == UL_CURSOR_RESIZE && view->type == UL_VIEW_XDG) {
		wlr_xdg_toplevel_set_resizing(view->xdg_toplevel, false);
	}
	server->cursor_mode = UL_CURSOR_PASSTHROUGH;
	server->grabbed_view = NULL;
	server->restore_on_drag = false;
	server->edge_push = 0;
	server->edge_stuck = false;
	input_snap_preview_hide(server);
}

/* Button released (or the test hook's drop): snap if over a zone, then stop. */
static void finish_grab(struct ul_server *server) {
	if (server->cursor_mode == UL_CURSOR_MOVE) {
		apply_snap_zone(server);
	} else if (server->cursor_mode == UL_CURSOR_RESIZE) {
		apply_resize_zone(server);
		return;
	}
	end_interactive(server);
}

static bool alt_held(struct ul_server *server) {
	struct wlr_keyboard *keyboard = wlr_seat_get_keyboard(server->seat);
	return keyboard && (wlr_keyboard_get_modifiers(keyboard) & (WLR_MODIFIER_ALT | WLR_MODIFIER_LOGO));
}

static void cursor_button(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, cursor_button);
	server->super_tap = false; /* Super+click isn't a tap */
	struct wlr_pointer_button_event *event = data;
	idle_activity(server);
	if (server->locked) {
		wlr_seat_pointer_notify_button(server->seat, event->time_msec,
			event->button, event->state);
		return;
	}

	if (event->state == WL_POINTER_BUTTON_STATE_RELEASED) {
		/* Always pass the release on. A client that asked to be moved or
		 * resized on press (xdg move/resize, Qt drag areas) got that press;
		 * if it never sees the release, the seat keeps the button "held"
		 * and every later click stays stuck on that surface. */
		wlr_seat_pointer_notify_button(server->seat, event->time_msec,
			event->button, event->state);
		if (server->cursor_mode != UL_CURSOR_PASSTHROUGH) {
			finish_grab(server);
		} else if (server->press_surface && server->seat->pointer_state.button_count == 0) {
			/* Implicit grab over: the surface under the cursor gets it now. */
			server->press_surface = NULL;
			input_update_pointer_focus(server, event->time_msec);
		}
		return;
	}

	/* A menu or flyout holding the keyboard covers only its own screen, so it
	 * never sees a click on another one: ask the shell to close it. */
	if (server->focused_layer && server->focused_layer->current.keyboard_interactive ==
			ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_EXCLUSIVE &&
			server->focused_layer->namespace &&
			strncmp(server->focused_layer->namespace, "ultimit-", 8) == 0) {
		struct ul_output *at = output_at(server, server->cursor->x, server->cursor->y);
		if (at && at->wlr_output != server->focused_layer->output) {
			ipc_emit_dismiss("");
		}
	}

	if (server->config.hit_marker && input_cursor_on_link()) {
		anim_hit_marker(server, server->cursor->x, server->cursor->y);
	} else {
		anim_click_ripple(server, server->cursor->x, server->cursor->y);
	}

	double sx, sy;
	struct ul_view *view;
	struct wlr_surface *surface = surface_at(server, server->cursor->x, server->cursor->y,
		&sx, &sy, &view, NULL);

	/* Clicking an override-redirect X11 window (a game's sign-in overlay)
	 * gives it the keyboard; the window under it keeps its stacking. */
	if (surface && xwayland_focus_unmanaged(server, surface)) {
		wlr_seat_pointer_notify_button(server->seat, event->time_msec,
			event->button, event->state);
		return;
	}

	/* Clicking a layer surface that takes keyboard input focuses it. */
	if (surface) {
		struct wlr_layer_surface_v1 *layer =
			wlr_layer_surface_v1_try_from_wlr_surface(wlr_surface_get_root_surface(surface));
		if (layer && layer->current.keyboard_interactive !=
				ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_NONE) {
			input_focus_layer(server, layer);
		} else if (!layer && server->focused_layer &&
				server->focused_layer->current.keyboard_interactive ==
				ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_ON_DEMAND) {
			server->focused_layer = NULL;
		}
	}

	/* A window's resize band wins over whatever is under it, its own titlebar
	 * included. Checked before focusing, which restacks. */
	if (event->button == BTN_LEFT && !alt_held(server)) {
		uint32_t edges = 0;
		struct ul_view *edge_view = edge_under_cursor(server, surface, view, &edges);
		if (edge_view) {
			view_focus(edge_view);
			view_begin_interactive(edge_view, UL_CURSOR_RESIZE, edges);
			return;
		}
	}

	if (view && view->pinned && !surface && event->button == BTN_LEFT &&
			decoration_hit(view, server->cursor->x, server->cursor->y) == UL_HIT_CLOSE) {
		/* Unlocked REEL: Super+Alt is held, so the move below would win over its close button. */
		view_close(view);
		return;
	}
	if (view) {
		view_focus(view);
		/* Alt/Super + drag moves, Alt/Super + right-drag resizes. */
		if (alt_held(server) && !view->fullscreen) {
			if (event->button == BTN_LEFT) {
				view_begin_interactive(view, UL_CURSOR_MOVE, 0);
				return;
			}
			if (event->button == BTN_RIGHT) {
				uint32_t edges = 0;
				edges |= server->cursor->x < view->x + view->width / 2 ? WLR_EDGE_LEFT : WLR_EDGE_RIGHT;
				edges |= server->cursor->y < view->y + view->height / 2 ? WLR_EDGE_TOP : WLR_EDGE_BOTTOM;
				view_begin_interactive(view, UL_CURSOR_RESIZE, edges);
				return;
			}
		}
		if (!surface && event->button == BTN_LEFT) {
			switch (decoration_hit(view, server->cursor->x, server->cursor->y)) {
			case UL_HIT_CLOSE:
				view_close(view);
				return;
			case UL_HIT_MAXIMIZE:
				view_set_maximized(view, !view->maximized);
				return;
			case UL_HIT_MINIMIZE:
				view_set_minimized(view, true);
				return;
			case UL_HIT_TITLE:
				if (server->last_click_view == view &&
						event->time_msec - server->last_click_msec < 400) {
					server->last_click_view = NULL;
					view_set_maximized(view, !view->maximized);
					return;
				}
				server->last_click_view = view;
				server->last_click_msec = event->time_msec;
				view_begin_interactive(view, UL_CURSOR_MOVE, 0);
				return;
			case UL_HIT_NONE:
				break;
			}
		}
	}

	wlr_seat_pointer_notify_button(server->seat, event->time_msec,
		event->button, event->state);
	if (surface && server->seat->pointer_state.button_count == 1) {
		server->press_surface = surface;
		server->press_sx = sx;
		server->press_sy = sy;
		server->press_lx = server->cursor->x;
		server->press_ly = server->cursor->y;
	}
}

static void cursor_axis(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, cursor_axis);
	struct wlr_pointer_axis_event *event = data;
	idle_activity(server);
	wlr_seat_pointer_notify_axis(server->seat, event->time_msec, event->orientation,
		event->delta, event->delta_discrete, event->source, event->relative_direction);
}

static void cursor_frame(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, cursor_frame);
	wlr_seat_pointer_notify_frame(server->seat);
}

/* ---- animated cursors -------------------------------------------------------
 * wlr_cursor_set_xcursor shows only the first frame of a themed cursor, so the busy cursors
 * (wait, progress) would stand still. Cursors with several frames are stepped here instead:
 * each frame becomes a buffer once, and a timer swaps them at the theme's delays.
 * The link pointer ("pointer") also gets a fade: a theme that ships "ul-pointer-in" and
 * "ul-pointer-out" has the first played once when the pointer lands on a link (then "pointer"
 * loops) and the second played once when it leaves, before the next cursor shows. */

#define CURSOR_FRAMES_MAX 48
static int cursor_anim_tick(void *data);
static struct {
	struct ul_server *server;
	struct wl_event_source *timer;
	struct wlr_buffer *buf[CURSOR_FRAMES_MAX];
	int hx[CURSOR_FRAMES_MAX], hy[CURSOR_FRAMES_MAX];
	uint32_t delay[CURSOR_FRAMES_MAX];
	int n, cur;
	bool loop;
	enum { AFTER_NONE, AFTER_POINTER, AFTER_PENDING } after;
	char pending[64];  /* the cursor to show once the fade-out is done */
	char shown[64];    /* the shape the client last asked for */
	bool on_link;      /* that shape is "pointer" and not on its way out */
} ca;

void input_cursor_anim_stop(void) {
	if (ca.timer) {
		wl_event_source_timer_update(ca.timer, 0);
	}
	for (int i = 0; i < ca.n; i++) {
		wlr_buffer_drop(ca.buf[i]);
		ca.buf[i] = NULL;
	}
	ca.n = 0;
	ca.after = AFTER_NONE;
}

bool input_cursor_on_link(void) {
	return ca.on_link;
}

static void cursor_show_frame(void) {
	wlr_cursor_set_buffer(ca.server->cursor, ca.buf[ca.cur], ca.hx[ca.cur], ca.hy[ca.cur], 1.0f);
	uint32_t d = ca.delay[ca.cur];
	wl_event_source_timer_update(ca.timer, d ? d : 60);
}

/* Start the frames of `name`; false if it has none to step (nothing is changed then). */
static bool cursor_play(struct ul_server *server, const char *name, bool loop) {
	struct wlr_xcursor *xc = wlr_xcursor_manager_get_xcursor(server->cursor_mgr, name, 1);
	if (!xc || xc->image_count < 2 || xc->image_count > CURSOR_FRAMES_MAX) {
		return false;
	}
	input_cursor_anim_stop();
	for (unsigned i = 0; i < xc->image_count; i++) {
		struct wlr_xcursor_image *im = xc->images[i];
		ca.buf[i] = buffer_from_argb(im->buffer, im->width, im->height);
		if (!ca.buf[i]) {
			ca.n = i;
			input_cursor_anim_stop();
			return false;
		}
		ca.hx[i] = im->hotspot_x;
		ca.hy[i] = im->hotspot_y;
		ca.delay[i] = im->delay;
	}
	ca.n = xc->image_count;
	ca.cur = 0;
	ca.loop = loop;
	ca.server = server;
	if (!ca.timer) {
		ca.timer = wl_event_loop_add_timer(wl_display_get_event_loop(server->display), cursor_anim_tick, NULL);
	}
	cursor_show_frame();
	return true;
}

static void cursor_set_now(struct ul_server *server, const char *name) {
	if (!cursor_play(server, name, true)) {
		input_cursor_anim_stop();
		wlr_cursor_set_xcursor(server->cursor, server->cursor_mgr, name);
	}
}

static int cursor_anim_tick(void *data) {
	if (ca.n < 2) {
		return 0;
	}
	if (ca.cur + 1 < ca.n) {
		ca.cur++;
		cursor_show_frame();
		return 0;
	}
	if (ca.loop) {
		ca.cur = 0;
		cursor_show_frame();
		return 0;
	}
	/* a one-shot ended */
	struct ul_server *server = ca.server;
	int after = ca.after;
	char pending[64];
	snprintf(pending, sizeof(pending), "%s", ca.pending);
	if (after == AFTER_POINTER) {
		cursor_set_now(server, "pointer");
	} else if (after == AFTER_PENDING) {
		ca.on_link = false;
		cursor_set_now(server, pending);
	}
	return 0;
}

void input_set_xcursor(struct ul_server *server, const char *name) {
	bool to_link = strcmp(name, "pointer") == 0;
	bool was_link = ca.on_link;
	snprintf(ca.shown, sizeof(ca.shown), "%s", name);
	if (to_link) {
		if (was_link) {
			return; /* already there (the client repeats the request) */
		}
		ca.on_link = true;
		if (cursor_play(server, "ul-pointer-in", false)) {
			ca.after = AFTER_POINTER;
			return;
		}
		cursor_set_now(server, name);
		return;
	}
	if (was_link && cursor_play(server, "ul-pointer-out", false)) {
		ca.on_link = false;
		ca.after = AFTER_PENDING;
		snprintf(ca.pending, sizeof(ca.pending), "%s", name);
		return;
	}
	ca.on_link = false;
	cursor_set_now(server, name);
}

static void request_set_shape(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, request_set_shape);
	struct wlr_cursor_shape_manager_v1_request_set_shape_event *event = data;
	if (server->cursor_mode == UL_CURSOR_PASSTHROUGH &&
			event->seat_client == server->seat->pointer_state.focused_client) {
		input_set_xcursor(server, wlr_cursor_shape_v1_name(event->shape));
	}
}

/* Test hook (ultimitctl drag / drag-release): drive the real titlebar-drag
 * path without a pointer that can hold a button. The first call grabs the
 * window by the middle of its titlebar; every call then walks the pointer to
 * layout X,Y in small steps. Release (or view == NULL) drops it. */
void input_test_drag(struct ul_server *server, struct ul_view *view, int x, int y, bool release) {
	if (release) {
		if (server->cursor_mode != UL_CURSOR_PASSTHROUGH) finish_grab(server);
		return;
	}
	if (server->cursor_mode != UL_CURSOR_MOVE || server->grabbed_view != view) {
		int bar = view->ssd ? UL_TITLEBAR_H : 0;
		wlr_cursor_warp_closest(server->cursor, NULL, view->x + view->width / 2.0,
			view->y - bar / 2.0 + (bar ? 0 : 10));
		view_focus(view);
		view_begin_interactive(view, UL_CURSOR_MOVE, 0);
	}
	double sx = server->cursor->x, sy = server->cursor->y;
	for (int i = 1; i <= 12; i++) {
		wlr_cursor_warp_closest(server->cursor, NULL, sx + (x - sx) * i / 12.0, sy + (y - sy) * i / 12.0);
		process_motion(server, 0);
	}
}

/* ---- keyboard ------------------------------------------------------------ */

static void keyboard_key(struct wl_listener *listener, void *data) {
	struct ul_keyboard *keyboard = wl_container_of(listener, keyboard, key);
	struct ul_server *server = keyboard->server;
	struct wlr_keyboard_key_event *event = data;
	idle_activity(server);

	/* Super tapped on its own (no other key or click while held) opens the
	 * launcher; Super+key shortcuts don't. */
	xkb_keysym_t key_sym = xkb_state_key_get_one_sym(keyboard->wlr_keyboard->xkb_state,
		event->keycode + 8);
	bool is_super = key_sym == XKB_KEY_Super_L || key_sym == XKB_KEY_Super_R;
	if (event->state == WL_KEYBOARD_KEY_STATE_PRESSED) {
		server->super_tap = is_super;
	} else if (is_super) {
		if (server->super_tap && !server->locked) {
			keys_super_tap(server);
		}
		server->super_tap = false;
	}

	bool handled = false;
	if (event->state == WL_KEYBOARD_KEY_STATE_PRESSED) {
		uint32_t mods = wlr_keyboard_get_modifiers(keyboard->wlr_keyboard);
		const xkb_keysym_t *syms;
		int nsyms = xkb_state_key_get_syms(keyboard->wlr_keyboard->xkb_state,
			event->keycode + 8, &syms);
		for (int i = 0; i < nsyms && !handled; i++) {
			handled = keys_handle(server, mods, syms[i]);
		}
	}
	if (!handled) {
		wlr_seat_set_keyboard(server->seat, keyboard->wlr_keyboard);
		wlr_seat_keyboard_notify_key(server->seat, event->time_msec,
			event->keycode, event->state);
	}
}

static void keyboard_modifiers(struct wl_listener *listener, void *data) {
	struct ul_keyboard *keyboard = wl_container_of(listener, keyboard, modifiers);
	uint32_t mods = wlr_keyboard_get_modifiers(keyboard->wlr_keyboard);
	alttab_modifiers(keyboard->server, mods);
	/* Super+Alt held (and no Ctrl/Shift) unlocks pinned windows (REEL) for moving,
	 * resizing and closing; letting go locks them again. */
	uint32_t hold = mods & (WLR_MODIFIER_LOGO | WLR_MODIFIER_ALT | WLR_MODIFIER_CTRL | WLR_MODIFIER_SHIFT);
	bool unlock = hold == (WLR_MODIFIER_LOGO | WLR_MODIFIER_ALT);
	if (unlock != keyboard->server->pin_unlocked && view_pinned(keyboard->server)) {
		view_pin_unlock(keyboard->server, unlock);
		input_update_pointer_focus(keyboard->server, 0);
	} else if (!unlock) {
		keyboard->server->pin_unlocked = false;
	}
	wlr_seat_set_keyboard(keyboard->server->seat, keyboard->wlr_keyboard);
	wlr_seat_keyboard_notify_modifiers(keyboard->server->seat,
		&keyboard->wlr_keyboard->modifiers);
}

static void keyboard_destroy(struct wl_listener *listener, void *data) {
	struct ul_keyboard *keyboard = wl_container_of(listener, keyboard, destroy);
	/* Its release of Alt/Super will never arrive: don't leave the switcher open.
	 * (A group member's held keys are released by the group itself.) */
	alttab_cancel(keyboard->server);
	wl_list_remove(&keyboard->modifiers.link);
	wl_list_remove(&keyboard->key.link);
	wl_list_remove(&keyboard->destroy.link);
	wl_list_remove(&keyboard->link);
	free(keyboard);
}

static void keyboard_listen(struct ul_keyboard *keyboard) {
	keyboard->modifiers.notify = keyboard_modifiers;
	wl_signal_add(&keyboard->wlr_keyboard->events.modifiers, &keyboard->modifiers);
	keyboard->key.notify = keyboard_key;
	wl_signal_add(&keyboard->wlr_keyboard->events.key, &keyboard->key);
}

/* Every physical keyboard (and the keyboard halves of mice and keypads) joins
 * one wlroots keyboard group: one shared modifier state and one keymap for the
 * seat, so a modifier held on one device combines with a key on another and the
 * seat keyboard (and XWayland's keymap) no longer flips between devices. */
static struct ul_keyboard *group_keyboard(struct ul_server *server) {
	static struct ul_keyboard group;
	if (!server->keyboard_group) {
		server->keyboard_group = wlr_keyboard_group_create();
		group.server = server;
		group.wlr_keyboard = &server->keyboard_group->keyboard;
		config_apply_keyboard(server, group.wlr_keyboard);
		keyboard_listen(&group);
	}
	return &group;
}

static void new_keyboard(struct ul_server *server, struct wlr_input_device *device,
		bool virtual) {
	struct wlr_keyboard *wlr_keyboard = wlr_keyboard_from_input_device(device);
	struct ul_keyboard *keyboard = calloc(1, sizeof(*keyboard));
	keyboard->server = server;
	keyboard->wlr_keyboard = wlr_keyboard;
	wl_list_init(&keyboard->modifiers.link);
	wl_list_init(&keyboard->key.link);

	/* Layout comes from XKB_DEFAULT_LAYOUT etc. in the environment. Virtual
	 * keyboards (wtype, remote input) upload their own keymap. */
	keyboard->virtual = virtual;
	if (!virtual) {
		config_apply_keyboard(server, wlr_keyboard);
		struct ul_keyboard *group = group_keyboard(server);
		keyboard->grouped = wlr_keyboard_group_add_keyboard(server->keyboard_group, wlr_keyboard);
		if (keyboard->grouped) {
			wlr_seat_set_keyboard(server->seat, group->wlr_keyboard);
		}
	}
	if (!keyboard->grouped) {
		keyboard_listen(keyboard);
		wlr_seat_set_keyboard(server->seat, wlr_keyboard);
	}

	keyboard->destroy.notify = keyboard_destroy;
	wl_signal_add(&device->events.destroy, &keyboard->destroy);
	wl_list_insert(&server->keyboards, &keyboard->link);
}

/* Release every key the compositor still thinks is held. After a resume the
 * USB controller can reset the keyboards and swallow a key release (the key
 * that woke the PC, a held Ctrl): that modifier then sticks and every
 * shortcut, Ctrl+C included, stops matching until the keyboard is replugged. */
void input_release_keys(struct ul_server *server) {
	struct timespec now;
	clock_gettime(CLOCK_MONOTONIC, &now);
	struct ul_keyboard *keyboard;
	wl_list_for_each(keyboard, &server->keyboards, link) {
		struct wlr_keyboard *kb = keyboard->wlr_keyboard;
		if (keyboard->virtual) {
			continue;
		}
		uint32_t held[WLR_KEYBOARD_KEYS_CAP];
		size_t n = kb->num_keycodes;
		memcpy(held, kb->keycodes, n * sizeof(held[0]));
		for (size_t i = 0; i < n; i++) {
			struct wlr_keyboard_key_event event = {
				.time_msec = now.tv_sec * 1000 + now.tv_nsec / 1000000,
				.keycode = held[i],
				.update_state = true,
				.state = WL_KEYBOARD_KEY_STATE_RELEASED,
			};
			wlr_keyboard_notify_key(kb, &event);
		}
	}
	server->super_tap = false;
	alttab_cancel(server);
}

static void pointer_destroy(struct wl_listener *listener, void *data) {
	struct ul_pointer *p = wl_container_of(listener, p, destroy);
	wl_list_remove(&p->link);
	wl_list_remove(&p->destroy.link);
	free(p);
}

void input_reapply_keyboards(struct ul_server *server) {
	/* A group only takes keyboards whose keymap matches its own: take them
	 * out, give everyone the new keymap, then put them back. */
	struct ul_keyboard *keyboard;
	wl_list_for_each(keyboard, &server->keyboards, link) {
		if (keyboard->grouped) {
			wlr_keyboard_group_remove_keyboard(server->keyboard_group, keyboard->wlr_keyboard);
		}
	}
	if (server->keyboard_group) {
		config_apply_keyboard(server, &server->keyboard_group->keyboard);
	}
	wl_list_for_each(keyboard, &server->keyboards, link) {
		if (keyboard->virtual) {
			continue;
		}
		config_apply_keyboard(server, keyboard->wlr_keyboard);
		if (keyboard->grouped) {
			keyboard->grouped = wlr_keyboard_group_add_keyboard(server->keyboard_group,
				keyboard->wlr_keyboard);
			if (!keyboard->grouped) {
				keyboard_listen(keyboard);
			}
		}
	}
}

static void add_input_device(struct ul_server *server, struct wlr_input_device *device,
		bool virtual) {
	switch (device->type) {
	case WLR_INPUT_DEVICE_KEYBOARD:
		new_keyboard(server, device, virtual);
		break;
	case WLR_INPUT_DEVICE_POINTER: {
		struct ul_pointer *p = calloc(1, sizeof(*p));
		p->device = device;
		p->destroy.notify = pointer_destroy;
		wl_signal_add(&device->events.destroy, &p->destroy);
		wl_list_insert(&server->pointers, &p->link);
		config_apply_pointer(server, device);
		wlr_cursor_attach_input_device(server->cursor, device);
		break;
	}
	default:
		break;
	}
	uint32_t caps = WL_SEAT_CAPABILITY_POINTER;
	if (!wl_list_empty(&server->keyboards)) {
		caps |= WL_SEAT_CAPABILITY_KEYBOARD;
	}
	wlr_seat_set_capabilities(server->seat, caps);
}

static void new_input(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, new_input);
	add_input_device(server, data, false);
}

/* Virtual input (wtype, wlrctl): lets scripted tests and remote tools drive
 * the desktop. Standard on wlroots compositors; to be limited to trusted
 * clients before Ultimit ships to other people. */
static void new_virtual_keyboard(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, new_virtual_keyboard);
	struct wlr_virtual_keyboard_v1 *keyboard = data;
	add_input_device(server, &keyboard->keyboard.base, true);
}

static void new_virtual_pointer(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, new_virtual_pointer);
	struct wlr_virtual_pointer_v1_new_pointer_event *event = data;
	struct wlr_input_device *device = &event->new_pointer->pointer.base;
	add_input_device(server, device, true);
	if (event->suggested_output) {
		wlr_cursor_map_input_to_output(server->cursor, device, event->suggested_output);
	}
}

/* ---- seat requests ------------------------------------------------------- */

static void request_cursor(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, request_cursor);
	struct wlr_seat_pointer_request_set_cursor_event *event = data;
	if (server->cursor_mode == UL_CURSOR_PASSTHROUGH &&
			event->seat_client == server->seat->pointer_state.focused_client) {
		input_cursor_anim_stop();
		ca.on_link = false;
		wlr_cursor_set_surface(server->cursor, event->surface,
			event->hotspot_x, event->hotspot_y);
	}
}

static void request_set_selection(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, request_set_selection);
	struct wlr_seat_request_set_selection_event *event = data;
	wlr_seat_set_selection(server->seat, event->source, event->serial);
}

static void request_set_primary_selection(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, request_set_primary_selection);
	struct wlr_seat_request_set_primary_selection_event *event = data;
	wlr_seat_set_primary_selection(server->seat, event->source, event->serial);
}

/* Drag and drop between windows (files out of DATA, tabs, text). The
 * client asks to start one with the serial of the button press it began
 * with; wlroots then routes pointer motion and the release to the drag. */
static void request_start_drag(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, request_start_drag);
	struct wlr_seat_request_start_drag_event *event = data;
	if (wlr_seat_validate_pointer_grab_serial(server->seat, event->origin, event->serial)) {
		wlr_seat_start_pointer_drag(server->seat, event->drag, event->serial);
		return;
	}
	wlr_data_source_destroy(event->drag->source);
}

static void start_drag(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, start_drag);
	struct wlr_drag *drag = data;
	server->press_surface = NULL;
	if (drag->icon) {
		/* Destroyed along with the icon when the drag ends. */
		wlr_scene_drag_icon_create(server->drag_icons, drag->icon);
		wlr_scene_node_raise_to_top(&server->drag_icons->node);
		wlr_scene_node_set_position(&server->drag_icons->node,
			(int)server->cursor->x, (int)server->cursor->y);
	}
}

/* Swap the cursor theme at runtime (skin change). Apps started later get
 * it through the environment; running clients mostly ask us to draw via
 * cursor-shape, so they follow at once. */
bool input_set_cursor_theme(struct ul_server *server, const char *name, int size) {
	if (size <= 0) {
		const char *env = getenv("XCURSOR_SIZE");
		size = env ? atoi(env) : 24;
	}
	struct wlr_xcursor_manager *mgr = wlr_xcursor_manager_create(name, size);
	if (!mgr || !wlr_xcursor_manager_load(mgr, 1)) {
		wlr_xcursor_manager_destroy(mgr);
		return false;
	}
	struct wlr_xcursor_manager *old = server->cursor_mgr;
	server->cursor_mgr = mgr;
	input_cursor_anim_stop();
	ca.on_link = false;
	wlr_cursor_set_xcursor(server->cursor, mgr, "default");
	wlr_xcursor_manager_destroy(old);
	setenv("XCURSOR_THEME", name, true);
	char buf[16];
	snprintf(buf, sizeof(buf), "%d", size);
	setenv("XCURSOR_SIZE", buf, true);
	return true;
}

void input_init(struct ul_server *server) {
	server->cursor = wlr_cursor_create();
	wlr_cursor_attach_output_layout(server->cursor, server->output_layout);
	const char *size = getenv("XCURSOR_SIZE");
	server->cursor_mgr = wlr_xcursor_manager_create(getenv("XCURSOR_THEME"),
		size ? atoi(size) : 24);

	server->cursor_mode = UL_CURSOR_PASSTHROUGH;
	server->cursor_motion.notify = cursor_motion;
	wl_signal_add(&server->cursor->events.motion, &server->cursor_motion);
	server->cursor_motion_absolute.notify = cursor_motion_absolute;
	wl_signal_add(&server->cursor->events.motion_absolute, &server->cursor_motion_absolute);
	server->cursor_button.notify = cursor_button;
	wl_signal_add(&server->cursor->events.button, &server->cursor_button);
	server->cursor_axis.notify = cursor_axis;
	wl_signal_add(&server->cursor->events.axis, &server->cursor_axis);
	server->cursor_frame.notify = cursor_frame;
	wl_signal_add(&server->cursor->events.frame, &server->cursor_frame);

	struct wlr_cursor_shape_manager_v1 *shapes =
		wlr_cursor_shape_manager_v1_create(server->display, 1);
	server->request_set_shape.notify = request_set_shape;
	wl_signal_add(&shapes->events.request_set_shape, &server->request_set_shape);

	server->relative_pointer = wlr_relative_pointer_manager_v1_create(server->display);
	server->pointer_constraints = wlr_pointer_constraints_v1_create(server->display);
	server->new_constraint.notify = new_constraint;
	wl_signal_add(&server->pointer_constraints->events.new_constraint, &server->new_constraint);
	wl_list_init(&server->constraint_destroy.link);

	wl_list_init(&server->keyboards);
	wl_list_init(&server->pointers);
	server->new_input.notify = new_input;
	wl_signal_add(&server->backend->events.new_input, &server->new_input);

	struct wlr_virtual_keyboard_manager_v1 *vkbd =
		wlr_virtual_keyboard_manager_v1_create(server->display);
	server->new_virtual_keyboard.notify = new_virtual_keyboard;
	wl_signal_add(&vkbd->events.new_virtual_keyboard, &server->new_virtual_keyboard);
	struct wlr_virtual_pointer_manager_v1 *vptr =
		wlr_virtual_pointer_manager_v1_create(server->display);
	server->new_virtual_pointer.notify = new_virtual_pointer;
	wl_signal_add(&vptr->events.new_virtual_pointer, &server->new_virtual_pointer);
	server->seat = wlr_seat_create(server->display, "seat0");
	server->request_cursor.notify = request_cursor;
	wl_signal_add(&server->seat->events.request_set_cursor, &server->request_cursor);
	server->request_set_selection.notify = request_set_selection;
	wl_signal_add(&server->seat->events.request_set_selection, &server->request_set_selection);
	server->request_set_primary_selection.notify = request_set_primary_selection;
	wl_signal_add(&server->seat->events.request_set_primary_selection,
		&server->request_set_primary_selection);
	server->request_start_drag.notify = request_start_drag;
	wl_signal_add(&server->seat->events.request_start_drag, &server->request_start_drag);
	server->start_drag.notify = start_drag;
	wl_signal_add(&server->seat->events.start_drag, &server->start_drag);
}
