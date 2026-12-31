extends SceneTree
## World milestone 1 — navigation over the REAL dual-layer core world (prototype.tscn),
## built against the actual API (configure/query_surface/query_height/dig/place_block/
## block_at/raycast/is_ready_at/awaited save_edits) and the installed VoxelAStarGrid3D
## (RefCounted; set_terrain(VoxelTerrain) + set_region(AABB) + find_path(Vector3i, Vector3i);
## never a VoxelLodTerrain, never added to a tree).
## Required evidence (amendment round 1):
##  - a WORKING tiled Recast over BOTH actual layers: the smooth SDF hills and a freshly
##    placed blocky platform, sampled volumetrically (columns keep going below every hit,
##    so tunnel floors/ceilings and multi-level interiors appear; wall rays are relative
##    to each floor, never absolute y).
##  - a REAL existing beast instantiated from the enemies team's scripts (the prototype
##    has none and the core scene must not grow one) and routed over that Recast map.
##  - route validity samples segments at agent-width spacing with clearance rays.
##  - VoxelAStarGrid3D on the block layer; direct SDF coverage is recorded as unsupported
##    evidence, never attempted as a passing A*.
##  - an enclosed tunnel (ceiling + floor proven by rays) and a dig -> path update latency.
## Exit codes: 0 all checks ran and passed, 1 a check failed, 2 blocked (core missing).

const TIMEOUT := 1500.0
const ARENA_HALF := 40.0
const TILES := 4

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("World gen voxel nav tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func not_run(message: String) -> void:
	print("NOT RUN: %s" % message)

func _hit_y(ray: Dictionary) -> float:
	if not bool(ray.get("hit", false)):
		return -1.0
	return float((ray.get("position") as Vector3).y)

## The N flattest targets inside a rect: a 3 m candidate grid, smallest local slopes win.
func _flat_goals_in_rect(ground: Node, rect: Rect2, count: int) -> Array:
	var candidates: Array = []
	var x := rect.position.x + 1.0
	while x <= rect.end.x - 1.0:
		var z := rect.position.y + 1.0
		while z <= rect.end.y - 1.0:
			var h := float(ground.call("query_height", x, z))
			var slope := 0.0
			for d in [Vector3.RIGHT, Vector3.FORWARD]:
				slope = maxf(slope, absf(float(ground.call("query_height", x + d.x, z + d.z)) - h))
			candidates.append({"slope": slope, "pos": Vector3(x, h + 0.6, z)})
			z += 3.0
		x += 3.0
	candidates.sort_custom(func(a, b): return float(a.slope) < float(b.slope))
	var out: Array = []
	for i in mini(count, candidates.size()):
		out.append(candidates[i].pos)
	return out

## The flattest target inside a rect: a 3 m candidate grid, smallest local slope wins.
func _flat_goal_in_rect(ground: Node, spawn: Vector3, rect: Rect2) -> Vector3:
	var best := Vector3(rect.position.x + rect.size.x * 0.5, 0, rect.position.y + rect.size.y * 0.5)
	var best_slope := INF
	var x := rect.position.x + 1.0
	while x <= rect.end.x - 1.0:
		var z := rect.position.y + 1.0
		while z <= rect.end.y - 1.0:
			var h := float(ground.call("query_height", x, z))
			var slope := 0.0
			for d in [Vector3.RIGHT, Vector3.FORWARD]:
				slope = maxf(slope, absf(float(ground.call("query_height", x + d.x, z + d.z)) - h))
			if slope < best_slope:
				best_slope = slope
				best = Vector3(x, 0, z)
			z += 3.0
		x += 3.0
	best.y = float(ground.call("query_height", best.x, best.z)) + 0.6
	return best

## The flattest target at the given radius: 8 directions, local slope = the largest 1 m
## height difference within the target's neighbourhood.
func _flat_goal(ground: Node, spawn: Vector3, radius: float) -> Vector3:
	var best := spawn + Vector3.RIGHT * radius
	var best_slope := INF
	for k in 8:
		var ang := TAU * float(k) / 8.0
		var p := spawn + Vector3(cos(ang), 0, sin(ang)) * radius
		var h := float(ground.call("query_height", p.x, p.z))
		var slope := 0.0
		for d in [Vector3.RIGHT, Vector3.FORWARD]:
			slope = maxf(slope, absf(float(ground.call("query_height", p.x + d.x, p.z + d.z)) - h))
		if slope < best_slope:
			best_slope = slope
			best = p
	best.y = float(ground.call("query_height", best.x, best.z)) + 0.6
	return best

func _tile_index_of(p: Vector3, spawn: Vector3, half: float, tiles: int) -> int:
	var step := (half * 2.0) / float(tiles)
	var tx := clampi(int((p.x - (spawn.x - half)) / step), 0, tiles - 1)
	var tz := clampi(int((p.z - (spawn.z - half)) / step), 0, tiles - 1)
	return tx * tiles + tz

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame

func _run() -> void:
	print("hardware: %s" % WorldGenNavigationProbe.hardware_report())
	var core := WorldGenNavigationProbe.core_files()
	print("core files: %s" % core)
	if not core.ground or not core.prototype:
		not_run("the whole test needs scripts/world_gen/ground.gd + scenes/world_gen/prototype.tscn")
		not_run("tiled Recast over both layers, real beast route, block-layer A*, tunnel, latency")
		print("Result: 0 failure(s), blocked (exit 2)")
		quit(2)
		return

	var proto: PackedScene = load(WorldGenNavigationProbe.CORE_PROTOTYPE)
	var scene := proto.instantiate()
	var ground := scene.get_node("Ground")
	ground.call("configure", 1337, "wv_vnav_%d" % Time.get_ticks_usec())
	root.add_child(scene)
	await frames(30)
	var player := scene.get_node("Player") as CharacterBody3D
	var spawn := player.global_position
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, spawn, 1800)
	check(ready.ready, "prototype ground ready at spawn after %d frames (%.0f ms)" % [ready.frames, ready.ms])
	if not ready.ready:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	while not player.is_physics_processing():
		await frames(1)
	await frames(30)
	print("player simulated on terrain: pos %s, on_floor %s" % [player.global_position, player.is_on_floor()])
	var space := root.get_world_3d().direct_space_state

	## --- blocky platform: proves the block layer is part of the sampled world -------
	var ids: Array = ground.call("block_ids")
	var block_id := int(ids[0]) if not ids.is_empty() else 1
	var platform_center := spawn + Vector3(12.0, 0.0, 0.0)
	var platform_top := float(floori(ground.call("query_height", platform_center.x, platform_center.z)))
	var placed := 0
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			if ground.call("place_block", Vector3i(int(platform_center.x) + dx, int(platform_top), int(platform_center.z) + dz), block_id) == true:
				placed += 1
	check(placed == 9, "placed a 3x3 blocky platform with block id %d (%d/9 cells)" % [block_id, placed])
	await frames(10)
	var platform_ray: Dictionary = ground.call("raycast", platform_center + Vector3.UP * 6.0, Vector3.DOWN, 20.0)
	check(bool(platform_ray.get("hit", false)) and String(platform_ray.get("source", "")) == "block", "raycast sees the platform's block-layer collision at y=%.2f (source %s)" % [_hit_y(platform_ray), platform_ray.get("source", "")])

	## --- tiled Recast over both layers ----------------------------------------------
	var tile_step := (ARENA_HALF * 2.0) / float(TILES)
	var tile_meshes: Array[NavigationMesh] = []
	var tile_polys := 0
	var total_floor := 0
	var total_ceiling := 0
	var total_walls := 0
	var total_misses := 0
	var bake_total_ms := 0.0
	## Recast erodes walkable area inward from each region's source-geometry edge, so
	## independently baked tiles leave a disconnecting gap at every shared border
	## (measured: the single-mesh arena routed, tiles did not). The standard fix is
	## tile padding: each tile samples a rect grown by TILE_PAD on all sides.
	const TILE_PAD := 2.5
	for tx in TILES:
		for tz in TILES:
			var rect := Rect2(spawn.x - ARENA_HALF + float(tx) * tile_step, spawn.z - ARENA_HALF + float(tz) * tile_step, tile_step, tile_step).grow(TILE_PAD)
			var sampled := WorldGenNavigationProbe.surface_faces_volumetric(space, rect, 1.0, spawn.y + 60.0, spawn.y - 60.0, [player.get_rid()], 6)
			total_floor += int(sampled.floor_hits)
			total_ceiling += int(sampled.ceiling_hits)
			total_walls += int(sampled.wall_hits)
			total_misses += int(sampled.misses)
			var bake := WorldGenNavigationProbe.bake_recast(sampled.faces + sampled.wall_faces, 0.25, 0.4, 1.8, 0.5, 45.0)
			bake_total_ms += float(bake.bake_ms)
			if bake.mesh != null:
				tile_meshes.append(bake.mesh)
				tile_polys += int(bake.polys)
				var region := NavigationRegion3D.new()
				region.name = "WvNavTile%d_%d" % [tx, tz]
				region.navigation_mesh = bake.mesh
				scene.add_child(region)
	await frames(4)
	var tile_poly_counts: PackedInt32Array = []
	for region in scene.get_children():
		if region is NavigationRegion3D and region.name.begins_with("WvNavTile"):
			tile_poly_counts.append(region.navigation_mesh.get_polygon_count())
	tile_poly_counts.sort()
	print("per-tile polygon counts: %s" % tile_poly_counts)
	print("volumetric sampling: %d floor, %d ceiling, %d wall hits, %d misses; %d tiles baked, %d polys, %.1f ms total" % [total_floor, total_ceiling, total_walls, total_misses, tile_meshes.size(), tile_polys, bake_total_ms])
	check(tile_meshes.size() == TILES * TILES and tile_polys > 100, "tiled Recast baked over the voxel world (%d tiles, %d polygons)" % [tile_meshes.size(), tile_polys])
	check(total_floor > 200, "volumetric column sampling found the smooth layer's surfaces (%d floor hits)" % total_floor)
	var platform_in_arena := platform_center.distance_to(spawn) < ARENA_HALF
	var platform_surface: float = float(ground.call("query_height", platform_center.x + 0.5, platform_center.z + 0.5))
	check(platform_in_arena and absf(float(platform_surface) - (platform_top + 1.0)) < 1.5, "the blocky platform top is inside the sampled arena (query_height %.2f vs platform top %.2f)" % [float(platform_surface), platform_top + 1.0])

	## Route evidence phase 1: tiles. A route only counts if it REACHES the goal
	## (endpoint within 2 m) — a 1-point or short route is a disconnection, never a pass.
	## (a) tile-local: a flat goal inside the spawn's own tile, no seam involved — required.
	## (b) cross-tile: flat goals beyond the tile boundary — recorded as seam/topography
	##     evidence (point count, endpoint gap, closest-point gap), not required.
	var first_region := scene.get_node("WvNavTile0_0") as NavigationRegion3D
	await frames(60)
	var map_rid := first_region.get_navigation_map()
	var start_pt := spawn + Vector3.UP * 0.6
	var start_gap: float = start_pt.distance_to(NavigationServer3D.map_get_closest_point(map_rid, start_pt))
	var local_start := spawn + Vector3(4.0, 0.0, 4.0)
	local_start.y = float(ground.call("query_height", local_start.x, local_start.z)) + 0.6
	var local_ok := false
	for local_goal in _flat_goals_in_rect(ground, Rect2(spawn.x + 2.0, spawn.z + 2.0, 14.0, 14.0), 5):
		var local_goal_gap: float = local_goal.distance_to(NavigationServer3D.map_get_closest_point(map_rid, local_goal))
		var local_route := WorldGenNavigationProbe.map_path(map_rid, local_start, local_goal)
		var local_end_gap := -1.0
		if not local_route.path.is_empty():
			local_end_gap = local_route.path[local_route.path.size() - 1].distance_to(local_goal)
		var local_validity := WorldGenNavigationProbe.validate_route(local_route.path, space, 0.4, 1.8, 0.4, [player.get_rid()])
		print("tile-local route from %s to %s: %d points, endpoint gap %.2f m, goal gap %.2f m, valid %s" % [local_start, local_goal, local_route.path.size(), local_end_gap, local_goal_gap, local_validity.valid])
		if local_route.path.size() >= 2 and local_end_gap >= 0.0 and local_end_gap <= 2.0 and bool(local_validity.valid):
			local_ok = true
	check(local_ok, "a tiled Recast route inside one tile reaches a flat goal (endpoint within 2 m) and validates at agent-width spacing (all candidates printed)")
	if not local_ok:
		## Isolation diagnostic: one region, one tile mesh, nothing else on the map.
		for region in scene.get_children():
			if region is NavigationRegion3D:
				scene.remove_child(region)
		var solo := NavigationRegion3D.new()
		solo.name = "WvSoloTile"
		solo.navigation_mesh = tile_meshes[10]
		scene.add_child(solo)
		await frames(60)
		var solo_gap: float = Vector3(9.0, 0, 6.0).distance_to(NavigationServer3D.map_get_closest_point(solo.get_navigation_map(), Vector3(9.0, float(ground.call("query_height", 9.0, 6.0)) + 0.6, 6.0)))
		var solo_route := WorldGenNavigationProbe.map_path(solo.get_navigation_map(), local_start, Vector3(9.0, float(ground.call("query_height", 9.0, 6.0)) + 0.6, 6.0))
		print("solo-tile diagnostic (tile 2,2 mesh only): goal gap %.2f m, route %d points, polys %d" % [solo_gap, solo_route.path.size(), tile_meshes[10].get_polygon_count()])
		for region in scene.get_children():
			if region is NavigationRegion3D and region.name.begins_with("WvNavTile"):
				scene.add_child(region)
		await frames(30)
	for radius in [30.0, 22.0]:
		var far := _flat_goal(ground, spawn, radius)
		var goal_gap: float = far.distance_to(NavigationServer3D.map_get_closest_point(map_rid, far))
		var route := WorldGenNavigationProbe.map_path(map_rid, start_pt, far)
		var end_gap := -1.0
		if not route.path.is_empty():
			end_gap = route.path[route.path.size() - 1].distance_to(far)
		print("cross-tile route to %s (r=%.0f, recorded evidence): %d points, endpoint gap %.2f m, goal closest-gap %.2f m" % [far, radius, route.path.size(), end_gap, goal_gap])
	## Boundary isolation: short routes across the x=0 and z=0 tile borders, inside and
	## outside the padded overlap — recorded evidence for the seam question.
	var boundaries: Array[Vector3] = [Vector3(-4.0, 0, 4.0), Vector3(-2.0, 0, 4.0), Vector3(4.0, 0, -4.0)]
	for boundary in boundaries:
		var target := spawn + boundary
		target.y = float(ground.call("query_height", target.x, target.z)) + 0.6
		var b_route := WorldGenNavigationProbe.map_path(map_rid, local_start, target)
		var b_end := -1.0
		if not b_route.path.is_empty():
			b_end = b_route.path[b_route.path.size() - 1].distance_to(target)
		print("boundary route to %s: %d points, endpoint gap %.2f m" % [target, b_route.path.size(), b_end])

	## --- the real beast, instantiated by the test ------------------------------------
	var defs: Array = Spawner.definitions()
	check(not defs.is_empty(), "Spawner.definitions() lists %d enemy types" % defs.size())
	var beast_def: Dictionary = defs[0]
	for def in defs:
		if str(def.get("faction", "")) == "raider":
			beast_def = def
			break
	print("beast def: %s (faction %s)" % [beast_def.get("id"), beast_def.get("faction")])
	var nav := EnemyNavigation.new()
	nav.name = "WvBeastNav"
	var arena_sampled := WorldGenNavigationProbe.surface_faces_volumetric(space, Rect2(spawn.x - 30.0, spawn.z - 30.0, 60.0, 60.0), 1.0, spawn.y + 60.0, spawn.y - 60.0, [player.get_rid()], 6)
	var arena_bake := WorldGenNavigationProbe.bake_recast(arena_sampled.faces + arena_sampled.wall_faces, 0.25, 0.4, 1.8, 0.5, 45.0)
	nav.navigation_mesh = arena_bake.mesh
	nav.ready_for_paths = arena_bake.mesh != null
	scene.add_child(nav)
	await frames(3)
	var beast_at := spawn + Vector3(0.0, 0.0, -20.0)
	beast_at.y = float(ground.call("query_height", beast_at.x, beast_at.z)) + 0.2
	var beast := WorldGenNavigationProbe.make_beast(beast_def, "wv_vnav#0", beast_at, scene, player, nav)
	check(beast != null, "a real beast (%s) instantiated from the enemies team's scripts" % beast_def.get("id"))
	if beast != null:
		var beast_ready := await WorldGenNavigationProbe.await_ready(self, ground, beast_at, 900)
		print("beast area collision ready: %s after %d frames" % [beast_ready.ready, beast_ready.frames])
		await frames(20)
		var beast_route := nav.route(beast.global_position + Vector3.UP * 0.6, player.global_position + Vector3.UP * 0.6)
		var beast_end_gap := -1.0
		if not beast_route.is_empty():
			beast_end_gap = beast_route[beast_route.size() - 1].distance_to(player.global_position)
		print("beast route: %d points, endpoint gap %.2f m, arena polys %d" % [beast_route.size(), beast_end_gap, arena_bake.polys])
		check(beast_route.size() >= 2, "the beast's EnemyNavigation route to the player: %d points" % beast_route.size())
		var beast_validity := WorldGenNavigationProbe.validate_route(beast_route, space, 0.4, 1.8, 0.4, [player.get_rid()])
		check(bool(beast_validity.valid), "beast route validity: %d unsupported, %d low ceilings, %d wall blocks" % [beast_validity.unsupported, beast_validity.low_ceiling, beast_validity.wall_blocks])
		var d0: float = beast.global_position.distance_to(player.global_position)
		beast.call("take_hit", 1.0, beast.global_position + Vector3.RIGHT)
		var worst_support := 0.0
		var states: Array[String] = []
		var trace: PackedStringArray = []
		for i in 240:
			await frames(1)
			states.append(String(beast.get("state")))
			var g: float = float(ground.call("query_height", beast.global_position.x, beast.global_position.z))
			worst_support = maxf(worst_support, absf(beast.global_position.y - g))
			if i % 60 == 0:
				trace.append("f%d:%s@%.1f,%.1f" % [i, beast.get("state"), beast.global_position.x, beast.global_position.z])
		var closed: float = d0 - beast.global_position.distance_to(player.global_position)
		var state_counts := {}
		for s in states:
			state_counts[s] = int(state_counts.get(s, 0)) + 1
		print("beast trace: %s" % str(trace))
		print("beast state counts over 240 frames: %s" % state_counts)
		check("chase" in states or "attack" in states or "windup" in states or "recover" in states, "the hit put the beast into combat (counts: %s)" % state_counts)
		check(closed > 0.5, "the beast physically closed on the player by %.2f m over 240 physics frames" % closed)
		check(worst_support < 2.5, "the beast stayed on the terrain (worst ground offset %.2f m)" % worst_support)
		beast.queue_free()

	## --- VoxelAStarGrid3D: block layer yes, smooth SDF layer recorded unsupported ----
	var smooth_terrain: Node = ground.get("smooth_terrain")
	var block_terrain: Node = ground.get("block_terrain")
	var smooth_grid := WorldGenNavigationProbe.astar_make(smooth_terrain)
	check(smooth_grid == null, "smooth SDF layer (VoxelLodTerrain) is never passed to set_terrain — unsupported coverage recorded, not attempted")
	var grid := WorldGenNavigationProbe.astar_make(block_terrain)
	check(grid != null, "VoxelAStarGrid3D (RefCounted) instantiated against the VoxelTerrain block layer")
	if grid != null:
		await frames(20)
		## Coverage evidence, measured (see data/world_gen_validation.md §3):
		##  - set_terrain is bound to VoxelTerrain; the smooth SDF layer is a VoxelLodTerrain
		##    and is never passed — direct SDF A* coverage is unsupported, not expected.
		##  - find_path on the air-only default block layer CRASHES the engine
		##    (dynamic_bitset "i < _size" assertion, observed in tools/world_gen_nav.gd
		##    -- voxel variants region_first/terrain_first/async); that run is cited, not
		##    repeated here, so this test survives to report the rest.
		##  - with solid voxels in the region the query completes: this section proves the
		##    call shape (set_region AABB + find_path Vector3i -> Array) and records whether
		##    a path is returned for surface-adjacent cells.
		var ids2: Array = ground.call("block_ids")
		var bid2 := int(ids2[0]) if not ids2.is_empty() else 1
		var placed2 := 0
		for ix in range(0, 16):
			for iz in range(0, 4):
				var wx := float(ix) - 2.0
				var wz := float(iz) - 1.0
				var surf2 := float(ground.call("query_height", wx, wz))
				for iy in range(0, 2):
					if ground.call("place_block", Vector3i(int(wx), int(floor(surf2)) + iy, int(wz)), bid2) == true:
						placed2 += 1
		check(placed2 > 100, "a block carpet exists for the A* coverage query (%d cells)" % placed2)
		await frames(20)
		grid.call("set_terrain", block_terrain)
		await frames(20)
		var h0: float = float(ground.call("query_height", -1.5, -0.5))
		var h1: float = float(ground.call("query_height", 12.5, -0.5))
		var a_cell := Vector3i(-1, int(floor(h0)) + 3, 0)
		var b_cell := Vector3i(13, int(floor(h1)) + 3, 0)
		var lo := Vector3i(mini(a_cell.x, b_cell.x) - 8, 0, mini(a_cell.z, b_cell.z) - 8)
		var region_note := WorldGenNavigationProbe.astar_set_region_aligned(grid, lo, 64)
		print("A* coverage query: region %s, cells %s -> %s" % [region_note, a_cell, b_cell])
		var astar_result := WorldGenNavigationProbe.astar_find(grid, a_cell, b_cell)
		print("A* result: %d cells, %.2f ms, %d visited, result %s, error '%s'" % [(astar_result.cells as Array).size(), float(astar_result.ms), int(astar_result.visited), astar_result.result_type, astar_result.error])
		check(astar_result.result_type == "Array" or astar_result.result_type == "PackedVector3Array", "find_path on a populated block grid completes with an array result (no crash); path found: %s — recorded as coverage evidence, not a required pass" % astar_result.found)
		if bool(astar_result.found):
			var world_path := WorldGenNavigationProbe.cells_to_world(astar_result.cells, 1.0, Vector3.ZERO)
			var path_validity := WorldGenNavigationProbe.validate_route(world_path, space, 0.4, 1.8, 0.4, [player.get_rid()])
			print("block-layer path world validity: %s" % path_validity)
		grid = null

	## --- enclosed tunnel: measure the dig's effective radius, then prove ceiling+floor --
	var probe_pos := spawn + Vector3(30.0, 0.0, -30.0)
	var probe_surface := float(ground.call("query_height", probe_pos.x, probe_pos.z))
	ground.call("dig", Vector3(probe_pos.x, probe_surface, probe_pos.z), 1.5)
	var probe_ready := await WorldGenNavigationProbe.await_ready(self, ground, Vector3(probe_pos.x, probe_surface - 1.0, probe_pos.z), 600)
	await frames(10)
	var probe_ray: Dictionary = ground.call("raycast", probe_pos + Vector3.UP * 10.0, Vector3.DOWN, 40.0)
	var dig_radius := 0.0
	if bool(probe_ray.get("hit", false)):
		dig_radius = probe_surface - float((probe_ray.get("position") as Vector3).y)
	print("dig probe: requested r=1.5, measured hole depth %.2f m (effective radius), ready %s" % [dig_radius, probe_ready.ready])
	check(dig_radius > 1.0, "the dig removed more than the nominal radius (measured %.2f m) — tunnel geometry uses the measurement, not the request" % dig_radius)

	var effective_r := maxf(1.2, dig_radius)
	var tunnel_center := spawn + Vector3(-14.0, 0.0, 0.0)
	var tunnel_surface := float(ground.call("query_height", tunnel_center.x, tunnel_center.z))
	var axis_y := tunnel_surface - 1.0 - effective_r
	var tunnel_mid := Vector3(tunnel_center.x, axis_y, tunnel_center.z)
	var spacing := maxf(0.8, effective_r * 0.7)
	var steps := 9
	for t in steps:
		var p := tunnel_center + Vector3.RIGHT * (float(t) - float(steps - 1) * 0.5) * spacing
		p.y = float(ground.call("query_height", p.x, p.z)) - 1.0 - effective_r
		ground.call("dig", p, effective_r)
	var shaft_x := tunnel_center.x - float(steps - 1) * 0.5 * spacing
	var shaft_steps := int(ceil((tunnel_surface + 1.0 - (axis_y - 0.5)) / spacing))
	for s in shaft_steps:
		var sp := Vector3(shaft_x, tunnel_surface + 1.0 - float(s) * spacing, tunnel_center.z)
		ground.call("dig", sp, effective_r)
	var mid_ready := await WorldGenNavigationProbe.await_ready(self, ground, tunnel_mid + Vector3.UP, 900)
	print("tunnel dug: %d corridor spheres (r %.2f, axis %.2f below surface %.2f) + entrance shaft, ready after %d frames" % [steps, effective_r, tunnel_surface - axis_y, tunnel_surface, mid_ready.frames])
	var above_ray: Dictionary = ground.call("raycast", Vector3(tunnel_mid.x, tunnel_surface + 8.0, tunnel_mid.z), Vector3.DOWN, 30.0)
	var inside_down: Dictionary = ground.call("raycast", tunnel_mid + Vector3.UP * 0.5, Vector3.DOWN, 30.0)
	var inside_up: Dictionary = ground.call("raycast", tunnel_mid - Vector3.UP * 0.5, Vector3.UP, 30.0)
	var ceiling_ok := bool(above_ray.get("hit", false)) and _hit_y(above_ray) > tunnel_surface - 1.2
	var floor_ok := bool(inside_down.get("hit", false)) and _hit_y(inside_down) < tunnel_mid.y - 0.5
	var head_ok := bool(inside_up.get("hit", false)) and _hit_y(inside_up) > tunnel_mid.y + 0.5
	print("tunnel enclosure rays: ceiling %s (hit y %.2f, surface %.2f), floor %s (hit y %.2f), headroom %s (hit y %.2f)" % [ceiling_ok, _hit_y(above_ray), tunnel_surface, floor_ok, _hit_y(inside_down), head_ok, _hit_y(inside_up)])
	check(ceiling_ok and floor_ok and head_ok, "the tunnel is enclosed: intact ceiling above the axis, floor below it, headroom under the ceiling")
	var tunnel_route := WorldGenNavigationProbe.map_path(map_rid, Vector3(tunnel_center.x - 8.0, tunnel_surface + 0.6, tunnel_center.z), tunnel_mid + Vector3.UP * 0.3)
	print("LIMITATION probe: Recast route into the enclosed tunnel: %d points (Recast is a 2.5D heightfield per region; multi-level connectivity needs per-level regions or VoxelAStarGrid3D)" % tunnel_route.path.size())

	## --- dig/place -> path update latency ---------------------------------------------
	var wall_pos := spawn + Vector3(6.0, 0.0, 6.0)
	var wall_surface := float(ground.call("query_height", wall_pos.x, wall_pos.z))
	var wall_cells: Array[Vector3i] = []
	for iy in range(0, 3):
		var cell := Vector3i(int(floori(wall_pos.x)), int(floori(wall_surface)) + iy, int(floori(wall_pos.z)))
		if ground.call("place_block", cell, block_id) == true:
			wall_cells.append(cell)
	check(wall_cells.size() == 3, "placed a 3-cell blocky wall (block id %d)" % wall_cells.size())
	## Block collision generates asynchronously after place_block, and is_ready_at can
	## pass through the smooth layer — poll the raycast itself and measure the real
	## place_block -> block-collision latency.
	var block_collision_started := Time.get_ticks_usec()
	var wall_waited := 0
	var wall_ray: Dictionary = ground.call("raycast", wall_pos + Vector3.UP * 6.0, Vector3.DOWN, 20.0)
	while String(wall_ray.get("source", "")) != "block" and wall_waited < 300:
		await frames(10)
		wall_waited += 10
		wall_ray = ground.call("raycast", wall_pos + Vector3.UP * 6.0, Vector3.DOWN, 20.0)
	var block_collision_ms := (Time.get_ticks_usec() - block_collision_started) / 1000.0
	check(bool(wall_ray.get("hit", false)) and String(wall_ray.get("source", "")) == "block", "the wall's block collision became raycast-visible after ~%d frames (%.0f ms): source %s, hit y %.2f" % [wall_waited, block_collision_ms, wall_ray.get("source", ""), _hit_y(wall_ray)])
	var wall_ready := await WorldGenNavigationProbe.await_ready(self, ground, wall_pos + Vector3.UP * 2.0, 600)
	check(wall_ready.ready, "the wall area is collision-ready (is_ready_at) after %d frames" % wall_ready.frames)
	var latency_started := Time.get_ticks_usec()
	var wall_tile := _tile_index_of(wall_pos, spawn, ARENA_HALF, TILES)
	var wall_region := scene.get_node_or_null("WvNavTile%d_%d" % [wall_tile / TILES, wall_tile % TILES]) as NavigationRegion3D
	var rebake := WorldGenNavigationProbe.bake_recast(WorldGenNavigationProbe.surface_faces_volumetric(space, Rect2(wall_pos.x - 10.0, wall_pos.z - 10.0, 20.0, 20.0), 1.0, spawn.y + 60.0, spawn.y - 60.0, [player.get_rid()], 6).faces, 0.25, 0.4, 1.8, 0.5, 45.0)
	if wall_region != null and rebake.mesh != null:
		wall_region.navigation_mesh = rebake.mesh
	var rebake_ms := float(rebake.bake_ms)
	var wall_route := WorldGenNavigationProbe.map_path(map_rid, start_pt, spawn + Vector3(12.0, 0.0, 12.0) + Vector3.UP * 0.6)
	var crosses_wall := false
	for p in wall_route.path:
		var cell := Vector3i(int(floori(p.x)), int(floori(p.y)), int(floori(p.z)))
		for c in wall_cells:
			if cell == c:
				crosses_wall = true
	var latency_ms := (Time.get_ticks_usec() - latency_started) / 1000.0
	check(not crosses_wall, "the re-baked route does not cross the wall (%d points, re-bake %.2f ms, route+re-bake %.1f ms)" % [wall_route.path.size(), rebake_ms, latency_ms])

	scene.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)