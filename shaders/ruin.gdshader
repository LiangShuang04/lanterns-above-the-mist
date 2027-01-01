// Broken ruin walls and slabs: pale carved granite like the temple, from the carved_stone
// scan (CC0 rock_08, 2 m real tile through ScanLibrary) laid on by WORLD position so nothing
// stretches. The trim-sheet textures stay as the fallback when the scan is not fetched, and
// vertex colour red still marks the dark trim (stone or dull aged bronze) so a ruin is one
// mesh, one material, one call. Crisp stepped block joints on vertical faces with varying
// course heights (0.35-0.60 m), some joints missing, a few hairline cracks crossing blocks,
// slight tone difference per block and joints broken where the slab splits, neutral stone
// with only fine speckle (no broad colour blotches), dull-olive moss only low at the foot
// and on shaded north (-Z) faces with ragged noisy edges, and no green/teal tint or
// coloured glow anywhere in albedo.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D arm_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stone_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stone_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stone_arm : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float stone_scan = 0.0;
uniform float scan_metres = 2.0;
uniform float metres = 2.7;
uniform float rust_metres = 0.6;
uniform vec3 tint : source_color = vec3(1.0);
uniform vec3 dust_color : source_color = vec3(0.58, 0.56, 0.53);
uniform float bump = 1.0;
uniform float moss_strength = 1.0;
uniform float relief_strength = 1.0;
uniform float rain_wetness = 1.0;
uniform float rain_wet = 0.0;
instance uniform float base_y = 0.0;
instance uniform float top_y = 3.0;
instance uniform float shade = 1.0;
instance uniform float warm = 0.0;

varying vec3 wp;
varying vec3 wn;
varying vec2 np;
varying float rust;

float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + 1.0), f.x), f.y);
}
// one tile of the fallback trim sheet, wrapped by hand; gradients from the unwrapped
// coordinate keep the mip level right at the wrap
vec4 tile(sampler2D t, vec2 u, float id) {
	vec2 g = fract(u) * vec2(0.49, 0.98) + vec2(0.005 + id * 0.5, 0.01);
	return textureGrad(t, g, dFdx(u) * vec2(0.5, 1.0), dFdy(u) * vec2(1.0, 1.0));
}
// fallback trim sheet: two sizes mixed by noise so the tiling disappears
vec4 one(sampler2D t, vec2 u) {
	float id = step(0.5, rust);
	vec4 a = tile(t, u, id);
	vec4 b = tile(t, mat2(vec2(0.8, -0.6), vec2(0.6, 0.8)) * u * 0.37 + 3.7, id);
	return mix(a, b, smoothstep(0.35, 0.65, vnoise(u * 0.31)));
}
// carved stone scan at real size: one crisp sample per projection
vec4 stone_tex(sampler2D trim_t, sampler2D scan_t, vec2 u) {
	if (stone_scan > 0.5) {
		return texture(scan_t, u);
	}
	return one(trim_t, u);
}

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	np = NODE_POSITION_WORLD.xz;
	rust = COLOR.r;
}

void fragment() {
	vec3 n = normalize(wn);
	vec3 w = pow(abs(n), vec3(5.0));
	w /= w.x + w.y + w.z;
	float trim = step(0.5, rust);
	float tile_m = stone_scan > 0.5 ? max(scan_metres, 0.05) : mix(metres, rust_metres, trim);
	vec3 p = wp / tile_m;
	vec3 col = stone_tex(albedo_tex, stone_albedo, p.zy).rgb * w.x + stone_tex(albedo_tex, stone_albedo, p.xz).rgb * w.y + stone_tex(albedo_tex, stone_albedo, p.xy).rgb * w.z;
	vec3 arm = stone_tex(arm_tex, stone_arm, p.zy).rgb * w.x + stone_tex(arm_tex, stone_arm, p.xz).rgb * w.y + stone_tex(arm_tex, stone_arm, p.xy).rgb * w.z;
	// whiteout-blended triplanar normal
	vec3 tx = stone_tex(normal_tex, stone_normal, p.zy).xyz * 2.0 - 1.0;
	vec3 ty = stone_tex(normal_tex, stone_normal, p.xz).xyz * 2.0 - 1.0;
	vec3 tz = stone_tex(normal_tex, stone_normal, p.xy).xyz * 2.0 - 1.0;
	tx.xy *= bump; ty.xy *= bump; tz.xy *= bump;
	tx = vec3(tx.xy + n.zy, abs(tx.z) * n.x);
	ty = vec3(ty.xy + n.xz, abs(ty.z) * n.y);
	tz = vec3(tz.xy + n.xy, abs(tz.z) * n.z);
	vec3 nw = normalize(tx.zyx * w.x + ty.xzy * w.y + tz.xyz * w.z);

	float h = wp.y - base_y;
	float fine = vnoise(wp.xz * 2.3 + wp.y * 1.7);
	float micro = vnoise(wp.xz * 7.1 + wp.y * 5.3);
	float xface = step(abs(n.z), abs(n.x));
	vec2 uv = mix(vec2(wp.x, wp.y), vec2(wp.z, wp.y), xface);
	float vert = 1.0 - step(0.5, abs(n.y));

	// pale carved granite: scanned raw albedo * pale tint, per-ruin neutral shade, only fine
	// speckle so there are no broad olive/tan colour blotches
	col *= tint * shade;
	col *= mix(vec3(1.0), vec3(1.03, 0.99, 0.94), warm);
	col *= 0.96 + 0.06 * fine + 0.03 * micro;
	// lightly worn broken top edge (crisp pale chip line)
	float top_wear = smoothstep(top_y - 0.18, top_y, wp.y) * vert * (1.0 - trim);
	col *= 1.0 + 0.05 * top_wear;

	// stepped block joints on vertical faces: courses vary 0.35-0.60 m (base 0.475 m with a
	// per-course boundary jitter), staggered blocks ~1.05 m, some joints missing, a few
	// hairline cracks crossing blocks, thin recessed dark grooves with a slight bevel and
	// per-block neutral tone (chipped uneven joint edges from micro noise)
	float ch_base = 0.475;
	float ch_var = 0.12;
	float row = floor(uv.y / ch_base);
	float y_lo = row * ch_base + (hash(vec2(row, 5.7)) - 0.5) * ch_var;
	float y_hi = (row + 1.0) * ch_base + (hash(vec2(row + 1.0, 5.7)) - 0.5) * ch_var;
	float ch = max(y_hi - y_lo, 0.30);
	float fy = clamp((uv.y - y_lo) / ch, 0.0, 1.0);
	float bw = 1.05;
	float off = hash(vec2(row, 2.7)) * bw;
	float bx = floor((uv.x + off) / bw);
	float fx = fract((uv.x + off) / bw);
	float dv = min(fx, 1.0 - fx) * bw + (micro - 0.5) * 0.014;
	float dh = min(fy, 1.0 - fy) * ch + (micro - 0.5) * 0.014;
	// some joints are missing: the groove and bevel fade out on that block edge
	float miss_v = step(0.78, hash(vec2(bx * 1.7 + 2.0, row + 11.0)));
	float miss_h = step(0.82, hash(vec2(bx + 7.0, row * 2.3 + 4.0)));
	float intact = smoothstep(0.0, 0.55, top_y - wp.y);
	float joint_mask = vert * (1.0 - trim) * clamp(relief_strength, 0.0, 1.0) * intact;
	float groove = max((1.0 - smoothstep(0.004, 0.020, dv)) * (1.0 - miss_v), (1.0 - smoothstep(0.004, 0.020, dh)) * (1.0 - miss_h)) * joint_mask;
	float bevel = max((1.0 - smoothstep(0.020, 0.045, dv)) * (1.0 - miss_v), (1.0 - smoothstep(0.020, 0.045, dh)) * (1.0 - miss_h)) * joint_mask;
	// a few hairline cracks in world space that cut straight across the block grid
	float crack_field = abs(vnoise(uv * vec2(1.9, 1.3) + vec2(7.3, 2.1)) - 0.5);
	float crack_zone = smoothstep(0.58, 0.74, vnoise(uv * 0.55 + np * 0.13 + vec2(3.7, 8.1)));
	float crack = (1.0 - smoothstep(0.004, 0.014, crack_field)) * crack_zone * vert * (1.0 - trim) * clamp(relief_strength, 0.0, 1.0);
	float block_tone = mix(0.94, 1.05, hash(vec2(bx, row * 1.7 + 3.1))) * vert + (1.0 - vert);
	col *= block_tone;
	col *= 1.0 - 0.62 * groove;
	col *= 1.0 - 0.45 * crack;
	col *= 1.0 - 0.10 * bevel;

	// neutral grime rising from the ground, ragged edge (no green cast)
	float grime = (1.0 - smoothstep(0.0, 0.30 + 0.25 * fine, h)) * 0.22 * (1.0 - trim);
	col *= 1.0 - grime;

	// a breath of neutral dust on up-facing broken tops only
	float up = smoothstep(0.55, 0.90, n.y) * (0.5 + 0.5 * micro);
	float dust = clamp(up * 0.08, 0.0, 1.0) * (1.0 - trim);
	col = mix(col, dust_color, dust);

	// moss: dull olive, only low at the foot and on shaded north (-Z) faces, ragged noisy
	// edges, stays well under 25% of the surface
	float moss = 0.0;
	if (moss_strength > 0.0) {
		float patchy = vnoise(vec2(uv.x * 1.7, uv.y * 1.3) + np * 0.37);
		float edge_n = vnoise(uv * 4.6 + np * 0.71);
		float ragged = patchy * 0.55 + edge_n * 0.45;
		float rough_h = h + (edge_n - 0.5) * 0.22;
		float foot = (1.0 - smoothstep(0.0, 0.26, rough_h)) * smoothstep(0.32, 0.62, ragged);
		float north = smoothstep(0.45, 0.80, -n.z) * (1.0 - smoothstep(0.55, 0.92, n.y)) * smoothstep(0.52, 0.78, ragged);
		moss = clamp(max(foot, north), 0.0, 1.0) * vert * (1.0 - trim);
		moss *= clamp(moss_strength, 0.0, 1.0);
	}
	vec3 moss_c = mix(vec3(0.085, 0.082, 0.042), vec3(0.16, 0.155, 0.08), micro);
	float mmask = clamp(moss * 0.85, 0.0, 1.0);

	// dark trim (rebar / dowel stain vertices): dark neutral stone or dull aged bronze
	if (trim > 0.5) {
		float tb = 0.5 + 0.5 * vnoise(uv * 5.0 + np * 3.0);
		col = mix(col, mix(vec3(0.19, 0.18, 0.15), vec3(0.30, 0.27, 0.20), tb), 0.7);
	}
	col = mix(col, moss_c, mmask);

	// matte carved stone: roughness never below 0.80 when dry, metallic 0 on stone
	float rough = clamp(arm.g, 0.0, 1.0);
	rough = mix(rough, 0.95, max(groove, crack) * 0.6);
	rough = mix(rough, 1.0, dust);
	rough = mix(rough, 0.96, mmask);
	rough = mix(rough, 0.85, 0.8 * trim);
	rough = max(rough, 0.80);
	float metal = 0.0;
	metal = 0.12 * trim;
	metal = mix(metal, 0.0, mmask);

	// subtle rain wetness on upward faces, plus weather rain soak/gloss on stone
	float wet = 0.0;
	if (rain_wetness > 0.0) {
		wet = smoothstep(0.5, 0.9, n.y) * (0.45 + 0.55 * micro) * clamp(rain_wetness, 0.0, 1.0);
		col *= 1.0 - 0.10 * wet;
		rough = mix(rough, 0.55, wet * 0.4);
	}
	float soak = clamp(rain_wet, 0.0, 1.0);
	if (soak > 0.001) {
		float upw = smoothstep(0.25, 0.85, n.y);
		float slick = soak * (0.55 + 0.45 * upw);
		col *= 1.0 - 0.34 * slick;
		col = mix(col, col * vec3(0.94, 0.96, 1.0), slick * 0.4);
		rough = mix(rough, 0.30, slick * 0.85);
	}

	EMISSION = vec3(0.0);
	ALBEDO = clamp(col, vec3(0.03), vec3(0.85));
	ROUGHNESS = clamp(rough, 0.05, 1.0);
	METALLIC = clamp(metal, 0.0, 1.0);
	AO = arm.r;
	AO_LIGHT_AFFECT = 0.25;
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
}
