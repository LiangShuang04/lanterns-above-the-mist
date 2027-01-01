shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
// Story 020 beast skin: matte organic surfaces with procedural wrinkles/pores (hide, fur),
// separate rough plates with per-plate value and worn edges (scale), cracked stone and
// pitted bone. Backs are darker and bellies paler; no clearcoat/rim/subsurface/backlight.

uniform vec3 tint_color : source_color = vec3(0.5, 0.45, 0.38);
uniform int slot_kind = 0; // 0 hide, 1 fur, 2 scale, 3 stone, 4 bone
uniform float detail_scale = 8.0;
uniform float bump_strength = 0.9;
uniform float roughness_base = 0.95;
uniform float specular_amount = 0.1;
uniform float seed = 0.0;
uniform float back_darken = 0.52;
uniform float belly_pale = 1.55;
uniform float belly_mix = 0.35;
uniform vec3 belly_color : source_color = vec3(0.86, 0.80, 0.70);
uniform vec3 moss_color : source_color = vec3(0.17, 0.24, 0.13);
uniform float moss_amount = 0.85;

varying vec3 local_pos;
varying vec3 local_n;
varying vec3 view_x;
varying vec3 view_y;
varying vec3 view_z;
varying float up_face;

float hash21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float vnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float n000 = hash31(i);
	float n100 = hash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash31(i + vec3(1.0, 1.0, 1.0));
	float nx00 = mix(n000, n100, f.x);
	float nx10 = mix(n010, n110, f.x);
	float nx01 = mix(n001, n101, f.x);
	float nx11 = mix(n011, n111, f.x);
	return mix(mix(nx00, nx10, f.y), mix(nx01, nx11, f.y), f.z);
}

float fbm3(vec3 p) {
	float value = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 4; i++) {
		value += amp * vnoise3(p);
		p = p * 2.03 + vec3(17.1, 3.7, 9.3);
		amp *= 0.5;
	}
	return value;
}

// One staggered grid of overlapping plates. Returns (height, per-plate value, worn rim, groove).
// Each plate cell gets its own radius and chipped wear so scale size and wear vary.
vec4 scale_proj(vec2 uv, float s) {
	vec2 cell = floor(uv);
	float d1 = 8.0;
	float d2 = 8.0;
	float id = 0.0;
	float radius = 0.56;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 c = cell + vec2(float(i), float(j));
			float offset = mod(c.y, 2.0) * 0.5;
			vec2 center = c + vec2(0.5 + offset, 0.5);
			float d = length(uv - center);
			if (d < d1) {
				d2 = d1;
				d1 = d;
				id = hash21(c + s);
				radius = mix(0.40, 0.60, hash21(c + s * 3.7 + 11.0));
			} else if (d < d2) {
				d2 = d;
			}
		}
	}
	float dome = 1.0 - smoothstep(0.05, radius, d1);
	float edge = d2 - d1;
	float groove = 1.0 - smoothstep(0.0, 0.10, edge);
	float worn = smoothstep(radius * 0.62, radius * 0.92, d1) * (1.0 - smoothstep(radius * 0.97, radius * 1.22, d1));
	worn *= 0.45 + 0.55 * vnoise3(vec3(uv * 1.3, s * 2.1));
	float chip = smoothstep(0.60, 0.86, vnoise3(vec3(uv * 2.3 + id * 4.0, s * 3.3)));
	float value = mix(0.74, 1.22, id) * (1.0 - chip * 0.12);
	return vec4(dome * (1.0 - chip * 0.35), value, worn, groove);
}

vec4 pattern(vec3 p, vec3 n, float s) {
	vec3 sv = vec3(s * 13.1, s * 7.7, s * 3.3);
	if (slot_kind == 2) {
		vec3 wn = pow(abs(n), vec3(6.0));
		wn /= max(wn.x + wn.y + wn.z, 0.0001);
		vec4 acc = vec4(0.0);
		if (wn.y > 0.02) {
			acc += scale_proj(p.xz + vec2(1.3, 4.7), s) * wn.y;
		}
		if (wn.x > 0.02) {
			acc += scale_proj(p.zy + vec2(2.9, 8.1), s + 1.7) * wn.x;
		}
		if (wn.z > 0.02) {
			acc += scale_proj(p.xy + vec2(5.3, 0.6), s + 3.1) * wn.z;
		}
		return acc;
	}
	if (slot_kind == 3) {
		float big = fbm3(p * 0.8 + sv);
		float ridge = 1.0 - abs(2.0 * fbm3(p * 1.4 + sv * 1.3) - 1.0);
		float fine = fbm3(p * 4.0 + sv * 2.1);
		float crack = smoothstep(0.80, 0.98, ridge) * smoothstep(0.30, 0.70, big);
		float h = ridge * 0.4 + fine * 0.35 - crack * 0.55;
		float tone = mix(0.6, 1.3, smoothstep(0.2, 0.8, big * 0.6 + fine * 0.4));
		return vec4(h, tone, crack, 0.0);
	}
	if (slot_kind == 4) {
		float fine = fbm3(p * 3.2 + sv);
		float ridge = 1.0 - abs(2.0 * fbm3(p * 1.8 + sv * 1.4) - 1.0);
		float pores = smoothstep(0.32, 0.03, vnoise3(p * 8.5 + sv * 2.2));
		float h = ridge * 0.35 + fine * 0.4 - pores * 0.4;
		float tone = mix(0.68, 1.16, smoothstep(0.25, 0.8, fbm3(p * 1.1 + sv * 0.6)));
		return vec4(h, tone, 0.0, pores);
	}
	if (slot_kind == 1) {
		vec3 fp = vec3(p.x * 1.7, p.y * 0.55, p.z * 1.7);
		float strands = fbm3(fp * 1.3 + sv);
		float ridge = 1.0 - abs(2.0 * fbm3(fp * 0.9 + sv * 1.2) - 1.0);
		float fine = fbm3(p * 4.2 + sv * 2.0);
		float h = ridge * 0.45 + strands * 0.3 + fine * 0.25;
		float tone = mix(0.78, 1.20, smoothstep(0.28, 0.72, strands * 0.65 + fine * 0.35));
		return vec4(h, tone, 0.0, ridge);
	}
	// Plain grey-brown hide: large directional skin folds wrapping the body, fine pores, flat tone (no mottle).
	float fold_noise = fbm3(vec3(p.x * 0.38, p.y * 0.38, p.z * 0.75) + sv * 0.6);
	float folds = 1.0 - abs(2.0 * fold_noise - 1.0);
	float fold_ridge = smoothstep(0.40, 0.92, folds);
	float fine = fbm3(p * 3.0 + sv * 1.8);
	float pores = smoothstep(0.34, 0.04, vnoise3(p * 6.0 + sv * 2.6));
	float h = folds * 0.68 + fine * 0.18 - pores * 0.5;
	float tone = mix(0.94, 1.06, smoothstep(0.30, 0.70, fine));
	return vec4(h, tone, pores, fold_ridge);
}

void vertex() {
	local_pos = VERTEX;
	local_n = NORMAL;
	view_x = MODELVIEW_MATRIX[0].xyz;
	view_y = MODELVIEW_MATRIX[1].xyz;
	view_z = MODELVIEW_MATRIX[2].xyz;
	up_face = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz).y;
}

void fragment() {
	vec3 n0 = normalize(local_n);
	vec3 p = local_pos * detail_scale;
	vec4 pat = pattern(p, n0, seed);
	float eps = 0.055;
	float h0 = pat.x;
	float hx = pattern(p + vec3(eps, 0.0, 0.0), n0, seed).x;
	float hy = pattern(p + vec3(0.0, eps, 0.0), n0, seed).x;
	float hz = pattern(p + vec3(0.0, 0.0, eps), n0, seed).x;
	vec3 grad = vec3(hx - h0, hy - h0, hz - h0) / eps;
	grad -= n0 * dot(grad, n0);
	grad = grad / (1.0 + length(grad) * 0.35);
	vec3 n_obj = normalize(n0 - grad * bump_strength);
	NORMAL = normalize(view_x * n_obj.x + view_y * n_obj.y + view_z * n_obj.z);

	float back = smoothstep(-0.35, 0.72, up_face);
	vec3 base = tint_color * pat.y;
	float roughness = roughness_base;
	float crease = 0.0;
	if (slot_kind == 2) {
		float worn = clamp(pat.z, 0.0, 1.0);
		float groove = clamp(pat.w, 0.0, 1.0);
		vec3 worn_col = mix(tint_color, vec3(0.62, 0.54, 0.42), 0.55) * 1.06;
		base = mix(base, worn_col, worn * 0.55);
		base *= mix(0.58, 1.0, 1.0 - groove);
		roughness = clamp(roughness_base + worn * 0.05 + groove * 0.05, 0.0, 1.0);
		crease = groove;
	} else if (slot_kind == 0) {
		base *= mix(0.96, 1.06, smoothstep(-0.10, 0.45, h0));
		base *= mix(0.92, 1.0, clamp(pat.w, 0.0, 1.0));
		roughness = clamp(roughness_base + pat.z * 0.02, 0.0, 1.0);
		crease = clamp(1.0 - pat.w, 0.0, 1.0);
	} else if (slot_kind == 1) {
		base *= mix(0.66, 1.08, smoothstep(-0.18, 0.55, h0));
		base *= mix(0.78, 1.0, 1.0 - clamp(pat.z, 0.0, 1.0));
		roughness = clamp(roughness_base + pat.z * 0.03, 0.0, 1.0);
		crease = smoothstep(0.42, 0.08, pat.w);
	} else if (slot_kind == 3) {
		base *= mix(0.78, 1.08, smoothstep(-0.12, 0.5, h0));
		crease = clamp(pat.z, 0.0, 1.0);
	} else {
		base *= mix(0.78, 1.08, smoothstep(-0.12, 0.5, h0));
	}
	vec3 back_col = base * back_darken;
	vec3 belly_col = mix(base, belly_color, belly_mix) * belly_pale;
	vec3 color = mix(belly_col, back_col, back);
	float moss_patch = smoothstep(0.42, 0.80, fbm3(p * 0.24 + vec3(seed * 5.3, seed * 2.9, seed * 1.7)));
	float crease_patch = smoothstep(0.38, 0.78, fbm3(p * 0.52 + vec3(seed * 1.9, seed * 6.1, seed * 3.7)));
	float back_mask = smoothstep(0.25, 0.90, up_face);
	float moss = clamp((back_mask * moss_patch * 0.9 + crease * crease_patch * 0.45) * moss_amount, 0.0, 0.85);
	color = mix(color, moss_color * (0.9 + 0.25 * moss_patch), moss);
	ALBEDO = color;
	ROUGHNESS = clamp(roughness + moss * 0.08, 0.0, 1.0);
	METALLIC = 0.0;
	SPECULAR = specular_amount;
}
