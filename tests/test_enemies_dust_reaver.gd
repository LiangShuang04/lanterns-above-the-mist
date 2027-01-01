extends SceneTree
## Story 003: dust_reaver gets its own techniques.
## Run: godot --headless --path . --script res://tests/test_enemies_dust_reaver.gd
## Shots: godot --path . --script res://tests/test_enemies_dust_reaver.gd -- shots <out_dir>

var failures := 0
const ATTACK_NAMES := ["scree_step", "ridgehook_reap", "grit_veil"]
const EXPECTED_SHAPES := ["line", "arc", "ring"]
const EXPECTED_GROUND := {"scree_step": ["lane", "ScreeLaneFill"], "ridgehook_reap": ["arc", "RidgeArcFill"], "grit_veil": ["circle", "GritVeilFill"]}
const OLD_DAMAGES := [18.0, 15.0]
const OLD_CYCLES := [1.7, 2.8]
const OLD_COOLDOWN := 2.0
const TOLERANCE := 0.15

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120).timeout.connect(func():
		push_error("Dust reaver tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func _run() -> void:
	if Game.state():
		Game.state().set_physics_process(false)
	if Game.vitals():
		Game.vitals().reset()
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and str(args[0]).trim_prefix("--") == "shots":
		await _shots(args[1] if args.size() > 1 else "/private/tmp/dust_reaver_shots")
		quit(0)
		return
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(4)
	var player := main.get_node("Player") as CharacterBody3D
	var terrain := main.get_node("Terrain") as Terrain3D
	var nav := main.get_node("Enemies/Navigation") as EnemyNavigation
	player.set_physics_process(false)
	for enemy in get_nodes_in_group("enemy"):
		enemy.set_physics_process(false)
	var def := type_def("dust_reaver")
	check_definition(def)
	await check_attacks(main, player, nav, def, terrain)
	await check_fx(main, player, nav, def)
	await check_performance(main, player, nav, def)
	main.queue_free()
	await frames(2)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func type_def(id: String) -> Dictionary:
	var path := "res://data/enemy_types/%s.json" % id
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}

func type_def_all(id: String) -> Dictionary:
	for entry in Spawner.definitions():
		if str((entry as Dictionary).get("id", "")) == id:
			return (entry as Dictionary).duplicate(true)
	return {}

func spawn_actor(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, entry: Dictionary, uid: String) -> WastelandEnemy:
	var script := Spawner.enemy_script(str(entry.get("id", "")))
	var actor := script.new() as WastelandEnemy
	actor.configure(entry.duplicate(true), uid, player, nav)
	main.get_node("Enemies").add_child(actor)
	actor.set_physics_process(false)
	actor.can_see_player = true
	actor.sense_clock = 999.0
	actor.last_seen = 0.0
	actor.cooldown = 0.0
	return actor

func terrain_point(main: Node3D, x: float, z: float) -> Vector3:
	var terrain := main.get_node("Terrain") as Terrain3D
	var at := Vector3(x, 0, z)
	at.y = terrain.data.get_height(at) + 0.05
	return at

func tick_actor(actor: WastelandEnemy, nav: EnemyNavigation, dt := 1.0 / 60.0) -> void:
	nav.path_queries = 0
	nav.sight_queries = 0
	actor._physics_process(dt)

func near_old_damage(value: float) -> bool:
	for old in OLD_DAMAGES:
		if absf(value - float(old)) <= float(old) * TOLERANCE + 0.001:
			return true
	return false

func near_old_cycle(value: float) -> bool:
	for old in OLD_CYCLES:
		if absf(value - float(old)) <= float(old) * TOLERANCE + 0.001:
			return true
	return false

func check_definition(def: Dictionary) -> void:
	check(not def.is_empty() and str(def.get("id", "")) == "dust_reaver", "AC-1: data/enemy_types/dust_reaver.json loads with id dust_reaver")
	var defined := type_def_all("dust_reaver")
	check(not defined.is_empty() and defined.get("attacks", []) == def.get("attacks", []) and str(defined.get("death_fx", "")) == "dust_reaver", "AC-1: the spawner uses the updated dust_reaver type definition")
	var attacks: Array = def.get("attacks", [])
	var names: Array[String] = []
	for raw in attacks:
		if raw is Dictionary:
			names.append(str((raw as Dictionary).get("name", "")))
	check(attacks.size() == 3 and names == ATTACK_NAMES, "AC-1: dust_reaver has exactly three attacks named scree_step, ridgehook_reap and grit_veil (%s)" % str(names))
	var abacus := type_def("abacus_adept")
	var borrowed := {}
	for raw in abacus.get("attacks", []):
		if raw is Dictionary:
			borrowed[str((raw as Dictionary).get("name", ""))] = true
	var shapes: Array[String] = []
	var windups: Array[float] = []
	var damage_ok := true
	var cycle_ok := true
	var text_ok := true
	var borrowed_ok := true
	var timing_ok := true
	var detail := ""
	for raw in attacks:
		var a := raw as Dictionary
		var attack_name := str(a.get("name", ""))
		var cfg: Dictionary = preload("res://scripts/enemies/attack_shapes.gd").config("dust_reaver", attack_name, a, str(def.get("body", {}).get("build", "")))
		var shape := str(cfg.get("shape", ""))
		shapes.append(shape)
		var windup := float(a.get("windup", 0.0))
		var active := float(a.get("active", 0.0))
		var recover := float(a.get("recover", 0.0))
		var damage := float(a.get("damage", 0.0))
		var cycle := windup + active + recover
		windups.append(windup)
		damage_ok = damage_ok and near_old_damage(damage)
		cycle_ok = cycle_ok and near_old_cycle(cycle)
		text_ok = text_ok and str(a.get("telegraph", "")).length() >= 40 and str(a.get("counter", "")).length() >= 40
		borrowed_ok = borrowed_ok and not borrowed.has(attack_name)
		timing_ok = timing_ok and windup >= 0.35 and active >= 0.05 and recover >= 0.1
		detail += " %s(%s dmg %.1f cyc %.2f wu %.2f)" % [attack_name, shape, damage, cycle, windup]
	var distinct_shapes := shapes == EXPECTED_SHAPES
	var distinct_windups := windups.size() == 3 and windups[0] != windups[1] and windups[1] != windups[2] and windups[0] != windups[2]
	check(distinct_shapes and distinct_windups and timing_ok, "AC-1: each attack has its own shape and timing%s" % detail)
	var moving_ok: bool = bool(preload("res://scripts/enemies/attack_shapes.gd").config("dust_reaver", "scree_step", attacks[0], "").get("moving", false))
	var arc_ok: bool = is_equal_approx(float(preload("res://scripts/enemies/attack_shapes.gd").config("dust_reaver", "ridgehook_reap", attacks[1], "").get("arc", 0.0)), 110.0)
	var ring_ok: bool = bool(preload("res://scripts/enemies/attack_shapes.gd").config("dust_reaver", "grit_veil", attacks[2], "").get("shape", "") == "ring")
	check(moving_ok and arc_ok and ring_ok, "AC-1: scree_step is a moving dash lane, ridgehook_reap a 110-degree arc, grit_veil a ring burst around the reaver")
	check(damage_ok and cycle_ok and is_equal_approx(float(def.get("attack_cooldown", 0.0)), OLD_COOLDOWN), "AC-1: damage, cycle timing and cooldown stay within 15%% of the old reaver (cooldown %.2f s)" % float(def.get("attack_cooldown", 0.0)))
	check(text_ok and borrowed_ok, "AC-1: every attack has its own telegraph and counter text and none borrows an abacus_adept move")
	var weak: Dictionary = def.get("weak_point", {})
	var exposed := str(weak.get("exposed", ""))
	check(exposed.begins_with("after:") and exposed.substr(6) in ATTACK_NAMES, "AC-1: the weak point opens after one of the new attacks (%s)" % exposed)
	check(str(def.get("death_fx", "")) == "dust_reaver" and str(def.get("death_fx", "")) != "abacus_adept", "AC-3: death_fx is dust_reaver, not the borrowed abacus_adept FX")
	check(is_equal_approx(float(def.get("health", 0.0)), 85.0) and is_equal_approx(float(def.get("damage", 0.0)), 12.0) and is_equal_approx(float(def.get("move_speed", 0.0)), 5.5) and is_equal_approx(float(def.get("attack_range", 0.0)), 2.6), "AC-1: health, base damage, move speed and attack range are unchanged")

func run_attack(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, def: Dictionary, uid: String, attack_name: String, player_at: Vector2, options := {}) -> Dictionary:
	player.set_physics_process(false)
	player.invulnerable = false
	Game.vitals().reset()
	var actor := spawn_actor(main, player, nav, def, uid)
	actor.global_position = terrain_point(main, 0.0, 0.0)
	player.global_position = terrain_point(main, player_at.x, player_at.y)
	if bool(options.get("invulnerable", false)):
		player.invulnerable = true
	var before := Game.vitals().health
	var started := actor.begin_attack(attack_name)
	var windup := actor.windup_duration()
	var active := actor.active_duration()
	var ticks := int(ceil((windup + active + 0.12) * 60.0))
	var moved := false
	var move_to: Variant = options.get("move_to", null)
	var move_at := float(options.get("move_at", 0.5))
	for tick in ticks:
		if not moved and move_to is Vector2 and actor.state == "windup" and actor.state_time >= windup * move_at:
			var target: Vector2 = move_to
			player.global_position = terrain_point(main, target.x, target.y)
			moved = true
		tick_actor(actor, nav)
	var result := {
		"started": started,
		"hit": Game.vitals().health < before,
		"telegraph": actor.active_telegraph != null and is_instance_valid(actor.active_telegraph),
	}
	actor.free()
	player.invulnerable = false
	Game.vitals().reset()
	return result

func check_attacks(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, def: Dictionary, terrain: Terrain3D) -> void:
	player.set_physics_process(false)
	Game.vitals().reset()
	for raw in def.get("attacks", []):
		var a := raw as Dictionary
		var attack_name := str(a.get("name", ""))
		var reach := float(a.get("range", 2.0))
		var dist := clampf(reach * 0.5, 0.8, 3.0)
		var base_uid := "dr_atk_%s" % attack_name
		var hit_r := run_attack(main, player, nav, def, base_uid + "_hit#0", attack_name, Vector2(0, -dist))
		var dodge_r := run_attack(main, player, nav, def, base_uid + "_dodge#0", attack_name, Vector2(0, -dist), {"invulnerable": true})
		var far_r := run_attack(main, player, nav, def, base_uid + "_far#0", attack_name, Vector2(0, -dist), {"move_to": Vector2(8, 8), "move_at": 0.5})
		var side_r := run_attack(main, player, nav, def, base_uid + "_side#0", attack_name, Vector2(0, -dist), side_dodge(attack_name, reach, dist))
		var ok: bool = bool(hit_r.started) and bool(hit_r.hit) and not bool(dodge_r.hit) and not bool(far_r.hit) and not bool(side_r.hit)
		check(ok, "AC-2: %s hits a standing player and misses when dodged by i-frames or by stepping out (hit=%s dodge=%s out=%s side=%s)" % [attack_name, str(hit_r.hit), str(dodge_r.hit), str(far_r.hit), str(side_r.hit)])
		check_telegraph(main, player, nav, def, terrain, attack_name)

func side_dodge(attack_name: String, reach: float, dist: float) -> Dictionary:
	match attack_name:
		"scree_step":
			return {"move_to": Vector2(2.2, -dist), "move_at": 0.4}
		"ridgehook_reap":
			return {"move_to": Vector2(0.0, 1.2), "move_at": 0.4}
		_:
			return {"move_to": Vector2(0.0, -(reach + 1.0)), "move_at": 0.4}

func check_telegraph(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, def: Dictionary, terrain: Terrain3D, attack_name: String) -> void:
	player.set_physics_process(false)
	Game.vitals().reset()
	Game.vitals().health = 100.0
	var actor := spawn_actor(main, player, nav, def, "dr_tele_%s#0" % attack_name)
	actor.global_position = terrain_point(main, 0.0, 0.0)
	player.global_position = terrain_point(main, 0.0, -2.0)
	var started := actor.begin_attack(attack_name)
	var authored := 0.8
	for raw in def.get("attacks", []):
		if raw is Dictionary and str((raw as Dictionary).get("name", "")) == attack_name:
			authored = float((raw as Dictionary).get("windup", 0.8))
	var expected: Array = EXPECTED_GROUND.get(attack_name, ["", ""])
	var root: Node3D = null
	var visible_whole := true
	var above_ground := true
	var shape_ok := false
	var palette_ok := false
	var motion_ok := false
	var ticks := 0
	for tick in 240:
		Game.vitals().health = 100.0
		if actor.state == "windup":
			var tele: Node3D = actor.active_telegraph if actor.active_telegraph is Node3D and is_instance_valid(actor.active_telegraph) else null
			if tele == null or not tele.is_inside_tree() or not tele.visible:
				visible_whole = false
			else:
				root = tele
				if not shape_ok:
					shape_ok = str(tele.get_meta("ground_shape", "")) == str(expected[0]) and tele.find_child(str(expected[1]), true, false) is MeshInstance3D and tele.get_child_count() >= 3
					palette_ok = true
					var fill := tele.find_child(str(expected[1]), true, false) as MeshInstance3D
					var fill_mat: ShaderMaterial = null
					if fill != null:
						fill_mat = fill.material_override as ShaderMaterial
					if fill_mat == null:
						palette_ok = false
					else:
						var c: Color = fill_mat.get_shader_parameter("tint")
						palette_ok = c.r > c.g and c.g > c.b and c.r > 0.6
					motion_ok = check_motion_nodes(tele, attack_name)
					var meshes := tele.find_children("*", "MeshInstance3D", true, false)
					if meshes.size() < 3:
						above_ground = false
					for m in meshes:
						var mi := m as MeshInstance3D
						if mi.mesh == null:
							above_ground = false
							continue
						for si in mi.mesh.get_surface_count():
							var arrays := mi.mesh.surface_get_arrays(si)
							if arrays.is_empty() or arrays[Mesh.ARRAY_VERTEX] == null:
								continue
							var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
							for v in verts:
								var world_v: Vector3 = mi.global_transform * v
								var ground_h := float(terrain.data.get_height(Vector3(world_v.x, 0.0, world_v.z)))
								if world_v.y < ground_h + 0.02:
									above_ground = false
		ticks += 1 if actor.state == "windup" else 0
		tick_actor(actor, nav)
		if actor.state != "windup" and ticks > 0:
			break
	check(started and ticks >= int(ceil(authored * 60.0)) - 2 and visible_whole and shape_ok and above_ground,
		"AC-2: %s shows its %s ground telegraph above the terrain for the whole windup (%d ticks, shape=%s above=%s whole=%s)" % [attack_name, str(expected[0]), ticks, str(shape_ok), str(above_ground), str(visible_whole)])
	check(palette_ok and motion_ok, "AC-3: %s telegraph uses the rust-red palette and its own motion cues (palette=%s motion=%s)" % [attack_name, str(palette_ok), str(motion_ok)])
	if root != null and is_instance_valid(root):
		root.free()
	actor.free()
	Game.vitals().reset()

func check_motion_nodes(tele: Node3D, attack_name: String) -> bool:
	match attack_name:
		"scree_step":
			for i in 3:
				if not (tele.find_child("ScreeChevron%d" % i, true, false) is MeshInstance3D):
					return false
			return tele.find_child("ScreeGrit", true, false) is GPUParticles3D
		"ridgehook_reap":
			return tele.find_child("HookBladeTrail", true, false) is MeshInstance3D
		"grit_veil":
			return tele.find_child("GritVeilDust", true, false) is GPUParticles3D and tele.find_child("GritVeilInner", true, false) is MeshInstance3D
	return false

func check_fx(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, def: Dictionary) -> void:
	player.set_physics_process(false)
	Game.vitals().reset()
	var scripts := main.get_node("Enemies")
	var dr_path := "res://scripts/enemies/vfx/dust_reaver_fx.gd"
	var dr_script := load(dr_path) as Script
	var ab_script := load("res://scripts/enemies/vfx/abacus_adept_fx.gd") as Script
	check(dr_script != null and str(dr_script.get_global_name()) == "DustReaverFx", "AC-3: DustReaverFx is a global class in scripts/enemies/vfx/dust_reaver_fx.gd")
	var actor := spawn_actor(main, player, nav, def, "dr_fx_death#0")
	actor.global_position = terrain_point(main, 6.0, 6.0)
	actor.data.loot = []
	var fx_ok: bool = actor.fx_script != null and actor.fx_script.resource_path == dr_path
	check(fx_ok, "AC-3: the reaver resolves DustReaverFx from death_fx dust_reaver (got %s)" % (actor.fx_script.resource_path if actor.fx_script != null else "null"))
	actor.take_hit(99999.0, Vector3.ZERO, Vector3.ZERO)
	var death := scripts.get_node_or_null("DustReaverDeath") as Node3D
	var dr_light: OmniLight3D = null
	var lights: Array = death.find_children("*", "OmniLight3D", true, false) if death != null else []
	if not lights.is_empty():
		dr_light = lights[0] as OmniLight3D
	var dr_color := dr_light.light_color if dr_light != null else Color.BLACK
	check(death != null and death.name == "DustReaverDeath" and death.find_child("HookTrail", true, false) is MeshInstance3D and dr_color.r > dr_color.b and dr_color.r > 0.6,
		"AC-3: death spawns DustReaverDeath with a hook blade trail and rust-red light (light=%s)" % str(dr_color))
	var trail := death.find_child("HookTrail", true, false) as MeshInstance3D if death != null else null
	var rot_before := trail.rotation.y if trail != null else 0.0
	var scale_before := trail.scale.x if trail != null else 0.0
	await frames(6)
	var moved := trail != null and is_instance_valid(trail) and (not is_equal_approx(trail.rotation.y, rot_before) or not is_equal_approx(trail.scale.x, scale_before))
	check(moved, "AC-3: the hook blade trail twirls and fades out (rotation %.2f -> %.2f)" % [rot_before, trail.rotation.y if trail != null and is_instance_valid(trail) else rot_before])
	var ab_holder := Node3D.new()
	scripts.add_child(ab_holder)
	ab_script.call("death", ab_holder, Transform3D(Basis(), Vector3(10.0, 0.2, 10.0)))
	var ab_death := ab_holder.get_node_or_null("AbacusAdeptDeath") as Node3D
	var ab_lights := ab_death.find_children("*", "OmniLight3D", true, false) if ab_death != null else []
	var ab_color := (ab_lights[0] as OmniLight3D).light_color if not ab_lights.is_empty() else Color.BLACK
	var distinct := ab_death != null and ab_death.name != death.name and ab_color.b > ab_color.r and dr_color.r > dr_color.b and death.find_child("DeathLedger", true, false) == null and ab_death.find_child("HookTrail", true, false) == null
	check(distinct, "AC-3: DustReaverFx is visibly different from the borrowed AbacusAdeptFx colour and motion (light %s vs %s, hook trail only on DustReaver)" % [str(dr_color), str(ab_color)])
	if death != null and is_instance_valid(death):
		death.free()
	ab_holder.free()
	actor.free()
	Game.vitals().reset()
	main.get_node("Enemies/Navigation").path_queries = 0
	nav.path_queries = 0
	nav.sight_queries = 0

func check_performance(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, def: Dictionary) -> void:
	player.set_physics_process(false)
	Game.vitals().reset()
	var actor := spawn_actor(main, player, nav, def, "dr_perf#0")
	actor.global_position = terrain_point(main, 0.0, 0.0)
	player.global_position = terrain_point(main, 0.0, 0.0)
	await frames(2)
	var overhead := measure_enemy_work([actor])
	actor.free()
	check(overhead <= 0.5, "AC-4: dust_reaver adds at most 0.5 ms per frame (%.3f ms)" % overhead)

func measure_enemy_work(enemies: Array) -> float:
	var live: Array = []
	for enemy in enemies:
		if enemy is WastelandEnemy and (enemy as Node).is_inside_tree() and (enemy as Node).process_mode != Node.PROCESS_MODE_DISABLED:
			(enemy as Node).set_physics_process(false)
			live.append(enemy)
	var samples: Array[float] = []
	for run in 9:
		var started := Time.get_ticks_usec()
		for tick in 60:
			for enemy in live:
				var actor := enemy as WastelandEnemy
				actor._physics_process(1.0 / 60.0)
		samples.append(float(Time.get_ticks_usec() - started) / 1000.0 / 60.0)
	samples.sort()
	return samples[samples.size() / 2]

func _shots(out_dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(3)
	var loading := main.get_node_or_null("Loading")
	if loading:
		loading.free()
	for layer in main.find_children("*", "CanvasLayer", true, false):
		layer.visible = false
	var player := main.get_node("Player") as CharacterBody3D
	player.set_physics_process(false)
	var player_model := player.get_node_or_null("Model") as Node3D
	if player_model:
		player_model.visible = false
	var rig := player.get_node_or_null("CameraRig")
	if rig is Node:
		(rig as Node).set_process(false)
	for enemy in get_nodes_in_group("enemy"):
		if enemy is Node3D:
			(enemy as Node3D).visible = false
		enemy.set_physics_process(false)
	var camera := root.get_viewport().get_camera_3d()
	camera.reparent(main, true)
	camera.top_level = true
	var nav := main.get_node("Enemies/Navigation") as EnemyNavigation
	var def := type_def("dust_reaver")
	var center := Vector2(0.0, -3.0)
	Game.vitals().reset()
	var actor := spawn_actor(main, player, nav, def, "dr_shots#0")
	actor.global_position = terrain_point(main, center.x, center.y)
	actor.home = actor.global_position
	player.global_position = terrain_point(main, center.x, center.y + 2.8)
	var place := actor.global_position
	var ground := float((main.get_node("Terrain") as Terrain3D).data.get_height(place))
	camera.global_position = Vector3(place.x + 2.4, ground + 3.1, place.z + 6.4)
	camera.look_at(Vector3(place.x, ground + 0.9, place.z))
	camera.reset_physics_interpolation()
	for raw in def.get("attacks", []):
		var attack_name := str((raw as Dictionary).get("name", ""))
		Game.vitals().reset()
		Game.vitals().health = 100.0
		actor.health = actor.max_health
		actor.cooldown = 0.0
		actor.begin_attack(attack_name)
		var ticks := int(ceil(actor.windup_duration() * 0.6 * 60.0))
		for tick in ticks:
			Game.vitals().health = 100.0
			tick_actor(actor, nav)
		actor.animate(0.016, 0.0)
		await frames(3)
		var img := root.get_viewport().get_texture().get_image()
		var path := out_dir.path_join("dust_reaver_%s.png" % attack_name)
		img.save_png(path)
		print("saved %s (state=%s, telegraph=%s)" % [path, actor.state, str(actor.active_telegraph != null)])
		actor._cancel_attack()
		actor.transition("idle")
		await frames(1)
	print("shots saved to %s" % out_dir)
