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
	func take_hit(amount: float, _from: Vector3, force := Vector3.ZERO) -> void:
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
	var enemies := get_nodes_in_group("enemy")
	check(enemies.size() >= 20, "All data-driven groups spawn (%d enemies)" % enemies.size())
	var valid := true
	for enemy in enemies:
		valid = valid and Spawner.valid_location(Vector2(enemy.position.x, enemy.position.z), main.ruin_rects, Vector2.ZERO)
	check(valid, "Enemies spawn inside walls, outside ruins/props, >=20 m from start")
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
	await frames(60)
	check(subject.health == 20, "Player hit arc excludes enemy behind player")
	subject.global_position.z = -0.8
	combat.begin_attack("light")
	await frames(60)
	var expected_health := 20.0 - float(Game.inventory().equipped_item("weapon").stats.damage)
	check(subject.health == expected_health, "Light attack uses equipped weapon damage from the current item table")
	check(hitstop_seen[0] and player.is_physics_processing(), "Hitstop freezes player on hit and restores physics afterward")
	var press := InputEventAction.new()
	press.action = "attack"
	press.pressed = true
	combat._input(press)
	await frames(23)
	check(combat.pending.is_empty() and subject.health == expected_health, "Holding attack does not fire before 0.4 seconds")
	await frames(3)
	check(combat.pending == "heavy", "Holding attack 0.4 seconds starts a heavy windup")
	await frames(40)
	check(subject.health == 0 and subject.state == "dead", "Player heavy attack kills enemy with equipped weapon")
	check(get_nodes_in_group("pickup").size() == loot_before + 1, "Death rolls loot once through Pickup.create")
	subject.take_hit(999, Vector3.ZERO)
	check(get_nodes_in_group("pickup").size() == loot_before + 1, "Repeated damage cannot duplicate death loot")
	player.set_physics_process(false)
	await behaviour_tests(main, player, nav)
	await elite_tests(main, player, nav)
	await moveset_tests(main, player, nav)
	# All enemies run for the performance comparison, with identical rendering.
	player.global_position = Vector3.ZERO
	Game.vitals().reset()
	var baseline := await measure_physics(enemies, false)
	var active := await measure_physics(enemies, true)
	print("Enemy physics overhead: %.3f ms (off %.3f / on %.3f)" % [active - baseline, baseline, active])
	check(active - baseline <= 1.5, "All spawned enemies add <=1.5 ms physics time")
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	main.queue_free()
	await frames(2)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func measure_physics(enemies: Array[Node], active: bool) -> float:
	for enemy in enemies:
		enemy.set_physics_process(active)
	await frames(90)
	var total := 0.0
	for i in 60:
		await frames(1)
		total += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000
	return total / 60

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

func profile_enemies(main: Node3D) -> void:
	var player := main.get_node("Player")
	player.set_physics_process(false)
	player.invulnerable = true
	var enemies := get_nodes_in_group("enemy")
	await frames(120)
	var baseline := await measure_physics(enemies, false)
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
