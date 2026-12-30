// White spirit bird: wing flap in the vertex shader. UV2.x is the wing weight
// (0 at the body, 1 at the wing tip); INSTANCE_CUSTOM.x is each bird's beat phase.
shader_type spatial;
render_mode cull_disabled, fog_disabled;

uniform vec3 bird_color : source_color = vec3(0.93, 0.96, 1.0);
uniform vec3 glow_color : source_color = vec3(0.62, 0.74, 0.95);
uniform float glow = 0.42;
uniform float flap_speed = 5.2;
uniform float flap_amp = 0.62;
uniform float night = 0.0;

void vertex() {
	float w = clamp(UV2.x, 0.0, 1.0);
	float phase = INSTANCE_CUSTOM.x;
	float beat = sin(TIME * flap_speed + phase);
	VERTEX.y += w * beat * flap_amp;
	VERTEX.y -= w * w * 0.20;
	VERTEX.z += w * beat * 0.05;
}

void fragment() {
	float dim = mix(1.0, 0.36, night);
	ALBEDO = bird_color * dim;
	EMISSION = glow_color * glow * mix(1.0, 0.45, night);
	ROUGHNESS = 0.9;
}
