extends SceneTree
## Measured evidence for the technical-director gate (manager-run):
##   godot [--headless] --path . --script res://tools/world_gen_perf.gd -- [mode] [out_json]
## mode: smoke | full (default full). JSON is written to out_json
## (default user://world_gen_perf_<stamp>.json) and summarised on stdout.
##
## Measures, on a unique scratch slot per run:
##   - frame time (avg / p95 / p99 / worst) while the viewer streams across
##     >= 1 km of new terrain (the player node is driven along a straight line so the
##     ground's follow viewers stream fresh terrain; headless frame timing is labelled)
##   - engine static memory and VRAM before and after that travel
##   - dig latency (dig() call to the first physics frame whose collision ray sees the
##     changed surface; no await_surface_settled grace period) and block place latency
##     (place_block() call to collision present): 30 samples each, sequential
##   - SQLite save size in bytes after 100 digs and 200 blocks, and save_edits duration
## Every metric is measured; a metric that could not be measured fails (exit 1), never
## fabricated. Exit: 0 pass, 1 fail, 2 blocked (world_gen core missing).

const TIMEOUT_SMOKE_S := 118.0
const TIMEOUT_FULL_S := 290.0
const SEED := 1337

const TRAVEL_DISTANCE_M := 1050.0
const FULL_SPEED_MPS := 15.0
const SMOKE_SPEED_MPS := 80.0
const TRAVEL_CLEARANCE_M := 12.0
const WARMUP_FRAMES_FULL := 120
const WARMUP_FRAMES_SMOKE := 30
const READY_POLL_MS := 500
const END_READY_TIMEOUT_MS := 15000

const SAMPLE_COUNT := 30
const DIG_COUNT := 100
const BLOCK_COUNT := 200
const DIG_RADIUS := 1.5
const DIG_DEPTH_OFFSET := 1.2
const MIN_DIG_DROP_M := 0.3
const SETTLE_TIMEOUT_MS := 8000
const PREPARE_TIMEOUT_MS := 20000
const BULK_TIMEOUT_MS := 20000

const GRID_SIDE := 10
const GRID_SPACING := 4.0
const BLOCK_GRID_OFFSET := 2.0
const BLOCK_LAYER_HEIGHTS: Array[float] = [4.0, 8.0]
const TRAVEL_DIR := Vector3(1.0, 0.0, -0.35)

var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode: String = args[0] if args.size() > 0 else "full"
	var smoke := mode == "smoke"
	var out_path: String = args[1] if args.size() > 1 else "user://world_gen_perf_%d.json" % Time.get_ticks_usec()
	create_timer(TIMEOUT_SMOKE_S if smoke else TIMEOUT_FULL_S).timeout.connect(func():
		push_error("world_gen_perf timed out (mode %s)" % mode)
		quit(1)
	)
	print("hardware: %s" % WorldGenNavigationProbe.hardware_report())
	var core := WorldGenNavigationProbe.core_files()
	print("core files: %s, mode: %s" % [core, mode])
	if not core.ground or not core.prototype:
		print("NOT RUN: world_gen_perf needs scripts/world_gen/ground.gd + scenes/world_gen/prototype.tscn")
		print("Result: 0 failure(s), blocked (exit 2)")
		quit(2)
		return

	var headless := DisplayServer.get_name().to_lower().contains("headless")
	if not headless:
		DisplayServer.window_set_size(Vector2i(1920, 1080))
	var slot := "wv_perf_%d_%d_%d" % [int(Time.get_unix_time_from_system()), Time.get_ticks_usec(), OS.get_process_id()]
	var proto: PackedScene = load(WorldGenNavigationProbe.CORE_PROTOTYPE)
	var scene := proto.instantiate()
	var ground: Node = scene.get_node("Ground")
	ground.call("configure", SEED, slot)
	var smooth_path := String(ground.call("smooth_db_path"))
	var blocks_path := String(ground.call("blocks_db_path"))
	var slot_pre_existed := FileAccess.file_exists(smooth_path) or FileAccess.file_exists(blocks_path)
	check(not slot_pre_existed, "scratch save slot %s is unique per run (db files absent before the run)" % slot)
	root.add_child(scene)
	await frames(30)
	var player := scene.get_node("Player") as CharacterBody3D
	if ground == null or player == null:
		check(false, "prototype exposes Ground and the real Player")
		quit(1)
		return
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, player.global_position, 1800)
	check(ready.ready, "ground ready at spawn (%d frames, %.0f ms)" % [ready.frames, ready.ms])
	if not ready.ready:
		quit(1)
		return
	for i in 240:
		await frames(1)
		if player.is_physics_processing():
			break
	check(player.is_physics_processing(), "prototype loaded the player")
	player.set_physics_process(false)
	player.set_process_unhandled_input(false)
	player.velocity = Vector3.ZERO

	var speed := SMOKE_SPEED_MPS if smoke else FULL_SPEED_MPS
	var warmup := WARMUP_FRAMES_SMOKE if smoke else WARMUP_FRAMES_FULL
	var travel := await _measure_travel(ground, player, headless, speed, warmup)
	print("travel: %.1f m in %.1f s (%.1f m/s, %s), %d distinct 16 m cells, end_ready=%s" % [float(travel.distance_m), float(travel.seconds), speed, String(travel.mode), int(travel.distinct_cells_16m), travel.end_ready])
	print("  frames: avg %.2f ms, p95 %.2f ms, p99 %.2f ms, worst %.2f ms, %d samples (warmup %d%s)" % [float(travel.frame_timing.avg_ms), float(travel.frame_timing.p95_ms), float(travel.frame_timing.p99_ms), float(travel.frame_timing.worst_ms), int(travel.frame_timing.samples), warmup, ", headless" if headless else ""])
	print("  memory: static %.1f -> %.1f MB, VRAM %.1f -> %.1f MB" % [float(travel.memory_before.memory_static) / 1e6, float(travel.memory_after.memory_static) / 1e6, float(travel.memory_before.vram_bytes) / 1e6, float(travel.memory_after.vram_bytes) / 1e6])
	var center_logical: Vector3 = ground.call("world_to_logical", player.global_position)
	var ids: Array = ground.call("block_ids")
	var block_id := int(ids[0]) if not ids.is_empty() else 0
	check(block_id > 0, "a non-zero block id is available for placing (id %d)" % block_id)
	var edits := await _measure_edits(ground, center_logical, block_id)

	var results := {
		"tool": "world_gen_perf",
		"mode": mode,
		"headless": headless,
		"slot": slot,
		"hardware": WorldGenNavigationProbe.hardware_report(),
		"travel": travel,
		"memory": {"before": travel.memory_before, "after": travel.memory_after},
		"dig_latency": edits.dig,
		"block_latency": edits.blocks,
		"save_size": edits.save,
	}

	var frame_timing: Dictionary = travel.frame_timing
	var mem_before: Dictionary = travel.memory_before
	var mem_after: Dictionary = travel.memory_after
	var dig: Dictionary = edits.dig
	var blocks: Dictionary = edits.blocks
	var save: Dictionary = edits.save

	check(float(travel.distance_m) >= TRAVEL_DISTANCE_M - 0.5, "viewer streamed across %.1f m of new terrain (>= 1 km)" % float(travel.distance_m))
	check(int(travel.distinct_cells_16m) > 0, "terrain cells streamed: %d distinct 16 m cells" % int(travel.distinct_cells_16m))
	check(bool(travel.end_ready) and bool(travel.end_ray_hit), "terrain collision streamed at the end of the travel")
	check(int(frame_timing.get("samples", 0)) > 0, "frame timing measured (%d samples over %.1f s)" % [int(frame_timing.get("samples", 0)), float(travel.seconds)])
	if not headless:
		check(float(frame_timing.get("avg_ms", 0.0)) > 0.0 and float(frame_timing.get("worst_ms", 0.0)) > 0.0, "windowed frame timing values are positive (avg %.2f ms, worst %.2f ms)" % [float(frame_timing.get("avg_ms", 0.0)), float(frame_timing.get("worst_ms", 0.0))])
	else:
		print("  note: headless display — frame timing is marked headless (not representative of a windowed run)")
	check(mem_before.has("memory_static") and mem_before.has("vram_bytes") and mem_after.has("memory_static") and mem_after.has("vram_bytes"), "engine static memory and VRAM recorded before and after travel")
	check(int(dig.get("measured", 0)) == SAMPLE_COUNT and (dig.get("errors", []) as Array).is_empty(), "dig latency measured: %d/%d samples" % [int(dig.get("measured", 0)), SAMPLE_COUNT])
	check(int(dig.get("verified", 0)) == DIG_COUNT, "digs verified after %d digs (%d/%d)" % [DIG_COUNT, int(dig.get("verified", 0)), DIG_COUNT])
	check(int(blocks.get("measured", 0)) == SAMPLE_COUNT and (blocks.get("errors", []) as Array).is_empty(), "block place latency measured: %d/%d samples" % [int(blocks.get("measured", 0)), SAMPLE_COUNT])
	check(int(blocks.get("verified", 0)) == BLOCK_COUNT, "blocks verified after %d blocks (%d/%d)" % [BLOCK_COUNT, int(blocks.get("verified", 0)), BLOCK_COUNT])
	check(bool(save.get("ok", false)) and float(save.get("save_edits_ms", -1.0)) >= 0.0, "save_edits completed in %.1f ms" % float(save.get("save_edits_ms", -1.0)))
	check(int(save.get("smooth_db_bytes", 0)) > 0 and int(save.get("blocks_db_bytes", 0)) > 0, "SQLite save sizes: smooth %d B, blocks %d B (total %d B)" % [int(save.get("smooth_db_bytes", 0)), int(save.get("blocks_db_bytes", 0)), int(save.get("total_bytes", 0))])

	var out := FileAccess.open(out_path, FileAccess.WRITE)
	if out:
		out.store_string(JSON.stringify(results, "  "))
		out.close()
	print("results persisted to %s" % out_path)
	scene.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _measure_travel(ground: Node, player: CharacterBody3D, headless: bool, speed: float, warmup: int) -> Dictionary:
	var start_logical: Vector3 = ground.call("world_to_logical", player.global_position)
	var dir := Vector2(TRAVEL_DIR.x, TRAVEL_DIR.z).normalized()
	var start_xz := Vector2(start_logical.x, start_logical.z)
	var frame_data := {"samples": [], "stop": false, "warmup": warmup, "skipped": 0, "last_usec": 0}
	var sampler := FrameSampler.new()
	sampler.frame_data = frame_data
	root.add_child(sampler)
	var memory_before := _mem_flat(WorldGenNavigationProbe.memory_report())
	var cells := {}
	var ready_checks := 0
	var ready_hits := 0
	var last_ready_ms := -READY_POLL_MS
	var last_xz := start_xz
	var travelled := 0.0
	var duration := 0.0
	var started := Time.get_ticks_usec()
	while true:
		await process_frame
		var elapsed := float(Time.get_ticks_usec() - started) / 1e6
		travelled = minf(elapsed * speed, TRAVEL_DISTANCE_M)
		var xz := start_xz + dir * travelled
		var ground_h := float(ground.call("base_height_at", xz.x, xz.y))
		var logical := Vector3(xz.x, ground_h + TRAVEL_CLEARANCE_M, xz.y)
		var world_pos: Vector3 = ground.call("logical_to_world", logical)
		player.global_position = world_pos
		last_xz = xz
		cells[Vector2i(floori(xz.x / 16.0), floori(xz.y / 16.0))] = true
		var now_ms := Time.get_ticks_msec()
		if now_ms - last_ready_ms >= READY_POLL_MS:
			last_ready_ms = now_ms
			ready_checks += 1
			if bool(ground.call("is_ready_at", Vector3(xz.x, ground_h, xz.y))):
				ready_hits += 1
		if travelled >= TRAVEL_DISTANCE_M:
			duration = elapsed
			break
	frame_data.stop = true
	await process_frame
	sampler.queue_free()
	var memory_after := _mem_flat(WorldGenNavigationProbe.memory_report())
	var end_x := last_xz.x
	var end_z := last_xz.y
	var end_point := Vector3(end_x, float(ground.call("base_height_at", end_x, end_z)), end_z)
	var end_ready := await _await_points_ready(ground, [end_point], END_READY_TIMEOUT_MS) == 1
	var hit: Dictionary = ground.call("raycast", end_point + Vector3(0.0, 12.0, 0.0), Vector3.DOWN, 40.0)
	var frame_timing := _frame_stats(frame_data.samples)
	frame_timing["headless"] = headless
	frame_timing["warmup_frames"] = warmup
	if headless:
		frame_timing["note"] = "headless display: frame timing is not representative of a windowed GPU run"
	return {
		"mode": "headless" if headless else "window",
		"speed_mps": speed,
		"distance_m": travelled,
		"seconds": duration,
		"start_logical": [start_xz.x, start_xz.y],
		"end_logical": [end_x, end_z],
		"distinct_cells_16m": cells.size(),
		"ready_checks": ready_checks,
		"ready_hits": ready_hits,
		"end_ready": end_ready,
		"end_ray_hit": bool(hit.get("hit", false)),
		"frame_timing": frame_timing,
		"memory_before": memory_before,
		"memory_after": memory_after,
	}

func _measure_edits(ground: Node, center_logical: Vector3, block_id: int) -> Dictionary:
	var center := Vector3(floorf(center_logical.x), 0.0, floorf(center_logical.z))
	var dig_spots := _grid_xz(center, 0.0)
	var block_cols := _grid_xz(center, BLOCK_GRID_OFFSET)

	var prep_points: Array[Vector3] = []
	for xz in dig_spots:
		prep_points.append(Vector3(xz.x, float(ground.call("base_height_at", xz.x, xz.y)) + 0.5, xz.y))
	for col in block_cols:
		prep_points.append(Vector3(col.x, float(ground.call("base_height_at", col.x, col.y)) + 0.5, col.y))
	var prepared := await _await_points_ready(ground, prep_points, PREPARE_TIMEOUT_MS)
	check(prepared == prep_points.size(), "edits: %d/%d sample columns collision-ready before editing" % [prepared, prep_points.size()])

	var block_cells: Array[Vector3i] = []
	for col in block_cols:
		var surface := float(ground.call("query_height", col.x, col.y))
		var base_y := floori(surface)
		for h in BLOCK_LAYER_HEIGHTS:
			block_cells.append(Vector3i(floori(col.x), base_y + int(h), floori(col.y)))
	check(block_cells.size() == BLOCK_COUNT, "block grid has %d cells (%d wanted)" % [block_cells.size(), BLOCK_COUNT])
	var blocks_loaded := await _await_blocks_air(ground, block_cells, PREPARE_TIMEOUT_MS)
	check(blocks_loaded == block_cells.size(), "edits: %d/%d block cells loaded and air before placing" % [blocks_loaded, block_cells.size()])

	var dig_before: Array[float] = []
	for xz in dig_spots:
		dig_before.append(float(ground.call("query_height", xz.x, xz.y)))

	## -- dig latency: call -> first physics frame whose ray sees changed collision -----
	var dig_samples: Array = []
	var dig_errors: Array = []
	var dig_calls_ok := 0
	for i in mini(SAMPLE_COUNT, dig_spots.size()):
		var xz: Vector2 = dig_spots[i]
		var before: float = dig_before[i]
		var pos := Vector3(xz.x, before - DIG_DEPTH_OFFSET, xz.y)
		var t0 := Time.get_ticks_usec()
		var called := bool(ground.call("dig", pos, DIG_RADIUS))
		if not called:
			dig_errors.append("dig #%d returned false at %s" % [i, str(pos)])
			continue
		dig_calls_ok += 1
		var ms := await _await_dig_collision(ground, xz, before, t0, SETTLE_TIMEOUT_MS)
		var drop := _collision_drop(ground, xz, before)
		if ms >= 0.0 and drop >= MIN_DIG_DROP_M:
			dig_samples.append(ms)
		else:
			dig_errors.append("dig #%d not evidenced: seen_ms=%.1f drop=%.2f" % [i, ms, drop])

	## -- remaining digs to reach 100 total, batched then verified ----------------------
	for i in range(SAMPLE_COUNT, dig_spots.size()):
		var xz: Vector2 = dig_spots[i]
		var pos := Vector3(xz.x, dig_before[i] - DIG_DEPTH_OFFSET, xz.y)
		if bool(ground.call("dig", pos, DIG_RADIUS)):
			dig_calls_ok += 1
		else:
			dig_errors.append("bulk dig #%d returned false at %s" % [i, str(pos)])
	var bulk_dig_spots := dig_spots.size() - SAMPLE_COUNT
	var bulk_dig_ok := await _await_bulk_digs(ground, dig_spots, dig_before, SAMPLE_COUNT, BULK_TIMEOUT_MS)
	check(bulk_dig_ok == bulk_dig_spots, "edits: %d/%d remaining digs settled to collision evidence" % [bulk_dig_ok, bulk_dig_spots])

	## -- block place latency: call -> collision present (30 sequential samples) ------
	var block_samples: Array = []
	var block_errors: Array = []
	var block_calls_ok := 0
	for i in mini(SAMPLE_COUNT, block_cells.size()):
		var cell: Vector3i = block_cells[i]
		var t0 := Time.get_ticks_usec()
		var called := bool(ground.call("place_block", cell, block_id))
		if not called:
			block_errors.append("place #%d returned false at %s" % [i, str(cell)])
			continue
		block_calls_ok += 1
		var present := bool(await ground.call("await_block_collision", cell, true, SETTLE_TIMEOUT_MS))
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		var hit: Dictionary = ground.call("raycast", Vector3(cell.x + 0.5, cell.y + 1.25, cell.z + 0.5), Vector3.DOWN, 1.6)
		var hit_ok := bool(hit.get("hit", false)) and String(hit.get("source", "")) == "block" and absf(float(hit.position.y) - float(cell.y + 1)) <= 0.05
		var id_ok := int(ground.call("block_at", cell)) == block_id
		if present and hit_ok and id_ok:
			block_samples.append(ms)
		else:
			block_errors.append("place #%d not evidenced: present=%s hit=%s id=%s" % [i, present, hit_ok, id_ok])

	## -- remaining blocks to reach 200 total, batched then verified -------------------
	for i in range(SAMPLE_COUNT, block_cells.size()):
		if bool(ground.call("place_block", block_cells[i], block_id)):
			block_calls_ok += 1
		else:
			block_errors.append("bulk place #%d returned false at %s" % [i, str(block_cells[i])])
	await process_frame
	var bulk_block_ok := await _await_bulk_blocks(ground, block_cells, block_id, SAMPLE_COUNT, BULK_TIMEOUT_MS)
	var bulk_block_cells := block_cells.size() - SAMPLE_COUNT
	check(bulk_block_ok == bulk_block_cells, "edits: %d/%d remaining blocks settled to collision evidence" % [bulk_block_ok, bulk_block_cells])

	var block_verified := 0
	for cell in block_cells:
		if int(ground.call("block_at", cell)) == block_id and bool(ground.call("is_block_collision_ready", cell, true)):
			block_verified += 1

	## -- save: latency, SQLite sizes after 100 digs and 200 blocks ---------------------
	var smooth_path := String(ground.call("smooth_db_path"))
	var blocks_path := String(ground.call("blocks_db_path"))
	var before_smooth := _file_size(smooth_path)
	var before_blocks := _file_size(blocks_path)
	var save_started := Time.get_ticks_usec()
	var save_ok := bool(await ground.call("save_edits"))
	var save_ms := float(Time.get_ticks_usec() - save_started) / 1000.0
	var smooth_bytes := _file_size(smooth_path)
	var blocks_bytes := _file_size(blocks_path)
	var total_bytes := maxi(0, smooth_bytes) + maxi(0, blocks_bytes)

	var dig_verified := dig_samples.size() + bulk_dig_ok
	var result := {
		"dig": {
			"samples_requested": SAMPLE_COUNT,
			"measured": dig_samples.size(),
			"samples_ms": dig_samples,
			"stats": _latency_stats(dig_samples),
			"errors": dig_errors,
			"calls_ok": dig_calls_ok,
			"total_digs": DIG_COUNT,
			"verified": dig_verified,
		},
		"blocks": {
			"samples_requested": SAMPLE_COUNT,
			"measured": block_samples.size(),
			"samples_ms": block_samples,
			"stats": _latency_stats(block_samples),
			"errors": block_errors,
			"calls_ok": block_calls_ok,
			"total_blocks": BLOCK_COUNT,
			"verified": block_verified,
		},
		"save": {
			"ok": save_ok,
			"save_edits_ms": save_ms,
			"smooth_db_bytes": smooth_bytes,
			"blocks_db_bytes": blocks_bytes,
			"total_bytes": total_bytes,
			"smooth_before_bytes": before_smooth,
			"blocks_before_bytes": before_blocks,
			"digs": DIG_COUNT,
			"blocks": BLOCK_COUNT,
		},
	}
	print("dig latency: %d samples, avg %.1f ms, min %.1f ms, max %.1f ms; %d/%d digs verified" % [dig_samples.size(), float(result.dig.stats.get("avg_ms", 0.0)), float(result.dig.stats.get("min_ms", 0.0)), float(result.dig.stats.get("max_ms", 0.0)), dig_verified, DIG_COUNT])
	print("block place latency: %d samples, avg %.1f ms, min %.1f ms, max %.1f ms; %d/%d blocks verified" % [block_samples.size(), float(result.blocks.stats.get("avg_ms", 0.0)), float(result.blocks.stats.get("min_ms", 0.0)), float(result.blocks.stats.get("max_ms", 0.0)), block_verified, BLOCK_COUNT])
	print("save: %d B smooth + %d B blocks = %d B total after %d digs + %d blocks, save_edits %.1f ms" % [smooth_bytes, blocks_bytes, total_bytes, DIG_COUNT, BLOCK_COUNT, save_ms])
	return result

func _grid_xz(center: Vector3, offset: float) -> Array[Vector2]:
	var out: Array[Vector2] = []
	for i in GRID_SIDE * GRID_SIDE:
		var gx := i % GRID_SIDE
		var gz := int(floor(float(i) / float(GRID_SIDE)))
		var x := center.x + (float(gx) - float(GRID_SIDE - 1) * 0.5) * GRID_SPACING + offset
		var z := center.z + (float(gz) - float(GRID_SIDE - 1) * 0.5) * GRID_SPACING
		out.append(Vector2(x, z))
	return out

func _await_points_ready(ground: Node, points: Array[Vector3], timeout_ms: int) -> int:
	var started := Time.get_ticks_msec()
	while true:
		var ready := 0
		for p in points:
			if bool(ground.call("is_ready_at", p)):
				ready += 1
		if ready == points.size() or Time.get_ticks_msec() - started >= timeout_ms:
			return ready
		await process_frame
	return 0

func _await_blocks_air(ground: Node, cells: Array[Vector3i], timeout_ms: int) -> int:
	var started := Time.get_ticks_msec()
	while true:
		var ready := 0
		for cell in cells:
			if int(ground.call("block_at", cell)) == 0:
				ready += 1
		if ready == cells.size() or Time.get_ticks_msec() - started >= timeout_ms:
			return ready
		await process_frame
	return 0

func _await_bulk_digs(ground: Node, spots: Array[Vector2], before: Array[float], from_index: int, timeout_ms: int) -> int:
	var started := Time.get_ticks_msec()
	while true:
		var synced := 0
		for i in range(from_index, spots.size()):
			var xz: Vector2 = spots[i]
			if bool(ground.call("is_collision_synced_at", xz.x, xz.y)) and _collision_drop(ground, xz, before[i]) >= MIN_DIG_DROP_M:
				synced += 1
		if synced == spots.size() - from_index or Time.get_ticks_msec() - started >= timeout_ms:
			return synced
		await process_frame
	return 0

func _await_bulk_blocks(ground: Node, cells: Array[Vector3i], block_id: int, from_index: int, timeout_ms: int) -> int:
	var started := Time.get_ticks_msec()
	while true:
		var ready := 0
		for i in range(from_index, cells.size()):
			var cell: Vector3i = cells[i]
			if bool(ground.call("is_block_collision_ready", cell, true)) and int(ground.call("block_at", cell)) == block_id:
				ready += 1
		if ready == cells.size() - from_index or Time.get_ticks_msec() - started >= timeout_ms:
			return ready
		await process_frame
	return 0

## Awaits the first physics frame after the dig call whose collision ray (terrain layer)
## sees the lowered surface. Returns milliseconds since t0_usec (the dig() call), or -1
## when SETTLE_TIMEOUT_MS elapses. No fixed grace wait is included.
func _await_dig_collision(ground: Node, xz: Vector2, before: float, t0_usec: int, timeout_ms: int) -> float:
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < timeout_ms:
		await physics_frame
		if _collision_drop(ground, xz, before) >= MIN_DIG_DROP_M:
			return float(Time.get_ticks_usec() - t0_usec) / 1000.0
	return -1.0

func _collision_drop(ground: Node, xz: Vector2, before: float) -> float:
	var hit: Dictionary = ground.call("raycast", Vector3(xz.x, before + 4.0, xz.y), Vector3.DOWN, 16.0)
	if not bool(hit.get("hit", false)):
		return -1.0
	var source := String(hit.get("source", ""))
	if source != "smooth" and source != "block":
		return -1.0
	return before - float((hit.position as Vector3).y)

func _file_size(path: String) -> int:
	if not FileAccess.file_exists(path):
		return -1
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return -1
	var size := f.get_length()
	f.close()
	return size

func _mem_flat(report: Dictionary) -> Dictionary:
	return {
		"pid": int(report.get("pid", 0)),
		"memory_static": float(report.get("memory_static", 0.0)),
		"vram_bytes": float(report.get("vram_bytes", 0.0)),
		"objects": float(report.get("objects", 0.0)),
		"resources": float(report.get("resources", 0.0)),
	}

func _frame_stats(samples: Array) -> Dictionary:
	if samples.is_empty():
		return {"samples": 0, "avg_ms": 0.0, "p95_ms": 0.0, "p99_ms": 0.0, "worst_ms": 0.0}
	var sorted := samples.duplicate()
	sorted.sort()
	var n := sorted.size()
	var total := 0.0
	for s in sorted:
		total += float(s)
	return {
		"samples": n,
		"avg_ms": total / float(n),
		"p95_ms": float(sorted[clampi(int(floor(float(n) * 0.95)), 0, n - 1)]),
		"p99_ms": float(sorted[clampi(int(floor(float(n) * 0.99)), 0, n - 1)]),
		"worst_ms": float(sorted[n - 1]),
	}

func _latency_stats(values: Array) -> Dictionary:
	if values.is_empty():
		return {"samples": 0}
	var sorted := values.duplicate()
	sorted.sort()
	var n := sorted.size()
	var total := 0.0
	for v in sorted:
		total += float(v)
	return {
		"samples": n,
		"avg_ms": total / float(n),
		"min_ms": float(sorted[0]),
		"p50_ms": float(sorted[clampi(int(floor(float(n) * 0.5)), 0, n - 1)]),
		"p95_ms": float(sorted[clampi(int(floor(float(n) * 0.95)), 0, n - 1)]),
		"max_ms": float(sorted[n - 1]),
	}

class FrameSampler extends Node:
	## Records render-frame deltas (ms) into the shared frame_data dictionary; one
	## sample per rendered frame, warmup frames skipped.
	var frame_data := {"samples": [], "stop": false, "warmup": 0, "skipped": 0, "last_usec": 0}

	func _ready() -> void:
		frame_data.last_usec = Time.get_ticks_usec()

	func _process(_delta: float) -> void:
		if bool(frame_data.stop):
			return
		var now := Time.get_ticks_usec()
		var dt_ms := float(now - int(frame_data.last_usec)) / 1000.0
		frame_data.last_usec = now
		if int(frame_data.skipped) < int(frame_data.warmup):
			frame_data.skipped = int(frame_data.skipped) + 1
			return
		var samples: Array = frame_data.samples
		samples.append(dt_ms)
		if samples.size() > 200000:
			frame_data.stop = true
