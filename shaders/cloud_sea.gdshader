// Soft, thick mist bank hugging the far karst peak bases: several concentric vertical
// shells of varying height (built in ambient_life.gd), scrolling fbm noise breaks the top
// edge and thins the body, vertical fades remove the bottom and top seams, radial fades
// soften the inner and outer edges, and everything dims at night.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;

uniform vec3 day_color : source_color = vec3(0.66, 0.74, 0.82);
uniform vec3 night_color : source_color = vec3(0.10, 0.14, 0.22);
uniform vec3 warm_color : source_color = vec3(0.90, 0.80, 0.68);
uniform float night = 0.0;
uniform float opacity = 0.34;
uniform float inner_radius = 108.0;
uniform float outer_radius = 720.0;
uniform float inner_margin = 42.0;
uniform float outer_margin = 170.0;

varying vec3 wpos;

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
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float r = length(wpos.xz);
	float inner = smoothstep(inner_radius, inner_radius + inner_margin, r);
	float outer = 1.0 - smoothstep(outer_radius - outer_margin, outer_radius, r);
	float fade = inner * outer;
	vec2 wind = vec2(TIME * 0.012, TIME * 0.004);
	float n1 = fbm(wpos.xz * 0.008 + wind);
	float n2 = fbm(wpos.xz * 0.024 - wind * 1.7 + vec2(9.2, 3.4));
	float n3 = fbm(vec2(wpos.y * 0.09 + TIME * 0.010, (wpos.x + wpos.z) * 0.006));
	// UV.y runs 0 at the bank foot to 1 at its (per-azimuth varying) top.
	float h = UV.y;
	float bottom_fade = smoothstep(0.0, 0.24, h);
	float top_edge = 0.40 + 0.38 * n2 + 0.12 * (n1 - 0.5);
	float top_fade = 1.0 - smoothstep(top_edge, top_edge + 0.30, h);
	top_fade *= 1.0 - smoothstep(0.84, 1.0, h);
	float density = 0.42 + 0.58 * smoothstep(0.30, 0.72, n1 * 0.62 + n2 * 0.38 + (n3 - 0.5) * 0.22);
	float alpha = clamp(opacity * fade * bottom_fade * top_fade * density, 0.0, 1.0);
	vec3 col = mix(day_color, night_color, night);
	col = mix(col, warm_color, (1.0 - night) * 0.22 * clamp(0.5 + wpos.x * 0.0015, 0.0, 1.0));
	col *= 0.82 + 0.26 * n2;
	ALBEDO = col;
	ALPHA = alpha;
}
