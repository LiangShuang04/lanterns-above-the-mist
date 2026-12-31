shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform vec3 hot : source_color = vec3(1.0, 0.9, 0.55);
uniform vec3 warm : source_color = vec3(1.0, 0.38, 0.08);
uniform vec3 deep : source_color = vec3(0.75, 0.1, 0.02);
uniform float intensity = 3.2;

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
	float wing = COLOR.r;
	float tail = COLOR.g;
	VERTEX.y += sin(TIME * 28.0 + VERTEX.z * 9.0) * wing * 0.24;
	VERTEX.y += sin(TIME * 15.0 + VERTEX.z * 6.0) * tail * 0.07;
	VERTEX.x += sin(TIME * 19.0 + VERTEX.z * 7.0) * tail * 0.05;
}

void fragment() {
	float n = fbm(obj * vec3(4.5, 4.5, 3.2) + vec3(0.0, 0.0, -TIME * 3.6));
	float n2 = fbm(obj * vec3(10.0, 10.0, 6.0) + vec3(TIME * 1.3, 0.0, -TIME * 6.5));
	float body = 1.0 - smoothstep(0.06, 0.42, abs(obj.x));
	float flame = smoothstep(0.28, 0.82, n * 0.7 + n2 * 0.5);
	float a = clamp(0.42 + 0.58 * flame, 0.0, 1.0) * mix(0.68, 1.0, body);
	float core = smoothstep(0.35, 1.0, body) * smoothstep(0.3, 0.85, n * 0.5 + n2 * 0.6 + 0.25);
	vec3 col = mix(deep, warm, smoothstep(0.15, 0.6, n));
	col = mix(col, hot, smoothstep(0.5, 0.92, n2) * body + core * 0.4);
	col = mix(col, vec3(1.0, 0.95, 0.8), core * 0.85);
	ALBEDO = col * intensity;
	ALPHA = clamp(a * 0.95 + core * 0.25, 0.0, 0.96);
}
