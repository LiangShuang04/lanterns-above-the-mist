extends SceneTree
## World milestone 1 — navigation evidence on the CURRENT world (runs today, headless):
## a real spawned beast routes to the player over Terrain3D height and ruin collision,
## measured with the game's own EnemyNavigation Recast map, plus route validity and
## latency percentiles. The voxel-layer half (VoxelAStarGrid3D over the dual smooth SDF +
## sparse block layers) lives in tests/test_world_gen_voxel_nav.gd and waits for core.
## Exit codes: 0 all checks ran and passed, 1 a check failed, 2 blocked.

const TIMEOUT := 300.0
const PROBE_UID := "worldgen_probe#0"

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("World gen nav tests timed out")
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

func _run() -> void:
	print("hardware: %s" % WorldGenNavigationProbe.hardware_report())
	print("voxel classes installed: %s" % WorldGenNavigationProbe.voxel_classes())
	print("core files: %s (this test does not need them)" % WorldGenNavigationProbe.core_files())

	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)

	var terrain := main.get_node("Terrain") as Terrain3D
	var player := main.get_node("Player") as CharacterBody3D
	var enemies_root := main.get_node_or_null("Enemies") as Node3D
	var nav: EnemyNavigation = null
	if enemies_root:
		nav = enemies_root.get_node_or_null("Navigation") as EnemyNavigation
	check(nav != null and nav.ready_for_paths, "the world's EnemyNavigation Recast map is built and ready")
	if nav == null or not nav.ready_for_paths:
		quit(1)
		return
	var mesh := nav.navigation_mesh
	check(mesh != null and mesh.get_polygon_count() > 50, "nav mesh has %d polygons (bake %.1f ms at world build)" % [mesh.get_polygon_count() if mesh else 0, nav.bake_ms])

	var defs: Array = Spawner.definitions()
	check(not defs.is_empty(), "Spawner.definitions() lists %d enemy types" % defs.size())
	if defs.is_empty():
		quit(1)
		return

	var ruins: Node3D = main.get_node("Ruins")
	var beast: WastelandEnemy = null
	var at := Vector3.ZERO
	var offsets: Array[Vector3] = [Vector3(24, 0, 0), Vector3(-24, 0, 0), Vector3(0, 0, 24), Vector3(0, 0, -24), Vector3(18, 0, 18), Vector3(-18, 0, -18)]
	for def in defs:
		if beast != null:
			break
		for off in offsets:
			var candidate := player.global_position + off
			candidate.y = terrain.data.get_height(candidate) + 0.2
			if _inside_any_ruin(ruins, candidate):
				continue
			beast = Spawner.make_enemy(def, PROBE_UID, candidate, main)
			if beast != null:
				at = candidate
				break
	check(beast != null, "a real beast (%s) spawned at %s, %0.1f m from the player" % [PROBE_UID, at, at.distance_to(player.global_position) if beast else -1.0])
	if beast == null:
		quit(1)
		return
	await frames(10)

	var map_rid := nav.get_navigation_map()
	var from := beast.global_position + Vector3.UP * 0.5
	var to := player.global_position + Vector3.UP * 0.5
	var queries: Array = []
	var first := WorldGenNavigationProbe.map_path(map_rid, from, to)
	queries.append(first.ms)
	for i in 9:
		queries.append(WorldGenNavigationProbe.map_path(map_rid, from, to).ms)
	var path: PackedVector3Array = first.path
	check(first.found and not path.is_empty(), "beast -> player path found: %d points, first query %.3f ms" % [path.size(), first.ms])
	queries.sort()
	var p95: float = float(queries[mini(queries.size() - 1, int(queries.size() * 0.95))])
	print("path query latency over %d calls: avg %.3f ms, p95 %.3f ms, worst %.3f ms" % [queries.size(), _mean(queries), p95, queries[queries.size() - 1]])

	var validity := _validate_heightmap_route(path, terrain, ruins, player)
	check(validity.valid, "route validity: %d samples, %d unsupported, %d inside ruins, max climb %.2f m, endpoint %.2f m from player" % [validity.checked, validity.unsupported, validity.in_ruins, validity.max_climb, validity.endpoint_gap])
	check(path.size() >= 2 and path.size() < 4000, "route size sane (%d points)" % path.size())

	var d0 := beast.global_position.distance_to(player.global_position)
	beast.take_hit(1.0, beast.global_position + Vector3.RIGHT)
	var states: Array[String] = []
	var moved := 0.0
	var worst_support := 0.0
	for i in 240:
		await physics_frame
		states.append(beast.state)
		var g := terrain.data.get_height(beast.global_position)
		worst_support = maxf(worst_support, absf(beast.global_position.y - g))
		moved = maxf(moved, d0 - beast.global_position.distance_to(player.global_position))
	var reached_chase := "chase" in states or "attack" in states or "windup" in states or "recover" in states
	check(reached_chase, "the hit put the beast into combat (states seen: %s)" % [states.slice(0, mini(6, states.size()))])
	check(moved > 0.5, "the beast physically closed on the player by %.2f m over 240 physics frames" % moved)
	check(worst_support < 2.5, "the beast stayed on the terrain while moving (worst ground offset %.2f m)" % worst_support)
	print("beast final state: %s, distance %.2f m (started %.2f m)" % [beast.state, beast.global_position.distance_to(player.global_position), d0])

	beast.queue_free()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _inside_any_ruin(ruins: Node3D, p: Vector3) -> bool:
	for body in ruins.get_children():
		var collider := body.get_node_or_null("CollisionShape3D") as CollisionShape3D
		if collider == null or collider.shape is not BoxShape3D:
			continue
		var box := collider.shape as BoxShape3D
		var local: Vector3 = body.global_transform.affine_inverse() * p
		var half := box.size * 0.5 + Vector3(0.5, 1.0, 0.5)
		if abs(local.x) < half.x and abs(local.y) < half.y and abs(local.z) < half.z:
			return true
	return false

func _validate_heightmap_route(path: PackedVector3Array, terrain: Terrain3D, ruins: Node3D, player: CharacterBody3D) -> Dictionary:
	var unsupported := 0
	var in_ruins := 0
	var max_climb := 0.0
	var checked := 0
	for p in path:
		checked += 1
		var g: float = terrain.data.get_height(p)
		if absf(p.y - g) > 1.2:
			unsupported += 1
		if _inside_any_ruin(ruins, p + Vector3.UP * 0.9):
			in_ruins += 1
	for i in range(1, path.size()):
		max_climb = maxf(max_climb, absf(path[i].y - path[i - 1].y))
	var endpoint_gap := path[path.size() - 1].distance_to(player.global_position) if not path.is_empty() else INF
	return {
		"checked": checked,
		"unsupported": unsupported,
		"in_ruins": in_ruins,
		"max_climb": max_climb,
		"endpoint_gap": endpoint_gap,
		"valid": unsupported == 0 and in_ruins == 0 and max_climb < 1.0 and endpoint_gap < 4.0,
	}

func _mean(a: Array) -> float:
	var t := 0.0
	for v in a:
		t += float(v)
	return t / maxf(1.0, a.size())