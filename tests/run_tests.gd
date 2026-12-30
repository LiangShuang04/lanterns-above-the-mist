extends SceneTree

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(20.0).timeout.connect(func():
		push_error("Test suite timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	# physics_frame fires before nodes update; sample after the last step.
	await process_frame

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	var player := main.get_node("Player") as CharacterBody3D
	var terrain := main.get_node("Terrain") as Terrain3D
	var rig = player.get_node("CameraRig")
	await frames(60)
	var db := root.get_node("ItemDB")
	check(db.all_items().size() == 10 and db.get_item("rusty_machete").get("stats", {}).get("damage") == 15, "ItemDB: 10 items, rusty_machete damage = 15")
	check(ProjectSettings.get_setting("physics/3d/physics_engine") == "Jolt Physics", "Jolt is the physics engine")
	var ground := terrain.data.get_height(player.global_position)
	check(player.is_on_floor() and absf(player.position.y - ground) < 0.3, "Player settles on terrain (y=%.3f, ground=%.3f, on_floor=%s)" % [player.position.y, ground, player.is_on_floor()])
	rig.yaw = 0.0
	var start := player.global_position
	var toward_camera := Vector3(sin(rig.get_yaw()), 0, cos(rig.get_yaw()))
	var max_sideways := 0.0
	Input.action_press("move_back")
	for i in range(120):
		await frames(1)
		var offset := player.global_position - start
		max_sideways = maxf(max_sideways, absf(offset.dot(toward_camera.cross(Vector3.UP))))
	Input.action_release("move_back")
	var displacement := player.global_position - start
	displacement.y = 0
	var distance := displacement.length()
	var error := rad_to_deg(displacement.angle_to(toward_camera))
	check(error < 5 and distance >= 8 and distance <= 10.5 and max_sideways < 0.1, "move_back: distance=%.3f m, heading error=%.3f degrees, lateral drift=%.3f m" % [distance, error, max_sideways])
	# Nearest ruin to spawn, approach its local +Z face head-on.
	var nearest: StaticBody3D
	var nearest_distance := INF
	for body in main.get_node("Ruins").get_children():
		var planar := Vector2(body.position.x, body.position.z).length()
		if planar < nearest_distance:
			nearest_distance = planar
			nearest = body
	var shape := nearest.get_node("CollisionShape3D").shape as BoxShape3D
	var outward := nearest.global_basis.z
	var face := nearest.global_position + outward * shape.size.z * 0.5
	var approach := face + outward * 3.0
	approach.y = terrain.data.get_height(approach) + 0.1
	player.global_position = approach
	player.velocity = Vector3.ZERO
	rig.yaw = atan2(outward.x, outward.z)
	await frames(30)
	var collision_start := player.global_position
	Input.action_press("move_forward")
	var touched_ruin := false
	var minimum_clearance := INF
	for i in range(120):
		await frames(1)
		minimum_clearance = minf(minimum_clearance, (player.global_position - face).dot(outward))
		for j in range(player.get_slide_collision_count()):
			if player.get_slide_collision(j).get_collider() == nearest:
				touched_ruin = true
	Input.action_release("move_forward")
	var clearance := (player.global_position - face).dot(outward)
	var travel := (collision_start - player.global_position).dot(outward)
	check(touched_ruin and clearance >= 0.30 and clearance <= 0.45 and minimum_clearance >= 0.30 and travel > 2.0, "Ruin collision: %s, wall clearance=%.3f m, travel=%.3f m, no tunnelling=%s" % [nearest.name, clearance, travel, minimum_clearance >= 0.30])
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
