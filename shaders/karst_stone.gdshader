// Distant karst cliffs and floating mountains: pale grey-buff limestone with deep vertical
// fluting, cracks and horizontal strata, dark green vegetation only in patches on ledges and
// crowns (world normal + noise, capped by veg_coverage), and per-ring aerial perspective
// (haze uniform: farther rings paler and bluer; works with volumetric fog off).
// Vertex COLOR.a = geometry vegetation hint (crowns/ledges/trees), COLOR.rgb = stone tint.
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D stone_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float stone_scale = 0.045;
uniform float moss_scale = 0.12;
uniform vec3 stone_tint : source_color = vec3(0.88, 0.82, 0.70);
uniform vec3 dark_tint : source_color = vec3(0.42, 0.39, 0.35);
uniform vec3 moss_tint : source_color = vec3(0.11, 0.21, 0.09);
uniform vec3 grass_tint : source_color = vec3(0.17, 0.28, 0.11);
uniform float veg_coverage : hint_range(0.0, 0.4) = 0.36;
uniform float haze : hint_range(0.0, 1.0) = 0.0;
uniform vec3 haze_color = vec3(0.56, 0.66, 0.80);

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
	vec3 p = wpos;
	float steep = 1.0 - smoothstep(0.12, 0.72, n.y);
	// --- exposed limestone rock
	vec3 rock = triplanar(stone_tex, p * stone_scale, n);
	float detail = triplanar(stone_tex, p * stone_scale * 2.7, n).g;
	// horizontal strata: warped beds following height
	float warp = texture(stone_tex, p.xz * 0.0045).r - 0.5;
	float strata_coord = p.y * 0.085 + warp * 2.4 + dot(p.xz, vec2(0.008, 0.011));
	float beds = 0.5 + 0.5 * sin(strata_coord * 6.28318);
	float bed_soft = smoothstep(0.18, 0.82, beds);
	float thin_beds = 0.5 + 0.5 * sin(strata_coord * 19.0 + 1.7);
	// vertical water streaks running down the cliff faces
	float streak_a = texture(stone_tex, vec2((p.x * 0.8 + p.z * 0.6) * 0.07, p.y * 0.008)).r;
	float streak_b = texture(stone_tex, vec2((p.x * 0.55 - p.z * 0.85) * 0.15, p.y * 0.012 + 0.37)).g;
	float streak = streak_a * 0.65 + streak_b * 0.35;
	// deep fluting: wide recessed grooves and thin sharp vertical cracks
	float groove = smoothstep(0.52, 0.84, 1.0 - streak);
	float crack_n = texture(stone_tex, vec2((p.x * 0.5 - p.z * 0.9) * 0.045, p.y * 0.006 + 0.7)).b;
	float cracks = smoothstep(0.70, 0.88, crack_n) * smoothstep(0.35, 0.75, streak_a);
	// pale grey-buff limestone: mostly pale rock, darker in grooves and cracks
	float pale = 0.46 + 0.34 * bed_soft + 0.16 * thin_beds + 0.22 * (rock.g - 0.5) + 0.16 * (detail - 0.5);
	vec3 stone = mix(dark_tint, stone_tint, clamp(pale, 0.0, 1.0));
	stone *= vec3(0.86 + 0.42 * rock.r, 0.86 + 0.42 * rock.g, 0.86 + 0.42 * rock.b);
	float wet = steep * smoothstep(0.50, 0.85, streak);
	stone = mix(stone, dark_tint * (0.75 + 0.35 * rock.g), clamp(wet * 0.42 + groove * 0.28 + cracks * 0.55, 0.0, 1.0));
	// --- vegetation: dark green only in patches where the world normal faces up (ledges/crowns)
	// and the noise agrees; total blend limited to veg_coverage (<= 40%).
	float moss_detail = triplanar(stone_tex, p * moss_scale * 0.35, n).g;
	float up = smoothstep(0.42, 0.80, n.y + (moss_detail - 0.5) * 0.36);
	float patch = texture(stone_tex, p.xz * 0.022 + p.y * 0.017).g;
	patch = smoothstep(0.46, 0.72, patch * 0.7 + streak_b * 0.3);
	float hint = clamp(COLOR.a, 0.0, 1.0);
	float veg = up * patch * (0.35 + 0.80 * hint);
	veg = clamp(veg, 0.0, 1.0);
	float mask = smoothstep(0.52, 0.84, veg) * veg_coverage;
	vec3 moss = triplanar(moss_tex, p * moss_scale, n);
	vec3 green = mix(moss * moss_tint * 1.9, grass_tint * (0.62 + 0.5 * moss_detail), 0.42);
	vec3 col = mix(stone, green, mask) * COLOR.rgb;
	// tiny in-mesh conifers (vertex alpha 1.0) stay dark green
	float tree = step(0.94, COLOR.a) * smoothstep(0.05, 0.35, n.y + 0.30);
	col = mix(col, green * 2.6, tree);
	// --- aerial perspective baked into the shader (works with volumetric fog off)
	col = mix(col, haze_color * (0.82 + 0.18 * col), haze);
	ALBEDO = col;
	ROUGHNESS = 0.94;
	SPECULAR = 0.16;
	BACKLIGHT = green * 0.16 * mask;
}
