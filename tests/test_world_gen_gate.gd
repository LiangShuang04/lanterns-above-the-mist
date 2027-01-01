extends SceneTree
## Story 026 — pure frame-limit check of tools/world_gen_gate.gd (AC-1 + AC-2 helper).
## Story 027 — stuck tracker (AC-3) and flight obstacle steering choices (AC-2) helpers,
## stepped at fixed 60 Hz frames.
## * a 1592 ms sample set fails (worst frame and 1% low each named separately);
## * a clean sample set passes;
## * a run with only the 1% low under 45 fps reports only that limit, and worst == 50 ms fails;
## * headless smoke does not apply frame limits and says so;
## * wall_clock_now() returns epoch seconds + a millisecond UTC datetime string.
## Exit 0 all checks pass, 1 a check failed, 2 the gate script is missing.

const TIMEOUT := 60.0

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("test_world_gen_gate timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _samples(count: int, ms: float) -> Array:
	var out: Array = []
	for i in count:
		out.append(ms)
	return out

func _has_failure(failures_list: Array, needle: String) -> bool:
	for f in failures_list:
		if String(f).contains(needle):
			return true
	return false

func _run() -> void:
	var gate: GDScript = load("res://tools/world_gen_gate.gd") as GDScript
	if gate == null:
		print("NOT RUN: tools/world_gen_gate.gd missing")
		check(false, "tools/world_gen_gate.gd loads")
		print("Result: %d failure(s)" % failures)
		quit(2)
		return
	print("gate script loaded: %s" % gate.resource_path)

	print("== 1592 ms sample set (fly run) ==")
	var slow: Array = _samples(99, 16.0)
	slow.append(1592.0)
	var slow_verdict: Dictionary = gate.call("evaluate_frame_limits", slow, "fly run 1", "fly", false)
	var slow_list: Array = slow_verdict.get("failures", []) as Array
	check(bool(slow_verdict.get("applied", false)), "fly run 1 with a 1592 ms frame: frame limits applied")
	check(bool(slow_verdict.get("failed", false)), "fly run 1 with a 1592 ms frame: FAILS")
	check(slow_list.size() == 2, "both limits reported separately (%d failure(s): %s)" % [slow_list.size(), str(slow_list)])
	check(_has_failure(slow_list, "fly run 1") and _has_failure(slow_list, "worst frame 1592.00 ms") and _has_failure(slow_list, "50 ms"), "worst-frame failure names the run, the 1592 ms value and the 50 ms limit")
	check(_has_failure(slow_list, "fly run 1") and _has_failure(slow_list, "1% low") and _has_failure(slow_list, "45 fps"), "1% low failure names the run and the 45 fps limit")

	print("== clean sample set ==")
	var clean: Array = _samples(100, 16.0)
	var clean_verdict: Dictionary = gate.call("evaluate_frame_limits", clean, "fly run 2", "fly", false)
	check(bool(clean_verdict.get("applied", false)), "clean run: frame limits applied")
	check(not bool(clean_verdict.get("failed", true)), "clean run (16 ms frames, 1% low 62.5 fps): PASSES")
	check((clean_verdict.get("failures", []) as Array).is_empty(), "clean run reports no failures")

	print("== each limit on its own ==")
	var low_only: Array = _samples(99, 10.0)
	low_only.append(22.3)
	var low_verdict: Dictionary = gate.call("evaluate_frame_limits", low_only, "walk", "full", false)
	var low_list: Array = low_verdict.get("failures", []) as Array
	check(bool(low_verdict.get("applied", false)) and bool(low_verdict.get("failed", false)), "full-mode walk run with 1% low 44.8 fps: FAILS")
	check(low_list.size() == 1 and _has_failure(low_list, "walk") and _has_failure(low_list, "1% low"), "only the 1%% low limit fails (worst frame 22.3 ms is fine): %s" % str(low_list))
	var at_limit: Array = _samples(100, 50.0)
	var at_limit_verdict: Dictionary = gate.call("evaluate_frame_limits", at_limit, "fly", "full", false)
	check(bool(at_limit_verdict.get("failed", false)) and _has_failure(at_limit_verdict.get("failures", []) as Array, "worst frame 50.00 ms"), "a worst frame of exactly 50 ms fails (limit is >= 50 ms)")
	var ok_low: Array = _samples(99, 10.0)
	ok_low.append(22.0)
	var ok_low_verdict: Dictionary = gate.call("evaluate_frame_limits", ok_low, "walk", "full", false)
	check(not bool(ok_low_verdict.get("failed", true)), "1% low 45.5 fps with worst frame 22 ms passes in full mode")

	print("== full mode applies per run ==")
	var walk_verdict: Dictionary = gate.call("evaluate_frame_limits", slow, "walk", "full", false)
	var walk_list: Array = walk_verdict.get("failures", []) as Array
	check(bool(walk_verdict.get("applied", false)) and bool(walk_verdict.get("failed", false)), "full-mode walk run with a 1592 ms frame FAILS")
	check(_has_failure(walk_list, "walk") and not _has_failure(walk_list, "fly run"), "the walk failure is tagged walk, not a fly run: %s" % str(walk_list))

	print("== headless smoke does not apply frame limits ==")
	var smoke_verdict: Dictionary = gate.call("evaluate_frame_limits", slow, "fly", "smoke", true)
	var smoke_notes: Array = smoke_verdict.get("notes", []) as Array
	check(not bool(smoke_verdict.get("applied", true)), "headless smoke: frame limits not applied")
	check(not bool(smoke_verdict.get("failed", true)), "headless smoke with a 1592 ms frame does not fail the frame limits")
	check((smoke_verdict.get("failures", []) as Array).is_empty(), "headless smoke reports no frame-limit failures")
	check(smoke_notes.size() == 1 and String(smoke_notes[0]).contains("not applied") and String(smoke_notes[0]).contains("headless") and String(smoke_notes[0]).contains("smoke"), "headless smoke says the limits were not applied: %s" % str(smoke_notes))

	print("== stuck tracker: held in flight for 40 s (story 027 AC-3) ==")
	var hold_state := {}
	var hold_first_t := -1.0
	var hold_first_count := 0
	var hold_abort_t := -1.0
	var hold_abort_count := 0
	var hold_events := 0
	var hold_events_before_10 := 0
	var dt := 1.0 / 60.0
	for i in 2401:
		var t := float(i) * dt
		# hovering in place: 6 m vertical bob, no horizontal progress (as in the 6227a9c log)
		var pos := Vector3(-90.0, 72.0 + 3.0 * sin(t * 1.1), -831.2)
		var r: Dictionary = gate.call("stuck_track", hold_state, pos, t)
		if bool(r.get("event", false)):
			hold_events += 1
			if t < 10.0 - 0.001:
				hold_events_before_10 += 1
			if hold_first_t < 0.0:
				hold_first_t = t
				hold_first_count = int(r.get("count", 0))
		if bool(r.get("abort", false)) and hold_abort_t < 0.0:
			hold_abort_t = t
			hold_abort_count = int(r.get("count", 0))
	check(hold_events_before_10 == 0, "no stuck event before 10 s without 5 m horizontal progress")
	check(absf(hold_first_t - 10.0) <= dt * 1.5, "first stuck event fires at 10 s (%.3f s)" % hold_first_t)
	check(hold_first_count == 1, "first stuck event is count 1 (%d)" % hold_first_count)
	check(absf(hold_abort_t - 30.0) <= dt * 1.5, "leg aborts after 30 s stuck (abort at %.3f s)" % hold_abort_t)
	check(hold_abort_count == 3, "three stuck windows counted when aborting (count %d)" % hold_abort_count)
	check(hold_events == 4, "stuck keeps counting every 10 s after the abort point (events %d in 40 s)" % hold_events)

	print("== stuck tracker: normal flight clears the threshold ==")
	var move_state := {}
	var move_events := 0
	var move_aborted := false
	for i in 3600:
		var t := float(i) * dt
		# 1 m/s forward: 10 m each 10 s window (5 m every 5 s)
		var pos := Vector3(0.0, 50.0, -t)
		var r: Dictionary = gate.call("stuck_track", move_state, pos, t)
		if bool(r.get("event", false)):
			move_events += 1
		if bool(r.get("abort", false)):
			move_aborted = true
	check(move_events == 0, "60 s at 1 m/s: no stuck events (%d)" % move_events)
	check(not move_aborted, "60 s at 1 m/s: no abort")

	print("== stuck tracker: 0.4 m/s creeps 4 m per 10 s window but keeps moving ==")
	var creep_state := {}
	var creep_events := 0
	var creep_aborted := false
	for i in 3600:
		var t := float(i) * dt
		var pos := Vector3(0.4 * t, 50.0, 0.0)
		var r: Dictionary = gate.call("stuck_track", creep_state, pos, t)
		if bool(r.get("event", false)):
			creep_events += 1
		if bool(r.get("abort", false)):
			creep_aborted = true
	check(creep_events >= 2, "0.4 m/s: stuck events counted while below 5 m per 10 s (%d)" % creep_events)
	check(not creep_aborted, "0.4 m/s: never 30 s without 5 m progress, so no abort")

	print("== flight obstacle choice: over or around (story 027 AC-2) ==")
	var max_climb0 := float((gate.get_script_constant_map() as Dictionary).get("FLY_MAX_CLIMB_M", 12.0))
	check(String(gate.call("choose_over_or_around", true, max_climb0)) == "over", "low obstacle (climb %.0f m) with a clear path there: fly over" % max_climb0)
	check(String(gate.call("choose_over_or_around", true, max_climb0 + 4.0)) == "around", "obstacle taller than the climb limit (%.0f m): steer around" % (max_climb0 + 4.0))
	check(String(gate.call("choose_over_or_around", false, 5.0)) == "around", "low obstacle with the path above blocked: steer around")
	check(String(gate.call("choose_over_or_around", false, max_climb0 + 4.0)) == "around", "tall obstacle with the path above blocked: steer around")
	var wall_n := Vector3(-1.0, 0.0, 0.0)
	var slide_a: Vector2 = gate.call("wall_slide_steer", Vector2(1.0, 0.0), wall_n, Vector2.ZERO)
	var slide_b: Vector2 = gate.call("wall_slide_steer", Vector2(1.0, 0.0), wall_n, slide_a)
	check(absf(slide_a.length() - 1.0) < 0.001 and absf(slide_a.dot(Vector2(1.0, 0.0))) < 0.01, "head-on wall: slide steering is tangent to the wall normal (%s)" % str(slide_a))
	check(slide_a.distance_to(slide_b) < 0.001, "wall slide keeps the same side (hysteresis) (%s -> %s)" % [str(slide_a), str(slide_b)])
	var slide_c: Vector2 = gate.call("wall_slide_steer", Vector2(-0.2, -0.98), Vector3(0.0, 0.0, 1.0), Vector2.ZERO)
	check(slide_c.dot(Vector2(-0.2, -0.98)) > 0.1, "glancing wall contact slides toward the intended direction (%s)" % str(slide_c))
	var steer := Vector2(0.0, -1.0)
	var left := Vector2(-0.7, -0.7).normalized()
	var right := Vector2(0.7, -0.7).normalized()
	var sides: Array = [{"dir": left, "clear": 20.0}, {"dir": right, "clear": 5.0}, {"dir": Vector2(0.0, 1.0), "clear": 2.0}]
	var picked: Vector2 = gate.call("pick_side_steer", steer, sides, Vector2.ZERO)
	check(picked.distance_to(left) < 0.001, "picks the clearest side to go around (%s)" % str(picked))
	var sides_flip: Array = [{"dir": left, "clear": 19.5}, {"dir": right, "clear": 20.0}]
	var kept: Vector2 = gate.call("pick_side_steer", steer, sides_flip, left)
	check(kept.distance_to(left) < 0.001, "keeps the previous side when the other is only slightly clearer (hysteresis)")
	var other: Vector2 = gate.call("pick_side_steer", steer, sides_flip, Vector2.ZERO)
	check(other.distance_to(right) < 0.001, "with no previous side picks the clearest (%s)" % str(other))
	var sides_blocked: Array = [{"dir": right, "clear": 0.0}, {"dir": left, "clear": 0.0}]
	var none: Vector2 = gate.call("pick_side_steer", steer, sides_blocked, Vector2.ZERO)
	check(none.length() > 0.5, "even fully blocked it returns a unit steering direction (%s)" % str(none))

	print("== shape-cast probe and obstacle top (story 027 AC-2) ==")
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 1
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4.0, 40.0, 4.0)
	cs.shape = box
	cs.position = Vector3(0.0, 20.0, 0.0)
	body.add_child(cs)
	root.add_child(body)
	await physics_frame
	await physics_frame
	var low_body := StaticBody3D.new()
	low_body.collision_layer = 1
	var low_cs := CollisionShape3D.new()
	var low_box := BoxShape3D.new()
	low_box.size = Vector3(4.0, 4.0, 4.0)
	low_cs.shape = low_box
	low_cs.position = Vector3(8.0, 2.0, 0.0)
	low_body.add_child(low_cs)
	root.add_child(low_body)
	await physics_frame
	await physics_frame
	var space: PhysicsDirectSpaceState3D = root.world_3d.direct_space_state
	var probe_shape := CapsuleShape3D.new()
	probe_shape.radius = 0.5
	probe_shape.height = 1.8
	var hit_probe: Dictionary = gate.call("_shaped_probe", space, probe_shape, Vector3(0.0, 10.0, 5.0), Vector3(0.0, 0.0, -1.0), 30.0, [])
	check(bool(hit_probe.get("blocked", false)), "shape-cast 30 m at a 2 m half-depth tower: blocked")
	check(absf(float(hit_probe.get("distance", 0.0)) - 2.5) < 0.35, "capsule (r 0.5) stops at 2.5 m from the box face (%.2f m)" % float(hit_probe.get("distance", 0.0)))
	var max_climb := float((gate.get_script_constant_map() as Dictionary).get("FLY_MAX_CLIMB_M", 16.0))
	var high_from := Vector3(0.0, 10.0 + max_climb + 0.9, 5.0)
	var high_probe: Dictionary = gate.call("_shaped_probe", space, probe_shape, high_from, Vector3(0.0, 0.0, -1.0), 30.0, [])
	check(bool(high_probe.get("blocked", false)), "the same cast above a 40 m tower is still blocked at +16 m")
	var low_from := Vector3(8.0, 4.0 + max_climb + 0.9, 5.0)
	var low_probe: Dictionary = gate.call("_shaped_probe", space, probe_shape, low_from, Vector3(0.0, 0.0, -1.0), 30.0, [])
	check(not bool(low_probe.get("blocked", true)), "the same cast above a 4 m box (a low ruin/rock) is clear")
	var miss_probe: Dictionary = gate.call("_shaped_probe", space, probe_shape, Vector3(10.0, 10.0, 5.0), Vector3(0.0, 0.0, -1.0), 30.0, [])
	check(not bool(miss_probe.get("blocked", true)) and absf(float(miss_probe.get("distance", 0.0)) - 30.0) < 0.001, "clear path reports the full 30 m")

	print("== wall clock with milliseconds ==")
	var wall: Dictionary = gate.call("wall_clock_now")
	var unix_s := float(wall.get("wall_unix_s", 0.0))
	var unix_ms := int(wall.get("wall_unix_ms", 0))
	var stamp := String(wall.get("wall_datetime", ""))
	check(unix_s > 1700000000.0, "wall_unix_s is a current UNIX time in seconds (%.3f)" % unix_s)
	check(absf(float(unix_ms) - unix_s * 1000.0) <= 2.0, "wall_unix_ms matches wall_unix_s in milliseconds (%d ms)" % unix_ms)
	check(stamp.length() == 24 and stamp.ends_with("Z") and stamp[19] == "." and stamp.substr(20, 3).is_valid_int(), "wall_datetime is a UTC datetime string with milliseconds: %s" % stamp)
	var wall2: Dictionary = gate.call("wall_clock_now")
	check(int(wall2.get("wall_unix_ms", 0)) >= unix_ms, "two wall clock reads are monotonic")

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
