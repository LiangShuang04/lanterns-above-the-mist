extends SceneTree
## Story 012: enemies visibly react to where a blow came from.
## Run:  godot --headless --path . --script res://tests/test_enemies_hit_react.gd
## Shots: godot --path . --script res://tests/test_enemies_hit_react.gd -- shots <out_dir>
##        (default out_dir is .godot/shots)

const DT := 1.0 / 60.0

var failures := 0
var main: Node3D
var player: CharacterBody3D
var terrain: Terrain3D
var nav: EnemyNavigation
var extra: Array[WastelandEnemy] = []

func _initialize() -> void:
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("Hit reaction tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func type_def(id: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/enemy_types/%s.json" % id))
	return (parsed as Dictionary).duplicate(true) if parsed is Dictionary else {}

func terrain_point(at_x: float, at_z: float) -> Vector3:
	var at := Vector3(at_x, 0.0, at_z)
	at.y = terrain.data.get_height(at) + 0.05
	return at

func spawn_actor(def: Dictionary, uid: String, at: Vector3) -> WastelandEnemy:
	var script := Spawner.enemy_script(str(def.get("id", "")))
	var actor := script.new() as WastelandEnemy
	actor.configure(def.duplicate(true), uid, player, nav)
	main.get_node("Enemies").add_child(actor)
	actor.set_physics_process(false)
	actor.global_position = at
	actor.home = at
	actor.sense_clock = 999.0
	actor.can_see_player = false
	actor.cooldown = 0.0
	extra.append(actor)
	return actor

func clear_extra() -> void:
	for actor in extra:
		if is_instance_valid(actor):
			actor.free()
	extra.clear()

func main_part(actor: WastelandEnemy) -> Node3D:
	for key in ["torso", "head", "neck"]:
		if actor.parts.has(key):
			return actor.parts[key] as Node3D
	return null

func resolve_shots_dir(arg: String) -> String:
	var dir := arg if arg != "" else ".godot/shots"
	if dir.begins_with("user://") or dir.begins_with("res://"):
		return ProjectSettings.globalize_path(dir)
	if dir.is_absolute_path():
		return dir
	return ProjectSettings.globalize_path("res://").path_join(dir)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and str(args[0]).trim_prefix("--") == "shots":
		await _shots(str(args[1]) if args.size() > 1 else "")
		quit(0)
		return
	if Game.state():
		Game.state().set_physics_process(false)
	if Game.vitals():
		Game.vitals().reset()
	main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(4)
	player = main.get_node("Player") as CharacterBody3D
	terrain = main.get_node("Terrain") as Terrain3D
	nav = main.get_node("Enemies/Navigation") as EnemyNavigation
	player.set_physics_process(false)
	for enemy in get_nodes_in_group("enemy"):
		enemy.set_physics_process(false)
	data_tests()
	material_and_api_tests()
	recoil_direction_tests()
	recoil_scaling_tests()
	spring_tests()
	windup_telegraph_tests()
	hit_pause_tests()
	range_and_perf_tests()
	clear_extra()
	main.queue_free()
	await frames(2)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func data_tests() -> void:
	check(FileAccess.file_exists("res://data/hit-reactions.json"), "AC-4: data/hit-reactions.json exists")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/hit-reactions.json"))
	check(parsed is Dictionary, "AC-4: hit-reactions.json parses to an object")
	if not (parsed is Dictionary):
		return
	var cfg := parsed as Dictionary
	var loaded := HitReact.config()
	check(not loaded.is_empty() and is_equal_approx(float(loaded.get("max_angle_deg", -1.0)), float(cfg.get("max_angle_deg", -2.0))), "AC-4: HitReact.config() serves data/hit-reactions.json")
	var keys := ["distance_cutoff", "max_angle_deg", "base_strength", "force_scale", "max_force", "heavy_force", "heavy_multiplier", "weak_point_multiplier", "elite_multiplier", "boss_multiplier", "degrees_per_unit", "stiffness", "damping", "max_step", "rest_epsilon", "height_reference", "height_scale_min", "height_scale_max", "max_scale"]
	var missing: Array[String] = []
	for key in keys:
		if not cfg.has(key) or not (cfg[key] is float or cfg[key] is int):
			missing.append(key)
	check(missing.is_empty(), "AC-4: recoil numbers live in hit-reactions.json (%s)" % str(missing))
	check(is_equal_approx(float(cfg.get("distance_cutoff", 0.0)), 45.0), "AC-3: distance cutoff in data is 45 m")
	var valid: Array = HitReact.valid_materials()
	var bad: Array[String] = []
	var table: Dictionary = cfg.get("materials", {}) if cfg.get("materials") is Dictionary else {}
	for entry in Spawner.definitions():
		if entry is Dictionary:
			var id := str((entry as Dictionary).get("id", ""))
			var faction := str((entry as Dictionary).get("faction", ""))
			var material := HitReact.material_for(id, entry as Dictionary, faction)
			if not (material in valid) or not table.has(id):
				bad.append(id + ":" + material)
	check(bad.is_empty(), "AC-2b: every enemy id maps to a valid material in hit-reactions.json (%s)" % str(bad))

func material_and_api_tests() -> void:
	clear_extra()
	player.global_position = terrain_point(0, -10)
	var expected := {"dust_reaver": "cloth", "rust_hound": "flesh", "rail_scarecrow": "wood", "bell_warden": "metal", "stele_warden": "stone"}
	for id in expected:
		var actor := spawn_actor(type_def(str(id)), "mat_%s#0" % str(id), terrain_point(0, 0))
		var has_meta := actor.has_meta("material")
		var value := str(actor.get_meta("material")) if has_meta else ""
		check(has_meta and value == str(expected[id]), "AC-2b: %s carries get_meta(\"material\") = %s (%s)" % [str(id), str(expected[id]), value])
	var probe := spawn_actor(type_def("dust_reaver"), "sig#0", terrain_point(0, 0))
	probe.data.loot = []
	var arg_count := -1
	for method in probe.get_method_list():
		if str(method.get("name", "")) == "take_hit":
			arg_count = (method.get("args", []) as Array).size()
			break
	check(arg_count == 5, "AC-2b: take_hit keeps (damage, from, force, point, element) (%d args)" % arg_count)
	var hp := probe.health
	probe.take_hit(5.0, probe.global_position + Vector3(-2.0, 0.0, 0.0), Vector3(3.0, 0.0, 0.0), Vector3.INF, "fire")
	check(is_equal_approx(hp - probe.health, 5.0), "AC-3: take_hit damage is unchanged (%.1f)" % (hp - probe.health))
	check(probe.last_hit_spark != null and is_instance_valid(probe.last_hit_spark), "AC-2b: the existing per-enemy hit_spark still spawns")
	hp = probe.health
	probe.take_hit(5.0, probe.global_position + Vector3(-2.0, 0.0, 0.0))
	check(is_equal_approx(hp - probe.health, 5.0), "AC-2b: take_hit defaults still work with two arguments (%.1f)" % (hp - probe.health))
	clear_extra()

func hit_probe(def: Dictionary, uid: String, force: Vector3, from_offset: Vector3, weak := false) -> Dictionary:
	var actor := spawn_actor(def, uid, terrain_point(0, 0))
	player.global_position = terrain_point(0, -10)
	actor.model.rotation.y = 0.0
	actor.animate(0.0, 0.0)
	var part := main_part(actor)
	var base_rot := part.rotation if part != null else Vector3.ZERO
	var point: Variant = Vector3.INF
	if weak:
		actor.data.weak_point = {"multiplier": 2.5}
		var wp := actor.model.find_child("weak_point", true, false) as Node3D
		if wp == null:
			wp = Node3D.new()
			wp.name = "weak_point"
			wp.position = Vector3(0.0, 0.9, 0.0)
			actor.model.add_child(wp)
		wp.visible = true
		point = wp.global_position
	var hp_before := actor.health
	actor.take_hit(5.0, actor.global_position + from_offset, force, point)
	actor.animate(0.0, 0.0)
	var after_rot := part.rotation if part != null else Vector3.ZERO
	return {
		"delta": after_rot - base_rot,
		"recoil": actor.hit_react.recoil,
		"impulse": actor.hit_react.last_impulse,
		"active": actor.hit_react.active,
		"damage": hp_before - actor.health,
	}

func recoil_direction_tests() -> void:
	clear_extra()
	var humanoid := type_def("dust_reaver")
	var right := hit_probe(humanoid, "dir_r#0", Vector3(3.0, 0.0, 0.0), Vector3(-2.0, 0.0, 0.0))
	var left := hit_probe(humanoid, "dir_l#0", Vector3(-3.0, 0.0, 0.0), Vector3(2.0, 0.0, 0.0))
	check(bool(right.active) and float((right.recoil as Vector3).z) < -0.005, "AC-1: force +X (hit from the left) leans the body toward +X (roll %.4f rad)" % float((right.recoil as Vector3).z))
	check(bool(left.active) and float((left.recoil as Vector3).z) > 0.005, "AC-1: force -X (hit from the right) leans the body toward -X (roll %.4f rad)" % float((left.recoil as Vector3).z))
	check(float((right.delta as Vector3).z) < -0.005 and float((left.delta as Vector3).z) > 0.005, "AC-1: the torso pose itself rolls away from the blow (right %.4f, left %.4f)" % [float((right.delta as Vector3).z), float((left.delta as Vector3).z)])
	var front := hit_probe(humanoid, "dir_f#0", Vector3(0.0, 0.0, 3.0), Vector3(0.0, 0.0, -2.0))
	var back := hit_probe(humanoid, "dir_b#0", Vector3(0.0, 0.0, -3.0), Vector3(0.0, 0.0, 2.0))
	check(bool(front.active) and float((front.recoil as Vector3).x) > 0.005 and float((back.recoil as Vector3).x) < -0.005, "AC-1: front/back blows lean away along local Z (+%.4f / %.4f rad pitch)" % [float((front.recoil as Vector3).x), float((back.recoil as Vector3).x)])
	var beast := hit_probe(type_def("rust_hound"), "dir_beast#0", Vector3(3.0, 0.0, 0.0), Vector3(-2.0, 0.0, 0.0))
	check(bool(beast.active) and float((beast.recoil as Vector3).z) < -0.005, "AC-3: beast models recoil away too (roll %.4f rad)" % float((beast.recoil as Vector3).z))
	clear_extra()

func recoil_scaling_tests() -> void:
	clear_extra()
	var humanoid := type_def("dust_reaver")
	var light := hit_probe(humanoid, "scale_l#0", Vector3(0.8, 0.0, 0.0), Vector3(-2.0, 0.0, 0.0))
	var heavy := hit_probe(humanoid, "scale_h#0", Vector3(2.5, 0.0, 0.0), Vector3(-2.0, 0.0, 0.0))
	check(float(heavy.impulse) > float(light.impulse) * 1.2, "AC-1: heavy blows recoil stronger than light (%.4f vs %.4f rad)" % [float(heavy.impulse), float(light.impulse)])
	var plain := hit_probe(humanoid, "scale_p#0", Vector3(1.5, 0.0, 0.0), Vector3(-2.0, 0.0, 0.0))
	var weak := hit_probe(humanoid, "scale_w#0", Vector3(1.5, 0.0, 0.0), Vector3(-2.0, 0.0, 0.0), true)
	check(float(weak.impulse) > float(plain.impulse) * 1.3 and is_equal_approx(float(weak.damage), float(plain.damage) * 2.5), "AC-1: weak-point hits recoil stronger (%.4f vs %.4f rad, damage %.1f)" % [float(weak.impulse), float(plain.impulse), float(weak.damage)])
	var beast := hit_probe(type_def("stormknot_elder"), "scale_beast#0", Vector3(2.5, 0.0, 0.0), Vector3(-2.0, 0.0, 0.0))
	check(float(beast.active) and float(beast.impulse) < float(heavy.impulse) * 0.6, "AC-1: a heavy beast recoils less (%.4f vs %.4f rad)" % [float(beast.impulse), float(heavy.impulse)])
	var elite_def := type_def("dust_reaver")
	elite_def["elite"] = {"id": "stone_plated", "prefix": "Stone-plated", "tint": "#8a8f98", "effect": "none", "effect_value": 0}
	var elite := hit_probe(elite_def, "scale_e#0", Vector3(2.5, 0.0, 0.0), Vector3(-2.0, 0.0, 0.0))
	check(float(elite.active) and float(elite.impulse) < float(heavy.impulse) * 0.8, "AC-1: an elite recoils less (%.4f vs %.4f rad)" % [float(elite.impulse), float(heavy.impulse)])
	clear_extra()

func spring_tests() -> void:
	clear_extra()
	var actor := spawn_actor(type_def("dust_reaver"), "spring#0", terrain_point(0, 0))
	player.global_position = terrain_point(0, -10)
	actor.model.rotation.y = 0.0
	actor.sense_clock = 999.0
	actor.can_see_player = false
	nav.path_queries = 0
	nav.sight_queries = 0
	actor._physics_process(DT)
	actor.animate(0.0, 0.0)
	var part := main_part(actor)
	var base_rot := part.rotation if part != null else Vector3.ZERO
	actor.take_hit(5.0, actor.global_position + Vector3(-2.0, 0.0, 0.0), Vector3(3.0, 0.0, 0.0))
	var first := float(actor.hit_react.recoil.z)
	var peak := absf(first)
	var flipped := false
	var settle_tick := -1
	for tick in 120:
		nav.path_queries = 0
		nav.sight_queries = 0
		actor._physics_process(DT)
		var value := actor.hit_react.recoil.z
		if first < -0.005 and value > 0.0005:
			flipped = true
		peak = maxf(peak, absf(value))
		if settle_tick < 0 and not actor.hit_react.active:
			settle_tick = tick
	actor.animate(0.0, 0.0)
	var final_rot := part.rotation if part != null else Vector3.ZERO
	var final_delta := final_rot - base_rot
	check(first < -0.005, "AC-1: on damage the model starts recoiling away (roll %.4f rad)" % first)
	check(flipped, "AC-1: the recoil springs back past rest before settling")
	check(settle_tick >= 0 and settle_tick <= 110, "AC-1: the spring settles within two seconds (tick %d, peak %.4f rad)" % [settle_tick, peak])
	check(actor.hit_react.recoil == Vector3.ZERO and final_delta.length() < 0.012, "AC-1: the pose returns to rest (delta %.4f rad)" % final_delta.length())
	clear_extra()

func run_windup(def: Dictionary, uid: String, with_hit: bool) -> Dictionary:
	clear_extra()
	Game.vitals().reset()
	if player.get("invulnerable") != null:
		player.set("invulnerable", false)
	var actor := spawn_actor(def, uid, terrain_point(0, 0))
	player.global_position = terrain_point(0, -3)
	actor.model.rotation.y = 0.0
	actor.can_see_player = true
	actor.sense_clock = 999.0
	actor.cooldown = 0.0
	var part := main_part(actor)
	var hp_before := Game.vitals().health
	var started := actor.begin_attack("scree_step")
	var states: Array[String] = []
	var times: Array[float] = []
	var tele: Array[Transform3D] = []
	var rots: Array[Vector3] = []
	var hit_recoil := 0.0
	var attack_tick := -1
	for tick in 80:
		if with_hit and tick == 6:
			# Drive the recoil directly: take_hit also carries the pre-existing stagger/cancel
			# rule from _on_player_damaged (untouched by this story), which the reaction itself
			# must not depend on or repeat.
			actor.hit_react.trigger(actor, 5.0, actor.global_position + Vector3(-2.0, 0.0, 0.0), Vector3(3.0, 0.0, 0.0), false)
			hit_recoil = float(actor.hit_react.recoil.z)
		nav.path_queries = 0
		nav.sight_queries = 0
		actor._physics_process(DT)
		states.append(actor.state)
		times.append(actor.state_time)
		if actor.active_telegraph != null and is_instance_valid(actor.active_telegraph):
			tele.append(actor.model.global_transform.affine_inverse() * actor.active_telegraph.global_transform)
		else:
			tele.append(Transform3D.IDENTITY)
		rots.append(part.rotation if part != null else Vector3.ZERO)
		if attack_tick < 0 and actor.state == "attack":
			attack_tick = tick
	return {
		"started": started,
		"states": states,
		"times": times,
		"tele": tele,
		"rots": rots,
		"attack_tick": attack_tick,
		"health_drop": hp_before - Game.vitals().health,
		"hit_recoil": hit_recoil,
		"windup": actor.windup_duration(),
	}

func windup_telegraph_tests() -> void:
	var def := type_def("dust_reaver")
	var control := run_windup(def, "wind_control#0", false)
	var hit := run_windup(def, "wind_hit#0", true)
	var states_match := (control.states as Array).size() == (hit.states as Array).size()
	var times_match := true
	var tele_match := true
	var tele_seen := false
	var c_states: Array = control.states
	var h_states: Array = hit.states
	var c_times: Array = control.times
	var h_times: Array = hit.times
	var c_tele: Array = control.tele
	var h_tele: Array = hit.tele
	for i in c_states.size():
		if not states_match or c_states[i] != h_states[i]:
			states_match = false
		if absf(float(c_times[i]) - float(h_times[i])) > 0.0001:
			times_match = false
		if c_tele[i] != Transform3D.IDENTITY and h_tele[i] != Transform3D.IDENTITY:
			tele_seen = true
			var ct: Transform3D = c_tele[i]
			var ht: Transform3D = h_tele[i]
			if ct.origin.distance_to(ht.origin) > 0.001 or ct.basis.get_rotation_quaternion().angle_to(ht.basis.get_rotation_quaternion()) > 0.001:
				tele_match = false
	check(bool(control.started) and bool(hit.started) and int(control.attack_tick) > 0 and int(control.attack_tick) == int(hit.attack_tick), "AC-2: recoil during windup does not delay or cancel the blow (attack tick %d vs %d)" % [int(control.attack_tick), int(hit.attack_tick)])
	check(states_match and times_match, "AC-2: windup state and timer advance identically with recoil (states %s, times close %s)" % [str(states_match), str(times_match)])
	check(tele_seen and tele_match, "AC-2: the telegraph does not move relative to the model under recoil")
	check(is_equal_approx(float(control.health_drop), float(hit.health_drop)), "AC-3: attack damage is unchanged by the hit reaction (%.2f vs %.2f)" % [float(control.health_drop), float(hit.health_drop)])
	var c_rots: Array = control.rots
	var h_rots: Array = hit.rots
	var c_after: Vector3 = c_rots[8]
	var h_after: Vector3 = h_rots[8]
	check(h_after.z - c_after.z < -0.005 and float(hit.hit_recoil) < -0.005, "AC-2: recoil animates on top during windup without cancelling it (torso roll delta %.4f)" % (h_after.z - c_after.z))
	clear_extra()

func hit_pause_tests() -> void:
	clear_extra()
	Game.vitals().reset()
	player.global_position = terrain_point(0, -10)
	var a := spawn_actor(type_def("dust_reaver"), "pause_a#0", terrain_point(0, 0))
	var b := spawn_actor(type_def("dust_reaver"), "pause_b#0", terrain_point(2, 0))
	for actor in [a, b]:
		actor.model.rotation.y = 0.0
		actor.sense_clock = 999.0
		actor.can_see_player = false
		actor.state_time = 0.0
		actor.hit_pause = 0.0
	a.take_hit(5.0, a.global_position + Vector3(-2.0, 0.0, 0.0), Vector3(3.0, 0.0, 0.0))
	var recoil_before := a.hit_react.recoil
	a.hit_pause = 0.1
	for tick in 3:
		nav.path_queries = 0
		nav.sight_queries = 0
		a._physics_process(DT)
		b._physics_process(DT)
	check(a.hit_pause < 0.1 and is_equal_approx(a.state_time, 0.0) and a.hit_react.recoil.distance_to(recoil_before) < 0.00001, "AC-2b: hit_pause freezes the enemy's animation (state_time %.3f in %.3f s)" % [a.state_time, DT * 3.0])
	check(b.state_time > 0.0, "AC-2b: hit_pause on one enemy does not freeze the rest of the world (other enemy time %.3f)" % b.state_time)
	clear_extra()

func range_and_perf_tests() -> void:
	clear_extra()
	var actor := spawn_actor(type_def("dust_reaver"), "range#0", terrain_point(0, 0))
	player.global_position = terrain_point(0, -10)
	actor.model.rotation.y = 0.0
	actor.take_hit(5.0, actor.global_position + Vector3(-2.0, 0.0, 0.0), Vector3(3.0, 0.0, 0.0))
	check(actor.hit_react.active and actor.hit_react.recoil.length() > 0.0, "AC-3: recoil triggers within 45 m")
	actor.hit_react.reset()
	actor.health = actor.max_health
	actor.global_position = player.global_position + Vector3(46.0, 0.0, 0.0)
	actor.take_hit(5.0, actor.global_position + Vector3(-2.0, 0.0, 0.0), Vector3(3.0, 0.0, 0.0))
	check(is_equal_approx(actor.max_health - actor.health, 5.0) and not actor.hit_react.active and actor.hit_react.recoil == Vector3.ZERO, "AC-3: beyond 45 m take_hit still deals damage but recoil is skipped")
	actor.health = actor.max_health
	actor.global_position = player.global_position + Vector3(10.0, 0.0, 0.0)
	actor.hit_react.trigger(actor, 5.0, actor.global_position + Vector3(-2.0, 0.0, 0.0), Vector3(3.0, 0.0, 0.0), false)
	actor.global_position = player.global_position + Vector3(46.0, 0.0, 0.0)
	actor.hit_react.tick(actor, DT)
	check(not actor.hit_react.active and actor.hit_react.recoil == Vector3.ZERO, "AC-3: an active recoil is dropped when the enemy moves beyond 45 m")
	clear_extra()
	var enemies: Array = []
	for node in get_nodes_in_group("enemy"):
		if node is WastelandEnemy and (node as WastelandEnemy).hit_react != null and node.is_inside_tree():
			enemies.append(node)
		if enemies.size() >= 20:
			break
	while enemies.size() < 20:
		enemies.append(spawn_actor(type_def("rust_hound"), "perf#%d" % enemies.size(), terrain_point(0, 0)))
	var saved: Array[Vector3] = []
	for i in enemies.size():
		var e := enemies[i] as WastelandEnemy
		saved.append(e.global_position)
		e.global_position = player.global_position + Vector3(2.0 + float(i % 5), 0.0, 2.0 + float(i / 5))
		e.hit_react.reset()
	var keys: Array = []
	var weights: Variant = HitReact.config().get("part_weights", {})
	if weights is Dictionary:
		keys = (weights as Dictionary).keys()
	var samples: Array[float] = []
	for run in 7:
		for node in enemies:
			var e := node as WastelandEnemy
			e.hit_react.trigger(e, 5.0, e.global_position + Vector3(-2.0, 0.0, 0.0), Vector3(3.0, 0.0, 0.0), false)
		var started := Time.get_ticks_usec()
		for tick in 60:
			for node in enemies:
				var e := node as WastelandEnemy
				e.hit_react.tick(e, DT)
				for key in keys:
					e.hit_react.pose_offset(str(key))
		samples.append(float(Time.get_ticks_usec() - started) / 1000.0 / 60.0)
	samples.sort()
	var median := samples[samples.size() / 2]
	for i in enemies.size():
		var e := enemies[i] as WastelandEnemy
		if is_instance_valid(e) and e.is_inside_tree():
			e.global_position = saved[i]
			e.hit_react.reset()
	check(enemies.size() == 20, "AC-3: performance sample covers 20 enemies (%d)" % enemies.size())
	check(median <= 0.3, "AC-3: recoil update costs %.3f ms per frame for 20 enemies (budget 0.3 ms)" % median)
	clear_extra()

func _shots(dir_arg: String) -> void:
	var dir := resolve_shots_dir(dir_arg)
	DirAccess.make_dir_recursive_absolute(dir)
	root.size = Vector2i(1280, 720)
	if Game.state():
		Game.state().set_physics_process(false)
	if Game.vitals():
		Game.vitals().reset()
	main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(20)
	player = main.get_node("Player") as CharacterBody3D
	terrain = main.get_node("Terrain") as Terrain3D
	nav = main.get_node("Enemies/Navigation") as EnemyNavigation
	var loading := main.get_node_or_null("Loading")
	if loading:
		loading.free()
	for layer in main.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	for enemy in get_nodes_in_group("enemy"):
		(enemy as Node3D).visible = false
		enemy.set_physics_process(false)
	player.set_physics_process(false)
	player.set("invulnerable", true)
	var rig := player.get_node_or_null("CameraRig")
	if rig:
		rig.set_process(false)
		rig.set_physics_process(false)
	var camera := root.get_viewport().get_camera_3d()
	camera.reparent(main, true)
	camera.top_level = true
	player.global_position = terrain_point(0, -12)
	var def := type_def("dust_reaver")
	var actor := spawn_actor(def, "shot_humanoid#0", terrain_point(0, 0))
	actor.model.rotation.y = 0.0
	actor.sense_clock = 999.0
	actor.can_see_player = false
	actor.animate(0.0, 0.0)
	camera.global_position = actor.global_position + Vector3(2.6, 1.6, -3.2)
	camera.look_at(actor.global_position + Vector3(0.0, 1.0, 0.0))
	camera.reset_physics_interpolation()
	for i in 4:
		await process_frame
	var before_path := dir.path_join("hit_react_before.png")
	root.get_viewport().get_texture().get_image().save_png(before_path)
	print("SHOT before -> %s" % before_path)
	actor.take_hit(5.0, actor.global_position + Vector3(-2.0, 0.0, 0.0), Vector3(3.0, 0.0, 0.0))
	actor.animate(0.0, 0.0)
	for i in 4:
		await process_frame
	var after_path := dir.path_join("hit_react_after_side.png")
	root.get_viewport().get_texture().get_image().save_png(after_path)
	print("SHOT after side hit (force +X, torso leans toward +X) -> %s" % after_path)
	clear_extra()
	var front := spawn_actor(def, "shot_humanoid_front#0", terrain_point(0, 0))
	front.model.rotation.y = 0.0
	front.sense_clock = 999.0
	front.can_see_player = false
	front.animate(0.0, 0.0)
	camera.global_position = front.global_position + Vector3(2.6, 1.6, -3.2)
	camera.look_at(front.global_position + Vector3(0.0, 1.0, 0.0))
	camera.reset_physics_interpolation()
	for i in 3:
		await process_frame
	front.take_hit(5.0, front.global_position + Vector3(0.0, 0.0, -2.0), Vector3(0.0, 0.0, 3.0))
	front.animate(0.0, 0.0)
	for i in 4:
		await process_frame
	var front_path := dir.path_join("hit_react_after_front.png")
	root.get_viewport().get_texture().get_image().save_png(front_path)
	print("SHOT after front hit (force +Z, leaning back) -> %s" % front_path)
	clear_extra()
	var beast := spawn_actor(type_def("stormknot_elder"), "shot_beast#0", terrain_point(0, 0))
	beast.model.rotation.y = 0.0
	beast.sense_clock = 999.0
	beast.can_see_player = false
	beast.animate(0.0, 0.0)
	camera.global_position = beast.global_position + Vector3(5.0, 2.4, -6.2)
	camera.look_at(beast.global_position + Vector3(0.0, 1.8, 0.0))
	camera.reset_physics_interpolation()
	for i in 3:
		await process_frame
	var beast_before := dir.path_join("hit_react_beast_before.png")
	root.get_viewport().get_texture().get_image().save_png(beast_before)
	beast.take_hit(5.0, beast.global_position + Vector3(-2.0, 0.0, 0.0), Vector3(3.0, 0.0, 0.0))
	beast.animate(0.0, 0.0)
	for i in 4:
		await process_frame
	var beast_after := dir.path_join("hit_react_beast_after.png")
	root.get_viewport().get_texture().get_image().save_png(beast_after)
	print("SHOT heavy beast before/after -> %s, %s" % [beast_before, beast_after])
	clear_extra()
	print("shots saved to %s" % dir)
	await frames(1)
