// Spirit spring water: a shallow jade pool sunk in a rock basin. The pool mesh is sized to
// tuck under the bank, so the shoreline is where the terrain crosses the water surface
// (depth-texture thickness -> alpha fade over shore_softness_m): no hard mesh edge and no
// painted rim band. Two scrolling normal maps, slow spring-eye rings, the cascade landing
// and rain drop rings drive small ripples that catch the sky through a low-roughness
// specular/fresnel reflection. Shallow water transmits the stones almost untinted; deeper
// water absorbs red first and turns jade (depth_fade_m). A restrained jade glow rises only
// after dusk (night). All colours, fade distances and rates are uniforms so the world team's
// shared water shader can replace this one (same shared uniform names below).
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_schlick_ggx;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D normal_a : filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_b : filter_linear_mipmap, repeat_enable;

// --- shared water uniforms (same names as the world team's scripts/world_gen/water.gdshader)
uniform vec3 shallow_color : source_color = vec3(0.05, 0.22, 0.17);
uniform vec3 deep_color : source_color = vec3(0.006, 0.055, 0.065);
uniform float depth_fade_m = 0.9;
uniform float shore_softness_m = 0.28;
uniform float ripple_scale = 1.0;
uniform float ripple_speed = 1.0;
uniform float fresnel_strength = 1.0;
uniform vec3 glow_color : source_color = vec3(0.30, 0.95, 0.80);
uniform float glow_strength = 0.5;
uniform vec2 wave_offset = vec2(0.0);

// --- spring/shared extras (kept for the cascade, rain rings, quality presets and tests)
uniform vec3 foam_color : source_color = vec3(0.86, 0.94, 0.90);
uniform vec3 absorption = vec3(2.6, 0.95, 1.25);
uniform float refraction = 0.02;
uniform float ripple_strength = 1.2;
uniform float normal_scale = 0.30;
uniform float foam = 0.8;
uniform float shore_width = 0.09;
uniform vec2 fall_pos = vec2(0.0, 0.0);
uniform float fall_radius = 0.78;
uniform float fall_foam = 1.0;
uniform float roughness = 0.06;
uniform float glow = 0.5;
uniform float night = 0.0;
uniform float rain = 0.0;
uniform vec2 centre = vec2(0.0, 0.0);

varying vec3 world_pos;
varying float view_depth;

float rain_hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

// One grid layer of expanding raindrop rings; returns ring brightness and its slope.
vec3 rain_drop_rings(vec2 p, float scale, float t) {
	vec2 q = p / scale;
	vec2 id = floor(q);
	vec2 f = fract(q) - 0.5;
	float h = rain_hash(id);
	vec2 off = (vec2(rain_hash(id + 3.1), rain_hash(id + 7.7)) - 0.5) * 0.55;
	vec2 d = f - off;
	float r = length(d);
	float age = fract(t * (0.65 + 0.45 * h) + h * 5.3);
	float radius = age * 0.42;
	float width = 0.045 + 0.035 * age;
	float ring = smoothstep(width, 0.0, abs(r - radius)) * (1.0 - age) * (1.0 - age);
	vec2 dir = d / max(r, 0.0001);
	return vec3(ring, dir * ring);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float t = TIME * ripple_speed;
	// gentle swell so the surface is not a flat plane under grazing light
	float swell = sin(VERTEX.x * 3.1 + t * 1.4) * 0.008 + sin(VERTEX.z * 3.7 - t * 1.1) * 0.007 + sin((VERTEX.x + VERTEX.z) * 5.3 + t * 1.9) * 0.004;
	VERTEX.y += swell * ripple_strength * 0.6;
	view_depth = -(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).z;
}

void fragment() {
	vec2 c = UV - vec2(0.5);
	float dist = length(c) * 2.0;
	float ang = atan(c.y, c.x);
	// legacy irregular outline (only tints the restrained night rim glow; the shoreline itself
	// comes from terrain depth, never from this circle)
	float edge_r = 0.90 + 0.055 * sin(ang * 3.0 + 0.7) + 0.035 * sin(ang * 5.0 - 1.2) + 0.02 * sin(ang * 8.0 + 2.4);
	vec2 p = world_pos.xz + wave_offset;
	float t = TIME * ripple_speed;

	// water thickness between the surface and the ground/stones behind it (reverse-Z depth)
	float d_sample = texture(depth_tex, SCREEN_UV).x;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, d_sample, 1.0);
	vec4 view_pos = INV_PROJECTION_MATRIX * ndc;
	view_pos.xyz /= view_pos.w;
	float scene_d = -view_pos.z;
	float thickness = clamp(scene_d - view_depth, 0.0, 4.0);
	// soft shoreline: fade out with depth so the water meets the bank with no polygon edge
	float shore_fade = smoothstep(0.0, max(shore_softness_m, 0.01), thickness);
	if (shore_fade <= 0.002) {
		discard;
	}

	// two scrolling normal maps for the small moving ripples
	vec2 uva = p * (0.42 * ripple_scale) + vec2(t * 0.035, t * 0.018);
	vec2 uvb = p * (0.71 * ripple_scale) + vec2(-t * 0.026, t * 0.041);
	vec2 na = texture(normal_a, uva).rg * 2.0 - 1.0;
	vec2 nb = texture(normal_b, uvb).rg * 2.0 - 1.0;
	float fn = clamp(length(na) + length(nb) * 0.6, 0.0, 1.0);
	vec2 slope = na * 0.85 + nb * 0.65;

	// slow concentric rings out of the spring eye
	vec2 from_eye = p - centre;
	float r = length(from_eye);
	float eye = cos(r * 5.5 * ripple_scale - t * 2.1) * exp(-r * 0.35);
	slope += (from_eye / max(r, 0.0001)) * eye * 0.8;

	// ripples spreading from where the small fall meets the pool
	vec2 from_fall = p - fall_pos;
	float fdist = length(from_fall);
	float fwave = sin(fdist * 9.5 * ripple_scale - t * 5.0) * exp(-fdist * 1.55);
	slope += (from_fall / max(fdist, 0.0001)) * fwave * 1.35 * fall_foam;

	float rdrop = 0.0;
	vec2 rslope = vec2(0.0);
	if (rain > 0.001) {
		vec3 a = rain_drop_rings(p, 1.15, t);
		vec3 b = rain_drop_rings(p + vec2(0.37, 0.61), 1.85, t * 1.13 + 2.0);
		rdrop = (a.x + b.x * 0.7) * rain;
		rslope = (a.yz + b.yz * 0.7) * rain;
		slope += rslope * 1.2;
	}
	// tiny wind ripples keep the reflection alive even when the noise maps go flat
	slope += vec2(cos(p.x * 2.4 * ripple_scale + t * 1.0), cos(p.y * 2.6 * ripple_scale - t * 0.9)) * 0.10;
	vec2 rip = slope * normal_scale * ripple_strength;

	// screen texture refraction, stronger where the water is thicker; off when refraction = 0.
	// Shallow water (thickness < depth_fade_m) stays clear so the stones show through.
	float edge = smoothstep(0.0, max(shore_softness_m, 0.01) * 1.4, thickness);
	vec2 ref_uv = clamp(SCREEN_UV + rip * refraction * edge * (0.35 + 0.9 * min(thickness, depth_fade_m)), vec2(0.001), vec2(0.999));
	vec3 behind = texture(screen_tex, ref_uv).rgb;

	// depth colour: shallow water transmits the bed nearly untinted, deep water absorbs red -> jade
	vec3 trans = exp(-thickness * absorption);
	float absorb = 1.0 - exp(-thickness / max(depth_fade_m, 0.05));
	vec3 scatter = mix(shallow_color, deep_color, absorb);
	vec3 body = behind * trans * vec3(0.94, 1.0, 0.97) + scatter * (0.10 + 0.50 * absorb);

	// thin, broken, semi-transparent foam along the shallow edge and around the fall landing
	float shore_noise = 0.5 + 0.5 * sin(p.x * 6.1 + t * 1.3 + fn * 5.0) * sin(p.y * 5.3 - t * 1.1 + fn * 3.0);
	float break_n = 0.5 + 0.5 * sin(p.x * 9.3 + p.y * 4.7 + t * 1.5 + fn * 7.0) * sin(p.y * 8.1 - p.x * 5.3 - t * 1.1 + fn * 5.0);
	float lace = smoothstep(0.50, 0.92, 0.5 + 0.5 * sin(p.x * 16.0 - p.y * 11.0 + t * 2.3 + fn * 9.0));
	float shore_band = 1.0 - smoothstep(0.0, shore_width * (0.45 + 0.9 * shore_noise), thickness);
	float shore = shore_band * smoothstep(0.42, 0.86, break_n) * (0.45 + 0.55 * lace);
	float fring = 1.0 - smoothstep(fall_radius * 0.22, fall_radius * (0.72 + 0.28 * shore_noise), fdist + 0.05 * sin(t * 3.5 + fn * 6.0));
	float fall_foam_v = fring * (0.55 + 0.45 * sin(fdist * 18.0 - t * 6.0 + fn * 4.0)) * (0.55 + 0.45 * break_n);
	fall_foam_v *= fall_foam;
	float foam_amt = clamp((shore * 0.70 + fall_foam_v) * foam, 0.0, 1.0);
	foam_amt = smoothstep(0.18, 0.85, foam_amt);
	// semi-transparent: the water tint / bed shows through the lace
	vec3 col = mix(body, foam_color, foam_amt * 0.42);

	// restrained jade inner glow: barely there by day, rises after dusk and with rain splash rings
	float pulse = 0.62 + 0.38 * sin(TIME * 1.1 + p.x * 0.7 + p.y * 0.5);
	float rim = smoothstep(edge_r * 0.80, edge_r, dist);
	float energy = glow * glow_strength * (0.03 + 2.2 * night);
	vec3 glow_term = glow_color * energy * pulse * (0.25 + 0.45 * absorb + 0.55 * rim) + glow_color * rdrop * 0.10 * night;
	col += glow_term;

	// ripple normals (view space) for sky reflection and sun glints
	vec3 bump = (VIEW_MATRIX * vec4(rip.x * 0.20, 0.0, rip.y * 0.20, 0.0)).xyz;
	vec3 nrm = normalize(NORMAL + bump);
	// fresnel: stronger sky reflection at grazing angles, gentle jade body face-on
	float ndv = clamp(dot(nrm, VIEW), 0.0, 1.0);
	float fresnel = pow(1.0 - ndv, 5.0) * fresnel_strength;

	// refracted scene goes out as emission so lighting does not darken it; sky reflection and
	// sun glints come from the low-roughness specular BRDF on the ripple normals
	ALBEDO = vec3(0.0);
	EMISSION = col;
	ROUGHNESS = mix(roughness, 0.3, foam_amt * 0.65);
	SPECULAR = clamp(0.35 + fresnel * 0.60, 0.0, 1.0);
	METALLIC = 0.0;
	NORMAL = nrm;
	ALPHA = clamp(shore_fade * (1.0 - 0.32 * foam_amt), 0.0, 1.0);
}
