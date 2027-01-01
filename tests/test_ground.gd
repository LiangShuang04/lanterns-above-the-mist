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

	# --- soil colour: damp umber, measured as soil texture mean x albedo tint, and the same
	# x the ground_paint colour-map tint as it is rendered. The scan itself is yellow
	# (saturation ~0.49); the tint must keep the albedo hue 30-40 deg (neither orange nor
	# violet) and saturation 0.34-0.45 (the cool ambient light softens it on screen), and
	# blue between 1.02 and 1.08 so the soil is not blue-lifted into violet.
	var soil_slot := slots[GroundPaint.LAYER_MUD]
	if soil_slot >= 0:
		var soil_asset := terrain.assets.get_texture_asset(soil_slot)
		if soil_asset != null and soil_asset.albedo_texture != null:
			var mean_col := GroundPaint.texture_mean_color(soil_asset.albedo_texture)
			var old_tint := Color(1.17, 1.15, 1.10)
			var new_tint: Color = soil_asset.albedo_color
			var before_c := Color(mean_col.r * old_tint.r, mean_col.g * old_tint.g, mean_col.b * old_tint.b)
			var after_c := Color(mean_col.r * new_tint.r, mean_col.g * new_tint.g, mean_col.b * new_tint.b)
			print("SOIL before: texture %s x tint %s -> rgb (%.3f, %.3f, %.3f) hue %.1f deg sat %.3f val %.3f" % [str(mean_col), str(old_tint), before_c.r, before_c.g, before_c.b, before_c.h * 360.0, before_c.s, before_c.v])
			print("SOIL after:  texture %s x tint %s -> rgb (%.3f, %.3f, %.3f) hue %.1f deg sat %.3f val %.3f" % [str(mean_col), str(new_tint), after_c.r, after_c.g, after_c.b, after_c.h * 360.0, after_c.s, after_c.v])
			var hue_after := after_c.h * 360.0
			check(hue_after >= 30.0 and hue_after <= 40.0, "soil albedo hue is damp umber, neither orange (below 30) nor violet (above 40): %.1f deg" % hue_after)
			check(after_c.s >= 0.34 and after_c.s <= 0.45, "soil albedo saturation is in 0.34-0.45: %.3f" % after_c.s)
			check(new_tint.b >= 1.02 and new_tint.b <= 1.08, "soil tint blue is 1.02-1.08 (not blue-lifted into violet): %.3f" % new_tint.b)
			check(after_c.v < before_c.v and after_c.v > before_c.v * 0.7, "damp soil is slightly darker, not black (value %.3f -> %.3f)" % [before_c.v, after_c.v])
			check(maxf(new_tint.r, maxf(new_tint.g, new_tint.b)) <= 1.3, "soil tint stays within the 1.3 channel limit")
			# Same measurement multiplied by the colour-map tint actually stored for mud vertices.
			var cm_sum := Color(0, 0, 0)
			var cm_n := 0
			for xi in range(-63, 64, 2):
				for zi in range(-63, 64, 2):
					var p := Vector3(xi, 0, zi)
					if data.get_control_base_id(p) == soil_slot:
						cm_sum += data.get_color(p)
						cm_n += 1
			if cm_n > 20:
				var cm := Color(cm_sum.r / float(cm_n), cm_sum.g / float(cm_n), cm_sum.b / float(cm_n))
				var rendered := Color(after_c.r * cm.r, after_c.g * cm.g, after_c.b * cm.b)
				var hue_r := rendered.h * 360.0
				print("SOIL rendered: albedo x colour-map %s -> rgb (%.3f, %.3f, %.3f) hue %.1f deg sat %.3f (%d mud samples)" % [str(cm), rendered.r, rendered.g, rendered.b, hue_r, rendered.s, cm_n])
				check(hue_r >= 30.0 and hue_r <= 40.0, "rendered soil hue (with colour-map tint) is 30-40 deg: %.1f deg" % hue_r)
				check(rendered.s >= 0.34 and rendered.s <= 0.45, "rendered soil saturation (with colour-map tint) is 0.34-0.45: %.3f" % rendered.s)
			else:
				print("PASS: SKIP rendered soil colour check (too few mud samples: %d)" % cm_n)
		else:
			print("PASS: SKIP soil colour check (no soil texture loaded)")
	else:
		print("PASS: SKIP soil colour check (mud scan not loaded)")

	# --- far plain continuity: layer 0 carries the grass texture and colour, and the painted
	# ground matches the plain's exact state at the 128 m square's edge.
	var grass_slot := slots[GroundPaint.LAYER_GRASS]
	var slot0 := terrain.assets.get_texture_asset(0)
	var grass_asset := terrain.assets.get_texture_asset(grass_slot) if grass_slot >= 0 else null
	if slot0 != null and grass_asset != null and slot0.albedo_texture != null and grass_asset.albedo_texture != null:
		var mean0 := GroundPaint.texture_mean_color(slot0.albedo_texture)
		var meang := GroundPaint.texture_mean_color(grass_asset.albedo_texture)
		var tex_same := absf(mean0.r - meang.r) < 0.01 and absf(mean0.g - meang.g) < 0.01 and absf(mean0.b - meang.b) < 0.01
		var tint0: Color = slot0.albedo_color
		var tm0 := Color(mean0.r * tint0.r, mean0.g * tint0.g, mean0.b * tint0.b)
		check(tex_same and tm0.g > tm0.r and tm0.g > tm0.b, "layer 0 (far plain / base) uses the grass texture with its green tint (texture %.2f,%.2f,%.2f tinted %.2f,%.2f,%.2f)" % [mean0.r, mean0.g, mean0.b, tm0.r, tm0.g, tm0.b])
		check(slot0.albedo_color.is_equal_approx(grass_asset.albedo_color), "layer 0 carries the grass colour tint %s" % str(slot0.albedo_color))
		check(slot0.detiling_rotation == 0.0, "slot 0 keeps detiling rotation 0 so the grass pattern continues past the edge")
	else:
		print("PASS: SKIP far plain texture continuity check (scans not loaded)")

	var boundary_total := 0
	var boundary_match := 0
	var boundary_track := 0
	var boundary_bad := PackedStringArray()
	if slots[GroundPaint.LAYER_FOREST] >= 0:
		for xi in range(-64, 64):
			for zi in range(-64, 64):
				if xi != -64 and xi != 63 and zi != -64 and zi != 63:
					continue
				var p := Vector3(xi, 0, zi)
				var base := data.get_control_base_id(p)
				if base == slots[GroundPaint.LAYER_PAVING]:
					boundary_track += 1
					continue
				boundary_total += 1
				var over := data.get_control_overlay_id(p)
				var blend := data.get_control_blend(p)
				var ctrl := data.get_control(p)
				var col := data.get_color(p)
				var white := absf(col.r - 1.0) < 0.02 and absf(col.g - 1.0) < 0.02 and absf(col.b - 1.0) < 0.02
				if base == slots[GroundPaint.LAYER_FOREST] and over == slots[GroundPaint.LAYER_FOREST] and blend < 0.001 and ctrl == 0 and white:
					boundary_match += 1
				elif boundary_bad.size() < 4:
					boundary_bad.append("(%d,%d base %d over %d blend %.2f ctrl %d col %.2f/%.2f/%.2f)" % [xi, zi, base, over, blend, ctrl, col.r, col.g, col.b])
		check(boundary_total >= 450 and boundary_match == boundary_total, "every painted edge vertex matches the far plain state (base layer 0, no overlay, control 0, white colour map): %d/%d (%d track) %s" % [boundary_match, boundary_total, boundary_track, str(boundary_bad)])

		# Smooth inward transition and painted interior retained (no ring where the grass colour starts).
		var edge_lum := 1.0
		var inner_tint := 0.0
		var inner_n := 0
		for xi in range(52, 64):
			var p := Vector3(xi, 0, 20)
			var col := data.get_color(p)
			var lum := col.get_luminance()
			if xi == 63:
				edge_lum = lum
			elif xi <= 52:
				inner_tint += 1.0 - lum
				inner_n += 1
		check(edge_lum > 0.97, "edge colour map is white like the plain (lum %.3f)" % edge_lum)
		check(inner_n > 0 and inner_tint / float(inner_n) > 0.005, "painted interior keeps its own colour-map tint (mean %.3f off white)" % (inner_tint / float(inner_n) if inner_n > 0 else 0.0))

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