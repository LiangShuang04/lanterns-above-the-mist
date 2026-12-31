// Spirit spring water: a round pool sunk in a rock basin. Refracts the scene behind it
// through a screen texture offset by animated ripples, reads the depth texture for thickness
// (dark clear jade in the middle, clearer over the pebble bed, soft edge against the rocks),
// reflects sky and sun through low roughness + ripple normals, and glows softly from within
// (the night uniform raises the glow and the mote light after dusk).
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_schlick_ggx;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 shallow_color : source_color = vec3(0.02, 0.14, 0.11);
uniform vec3 deep_color : source_color = vec3(0.004, 0.04, 0.045);
uniform vec3 glow_color : source_color = vec3(0.30, 0.95, 0.80);
uniform float refraction = 0.018;
uniform float ripple_strength = 1.2;
uniform float glow = 0.5;
uniform float night = 0.0;
uniform float rain = 0.0;
uniform vec2 centre = vec2(0.0, 0.0);

varying vec3 world_pos;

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
}

void fragment() {
	vec2 c = UV - vec2(0.5);
	float dist = length(c) * 2.0;
	if (dist > 1.0) {
		discard;
	}
	vec2 p = world_pos.xz;
	float t = TIME;
	// moving waves plus concentric rings out of the spring eye
	float r = length(p - centre);
	float ring = sin(r * 5.5 - t * 2.1) * exp(-r * 0.35);
	float rdrop = 0.0;
	vec2 rslope = vec2(0.0);
	if (rain > 0.001) {
		vec3 a = rain_drop_rings(p, 1.15, t);
		vec3 b = rain_drop_rings(p + vec2(0.37, 0.61), 1.85, t * 1.13 + 2.0);
		rdrop = (a.x + b.x * 0.7) * rain;
		rslope = (a.yz + b.yz * 0.7) * rain;
		ring += rdrop * 2.6;
	}
	float nx = cos(p.x * 2.4 + t * 1.0) * 0.45 + cos(p.x * 4.1 - p.y * 3.3 + t * 1.8) * 0.3 + cos(p.y * 5.2 + t * 1.2) * 0.15 + ring * 0.35 + rslope.x * 1.4;
	float nz = cos(p.y * 2.6 - t * 0.9) * 0.45 + cos(p.y * 3.9 + p.x * 3.1 + t * 1.6) * 0.3 + cos(p.x * 5.0 - t * 1.3) * 0.15 + ring * 0.35 + rslope.y * 1.4;
	vec2 rip = vec2(nx, nz) * ripple_strength;
	float my_depth = -VERTEX.z;
	float d_sample = texture(depth_tex, SCREEN_UV).x;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, d_sample, 1.0);
	vec4 view_pos = INV_PROJECTION_MATRIX * ndc;
	view_pos.xyz /= view_pos.w;
	float scene_d = -view_pos.z;
	float thickness = clamp(scene_d - my_depth, 0.0, 4.0);
	float edge = smoothstep(0.0, 0.22, thickness);
	vec2 ref_uv = clamp(SCREEN_UV + rip * refraction * edge * (0.35 + 0.25 * thickness), vec2(0.001), vec2(0.999));
	vec3 behind = texture(screen_tex, ref_uv).rgb;
	// clear jade: the bottom stays visible, tinted and darker with depth
	float absorb = smoothstep(0.0, 1.3, thickness);
	vec3 jade = mix(shallow_color, deep_color, absorb);
	vec3 through = behind * mix(vec3(0.22, 0.34, 0.29), jade * 1.25, 0.88) + jade * 0.25;
	vec3 col = mix(through, jade, absorb * 0.55);
	ALBEDO = col;
	float pulse = 0.62 + 0.38 * sin(t * 1.1 + p.x * 0.7 + p.y * 0.5);
	float rim = smoothstep(0.80, 1.0, dist);
	float energy = glow * (0.14 + 2.4 * night);
	EMISSION = glow_color * energy * pulse * (0.3 + 0.55 * absorb + 0.75 * rim) + glow_color * rdrop * 0.22 * rain;
	ROUGHNESS = 0.075;
	SPECULAR = 0.16;
	METALLIC = 0.0;
	// ripple normals: stronger for visible highlights and distorted reflection
	vec3 bump = (VIEW_MATRIX * vec4(nx * 0.22, 0.0, nz * 0.22, 0.0)).xyz;
	NORMAL = normalize(NORMAL + bump);
	ALPHA = mix(0.62, 0.90, absorb) * (1.0 - smoothstep(0.90, 1.0, dist));
}
