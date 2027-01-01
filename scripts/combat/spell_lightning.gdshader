shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform vec3 tint : source_color = vec3(0.66, 0.58, 1.0);
uniform float intensity = 6.5;
uniform float afterglow = 1.0;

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
	float x = abs(UV.x - 0.5) * 2.0;
	float edge = clamp(1.0 - x, 0.0, 1.0);
	float core = pow(edge, 13.0);
	float halo = pow(edge, 1.35) * 0.62;
	float flow = vnoise(UV.y * 9.0 - TIME * 34.0);
	float flick = 0.84 + 0.16 * sin(TIME * 74.0 + UV.y * 18.0);
	vec3 col = mix(tint, vec3(1.0), clamp(core * 1.15 + 0.06, 0.0, 1.0));
	float a = (core * 1.85 + halo) * (0.78 + 0.22 * flow) * flick;
	float ag = clamp(afterglow, 0.0, 1.0);
	ALBEDO = col * intensity;
	ALPHA = clamp(a * ag, 0.0, 1.0);
}
