// Spirit Sense: a jade ripple of light that hugs the ground and spreads out from the
// cultivator. A bright leading ring with two softer echoes behind it and a faint trailing
// wake, slightly petalled so it reads as brushed jade rather than a plain circle.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform vec3 tint : source_color = vec3(0.42, 0.93, 0.78);
uniform float progress = 0.0;
uniform float half_size = 37.0;
uniform float max_radius = 35.0;
uniform float fade = 1.0;

void fragment() {
	vec2 p = (UV * 2.0 - 1.0) * half_size;
	float r = length(p);
	float front = progress * max_radius;
	float width = mix(0.85, 1.35, progress);
	float lead = smoothstep(width, 0.0, abs(r - front));
	float echo = smoothstep(width * 0.75, 0.0, abs(r - front * 0.82)) * 0.42;
	float echo2 = smoothstep(width * 0.55, 0.0, abs(r - front * 0.62)) * 0.2;
	float a = atan(p.y, p.x);
	float petal = 0.78 + 0.22 * sin(a * 8.0 + TIME * 0.7);
	float wake = (1.0 - smoothstep(0.0, 3.2, front - r)) * step(r, front) * 0.16;
	float out_fade = 1.0 - smoothstep(0.8, 1.0, progress) * 0.85;
	float glow = (lead + (echo + echo2) * petal + wake * petal) * out_fade * fade;
	ALBEDO = tint * (0.75 + 0.45 * glow);
	ALPHA = clamp(glow, 0.0, 1.0);
}
