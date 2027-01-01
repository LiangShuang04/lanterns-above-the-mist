// Rain ripple rings on the ground: small flat quads emitted around the camera while it
// rains. Each quad drapes onto the terrain heightmap so rings follow dunes and slopes, and
// only shows on paving and inside puddles (wet_mask) so rings never cover grass or bare
// soil. Each ring is faint and small; the shader adds light and never writes depth.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform float rain = 1.0;
uniform vec3 tint : source_color = vec3(0.62, 0.72, 0.82);
uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform vec2 hm_origin = vec2(-50.0, -50.0);
uniform float hm_size = 100.0;
uniform vec2 height_range = vec2(-10.0, 10.0);
uniform float y_offset = 0.035;
uniform float use_height = 0.0;
uniform sampler2D wet_mask : filter_linear, repeat_disable;
uniform vec2 mask_origin = vec2(-50.0, -50.0);
uniform float mask_span = 100.0;

varying vec3 wpos;
varying float v_phase;

float ripple_hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void vertex() {
	vec4 wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	if (use_height > 0.5) {
		vec2 uv = (wp.xz - hm_origin) / hm_size;
		vec4 hc = textureLod(height_tex, clamp(uv, vec2(0.0), vec2(1.0)), 0.0);
		float hv = (hc.r * 255.0 * 256.0 + hc.g * 255.0) / 65535.0;
		float h = mix(height_range.x, height_range.y, hv);
		float sy = max(0.0001, length(MODEL_MATRIX[1].xyz));
		VERTEX.y = (h + y_offset - MODEL_MATRIX[3].y) / sy;
		wp = MODEL_MATRIX * vec4(VERTEX, 1.0);
	}
	wpos = wp.xyz;
	v_phase = ripple_hash(floor(MODEL_MATRIX[3].xz * 3.0));
}

void fragment() {
	vec2 c = UV * 2.0 - 1.0;
	float r = length(c);
	if (r > 1.0 || rain < 0.01) {
		discard;
	}
	float allow = texture(wet_mask, (wpos.xz - mask_origin) / mask_span).r;
	if (allow < 0.05) {
		discard;
	}
	float age = fract(TIME * 1.35 + v_phase);
	float radius = age * 0.82;
	float ring = smoothstep(0.14, 0.0, abs(r - radius));
	float echo = smoothstep(0.09, 0.0, abs(r - radius * 0.58)) * 0.45;
	float fade = (1.0 - age) * (1.0 - age);
	float a = clamp((ring + echo) * fade * 0.30 * rain, 0.0, 1.0);
	a *= (1.0 - smoothstep(0.78, 1.0, r)) * smoothstep(0.05, 0.55, allow);
	if (a < 0.004) {
		discard;
	}
	ALBEDO = tint * (1.0 + 0.16 * ring);
	ALPHA = a;
}
