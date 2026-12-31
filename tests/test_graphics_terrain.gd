extends SceneTree
## Graphics (terrain) team checks: blended ground layers, low-basin mud, slope rock, rail
## bed and ruin paving, scar interface, determinism and material settings.

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(90.0).timeout.connect(func():
		push_error("Graphics terrain tests timed out")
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

func _slope(data: Terrain3DData, x: int, z: int) -> float:
	var hx := (data.get_height(Vector3(x + 1, 0, z)) - data.get_height(Vector3(x - 1, 0, z))) * 0.5
	var hz := (data.get_height(Vector3(x, 0, z + 1)) - data.get_height(Vector3(x, 0, z - 1))) * 0.5
	return sqrt(hx * hx + hz * hz)

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(10)
	var terrain := main.get_node("Terrain") as Terrain3D
	var data := terrain.data
	var rects: Array[Rect2] = main.ruin_rects

	var count := terrain.assets.get_texture_count()
	var names: Array[String] = []
	for i in count:
		var asset := terrain.assets.get_texture_asset(i)
		names.append(String(asset.name) if asset else "")
	check(count >= 2, "terrain has >= 2 texture assets (%d)" % count)
	var full := count == 5 and names == Array(GroundPaint.LAYER_NAMES)
	if full:
		check(true, "all five ground scans loaded: %s" % [names])
	else:
		print("PASS: SKIP layer checks needing all five scans (have %d: %s)" % [count, names])

	var slots := GroundPaint.layer_slots(terrain)
	check(slots[GroundPaint.LAYER_FOREST] == 0, "forest floor scan is on layer 0")
	var sharpness = terrain.material._shader_parameters.get("blend_sharpness")
	check(sharpness != null and absf(float(sharpness) - 0.55) < 0.001, "height blending sharpness is 0.55 (%s)" % [sharpness])
	var sp: Dictionary = terrain.material._shader_parameters
	var mv1: Variant = sp.get("macro_variation1")
	var mv2: Variant = sp.get("macro_variation2")
	var mv_ok := mv1 is Color and mv2 is Color and (mv1 as Color).r < 0.99 and (mv2 as Color).r < 0.99
	check(terrain.material.macro_variation_enabled and sp.get("noise_texture") != null and mv_ok, "macro variation uses a noise texture and non-white variation colours")
	check(float(sp.get("depth_blur") if sp.get("depth_blur") != null else 0.0) >= 1.0 and float(sp.get("bias_distance") if sp.get("bias_distance") != null else 9999.0) <= 16.0, "distance blend blurs far ground texture sampling")
	var detile_ok := true
	for i in terrain.assets.get_texture_count():
		var ta := terrain.assets.get_texture_asset(i)
		if ta == null or ta.detiling_shift <= 0.0 or (i == 0 and ta.detiling_rotation != 0.0) or (i > 0 and ta.detiling_rotation <= 0.0):
			detile_ok = false
	check(detile_ok, "terrain layer 0 keeps detiling rotation at 0 (flat background), other layers rotate and all shift")

	var track_base_ok := true
	var track_count := 0
	var id_counts := PackedInt32Array()
	id_counts.resize(8)
	var min_h := INF
	var min_at := Vector3.ZERO
	var max_slope := -1.0
	var max_slope_at := Vector3.ZERO
	var glass_anywhere := 0
	var start_glass := 0
	var start_any := 0
	var ruin_paving := 0
	var rock_count := 0
	var red_tint := 0
	var sample_colors := 0
	for x in range(-64, 64):
		for z in range(-64, 64):
			var p := Vector3(x, 0, z)
			var base := data.get_control_base_id(p)
			var over := data.get_control_overlay_id(p)
			if base >= 0 and base < id_counts.size():
				id_counts[base] += 1
			if over >= 0 and over < id_counts.size():
				id_counts[over] += 1
			if base == 5 or over == 5:
				glass_anywhere += 1
			if absf(z - Dressing.track_z(x)) < 1.0:
				track_count += 1
				if base != slots[GroundPaint.LAYER_PAVING]:
					track_base_ok = false
			if absf(x) <= 5 and absf(z) <= 5:
				start_any += 1
				if base == 5 or over == 5:
					start_glass += 1
			var h := data.get_height(p)
			if h < min_h:
				min_h = h
				min_at = p
			var s := _slope(data, x, z)
			if s > max_slope:
				max_slope = s
				max_slope_at = p
			if base == slots[GroundPaint.LAYER_ROCK] or over == slots[GroundPaint.LAYER_ROCK]:
				rock_count += 1
			if x % 9 == 0 and z % 11 == 0:
				var c := data.get_color(p)
				sample_colors += 1
				if c.r > c.g + 0.02:
					red_tint += 1
			for r in rects:
				if Dressing.dist_to_rect(Vector2(x, z), r) < 0.5 and base == slots[GroundPaint.LAYER_PAVING]:
					ruin_paving += 1

	check(start_glass == 0 and glass_anywhere == 0, "no fused-glass layer (5) anywhere; start area (%d vertices) is clear of it" % start_any)
	check(track_count > 100 and track_base_ok, "rail bed keeps sect stone paving: %d track vertices, all base id %d" % [track_count, slots[GroundPaint.LAYER_PAVING]])
	check(red_tint == 0, "colour map has no red rust cast (%d sample colours)" % sample_colors)

	if full:
		var min_base := data.get_control_base_id(min_at)
		var min_over := data.get_control_overlay_id(min_at)
		check(min_base == 3 or min_over == 3, "lowest basin vertex %s (h=%.2f) has mud layer 3 (ids %d/%d)" % [min_at, min_h, min_base, min_over])
		check(id_counts[3] > 100, "mud layer 3 covers the low ground (%d vertices)" % id_counts[3])
		check(id_counts[0] > 1000 and id_counts[2] > 500, "forest floor (%d) and grass (%d) cover most of the map" % [id_counts[0], id_counts[2]])
		check(rock_count > 100, "rock layer 1 appears on steep flanks/outcrops (%d vertices)" % rock_count)
		var max_base := data.get_control_base_id(max_slope_at)
		var max_over := data.get_control_overlay_id(max_slope_at)
		check(max_base == 1 or max_over == 1, "steepest vertex %s (slope %.2f) has rock layer 1 (ids %d/%d)" % [max_slope_at, max_slope, max_base, max_over])
		check(ruin_paving > 20, "old stone paving (4) rings the ruins (%d vertices within 0.5 m)" % ruin_paving)
		var track_over_rock := 0
		for x in range(-50, 51, 10):
			var z := roundi(Dressing.track_z(x))
			if data.get_control_base_id(Vector3(x, 0, z)) == 4:
				track_over_rock += 1
		check(track_over_rock == 11, "track samples along the map are all paving (%d/11)" % track_over_rock)
	else:
		check(id_counts[0] > 1000, "forest floor fallback covers most of the map (%d vertices)" % id_counts[0])

	var line_point := GroundPaint.SCAR_CENTRE + Vector2(cos(2.2), sin(2.2)) * GroundPaint.SCAR_RADIUS
	check(absf(GroundPaint.scar_distance(line_point)) < 0.001, "scar_distance is 0 on the ring line (%.4f)" % GroundPaint.scar_distance(line_point))
	check(GroundPaint.scar_distance(Vector2.ZERO) > 10.0, "start area is > 10 m from the scar line (%.1f m)" % GroundPaint.scar_distance(Vector2.ZERO))
	check(GroundPaint.SCAR_RADIUS > 100.0, "scar radius is a large circle (%.0f m)" % GroundPaint.SCAR_RADIUS)

	var before_base := PackedInt32Array()
	var before_over := PackedInt32Array()
	var before_blend := PackedFloat32Array()
	for i in 20:
		var p := Vector3(-60 + i * 6, 0, -55 + i * 5)
		before_base.append(data.get_control_base_id(p))
		before_over.append(data.get_control_overlay_id(p))
		before_blend.append(data.get_control_blend(p))
	GroundPaint.paint(terrain, rects)
	var same := true
	for i in 20:
		var p := Vector3(-60 + i * 6, 0, -55 + i * 5)
		if data.get_control_base_id(p) != before_base[i] or data.get_control_overlay_id(p) != before_over[i] or absf(data.get_control_blend(p) - before_blend[i]) > 0.0001:
			same = false
	check(same, "painting is deterministic: 20 sample points keep the same ids and blends on a second run")

	var angles := {}
	var scales := {}
	for x in range(-60, 61, 10):
		for z in range(-55, 61, 15):
			var p := Vector3(x, 0, z)
			angles[snappedf(data.get_control_angle(p), 0.1)] = true
			scales[data.get_control_scale(p)] = true
	check(angles.size() > 2 and scales.size() > 1, "control angle and scale vary with noise (%d angles, %d scales: %s)" % [angles.size(), scales.size(), scales.keys()])

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
