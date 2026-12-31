extends SceneTree
## Headless core test for the isolated dual-layer world (tests/test_world_gen_core.gd).
## Run: godot --headless --path . --script res://tests/test_world_gen_core.gd
## Uses fresh unique scratch save slots, bounded evidence-based waits (no fixed-frame
## collision assumptions), and covers structure, surface queries, edits, blocks,
## saving (timeout/concurrent/edits during save), seed/schema refusal, origin shift,
## 4.24 km coordinate smoke test, and the real Player sword flight in prototype.tscn.

var failures := 0
var checks := 0
var _slot_seq := 0

func check(cond: bool, msg: String) -> void:
	checks += 1
	print(("PASS: " if cond else "FAIL: ") + msg)
	if not cond:
		failures += 1

func _slot(prefix: String) -> String:
	_slot_seq += 1
	return "%s_%d_%d_%d" % [prefix, OS.get_process_id(), Time.get_ticks_usec(), _slot_seq]

func _new_ground(host: Node, p_seed: int, p_slot: String, origin: Vector3i = Vector3i.ZERO) -> Node3D:
	var g: Node3D = load("res://scripts/world_gen/ground.gd").new()
	g.configure(p_seed, p_slot, origin)
	host.add_child(g)
	return g

func _start_save(g: Node3D, out: Array) -> void:
	out[0] = await g.save_edits(900)

func _test_structure(host: Node3D) -> void:
	var slot := _slot("wc_struct")
	var g := _new_ground(host, 4242, slot)
	var spawn := Vector3(0, g.base_height_at(0, 0) + 1.0, 0)
	g.set_viewer_position(spawn + Vector3(0, 2, 0))
	check(await g.wait_until_ready(spawn, 20000), "spawn becomes ready (smooth LOD0 mesh/data + block data + physics collision)")
	check(g.is_usable(), "fresh slot is usable")
	check(g.smooth_terrain != null and g.block_terrain != null, "both terrain nodes exposed")
	check(g.smooth_terrain.get_class() == "VoxelLodTerrain", "smooth layer is VoxelLodTerrain")
	check(g.smooth_terrain.get_mesher().get_class() == "VoxelMesherTransvoxel", "smooth mesher is VoxelMesherTransvoxel")
	check(g.smooth_terrain.get_generator().get_class() == "VoxelGeneratorGraph", "smooth generator is VoxelGeneratorGraph")
	check(g.block_terrain.get_class() == "VoxelTerrain", "block layer is VoxelTerrain")
	check(g.block_terrain.get_mesher().get_class() == "VoxelMesherBlocky", "block mesher is VoxelMesherBlocky")
	check(g.instancer != null and g.instancer.get_parent() == g.smooth_terrain, "VoxelInstancer is a child of SmoothTerrain")
	check(g.smooth_stream().database_path.ends_with(slot + "_smooth.sqlite"), "smooth SQLite db is per slot")
	check(g.block_stream().database_path.ends_with(slot + "_blocks.sqlite"), "block SQLite db is per slot")
	check(g.smooth_stream().database_path != g.block_stream().database_path, "separate databases per layer")
	check(g.smooth_stream().preferred_coordinate_format == VoxelStreamSQLite.COORDINATE_FORMAT_INT64_X19_Y19_Z19_L7, "wide X19 SQLite coordinate format")
	check(g._smooth_viewer.get_parent() == g.smooth_terrain and g._blocks_viewer.get_parent() == g.block_terrain, "each VoxelViewer is child of its own terrain (isolated streaming)")
	var meta_path: String = g.meta_path()
	check(FileAccess.file_exists(meta_path), "per-slot metadata file created")
	var meta = JSON.parse_string(FileAccess.get_file_as_string(meta_path))
	check(meta is Dictionary and int(meta.get("world_seed", -1)) == 4242 and String(meta.get("generator", "")) != "" and int(meta.get("schema", -1)) >= 1, "metadata records seed, generator and schema")
	check(not g.is_ready_at(Vector3(5000, g.base_height_at(5000, 5000) + 1.0, 5000)), "is_ready_at is false for unloaded far coordinates")
	var counts: Dictionary = {}
	for i in range(900):
		counts = g.instancer.debug_get_instance_counts()
		if int(counts.get(1, 0)) >= 100 and int(counts.get(6, 0)) + int(counts.get(7, 0)) + int(counts.get(8, 0)) >= 10 and int(counts.get(9, 0)) >= 1:
			break
		await physics_frame
	check(counts.size() > 0, "foliage instances generated: %s" % str(counts))
	var near: Dictionary = g.near_foliage_counts(Vector2.ZERO, 30.0)
	check(int(near.get("grass", 0)) >= 500, "near meadow grass within 30 m: %d" % int(near.get("grass", 0)))
	check(int(near.get("fern", 0)) >= 50, "near meadow ferns within 30 m: %d" % int(near.get("fern", 0)))
	check(int(near.get("shrub_02", 0)) >= 10, "near shrubs within 30 m: %d" % int(near.get("shrub_02", 0)))
	check(int(near.get("rock_07", 0)) + int(near.get("rock_moss", 0)) + int(near.get("boulder", 0)) >= 15, "near rocks within 30 m: %d" % (int(near.get("rock_07", 0)) + int(near.get("rock_moss", 0)) + int(near.get("boulder", 0))))
	check(int(near.get("dead_tree", 0)) >= 2, "near tree trunks within 30 m: %d" % int(near.get("dead_tree", 0)))
	var sum: Dictionary = g.foliage_summary()
	check(int(sum.get("near_nodes", 0)) >= 20, "near foliage MultiMesh chunks built: %d" % int(sum.get("near_nodes", 0)))
	var items: Dictionary = sum.get("items", {})
	for key in ["grass", "fern", "weed", "shrub_02", "shrub_04", "rock_07", "rock_moss", "boulder", "dead_tree"]:
		var it: Dictionary = items.get(key, {})
		if it.is_empty():
			check(false, "foliage asset %s loaded" % key)
			continue
		check(bool(it.get("has_albedo", false)), "foliage asset %s has albedo texture" % key)
		var min_h: float = float(it.get("height_min_m", 0.0))
		var max_h: float = float(it.get("height_max_m", 0.0))
		if key == "grass" or key == "fern":
			check(min_h >= 0.25 and max_h >= 0.45, "%s visible height %.2f..%.2f m" % [key, min_h, max_h])
		elif key == "shrub_02" or key == "rock_moss":
			check(min_h >= 0.4 and max_h >= 0.7, "%s readable height %.2f..%.2f m" % [key, min_h, max_h])
		elif key == "rock_07":
			check(float(it.get("width_max_m", 0.0)) >= 0.8, "rock_07 readable width %.2f m" % float(it.get("width_max_m", 0.0)))
		elif key == "dead_tree" or key == "boulder":
			check(float(it.get("width_max_m", 0.0)) >= 2.0, "%s readable size %.2f m" % [key, float(it.get("width_max_m", 0.0))])
		else:
			check(max_h >= 0.2, "%s visible height up to %.2f m" % [key, max_h])
	check(int(counts.get(1, 0)) >= 100, "VoxelInstancer grass count dense: %d" % int(counts.get(1, 0)))
	check(counts.size() >= 8, "VoxelInstancer has all foliage/rock layers: %d" % counts.size())
	check(g.is_in_group("ground_provider"), "ground joins ground_provider group")
	# height / normal / surface validity semantics
	var surf: Dictionary = g.query_surface(0, 0)
	check(surf.get("valid", false) and surf.get("found", false), "query_surface valid at loaded spawn")
	check(surf.has("loaded") and surf.has("limited") and surf.has("limit_reason") and surf.has("roof_scan_above"), "query_surface exposes valid/loaded/limited semantics")
	check(surf.get("source", "") == "smooth", "query_surface source is smooth at empty spawn")
	check(absf(surf.position.y - g.base_height_at(0, 0)) < 1.0, "base_height_at matches actual smooth surface (%.2f vs %.2f)" % [g.base_height_at(0, 0), surf.position.y])
	check(absf(g.height_at(0, 0) - g.query_height(0, 0)) < 0.001, "height_at returns actual loaded surface (query_height)")
	var n: Vector3 = g.normal_at(12, -7)
	check(n.y > 0.5 and absf(n.length() - 1.0) < 0.01, "normal_at is a unit up-facing vector")
	# not-loaded semantics
	var far: Dictionary = g.query_surface(5000, 5000)
	check(not far.get("valid", true) and not far.get("found", true), "unloaded query_surface is explicitly invalid")
	check(far.get("source", "") == "base" and far.get("limit_reason", "") == "not_loaded" and not far.get("loaded", true), "unloaded query_surface says base / not_loaded")
	check(absf(far.position.y - g.base_height_at(5000, 5000)) < 0.001, "unloaded query_surface falls back to base_height_at")
	host.remove_child(g)
	g.free()

func _test_surface_and_edits(host: Node3D) -> void:
	var slot := _slot("wc_edit")
	var g := _new_ground(host, 4242, slot)
	var spawn := Vector3(0, g.base_height_at(0, 0) + 1.0, 0)
	g.set_viewer_position(spawn + Vector3(0, 2, 0))
	check(await g.wait_until_ready(spawn, 20000), "edit test ground ready")
	var top: float = g.query_height(3, 3)
	var centre := Vector3(3.0, top, 3.0)
	check(g.dig(centre, 2.5), "dig succeeds at loaded LOD 0")
	var dig_settled: bool = await g.await_surface_settled(3, 3, 10000)
	check(dig_settled, "dig collision remesh reaches surface evidence (bounded wait)")
	var after_dig: float = g.query_height(3, 3)
	check(after_dig < top - 0.8, "dig lowers surface (%.2f -> %.2f)" % [top, after_dig])
	check(g.raise(Vector3(3.0, after_dig, 3.0), 2.0), "raise succeeds")
	check(await g.await_surface_settled(3, 3, 10000), "raise collision remesh reaches surface evidence (bounded wait)")
	var after_raise: float = g.query_height(3, 3)
	check(after_raise > after_dig, "raise lifts surface back (%.2f -> %.2f)" % [after_dig, after_raise])
	check(g.dig(centre, 2.5), "re-dig tunnel before block/save tests")
	check(await g.await_surface_settled(3, 3, 10000), "re-dig collision settled")

	# blocks: crisp 1 m collision and roof/buried rules
	var cx := 4
	var cz := 4
	var surface_here: float = g.query_height(cx + 0.5, cz + 0.5)
	var cy := int(floor(surface_here)) + 3
	var cell := Vector3i(cx, cy, cz)
	check(g.place_block(cell, 2), "place_block id 2 succeeds")
	check(not g.place_block(cell + Vector3i(0, 1, 0), 999), "unknown block id rejected")
	check(g.block_at(cell) == 2, "block_at reads placed id")
	check(await g.await_block_collision(cell, true, 8000), "placed block collision appears at exact 1 m top y=%d (bounded wait)" % (cy + 1))
	var hit: Dictionary = g.raycast(Vector3(cx + 0.5, cy + 3.0, cz + 0.5), Vector3.DOWN, 10.0)
	check(hit.hit and hit.source == "block" and absf(hit.position.y - (cy + 1)) < 0.02, "placed block has crisp 1 m collision at y=%d (hit %s)" % [cy + 1, str(hit.position)])
	# buried block must not replace the smooth surface
	var buried := Vector3i(cx + 6, int(floor(g.query_height(cx + 6.5, cz + 0.5))) - 5, cz)
	check(g.place_block(buried, 1), "buried block placed below smooth surface")
	var sb: Dictionary = g.query_surface(cx + 6.5, cz + 0.5)
	check(sb.get("valid", false) and sb.get("source", "") == "smooth", "buried block does not replace smooth surface (source %s)" % str(sb.get("source", "")))
	g.remove_block(buried)
	# high roof beyond the old +24 m limit must be seen, and highest wins over lower roofs
	var high_y := int(floor(surface_here)) + 30
	var high_cell := Vector3i(cx, high_y, cz)
	if g.block_at(high_cell) == -1:
		print("NOTE: high roof cell y=%d not loaded by block viewer; skipping high-roof assertion" % high_y)
	else:
		check(g.place_block(high_cell, 1), "place high roof block +30 m above smooth surface")
		var sh: Dictionary = g.query_surface(cx + 0.5, cz + 0.5)
		check(sh.get("valid", false) and sh.get("source", "") == "block" and absf(sh.position.y - (high_y + 1)) < 0.001, "query_surface sees roof beyond +24 m (y=%.1f, source=%s)" % [sh.position.y, str(sh.get("source", ""))])
		check(sh.get("roof_scan_above", 0.0) == 96.0 and (not sh.get("limited", true) or sh.get("limit_reason", "") != ""), "roof scan exposes range and limited reason (range=%s limited=%s reason=%s)" % [str(sh.get("roof_scan_above")), str(sh.get("limited")), str(sh.get("limit_reason", ""))])
		var low_cell := Vector3i(cx, cy + 6, cz)
		if g.place_block(low_cell, 2):
			var sl: Dictionary = g.query_surface(cx + 0.5, cz + 0.5)
			check(absf(sl.position.y - (high_y + 1)) < 0.001, "highest roof wins over lower roof")
			g.remove_block(low_cell)
		g.remove_block(high_cell)
	check(g.remove_block(cell) == 2, "remove_block returns previous id")
	check(await g.await_block_collision(cell, false, 8000), "removed block collision is gone (bounded wait)")
	check(g.block_at(cell) == 0, "block_at is air after remove")
	check(g.place_block(cell, 1), "re-place block id 1 for persistence")

	# save timeout/abort semantics: no dirty clear, no edits_saved, no false success
	var saved_count := [0]
	var failed_count := [0]
	var on_saved := func(): saved_count[0] += 1
	var on_failed := func(_reason): failed_count[0] += 1
	g.edits_saved.connect(on_saved)
	g.save_failed.connect(on_failed)
	check(g.has_unsaved_edits(), "dirty state present after edits")
	var fail_result: bool = await g.save_edits(0)
	check(not fail_result, "save_edits(0) times out and returns false")
	check(g.has_unsaved_edits(), "timeout save keeps edits dirty")
	check(saved_count[0] == 0 and failed_count[0] == 1, "timeout emits save_failed, not edits_saved")
	check(g.last_save_error() == "timeout", "timeout error recorded (%s)" % g.last_save_error())
	# edit during a running save stays dirty after that save completes
	var out := [null]
	_start_save(g, out)
	check(g.is_saving(), "save is in progress (serialization gate active)")
	var extra_cell := Vector3i(cx, cy + 1, cz)
	var placed_during: bool = g.place_block(extra_cell, 1)
	for i in range(900):
		if out[0] != null:
			break
		await process_frame
	check(out[0] == true, "first save completed true")
	check(placed_during and g.has_unsaved_edits(), "edit made during save is preserved as dirty")
	g.remove_block(extra_cell)
	check(await g.save_edits(1800), "final save_edits completes trackers and flushes")
	check(not g.has_unsaved_edits(), "dirty state cleared after complete success")
	check(saved_count[0] == 2 and failed_count[0] == 1, "edits_saved emitted once per complete save (%d), save_failed once (%d)" % [saved_count[0], failed_count[0]])
	# concurrent saves serialize (second waits for the first, then runs its own save)
	var out_a := [null]
	var out_b := [null]
	_start_save(g, out_a)
	_start_save(g, out_b)
	for i in range(1800):
		if out_a[0] != null and out_b[0] != null and not g.is_saving():
			break
		await process_frame
	check(out_a[0] == true and out_b[0] == true and not g.is_saving(), "two concurrent save_edits calls both complete true, serialized")

	# reload same slot/seed
	host.remove_child(g)
	g.free()
	await physics_frame
	var g2 := _new_ground(host, 4242, slot)
	g2.set_viewer_position(spawn + Vector3(0, 2, 0))
	check(await g2.wait_until_ready(spawn, 20000), "reloaded ground becomes ready")
	check(g2.block_at(cell) == 1, "placed block persisted after reload")
	var persisted_top: float = g2.query_height(3, 3)
	check(persisted_top < top - 0.8, "dug surface persisted after reload (%.2f vs %.2f)" % [persisted_top, top])
	host.remove_child(g2)
	g2.free()
	await physics_frame

	# incompatible seed / generator / schema are refused (never silently mix worlds)
	var bad_seed := _new_ground(host, 4243, slot)
	check(not bad_seed.is_usable(), "different seed on existing slot is refused")
	check(bad_seed.error_text().to_lower().contains("seed"), "refusal names the seed mismatch (%s)" % bad_seed.error_text())
	check(bad_seed.smooth_terrain == null and bad_seed.block_terrain == null, "refused ground builds no terrain nodes")
	check(bad_seed.place_block(cell, 2) == false and bad_seed.block_at(cell) == -1, "refused ground rejects edits")
	check(await bad_seed.save_edits(10) == false, "refused ground refuses saving")
	check(not bad_seed.is_ready_at(spawn), "refused ground is never ready")
	host.remove_child(bad_seed)
	bad_seed.free()
	var meta_path := "%s/%s_meta.json" % ["user://world_gen", slot]
	var meta = JSON.parse_string(FileAccess.get_file_as_string(meta_path))
	meta["generator"] = "other_generator"
	var mf := FileAccess.open(meta_path, FileAccess.WRITE)
	mf.store_string(JSON.stringify(meta))
	mf.close()
	var bad_gen := _new_ground(host, 4242, slot)
	check(not bad_gen.is_usable() and bad_gen.error_text().to_lower().contains("generator"), "different generator id is refused (%s)" % bad_gen.error_text())
	host.remove_child(bad_gen)
	bad_gen.free()
	meta["generator"] = "world_gen_graph_v4_misty_peaks_cliffs"
	meta["schema"] = 999
	mf = FileAccess.open(meta_path, FileAccess.WRITE)
	mf.store_string(JSON.stringify(meta))
	mf.close()
	var bad_schema := _new_ground(host, 4242, slot)
	check(not bad_schema.is_usable() and bad_schema.error_text().to_lower().contains("schema"), "different schema is refused (%s)" % bad_schema.error_text())
	host.remove_child(bad_schema)
	bad_schema.free()
	# restore meta for a final compatible reload
	meta["schema"] = 1
	mf = FileAccess.open(meta_path, FileAccess.WRITE)
	mf.store_string(JSON.stringify(meta))
	mf.close()
	var g3 := _new_ground(host, 4242, slot)
	g3.set_viewer_position(spawn + Vector3(0, 2, 0))
	check(await g3.wait_until_ready(spawn, 20000), "matching seed/generator/schema reloads")
	check(g3.block_at(cell) == 1 and g3.query_height(3, 3) < top - 0.8, "edits intact after refusal attempts")
	host.remove_child(g3)
	g3.free()
	await physics_frame

func _test_origin_shift(host: Node3D) -> void:
	var slot := _slot("wc_origin")
	var g := _new_ground(host, 555, slot)
	var h0: float = g.base_height_at(0, 0)
	var logical_spawn := Vector3(0, h0 + 1.0, 0)
	var follow := Node3D.new()
	host.add_child(follow)
	follow.global_position = logical_spawn
	g.follow_target(follow)
	check(await g.wait_until_ready(logical_spawn, 20000), "origin test ground ready at logical spawn")
	var surface_before: Dictionary = g.query_surface(0.5, 0.5)
	var bcell := Vector3i(4, int(floor(surface_before.position.y)) + 3, 4)
	check(g.place_block(bcell, 2), "pre-shift block placed at logical cell %s" % str(bcell))
	check(await g.await_block_collision(bcell, true, 8000), "pre-shift block collision ready")
	check(g.dig(Vector3(8.0, surface_before.position.y, 8.0), 2.0), "pre-shift dig at logical (8,8)")
	check(await g.await_surface_settled(8, 8, 10000), "pre-shift dig collision settled")
	var dug_before: float = g.query_height(8, 8)
	var p := Vector3(12.5, 20.0, -7.25)
	check(g.logical_to_world(p).is_equal_approx(p), "origin 0: logical == world")
	check(g.world_to_logical(g.logical_to_world(p)).is_equal_approx(p), "world_to_logical inverse")
	check(g.logical_to_local(p) == p and g.local_to_logical(p) == p, "local voxel coords equal logical coords")
	var D := Vector3i(1024, 40, 1024)
	check(g.shift_origin(D), "shift_origin(1024,40,1024) succeeds")
	check(g.origin_shift == D, "origin_shift recorded")
	check(g.smooth_terrain.position.is_equal_approx(-Vector3(D)) and g.block_terrain.position.is_equal_approx(-Vector3(D)), "both terrain nodes moved to -origin")
	check(follow.global_position.is_equal_approx(logical_spawn - Vector3(D)), "followed node re-based to keep its logical position")
	check(g.logical_to_world(p).is_equal_approx(p - Vector3(D)), "logical_to_world applies origin")
	check(g.world_to_logical(p - Vector3(D)).is_equal_approx(p), "world_to_logical inverts shift")
	check(await g.wait_until_ready(logical_spawn, 20000), "same logical spawn ready after shift")
	var surface_after: Dictionary = g.query_surface(0.5, 0.5)
	check(surface_after.get("valid", false) and absf(surface_after.position.y - surface_before.position.y) < 0.05, "query_surface height unchanged at logical coords (%.2f vs %.2f)" % [surface_after.position.y, surface_before.position.y])
	check(g.block_at(bcell) == 2, "pre-shift block key still found at same logical cell")
	check(absf(g.query_height(8, 8) - dug_before) < 0.05, "pre-shift dug surface unchanged at logical coords")
	var hit: Dictionary = g.raycast(Vector3(0.5, surface_after.position.y + 5.0, 0.5), Vector3.DOWN, 20.0)
	check(hit.get("hit", false) and absf(hit.position.y - surface_after.position.y) < 0.5, "physics raycast works in logical coords after shift")
	check(absf(hit.position.y - surface_after.position.y) < 0.5 and hit.get("source", "") in ["smooth", "block"], "raycast source is a terrain layer after shift")
	# measure raw addon raycast coordinate space: local origin fails, world origin works
	var st: VoxelTool = g.smooth_tool()
	st.set_raycast_binary_search_iterations(8)
	var raw_local = st.raycast(Vector3(0.5, 127.0, 0.5), Vector3.DOWN, 200.0, 1)
	var raw_world = st.raycast(g.logical_to_world(Vector3(0.5, 127.0, 0.5)), Vector3.DOWN, 200.0, 1)
	check(raw_local == null and raw_world != null, "measured addon quirk: raw VoxelToolLodTerrain.raycast takes world origin (local origin null, world origin hit)")
	# edits keep using logical coordinates while terrain is shifted
	var post_cell := Vector3i(4, int(floor(surface_after.position.y)) + 4, 4)
	check(g.place_block(post_cell, 3), "post-shift block placed at logical cell")
	check(await g.await_block_collision(post_cell, true, 8000), "post-shift block collision ready")
	var post_before: float = g.query_height(-6, 2)
	check(g.dig(Vector3(-6.0, post_before, 2.0), 2.0), "post-shift dig at logical (-6,2)")
	check(await g.await_surface_settled(-6, 2, 10000), "post-shift dig collision settled")
	var post_dug: float = g.query_height(-6, 2)
	check(post_dug < post_before - 0.8, "post-shift dig lowered actual surface (%.2f -> %.2f)" % [post_before, post_dug])
	check(await g.save_edits(1800), "save after shift succeeds")
	# shift back to zero and reload with default origin: DB keys are logical
	check(g.shift_origin(Vector3i.ZERO), "shift_origin back to zero succeeds")
	check(follow.global_position.is_equal_approx(logical_spawn), "followed node restored to logical world position at origin 0")
	host.remove_child(g)
	g.free()
	follow.free()
	await physics_frame
	var g2 := _new_ground(host, 555, slot)
	g2.set_viewer_position(logical_spawn + Vector3(0, 2, 0))
	check(await g2.wait_until_ready(logical_spawn, 20000), "reloaded at origin 0 ready")
	check(g2.block_at(bcell) == 2 and g2.block_at(post_cell) == 3, "blocks edited before/after shift persisted under logical keys")
	check(absf(g2.query_height(8, 8) - dug_before) < 0.05 and absf(g2.query_height(-6, 2) - post_dug) < 0.05, "smooth edits before/after shift persisted at logical coords")
	host.remove_child(g2)
	g2.free()
	await physics_frame

func _test_far_coordinate_smoke(host: Node3D) -> void:
	var slot := _slot("wc_far")
	var g := _new_ground(host, 4242, slot)
	var far := Vector3(3000, g.base_height_at(3000, 3000) + 1.0, 3000)
	g.set_viewer_position(far + Vector3(0, 2, 0))
	check(await g.wait_until_ready(far, 20000), "3000,3000 (4.24 km from origin) coordinate smoke test: ground ready")
	var surf: Dictionary = g.query_surface(3000, 3000)
	check(surf.get("valid", false) and absf(surf.position.y - g.base_height_at(3000, 3000)) < 1.0, "3000,3000 surface matches base (%.2f vs %.2f)" % [surf.position.y, g.base_height_at(3000, 3000)])
	var top: float = g.query_height(3000.5, 3000.5)
	var fcell := Vector3i(3001, int(floor(top)) + 2, 3001)
	check(g.place_block(fcell, 3), "block placed at 3000,3000 logical cell")
	check(await g.await_block_collision(fcell, true, 8000), "3000,3000 block collision ready")
	check(g.dig(Vector3(3002.0, top, 3002.0), 2.0), "dig at 3000,3000 logical")
	check(await g.await_surface_settled(3002, 3002, 10000), "3000,3000 dig collision settled")
	check(await g.save_edits(1800), "3000,3000 edits saved")
	host.remove_child(g)
	g.free()
	await physics_frame

func _test_spawn_meadow(host: Node3D) -> void:
	for seed in [1337, 4242, 555]:
		var slot := _slot("wc_meadow")
		var g := _new_ground(host, seed, slot)
		var h0: float = g.base_height_at(0, 0)
		var max_diff := 0.0
		var max_slope := 0.0
		for r in range(0, 41, 4):
			for a in range(24):
				var ang := TAU * float(a) / 24.0
				var x := cos(ang) * float(r)
				var z := sin(ang) * float(r)
				max_diff = maxf(max_diff, absf(g.base_height_at(x, z) - h0))
				var e := 0.5
				var dx: float = (g.base_height_at(x + e, z) - g.base_height_at(x - e, z)) / (2.0 * e)
				var dz: float = (g.base_height_at(x, z + e) - g.base_height_at(x, z - e)) / (2.0 * e)
				max_slope = maxf(max_slope, rad_to_deg(atan(sqrt(dx * dx + dz * dz))))
		check(max_slope < 8.0, "seed %d spawn meadow slope within 40 m: %.2f deg" % [seed, max_slope])
		check(max_diff < 0.5, "seed %d spawn meadow flat within 40 m: %.2f m" % [seed, max_diff])
		host.remove_child(g)
		g.free()

func _test_prototype() -> void:
	var packed: PackedScene = load("res://scenes/world_gen/prototype.tscn")
	check(packed != null, "prototype.tscn loads")
	if packed == null:
		return
	var scene: Node3D = packed.instantiate()
	root.add_child(scene)
	var ground = scene.get_node("Ground")
	var player: CharacterBody3D = scene.get_node("Player")
	check(player.get_class() == "CharacterBody3D", "real Player instance present")
	check(player.get_script().resource_path == "res://scripts/player.gd", "Player is the real scripts/player.gd (unmodified)")
	check(ground.is_usable(), "prototype ground usable")
	var spawn_logical: Vector3 = ground.world_to_logical(player.global_position)
	var ready := false
	for i in range(1800):
		await physics_frame
		if ground.is_ready_at(spawn_logical):
			ready = true
			break
	check(ready, "prototype ground ready at spawn")
	var controls: Label = scene.get_node("UI/Controls")
	check(controls != null and controls.text.contains("Q dig") and controls.text.to_lower().contains("sword flight"), "visible controls label lists dig and real Player sword flight")
	check(scene.get_tree().auto_accept_quit == false, "prototype intercepts window close for save completion")
	var landed := false
	for i in range(300):
		await physics_frame
		if player.is_physics_processing() and absf(player.global_position.y - ground.logical_to_world(Vector3(spawn_logical.x, ground.query_height(spawn_logical.x, spawn_logical.z), spawn_logical.z)).y) < 0.5:
			landed = true
			break
	check(landed, "real Player is simulated on voxel terrain collision (y=%.2f)" % player.global_position.y)
	var settle_start: Vector3 = player.global_position
	for i in range(300):
		await physics_frame
	var drift := Vector2(player.global_position.x - settle_start.x, player.global_position.z - settle_start.z).length()
	check(drift <= 1.0, "Player stays within 1 m of spawn for 5 s without input (drift %.3f m)" % drift)
	var flight: Node3D = scene.player_flight()
	check(flight != null and flight.get_parent() == player, "real Player sword flight node exposed (player.get('flight'))")
	if flight != null:
		check(flight.get("ground_provider") == ground, "sword flight bound to ground_provider ground")
		check(is_inf(float(flight.get("wall_limit"))) and is_inf(float(flight.get("ceiling"))), "sword flight bounds cleared (wall=%s ceiling=%s)" % [str(flight.get("wall_limit")), str(flight.get("ceiling"))])
		Input.action_press("fly")
		await physics_frame
		Input.action_release("fly")
		for i in range(60):
			await physics_frame
			if bool(flight.get("active")):
				break
		check(bool(flight.get("active")) and String(player.state) == "fly", "real Player sword flight mounts on the voxel world (state=%s)" % String(player.state))
		if bool(flight.get("active")):
			flight.call("dismount", "test")
			await physics_frame
			check(not bool(flight.get("active")), "real Player sword flight dismounts cleanly")
	scene.queue_free()
	await process_frame

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var host := Node3D.new()
	root.add_child(host)
	await _test_structure(host)
	await _test_surface_and_edits(host)
	await _test_origin_shift(host)
	await _test_far_coordinate_smoke(host)
	await _test_spawn_meadow(host)
	host.queue_free()
	await process_frame
	await _test_prototype()
	if checks < 100:
		failures += 1
		print("FAIL: only %d checks ran (expected >= 100); a script/parse error aborted a section" % checks)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
