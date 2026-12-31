shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_mix;

// Shared telegraph ground-mark shader: cracked-earth fissures, grit breakup, soft inner
// fade and an advancing fill/front that reaches the outer edge at progress = 1 (the hit).
// Shapes are described in world space so meshes keep their exact geometry without UVs.
uniform vec4 tint : source_color = vec4(0.8, 0.35, 0.15, 1.0);
uniform float base_alpha : hint_range(0.0, 1.0) = 0.35;
uniform float progress : hint_range(0.0, 1.0) = 0.0;
uniform int shape = 0;
uniform vec2 origin_xz = vec2(0.0, 0.0);
uniform vec2 axis_xz = vec2(0.0, -1.0);
uniform float extent = 1.0;
uniform float half_extent = 1.0;
uniform float is_fill = 0.0;
uniform sampler2D noise_tex : filter_linear, repeat_enable;
uniform float noise_scale = 0.26;

varying vec3 world_pos;

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

float worley_edge(vec2 p) {
	vec2 ip = floor(p);
	vec2 fp = fract(p);
	float f1 = 8.0;
	float f2 = 8.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 o = hash22(ip + g);
			float dist = length(g + o - fp);
			if (dist < f1) {
				f2 = f1;
				f1 = dist;
			} else if (dist < f2) {
				f2 = dist;
			}
		}
	}
	return f2 - f1;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 wp = world_pos.xz;
	vec2 n_uv = wp * noise_scale;
	float grit = texture(noise_tex, n_uv).r;
	float grit_fine = texture(noise_tex, n_uv * 3.7 + vec2(0.37, 0.61)).r;
	float warp_a = texture(noise_tex, n_uv * 0.55 + vec2(0.11, 0.43)).r - 0.5;
	float warp_b = texture(noise_tex, n_uv * 0.55 + vec2(0.53, 0.17)).r - 0.5;
	float edge_dist = worley_edge((wp + vec2(warp_a, warp_b) * 0.9) * 0.85);
	float crack = 1.0 - smoothstep(0.0, 0.08, edge_dist + (grit_fine - 0.5) * 0.035);

	float reach = 1.0;
	float edge = 1.0;
	vec2 p = wp - origin_xz;
	vec2 axis = normalize(axis_xz);
	vec2 right = vec2(-axis.y, axis.x);
	float along = dot(p, axis);
	float lateral = dot(p, right);
	if (shape == 1) {
		reach = clamp(along / max(extent, 0.001), 0.0, 1.0);
		edge = 1.0 - clamp(abs(lateral) / max(half_extent, 0.001), 0.0, 1.0);
	} else if (shape == 2) {
		float r = length(p);
		reach = clamp(r / max(extent, 0.001), 0.0, 1.0);
		float ang = atan(lateral, along);
		edge = 1.0 - clamp(abs(ang) / max(half_extent, 0.001), 0.0, 1.0);
	} else if (shape == 3) {
		float r = length(p);
		reach = clamp(r / max(extent, 0.001), 0.0, 1.0);
		edge = 1.0 - smoothstep(0.78, 1.0, reach);
	}

	float soft_edge = smoothstep(0.0, 0.30, edge);
	float crack_mod = 1.0 - 0.72 * crack;
	vec3 earth = tint.rgb * (0.58 + 0.42 * grit);
	vec3 glow_col = tint.rgb * (1.35 + 0.35 * grit_fine);
	vec3 col = mix(earth, glow_col, crack * 0.85);
	float alpha = base_alpha;

	if (is_fill > 0.5 && shape > 0) {
		float front = clamp(progress, 0.0, 1.0);
		float behind = clamp((front - reach) / max(front, 0.001), 0.0, 1.0);
		float inner_fade = mix(1.0, 0.24, smoothstep(0.0, 1.0, behind));
		float revealed = smoothstep(front + 0.004, front - 0.02, reach);
		float front_band = exp(-pow((reach - front) / 0.055, 2.0)) * step(0.004, front);
		float preview = 0.10;
		float body = revealed * inner_fade;
		alpha = base_alpha * soft_edge * crack_mod * max(preview, body);
		alpha += base_alpha * soft_edge * front_band * 1.55;
		col = mix(col, tint.rgb * 1.75 + vec3(0.12), clamp(front_band * 1.4, 0.0, 1.0));
	} else {
		float pulse = 0.84 + 0.16 * sin(TIME * 5.5);
		float progress_glow = mix(0.82, 1.28, clamp(progress, 0.0, 1.0));
		alpha = base_alpha * pulse * progress_glow * soft_edge * mix(1.0, 0.78 + 0.22 * grit, 0.6) * mix(1.0, crack_mod, 0.35);
		col = mix(col, tint.rgb * 1.3, crack * 0.55);
	}

	ALBEDO = col;
	EMISSION = col * 0.55;
	ALPHA = clamp(alpha, 0.0, 1.0);
}
