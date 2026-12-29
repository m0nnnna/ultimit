/*
 * decoration.c: Altimit-style window chrome. A frosted-glass titlebar and frame with the
 * accent square, the window title in the display face, the app id as a mono
 * subtitle, the [ _ ] [ □ ] [ × ] buttons (which light up under the cursor, close in red), a
 * glass frame with a faint 1px edge and a soft shadow. Accent corner brackets mark the window
 * with focus and fade in and out with it: all four, or top-left and bottom-right only with
 * [effects] focus_brackets = false. [effects] focus_glow = true adds a soft accent glow.
 * Client-side-decorated windows keep the frame, brackets, glow and shadow but get no titlebar.
 */

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <cairo.h>
#include <math.h>
#include <drm_fourcc.h>
#include <wlr/render/wlr_texture.h>
#include <pango/pangocairo.h>
#include <scenefx/types/fx/clipped_region.h>
#include <scenefx/types/fx/corner_location.h>
#include <wlr/interfaces/wlr_buffer.h>
#include "motion.h"
#include "server.h"
#include "theme.h"

static const float color_shadow[4] = UL_COLOR_SHADOW;

/* Scene rects take premultiplied colors; everything here and in the skin is straight RGBA. */
static void rect_color(struct wlr_scene_rect *rect, const float c[4]) {
	wlr_scene_rect_set_color(rect, (float[4]){ c[0] * c[3], c[1] * c[3], c[2] * c[3], c[3] });
}

static float mix(float a, float b, float t) {
	return a + (b - a) * t;
}

/* ---- skin ---------------------------------------------------------------- */

void skin_init(struct ul_skin *skin) {
	*skin = (struct ul_skin){
		.panel = UL_COLOR_PANEL, .panel_dim = UL_COLOR_PANEL_DIM,
		.fg = UL_COLOR_FG, .dim = UL_COLOR_DIM,
		.line = UL_COLOR_LINE, .line_strong = UL_COLOR_LINE_STRONG,
		.accent = UL_COLOR_ACCENT, .accent_dim = UL_COLOR_ACCENT_DIM,
		.bad = UL_COLOR_BAD, .hl = UL_COLOR_HL,
		.title_font = "",
	};
}

/* "#rrggbb" or "#rrggbbaa" (the # is optional). */
static bool parse_color(const char *s, float out[4]) {
	if (*s == '#') {
		s++;
	}
	size_t n = strlen(s);
	unsigned v[4] = { 0, 0, 0, 255 };
	if ((n != 6 && n != 8) || strspn(s, "0123456789abcdefABCDEF") != n) {
		return false;
	}
	for (size_t i = 0; i < n / 2; i++) {
		char hex[3] = { s[2 * i], s[2 * i + 1], 0 };
		v[i] = strtoul(hex, NULL, 16);
	}
	for (int i = 0; i < 4; i++) {
		out[i] = v[i] / 255.0f;
	}
	return true;
}

/* args: PANEL FG DIM LINE LINE_STRONG ACCENT BAD [HL], as hex colors. The unfocused
 * panel and the dim accent are derived. Leaves *skin alone on bad input. */
bool skin_parse(struct ul_skin *skin, const char *args) {
	char tok[7][16] = {{0}};
	int used = 0;
	if (sscanf(args, "%15s %15s %15s %15s %15s %15s %15s%n",
			tok[0], tok[1], tok[2], tok[3], tok[4], tok[5], tok[6], &used) != 7) {
		return false;
	}
	struct ul_skin k;
	float *dst[7] = { k.panel, k.fg, k.dim, k.line, k.line_strong, k.accent, k.bad };
	for (int i = 0; i < 7; i++) {
		if (!parse_color(tok[i], dst[i])) {
			return false;
		}
	}
	/* Optional 8th color: the top highlight. Anything else there is the font family. */
	memcpy(k.hl, skin->hl, sizeof(k.hl));
	{
		const char *p = args + used;
		while (*p == ' ' || *p == '\t') p++;
		char hl[16];
		int hn = 0;
		if (sscanf(p, "%15s%n", hl, &hn) == 1 && parse_color(hl, k.hl)) {
			used += (int)(p - (args + used)) + hn;
		}
	}
	k.gloss = skin->gloss;	/* set on its own by the "chrome-gloss" command */
	memcpy(k.panel_dim, k.panel, sizeof(k.panel_dim));
	k.panel_dim[3] *= 0.875f;
	memcpy(k.accent_dim, k.accent, sizeof(k.accent_dim));
	k.accent_dim[3] = 0.22f;
	/* Optional rest of the line: the title font family ("Space Grotesk"). */
	const char *fam = args + used;
	while (*fam == ' ' || *fam == '\t') fam++;
	size_t n = strcspn(fam, "\r\n");
	while (n > 0 && (fam[n - 1] == ' ' || fam[n - 1] == '\t')) n--;
	if (n >= sizeof(k.title_font) || strchr(fam, ',') || strchr(fam, '"')) {
		n = 0;	/* too long or odd: keep Michroma */
	}
	memcpy(k.title_font, fam, n);
	k.title_font[n] = '\0';
	*skin = k;
	return true;
}

/* Redraw every window's chrome, e.g. after a skin change. */
/* The glass of one window's frame and titlebar follows the shell's effects level (server.blur_off). */
void decoration_update_blur(struct ul_view *view) {
	struct ul_decoration *deco = &view->deco;
	bool on = !view->server->blur_off;
	for (int i = 0; i < 4; i++) {
		wlr_scene_rect_set_backdrop_blur(deco->glass[i], on);
		wlr_scene_rect_set_backdrop_blur_optimized(deco->glass[i], on);
	}
	wlr_scene_buffer_set_backdrop_blur(deco->titlebar, on);
	wlr_scene_buffer_set_backdrop_blur_optimized(deco->titlebar, on);
}

void decoration_restyle_all(struct ul_server *server) {
	struct ul_view *view;
	wl_list_for_each(view, &server->views, link) {
		view->deco.drawn_width = -1;
		decoration_update(view);
	}
}

static void hover_start(struct ul_view *view);

/* Track which titlebar button the cursor is over (view NULL or button -1 for
 * none) and fade the buttons that changed. */
void decoration_set_hover(struct ul_server *server, struct ul_view *view, int button) {
	if (!view || button < 0) {
		view = NULL;
		button = -1;
	}
	struct ul_view *prev = server->hover_view;
	if (prev == view && (!view || view->deco.hover == button)) {
		return;
	}
	server->hover_view = view;
	if (prev && prev != view) {
		prev->deco.hover = -1;
		hover_start(prev);
	}
	if (view) {
		view->deco.hover = button;
		hover_start(view);
	}
}

/* ---- a wlr_buffer backed by a cairo image surface ------------------------ */

struct cairo_buffer {
	struct wlr_buffer base;
	cairo_surface_t *surface;
};

static void cairo_buffer_destroy(struct wlr_buffer *wlr_buffer) {
	struct cairo_buffer *buffer = wl_container_of(wlr_buffer, buffer, base);
	cairo_surface_destroy(buffer->surface);
	free(buffer);
}

static bool cairo_buffer_begin_data_ptr_access(struct wlr_buffer *wlr_buffer,
		uint32_t flags, void **data, uint32_t *format, size_t *stride) {
	struct cairo_buffer *buffer = wl_container_of(wlr_buffer, buffer, base);
	if (flags & WLR_BUFFER_DATA_PTR_ACCESS_WRITE) {
		return false;
	}
	*data = cairo_image_surface_get_data(buffer->surface);
	*format = DRM_FORMAT_ARGB8888;
	*stride = cairo_image_surface_get_stride(buffer->surface);
	return true;
}

static void cairo_buffer_end_data_ptr_access(struct wlr_buffer *wlr_buffer) {
}

static const struct wlr_buffer_impl cairo_buffer_impl = {
	.destroy = cairo_buffer_destroy,
	.begin_data_ptr_access = cairo_buffer_begin_data_ptr_access,
	.end_data_ptr_access = cairo_buffer_end_data_ptr_access,
};

/* ---- titlebar drawing ---------------------------------------------------- */

static void set_source(cairo_t *cr, const float c[4]) {
	cairo_set_source_rgba(cr, c[0], c[1], c[2], c[3]);
}

static int text_width(PangoLayout *layout) {
	int w, h;
	pango_layout_get_pixel_size(layout, &w, &h);
	return w;
}

static void draw_text(cairo_t *cr, PangoLayout *layout, double x, int bar_h) {
	int w, h;
	pango_layout_get_pixel_size(layout, &w, &h);
	cairo_move_to(cr, x, (bar_h - h) / 2.0);
	pango_cairo_show_layout(cr, layout);
}

/* Copy a texture into a new CPU buffer (the caller drops it): for window
 * snapshots whose client buffer the scene has already let go of. */
struct wlr_buffer *buffer_from_texture(struct wlr_texture *texture) {
	if (!texture || texture->width <= 0 || texture->height <= 0) {
		return NULL;
	}
	cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32,
		texture->width, texture->height);
	if (cairo_surface_status(surface) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(surface);
		return NULL;
	}
	cairo_surface_flush(surface);
	bool ok = wlr_texture_read_pixels(texture, &(struct wlr_texture_read_pixels_options){
		.data = cairo_image_surface_get_data(surface),
		.format = DRM_FORMAT_ARGB8888,
		.stride = cairo_image_surface_get_stride(surface),
	});
	if (!ok) {
		cairo_surface_destroy(surface);
		return NULL;
	}
	cairo_surface_mark_dirty(surface);
	struct cairo_buffer *buffer = calloc(1, sizeof(*buffer));
	buffer->surface = surface;
	wlr_buffer_init(&buffer->base, &cairo_buffer_impl, texture->width, texture->height);
	return &buffer->base;
}

static void set_letter_spacing(PangoLayout *layout, double px) {
	PangoAttrList *attrs = pango_attr_list_new();
	pango_attr_list_insert(attrs, pango_attr_letter_spacing_new((int)(px * PANGO_SCALE)));
	pango_layout_set_attributes(layout, attrs);
	pango_attr_list_unref(attrs);
}

/* Draw the titlebar into a new buffer (the caller drops it). Left to right:
 * accent square, title, the app id as a dim mono subtitle, a rule fading out
 * toward the buttons. */
struct wlr_buffer *decoration_titlebar_buffer(struct ul_view *view) {
	struct ul_decoration *deco = &view->deco;
	const struct ul_skin *k = &view->server->skin;
	int width = view->width + 2 * UL_BORDER;
	int height = UL_TITLEBAR_H;
	if (width <= 0) {
		return NULL;
	}
	bool focused = view->server->focused_view == view;

	cairo_surface_t *surface =
		cairo_image_surface_create(CAIRO_FORMAT_ARGB32, width, height);
	cairo_t *cr = cairo_create(surface);

	cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
	set_source(cr, focused ? k->panel : k->panel_dim);
	cairo_paint(cr);
	cairo_set_operator(cr, CAIRO_OPERATOR_OVER);

	/* Light from above (docs/design/polish.md): a soft sheen, the fill 4% darker toward the
	 * bottom, and a 1px highlight just inside the outline, fading out over the outer 15% of
	 * the width at each end. Drawn into the cached buffer, so idle windows pay nothing. */
	{
		cairo_pattern_t *sheen = cairo_pattern_create_linear(0, 0, 0, height);
		cairo_pattern_add_color_stop_rgba(sheen, 0, 0, 0, 0, 0);
		cairo_pattern_add_color_stop_rgba(sheen, 1, 0, 0, 0, UL_SHEEN);
		cairo_set_source(cr, sheen);
		cairo_paint(cr);
		cairo_pattern_destroy(sheen);

		const float *h = k->hl;
		float ha = h[3] * (focused ? 1.0f : 0.6f);
		cairo_pattern_t *hl = cairo_pattern_create_linear(0, 0, width, 0);
		cairo_pattern_add_color_stop_rgba(hl, 0, h[0], h[1], h[2], 0);
		cairo_pattern_add_color_stop_rgba(hl, UL_HL_FADE, h[0], h[1], h[2], ha);
		cairo_pattern_add_color_stop_rgba(hl, 1 - UL_HL_FADE, h[0], h[1], h[2], ha);
		cairo_pattern_add_color_stop_rgba(hl, 1, h[0], h[1], h[2], 0);
		cairo_set_source(cr, hl);
		cairo_rectangle(cr, 0, 1, width, 1);
		cairo_fill(cr);
		cairo_pattern_destroy(hl);
	}

	/* Ultimit Vista gloss: the upper half of the titlebar is lit glass with a hard step where
	 * it ends, the lower half falls into shade, and a thread of accent light runs along the foot. */
	if (k->gloss) {
		double split = height * 0.48;
		double a = focused ? 1.0 : 0.6;
		cairo_pattern_t *lit = cairo_pattern_create_linear(0, 0, 0, split);
		cairo_pattern_add_color_stop_rgba(lit, 0, 1, 1, 1, 0.20 * a);
		cairo_pattern_add_color_stop_rgba(lit, 1, 1, 1, 1, 0.07 * a);
		cairo_set_source(cr, lit);
		cairo_rectangle(cr, 0, 0, width, split);
		cairo_fill(cr);
		cairo_pattern_destroy(lit);
		cairo_pattern_t *shade = cairo_pattern_create_linear(0, split, 0, height);
		cairo_pattern_add_color_stop_rgba(shade, 0, 0, 0, 0, 0);
		cairo_pattern_add_color_stop_rgba(shade, 1, 0, 0, 0, 0.18 * a);
		cairo_set_source(cr, shade);
		cairo_rectangle(cr, 0, split, width, height - split);
		cairo_fill(cr);
		cairo_pattern_destroy(shade);
		/* slanted streaks in the glass */
		const double sx[3] = { 0.22, 0.31, 0.68 }, sw[3] = { 60, 14, 90 }, sa[3] = { 0.05, 0.06, 0.035 };
		for (int i = 0; i < 3; i++) {
			double x0 = width * sx[i];
			cairo_pattern_t *st = cairo_pattern_create_linear(x0, 0, x0 + sw[i], 0);
			cairo_pattern_add_color_stop_rgba(st, 0, 1, 1, 1, 0);
			cairo_pattern_add_color_stop_rgba(st, 0.5, 1, 1, 1, sa[i] * a);
			cairo_pattern_add_color_stop_rgba(st, 1, 1, 1, 1, 0);
			cairo_set_source(cr, st);
			cairo_move_to(cr, x0, height);
			cairo_line_to(cr, x0 + sw[i], height);
			cairo_line_to(cr, x0 + sw[i] + height * 0.55, 0);
			cairo_line_to(cr, x0 + height * 0.55, 0);
			cairo_close_path(cr);
			cairo_fill(cr);
			cairo_pattern_destroy(st);
		}
		if (focused) {
			cairo_pattern_t *foot = cairo_pattern_create_linear(0, 0, width, 0);
			const float *ac = k->accent;
			cairo_pattern_add_color_stop_rgba(foot, 0, ac[0], ac[1], ac[2], 0);
			cairo_pattern_add_color_stop_rgba(foot, 0.3, ac[0], ac[1], ac[2], 0.55);
			cairo_pattern_add_color_stop_rgba(foot, 0.7, ac[0], ac[1], ac[2], 0.55);
			cairo_pattern_add_color_stop_rgba(foot, 1, ac[0], ac[1], ac[2], 0);
			cairo_set_source(cr, foot);
			cairo_rectangle(cr, 0, height - 1, width, 1);
			cairo_fill(cr);
			cairo_pattern_destroy(foot);
		}
	}

	/* Buttons, laid out from the right edge: minimize, maximize (restore when
	 * maximized), close as small drawn icons. Each hit cell is the titlebar's
	 * full height; the hovered one gets a box with accent corner brackets
	 * (close: red), as in the shell. */
	int x = width - 8;
	double by = (height - UL_BUTTON_H) / 2.0;
	double g = UL_BUTTON_GLYPH;
	cairo_set_line_width(cr, 1.5);
	cairo_set_line_cap(cr, CAIRO_LINE_CAP_SQUARE);
	for (int i = 2; i >= 0; i--) {
		x -= UL_BUTTON_W;
		deco->button_x[i] = x;
		deco->button_w[i] = UL_BUTTON_W;
		float hv = (float)ul_ease_out_cubic(deco->hover_level[i]); /* 0 idle .. 1 lit */
		bool hot = hv > 0;
		const float *tint = i == 2 ? k->bad : k->fg;
		double bx = x + 2, bw = UL_BUTTON_W - 4;
		if (k->gloss) {
			/* Glass caption buttons: chamfered (top-left / bottom-right), lit upper half,
			 * light rim, dark edge. Close is red glass; hover wakes a glow from the foot. */
			double gx = x + 1, gw = UL_BUTTON_W - 2, gy = by - 1, gh = UL_BUTTON_H + 2, c = 4;
			double fa = focused ? 1.0 : 0.6;
			cairo_new_path(cr);
			cairo_move_to(cr, gx + c, gy);
			cairo_line_to(cr, gx + gw, gy);
			cairo_line_to(cr, gx + gw, gy + gh - c);
			cairo_line_to(cr, gx + gw - c, gy + gh);
			cairo_line_to(cr, gx, gy + gh);
			cairo_line_to(cr, gx, gy + c);
			cairo_close_path(cr);
			cairo_path_t *shape = cairo_copy_path(cr);
			if (i == 2) {
				cairo_pattern_t *body = cairo_pattern_create_linear(0, gy, 0, gy + gh);
				cairo_pattern_add_color_stop_rgba(body, 0, 0.85, 0.38, 0.32, 0.95 * fa);
				cairo_pattern_add_color_stop_rgba(body, 0.5, 0.70, 0.16, 0.12, 0.95 * fa);
				cairo_pattern_add_color_stop_rgba(body, 1, mix(0.80f, 0.98f, hv), mix(0.22f, 0.35f, hv), mix(0.15f, 0.22f, hv), 0.95 * fa);
				cairo_set_source(cr, body);
				cairo_pattern_destroy(body);
			} else {
				cairo_set_source_rgba(cr, 0.02, 0.06, 0.11, mix(0.35f, 0.55f, hv));
			}
			cairo_fill_preserve(cr);
			if (hot) {
				const float *gc = i == 2 ? k->bad : k->accent;
				cairo_pattern_t *glow = cairo_pattern_create_radial(gx + gw / 2, gy + gh * 1.1, 0, gx + gw / 2, gy + gh * 1.1, gh * 1.1);
				cairo_pattern_add_color_stop_rgba(glow, 0, gc[0], gc[1], gc[2], 0.75 * hv);
				cairo_pattern_add_color_stop_rgba(glow, 1, gc[0], gc[1], gc[2], 0);
				cairo_set_source(cr, glow);
				cairo_fill_preserve(cr);
				cairo_pattern_destroy(glow);
			}
			cairo_set_source_rgba(cr, 0, 0, 0, 0.6);
			cairo_set_line_width(cr, 1);
			cairo_stroke(cr);
			cairo_save(cr);
			cairo_append_path(cr, shape);
			cairo_clip(cr);
			cairo_pattern_t *cap = cairo_pattern_create_linear(0, gy, 0, gy + gh * 0.5);
			cairo_pattern_add_color_stop_rgba(cap, 0, 1, 1, 1, 0.42 * fa);
			cairo_pattern_add_color_stop_rgba(cap, 1, 1, 1, 1, 0.10 * fa);
			cairo_set_source(cr, cap);
			cairo_rectangle(cr, gx, gy, gw, gh * 0.5);
			cairo_fill(cr);
			cairo_pattern_destroy(cap);
			cairo_append_path(cr, shape);
			cairo_set_source_rgba(cr, 1, 1, 1, 0.28 * fa);
			cairo_set_line_width(cr, 2);
			cairo_stroke(cr);	/* clipped: only the inner 1px shows, the light rim */
			cairo_restore(cr);
			cairo_path_destroy(shape);
			cairo_set_line_width(cr, 1.5);
		} else if (hot) {
			cairo_set_source_rgba(cr, tint[0], tint[1], tint[2], (i == 2 ? 0.30 : 0.16) * hv);
			cairo_rectangle(cr, bx, by, bw, UL_BUTTON_H);
			cairo_fill(cr);
			/* Corner brackets: top-left and bottom-right, like the window frame's. */
			const float *mark = i == 2 ? k->bad : k->accent;
			cairo_set_source_rgba(cr, mark[0], mark[1], mark[2], mark[3] * hv);
			const double l = 5, t = 1.5;
			cairo_rectangle(cr, bx, by, l, t);
			cairo_rectangle(cr, bx, by, t, l);
			cairo_rectangle(cr, bx + bw - l, by + UL_BUTTON_H - t, l, t);
			cairo_rectangle(cr, bx + bw - t, by + UL_BUTTON_H - l, t, l);
			cairo_fill(cr);
		}
		/* Icon, centered on whole pixels so 1.5px strokes stay crisp. */
		double cx = (int)(x + UL_BUTTON_W / 2.0), cy = (int)(height / 2.0);
		double x0 = cx - g / 2 + 0.25, y0 = cy - g / 2 + 0.25;
		const float *ic = focused ? k->fg : k->dim;
		cairo_set_source_rgba(cr, mix(ic[0], tint[0], hv), mix(ic[1], tint[1], hv),
			mix(ic[2], tint[2], hv), mix(0.75f, 1.0f, hv));
		if (k->gloss) {	/* glyphs on glass: white, the close glyph always */
			cairo_set_source_rgba(cr, 1, 1, 1, focused ? 0.95 : mix(0.6f, 0.95f, hv));
		}
		if (i == 0) {
			cairo_move_to(cr, x0, y0 + g - 1);
			cairo_line_to(cr, x0 + g, y0 + g - 1);
		} else if (i == 1 && view->maximized) {
			/* restore: two overlapping squares */
			cairo_rectangle(cr, x0, y0 + 3, g - 3, g - 3);
			cairo_move_to(cr, x0 + 3, y0 + 3);
			cairo_line_to(cr, x0 + 3, y0);
			cairo_line_to(cr, x0 + g, y0);
			cairo_line_to(cr, x0 + g, y0 + g - 3);
			cairo_line_to(cr, x0 + g - 3, y0 + g - 3);
		} else if (i == 1) {
			cairo_rectangle(cr, x0, y0, g, g);
		} else {
			cairo_move_to(cr, x0, y0);
			cairo_line_to(cr, x0 + g, y0 + g);
			cairo_move_to(cr, x0 + g, y0);
			cairo_line_to(cr, x0, y0 + g);
		}
		cairo_stroke(cr);
	}
	x -= 2;
	int buttons_left = x;

	/* Accent square, as in the shell's window headers and labels. */
	const int sq = 6, pad = 14;
	set_source(cr, focused ? k->accent : k->dim);
	cairo_rectangle(cr, pad, (height - sq) / 2, sq, sq);
	cairo_fill(cr);
	int title_x = pad + sq + 10;

	/* Title. */
	PangoLayout *title = pango_cairo_create_layout(cr);
	/* The shell's display font; Michroma is very wide, so other families get
	 * a larger size and less tracking to read the same. */
	PangoFontDescription *title_font = pango_font_description_from_string(UL_FONT_TITLE);
	double title_spacing = 0.8;
	if (k->title_font[0] && strcmp(k->title_font, "Michroma") != 0) {
		char desc[96];
		snprintf(desc, sizeof(desc), "%s 13.5", k->title_font);
		pango_font_description_free(title_font);
		title_font = pango_font_description_from_string(desc);
		title_spacing = 0.5;
	}
	pango_layout_set_font_description(title, title_font);
	set_letter_spacing(title, title_spacing);
	pango_layout_set_text(title, view_title(view), -1);
	pango_layout_set_ellipsize(title, PANGO_ELLIPSIZE_END);
	int title_max = buttons_left - title_x - 40;
	int title_end = title_x;
	if (title_max > 0) {
		pango_layout_set_width(title, title_max * PANGO_SCALE);
		set_source(cr, focused ? k->fg : k->dim);
		draw_text(cr, title, title_x, height);
		title_end = title_x + text_width(title);
	}

	/* Subtitle: the app id in caps, when there is room and it adds something
	 * (every shell app is "org.quickshell", which says nothing). */
	PangoLayout *sub = pango_cairo_create_layout(cr);
	PangoFontDescription *sub_font = pango_font_description_from_string(UL_FONT_SUB);
	pango_layout_set_font_description(sub, sub_font);
	set_letter_spacing(sub, 1.2);
	const char *app = view_app_id(view);
	const char *dot = strrchr(app, '.'); /* org.gnome.Nautilus -> NAUTILUS */
	char *label = g_utf8_strup(dot && dot[1] ? dot + 1 : app, -1);
	if (label[0] && g_ascii_strcasecmp(label, view_title(view)) != 0 &&
			strcmp(app, "org.quickshell") != 0) {
		pango_layout_set_text(sub, label, -1);
		int sw = text_width(sub);
		if (title_end + 14 + sw + 40 <= buttons_left) {
			set_source(cr, k->dim);
			draw_text(cr, sub, title_end + 14, height);
		}
	}
	g_free(label);

	pango_font_description_free(title_font);
	pango_font_description_free(sub_font);
	g_object_unref(title);
	g_object_unref(sub);
	cairo_destroy(cr);
	cairo_surface_flush(surface);

	struct cairo_buffer *buffer = calloc(1, sizeof(*buffer));
	buffer->surface = surface;
	wlr_buffer_init(&buffer->base, &cairo_buffer_impl, width, height);
	return &buffer->base;
}

/* A copy of packed premultiplied ARGB8888 pixels as a buffer (the caller drops it):
 * the frames of an animated cursor. */
struct wlr_buffer *buffer_from_argb(const uint8_t *pixels, int width, int height) {
	cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, width, height);
	if (cairo_surface_status(surface) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(surface);
		return NULL;
	}
	uint8_t *dst = cairo_image_surface_get_data(surface);
	int stride = cairo_image_surface_get_stride(surface);
	for (int y = 0; y < height; y++) {
		memcpy(dst + (size_t)y * stride, pixels + (size_t)y * width * 4, (size_t)width * 4);
	}
	cairo_surface_mark_dirty(surface);
	struct cairo_buffer *buffer = calloc(1, sizeof(*buffer));
	buffer->surface = surface;
	wlr_buffer_init(&buffer->base, &cairo_buffer_impl, width, height);
	return &buffer->base;
}

/* The link-click hit marker's texture: four diagonal ticks around a clear centre, white on a dark
 * underlay (it must read on light and dark windows alike), `size` px square. */
struct wlr_buffer *decoration_hit_buffer(int size) {
	cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, size, size);
	if (cairo_surface_status(surface) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(surface);
		return NULL;
	}
	cairo_t *cr = cairo_create(surface);
	double c = size / 2.0, r0 = size * 0.26, r1 = size * 0.44, k = 0.70710678;
	cairo_set_line_cap(cr, CAIRO_LINE_CAP_SQUARE);
	for (int pass = 0; pass < 2; pass++) {
		for (int sx = -1; sx <= 1; sx += 2) {
			for (int sy = -1; sy <= 1; sy += 2) {
				cairo_move_to(cr, c + sx * r0 * k, c + sy * r0 * k);
				cairo_line_to(cr, c + sx * r1 * k, c + sy * r1 * k);
			}
		}
		if (pass == 0) {
			cairo_set_source_rgba(cr, 0.02, 0.03, 0.04, 0.75);
			cairo_set_line_width(cr, 4.6);
		} else {
			cairo_set_source_rgba(cr, 1, 1, 1, 1);
			cairo_set_line_width(cr, 2.2);
		}
		cairo_stroke(cr);
	}
	cairo_destroy(cr);
	cairo_surface_flush(surface);
	struct cairo_buffer *buffer = calloc(1, sizeof(*buffer));
	buffer->surface = surface;
	wlr_buffer_init(&buffer->base, &cairo_buffer_impl, size, size);
	return &buffer->base;
}

/* The click ripple's texture: one accent hexagon outline (point up), `size` px square. */
struct wlr_buffer *decoration_ripple_buffer(const float accent[4], int size) {
	cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, size, size);
	if (cairo_surface_status(surface) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(surface);
		return NULL;
	}
	cairo_t *cr = cairo_create(surface);
	double c = size / 2.0, r = size / 2.0 - 3.0;
	for (int pass = 0; pass < 2; pass++) {
		for (int i = 0; i < 6; i++) {
			double a = (-90 + 60 * i) * 3.14159265358979 / 180.0;
			double x = c + r * cos(a), y = c + r * sin(a);
			if (i == 0) cairo_move_to(cr, x, y); else cairo_line_to(cr, x, y);
		}
		cairo_close_path(cr);
		cairo_set_line_join(cr, CAIRO_LINE_JOIN_MITER);
		if (pass == 0) { /* dark underlay so it reads on light windows */
			cairo_set_source_rgba(cr, 0.02, 0.03, 0.04, 0.7);
			cairo_set_line_width(cr, 4.6);
		} else {
			cairo_set_source_rgba(cr, accent[0], accent[1], accent[2], 1.0);
			cairo_set_line_width(cr, 2.4);
		}
		cairo_stroke(cr);
	}
	cairo_destroy(cr);
	cairo_surface_flush(surface);
	struct cairo_buffer *buffer = calloc(1, sizeof(*buffer));
	buffer->surface = surface;
	wlr_buffer_init(&buffer->base, &cairo_buffer_impl, size, size);
	return &buffer->base;
}

static void render_titlebar(struct ul_view *view) {
	struct wlr_buffer *buffer = decoration_titlebar_buffer(view);
	if (buffer) {
		wlr_scene_buffer_set_buffer(view->deco.titlebar, buffer);
		wlr_buffer_drop(buffer);
	}
}

/* ---- scene nodes --------------------------------------------------------- */

void decoration_create(struct ul_view *view) {
	struct ul_decoration *deco = &view->deco;
	deco->tree = wlr_scene_tree_create(view->tree);
	wlr_scene_node_lower_to_bottom(&deco->tree->node);

	deco->shadow = wlr_scene_shadow_create(deco->tree, 0, 0, 0,
		UL_SHADOW_SIGMA, color_shadow);
	const struct ul_skin *k = &view->server->skin;
	deco->glow = wlr_scene_shadow_create(deco->tree, 0, 0, 0, UL_GLOW_SIGMA, k->accent);
	wlr_scene_node_set_enabled(&deco->glow->node, false);
	deco->hover = -1;
	for (int i = 0; i < 4; i++) {
		deco->glass[i] = wlr_scene_rect_create(deco->tree, 0, 0, k->panel);
	}
	deco->titlebar = wlr_scene_buffer_create(deco->tree, NULL);
	decoration_update_blur(view);
	deco->border = wlr_scene_rect_create(deco->tree, 0, 0, k->line);
	for (int i = 0; i < 8; i++) {
		deco->brackets[i] = wlr_scene_rect_create(deco->tree, 0, 0, k->accent);
		if (i >= 4) {
			wlr_scene_node_set_enabled(&deco->brackets[i]->node, false);
		}
	}
	deco->line = wlr_scene_rect_create(deco->tree, 0, 0, k->accent);
	wlr_scene_node_set_enabled(&deco->line->node, false);
	deco->sweep = wlr_scene_rect_create(deco->tree, 0, 0, k->accent);
	wlr_scene_node_set_enabled(&deco->sweep->node, false);
}

void decoration_finish(struct ul_view *view) {
	if (view->deco.sweep_timer) {
		wl_event_source_remove(view->deco.sweep_timer);
		view->deco.sweep_timer = NULL;
	}
	if (view->deco.focus_timer) {
		wl_event_source_remove(view->deco.focus_timer);
		view->deco.focus_timer = NULL;
	}
	if (view->deco.hover_timer) {
		wl_event_source_remove(view->deco.hover_timer);
		view->deco.hover_timer = NULL;
	}
}

/* ---- focus fade: the accent glow and the corner marks come and go over
 * FOCUS_MS when a window gains or loses focus ------------------------------- */

#define FOCUS_MS UL_FOCUS_MS

/* Light skins (paper): the panel is nearly white. A coloured glow and a coloured outline read
 * as a muddy smudge on it, so there the glow is dropped and the frame gets a crisp neutral edge
 * (docs/design/polish.md: neutral elev2 shadow, 1px edge in the skin's line colour). */
static bool skin_light(const struct ul_skin *k) {
	return 0.2126f * k->panel[0] + 0.7152f * k->panel[1] + 0.0722f * k->panel[2] > 0.5f;
}

static uint32_t msec_now(void) {
	struct timespec now;
	clock_gettime(CLOCK_MONOTONIC, &now);
	return now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

/* Glow and corner marks for the current focus level; decoration_place_frame puts the marks
 * in place. Unfocused windows have both switched off. */
static void focus_apply(struct ul_view *view, int fx, int fy, int fw, int fh) {
	struct ul_decoration *deco = &view->deco;
	const struct ul_config *c = &view->server->config;
	const struct ul_skin *k = &view->server->skin;
	float lv = deco->focus_level;
	bool shown = !anim_running(view); /* the open animation draws the frame itself */

	/* Brackets: only the window with focus has them, and every corner fades as one. The last
	 * four (top-right, bottom-left) make the frame read as [ ] and can be switched off. */
	float b[4] = { k->accent[0], k->accent[1], k->accent[2], k->accent[3] * lv };
	for (int i = 0; i < 8; i++) {
		rect_color(deco->brackets[i], b);
		if (shown) {
			wlr_scene_node_set_enabled(&deco->brackets[i]->node,
				lv > 0.01f && (i < 4 || c->focus_brackets));
		}
	}

	/* Accent glow: a second, tighter shadow in the accent color over the plain one. */
	bool glow = shown && c->focus_glow && lv > 0.01f && !skin_light(k);
	if (glow) {
		int sigma = (int)UL_GLOW_SIGMA;
		float gc[4] = { k->accent[0], k->accent[1], k->accent[2], UL_GLOW_ALPHA * lv };
		wlr_scene_shadow_set_color(deco->glow, gc);
		wlr_scene_shadow_set_size(deco->glow, fw + 2 * sigma, fh + 2 * sigma);
		wlr_scene_node_set_position(&deco->glow->node, fx - sigma, fy - sigma);
		wlr_scene_shadow_set_clipped_region(deco->glow, (struct clipped_region){
			.corner_radius = 0,
			.corners = CORNER_LOCATION_NONE,
			.area = { sigma, sigma, fw, fh },
		});
	}
	wlr_scene_node_set_enabled(&deco->glow->node, glow);
}

static void focus_place(struct ul_view *view) {
	int bar = view->ssd ? UL_TITLEBAR_H : 0;
	focus_apply(view, -UL_BORDER, -bar - UL_BORDER, view->width + 2 * UL_BORDER,
		view->height + bar + 2 * UL_BORDER);
}

static void focus_stop(struct ul_view *view) {
	if (view->deco.focus_timer) {
		wl_event_source_remove(view->deco.focus_timer);
		view->deco.focus_timer = NULL;
	}
}

/* One step of the fade: false once it has settled. While the open animation runs the
 * level is held at the dim accent, so the brackets brighten once the window has drawn itself. */
static bool focus_step(struct ul_view *view) {
	struct ul_decoration *deco = &view->deco;
	uint32_t now = msec_now();
	if (anim_running(view) && deco->focus_target > 0) {
		deco->focus_level = deco->focus_from = view->server->skin.accent_dim[3];
		deco->focus_start = now;
		return true;
	}
	double t = (now - deco->focus_start) / (double)FOCUS_MS;
	if (t >= 1 || !anim_motion()) {
		deco->focus_level = deco->focus_target;
		return false;
	}
	double u = 1 - t;
	deco->focus_level = mix(deco->focus_from, deco->focus_target, (float)(1 - u * u * u));
	return true;
}

static int focus_tick(void *data) {
	struct ul_view *view = data;
	bool busy = focus_step(view);
	if (view->mapped && !view->fullscreen && view->deco.tree->node.enabled) {
		focus_place(view);
	}
	if (busy) {
		wl_event_source_timer_update(view->deco.focus_timer, 33); /* fallback: output frames step it */
	} else {
		focus_stop(view);
	}
	return 0;
}

/* One step of a running focus fade from an output frame; true while it runs. */
bool decoration_focus_frame(struct ul_view *view) {
	if (!view->deco.focus_timer) {
		return false;
	}
	focus_tick(view);
	return view->deco.focus_timer != NULL;
}

/* Start fading toward `target` if that's new. */
static void focus_set(struct ul_view *view, float target) {
	struct ul_decoration *deco = &view->deco;
	if (deco->focus_target == target) {
		return;
	}
	deco->focus_target = target;
	deco->focus_from = deco->focus_level;
	deco->focus_start = msec_now();
	if (!anim_motion()) {
		deco->focus_level = target;
		focus_stop(view);
		return;
	}
	if (!deco->focus_timer) {
		deco->focus_timer = wl_event_loop_add_timer(
			wl_display_get_event_loop(view->server->display), focus_tick, view);
	}
	focus_step(view);
	wl_event_source_timer_update(deco->focus_timer, 33);
}

/* ---- button hover: each titlebar button lights up and goes out over HOVER_MS.
 * The titlebar is redrawn only while a level is changing. ------------------- */

#define HOVER_MS UL_HOVER_MS

static void hover_stop(struct ul_view *view) {
	if (view->deco.hover_timer) {
		wl_event_source_remove(view->deco.hover_timer);
		view->deco.hover_timer = NULL;
	}
}

/* Move every button's level toward its target by at most `step`; true while any is short of it. */
static bool hover_step(struct ul_decoration *deco, float step) {
	bool busy = false;
	for (int i = 0; i < 3; i++) {
		float target = deco->hover == i ? 1.0f : 0.0f;
		float d = target - deco->hover_level[i];
		if (d > step) {
			deco->hover_level[i] += step;
			busy = true;
		} else if (d < -step) {
			deco->hover_level[i] -= step;
			busy = true;
		} else {
			deco->hover_level[i] = target;
		}
	}
	return busy;
}

static int hover_tick(void *data) {
	struct ul_view *view = data;
	struct ul_decoration *deco = &view->deco;
	uint32_t now = msec_now();
	float step = anim_motion() ? (now - deco->hover_last) / (float)HOVER_MS : 1.0f;
	deco->hover_last = now;
	bool busy = hover_step(deco, step);
	/* If it can't be drawn now, decoration_update notices the difference later. */
	if (view->mapped && view->ssd && !view->fullscreen && deco->tree->node.enabled &&
			memcmp(deco->drawn_hover, deco->hover_level, sizeof(deco->drawn_hover)) != 0) {
		render_titlebar(view);
		memcpy(deco->drawn_hover, deco->hover_level, sizeof(deco->drawn_hover));
	}
	if (busy) {
		wl_event_source_timer_update(deco->hover_timer, 33); /* fallback: output frames step it */
	} else {
		hover_stop(view);
	}
	return 0;
}

/* One step of a running hover fade from an output frame; true while it runs. */
bool decoration_hover_frame(struct ul_view *view) {
	if (!view->deco.hover_timer) {
		return false;
	}
	hover_tick(view);
	return view->deco.hover_timer != NULL;
}

/* deco->hover changed: fade to it, or jump there with motion off. */
static void hover_start(struct ul_view *view) {
	struct ul_decoration *deco = &view->deco;
	if (!anim_motion()) {
		hover_stop(view);
		decoration_update(view);
		return;
	}
	if (!deco->hover_timer) {
		deco->hover_timer = wl_event_loop_add_timer(
			wl_display_get_event_loop(view->server->display), hover_tick, view);
		deco->hover_last = msec_now() - 8; /* show the first step at once, which gets frames going */
	}
	hover_tick(view);
}

/* ---- focus sweep: a short accent segment runs along the bottom edge of the
 * titlebar when a window gains focus ---------------------------------------- */

#define SWEEP_MS UL_SWEEP_MS
#define SWEEP_W  96

static void sweep_stop(struct ul_view *view) {
	struct ul_decoration *deco = &view->deco;
	if (deco->sweep_timer) {
		wl_event_source_remove(deco->sweep_timer);
		deco->sweep_timer = NULL;
	}
	wlr_scene_node_set_enabled(&deco->sweep->node, false);
}

static int sweep_tick(void *data) {
	struct ul_view *view = data;
	struct ul_decoration *deco = &view->deco;
	struct timespec now;
	clock_gettime(CLOCK_MONOTONIC, &now);
	uint32_t elapsed = (now.tv_sec * 1000 + now.tv_nsec / 1000000) - deco->sweep_start;
	if (elapsed >= SWEEP_MS || !view->ssd || !view->mapped || view->fullscreen ||
			anim_running(view) || view->server->focused_view != view) {
		sweep_stop(view);
		return 0;
	}
	double t = elapsed / (double)SWEEP_MS;
	t = ul_ease_out_quint(t);
	int fw = view->width + 2 * UL_BORDER;
	int x0 = -UL_BORDER + (int)((fw + SWEEP_W) * t) - SWEEP_W;
	int x1 = x0 + SWEEP_W;
	x0 = x0 < -UL_BORDER ? -UL_BORDER : x0;
	x1 = x1 > fw - UL_BORDER ? fw - UL_BORDER : x1;
	const float *a = view->server->skin.accent;
	float fade = 1.0f - (float)(elapsed / (double)SWEEP_MS) * 0.6f;
	const float c[4] = { a[0], a[1], a[2], a[3] * fade };
	rect_color(deco->sweep, c);
	wlr_scene_rect_set_size(deco->sweep, x1 > x0 ? x1 - x0 : 1, 1);
	wlr_scene_node_set_position(&deco->sweep->node, x0, -UL_BORDER - 1);
	wlr_scene_node_raise_to_top(&deco->sweep->node);
	wlr_scene_node_set_enabled(&deco->sweep->node, x1 > x0);
	wl_event_source_timer_update(deco->sweep_timer, 33); /* fallback: output frames step it (anim_frame) */
	return 0;
}

/* One step of a running sweep from an output frame; true while it runs. */
bool decoration_sweep_frame(struct ul_view *view) {
	if (!view->deco.sweep_timer) {
		return false;
	}
	sweep_tick(view);
	return view->deco.sweep_timer != NULL;
}

void decoration_focus_sweep(struct ul_view *view) {
	struct ul_decoration *deco = &view->deco;
	if (!deco->sweep || !anim_motion() || !view->ssd || !view->mapped || view->fullscreen || anim_running(view)) {
		return;
	}
	struct timespec now;
	clock_gettime(CLOCK_MONOTONIC, &now);
	deco->sweep_start = now.tv_sec * 1000 + now.tv_nsec / 1000000;
	if (!deco->sweep_timer) {
		deco->sweep_timer = wl_event_loop_add_timer(
			wl_display_get_event_loop(view->server->display), sweep_tick, view);
	}
	sweep_tick(view);
}

/* The glass frame, its outline, shadow and corner marks for a frame fh tall (less than the
 * full height while the open animation wipes the window down). The glass is four strips around the
 * content rather than one rect, because a blurred rect blurs its whole box: behind the
 * content it would show through any see-through part of the window. */
void decoration_place_frame(struct ul_view *view, int fh) {
	struct ul_decoration *deco = &view->deco;
	int bar = view->ssd ? UL_TITLEBAR_H : 0;
	int fx = -UL_BORDER;
	int fy = -bar - UL_BORDER;
	int fw = view->width + 2 * UL_BORDER;
	int side = fh - bar - 2 * UL_BORDER;
	if (side < 0) side = 0;

	wlr_scene_rect_set_size(deco->border, fw, fh);
	wlr_scene_node_set_position(&deco->border->node, fx, fy);
	wlr_scene_rect_set_clipped_region(deco->border, (struct clipped_region){
		.corner_radius = 0,
		.corners = CORNER_LOCATION_NONE,
		.area = { 1, 1, fw - 2, fh - 2 },
	});

	struct { int x, y, w, h; } g[4] = {
		{ fx, -UL_BORDER, fw, UL_BORDER },            /* under the titlebar (top edge if none) */
		{ fx, 0, UL_BORDER, side },                   /* left */
		{ fx + fw - UL_BORDER, 0, UL_BORDER, side },  /* right */
		{ fx, fy + fh - UL_BORDER, fw, UL_BORDER },   /* bottom */
	};
	for (int i = 0; i < 4; i++) {
		wlr_scene_rect_set_size(deco->glass[i], g[i].w, g[i].h);
		wlr_scene_node_set_position(&deco->glass[i]->node, g[i].x, g[i].y);
	}

	int sigma = (int)UL_SHADOW_SIGMA;
	wlr_scene_shadow_set_size(deco->shadow, fw + 2 * sigma, fh + 2 * sigma);
	wlr_scene_node_set_position(&deco->shadow->node, fx - sigma, fy - sigma);
	wlr_scene_shadow_set_clipped_region(deco->shadow, (struct clipped_region){
		.corner_radius = 0,
		.corners = CORNER_LOCATION_NONE,
		.area = { sigma, sigma, fw, fh },
	});

	/* Corner marks, shorter on a frame too small for two of them on one side. */
	int len = UL_BRACKET_LEN;
	if (len > fw / 2) len = fw / 2;
	if (len > fh / 2) len = fh / 2;
	if (len < UL_BRACKET_W) len = UL_BRACKET_W;
	int right = fx + fw, bottom = fy + fh;
	struct { int x, y, w, h; } b[8] = {
		{ fx, fy, len, UL_BRACKET_W },                            /* top-left */
		{ fx, fy, UL_BRACKET_W, len },
		{ right - len, bottom - UL_BRACKET_W, len, UL_BRACKET_W }, /* bottom-right */
		{ right - UL_BRACKET_W, bottom - len, UL_BRACKET_W, len },
		{ right - len, fy, len, UL_BRACKET_W },                   /* top-right */
		{ right - UL_BRACKET_W, fy, UL_BRACKET_W, len },
		{ fx, bottom - UL_BRACKET_W, len, UL_BRACKET_W },         /* bottom-left */
		{ fx, bottom - len, UL_BRACKET_W, len },
	};
	for (int i = 0; i < 8; i++) {
		wlr_scene_rect_set_size(deco->brackets[i], b[i].w, b[i].h);
		wlr_scene_node_set_position(&deco->brackets[i]->node, b[i].x, b[i].y);
	}
}

/* Positions everything relative to the view's root tree, whose origin is the
 * client surface origin (the content box starts at the geometry offset). */
void decoration_update(struct ul_view *view) {
	struct ul_decoration *deco = &view->deco;
	if (!deco->tree) {
		return;
	}
	/* A locked pinned window (REEL) is bare video: no border, shadow or brackets. */
	bool visible = view->mapped && !view->fullscreen && !view_pin_locked(view);
	wlr_scene_node_set_enabled(&deco->tree->node, visible);
	if (!visible) {
		return;
	}

	const struct ul_skin *k = &view->server->skin;
	bool focused = view->server->focused_view == view;
	int bar = view->ssd ? UL_TITLEBAR_H : 0;

	/* Frame box: content plus titlebar plus the 1px border, relative to the
	 * view tree whose origin is the visible window's top-left. */
	int fx = -UL_BORDER;
	int fy = -bar - UL_BORDER;
	int fw = view->width + 2 * UL_BORDER;
	int fh = view->height + bar + 2 * UL_BORDER;

	if (skin_light(k)) {
		float e[4] = { k->line[0], k->line[1], k->line[2], focused ? 0.6f : 0.35f };
		rect_color(deco->border, e);
	} else {
		/* A faint edge on every window; the brackets say which one has focus. */
		rect_color(deco->border, k->line);
	}
	for (int i = 0; i < 4; i++) {
		rect_color(deco->glass[i], focused ? k->panel : k->panel_dim);
	}
	decoration_place_frame(view, fh);
	rect_color(deco->line, k->accent);
	focus_set(view, focused ? 1.0f : 0.0f);
	focus_apply(view, fx, fy, fw, fh);

	wlr_scene_node_set_enabled(&deco->titlebar->node, view->ssd);
	if (view->ssd) {
		wlr_scene_node_set_position(&deco->titlebar->node, fx, fy);
		const char *title = view_title(view);
		if (!deco->hover_timer) {
			hover_step(deco, 1.0f); /* no fade running: straight to the current button */
		}
		if (deco->drawn_width != fw || deco->drawn_focused != focused ||
				memcmp(deco->drawn_hover, deco->hover_level, sizeof(deco->drawn_hover)) != 0 ||
				deco->drawn_maximized != view->maximized ||
				!deco->drawn_title || strcmp(deco->drawn_title, title) != 0) {
			render_titlebar(view);
			deco->drawn_width = fw;
			deco->drawn_focused = focused;
			memcpy(deco->drawn_hover, deco->hover_level, sizeof(deco->drawn_hover));
			deco->drawn_maximized = view->maximized;
			free(deco->drawn_title);
			deco->drawn_title = strdup(title);
		}
	}
}

enum ul_titlebar_hit decoration_hit(struct ul_view *view, double lx, double ly) {
	if (!view->ssd || view->fullscreen || !view->mapped) {
		return UL_HIT_NONE;
	}
	double tx = lx - (view->x - UL_BORDER);
	double ty = ly - (view->y - UL_TITLEBAR_H - UL_BORDER);
	/* The glass strip between the titlebar and the content drags like the titlebar. */
	if (tx < 0 || ty < 0 || tx >= view->width + 2 * UL_BORDER || ty >= UL_TITLEBAR_H + UL_BORDER) {
		return UL_HIT_NONE;
	}
	if (ty >= UL_TITLEBAR_H) {
		return UL_HIT_TITLE;
	}
	static const enum ul_titlebar_hit hits[3] = {
		UL_HIT_MINIMIZE, UL_HIT_MAXIMIZE, UL_HIT_CLOSE,
	};
	for (int i = 0; i < 3; i++) {
		if (tx >= view->deco.button_x[i] &&
				tx < view->deco.button_x[i] + view->deco.button_w[i]) {
			return hits[i];
		}
	}
	return UL_HIT_TITLE;
}
