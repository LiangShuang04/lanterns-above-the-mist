// Rain sky: a heavy grey overcast lid with a hidden diffuse sun while it rains, and a
// much darker violet cloud deck with distant branching lightning for tribulation storms.
// Installed over the cultivation sky by RainFX only while rain > 0; the day/night values
// are synced from the normal sky material so the time of day still applies.
shader_type sky;

uniform vec3 sun_direction = vec3(0.0, 0.3, -1.0);
uniform vec3 sun_color : source_color = vec3(1.0, 0.90, 0.80);
uniform float sun_energy = 0.6;
uniform float night = 0.0;
uniform float rain = 1.0;
uniform float tribulation = 0.0;
uniform float lightning = 0.0;
uniform sampler2D cloud_noise : filter_linear_mipmap, repeat_enable;

float sky_hash(float x) {
	return fract(sin(x * 12.9898) * 43758.5453);
}

void sky() {
	vec3 ev = normalize(EYEDIR);
	vec3 L = normalize(sun_direction);
	float h = ev.y;
	float up = max(h, 0.0);
	float mu = clamp(dot(ev, L), -1.0, 1.0);
	float day = clamp(1.0 - night, 0.0, 1.0);
	float sun_e = clamp(sun_energy, 0.0, 1.0);
	float r = clamp(rain, 0.0, 1.0);
	float tb = clamp(tribulation, 0.0, 1.0);

	// clear-ish base, only visible while the rain amount is low
	vec3 clear_zen = mix(vec3(0.010, 0.020, 0.044), vec3(0.10, 0.30, 0.60), day);
	vec3 clear_hor = mix(vec3(0.030, 0.060, 0.088), vec3(0.86, 0.77, 0.56), day);
	vec3 col = mix(clear_zen, clear_hor, exp(-up * 6.0));
	col += vec3(1.0, 0.86, 0.58) * pow(max(mu, 0.0), 36.0) * 0.35 * day;

	// thick overcast cloud lid (two noise lookups)
	if (h > 0.001) {
		vec2 p = ev.xz / (h + 0.14);
		vec2 wind = vec2(TIME * 0.010, TIME * 0.004);
		float n1 = texture(cloud_noise, p * vec2(0.030, 0.070) + wind + vec2(0.13, 0.31)).r;
		float n2 = texture(cloud_noise, p * vec2(0.055, 0.110) - wind * 0.5 + vec2(0.57, 0.11)).r;
		float n = n1 * 0.62 + n2 * 0.38;
		vec3 over_top = mix(vec3(0.070, 0.082, 0.105), vec3(0.40, 0.45, 0.52), day);
		vec3 over_mid = mix(vec3(0.092, 0.108, 0.135), vec3(0.56, 0.61, 0.66), day);
		vec3 over_hor = mix(vec3(0.105, 0.122, 0.150), vec3(0.66, 0.69, 0.72), day);
		vec3 grey = mix(over_mid, over_top, smoothstep(0.0, 0.55, h));
		grey = mix(grey, over_hor, exp(-up * 5.0));
		grey *= 0.78 + 0.36 * n;
		// dim diffuse sun glow leaking through the cloud lid
		grey += vec3(0.80, 0.80, 0.78) * pow(max(mu, 0.0), 8.0) * 0.14 * day * sun_e;
		grey += vec3(0.92, 0.90, 0.86) * pow(max(mu, 0.0), 60.0) * 0.22 * day * sun_e;
		// tribulation: near-black violet cloud deck
		vec3 viol_top = vec3(0.010, 0.007, 0.022) + vec3(0.022, 0.015, 0.045) * n;
		vec3 viol_hor = vec3(0.020, 0.013, 0.042) + vec3(0.040, 0.026, 0.080) * n;
		vec3 viol = mix(viol_top, viol_hor, exp(-up * 5.0));
		vec3 cloud = mix(grey, viol, tb);
		float cover = clamp(0.62 + 0.38 * smoothstep(0.15, 0.75, n), 0.0, 1.0);
		float cfade = smoothstep(0.001, 0.05, h);
		col = mix(col, cloud, clamp(cover * cfade * r, 0.0, 1.0));
	}

	// low horizon mist under the cloud deck
	vec3 mist_hor = mix(vec3(0.42, 0.46, 0.50), vec3(0.10, 0.075, 0.16), tb) * mix(0.22, 1.0, day);
	col = mix(col, mist_hor, exp(-up * 7.0) * r * 0.72);

	// below the horizon: dark wet ground haze
	float g = smoothstep(0.0, 0.28, -h);
	vec3 ground = mix(mist_hor * 0.75, mix(vec3(0.055, 0.065, 0.07), vec3(0.02, 0.014, 0.035), tb) * mix(0.25, 1.0, day), g);
	col = mix(col, ground, 1.0 - smoothstep(-0.012, 0.008, h));

	// sun disc barely shows through heavy rain
	float ca = clamp(dot(ev, L), -1.0, 1.0);
	float ang = atan(length(cross(ev, L)), ca);
	float disc = 1.0 - smoothstep(0.007, 0.012, ang);
	float sun_up = smoothstep(-0.035, 0.02, L.y);
	col += vec3(0.95, 0.90, 0.80) * disc * 0.55 * sun_up * day * sun_e * (1.0 - 0.85 * r);

	// tribulation lightning: violet flash and one distant branch
	float flash = clamp(lightning, 0.0, 1.0) * tb;
	if (flash > 0.001) {
		col += vec3(0.42, 0.34, 0.72) * flash * (0.06 + 0.20 * smoothstep(0.0, 0.8, up));
		if (!AT_CUBEMAP_PASS) {
			float evi = floor(TIME / 6.5);
			float seed = sky_hash(evi + 3.7);
			float az_c = (seed * 2.0 - 1.0) * 1.15;
			float laz = atan(ev.x, -ev.z);
			float y = (h - 0.14) / 0.5;
			if (y > 0.0 && y < 1.0) {
				float cx = az_c + 0.045 * (y - 0.5) + 0.022 * sin(y * 19.0 + seed * 31.0) + 0.010 * sin(y * 44.0 + seed * 13.0);
				float x = laz - cx;
				float w = 0.006 + 0.009 * y;
				float fade = smoothstep(0.0, 0.08, y) * (1.0 - smoothstep(0.70, 1.0, y));
				float bolt = exp(-(x * x) / (w * w)) * fade;
				float yb = 0.34 + 0.12 * seed;
				float t = y - yb;
				if (t > 0.0 && t < 0.3) {
					float bx = cx + 0.40 * t + 0.018 * sin(t * 55.0 + seed * 7.0);
					float dx = laz - bx;
					float bw = 0.004 + 0.007 * t;
					bolt += exp(-(dx * dx) / (bw * bw)) * (1.0 - t / 0.3) * 0.6;
				}
				col += vec3(0.82, 0.78, 1.0) * bolt * flash * 2.0;
			}
		}
	}

	COLOR = max(col, vec3(0.0));
}
