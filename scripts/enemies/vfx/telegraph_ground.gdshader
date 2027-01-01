shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

// Shared telegraph ground-mark shader (lit by the scene, no unshaded paint):
// - cracked earth fissures from a warped Voronoi network + FastNoiseLite NoiseTexture2D grit
// - broken rim lines of cracks / lifted soil with irregular width and gaps
// - fill/front advances with progress and completes at the hit (progress = 1)
// - energy glows only inside cracks and brightens toward the hit
// - frost mode: mist/frost creeping over grass with a torn edge (violet circle)
uniform vec4 tint : source_color = vec4(0.8, 0.35, 0.15, 1.0);
uniform float base_alpha : hint_range(0.0, 1.0) = 0.35;
uniform float progress : hint_range(0.0, 1.0) = 0.0;
uniform int shape = 0;
uniform vec2 origin_xz = vec2(0.0, 0.0);
uniform vec2 axis_xz = vec2(0.0, -1.0);
uniform float extent = 1.0;
uniform float half_extent = 1.0;
uniform float is_fill = 0.0;
uniform float frost = 0.0;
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
	if (is_fill < 0.5) {
		// lifted soil/crack lip: small irregular raise of the rim geometry above the ground
		VERTEX.y += 0.015 + 0.035 * sin(world_pos.x * 8.3 + world_pos.z * 2.9) * sin(world_pos.z * 9.7 - world_pos.x * 2.3);
	}
}

void fragment() {
	vec2 wp = world_pos.xz;
	vec2 n_uv = wp * noise_scale;
	float n1 = texture(noise_tex, n_uv).r;
	float n2 = texture(noise_tex, n_uv * 2.3 + vec2(0.37, 0.61)).r;
	float n3 = texture(noise_tex, n_uv * 0.55 + vec2(0.11, 0.43)).r;
	float n4 = texture(noise_tex, n_uv * 0.55 + vec2(0.53, 0.17)).r;
	float edge_dist = worley_edge((wp + vec2(n3 - 0.5, n4 - 0.5) * 0.9) * 0.85);
	float crack = 1.0 - smoothstep(0.0, 0.085, edge_dist + (n2 - 0.5) * 0.035);
	float crack_core = pow(crack, 1.5);
	float gap_mask = smoothstep(0.26, 0.62, n1 * 0.65 + n3 * 0.45);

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

	float soft_edge = smoothstep(0.0, 0.32, edge);
	vec3 earth = mix(tint.rgb * 0.16, tint.rgb * 0.38, n2);
	vec3 ember = tint.rgb * (1.30 + 0.55 * n2);
	vec3 col = earth;
	float emission_mix = 0.0;
	float alpha = base_alpha;

	if (is_fill > 0.5 && shape > 0) {
		float front = clamp(progress, 0.0, 1.0);
		float behind = clamp((front - reach) / max(front, 0.001), 0.0, 1.0);
		float inner_fade = mix(1.0, 0.42, smoothstep(0.0, 1.0, behind));
		float edge_warp = (n2 - 0.5) * 0.16;
		float revealed = smoothstep(front + 0.01, front - 0.03, reach + edge_warp);
		float front_band = exp(-pow((reach - front) / 0.06, 2.0)) * step(0.004, front);
		if (frost > 0.5) {
			// frost/mist creeping over grass: visible torn area from the first frame, fill advances inside
			float torn = smoothstep(0.26, 0.60, n1 * 0.62 + n3 * 0.48 + edge * 0.30);
			float torn_edge = 1.0 - smoothstep(0.66, 0.99, reach + (n4 - 0.5) * 0.42 + (n2 - 0.5) * 0.18);
			float body = clamp(torn * 0.7 + 0.3, 0.0, 1.0) * torn_edge;
			float preview = 0.52;
			alpha = base_alpha * mix(preview, 1.15, revealed * inner_fade) * (0.50 + 0.50 * body);
			alpha += base_alpha * front_band * 1.1 * body;
			alpha += base_alpha * torn_edge * crack_core * 0.45;
			col = mix(tint.rgb * 0.80 + vec3(0.16), tint.rgb * 1.15 + vec3(0.12), n2 * body);
			emission_mix = crack_core * mix(0.60, 1.6, front) + front_band * 0.5;
		} else {
			float preview = 0.55;
			float body = revealed * inner_fade;
			alpha = base_alpha * soft_edge * mix(preview, 1.18, body) * mix(0.70, 1.0, n1) * (1.0 - 0.30 * crack);
			alpha += base_alpha * soft_edge * crack_core * 0.45;
			alpha += base_alpha * soft_edge * front_band * 1.0;
			col = mix(earth, ember * 0.85, crack_core * 0.75);
			emission_mix = crack_core * mix(0.62, 1.75, front) + front_band * 0.42;
		}
	} else {
		// broken rim/cracks: irregular width and gaps, lifted soil lip, dark soil + energy inside cracks
		float width_mod = 0.55 + 0.65 * n2;
		float breaks = smoothstep(0.14, 0.48, n1 * 0.62 + n3 * 0.48);
		float line = mix(0.60, 1.0, crack_core) * width_mod * breaks;
		if (shape > 0) {
			line *= smoothstep(0.0, 0.25, edge) * 0.7 + 0.3;
		}
		float pulse = 0.90 + 0.10 * sin(TIME * 5.0);
		alpha = base_alpha * line * pulse * mix(0.70, 1.0, n1) * mix(0.65, 1.0, progress);
		col = mix(earth * 0.85, ember, crack_core * 0.85);
		emission_mix = crack_core * breaks * mix(0.85, 2.1, progress);
	}

	ALBEDO = col;
	EMISSION = ember * emission_mix * 1.35;
	ROUGHNESS = 1.0;
	SPECULAR = 0.04;
	METALLIC = 0.0;
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	ALPHA = clamp(alpha, 0.0, 1.0);
}
