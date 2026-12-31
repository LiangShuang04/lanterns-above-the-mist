shader_type sky;

// Original cultivation (xianxia) sky: clear jade-to-azure day with a warm pale-gold
// horizon and a sea of cloud, a luminous jade-gold spirit river with drifting motes,
// a large pale moon, subtle azure-gold spirit aurora at night, and a violet-black
// tribulation storm with distant branching lightning.

uniform vec3 sun_direction = vec3(0.0, 0.3, -1.0);
uniform vec3 sun_color : source_color = vec3(1.0, 0.88, 0.66);
uniform float sun_energy = 1.0;
uniform float night = 0.0;
uniform float twilight = 0.0;
uniform vec3 twilight_color : source_color = vec3(1.0, 0.60, 0.42);
uniform float storm = 0.0;
uniform float lightning = 0.0;
uniform float belt_glow = 1.0;
uniform float glare_strength = 1.0;
uniform float curtain_strength = 1.0;
uniform float belt_speed = 0.002;
uniform sampler2D cloud_noise : filter_linear_mipmap, repeat_enable;
uniform vec3 belt_axis = vec3(0.94, 0.34, 0.0);

float hash11(float x) {
	return fract(sin(x * 12.9898) * 43758.5453);
}

vec3 hash33(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}

float bolt_center(float y, float s) {
	return 0.026 * sin(y * 18.0 + s * 31.0) + 0.013 * sin(y * 43.0 + s * 13.0) + 0.045 * (y - 0.5);
}

void sky() {
	vec3 ev = normalize(EYEDIR);
	vec3 L = normalize(sun_direction);
	float h = ev.y;
	float mu = clamp(dot(ev, L), -1.0, 1.0);
	float sun_e = clamp(max(sun_energy, 0.0), 0.0, 1.4);
	float day = clamp(1.0 - night, 0.0, 1.0) * min(sun_e, 1.0);
	float st = smoothstep(0.0, 1.0, clamp(storm, 0.0, 1.0));
	float storm_vis = 1.0 - smoothstep(0.55, 0.95, storm);
	float sun_up = smoothstep(-0.035, 0.02, L.y);
	vec3 sun_tint = sun_color;
	float tw = clamp(twilight, 0.0, 1.0);

	// --- atmosphere: azure zenith melting into jade, warm pale-gold horizon ---
	vec3 day_zen = vec3(0.10, 0.30, 0.60);
	vec3 day_jade = vec3(0.26, 0.54, 0.52);
	vec3 day_hor = vec3(0.86, 0.77, 0.56);
	vec3 night_zen = vec3(0.018, 0.022, 0.034);
	vec3 night_hor = vec3(0.055, 0.064, 0.086);
	vec3 zen = mix(night_zen, day_zen, day);
	vec3 jade = mix(night_zen * 1.3, day_jade, day);
	vec3 hor = mix(night_hor, day_hor, day);
	float up = max(h, 0.0);
	float hz = exp(-up * 7.5);
	float jb = exp(-up * 2.2);
	vec3 col = mix(zen, jade, jb);
	col = mix(col, hor, hz);

	// --- twilight afterglow: warm violet zenith, pink-to-orange horizon ---
	float sun_side_tw = clamp(mu * 0.5 + 0.5, 0.0, 1.0);
	vec3 tw_hor = mix(vec3(0.86, 0.42, 0.52), twilight_color, pow(sun_side_tw, 1.6));
	if (tw > 0.0005) {
		col = mix(col, mix(vec3(0.10, 0.09, 0.19), vec3(0.22, 0.18, 0.28), jb), tw * 0.88);
		col = mix(col, tw_hor, hz * tw * 0.92);
		col += tw_hor * exp(-up * 9.0) * (0.28 + 0.55 * sun_side_tw) * tw * 0.55;
	}

	// gentle warm glow around the sun
	float mie_wide = pow(max(mu, 0.0), 5.0) * 0.22 + pow(max(mu, 0.0), 36.0) * 0.42;
	col += vec3(1.0, 0.86, 0.58) * mie_wide * day * (0.35 + 0.65 * hz);

	// soft gold twilight band low on the horizon
	float low_sun = exp(-L.y * L.y * 10.0);
	float band_h = exp(-up * 4.5);
	float band_az = pow(clamp(mu * 0.5 + 0.5, 0.0, 1.0), 2.0);
	col += vec3(0.98, 0.80, 0.46) * low_sun * band_h * (0.20 + 0.80 * band_az) * (1.0 - 0.95 * night) * sun_e;

	// --- ground below the horizon, misty mountain green ---
	float g = smoothstep(0.0, 0.32, -h);
	vec3 ground = mix(hor * 0.84, vec3(0.09, 0.13, 0.10) * (0.18 + 0.82 * day), g);
	ground = mix(ground, vec3(0.14, 0.15, 0.19), tw * 0.75);
	ground = mix(ground, vec3(0.20, 0.21, 0.23) * (0.55 + 0.45 * day), st * 0.75);
	col = mix(col, ground, 1.0 - smoothstep(-0.012, 0.008, h));

	// --- clouds: soft layered clouds + a sea of cloud hugging the horizon (3 lookups) ---
	float cover = 0.0;
	float cloud_lit_mix = 1.0;
	float swirl_n = 0.0;
	float cfade = 0.0;
	vec3 lit_cloud = vec3(0.0);
	float n1 = 0.0;
	float n3 = 0.0;
	if (h > 0.002) {
		vec2 p = ev.xz / (h + 0.11);
		// slow swirl for the tribulation storm
		float sa = TIME * 0.02 * storm;
		float cs = cos(sa);
		float sn = sin(sa);
		vec2 rp = vec2(p.x * cs - p.y * sn, p.x * sn + p.y * cs);
		vec2 q = mix(p, rp * 1.15, storm);
		vec2 wind = vec2(TIME * 0.0040, TIME * 0.0016);
		vec2 uv1 = q * vec2(0.040, 0.088) + wind + vec2(0.13, 0.31);
		vec2 uv2 = q * vec2(0.030, 0.128) - wind * 0.6 + vec2(0.37, 0.11);
		vec2 uv3 = q * vec2(0.016, 0.026) + wind * 0.4 + vec2(0.61, 0.27);
		n1 = texture(cloud_noise, uv1).r;
		float n2 = texture(cloud_noise, uv2).r;
		n3 = texture(cloud_noise, uv3).r;
		float layers = smoothstep(0.42, 0.72, n1 * 0.62 + n2 * 0.38);
		float wisps = smoothstep(0.50, 0.80, n2 * 0.5 + n3 * 0.5);
		// sea of cloud hugging the horizon: fluffy top edge from the low-freq noise
		float sea_top = 0.075 + 0.11 * n3;
		float sea = (1.0 - smoothstep(sea_top - 0.035, sea_top + 0.025, h)) * smoothstep(0.003, 0.022, h);
		sea *= 0.55 + 0.45 * smoothstep(0.25, 0.75, n1);
		float cov = clamp(max(layers * 0.78, wisps * 0.55), 0.0, 1.0);
		cov = max(cov, sea);
		// storm: heavy swirling overcast
		float storm_cov = 0.78 + 0.22 * smoothstep(0.2, 0.8, n3 * 0.6 + n1 * 0.4);
		cover = mix(cov, max(cov, storm_cov), st);
		cfade = smoothstep(0.002, 0.07, h) * (1.0 - 0.22 * smoothstep(0.2, 0.75, h));
		swirl_n = n1 * 0.6 + n2 * 0.4;
		float sun_side = clamp(mu * 0.5 + 0.5, 0.0, 1.0);
		vec3 day_shadow = vec3(0.44, 0.56, 0.62);
		vec3 day_lit = vec3(1.0, 0.91, 0.70) * 1.05;
		vec3 c_day = mix(day_shadow * (0.35 + 0.65 * smoothstep(0.1, 0.8, n2)), day_lit * mix(0.72, 1.0, sun_side), smoothstep(0.22, 0.86, sun_side));
		// sea of cloud catches pale gold near the horizon
		float sea_mix = sea * smoothstep(0.0, 0.06, h) * (1.0 - smoothstep(0.06, 0.14, h));
		c_day = mix(c_day, mix(vec3(0.86, 0.88, 0.84), vec3(1.0, 0.90, 0.68), sun_side), 0.35 * (1.0 - sun_side) + 0.25 * sea_mix);
		vec3 c_night = vec3(0.048, 0.054, 0.068) * (0.65 + 0.35 * sun_side);
		vec3 c_storm_dark = vec3(0.20, 0.21, 0.23) + vec3(0.10, 0.105, 0.115) * swirl_n;
		vec3 c_storm_lit = vec3(0.36, 0.37, 0.39) * (0.65 + 0.35 * swirl_n);
		vec3 c_storm = mix(c_storm_dark, c_storm_lit, smoothstep(0.35, 0.85, n1 * 0.5 + n2 * 0.5));
		lit_cloud = mix(c_day * (0.25 + 0.75 * day), c_night, night * 0.85);
		// twilight clouds catch orange near the sunset and pink-mauve further away
		vec3 c_tw = mix(vec3(0.34, 0.24, 0.32), vec3(1.0, 0.56, 0.40), pow(sun_side, 1.5));
		lit_cloud = mix(lit_cloud, c_tw, tw * 0.9);
		lit_cloud = mix(lit_cloud, c_storm * (0.55 + 0.45 * day), st);
		cloud_lit_mix = 1.0 - 0.25 * st;
		col = mix(col, lit_cloud, clamp(cover * cfade * cloud_lit_mix, 0.0, 1.0));
	}

	// --- stars (hash based, twinkling, hidden by day and storm) ---
	if (!AT_CUBEMAP_PASS) {
		float star_vis = night * (1.0 - smoothstep(0.15, 0.6, st)) * smoothstep(0.015, 0.14, h) * (1.0 - 0.9 * tw);
		if (star_vis > 0.001) {
			vec3 sp = ev * 190.0;
			vec3 cid = floor(sp);
			vec3 cf = fract(sp) - 0.5;
			vec3 r1 = hash33(cid);
			vec3 r2 = hash33(cid + 7.0);
			vec2 off = (r2.xy - 0.5) * 0.6;
			float d = length(cf.xy - off);
			float star = smoothstep(0.17, 0.0, d) * step(0.87, r1.x);
			float tw = 0.55 + 0.45 * sin(TIME * (2.0 + r1.y * 4.0) + r1.z * 40.0);
			vec3 scl = mix(vec3(0.76, 0.92, 0.94), vec3(1.0, 0.92, 0.76), r2.z);
			col += scl * star * tw * star_vis * (0.7 + r1.y * 1.3);
		}
	}

	// --- spirit river: soft slowly flowing jade-gold qi band arcing overhead ---
	vec3 n = normalize(belt_axis);
	vec3 u = normalize(cross(n, vec3(0.0, 0.0, 1.0)));
	vec3 v = cross(n, u);
	float bn = dot(ev, n);
	float bt_raw = atan(dot(ev, v), dot(ev, u));
	float bt = bt_raw + TIME * belt_speed;
	float qb = bn / 0.075;
	float band = exp(-qb * qb * 1.4);
	float soft = exp(-bn * bn / 0.040);
	float dn1 = texture(cloud_noise, vec2(bt / TAU * 2.0 + 0.11, 0.173)).r;
	float dn2 = 0.5 + 0.5 * sin(bt * 5.0 + dn1 * 6.0 + TIME * 0.25);
	float flow = smoothstep(0.28, 0.72, dn1 * 0.68 + dn2 * 0.32);
	float dens = mix(0.32, 1.0, flow);
	vec3 river_col = mix(vec3(0.30, 0.92, 0.70), vec3(1.0, 0.84, 0.46), smoothstep(0.28, 0.72, dn1 * 0.62 + dn2 * 0.38));
	float river_vis = mix(0.38, 1.0, night) * (0.40 + 0.60 * clamp(belt_glow, 0.0, 1.0)) * (1.0 - smoothstep(0.42, 0.95, st)) * (1.0 - 0.45 * tw);
	float river_amt = river_vis * (1.0 - 0.55 * cover);
	col += river_col * (band * dens * 0.62 + soft * 0.10 * dens) * river_amt;

	// drifting motes: soft round glows, slow drift, no shards
	if (!AT_CUBEMAP_PASS) {
		if (river_amt > 0.001 && band > 0.01) {
			float cells = floor(TAU / 0.032);
			vec2 mg = vec2(bt_raw / TAU * cells, bn / 0.055);
			vec2 mid = floor(mg);
			vec2 mf = fract(mg) - 0.5;
			vec3 r1 = hash33(vec3(mid, 5.0));
			vec3 r2 = hash33(vec3(mid, 29.0));
			float present = step(0.45, r1.x);
			vec2 off = (r2.xy - 0.5) * 0.55 + 0.14 * vec2(sin(TIME * 0.30 + r1.z * TAU), cos(TIME * 0.24 + r1.y * TAU));
			float d = length(mf - off);
			float rad = 0.10 + 0.10 * r1.z;
			float glow = exp(-d * d / (rad * rad)) * present;
			float tw = 0.62 + 0.38 * sin(TIME * (0.45 + r1.y * 0.9) + r1.z * TAU);
			vec3 mcol = mix(vec3(0.55, 1.0, 0.80), vec3(1.0, 0.90, 0.56), r2.z);
			col += mcol * glow * tw * band * river_amt * (0.5 + 0.7 * night) * 1.5;
		}
	}

	// --- moon: large pale disc with soft mottling and a thin faint halo ring ---
	vec3 mdir = normalize(vec3(0.42, 0.20, -0.88));
	float ma = clamp(dot(ev, mdir), -1.0, 1.0);
	float mang = atan(length(cross(ev, mdir)), ma);
	float disc_r = 0.046;
	float mvis = clamp(glare_strength, 0.0, 2.0) * storm_vis * mix(0.06, 1.0, night) * (1.0 - 0.85 * tw);
	if (mvis > 0.0005) {
		vec3 rel = ev - mdir * ma;
		vec3 mu_t = normalize(cross(mdir, vec3(0.0, 1.0, 0.0)) + vec3(0.00001, 0.0, 0.0));
		vec3 mv_t = cross(mdir, mu_t);
		vec2 muv = vec2(dot(rel, mu_t), dot(rel, mv_t)) / disc_r;
		float mott = 0.5 + 0.25 * sin(muv.x * 5.3 + muv.y * 3.1 + 1.3) + 0.25 * sin(muv.x * 9.7 - muv.y * 6.8 + 0.4);
		float mott2 = 0.5 + 0.5 * sin(muv.x * 17.0 + muv.y * 13.0 + 2.1);
		float limb = 1.0 - smoothstep(disc_r * 0.80, disc_r * 1.02, mang);
		float shade = 0.82 + 0.18 * smoothstep(0.25, 0.75, mott * 0.65 + mott2 * 0.35) - 0.14 * smoothstep(0.45, 0.85, mott2);
		vec3 moon_col = vec3(0.93, 0.95, 0.88) * shade;
		float halo_ring = exp(-pow((mang - disc_r * 1.42) / 0.009, 2.0)) * 0.12;
		float halo_soft = exp(-mang * 9.0) * 0.14;
		col += moon_col * limb * 1.9 * mvis;
		col += vec3(0.86, 0.92, 0.90) * (halo_ring + halo_soft) * mvis;
	}

	// --- spirit aurora: occasional azure/gold ribbons at night, subtle ---
	if (!AT_CUBEMAP_PASS) {
		float astr = clamp(curtain_strength, 0.0, 1.0);
		float avis = night * (0.24 + 0.76 * astr) * (1.0 - smoothstep(0.25, 0.7, st)) * (1.0 - tw);
		if (avis > 0.001 && h > 0.10) {
			vec2 hd = normalize(ev.xz + vec2(0.00001));
			float az = atan(hd.x, hd.y);
			float patch = texture(cloud_noise, vec2(az * 0.25 + TIME * 0.0025, 0.83 + h * 0.05)).r;
			float gate = smoothstep(0.50, 0.70, patch);
			if (gate > 0.001) {
				float fold = texture(cloud_noise, vec2(az * 1.6 + h * 0.35 + TIME * 0.0035, 0.31)).r;
				float ribbon = smoothstep(0.40, 0.78, fold);
				float vfade = smoothstep(0.10, 0.28, h) * (1.0 - smoothstep(0.55, 0.88, h));
				float slow = 0.60 + 0.40 * sin(TIME * 0.06 + az * 1.7);
				vec3 acol = mix(vec3(0.28, 0.70, 0.98), vec3(0.98, 0.82, 0.44), smoothstep(0.25, 0.80, fold + h * 0.25));
				col += acol * ribbon * gate * vfade * slow * avis * 0.18;
			}
		}
	}

	// --- gentle warm sun with faint halo (no ring) ---
	float ca = clamp(dot(ev, L), -1.0, 1.0);
	float ang = atan(length(cross(ev, L)), ca);
	float sun_disc_r = 0.010;
	float disc = 1.0 - smoothstep(sun_disc_r * 0.70, sun_disc_r * 1.20, ang);
	float storm_dim = mix(1.0, 0.06, smoothstep(0.25, 0.60, st));
	float sun_show = sun_up * storm_dim * clamp(sun_energy, 0.0, 2.2);
	vec3 disc_col = mix(sun_tint, vec3(1.0, 0.94, 0.80), 0.45);
	col += disc_col * 14.0 * disc * sun_show;
	float halo = exp(-ang * ang / 0.010) * 0.34 + exp(-ang * 13.0) * 0.16;
	col += vec3(1.0, 0.88, 0.62) * halo * sun_show;

	// --- tribulation storm: grey overcast deck (violet lightning flashes still read on it) ---
	vec3 tbase = mix(vec3(0.17, 0.18, 0.20), vec3(0.34, 0.35, 0.37), day);
	tbase *= 0.72 + 0.28 * smoothstep(-0.25, 0.35, h);
	col = mix(col, tbase, st * 0.82);

	// distant branching lightning: one soft flash every few seconds, never strobing;
	// weather drives the lightning uniform (0..1 flash envelope) and only lights it
	// for a tribulation storm
	float storm_flash = 0.0;
	if (st > 0.05) {
		storm_flash = clamp(lightning, 0.0, 1.0) * smoothstep(0.35, 0.85, st);
	}
	if (storm_flash > 0.0005) {
		col += vec3(0.48, 0.40, 0.74) * storm_flash * (0.10 + 0.30 * smoothstep(0.0, 0.8, h));
		if (!AT_CUBEMAP_PASS) {
			float evi = floor(TIME / 6.5);
			float seed = hash11(evi + 3.7);
			float az_c = (seed * 2.0 - 1.0) * 1.15;
			float laz = atan(ev.x, -ev.z);
			float y = (h - 0.16) / 0.46;
			if (y > 0.0 && y < 1.0) {
				float x = laz - (az_c + bolt_center(y, seed));
				float w = 0.0055 + 0.008 * y;
				float fade = smoothstep(0.0, 0.08, y) * (1.0 - smoothstep(0.72, 1.0, y));
				float bolt = exp(-(x * x) / (w * w)) * fade;
				float yb1 = 0.26 + 0.12 * seed;
				float t1 = y - yb1;
				if (t1 > 0.0 && t1 < 0.34) {
					float bx = az_c + bolt_center(yb1, seed) + 0.46 * t1 + 0.018 * sin(t1 * 58.0 + seed * 7.0);
					float dx = laz - bx;
					float bw = 0.004 + 0.007 * t1;
					bolt += exp(-(dx * dx) / (bw * bw)) * (1.0 - t1 / 0.34) * 0.65;
				}
				float yb2 = 0.42 + 0.14 * fract(seed * 7.3);
				float t2 = y - yb2;
				if (t2 > 0.0 && t2 < 0.28) {
					float bx = az_c + bolt_center(yb2, seed) - 0.40 * t2 - 0.016 * sin(t2 * 62.0 + seed * 11.0);
					float dx = laz - bx;
					float bw = 0.0035 + 0.006 * t2;
					bolt += exp(-(dx * dx) / (bw * bw)) * (1.0 - t2 / 0.28) * 0.5;
				}
				col += vec3(0.82, 0.78, 1.0) * bolt * storm_flash * st * 2.2;
			}
		}
	}

	COLOR = max(col, vec3(0.0));
}
