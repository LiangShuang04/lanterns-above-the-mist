extends SceneTree
## Story 040 tests: our beasts next to the Quaternius animals in game.
## Covers: both sets spawn with the same stats/hitbox (AC-2), our set is the default (AC-1),
## one switch without restart and without leaking nodes (AC-3), the compare spot (AC-3),
## pack materials from our fur/hide library (AC-4), imported files + credits (AC-5).

var failures := 0
var world: Node3D
var player: CharacterBody3D
var container: Node3D
var definitions := {}

func _initialize() -> void:
	call_deferred("_run")
	create_timer(240).timeout.connect(func() -> void:
		push_error("animals_q tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func node_count(node: Node) -> int:
	var total := 1
	for child in node.get_children():
		total += node_count(child)
	return total

func _run() -> void:
	if Game.state():
		Game.state().set_physics_process(false)
	BeastPack.reset()
	PackBody.reset_config()
	for entry in Spawner.definitions():
		if entry is Dictionary and entry.get("id") is String:
			definitions[str(entry.id)] = entry
	await test_data_and_credits()
	world = _make_world()
	await frames(3)
	await test_pairs_and_stats()
	await test_materials()
	await test_role_clips()
	await test_death()
	await test_switch_no_leak()
	await test_compare_spot()
	await test_main_scene_hook()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _make_world() -> Node3D:
	var w := Node3D.new()
	w.name = "TestWorld"
	player = CharacterBody3D.new()
	player.name = "Player"
	player.position = Vector3(0.0, 0.0, 8.0)
	w.add_child(player)
	container = Node3D.new()
	container.name = "Enemies"
	w.add_child(container)
	var nav := EnemyNavigation.new()
	nav.name = "Navigation"
	container.add_child(nav)
	root.add_child(w)
	return w

func test_data_and_credits() -> void:
	var cfg := BeastPack.config()
	check(BeastPack.active_set == "ours", "AC-1 default body set is ours")
	var mapped := BeastPack.mapped_ids()
	check(mapped.size() == 6 and "rust_hound" in mapped and "slagtusk" in mapped and "hollow_antler_king" in mapped, "AC-2 six four-legged beasts mapped: %s" % [mapped])
	var animals: Dictionary = cfg.get("animals", {})
	var used := {}
	for enemy_id in mapped:
		var pack := BeastPack.pack_for(enemy_id)
		check(pack != "" and animals.has(pack), "AC-2 %s -> %s" % [enemy_id, pack])
		used[pack] = true
		for role in ["idle", "walk", "run", "attack", "hit", "death", "eat"]:
			var candidates: Array = cfg.get("clips", {}).get(role, [])
			check(candidates.size() > 0, "AC-2 clip role %s mapped for %s" % [role, enemy_id])
		var path := str(animals.get(pack, {}).get("file", ""))
		check(ResourceLoader.exists(path), "AC-5 %s exists (%s)" % [pack, path])
	var dir := DirAccess.open("res://assets/models/animals_q")
	var files: Array[String] = []
	if dir != null:
		for name in dir.get_files():
			if name.ends_with(".glb"):
				files.append(name)
	files.sort()
	check(files.size() == used.size(), "AC-5 only the %d used animals are imported (%s)" % [used.size(), ", ".join(files)])
	for pack in used:
		check(files.has("%s.glb" % str(pack).to_lower()), "AC-5 imported %s.glb" % str(pack).to_lower())
	var credits := FileAccess.get_file_as_string("res://CREDITS.md")
	check("Quaternius" in credits and "Ultimate Animated Animal Pack" in credits and "CC0" in credits and "da156ed5e22b5ec72397db8eccf1e1cf4f43c145a7240605277386bcf3898dc9" in credits, "AC-5 CREDITS.md credits Quaternius pack, CC0, sha256")
	for enemy_id in mapped:
		check(FileAccess.file_exists("res://assets/models/enemy_%s.glb" % str(definitions.get(enemy_id, {}).get("body", {}).get("build", ""))) or enemy_id == "rust_hound", "AC-1 our model for %s still exists" % enemy_id)
	check(FileAccess.file_exists("res://assets/models/enemy_pangolin.glb"), "AC-1 our pangolin model untouched")

func _spawn(enemy_id: String, uid: String, at: Vector3) -> WastelandEnemy:
	return Spawner.make_enemy(definitions[enemy_id], uid, at, world)

var _spawned_pairs: Array = []

func test_pairs_and_stats() -> void:
	_spawned_pairs.clear()
	var offset := 0
	for enemy_id in BeastPack.mapped_ids():
		var def: Dictionary = definitions[enemy_id]
		BeastPack.set_active_set("ours")
		var ours := _spawn(enemy_id, "aq_%s_ours#0" % enemy_id, Vector3(-20.0 + offset, 0.2, -10.0))
		check(ours != null, "AC-1 spawn ours %s" % enemy_id)
		if ours == null:
			continue
		var ours_driver := ours.get_node_or_null("PackDriver") as PackDriver
		check(ours_driver != null, "AC-2 %s has a pack driver" % enemy_id)
		check(ours.model.visible, "AC-1 %s shows our model by default" % enemy_id)
		check(ours_driver != null and ours_driver.body == null, "AC-1 %s builds no pack body in default play (lazy)" % enemy_id)
		var ours_shape := (ours.get_child(0) as CollisionShape3D).shape as CapsuleShape3D
		var stats := {
			"id": enemy_id,
			"health": ours.max_health,
			"damage": float(ours.data.get("damage", 0.0)),
			"move_speed": float(ours.data.get("move_speed", 0.0)),
			"radius": ours_shape.radius,
			"capsule_height": ours_shape.height,
			"position": ours.global_position,
		}
		check(is_equal_approx(stats.health, float(def.get("health", 0.0))), "AC-2 %s health from data (%.1f)" % [enemy_id, stats.health])
		check(is_equal_approx(stats.radius, float(def.get("body", {}).get("radius", 0.32))), "AC-2 %s hitbox radius %.2f" % [enemy_id, stats.radius])
		BeastPack.set_active_set("pack")
		await frames(2)
		check(ours_driver != null and ours_driver.body != null and ours_driver.body.built, "AC-3 %s builds its pack body on the first switch" % enemy_id)
		check(not ours.model.visible and ours_driver != null and ours_driver.body != null and ours_driver.body.visible, "AC-3 %s switches to pack body without respawn" % enemy_id)
		if ours_driver != null and ours_driver.body != null:
			var target := BeastPack.target_height(enemy_id, float(def.get("body", {}).get("height", 1.0)))
			check(absf(ours_driver.body.native_height * ours_driver.body.scale_factor - target) < 0.01, "AC-2 %s pack body scaled to our %.3f m height" % [enemy_id, target])
			var min_y := float(PackBody.animal_config(ours_driver.body.pack_name).get("native_min_y", 0.0))
			check(is_equal_approx(ours_driver.body.orient.position.y, -min_y), "AC-2 %s pack feet on the ground (offset %.3f)" % [enemy_id, ours_driver.body.orient.position.y])
		var pack_enemy := _spawn(enemy_id, "aq_%s_pack#0" % enemy_id, Vector3(4.0 + offset, 0.2, -10.0))
		check(pack_enemy != null, "AC-2 spawn pack %s" % enemy_id)
		if pack_enemy == null:
			BeastPack.set_active_set("ours")
			continue
		var pack_driver := pack_enemy.get_node_or_null("PackDriver") as PackDriver
		check(pack_driver != null and pack_driver.body != null and pack_driver.body.built, "AC-2 pack %s has built body" % enemy_id)
		var pack_shape := (pack_enemy.get_child(0) as CollisionShape3D).shape as CapsuleShape3D
		check(is_equal_approx(pack_enemy.max_health, stats.health), "AC-2 %s same health %.1f" % [enemy_id, pack_enemy.max_health])
		check(is_equal_approx(float(pack_enemy.data.get("damage", 0.0)), stats.damage), "AC-2 %s same damage %.1f" % [enemy_id, stats.damage])
		check(is_equal_approx(float(pack_enemy.data.get("move_speed", 0.0)), stats.move_speed), "AC-2 %s same move speed %.1f" % [enemy_id, stats.move_speed])
		check(is_equal_approx(pack_shape.radius, stats.radius) and is_equal_approx(pack_shape.height, stats.capsule_height), "AC-2 %s same hitbox (r=%.2f h=%.2f)" % [enemy_id, pack_shape.radius, pack_shape.height])
		check(pack_enemy.faction == ours.faction and pack_enemy.behaviour == ours.behaviour, "AC-2 %s same faction/behaviour (%s/%s)" % [enemy_id, pack_enemy.faction, pack_enemy.behaviour])
		pack_enemy.set_physics_process(false)
		ours.set_physics_process(false)
		if pack_driver != null and pack_driver.body != null:
			for role in ["idle", "walk", "run", "attack", "hit", "death", "eat"]:
				check(pack_driver.body.has_clip(role), "AC-2 %s pack has %s clip (%s)" % [enemy_id, role, pack_driver.body.clips.get(role, "")])
		_spawned_pairs.append({"id": enemy_id, "ours": ours, "pack": pack_enemy, "ours_driver": ours_driver, "pack_driver": pack_driver, "stats": stats})
		offset += 2
		BeastPack.set_active_set("ours")
		await frames(2)

func test_materials() -> void:
	var allowed := ["hide", "glass", "leather", "bone", "stone", "cloth"]
	for pair in _spawned_pairs:
		var driver: PackDriver = pair["pack_driver"]
		if driver == null or driver.body == null:
			continue
		var enemy_id: String = pair["id"]
		var had_eye := false
		var all_library := true
		var normal_detail := true
		var textured := true
		for mesh_instance in driver.body.meshes:
			for index in mesh_instance.mesh.get_surface_count():
				var material := mesh_instance.get_surface_override_material(index) as BaseMaterial3D
				if material == null:
					all_library = false
					continue
				var kind := material.resource_name.split("_")[0]
				if not kind in allowed:
					all_library = false
				if kind == "glass":
					had_eye = true
				if material.albedo_texture == null:
					textured = false
				if kind == "hide" and not material.normal_enabled:
					normal_detail = false
				if not material.uv1_triplanar:
					all_library = false
		check(all_library, "AC-4 %s pack surfaces use our material library" % enemy_id)
		check(textured, "AC-4 %s pack materials have albedo texture detail" % enemy_id)
		check(normal_detail, "AC-4 %s pack hide has normal detail" % enemy_id)
		check(had_eye, "AC-4 %s pack has glossy eye material" % enemy_id)

func test_role_clips() -> void:
	for pair in _spawned_pairs:
		var enemy: WastelandEnemy = pair["pack"]
		var ours: WastelandEnemy = pair["ours"]
		var driver: PackDriver = pair["pack_driver"]
		if driver == null or driver.body == null or enemy == null:
			continue
		var enemy_id: String = pair["id"]
		var body := driver.body
		var scale := body.scale_factor
		BeastPack.set_active_set("pack")
		enemy.state = "chase"
		var move_speed := float(enemy.data.get("move_speed", 3.0))
		enemy.velocity = Vector3(move_speed, 0.0, 0.0)
		await frames(1)
		var run_expected := clampf(move_speed / maxf(body.native_run_speed * scale, 0.01), 0.3, 4.0)
		check(body.current_role == "run" and is_equal_approx(body.playback_speed, run_expected), "AC-2 %s chase uses run clip at foot-matched speed (%.2f x)" % [enemy_id, body.playback_speed])
		body.play_role("idle")
		enemy.velocity = Vector3(move_speed * 0.3, 0.0, 0.0)
		await frames(1)
		var walk_expected := clampf(move_speed * 0.3 / maxf(body.native_walk_speed * scale, 0.01), 0.3, 4.0)
		check(body.current_role == "walk" and is_equal_approx(body.playback_speed, walk_expected), "AC-2 %s patrol uses walk clip at foot-matched speed (%.2f x)" % [enemy_id, body.playback_speed])
		enemy.velocity = Vector3(move_speed * 0.45, 0.0, 0.0)
		await frames(1)
		var faster := body.playback_speed
		check(faster > walk_expected, "AC-2 %s faster movement speeds the walk clip (no foot sliding)" % enemy_id)
		enemy.velocity = Vector3.ZERO
		await frames(1)
		check(body.current_role == "idle", "AC-2 %s standing uses idle clip" % enemy_id)
		# hit and attack
		var hp_before := enemy.health
		var ours_hp_before := ours.health
		enemy.take_hit(1.0, enemy.global_position + Vector3(2.0, 0.0, 0.0))
		ours.take_hit(1.0, ours.global_position + Vector3(2.0, 0.0, 0.0))
		await frames(1)
		check(is_equal_approx(enemy.health, hp_before - 1.0) and is_equal_approx(ours.health, ours_hp_before - 1.0), "AC-2 %s both take the same damage" % enemy_id)
		check(body.current_role == "hit", "AC-2 %s hit reacts with the hit clip" % enemy_id)
		driver.hit_time_left = 0.0
		enemy.state = "windup"
		await frames(2)
		check(body.current_role == "attack", "AC-2 %s windup/attack uses the attack clip" % enemy_id)
		enemy.state = "idle"
		await frames(2)
		BeastPack.set_active_set("ours")

func test_death() -> void:
	for pair in _spawned_pairs:
		var enemy: WastelandEnemy = pair["pack"]
		var ours: WastelandEnemy = pair["ours"]
		var driver: PackDriver = pair["pack_driver"]
		if enemy == null or ours == null or driver == null or driver.body == null:
			continue
		var enemy_id: String = pair["id"]
		BeastPack.set_active_set("pack")
		await frames(1)
		enemy.take_hit(1.0e9, enemy.global_position + Vector3(2.0, 0.0, 0.0))
		ours.take_hit(1.0e9, ours.global_position + Vector3(2.0, 0.0, 0.0))
		await frames(2)
		check(enemy.health <= 0.0 and enemy.state == "dead", "AC-2 %s pack enemy dies" % enemy_id)
		check(ours.health <= 0.0 and ours.state == "dead", "AC-1 %s ours enemy dies" % enemy_id)
		check(driver.body.current_role == "death", "AC-2 %s pack death plays its Death clip (%s)" % [enemy_id, driver.body.current_clip])
		check(enemy.death_fall == null, "AC-2 %s pack death is the pack clip, not the generic topple" % enemy_id)
		check(enemy.global_basis.is_equal_approx(Basis.IDENTITY), "AC-2 %s pack corpse stays upright for its own fall" % enemy_id)
		BeastPack.set_active_set("ours")
		await frames(1)

func test_switch_no_leak() -> void:
	BeastPack.set_active_set("ours")
	# let the transient hit/death fx from the damage tests finish and free themselves
	await create_timer(3.0).timeout
	await frames(2)
	var before := node_count(world)
	var drivers_before := 0
	var meshes_before := 0
	for pair in _spawned_pairs:
		for key in ["ours_driver", "pack_driver"]:
			var driver: PackDriver = pair[key]
			if driver != null and driver.body != null:
				drivers_before += 1
				meshes_before += driver.body.meshes.size()
	var visible_ok := true
	var overlay_ok := true
	for i in 12:
		BeastPack.toggle()
		await frames(1)
		for pair in _spawned_pairs:
			var driver: PackDriver = pair["pack_driver"]
			var enemy: WastelandEnemy = pair["pack"]
			if driver == null or driver.body == null or enemy == null or enemy.state == "dead":
				continue
			if BeastPack.active_set == "pack":
				if not driver.body.visible or enemy.model.visible:
					visible_ok = false
			else:
				if driver.body.visible or not enemy.model.visible:
					visible_ok = false
	BeastPack.set_active_set("ours")
	await frames(2)
	var after := node_count(world)
	check(before == after, "AC-3 toggling the set does not leak nodes (%d -> %d)" % [before, after])
	var drivers_after := 0
	var meshes_after := 0
	for pair in _spawned_pairs:
		for key in ["ours_driver", "pack_driver"]:
			var driver: PackDriver = pair[key]
			if driver != null and driver.body != null:
				if driver.get_node_or_null("PackBody") == null:
					overlay_ok = false
				drivers_after += 1
				meshes_after += driver.body.meshes.size()
	check(drivers_before == drivers_after and meshes_before == meshes_after, "AC-3 one persistent pack body per mapped enemy (%d drivers, %d meshes)" % [drivers_after, meshes_after])
	check(visible_ok, "AC-3 switch swaps the visible body on every mapped enemy")
	check(overlay_ok, "AC-3 drivers keep their bodies")
	check(InputMap.has_action("beast_toggle") and InputMap.has_action("beast_compare"), "AC-3 switch and compare keys are mapped")
	var toggle_event_ok := false
	for event in InputMap.action_get_events("beast_toggle"):
		if event is InputEventKey and (event as InputEventKey).physical_keycode == KEY_F7:
			toggle_event_ok = true
	var compare_event_ok := false
	for event in InputMap.action_get_events("beast_compare"):
		if event is InputEventKey and (event as InputEventKey).physical_keycode == KEY_F8:
			compare_event_ok = true
	check(toggle_event_ok and compare_event_ok, "AC-3 F7 toggles sets, F8 opens the compare spot")

func test_compare_spot() -> void:
	var w2 := Node3D.new()
	w2.name = "CompareTestWorld"
	var p2 := CharacterBody3D.new()
	p2.name = "Player"
	p2.position = Vector3(1.5, 0.0, 2.5)
	w2.add_child(p2)
	root.add_child(w2)
	BeastPack.set_active_set("ours")
	var node := BeastCompare.install(w2) as BeastCompare
	await frames(2)
	check(node != null and w2.get_node_or_null("BeastCompare") != null, "AC-3 compare spot installs with one world hook")
	if node == null:
		w2.queue_free()
		return
	check(not node.compare_on and node.actors.is_empty() and node.actors_root == null, "AC-3 compare spot is off in normal play (no actors/markers)")
	var base_nodes := node_count(w2)
	var saved := p2.global_position
	var entered := node.set_compare(true)
	await frames(1)
	check(entered and node.compare_on, "AC-3 F8 action enters compare mode")
	check(node.spot_ready and node.obstacle_count >= 0, "Amendment 1: the spot is searched once on first use (%d obstacles)" % node.obstacle_count)
	check(node.spot_clearance >= 4.0 and node.spot_flatness_span <= 1.2, "Amendment 1: spot clear (>=4 m) and flat (span %.2f, clearance %.1f)" % [node.spot_flatness_span, node.spot_clearance])
	var dist_from_start := Vector2(node.center.x, node.center.z).length()
	check(dist_from_start >= 12.0 and dist_from_start <= 32.0, "AC-3 compare spot is a short walk from the start (%.1f m)" % dist_from_start)
	check(node.actors.size() == 12, "AC-3 six pairs = twelve actors (%d)" % node.actors.size())
	var ours_count := 0
	var pack_count := 0
	var labels_ok := true
	var layout_ok := true
	var roles_ok := true
	var names_ok := true
	var ours_parts_ok := true
	var large_labels_ok := true
	var row_ok := true
	var pair_centers: Array[Vector2] = []
	var pack_roles := {}
	var ours_actions := {}
	for i in range(0, node.actors.size(), 2):
		var ours_actor := node.actors[i]
		var pack_actor := node.actors[i + 1]
		if ours_actor.kind == "ours":
			ours_count += 1
		if pack_actor.kind == "pack":
			pack_count += 1
		if ours_actor.label == null or pack_actor.label == null or ours_actor.label.text == "" or pack_actor.label.text == "":
			labels_ok = false
		if not ours_actor.label.text.contains("(ours)") or not pack_actor.label.text.contains("(pack)"):
			names_ok = false
		if ours_actor.label != null and (ours_actor.label.font_size < 40 or ours_actor.label.pixel_size < 0.004):
			large_labels_ok = false
		if pack_actor.label != null and (pack_actor.label.font_size < 40 or pack_actor.label.pixel_size < 0.004):
			large_labels_ok = false
		if ours_actor.base_pos.distance_to(pack_actor.base_pos) < 1.95 or ours_actor.base_pos.distance_to(pack_actor.base_pos) > 2.05:
			layout_ok = false
		pair_centers.append(Vector2((ours_actor.base_pos.x + pack_actor.base_pos.x) * 0.5, (ours_actor.base_pos.z + pack_actor.base_pos.z) * 0.5))
		if ours_actor.ours_model == null or not ours_actor.parts.has("torso") or not ours_actor.parts.has("head"):
			ours_parts_ok = false
		if pack_actor.pack_body == null or not pack_actor.pack_body.built:
			roles_ok = false
		else:
			roles_ok = roles_ok and is_equal_approx(pack_actor.walk_speed, pack_actor.pack_body.walk_ground_speed())
	if pair_centers.size() >= 2:
		var line_dir := (pair_centers[pair_centers.size() - 1] - pair_centers[0]).normalized()
		for center_point in pair_centers:
			var rel := center_point - pair_centers[0]
			if absf(rel.x * line_dir.y - rel.y * line_dir.x) > 0.05:
				row_ok = false
		for i in range(1, pair_centers.size()):
			if (pair_centers[i] as Vector2).distance_to(pair_centers[i - 1] as Vector2) < 4.0:
				row_ok = false
	check(row_ok, "Amendment 1: all six pairs stand in one row at least 4 m apart")
	check(layout_ok, "Amendment 1: ours and its pack mate stand 2 m apart")
	check(ours_count == 6 and pack_count == 6, "AC-3 each of ours stands beside its pack counterpart (ours=%d pack=%d)" % [ours_count, pack_count])
	check(labels_ok and names_ok, "AC-3 every actor has a name label above it")
	check(large_labels_ok, "Amendment 1: labels are larger (font >= 40, pixel_size >= 0.004)")
	check(ours_parts_ok, "AC-3 our actors show our own articulated models")
	check(roles_ok, "AC-3 pack actors walk at their clip's own ground speed (no sliding)")
	check(p2.global_position.distance_to(saved) > 5.0, "AC-3 compare mode teleports the player to the spot")
	node.set_physics_process(false)
	var step := 1.0 / 60.0
	for frame in 840:
		node.advance(step)
		for actor in node.actors:
			if actor.kind == "ours":
				if not ours_actions.has(actor.name):
					ours_actions[actor.name] = {}
				(ours_actions[actor.name] as Dictionary)[actor.action] = true
			else:
				if not pack_roles.has(actor.name):
					pack_roles[actor.name] = {}
				var actions: Dictionary = pack_roles[actor.name]
				if not actions.has(actor.action):
					actions[actor.action] = {}
				(actions[actor.action] as Dictionary)[actor.pack_body.current_role] = true
	var cycle_ok := true
	for actor_name in ours_actions:
		var seen: Dictionary = ours_actions[actor_name]
		if not (seen.has("walk") and seen.has("eat") and seen.has("attack_ours")):
			cycle_ok = false
	for actor_name in pack_roles:
		var actions: Dictionary = pack_roles[actor_name]
		if not actions.has("walk") or not (actions["walk"] as Dictionary).has("walk"):
			cycle_ok = false
		if not actions.has("eat") or not (actions["eat"] as Dictionary).has("eat"):
			cycle_ok = false
		if not actions.has("attack_pack") or not (actions["attack_pack"] as Dictionary).has("attack"):
			cycle_ok = false
	check(cycle_ok, "AC-3 both sets walk, eat and attack in turn over the cycle")
	check(node.actors[0].walk_phase > 0.0 or node.actors[2].walk_phase > 0.0, "AC-3 our actors animate their walk cycle")
	var pack_moved := false
	for actor in node.actors:
		if actor.kind == "pack" and absf(actor.lane_offset) > 0.01:
			pack_moved = true
			break
	check(pack_moved, "AC-3 compare actors walk back and forth")
	var left := node.set_compare(false)
	await frames(2)
	check(not left and not node.compare_on and node.actors.is_empty(), "AC-3 F8 leaves compare mode")
	check(p2.global_position.distance_to(saved) < 0.05, "AC-3 leaving restores the player position")
	check(node_count(w2) == base_nodes, "AC-3 compare mode leaks no nodes (%d -> %d)" % [base_nodes, node_count(w2)])
	w2.queue_free()
	await frames(2)

func test_main_scene_hook() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(3)
	check(main.get_node_or_null("BeastCompare") != null, "world.gd hook installs BeastCompare")
	check(main.get_node_or_null("Enemies") != null, "main world still builds its enemies")
	var mapped_with_driver := 0
	var mapped_total := 0
	for node in get_nodes_in_group("enemy"):
		if BeastPack.is_mapped(str(node.get("enemy_id"))):
			mapped_total += 1
			if node.get_node_or_null("PackDriver") != null:
				mapped_with_driver += 1
	check(mapped_total == 0 or mapped_with_driver == mapped_total, "world enemies: %d/%d mapped enemies have their pack driver" % [mapped_with_driver, mapped_total])
	var compare := main.get_node_or_null("BeastCompare") as BeastCompare
	if compare != null:
		compare.ensure_spot()
		check(compare.obstacle_count >= 50, "Amendment 1: real world obstacles scanned (%d)" % compare.obstacle_count)
		check(compare.spot_clearance >= 4.0, "Amendment 1: real compare spot has no props/colliders within 4 m (clearance %.2f m, nearest %s)" % [compare.spot_clearance, compare.spot_nearest])
		check(compare.spot_flatness_span <= 1.2, "Amendment 1: real compare spot is flat open ground (span %.2f m over the row)" % compare.spot_flatness_span)
		check(compare.spot_local_flatness <= 0.35, "Amendment 1: real compare spot is locally flat under every actor (%.2f m)" % compare.spot_local_flatness)
		var spot_dist := Vector2(compare.center.x, compare.center.z).length()
		check(spot_dist >= 14.0 and spot_dist <= 30.0, "AC-3 real compare spot is a short walk from the start (%.1f m at %.1f, %.1f)" % [spot_dist, compare.center.x, compare.center.z])
		var entered := compare.set_compare(true)
		await frames(1)
		check(entered and compare.actors.size() == 12, "Amendment 1: real compare spot builds twelve actors")
		if entered:
			var row_ok := true
			var centers: Array[Vector2] = []
			for i in range(0, compare.actors.size(), 2):
				var ours_actor := compare.actors[i]
				var pack_actor := compare.actors[i + 1]
				var ours_p := Vector2(ours_actor.base_pos.x, ours_actor.base_pos.z)
				var pack_p := Vector2(pack_actor.base_pos.x, pack_actor.base_pos.z)
				if absf(ours_p.distance_to(pack_p) - 2.0) > 0.05:
					row_ok = false
				centers.append((ours_p + pack_p) * 0.5)
			if centers.size() >= 2:
				var line_dir := (centers[centers.size() - 1] - centers[0]).normalized()
				for center_point in centers:
					var rel := center_point - centers[0]
					if absf(rel.x * line_dir.y - rel.y * line_dir.x) > 0.05:
						row_ok = false
				for i in range(1, centers.size()):
					if (centers[i] as Vector2).distance_to(centers[i - 1] as Vector2) < 4.0:
						row_ok = false
			check(row_ok, "Amendment 1: real compare spot is one row of 6 pairs >= 4 m apart, mates 2 m apart")
			# verify actual actor positions against every scanned obstacle
			var obstacles := compare._collect_obstacles()
			var min_distance := 999.0
			var blocking := ""
			for i in range(0, compare.actors.size(), 2):
				for actor in [compare.actors[i], compare.actors[i + 1]]:
					var p := Vector2(actor.base_pos.x, actor.base_pos.z)
					for obstacle in obstacles:
						var d := compare._rect_distance(p, obstacle["rect"] as Rect2)
						if d < min_distance:
							min_distance = d
							blocking = str(obstacle.get("name", ""))
			check(min_distance >= 4.0, "Amendment 1: no prop within 4 m of any real compare actor (nearest %.2f m %s)" % [min_distance, blocking])
			compare.set_compare(false)
			await frames(1)
	BeastPack.set_active_set("ours")
	main.queue_free()
	await frames(2)
