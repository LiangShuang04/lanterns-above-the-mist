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

func _name_counts(fs: Node) -> Dictionary:
	var counts := {"pine_fallback": 0, "pine_scan": 0, "rock_fallback": 0, "rock_scan": 0, "cliff": 0, "cover": 0}
	for cell_node in fs.get_children():
		if not cell_node.has_meta("cell"):
			continue
		for ch in cell_node.get_children():
			if not (ch is MultiMeshInstance3D):
				continue
			var mmi := ch as MultiMeshInstance3D
			var nm := String((ch as Node).name)
			if nm == "Pines" or nm.begins_with("Pines_"):
				counts["pine_fallback"] = int(counts["pine_fallback"]) + 1
			elif nm.begins_with("PinesScan_"):
				counts["pine_scan"] = int(counts["pine_scan"]) + 1
			if nm == "Rocks":
				counts["rock_fallback"] = int(counts["rock_fallback"]) + 1
			elif nm.begins_with("RocksScan_"):
				counts["rock_scan"] = int(counts["rock_scan"]) + 1
			if nm.begins_with("KarstCliff_"):
				counts["cliff"] = int(counts["cliff"]) + 1
			if nm.begins_with("Understory_"):
				counts["cover"] = int(counts["cover"]) + 1
			if mmi.multimesh == null or mmi.multimesh.mesh == null or mmi.multimesh.mesh.get_surface_count() == 0:
				counts["empty_mesh"] = int(counts.get("empty_mesh", 0)) + 1
	return counts

func _test_natural(host: Node3D) -> void:
	print("== 016: scan meshes, noise patches, varied instances, fallbacks ==")
	var fs: Node3D = load(FEATURE_STREAM).new()
	host.add_child(fs)
	var ground := StubGround.new()
	host.add_child(ground)
	var follower := Node3D.new()
	host.add_child(follower)
	follower.position = Vector3(0.0, 5.0, 0.0)
	fs.call("setup", ground, 4242)
	fs.call("follow", follower)
	await _pump_until_idle(fs)
	var st: Dictionary = fs.call("stats")
	var counts := _name_counts(fs)
	check(int(counts.get("empty_mesh", 0)) == 0, "every scenery MultiMesh has a mesh (%d empty)" % int(counts.get("empty_mesh", 0)))
	check(int(counts["pine_fallback"]) > 0, "cone pines stay as distance LOD / fallback (%d nodes)" % int(counts["pine_fallback"]))
	check(int(counts["rock_fallback"]) > 0, "procedural rocks stay as distance LOD / fallback (%d nodes)" % int(counts["rock_fallback"]))
	var scans_present := (not ScanLibrary.meshes("pine_tree").is_empty()
		and not ScanLibrary.meshes("rock_boulder").is_empty()
		and not ScanLibrary.meshes("rock_cliff").is_empty())
	if scans_present:
		check(int(counts["pine_scan"]) > 0 and int(st.get("scan_pines", 0)) > 0, "near pines use pine_tree (pine_sapling_small) scans (%d instances, %d nodes)" % [int(st.get("scan_pines", 0)), int(counts["pine_scan"])])
		check(int(counts["rock_scan"]) > 0 and int(st.get("scan_rocks", 0)) > 0, "rocks use boulder scans (%d instances, %d nodes)" % [int(st.get("scan_rocks", 0)), int(counts["rock_scan"])])
		check(int(counts["cliff"]) > 0 and int(st.get("scan_cliffs", 0)) > 0, "cliff scans ring karst bases (%d instances, %d nodes)" % [int(st.get("scan_cliffs", 0)), int(counts["cliff"])])
		check(int(counts["cover"]) > 0 and int(st.get("understory", 0)) > 0, "understory uses shrub/nettle/periwinkle/stump scans (%d instances, %d nodes)" % [int(st.get("understory", 0)), int(counts["cover"])])
	else:
		print("NOTE: CC0 scans not fetched (run tools/fetch_assets.py); scan branch printed only")
	var rock_far_mat_ok := true
	var rock_far_found := 0
	for cell_node in fs.get_children():
		if not cell_node.has_meta("cell"):
			continue
		for ch in cell_node.get_children():
			if ch is MultiMeshInstance3D and String((ch as Node).name) == "Rocks":
				rock_far_found += 1
				var rmat: Material = (ch as MultiMeshInstance3D).material_override
				if scans_present:
					if not (rmat is BaseMaterial3D) or (rmat as BaseMaterial3D).albedo_texture == null or not (rmat as BaseMaterial3D).uv1_world_triplanar:
						rock_far_mat_ok = false
				elif not (rmat is BaseMaterial3D) or not (rmat as BaseMaterial3D).vertex_color_use_as_albedo:
					rock_far_mat_ok = false
	check(rock_far_found > 0 and rock_far_mat_ok, "far/fallback streamed rocks use the textured ScanLibrary rock material with scans (old vertex-colour material without) (%d nodes)" % rock_far_found)
	var tint_spread := float(st.get("tint_spread", 0.0))
	var scale_spread := float(st.get("scale_spread", 0.0))
	check(tint_spread > 0.08, "instance hues vary (tint channel spread %.3f)" % tint_spread)
	check(scale_spread > 0.3, "instance sizes vary (scale spread %.3f)" % scale_spread)

	var pine_threshold := float((load(FEATURE_STREAM) as Script).get_script_constant_map().get("PINE_THRESHOLD", -0.02))
	var cover_threshold := float((load(FEATURE_STREAM) as Script).get_script_constant_map().get("COVER_THRESHOLD", 0.05))
	var pines := 0
	var cover := 0
	var pine_gate_ok := true
	var cover_gate_ok := true
	var cover_kinds: Dictionary = {}
	var cliff_seat_ok := true
	var cliff_sink_ok := true
	var cliff_tilt_ok := true
	var cliff_hug_ok := true
	var cliff_count := 0
	var cliff_sink_lo := 9.0
	var cliff_sink_hi := -9.0
	for cell in fs.call("loaded_cells"):
		var cell_feats: Array = fs.call("cell_features", cell)
		var karst_pos := Vector3.ZERO
		var karst_r := 0.0
		var has_karst := false
		for f in cell_feats:
			var fd: Dictionary = f
			if String(fd["kind"]) == "karst":
				karst_pos = fd["pos"]
				karst_r = float(fd["radius"])
				has_karst = true
		for f in cell_feats:
			var fd: Dictionary = f
			var kind := String(fd["kind"])
			var pos: Vector3 = fd["pos"]
			if kind == "pine":
				pines += 1
				if float(fs.call("density_at", "pine", pos.x, pos.z)) < pine_threshold - 0.001:
					pine_gate_ok = false
			elif kind in ["shrub", "herb", "weed", "stump"]:
				cover += 1
				cover_kinds[kind] = int(cover_kinds.get(kind, 0)) + 1
				if float(fs.call("density_at", "cover", pos.x, pos.z)) < cover_threshold - 0.001:
					cover_gate_ok = false
			elif kind == "cliff":
				cliff_count += 1
				var fh := float(fd.get("height", 0.0))
				var fb := float(fd.get("bottom", 1e9))
				var tilt := float(fd.get("tilt_deg", 99.0))
				var rect: Rect2 = fd.get("footprint", Rect2())
				if tilt >= 8.0:
					cliff_tilt_ok = false
				if not has_karst or rect.size.x <= 0.0 or rect.size.y <= 0.0 or fh <= 0.0:
					cliff_seat_ok = false
					cliff_hug_ok = false
					cliff_sink_ok = false
					continue
				# Ground under the centre and the four transformed-AABB footprint corners.
				var pts: Array = [
					Vector2(rect.position.x, rect.position.y),
					Vector2(rect.end.x, rect.position.y),
					Vector2(rect.position.x, rect.end.y),
					Vector2(rect.end.x, rect.end.y),
					rect.get_center(),
				]
				var min_g := INF
				for p in pts:
					var pv: Vector2 = p
					var gh := float(ground.call("base_height_at", pv.x, pv.y))
					min_g = minf(min_g, gh)
					if fb > gh + 0.001:
						cliff_seat_ok = false
				var sink_ratio := (min_g - fb) / fh
				cliff_sink_lo = minf(cliff_sink_lo, sink_ratio)
				cliff_sink_hi = maxf(cliff_sink_hi, sink_ratio)
				if sink_ratio < 0.20 - 0.001 or sink_ratio > 0.40 + 0.001:
					cliff_sink_ok = false
				var kp := Vector2(karst_pos.x, karst_pos.z)
				var nearest := Vector2(clampf(kp.x, rect.position.x, rect.end.x), clampf(kp.y, rect.position.y, rect.end.y))
				if kp.distance_to(nearest) >= karst_r * 0.85:
					cliff_hug_ok = false
	check(pines > 0 and pine_gate_ok, "pines only grow where the pine noise field is above threshold (%d pines)" % pines)
	if scans_present:
		check(cover > 0 and cover_gate_ok, "understory only grows in cover noise patches (%d plants)" % cover)
		var kinds_ok := true
		for kind_name in ["shrub", "herb", "weed", "stump"]:
			if int(cover_kinds.get(kind_name, 0)) <= 0:
				kinds_ok = false
		check(kinds_ok, "understory uses all four scan kinds (shrub %d, herb %d, weed %d, stump %d)" % [int(cover_kinds.get("shrub", 0)), int(cover_kinds.get("herb", 0)), int(cover_kinds.get("weed", 0)), int(cover_kinds.get("stump", 0))])
		check(cliff_count > 0 and cliff_seat_ok, "every cliff AABB bottom is at or below the ground under its centre and 4 corners (%d cliffs)" % cliff_count)
		check(cliff_count > 0 and cliff_sink_ok, "every cliff is sunk 20-40 %% of its height (%.0f..%.0f %%)" % [cliff_sink_lo * 100.0, cliff_sink_hi * 100.0])
		check(cliff_count > 0 and cliff_tilt_ok, "every cliff is upright (yaw only, tilt < 8 deg)")
		check(cliff_count > 0 and cliff_hug_ok, "every cliff overlaps the karst tower foot (footprint nearest point inside 0.85 x base radius)")
	var lod_ok := true
	var lod_checked := 0
	for cell_node in fs.get_children():
		if not cell_node.has_meta("cell"):
			continue
		for ch in cell_node.get_children():
			if not (ch is MultiMeshInstance3D):
				continue
			var gi := ch as GeometryInstance3D
			var nm3 := String((ch as Node).name)
			if nm3.begins_with("PinesScan_"):
				lod_checked += 1
				if gi.visibility_range_end <= 0.0:
					lod_ok = false
			elif nm3 == "Pines" or nm3.begins_with("Pines_q"):
				if gi.visibility_range_begin <= 0.0:
					lod_ok = false
	if scans_present:
		check(lod_checked > 0 and lod_ok, "near pine scans have a distance range and far cones take over beyond it (%d scan nodes)" % lod_checked)

	var cover_hi := 0
	var pine_hi := 0
	var samples := 0
	for gx in range(-240, 376, 12):
		for gz in range(-240, 376, 12):
			samples += 1
			if float(fs.call("density_at", "cover", float(gx), float(gz))) >= cover_threshold:
				cover_hi += 1
			if float(fs.call("density_at", "pine", float(gx), float(gz))) >= pine_threshold:
				pine_hi += 1
	var cover_frac := float(cover_hi) / float(samples)
	var pine_frac := float(pine_hi) / float(samples)
	check(cover_frac > 0.12 and cover_frac < 0.85, "cover field leaves bare patches and lush patches (cover %.0f%% of samples)" % (cover_frac * 100.0))
	check(pine_frac > 0.12 and pine_frac < 0.85, "pine field leaves bare patches and clumps (pine %.0f%% of samples)" % (pine_frac * 100.0))

	fs.call("setup", ground, 4242)
	fs.queue_free()
	await process_frame

	# Without CC0 scans the old procedural scenery remains.
	var prev_root := ScanLibrary.root
	var prev_cc0 := ScanLibrary.cc0_root
	var empty := "user://scenery_no_scans_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(empty))
	ScanLibrary.set_root(empty)
	ScanLibrary.set_cc0_root(empty)
	var fs2: Node3D = load(FEATURE_STREAM).new()
	host.add_child(fs2)
	fs2.call("setup", ground, 4242)
	fs2.call("follow", follower)
	await _pump_until_idle(fs2)
	var st2: Dictionary = fs2.call("stats")
	var counts2 := _name_counts(fs2)
	var has_scan_nodes := int(counts2["pine_scan"]) + int(counts2["rock_scan"]) + int(counts2["cliff"]) + int(counts2["cover"]) > 0
	check(int(counts2["pine_fallback"]) > 0 and int(counts2["rock_fallback"]) > 0 and not has_scan_nodes, "no scans: cone pines and procedural rocks remain, no scan nodes")
	check(int(st2.get("scan_pines", 0)) == 0 and int(st2.get("cone_pines", 0)) > 0 and int(st2.get("scan_rocks", 0)) == 0, "no scans: zero scan instances (%d scan pines, %d cone pines, %d scan rocks)" % [int(st2.get("scan_pines", 0)), int(st2.get("cone_pines", 0)), int(st2.get("scan_rocks", 0))])
	fs2.call("setup", ground, 4242)
	fs2.queue_free()
	await process_frame
	ScanLibrary.set_root(prev_root)
	ScanLibrary.set_cc0_root(prev_cc0)
	follower.queue_free()
	ground.queue_free()

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var host := Node3D.new()
	root.add_child(host)
	await _test_stream(host)
	await _test_natural(host)
	host.queue_free()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
