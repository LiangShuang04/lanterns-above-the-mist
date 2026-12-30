extends SceneTree
## Graphics team biome test: Scenery (bamboo groves, karst and floating peaks, boulders,
## ferns, grass, spirit spring). Checks structure/counts, shaders, that nothing sits inside a
## ruin rect or blocks the start/track, the floating peaks bob, and determinism.

var failures := 0


func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Biome test timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await process_frame

func _all(node: Node, type_name: String) -> Array:
	if node is MultiMeshInstance3D and type_name == "MultiMeshInstance3D":
		return [node] + _all_children(node, type_name)
	if node is MeshInstance3D and type_name == "MeshInstance3D":
		return [node] + _all_children(node, type_name)
	return _all_children(node, type_name)

func _all_children(node: Node, type_name: String) -> Array:
	var out := []
	for c in node.get_children():
		out.append_array(_all(c, type_name))
	return out

func _count_instances(root_node: Node) -> int:
	var n := 0
	for mmi in _all(root_node, "MultiMeshInstance3D"):
		var mm: MultiMesh = (mmi as MultiMeshInstance3D).multimesh
		if mm:
			n += mm.instance_count
	return n

func _digest(scenery: Node) -> String:
	var parts: Array[String] = []
	for n in scenery.find_children("*", "", true, false):
		if n is MultiMeshInstance3D:
			var mmi := n as MultiMeshInstance3D
			var mm := mmi.multimesh
			parts.append("MMI %s %d" % [mmi.name, mm.instance_count if mm else 0])
			if mm:
				for i in mm.instance_count:
					var xf := mm.get_instance_transform(i)
					parts.append("%.3f,%.3f,%.3f|%.3f,%.3f,%.3f|%.3f,%.3f,%.3f" % [xf.origin.x, xf.origin.y, xf.origin.z, xf.basis.x.x, xf.basis.y.y, xf.basis.z.z, mm.get_instance_color(i).r, mm.get_instance_custom_data(i).a, 0.0])
		elif n is MeshInstance3D:
			var mi := n as MeshInstance3D
			var verts := 0
			if mi.mesh:
				for s in mi.mesh.get_surface_count():
					verts += mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX].size()
			var meta_pos: Variant = mi.get_meta("base_position", mi.position)
			parts.append("MI %s %d %s %s" % [mi.name, verts, str(meta_pos), str(mi.global_transform.basis)])
		elif n is GPUParticles3D:
			parts.append("GPU %s %d" % [n.name, (n as GPUParticles3D).amount])
		elif n is StaticBody3D:
			var sb := n as StaticBody3D
			parts.append("SB %s %.3f,%.3f,%.3f" % [sb.name, sb.position.x, sb.position.y, sb.position.z])
	parts.sort()
	return "\n".join(parts)

func _in_any_rect(p: Vector2, rects: Array[Rect2], margin := 0.0) -> bool:
	for r in rects:
		if r.grow(margin).has_point(p):
			return true
	return false

func _run() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main := scene.instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(10)
	var terrain := main.get_node("Terrain") as Terrain3D
	var rects: Array[Rect2] = main.get("ruin_rects")
	check(rects.size() >= 10, "world exposes %d ruin rects" % rects.size())

	var sceneries := main.get_children().filter(func(c): return c.name == "Scenery")
	check(sceneries.size() == 1 and sceneries[0] is Scenery, "one child node 'Scenery' under the world (%d found)" % sceneries.size())
	var scenery := sceneries[0] as Node3D
	check(scenery != null, "Scenery node exists and is a Node3D")

	# ---- bamboo groves
	var bamboo := scenery.get_node_or_null("Bamboo") as Node3D
	check(bamboo != null, "Bamboo holder exists")
	var stalk_mmis := _all(bamboo, "MultiMeshInstance3D")
	var stalks := _count_instances(bamboo)
	var variants := {}
	var wind_ok := true
	for mmi in stalk_mmis:
		var m := (mmi as MultiMeshInstance3D)
		var key := String(m.name).split("_")[1]
		variants[key] = true
		var mat := m.material_override as ShaderMaterial
		if mat == null or mat.shader == null or not mat.shader.resource_path.ends_with("shaders/foliage_wind.gdshader"):
			wind_ok = false
		if m.visibility_range_end < 40.0:
			wind_ok = false
	check(stalk_mmis.size() > 0 and stalks >= 100, "Bamboo groves: %d stalks in %d multimeshes" % [stalks, stalk_mmis.size()])
	check(variants.size() >= 3, "Bamboo has %d procedural stalk variants (want 3)" % variants.size())
	check(wind_ok, "Bamboo multimeshes use the foliage_wind shader with a visibility range")
	var col_holder := bamboo.get_node_or_null("Colliders")
	var colliders: Array = col_holder.get_children() if col_holder else []
	var col_ok := colliders.size() >= 8
	var collision_bad := 0
	for c in colliders:
		var body := c as StaticBody3D
		if body == null:
			col_ok = false
			continue
		var cs := body.get_node_or_null("CollisionShape3D") as CollisionShape3D
		if cs == null or not (cs.shape is CylinderShape3D):
			col_ok = false
		var p := Vector2(body.position.x, body.position.z)
		if body.position.length() < 15.0 or _in_any_rect(p, rects, 3.0) or absf(p.y - Dressing.track_z(p.x)) < Dressing.TRACK_HALF + 1.0:
			collision_bad += 1
	check(col_ok and collision_bad == 0, "Bamboo clumps have %d simple cylinder colliders, all clear of start, track and ruins (%d bad)" % [colliders.size(), collision_bad])

	# ---- peaks
	var peaks := scenery.get_node_or_null("Peaks") as Node3D
	var peak_meshes := _all(peaks, "MeshInstance3D")
	var peak_ok := (peak_meshes.size() >= 3) if peaks else false
	var peak_tris := 0
	for pm in peak_meshes:
		var mi := pm as MeshInstance3D
		var mat := mi.material_override as ShaderMaterial
		if mat == null or mat.shader == null or not mat.shader.resource_path.ends_with("shaders/karst_stone.gdshader"):
			peak_ok = false
		if mi.mesh:
			for s in mi.mesh.get_surface_count():
				peak_tris += mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX].size() / 3
		# every vertex outside the walls
		if mi.mesh:
			for s in mi.mesh.get_surface_count():
				for v in mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
					if maxf(absf((v as Vector3).x), absf((v as Vector3).z)) < 60.6:
						peak_ok = false
						break
	check(peak_ok and peak_tris >= 3000, "Karst peaks: %d ring meshes, %d triangles, triplanar stone+moss shader, all outside the walls" % [peak_meshes.size(), peak_tris])
	var floats := scenery.get_node_or_null("FloatingPeaks") as Node3D
	var float_nodes: Array = floats.get_children() if floats else []
	var float_ok := float_nodes.size() >= 3
	var float_min_y := INF
	for fn in float_nodes:
		var mi := fn as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.has_meta("base_position"):
			float_ok = false
			continue
		var bp: Vector3 = mi.get_meta("base_position")
		float_min_y = minf(float_min_y, bp.y)
		if Vector2(bp.x, bp.z).length() < 80.0 or not (mi.material_override is ShaderMaterial):
			float_ok = false
		var aabb := mi.mesh.get_aabb()
		if aabb.position.y > -8.0:
			float_ok = false
	check(float_ok and float_min_y > 8.0, "Floating mountains: %d peaks above 8 m (lowest %.0f m), ragged undersides, all outside the walls" % [float_nodes.size(), float_min_y])
	if float_nodes.size() > 0:
		var first := float_nodes[0] as Node3D
		var y0 := first.position.y
		await create_timer(0.45).timeout
		var y1 := first.position.y
		check(absf(y1 - y0) > 0.002 and absf(y1 - float(first.get_meta("base_position").y)) < 5.0, "Floating peak bobs gently (y %.3f -> %.3f)" % [y0, y1])
	# at least two floating mountains show in the opening camera view (yaw 0, pitch 20)
	var rig = main.get_node("Player/CameraRig")
	rig.yaw = 0.0
	rig.pitch = deg_to_rad(20.0)
	await create_timer(0.35).timeout
	var cam := main.get_node("Player/CameraRig/SpringArm3D/Camera3D") as Camera3D
	var seen_floats := 0
	for fn in float_nodes:
		var mi := fn as MeshInstance3D
		var aabb: AABB = mi.global_transform * mi.mesh.get_aabb()
		for ci in 8:
			if cam.is_position_in_frustum(aabb.get_endpoint(ci)):
				seen_floats += 1
				break
	check(seen_floats >= 2, "Floating mountains visible from the opening camera view (%d of %d in frustum)" % [seen_floats, float_nodes.size()])

	# ---- boulders, ferns, grass
	var boulders := scenery.get_node_or_null("Boulders") as Node3D
	var ferns := scenery.get_node_or_null("Ferns") as Node3D
	var grass := scenery.get_node_or_null("Grass") as Node3D
	var n_boulders := _count_instances(boulders)
	var n_ferns := _count_instances(ferns)
	var n_grass := _count_instances(grass)
	check(n_boulders >= 25, "Mossy boulders scattered: %d" % n_boulders)
	check(n_ferns >= 60, "Ferns scattered: %d" % n_ferns)
	check(n_grass >= 200, "Grass tufts scattered: %d" % n_grass)
	# scanned assets are used when present: boulder surfaces carry textured materials
	var textured := true
	for mmi in _all(boulders, "MultiMeshInstance3D"):
		var mm := (mmi as MultiMeshInstance3D).multimesh
		if mm and mm.mesh and mm.mesh.get_surface_count() > 0:
			var sm := mm.mesh.surface_get_material(0) as StandardMaterial3D
			if sm == null or sm.albedo_texture == null:
				textured = false
	if ResourceLoader.exists("res://assets/polyhaven/models/rock_moss_set_01/rock_moss_set_01_1k.gltf"):
		check(textured, "Boulders use the scanned mossy rock set (textured, LOD meshes)")
	var fern_textured := true
	for mmi in _all(ferns, "MultiMeshInstance3D"):
		var mm := (mmi as MultiMeshInstance3D).multimesh
		if mm and mm.mesh and mm.mesh.get_surface_count() > 0:
			var sm := mm.mesh.surface_get_material(0) as ShaderMaterial
			if sm == null or sm.get_shader_parameter("albedo_tex") == null:
				fern_textured = false
	if ResourceLoader.exists("res://assets/polyhaven/models/fern_02/fern_02_1k.gltf"):
		check(fern_textured, "Ferns use the scanned fern model with the wind shader")

	# ---- spirit spring
	var spring := scenery.get_node_or_null("Spring") as Node3D
	var spring_ok := spring != null
	var water_mat: ShaderMaterial = null
	var motes: GPUParticles3D = null
	if spring:
		for mi in _all(spring, "MeshInstance3D"):
			if (mi as MeshInstance3D).name == "Water":
				water_mat = (mi as MeshInstance3D).mesh.surface_get_material(0) as ShaderMaterial if (mi as MeshInstance3D).mesh.get_surface_count() > 0 else null
				if water_mat == null:
					water_mat = (mi as MeshInstance3D).material_override as ShaderMaterial
		for p in spring.find_children("*", "GPUParticles3D", true, false):
			if p.name == "Motes":
				motes = p as GPUParticles3D
		var sp := Vector2(spring.position.x, spring.position.z)
		spring_ok = spring.position.length() > 15.0 and not _in_any_rect(sp, rects, Scenery.SPRING_RADIUS) and absf(sp.y - Dressing.track_z(sp.x)) > Dressing.TRACK_HALF + 2.0
		spring_ok = spring_ok and water_mat != null and water_mat.shader != null and water_mat.shader.resource_path.ends_with("shaders/spring_water.gdshader")
		spring_ok = spring_ok and motes != null and motes.amount >= 10
		# sunk in a basin: water below the rim ground, above the dug bed, pebble bed + rock rim
		var rim_h := terrain.data.get_height(Vector3(spring.position.x + 4.4, 0.0, spring.position.z))
		var bed_h := terrain.data.get_height(spring.position)
		spring_ok = spring_ok and rim_h > spring.position.y + 0.05 and bed_h < spring.position.y - 0.2
		spring_ok = spring_ok and spring.get_node_or_null("Bed") != null and _count_instances(spring) >= 6
	check(spring_ok, "Spirit spring at (%.1f, %.1f) sunk in a rock ringed basin, water shader + %d rising motes" % [spring.position.x if spring else 0.0, spring.position.z if spring else 0.0, motes.amount if motes else 0])
	if water_mat != null and water_mat.shader != null:
		var names := []
		for u in water_mat.shader.get_shader_uniform_list():
			names.append(String(u.name))
		check(names.has("refraction") and names.has("glow") and names.has("night") and names.has("ripple_strength") and water_mat.shader.code.find("hint_screen_texture") >= 0 and water_mat.shader.code.find("hint_depth_texture") >= 0, "Spring water shader samples screen and depth textures with refraction + jade glow (brighter at night)")

	# ---- nothing sits inside a ruin rect
	var bad_ruin := 0
	var bad_track := 0
	var total_checked := 0
	for group in [bamboo, boulders, ferns, grass]:
		if group == null:
			continue
		for mmi in _all(group, "MultiMeshInstance3D"):
			var node := mmi as MultiMeshInstance3D
			var mm := node.multimesh
			if mm == null:
				continue
			for i in mm.instance_count:
				var world_xf := node.global_transform * mm.get_instance_transform(i)
				var p := Vector2(world_xf.origin.x, world_xf.origin.z)
				total_checked += 1
				if _in_any_rect(p, rects, 0.0):
					bad_ruin += 1
				if group != bamboo and absf(p.y - Dressing.track_z(p.x)) < 0.1:
					bad_track += 1
	if spring:
		total_checked += 1
		if _in_any_rect(Vector2(spring.position.x, spring.position.z), rects, Scenery.SPRING_RADIUS):
			bad_ruin += 1
	check(bad_ruin == 0 and total_checked > 300, "Nothing sits inside a ruin rect (%d placements checked, %d inside)" % [total_checked, bad_ruin])
	check(bad_track == 0, "Boulders, ferns and grass stay off the old track centre")

	# ---- determinism: rebuild Scenery on the same world and compare a digest of everything
	var first := _digest(scenery)
	var spring_first: Vector3 = (scenery as Scenery).spring_position
	var rebuilt := Scenery.build(main, terrain, rects)
	await frames(2)
	check(rebuilt != null and rebuilt.name == "Scenery" and rebuilt.get_parent() == main, "Scenery.build() returns the new 'Scenery' node under the world")
	var second := _digest(rebuilt)
	check(first == second and first.length() > 100 and (rebuilt as Scenery).spring_position.is_equal_approx(spring_first), "Scenery.build is deterministic: identical layout and spring across two builds (%d digest chars)" % first.length())
	var still_one := main.get_children().filter(func(c): return c.name == "Scenery" and not c.is_queued_for_deletion())
	check(still_one.size() == 1, "Rebuilding leaves exactly one live 'Scenery' node")

	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
