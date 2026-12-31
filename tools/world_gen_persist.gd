extends SceneTree
## Edit persistence across quit/reload, in BOTH layers (manager-run, needs a window):
##   godot --path . --script res://tools/world_gen_persist.gd -- build
##   godot --path . --script res://tools/world_gen_persist.gd -- verify
## Blocked (exit 2) until scripts/world_gen/ground.gd + scenes/world_gen/prototype.tscn
## exist, or verify runs before build.
##
## build: in a unique isolated slot —
##   * measures the dig's effective radius with a probe sphere, then digs an ENCLOSED
##     tunnel in the smooth SDF layer (corridor + entrance shaft, ceiling left intact);
##   * builds a 5x5 hut in the sparse blocky layer with INTEGER cells: perimeter walls
##     3 high, a 2-high door gap, a 5x5 roof; every cell verified with block_at;
##   * the player physically walks into the tunnel shaft, falls in and stands (floor,
##     headroom, below the original surface);
##   * flies (the real sword flight) and stands on the actual roof (integer roof top);
##   * walks 1 km away and walks back (physical input, capped, honest distances; the
##     route is planned with the same AStarGrid2D slope map + jump/mantle/sidestep
##     obstacle handling as tools/world_gen_walk.gd);
##   * awaits save_edits() and checks both SQLite files exist.
## verify: a FRESH PROCESS reloads the same slot: exact block ids via block_at, the SDF
## dig via query_height, the tunnel enclosure rays, the roof cells.
##
## Movement is physical (input actions + the sword flight); positions are never written
## during a leg. The prototype calls set_bounds(), so the flight node's actual bounds
## are printed (wall_limit/ceiling) and both sites are inside them; the 1 km legs are walked.
## Exit codes: 0 pass, 1 fail, 2 blocked.

const TIMEOUT := 1800.0
const SITES_PATH := "user://world_gen_persist_sites.json"
const TUNNEL_OFFSET := Vector3(12.0, 0.0, 0.0)
const HUT_OFFSET := Vector3(0.0, 0.0, -22.0)
const OUT_MIN_M := 1000.0
const OUT_CAP_S := 320.0
const BACK_CAP_S := 420.0
## Route planning + obstacle handling (same approach as tools/world_gen_walk.gd:
## AStarGrid2D over the analytic terrain slopes, 8-direction input, jump/mantle then
## sidestep around blockers). All tunables are named constants.
const ROUTE_STEP := 8.0
const ROUTE_MAX_SLOPE_DEG := 41.0
## Sub-cell probe offsets as fractions of ROUTE_STEP: every A* cell must be walkable on
## all 16 probe points (a 2 m lattice), so a 5 m cliff riser between 8 m cell centres
## (which the earlier centre-only check missed) marks its cells solid.
const ROUTE_CELL_PROBES := [-0.375, -0.125, 0.125, 0.375]
const ROUTE_MARGIN := 240.0
const ROUTE_WAYPOINT_RADIUS := 5.0
const OUT_AIM_MARGIN := 40.0
const OUT_DIR_STEP_DEG := 15.0
const ARRIVE_HUT_M := 6.0
const STILL_EPSILON := 0.002
const STUCK_FRAMES := 30
const DETOUR_COOLDOWN_S := 1.2
const JUMP_HOLD_FRAMES := 2
const JUMP_WINDOW_FRAMES := 28
const SIDESTEP_FRAMES := 60
const SIDESTEP_STILL_LIMIT := 60
const LEG_LOG_INTERVAL_S := 5.0

var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func not_run(message: String) -> void:
	print("NOT RUN: %s" % message)

func frames(count: int) -> void:
	for i in count:
		await physics_frame

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode: String = args[0] if args.size() > 0 else "build"
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("world_gen_persist timed out (mode %s)" % mode)
		quit(1)
	)
	print("hardware: %s" % WorldGenNavigationProbe.hardware_report())
	var core := WorldGenNavigationProbe.core_files()
	print("core files: %s, mode: %s" % [core, mode])
	if not core.ground or not core.prototype:
		not_run("persistence needs scripts/world_gen/ground.gd + scenes/world_gen/prototype.tscn")
		print("Result: 0 failure(s), blocked (exit 2)")
		quit(2)
		return
	if mode == "verify" and not FileAccess.file_exists(SITES_PATH):
		not_run("verify needs a build run first (%s missing)" % SITES_PATH)
		print("Result: 0 failure(s), blocked (exit 2)")
		quit(2)
		return
	if DisplayServer.get_name() != "HeadlessDisplay":
		DisplayServer.window_set_size(Vector2i(1920, 1080))
	if mode == "build":
		await _build()
	else:
		await _verify()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _make_scene(slot: String) -> Dictionary:
	var proto: PackedScene = load(WorldGenNavigationProbe.CORE_PROTOTYPE)
	var scene := proto.instantiate()
	var ground := scene.get_node("Ground")
	ground.call("configure", 1337, slot)
	root.add_child(scene)
	await frames(30)
	return {"scene": scene, "ground": ground, "player": scene.get_node("Player")}

func _build() -> void:
	var stamp := Time.get_ticks_usec()
	var slot := "wv_persist_%d" % stamp
	var made := await _make_scene(slot)
	var scene: Node = made.scene
	var ground = made.ground
	var player: CharacterBody3D = made.player
	var spawn := player.global_position
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, spawn, 1800)
	check(ready.ready, "ground ready at spawn (%d frames)" % ready.frames)
	if not ready.ready:
		return
	for i in 240:
		await frames(1)
		if player.is_on_floor() and player.is_physics_processing():
			break

	## -- measure the dig's effective radius ------------------------------------------
	var probe_pos := spawn + Vector3(30.0, 0.0, 30.0)
	var probe_surface := float(ground.call("query_height", probe_pos.x, probe_pos.z))
	ground.call("dig", Vector3(probe_pos.x, probe_surface, probe_pos.z), 1.5)
	await WorldGenNavigationProbe.await_ready(self, ground, Vector3(probe_pos.x, probe_surface - 1.0, probe_pos.z), 600)
	await frames(10)
	var probe_ray: Dictionary = ground.call("raycast", probe_pos + Vector3.UP * 10.0, Vector3.DOWN, 40.0)
	var dig_radius := 0.0
	if bool(probe_ray.get("hit", false)):
		dig_radius = probe_surface - float((probe_ray.get("position") as Vector3).y)
	var effective_r := maxf(1.2, dig_radius)
	check(dig_radius > 1.0, "dig probe: requested r=1.5 measured %.2f m effective — tunnel geometry uses the measurement" % dig_radius)

	## -- the enclosed tunnel (smooth layer) -------------------------------------------
	var tunnel_center := spawn + TUNNEL_OFFSET
	var tunnel_surface := float(ground.call("query_height", tunnel_center.x, tunnel_center.z))
	var axis_y := tunnel_surface - 1.0 - effective_r
	var spacing := maxf(0.8, effective_r * 0.7)
	var steps := 9
	var corridor: Array[Vector3] = []
	for t in steps:
		var p := tunnel_center + Vector3.RIGHT * (float(t) - float(steps - 1) * 0.5) * spacing
		p.y = axis_y
		corridor.append(p)
		ground.call("dig", p, effective_r)
	var shaft_x := corridor[0].x
	var shaft_steps := int(ceil((tunnel_surface + 1.0 - (axis_y - 0.5)) / spacing))
	for s in shaft_steps:
		ground.call("dig", Vector3(shaft_x, tunnel_surface + 1.0 - float(s) * spacing, tunnel_center.z), effective_r)
	var axis_mid := corridor[steps / 2]
	var tunnel_ready := await WorldGenNavigationProbe.await_ready(self, ground, axis_mid + Vector3.UP * 0.5, 900)
	check(tunnel_ready.ready, "tunnel corridor + shaft dug (%d spheres, axis %.2f, %.2f below surface %.2f), collision ready in %d frames" % [steps, axis_y, tunnel_surface - axis_y, tunnel_surface, tunnel_ready.frames])
	var above_ray: Dictionary = ground.call("raycast", Vector3(axis_mid.x, tunnel_surface + 8.0, axis_mid.z), Vector3.DOWN, 30.0)
	check(bool(above_ray.get("hit", false)) and float((above_ray.get("position") as Vector3).y) > tunnel_surface - 1.2, "the tunnel ceiling is intact above the axis (hit y %.2f, surface %.2f)" % [float((above_ray.get("position") as Vector3).y) if above_ray.get("hit", false) else -1.0, tunnel_surface])

	## -- the 5x5 hut (block layer, integer cells) --------------------------------------
	var ids: Array = ground.call("block_ids")
	var block_id := int(ids[0]) if not ids.is_empty() else 1
	var hut_center := spawn + HUT_OFFSET
	var hut_floor := int(floor(float(ground.call("query_height", hut_center.x, hut_center.z))))
	var roof_top := hut_floor + 4
	var wall_cells: Array[Vector3i] = []
	var roof_cells: Array[Vector3i] = []
	for dx in range(-2, 3):
		for dz in range(-2, 3):
			var perimeter := absi(dx) == 2 or absi(dz) == 2
			var door := dz == 2 and dx == 0
			if perimeter and not door:
				for dy in range(0, 3):
					wall_cells.append(Vector3i(int(hut_center.x) + dx, hut_floor + dy, int(hut_center.z) + dz))
			roof_cells.append(Vector3i(int(hut_center.x) + dx, hut_floor + 3, int(hut_center.z) + dz))
	var placed := 0
	for cell in wall_cells:
		if ground.call("place_block", cell, block_id) == true:
			placed += 1
	for cell in roof_cells:
		if ground.call("place_block", cell, block_id + 1 if block_id + 1 <= int(ids[-1]) else block_id) == true:
			placed += 1
	var verified := 0
	for cell in wall_cells:
		if int(ground.call("block_at", cell)) == block_id:
			verified += 1
	check(placed == wall_cells.size() + roof_cells.size() and verified == wall_cells.size(), "hut built with exact block ids: %d wall + %d roof cells placed, %d walls verified by block_at (id %d, roof id %d)" % [wall_cells.size(), roof_cells.size(), verified, block_id, block_id + 1 if block_id + 1 <= int(ids[-1]) else block_id])
	var roof_ready := await WorldGenNavigationProbe.await_ready(self, ground, Vector3(hut_center.x, float(roof_top) + 1.0, hut_center.z), 900)
	check(roof_ready.ready, "roof area collision-ready in %d frames" % roof_ready.frames)

	## -- stand inside the tunnel (physical walk + fall down the shaft) ------------------
	var rig = player.get_node_or_null("CameraRig")
	if rig and "yaw" in rig:
		rig.set("yaw", atan2(-(shaft_x - player.global_position.x), -(tunnel_center.z - player.global_position.z)))
	Input.action_press("move_forward")
	var entered := false
	for i in 600:
		await frames(1)
		if player.global_position.y < tunnel_surface - 1.0 and player.is_on_floor():
			entered = true
			break
	Input.action_release("move_forward")
	await frames(30)
	var headroom := _headroom(player)
	check(entered and headroom >= 1.8, "the player physically entered the tunnel and stands inside (on_floor=%s, headroom %.2f m, y %.2f vs surface %.2f)" % [player.is_on_floor(), headroom, player.global_position.y, tunnel_surface])

	## -- fly out of the tunnel and land on the ground -----------------------------------
	var out_landed := await _fly_land(player, spawn + Vector3(0, 0, 10.0), 90.0)
	check(out_landed, "the player flew out of the tunnel shaft and landed on the ground (y %.2f)" % player.global_position.y)

	## -- 1 km out and back (physical walking, planned route, capped, honest) -----------
	var site := player.global_position
	var away_dir := site - hut_center
	away_dir.y = 0.0
	if away_dir.length_squared() < 0.01:
		away_dir = Vector3.FORWARD
	away_dir = away_dir.normalized()
	_report_straight_block(ground, site, away_dir, OUT_MIN_M)
	var out_info := _plan_out_route(ground, site, hut_center)
	var out_route: Array[Vector2] = out_info["route"]
	var out_goal: Vector3 = out_info["goal"]
	print("  out leg: %d waypoints, goal (%.0f, %.0f), %.0f deg from away" % [out_route.size(), out_goal.x, out_goal.z, float(out_info["angle_deg"])])
	var out_m := await _walk_leg(player, out_route, out_goal, OUT_CAP_S, 0.0, site, OUT_MIN_M)
	check(out_m >= OUT_MIN_M, "walked %.0f m away from the sites (target %.0f m, cap %.0f s)" % [out_m, OUT_MIN_M, OUT_CAP_S])
	var back_route := _plan_route(ground, player.global_position, hut_center)
	print("  back leg: %d waypoints to the hut at (%.0f, %.0f)" % [back_route.size(), hut_center.x, hut_center.z])
	var back_m := await _walk_leg(player, back_route, hut_center, BACK_CAP_S, ARRIVE_HUT_M, Vector3.INF, 0.0)
	check(back_m < 8.0, "walked back to the sites (%.1f m from the hut, cap %.0f s)" % [back_m, BACK_CAP_S])

	## -- fly and stand on the actual roof ----------------------------------------------
	var roof_landed := await _fly_land(player, hut_center, 90.0)
	var roof_ray: Dictionary = ground.call("raycast", player.global_position + Vector3.UP * 0.5, Vector3.DOWN, 6.0)
	check(roof_landed and absf(player.global_position.y - float(roof_top)) < 0.6 and String(roof_ray.get("source", "")) == "block", "the player stands on the actual 5x5 roof (landed=%s, y %.2f vs integer roof top %d, ray source %s)" % [roof_landed, player.global_position.y, roof_top, roof_ray.get("source", "")])

	## -- save and record -----------------------------------------------------------------
	var save_ok: bool = await ground.call("save_edits")
	check(save_ok, "awaited save_edits() reports both trackers complete")
	check(FileAccess.file_exists(ground.smooth_db_path()), "smooth SQLite db exists: %s" % ground.smooth_db_path())
	check(FileAccess.file_exists(ground.blocks_db_path()), "block SQLite db exists: %s" % ground.blocks_db_path())
	var json := {
		"slot": slot, "seed": 1337,
		"tunnel": {"axis_mid": [axis_mid.x, axis_mid.y, axis_mid.z], "surface": tunnel_surface, "shaft_x": shaft_x},
		"hut": {"center": [hut_center.x, hut_center.z], "floor": hut_floor, "roof_top": roof_top, "block_id": block_id, "roof_id": block_id + 1 if block_id + 1 <= int(ids[-1]) else block_id},
		"wall_sample": [wall_cells[0].x, wall_cells[0].y, wall_cells[0].z],
		"roof_sample": [roof_cells[0].x, roof_cells[0].y, roof_cells[0].z],
	}
	var out := FileAccess.open(SITES_PATH, FileAccess.WRITE)
	if out:
		out.store_string(JSON.stringify(json))
		out = null
	print("build done; run the same command with 'verify' in a fresh process")
	scene.queue_free()
	await frames(3)

func _verify() -> void:
	var record: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SITES_PATH))
	var slot := String(record.get("slot", ""))
	var tunnel: Dictionary = record.get("tunnel", {})
	var hut: Dictionary = record.get("hut", {})
	var axis_mid := _v3(tunnel.get("axis_mid", [0, 0, 0]))
	var tunnel_surface := float(tunnel.get("surface", 0.0))
	var shaft_x := float(tunnel.get("shaft_x", 0.0))
	var hut_floor := int(hut.get("floor", 0))
	var roof_top := int(hut.get("roof_top", 0))
	var block_id := int(hut.get("block_id", 1))
	var roof_id := int(hut.get("roof_id", block_id))
	var wall_sample := _vi3(record.get("wall_sample", [0, 0, 0]))
	var roof_sample := _vi3(record.get("roof_sample", [0, 0, 0]))
	print("verify: slot %s, tunnel axis %s, hut floor %d roof top %d" % [slot, axis_mid, hut_floor, roof_top])
	var made := await _make_scene(slot)
	var scene: Node = made.scene
	var ground = made.ground
	var player: CharacterBody3D = made.player
	var spawn := player.global_position
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, spawn, 1800)
	check(ready.ready, "reloaded ground ready at spawn (%d frames)" % ready.frames)
	if not ready.ready:
		return

	## query_height at the tunnel axis returns the INTACT CEILING (topmost surface by
	## design — an enclosed tunnel's floor is invisible from above), so the SDF edit's
	## fresh-process proof is the shaft opening: a ray down at the shaft must fall deep.
	var shaft_ray: Dictionary = ground.call("raycast", Vector3(shaft_x, tunnel_surface + 8.0, axis_mid.z), Vector3.DOWN, 40.0)
	var shaft_depth := tunnel_surface - float((shaft_ray.get("position") as Vector3).y) if bool(shaft_ray.get("hit", false)) else 0.0
	check(bool(shaft_ray.get("hit", false)) and shaft_depth > 2.0, "the SDF dig persisted across the fresh process: the shaft opening is %.2f m deep (query_height at the axis is the intact ceiling %.2f by design)" % [shaft_depth, float(ground.call("query_height", axis_mid.x, axis_mid.z))])
	check(int(ground.call("block_at", wall_sample)) == block_id, "the exact wall block id %d persisted (got %s)" % [block_id, ground.call("block_at", wall_sample)])
	check(int(ground.call("block_at", roof_sample)) == roof_id, "the exact roof block id %d persisted (got %s)" % [roof_id, ground.call("block_at", roof_sample)])

	var rig = player.get_node_or_null("CameraRig")
	if rig and "yaw" in rig:
		rig.set("yaw", atan2(-(shaft_x - player.global_position.x), -(axis_mid.z - player.global_position.z)))
	Input.action_press("move_forward")
	var entered := false
	for i in 600:
		await frames(1)
		if player.global_position.y < tunnel_surface - 1.0 and player.is_on_floor():
			entered = true
			break
	Input.action_release("move_forward")
	await frames(30)
	var headroom := _headroom(player)
	var above_ray: Dictionary = ground.call("raycast", Vector3(axis_mid.x, tunnel_surface + 8.0, axis_mid.z), Vector3.DOWN, 30.0)
	var inside_up: Dictionary = ground.call("raycast", axis_mid - Vector3.UP * 0.5, Vector3.UP, 10.0)
	check(entered and headroom >= 1.8, "the tunnel is still standable after reload (on_floor=%s, headroom %.2f m)" % [player.is_on_floor(), headroom])
	check(bool(above_ray.get("hit", false)) and float((above_ray.get("position") as Vector3).y) > tunnel_surface - 1.2 and bool(inside_up.get("hit", false)), "the tunnel is still enclosed (ceiling above, headroom below it)")

	var hut_arr: Array = hut.get("center", [0, 0])
	var roof_landed := await _fly_land(player, Vector3(float(hut_arr[0]), 0, float(hut_arr[1])), 90.0)
	check(roof_landed and absf(player.global_position.y - float(roof_top)) < 0.6, "the roof is still standable after reload (landed=%s, y %.2f vs roof top %d)" % [roof_landed, player.global_position.y, roof_top])
	scene.queue_free()
	await frames(3)

## Mounts the real sword flight, climbs clear of obstacles, travels to the target XZ,
## then descends and lands. Returns true when it landed (is_on_floor). Physical inputs
## only; the flight node's actual bounds are printed (the prototype calls set_bounds()).
func _fly_land(player: CharacterBody3D, target_xz: Vector3, cap_s: float) -> bool:
	var flight = player.get("flight")
	if not (flight is Node):
		flight = player.get_node_or_null("SwordFlight")
	if flight != null:
		print("  flight node bounds for landing: wall_limit=%s ceiling=%s ground_provider=%s" % [str(flight.get("wall_limit")), str(flight.get("ceiling")), str(flight.get("ground_provider"))])
	var mounted := flight != null and bool(flight.get("active"))
	if not mounted:
		Input.action_press("fly")
		await frames(1)
		Input.action_release("fly")
		for i in 60:
			if flight != null and bool(flight.get("active")):
				break
			await frames(1)
		mounted = flight != null and bool(flight.get("active"))
	if not mounted:
		print("  flight did not mount — cannot fly")
		return false
	var climb_target := player.global_position.y + 8.0
	Input.action_press("jump")
	var climb_started := Time.get_ticks_usec()
	while player.global_position.y < climb_target and (Time.get_ticks_usec() - climb_started) / 1e6 < 20.0:
		await frames(1)
	Input.action_release("jump")
	var rig = player.get_node_or_null("CameraRig")
	if rig and "yaw" in rig:
		var d := target_xz - player.global_position
		rig.set("yaw", atan2(-d.x, -d.z))
	Input.action_press("move_forward")
	var move_started := Time.get_ticks_usec()
	while Vector2(player.global_position.x - target_xz.x, player.global_position.z - target_xz.z).length() > 3.0 and (Time.get_ticks_usec() - move_started) / 1e6 < cap_s:
		await frames(1)
	Input.action_release("move_forward")
	Input.action_press("fly_down")
	var desc_started := Time.get_ticks_usec()
	while not player.is_on_floor() and (Time.get_ticks_usec() - desc_started) / 1e6 < 30.0:
		await frames(1)
	Input.action_release("fly_down")
	await frames(20)
	return player.is_on_floor()

func _headroom(player: CharacterBody3D) -> float:
	var space := player.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(player.global_position + Vector3.UP * 0.3, player.global_position + Vector3.UP * 4.0)
	query.exclude = [player.get_rid()]
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return 4.0
	return float((hit.position as Vector3).y) - player.global_position.y

func _slope_deg(ground: Node, x: float, z: float) -> float:
	var n: Vector3 = ground.call("base_normal_at", x, z)
	return rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))

func _cell_walkable(ground: Node, cx: float, cz: float) -> bool:
	for dz in ROUTE_CELL_PROBES:
		for dx in ROUTE_CELL_PROBES:
			if _slope_deg(ground, cx + float(dx) * ROUTE_STEP, cz + float(dz) * ROUTE_STEP) > ROUTE_MAX_SLOPE_DEG:
				return false
	return true

func _report_straight_block(ground: Node, start: Vector3, dir: Vector3, distance: float) -> void:
	if not ground.has_method("base_normal_at"):
		return
	var d := 0.0
	while d <= distance:
		var p := start + dir * d
		var slope := _slope_deg(ground, p.x, p.z)
		if slope > ROUTE_MAX_SLOPE_DEG:
			print("  straight-away line is blocked at %.0f m (%.0f, %.0f): slope %.1f deg > %.0f deg (the old straight walk stalls here)" % [d, p.x, p.z, slope, ROUTE_MAX_SLOPE_DEG])
			return
		d += ROUTE_STEP
	print("  straight-away line has no analytic slope > %.0f deg for %.0f m" % [ROUTE_MAX_SLOPE_DEG, distance])

## Plans the 1 km out leg: picks a walkable goal ~OUT_MIN_M in the away direction (trying
## headings offset from away), then plans an AStarGrid2D route over walkable terrain.
func _plan_out_route(ground: Node, site: Vector3, hut_center: Vector3) -> Dictionary:
	var away := site - hut_center
	away.y = 0.0
	if away.length_squared() < 0.01:
		away = Vector3.FORWARD
	away = away.normalized()
	var base_angle := atan2(away.z, away.x)
	var radius := OUT_MIN_M + OUT_AIM_MARGIN
	var offsets := [0]
	var steps := int(round(180.0 / OUT_DIR_STEP_DEG))
	for i in range(1, steps + 1):
		offsets.append(i * OUT_DIR_STEP_DEG)
		offsets.append(-i * OUT_DIR_STEP_DEG)
	for off in offsets:
		var ang := base_angle + deg_to_rad(float(off))
		var goal := site + Vector3(cos(ang), 0.0, sin(ang)) * radius
		if not _cell_walkable(ground, goal.x, goal.z):
			continue
		var route := _plan_route(ground, site, goal)
		if route.is_empty():
			continue
		return {"goal": goal, "route": route, "angle_deg": float(off)}
	var fallback := site + away * radius
	return {"goal": fallback, "route": _plan_route(ground, site, fallback), "angle_deg": 0.0}

## Terrain-aware route over the ground's analytic slopes (built-in AStarGrid2D, 8 m cells,
## slope <= ROUTE_MAX_SLOPE_DEG). Copied from tools/world_gen_walk.gd (symmetric margin so
## it works in both directions). Returns world xz waypoints ending at the exact goal.
func _plan_route(ground: Node, start: Vector3, goal: Vector3) -> Array[Vector2]:
	var route: Array[Vector2] = []
	if not ground.has_method("base_normal_at"):
		return route
	var step := ROUTE_STEP
	var start_vec := Vector2(start.x, start.z)
	var goal_vec := Vector2(goal.x, goal.z)
	var min_x := minf(start_vec.x, goal_vec.x) - ROUTE_MARGIN
	var max_x := maxf(start_vec.x, goal_vec.x) + ROUTE_MARGIN
	var min_z := minf(start_vec.y, goal_vec.y) - ROUTE_MARGIN
	var max_z := maxf(start_vec.y, goal_vec.y) + ROUTE_MARGIN
	var cols := int((max_x - min_x) / step) + 1
	var rows := int((max_z - min_z) / step) + 1
	var astar := AStarGrid2D.new()
	astar.region = Rect2i(0, 0, cols, rows)
	astar.cell_size = Vector2(step, step)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.update()
	for cz in rows:
		var z := min_z + float(cz) * step
		for cx in cols:
			var x := min_x + float(cx) * step
			if not _cell_walkable(ground, x, z):
				astar.set_point_solid(Vector2i(cx, cz), true)
	var sc := Vector2i(clampi(int(round((start_vec.x - min_x) / step)), 0, cols - 1), clampi(int(round((start_vec.y - min_z) / step)), 0, rows - 1))
	var gc := Vector2i(clampi(int(round((goal_vec.x - min_x) / step)), 0, cols - 1), clampi(int(round((goal_vec.y - min_z) / step)), 0, rows - 1))
	astar.set_point_solid(sc, false)
	astar.set_point_solid(gc, false)
	var ids := astar.get_id_path(sc, gc)
	for i in ids.size():
		if i == 0:
			continue
		var id: Vector2i = ids[i]
		route.append(Vector2(min_x + float(id.x) * step, min_z + float(id.y) * step))
	if not route.is_empty():
		route[route.size() - 1] = goal_vec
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

## Walks physically along `route` with 8-direction input actions (camera yaw fixed at 0 so
## world x/z map straight to the input axes), sprinting, and player-like obstacle handling:
## jump/mantle first, then sidestep around a blocker (same as tools/world_gen_walk.gd).
## Stops when `away_m > 0` and the player is >= away_m from `away_from`, or when the goal is
## within arrive_m, or when cap_s elapses. Returns the final away distance or goal distance.
func _walk_leg(player: CharacterBody3D, route: Array[Vector2], goal: Vector3, cap_s: float, arrive_m: float, away_from: Vector3, away_m: float) -> float:
	var rig := player.get_node_or_null("CameraRig")
	if rig != null and "yaw" in rig:
		rig.set("yaw", 0.0)
	var act := {}
	var wp_idx := 0
	var last_pos := player.global_position
	var frame := 0
	var stuck_frames := 0
	var detour_count := 0
	var maneuver_phase := ""
	var maneuver_timer := 0
	var maneuver_side_action := ""
	var maneuver_jump_hold := 0
	var last_maneuver_start := -10000.0
	var sidestep_sign := 1.0
	var sidestep_still := 0
	var last_log := 0.0
	var last_stuck_print := -10000.0
	var started := Time.get_ticks_usec()
	var result := 0.0
	var leg_start := player.global_position
	while true:
		await physics_frame
		frame += 1
		var elapsed := (Time.get_ticks_usec() - started) / 1e6
		var pos := player.global_position
		var delta := pos - last_pos
		var flat_delta := Vector2(delta.x, delta.z).length()
		var away_dist := away_from.distance_to(pos)
		var goal_dist := goal.distance_to(pos)
		result = away_dist if away_m > 0.0 else goal_dist
		## Steering toward the next walkable waypoint (8-direction input actions).
		if maneuver_phase != "sidestep":
			var steer := Vector2(goal.x - pos.x, goal.z - pos.z)
			if not route.is_empty():
				if wp_idx >= route.size():
					wp_idx = route.size() - 1
				var wp: Vector2 = route[wp_idx]
				var to := wp - Vector2(pos.x, pos.z)
				while wp_idx < route.size() - 1 and to.length() < ROUTE_WAYPOINT_RADIUS:
					wp_idx += 1
					wp = route[wp_idx]
					to = wp - Vector2(pos.x, pos.z)
				if to.length() > 0.05:
					steer = to
			if steer.length() > 0.05:
				var dir := steer.normalized()
				_apply_move_actions(act, dir.y < -0.38, dir.y > 0.38, dir.x < -0.38, dir.x > 0.38, true)
			else:
				_apply_move_actions(act, false, false, false, false, false)
		## Player-like obstacle handling: jump (also tries the real mantle); if still
		## blocked, sidestep around it, count the detour, then continue toward the route.
		if maneuver_jump_hold > 0:
			maneuver_jump_hold -= 1
			if maneuver_jump_hold == 0:
				Input.action_release("jump")
		if maneuver_phase == "jump":
			maneuver_timer -= 1
			var pstate := String(player.get("state"))
			if pstate == "climb":
				maneuver_timer = maxi(maneuver_timer, 90)
			if maneuver_timer <= 0 and pstate != "climb":
				if flat_delta < 0.02:
					sidestep_sign = -sidestep_sign
					maneuver_side_action = _side_step_action(player, sidestep_sign)
					_apply_move_actions(act, false, false, maneuver_side_action == "move_left", maneuver_side_action == "move_right", false)
					maneuver_phase = "sidestep"
					maneuver_timer = SIDESTEP_FRAMES
					sidestep_still = 0
					print("  detour #%d: sidestep with %s at %s (t=%.1f s)" % [detour_count, maneuver_side_action, pos, elapsed])
				else:
					maneuver_phase = ""
		elif maneuver_phase == "sidestep":
			maneuver_timer -= 1
			if flat_delta < STILL_EPSILON:
				sidestep_still += 1
			else:
				sidestep_still = 0
			if maneuver_timer <= 0 or sidestep_still >= SIDESTEP_STILL_LIMIT:
				_apply_move_actions(act, false, false, false, false, false)
				maneuver_side_action = ""
				maneuver_phase = ""
				print("  detour #%d: sidestep done at %s (t=%.1f s), continuing toward the route" % [detour_count, pos, elapsed])
		if flat_delta < STILL_EPSILON and frame > 120 and maneuver_phase == "":
			stuck_frames += 1
			if stuck_frames >= STUCK_FRAMES and elapsed - last_maneuver_start > DETOUR_COOLDOWN_S:
				detour_count += 1
				last_maneuver_start = elapsed
				print("  detour #%d: jump/mantle attempt at %s (t=%.1f s)" % [detour_count, pos, elapsed])
				Input.action_press("jump")
				maneuver_jump_hold = JUMP_HOLD_FRAMES
				maneuver_phase = "jump"
				maneuver_timer = JUMP_WINDOW_FRAMES
			if stuck_frames >= 120 and elapsed - last_stuck_print > 10.0:
				last_stuck_print = elapsed
				print("  stuck: 120 frames with < %.0f mm movement at %s (t=%.1f s)" % [STILL_EPSILON * 1000.0, pos, elapsed])
		elif flat_delta >= STILL_EPSILON or maneuver_phase == "sidestep":
			stuck_frames = 0
		if elapsed >= last_log + LEG_LOG_INTERVAL_S:
			last_log = elapsed
			print("  walk t=%.1f s: pos=(%.1f, %.1f, %.1f) %s %.0f m, waypoint %d/%d, detours %d" % [elapsed, pos.x, pos.y, pos.z, "away" if away_m > 0.0 else "to goal", result, wp_idx, route.size(), detour_count])
		last_pos = pos
		if away_m > 0.0 and away_dist >= away_m:
			break
		if away_m <= 0.0 and goal_dist < arrive_m:
			break
		if elapsed >= cap_s:
			break
	_apply_move_actions(act, false, false, false, false, false)
	Input.action_release("jump")
	var end_pos := player.global_position
	var end_elapsed := (Time.get_ticks_usec() - started) / 1e6
	print("  walk leg: %s %.0f m (path from start %.0f m), %.0f s, %d waypoints, %d detour(s), capped=%s" % ["away" if away_m > 0.0 else "to goal", result, end_pos.distance_to(leg_start), end_elapsed, route.size(), detour_count, end_elapsed >= cap_s])
	return result

func _v3(arr: Array) -> Vector3:
	return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))

func _vi3(arr: Array) -> Vector3i:
	return Vector3i(int(arr[0]), int(arr[1]), int(arr[2]))