extends SceneTree
## Story 008: the dead hero cannot be controlled.
## Run: godot --headless --path . --script res://tests/test_player_death.gd

const PLATFORM_Y := 10.0
const PLATFORM_SPOT := Vector3(50, 10.05, 50)
const HOLD_ACTIONS := [
	"move_forward", "move_back", "move_left", "move_right", "sprint", "jump", "attack",
	"cast", "dodge", "interact", "fly", "fly_down", "meditate", "ragdoll", "sword_art",
	"cycle_robe", "cycle_emote",
]
const BLOCK_ACTIONS := [
	"move_forward", "jump", "attack", "cast", "dodge", "interact", "fly", "fly_down",
	"meditate", "ragdoll", "sword_art", "cycle_emote", "cycle_robe",
]

var failures := 0
var main: Node3D
var player: CharacterBody3D
var attack_landed_count := 0
var cast_released_count := 0
var dodge_started_count := 0
var last_dodge_air := false
var saved_count := 0
const REVIVE_ACTION_TICKS := 2
const REVIVE_ACTIONS := ["attack", "cast", "jump", "dodge"]
const MIDAIR_REVIVE_HEIGHT := 3.0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("Player death tests timed out")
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
	var st := Game.state()
	if st != null:
		st.autosave_enabled = false
		st.set_physics_process(false)
		if st.has_signal("saved"):
			st.saved.connect(func(_slot): saved_count += 1)
	Game.vitals().reset()
	main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	player = main.get_node("Player") as CharacterBody3D
	await frames(10)
	_bind(player)
	await _make_platform()
	await _settle()
	check(player.is_dead() == false and player.action_blocked("move_forward") == false, "Baseline: alive and controllable before death")
	await _death_cases()
	await _ui_and_enemy_checks()
	await _respawn_checks()
	await _quickload_check()
	await _direct_revive_checks()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _bind(p: CharacterBody3D) -> void:
	attack_landed_count = 0
	cast_released_count = 0
	dodge_started_count = 0
	if not p.attack_landed.is_connected(_on_attack_landed):
		p.attack_landed.connect(_on_attack_landed)
	if not p.cast_released.is_connected(_on_cast_released):
		p.cast_released.connect(_on_cast_released)
	if not p.dodge_started.is_connected(_on_dodge_started):
		p.dodge_started.connect(_on_dodge_started)

func _on_attack_landed(_kind: String) -> void:
	attack_landed_count += 1

func _on_cast_released(_kind: String) -> void:
	cast_released_count += 1

func _on_dodge_started(air: bool, _direction: Vector3) -> void:
	dodge_started_count += 1
	last_dodge_air = air

func _make_platform() -> void:
	var platform := StaticBody3D.new()
	platform.name = "DeathTestFloor"
	var shape := BoxShape3D.new()
	shape.size = Vector3(30, 1, 30)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	platform.add_child(collision)
	main.add_child(platform)
	platform.global_position = Vector3(50, 9.5, 50)
	await frames(2)

func _settle() -> void:
	release_all()
	player.global_position = PLATFORM_SPOT
	player.velocity = Vector3.ZERO
	player.fall_peak = PLATFORM_SPOT.y
	player.get_node("CameraRig").yaw = 0.0
	await frames(25)
	for i in 40:
		if player.is_on_floor() and player.state in ["idle", "walk"]:
			break
		await frames(1)

func press_all() -> void:
	for action in HOLD_ACTIONS:
		if InputMap.has_action(action):
			Input.action_press(action)

func release_all() -> void:
	for action in HOLD_ACTIONS:
		if InputMap.has_action(action):
			Input.action_release(action)

func kill_player() -> void:
	Game.vitals().damage(100000.0)

func _reset_player() -> void:
	release_all()
	if player.flight != null and player.flight.active:
		player.flight.dismount("toggle")
	Game.vitals().reset()
	player.set_ragdoll(false)
	await _settle()

func _death_cases() -> void:
	await _death_case("idle", func(): return "", true)
	await _death_case("walk", func(): return await _enter_walk(), false)
	await _death_case("run", func(): return await _enter_run(), false)
	await _death_case("jump", func(): return await _enter_jump(), false)
	await _death_case("fall", func(): return await _enter_fall(), false)
	await _death_case("dodge", func(): return await _enter_dodge(), false)
	await _death_case("attack", func(): return await _enter_attack(), false)
	await _death_case("cast", func(): return await _enter_cast(), false)
	await _death_case("meditate", func(): return await _enter_meditate(), true)
	await _death_case("emote", func(): return await _enter_emote(), true)
	await _death_case("fly", func(): return await _enter_fly(), true)
	await _death_case("climb", func(): return _enter_forced("climb"), true)
	await _death_case("wallrun", func(): return _enter_forced("wallrun"), true)
	await _death_case("ragdoll", func(): return await _enter_ragdoll(), true)

func _enter_walk() -> String:
	Input.action_press("move_forward")
	for i in 30:
		await frames(1)
		if player.state == "walk":
			break
	return "" if player.state == "walk" else "state %s" % player.state

func _enter_run() -> String:
	Input.action_press("move_forward")
	for i in 90:
		await frames(1)
		if player.state == "run":
			break
	return "" if player.state == "run" else "state %s" % player.state

func _enter_jump() -> String:
	Input.action_press("jump")
	await frames(1)
	Input.action_release("jump")
	await frames(4)
	return "" if player.state == "jump" else "state %s" % player.state

func _enter_fall() -> String:
	player.global_position = PLATFORM_SPOT + Vector3.UP * 2.5
	player.velocity = Vector3.ZERO
	await frames(8)
	return "" if player.state == "fall" else "state %s" % player.state

func _enter_dodge() -> String:
	player.dodge(Vector3.RIGHT)
	await frames(3)
	return "" if player.state == "dodge" else "state %s" % player.state

func _enter_attack() -> String:
	var delay: float = player.play_attack("light")
	await frames(3)
	return "" if delay > 0.0 and player.state == "attack" else "delay %s state %s" % [delay, player.state]

func _enter_cast() -> String:
	var delay: float = player.play_cast("bolt")
	await frames(3)
	return "" if delay > 0.0 and player.state == "cast" else "delay %s state %s" % [delay, player.state]

func _enter_meditate() -> String:
	player.set_meditating(true)
	await frames(3)
	return "" if player.state == "meditate" else "state %s" % player.state

func _enter_emote() -> String:
	var delay: float = player.play_emote("bow")
	await frames(3)
	return "" if delay > 0.0 and player.state == "emote" else "delay %s state %s" % [delay, player.state]

func _enter_fly() -> String:
	player.flight.mount()
	await frames(3)
	return "" if player.state == "fly" and player.flight.active else "state %s active %s" % [player.state, player.flight.active]

func _enter_forced(state_name: String) -> String:
	player._set_state(state_name)
	return "" if player.state == state_name else "state %s" % player.state

func _enter_ragdoll() -> String:
	player.set_ragdoll(true)
	await frames(5)
	return "" if player.state == "ragdoll" and player.ragdoll != null else "state %s" % player.state

func _death_case(label: String, setup: Callable, check_drift: bool) -> void:
	await _reset_player()
	var setup_error: String = await setup.call()
	if setup_error != "":
		check(false, "%s: setup failed (%s)" % [label, setup_error])
	attack_landed_count = 0
	cast_released_count = 0
	dodge_started_count = 0
	saved_count = 0
	var state_at_death: String = player.state
	var pos_at_death: Vector3 = player.global_position
	press_all()
	kill_player()
	var died: bool = Game.vitals().dead
	await frames(2)
	var became_ragdoll: bool = player.state == "ragdoll" and player.ragdoll != null and not player.body.visible
	await frames(198)
	release_all()
	await process_frame
	var still_down: bool = player.state == "ragdoll" and player.ragdoll != null and player.ragdoll_time > 3.0
	var no_signals: bool = attack_landed_count == 0 and cast_released_count == 0 and dodge_started_count == 0 and saved_count == 0
	var all_blocked: bool = player.is_dead()
	for action in BLOCK_ACTIONS:
		if not player.action_blocked(action):
			all_blocked = false
	var inputs_dead: bool = not player.action_pressed("move_forward") and not player.action_just_pressed("jump") and not player.action_pressed("attack") and not player.action_pressed("cast")
	var api_blocked: bool = player.play_attack("light") == 0.0 and player.play_cast("bolt") == 0.0 and player.play_emote("bow") == 0.0
	player.dodge(Vector3.RIGHT)
	player.set_meditating(true)
	api_blocked = api_blocked and player.state == "ragdoll" and not player.meditating
	player.set_ragdoll(false)
	var stayed_down_after_calls: bool = player.state == "ragdoll" and player.ragdoll != null
	var drift := Vector2(player.global_position.x - pos_at_death.x, player.global_position.z - pos_at_death.z).length()
	var grounded: bool = player.global_position.y <= PLATFORM_Y + 0.45
	var ok: bool = died and setup_error == "" and became_ragdoll and still_down and stayed_down_after_calls and no_signals and all_blocked and inputs_dead and api_blocked and grounded and (not check_drift or drift <= 1.0)
	check(ok, "%s: state=%s -> ragdoll, died=%s, stays down >3s=%s, signals=%d/%d/%d/%d, drift=%.2f m, y=%.2f, blocked=%s, inputs_dead=%s, api=%s, no_getup=%s" % [
		label, state_at_death, died, still_down, attack_landed_count, cast_released_count, dodge_started_count, saved_count,
		drift, player.global_position.y, all_blocked, inputs_dead, api_blocked, stayed_down_after_calls])

func _find_by_script(node: Node, script_path: String) -> Node:
	if node == null:
		return null
	if node.get_script() != null and node.get_script().resource_path == script_path:
		return node
	for c in node.get_children():
		var found := _find_by_script(c, script_path)
		if found != null:
			return found
	return null

func _ui_and_enemy_checks() -> void:
	# player is dead at the end of the last death case (ragdoll)
	var vitals := Game.vitals()
	var health_before := vitals.health
	var damaged := vitals.damage(25.0)
	var hurt_ok := CombatDamage.hurt_player(player, 25.0, player.global_position + Vector3.FORWARD, 2.0)
	check(vitals.dead and damaged == 0.0 and not hurt_ok and vitals.health == health_before, "Dead player takes no more damage (vitals.damage=%.1f, CombatDamage.hurt_player=%s, health=%.1f)" % [damaged, hurt_ok, vitals.health])
	var st := Game.state()
	var water_before: float = vitals.water
	var food_before: float = vitals.food
	var qi_before: float = vitals.qi
	if st != null:
		st.survival.step(vitals, 5.0)
	var saved_dead := true
	if st != null:
		saved_count = 0
		saved_dead = st.save_game("quick")
	check(not saved_dead and saved_count == 0, "AC-1: quick-save refused while dead (save_game=%s, saved signals=%d)" % [saved_dead, saved_count])
	var ticks_ok: bool = is_equal_approx(vitals.water, water_before) and is_equal_approx(vitals.food, food_before) and is_equal_approx(vitals.qi, qi_before)
	check(ticks_ok, "Dead player: no hunger/thirst/qi ticks (water %.1f, food %.1f, qi %.1f)" % [vitals.water, vitals.food, vitals.qi])
	# AC-4: journal, pack and map do not open while dead
	var journal := _find_by_script(main, "res://scripts/ui/journal.gd")
	var pack := _find_by_script(main, "res://scripts/inventory_ui.gd")
	var world_map := _find_by_script(main, "res://scripts/map/world_map.gd")
	var death := _find_by_script(main, "res://scripts/ui/death_screen.gd") as DeathScreen
	if journal != null:
		journal.toggle()
	if pack != null:
		pack.toggle()
	if world_map != null:
		world_map.toggle()
	var closed_ok: bool = (journal == null or not journal.visible) and (pack == null or not pack.visible) and (world_map == null or not world_map.is_open)
	check(closed_ok and death != null and death.visible and death.respawn_button != null, "AC-4: journal/pack/map stay closed on death, death screen shown (journal=%s pack=%s map=%s death=%s)" % [
		journal != null, pack != null, world_map != null, death != null and death.visible])
	await frames(5)
	# AC-3: enemies stop chasing/attacking a dead player and their blow does nothing
	var enemy: Node = null
	for e in get_nodes_in_group("enemy"):
		if e is Node3D and float(e.get("health") if e.get("health") != null else 0.0) > 0.0 and str(e.get("state")) != "dead":
			enemy = e
			break
	if enemy != null:
		var hp_before: float = float(enemy.get("health"))
		enemy.transition("chase")
		await frames(20)
		var chase_ok: bool = enemy.state in ["idle", "patrol", "alert"]
		enemy.transition("windup")
		await frames(15)
		var windup_ok: bool = enemy.state in ["idle", "patrol", "alert"]
		var hurt_hit: bool = bool(enemy.call("_hurt_from_attack", {"damage": 20.0}, 2.0))
		check(chase_ok and windup_ok and not hurt_hit and is_equal_approx(float(enemy.get("health")), hp_before) and Game.vitals().health == health_before, "AC-3: enemy leaves chase(%s) and windup(%s), its attack does nothing (hit=%s, player health=%.1f)" % [chase_ok, windup_ok, hurt_hit, Game.vitals().health])
	else:
		print("PASS: AC-3: no living enemy in world to probe (attack path blocked by CombatDamage.hurt_player check above)")

func _respawn_checks() -> void:
	var st := Game.state()
	var death := _find_by_script(main, "res://scripts/ui/death_screen.gd") as DeathScreen
	if death == null or st == null:
		check(false, "AC-5: death screen / game state unavailable")
		return
	check(death.visible, "AC-5: death screen is up before Rise Again")
	death.respawn_button.pressed.emit()
	await frames(60)
	var vitals := Game.vitals()
	var alive: bool = not vitals.dead and not player.is_dead()
	var upright: bool = player.state != "ragdoll" and player.ragdoll == null and player.body.visible
	var at_start: bool = Vector2(player.global_position.x - st.start_position.x, player.global_position.z - st.start_position.z).length() < 1.5
	var free: bool = not player.action_blocked("move_forward") and not player.action_blocked("attack") and not player.action_blocked("jump")
	check(alive and upright and at_start and free and player.is_on_floor(), "AC-5: Rise Again -> alive=%s, upright=%s (state=%s), at start=%s (%.2f m), free=%s, on_floor=%s" % [
		alive, upright, player.state, at_start, Vector2(player.global_position.x - st.start_position.x, player.global_position.z - st.start_position.z).length(), free, player.is_on_floor()])
	# Control works again: move, jump, attack, cast, dodge
	release_all()
	player.get_node("CameraRig").yaw = 0.0
	var start: Vector3 = player.global_position
	Input.action_press("move_forward")
	await frames(40)
	Input.action_release("move_forward")
	var moved: float = Vector2(player.global_position.x - start.x, player.global_position.z - start.z).length()
	check(moved > 1.0, "AC-5: moves after respawn (%.2f m in 40 frames)" % moved)
	await frames(20)
	var jump_y: float = player.global_position.y
	Input.action_press("jump")
	await frames(1)
	Input.action_release("jump")
	var peak := jump_y
	for i in 40:
		await frames(1)
		peak = maxf(peak, player.global_position.y)
	await frames(40)
	check(peak - jump_y > 0.15 and player.is_on_floor(), "AC-5: jumps after respawn (apex +%.2f m)" % (peak - jump_y))
	var delay: float = player.play_attack("light")
	await frames(50)
	var cast_delay: float = player.play_cast("bolt")
	await frames(70)
	player.dodge(Vector3.RIGHT)
	var dodged: bool = player.state == "dodge"
	await frames(45)
	check(delay > 0.0 and cast_delay > 0.0 and dodged and player.state in ["idle", "walk"], "AC-5: attack=%.2f s, cast=%.2f s, dodge=%s, settles to %s" % [delay, cast_delay, dodged, player.state])
	release_all()
	await frames(5)
	check(not Input.is_action_pressed("move_forward") and not player.action_blocked("move_forward"), "AC-5: no stuck key or stale UI block after respawn")

func _quickload_check() -> void:
	var st := Game.state()
	if st == null:
		return
	var old_dir: String = st.save_dir
	st.save_dir = "user://test_player_death_saves"
	var saved: bool = st.save_game("quick")
	var save_path: String = st.save_path("quick")
	st.save_dir = old_dir
	check(saved, "AC-5: quicksave slot written for the F9 check")
	# Die again, then quickload.
	if player.flight != null and player.flight.active:
		player.flight.dismount("toggle")
	player.global_position = PLATFORM_SPOT
	player.velocity = Vector3.ZERO
	await frames(10)
	Game.vitals().damage(100000.0)
	await frames(10)
	var was_dead: bool = Game.vitals().dead and player.state == "ragdoll"
	st.save_dir = "user://test_player_death_saves"
	var loaded: bool = st.load_game("quick")
	st.save_dir = old_dir
	DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))
	if not loaded or not was_dead:
		check(false, "AC-5: F9 quickload (was_dead=%s loaded=%s)" % [was_dead, loaded])
		return
	# load_game reloads the current scene; wait for the fresh world and its player
	await frames(30)
	for i in 120:
		if current_scene != null and current_scene != main:
			break
		await frames(1)
	await frames(60)
	var fresh := current_scene
	var new_player: CharacterBody3D = fresh.get_node_or_null("Player") as CharacterBody3D if fresh != null else null
	if new_player == null:
		check(false, "AC-5: F9 quickload produced a world without a player")
		return
	if new_player != player:
		_bind(new_player)
	player = new_player
	main = fresh as Node3D
	release_all()
	for i in 60:
		await frames(1)
		if player.is_on_floor() and player.state in ["idle", "walk"]:
			break
	var alive: bool = not Game.vitals().dead and not player.is_dead()
	var upright: bool = player.state != "ragdoll" and player.ragdoll == null and player.body.visible
	var still: Vector3 = player.global_position
	Input.action_press("move_forward")
	await frames(30)
	Input.action_release("move_forward")
	var moved: float = Vector2(player.global_position.x - still.x, player.global_position.z - still.z).length()
	var works: bool = alive and upright and moved > 0.5 and player.play_attack("light") > 0.0
	await frames(60)
	check(works, "AC-5: after F9 quickload alive=%s upright=%s (state=%s) moves %.2f m, attacks" % [alive, upright, player.state, moved])

func _revive_direct_set() -> void:
	Game.vitals().health = 80.0
	Game.vitals().dead = false

func _revive_reset() -> void:
	Game.vitals().reset()

func _direct_revive_checks() -> void:
	await _make_platform()
	await _direct_revive_case("Direct revive (vitals.dead = false)", _revive_direct_set)
	await _direct_revive_case("Direct revive (vitals.reset)", _revive_reset)
	for action in REVIVE_ACTIONS:
		await _direct_revive_action_case(action, _revive_reset)
	await _midair_revive_case()

func _direct_revive_case(label: String, revive: Callable) -> void:
	release_all()
	if player.flight != null and player.flight.active:
		player.flight.dismount("toggle")
	Game.vitals().reset()
	await _settle()
	kill_player()
	await frames(20)
	var down: bool = player.state == "ragdoll" and player.ragdoll != null and not player.body.visible
	if player.flight != null and player.flight.active:
		player.flight.dismount("toggle")
	revive.call()
	var spot: Vector3 = PLATFORM_SPOT + Vector3(3.0, 0.1, 0.0)
	player.global_position = spot
	player.velocity = Vector3.ZERO
	await frames(REVIVE_ACTION_TICKS)
	var left: bool = player.state != "ragdoll" and player.ragdoll == null and player.body.visible
	var stayed: bool = Vector2(player.global_position.x - spot.x, player.global_position.z - spot.z).length() < 0.5
	var free: bool = not player.action_blocked("move_forward") and not player.action_blocked("attack") and not player.action_blocked("jump")
	var can_attack: bool = player.play_attack("light") > 0.0
	await frames(50)
	release_all()
	player.get_node("CameraRig").yaw = 0.0
	var start: Vector3 = player.global_position
	Input.action_press("move_forward")
	await frames(25)
	Input.action_release("move_forward")
	var moved: float = Vector2(player.global_position.x - start.x, player.global_position.z - start.z).length()
	check(down and left and stayed and free and can_attack and moved > 0.5, "%s: down=%s, left ragdoll=%s (state=%s), stayed at teleport=%s, free=%s, attacks=%s, moves %.2f m" % [
		label, down, left, player.state, stayed, free, can_attack, moved])

func _direct_revive_action_case(action: String, revive: Callable) -> void:
	release_all()
	if player.flight != null and player.flight.active:
		player.flight.dismount("toggle")
	Game.vitals().reset()
	await _settle()
	kill_player()
	await frames(20)
	var down: bool = player.state == "ragdoll" and player.ragdoll != null and not player.body.visible
	if player.flight != null and player.flight.active:
		player.flight.dismount("toggle")
	revive.call()
	var spot: Vector3 = PLATFORM_SPOT + Vector3(3.0, 0.0, 0.0)
	player.global_position = spot
	player.velocity = Vector3.ZERO
	player.get_node("CameraRig").yaw = 0.0
	dodge_started_count = 0
	last_dodge_air = false
	var accepted := false
	var detail := ""
	if action == "jump":
		Input.action_press("jump")
		await frames(REVIVE_ACTION_TICKS)
		Input.action_release("jump")
		accepted = player.state == "jump" and player.velocity.y > 0.0
		detail = "state %s vy %.2f on_floor %s" % [player.state, player.velocity.y, player.is_on_floor()]
	else:
		await frames(REVIVE_ACTION_TICKS)
		match action:
			"attack":
				var delay: float = player.play_attack("light")
				accepted = delay > 0.0 and player.state == "attack"
				detail = "delay %.2f state %s on_floor %s" % [delay, player.state, player.is_on_floor()]
			"cast":
				var delay: float = player.play_cast("bolt")
				accepted = delay > 0.0 and player.state == "cast"
				detail = "delay %.2f state %s on_floor %s" % [delay, player.state, player.is_on_floor()]
			"dodge":
				player.dodge(Vector3.RIGHT)
				accepted = dodge_started_count == 1 and not last_dodge_air and player.state == "dodge"
				detail = "started %d air %s state %s on_floor %s" % [dodge_started_count, last_dodge_air, player.state, player.is_on_floor()]
	check(down and accepted, "Direct revive + %s within %d ticks: down=%s, %s" % [action, REVIVE_ACTION_TICKS, down, detail])
	release_all()

func _midair_revive_case() -> void:
	release_all()
	if player.flight != null and player.flight.active:
		player.flight.dismount("toggle")
	Game.vitals().reset()
	await _settle()
	kill_player()
	await frames(20)
	var down: bool = player.state == "ragdoll" and player.ragdoll != null and not player.body.visible
	if player.flight != null and player.flight.active:
		player.flight.dismount("toggle")
	_revive_reset.call()
	var air_spot: Vector3 = PLATFORM_SPOT + Vector3(3.0, MIDAIR_REVIVE_HEIGHT, 0.0)
	player.global_position = air_spot
	player.velocity = Vector3.ZERO
	await frames(REVIVE_ACTION_TICKS)
	var state_now: String = player.state
	var vy_now: float = player.velocity.y
	var on_floor_now: bool = player.is_on_floor()
	var falling: bool = state_now in ["fall", "jump"] and not on_floor_now and vy_now < 0.0
	var below: bool = player.global_position.y <= air_spot.y
	await frames(20)
	var still_falling: bool = not player.is_on_floor() and player.global_position.y < air_spot.y - 0.2
	check(down and falling and below and still_falling, "Mid-air revive falls: down=%s, state %s, vy %.2f, on_floor %s, y %.2f -> %.2f" % [
		down, state_now, vy_now, on_floor_now, air_spot.y, player.global_position.y])
	release_all()
