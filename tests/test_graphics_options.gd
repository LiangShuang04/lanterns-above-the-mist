extends SceneTree
## Graphics quality preset checks: every preset is applied, the resulting shadows, sky,
## scenery density/ranges, peak rings, particle amounts and env toggles are asserted, and
## ultra after low restores the original look.

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Test suite timed out")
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

func _approx(a: float, b: float, eps := 0.01) -> bool:
	return absf(a - b) <= eps

func _find_batch(scenery: Node, prefix: String) -> MultiMeshInstance3D:
	if scenery == null:
		return null
	for n in scenery.find_children("*", "MultiMeshInstance3D", true, false):
		if String(n.name).begins_with(prefix + "_"):
			return n as MultiMeshInstance3D
	return null

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)

	var group := get_nodes_in_group("graphics_options")
	var g: Variant = main.get_node_or_null("GraphicsOptions")
	check(g != null and group.has(g), "GraphicsOptions is in the graphics_options group (group size %d)" % group.size())
	if g == null or not group.has(g):
		_finish(main)
		return
	check(g.has_method("apply_preset"), "graphics_options node exposes apply_preset")

	var env: Environment = (main.get_node("WorldEnvironment") as WorldEnvironment).environment
	var sun := main.get_node("Sun") as DirectionalLight3D
	var moon := main.get_node_or_null("MoonLight") as DirectionalLight3D
	var dn := main.get_node_or_null("DayNight")
	var scenery := main.get_node_or_null("Scenery")
	var vp := main.get_viewport()
	check(env != null and sun != null and moon != null and scenery != null, "scene has environment, lights and Scenery")
	if env == null or sun == null or moon == null or scenery == null:
		_finish(main)
		return

	var grass := _find_batch(scenery, "Tufts")
	var bamboo := _find_batch(scenery, "Stalks")
	var rocks := _find_batch(scenery, "Rocks")
	var ferns := _find_batch(scenery, "Fronds")
	var rim := _find_batch(scenery, "Rim")
	check(grass != null and bamboo != null and rocks != null and ferns != null and rim != null, "scenery batches exist")
	if grass == null or bamboo == null or rocks == null or ferns == null or rim == null:
		_finish(main)
		return

	var near := scenery.get_node_or_null("Peaks/KarstNear") as MeshInstance3D
	var mid := scenery.get_node_or_null("Peaks/KarstMid") as MeshInstance3D
	var far := scenery.get_node_or_null("Peaks/KarstFar") as MeshInstance3D
	var horizon := scenery.get_node_or_null("Peaks/KarstHorizon") as MeshInstance3D
	var floating_holder := scenery.get_node_or_null("FloatingPeaks")
	var floating: MeshInstance3D = floating_holder.get_child(0) as MeshInstance3D if floating_holder != null and floating_holder.get_child_count() > 0 else null
	check(near != null and mid != null and far != null and horizon != null and floating != null, "peak rings and floating peaks exist")
	if near == null or mid == null or far == null or horizon == null or floating == null:
		_finish(main)
		return

	var spring_motes := scenery.get_node_or_null("Spring/Motes") as GPUParticles3D
	var dust_holder := main.get_node_or_null("Player/Dust")
	var dust: GPUParticles3D = dust_holder.get_child(0) as GPUParticles3D if dust_holder != null and dust_holder.get_child_count() > 0 else null
	var rain := main.get_node_or_null("Weather/Rain") as GPUParticles3D
	check(spring_motes != null and dust != null and rain != null, "particle nodes exist")
	if spring_motes == null or dust == null or rain == null:
		_finish(main)
		return

	# The release settings menu (Options autoload) re-applies the user's saved preset when
	# the world loads, so the scene may not start in the original look. Reset to the ultra
	# baseline before recording the originals, and wait for any deferred re-apply.
	g.apply_preset("ultra", {})
	await frames(3)

	# originals (ultra = current look)
	var o_ssao: bool = env.ssao_enabled
	var o_ssil: bool = env.ssil_enabled
	var o_sdfgi: bool = env.sdfgi_enabled
	var o_vfog: bool = env.volumetric_fog_enabled
	var o_taa: bool = vp.use_taa
	var o_sun_dist: float = sun.directional_shadow_max_distance
	var o_moon_dist: float = moon.directional_shadow_max_distance
	var o_sun_mode: int = sun.directional_shadow_mode
	var o_sky_rad: int = env.sky.radiance_size
	var o_sky_proc: int = env.sky.process_mode
	var o_grass_range: float = grass.visibility_range_end
	var o_bamboo_range: float = bamboo.visibility_range_end
	var o_rocks_range: float = rocks.visibility_range_end
	var o_ferns_range: float = ferns.visibility_range_end
	var o_grass_count: int = grass.multimesh.visible_instance_count
	var o_spring_amount: int = spring_motes.amount
	var o_dust_amount: int = dust.amount
	var o_rain_amount: int = rain.amount
	check(o_ssao and o_ssil and o_sdfgi and o_vfog and o_taa, "original environment toggles are on")
	check(env.sdfgi_read_sky_light and env.sdfgi_use_occlusion and env.sdfgi_min_cell_size > 0.05 and env.sdfgi_min_cell_size <= 0.5, "SDFGI is tuned for daylight balance and cost (cell %.2f)" % env.sdfgi_min_cell_size)
	check(o_sky_rad == Sky.RADIANCE_SIZE_256, "original sky radiance is 256")
	check(o_sky_proc == Sky.PROCESS_MODE_INCREMENTAL, "original sky process mode is incremental")

	# ---- ultra: changes nothing
	g.apply_preset("ultra", {})
	check(g.preset == "ultra", "preset records ultra")
	check(env.ssao_enabled == o_ssao and env.ssil_enabled == o_ssil and env.sdfgi_enabled == o_sdfgi and env.volumetric_fog_enabled == o_vfog and vp.use_taa == o_taa, "ultra keeps env toggles as they were")
	check(_approx(sun.directional_shadow_max_distance, o_sun_dist) and _approx(moon.directional_shadow_max_distance, o_moon_dist), "ultra keeps shadow max distances")
	check(env.sky.radiance_size == o_sky_rad and env.sky.process_mode == o_sky_proc, "ultra keeps sky radiance/process")
	check(_approx(grass.visibility_range_end, o_grass_range) and _approx(bamboo.visibility_range_end, o_bamboo_range) and _approx(rocks.visibility_range_end, o_rocks_range) and _approx(ferns.visibility_range_end, o_ferns_range), "ultra keeps scenery visibility ranges")
	check(grass.multimesh.visible_instance_count == o_grass_count, "ultra keeps scenery density")
	check(near.visible and mid.visible and far.visible and horizon.visible and floating.visible, "ultra keeps all peak rings")
	check(spring_motes.amount == o_spring_amount and dust.amount == o_dust_amount and rain.amount == o_rain_amount, "ultra keeps particle amounts")

	# ---- low
	g.apply_preset("low", {})
	check(not env.ssao_enabled and not env.ssil_enabled and not env.sdfgi_enabled and not env.volumetric_fog_enabled and not vp.use_taa, "low turns off ssao/ssil/sdfgi/volumetric fog/taa")
	check(g.shadow_atlas_size == 1024, "low shadow atlas is 1024 (got %d)" % g.shadow_atlas_size)
	check(sun.directional_shadow_max_distance < o_sun_dist and moon.directional_shadow_max_distance < o_moon_dist, "low shortens shadow distance (sun %.1f, moon %.1f)" % [sun.directional_shadow_max_distance, moon.directional_shadow_max_distance])
	check(sun.directional_shadow_mode == DirectionalLight3D.SHADOW_ORTHOGONAL, "low uses the single orthographic shadow split")
	check(env.sky.radiance_size == Sky.RADIANCE_SIZE_64 and env.sky.process_mode == Sky.PROCESS_MODE_REALTIME, "low sky radiance 64 and realtime process")
	check(grass.visibility_range_end < o_grass_range * 0.6, "low shortens grass range (%.1f)" % grass.visibility_range_end)
	check(bamboo.visibility_range_end < o_bamboo_range * 0.6 and rocks.visibility_range_end < o_rocks_range * 0.6 and ferns.visibility_range_end < o_ferns_range * 0.6, "low shortens bamboo/rock/fern ranges")
	var low_grass_range: float = grass.visibility_range_end
	check(grass.multimesh.visible_instance_count > 0 and grass.multimesh.visible_instance_count < grass.multimesh.instance_count, "low thins grass instances (%d of %d)" % [grass.multimesh.visible_instance_count, grass.multimesh.instance_count])
	check(bamboo.multimesh.visible_instance_count > 0 and bamboo.multimesh.visible_instance_count < bamboo.multimesh.instance_count, "low thins bamboo instances")
	check(near.visible and not mid.visible and not far.visible and not horizon.visible and not floating.visible, "low keeps only the near peak ring")
	check(spring_motes.amount < o_spring_amount and dust.amount < o_dust_amount and rain.amount < o_rain_amount, "low reduces particle amounts (%d, %d, %d)" % [spring_motes.amount, dust.amount, rain.amount])

	# ---- medium
	g.apply_preset("medium", {})
	check(env.ssao_enabled and env.ssil_enabled and not env.sdfgi_enabled and env.volumetric_fog_enabled and vp.use_taa, "medium: ssao/ssil/volumetric fog/taa on, sdfgi off")
	check(g.shadow_atlas_size == 2048, "medium shadow atlas is 2048 (got %d)" % g.shadow_atlas_size)
	check(sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, "medium uses two shadow splits")
	check(env.sky.radiance_size == Sky.RADIANCE_SIZE_128, "medium sky radiance 128")
	check(grass.visibility_range_end > low_grass_range and grass.visibility_range_end < o_grass_range, "medium grass range sits between low and ultra (%.1f)" % grass.visibility_range_end)
	check(near.visible and mid.visible and not far.visible and not horizon.visible, "medium shows near and mid peak rings only")
	check(spring_motes.amount > 32 and spring_motes.amount < o_spring_amount, "medium particle amount sits between low and ultra")

	# ---- high, and auto = high
	g.apply_preset("high", {})
	var high := {
		"atlas": g.shadow_atlas_size,
		"sun": sun.directional_shadow_max_distance,
		"moon": moon.directional_shadow_max_distance,
		"sky_rad": env.sky.radiance_size,
		"sky_proc": env.sky.process_mode,
		"grass_range": grass.visibility_range_end,
		"grass_count": grass.multimesh.visible_instance_count,
		"spring": spring_motes.amount,
	}
	check(env.ssao_enabled and env.ssil_enabled and env.sdfgi_enabled and env.volumetric_fog_enabled and vp.use_taa, "high turns all env toggles on")
	check(_approx(sun.directional_shadow_max_distance, o_sun_dist) and _approx(moon.directional_shadow_max_distance, o_moon_dist), "high keeps full shadow distance")
	check(near.visible and mid.visible and far.visible and horizon.visible and floating.visible, "high shows all peak rings")
	g.apply_preset("auto", {})
	check(g.preset == "high", "auto resolves to high")
	check(g.shadow_atlas_size == high.atlas and _approx(sun.directional_shadow_max_distance, high.sun) and _approx(moon.directional_shadow_max_distance, high.moon), "auto shadows match high")
	check(env.sky.radiance_size == high.sky_rad and env.sky.process_mode == high.sky_proc, "auto sky matches high")
	check(_approx(grass.visibility_range_end, high.grass_range) and grass.multimesh.visible_instance_count == high.grass_count, "auto scenery matches high")
	check(spring_motes.amount == high.spring, "auto particles match high")

	# ---- ultra after low restores the originals
	g.apply_preset("ultra", {})
	check(env.ssao_enabled == o_ssao and env.ssil_enabled == o_ssil and env.sdfgi_enabled == o_sdfgi and env.volumetric_fog_enabled == o_vfog and vp.use_taa == o_taa, "ultra restores the env toggles")
	check(g.shadow_atlas_size == int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/size", 4096)), "ultra restores the shadow atlas")
	check(_approx(sun.directional_shadow_max_distance, o_sun_dist) and _approx(moon.directional_shadow_max_distance, o_moon_dist), "ultra restores shadow distances")
	check(sun.directional_shadow_mode == o_sun_mode, "ultra restores the shadow split mode")
	check(env.sky.radiance_size == o_sky_rad and env.sky.process_mode == o_sky_proc, "ultra restores sky radiance and process mode")
	check(_approx(grass.visibility_range_end, o_grass_range) and _approx(bamboo.visibility_range_end, o_bamboo_range) and _approx(rocks.visibility_range_end, o_rocks_range) and _approx(ferns.visibility_range_end, o_ferns_range), "ultra restores scenery visibility ranges")
	check(grass.multimesh.visible_instance_count == o_grass_count and bamboo.multimesh.visible_instance_count == -1, "ultra restores full scenery density")
	check(near.visible and mid.visible and far.visible and horizon.visible and floating.visible, "ultra restores all peak rings")
	check(spring_motes.amount == o_spring_amount and dust.amount == o_dust_amount and rain.amount == o_rain_amount, "ultra restores particle amounts")

	# ---- explicit overrides and unknown keys
	g.apply_preset("low", {"shadows": "ultra", "sky_detail": "ultra", "view_distance": 1.5, "ssao": true, "unknown_key": 123})
	check(g.shadow_atlas_size == int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/size", 4096)), "options shadows=ultra overrides low atlas")
	check(_approx(sun.directional_shadow_max_distance, o_sun_dist), "options shadows=ultra overrides low distance")
	check(env.sky.radiance_size == o_sky_rad and env.sky.process_mode == o_sky_proc, "options sky_detail=ultra overrides low sky")
	check(env.ssao_enabled and not env.ssil_enabled and not env.sdfgi_enabled and not env.volumetric_fog_enabled and not vp.use_taa, "options ssao=true overrides only ssao")
	check(_approx(grass.visibility_range_end, o_grass_range * 0.45 * 1.5), "view_distance 1.5 scales the low grass range (%.1f)" % grass.visibility_range_end)
	check(g.last_options.get("unknown_key", null) == 123 and not env.sdfgi_enabled, "unknown option keys are no-ops")

	# ---- explicit env toggles stick across day/night updates and external writes
	g.apply_preset("high", {"ssao": false, "ssil": false, "sdfgi": false, "volumetric_fog": false, "taa": false})
	env.ssao_enabled = true
	env.ssil_enabled = true
	env.sdfgi_enabled = true
	env.volumetric_fog_enabled = true
	vp.use_taa = true
	if dn != null:
		dn.set_hour(12.0)
	await frames(3)
	check(not env.ssao_enabled and not env.ssil_enabled and not env.sdfgi_enabled and not env.volumetric_fog_enabled and not vp.use_taa, "explicit off toggles stick after a refresh")
	await frames(15)
	check(not env.ssao_enabled and not env.ssil_enabled and not env.sdfgi_enabled and not env.volumetric_fog_enabled and not vp.use_taa, "explicit off toggles still stick after 15 frames")
	g.apply_preset("ultra", {})
	check(env.ssao_enabled and env.ssil_enabled and env.sdfgi_enabled and env.volumetric_fog_enabled and vp.use_taa, "ultra restores the toggles after explicit off")

	# ---- viewport / window options
	g.apply_preset("medium", {"render_scale": 0.75, "fsr": "fsr2", "vsync": true, "fullscreen": false, "fps_cap": 60})
	check(_approx(vp.scaling_3d_scale, 0.75), "render_scale 0.75 is applied")
	check(vp.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2, "fsr2 selects the FSR2 viewport mode")
	check(Engine.max_fps == 60 and g.fps_cap == 60, "fps_cap 60 sets Engine.max_fps")
	check(g.vsync and not g.fullscreen, "vsync/fullscreen options are recorded")
	g.apply_preset("medium", {"fsr": "fsr1", "vsync": false, "fullscreen": true})
	check(vp.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR, "fsr1 selects the FSR viewport mode")
	check(not g.vsync and g.fullscreen, "vsync/fullscreen false/true are recorded")
	g.apply_preset("ultra", {"render_scale": 1.0, "fsr": "off", "vsync": true, "fullscreen": false, "fps_cap": 0})
	check(vp.scaling_3d_mode == Viewport.SCALING_3D_MODE_BILINEAR and _approx(vp.scaling_3d_scale, 1.0), "fsr off restores bilinear at scale 1.0")
	check(Engine.max_fps == 0, "fps_cap 0 removes the cap")

	_finish(main)

func _finish(main: Node3D) -> void:
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
