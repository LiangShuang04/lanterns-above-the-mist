extends SceneTree
## Weapon workstream tests: godot --headless --path . --script res://tests/test_weapons.gd

var failures := 0

const HOLD_MOVE_IDS := ["rusty_machete", "improvised_hammer", "scrap_knife", "radiator_axe"]
const HOLD_CLEARANCE := 0.25
const HOLD_GROUND_MARGIN := 0.02
const HOLD_MIN_SAMPLES := 20
const MoveKit = preload("res://scripts/character/move_kit.gd")
## Story 010: one-handed weapons return to the upright main grip over ~0.08 s.
const HOLD_RETURN_MIN := 0.05
const HOLD_RETURN_MAX := 0.11
const MAIN_GRIP_EPS := 0.002
const STATE_TIME_SLACK := 0.04
const ATTACK_RECOVER := 0.36
const GRIP_RETURN_HOLD_FRAMES := 45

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
var last_force := Vector3.ZERO
func _ready() -> void:
	add_to_group("enemy")
func take_hit(amount: float, _from: Vector3, force := Vector3.ZERO) -> void:
	health -= amount
	last_force = force
"""

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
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
		var kinds := {}
		var has_spirit := false
		for raw in model.find_children("*", "MeshInstance3D", true, false):
			var mi := raw as MeshInstance3D
			if mi.mesh:
				for i in mi.mesh.get_surface_count():
					var mat := mi.mesh.surface_get_material(i) as StandardMaterial3D
					if mat:
						var kind := str(mat.resource_name).get_slice("_", 0)
						kinds[kind] = true
						if mat.emission_enabled and (mat.emission.r + mat.emission.g + mat.emission.b) > 0.1:
							has_spirit = true
		var allowed := ["steel", "bronze", "gold", "jade", "lacquer", "silk", "spirit"]
		var kinds_ok: bool = kinds.size() >= 4 and has_spirit and kinds.keys().all(func(k): return k in allowed)
		check(kinds_ok, "%s cultivation materials %s, emissive spirit inlay=%s" % [id, kinds.keys(), has_spirit])
		model.free()

func _gameplay_checks(main: Node3D) -> void:
	var player := main.get_node("Player") as CharacterBody3D
	var inv := Game.inventory()
	var visuals := player.get_node_or_null("WeaponVisuals") as WeaponVisuals
	check(visuals != null, "WeaponVisuals attached to the player")
	if visuals == null:
		return
	var right_hand := _hand(player, "right")
	check(right_hand != null, "Right hand node is reachable")
	# equip / unequip
	inv.clear()
	inv.add("rusty_machete")
	var slot: int = inv.slots.find_custom(func(s): return s.get("id") == "rusty_machete")
	check(inv.equip(slot), "Equip machete from the pack")
	await frames(3)
	check(visuals.weapon_id == "rusty_machete" and visuals.weapon != null and visuals.weapon.get_parent() == right_hand, "Equipped weapon sits in the right hand")
	var held_rim := false
	for raw in visuals.weapon.find_children("*", "MeshInstance3D", true, false):
		var mi := raw as MeshInstance3D
		if mi.mesh:
			for i in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(i) as StandardMaterial3D
				if mat and mat.rim_enabled:
					held_rim = true
	check(visuals.weapon.scale.x > 1.0 and visuals.weapon.scale.x <= 1.15 and held_rim, "Equipped weapon reads brighter (rim materials, held scale %.2f <= 1.15)" % visuals.weapon.scale.x)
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
	# two-handed weapon: OffHandGrip marker at second_grip, released on unequip
	inv.clear()
	inv.add("salvaged_spear")
	slot = inv.slots.find_custom(func(s): return s.get("id") == "salvaged_spear")
	inv.equip(slot)
	await frames(5)
	var spear_design := WeaponVisuals.get_design("salvaged_spear")
	var second: Variant = spear_design.get("second_grip", 0.4)
	var second_vec: Vector3 = Vector3(float(second[0]), float(second[1]), float(second[2])) if second is Array else Vector3(0, float(second), 0)
	var marker := visuals.weapon.get_node_or_null("OffHandGrip") as Marker3D if visuals.weapon else null
	var marker_error := marker.position.distance_to(second_vec) if marker else INF
	check(marker != null and marker_error <= 0.01, "OffHandGrip marker is at second_grip (error %.4f m)" % marker_error)
	if player.has_method("set_off_hand_target"):
		check(player.get("off_hand_target") == marker, "Player off_hand_target is the OffHandGrip marker")
	# attack: trail only during active frames, a hit spawns pool particles that return
	inv.clear()
	if player.has_method("set_off_hand_target"):
		check(player.get("off_hand_target") == null, "Unequip releases the off-hand target")
	await _hold_checks(main, player, visuals, inv)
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
	var trail: Trail3D = visuals.trail
	var impacts: WeaponImpacts = visuals.impacts
	var machete_len := float(visuals.design.get("length", 0.5))
	var machete_grip := float(visuals.design.get("grip_length", 0.14))
	var tip_expected := Vector3(0, machete_len - machete_grip * 0.5, 0)
	var grad := trail.color_gradient if trail else null
	var trail_shape_ok := trail != null and trail.get_parent() == visuals.weapon and trail.name == "SwingTrail" and is_equal_approx(trail.lifetime, 0.15) and absf(trail.width - 0.28 * machete_len) < 0.001 and trail.position.distance_to(tip_expected) < 0.001 and trail.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	check(trail_shape_ok and grad != null and grad.get_color(0).a > 0.55 and grad.get_color(grad.get_point_count() - 1).a < 0.05, "SwingTrail is a Trail3D at the tip (0.15 s, 0.28 x length, fading gradient, no shadows)")
	check(trail != null and impacts != null and not trail.emitting, "Trail is not emitting before the attack")
	var hp_before: float = dummy.health
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	check(combat.begin_attack("light"), "Equipped light attack starts")
	var saw_active := false
	var saw_trail_active := false
	var trail_before_active := false
	var trail_unexpected := false
	var active_end_tick := -1
	var last_follow_ticks := -1
	var hit_spawned := false
	var effect_kind := ""
	var contact := {"point": null, "kind": ""}
	test_combat.hit_landed.connect(func(_target: Node, point: Vector3, kind: String):
		contact.point = point
		contact.kind = kind
	)
	for i in 100:
		await frames(1)
		var tick := int(Engine.get_physics_frames())
		var attacking: bool = player.state == "attack"
		var active_now: bool = bool(combat.call("is_attack_active")) and attacking
		var follow_ticks := 0
		if active_now:
			saw_active = true
			active_end_tick = -1
		elif saw_active:
			if active_end_tick < 0:
				active_end_tick = tick
			follow_ticks = tick - active_end_tick + 1
		if trail and trail.emitting:
			if not attacking:
				trail_unexpected = true
			if active_now:
				saw_trail_active = true
			elif not saw_active:
				trail_before_active = true
			elif active_end_tick >= 0:
				last_follow_ticks = maxi(last_follow_ticks, follow_ticks)
		if impacts.active_count() > 0:
			hit_spawned = true
			for p in impacts.pool:
				if p.emitting and p.has_meta("effect_kind"):
					effect_kind = str(p.get_meta("effect_kind"))
		if i > 20 and not bool(combat.call("is_attack_active")) and combat.pending.is_empty() and impacts.active_count() == 0 and not trail.emitting:
			break
	var follow_seconds := last_follow_ticks / float(Engine.physics_ticks_per_second) if last_follow_ticks >= 1 else -1.0
	check(saw_active and saw_trail_active and not trail_before_active and not trail_unexpected, "Trail emits from active into follow-through while attacking (active=%s, trail=%s, before=%s, outside=%s)" % [saw_active, saw_trail_active, trail_before_active, trail_unexpected])
	check(last_follow_ticks >= 1 and follow_seconds <= 0.15, "Trail follow-through stops within 0.15 s after active ends (%.3f s)" % follow_seconds)
	check(not trail.emitting, "Trail is not emitting when the swing ends")
	check(dummy.health < hp_before, "Light attack landed on the dummy (%.0f -> %.0f)" % [hp_before, dummy.health])
	var toward := player.global_position - dummy.global_position
	toward.y = 0.0
	var expected_point := dummy.global_position + Vector3.UP * 0.8 + toward.normalized() * 0.25
	var point_error: float = (contact.point as Vector3).distance_to(expected_point) if contact.point != null else INF
	var expected_kind := str(PlayerCombat.moveset_for("rusty_machete").hit_sound)
	check(contact.kind == expected_kind and point_error < 0.01, "hit_landed carries the authored sound kind and enemy-side contact point (error %.4f m)" % point_error)
	check(hit_spawned and effect_kind == "blood", "A hit spawned blood particles from the pool (kind=%s)" % effect_kind)
	check(impacts.active_count() == 0 and impacts.pool.size() == WeaponImpacts.POOL_SIZE and impacts.pool.all(func(p): return not p.emitting), "Impact pool returns all particles after their lifetime")
	var sub_counts_ok: bool = impacts.sub_pools.has("sparks") and impacts.sub_pools.has("blood") and impacts.sub_pools.has("dust") and impacts.sub_pools["sparks"].size() == 5 and impacts.sub_pools["blood"].size() == 4 and impacts.sub_pools["dust"].size() == 3
	check(sub_counts_ok and impacts.pool.size() == 12, "Fixed sub-pools built once: sparks 5, blood 4, dust 3")
	# readable effect kinds: own draw pass/size, spec tuning, pooled spark flash, no node allocation
	var spark = impacts.burst(Vector3(1, 0.8, 0), "metal", "construct")
	var blood = impacts.burst(Vector3(1, 0.8, 0), "wood", "ghoul")
	var dust = impacts.burst(Vector3(1, 0.8, 0), "wood", "")
	var spark_mesh := spark.draw_pass_1 as QuadMesh if spark else null
	var spark_proc := spark.process_material as ParticleProcessMaterial if spark else null
	var spark_mat := spark_mesh.material as StandardMaterial3D if spark_mesh else null
	check(spark != null and str(spark.get_meta("effect_kind")) == "sparks" and spark.amount == 24 and is_equal_approx(spark.lifetime, 0.35) and spark_mesh != null and spark_mesh.size.distance_to(Vector2(0.012, 0.09)) < 0.001 and spark_proc != null and spark_proc.particle_flag_align_y and is_equal_approx(spark_proc.spread, 70.0) and is_equal_approx(spark_proc.initial_velocity_min, 3.0) and is_equal_approx(spark_proc.initial_velocity_max, 7.0) and is_equal_approx(spark_proc.gravity.y, -9.0) and spark_proc.scale_curve != null and spark_mat != null and spark_mat.emission_enabled and spark_mat.emission_energy_multiplier >= 4.0, "Sparks: 24 aligned streaks, 3-7 m/s, 70deg, gravity -9, HDR emission")
	var blood_mesh := blood.draw_pass_1 as SphereMesh if blood else null
	var blood_proc := blood.process_material as ParticleProcessMaterial if blood else null
	var blood_mat := blood_mesh.material as StandardMaterial3D if blood_mesh else null
	var blood_min := blood_mesh.height * blood_proc.scale_min if blood_mesh and blood_proc else 0.0
	var blood_max := blood_mesh.height * blood_proc.scale_max if blood_mesh and blood_proc else 0.0
	check(blood != null and str(blood.get_meta("effect_kind")) == "blood" and blood.amount == 16 and is_equal_approx(blood.lifetime, 0.5) and blood_min >= 0.019 and blood_max <= 0.041 and blood_proc != null and is_equal_approx(blood_proc.gravity.y, -9.0) and blood_mat != null and blood_mat.albedo_color.r < 0.5 and not blood_mat.emission_enabled, "Blood: 16 dark 0.02-0.04 m droplets, gravity -9, nothing glowing")
	var dust_mesh := dust.draw_pass_1 as QuadMesh if dust else null
	var dust_proc := dust.process_material as ParticleProcessMaterial if dust else null
	var dust_mat := dust_mesh.material as StandardMaterial3D if dust_mesh else null
	var dust_min := dust_mesh.size.x * dust_proc.scale_min if dust_mesh and dust_proc else 0.0
	var dust_max := dust_mesh.size.x * dust_proc.scale_max if dust_mesh and dust_proc else 0.0
	var dust_tex := dust_mat.albedo_texture as GradientTexture2D if dust_mat else null
	var dust_tex_ok := dust_tex != null and dust_tex.width == 64 and dust_tex.height == 64 and dust_tex.fill == GradientTexture2D.FILL_RADIAL and dust_tex.fill_from.is_equal_approx(Vector2(0.5, 0.5)) and dust_tex.fill_to.is_equal_approx(Vector2(1.0, 0.5)) and dust_tex.gradient != null and dust_tex.gradient.get_color(0).a > 0.99 and dust_tex.gradient.get_color(dust_tex.gradient.get_point_count() - 1).a < 0.01
	var dust_color := dust_mat.albedo_color if dust_mat else Color.BLACK
	check(dust != null and str(dust.get_meta("effect_kind")) == "dust" and dust.amount == 10 and is_equal_approx(dust.lifetime, 0.6) and dust_mesh != null and dust_mesh.size.is_equal_approx(Vector2(0.18, 0.18)) and is_equal_approx(dust_proc.scale_min, 0.7) and is_equal_approx(dust_proc.scale_max, 1.4) and dust_min >= 0.125 and dust_max <= 0.253 and dust_proc != null and dust_proc.alpha_curve != null and dust_proc.gravity.y >= 0.0 and dust_mat != null and dust_mat.billboard_mode == BaseMaterial3D.BILLBOARD_ENABLED and dust_mat.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and dust_tex_ok and dust_color.is_equal_approx(Color(0.55, 0.47, 0.36, 0.35)), "Dust: 10 soft radial-alpha billboard puffs 0.12-0.25 m drifting up")
	check(spark != null and blood != null and dust != null and spark.draw_pass_1 != blood.draw_pass_1 and blood.draw_pass_1 != dust.draw_pass_1 and spark.draw_pass_1 != dust.draw_pass_1, "Each effect kind uses its own draw pass/size")
	var decal_kinds := {}
	for d in impacts.decals:
		if d.visible and d.has_meta("decal_kind"):
			decal_kinds[str(d.get_meta("decal_kind"))] = d
	var blood_decal := decal_kinds.get("blood") as Decal
	var scorch_decal := decal_kinds.get("scorch") as Decal
	check(impacts.decals.size() == WeaponImpacts.DECAL_POOL_SIZE and impacts.decal_textures.has("blood") and impacts.decal_textures.has("scorch") and blood_decal != null and scorch_decal != null, "Hits leave pooled blood/scorch decals on the ground (max 24)")
	check(blood_decal != null and scorch_decal != null and blood_decal.texture_albedo != null and scorch_decal.texture_albedo != null and blood_decal.texture_albedo != scorch_decal.texture_albedo and blood_decal.global_position.y < 0.6 and scorch_decal.global_position.y < 0.6, "Blood and scorch decals use distinct splat textures on the ground")
	check(impacts.flash_left > 0.0 and impacts.flash_light.visible and is_equal_approx(impacts.flash_light.light_energy, 2.0) and is_equal_approx(impacts.flash_light.omni_range, 2.0) and not impacts.flash_light.shadow_enabled, "Sparks flash one pooled 2 m / energy 2 / no-shadow OmniLight")
	await frames(8)
	check(not impacts.flash_light.visible, "Spark flash lasts only ~0.06 s")
	var blood2 = impacts.burst(Vector3(1, 0.8, 0), "wood", "beast")
	check(blood2 != null and not impacts.flash_light.visible, "Blood and dust never trigger the flash light")
	var children_before := impacts.get_child_count()
	for i in 30:
		impacts.burst(Vector3.ZERO, ["metal", "flesh", "wood"][i % 3], ["construct", "raider", ""][i % 3])
	check(impacts.get_child_count() == children_before and impacts.pool.size() == WeaponImpacts.POOL_SIZE and impacts.decals.size() == WeaponImpacts.DECAL_POOL_SIZE, "30 bursts create no new nodes (%d children)" % impacts.get_child_count())
	await frames(50)
	check(impacts.active_count() == 0 and impacts.pool.all(func(p): return not p.emitting), "Effect pool returns all particles after the bursts")
	var spark_fill := []
	for i in 5:
		spark_fill.append(impacts.burst(Vector3.ZERO, "metal", "construct"))
	var spark_drop = impacts.burst(Vector3.ZERO, "metal", "construct")
	var blood_side = impacts.burst(Vector3.ZERO, "flesh", "raider")
	check(spark_fill.all(func(p): return p != null) and spark_drop == null, "A saturated sub-pool drops excess bursts")
	check(blood_side != null and str(blood_side.get_meta("effect_kind")) == "blood", "Other sub-pools stay usable when sparks are saturated")
	await frames(50)
	check(impacts.active_count() == 0 and impacts.pool.all(func(p): return not p.emitting), "Sub-pool emitters return after their lifetimes")
	# hit-stop and enemy flinch through public combat/enemy API
	var light_hit := _measure_hitstop(player, combat, dummy, "light", 100.0)
	var heavy_hit := _measure_hitstop(player, combat, dummy, "heavy", 100.0)
	var kill_hit := _measure_hitstop(player, combat, dummy, "light", 1.0)
	check(float(light_hit["pause"]) >= 0.049 and int(light_hit["ms"]) >= 40 and bool(light_hit["player_frozen"]) and not bool(light_hit["dead"]), "Light hit freezes attacker swing and struck target (~0.05 s)")
	check(float(heavy_hit["pause"]) > float(light_hit["pause"]) and int(heavy_hit["ms"]) > int(light_hit["ms"]) and bool(heavy_hit["player_frozen"]) and not bool(heavy_hit["dead"]), "Heavy hit has a longer hit-stop (%.3f s > %.3f s)" % [float(heavy_hit["pause"]), float(light_hit["pause"])])
	check(float(kill_hit["pause"]) > float(heavy_hit["pause"]) and bool(kill_hit["dead"]) and bool(kill_hit["player_frozen"]), "Kill hit has the longest hit-stop (%.3f s)" % float(kill_hit["pause"]))
	check(float(heavy_hit["force"]) > float(light_hit["force"]) * 1.2, "Heavy hit flinches harder through take_hit impulse (%.2f > %.2f)" % [float(heavy_hit["force"]), float(light_hit["force"])])
	dummy.health = 100.0
	dummy.hit_pause = 0.0
	player.set_physics_process(true)
	await frames(15)
	# decals fade out and return to the pool
	var decals_before_fade := impacts.active_decal_count()
	impacts._process(10.0)
	check(decals_before_fade > 0 and impacts.active_decal_count() == 0 and impacts.decals.all(func(d): return not d.visible and d.modulate.a == 0.0), "Impact decals fade out and return to the pool")
	# camera kick stays tiny (<= 0.5 deg) and only heavy hits trigger it.
	# kind is the authored hit_sound, so heavy comes from PlayerCombat's active attack kind.
	var camera := player.get_node_or_null("CameraRig/SpringArm3D/Camera3D") as Camera3D
	var light_kind := str(PlayerCombat.moveset_for("rusty_machete").hit_sound)
	check(visuals.kick_left == 0.0 and WeaponVisuals.MAX_KICK <= deg_to_rad(0.5) + 0.0001, "Light hits leave the camera still; max kick <= 0.5 degrees")
	combat._release_hitstop()
	combat.pending = ""
	combat.active_kind = ""
	combat.recovery = 0.0
	dummy.faction = "construct"
	check(combat.begin_attack("light"), "Construct light attack starts for the impact-kind check")
	var construct_effect := ""
	for i in 60:
		await frames(1)
		for p in impacts.pool:
			if p.emitting and p.has_meta("effect_kind"):
				construct_effect = str(p.get_meta("effect_kind"))
		if not construct_effect.is_empty():
			break
	check(construct_effect == "sparks" and str(PlayerCombat.moveset_for("rusty_machete").hit_sound) != "heavy", "hit_landed with a hit_sound kind still picks sparks on a construct (%s)" % construct_effect)
	combat._release_hitstop()
	combat.pending = ""
	combat.active_kind = ""
	combat.recovery = 0.0
	await frames(50)
	dummy.faction = "raider"
	if camera:
		var base_x := camera.rotation.x
		visuals.kick_left = 0.0
		check(combat.begin_attack("heavy"), "Heavy attack starts for the camera kick check")
		var peak := 0.0
		var kicked := false
		var health_before_heavy: float = dummy.health
		for i in 80:
			await frames(1)
			peak = maxf(peak, absf(camera.rotation.x - base_x))
			if dummy.health < health_before_heavy or visuals.kick_left > 0.0:
				kicked = true
				combat._release_hitstop()
				break
		await frames(1)
		peak = maxf(peak, absf(camera.rotation.x - base_x))
		check(kicked and peak > 0.0 and peak <= deg_to_rad(0.5) + 0.0005, "Heavy hit camera kick %.3f degrees (<= 0.5)" % rad_to_deg(peak))
		await frames(25)
		check(absf(camera.rotation.x - base_x) < 0.0005 and light_kind != "heavy", "Camera kick decays back to the base view")
	await _grip_return_checks(player, visuals, combat, dummy)
	# weapon pickups use the model
	var pickup := Pickup.create("rusty_machete", 1)
	main.add_child(pickup)
	pickup.global_position = player.global_position + Vector3(2, 0, 0)
	await frames(2)
	check(pickup.get_node_or_null("WeaponModel") != null and pickup._meshes.size() > 0 and pickup._meshes.all(func(m): return m.material_override is StandardMaterial3D and not (m.material_override as StandardMaterial3D).rim_enabled), "Weapon pickup is built from the unchanged weapon model without equipped rim (%d surfaces)" % pickup._meshes.size())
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

func _measure_hitstop(player: CharacterBody3D, combat: Node, dummy: Node3D, kind: String, health: float) -> Dictionary:
	combat.call("_release_hitstop")
	player.set_physics_process(true)
	dummy.set_physics_process(false)
	dummy.health = health
	dummy.hit_pause = 0.0
	dummy.last_force = Vector3.ZERO
	var model := player.get_node("Model") as Node3D
	model.rotation.y = 0.0
	var weapon: Dictionary = Game.inventory().equipped_item("weapon")
	combat.weapon_stats = weapon.get("stats", {}).duplicate()
	combat.moveset = PlayerCombat.moveset_for(str(weapon.get("id", "fists")))
	combat.attack_move = combat.moveset[kind].duplicate(true)
	combat.attack_forward = -model.global_basis.z
	combat.attack_forward.y = 0.0
	combat.attack_forward = combat.attack_forward.normalized()
	combat.swing_hits.clear()
	dummy.global_position = player.global_position + Vector3(0, 0.1, -0.8)
	var before_ms := Time.get_ticks_msec()
	combat.land_attack(kind)
	var result := {
		"pause": float(dummy.hit_pause),
		"force": (dummy.last_force as Vector3).length(),
		"ms": combat.hitstop_until - before_ms,
		"dead": dummy.health <= 0.0,
		"player_frozen": not player.is_physics_processing(),
	}
	combat._release_hitstop()
	return result

func _hand(player: CharacterBody3D, side: String) -> Node3D:
	if player.has_method("get_hand"):
		return player.call("get_hand", side) as Node3D
	var parts = player.get("parts")
	if parts is Dictionary:
		var key := "hand_l" if side in ["l", "left"] else "hand_r"
		return parts.get(key) as Node3D
	return null

func verify_handedness(player: CharacterBody3D, visuals: WeaponVisuals, combat: Node, _dummy: Node3D) -> void:
	var right_hand := _hand(player, "right")
	check(visuals.weapon != null and visuals.weapon.get_parent() == right_hand, "Weapon remains in the right hand through combat checks")
	check(combat.has_signal("hit_landed") and combat.has_method("is_attack_active"), "PlayerCombat exposes hit_landed and is_attack_active")

# ---- story 008: one-handed weapons held clear of the body -------------------

## A 40 x 40 m floating platform keeps every walk/run sample clear of ruins,
## props, loot and enemies, exactly like the character tests' floor.
func _hold_checks(main: Node3D, player: CharacterBody3D, visuals: WeaponVisuals, inv) -> void:
	var platform := StaticBody3D.new()
	platform.name = "HoldTestFloor"
	var platform_shape := BoxShape3D.new()
	platform_shape.size = Vector3(40, 1, 40)
	var platform_collision := CollisionShape3D.new()
	platform_collision.shape = platform_shape
	platform.add_child(platform_collision)
	main.add_child(platform)
	platform.global_position = Vector3(100, 29.5, 100)
	var one_handers: Array = []
	for item in Game.items().all_items():
		if str(item.get("category", "")) != "weapon":
			continue
		var design := WeaponVisuals.get_design(str(item.get("id", "")))
		if str(design.get("hold", "one_hand")) == "one_hand":
			one_handers.append(str(item.get("id", "")))
	check(one_handers.size() == 9, "There are 9 one-handed weapon designs (%d)" % one_handers.size())
	for id in one_handers:
		await _hold_one(main, player, visuals, inv, str(id), id in HOLD_MOVE_IDS)
	# Settle back at the platform centre so no leftover run skews the axes check.
	player.global_position = Vector3(100, 30.1, 100)
	player.velocity = Vector3.ZERO
	player.fall_peak = 30.1
	player.get_node("CameraRig").yaw = 0.0
	for i in 60:
		await frames(1)
		if player.is_on_floor() and str(player.get("state")) == "idle":
			break
	await frames(4)
	await _hold_axes_check(player, visuals)
	# Leave the player settled at the spawn for the attack checks that follow.
	player.global_position = Vector3(0, 0.9, 0)
	player.velocity = Vector3.ZERO
	player.fall_peak = 0.9
	player.get_node("CameraRig").yaw = 0.0
	for i in 90:
		await frames(1)
		if player.is_on_floor() and str(player.get("state")) == "idle":
			await frames(4)
			break
	platform.queue_free()

func _hold_one(main: Node3D, player: CharacterBody3D, visuals: WeaponVisuals, inv, id: String, do_move: bool) -> void:
	player.global_position = Vector3(100, 30.1, 100)
	player.velocity = Vector3.ZERO
	player.fall_peak = 30.1
	player.get_node("CameraRig").yaw = 0.0
	Input.action_release("move_forward")
	await frames(20)
	inv.clear()
	inv.add(id)
	var slot: int = inv.slots.find_custom(func(s): return s.get("id") == id)
	check(inv.equip(slot), "Equip %s for the hold checks" % id)
	await frames(4)
	check(visuals.weapon != null and visuals.weapon.get_parent() == _hand(player, "right"), "%s hangs from the right palm" % id)
	var design := visuals.design
	var tip_local := Vector3(0, float(design.get("length", 0.5)) - float(design.get("grip_length", 0.14)) * 0.5, 0)
	var idle_acc := _hold_acc()
	await _hold_idle(player, visuals, tip_local, idle_acc)
	_check_hold(id, "idle", idle_acc)
	if do_move:
		var walk_acc := _hold_acc()
		await _hold_walk(player, visuals, tip_local, walk_acc)
		_check_hold(id, "walk", walk_acc)
		player.global_position = Vector3(100, 30.1, 100)
		player.velocity = Vector3.ZERO
		player.fall_peak = 30.1
		await frames(12)
		var run_acc := _hold_acc()
		await _hold_run(player, visuals, tip_local, run_acc)
		_check_hold(id, "run", run_acc)
	Input.action_release("move_forward")

func _hold_acc() -> Dictionary:
	return {"tip": INF, "mid": INF, "tip_y": INF, "samples": 0}

func _hold_accumulate(player: CharacterBody3D, visuals: WeaponVisuals, tip_local: Vector3, acc: Dictionary, want: String) -> void:
	if str(player.get("state")) != want:
		return
	var weapon: Node3D = visuals.weapon
	if weapon == null:
		return
	var tip: Vector3 = weapon.global_transform * tip_local
	var mid: Vector3 = weapon.global_transform * (tip_local * 0.5)
	var origin := player.global_position
	acc.tip = minf(float(acc.tip), Vector2(tip.x - origin.x, tip.z - origin.z).length())
	acc.mid = minf(float(acc.mid), Vector2(mid.x - origin.x, mid.z - origin.z).length())
	acc.tip_y = minf(float(acc.tip_y), tip.y - origin.y)
	acc.samples = int(acc.samples) + 1

func _hold_idle(player: CharacterBody3D, visuals: WeaponVisuals, tip_local: Vector3, acc: Dictionary) -> void:
	for i in 44:
		await frames(1)
		if i >= 6:
			_hold_accumulate(player, visuals, tip_local, acc, "idle")

func _hold_walk(player: CharacterBody3D, visuals: WeaponVisuals, tip_local: Vector3, acc: Dictionary) -> void:
	# Short taps stay under the 0.6 s hold that would blend into the run pose.
	for k in 4:
		Input.action_press("move_forward")
		for i in 21:
			await frames(1)
			_hold_accumulate(player, visuals, tip_local, acc, "walk")
		Input.action_release("move_forward")
		for i in 9:
			await frames(1)

func _hold_run(player: CharacterBody3D, visuals: WeaponVisuals, tip_local: Vector3, acc: Dictionary) -> void:
	Input.action_press("move_forward")
	for i in 55:
		await frames(1)
	for i in 70:
		await frames(1)
		_hold_accumulate(player, visuals, tip_local, acc, "run")
	Input.action_release("move_forward")

func _check_hold(id: String, state: String, acc: Dictionary) -> void:
	var samples := int(acc.samples)
	check(samples >= HOLD_MIN_SAMPLES, "%s %s: %d frames sampled in the %s state" % [id, state, samples, state])
	if samples < HOLD_MIN_SAMPLES:
		return
	check(float(acc.tip) >= HOLD_CLEARANCE, "%s %s: tip stays %.3f m from the body axis (>= %.2f m)" % [id, state, float(acc.tip), HOLD_CLEARANCE])
	check(float(acc.mid) >= HOLD_CLEARANCE, "%s %s: mid-point stays %.3f m from the body axis (>= %.2f m)" % [id, state, float(acc.mid), HOLD_CLEARANCE])
	check(float(acc.tip_y) >= HOLD_GROUND_MARGIN, "%s %s: tip clears the ground by %.3f m (>= %.2f m)" % [id, state, float(acc.tip_y), HOLD_GROUND_MARGIN])

## AC-2: the aim comes from the hand node's position and the player's forward/side
## axes only — turning the hand or the body must move the hang with the player,
## and the hand's own rotation must not twist the weapon.
func _hold_axes_check(player: CharacterBody3D, visuals: WeaponVisuals) -> void:
	var weapon: Node3D = visuals.weapon
	if weapon == null:
		check(false, "A one-handed weapon is equipped for the axes check")
		return
	var palm := _hand(player, "right")
	var model := player.get_node("Model") as Node3D
	var before: Vector3 = model.global_basis.inverse() * (weapon.global_transform.basis * Vector3.UP).normalized()
	var expected := Vector3(WeaponVisuals.HOLD_OUT, -WeaponVisuals.HOLD_DOWN, -WeaponVisuals.HOLD_FWD).normalized()
	check(before.distance_to(expected) < 0.02, "The hang points down, forward and outward in the player's axes (error %.4f)" % before.distance_to(expected))
	palm.rotation.z += 0.7
	model.rotation.y += PI * 0.5
	await frames(4)
	var after: Vector3 = model.global_basis.inverse() * (weapon.global_transform.basis * Vector3.UP).normalized()
	check(after.distance_to(before) < 0.02, "The hang ignores the hand's rotation and follows the player's axes (drift %.4f)" % after.distance_to(before))
	model.rotation.y -= PI * 0.5
	palm.rotation.z -= 0.7
	await frames(3)
	# The optional per-weapon "hold_rot" data twists the hang around the shaft.
	var had_rot := visuals.design.has("hold_rot")
	var saved_rot: Variant = visuals.design.get("hold_rot", null)
	visuals.design["hold_rot"] = 0.0
	await frames(3)
	var edge_zero: Vector3 = (weapon.global_transform.basis * Vector3(0, 0, 1)).normalized()
	visuals.design["hold_rot"] = 90.0
	await frames(3)
	var edge_quarter: Vector3 = (weapon.global_transform.basis * Vector3(0, 0, 1)).normalized()
	check(absf(edge_zero.dot(edge_quarter)) < 0.05, "hold_rot data turns the hang a quarter turn around the shaft (dot %.3f)" % edge_zero.dot(edge_quarter))
	if had_rot:
		visuals.design["hold_rot"] = saved_rot
	else:
		visuals.design.erase("hold_rot")
	await frames(2)

# ---- story 010: attacks and casts return to the main upright grip -----------

func _main_grip() -> Transform3D:
	var grip := WeaponVisuals._grip_transform(false)
	return Transform3D(grip.basis.scaled(Vector3.ONE * WeaponVisuals.HELD_SCALE), grip.origin)

func _grip_distance(a: Transform3D, b: Transform3D) -> float:
	var basis_diff := maxf((a.basis.x - b.basis.x).length(), maxf((a.basis.y - b.basis.y).length(), (a.basis.z - b.basis.z).length()))
	return maxf(a.origin.distance_to(b.origin), basis_diff)

func _grip_return_checks(player: CharacterBody3D, visuals: WeaponVisuals, combat: Node, dummy: Node3D) -> void:
	combat.call("_release_hitstop")
	combat.pending = ""
	combat.active_kind = ""
	combat.recovery = 0.0
	combat.combo_step = 0
	combat.combo_weapon = ""
	player.set_physics_process(true)
	var main_grip := _main_grip()
	check(not ("attack" in WeaponVisuals.HOLD_STATES) and not ("cast" in WeaponVisuals.HOLD_STATES), "Attack and cast are not idle/walk/run hold states")
	var cases: Array[Array] = [["light", "attack"], ["heavy", "attack"], ["cast", "cast"]]
	for raw in cases:
		await _grip_return_one(player, visuals, combat, dummy, str(raw[0]), str(raw[1]), main_grip)

func _grip_return_one(player: CharacterBody3D, visuals: WeaponVisuals, combat: Node, dummy: Node3D, action: String, want_state: String, main_grip: Transform3D) -> void:
	combat.call("_release_hitstop")
	combat.pending = ""
	combat.active_kind = ""
	combat.recovery = 0.0
	player.set_physics_process(true)
	player.velocity = Vector3.ZERO
	Input.action_release("move_forward")
	# Out of reach: hit-stop pauses the player and would skew the state clock.
	dummy.global_position = player.global_position + Vector3(0, 0.1, -40)
	for i in 120:
		await frames(1)
		if str(player.get("state")) == "idle" and visuals.hold_active and visuals.hold_blend >= 0.999:
			break
	check(visuals.weapon != null and str(player.get("state")) == "idle" and visuals.hold_active and visuals.hold_blend >= 0.999, "%s: settles in the idle hang before the action" % action)
	if visuals.weapon == null:
		return
	var hang := visuals.weapon.transform
	var tip_local := Vector3(0, float(visuals.design.get("length", 0.5)) - float(visuals.design.get("grip_length", 0.14)) * 0.5, 0)
	check(_grip_distance(hang, main_grip) > 0.2, "%s: idle hang differs from the upright main grip (%.2f)" % [action, _grip_distance(hang, main_grip)])
	var started := false
	var expected_time := 0.0
	if action == "cast":
		var r: Variant = player.call("play_cast", "bolt")
		var release := 0.0
		if r is float or r is int:
			release = float(r)
		started = release > 0.0 and str(player.get("state")) == "cast"
		expected_time = float(player.get("cast_release")) + MoveKit.CAST_RECOVER
		check(started and is_equal_approx(release, MoveKit.cast_time("bolt")), "cast starts with the authored release time (%.2f s)" % release)
	else:
		started = bool(combat.call("begin_attack", action))
		expected_time = float(player.get("attack_contact")) + ATTACK_RECOVER
		check(started and str(player.get("state")) == "attack", "%s attack starts" % action)
	if not started:
		return
	var first_transform := Transform3D.IDENTITY
	var have_first := false
	var hold_off_first := false
	var settled_ticks := -1
	var state_entry_tick := -1
	var state_exit_tick := -1
	var stayed_main := true
	var trail_on_blade := true
	var saw_trail := false
	var scale_ok := true
	var trail: Trail3D = visuals.trail
	for i in 150:
		await frames(1)
		var tick := int(Engine.get_physics_frames())
		var st := str(player.get("state"))
		if st != want_state:
			if state_entry_tick >= 0:
				state_exit_tick = tick
				break
			continue
		if state_entry_tick < 0:
			state_entry_tick = tick
		var xf: Transform3D = visuals.weapon.transform
		if not have_first:
			have_first = true
			first_transform = xf
			hold_off_first = not visuals.hold_active
		if settled_ticks < 0:
			if _grip_distance(xf, main_grip) <= MAIN_GRIP_EPS:
				settled_ticks = tick - state_entry_tick + 1
		elif _grip_distance(xf, main_grip) > MAIN_GRIP_EPS:
			stayed_main = false
		if not visuals.weapon.scale.is_equal_approx(Vector3.ONE * WeaponVisuals.HELD_SCALE):
			scale_ok = false
		if trail == null or trail.get_parent() != visuals.weapon or trail.position.distance_to(tip_local) > 0.002:
			trail_on_blade = false
		elif trail.global_position.distance_to(visuals.weapon.global_transform * tip_local) > 0.002:
			trail_on_blade = false
		if trail != null and trail.emitting:
			saw_trail = true
	var start_near_hang := have_first and _grip_distance(first_transform, hang) < _grip_distance(first_transform, main_grip)
	check(have_first and start_near_hang and hold_off_first, "%s: leaves the hang and blends toward the main grip (to_hang %.3f < to_main %.3f, hold off=%s)" % [action, _grip_distance(first_transform, hang), _grip_distance(first_transform, main_grip), str(hold_off_first)])
	var ticks_per_second := float(Engine.physics_ticks_per_second)
	var settle_seconds := settled_ticks / ticks_per_second if settled_ticks > 0 else -1.0
	check(settled_ticks > 0 and settle_seconds >= HOLD_RETURN_MIN and settle_seconds <= HOLD_RETURN_MAX, "%s: reaches the upright main grip in %.3f s (about 0.08 s)" % [action, settle_seconds])
	check(stayed_main and scale_ok, "%s: stays on WeaponVisuals._grip_transform(false) at HELD_SCALE through the whole %s" % [action, want_state])
	check(trail_on_blade and (action == "cast" or saw_trail), "%s: swing trail sits on the blade while %s (saw trail=%s)" % [action, want_state, saw_trail])
	var state_seconds := (state_exit_tick - state_entry_tick) / ticks_per_second if state_entry_tick >= 0 and state_exit_tick >= 0 else -1.0
	check(absf(state_seconds - expected_time) <= STATE_TIME_SLACK, "%s: %s state lasts %.3f s as before 008 (expected %.3f s)" % [action, want_state, state_seconds, expected_time])
	# AC-2: back in idle it blends to the hang again.
	var back := false
	for i in GRIP_RETURN_HOLD_FRAMES:
		await frames(1)
		if str(player.get("state")) in WeaponVisuals.HOLD_STATES and visuals.hold_active and visuals.hold_blend >= 0.999:
			back = true
			break
	var model := player.get_node("Model") as Node3D
	var axis := model.global_basis.inverse() * (visuals.weapon.global_transform.basis * Vector3.UP).normalized()
	var expected_hang := Vector3(WeaponVisuals.HOLD_OUT, -WeaponVisuals.HOLD_DOWN, -WeaponVisuals.HOLD_FWD).normalized()
	check(back and axis.distance_to(expected_hang) < 0.02, "%s: back in idle the weapon blends to the hang again (error %.3f)" % [action, axis.distance_to(expected_hang)])
