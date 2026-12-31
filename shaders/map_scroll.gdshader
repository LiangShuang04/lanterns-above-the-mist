shader_type canvas_item;
// The full map as an unrolled hand scroll: rice paper between silk mounting bands and
// wooden rollers, ink-brush mountains and spirit springs from the baked terrain, mist
// over unexplored ground and the old rail restyled as a stone pilgrim road.

uniform sampler2D terrain : filter_linear, repeat_disable;
uniform sampler2D fog : filter_linear, repeat_disable;
// Living ink: R = start time (seconds on the map clock) of a fresh ink-bleed, 0 = settled.
uniform sampler2D reveal : filter_nearest, repeat_disable;
uniform float now = 0.0;
uniform float reveal_dur = 1.5;
uniform vec2 center = vec2(0.0);
uniform float ppm = 5.0;
uniform vec2 size = vec2(1200.0, 660.0);

// Must match WorldMap.ROLLER_W, SIDE_SILK and MOUNT_H.
const float ROLLER_W = 22.0;
const float SIDE_SILK = 6.0;
const float MOUNT_H = 18.0;

float track_z(float x) { return -9.0 + 12.0 * sin(x * 0.045) + 4.0 * sin(x * 0.11 + 1.0); }
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
// Smooth multi-octave value noise: continuous cloud bands, no hard cells.
float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(17.0, 9.0);
		a *= 0.5;
	}
	return v;
}
// Wide linear-filtered fog sample: a soft cross blur hides the 64x64 cell grid.
float fog_at(vec2 u) {
	vec2 d = vec2(1.0 / 64.0);
	vec2 c = clamp(u, 0.0, 1.0);
	float s = texture(fog, c).r * 0.4;
	s += texture(fog, clamp(c + vec2(d.x, 0.0), 0.0, 1.0)).r * 0.15;
	s += texture(fog, clamp(c - vec2(d.x, 0.0), 0.0, 1.0)).r * 0.15;
	s += texture(fog, clamp(c + vec2(0.0, d.y), 0.0, 1.0)).r * 0.15;
	s += texture(fog, clamp(c - vec2(0.0, d.y), 0.0, 1.0)).r * 0.15;
	return s;
}

vec3 roller_paint(vec2 px) {
	float rn = (px.x < ROLLER_W ? px.x : size.x - px.x) / ROLLER_W;
	float cyl = 0.42 + 0.5 * sin(clamp(rn, 0.0, 1.0) * 3.14159);
	vec3 wood = mix(vec3(0.19, 0.105, 0.055), vec3(0.55, 0.35, 0.18), cyl);
	float grain = vnoise(vec2(px.x * 1.8, px.y * 0.07)) * 0.28;
	wood *= 0.84 + grain;
	wood *= 1.0 - 0.38 * smoothstep(0.78, 1.0, rn);
	wood *= 1.0 - 0.22 * smoothstep(1.0, 0.0, rn);
	// turned wooden end caps with thin brass bands
	float cap = step(px.y, 15.0) + step(size.y - 15.0, px.y);
	wood = mix(wood, wood * vec3(0.62, 0.5, 0.36) + vec3(0.07, 0.045, 0.02), clamp(cap, 0.0, 1.0));
	float band = (step(px.y, 18.0) - step(px.y, 16.0)) + (step(size.y - 18.0, px.y) - step(size.y - 16.0, px.y));
	wood = mix(wood, vec3(0.66, 0.51, 0.24), clamp(band, 0.0, 1.0) * 0.85);
	return wood;
}

vec3 silk_paint(vec2 px, float edge_d) {
	vec3 silk = vec3(0.15, 0.235, 0.24);
	float pat = 0.5 + 0.5 * sin(px.x * 0.32) * sin(px.y * 0.32);
	float weave = vnoise(px * 0.16 + vec2(3.0, 7.0));
	silk *= 0.82 + 0.22 * pat + 0.16 * (weave - 0.5);
	// faint gold cloud-brocade threads
	float thread = smoothstep(0.72, 0.88, vnoise(px * 0.1 + vec2(11.0, 2.0))) * 0.35;
	silk = mix(silk, vec3(0.70, 0.58, 0.32), thread);
	// gold trim on the inner edge beside the painting
	float trim = smoothstep(-3.4, -2.6, edge_d) * (1.0 - smoothstep(-1.6, -0.7, edge_d));
	silk = mix(silk, vec3(0.72, 0.58, 0.28), trim * 0.85);
	return silk;
}

void fragment() {
	vec2 px = UV * size;
	vec2 w = center + (px - size * 0.5) / ppm;
	vec2 uv = clamp((w + 64.0) / 128.0, 0.0, 1.0);
	float inside = step(abs(w.x), 64.0) * step(abs(w.y), 64.0);

	// rice paper: warm ivory, fibres, gentle aging
	float grain = vnoise(px * 0.9) * 0.5 + vnoise(px * 0.23) * 0.35 + vnoise(px * 0.05) * 0.15;
	float fiber = vnoise(vec2(px.x * 0.055, px.y * 0.75)) * vnoise(vec2(px.x * 0.75, px.y * 0.055) + 3.0);
	vec3 paper = vec3(0.925, 0.872, 0.742) * (0.925 + 0.085 * grain + 0.07 * fiber);
	vec3 col = paper;
	vec3 ink = vec3(0.145, 0.125, 0.105);

	// the survey terrain: ink-brush mountains, pale celadon waters
	vec4 t = texture(terrain, uv);
	float h = t.g * 6.0 - 3.0;
	float shade = mix(0.5, t.r, inside);
	float tone = mix(1.0, t.b, inside);

	// spirit springs and streams in the low folds of the land
	float wob = (vnoise(w * 0.22) - 0.5) * 0.55;
	float water = (1.0 - smoothstep(-1.15, -0.42, h + wob)) * inside;
	col = mix(col, col * vec3(0.84, 0.93, 0.92), water * 0.72);
	float ripple = 0.5 + 0.5 * sin((w.y + 2.4 * vnoise(w * 0.35)) * 5.2 + vnoise(w * 0.9) * 3.0);
	ripple = smoothstep(0.80, 0.96, ripple);
	col = mix(col, vec3(0.28, 0.42, 0.43), water * ripple * 0.42);

	// mountains: soft ink washes and a few quiet contour strokes
	float mount = smoothstep(-0.35, 1.05, h) * inside;
	float wash = clamp((1.0 - shade) * 1.05 + (1.0 - tone) * 0.55, 0.0, 1.0);
	col = mix(col, col * vec3(0.74, 0.71, 0.66), wash * (0.22 + 0.34 * mount) * inside);
	float hb = (h + (vnoise(w * 1.5) - 0.5) * 0.05) / 0.78;
	float cl = abs(fract(hb + 0.5) - 0.5) / max(fwidth(hb), 1e-4);
	float contour = 1.0 - smoothstep(0.0, 1.5, cl);
	float brush = 0.65 + 0.35 * vnoise(w * 1.2 + vec2(5.0, 1.0));
	col = mix(col, ink, contour * brush * (0.14 + 0.17 * smoothstep(0.0, 1.0, h)) * inside * (1.0 - water * 0.9));
	// dark ridge crests where the land is highest
	float crest = smoothstep(0.85, 1.55, h) * inside;
	col = mix(col, ink, crest * 0.18);

	// the old rail, restyled as a stone pilgrim road
	float d = w.y - track_z(w.x);
	float rwob = (vnoise(vec2(w.x * 0.55, 0.0)) - 0.5) * 0.28;
	float road = (1.0 - smoothstep(1.15, 1.55, abs(d + rwob))) * inside;
	col = mix(col, vec3(0.70, 0.63, 0.49), road * 0.62);
	col = mix(col, ink, (1.0 - smoothstep(0.55, 1.15, abs(d))) * smoothstep(1.05, 1.45, abs(d + rwob)) * 0.55 * inside);
	float row = floor((d + 1.6) / 0.8);
	float jx = abs(fract(w.x / 1.7 + 0.5 * mod(row, 2.0)) - 0.5);
	float joint = (1.0 - smoothstep(0.0, 0.075, jx)) * road * smoothstep(5.0, 9.0, ppm);
	col = mix(col, ink, joint * 0.34);
	float jy = abs(fract((d + 1.6) / 0.8) - 0.5);
	col = mix(col, ink, (1.0 - smoothstep(0.0, 0.07, jy)) * road * 0.20 * smoothstep(5.0, 9.0, ppm));

	// beyond the survey: blank paper with a brushed ink frame
	col = mix(col, paper * (0.95 + 0.04 * grain), 1.0 - inside);
	vec2 e = abs(abs(w) - 64.0) * ppm;
	float frame = (1.0 - smoothstep(0.55, 1.7, min(e.x, e.y))) * step(abs(w.x), 64.6) * step(abs(w.y), 64.6);
	col = mix(col, ink, frame * 0.52 * (0.8 + 0.2 * vnoise(w * 0.8)));

	// mist over unexplored ground: soft, continuous cloud bands (no blocky cells)
	float drift_n = fbm(vec2(w.x * 0.11, w.y * 0.4) + vec2(4.0, 1.0));
	float fine_n = fbm(vec2(w.x * 0.22, w.y * 0.82) + vec2(21.0, 9.0));
	float seen = fog_at(uv + (drift_n - 0.5) * 0.006);

	// living ink: ground explored since the map was last opened bleeds into the paper.
	// Each cooling cell starts at its own clock time; a noisy wet front spreads from the
	// cell centre over reveal_dur, lifting the mist as it goes and leaving a damp rim.
	float rv = texture(reveal, clamp(uv, 0.0, 1.0)).r;
	float live = step(0.001, rv);
	float p = clamp((now - rv) / max(reveal_dur, 0.05), 0.0, 1.0);
	vec2 cellf = (w + 64.0) * 0.5;
	vec2 lc = fract(cellf) - 0.5;
	float bleed_n = fbm(w * 1.35 + vec2(7.0, 3.0));
	float edge = length(lc) * 1.15 + (bleed_n - 0.5) * 0.95;
	float front = p * 1.85;
	float wet = 1.0 - smoothstep(edge - 0.10, edge + 0.10, front);
	float rim = smoothstep(edge - 0.55, edge - 0.12, front) * (1.0 - smoothstep(edge - 0.14, edge + 0.10, front));
	seen = mix(seen, seen * wet, live);

	float fogged = 1.0 - smoothstep(0.18, 0.82, seen);
	float bands = fbm(vec2(w.x * 0.08, w.y * 0.34) + vec2(3.0, 7.0));
	float drift = fbm(vec2(w.x * 0.045, w.y * 0.16) + vec2(19.0, 2.0));
	float cloud = smoothstep(0.16, 0.84, bands * 0.65 + drift * 0.35 + (fine_n - 0.5) * 0.08);
	vec3 mist = mix(vec3(0.77, 0.82, 0.81), vec3(0.97, 0.96, 0.91), cloud);
	col = mix(col, mist, fogged * 0.95 * inside);
	float wisp = smoothstep(0.10, 0.40, seen) * (1.0 - smoothstep(0.40, 0.85, seen));
	col = mix(col, vec3(0.98, 0.97, 0.93), wisp * 0.22 * inside);
	// the wet edge is a darker, damp ink stain spreading into the paper
	float damp = clamp(rim * live, 0.0, 1.0);
	col = mix(col, mix(col, ink, 0.55) * vec3(0.74, 0.71, 0.63), damp * 0.62 * inside);

	// scroll structure: silk mounting and wooden rollers over the edges
	float left_paper = ROLLER_W + SIDE_SILK;
	float right_paper = size.x - ROLLER_W - SIDE_SILK;
	float edge_d = min(min(px.x - left_paper, right_paper - px.x), min(px.y - MOUNT_H, size.y - MOUNT_H - px.y));
	float in_roller = step(px.x, ROLLER_W) + step(size.x - ROLLER_W, px.x);
	float in_silk = clamp(step(px.x, left_paper) + step(right_paper, px.x) + step(px.y, MOUNT_H) + step(size.y - MOUNT_H, px.y), 0.0, 1.0);
	// soft shadow where the painting meets its mounting
	col *= 0.90 + 0.10 * smoothstep(0.0, 16.0, edge_d);
	col = mix(col, silk_paint(px, edge_d), in_silk * (1.0 - clamp(in_roller, 0.0, 1.0)));
	col = mix(col, roller_paint(px), clamp(in_roller, 0.0, 1.0));
	// gentle outer shading on the scroll
	vec2 v = UV * 2.0 - 1.0;
	col *= 1.0 - 0.08 * smoothstep(0.75, 1.35, length(v * vec2(0.85, 1.1)));
	COLOR = vec4(col, 1.0);
}
