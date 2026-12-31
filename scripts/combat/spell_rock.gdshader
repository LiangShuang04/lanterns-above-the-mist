shader_type spatial;
render_mode cull_back, depth_draw_opaque;

uniform vec3 rock : source_color = vec3(0.24, 0.2, 0.15);
uniform vec3 rock_light : source_color = vec3(0.42, 0.34, 0.24);
uniform vec3 glow : source_color = vec3(1.0, 0.52, 0.16);
uniform float glow_strength = 2.0;

varying vec3 obj;

float hash(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.1, 0.2, 0.3));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(mix(hash(i + vec3(0.0, 0.0, 0.0)), hash(i + vec3(1.0, 0.0, 0.0)), f.x),
			mix(hash(i + vec3(0.0, 1.0, 0.0)), hash(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(hash(i + vec3(0.0, 0.0, 1.0)), hash(i + vec3(1.0, 0.0, 1.0)), f.x),
			mix(hash(i + vec3(0.0, 1.0, 1.0)), hash(i + vec3(1.0, 1.0, 1.0)), f.x), f.y),
		f.z);
}

float fbm(vec3 p) {
	return noise(p) * 0.55 + noise(p * 2.03 + 1.7) * 0.3 + noise(p * 4.01 + 3.1) * 0.15;
}

void vertex() {
	obj = VERTEX;
}

void fragment() {
	float n = fbm(obj * 3.0);
	float n2 = fbm(obj * 9.0 + vec3(3.1, 1.7, 0.4));
	vec3 base = mix(rock, rock_light, smoothstep(0.35, 0.75, n));
	base *= 0.72 + 0.55 * n2;
	float crack = smoothstep(0.60, 0.78, fbm(obj * 6.5 + vec3(0.0, obj.y * 2.2, 0.0)));
	float low = 1.0 - smoothstep(0.1, 2.1, obj.y);
	ALBEDO = base;
	ROUGHNESS = 0.94;
	METALLIC = 0.0;
	EMISSION = glow * crack * low * glow_strength;
}
