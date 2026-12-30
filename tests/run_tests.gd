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
	var all_items: Array = db.all_items()
	check(all_items.size() >= 39 and db.get_item("rusty_machete").get("stats", {}).get("damage") == 12 and all_items.all(func(it): return it.stack >= 1 and it.look.size.size() == 3), "ItemDB: %d items, rusty_machete damage = 12, every item has a stack and a look" % all_items.size())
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
	await _inventory_tests(main, player, terrain)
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
