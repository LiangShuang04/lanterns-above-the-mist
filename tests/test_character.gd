extends "res://tests/run_tests.gd"
## Standalone entry point for the lead's team test runner.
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
