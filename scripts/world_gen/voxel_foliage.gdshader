// Wind-swayed foliage for VoxelInstancer (MultiMesh without INSTANCE_CUSTOM):
// scanned Poly Haven grass/fern/shrub textures with alpha cutout, per-instance phase
// from the instance origin, bend from the local base (local y = 0) and leaf backlight.
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float alpha_cut = 0.42;
uniform float sway = 0.03;
uniform float height_ref = 0.4;
uniform vec3 tint : source_color = vec3(0.78, 0.93, 0.64);
uniform vec3 backlight_tint : source_color = vec3(0.42, 0.58, 0.24);
uniform float backlight_amount = 0.55;

void vertex() {
	float h = clamp(VERTEX.y / max(height_ref, 0.05), 0.0, 1.0);
	float phase = dot(MODEL_MATRIX[3].xz, vec2(0.37, 0.71));
	float gust = sin(TIME * 1.15 + phase) * 0.62 + sin(TIME * 2.7 + phase * 2.1) * 0.28;
	VERTEX.xz += vec2(1.0, 0.35) * gust * sway * h * h;
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	if (tex.a < alpha_cut) {
		discard;
	}
	ALBEDO = tex.rgb * tint;
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = 0.7;
	ROUGHNESS = 0.82;
	SPECULAR = 0.25;
	BACKLIGHT = backlight_tint * tex.rgb * tint * backlight_amount;
}
