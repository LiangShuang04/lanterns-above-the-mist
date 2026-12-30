shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;
// Full-mesh hit flash overlay for enemies whose surfaces use Materials library PBR.
uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	ALBEDO = vec3(1.0, 0.42, 0.14);
	ALPHA = hit_flash * 0.55;
}
