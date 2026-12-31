extends SceneTree
## One-command world performance gate (story 023):
##   godot --path . --script res://tools/world_gen_gate.gd -- <out.json> [smoke]
## full (default): 1920x1080 window windowed; 3 km physical walk then 3 km sword
##   flight on scenes/world_gen/prototype.tscn; writes fps min / average / 1% low,
##   worst frame ms, static memory + VRAM start/peak/end, fall/hole/void counts to
##   out.json and prints a 10-line summary. Exits non-zero when a leg misses 3 km.
## smoke: short headless canary (< 90 s), every required JSON field present, frames
##   marked headless. A missing field fails.
## Movement, route planning and obstacle handling are the same as
## tools/world_gen_walk.gd (copied helpers, that file is not edited). Exit:
## 0 every check passed, 1 a check failed, 2 bad arguments or core files missing.

const TIMEOUT_SMOKE_S := 85.0
const TIMEOUT_FULL_S := 1470.0
const TARGET_M := 3000.0
const SMOKE_TARGET_M := 120.0
const LEG_CAP_FULL_S := 690.0
const LEG_CAP_SMOKE_S := 36.0
const WINDOW_SIZE := Vector2i(1920, 1080)
const WARMUP_FRAMES_FULL := 300
const WARMUP_FRAMES_SMOKE := 20

const REQUIRED_FIELDS := [
	"tool", "mode", "headless", "window_size", "target_m", "seconds_total", "pid", "hardware",
	"legs.walk.walking", "legs.walk.target_m", "legs.walk.capped", "legs.walk.reached",
	"legs.walk.displacement", "legs.walk.path_length", "legs.walk.seconds",
	"legs.walk.falls", "legs.walk.holes", "legs.walk.voids",
	"legs.walk.stuck", "legs.walk.teleports", "legs.walk.deaths", "legs.walk.detours",
	"legs.walk.frame_samples", "legs.walk.frame_avg_ms", "legs.walk.frame_worst_ms",
	"legs.walk.frame_p99_ms", "legs.walk.fps_avg", "legs.walk.fps_min", "legs.walk.fps_low_1pct",
	"legs.walk.mem_series", "legs.walk.altitude_min", "legs.walk.altitude_max",
	"legs.fly.walking", "legs.fly.target_m", "legs.fly.capped", "legs.fly.reached",
	"legs.fly.displacement", "legs.fly.path_length", "legs.fly.seconds",
	"legs.fly.falls", "legs.fly.holes", "legs.fly.voids",
	"legs.fly.stuck", "legs.fly.teleports", "legs.fly.deaths", "legs.fly.detours",
	"legs.fly.frame_samples", "legs.fly.frame_avg_ms", "legs.fly.frame_worst_ms",
	"legs.fly.frame_p99_ms", "legs.fly.fps_avg", "legs.fly.fps_min", "legs.fly.fps_low_1pct",
	"legs.fly.mem_series", "legs.fly.altitude_min", "legs.fly.altitude_max",
	"fps.average", "fps.min", "fps.low_1pct",
	"frame_ms.avg", "frame_ms.worst", "frame_ms.p95", "frame_ms.p99",
	"frame_ms.samples", "frame_ms.headless",
	"memory.static_start_bytes", "memory.static_peak_bytes", "memory.static_end_bytes",
	"memory.vram_start_bytes", "memory.vram_peak_bytes", "memory.vram_end_bytes",
	"falls", "holes", "voids", "failures", "passed",
]

var failures: Array[String] = []
var _timed_out := false

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures.append(message)

func _frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out_path: String = args[0] if args.size() > 0 else "user://world_gen_gate_%d.json" % Time.get_ticks_usec()
	var mode: String = args[1] if args.size() > 1 else "full"
	if mode != "full" and mode != "smoke":
		print("usage: godot --path . --script res://tools/world_gen_gate.gd -- <out.json> [smoke]")
		print("bad mode '%s' (expected smoke or full)" % mode)
		quit(2)
		return
	var smoke := mode == "smoke"
	create_timer(TIMEOUT_SMOKE_S if smoke else TIMEOUT_FULL_S).timeout.connect(func():
		if not _timed_out:
			_timed_out = true
			push_error("world_gen_gate timed out (mode %s)" % mode)
			quit(1)
	)
	var run_started := Time.get_ticks_usec()
	print("hardware: %s" % WorldGenNavigationProbe.hardware_report())
	print("pid %d — sample RSS externally with: ps -p %d -o rss=" % [OS.get_process_id(), OS.get_process_id()])
	var core := WorldGenNavigationProbe.core_files()
	print("core files: %s, mode: %s, out: %s" % [core, mode, out_path])
	if not core.ground or not core.prototype:
		print("NOT RUN: world_gen_gate needs scripts/world_gen/ground.gd + scenes/world_gen/prototype.tscn")
		print("Result: 0 failure(s), blocked (exit 2)")
		quit(2)
		return

	var headless := DisplayServer.get_name().to_lower().contains("headless")
	var window_requested: Array = [WINDOW_SIZE.x, WINDOW_SIZE.y]
	var window_actual: Array = [0, 0]
	if not headless:
		DisplayServer.window_set_size(WINDOW_SIZE)
		await process_frame
		var ws := DisplayServer.window_get_size()
		window_actual = [ws.x, ws.y]
	else:
		window_actual = [0, 0]
	print("display: headless=%s window requested %dx%d actual %dx%d" % [headless, WINDOW_SIZE.x, WINDOW_SIZE.y, int(window_actual[0]), int(window_actual[1])])

	var proto: PackedScene = load(WorldGenNavigationProbe.CORE_PROTOTYPE)
	var scene := proto.instantiate()
	root.add_child(scene)
	await _frames(60)
	var ground := scene.get_node("Ground")
	var player := scene.get_node("Player") as CharacterBody3D
	if ground == null or player == null:
		check(false, "prototype exposes Ground and the real Player")
		quit(1)
		return
	var ready_frames := 1800 if not headless else 200000
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, player.global_position, ready_frames)
	print("ground ready at player: %s after %d frames (%.0f ms)" % [ready.ready, ready.frames, ready.ms])
	if not ready.ready:
		check(false, "ground collision ready at the player's spawn")
		quit(1)
		return
	for i in 240:
		await _frames(1)
		if player.is_on_floor() and player.is_physics_processing():
			break
	print("player settled: on_floor=%s at %s" % [player.is_on_floor(), player.global_position])
	check(player.is_on_floor(), "the player is simulated and on the terrain before any leg")

	var target := SMOKE_TARGET_M if smoke else TARGET_M
	var cap_seconds := LEG_CAP_SMOKE_S if smoke else LEG_CAP_FULL_S
	var warmup := WARMUP_FRAMES_SMOKE if smoke else WARMUP_FRAMES_FULL
	var mem_start := WorldGenNavigationProbe.memory_report()
	var all_samples: Array = []

	# --- walk leg -----------------------------------------------------------------
	var walk_stats := await _travel_leg(scene, ground, player, target, cap_seconds, true, warmup, smoke)
	_report_leg("walk", walk_stats, target, smoke)
	all_samples.append_array(walk_stats.frame_series as Array)

	# --- fly leg: back to spawn (labelled setup), mount, fly physically -----------
	var fly_stats := _empty_leg(false, target)
	var mounted := false
	if not _timed_out:
		var old_pos: Vector3 = player.global_position
		print("  fly leg setup: teleport (labelled) from %s back to the spawn" % old_pos)
		player.set_physics_process(false)
		player.velocity = Vector3.ZERO
		player.global_position = Vector3(0.0, float(ground.call("query_height", 0.0, 0.0)) + 2.0, 0.0)
		await _frames(2)
		var spawn_surface := Vector3(0.0, float(ground.call("query_height", 0.0, 0.0)), 0.0)
		var spawn_ready := await WorldGenNavigationProbe.await_ready(self, ground, spawn_surface, ready_frames)
		await _frames(10)
		print("  fly leg setup: ground re-streamed at spawn ready=%s after %d frames" % [spawn_ready.ready, spawn_ready.frames])
		player.global_position = Vector3(0.0, float(ground.call("query_height", 0.0, 0.0)) + 0.15, 0.0)
		player.velocity = Vector3.ZERO
		player.set_physics_process(true)
		for i in 240:
			await _frames(1)
			if player.is_on_floor() and String(player.get("state")) not in ["ragdoll", "climb"]:
				break
		print("  fly leg setup: player on_floor=%s state=%s at %s" % [player.is_on_floor(), player.get("state"), player.global_position])
		var flight_node := _flight_node(player)
		var wall_limit_text := "missing"
		var ceiling_text := "missing"
		if flight_node != null:
			wall_limit_text = str(flight_node.get("wall_limit"))
			ceiling_text = str(flight_node.get("ceiling"))
		print("  flight node bounds: wall_limit=%s m, ceiling=%s m above ground" % [wall_limit_text, ceiling_text])
		mounted = await _mount_flight(player)
		check(mounted, "the sword flight mounted (SwordFlight.active true after the fly action; bounds wall=%s ceiling=%s)" % [wall_limit_text, ceiling_text])
		if mounted and not _timed_out:
			fly_stats = await _travel_leg(scene, ground, player, target, cap_seconds, false, warmup, smoke)
			_report_leg("fly", fly_stats, target, smoke)
			all_samples.append_array(fly_stats.frame_series as Array)
			await _dismount_flight(player)
		elif mounted:
			await _dismount_flight(player)
	else:
		print("  fly leg skipped (global timeout)")
	var mem_end := WorldGenNavigationProbe.memory_report()
	var total_seconds := float(Time.get_ticks_usec() - run_started) / 1e6

	# --- aggregate frame timing over both legs ------------------------------------
	var overall := _frame_stats(all_samples)
	var overall_public := overall.duplicate()
	overall_public.erase("low_1pct_ms")
	overall_public["headless"] = headless
	overall_public["warmup_frames"] = warmup
	if headless:
		overall_public["note"] = "headless display: frame timing is not representative of a windowed GPU run"

	# --- memory start / peak / end ------------------------------------------------
	var peak_static := float(mem_start.get("memory_static", 0.0))
	var peak_vram := float(mem_start.get("vram_bytes", 0.0))
	for leg_stats in [walk_stats, fly_stats]:
		for entry in (leg_stats.mem_series as Array):
			if entry is Dictionary:
				var m: Dictionary = entry.get("memory", {})
				peak_static = maxf(peak_static, float(m.get("memory_static", 0.0)))
				peak_vram = maxf(peak_vram, float(m.get("vram_bytes", 0.0)))
	peak_static = maxf(peak_static, float(mem_end.get("memory_static", 0.0)))
	peak_vram = maxf(peak_vram, float(mem_end.get("vram_bytes", 0.0)))
	var memory := {
		"static_start_bytes": float(mem_start.get("memory_static", 0.0)),
		"static_peak_bytes": peak_static,
		"static_end_bytes": float(mem_end.get("memory_static", 0.0)),
		"vram_start_bytes": float(mem_start.get("vram_bytes", 0.0)),
		"vram_peak_bytes": peak_vram,
		"vram_end_bytes": float(mem_end.get("vram_bytes", 0.0)),
	}

	var falls_total := int(walk_stats.falls) + int(fly_stats.falls)
	var holes_total := int(walk_stats.holes) + int(fly_stats.holes)
	var voids_total := int(walk_stats.voids) + int(fly_stats.voids)

	var walk_public := _leg_public(walk_stats)
	var fly_public := _leg_public(fly_stats)
	var result := {
		"tool": "world_gen_gate",
		"mode": mode,
		"headless": headless,
		"window_size": {"requested": window_requested, "actual": window_actual},
		"target_m": target,
		"seconds_total": total_seconds,
		"pid": OS.get_process_id(),
		"hardware": WorldGenNavigationProbe.hardware_report(),
		"legs": {"walk": walk_public, "fly": fly_public},
		"fly_mounted": mounted,
		"fps": {
			"average": float(overall.get("avg_fps", 0.0)),
			"min": float(overall.get("min_fps", 0.0)),
			"low_1pct": float(overall.get("low_1pct_fps", 0.0)),
		},
		"frame_ms": overall_public,
		"memory": memory,
		"falls": falls_total,
		"holes": holes_total,
		"voids": voids_total,
		"failures": [],
		"passed": false,
	}

	# --- checks -------------------------------------------------------------------
	if not smoke:
		check(float(walk_stats.displacement) >= TARGET_M, "walk reached the %.0f m straight-line target (measured %.1f m, %s)" % [TARGET_M, float(walk_stats.displacement), "TIME CAP" if walk_stats.capped else "target reached"])
		check(float(fly_stats.displacement) >= TARGET_M, "fly reached the %.0f m straight-line target (measured %.1f m, %s)" % [TARGET_M, float(fly_stats.displacement), "TIME CAP" if fly_stats.capped else "target reached"])
		check(int(walk_stats.teleports) == 0, "walk: no position jumps > 2 m (%d teleports)" % int(walk_stats.teleports))
		check(int(walk_stats.deaths) == 0, "walk: no deaths (%d)" % int(walk_stats.deaths))
		check(int(walk_stats.stuck) == 0, "walk: no stuck events (%d)" % int(walk_stats.stuck))
		check(int(fly_stats.teleports) == 0, "fly: no position jumps > 2 m (%d)" % int(fly_stats.teleports))
		check(int(fly_stats.deaths) == 0, "fly: no deaths (%d)" % int(fly_stats.deaths))
		check(float(fly_stats.altitude_min) > -3.0, "fly stayed above the terrain band (min altitude offset %.2f m)" % float(fly_stats.altitude_min))
	check(int(overall_public.get("samples", 0)) > 0, "frame timing measured (%d samples after %d warmup%s)" % [int(overall_public.get("samples", 0)), warmup, ", headless" if headless else ""])
	check((walk_stats.mem_series as Array).size() >= 1 and (fly_stats.mem_series as Array).size() >= 1, "memory time series recorded (walk %d, fly %d samples)" % [(walk_stats.mem_series as Array).size(), (fly_stats.mem_series as Array).size()])

	var missing := _missing_fields(result, REQUIRED_FIELDS)
	check(missing.is_empty(), "all %d required fields present in the result%s" % [REQUIRED_FIELDS.size(), "" if missing.is_empty() else " (missing: %s)" % ", ".join(missing)])

	result["failures"] = failures.duplicate()
	result["passed"] = failures.is_empty()
	var out := FileAccess.open(out_path, FileAccess.WRITE)
	if out == null:
		check(false, "could not open %s for writing (error %d)" % [out_path, FileAccess.get_open_error()])
		result["failures"] = failures.duplicate()
		result["passed"] = false
	else:
		out.store_string(JSON.stringify(result, "  "))
		out.close()
		print("results persisted to %s" % out_path)

	scene.queue_free()
	await _frames(3)
	_print_summary(mode, headless, window_actual, target, total_seconds, walk_public, fly_public, mounted, result, out_path)
	quit(0 if failures.is_empty() else 1)

func _print_summary(mode: String, headless: bool, window_actual: Array, target: float, total_seconds: float, walk: Dictionary, fly: Dictionary, mounted: bool, result: Dictionary, out_path: String) -> void:
	var fps: Dictionary = result.fps
	var fm: Dictionary = result.frame_ms
	var mem: Dictionary = result.memory
	print("1/10 gate: mode=%s headless=%s window=%dx%d target=%.0f m total=%.1f s passed=%s" % [mode, headless, int(window_actual[0]), int(window_actual[1]), target, total_seconds, result.passed])
	print("2/10 walk: displacement=%.1f m reached=%s capped=%s seconds=%.1f path=%.1f m falls=%d holes=%d voids=%d stuck=%d detours=%d teleports=%d deaths=%d" % [float(walk.displacement), walk.reached, walk.capped, float(walk.seconds), float(walk.path_length), int(walk.falls), int(walk.holes), int(walk.voids), int(walk.stuck), int(walk.detours), int(walk.teleports), int(walk.deaths)])
	print("3/10 fly: displacement=%.1f m reached=%s capped=%s seconds=%.1f path=%.1f m mounted=%s falls=%d holes=%d voids=%d teleports=%d deaths=%d min_alt=%.2f m" % [float(fly.displacement), fly.reached, fly.capped, float(fly.seconds), float(fly.path_length), mounted, int(fly.falls), int(fly.holes), int(fly.voids), int(fly.teleports), int(fly.deaths), float(fly.altitude_min)])
	print("4/10 fps: average=%.1f min=%.1f 1%%_low=%.1f (samples=%d, headless=%s)" % [float(fps.average), float(fps.min), float(fps.low_1pct), int(fm.samples), headless])
	print("5/10 frames: avg=%.2f ms worst=%.2f ms p95=%.2f ms p99=%.2f ms" % [float(fm.avg), float(fm.worst), float(fm.p95), float(fm.p99)])
	print("6/10 static memory: start=%.1f MB peak=%.1f MB end=%.1f MB" % [float(mem.static_start_bytes) / 1e6, float(mem.static_peak_bytes) / 1e6, float(mem.static_end_bytes) / 1e6])
	print("7/10 vram: start=%.1f MB peak=%.1f MB end=%.1f MB" % [float(mem.vram_start_bytes) / 1e6, float(mem.vram_peak_bytes) / 1e6, float(mem.vram_end_bytes) / 1e6])
	print("8/10 terrain issues: falls=%d holes=%d voids=%d" % [int(result.falls), int(result.holes), int(result.voids)])
	print("9/10 schema: %d required fields checked, missing=%d" % [REQUIRED_FIELDS.size(), _missing_fields(result, REQUIRED_FIELDS).size()])
	print("10/10 result: %s, %d failure(s), exit %d, json=%s" % ["PASS" if failures.is_empty() else "FAIL", failures.size(), 0 if failures.is_empty() else 1, out_path])

func _empty_leg(walking: bool, target: float) -> Dictionary:
	return {
		"walking": walking, "target_m": target, "capped": true, "reached": false,
		"displacement": 0.0, "path_length": 0.0, "seconds": 0.0,
		"falls": 0, "holes": 0, "voids": 0, "stuck": 0, "teleports": 0, "deaths": 0,
		"detours": 0, "detour_events": [],
		"frame_samples": 0, "frame_avg_ms": 0.0, "frame_worst_ms": 0.0,
		"frame_p95_ms": 0.0, "frame_p99_ms": 0.0,
		"fps_avg": 0.0, "fps_min": 0.0, "fps_low_1pct": 0.0,
		"frame_series": [], "mem_series": [], "mem_start": {}, "mem_end": {},
		"altitude_min": 1e9, "altitude_max": -1e9,
		"fall_events": [], "hole_events": [], "stuck_events": [], "teleport_events": [],
	}

func _leg_public(stats: Dictionary) -> Dictionary:
	var out := stats.duplicate(true)
	out.erase("frame_series")
	return out

func _field_present(data: Dictionary, path: String) -> bool:
	var parts := path.split(".")
	var current: Variant = data
	for part in parts:
		if not (current is Dictionary):
			return false
		var d: Dictionary = current
		if not d.has(part):
			return false
		current = d[part]
	return current != null

func _missing_fields(data: Dictionary, paths: Array) -> Array:
	var out: Array = []
	for path in paths:
		if not _field_present(data, String(path)):
			out.append(String(path))
	return out

func _frame_stats(samples: Array) -> Dictionary:
	if samples.is_empty():
		return {"samples": 0, "avg": 0.0, "worst": 0.0, "p95": 0.0, "p99": 0.0, "avg_fps": 0.0, "min_fps": 0.0, "low_1pct_ms": 0.0, "low_1pct_fps": 0.0}
	var sorted: Array = samples.duplicate()
	sorted.sort()
	var n := sorted.size()
	var total := 0.0
	for s in sorted:
		total += float(s)
	var avg_ms := total / float(n)
	var worst_ms := float(sorted[n - 1])
	var p95_ms := float(sorted[clampi(int(floor(float(n) * 0.95)), 0, n - 1)])
	var p99_ms := float(sorted[clampi(int(floor(float(n) * 0.99)), 0, n - 1)])
	## 1% low: average frame time of the slowest 1% of frames, converted to fps.
	var low_count := maxi(1, int(ceil(float(n) * 0.01)))
	var low_total := 0.0
	for i in low_count:
		low_total += float(sorted[n - 1 - i])
	var low_1pct_ms := low_total / float(low_count)
	return {
		"samples": n,
		"avg": avg_ms,
		"worst": worst_ms,
		"p95": p95_ms,
		"p99": p99_ms,
		"avg_fps": (1000.0 / avg_ms) if avg_ms > 0.0 else 0.0,
		"min_fps": (1000.0 / worst_ms) if worst_ms > 0.0 else 0.0,
		"low_1pct_ms": low_1pct_ms,
		"low_1pct_fps": (1000.0 / low_1pct_ms) if low_1pct_ms > 0.0 else 0.0,
	}

func _side_step_action(player: CharacterBody3D, side_sign: float) -> String:
	var space := player.get_world_3d().direct_space_state
	var origin := player.global_position + Vector3.UP * 0.8
	for s in [side_sign, -side_sign]:
		var dir := Vector3(s, 0.0, 0.0)
		var q := PhysicsRayQueryParameters3D.create(origin, origin + dir * 4.0)
		q.exclude = [player.get_rid()]
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			return "move_right" if s > 0.0 else "move_left"
	return "move_right" if side_sign > 0.0 else "move_left"

func _flight_node(player: CharacterBody3D) -> Node:
	var f = player.get("flight")
	if f is Node:
		return f
	return player.get_node_or_null("SwordFlight")

func _mount_flight(player: CharacterBody3D) -> bool:
	var flight := _flight_node(player)
	if flight == null:
		print("no SwordFlight node on the player")
		return false
	if String(player.get("state")) == "ragdoll":
		player.call("set_ragdoll", false)
		await _frames(20)
	Input.action_press("fly")
	await _frames(1)
	Input.action_release("fly")
	for i in 60:
		if bool(flight.get("active")):
			break
		await _frames(1)
	var active := bool(flight.get("active"))
	if not active:
		var blocked := false
		if player.has_method("action_blocked"):
			blocked = bool(player.call("action_blocked", "fly"))
		print("  mount debug: active=%s state=%s on_floor=%s physics=%s action_blocked(fly)=%s ui_blocked=%s" % [active, player.get("state"), player.is_on_floor(), player.is_physics_processing(), blocked, str(player.get("ui_blocked_actions"))])
	return active

func _dismount_flight(player: CharacterBody3D) -> void:
	var flight := _flight_node(player)
	if flight != null and bool(flight.get("active")):
		flight.call("dismount", "gate_done")
		await _frames(20)

## Terrain-aware walking route over the ground's analytic slopes (built-in AStarGrid2D,
## 8 m cells, slope <= 41 degrees). Same planner as tools/world_gen_walk.gd; the
## probe still walks physically with input actions.
func _plan_route(ground: Node, start: Vector3, goal: Vector3, smoke: bool) -> Array:
	var route: Array = []
	if not ground.has_method("base_normal_at"):
		return route
	var step := 8.0
	var target_vec := Vector2(goal.x, goal.z)
	var start_vec := Vector2(start.x, start.z)
	var margin := 160.0 if smoke else 520.0
	var min_x := minf(start_vec.x, target_vec.x) - margin
	var max_x := maxf(start_vec.x, target_vec.x) + margin
	var min_z := minf(start_vec.y, target_vec.y) - (40.0 if smoke else 140.0)
	var max_z := maxf(start_vec.y, target_vec.y) + (40.0 if smoke else 60.0)
	var cols := int((max_x - min_x) / step) + 1
	var rows := int((max_z - min_z) / step) + 1
	var astar := AStarGrid2D.new()
	astar.region = Rect2i(0, 0, cols, rows)
	astar.cell_size = Vector2(step, step)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.update()
	var max_slope := 41.0
	for cz in rows:
		var z := min_z + float(cz) * step
		for cx in cols:
			var x := min_x + float(cx) * step
			var n: Vector3 = ground.call("base_normal_at", x, z)
			var slope_deg := rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))
			if slope_deg > max_slope:
				astar.set_point_solid(Vector2i(cx, cz), true)
	var sc := Vector2i(clampi(int(round((start_vec.x - min_x) / step)), 0, cols - 1), clampi(int(round((start_vec.y - min_z) / step)), 0, rows - 1))
	var gc := Vector2i(clampi(int(round((target_vec.x - min_x) / step)), 0, cols - 1), clampi(int(round((target_vec.y - min_z) / step)), 0, rows - 1))
	astar.set_point_solid(sc, false)
	astar.set_point_solid(gc, false)
	var ids := astar.get_id_path(sc, gc)
	for i in ids.size():
		if i == 0:
			continue
		var id: Vector2i = ids[i]
		route.append(Vector2(min_x + float(id.x) * step, min_z + float(id.y) * step))
	if not route.is_empty():
		route[route.size() - 1] = target_vec
	return route

func _apply_move_actions(state: Dictionary, forward: bool, back: bool, left: bool, right: bool, sprint: bool) -> void:
	var wanted := {
		"move_forward": forward,
		"move_back": back,
		"move_left": left,
		"move_right": right,
		"sprint": sprint,
	}
	for action in wanted:
		var want := bool(wanted[action])
		if want and not bool(state.get(action, false)):
			Input.action_press(action)
			state[action] = true
		elif not want and bool(state.get(action, false)):
			Input.action_release(action)
			state[action] = false

func _travel_leg(scene: Node, ground: Node, player: CharacterBody3D, target: float, cap_seconds: float, walking: bool, warmup: int, smoke: bool) -> Dictionary:
	var stats := _empty_leg(walking, target)
	var leg_start := player.global_position
	var yaw := 0.0
	var rig := player.get_node_or_null("CameraRig")
	if rig != null and rig.has_method("get_yaw"):
		yaw = float(rig.call("get_yaw"))
	var forward := Vector3(0.0, 0.0, -1.0).rotated(Vector3.UP, yaw)
	var goal := leg_start + forward * target
	var route: Array = _plan_route(ground, leg_start, goal, smoke)
	var route_len := 0.0
	var prev := Vector2(leg_start.x, leg_start.z)
	for wp in route:
		route_len += prev.distance_to(wp)
		prev = wp
	print("  leg planning: %d waypoints, route %.1f m over walkable slopes (<=41 deg, 8 m grid), straight target %.0f m to (%.0f, %.0f)%s" % [route.size(), route_len, target, goal.x, goal.z, "" if not route.is_empty() else " — NO ROUTE, steering straight"])
	var wp_idx := 0
	var act := {}
	var flight: Node = null if walking else _flight_node(player)
	var fly_jump_held := false
	var frame_data := {"samples": [], "stop": false, "warmup": warmup, "skipped": 0, "last": 0}
	var sampler_node := FrameSampler.new()
	sampler_node.frame_data = frame_data
	root.add_child(sampler_node)
	var space := root.get_world_3d().direct_space_state
	var vitals := root.get_node_or_null("Vitals")
	var last_pos := player.global_position
	var last_y := player.global_position.y
	var fall_cooldown := 0
	var stuck_frames := 0
	var last_stuck_event := -10000
	var detour_count := 0
	var maneuver_phase := ""
	var maneuver_timer := 0
	var maneuver_side_action := ""
	var maneuver_event: Dictionary = {}
	var maneuver_jump_hold := 0
	var maneuver_start_pos := Vector3.ZERO
	var last_maneuver_start := -10000.0
	var sidestep_sign := 1.0
	var sidestep_still := 0
	var started := Time.get_ticks_usec()
	var max_seconds := cap_seconds
	var mem_started := Time.get_ticks_usec()
	stats.mem_start = WorldGenNavigationProbe.memory_report()
	if not walking:
		print("  fly leg inputs: steer along the walking route, move_forward + sprint (boost) + jump (climb) while airborne; on foot after landing: jump/mantle + sidestep detours")
	var frame := 0
	var distance := 0.0
	while not _timed_out:
		await physics_frame
		frame += 1
		var elapsed := (Time.get_ticks_usec() - started) / 1e6
		var pos := player.global_position
		var delta := pos - last_pos
		var flat_delta := Vector2(delta.x, delta.z).length()
		distance += flat_delta
		var displacement := player.global_position.distance_to(leg_start)
		stats.displacement = displacement
		stats.path_length = distance
		var flying := (not walking) and flight != null and is_instance_valid(flight) and bool(flight.get("active"))
		var grounded := walking or not flying
		if delta.length() > 2.0:
			stats.teleports = int(stats.teleports) + 1
			(stats.teleport_events as Array).append({"t": elapsed, "jump": delta.length(), "at": [pos.x, pos.y, pos.z]})
			print("  teleport-like jump %.2f m at %s (t=%.1f s)" % [delta.length(), pos, elapsed])
		if flying and not fly_jump_held:
			Input.action_press("jump")
			fly_jump_held = true
		elif not flying and fly_jump_held:
			if maneuver_jump_hold <= 0:
				Input.action_release("jump")
			fly_jump_held = false
		if grounded:
			if fall_cooldown > 0:
				fall_cooldown -= 1
			if last_y - pos.y > 0.4 and not player.is_on_floor() and fall_cooldown == 0:
				stats.falls = int(stats.falls) + 1
				fall_cooldown = 60
				(stats.fall_events as Array).append({"t": elapsed, "drop": last_y - pos.y, "at": [pos.x, pos.y, pos.z]})
				print("  fall event: dropped %.2f m at %s (t=%.1f s)" % [last_y - pos.y, pos, elapsed])
			if frame % 20 == 0 and player.is_on_floor():
				var query := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.5, pos - Vector3.UP * 60.0)
				query.exclude = [player.get_rid()]
				var hit := space.intersect_ray(query)
				if hit.is_empty():
					stats.voids = int(stats.voids) + 1
					(stats.hole_events as Array).append({"t": elapsed, "kind": "void", "at": [pos.x, pos.y, pos.z]})
					print("  void under the player at %s (t=%.1f s)" % [pos, elapsed])
				elif pos.y - (hit.position as Vector3).y > 1.5:
					stats.holes = int(stats.holes) + 1
					(stats.hole_events as Array).append({"t": elapsed, "kind": "hole", "gap": pos.y - (hit.position as Vector3).y, "at": [pos.x, pos.y, pos.z]})
					print("  hole: %.2f m gap under the feet at %s (t=%.1f s)" % [pos.y - (hit.position as Vector3).y, pos, elapsed])
		else:
			if frame % 30 == 0:
				var g: float = float(ground.call("query_height", pos.x, pos.z))
				stats.altitude_min = minf(float(stats.altitude_min), pos.y - g)
				stats.altitude_max = maxf(float(stats.altitude_max), pos.y - g)
			if frame % 300 == 0 and elapsed > 1.0:
				print("  fly dbg t=%.0f: pos=(%.1f, %.1f, %.1f) state=%s active=%s vel=%s" % [elapsed, pos.x, pos.y, pos.z, player.get("state"), flying, player.velocity])
		if grounded and maneuver_phase == "sidestep":
			pass
		else:
			var steer := Vector2(forward.x, forward.z)
			if not route.is_empty():
				if wp_idx >= route.size():
					wp_idx = route.size() - 1
				var wp: Vector2 = route[wp_idx]
				var to := wp - Vector2(pos.x, pos.z)
				while wp_idx < route.size() - 1 and to.length() < 5.0:
					wp_idx += 1
					wp = route[wp_idx]
					to = wp - Vector2(pos.x, pos.z)
				if to.length() > 0.05:
					steer = to.normalized()
			_apply_move_actions(act,
				steer.y < -0.38, steer.y > 0.38, steer.x < -0.38, steer.x > 0.38,
				flying)
		if grounded:
			if maneuver_jump_hold > 0:
				maneuver_jump_hold -= 1
				if maneuver_jump_hold == 0:
					Input.action_release("jump")
			if maneuver_phase == "jump":
				maneuver_timer -= 1
				var pstate := String(player.get("state"))
				if pstate == "climb":
					maneuver_event["outcome"] = "mantle"
					maneuver_timer = maxi(maneuver_timer, 90)
				elif pos.y - maneuver_start_pos.y > 0.3 and maneuver_event.get("outcome", "") == "jumping":
					maneuver_event["outcome"] = "jumped"
				if maneuver_timer <= 0 and pstate != "climb":
					if flat_delta < 0.02:
						sidestep_sign = -sidestep_sign
						maneuver_side_action = _side_step_action(player, sidestep_sign)
						_apply_move_actions(act, false, false, maneuver_side_action == "move_left", maneuver_side_action == "move_right", false)
						maneuver_phase = "sidestep"
						maneuver_timer = 60
						sidestep_still = 0
						maneuver_event["side"] = maneuver_side_action
						maneuver_event["outcome"] = "sidestep"
						print("  detour #%d: sidestep with %s at %s (t=%.1f s)" % [detour_count, maneuver_side_action, pos, elapsed])
					else:
						maneuver_phase = ""
			elif maneuver_phase == "sidestep":
				maneuver_timer -= 1
				if flat_delta < 0.002:
					sidestep_still += 1
				else:
					sidestep_still = 0
				if maneuver_timer <= 0 or sidestep_still >= 60:
					_apply_move_actions(act, false, false, false, false, false)
					maneuver_side_action = ""
					maneuver_phase = ""
					print("  detour #%d: sidestep done at %s (t=%.1f s), continuing toward the route" % [detour_count, pos, elapsed])
			if flat_delta < 0.002 and frame > 120 and maneuver_phase == "":
				stuck_frames += 1
				if stuck_frames >= 30 and elapsed - last_maneuver_start > 1.2:
					detour_count += 1
					stats.detours = detour_count
					last_maneuver_start = elapsed
					maneuver_start_pos = pos
					maneuver_event = {"t": elapsed, "attempt": detour_count, "at": [pos.x, pos.y, pos.z], "jump": true, "outcome": "jumping", "side": ""}
					(stats.detour_events as Array).append(maneuver_event)
					Input.action_press("jump")
					maneuver_jump_hold = 2
					maneuver_phase = "jump"
					maneuver_timer = 28
					print("  detour #%d: jump/mantle attempt at %s (t=%.1f s)" % [detour_count, pos, elapsed])
				if stuck_frames >= 120 and elapsed - float(last_stuck_event) > 10.0:
					last_stuck_event = elapsed
					stats.stuck = int(stats.stuck) + 1
					(stats.stuck_events as Array).append({"t": elapsed, "at": [pos.x, pos.y, pos.z]})
					print("  stuck: 120 frames of movement with < 2 mm movement at %s (t=%.1f s)" % [pos, elapsed])
			elif flat_delta >= 0.002 or maneuver_phase == "sidestep":
				stuck_frames = 0
		if vitals != null and vitals.get("dead") == true:
			stats.deaths = int(stats.deaths) + 1
			(stats.fall_events as Array).append({"t": elapsed, "kind": "death", "at": [pos.x, pos.y, pos.z]})
			print("  death at %s (t=%.1f s)" % [pos, elapsed])
			break
		if displacement >= target:
			stats.capped = false
			stats.reached = true
			break
		if elapsed > max_seconds:
			break
		if (Time.get_ticks_usec() - mem_started) / 1e6 >= 2.0:
			mem_started = Time.get_ticks_usec()
			(stats.mem_series as Array).append({"t": elapsed, "memory": WorldGenNavigationProbe.memory_report()})
		last_pos = pos
		last_y = pos.y
	_apply_move_actions(act, false, false, false, false, false)
	Input.action_release("jump")
	stats.seconds = (Time.get_ticks_usec() - started) / 1e6
	stats.mem_end = WorldGenNavigationProbe.memory_report()
	frame_data.stop = true
	await process_frame
	sampler_node.queue_free()
	var samples: Array = frame_data.samples
	var fs := _frame_stats(samples)
	stats.frame_samples = int(fs.samples)
	stats.frame_avg_ms = float(fs.avg)
	stats.frame_worst_ms = float(fs.worst)
	stats.frame_p95_ms = float(fs.p95)
	stats.frame_p99_ms = float(fs.p99)
	stats.fps_avg = float(fs.avg_fps)
	stats.fps_min = float(fs.min_fps)
	stats.fps_low_1pct = float(fs.low_1pct_fps)
	stats.frame_series = samples
	print("  leg summary: displacement %.1f m / target %.0f m, path %.1f m, %.0f s, capped=%s, reached=%s" % [float(stats.displacement), target, float(stats.path_length), float(stats.seconds), stats.capped, stats.reached])
	return stats

class FrameSampler extends Node:
	## Records render-frame deltas into the shared frame_data dictionary. A Node's
	## _process avoids coroutine call rules and samples exactly once per rendered frame.
	var frame_data := {"samples": [], "stop": false, "warmup": 300, "skipped": 0, "last": 0}

	func _ready() -> void:
		frame_data.last = Time.get_ticks_usec()

	func _process(_delta: float) -> void:
		if bool(frame_data.stop):
			return
		var now := Time.get_ticks_usec()
		var dt := (now - int(frame_data.last)) / 1000.0
		frame_data.last = now
		if int(frame_data.skipped) < int(frame_data.warmup):
			frame_data.skipped = int(frame_data.skipped) + 1
			return
		var samples: Array = frame_data.samples
		samples.append(dt)
		if samples.size() > 200000:
			frame_data.stop = true

func _report_leg(name: String, stats: Dictionary, target: float, smoke: bool) -> void:
	var mem := stats.mem_series as Array
	var mem_line := "memory: "
	if mem.size() >= 2:
		var first: Dictionary = mem[0]
		var lastm: Dictionary = mem[mem.size() - 1]
		mem_line += "static %.0f -> %.0f MB, VRAM %.0f -> %.0f MB, %d samples (2 s apart)" % [float(first.memory.memory_static) / 1e6, float(lastm.memory.memory_static) / 1e6, float(first.memory.vram_bytes) / 1e6, float(lastm.memory.vram_bytes) / 1e6, mem.size()]
	else:
		mem_line += "NO SAMPLES"
	print("%s leg: displacement %.1f m (target %.0f%s), path %.1f m, %.0f s, %.2f m/s avg, falls %d, holes %d, voids %d, stuck %d, detours %d, teleports %d, deaths %d" % [name, float(stats.displacement), target, "" if smoke else " required", float(stats.path_length), float(stats.seconds), float(stats.displacement) / maxf(0.1, float(stats.seconds)), int(stats.falls), int(stats.holes), int(stats.voids), int(stats.stuck), int(stats.detours), int(stats.teleports), int(stats.deaths)])
	print("  %s" % mem_line)
	print("  frames: avg %.2f ms (%.1f fps), worst %.2f ms (%.1f fps), 1%% low %.1f fps, %d samples" % [float(stats.frame_avg_ms), float(stats.fps_avg), float(stats.frame_worst_ms), float(stats.fps_min), float(stats.fps_low_1pct), int(stats.frame_samples)])
