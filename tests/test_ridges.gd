extends SceneTree
## Distant ridge layers checks: 3+ receding rings, distinct silhouettes, inward normals,
## no gap at the base, haze increasing with distance and following the day/night fog colour,
## foot mist and the graphics quality preset (low/medium/high through the driver).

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

func _lum(c: Color) -> float:
	return c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722

func _v3(v: Variant) -> Vector3:
	if v is Vector3:
		return v
	if v is Color:
		return Vector3(v.r, v.g, v.b)
	return Vector3.ZERO

## Local maxima that stand eps metres above both neighbours (wrap-around): the number of
## real crests around the ring, without counting jitter on flat tops.
func _crest_peaks(samples: PackedFloat32Array, eps: float) -> int:
	var n := samples.size()
	if n < 5:
		return 0
	var peaks := 0
	for i in n:
		var a: float = samples[(i - 1 + n) % n]
		var b: float = samples[i]
		var c: float = samples[(i + 1) % n]
		if b > a and b >= c and b - minf(a, c) > eps:
			peaks += 1
	return peaks

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	var go := main.get_node_or_null("GraphicsOptions")
	if go != null:
		go.call("apply_preset", "high", {})
	await create_timer(0.5).timeout
	var holder := main.get_node_or_null("FarRidges")
	check(holder != null, "FarRidges node exists under the world")
	if holder == null:
		_finish(main)
		return
	check(holder.has_method("apply_preset"), "FarRidges driver exposes apply_preset(preset, options)")
	var layers: Array[MeshInstance3D] = []
	for c in holder.get_children():
		if c is MeshInstance3D:
			layers.append(c as MeshInstance3D)
	check(layers.size() >= 3, "at least 3 ridge layers exist (%d)" % layers.size())
	if layers.size() < 3:
		_finish(main)
		return
	var first_mat := layers[0].material_override as ShaderMaterial
	check(first_mat != null and first_mat.shader != null, "ridge layers use a shader material")
	if first_mat == null or first_mat.shader == null:
		_finish(main)
		return
	var names := PackedStringArray()
	for u in first_mat.shader.get_shader_uniform_list():
		names.append(String(u.name))
	var need := ["light_dir", "light_color", "light_energy", "amb_color", "amb_energy", "haze_color", "mist_color", "fog_color", "haze", "mist_top", "mist_strength", "detail", "seed", "noise_scale", "night", "storm"]
	var missing := PackedStringArray()
	for n in need:
		if not names.has(n):
			missing.append(n)
	check(missing.is_empty(), "far_ridge.gdshader carries the light, haze, mist and detail uniforms %s" % str(missing))

	var radii: Array[float] = []
	var hazes: Array[float] = []
	var crests: Array = []
	var total_tris := 0
	var ok_mat := true
	var ok_mesh := true
	var ok_norm := true
	var ok_base := true
	var ok_mist := true
	var ok_detail := true
	for i in layers.size():
		var mi := layers[i]
		var mesh := mi.mesh as ArrayMesh
		var mat := mi.material_override as ShaderMaterial
		if mesh == null or mat == null or mat.shader == null:
			ok_mat = false
			continue
		if not String(mat.shader.resource_path).ends_with("shaders/far_ridge.gdshader"):
			ok_mat = false
		if mesh.get_surface_count() != 1:
			ok_mesh = false
		var arrays := mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var idx_v: Variant = arrays[Mesh.ARRAY_INDEX]
		var tri_count: int = (idx_v as PackedInt32Array).size() / 3 if idx_v != null else verts.size() / 3
		total_tris += tri_count
		if tri_count < 100 or normals.size() != verts.size() or verts.is_empty():
			ok_norm = false
		else:
			var inward := 0
			var sample := mini(verts.size(), 400)
			for k in sample:
				var p := verts[k]
				var nn := normals[k]
				if Vector3(-p.x, 0.0, -p.z).dot(Vector3(nn.x, 0.0, nn.z)) > 0.0 and absf(nn.y) < 0.99:
					inward += 1
			if float(inward) < float(sample) * 0.85:
				ok_norm = false
		var aabb := mesh.get_aabb()
		if aabb.position.y > -20.0:
			ok_base = false
		var mist_top := float(mat.get_shader_parameter("mist_top"))
		var mist_strength := float(mat.get_shader_parameter("mist_strength"))
		if mist_top <= 0.0 or mist_strength <= 0.0:
			ok_mist = false
		if float(mat.get_shader_parameter("detail")) < 0.9:
			ok_detail = false
		crests.append(mi.get_meta("ridge_crest", PackedFloat32Array()))
		radii.append(float(mi.get_meta("ridge_radius", 0.0)))
		hazes.append(float(mat.get_shader_parameter("haze")))
	check(ok_mat, "every layer uses res://shaders/far_ridge.gdshader as one ShaderMaterial")
	check(ok_mesh, "each layer mesh has a single surface (one draw call per layer)")
	check(ok_norm, "each layer mesh has inward/up vertex normals (lit and shaded faces)")
	check(ok_base, "each ridge foot extends below the ground (no gap at the base)")
	check(ok_mist, "every layer sets its foot mist (mist_top/mist_strength)")
	check(ok_detail, "high preset sets full shader detail on every layer")
	check(total_tris > 2000 and total_tris < 150000, "ridge geometry stays light (%d triangles over %d layers)" % [total_tris, layers.size()])

	# receding rings and aerial perspective
	var recessive := radii.size() >= 3
	for i in range(1, radii.size()):
		if radii[i] <= radii[i - 1]:
			recessive = false
	check(recessive, "layers recede at increasing radii: %s" % str(radii))
	var haze_up := hazes.size() >= 3
	for i in range(1, hazes.size()):
		if hazes[i] <= hazes[i - 1] + 0.05:
			haze_up = false
	check(haze_up, "haze grows with distance (each farther layer paler and bluer): %s" % str(hazes))

	# no repeated identical silhouettes
	var distinct := true
	for i in crests.size():
		if not (crests[i] is PackedFloat32Array) or (crests[i] as PackedFloat32Array).size() < 16:
			distinct = false
			continue
		for j in range(i + 1, crests.size()):
			if not (crests[j] is PackedFloat32Array):
				distinct = false
				continue
			var a: PackedFloat32Array = crests[i]
			var b: PackedFloat32Array = crests[j]
			var n := mini(a.size(), b.size())
			var diff := 0.0
			for k in n:
				diff += absf(a[k] - b[k]) / maxf(1.0, maxf(a[k], b[k]))
			diff /= maxf(1.0, float(n))
			if diff < 0.06:
				distinct = false
	check(distinct, "every layer has its own silhouette (no repeated shapes)")
	# each silhouette has real relief (peaks and valleys, not a smooth ring)
	var relief_ok := true
	for i in crests.size():
		if crests[i] is PackedFloat32Array:
			var a: PackedFloat32Array = crests[i]
			var lo := INF
			var hi := -INF
			for v in a:
				lo = minf(lo, v)
				hi = maxf(hi, v)
			if (hi - lo) < 15.0:
				relief_ok = false
	check(relief_ok, "crest lines rise and fall into distinct peaks")

	# ---- story 018: broad mountain masses, not a saw blade toward the sun
	check(Dressing.RIDGE_SPECS.size() == 4 and crests.size() == 4, "four ridge layers keep one draw call each")
	var knobs_ok := true
	for spec in Dressing.RIDGE_SPECS:
		if float(spec["f1"]) > 2.7 or float(spec["f2"]) > 5.0 or float(spec["f3"]) > 12.0:
			knobs_ok = false
	check(knobs_ok, "broad masses (f1 <= 2.7) with a much lower high-frequency share (f2 <= 5.0, f3 <= 12.0)")
	var varied_ok := true
	var peaks_ok := true
	var best_flat := 0.0
	for i in crests.size():
		if not (crests[i] is PackedFloat32Array):
			varied_ok = false
			peaks_ok = false
			continue
		var a: PackedFloat32Array = crests[i]
		var h: float = float(Dressing.RIDGE_SPECS[i]["height"])
		var lo := INF
		var hi := -INF
		for v in a:
			lo = minf(lo, v)
			hi = maxf(hi, v)
		if (hi - lo) < 0.28 * h or hi > 1.02 * h or lo < 0.15 * h:
			varied_ok = false
		var peaks := _crest_peaks(a, 0.12 * (hi - lo))
		if peaks > 16:
			peaks_ok = false
		var flat_n := 0
		for k in range(1, a.size()):
			if absf(a[k] - a[k - 1]) <= 0.004 * h:
				flat_n += 1
		best_flat = maxf(best_flat, float(flat_n) / float(a.size()))
		print("  layer %d: %d crest peaks, relief %.0f m of %.0f m" % [i, peaks, hi - lo, h])
	check(varied_ok, "masses sit at clearly different heights (crest relief >= 28% of each layer height)")
	check(peaks_ok, "no layer crest has more than a modest number of local peaks (<= 16 per layer)")
	check(best_flat >= 0.03, "some masses carry flat or rounded crests (flat sample share up to %.2f)" % best_flat)

	# day/night: light, haze and mist follow the environment fog colour
	var dn := main.get_node_or_null("DayNight")
	var env: Environment = (main.get_node("WorldEnvironment") as WorldEnvironment).environment
	check(dn != null and env != null, "DayNight and Environment exist")
	if dn != null and env != null:
		dn.set("paused", true)
		dn.call("set_hour", 13.0)
		await create_timer(0.5).timeout
		var day_haze := _v3(first_mat.get_shader_parameter("haze_color"))
		var day_mist := _v3(first_mat.get_shader_parameter("mist_color"))
		var day_dir := _v3(first_mat.get_shader_parameter("light_dir"))
		var day_energy := float(first_mat.get_shader_parameter("light_energy"))
		var env_day := env.fog_light_color
		check(day_dir.y > 0.4 and day_energy > 0.5, "day 13h: key light comes from the high sun (y %.2f, energy %.2f)" % [day_dir.y, day_energy])
		check(day_haze.z > day_haze.x * 1.08 and day_haze.z > env_day.b * 1.05 and day_haze.x < env_day.r, "day haze is bluer than the warm fog colour it follows (haze %.2f,%.2f,%.2f fog %.2f,%.2f,%.2f)" % [day_haze.x, day_haze.y, day_haze.z, env_day.r, env_day.g, env_day.b])
		check(day_mist.length() > 0.5, "day mist colour is pale (%.2f,%.2f,%.2f)" % [day_mist.x, day_mist.y, day_mist.z])
		dn.call("set_hour", 23.0)
		await create_timer(0.5).timeout
		var night_haze := _v3(first_mat.get_shader_parameter("haze_color"))
		var night_mist := _v3(first_mat.get_shader_parameter("mist_color"))
		var night_dir := _v3(first_mat.get_shader_parameter("light_dir"))
		var night_col := _v3(first_mat.get_shader_parameter("light_color"))
		var day_lum := _lum(Color(day_haze.x, day_haze.y, day_haze.z))
		var night_lum := _lum(Color(night_haze.x, night_haze.y, night_haze.z))
		check(night_lum < day_lum * 0.5, "night haze follows the dark fog colour (lum %.3f day %.3f)" % [night_lum, day_lum])
		check(night_haze.z > night_haze.x * 1.5, "night haze is moonlit blue (r %.3f b %.3f)" % [night_haze.x, night_haze.z])
		check(night_mist.length() < day_mist.length() and night_mist.z > night_mist.x, "night mist follows the cool fog colour")
		check(night_col.z > night_col.x * 1.2 and night_dir.y > 0.2, "night key light is the blue moon (b %.2f > r %.2f, dir y %.2f)" % [night_col.z, night_col.x, night_dir.y])
		dn.call("set_hour", 13.0)
		await create_timer(0.5).timeout
		var again := _v3(first_mat.get_shader_parameter("haze_color"))
		check((again - day_haze).length() < 0.05, "returning to 13h restores the same day haze colour")

	# quality preset: direct call and polling the live GraphicsOptions node
	holder.call("apply_preset", "low", {"unknown_key": 123})
	await frames(3)
	var low_visible := 0
	for mi in layers:
		if mi.visible:
			low_visible += 1
	var low_detail := float(first_mat.get_shader_parameter("detail"))
	check(low_visible == 3 and low_detail < 0.2, "low preset keeps 3 layers with reduced shader detail (%d visible, detail %.2f)" % [low_visible, low_detail])
	holder.call("apply_preset", "auto", {})
	await frames(3)
	var auto_visible := 0
	for mi in layers:
		if mi.visible:
			auto_visible += 1
	check(auto_visible == layers.size(), "auto preset shows every layer (%d visible)" % auto_visible)
	if go != null:
		go.call("apply_preset", "medium", {})
		await create_timer(0.6).timeout
		var md := float(first_mat.get_shader_parameter("detail"))
		check(absf(md - 0.6) < 0.05, "driver follows the GraphicsOptions preset (medium detail %.2f)" % md)
		go.call("apply_preset", "high", {})
		await create_timer(0.6).timeout
		var hd := float(first_mat.get_shader_parameter("detail"))
		var hv := 0
		for mi in layers:
			if mi.visible:
				hv += 1
		check(hd > 0.9 and hv == layers.size(), "driver restores high preset (%d visible, detail %.2f)" % [hv, hd])
	_finish(main)

func _finish(main: Node3D) -> void:
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
