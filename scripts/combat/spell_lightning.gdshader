shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform vec3 tint : source_color = vec3(0.78, 0.68, 1.0);
uniform float intensity = 4.8;

float hash(float n) {
	return fract(sin(n) * 43758.5453);
}

float vnoise(float x) {
	float i = floor(x);
	float f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(hash(i), hash(i + 1.0), f);
}

void fragment() {
	float edge = pow(clamp(1.0 - abs(UV.x - 0.5) * 2.0, 0.0, 1.0), 1.7);
	float flow = vnoise(UV.y * 16.0 - TIME * 26.0);
	float core = pow(edge, 3.0);
	float flick = 0.78 + 0.22 * sin(TIME * 80.0 + UV.y * 24.0);
	vec3 col = mix(tint, vec3(1.0), core);
	ALBEDO = col * intensity * (0.72 + 0.42 * flow) * flick;
	ALPHA = clamp(edge * (0.55 + 0.45 * flow) * flick, 0.0, 1.0);
}
