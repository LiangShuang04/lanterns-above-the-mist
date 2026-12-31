extends SceneTree
## Story 013: bodies fall instead of vanishing upright.
## Run: godot --headless --path . --script res://tests/test_enemies_death_fall.gd
## Shots: godot --path . --script res://tests/test_enemies_death_fall.gd -- shots <out_dir>

const DATA_PATH := "res://data/death-fall.json"
const DT := 1.0 / 60.0
const NUMERIC_KEYS := ["max_distance", "topple_seconds", "rest_seconds", "fade_seconds", "landing_fraction", "bounce", "skid_distance", "settle_roll", "ground_lift", "max_slope_degrees"]

var failures := 0
var main: Node3D
var player: CharacterBody3D
var terrain: Terrain3D
var nav: EnemyNavigation
var config: Dictionary = {}

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120).timeout.connect(func():
		push_error("Death fall tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func load_config() -> Dictionary:
	if not FileAccess.file_exists(DATA_PATH):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	return parsed if parsed is Dictionary else {}

func _run() -> void:
	if Game.state():
		Game.state().set_physics_process(false)
	if Game.vitals():
		Game.vitals().reset()
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and str(args[0]).trim_prefix("--") == "shots":
		await _shots(str(args[1]) if args.size() > 1 else ".godot/shots")
		quit(0)
		return
	config = load_config()
	DeathFall.reset_cache()
	check_config()
	main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(4)
	player = main.get_node("Player") as CharacterBody3D
	terrain = main.get_node("Terrain") as Terrain3D
	nav = main.get_node("Enemies/Navigation") as EnemyNavigation
	player.set_physics_process(false)
	for node in main.get_node("Enemies").get_children():
		if node is WastelandEnemy:
			(node as WastelandEnemy).set_physics_process(false)
	await test_topple_and_rest()
	await test_terrain_slope()
	await test_beast_models()
	await test_signals_loot_xp_and_collision()
	await test_distance_cutoff()
	await test_performance()
	main.queue_free()
	await frames(2)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func check_config() -> void:
	check(not config.is_empty(), "AC-4: data/death-fall.json parses as an object")
	var all_numeric := true
	for key in NUMERIC_KEYS:
		var value: Variant = config.get(key)
		if not (value is float or value is int):
			all_numeric = false
	check(all_numeric, "AC-4: every death-fall number lives in data/death-fall.json")
	check(is_equal_approx(float(config.get("max_distance", 0.0)), 45.0), "AC-3: cutoff distance is 45 m")
	var topple := float(config.get("topple_seconds", 0.0))
	var rest := float(config.get("rest_seconds", 0.0))
	check(topple >= 0.2 and topple <= 1.5, "AC-1: topple_seconds is a short fall (%.2f s)" % topple)
	check(rest >= 1.5 and rest <= 2.6, "AC-1: rest_seconds rests about 2 s (%.2f s)" % rest)
	var cfg := DeathFall.config()
	var from_data := true
	for key in NUMERIC_KEYS:
		if not is_equal_approx(float(cfg.get(key, -999.0)), float(config.get(key, -9999.0))):
			from_data = false
	check(from_data, "AC-4: DeathFall reads its numbers from data/death-fall.json")

func definition(id: String) -> Dictionary:
	for entry in Spawner.definitions():
		if entry is Dictionary and str((entry as Dictionary).get("id", "")) == id:
			return (entry as Dictionary).duplicate(true)
	return {}

func terrain_point(x: float, z: float) -> Vector3:
	var at := Vector3(x, 0.0, z)
	at.y = float(terrain.data.get_height(at)) + 0.05
	return at

func spawn_actor(def: Dictionary, uid: String, at: Vector3, keep_loot := false) -> WastelandEnemy:
	var entry := def.duplicate(true)
	if not keep_loot:
		entry.loot = []
	var script := Spawner.enemy_script(str(entry.get("id", "")))
	var actor := script.new() as WastelandEnemy
	actor.configure(entry, uid, player, nav)
	main.get_node("Enemies").add_child(actor)
	actor.set_physics_process(false)
	actor.global_position = at
	actor.home = at
	actor.can_see_player = true
	actor.sense_clock = 999.0
	actor.last_seen = 0.0
	actor.cooldown = 0.0
	actor.rng.seed = hash(uid)
	return actor

func kill(actor: WastelandEnemy, from_offset: Vector3) -> void:
	actor.take_hit(actor.max_health + 100.0, actor.global_position + from_offset, Vector3.ZERO)

func tick_for(actor: WastelandEnemy, seconds: float) -> void:
	var steps := ceili(seconds / DT)
	for i in steps:
		actor._physics_process(DT)

func terrain_normal(at: Vector3) -> Vector3:
	var xz := Vector3(at.x, 0.0, at.z)
	if terrain.data != null and terrain.data.has_method("get_normal"):
		var value: Variant = terrain.data.get_normal(xz)
		if value is Vector3 and (value as Vector3).length_squared() > 0.25:
			return (value as Vector3).normalized()
	var h := 0.5
	var hl := float(terrain.data.get_height(xz + Vector3(-h, 0.0, 0.0)))
	var hr := float(terrain.data.get_height(xz + Vector3(h, 0.0, 0.0)))
	var hu := float(terrain.data.get_height(xz + Vector3(0.0, 0.0, -h)))
	var hd := float(terrain.data.get_height(xz + Vector3(0.0, 0.0, h)))
	return Vector3((hl - hr) / (2.0 * h), 1.0, (hu - hd) / (2.0 * h)).normalized()

func model_bounds_world(actor: WastelandEnemy) -> AABB:
	var has := false
	var result := AABB()
	for visual in actor.visuals:
		if not is_instance_valid(visual) or visual.mesh == null:
			continue
		var local := visual.get_aabb()
		for index in 8:
			var corner := visual.global_transform * local.get_endpoint(index)
			if not has:
				result = AABB(corner, Vector3.ZERO)
				has = true
			else:
				result = result.expand(corner)
	if not has:
		return AABB(actor.global_position, Vector3.ZERO)
	return result

func ground_gap(actor: WastelandEnemy) -> float:
	var lowest := Vector3.INF
	for visual in actor.visuals:
		if not is_instance_valid(visual) or visual.mesh == null:
			continue
		var local := visual.get_aabb()
		for index in 8:
			var corner := visual.global_transform * local.get_endpoint(index)
			if corner.y < lowest.y:
				lowest = corner
	if lowest == Vector3.INF:
		return 0.0
	var ground := float(terrain.data.get_height(Vector3(lowest.x, 0.0, lowest.z)))
	return lowest.y - ground

func test_topple_and_rest() -> void:
	var def := definition("dust_reaver")
	check(str(def.get("body", {}).get("build", "")) == "abacus_adept" or not def.is_empty(), "AC-3: humanoid test definition loads")
	player.global_position = terrain_point(4.0, -1.0)
	var at := terrain_point(5.0, -4.0)
	var actor := spawn_actor(def, "df_human#0", at)
	var start_pos := actor.global_position
	var start_center := model_bounds_world(actor).get_center()
	kill(actor, Vector3(0.0, 0.0, 2.0))
	var fall := actor.death_fall
	check(actor.state == "dead" and fall != null, "AC-1: a humanoid death starts a fall")
	if fall == null:
		actor.free()
		return
	var away := Vector3(0.0, 0.0, -1.0)
	check(fall.direction.dot(away) > 0.95, "AC-1: topples away from the killing blow (dir %s)" % str(fall.direction))
	check(is_equal_approx(fall.topple_seconds, float(config.get("topple_seconds", 0.0))), "AC-4: topple duration comes from data/death-fall.json")
	check(is_equal_approx(fall.rest_seconds, float(config.get("rest_seconds", 0.0))), "AC-4: rest duration comes from data/death-fall.json")
	var up_start := actor.model.global_transform.basis.orthonormalized().y
	tick_for(actor, fall.topple_seconds * 0.5)
	var up_mid := actor.model.global_transform.basis.orthonormalized().y
	check(up_start.dot(Vector3.UP) > 0.99 and up_mid.dot(away) > 0.05 and up_mid.dot(Vector3.UP) < 0.97, "AC-1: the body pivots toward the fall mid-topple (up %s)" % str(up_mid))
	tick_for(actor, fall.topple_seconds * 0.5 + 0.08)
	check(fall.phase == "rest", "AC-1: the topple lands and starts resting (phase %s)" % fall.phase)
	var basis_rest := actor.model.global_transform.basis.orthonormalized()
	var up_after := basis_rest.y
	var back_after := basis_rest.z
	var normal := terrain_normal(actor.global_position)
	check(up_after.dot(away) > 0.8 and absf(up_after.dot(Vector3.UP)) < 0.45, "AC-1: the humanoid lies flat away from the blow (up %s)" % str(up_after))
	check(back_after.dot(normal) > 0.95, "AC-1: the body rests with its back on the terrain (back·normal %.3f)" % back_after.dot(normal))
	var center_after := model_bounds_world(actor).get_center()
	var moved_away := Vector3(center_after.x - start_center.x, 0.0, center_after.z - start_center.z).dot(away)
	check(moved_away > 0.25, "AC-1: the body collapses away from the blow (%.2f m)" % moved_away)
	var gap := ground_gap(actor)
	check(gap > -0.12 and gap < 0.3, "AC-1: the body rests on the ground (gap %.3f m)" % gap)
	# Resting: pose does not move during the ~2 s rest.
	var rest_pos := actor.global_position
	var rest_quat := actor.global_basis.get_rotation_quaternion()
	tick_for(actor, fall.rest_seconds * 0.5)
	check(fall.phase == "rest" and not fall.finished and not fall.fade_started, "AC-1: the body rests about 2 s before fading")
	check(actor.global_position.distance_to(rest_pos) < 0.001 and actor.global_basis.get_rotation_quaternion().angle_to(rest_quat) < 0.001, "AC-1: the corpse holds still during the rest")
	tick_for(actor, fall.rest_seconds * 0.5 + 0.1)
	check(fall.phase == "finished" and fall.finished and fall.fade_started, "AC-1: the rest ends and the existing death effect takes over")
	var sink_before := actor.model.position.y
	tick_for(actor, 1.0)
	check(actor.model.position.y < sink_before and actor.visible, "AC-1: the existing dead-state sink finishes the body")
	await frames(ceili(float(config.get("fade_seconds", 0.85)) * 60.0) + 25)
	var faded := true
	for visual in actor.visuals:
		if is_instance_valid(visual):
			faded = faded and visual.transparency >= 0.98
	check(faded or not actor.visible, "AC-1: the corpse fades after resting")
	var remaining := maxf(12.3 - actor.state_time, 0.0)
	tick_for(actor, remaining)
	check(actor.is_queued_for_deletion(), "AC-1: the existing dead-state lifetime frees the corpse (state_time %.2f)" % actor.state_time)
	await frames(2)

func find_slope_spot() -> Vector3:
	for z in range(-44, 45, 4):
		for x in range(-44, 45, 4):
			var at := Vector3(float(x), 0.0, float(z))
			var normal := terrain_normal(at)
			if normal.y < 0.985 and normal.y > 0.90:
				var clear := true
				for rect in main.ruin_rects:
					if (rect as Rect2).grow(4.0).has_point(Vector2(x, z)):
						clear = false
				if clear and at.distance_to(player.global_position) < 40.0:
					return at
	return Vector3.INF

func test_terrain_slope() -> void:
	var def := definition("dust_reaver")
	var spot := find_slope_spot()
	check(spot != Vector3.INF, "AC-1: the map has a slope to settle on")
	if spot == Vector3.INF:
		return
	player.global_position = terrain_point(spot.x, spot.z + 2.0)
	var actor := spawn_actor(def, "df_slope#0", terrain_point(spot.x, spot.z))
	kill(actor, Vector3(0.0, 0.0, 2.0))
	var fall := actor.death_fall
	check(fall != null, "AC-1: fall starts on a slope")
	if fall == null:
		actor.free()
		return
	tick_for(actor, fall.topple_seconds + 0.08)
	var basis := actor.model.global_transform.basis.orthonormalized()
	var center := model_bounds_world(actor).get_center()
	var normal := terrain_normal(center)
	check(normal.y < 0.985, "AC-1: the chosen spot is a real slope (normal %s)" % str(normal))
	check(basis.z.dot(normal) > 0.95, "AC-1: the fallen body aligns with the terrain slope (back·normal %.3f)" % basis.z.dot(normal))
	check(absf(basis.y.dot(normal)) < 0.25, "AC-1: the body lies in the slope plane (up·normal %.3f)" % basis.y.dot(normal))
	var gap := ground_gap(actor)
	check(gap > -0.15 and gap < 0.35, "AC-1: the sloped corpse rests on the terrain (gap %.3f m)" % gap)
	actor.free()

func test_beast_models() -> void:
	for id in ["rust_hound", "sump_crawler"]:
		var def := definition(id)
		check(not def.is_empty(), "AC-3: beast definition %s loads" % id)
		if def.is_empty():
			continue
		player.global_position = terrain_point(-4.0, -1.0)
		var actor := spawn_actor(def, "df_beast_%s#0" % id, terrain_point(-5.0, -4.0))
		var start_center := model_bounds_world(actor).get_center()
		kill(actor, Vector3(2.0, 0.0, 0.0))
		var fall := actor.death_fall
		check(actor.state == "dead" and fall != null, "AC-3: %s starts the fall" % id)
		if fall == null:
			actor.free()
			continue
		var away := Vector3(-1.0, 0.0, 0.0)
		check(fall.direction.dot(away) > 0.95, "AC-3: %s topples away from the blow" % id)
		tick_for(actor, fall.topple_seconds + 0.08)
		var basis := actor.model.global_transform.basis.orthonormalized()
		check(absf(basis.y.dot(Vector3.UP)) < 0.45 and basis.y.dot(away) > 0.6, "AC-3: %s collapses toward the fall (up %s)" % [id, str(basis.y)])
		var normal := terrain_normal(actor.global_position)
		var aligned := maxf(absf(basis.x.dot(normal)), maxf(absf(basis.y.dot(normal)), absf(basis.z.dot(normal))))
		check(aligned > 0.95, "AC-3: %s rests flat on the terrain slope (axis·normal %.3f)" % [id, aligned])
		check(absf(basis.z.dot(Vector3.UP)) < 0.45, "AC-3: %s lies flat instead of standing upright (long axis·up %.3f)" % [id, absf(basis.z.dot(Vector3.UP))])
		var center := model_bounds_world(actor).get_center()
		var moved := Vector3(center.x - start_center.x, 0.0, center.z - start_center.z).dot(away)
		check(moved > 0.1, "AC-3: %s collapses away from the blow (%.2f m)" % [id, moved])
		var gap := ground_gap(actor)
		check(gap > -0.15 and gap < 0.35, "AC-3: %s rests on the ground (gap %.3f m)" % [id, gap])
		actor.free()

func progression_xp() -> int:
	var prog := root.get_node_or_null("Progression")
	return int(prog.get("xp")) if prog != null else 0

func test_signals_loot_xp_and_collision() -> void:
	var def := definition("dust_reaver")
	def.loot = [{"id": "twisted_scrap_metal", "chance": 1.0, "count": [1, 1]}]
	player.global_position = terrain_point(-4.0, -1.0)
	var at := terrain_point(-5.0, -4.0)
	var actor := spawn_actor(def, "df_signals#0", at, true)
	var died_calls := [0]
	var xp_at_died := [-1]
	var xp_before := progression_xp()
	actor.died.connect(func(_e):
		died_calls[0] += 1
		xp_at_died[0] = progression_xp())
	var state_node := Game.state()
	var killed_before: int = (state_node.get("killed") as Array).size() if state_node else 0
	var pickups_before := get_nodes_in_group("pickup").size()
	kill(actor, Vector3(0.0, 0.0, 2.0))
	check(died_calls[0] == 1, "AC-2: died signal fires at the moment of death")
	check(xp_at_died[0] > xp_before or xp_at_died[0] < 0, "AC-2: XP is granted in the same died signal")
	check(progression_xp() > xp_before or not state_node, "AC-2: XP already increased when take_hit returns")
	check(get_nodes_in_group("pickup").size() == pickups_before + 1, "AC-2: loot drops at the moment of death")
	var killed_now: Array = (state_node.get("killed") as Array) if state_node else []
	check(state_node == null or (killed_now.size() == killed_before + 1 and "df_signals#0" in killed_now), "AC-2: the kill ledger records the death immediately")
	check(actor.state == "dead" and actor.death_fall != null, "AC-2: the fall starts in the same frame as the death")
	check(actor.collision_layer == 0 and actor.collision_mask == 0, "AC-2: no corpse blocks movement (layer %d, mask %d)" % [actor.collision_layer, actor.collision_mask])
	actor.take_hit(50.0, actor.global_position, Vector3.ZERO)
	check(died_calls[0] == 1 and get_nodes_in_group("pickup").size() == pickups_before + 1, "AC-2: repeated damage cannot duplicate loot or died")
	# Alive hits never start a fall (damage/AI untouched).
	var alive := spawn_actor(definition("dust_reaver"), "df_alive#0", terrain_point(-6.0, -4.0))
	var health_before := alive.health
	alive.take_hit(10.0, alive.global_position + Vector3(0.0, 0.0, 2.0), Vector3.ZERO)
	check(alive.health < health_before and alive.state != "dead" and alive.death_fall == null, "AC-3: a non-lethal hit only subtracts health as before")
	alive.free()
	actor.free()
	await frames(1)

func test_distance_cutoff() -> void:
	player.global_position = terrain_point(0.0, 0.0)
	var def := definition("dust_reaver")
	var near := spawn_actor(def, "df_near#0", terrain_point(44.0, 0.0))
	var far := spawn_actor(def, "df_far#0", terrain_point(50.0, 2.0))
	check(far.global_position.distance_to(player.global_position) > 45.0, "AC-3: far test enemy is beyond 45 m (%.1f m)" % far.global_position.distance_to(player.global_position))
	kill(near, Vector3(0.0, 0.0, 2.0))
	kill(far, Vector3(0.0, 0.0, 2.0))
	check(near.death_fall != null, "AC-3: an enemy inside 45 m starts the fall")
	check(far.death_fall == null, "AC-3: an enemy beyond 45 m skips the fall")
	check(far.state == "dead" and far.collision_layer == 0 and far.collision_mask == 0, "AC-3: the far enemy still dies and clears collision as before")
	var z_before := far.model.rotation.z
	tick_for(far, 0.4)
	check(far.model.rotation.z > z_before + 0.4, "AC-3: skipped enemy keeps the old dead-state effect (z %.2f -> %.2f)" % [z_before, far.model.rotation.z])
	near.free()
	far.free()

func measure_frame(actors: Array, count: int) -> float:
	var samples: Array[float] = []
	for frame in count:
		var started := Time.get_ticks_usec()
		for actor in actors:
			(actor as WastelandEnemy)._physics_process(DT)
		samples.append(float(Time.get_ticks_usec() - started) / 1000.0)
	samples.sort()
	return samples[samples.size() / 2]

func test_performance() -> void:
	var def := definition("dust_reaver")
	player.global_position = terrain_point(0.0, 0.0)
	var active: Array[WastelandEnemy] = []
	for i in 20:
		var at := terrain_point(1.0 + float(i % 5) * 1.4, -2.0 - float(i / 5) * 1.4)
		var actor := spawn_actor(def, "df_perf_near#%d" % i, at)
		kill(actor, Vector3(0.0, 0.0, 2.0))
		if actor.death_fall == null:
			check(false, "AC-3: perf enemy %d started its fall" % i)
		active.append(actor)
	var baseline: Array[WastelandEnemy] = []
	for i in 20:
		var at := terrain_point(48.0 + float(i % 5) * 1.4, 4.0 + float(i / 5) * 1.4)
		var actor := spawn_actor(def, "df_perf_far#%d" % i, at)
		kill(actor, Vector3(0.0, 0.0, 2.0))
		if actor.death_fall != null:
			check(false, "AC-3: perf baseline enemy %d skipped the fall" % i)
		baseline.append(actor)
	var active_ms := measure_frame(active, 24)
	var baseline_ms := measure_frame(baseline, 24)
	var overhead := maxf(active_ms - baseline_ms, 0.0)
	print("Death fall perf: 20 enemies %.3f ms/frame active, %.3f ms/frame baseline, +%.3f ms" % [active_ms, baseline_ms, overhead])
	check(active_ms < 0.3, "AC-3: 20 falling enemies take under 0.3 ms per frame (%.3f ms)" % active_ms)
	check(overhead < 0.3, "AC-3: the fall adds under 0.3 ms per frame over the old dead effect (+%.3f ms)" % overhead)
	for actor in active:
		actor.free()
	for actor in baseline:
		actor.free()

# --- shots: before / falling / after for a humanoid and a beast -----------------------

func pixel_change(a: Image, b: Image) -> float:
	if a == null or b == null or a.get_size() != b.get_size():
		return 0.0
	var changed := 0
	var total := 0
	for y in range(0, a.get_height(), 4):
		for x in range(0, a.get_width(), 4):
			var la := a.get_pixel(x, y)
			var lb := b.get_pixel(x, y)
			var diff := absf(la.r - lb.r) + absf(la.g - lb.g) + absf(la.b - lb.b)
			total += 1
			if diff > 0.12:
				changed += 1
	return 100.0 * float(changed) / maxf(float(total), 1.0)

func _shots(out_dir: String) -> void:
	var raw_dir := out_dir
	if not (raw_dir.begins_with("res://") or raw_dir.begins_with("user://") or raw_dir.is_absolute_path()):
		raw_dir = "res://" + raw_dir
	var dir := ProjectSettings.globalize_path(raw_dir)
	DirAccess.make_dir_recursive_absolute(dir)
	if Game.state():
		Game.state().set_physics_process(false)
	if Game.vitals():
		Game.vitals().reset()
	var scene := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(scene)
	current_scene = scene
	await frames(25)
	var loading := scene.get_node_or_null("Loading")
	if loading:
		loading.free()
	for layer in scene.find_children("*", "CanvasLayer", true, false):
		layer.visible = false
	var world_player := scene.get_node("Player") as CharacterBody3D
	world_player.set_physics_process(false)
	world_player.invulnerable = true
	var player_model := world_player.get_node_or_null("Model") as Node3D
	if player_model:
		player_model.visible = false
	var rig := world_player.get_node_or_null("CameraRig")
	if rig is Node:
		(rig as Node).set_process(false)
	var world_terrain := scene.get_node("Terrain") as Terrain3D
	for enemy in get_nodes_in_group("enemy"):
		if enemy is Node3D:
			(enemy as Node3D).visible = false
		enemy.set_physics_process(false)
	var camera := root.get_viewport().get_camera_3d()
	camera.reparent(scene, true)
	camera.top_level = true
	main = scene
	terrain = world_terrain
	player = world_player
	nav = scene.get_node("Enemies/Navigation") as EnemyNavigation
	var ground := Vector3(3.0, 0.0, -4.0)
	ground.y = float(world_terrain.data.get_height(ground))
	world_player.global_position = Vector3(ground.x, 0.0, ground.z + 3.0)
	world_player.global_position.y = float(world_terrain.data.get_height(world_player.global_position))
	for entry in [["dust_reaver", "humanoid"], ["rust_hound", "beast"]]:
		var id := str(entry[0])
		var label := str(entry[1])
		var def := definition(id)
		check(not def.is_empty(), "shots: %s definition loads" % id)
		if def.is_empty():
			continue
		var actor := spawn_actor(def, "df_shot_%s#0" % id, ground + Vector3(0.0, 0.05, 0.0))
		actor.set_physics_process(false)
		actor.model.rotation.y = 0.0
		actor.animate(0.016, 0.0)
		camera.global_position = Vector3(ground.x + 4.4, ground.y + 2.4, ground.z + 1.8)
		camera.look_at(Vector3(ground.x, ground.y + 0.6, ground.z - 0.6))
		camera.reset_physics_interpolation()
		for i in 6:
			await process_frame
		var before_path := dir.path_join("%s_before.png" % label)
		var before_image := root.get_viewport().get_texture().get_image()
		before_image.save_png(before_path)
		var before_box := model_bounds_world(actor)
		actor.set_physics_process(true)
		kill(actor, Vector3(0.0, 0.0, 2.0))
		var fall := actor.death_fall
		var falling_path := ""
		var waited := 0
		while fall != null and fall.elapsed < fall.topple_seconds * 0.5 and waited < 240:
			await physics_frame
			waited += 1
		if fall != null and fall.elapsed < fall.topple_seconds:
			await process_frame
			falling_path = dir.path_join("%s_falling.png" % label)
			root.get_viewport().get_texture().get_image().save_png(falling_path)
		waited = 0
		while fall != null and fall.phase != "rest" and waited < 240:
			await physics_frame
			waited += 1
		for i in 6:
			await process_frame
		var after_path := dir.path_join("%s_after.png" % label)
		var after_image := root.get_viewport().get_texture().get_image()
		after_image.save_png(after_path)
		var after_box := model_bounds_world(actor)
		var gap := 0.0
		if after_box.size.y >= 0.0:
			var low_x := after_box.position.x
			var low_z := after_box.position.z
			gap = after_box.position.y - float(world_terrain.data.get_height(Vector3(low_x, 0.0, low_z)))
		print("SHOT %s: before=%s falling=%s after=%s (phase %s, box before %.2f x %.2f x %.2f -> after %.2f x %.2f x %.2f, changed pixels %.1f%%, after box bottom %.2f m)" % [label, before_path, falling_path, after_path, str(fall.phase) if fall != null else "none", before_box.size.x, before_box.size.y, before_box.size.z, after_box.size.x, after_box.size.y, after_box.size.z, pixel_change(before_image, after_image), gap])
		actor.free()
		await frames(2)
	print("shots saved to %s" % dir)
	quit(0)
