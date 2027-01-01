shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled;

// Shared soft particle sprite shader: smoke/dust puffs, thin stretched sparks and textured
// debris chunks. Billboards in the vertex shader, randomly rotates each particle, grows and
// fades over its lifetime (INSTANCE_CUSTOM.y), tints with the material tint, shapes the
// silhouette from the CC0 Kenney sprite alpha (irregular, no hard circles) and softly
// fades into scene geometry/ground with a depth-based proximity fade.
uniform vec4 tint : source_color = vec4(0.62, 0.58, 0.50, 0.45);
uniform sampler2D sprite_tex : source_color, filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec2 sprite_half = vec2(0.1, 0.1);
uniform float spark = 0.0;
uniform float debris = 0.0;
uniform float grow = 0.35;
uniform float proximity_fade = 0.4;
uniform float brightness = 1.25;

varying vec2 sprite_uv;
varying float view_dist;
varying float life_phase;

void vertex() {
	vec3 center = MODEL_MATRIX[3].xyz;
	float sx = length(MODEL_MATRIX[0].xyz);
	float sy = length(MODEL_MATRIX[1].xyz);
	float seed = dot(center.xz, vec2(12.9898, 78.233)) + center.y * 37.719;
	float ang = INSTANCE_CUSTOM.x + fract(sin(seed) * 43758.5453) * 6.2831853;
	float life = INSTANCE_CUSTOM.y;
	if (INSTANCE_CUSTOM.x == 0.0 && INSTANCE_CUSTOM.y == 0.0 && INSTANCE_CUSTOM.z == 0.0 && INSTANCE_CUSTOM.w == 0.0) {
		life = 0.5;
	} else {
		life = clamp(life, 0.0, 1.0);
	}
	life_phase = life;
	float grow_scale = mix(1.0 - grow, 1.0 + grow, smoothstep(0.0, 1.0, life));
	sprite_uv = VERTEX.xy / max(sprite_half * 2.0, vec2(0.0001)) + vec2(0.5);
	vec2 q = VERTEX.xy * vec2(sx, sy) * grow_scale;
	float c = cos(ang);
	float s = sin(ang);
	vec2 r = vec2(q.x * c - q.y * s, q.x * s + q.y * c);
	vec3 right = INV_VIEW_MATRIX[0].xyz;
	vec3 up = INV_VIEW_MATRIX[1].xyz;
	vec3 world = center + right * r.x + up * r.y;
	vec4 view_pos = VIEW_MATRIX * vec4(world, 1.0);
	view_dist = -view_pos.z;
	POSITION = PROJECTION_MATRIX * view_pos;
}

void fragment() {
	float life = life_phase;
	vec2 uv = clamp(sprite_uv, vec2(0.0), vec2(1.0));
	vec4 tex = texture(sprite_tex, uv);
	vec4 tex2 = texture(sprite_tex, uv.yx * vec2(1.0, 1.0) * 0.85 + vec2(0.08, 0.13));
	vec2 q = uv - vec2(0.5);
	float radial_edge = 1.0 - smoothstep(0.40, 0.5, length(q));
	float a = max(tex.a, tex2.a * 0.8);
	float shape;
	if (spark > 0.5) {
		float along = 1.0 - smoothstep(0.26, 0.5, abs(q.y));
		float across = (1.0 - smoothstep(0.03, 0.5, abs(q.x))) * (1.0 - abs(q.y) * 1.2);
		shape = max(along * across, 0.0) * clamp(0.55 + 0.45 * a, 0.0, 1.0);
	} else if (debris > 0.5) {
		shape = smoothstep(0.10, 0.42, a * 1.7) * radial_edge;
	} else {
		shape = clamp(a * 1.9, 0.0, 1.0) * radial_edge;
	}
	float puff_env = smoothstep(0.0, 0.12, life) * (1.0 - smoothstep(0.45, 1.0, life));
	float spark_env = smoothstep(0.0, 0.06, life) * (1.0 - smoothstep(0.16, 0.68, life)) * 0.72;
	float life_env = mix(puff_env, spark_env, spark);
	float depth = texture(depth_tex, SCREEN_UV).x;
	vec4 upos = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	upos.xyz /= max(upos.w, 0.00001);
	float scene_dist = -upos.z;
	float proximity = clamp((scene_dist - view_dist) / max(proximity_fade, 0.001), 0.0, 1.0);
	proximity = smoothstep(0.0, 1.0, proximity);
	float lum = mix(0.55 + 0.45 * a, 0.85 + 0.45 * tex.r, spark);
	vec3 col = tint.rgb * lum * brightness;
	ALBEDO = col;
	ALPHA = clamp(tint.a * shape * life_env * proximity, 0.0, 1.0);
}
