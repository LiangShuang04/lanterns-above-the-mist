// Adapted from Terrain3D 1.1 extras/particle_example/grass.gdshader (MIT,
// Copyright © 2023-2026 Cory Petkovsek, Roope Palmroos, and Contributors) for the
// grass_field blades: three blade colours tinted by the terrain colour map under them,
// wind gusts from the particle shader, bright tips and warm backlight.
// INSTANCE_CUSTOM = (random a, random b, wind force, height in metres).
shader_type spatial;
render_mode skip_vertex_transform, cull_disabled, blend_mix;

uniform vec2 wind_direction = vec2(1.0, 0.35);
uniform float bend_scale = 0.55;
uniform vec3 col_deep : source_color = vec3(0.15, 0.26, 0.07);
uniform vec3 col_fresh : source_color = vec3(0.30, 0.41, 0.11);
uniform vec3 col_dry : source_color = vec3(0.45, 0.42, 0.17);
uniform vec3 backlight_tint : source_color = vec3(0.52, 0.64, 0.22);
uniform float backlight_amount = 0.6;
uniform float roughness = 0.88;
uniform float tip_brighten = 0.22;

varying vec4 data;

void vertex() {
	// Blade mesh is 1 m tall with the root at y = 0.
	float h = clamp(VERTEX.y, 0.0, 1.5);
	data[2] = h * h; // non-linear bend weight, 0 at root
	// Pinch the tip a little more (the mesh is already tapered).
	VERTEX.xz *= (1.0 - 0.55 * data[2]);
	// Save random shifts for colour variation in the fragment shader.
	data.rg = INSTANCE_CUSTOM.rg;

	// Brighten tips, darken the root; skip darkening when the blade is growing in
	// (height scale below 0.35 means it is a nearly faded blade).
	COLOR = mix(COLOR, vec4(1.0), smoothstep(0.82, 1.0, data[2]) * tip_brighten);
	COLOR *= INSTANCE_CUSTOM[3] < 0.35 ? 1.0 : mix(0.62, 1.0, smoothstep(0.0, 0.35, data[2]));

	// World space vertex
	vec3 w_vertex = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float height_m = max(INSTANCE_CUSTOM[3], 0.05);
	float force = INSTANCE_CUSTOM[2] * data[2] * pow(height_m, 1.414) * bend_scale;
	// Cheap jitter at high wind values
	force -= fract(force * 256.0) * force * 0.05;
	vec2 direction = normalize(wind_direction);
	// Lateral wobble plus the bend along the wind.
	float wobble = sin(TIME * 2.1 * (1.0 + data.r + data.g) + w_vertex.x * 0.6) * 0.05 * height_m
		* (1.0 - INSTANCE_CUSTOM[2]) * data[2];
	w_vertex.xz += vec2(-direction.y, direction.x) * wobble;
	w_vertex.xz -= direction * force;
	w_vertex.y -= force * data[2] * 0.35;

	// Save final wind force for the fragment shader.
	data[3] = abs(force);

	VERTEX = (VIEW_MATRIX * vec4(w_vertex, 1.0)).xyz;
	NORMAL = normalize(MODELVIEW_NORMAL_MATRIX * (NORMAL + vec3(0.0, 0.85, 0.0) * data[2]));
	BINORMAL = MODELVIEW_NORMAL_MATRIX * BINORMAL;
	TANGENT = MODELVIEW_NORMAL_MATRIX * TANGENT;
}

void fragment() {
	// Two or three grass colours, chosen per tuft by the particle's random values.
	vec3 base = mix(col_deep, col_fresh, smoothstep(0.10, 0.62, data.r));
	base = mix(base, col_dry, smoothstep(0.68, 1.0, data.g) * 0.75);
	// COLOR carries blade gradient (root to tip) times the terrain colour map under
	// the tuft, so the grass matches the painted ground.
	ALBEDO = base * COLOR.rgb;
	ALBEDO *= mix(0.82, 1.0, data[2]);
	ROUGHNESS = roughness;
	SPECULAR = 0.15;
	// Light coming through the blades, stronger as the wind pushes them.
	BACKLIGHT = backlight_tint * backlight_amount * mix(0.55, 1.0, data[2]);
}
