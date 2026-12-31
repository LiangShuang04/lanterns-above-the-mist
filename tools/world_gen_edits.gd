extends SceneTree
## Edit-limit evidence for the dual-layer world (manager-run, window optional):
##   godot --path . --script res://tools/world_gen_edits.gd
## Blocked (exit 2) until scripts/world_gen/ground.gd + scenes/world_gen/prototype.tscn
## exist. The viewers stay at the spawn (the player never moves) while spheres are dug
## and blocks placed at increasing distances, so the probe measures the first-LOD edit
## limit: the largest distance at which an edit still LANDS — dig() returns true AND
## query_height changes within the bounded wait (height_at is immutable base noise and
## can never show an edit; query_height/raycast are the edit-aware queries). The block
## layer is measured with the exact-id round-trip place_block -> block_at -> remove_block.
## Every distance prints its own verdict; nothing is extrapolated.
## Exit codes: 0 pass, 1 fail, 2 blocked.

const TIMEOUT := 900.0
const DISTANCES: Array[float] = [2.0, 4.0, 8.0, 16.0, 32.0, 64.0, 128.0, 256.0]
const WAIT_FRAMES := 240

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("world_gen_edits timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame

func _run() -> void:
	print("hardware: %s" % WorldGenNavigationProbe.hardware_report())
	var core := WorldGenNavigationProbe.core_files()
	print("core files: %s" % core)
	if not core.ground or not core.prototype:
		print("NOT RUN: the edit-limit probe needs scripts/world_gen/ground.gd + scenes/world_gen/prototype.tscn")
		print("Result: 0 failure(s), blocked (exit 2)")
		quit(2)
		return
	var host := Node3D.new()
	root.add_child(host)
	var ground := WorldGenNavigationProbe.make_ground(host, 1337, "wv_edits_%d" % Time.get_ticks_usec())
	if ground == null:
		check(false, "ground.gd instantiates")
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	var spawn := Vector3(0, float(ground.call("height_at", 0, 0)) + 1.0, 0)
	ground.call("set_viewer_position", spawn + Vector3(0, 2, 0))
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, spawn, 1800)
	check(ready.ready, "ground ready at the spawn viewer (%d frames)" % ready.frames)
	if not ready.ready:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	var ids: Array = ground.call("block_ids")
	var block_id := int(ids[0]) if not ids.is_empty() else 1
	var smooth_limit := -1.0
	var block_limit := -1.0
	var forward := Vector3(0.0, 0.0, -1.0)
	for d in DISTANCES:
		var target := spawn + forward * float(d)
		var before: float = float(ground.call("query_height", target.x, target.z))
		var dug = ground.call("dig", Vector3(target.x, before, target.z), 1.5)
		var landed_frames := -1
		var after := before
		if bool(dug):
			for i in WAIT_FRAMES:
				await frames(1)
				after = float(ground.call("query_height", target.x, target.z))
				if absf(after - before) > 0.3:
					landed_frames = i
					break
		var smooth_landed := bool(dug) and landed_frames >= 0
		if smooth_landed:
			smooth_limit = float(d)
		print("dig at %5.1f m: returned %s, height %.2f -> %.2f, landed %s%s" % [float(d), dug, before, after, smooth_landed, "" if landed_frames >= 0 else " (waited %d frames)" % WAIT_FRAMES])

		var cell := Vector3i(int(floori(target.x)), int(floori(before)) + 1, int(floori(target.z)))
		var placed = ground.call("place_block", cell, block_id)
		var readback = int(ground.call("block_at", cell)) if bool(placed) else -99
		var removed = int(ground.call("remove_block", cell)) if bool(placed) else -99
		var block_landed := bool(placed) and readback == block_id and removed == block_id
		if block_landed:
			block_limit = float(d)
		print("place_block at %5.1f m: returned %s, block_at %s, remove_block %s" % [float(d), placed, readback, removed])
	check(smooth_limit >= 0.0, "smooth-layer edits land at least at the nearest distance (first-LOD limit measured: %.0f m)" % smooth_limit)
	check(block_limit >= 0.0, "block-layer edits land at least at the nearest distance (limit measured: %.0f m)" % block_limit)
	print("first-LOD edit limit: smooth %.0f m, blocky %.0f m (largest distance that landed within %d frames)" % [smooth_limit, block_limit, WAIT_FRAMES])
	host.remove_child(ground)
	ground.free()
	host.free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)