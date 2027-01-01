extends "res://tests/run_tests.gd"
## Story 006: player turns head to a point.

var player: CharacterBody3D
var model: Node3D
var rig: Node3D
var head: Node3D
var rest_q: Quaternion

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
	player = main.get_node("Player") as CharacterBody3D
	model = player.get_node("Model") as Node3D
	rig = player.get_node("CameraRig") as Node3D
	head = player.parts.head as Node3D
	rest_q = (player.rests["head"] as Transform3D).basis.get_rotation_quaternion()
	player.global_position = Vector3(100, 31.2, 100)
	player.velocity = Vector3.ZERO
	model.rotation.y = 0.0
	await frames(60)

	await ac_never_called()
	await ac_follow_limits()
	await ac_behind_and_retarget()
	await ac_safe_values()
	await ac_clean_removal()

	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _relative_head() -> Quaternion:
	return rest_q.inverse() * head.quaternion

func _rel_angle() -> float:
	return _relative_head().get_angle()

func _neutral_dir(local: Vector3) -> Vector3:
	var parent := head.get_parent() as Node3D
	var neutral := parent.global_transform * (player.rests["head"] as Transform3D)
	return neutral.origin + neutral.basis * local

func _expected_angles(local: Vector3) -> Vector2:
	var d := local.normalized()
	var yaw := atan2(-d.x, -d.z)
	if absf(yaw) > deg_to_rad(110.0):
		return Vector2.ZERO
	var pitch := atan2(d.y, maxf(Vector2(d.x, d.z).length(), 0.0001))
	return Vector2(clampf(yaw, -deg_to_rad(70.0), deg_to_rad(70.0)), clampf(pitch, -deg_to_rad(35.0), deg_to_rad(35.0)))

func _finite(v: Vector3) -> bool:
	return v.is_finite()

func ac_never_called() -> void:
	await frames(30)
	check(player._look_active == false and player._look_weight == 0.0, "Never called: look state idle (active=%s weight=%.4f)" % [player._look_active, player._look_weight])
	check(_rel_angle() < 0.03, "Never called: head pose untouched by look (rel angle %.4f rad)" % _rel_angle())

func ac_follow_limits() -> void:
	# Front-right-above point: inside both limits, head follows it.
	var local := Vector3(3.0, 1.0, -4.0)
	var expect := _expected_angles(local)
	player.look_at_point(_neutral_dir(local), 4.0)
	await frames(120)
	var rel := _relative_head()
	var forward := Basis(rel) * Vector3(0, 0, -1)
	var to_point := local.normalized()
	check(absf(player._look_weight - 1.0) < 0.001, "Follow: weight reaches 1 (%.4f)" % player._look_weight)
	check(absf(angle_difference(player._look_yaw, expect.x)) < 0.02 and absf(player._look_pitch - expect.y) < 0.02, "Follow: yaw/pitch match direction (yaw %.3f vs %.3f, pitch %.3f vs %.3f)" % [player._look_yaw, expect.x, player._look_pitch, expect.y])
	check(forward.dot(to_point) > 0.995, "Follow: head faces the point (dot %.4f)" % forward.dot(to_point))
	check(absf(player._look_yaw - expect.x) < 0.02 and absf(player._look_yaw) <= deg_to_rad(70.0) + 0.01 and absf(player._look_pitch) <= deg_to_rad(35.0) + 0.01, "Follow: head rotation within yaw 70 / pitch 35 limits")

	# Point far to the right (90 deg): yaw clamps at 70.
	var side := Vector3(5.0, 0.0, 0.0)
	var side_expect := _expected_angles(side)
	player.look_at_point(_neutral_dir(side), 4.0)
	await frames(150)
	check(absf(player._look_yaw - side_expect.x) < 0.02 and absf(player._look_yaw) <= deg_to_rad(70.0) + 0.001, "Yaw limit: side point clamps at 70 deg (yaw %.2f deg)" % rad_to_deg(player._look_yaw))
	check(player._look_yaw < -deg_to_rad(60.0), "Yaw limit: side point is turned toward its side (signed yaw %.2f deg)" % rad_to_deg(player._look_yaw))

	# Point far above and far below: pitch clamps at +-35.
	var high := Vector3(0.0, 20.0, -1.0)
	player.look_at_point(_neutral_dir(high), 4.0)
	await frames(150)
	check(absf(player._look_pitch - deg_to_rad(35.0)) < 0.02, "Pitch limit: high point clamps at +35 deg (pitch %.2f deg)" % rad_to_deg(player._look_pitch))
	var low := Vector3(0.0, -20.0, -1.0)
	player.look_at_point(_neutral_dir(low), 4.0)
	await frames(150)
	check(absf(player._look_pitch + deg_to_rad(35.0)) < 0.02, "Pitch limit: low point clamps at -35 deg (pitch %.2f deg)" % rad_to_deg(player._look_pitch))
	player.clear_look()
	await frames(120)

func ac_behind_and_retarget() -> void:
	# Settle looking at a point on the right.
	player.look_at_point(_neutral_dir(Vector3(4.0, 0.5, -3.0)), 4.0)
	await frames(180)
	var start_yaw: float = player._look_yaw
	check(absf(start_yaw) > 0.3, "Behind setup: head is turned (yaw %.2f rad)" % start_yaw)

	# Point directly behind: eases back to neutral, no side-to-side snap.
	var behind := _neutral_dir(Vector3(0.0, 0.0, 4.0))
	player.look_at_point(behind, 4.0)
	var max_step := 0.0
	var prev := _relative_head()
	for i in range(150):
		await frames(1)
		var now := _relative_head()
		max_step = maxf(max_step, prev.angle_to(now))
		prev = now
	check(max_step < 0.22, "Behind: no snap while easing to neutral (max step %.3f rad/frame)" % max_step)
	check(absf(player._look_yaw) < 0.01 and absf(player._look_pitch) < 0.01, "Behind: ends neutral (yaw %.4f, pitch %.4f)" % [player._look_yaw, player._look_pitch])
	check(_rel_angle() < 0.03, "Behind: head pose back to neutral (rel angle %.4f rad)" % _rel_angle())

	# Retarget from right to left while looking: smooth, no instant jump.
	player.look_at_point(_neutral_dir(Vector3(4.0, 0.2, -3.0)), 4.0)
	await frames(180)
	var before: float = player._look_yaw
	var target_local := Vector3(-4.0, 0.2, -3.0)
	player.look_at_point(_neutral_dir(target_local), 4.0)
	var expected := _expected_angles(target_local)
	await frames(1)
	check(absf(player._look_yaw - before) < 0.25 and absf(player._look_yaw - expected.x) > 0.2, "Retarget: first frame moves a little, not a jump (yaw %.3f -> %.3f, target %.3f)" % [before, player._look_yaw, expected.x])
	var max_retarget := 0.0
	for i in range(170):
		await frames(1)
		max_retarget = maxf(max_retarget, absf(player._look_yaw - expected.x))
		if absf(player._look_yaw - expected.x) < 0.005:
			break
	check(max_retarget > 0.2 and absf(player._look_yaw - expected.x) < 0.02, "Retarget: settles smoothly on the new point (yaw %.3f vs %.3f)" % [player._look_yaw, expected.x])
	player.clear_look()
	await frames(120)

func ac_safe_values() -> void:
	# Point at the head itself: finite, neutral.
	var head_pos: Vector3 = head.global_position
	player.look_at_point(head_pos, 4.0)
	await frames(40)
	check(_finite(Vector3(player._look_weight, player._look_yaw, player._look_pitch)) and _finite(head.quaternion.get_euler()) and head.quaternion.is_finite(), "Safe: point at head has no NaN")
	check(absf(player._look_yaw) < 0.001 and absf(player._look_pitch) < 0.001 and _rel_angle() < 0.03, "Safe: point at head stays neutral")
	player.clear_look()
	await frames(120)

	# weight_speed <= 0: finite, no movement, no NaN.
	var before_q := head.quaternion
	player.look_at_point(_neutral_dir(Vector3(4.0, 2.0, -3.0)), 0.0)
	await frames(30)
	check(_finite(Vector3(player._look_weight, player._look_yaw, player._look_pitch)) and head.quaternion.is_finite(), "Safe: weight_speed 0 has no NaN")
	check(absf(player._look_weight) < 0.0001 and _rel_angle() < 0.03, "Safe: weight_speed 0 does not move the head")
	player.clear_look()
	await frames(120)
	player.look_at_point(_neutral_dir(Vector3(4.0, 2.0, -3.0)), -3.0)
	await frames(30)
	check(_finite(Vector3(player._look_weight, player._look_yaw, player._look_pitch)) and head.quaternion.is_finite(), "Safe: negative weight_speed has no NaN")
	check(absf(player._look_weight) < 0.0001, "Safe: negative weight_speed does not move the head")
	player.clear_look()
	await frames(120)
	# Already looking, then a call with speed <= 0: pose held, finite.
	player.look_at_point(_neutral_dir(Vector3(4.0, 0.5, -3.0)), 4.0)
	await frames(120)
	var held: Vector2 = Vector2(player._look_yaw, player._look_pitch)
	player.look_at_point(_neutral_dir(Vector3(-4.0, 1.0, -3.0)), -1.0)
	await frames(30)
	check(_finite(Vector3(player._look_weight, player._look_yaw, player._look_pitch)) and absf(player._look_yaw - held.x) < 0.02 and is_equal_approx(player._look_weight, 1.0), "Safe: speed <= 0 while looking holds pose without NaN")
	player.clear_look()
	await frames(120)

func ac_clean_removal() -> void:
	var pos_before: Vector3 = player.global_position
	var yaw_before: float = model.rotation.y
	var cam_before: Transform3D = rig.global_transform
	player.look_at_point(_neutral_dir(Vector3(-3.0, 1.5, -4.0)), 4.0)
	await frames(120)
	check(_rel_angle() > 0.3, "Removal: head turned while looking (rel angle %.3f rad)" % _rel_angle())
	check(player.global_position.distance_to(pos_before) < 0.02 and is_equal_approx(model.rotation.y, yaw_before), "Body: position and facing unchanged while looking")
	check(rig.global_transform.is_equal_approx(cam_before), "Camera: transform unchanged while looking")
	player.clear_look()
	await frames(180)
	check(player._look_weight == 0.0 and absf(player._look_yaw) < 0.0001 and absf(player._look_pitch) < 0.0001, "Removal: weight and angles return to zero (w=%.4f yaw=%.4f pitch=%.4f)" % [player._look_weight, player._look_yaw, player._look_pitch])
	check(_rel_angle() < 0.03, "Removal: head pose back to neutral without drift (rel angle %.4f rad)" % _rel_angle())
	var max_rel := 0.0
	for i in range(180):
		await frames(1)
		max_rel = maxf(max_rel, _rel_angle())
	check(max_rel < 0.03, "Removal: stays neutral over 3 s (max rel angle %.4f rad)" % max_rel)
	# Looking again at the same point reaches the same angles (no accumulated offset).
	player.look_at_point(_neutral_dir(Vector3(-3.0, 1.5, -4.0)), 4.0)
	await frames(120)
	var expect := _expected_angles(Vector3(-3.0, 1.5, -4.0))
	check(absf(angle_difference(player._look_yaw, expect.x)) < 0.02 and absf(player._look_pitch - expect.y) < 0.02, "Removal: re-look reaches the same target (yaw %.3f vs %.3f, pitch %.3f vs %.3f)" % [player._look_yaw, expect.x, player._look_pitch, expect.y])
	player.clear_look()
	await frames(120)
