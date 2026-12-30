extends SceneTree

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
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
	var all_items: Array = db.all_items()
	check(all_items.size() >= 39 and db.get_item("rusty_machete").get("stats", {}).get("damage") == 12 and all_items.all(func(it): return it.stack >= 1 and it.look.size.size() == 3), "ItemDB: %d items, rusty_machete damage = 12, every item has a stack and a look" % all_items.size())
	check(ProjectSettings.get_setting("physics/3d/physics_engine") == "Jolt Physics", "Jolt is the physics engine")
	var ground := terrain.data.get_height(player.global_position)
	check(player.is_on_floor() and absf(player.position.y - ground) < 0.3, "Player settles on terrain (y=%.3f, ground=%.3f, on_floor=%s)" % [player.position.y, ground, player.is_on_floor()])
	rig.yaw = 0.0
	var start := player.global_position
	var toward_camera := Vector3(sin(rig.get_yaw()), 0, cos(rig.get_yaw()))
	Input.action_press("sprint") # Walk modifier preserves the 5 m/s regression.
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
	await _inventory_tests(main, player, terrain)
	await character_checks(main, player)
	await review_checks(main, player, terrain)
	await combat_checks(player)
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _inventory_tests(main: Node3D, player: CharacterBody3D, terrain: Terrain3D) -> void:
	var inv := root.get_node("Inventory")
	inv.clear()
	# stacking: small things share a slot up to their stack size, weapons take one slot each
	var screws: int = root.get_node("ItemDB").get_item("box_of_screws").stack
	var took: int = inv.add("box_of_screws", screws + 2)
	var used_slots: int = inv.slots.filter(func(s): return not s.is_empty()).size()
	check(took == screws + 2 and inv.count_of("box_of_screws") == screws + 2 and used_slots == 2, "Inventory stacks: %d screws (stack %d) in %d slots" % [took, screws, used_slots])
	inv.add("rusty_machete")
	inv.add("rusty_machete")
	used_slots = inv.slots.filter(func(s): return not s.is_empty()).size()
	check(inv.count_of("rusty_machete") == 2 and used_slots == 4, "Inventory: two machetes take two slots")
	# weight: never above the limit, the rest is refused
	inv.clear()
	var heavy := ""
	for it in root.get_node("ItemDB").all_items():
		if it.weight >= 3.0:
			heavy = it.id
			break
	var fit: int = inv.add(heavy, 100)
	check(inv.weight() <= inv.MAX_WEIGHT + 1e-4 and fit > 0 and fit < 100 and inv.add(heavy, 100) == 0, "Inventory weight limit: %d x %s, %.1f / %.0f kg, more refused" % [fit, heavy, inv.weight(), inv.MAX_WEIGHT])
	# use: a consumable leaves the pack and changes the vitals
	inv.clear()
	var vitals := root.get_node("Vitals")
	vitals.reset()
	inv.add("pre_war_trauma_kit", 2)
	var health_before: float = vitals.health
	var slot: int = inv.slots.find_custom(func(s): return s.get("id") == "pre_war_trauma_kit")
	var ok: bool = inv.use(slot)
	check(ok and inv.count_of("pre_war_trauma_kit") == 1 and vitals.health > health_before, "Inventory use: trauma kit, health %.0f -> %.0f" % [health_before, vitals.health])
	# loot lies in the world, on the ground, inside the walls
	var loot := main.get_tree().get_nodes_in_group("pickup")
	var on_ground := loot.all(func(p): return absf(p.global_position.y - terrain.data.get_height(p.global_position)) < 0.1 and absf(p.global_position.x) < 58 and absf(p.global_position.z) < 58)
	check(loot.size() >= 60 and on_ground, "Loot: %d pickups in the world, all on the ground inside the walls" % loot.size())
	# pickup: put one in front of the player, press interact, it ends up in the pack
	inv.clear()
	var hands := player.get_node("Interactor")
	var model := player.get_node("Model") as Node3D
	var forward := -model.global_basis.z
	var p: Node3D = load("res://scripts/pickup.gd").create("duct_tape_roll", 3)
	main.add_child(p)
	var at := player.global_position + forward * 1.0
	p.global_position = Vector3(at.x, terrain.data.get_height(at), at.z)
	await frames(3)
	var targeted: bool = hands.target == p
	Input.action_press("interact")
	await frames(2)
	Input.action_release("interact")
	for i in range(120):
		if inv.count_of("duct_tape_roll") > 0 and not is_instance_valid(p):
			break
		await frames(1)
	check(targeted and inv.count_of("duct_tape_roll") == 3 and not is_instance_valid(p), "Pickup: targeted=%s, interact took %d duct tape, world copy gone=%s" % [targeted, inv.count_of("duct_tape_roll"), not is_instance_valid(p)])
	# drop: back into the world in front of the player
	var dropped: Node3D = hands.drop(inv.slots.find_custom(func(s): return s.get("id") == "duct_tape_roll"))
	await frames(2)
	check(dropped != null and inv.count_of("duct_tape_roll") == 0 and dropped.global_position.distance_to(player.global_position) < 1.5, "Drop: duct tape back on the ground %.2f m away" % (dropped.global_position.distance_to(player.global_position) if dropped else -1.0))
	# the pack screen: select a stack, Drop it, the screen redraws without the slot
	var ui: Node
	for c in main.get_children():
		if c.get_script() == load("res://scripts/inventory_ui.gd"):
			ui = c
	inv.clear()
	inv.add("canned_mystery_meat", 2)
	ui.toggle()
	ui.select(0)
	ui.drop_button.pressed.emit()
	await frames(2)
	check(inv.count_of("canned_mystery_meat") == 0 and ui.selected == -1 and ui.title.text == "", "Pack screen: dropped the selected stack, selection cleared")
	ui.use_button.pressed.emit()
	ui.toggle()
	# equipment and damage: armor soaks damage, dropping the last copy unequips it
	inv.clear()
	vitals.reset()
	inv.add("tire_tread_vest")
	inv.add("rusty_machete")
	var vest_slot: int = inv.slots.find_custom(func(s): return s.get("id") == "tire_tread_vest")
	var blade_slot: int = inv.slots.find_custom(func(s): return s.get("id") == "rusty_machete")
	var equipped_ok: bool = inv.equip(vest_slot) and inv.equip(blade_slot) and not inv.equip(-1)
	var armor_stat: float = inv.equipped_item("armor").stats.armor
	var taken: float = vitals.damage(10.0)
	check(equipped_ok and inv.equipped.weapon == "rusty_machete" and is_equal_approx(taken, 10.0 * (1.0 - minf(0.6, armor_stat * 0.02))), "Equip: machete in hand, vest soaks %.0f%%, took %.1f of 10" % [minf(0.6, armor_stat * 0.02) * 100.0, taken])
	inv.remove("rusty_machete")
	var died := [false]
	vitals.died.connect(func(): died[0] = true, CONNECT_ONE_SHOT)
	vitals.damage(1000.0)
	check(inv.equipped.weapon == "" and vitals.dead and died[0] and vitals.health == 0.0, "Unequip on removal; lethal damage sets dead and emits died")
	vitals.reset()
	inv.clear()
# Character checks use a deterministic raised platform, isolated from random terrain.
func character_checks(main: Node3D, player: CharacterBody3D) -> void:
	var platform := StaticBody3D.new()
	platform.name = "CharacterTestFloor"
	var shape := BoxShape3D.new()
	shape.size = Vector3(30, 1, 30)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	platform.add_child(collision)
	var floor_mesh := MeshInstance3D.new()
	var floor_box := BoxMesh.new()
	floor_box.size = shape.size
	floor_mesh.mesh = floor_box
	platform.add_child(floor_mesh)
	main.add_child(platform)
	platform.global_position = Vector3(100, 29.5, 100)
	player.global_position = Vector3(100, 30.1, 100)
	player.velocity = Vector3.ZERO
	player.fall_peak = 30.1
	player.get_node("CameraRig").yaw = 0.0
	await frames(20)
	var lens_center := Vector3.ZERO
	var lens_vertices := 0
	for mi in player.body.find_children("*", "MeshInstance3D", true, false):
		for surface in mi.mesh.get_surface_count():
			var material: Material = mi.mesh.surface_get_material(surface)
			if material != null and material.resource_name == "lens":
				var vertices: PackedVector3Array = mi.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
				for vertex in vertices:
					lens_center += player.model.to_local(mi.to_global(vertex))
					lens_vertices += 1
	if lens_vertices > 0:
		lens_center /= lens_vertices
	check(lens_vertices > 0 and lens_center.z < -0.06, "Import facing: goggles face Godot -Z (lens z=%.3f)" % lens_center.z)
	var initial_y := player.global_position.y
	Input.action_press("jump")
	await frames(1)
	Input.action_release("jump")
	var max_height := 0.0
	for i in 150:
		await frames(1)
		max_height = maxf(max_height, player.global_position.y - initial_y)
		if i == 35:
			await character_shot("jump")
	check(max_height >= 0.4 and max_height <= 0.7 and player.is_on_floor() and player.state in ["idle", "walk"], "Jump: apex=%.3f m, lands in %s" % [max_height, player.state])
	var anchors := {}
	var max_drift := 0.0
	var samples := 0
	var minimum_hip := INF
	var maximum_spread := 0.0
	Input.action_press("move_forward")
	for i in 90:
		await frames(1)
		minimum_hip = minf(minimum_hip, player.parts.pelvis.global_position.y - player.global_position.y)
		maximum_spread = maxf(maximum_spread, player.parts.foot_l.global_position.distance_to(player.parts.foot_r.global_position))
		for side in ["l", "r"]:
			var f: Dictionary = player.feet[side]
			var actual: Vector3 = player.parts["foot_" + side].global_position
			if f.planted:
				if anchors.has(side) and anchors[side].point.distance_to(f.point) < 0.001:
					max_drift = maxf(max_drift, actual.distance_to(anchors[side].actual))
					samples += 1
				else:
					anchors[side] = {"point": f.point, "actual": actual}
			else:
				anchors.erase(side)
		if i == 40:
			await character_shot("walk")
	Input.action_release("move_forward")
	check(minimum_hip >= 0.895 * 0.92 and maximum_spread <= 0.9, "Walking posture: hip=%.3f spread=%.3f" % [minimum_hip, maximum_spread])
	check(samples > 30 and max_drift < 0.02, "Foot lock: actual boot pivot drift=%.5f m across %d stance samples" % [max_drift, samples])
	Input.action_press("move_back")
	Input.action_press("sprint")
	Input.action_release("sprint")
	await frames(60) # Automatic run dwell and blend.
	var run_hip := INF
	for i in 20:
		await frames(1)
		run_hip = minf(run_hip, player.parts.pelvis.global_position.y - player.global_position.y)
	check(run_hip >= 0.895 * 0.88, "Run posture hip=%.3f" % run_hip)
	check(player.state == "run" and Vector2(player.velocity.x, player.velocity.z).length() > 7.5, "Sprint: Shift action selects run at 8 m/s")
	await character_shot("run")
	Input.action_release("sprint")
	Input.action_release("move_back")
	await frames(20)
	var reached_result := {"sent": false, "error": INF}
	var target: Vector3 = player.global_position + player.model.global_basis * Vector3(0.28, 1.23, -0.28)
	var callback := func():
		reached_result.sent = true
		reached_result.error = player.parts["hand_r"].global_position.distance_to(target)
	player.reached.connect(callback)
	player.reach_for(target)
	await frames(45)
	player.reached.disconnect(callback)
	check(reached_result.sent and reached_result.error < 0.05, "Reach: emitted=%s, actual hand error=%.5f m" % [reached_result.sent, reached_result.error])
	var low_result := {"sent": false, "error": INF}
	var low_target: Vector3 = player.global_position + player.model.global_basis * Vector3(0.28, 0.18, -0.12)
	var low_callback := func():
		low_result.sent = true
		low_result.error = player.parts["hand_r"].global_position.distance_to(low_target)
	player.reached.connect(low_callback)
	player.reach_for(low_target)
	await frames(40)
	player.reached.disconnect(low_callback)
	check(low_result.sent and low_result.error < 0.05, "Low reach: crouches to pickup, hand error=%.5f m" % low_result.error)
	var box := StaticBody3D.new()
	box.name = "RuinCharacterTest"
	var box_shape := BoxShape3D.new()
	box_shape.size = Vector3(3, 1.2, 3)
	var box_collision := CollisionShape3D.new()
	box_collision.shape = box_shape
	box.add_child(box_collision)
	var mesh := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = box_shape.size
	mesh.mesh = box_mesh
	box.add_child(mesh)
	main.add_child(box)
	box.global_position = Vector3(100, 30.6, 97)
	player.global_position = Vector3(100, 30.05, 99.15)
	player.velocity = Vector3.ZERO
	player.model.rotation.y = 0.0
	await frames(10)
	Input.action_press("jump")
	await frames(1)
	Input.action_release("jump")
	var entered_climb: bool = player.state == "climb"
	await frames(28)
	var grip_error := 0.0
	for side in ["l", "r"]:
		var hand_target: Vector3 = player.ledge + player.model.global_basis.x * (-0.19 if side == "l" else 0.19)
		grip_error = maxf(grip_error, player.parts["hand_" + side].global_position.distance_to(hand_target))
	check(grip_error < 0.05, "Mantle grip: actual hand error=%.5f m" % grip_error)
	await character_shot("climb")
	await frames(60)
	check(entered_climb and player.is_on_floor() and absf(player.global_position.y - 31.2) < 0.08, "Mantle: entered=%s, feet y=%.3f, standing=%s" % [entered_climb, player.global_position.y, player.is_on_floor()])
	player.set_ragdoll(true)
	await frames(25)
	var physical: bool = player.ragdoll != null and player.ragdoll.bodies.size() == 17 and player.ragdoll.joints.size() == 16
	await character_shot("ragdoll")
	player.set_ragdoll(false)
	await frames(60)
	check(physical and player.is_on_floor() and player.state == "idle", "Ragdoll: 17 bodies / 16 motor joints, recovers standing in %s" % player.state)

func character_shot(label: String) -> void:
	if not OS.get_cmdline_user_args().has("character-shots"):
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("/tmp/astra-character/mid_%s.png" % label)

func review_checks(main: Node3D, player: CharacterBody3D, terrain: Terrain3D) -> void:
	player.global_position = Vector3(0, 0.1, 0)
	player.velocity = Vector3.ZERO
	await frames(40)
	for distance in [0.4, 0.5, 0.7]:
		for height in [0.02, 0.05, 0.3]:
			var point: Vector3 = player.global_position - player.model.global_basis.z * distance
			point.y = terrain.data.get_height(point) + height
			var result := {"error": INF}
			var callback := func(): result.error = player.parts.hand_r.global_position.distance_to(point)
			player.reached.connect(callback)
			player.reach_for(point)
			await frames(37)
			player.reached.disconnect(callback)
			check(result.error < 0.05, "Ground reach %.2f/%.2f: error %.4f" % [distance, height, result.error])
	player.set_ragdoll(true)
	await frames(300)
	var hip: float = player.parts.pelvis.global_position.y - player.global_position.y
	var spread: float = player.parts.foot_l.global_position.distance_to(player.parts.foot_r.global_position)
	check(player.state == "idle" and hip >= 0.895 * 0.97 and spread <= 0.35, "Automatic recovery posture hip=%.3f spread=%.3f" % [hip, spread])
	var climbed := false
	for ruin in main.get_node("Ruins").get_children():
		var box: BoxShape3D = ruin.get_node("CollisionShape3D").shape
		var outward: Vector3 = ruin.global_basis.z
		var face: Vector3 = ruin.global_position + outward * box.size.z * 0.5
		var approach := face + outward * 1.2
		approach.y = terrain.data.get_height(approach) + 0.05
		var top: float = ruin.global_position.y + box.size.y * 0.5
		print("Real ruin %s: top above approach %.3f" % [ruin.name, top - approach.y])
		if top - approach.y < 0.6 or top - approach.y > 2.1:
			continue
		player.global_position = approach
		player.velocity = Vector3.ZERO
		player.get_node("CameraRig").yaw = atan2(outward.x, outward.z)
		await frames(15)
		Input.action_press("move_forward")
		await frames(10)
		Input.action_release("move_forward")
		Input.action_press("jump")
		await frames(1)
		Input.action_release("jump")
		await frames(100)
		climbed = player.is_on_floor() and absf(player.global_position.y - top) < 0.1
		if climbed:
			break
	check(climbed, "Space climbs onto a real Ruin body")

func combat_checks(player: CharacterBody3D) -> void:
	player.global_position = Vector3(100, 30.1, 100)
	player.velocity = Vector3.ZERO
	await frames(60)
	var idle_angle: float = rad_to_deg(player.parts.torso.rotation.x)
	check(absf(idle_angle) < 0.1, "Idle lean %.3f degrees" % idle_angle)
	Input.action_release("sprint")
	Input.action_press("move_forward")
	await frames(90)
	var lean: float = -rad_to_deg(player.parts.torso.rotation.x)
	check(player.state == "run" and lean >= 10 and lean <= 14, "Automatic run lean %.3f degrees" % lean)
	Input.action_press("sprint")
	await frames(30)
	check(player.state == "walk", "Shift is a walk modifier")
	Input.action_release("move_forward")
	Input.action_release("sprint")
	await frames(60)
	for kind in ["light", "heavy"]:
		var hits := {"count": 0}
		var callback := func(received: String):
			if received == kind:
				hits.count += 1
		player.attack_landed.connect(callback)
		var delay: float = player.play_attack(kind)
		check(delay > 0 and player.state == "attack", "%s attack contact delay %.3f" % [kind, delay])
		await frames(60)
		player.attack_landed.disconnect(callback)
		check(hits.count == 1, "%s attack lands exactly once" % kind)
	var start := player.global_position
	player.dodge(Vector3.RIGHT)
	var valid: bool = not player.invulnerable
	var active_frames := 0
	for i in 40:
		await physics_frame
		if player.invulnerable:
			active_frames += 1
			valid = valid and player.dodge_clock >= 0.1 and player.dodge_clock < 0.4
	check(valid and not player.invulnerable and active_frames >= 16 and active_frames <= 19, "Dodge i-frames: %d ticks, bounded window" % active_frames)
	var distance := player.global_position.distance_to(start)
	check(distance >= 1.5, "Dodge displacement %.3f m" % distance)
	player.hit_react(player.global_position + Vector3.FORWARD, 2.0)
	check(player.state != "ragdoll" and player.flinch.length() > 0, "Small hit flinches without ragdoll")
	player.hit_react(player.global_position + Vector3.FORWARD, 10.0)
	check(player.state == "ragdoll", "Large hit enters ragdoll")
	player.set_ragdoll(false)
