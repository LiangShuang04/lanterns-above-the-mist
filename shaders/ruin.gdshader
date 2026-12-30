// Weathered concrete laid on by WORLD position at real size (no stretching on any wall size):
// triplanar scan, grime rising from the ground, rain streaks under the top edge, sand dust on
// faces that look up and a sand drift blended in at the foot. Upgrades 31, 38, 58.
// Trim sheet: concrete on the left half of each texture, rust on the right; vertex colour
// red = 1 marks rebar, so a ruin and its rebar are one mesh, one material, one draw call.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D arm_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float metres = 2.7;
uniform float rust_metres = 0.6;
uniform vec3 tint : source_color = vec3(1.0);
uniform vec3 dust_color : source_color = vec3(0.60, 0.50, 0.38);
uniform float bump = 1.0;
instance uniform float base_y = 0.0;
instance uniform float top_y = 3.0;
instance uniform float shade = 1.0;
instance uniform float warm = 0.0;

varying vec3 wp;
varying vec3 wn;
varying float rust;

float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + 1.0), f.x), f.y);
}
// one tile of the trim sheet, wrapped by hand; gradients from the unwrapped coordinate keep
// the mip level right at the wrap
vec4 tile(sampler2D t, vec2 u, float id) {
	vec2 g = fract(u) * vec2(0.49, 0.98) + vec2(0.005 + id * 0.5, 0.01);
	return textureGrad(t, g, dFdx(u) * vec2(0.5, 1.0), dFdy(u) * vec2(0.5, 1.0));
}
// two sizes mixed by noise so the tiling disappears
vec4 one(sampler2D t, vec2 u) {
	float id = step(0.5, rust);
	vec4 a = tile(t, u, id);
	vec4 b = tile(t, mat2(vec2(0.8, -0.6), vec2(0.6, 0.8)) * u * 0.37 + 3.7, id);
	return mix(a, b, smoothstep(0.35, 0.65, vnoise(u * 0.31)));
}

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	rust = COLOR.r;
}

void fragment() {
	vec3 n = normalize(wn);
	vec3 w = pow(abs(n), vec3(5.0));
	w /= w.x + w.y + w.z;
	vec3 p = wp / mix(metres, rust_metres, step(0.5, rust));
	vec3 col = one(albedo_tex, p.zy).rgb * w.x + one(albedo_tex, p.xz).rgb * w.y + one(albedo_tex, p.xy).rgb * w.z;
	vec3 arm = one(arm_tex, p.zy).rgb * w.x + one(arm_tex, p.xz).rgb * w.y + one(arm_tex, p.xy).rgb * w.z;
	// whiteout-blended triplanar normal
	vec3 tx = one(normal_tex, p.zy).xyz * 2.0 - 1.0;
	vec3 ty = one(normal_tex, p.xz).xyz * 2.0 - 1.0;
	vec3 tz = one(normal_tex, p.xy).xyz * 2.0 - 1.0;
	tx.xy *= bump; ty.xy *= bump; tz.xy *= bump;
	tx = vec3(tx.xy + n.zy, abs(tx.z) * n.x);
	ty = vec3(ty.xy + n.xz, abs(ty.z) * n.y);
	tz = vec3(tz.xy + n.xy, abs(tz.z) * n.z);
	vec3 nw = normalize(tx.zyx * w.x + ty.xzy * w.y + tz.xyz * w.z);

	float h = wp.y - base_y;
	float big = vnoise(wp.xz * 0.35 + wp.y * 0.2);
	float fine = vnoise(wp.xz * 2.3 + wp.y * 1.7);
	// grime rising from the ground, ragged
	float grime = (1.0 - smoothstep(0.0, 0.5 + 0.7 * big, h)) * 0.38;
	// rain streaks running down from the top edge
	float lane = vnoise(vec2((wp.x + wp.z) * 3.1, 0.0)) * vnoise(vec2((wp.x - wp.z) * 0.9, wp.y * 0.25));
	float streak = smoothstep(0.35, 0.8, lane) * smoothstep(top_y - 2.5, top_y - 0.1, wp.y) * (1.0 - w.y) * 0.30;
	// dust on faces that look up, a sand drift blended in at the foot
	float up = smoothstep(0.55, 0.9, n.y) * (0.55 + 0.45 * fine);
	float drift = (1.0 - smoothstep(0.05, 0.45 + 0.35 * big, h)) * (0.6 + 0.4 * fine);
	float dust = clamp(max(up * 0.85, drift), 0.0, 1.0) * (1.0 - 0.8 * step(0.5, rust));
	col *= mix(tint * shade, vec3(0.38, 0.25, 0.19), step(0.5, rust)) * mix(0.85, 1.12, big) * mix(vec3(1.0), vec3(1.16, 0.86, 0.70), warm);
	col *= 1.0 - grime - streak;
	ALBEDO = mix(col, dust_color * mix(0.85, 1.05, fine), dust);
	ROUGHNESS = clamp(mix(arm.g, 1.0, dust), 0.3, 1.0);
	METALLIC = 0.3 * step(0.5, rust);
	AO = arm.r;
	AO_LIGHT_AFFECT = 0.25;
	NORMAL = normalize((VIEW_MATRIX * vec4(mix(nw, n, dust * 0.7), 0.0)).xyz);
}
