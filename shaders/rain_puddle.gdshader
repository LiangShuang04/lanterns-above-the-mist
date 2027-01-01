// Puddles after mountain rain: seeded patches draped over the terrain heightmap (vertex
// conform) with noise-broken ragged edges and holes. The surface is dark water with low
// roughness so it reflects the overcast sky, a faint normal ripple, a damp darkened halo
// around each patch, and bright expanding raindrop rings while it rains. As the ground
// dries the patches shrink and fade. Drawn as one MultiMesh so it costs one draw call.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, specular_schlick_ggx;

uniform float wet = 0.0;
uniform float rain = 0.0;
uniform vec3 water_color : source_color = vec3(0.018, 0.026, 0.034);
uniform vec3 damp_color : source_color = vec3(0.085, 0.080, 0.070);
uniform float water_roughness : hint_range(0.0, 1.0) = 0.05;
uniform vec3 ring_tint : source_color = vec3(0.80, 0.89, 0.97);
uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform vec2 hm_origin = vec2(-50.0, -50.0);
uniform float hm_size = 100.0;
uniform vec2 height_range = vec2(-10.0, 10.0);
uniform float y_offset = 0.025;

varying vec3 wpos;
varying float v_rand;

float phash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = phash(i);
	float b = phash(i + vec2(1.0, 0.0));
	float c = phash(i + vec2(0.0, 1.0));
	float d = phash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	return vnoise(p) * 0.55 + vnoise(p * 2.13 + 7.3) * 0.30 + vnoise(p * 4.7 - 3.1) * 0.15;
}

void vertex() {
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	vec2 uv = (wp.xz - hm_origin) / hm_size;
	vec4 hc = textureLod(height_tex, clamp(uv, vec2(0.0), vec2(1.0)), 0.0);
	float hv = (hc.r * 255.0 * 256.0 + hc.g * 255.0) / 65535.0;
	float h = mix(height_range.x, height_range.y, hv);
	VERTEX.y = h + y_offset - MODEL_MATRIX[3].y;
	wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	wpos = wp.xyz;
	v_rand = phash(MODEL_MATRIX[3].xz);
}

// One grid of expanding raindrop rings in world xz; returns (brightness, slope.x, slope.z).
vec3 puddle_rings(vec2 p, float scale, float t) {
	vec2 q = p / scale;
	vec2 id = floor(q);
	vec2 f = fract(q) - 0.5;
	float h = phash(id);
	vec2 off = (vec2(phash(id + 2.3), phash(id + 5.9)) - 0.5) * 0.5;
	vec2 d = f - off;
	float r = length(d);
	float age = fract(t * (0.75 + 0.5 * h) + h * 6.1);
	float radius = age * 0.40;
	float width = 0.045 + 0.03 * age;
	float ring = smoothstep(width, 0.0, abs(r - radius)) * (1.0 - age) * (1.0 - age);
	vec2 dir = d / max(r, 0.0001);
	return vec3(ring, dir * ring);
}

void fragment() {
	if (wet < 0.01) {
		discard;
	}
	vec2 c = UV * 2.0 - 1.0;
	float r = length(c);
	if (r > 1.06) {
		discard;
	}
	float sd = v_rand * 31.0;
	float n1 = fbm(wpos.xz * 1.15 + vec2(sd, sd * 1.7));
	float n2 = fbm(wpos.xz * 3.1 - vec2(sd * 0.6, 3.3));
	// the patch shrinks toward its centre as the ground dries
	float grow = mix(0.58, 1.0, smoothstep(0.0, 0.85, wet));
	// noise-broken ragged outline
	float edge = (0.70 + 0.30 * (n1 - 0.5)) * grow;
	float d = edge - r + (n2 - 0.5) * 0.38;
	float mask = smoothstep(0.0, 0.16, d);
	// occasional dry holes breaking up the patch, more toward the rim
	mask *= mix(1.0, smoothstep(0.30, 0.47, n1 * 0.5 + n2 * 0.5), smoothstep(0.30, 0.85, r));
	// keep the quad's outer square clear
	mask *= 1.0 - smoothstep(0.92, 1.04, r);
	// damp darkened soil halo around the pool edge
	float halo = smoothstep(-0.24, 0.02, d) * (1.0 - mask);
	halo *= 1.0 - smoothstep(0.92, 1.04, r);
	if (mask < 0.01 && halo < 0.01) {
		discard;
	}

	float t = TIME;
	float nx = cos(wpos.x * 3.1 + t * 1.4) * 0.045 + cos(wpos.z * 4.7 - t * 1.1) * 0.035;
	float nz = cos(wpos.z * 2.8 - t * 1.2) * 0.045 + cos(wpos.x * 4.3 + t * 1.3) * 0.035;
	float ring = 0.0;
	if (rain > 0.001) {
		vec3 ra = puddle_rings(wpos.xz, 0.85, t);
		vec3 rb = puddle_rings(wpos.xz + vec2(0.31, 0.57), 1.35, t * 1.17 + 3.0);
		ring = (ra.x + rb.x * 0.65) * rain;
		nx += (ra.y + rb.y * 0.65) * rain * 1.7;
		nz += (ra.z + rb.z * 0.65) * rain * 1.7;
	}
	vec3 nw = normalize(vec3(-nx, 1.0, -nz));
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz + NORMAL);
	float fres = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 4.0);

	float wet_a = smoothstep(0.02, 0.35, wet);
	ALBEDO = mix(damp_color, water_color, mask);
	ROUGHNESS = mix(mix(0.78, 0.42, wet), mix(0.14, water_roughness, wet), mask);
	SPECULAR = mix(0.35, mix(0.55, 0.98, fres), mask);
	METALLIC = 0.0;
	ALPHA = max(mask * 0.86, halo * 0.42) * wet_a;
	EMISSION = ring_tint * ring * mask * 1.05 + water_color * 0.25 * wet * mask + damp_color * 0.08 * wet * halo;
}
