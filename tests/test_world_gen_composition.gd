extends SceneTree
## Integration & composition evidence for the misty xianxia mountain meadow prototype
## (tests/test_world_gen_composition.gd).
## Run: godot --headless --path . --script res://tests/test_world_gen_composition.gd
## Loads scenes/world_gen/prototype.tscn on a fresh slot and checks:
##  - AC-1: prototype creates feature_stream.gd, water.gd and nav_tiles.gd and follows the
##    player; streamed scenery has solid collision (rock and karst base).
##  - AC-2: spawn-only static features are gone from ground.gd; near grass/fern cover stays;
##    rocks/groves/pines/karst are asserted against feature_stream; rock budget near spawn
##    is not weakened (feature_stream excludes 60 m).
##  - AC-3: dig / raise / place_block / remove_block notify feature_stream.clear_around and
##    nav_tiles.dirty.
##  - AC-4: at least 3 karst peaks between 90 and 300 m for seed 1337.
##  - AC-5: after ground.shift_origin, streamed scenery, its collision, nav regions and the
##    water plane (and its waves) still line up with the ground.
##  - AC-6: digging under/into a feature clears/drops it; navigation tiles are re-baked.

const TIMEOUT := 600.0

var failures := 0
var checks := 0

class SpyModule:
	extends Node
	var clears: Array = []
	var dirties: Array = []
	func clear_around(pos: Vector3, radius: float) -> void:
		clears.append([pos, radius])
	func dirty(pos: Vector3, radius: float) -> void:
		dirties.append([pos, radius])

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("World gen composition tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	checks += 1
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame

func _luma(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b

func _saturation(c: Color) -> float:
	var hi := maxf(c.r, maxf(c.g, c.b))
	var lo := minf(c.r, minf(c.g, c.b))
	return 0.0 if hi <= 0.0001 else (hi - lo) / hi

## Sums instance_count over every rock MultiMeshInstance3D in the scene (works headless:
## instance_count is CPU-side data; transforms are GPU-only and read as identity headless).
func _scene_rock_multimesh_instances(ground: Node3D) -> int:
	var total := 0
	for node in ground.find_children("*", "MultiMeshInstance3D", true, false):
		var mmi := node as MultiMeshInstance3D
		if mmi == null or mmi.multimesh == null:
			continue
		var nm := String(mmi.name)
		if nm.contains("rock_07") or nm.contains("rock_moss") or nm.contains("boulder"):
			total += mmi.multimesh.instance_count
	return total

## Audits the VoxelInstancer rock layers: their slope restriction (generator) and the
## number of rock instances in every loaded 16 m block intersecting radius of spawn.
func _instancer_rock_audit(ground: Node3D, radius: float) -> Dictionary:
	var out := {"items": {}, "count": 0, "slope_ok": true}
	var inst = ground.get("instancer")
	if inst == null:
		out["slope_ok"] = false
		return out
	var lib: VoxelInstanceLibrary = inst.get_library()
	var rock_ids: Array[int] = []
	for id in lib.get_all_item_ids():
		var item = lib.get_item(id)
		if item == null:
			continue
		var nm := String(item.get_item_name())
		if nm == "":
			nm = String(item.resource_name)
		if nm in ["rock_07", "rock_moss", "boulder"]:
			rock_ids.append(id)
			var gen: VoxelInstanceGenerator = item.get_generator()
			var min_slope := 0.0
			var max_slope := 90.0
			if gen != null:
				min_slope = gen.get_min_slope_degrees()
				max_slope = gen.get_max_slope_degrees()
			out["items"][nm] = {"id": id, "min_slope_deg": min_slope, "max_slope_deg": max_slope}
			if min_slope < 30.0:
				out["slope_ok"] = false
	if rock_ids.is_empty():
		out["slope_ok"] = false
		return out
	var block := 16.0
	for gx in range(-4, 4):
		for gz in range(-4, 4):
			var wx := float(gx) * block + block * 0.5
			var wz := float(gz) * block + block * 0.5
			if Vector2(wx, wz).length() > radius + block:
				continue
			var wy: float = float(ground.call("base_height_at", wx, wz)) + 1.0
			for id in rock_ids:
				var infos: Dictionary = inst.debug_get_block_infos(Vector3(wx, wy, wz), id)
				if infos.is_empty() or not bool(infos.get("allocated", false)):
					continue
				var gp: Vector3 = Vector3(infos.get("grid_position", Vector3i.ZERO)) * block
				var aabb: AABB = infos.get("aabb", AABB())
				var nearest := Vector2(clampf(0.0, gp.x, gp.x + aabb.size.x), clampf(0.0, gp.z, gp.z + aabb.size.z))
				if nearest.length() > radius:
					continue
				var arr: Array = infos.get("instances", [])
				out["count"] = int(out["count"]) + arr.size()
	return out

func _await_stream_idle(fs: Node, max_frames: int = 1800) -> bool:
	var n := 0
	while n < max_frames:
		if bool(fs.call("is_idle")):
			return true
		await process_frame
		n += 1
	return bool(fs.call("is_idle"))

func _await_nav_baked(nav: Node, logical_pos: Vector3, max_frames: int = 1800) -> bool:
	for i in range(max_frames):
		if bool(nav.call("is_baked_at", logical_pos)):
			return true
		await physics_frame
	return bool(nav.call("is_baked_at", logical_pos))

func _collect_features(fs: Node) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for cell in fs.call("loaded_cells"):
		for f in fs.call("cell_features", cell):
			out.append(f as Dictionary)
	return out

func _features_of(features: Array[Dictionary], kind: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for f in features:
		if String(f.get("kind", "")) == kind:
			out.append(f)
	return out

## Greedy XZ clustering of feature positions (returns [{pos: Vector2, count: int}]).
func _cluster_xz(features: Array[Dictionary], link_dist: float) -> Array[Dictionary]:
	var pts: Array[Vector2] = []
	for f in features:
		var p: Vector3 = f["pos"]
		pts.append(Vector2(p.x, p.z))
	var used: Array[bool] = []
	used.resize(pts.size())
	used.fill(false)
	var out: Array[Dictionary] = []
	for i in pts.size():
		if used[i]:
			continue
		var members: Array[int] = [i]
		used[i] = true
		var head := 0
		while head < members.size():
			var a := pts[members[head]]
			head += 1
			for j in range(i + 1, pts.size()):
				if used[j]:
					continue
				if a.distance_to(pts[j]) <= link_dist:
					used[j] = true
					members.append(j)
		var sum := Vector2.ZERO
		for m in members:
			sum += pts[m]
		out.append({"pos": sum / float(members.size()), "count": members.size()})
	return out

func _find_cell_child(fs: Node, kind_name: String) -> Dictionary:
	for cell in fs.call("loaded_cells"):
		var node: Node3D = fs.call("cell_node", cell)
		if node == null:
			continue
		var child := node.get_node_or_null(kind_name)
		if child != null:
			return {"cell": cell, "node": node, "child": child}
	return {}

func _test_composition(scene: Node3D, ground: Node3D, player: CharacterBody3D) -> Dictionary:
	var fs: Node3D = scene.get("feature_stream") as Node3D
	var water: Node3D = scene.get("water") as Node3D
	var nav: Node3D = scene.get("nav_tiles") as Node3D
	check(fs != null and fs.get_script() != null and String(fs.get_script().resource_path).ends_with("feature_stream.gd"), "AC-1: prototype creates scripts/world_gen/feature_stream.gd")
	check(water != null and water.get_script() != null and String(water.get_script().resource_path).ends_with("water.gd"), "AC-1: prototype creates scripts/world_gen/water.gd")
	check(nav != null and nav.get_script() != null and String(nav.get_script().resource_path).ends_with("nav_tiles.gd"), "AC-1: prototype creates scripts/world_gen/nav_tiles.gd")
	if fs == null or water == null or nav == null:
		return {}
	check(fs.get("_follow") == player, "AC-1: feature_stream follows the player")
	check(water.get("_target") == player, "AC-1: water follows the player")
	check(nav.get("_follow") == player, "AC-1: nav_tiles follows the player")
	var idle_ok := await _await_stream_idle(fs)
	check(idle_ok, "feature_stream reaches is_idle() around spawn (%d cells)" % (fs.call("loaded_cells") as Array).size())
	var features := _collect_features(fs)
	var rocks := _features_of(features, "rock")
	var pines := _features_of(features, "pine")
	var groves_raw := _features_of(features, "grove")
	var karsts := _features_of(features, "karst")
	var summary: Dictionary = ground.call("composition_summary")
	var spawn_base: float = float(ground.call("base_height_at", 0.0, 0.0))
	print("feature_stream summary: rocks=%d pines=%d grove_stalks=%d karsts=%d cells=%d" % [rocks.size(), pines.size(), groves_raw.size(), karsts.size(), (fs.call("loaded_cells") as Array).size()])
	print("ground near summary: grass_30=%d fern_30=%d grass_cover=%.2f" % [int(summary.grass_30), int(summary.fern_30), float(summary.grass_cover_fraction_24)])

	print("== AC-1/AC-2: rock budget near spawn across ALL sources (feature_stream excludes 60 m) ==")
	var mesh_rocks: Dictionary = summary.get("rock_audit", {})
	var scene_mesh_total := _scene_rock_multimesh_instances(ground)
	var inst_rocks := _instancer_rock_audit(ground, 60.0)
	print("mesh rocks within 60 m: %s (scene rock MultiMesh instances %d)" % [str(mesh_rocks), scene_mesh_total])
	print("instancer rocks within 60 m: %s" % str(inst_rocks))
	check(not mesh_rocks.is_empty() and scene_mesh_total == int(mesh_rocks.get("meta_total", -1)), "every near-meadow rock MultiMesh instance is counted (scene %d, audit %d)" % [scene_mesh_total, int(mesh_rocks.get("meta_total", -1))])
	check(bool(inst_rocks.slope_ok), "every VoxelInstancer rock layer is restricted to slopes >= 30 deg (%s)" % str(inst_rocks.items))
	var fs_near_60 := 0
	var fs_min_dist := INF
	for f in features:
		var p: Vector3 = f["pos"]
		var dist := Vector2(p.x, p.z).length()
		fs_min_dist = minf(fs_min_dist, dist)
		if dist <= 60.0:
			fs_near_60 += 1
	check(fs_near_60 == 0 and fs_min_dist > 60.0, "feature_stream places no scenery within 60 m of spawn (closest %.1f m)" % fs_min_dist)
	var large_total := int(mesh_rocks.get("large_60", 999999)) + int(inst_rocks.count) + fs_near_60
	check(int(mesh_rocks.get("total_60", 0)) + int(inst_rocks.count) > 0, "rock sources found (mesh %d, instancer %d)" % [int(mesh_rocks.get("total_60", 0)), int(inst_rocks.count)])
	check(large_total <= 6, "at most 6 rocks larger than 0.6 m within 60 m of spawn across ALL sources (mesh large %d + instancer %d + streamed %d = %d)" % [int(mesh_rocks.get("large_60", 999999)), int(inst_rocks.count), fs_near_60, large_total])
	check(rocks.size() >= 20, "streamed rock clusters are populated (%d rocks across loaded cells)" % rocks.size())
	var rock_clusters := {}
	var rock_cluster_count := 0
	var rocks_in_clusters := 0
	for cell in fs.call("loaded_cells"):
		var cell_feats := _features_of(_as_feature_dicts(fs.call("cell_features", cell)), "rock")
		if cell_feats.is_empty():
			continue
		var clusters := _cluster_xz(cell_feats, 7.0)
		rock_clusters[cell] = clusters.size()
		rock_cluster_count += clusters.size()
		for cl in clusters:
			if int(cl.count) >= 2:
				rocks_in_clusters += int(cl.count)
	check(rock_cluster_count >= 4, "large rocks are gathered in clusters (%d clusters)" % rock_cluster_count)
	check(rocks_in_clusters >= 20, "cluster rocks placed (%d rocks in multi-rock clusters)" % rocks_in_clusters)
	var rock_node_present := not _find_cell_child(fs, "Rocks").is_empty()
	check(rock_node_present, "rock MultiMeshes exist under feature_stream cells")

	print("== AC-2: grass dominant cover, ferns in patches (near cover stays in ground.gd) ==")
	check(int(summary.grass_30) >= 2000, "near grass is dense (%d within 30 m, %.2f per m2)" % [int(summary.grass_30), float(summary.grass_density_30)])
	check(float(summary.grass_cover_fraction_24) >= 0.95, "grass cover is continuous (%.1f%% of 2 m cells within 24 m)" % (float(summary.grass_cover_fraction_24) * 100.0))
	check(float(summary.grass_min_height_m) >= 0.25 and float(summary.grass_max_height_m) <= 0.8, "grass is short (%.2f..%.2f m)" % [float(summary.grass_min_height_m), float(summary.grass_max_height_m)])
	var mixed_30 := int(summary.fern_30) + int((summary.near_30 as Dictionary).get("weed", 0)) + int((summary.near_30 as Dictionary).get("shrub_02", 0)) + int((summary.near_30 as Dictionary).get("shrub_04", 0))
	check(int(summary.grass_30) > mixed_30 * 3, "grass is the dominant cover (%d vs %d ferns/weeds/shrubs within 30 m)" % [int(summary.grass_30), mixed_30])
	check(int(summary.fern_30) >= 50, "ferns present within 30 m (%d)" % int(summary.fern_30))
	check(int(summary.fern_patch_cells) >= 3 and float(summary.fern_cell_fraction) <= 0.75, "ferns sit in patches, not an even grid (%d/%d 5 m cells, %.0f%%)" % [int(summary.fern_patch_cells), int(summary.fern_total_cells), float(summary.fern_cell_fraction) * 100.0])
	check(int(summary.fern_max_per_5m_cell) >= 4, "fern patches are dense where they occur (max %d in one 5 m cell)" % int(summary.fern_max_per_5m_cell))

	print("== AC-2/AC-3: bamboo groves and slope pines from feature_stream ==")
	var grove_clusters: Array[Dictionary] = []
	for cell in fs.call("loaded_cells"):
		var cell_groves := _features_of(_as_feature_dicts(fs.call("cell_features", cell)), "grove")
		if cell_groves.is_empty():
			continue
		for cl in _cluster_xz(cell_groves, 6.0):
			grove_clusters.append(cl)
	var groves_300 := 0
	var min_stalks := 999
	for g in grove_clusters:
		var p: Vector2 = g.pos
		if p.length() <= 300.0:
			groves_300 += 1
		min_stalks = mini(min_stalks, int(g.count))
	check(grove_clusters.size() >= 3 and groves_300 >= 3, "at least 3 bamboo groves within 300 m (%d total, %d within 300 m)" % [grove_clusters.size(), groves_300])
	check(min_stalks >= 10, "bamboo groves are dense (%d stalks in the sparsest grove)" % min_stalks)
	var grove_node_present := not _find_cell_child(fs, "Grove").is_empty()
	check(grove_node_present, "bamboo grove MultiMeshes exist under feature_stream cells")
	check(pines.size() >= 15, "pines present around spawn (%d)" % pines.size())
	var pine_node_present := not _find_cell_child(fs, "Pines").is_empty()
	check(pine_node_present, "pine MultiMeshes exist under feature_stream cells")

	print("== AC-4: tall karst peaks visible from spawn (seed 1337) ==")
	var peaks_90_300 := 0
	for f in karsts:
		var p: Vector3 = f["pos"]
		var d := Vector2(p.x, p.z).length()
		if d >= 90.0 and d <= 300.0:
			peaks_90_300 += 1
	check(karsts.size() >= 4, "several karst peaks exist (%d)" % karsts.size())
	check(peaks_90_300 >= 3, "at least 3 karst peaks between 90 and 300 m for seed 1337 (%d)" % peaks_90_300)
	var outside_90 := true
	for f in karsts:
		var p: Vector3 = f["pos"]
		if Vector2(p.x, p.z).length() <= 90.0:
			outside_90 = false
	check(outside_90, "all karst peaks stay outside 90 m from spawn")
	var karst_node := _find_cell_child(fs, "KarstPeak")
	check(not karst_node.is_empty(), "karst peak meshes exist under feature_stream cells")
	var karst_mat_ok := false
	if not karst_node.is_empty():
		var kmi := karst_node["child"] as MeshInstance3D
		karst_mat_ok = kmi != null and kmi.material_override is ShaderMaterial
	check(karst_mat_ok, "karst peaks use a karst stone ShaderMaterial")

	print("== AC-1/AC-8: streamed scenery collision (rocks and karst base are solid) ==")
	await physics_frame
	await physics_frame
	var space: PhysicsDirectSpaceState3D = scene.get_world_3d().direct_space_state
	var rock_hit := {}
	if not rocks.is_empty():
		var rf: Dictionary = rocks[0]
		var rp: Vector3 = rf["pos"]
		var w: Vector3 = ground.logical_to_world(rp)
		var params := PhysicsRayQueryParameters3D.create(Vector3(w.x, w.y + 12.0, w.z), Vector3(w.x, w.y - 12.0, w.z), 1)
		rock_hit = space.intersect_ray(params)
	check(not rock_hit.is_empty() and _is_descendant_of(rock_hit.get("collider"), fs), "physics ray hits streamed rock collision (%s)" % str(rock_hit.get("collider", null)))
	var karst_hit := {}
	if not karsts.is_empty():
		var kf: Dictionary = karsts[0]
		var kp: Vector3 = kf["pos"]
		var kw: Vector3 = ground.logical_to_world(kp)
		var kparams := PhysicsRayQueryParameters3D.create(Vector3(kw.x, kw.y + 220.0, kw.z), Vector3(kw.x, kw.y - 20.0, kw.z), 1)
		karst_hit = space.intersect_ray(kparams)
	check(not karst_hit.is_empty() and _is_descendant_of(karst_hit.get("collider"), fs), "physics ray hits streamed karst collision (%s)" % str(karst_hit.get("collider", null)))
	return {"fs": fs, "water": water, "nav": nav, "features": features, "rocks": rocks, "karsts": karsts}

func _as_feature_dicts(arr: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for f in arr:
		out.append(f as Dictionary)
	return out

func _is_descendant_of(node: Variant, ancestor: Node) -> bool:
	var n := node as Node
	while n != null:
		if n == ancestor:
			return true
		n = n.get_parent()
	return false

func _find_feature_collision_shape(cell_node: Node) -> Dictionary:
	for ch in cell_node.get_children():
		if ch is StaticBody3D:
			for s in ch.get_children():
				if s is CollisionShape3D:
					var nm := String((s as Node).name)
					if nm.begins_with("Rock") or nm.begins_with("Karst"):
						return {"body": ch, "shape": s}
	return {}

func _test_edit_and_notifications(ground: Node3D, player: CharacterBody3D, fs: Node3D, nav: Node3D, rocks: Array[Dictionary]) -> void:
	print("== AC-6: digging under/into a streamed feature clears it and re-bakes nav ==")
	if rocks.is_empty():
		check(false, "rock feature available for edit-clear test")
		return
	# Move the player next to a streamed rock so the ground is loaded for editing there.
	var target: Dictionary = rocks[0]
	var tp: Vector3 = target["pos"]
	player.global_position = ground.logical_to_world(Vector3(tp.x, float(ground.base_height_at(tp.x, tp.z)) + 2.0, tp.z))
	var ready := false
	for i in range(1800):
		await physics_frame
		if bool(ground.call("is_ready_at", tp)):
			ready = true
			break
	check(ready, "ground ready for editing at the streamed rock %s" % str(tp))
	if not ready:
		return
	await _await_stream_idle(fs)
	var before_features := _collect_features(fs).size()
	var tiles_before := int(nav.get("tiles_baked"))
	var target_pos := Vector3(tp.x, float(ground.base_height_at(tp.x, tp.z)), tp.z)
	var radius := maxf(2.0, float(target.get("radius", 1.0)) + 0.5)
	var ok: bool = ground.call("dig", target_pos, radius)
	check(ok, "dig succeeds by the streamed rock (radius %.2f m)" % radius)
	await _await_stream_idle(fs)
	await frames(2)
	var after_features := _collect_features(fs)
	var still_at_target := 0
	for f in after_features:
		var p: Vector3 = f["pos"]
		if Vector2(p.x - tp.x, p.z - tp.z).length() <= radius:
			still_at_target += 1
	check(still_at_target == 0, "no streamed feature remains inside the dug radius (was %d, now %d)" % [before_features, after_features.size()])
	check(after_features.size() < before_features, "dug-out feature was dropped (%d -> %d features)" % [before_features, after_features.size()])
	var rebaked := false
	for i in range(240):
		await physics_frame
		if int(nav.get("tiles_baked")) > tiles_before:
			rebaked = true
			break
	check(rebaked, "nav_tiles re-baked the edited tiles (%d -> %d bakes)" % [tiles_before, int(nav.get("tiles_baked"))])

	print("== AC-3: dig / raise / place_block / remove_block call clear_around and dirty ==")
	var spy_fs := SpyModule.new()
	var spy_nav := SpyModule.new()
	spy_fs.name = "SpyFeatureStream"
	spy_nav.name = "SpyNavTiles"
	ground.add_child(spy_fs)
	ground.add_child(spy_nav)
	var real_fs = ground.get("feature_stream")
	var real_nav = ground.get("nav_tiles")
	ground.set("feature_stream", spy_fs)
	ground.set("nav_tiles", spy_nav)
	var lp: Vector3 = ground.world_to_logical(player.global_position)
	var top := float(ground.query_height(lp.x, lp.z))
	var dig_ok: bool = ground.call("dig", Vector3(lp.x, top, lp.z), 2.0)
	var after_dig_clear := spy_fs.clears.size()
	var after_dig_dirty := spy_nav.dirties.size()
	var raise_ok: bool = ground.call("raise", Vector3(lp.x + 8.0, float(ground.query_height(lp.x + 8.0, lp.z)), lp.z), 2.0)
	var after_raise_clear := spy_fs.clears.size()
	var after_raise_dirty := spy_nav.dirties.size()
	var block_id := 0
	var ids: Array = ground.call("block_ids")
	if not ids.is_empty():
		block_id = int(ids[0])
	var bx: float = float(lp.x) + 12.0
	var btop := float(ground.query_height(bx, lp.z))
	var cell := Vector3i(floori(bx), int(floor(btop)) + 2, floori(lp.z))
	var place_ok := false
	if block_id > 0:
		place_ok = bool(ground.call("place_block", cell, block_id))
	var after_place_clear := spy_fs.clears.size()
	var after_place_dirty := spy_nav.dirties.size()
	var removed := 0
	if place_ok:
		removed = int(ground.call("remove_block", cell))
	var after_remove_clear := spy_fs.clears.size()
	var after_remove_dirty := spy_nav.dirties.size()
	check(dig_ok and after_dig_clear == 1 and after_dig_dirty == 1, "dig notifies feature_stream.clear_around and nav_tiles.dirty (clear=%d dirty=%d)" % [after_dig_clear, after_dig_dirty])
	check(raise_ok and after_raise_clear == 2 and after_raise_dirty == 2, "raise notifies feature_stream.clear_around and nav_tiles.dirty (clear=%d dirty=%d)" % [after_raise_clear, after_raise_dirty])
	check(place_ok and after_place_clear == 3 and after_place_dirty == 3, "place_block notifies feature_stream.clear_around and nav_tiles.dirty (clear=%d dirty=%d)" % [after_place_clear, after_place_dirty])
	check(removed > 0 and after_remove_clear == 4 and after_remove_dirty == 4, "remove_block notifies feature_stream.clear_around and nav_tiles.dirty (clear=%d dirty=%d)" % [after_remove_clear, after_remove_dirty])
	ground.set("feature_stream", real_fs)
	ground.set("nav_tiles", real_nav)
	spy_fs.queue_free()
	spy_nav.queue_free()

func _test_floating_origin(scene: Node3D, ground: Node3D, player: CharacterBody3D, fs: Node3D, water: Node3D, nav: Node3D) -> void:
	print("== AC-5: floating origin keeps scenery, collision, nav regions and water aligned ==")
	await _await_stream_idle(fs)
	var logical_player: Vector3 = ground.world_to_logical(player.global_position)
	var nav_ready := await _await_nav_baked(nav, logical_player)
	check(nav_ready, "nav tile at the player's logical position is baked before the shift")
	logical_player = ground.world_to_logical(player.global_position)
	var shift := Vector3i(512, 24, -384)
	var ok: bool = ground.call("shift_origin", shift)
	check(ok, "ground.shift_origin(%s) succeeds" % str(shift))
	check(player.global_position.is_equal_approx(ground.logical_to_world(logical_player)), "player stays at the same logical position after the shift")
	await physics_frame
	await physics_frame
	await process_frame
	# Streamed scenery: every loaded cell node sits at logical_to_world(cell origin).
	var all_cells_aligned := true
	var cells_checked := 0
	for cell in fs.call("loaded_cells"):
		var node: Node3D = fs.call("cell_node", cell)
		if node == null:
			continue
		cells_checked += 1
		var expected: Vector3 = ground.logical_to_world(Vector3(float(cell.x) * 128.0, 0.0, float(cell.y) * 128.0))
		if node.position.distance_to(expected) > 0.05:
			all_cells_aligned = false
	check(cells_checked > 0 and all_cells_aligned, "streamed cell nodes moved to logical_to_world after the shift (%d cells)" % cells_checked)
	# Streamed collision: a rock shape centre lines up with logical_to_world(feature.pos).
	var collider_aligned := false
	var collider_detail := "none"
	for cell in fs.call("loaded_cells"):
		var node: Node3D = fs.call("cell_node", cell)
		if node == null:
			continue
		var found := _find_feature_collision_shape(node)
		if found.is_empty():
			continue
		var cs := found["shape"] as CollisionShape3D
		if not String(cs.name).begins_with("Rock"):
			continue
		var cell_pos: Vector2i = cell
		var world_pos := node.global_position + cs.position
		var logical_pos: Vector3 = ground.world_to_logical(world_pos)
		var expected_x := float(cell_pos.x) * 128.0 + cs.position.x
		var expected_z := float(cell_pos.y) * 128.0 + cs.position.z
		var dx := absf(logical_pos.x - expected_x)
		var dz := absf(logical_pos.z - expected_z)
		var base_logical := Vector3(logical_pos.x, float(ground.base_height_at(logical_pos.x, logical_pos.z)), logical_pos.z)
		var height_above_ground: float = logical_pos.y - base_logical.y
		collider_detail = "dx=%.3f dz=%.3f dy_above_ground=%.3f" % [dx, dz, height_above_ground]
		if dx < 0.05 and dz < 0.05 and height_above_ground > -0.1 and height_above_ground < 1.5:
			collider_aligned = true
			break
	check(collider_aligned, "streamed rock collision stays on the ground after the shift (%s)" % collider_detail)
	# Physics still hits the shifted streamed scenery.
	if collider_aligned:
		var hit_ok := false
		for cell in fs.call("loaded_cells"):
			var node: Node3D = fs.call("cell_node", cell)
			if node == null:
				continue
			var found := _find_feature_collision_shape(node)
			if found.is_empty():
				continue
			var cs := found["shape"] as CollisionShape3D
			if not String(cs.name).begins_with("Rock"):
				continue
			var wp := node.global_position + cs.position
			var space: PhysicsDirectSpaceState3D = scene.get_world_3d().direct_space_state
			var params := PhysicsRayQueryParameters3D.create(wp + Vector3(0, 6.0, 0), wp - Vector3(0, 6.0, 0), 1)
			var hit: Dictionary = space.intersect_ray(params)
			if not hit.is_empty() and _is_descendant_of(hit.get("collider"), fs):
				hit_ok = true
				break
		check(hit_ok, "physics ray hits the shifted streamed rock collision")
	# Navigation tiles: node at -shift, region mesh global == logical_to_world(logical vertex).
	var nav_pos_ok := nav.position.is_equal_approx(-Vector3(shift))
	check(nav_pos_ok, "nav_tiles node moved to -origin_shift after the shift (pos %s)" % str(nav.position))
	var tile_key := Vector2i(floori(logical_player.x / 16.0), floori(logical_player.z / 16.0))
	var region := nav.get_node_or_null("NavTile_%d_%d" % [tile_key.x, tile_key.y]) as NavigationRegion3D
	check(region != null, "nav region for the player's tile still exists after the shift")
	var region_ok := false
	var region_detail := "no region mesh"
	if region != null and region.navigation_mesh != null:
		var verts := region.navigation_mesh.get_vertices()
		if verts.size() > 0:
			var v := verts[0]
			var global_pt := region.global_transform * v
			var expected_pt: Vector3 = ground.logical_to_world(v)
			var d := global_pt.distance_to(expected_pt)
			region_detail = "vertex %s -> global %s expected %s (d=%.4f)" % [str(v), str(global_pt), str(expected_pt), d]
			region_ok = region.global_position.is_equal_approx(-Vector3(shift)) and d < 0.05
	check(region_ok, "nav region global transform lines up with ground after shift (%s)" % region_detail)
	# Water plane: physical Y = logical WATER_LEVEL - shift.y; waves anchored to logical space.
	var surface: MeshInstance3D = water.call("surface") as MeshInstance3D
	var expected_y: float = float(water.call("water_level")) - float(shift.y)
	var ground_level_y := float(ground.logical_to_world(Vector3(0.0, float(water.call("water_level")), 0.0)).y)
	var water_y_ok := surface != null and absf(surface.global_position.y - expected_y) < 0.01 and absf(surface.global_position.y - ground_level_y) < 0.01
	check(water_y_ok, "water plane sits at logical water level shifted with the ground (y %.2f, want %.2f)" % [surface.global_position.y if surface != null else 0.0, expected_y])
	var water_xz_ok := false
	if surface != null:
		var pp := player.global_position
		var snapped_x := absf(fmod(surface.global_position.x, 2.0))
		var snapped_z := absf(fmod(surface.global_position.z, 2.0))
		var near := Vector2(surface.global_position.x - pp.x, surface.global_position.z - pp.z).length()
		water_xz_ok = (snapped_x < 0.01 or absf(snapped_x - 2.0) < 0.01) and (snapped_z < 0.01 or absf(snapped_z - 2.0) < 0.01) and near <= 2.0 * sqrt(2.0) + 0.01
	check(water_xz_ok, "water plane follows the player's physical xz after the shift")
	var wave_ok := false
	if surface != null and surface.material_override is ShaderMaterial:
		var mat := surface.material_override as ShaderMaterial
		var off = mat.get_shader_parameter("wave_offset")
		var want := Vector2(float(shift.x), float(shift.z))
		wave_ok = off is Vector2 and (off as Vector2).distance_to(want) < 0.001
	check(wave_ok, "water shader wave_offset equals origin_shift.xz so waves stay locked to the ground (offset %s)" % str(surface.material_override.get_shader_parameter("wave_offset") if surface != null and surface.material_override is ShaderMaterial else null))

func _run() -> void:
	var proto: PackedScene = load(WorldGenNavigationProbe.CORE_PROTOTYPE)
	var scene: Node3D = proto.instantiate()
	var ground: Node3D = scene.get_node("Ground")
	ground.call("configure", 1337, "wv_comp_%d" % Time.get_ticks_usec())
	root.add_child(scene)
	await frames(30)
	var player := scene.get_node("Player") as CharacterBody3D
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, player.global_position, 1800)
	check(ready.ready, "prototype ground ready at spawn (%d frames)" % ready.frames)
	if not ready.ready:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	var out := await _test_composition(scene, ground, player)
	if not out.is_empty():
		await _test_edit_and_notifications(ground, player, out.fs, out.nav, out.rocks)
		await _test_floating_origin(scene, ground, player, out.fs, out.water, out.nav)
	scene.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
