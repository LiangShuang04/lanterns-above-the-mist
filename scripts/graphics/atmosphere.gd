class_name Atmosphere
## One call from world.gd replaces the old fixed sky (SkyLight): it grades the
## Environment (AgX, SSAO, SSIL, glow, colour LUT — the good parts of the old grade),
## adds the volumetric mountain mist, installs the sky (SkyDome when present, the
## procedural sky otherwise) and starts the DayNight and Weather nodes.

const SKY_DOME_PATH := "res://scripts/graphics/sky_dome.gd"
const USE_TAA := true
const USE_SDFGI := false  # default off: ~3 ms for little outdoor gain; ultra preset can turn it on

static func install(world: Node3D, env: Environment, sun: DirectionalLight3D) -> Node:
	grade(env)
	var vp := world.get_viewport()
	if vp != null and USE_TAA:
		vp.use_taa = true
	var dome: Variant = _load_sky_dome()
	var sky_mat: ShaderMaterial = null
	if dome != null:
		var mat: Variant = dome.install(env)
		if mat is ShaderMaterial:
			sky_mat = mat
	var proc_sky: ProceduralSkyMaterial = null
	if sky_mat == null:
		proc_sky = env.sky.sky_material as ProceduralSkyMaterial
	var dn := DayNight.new()
	dn.name = "DayNight"
	world.add_child(dn)
	var w := Weather.new()
	w.name = "Weather"
	world.add_child(w)
	dn._bind(world, env, sun, sky_mat, proc_sky, dome)
	w._bind(env, dn, world)
	dn.set_hour(dn.start_hour)
	return dn

static func _load_sky_dome() -> Variant:
	if ResourceLoader.exists(SKY_DOME_PATH):
		return load(SKY_DOME_PATH)
	return null

## The old grade (AgX, contact shade, sand bounce, glow for the sun, the teal/amber LUT)
## plus the volumetric mist and SDFGI. The exponential/height fog stays as a base but is
## lowered so it and the volumetric fog do not double up.
static func grade(env: Environment) -> void:
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = DayNight.AMBIENT_DAY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.35
	env.tonemap_agx_contrast = 1.20
	# contact shade and sand bounce on the walls: soft AO, stronger screen-space bounce
	# so day shadows keep detail instead of crushing to black
	env.ssao_enabled = true
	env.ssao_radius = 1.4
	env.ssao_intensity = 2.2
	env.ssao_power = 1.4
	env.ssao_detail = 0.6
	env.ssao_light_affect = 0.20
	env.ssil_enabled = true
	env.ssil_radius = 4.0
	env.ssil_intensity = 1.0
	# glow is for the sun only
	env.glow_enabled = true
	env.glow_hdr_threshold = 2.0
	env.glow_intensity = 0.22
	env.glow_bloom = 0.0
	# mountain haze: sharp to ~25 m, silhouettes to ~150 m, far ridges pale
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.78, 0.68, 0.55)
	env.fog_light_energy = 0.9
	env.fog_density = DayNight.EXP_FOG_DENSITY
	env.fog_aerial_perspective = 0.55
	env.fog_sky_affect = 0.35
	env.fog_sun_scatter = 0.15
	env.fog_height = 1.5
	env.fog_height_density = DayNight.HEIGHT_FOG_DENSITY
	# real colours are dull; teal in the shadows, amber in the light (gentle contrast
	# so shadow detail stays readable)
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.03
	env.adjustment_saturation = 0.78
	env.adjustment_color_correction = _grade_lut()
	# volumetric mist (Forward+ froxel fog): far ridges fade, the 25 m area stays crisp,
	# sun shafts when looking toward the sun (anisotropy 0.6)
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = DayNight.FOG_DENSITY
	env.volumetric_fog_albedo = DayNight.FOG_DAY_ALBEDO
	env.volumetric_fog_anisotropy = 0.6
	env.volumetric_fog_length = 64.0
	env.volumetric_fog_detail_spread = 2.0
	env.volumetric_fog_gi_inject = 0.5
	env.volumetric_fog_temporal_reprojection_enabled = true
	# SDFGI is switched on by GraphicsOptions for the ultra (and high) presets. Tuned for
	# daylight balance: no sky light injection, moderate bounce energy and a capped cascade
	# range so day/night stay as graded and the cost stays small.
	env.sdfgi_use_occlusion = true
	env.sdfgi_read_sky_light = true
	env.sdfgi_cascades = 4
	env.sdfgi_min_cell_size = 0.3
	env.sdfgi_cascade0_distance = 14.0
	env.sdfgi_max_distance = 180.0
	env.sdfgi_y_scale = Environment.SDFGI_Y_SCALE_75_PERCENT
	env.sdfgi_bounce_feedback = 0.5
	env.sdfgi_energy = 1.15
	env.sdfgi_normal_bias = 1.1
	env.sdfgi_probe_bias = 1.1
	RenderingServer.environment_set_sdfgi_ray_count(RenderingServer.ENV_SDFGI_RAY_COUNT_32)
	RenderingServer.environment_set_sdfgi_frames_to_converge(RenderingServer.ENV_SDFGI_CONVERGE_IN_10_FRAMES)
	RenderingServer.environment_set_sdfgi_frames_to_update_light(RenderingServer.ENV_SDFGI_UPDATE_LIGHT_IN_4_FRAMES)
	env.sdfgi_enabled = USE_SDFGI

static func _grade_lut() -> ImageTexture:
	var img := Image.create(256, 1, false, Image.FORMAT_RGB8)
	for i in 256:
		var v := i / 255.0
		var shadow := pow(1.0 - v, 2.0) * smoothstep(0.0, 0.25, v)
		var light := v * v
		img.set_pixel(i, 0, Color(clampf(v - 0.010 * shadow + 0.014 * light, 0, 1), clampf(v + 0.003 * shadow, 0, 1), clampf(v + 0.022 * shadow - 0.016 * light, 0, 1)))
	return ImageTexture.create_from_image(img)