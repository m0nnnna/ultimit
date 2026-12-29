/*
 * output.c: monitors. Each frame is built from the scene graph; when a
 * fullscreen game owns an output we turn on adaptive sync, and allow tearing
 * page flips if the game asked for them (wp_tearing_control).
 */

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <wlr/backend/drm.h>
#include <wlr/backend/session.h>
#include "server.h"
#include "theme.h"

struct ul_output *output_at(struct ul_server *server, double lx, double ly) {
	struct wlr_output *wlr_output = wlr_output_layout_output_at(server->output_layout, lx, ly);
	return wlr_output ? wlr_output->data : NULL;
}

struct ul_output *output_for_view(struct ul_view *view) {
	double cx = view->x + view->width / 2.0;
	double cy = view->y + view->height / 2.0;
	struct ul_output *output = output_at(view->server, cx, cy);
	if (!output) {
		double nx, ny;
		wlr_output_layout_closest_point(view->server->output_layout, NULL, cx, cy, &nx, &ny);
		output = output_at(view->server, nx, ny);
	}
	return output;
}

/* "make|model|serial" from the EDID: how displays.conf recognises a monitor on any connector. */
void output_identity(struct wlr_output *wlr_output, char *buf, size_t len) {
	snprintf(buf, len, "%s|%s|%s", wlr_output->make ? wlr_output->make : "",
		wlr_output->model ? wlr_output->model : "", wlr_output->serial ? wlr_output->serial : "");
}

static bool in_layout(struct ul_output *output) {
	return output->wlr_output->enabled &&
		wlr_output_layout_get(output->server->output_layout, output->wlr_output) != NULL;
}

/* The main display: the one marked primary, else the first in the layout. */
struct ul_output *output_primary(struct ul_server *server) {
	struct ul_output *output, *first = NULL;
	wl_list_for_each_reverse(output, &server->outputs, link) {
		if (!in_layout(output)) continue;
		if (output->primary) return output;
		if (!first) first = output;
	}
	return first;
}

/* Call before changing the layout: remember where every output was. */
void output_remember_layout(struct ul_server *server) {
	server->relayout = true;
	struct ul_output *output;
	wl_list_for_each(output, &server->outputs, link) {
		output->prev_area = in_layout(output) ? output->full_area : (struct wlr_box){ 0 };
	}
}

/* After a layout change (monitors moved, resized, rotated, turned off or unplugged; `gone` is
 * one about to disappear): windows follow their monitor. Each window was on the output whose old
 * box held its centre; it moves by that output's offset and is kept inside the new box. Windows
 * of a monitor that is gone, and any that were off every screen, go to the main display.
 * Maximized, snapped and fullscreen windows are fitted again. */
void output_relocate_views(struct ul_server *server, struct ul_output *gone) {
	struct ul_output *primary = output_primary(server);
	if (primary == gone) {
		primary = NULL;
		struct ul_output *o;
		wl_list_for_each(o, &server->outputs, link) {
			if (o != gone && in_layout(o)) { primary = o; break; }
		}
	}
	server->relayout = false;   /* from here on, re-fitting below is wanted */
	/* No screen left to move to (all of them coming back from suspend, say): windows keep
	 * their place, which is theirs again when the monitors return. */
	if (!primary) return;
	struct ul_view *view;
	wl_list_for_each(view, &server->views, link) {
		if (!view->mapped && !view->minimized) continue;
		double cx = view->x + view->width / 2.0, cy = view->y + view->height / 2.0;
		/* Duplicated (mirrored) monitors overlap: then the window belongs to the main one. */
		struct ul_output *from = NULL, *o;
		wl_list_for_each(o, &server->outputs, link) {
			if (!wlr_box_empty(&o->prev_area) && wlr_box_contains_point(&o->prev_area, cx, cy) &&
					(!from || o == primary)) {
				from = o;
			}
		}
		struct ul_output *to = from && from != gone && in_layout(from) ? from : primary;
		struct wlr_box src = from ? from->prev_area : to->full_area, dst = to->full_area;
		if (to == from && memcmp(&src, &dst, sizeof(src)) == 0) continue;   /* didn't move */
		if (from && to != from && !view->displaced) {
			/* Its monitor is going: remember the spot (the first one, if several go in turn
			 * as they do on suspend) for output_restore_views. */
			view->displaced = true;
			snprintf(view->home_output, sizeof(view->home_output), "%s", from->wlr_output->name);
			view->home_dx = view->x - src.x;
			view->home_dy = view->y - src.y;
			view->home_sdx = view->saved.x - src.x;
			view->home_sdy = view->saved.y - src.y;
		}
		/* Same place relative to the monitor's top-left, then inside its free area. */
		view_set_position(view, dst.x + (view->x - src.x), dst.y + (view->y - src.y));
		if (view->fullscreen) {
			view_set_position(view, dst.x, dst.y);
			view_request_size(view, dst.width, dst.height);
		} else if (view->maximized || view->snapped) {
			view_refit(view);
		} else {
			view_clamp_into(view, to->usable_area);
		}
		if (view->snapped || view->maximized) {
			/* What Restore returns to moves along too. */
			view->saved.x = dst.x + (view->saved.x - src.x);
			view->saved.y = dst.y + (view->saved.y - src.y);
		}
	}
	server->relayout = false;
	output_restore_views(server);
}

/* A monitor is back (replugged, switched on, woken from sleep): windows that were moved off it
 * go back to where they were on it, in the state they were in. */
void output_restore_views(struct ul_server *server) {
	struct ul_view *view;
	wl_list_for_each(view, &server->views, link) {
		if (!view->displaced) continue;
		struct ul_output *o, *home = NULL;
		wl_list_for_each(o, &server->outputs, link) {
			if (in_layout(o) && strcmp(o->wlr_output->name, view->home_output) == 0) { home = o; break; }
		}
		if (!home) continue;
		view->displaced = false;
		struct wlr_box dst = home->full_area;
		wlr_log(WLR_INFO, "Window %u back on %s", view->id, view->home_output);
		view_set_position(view, dst.x + view->home_dx, dst.y + view->home_dy);
		if (view->snapped || view->maximized) {
			view->saved.x = dst.x + view->home_sdx;
			view->saved.y = dst.y + view->home_sdy;
		}
		if (view->fullscreen) {
			view_set_position(view, dst.x, dst.y);
			view_request_size(view, dst.width, dst.height);
		} else if (view->maximized || view->snapped) {
			view_refit(view);
		} else {
			view_clamp_into(view, home->usable_area);
		}
	}
}

/* How often a screen's cached glass blur may be redrawn while its wallpaper is moving. The
 * moving shards run at up to 20 fps; following them at half that keeps the glass alive
 * without a full-screen redraw on every wallpaper frame. */
#define BLUR_REFRESH_MS 100

static int blur_refresh(void *data) {
	struct ul_output *output = data;
	output->blur_pending = false;
	wlr_scene_optimized_blur_mark_dirty(output->blur);
	return 0;
}

/* SceneFX draws an optimized blur node once and keeps it until it is marked dirty, which it
 * never does on its own when what lies under it changes. Without this a screen keeps the
 * glass it had when it came up: plain backdrop if the wallpaper wasn't drawn yet, which is
 * why some screens' windows looked frosted and others' flat. */
void output_refresh_blur(struct ul_output *output, bool now) {
	if (!output || !output->blur) {
		return;
	}
	if (now) {
		if (output->blur_pending) {
			wl_event_source_timer_update(output->blur_timer, 0);
			output->blur_pending = false;
		}
		wlr_scene_optimized_blur_mark_dirty(output->blur);
		return;
	}
	if (output->blur_pending) {
		return;
	}
	if (!output->blur_timer) {
		output->blur_timer = wl_event_loop_add_timer(
			wl_display_get_event_loop(output->server->display), blur_refresh, output);
	}
	output->blur_pending = true;
	wl_event_source_timer_update(output->blur_timer, BLUR_REFRESH_MS);
}

void server_update_backdrop(struct ul_server *server) {
	struct wlr_box box;
	wlr_output_layout_get_box(server->output_layout, NULL, &box);
	wlr_scene_node_set_position(&server->backdrop->node, box.x, box.y);
	wlr_scene_rect_set_size(server->backdrop, box.width, box.height);
	struct ul_output *output;
	wl_list_for_each(output, &server->outputs, link) {   /* each screen's own blur cache */
		if (!output->blur) continue;
		/* A screen that is off must not leave its node over another one's area. (Duplicated
		 * screens overlap, so one of them still blurs the slow way.) */
		wlr_scene_node_set_enabled(&output->blur->node, in_layout(output) && !server->blur_off);
		wlr_scene_node_set_position(&output->blur->node, output->full_area.x, output->full_area.y);
		wlr_scene_optimized_blur_set_size(output->blur, output->full_area.width, output->full_area.height);
	}
	lock_arrange(server);
}

void output_set_blur_off(struct ul_server *server, bool off) {
	if (server->blur_off == off) {
		return;
	}
	server->blur_off = off;
	server_update_backdrop(server);
	layer_update_all_blur(server);
	struct ul_view *view;
	wl_list_for_each(view, &server->views, link) {
		if (view->deco.titlebar) {
			decoration_update_blur(view);
		}
		view_update_blur(view);
	}
	struct ul_output *output;
	wl_list_for_each(output, &server->outputs, link) {
		output_refresh_blur(output, true);
	}
}

void output_arrange(struct ul_output *output) {
	wlr_output_layout_get_box(output->server->output_layout, output->wlr_output,
		&output->full_area);
	layer_arrange(output);

	struct ul_view *view;
	wl_list_for_each(view, &output->server->views, link) {
		if (output->server->relayout) break;   /* output_relocate_views takes care of them */
		if (view->fullscreen && output_for_view(view) == output) {
			view_set_position(view, output->full_area.x, output->full_area.y);
			view_request_size(view, output->full_area.width, output->full_area.height);
		}
	}
	server_update_backdrop(output->server);
}

static struct ul_view *fullscreen_view_on(struct ul_output *output) {
	struct ul_view *view;
	wl_list_for_each(view, &output->server->views, link) {
		if (view->mapped && view->fullscreen && !view->minimized &&
				output_for_view(view) == output) {
			return view;
		}
	}
	return NULL;
}

static int64_t mono_ns(void) {
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (int64_t)ts.tv_sec * 1000000000 + ts.tv_nsec;
}

static bool frame_stats_enabled(void) {
	static int on = -1;
	if (on < 0) {
		const char *e = getenv("ULTIMIT_FRAME_STATS");
		on = e && *e && strcmp(e, "0") != 0;
	}
	return on;
}

/* Count one frame event: the gap since the previous one, how long building and committing it
 * took on the CPU (cpu_ns), and whether a frame was drawn. A gap over 1.5 refresh periods is
 * "late": a missed vblank. Logs a summary every 2 s. */
static void output_frame_stats(struct ul_output *o, int64_t t0, int64_t cpu_ns, bool drawn, bool failed) {
	int64_t period = o->wlr_output->refresh > 0 ? 1000000000000LL / o->wlr_output->refresh : 16666667;
	if (o->stats.last_ns) {
		int64_t gap = t0 - o->stats.last_ns;
		o->stats.sum_gap_ns += gap;
		if (gap > o->stats.max_gap_ns) o->stats.max_gap_ns = gap;
		if (gap * 2 > period * 3) o->stats.late++;
	} else {
		o->stats.window_ns = t0;
	}
	o->stats.last_ns = t0;
	o->stats.events++;
	if (drawn) o->stats.drawn++;
	if (failed) o->stats.build_fail++;
	o->stats.sum_cpu_ns += cpu_ns;
	if (cpu_ns > o->stats.max_cpu_ns) o->stats.max_cpu_ns = cpu_ns;
	if (t0 - o->stats.window_ns >= 2000000000LL) {
		double secs = (t0 - o->stats.window_ns) / 1e9;
		int n = o->stats.events > 1 ? o->stats.events - 1 : 1;
		wlr_log(WLR_INFO, "frame-stats %s: %.1f events/s, %.1f drawn/s (refresh %.1f Hz), "
			"gap avg %.2f max %.2f ms, late %d, cpu avg %.2f max %.2f ms, build-fail %d, last damage %d rect(s) at %d,%d %dx%d",
			o->wlr_output->name, o->stats.events / secs, o->stats.drawn / secs,
			o->wlr_output->refresh / 1000.0, o->stats.sum_gap_ns / 1e6 / n,
			o->stats.max_gap_ns / 1e6, o->stats.late,
			o->stats.sum_cpu_ns / 1e6 / o->stats.events, o->stats.max_cpu_ns / 1e6,
			o->stats.build_fail, o->stats.dmg_n, o->stats.dmg_x, o->stats.dmg_y,
			o->stats.dmg_w, o->stats.dmg_h);
		memset(&o->stats, 0, sizeof o->stats);
		o->stats.last_ns = t0;
		o->stats.window_ns = t0;
	}
}

static void output_frame(struct wl_listener *listener, void *data) {
	struct ul_output *output = wl_container_of(listener, output, frame);
	struct wlr_output *wlr_output = output->wlr_output;
	struct wlr_scene_output *scene_output = output->scene_output;
	int64_t stat_t0 = frame_stats_enabled() ? mono_ns() : 0;
	bool stat_drawn = false, stat_failed = false;
	output->watch.stalled = false;

	/* Window animations step here, right before the frame is built, so
	 * they move once per frame at this monitor's rate. */
	bool moving = anim_frame(output->server);
	struct ul_view *game = fullscreen_view_on(output);
	if ((game != NULL) != output->panel_blur_off) {
		/* No glass over a game: a toast or OSD on top would blur every frame. */
		output->panel_blur_off = game != NULL;
		layer_update_output_blur(output);
	}

	if (wlr_scene_output_needs_frame(scene_output)) {
		struct wlr_output_state state;
		wlr_output_state_init(&state);

		bool want_vrr = game != NULL || output->vrr_always;
		bool vrr_on = wlr_output->adaptive_sync_status == WLR_OUTPUT_ADAPTIVE_SYNC_ENABLED;
		bool vrr_change = wlr_output->adaptive_sync_supported && want_vrr != vrr_on;
		if (vrr_change) {
			wlr_output_state_set_adaptive_sync_enabled(&state, want_vrr);
		}

		stat_drawn = true;
		if (stat_t0) {
			pixman_box32_t *e = pixman_region32_extents(&scene_output->damage_ring.current);
			output->stats.dmg_n = pixman_region32_n_rects(&scene_output->damage_ring.current);
			output->stats.dmg_x = e->x1; output->stats.dmg_y = e->y1;
			output->stats.dmg_w = e->x2 - e->x1; output->stats.dmg_h = e->y2 - e->y1;
		}
		if (!wlr_scene_output_build_state(scene_output, &state, NULL)) {
			stat_failed = true;
		} else {
			state.tearing_page_flip = game && view_wants_tearing(game);
			bool ok = wlr_output_commit_state(wlr_output, &state);
			if (!ok && (state.tearing_page_flip || vrr_change)) {
				/* Driver refused tearing or VRR; present normally. */
				state.tearing_page_flip = false;
				state.committed &= ~WLR_OUTPUT_STATE_ADAPTIVE_SYNC_ENABLED;
				ok = wlr_output_commit_state(wlr_output, &state);
			}
			if (!ok && !output->watch.commit_failed) {
				wlr_log(WLR_ERROR, "Output %s: the driver refused a frame", wlr_output->name);
			}
			output->watch.commit_failed = !ok;   /* output_watch tries again */
		}
		wlr_output_state_finish(&state);
	}

	/* Subsurface and popup commits don't pass through the view's own commit
	 * handler; window capture notices them here. */
	capture_output_frame(output->server);

	struct timespec now;
	clock_gettime(CLOCK_MONOTONIC, &now);
	wlr_scene_output_send_frame_done(scene_output, &now);

	/* Keep frames coming while something moves, also through steps that
	 * change no pixel (an ease flattening out). Not on a game's output:
	 * its frames are paced by the game. */
	if (moving && !game) {
		wlr_output_schedule_frame(wlr_output);
	}
	if (stat_t0) {
		output_frame_stats(output, stat_t0, mono_ns() - stat_t0, stat_drawn, stat_failed);
	}
}

static void output_request_state(struct wl_listener *listener, void *data) {
	/* The nested (Wayland/X11) backends ask for a new mode when the host
	 * window is resized. */
	struct ul_output *output = wl_container_of(listener, output, request_state);
	const struct wlr_output_event_request_state *event = data;
	wlr_output_commit_state(output->wlr_output, event->state);
	output_arrange(output);
}

static void output_destroy(struct wl_listener *listener, void *data) {
	struct ul_output *output = wl_container_of(listener, output, destroy);
	struct ul_server *server = output->server;
	/* Unplugged: its windows go to the main display (the layout still has it here). */
	output_remember_layout(server);
	wlr_output_layout_remove(server->output_layout, output->wlr_output);
	/* The scene output would otherwise live until after this signal (it's an addon), and
	 * windows moved below could "enter" the dying output at its stale position: that adds
	 * a bind listener nothing removes, and wlr_output_finish aborts. */
	wlr_scene_output_destroy(output->scene_output);
	output->scene_output = NULL;
	struct ul_output *other;
	wl_list_for_each(other, &server->outputs, link) {   /* auto-placed ones may have shifted */
		if (other != output && in_layout(other)) output_arrange(other);
	}
	output_relocate_views(server, output);
	output->prev_area = (struct wlr_box){ 0 };
	for (int i = 0; i < 4; i++) {
		struct ul_layer_surface *l, *tmp;
		wl_list_for_each_safe(l, tmp, &output->layer_surfaces[i], link) {
			l->output = NULL;
			wl_list_remove(&l->link);
			wl_list_init(&l->link);
			wlr_layer_surface_v1_destroy(l->layer_surface);
		}
	}
	wl_list_remove(&output->frame.link);
	wl_list_remove(&output->request_state.link);
	wl_list_remove(&output->destroy.link);
	wl_list_remove(&output->link);
	if (output->blur_timer) {
		wl_event_source_remove(output->blur_timer);
	}
	wlr_scene_node_destroy(&output->blur->node);
	output->wlr_output->data = NULL;
	free(output);
	server_update_backdrop(server);
	output_ensure_one(server);   /* the docked-away panel comes back if it is all that is left */
}

/* Never leave every screen off. A screen turned off in displays.conf (the laptop panel while docked)
 * is only brought up when no other output came up: judged after the whole connector scan, not as
 * each output appears, or the panel would be switched on just because it was enumerated first. */
void output_ensure_one(struct ul_server *server) {
	if (server->sleeping) return;   /* all off on purpose; output_wake checks */
	struct ul_output *o, *off = NULL;
	wl_list_for_each(o, &server->outputs, link) {
		if (in_layout(o)) return;
		if (!off && o->conf_off) off = o;
	}
	if (!off) return;
	wlr_log(WLR_INFO, "Output %s is disabled in displays.conf but is the only one; enabling",
		off->wlr_output->name);
	struct wlr_output *wlr_output = off->wlr_output;
	struct wlr_output_state state;
	wlr_output_state_init(&state);
	wlr_output_state_set_enabled(&state, true);
	struct wlr_output_mode *mode = wlr_output_preferred_mode(wlr_output);
	if (mode) wlr_output_state_set_mode(&state, mode);
	bool ok = wlr_output_commit_state(wlr_output, &state);
	wlr_output_state_finish(&state);
	if (!ok) return;
	off->conf_off = false;
	struct wlr_output_layout_output *lo = wlr_output_layout_add_auto(server->output_layout, wlr_output);
	wlr_scene_output_layout_add_output(server->scene_layout, lo, off->scene_output);
	output_arrange(off);
}

static void new_output(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, new_output);
	struct wlr_output *wlr_output = data;

	wlr_output_init_render(wlr_output, server->allocator, server->renderer);

	/* The user's saved setup (Settings > Display), else the preferred mode:
	 * normally the native resolution at its highest refresh rate. */
	struct ul_output_conf conf;
	char id[256];
	output_identity(wlr_output, id, sizeof(id));
	bool have_conf = config_output_lookup(wlr_output->name, id, &conf);
	bool enabled = !have_conf || conf.enabled;

	struct wlr_output_state state;
	wlr_output_state_init(&state);
	wlr_output_state_set_enabled(&state, enabled);
	/* Default: the native (preferred) resolution at its highest refresh rate. Many high-refresh
	 * monitors mark their 60 Hz timing as preferred. */
	struct wlr_output_mode *mode = wlr_output_preferred_mode(wlr_output);
	if (mode) {
		struct wlr_output_mode *m;
		wl_list_for_each(m, &wlr_output->modes, link) {
			if (m->width == mode->width && m->height == mode->height && m->refresh > mode->refresh) {
				mode = m;
			}
		}
	}
	if (enabled && have_conf && conf.width > 0) {
		struct wlr_output_mode *m, *best = NULL;
		wl_list_for_each(m, &wlr_output->modes, link) {
			if (m->width != conf.width || m->height != conf.height) continue;
			if (conf.refresh_hz > 0) {
				if (fabs(m->refresh / 1000.0 - conf.refresh_hz) < 0.5 &&
						(!best || fabs(m->refresh / 1000.0 - conf.refresh_hz) <
						fabs(best->refresh / 1000.0 - conf.refresh_hz))) {
					best = m;
				}
			} else if (!best || m->refresh > best->refresh) {
				best = m;
			}
		}
		if (best) {
			mode = best;
		} else if (wl_list_empty(&wlr_output->modes)) {
			/* Nested/headless outputs have no mode list. */
			mode = NULL;
			wlr_output_state_set_custom_mode(&state, conf.width, conf.height,
				(int)(conf.refresh_hz * 1000));
		}
	}
	if (enabled && mode) {
		wlr_output_state_set_mode(&state, mode);
	}
	if (enabled && have_conf) {
		if (conf.scale > 0) wlr_output_state_set_scale(&state, conf.scale);
		wlr_output_state_set_transform(&state, conf.transform);
	}
	if (!wlr_output_commit_state(wlr_output, &state) && have_conf && enabled) {
		/* A saved mode the monitor no longer takes: fall back to defaults. */
		wlr_log(WLR_ERROR, "Output %s rejected displays.conf; using its preferred mode",
			wlr_output->name);
		wlr_output_state_finish(&state);
		wlr_output_state_init(&state);
		wlr_output_state_set_enabled(&state, true);
		if ((mode = wlr_output_preferred_mode(wlr_output))) {
			wlr_output_state_set_mode(&state, mode);
		}
		wlr_output_commit_state(wlr_output, &state);
	}
	wlr_output_state_finish(&state);
	bool dark = enabled && !wlr_output->enabled;

	struct ul_output *output = calloc(1, sizeof(*output));
	output->server = server;
	output->wlr_output = wlr_output;
	wlr_output->data = output;
	for (int i = 0; i < 4; i++) {
		wl_list_init(&output->layer_surfaces[i]);
	}

	output->frame.notify = output_frame;
	wl_signal_add(&wlr_output->events.frame, &output->frame);
	output->request_state.notify = output_request_state;
	wl_signal_add(&wlr_output->events.request_state, &output->request_state);
	output->destroy.notify = output_destroy;
	wl_signal_add(&wlr_output->events.destroy, &output->destroy);
	wl_list_insert(&server->outputs, &output->link);

	output->vrr_always = have_conf && conf.adaptive_sync;
	output->primary = have_conf && conf.primary;
	output->watch.fresh_ns = mono_ns();
	if (dark) {
		/* Not up (it happens right after sleep): output_watch keeps trying. */
		wlr_log(WLR_ERROR, "Output %s did not start; will retry", wlr_output->name);
		output->watch.dark = output->watch.stalled = true;
		output->watch.mode = mode;
		output->watch.scale = have_conf ? conf.scale : 0;
		output->watch.transform = have_conf ? conf.transform : WL_OUTPUT_TRANSFORM_NORMAL;
		if (have_conf && conf.width > 0) {
			output->watch.width = conf.width;
			output->watch.height = conf.height;
			output->watch.refresh = (int)(conf.refresh_hz * 1000);
		}
	}
	output->scene_output = wlr_scene_output_create(server->scene, wlr_output);
	output->blur = wlr_scene_optimized_blur_create(server->blur_layer, 0, 0);
	if (!enabled) {
		wlr_log(WLR_INFO, "Output %s: disabled (displays.conf)", wlr_output->name);
		output->conf_off = true;   /* output_ensure_one may still switch it on */
		return;
	}
	struct wlr_output_layout_output *layout_output = have_conf && conf.has_pos ?
		wlr_output_layout_add(server->output_layout, wlr_output, conf.x, conf.y) :
		wlr_output_layout_add_auto(server->output_layout, wlr_output);
	wlr_scene_output_layout_add_output(server->scene_layout, layout_output,
		output->scene_output);

	wlr_log(WLR_INFO, "Output %s: %dx%d @ %.2f Hz, adaptive sync %s",
		wlr_output->name, wlr_output->width, wlr_output->height,
		wlr_output->refresh / 1000.0,
		wlr_output->adaptive_sync_supported ? "supported" : "not supported");

	output_arrange(output);
	output_restore_views(server);
}

/* ---- monitors that stay black -------------------------------------------
 *
 * After sleep NVIDIA's driver can fail to start a monitor yet report success ("Failed to apply
 * atomic modeset. Error code: -11" in the kernel log): the commit returns 0, but the "frame
 * shown" event never comes. wlroots waits for it before drawing again, so the monitor stays
 * black for good. Nothing fails that could be retried, hence this check: an output still waiting
 * for the same frame several checks in a row is switched off and on again, which makes the
 * driver drop the stuck frame. Counting checks rather than time matters: starting one monitor
 * can block this loop for seconds while the others' events are merely queued. */
#define WATCH_MS 500
#define WATCH_FRESH_NS (60 * (int64_t)1000000000) /* "just came up", and when tries are forgotten */
#define WATCH_TICKS_FRESH 3  /* 1.5 s */
#define WATCH_TICKS 10       /* 5 s: a game can keep the GPU from finishing a frame for a while */
#define WATCH_TRIES 8

static bool output_power_off(struct ul_output *output) {
	struct wlr_output_state state;
	wlr_output_state_init(&state);
	wlr_output_state_set_enabled(&state, false);
	bool ok = wlr_output_commit_state(output->wlr_output, &state);
	wlr_output_state_finish(&state);
	return ok;
}

/* On, as it was, or with the settings new_output meant to use if it never came up. */
static bool output_power_on(struct ul_output *output) {
	struct wlr_output *wlr_output = output->wlr_output;
	struct wlr_output_mode *mode = wlr_output->current_mode;
	int width = wlr_output->width, height = wlr_output->height, refresh = wlr_output->refresh;
	struct wlr_output_state state;
	wlr_output_state_init(&state);
	wlr_output_state_set_enabled(&state, true);
	if (width <= 0) {   /* never came up */
		mode = output->watch.mode;
		width = output->watch.width;
		height = output->watch.height;
		refresh = output->watch.refresh;
		if (output->watch.scale > 0) wlr_output_state_set_scale(&state, output->watch.scale);
		wlr_output_state_set_transform(&state, output->watch.transform);
	}
	if (!mode) mode = wlr_output_preferred_mode(wlr_output);
	if (mode) {
		wlr_output_state_set_mode(&state, mode);
	} else if (width > 0) {
		wlr_output_state_set_custom_mode(&state, width, height, refresh);
	}
	bool ok = wlr_output_commit_state(wlr_output, &state);
	wlr_output_state_finish(&state);
	output->watch.dark = !ok;
	output->watch.ticks = 0;
	output->watch.commit_failed = false;
	if (!ok) {
		output->watch.stalled = true;
		return false;
	}
	output_arrange(output);
	output_refresh_blur(output, true);
	wlr_damage_ring_add_whole(&output->scene_output->damage_ring);
	wlr_output_schedule_frame(wlr_output);
	return true;
}

static void output_restart(struct ul_output *output, const char *why) {
	const char *name = output->wlr_output->name;
	int64_t t0 = mono_ns();
	output->watch.tries++;
	wlr_log(WLR_ERROR, "Output %s: %s; restarting it (try %d of %d)", name, why,
		output->watch.tries, WATCH_TRIES);
	output->watch.stalled = true;   /* until its next frame event */
	if (output->wlr_output->enabled && !output_power_off(output)) {
		wlr_log(WLR_ERROR, "Output %s: could not switch it off", name);
	}
	bool ok = output_power_on(output);
	output->watch.tried_ns = mono_ns();
	/* 1, 2, 4 ... 8 s between tries */
	output->watch.wait = 2 << (output->watch.tries < 4 ? output->watch.tries - 1 : 3);
	wlr_log(ok ? WLR_INFO : WLR_ERROR, "Output %s: %s after %d ms", name,
		ok ? "switched on" : "still refused", (int)((output->watch.tried_ns - t0) / 1000000));
	if (ok) output_restore_views(output->server);
}

/* Is something wrong with this monitor, long enough to act on it? */
static const char *output_stuck(struct ul_output *output, int64_t now) {
	struct wlr_output *wlr_output = output->wlr_output;
	if (output->watch.dark) return "it did not start";
	if (!wlr_output->enabled) return NULL;   /* off on purpose */
	bool lost = wlr_output->frame_pending && wlr_output->commit_seq == output->watch.seq;
	output->watch.seq = wlr_output->commit_seq;
	if (!lost && !output->watch.commit_failed) {
		output->watch.ticks = 0;
		if (output->watch.tries && now - output->watch.tried_ns > WATCH_FRESH_NS) {
			output->watch.tries = 0;
			output->watch.gave_up = false;
		}
		return NULL;
	}
	output->watch.ticks++;
	bool fresh = now - output->watch.fresh_ns < WATCH_FRESH_NS || output->watch.tries;
	if (output->watch.ticks < (fresh ? WATCH_TICKS_FRESH : WATCH_TICKS)) {
		if (!lost) wlr_output_schedule_frame(wlr_output);   /* refused: try the frame again */
		return NULL;
	}
	output->watch.stalled = true;
	return lost ? "its last frame was never shown" : "the driver keeps refusing frames";
}

static int output_watch(void *data) {
	struct ul_server *server = data;
	int64_t now = mono_ns();
	struct ul_output *output;
	wl_list_for_each(output, &server->outputs, link) {
		if (server->sleeping || !server->session->active) break;
		if (!wlr_output_is_drm(output->wlr_output)) continue;
		if (output->watch.wait > 0) output->watch.wait--;
		const char *why = output_stuck(output, now);
		if (!why || output->watch.wait > 0 || output->watch.gave_up) continue;
		if (output->watch.tries >= WATCH_TRIES) {
			output->watch.gave_up = true;
			wlr_log(WLR_ERROR, "Output %s: giving up, %s", output->wlr_output->name, why);
			continue;
		}
		output_restart(output, why);
		break;   /* it may have taken seconds: let the other monitors' events in first */
	}
	wl_event_source_timer_update(server->watch_timer, WATCH_MS);
	return 0;
}

/* Before the PC sleeps, while the graphics card is still ours: once it is suspending, another
 * console takes over and wlroots can no longer switch anything off. */
void output_sleep(struct ul_server *server) {
	server->sleeping = true;
	/* Every window remembers its monitor: they all go away and come back one by one. */
	struct ul_view *view;
	wl_list_for_each(view, &server->views, link) {
		if ((!view->mapped && !view->minimized) || view->displaced) continue;
		struct ul_output *home = output_at(server, view->x + view->width / 2.0,
			view->y + view->height / 2.0);
		if (!home || !in_layout(home)) continue;
		view->displaced = true;
		snprintf(view->home_output, sizeof(view->home_output), "%s", home->wlr_output->name);
		view->home_dx = view->x - home->full_area.x;
		view->home_dy = view->y - home->full_area.y;
		view->home_sdx = view->saved.x - home->full_area.x;
		view->home_sdy = view->saved.y - home->full_area.y;
	}
	struct ul_output *output;
	wl_list_for_each(output, &server->outputs, link) {
		if (!output->wlr_output->enabled) continue;
		int64_t t0 = mono_ns();
		output->slept = output_power_off(output);
		wlr_log(output->slept ? WLR_INFO : WLR_ERROR, "Sleep: output %s %s (%d ms)",
			output->wlr_output->name, output->slept ? "off" : "could not be switched off",
			(int)((mono_ns() - t0) / 1000000));
	}
}

/* Awake again. Usually the monitors were taken away and announced anew (new_output) by now or
 * will be in a moment; the ones still here (sleep was called off) are switched back on. */
void output_wake(struct ul_server *server) {
	server->sleeping = false;
	struct ul_output *output;
	wl_list_for_each(output, &server->outputs, link) {
		output->watch.fresh_ns = mono_ns();
		output->watch.tries = 0;
		output->watch.gave_up = false;
		if (!output->slept) continue;
		output->slept = false;
		bool ok = output_power_on(output);
		wlr_log(ok ? WLR_INFO : WLR_ERROR, "Wake: output %s %s", output->wlr_output->name,
			ok ? "on" : "did not start; will retry");
	}
	output_restore_views(server);
	if (!wl_list_empty(&server->outputs)) output_ensure_one(server);
}

/* ---- wlr-output-management ---------------------------------------------- */

/* Publish the current layout (modes, positions, scale...) to clients. */
static void update_output_manager(struct ul_server *server) {
	struct wlr_output_configuration_v1 *config = wlr_output_configuration_v1_create();
	struct ul_output *output;
	wl_list_for_each(output, &server->outputs, link) {
		struct wlr_output_configuration_head_v1 *head =
			wlr_output_configuration_head_v1_create(config, output->wlr_output);
		struct wlr_box box;
		wlr_output_layout_get_box(server->output_layout, output->wlr_output, &box);
		head->state.enabled = output->wlr_output->enabled && !wlr_box_empty(&box);
		head->state.x = box.x;
		head->state.y = box.y;
	}
	wlr_output_manager_v1_set_configuration(server->output_manager, config);
}

static void apply_output_config(struct ul_server *server,
		struct wlr_output_configuration_v1 *config, bool test_only) {
	size_t len = 0;
	struct wlr_backend_output_state *states =
		wlr_output_configuration_v1_build_state(config, &len);
	bool ok = states != NULL;
	/* Before the commit: a monitor being switched off is still enabled here, so its windows
	 * know which one they were on (and can go back when it returns). */
	if (ok && !test_only) output_remember_layout(server);
	if (ok) {
		ok = test_only ? wlr_backend_test(server->backend, states, len) :
			wlr_backend_commit(server->backend, states, len);
	}
	if (!ok) server->relayout = false;
	if (ok && !test_only) {
		struct wlr_output_configuration_head_v1 *head;
		wl_list_for_each(head, &config->heads, link) {
			struct wlr_output *wlr_output = head->state.output;
			struct ul_output *output = wlr_output->data;
			if (!output) continue;
			output->vrr_always = head->state.enabled && head->state.adaptive_sync_enabled;
			/* On or off as asked: nothing left to retry. */
			memset(&output->watch, 0, sizeof(output->watch));
			output->watch.fresh_ns = mono_ns();
			output->slept = false;
			if (head->state.enabled) {
				struct wlr_output_layout_output *lo = wlr_output_layout_add(
					server->output_layout, wlr_output, head->state.x, head->state.y);
				wlr_scene_output_layout_add_output(server->scene_layout, lo,
					output->scene_output);
			} else {
				wlr_output_layout_remove(server->output_layout, wlr_output);
			}
		}
		wl_list_for_each(head, &config->heads, link) {
			struct ul_output *output = head->state.output->data;
			if (output && head->state.enabled) {
				output_arrange(output);
			}
		}
		output_relocate_views(server, NULL);
	}
	for (size_t i = 0; i < len; i++) {
		wlr_output_state_finish(&states[i].base);
	}
	free(states);
	if (ok) {
		wlr_output_configuration_v1_send_succeeded(config);
	} else {
		wlr_output_configuration_v1_send_failed(config);
	}
	wlr_output_configuration_v1_destroy(config);
	update_output_manager(server);
}

static void output_manager_apply(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, output_apply);
	apply_output_config(server, data, false);
}

static void output_manager_test(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, output_test);
	apply_output_config(server, data, true);
}

static void layout_change(struct wl_listener *listener, void *data) {
	struct ul_server *server = wl_container_of(listener, server, layout_change);
	update_output_manager(server);
	xwayland_sync_primary(server);
}

void output_finish(struct ul_server *server) {
	wl_list_remove(&server->output_apply.link);
	wl_list_remove(&server->output_test.link);
	wl_list_remove(&server->layout_change.link);
	if (server->watch_timer) {
		wl_event_source_remove(server->watch_timer);
		server->watch_timer = NULL;
	}
}

void output_init(struct ul_server *server) {
	wl_list_init(&server->outputs);
	server->output_layout = wlr_output_layout_create(server->display);
	server->output_manager = wlr_output_manager_v1_create(server->display);
	server->output_apply.notify = output_manager_apply;
	wl_signal_add(&server->output_manager->events.apply, &server->output_apply);
	server->output_test.notify = output_manager_test;
	wl_signal_add(&server->output_manager->events.test, &server->output_test);
	server->layout_change.notify = layout_change;
	wl_signal_add(&server->output_layout->events.change, &server->layout_change);
	server->new_output.notify = new_output;
	wl_signal_add(&server->backend->events.new_output, &server->new_output);
	if (server->session) {   /* real monitors, not a nested window */
		server->watch_timer = wl_event_loop_add_timer(
			wl_display_get_event_loop(server->display), output_watch, server);
		wl_event_source_timer_update(server->watch_timer, WATCH_MS);
	}
}
