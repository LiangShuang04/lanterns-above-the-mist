extends SceneTree
## Story 005: rail_scarecrow gets its own techniques.
## Run: godot --headless --path . --script res://tests/test_enemies_rail_scarecrow.gd
## Shots: godot --path . --script res://tests/test_enemies_rail_scarecrow.gd -- shots <out_dir>

const ATTACK_SHAPES := preload("res://scripts/enemies/attack_shapes.gd")
const DEF_PATH := "res://data/enemy_types/rail_scarecrow.json"
const HERON_PATH := "res://data/enemy_types/heron.json"
const ATTACK_NAMES := ["straw_gale", "stake_drop", "crossbeam_reel"]
const OLD_DAMAGE := {"straw_gale": 16.0, "stake_drop": 12.0, "crossbeam_reel": 6.0}
const EXPECTED_SHAPES := {"straw_gale": "projectile", "stake_drop": "leap", "crossbeam_reel": "arc"}
const EXPECTED_GROUND := {"straw_gale": ["cone", "StrawGaleFill"], "stake_drop": ["circle", "StakeDropCircleFill"], "crossbeam_reel": ["arc", "CrossbeamReelArcFill"]}
const GROUND_PREFIXES := ["StrawGale", "StakeDrop", "CrossbeamReel"]

var failures := 0

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and str(args[0]) == "shots":
		call_deferred("_shots", str(args[1]) if args.size() > 1 else "/tmp/en_scarecrow_shots")
		return
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("Rail Scarecrow tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func read_def(path: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return (parsed as Dictionary).duplicate(true) if parsed is Dictionary else {}

func terrain_point(main: Node3D, x: float, z: float) -> Vector3:
	var terrain := main.get_node("Terrain") as Terrain3D
	var at := Vector3(x, 0, z)
	at.y = terrain.data.get_height(at) + 0.05
	return at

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

func run_attack(main: Node3D, player: CharacterBody3D, nav: EnemyNavigation, def: Dictionary, uid: String, attack_name: String, enemy_at: Vector2, player_at: Vector2, options := {}) -> Dictionary:
	player.set_physics_process(false)
	player.invulnerable = false
	Game.vitals().reset()
	var actor := spawn_actor(main, player, nav, def, uid)
	actor.global_position = terrain_point(main, enemy_at.x, enemy_at.y)
	player.global_position = terrain_point(main, player_at.x, player_at.y)
	if bool(options.get("jump", false)):
		player.global_position.y += 0.5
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
		nav.path_queries = 0
		nav.sight_queries = 0
		actor._physics_process(1.0 / 60.0)
	var result := {
		"started": started,
		"hit": Game.vitals().health < before,
		"telegraph": actor.active_telegraph != null and is_instance_valid(actor.active_telegraph),
		"resolved": actor.attack_resolved,
	}
	actor.free()
	player.invulnerable = false
	Game.vitals().reset()
	return result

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
				(enemy as WastelandEnemy)._physics_process(1.0 / 60.0)
		samples.append(float(Time.get_ticks_usec() - started) / 1000.0 / 60.0)
	samples.sort()
	return samples[samples.size() / 2]

func _run() -> void:
	if Game.state():
		Game.state().set_physics_process(false)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	var player := main.get_node("Player") as CharacterBody3D
	var terrain := main.get_node("Terrain") as Terrain3D
	var container := main.get_node("Enemies")
	var nav := container.get_node("Navigation") as EnemyNavigation
	await frames(4)
	for enemy in get_nodes_in_group("enemy"):
		enemy.set_physics_process(false)
	player.set_physics_process(false)
	var def := read_def(DEF_PATH)
	var heron := read_def(HERON_PATH)

	# --- AC-1: exactly three signature attacks, own shapes/timing/text, balance unchanged ---
	check(str(def.get("id", "")) == "rail_scarecrow" and not heron.is_empty(), "AC-1: data/enemy_types/rail_scarecrow.json loads")
	var attacks: Array = def.get("attacks", [])
	var names: Array[String] = []
	for attack in attacks:
		names.append(str((attack as Dictionary).get("name", "")))
	var heron_texts := {}
	var heron_names := {}
	for attack in heron.get("attacks", []):
		var h := attack as Dictionary
		heron_names[str(h.get("name", ""))] = true
		heron_texts[str(h.get("telegraph", ""))] = true
		heron_texts[str(h.get("counter", ""))] = true
	check(names == ATTACK_NAMES, "AC-1: exactly three attacks named straw_gale, stake_drop, crossbeam_reel (%s)" % str(names))
	var shapes: Array[String] = []
	var timings: Array[String] = []
	var texts: Array[String] = []
	var balance_ok := is_equal_approx(float(def.get("attack_cooldown", 0.0)), 2.4)
	var balance_detail := ""
	for attack in attacks:
		var a := attack as Dictionary
		var attack_name := str(a.get("name", ""))
		var cfg: Dictionary = ATTACK_SHAPES.config("rail_scarecrow", attack_name, a, str(def.body.build))
		shapes.append(str(cfg.get("shape", "")))
		timings.append("%.2f/%.2f/%.2f" % [float(a.get("windup", 0.0)), float(a.get("active", 0.0)), float(a.get("recover", 0.0))])
		var telegraph := str(a.get("telegraph", ""))
		var counter := str(a.get("counter", ""))
		texts.append(telegraph + "|" + counter)
		var old := float(OLD_DAMAGE.get(attack_name, 0.0))
		var dmg := float(a.get("damage", 0.0))
		var within := old > 0.0 and absf(dmg - old) / old <= 0.15
		if not within:
			balance_ok = false
			balance_detail += " %s(dmg %.1f vs %.1f)" % [attack_name, dmg, old]
		if telegraph.length() < 40 or counter.length() < 40 or heron_texts.has(telegraph) or heron_texts.has(counter) or heron_names.has(attack_name):
			balance_ok = false
			balance_detail += " %s(text)" % attack_name
	var shape_ok := shapes.size() == 3 and shapes[0] != shapes[1] and shapes[1] != shapes[2] and shapes[0] != shapes[2]
	var expected_shapes_ok := true
	for i in ATTACK_NAMES.size():
		if shapes[i] != EXPECTED_SHAPES[ATTACK_NAMES[i]]:
			expected_shapes_ok = false
	check(shape_ok and expected_shapes_ok, "AC-1: each attack has its own shape (%s)" % str(shapes))
	check(timings.size() == 3 and timings[0] != timings[1] and timings[1] != timings[2] and timings[0] != timings[2], "AC-1: each attack has its own timing (%s)" % str(timings))
	var texts_distinct := texts.size() == 3 and texts[0] != texts[1] and texts[1] != texts[2] and texts[0] != texts[2]
	check(texts_distinct, "AC-1: each attack has its own telegraph and counter text (not the borrowed heron's)")
	check(balance_ok, "AC-1: damage within 15%% of the borrowed moves and cooldown unchanged (2.4 s)%s" % balance_detail)
	check(str(def.get("death_fx", "")) == "rail_scarecrow" and str((def.get("weak_point", {}) as Dictionary).get("exposed", "")) == "after:straw_gale", "AC-1: death_fx is rail_scarecrow and the weak point opens after straw_gale")

	# --- AC-2: ground telegraph whole windup, dodgeable, hits a standing player ---
	var attack_moves := {
		"straw_gale": {"stand": Vector2(0, -4.0), "move": Vector2(4.5, -4.0), "move_at": 0.5},
		"stake_drop": {"stand": Vector2(0, -3.0), "move": Vector2(4.5, -3.0), "move_at": 0.5},
		"crossbeam_reel": {"stand": Vector2(0, -2.5), "move": Vector2(5.0, -2.5), "move_at": 0.5},
	}
	for attack_name in ATTACK_NAMES:
		var move: Dictionary = attack_moves[attack_name]
		var hit_r := run_attack(main, player, nav, def, "rs_atk_%s_hit#0" % attack_name, attack_name, Vector2(0, 0), move.stand)
		var move_r := run_attack(main, player, nav, def, "rs_atk_%s_move#0" % attack_name, attack_name, Vector2(0, 0), move.stand, {"move_to": move.move, "move_at": move.move_at})
		var dodge_r := run_attack(main, player, nav, def, "rs_atk_%s_dodge#0" % attack_name, attack_name, Vector2(0, 0), move.stand, {"invulnerable": true})
		check(bool(hit_r.started) and bool(hit_r.hit) and bool(hit_r.telegraph), "AC-2: %s hits a standing player and telegraphs" % attack_name)
		check(not bool(move_r.hit) and not bool(dodge_r.hit), "AC-2: %s is dodged by moving out or by i-frames" % attack_name)

		# Ground telegraph: shape, above terrain, visible for the whole windup.
		var actor := spawn_actor(main, player, nav, def, "rs_tele_%s#0" % attack_name)
		actor.global_position = terrain_point(main, 0, 0)
		player.global_position = terrain_point(main, move.stand.x, move.stand.y)
		Game.vitals().reset()
		actor.begin_attack(attack_name)
		var expected: Array = EXPECTED_GROUND[attack_name]
		var visible_whole := true
		var above_ground := true
		var tele_ok := false
		var ground_meshes := 0
		var windup_ticks := 0
		var shape_meta := ""
		for tick in 240:
			if actor.state == "windup":
				windup_ticks += 1
				var tele: Node3D = actor.active_telegraph if actor.active_telegraph is Node3D and is_instance_valid(actor.active_telegraph) else null
				if tele == null or not tele.is_inside_tree() or not tele.visible:
					visible_whole = false
				else:
					if not tele_ok:
						shape_meta = str(tele.get_meta("ground_shape", ""))
						var fill := tele.find_child(str(expected[1]), true, false)
						tele_ok = shape_meta == str(expected[0]) and fill is MeshInstance3D
						for child in tele.get_children():
							var mi := child as MeshInstance3D
							if mi == null:
								continue
							var prefixed := false
							for prefix in GROUND_PREFIXES:
								if str(mi.name).begins_with(prefix):
									prefixed = true
									break
							if not prefixed:
								continue
							ground_meshes += 1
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
			nav.path_queries = 0
			nav.sight_queries = 0
			actor._physics_process(1.0 / 60.0)
			if actor.state != "windup" and windup_ticks > 0:
				break
		check(windup_ticks >= 20 and visible_whole and tele_ok and ground_meshes >= 3, "AC-2: %s shows its %s ground telegraph for the whole windup (%d ticks, shape=%s, meshes=%d, whole=%s)" % [attack_name, str(expected[0]), windup_ticks, shape_meta, ground_meshes, str(visible_whole)])
		check(above_ground, "AC-2: %s ground telegraph sits above uneven terrain" % attack_name)
		if actor.active_telegraph != null and is_instance_valid(actor.active_telegraph):
			actor.active_telegraph.free()
		actor.free()
		Game.vitals().reset()
	player.global_position = terrain_point(main, 0, 0)

	# --- AC-3: own FX class, distinct colour and motion from the borrowed one ---
	var fx_actor := spawn_actor(main, player, nav, def, "rs_fx#0")
	fx_actor.global_position = terrain_point(main, 2, 2)
	var fx_path := str(fx_actor.fx_script.resource_path) if fx_actor.fx_script != null else ""
	var heron_fx_script := load("res://scripts/enemies/vfx/heron_fx.gd") as Script
	var heron_fx_path := str(heron_fx_script.resource_path) if heron_fx_script != null else ""
	check(fx_path.ends_with("rail_scarecrow_fx.gd") and fx_path != heron_fx_path, "AC-3: rail_scarecrow resolves its own RailScarecrowFx (%s)" % fx_path)
	fx_actor.begin_attack("straw_gale")
	nav.path_queries = 0
	nav.sight_queries = 0
	player.global_position = terrain_point(main, 2, -2)
	fx_actor._physics_process(1.0 / 60.0)
	check(fx_actor.weak_point_exposed and fx_actor.last_weak_glow_exposed, "AC-3: weak point glow opens during straw_gale")
	var spark_before := fx_actor.health
	fx_actor.take_hit(1.0, Vector3.ZERO, Vector3.ZERO, fx_actor.global_position)
	check(fx_actor.health < spark_before and fx_actor.last_hit_spark != null and is_instance_valid(fx_actor.last_hit_spark) and str(fx_actor.last_hit_spark.name) == "RailScarecrowHitSpark", "AC-3: hit_spark uses RailScarecrowFx")
	if fx_actor.last_hit_spark != null and is_instance_valid(fx_actor.last_hit_spark):
		fx_actor.last_hit_spark.free()
	fx_actor.data.loot = []
	fx_actor.health = 5.0
	fx_actor.take_hit(99999.0, Vector3.ZERO)
	var death_node := main.get_node("Enemies").get_node_or_null("RailScarecrowDeath")
	var heron_death := main.get_node("Enemies").get_node_or_null("HeronDeath")
	check(death_node != null and heron_death == null, "AC-3: death spawns RailScarecrowDeath, not the borrowed HeronDeath")
	var plank_shards := 0
	var plank_particles := 0
	if death_node != null:
		for child in death_node.get_children():
			if child is MeshInstance3D and str((child as MeshInstance3D).name).begins_with("RailScarecrowDebris") and (child as MeshInstance3D).mesh is ArrayMesh:
				plank_shards += 1
			if child is GPUParticles3D and (child as GPUParticles3D).draw_pass_1 is QuadMesh:
				plank_particles += 1
	check(plank_shards >= 8 and plank_particles >= 2, "AC-3: death drops chipped wood debris and straw/plank sprites (%d shards, %d sprite emitters)" % [plank_shards, plank_particles])
	var warm_ok: bool = RailScarecrowFx.STRAW != HeronFx.GOLD and RailScarecrowFx.WOOD != HeronFx.INK and RailScarecrowFx.AMBER != HeronFx.CRIMSON_MOTE and RailScarecrowFx.WOOD.r > RailScarecrowFx.WOOD.g and RailScarecrowFx.WOOD.g > RailScarecrowFx.WOOD.b and RailScarecrowFx.STRAW.g > RailScarecrowFx.STRAW.b
	check(warm_ok, "AC-3: RailScarecrowFx palette is dry straw / weathered wood / amber, distinct from the heron's crimson-gold")
	if death_node != null and is_instance_valid(death_node):
		death_node.free()
	if fx_actor.active_telegraph != null and is_instance_valid(fx_actor.active_telegraph):
		fx_actor.active_telegraph.free()
	fx_actor.free()
	Game.vitals().reset()

	# --- AC-4: +0.5 ms per frame at most ---
	var perf_actor := spawn_actor(main, player, nav, def, "rs_perf#0")
	perf_actor.global_position = terrain_point(main, 0, 0)
	player.global_position = terrain_point(main, 0, -5)
	perf_actor.can_see_player = true
	perf_actor.sense_clock = 999.0
	perf_actor.last_seen = 0.0
	perf_actor.cooldown = 0.0
	perf_actor.transition("chase")
	await frames(2)
	var baseline := measure_enemy_work([])
	var active_ms := measure_enemy_work([perf_actor])
	var overhead := active_ms - baseline
	perf_actor.free()
	player.global_position = terrain_point(main, 0, 0)
	Game.vitals().reset()
	check(overhead <= 0.5, "AC-4: rail_scarecrow adds at most 0.5 ms per frame (%.3f ms, baseline %.3f ms)" % [overhead, baseline])
	await frames(1)

	main.queue_free()
	await frames(2)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

# --- AC-5: shots ---

func _shots(out_dir: String) -> void:
	var dir := ProjectSettings.globalize_path(out_dir)
	DirAccess.make_dir_recursive_absolute(dir)
	root.size = Vector2i(1280, 720)
	if Game.state():
		Game.state().set_physics_process(false)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(20)
	var loading := main.get_node_or_null("Loading")
	if loading:
		loading.free()
	for layer in main.find_children("*", "CanvasLayer", true, false):
		layer.visible = false
	for enemy in get_nodes_in_group("enemy"):
		enemy.visible = false
		enemy.set_physics_process(false)
	var player := main.get_node("Player") as CharacterBody3D
	player.set_physics_process(false)
	player.invulnerable = true
	var rig := player.get_node_or_null("CameraRig")
	if rig:
		rig.set_process(false)
	var camera := root.get_viewport().get_camera_3d()
	camera.reparent(main, true)
	camera.top_level = true
	var nav := main.get_node("Enemies/Navigation") as EnemyNavigation
	var def := read_def(DEF_PATH)
	var plan := [
		["straw_gale", Vector2(0, -4.0), Vector2(0, 0)],
		["stake_drop", Vector2(0, -3.0), Vector2(0, 0)],
		["crossbeam_reel", Vector2(0, -2.5), Vector2(0, 0)],
	]
	for entry in plan:
		var attack_name := str(entry[0])
		var player_at: Vector2 = entry[1]
		var actor := spawn_actor(main, player, nav, def, "rs_shot_%s#0" % attack_name)
		actor.global_position = terrain_point(main, 0, 0)
		player.global_position = terrain_point(main, player_at.x, player_at.y)
		actor.model.rotation.y = 0.0
		Game.vitals().reset()
		var started := actor.begin_attack(attack_name)
		var windup := actor.windup_duration()
		actor.set_physics_process(true)
		var reached := false
		for i in 240:
			await frames(1)
			if actor.state == "windup" and actor.state_time >= windup * 0.55:
				reached = true
				break
		var eye := actor.global_position + Vector3(3.4, 2.7, 2.2)
		var look := actor.global_position + Vector3(0.0, 0.7, 0.0) + (player.global_position - actor.global_position) * 0.45
		camera.global_position = eye
		camera.look_at(look)
		camera.reset_physics_interpolation()
		for k in 3:
			await process_frame
		var path := dir.path_join("rail_scarecrow_%s.png" % attack_name)
		root.get_viewport().get_texture().get_image().save_png(path)
		var tele := actor.active_telegraph if actor.active_telegraph is Node3D and is_instance_valid(actor.active_telegraph) else null
		print("SHOT %s -> %s (started=%s, mid_windup=%s, telegraph=%s)" % [attack_name, path, str(started), str(reached), str(tele != null)])
		if tele != null:
			tele.free()
		actor.free()
		await frames(2)
	print("shots saved to %s" % dir)
	quit(0)