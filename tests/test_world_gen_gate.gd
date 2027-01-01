extends SceneTree
## Story 026 — pure frame-limit check of tools/world_gen_gate.gd (AC-1 + AC-2 helper).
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
