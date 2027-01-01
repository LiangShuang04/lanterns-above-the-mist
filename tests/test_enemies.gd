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
		if value.begins_with("-") or value in ["showcase", "elites", "profile", "brawl"]:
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
	if has_user_flag("brawl"):
		await brawl_showcase(main)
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
	await pangolin_tests(main, player, nav)
	await attack_tests(main, player, nav)
	await material_tests(main, player, nav)
	await fight_readability_tests(main, player, nav)
	await signature_attack_tests(main, player, nav)
	await heavy_windup_tests(main, player, nav)
	await bark_tests(main, player, nav)
	await infighting_tests(main, player, nav)
	# All spawned enemies run for the performance comparison, with identical rendering.
	player.global_position = Vector3.ZERO
	Game.vitals().reset()
	var baseline := measure_enemy_work([])
	var active := measure_enemy_work(enemies)
	print("Enemy physics overhead: %.3f ms (median of 9 x 60 fixed 60 Hz ticks, off %.3f / on %.3f)" % [active - baseline, baseline, active])
	check(active - baseline <= 1.5, "All spawned enemies add <=1.5 ms physics time")
	main = await infight_save_load_test(main)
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

func pangolin_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	var def := type_def("pangolin")
	var terrain := main.get_node("Terrain") as Terrain3D
	var at := terrain_point(main, 3.0, -4.0)
	player.global_position = terrain_point(main, 3.0, -1.0)
	var actor := spawn_typed_actor(main, player, nav, def, "pangolin_body#0")
	actor.global_position = at
	actor.set_physics_process(false)
	await frames(2)
	var required: Array[String] = ["torso", "neck", "head", "tail", "weak_point", "arm_l", "arm_r", "fore_l", "fore_r", "thigh_l", "thigh_r", "shin_l", "shin_r"]
	var missing: Array = []
	for part_name in required:
		if actor.model.find_child(part_name, true, false) == null:
			missing.append(part_name)
	check(missing.is_empty(), "Story 026 AC-1/2: pangolin body has every animated part %s (missing %s)" % [str(required), str(missing)])
	var expected_parents := {
		"neck": "torso", "head": "neck", "tail": "torso",
		"arm_l": "torso", "arm_r": "torso", "fore_l": "arm_l", "fore_r": "arm_r",
		"shin_l": "thigh_l", "shin_r": "thigh_r",
	}
	var parents_ok := true
	for child_name in expected_parents:
		var child := actor.model.find_child(child_name, true, false) as Node3D
		var parent := actor.model.find_child(str(expected_parents[child_name]), true, false) as Node3D
		parents_ok = parents_ok and child != null and parent != null and child.get_parent() == parent
	for root_child in ["thigh_l", "thigh_r"]:
		var leg_root := actor.model.find_child(root_child, true, false) as Node3D
		var leg_parent: Node = leg_root.get_parent() if leg_root != null else null
		parents_ok = parents_ok and leg_root != null and (leg_parent == actor.model or (leg_parent != null and leg_parent.get_parent() == actor.model))
	var weak := actor.model.find_child("weak_point", true, false) as Node3D
	parents_ok = parents_ok and weak != null and (weak.get_parent() == actor.parts.get("torso") or weak.get_parent() == actor.parts.get("neck"))
	check(parents_ok, "Story 026 AC-2: all pangolin parts stay attached under the rig hierarchy")
	var expected_pivots := {
		"arm_l": Vector3(-0.27, 0.47, -0.45), "fore_l": Vector3(-0.35, 0.29, -0.41),
		"thigh_l": Vector3(-0.25, 0.54, 0.58), "shin_l": Vector3(-0.30, 0.35, 0.46),
		"neck": Vector3(0.0, 0.56, -0.60), "head": Vector3(0.0, 0.53, -0.80),
		"tail": Vector3(0.0, 0.63, 0.80), "torso": Vector3(0.0, 0.62, 0.0),
	}
	var pivots_ok := true
	var model_inverse := actor.model.global_transform.affine_inverse()
	for part_name in expected_pivots:
		var part := actor.model.find_child(part_name, true, false) as Node3D
		if part == null:
			pivots_ok = false
			continue
		var model_pos: Vector3 = model_inverse * part.global_position
		if model_pos.distance_to(expected_pivots[part_name]) > 0.03:
			pivots_ok = false
			print("  pivot %s at %s expected %s" % [part_name, str(model_pos), str(expected_pivots[part_name])])
	check(pivots_ok, "Story 026 AC-2: pangolin joints pivot at the shoulder/elbow/hip/knee/neck/head/tail pivots")
	var box := model_local_aabb(actor.model, actor.model)
	var size := box.size
	check(absf(size.x - 0.86) <= 0.12 and absf(size.y - 1.10) <= 0.12 and absf(size.z - 3.10) <= 0.15, "Story 026 AC-2: pangolin keeps its size (%.2f x %.2f x %.2f m, was 0.77 x 1.05 x 3.10)" % [size.x, size.y, size.z])
	check(absf(float(def.body.height) - 1.1) < 0.001 and actor.max_health == float(def.health) and actor.behaviour == str(def.behaviour) and actor.enemy_id == "pangolin", "Story 026 AC-2: pangolin hitbox data, health and behaviour are unchanged")
	check(weak != null and weak.global_position.distance_to(actor.global_position + Vector3(0.0, 0.33, -0.50)) < 0.12, "Story 026 AC-2: weak_point stays at the belly/throat pads")
	# Joint overlap: every articulated joint has hide from both parts around its pivot so the cuts stay hidden.
	var joint_pairs := [
		["torso", "arm_l", Vector3(-0.27, 0.47, -0.45)], ["arm_l", "fore_l", Vector3(-0.35, 0.29, -0.41)],
		["torso", "thigh_l", Vector3(-0.25, 0.54, 0.58)], ["thigh_l", "shin_l", Vector3(-0.30, 0.35, 0.46)],
		["torso", "neck", Vector3(0.0, 0.56, -0.60)], ["neck", "head", Vector3(0.0, 0.53, -0.80)],
		["torso", "tail", Vector3(0.0, 0.63, 0.80)],
	]
	var overlap_ok := true
	for joint in joint_pairs:
		var p: Vector3 = joint[2]
		for part_name in [joint[0], joint[1]]:
			var part := actor.model.find_child(str(part_name), true, false) as Node3D
			var part_box := model_local_aabb(actor.model, part)
			var margin := 0.04
			if part_box.position.x > p.x - margin or part_box.end.x < p.x + margin or part_box.position.y > p.y - margin or part_box.end.y < p.y + margin or part_box.position.z > p.z - margin or part_box.end.z < p.z + margin:
				overlap_ok = false
				print("  joint %s/%s part %s box %s around %s" % [str(joint[0]), str(joint[1]), str(part_name), str(part_box), str(p)])
	check(overlap_ok, "Story 026 AC-2: every leg/neck/head/tail joint overlaps around its pivot (cuts hidden inside the hide)")
	# Procedural leg motion drives the parts.
	var before_transforms := {}
	var leg_parts: Array[String] = ["arm_l", "fore_l", "thigh_l", "shin_l", "arm_r", "fore_r", "thigh_r", "shin_r", "head", "neck", "tail"]
	for part_name in leg_parts:
		before_transforms[part_name] = (actor.model.find_child(part_name, true, false) as Node3D).transform
	var move_speed := float(def.get("move_speed", 4.0))
	for i in 8:
		actor.animate(0.05, move_speed * 0.05 * 0.9)
	var moved_count := 0
	for part_name in leg_parts:
		if (actor.model.find_child(part_name, true, false) as Node3D).transform != before_transforms[part_name]:
			moved_count += 1
	check(moved_count >= 8, "Story 026 AC-2: the existing procedural gait animates the new leg parts (%d of %d parts moved)" % [moved_count, leg_parts.size()])
	# AC-1/4: BeastSkin on this beast only; plain grey-brown hide (no green/pale mottle), dull horn scales, eye/nostril untouched.
	var skin := _beast_skin_surfaces(actor)
	var hide_count := 0
	var scale_count := 0
	var leg_hide_count := 0
	var hide_ok := true
	var scale_ok := true
	var emissive_ok := true
	var weak_ok := true
	var eye_count := 0
	var nostril_count := 0
	var face_ok := true
	var eye_mats: Array = []
	for entry in skin:
		var over: Material = entry["override"]
		var source: StandardMaterial3D = entry["source"]
		var slot := str(entry["slot"])
		var mesh_instance := entry["mesh"] as MeshInstance3D
		if weak != null and (mesh_instance == weak or weak.is_ancestor_of(mesh_instance)):
			if over is ShaderMaterial and (over as ShaderMaterial).resource_name.begins_with("beastskin_"):
				weak_ok = false
			continue
		if slot == "hide":
			hide_count += 1
			var path_str := str(actor.model.get_path_to(mesh_instance))
			if "arm_" in path_str or "fore_" in path_str or "thigh_" in path_str or "shin_" in path_str:
				leg_hide_count += 1
			if over is ShaderMaterial:
				var sm := over as ShaderMaterial
				var tint: Color = sm.get_shader_parameter("tint_color")
				var belly: Color = sm.get_shader_parameter("belly_color")
				hide_ok = hide_ok and sm.resource_name == "beastskin_hide" and float(sm.get_shader_parameter("roughness_base")) >= 0.68 and float(sm.get_shader_parameter("specular_amount")) <= 0.15 and float(sm.get_shader_parameter("moss_amount")) <= 0.0 and float(sm.get_shader_parameter("back_darken")) >= 0.90 and float(sm.get_shader_parameter("bump_strength")) >= 1.5
				hide_ok = hide_ok and tint.s <= 0.36 and tint.v >= 0.45 and tint.r > tint.g and tint.g > tint.b and belly.get_luminance() >= tint.get_luminance() * 1.35
			else:
				hide_ok = false
		elif slot == "scale":
			scale_count += 1
			if over is ShaderMaterial and (over as ShaderMaterial).resource_name == "beastskin_scale":
				var sm := over as ShaderMaterial
				var tint: Color = sm.get_shader_parameter("tint_color")
				scale_ok = scale_ok and float(sm.get_shader_parameter("roughness_base")) >= 0.80 and float(sm.get_shader_parameter("moss_amount")) <= 0.0 and tint.s <= 0.40 and tint.v <= 0.55 and tint.r >= tint.g and tint.g >= tint.b
			else:
				scale_ok = false
		elif slot == "eye":
			eye_count += 1
			var eye := over as StandardMaterial3D
			eye_mats.append(eye)
			face_ok = face_ok and eye != null and eye.albedo_color.v <= 0.12 and eye.roughness <= 0.12 and not eye.emission_enabled
		elif slot == "dark":
			nostril_count += 1
			var dark := over as StandardMaterial3D
			face_ok = face_ok and dark != null and dark.albedo_color.v <= 0.12
		if source != null:
			var lname := source.resource_name.to_lower()
			if source.emission_enabled or "emit" in lname or "lens" in lname:
				if over is ShaderMaterial and (over as ShaderMaterial).resource_name.begins_with("beastskin_"):
					emissive_ok = false
	check(hide_count > 0 and hide_ok, "Story 028 AC-1: hide is plain grey-brown with no green/pale mottle (%d hide surfaces, low-sat warm tint, moss 0, lighter belly)" % hide_count)
	check(leg_hide_count > 0, "Story 028 AC-1: leg hide surfaces get the same BeastSkin detail as the body (%d leg hide surfaces)" % leg_hide_count)
	check(scale_count > 0 and scale_ok, "Story 028 AC-4: plates are dull horn columns in the BeastSkin scale cell shader (%d plate surfaces)" % scale_count)
	check(eye_count > 0 and nostril_count > 0 and face_ok, "Story 028 AC-2/3: dark wet eyes and nostrils are dressed (eye %d, nostril %d surfaces)" % [eye_count, nostril_count])
	check(emissive_ok and weak_ok, "Story 028 AC-2: always-on emissive parts and weak_point surfaces are untouched by BeastSkin")
	# AC-2: eye glint only while charging, green under-light only while using a skill, off at rest.
	var rest_light := actor.model.find_child("PangolinUnderLight", true, false) as OmniLight3D
	var rest_ok: bool = (rest_light == null or not rest_light.visible or rest_light.light_energy <= 0.001) and _eyes_off(eye_mats)
	PangolinFx.skill_state(actor.model, "windup")
	var windup_glint := _eyes_glint(eye_mats)
	var lit := actor.model.find_child("PangolinUnderLight", true, false) as OmniLight3D
	var windup_ok: bool = windup_glint and lit != null and lit.visible and lit.light_color.g > lit.light_color.r and lit.light_color.g > lit.light_color.b
	PangolinFx.skill_state(actor.model, "attack")
	var attack_ok: bool = _eyes_off(eye_mats) and lit != null and lit.visible
	PangolinFx.skill_state(actor.model, "chase")
	await frames(20)
	var chase_ok: bool = _eyes_off(eye_mats) and (lit == null or not lit.visible or lit.light_energy <= 0.01)
	check(rest_ok and windup_ok and attack_ok and chase_ok, "Story 028 AC-2: faint eye glint only while charging and green under-light only while using a skill (off at rest/chase)")
	actor.begin_attack("sweep")
	actor._physics_process(1.0 / 60.0)
	var hook_ok: bool = actor.state == "windup" and _eyes_glint(eye_mats)
	PangolinFx.skill_state(actor.model, "chase")
	check(hook_ok, "Story 028 AC-2: WastelandEnemy state hook turns the eye glint on in windup")
	var other := spawn_typed_actor(main, player, nav, type_def("slagtusk"), "pangolin_skin_other#0")
	other.global_position = terrain_point(main, -4.0, -4.0)
	other.set_physics_process(false)
	await frames(1)
	var other_ok := true
	for entry in _beast_skin_surfaces(other):
		var over: Material = entry["override"]
		if over is ShaderMaterial and (over as ShaderMaterial).resource_name.begins_with("beastskin_"):
			other_ok = false
	check(other_ok, "Story 026 AC-3: BeastSkin is not applied to other beasts (slagtusk unchanged)")
	other.free()
	# AC-2: 20 pangolins stay within the 0.3 ms/frame budget.
	var pack: Array = []
	var base := terrain_point(main, 45.0, 30.0)
	for i in 20:
		var a := spawn_typed_actor(main, player, nav, def, "pangolin_perf#%d" % i)
		a.global_position = base + Vector3(float(i % 5) * 0.8, 0.0, float(i / 5) * 0.8)
		a.set_physics_process(false)
		a.sense_clock = 999.0
		a.can_see_player = false
		pack.append(a)
	await frames(2)
	var baseline_ms := measure_enemy_work([])
	var active_ms := measure_enemy_work(pack)
	var overhead := active_ms - baseline_ms
	print("Pangolin perf: 20 enemies %.3f ms/frame (baseline %.3f ms/frame)" % [active_ms, baseline_ms])
	check(overhead <= 0.3, "Story 026 AC-2: 20 pangolins add <= 0.3 ms/frame (%.3f ms)" % overhead)
	for a in pack:
		a.free()
	actor.free()
	player.global_position = Vector3(0, 0.1, 0)
	Game.vitals().reset()
	await frames(1)

func _beast_skin_surfaces(actor: WastelandEnemy) -> Array:
	var out: Array = []
	for node in actor.model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance == null or mesh_instance.mesh == null:
			continue
		for index in mesh_instance.mesh.get_surface_count():
			var source := mesh_instance.mesh.surface_get_material(index) as StandardMaterial3D
			var over := mesh_instance.get_surface_override_material(index)
			out.append({"mesh": mesh_instance, "index": index, "source": source, "override": over, "slot": BeastSkin.slot_for(source) if source != null else ""})
	return out

func _eyes_off(eye_mats: Array) -> bool:
	if eye_mats.is_empty():
		return false
	for mat in eye_mats:
		var eye := mat as StandardMaterial3D
		if eye == null or eye.emission_enabled or eye.emission_energy_multiplier > 0.0:
			return false
	return true

func _eyes_glint(eye_mats: Array) -> bool:
	if eye_mats.is_empty():
		return false
	for mat in eye_mats:
		var eye := mat as StandardMaterial3D
		if eye == null or not eye.emission_enabled or eye.emission_energy_multiplier <= 0.0 or eye.emission_energy_multiplier > 0.8:
			return false
		if eye.emission.g <= eye.emission.r or eye.emission.g <= eye.emission.b:
			return false
	return true

func model_local_aabb(model_root: Node3D, part: Node3D) -> AABB:
	var inverse := model_root.global_transform.affine_inverse()
	var has := false
	var result := AABB()
	var meshes: Array = []
	if part is MeshInstance3D:
		meshes.append(part)
	meshes.append_array(part.find_children("*", "MeshInstance3D", true, false))
	for node in meshes:
		var mesh_instance := node as MeshInstance3D
		if mesh_instance == null or mesh_instance.mesh == null:
			continue
		var relative: Transform3D = inverse * mesh_instance.global_transform
		for si in mesh_instance.mesh.get_surface_count():
			var arrays := mesh_instance.mesh.surface_get_arrays(si)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for v in verts:
				var p: Vector3 = relative * v
				if not has:
					result = AABB(p, Vector3.ZERO)
					has = true
				else:
					result = result.expand(p)
	return result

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

func heavy_windup_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	var expected := {
		"slagtusk": {"attack": "tusk_gore", "windup": 0.6, "damage": 15.0},
		"petalgill_serpent": {"attack": "coil_strike", "windup": 0.6, "damage": 22.0},
	}
	for id in expected:
		var spec: Dictionary = expected[id]
		var def := type_def(id)
		var attack_name := str(spec.attack)
		var attack := {}
		for raw in def.get("attacks", []):
			if raw is Dictionary and str((raw as Dictionary).get("name", "")) == attack_name:
				attack = raw as Dictionary
		var windup := float(attack.get("windup", 0.0))
		check(not attack.is_empty() and windup >= float(spec.windup) - 0.0001 and is_equal_approx(float(attack.get("damage", 0.0)), float(spec.damage)), "%s.%s windup %.2f s (>= %.1f s) and damage unchanged (%.0f)" % [id, attack_name, windup, float(spec.windup), float(attack.get("damage", 0.0))])
		player.set_physics_process(false)
		player.invulnerable = false
		Game.vitals().reset()
		var actor := spawn_typed_actor(main, player, nav, def, "heavy_windup_%s#0" % id)
		actor.global_position = terrain_point(main, 0, 0)
		var reach := float(attack.get("range", 2.0))
		player.global_position = terrain_point(main, 0, -clampf(reach * 0.5, 0.8, 3.0))
		var started := actor.begin_attack(attack_name)
		var duration := actor.windup_duration()
		var ticks := int(ceil((duration + actor.active_duration() + 0.2) * 60.0))
		var windup_ticks := 0
		var tele_whole := true
		var damage_tick := -1
		var state_at_damage := ""
		for tick in ticks:
			Game.vitals().reset()
			var before := Game.vitals().health
			nav.path_queries = 0
			nav.sight_queries = 0
			actor._physics_process(1.0 / 60.0)
			if actor.state == "windup":
				windup_ticks += 1
				var tele: Node3D = actor.active_telegraph if actor.active_telegraph is Node3D and is_instance_valid(actor.active_telegraph) else null
				if tele == null or not tele.is_inside_tree():
					tele_whole = false
			if damage_tick < 0 and Game.vitals().health < before - 0.0001:
				damage_tick = tick + 1
				state_at_damage = actor.state
		var frames := duration * 60.0
		var ok: bool = started and is_equal_approx(duration, windup) and windup_ticks >= int(round(frames)) - 1 and tele_whole and damage_tick >= int(floor(frames)) - 1 and state_at_damage in ["attack", "recover"]
		check(ok, "%s.%s: windup lasts %d ticks (%.2f s), telegraph alive whole windup, blow lands on tick %d in state %s" % [id, attack_name, windup_ticks, duration, damage_tick, state_at_damage])
		actor.free()
		player.invulnerable = false
		Game.vitals().reset()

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

func find_brawl_spot(main: Node3D) -> Vector2:
	for radius in [49.0, 50.0, 51.0, 52.0, 53.0, 54.0, 55.0]:
		for k in 36:
			var angle: float = float(k) * TAU / 36.0
			var center: Vector2 = Vector2(cos(angle), sin(angle)) * float(radius)
			if not Spawner.valid_location(center, main.ruin_rects, Vector2.ZERO):
				continue
			var tangent: Vector2 = Vector2(-sin(angle), cos(angle))
			var a: Vector2 = center - tangent * 3.0
			var b: Vector2 = center + tangent * 3.0
			if not Spawner.valid_location(a, main.ruin_rects, Vector2.ZERO) or not Spawner.valid_location(b, main.ruin_rects, Vector2.ZERO):
				continue
			var clear := true
			for sample in 9:
				var p: Vector2 = a.lerp(b, float(sample) / 8.0)
				if not Spawner.valid_location(p, main.ruin_rects, Vector2.ZERO):
					clear = false
					break
			if clear and a.length() >= 45.0 and b.length() >= 45.0:
				return center
	return Vector2(49.0, 0.0)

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

func place_brawl_partner(main: Node3D, receiver: WastelandEnemy, partner: WastelandEnemy) -> bool:
	var terrain := main.get_node("Terrain") as Terrain3D
	for k in 8:
		var angle := float(k) * TAU / 8.0
		var p := receiver.global_position + Vector3(cos(angle), 0.0, sin(angle)) * 1.7
		if terrain and terrain.data:
			p.y = terrain.data.get_height(p) + 0.05
		partner.global_position = p
		partner.velocity = Vector3.ZERO
		if CombatDamage.clear_line(receiver, p + Vector3.UP * 0.8, partner) and CombatDamage.clear_line(partner, receiver.global_position + Vector3.UP * 0.8, receiver):
			return true
	return false

func patrol_or_home_points(enc: Encounters, enemy: WastelandEnemy) -> Array[Vector2]:
	var points: Array[Vector2] = []
	if enc != null:
		for rec_id in enc.records:
			var rec: Dictionary = enc.records[rec_id]
			var members: Variant = rec.get("enemies", [])
			if not members is Array:
				continue
			var found := false
			for m in (members as Array):
				if is_instance_valid(m) and m == enemy:
					found = true
					break
			if not found:
				continue
			if str(rec.get("kind", "")) == "patrol":
				for wp in rec.get("route", []):
					points.append(Vector2((wp as Vector3).x, (wp as Vector3).z))
			break
	if points.is_empty():
		points.append(Vector2(enemy.home.x, enemy.home.z))
		points.append(Vector2(enemy.global_position.x, enemy.global_position.z))
	return points

func natural_brawl_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, manager: Infighting) -> void:
	player.set_physics_process(false)
	var root_enemies := main.get_node("Enemies")
	var enc := main.get_node_or_null("Encounters") as Encounters
	var min_start := float(Infighting.config().get("min_start_distance", 45.0))
	var radius := Infighting.search_radius()
	var beasts: Array = []
	var raiders: Array = []
	for node in root_enemies.get_children():
		if not node is WastelandEnemy:
			continue
		var e := node as WastelandEnemy
		if e.health <= 0.0 or e.state == "dead" or not e.visible or e.process_mode == Node.PROCESS_MODE_DISABLED:
			continue
		if Infighting.immune(e) or Infighting.story_spawned(e):
			continue
		if Vector2(e.global_position.x, e.global_position.z).length() < min_start:
			continue
		if e.faction == "beast":
			beasts.append(e)
		elif e.faction == "raider":
			raiders.append(e)
	var meet: Array[String] = []
	var actual: Array = []
	for b in beasts:
		for r in raiders:
			var beast_e := b as WastelandEnemy
			var raider_e := r as WastelandEnemy
			var beast_points := patrol_or_home_points(enc, beast_e)
			var raider_points := patrol_or_home_points(enc, raider_e)
			var best := INF
			for bp in beast_points:
				for rp in raider_points:
					best = minf(best, bp.distance_to(rp))
			if best - 8.0 <= radius:
				meet.append("%s(%s) <-> %s(%s) ~%.1fm" % [beast_e.enemy_id, beast_e.spawn_uid, raider_e.enemy_id, raider_e.spawn_uid, maxf(0.0, best - 8.0)])
			var d := beast_e.global_position.distance_to(raider_e.global_position)
			var reach := minf(minf(float(beast_e.data.sight_range), float(raider_e.data.sight_range)), radius)
			if d <= reach:
				actual.append([beast_e, raider_e, d])
	print("Infighting natural meeting places (%d): %s" % [meet.size(), ", ".join(meet)])
	check(meet.size() >= 2, "Amendment 3: at least 2 natural beast/raider meeting places exist in the unmodified world (patrols and wander included): %s" % ", ".join(meet))
	# Prove real pairs can start a brawl while the player stands watching nearby (inside the
	# watch radius, outside both sight ranges). Prefer distinct raider groups first.
	var started_places := 0
	var used_raiders := {}
	for pass_index in 2:
		for entry in actual:
			if started_places >= 2:
				break
			var a: WastelandEnemy = entry[0]
			var b: WastelandEnemy = entry[1]
			if pass_index == 0 and used_raiders.has(b.spawn_uid):
				continue
			var saved_a_pos: Vector3 = a.global_position
			var saved_b_pos: Vector3 = b.global_position
			var saved_a_home: Vector3 = a.home
			var saved_b_home: Vector3 = b.home
			var saved_a_proc: bool = a.is_physics_processing()
			var saved_b_proc: bool = b.is_physics_processing()
			var mid := (a.global_position + b.global_position) * 0.5
			var sep := Vector2(a.global_position.x - b.global_position.x, a.global_position.z - b.global_position.z)
			var perp := Vector2(-sep.y, sep.x).normalized() if sep.length_squared() > 0.0001 else Vector2(1.0, 0.0)
			var watch := Vector2(mid.x, mid.z) + perp * 27.5
			player.global_position = terrain_point(main, watch.x, watch.y)
			Game.vitals().reset()
			for e in [a, b]:
				if e.rival != null and is_instance_valid(e.rival) and e.rival.rival == e:
					e.rival.rival = null
				e.rival = null
				e.can_see_rival = false
				e.player_damaged = false
				e.health = e.max_health
				e.last_seen = 0.0
				e.can_see_player = false
				e.sense_clock = 0.0
				e.infight_next_scan = 0.0
				e.velocity = Vector3.ZERO
				if e.state not in ["idle", "patrol"]:
					e.transition("idle")
				e.set_physics_process(true)
			manager.clock = 0.0
			var paired := false
			for tick in 240:
				sim_step(nav, manager, [a, b], 1.0 / 60.0)
				if a.rival == b and b.rival == a:
					paired = true
					break
			if paired:
				started_places += 1
				used_raiders[b.spawn_uid] = true
			if a.rival != null:
				a._end_rival("idle")
			for e in [a, b]:
				e.rival = null
				e.can_see_rival = false
				e.player_damaged = false
				e.health = e.max_health
				e.velocity = Vector3.ZERO
				e.can_see_player = false
				if e.state != "idle":
					e.transition("idle")
			a.global_position = saved_a_pos
			b.global_position = saved_b_pos
			a.home = saved_a_home
			b.home = saved_b_home
			a.set_physics_process(saved_a_proc)
			b.set_physics_process(saved_b_proc)
		if started_places >= 2:
			break
	check(started_places >= 2, "Amendment 3: at least 2 brawls can start in the unmodified world while the player stands watching nearby (%d started of %d co-located pairs)" % [started_places, actual.size()])
	player.global_position = terrain_point(main, 0.0, 0.0)
	Game.vitals().reset()

func sim_step(nav: EnemyNavigation, manager: Infighting, actors: Array, dt := 1.0 / 60.0) -> void:
	nav.path_queries = 0
	nav.sight_queries = 0
	if manager != null and is_instance_valid(manager):
		manager._physics_process(dt)
	for actor in actors:
		if is_instance_valid(actor) and (actor as WastelandEnemy).is_physics_processing():
			(actor as WastelandEnemy)._physics_process(dt)

func free_actors(actors: Array) -> void:
	for actor in actors:
		if is_instance_valid(actor):
			(actor as Node).free()

func _restore_enemies(main: Node3D, before: Dictionary) -> void:
	for node in get_nodes_in_group("enemy"):
		if node is Node and main.is_ancestor_of(node) and not before.has(str(node.get("spawn_uid"))):
			node.free()

func infighting_tests(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation) -> void:
	player.set_physics_process(false)
	var manager := main.get_node_or_null("Enemies/Infighting") as Infighting
	check(manager != null, "World/Enemies has an Infighting manager node")
	var cfg: Dictionary = Infighting.config()
	check(cfg.has("factions") and cfg.has("damage_scale") and cfg.has("search_radius") and cfg.has("leash_radius") and cfg.has("min_start_distance") and cfg.has("player_watch_radius") and cfg.has("player_notice_radius") and cfg.has("encounter_health_floor") and FileAccess.file_exists("res://data/infighting.json"), "Infighting rules (hostile pairs, radii, damage scale, notice radius, encounter health floor) live in data/infighting.json")
	if manager == null:
		return
	check(manager.pairings == 0, "Calm opening: no brawl started during the load and opening checks")
	natural_brawl_tests(main, player, nav, manager)
	var beast_def := type_def("rust_hound")
	var raider_def := type_def("dust_reaver")
	var dt := 1.0 / 60.0

	# --- AC-5: no brawl starts within 45 m of the start, and none outside the player's sight ---
	var spot := find_brawl_spot(main)
	var tangent := Vector2(-spot.y, spot.x).normalized()
	var start_radius := 40.0
	var near_center := spot.normalized() * start_radius
	var near_dir := -near_center.normalized()
	var near_tangent := Vector2(-near_center.y, near_center.x).normalized()
	var saved_killed: Array = (Game.state().get("killed") as Array).duplicate() if Game.state() else []
	var saved_quests_active: Dictionary = {}
	var saved_quests_done: Array = []
	var saved_progression_xp := 0
	var prog := root.get_node_or_null("Progression")
	if prog:
		saved_progression_xp = int(prog.get("xp"))
	var qs: Variant = Game.state().get("quests") if Game.state() else null
	if qs != null:
		saved_quests_active = (qs.get("active") as Dictionary).duplicate(true)
		saved_quests_done = (qs.get("done") as Array).duplicate()

	player.global_position = terrain_point(main, (near_center + near_dir * 27.5).x, (near_center + near_dir * 27.5).y)
	Game.vitals().reset()
	var near_beast := spawn_live_actor(main, player, nav, beast_def, "infight_near_beast#0", near_center - near_tangent * 3.0)
	var near_raider := spawn_live_actor(main, player, nav, raider_def, "infight_near_raider#0", near_center + near_tangent * 3.0)
	for tick in 180:
		sim_step(nav, manager, [near_beast, near_raider], dt)
	check(not near_beast.has_rival() and not near_raider.has_rival() and near_beast.health == near_beast.max_health and near_raider.health == near_raider.max_health, "AC-5: no brawl starts within 45 m of the start (%s, %s)" % [near_beast.state, near_raider.state])
	free_actors([near_beast, near_raider])

	player.global_position = terrain_point(main, 0.0, 0.0)
	var far_beast := spawn_live_actor(main, player, nav, beast_def, "infight_far_beast#0", spot - tangent * 3.0)
	var far_raider := spawn_live_actor(main, player, nav, raider_def, "infight_far_raider#0", spot + tangent * 3.0)
	for tick in 180:
		sim_step(nav, manager, [far_beast, far_raider], dt)
	check(not far_beast.has_rival() and not far_raider.has_rival() and far_beast.health == far_beast.max_health and far_raider.health == far_raider.max_health, "AC-5: no brawl resolves far from the player (watch radius)")
	free_actors([far_beast, far_raider])

	# --- AC-1: beast and raider within sight, player outside their sight, brawl with telegraphed attacks ---
	var player_pos := spot + (-spot.normalized()) * 27.5
	player.global_position = terrain_point(main, player_pos.x, player_pos.y)
	Game.vitals().reset()
	var player_health_before := Game.vitals().health
	var beast := spawn_live_actor(main, player, nav, beast_def, "infight_beast#0", spot - tangent * 3.0)
	var raider := spawn_live_actor(main, player, nav, raider_def, "infight_raider#0", spot + tangent * 3.0)
	var actors := [beast, raider]
	var paired := false
	var telegraph_seen := false
	var beast_hit_raider := false
	var raider_hit_beast := false
	var damage_ok := true
	var detail := ""
	var windup_start := {beast: -100.0, raider: -100.0}
	var windup_len := {beast: 0.0, raider: 0.0}
	var prev_state := {beast: beast.state, raider: raider.state}
	var prev_health := {beast: beast.health, raider: raider.health}
	var sim_time := 0.0
	for tick in 2400:
		sim_step(nav, manager, actors, dt)
		sim_time += dt
		if beast.rival == raider and raider.rival == beast:
			paired = true
		for actor in actors:
			var st: String = actor.state
			if st == "windup" and prev_state[actor] != "windup":
				windup_start[actor] = sim_time
				windup_len[actor] = actor.windup_duration()
			if st == "windup" and actor.active_telegraph != null and is_instance_valid(actor.active_telegraph):
				telegraph_seen = true
		if raider.health < float(prev_health[raider]) - 0.0001:
			var started := float(windup_start.get(beast, -100.0))
			var duration := float(windup_len.get(beast, 0.0))
			if duration < 0.35 or sim_time - started < duration - 0.02 or beast.state not in ["attack", "recover"]:
				damage_ok = false
				detail += "%s hit after %.2fs of %.2fs windup (state %s);" % [beast.spawn_uid, sim_time - started, duration, beast.state]
			beast_hit_raider = true
		if beast.health < float(prev_health[beast]) - 0.0001:
			var started := float(windup_start.get(raider, -100.0))
			var duration := float(windup_len.get(raider, 0.0))
			if duration < 0.35 or sim_time - started < duration - 0.02 or raider.state not in ["attack", "recover"]:
				damage_ok = false
				detail += "%s hit after %.2fs of %.2fs windup (state %s);" % [raider.spawn_uid, sim_time - started, duration, raider.state]
			raider_hit_beast = true
		prev_state[beast] = beast.state
		prev_state[raider] = raider.state
		prev_health[beast] = beast.health
		prev_health[raider] = raider.health
		if paired and telegraph_seen and beast_hit_raider and raider_hit_beast:
			break
	check(paired, "AC-1: idle beast and raider within sight pair up to brawl (%s vs %s)" % [beast.spawn_uid, raider.spawn_uid])
	check(telegraph_seen, "AC-1: brawl attacks show a visible windup telegraph")
	check(beast_hit_raider and raider_hit_beast and damage_ok, "AC-1: both sides land damage on each other with normal telegraphed attacks%s" % ((" " + detail) if detail != "" else ""))
	check(Game.vitals().health == player_health_before and not beast.player_damaged and not raider.player_damaged, "AC-1: brawling enemies ignore the player while unengaged")
	check(beast.health > 0 and raider.health > 0 and beast.state != "dead" and raider.state != "dead", "AC-1: brawl resolved a few hits without ending the fight")
	# Player hits one: it turns to the player, bond breaks.
	beast.take_hit(1.0, player.global_position, Vector3.ZERO)
	check(beast.player_damaged and beast.rival == null and raider.rival == null, "AC-1: hitting one brawler breaks the brawl bond")
	for tick in 12:
		sim_step(nav, manager, actors, dt)
	var to_player := player.global_position - beast.global_position
	to_player.y = 0.0
	check(beast.target_node() == player and beast.state in ["alert", "chase"] and to_player.length_squared() > 0.001 and beast.attack_direction.dot(to_player.normalized()) > 0.5, "AC-1: the hit brawler turns to the player (%s)" % beast.state)
	raider.take_hit(1.0, player.global_position, Vector3.ZERO)
	for tick in 12:
		sim_step(nav, manager, actors, dt)
	var raider_to_player := player.global_position - raider.global_position
	raider_to_player.y = 0.0
	check(raider.player_damaged and raider.target_node() == player and raider.state in ["alert", "chase"] and raider_to_player.length_squared() > 0.001 and raider.attack_direction.dot(raider_to_player.normalized()) > 0.5, "AC-1: the other brawler turned to the player once engaged (%s)" % raider.state)
	free_actors(actors)
	Game.vitals().reset()

	# --- Amendment 2: walking into a brawl makes both brawlers drop it and turn to the player ---
	player.global_position = terrain_point(main, player_pos.x, player_pos.y)
	Game.vitals().reset()
	var notice_health_before := Game.vitals().health
	var notice_beast := spawn_live_actor(main, player, nav, beast_def, "infight_notice_beast#0", spot - tangent * 3.0)
	var notice_raider := spawn_live_actor(main, player, nav, raider_def, "infight_notice_raider#0", spot + tangent * 3.0)
	var notice_pair := [notice_beast, notice_raider]
	var notice_paired := false
	for tick in 240:
		sim_step(nav, manager, notice_pair, dt)
		if notice_beast.rival == notice_raider and notice_raider.rival == notice_beast:
			notice_paired = true
			break
	var notice_radius := Infighting.player_notice_radius()
	var mid := (notice_beast.global_position + notice_raider.global_position) * 0.5
	player.global_position = terrain_point(main, mid.x, mid.z)
	for tick in 3:
		sim_step(nav, manager, notice_pair, dt)
	var notice_to_player_b := player.global_position - notice_beast.global_position
	notice_to_player_b.y = 0.0
	var notice_to_player_r := player.global_position - notice_raider.global_position
	notice_to_player_r.y = 0.0
	var notice_ok: bool = notice_beast.rival == null and notice_raider.rival == null and notice_beast.target_node() == player and notice_raider.target_node() == player and notice_beast.state in ["alert", "chase"] and notice_raider.state in ["alert", "chase"] and notice_to_player_b.length_squared() > 0.001 and notice_to_player_r.length_squared() > 0.001 and notice_beast.attack_direction.dot(notice_to_player_b.normalized()) > 0.5 and notice_raider.attack_direction.dot(notice_to_player_r.normalized()) > 0.5
	check(notice_paired and notice_radius <= 6.0 and notice_ok and not notice_beast.player_damaged and not notice_raider.player_damaged and Game.vitals().health == notice_health_before, "Amendment 2: walking within %.1f m of a brawl makes both brawlers drop it and turn to the player" % notice_radius)
	free_actors(notice_pair)
	Game.vitals().reset()

	# --- AC-2: constructs, beast kings, bosses and story-spawned enemies stay out unless hit ---
	var player_watch := spot + (-spot.normalized()) * 27.5
	player.global_position = terrain_point(main, player_watch.x, player_watch.y)
	var immune_ids := ["scrap_sentinel", "mistsea_ray", "hollow_antler_king", "bell_warden"]
	for immune_id in immune_ids:
		var immune_def := type_def(immune_id)
		var immune_actor := spawn_live_actor(main, player, nav, immune_def, "infight_immune_%s#0" % immune_id, spot)
		var partner := spawn_live_actor(main, player, nav, raider_def, "infight_immune_partner_%s#0" % immune_id, spot + tangent * 3.0)
		for tick in 90:
			sim_step(nav, manager, [immune_actor, partner], dt)
		check(not immune_actor.has_rival() and not partner.has_rival() and immune_actor.rival == null and partner.rival == null and not immune_actor.player_damaged, "AC-2: %s stays out of brawls" % immune_id)
		free_actors([immune_actor, partner])
	# A construct next to a real beast/raider brawl stays out.
	var brawl_beast := spawn_live_actor(main, player, nav, beast_def, "infight_trio_beast#0", spot - tangent * 3.0)
	var brawl_raider := spawn_live_actor(main, player, nav, raider_def, "infight_trio_raider#0", spot + tangent * 3.0)
	var construct := spawn_live_actor(main, player, nav, type_def("scrap_sentinel"), "infight_trio_construct#0", spot)
	for tick in 120:
		sim_step(nav, manager, [brawl_beast, brawl_raider, construct], dt)
	check(brawl_beast.rival == brawl_raider and brawl_raider.rival == brawl_beast and construct.rival == null and construct.state in ["idle", "patrol"] and construct.health == construct.max_health, "AC-2: a construct beside a beast/raider brawl stays out")
	construct.take_hit(1.0, player.global_position, Vector3.ZERO)
	check(construct.player_damaged and construct.target_node() == player and construct.state in ["alert", "chase"], "AC-2: an immune enemy still turns on the player when hit")
	free_actors([brawl_beast, brawl_raider, construct])

	# --- AC-3: enemy-caused death gives no loot, XP, quest progress, camp reward or cache ---
	var probes := {}
	var qs_node: Variant = Game.state().get("quests") if Game.state() else null
	var probe_def := {"id": "q_infight_probe", "steps": [{"type": "kill", "target": "dust_reaver", "count": 3}], "reward": {"caps": 0, "items": []}}
	if qs_node != null:
		(qs_node.get("active") as Dictionary).clear()
		(qs_node.get("defs") as Dictionary)["q_infight_probe"] = probe_def
		(qs_node.get("active") as Dictionary)["q_infight_probe"] = {"step": 0, "progress": 0}
	var xp_before := int(prog.get("xp")) if prog else 0
	var pickups_before := get_nodes_in_group("pickup").size()
	var loot_def := raider_def.duplicate(true)
	loot_def.loot = [{"id": "box_of_screws", "chance": 1.0, "count": [1, 1]}]
	var before_uids := _enemy_before_ids(main)
	var victim := spawn_live_actor(main, player, nav, loot_def, "infight_uncred#0", spot - tangent * 3.0)
	var attacker := spawn_live_actor(main, player, nav, beast_def, "infight_uncred_att#0", spot + tangent * 3.0)
	var died_count := [0]
	victim.died.connect(func(_e): died_count[0] += 1)
	victim.take_hit_from_enemy(attacker, 99999.0, attacker.global_position)
	check(victim.state == "dead" and victim.uncredited_death and not victim.player_damaged and died_count[0] == 0, "AC-3: an enemy killed by another enemy dies uncredited (no died signal)")
	check(get_nodes_in_group("pickup").size() == pickups_before, "AC-3: uncredited death drops no loot")
	check((int(prog.get("xp")) if prog else 0) == xp_before, "AC-3: uncredited death grants no XP")
	check(qs_node != null and int(((qs_node.get("active") as Dictionary)["q_infight_probe"] as Dictionary).get("progress", -1)) == 0, "AC-3: uncredited death gives no kill-quest progress")
	check(not ("infight_uncred#0" in (Game.state().get("killed") as Array)), "AC-3: an enemy-caused death is NOT written to the kill ledger (it returns on load)")
	# The player's own later kill counts.
	var own_victim := spawn_live_actor(main, player, nav, raider_def, "infight_own_kill#0", spot + tangent * 6.0)
	own_victim.data.loot = []
	own_victim.take_hit(99999.0, player.global_position)
	check(qs_node != null and int(((qs_node.get("active") as Dictionary)["q_infight_probe"] as Dictionary).get("progress", -1)) == 1, "AC-3: the player's own later kills still count for the quest")
	check(int(prog.get("xp")) > xp_before if prog else true, "AC-3: the player's own kill still grants XP")
	if qs_node != null:
		(qs_node.get("active") as Dictionary).erase("q_infight_probe")
		(qs_node.get("defs") as Dictionary).erase("q_infight_probe")
	free_actors([victim, attacker, own_victim])
	_restore_enemies(main, before_uids)

	# --- AC-3: QuestSpawner tops active kill quests back up after an uncredited death ---
	var spawner := main.get_node_or_null("Enemies/QuestSpawner")
	check(spawner != null and qs_node != null, "AC-3: QuestSpawner and quest log are present")
	if spawner != null and qs_node != null:
		(qs_node.get("active") as Dictionary).clear()
		var alive_before := _alive_targets(main, "cinder_ghoul")
		var topup_def := {"id": "q_infight_topup", "steps": [{"type": "kill", "target": "cinder_ghoul", "count": alive_before + 2}], "reward": {"caps": 0, "items": []}}
		(qs_node.get("defs") as Dictionary)["q_infight_topup"] = topup_def
		(qs_node.get("active") as Dictionary)["q_infight_topup"] = {"step": 0, "progress": 0}
		var top_before := _enemy_before_ids(main)
		spawner.call("top_up")
		var required := alive_before + 3
		var fresh: Array = _enemy_new_nodes(main, top_before).filter(func(e): return str(e.get("enemy_id")) == "cinder_ghoul" and str(e.get("state")) != "dead")
		var top_def := type_def("dust_reaver")
		var top_att := spawn_live_actor(main, player, nav, top_def, "infight_topup_att#0", spot)
		var top_victim: WastelandEnemy = null
		for e in fresh:
			if is_instance_valid(e) and float(e.get("health")) > 0.0:
				top_victim = e as WastelandEnemy
				break
		check(fresh.size() >= 3 and _alive_targets(main, "cinder_ghoul") >= required, "AC-3: QuestSpawner supplies remaining+1 targets before the uncredited death (%d alive, need %d)" % [_alive_targets(main, "cinder_ghoul"), required])
		var victim_uid := ""
		if top_victim != null:
			victim_uid = top_victim.spawn_uid
			top_victim.take_hit_from_enemy(top_att, 999999.0, top_att.global_position)
		var alive_after := _alive_targets(main, "cinder_ghoul")
		check(top_victim != null and top_victim.state == "dead" and alive_after >= required and victim_uid != "" and not (victim_uid in (Game.state().get("killed") as Array)), "AC-3: after an uncredited quest-target death, at least remaining+1 targets are alive (%d alive, need %d) and the uid is not in the ledger" % [alive_after, required])
		check(int(((qs_node.get("active") as Dictionary)["q_infight_topup"] as Dictionary).get("progress", -1)) == 0, "AC-3: the topped-up kill quest did not advance from the enemy-caused death")
		(qs_node.get("active") as Dictionary).erase("q_infight_topup")
		(qs_node.get("defs") as Dictionary).erase("q_infight_topup")
		free_actors([top_att])
		_restore_enemies(main, top_before)

	# --- Amendment 1 / AC-3: encounter members can fight but can never die from enemy damage ---
	var enc := main.get_node_or_null("Encounters") as Encounters
	var camp_floor := Infighting.encounter_health_floor()
	var kind_floor_ok := {}
	var kind_att := spawn_live_actor(main, player, nav, beast_def, "infight_kind_att#0", spot)
	if enc != null:
		for rec_id in enc.records:
			var r: Dictionary = enc.records[rec_id]
			var kind := str(r.get("kind", ""))
			if kind not in ["camp", "dread", "ambush", "patrol"] or kind_floor_ok.has(kind):
				continue
			for e in r.get("enemies", []):
				if not is_instance_valid(e) or not e is WastelandEnemy:
					continue
				var m := e as WastelandEnemy
				if m.health <= 0.0 or m.state == "dead":
					continue
				var saved_hp := m.health
				var saved_proc := m.is_physics_processing()
				m.take_hit_from_enemy(kind_att, 999999.0, kind_att.global_position)
				kind_floor_ok[kind] = m.state != "dead" and m.health > 0.0 and m.health >= camp_floor - 0.001 and m.health <= saved_hp
				m.rival = null
				m.health = saved_hp
				m.player_damaged = false
				m.reaction = 0.0
				m.flash_time = 0.0
				if m.state != "idle":
					m.transition("idle")
				m.set_physics_process(saved_proc)
				break
	check(kind_floor_ok.get("camp", false) and kind_floor_ok.get("dread", false) and kind_floor_ok.get("ambush", false) and kind_floor_ok.get("patrol", false), "Amendment 1: members of every encounter kind (camp, dread, ambush, patrol) keep the health floor against enemy damage %s" % str(kind_floor_ok))
	free_actors([kind_att])
	player.global_position = terrain_point(main, 0.0, 0.0)

	var camp_records: Array = []
	if enc != null:
		for rec_id in enc.records:
			var r: Dictionary = enc.records[rec_id]
			if str(r.get("kind", "")) in ["camp", "dread"] and not bool(r.get("cleared", false)) and int(r.get("alive", 0)) >= 2:
				camp_records.append(r)
	check(camp_records.size() >= 1, "Amendment 1: at least one uncleared camp/dread with 2+ members exists")
	if not camp_records.is_empty():
		var rec: Dictionary = camp_records[0]
		var members: Array = (rec["enemies"] as Array).filter(func(e): return is_instance_valid(e) and float(e.get("health")) > 0.0 and str(e.get("state")) != "dead")
		var cache_v: Variant = rec.get("cache")
		var cache: SalvageCache = cache_v as SalvageCache if is_instance_valid(cache_v) else null
		var camp_start_alive := int(rec.get("alive", 0))
		var member_a: WastelandEnemy = members[0] as WastelandEnemy
		var camp_watch := open_point_near(main, member_a.global_position, 29.0)
		player.global_position = camp_watch
		Game.vitals().reset()
		var tank_def := type_def("pangolin")
		tank_def.health = 1500.0
		var camp_att := spawn_live_actor(main, player, nav, tank_def, "infight_camp_att#0", Vector2(member_a.global_position.x, member_a.global_position.z))
		var placed := place_brawl_partner(main, member_a, camp_att)
		member_a.engage_rival(camp_att)
		camp_att.engage_rival(member_a)
		var camp_pickups_before := get_nodes_in_group("pickup").size()
		var camp_died := [0]
		member_a.died.connect(func(_e): camp_died[0] += 1)
		var brawl_damage_seen := false
		var reached_floor := false
		for tick in 1500:
			sim_step(nav, manager, [member_a, camp_att], dt)
			if member_a.health < member_a.max_health - 0.001:
				brawl_damage_seen = true
			if member_a.health <= camp_floor + 0.001:
				reached_floor = true
			if not member_a.has_rival():
				break
		check(placed and brawl_damage_seen and member_a.health >= camp_floor - 0.001 and member_a.health > 0.0 and member_a.state != "dead" and camp_died[0] == 0, "Amendment 1: a camp member in a long brawl never dies from enemy damage (health %.2f, floor %.2f)" % [member_a.health, camp_floor])
		check(reached_floor, "Amendment 1: enemy damage is clamped at the encounter health floor (%.2f)" % camp_floor)
		check(int(rec.get("alive", -1)) == camp_start_alive and not bool(rec.get("cleared", false)) and cache != null and not cache.unlocked and get_nodes_in_group("pickup").size() == camp_pickups_before, "Amendment 1: after the long brawl the camp is still uncleared, its cache locked and no loot dropped")
		if member_a.rival != null:
			member_a._end_rival("idle")
		free_actors([camp_att])
		for e in rec["enemies"]:
			if is_instance_valid(e) and float(e.get("health")) > 0.0 and str(e.get("state")) != "dead":
				(e as WastelandEnemy).data.loot = []
				(e as WastelandEnemy).take_hit(999999.0, player.global_position)
		var cache_pickups_before := get_nodes_in_group("pickup").duplicate()
		var opened := false
		if cache != null:
			opened = cache.open(main, main.get_node("Terrain") as Terrain3D)
		check(int(rec.get("alive", -1)) == 0 and bool(rec.get("cleared", false)) and cache != null and cache.unlocked and opened and cache.is_open, "Amendment 1: the camp cache is still obtainable and clears for the player after the long brawl")
		for p in get_nodes_in_group("pickup"):
			if not p in cache_pickups_before:
				p.free()
	# A second camp's garrison survives lethal enemy damage untouched in the encounter counters.
	if camp_records.size() >= 2:
		var rec2: Dictionary = camp_records[1]
		var cache2_v: Variant = rec2.get("cache")
		var cache2: SalvageCache = cache2_v as SalvageCache if is_instance_valid(cache2_v) else null
		var camp2_att := spawn_live_actor(main, player, nav, beast_def, "infight_camp_att2#0", spot)
		var camp2_start_alive := int(rec2.get("alive", 0))
		var camp2_ok := true
		for e in rec2["enemies"]:
			if is_instance_valid(e) and float(e.get("health")) > 0.0 and str(e.get("state")) != "dead":
				var m2 := e as WastelandEnemy
				m2.take_hit_from_enemy(camp2_att, 999999.0, camp2_att.global_position)
				m2.take_hit_from_enemy(camp2_att, 999999.0, camp2_att.global_position)
				if m2.health < camp_floor - 0.001 or m2.health <= 0.0 or m2.state == "dead":
					camp2_ok = false
		check(camp2_ok and int(rec2.get("alive", -1)) == camp2_start_alive and not bool(rec2.get("cleared", false)) and cache2 != null and not cache2.unlocked, "Amendment 1: lethal enemy damage leaves every camp member alive at the floor; no clear, unlock or ledger write")
		free_actors([camp2_att])

	# --- AC-4: an enemy the player damaged gives full credit whoever lands the last hit ---
	if qs_node != null:
		(qs_node.get("defs") as Dictionary)["q_infight_credit"] = probe_def
		(qs_node.get("active") as Dictionary)["q_infight_credit"] = {"step": 0, "progress": 0}
	var credit_before := _enemy_before_ids(main)
	var credit_xp_before := int(prog.get("xp")) if prog else 0
	var credit_pickups_before := get_nodes_in_group("pickup").size()
	var credit_victim := spawn_live_actor(main, player, nav, loot_def, "infight_credited#0", spot - tangent * 3.0)
	var credit_att := spawn_live_actor(main, player, nav, beast_def, "infight_credited_att#0", spot + tangent * 3.0)
	var credit_died := [0]
	credit_victim.died.connect(func(_e): credit_died[0] += 1)
	credit_victim.take_hit(1.0, player.global_position, Vector3.ZERO)
	check(credit_victim.player_damaged and credit_victim.health > 0.0, "AC-4: player damage marks the enemy as the player's")
	credit_victim.take_hit_from_enemy(credit_att, 999999.0, credit_att.global_position)
	check(credit_died[0] == 1 and credit_victim.state == "dead" and not credit_victim.uncredited_death, "AC-4: the rival landing the last hit still emits the credited died signal")
	check(get_nodes_in_group("pickup").size() == credit_pickups_before + 1, "AC-4: full credit drops loot")
	check((int(prog.get("xp")) if prog else 0) > credit_xp_before, "AC-4: full credit grants kill XP")
	check(qs_node != null and int(((qs_node.get("active") as Dictionary)["q_infight_credit"] as Dictionary).get("progress", -1)) == 1, "AC-4: full credit advances the kill quest")
	check("infight_credited#0" in (Game.state().get("killed") as Array), "AC-4: full credit records the kill in the world ledger")
	if qs_node != null:
		(qs_node.get("active") as Dictionary).erase("q_infight_credit")
		(qs_node.get("defs") as Dictionary).erase("q_infight_credit")
	free_actors([credit_victim, credit_att])
	_restore_enemies(main, credit_before)

	# --- AC-6: target search is staggered and stays under 0.5 ms per frame ---
	if manager != null:
		player.global_position = Vector3.ZERO
		for e in get_nodes_in_group("enemy"):
			if e is WastelandEnemy and main.is_ancestor_of(e):
				(e as Node).set_physics_process(true)
		var scans_before := manager.scans
		var ticks := 180
		var started := Time.get_ticks_usec()
		for tick in ticks:
			manager._physics_process(dt)
		var elapsed_ms := float(Time.get_ticks_usec() - started) / 1000.0
		var per_frame_ms := elapsed_ms / float(ticks)
		var scans_done := manager.scans - scans_before
		for e in get_nodes_in_group("enemy"):
			if e is WastelandEnemy and main.is_ancestor_of(e):
				(e as Node).set_physics_process(false)
		var spawned := get_nodes_in_group("enemy").filter(func(e): return main.is_ancestor_of(e) and e is WastelandEnemy and bool(e.get("visible")) and e.process_mode != Node.PROCESS_MODE_DISABLED)
		check(scans_done <= ticks and per_frame_ms <= 0.5, "AC-6: Infighting target search is staggered at most one scan per frame (%.3f ms/frame, %d scans in %d frames, %d enemies)" % [per_frame_ms, scans_done, ticks, spawned.size()])
		var all_staggered := true
		for e in spawned:
			if float(e.get("infight_next_scan")) <= 0.0:
				all_staggered = false
		check(spawned.size() > 2 and all_staggered, "AC-6: every far enemy gets its own staggered scan slot")

	# Restore the state the rest of the suite expects.
	if qs_node != null:
		(qs_node.get("active") as Dictionary).clear()
		(qs_node.get("active") as Dictionary).merge(saved_quests_active, true)
		(qs_node.get("done") as Array).clear()
		(qs_node.get("done") as Array).append_array(saved_quests_done)
		(qs_node.get("defs") as Dictionary).erase("q_infight_probe")
		(qs_node.get("defs") as Dictionary).erase("q_infight_topup")
		(qs_node.get("defs") as Dictionary).erase("q_infight_credit")
	if Game.state() != null:
		var killed_now: Array = Game.state().get("killed") as Array
		killed_now.clear()
		killed_now.append_array(saved_killed)
	if prog:
		prog.set("xp", saved_progression_xp)
	player.global_position = terrain_point(main, 0.0, 0.0)
	Game.vitals().reset()
	await frames(1)

func infight_save_load_test(main: Node3D) -> Node3D:
	var gs := Game.state()
	var player := main.get_node("Player") as CharacterBody3D
	player.set_physics_process(false)
	if gs == null:
		check(false, "Amendment 1: GameState is present for save/load")
		return main
	var nav := main.get_node("Enemies/Navigation") as EnemyNavigation
	if gs.get("world") != main:
		gs.call("attach_world", main)
		await frames(2)
	var victim: WastelandEnemy = null
	for node in main.get_node("Enemies").get_children():
		if not node is WastelandEnemy:
			continue
		var candidate := node as WastelandEnemy
		if candidate.health > 0.0 and candidate.state != "dead" and candidate.visible and candidate.spawn_uid.begins_with("planned_") and not Infighting.is_encounter_member(candidate):
			victim = candidate
			break
	if victim == null:
		check(false, "Amendment 1: a planned world enemy exists for the save/load return check")
		return main
	var uid := victim.spawn_uid
	victim.data.loot = [{"id": "box_of_screws", "chance": 1.0, "count": [1, 1]}]
	var at := Vector2(victim.global_position.x, victim.global_position.z)
	var attacker := spawn_live_actor(main, player, nav, type_def("rust_hound"), "infight_saveatt#0", at + Vector2(2.0, 0.0))
	victim.take_hit_from_enemy(attacker, 99999.0, attacker.global_position)
	check(victim.state == "dead" and victim.uncredited_death and not (uid in (gs.get("killed") as Array)), "Amendment 1: an enemy-caused death is uncredited and NOT written to the kill ledger")
	free_actors([attacker])
	var slot := "infight_load_probe"
	var saved: bool = gs.save_game(slot)
	var path: String = gs.save_path(slot)
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if saved else null
	check(saved and parsed is Dictionary and not (uid in (parsed as Dictionary).get("killed", [])) and gs.check_save(parsed) == "", "Amendment 1: save after an enemy-caused death succeeds, validates and does not remember the dead brawler")
	var got := [false]
	var cb := func(s): got[0] = (s == slot)
	gs.loaded.connect(cb, CONNECT_ONE_SHOT)
	var load_ok: bool = gs.load_game(slot)
	for i in 600:
		if got[0]:
			break
		await process_frame
	await frames(4)
	var new_main := current_scene as Node3D
	var returned := false
	for n in get_nodes_in_group("enemy"):
		if str(n.get("spawn_uid")) == uid and float(n.get("health")) > 0.0 and str(n.get("state")) != "dead":
			returned = true
	var has_manager := false
	if new_main != null and is_instance_valid(new_main):
		has_manager = new_main.get_node_or_null("Enemies/Infighting") is Infighting
	check(load_ok and got[0] and new_main != null and returned and has_manager, "Amendment 1: load after an enemy-caused death brings the dead brawler back and installs Infighting (load=%s got=%s back=%s mgr=%s)" % [str(load_ok), str(got[0]), str(returned), str(has_manager)])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path.get_basename() + ".encounters.json"))
	return new_main

func brawl_showcase(main: Node3D) -> void:
	await frames(3)
	var loading := main.get_node_or_null("Loading")
	if loading:
		loading.free()
	for layer in main.find_children("*", "CanvasLayer", true, false):
		layer.visible = false
	var dir := output_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	var player := main.get_node("Player") as CharacterBody3D
	player.set_physics_process(false)
	var player_model := player.get_node_or_null("Model") as Node3D
	if player_model:
		player_model.visible = false
	var rig := player.get_node_or_null("CameraRig")
	if rig:
		rig.set_process(false)
	var camera := root.get_viewport().get_camera_3d()
	camera.reparent(main, true)
	camera.top_level = true
	for enemy in get_nodes_in_group("enemy"):
		enemy.visible = false
		enemy.set_physics_process(false)
	var terrain := main.get_node("Terrain") as Terrain3D
	var nav := main.get_node("Enemies/Navigation") as EnemyNavigation
	var center := Vector2(0.0, -3.0)
	player.global_position = terrain_point(main, 0.0, 26.0)
	Game.vitals().reset()
	var beast := spawn_live_actor(main, player, nav, type_def("slagtusk"), "brawl_showcase_beast#0", center - Vector2(2.4, 0.0))
	var raider := spawn_live_actor(main, player, nav, type_def("dust_reaver"), "brawl_showcase_raider#0", center + Vector2(2.4, 0.0))
	beast.engage_rival(raider)
	raider.engage_rival(beast)
	var follow := func() -> void:
		var mid := (beast.global_position + raider.global_position) * 0.5
		var ground := float(terrain.data.get_height(mid)) if terrain and terrain.data else mid.y
		camera.global_position = Vector3(mid.x + 2.2, ground + 2.4, mid.z + 6.4)
		camera.look_at(Vector3(mid.x, ground + 1.15, mid.z))
		camera.reset_physics_interpolation()
	follow.call()
	await frames(4)
	var saved_windup := false
	for i in 420:
		await frames(1)
		follow.call()
		if not saved_windup and (beast.state == "windup" or raider.state == "windup") and (beast.active_telegraph != null or raider.active_telegraph != null):
			for k in 3:
				await process_frame
			root.get_viewport().get_texture().get_image().save_png(dir.path_join("brawl_windup.png"))
			saved_windup = true
		if i > 20 and (beast.state in ["attack", "recover"] or raider.state in ["attack", "recover"]):
			break
	follow.call()
	for k in 3:
		await process_frame
	root.get_viewport().get_texture().get_image().save_png(dir.path_join("brawl.png"))
	print("brawl showcase saved to %s (windup=%s)" % [dir, str(saved_windup)])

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
