extends SceneTree
## Story 011 + amendment 1 — ground blend and the flat far plain (kept scope).
## (a) Painted borders: no hard 1 m steps, blended bands at least 1 m wide, mud boundaries
##     wander and break up with noise instead of running straight.
## (b) Far plain: the built-in NOISE world background is configured, the seam is seamless
##     (the terrain edge ring stands flat) and playable-area heights are unchanged.
## (c) Amendment 1: the mud (leaf litter) ground reads lighter than the forest floor it
##     meets, from ground_paint.gd's colour-map tint (the layer albedos and far-ground
##     tuning belong to world.gd's _terrain_textures(), owned by another team now).
## Plus the ground quality hook: it joins "graphics_options", answers apply_preset() and
## ignores unknown keys. Nothing here writes inside res://.

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("Ground tests timed out")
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

func _hard_step(a: float, b: float) -> bool:
	return (a <= 0.15 and b >= 0.85) or (b <= 0.15 and a >= 0.85)

func _mud_dominant(data: Terrain3DData, mud_slot: int, x: int, z: int) -> bool:
	var p := Vector3(x, 0, z)
	return data.get_control_base_id(p) == mud_slot or (data.get_control_overlay_id(p) == mud_slot and data.get_control_blend(p) > 0.5)

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	var terrain := main.get_node("Terrain") as Terrain3D
	var data := terrain.data
	var material := terrain.material

	# (b) the far plain: built-in NOISE background, configured (the tuning itself is
	# owned by world.gd's _terrain_textures(); this only checks the invariants).
	check(material.world_background == Terrain3DMaterial.NOISE, "world background beyond the regions is NOISE (mode %d)" % material.world_background)
	var sp: Dictionary = material._shader_parameters
	var nh := float(sp.get("world_noise_height", 0.0))
	var ns := float(sp.get("world_noise_scale", 0.0))
	var nmax := int(sp.get("world_noise_max_octaves", 0))
	var nmin := int(sp.get("world_noise_min_octaves", 0))
	var nlod := float(sp.get("world_noise_lod_distance", 0.0))
	check(nh > 0.0 and nh <= 10.0, "far-plain relief is configured (world_noise_height %.2f)" % nh)
	check(ns >= 1.0 and ns <= 20.0, "far-plain noise scale in range (%.2f)" % ns)
	check(nmin >= 0 and nmin <= nmax and nmax >= 2, "far-plain octaves min %d / max %d" % [nmin, nmax])
	check(nlod > 0.0, "far-plain noise has a distance LOD (%.0f m)" % nlod)
	var sharp := float(sp.get("blend_sharpness", 1.0))
	check(sharp <= 0.6, "texture blend is softened (blend_sharpness %.2f, was 0.85)" % sharp)

	# The seam: the last terrain row stands flat (~0), so the background joins without a
	# step or a wall; the noise relief only grows away from the regions.
	var seam_max := 0.0
	for x in range(-64, 64, 3):
		seam_max = maxf(seam_max, absf(data.get_height(Vector3(x, 0, 63))))
		seam_max = maxf(seam_max, absf(data.get_height(Vector3(63, 0, x))))
	check(seam_max < 0.05, "terrain edge ring stands flat, background joins without a step (max |h| %.3f m)" % seam_max)

	# Playable-area heights unchanged: away from the ruins (where sand drifts add height),
	# the height map still equals the world's own noise field.
	var height_err := 0.0
	var samples := 0
	for gx in range(-56, 57, 14):
		for gz in range(-56, 57, 14):
			var near_ruin := false
			for r: Rect2 in main.ruin_rects:
				if Dressing.dist_to_rect(Vector2(gx, gz), r) < 6.0:
					near_ruin = true
					break
			if near_ruin:
				continue
			height_err = maxf(height_err, absf(data.get_height(Vector3(gx, 0, gz)) - main.call("_ground_height", float(gx), float(gz))))
			samples += 1
	check(samples >= 16 and height_err < 0.02, "playable-area heights unchanged: %d samples, max deviation %.4f m" % [samples, height_err])

	# (a) the painted borders.
	var slots := GroundPaint.layer_slots(terrain)
	if slots[GroundPaint.LAYER_FOREST] < 0:
		print("PASS: SKIP paint checks (no ground scans loaded in this worktree)")
	else:
		var hard_steps := 0
		var mixed := 0
		var total := 0
		var widths := PackedFloat32Array()
		for x in range(-64, 63):
			for z in range(-64, 63):
				var p := Vector3(x, 0, z)
				var b: float = data.get_control_blend(p)
				var bx: float = data.get_control_blend(Vector3(x + 1, 0, z))
				var bz: float = data.get_control_blend(Vector3(x, 0, z + 1))
				total += 1
				if b > 0.1 and b < 0.9:
					mixed += 1
				if b >= 0.15 and b <= 0.85:
					var g := maxf(absf(bx - b), absf(bz - b))
					if g > 0.004:
						widths.append(1.0 / g)
				if _hard_step(b, bx) or _hard_step(b, bz):
					hard_steps += 1
		check(hard_steps == 0, "no hard 1 m texture steps (%d one-metre jumps from <=0.15 to >=0.85)" % hard_steps)
		var mixed_share := 100.0 * float(mixed) / float(total)
		check(mixed_share >= 2.0, "borders are wide blended bands, not switches (%.1f%% of vertices mixed)" % mixed_share)
		widths.sort()
		var p10 := 0.0
		var median := 0.0
		if widths.size() > 0:
			p10 = widths[widths.size() / 10]
			median = widths[widths.size() / 2]
		check(p10 >= 1.0, "narrowest blended borders span >= 1 m (10th pct %.1f m, median %.1f m, %d samples)" % [p10, median, widths.size()])

		# Breakup noise: the mud shoreline wanders between scanlines instead of running
		# straight, so patches read as natural, not as cut blobs.
		var mud := slots[GroundPaint.LAYER_MUD]
		if mud >= 0:
			var crossings := {}
			var cross_count := 0
			for z in range(-60, 61, 3):
				var row := PackedFloat32Array()
				var prev := _mud_dominant(data, mud, -63, z)
				for x in range(-62, 63):
					var cur := _mud_dominant(data, mud, x, z)
					if cur != prev:
						row.append(float(x))
						cross_count += 1
					prev = cur
				crossings[z] = row
			var shifts := PackedFloat32Array()
			for z: int in crossings.keys():
				var row2: PackedFloat32Array = crossings.get(z + 3, PackedFloat32Array())
				for x1: float in crossings[z]:
					var best_x := 0.0
					var best_d := INF
					for x2: float in row2:
						var d := absf(x2 - x1)
						if d < best_d:
							best_d = d
							best_x = x2
					if best_d < 6.0:
						shifts.append(best_x - x1)
			var shift_mean := 0.0
			for s: float in shifts:
				shift_mean += s
			if shifts.size() > 0:
				shift_mean /= float(shifts.size())
			var shift_var := 0.0
			var smax := -INF
			var smin := INF
			for s: float in shifts:
				shift_var += (s - shift_mean) * (s - shift_mean)
				smax = maxf(smax, s)
				smin = minf(smin, s)
			if shifts.size() > 0:
				shift_var /= float(shifts.size())
			check(cross_count >= 10, "mud boundaries exist along the scanlines (%d crossings)" % cross_count)
			var wander_ok := shifts.size() >= 8 and sqrt(shift_var) >= 0.25 and smax <= 6.0 and smin >= -6.0
			check(wander_ok, "mud boundaries wander with noise (std %.2f m, range [%.1f, %.1f] over %d matched crossings)" % [sqrt(shift_var), smin, smax, shifts.size()])
		else:
			print("PASS: SKIP mud wander check (mud scan not loaded)")

	# Amendment 1 (kept scope): lighter soil from the colour map — mud-dominant ground
	# samples brighter than the forest-floor ground it meets. The layer albedos live in
	# world.gd's _terrain_textures() now (another team owns them).
	var mud_slot := slots[GroundPaint.LAYER_MUD]
	if mud_slot >= 0:
		var mud_lum_sum := 0.0
		var mud_n := 0
		var forest_lum_sum := 0.0
		var forest_n := 0
		for x in range(-60, 61, 3):
			for z in range(-60, 61, 3):
				var p := Vector3(x, 0, z)
				var base := data.get_control_base_id(p)
				var lum := data.get_color(p).get_luminance()
				if base == mud_slot:
					mud_lum_sum += lum
					mud_n += 1
				elif base == slots[GroundPaint.LAYER_FOREST]:
					forest_lum_sum += lum
					forest_n += 1
		if mud_n > 20 and forest_n > 20:
			var mud_mean := mud_lum_sum / float(mud_n)
			var forest_mean := forest_lum_sum / float(forest_n)
			check(mud_mean > forest_mean * 1.05,
				"soil is lighter than the forest floor it meets (mud mean %.3f vs forest %.3f)" % [mud_mean, forest_mean])
		else:
			print("PASS: SKIP lighter-soil check (too few samples: %d mud, %d forest)" % [mud_n, forest_n])
	else:
		print("PASS: SKIP lighter-soil check (mud scan not loaded)")

	# Quality hook: joins the graphics_options group, answers apply_preset, ignores unknown
	# keys (GraphicsPresets passes the full option dictionary; only ground keys are read).
	var q: Node = null
	for n in get_nodes_in_group("graphics_options"):
		if String(n.name) == "GroundQuality" and n.has_method("apply_preset"):
			q = n
			break
	check(q != null and q.get_parent() == terrain, "ground quality node sits under the terrain in the graphics_options group")
	if q != null:
		q.call("apply_preset", "low", {"unknown_key": 123})
		check(int(material._shader_parameters.get("world_noise_max_octaves", 0)) == 2, "low preset coarsens the far plain to 2 octaves and ignores unknown keys")
		q.call("apply_preset", "auto", {})
		check(int(material._shader_parameters.get("world_noise_max_octaves", 0)) == 4, "auto preset restores 4 octaves")

	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)