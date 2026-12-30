// Low cloud sea ring around the far karst peak bases: scrolling procedural cloud noise,
// soft radial fades at the inner and outer edges (no hard edge anywhere), dimmed at night.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;

uniform vec3 day_color : source_color = vec3(0.88, 0.92, 0.96);
uniform vec3 night_color : source_color = vec3(0.24, 0.31, 0.45);
uniform vec3 warm_color : source_color = vec3(1.0, 0.86, 0.70);
uniform float night = 0.0;
uniform float opacity = 0.88;
uniform float inner_radius = 108.0;
uniform float outer_radius = 720.0;
uniform float inner_margin = 30.0;
uniform float outer_margin = 120.0;

varying vec2 wpos;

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

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(17.3, 9.1);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	float r = length(wpos);
	float inner = smoothstep(inner_radius, inner_radius + inner_margin, r);
	float outer = 1.0 - smoothstep(outer_radius - outer_margin, outer_radius, r);
	float fade = inner * outer;
	vec2 wind = vec2(TIME * 0.012, TIME * 0.004);
	float n1 = fbm(wpos * 0.008 + wind);
	float n2 = fbm(wpos * 0.022 - wind * 1.7 + vec2(9.2, 3.4));
	float density = smoothstep(0.40, 0.68, n1 * 0.72 + n2 * 0.28);
	float alpha = clamp(opacity * fade * density, 0.0, 1.0);
	vec3 col = mix(day_color, night_color, night);
	col = mix(col, warm_color, (1.0 - night) * 0.25 * clamp(0.5 + wpos.x * 0.0015, 0.0, 1.0));
	col *= 0.88 + 0.22 * n2;
	ALBEDO = col;
	ALPHA = alpha;
}
