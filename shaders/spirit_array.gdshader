// Ancient spirit array: a glowing rune circle lying on the ground with a slow expanding
// ripple of light. Pure procedural (no textures): polar rings, twelve carved rune wedges
// that turn slowly, a breathing core and one outward ripple pulse. `attuned` wakes it.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform vec3 tint : source_color = vec3(0.52, 0.93, 0.82);
uniform float attuned = 0.0;

float hash(float n) {
	return fract(sin(n * 127.1) * 43758.5453);
}

void fragment() {
	// quad UV 0..1 -> -1..1, disc radius 0.94
	vec2 p = (UV * 2.0 - 1.0) / 0.94;
	float r = length(p);
	if (r > 1.0) {
		discard;
	}
	float a = atan(p.y, p.x);
	float t = TIME;

	// slow turning of the rune ring
	float turn = t * mix(0.05, 0.12, attuned);
	float ca = cos(turn), sa = sin(turn);
	vec2 q = vec2(p.x * ca - p.y * sa, p.x * sa + p.y * ca);
	float qa = atan(q.y, q.x);
	float qr = length(q);

	// rings
	float line = 0.0;
	line += smoothstep(0.018, 0.0, abs(r - 0.93));
	line += smoothstep(0.012, 0.0, abs(r - 0.80));
	line += smoothstep(0.010, 0.0, abs(r - 0.44));
	line += smoothstep(0.008, 0.0, abs(r - 0.30)) * 0.7;

	// twelve rune wedges between r 0.50 and 0.76
	float sector = floor((qa / 6.2831853 + 0.5) * 12.0);
	float local = fract((qa / 6.2831853 + 0.5) * 12.0);
	float id = hash(sector + 3.0);
	float band = step(0.50, qr) * step(qr, 0.76);
	float wedge = smoothstep(0.09, 0.05, abs(local - 0.5));
	float bars = step(0.35, fract(id * 7.0 + (qr - 0.50) * 4.0));
	float runes = band * wedge * bars;

	// radiating spokes from the core to the inner ring
	float spoke = smoothstep(0.06, 0.02, abs(fract((qa / 6.2831853 + 0.5) * 6.0) - 0.5));
	float rays = spoke * step(0.30, qr) * step(qr, 0.44) * 0.6;

	// light ripple: one ring travelling out from the core
	float wave = fract(t * mix(0.24, 0.34, attuned));
	float ripple = smoothstep(0.055, 0.0, abs(r - wave)) * (1.0 - wave) * 1.4;
	float core = exp(-r * 5.5) * 0.55;
	float breathe = 0.82 + 0.18 * sin(t * 2.2);

	float glow = (line + runes * 0.95 + rays) * breathe + ripple + core;
	glow *= mix(0.55, 1.0, attuned);
	float edge = 1.0 - smoothstep(0.92, 1.0, r);

	ALBEDO = tint * glow;
	ALPHA = clamp(glow * edge, 0.0, 1.0);
}
