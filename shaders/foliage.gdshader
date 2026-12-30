// Tree shading for desert scrub (used on instanced shrubs and weeds):
// - wind: the bush sways from its base, more at the top, each bush with its own phase
// - volume normals: normals bent outward from the middle of the bush, so the whole bush
//   shades like one round mass instead of a pile of flat cards
// - light through the leaves (backlight) and a darker, denser inside near the ground
// INSTANCE_CUSTOM = (base x, base y, base z, height in metres) of each copy.
shader_type spatial;
render_mode cull_disabled, diffuse_burley, world_vertex_coords;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic;
uniform float alpha_cut = 0.45;
uniform float sway = 0.05;
uniform vec2 wind = vec2(1.0, 0.3);
uniform float volume = 0.55;
uniform vec3 backlight_tint : source_color = vec3(0.55, 0.45, 0.20);

varying float h;

void vertex() {
	vec3 base = INSTANCE_CUSTOM.xyz;
	float height = max(INSTANCE_CUSTOM.w, 0.05);
	h = clamp((VERTEX.y - base.y) / height, 0.0, 1.0);
	float phase = dot(base.xz, vec2(0.37, 0.71));
	float gust = sin(TIME * 1.3 + phase) * 0.7 + sin(TIME * 3.1 + phase * 2.0) * 0.3;
	VERTEX.xz += normalize(wind) * gust * sway * height * h * h;
	vec3 centre = base + vec3(0.0, height * 0.45, 0.0);
	vec3 out_n = normalize(VERTEX - centre + vec3(0.0, 0.001, 0.0));
	NORMAL = normalize(mix(NORMAL, out_n, volume));
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	if (tex.a < alpha_cut) {
		discard;
	}
	float inner = mix(0.55, 1.0, smoothstep(0.0, 0.7, h));
	ALBEDO = tex.rgb * COLOR.rgb * inner;
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = 0.6;
	ROUGHNESS = 0.9;
	BACKLIGHT = backlight_tint * tex.rgb * inner;
}
