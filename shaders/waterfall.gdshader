// Waterfall ribbon off a floating peak: falling water streaks scrolled down by noise,
// soft transparent edges and a fade-out toward the bottom so it melts into mid-air mist.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;

uniform vec3 water_color : source_color = vec3(0.86, 0.95, 1.0);
uniform float flow_speed = 1.6;
uniform float opacity = 0.86;
uniform float night = 0.0;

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
	float fall = vnoise(vec2(u * 4.0 + 3.1, v * 5.0 - t * 1.2));
	float streak = vnoise(vec2(u * 7.0, v * 9.0 - t * 3.0));
	float fine = vnoise(vec2(u * 21.0, v * 26.0 - t * 4.5));
	float edge = smoothstep(0.0, 0.22, u) * smoothstep(1.0, 0.78, u);
	float top_fade = smoothstep(0.0, 0.05, v);
	float bottom_fade = 1.0 - smoothstep(0.50, 1.0, v);
	float body = clamp(fall * 0.55 + streak * 0.30 + fine * 0.15, 0.0, 1.0);
	float alpha = opacity * edge * top_fade * bottom_fade * smoothstep(0.16, 0.70, body + 0.14);
	vec3 col = mix(water_color, water_color * 0.52, night);
	col += vec3(0.10, 0.12, 0.14) * fine * (1.0 - night);
	ALBEDO = col;
	ALPHA = alpha;
}
