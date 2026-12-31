// Distant mountain layers beyond the karst horizon: steep misty ridges drawn unshaded so
// the look is fully controlled (the environment fog still applies on top). World-space
// value noise gives rock strata, gullies and forest patches; the vertex normals give lit
// sun-facing faces and cool shaded ones; each layer blends toward a paler, bluer haze by
// its own haze amount (driven by the day/night fog colour from GDScript); the foot of each
// ridge dissolves into drifting mist in the same fog colour, so the base never shows a gap.
shader_type spatial;
render_mode unshaded, cull_disabled;

uniform vec3 light_dir = vec3(0.3, 0.5, -0.8);
uniform vec3 light_color = vec3(1.0, 0.92, 0.82);
uniform float light_energy = 2.0;
uniform vec3 amb_color = vec3(0.60, 0.72, 0.88);
uniform float amb_energy = 0.68;
uniform vec3 haze_color = vec3(0.64, 0.73, 0.80);
uniform vec3 mist_color = vec3(0.82, 0.84, 0.78);
uniform vec3 fog_color = vec3(0.86, 0.78, 0.62);
uniform float night : hint_range(0.0, 1.0) = 0.0;
uniform float storm : hint_range(0.0, 1.0) = 0.0;

uniform float haze : hint_range(0.0, 1.0) = 0.2;
uniform float mist_top = 40.0;
uniform float mist_strength : hint_range(0.0, 1.0) = 0.85;
uniform float detail : hint_range(0.0, 1.0) = 1.0;
uniform float seed = 0.0;
uniform float noise_scale = 0.012;
uniform sampler2D cliff_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform float cliff_mix : hint_range(0.0, 1.0) = 0.0;
uniform float cliff_scale = 0.02;
uniform vec3 cliff_tint = vec3(0.86, 0.82, 0.78);

varying vec3 v_wpos;
varying vec3 v_nrm;
varying vec2 v_uv;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7) + seed * 0.137);
	p += dot(p, p + 34.53);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm2(vec2 p) {
	float v = vnoise(p) * 0.62;
	v += vnoise(p * 2.07 + vec2(11.3, 5.7)) * 0.38;
	return v;
}

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_nrm = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
	v_uv = UV;
}

void fragment() {
	vec3 n = normalize(v_nrm);
	vec2 wp = v_wpos.xz;
	float s = noise_scale;
	float t = clamp(v_uv.y, 0.0, 1.0);

	// World-space detail: broad ridges/gullies stretched down the slope, horizontal rock
	// strata, and a finer grain when the quality preset allows it.
	vec2 q = wp * s + vec2(seed * 3.17, seed * 1.91);
	float macro = fbm2(q + vec2(0.0, v_wpos.y * s * 0.35));
	float strata = vnoise(vec2(q.x * 0.62 - q.y * 0.45 + 7.1, v_wpos.y * s * 5.5 + seed));
	float fine = 0.5;
	if (detail > 0.05) {
		fine = vnoise(q * 7.3 + vec2(v_wpos.y * s * 4.0, 3.7));
	}

	// Steep cliff faces stay bare rock; gentler low shelves carry dark forest in patches.
	float steep = 1.0 - smoothstep(0.18, 0.68, n.y);
	float patch = smoothstep(0.40, 0.62, fbm2(q * 1.9 + vec2(21.7, 4.3)));
	float low = 1.0 - smoothstep(0.30, 0.68, t);
	float forest = clamp((1.0 - steep) * low * (0.35 + 0.65 * patch) * (0.55 + 0.45 * detail), 0.0, 1.0);
	forest = smoothstep(0.18, 0.62, forest);

	// Rock: warm lower stone, paler high faces, dark strata bands, cooler steep faces.
	vec3 low_rock = vec3(0.40, 0.35, 0.29);
	vec3 high_rock = vec3(0.57, 0.55, 0.52);
	vec3 rock = mix(low_rock, high_rock, smoothstep(0.15, 0.85, t + (macro - 0.5) * 0.25));
	rock *= 0.80 + 0.34 * strata + (macro - 0.5) * 0.26;
	rock *= 1.0 + detail * (fine - 0.5) * 0.34;
	// Scanned cliff albedo (main's CC0 rock_cliff/rock_surface need, or the old rocky terrain
	// scan when none is fetched) modulates the procedural rock in world space.
	if (cliff_mix > 0.001) {
		vec2 uva = wp * cliff_scale;
		vec2 uvb = vec2(v_wpos.x * 0.7 - v_wpos.z * 0.7 + v_wpos.y * 0.35, v_wpos.y + wp.x * 0.2) * cliff_scale;
		vec3 sc = mix(texture(cliff_tex, uvb).rgb, texture(cliff_tex, uva).rgb, clamp(n.y * 1.4 - 0.1, 0.0, 1.0));
		rock *= mix(vec3(1.0), sc * cliff_tint * 2.2, cliff_mix * (0.35 + 0.65 * detail));
	}
	rock = mix(rock, rock * vec3(0.82, 0.86, 0.94), steep * 0.5);

	// Forest: deep muted mountain greens with tree-crown grain.
	vec3 forest_col = mix(vec3(0.10, 0.18, 0.11), vec3(0.20, 0.30, 0.16), patch);
	forest_col *= 0.75 + 0.5 * macro;
	forest_col *= 0.82 + detail * fine * 0.36;
	vec3 albedo = mix(rock, forest_col, forest * (1.0 - steep * 0.75));

	// Lit and shaded faces: soft-wrapped key light, sky fill on upward faces, cool bounce in
	// the shade so the shadow side reads blue-violet instead of black.
	vec3 L = normalize(light_dir);
	float ndl = dot(n, L);
	float wrap = max(ndl * 0.72 + 0.28 * (ndl * 0.5 + 0.5), 0.0);
	float sky = 0.55 + 0.45 * clamp(n.y, 0.0, 1.0);
	vec3 amb = amb_color * amb_energy * 0.62 * sky;
	vec3 key = light_color * light_energy * 0.40 * wrap;
	vec3 col = albedo * (amb + key);
	float shade = clamp(1.0 - wrap * 1.4, 0.0, 1.0);
	col += albedo * vec3(0.10, 0.13, 0.20) * shade * (1.0 - night * 0.5);

	// Aerial perspective: each farther layer is paler and bluer, its haze colour following
	// the time-of-day fog colour set from GDScript; local contrast fades with distance.
	col = mix(col, haze_color, haze);
	col = mix(col, haze_color * (0.92 + 0.16 * macro), haze * 0.25);

	// Storm: violet-grey desaturation, never a warm glow.
	col = mix(col, vec3(dot(col, vec3(0.333))) * vec3(0.92, 0.94, 1.02) * 0.82, storm * 0.4);

	// Mist pooled at the foot: the upper edge is broken by slow drifting world-space noise
	// and coloured from the same fog colour, so the base melts into the valley haze.
	if (v_wpos.y < mist_top * 1.9) {
		float drift = TIME * 0.006;
		float mn = fbm2(vec2(wp.x * 0.011 + drift + seed, wp.y * 0.011 - drift * 0.6));
		float edge = mist_top * (0.62 + 0.75 * mn);
		float mist = (1.0 - smoothstep(edge * 0.45, edge, v_wpos.y)) * mist_strength;
		mist = clamp(mist * (0.62 + 0.55 * mn), 0.0, 1.0);
		col = mix(col, mist_color, mist);
	}

	ALBEDO = max(col, vec3(0.0));
}
