extends SceneTree
## Weapon workstream tests: godot --headless --path . --script res://tests/test_weapons.gd

var failures := 0

class TestCombat extends PlayerCombat:
	var captured := true
	func mouse_captured() -> bool:
		return captured

const DUMMY := """
extends Node3D
var health := 100.0
var max_health := 100.0
var faction := "raider"
var hit_pause := 0.0
func _ready() -> void:
	add_to_group("enemy")
func take_hit(amount: float, _from: Vector3, _force := Vector3.ZERO) -> void:
	health -= amount
"""

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("Weapon tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func _run() -> void:
	_model_checks()
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	await _gameplay_checks(main)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	Game.inventory().clear()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _triangles(node: Node) -> int:
	var total := 0
	if node is MeshInstance3D and node.mesh:
		for i in node.mesh.get_surface_count():
			var arrays: Array = node.mesh.surface_get_arrays(i)
			var indices = arrays[Mesh.ARRAY_INDEX]
			if indices != null and indices.size() > 0:
				total += indices.size() / 3
			else:
				var verts = arrays[Mesh.ARRAY_VERTEX]
				if verts != null:
					total += verts.size() / 3
	for child in node.get_children():
		total += _triangles(child)
	return total

func _model_checks() -> void:
	var weapons: Array = Game.items().all_items().filter(func(it): return it.category == "weapon")
	check(weapons.size() == 15, "There are 15 weapon items (%d)" % weapons.size())
	for item in weapons:
		var id: String = item.id
		var design := WeaponVisuals.get_design(id)
		var model := WeaponVisuals.model(id)
		check(not design.is_empty(), "%s has a design" % id)
		check(model != null, "%s has a model (.glb)" % id)
		if model == null or design.is_empty():
			continue
		var box := WeaponVisuals.bounds(model)
		var length := float(design.get("length", 0.0))
		var diff := absf(box.size.y - length) / maxf(length, 0.001)
		var grip_len := float(design.get("grip_length", 0.1))
		var spans_grip := box.position.y <= -grip_len * 0.3 and box.end.y >= length * 0.5
		var at_origin := box.has_point(Vector3.ZERO) and spans_grip
		check(diff <= 0.10 and at_origin, "%s length %.3f m (design %.3f, %.1f%% off), grip at origin=%s" % [id, box.size.y, length, diff * 100.0, at_origin])
		var tris := _triangles(model)
		check(tris > 0 and tris <= 3000, "%s uses %d triangles (<= 3000)" % [id, tris])
		model.free()

func _gameplay_checks(main: Node3D) -> void:
	var player := main.get_node("Player") as CharacterBody3D
	var inv := Game.inventory()
	var visuals := player.get_node_or_null("WeaponVisuals") as WeaponVisuals
	check(visuals != null, "WeaponVisuals attached to the player")
	if visuals == null:
		return
	var right_hand := player.call("get_hand", "right") as Node3D
	check(right_hand != null, "player.get_hand(right) returns the right hand")
	# equip / unequip
	inv.clear()
	inv.add("rusty_machete")
	var slot: int = inv.slots.find_custom(func(s): return s.get("id") == "rusty_machete")
	check(inv.equip(slot), "Equip machete from the pack")
	await frames(3)
	check(visuals.weapon_id == "rusty_machete" and visuals.weapon != null and visuals.weapon.get_parent() == right_hand, "Equipped weapon sits in the right hand")
	inv.unequip("weapon")
	await frames(3)
	check(visuals.weapon == null and right_hand.get_node_or_null("EquippedWeapon") == null, "Unequipped weapon is removed from the hand")
	# all upgrade visuals assemble into one mesh each, and slot upgrades show on the model
	var upgrades = JSON.parse_string(FileAccess.get_file_as_string("res://data/weapon_upgrades.json"))
	var machete_design := WeaponVisuals.get_design("rusty_machete")
	var upgrades_ok := true
	for up in upgrades:
		var mesh := WeaponUpgrades.create(str(up.id), machete_design)
		if mesh == null or mesh.mesh == null or mesh.mesh.get_surface_count() == 0 or _triangles(mesh) <= 0:
			upgrades_ok = false
		if mesh:
			mesh.free()
	check(upgrades_ok, "All %d upgrade visuals build a non-empty mesh" % upgrades.size())
	inv.clear()
	inv.add("rusty_machete")
	slot = inv.slots.find_custom(func(s): return s.get("id") == "rusty_machete")
	inv.equip(slot)
	await frames(2)
	inv.slots[slot]["upgrades"] = ["u_quick_taped_grip", "u_serrated_saw_edge"]
	visuals.refresh()
	await frames(1)
	var equipped := visuals.weapon
	var shown := 0
	if equipped:
		for child in equipped.get_children():
			if child is MeshInstance3D and child.name in ["u_quick_taped_grip", "u_serrated_saw_edge"] and child.mesh and _triangles(child) > 0:
				shown += 1
	check(shown == 2, "Two slot upgrades are visible on the equipped model (%d)" % shown)
	if slot >= 0:
		inv.slots[slot]["upgrades"] = []
	visuals.refresh()
	await frames(1)
	var after_clear := 0
	if visuals.weapon:
		for child in visuals.weapon.get_children():
			if child is MeshInstance3D and str(child.name).begins_with("u_"):
				after_clear += 1
	check(after_clear == 0, "Removing slot upgrades removes their meshes")
	# two-handed weapon: off hand grips second_grip
	inv.clear()
	inv.add("salvaged_spear")
	slot = inv.slots.find_custom(func(s): return s.get("id") == "salvaged_spear")
	inv.equip(slot)
	await frames(5)
	var left_hand := player.call("get_hand", "left") as Node3D
	var spear_design := WeaponVisuals.get_design("salvaged_spear")
	var second: Variant = spear_design.get("second_grip", 0.4)
	var second_vec: Vector3 = Vector3(float(second[0]), float(second[1]), float(second[2])) if second is Array else Vector3(0, float(second), 0)
	var grip_target: Vector3 = visuals.weapon.to_global(second_vec) if visuals.weapon else Vector3.ZERO
	var grip_error := left_hand.global_position.distance_to(grip_target) if visuals.weapon else INF
	check(grip_error < 0.06, "Two-handed left hand grips second_grip (error %.3f m)" % grip_error)
	# attack: trail only during active frames, a hit spawns pool particles that return
	inv.clear()
	inv.add("rusty_machete")
	slot = inv.slots.find_custom(func(s): return s.get("id") == "rusty_machete")
	inv.equip(slot)
	await frames(3)
	player.global_position = Vector3(0, 0.05, 0)
	player.velocity = Vector3.ZERO
	player.get_node("Model").rotation.y = 0.0
	await frames(4)
	var combat := player.get_node_or_null("PlayerCombat")
	check(combat != null, "PlayerCombat exists on the player")
	if combat == null:
		return
	# Headless display cannot capture the mouse: swap in the test combat with capture mocked.
	combat.free()
	var test_combat := TestCombat.new()
	test_combat.name = "PlayerCombat"
	player.add_child(test_combat)
	visuals.combat = test_combat
	test_combat.hit_landed.connect(Callable(visuals, "_hit_landed"))
	combat = test_combat
	var dummy := Node3D.new()
	var script := GDScript.new()
	script.source_code = DUMMY
	script.reload()
	dummy.set_script(script)
	dummy.name = "WeaponTestDummy"
	main.add_child(dummy)
	dummy.global_position = player.global_position + Vector3(0, 0.1, -0.8)
	verify_handedness(player, visuals, combat, dummy)
	await frames(2)
	var trail: WeaponTrail = visuals.trail
	var impacts: WeaponImpacts = visuals.impacts
	check(trail != null and impacts != null and not trail.visible and trail.samples.is_empty(), "Trail is hidden before the attack")
	var hp_before: float = dummy.health
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	check(combat.begin_attack("light"), "Equipped light attack starts")
	var saw_active := false
	var saw_trail := false
	var trail_outside := false
	var hit_spawned := false
	var effect_kind := ""
	for i in 100:
		await frames(1)
		var active_now: bool = bool(combat.call("is_attack_active")) and player.state == "attack"
		if active_now:
			saw_active = true
		if trail.visible:
			if active_now:
				saw_trail = true
			else:
				trail_outside = true
		if impacts.active_count() > 0:
			hit_spawned = true
			for p in impacts.pool:
				if p.emitting and p.has_meta("effect_kind"):
					effect_kind = str(p.get_meta("effect_kind"))
		if i > 20 and not bool(combat.call("is_attack_active")) and combat.pending.is_empty() and impacts.active_count() == 0 and not trail.visible:
			break
	check(saw_active and saw_trail and not trail_outside, "Trail exists only during active frames (active=%s, trail=%s, outside=%s)" % [saw_active, saw_trail, trail_outside])
	check(not trail.visible and trail.samples.is_empty(), "Trail is cleared when the swing ends")
	check(dummy.health < hp_before, "Light attack landed on the dummy (%.0f -> %.0f)" % [hp_before, dummy.health])
	check(hit_spawned and effect_kind == "blood", "A hit spawned blood particles from the pool (kind=%s)" % effect_kind)
	check(impacts.active_count() == 0 and impacts.pool.size() == WeaponImpacts.POOL_SIZE and impacts.pool.all(func(p): return not p.emitting), "Impact pool returns all particles after their lifetime")
	# camera kick stays tiny and decays
	var camera := player.get_node_or_null("CameraRig/SpringArm3D/Camera3D") as Camera3D
	if camera:
		var base_x := camera.rotation.x
		combat.hit_landed.emit(dummy, dummy.global_position, "heavy")
		await frames(1)
		var peak := absf(camera.rotation.x - base_x)
		check(peak > 0.0 and peak <= deg_to_rad(0.6) + 0.0005, "Heavy hit camera kick %.3f degrees (<= 0.6)" % rad_to_deg(peak))
		await frames(25)
		check(absf(camera.rotation.x - base_x) < 0.0005, "Camera kick decays back to the base view")
	# weapon pickups use the model
	var pickup := Pickup.create("rusty_machete", 1)
	main.add_child(pickup)
	pickup.global_position = player.global_position + Vector3(2, 0, 0)
	await frames(2)
	check(pickup.get_node_or_null("WeaponModel") != null and pickup._meshes.size() > 0 and pickup._meshes.all(func(m): return m.material_override is StandardMaterial3D), "Weapon pickup is built from the weapon model (%d surfaces)" % pickup._meshes.size())
	pickup.highlight(true)
	pickup.highlight(false)
	pickup.queue_free()
	var junk := Pickup.create("duct_tape_roll", 1)
	main.add_child(junk)
	await frames(1)
	check(junk.get_node_or_null("WeaponModel") == null and junk._meshes.size() > 0, "Non-weapon pickup still uses the swatch look")
	junk.queue_free()
	dummy.queue_free()
	await frames(2)

func verify_handedness(player: CharacterBody3D, visuals: WeaponVisuals, combat: Node, _dummy: Node3D) -> void:
	var right_hand := player.call("get_hand", "right") as Node3D
	check(visuals.weapon != null and visuals.weapon.get_parent() == right_hand, "Weapon remains in the right hand through combat checks")
	check(combat.has_signal("hit_landed") and combat.has_method("is_attack_active"), "PlayerCombat exposes hit_landed and is_attack_active")
