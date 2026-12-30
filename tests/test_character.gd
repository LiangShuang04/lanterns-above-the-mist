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
	await combat_checks(main.get_node("Player"))
	await running_checks(main, main.get_node("Player"))
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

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
