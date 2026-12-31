// Puddles after mountain rain: a flat seeded patch of dark water that fades in as the
// ground soaks and dries back out afterwards. Low roughness picks up the sky reflection,
// faint normal ripples break it up, and rain adds expanding drop rings and a jade-white
// sparkle on the crests. Drawn as one MultiMesh so it costs one draw call.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, specular_schlick_ggx;

uniform float wet = 0.0;
uniform float rain = 0.0;
uniform vec3 water_color : source_color = vec3(0.050, 0.066, 0.074);
uniform vec3 sky_tint : source_color = vec3(0.48, 0.60, 0.74);
uniform vec3 ring_tint : source_color = vec3(0.72, 0.82, 0.92);

varying vec3 wpos;

float puddle_hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// One grid of expanding raindrop rings in world xz; returns (brightness, slope.x, slope.z).
vec3 puddle_rings(vec2 p, float scale, float t) {
	vec2 q = p / scale;
	vec2 id = floor(q);
	vec2 f = fract(q) - 0.5;
	float h = puddle_hash(id);
	vec2 off = (vec2(puddle_hash(id + 2.3), puddle_hash(id + 5.9)) - 0.5) * 0.5;
	vec2 d = f - off;
	float r = length(d);
	float age = fract(t * (0.75 + 0.5 * h) + h * 6.1);
	float radius = age * 0.40;
	float width = 0.05 + 0.03 * age;
	float ring = smoothstep(width, 0.0, abs(r - radius)) * (1.0 - age) * (1.0 - age);
	vec2 dir = d / max(r, 0.0001);
	return vec3(ring, dir * ring);
}

void fragment() {
	vec2 c = UV * 2.0 - 1.0;
	float r = length(c);
	if (r > 1.05 || wet < 0.01) {
		discard;
	}
	float a = atan(c.y, c.x);
	float seed = puddle_hash(floor(wpos.xz * 0.7));
	// organic lobed outline instead of a perfect disc
	float lobes = 0.86 + 0.09 * sin(a * 3.0 + seed * 6.28) + 0.05 * sin(a * 5.0 + seed * 11.0);
	float mask = 1.0 - smoothstep(lobes - 0.14, lobes, r);
	if (mask < 0.01) {
		discard;
	}

	float t = TIME;
	// slow standing wave + rain drop rings
	float nx = cos(wpos.x * 3.1 + t * 1.4) * 0.05 + cos(wpos.z * 4.7 - t * 1.1) * 0.04;
	float nz = cos(wpos.z * 2.8 - t * 1.2) * 0.05 + cos(wpos.x * 4.3 + t * 1.3) * 0.04;
	float ring = 0.0;
	if (rain > 0.001) {
		vec3 ra = puddle_rings(wpos.xz, 0.9, t);
		vec3 rb = puddle_rings(wpos.xz + vec2(0.31, 0.57), 1.45, t * 1.17 + 3.0);
		ring = (ra.x + rb.x * 0.65) * rain;
		nx += (ra.y + rb.y * 0.65) * rain * 0.9;
		nz += (ra.z + rb.z * 0.65) * rain * 0.9;
	}
	vec3 nw = normalize(vec3(-nx, 1.0, -nz));
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz + NORMAL);

	ALBEDO = water_color;
	ROUGHNESS = mix(0.22, 0.035, wet);
	SPECULAR = 0.78;
	METALLIC = 0.0;
	ALPHA = mask * smoothstep(0.02, 0.35, wet) * 0.72;
	EMISSION = sky_tint * 0.16 * wet * (0.35 + 0.65 * (1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0))) + ring_tint * ring * 0.55;
}
