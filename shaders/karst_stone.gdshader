// Distant karst cliffs and floating mountains: mid-dark grey limestone with warm buff strata
// and beds, deep vertical fluting, dark water streaks and sharp vertical cracks, and clear
// dark-green vegetation patches on ledges and crowns (world normal + geometry hint + noise,
// capped by veg_coverage). Per-ring aerial perspective is only a gentle tint toward a
// blue-grey haze (haze uniform) and dims at night (night uniform); no emission, so peaks are
// dark at night rather than glowing blue-white.
// When the CC0 rock scans are present the material also enables world-triplanar normal
// mapping at two scales (normal_strength > 0), deeper albedo contrast and stronger strata;
// the defaults below (normal_strength 0, gain 1) keep the old look without the scans.
// Vertex COLOR.a = geometry vegetation hint (crowns/ledges/trees), COLOR.rgb = stone tint.
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D stone_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float stone_scale = 0.04;
uniform float moss_scale = 0.12;
uniform float normal_strength = 0.0;
uniform float rock_contrast = 1.76;
uniform float detail_contrast = 0.84;
uniform float strata_gain = 1.0;
uniform vec3 stone_tint : source_color = vec3(0.58, 0.52, 0.42);
uniform vec3 grey_tint : source_color = vec3(0.48, 0.47, 0.44);
uniform vec3 dark_tint : source_color = vec3(0.27, 0.26, 0.24);
uniform vec3 moss_tint : source_color = vec3(0.09, 0.20, 0.075);
uniform vec3 grass_tint : source_color = vec3(0.15, 0.29, 0.10);
uniform float veg_coverage : hint_range(0.0, 0.4) = 0.40;
uniform float haze : hint_range(0.0, 1.0) = 0.0;
uniform vec3 haze_color = vec3(0.24, 0.29, 0.36);
uniform float night : hint_range(0.0, 1.0) = 0.0;

varying vec3 wpos;
varying vec3 wnrm;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// The stone/moss textures are sampled linear (source_color); back to perceptual values so
// thresholds and contrast stay meaningful.
float percept(float v) {
	return pow(clamp(v, 0.0, 1.0), 0.4545);
}

float luma(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

vec3 triplanar(sampler2D tex, vec3 p, vec3 n) {
	vec3 w = pow(abs(n), vec3(6.0));
	w /= (w.x + w.y + w.z);
	vec3 x = texture(tex, p.zy).rgb;
	vec3 y = texture(tex, p.xz).rgb;
	vec3 z = texture(tex, p.xy).rgb;
	return x * w.x + y * w.y + z * w.z;
}

// World-triplanar tangent-space normal swizzled into world space (perturbation vector).
vec3 triplanar_perturb(vec3 p, vec3 n, float scale) {
	vec3 w = pow(abs(n), vec3(6.0));
	w /= (w.x + w.y + w.z);
	vec3 tx = texture(normal_tex, p.zy * scale).xyz * 2.0 - 1.0;
	vec3 ty = texture(normal_tex, p.xz * scale).xyz * 2.0 - 1.0;
	vec3 tz = texture(normal_tex, p.xy * scale).xyz * 2.0 - 1.0;
	vec3 px = vec3(tx.z, tx.y, tx.x);
	vec3 py = vec3(ty.x, ty.z, ty.y);
	vec3 pz = vec3(tz.x, tz.y, tz.z);
	return px * w.x + py * w.y + pz * w.z;
}

void fragment() {
	vec3 n = normalize(wnrm);
	vec3 p = wpos;
	// --- scan normal maps at two world scales (crevices read from 50-300 m)
	if (normal_strength > 0.0) {
		vec3 pert = triplanar_perturb(p, n, stone_scale) * 0.55 + triplanar_perturb(p, n, stone_scale * 3.2) * 0.45;
		pert -= n * dot(pert, n);
		vec3 wn2 = normalize(n + pert * normal_strength);
		NORMAL = normalize((VIEW_MATRIX * vec4(wn2, 0.0)).xyz);
	}
	float steep = 1.0 - smoothstep(0.12, 0.72, n.y);
	// --- large-scale tonal variation across the rock face
	vec3 macro_tex = triplanar(stone_tex, p * stone_scale * 0.22 + vec3(11.0, 3.0, 7.0), n);
	float macro = percept(luma(macro_tex));
	// --- rock texture triplanar detail at two scales
	vec3 rock = triplanar(stone_tex, p * stone_scale, n);
	float rock_p = percept(luma(rock));
	vec3 detail_tex = triplanar(stone_tex, p * stone_scale * 3.2 + vec3(0.3, 1.7, 4.1), n);
	float detail = percept(luma(detail_tex));
	// horizontal strata: warped beds following height, alternating grey and warm buff
	float warp = texture(stone_tex, p.xz * 0.0045).r - 0.5;
	float strata_coord = p.y * 0.075 + warp * 2.4 + dot(p.xz, vec2(0.007, 0.010));
	float beds = 0.5 + 0.5 * sin(strata_coord * 6.28318);
	float bed_soft = smoothstep(0.22, 0.82, beds);
	float thin_beds = 0.5 + 0.5 * sin(strata_coord * 16.0 + 1.7);
	float buff_raw = clamp(0.16 + 0.62 * bed_soft + 0.16 * thin_beds + 0.42 * (macro - 0.5), 0.0, 1.0);
	float buff = clamp(0.5 + (buff_raw - 0.5) * strata_gain, 0.0, 1.0);
	vec3 stone = mix(grey_tint, stone_tint, buff);
	stone *= 1.0 + (rock_p - 0.5) * rock_contrast;
	stone *= 1.0 + (detail - 0.5) * detail_contrast;
	// --- dark vertical water streaks running down the cliff faces
	float streak_a = percept(texture(stone_tex, vec2((p.x * 0.8 + p.z * 0.6) * 0.055, p.y * 0.0042)).r);
	float streak_b = percept(texture(stone_tex, vec2((p.x * 0.55 - p.z * 0.85) * 0.12, p.y * 0.0075 + 0.37)).g);
	float streak = streak_a * 0.65 + streak_b * 0.35;
	float groove = smoothstep(0.52, 0.82, 1.0 - streak);
	float wet = steep * smoothstep(0.58, 0.86, streak);
	// --- sharp vertical cracks
	float crack_n = percept(texture(stone_tex, vec2((p.x * 0.5 - p.z * 0.9) * 0.045, p.y * 0.006 + 0.7)).b);
	float cracks = smoothstep(0.66, 0.86, crack_n) * smoothstep(0.35, 0.72, streak_a);
	float crack2 = smoothstep(0.72, 0.90, percept(texture(stone_tex, vec2((p.x * 0.7 + p.z * 0.7) * 0.09, p.y * 0.014 + 0.2)).r)) * steep;
	float dark = clamp(groove * 0.38 + wet * 0.5 + cracks * 0.65 + crack2 * 0.32, 0.0, 1.0);
	stone = mix(stone, dark_tint * (0.78 + 0.45 * rock_p), dark);
	// --- vegetation: dark green only in patches on ledges and crowns (world normal + geometry
	// hint) where the noise agrees; total blend capped by veg_coverage (<= 40%, more on top).
	float moss_detail = percept(triplanar(stone_tex, p * moss_scale * 0.35, n).g);
	float hint = clamp(COLOR.a, 0.0, 1.0);
	float up = smoothstep(0.20, 0.70, n.y * 1.5 + hint * 0.95 + (moss_detail - 0.5) * 0.30);
	float patch = percept(texture(stone_tex, p.xz * 0.022 + p.y * 0.017).g);
	patch = smoothstep(0.28, 0.62, patch * 0.72 + streak_b * 0.28);
	float veg = up * (0.64 + 0.36 * patch) * (0.88 + 0.55 * hint);
	float lo = 0.74 - veg_coverage;
	float mask = smoothstep(lo, lo + 0.15, veg) * 0.96;
	vec3 moss = triplanar(moss_tex, p * moss_scale, n);
	float moss_p = percept(luma(moss));
	vec3 green = mix(moss_tint, grass_tint, clamp(moss_p, 0.0, 1.0));
	green *= 0.60 + 0.72 * moss_p;
	vec3 col = mix(stone, green, mask) * COLOR.rgb;
	// tiny in-mesh conifers (vertex alpha 1.0) stay dark green
	float tree = step(0.94, COLOR.a) * smoothstep(0.05, 0.35, n.y + 0.30);
	col = mix(col, green * 2.2, tree);
	// --- gentle aerial perspective: tint toward a blue-grey haze, never white; dimmer at night
	vec3 haze_col = haze_color * mix(1.0, 0.38, night);
	col = mix(col, haze_col, haze);
	col *= mix(1.0, 0.72, night);
	ALBEDO = col;
	ROUGHNESS = 0.95;
	SPECULAR = 0.12;
	BACKLIGHT = green * 0.10 * mask;
}
