extends "res://tests/run_tests.gd"
## Character (wall) checks: qinggong wall-run on ruin walls/pillars (up and glancing,
## kick-off refreshing the air leap, mantling over the top, never on enemies or the
## map boundary), polished hand-over-ledge mantle, and spirit-spring wading/splashes/
## faster qi while meditating.

class QiStub extends Node:
	var qi := 10.0
	var max_qi := 100.0
	var restored := 0.0
	func restore_qi(amount: float) -> void:
		restored += amount
		qi = minf(max_qi, qi + amount)

class PropStub extends Node:
	signal qi_changed(q: float, m: float)
	var qi := 80.0
	var max_qi := 100.0

var main: Node3D
var player: CharacterBody3D
var terrain: Terrain3D
var rig
var wall: StaticBody3D
const RobeDyes = preload("res://scripts/character/robe_dyes.gd")
const TMP_CFG := "user://test_wall_robe_tmp.cfg"
const WALL_TOP := 33.4
const PLATFORM_Y := 30.0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("Wall test suite timed out")
		quit(1)
	)

func release_all() -> void:
	for action in ["move_forward", "move_back", "move_left", "move_right", "sprint", "jump", "dodge", "attack", "fly", "fly_down", "meditate"]:
		if InputMap.has_action(action):
			Input.action_release(action)

func place(pos: Vector3, yaw := 0.0) -> void:
	release_all()
	if player.state == "ragdoll":
		player.set_ragdoll(false)
	if player.state == "emote":
		player.stop_emote()
	player.set_meditating(false)
	player.attack_clock = -1.0
	player.cast_clock = -1.0
	player.dodge_clock = -1.0
	player.air_dashing = false
	player.jump_pending = false
	player.jump_buffer = 0.0
	player.air_leap_available = true
	player.air_leap_clock = -1.0
	player.leap_float_clock = 0.0
	player.air_dash_available = true
	player.invulnerable = false
	player.wall_cooldown = 0.0
	player.velocity = Vector3.ZERO
	player.fall_peak = pos.y
	player.global_position = pos
	player.model.rotation = Vector3.ZERO
	player._set_state("idle")
	rig.yaw = yaw
	rig.pitch = 0.0

func tap(action: String) -> void:
	Input.action_press(action)
	await physics_frame
	await physics_frame
	Input.action_release(action)

func _remove_cfg() -> void:
	if FileAccess.file_exists(TMP_CFG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_CFG))

func _run() -> void:
	_remove_cfg()
	RobeDyes.config_path = TMP_CFG
	main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	player = main.get_node("Player") as CharacterBody3D
	terrain = main.get_node("Terrain") as Terrain3D
	rig = player.get_node("CameraRig")
	if Game.state():
		Game.state().set_physics_process(false)
	for enemy in get_nodes_in_group("enemy"):
		enemy.set_physics_process(false)
		enemy.remove_from_group("enemy")
	# Flat platform isolated from the terrain, like tests/test_character.gd.
	var platform := StaticBody3D.new()
	platform.name = "WallTestFloor"
	var pshape := BoxShape3D.new()
	pshape.size = Vector3(80, 1, 80)
	var pcoll := CollisionShape3D.new()
	pcoll.shape = pshape
	platform.add_child(pcoll)
	main.add_child(platform)
	platform.global_position = Vector3(100, 29.5, 100)
	# A ruin wall in the Ruins group (the pillar/wall type the qinggong wall-run allows).
	wall = StaticBody3D.new()
	wall.name = "RuinWallTest"
	var wshape := BoxShape3D.new()
	wshape.size = Vector3(6.0, 3.4, 1.2)
	var wcoll := CollisionShape3D.new()
	wcoll.shape = wshape
	wall.add_child(wcoll)
	main.get_node("Ruins").add_child(wall)
	wall.global_position = Vector3(100, PLATFORM_Y + 1.7, 97.5)
	await frames(5)
	await wallrun_up_checks()
	await kickoff_checks()
	await glancing_checks()
	await exclusion_checks()
	await mantle_checks()
	await spring_checks()
	await robe_refresh_checks()
	main.queue_free()
	await frames(3)
	_remove_cfg()
	RobeDyes.config_path = ""
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func jump_into_wall(yaw := 0.0, frames_run := 8) -> void:
	Input.action_press("move_forward")
	await frames(frames_run)
	await tap("jump")

func wallrun_up_checks() -> void:
	place(Vector3(100, PLATFORM_Y + 0.05, 99.75), 0.0)
	await frames(5)
	await jump_into_wall(0.0, 10)
	var saw_wallrun := false
	var wallrun_frames := 0
	var start_y: float = player.global_position.y
	var max_gain := 0.0
	var max_pose := 0.0
	var saw_climb := false
	var saw_landed_top := false
	var dust0: int = player.fx.dust_count
	var scarf_rest: Quaternion = player.rests["scarf"].basis.get_rotation_quaternion()
	var scarf_drift := 0.0
	var x_drift := 0.0
	var last_pos: Vector3 = player.global_position
	for i in 260:
		await frames(1)
		if player.state == "wallrun":
			saw_wallrun = true
			wallrun_frames += 1
			max_gain = maxf(max_gain, player.global_position.y - start_y)
			max_pose = maxf(max_pose, absf(player.parts.arm_l.rotation.x) + absf(player.parts.thigh_l.rotation.x))
			scarf_drift = maxf(scarf_drift, rad_to_deg((player.parts.scarf.quaternion as Quaternion).angle_to(scarf_rest)))
			x_drift = maxf(x_drift, absf(player.global_position.x - 100.0))
		if player.state == "climb":
			saw_climb = true
		if saw_climb and player.is_on_floor() and player.state in ["idle", "walk", "land"] and i > 20:
			saw_landed_top = true
			break
	release_all()
	check(saw_wallrun, "Jumping into a ruin wall with forward held enters wallrun")
	check(wallrun_frames >= 8 and wallrun_frames <= 80, "Wall-run lasts briefly: %d physics frames (%0.2f s)" % [wallrun_frames, wallrun_frames / 60.0])
	check(max_gain >= 1.2, "Wall-run climbs a few metres: %.2f m" % max_gain)
	check(max_pose > 0.5, "Wall-run has a readable procedural pose (joint offset %.2f rad)" % max_pose)
	check(player.fx.dust_count > dust0, "Wall-run kicks up dust puffs (%d -> %d)" % [dust0, player.fx.dust_count])
	check(scarf_drift < 1.0, "Wall-run never rotates parts[scarf] (drift %.2f deg)" % scarf_drift)
	check(x_drift < 0.6, "Head-on wall-run stays on the wall (x drift %.2f m)" % x_drift)
	check(saw_climb and saw_landed_top and player.is_on_floor() and absf(player.global_position.y - WALL_TOP) < 0.15,
		"Reaching the top mantles over: climb=%s top=%s feet y=%.3f" % [str(saw_climb), str(saw_landed_top), player.global_position.y])

func kickoff_checks() -> void:
	place(Vector3(100, PLATFORM_Y + 0.05, 99.75), 0.0)
	await frames(5)
	await jump_into_wall(0.0, 10)
	var entered := false
	for i in 90:
		await frames(1)
		if player.state == "wallrun":
			entered = true
			break
	if not entered:
		check(false, "Kick-off test reached wallrun")
		release_all()
		return
	await frames(8)
	await tap("jump")
	await frames(2)
	var away: float = player.velocity.z
	check(player.state != "wallrun" and away > 2.0, "Jumping during wall-run kicks off away from the wall (state %s, vz %.2f)" % [player.state, away])
	check(bool(player.air_leap_available), "Kick-off refreshes the air leap")
	await frames(3)
	await tap("jump")
	await frames(2)
	check(not bool(player.air_leap_available) and (player.velocity.y > 2.5 or player.state == "jump"), "Air leap is usable again after the kick-off (vy %.2f, state %s)" % [player.velocity.y, player.state])
	release_all()

func glancing_checks() -> void:
	# Run diagonally into the wall face: mostly along +X, slightly into -Z.
	place(Vector3(97.9, PLATFORM_Y + 0.05, 99.0), -1.266)
	await frames(5)
	Input.action_press("sprint")
	Input.action_press("move_forward")
	var entered := false
	var mode := ""
	var start_x: float = player.global_position.x
	var start_y: float = player.global_position.y
	var max_dx := 0.0
	var max_dy := 0.0
	for i in 120:
		await frames(1)
		if player.state == "wallrun":
			if not entered:
				entered = true
				mode = player.wall_mode
			max_dx = maxf(max_dx, player.global_position.x - start_x)
			max_dy = maxf(max_dy, player.global_position.y - start_y)
		elif entered:
			break
	release_all()
	check(entered and mode == "along", "Glancing approach enters wall-run along the wall (mode %s)" % mode)
	check(max_dx >= 0.8, "Glancing wall-run travels along the wall (%.2f m)" % max_dx)
	check(max_dx > max_dy * 0.9, "Glancing wall-run favours along-wall travel (dx %.2f m vs dy %.2f m)" % [max_dx, max_dy])

func exclusion_checks() -> void:
	# Enemy body: never wall-runnable.
	var enemy_body := StaticBody3D.new()
	enemy_body.name = "WallTestEnemy"
	enemy_body.add_to_group("enemy")
	var eshape := BoxShape3D.new()
	eshape.size = Vector3(4.0, 3.4, 1.2)
	var ecoll := CollisionShape3D.new()
	ecoll.shape = eshape
	enemy_body.add_child(ecoll)
	main.add_child(enemy_body)
	enemy_body.global_position = Vector3(115, PLATFORM_Y + 1.7, 97.5)
	await frames(2)
	place(Vector3(115, PLATFORM_Y + 0.05, 99.75), 0.0)
	await frames(5)
	await jump_into_wall(0.0, 10)
	var on_enemy := false
	for i in 100:
		await frames(1)
		if player.state == "wallrun":
			on_enemy = true
	release_all()
	enemy_body.queue_free()
	check(not on_enemy, "Wall-run never triggers on enemies")
	# Map boundary wall: forbidden, and the player must stay inside the map.
	var h: float = float(terrain.data.get_height(Vector3(59.0, 0.0, 0.0)))
	place(Vector3(59.0, h + 0.05, 0.0), -PI * 0.5)
	await frames(5)
	await jump_into_wall(-PI * 0.5, 20)
	var on_boundary := false
	var max_x := -INF
	for i in 120:
		await frames(1)
		max_x = maxf(max_x, player.global_position.x)
		if player.state == "wallrun":
			on_boundary = true
	release_all()
	check(not on_boundary, "Wall-run never triggers on the map boundary walls")
	check(max_x < 60.05, "Boundary jump stays inside the map (max x %.2f)" % max_x)

func mantle_checks() -> void:
	var box := StaticBody3D.new()
	box.name = "RuinMantleTest"
	var bshape := BoxShape3D.new()
	bshape.size = Vector3(3.0, 1.2, 3.0)
	var bcoll := CollisionShape3D.new()
	bcoll.shape = bshape
	box.add_child(bcoll)
	main.get_node("Ruins").add_child(box)
	box.global_position = Vector3(112, PLATFORM_Y + 0.6, 97.0)
	await frames(2)
	place(Vector3(112, PLATFORM_Y + 0.05, 99.15), 0.0)
	await frames(5)
	await tap("jump")
	await frames(1)
	var entered: bool = player.state == "climb"
	var scarf_rest: Quaternion = player.rests["scarf"].basis.get_rotation_quaternion()
	var scarf_drift := 0.0
	var max_step := 0.0
	var last: Vector3 = player.global_position
	var max_grip_err := 0.0
	var max_torso_pitch := 0.0
	var max_knee := 0.0
	var landed_top := false
	for i in 110:
		await frames(1)
		max_step = maxf(max_step, player.global_position.distance_to(last))
		last = player.global_position
		if player.state == "climb":
			scarf_drift = maxf(scarf_drift, rad_to_deg((player.parts.scarf.quaternion as Quaternion).angle_to(scarf_rest)))
			max_torso_pitch = maxf(max_torso_pitch, absf(player.parts.torso.rotation.x))
			max_knee = maxf(max_knee, absf(player.parts.shin_r.rotation.x))
			if player.state_age > 0.12 and player.state_age < 0.55:
				for side in ["l", "r"]:
					var grip: Vector3 = player.ledge + player.model.global_basis.x * (-0.19 if side == "l" else 0.19)
					max_grip_err = maxf(max_grip_err, player.parts["hand_" + side].global_position.distance_to(grip))
		if entered and player.is_on_floor() and player.state in ["idle", "walk", "land"]:
			landed_top = true
			break
	check(entered, "Mantle enters climb state")
	check(max_step < 0.25, "Mantle capsule motion has no popping (max step %.3f m/frame)" % max_step)
	check(max_grip_err < 0.06, "Mantle hands stay on the real ledge (max error %.4f m)" % max_grip_err)
	check(max_torso_pitch > 0.08 and max_knee > 0.3, "Mantle has a readable pull-up pose (torso %.2f rad, knee %.2f rad)" % [max_torso_pitch, max_knee])
	check(scarf_drift < 1.0, "Mantle never rotates parts[scarf] (drift %.2f deg)" % scarf_drift)
	check(landed_top and player.is_on_floor() and absf(player.global_position.y - (PLATFORM_Y + 1.2)) < 0.1,
		"Mantle settles on the ledge (feet y=%.3f, state %s)" % [player.global_position.y, player.state])
	box.queue_free()

func robe_albedos() -> Array:
	var out: Array = []
	for node in player.model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			if src == null or RobeDyes.role_for_material(src.resource_name) != "robe":
				continue
			var active := mi.get_active_material(i) as BaseMaterial3D
			out.append(active.albedo_color if active != null else Color.BLACK)
	return out

func robe_refresh_checks() -> void:
	var ids: Array = player.robe_list()
	var target: String = player.robe_id()
	var other: String = ids[(ids.find(target) + 1) % ids.size()]
	player.set_robe(other)
	player.set_robe(target)
	var dye_color: Color = RobeDyes.colors(target).get("robe", Color.BLACK)
	# Simulate the graphics layer re-dressing materials with fresh undyed ones:
	# surface overrides are gone and the cached robe bases are stale.
	for node in player.model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			if src != null and RobeDyes.role_for_material(src.resource_name) != "":
				mi.set_surface_override_material(i, null)
	player._robe_base.clear()
	player.refresh_robe()
	var after: Array = robe_albedos()
	var match_ok: bool = after.size() > 0
	for c in after:
		var col: Color = c
		if absf(col.r - dye_color.r) + absf(col.g - dye_color.g) + absf(col.b - dye_color.b) > 0.002:
			match_ok = false
	check(player.robe_id() == target and not player._robe_base.is_empty() and match_ok,
		"refresh_robe() rebuilds the base cache and re-applies the current dye (%s, %d surfaces)" % [player.robe_id(), after.size()])

func spring_checks() -> void:
	var scenery := main.get_node_or_null("Scenery")
	var spring_pos := Vector3.ZERO
	if scenery != null:
		var p: Variant = scenery.get("spring_position")
		if p is Vector3:
			spring_pos = p
	check(scenery != null and spring_pos != Vector3.ZERO, "Scenery spring position is readable")
	if scenery == null or spring_pos == Vector3.ZERO:
		return
	place(spring_pos + Vector3(0.0, 0.6, 0.0), 0.0)
	await frames(50)
	var wading: bool = player.in_spring or player._in_spring()
	check(wading and player.global_position.y < spring_pos.y + 0.05, "Player wades in the spirit spring basin (feet y %.2f, water y %.2f)" % [player.global_position.y, spring_pos.y])
	# Slower than dry ground.
	Input.action_press("move_forward")
	await frames(15)
	var wade_speed: float = Vector2(player.velocity.x, player.velocity.z).length()
	var ripples0: int = player.fx.ripples_spawned
	var splashes0: int = player.fx.splash_count
	await frames(30)
	release_all()
	var made_ripples: int = player.fx.ripples_spawned - ripples0
	var made_splashes: int = player.fx.splash_count - splashes0
	check(wade_speed >= 3.3 and wade_speed <= 4.3, "Wading slows slightly: %.2f m/s (dry walk 5.0)" % wade_speed)
	check(made_ripples > 0 and made_splashes > 0, "Wading makes ripples and splashes under the feet (%d ripples, %d splashes)" % [made_ripples, made_splashes])
	place(Vector3(100, PLATFORM_Y + 0.05, 100), 0.0)
	await frames(8)
	Input.action_press("move_forward")
	await frames(15)
	var dry_speed: float = Vector2(player.velocity.x, player.velocity.z).length()
	release_all()
	check(dry_speed > 4.5 and dry_speed > wade_speed + 0.5, "Dry ground walk is faster than wading (%.2f vs %.2f m/s)" % [dry_speed, wade_speed])
	# Meditating in the spring: clocks the bonus and makes ripples.
	var dry_place := Vector3(100, PLATFORM_Y + 0.05, 100)
	place(dry_place, 0.0)
	await frames(10)
	player.set_meditating(true)
	await frames(30)
	var dry_clock: float = player.spring_meditate_clock
	player.set_meditating(false)
	place(spring_pos + Vector3(0.0, 0.6, 0.0), 0.0)
	await frames(50)
	var ripples_before: int = player.fx.ripples_spawned
	player.spring_meditate_clock = 0.0
	player.set_meditating(true)
	await frames(45)
	var spring_clock: float = player.spring_meditate_clock
	var spring_state: String = player.state
	player.set_meditating(false)
	check(spring_state == "meditate" and spring_clock >= 0.5 and dry_clock < 0.01,
		"Meditating in the spirit spring runs the faster-qi loop (spring %.2fs, dry %.2fs)" % [spring_clock, dry_clock])
	check(player.fx.ripples_spawned > ripples_before, "Meditating in the spring makes ripples")
	# Qi restore helper works with whatever vitals API appears later (has_method guards).
	var qi_stub := QiStub.new()
	var ok_restore: bool = player._restore_qi(6.0, qi_stub)
	check(ok_restore and is_equal_approx(qi_stub.qi, 16.0) and is_equal_approx(qi_stub.restored, 6.0), "restore_qi method is used when present (qi %.1f)" % qi_stub.qi)
	qi_stub.free()
	var prop_stub := PropStub.new()
	var ok_prop: bool = player._restore_qi(5.0, prop_stub)
	check(ok_prop and is_equal_approx(prop_stub.qi, 85.0), "qi/max_qi properties are restored by fallback (qi %.1f)" % prop_stub.qi)
	player._restore_qi(50.0, prop_stub)
	check(is_equal_approx(prop_stub.qi, 100.0), "qi restore clamps to max_qi (qi %.1f)" % prop_stub.qi)
	prop_stub.free()
	var empty := Node.new()
	check(not player._restore_qi(5.0, empty), "No qi API -> guarded no-op")
	empty.free()
