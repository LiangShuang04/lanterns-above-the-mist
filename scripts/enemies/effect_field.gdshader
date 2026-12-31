shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;
// Soft additive field for enemy weak-point auras.
uniform vec4 tint : source_color = vec4(0.25, 0.95, 0.58, 0.5);

void fragment() {
	ALBEDO = tint.rgb;
	ALPHA = tint.a;
}
