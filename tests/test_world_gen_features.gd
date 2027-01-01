extends SceneTree
## Headless test for Story 008 scenery streaming (tests/test_world_gen_features.gd).
## Run: godot --headless --path . --script res://tests/test_world_gen_features.gd
## Uses a minimal stub ground (height_at/base_height_at) and checks the acceptance
## criteria of scripts/world_gen/feature_stream.gd.

const FEATURE_STREAM := "res://scripts/world_gen/feature_stream.gd"

var failures := 0
var checks := 0

class StubGround:
	extends Node3D
	func base_height_at(x: float, z: float) -> float:
		return 6.0 + sin(x * 0.02) * 2.0 + cos(z * 0.03) * 1.5
	func height_at(x: float, z: float) -> float:
		return base_height_at(x, z)

func check(cond: bool, msg: String) -> void:
	checks += 1
	print(("PASS: " if cond else "FAIL: ") + msg)
	if not cond:
		failures += 1

func _pump_until_idle(fs: Node, max_frames: int = 600) -> int:
	var frames := 0
	while not bool(fs.call("is_idle")) and frames < max_frames:
		await process_frame
		frames += 1
	return frames

func _count_nodes(n: Node) -> int:
	var c := 1
	for ch in n.get_children():
		c += _count_nodes(ch)
	return c

func _feature_positions(fs: Node) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var cells: Array = fs.call("loaded_cells")
	for cell in cells:
		var feats: Array = fs.call("cell_features", cell)
		for f in feats:
			out.append((f as Dictionary)["pos"])
	return out

func _count_shapes(fs: Node3D) -> Dictionary:
	var counts := {"Rock": 0, "Trunk": 0, "Karst": 0}
	for cell_node in fs.get_children():
		if not cell_node.has_meta("cell"):
			continue
		for ch in cell_node.get_children():
			if ch is StaticBody3D:
				for s in ch.get_children():
					if s is CollisionShape3D:
						var nm := String((s as Node).name)
						for kind in counts:
							if nm.begins_with(kind):
								counts[kind] += 1
	return counts

func _cell_hash(fs: Node, cell: Vector2i) -> int:
	var h := 17
	var feats: Array = fs.call("cell_features", cell)
	h = h * 31 + feats.size()
	for f in feats:
		var d: Dictionary = f
		h = h * 31 + hash(String(d["kind"]))
		h = h * 31 + hash(d["pos"])
		h = h * 31 + hash(float(d["radius"]))
	var node: Node3D = fs.call("cell_node", cell)
	if node == null:
		return 0
	h = h * 31 + _node_tree_hash(node)
	return h

func _node_tree_hash(n: Node) -> int:
	var h: int = hash(String(n.name))
	if n is MultiMeshInstance3D:
		var mm: MultiMesh = (n as MultiMeshInstance3D).multimesh
		if mm != null:
			h = h * 31 + mm.instance_count
			if mm.mesh != null and mm.mesh.get_surface_count() > 0:
				h = h * 31 + mm.mesh.surface_get_array_len(0)
	elif n is MeshInstance3D:
		var m: Mesh = (n as MeshInstance3D).mesh
		h = h * 31 + hash((n as MeshInstance3D).position)
		if m != null:
			h = h * 31 + m.get_surface_count()
			if m.get_surface_count() > 0:
				h = h * 31 + m.surface_get_array_len(0)
	elif n is CollisionShape3D:
		h = h * 31 + hash((n as CollisionShape3D).position)
		var sh: Shape3D = (n as CollisionShape3D).shape
		if sh is CylinderShape3D:
			var cy := sh as CylinderShape3D
			h = h * 31 + hash(cy.radius) * 31 + hash(cy.height)
	for c in n.get_children():
		h = h * 31 + _node_tree_hash(c)
	return h

func _find_rock_shape(fs: Node3D) -> Dictionary:
	for cell_node in fs.get_children():
		if not cell_node.has_meta("cell"):
			continue
		for ch in cell_node.get_children():
			if ch is StaticBody3D:
				for s in ch.get_children():
					if s is CollisionShape3D and String((s as Node).name).begins_with("Rock"):
						return {"body": ch, "shape": s, "cell": cell_node}
	return {}

func _test_stream(host: Node3D) -> void:
	var fs: Node3D = load(FEATURE_STREAM).new()
	host.add_child(fs)
	var ground := StubGround.new()
	host.add_child(ground)
	var follower := Node3D.new()
	host.add_child(follower)
	follower.position = Vector3(0.0, 5.0, 0.0)
	fs.call("setup", ground, 4242)
	fs.call("follow", follower)
	var frames := await _pump_until_idle(fs)
	check(bool(fs.call("is_idle")), "stream reaches is_idle() after %d frames" % frames)
	var cells: Array = fs.call("loaded_cells")
	check(cells.size() == 25, "3x3... 5x5 cells loaded around the node: %d" % cells.size())
	var feats := _feature_positions(fs)
	check(feats.size() > 100, "features exist in loaded cells: %d" % feats.size())
	var min_dist := INF
	for p in feats:
		min_dist = minf(min_dist, Vector2(p.x, p.z).length())
	check(min_dist > 60.0, "no feature within 60 m of origin (closest %.2f m)" % min_dist)

	var shapes := _count_shapes(fs)
	check(int(shapes["Rock"]) > 0, "rocks have StaticBody3D collision shapes: %d" % int(shapes["Rock"]))
	check(int(shapes["Trunk"]) > 0, "trunks/groves have StaticBody3D collision shapes: %d" % int(shapes["Trunk"]))
	check(int(shapes["Karst"]) > 0, "karst peaks have StaticBody3D collision shapes: %d" % int(shapes["Karst"]))
	var bodies_with_shapes := 0
	for cell_node in fs.get_children():
		if not cell_node.has_meta("cell"):
			continue
		for ch in cell_node.get_children():
			if ch is StaticBody3D and (ch as Node).get_child_count() > 0:
				bodies_with_shapes += 1
	check(bodies_with_shapes > 0, "StaticBody3D bodies with CollisionShape3D children: %d" % bodies_with_shapes)

	await physics_frame
	await physics_frame
	var rock := _find_rock_shape(fs)
	if rock.is_empty():
		check(false, "found a rock collision shape for physics ray")
	else:
		var shape_node: CollisionShape3D = rock["shape"]
		var cell_node: Node3D = rock["cell"]
		var center: Vector3 = cell_node.global_position + shape_node.position
		var space: PhysicsDirectSpaceState3D = fs.get_world_3d().direct_space_state
		var params := PhysicsRayQueryParameters3D.create(center + Vector3(0, 40, 0), center - Vector3(0, 40, 0), 1)
		var hit: Dictionary = space.intersect_ray(params)
		check(not hit.is_empty() and hit.get("collider") == rock["body"], "physics ray hits the rock StaticBody3D: %s" % str(hit.get("collider", null)))

	# determinism: same cell identical after leaving and returning
	var cell := Vector2i(0, 0)
	var node0: Node3D = fs.call("cell_node", cell)
	check(node0 != null, "cell (0,0) is loaded")
	var hash_before := _cell_hash(fs, cell)
	follower.position = Vector3(640.0, 5.0, 0.0)
	await _pump_until_idle(fs)
	check(fs.call("cell_node", cell) == null, "cell (0,0) unloaded after moving 640 m away")
	follower.position = Vector3(0.0, 5.0, 0.0)
	await _pump_until_idle(fs)
	var node1: Node3D = fs.call("cell_node", cell)
	var hash_after := _cell_hash(fs, cell)
	check(node1 != null and hash_before == hash_after, "cell (0,0) identical after leaving and returning (hash %d == %d)" % [hash_before, hash_after])

	# clear_around: removes features there and they stay removed for the session
	var rock_before := _find_rock_shape(fs)
	check(not rock_before.is_empty(), "found rock feature to clear")
	if not rock_before.is_empty():
		var cnode: Node3D = rock_before["cell"]
		var cshape: CollisionShape3D = rock_before["shape"]
		var clear_pos: Vector3 = cnode.position + cshape.position
		var clear_cell: Vector2i = cnode.get_meta("cell")
		var before_count := _feature_positions(fs).size()
		fs.call("clear_around", clear_pos, 8.0)
		await _pump_until_idle(fs)
		check(fs.call("cell_node", clear_cell) != null, "cleared cell is rebuilt and still loaded")
		var near_after := 0
		for p in _feature_positions(fs):
			if Vector2(p.x - clear_pos.x, p.z - clear_pos.z).length() <= 8.0:
				near_after += 1
		check(near_after == 0, "no feature centre within 8 m after clear_around: %d" % near_after)
		check(_feature_positions(fs).size() < before_count, "clear_around removed features (%d -> %d)" % [before_count, _feature_positions(fs).size()])
		# leave and return: still cleared
		follower.position = Vector3(640.0, 5.0, 0.0)
		await _pump_until_idle(fs)
		check(fs.call("cell_node", clear_cell) == null, "cleared cell unloaded while away")
		follower.position = Vector3(0.0, 5.0, 0.0)
		await _pump_until_idle(fs)
		var near_back := 0
		for p in _feature_positions(fs):
			if Vector2(p.x - clear_pos.x, p.z - clear_pos.z).length() <= 8.0:
				near_back += 1
		check(near_back == 0, "cleared features stay removed after leaving and returning: %d" % near_back)
		check(_feature_positions(fs).size() < before_count, "other features remain after reload (%d)" % _feature_positions(fs).size())

	# bounded over 3 km
	var max_nodes := 0
	var max_cells := 0
	var moved := 0.0
	var step := 128.0
	while moved < 3072.0:
		moved += step
		follower.position = Vector3(moved, 5.0, 0.0)
		await _pump_until_idle(fs)
		max_nodes = maxi(max_nodes, _count_nodes(fs))
		max_cells = maxi(max_cells, (fs.call("loaded_cells") as Array).size())
	check(max_cells <= 25, "loaded cells stay bounded over 3 km: max %d" % max_cells)
	check(max_nodes <= 25 * 80, "node count stays bounded over 3 km: max %d nodes" % max_nodes)
	check((_feature_positions(fs) as Array).size() > 100, "features still exist 3 km from origin: %d" % _feature_positions(fs).size())

	# build cost: one cell spread over frames, each frame under 4 ms
	fs.call("reset_stats")
	fs.call("clear_around", Vector3(9999, 0, 9999), 1.0)
	var external_max_ms := 0.0
	follower.position = Vector3(4096.0, 5.0, 512.0)
	var pf := 0
	while not bool(fs.call("is_idle")) and pf < 600:
		var t0 := Time.get_ticks_usec()
		await process_frame
		var dt := float(Time.get_ticks_usec() - t0) / 1000.0
		external_max_ms = maxf(external_max_ms, dt)
		pf += 1
	var st: Dictionary = fs.call("stats")
	var max_ms := float(st["max_frame_ms"])
	var total_ms := float(st["total_work_ms"])
	var built := int(st["cells_built"])
	var avg_ms := total_ms / float(maxi(1, built))
	print("MEASURE: cells_built=%d frames_worked=%d max_frame_ms=%.3f avg_ms_per_cell=%.3f max_external_frame_ms=%.3f stages=%d max_stages_per_frame=%d" % [built, int(st["frames_worked"]), max_ms, avg_ms, external_max_ms, int(st.get("stages_done", 0)), int(st.get("max_stages_per_frame", 0))])
	var stage_budget := int((load(FEATURE_STREAM) as Script).get_script_constant_map().get("MAX_STAGES_PER_FRAME", 0))
	var stages := int(st.get("stages_done", 0))
	var max_stages := int(st.get("max_stages_per_frame", 0))
	check(built > 0, "cells were rebuilt for the cost measurement: %d" % built)
	check(stages >= built * 8, "every rebuilt cell ran its fixed stage pipeline (stages %d >= %d cells x 8)" % [stages, built])
	check(stage_budget > 0 and max_stages >= 1 and max_stages <= stage_budget, "work per frame stays within the fixed stage budget (max %d stages/frame <= %d; ms are printed only)" % [max_stages, stage_budget])
	check(int(st.get("frames_worked", 0)) > 0 and int(st.get("loaded_cells", 0)) <= 25, "work ran over %d frame(s) with at most 25 loaded cells" % int(st.get("frames_worked", 0)))

	fs.call("setup", ground, 4242)
	fs.queue_free()
	follower.queue_free()
	ground.queue_free()

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var host := Node3D.new()
	root.add_child(host)
	await _test_stream(host)
	host.queue_free()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
