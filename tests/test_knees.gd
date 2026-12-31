extends "res://tests/run_tests.gd"
## Knee direction checks on the real player with real physics and fixed-delta stepping.
## On this rig negative shin x is a human knee bend and positive thigh x swings the
## thigh forward, so the knee must never bend backwards in any pose:
##   a = -rad_to_deg((knee - hip).signed_angle_to(ankle - knee, model.basis.x))
## must stay >= -2 degrees on every sampled frame for both legs.

const PLATFORM_Y := 30.0
const REQUIRED := ["jump", "fall", "land", "air_dash", "wallrun", "kickoff", "mantle", "fly", "plunge"]
const Poses = preload("res://scripts/character/clip_pose.gd")
const CLIP_PARTS := ["torso", "arm_l", "fore_l", "thigh_l", "shin_l", "foot_l", "arm_r", "fore_r", "thigh_r", "shin_r", "foot_r"]

var main: Node3D
var player: CharacterBody3D
var terrain: Terrain3D
var rig
var flight
var worst := {}
var sampled := {}
var first_bad := {}
var sample_count := 0
var first_tick_vy := 0.0
var first_tick_pending := true

func _initialize() -> void:
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("Knee test suite timed out")
		quit(1)
	)

func release_all() -> void:
	for action in ["move_forward", "move_back", "move_left", "move_right", "sprint", "jump", "dodge", "attack", "fly", "fly_down", "meditate"]:
		if InputMap.has_action(action):
			Input.action_release(action)

func step() -> void:
	await physics_frame
	await process_frame

func place(pos: Vector3, yaw := 0.0) -> void:
	release_all()
	if flight.active:
		flight.dismount("test")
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

func _knee_deg(side: String) -> float:
	var hip: Vector3 = player.parts["thigh_" + side].global_position
	var knee: Vector3 = player.parts["shin_" + side].global_position
	var ankle: Vector3 = player.parts["foot_" + side].global_position
	return -rad_to_deg((knee - hip).signed_angle_to(ankle - knee, player.model.global_basis.x))

func _record(key: String, a_l: float, a_r: float) -> void:
	if not worst.has(key):
		worst[key] = [INF, INF]
	var w: Array = worst[key]
	if a_l < w[0]:
		w[0] = a_l
		if a_l < -2.0 and not first_bad.has(key):
			first_bad[key] = "L %.1f deg in state %s at sample %d" % [a_l, player.state, sample_count]
	if a_r < w[1]:
		w[1] = a_r
		if a_r < -2.0 and not first_bad.has(key + "_r"):
			first_bad[key + "_r"] = "R %.1f deg in state %s at sample %d" % [a_r, player.state, sample_count]

func _sample(forced := "") -> void:
	sample_count += 1
	var auto_key := ""
	match str(player.state):
		"jump":
			auto_key = "jump"
		"fall":
			auto_key = "fall"
		"land":
			auto_key = "land"
		"wallrun":
			auto_key = "wallrun"
		"climb":
			auto_key = "mantle"
		"fly":
			auto_key = "fly"
		"plunge":
			auto_key = "plunge"
		"dodge":
			if bool(player.air_dashing):
				auto_key = "air_dash"
	var key: String = forced if forced != "" else auto_key
	var a_l := _knee_deg("l")
	var a_r := _knee_deg("r")
	_record("all", a_l, a_r)
	if key != "":
		sampled[key] = true
		_record(key, a_l, a_r)

func _run() -> void:
	main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	player = main.get_node("Player") as CharacterBody3D
	terrain = main.get_node("Terrain") as Terrain3D
	rig = player.get_node("CameraRig")
	flight = player.get_node("SwordFlight")
	if Game.state():
		Game.state().set_physics_process(false)
	for enemy in get_nodes_in_group("enemy"):
		enemy.set_physics_process(false)
		enemy.remove_from_group("enemy")
	# Flat test platform, like tests/test_character.gd and tests/test_wall.gd.
	var platform := StaticBody3D.new()
	platform.name = "KneeTestFloor"
	var pshape := BoxShape3D.new()
	pshape.size = Vector3(80, 1, 80)
	var pcoll := CollisionShape3D.new()
	pcoll.shape = pshape
	platform.add_child(pcoll)
	main.add_child(platform)
	platform.global_position = Vector3(100, PLATFORM_Y - 0.5, 100)
	# Ruin wall for wall-run and kick-off.
	var wall := StaticBody3D.new()
	wall.name = "RuinKneeWall"
	var wshape := BoxShape3D.new()
	wshape.size = Vector3(6.0, 3.4, 1.2)
	var wcoll := CollisionShape3D.new()
	wcoll.shape = wshape
	wall.add_child(wcoll)
	main.get_node("Ruins").add_child(wall)
	wall.global_position = Vector3(100, PLATFORM_Y + 1.7, 97.5)
	# Low box for the mantle.
	var box := StaticBody3D.new()
	box.name = "RuinKneeMantle"
	var bshape := BoxShape3D.new()
	bshape.size = Vector3(3.0, 1.2, 3.0)
	var bcoll := CollisionShape3D.new()
	bcoll.shape = bshape
	box.add_child(bcoll)
	main.get_node("Ruins").add_child(box)
	box.global_position = Vector3(112, PLATFORM_Y + 0.6, 97.0)
	await frames(5)
	await takeoff_checks()
	await jump_checks()
	await clip_checks()
	await landing_checks()
	await air_dash_checks()
	await wallrun_kickoff_checks()
	await mantle_checks()
	await flight_plunge_checks()
	_report()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func takeoff_checks() -> void:
	place(Vector3(100, PLATFORM_Y + 0.05, 100))
	await frames(12)
	var before_y: float = player.body.global_position.y
	var lowest := before_y
	var rose_each := true
	var prev := before_y
	var heights: Array[float] = []
	Input.action_press("jump")
	for i in 5:
		await step()
		var y: float = player.body.global_position.y
		heights.append(y)
		if y < lowest:
			lowest = y
		if y <= prev:
			rose_each = false
		prev = y
	Input.action_release("jump")
	release_all()
	check(lowest >= before_y - 0.0001, "takeoff: body never drops below its pre-jump height (%.4f -> lowest %.4f)" % [before_y, lowest])
	check(rose_each, "takeoff: body rises on each of the first 5 ticks after the jump press (before %.4f, ticks %s)" % [before_y, str(heights)])
	for i in 160:
		if player.is_on_floor():
			break
		await step()

func jump_checks() -> void:
	place(Vector3(100, PLATFORM_Y + 0.05, 100))
	await frames(8)
	# First physics tick after the press: upward velocity must already be applied.
	Input.action_press("jump")
	await step()
	first_tick_vy = player.velocity.y
	first_tick_pending = bool(player.jump_pending)
	_sample()
	Input.action_release("jump")
	var second_checked := false
	var second_raised := false
	for i in 160:
		if player.state == "fall" and not second_checked:
			var before: float = player.velocity.y
			Input.action_press("jump")
			await step()
			_sample()
			var after: float = player.velocity.y
			Input.action_release("jump")
			if after > before + 0.05:
				second_raised = true
			second_checked = true
			continue
		await step()
		_sample()
		if i > 12 and player.is_on_floor():
			break
	release_all()
	check(first_tick_vy > 0.0, "jump: upward velocity on the first physics tick after the press (vy %.2f)" % first_tick_vy)
	check(not first_tick_pending, "jump: no anticipation pause (jump_pending %s on the press tick)" % str(first_tick_pending))
	check(second_checked, "jump: reached an airborne fall frame for the second press check")
	check(not second_raised, "jump: a second press in mid-air does not raise velocity.y")

func _local_q(n: String) -> Quaternion:
	var rest_q: Quaternion = (player.rests[n] as Transform3D).basis.get_rotation_quaternion()
	return rest_q.inverse() * (player.parts[n] as Node3D).quaternion

func clip_checks() -> void:
	place(Vector3(100, PLATFORM_Y + 0.05, 100))
	await frames(24)
	Input.action_press("jump")
	await step()
	Input.action_release("jump")
	var start_len: float = Poses.length("Jump_Start")
	var loop_len: float = Poses.length("Jump_Loop")
	var jump_ok := false
	var fall_ok := false
	var jump_best := INF
	var fall_best := INF
	var jump_change := 0.0
	var fall_change := 0.0
	var rest_dev := 0.0
	var jump_count := 0
	var fall_count := 0
	var first := {}
	for i in 90:
		await step()
		if i > 2 and player.is_on_floor():
			break
		var state_name: String = str(player.state)
		var weight: float = float(player.get("jump_clip_weight"))
		var clock: float = float(player.get("jump_clip_clock"))
		var takeoff := state_name == "jump" and player.velocity.y > 1.0 and weight > 0.9
		var loop := state_name == "fall" and player.velocity.y < -0.5 and weight > 0.9
		if not takeoff and not loop:
			continue
		if takeoff:
			jump_ok = true
			jump_count += 1
		else:
			fall_ok = true
			fall_count += 1
		var clip_name := "Jump_Start" if takeoff else "Jump_Loop"
		var clip_t: float
		if takeoff:
			clip_t = clampf(clock * (start_len / float(player.CLIP_TAKEOFF_TIME)), 0.0, start_len)
		else:
			clip_t = fposmod(clock * float(player.CLIP_LOOP_RATE), loop_len)
		var pose: Dictionary = Poses.sample(clip_name, clip_t)
		var worst := 0.0
		for n in CLIP_PARTS:
			if not pose.has(n):
				continue
			var actual := _local_q(n)
			rest_dev = maxf(rest_dev, actual.angle_to(Quaternion.IDENTITY))
			var expected := Quaternion.from_euler(pose[n])
			worst = maxf(worst, actual.angle_to(expected))
			var key: String = clip_name + ":" + str(n)
			if first.has(key):
				var change: float = (first[key] as Quaternion).angle_to(actual)
				if takeoff:
					jump_change = maxf(jump_change, change)
				else:
					fall_change = maxf(fall_change, change)
			else:
				first[key] = actual
		if takeoff:
			jump_best = minf(jump_best, worst)
		else:
			fall_best = minf(fall_best, worst)
	release_all()
	check(jump_ok and jump_count >= 2, "air clips: takeoff uses Jump_Start clip (%d frames, weight > 0.9)" % jump_count)
	check(jump_best < 0.15, "air clips: takeoff pose matches ClipPose Jump_Start (best max-part error %.3f rad)" % jump_best)
	check(jump_change > 0.15, "air clips: takeoff pose changes over time (max part change %.2f rad)" % jump_change)
	check(fall_ok and fall_count >= 2, "air clips: airborne fall uses Jump_Loop clip (%d frames, weight > 0.9)" % fall_count)
	check(fall_best < 0.15, "air clips: airborne pose matches ClipPose Jump_Loop (best max-part error %.3f rad)" % fall_best)
	check(fall_change > 0.05, "air clips: airborne pose changes over time (max part change %.2f rad)" % fall_change)
	check(rest_dev > 0.4, "air clips: limbs are visibly posed, not near rest (max %.2f rad)" % rest_dev)

func _torso_bend_deg() -> float:
	var axis: Vector3 = player.model.global_basis.inverse() * (player.parts["head"].global_position - player.parts["torso"].global_position).normalized()
	return rad_to_deg(atan2(-axis.z, axis.y))

func _jump_land_bend() -> float:
	place(Vector3(100, PLATFORM_Y + 0.05, 100))
	await frames(12)
	Input.action_press("jump")
	await step()
	Input.action_release("jump")
	var airborne := false
	var landed := false
	var peak := 0.0
	for i in 180:
		await step()
		_sample()
		if player.state in ["jump", "fall"]:
			airborne = true
		if airborne and player.state == "land":
			landed = true
		if landed:
			peak = maxf(peak, _torso_bend_deg())
			if player.jump_clip_weight <= 0.001:
				break
	release_all()
	return peak

func _fall_land_bend() -> float:
	place(Vector3(100, PLATFORM_Y + 3.8, 100))
	var landed := false
	var peak := 0.0
	for i in 220:
		await step()
		_sample()
		if player.state == "land":
			landed = true
		if landed:
			peak = maxf(peak, _torso_bend_deg())
			if player.jump_clip_weight <= 0.001:
				break
	release_all()
	return peak

func landing_checks() -> void:
	var normal_bend: float = await _jump_land_bend()
	var high_bend: float = await _fall_land_bend()
	check(normal_bend >= 0.0 and normal_bend < 12.0, "Landing clip: normal jump torso forward bend is small (peak %.1f deg)" % normal_bend)
	check(high_bend > normal_bend + 8.0, "Landing clip: high fall torso forward bend clearly exceeds normal jump (%.1f vs %.1f deg)" % [high_bend, normal_bend])

func air_dash_checks() -> void:
	place(Vector3(100, PLATFORM_Y + 2.6, 100))
	await step()
	await step()
	player.dodge(Vector3.RIGHT)
	for i in 24:
		await step()
		_sample()
		if not bool(player.air_dashing) and player.state != "dodge":
			break
	release_all()

func wallrun_kickoff_checks() -> void:
	place(Vector3(100, PLATFORM_Y + 0.05, 99.75), 0.0)
	await frames(5)
	Input.action_press("move_forward")
	await frames(10)
	Input.action_press("jump")
	await frames(2)
	Input.action_release("jump")
	var entered := false
	var frames_in := 0
	for i in 120:
		await step()
		_sample()
		if player.state == "wallrun":
			entered = true
			frames_in += 1
			if frames_in >= 8:
				break
	if not entered:
		release_all()
		return
	Input.action_press("jump")
	await step()
	_sample("kickoff" if player.state == "jump" else "")
	Input.action_release("jump")
	for i in 4:
		await step()
		_sample("kickoff" if player.state == "jump" else "")
	release_all()

func mantle_checks() -> void:
	place(Vector3(112, PLATFORM_Y + 0.05, 99.15), 0.0)
	await frames(14)
	Input.action_press("jump")
	await step()
	_sample()
	Input.action_release("jump")
	if player.state == "climb":
		for i in 120:
			await step()
			_sample()
			if player.state != "climb" and player.is_on_floor():
				break
	else:
		await frames(20)
	release_all()

func flight_plunge_checks() -> void:
	var px := 10.0
	var pz := 10.0
	var g: float = float(terrain.data.get_height(Vector3(px, 0.0, pz)))
	release_all()
	if flight.active:
		flight.dismount("test")
	Game.vitals().reset()
	player.velocity = Vector3.ZERO
	player.jump_pending = false
	player.jump_buffer = 0.0
	player.global_position = Vector3(px, g + 0.05, pz)
	player.fall_peak = player.global_position.y
	player.model.rotation = Vector3.ZERO
	player._set_state("idle")
	rig.yaw = 0.0
	await frames(8)
	Input.action_press("fly")
	await step()
	_sample()
	Input.action_release("fly")
	for i in 30:
		await step()
		_sample()
		if player.state != "fly":
			break
	player.global_position = Vector3(px, g + 11.0, pz)
	player.velocity = Vector3.ZERO
	await frames(4)
	Input.action_press("attack")
	await step()
	_sample()
	Input.action_release("attack")
	for i in 150:
		await step()
		_sample()
		if not flight.active and player.state != "plunge":
			break
	release_all()

func _report() -> void:
	var allw: Array = worst.get("all", [0.0, 0.0])
	check(float(allw[0]) >= -2.0 and float(allw[1]) >= -2.0, "All sampled frames keep both knees bending forward: min L %.1f R %.1f deg" % [float(allw[0]), float(allw[1])])
	for key in REQUIRED:
		var ok_sampled: bool = sampled.has(key) and (worst.has(key))
		check(ok_sampled, "Sampled state %s" % key)
		if ok_sampled:
			var w: Array = worst[key]
			var ok: bool = float(w[0]) >= -2.0 and float(w[1]) >= -2.0
			var detail := ""
			if first_bad.has(key):
				detail += " (%s)" % str(first_bad[key])
			if first_bad.has(key + "_r"):
				detail += " (%s)" % str(first_bad[key + "_r"])
			check(ok, "Knees bend forward in %s: min L %.1f R %.1f deg%s" % [key, float(w[0]), float(w[1]), detail])
