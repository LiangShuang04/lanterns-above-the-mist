// Misty xianxia mountain ground for the VoxelLodTerrain smooth layer.
// Triplanar albedo + normal blending by slope and height using the Poly Haven scans
// (forest floor, leafy grass, rock face, brown mud/leaves), with macro + second-scale
// variation to hide tiling. Dug surfaces and cliff faces are never stretched because
// every layer is triplanar.
// Includes the Voxel Tools Transvoxel transition vertex code (u_transition_mask) so LOD
// seams stay closed. See voxel-tools.readthedocs.io smooth_terrain.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Set per LOD mesh by VoxelLodTerrain.
uniform int u_transition_mask;

uniform sampler2D ground_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ground_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mud_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mud_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 ground_tint : source_color = vec3(0.82, 0.92, 0.80);
uniform vec3 grass_tint : source_color = vec3(0.74, 0.92, 0.68);
uniform vec3 rock_tint : source_color = vec3(0.82, 0.84, 0.90);
uniform vec3 mud_tint : source_color = vec3(0.95, 0.92, 0.84);
uniform vec3 snow_tint : source_color = vec3(0.92, 0.95, 1.0);

uniform float ground_scale = 0.22;
uniform float grass_scale = 0.35;
uniform float rock_scale = 0.20;
uniform float mud_scale = 0.18;
uniform float snow_scale = 0.25;
uniform float normal_strength = 1.0;
// Snow cover band (metres): no snow below snow_height_low, full cover above snow_height_high.
uniform float snow_height_low = 78.0;
uniform float snow_height_high = 98.0;

varying vec3 wpos;
varying vec3 wnrm;

// ---- Voxel Tools Transvoxel transition code (from the smooth_terrain docs) ----
float get_transvoxel_secondary_factor(int idata) {
	int transition_mask = u_transition_mask & 0xff;
	int cell_border_mask = idata & 63;
	int vertex_border_mask = (idata >> 8) & 63;
	int m = transition_mask & cell_border_mask;
	float t = float(m != 0);
	t *= float((vertex_border_mask & ~transition_mask) == 0);
	return t;
}

vec3 get_transvoxel_position(vec3 vertex_pos, vec4 fdata) {
	int idata = floatBitsToInt(fdata.a);
	float secondary_factor = get_transvoxel_secondary_factor(idata);
	vec3 secondary_position = fdata.xyz;
	vec3 pos = mix(vertex_pos, secondary_position, secondary_factor);
	int itransition = (idata >> 16) & 0xff;
	float transition_cull = float(itransition == 0 || (itransition & u_transition_mask) != 0);
	pos *= transition_cull;
	return pos;
}

void vertex() {
	VERTEX = get_transvoxel_position(VERTEX, CUSTOM0);
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

vec3 tri_weights(vec3 n) {
	vec3 w = pow(abs(n), vec3(4.0));
	return w / max(w.x + w.y + w.z, 0.0001);
}

vec3 tri_albedo(sampler2D tex, vec3 p, vec3 w) {
	vec3 cx = texture(tex, p.zy).rgb;
	vec3 cy = texture(tex, p.xz).rgb;
	vec3 cz = texture(tex, p.xy).rgb;
	return cx * w.x + cy * w.y + cz * w.z;
}

vec3 tri_albedo_two_scale(sampler2D tex, vec3 p, vec3 w, float s2, float m2) {
	vec3 a = tri_albedo(tex, p, w);
	vec3 b = tri_albedo(tex, p * s2 + vec3(3.1, 7.7, 1.3), w);
	return mix(a, b, m2);
}

vec3 tri_normal(sampler2D tex, vec3 p, vec3 n, vec3 w, float strength) {
	vec3 tx = texture(tex, p.zy).xyz * 2.0 - 1.0;
	vec3 ty = texture(tex, p.xz).xyz * 2.0 - 1.0;
	vec3 tz = texture(tex, p.xy).xyz * 2.0 - 1.0;
	tx.xy *= strength;
	ty.xy *= strength;
	tz.xy *= strength;
	vec3 nx = vec3(tx.z * sign(n.x), tx.y, tx.x);
	vec3 ny = vec3(ty.x, ty.z * sign(n.y), ty.y);
	vec3 nz = vec3(tz.x, tz.y, tz.z * sign(n.z));
	return normalize(nx * w.x + ny * w.y + nz * w.z);
}

void fragment() {
	vec3 n = normalize(wnrm);
	vec3 w = tri_weights(n);
	vec3 nw = abs(n);
	nw /= max(nw.x + nw.y + nw.z, 0.0001);
	float h = wpos.y;

	// Low-frequency colour samples from the scans act as stable world-space noise so
	// patches do not repeat with the tiling period of the detail textures.
	vec3 macro_sample = tri_albedo(ground_albedo, wpos * 0.021, w);
	float macro_l = dot(macro_sample, vec3(0.299, 0.587, 0.114));
	vec3 detail_sample = tri_albedo(mud_albedo, wpos * 0.037 + vec3(5.3, 1.1, 9.7), w);
	float detail = dot(detail_sample, vec3(0.3333));

	// Slope + altitude rock, mud/soil on gentle transition ground, grass patches in the
	// valley. The base layer is the forest floor. Rock shows strongly from ~30 degrees.
	float steep = 1.0 - smoothstep(0.86, 0.95, n.y);
	float high_rock = smoothstep(48.0, 80.0, h);
	float rock_w = clamp(max(steep, high_rock * 0.9), 0.0, 1.0);
	float mud_w = (1.0 - rock_w) * smoothstep(0.30, 0.56, macro_l) * smoothstep(0.12, 0.52, detail) * 0.7;
	float patch = detail * 0.62 + macro_l * 0.38;
	float grass_w = (1.0 - rock_w) * (1.0 - mud_w) * smoothstep(0.38, 0.62, patch);
	// Snow lies above the snow line on gentle high ground; steep cliffs keep the rock layer.
	float snow_band = smoothstep(snow_height_low, snow_height_high, h);
	float snow_w = snow_band * smoothstep(0.42, 0.78, n.y);

	vec3 c_ground = tri_albedo_two_scale(ground_albedo, wpos * ground_scale, w, 0.37, 0.40) * ground_tint;
	vec3 c_grass = tri_albedo_two_scale(grass_albedo, wpos * grass_scale, w, 0.43, 0.40) * grass_tint;
	vec3 c_mud = tri_albedo_two_scale(mud_albedo, wpos * mud_scale, w, 0.37, 0.35) * mud_tint;
	vec3 c_rock = tri_albedo_two_scale(rock_albedo, wpos * rock_scale, w, 0.31, 0.45) * rock_tint;
	vec3 c_snow = tri_albedo_two_scale(snow_albedo, wpos * snow_scale, w, 0.37, 0.35) * snow_tint;
	// horizontal rock strata and dark water streaks add visible cliff detail
	float strata = 0.5 + 0.5 * sin(wpos.y * 1.35 + macro_l * 5.0 + dot(wpos.xz, vec2(0.05, 0.07)));
	c_rock *= 0.74 + 0.40 * strata;
	c_rock *= 0.88 + 0.24 * detail;

	vec3 col = c_ground;
	col = mix(col, c_mud, mud_w);
	col = mix(col, c_grass, grass_w);
	col = mix(col, c_rock, rock_w);
	col = mix(col, c_snow, snow_w);
	// broad tonal variation breaks up any remaining repetition
	col *= 0.80 + 0.40 * macro_l;

	vec3 n_ground = tri_normal(ground_normal, wpos * ground_scale, n, nw, normal_strength);
	vec3 n_grass = tri_normal(grass_normal, wpos * grass_scale, n, nw, normal_strength);
	vec3 n_mud = tri_normal(mud_normal, wpos * mud_scale, n, nw, normal_strength);
	vec3 n_rock = tri_normal(rock_normal, wpos * rock_scale, n, nw, normal_strength);
	vec3 n_snow = tri_normal(snow_normal, wpos * snow_scale, n, nw, normal_strength * 0.6);
	vec3 nn = n_ground;
	nn = mix(nn, n_mud, mud_w);
	nn = mix(nn, n_grass, grass_w);
	nn = mix(nn, n_rock, rock_w);
	nn = mix(nn, n_snow, snow_w);

	ALBEDO = col;
	ROUGHNESS = mix(mix(0.92, 0.86, rock_w), 0.72, snow_w);
	SPECULAR = mix(0.12, 0.22, snow_w);
	NORMAL = normalize((VIEW_MATRIX * vec4(nn, 0.0)).xyz);
}
