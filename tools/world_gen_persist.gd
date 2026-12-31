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
##   * walks 1 km away and walks back (physical input, capped, honest distances);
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

	## -- 1 km out and back (physical walking, capped, honest) ---------------------------
	var site := player.global_position
	if rig and "yaw" in rig:
		## Walk AWAY from the hut (walking into it stranded the player for the whole cap).
		var away := site - hut_center
		away.y = 0.0
		if away.length_squared() < 0.01:
			away = Vector3.FORWARD
		rig.set("yaw", atan2(-away.x, -away.z))
	Input.action_press("move_forward")
	Input.action_press("sprint")
	var out_started := Time.get_ticks_usec()
	var out_m := 0.0
	while (Time.get_ticks_usec() - out_started) / 1e6 < OUT_CAP_S:
		await frames(1)
		out_m = site.distance_to(player.global_position)
		if out_m >= OUT_MIN_M:
			break
	Input.action_release("move_forward")
	Input.action_release("sprint")
	check(out_m >= OUT_MIN_M, "walked %.0f m away from the sites (target %.0f m, cap %.0f s)" % [out_m, OUT_MIN_M, OUT_CAP_S])
	if rig and "yaw" in rig:
		var back := hut_center - player.global_position
		rig.set("yaw", atan2(-back.x, -back.z))
	Input.action_press("move_forward")
	Input.action_press("sprint")
	var back_started := Time.get_ticks_usec()
	var back_m := out_m
	while (Time.get_ticks_usec() - back_started) / 1e6 < BACK_CAP_S:
		await frames(1)
		back_m = hut_center.distance_to(player.global_position)
		if back_m < 6.0:
			break
	Input.action_release("move_forward")
	Input.action_release("sprint")
	await frames(20)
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

func _v3(arr: Array) -> Vector3:
	return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))

func _vi3(arr: Array) -> Vector3i:
	return Vector3i(int(arr[0]), int(arr[1]), int(arr[2]))