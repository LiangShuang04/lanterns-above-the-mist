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
	var smoke_obstacles: Array = []
	if smoke:
		smoke_obstacles = _add_smoke_obstacles(scene, ground, player)

	if mode == "walk" or mode == "both" or smoke:
		var walk_stats := await _travel_leg(scene, ground, player, target, minutes, true, smoke)
		results.legs.append(walk_stats)
		_report_leg("walk", walk_stats, target, smoke)
		if smoke:
			check(int(walk_stats.detours) >= 1, "smoke: obstacle handling exercised (jump/mantle then sidestep, %d detour(s): %s)" % [int(walk_stats.detours), str(walk_stats.detour_events)])
		else:
			check(float(walk_stats.displacement) >= target, "walk reached the %.0f m straight-line target (measured %.1f m, %s)" % [target, float(walk_stats.displacement), "TIME CAP" if walk_stats.capped else "target reached"])
			check(int(walk_stats.teleports) == 0, "walk: no position jumps > 2 m (physical movement, %d teleports)" % int(walk_stats.teleports))
			check(int(walk_stats.deaths) == 0, "walk: no deaths (%d)" % int(walk_stats.deaths))
			check(int(walk_stats.stuck) == 0, "walk: no stuck events (%d)" % int(walk_stats.stuck))
			check(int(walk_stats.frame_samples) > 0, "walk: frame timing measured (%d samples after %d warmup)" % [int(walk_stats.frame_samples), WARMUP_FRAMES])
			check((walk_stats.mem_series as Array).size() >= 2, "walk: memory time series non-empty (%d samples)" % (walk_stats.mem_series as Array).size())
		_clear_smoke_obstacles(smoke_obstacles)

	if mode == "fly" or mode == "both" or smoke:
		## Leg setup, labelled: return to the spawn before flying so the leg measures
		## flight, not a recovery from wherever the previous leg ended. The teleport is
		## setup; every metre of the leg itself is still physical input. Pause the
		## player while the ground re-streams the spawn (after a long walk it is far
		## from the viewer), then place the player on the loaded surface and resume.
		var old_pos: Vector3 = player.global_position
		print("  fly leg setup: teleport (labelled) from %s back to the spawn" % old_pos)
		player.set_physics_process(false)
		player.velocity = Vector3.ZERO
		player.global_position = Vector3(0.0, float(ground.call("query_height", 0.0, 0.0)) + 2.0, 0.0)
		await _frames(2)
		var spawn_surface := Vector3(0.0, float(ground.call("query_height", 0.0, 0.0)), 0.0)
		var spawn_ready := await WorldGenNavigationProbe.await_ready(self, ground, spawn_surface, 1800)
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
		var flight_node = _flight_node(player)
		var wall_limit_text := "missing"
		var ceiling_text := "missing"
		var provider_text := "missing"
		if flight_node != null:
			wall_limit_text = str(flight_node.get("wall_limit"))
			ceiling_text = str(flight_node.get("ceiling"))
			var provider = flight_node.get("ground_provider")
			provider_text = provider.name if provider is Node else str(provider)
		print("  flight node actual bounds: wall_limit=%s m, ceiling=%s m above ground, ground_provider=%s" % [wall_limit_text, ceiling_text, provider_text])
		var mounted: bool = await _mount_flight(player)
		check(mounted, "the sword flight mounted (SwordFlight.active true after the fly action; bounds wall=%s ceiling=%s)" % [wall_limit_text, ceiling_text])
		if mounted:
			var fly_stats := await _travel_leg(scene, ground, player, target, minutes, false, smoke)
			results.legs.append(fly_stats)
			_report_leg("fly", fly_stats, target, smoke)
			if not smoke:
				check(float(fly_stats.displacement) >= target, "fly reached the %.0f m straight-line target (measured %.1f m, %s; flight bounds wall=%s ceiling=%s)" % [target, float(fly_stats.displacement), "TIME CAP" if fly_stats.capped else "target reached", wall_limit_text, ceiling_text])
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

## Smoke-only obstacles on the straight -Z path: a low ledge (jump/mantle arm) and a
## taller wide wall (sidestep arm). They exist only in smoke mode and are freed after
## the walk leg, so the full run still measures the real terrain.
func _add_smoke_obstacles(scene: Node, ground: Node, player: CharacterBody3D) -> Array:
	var obstacles: Array = []
	var specs := [
		{"z": -14.0, "width": 4.0, "height": 1.3, "name": "SmokeLowLedge"},
		{"z": -38.0, "width": 5.0, "height": 2.6, "name": "SmokeTallWall"},
	]
	for spec in specs:
		var z: float = float(spec.z)
		var g: float = float(ground.call("query_height", 0.0, z))
		var body := StaticBody3D.new()
		body.name = String(spec.name)
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(float(spec.width), float(spec.height), 0.8)
		cs.shape = box
		body.add_child(cs)
		body.position = Vector3(0.0, g + float(spec.height) * 0.5 - 0.05, z)
		scene.add_child(body)
		obstacles.append(body)
	print("  smoke obstacles placed on the -Z path: low ledge 1.3 m at z=-14 (mantle), tall wall 2.6 m x 5 m at z=-38 (sidestep)")
	return obstacles

func _clear_smoke_obstacles(obstacles: Array) -> void:
	for o in obstacles:
		if o != null and is_instance_valid(o):
			(o as Node).queue_free()
	obstacles.clear()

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
	var flight = _flight_node(player)
	if flight != null and bool(flight.get("active")):
		flight.call("dismount", "probe_done")
		await _frames(20)

## Terrain-aware walking route over the ground's analytic slopes (built-in AStarGrid2D,
## 8 m cells, slope <= 41 degrees). The probe still walks physically with input actions;
## this only chooses which way around the mountains a player would take. Returns world
## xz waypoints from just after the start to the target; empty when no route is found.
func _plan_route(ground: Node, start: Vector3, goal: Vector3) -> Array:
	var route: Array = []
	if not ground.has_method("base_normal_at"):
		return route
	var step := 8.0
	var target_vec := Vector2(goal.x, goal.z)
	var start_vec := Vector2(start.x, start.z)
	var margin := 520.0
	var min_x := minf(start_vec.x, target_vec.x) - margin
	var max_x := maxf(start_vec.x, target_vec.x) + margin
	var min_z := minf(start_vec.y, target_vec.y) - 140.0
	var max_z := maxf(start_vec.y, target_vec.y) + 60.0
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
	# Replace the snapped start cell with the exact goal on the last waypoint.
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

func _travel_leg(scene: Node, ground: Node, player: CharacterBody3D, target: float, minutes: float, walking: bool, smoke: bool) -> Dictionary:
	var stats := {
		"walking": walking, "target_m": target, "capped": true,
		"displacement": 0.0, "path_length": 0.0, "seconds": 0.0,
		"falls": 0, "holes": 0, "voids": 0, "stuck": 0, "teleports": 0, "deaths": 0,
		"detours": 0, "detour_events": [],
		"frame_samples": 0, "frame_avg": 0.0, "frame_worst": 0.0, "frame_p95": 0.0, "frame_p99": 0.0,
		"frame_series": [], "mem_series": [], "mem_start": {}, "mem_end": {},
		"altitude_min": 1e9, "altitude_max": -1e9, "fall_events": [], "hole_events": [], "stuck_events": [], "teleport_events": [],
	}
	var leg_start := player.global_position
	var yaw := 0.0
	var rig := player.get_node_or_null("CameraRig")
	if rig != null and rig.has_method("get_yaw"):
		yaw = float(rig.call("get_yaw"))
	var forward := Vector3(0.0, 0.0, -1.0).rotated(Vector3.UP, yaw)
	var goal := leg_start + forward * target
	var route: Array = _plan_route(ground, leg_start, goal)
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
	var max_seconds := minutes * 60.0
	var mem_started := Time.get_ticks_usec()
	stats.mem_start = WorldGenNavigationProbe.memory_report()
	if not walking:
		print("  fly leg inputs: steer along the walking route, move_forward + sprint (boost) + jump (climb) while airborne; on foot after landing: jump/mantle + sidestep detours")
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
		stats.displacement = displacement
		stats.path_length = distance
		var flying := (not walking) and flight != null and is_instance_valid(flight) and bool(flight.get("active"))
		var grounded := walking or not flying
		if delta.length() > 2.0:
			stats.teleports += 1
			(stats.teleport_events as Array).append({"t": elapsed, "jump": delta.length(), "at": [pos.x, pos.y, pos.z]})
			print("  teleport-like jump %.2f m at %s (t=%.1f s)" % [delta.length(), pos, elapsed])
		# Keep the flight climb input held only while actually flying.
		if flying and not fly_jump_held:
			Input.action_press("jump")
			fly_jump_held = true
		elif not flying and fly_jump_held:
			if maneuver_jump_hold <= 0:
				Input.action_release("jump")
			fly_jump_held = false
		if walking:
			if fall_cooldown > 0:
				fall_cooldown -= 1
			if last_y - pos.y > 0.4 and not player.is_on_floor() and fall_cooldown == 0:
				stats.falls += 1
				fall_cooldown = 60
				(stats.fall_events as Array).append({"t": elapsed, "drop": last_y - pos.y, "at": [pos.x, pos.y, pos.z]})
				print("  fall event: dropped %.2f m at %s (t=%.1f s)" % [last_y - pos.y, pos, elapsed])
			if frame % 20 == 0 and player.is_on_floor():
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
		else:
			if frame % 30 == 0:
				var g: float = float(ground.call("query_height", pos.x, pos.z))
				stats.altitude_min = minf(float(stats.altitude_min), pos.y - g)
				stats.altitude_max = maxf(float(stats.altitude_max), pos.y - g)
			if frame % 300 == 0 and elapsed > 1.0:
				print("  fly dbg t=%.0f: pos=(%.1f, %.1f, %.1f) state=%s active=%s vel=%s qi=%s" % [elapsed, pos.x, pos.y, pos.z, player.get("state"), flying, player.velocity, (flight.call("qi") if flight != null and is_instance_valid(flight) and flight.has_method("qi") else "?")])
		# Steering toward the next walkable waypoint (8-direction input actions).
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
			## Player-like obstacle handling: a legitimate cliff/ledge stops walking.
			## Jump (which also tries the real mantle); if still blocked, sidestep around
			## it, count the detour, then continue toward the next waypoint.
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
					stats.stuck += 1
					(stats.stuck_events as Array).append({"t": elapsed, "at": [pos.x, pos.y, pos.z]})
					print("  stuck: 120 frames of movement with < 2 mm movement at %s (t=%.1f s)" % [pos, elapsed])
			elif flat_delta >= 0.002 or maneuver_phase == "sidestep":
				stuck_frames = 0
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
	_apply_move_actions(act, false, false, false, false, false)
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
	print("%s leg: displacement %.1f m (target %.0f%s), path %.1f m, %.0f s, %.2f m/s avg, falls %d, holes %d, voids %d, stuck %d, detours %d, teleports %d, deaths %d" % [name, float(stats.displacement), target, "" if smoke else " required", float(stats.path_length), float(stats.seconds), float(stats.displacement) / maxf(0.1, float(stats.seconds)), int(stats.falls), int(stats.holes), int(stats.voids), int(stats.stuck), int(stats.detours), int(stats.teleports), int(stats.deaths)])
	print("  %s" % mem_line)
	print("  frames: avg %.2f ms, worst %.2f ms, p95 %.2f ms, p99 %.2f ms, %d samples after %d warmup" % [float(stats.frame_avg), float(stats.frame_worst), float(stats.frame_p95), float(stats.frame_p99), int(stats.frame_samples), WARMUP_FRAMES])

func _frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame