// Weathered mountain stone laid on by WORLD position at real size (no stretching on any wall
// size): triplanar scan, grime rising from the ground, rain streaks under the top edge, sand
// dust on faces that look up and a drift blended in at the foot. Trim sheet: pale stone on
// the left half of each texture, dark trim on the right; vertex colour red = 1 marks an
// exposed dowel / timber stain, so a ruin and its dowels are one mesh, one material, one call.
// Fallen-sect lore layer (seeded from the node's world position, no per-ruin script data):
// moon-moss and lichen crusts on top faces, low down and on seeded wall spots with damp dark
// streaks running down; tribulation-lightning burn scars with glassy cores on some upper
// faces; a carved relief band with abstract seal glyphs and faded vermilion paint on ~60% of
// ruins; a dormant spirit-formation circle-and-arc array inlaid on ~25%, faint jade/azure
// EMISSION pulsing slowly; subtle rain wetness on upward faces.
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D arm_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float metres = 2.7;
uniform float rust_metres = 0.6;
uniform vec3 tint : source_color = vec3(1.0);
uniform vec3 dust_color : source_color = vec3(0.60, 0.50, 0.38);
uniform float bump = 1.0;
uniform float moss_strength = 1.0;
uniform float lightning_scorch = 1.0;
uniform float relief_strength = 1.0;
uniform float formation_emission = 1.0;
uniform float rain_wetness = 1.0;
uniform float rain_wet = 0.0;
instance uniform float base_y = 0.0;
instance uniform float top_y = 3.0;
instance uniform float shade = 1.0;
instance uniform float warm = 0.0;

varying vec3 wp;
varying vec3 wn;
varying vec2 np;
varying float rust;

float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + 1.0), f.x), f.y);
}
// cheap 1D smooth noise (damp streak columns), 2 hashes instead of 4
float n1(float x) {
	float i = floor(x), f = fract(x); f = f * f * (3.0 - 2.0 * f);
	return mix(hash(vec2(i, 7.3)), hash(vec2(i + 1.0, 7.3)), f);
}
// abstract seal-glyph strokes in a 0.26 x 0.26 cell: 3 horizontal + 3 vertical bars, one diagonal
// bits: 0..2 horizontal rows, 3..5 vertical columns, 6 diagonal
float glyph(vec2 p, float bits) {
	float sd = 100.0;
	sd = min(sd, mix(100.0, max(abs(p.y - 0.04) - 0.011, abs(p.x - 0.12) - 0.10), mod(floor(bits / 1.0), 2.0)));
	sd = min(sd, mix(100.0, max(abs(p.y - 0.12) - 0.011, abs(p.x - 0.12) - 0.10), mod(floor(bits / 2.0), 2.0)));
	sd = min(sd, mix(100.0, max(abs(p.y - 0.20) - 0.011, abs(p.x - 0.12) - 0.10), mod(floor(bits / 4.0), 2.0)));
	sd = min(sd, mix(100.0, max(abs(p.x - 0.05) - 0.011, abs(p.y - 0.13) - 0.11), mod(floor(bits / 8.0), 2.0)));
	sd = min(sd, mix(100.0, max(abs(p.x - 0.13) - 0.011, abs(p.y - 0.13) - 0.11), mod(floor(bits / 16.0), 2.0)));
	sd = min(sd, mix(100.0, max(abs(p.x - 0.21) - 0.011, abs(p.y - 0.13) - 0.11), mod(floor(bits / 32.0), 2.0)));
	sd = min(sd, mix(100.0, abs((p.x - p.y) * 0.7071) - 0.010, mod(floor(bits / 64.0), 2.0)));
	return sd;
}
// one tile of the trim sheet, wrapped by hand; gradients from the unwrapped coordinate keep
// the mip level right at the wrap
vec4 tile(sampler2D t, vec2 u, float id) {
	vec2 g = fract(u) * vec2(0.49, 0.98) + vec2(0.005 + id * 0.5, 0.01);
	return textureGrad(t, g, dFdx(u) * vec2(0.5, 1.0), dFdy(u) * vec2(0.5, 1.0));
}
// two sizes mixed by noise so the tiling disappears
vec4 one(sampler2D t, vec2 u) {
	float id = step(0.5, rust);
	vec4 a = tile(t, u, id);
	vec4 b = tile(t, mat2(vec2(0.8, -0.6), vec2(0.6, 0.8)) * u * 0.37 + 3.7, id);
	return mix(a, b, smoothstep(0.35, 0.65, vnoise(u * 0.31)));
}

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	np = NODE_POSITION_WORLD.xz;
	rust = COLOR.r;
}

void fragment() {
	vec3 n = normalize(wn);
	vec3 w = pow(abs(n), vec3(5.0));
	w /= w.x + w.y + w.z;
	vec3 p = wp / mix(metres, rust_metres, step(0.5, rust));
	vec3 col = one(albedo_tex, p.zy).rgb * w.x + one(albedo_tex, p.xz).rgb * w.y + one(albedo_tex, p.xy).rgb * w.z;
	vec3 arm = one(arm_tex, p.zy).rgb * w.x + one(arm_tex, p.xz).rgb * w.y + one(arm_tex, p.xy).rgb * w.z;
	// whiteout-blended triplanar normal
	vec3 tx = one(normal_tex, p.zy).xyz * 2.0 - 1.0;
	vec3 ty = one(normal_tex, p.xz).xyz * 2.0 - 1.0;
	vec3 tz = one(normal_tex, p.xy).xyz * 2.0 - 1.0;
	tx.xy *= bump; ty.xy *= bump; tz.xy *= bump;
	tx = vec3(tx.xy + n.zy, abs(tx.z) * n.x);
	ty = vec3(ty.xy + n.xz, abs(ty.z) * n.y);
	tz = vec3(tz.xy + n.xy, abs(tz.z) * n.z);
	vec3 nw = normalize(tx.zyx * w.x + ty.xzy * w.y + tz.xyz * w.z);

	float h = wp.y - base_y;
	float big = vnoise(wp.xz * 0.35 + wp.y * 0.2);
	float fine = vnoise(wp.xz * 2.3 + wp.y * 1.7);
	// grime rising from the ground, ragged
	float grime = (1.0 - smoothstep(0.0, 0.5 + 0.7 * big, h)) * 0.38;
	// rain streaks running down from the top edge
	float lane = vnoise(vec2((wp.x + wp.z) * 3.1, 0.0)) * vnoise(vec2((wp.x - wp.z) * 0.9, wp.y * 0.25));
	float streak = smoothstep(0.35, 0.8, lane) * smoothstep(top_y - 2.5, top_y - 0.1, wp.y) * (1.0 - w.y) * 0.30;
	// dust on faces that look up, a drift blended in at the foot
	float up = smoothstep(0.55, 0.9, n.y) * (0.55 + 0.45 * fine);
	float drift = (1.0 - smoothstep(0.05, 0.45 + 0.35 * big, h)) * (0.6 + 0.4 * fine);
	float dust = clamp(max(up * 0.85, drift), 0.0, 1.0) * (1.0 - 0.8 * step(0.5, rust));

	// ---- lore layer setup: wall plane, seeds from the node's world position ----
	vec2 sp = np + vec2(0.37, 0.71);
	float s0 = hash(sp * 0.731);
	float s1 = hash(sp * 1.137 + 5.3);
	float s2 = hash(sp * 0.457 + 9.1);
	float s3 = hash(sp * 2.31 + 1.7);
	float s4 = hash(sp * 1.93 + 3.9);
	float s5 = hash(sp * 0.823 + 7.3);
	float s6 = hash(sp * 3.11 + 4.1);
	float s7 = hash(sp * 1.61 + 8.7);
	float height = max(top_y - base_y, 0.01);
	float trim = step(0.5, rust);
	float xface = step(abs(n.z), abs(n.x));
	vec2 uv = mix(vec2(wp.x, wp.y), vec2(wp.z, wp.y), xface);
	float center_u = mix(np.x, np.y, xface);
	float vert = 1.0 - step(0.5, abs(n.y));
	// shared domain warp (one octave) reused by moss crusts, patches and soot
	bool lore_warp = moss_strength > 0.0 || lightning_scorch > 0.0 || rain_wetness > 0.0 || trim > 0.5;
	vec2 wuv = uv;
	float patchy = 0.5;
	if (lore_warp) {
		vec2 warp = vec2(vnoise(uv * 0.85 + s4 * 11.0), vnoise(uv * 0.85 + vec2(17.3, 5.9) + s5 * 7.0)) - 0.5;
		wuv = uv + warp * 0.5;
		patchy = vnoise(wuv * 1.9 + s4 * 7.0);
	}

	// ---- moon-moss and lichen: 3 seeded crust blobs per ruin + damp streaks below ----
	float moss = 0.0;
	vec2 bgrad = vec2(0.0);
	float damp = 0.0;
	if (moss_strength > 0.0) {
		if (vert > 0.5) {
			for (int i = 0; i < 3; i++) {
				float fi = float(i);
				float au = center_u + (hash(sp * 0.37 + fi * 3.13 + 1.7) - 0.5) * 4.4;
				float av = base_y + 0.6 + hash(sp * 0.53 + fi * 5.71 + 4.3) * max(height - 1.0, 0.3);
				float rad = 0.35 + 0.45 * hash(sp * 0.71 + fi * 7.19 + 2.9);
				vec2 d = wuv - vec2(au, av);
				float dist = length(d * vec2(1.0, 0.8));
				float blob = 1.0 - smoothstep(rad * 0.35, rad, dist);
				if (blob > moss) {
					moss = blob;
					bgrad = d / max(dist, 0.001) * blob;
				}
				// damp dark streak running down the wall below the crust (0.6-2 m)
				float rag = n1(uv.x * 7.0 + fi * 11.0);
				float dxb = abs(wuv.x - au);
				float colm = 1.0 - smoothstep(0.05, 0.17, dxb + (rag - 0.5) * 0.11);
				float below = av - uv.y;
				float blen = 0.6 + 1.4 * hash(sp * 0.29 + fi * 4.37 + 6.1);
				float bl = colm * (1.0 - smoothstep(0.0, blen, below)) * step(0.0, below) * (0.4 + 0.6 * rag);
				damp = max(damp, bl);
			}
			float edge_n = 0.65 + 0.35 * patchy;
			moss *= edge_n;
			bgrad *= edge_n;
		}
		// moss on top faces (patchy), and low down near the foot
		moss = max(moss, smoothstep(0.44, 0.66, patchy) * smoothstep(0.3, 0.7, n.y));
		moss = max(moss, (1.0 - smoothstep(0.05, 0.85, h + (patchy - 0.5) * 0.7)) * smoothstep(0.28, 0.55, patchy) * (0.65 + 0.35 * vert));
		moss *= 1.0 - trim;
	}

	// pale stain running down from the broken top where the old dowels sit
	float stain = 0.0;
	if (moss_strength > 0.0) {
		float toplane = n1(uv.x * 3.6 + s6 * 13.0) * (0.6 + 0.4 * patchy);
		stain = smoothstep(0.42, 0.62, toplane) * smoothstep(top_y - 2.4, top_y - 0.15, wp.y) * vert * (1.0 - trim) * moss_strength;
	}

	// ---- tribulation-lightning scorch: branching black burn scars, some upper faces ----
	float scorch = 0.0;
	if (lightning_scorch > 0.0) {
		scorch = step(0.5, s1) * clamp(max(smoothstep(0.55, 0.9, clamp((wp.y - base_y) / height, 0.0, 1.0)) * smoothstep(1.8, 3.0, height), smoothstep(0.35, 0.75, n.y) * 0.7), 0.0, 1.0) * lightning_scorch;
		scorch *= 1.0 - trim;
	}

	// ---- carved relief band with abstract seal glyphs and faded vermilion (~60%) ----
	float carve = 0.0;
	float verm = 0.0;
	if (relief_strength > 0.0) {
		float face_m = mix(step(abs(n.x), abs(n.z)), step(abs(n.z), abs(n.x)), step(0.5, s5));
		if (step(0.4, s0) * vert * face_m * (1.0 - trim) > 0.5) {
			float mark_u = center_u + (hash(sp * 1.13 + 2.2) - 0.5) * 2.4;
			float mark_v = base_y + 1.15 + 0.3 * hash(sp * 0.61 + 4.4);
			vec2 ml = uv - vec2(mark_u, mark_v);
			float frame = max(abs(ml.x) - 0.60, abs(ml.y - 0.28) - 0.28);
			float inner = 1.0 - smoothstep(0.0, 0.015, frame);
			float border = 1.0 - smoothstep(0.028, 0.042, abs(frame + 0.075));
			vec2 gp = ml - vec2(-0.52, 0.15);
			float cell = floor(gp.x / 0.26);
			vec2 cp = vec2(gp.x - cell * 0.26, gp.y);
			float in_g = inner * step(0.0, gp.x) * step(gp.x, 1.04) * step(0.0, gp.y) * step(gp.y, 0.26);
			float mask = 1.0 + floor(hash(vec2(cell + s6 * 17.0, s4 * 13.0)) * 126.0);
			float strokes = (1.0 - smoothstep(0.0, 0.014, glyph(cp, mask))) * in_g;
			carve = clamp((border + strokes) * inner, 0.0, 1.0);
			float chip = hash(floor(uv * 31.0) + s6) * 0.6 + 0.4 * hash(floor(uv * 67.0) + s4);
			float keep = smoothstep(0.36, 0.52, chip);
			verm = carve * keep * 0.62 * relief_strength * (0.75 + 0.25 * patchy);
		}
	}

	// ---- dormant spirit-formation: circles and arcs inlaid on ~25% ----
	float form = 0.0;
	float form_phase = 0.0;
	if (formation_emission > 0.0) {
		float face_f = mix(step(abs(n.x), abs(n.z)), step(abs(n.z), abs(n.x)), step(0.5, s7));
		if (step(0.75, s2) * vert * face_f * (1.0 - trim) > 0.5) {
			float fc_u = center_u + (hash(sp * 0.91 + 6.6) - 0.5) * 2.0;
			float fc_v = base_y + 1.0 + 0.5 * hash(sp * 0.47 + 8.8);
			vec2 p2 = uv - vec2(fc_u, fc_v);
			float R = 0.45 + 0.22 * hash(sp * 1.31 + 5.5);
			float r = length(p2);
			float a = atan(p2.y, p2.x);
			float lw = 0.016;
			float lines = 1.0 - smoothstep(lw, lw + 0.007, abs(r - R));
			lines = max(lines, 1.0 - smoothstep(lw, lw + 0.007, abs(r - R * 0.52)));
			float arc = (1.0 - smoothstep(lw * 0.8, lw * 0.8 + 0.007, abs(r - R * 0.78))) * smoothstep(0.05, 0.25, cos(a * 4.0 + hash(sp * 2.1 + 3.3) * 6.28));
			lines = max(lines, arc);
			for (int i = 0; i < 3; i++) {
				float ang = (float(i) + hash(sp * 3.7 + float(i) * 1.9)) * 2.0943951;
				vec2 off = vec2(cos(ang), sin(ang)) * (R * 1.28);
				lines = max(lines, 1.0 - smoothstep(lw * 0.8, lw * 0.8 + 0.007, abs(length(p2 - off) - 0.085)));
			}
			form = clamp(lines, 0.0, 1.0);
			form_phase = r * 3.5 + a * 1.5 + s4 * 6.28;
		}
	}

	// ---- base stone, relief paint, inlaid formation, then grime/rain/dust ----
	// stone reads as rock: metallic 0, the dark trim is aged dull bronze at most (no rust)
	col *= mix(tint * shade, vec3(0.22, 0.21, 0.18), trim) * mix(0.85, 1.12, big) * mix(vec3(1.0), vec3(1.16, 0.86, 0.70), warm);
	col *= 1.0 - 0.38 * carve;
	col = mix(col, vec3(0.48, 0.17, 0.10), verm);
	col = mix(col, vec3(0.085, 0.095, 0.11), form * 0.88);
	col *= 1.0 - grime - streak;
	col = mix(col, dust_color * mix(0.85, 1.05, fine), dust);
	float rough = mix(arm.g, 1.0, dust);
	float metal = 0.0;
	rough = mix(rough, 0.88, carve);
	rough = mix(rough, 0.36, form);
	metal = 0.12 * trim;
	metal = mix(metal, 0.0, form);

	// ---- moss crusts and damp streaks (over grime/dust so they read) ----
	if (moss_strength > 0.0) {
		vec3 moss_c = mix(vec3(0.12, 0.20, 0.085), vec3(0.34, 0.37, 0.19), patchy);
		moss_c = mix(moss_c, vec3(0.065, 0.11, 0.05), smoothstep(0.55, 0.95, moss));
		float mmask = clamp(moss * 0.9, 0.0, 1.0) * moss_strength;
		col = mix(col, moss_c, mmask);
		rough = mix(rough, 0.96, mmask);
		metal = mix(metal, 0.0, mmask);
		if (vert > 0.5 && mmask > 0.01) {
			vec3 tu = mix(vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0), xface);
			nw = normalize(nw + (tu * bgrad.x + vec3(0.0, 1.0, 0.0) * bgrad.y * 0.8) * 0.5 * mmask);
		}
		float dstreak = clamp(damp * 0.8, 0.0, 1.0) * moss_strength;
		col = mix(col, col * vec3(0.58, 0.63, 0.52), dstreak);
		rough = mix(rough, 0.45, dstreak * 0.6);
		col = mix(col, vec3(0.21, 0.15, 0.09), clamp(stain * 0.5, 0.0, 1.0));
	}

	// ---- dark trim (dowel / timber stain): dark stone or dull aged bronze, never rust ----
	if (trim > 0.5) {
		float tb = 0.5 + 0.5 * vnoise(wuv * 5.0 + s5 * 3.0);
		col = mix(col, mix(vec3(0.19, 0.18, 0.15), vec3(0.30, 0.27, 0.20), tb), 0.7);
		float pat = smoothstep(0.55, 0.75, 0.5 + 0.5 * vnoise(wuv * 2.6 + s6 * 4.0));
		col = mix(col, vec3(0.16, 0.20, 0.16), pat * 0.35);
		rough = mix(rough, 0.82, 0.8);
		metal = mix(metal, 0.12, 0.8);
	}

	// ---- tribulation-lightning burn scars ----
	if (scorch > 0.02) {
		float bolt_u = center_u + (s2 - 0.5) * 2.6;
		vec2 q = mix(vec2(wp.x - np.x, wp.z - np.y), vec2(uv.x - bolt_u, (top_y - 0.1) - uv.y), vert);
		float len_b = 1.3 + 0.9 * s6;
		float along = q.y / len_b;
		float inside_b = step(0.0, along) * (1.0 - step(1.0, along));
		float wob = (vnoise(vec2(q.y * 1.9 + s3 * 11.0, 3.3 + s4)) - 0.5) * 0.5 + 0.05 * sin(q.y * 28.0 + s5 * 6.28);
		float taper = mix(0.05, 0.012, clamp(along, 0.0, 1.0));
		float dmain = abs(q.x - wob);
		float scar = (1.0 - smoothstep(taper * 0.35, taper, dmain)) * inside_b;
		float halo = (1.0 - smoothstep(taper, taper + 0.16, dmain)) * inside_b;
		for (int i = 0; i < 2; i++) {
			float fi = float(i);
			float at = 0.22 + 0.36 * fi + 0.12 * hash(vec2(fi, s6 * 9.0));
			float side = mix(-1.0, 1.0, step(0.45, hash(vec2(fi + 2.0, s7 * 5.0))));
			float x0 = (vnoise(vec2(at * len_b * 1.9 + s3 * 11.0, 3.3 + s4)) - 0.5) * 0.5 + 0.05 * sin(at * len_b * 28.0 + s5 * 6.28);
			vec2 a = vec2(x0, at * len_b);
			vec2 b = a + vec2(side * (0.45 + 0.25 * fi), 0.35 + 0.25 * hash(vec2(fi + 5.0, s2 * 3.0)));
			vec2 pa = q - a, ba = b - a;
			float bh = clamp(dot(pa, ba) / max(dot(ba, ba), 0.0001), 0.0, 1.0);
			float jag = (vnoise(vec2(q.x * 6.0 + q.y * 9.0 + fi * 3.1, q.y * 4.0 - fi * 2.3)) - 0.5) * 0.07;
			float bd = max(length(pa - ba * bh) + jag, 0.0);
			float bw = mix(0.032, 0.008, bh);
			float bmask = step(a.y, q.y) * step(bh, 0.999);
			scar = max(scar, (1.0 - smoothstep(bw * 0.35, bw, bd)) * inside_b * bmask);
			halo = max(halo, (1.0 - smoothstep(bw, bw + 0.10, bd)) * inside_b * bmask);
		}
		float soot = 0.76 + 0.24 * (patchy + 0.5 * n1(uv.x * 9.0 + s3 * 5.0) - 0.5);
		col *= mix(1.0, 0.74 * soot, scorch);
		col *= 1.0 - 0.45 * halo * scorch * (1.0 - scar);
		col = mix(col, vec3(0.05, 0.045, 0.04), scar * scorch * 0.92);
		rough = mix(rough, 0.28 + 0.12 * clamp(patchy, 0.0, 1.0), scar * scorch);
		metal = mix(metal, 0.0, scar * scorch);
	}

	// ---- subtle rain wetness on upward faces ----
	float wet = 0.0;
	if (rain_wetness > 0.0) {
		wet = smoothstep(0.5, 0.9, n.y) * (0.45 + 0.55 * patchy) * rain_wetness;
		col *= 1.0 - 0.14 * wet;
		rough = mix(rough, 0.42, wet * 0.55);
	}
	// ---- weather rain: stone soaks dark and gets a slick puddle gloss on upward faces ----
	float soak = clamp(rain_wet, 0.0, 1.0);
	if (soak > 0.001) {
		float up = smoothstep(0.25, 0.85, n.y);
		float slick = soak * (0.55 + 0.45 * up);
		col *= 1.0 - 0.34 * slick;
		col = mix(col, col * vec3(0.92, 0.96, 1.0), slick * 0.5);
		rough = mix(rough, 0.14, slick * (0.55 + 0.35 * up));
	}

	// dormant formation glow: jade or azure, slow pulse, flicker detail steadies past ~40 m
	vec3 em_col = mix(vec3(0.16, 0.86, 0.72), vec3(0.14, 0.58, 0.86), hash(sp * 1.77 + 2.4));
	float cam_dist = length(VIEW);
	float far = smoothstep(28.0, 42.0, cam_dist);
	float pulse = 0.55 + 0.40 * sin(TIME * 0.85 - form_phase);
	float flick = mix(0.72 + 0.28 * hash(vec2(floor(TIME * 8.0), floor(form_phase * 2.5) + s5 * 9.0)), 1.0, far);
	EMISSION = em_col * form * step(0.5, s3) * formation_emission * (0.55 + 0.55 * pulse) * flick * 1.1;
	ALBEDO = clamp(col, vec3(0.03), vec3(0.85));
	ROUGHNESS = clamp(rough, 0.05, 1.0);
	METALLIC = clamp(metal, 0.0, 1.0);
	AO = arm.r;
	AO_LIGHT_AFFECT = 0.25;
	NORMAL = normalize((VIEW_MATRIX * vec4(mix(nw, n, dust * 0.7), 0.0)).xyz);
}
