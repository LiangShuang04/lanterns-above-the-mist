shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform vec3 tint : source_color = vec3(0.38, 0.92, 0.86);
uniform float intensity = 1.7;
uniform float fade = 1.0;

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
	float band = smoothstep(0.0, 0.32, UV.x) * smoothstep(1.0, 0.62, UV.x);
	float flow = vnoise(UV.y * 26.0 + UV.x * 5.0 - TIME * 3.0);
	float a = band * (0.28 + 0.32 * flow) * clamp(fade, 0.0, 1.0);
	ALPHA = clamp(a, 0.0, 0.5);
	ALBEDO = tint * intensity * (0.7 + 0.35 * flow);
}
