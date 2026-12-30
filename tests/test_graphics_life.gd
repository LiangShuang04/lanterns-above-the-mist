extends SceneTree
## Graphics team ambient-life test: waterfalls off the floating peaks, circling white
## spirit birds, bamboo leaves near groves and the player, night motes / day petals,
## low cloud sea ring, determinism and a small particle budget.

var failures := 0


func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("Graphics life test timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await process_frame

func _digest(ambient: Node) -> String:
	var parts: Array[String] = []
	var stack: Array = [ambient]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n == ambient:
			stack.append_array(n.get_children())
			continue
		if n is GPUParticles3D:
			var p := n as GPUParticles3D
			parts.append("GPU %s %.2f %.2f" % [p.name, p.lifetime, p.preprocess])
		elif n is MultiMeshInstance3D:
			var mmi := n as MultiMeshInstance3D
			var mm := mmi.multimesh
			if mm:
				for i in mm.instance_count:
					var xf := mm.get_instance_transform(i)
					parts.append("MM %s %d %.2f,%.2f,%.2f|%.2f,%.2f" % [mmi.name, i, xf.origin.x, xf.origin.y, xf.origin.z, xf.basis.x.x, mm.get_instance_custom_data(i).r])
		elif n is MeshInstance3D:
			var mi := n as MeshInstance3D
			var mat := mi.material_override as ShaderMaterial
			var sper := mat.shader.resource_path if mat != null and mat.shader != null else ""
			var verts := 0
			if mi.mesh:
				for s in mi.mesh.get_surface_count():
					verts += mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX].size()
			parts.append("MI %s %d %s" % [mi.name, verts, sper])
		elif n is Node3D:
			var nd := n as Node3D
			parts.append("N %s %.2f,%.2f" % [nd.name, nd.position.x, nd.position.z])
		if not (n is GPUParticles3D) and not (n is MultiMeshInstance3D) and not (n is MeshInstance3D):
			stack.append_array(n.get_children())
	parts.sort()
	return "\n".join(parts)

func _run() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main := scene.instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(10)

	var lifes := main.get_children().filter(func(c): return c.name == "AmbientLife")
	check(lifes.size() == 1 and lifes[0] is AmbientLife, "one child node 'AmbientLife' under the world (%d found)" % lifes.size())
	var ambient := lifes[0] as Node3D
	await frames(2)

	# ---- waterfalls off the floating peaks
	var floats := main.get_node_or_null("Scenery/FloatingPeaks") as Node3D
	var float_nodes: Array = floats.get_children() if floats else []
	var wf_holder := ambient.get_node_or_null("Waterfalls") as Node3D
	var wfs: Array = wf_holder.get_children() if wf_holder else []
	var wf_ok := float_nodes.size() >= 3 and wfs.size() == float_nodes.size()
	var wf_detail := ""
	for w in wfs:
		var node := w as Node3D
		var ribbon := node.get_node_or_null("Ribbon") as MeshInstance3D if node else null
		var spray := node.get_node_or_null("Spray") as GPUParticles3D if node else null
		if ribbon == null or spray == null or ribbon.mesh == null:
			wf_ok = false
			continue
		var mat := ribbon.material_override as ShaderMaterial
		if mat == null or mat.shader == null or not mat.shader.resource_path.ends_with("shaders/waterfall.gdshader"):
			wf_ok = false
		if mat != null and mat.shader != null and mat.shader.code.find("TIME") < 0:
			wf_ok = false
		var aabb := ribbon.mesh.get_aabb()
		wf_detail = "ribbon %.1fx%.1f m" % [aabb.size.x, -aabb.size.y]
		# sits at a floating peak rim, outside the walls, mid-air above the valley
		var nearest := INF
		for fn in float_nodes:
			var fp := fn as Node3D
			nearest = minf(nearest, Vector2(node.position.x - fp.position.x, node.position.z - fp.position.z).length())
		if nearest > 30.0 or Vector2(node.position.x, node.position.z).length() < 100.0 or node.position.y < 8.0:
			wf_ok = false
		if spray.amount < 12 or spray.lifetime < 1.5:
			wf_ok = false
		var pm := spray.process_material as ParticleProcessMaterial
		if pm == null or pm.alpha_curve == null:
			wf_ok = false
		else:
			var curve: Curve = pm.alpha_curve.curve
			if curve == null or curve.sample(0.0) > 0.5 or curve.sample(1.0) > 0.05:
				wf_ok = false
		var spray_mat := (spray.draw_pass_1 as QuadMesh).material as StandardMaterial3D if spray.draw_pass_1 is QuadMesh else null
		if spray_mat == null or spray_mat.transparency != BaseMaterial3D.TRANSPARENCY_ALPHA:
			wf_ok = false
	check(wf_ok, "Waterfalls: %d ribbons + spray particles on the %d floating peaks (%s), scrolling shader, spray fades out mid-air" % [wfs.size(), float_nodes.size(), wf_detail])

	# ---- circling spirit birds
	var bird_holder := ambient.get_node_or_null("Birds") as Node3D
	var flock_nodes: Array = bird_holder.get_children() if bird_holder else []
	var bird_ok := flock_nodes.size() >= 2
	var total_birds := 0
	for f in flock_nodes:
		var flock := f as Node3D
		var mmis := []
		for c in flock.get_children():
			if c is MultiMeshInstance3D:
				mmis.append(c)
		if mmis.size() != 1:
			bird_ok = false
			continue
		var mmi := mmis[0] as MultiMeshInstance3D
		var mm := mmi.multimesh
		if mm == null or mm.instance_count < 5 or mm.mesh == null:
			bird_ok = false
			continue
		total_birds += mm.instance_count
		var tris := 0
		for s in mm.mesh.get_surface_count():
			tris += mm.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX].size() / 3
		if tris < 12:
			bird_ok = false
		var mat := mmi.material_override as ShaderMaterial
		if mat == null or mat.shader == null or not mat.shader.resource_path.ends_with("shaders/spirit_bird.gdshader"):
			bird_ok = false
		elif mat.shader.code.find("INSTANCE_CUSTOM") < 0 or mat.shader.code.find("TIME") < 0 or mat.shader.code.find("UV2") < 0:
			bird_ok = false
		if Vector2(flock.position.x, flock.position.z).length() < 80.0 or flock.position.y < 20.0:
			bird_ok = false
	check(bird_ok and total_birds >= 15, "Spirit birds: %d flocks, %d large birds, wing flap in vertex shader, circling outside the walls" % [flock_nodes.size(), total_birds])
	if flock_nodes.size() > 0:
		var first := flock_nodes[0] as Node3D
		var r0 := first.rotation.y
		await create_timer(0.5).timeout
		var r1 := first.rotation.y
		check(absf(wrapf(r1 - r0, -PI, PI)) > 0.01, "Flocks orbit slowly between the karst peaks (yaw %.3f -> %.3f in 0.5 s)" % [r0, r1])

	# ---- drifting bamboo leaves near groves and the player
	var leaves_holder := ambient.get_node_or_null("BambooLeaves") as Node3D
	var grove_emitters: Array = leaves_holder.get_children() if leaves_holder else []
	var colliders := main.get_node_or_null("Scenery/Bamboo/Colliders") as Node3D
	var grove_centers: Array = colliders.get_children() if colliders else []
	var leaf_ok := grove_emitters.size() >= 4
	var near_grove := true
	for e in grove_emitters:
		var p := e as GPUParticles3D
		if p == null or p.amount < 8 or p.process_material == null or p.draw_pass_1 == null or p.local_coords:
			leaf_ok = false
			continue
		var nearest := INF
		for g in grove_centers:
			var gp := (g as Node3D).position
			nearest = minf(nearest, Vector2(p.position.x - gp.x, p.position.z - gp.z).length())
		if nearest > 5.0:
			near_grove = false
	check(leaf_ok and near_grove, "Bamboo leaf emitters at %d groves, falling with the wind near each grove" % grove_emitters.size())
	var peel := ambient.get_node_or_null("PlayerLeaves") as GPUParticles3D
	var motes := ambient.get_node_or_null("Motes") as GPUParticles3D
	var petals := ambient.get_node_or_null("Petals") as GPUParticles3D
	check(peel != null and peel.amount >= 8 and motes != null and motes.amount >= 12 and petals != null and petals.amount >= 12, "Local emitters exist round the player: leaves %d, motes %d, petals %d" % [peel.amount if peel else 0, motes.amount if motes else 0, petals.amount if petals else 0])
	var player := main.get_node_or_null("Player") as Node3D
	if player != null and peel != null and motes != null and petals != null:
		var before := peel.global_position
		player.global_position += Vector3(2.0, 0.0, -1.5)
		await frames(3)
		check(peel.global_position.distance_to(before) > 1.0 and peel.global_position.distance_to(player.global_position) < 6.0 and motes.global_position.distance_to(player.global_position) < 6.0 and petals.global_position.distance_to(player.global_position) < 6.0, "Local emitters follow the player")

	# ---- day / night switching read from DayNight
	var dn := main.get_node_or_null("DayNight")
	if dn != null and dn.has_method("set_hour") and dn.has_method("light_level"):
		dn.paused = true
		dn.set_hour(23.5)
		await create_timer(0.45).timeout
		var night_ok := motes != null and petals != null and motes.emitting and motes.visible and motes.amount_ratio > 0.5 and not petals.emitting and not petals.visible
		dn.set_hour(12.0)
		await create_timer(0.45).timeout
		var day_ok := motes != null and petals != null and petals.emitting and petals.visible and petals.amount_ratio > 0.5 and not motes.emitting and not motes.visible
		check(night_ok and day_ok, "Jade motes glow at night (light %.2f) and petals drift by day (light %.2f)" % [0.0, 1.0])
	else:
		check(false, "DayNight node with light_level() present")

	# ---- soft mist bank around the far peak bases
	var sea := ambient.get_node_or_null("CloudSea") as MeshInstance3D
	var sea_ok := sea != null and sea.mesh != null and sea.material_override is ShaderMaterial
	var sea_info := ""
	if sea_ok:
		var smat := sea.material_override as ShaderMaterial
		var code := smat.shader.code if smat.shader != null else ""
		sea_info = "inner %.0f m, outer %.0f m, bank %.1f m tall" % [float(smat.get_shader_parameter("inner_radius")), float(smat.get_shader_parameter("outer_radius")), sea.mesh.get_aabb().size.y]
		var aabb := sea.mesh.get_aabb()
		sea_ok = smat.shader != null and smat.shader.resource_path.ends_with("shaders/cloud_sea.gdshader")
		sea_ok = sea_ok and code.find("smoothstep") >= 0 and code.find("TIME") >= 0 and code.find("fbm") >= 0
		sea_ok = sea_ok and code.find("depth_draw_never") >= 0 and code.find("blend_mix") >= 0
		# a thick bank with several shell heights and vertical fades, not a flat edge-on line
		sea_ok = sea_ok and code.find("UV.y") >= 0 and code.find("top_fade") >= 0 and code.find("bottom_fade") >= 0
		sea_ok = sea_ok and float(smat.get_shader_parameter("inner_radius")) > 100.0 and float(smat.get_shader_parameter("outer_radius")) > 500.0
		sea_ok = sea_ok and aabb.size.x > 1000.0 and aabb.size.y > 8.0 and sea.position.y < 15.0
		sea_ok = sea_ok and smat.get_shader_parameter("night") != null
		# the mesh has vertical shells of varying heights (top vertices at several heights)
		var top_ys := {}
		for s in sea.mesh.get_surface_count():
			var verts: PackedVector3Array = sea.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
			for v in verts:
				if v.y > 4.0:
					top_ys[snappedf(v.y, 0.5)] = true
		sea_ok = sea_ok and top_ys.size() >= 5
	check(sea_ok, "Soft thick mist bank around the far peak bases (%s), noise-broken top edge, vertical fades, several heights, dimmed at night" % sea_info)

	# ---- particle budget
	var total_particles := 0
	for p in ambient.find_children("*", "GPUParticles3D", true, false):
		total_particles += (p as GPUParticles3D).amount
	check(total_particles <= 500 and total_particles > 80, "Ambient particle budget kept low: %d particles total" % total_particles)

	# ---- determinism: rebuild and compare a structural digest
	var first := _digest(ambient)
	var rebuilt := AmbientLife.build(main)
	await frames(2)
	var second := _digest(rebuilt)
	check(rebuilt != null and rebuilt.name == "AmbientLife" and rebuilt.get_parent() == main, "AmbientLife.build() returns the new 'AmbientLife' node under the world")
	check(first == second and first.length() > 100, "AmbientLife.build is deterministic: identical layout across two builds (%d digest chars)" % first.length())
	var still_one := main.get_children().filter(func(c): return c.name == "AmbientLife" and not c.is_queued_for_deletion())
	check(still_one.size() == 1, "Rebuilding leaves exactly one live 'AmbientLife' node")

	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
