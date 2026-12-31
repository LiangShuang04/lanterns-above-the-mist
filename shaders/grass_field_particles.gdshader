// Adapted from Terrain3D 1.1 extras/particle_example/particles.gdshader (MIT,
// Copyright © 2023-2026 Cory Petkovsek, Roope Palmroos, and Contributors) for the
// grass_field field: blades only on grass / forest floor terrain layers, outside ruin
// rects and the spirit spring, with uneven tufts, clods, wind gusts and a soft fade.
shader_type particles;
render_mode disable_velocity, disable_force;

// Defined Constants
#define MAX_REGIONS 1024 // Match Terrain3DMaterial.max_regions.

#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	#define fma(a, b, c) ((a) * (b) + (c))
#endif

group_uniforms options;
uniform sampler2D main_noise;
uniform float main_noise_scale = 0.035;
uniform vec3 position_offset = vec3(0.);
uniform bool align_to_normal = true;
uniform float normal_strength : hint_range(0.01, 1.0, 0.01) = 0.25;
uniform bool random_rotation = true;
uniform float random_spacing : hint_range(0.0, 1.0, 0.01) = 0.55;
uniform vec3 min_scale = vec3(0.8, 0.16, 0.8);
uniform vec3 max_scale = vec3(1.25, 0.30, 1.25);

group_uniforms wind;
uniform float noise_scale = 0.011;
uniform float wind_speed = 0.05;
uniform float wind_strength : hint_range(0.0, 1.0, 0.01) = 0.85;
uniform float wind_dithering = 4.0;
uniform vec2 wind_direction = vec2(1.0, 0.35);

group_uniforms shaping;
uniform float clod_scale_boost = 0.15;
uniform float clod_min_threshold : hint_range(0.0, 1.0, 0.001) = 0.35;
uniform float clod_max_threshold : hint_range(0.0, 1.0, 0.001) = 0.78;
uniform float patch_min_threshold : hint_range(0.0, 1.0, 0.001) = 0.10;
uniform float patch_max_threshold : hint_range(0.0, 1.0, 0.001) = 0.34;
uniform float density_cut : hint_range(0.0, 1.0, 0.005) = 0.28;
uniform float density_dither : hint_range(0.0, 1.0, 0.005) = 0.22;

group_uniforms filtering;
uniform int layer_a = -1; // terrain texture id for grass (-1 = absent)
uniform int layer_b = -1; // terrain texture id for forest floor (-1 = absent)
uniform float condition_dither_range : hint_range(0.0, 1.0, 0.01) = 0.18;
uniform float surface_slope_min : hint_range(0.0, 1.0, 0.01) = 0.86;
uniform float distance_fade_ammount : hint_range(0.0, 1.0, 0.01) = 0.45;
uniform vec2 spring_center = vec2(0.0);
uniform float spring_radius = 0.0;
uniform float ruin_rects[80]; // x0, z0, x1, z1 per rect
uniform int ruin_count = 0;
uniform float max_dist = 40.0;

group_uniforms private;
uniform float ground_level : hint_range(-1000., 1000.) = -20.0;
uniform float region_blend : hint_range(.001, 1., 0.001) = 0.25;
uniform vec3 camera_position = vec3(0.);
uniform uint instance_rows = 1;
uniform float instance_spacing = 0.5;
uniform uint _background_mode = 0u;
uniform float _vertex_spacing = 1.0;
uniform float _vertex_density = 1.0; // = 1/_vertex_spacing
uniform float _region_size = 1024.0;
uniform float _region_texel_size = 0.0009765625; // = 1/REGION_SIZE
uniform int _region_map_size = 32;
uniform int _region_map[1024];
uniform vec2 _region_locations[MAX_REGIONS];
uniform highp sampler2DArray _height_maps : repeat_disable;
uniform highp sampler2DArray _control_maps : repeat_disable;
uniform highp sampler2DArray _color_maps : repeat_disable;

// Takes in world space XZ (UV) coordinates
// Returns ivec3 with:
// XY: (0 to _region_size - 1) coordinates within a region
// Z: layer index used for texturearrays, -1 if not in a region
ivec3 get_index_coord(const vec2 uv) {
	vec2 r_uv = round(uv);
	ivec2 pos = ivec2(floor(r_uv * _region_texel_size)) + (_region_map_size / 2);
	int bounds = int(uint(pos.x | pos.y) < uint(_region_map_size));
	int layer_index = _region_map[pos.y * _region_map_size + pos.x] * bounds - 1;
	return ivec3(ivec2(mod(r_uv, _region_size)), layer_index);
}

// Takes in UV2 region space coordinates, returns 1.0 or 0.0 if a region is present or not.
float check_region(const vec2 uv2) {
	ivec2 pos = ivec2(floor(uv2)) + (_region_map_size / 2);
	int bounds = int(uint(pos.x | pos.y) < uint(_region_map_size));
	int raw_index = _region_map[pos.y * _region_map_size + pos.x] - 1;
	int is_valid = bounds * int(raw_index >= 0) * int(raw_index < MAX_REGIONS);
	return float(is_valid);
}

// Takes in UV2 region space coordinates, returns a blend value (0 - 1 range) between empty, and valid regions
float get_region_blend(vec2 uv2) {
	uv2 -= 0.5011; // correct for floating point error
	const vec2 offset = vec2(0.0, 1.0);
	float a = check_region(uv2 + offset.xy);
	float b = check_region(uv2 + offset.yy);
	float c = check_region(uv2 + offset.yx);
	float d = check_region(uv2 + offset.xx);
	vec2 blend_factor = vec2(2.0 + 126.0 * (1.0 - region_blend));
	vec2 f = clamp(fract(uv2), 1e-6, 1.0 - 1e-6);
	vec2 w = 1.0 / (1.0 + exp(blend_factor * log((1.0 - f) / f)));
	float blend = mix(mix(d, c, w.x), mix(a, b, w.x), w.y);
	return (1.0 - blend) * 2.0;
}

float get_height(vec2 index_id, vec2 offset) {
	float height = texelFetch(_height_maps, get_index_coord(index_id + offset), 0).r;
	if (_background_mode != 0u) {
		float blend = get_region_blend(index_id * _region_texel_size + offset * _region_texel_size);
		height = mix(height, ground_level, smoothstep(0., 1., blend));
	}
	return height;
}

float random(vec2 v) {
	return fract(1e4 * sin(fma(17.0, v.x, v.y * 0.1)) * (0.1 + abs(sin(fma(v.y, 13.0, v.x)))));
}

mat3 rotation_matrix(vec3 axis, float angle) {
	float c = cos(angle);
	float s = sin(angle);
	float t = 1.0 - c;
	vec3 n = normalize(axis);
	float x = n.x;
	float y = n.y;
	float z = n.z;

	return mat3(
		vec3(t * x * x + c, t * x * y - z * s, t * x * z + y * s),
		vec3(t * x * y + z * s, t * y * y + c, t * y * z - x * s),
		vec3(t * x * z - y * s, t * y * z + x * s, t * z * z + c));
}

mat3 align_to_vector(vec3 normal) {
	vec3 up = vec3(0.0, 1.0, 0.0);
	if (abs(dot(normal, up)) > 0.9999) { // Avoid singularity
		up = vec3(1.0, 0.0, 0.0);
	}
	vec3 tangent = normalize(cross(up, normal));
	vec3 bitangent = normalize(cross(tangent, normal));
	return mat3(tangent, normal, bitangent);
}

// How much of this control texel is grass or forest floor (0..1), with ragged dither edges.
float allowed_control(uint raw, float dither) {
	int base = int(raw >> 27u & 0x1Fu);
	int over = int(raw >> 22u & 0x1Fu);
	float blend = float(raw >> 14u & 0xFFu) * 0.003921568627450;
	bool base_ok = (layer_a >= 0 && base == layer_a) || (layer_b >= 0 && base == layer_b);
	bool over_ok = (layer_a >= 0 && over == layer_a) || (layer_b >= 0 && over == layer_b);
	if (layer_a < 0 && layer_b < 0) {
		return 0.0;
	}
	float t_lo = clamp(0.70 + dither, 0.0, 1.0);
	float t_hi = clamp(0.30 + dither, 0.0, 1.0);
	return (!(!base_ok && blend < t_lo) && !(!over_ok && blend >= t_hi)) ? 1.0 : 0.0;
}

void start() {
	// Create centered a grid
	vec3 pos = vec3(float(INDEX % instance_rows), 0.0, float(INDEX / instance_rows)) - float(instance_rows >>1u);

	// Apply spcaing
	pos *= instance_spacing;
	// Move the grid to the emitter, snapping is handled CPU side
	pos.xz += EMISSION_TRANSFORM[3].xz;

	// Create random values per-instance, incorporating the seed, mask bits to avoid NAN/INF
	float seed = fract(uintBitsToFloat(RANDOM_SEED & 0x7EFFFFFFu));
	vec3 r = fract(vec3(random(pos.xz), random(pos.xz + vec2(0.5)), random(pos.xz - vec2(0.5))) + seed);
	// Randomize instance spacing
	pos.x += ((r.x * 2.0) - 1.0) * random_spacing * instance_spacing;
	pos.z += ((r.z * 2.0) - 1.0) * random_spacing * instance_spacing;

	// Lookup offsets, ID and blend weight
	const vec3 offsets = vec3(0, 1, 2);
	vec2 index_id = floor(pos.xz * _vertex_density);
	vec2 weight = fract(pos.xz * _vertex_density);
	vec2 invert = 1.0 - weight;
	vec4 weights = vec4(
		invert.x * weight.y, // 0
		weight.x * weight.y, // 1
		weight.x * invert.y, // 2
		invert.x * invert.y  // 3
	);

	ivec3 index[4];
	// Map lookups
	index[0] = get_index_coord(index_id + offsets.xy);
	index[1] = get_index_coord(index_id + offsets.yy);
	index[2] = get_index_coord(index_id + offsets.yx);
	index[3] = get_index_coord(index_id + offsets.xx);

	highp float h[8];
	h[0] = get_height(index_id, offsets.xy); // 0 (0,1)
	h[1] = get_height(index_id, offsets.yy); // 1 (1,1)
	h[2] = get_height(index_id, offsets.yx); // 2 (1,0)
	h[3] = get_height(index_id, offsets.xx); // 3 (0,0)
	h[4] = get_height(index_id, offsets.yz); // 4 (1,2)
	h[5] = get_height(index_id, offsets.zy); // 5 (2,1)
	h[6] = get_height(index_id, offsets.zx); // 6 (2,0)
	h[7] = get_height(index_id, offsets.xz); // 7 (0,2)

	vec3 index_normal[4];
	index_normal[0] = vec3(h[0] - h[1], _vertex_spacing, h[0] - h[7]);
	index_normal[1] = vec3(h[1] - h[5], _vertex_spacing, h[1] - h[4]);
	index_normal[2] = vec3(h[2] - h[6], _vertex_spacing, h[2] - h[1]);
	index_normal[3] = vec3(h[3] - h[2], _vertex_spacing, h[3] - h[0]);
	vec3 w_normal = normalize(
		index_normal[0] * weights[0] +
		index_normal[1] * weights[1] +
		index_normal[2] * weights[2] +
		index_normal[3] * weights[3]);

	// Set the height according to the heightmap data
	pos.y =
		h[0] * weights[0] +
		h[1] * weights[1] +
		h[2] * weights[2] +
		h[3] * weights[3] ;

	bool reject = false;

	// Read color map
	highp vec4 c[4];
	#define COLOR_MAP vec4(1., 1., 1., 0.5)
	c[0] = index[0].z >= 0 ? texelFetch(_color_maps, index[0], 0) : COLOR_MAP; // 0 (0,1)
	c[1] = index[1].z >= 0 ? texelFetch(_color_maps, index[1], 0) : COLOR_MAP; // 1 (1,1)
	c[2] = index[2].z >= 0 ? texelFetch(_color_maps, index[2], 0) : COLOR_MAP; // 2 (1,0)
	c[3] = index[3].z >= 0 ? texelFetch(_color_maps, index[3], 0) : COLOR_MAP; // 3 (0,0)
	vec4 color_map =
		c[0] * weights[0] +
		c[1] * weights[1] +
		c[2] * weights[2] +
		c[3] * weights[3] ;

	COLOR = color_map;

	// Read control maps
	uvec4 control = uvec4(
		floatBitsToUint(texelFetch(_control_maps, index[0], 0).r),
		floatBitsToUint(texelFetch(_control_maps, index[1], 0).r),
		floatBitsToUint(texelFetch(_control_maps, index[2], 0).r),
		floatBitsToUint(texelFetch(_control_maps, index[3], 0).r));
	bool hole = any(bvec4(control >> uvec4(2u) & uvec4(0x1u)));

	// Filter out holes
	if (hole || get_index_coord(pos.xz).z < 0) {
		reject = true;
	}

	// Surface slope filtering (steep slopes carry rock, not grass)
	float slope_dither = (r.y - 0.5) * condition_dither_range;
	if (surface_slope_min > w_normal.y - slope_dither) {
		reject = true;
	}

	// Grass / forest floor control map coverage, dithered for ragged edges.
	float edge_dither = (r.z - 0.5) * condition_dither_range;
	float allow =
		allowed_control(control[0], edge_dither) * weights[0] +
		allowed_control(control[1], edge_dither) * weights[1] +
		allowed_control(control[2], edge_dither) * weights[2] +
		allowed_control(control[3], edge_dither) * weights[3];
	if (allow < 0.5) {
		reject = true;
	}

	// No grass inside the ruin footprints or in the spirit spring.
	for (int i = 0; i < ruin_count; i++) {
		int j = i * 4;
		if (pos.x > ruin_rects[j] && pos.x < ruin_rects[j + 2] &&
			pos.z > ruin_rects[j + 1] && pos.z < ruin_rects[j + 3]) {
			reject = true;
			break;
		}
	}
	if (spring_radius > 0.0 && distance(pos.xz, spring_center) < spring_radius) {
		reject = true;
	}

	float dist = length(camera_position - pos);
	if (dist > max_dist) {
		reject = true;
	}

	// Uneven density: noise patches with thick tufts and thin gaps.
	vec2 nuv = pos.xz * main_noise_scale;
	float noise = textureLod(main_noise, nuv, 0.0).r;
	float noise2 = textureLod(main_noise, nuv * 2.7 + vec2(0.37, 0.19), 0.0).r;
	float clods = smoothstep(clod_min_threshold, clod_max_threshold, noise);
	float patch = smoothstep(patch_min_threshold, patch_max_threshold, noise);
	if (noise2 + (r.x - 0.5) * density_dither < density_cut) {
		reject = true;
	}

	// Offset, Rotation, Alignment.
	TRANSFORM = mat4(1.0);
	vec3 orientation = vec3(0., 1., 0.);
	float taper = 1.0 + 1.4 * smoothstep(0., max_dist, dist);

	// Calculate scale
	vec3 scale = vec3(
		mix(min_scale.x, max_scale.x, r.x) * taper,
		mix(min_scale.y, max_scale.y, r.y) + clods * clod_scale_boost,
		mix(min_scale.z, max_scale.z, r.z) * taper) * patch;

	// Apply scale to offset
	vec3 offset = position_offset * scale;

	// Apply normal orientation
	if (align_to_normal) {
		orientation = normalize(mix(orientation, w_normal, normal_strength));
		mat3 alignment = align_to_vector(orientation);
		offset = alignment * offset;
		TRANSFORM = mat4(alignment);
	}

	// Apply rotation around orientation
	if (random_rotation) {
		mat3 rotation = rotation_matrix(orientation, r.x * TAU);
		TRANSFORM = mat4(rotation) * TRANSFORM;
	}

	if (!reject) {
		float fade_factor = 1.0 - smoothstep(max_dist * distance_fade_ammount, max_dist + 0.0001, dist);
		scale.y *= fade_factor;
		scale.x *= mix(1.0, fade_factor, 0.65);
		scale.z *= mix(1.0, fade_factor, 0.65);
		offset *= fade_factor;
	} else {
		// Degenerate triangles: filtered particles still run but draw nothing.
		pos.y = 0. / 0.;
		pos.xz = vec2(100000.0);
	}

	// Apply scale
	TRANSFORM[0] *= scale.x;
	TRANSFORM[1] *= scale.y;
	TRANSFORM[2] *= scale.z;

	// Apply the position
	TRANSFORM[3].xyz = pos.xyz + offset;

	// Save Fixed 2 Random values for Reg/Green color randomness
	CUSTOM.rg = r.rg;
	// Save Y component scale pre-rotation (height in metres)
	CUSTOM[3] = scale.y;
}

void process() {
	// Extract world space UV from Transform Matrix
	vec2 uv = (TRANSFORM[3].xz + CUSTOM.rg * wind_dithering) * noise_scale;
	// Scaled wind noise, updated per instance, at process FPS. Passed to Vertex()
	float gust = textureLod(main_noise, uv + TIME * wind_speed * normalize(wind_direction), 0.0).r;
	// Slow swell over the field so the wind arrives in waves.
	float swell = 0.72 + 0.28 * sin(TIME * 0.55 + TRANSFORM[3].x * 0.06 + TRANSFORM[3].z * 0.04);
	CUSTOM[2] = gust * swell * wind_strength;
}
