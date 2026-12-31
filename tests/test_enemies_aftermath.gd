extends SceneTree
## Story 008: the brawl-aftermath recovery (scripts/enemies/infighting.gd
## recover_aftermath, data/infighting.json aftermath_health_ratio).
## Ported from the aftermath_tests of tests/test_enemies.gd @ 1893a12.

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60).timeout.connect(func():
		push_error("Aftermath tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func _run() -> void:
	# The backend's survival loop regenerates health over time; these tests compare exact
	# health before and after the recovery, so it is paused.
	if Game.state():
		Game.state().set_physics_process(false)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(4)
	var player := main.get_node("Player") as CharacterBody3D
	var container := main.get_node("Enemies")
	var nav := container.get_node("Navigation") as EnemyNavigation
	var manager := container.get_node_or_null("Infighting") as Infighting
	check(manager != null, "AC-1 aftermath: the world has an Infighting manager to run the recovery")
	if manager == null:
		main.queue_free()
		await frames(2)
		print("Result: %d failure(s)" % failures)
		quit(0 if failures == 0 else 1)
		return
	await aftermath_tests(main, player, nav, manager)
	main.queue_free()
	await frames(2)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func type_definitions() -> Array:
	var result: Array = []
	var dir := DirAccess.open("res://data/enemy_types")
	if dir:
		var names: Array[String] = []
		for file_name in dir.get_files():
			if file_name.ends_with(".json"):
				names.append(file_name)
		names.sort()
		for file_name in names:
			var item: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/enemy_types/" + file_name))
			if item is Dictionary:
				result.append(item)
	return result

func type_def(id: String) -> Dictionary:
	for entry in type_definitions():
		if str(entry.get("id", "")) == id:
			return (entry as Dictionary).duplicate(true)
	return {}

func terrain_point(main: Node3D, x: float, z: float) -> Vector3:
	var terrain := main.get_node("Terrain") as Terrain3D
	var at := Vector3(x, 0, z)
	at.y = terrain.data.get_height(at) + 0.05
	return at

func spawn_live_actor(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, entry: Dictionary, uid: String, at: Vector2) -> WastelandEnemy:
	var script := Spawner.enemy_script(str(entry.get("id", "")))
	var actor := script.new() as WastelandEnemy
	actor.configure(entry.duplicate(true), uid, player, nav)
	main.get_node("Enemies").add_child(actor)
	actor.global_position = terrain_point(main, at.x, at.y)
	actor.home = actor.global_position
	return actor

func open_point_near(main: Node3D, at: Vector3, dist: float) -> Vector3:
	var dir := -Vector2(at.x, at.z)
	dir = dir.normalized() if dir.length_squared() > 0.001 else Vector2(0, 1)
	var p := Vector2(at.x, at.z) + dir * dist
	return terrain_point(main, p.x, p.y)

func free_actors(actors: Array) -> void:
	for actor in actors:
		if is_instance_valid(actor):
			(actor as Node).free()

func _aftermath_member(main: Node3D) -> WastelandEnemy:
	var enc := main.get_node_or_null("Encounters") as Encounters
	if enc == null:
		return null
	for rec_id in enc.records:
		var rec: Dictionary = enc.records[rec_id]
		if bool(rec.get("cleared", false)) or str(rec.get("kind", "")) not in ["camp", "dread"]:
			continue
		for e in rec.get("enemies", []):
			if is_instance_valid(e) and e is WastelandEnemy:
				var m := e as WastelandEnemy
				if m.health > 0.0 and m.state != "dead":
					return m
	return null

func aftermath_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, manager: Infighting) -> void:
	player.set_physics_process(false)
	var member := _aftermath_member(main)
	check(member != null, "AC-1 aftermath: an uncleared camp/dread member exists to test recovery")
	if member == null or manager == null:
		return
	var ratio := Infighting.aftermath_health_ratio()
	check(ratio > 0.05 and ratio <= 0.6 and Infighting.config().has("aftermath_health_ratio"), "AC-1 aftermath: recovery ratio lives in data/infighting.json (%.2f)" % ratio)
	var cap := member.max_health * ratio
	var saved_health := member.health
	var saved_state := member.state
	var saved_proc := member.is_physics_processing()
	var saved_damaged := member.player_damaged
	var saved_rival := member.rival
	var saved_home := member.home
	var saved_pos := member.global_position
	var cam := root.get_viewport().get_camera_3d()
	var saved_cam := cam.global_transform if cam != null and cam.is_inside_tree() else Transform3D.IDENTITY
	var reset_member := func() -> void:
		if member.rival != null and is_instance_valid(member.rival):
			member.rival = null
		member.player_damaged = false
		member.health = member.max_health * 0.05
		member.reaction = 0.0
		if member.state != "idle":
			member.transition("idle")
	# 1. Brawl over, out of sight (player at the start, beyond the watch radius): recovers to 40%.
	Game.vitals().reset()
	player.global_position = terrain_point(main, 0.0, 0.0)
	reset_member.call()
	var healed := manager.recover_aftermath(member)
	check(healed and is_equal_approx(member.health, cap), "AC-1 aftermath: after the brawl an out-of-sight encounter member below 40%% recovers to 40%% (%.1f -> %.1f of %.1f)" % [member.max_health * 0.05, member.health, member.max_health])
	# 2. Damage the player dealt is never healed, even out of sight.
	reset_member.call()
	member.player_damaged = true
	var took := manager.recover_aftermath(member)
	check(not took and is_equal_approx(member.health, member.max_health * 0.05), "AC-1 aftermath: player-damaged enemy stays at its health (%.1f)" % member.health)
	# 3. Still brawling (rival present): no recovery yet.
	reset_member.call()
	var other := spawn_live_actor(main, player, nav, type_def("rust_hound"), "aftermath_rival#0", Vector2(member.global_position.x, member.global_position.z) + Vector2(2.0, 0.0))
	member.rival = other
	var during := manager.recover_aftermath(member)
	check(not during and is_equal_approx(member.health, member.max_health * 0.05), "AC-1 aftermath: a member still brawling does not recover")
	member.rival = null
	free_actors([other])
	# 4. In front of the player (within the watch radius, on screen): never heals.
	reset_member.call()
	player.global_position = terrain_point(main, 0.0, 0.0)
	var near := open_point_near(main, member.global_position, 9.0)
	player.global_position = near
	if cam != null and cam.is_inside_tree():
		cam.global_position = player.global_position + Vector3.UP * 1.6
		cam.look_at(member.global_position + Vector3.UP * 0.8, Vector3.UP)
	player.look_at(Vector3(member.global_position.x, player.global_position.y, member.global_position.z), Vector3.UP)
	var visible_heal := manager.recover_aftermath(member)
	check(not visible_heal and is_equal_approx(member.health, member.max_health * 0.05), "AC-1 aftermath: an enemy in front of the player within the watch radius does not heal")
	# 5. Same spot, camera turned away (behind the camera): recovers even within the watch radius.
	reset_member.call()
	if cam != null and cam.is_inside_tree():
		var away_point: Vector3 = player.global_position + (player.global_position - member.global_position).normalized() * 12.0 + Vector3.UP * 1.6
		cam.look_at(away_point, Vector3.UP)
	player.look_at(Vector3(player.global_position.x - (member.global_position.x - player.global_position.x), player.global_position.y, player.global_position.z - (member.global_position.z - player.global_position.z)), Vector3.UP)
	var behind_ok := manager.recover_aftermath(member)
	check(behind_ok and is_equal_approx(member.health, cap), "AC-1 aftermath: an enemy behind the camera recovers even within the watch radius (%.1f)" % member.health)
	# Restore the encounter member and the player.
	if member.state != saved_state:
		member.transition(saved_state if saved_state in ["idle", "patrol"] else "idle")
	member.health = saved_health
	member.player_damaged = saved_damaged
	member.rival = saved_rival
	member.home = saved_home
	member.global_position = saved_pos
	member.set_physics_process(saved_proc)
	if cam != null and cam.is_inside_tree():
		cam.global_transform = saved_cam
	player.global_position = terrain_point(main, 0.0, 0.0)
	Game.vitals().reset()