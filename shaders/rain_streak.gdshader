// Slanted rain streaks: one billboarded quad per particle, its long axis following the
// projected world fall direction so streaks always lean with the wind and stay visible
// against bright or dark backgrounds. Soft tapered core, cheap and no depth write.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

uniform vec3 fall_dir = vec3(0.34, -1.0, 0.12);
uniform vec3 tint : source_color = vec3(0.80, 0.87, 0.96);
uniform float width = 0.045;      // maximum world width (near camera); thinner farther away
uniform float px_width = 0.0017;  // world width per metre of depth (~1.5-2 px at 1080p)
uniform float min_width = 0.0035;
uniform float length = 0.65;
uniform float opacity = 0.38;

varying float v_seed;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	v_seed = fract(sin(dot(origin.xz + origin.y * 0.17, vec2(12.9898, 78.233))) * 43758.5453);
	vec3 cam_up = normalize(INV_VIEW_MATRIX[1].xyz);
	vec3 cam_fwd = normalize(INV_VIEW_MATRIX[2].xyz);
	vec3 vdir = normalize(fall_dir);
	vec3 proj = vdir - cam_fwd * dot(vdir, cam_fwd);
	float pl = length(proj);
	vec3 axis = pl > 0.05 ? proj / pl : -cam_up;
	vec3 side = normalize(cross(axis, cam_fwd));
	float depth = max(-(VIEW_MATRIX * vec4(origin, 1.0)).z, 0.1);
	float w = clamp(depth * px_width, min_width, width);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
		vec4(side * w, 0.0),
		vec4(axis * length, 0.0),
		vec4(cam_fwd, 0.0),
		vec4(origin, 1.0));
}

void fragment() {
	float x = abs(UV.x * 2.0 - 1.0);
	float y = UV.y;
	float taper = smoothstep(0.0, 0.12, y) * (1.0 - smoothstep(0.78, 1.0, y));
	float core = 1.0 - x * x;
	float a = core * taper;
	if (a < 0.01) {
		discard;
	}
	ALBEDO = tint * (0.86 + 0.24 * v_seed);
	ALPHA = clamp(a * opacity * (0.85 + 0.30 * v_seed), 0.0, 1.0);
}
