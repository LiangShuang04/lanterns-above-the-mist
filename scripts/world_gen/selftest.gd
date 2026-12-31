extends SceneTree
## Headless self-test for the isolated world prototype:
##   godot --headless --path . --script res://scripts/world_gen/selftest.gd
## Covers streaming + collision readiness, height/normal, dig/raise, block place/remove,
## SQLite save + reload persistence, a far (3 km) edit, and prototype.tscn load.

var failures := 0

func check(cond: bool, msg: String) -> void:
	print(("PASS " if cond else "FAIL ") + msg)
	if not cond:
		failures += 1

func _wait_ready(ground: Node, pos: Vector3, frames: int = 1200) -> bool:
	for i in range(frames):
		if ground.is_ready_at(pos):
			return true
		await physics_frame
	return false

func _run_ground() -> void:
	var host := Node3D.new()
	root.add_child(host)
	var slot := "selftest_%d" % Time.get_ticks_msec()
	var g: Node3D = load("res://scripts/world_gen/ground.gd").new()
	g.configure(4242, slot)
	host.add_child(g)
	var spawn := Vector3(0, g.height_at(0, 0) + 1.0, 0)
	g.set_viewer_position(spawn + Vector3(0, 2, 0))
	check(await _wait_ready(g, spawn), "spawn becomes ready (data + collision)")
	check(g.smooth_terrain != null and g.block_terrain != null, "both terrain nodes exposed")
	check(g.smooth_terrain.get_class() == "VoxelLodTerrain", "smooth layer is VoxelLodTerrain")
	check(g.smooth_terrain.get_mesher().get_class() == "VoxelMesherTransvoxel", "smooth mesher is Transvoxel")
	check(g.smooth_terrain.get_generator().get_class() == "VoxelGeneratorGraph", "smooth generator is VoxelGeneratorGraph")
	check(g.block_terrain.get_class() == "VoxelTerrain", "block layer is VoxelTerrain")
	check(g.block_terrain.get_mesher().get_class() == "VoxelMesherBlocky", "block mesher is Blocky")
	check(g.instancer != null and g.instancer.get_parent() == g.smooth_terrain, "VoxelInstancer is under SmoothTerrain")
	check(g.smooth_stream().database_path.ends_with(slot + "_smooth.sqlite"), "smooth SQLite db is per slot")
	check(g.block_stream().database_path.ends_with(slot + "_blocks.sqlite"), "block SQLite db is per slot")
	check(g.smooth_stream().preferred_coordinate_format == VoxelStreamSQLite.COORDINATE_FORMAT_INT64_X19_Y19_Z19_L7, "wide coordinate format")
	check(g.smooth_stream().database_path != g.block_stream().database_path, "separate databases per layer")
	check(g.instancer.debug_get_instance_counts().size() > 0, "foliage instances generated: %s" % str(g.instancer.debug_get_instance_counts()))

	# height_at matches the generated generator surface (within 1 m) and normal points up
	var surf = g.query_surface(0, 0)
	check(surf.get("found", false), "query_surface finds smooth terrain")
	check(absf(surf.position.y - g.height_at(0, 0)) < 1.0, "height_at matches generator surface (%.2f vs %.2f)" % [g.height_at(0, 0), surf.position.y])
	var n: Vector3 = g.normal_at(12, -7)
	check(n.y > 0.5 and absf(n.length() - 1.0) < 0.01, "normal_at is a unit up-facing vector")
	check(g.height_at(3000, 3000) != g.height_at(0, 0), "height is seeded/correlated to coordinates")

	# dig and raise
	var top: float = g.query_height(3, 3)
	var centre := Vector3(3.0, top, 3.0)
	var before_f: float = g.smooth_tool().get_voxel_f(Vector3i(3, floori(top) - 1, 3))
	check(g.dig(centre, 2.5), "dig succeeds at loaded LOD 0")
	await physics_frame
	await physics_frame
	var after_dig: float = g.query_height(3, 3)
	check(after_dig < top - 0.8, "dig lowers surface (%.2f -> %.2f)" % [top, after_dig])
	check(g.raise(Vector3(3.0, after_dig, 3.0), 2.0), "raise succeeds")
	await physics_frame
	await physics_frame
	var after_raise: float = g.query_height(3, 3)
	check(after_raise > after_dig, "raise lifts surface back (%.2f -> %.2f)" % [after_dig, after_raise])

	# blocks: prepare a spot above terrain near (4, ?, 4)
	var cx := 4
	var cz := 4
	var cy: int = int(floor(g.query_height(cx, cz))) + 3
	var cell := Vector3i(cx, cy, cz)
	var bcell := Vector3i(cx, cy, cz)
	check(g.place_block(bcell, 2), "place_block id 2 succeeds")
	check(not g.place_block(bcell + Vector3i(0, 1, 0), 999), "unknown block id rejected")
	check(g.block_at(bcell) == 2, "block_at reads placed id")
	await physics_frame
	await physics_frame
	var hit = g.raycast(Vector3(cx + 0.5, cy + 3.0, cz + 0.5), Vector3.DOWN, 10.0)
	check(hit.hit and hit.source == "block" and absf(hit.position.y - (cy + 1)) < 0.02, "placed block has crisp 1 m collision at y=%d (hit %s)" % [cy + 1, str(hit.position)])
	check(g.query_surface(cx + 0.5, cz + 0.5).source == "block", "query_surface sees build roof")
	check(g.remove_block(bcell) == 2, "remove_block returns previous id")
	check(g.place_block(bcell, 1), "re-place block id 1 for persistence")
	check(g.dig(centre, 2.5), "re-dig tunnel before save")
	var tracker_ok: bool = await g.save_edits()
	check(tracker_ok, "save_edits completes trackers and flushes")

	# reload from SQLite in a fresh ground node (same slot/seed)
	host.remove_child(g)
	g.free()
	await physics_frame
	var g2: Node3D = load("res://scripts/world_gen/ground.gd").new()
	g2.configure(4242, slot)
	host.add_child(g2)
	g2.set_viewer_position(spawn + Vector3(0, 2, 0))
	check(await _wait_ready(g2, spawn), "reloaded ground becomes ready")
	check(g2.block_at(bcell) == 1, "placed block persisted after reload")
	var persisted_top: float = g2.query_height(3, 3)
	check(persisted_top < top - 0.8, "dug surface persisted after reload (%.2f vs %.2f)" % [persisted_top, top])

	# 3 km traversal: far coordinates remain coherent and editable
	var far := Vector3(3000, 0, 3000)
	var fspawn := Vector3(far.x, g2.height_at(far.x, far.z) + 1.0, far.z)
	g2.set_viewer_position(fspawn + Vector3(0, 2, 0))
	check(await _wait_ready(g2, fspawn, 1800), "3 km away becomes ready")
	var fsurf = g2.query_surface(far.x, far.z)
	check(fsurf.found and absf(fsurf.position.y - g2.height_at(far.x, far.z)) < 1.0, "3 km height matches base (%.2f vs %.2f)" % [fsurf.position.y, g2.height_at(far.x, far.z)])
	var ftop: float = g2.query_height(far.x + 0.5, far.z + 0.5)
	var fcell := Vector3i(int(floor(far.x)) + 1, int(floor(ftop)) + 2, int(floor(far.z)) + 1)
	check(g2.place_block(fcell, 3), "place block at 3 km")
	check(g2.dig(Vector3(far.x + 2.0, ftop, far.z + 2.0), 2.0), "dig at 3 km")
	await g2.save_edits()
	host.remove_child(g2)
	g2.free()
	await physics_frame

func _run_scene() -> void:
	var packed: PackedScene = load("res://scenes/world_gen/prototype.tscn")
	check(packed != null, "prototype.tscn loads")
	if packed == null:
		return
	var scene: Node3D = packed.instantiate()
	root.add_child(scene)
	var ground = scene.get_node("Ground")
	var player = scene.get_node("Player")
	check(player.get_class() == "CharacterBody3D", "real Player instance present")
	var spawn: Vector3 = player.global_position
	var ready := false
	for i in range(1500):
		await physics_frame
		if ground.is_ready_at(spawn):
			ready = true
			break
	check(ready, "prototype ground ready at spawn")
	check(scene.get_node("UI/Controls") != null and scene.get_node("UI/Controls").text != "", "visible controls label")
	for i in range(120):
		await physics_frame
	var landed: bool = player.is_physics_processing() and player.global_position.y > spawn.y - 5.0
	check(landed, "player is simulated on terrain collision (y=%.2f)" % player.global_position.y)
	scene.queue_free()
	await process_frame

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	await _run_ground()
	await _run_scene()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
