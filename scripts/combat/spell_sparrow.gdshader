shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, shadows_disabled;

// Cinder Sparrow: additive fire bird from the two-frame baked flame-bird atlas
// (assets/vfx/baked/atlas_flame_bird.png, left frame wings up, right frame wings down).
uniform sampler2D atlas : filter_linear, repeat_disable;
uniform float fps = 9.0;
uniform float intensity = 3.2;

void fragment() {
	float frame = mod(floor(TIME * fps), 2.0);
	vec2 uv = vec2((UV.x + frame) * 0.5, UV.y);
	vec4 tex = texture(atlas, uv);
	ALBEDO = tex.rgb * intensity;
	ALPHA = clamp(tex.a, 0.0, 1.0);
}
