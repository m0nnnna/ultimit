// aurora.frag - the Ultimit Vista wallpaper (components/VistaAurora.qml), one full-screen pass.
// Three sheets of light (Vista's aurora ribbons) drift across a deep blue gradient; each has a
// bright leading edge, a soft curtain that falls away from it and fine vertical streaks. Behind
// them is Ultimit's hex lattice, a glass honeycomb almost invisible on its own that lights up
// where a ribbon or the pointer passes. A few slow bokeh motes float upward, and a vignette.
// Recompile after editing:  /usr/lib/qt6/bin/qsb --qt6 -o aurora.frag.qsb aurora.frag
#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 res;          // item size in px
    float t;           // seconds
    float ptrOn;       // 0..1, pointer glow strength
    vec2 ptr;          // pointer in px (item coords)
    vec4 bgA;          // deep base (bottom)
    vec4 bgB;          // lifted base (top right)
    vec4 c1;
    vec4 c2;
    vec4 c3;
    vec4 hexC;
};

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x),
               mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float fbm(vec2 p) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) { v += a * noise(p); p = p * 2.03 + 17.0; a *= 0.5; }
    return v;
}

// Distance to the nearest hex-cell edge (0 on the edge, 0.5 in the middle); pointy-top cells,
// the same orientation as the emblem.
float hexEdge(vec2 p) {
    const vec2 s = vec2(1.7320508, 1.0);
    vec4 hc = floor(vec4(p, p - vec2(0.8660254, 0.5)) / s.xyxy) + 0.5;
    vec4 h = vec4(p - hc.xy * s, p - (hc.zw + 0.5) * s);
    vec2 q = dot(h.xy, h.xy) < dot(h.zw, h.zw) ? h.xy : h.zw;
    q = abs(q);
    float d = max(dot(q, vec2(0.8660254, 0.5)), q.y);
    return 0.5 - d;
}

// One sheet of light. Returns intensity; `edge` gets the thin bright rim on its own.
float ribbon(vec2 uv, float aspect, float base, float tilt, float amp, float freq, float speed,
             float ph, float width, out float edge) {
    float x = uv.x;
    float tt = t * speed;
    float y = base + (x - aspect * 0.5) * tilt
            + amp * sin(x * freq + tt + ph)
            + amp * 0.45 * sin(x * freq * 2.3 - tt * 1.37 + ph * 1.7)
            + (fbm(vec2(x * 1.3 + t * 0.03, ph)) - 0.5) * 0.16;
    // the sheet twists: its width pinches and swells along the length
    float twist = 0.25 + 0.75 * abs(sin(x * 1.15 + t * 0.045 + ph));
    float w = width * twist * (0.6 + 0.8 * fbm(vec2(x * 1.8 - t * 0.05, ph + 3.0)));
    float d = uv.y - y;
    // the curtain hangs upward from the rim; a little light spills below it
    float curtain = d > 0.0 ? exp(-d / w) : exp(-(d * d) / (w * w * 0.03));
    // fine, irregular vertical streaks that shimmer slowly; strongest high in the curtain
    float sn = fbm(vec2(x * 55.0, t * 0.15 + ph)) * 0.6 + fbm(vec2(x * 160.0, ph)) * 0.4;
    float streak = mix(1.0, 0.55 + 0.9 * sn, smoothstep(0.0, w * 1.2, d) * 0.7);
    // the sheet breathes along its length
    float breath = 0.4 + 0.8 * fbm(vec2(x * 0.9 + t * 0.04, ph * 2.0 + t * 0.02));
    edge = exp(-(d * d) / (0.00008 + w * w * 0.003)) * breath * (0.5 + 0.5 * twist);
    return curtain * streak * breath;
}

void main() {
    vec2 frag = qt_TexCoord0 * res;
    float aspect = res.x / max(res.y, 1.0);
    vec2 uv = vec2(qt_TexCoord0.x * aspect, 1.0 - qt_TexCoord0.y);

    // base: deep at the bottom left, lifted toward the top right, a soft glow behind the ribbons
    float g = clamp(uv.y * 0.75 + qt_TexCoord0.x * 0.35, 0.0, 1.0);
    vec3 col = mix(bgA.rgb, bgB.rgb, g * g);
    col += bgB.rgb * 0.6 * exp(-pow(length(vec2(uv.x - aspect * 0.62, uv.y - 0.55)) / 0.7, 2.0));

    float e1, e2, e3;
    float r1 = ribbon(uv, aspect, 0.46, -0.12, 0.085, 2.1, 0.11, 0.0, 0.26, e1);
    float r2 = ribbon(uv, aspect, 0.33, -0.18, 0.070, 2.6, -0.08, 2.4, 0.20, e2);
    float r3 = ribbon(uv, aspect, 0.64, -0.06, 0.060, 1.5, 0.06, 5.1, 0.30, e3);

    vec3 light = c1.rgb * r1 * 0.95 + c2.rgb * r2 * 0.85 + c3.rgb * r3 * 0.7;
    light += (c1.rgb * 0.5 + 0.5) * e1 * 0.55 + (c2.rgb * 0.5 + 0.5) * e2 * 0.45 + (c3.rgb * 0.5 + 0.5) * e3 * 0.3;
    float energy = clamp(r1 * 0.6 + r2 * 0.5 + r3 * 0.4 + (e1 + e2 + e3) * 0.4, 0.0, 2.0);

    // pointer: a soft lamp under the glass
    float pd = length(frag - ptr) / res.y;
    float lamp = ptrOn * exp(-pd * pd / 0.006);
    light += mix(c2.rgb, vec3(1.0), 0.4) * lamp * 0.12;

    // hex glass lattice: barely there, lit by the aurora and the pointer
    float cell = res.y * 0.085;
    float he = hexEdge(frag / cell);
    float aa = 1.2 / cell;
    float lattice = 1.0 - smoothstep(0.0, aa * 1.4, he);
    float facet = smoothstep(0.5, 0.0, he);               // gentle dome inside each cell
    float lit = 0.03 + energy * 0.3 + lamp * 1.1;
    light += hexC.rgb * lattice * lit * 0.55;
    light += hexC.rgb * facet * energy * 0.03;

    // bokeh motes drifting upward
    for (int i = 0; i < 14; i++) {
        float fi = float(i);
        vec2 seed = vec2(fi * 7.31, fi * 3.17);
        float sp = 0.006 + hash(seed) * 0.012;
        vec2 p = vec2(hash(seed + 1.0) * aspect, fract(hash(seed + 2.0) + t * sp));
        p.x += sin(t * 0.1 + fi) * 0.03;
        float r = 0.004 + hash(seed + 3.0) * 0.012;
        float dd = length(uv - p);
        float disc = smoothstep(r, r * 0.55, dd);
        float tw = 0.5 + 0.5 * sin(t * (0.4 + hash(seed + 4.0)) + fi);
        light += mix(c1.rgb, c2.rgb, hash(seed + 5.0)) * disc * tw * 0.22 * smoothstep(0.0, 0.25, p.y) * smoothstep(1.0, 0.75, p.y);
    }

    // filmic shoulder so the brightest rims glow instead of clipping, then a vignette
    col += light;
    col = 1.0 - exp(-col * 1.25);
    vec2 v = qt_TexCoord0 - 0.5;
    col *= 1.0 - dot(v, v) * 0.9;
    // dither against banding in the deep blues
    col += (hash(frag + fract(t)) - 0.5) / 255.0;

    fragColor = vec4(col, 1.0) * qt_Opacity;
}
