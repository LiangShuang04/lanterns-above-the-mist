// Wind sway for all instanced foliage (bamboo, scanned ferns and grass, procedural fallback):
// - the plant bends from its base, more the higher the vertex, each copy with its own phase
// - leaf tips flutter on top of the bend (UV2.x carries the weight for procedural meshes)
// - procedural meshes use vertex COLOR.rgb as albedo; scanned meshes (use_texture = 1) use
//   their own albedo/normal scan textures with alpha cutout, tinted per instance by COLOR
// - light comes through the leaves (backlight)
// INSTANCE_CUSTOM = (base world x, base world y, base world z, height in metres).
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx, world_vertex_coords;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float use_texture = 0.0;
uniform float alpha_cut = 0.45;
uniform vec2 wind = vec2(1.0, 0.35);
uniform float sway = 0.55;
uniform float flutter = 0.035;
uniform vec3 backlight_tint : source_color = vec3(0.45, 0.62, 0.22);
uniform float backlight_amount = 0.65;
uniform float roughness = 0.82;
uniform float normal_up = 0.25;
uniform vec3 proc_tint : source_color = vec3(1.0, 1.0, 1.0);

void vertex() {
	vec3 base = INSTANCE_CUSTOM.xyz;
	float height = max(INSTANCE_CUSTOM.w, 0.1);
	float h = clamp((VERTEX.y - base.y) / height, 0.0, 1.0);
	float phase = dot(base.xz, vec2(0.37, 0.71));
	float gust = sin(TIME * 1.15 + phase) * 0.62 + sin(TIME * 2.7 + phase * 2.1) * 0.28 + sin(TIME * 0.45 + phase * 0.5) * 0.10;
	vec2 w = normalize(wind);
	vec2 side = vec2(-w.y, w.x);
	float bend = h * h;
	VERTEX.xz += w * gust * sway * bend;
	float fl = UV2.x;
	float f = sin(TIME * 4.3 + phase * 3.0 + VERTEX.y * 2.7 + VERTEX.x * 1.1) * flutter * fl * (0.35 + 0.65 * h);
	VERTEX.xz += side * f + w * f * 0.6;
	VERTEX.y += cos(TIME * 3.1 + phase + VERTEX.y * 1.7) * flutter * 0.5 * fl * h;
	NORMAL = normalize(NORMAL + vec3(0.0, normal_up, 0.0) * h);
}

void fragment() {
	vec3 albedo = COLOR.rgb * proc_tint;
	vec3 back = COLOR.rgb * proc_tint;
	if (use_texture > 0.5) {
		vec4 tex = texture(albedo_tex, UV);
		if (tex.a < alpha_cut) {
			discard;
		}
		albedo = tex.rgb * COLOR.rgb;
		back = tex.rgb * COLOR.rgb;
		NORMAL_MAP = texture(normal_tex, UV).rgb;
		NORMAL_MAP_DEPTH = 0.7;
	}
	ALBEDO = albedo;
	ROUGHNESS = roughness;
	SPECULAR = 0.25;
	BACKLIGHT = backlight_tint * back * backlight_amount;
}
