shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform vec3 tint : source_color = vec3(0.3, 0.85, 0.8);
uniform float intensity = 1.5;
uniform float max_alpha = 0.35;
uniform float fade = 1.0;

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
	float ndv = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float rim = pow(1.0 - clamp(ndv, 0.0, 1.0), 3.0);
	float flow = fbm(vec3(obj.x * 2.4, obj.y * 3.0 - TIME * 1.4, obj.z * 2.4));
	float a = rim * max_alpha * (0.72 + 0.28 * flow) * clamp(fade, 0.0, 1.0);
	ALPHA = clamp(a, 0.0, max_alpha);
	ALBEDO = mix(tint, vec3(0.85, 1.0, 1.0), rim) * intensity;
}
