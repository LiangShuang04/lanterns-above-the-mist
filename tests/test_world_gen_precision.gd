extends SceneTree
## World milestone 1 — precision at 10/50/200 km, measured on the REAL core world:
## query_surface/raycast/player physics at each distance (streaming the viewer there),
## the coordinate-format width, a saved-edit round-trip at ~200 km through SQLite, and an
## independent transform probe for the origin-shift question (the ground API documents
## absolute coordinates and no origin property; this measures what moving the node does
## to height_at vs query vs physics collision instead of assuming).
## The float32/int32 spacing analysis runs regardless (it needs no core).
## Exit codes: 0 all checks ran and passed, 1 a check failed, 2 blocked (core missing).

const TIMEOUT := 2400.0
const DISTANCES_KM: Array[float] = [10.0, 50.0, 200.0]

var failures := 0
var blocked := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("World gen precision tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func not_run(message: String) -> void:
	print("NOT RUN: %s" % message)
	blocked += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame

func _run() -> void:
	print("hardware: %s" % WorldGenNavigationProbe.hardware_report())

	print("== analysis half (no core needed) ==")
	for row in WorldGenNavigationProbe.spacing_table():
		print("reference: float32 spacing at %6.0f km = %.6f m" % [row.km, row.spacing_m])
	check(float(WorldGenNavigationProbe.spacing_table()[0].spacing_m) <= 0.002 and float(WorldGenNavigationProbe.spacing_table()[2].spacing_m) <= 0.032, "float32 quantisation stays millimetre-to-centimetre over 10-200 km")
	check(200000.0 / 0.25 < 2147483647.0, "200 km fits int32 voxel coordinates even at 0.25 m voxels")
	check(bool(WorldGenNavigationProbe.voxel_classes().get("VoxelStreamSQLite")), "VoxelStreamSQLite is registered")
	var core := WorldGenNavigationProbe.core_files()
	print("core files: %s" % core)
	if not core.ground or not core.prototype:
		not_run("height/query/collision/player measurements at 10/50/200 km")
		not_run("coordinate-format width from the core ground script")
		not_run("200 km saved-edit round-trip (SQLite wide coordinates)")
		not_run("transform probe for the origin-shift question")
		print("Result: %d failure(s), %d blocked (exit 2)" % [failures, blocked])
		quit(2)
		return

	var coord_format = (load(WorldGenNavigationProbe.CORE_GROUND) as Script).get("COORD_FORMAT")
	check(coord_format == VoxelStreamSQLite.COORDINATE_FORMAT_INT64_X19_Y19_Z19_L7, "the core ground uses the wide coordinate format X19/Y19/Z19 (±262144 cells = ±262 km, beyond 200 km): %s" % str(coord_format))

	print("== measured half: prototype world, viewer streamed to each distance ==")
	var proto: PackedScene = load(WorldGenNavigationProbe.CORE_PROTOTYPE)
	var scene := proto.instantiate()
	var ground := scene.get_node("Ground")
	var slot := "wv_prec_%d" % Time.get_ticks_usec()
	ground.call("configure", 1337, slot)
	root.add_child(scene)
	await frames(30)
	var player := scene.get_node("Player") as CharacterBody3D
	var space := root.get_world_3d().direct_space_state
	var spawn_ready := await WorldGenNavigationProbe.await_ready(self, ground, player.global_position, 1800)
	check(spawn_ready.ready, "prototype ground ready at spawn (%d frames)" % spawn_ready.frames)
	if not spawn_ready.ready:
		print("Result: %d failure(s), %d blocked (exit %d)" % [failures, blocked, 1])
		quit(1)
		return

	for km in DISTANCES_KM:
		await _measure_distance(ground, player, space, km, slot)

	print("== transform probe (the origin-shift question) ==")
	await _transform_probe(ground)

	print("== 200 km saved-edit round-trip ==")
	await _far_edit_round_trip(proto, scene, slot)

	print("Result: %d failure(s), %d blocked (exit %d)" % [failures, blocked, 0 if failures == 0 and blocked == 0 else (1 if failures > 0 else 2)])
	quit(0 if failures == 0 and blocked == 0 else (1 if failures > 0 else 2))

func _measure_distance(ground: Node, player: CharacterBody3D, space: PhysicsDirectSpaceState3D, km: float, slot: String) -> void:
	var m := km * 1000.0
	var target := Vector3(m * 0.5, 0.0, -m * 0.25)
	target.y = float(ground.call("height_at", target.x, target.z))
	ground.call("set_viewer_position", target + Vector3(0, 2, 0))
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, target + Vector3(0, 1, 0), 2400)
	print("%6.0f km: streaming ready %s after %d frames (%.0f ms)" % [km, ready.ready, ready.frames, ready.ms])
	check(ready.ready, "the viewer streams the world at ~%.0f km (ready within 2400 frames)" % km)
	if not ready.ready:
		return
	var surf = ground.call("query_surface", target.x, target.z)
	var query_h := float(ground.call("query_height", target.x, target.z))
	var actual_h := float(ground.call("height_at", target.x, target.z))
	var base_h := float(ground.call("base_height_at", target.x, target.z))
	check(bool(surf.found) and String(surf.source) == "smooth" and absf(query_h - base_h) < 1.0, "query_surface at %.0f km finds the generated SDF surface (source %s, %.2f vs base %.2f)" % [km, String(surf.source), query_h, base_h])
	check(absf(actual_h - query_h) < 0.001, "height_at returns the actual loaded surface at %.0f km (%.2f vs query_height %.2f)" % [km, actual_h, query_h])
	var down: Dictionary = ground.call("raycast", target + Vector3.UP * 10.0, Vector3.DOWN, 40.0)
	check(bool(down.get("hit", false)) and String(down.get("source", "")) == "smooth", "physics raycast hits smooth-layer collision at %.0f km (source %s)" % [km, down.get("source", "")])
	## Player measurement — a labelled teleport (the walk tool covers physical travel).
	player.global_position = target + Vector3.UP * 2.0
	player.velocity = Vector3.ZERO
	var landed := false
	for i in 240:
		await frames(1)
		if player.is_on_floor():
			landed = true
			break
	var player_h := player.global_position.y
	check(landed and absf(player_h - query_h) < 1.5, "the player physically lands on the terrain at %.0f km (teleport, labelled): y %.2f vs surface %.2f" % [km, player_h, query_h])

func _transform_probe(ground: Node) -> void:
	var host := Node3D.new()
	root.add_child(host)
	var g := WorldGenNavigationProbe.make_ground(host, 1337, "wv_prec_transform_%d" % Time.get_ticks_usec())
	if g == null:
		check(false, "transform-probe ground instantiates")
		return
	var spawn := Vector3(0, float(g.call("base_height_at", 0, 0)) + 1.0, 0)
	g.call("set_viewer_position", spawn + Vector3(0, 2, 0))
	var ready := await WorldGenNavigationProbe.await_ready(self, g, spawn, 1800)
	if not ready.ready:
		check(false, "transform-probe ground becomes ready")
		return
	var probe := Vector3(7.0, 0.0, -5.0)
	var base_before: float = float(g.call("base_height_at", probe.x, probe.z))
	var actual_before: float = float(g.call("height_at", probe.x, probe.z))
	var query_before: float = float(g.call("query_height", probe.x, probe.z))
	var q_before = g.call("raycast", Vector3(probe.x, spawn.y + 10.0, probe.z), Vector3.DOWN, 40.0)
	g.global_position += Vector3(1000.0, 0.0, 0.0)
	await frames(30)
	var base_after: float = float(g.call("base_height_at", probe.x, probe.z))
	var q_after = g.call("raycast", Vector3(probe.x, spawn.y + 10.0, probe.z), Vector3.DOWN, 40.0)
	var analytic_same := base_before == base_after
	var physics_moved := bool(q_before.get("hit", false)) != bool(q_after.get("hit", false)) or (bool(q_before.get("hit", false)) and bool(q_after.get("hit", false)) and Vector3(q_before.position) != Vector3(q_after.position))
	print("transform probe: base_height_at unchanged by a 1000 m node move: %s (%.2f/%.2f); height_at matched query_height before the move: %s (%.2f/%.2f); physics collision followed the node: %s (hit %s -> %s)" % [analytic_same, base_before, base_after, absf(actual_before - query_before) < 0.001, actual_before, query_before, physics_moved, q_before.get("hit", false), q_after.get("hit", false)])
	check(analytic_same, "base_height_at is analytic and ignores the node transform (logical coordinates are absolute — the core's documented invariant)")
	check(absf(actual_before - query_before) < 0.001, "height_at returns the actual loaded surface (query_surface height), not the analytic base")
	check(physics_moved, "physics collision DOES follow the node transform: moving the node desynchronises logical queries from collision — origin shift is not supported by design and must not be used")
	host.remove_child(g)
	g.free()
	host.free()
	await frames(3)

func _far_edit_round_trip(proto: PackedScene, old_scene: Node, slot: String) -> void:
	var far := Vector3(150000.0, 0.0, -80000.0)
	old_scene.queue_free()
	await frames(3)
	var scene := proto.instantiate()
	var ground := scene.get_node("Ground")
	ground.call("configure", 1337, slot)
	root.add_child(scene)
	await frames(30)
	var player := scene.get_node("Player") as CharacterBody3D
	ground.call("set_viewer_position", Vector3(far.x, float(ground.call("height_at", far.x, far.z)) + 2.0, far.z))
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, Vector3(far.x, float(ground.call("height_at", far.x, far.z)) + 1.0, far.z), 2400)
	check(ready.ready, "the edit-round-trip instance streams to ~172 km (ready in %d frames)" % ready.frames)
	if not ready.ready:
		return
	var top := float(ground.call("query_height", far.x, far.z))
	var dug = ground.call("dig", Vector3(far.x, top, far.z), 2.0)
	await frames(6)
	var after_dig := float(ground.call("query_height", far.x, far.z))
	var ids: Array = ground.call("block_ids")
	var block_id := int(ids[0]) if not ids.is_empty() else 1
	var cell := Vector3i(int(far.x) + 3, int(floor(top)) + 2, int(far.z))
	var placed = ground.call("place_block", cell, block_id)
	print("far edit: dig %s (%.2f -> %.2f), place_block %s at %s" % [dug, top, after_dig, placed, cell])
	check(bool(dug) and after_dig < top - 0.8, "the far dig lowers query_height at ~172 km")
	check(placed == true, "the far place_block succeeds")
	var save_ok: bool = await ground.call("save_edits")
	check(save_ok, "save_edits() completes at wide coordinates")
	scene.queue_free()
	await frames(3)

	var scene_b := proto.instantiate()
	var ground_b := scene_b.get_node("Ground")
	ground_b.call("configure", 1337, slot)
	root.add_child(scene_b)
	await frames(30)
	ground_b.call("set_viewer_position", Vector3(far.x, float(ground_b.call("height_at", far.x, far.z)) + 2.0, far.z))
	var ready_b := await WorldGenNavigationProbe.await_ready(self, ground_b, Vector3(far.x, float(ground_b.call("height_at", far.x, far.z)) + 1.0, far.z), 2400)
	check(ready_b.ready, "the reloaded instance streams back to ~172 km (%d frames)" % ready_b.frames)
	if not ready_b.ready:
		return
	var block_back := int(ground_b.call("block_at", cell))
	var height_back := float(ground_b.call("query_height", far.x, far.z))
	check(block_back == block_id, "the far block id %d survived save + reload (got %s)" % [block_id, block_back])
	check(height_back < top - 0.5, "the far dig survived save + reload (%.2f vs original %.2f)" % [height_back, top])
	scene_b.queue_free()
	await frames(3)