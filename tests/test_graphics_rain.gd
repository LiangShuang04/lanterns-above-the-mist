extends SceneTree
## Rain weather checks: deterministic weather states, wet ground/stone, puddles that fade,
## ground ripple rings, spirit-spring ripples, lightning only for tribulation storms, and
## preset scaling. Fixed delta timing: Weather._process is paused and tick(dt) is called
## by hand, so no check depends on wall-clock frame rate.

var failures := 0
var shots_dir := ""

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		shots_dir = args[0]
		DirAccess.make_dir_recursive_absolute(shots_dir)
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Rain test timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func _lum(c: Color) -> float:
	return c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722

func _step(weather: Node, seconds: float, dt := 0.1) -> void:
	var n := int(round(seconds / dt))
	for i in n:
		weather.tick(dt)

func _snap(label: String) -> void:
	if shots_dir == "":
		return
	await process_frame
	await process_frame
	var img := root.get_viewport().get_texture().get_image()
	if img != null:
		img.save_png("%s/%s.png" % [shots_dir, label])
		var sum := 0.0
		var n := 0
		for y in range(0, img.get_height(), 8):
			for x in range(0, img.get_width(), 8):
				sum += _lum(img.get_pixel(x, y))
				n += 1
		print("saved %s/%s.png (mean lum %.3f)" % [shots_dir, label, sum / maxf(1.0, float(n))])

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	if shots_dir != "":
		await frames(120)
	var terrain := main.get_node_or_null("Terrain") as Terrain3D
	var player := main.get_node_or_null("Player") as Node3D
	var dn: Node = main.get_node_or_null("DayNight")
	var weather: Node = main.get_node_or_null("Weather")
	check(terrain != null and player != null and weather != null, "main scene has terrain, player and Weather")
	if terrain == null or player == null or weather == null:
		_finish(main)
		return
	if dn != null:
		dn.paused = true
	weather.set_process(false)  # all timing below is fixed-step via tick(dt)

	var rain_node := weather.get_node_or_null("Rain") as GPUParticles3D
	var fx: Node = weather.get_node_or_null("RainFX")
	var ripples: GPUParticles3D = fx.get_node_or_null("Ripples") as GPUParticles3D if fx != null else null
	var puddles: MultiMeshInstance3D = fx.get_node_or_null("Puddles") as MultiMeshInstance3D if fx != null else null
	var light: DirectionalLight3D = fx.get_node_or_null("LightningLight") as DirectionalLight3D if fx != null else null
	check(rain_node != null and fx != null and ripples != null and puddles != null and light != null, "Rain particles, RainFX ripples, puddles and LightningLight exist")
	if rain_node == null or fx == null or ripples == null or puddles == null or light == null:
		_finish(main)
		return
	check(puddles.multimesh != null and puddles.multimesh.instance_count >= 8, "seeded puddles are built (%d)" % (puddles.multimesh.instance_count if puddles.multimesh != null else 0))

	# --- deterministic clear state starts dry and costs nothing
	weather.force_state("clear")
	_step(weather, 30.0)
	check(weather.storm == 0.0 and weather.rain == 0.0 and weather.wetness == 0.0, "force_state('clear') stays dry after 30 s (storm %.2f rain %.2f wet %.2f)" % [weather.storm, weather.rain, weather.wetness])
	check(weather.weather_state() == "clear" and not weather.is_raining(), "weather_state() is clear")
	check(not rain_node.emitting and not ripples.emitting, "rain and ripple emitters are off when dry")
	check(not puddles.visible and not light.visible and light.light_energy == 0.0, "puddles and lightning are off when dry")

	# capture the terrain texture layer's dry look (darkening + gloss are uniform per layer)
	var tex_asset: Terrain3DTextureAsset = terrain.assets.get_texture_asset(0) if terrain.assets.get_texture_count() > 0 else null
	var base_albedo := tex_asset.albedo_color if tex_asset != null else Color(1, 1, 1)
	var base_rough_off := tex_asset.roughness if tex_asset != null else 0.0
	check(tex_asset != null, "terrain texture layer available for wet ground check")
	var ruin_mat: ShaderMaterial = _first_ruin_material(main)
	check(ruin_mat != null, "ruin material found for wet stone check")
	var spring_mat: ShaderMaterial = _spring_material(main)
	check(spring_mat != null, "spring water material found for rain rings check")
	var sky_mat: ShaderMaterial = main.get_node("WorldEnvironment").environment.sky.sky_material as ShaderMaterial

	# --- occasional mountain rain schedule starts on its own, without a mist surge
	weather.resume_schedule()
	# fast-forward in fixed 5 s ticks; first rain is due between 200 and 320 s
	var started_at := -1.0
	var sim_t := 0.0
	var storm_during := 0.0
	for i in 80:
		weather.tick(5.0)
		sim_t += 5.0
		storm_during = maxf(storm_during, weather.storm)
		if weather.is_raining():
			started_at = sim_t
			break
	weather.tick(30.0)
	check(started_at >= 190.0 and started_at <= 340.0, "occasional rain begins on its own after a dry spell (at %.0f s)" % started_at)
	check(storm_during < 0.05 and weather.weather_state() == "rain", "the mountain shower runs without a mist surge (storm %.2f, state %s)" % [storm_during, weather.weather_state()])
	weather.force_state("clear")

	# --- forced rain: rain falls around the camera, wets the ground and stone
	weather.force_state("rain")
	check(weather.weather_state() == "rain" and weather.storm == 0.0 and weather.rain == 1.0, "force_state('rain'): rain 1.0 without storm")
	weather.tick(0.1)
	check(rain_node.emitting and ripples.emitting, "rain and ground ripple rings emit while raining")
	check(ripples.amount_ratio > 0.9 and rain_node.amount_ratio > 0.9, "particle emitters run at full ratio in full rain")
	var cam := root.get_viewport().get_camera_3d()
	if cam != null:
		var dpos := rain_node.global_position - cam.global_position
		check(Vector2(dpos.x, dpos.z).length() < 1.0 and dpos.y > 4.0, "rain box follows the camera (offset %s)" % str(dpos.round()))
	var rpos := ripples.global_position - player.global_position
	check(Vector2(rpos.x, rpos.z).length() < 20.0, "ripple emitter follows the player/camera area")
	# wetness rises deterministically: after 1 s from dry it is ~0.1
	weather.force_state("clear")  # clears rain only; first make sure wetness is zero
	_step(weather, 60.0, 0.5)
	check(weather.wetness == 0.0, "wetness is dry before the rain test (%.3f)" % weather.wetness)
	weather.force_state("rain")
	weather.tick(1.0)
	check(absf(weather.wetness - 0.1) < 0.01, "wetness rises at 0.1/s in steady rain (%.3f after 1 s)" % weather.wetness)
	_step(weather, 10.0)
	check(weather.wetness >= 0.99, "ground is soaked after 10 s of rain (%.3f)" % weather.wetness)
	var wet_albedo := tex_asset.albedo_color if tex_asset != null else Color(1, 1, 1)
	var wet_rough_off := tex_asset.roughness if tex_asset != null else 0.0
	check(_lum(wet_albedo) < _lum(base_albedo) * 0.85, "ground darkens when wet (layer albedo lum %.2f -> %.2f)" % [_lum(base_albedo), _lum(wet_albedo)])
	check(wet_rough_off < base_rough_off - 0.25, "wet ground turns glossy: terrain layer roughness drops (%.2f -> %.2f)" % [base_rough_off, wet_rough_off])
	if ruin_mat != null:
		var rw: Variant = ruin_mat.get_shader_parameter("rain_wet")
		check(rw != null and float(rw) > 0.8, "ruin stone is wet (rain_wet %s)" % str(rw))
	check(puddles.visible, "puddles appear when the ground is wet")
	var pmat := puddles.multimesh.mesh.material as ShaderMaterial
	check(pmat != null and pmat.shader != null and float(pmat.get_shader_parameter("wet")) > 0.8, "puddle gloss shader is wet")
	check(pmat != null and float(pmat.get_shader_parameter("rain")) > 0.8, "puddle surface carries rain drop rings")
	if spring_mat != null:
		var sr: Variant = spring_mat.get_shader_parameter("rain")
		check(sr != null and float(sr) > 0.8, "spirit spring gets rain ripples (rain %s)" % str(sr))
	var ripple_mat := ripples.draw_pass_1.material as ShaderMaterial
	check(ripple_mat != null and float(ripple_mat.get_shader_parameter("rain")) > 0.8, "ripple ring shader is lit")
	# plain rain has no lightning
	check(not light.visible and light.light_energy == 0.0 and float(weather.get("_fx").get("lightning")) == 0.0, "ordinary rain does not flash lightning")
	if sky_mat != null:
		var sl: Variant = sky_mat.get_shader_parameter("lightning")
		check(sl == null or float(sl) <= 0.001, "sky lightning stays off in ordinary rain")
	weather.set_process(false)
	weather.tick(0.0)
	for i in 25:
		await process_frame
	await _snap("rain_wet")

	# --- presets: low uses fewer rain and ripple particles
	var go := main.get_node_or_null("GraphicsOptions")
	if go != null:
		var full_rain := rain_node.amount
		var full_rip := ripples.amount
		go.apply_preset("low", {})
		await frames(2)
		check(rain_node.amount < full_rain and ripples.amount < full_rip, "low preset reduces rain (%d -> %d) and ripple (%d -> %d) particles" % [full_rain, rain_node.amount, full_rip, ripples.amount])
		go.apply_preset("ultra", {})
		await frames(2)
		weather.set_process(false)

	# --- the wetness fades after the rain, and the ground returns to dry
	var wet_before: float = weather.wetness
	weather.force_state("clear")
	weather.tick(1.0)
	check(weather.wetness < wet_before and weather.wetness > 0.0, "wetness starts fading after the rain (%.3f -> %.3f after 1 s)" % [wet_before, weather.wetness])
	check(not rain_node.emitting and not ripples.emitting, "rain and ripples stop when cleared")
	_step(weather, 10.0, 0.5)
	check(weather.wetness > 0.5 and puddles.visible, "puddles linger while the ground dries (%.3f)" % weather.wetness)
	_step(weather, 40.0, 0.5)
	check(weather.wetness == 0.0, "ground dries out after the rain (%.3f)" % weather.wetness)
	check(not puddles.visible and not light.visible, "puddles hide and lightning is off when dry")
	var dry_albedo := tex_asset.albedo_color if tex_asset != null else Color(1, 1, 1)
	var dry_rough_off := tex_asset.roughness if tex_asset != null else 0.0
	check(absf(_lum(dry_albedo) - _lum(base_albedo)) < 0.01 and absf(dry_rough_off - base_rough_off) < 0.02, "terrain layer returns to its dry look (lum %.2f vs %.2f, rough %.2f vs %.2f)" % [_lum(dry_albedo), _lum(base_albedo), dry_rough_off, base_rough_off])
	if ruin_mat != null:
		var rw0: Variant = ruin_mat.get_shader_parameter("rain_wet")
		check(rw0 == null or float(rw0) <= 0.02, "stone dries again (rain_wet %s)" % str(rw0))
	if spring_mat != null:
		var sr0: Variant = spring_mat.get_shader_parameter("rain")
		check(sr0 == null or float(sr0) <= 0.02, "spring rain rings stop when dry")
	await _snap("clear_dry")

	# --- lightning flashes softly only during a tribulation storm, never strobing
	weather.force_state("tribulation")
	check(weather.weather_state() == "tribulation" and weather.storm == 1.0 and weather.rain == 1.0, "force_state('tribulation') brings the storm and rain")
	var max_flash := 0.0
	var lit_frames := 0
	var total_frames := 0
	var prev := 0.0
	var rises := 0
	var saw_light := false
	var max_light := 0.0
	var max_sky := 0.0
	var snapped := false
	for i in 140:  # 7 s at 0.05 s steps
		weather.tick(0.05)
		var cur := float(fx.get("lightning"))
		max_flash = maxf(max_flash, cur)
		if cur > 0.01:
			lit_frames += 1
			if light.visible and light.light_energy > 0.01:
				saw_light = true
				max_light = maxf(max_light, light.light_energy)
		if cur > 0.62 and not snapped and shots_dir != "":
			snapped = true
			for j in 3:
				await process_frame
			await _snap("tribulation")
		if sky_mat != null:
			var sv: Variant = sky_mat.get_shader_parameter("lightning")
			if sv != null:
				max_sky = maxf(max_sky, float(sv))
		if prev <= 0.01 and cur > 0.01:
			rises += 1
		prev = cur
		total_frames += 1
	check(max_flash > 0.35 and max_flash <= 0.95, "tribulation storm produces a soft distant flash (peak %.2f)" % max_flash)
	check(lit_frames > 0 and lit_frames < total_frames * 0.35, "flash is brief and soft, not a strobe (%d/%d samples lit)" % [lit_frames, total_frames])
	check(rises == 1, "one flash per period, no strobing (%d rise(s) in 7 s)" % rises)
	check(saw_light and max_light > 0.1 and not light.shadow_enabled, "soft directional lightning light flashes without shadows (peak %.2f)" % max_light)
	check(max_sky > 0.35, "sky lightning is driven during the flash (peak %.2f)" % max_sky)

	weather.force_state("storm")
	_step(weather, 1.0, 0.05)
	check(float(fx.get("lightning")) == 0.0 and not light.visible and light.light_energy == 0.0, "a plain mist storm has no lightning")
	weather.force_state("clear")
	_step(weather, 0.5)
	check(weather.storm == 0.0 and weather.rain == 0.0 and float(fx.get("lightning")) == 0.0, "force_state('clear') returns to calm and dry")

	_finish(main)

func _first_ruin_material(main: Node) -> ShaderMaterial:
	var ruins := main.get_node_or_null("Ruins")
	if ruins == null:
		return null
	for mi in ruins.find_children("*", "MeshInstance3D", true, false):
		var m := (mi as MeshInstance3D).material_override
		if m is ShaderMaterial and (m as ShaderMaterial).shader != null and (m as ShaderMaterial).shader.resource_path.ends_with("ruin.gdshader"):
			return m
	return null

func _spring_material(main: Node) -> ShaderMaterial:
	var scenery := main.get_node_or_null("Scenery")
	if scenery == null:
		return null
	var m: Variant = scenery.get("spring_water_mat")
	return m as ShaderMaterial if m is ShaderMaterial else null

func _finish(main: Node3D) -> void:
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
