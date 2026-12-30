// Spirit spring water: a round pool that refracts the scene behind it through a screen
// texture offset by gentle animated ripples, reads the depth texture for thickness (deep
// jade in the middle, clear at the rim, soft edge where it meets stones) and glows faintly
// from within. UV is the plane's UV; the pool is disc-shaped in UV space.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_schlick_ggx;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 shallow_color : source_color = vec3(0.20, 0.52, 0.42);
uniform vec3 deep_color : source_color = vec3(0.03, 0.15, 0.16);
uniform vec3 glow_color : source_color = vec3(0.38, 0.98, 0.72);
uniform float refraction = 0.012;
uniform float ripple_strength = 0.9;
uniform float glow = 0.45;
uniform float edge_softness = 0.9;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 c = UV - vec2(0.5);
	float dist = length(c) * 2.0;
	if (dist > 1.0) {
		discard;
	}
	vec2 p = world_pos.xz;
	float t = TIME;
	float nx = cos(p.x * 2.1 + t * 0.9) * 0.5 + cos(p.x * 3.7 - p.y * 2.9 + t * 1.7) * 0.3 + cos(p.y * 4.3 + t * 1.1) * 0.2;
	float nz = cos(p.y * 2.3 - t * 0.8) * 0.5 + cos(p.y * 3.3 + p.x * 2.7 + t * 1.5) * 0.3 + cos(p.x * 4.1 - t * 1.2) * 0.2;
	vec2 rip = vec2(nx, nz) * ripple_strength;
	float my_depth = -VERTEX.z;
	float d_sample = texture(depth_tex, SCREEN_UV).x;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, d_sample, 1.0);
	vec4 view_pos = INV_PROJECTION_MATRIX * ndc;
	view_pos.xyz /= view_pos.w;
	float scene_d = -view_pos.z;
	float thickness = clamp(scene_d - my_depth, 0.0, 4.0);
	float edge = smoothstep(0.0, 0.25, thickness);
	vec2 ref_uv = clamp(SCREEN_UV + rip * refraction * edge * (0.35 + 0.25 * thickness), vec2(0.001), vec2(0.999));
	vec3 behind = texture(screen_tex, ref_uv).rgb;
	float absorb = smoothstep(0.0, 1.6, thickness);
	vec3 water = mix(shallow_color, deep_color, absorb);
	// light passing through shallow water picks up the jade tint, deeper water hides the bottom
	vec3 through = mix(behind * mix(vec3(1.0), shallow_color * 2.4, 0.55), water, 0.35 + 0.4 * absorb);
	ALBEDO = through;
	float pulse = 0.65 + 0.35 * sin(t * 1.1 + p.x * 0.6 + p.y * 0.4);
	float rim = smoothstep(0.82, 1.0, dist);
	EMISSION = glow_color * glow * pulse * (0.25 + 0.5 * absorb + 0.6 * rim);
	ROUGHNESS = 0.06;
	SPECULAR = 0.65;
	METALLIC = 0.0;
	vec3 bump = (VIEW_MATRIX * vec4(nx * 0.07, 0.0, nz * 0.07, 0.0)).xyz;
	NORMAL = normalize(NORMAL + bump);
	ALPHA = mix(0.80, 0.96, absorb) * (1.0 - smoothstep(0.90, 1.0, dist));
}
