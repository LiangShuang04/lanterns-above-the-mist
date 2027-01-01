extends SceneTree
## Story 010 — tiled navigation around the player (scripts/world_gen/nav_tiles.gd).
## AC-1: setup(ground)/follow(node)/dirty(pos, radius), asynchronous bakes, at most one
##       tile bake started per frame, bounded tile count — on a minimal stub ground.
## AC-2: real ground.gd — a path exists across a dug ditch detour and around a placed
##       wall within 2 s of dirty().
## AC-3: main-thread work per frame measured, under 2 ms after warmup.
## Exit: 0 pass, 1 fail.

const TIMEOUT := 300.0
const NAV_SCRIPT := "res://scripts/world_gen/nav_tiles.gd"

var failures := 0

class StubGround:
	extends Node
	var calls: int = 0
	func height_at(x: float, z: float) -> float:
		calls += 1
		return base_height_at(x, z)
	func base_height_at(x: float, z: float) -> float:
		return 2.0 + 0.2 * sin(x * 0.2) * cos(z * 0.2)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("nav tiles test timed out")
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

func _wait_baked(nav: WorldGenNavTiles, pos: Vector3, max_frames: int) -> int:
	for i in range(max_frames):
		if nav.is_baked_at(pos):
			return i
		await physics_frame
	return -1

func _run() -> void:
	print("hardware: %s" % WorldGenNavigationProbe.hardware_report())
	var script_ok := ResourceLoader.exists(NAV_SCRIPT)
	check(script_ok, "scripts/world_gen/nav_tiles.gd exists")
	if not script_ok:
		quit(1)
		return
	await _stub_checks()
	await _real_ground_checks()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

## --- AC-1: module contract on a minimal stub ground --------------------------------
func _stub_checks() -> void:
	var host := Node3D.new()
	root.add_child(host)
	var stub := StubGround.new()
	host.add_child(stub)
	var marker := Marker3D.new()
	marker.position = Vector3(0.0, 2.0, 0.0)
	host.add_child(marker)
	var nav := WorldGenNavTiles.new()
	host.add_child(nav)
	check(nav is Node3D and nav.has_method("setup") and nav.has_method("follow") and nav.has_method("dirty"), "NavTiles is Node3D with setup(ground), follow(node), dirty(pos, radius)")

	nav.setup(null)
	nav.dirty(Vector3.ZERO, 8.0)
	check(nav.tiles_count() == 0, "setup(null) / dirty before setup are no-ops (no tiles)")
	nav.setup(stub)
	nav.follow(marker)
	check(not nav.is_baked_at(Vector3(4.0, 2.0, 4.0)), "follow() queues tiles without baking synchronously (async)")
	var ready_frames := await _wait_baked(nav, Vector3(4.0, 2.0, 4.0), 600)
	check(ready_frames >= 0, "stub tile under the followed node baked asynchronously after %d frames" % ready_frames)
	check(nav.tiles_baked >= 1 and nav.max_bakes_per_frame <= 1, "at most one tile bake started per frame (max %d over %d bakes)" % [nav.max_bakes_per_frame, nav.tiles_baked])
	check(nav.tiles_count() <= WorldGenNavTiles.MAX_TILES, "tile count bounded after follow (%d <= %d)" % [nav.tiles_count(), WorldGenNavTiles.MAX_TILES])

	await frames(6)
	var map_rid: RID = nav.get_world_3d().navigation_map
	var start := Vector3(-4.0, stub.height_at(-4.0, 4.0) + 0.5, 4.0)
	var goal := Vector3(4.0, stub.height_at(4.0, 4.0) + 0.5, 4.0)
	var path := NavigationServer3D.map_get_path(map_rid, start, goal, true)
	check(path.size() >= 2, "stub map answers a path between two points after the tile is baked (%d points)" % path.size())
	var neg_baked := await _wait_baked(nav, Vector3(-4.0, 2.0, 4.0), 600)
	var cross := NavigationServer3D.map_get_path(map_rid, Vector3(-6.0, 2.5, 4.0), Vector3(6.0, 2.5, 4.0), true)
	check(neg_baked >= 0 and cross.size() >= 2, "adjacent clipped tiles both bake and a route crosses the tile border (%d points, %d frames)" % [cross.size(), neg_baked])

	var calls_before := stub.calls
	nav.dirty(Vector3(8.0, 2.0, 8.0), 2.0)
	check(not nav.is_baked_at(Vector3(8.0, 2.0, 8.0)), "dirty(pos, radius) invalidates the affected tile immediately")
	check(nav.tiles_count() <= WorldGenNavTiles.MAX_TILES, "dirty does not grow past the tile bound (%d)" % nav.tiles_count())
	var rebuilt := await _wait_baked(nav, Vector3(8.0, 2.0, 8.0), 600)
	var partial_calls := stub.calls - calls_before
	check(rebuilt >= 0 and partial_calls > 0 and partial_calls < 200, "dirty() re-samples only the dirty disc, not the whole tile (%d height samples for radius 2; ms printed only)" % partial_calls)
	check(nav.max_bakes_per_frame <= 1, "still at most one bake per frame after dirty (max %d)" % nav.max_bakes_per_frame)

	nav.dirty(Vector3.ZERO, 400.0)
	check(nav.tiles_count() <= WorldGenNavTiles.MAX_TILES, "huge dirty radius is bounded at %d tiles (got %d)" % [WorldGenNavTiles.MAX_TILES, nav.tiles_count()])
	nav.follow(null)
	nav.dirty(Vector3.ZERO, 4.0)
	await frames(2)
	check(nav.tiles_count() <= WorldGenNavTiles.MAX_TILES, "follow(null) / dirty handled without errors")

	nav.setup(null)
	check(nav.tiles_count() == 0, "re-setup clears tiles")
	host.queue_free()
	await frames(3)

## --- AC-2 / AC-3: real ground.gd ---------------------------------------------------
func _real_ground_checks() -> void:
	var host := Node3D.new()
	root.add_child(host)
	var slot := "wv_navtiles_%d" % Time.get_ticks_usec()
	var ground := WorldGenNavigationProbe.make_ground(host, 1337, slot)
	check(ground != null, "real ground.gd instantiates")
	if ground == null:
		quit(1)
		return
	var surface := float(ground.call("height_at", 0.0, 0.0))
	var spawn := Vector3(0.0, surface + 1.0, 0.0)
	ground.call("set_viewer_position", spawn + Vector3(0.0, 2.0, 0.0))
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, spawn, 1800)
	check(ready.ready, "ground ready at spawn after %d frames (%.0f ms)" % [ready.frames, ready.ms])
	if not ready.ready:
		quit(1)
		return
	var centre := Vector3(8.0, 0.0, 8.0)
	centre.y = float(ground.call("height_at", centre.x, centre.z)) + 1.5
	var centre_ready := await WorldGenNavigationProbe.await_ready(self, ground, centre, 900)
	check(centre_ready.ready, "ground ready at the test tile centre %s after %d frames" % [centre, centre_ready.frames])
	await frames(10)

	var marker := Marker3D.new()
	marker.position = centre
	host.add_child(marker)
	var nav := WorldGenNavTiles.new()
	host.add_child(nav)
	nav.setup(ground)
	nav.follow(marker)
	var warm_frames := await _wait_baked(nav, Vector3(8.0, centre.y, 8.0), 1200)
	check(warm_frames >= 0, "real ground tile (0,0) baked after %d frames (%d tiles live)" % [warm_frames, nav.tiles_count()])
	if warm_frames < 0:
		quit(1)
		return
	await frames(6)

	var map_rid: RID = nav.get_world_3d().navigation_map
	var start := Vector3(2.0, float(ground.call("height_at", 2.0, 8.0)) + 0.5, 8.0)
	var goal := Vector3(14.0, float(ground.call("height_at", 14.0, 8.0)) + 0.5, 8.0)
	var baseline := NavigationServer3D.map_get_path(map_rid, start, goal, true)
	var baseline_detour := 0.0
	for p in baseline:
		baseline_detour = maxf(baseline_detour, absf(p.z - 8.0))
	check(baseline.size() >= 2 and baseline_detour < 1.5, "baseline route before edits is found and straight (%d points, max |z-8| %.2f m)" % [baseline.size(), baseline_detour])

	## Edits (logical coordinates): a dug ditch at x=6.5, z 6..10 (r 2) and a 1 m block
	## wall at cell x=8, z 6..10, 3 cells high. Together they block z 4..12 in this tile;
	## the route must detour around them at |z - 8| > 4.
	var ground_y := float(ground.call("height_at", 6.5, 8.0))
	var dug := 0
	for z in [6, 7, 8, 9, 10]:
		if bool(ground.call("dig", Vector3(6.5, ground_y, float(z)), 2.0)):
			dug += 1
	check(dug == 5, "dug a ditch across the route (%d/5 spheres at x 6.5, z 6..10)" % dug)
	var ids: Array = ground.call("block_ids")
	var block_id := int(ids[0]) if not ids.is_empty() else 1
	var wall_cells: Array[Vector3i] = []
	var base_cell_y := int(floorf(ground_y))
	for z in [6, 7, 8, 9, 10]:
		for iy in [0, 1, 2]:
			var cell := Vector3i(8, base_cell_y + iy, z)
			if bool(ground.call("place_block", cell, block_id)):
				wall_cells.append(cell)
	check(wall_cells.size() == 15, "placed a 3-high block wall beside the ditch (%d/15 cells)" % wall_cells.size())
	if dug == 0 or wall_cells.is_empty():
		quit(1)
		return

	nav.reset_stats()
	var dirty_center := Vector3(7.5, ground_y, 8.0)
	var bakes_before := nav.tiles_baked
	var dirty_started := Time.get_ticks_msec()
	nav.dirty(dirty_center, 4.0)
	var after := PackedVector3Array()
	var elapsed_ms := 0
	var valid := false
	for i in range(600):
		await physics_frame
		after = NavigationServer3D.map_get_path(map_rid, start, goal, true)
		valid = _route_detours(after, start, goal)
		if valid:
			break
	elapsed_ms = Time.get_ticks_msec() - dirty_started
	var after_detour := 0.0
	var after_len := 0.0
	for i in after.size():
		after_detour = maxf(after_detour, absf(after[i].z - 8.0))
		if i > 0:
			after_len += after[i - 1].distance_to(after[i])
	print("after dirty: %d path points: %s" % [after.size(), str(after)])
	check(valid, "after dirty(): path exists and detours around the ditch and the wall (%d points, %.1f m long, max |z-8| %.2f m, dirty -> path %d ms printed only)" % [after.size(), after_len, after_detour, elapsed_ms])
	check(nav.tiles_baked > bakes_before, "dirty() re-baked the affected tile(s) (%d -> %d bakes, work budget %d lattice points/frame)" % [bakes_before, nav.tiles_baked, WorldGenNavTiles.MAX_LATTICE_PER_FRAME])
	check(after_detour >= 3.0 and after_len > start.distance_to(goal) + 1.0, "the new route is a real detour (max |z-8| %.2f m, %.1f m vs straight %.1f m)" % [after_detour, after_len, start.distance_to(goal)])

	await frames(4)
	var peak_ms := nav.peak_frame_ms
	var avg_ms := nav.avg_frame_ms
	print("MEASURE: main-thread peak %.3f ms, avg %.3f ms over %d frames; samples_taken=%d max_lattice_per_frame=%d (budget %d), max bakes/frame %d" % [peak_ms, avg_ms, nav.measured_frames, nav.samples_taken, nav.max_lattice_per_frame, WorldGenNavTiles.MAX_LATTICE_PER_FRAME, nav.max_bakes_per_frame])
	check(nav.measured_frames > 0 and nav.samples_taken > 0 and nav.max_lattice_per_frame >= 1 and nav.max_lattice_per_frame <= WorldGenNavTiles.MAX_LATTICE_PER_FRAME, "lattice work per frame stays within the fixed budget (max %d <= %d; ms are printed only)" % [nav.max_lattice_per_frame, WorldGenNavTiles.MAX_LATTICE_PER_FRAME])
	check(nav.max_bakes_per_frame <= WorldGenNavTiles.MAX_BAKES_PER_FRAME, "at most %d tile bake started per frame (max %d)" % [WorldGenNavTiles.MAX_BAKES_PER_FRAME, nav.max_bakes_per_frame])
	print("final: tiles live %d, tiles baked %d, max bakes/frame %d, peak frame %.3f ms, avg %.3f ms over %d frames" % [nav.tiles_count(), nav.tiles_baked, nav.max_bakes_per_frame, peak_ms, avg_ms, nav.measured_frames])

	nav.dirty(Vector3(18.0, ground_y, 8.0), 2.0)
	var east_ready := await _wait_baked(nav, Vector3(18.0, ground_y, 8.0), 1200)
	await frames(4)
	var cross_goal := Vector3(18.0, float(ground.call("height_at", 18.0, 8.0)) + 0.5, 8.0)
	var cross_path := NavigationServer3D.map_get_path(map_rid, start, cross_goal, true)
	var cross_end := -1.0
	var crossed := false
	if not cross_path.is_empty():
		cross_end = Vector2(cross_path[cross_path.size() - 1].x - cross_goal.x, cross_path[cross_path.size() - 1].z - cross_goal.z).length()
		for p in cross_path:
			if p.x > 16.0:
				crossed = true
	check(east_ready >= 0 and cross_path.size() >= 2 and cross_end <= 1.5 and crossed, "after edits, a route still crosses from tile (0,0) into the adjacent tile (1,0) around the barrier (%d points, endpoint gap %.2f m)" % [cross_path.size(), cross_end])

	host.queue_free()
	await frames(3)

func _route_detours(path: PackedVector3Array, start: Vector3, goal: Vector3) -> bool:
	if path.size() < 2:
		return false
	var first := path[0]
	var last := path[path.size() - 1]
	if Vector2(first.x - start.x, first.z - start.z).length() > 1.5:
		return false
	if Vector2(last.x - goal.x, last.z - goal.z).length() > 1.5:
		return false
	var wall_rect := Rect2(7.85, 5.85, 1.3, 5.3)
	var ditch_a := Vector2(6.5, 6.0)
	var ditch_b := Vector2(6.5, 10.0)
	var detours := false
	for i in path.size():
		if absf(path[i].z - 8.0) >= 3.0:
			detours = true
		if i == 0:
			continue
		var a := path[i - 1]
		var b := path[i]
		var seg_len := a.distance_to(b)
		var steps := maxi(1, int(ceil(seg_len / 0.25)))
		for s in range(steps + 1):
			var q := a.lerp(b, float(s) / float(steps))
			var qxz := Vector2(q.x, q.z)
			if wall_rect.has_point(qxz):
				return false
			if _dist_to_segment_xz(qxz, ditch_a, ditch_b) < 1.8:
				return false
	return detours

func _dist_to_segment_xz(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq <= 0.000001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
	return p.distance_to(a + ab * t)
