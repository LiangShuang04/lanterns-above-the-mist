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

func _snap(label: String) -> Dictionary:
	if shots_dir == "":
		return {}
	await process_frame
	await process_frame
	var img := root.get_viewport().get_texture().get_image()
	if img == null:
		return {}
	img.save_png("%s/%s.png" % [shots_dir, label])
	var sum := 0.0
	var n := 0
	var white := 0
	var top_sum := 0.0
	var top_n := 0
	var bot_sum := 0.0
	var bot_n := 0
	for y in range(0, img.get_height(), 8):
		for x in range(0, img.get_width(), 8):
			var l := _lum(img.get_pixel(x, y))
			sum += l
			n += 1
			if l > 0.95:
				white += 1
			if y < img.get_height() / 3:
				top_sum += l
				top_n += 1
			elif y > img.get_height() * 2 / 3:
				bot_sum += l
				bot_n += 1
	var st := {
		"mean": sum / maxf(1.0, float(n)),
		"white": float(white) / maxf(1.0, float(n)),
		"sky": top_sum / maxf(1.0, float(top_n)),
		"ground": bot_sum / maxf(1.0, float(bot_n)),
	}
	print("saved %s/%s.png (mean lum %.3f, white %.1f%%, sky %.3f, ground %.3f)" % [shots_dir, label, st.mean, st.white * 100.0, st.sky, st.ground])
	return st

func _streak_visibility(weather: Node) -> Dictionary:
	var vp := root.get_viewport()
	var taa := vp.use_taa
	vp.use_taa = false
	await frames(2)
	var on := vp.get_texture().get_image()
	var rain_node := weather.get_node_or_null("Rain") as GPUParticles3D
	var far_node := weather.get_node_or_null("RainFar") as GPUParticles3D
	var rv := rain_node.visible if rain_node != null else false
	var fv := far_node.visible if far_node != null else false
	if rain_node != null:
		rain_node.visible = false
	if far_node != null:
		far_node.visible = false
	await frames(3)
	var off := vp.get_texture().get_image()
	if rain_node != null:
		rain_node.visible = rv
	if far_node != null:
		far_node.visible = fv
	vp.use_taa = taa
	if on == null or off == null:
		return {}
	var changed := 0
	var n := 0
	var dark_changed := 0
	var mean := 0.0
	for y in range(0, off.get_height(), 4):
		for x in range(0, off.get_width(), 4):
			var a := _lum(on.get_pixel(x, y))
			var b := _lum(off.get_pixel(x, y))
			var d := absf(a - b)
			mean += d
			n += 1
			if d > 0.02:
				changed += 1
				if b < 0.22:
					dark_changed += 1
	return {"changed": float(changed) / maxf(1.0, float(n)), "mean": mean / maxf(1.0, float(n)), "dark_changed": dark_changed}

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
	var sun := main.get_node_or_null("Sun") as DirectionalLight3D
	var env: Environment = main.get_node("WorldEnvironment").environment
	var clear_sun := sun.light_energy if sun != null else 0.0
	var clear_shadow_opacity := sun.shadow_opacity if sun != null else 1.0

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
	# slanted visible streaks, near and far
	var streak_mat := rain_node.draw_pass_1.material as ShaderMaterial if rain_node.draw_pass_1 != null else null
	check(streak_mat != null and streak_mat.shader != null and streak_mat.shader.resource_path.ends_with("rain_streak.gdshader"), "rain drops use the slanted streak shader")
	if streak_mat != null:
		var fd: Variant = streak_mat.get_shader_parameter("fall_dir")
		check(fd is Vector3 and absf((fd as Vector3).x) > 0.15 and (fd as Vector3).y < -0.5, "streak fall direction is slanted (%s)" % str(fd))
		check(float(streak_mat.get_shader_parameter("length")) > 0.5 and float(streak_mat.get_shader_parameter("opacity")) > 0.3, "near streaks have visible length and opacity")
	var far_rain := weather.get_node_or_null("RainFar") as GPUParticles3D
	var far_mat: ShaderMaterial = far_rain.draw_pass_1.material as ShaderMaterial if far_rain != null and far_rain.draw_pass_1 != null else null
	check(far_rain != null and far_rain.emitting and far_mat != null and far_mat.shader != null and far_mat.shader.resource_path.ends_with("rain_streak.gdshader"), "a far rain layer emits with slanted streaks too")
	check(far_mat != null and streak_mat != null and float(far_mat.get_shader_parameter("length")) > float(streak_mat.get_shader_parameter("length")), "far streaks are longer than near streaks")
	# overcast sky, dim soft sun
	var rain_sky: ShaderMaterial = env.sky.sky_material as ShaderMaterial if env != null and env.sky != null else null
	check(rain_sky != null and rain_sky.shader != null and rain_sky.shader.resource_path.ends_with("rain_sky.gdshader"), "rain swaps in the grey overcast rain sky")
	if rain_sky != null and rain_sky.shader != null and rain_sky.shader.resource_path.ends_with("rain_sky.gdshader"):
		check(float(rain_sky.get_shader_parameter("rain")) > 0.8 and float(rain_sky.get_shader_parameter("tribulation")) < 0.05, "ordinary rain sky is overcast, not tribulation violet")
	if sun != null:
		check(sun.light_energy < clear_sun * 0.35 and sun.light_energy > 0.01, "sun is dimmed softly while raining (%.2f -> %.2f)" % [clear_sun, sun.light_energy])
		check(sun.light_angular_distance > 1.5 and sun.shadow_opacity < 0.7, "rain shadows are soft and faint (angle %.1f, opacity %.2f)" % [sun.light_angular_distance, sun.shadow_opacity])
	# puddles: dark low-roughness water conforming to the terrain
	check(pmat != null and pmat.get_shader_parameter("water_color") is Color and _lum(pmat.get_shader_parameter("water_color")) < 0.15, "puddle water albedo is dark, not white")
	check(pmat != null and pmat.get_shader_parameter("water_roughness") != null and float(pmat.get_shader_parameter("water_roughness")) > 0.0 and float(pmat.get_shader_parameter("water_roughness")) <= 0.15, "puddle water has low roughness for sky reflection")
	check(pmat != null and pmat.get_shader_parameter("height_tex") is Texture2D and float(pmat.get_shader_parameter("y_offset")) < 0.06, "puddles have a terrain heightmap and hug the ground")
	# plain rain has no lightning
	check(not light.visible and light.light_energy == 0.0 and float(weather.get("_fx").get("lightning")) == 0.0, "ordinary rain does not flash lightning")
	if sky_mat != null:
		var sl: Variant = sky_mat.get_shader_parameter("lightning")
		check(sl == null or float(sl) <= 0.001, "sky lightning stays off in ordinary rain")
	weather.set_process(false)
	weather.tick(0.0)
	for i in 25:
		await process_frame
	var rain_sun := sun.light_energy if sun != null else 0.0
	var rain_stats: Dictionary = await _snap("rain_wet")
	if not rain_stats.is_empty():
		check(float(rain_stats.white) < 0.01, "rain frame has no blown-out white puddle discs (white %.1f%%)" % (100.0 * float(rain_stats.white)))
		check(float(rain_stats.mean) < 0.20 and float(rain_stats.mean) > 0.05, "rain frame is overcast dim, not sunny (mean lum %.3f)" % float(rain_stats.mean))
	if shots_dir != "":
		var vis: Dictionary = await _streak_visibility(weather)
		print("streak visibility: %s" % str(vis))
		if not vis.is_empty():
			check(float(vis.changed) > 0.004 and float(vis.mean) > 0.001, "rain streaks visibly change the frame (changed %.2f%%, mean %.4f)" % [100.0 * float(vis.changed), float(vis.mean)])
			check(int(vis.dark_changed) > 0, "streaks are visible against dark background (%d dark pixels changed)" % int(vis.dark_changed))
		var probed := await _puddle_probe(puddles)
		if not probed.is_empty():
			check(float(probed.in) < 0.45 and float(probed.in) > 0.02, "puddle surface reads as dark reflective water, not a white disc (lum %.3f, around %.3f)" % [float(probed.in), float(probed.around)])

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
	var dry_stats: Dictionary = await _snap("clear_dry")
	if env != null and env.sky != null:
		check(env.sky.sky_material == sky_mat, "clear weather restores the normal cultivation sky")
	if sun != null:
		check(absf(sun.light_energy - clear_sun) < 0.05, "sun brightness returns after the rain (%.2f vs %.2f)" % [sun.light_energy, clear_sun])
		check(absf(sun.shadow_opacity - clear_shadow_opacity) < 0.05 and sun.light_angular_distance < 0.5, "sharp shadows return after the rain (opacity %.2f, angle %.2f)" % [sun.shadow_opacity, sun.light_angular_distance])
	if not rain_stats.is_empty() and not dry_stats.is_empty():
		check(float(dry_stats.mean) > float(rain_stats.mean) * 1.25, "dry scene is brighter than the overcast rain scene (%.3f vs %.3f)" % [float(dry_stats.mean), float(rain_stats.mean)])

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
	var trib_stats := {}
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
			for j in 14:
				await process_frame
			trib_stats = await _snap("tribulation")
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
	var trib_sky: ShaderMaterial = env.sky.sky_material as ShaderMaterial if env != null and env.sky != null else null
	check(trib_sky != null and trib_sky.shader != null and trib_sky.shader.resource_path.ends_with("rain_sky.gdshader") and float(trib_sky.get_shader_parameter("tribulation")) > 0.95, "tribulation uses the dark violet storm sky")
	if sun != null:
		check(sun.light_energy < rain_sun * 0.75, "tribulation sun is dimmer than plain rain (%.2f vs %.2f)" % [sun.light_energy, rain_sun])
	if not trib_stats.is_empty() and not rain_stats.is_empty():
		check(float(trib_stats.mean) < float(rain_stats.mean) * 0.85, "tribulation is much darker than plain rain (%.3f vs %.3f)" % [float(trib_stats.mean), float(rain_stats.mean)])
		check(float(trib_stats.sky) < float(rain_stats.sky) * 0.7, "tribulation sky is much darker than the grey overcast (%.3f vs %.3f)" % [float(trib_stats.sky), float(rain_stats.sky)])

	weather.force_state("storm")
	_step(weather, 1.0, 0.05)
	check(float(fx.get("lightning")) == 0.0 and not light.visible and light.light_energy == 0.0, "a plain mist storm has no lightning")
	weather.force_state("clear")
	_step(weather, 0.5)
	check(weather.storm == 0.0 and weather.rain == 0.0 and float(fx.get("lightning")) == 0.0, "force_state('clear') returns to calm and dry")

	_finish(main)

func _puddle_probe(puddles: MultiMeshInstance3D) -> Dictionary:
	var vp := root.get_viewport()
	var cam := vp.get_camera_3d()
	var img := vp.get_texture().get_image()
	if cam == null or img == null or puddles.multimesh == null:
		return {}
	var mm := puddles.multimesh
	for i in mm.instance_count:
		var wp := mm.get_instance_transform(i).origin
		wp.y += 0.05
		if cam.is_position_behind(wp):
			continue
		var sp := cam.unproject_position(wp)
		var cx := int(sp.x)
		var cy := int(sp.y)
		if cx < 40 or cy < 40 or cx > img.get_width() - 40 or cy > img.get_height() - 40:
			continue
		var in_l := 0.0
		var in_n := 0
		var out_l := 0.0
		var out_n := 0
		for y in range(cy - 14, cy + 15, 2):
			for x in range(cx - 14, cx + 15, 2):
				var l := _lum(img.get_pixel(x, y))
				if absf(x - cx) <= 5 and absf(y - cy) <= 3:
					in_l += l
					in_n += 1
				else:
					out_l += l
					out_n += 1
		return {"pos": sp.round(), "in": in_l / maxf(1.0, float(in_n)), "around": out_l / maxf(1.0, float(out_n))}
	return {}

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
