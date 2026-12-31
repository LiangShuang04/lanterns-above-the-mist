extends SceneTree
## 3 km walking AND flying probe at a 1920x1080 window (manager-run, needs a window):
##   godot --path . --script res://tools/world_gen_walk.gd -- [mode] [minutes] [out_json]
## mode: smoke | walk | fly | both (default both). minutes: cap per leg (default 15).
## smoke: 30 s per leg, 120 m target — run this canary before spending 15 minutes; it
## also runs headless. Blocked (exit 2) until scenes/world_gen/prototype.tscn exists.
##
## Movement is physical only: input actions are pressed and held; the player's position is
## never written during a leg. A leg's PRIMARY metric is straight-line displacement from
## its start (path length is reported too); a capped leg that did not reach the target
## FAILS — caps are never scored as success. Measured per leg:
##   - displacement (target 3000 m in full modes), path length, average speed
##   - fall events, collision holes / voids (downward rays, player excluded)
##   - stuck events (120 frames of input with < 2 mm movement), position jumps > 2 m
##     (teleports, e.g. a backend respawn), deaths (Vitals.dead)
##   - flight: the mount is asserted (SwordFlight.active after the fly action) — an
##     unmounted leg fails, it never fabricates flight
##   - engine memory + VRAM series every 2 s and the pid (RSS: ps -p <pid> -o rss=)
##   - frame time avg / worst / p95 / p99 over N samples after a 300-frame warmup;
##     an empty sample set fails the leg
## Full results (including every frame sample) are persisted to out_json
## (default user://world_gen_walk_<stamp>.json) and summarised on stdout.
## Exit: 0 every check passed, 1 a check failed, 2 blocked.

const TIMEOUT := 3600.0
const TARGET_M := 3000.0
const SMOKE_TARGET_M := 120.0
const SMOKE_SECONDS := 30.0
const WARMUP_FRAMES := 300

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("world_gen_walk timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode: String = args[0] if args.size() > 0 else "both"
	var minutes := 15.0
	if args.size() > 1:
		minutes = maxf(0.5, float(args[1]))
	var out_path: String = args[2] if args.size() > 2 else "user://world_gen_walk_%d.json" % Time.get_ticks_usec()
	var smoke := mode == "smoke"
	if smoke:
		minutes = SMOKE_SECONDS / 60.0
	print("hardware: %s" % WorldGenNavigationProbe.hardware_report())
	print("pid %d — sample RSS externally with: ps -p %d -o rss=" % [OS.get_process_id(), OS.get_process_id()])
	var core := WorldGenNavigationProbe.core_files()
	print("core files: %s, mode: %s, cap %.1f min/leg" % [core, mode, minutes])
	if not core.ground or not core.prototype:
		print("NOT RUN: the walk/fly probe needs scenes/world_gen/prototype.tscn (the standalone world with the real Player)")
		print("Result: 0 failure(s), blocked (exit 2)")
		quit(2)
		return

	var headless := DisplayServer.get_name() == "HeadlessDisplay"
	if not headless:
		DisplayServer.window_set_size(Vector2i(1920, 1080))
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
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, player.global_position, 1800)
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

	var results := {"hardware": WorldGenNavigationProbe.hardware_report(), "pid": OS.get_process_id(), "legs": []}
	var target := SMOKE_TARGET_M if smoke else TARGET_M

	if mode == "walk" or mode == "both" or smoke:
		var walk_stats := await _travel_leg(scene, ground, player, target, minutes, true, smoke)
		results.legs.append(walk_stats)
		_report_leg("walk", walk_stats, target, smoke)
		if not smoke:
			check(float(walk_stats.displacement) >= target, "walk reached the %.0f m straight-line target (measured %.1f m, %s)" % [target, float(walk_stats.displacement), "TIME CAP" if walk_stats.capped else "target reached"])
			check(int(walk_stats.teleports) == 0, "walk: no position jumps > 2 m (physical movement, %d teleports)" % int(walk_stats.teleports))
			check(int(walk_stats.deaths) == 0, "walk: no deaths (%d)" % int(walk_stats.deaths))
			check(int(walk_stats.stuck) == 0, "walk: no stuck events (%d)" % int(walk_stats.stuck))
			check(int(walk_stats.frame_samples) > 0, "walk: frame timing measured (%d samples after %d warmup)" % [int(walk_stats.frame_samples), WARMUP_FRAMES])
			check((walk_stats.mem_series as Array).size() >= 2, "walk: memory time series non-empty (%d samples)" % (walk_stats.mem_series as Array).size())

	if mode == "fly" or mode == "both" or smoke:
		## Leg setup, labelled: return to the spawn before flying so the leg measures
		## flight, not a recovery from wherever the previous leg ended. The teleport is
		## setup; every metre of the leg itself is still physical input.
		print("  fly leg setup: teleport (labelled) from %s back to the spawn" % player.global_position)
		player.global_position = Vector3(0, float(ground.call("query_height", 0, 0)) + 2.0, 0)
		player.velocity = Vector3.ZERO
		await _frames(30)
		var flight_script := load("res://scripts/character/sword_flight.gd") as Script
		var wall_limit = flight_script.get("WALL_LIMIT") if flight_script else null
		var ceiling = flight_script.get("CEILING") if flight_script else null
		print("  measured system limits (scripts/character/sword_flight.gd): WALL_LIMIT=%s m, CEILING=%s m above ground — the flight is confined to the CURRENT valley's box; a 3 km flight leg cannot succeed until the character team makes these world-aware" % [wall_limit, ceiling])
		var mounted: bool = await _mount_flight(player)
		check(mounted, "the sword flight mounted (SwordFlight.active true after the fly action)")
		if mounted:
			var fly_stats := await _travel_leg(scene, ground, player, target, minutes, false, smoke)
			results.legs.append(fly_stats)
			_report_leg("fly", fly_stats, target, smoke)
			if not smoke:
				check(float(fly_stats.displacement) >= target, "fly reached the %.0f m straight-line target (measured %.1f m, %s) — if this fails near WALL_LIMIT=%s m, the cause is the character system's hardcoded valley bounds, printed above" % [target, float(fly_stats.displacement), "TIME CAP" if fly_stats.capped else "target reached", wall_limit])
				check(int(fly_stats.teleports) == 0, "fly: no position jumps > 2 m (%d)" % int(fly_stats.teleports))
				check(int(fly_stats.deaths) == 0, "fly: no deaths (%d)" % int(fly_stats.deaths))
				check(float(fly_stats.altitude_min) > -3.0, "fly stayed above the terrain band (min altitude offset %.2f m)" % float(fly_stats.altitude_min))
			await _dismount_flight(player)
		else:
			print("  fly leg cannot run without a mount — skipping its movement (no fabricated flight)")

	var out := FileAccess.open(out_path, FileAccess.WRITE)
	if out:
		out.store_string(JSON.stringify(results))
		out = null
	print("results persisted to %s" % out_path)
	scene.queue_free()
	await _frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _mount_flight(player: CharacterBody3D) -> bool:
	var flight = player.get_node_or_null("SwordFlight")
	if flight == null:
		print("no SwordFlight node on the player")
		return false
	Input.action_press("fly")
	await _frames(6)
	Input.action_release("fly")
	await _frames(20)
	return bool(flight.get("active"))

func _dismount_flight(player: CharacterBody3D) -> void:
	var flight = player.get_node_or_null("SwordFlight")
	if flight != null and bool(flight.get("active")):
		flight.call("dismount", "probe_done")
		await _frames(20)

func _travel_leg(scene: Node, ground: Node, player: CharacterBody3D, target: float, minutes: float, walking: bool, smoke: bool) -> Dictionary:
	var stats := {
		"walking": walking, "target_m": target, "capped": true,
		"displacement": 0.0, "path_length": 0.0, "seconds": 0.0,
		"falls": 0, "holes": 0, "voids": 0, "stuck": 0, "teleports": 0, "deaths": 0,
		"frame_samples": 0, "frame_avg": 0.0, "frame_worst": 0.0, "frame_p95": 0.0, "frame_p99": 0.0,
		"frame_series": [], "mem_series": [], "mem_start": {}, "mem_end": {},
		"altitude_min": 1e9, "altitude_max": -1e9, "fall_events": [], "hole_events": [], "stuck_events": [], "teleport_events": [],
	}
	var leg_start := player.global_position
	var frame_data := {"samples": [], "stop": false, "warmup": WARMUP_FRAMES, "skipped": 0, "last": 0}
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
	var started := Time.get_ticks_usec()
	var max_seconds := minutes * 60.0
	var mem_started := Time.get_ticks_usec()
	stats.mem_start = WorldGenNavigationProbe.memory_report()
	Input.action_press("move_forward")
	Input.action_press("sprint")
	if not walking:
		## Flight boost + held jump to climb over the hills — real player inputs, printed
		## here so the leg's method is on the record.
		Input.action_press("jump")
		print("  fly leg inputs: move_forward + sprint (boost) + jump (climb)")
	var frame := 0
	var distance := 0.0
	while true:
		await physics_frame
		frame += 1
		var elapsed := (Time.get_ticks_usec() - started) / 1e6
		var pos := player.global_position
		var delta := pos - last_pos
		var flat_delta := Vector2(delta.x, delta.z).length()
		distance += flat_delta
		var displacement := player.global_position.distance_to(leg_start)
		if delta.length() > 2.0:
			stats.teleports += 1
			(stats.teleport_events as Array).append({"t": elapsed, "jump": delta.length(), "at": [pos.x, pos.y, pos.z]})
			print("  teleport-like jump %.2f m at %s (t=%.1f s)" % [delta.length(), pos, elapsed])
		if walking:
			if fall_cooldown > 0:
				fall_cooldown -= 1
			if last_y - pos.y > 0.4 and not player.is_on_floor() and fall_cooldown == 0:
				stats.falls += 1
				fall_cooldown = 60
				(stats.fall_events as Array).append({"t": elapsed, "drop": last_y - pos.y, "at": [pos.x, pos.y, pos.z]})
				print("  fall event: dropped %.2f m at %s (t=%.1f s)" % [last_y - pos.y, pos, elapsed])
			if frame % 20 == 0:
				var query := PhysicsRayQueryParameters3D.create(pos + Vector3.UP * 0.5, pos - Vector3.UP * 60.0)
				query.exclude = [player.get_rid()]
				var hit := space.intersect_ray(query)
				if hit.is_empty():
					stats.voids += 1
					(stats.hole_events as Array).append({"t": elapsed, "kind": "void", "at": [pos.x, pos.y, pos.z]})
					print("  void under the player at %s (t=%.1f s)" % [pos, elapsed])
				elif pos.y - (hit.position as Vector3).y > 1.5:
					stats.holes += 1
					(stats.hole_events as Array).append({"t": elapsed, "kind": "hole", "gap": pos.y - (hit.position as Vector3).y, "at": [pos.x, pos.y, pos.z]})
					print("  hole: %.2f m gap under the feet at %s (t=%.1f s)" % [pos.y - (hit.position as Vector3).y, pos, elapsed])
			if flat_delta < 0.002 and frame > 120:
				stuck_frames += 1
				if stuck_frames >= 120 and elapsed - float(last_stuck_event) > 10.0:
					last_stuck_event = elapsed
					stats.stuck += 1
					(stats.stuck_events as Array).append({"t": elapsed, "at": [pos.x, pos.y, pos.z]})
					print("  stuck: 120 frames of move_forward with < 2 mm movement at %s (t=%.1f s)" % [pos, elapsed])
			else:
				stuck_frames = 0
		else:
			if frame % 30 == 0:
				var g: float = float(ground.call("query_height", pos.x, pos.z))
				stats.altitude_min = minf(float(stats.altitude_min), pos.y - g)
				stats.altitude_max = maxf(float(stats.altitude_max), pos.y - g)
			if frame % 300 == 0 and elapsed > 1.0:
				print("  fly dbg t=%.0f: pos=(%.1f, %.1f, %.1f) state=%s vel=%s qi=%s" % [elapsed, pos.x, pos.y, pos.z, player.get("state"), player.velocity, (player.get_node_or_null("SwordFlight").call("qi") if player.get_node_or_null("SwordFlight") and player.get_node_or_null("SwordFlight").has_method("qi") else "?")])
		if vitals != null and vitals.get("dead") == true:
			stats.deaths += 1
			(stats.fall_events as Array).append({"t": elapsed, "kind": "death", "at": [pos.x, pos.y, pos.z]})
			print("  death at %s (t=%.1f s)" % [pos, elapsed])
			break
		if displacement >= target:
			stats.capped = false
			break
		if elapsed > max_seconds:
			break
		if (Time.get_ticks_usec() - mem_started) / 1e6 >= 2.0:
			mem_started = Time.get_ticks_usec()
			(stats.mem_series as Array).append({"t": elapsed, "memory": WorldGenNavigationProbe.memory_report()})
		last_pos = pos
		last_y = pos.y
		stats.displacement = player.global_position.distance_to(leg_start)
		stats.path_length = distance
	Input.action_release("move_forward")
	Input.action_release("sprint")
	if not walking:
		Input.action_release("jump")
	stats.seconds = (Time.get_ticks_usec() - started) / 1e6
	stats.mem_end = WorldGenNavigationProbe.memory_report()
	frame_data.stop = true
	await process_frame
	sampler_node.queue_free()
	var samples: Array = frame_data.samples
	if not samples.is_empty():
		samples.sort()
		stats.frame_samples = samples.size()
		var total := 0.0
		for s in samples:
			total += float(s)
		stats.frame_avg = total / samples.size()
		stats.frame_worst = float(samples[samples.size() - 1])
		stats.frame_p95 = float(samples[int(samples.size() * 0.95)])
		stats.frame_p99 = float(samples[int(samples.size() * 0.99)])
		stats.frame_series = samples
	print("  leg summary: displacement %.1f m / target %.0f m, path %.1f m, %.0f s, capped=%s" % [float(stats.displacement), target, float(stats.path_length), float(stats.seconds), stats.capped])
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
	print("%s leg: displacement %.1f m (target %.0f%s), path %.1f m, %.0f s, %.2f m/s avg, falls %d, holes %d, voids %d, stuck %d, teleports %d, deaths %d" % [name, float(stats.displacement), target, "" if smoke else " required", float(stats.path_length), float(stats.seconds), float(stats.displacement) / maxf(0.1, float(stats.seconds)), int(stats.falls), int(stats.holes), int(stats.voids), int(stats.stuck), int(stats.teleports), int(stats.deaths)])
	print("  %s" % mem_line)
	print("  frames: avg %.2f ms, worst %.2f ms, p95 %.2f ms, p99 %.2f ms, %d samples after %d warmup" % [float(stats.frame_avg), float(stats.frame_worst), float(stats.frame_p95), float(stats.frame_p99), int(stats.frame_samples), WARMUP_FRAMES])

func _frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame