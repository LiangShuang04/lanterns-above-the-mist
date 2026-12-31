shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform vec3 tint : source_color = vec3(0.45, 0.82, 1.0);
uniform float intensity = 3.6;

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

void vertex() {
	obj = VERTEX;
}

void fragment() {
	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), -1.0, 1.0);
	float fres = pow(1.0 - abs(ndv), 2.0);
	float n = noise(obj * 14.0 + vec3(TIME * 0.7, TIME * 0.4, 0.0));
	float sparkle = smoothstep(0.70, 0.88, n);
	float core = smoothstep(0.15, 1.0, abs(ndv));
	vec3 col = mix(tint, vec3(0.9, 0.98, 1.0), 0.35 + fres * 0.45 + sparkle * 0.3);
	col = mix(col, vec3(1.0), core * 0.35);
	ALBEDO = col * intensity;
	ALPHA = clamp(0.5 + fres * 0.35 + sparkle * 0.2, 0.0, 0.92);
}
