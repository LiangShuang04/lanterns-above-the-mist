extends SceneTree
## Story 006: scrap_sentinel gets its own techniques.
## Run: godot --headless --path . --script res://tests/test_enemies_scrap_sentinel.gd
## Shots: godot --path . --script res://tests/test_enemies_scrap_sentinel.gd -- shots <out_dir>

const ATTACK_SHAPES := preload("res://scripts/enemies/attack_shapes.gd")
const DEF_PATH := "res://data/enemy_types/scrap_sentinel.json"
const CAIRNBACK_PATH := "res://data/enemy_types/cairnback_mimic.json"
const ATTACK_NAMES := ["column_topple", "plinth_stamp", "lintel_sweep"]
const OLD_DAMAGE := {"column_topple": 22.0, "plinth_stamp": 18.0, "lintel_sweep": 10.0}
const EXPECTED_SHAPES := {"column_topple": "line", "plinth_stamp": "ring", "lintel_sweep": "arc"}
const EXPECTED_GROUND := {
	"column_topple": ["lane", "ColumnToppleFill", "ToppleSlab"],
	"plinth_stamp": ["ring", "PlinthStampFill", "PlinthPillar"],
	"lintel_sweep": ["arc", "LintelSweepFill", "LintelBlade"],
}

var failures := 0

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and (str(args[0]) == "shots" or str(args[0]) == "--shots"):
		call_deferred("_shots", str(args[1]) if args.size() > 1 else ".godot/shots")
		return
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("Scrap Sentinel tests timed out")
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
	var cairnback := read_def(CAIRNBACK_PATH)

	# --- AC-1: exactly three signature attacks, own shapes/timing/text, balance unchanged ---
	check(str(def.get("id", "")) == "scrap_sentinel" and not cairnback.is_empty(), "AC-1: data/enemy_types/scrap_sentinel.json loads")
	var attacks: Array = def.get("attacks", [])
	var names: Array[String] = []
	for attack in attacks:
		names.append(str((attack as Dictionary).get("name", "")))
	var borrowed_names := {}
	var borrowed_texts := {}
	for attack in cairnback.get("attacks", []):
		var a := attack as Dictionary
		borrowed_names[str(a.get("name", ""))] = true
		borrowed_texts[str(a.get("telegraph", ""))] = true
		borrowed_texts[str(a.get("counter", ""))] = true
	check(names == ATTACK_NAMES, "AC-1: exactly three attacks named column_topple, plinth_stamp, lintel_sweep (%s)" % str(names))
	var shapes: Array[String] = []
	var timings: Array[String] = []
	var texts: Array[String] = []
	var balance_ok := is_equal_approx(float(def.get("attack_cooldown", 0.0)), 1.8)
	var balance_detail := ""
	for attack in attacks:
		var a := attack as Dictionary
		var attack_name := str(a.get("name", ""))
		var cfg: Dictionary = ATTACK_SHAPES.config("scrap_sentinel", attack_name, a, str(def.body.build))
		var shape := str(cfg.get("shape", ""))
		shapes.append(shape)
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
		if telegraph.length() < 40 or counter.length() < 40 or borrowed_names.has(attack_name) or borrowed_texts.has(telegraph) or borrowed_texts.has(counter):
			balance_ok = false
			balance_detail += " %s(text/borrow)" % attack_name
		if float(a.get("windup", 0.0)) < 0.35:
			balance_ok = false
			balance_detail += " %s(short windup)" % attack_name
		if shape != str(EXPECTED_SHAPES.get(attack_name, "")):
			balance_ok = false
			balance_detail += " %s(shape %s from data)" % [attack_name, shape]
	var shape_ok := shapes.size() == 3 and shapes[0] != shapes[1] and shapes[1] != shapes[2] and shapes[0] != shapes[2]
	check(shape_ok, "AC-1: each attack has its own shape (%s)" % str(shapes))
	check(timings.size() == 3 and timings[0] != timings[1] and timings[1] != timings[2] and timings[0] != timings[2], "AC-1: each attack has its own timing (%s)" % str(timings))
	var texts_distinct := texts.size() == 3 and texts[0] != texts[1] and texts[1] != texts[2] and texts[0] != texts[2]
	check(texts_distinct, "AC-1: each attack has its own telegraph and counter text")
	check(balance_ok, "AC-1: damage within 15%% of the old moves, cooldown unchanged (1.8 s), own shapes/text%s" % balance_detail)
	check(str(def.get("death_fx", "")) == "scrap_sentinel", "AC-1: death_fx is scrap_sentinel")

	# --- AC-2: ground telegraph whole windup, dodgeable, hits a standing player ---
	var attack_moves := {
		"column_topple": {"stand": Vector2(0, -3.0), "move": Vector2(4.0, -3.0), "move_at": 0.5},
		"plinth_stamp": {"stand": Vector2(0, -1.4), "move": Vector2(0, -4.8), "move_at": 0.4},
		"lintel_sweep": {"stand": Vector2(0, -1.8), "move": Vector2(4.5, -1.8), "move_at": 0.5},
	}
	for attack_name in ATTACK_NAMES:
		var move: Dictionary = attack_moves[attack_name]
		var hit_r := run_attack(main, player, nav, def, "ss_atk_%s_hit#0" % attack_name, attack_name, Vector2(0, 0), move.stand)
		var move_r := run_attack(main, player, nav, def, "ss_atk_%s_move#0" % attack_name, attack_name, Vector2(0, 0), move.stand, {"move_to": move.move, "move_at": move.move_at})
		var dodge_r := run_attack(main, player, nav, def, "ss_atk_%s_dodge#0" % attack_name, attack_name, Vector2(0, 0), move.stand, {"invulnerable": true})
		check(bool(hit_r.started) and bool(hit_r.hit) and bool(hit_r.telegraph), "AC-2: %s hits a standing player and telegraphs" % attack_name)
		check(not bool(move_r.hit) and not bool(dodge_r.hit), "AC-2: %s is dodged by moving out or by i-frames" % attack_name)

		# Ground telegraph: shape, above terrain, visible for the whole windup, with motion.
		var actor := spawn_actor(main, player, nav, def, "ss_tele_%s#0" % attack_name)
		actor.global_position = terrain_point(main, 0, 0)
		player.global_position = terrain_point(main, move.stand.x, move.stand.y)
		Game.vitals().reset()
		actor.begin_attack(attack_name)
		var expected: Array = EXPECTED_GROUND[attack_name]
		var prefix := str(expected[1]).replace("Fill", "")
		var visible_whole := true
		var above_ground := true
		var tele_ok := false
		var motion_ok := false
		var stone_ok := true
		var seams_ok := true
		var placement_ok := true
		var placement_detail := ""
		var dust_ok := false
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
						var motion_node := tele.find_child(str(expected[2]), true, false) as MeshInstance3D
						motion_ok = motion_node != null
						if motion_node != null:
							var motion_mat := motion_node.material_override as BaseMaterial3D
							stone_ok = motion_node.mesh is ArrayMesh and motion_mat != null and motion_mat.albedo_texture != null and not motion_mat.emission_enabled
							seams_ok = motion_node.find_children("JadeSeam*", "MeshInstance3D", false, false).size() >= 1
							if attack_name == "column_topple":
								var pivot := tele.find_child("TopplePivot", true, false) as Node3D
								placement_ok = pivot != null and absf(pivot.global_position.y - actor.global_position.y) <= 0.5
								placement_detail = "pivot_y=%.2f" % (pivot.global_position.y - actor.global_position.y if pivot != null else 99.0)
							elif attack_name == "plinth_stamp":
								placement_ok = motion_node.global_position.y - actor.global_position.y <= 2.1
								placement_detail = "pillar_h=%.2f" % (motion_node.global_position.y - actor.global_position.y)
							elif attack_name == "lintel_sweep":
								var pivot := tele.find_child("LintelPivot", true, false) as Node3D
								var bounds := motion_node.mesh.get_aabb().size
								var blade_len := maxf(bounds.x, maxf(bounds.y, bounds.z))
								var hand_dist := pivot.global_position.distance_to(actor.global_position) if pivot != null else 99.0
								placement_ok = pivot != null and blade_len < 3.4 - 0.5 and hand_dist <= 1.6
								placement_detail = "blade_len=%.2f hand_dist=%.2f" % [blade_len, hand_dist]
						for child in tele.get_children():
							var particle := child as GPUParticles3D
							if particle != null and str(particle.name).begins_with("SentinelDust"):
								dust_ok = true
						for child in tele.get_children():
							var mi := child as MeshInstance3D
							if mi == null or not str(mi.name).begins_with(prefix):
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
		check(motion_ok and dust_ok, "AC-2: %s telegraph animates a stone piece (%s) and heavy dust" % [attack_name, str(expected[2])])
		check(stone_ok and seams_ok, "AC-2: %s moving piece is shaded, textured weathered stone (not emissive white box) with thin jade seams" % attack_name)
		check(placement_ok, "AC-2: %s moving piece is placed correctly (%s)" % [attack_name, placement_detail])
		if actor.active_telegraph != null and is_instance_valid(actor.active_telegraph):
			actor.active_telegraph.free()
		actor.free()
		Game.vitals().reset()
	player.global_position = terrain_point(main, 0, 0)

	# --- AC-4 (025): answers a distant caster: column_topple reaches 8 m and lunges closer ---
	var far_actor := spawn_actor(main, player, nav, def, "ss_far_caster#0")
	Game.vitals().reset()
	player.global_position = terrain_point(main, 0, -7.5)
	far_actor.global_position = terrain_point(main, 0, 0)
	far_actor.set_physics_process(false)
	player.set_physics_process(false)
	player.invulnerable = false
	var far_before := Game.vitals().health
	var far_start := far_actor.global_position
	var caster_start := player.global_position
	far_actor.begin_attack("column_topple")
	var far_windup := far_actor.windup_duration()
	var far_active := far_actor.active_duration()
	for tick in int(ceil((far_windup + far_active + 0.15) * 60.0)):
		nav.path_queries = 0
		nav.sight_queries = 0
		far_actor._physics_process(1.0 / 60.0)
	var far_hit := Game.vitals().health < far_before
	var far_move := far_actor.global_position - far_start
	var far_dir := (caster_start - far_start)
	far_dir.y = 0.0
	far_dir = far_dir.normalized()
	var toward := far_move.normalized().dot(far_dir) if far_move.length() > 0.1 else 0.0
	check(far_hit and far_move.length() > 1.0 and toward > 0.5, "AC-4: column_topple reaches a caster at 7.5 m and lunges toward them (hit=%s, moved %.2f m, toward=%.2f)" % [str(far_hit), far_move.length(), toward])
	if far_actor.active_telegraph != null and is_instance_valid(far_actor.active_telegraph):
		far_actor.active_telegraph.free()
	far_actor.free()
	Game.vitals().reset()
	player.global_position = terrain_point(main, 0, 0)

	# --- AC-3: own FX class, distinct colour and motion from the borrowed one ---
	var fx_actor := spawn_actor(main, player, nav, def, "ss_fx#0")
	fx_actor.global_position = terrain_point(main, 2, 2)
	var fx_path := str(fx_actor.fx_script.resource_path) if fx_actor.fx_script != null else ""
	var cairn_fx_script := load("res://scripts/enemies/vfx/cairnback_mimic_fx.gd") as Script
	var cairn_fx_path := str(cairn_fx_script.resource_path) if cairn_fx_script != null else ""
	check(fx_path.ends_with("scrap_sentinel_fx.gd") and fx_path != cairn_fx_path, "AC-3: scrap_sentinel resolves its own ScrapSentinelFx (%s)" % fx_path)
	player.global_position = terrain_point(main, 2, -2)
	fx_actor.begin_attack("plinth_stamp")
	nav.path_queries = 0
	nav.sight_queries = 0
	fx_actor._physics_process(1.0 / 60.0)
	check(fx_actor.weak_point_exposed and fx_actor.last_weak_glow_exposed, "AC-3: weak point glow is active from the start")
	var weak := fx_actor.model.find_child("weak_point", true, false) as Node3D
	var glow := weak.find_child("WeakPointGlow", true, false) as OmniLight3D if weak else null
	check(glow != null and glow.light_color == ScrapSentinelFx.JADE, "AC-3: weak point glow uses jade light")
	var spark_before := fx_actor.health
	fx_actor.take_hit(1.0, Vector3.ZERO, Vector3.ZERO, fx_actor.global_position)
	check(fx_actor.health < spark_before and fx_actor.last_hit_spark != null and is_instance_valid(fx_actor.last_hit_spark) and str(fx_actor.last_hit_spark.name) == "ScrapSentinelHitSpark", "AC-3: hit_spark uses ScrapSentinelFx")
	if fx_actor.last_hit_spark != null and is_instance_valid(fx_actor.last_hit_spark):
		fx_actor.last_hit_spark.free()
	fx_actor.data.loot = []
	fx_actor.health = 5.0
	fx_actor.take_hit(99999.0, Vector3.ZERO)
	var death_node := main.get_node("Enemies").get_node_or_null("ScrapSentinelDeath")
	var cairn_death := main.get_node("Enemies").get_node_or_null("CairnbackDeath")
	check(death_node != null and cairn_death == null, "AC-3: death spawns ScrapSentinelDeath, not the borrowed CairnbackDeath")
	var pale_slabs := 0
	var jade_cracks := 0
	var dust_puffs := 0
	if death_node != null:
		for child in death_node.get_children():
			if child is MeshInstance3D:
				var mi := child as MeshInstance3D
				if str(mi.name).begins_with("PaleSlab") and mi.mesh is ArrayMesh:
					pale_slabs += 1
				elif str(mi.name).begins_with("JadeCrack") and mi.mesh is ArrayMesh:
					jade_cracks += 1
			if child is GPUParticles3D and (child as GPUParticles3D).draw_pass_1 is SphereMesh:
				dust_puffs += 1
	check(pale_slabs >= 8 and jade_cracks >= 6 and dust_puffs >= 2, "AC-3: death drops chipped pale slabs, races jade cracks and billows heavy dust (%d slabs, %d cracks, %d dust emitters)" % [pale_slabs, jade_cracks, dust_puffs])
	var palette_ok: bool = ScrapSentinelFx.PALE != CairnbackMimicFx.STONE and ScrapSentinelFx.JADE != CairnbackMimicFx.JADE and ScrapSentinelFx.PALE.r > 0.7 and ScrapSentinelFx.PALE.g > 0.7 and ScrapSentinelFx.PALE.b > 0.65 and ScrapSentinelFx.JADE.g > ScrapSentinelFx.JADE.r and ScrapSentinelFx.JADE.g > ScrapSentinelFx.JADE.b
	check(palette_ok, "AC-3: ScrapSentinelFx palette is pale stone with jade cracks, distinct from the Cairnback Mimic's gold/stone")
	if death_node != null and is_instance_valid(death_node):
		death_node.free()
	if fx_actor.active_telegraph != null and is_instance_valid(fx_actor.active_telegraph):
		fx_actor.active_telegraph.free()
	fx_actor.free()
	Game.vitals().reset()

	# --- AC-4: +0.5 ms per frame at most ---
	var perf_actor := spawn_actor(main, player, nav, def, "ss_perf#0")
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
	check(overhead <= 0.5, "AC-4: scrap_sentinel adds at most 0.5 ms per frame (%.3f ms, baseline %.3f ms)" % [overhead, baseline])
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
		["column_topple", Vector2(0, -3.0), Vector2(3.8, 2.6)],
		["plinth_stamp", Vector2(0, -1.6), Vector2(3.2, 2.7)],
		["lintel_sweep", Vector2(0, -2.0), Vector2(3.4, 2.7)],
	]
	for entry in plan:
		var attack_name := str(entry[0])
		var player_at: Vector2 = entry[1]
		var cam_side: Vector2 = entry[2]
		var actor := spawn_actor(main, player, nav, def, "ss_shot_%s#0" % attack_name)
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
		var eye := actor.global_position + Vector3(cam_side.x, cam_side.y, 2.2)
		var look := actor.global_position + Vector3(0.0, 0.7, 0.0) + (player.global_position - actor.global_position) * 0.45
		camera.global_position = eye
		camera.look_at(look)
		camera.reset_physics_interpolation()
		for k in 3:
			await process_frame
		var path := dir.path_join("scrap_sentinel_%s.png" % attack_name)
		var shot_img := root.get_viewport().get_texture().get_image()
		shot_img.save_png(path)
		var near_white := 0
		var sum_luma := 0.0
		var sum_luma2 := 0.0
		var samples := 0
		for sy in range(0, shot_img.get_height(), 16):
			for sx in range(0, shot_img.get_width(), 16):
				var c := shot_img.get_pixel(sx, sy)
				var l := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
				sum_luma += l
				sum_luma2 += l * l
				samples += 1
				if c.r > 0.92 and c.g > 0.92 and c.b > 0.92:
					near_white += 1
		var mean := sum_luma / float(maxi(samples, 1))
		var std := sqrt(maxf(sum_luma2 / float(maxi(samples, 1)) - mean * mean, 0.0))
		var tele := actor.active_telegraph if actor.active_telegraph is Node3D and is_instance_valid(actor.active_telegraph) else null
		print("SHOT %s -> %s (started=%s, mid_windup=%s, telegraph=%s, mean_luma=%.2f, luma_std=%.2f, near_white=%.3f)" % [attack_name, path, str(started), str(reached), str(tele != null), mean, std, float(near_white) / float(maxi(samples, 1))])
		if tele != null:
			tele.free()
		actor.free()
		await frames(2)
	print("shots saved to %s" % dir)
	quit(0)
