shader_type spatial;
render_mode blend_mix, unshaded, cull_disabled, depth_draw_opaque, shadows_disabled;

uniform vec3 tint : source_color = vec3(0.58, 0.86, 1.0);
uniform float intensity = 1.35;

varying vec3 obj;

void vertex() {
	obj = VERTEX;
}

void fragment() {
	float ndv = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float rim = pow(1.0 - clamp(ndv, 0.0, 1.0), 2.2);
	float tip = smoothstep(-0.05, 0.26, obj.z);
	float facet = 0.82 + 0.18 * smoothstep(-0.03, 0.03, obj.x);
	vec3 col = mix(tint * 0.62, tint * 1.15, rim);
	col = mix(col, vec3(0.95, 0.99, 1.0), tip * 0.45);
	ALBEDO = col * intensity * facet;
	ALPHA = 1.0;
}
