// Waterfall ribbon: falling water streaks scrolled down by layered noise, domain-warped so the
// braids break as they drop, white froth at the lip and where the veil dissolves into the mist at
// its foot, soft transparent edges, and a fade-out toward the bottom (foot_fade: 0.55 for the
// distant floating-peak falls that melt into mid-air, ~0.88 for the small cascade into the spring).
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;

uniform vec3 water_color : source_color = vec3(0.86, 0.95, 1.0);
uniform vec3 foam_color : source_color = vec3(0.96, 0.99, 1.0);
uniform float flow_speed = 1.6;
uniform float opacity = 0.86;
uniform float night = 0.0;
uniform float foot_fade = 0.55;
uniform float foam_amount = 0.65;
uniform float top_lip = 1.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void fragment() {
	float u = UV.x;
	float v = UV.y;
	float t = TIME * flow_speed;
	// domain warp so the vertical streaks braid and break as they fall
	float warp = vnoise(vec2(u * 3.0 + 1.7, v * 4.0 - t * 0.9)) - 0.5;
	float uu = u + warp * 0.09 * (0.3 + v);
	float fall = vnoise(vec2(uu * 4.0 + 3.1, v * 4.0 - t * 1.2));
	float streak = vnoise(vec2(uu * 8.0, v * 7.0 - t * 3.0));
	float fine = vnoise(vec2(uu * 24.0, v * 22.0 - t * 4.8));
	float strands = vnoise(vec2(uu * 14.0, v * 3.0 - t * 2.6));
	float veil = vnoise(vec2(uu * 2.0, v * 2.0 - t * 0.7));
	float body = clamp(fall * 0.32 + streak * 0.26 + fine * 0.12 + strands * 0.18 + veil * 0.12, 0.0, 1.0);
	// separated falling threads with gaps between them (see-through, not a solid sheet)
	float thread = smoothstep(0.34, 0.82, streak * 0.5 + strands * 0.5);
	float edge = smoothstep(0.0, 0.20, u) * smoothstep(1.0, 0.80, u);
	float top_fade = smoothstep(0.0, 0.04, v);
	float bottom_fade = 1.0 - smoothstep(foot_fade, 1.0, v);
	// white water at the lip and a frothing band where the veil dissolves at the foot
	float lip = (1.0 - smoothstep(0.0, 0.07, v)) * top_lip;
	float foot_band = smoothstep(foot_fade - 0.16, foot_fade - 0.02, v) * (1.0 - smoothstep(foot_fade, min(1.0, foot_fade + 0.16), v));
	float froth = clamp(vnoise(vec2(uu * 18.0, v * 30.0 - t * 5.5)) * 0.65 + fine * 0.35, 0.0, 1.0);
	float foam = clamp((foot_band * 1.15 + lip * 0.9) * foam_amount * (0.55 + 0.45 * froth), 0.0, 1.0);
	float alpha = opacity * edge * top_fade * bottom_fade * smoothstep(0.30, 0.74, body + 0.08 + foam * 0.45) * mix(0.5, 1.0, thread);
	vec3 col = mix(water_color, water_color * 0.52, night);
	col *= 0.78 + 0.34 * body + 0.10 * fine;
	vec3 foam_col = mix(foam_color, foam_color * 0.55, night);
	col = mix(col, foam_col, foam);
	col += vec3(0.10, 0.12, 0.14) * fine * (1.0 - night) * (1.0 - foam);
	ALBEDO = col;
	ALPHA = clamp(alpha + foam * 0.35 * edge * top_fade * bottom_fade, 0.0, 1.0);
}
