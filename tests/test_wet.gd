extends SceneTree
## Wet ground checks: rain darkens and glosses soil and stone through the built-in Terrain3D
## colour-map wetness (alpha gloss + tint, sliced per frame), StandardMaterial3D props get
## darker and shinier, seeded small puddles grow a damp halo and shrink as the ground dries,
## ground ripple rings conform to the terrain heightmap, and everything returns to its exact
## dry look afterwards. Fixed-step timing via weather.tick(dt), no wall-clock dependence.

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Wet ground test timed out")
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

func _sample_points() -> Array[Vector3]:
	return [
		Vector3(-3, 0, -8), Vector3(3, 0, -10), Vector3(8, 0, -20), Vector3(-12, 0, -18),
		Vector3(20, 0, 5), Vector3(-25, 0, 12), Vector3(5, 0, 25), Vector3(-18, 0, -35),
	]

func _slot_gloss(terrain: Terrain3D, slot: int) -> float:
	if slot < 0 or terrain.assets == null:
		return 0.0
	var t := terrain.assets.get_texture_asset(slot)
	if t == null:
		return 0.0
	match String(t.name):
		"paving":
			return 0.9
		"rocky":
			return 0.5
		"mud":
			return 0.35
		_:
			return 0.0

func _gloss_at(terrain: Terrain3D, p: Vector3) -> float:
	var d := terrain.data
	var blend := clampf(d.get_control_blend(p), 0.0, 1.0)
	return _slot_gloss(terrain, d.get_control_base_id(p)) * (1.0 - blend) + _slot_gloss(terrain, d.get_control_overlay_id(p)) * blend

func _pick_points(terrain: Terrain3D) -> Dictionary:
	var gloss: Array[Vector3] = []
	var grass: Array[Vector3] = []
	var cands: Array[Vector3] = []
	for gx in range(-28, 29, 3):
		for gz in range(-28, 29, 3):
			cands.append(Vector3(gx, 0, gz))
	for p in [Vector3(0, 0, -6), Vector3(-2, 0, -8), Vector3(2, 0, -4), Vector3(-4, 0, -7), Vector3(4, 0, -12)]:
		cands.append(p)
	for p in cands:
		var gw := _gloss_at(terrain, p)
		if gw >= 0.2 and gloss.size() < 4:
			gloss.append(p)
		elif gw < 0.1 and grass.size() < 4:
			grass.append(p)
		if gloss.size() >= 4 and grass.size() >= 4:
			break
	var all: Array[Vector3] = []
	all.append_array(gloss)
	all.append_array(grass)
	return {"points": all, "gloss": gloss.size()}

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	var terrain := main.get_node_or_null("Terrain") as Terrain3D
	var weather: Node = main.get_node_or_null("Weather")
	var dn: Node = main.get_node_or_null("DayNight")
	check(terrain != null and weather != null, "main scene has terrain and Weather")
	if terrain == null or weather == null or terrain.data == null:
		_finish(main)
		return
	if dn != null:
		dn.paused = true
	weather.set_process(false)
	var fx: Node = weather.get_node_or_null("RainFX")
	var rain_node := weather.get_node_or_null("Rain") as GPUParticles3D
	var ripples: GPUParticles3D = fx.get_node_or_null("Ripples") as GPUParticles3D if fx != null else null
	var puddles: MultiMeshInstance3D = fx.get_node_or_null("Puddles") as MultiMeshInstance3D if fx != null else null
	check(fx != null and rain_node != null and ripples != null and puddles != null, "RainFX, rain emitter, ripples and puddles exist")
	if fx == null or rain_node == null or ripples == null or puddles == null:
		_finish(main)
		return
	check(puddles.multimesh != null and puddles.multimesh.instance_count >= 30, "seeded puddles are built (%d)" % (puddles.multimesh.instance_count if puddles.multimesh != null else 0))
	if puddles.multimesh != null:
		var small := 0
		for i in puddles.multimesh.instance_count:
			var xf := puddles.multimesh.get_instance_transform(i)
			if xf.basis.get_scale().x < 1.25:
				small += 1
		check(small >= 4, "small puddles are scattered near the start (%d small of %d)" % [small, puddles.multimesh.instance_count])
	var pmat := puddles.multimesh.mesh.material as ShaderMaterial if puddles.multimesh != null else null
	check(pmat != null and pmat.get_shader_parameter("damp_color") is Color and _lum(pmat.get_shader_parameter("damp_color")) < 0.2, "puddle shader carries a dark damp soil halo colour")
	var ripple_mat := ripples.draw_pass_1.material as ShaderMaterial if ripples.draw_pass_1 != null else null
	check(ripple_mat != null and ripple_mat.get_shader_parameter("height_tex") is Texture2D and float(ripple_mat.get_shader_parameter("use_height")) > 0.5, "ground ripple rings conform to the terrain heightmap")
	check(ripple_mat != null and ripple_mat.get_shader_parameter("wet_mask") is Texture2D and ripple_mat.get_shader_parameter("mask_span") != null, "ground ripple rings are masked to puddles and paving")
	var ripple_quad := ripples.draw_pass_1 as PlaneMesh
	check(ripple_quad != null and ripple_quad.size.x <= 0.09 and ripple_quad.size.y <= 0.09, "ground ripple rings are tiny (3-6 cm rings, %.2f m quads)" % (ripple_quad.size.x if ripple_quad != null else 0.0))

	# --- dry baseline: capture exact originals
	weather.force_state("clear")
	_step(weather, 1.0, 0.5)
	var tex_asset: Terrain3DTextureAsset = terrain.assets.get_texture_asset(0) if terrain.assets.get_texture_count() > 0 else null
	var base_albedo := tex_asset.albedo_color if tex_asset != null else Color(1, 1, 1)
	var base_rough := tex_asset.roughness if tex_asset != null else 0.0
	var picked := _pick_points(terrain)
	var points: Array[Vector3] = picked["points"]
	var gloss_n: int = int(picked["gloss"])
	check(gloss_n >= 1 and points.size() > gloss_n, "found soil/paving points (%d) and grass points (%d) for the wet check" % [gloss_n, points.size() - gloss_n])
	var orig_cols: Array[Color] = []
	var orig_rough: Array[float] = []
	for p in points:
		orig_cols.append(terrain.data.get_color(p))
		orig_rough.append(terrain.data.get_roughness(p))
	var prop_mats: Array = fx.get("_prop_mats") if fx.get("_prop_mats") is Array else []
	check(prop_mats.size() > 0, "stone and wood props expose StandardMaterial3D materials for wetting (%d)" % prop_mats.size())
	var chosen: Array = []
	for e in prop_mats:
		if not (e is Array) or (e as Array).size() < 4:
			continue
		var m := e[0] as StandardMaterial3D
		if m != null and is_instance_valid(m) and _lum(e[1]) >= 0.05 and float(e[2]) >= 0.5:
			chosen = e as Array
			break
	var prop_mat: StandardMaterial3D = chosen[0] as StandardMaterial3D if chosen.size() >= 4 else null
	var prop_albedo: Color = chosen[1] if chosen.size() >= 4 else Color.WHITE
	var prop_rough: float = float(chosen[2]) if chosen.size() >= 4 else 0.0
	var prop_spec: float = float(chosen[3]) if chosen.size() >= 4 else 0.0
	check(prop_mat != null, "a matte opaque prop material is available for the wet check")
	var ruin_mat: ShaderMaterial = _first_ruin_material(main)
	check(ruin_mat != null, "ruin stone shader material found")

	# --- forced rain: soil and stone darken and gloss, puddles and rings come on
	weather.force_state("rain")
	weather.tick(1.0)
	check(absf(weather.wetness - 0.1) < 0.01, "wetness rises at 0.1/s in steady rain (%.3f after 1 s)" % weather.wetness)
	_step(weather, 10.0, 0.1)
	check(weather.wetness >= 0.99, "ground is soaked after 10 s of rain (%.3f)" % weather.wetness)
	_step(weather, 6.0, 0.1)  # let the per-frame sliced colour-map pass finish
	check(tex_asset != null and _lum(tex_asset.albedo_color) < _lum(base_albedo) * 0.85, "terrain layers darken when wet")
	check(tex_asset != null and tex_asset.roughness < base_rough - 0.25, "terrain layers turn glossy when wet")

	var wet_cols: Array[Color] = []
	var wet_rough: Array[float] = []
	for p in points:
		wet_cols.append(terrain.data.get_color(p))
		wet_rough.append(terrain.data.get_roughness(p))
	var gloss_drops := 0
	var grass_flat := 0
	var darkened := 0
	var hue_kept := 0
	var max_gloss := 0.0
	var asset_delta := (tex_asset.roughness if tex_asset != null else 0.0) - base_rough
	for i in points.size():
		var o := orig_cols[i]
		var w := wet_cols[i]
		# effective terrain-shader roughness change: the per-vertex channel is offset by the
		# per-layer asset roughness (what test_graphics_rain inspects on the asset itself)
		var eff_delta := 2.0 * (wet_rough[i] - orig_rough[i]) + asset_delta
		if _lum(w) < _lum(o) * 0.99:
			darkened += 1
		if i < gloss_n:
			if eff_delta < -0.10:
				gloss_drops += 1
			max_gloss = maxf(max_gloss, -eff_delta)
		else:
			# grass keeps its hue while darker, gets only about -0.15 roughness (no silver sheen)
			if eff_delta <= -0.08 and eff_delta >= -0.22:
				grass_flat += 1
			var orat_r := o.r / maxf(0.001, o.g)
			var orat_b := o.b / maxf(0.001, o.g)
			var wrat_r := w.r / maxf(0.001, w.g)
			var wrat_b := w.b / maxf(0.001, w.g)
			if absf(wrat_r - orat_r) < 0.04 and absf(wrat_b - orat_b) < 0.04:
				hue_kept += 1
	check(gloss_drops == gloss_n, "built-in Terrain3D wetness adds gloss on soil, rock and paving (%d/%d points)" % [gloss_drops, gloss_n])
	check(grass_flat == points.size() - gloss_n, "wet grass gets only about -0.15 roughness, no silver sheen (%d/%d points)" % [grass_flat, points.size() - gloss_n])
	check(hue_kept == points.size() - gloss_n, "wet grass keeps its colour, only darker (%d/%d points)" % [hue_kept, points.size() - gloss_n])
	check(darkened == points.size(), "terrain colour map darkens grass, soil and stone locally (%d/%d points)" % [darkened, points.size()])
	check(max_gloss > 0.35, "paving/soil wetness reads as glossy wet ground (peak roughness drop %.2f)" % max_gloss)

	if prop_mat != null:
		var wet_lum := _lum(prop_mat.albedo_color)
		check(wet_lum < _lum(prop_albedo) * 0.9, "stone/wood props darken when wet (lum %.2f -> %.2f)" % [_lum(prop_albedo), wet_lum])
		check(prop_mat.roughness < prop_rough - 0.25, "stone/wood props turn shinier when wet (rough %.2f -> %.2f)" % [prop_rough, prop_mat.roughness])
		check(prop_mat.metallic_specular > prop_spec + 0.05, "wet props raise specular sheen (spec %.2f -> %.2f)" % [prop_spec, prop_mat.metallic_specular])
	if ruin_mat != null:
		var rw: Variant = ruin_mat.get_shader_parameter("rain_wet")
		check(rw != null and float(rw) > 0.8, "ruin stone is wet (rain_wet %s)" % str(rw))
	check(puddles.visible, "puddles appear when the ground is wet")
	check(pmat != null and float(pmat.get_shader_parameter("wet")) > 0.8, "puddle shader wetness follows the rain")
	check(pmat != null and float(pmat.get_shader_parameter("rain")) > 0.8, "puddle surface carries raindrop rings")
	check(ripples.emitting and ripple_mat != null and float(ripple_mat.get_shader_parameter("rain")) > 0.8, "terrain-conforming ripple rings emit in rain")

	# --- drying: slow, puddles linger then recede, everything returns to its exact dry state
	var wet_before: float = weather.wetness
	weather.force_state("clear")
	weather.tick(1.0)
	check(weather.wetness < wet_before and weather.wetness > 0.0, "wetness starts fading after the rain (%.3f -> %.3f)" % [wet_before, weather.wetness])
	check(not rain_node.emitting and not ripples.emitting, "rain and ripples stop when cleared")
	_step(weather, 10.0, 0.5)
	check(weather.wetness > 0.5 and puddles.visible, "puddles linger while the ground dries slowly (wet %.3f)" % weather.wetness)
	check(pmat != null and float(pmat.get_shader_parameter("wet")) > 0.5 and float(pmat.get_shader_parameter("wet")) < 1.0, "puddle shader wetness fades gradually while drying (%.2f)" % (float(pmat.get_shader_parameter("wet")) if pmat != null else -1.0))
	_step(weather, 40.0, 0.5)
	check(weather.wetness == 0.0, "ground dries out after the rain (%.3f)" % weather.wetness)
	check(not puddles.visible, "puddles hide when dry")
	_step(weather, 6.0, 0.1)  # finish the sliced colour-map restore

	var restored := true
	var restored_alpha := true
	for i in points.size():
		var o := orig_cols[i]
		var d := terrain.data.get_color(points[i])
		if absf(d.r - o.r) > 0.002 or absf(d.g - o.g) > 0.002 or absf(d.b - o.b) > 0.002:
			restored = false
		if absf(terrain.data.get_roughness(points[i]) - orig_rough[i]) > 0.002:
			restored_alpha = false
	check(restored, "terrain colour-map tint returns to its exact dry values")
	check(restored_alpha, "terrain wetness roughness returns to neutral when dry")
	check(tex_asset != null and absf(_lum(tex_asset.albedo_color) - _lum(base_albedo)) < 0.01 and absf(tex_asset.roughness - base_rough) < 0.02, "terrain layers return to their dry albedo and roughness")
	if prop_mat != null:
		var col_ok := absf(prop_mat.albedo_color.r - prop_albedo.r) < 0.002 and absf(prop_mat.albedo_color.g - prop_albedo.g) < 0.002 and absf(prop_mat.albedo_color.b - prop_albedo.b) < 0.002
		check(col_ok and absf(prop_mat.roughness - prop_rough) < 0.002 and absf(prop_mat.metallic_specular - prop_spec) < 0.002, "stone/wood props return to their exact dry look")
	if ruin_mat != null:
		var rw0: Variant = ruin_mat.get_shader_parameter("rain_wet")
		check(rw0 == null or float(rw0) <= 0.02, "ruin stone dries again (rain_wet %s)" % str(rw0))
	check(pmat != null and float(pmat.get_shader_parameter("wet")) <= 0.02 and float(pmat.get_shader_parameter("rain")) <= 0.02, "puddle shader is dry and ring-free when clear")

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

func _finish(main: Node3D) -> void:
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
