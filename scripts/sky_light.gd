class_name SkyLight
## One photographed sky lights and colours everything; the sun lamp is measured from the same
## photo so shadows, sky and haze agree (upgrades 1, 11, 14, 18, 81, 86, 87).

const SKY_PATH := "res://assets/polyhaven/hdri/wasteland_clouds_puresky_2k.hdr"

## to_yaw: where the sun shall stand, as a camera yaw (0 = looking down -Z, + turns left).
## Returns false if the sky photo is missing (fetch with tools/fetch_assets.py).
static func setup(env: Environment, sun: DirectionalLight3D, to_yaw: float) -> bool:
	if not ResourceLoader.exists(SKY_PATH):
		push_warning("Sky photo missing, run tools/fetch_assets.py; keeping the procedural sky")
		return false
	var tex: Texture2D = load(SKY_PATH)
	var img := tex.get_image()
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBF)
	img.resize(512, 256, Image.INTERPOLATE_BILINEAR)
	# Brightest pixel in the upper half is the sun; the mean says how bright the photo is.
	var best := -1.0
	var bx := 0
	var by := 0
	var sum := 0.0
	var count := 0
	for y in int(img.get_height() * 0.55):
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			var l := c.r + c.g + c.b
			sum += minf(l / 3.0, 4.0)
			count += 1
			if l > best:
				best = l
				bx = x
				by = y
	var sun_col := Color(0, 0, 0)
	for dy in range(-3, 4):
		for dx in range(-3, 4):
			sun_col += img.get_pixel(posmod(bx + dx, img.get_width()), clampi(by + dy, 0, img.get_height() - 1))
	var m := maxf(sun_col.r, maxf(sun_col.g, sun_col.b))
	sun_col = Color(sun_col.r / m, sun_col.g / m, sun_col.b / m)
	# Godot panorama: u = atan2(dir.x, -dir.z) / TAU (wrapped), v = acos(dir.y) / PI.
	var phi := (bx + 0.5) / img.get_width() * TAU
	var el := maxf(deg_to_rad(4.0), (0.5 - (by + 0.5) / img.get_height()) * PI)
	var dir0 := Vector3(sin(phi) * cos(el), sin(el), -cos(phi) * cos(el))
	# A camera at yaw t looks along (-sin t, 0, -cos t); turn the sky so the sun stands there.
	var want := Vector3(-sin(to_yaw), 0, -cos(to_yaw))
	var turn := atan2(dir0.x, dir0.z) - atan2(want.x, want.z)
	var dir := dir0.rotated(Vector3.UP, -turn)

	var mat := PanoramaSkyMaterial.new()
	mat.panorama = tex
	var k := 0.42 / maxf(0.02, sum / count)  # every sky photo brought to the same brightness
	mat.energy_multiplier = k
	env.sky.sky_material = mat
	env.sky_rotation = Vector3(0, -turn, 0)
	sun.look_at_from_position(Vector3.ZERO, -dir, Vector3.UP)
	sun.light_color = sun_col
	sun.set_meta("sun_dir", dir)
	sun.set_meta("sky_k", k)
	return true

## The camera and the air. Tuned with tools/shots.gd against the brightness rules.
static func grade(env: Environment) -> void:
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 0.55
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.35
	env.tonemap_agx_contrast = 1.45
	# contact shade (7) and sand bounce on the walls
	env.ssao_enabled = true
	env.ssao_radius = 1.4
	env.ssao_intensity = 2.8
	env.ssao_power = 1.6
	env.ssao_detail = 0.6
	env.ssao_light_affect = 0.25
	env.ssil_enabled = true
	env.ssil_radius = 4.0
	env.ssil_intensity = 0.8
	# glow is for the sun only (86)
	env.glow_enabled = true
	env.glow_hdr_threshold = 2.0
	env.glow_intensity = 0.25
	env.glow_bloom = 0.0
	# dusty haze: sharp to ~25 m, silhouettes to ~150 m, far ridges pale (14, 18)
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.78, 0.68, 0.55)
	env.fog_light_energy = 0.9
	env.fog_density = 0.0011
	env.fog_aerial_perspective = 0.55
	env.fog_sky_affect = 0.35
	env.fog_sun_scatter = 0.15
	env.fog_height = 1.5
	env.fog_height_density = 0.03
	# real colours are dull; teal in the shadows, amber in the light (87)
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 0.78
	env.adjustment_color_correction = _grade_lut()

static func _grade_lut() -> ImageTexture:
	var img := Image.create(256, 1, false, Image.FORMAT_RGB8)
	for i in 256:
		var v := i / 255.0
		var shadow := pow(1.0 - v, 2.0) * smoothstep(0.0, 0.25, v)
		var light := v * v
		img.set_pixel(i, 0, Color(clampf(v - 0.010 * shadow + 0.014 * light, 0, 1), clampf(v + 0.003 * shadow, 0, 1), clampf(v + 0.022 * shadow - 0.016 * light, 0, 1)))
	return ImageTexture.create_from_image(img)
