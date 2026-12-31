extends SceneTree
## Story 014 — camp life for idle, unaware enemies (data, gestures, interrupts, AI
## parity, range gate, perf). Run headless for the checks, or with a window and
## `-- shots <dir>` (default .godot/shots) to capture before/after pictures.

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150).timeout.connect(func():
		push_error("Camp life tests timed out")
		quit(1))

func check(ok: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if ok else "FAIL", message])
	if not ok:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func has_user_flag(name: String) -> bool:
	for arg in OS.get_cmdline_user_args():
		if str(arg).trim_prefix("--") == name:
			return true
	return false

func shots_dir() -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if str(args[i]) == "shots" and i + 1 < args.size() and not str(args[i + 1]).begins_with("-"):
			return str(args[i + 1]).rstrip("/")
	return ProjectSettings.globalize_path("res://.godot/shots")

func find_def(defs: Array, id: String) -> Dictionary:
	for entry in defs:
		if entry is Dictionary and str((entry as Dictionary).get("id", "")) == id:
			return entry as Dictionary
	return {}

func ground(main: Node3D, at: Vector3) -> Vector3:
	var terrain := main.get_node("Terrain") as Terrain3D
	var out := at
	out.y = terrain.data.get_height(at)
	return out

func step_camp(camp: Node, steps: int, with_animate: Node = null) -> void:
	for i in steps:
		if with_animate != null:
			with_animate.animate(1.0 / 60.0, 0.0)
		camp._physics_process(1.0 / 60.0)

func euler_from_rest(part: Node3D) -> Vector3:
	var rest: Transform3D = part.get_meta("rest")
	return (rest.basis.inverse() * part.basis).get_euler()

func all_at_rest(enemy: WastelandEnemy) -> bool:
	for key in enemy.parts:
		var part: Node3D = enemy.parts[key]
		if part.transform != (part.get_meta("rest") as Transform3D):
			return false
	return true

func _run() -> void:
	if Game.state():
		Game.state().set_physics_process(false)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(4)
	if has_user_flag("shots"):
		await shots(main)
		print("Result: %d failure(s)" % failures)
		quit(0 if failures == 0 else 1)
		return
	await data_tests()
	await gesture_tests(main)
	await interrupt_tests(main)
	await ai_tests(main)
	await perf_test(main)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func data_tests() -> void:
	check(FileAccess.file_exists("res://data/camp-life.json"), "data/camp-life.json exists")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/camp-life.json"))
	check(parsed is Dictionary, "camp-life.json parses to a dictionary")
	if not (parsed is Dictionary):
		return
	var cfg := parsed as Dictionary
	var gestures_v: Variant = cfg.get("gestures")
	check(gestures_v is Dictionary and (gestures_v as Dictionary).size() >= 5, "camp-life.json defines the five gestures")
	if gestures_v is Dictionary:
		for gesture_name: String in (gestures_v as Dictionary):
			var gesture: Variant = (gestures_v as Dictionary).get(gesture_name)
			if not (gesture is Dictionary):
				check(false, "gesture %s is a table" % gesture_name)
				continue
			var g := gesture as Dictionary
			var builds_v: Variant = g.get("builds")
			if builds_v != null:
				check(builds_v is Array and not (builds_v as Array).is_empty(), "%s lists builds when present" % gesture_name)
			var duration: Variant = g.get("duration")
			check(duration is Array and (duration as Array).size() == 2 and float(duration[0]) > 0.0 and float(duration[0]) <= float(duration[1]) and float(duration[1]) <= 3.2, "%s duration fits an idle window" % gesture_name)
			check(float(g.get("weight", 0.0)) > 0.0, "%s has a positive weight" % gesture_name)
		for gesture_name in CampLife.GESTURE_PARTS:
			check((gestures_v as Dictionary).has(gesture_name), "script gesture %s exists in data" % gesture_name)
	check(is_equal_approx(float(cfg.get("view_distance", 0.0)), 45.0), "view_distance is 45 m")
	var cooldown: Variant = cfg.get("cooldown")
	check(cooldown is Array and (cooldown as Array).size() == 2 and float(cooldown[0]) > 0.0 and float(cooldown[0]) <= float(cooldown[1]), "cooldown range is valid")
	var served := CampLife.config()
	check(not served.is_empty() and served.get("gestures") is Dictionary, "CampLife.config() serves the data")

func gesture_tests(main: Node3D) -> void:
	var defs := Spawner.definitions()
	var reaver := find_def(defs, "dust_reaver")
	var hound := find_def(defs, "rust_hound")
	check(not reaver.is_empty() and not hound.is_empty(), "raider and beast definitions found")
	if reaver.is_empty() or hound.is_empty():
		return
	var uids := ["camp_life#a", "camp_life#b", "camp_life#c", "camp_life#beast"]
	var spots := [Vector3(23, 0, -2), Vector3(26, 0, 1), Vector3(21, 0, 3), Vector3(27, 0, -3)]
	var enemies: Array[WastelandEnemy] = []
	var camps: Array = []
	for i in 4:
		var def := hound if i == 3 else reaver
		var actor := Spawner.make_enemy(def, uids[i], ground(main, spots[i]), main)
		check(actor != null, "spawned %s" % uids[i])
		if actor == null:
			continue
		actor.set_physics_process(false)
		var camp := actor.get_node_or_null("CampLife")
		check(camp != null and camp.get("enemy") == actor, "CampLife attached to %s" % uids[i])
		if camp == null:
			continue
		camp.set_physics_process(false)
		enemies.append(actor)
		camps.append(camp)
	if camps.size() < 4:
		return
	var seen := []
	var probes := {}
	var moved := []
	for i in camps.size():
		seen.append({})
		moved.append(false)
	for step in 900:
		for camp in camps:
			camp._physics_process(1.0 / 60.0)
		if step % 10 == 0:
			for i in camps.size():
				var name: String = camps[i].active_gesture()
				if name == "":
					continue
				seen[i][name] = true
				for part_name: String in CampLife.GESTURE_PARTS.get(name, []):
					var part: Node3D = enemies[i].parts.get(part_name) as Node3D
					if part != null and euler_from_rest(part).length() > 0.01:
						moved[i] = true
		if step == 300 or step == 450 or step == 600:
			var states := []
			for i in camps.size():
				states.append("%s@%.2f" % [camps[i].active_gesture(), camps[i].gesture_progress()])
			probes[step] = states
	for i in camps.size():
		check(not (seen[i] as Dictionary).is_empty(), "%s gestures while idle and unaware" % uids[i])
	var union := {}
	for entry in seen:
		for key in entry as Dictionary:
			union[key] = true
	check(union.size() >= 3, "the camp mixes at least three gestures (saw %s)" % [union.keys()])
	var out_of_step := false
	for step in probes:
		var states: Array = probes[step]
		var first: String = states[0]
		var all_same := true
		for state in states:
			if state != first:
				all_same = false
		if not all_same:
			out_of_step = true
	check(out_of_step, "enemies are out of step with each other (probes %s)" % [probes.values()])
	var any_moved := false
	for flag in moved:
		if flag:
			any_moved = true
	check(any_moved, "gestures visibly move the rig")
	var torso := enemies[2].parts["torso"] as Node3D
	var bounded := true
	for probe in 2:
		step_camp(camps[2], 300, enemies[2])
		var e := euler_from_rest(torso)
		if absf(e.x) > 1.0 or absf(e.y) > 1.0 or absf(e.z) > 1.0:
			bounded = false
	check(bounded, "composed poses stay bounded over a long run")
	# Forced gestures: warm_hands composes on top of animate()'s own offsets.
	camps[0]._stop()
	enemies[0].animate(1.0 / 60.0, 0.0)
	var arm_l := enemies[0].parts["arm_l"] as Node3D
	var thigh_l := enemies[0].parts["thigh_l"] as Node3D
	var fore_l := enemies[0].parts.get("fore_l") as Node3D
	var fore_base := euler_from_rest(fore_l) if fore_l != null else Vector3.ZERO
	var thigh_basis := thigh_l.basis
	check(camps[0].start_gesture("warm_hands", 0.9), "warm_hands starts on a raider")
	step_camp(camps[0], 20, enemies[0])
	check(euler_from_rest(arm_l).x < -0.2, "warm hands lifts the arms")
	if fore_l != null:
		var fore_after := euler_from_rest(fore_l)
		check(fore_after.x > fore_base.x + 0.3, "warm hands bends the forearms past the animate baseline (%.2f -> %.2f)" % [fore_base.x, fore_after.x])
	check(thigh_l.basis == thigh_basis, "warm hands leaves unposed parts alone")
	check(camps[3].start_gesture("warm_hands") == false, "the beast refuses warm_hands")
	camps[3]._stop()
	check(camps[3].start_gesture("tail_sway", 0.9), "tail_sway starts on the beast")
	step_camp(camps[3], 30, enemies[3])
	var tail := enemies[3].parts.get("tail") as Node3D
	check(tail != null and absf(euler_from_rest(tail).y) > 0.05, "the tail sways")
	camps[1]._stop()
	enemies[1].animate(1.0 / 60.0, 0.0)
	var head := enemies[1].parts["head"] as Node3D
	var head_base := euler_from_rest(head)
	check(camps[1].start_gesture("look_around"), "look_around starts")
	camps[1].progress = 0.5
	camps[1].gstate["target_yaw"] = 0.5
	camps[1].gstate["target_pitch"] = -0.12
	camps[1].gstate["hold"] = 99.0
	step_camp(camps[1], 30, enemies[1])
	var head_after := euler_from_rest(head)
	check(absf(head_after.y - head_base.y) > 0.2, "look around turns the head (%.2f -> %.2f)" % [head_base.y, head_after.y])
	check(absf(head_after.x - head_base.x) > 0.04, "look around tilts the head")
	camps[0]._stop()
	enemies[0].animate(1.0 / 60.0, 0.0)
	var torso0 := enemies[0].parts["torso"] as Node3D
	var neck0 := enemies[0].parts.get("neck") as Node3D
	var head0 := enemies[0].parts["head"] as Node3D
	var base_sum := euler_from_rest(torso0).y + euler_from_rest(head0).y + (euler_from_rest(neck0).y if neck0 != null else 0.0)
	check(camps[0].start_gesture("face_comrade"), "face_comrade starts")
	camps[0].progress = 0.5
	step_camp(camps[0], 30, enemies[0])
	var after_sum := euler_from_rest(torso0).y + euler_from_rest(head0).y + (euler_from_rest(neck0).y if neck0 != null else 0.0)
	check(absf(after_sum - base_sum) > 0.1, "face_comrade turns toward the comrade (%.2f -> %.2f)" % [base_sum, after_sum])
	# An aware enemy never fidgets.
	camps[2]._stop()
	enemies[2].can_see_player = true
	var noticed := false
	for i in 300:
		camps[2]._physics_process(1.0 / 60.0)
		if camps[2].active_gesture() != "":
			noticed = true
	check(not noticed, "an aware enemy does not fidget")
	enemies[2].can_see_player = false

func interrupt_tests(main: Node3D) -> void:
	var reaver := find_def(Spawner.definitions(), "dust_reaver")
	var actor := Spawner.make_enemy(reaver, "camp_interrupt#0", ground(main, Vector3(18, 0, -6)), main)
	check(actor != null, "interrupt actor spawned")
	if actor == null:
		return
	actor.set_physics_process(false)
	var camp := actor.get_node_or_null("CampLife")
	camp.set_physics_process(false)
	check(camp.start_gesture("warm_hands", 1.0), "a gesture runs before the interrupt")
	step_camp(camp, 10)
	check(camp.touched_parts() > 0, "the gesture has posed parts")
	actor.take_hit(6.0, actor.global_position + Vector3(1.5, 0, 0))
	check(actor.state == "alert", "damage raises the alert")
	check(camp.active_gesture() == "", "damage drops the gesture at once")
	check(camp.touched_parts() == 0, "the interrupt clears the posed parts")
	check(all_at_rest(actor), "every posed part is back at its rest pose")
	for i in 60:
		camp._physics_process(1.0 / 60.0)
	check(camp.active_gesture() == "" and camp.touched_parts() == 0, "no gesture while alert")
	var rival := Spawner.make_enemy(reaver, "camp_interrupt#1", ground(main, Vector3(20, 0, -8)), main)
	check(rival != null, "rival spawned")
	if rival == null:
		return
	rival.set_physics_process(false)
	rival.get_node("CampLife").set_physics_process(false)
	actor.transition("idle")
	actor.can_see_player = false
	actor.reaction = 0.0
	var resumed := false
	for i in 400:
		camp._physics_process(1.0 / 60.0)
		if camp.active_gesture() != "":
			resumed = true
			break
	check(resumed, "a gesture resumes once the enemy is idle again")
	actor.engage_rival(rival)
	check(camp.active_gesture() == "", "a brawl drops the gesture at once")
	check(all_at_rest(actor), "the brawl restores the rest pose")
	var rival_camp := rival.get_node("CampLife")
	rival_camp._stop()
	check(rival_camp.start_gesture("look_around", 0.9), "the rival's gesture runs")
	step_camp(rival_camp, 5)
	rival.transition("alert")
	check(rival_camp.active_gesture() == "", "the alert state alone drops the gesture")
	check(all_at_rest(rival), "the rival is back at rest")
	actor.take_hit(9999.0, actor.global_position + Vector3(0, 1, 0))
	check(actor.state == "dead", "the killing blow lands")
	check(camp.active_gesture() == "" and all_at_rest(actor), "a dead enemy is left at rest")
	for i in 60:
		camp._physics_process(1.0 / 60.0)
	check(camp.active_gesture() == "", "no gesture on a corpse")

func ai_tests(main: Node3D) -> void:
	var reaver := find_def(Spawner.definitions(), "dust_reaver")
	var twin_a := Spawner.make_enemy(reaver, "camp_parity#0", ground(main, Vector3(24, 0, 6)), main)
	var twin_b := Spawner.make_enemy(reaver, "camp_parity#0", ground(main, Vector3(24, 0, 6)), main)
	check(twin_a != null and twin_b != null, "parity twins spawned")
	if twin_a == null or twin_b == null:
		return
	var camp_b := twin_b.get_node_or_null("CampLife")
	if camp_b:
		camp_b.free()
	await frames(150)
	check(twin_a.rng.state == twin_b.rng.state, "camp life leaves the enemy's own rng untouched (a=%d b=%d)" % [twin_a.rng.state, twin_b.rng.state])
	check(twin_a.state == twin_b.state, "camp life does not change the AI state (a=%s b=%s)" % [twin_a.state, twin_b.state])
	var far := Spawner.make_enemy(reaver, "camp_far#0", ground(main, Vector3(46, 0, 14)), main)
	check(far != null, "far enemy spawned")
	if far == null:
		return
	far.set_physics_process(false)
	var far_camp := far.get_node_or_null("CampLife")
	far_camp.set_physics_process(false)
	var far_started := false
	for i in 300:
		far_camp._physics_process(1.0 / 60.0)
		if far_camp.active_gesture() != "":
			far_started = true
	check(not far_started, "no camp life beyond 45 m")
	var near := Spawner.make_enemy(reaver, "camp_near#0", ground(main, Vector3(20, 0, 10)), main)
	check(near != null, "near enemy spawned")
	if near == null:
		return
	near.set_physics_process(false)
	var near_camp := near.get_node_or_null("CampLife")
	var near_started := false
	for i in 300:
		await physics_frame
		if near_camp.active_gesture() != "":
			near_started = true
	check(near_started, "camp life runs on real frames inside 45 m")

func perf_test(main: Node3D) -> void:
	var reaver := find_def(Spawner.definitions(), "dust_reaver")
	var ring: Array[WastelandEnemy] = []
	for i in 20:
		var angle := TAU * i / 20.0
		var at := Vector3(cos(angle) * 25.0, 0.0, sin(angle) * 25.0)
		var actor := Spawner.make_enemy(reaver, "camp_perf#%d" % i, ground(main, at), main)
		if actor != null:
			ring.append(actor)
	check(ring.size() == 20, "20 enemies spawned for the perf probe")
	await frames(30)
	EnemyProfiler.enabled = true
	EnemyProfiler.reset()
	for i in 120:
		await physics_frame
	var ms := float(EnemyProfiler.totals.get("camp", 0)) / 120.0 / 1000.0
	EnemyProfiler.enabled = false
	print("camp life cost with %d enemies: %.4f ms/frame" % [ring.size(), ms])
	check(ms < 0.3, "camp life stays under 0.3 ms per frame with 20 enemies")

func shots(main: Node3D) -> void:
	var dir := shots_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	if DisplayServer.get_name() == "headless":
		print("NOTE: headless display cannot capture; run without --headless for shots")
		return
	var loading := main.get_node_or_null("Loading")
	if loading:
		loading.free()
	for layer in main.find_children("*", "CanvasLayer", true, false):
		layer.visible = false
	var dn: Node = main.get_node_or_null("DayNight")
	if dn and dn.has_method("set_hour"):
		dn.paused = true
		dn.set_hour(16.5)
	var weather: Node = main.get_node_or_null("Weather")
	if weather and weather.has_method("force"):
		weather.force(0.0)
	var player := main.get_node("Player") as CharacterBody3D
	player.set_physics_process(false)
	player.get_node("Model").visible = false
	player.get_node("CameraRig").set_process(false)
	var defs := Spawner.definitions()
	var reaver := find_def(defs, "dust_reaver")
	var slinger := find_def(defs, "scrap_slinger")
	var hound := find_def(defs, "rust_hound")
	var penitent := find_def(defs, "bloated_penitent")
	var ids := [reaver, slinger, hound, penitent, reaver]
	var spots := [Vector3(-2.2, 0, -3.0), Vector3(1.6, 0, -4.2), Vector3(3.4, 0, -1.6), Vector3(-0.6, 0, -6.0), Vector3(0.8, 0, -2.0)]
	var cast: Array[WastelandEnemy] = []
	for i in ids.size():
		var def: Dictionary = ids[i]
		if def.is_empty():
			continue
		var actor := Spawner.make_enemy(def, "camp_shots#%d" % i, ground(main, spots[i]), main)
		if actor == null:
			continue
		actor.set_physics_process(false)
		actor.model.rotation.y = PI + (i - 2) * 0.7
		actor.animate(0.016, 0)
		var camp := actor.get_node_or_null("CampLife")
		if camp:
			camp.set_physics_process(false)
		cast.append(actor)
	await frames(8)
	var camera := root.get_viewport().get_camera_3d()
	camera.reparent(main, true)
	camera.top_level = true
	camera.global_position = Vector3(0.0, 2.4, 2.6)
	camera.look_at(Vector3(0.4, 1.0, -4.0))
	camera.reset_physics_interpolation()
	player.global_position = camera.global_position
	await frames(40)
	snap(dir, "camp_before")
	var plan := [[0, "weight_shift", 3], [1, "look_around", 30], [4, "warm_hands", 20], [4, "face_comrade", 30], [2, "tail_sway", 20]]
	for entry in plan:
		var index: int = entry[0]
		var gesture: String = entry[1]
		if index >= cast.size():
			continue
		var actor := cast[index]
		var camp := actor.get_node("CampLife")
		for other in cast:
			other.get_node("CampLife")._stop()
			other.animate(0.016, 0)
		if not camp.start_gesture(gesture):
			check(false, "could not start %s for the capture" % gesture)
			continue
		camp.progress = 0.5
		if gesture == "look_around":
			camp.gstate["target_yaw"] = 0.55
			camp.gstate["target_pitch"] = -0.1
			camp.gstate["hold"] = 99.0
		if gesture == "tail_sway":
			camp.time = 0.7
		step_camp(camp, entry[2], actor)
		await frames(3)
		snap(dir, "camp_after_%s" % gesture)
	await frames(4)

func snap(dir: String, name: String) -> void:
	var img := root.get_viewport().get_texture().get_image()
	img.save_png(dir.path_join(name + ".png"))
	print("saved %s.png" % name)
