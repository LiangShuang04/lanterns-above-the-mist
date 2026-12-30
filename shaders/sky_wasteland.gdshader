shader_type sky;

// Original sci-fi wasteland sky: dusty atmosphere, odd rose-copper sun with a teal
// corona, a dead solar-mirror swarm belt with a cluster glare, ion curtains, stars,
// thin cirrus and an ochre dust storm.

uniform vec3 sun_direction = vec3(0.0, 0.3, -1.0);
uniform vec3 sun_color : source_color = vec3(1.0, 0.78, 0.66);
uniform float sun_energy = 1.0;
uniform float night = 0.0;
uniform float storm = 0.0;
uniform float belt_glow = 1.0;
uniform float glare_strength = 1.0;
uniform float curtain_strength = 1.0;
uniform float belt_speed = 0.002;
uniform sampler2D cloud_noise : filter_linear_mipmap, repeat_enable;
uniform vec3 belt_axis = vec3(0.34, 0.82, 0.46);

vec3 hash33(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}

float circ_dist(float a, float c) {
	return abs(fract((a - c) / TAU + 0.5) - 0.5) * TAU;
}

void sky() {
	vec3 ev = normalize(EYEDIR);
	vec3 L = normalize(sun_direction);
	float h = ev.y;
	float mu = clamp(dot(ev, L), -1.0, 1.0);
	float day = clamp(1.0 - night, 0.0, 1.0) * max(sun_energy, 0.0);
	float storm_vis = 1.0 - smoothstep(0.55, 0.95, storm);
	float sun_up = smoothstep(-0.035, 0.02, L.y);
	vec3 sun_tint = sun_color;

	// --- atmosphere gradient ---
	vec3 day_zen = vec3(0.18, 0.34, 0.44);
	vec3 day_hor = vec3(0.80, 0.62, 0.42);
	vec3 night_zen = vec3(0.010, 0.016, 0.038);
	vec3 night_hor = vec3(0.032, 0.050, 0.090);
	vec3 zen = mix(night_zen, day_zen, day);
	vec3 hor = mix(night_hor, day_hor, day);
	float up = max(h, 0.0);
	float hz = exp(-up * 8.0);
	vec3 col = mix(zen, hor, hz);

	// broad warm Mie glow around the sun
	float mie_wide = pow(max(mu, 0.0), 5.0) * 0.30 + pow(max(mu, 0.0), 40.0) * 0.50;
	col += vec3(1.0, 0.60, 0.42) * mie_wide * day * (0.35 + 0.65 * hz);

	// long rose-copper twilight band
	float low_sun = exp(-L.y * L.y * 10.0);
	float band_h = exp(-up * 4.5);
	float band_az = pow(clamp(mu * 0.5 + 0.5, 0.0, 1.0), 2.0);
	col += vec3(0.95, 0.44, 0.30) * low_sun * band_h * (0.25 + 0.75 * band_az) * (1.0 - 0.95 * night) * max(sun_energy, 0.0);

	// --- ground below the horizon, matching dusty fog ---
	float g = smoothstep(0.0, 0.32, -h);
	vec3 ground = mix(hor * 0.86, vec3(0.13, 0.105, 0.08) * (0.18 + 0.82 * day), g);
	ground = mix(ground, vec3(0.17, 0.135, 0.09) * (0.2 + 0.8 * day), storm * 0.6);
	col = mix(col, ground, 1.0 - smoothstep(-0.012, 0.008, h));

	// --- clouds: thin streaky cirrus + soft altocumulus patches (3 noise lookups) ---
	if (h > 0.005) {
		vec2 p = ev.xz / (h + 0.12);
		vec2 wind = vec2(TIME * 0.0045, TIME * 0.0018);
		vec2 uv1 = p * vec2(0.042, 0.105) + wind + vec2(0.13, 0.31);
		vec2 uv2 = p * vec2(0.031, 0.155) - wind * 0.6 + vec2(0.37, 0.11);
		vec2 uv3 = p * vec2(0.017, 0.028) + wind * 0.45 + vec2(0.61, 0.27);
		float n1 = texture(cloud_noise, uv1).r;
		float n2 = texture(cloud_noise, uv2).r;
		float n3 = texture(cloud_noise, uv3).r;
		float streaks = smoothstep(0.48, 0.70, n1 * 0.70 + n2 * 0.34);
		float patches = smoothstep(0.54, 0.78, n3) * (0.75 + 0.25 * n1);
		float cov = clamp(max(streaks * 0.80, patches * 0.70) + streaks * patches * 0.25, 0.0, 1.0);
		float cover = mix(cov, clamp(cov * 0.55 + 0.58, 0.0, 1.0), storm);
		float cfade = smoothstep(0.005, 0.10, h) * (1.0 - 0.25 * smoothstep(0.2, 0.75, h));
		float sun_side = clamp(mu * 0.5 + 0.5, 0.0, 1.0);
		vec3 rose_gold = sun_tint * vec3(1.0, 0.74, 0.52) * 1.15;
		vec3 grey_violet = vec3(0.42, 0.40, 0.55);
		vec3 lit = mix(grey_violet * (0.12 + 0.88 * day), rose_gold * (0.20 + 0.80 * day), smoothstep(0.28, 0.88, sun_side));
		lit = mix(lit, vec3(0.05, 0.065, 0.095), night * 0.8);
		lit = mix(lit, vec3(1.0, 0.48, 0.26), low_sun * 0.7 * (0.25 + 0.75 * day) * (0.4 + 0.6 * sun_side));
		lit = mix(lit, vec3(0.30, 0.235, 0.16) * (0.25 + 0.75 * day), storm * 0.85);
		col = mix(col, lit, clamp(cover * cfade * (0.72 - 0.25 * storm), 0.0, 1.0));
	}

	// --- stars (hash based, twinkling, hidden by day and storm) ---
	if (!AT_CUBEMAP_PASS) {
		float star_vis = night * (1.0 - smoothstep(0.15, 0.6, storm)) * smoothstep(0.015, 0.14, h);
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
			vec3 scl = mix(vec3(0.72, 0.84, 1.0), vec3(1.0, 0.9, 0.76), r2.z);
			col += scl * star * tw * star_vis * (0.7 + r1.y * 1.3);
		}
	}

	// --- the mirror belt: thin Gaussian core (~2.5 deg), clumpy along its length ---
	vec3 n = normalize(belt_axis);
	vec3 u = normalize(cross(n, vec3(0.0, 0.0, 1.0)));
	vec3 v = cross(n, u);
	float bn = dot(ev, n);
	float bt = atan(dot(ev, v), dot(ev, u)) + TIME * belt_speed;
	float q = bn / 0.0218;
	float band = exp(-q * q * 1.5);
	float gap = smoothstep(0.06, 0.30, circ_dist(bt, 0.70));
	gap *= smoothstep(0.02, 0.22, circ_dist(bt, 2.35));
	gap *= smoothstep(0.08, 0.36, circ_dist(bt, 3.90));
	gap *= smoothstep(0.00, 0.18, circ_dist(bt, 5.35));
	float cl_d = circ_dist(bt, 4.55);
	float cluster = exp(-cl_d * cl_d / 0.0484);
	float dn1 = texture(cloud_noise, vec2(bt / TAU * 2.0 + 0.11, 0.173)).r;
	float dn2 = texture(cloud_noise, vec2(bt / TAU * 5.0 + 0.37, 0.517)).r;
	float dens = mix(0.15, 1.0, smoothstep(0.28, 0.74, dn1 * 0.65 + dn2 * 0.35));
	vec3 belt_col = vec3(0.62, 0.90, 0.98);
	float belt_lit = mix(0.10, 0.30, night) + 0.12 * exp(-pow((L.y + 0.08) * 4.0, 2.0));
	float belt_amt = belt_glow * storm_vis;
	float smear = band * gap * dens * (1.0 + cluster * 2.0);
	col += belt_col * smear * belt_lit * belt_amt * 0.42;

	// sparkle grid: isotropic ~0.25 deg cells (1440 around, 0.0044 rad across)
	if (!AT_CUBEMAP_PASS) {
		if (belt_amt > 0.0005 && band > 0.0005) {
			vec2 bg = vec2(bt * 1440.0 / TAU, bn / 0.0044);
			vec2 cid = floor(bg);
			vec2 cf = fract(bg) - 0.5;
			vec3 r1 = hash33(vec3(cid, 3.0));
			vec3 r2 = hash33(vec3(cid, 19.0));
			float present = step(0.75 - cluster * 0.50, r1.x);
			vec2 off = (r2.xy - 0.5) * 0.6;
			float d = length(cf - off);
			float pt = smoothstep(0.35, 0.0, d) * present;
			float phase = r1.y * TAU;
			float tumble = 1.2 + r2.z * 5.0;
			float flash = pow(max(sin(TIME * tumble + phase), 0.0), 24.0);
			float gap_sp = mix(0.10, 1.0, gap);
			float spark = pt * (0.22 + 5.5 * flash) * band * gap_sp * dens * (1.0 + cluster * 2.0);
			float glint = mix(0.75, 1.0, night) * belt_amt;
			col += mix(belt_col, vec3(0.86, 0.94, 1.0), 0.5) * spark * glint;
		}
	}

	// --- the cluster glare (cold blue-white point with cross flare, ~20 s pulse) ---
	float cang = 4.55 - TIME * belt_speed;
	vec3 cdir = normalize(u * cos(cang) + v * sin(cang));
	vec3 rel = ev - cdir * dot(ev, cdir);
	float a = length(rel);
	float pulse = 0.72 + 0.28 * sin(TIME * TAU / 20.0);
	float gvis = glare_strength * belt_glow * storm_vis * (0.3 + 0.7 * night) * pulse;
	if (gvis > 0.0005) {
		float core = exp(-a * a / 0.00007);
		float halo = exp(-a * 13.0) * 0.18;
		vec3 gcol = vec3(0.72, 0.86, 1.0);
		if (AT_CUBEMAP_PASS) {
			col += gcol * (core * 10.0 + halo) * gvis;
		} else {
			vec3 gu = normalize(cross(cdir, vec3(0.0, 1.0, 0.0)));
			vec3 gv = cross(cdir, gu);
			float x = dot(rel, gu);
			float y = dot(rel, gv);
			float fl = 0.095;
			float fw = 0.0035;
			float cross_h = exp(-(y * y) / (fw * fw)) * exp(-abs(x) / fl);
			float cross_v = exp(-(x * x) / (fw * fw)) * exp(-abs(y) / fl);
			col += gcol * (core * 15.0 + halo + (cross_h + cross_v) * 1.15) * gvis;
		}
	}

	// --- ion curtains: soft aurora-like sheets hanging from the belt, magenta to teal ---
	if (!AT_CUBEMAP_PASS) {
		float cvis = curtain_strength * mix(0.05, 1.0, night) * (1.0 - smoothstep(0.3, 0.75, storm));
		float bottom_h = 0.139; // ~8 deg above the horizon
		if (cvis > 0.001 && h > bottom_h - 0.02) {
			vec2 hd = normalize(ev.xz + vec2(0.00001));
			float yb = -(n.x * hd.x + n.z * hd.y) / n.y;
			float below = yb - h;
			float k = smoothstep(0.0, 0.14, below) * smoothstep(bottom_h, bottom_h + 0.14, h) * step(0.0, yb);
			if (k > 0.001) {
				float az = atan(hd.x, hd.y);
				float low = texture(cloud_noise, vec2(az * 0.11 + TIME * 0.0008, 0.83)).r;
				float gate = smoothstep(0.55, 0.72, low);
				if (gate > 0.001) {
					float fold = texture(cloud_noise, vec2(az * 1.5 + h * 0.4 + TIME * 0.0022, 0.71 + low * 0.06)).r;
					float rays = texture(cloud_noise, vec2(az / TAU * 40.0, 0.51)).r;
					float ray = 0.7 + 0.3 * smoothstep(0.25, 0.75, rays);
					float ribbon = smoothstep(0.40, 0.78, fold);
					vec3 ccol = mix(vec3(0.85, 0.24, 0.72), vec3(0.16, 0.86, 0.78), smoothstep(0.25, 0.80, low + h * 0.25));
					col += ccol * ribbon * gate * ray * k * cvis * 0.25;
				}
			}
		}
	}

	// --- odd sun: hazy rose-copper disc, thin teal corona ring, rose-copper inner glow ---
	float ca = clamp(dot(ev, L), -1.0, 1.0);
	float ang = atan(length(cross(ev, L)), ca);
	float disc_r = 0.011;
	float disc = 1.0 - smoothstep(disc_r * 0.72, disc_r * 1.18, ang);
	float storm_dim = mix(1.0, 0.08, smoothstep(0.25, 0.60, storm));
	vec3 disc_col = mix(sun_tint, vec3(0.86, 0.84, 0.78), smoothstep(0.30, 0.60, storm));
	float sun_show = sun_up * storm_vis * sun_energy;
	col += disc_col * 26.0 * disc * storm_dim * sun_show;
	float ring = exp(-pow((ang - disc_r * 3.0) / 0.007, 2.0));
	col += vec3(0.20, 0.93, 0.84) * ring * 0.80 * sun_up * storm_vis * sun_energy * (1.0 - 0.7 * storm);
	float mie_near = pow(max(ca, 0.0), 24.0);
	col += vec3(1.0, 0.42, 0.30) * mie_near * 1.5 * storm_vis * sun_up * sun_energy;

	// --- dust storm: thick ochre-brown haze over everything ---
	vec3 haze = vec3(0.40, 0.30, 0.19) * (0.22 + 0.78 * day);
	haze *= 0.62 + 0.38 * smoothstep(-0.25, 0.35, h);
	float st = smoothstep(0.0, 1.0, storm);
	col = mix(col, haze, st * 0.94);

	COLOR = max(col, vec3(0.0));
}
