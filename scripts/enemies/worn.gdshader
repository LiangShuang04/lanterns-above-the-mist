shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// One draw per joint; UV tags retain the original material family and roughness.
uniform sampler2D rust_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D rust_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D rust_arm : filter_linear_mipmap, repeat_enable;
uniform sampler2D cloth_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D cloth_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D cloth_arm : filter_linear_mipmap, repeat_enable;
uniform bool scanned = false;
uniform bool construct = false;
uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;
varying vec3 local_pos;
varying vec3 local_normal;

vec4 triplanar(sampler2D tex, vec3 p, vec3 w) {
	return texture(tex, p.yz) * w.x + texture(tex, p.xz) * w.y + texture(tex, p.xy) * w.z;
}
void vertex() {
	local_pos = VERTEX;
	local_normal = NORMAL;
}
void fragment() {
	vec3 weights = pow(abs(normalize(local_normal)), vec3(4.0));
	weights /= max(dot(weights, vec3(1.0)), 0.001);
	float family = floor(UV.x + 0.5); // cloth=0 metal=1 hide=2 leather=3 glass=4 bone=5
	bool metal = family == 1.0 || (construct && family != 4.0);
	vec3 p = local_pos * (metal ? 2.2 : 5.0);
	vec3 grain = vec3(0.5);
	vec3 arm = vec3(1.0, 0.8, 0.0);
	vec3 bump = vec3(0.5, 0.5, 1.0);
	if (scanned) {
		if (metal) {
			grain = triplanar(rust_albedo, p, weights).rgb;
			arm = triplanar(rust_arm, p, weights).rgb;
			bump = triplanar(rust_normal, p, weights).rgb;
		} else {
			grain = triplanar(cloth_albedo, p, weights).rgb;
			arm = triplanar(cloth_arm, p, weights).rgb;
			bump = triplanar(cloth_normal, p, weights).rgb;
		}
	}
	float weave = dot(grain, vec3(0.2126, 0.7152, 0.0722));
	float grime = smoothstep(0.12, 0.65, weave);
	vec3 base = COLOR.rgb;
	ALBEDO = base * mix(0.42, 1.12, grime);
	if (metal) ALBEDO = mix(ALBEDO, grain * vec3(0.48, 0.32, 0.20), 0.35);
	METALLIC = metal ? mix(0.15, 0.8, arm.b) : 0.0;
	ROUGHNESS = clamp(UV.y * 0.6 + arm.g * 0.4 + (1.0 - grime) * 0.15, 0.23, 1.0);
	AO = mix(0.65, 1.0, arm.r);
	// Surface-gradient bump mapping: normals stay in the joint's animated frame,
	// without needing imported UV tangents after material-surface consolidation.
	float height = (bump.r + bump.g - 1.0) * (metal ? 0.028 : 0.009);
	vec3 sigma_x = dFdx(VERTEX);
	vec3 sigma_y = dFdy(VERTEX);
	vec3 r1 = cross(sigma_y, NORMAL);
	vec3 r2 = cross(NORMAL, sigma_x);
	float determinant = dot(sigma_x, r1);
	if (abs(determinant) > 0.0000001) {
		vec3 gradient = sign(determinant) * (dFdx(height) * r1 + dFdy(height) * r2);
		NORMAL = normalize(abs(determinant) * NORMAL - gradient);
	}
	if (family == 2.0) {
		ROUGHNESS = clamp(UV.y + (1.0 - grime) * 0.2, 0.42, 0.9);
		ALBEDO *= mix(vec3(0.48, 0.32, 0.23), vec3(1.0), grime);
	}
	if (family == 4.0) { ROUGHNESS = 0.16; METALLIC = 0.35; ALBEDO = COLOR.rgb; }
	EMISSION = vec3(1.0, 0.32, 0.08) * hit_flash * 0.7;
}
