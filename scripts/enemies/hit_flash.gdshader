shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;
// Partial hit flash overlay for enemies whose surfaces use Materials library PBR:
// a fresnel rim tint, so the base textures and shading stay visible (no emissive white-out).
uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;
uniform vec3 flash_color : source_color = vec3(1.0, 0.45, 0.16);
uniform float rim_power : hint_range(0.5, 6.0) = 2.2;

void fragment() {
	float rim = 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW)));
	rim = pow(rim, rim_power);
	ALBEDO = flash_color;
	ALPHA = hit_flash * (0.08 + 0.52 * rim);
}