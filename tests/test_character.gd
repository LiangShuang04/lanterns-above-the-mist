extends "res://tests/run_tests.gd"
## Standalone entry point for the lead's team test runner.
func _initialize() -> void:
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("Test suite timed out")
		quit(1)
	)

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	var platform := StaticBody3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(100, 1, 100)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	platform.add_child(collision)
	main.add_child(platform)
	platform.position = Vector3(100, 29.5, 100)
	await camera_checks(main, main.get_node("Player"))
	await combat_checks(main.get_node("Player"))
	await gait_checks(main, main.get_node("Player"))
	await running_checks(main, main.get_node("Player"))
	await movement_kit_checks(main.get_node("Player"))
	await camera_option_checks(main.get_node("Player"))
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _exclusions(player: Node3D) -> Array:
	var list: Array = [player.get_rid()]
	for node in player.find_children("*", "CollisionObject3D", true, false):
		list.append(node.get_rid())
	return list

func _camera_inside(player: Node3D, camera: Camera3D) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.03
	query.shape = sphere
	query.collision_mask = 3
	query.exclude = _exclusions(player)
	query.transform = Transform3D(Basis.IDENTITY, camera.global_position)
	return not player.get_world_3d().direct_space_state.intersect_shape(query, 4).is_empty()

func camera_checks(main: Node3D, player: CharacterBody3D) -> void:
	await frames(20)
	var spawn: Vector3 = player.global_position
	var rig = player.get_node("CameraRig")
	var views := [["start", 0.0, 20.0], ["walk", 150.0, 25.0], ["toward", -30.0, 5.0], ["sun", null, 8.0], ["high", 60.0, 50.0]]
	for v in views:
		player.global_position = spawn
		player.velocity = Vector3.ZERO
		var yaw: float
		if v[0] == "sun":
			var sun := main.get_node_or_null("Sun") as DirectionalLight3D
			yaw = 0.0
			if sun:
				var to_sun := sun.global_transform.basis.z
				yaw = atan2(-to_sun.x, -to_sun.z)
		else:
			yaw = deg_to_rad(float(v[1]))
		rig.yaw = yaw
		rig.pitch = deg_to_rad(v[2])
		await frames(30)
		var head: Vector3 = player.parts.head.global_position + Vector3.UP * 0.05
		var clearance: float = rig.camera.global_position.distance_to(head)
		check(clearance >= 0.8 and not _camera_inside(player, rig.camera), "Camera %s view: %.2f m from head, clear of shapes" % [v[0], clearance])
	# A ruin wall between the rig and the camera: the camera stops in front of it.
	player.global_position = spawn
	player.velocity = Vector3.ZERO
	rig.yaw = 0.0
	rig.pitch = deg_to_rad(20.0)
	await frames(30)
	var wall := StaticBody3D.new()
	var wall_shape := BoxShape3D.new()
	wall_shape.size = Vector3(4, 4, 0.4)
	var wall_collider := CollisionShape3D.new()
	wall_collider.shape = wall_shape
	wall.add_child(wall_collider)
	main.add_child(wall)
	wall.global_position = spawn + Vector3(0, 1.5, 3.0)
	await frames(3)
	var pulled: float = rig.camera.global_position.distance_to(rig.global_position)
	await frames(12)
	var front_face: float = wall.global_position.z - 0.2
	var camera_z: float = rig.camera.global_position.z
	var head: Vector3 = player.parts.head.global_position + Vector3.UP * 0.05
	check(pulled < 3.2, "Camera pulls in instantly on a wall hit: %.2f m in 3 frames" % pulled)
	check(camera_z < front_face - 0.02 and not _camera_inside(player, rig.camera) and rig.camera.global_position.distance_to(head) > 0.8, "Camera stops in front of ruin wall: z %.2f vs face %.2f" % [camera_z, front_face])
	wall.queue_free()
	await frames(2)
	var opening: float = rig.camera.global_position.distance_to(rig.global_position)
	await frames(30)
	var recovered: float = rig.camera.global_position.distance_to(rig.global_position)
	check(opening < 5.5 and recovered > 6.0, "Camera eases back out after the wall: %.2f m after 2 frames, %.2f m after 0.5 s" % [opening, recovered])
	# An obstacle closer than the minimum distance hides the player model instead.
	var close_wall := StaticBody3D.new()
	var close_shape := BoxShape3D.new()
	close_shape.size = Vector3(4, 4, 0.4)
	var close_collider := CollisionShape3D.new()
	close_collider.shape = close_shape
	close_wall.add_child(close_collider)
	main.add_child(close_wall)
	close_wall.global_position = spawn + Vector3(0, 1.5, 0.6)
	await frames(6)
	check(not _camera_inside(player, rig.camera) and not player.model.visible, "Camera closer than 0.8 m is clear and hides the player model")
	close_wall.queue_free()
	await frames(10)
	check(player.model.visible, "Player model returns when the camera has room")

func gait_checks(main: Node3D, player: CharacterBody3D) -> void:
	player.global_position = Vector3(100, 30.05, 100)
	player.velocity = Vector3.ZERO
	Input.action_release("sprint")
	await frames(50)
	Input.action_press("move_forward")
	await frames(90)
	var samples := 120
	var flight := 0
	var opposite := 0
	var opposed_hands := 0
	var hip_min := INF
	var hip_max := -INF
	var hand_peak := 0.0
	var swing_min_knee := 180.0
	var toe_knee := 0.0
	var toe_delta := INF
	for i in samples:
		await frames(1)
		var f_global: float = fposmod(player.phase, TAU) / TAU
		var forward: Vector3 = -player.model.global_basis.z
		var ground: float = player.global_position.y
		var hip: float = player.parts.pelvis.global_position.y - ground
		hip_min = minf(hip_min, hip)
		hip_max = maxf(hip_max, hip)
		var soles := {}
		var lf: float = (player.parts.foot_l.global_position - player.global_position).dot(forward)
		var rf: float = (player.parts.foot_r.global_position - player.global_position).dot(forward)
		for side in ["l", "r"]:
			soles[side] = player.parts["foot_" + side].global_position.y - ground - 0.235
			var hand_y: float = player.parts["hand_" + side].global_position.y - ground
			hand_peak = maxf(hand_peak, hand_y)
			var f: float = fposmod(f_global + (0.5 if side == "r" else 0.0), 1.0)
			var knee: float = rad_to_deg((player.parts["thigh_" + side].global_position - player.parts["shin_" + side].global_position).angle_to(player.parts["foot_" + side].global_position - player.parts["shin_" + side].global_position))
			if f > 0.3:
				swing_min_knee = minf(swing_min_knee, knee)
			if absf(f - 0.3) < toe_delta:
				toe_delta = absf(f - 0.3)
				toe_knee = knee
		if soles.l >= 0.03 and soles.r >= 0.03:
			flight += 1
		if lf * rf < 0:
			opposite += 1
		if (player.parts.hand_l.global_position - player.global_position).dot(forward) * lf < 0 and (player.parts.hand_r.global_position - player.global_position).dot(forward) * rf < 0:
			opposed_hands += 1
	Input.action_release("move_forward")
	check(flight >= int(samples * 0.15), "Run flight: %.1f%% of frames both feet >= 3 cm off the ground" % (100.0 * flight / samples))
	check(opposite >= int(samples * 0.96), "Run opposite feet: %.1f%%" % (100.0 * opposite / samples))
	check(opposed_hands >= int(samples * 0.96), "Run hands opposite feet: %.1f%%" % (100.0 * opposed_hands / samples))
	check(toe_knee >= 155.0, "Run trailing leg straight at toe-off: knee %.1f degrees" % toe_knee)
	check(swing_min_knee <= 90.0, "Run swing heel fold: min knee %.1f degrees" % swing_min_knee)
	check(hand_peak >= 1.0 and hand_peak <= 1.35, "Run forward hand peak %.3f m above the feet" % hand_peak)
	var bob: float = hip_max - hip_min
	check(bob >= 0.03 and bob <= 0.08, "Run pelvis bob: %.1f cm" % (bob * 100.0))

func running_checks(main: Node3D, player: CharacterBody3D) -> void:
	player.global_position = Vector3(100, 30.05, 100)
	player.velocity = Vector3.ZERO
	player.get_node("CameraRig").yaw = 0
	await frames(60)
	Input.action_press("move_forward")
	await frames(90)
	var opposite := 0
	var opposed_hands := 0
	var phase_total := 0.0
	var elbow_sum := 0.0
	var maximum_elbow := 0.0
	var old_phase: float = player.phase
	var previous := Vector3.ZERO
	var changes := 0.0
	var sample_count := 0
	for i in 120:
		await frames(1)
		var forward: Vector3 = -player.model.global_basis.z
		var left: Vector3 = player.parts.foot_l.global_position - player.global_position
		var right: Vector3 = player.parts.foot_r.global_position - player.global_position
		var l: float = left.dot(forward)
		var r: float = right.dot(forward)
		if l * r < 0:
			opposite += 1
		if (player.parts.hand_l.global_position - player.global_position).dot(forward) * l < 0 and (player.parts.hand_r.global_position - player.global_position).dot(forward) * r < 0:
			opposed_hands += 1
		var elbow: Vector3 = player.parts.fore_l.global_position
		var angle := rad_to_deg((player.parts.arm_l.global_position - elbow).angle_to(player.parts.hand_l.global_position - elbow))
		elbow_sum += angle
		maximum_elbow = maxf(maximum_elbow, angle)
		phase_total += fposmod(player.phase - old_phase, TAU)
		old_phase = player.phase
		if i % 7 == 0:
			if sample_count > 0:
				changes += left.distance_to(previous)
			previous = left
			sample_count += 1
	Input.action_release("move_forward")
	check(opposite >= 96, "Run opposite feet: %.1f%%" % (opposite / 1.2))
	check(opposed_hands >= 96, "Run hands opposite feet: %.1f%%" % (opposed_hands / 1.2))
	check(elbow_sum / 120.0 > 70 and elbow_sum / 120.0 < 120 and maximum_elbow < 150, "Run elbow mean %.1f degrees, maximum %.1f" % [elbow_sum / 120.0, maximum_elbow])
	var cadence := phase_total / TAU / 2.0
	check(cadence > 1.3 and cadence < 1.5, "Run cadence %.3f cycles/s per leg" % cadence)
	var change := changes / (sample_count - 1)
	check(change > 0.15, "Run foot pose change per 0.117s: %.3f m" % change)
	await frames(60)
	for side in ["left", "right"]:
		var palm: Node3D = player.get_hand(side)
		var hand := palm.get_parent() as MeshInstance3D
		check(hand != null and hand.get_aabb().has_point(palm.position) and palm.basis.y.dot(Vector3.RIGHT if side == "left" else Vector3.LEFT) > 0.99, "%s grip inside glove palm; +Y grip axis" % side)
	var target := Node3D.new()
	main.add_child(target)
	target.global_position = player.global_position + player.model.global_basis * Vector3(-0.12, 1.2, -0.3)
	player.set_off_hand_target(target)
	await frames(20)
	var error: float = player.get_hand("left").global_position.distance_to(target.global_position)
	check(error < 0.03, "Off hand palm follows weapon target: %.4f m" % error)
	player.set_off_hand_target(null)
	target.queue_free()
	await frames(20)
	check(player.off_hand_weight == 0, "Off hand releases safely")
	var enemies := get_nodes_in_group("enemy")
	check(not enemies.is_empty(), "Integrated enemy exists for camera collision test")
	if enemies.is_empty():
		return
	var enemy: CharacterBody3D = enemies[0]
	enemy.set_physics_process(false)
	enemy.set_process(false)
	var collider: CollisionShape3D = enemy.get_node("CollisionShape3D") if enemy.has_node("CollisionShape3D") else null
	if collider == null:
		for child in enemy.get_children():
			if child is CollisionShape3D:
				collider = child
	var rig = player.get_node("CameraRig")
	rig.yaw = 0
	rig.pitch = 0
	await frames(15)
	enemy.global_position = rig.global_position + Vector3.BACK * 3.0 - collider.position
	await frames(10)
	var capsule := collider.shape as CapsuleShape3D
	var local := collider.to_local(rig.camera.global_position)
	var axis_y := clampf(local.y, -capsule.height * 0.5 + capsule.radius, capsule.height * 0.5 - capsule.radius)
	var clearance := local.distance_to(Vector3(0, axis_y, 0)) - capsule.radius
	check(clearance > 0.15 and rig.camera.global_position.distance_to(rig.global_position) < 3.0, "Camera blocks actual enemy layer %d: clearance %.3f m" % [enemy.collision_layer, clearance])

func physics_steps(count: int) -> void:
	for i in count:
		await physics_frame

func tap(action: String) -> void:
	Input.action_press(action)
	await physics_frame
	await physics_frame
	Input.action_release(action)

func place(player: Node3D, pos := Vector3(100, 30.05, 100)) -> void:
	for action in ["move_forward", "move_back", "move_left", "move_right", "sprint", "jump", "dodge", "attack"]:
		Input.action_release(action)
	if player.state == "ragdoll":
		player.set_ragdoll(false)
	player.set_meditating(false)
	player.attack_clock = -1.0
	player.cast_clock = -1.0
	player.dodge_clock = -1.0
	player.invulnerable = false
	player.air_dashing = false
	player.air_dash_available = true
	player.air_leap_available = true
	player.air_leap_clock = -1.0
	player.leap_float_clock = 0.0
	player.jump_pending = false
	player.jump_buffer = 0.0
	player.attack_buffer = ""
	player.attack_buffer_clock = 0.0
	player.dodge_buffer = Vector3.ZERO
	player.dodge_buffer_clock = 0.0
	player.landing_compression = 0.0
	player.landing_penalty = 0.0
	player.stagger = 0.0
	player.coyote_clock = 0.0
	player.flinch = Vector3.ZERO
	player.recovering = false
	player.recovery_pose.clear()
	player.global_position = pos
	player.velocity = Vector3.ZERO
	player.fall_peak = pos.y
	player.model.rotation.y = 0.0
	player.get_node("CameraRig").yaw = 0.0
	player._set_state("idle")

func movement_kit_checks(player: Node3D) -> void:
	await leap_checks(player)
	await air_dash_checks(player)
	await feel_checks(player)
	await cast_checks(player)
	await meditate_checks(player)
	await run_style_checks(player)

func _single_jump_apex(player: Node3D) -> float:
	place(player)
	await physics_steps(20)
	await tap("jump")
	var apex := 0.0
	for i in 90:
		await physics_frame
		apex = maxf(apex, player.global_position.y - 30.0)
		if i > 20 and player.is_on_floor():
			break
	return apex

func leap_checks(player: Node3D) -> void:
	var base_apex: float = await _single_jump_apex(player)
	place(player)
	await physics_steps(20)
	await tap("jump")
	for i in 30:
		await physics_frame
		if not player.is_on_floor():
			break
	await physics_steps(6)
	var airborne: bool = not player.is_on_floor()
	await tap("jump")
	var leap_started: bool = player.air_leap_clock >= 0.0 and not player.air_leap_available and player.velocity.y > 2.5
	var apex := 0.0
	var arm_out := 0.0
	var collar_drift := 0.0
	var scarf_rest: Quaternion = player.rests["scarf"].basis.get_rotation_quaternion()
	var second_tap_stacked := false
	for i in 150:
		await physics_frame
		apex = maxf(apex, player.global_position.y - 30.0)
		arm_out = maxf(arm_out, absf(player.parts.arm_l.rotation.z))
		collar_drift = maxf(collar_drift, rad_to_deg((player.parts.scarf.quaternion as Quaternion).angle_to(scarf_rest)))
		if i == 10:
			var before_tap: float = player.velocity.y
			await tap("jump")
			second_tap_stacked = player.velocity.y > before_tap + 0.1
		if i > 20 and player.is_on_floor():
			break
	check(airborne and leap_started, "Air leap starts once airborne (available=%s)" % str(player.air_leap_available))
	check(apex > base_apex + 0.35 and apex >= 1.1, "Air leap is higher and floaty: apex %.2f m vs single jump %.2f m" % [apex, base_apex])
	check(arm_out >= 0.8 and collar_drift < 1.0, "Air leap arms-out pose keeps collar at rest: arm %.2f rad, collar drift %.2f deg" % [arm_out, collar_drift])
	check(player.is_on_floor() and player.air_leap_available and player.air_leap_clock < 0.0, "Air leap recharges on landing")
	check(not second_tap_stacked, "Second airborne jump mid-leap does not stack")
	# Recharged leap works again after landing.
	await tap("jump")
	for i in 30:
		await physics_frame
		if not player.is_on_floor():
			break
	await physics_steps(4)
	await tap("jump")
	await physics_frame
	check(player.air_leap_clock >= 0.0 and not player.air_leap_available, "Air leap can be used again after landing recharge")

func air_dash_checks(player: Node3D) -> void:
	place(player, Vector3(100, 33.0, 100))
	await physics_frame
	await physics_frame
	var start: Vector3 = player.global_position
	player.dodge(Vector3.RIGHT)
	var started: bool = player.state == "dodge" and player.air_dashing
	var max_speed := 0.0
	var max_drop := 0.0
	for i in 14:
		await physics_frame
		max_speed = maxf(max_speed, Vector2(player.velocity.x, player.velocity.z).length())
		max_drop = maxf(max_drop, start.y - player.global_position.y)
	var dash_dist := Vector2(player.global_position.x - start.x, player.global_position.z - start.z).length()
	check(started, "Airborne dodge starts an air dash")
	check(dash_dist >= 1.2 and dash_dist <= 3.0 and max_speed >= 9.0, "Air dash short fast burst: %.2f m at %.1f m/s" % [dash_dist, max_speed])
	check(max_drop < 0.5, "Air dash stays near its height: dropped %.2f m" % max_drop)
	# One air dash per airtime.
	var second_state: bool = player.state == "dodge"
	player.dodge(Vector3.RIGHT)
	await physics_frame
	var second_dashed: bool = player.air_dashing or player.state == "dodge"
	check(not second_state and not second_dashed, "Only one air dash per airtime")
	# Recharges after landing.
	place(player)
	await physics_steps(20)
	await tap("jump")
	for i in 30:
		await physics_frame
		if not player.is_on_floor():
			break
	await physics_steps(4)
	player.dodge(Vector3.LEFT)
	await physics_frame
	check(player.air_dashing and player.dodge_vector.dot(Vector3.LEFT) > 0.9, "Air dash recharges on landing")

func feel_checks(player: Node3D) -> void:
	# Coyote time: a jump just after leaving a ledge is a normal jump, not an air leap.
	place(player, Vector3(100, 30.05, 50.8))
	await physics_steps(20)
	Input.action_press("move_forward")
	for i in 60:
		await physics_frame
		if not player.is_on_floor():
			break
	Input.action_release("move_forward")
	Input.action_press("jump")
	await physics_frame
	await physics_frame
	Input.action_release("jump")
	var coyote_leap_available: bool = player.air_leap_available
	var coyote_vy := 0.0
	var coyote_apex := 0.0
	for i in 80:
		await physics_frame
		coyote_vy = maxf(coyote_vy, player.velocity.y)
		coyote_apex = maxf(coyote_apex, player.global_position.y - 30.0)
		if i > 20 and player.is_on_floor():
			break
	check(coyote_leap_available and coyote_vy > 2.5 and coyote_vy <= 3.3 and coyote_apex <= 0.75, "Coyote jump %.2f s after leaving ledge is a normal jump (vy %.2f, apex %.2f)" % [COYOTE_TIME, coyote_vy, coyote_apex])
	# Jump buffer: pressing jump just before touchdown jumps again on landing.
	place(player)
	await physics_steps(20)
	await tap("jump")
	var pressed := false
	var buffered_jump := false
	for i in 120:
		await physics_frame
		if not pressed and not player.is_on_floor() and player.velocity.y < 0.0 and player.global_position.y - 30.0 < 0.32:
			Input.action_press("jump")
			await physics_frame
			await physics_frame
			Input.action_release("jump")
			pressed = true
			continue
		if pressed and not player.is_on_floor() and player.velocity.y > 1.5:
			buffered_jump = true
			break
	check(pressed and buffered_jump, "Buffered jump before touchdown fires on landing")
	# Attack buffer: a press near the end of an attack starts the next attack.
	place(player)
	await physics_steps(20)
	var heavy_hits := [0]
	var heavy_cb := func(kind: String):
		if kind == "heavy":
			heavy_hits[0] += 1
	player.attack_landed.connect(heavy_cb)
	var light_delay: float = player.play_attack("light")
	var early_buffered: float = 0.0
	for i in 40:
		await physics_frame
		if player.attack_clock >= 0.1 and player.attack_clock < 0.14:
			early_buffered = player.play_attack("heavy")
			break
	var early_started := false
	var heavy_buffered_ok := false
	for i in 120:
		await physics_frame
		if player.attack_clock >= 0.55 and player.state == "attack":
			var late_press: float = player.play_attack("heavy")
			check(late_press == 0.0, "Busy attack press returns 0")
			break
		if i > 70:
			break
	for i in 100:
		await physics_frame
		if player.state == "attack" and player.attack_kind == "heavy":
			heavy_buffered_ok = true
		if heavy_hits[0] > 0:
			break
	player.attack_landed.disconnect(heavy_cb)
	check(light_delay == 0.28 and early_buffered == 0.0, "Attack contact delay %.2f, busy press returns %.2f" % [light_delay, early_buffered])
	check(heavy_buffered_ok and heavy_hits[0] == 1, "Buffered heavy attack starts near the end of the light attack and lands once")
	# Dodge buffer: a dodge just before the end chains a second dodge.
	place(player)
	await physics_steps(20)
	player.dodge(Vector3.RIGHT)
	var dodge_queued := false
	for i in 60:
		await physics_frame
		if player.state == "dodge" and not player.air_dashing and player.dodge_clock >= 0.45 and player.dodge_clock < 0.50:
			player.dodge(Vector3.LEFT)
			dodge_queued = player.dodge_buffer_clock > 0.0 and player.dodge_buffer.x < -0.5
			break
	var second_dodge := false
	for i in 60:
		await physics_frame
		if player.state == "dodge" and player.dodge_vector.x < -0.5:
			second_dodge = true
			break
	check(dodge_queued and second_dodge, "Buffered dodge chains after the current dodge ends")
	# Snappy ground accel/decel and turning.
	place(player)
	await physics_steps(20)
	Input.action_press("move_forward")
	await physics_steps(6)
	var accel_speed := Vector2(player.velocity.x, player.velocity.z).length()
	Input.action_release("move_forward")
	await physics_steps(4)
	var stop_speed := Vector2(player.velocity.x, player.velocity.z).length()
	check(accel_speed >= 4.8 and stop_speed <= 0.05, "Snappy ground accel %.2f m/s in 6 ticks, stop %.2f m/s in 4 ticks" % [accel_speed, stop_speed])
	Input.action_press("move_forward")
	await physics_steps(10)
	Input.action_release("move_forward")
	Input.action_press("move_right")
	await physics_steps(12)
	var facing: Vector3 = -player.model.global_basis.z
	var want: Vector3 = Vector3(1, 0, 0)
	var turn_error := rad_to_deg(facing.angle_to(want))
	Input.action_release("move_right")
	check(turn_error < 8.0, "Snappy turning: %.1f degrees off after 0.2 s" % turn_error)
	# Landing crouch scales with fall speed and does not lock input.
	var low: Dictionary = await _drop_and_measure(player, 30.6)
	var high: Dictionary = await _drop_and_measure(player, 32.0)
	check(high.comp > low.comp + 0.05 and high.dip > low.dip + 0.03 and high.comp <= 0.35, "Landing crouch scales with fall speed: %.2f vs %.2f (dip %.3f vs %.3f)" % [high.comp, low.comp, high.dip, low.dip])
	var long_drop: Dictionary = await _drop_and_measure(player, 33.9)
	check(not long_drop.ragdoll, "Hard landing stays in control (no ragdoll): comp %.2f" % long_drop.comp)
	Input.action_press("move_forward")
	await physics_steps(22)
	var landing_speed := Vector2(player.velocity.x, player.velocity.z).length()
	Input.action_release("move_forward")
	check(landing_speed >= 4.5, "Landing never locks input long: %.2f m/s within 0.37 s" % landing_speed)

const COYOTE_TIME := 0.12

func _drop_and_measure(player: Node3D, height: float) -> Dictionary:
	place(player, Vector3(100, height, 100))
	var ragdolled := false
	var comp := 0.0
	var dip := 0.0
	var landed := false
	for i in 80:
		await physics_frame
		if player.state == "ragdoll":
			ragdolled = true
			break
		comp = maxf(comp, player.landing_compression)
		dip = maxf(dip, -player.body.position.y)
		if player.is_on_floor() and i > 5:
			landed = true
			break
	return {"comp": comp, "dip": dip, "ragdoll": ragdolled, "landed": landed}

func cast_checks(player: Node3D) -> void:
	place(player)
	await physics_steps(20)
	check(player.play_cast("bogus") == 0.0, "Unknown cast kind returns 0")
	var signatures := {}
	for kind in ["bolt", "beam", "area", "charge"]:
		place(player)
		await physics_steps(20)
		var emitted := [0, ""]
		var cb := func(k: String):
			emitted[0] += 1
			emitted[1] = k
		player.cast_released.connect(cb)
		var delay: float = player.play_cast(kind)
		var busy_ret: float = player.play_cast("bolt")
		var steps := 0
		var release_step := -1
		while player.state == "cast" and steps < 120:
			await physics_frame
			steps += 1
			if release_step < 0 and emitted[0] > 0:
				release_step = steps
			if steps == int(round(delay * 0.8 * 60.0)):
				signatures[kind] = [player.parts.hand_r.global_position - player.global_position, player.parts.hand_l.global_position - player.global_position]
		player.cast_released.disconnect(cb)
		var expected := delay * 60.0
		check(delay > 0.0 and busy_ret == 0.0 and emitted[0] == 1 and emitted[1] == kind and absf(release_step - expected) <= 2.5, "%s cast delay %.2f s, released once at %.2f s" % [kind, delay, release_step / 60.0])
		check(player.state == "idle", "%s cast recovers to idle" % kind)
	var kinds := signatures.keys()
	var min_distinct := INF
	for i in kinds.size():
		for j in range(i + 1, kinds.size()):
			var a: Array = signatures[kinds[i]]
			var b: Array = signatures[kinds[j]]
			min_distinct = minf(min_distinct, maxf((a[0] as Vector3).distance_to(b[0]), (a[1] as Vector3).distance_to(b[1])))
	check(kinds.size() == 4 and min_distinct > 0.2, "Each cast has a distinct hand/arm pose (min hand separation %.2f m)" % min_distinct)

func meditate_checks(player: Node3D) -> void:
	place(player)
	await physics_steps(20)
	player.set_meditating(true)
	var entered: bool = player.state == "meditate"
	await physics_steps(40)
	var pelvis_y: float = player.parts.pelvis.global_position.y - player.global_position.y
	var foot_l: Vector3 = player.parts.foot_l.global_position - player.global_position
	var foot_r: Vector3 = player.parts.foot_r.global_position - player.global_position
	var knee_l: Vector3 = player.parts.shin_l.global_position - player.global_position
	var hand_l: Vector3 = player.parts.hand_l.global_position - player.global_position
	check(entered and pelvis_y < 0.6 and pelvis_y > 0.2, "Meditate enters cross-legged seated pose: pelvis %.2f m" % pelvis_y)
	check(absf(foot_l.x) < 0.25 and absf(foot_r.x) < 0.25 and foot_l.x * foot_r.x < 0.0 and absf(knee_l.x) > 0.25, "Meditate legs folded: feet x %.2f/%.2f, knee out %.2f" % [foot_l.x, foot_r.x, absf(knee_l.x)])
	check(hand_l.y > 0.3 and hand_l.y < 0.7, "Meditate hands rest low at the knees: %.2f m" % hand_l.y)
	var min_y := INF
	var max_y := -INF
	var min_torso := INF
	var max_torso := -INF
	for i in 120:
		await physics_frame
		min_y = minf(min_y, player.body.position.y)
		max_y = maxf(max_y, player.body.position.y)
		min_torso = minf(min_torso, player.parts.torso.rotation.x)
		max_torso = maxf(max_torso, player.parts.torso.rotation.x)
		if player.state != "meditate":
			break
	check(player.state == "meditate" and max_y - min_y > 0.008 and max_torso - min_torso > 0.015, "Meditate hovers and breathes (hover %.3f m, torso %.3f rad)" % [max_y - min_y, max_torso - min_torso])
	await tap("move_forward")
	await physics_frame
	await physics_frame
	check(player.state != "meditate", "Movement input ends meditation")
	place(player)
	await physics_steps(20)
	player.set_meditating(true)
	await physics_steps(10)
	player.hit_react(player.global_position + Vector3.FORWARD, 1.0)
	check(player.state != "meditate" and player.flinch.length() > 0.0, "A hit ends meditation and flinches")
	player.set_meditating(true)
	await physics_frame
	player.set_meditating(false)
	check(player.state == "idle" and player.meditate_weight >= 0.0, "set_meditating(false) returns to idle")

func run_style_checks(player: Node3D) -> void:
	place(player)
	await physics_steps(20)
	Input.action_press("move_forward")
	await physics_steps(95)
	var lean_deg := -rad_to_deg(player.parts.torso.rotation.x)
	var pelvis_amp := 0.0
	var torso_local_amp := 0.0
	var counter := 0
	var total := 0
	for i in 80:
		await physics_frame
		var pelvis_yaw: float = player.parts.pelvis.rotation.y
		var torso_local: float = player.parts.torso.rotation.y
		pelvis_amp = maxf(pelvis_amp, absf(pelvis_yaw))
		torso_local_amp = maxf(torso_local_amp, absf(torso_local))
		if absf(pelvis_yaw) > 0.03 and pelvis_yaw * torso_local < 0.0:
			counter += 1
		total += 1
	Input.action_release("move_forward")
	check(player.state == "run" and lean_deg >= 10.0 and lean_deg <= 15.0, "Full-run torso lean %.2f degrees (10-15)" % lean_deg)
	check(pelvis_amp >= 0.10 and torso_local_amp >= 0.16 and counter >= total * 7 / 10, "Visible hip/shoulder counter-rotation: pelvis %.2f rad, torso %.2f rad, opposed %d/%d" % [pelvis_amp, torso_local_amp, counter, total])
	# Ground dodge rolls with i-frames; invulnerable during the dodge window.
	place(player)
	await physics_steps(20)
	var start: Vector3 = player.global_position
	player.dodge(Vector3.RIGHT)
	var active := 0
	var window_ok := true
	var roll := 0.0
	for i in 40:
		await physics_frame
		if player.invulnerable:
			active += 1
			window_ok = window_ok and player.dodge_clock >= 0.1 - 0.0001 and player.dodge_clock < 0.4 + 0.0001
		roll = maxf(roll, absf(player.body.rotation.x))
	var distance: float = player.global_position.distance_to(start)
	check(active >= 16 and active <= 19 and window_ok and not player.invulnerable, "Ground dodge i-frames deterministic: %d physics ticks" % active)
	check(distance >= 1.5 and roll > 0.25, "Ground dodge reads as a dash/roll: %.2f m, body tilt %.2f rad" % [distance, roll])
	place(player)
	await physics_steps(20)
	player.dodge(Vector3.RIGHT)
	await physics_steps(8)
	var protected: bool = player.invulnerable
	player.hit_react(player.global_position + Vector3.FORWARD, 3.0)
	check(protected and player.flinch.length() == 0.0 and player.state == "dodge", "Dodge i-frames ignore hits")
	# Hit reaction flinches away from the source and scales with strength.
	place(player)
	await physics_steps(20)
	player.hit_react(player.global_position + Vector3.FORWARD * 2.0, 1.0)
	var weak: float = player.flinch.length()
	var weak_away: bool = player.flinch.x > 0.0
	await physics_steps(30)
	player.hit_react(player.global_position + Vector3.FORWARD * 2.0, 3.0)
	var strong: float = player.flinch.length()
	await physics_steps(2)
	var torso_away: float = player.parts.torso.rotation.x
	check(weak_away and weak > 0.03 and strong > weak * 2.0 and torso_away > 0.05, "Hit reaction flinches away and scales: %.3f -> %.3f rad, torso %.2f" % [weak, strong, torso_away])
	await physics_steps(30)
	player.hit_react(player.global_position + player.model.global_basis.x * 2.0, 2.0)
	check(player.flinch.z > 0.05 and absf(player.flinch.x) < 0.05, "Hit reaction flinches away from the side (roll %.2f)" % player.flinch.z)
	player.flinch = Vector3.ZERO

func camera_option_checks(player: Node3D) -> void:
	var rig = player.get_node("CameraRig")
	var st = Game.state()
	var settings: Dictionary = {}
	if st and "settings" in st and st.get("settings") is Dictionary:
		settings = st.get("settings")
	var saved := float(settings.get("mouse_sensitivity", 1.0))
	settings["mouse_sensitivity"] = 2.0
	rig.options_script = null
	rig.yaw = 0.0
	rig.pitch = 0.0
	rig._apply_look(Vector2(100, 50))
	var expected_yaw: float = -100.0 * float(rig.SENSITIVITY) * 2.0
	var expected_pitch: float = 50.0 * float(rig.SENSITIVITY) * 2.0
	check(is_equal_approx(rig.yaw, expected_yaw) and is_equal_approx(rig.pitch, expected_pitch), "Camera mouse sensitivity from settings: yaw %.4f, pitch %.4f" % [rig.yaw, rig.pitch])
	settings["mouse_sensitivity"] = saved
	var fake := GDScript.new()
	fake.source_code = "extends RefCounted\nstatic func invert_y() -> bool:\n\treturn true\n"
	fake.reload()
	rig.options_script = fake
	rig.yaw = 0.0
	rig.pitch = 0.0
	rig._apply_look(Vector2(0, 40))
	var scale: float = rig.SENSITIVITY * float(settings.get("mouse_sensitivity", 1.0))
	check(rig.yaw == 0.0 and is_equal_approx(rig.pitch, -40.0 * scale), "Camera invert-Y from options.gd: pitch %.4f" % rig.pitch)
	rig.options_script = null
	rig.yaw = 0.0
	rig.pitch = 0.0
	rig._apply_look(Vector2(10, 0))
	check(is_equal_approx(rig.yaw, -10.0 * scale), "Camera mouse look uses settings sensitivity: yaw %.4f" % rig.yaw)
	var prior_mode := Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	rig.yaw = 0.0
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(10, 0)
	rig._unhandled_input(motion)
	check(rig.yaw == 0.0, "Camera ignores mouse look while the cursor is free")
	Input.mouse_mode = prior_mode
	rig.pitch = deg_to_rad(20.0)
