shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform vec3 tint : source_color = vec3(1.0);
uniform float intensity = 2.6;
uniform float fade = 1.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(
		vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0),
		vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
		vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0),
		vec4(0.0, 0.0, 0.0, 1.0));
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float d = length(p);
	float soft = smoothstep(1.0, 0.0, d);
	// Wide hot core (FWHM ~0.73 of the quad width: ~0.25 m at the 0.34 m cast glow) with a soft halo.
	float core = exp(-pow(d / 0.82, 3.0));
	float n = noise(p * 3.5 + vec2(TIME * 2.2, -TIME * 1.7));
	float a = (soft * soft * 0.4 + core * 0.88) * (0.92 + 0.08 * n);
	// Keep the element hue (orange fire, not white): only the very centre warms slightly.
	vec3 hot = tint + vec3(0.18, 0.28, 0.14) * clamp(core, 0.0, 1.0);
	ALBEDO = mix(tint, hot, clamp(core, 0.0, 1.0)) * intensity;
	ALPHA = clamp(a * fade, 0.0, 0.95);
}
