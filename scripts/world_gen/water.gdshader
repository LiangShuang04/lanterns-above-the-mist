// Lake and river water for the endless valleys: one large flat plane that follows the
// viewer in snapped steps. Refracts the scene behind it through animated ripple normals,
// reads the depth texture for thickness (dark teal in the deep, clearer over the shore
// bed), lays drifting shoreline foam where the water is shallow, and fades into the mist
// at distance so the plane edge never shows. Natural, unglowing water in the
// ink-and-mist palette (reference: shaders/spring_water.gdshader).
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_schlick_ggx;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 shallow_color : source_color = vec3(0.045, 0.16, 0.14);
uniform vec3 deep_color : source_color = vec3(0.006, 0.045, 0.05);
uniform vec3 foam_color : source_color = vec3(0.82, 0.87, 0.87);
uniform float refraction = 0.014;
uniform float ripple_strength = 1.0;
uniform float foam_width = 0.6;
uniform float foam_speed = 0.35;
uniform float fade_start = 220.0;
uniform float fade_end = 320.0;
// Logical world xz offset (ground.origin_shift.xz): keeps waves/foam anchored to the
// terrain when the floating origin shifts the physical world.
uniform vec2 wave_offset = vec2(0.0);

varying vec3 world_pos;

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 id = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(id), hash21(id + vec2(1.0, 0.0)), u.x),
		mix(hash21(id + vec2(0.0, 1.0)), hash21(id + vec2(1.0, 1.0)), u.x), u.y);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = world_pos.xz + wave_offset;
	float t = TIME;
	// world-fixed swell: travelling sine sets plus a slow cross chop; world-space so the
	// snapped plane movement never makes the pattern swim
	float w = sin(p.x * 0.55 + t * 0.9) * 0.5 + sin(p.y * 0.47 - t * 0.7) * 0.5
		+ sin((p.x + p.y) * 0.23 + t * 0.4) * 0.35;
	float nx = cos(p.x * 1.7 + t * 1.1) * 0.4 + cos(p.x * 0.9 - p.y * 1.3 + t * 1.6) * 0.25
		+ cos(p.x * 3.3 + p.y * 2.1 - t * 2.0) * 0.12;
	float nz = cos(p.y * 1.9 - t * 1.0) * 0.4 + cos(p.y * 1.1 + p.x * 1.4 - t * 1.4) * 0.25
		+ cos(p.y * 3.1 - p.x * 2.3 + t * 1.8) * 0.12;
	vec2 rip = vec2(nx, nz) * ripple_strength;

	// thickness from the depth texture: water between the eye and the bed
	float my_depth = -VERTEX.z;
	float d_sample = texture(depth_tex, SCREEN_UV).x;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, d_sample, 1.0);
	vec4 view_pos = INV_PROJECTION_MATRIX * ndc;
	view_pos.xyz /= view_pos.w;
	float scene_d = -view_pos.z;
	float thickness = clamp(scene_d - my_depth, 0.0, 6.0);
	float view_dist = length(view_pos.xyz);

	// shoreline foam: a drifting band where the water is shallow, plus a wet trailing line
	float ft = thickness + 0.10 * w;
	float fn = vnoise(p * 0.9 + vec2(t * foam_speed, -t * foam_speed * 0.6)) * 0.6
		+ vnoise(p * 2.3 - vec2(t * foam_speed * 1.7, t * foam_speed)) * 0.4;
	float foam = smoothstep(foam_width, 0.0, ft) * (0.55 + 0.45 * fn);
	float wet = smoothstep(foam_width * 2.8, foam_width * 0.6, ft) * 0.30 * fn;
	foam = clamp(foam + wet * (1.0 - foam), 0.0, 1.0);

	// refraction of the bed through the surface, stronger with depth
	float edge = smoothstep(0.0, 0.25, thickness);
	vec2 ref_uv = clamp(SCREEN_UV + rip * refraction * edge * (0.35 + 0.2 * thickness), vec2(0.001), vec2(0.999));
	vec3 behind = texture(screen_tex, ref_uv).rgb;

	float absorb = smoothstep(0.0, 1.6, thickness);
	vec3 jade = mix(shallow_color, deep_color, absorb);
	vec3 through = behind * mix(vec3(0.24, 0.34, 0.30), jade * 1.25, 0.88) + jade * 0.22;
	vec3 col = mix(through, jade, absorb * 0.5);
	col = mix(col, foam_color, foam * 0.85);

	// distance fade into the mist so the plane edge never shows
	float fade = 1.0 - smoothstep(fade_start, fade_end, view_dist);
	if (fade <= 0.002) {
		discard;
	}

	ALBEDO = col;
	EMISSION = foam_color * foam * 0.05;
	ROUGHNESS = 0.07;
	SPECULAR = 0.2;
	METALLIC = 0.0;
	// ripple normals: stronger where there is no foam, for highlights and reflections
	vec3 bump = (VIEW_MATRIX * vec4(nx * 0.16 * (1.0 - foam), 0.0, nz * 0.16 * (1.0 - foam), 0.0)).xyz;
	NORMAL = normalize(NORMAL + bump);
	ALPHA = mix(0.60, 0.92, absorb) * fade;
}