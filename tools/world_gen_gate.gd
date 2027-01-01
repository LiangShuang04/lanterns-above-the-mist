extends SceneTree
## One-command world performance gate (story 023 + story 024):
##   godot --path . --script res://tools/world_gen_gate.gd -- <out.json> [full|smoke|fly] [target_m]
## full (default): 1920x1080 window windowed; 3 km physical walk then 3 km sword
##   flight on scenes/world_gen/prototype.tscn; writes fps min / average / 1% low,
##   worst frame ms, static memory + VRAM start/peak/end, fall/hole/void counts to
##   out.json and prints a 10-line summary. Exits non-zero when a leg misses 3 km,
##   the worst frame is >= 50 ms or the flight 1% low is < 45 fps.
## smoke: short headless canary (< 90 s), every required JSON field present, frames
##   marked headless. A missing field fails.
## fly: only the flight leg, twice from spawn on the same route (same target, optionally
##   overridden by the third argument in metres), so slow-frame lists show whether a
##   spike repeats at the same place.
## Every frame > 33 ms is logged (leg time, position, frame ms, Performance monitor
## deltas incl. PIPELINE_COMPILATIONS_*, node/object counts and VoxelEngine.get_stats()
## task deltas) into legs.<leg>.slow_frames and the top-level slow_frames list.
## Movement, route planning and obstacle handling are the same as
## tools/world_gen_walk.gd (copied helpers, that file is not edited). Exit:
## 0 every check passed, 1 a check failed, 2 bad arguments or core files missing.

const TIMEOUT_SMOKE_S := 85.0
const TIMEOUT_FULL_S := 1470.0
const TIMEOUT_FLY_S := 1800.0
const TARGET_M := 3000.0
const SMOKE_TARGET_M := 120.0
const LEG_CAP_FULL_S := 690.0
const LEG_CAP_SMOKE_S := 36.0
const WINDOW_SIZE := Vector2i(1920, 1080)
const WARMUP_FRAMES_FULL := 300
const WARMUP_FRAMES_SMOKE := 20
## A rendered frame slower than this is recorded with its monitor / voxel deltas.
const SLOW_FRAME_MS := 33.0
## Flight gate: stay this far above the highest ground on the route ahead.
const FLY_CLEARANCE := 20.0
const FLY_LOOKAHEAD_M := 450.0
const FLY_DESIRED_MARGIN := 14.0
## Qi thresholds for the dismount/remount regen cycle (real fly action taps only).
const FLY_QI_DISMOUNT := 25.0
const FLY_QI_REMOUNT := 33.0
## Qi gained per mid-air regen tap (0.625 s fall = 1.9 m, below the 4 m ragdoll drop).
const FLY_QI_REGEN_GAIN := 5.0
## Only dismount mid-air when this much above the required altitude (regen drop ~5 m).
const FLY_DISMOUNT_BUFFER := 12.0
## Frame failure limits (story 024 AC-4, story 026 AC-1): applied to each rendered run
## separately (walk + every fly run in full mode, each fly run in fly mode); never to
## headless smoke runs.
const MAX_WORST_FRAME_MS := 50.0
const MIN_FLY_LOW_1PCT_FPS := 45.0

const REQUIRED_FIELDS := [
	"tool", "mode", "headless", "window_size", "target_m", "seconds_total", "pid", "hardware",
	"legs.walk.walking", "legs.walk.target_m", "legs.walk.capped", "legs.walk.reached",
	"legs.walk.displacement", "legs.walk.path_length", "legs.walk.seconds",
	"legs.walk.falls", "legs.walk.holes", "legs.walk.voids",
	"legs.walk.stuck", "legs.walk.teleports", "legs.walk.deaths", "legs.walk.detours",
	"legs.walk.frame_samples", "legs.walk.frame_avg_ms", "legs.walk.frame_worst_ms",
	"legs.walk.frame_p99_ms", "legs.walk.fps_avg", "legs.walk.fps_min", "legs.walk.fps_low_1pct",
	"legs.walk.mem_series", "legs.walk.altitude_min", "legs.walk.altitude_max",
	"legs.walk.slow_frames",
	"legs.fly.walking", "legs.fly.target_m", "legs.fly.capped", "legs.fly.reached",
	"legs.fly.displacement", "legs.fly.path_length", "legs.fly.seconds",
	"legs.fly.falls", "legs.fly.holes", "legs.fly.voids",
	"legs.fly.stuck", "legs.fly.teleports", "legs.fly.deaths", "legs.fly.detours",
	"legs.fly.frame_samples", "legs.fly.frame_avg_ms", "legs.fly.frame_worst_ms",
	"legs.fly.frame_p99_ms", "legs.fly.fps_avg", "legs.fly.fps_min", "legs.fly.fps_low_1pct",
	"legs.fly.mem_series", "legs.fly.altitude_min", "legs.fly.altitude_max",
	"legs.fly.slow_frames",
	"fly_runs", "slow_frames",
	"fps.average", "fps.min", "fps.low_1pct",
	"frame_ms.avg", "frame_ms.worst", "frame_ms.p95", "frame_ms.p99",
	"frame_ms.samples", "frame_ms.headless",
	"memory.static_start_bytes", "memory.static_peak_bytes", "memory.static_end_bytes",
	"memory.vram_start_bytes", "memory.vram_peak_bytes", "memory.vram_end_bytes",
	"falls", "holes", "voids", "failures", "passed",
]

var failures: Array[String] = []
var _timed_out := false
var _monitor_ids: Dictionary = {}
var _monitors_loaded := false

## --- sample sources for the slow-frame log (AC-1) ---------------------------------
func _load_monitors() -> void:
	if _monitors_loaded:
		return
	_monitors_loaded = true
	if not ClassDB.class_exists("Performance"):
		return
	var names: Array = []
	if ClassDB.class_has_enum("Performance", "Monitor"):
		names = ClassDB.class_get_enum_constants("Performance", "Monitor")
	for n in names:
		var key := String(n)
		_monitor_ids[key] = int(ClassDB.class_get_integer_constant("Performance", key))
	if _monitor_ids.is_empty():
		## Fallback: built-in Godot 4 monitors (no enum introspection available).
		_monitor_ids = {
			"TIME_FPS": Performance.TIME_FPS, "TIME_PROCESS": Performance.TIME_PROCESS,
			"TIME_PHYSICS_PROCESS": Performance.TIME_PHYSICS_PROCESS,
			"MEMORY_STATIC": Performance.MEMORY_STATIC,
			"OBJECT_COUNT": Performance.OBJECT_COUNT,
			"OBJECT_RESOURCE_COUNT": Performance.OBJECT_RESOURCE_COUNT,
			"OBJECT_NODE_COUNT": Performance.OBJECT_NODE_COUNT,
			"OBJECT_ORPHAN_NODE_COUNT": Performance.OBJECT_ORPHAN_NODE_COUNT,
			"RENDER_TOTAL_OBJECTS_IN_FRAME": Performance.RENDER_TOTAL_OBJECTS_IN_FRAME,
			"RENDER_TOTAL_PRIMITIVES_IN_FRAME": Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME,
			"RENDER_TOTAL_DRAW_CALLS_IN_FRAME": Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME,
			"RENDER_VIDEO_MEM_USED": Performance.RENDER_VIDEO_MEM_USED,
			"PHYSICS_3D_ACTIVE_OBJECTS": Performance.PHYSICS_3D_ACTIVE_OBJECTS,
			"PHYSICS_3D_COLLISION_PAIRS": Performance.PHYSICS_3D_COLLISION_PAIRS,
			"PHYSICS_3D_ISLAND_COUNT": Performance.PHYSICS_3D_ISLAND_COUNT,
		}

func _perf_snapshot() -> Dictionary:
	var out := {}
	for name in _monitor_ids:
		out[name] = Performance.get_monitor(int(_monitor_ids[name]))
	return out

var _voxel_mode := ""
var _voxel_singleton: Object = null
var _voxel_expr: Expression = null
var _voxel_error := ""

func _voxel_probe_init() -> void:
	if _voxel_mode != "":
		return
	if Engine.has_singleton("VoxelEngine"):
		var s = Engine.get_singleton("VoxelEngine")
		if s != null and s.has_method("get_stats"):
			_voxel_singleton = s
			_voxel_mode = "singleton"
			return
	if ClassDB.class_exists("VoxelEngine"):
		var e := Expression.new()
		if e.parse("VoxelEngine.get_stats()") == OK:
			var r = e.execute([], null, false)
			if not e.has_execute_failed():
				_voxel_expr = e
				_voxel_mode = "expression"
				return
			_voxel_error = "VoxelEngine.get_stats() failed: " + e.get_error_text()
		else:
			_voxel_error = "VoxelEngine.get_stats() did not parse: " + e.get_error_text()
		_voxel_mode = "error"
		return
	_voxel_error = "VoxelEngine class not registered"
	_voxel_mode = "unavailable"

func _voxel_stats_snapshot() -> Dictionary:
	_voxel_probe_init()
	if _voxel_mode == "singleton":
		var s = _voxel_singleton.call("get_stats")
		if s is Dictionary:
			return s
		return {"value": str(s)}
	elif _voxel_mode == "expression":
		if _voxel_expr == null:
			return {}
		var r = _voxel_expr.execute([], null, false)
		if _voxel_expr.has_execute_failed():
			_voxel_error = "VoxelEngine.get_stats() failed: " + _voxel_expr.get_error_text()
			return {"error": _voxel_error}
		if r is Dictionary:
			return r
		return {"value": str(r)}
	return {}

func _voxel_status() -> Dictionary:
	_voxel_probe_init()
	return {"mode": _voxel_mode, "error": _voxel_error}

## Recursive numeric delta between two snapshots; changed non-numeric leaves are
## reported as their after value. Unchanged entries are omitted.
func _nested_delta(before: Variant, after: Variant) -> Dictionary:
	var out := {}
	if not (after is Dictionary):
		return out
	var bd: Dictionary = before if before is Dictionary else {}
	var ad: Dictionary = after
	for key in ad:
		var b = bd.get(key)
		var a = ad[key]
		if a is Dictionary:
			var sub := _nested_delta(b, a)
			if not sub.is_empty():
				out[key] = sub
		elif (a is float or a is int) and (b is float or b is int):
			var d := float(a) - float(b)
			if absf(d) > 0.000001:
				if a is int and b is int:
					out[key] = int(a) - int(b)
				else:
					out[key] = d
		elif b != null and str(b) != str(a):
			out[key] = a
	return out

func _slow_entry(frame_data: Dictionary, dt_ms: float, prev_perf: Dictionary, cur_perf: Dictionary, prev_voxel: Dictionary, cur_voxel: Dictionary) -> Dictionary:
	var wall := wall_clock_now()
	var vp_rid := root.get_viewport_rid()
	var render_cpu_ms := RenderingServer.viewport_get_measured_render_time_cpu(vp_rid)
	var render_gpu_ms := RenderingServer.viewport_get_measured_render_time_gpu(vp_rid)
	var time_process_ms := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var time_physics_ms := Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	var elapsed := (Time.get_ticks_usec() - int(frame_data.get("started_usec", 0))) / 1e6
	var player = frame_data.get("player")
	var flight = frame_data.get("flight")
	var ground = frame_data.get("ground")
	var pos := Vector3.ZERO
	var state := ""
	var vel := Vector3.ZERO
	var on_floor := false
	if player != null and is_instance_valid(player):
		pos = (player as CharacterBody3D).global_position
		state = str(player.get("state"))
		vel = (player as CharacterBody3D).velocity
		on_floor = (player as CharacterBody3D).is_on_floor()
	var altitude := 0.0
	if ground != null and is_instance_valid(ground) and ground.has_method("query_height"):
		altitude = pos.y - float(ground.call("query_height", pos.x, pos.z))
	var perf_delta := {}
	for key in cur_perf:
		var before := float(prev_perf.get(key, 0.0))
		var after := float(cur_perf[key])
		var d := after - before
		perf_delta[key] = int(d) if is_equal_approx(d, round(d)) else d
	var pipeline := {}
	var node_objects := {}
	for key in perf_delta:
		var k := String(key)
		if k.contains("PIPELINE"):
			pipeline[k] = perf_delta[key]
		if k in ["OBJECT_COUNT", "OBJECT_NODE_COUNT", "OBJECT_RESOURCE_COUNT", "OBJECT_ORPHAN_NODE_COUNT"]:
			node_objects[k] = perf_delta[key]
	var counts := {
		"object_count": int(cur_perf.get("OBJECT_COUNT", 0.0)),
		"node_count": int(cur_perf.get("OBJECT_NODE_COUNT", 0.0)),
		"resource_count": int(cur_perf.get("OBJECT_RESOURCE_COUNT", 0.0)),
		"orphan_node_count": int(cur_perf.get("OBJECT_ORPHAN_NODE_COUNT", 0.0)),
		"static_memory_mb": float(cur_perf.get("MEMORY_STATIC", 0.0)) / 1e6,
	}
	var voxel_delta := _nested_delta(prev_voxel, cur_voxel)
	var entry := {
		"leg": String(frame_data.get("leg", "")),
		"run": int(frame_data.get("run", 1)),
		"t": elapsed,
		"frame_ms": dt_ms,
		"wall_unix_s": float(wall.get("wall_unix_s", 0.0)),
		"wall_unix_ms": int(wall.get("wall_unix_ms", 0)),
		"wall_datetime": String(wall.get("wall_datetime", "")),
		"render_cpu_ms": render_cpu_ms,
		"render_gpu_ms": render_gpu_ms,
		"time_process_ms": time_process_ms,
		"time_physics_ms": time_physics_ms,
		"pos": [pos.x, pos.y, pos.z],
		"state": state,
		"on_floor": on_floor,
		"velocity": [vel.x, vel.y, vel.z],
		"altitude": altitude,
		"flying": flight != null and is_instance_valid(flight) and bool(flight.get("active")),
		"perf_delta": perf_delta,
		"pipeline_compilations": pipeline,
		"node_object_delta": node_objects,
		"counts": counts,
		"voxel_delta": voxel_delta,
		"voxel_mode": _voxel_mode,
		"voxel_error": _voxel_error,
	}
	return entry

func _on_render_frame(frame_data: Dictionary, dt_ms: float) -> void:
	var cur_perf := _perf_snapshot()
	var cur_voxel := _voxel_stats_snapshot()
	var prev_perf: Dictionary = frame_data.get("prev_perf", {})
	var prev_voxel: Dictionary = frame_data.get("prev_voxel", {})
	frame_data.prev_perf = cur_perf
	frame_data.prev_voxel = cur_voxel
	if bool(frame_data.get("stop", false)):
		return
	if int(frame_data.get("skipped", 0)) < int(frame_data.get("warmup", 0)):
		frame_data.skipped = int(frame_data.get("skipped", 0)) + 1
		return
	var samples: Array = frame_data.get("samples", [])
	samples.append(dt_ms)
	frame_data.samples = samples
	if dt_ms > SLOW_FRAME_MS:
		var slow: Array = frame_data.get("slow", [])
		slow.append(_slow_entry(frame_data, dt_ms, prev_perf, cur_perf, prev_voxel, cur_voxel))
		frame_data.slow = slow
	if samples.size() > 200000:
		frame_data.stop = true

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
	if mode != "full" and mode != "smoke" and mode != "fly":
		print("usage: godot --path . --script res://tools/world_gen_gate.gd -- <out.json> [full|smoke|fly] [target_m]")
		print("bad mode '%s' (expected full, smoke or fly)" % mode)
		quit(2)
		return
	var target_override := 0.0
	if args.size() > 2:
		var text := String(args[2])
		if not text.is_valid_float() or float(text) <= 0.0:
			print("usage: godot --path . --script res://tools/world_gen_gate.gd -- <out.json> [full|smoke|fly] [target_m]")
			print("bad target '%s' (expected a positive number of metres)" % text)
			quit(2)
			return
		target_override = float(text)
	var smoke := mode == "smoke"
	var fly_only := mode == "fly"
	var timeout_s := TIMEOUT_SMOKE_S if smoke else (TIMEOUT_FLY_S if fly_only else TIMEOUT_FULL_S)
	create_timer(timeout_s).timeout.connect(func():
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
		RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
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
	if target_override > 0.0:
		target = target_override
	var cap_seconds := LEG_CAP_SMOKE_S if smoke else LEG_CAP_FULL_S
	var warmup := WARMUP_FRAMES_SMOKE if smoke else WARMUP_FRAMES_FULL
	_load_monitors()
	print("slow-frame log: %d Performance monitors, voxel stats %s" % [_monitor_ids.size(), _voxel_status()])
	var mem_start := WorldGenNavigationProbe.memory_report()
	var all_samples: Array = []
	var all_slow: Array = []

	# --- walk leg -----------------------------------------------------------------
	var walk_stats: Dictionary = _empty_leg(true, target)
	if not fly_only and not _timed_out:
		walk_stats = await _travel_leg(scene, ground, player, target, cap_seconds, true, warmup, smoke, 0)
		_report_leg("walk", walk_stats, target, smoke)
		all_samples.append_array(walk_stats.frame_series as Array)
		all_slow.append_array(walk_stats.slow_frames as Array)

	# --- fly leg(s): back to spawn (labelled setup), mount, fly physically --------
	var fly_runs: Array[Dictionary] = []
	var mounted := false
	var run_count := 2 if fly_only else 1
	var vitals := root.get_node_or_null("Vitals")
	for run_index in range(1, run_count + 1):
		var run_stats: Dictionary = _empty_leg(false, target)
		if _timed_out:
			print("  fly run %d skipped (global timeout)" % run_index)
			fly_runs.append(run_stats)
			continue
		await _reset_to_spawn(ground, player, ready_frames, vitals, run_index if fly_only else 0)
		var flight_node := _flight_node(player)
		var wall_limit_text := "missing"
		var ceiling_text := "missing"
		if flight_node != null:
			wall_limit_text = str(flight_node.get("wall_limit"))
			ceiling_text = str(flight_node.get("ceiling"))
		print("  flight node bounds: wall_limit=%s m, ceiling=%s m above ground" % [wall_limit_text, ceiling_text])
		var run_mounted := await _mount_flight(player)
		if run_index == 1:
			mounted = run_mounted
		var mount_tag := ("fly run %d" % run_index) if fly_only else "the sword flight"
		check(run_mounted, "%s mounted (SwordFlight.active true after the fly action; bounds wall=%s ceiling=%s)" % [mount_tag, wall_limit_text, ceiling_text])
		if run_mounted and not _timed_out:
			run_stats = await _travel_leg(scene, ground, player, target, cap_seconds, false, warmup, smoke, run_index)
			_report_leg("fly" if not fly_only else "fly run %d" % run_index, run_stats, target, smoke)
			all_samples.append_array(run_stats.frame_series as Array)
			all_slow.append_array(run_stats.slow_frames as Array)
			await _dismount_flight(player)
		elif run_mounted:
			await _dismount_flight(player)
		fly_runs.append(run_stats)
	var fly_stats: Dictionary = fly_runs[0] if fly_runs.size() > 0 else _empty_leg(false, target)
	var mem_end := WorldGenNavigationProbe.memory_report()
	var total_seconds := float(Time.get_ticks_usec() - run_started) / 1e6

	# --- aggregate frame timing over all legs -------------------------------------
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
	var memory_legs: Array = fly_runs if fly_only else [walk_stats, fly_stats]
	for leg_stats in memory_legs:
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

	var falls_total := 0
	var holes_total := 0
	var voids_total := 0
	for counted in memory_legs:
		falls_total += int(counted.falls)
		holes_total += int(counted.holes)
		voids_total += int(counted.voids)

	var walk_public := _leg_public(walk_stats)
	var fly_public := _leg_public(fly_stats)
	var fly_runs_public: Array = []
	for i in fly_runs.size():
		fly_runs_public.append(_leg_public(fly_runs[i]))
	var legs_public := {"fly": fly_public}
	if not fly_only:
		legs_public = {"walk": walk_public, "fly": fly_public}
	var result := {
		"tool": "world_gen_gate",
		"mode": mode,
		"headless": headless,
		"window_size": {"requested": window_requested, "actual": window_actual},
		"target_m": target,
		"seconds_total": total_seconds,
		"pid": OS.get_process_id(),
		"hardware": WorldGenNavigationProbe.hardware_report(),
		"legs": legs_public,
		"fly_runs": fly_runs_public,
		"fly_mounted": mounted,
		"slow_frames": all_slow,
		"slow_frame_threshold_ms": SLOW_FRAME_MS,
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
	if not smoke and not fly_only:
		check(float(walk_stats.displacement) >= target, "walk reached the %.0f m straight-line target (measured %.1f m, %s)" % [target, float(walk_stats.displacement), "TIME CAP" if walk_stats.capped else "target reached"])
		check(int(walk_stats.teleports) == 0, "walk: no position jumps > 2 m (%d teleports)" % int(walk_stats.teleports))
		check(int(walk_stats.deaths) == 0, "walk: no deaths (%d)" % int(walk_stats.deaths))
		check(int(walk_stats.stuck) == 0, "walk: no stuck events (%d)" % int(walk_stats.stuck))
	if not smoke:
		for i in fly_runs.size():
			var run_check: Dictionary = fly_runs[i]
			var tag := ("fly run %d" % (i + 1)) if fly_only else "fly"
			check(float(run_check.displacement) >= target, "%s reached the %.0f m straight-line target (measured %.1f m, %s)" % [tag, target, float(run_check.displacement), "TIME CAP" if run_check.capped else "target reached"])
			check(int(run_check.teleports) == 0, "%s: no position jumps > 2 m (%d)" % [tag, int(run_check.teleports)])
			check(int(run_check.deaths) == 0, "%s: no deaths (%d)" % [tag, int(run_check.deaths)])
			check(int(run_check.detours) == 0, "%s: no sidestep/jump detours (%d)" % [tag, int(run_check.detours)])
			check(float(run_check.altitude_min) > 3.0, "%s stayed at least 3 m above terrain (min altitude %.2f m)" % [tag, float(run_check.altitude_min)])
	else:
		check(float(fly_stats.altitude_min) > 3.0, "fly stayed at least 3 m above terrain (min altitude %.2f m)" % float(fly_stats.altitude_min))
	if not smoke:
		var frame_limit_runs: Array = []
		if not fly_only:
			frame_limit_runs.append({"tag": "walk", "stats": walk_stats})
		for i in fly_runs.size():
			var run_tag := ("fly run %d" % (i + 1)) if fly_only else "fly"
			frame_limit_runs.append({"tag": run_tag, "stats": fly_runs[i]})
		for item in frame_limit_runs:
			var limit_stats: Dictionary = item.stats
			var limit_tag := String(item.tag)
			var verdict := evaluate_frame_limits(limit_stats.frame_series as Array, limit_tag, mode, headless)
			if bool(verdict.applied):
				var limit_failures: Array = verdict.failures as Array
				check(not bool(verdict.failed), "frame limits %s: worst frame %.2f ms (limit < %.0f ms), 1%% low %.1f fps (limit >= %.0f fps)%s%s" % [limit_tag, float(limit_stats.frame_worst_ms), MAX_WORST_FRAME_MS, float(limit_stats.fps_low_1pct), MIN_FLY_LOW_1PCT_FPS, "" if limit_failures.is_empty() else " — FAILED: ", "; ".join(PackedStringArray(limit_failures))])
			else:
				var limit_notes: Array = verdict.notes as Array
				check(true, "frame limits %s: not applied (%s)" % [limit_tag, "; ".join(PackedStringArray(limit_notes))])
	else:
		print("frame limits: not applied in %s smoke mode (worst frame and 1%% low limits are checked in full and fly modes)" % ("headless" if headless else "windowed"))
	check(int(overall_public.get("samples", 0)) > 0, "frame timing measured (%d samples after %d warmup%s)" % [int(overall_public.get("samples", 0)), warmup, ", headless" if headless else ""])
	if fly_only:
		var mem_counts: Array = []
		var mem_ok := true
		for i in fly_runs.size():
			var n := (fly_runs[i].mem_series as Array).size()
			mem_counts.append(n)
			if n < 1:
				mem_ok = false
		check(mem_ok, "memory time series recorded (fly runs %s samples)" % str(mem_counts))
	else:
		check((walk_stats.mem_series as Array).size() >= 1 and (fly_stats.mem_series as Array).size() >= 1, "memory time series recorded (walk %d, fly %d samples)" % [(walk_stats.mem_series as Array).size(), (fly_stats.mem_series as Array).size()])

	var required_fields := _required_fields_for(mode)
	var missing := _missing_fields(result, required_fields)
	check(missing.is_empty(), "all %d required fields present in the result%s" % [required_fields.size(), "" if missing.is_empty() else " (missing: %s)" % ", ".join(missing)])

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
	_print_summary(mode, headless, window_actual, target, total_seconds, walk_public, fly_public, mounted, result, out_path, fly_runs_public)
	quit(0 if failures.is_empty() else 1)

func _print_summary(mode: String, headless: bool, window_actual: Array, target: float, total_seconds: float, walk: Dictionary, fly: Dictionary, mounted: bool, result: Dictionary, out_path: String, fly_runs_public: Array = []) -> void:
	var fps: Dictionary = result.fps
	var fm: Dictionary = result.frame_ms
	var mem: Dictionary = result.memory
	var required_fields := _required_fields_for(mode)
	print("1/10 gate: mode=%s headless=%s window=%dx%d target=%.0f m total=%.1f s passed=%s" % [mode, headless, int(window_actual[0]), int(window_actual[1]), target, total_seconds, result.passed])
	if (result.legs as Dictionary).has("walk"):
		print("2/10 walk: displacement=%.1f m reached=%s capped=%s seconds=%.1f path=%.1f m falls=%d holes=%d voids=%d stuck=%d detours=%d teleports=%d deaths=%d" % [float(walk.displacement), walk.reached, walk.capped, float(walk.seconds), float(walk.path_length), int(walk.falls), int(walk.holes), int(walk.voids), int(walk.stuck), int(walk.detours), int(walk.teleports), int(walk.deaths)])
	else:
		print("2/10 walk: skipped (fly mode runs only the flight leg)")
	print("3/10 fly: displacement=%.1f m reached=%s capped=%s seconds=%.1f path=%.1f m mounted=%s falls=%d holes=%d voids=%d detours=%d teleports=%d deaths=%d min_alt=%.2f m" % [float(fly.displacement), fly.reached, fly.capped, float(fly.seconds), float(fly.path_length), mounted, int(fly.falls), int(fly.holes), int(fly.voids), int(fly.detours), int(fly.teleports), int(fly.deaths), float(fly.altitude_min)])
	for i in fly_runs_public.size():
		var r: Dictionary = fly_runs_public[i]
		var slow: Array = r.get("slow_frames", [])
		print("    fly run %d: seconds=%.1f displacement=%.1f m min_alt=%.2f m detours=%d frames avg=%.2f ms worst=%.2f ms 1%%_low=%.1f fps slow_frames=%d" % [i + 1, float(r.seconds), float(r.displacement), float(r.altitude_min), int(r.detours), float(r.frame_avg_ms), float(r.frame_worst_ms), float(r.fps_low_1pct), slow.size()])
	print("4/10 fps: average=%.1f min=%.1f 1%%_low=%.1f (samples=%d, headless=%s)" % [float(fps.average), float(fps.min), float(fps.low_1pct), int(fm.samples), headless])
	print("5/10 frames: avg=%.2f ms worst=%.2f ms p95=%.2f ms p99=%.2f ms" % [float(fm.avg), float(fm.worst), float(fm.p95), float(fm.p99)])
	print("6/10 static memory: start=%.1f MB peak=%.1f MB end=%.1f MB" % [float(mem.static_start_bytes) / 1e6, float(mem.static_peak_bytes) / 1e6, float(mem.static_end_bytes) / 1e6])
	print("7/10 vram: start=%.1f MB peak=%.1f MB end=%.1f MB" % [float(mem.vram_start_bytes) / 1e6, float(mem.vram_peak_bytes) / 1e6, float(mem.vram_end_bytes) / 1e6])
	print("8/10 terrain issues: falls=%d holes=%d voids=%d" % [int(result.falls), int(result.holes), int(result.voids)])
	print("9/10 schema: %d required fields checked, missing=%d" % [required_fields.size(), _missing_fields(result, required_fields).size()])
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
		"started_wall": {},
		"slow_frames": [],
		"altitude_min": 1e9, "altitude_max": -1e9,
		"fall_events": [], "hole_events": [], "stuck_events": [], "teleport_events": [],
	}

func _leg_public(stats: Dictionary) -> Dictionary:
	var out := stats.duplicate(true)
	out.erase("frame_series")
	return out

func _required_fields_for(mode: String) -> Array:
	if mode != "fly":
		return REQUIRED_FIELDS
	var out: Array = []
	for f in REQUIRED_FIELDS:
		if String(f).begins_with("legs.walk."):
			continue
		out.append(f)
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

## Wall-clock time with millisecond precision (story 026 AC-2): UNIX seconds from
## Time.get_unix_time_from_system, integer epoch ms and an ISO-like UTC datetime string.
static func wall_clock_now() -> Dictionary:
	var unix := Time.get_unix_time_from_system()
	var secs := int(floor(unix))
	var ms := int(floor((unix - float(secs)) * 1000.0 + 0.000001))
	if ms < 0:
		ms = 0
	elif ms > 999:
		ms = 999
	var base := Time.get_datetime_string_from_unix_time(secs, false)
	return {
		"wall_unix_s": unix,
		"wall_unix_ms": secs * 1000 + ms,
		"wall_datetime": "%s.%03dZ" % [base, ms],
	}

## Pure frame-limit check (story 026 AC-1; no engine state). Takes one run's raw frame
## samples (ms) and returns {applied, failed, failures, notes}. Limits apply to each full
## and fly run separately (headless full/fly adds a note but still applies them);
## headless smoke never applies them and says so in notes.
static func evaluate_frame_limits(samples: Array, tag: String, mode: String, headless: bool) -> Dictionary:
	var notes: Array[String] = []
	if mode == "smoke":
		if headless:
			notes.append("frame limits not applied in headless smoke mode")
		else:
			notes.append("frame limits not applied in smoke mode")
		return {"applied": false, "failed": false, "failures": [], "notes": notes}
	if mode != "full" and mode != "fly":
		notes.append("frame limits not applied for unknown mode '%s'" % mode)
		return {"applied": false, "failed": false, "failures": [], "notes": notes}
	if headless:
		notes.append("running headless: frame timing is not representative of a windowed GPU run")
	var fs := _frame_stats(samples)
	var failures: Array[String] = []
	if int(fs.get("samples", 0)) == 0:
		failures.append("%s: no frame samples recorded" % tag)
		return {"applied": true, "failed": true, "failures": failures, "notes": notes}
	var worst_ms := float(fs.get("worst", 0.0))
	if worst_ms >= MAX_WORST_FRAME_MS:
		failures.append("%s: worst frame %.2f ms >= %.0f ms limit" % [tag, worst_ms, MAX_WORST_FRAME_MS])
	var low_fps := float(fs.get("low_1pct_fps", 0.0))
	if low_fps < MIN_FLY_LOW_1PCT_FPS:
		failures.append("%s: 1%% low %.1f fps < %.0f fps limit" % [tag, low_fps, MIN_FLY_LOW_1PCT_FPS])
	return {"applied": true, "failed": not failures.is_empty(), "failures": failures, "notes": notes}

static func _frame_stats(samples: Array) -> Dictionary:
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

func _release_leg_inputs() -> void:
	for action in ["move_forward", "move_back", "move_left", "move_right", "sprint", "jump", "fly", "fly_down"]:
		if InputMap.has_action(action) and Input.is_action_pressed(action):
			Input.action_release(action)

## Labelled test setup between flight runs: back to spawn, ground re-streamed, qi
## refilled so both fly-mode runs start identically, then settle on the ground.
func _reset_to_spawn(ground: Node, player: CharacterBody3D, ready_frames: int, vitals: Node, run_label: int) -> void:
	_release_leg_inputs()
	var setup_name := "fly run %d" % run_label if run_label > 0 else "fly leg"
	var old_pos: Vector3 = player.global_position
	print("  %s setup: teleport (labelled) from %s back to the spawn" % [setup_name, old_pos])
	var pre_flight := _flight_node(player)
	if pre_flight != null and bool(pre_flight.get("active")):
		pre_flight.call("dismount", "setup")
		await _frames(2)
	if String(player.get("state")) == "ragdoll" and player.has_method("set_ragdoll"):
		player.call("set_ragdoll", false)
		await _frames(5)
	_release_leg_inputs()
	if vitals != null and vitals.has_method("refill_qi"):
		vitals.call("refill_qi")
	player.set_physics_process(false)
	player.velocity = Vector3.ZERO
	player.global_position = Vector3(0.0, float(ground.call("query_height", 0.0, 0.0)) + 2.0, 0.0)
	await _frames(2)
	var spawn_surface := Vector3(0.0, float(ground.call("query_height", 0.0, 0.0)), 0.0)
	var spawn_ready := await WorldGenNavigationProbe.await_ready(self, ground, spawn_surface, ready_frames)
	await _frames(10)
	print("  %s setup: ground re-streamed at spawn ready=%s after %d frames" % [setup_name, spawn_ready.ready, spawn_ready.frames])
	player.global_position = Vector3(0.0, float(ground.call("query_height", 0.0, 0.0)) + 0.15, 0.0)
	player.velocity = Vector3.ZERO
	player.set_physics_process(true)
	for i in 240:
		await _frames(1)
		if player.is_on_floor() and String(player.get("state")) not in ["ragdoll", "climb"]:
			break
	print("  %s setup: player on_floor=%s state=%s at %s" % [setup_name, player.is_on_floor(), player.get("state"), player.global_position])

func _mount_flight(player: CharacterBody3D) -> bool:
	var flight := _flight_node(player)
	if flight == null:
		print("no SwordFlight node on the player")
		return false
	if bool(flight.get("active")):
		return true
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
	if flight != null and bool(flight.get("active")):
		flight.call("dismount", "gate_done")
		await _frames(10)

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

func _set_action(state: Dictionary, action: String, want: bool) -> void:
	var held := bool(state.get(action, false))
	if want and not held:
		Input.action_press(action)
		state[action] = true
	elif not want and held:
		Input.action_release(action)
		state[action] = false

## Precomputes the analytic ground height at every route waypoint and, for each
## waypoint, the highest ground on the route within FLY_LOOKAHEAD_M ahead, so the
## flight can climb early enough over rising terrain (cheap per-frame lookup).
func _fly_required_profile(ground: Node, route: Array) -> Dictionary:
	var out := {"ground": [], "ahead_max": []}
	if route.is_empty() or not ground.has_method("base_height_at"):
		return out
	var n := route.size()
	var cum: Array = []
	var gh: Array = []
	var ahead: Array = []
	for i in n:
		var wp: Vector2 = route[i]
		gh.append(float(ground.call("base_height_at", wp.x, wp.y)))
		if i == 0:
			cum.append(0.0)
		else:
			cum.append(float(cum[i - 1]) + wp.distance_to(route[i - 1]))
	for i in n:
		var max_h := float(gh[i])
		var j := i
		while j < n and float(cum[j]) - float(cum[i]) <= FLY_LOOKAHEAD_M:
			max_h = maxf(max_h, float(gh[j]))
			j += 1
		ahead.append(max_h)
	out.ground = gh
	out.ahead_max = ahead
	return out

func _required_altitude(ground: Node, profile: Dictionary, wp_idx: int, pos: Vector3, steer: Vector2) -> float:
	var ahead: Array = profile.get("ahead_max", [])
	if not ahead.is_empty():
		var idx := clampi(wp_idx, 0, ahead.size() - 1)
		var max_h := float(ahead[idx])
		if idx + 1 < ahead.size():
			max_h = maxf(max_h, float(ahead[idx + 1]))
		return max_h + FLY_CLEARANCE
	if ground.has_method("base_height_at"):
		var fallback := float(ground.call("base_height_at", pos.x, pos.z))
		for d in [20.0, 45.0, 80.0, 120.0]:
			var p: Vector3 = pos + Vector3(steer.x, 0.0, steer.y) * float(d)
			fallback = maxf(fallback, float(ground.call("base_height_at", p.x, p.z)))
		return fallback + FLY_CLEARANCE
	return pos.y - FLY_CLEARANCE

func _travel_leg(scene: Node, ground: Node, player: CharacterBody3D, target: float, cap_seconds: float, walking: bool, warmup: int, smoke: bool, run_index: int = 1) -> Dictionary:
	var stats := _empty_leg(walking, target)
	var leg_wall := wall_clock_now()
	stats.started_wall = leg_wall
	print("  leg start wall clock %s (unix %.3f ms=%d) leg=%s run=%d" % [String(leg_wall.wall_datetime), float(leg_wall.wall_unix_s), int(leg_wall.wall_unix_ms), "walk" if walking else "fly", run_index])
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
	var fly_profile: Dictionary = {} if walking else _fly_required_profile(ground, route)
	var fly_tap_active := false
	var fly_tap_frames := 0
	var fly_tap_cooldown := 0
	var fly_climb_held := false
	var fly_remount_qi := FLY_QI_REMOUNT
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
		print("  fly leg inputs: steer along the walking route; look-ahead over %0.f m of ground ahead (clearance %.0f m); Space climbs only, Shift boosts while moving; tap fly to dismount and regen qi above the buffer, tap fly to remount; no sidestep/jump detours" % [FLY_LOOKAHEAD_M, FLY_CLEARANCE])
	var frame_data := {
		"samples": [], "slow": [], "stop": false, "warmup": warmup, "skipped": 0, "last": 0,
		"leg": "walk" if walking else "fly", "run": run_index,
		"started_usec": started, "player": player, "flight": flight, "ground": ground,
		"on_frame": Callable(self, "_on_render_frame"),
	}
	var sampler_node := FrameSampler.new()
	sampler_node.frame_data = frame_data
	root.add_child(sampler_node)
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
		var grounded := walking if walking else (not flying and player.is_on_floor())
		if delta.length() > 2.0:
			stats.teleports = int(stats.teleports) + 1
			(stats.teleport_events as Array).append({"t": elapsed, "jump": delta.length(), "at": [pos.x, pos.y, pos.z]})
			print("  teleport-like jump %.2f m at %s (t=%.1f s)" % [delta.length(), pos, elapsed])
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
			## Fly leg airborne (flying or dropping to regen qi): keep sampling clearance.
			if not walking and frame > 45 and frame % 15 == 0:
				var g: float = float(ground.call("query_height", pos.x, pos.z))
				stats.altitude_min = minf(float(stats.altitude_min), pos.y - g)
				stats.altitude_max = maxf(float(stats.altitude_max), pos.y - g)
			if frame % 300 == 0 and elapsed > 1.0:
				print("  fly dbg t=%.0f: pos=(%.1f, %.1f, %.1f) state=%s active=%s vel=%s qi=%.1f" % [elapsed, pos.x, pos.y, pos.z, player.get("state"), flying, player.velocity, (float(flight.call("qi")) if flight != null and is_instance_valid(flight) and flight.has_method("qi") else -1.0)])
		var steer := Vector2(forward.x, forward.z)
		if not route.is_empty() and not (walking and maneuver_phase == "sidestep"):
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
		if walking:
			if maneuver_phase != "sidestep":
				_apply_move_actions(act,
					steer.y < -0.38, steer.y > 0.38, steer.x < -0.38, steer.x > 0.38,
					false)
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
						maneuver_event["side"] = maneuver_side_action
						maneuver_event["outcome"] = "sidestep"
						maneuver_phase = "sidestep"
						maneuver_timer = 60
						sidestep_still = 0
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
		else:
			## --- flight controller: look-ahead climb, route steering, qi regen taps ---
			if fly_tap_active:
				fly_tap_frames += 1
				if fly_tap_frames >= 2:
					Input.action_release("fly")
					act.erase("fly")
					fly_tap_active = false
					fly_tap_frames = 0
					fly_tap_cooldown = 2
			elif fly_tap_cooldown > 0:
				fly_tap_cooldown -= 1
			var q := 100.0
			var gliding_now := false
			if flight != null and is_instance_valid(flight):
				if flight.has_method("qi"):
					q = float(flight.call("qi"))
				gliding_now = bool(flight.get("gliding"))
			var req_y := _required_altitude(ground, fly_profile, wp_idx, pos, steer)
			var desired_y := req_y + FLY_DESIRED_MARGIN
			var on_floor_now := player.is_on_floor()
			var want_tap := false
			var want_jump := false
			var want_move := true
			var want_sprint := false
			if flying:
				if gliding_now or q <= 1.0:
					want_tap = true
				elif q <= FLY_QI_DISMOUNT and pos.y >= req_y + FLY_DISMOUNT_BUFFER:
					want_tap = true
				else:
					if pos.y < desired_y:
						fly_climb_held = true
					elif pos.y > desired_y + 4.0:
						fly_climb_held = false
					want_jump = fly_climb_held and not gliding_now
					if pos.y < req_y:
						want_move = false
					want_sprint = want_move and q > FLY_QI_DISMOUNT
				if want_tap:
					fly_climb_held = false
					fly_remount_qi = minf(100.0, q + FLY_QI_REGEN_GAIN)
			else:
				fly_climb_held = false
				if on_floor_now:
					want_move = false
					if q >= FLY_QI_REMOUNT:
						want_tap = true
				else:
					if pos.y < req_y:
						want_move = false
					if q >= fly_remount_qi:
						want_tap = true
			if want_move:
				_apply_move_actions(act,
					steer.y < -0.38, steer.y > 0.38, steer.x < -0.38, steer.x > 0.38,
					want_sprint)
			else:
				_apply_move_actions(act, false, false, false, false, false)
			_set_action(act, "jump", want_jump)
			if want_tap and not fly_tap_active and fly_tap_cooldown == 0:
				Input.action_press("fly")
				act["fly"] = true
				fly_tap_active = true
				fly_tap_frames = 0
				print("  fly tap t=%.2f: %s at %s alt=%.1f req=%.1f qi=%.1f state=%s" % [elapsed, "dismount" if flying else "mount", pos, pos.y - float(ground.call("query_height", pos.x, pos.z)), req_y, q, player.get("state")])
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
	_set_action(act, "jump", false)
	_set_action(act, "fly", false)
	Input.action_release("jump")
	Input.action_release("fly")
	stats.seconds = (Time.get_ticks_usec() - started) / 1e6
	stats.mem_end = WorldGenNavigationProbe.memory_report()
	frame_data.stop = true
	await process_frame
	sampler_node.queue_free()
	stats.slow_frames = frame_data.slow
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
	## Times every rendered frame and hands the delta to the gate's frame callback,
	## which records the sample and, for frames > 33 ms, the monitor/voxel deltas.
	## A Node's _process avoids coroutine call rules and samples once per rendered frame.
	var frame_data := {}

	func _ready() -> void:
		frame_data.last = Time.get_ticks_usec()

	func _process(_delta: float) -> void:
		if bool(frame_data.get("stop", false)):
			return
		var now := Time.get_ticks_usec()
		var dt := (now - int(frame_data.last)) / 1000.0
		frame_data.last = now
		var cb = frame_data.get("on_frame")
		if cb is Callable and (cb as Callable).is_valid():
			(cb as Callable).call(frame_data, dt)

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
	var slow: Array = stats.get("slow_frames", [])
	print("  slow frames > %.0f ms: %d" % [SLOW_FRAME_MS, slow.size()])
	for entry in slow:
		var sf: Dictionary = entry
		var pos: Array = sf.get("pos", [0.0, 0.0, 0.0])
		var perf_delta: Dictionary = sf.get("perf_delta", {})
		var pipeline: Dictionary = sf.get("pipeline_compilations", {})
		var node_delta: Dictionary = sf.get("node_object_delta", {})
		var voxel_delta: Dictionary = sf.get("voxel_delta", {})
		var changed_perf := {}
		for key in perf_delta:
			if float(perf_delta[key]) != 0.0:
				changed_perf[key] = perf_delta[key]
		print("    slow %s t=%.2f s %.1f ms wall=%s cpu=%.2f ms gpu=%.2f ms process=%.2f ms physics=%.2f ms pos=(%.1f, %.1f, %.1f) state=%s alt=%.1f flying=%s perf_changed=%s pipeline=%s node_object=%s voxel_delta=%s%s" % [String(sf.get("leg", "")), float(sf.get("t", 0.0)), float(sf.get("frame_ms", 0.0)), String(sf.get("wall_datetime", "")), float(sf.get("render_cpu_ms", 0.0)), float(sf.get("render_gpu_ms", 0.0)), float(sf.get("time_process_ms", 0.0)), float(sf.get("time_physics_ms", 0.0)), float(pos[0]), float(pos[1]), float(pos[2]), String(sf.get("state", "")), float(sf.get("altitude", 0.0)), sf.get("flying", false), str(changed_perf), str(pipeline), str(node_delta), str(voxel_delta), (" voxel_error=" + String(sf.get("voxel_error", ""))) if String(sf.get("voxel_error", "")) != "" else ""])
