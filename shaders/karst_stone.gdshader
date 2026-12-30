// Distant karst stone: world-space triplanar rock scan with moss on the upward faces,
// rain-streaked sides and a per-peak tint in vertex COLOR. No UVs needed on the mesh.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D stone_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float stone_scale = 0.045;
uniform float moss_scale = 0.10;
uniform vec3 stone_tint : source_color = vec3(0.72, 0.70, 0.66);
uniform vec3 moss_tint : source_color = vec3(0.30, 0.50, 0.22);
uniform float moss_amount = 0.62;
uniform float side_streaks = 0.35;

varying vec3 wpos;
varying vec3 wnrm;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

vec3 triplanar(sampler2D tex, vec3 p, vec3 n) {
	vec3 w = pow(abs(n), vec3(4.0));
	w /= (w.x + w.y + w.z);
	vec3 x = texture(tex, p.zy).rgb;
	vec3 y = texture(tex, p.xz).rgb;
	vec3 z = texture(tex, p.xy).rgb;
	return x * w.x + y * w.y + z * w.z;
}

void fragment() {
	vec3 n = normalize(wnrm);
	vec3 stone = triplanar(stone_tex, wpos * stone_scale, n) * stone_tint;
	vec3 moss = triplanar(moss_tex, wpos * moss_scale, n) * moss_tint;
	float detail = triplanar(stone_tex, wpos * moss_scale * 0.35, n).g;
	// rain streaks running down the steep faces
	float streak = texture(stone_tex, vec2(wpos.x * 0.04 + wpos.z * 0.03, wpos.y * 0.008)).g;
	float steep = 1.0 - smoothstep(0.25, 0.8, n.y);
	stone *= 1.0 - side_streaks * steep * smoothstep(0.35, 0.75, streak);
	// moss gathers on ledges and upward faces, patchy from noise
	float up = smoothstep(0.05, 0.65, n.y + (detail - 0.5) * 0.5);
	float patch = smoothstep(0.30, 0.72, detail + up * 0.35);
	float moss_mask = clamp(up * 0.8 + patch * 0.55, 0.0, 1.0) * moss_amount;
	vec3 col = mix(stone, moss, moss_mask) * COLOR.rgb;
	ALBEDO = col;
	ROUGHNESS = 0.95;
	SPECULAR = 0.15;
}
