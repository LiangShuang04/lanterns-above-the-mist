// Rain ripple rings on the ground: small flat quads emitted around the camera while it
// rains. Each quad shows an expanding ring whose phase comes from its world position so
// neighbouring rings are out of step; the shader adds light and never writes depth.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform float rain = 1.0;
uniform vec3 tint : source_color = vec3(0.76, 0.86, 0.96);

varying vec3 wpos;

float ripple_hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 c = UV * 2.0 - 1.0;
	float r = length(c);
	if (r > 1.0 || rain < 0.01) {
		discard;
	}
	float ph = ripple_hash(floor(wpos.xz * 3.0));
	float age = fract(TIME * 1.35 + ph);
	float radius = age * 0.82;
	float ring = smoothstep(0.14, 0.0, abs(r - radius));
	float echo = smoothstep(0.09, 0.0, abs(r - radius * 0.58)) * 0.45;
	float fade = (1.0 - age) * (1.0 - age);
	float a = clamp((ring + echo) * fade * 0.95 * rain, 0.0, 1.0) * (1.0 - smoothstep(0.82, 1.0, r));
	if (a < 0.004) {
		discard;
	}
	ALBEDO = tint * (1.0 + 0.35 * ring);
	ALPHA = a;
}
