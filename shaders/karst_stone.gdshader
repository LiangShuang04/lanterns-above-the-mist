// Distant karst cliffs and floating mountains: world-space triplanar pale limestone scan
// with lighter bands and dark rain streaks running down the cliffs, green moss and
// vegetation on ledges and tops (vertex COLOR.a = vegetation weight, COLOR.rgb = tint).
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D stone_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float stone_scale = 0.035;
uniform float moss_scale = 0.11;
uniform vec3 stone_tint : source_color = vec3(0.98, 0.96, 0.92);
uniform vec3 dark_tint : source_color = vec3(0.46, 0.44, 0.41);
uniform vec3 moss_tint : source_color = vec3(0.24, 0.42, 0.17);
uniform vec3 grass_tint : source_color = vec3(0.34, 0.52, 0.21);
uniform float moss_amount = 0.9;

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
	vec3 rock = triplanar(stone_tex, wpos * stone_scale, n);
	float steep = 1.0 - smoothstep(0.15, 0.75, n.y);
	// pale limestone bands and dark water streaks running vertically down the cliffs
	float band = texture(stone_tex, vec2((wpos.x + wpos.z) * 0.03, wpos.y * 0.006)).g;
	float streak = texture(stone_tex, vec2((wpos.x * 0.7 - wpos.z * 0.6) * 0.08, wpos.y * 0.011)).r;
	float pale = smoothstep(0.32, 0.72, band) * (0.55 + 0.45 * streak);
	vec3 stone = rock * mix(dark_tint, stone_tint, 0.42 + 0.58 * pale) * 1.25;
	float wet = steep * smoothstep(0.52, 0.88, 1.0 - streak);
	stone *= mix(vec3(1.0), vec3(0.60, 0.59, 0.56), wet * 0.7);
	// moss and vegetation: geometry vegetation weight (ledges/tops/trees) + upward faces
	float detail = triplanar(stone_tex, wpos * moss_scale * 0.4, n).g;
	float up = smoothstep(0.05, 0.7, n.y + (detail - 0.5) * 0.4);
	float veg = clamp(COLOR.a * 0.92 + up * 0.42 * smoothstep(0.25, 0.75, detail), 0.0, 1.0);
	float mask = clamp(veg, 0.0, 1.0) * moss_amount;
	vec3 moss = triplanar(moss_tex, wpos * moss_scale, n);
	vec3 green = mix(moss * grass_tint * 2.2, grass_tint * (0.7 + 0.55 * detail), 0.45);
	vec3 col = mix(stone, green, mask) * COLOR.rgb;
	ALBEDO = col;
	ROUGHNESS = 0.93;
	SPECULAR = 0.18;
	BACKLIGHT = green * 0.22 * mask;
}
