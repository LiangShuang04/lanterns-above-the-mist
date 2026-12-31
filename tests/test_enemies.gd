extends SceneTree

var failures := 0
class DodgeTarget:
	extends CharacterBody3D
	var invulnerable := false

class CombatDummy:
	extends CharacterBody3D
	var health := 100.0
	var faction := "construct"
	var state := "idle"
	var hit_pause := 0.0
	var impacts: Array[Vector3] = []
	func take_hit(amount: float, _from: Vector3, force := Vector3.ZERO, _point := Vector3.INF) -> void:
		health -= amount
		impacts.append(force)

class SoundSpy:
	extends Node
	var events: Array[String] = []
	func play(event: String, _at := Vector3.INF) -> void:
		events.append(event)

class TestCombat:
	extends PlayerCombat
	var captured := false
	func mouse_captured() -> bool:
		return captured

class HookEnemy:
	extends WastelandEnemy
	var windups: Array = []
	var strikes: Array = []
	func choose_attack(distance: float) -> String:
		return "heavy" if distance < 2.0 else "light"
	func on_windup(attack: String, duration: float) -> void:
		windups.append([attack, duration])
	func on_strike(attack: String) -> void:
		strikes.append(attack)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60).timeout.connect(func():
		push_error("Enemy tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func step_combat(combat: Node, steps: int, delta := 1.0 / 60.0) -> void:
	for i in steps:
		if combat.hitstop_until > 0:
			combat._release_hitstop()
		combat._physics_process(delta)

func has_user_flag(name: String) -> bool:
	for arg in OS.get_cmdline_user_args():
		if str(arg).trim_prefix("--") == name:
			return true
	return false

func output_dir() -> String:
	for arg in OS.get_cmdline_user_args():
		var value := str(arg)
		if value.begins_with("-") or value in ["showcase", "elites", "profile"]:
			continue
		return value.rstrip("/")
	return "/private/tmp/enemies-review"

func _run() -> void:
	# The backend's survival loop regenerates health over time; these tests compare exact
	# health before and after blows, so it is paused (it has its own tests in test_backend).
	if Game.state():
		Game.state().set_physics_process(false)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	if has_user_flag("profile"):
		await profile_enemies(main)
		quit()
		return
	if has_user_flag("showcase"):
		await showcase(main)
		quit()
		return
	var player := main.get_node("Player") as CharacterBody3D
	var terrain := main.get_node("Terrain") as Terrain3D
	var container := main.get_node("Enemies")
	var nav := container.get_node("Navigation") as EnemyNavigation
	await frames(4)
	var enemies := get_nodes_in_group("enemy")
	await calm_opening_tests(main)
	await frames(4)
	check(nav.ready_for_paths and nav.navigation_mesh.get_polygon_count() > 0 and nav.bake_ms < 300, "Runtime Recast bake %.2f ms, %d polygons" % [nav.bake_ms, nav.navigation_mesh.get_polygon_count()])
	for enemy in enemies:
		enemy.set_physics_process(false)
	# A long ruin: paths and actual movement must detour round its footprint.
	var wall: Rect2 = main.ruin_rects[1]
	for r: Rect2 in main.ruin_rects:
		if maxf(r.size.x, r.size.y) > maxf(wall.size.x, wall.size.y):
			wall = r
	var across := Vector2(0, 1) if wall.size.x > wall.size.y else Vector2(1, 0)
	var distance := (wall.size.y if wall.size.x > wall.size.y else wall.size.x) * 0.5 + 2.0
	var a := wall.get_center() + across * distance
	var b := wall.get_center() - across * distance
	var start := Vector3(a.x, 0, a.y)
	var finish := Vector3(b.x, 0, b.y)
	start.y = terrain.data.get_height(start) + 0.05
	finish.y = terrain.data.get_height(finish) + 0.05
	var route := nav.route(start, finish)
	var detour := 0.0
	var safe_route := route.size() >= 3
	for i in range(1, route.size()):
		detour += route[i - 1].distance_to(route[i])
		for sample in 20:
			var point := route[i - 1].lerp(route[i], sample / 20.0)
			safe_route = safe_route and not wall.has_point(Vector2(point.x, point.z))
	check(safe_route and detour > start.distance_to(finish) + 1, "Navigation path detours around a ruin (%.2f m)" % detour)
	var data: Dictionary = Spawner.definitions()[2].duplicate(true)
	data.behaviour = "rusher"
	data.erase("attacks")
	data.erase("weak_point")
	data.loot = [{"id": "box_of_screws", "chance": 1.0, "count": [2, 2]}]
	var subject := WastelandEnemy.new()
	subject.configure(data, "test#0", player, nav)
	container.add_child(subject)
	subject.global_position = start
	subject.home = start
	player.global_position = start + Vector3(0, 0, 3)
	player.global_position.y = terrain.data.get_height(player.global_position) + 0.1
	await frames(25)
	check(subject.state in ["alert", "chase", "windup"], "Enemy notices player and alerts")
	subject.transition("chase")
	player.global_position = finish
	subject.last_seen = 0
	var crossed_ruin := false
	for i in 210:
		await frames(1)
		crossed_ruin = crossed_ruin or wall.has_point(Vector2(subject.position.x, subject.position.z))
		if subject.global_position.distance_to(player.global_position) < float(data.attack_range) + 0.5:
			break
	check(not crossed_ruin and subject.global_position.distance_to(player.global_position) < float(data.attack_range) + 0.8, "Chasing enemy physically goes around the ruin")
	# Controlled open arena for timing and immunity assertions.
	player.set_physics_process(false)
	player.global_position = Vector3(0, 0.1, 0)
	subject.global_position = Vector3(0, 0.1, -1.2)
	subject.velocity = Vector3.ZERO
	subject.transition("windup")
	Game.vitals().reset()
	var before := Game.vitals().health
	await frames(ceili(float(data.windup) * 60) - 2)
	check(Game.vitals().health == before, "No hit before full windup")
	await frames(4)
	check(Game.vitals().health < before, "Enemy blow lands after windup")
	subject.set_physics_process(false)
	var dodge_target := DodgeTarget.new()
	main.add_child(dodge_target)
	dodge_target.invulnerable = true
	before = Game.vitals().health
	var hurt := CombatDamage.hurt_player(dodge_target, 50, Vector3.FORWARD)
	check(not hurt and Game.vitals().health == before, "Hit during player.invulnerable does no damage")
	dodge_target.invulnerable = false
	check(CombatDamage.hurt_player(dodge_target, 1, Vector3.FORWARD), "Hit outside i-frames lands")
	dodge_target.queue_free()
	player.get_node("PlayerCombat").free()
	var combat := TestCombat.new()
	combat.name = "PlayerCombat"
	player.add_child(combat)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	check(not combat.begin_attack("light"), "Uncaptured mouse cannot attack")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	combat._input(click)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	combat.captured = true
	click.pressed = false
	combat._input(click)
	check(combat.pending.is_empty(), "First capture click cannot arm or release an attack")
	Game.inventory().clear()
	Game.inventory().add("rusty_machete")
	Game.inventory().equip(0)
	player.get_node("Model").rotation.y = 0
	subject.global_position = Vector3(0, 0.1, -1.2)
	subject.health = 20
	var loot_before := get_nodes_in_group("pickup").size()
	var hitstop_seen := [false]
	player.set_physics_process(true)
	combat.attack_hit.connect(func(_kind, hits):
		if hits > 0:
			hitstop_seen[0] = combat.hitstop_until > Time.get_ticks_msec() and not player.is_physics_processing())
	subject.global_position.z = 0.8
	check(combat.begin_attack("light"), "Equipped light attack starts")
	step_combat(combat, 60)
	check(subject.health == 20, "Player hit arc excludes enemy behind player")
	subject.global_position.z = -0.8
	combat.begin_attack("light")
	step_combat(combat, 60)
	var expected_health := 20.0 - float(Game.inventory().equipped_item("weapon").stats.damage)
	check(subject.health == expected_health, "Light attack uses equipped weapon damage from the current item table")
	check(hitstop_seen[0] and player.is_physics_processing(), "Hitstop freezes player on hit and restores physics afterward")
	var press := InputEventAction.new()
	press.action = "attack"
	press.pressed = true
	combat._input(press)
	step_combat(combat, 23)
	check(combat.pending.is_empty() and subject.health == expected_health, "Holding attack does not fire before 0.4 seconds")
	step_combat(combat, 3)
	check(combat.pending == "heavy", "Holding attack 0.4 seconds starts a heavy windup")
	step_combat(combat, 40)
	check(subject.health == 0 and subject.state == "dead", "Player heavy attack kills enemy with equipped weapon")
	check(get_nodes_in_group("pickup").size() == loot_before + 1, "Death rolls loot once through Pickup.create")
	subject.take_hit(999, Vector3.ZERO)
	check(get_nodes_in_group("pickup").size() == loot_before + 1, "Repeated damage cannot duplicate death loot")
	player.set_physics_process(false)
	await behaviour_tests(main, player, nav)
	await elite_tests(main, player, nav)
	await moveset_tests(main, player, nav)
	await limbo_ai_tests(main, player, nav)
	await extension_tests(main, player, nav)
	await spawner_tests(main, player, nav)
	await quest_spawn_tests(main)
	await roster_tests(main, player, nav)
	await beast_tests(main, player, nav)
	await attack_tests(main, player, nav)
	await material_tests(main, player, nav)
	await fight_readability_tests(main, player, nav)
	await signature_attack_tests(main, player, nav)
	await bark_tests(main, player, nav)
	# All spawned enemies run for the performance comparison, with identical rendering.
	player.global_position = Vector3.ZERO
	Game.vitals().reset()
	var baseline := measure_enemy_work([])
	var active := measure_enemy_work(enemies)
	print("Enemy physics overhead: %.3f ms (median of 9 x 60 fixed 60 Hz ticks, off %.3f / on %.3f)" % [active - baseline, baseline, active])
	check(active - baseline <= 1.5, "All spawned enemies add <=1.5 ms physics time")
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	main.queue_free()
	await frames(2)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func measure_enemy_work(enemies: Array) -> float:
	var live: Array = []
	for enemy in enemies:
		if enemy is WastelandEnemy and (enemy as Node).is_inside_tree() and (enemy as Node).process_mode != Node.PROCESS_MODE_DISABLED:
			(enemy as Node).set_physics_process(false)
			live.append(enemy)
	var samples: Array[float] = []
	for run in 9:
		var started := Time.get_ticks_usec()
		for tick in 60:
			for enemy in live:
				(enemy as WastelandEnemy)._physics_process(1.0 / 60.0)
		samples.append(float(Time.get_ticks_usec() - started) / 1000.0 / 60.0)
	samples.sort()
	return samples[samples.size() / 2]

func showcase(main: Node3D) -> void:
	await frames(3)
	var loading := main.get_node_or_null("Loading")
	if loading:
		loading.free()
	for layer in main.find_children("*", "CanvasLayer", true, false):
		layer.visible = false
	var dir := output_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	var prefix := "elite" if has_user_flag("elites") else "enemy"
	for enemy in get_nodes_in_group("enemy"):
		enemy.visible = false
		enemy.set_physics_process(false)
	var player := main.get_node("Player") as CharacterBody3D
	player.set_physics_process(false)
	player.get_node("Model").visible = false
	player.get_node("CameraRig").set_process(false)
	var camera := root.get_viewport().get_camera_3d()
	camera.reparent(main, true)
	camera.top_level = true
	camera.global_position = Vector3(0, 2.6, 4.7)
	camera.look_at(Vector3(0, 1, -4))
	camera.reset_physics_interpolation()
	player.global_position = camera.global_position
	var all := Spawner.definitions()
	var cast: Array[WastelandEnemy] = []
	for i in 4:
		var entry: Dictionary = all[[2, 0, 1, 5][i]]
		if has_user_flag("elites"):
			EliteAffixes.load_content()
			entry = EliteAffixes.apply(entry, EliteAffixes.affixes[[0, 1, 4, 6][i]], str(EliteAffixes.names[entry.faction][0]))
		var actor := WastelandEnemy.new()
		actor.configure(entry, "showcase#%d" % i, player, main.get_node("Enemies/Navigation"))
		main.get_node("Enemies").add_child(actor)
		actor.global_position = Vector3(-3.5 + i * 2.3, 0, -4)
		actor.global_position.y = main.get_node("Terrain").data.get_height(actor.global_position)
		actor.model.rotation.y = PI
		actor.set_physics_process(false)
		actor.animate(0.016, 0)
		cast.append(actor)
	for i in 40:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(dir.path_join(prefix + "_lineup.png"))
	for actor in cast:
		actor.transition("windup")
		actor.state_time = float(actor.data.windup) * 0.8
		actor.animate(0.016, 0)
	for i in 10:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(dir.path_join(prefix + "_windup.png"))
	var raider: WastelandEnemy = cast[0]
	raider.transition("idle")
	raider.state_time = 0
	raider.reaction = 0
	var scale := raider.model.scale.y
	var forward := -raider.model.global_transform.basis.z.normalized()
	camera.global_position = raider.global_position + forward * 1.8 + Vector3.UP * 1.32 * scale
	camera.look_at(raider.global_position + Vector3.UP * 1.62 * scale)
	camera.reset_physics_interpolation()
	player.global_position = camera.global_position
	raider.animate(0.016, 0)
	for i in 10:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(dir.path_join("enemy_closeup.png"))
	for actor in cast:
		actor.visible = false
	var types := type_definitions()
	var terrain := main.get_node("Terrain") as Terrain3D
	var cols := 5
	var col_spacing := 9.0
	var row_spacing := 7.0
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	var max_height := 1.0
	for i in types.size():
		var entry: Dictionary = types[i]
		var row := i / cols
		var col := i % cols
		var cols_in_row := mini(cols, types.size() - row * cols)
		var x := (col - (cols_in_row - 1) * 0.5) * col_spacing
		var z := -6.0 - row * row_spacing
		var at := Vector3(x, 0, z)
		at.y = terrain.data.get_height(at) + 0.05
		var beast := Spawner.make_enemy(entry, "beast_showcase_%d" % i, at, main)
		if beast:
			beast.set_physics_process(false)
			beast.model.rotation.y = PI
			beast.animate(0.016, 0)
			min_x = minf(min_x, x)
			max_x = maxf(max_x, x)
			min_z = minf(min_z, z)
			max_z = maxf(max_z, z)
			max_height = maxf(max_height, float(entry.body.height))
	var center_x := (min_x + max_x) * 0.5
	var center_z := (min_z + max_z) * 0.5
	var vp_size := root.get_visible_rect().size
	var aspect := vp_size.x / maxf(vp_size.y, 1.0) if vp_size.x > 0.0 else 16.0 / 9.0
	camera.fov = 65.0
	var tan_v := tan(deg_to_rad(camera.fov * 0.5))
	var tan_h := tan_v * maxf(aspect, 1.2)
	var half_w := (max_x - min_x) * 0.5 + col_spacing * 0.65
	var half_h := max_height * 0.5 + 0.8
	var half_depth := (max_z - min_z) * 0.5 + row_spacing * 0.55
	var dist := (maxf(half_w / tan_h, half_h / tan_v) + half_depth + 2.0) * 1.12
	var target := Vector3(center_x, max_height * 0.42, center_z)
	camera.global_position = target + Vector3(0.0, max_height * 0.25 + 0.6, dist)
	camera.look_at(target)
	camera.reset_physics_interpolation()
	player.global_position = camera.global_position
	for i in 20:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(dir.path_join("enemy_beasts.png"))

func behaviour_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	var entries := Spawner.definitions()
	var actor := WastelandEnemy.new()
	actor.configure(entries[0], "test_pack#0", player, nav)
	main.get_node("Enemies").add_child(actor)
	actor.set_physics_process(false)
	actor.position = Vector3(0, 0.1, -7)
	player.position = Vector3(0, 0.1, 0)
	var barks: Array[String] = []
	actor.barked.connect(func(_enemy, line: String): barks.append(line))
	actor.transition("alert")
	check(not barks.is_empty() and actor.bark_set == "beast", "Enemy alert emits a bark from its mapped set")
	actor.transition("chase")
	actor.path_clock = 0
	actor._physics_process(1.0 / 60)
	check(not actor.path.is_empty() and absf(actor.path[-1].x) > 1, "Pack member navigates to a flank instead of a straight rush")
	actor.health = actor.max_health * 0.1
	actor._physics_process(1.0 / 60)
	check(actor.state == "flee", "Beast flees below 22 percent health")
	actor.queue_free()
	var thrower := WastelandEnemy.new()
	thrower.configure(entries[3], "test_thrower#0", player, nav)
	main.get_node("Enemies").add_child(thrower)
	thrower.set_physics_process(false)
	thrower.position = Vector3(0, 0.1, -3)
	thrower.transition("chase")
	thrower.path_clock = 0
	thrower._physics_process(1.0 / 60)
	check(not thrower.path.is_empty() and thrower.path[-1].z < -5, "Thrower retreats when the player closes in")
	thrower.position = Vector3(0, 0.1, -8)
	thrower.transition("windup")
	thrower.strike()
	var debris: EnemyDebris
	for child in main.get_node("Enemies").get_children():
		if child is EnemyDebris:
			debris = child
	check(debris != null and debris.velocity.y > 0 and debris.get_child_count() > 0, "Thrower lobs a visible ballistic projectile")
	var health_before := Game.vitals().health
	player.position.x = 3
	await frames(95)
	check(Game.vitals().health == health_before and not is_instance_valid(debris), "Sidestepping dodges the lob; debris expires on ground impact")
	thrower.queue_free()

func elite_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	EliteAffixes.load_content()
	var entries := Spawner.definitions()
	var deterministic := true
	var allowed := true
	var ordinary := 0
	var elites := 0
	for entry: Dictionary in entries:
		var original := entry.duplicate(true)
		for i in 100:
			var uid := "%s#%d" % [entry.id, i]
			var roll := EliteAffixes.roll(entry, uid)
			deterministic = deterministic and roll == EliteAffixes.roll(entry, uid)
			if roll.has("elite"):
				elites += 1
				allowed = allowed and entry.faction in roll.elite.factions and str(roll.name).contains(str(roll.elite.prefix))
				allowed = allowed and str(roll.name).get_slice(", ", 0) in EliteAffixes.names[entry.faction]
			else:
				ordinary += 1
		allowed = allowed and original == entry
	check(deterministic and allowed and ordinary > 0 and elites > 0, "Elite rolls are deterministic, faction-filtered, individually named and leave base data unchanged (%d/800 elite)" % elites)
	var all_multipliers := true
	for affix: Dictionary in EliteAffixes.affixes:
		var entry: Dictionary = entries.filter(func(e): return e.faction in affix.factions)[0]
		var modified := EliteAffixes.apply(entry, affix, "Test Name")
		for pair in [["health", "health_mult"], ["damage", "damage_mult"], ["move_speed", "speed_mult"], ["windup", "windup_mult"]]:
			all_multipliers = all_multipliers and is_equal_approx(float(modified[pair[0]]), float(entry[pair[0]]) * float(affix[pair[1]]))
		var actor := WastelandEnemy.new()
		actor.configure(modified, "elite_test#" + str(affix.id), player, nav)
		main.get_node("Enemies").add_child(actor)
		actor.set_physics_process(false)
		actor.position = Vector3(1, 0.1, 0)
		check(str(actor.name).contains(str(affix.prefix)) and actor.display_name == str(modified.name) and actor.data.body.accent == affix.tint, "Elite %s has prefixed display/node name and tint" % affix.id)
		check(is_equal_approx(actor.loot_chance(0.2), minf(1, 0.2 * float(affix.loot_bonus))) and actor.loot_chance(1) == 1, "Elite %s applies loot bonus with capped probability" % affix.id)
		match affix.effect:
			"armored":
				var health_before := actor.health
				actor.take_hit(10, Vector3.ZERO)
				check(is_equal_approx(health_before - actor.health, 2), "Armor absorbs eight damage while preserving minimum damage")
			"shielded":
				var health_before := actor.health
				actor.take_hit(10, Vector3.ZERO)
				check(actor.health == health_before and actor.shield == 15, "Shield absorbs damage before health")
				actor.take_hit(30, Vector3.ZERO)
				check(actor.shield == 0 and actor.health == health_before - 15 and not actor.effect_visual.visible, "Shield break passes overflow damage to health")
			"regenerating":
				actor.health -= 6
				var health_before := actor.health
				actor.update_elite(2)
				check(actor.health == health_before, "Regeneration waits between blows")
				actor.update_elite(1)
				check(actor.health == health_before + 3, "Regeneration heals effect_value HP per second")
				actor.update_elite(10)
				check(actor.health == actor.max_health, "Regeneration never exceeds maximum health")
			"frenzied":
				actor.transition("chase")
				var normal_interval := actor.attack_interval()
				actor.update_elite(10)
				check(is_equal_approx(actor.attack_interval(), normal_interval * (1 - float(affix.effect_value) / 100)) and actor.data.windup == modified.windup, "Frenzy ramps attack frequency without shortening its windup")
			"explosive_death":
				Game.vitals().reset()
				player.position = Vector3(0, 0.1, 0)
				actor.data.loot = []
				actor.take_hit(9999, Vector3.ZERO)
				var health_before := Game.vitals().health
				actor.state_time = 0.7
				actor.update_elite(0.7)
				check(Game.vitals().health == health_before and actor.effect_visual != null, "Volatile death visibly telegraphs before exploding")
				actor.state_time = 0.8
				actor.update_elite(0.1)
				check(Game.vitals().health == health_before - float(affix.effect_value), "Volatile death blast damages a nearby player")
				actor.update_elite(1)
				check(Game.vitals().health == health_before - float(affix.effect_value), "Death blast fires only once")
		actor.free()
	check(all_multipliers, "All ten elite affixes apply all four stat multipliers")
	var target := DodgeTarget.new()
	main.add_child(target)
	Game.vitals().reset()
	target.invulnerable = true
	EliteAffixes.on_hit(target, {"effect": "irradiated", "effect_value": 3}, Vector3.ZERO)
	EliteAffixes.on_hit(target, {"effect": "burning", "effect_value": 4}, Vector3.ZERO)
	check(Game.vitals().radiation == 0 and not target.has_node("EliteBurn"), "I-frames prevent radiation and burn application")
	target.invulnerable = false
	EliteAffixes.on_hit(target, {"effect": "irradiated", "effect_value": 3}, Vector3.ZERO)
	check(Game.vitals().radiation == 3, "Irradiated hit adds radiation")
	EliteAffixes.on_hit(target, {"effect": "burning", "effect_value": 4}, Vector3.ZERO)
	EliteAffixes.on_hit(target, {"effect": "burning", "effect_value": 4}, Vector3.ZERO)
	check(target.get_child_count() == 1, "Repeated burns refresh one status instead of stacking")
	var burn := target.get_node("EliteBurn")
	var health_before := Game.vitals().health
	burn.set_physics_process(false)
	burn._physics_process(1)
	check(Game.vitals().health == health_before - 4, "Burn deals effect_value damage per one-second tick")
	target.invulnerable = true
	burn._physics_process(1)
	check(Game.vitals().health == health_before - 4, "Dodge i-frames also protect against burn ticks")
	target.invulnerable = false
	burn._physics_process(1)
	check(Game.vitals().health == health_before - 8 and burn.is_queued_for_deletion(), "Burn expires after three ticks")
	target.queue_free()
	Game.vitals().reset()
	await frames(2)

func moveset_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	player.get_node("PlayerCombat").set_physics_process(false)
	player.set_physics_process(false)
	player.position = Vector3(0, 0.1, 0)
	player.get_node("Model").rotation.y = 0
	Game.vitals().reset()
	var combat := TestCombat.new()
	combat.captured = true
	player.add_child(combat)
	combat.set_physics_process(false)
	Game.inventory().clear()
	Game.inventory().add("rusty_machete")
	Game.inventory().equip(0)
	var dummy := CombatDummy.new()
	dummy.add_to_group("enemy")
	main.add_child(dummy)
	dummy.position = Vector3(0, 0.1, -0.8)
	var spy := SoundSpy.new()
	var old_sfx := root.get_node_or_null("Sfx")
	if old_sfx:
		old_sfx.name = "SavedSfx"
	spy.name = "Sfx"
	root.add_child(spy)
	var contacts: Array[Dictionary] = []
	combat.hit_landed.connect(func(target: Node, point: Vector3, kind: String):
		contacts.append({"target": target, "point": point, "kind": kind}))
	var authored := PlayerCombat.moveset_for("rusty_machete")
	check(combat.begin_attack("light") and combat.impact_in == float(authored.light.windup) and is_equal_approx(combat.recovery, float(authored.light.windup) + float(authored.light.active) + float(authored.light.recover)), "Moveset windup/active/recover use authored seconds, independent of item attackSpeed")
	check(spy.events == [str(authored.swing)], "Swing sound comes from the moveset")
	combat._physics_process(float(authored.light.windup) - 0.001)
	check(dummy.health == 100, "Moveset attack cannot land before its windup")
	combat._physics_process(0.002)
	check(dummy.health == 100 - float(Game.inventory().equipped_item("weapon").stats.damage) and is_equal_approx(dummy.impacts[0].length(), float(authored.light.knockback)), "Moveset hit uses equipped damage and authored knockback")
	check(is_equal_approx(dummy.hit_pause, float(authored.light.hitstop)) and absi(combat.hitstop_until - Time.get_ticks_msec() - roundi(float(authored.light.hitstop) * 1000)) <= 5, "Moveset hitstop duration reaches victim and attacker")
	check(str(authored.hit_sound) in spy.events, "Hit sound comes from the moveset even on a construct")
	check(contacts.size() == 1 and contacts[0].target == dummy and contacts[0].kind == str(authored.hit_sound) and contacts[0].point.distance_to(dummy.global_position) < 1.0, "Hit signal supplies the victim, nearby world contact and authored sound kind")
	combat._release_hitstop()
	var after_hit := dummy.health
	combat._physics_process(0.02)
	check(dummy.health == after_hit and dummy.impacts.size() == 1 and contacts.size() == 1, "An active window cannot hit the same enemy twice")
	combat._physics_process(0.1)
	check(combat.active_kind.is_empty() and combat.recovery > 0 and not combat.begin_attack("light"), "Recovery blocks the next attack after the active window closes")
	combat._physics_process(1)
	combat.begin_attack("light")
	check(combat.combo_step == 2, "Consecutive attack advances the moveset combo")
	# Move into the arc only after the initial impact frame, while active remains.
	dummy.position = Vector3(0, 0.1, 0.8)
	combat._physics_process(float(authored.light.windup) + 0.001)
	check(dummy.health == after_hit, "Enemy behind the player misses the opening active frame")
	dummy.position.z = -0.8
	combat._physics_process(0.02)
	check(dummy.health < after_hit, "Enemy entering during the active window can be hit")
	combat._release_hitstop()
	combat.pending = ""
	combat.active_kind = ""
	combat.recovery = 0
	combat.begin_attack("heavy")
	check(combat.attack_move == authored.heavy and combat.combo_step == 3, "Heavy attack selects the full heavy profile and advances combo")
	combat.pending = ""
	combat.recovery = 0
	combat.begin_attack("light")
	check(combat.combo_step == 1, "Combo wraps at the authored count")
	# Geometry uses the total authored arc in degrees, and the planar reach in metres.
	var inside := deg_to_rad(float(authored.arc) * 0.5 - 2)
	var outside := deg_to_rad(float(authored.arc) * 0.5 + 2)
	combat.swing_hits.clear()
	dummy.position = Vector3(sin(outside), 0.1, -cos(outside)) * 0.8
	var health_before := dummy.health
	combat.land_attack("light")
	check(dummy.health == health_before, "Target outside half of the authored arc is excluded")
	dummy.position = Vector3(sin(inside) * 0.8, 0.1, -cos(inside) * 0.8)
	combat.land_attack("light")
	check(dummy.health < health_before, "Target inside the authored arc is included")
	combat._release_hitstop()
	combat.swing_hits.clear()
	dummy.position = Vector3(0, 0.1, -float(authored.reach) - 0.02)
	health_before = dummy.health
	combat.land_attack("light")
	check(dummy.health == health_before, "Moveset reach excludes distant targets")
	var fists := PlayerCombat.moveset_for("fists")
	check(PlayerCombat.moveset_for("unmapped_weapon") == fists, "Unknown weapon movesets fall back to the authored fists profile")
	var detached := PlayerCombat.moveset_for("rusty_machete")
	detached.light.windup = 999
	check(PlayerCombat.moveset_for("rusty_machete").light.windup == authored.light.windup, "Attack snapshots cannot mutate shared moveset data")
	combat.free()
	dummy.free()
	spy.free()
	if old_sfx:
		old_sfx.name = "Sfx"
	Game.inventory().clear()
	var actor := WastelandEnemy.new()
	actor.configure(Spawner.definitions()[0], "bark_test#0", player, nav)
	main.get_node("Enemies").add_child(actor)
	actor.set_physics_process(false)
	var heard: Array[String] = []
	actor.barked.connect(func(_enemy, line: String): heard.append(line))
	actor.bark("alert")
	check(heard.back() in WastelandEnemy.enemy_bark_data[actor.enemy_id].alert, "Enemy-specific alert barks override faction lines")
	var saved_id := actor.enemy_id
	actor.enemy_id = "unmapped_enemy"
	actor.bark("alert")
	check(heard.back() in WastelandEnemy.bark_data[actor.bark_set].alert, "Missing enemy bark set falls back to faction")
	actor.enemy_id = saved_id
	var saved_attack: Array = WastelandEnemy.enemy_bark_data[saved_id].attack
	WastelandEnemy.enemy_bark_data[saved_id].attack = []
	actor.bark("attack")
	check(heard.back() in WastelandEnemy.bark_data[actor.bark_set].attack, "Empty enemy event falls back independently to faction lines")
	WastelandEnemy.enemy_bark_data[saved_id].attack = saved_attack
	actor.transition("flee")
	check(heard.back() in WastelandEnemy.enemy_bark_data[saved_id].flee, "Flee transition uses the optional enemy flee bark")
	actor.position = Vector3(0, 0.1, -2)
	actor.transition("chase")
	actor.sense_clock = 0
	Game.vitals().health = 20
	actor._physics_process(0.01)
	check(actor.low_health_barked and heard.back() in WastelandEnemy.enemy_bark_data[saved_id].player_low_health, "Seeing a weak player triggers the optional low-health bark")
	var heard_count := heard.size()
	actor.sense_clock = 0
	actor._physics_process(0.01)
	check(heard.size() == heard_count, "Low-health bark does not repeat on every sight check")
	actor.free()
	Game.vitals().reset()
	await frames(2)

func find_entry(behaviour_name: String) -> Dictionary:
	for entry in Spawner.definitions():
		if entry is Dictionary and str(entry.get("behaviour", "")) == behaviour_name:
			return (entry as Dictionary).duplicate(true)
	return (Spawner.definitions()[0] as Dictionary).duplicate(true)

func test_actor(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, entry: Dictionary, uid: String) -> WastelandEnemy:
	var actor := WastelandEnemy.new()
	actor.configure(entry, uid, player, nav)
	main.get_node("Enemies").add_child(actor)
	actor.set_physics_process(false)
	return actor

func tick_actor(actor: WastelandEnemy, nav: EnemyNavigation, delta := 1.0 / 60.0) -> void:
	nav.path_queries = 0
	nav.sight_queries = 0
	actor._physics_process(delta)

func limbo_ai_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	player.set_physics_process(false)
	player.global_position = Vector3(0, 0.1, 0)
	Game.vitals().reset()
	var base := test_actor(main, player, nav, (Spawner.definitions()[0] as Dictionary).duplicate(true), "limbo_state#0")
	base.global_position = Vector3(0, 0.1, -7)
	var events: Array[String] = []
	base.state_changed.connect(func(_e, s): events.append(str(s)))
	base.transition("alert")
	check(base.hsm != null and base.hsm.update_mode == LimboHSM.MANUAL and base.state == "alert" and events == ["alert"], "Enemy uses LimboHSM MANUAL update and drives state/state_changed")
	var chase_node: Variant = base.state_nodes.get("chase")
	check(chase_node is BTState and (chase_node as BTState).behavior_tree != null, "Chase is a LimboAI BTState with a behaviour tree")
	base.transition("chase")
	check(base.state == "chase" and events == ["alert", "chase"], "transition() changes the HSM state and emits state_changed")
	base.can_see_player = true
	base.sense_clock = 999.0
	base.last_seen = 0.0
	tick_actor(base, nav)
	var bb: Blackboard = base.hsm.blackboard
	check(bb.get_var("target") == player and bb.has_var("last_seen_pos") and bb.has_var("path") and bb.has_var("timers"), "Blackboard holds target, last seen position, path and timers")
	base.free()

	var rusher := test_actor(main, player, nav, find_entry("rusher"), "limbo_rusher#0")
	rusher.global_position = Vector3(0, 0.1, -6)
	rusher.can_see_player = true
	rusher.sense_clock = 999.0
	rusher.last_seen = 0.0
	rusher.transition("chase")
	rusher.path_clock = 0.0
	tick_actor(rusher, nav)
	var rusher_approach := rusher.state == "chase" and rusher.moving and not rusher.path.is_empty() and rusher.path[-1].distance_to(player.global_position) < 3.0
	rusher.global_position = Vector3(0, 0.1, -1.0)
	rusher.velocity = Vector3.ZERO
	rusher.cooldown = 0.0
	rusher.can_see_player = true
	rusher.sense_clock = 999.0
	rusher.last_seen = 0.0
	rusher.transition("chase")
	tick_actor(rusher, nav)
	check(rusher_approach and rusher.state == "windup", "BT rusher: approaches the player and commits at attack range")
	rusher.free()

	var thrower := test_actor(main, player, nav, find_entry("thrower"), "limbo_thrower#0")
	thrower.global_position = Vector3(0, 0.1, -3)
	thrower.can_see_player = true
	thrower.sense_clock = 999.0
	thrower.last_seen = 0.0
	thrower.transition("chase")
	thrower.path_clock = 0.0
	tick_actor(thrower, nav)
	var retreat := thrower.state == "chase" and thrower.moving and not thrower.path.is_empty() and thrower.path[-1].z < -5.0
	thrower.global_position = Vector3(0, 0.1, -8)
	thrower.velocity = Vector3.ZERO
	thrower.cooldown = 0.0
	thrower.can_see_player = true
	thrower.sense_clock = 999.0
	thrower.last_seen = 0.0
	thrower.transition("chase")
	tick_actor(thrower, nav)
	var attack_band := thrower.state == "windup"
	thrower.global_position = Vector3(0, 0.1, -14)
	thrower.velocity = Vector3.ZERO
	thrower.cooldown = 0.0
	thrower.can_see_player = true
	thrower.sense_clock = 999.0
	thrower.last_seen = 0.0
	thrower.path_clock = 0.0
	thrower.transition("chase")
	tick_actor(thrower, nav)
	var far_approach := thrower.state == "chase" and thrower.moving and not thrower.path.is_empty()
	check(retreat and attack_band and far_approach, "BT thrower: backs off close, attacks in its band, approaches from afar")
	thrower.free()

	var pack_a := test_actor(main, player, nav, find_entry("pack"), "limbo_pack#0")
	var pack_b := test_actor(main, player, nav, find_entry("pack"), "limbo_pack#1")
	pack_a.pack_slot = 0
	pack_b.pack_slot = 1
	for actor in [pack_a, pack_b]:
		actor.global_position = Vector3(0, 0.1, -7)
		actor.can_see_player = true
		actor.sense_clock = 999.0
		actor.last_seen = 0.0
		actor.transition("chase")
		actor.path_clock = 0.0
		tick_actor(actor, nav)
	var pack_sides := pack_a.state == "chase" and pack_b.state == "chase" and pack_a.moving and pack_b.moving and not pack_a.path.is_empty() and not pack_b.path.is_empty() and signf(pack_a.path[-1].x) != signf(pack_b.path[-1].x) and absf(pack_a.path[-1].x) > 0.5 and absf(pack_b.path[-1].x) > 0.5
	check(pack_sides, "BT pack: members circle to opposite sides of the player")
	pack_a.free()
	pack_b.free()

	var flanker := test_actor(main, player, nav, find_entry("flanker"), "limbo_flanker#0")
	flanker.global_position = Vector3(0, 0.1, -8)
	flanker.can_see_player = true
	flanker.sense_clock = 999.0
	flanker.last_seen = 0.0
	flanker.transition("chase")
	flanker.path_clock = 0.0
	tick_actor(flanker, nav)
	var flanks := flanker.state == "chase" and flanker.moving and not flanker.path.is_empty() and absf(flanker.path[-1].x) > 0.5
	flanker.global_position = Vector3(0, 0.1, -1.5)
	flanker.velocity = Vector3.ZERO
	flanker.cooldown = 0.0
	flanker.can_see_player = true
	flanker.sense_clock = 999.0
	flanker.last_seen = 0.0
	flanker.transition("chase")
	tick_actor(flanker, nav)
	check(flanks and flanker.state == "windup", "BT flanker: circles to a side and attacks in range")
	flanker.free()

	var brute := test_actor(main, player, nav, find_entry("brute"), "limbo_brute#0")
	brute.global_position = Vector3(0, 0.1, -8)
	brute.can_see_player = true
	brute.sense_clock = 999.0
	brute.last_seen = 0.0
	brute.transition("chase")
	brute.path_clock = 0.0
	tick_actor(brute, nav)
	var straight := brute.state == "chase" and brute.moving and not brute.path.is_empty() and brute.path[-1].distance_to(player.global_position) < 3.0 and absf(brute.path[-1].x) < 0.8
	brute.global_position = Vector3(0, 0.1, -1.5)
	brute.velocity = Vector3.ZERO
	brute.cooldown = 0.0
	brute.can_see_player = true
	brute.sense_clock = 999.0
	brute.last_seen = 0.0
	brute.transition("chase")
	tick_actor(brute, nav)
	check(straight and brute.state == "windup", "BT brute: walks straight in and attacks in range")
	brute.free()

	var ambusher := test_actor(main, player, nav, find_entry("ambusher"), "limbo_ambusher#0")
	ambusher.global_position = Vector3(0, 0.1, -8)
	ambusher.can_see_player = true
	ambusher.sense_clock = 999.0
	ambusher.last_seen = 0.0
	ambusher.transition("chase")
	ambusher.path_clock = 0.0
	tick_actor(ambusher, nav)
	var ambush_approach := ambusher.state == "chase" and ambusher.moving and not ambusher.path.is_empty() and ambusher.path[-1].distance_to(player.global_position) < 3.0 and absf(ambusher.path[-1].x) < 0.8
	ambusher.global_position = Vector3(0, 0.1, -1.0)
	ambusher.velocity = Vector3.ZERO
	ambusher.cooldown = 0.0
	ambusher.can_see_player = true
	ambusher.sense_clock = 999.0
	ambusher.last_seen = 0.0
	ambusher.transition("chase")
	tick_actor(ambusher, nav)
	check(ambush_approach and ambusher.state == "windup", "BT ambusher: closes in and attacks in range")
	ambusher.free()

	var scared := test_actor(main, player, nav, find_entry("pack"), "limbo_flee#0")
	scared.global_position = Vector3(0, 0.1, -7)
	scared.health = scared.max_health * 0.1
	scared.can_see_player = true
	scared.sense_clock = 999.0
	scared.last_seen = 0.0
	scared.transition("chase")
	tick_actor(scared, nav)
	check(scared.state == "flee" and scared.moving, "BT flee branch: hurt beasts break off")
	scared.free()
	Game.vitals().reset()

func extension_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	player.global_position = Vector3(0, 0.1, 0)
	Game.vitals().reset()
	var hook := HookEnemy.new()
	hook.configure((Spawner.definitions()[0] as Dictionary).duplicate(true), "hook#0", player, nav)
	main.get_node("Enemies").add_child(hook)
	hook.set_physics_process(false)
	hook.global_position = Vector3(0, 0.1, -1.0)
	hook.transition("windup")
	var duration := maxf(float(hook.data.windup), 0.1)
	var windup_ok: bool = hook.windups.size() == 1 and hook.windups[0][0] == "heavy" and is_equal_approx(float(hook.windups[0][1]), duration)
	hook.state_time = duration
	tick_actor(hook, nav)
	check(windup_ok and hook.strikes == ["heavy"] and hook.state == "attack", "on_windup/choose_attack/on_strike hooks drive the windup and blow")
	hook.free()

	var weak_def := (Spawner.definitions()[0] as Dictionary).duplicate(true)
	weak_def.erase("attacks")
	weak_def.erase("weak_point")
	var weak_actor := test_actor(main, player, nav, weak_def, "weak#0")
	weak_actor.global_position = Vector3(5, 0.5, 5)
	var weak := weak_actor.model.find_child("weak_point", true, false) as Node3D
	if weak == null:
		weak = Node3D.new()
		weak.name = "weak_point"
		weak_actor.model.add_child(weak)
	weak.visible = true
	weak.global_position = weak_actor.global_position + Vector3.UP * 1.0
	weak_actor.data.weak_point = {"multiplier": 2.5}
	var near: float = weak_actor.weak_point_multiplier(weak.global_position)
	var far: float = weak_actor.weak_point_multiplier(weak.global_position + Vector3(2, 0, 0))
	weak.visible = false
	var hidden: float = weak_actor.weak_point_multiplier(weak.global_position)
	weak.visible = true
	weak_actor.data.weak_point = {"multiplier": 2.5, "exposed": false}
	var closed: float = weak_actor.weak_point_multiplier(weak.global_position)
	weak_actor.data.weak_point = {"multiplier": 2.5}
	var health_before := weak_actor.health
	weak_actor.take_hit(10.0, Vector3.ZERO, Vector3.ZERO, weak.global_position)
	var defaults_ok := weak_actor.attack_names() == ["attack"] and weak_actor.choose_attack(3.0) == "attack"
	check(near == 2.5 and far == 1.0 and hidden == 1.0 and closed == 1.0 and is_equal_approx(health_before - weak_actor.health, 25.0), "weak_point_multiplier scales damage within 0.45 m when exposed")
	check(defaults_ok, "Default attack_names/choose_attack expose the basic attack")
	weak_actor.free()

	TestDeathFx.calls.clear()
	var fx_actor := test_actor(main, player, nav, (Spawner.definitions()[0] as Dictionary).duplicate(true), "fx#0")
	fx_actor.global_position = Vector3(6, 0.5, 6)
	fx_actor.data.loot = []
	fx_actor.data.death_fx = "TestDeathFx"
	fx_actor.take_hit(9999.0, Vector3.ZERO)
	var fx_called: bool = TestDeathFx.calls.has(fx_actor)
	fx_actor.free()
	TestDeathFx.calls.clear()
	fx_actor = null
	check(fx_called, "on_death_fx calls <class>.death when data.death_fx names an existing class")

func spawner_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	var base: Dictionary = (Spawner.definitions()[0] as Dictionary).duplicate(true)
	var temp_root := "user://enemy_tests_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	var temp_root_abs := ProjectSettings.globalize_path(temp_root)
	var types_dir := temp_root.path_join("enemy_types")
	var types_dir_abs := ProjectSettings.globalize_path(types_dir)
	DirAccess.make_dir_recursive_absolute(types_dir_abs)
	var probe_path := types_dir.path_join("_test_probe.json")
	var probe_file := FileAccess.open(probe_path, FileAccess.WRITE)
	if probe_file:
		var probe := base.duplicate(true)
		probe.id = "probe_type"
		probe.name = "Probe Type"
		probe.spawn = {"where": ["open"], "groups": 0}
		probe_file.store_string(JSON.stringify(probe))
		probe_file.close()
	Spawner.set_data_paths(Spawner.ENCOUNTERS_DATA, types_dir)
	var loaded := Spawner.definitions()
	var probe_count := loaded.filter(func(e): return str(e.get("id", "")) == "probe_type").size()
	check(probe_count == 1, "Spawner.definitions loads data/enemy_types/*.json after enemies.json")
	var override_path := types_dir.path_join("zz_test_override.json")
	var override_file := FileAccess.open(override_path, FileAccess.WRITE)
	if override_file:
		var override_entry := base.duplicate(true)
		override_entry.id = "rust_hound"
		override_entry.name = "Override Hound"
		override_entry.spawn = {"where": ["open"], "groups": 0}
		override_file.store_string(JSON.stringify(override_entry))
		override_file.close()
	var overridden := Spawner.definitions()
	var hound_entries := overridden.filter(func(e): return str(e.get("id", "")) == "rust_hound")
	var bell_count := overridden.filter(func(e): return str(e.get("id", "")) == "bell_warden").size()
	check(hound_entries.size() == 1 and str((hound_entries[0] as Dictionary).get("name", "")) == "Override Hound" and bell_count == 1, "enemy_types json with the same id overrides the enemies.json entry without duplicates")
	Spawner.reset_data_paths()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(probe_path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(override_path))
	DirAccess.remove_absolute(types_dir_abs)

	var at := Vector3(2.0, 0.4, 3.0)
	var made := Spawner.make_enemy(base, "make_test#0", at, main)
	var made_ok := made != null and made.get_parent() == main.get_node("Enemies") and made.is_in_group("enemy") and made.global_position.distance_to(at) < 0.001 and made.home.distance_to(at) < 0.001 and made.has_signal("died")
	check(made_ok, "make_enemy places the enemy under Enemies and returns it")
	if made:
		made.free()

	var st := Game.state()
	var killed_list: Variant = st.get("killed") if st else null
	var saved_killed: Array = []
	if killed_list is Array:
		saved_killed = (killed_list as Array).duplicate()
		(killed_list as Array).append("make_test#1")
	var blocked := Spawner.make_enemy(base, "make_test#1", at, main)
	if killed_list is Array:
		(killed_list as Array).clear()
		(killed_list as Array).append_array(saved_killed)
	check(blocked == null, "make_enemy honours Game.state().killed")

	var dummy_def: Dictionary = base.duplicate(true)
	dummy_def.id = "test_dummy"
	var dummy := Spawner.make_enemy(dummy_def, "dummy#0", at, main)
	check(dummy != null and dummy.has_method("dummy_marker") and dummy.get_script().resource_path.ends_with("types/test_dummy.gd"), "Spawner picks scripts/enemies/types/<id>.gd when present")
	if dummy:
		dummy.free()

	var boss := Spawner.spawn_boss(main, "rust_hound", Vector3(4.0, 0.5, 4.0))
	check(boss != null and boss is WastelandEnemy and boss.get_parent() == main.get_node("Enemies") and boss.has_signal("died") and boss.global_position.distance_to(Vector3(4.0, 0.5, 4.0)) < 0.001, "spawn_boss builds that enemy under Enemies and returns it")
	if boss:
		boss.free()
	check(Spawner.spawn_boss(main, "no_such_boss", Vector3.ZERO) == null, "spawn_boss returns null for an unknown id")
	var bell := Spawner.spawn_boss(main, "bell_warden", Vector3(6.0, 0.5, 6.0))
	check(bell != null and bell is WastelandEnemy and bell.enemy_id == "bell_warden" and bell.faction == "construct" and bell.has_signal("died") and bell.health == 900.0, "spawn_boss builds bell_warden with its data (placeholder model)")
	if bell:
		bell.on_death_fx()
		var death_vfx := main.get_node("Enemies").get_node_or_null("BellWardenDeath")
		check(death_vfx != null, "on_death_fx calls a 2-arg Fx.death(parent, Transform3D)")
		if death_vfx:
			death_vfx.free()
		bell.free()

	var enc_path := temp_root.path_join("encounters.json")
	var enc := FileAccess.open(enc_path, FileAccess.WRITE)
	if enc:
		enc.store_string(JSON.stringify({"replace_random_spawns": true}))
		enc.close()
	Spawner.set_data_paths(enc_path, Spawner.ENEMY_TYPES_DIR)
	var flags_ok := Spawner.encounters_replace_random_spawns()
	var alt := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(alt)
	current_scene = alt
	await frames(4)
	var encounter_ids := {}
	var real_encounters: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/encounters.json")) if FileAccess.file_exists("res://data/encounters.json") else null
	if real_encounters is Dictionary:
		for entry in (real_encounters as Dictionary).get("encounters", []):
			if entry is Dictionary:
				encounter_ids[str((entry as Dictionary).get("id", ""))] = true
	var alt_enemies := alt.get_node_or_null("Enemies")
	var alt_had := alt_enemies != null
	var alt_count := 0
	var alt_random_packs := 0
	var planned_total := 0
	for entry in Spawner.planned_spawn_entries():
		if entry is Dictionary:
			planned_total += maxi(1, int(entry.get("count", 1)))
	if alt_had:
		for child in alt_enemies.get_children():
			if child.is_in_group("enemy"):
				var uid := str(child.get("spawn_uid"))
				if encounter_ids.has(uid.get_slice("#", 0)):
					continue
				alt_count += 1
				if not uid.begins_with("planned_") and not uid.begins_with("quest_"):
					alt_random_packs += 1
	alt.queue_free()
	await frames(2)
	current_scene = main
	Spawner.reset_data_paths()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(enc_path))
	DirAccess.remove_absolute(temp_root_abs)
	check(flags_ok and alt_had and alt_random_packs == 0 and alt_count <= planned_total, "encounters.json replace_random_spawns skips the random spawn loop (planned spawns only: %d of %d, %d random packs)" % [alt_count, planned_total, alt_random_packs])

	var custom: Dictionary = base.duplicate(true)
	custom.id = "custom_body_test"
	custom.body = (custom.body as Dictionary).duplicate(true)
	custom.body.build = "unknown_build"
	custom.body.height = 1.5
	custom.body.radius = 0.4
	var custom_actor := Spawner.make_enemy(custom, "custom_body#0", Vector3(8.0, 0.5, 8.0), main)
	var capsule: CapsuleShape3D
	if custom_actor:
		for child in custom_actor.get_children():
			if child is CollisionShape3D:
				capsule = (child as CollisionShape3D).shape as CapsuleShape3D
	var custom_ok := custom_actor != null and is_equal_approx(custom_actor.model.scale.y, 1.0) and capsule != null and is_equal_approx(capsule.radius, 0.4) and is_equal_approx(capsule.height, 1.5)
	check(custom_ok, "Unknown builds use data.body.height as base height and optional body.radius")
	if custom_actor:
		custom_actor.free()
	await frames(1)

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

func calm_opening_tests(main: Node3D) -> void:
	var under30 := 0
	var under45 := 0
	var total := 0
	var elite_under45 := 0
	var nearest_elite := 999.0
	var alive_by_id := {}
	var king_min := 9999.0
	for n in get_nodes_in_group("enemy"):
		var e := n as Node3D
		if e == null or e.is_queued_for_deletion() or not main.is_ancestor_of(e):
			continue
		if not bool(e.get("visible")) or e.process_mode == Node.PROCESS_MODE_DISABLED:
			continue
		var hp: Variant = e.get("health")
		if hp != null and float(hp) <= 0.0:
			continue
		if str(e.get("state")) == "dead":
			continue
		total += 1
		var d := Vector2(e.global_position.x, e.global_position.z).length()
		if d < 30.0:
			under30 += 1
		if d < 45.0:
			under45 += 1
		var elite: Variant = e.get("elite")
		var is_elite := elite is Dictionary and not (elite as Dictionary).is_empty()
		if is_elite:
			nearest_elite = minf(nearest_elite, d)
			if d < 45.0:
				elite_under45 += 1
		var eid := str(e.get("enemy_id"))
		alive_by_id[eid] = int(alive_by_id.get(eid, 0)) + 1
		if eid in ["mistsea_ray", "hollow_antler_king"]:
			king_min = minf(king_min, d)
	print("Calm opening counts: <30 m %d, <45 m %d, total %d, nearest elite %.1f m" % [under30, under45, total, nearest_elite])
	check(under30 == 0, "Calm opening: no hostile within 30 m of the start (%d)" % under30)
	check(under45 <= 8, "Calm opening: at most 8 hostiles within 45 m of the start (%d)" % under45)
	check(total <= 34, "Calm opening: total alive hostiles <= 34 hard cap (%d)" % total)
	check(elite_under45 == 0, "Calm opening: no elite within 45 m of the start (nearest elite %.1f m)" % nearest_elite)
	var enc := main.get_node_or_null("Encounters") as Encounters
	var patrol_min := 9999.0
	var patrol_ok := enc != null
	if enc:
		for rec_id in enc.records:
			var rec: Dictionary = enc.records[rec_id]
			if str(rec.get("kind", "")) != "patrol":
				continue
			var route: Array = rec.get("route", [])
			for i in route.size():
				var a := Vector2((route[i] as Vector3).x, (route[i] as Vector3).z)
				patrol_min = minf(patrol_min, a.length())
				if a.length() < 30.0:
					patrol_ok = false
				if i + 1 < route.size():
					var b := Vector2((route[i + 1] as Vector3).x, (route[i + 1] as Vector3).z)
					for k in 21:
						var p := a.lerp(b, float(k) / 20.0)
						patrol_min = minf(patrol_min, p.length())
						if p.length() < 30.0:
							patrol_ok = false
	check(patrol_ok and patrol_min >= 30.0, "Calm opening: patrol routes stay >=30 m from the start along whole route (closest %.1f m)" % patrol_min)
	var cfg: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/enemy_spawns.json"))
	var rules: Dictionary = cfg.get("rules", {}) if cfg is Dictionary else {}
	check(cfg is Dictionary and int((cfg as Dictionary).get("version", 0)) == 1 and rules.has("min_start_distance") and rules.has("min_spacing") and rules.has("max_alive") and rules.has("per_species"), "enemy_spawns.json carries planned spawn rules in data (distances, spacing, cap, per-species)")
	var bestiary: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/bestiary.json"))
	var missing_bestiary: Array[String] = []
	var species_count := 0
	if bestiary is Array:
		for entry in bestiary:
			if not entry is Dictionary:
				continue
			var id := str(entry.get("id", ""))
			if id == "" or id == "bell_warden":
				continue
			species_count += 1
			if int(alive_by_id.get(id, 0)) < 1:
				missing_bestiary.append(id)
	check(missing_bestiary.is_empty() and species_count >= 12, "Every bestiary species except bell_warden is present at load (%d species)%s" % [species_count, (" missing " + str(missing_bestiary)) if not missing_bestiary.is_empty() else ""])
	check(int(alive_by_id.get("mistsea_ray", 0)) == 1 and int(alive_by_id.get("hollow_antler_king", 0)) == 1 and king_min >= 45.0, "Both beast kings are present once each, far out (%s, nearest %.1f m)" % [str(int(alive_by_id.get("mistsea_ray", 0))) + " ray / " + str(int(alive_by_id.get("hollow_antler_king", 0))) + " antler", king_min])
	check(not alive_by_id.has("bell_warden"), "bell_warden stays story-spawned (not present at load)")

func _enemy_before_ids(main: Node3D) -> Dictionary:
	var out := {}
	for n in get_nodes_in_group("enemy"):
		if n is Node3D and main.is_ancestor_of(n):
			out[str(n.get("spawn_uid"))] = true
	return out

func _enemy_new_nodes(main: Node3D, before: Dictionary) -> Array:
	var out: Array = []
	for n in get_nodes_in_group("enemy"):
		if n is Node3D and main.is_ancestor_of(n) and not before.has(str(n.get("spawn_uid"))):
			out.append(n)
	return out

func _alive_targets(main: Node3D, target: String) -> int:
	var count := 0
	for node in get_nodes_in_group("enemy"):
		var e := node as Node3D
		if e == null or not main.is_ancestor_of(e) or e.is_queued_for_deletion():
			continue
		if str(e.get("enemy_id")) != target:
			continue
		if not bool(e.get("visible")) or e.process_mode == Node.PROCESS_MODE_DISABLED:
			continue
		var hp: Variant = e.get("health")
		if hp != null and float(hp) <= 0.0:
			continue
		if str(e.get("state")) == "dead":
			continue
		count += 1
	return count

func quest_spawn_tests(main: Node3D) -> void:
	var spawner := main.get_node_or_null("Enemies/QuestSpawner")
	check(spawner != null and spawner.has_method("top_up"), "World/Enemies has a QuestSpawner node that tops up active kill quests")
	var gs := Game.state()
	var qs: Variant = gs.get("quests") if gs else null
	check(qs != null and gs != null, "Quest log and GameState are present")
	if spawner == null or qs == null or gs == null:
		return
	var quests: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/quests.json"))
	var active: Dictionary = qs.get("active")
	var defs: Dictionary = qs.get("defs")
	var saved_active: Dictionary = active.duplicate(true)
	var saved_done: Array = (qs.get("done") as Array).duplicate()
	var saved_killed: Array = (gs.get("killed") as Array).duplicate()
	var problems: Array[String] = []
	var checked := 0
	active.clear()
	var probe_def := {"id": "q_topup_probe", "steps": [{"type": "kill", "target": "cinder_ghoul", "count": 2}], "reward": {"caps": 0, "items": []}}
	defs["q_topup_probe"] = probe_def
	active["q_topup_probe"] = {"step": 0, "progress": 0}
	var killed_probe := "quest_cinder_ghoul#0"
	(gs.get("killed") as Array).append(killed_probe)
	var probe_before := _enemy_before_ids(main)
	var probe_spawned_count := int(spawner.call("top_up"))
	var probe_spawned := _enemy_new_nodes(main, probe_before)
	var probe_ok := probe_spawned_count >= 3 and probe_spawned.size() >= 3
	for e in probe_spawned:
		if str(e.get("spawn_uid")) == killed_probe:
			probe_ok = false
	check(probe_ok, "Quest top-up spawns remaining+1 targets and skips Game.state().killed (%d spawned for cinder_ghoul x2)" % probe_spawned.size())
	for e in probe_spawned:
		if is_instance_valid(e):
			e.queue_free()
	active.erase("q_topup_probe")
	defs.erase("q_topup_probe")
	await frames(2)
	var bell_steps := 0
	if quests is Array:
		for quest in quests:
			if not quest is Dictionary:
				continue
			var qid := str(quest.get("id", ""))
			var steps: Array = quest.get("steps", [])
			for step_index in steps.size():
				var step: Dictionary = steps[step_index]
				if str(step.get("type", "")) != "kill":
					continue
				var target := str(step.get("target", ""))
				var count := int(step.get("count", 0))
				if target == "bell_warden":
					bell_steps += 1
					continue
				active.clear()
				active[qid] = {"step": step_index, "progress": 0}
				var before_ids := _enemy_before_ids(main)
				spawner.call("top_up")
				var fresh := _enemy_new_nodes(main, before_ids)
				var alive := _alive_targets(main, target)
				checked += 1
				if alive < count + 1:
					problems.append("%s step %d %s alive %d < %d" % [qid, step_index, target, alive, count + 1])
				for e in fresh:
					var uid := str(e.get("spawn_uid"))
					if uid in (gs.get("killed") as Array):
						problems.append("spawned killed uid " + uid)
					if not uid.begins_with("quest_"):
						problems.append("unexpected uid " + uid)
				for e in fresh:
					if is_instance_valid(e):
						e.queue_free()
				await frames(2)
	check(bell_steps >= 1, "bell_warden kill step stays story-spawned (spawn_boss), not topped up")
	check(problems.is_empty() and checked >= 8, "Quest top-up supplies remaining+1 live targets for every kill quest step (%d steps checked)%s" % [checked, (" " + str(problems.slice(0, 5))) if not problems.is_empty() else ""])
	var uids := {}
	var dup := ""
	for n in get_nodes_in_group("enemy"):
		var uid := str(n.get("spawn_uid"))
		if uid == "":
			continue
		if uids.has(uid):
			dup = uid
		uids[uid] = true
	check(dup == "", "Every enemy spawn_uid is unique (%d uids)%s" % [uids.size(), (" duplicate " + dup) if dup != "" else ""])
	var connected := gs.is_connected("quest_updated", Callable(spawner, "_on_state_changed")) and gs.is_connected("quest_started", Callable(spawner, "_on_state_changed")) and gs.is_connected("loaded", Callable(spawner, "_on_state_changed"))
	check(connected, "QuestSpawner listens to quest and load signals (immediate top-up, works after loading a save)")
	active.clear()
	qs.set("active", saved_active)
	qs.set("done", saved_done)
	(gs.get("killed") as Array).clear()
	(gs.get("killed") as Array).append_array(saved_killed)

func roster_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	var type_ids := {}
	for entry in type_definitions():
		type_ids[str(entry.get("id", ""))] = true
	var defs := Spawner.definitions()
	var random_ok := true
	var random_ids := []
	for entry in defs:
		var groups := int((entry.get("spawn", {}) as Dictionary).get("groups", 0))
		if groups > 0:
			var id := str(entry.get("id", ""))
			random_ids.append(id)
			random_ok = random_ok and type_ids.has(id)
	check(random_ok and random_ids.size() >= 8, "Every random-spawn definition comes from data/enemy_types (%d roster ids)" % random_ids.size())
	var required := {}
	var quests: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/quests.json"))
	if quests is Array:
		for quest in quests:
			if quest is Dictionary:
				for step in quest.get("steps", []):
					if step is Dictionary and str(step.get("type", "")) == "kill":
						required[str(step.get("target", ""))] = true
	var encounters: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/encounters.json"))
	if encounters is Dictionary:
		for encounter in encounters.get("encounters", []):
			if encounter is Dictionary:
				for member in encounter.get("members", []):
					if member is Dictionary:
						required[str(member.get("enemy", ""))] = true
	var def_ids := {}
	for entry in defs:
		def_ids[str(entry.get("id", ""))] = true
	var missing: Array[String] = []
	for id in required:
		if not def_ids.has(id):
			missing.append(str(id))
	check(missing.is_empty(), "Quest/encounter enemy ids still exist in Spawner.definitions (%d referenced)" % required.size())
	var arrays_clear := true
	for array_pos in Spawner.spirit_array_positions():
		if Spawner.valid_location(array_pos, main.ruin_rects, Vector2.ZERO) and array_pos.distance_to(Vector2.ZERO) >= 40.0:
			arrays_clear = false
		if Spawner.valid_location(array_pos + Vector2(1, 1), main.ruin_rects, Vector2.ZERO) and array_pos.distance_to(Vector2.ZERO) >= 40.0:
			arrays_clear = false
	check(arrays_clear, "Random spawns keep clear of spirit arrays")
	var kings_ok := true
	for king_id in ["mistsea_ray", "hollow_antler_king"]:
		var king_def: Dictionary = {}
		var found_king := false
		for entry in type_definitions():
			if str(entry.get("id", "")) == king_id:
				king_def = entry
				found_king = true
		kings_ok = kings_ok and found_king and int((king_def.get("spawn", {}) as Dictionary).get("groups", 0)) <= 1
		for attack in king_def.get("attacks", []):
			var cfg: Dictionary = preload("res://scripts/enemies/attack_shapes.gd").config(king_id, str((attack as Dictionary).get("name", "")), attack, str((king_def.body as Dictionary).get("build", "")))
			kings_ok = kings_ok and not str(cfg.get("shape", "")).is_empty()
	check(kings_ok, "Both beast kings exist, spawn at most once, and every attack has an attack_shapes entry")
	var elder := type_def("stormknot_elder")
	var elder_groups := int((elder.get("spawn", {}) as Dictionary).get("groups", 0)) if not elder.is_empty() else 99
	check(not elder.is_empty() and int(elder.get("tier", 0)) == 4 and elder_groups <= 1, "Stormknot Elder is tier 4 with at most one random group (%d)" % elder_groups)
	var name_map_data: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/name_map.json"))
	var mapped: Dictionary = name_map_data.get("enemies", {}) if name_map_data is Dictionary else {}
	var names_ok := true
	for entry in defs:
		var mapped_entry: Variant = mapped.get(str(entry.get("id", "")), {})
		if not (mapped_entry is Dictionary and mapped_entry.has("name")):
			names_ok = false
	var legacy := test_actor(main, player, nav, (Spawner.definitions()[0] as Dictionary).duplicate(true), "name_map_test#0")
	var expected_legacy := str((mapped.get(legacy.enemy_id, {}) as Dictionary).get("name", ""))
	names_ok = names_ok and legacy.display_name == expected_legacy and expected_legacy != ""
	legacy.free()
	check(names_ok, "Enemy display names come from data/name_map.json")
	var abacus := spawn_typed_actor(main, player, nav, type_def("abacus_adept"), "abacus_rig#0")
	abacus.global_position = terrain_point(main, 0, 0)
	var rig_keys := ["torso", "head", "arm_l", "arm_r", "thigh_l", "thigh_r", "shin_l", "shin_r"]
	var parts_ok := true
	var before := {}
	for key in rig_keys:
		parts_ok = parts_ok and abacus.parts.has(key)
		if abacus.parts.has(key):
			before[key] = (abacus.parts[key] as Node3D).transform
	abacus.animate(0.016, 2.0)
	var moved := false
	for key in before:
		if (abacus.parts[key] as Node3D).transform != before[key]:
			moved = true
	check(parts_ok and moved, "Abacus Adept humanoid rig finds and animates its articulated parts")
	abacus.free()
	Game.vitals().reset()

func beast_tests(main: Node3D, player: CharacterBody3D, _nav: EnemyNavigation) -> void:
	var types := type_definitions()
	check(types.size() >= 4, "data/enemy_types supplies the new beast definitions (%d)" % types.size())
	var all_ok := true
	var rig_ok := true
	var terrain := main.get_node("Terrain") as Terrain3D
	for index in types.size():
		var entry: Dictionary = types[index]
		var id := str(entry.get("id", ""))
		var at := Vector3(-8.0 + index * 2.5, 0, -12.0)
		at.y = terrain.data.get_height(at) + 0.05
		var actor := Spawner.make_enemy(entry, "beast_test_%s#0" % id, at, main)
		all_ok = all_ok and actor != null
		if actor == null:
			continue
		actor.set_physics_process(false)
		var model := actor.model
		var neck := model.find_child("neck", true, false)
		var tail := model.find_child("tail", true, false)
		var weak := model.find_child("weak_point", true, false)
		for wing_name in ["arm_l", "arm_r"]:
			var wing := model.find_child(wing_name, true, false)
			if wing:
				rig_ok = rig_ok and actor.parts.get(wing_name) == wing and wing.get_parent() == actor.parts.get("torso")
		if neck:
			rig_ok = rig_ok and actor.parts.get("neck") == neck and neck.get_parent() == actor.parts.get("torso")
			var head := model.find_child("head", true, false)
			if head:
				rig_ok = rig_ok and head.get_parent() == neck
		if tail:
			rig_ok = rig_ok and actor.parts.get("tail") == tail and tail.get_parent() == actor.parts.get("torso")
		if weak:
			var weak_parent: Node = weak.get_parent()
			rig_ok = rig_ok and actor.parts.get("weak_point") == weak and (weak_parent == actor.parts.get("torso") or weak_parent == actor.parts.get("neck"))
		actor.animate(0.016, 0.0)
		actor.transition("chase")
		actor.animate(0.016, 2.0)
		all_ok = all_ok and is_finite(actor.model.rotation.y) and is_finite(actor.model.position.y)
		actor.free()
	check(all_ok, "Every enemy type spawns and animates without rig errors")
	check(rig_ok, "Neck, tail and weak_point parts stay attached under the rig")
	player.global_position = Vector3(0, 0.1, 0)

func type_def(id: String) -> Dictionary:
	for entry in type_definitions():
		if str(entry.get("id", "")) == id:
			return (entry as Dictionary).duplicate(true)
	return {}

func spawn_typed_actor(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, entry: Dictionary, uid: String) -> WastelandEnemy:
	var script := Spawner.enemy_script(str(entry.get("id", "")))
	var actor := script.new() as WastelandEnemy
	actor.configure(entry.duplicate(true), uid, player, nav)
	main.get_node("Enemies").add_child(actor)
	actor.set_physics_process(false)
	actor.can_see_player = true
	actor.sense_clock = 999.0
	actor.last_seen = 0.0
	actor.cooldown = 0.0
	return actor

func terrain_point(main: Node3D, x: float, z: float) -> Vector3:
	var terrain := main.get_node("Terrain") as Terrain3D
	var at := Vector3(x, 0, z)
	at.y = terrain.data.get_height(at) + 0.05
	return at

func run_attack(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, def: Dictionary, uid: String, attack_name: String, enemy_at: Vector2, player_at: Vector2, options := {}) -> Dictionary:
	player.set_physics_process(false)
	player.invulnerable = false
	Game.vitals().reset()
	var actor := spawn_typed_actor(main, player, nav, def, uid)
	actor.global_position = terrain_point(main, enemy_at.x, enemy_at.y)
	player.global_position = terrain_point(main, player_at.x, player_at.y)
	if bool(options.get("jump", false)):
		player.global_position.y += 0.5
	if bool(options.get("invulnerable", false)):
		player.invulnerable = true
	var before := Game.vitals().health
	var started := actor.begin_attack(attack_name)
	var windup := actor.windup_duration()
	var active := actor.active_duration()
	var ticks := int(ceil((windup + active + 0.12) * 60.0))
	var moved := false
	var move_to: Variant = options.get("move_to", null)
	var move_at := float(options.get("move_at", 0.5))
	for tick in ticks:
		if not moved and move_to is Vector2 and actor.state == "windup" and actor.state_time >= windup * move_at:
			var target: Vector2 = move_to
			player.global_position = terrain_point(main, target.x, target.y)
			moved = true
		nav.path_queries = 0
		nav.sight_queries = 0
		actor._physics_process(1.0 / 60.0)
	var result := {
		"started": started,
		"hit": Game.vitals().health < before,
		"telegraph": actor.active_telegraph != null and is_instance_valid(actor.active_telegraph),
		"weak_glow": actor.last_weak_glow_exposed,
		"exposed": actor.weak_point_exposed,
		"resolved": actor.attack_resolved,
		"actor_pos": actor.global_position,
		"player_pos": player.global_position,
		"player_state": str(player.get("state")),
		"player_inv": bool(player.get("invulnerable")),
		"player_col": str(player.get_node_or_null("CollisionShape3D").disabled) if player.get_node_or_null("CollisionShape3D") else "none",
		"dead": Game.vitals().dead,
	}
	actor.free()
	player.invulnerable = false
	Game.vitals().reset()
	return result

func attack_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	var pangolin := type_def("pangolin")
	var bell := type_def("bell_warden")
	var heron := type_def("heron")
	var slagtusk := type_def("slagtusk")
	var cairnback := type_def("cairnback_mimic")
	var sleeve := type_def("sleeve_silk_weaver")
	check(not pangolin.is_empty() and not bell.is_empty() and not heron.is_empty() and not slagtusk.is_empty() and not cairnback.is_empty() and not sleeve.is_empty(), "All enemy type attack definitions load")
	var all_names_ok := true
	for def in type_definitions():
		if str(def.get("id", "")) == "bell_warden":
			continue
		var actor := spawn_typed_actor(main, player, nav, def, "attack_names_%s#0" % str(def.id))
		var expected: Array[String] = []
		for attack in def.get("attacks", []):
			expected.append(str((attack as Dictionary).get("name", "")))
		all_names_ok = all_names_ok and expected.size() >= 1 and actor.attack_names() == expected and not actor.attack_data(expected[0]).is_empty()
		all_names_ok = all_names_ok and actor.begin_attack("not_an_attack") == false
		actor.free()
	check(all_names_ok, "Every enemy type exposes its JSON attacks and rejects unknown attack names")
	var heron_actor := spawn_typed_actor(main, player, nav, heron, "choose_heron#0")
	heron_actor.attack_cursor = 0
	check(heron_actor.choose_attack(8.0) == "spit" and heron_actor.choose_attack(9.5) == "spit", "choose_attack is range-based (long range picks the ranged attack)")
	heron_actor.free()

	# ARC: sweep hits in front, misses behind; dodge i-frames protect; telegraph appears.
	var arc_hit := run_attack(main, player, nav, pangolin, "shape_arc_hit#0", "sweep", Vector2(0, 0), Vector2(0, -1.5))
	var arc_miss := run_attack(main, player, nav, pangolin, "shape_arc_miss#0", "sweep", Vector2(0, 0), Vector2(0, -1.5), {"move_to": Vector2(0, 1.5), "move_at": 0.4})
	var arc_dodge := run_attack(main, player, nav, pangolin, "shape_arc_dodge#0", "sweep", Vector2(0, 0), Vector2(0, -1.5), {"invulnerable": true})
	check(arc_hit.started and arc_hit.hit and arc_hit.telegraph, "Arc attack hits the player standing in its front telegraph and shows its Fx telegraph")
	check(not arc_miss.hit and not arc_dodge.hit, "Arc attack misses outside its arc and is blocked by dodge i-frames")

	# LINE: beam thrust hits along the straight lane, misses to the side; moving out avoids it.
	var line_hit := run_attack(main, player, nav, bell, "shape_line_hit#0", "beam_thrust", Vector2(0, 0), Vector2(0, -2.0))
	var line_miss := run_attack(main, player, nav, bell, "shape_line_miss#0", "beam_thrust", Vector2(0, 0), Vector2(0, -2.0), {"move_to": Vector2(2.5, -2.0), "move_at": 0.4})
	var line_move := run_attack(main, player, nav, bell, "shape_line_move#0", "beam_thrust", Vector2(0, 0), Vector2(0, -2.0), {"move_to": Vector2(2.5, -2.0)})
	check(line_hit.hit and not line_miss.hit and not line_move.hit, "Line attack hits along its lane and misses outside or when the player moves out")
	var line_dodge := run_attack(main, player, nav, bell, "shape_line_dodge#0", "beam_thrust", Vector2(0, 0), Vector2(0, -2.0), {"invulnerable": true})
	check(not line_dodge.hit, "Line attack is blocked by dodge i-frames")

	# RING: expanding wave hits inside its radius, misses outside, jumping clears it.
	var ring_hit := run_attack(main, player, nav, slagtusk, "shape_ring_hit#0", "fault_stomp", Vector2(0, 0), Vector2(0, -1.5))
	var ring_miss := run_attack(main, player, nav, slagtusk, "shape_ring_miss#0", "fault_stomp", Vector2(0, 0), Vector2(0, -4.5))
	var ring_jump := run_attack(main, player, nav, slagtusk, "shape_ring_jump#0", "fault_stomp", Vector2(0, 0), Vector2(0, -1.5), {"jump": true})
	var ring_dodge := run_attack(main, player, nav, slagtusk, "shape_ring_dodge#0", "fault_stomp", Vector2(0, 0), Vector2(0, -1.5), {"invulnerable": true})
	check(ring_hit.hit and not ring_miss.hit and not ring_jump.hit and not ring_dodge.hit, "Ring attack hits inside the wave, misses outside, and is cleared by jumping or i-frames")

	# LEAP: marked circle hits where the player stood, misses after leaving the mark.
	var leap_hit := run_attack(main, player, nav, bell, "shape_leap_hit#0", "drop", Vector2(0, 0), Vector2(0, -2.0))
	var leap_move := run_attack(main, player, nav, bell, "shape_leap_move#0", "drop", Vector2(0, 0), Vector2(0, -2.0), {"move_to": Vector2(4.0, -4.0), "move_at": 0.5})
	var leap_dodge := run_attack(main, player, nav, bell, "shape_leap_dodge#0", "drop", Vector2(0, 0), Vector2(0, -2.0), {"invulnerable": true})
	check(leap_hit.hit and not leap_move.hit and not leap_dodge.hit, "Leap attack hits its marked circle and misses when the player leaves it or dodges with i-frames")

	# PROJECTILE: spit lands on the marked spot; moving away avoids it; fan volley hits centre, misses side.
	var spit_hit := run_attack(main, player, nav, heron, "shape_proj_hit#0", "spit", Vector2(0, 0), Vector2(0, -6.0))
	var spit_move := run_attack(main, player, nav, heron, "shape_proj_move#0", "spit", Vector2(0, 0), Vector2(0, -6.0), {"move_to": Vector2(4.0, -6.0), "move_at": 0.5})
	var spit_dodge := run_attack(main, player, nav, heron, "shape_proj_dodge#0", "spit", Vector2(0, 0), Vector2(0, -6.0), {"invulnerable": true})
	var fan_hit := run_attack(main, player, nav, cairnback, "shape_fan_hit#0", "shard_volley", Vector2(0, 0), Vector2(0, -3.0))
	var fan_miss := run_attack(main, player, nav, cairnback, "shape_fan_miss#0", "shard_volley", Vector2(0, 0), Vector2(3.0, -3.0))
	check(spit_hit.hit and not spit_move.hit and not spit_dodge.hit and fan_hit.hit and not fan_miss.hit, "Projectile attacks land on their target/fan and miss when the player moves away or dodges with i-frames")

	# Fx hooks: weak_point_glow follows exposed, hit_spark on hit, death Fx on death.
	var glow_actor := spawn_typed_actor(main, player, nav, pangolin, "fx_glow#0")
	glow_actor.global_position = terrain_point(main, 0, 0)
	var initially_hidden := not glow_actor.weak_point_exposed and not glow_actor.last_weak_glow_exposed
	glow_actor.begin_attack("roll")
	nav.path_queries = 0
	nav.sight_queries = 0
	player.global_position = terrain_point(main, 0, -2.0)
	Game.vitals().reset()
	glow_actor._physics_process(1.0 / 60.0)
	var exposed_during := glow_actor.weak_point_exposed and glow_actor.last_weak_glow_exposed
	glow_actor.take_hit(10.0, Vector3.ZERO, Vector3.ZERO, glow_actor.global_position)
	var spark_ok: bool = glow_actor.last_hit_spark != null and is_instance_valid(glow_actor.last_hit_spark)
	if spark_ok:
		glow_actor.last_hit_spark.free()
	glow_actor.free()
	check(initially_hidden and exposed_during, "weak_point_glow follows weak_point.exposed (hidden before, exposed during its attack)")
	check(spark_ok, "take_hit spawns the type's Fx hit_spark")

	var death_actor := spawn_typed_actor(main, player, nav, slagtusk, "fx_death#0")
	death_actor.global_position = terrain_point(main, 2, 2)
	death_actor.data.loot = []
	death_actor.take_hit(99999.0, Vector3.ZERO)
	var death_vfx := main.get_node("Enemies").get_node_or_null("SlagtuskDeath")
	check(death_vfx != null, "death calls the type's Fx.death")
	if death_vfx:
		death_vfx.free()
	death_actor.free()

	# Boss phases and per-phase attack sets; weak point exposed after its attack.
	var boss := spawn_typed_actor(main, player, nav, bell, "attack_boss#0")
	boss.global_position = terrain_point(main, 4, 4)
	var phase1_ok: bool = boss.current_boss_phase() == 1 and boss.attack_names() == ["chain_slam", "beam_thrust"]
	boss.health = boss.max_health * 0.5
	var phase2_ok: bool = boss.current_boss_phase() == 2 and boss.attack_names() == ["chain_slam", "beam_thrust", "toll"]
	boss.health = boss.max_health * 0.2
	var phase3_ok: bool = boss.current_boss_phase() == 3 and boss.attack_names() == ["toll", "drop", "chain_slam"]
	boss.attack_cursor = 0
	var phase_choice: String = boss.choose_attack(8.0)
	check(phase1_ok and phase2_ok and phase3_ok and phase_choice == "toll", "bell_warden has three health phases with their own attack sets")
	var boss_weak := boss.model.find_child("weak_point", true, false) as Node3D
	boss.health = boss.max_health
	var hidden_before := not boss.weak_point_exposed and is_equal_approx(boss.weak_point_multiplier(boss_weak.global_position), 1.0)
	boss.begin_attack("drop")
	nav.path_queries = 0
	nav.sight_queries = 0
	player.global_position = terrain_point(main, 4, 0)
	boss._physics_process(1.0 / 60.0)
	var exposed_after := boss.weak_point_exposed and is_equal_approx(boss.weak_point_multiplier(boss_weak.global_position), 2.5)
	boss.free()
	check(hidden_before and exposed_after, "bell_warden weak point glows and takes bonus damage only while exposed after drop")

	# Element/weakness duck typing: weakness = x1.5.
	var element_actor := spawn_typed_actor(main, player, nav, cairnback, "element_test#0")
	element_actor.global_position = terrain_point(main, 0, 0)
	var hp_before := element_actor.health
	element_actor.take_hit(10.0, Vector3.ZERO, Vector3.ZERO, Vector3.INF, "wood")
	var weak_damage := hp_before - element_actor.health
	hp_before = element_actor.health
	element_actor.take_hit(10.0, Vector3.ZERO, Vector3.ZERO, "fire")
	var plain_damage := hp_before - element_actor.health
	hp_before = element_actor.health
	element_actor.take_hit(10.0, Vector3.ZERO, Vector3.ZERO, "wood")
	var string_element_damage := hp_before - element_actor.health
	element_actor.free()
	check(is_equal_approx(weak_damage, 15.0) and is_equal_approx(plain_damage, 10.0) and is_equal_approx(string_element_damage, 15.0), "Element weakness deals x1.5 damage (5th arg or duck-typed string arg)")

	# Elite nameplate follows GameOptions text size / marker colour when present.
	EliteAffixes.load_content()
	var affix: Dictionary = EliteAffixes.affixes[0]
	var elite_def := EliteAffixes.apply(pangolin, affix, "Test Name")
	elite_def.loot = []
	var options_root := root.get_node_or_null("Options") as GameOptions
	if options_root:
		var old_size: int = int(options_root.option("text_size", 14))
		var old_blind: bool = bool(options_root.option("colorblind_markers", false))
		options_root.set_option("bark_text_size", 20, false)
		options_root.set_option("colorblind_markers", true, false)
		var elite_actor := spawn_typed_actor(main, player, nav, elite_def, "elite_nameplate#0")
		var expected_color := GameOptions.marker_color(Color(str(elite_def.elite.tint)).lightened(0.35))
		check(elite_actor.elite_nameplate != null and elite_actor.elite_nameplate.font_size == roundi(20.0 * 24.0 / 14.0) and elite_actor.elite_nameplate.modulate == expected_color, "Elite nameplate size/colour follow GameOptions bark_text_size/marker_color")
		elite_actor.free()
		options_root.set_option("text_size", old_size, false)
		options_root.set_option("colorblind_markers", old_blind, false)
	else:
		check(true, "GameOptions not present; elite nameplate uses defaults")
	Game.vitals().reset()
	player.global_position = terrain_point(main, 0, 0)
	await frames(1)

func material_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	var def := type_def("pangolin")
	var actor := spawn_typed_actor(main, player, nav, def, "material_test#0")
	actor.global_position = terrain_point(main, 0, 0)
	var override_count := 0
	var textured_found := false
	var emissive_found := false
	for visual in actor.visuals:
		if visual.mesh == null:
			continue
		for index in visual.mesh.get_surface_count():
			var override := visual.get_surface_override_material(index)
			if override != null:
				override_count += 1
			var active := visual.get_active_material(index)
			if active is BaseMaterial3D:
				var base := active as BaseMaterial3D
				if base.albedo_texture != null:
					textured_found = true
				if base.emission_enabled:
					emissive_found = true
	check(actor.library_materials and override_count > 0 and textured_found and emissive_found, "Enemy surfaces use Materials PBR materials (textured, emissives enabled)")
	var red_def := def.duplicate(true)
	red_def.body = (red_def.body as Dictionary).duplicate(true)
	red_def.body.color = "#ff2020"
	var blue_def := def.duplicate(true)
	blue_def.body = (blue_def.body as Dictionary).duplicate(true)
	blue_def.body.color = "#2030ff"
	var red := spawn_typed_actor(main, player, nav, red_def, "material_red#0")
	red.global_position = terrain_point(main, 2, 0)
	var blue := spawn_typed_actor(main, player, nav, blue_def, "material_blue#0")
	blue.global_position = terrain_point(main, -2, 0)
	var red_colors := _override_colors(red)
	var blue_colors := _override_colors(blue)
	red.free()
	blue.free()
	check(not red_colors.is_empty() and red_colors != blue_colors, "Per-enemy body colors produce distinct library materials")
	actor.take_hit(1.0, Vector3.ZERO)
	var flash_on := not actor.visuals.is_empty()
	for visual in actor.visuals:
		flash_on = flash_on and visual.material_overlay != null
	nav.path_queries = 0
	nav.sight_queries = 0
	actor._physics_process(0.1)
	nav.path_queries = 0
	nav.sight_queries = 0
	actor._physics_process(0.1)
	var flash_off := true
	for visual in actor.visuals:
		flash_off = flash_off and visual.material_overlay == null
	actor.free()
	check(flash_on and flash_off, "Hit flash overlay turns on for a hit and clears afterwards")
	Game.vitals().reset()

func _override_colors(actor: WastelandEnemy) -> Array:
	var colors: Array = []
	for visual in actor.visuals:
		if visual.mesh == null:
			continue
		for index in visual.mesh.get_surface_count():
			var override := visual.get_surface_override_material(index)
			if override is BaseMaterial3D:
				var color := (override as BaseMaterial3D).albedo_color
				if not colors.has(color):
					colors.append(color)
	return colors

func fight_run(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, def: Dictionary, uid: String) -> Dictionary:
	player.set_physics_process(false)
	player.invulnerable = false
	Game.vitals().reset()
	Game.vitals().health = 100.0
	var actor := spawn_typed_actor(main, player, nav, def, uid)
	actor.can_see_player = false
	actor.sense_clock = 0.0
	var distance := 6.0 if str(def.get("id", "")) == "heron" else 3.0
	actor.global_position = terrain_point(main, 0, 0)
	player.global_position = terrain_point(main, 0, -distance)
	await frames(1)
	var max_hit := 0.0
	var attacks := 0
	var hits := 0
	var bad := false
	var detail := ""
	var last_windup_time := -100.0
	var last_windup_duration := 0.0
	var prev_state := actor.state
	var dt := 1.0 / 60.0
	var sim_time := 0.0
	for tick in 1200:
		prev_state = actor.state
		Game.vitals().health = 100.0
		var before_health := Game.vitals().health
		nav.path_queries = 0
		nav.sight_queries = 0
		actor._physics_process(dt)
		sim_time += dt
		if actor.state == "windup" and prev_state != "windup":
			attacks += 1
			last_windup_time = sim_time
			last_windup_duration = actor.windup_duration()
			if last_windup_duration < 0.35 - 0.0001:
				bad = true
				detail += " short windup %.2f for %s;" % [last_windup_duration, actor.current_attack]
		var after_health := Game.vitals().health
		if after_health < before_health - 0.0001:
			hits += 1
			var drop := before_health - after_health
			max_hit = maxf(max_hit, drop)
			var elapsed := sim_time - last_windup_time
			if last_windup_duration < 0.35 - 0.0001 or elapsed < last_windup_duration - 0.02 or actor.state not in ["attack", "recover"]:
				bad = true
				detail += " damage %.1f without full windup (elapsed %.2f, windup %.2f, state %s);" % [drop, elapsed, last_windup_duration, actor.state]
		Game.vitals().health = 100.0
	if attacks == 0:
		detail += " final state=%s see=%s dist=%.2f player_state=%s actor_pos=%s player_pos=%s on_floor=%s" % [actor.state, str(actor.can_see_player), actor.distance_to_player(), str(player.get("state")), str(actor.global_position), str(player.global_position), str(actor.is_on_floor())]
	actor.free()
	Game.vitals().reset()
	player.invulnerable = false
	return {"attacks": attacks, "hits": hits, "max_hit": max_hit, "bad": bad, "detail": detail}

func fight_readability_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	for def in type_definitions():
		var id := str(def.get("id", ""))
		var result := await fight_run(main, player, nav, def, "fight_%s#0" % id)
		var limit := 55.0 if id == "bell_warden" or str(def.get("behaviour", "")) == "boss" else 40.0
		var ok: bool = int(result.attacks) >= 1 and int(result.hits) >= 1 and not bool(result.bad) and float(result.max_hit) <= limit + 0.001
		check(ok, "20 s fight %s: attacks=%d hits=%d max hit %.1f%% (limit %.0f%%)%s" % [id, int(result.attacks), int(result.hits), float(result.max_hit), limit, str(result.detail)])

func signature_attack_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	var attack_count := 0
	var failures: Array[String] = []
	for def in type_definitions():
		var id := str(def.get("id", ""))
		for attack in def.get("attacks", []):
			var attack_name := str((attack as Dictionary).get("name", ""))
			var reach := float((attack as Dictionary).get("range", 2.0))
			var distance := clampf(reach * 0.5, 0.8, 3.0)
			var uid_base := "sig_%s_%s" % [id, attack_name]
			var hit_result := run_attack(main, player, nav, def, uid_base + "_hit#0", attack_name, Vector2(0, 0), Vector2(0, -distance))
			var move_result := run_attack(main, player, nav, def, uid_base + "_move#0", attack_name, Vector2(0, 0), Vector2(0, -distance), {"move_to": Vector2(8, 8), "move_at": 0.5})
			var dodge_result := run_attack(main, player, nav, def, uid_base + "_dodge#0", attack_name, Vector2(0, 0), Vector2(0, -distance), {"invulnerable": true})
			attack_count += 1
			var ok: bool = bool(hit_result.started) and bool(hit_result.hit) and bool(hit_result.telegraph) and not bool(move_result.hit) and not bool(dodge_result.hit)
			if not ok:
				failures.append("%s.%s(started=%s hit=%s telegraph=%s dodgeMove=%s dodgeIframes=%s resolved=%s apos=%s ppos=%s pstate=%s pinv=%s pcol=%s dead=%s)" % [id, attack_name, str(hit_result.started), str(hit_result.hit), str(hit_result.telegraph), str(move_result.hit), str(dodge_result.hit), str(hit_result.resolved), str(hit_result.actor_pos), str(hit_result.player_pos), str(hit_result.player_state), str(hit_result.player_inv), str(hit_result.player_col), str(hit_result.dead)])
	check(failures.is_empty() and attack_count >= 20, "Every beast signature attack fires and can be dodged by moving out or i-frames during windup (%d attacks)%s" % [attack_count, (": " + ", ".join(failures)) if failures.size() > 0 else ""])

func bark_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	var bars_list := main.find_children("*", "EnemyBars", true, false)
	check(bars_list.size() == 1, "HUD has exactly one EnemyBars layer")
	var bars := bars_list[0] as EnemyBars if not bars_list.is_empty() else null
	player.global_position = Vector3(0, 0.1, 0)
	var actor := test_actor(main, player, nav, (Spawner.definitions()[0] as Dictionary).duplicate(true), "bark_hud#0")
	actor.global_position = Vector3(0, 0.1, -2)
	var heard: Array[String] = []
	actor.barked.connect(func(_e, text): heard.append(text))
	if bars:
		bars.rescan()
	heard.clear()
	actor.transition("alert")
	var emitted := heard.size()
	var widgets: Array = bars.widgets.filter(func(w): return w.enemy == actor) if bars else []
	var labels := 0
	var visible_barks := 0
	for widget in widgets:
		for child in widget.get_children():
			if child is Label:
				labels += 1
		if widget.bark.visible:
			visible_barks += 1
	check(emitted == 1, "One bark event emits exactly one bark")
	var hud_connections := 0
	for connection in actor.get_signal_connection_list("barked"):
		var callback: Variant = connection.get("callable")
		if callback is Callable:
			for widget in widgets:
				if (callback as Callable).get_object() == widget:
					hud_connections += 1
	check(widgets.size() == 1 and labels == 1 and visible_barks == 1 and hud_connections == 1, "One enemy has one bark Label and one HUD connection")
	heard.clear()
	actor.transition("flee")
	await frames(1)
	widgets = bars.widgets.filter(func(w): return w.enemy == actor) if bars else []
	var reused_labels := 0
	for widget in widgets:
		for child in widget.get_children():
			if child is Label:
				reused_labels += 1
	check(heard.size() == 1 and widgets.size() == 1 and reused_labels == 1, "Repeated bark events keep one label per enemy")
	if bars:
		bars.rescan()
	var per_enemy := {}
	var duplicates := 0
	if bars:
		for widget in bars.widgets:
			if is_instance_valid(widget.enemy):
				var key := widget.enemy.get_instance_id()
				per_enemy[key] = int(per_enemy.get(key, 0)) + 1
		for key in per_enemy:
			if int(per_enemy[key]) > 1:
				duplicates += 1
	check(bars != null and per_enemy.size() == bars.enemies.size() and duplicates == 0, "Every enemy has exactly one EnemyBars widget")
	actor.free()
	await frames(2)

func profile_enemies(main: Node3D) -> void:
	var player := main.get_node("Player")
	player.set_physics_process(false)
	player.invulnerable = true
	var enemies := get_nodes_in_group("enemy")
	await frames(120)
	var baseline := measure_enemy_work(enemies)
	for enemy in enemies:
		enemy.set_physics_process(true)
	await frames(90)
	EnemyProfiler.reset()
	var first_tick := Engine.get_physics_frames()
	var total := 0.0
	for i in 240:
		await frames(1)
		total += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000
	print("PROFILE scene: baseline %.3f ms, active %.3f ms, overhead %.3f ms, enemies %d" % [baseline, total / 240, total / 240 - baseline, enemies.size()])
	EnemyProfiler.report(Engine.get_physics_frames() - first_tick)
	main.queue_free()
	await frames(2)
