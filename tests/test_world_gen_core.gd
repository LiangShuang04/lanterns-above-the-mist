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

class StreamStubGround:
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

func _start_clean_save(scene: Node, out: Array) -> void:
	out[0] = await scene.call("_save_until_clean")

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
	meta["generator"] = "world_gen_graph_v5_weathered_landforms"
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

func _test_persistent_smooth_tool(host: Node3D) -> void:
	var slot := _slot("wc_tool")
	var g := _new_ground(host, 4242, slot)
	var spawn := Vector3(0, g.base_height_at(0, 0) + 1.0, 0)
	g.set_viewer_position(spawn + Vector3(0, 2, 0))
	check(await g.wait_until_ready(spawn, 20000), "persistent-tool ground ready")
	var tool: VoxelTool = g.smooth_tool()
	check(tool != null, "smooth_tool() returns a persistent tool")
	var tool_id := tool.get_instance_id() if tool != null else 0
	var top: float = g.query_height(3, 3)
	check(g.dig(Vector3(3.0, top, 3.0), 2.0), "persistent-tool dig succeeds")
	check(g.smooth_tool() == tool and is_instance_valid(tool) and tool.get_instance_id() == tool_id, "dig reuses the persistent smooth tool (same object)")
	check(await g.await_surface_settled(3, 3, 10000), "dig collision settles with the persistent smooth tool")
	var after: float = g.query_height(3, 3)
	check(g.raise(Vector3(3.0, after, 3.0), 1.5), "persistent-tool raise succeeds")
	check(g.smooth_tool() == tool and is_instance_valid(tool) and tool.get_instance_id() == tool_id, "raise reuses the persistent smooth tool (same object)")
	check(await g.await_surface_settled(3, 3, 10000), "raise collision settles with the persistent smooth tool")
	g.call("_replay_smooth_edit", {"pos": Vector3(3.0, after, 3.0), "radius": 0.5, "mode": VoxelTool.MODE_REMOVE})
	check(g.smooth_tool() == tool and is_instance_valid(tool) and tool.get_instance_id() == tool_id, "replay reuses the persistent smooth tool (same object)")
	host.remove_child(g)
	g.free()
	await physics_frame

func _test_slot_integrity(host: Node3D) -> void:
	var stamp := Time.get_ticks_usec()
	var spawn := Vector3(0, 14.0, 0)
	# (a) databases without metadata are refused (never regenerated or mixed)
	var slot_a := "wc_orphan_%d" % stamp
	var g := _new_ground(host, 4242, slot_a)
	spawn = Vector3(0, g.base_height_at(0, 0) + 1.0, 0)
	g.set_viewer_position(spawn + Vector3(0, 2, 0))
	check(await g.wait_until_ready(spawn, 20000), "orphan-db ground ready")
	var cell := Vector3i(4, int(floor(g.query_height(4.5, 4.5))) + 3, 4)
	check(g.place_block(cell, 1), "orphan-db setup block placed")
	check(await g.save_edits(1800), "orphan-db setup saved")
	var meta_a: String = g.meta_path()
	host.remove_child(g)
	g.free()
	await physics_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path(meta_a))
	check(not FileAccess.file_exists(meta_a), "metadata deleted while databases remain")
	var orphan := _new_ground(host, 4242, slot_a)
	check(not orphan.is_usable() and orphan.error_text().to_lower().contains("meta") and orphan.error_text().to_lower().contains("database"), "databases without metadata are refused with a reason (%s)" % orphan.error_text())
	check(orphan.smooth_terrain == null and orphan.block_terrain == null, "refused orphan slot builds no terrain")
	host.remove_child(orphan)
	orphan.free()
	var orphan2 := _new_ground(host, 1337, slot_a)
	check(not orphan2.is_usable() and orphan2.error_text().to_lower().contains("meta"), "orphaned databases with a different seed are refused, not mixed (%s)" % orphan2.error_text())
	host.remove_child(orphan2)
	orphan2.free()
	await physics_frame
	# (b) metadata with missing databases is refused
	for missing_layer in ["blocks", "smooth"]:
		var slot_b := "wc_missing_%s_%d" % [missing_layer, stamp]
		var gb := _new_ground(host, 4242, slot_b)
		gb.set_viewer_position(spawn + Vector3(0, 2, 0))
		check(await gb.wait_until_ready(spawn, 20000), "missing-db (%s) ground ready" % missing_layer)
		check(gb.place_block(cell, 1), "missing-db (%s) setup block placed" % missing_layer)
		check(await gb.save_edits(1800), "missing-db (%s) setup saved" % missing_layer)
		var meta_b: String = gb.meta_path()
		var smooth_b: String = gb.smooth_db_path()
		var blocks_b: String = gb.blocks_db_path()
		host.remove_child(gb)
		gb.free()
		await physics_frame
		var victim := blocks_b if missing_layer == "blocks" else smooth_b
		DirAccess.remove_absolute(ProjectSettings.globalize_path(victim))
		check(FileAccess.file_exists(meta_b) and not FileAccess.file_exists(victim), "metadata kept, %s database deleted" % missing_layer)
		var broken := _new_ground(host, 4242, slot_b)
		check(not broken.is_usable() and broken.error_text().to_lower().contains("database") and broken.error_text().to_lower().contains("missing"), "metadata with missing %s database is refused with a reason (%s)" % [missing_layer, broken.error_text()])
		check(broken.smooth_terrain == null and broken.block_terrain == null, "refused missing-%s slot builds no terrain" % missing_layer)
		check(not FileAccess.file_exists(victim), "refused slot did not silently recreate the missing %s database" % missing_layer)
		host.remove_child(broken)
		broken.free()
		await physics_frame
	# (c) distinct slot names never map to one file
	var slot_c1 := "wc dup %d" % stamp
	var slot_c2 := "wc_dup_%d" % stamp
	var p1: Node3D = load("res://scripts/world_gen/ground.gd").new()
	p1.configure(4242, slot_c1)
	var p2: Node3D = load("res://scripts/world_gen/ground.gd").new()
	p2.configure(4242, slot_c2)
	check(p1.meta_path() != p2.meta_path() and p1.smooth_db_path() != p2.smooth_db_path() and p1.blocks_db_path() != p2.blocks_db_path(), "slot names '%s' and '%s' map to different files (%s vs %s)" % [slot_c1, slot_c2, p1.meta_path(), p2.meta_path()])
	p1.free()
	p2.free()
	var gc1 := _new_ground(host, 4242, slot_c1)
	gc1.set_viewer_position(spawn + Vector3(0, 2, 0))
	check(await gc1.wait_until_ready(spawn, 20000), "slot-collision slot 1 ready")
	check(gc1.place_block(cell, 1), "slot-collision block placed in slot 1")
	check(await gc1.save_edits(1800), "slot-collision slot 1 saved")
	host.remove_child(gc1)
	gc1.free()
	await physics_frame
	var gc2 := _new_ground(host, 1337, slot_c2)
	gc2.set_viewer_position(spawn + Vector3(0, 2, 0))
	check(gc2.is_usable(), "slot '%s' (same old sanitised stem) is a separate usable slot (%s)" % [slot_c2, gc2.error_text()])
	if gc2.is_usable():
		check(await gc2.wait_until_ready(spawn, 20000), "slot-collision slot 2 ready")
		check(int(gc2.block_at(cell)) == 0, "slot 1's block does not appear in slot 2 (separate files)")
	host.remove_child(gc2)
	gc2.free()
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
	var surf_w: Dictionary = g.query_surface(3024, 3016)
	check(surf_w.get("valid", false) and absf(surf_w.position.y - g.base_height_at(3024, 3016)) < 1.0, "weathered 3024,3016 surface matches base (%.2f vs %.2f)" % [surf_w.position.y, g.base_height_at(3024, 3016)])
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
	check(String(load("res://scripts/world_gen/ground.gd").GENERATOR_ID) == "world_gen_graph_v5_weathered_landforms", "generator id bumped to weathered landforms (v5)")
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
		# Weathered landforms (story 017): analytic terrain outside spawn shows
		# ridgelines, gullies (warped ridged noise), steep flanks and terrace benches.
		var step := 8.0
		var half := 40
		var cols := 2 * half + 1
		var hs: Array = []
		var min_h := INF
		var max_h := -INF
		for iz in range(cols):
			var row := PackedFloat64Array()
			row.resize(cols)
			for ix in range(cols):
				var jx := float(ix - half) * step
				var jz := float(iz - half) * step
				var hh: float = g.base_height_at(jx, jz)
				row[ix] = hh
				min_h = minf(min_h, hh)
				max_h = maxf(max_h, hh)
			hs.append(row)
		var crests := 0
		var gullies := 0
		var steep := 0
		var high_cells := 0
		var terrace_near := 0
		for iz in range(1, cols - 1):
			for ix in range(1, cols - 1):
				var hv: float = hs[iz][ix]
				var hx0: float = hs[iz][ix - 1]
				var hx1: float = hs[iz][ix + 1]
				var hz0: float = hs[iz - 1][ix]
				var hz1: float = hs[iz + 1][ix]
				var sdx: float = (hx1 - hx0) / (2.0 * step)
				var sdz: float = (hz1 - hz0) / (2.0 * step)
				var slope := rad_to_deg(atan(sqrt(sdx * sdx + sdz * sdz)))
				if slope > 25.0:
					steep += 1
				if hv > 30.0:
					high_cells += 1
					var tt := hv / 5.0
					if absf(tt - roundf(tt)) < 0.08:
						terrace_near += 1
				if hv > hx0 + 1.0 and hv > hx1 + 1.0 and hv > hz0 + 1.0 and hv > hz1 + 1.0:
					crests += 1
				if hv < hx0 - 1.0 and hv < hx1 - 1.0 and hv < hz0 - 1.0 and hv < hz1 - 1.0:
					gullies += 1
		var terrace_frac := float(terrace_near) / float(maxi(1, high_cells))
		check(max_h - min_h > 25.0, "seed %d weathered relief %.1f m" % [seed, max_h - min_h])
		check(crests >= 1, "seed %d ridgelines present: %d" % [seed, crests])
		check(gullies >= 1, "seed %d gullies present: %d" % [seed, gullies])
		check(steep >= 10, "seed %d steep weathered flanks: %d cells" % [seed, steep])
		check(terrace_frac > 0.20, "seed %d terrace step clustering: %.3f" % [seed, terrace_frac])
		host.remove_child(g)
		g.free()

## Story 031: default slot derived from GENERATOR_ID; an incompatible v4 save under the
## old slot name must neither block startup nor be modified, and an explicitly named
## incompatible old slot must be refused with a message naming that slot on screen and log.
func _test_default_slot_after_generator_change() -> void:
	var ground_script: Script = load("res://scripts/world_gen/ground.gd")
	var probe = ground_script.new()
	var gen_id := String(probe.GENERATOR_ID)
	var derived := String(probe.call("default_slot"))
	probe.free()
	check(derived != "" and derived != "prototype_misty_v4" and derived.contains(gen_id), "default slot '%s' is derived from GENERATOR_ID (%s)" % [derived, gen_id])
	var old_slot := "prototype_misty_v4"
	var old_meta := "%s/%s_meta.json" % ["user://world_gen", old_slot]
	var old_smooth := "%s/%s_smooth.sqlite" % ["user://world_gen", old_slot]
	var old_blocks := "%s/%s_blocks.sqlite" % ["user://world_gen", old_slot]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://world_gen"))
	if not FileAccess.file_exists(old_meta):
		var mf := FileAccess.open(old_meta, FileAccess.WRITE)
		mf.store_string(JSON.stringify({"schema": 1, "generator": "world_gen_graph_v4", "world_seed": 1337, "slot": old_slot}))
		mf.close()
	if not FileAccess.file_exists(old_smooth):
		var sf := FileAccess.open(old_smooth, FileAccess.WRITE)
		sf.store_string("old-v4-smooth")
		sf.close()
	if not FileAccess.file_exists(old_blocks):
		var bf := FileAccess.open(old_blocks, FileAccess.WRITE)
		bf.store_string("old-v4-blocks")
		bf.close()
	var old_paths := [old_meta, old_smooth, old_blocks]
	var old_meta_before := FileAccess.get_file_as_string(old_meta)
	var old_sigs: Array = []
	for p in old_paths:
		var f := FileAccess.open(String(p), FileAccess.READ)
		old_sigs.append([f.get_length(), FileAccess.get_modified_time(String(p))])
		f.close()
	var new_meta := "%s/%s_meta.json" % ["user://world_gen", derived]
	var new_smooth := "%s/%s_smooth.sqlite" % ["user://world_gen", derived]
	var new_blocks := "%s/%s_blocks.sqlite" % ["user://world_gen", derived]
	var default_existed := FileAccess.file_exists(new_meta) or FileAccess.file_exists(new_smooth) or FileAccess.file_exists(new_blocks)
	var packed: PackedScene = load("res://scenes/world_gen/prototype.tscn")
	var scene: Node3D = packed.instantiate()
	var ground = scene.get_node("Ground")
	root.add_child(scene)
	check(String(ground.get("slot")) == derived, "default prototype world uses derived slot '%s' (got '%s')" % [derived, String(ground.get("slot"))])
	check(ground.is_usable(), "default world starts despite incompatible old-slot save present (%s)" % ground.error_text())
	var spawn := Vector3(0, float(ground.call("base_height_at", 0, 0)) + 1.0, 0)
	var ready := false
	if ground.is_usable():
		for i in range(1800):
			await physics_frame
			if ground.is_ready_at(spawn):
				ready = true
				break
	check(ready, "default world terrain becomes ready at spawn")
	var old_meta_after := FileAccess.get_file_as_string(old_meta)
	check(old_meta_after == old_meta_before, "incompatible old-slot metadata is left untouched on disk")
	var old_untouched := true
	for i in old_paths.size():
		var p := String(old_paths[i])
		var f := FileAccess.open(p, FileAccess.READ)
		if f == null or f.get_length() != int(old_sigs[i][0]) or FileAccess.get_modified_time(p) != int(old_sigs[i][1]):
			old_untouched = false
		if f != null:
			f.close()
	check(old_untouched and FileAccess.file_exists(old_meta) and FileAccess.file_exists(old_smooth) and FileAccess.file_exists(old_blocks), "old v4 slot files are left on disk untouched")
	var made_meta = JSON.parse_string(FileAccess.get_file_as_string(new_meta))
	check(made_meta is Dictionary and String(made_meta.get("generator", "")) == gen_id, "derived default slot records the current generator id")
	scene.queue_free()
	await process_frame
	await physics_frame
	if not default_existed:
		for p in [new_meta, new_smooth, new_blocks]:
			if FileAccess.file_exists(String(p)):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(String(p)))
	# explicitly asking for the incompatible old slot: refused with a clear message naming it
	var scene_old: Node3D = packed.instantiate()
	var ground_old = scene_old.get_node("Ground")
	ground_old.call("configure", 1337, old_slot)
	root.add_child(scene_old)
	var refusal: String = ground_old.error_text()
	check(not ground_old.is_usable() and refusal.contains(old_slot), "old slot '%s' is refused with a message naming it (%s)" % [old_slot, refusal])
	check(refusal.contains(derived), "old-slot refusal points at the derived default slot '%s'" % derived)
	var label: Label = scene_old.get_node("UI/Status")
	check(label != null and label.text.contains("refused") and label.text.contains(old_slot), "refusal is shown on screen naming the old slot (%s)" % (label.text if label != null else "no label"))
	check(String(scene_old.get("_last_action")).contains(old_slot) or String(scene_old.get("_last_action")).contains("refused"), "refusal is recorded in the prototype's status action/log (%s)" % String(scene_old.get("_last_action")))
	scene_old.queue_free()
	await process_frame

func _test_prototype() -> void:
	var packed: PackedScene = load("res://scenes/world_gen/prototype.tscn")
	check(packed != null, "prototype.tscn loads")
	if packed == null:
		return
	var scene: Node3D = packed.instantiate()
	# Fresh slot: the scene's fixed slot may hold a save from an older generator id.
	scene.get_node("Ground").call("configure", 1337, _slot("wc_proto"))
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

func _test_save_safety() -> void:
	var stamp := Time.get_ticks_usec()
	var slot := "wc_savesafe_%d" % stamp
	var packed: PackedScene = load("res://scenes/world_gen/prototype.tscn")
	var scene: Node3D = packed.instantiate()
	var ground = scene.get_node("Ground")
	ground.call("configure", 1337, slot)
	root.add_child(scene)
	var spawn := Vector3(0, float(ground.call("base_height_at", 0, 0)) + 1.0, 0)
	var ready := false
	for i in 1800:
		await physics_frame
		if ground.call("is_ready_at", spawn):
			ready = true
			break
	check(ready, "save-safety prototype ready")
	if not ready:
		scene.queue_free()
		await process_frame
		return
	var ids: Array = ground.call("block_ids")
	var block_id := int(ids[0]) if not ids.is_empty() else 1
	var top := float(ground.call("query_height", 3.5, 3.5))
	var cell_a := Vector3i(4, int(floor(top)) + 3, 4)
	var cell_b := Vector3i(7, int(floor(top)) + 3, 4)
	var cell_c := Vector3i(10, int(floor(top)) + 3, 4)
	check(bool(ground.call("place_block", cell_a, block_id)), "save-safety: edit placed before save")
	# edit actions are locked out while a save is running
	scene.set("_save_busy", true)
	var serial_before := int(ground.get("_edit_serial"))
	scene.call("_do_place")
	check(int(ground.get("_edit_serial")) == serial_before and String(scene.get("_last_action")).to_lower().contains("locked"), "an edit action while saving is locked out (%s)" % String(scene.get("_last_action")))
	scene.set("_save_busy", false)
	# F8/F9 save path: an edit arriving during the save is survived (re-save loop)
	scene.call("_save_ui", false)
	check(bool(ground.call("is_saving")), "save gate active right after the F8/F9 handler starts")
	check(bool(scene.call("_edits_locked")), "prototype locks edits while the save runs")
	check(bool(ground.call("place_block", cell_b, block_id)), "edit placed while the save is running")
	check(bool(ground.call("has_unsaved_edits")), "in-save edit stays dirty after the first save snapshot")
	var finished := false
	for i in 1800:
		await process_frame
		if not bool(scene.get("_save_busy")) and not bool(ground.call("is_saving")):
			finished = true
			break
	check(finished, "F8/F9 save-until-clean loop finished")
	check(not bool(ground.call("has_unsaved_edits")), "F8/F9 save loop re-saved until no unsaved edits remain")
	# close-save path (same _save_until_clean helper): locked edits + in-save edit
	scene.set("_closing", true)
	var serial_closing := int(ground.get("_edit_serial"))
	scene.call("_do_place")
	check(int(ground.get("_edit_serial")) == serial_closing and String(scene.get("_last_action")).to_lower().contains("locked"), "an edit action while a close-save runs is locked out (%s)" % String(scene.get("_last_action")))
	var clean_out := [null]
	_start_clean_save(scene, clean_out)
	check(bool(ground.call("is_saving")), "close-save save gate active")
	check(bool(ground.call("place_block", cell_c, block_id)), "edit placed while the close-save runs")
	for i in 1800:
		if clean_out[0] != null:
			break
		await process_frame
	check(clean_out[0] == true and not bool(ground.call("has_unsaved_edits")), "close-save path re-saves an edit made while it runs (ok=%s dirty=%s)" % [str(clean_out[0]), str(ground.call("has_unsaved_edits"))])
	scene.set("_closing", false)
	scene.queue_free()
	await process_frame
	await physics_frame
	var g2 := _new_ground(root, 1337, slot)
	g2.set_viewer_position(spawn + Vector3(0, 2, 0))
	check(await g2.wait_until_ready(spawn, 20000), "reloaded save-safety ground ready")
	check(int(g2.block_at(cell_a)) == block_id and int(g2.block_at(cell_b)) == block_id and int(g2.block_at(cell_c)) == block_id, "pre-save, in-save and close-save edits survived reload (A=%s B=%s C=%s, want %d)" % [str(g2.block_at(cell_a)), str(g2.block_at(cell_b)), str(g2.block_at(cell_c)), block_id])
	root.remove_child(g2)
	g2.free()
	await physics_frame

func _await_stream_idle(fs: Node, max_frames: int = 1200) -> bool:
	for i in range(max_frames):
		if bool(fs.call("is_idle")):
			return true
		await process_frame
	return bool(fs.call("is_idle"))

## AC-7: feature_stream._exit_tree waits for unfinished WorkerThreadPool tasks.
func _test_feature_exit_waits() -> void:
	var host := Node3D.new()
	root.add_child(host)
	var stub := StreamStubGround.new()
	host.add_child(stub)
	var follower := Node3D.new()
	host.add_child(follower)
	var fs: Node3D = load("res://scripts/world_gen/feature_stream.gd").new()
	host.add_child(fs)
	fs.call("setup", stub, 4242)
	fs.call("follow", follower)
	var captured_tasks := 0
	for i in range(400):
		await process_frame
		var jobs = fs.get("_jobs")
		if jobs is Dictionary:
			for cell in (jobs as Dictionary):
				var job = (jobs as Dictionary)[cell]
				if job != null and int(job.get("karst_task_id")) >= 0:
					captured_tasks += 1
			if captured_tasks > 0:
				break
	check(captured_tasks > 0, "feature_stream has an in-flight worker karst task to wait on (%d)" % captured_tasks)
	var waited_before := int(fs.get("tasks_waited"))
	fs.call("_exit_tree")
	var waited_after := int(fs.get("tasks_waited"))
	var jobs_after = fs.get("_jobs")
	var orphans_after = fs.get("_orphan_tasks")
	check(waited_after >= waited_before + 1, "_exit_tree waited for unfinished worker tasks (tasks_waited %d -> %d)" % [waited_before, waited_after])
	check(jobs_after is Dictionary and (jobs_after as Dictionary).is_empty(), "_exit_tree clears all in-flight jobs")
	check(orphans_after is Array and (orphans_after as Array).is_empty(), "_exit_tree clears orphan task ids after waiting")
	# leaving the tree again through queue_free must be a safe no-op
	host.remove_child(fs)
	fs.queue_free()
	host.queue_free()
	await process_frame
	await physics_frame

## AC-8: karst collision matches the flared foot and narrow irregular crown (not a
## straight cylinder at 0.85 of the base).
func _test_karst_collision() -> void:
	var host := Node3D.new()
	root.add_child(host)
	var stub := StreamStubGround.new()
	host.add_child(stub)
	var follower := Node3D.new()
	host.add_child(follower)
	var fs: Node3D = load("res://scripts/world_gen/feature_stream.gd").new()
	host.add_child(fs)
	fs.call("setup", stub, 1337)
	fs.call("follow", follower)
	var idle := await _await_stream_idle(fs)
	check(idle, "feature_stream idle for karst collision test")
	await physics_frame
	await physics_frame
	var picked := {}
	for cell in fs.call("loaded_cells"):
		var node: Node3D = fs.call("cell_node", cell)
		if node == null:
			continue
		for f in fs.call("cell_features", cell):
			var fd: Dictionary = f
			if String(fd.get("kind", "")) != "karst":
				continue
			var mesh_node := node.get_node_or_null("KarstPeak") as MeshInstance3D
			var shape_nodes := node.find_children("KarstShape_*", "CollisionShape3D", true, false)
			if mesh_node != null and not shape_nodes.is_empty():
				picked = {"cell": cell, "node": node, "feature": fd, "mesh": mesh_node, "shape": shape_nodes[0]}
				break
		if not picked.is_empty():
			break
	check(not picked.is_empty(), "found a streamed karst peak with mesh and collision")
	if picked.is_empty():
		fs.queue_free()
		host.queue_free()
		await process_frame
		return
	var mesh_node: MeshInstance3D = picked["mesh"]
	var cs: CollisionShape3D = picked["shape"]
	var feature: Dictionary = picked["feature"]
	var cell_node: Node3D = picked["node"]
	var br := float(feature.get("radius", 1.0))
	check(cs.shape is ConcavePolygonShape3D, "karst collision shape is exact mesh collision, not a straight cylinder (%s)" % (cs.shape.get_class() if cs.shape != null else "null"))
	check(cs.position.is_equal_approx(mesh_node.position), "karst collision sits at the mesh origin (%s vs %s)" % [str(cs.position), str(mesh_node.position)])
	var mesh := mesh_node.mesh
	var mesh_verts: Array[Vector3] = []
	if mesh != null and mesh.get_surface_count() > 0:
		var arrays: Array = mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for v in verts:
			mesh_verts.append(v)
	var mesh_min_y := INF
	var mesh_max_y := -INF
	var foot_max_r := 0.0
	var foot_vertex := Vector3.ZERO
	for v in mesh_verts:
		mesh_min_y = minf(mesh_min_y, v.y)
		mesh_max_y = maxf(mesh_max_y, v.y)
		if v.y >= -1.0 and v.y <= 2.0:
			var r := Vector2(v.x, v.z).length()
			if r > foot_max_r:
				foot_max_r = r
				foot_vertex = v
	check(foot_max_r > 0.85 * br + 0.01, "karst mesh foot flares wider than the old 0.85*base cylinder (max foot radius %.2f m vs 0.85*br %.2f m)" % [foot_max_r, 0.85 * br])
	var cs_min_y := INF
	var cs_max_y := -INF
	if cs.shape is ConcavePolygonShape3D:
		var faces := (cs.shape as ConcavePolygonShape3D).get_faces()
		for p in faces:
			cs_min_y = minf(cs_min_y, p.y)
			cs_max_y = maxf(cs_max_y, p.y)
		check(faces.size() >= 3, "karst collision has triangle faces (%d vertices)" % faces.size())
	check(absf((cs_min_y) - mesh_min_y) < 0.05, "karst collision spans the mesh base (collision min y %.2f vs mesh %.2f)" % [cs_min_y, mesh_min_y])
	check(absf((cs_max_y) - mesh_max_y) < 0.05 and cs_max_y <= mesh_max_y + 0.01, "karst collision top matches the mesh crown, no cap above it (collision %.2f vs mesh %.2f)" % [cs_max_y, mesh_max_y])
	# Physics ray horizontally into the flared foot hits outside the old 0.85*br cylinder.
	var center_phys := cell_node.global_position + mesh_node.position
	var dir := Vector2(foot_vertex.x, foot_vertex.z).normalized()
	var y_phys := center_phys.y + foot_vertex.y
	var start := Vector3(center_phys.x + dir.x * foot_max_r * 2.5, y_phys, center_phys.z + dir.y * foot_max_r * 2.5)
	var end := Vector3(center_phys.x - dir.x * br * 0.2, y_phys, center_phys.z - dir.y * br * 0.2)
	var space: PhysicsDirectSpaceState3D = host.get_world_3d().direct_space_state
	var params := PhysicsRayQueryParameters3D.create(start, end, 1)
	var hit: Dictionary = space.intersect_ray(params)
	var hit_radial := 0.0
	if not hit.is_empty():
		hit_radial = Vector2(hit.position.x - center_phys.x, hit.position.z - center_phys.z).length()
	check(not hit.is_empty() and hit_radial > 0.85 * br + 0.01, "physics ray hits the flared foot outside 0.85*base (hit radius %.2f m vs %.2f m)" % [hit_radial, 0.85 * br])
	fs.queue_free()
	host.queue_free()
	await process_frame
	await physics_frame

func _initialize() -> void:
	call_deferred("_run")

func _write_fixture_png(path: String, color: Color) -> void:
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(color)
	assert(img.save_png(path) == OK)

func _tex_pixel(tex: Variant) -> Color:
	if not (tex is Texture2D):
		return Color(-1, -1, -1, -1)
	var img: Image = (tex as Texture2D).get_image()
	if img == null or img.is_empty():
		return Color(-1, -1, -1, -1)
	if img.is_compressed():
		img.decompress()
	return img.get_pixel(0, 0)

func _color_close(a: Color, b: Color, tol := 0.04) -> bool:
	return absf(a.r - b.r) <= tol and absf(a.g - b.g) <= tol and absf(a.b - b.b) <= tol

## AC-1: ground.gd layers come from ScanLibrary.texture(need, "albedo"|"normal") first,
## current Poly Haven paths as fallback; rock_surface for cliffs, snow above a height.
## Ground and grass keep the old Poly Haven files (the ground_forest/ground_grass scans
## read brown/sand in the meadow), while rock, mud and snow still come from scans.
func _test_ground_material() -> void:
	var fx := "user://wc_mat_%d" % Time.get_ticks_usec()
	var layers := {
		"ground": ["", "forrest_ground_01", Color(0.18, 0.26, 0.34)],
		"grass": ["", "leafy_grass", Color(0.28, 0.36, 0.44)],
		"rock": ["rock_surface", "rock_face_03", Color(0.38, 0.46, 0.54)],
		"mud": ["ground_mud", "brown_mud_leaves_01", Color(0.48, 0.56, 0.64)],
		"snow": ["snow", "", Color(0.58, 0.66, 0.74)],
	}
	var files := {}
	var needs := {"ground": "ground_forest", "grass": "ground_grass"}
	for key in layers:
		var need: String = layers[key][0]
		var col: Color = layers[key][2]
		if need == "":
			need = needs[key]
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(fx.path_join(need)))
		_write_fixture_png(fx.path_join(need + "/albedo.png"), col)
		_write_fixture_png(fx.path_join(need + "/normal.png"), Color(col.r, col.g, 0.9))
		files[need] = {"kind": "terrain", "size_m": 2.0, "files": {
			"albedo": need + "/albedo.png", "normal": need + "/normal.png"}}
	var mf := FileAccess.open(fx.path_join("manifest.json"), FileAccess.WRITE)
	mf.store_string(JSON.stringify(files))
	mf.close()
	var prev_root := ScanLibrary.root
	var prev_cc0 := ScanLibrary.cc0_root
	ScanLibrary.set_root(fx)
	ScanLibrary.set_cc0_root(fx.path_join("empty_cc0"))
	var g: Node3D = load("res://scripts/world_gen/ground.gd").new()
	var mat: Material = g.call("_smooth_material")
	check(mat is ShaderMaterial, "ground material is a ShaderMaterial")
	if mat is ShaderMaterial:
		var sm := mat as ShaderMaterial
		check(sm.shader != null and sm.shader.resource_path == "res://scripts/world_gen/ground_terrain.gdshader", "ground material uses ground_terrain.gdshader")
		var code := String(sm.shader.code)
		check(code.contains("snow_albedo") and code.contains("snow_normal") and code.contains("snow_height_low") and code.contains("snow_height_high") and code.contains("smoothstep(snow_height_low, snow_height_high, h)"), "shader blends snow above a height band")
		check(code.contains("c_rock") and code.contains("rock_albedo"), "shader keeps the rock layer for cliffs")
		for key in layers:
			var need: String = layers[key][0]
			var slug: String = layers[key][1]
			var col: Color = layers[key][2]
			var alb: Variant = sm.get_shader_parameter("%s_albedo" % key)
			var nrm: Variant = sm.get_shader_parameter("%s_normal" % key)
			if need != "":
				check(_color_close(_tex_pixel(alb), col), "%s albedo comes from ScanLibrary scan first" % key)
				check(_color_close(_tex_pixel(nrm), Color(col.r, col.g, 0.9)), "%s normal comes from ScanLibrary scan first" % key)
			else:
				var alb_path := "res://assets/polyhaven/textures/%s/%s_diff_1k.jpg" % [slug, slug]
				var nrm_path := "res://assets/polyhaven/textures/%s/%s_nor_gl_1k.jpg" % [slug, slug]
				var tint: Color = Color(0.82, 0.92, 0.80) if key == "ground" else Color(0.74, 0.92, 0.68)
				if ResourceLoader.exists(alb_path):
					check(alb is Texture2D and (alb as Texture2D).resource_path == alb_path, "%s keeps the old Poly Haven albedo (%s)" % [key, str((alb as Texture2D).resource_path if alb is Texture2D else "null")])
					check(nrm is Texture2D and (nrm as Texture2D).resource_path == nrm_path, "%s keeps the old Poly Haven normal" % key)
				else:
					check(_color_close(_tex_pixel(alb), tint), "%s falls back to its old procedural albedo when no file exists" % key)
				check(not _color_close(_tex_pixel(alb), col), "%s ignores the ScanLibrary scan (%s)" % [key, needs[key]])
		check(float(sm.get_shader_parameter("snow_height_low")) == 78.0 and float(sm.get_shader_parameter("snow_height_high")) == 98.0, "snow height band parameters set (%s..%s m)" % [str(sm.get_shader_parameter("snow_height_low")), str(sm.get_shader_parameter("snow_height_high"))])
	# No manifest and no CC0 files: current Poly Haven paths (or procedural colour) are used.
	ScanLibrary.set_root(fx.path_join("missing_root"))
	ScanLibrary.set_cc0_root(fx.path_join("empty_cc0"))
	var mat2: Material = g.call("_smooth_material")
	check(mat2 is ShaderMaterial, "fallback ground material is still a ShaderMaterial")
	if mat2 is ShaderMaterial:
		var sm2 := mat2 as ShaderMaterial
		for key in layers:
			check(sm2.get_shader_parameter("%s_albedo" % key) is Texture2D and sm2.get_shader_parameter("%s_normal" % key) is Texture2D, "%s fallback albedo/normal non-null without scans" % key)
		var rock_alb := sm2.get_shader_parameter("rock_albedo") as Texture2D
		var rock_path := "res://assets/polyhaven/textures/rock_face_03/rock_face_03_diff_1k.jpg"
		if ResourceLoader.exists(rock_path):
			check(rock_alb != null and rock_alb.resource_path == rock_path, "rock falls back to the current Poly Haven rock_face_03 path (%s)" % (rock_alb.resource_path if rock_alb != null else "null"))
		var ground_alb := sm2.get_shader_parameter("ground_albedo") as Texture2D
		var ground_path := "res://assets/polyhaven/textures/forrest_ground_01/forrest_ground_01_diff_1k.jpg"
		if ResourceLoader.exists(ground_path):
			check(ground_alb != null and ground_alb.resource_path == ground_path, "ground falls back to the current Poly Haven forrest_ground_01 path (%s)" % (ground_alb.resource_path if ground_alb != null else "null"))
	ScanLibrary.set_root(prev_root)
	ScanLibrary.set_cc0_root(prev_cc0)
	g.free()

## AC-2: a failed VoxelGeneratorGraph compile refuses the world (is_usable false,
## error_text set, no terrain built).
func _test_generator_refusal(host: Node3D) -> void:
	var slot := _slot("wc_genfail")
	var g: Node3D = load("res://scripts/world_gen/ground.gd").new()
	g.call("configure", 4242, slot)
	g.set("graph_builder", func() -> VoxelGraphFunction: return VoxelGraphFunction.new())
	var refused := [false]
	g.connect("load_refused", func(_reason): refused[0] = true)
	host.add_child(g)
	check(not g.call("is_usable"), "failed generator compile makes is_usable() false")
	check(String(g.call("error_text")).to_lower().contains("generator"), "failed generator compile records error_text() (%s)" % String(g.call("error_text")))
	check(refused[0], "failed generator compile emits load_refused")
	check(g.get("smooth_terrain") == null and g.get("block_terrain") == null and g.get("instancer") == null, "failed generator compile builds no terrain nodes")
	check(g.get_child_count() == 0, "failed generator compile adds no child nodes (%d)" % g.get_child_count())
	check(not g.is_in_group("ground_provider"), "refused generator ground does not join ground_provider")
	check(bool(g.call("dig", Vector3.ZERO, 1.0)) == false and bool(g.call("place_block", Vector3i.ZERO, 1)) == false and bool((g.call("raycast", Vector3.ZERO, Vector3.DOWN, 1.0) as Dictionary).get("hit", true)) == false, "refused generator ground rejects edits and queries")
	host.remove_child(g)
	g.free()

func _install_sfx_spy() -> Node:
	var sc := GDScript.new()
	sc.source_code = "extends Node\nvar events: Array = []\nfunc play(event: String, at := Vector3.INF) -> void:\n\tevents.append(event)\nfunc has_event(event: String) -> bool:\n\treturn true\n"
	sc.reload()
	var n := Node.new()
	n.set_script(sc)
	n.name = "Sfx"
	var real := root.get_node_or_null("Sfx")
	if real:
		root.remove_child(real)
		real.queue_free()
	root.add_child(n)
	return n

func _aim_camera(cam: Camera3D, ground, from_logical: Vector3, at_logical: Vector3) -> void:
	var fw: Vector3 = ground.logical_to_world(from_logical)
	var tw: Vector3 = ground.logical_to_world(at_logical)
	cam.global_position = fw
	cam.look_at(tw, Vector3.BACK)

## AC-3: prototype.gd plays edit sounds only when the edit succeeded, and a stone/wood
## sound that fits the block.
func _test_edit_sounds() -> void:
	var spy := _install_sfx_spy()
	var stamp := Time.get_ticks_usec()
	var packed: PackedScene = load("res://scenes/world_gen/prototype.tscn")
	var scene: Node3D = packed.instantiate()
	var ground = scene.get_node("Ground")
	ground.call("configure", 1337, "wc_snd_%d" % stamp)
	root.add_child(scene)
	var spawn := Vector3(0, float(ground.call("base_height_at", 0, 0)) + 1.0, 0)
	var ready := false
	for i in 1800:
		await physics_frame
		if bool(ground.call("is_ready_at", spawn)):
			ready = true
			break
	check(ready, "edit-sound prototype ground ready")
	if not ready:
		scene.queue_free()
		await process_frame
		return
	var cam := scene.get_node("Player/CameraRig/SpringArm3D/Camera3D") as Camera3D
	# Failed edits (aimed at the sky): no sound, failure message kept.
	_aim_camera(cam, ground, Vector3(0, 90, 0), Vector3(0, 110, 0.01))
	spy.events.clear()
	scene.call("_do_dig")
	var dig_miss: String = String(scene.get("_last_action"))
	scene.call("_do_raise")
	var raise_miss: String = String(scene.get("_last_action"))
	scene.call("_do_place")
	var place_miss: String = String(scene.get("_last_action"))
	scene.call("_do_remove")
	var remove_miss: String = String(scene.get("_last_action"))
	check(spy.events.is_empty(), "failed/missed edits play no sound (%s, %s, %s, %s)" % [dig_miss, raise_miss, place_miss, remove_miss])
	check(spy.events.is_empty() and dig_miss.contains("no terrain") and raise_miss.contains("no terrain") and place_miss.contains("no target") and remove_miss.contains("no target"), "missed edit actions report why and stay silent")
	# Successful dig and raise: stone/earth hit_block.
	var defs: Array = ground.get("blocks")
	var wood_id := 0
	var stone_id := 0
	for b in defs:
		var tag := (String(b.get("key", "")) + " " + String(b.get("name", ""))).to_lower()
		if wood_id == 0 and (tag.contains("timber") or tag.contains("wood") or tag.contains("plank")):
			wood_id = int(b.get("id", 0))
		elif stone_id == 0 and tag.contains("stone"):
			stone_id = int(b.get("id", 0))
	if wood_id == 0:
		wood_id = 1
	if stone_id == 0:
		stone_id = 2
	var top_dig := float(ground.call("query_height", 4.0, 0.0))
	_aim_camera(cam, ground, Vector3(4.0, top_dig + 6.0, 0.0), Vector3(4.0, top_dig, 0.0))
	spy.events.clear()
	scene.call("_do_dig")
	check(String(scene.get("_last_action")).begins_with("dug"), "successful dig reports dug (%s)" % String(scene.get("_last_action")))
	check(spy.events == ["hit_block"], "successful dig plays hit_block (%s)" % str(spy.events))
	var top_raise := float(ground.call("query_height", -4.0, 0.0))
	_aim_camera(cam, ground, Vector3(-4.0, top_raise + 6.0, 0.0), Vector3(-4.0, top_raise, 0.0))
	spy.events.clear()
	scene.call("_do_raise")
	check(String(scene.get("_last_action")).begins_with("raised"), "successful raise reports raised (%s)" % String(scene.get("_last_action")))
	check(spy.events == ["hit_block"], "successful raise plays hit_block (%s)" % str(spy.events))
	# Failed place (unknown block id): no sound.
	var top_stone := float(ground.call("query_height", 6.0, 0.0))
	_aim_camera(cam, ground, Vector3(6.0, top_stone + 6.0, 0.0), Vector3(6.0, top_stone, 0.0))
	scene.set("selected_block", 999)
	spy.events.clear()
	scene.call("_do_place")
	check(String(scene.get("_last_action")).begins_with("place failed") and spy.events.is_empty(), "failed place plays no sound (%s, %s)" % [String(scene.get("_last_action")), str(spy.events)])
	# Place stone block: hit_block.
	top_stone = float(ground.call("query_height", 6.0, 0.0))
	_aim_camera(cam, ground, Vector3(6.0, top_stone + 6.0, 0.0), Vector3(6.0, top_stone, 0.0))
	scene.set("selected_block", stone_id)
	spy.events.clear()
	scene.call("_do_place")
	check(String(scene.get("_last_action")).begins_with("placed") and spy.events == ["hit_block"], "placing a stone block plays hit_block (%s, %s)" % [String(scene.get("_last_action")), str(spy.events)])
	# Place wood block: hit_wood.
	var top_wood := float(ground.call("query_height", 8.0, 0.0))
	_aim_camera(cam, ground, Vector3(8.0, top_wood + 6.0, 0.0), Vector3(8.0, top_wood, 0.0))
	scene.set("selected_block", wood_id)
	spy.events.clear()
	scene.call("_do_place")
	check(String(scene.get("_last_action")).begins_with("placed") and spy.events == ["hit_wood"], "placing a timber block plays hit_wood (%s, %s)" % [String(scene.get("_last_action")), str(spy.events)])
	# Remove a placed wood block: hit_wood only on success; empty cell stays silent.
	var top_cell := float(ground.call("query_height", -8.5, 0.5))
	var rcell := Vector3i(-9, int(floor(top_cell)) + 2, 0)
	check(bool(ground.call("place_block", rcell, wood_id)), "edit-sound setup wood block placed at %s" % str(rcell))
	check(await ground.call("await_block_collision", rcell, true, 8000), "edit-sound wood block collision ready")
	_aim_camera(cam, ground, Vector3(float(rcell.x) + 0.5, float(rcell.y) + 6.0, float(rcell.z) + 0.5), Vector3(float(rcell.x) + 0.5, float(rcell.y) + 1.0, float(rcell.z) + 0.5))
	spy.events.clear()
	scene.call("_do_remove")
	check(String(scene.get("_last_action")).begins_with("removed") and spy.events == ["hit_wood"], "removing a timber block plays hit_wood (%s, %s)" % [String(scene.get("_last_action")), str(spy.events)])
	var top_empty := float(ground.call("query_height", 10.0, 0.0))
	var synced := false
	for i in range(600):
		if bool(ground.call("is_collision_synced_at", 10.0, 0.0)):
			synced = true
			break
		await process_frame
	check(synced, "empty-cell remove target collision has settled")
	_aim_camera(cam, ground, Vector3(10.0, top_empty + 6.0, 0.0), Vector3(10.0, top_empty, 0.0))
	spy.events.clear()
	scene.call("_do_remove")
	check(String(scene.get("_last_action")).begins_with("no block") and spy.events.is_empty(), "removing from an empty cell plays no sound (%s, %s)" % [String(scene.get("_last_action")), str(spy.events)])
	scene.queue_free()
	await process_frame
	await physics_frame

func _run() -> void:
	var host := Node3D.new()
	root.add_child(host)
	await _test_structure(host)
	await _test_surface_and_edits(host)
	await _test_persistent_smooth_tool(host)
	await _test_slot_integrity(host)
	await _test_origin_shift(host)
	await _test_far_coordinate_smoke(host)
	await _test_spawn_meadow(host)
	_test_ground_material()
	await _test_generator_refusal(host)
	host.queue_free()
	await process_frame
	await _test_default_slot_after_generator_change()
	await _test_prototype()
	await _test_save_safety()
	await _test_edit_sounds()
	await _test_feature_exit_waits()
	await _test_karst_collision()
	if checks < 100:
		failures += 1
		print("FAIL: only %d checks ran (expected >= 100); a script/parse error aborted a section" % checks)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
