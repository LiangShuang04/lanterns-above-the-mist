// Misty xianxia mountain ground for the VoxelLodTerrain smooth layer.
// Triplanar albedo + normal blending by slope and height using the Poly Haven scans
// (forest floor, leafy grass, rock face, brown mud/leaves), with macro + second-scale
// variation to hide tiling. Dug surfaces and cliff faces are never stretched because
// every layer is triplanar.
// Look at mid distance: fine detail takes a distance LOD bias and normals fade out so
// there is no speckle at 30-150 m; slopes are desaturated to grey-green rock with moss
// (no orange strata stripes); flat ground beyond ~40 m blends into the average
// grass/fern cover colour so the plant edge is not a hard line.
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

// Mid/far look (metres from the camera).
uniform float detail_fade_start = 22.0;
uniform float detail_fade_end = 85.0;
// Extra mip bias added to the fine albedo/normal fetches by detail_fade_end.
uniform float detail_lod_bias = 2.0;
uniform float normal_fade_start = 25.0;
uniform float normal_fade_end = 90.0;
// Slopes read as grey-green rock: desaturate the scan toward slope_rock_tint, then add
// moss driven by the low-frequency noise. No hue-shifting strata stripes.
uniform vec3 slope_rock_tint : source_color = vec3(0.56, 0.62, 0.54);
uniform float slope_desaturate = 0.6;
uniform vec3 moss_tint : source_color = vec3(0.30, 0.40, 0.24);
uniform float moss_amount = 0.45;
// Flat ground past cover_start blends to the average colour of the grass/fern cover.
uniform vec3 cover_colour : source_color = vec3(0.30, 0.38, 0.24);
uniform float cover_start = 40.0;
uniform float cover_end = 80.0;

varying vec3 wpos;
varying vec3 wnrm;
varying float view_dist;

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
	view_dist = length((VIEW_MATRIX * vec4(wpos, 1.0)).xyz);
}

vec3 tri_weights(vec3 n) {
	vec3 w = pow(abs(n), vec3(4.0));
	return w / max(w.x + w.y + w.z, 0.0001);
}

vec3 tri_albedo(sampler2D tex, vec3 p, vec3 w, float bias) {
	vec3 acc = vec3(0.0);
	if (w.x > 0.001) {
		acc += texture(tex, p.zy, bias).rgb * w.x;
	}
	if (w.y > 0.001) {
		acc += texture(tex, p.xz, bias).rgb * w.y;
	}
	if (w.z > 0.001) {
		acc += texture(tex, p.xy, bias).rgb * w.z;
	}
	return acc;
}

vec3 tri_normal(sampler2D tex, vec3 p, vec3 n, vec3 w, float strength, float bias) {
	vec3 acc = vec3(0.0);
	if (w.x > 0.001) {
		vec3 tx = texture(tex, p.zy, bias).xyz * 2.0 - 1.0;
		tx.xy *= strength;
		acc += vec3(tx.z * sign(n.x), tx.y, tx.x) * w.x;
	}
	if (w.y > 0.001) {
		vec3 ty = texture(tex, p.xz, bias).xyz * 2.0 - 1.0;
		ty.xy *= strength;
		acc += vec3(ty.x, ty.z * sign(n.y), ty.y) * w.y;
	}
	if (w.z > 0.001) {
		vec3 tz = texture(tex, p.xy, bias).xyz * 2.0 - 1.0;
		tz.xy *= strength;
		acc += vec3(tz.x, tz.y, tz.z * sign(n.z)) * w.z;
	}
	return normalize(acc + vec3(0.0, 0.0001, 0.0));
}

// Ground/grass/mud/snow only show on gentle slopes (cliffs use the triplanar rock
// layer), so one XZ projection is enough for them.
vec3 flat_normal(sampler2D tex, vec3 p, vec3 n, float strength, float bias) {
	vec3 t = texture(tex, p.xz, bias).xyz * 2.0 - 1.0;
	t.xy *= strength;
	return normalize(vec3(t.x, t.z * sign(n.y), t.y));
}

// Texture samples per pixel: 16 in the worst case (steep rock blend + snow + all
// non-rock layers), about 8-10 on the spawn meadow. Branches skip inactive layers
// and near-zero triplanar planes; the old shader always took 51. The distance fade
// only adds a LOD bias to existing fetches, never more samples (budget <= 18).
void fragment() {
	vec3 n = normalize(wnrm);
	vec3 w = tri_weights(n);
	float h = wpos.y;
	float dist = view_dist;

	// Distance fades: blur fine mips and fade normal detail so mid/far ground is calm.
	float fine_fade = smoothstep(detail_fade_start, detail_fade_end, dist);
	float lod_bias = detail_lod_bias * fine_fade;
	float nstr = normal_strength * (1.0 - 0.85 * smoothstep(normal_fade_start, normal_fade_end, dist));

	// Low-frequency world-space noise (one fetch each) breaks up tiling and drives
	// the meadow/mud/snow patches plus the macro colour variation.
	vec3 macro_sample = texture(ground_albedo, wpos.xz * 0.021 + vec2(wpos.y * 0.037, wpos.y * 0.021)).rgb;
	float macro_l = dot(macro_sample, vec3(0.299, 0.587, 0.114));
	vec3 detail_sample = texture(mud_albedo, wpos.xz * 0.037 + vec2(5.3, 1.1) + vec2(wpos.y * 0.019)).rgb;
	float detail = dot(detail_sample, vec3(0.3333));

	// Slope + altitude rock, mud/soil on gentle transition ground, grass patches in the
	// valley. The base layer is the forest floor. Rock shows strongly from ~30 degrees.
	float steep = 1.0 - smoothstep(0.86, 0.95, n.y);
	float high_rock = smoothstep(48.0, 80.0, h);
	float rock_w = clamp(max(steep, high_rock * 0.9), 0.0, 1.0);
	// Mud only on flat transition ground, never on hillsides.
	float gentle = smoothstep(0.88, 0.96, n.y);
	float mud_w = (1.0 - rock_w) * gentle * smoothstep(0.30, 0.56, macro_l) * smoothstep(0.12, 0.52, detail) * 0.7;
	float patch = detail * 0.62 + macro_l * 0.38;
	float grass_w = (1.0 - rock_w) * (1.0 - mud_w) * smoothstep(0.38, 0.62, patch);
	// Snow lies above the snow line on gentle high ground; steep cliffs keep the rock layer.
	float snow_band = smoothstep(snow_height_low, snow_height_high, h);
	float snow_w = snow_band * smoothstep(0.42, 0.78, n.y);

	vec3 col = vec3(0.0);
	vec3 nn = vec3(0.0, 1.0, 0.0);
	if (rock_w < 0.999) {
		col = texture(ground_albedo, wpos.xz * ground_scale, lod_bias).rgb * ground_tint;
		nn = flat_normal(ground_normal, wpos * ground_scale, n, nstr, lod_bias);
		if (mud_w > 0.001) {
			vec3 c_mud = texture(mud_albedo, wpos.xz * mud_scale, lod_bias).rgb * mud_tint;
			vec3 n_mud = flat_normal(mud_normal, wpos * mud_scale, n, nstr, lod_bias);
			col = mix(col, c_mud, mud_w);
			nn = mix(nn, n_mud, mud_w);
		}
		if (grass_w > 0.001) {
			vec3 c_grass = texture(grass_albedo, wpos.xz * grass_scale, lod_bias).rgb * grass_tint;
			vec3 n_grass = flat_normal(grass_normal, wpos * grass_scale, n, nstr, lod_bias);
			col = mix(col, c_grass, grass_w);
			nn = mix(nn, n_grass, grass_w);
		}
	}
	if (rock_w > 0.001) {
		vec3 c_rock = tri_albedo(rock_albedo, wpos * rock_scale, w, lod_bias) * rock_tint;
		// Grey-green slope rock: keep the scan's luminance, pull the hue toward
		// slope_rock_tint so hillsides never read orange/red.
		float rock_l = dot(c_rock, vec3(0.299, 0.587, 0.114));
		vec3 tint_dir = slope_rock_tint / max(dot(slope_rock_tint, vec3(0.299, 0.587, 0.114)), 0.001);
		c_rock = mix(c_rock, rock_l * tint_dir, slope_desaturate);
		// A faint luminance-only strata, faded out by mid distance (no coloured stripes).
		float strata = 0.5 + 0.5 * sin(wpos.y * 1.35 + macro_l * 5.0 + dot(wpos.xz, vec2(0.05, 0.07)));
		float strata_fade = 1.0 - smoothstep(18.0, 55.0, dist);
		c_rock *= 1.0 + (strata - 0.5) * 0.10 * strata_fade;
		// Moss on the less-steep parts of slopes and in the noisy patches.
		float moss_w = moss_amount * smoothstep(0.40, 0.68, macro_l * 0.65 + detail * 0.35) * smoothstep(0.08, 0.45, n.y) * (1.0 - smoothstep(0.86, 0.97, n.y));
		if (moss_w > 0.001) {
			vec3 c_moss = moss_tint * (0.78 + 0.44 * detail);
			c_rock = mix(c_rock, c_moss, clamp(moss_w, 0.0, 1.0));
		}
		vec3 n_rock = tri_normal(rock_normal, wpos * rock_scale, n, w, nstr, lod_bias);
		if (rock_w >= 0.999) {
			col = c_rock;
			nn = n_rock;
		} else {
			col = mix(col, c_rock, rock_w);
			nn = normalize(mix(nn, n_rock, rock_w));
		}
	}
	if (snow_w > 0.001) {
		vec3 c_snow = texture(snow_albedo, wpos.xz * snow_scale, lod_bias * 0.5).rgb * snow_tint;
		vec3 n_snow = flat_normal(snow_normal, wpos * snow_scale, n, nstr * 0.6, lod_bias * 0.5);
		col = mix(col, c_snow, snow_w);
		nn = mix(nn, n_snow, snow_w);
	}
	// broad tonal variation breaks up any remaining repetition
	col *= 0.84 + 0.32 * macro_l;
	// Flat ground past ~40 m takes the average grass/fern cover colour so the plant
	// edge is not a line; slopes and snow keep their own colour.
	float flat_w = (1.0 - rock_w) * gentle * (1.0 - snow_w);
	float far_w = smoothstep(cover_start, cover_end, dist) * flat_w;
	if (far_w > 0.001) {
		vec3 cover = cover_colour * (0.86 + 0.30 * macro_l);
		col = mix(col, cover, far_w);
	}

	ALBEDO = col;
	ROUGHNESS = mix(mix(0.92, 0.86, rock_w), 0.72, snow_w);
	SPECULAR = mix(0.12, 0.22, snow_w);
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(nn), 0.0)).xyz);
}
