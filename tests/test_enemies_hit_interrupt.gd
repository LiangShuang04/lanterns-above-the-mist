extends SceneTree
## Hit-interrupt rules for player hits (Amendment 2 + 3):
## light hit interrupts a windup only in its first third; heavy hit (damage >= heavy_fraction
## of max health or force length >= heavy_force) cancels windup/attack/recover; boss light
## hits never cancel; shield-blocked counts as light; brawlers break the bond and turn;
## projectiles can still hit an interposed player; the death bark is never suppressed.
## Run: godot --headless --path . --script res://tests/test_enemies_hit_interrupt.gd

const DT := 1.0 / 60.0

var failures := 0
var main: Node3D
var player: CharacterBody3D
var nav: EnemyNavigation

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120).timeout.connect(func():
		push_error("Hit interrupt tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func terrain_point(x: float, z: float) -> Vector3:
	var terrain := main.get_node("Terrain") as Terrain3D
	var at := Vector3(x, 0, z)
	at.y = terrain.data.get_height(at) + 0.05
	return at

func type_def(id: String) -> Dictionary:
	for entry in Spawner.definitions():
		if entry is Dictionary and str((entry as Dictionary).get("id", "")) == id:
			return (entry as Dictionary).duplicate(true)
	return {}

func spawn_actor(id: String, uid: String, at: Vector3) -> WastelandEnemy:
	var def := type_def(id)
	var script := Spawner.enemy_script(id)
	var actor := script.new() as WastelandEnemy
	actor.configure(def, uid, player, nav)
	main.get_node("Enemies").add_child(actor)
	actor.global_position = at
	actor.home = at
	actor.set_physics_process(false)
	actor.can_see_player = true
	actor.sense_clock = 999.0
	actor.last_seen = 0.0
	actor.cooldown = 0.0
	return actor

func free_actor(actor: WastelandEnemy) -> void:
	if actor == null or not is_instance_valid(actor):
		return
	if actor.active_telegraph != null and is_instance_valid(actor.active_telegraph):
		actor.active_telegraph.free()
	actor.free()

func step_actor(actor: WastelandEnemy, ticks: int) -> void:
	for i in ticks:
		nav.path_queries = 0
		nav.sight_queries = 0
		actor._physics_process(DT)

func setup_attack(enemy_id: String, attack_name: String, uid: String, shield := 0.0) -> Dictionary:
	player.set_physics_process(false)
	player.invulnerable = false
	Game.vitals().reset()
	var actor := spawn_actor(enemy_id, uid, terrain_point(0, 0))
	actor.shield = shield
	var attack := actor.attack_data(attack_name)
	var reach := float(attack.get("range", 2.0))
	var stand := clampf(reach * 0.5, 1.0, 3.0)
	player.global_position = terrain_point(0, -stand)
	actor.rival = null
	actor.can_see_rival = false
	var started := actor.begin_attack(attack_name)
	actor.attack_direction = (player.global_position - actor.global_position).normalized()
	actor.attack_direction.y = 0.0
	actor.attack_direction = actor.attack_direction.normalized()
	return {"actor": actor, "started": started, "windup": actor.windup_duration(), "active": actor.active_duration()}

func run_attack_hit(enemy_id: String, attack_name: String, uid: String, damage: float, force: Vector3, share := 0.6, shield := 0.0) -> Dictionary:
	var setup := setup_attack(enemy_id, attack_name, uid, shield)
	var actor: WastelandEnemy = setup.actor
	var windup: float = setup.windup
	var active: float = setup.active
	var before_health := Game.vitals().health
	var actor_before := actor.health
	var elapsed := int(ceil(windup * share * 60.0))
	step_actor(actor, elapsed)
	var state_before_hit := actor.state
	actor.take_hit(damage, player.global_position, force)
	var state_after_hit := actor.state
	var took_damage := actor.health < actor_before
	var total := int(ceil((windup + active + 0.2) * 60.0))
	step_actor(actor, maxi(total - elapsed, 0))
	var result := {
		"hit_landed": Game.vitals().health < before_health - 0.001,
		"state_before": state_before_hit,
		"state_after": state_after_hit,
		"took_damage": took_damage,
		"resolved": actor.attack_resolved,
		"shield_after": actor.shield,
		"final_state": actor.state,
		"final_health": Game.vitals().health,
		"before_health": before_health,
		"actor_dist": actor.global_position.distance_to(player.global_position),
		"actor_pos": actor.global_position,
		"player_pos": player.global_position,
	}
	free_actor(actor)
	Game.vitals().reset()
	return result

func _run() -> void:
	if Game.state():
		Game.state().set_physics_process(false)
	Game.inventory().clear()
	Game.vitals().reset()
	main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	player = main.get_node("Player") as CharacterBody3D
	var container := main.get_node("Enemies")
	nav = container.get_node("Navigation") as EnemyNavigation
	await frames(4)
	for enemy in get_nodes_in_group("enemy"):
		enemy.set_physics_process(false)
	player.set_physics_process(false)

	# 1) FIRST TEST (fails before the fix): light hit after the first third of windup
	#    must not cancel the attack; it still lands.
	var light := run_attack_hit("scrap_sentinel", "plinth_stamp", "hi_light_late#0", 9.0, Vector3.ZERO, 0.6)
	check(str(light.state_before) == "windup" and str(light.state_after) == "windup" and bool(light.took_damage) and bool(light.hit_landed), "light hit after the first third keeps the windup going and the blow still lands (state %s -> %s, took=%s, landed=%s)" % [str(light.state_before), str(light.state_after), str(light.took_damage), str(light.hit_landed)])

	# 2) Light hit during the first third of windup cancels it.
	var light_early := run_attack_hit("scrap_sentinel", "plinth_stamp", "hi_light_early#0", 9.0, Vector3.ZERO, 0.15)
	check(str(light_early.state_before) == "windup" and str(light_early.state_after) != "windup" and not bool(light_early.hit_landed), "light hit in the first third of windup cancels it (state %s -> %s, landed=%s)" % [str(light_early.state_before), str(light_early.state_after), str(light_early.hit_landed)])

	# 3) Light hit during attack carries on and resolves.
	var light_attack := run_attack_hit("scrap_sentinel", "plinth_stamp", "hi_light_attack#0", 9.0, Vector3.ZERO, 1.0)
	check(str(light_attack.state_before) == "attack" and str(light_attack.state_after) == "attack" and bool(light_attack.hit_landed), "light hit during attack does not cancel it and the blow lands (state %s -> %s, landed=%s)" % [str(light_attack.state_before), str(light_attack.state_after), str(light_attack.hit_landed)])

	# 4) Heavy hit by damage cancels a windup after the first third.
	var heavy_damage := run_attack_hit("scrap_sentinel", "plinth_stamp", "hi_heavy_dmg#0", 20.0, Vector3(0, 0, 1.0), 0.6)
	check(str(heavy_damage.state_before) == "windup" and str(heavy_damage.state_after) != "windup", "heavy hit (damage >= 15%% of max health) cancels the windup after the first third (state %s -> %s)" % [str(heavy_damage.state_before), str(heavy_damage.state_after)])

	# 5) Heavy hit by force cancels a windup after the first third.
	var heavy_force := run_attack_hit("scrap_sentinel", "plinth_stamp", "hi_heavy_force#0", 5.0, Vector3(0, 0, 9.0), 0.6)
	check(str(heavy_force.state_before) == "windup" and str(heavy_force.state_after) != "windup", "heavy hit (force >= heavy_force) cancels the windup after the first third (state %s -> %s)" % [str(heavy_force.state_before), str(heavy_force.state_after)])

	# 6) Heavy hit cancels during attack/recover.
	var heavy_attack := run_attack_hit("scrap_sentinel", "plinth_stamp", "hi_heavy_attack#0", 20.0, Vector3(0, 0, 1.0), 1.0)
	check(str(heavy_attack.state_before) == "attack" and str(heavy_attack.state_after) != "attack", "heavy hit cancels during attack (state %s -> %s)" % [str(heavy_attack.state_before), str(heavy_attack.state_after)])
	var recover_setup := setup_attack("scrap_sentinel", "plinth_stamp", "hi_heavy_recover#0")
	var recover_actor: WastelandEnemy = recover_setup.actor
	step_actor(recover_actor, int(ceil((float(recover_setup.windup) + float(recover_setup.active) + 0.05) * 60.0)))
	var recover_state := recover_actor.state
	recover_actor.take_hit(20.0, player.global_position, Vector3(0, 0, 1.0))
	check(recover_state == "recover" and recover_actor.state != "recover", "heavy hit cancels during recover (state %s -> %s)" % [recover_state, recover_actor.state])
	free_actor(recover_actor)
	Game.vitals().reset()

	# 7) Shield-blocked damage counts as light: huge damage + force after the first third carries on.
	var blocked := run_attack_hit("scrap_sentinel", "plinth_stamp", "hi_blocked#0", 100.0, Vector3(0, 0, 20.0), 0.6, 500.0)
	check(str(blocked.state_before) == "windup" and str(blocked.state_after) == "windup" and bool(blocked.hit_landed) and float(blocked.shield_after) < 500.0, "shield-blocked huge hit counts as light after the first third and the blow lands (state %s -> %s, shield=%.0f, landed=%s)" % [str(blocked.state_before), str(blocked.state_after), float(blocked.shield_after), str(blocked.hit_landed)])
	var blocked_early := run_attack_hit("scrap_sentinel", "plinth_stamp", "hi_blocked_early#0", 100.0, Vector3(0, 0, 20.0), 0.15, 500.0)
	check(str(blocked_early.state_before) == "windup" and str(blocked_early.state_after) != "windup" and not bool(blocked_early.hit_landed), "shield-blocked huge hit counts as light and cancels only in the first third (state %s -> %s, landed=%s)" % [str(blocked_early.state_before), str(blocked_early.state_after), str(blocked_early.hit_landed)])

	# 8) Boss light hits never cancel, even in the first third.
	var boss := run_attack_hit("bell_warden", "chain_slam", "hi_boss_light#0", 7.0, Vector3(0, 0, 2.0), 0.1)
	check(str(boss.state_before) == "windup" and str(boss.state_after) == "windup", "light hit on a boss never cancels the windup, even in the first third (state %s -> %s)" % [str(boss.state_before), str(boss.state_after)])

	# 9) Idle enemy still becomes alert on a light hit.
	var idle_actor := spawn_actor("dust_reaver", "hi_idle#0", terrain_point(6, 6))
	player.global_position = terrain_point(6, 2)
	var idle_before := idle_actor.state
	idle_actor.take_hit(9.0, player.global_position, Vector3(0, 0, 2.0))
	check(idle_before in ["idle", "patrol"] and idle_actor.state == "alert" and idle_actor.player_damaged, "idle enemy becomes alert on a light hit (state %s -> %s)" % [idle_before, idle_actor.state])
	free_actor(idle_actor)

	# 10) A brawler that had a rival breaks the bond and turns to the player.
	var beast := spawn_actor("rust_hound", "hi_bond_beast#0", terrain_point(0, 0))
	var raider := spawn_actor("dust_reaver", "hi_bond_raider#0", terrain_point(2, 0))
	player.global_position = terrain_point(0, -6)
	beast.engage_rival(raider)
	raider.engage_rival(beast)
	beast.begin_attack("plinth_stamp")
	var bond_before := beast.rival == raider and raider.rival == beast
	var to_player := (player.global_position - beast.global_position)
	to_player.y = 0.0
	to_player = to_player.normalized()
	beast.take_hit(5.0, player.global_position, Vector3(0, 0, 1.0))
	var facing := beast.attack_direction
	facing.y = 0.0
	var turned := facing.length_squared() > 0.01 and facing.normalized().dot(to_player) > 0.9
	check(bond_before and beast.rival == null and raider.rival == null and beast.state != "windup" and beast.state in ["alert", "chase"] and turned and raider.state == "idle", "brawler hit by the player breaks the bond, aborts its rival and turns to the player (bond=%s, states %s/%s, facing_dot=%.2f)" % [str(bond_before), beast.state, raider.state, facing.normalized().dot(to_player) if facing.length_squared() > 0.01 else 0.0])
	free_actor(beast)
	free_actor(raider)

	# 11) A projectile aimed at a rival still hurts an interposed player.
	player.set_physics_process(false)
	player.invulnerable = false
	Game.vitals().reset()
	player.global_position = terrain_point(-4, -4)
	var shooter := spawn_actor("dust_reaver", "hi_proj_shooter#0", terrain_point(-9, -4))
	var rival := spawn_actor("rust_hound", "hi_proj_rival#0", terrain_point(-4, -7))
	var debris := EnemyDebris.new()
	debris.damage = 15.0
	debris.player = player
	debris.target = rival
	debris.attacker = shooter
	debris.shooter = null
	main.get_node("Enemies").add_child(debris)
	debris.set_physics_process(false)
	debris.global_position = player.global_position + Vector3(0, 0.7, 2.0)
	debris.velocity = Vector3(0, 0, -160.0)
	await frames(1)
	var proj_before := Game.vitals().health
	debris._physics_process(DT)
	var proj_hurt := Game.vitals().health < proj_before - 0.001
	check(proj_hurt and (not is_instance_valid(debris) or debris.is_queued_for_deletion()), "projectile aimed at a brawl rival still damages an interposed player (health %.0f -> %.0f)" % [proj_before, Game.vitals().health])
	free_actor(shooter)
	free_actor(rival)
	Game.vitals().reset()

	# 12) The death bark is never suppressed.
	var barker := spawn_actor("rust_hound", "hi_bark_a#0", terrain_point(6, -6))
	var other := spawn_actor("dust_reaver", "hi_bark_b#0", terrain_point(8, -6))
	barker.engage_rival(other)
	other.engage_rival(barker)
	var heard: Array[String] = []
	barker.barked.connect(func(_e, text): heard.append(str(text)))
	barker.bark_clock = 0.0
	barker.bark_suppressed_until = 5.0
	barker.bark("hurt")
	var hurt_count := heard.size()
	barker.bark_clock = 0.0
	barker.bark_suppressed_until = 5.0
	barker.bark("death")
	check(hurt_count == 0 and heard.size() == 1 and heard[0] != "", "death bark is never suppressed (hurt=%d, death=%d)" % [hurt_count, heard.size()])
	free_actor(barker)
	free_actor(other)

	# 13) Tunables live in data (infighting.json).
	var cfg: Dictionary = Infighting.config()
	var heavy_fraction := float(cfg.get("heavy_fraction", -1.0))
	var heavy_force_data := float(cfg.get("heavy_force", -1.0))
	var share := float(cfg.get("windup_interrupt_share", -1.0))
	check(is_equal_approx(heavy_fraction, 0.15) and heavy_force_data > 0.0 and is_equal_approx(share, 0.333), "hit-interrupt tunables live in data/infighting.json (heavy_fraction %.3f, heavy_force %.2f, windup_interrupt_share %.3f)" % [heavy_fraction, heavy_force_data, share])
	# Normal light weapon hits (knockback <= 6.8, typical light damage on mid enemies) are light.
	var movesets: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/movesets.json"))
	var max_light_force := 0.0
	if movesets is Dictionary:
		for key in (movesets as Dictionary):
			var moveset: Variant = (movesets as Dictionary)[key]
			if moveset is Dictionary and (moveset as Dictionary).get("light") is Dictionary:
				max_light_force = maxf(max_light_force, float(((moveset as Dictionary).light as Dictionary).get("knockback", 0.0)))
	var normal_light := 9.0 < 0.15 * 120.0 and max_light_force < heavy_force_data
	check(normal_light, "normal light weapon hits are light (max light force %.2f < heavy_force %.2f, 9 dmg < 15%% of 120 hp)" % [max_light_force, heavy_force_data])

	main.queue_free()
	await frames(2)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
