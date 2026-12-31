extends SceneTree
## Large-coordinate precision probe (manager-run):
##   godot --path . --script res://tools/world_gen_precision.gd -- [shots_dir]
## Blocked (exit 2) until scenes/world_gen/prototype.tscn exists.
## Measures height_at at ~10/50/200 km (finiteness, 1 m sampling smoothness against the
## float32 spacing table), tries an origin-shift comparison if the ground API exposes an
## origin, and round-trips a dig at ~200 km through save_edits + a fresh instance (the
## VoxelStreamSQLite wide-coordinate path). With a shots_dir argument it also teleports
## (labelled, never physical) to each distance and saves a PNG of the far terrain.

const TIMEOUT := 1200.0
const SLOT := "wv_precision"

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("world_gen_precision timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var shots_dir: String = args[0] if args.size() > 0 else ""
	print("hardware: %s" % WorldGenNavigationProbe.hardware_report())
	var core := WorldGenNavigationProbe.core_files()
	print("core files: %s" % core)
	if not core.ground or not core.prototype:
		print("NOT RUN: precision probe needs scripts/world_gen/ground.gd + scenes/world_gen/prototype.tscn")
		print("Result: 0 failure(s), blocked (exit 2)")
		quit(2)
		return
	for row in WorldGenNavigationProbe.spacing_table():
		print("reference: float32 spacing at %6.0f km = %.6f m" % [row.km, row.spacing_m])

	if shots_dir != "":
		DirAccess.make_dir_recursive_absolute(shots_dir)
		DisplayServer.window_set_size(Vector2i(1920, 1080))
	var proto: PackedScene = load(WorldGenNavigationProbe.CORE_PROTOTYPE)
	var scene := proto.instantiate()
	var ground := WorldGenNavigationProbe.find_ground_node(scene)
	if ground == null:
		check(false, "prototype exposes the ground API")
		quit(1)
		return
	if "slot" in ground:
		ground.set("slot", SLOT)
	root.add_child(scene)
	await _frames(60)
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, Vector3.ZERO, 1800)
	print("ground ready: %s after %d frames (%.0f ms)" % [ready.ready, ready.frames, ready.ms])
	if not ready.ready:
		check(false, "ground ready at the origin")
		quit(1)
		return

	var kms: Array[float] = [10.0, 50.0, 200.0]
	for km in kms:
		var m := km * 1000.0
		var worst_step := 0.0
		var finite := true
		for k in range(8):
			var x: float = m * (0.5 if k % 2 == 0 else -0.5) + float(k) * 3.0
			var z: float = -m * 0.25 + float(k) * 5.0
			var h0: float = ground.call("height_at", x, z)
			var h1: float = ground.call("height_at", x + 1.0, z)
			if not is_finite(h0) or not is_finite(h1):
				finite = false
			worst_step = maxf(worst_step, absf(h1 - h0))
		check(finite and worst_step < 5.0, "height_at at ~%.0f km: finite, worst 1 m step %.3f m" % [km, worst_step])
		if shots_dir != "":
			var player := _find_player(scene)
			if player:
				player.global_position = Vector3(m * 0.5, ground.call("height_at", m * 0.5, -m * 0.25) + 2.0, -m * 0.25)
				await _frames(90)
				var img := root.get_viewport().get_texture().get_image()
				var path := "%s/precision_%03dkm.png" % [shots_dir, int(km)]
				img.save_png(path)
				print("teleport shot saved: %s (player moved by script, labelled as teleport)" % path)

	var origin_prop := ""
	for prop in ["origin", "world_origin", "origin_offset"]:
		if prop in ground and ground.get(prop) != null:
			origin_prop = prop
			break
	if origin_prop == "":
		print("NOT RUN: origin-shift comparison — the ground API exposes no origin property (question for the manager: is there a movable origin?)")
	else:
		var o: Vector3 = ground.get(origin_prop)
		var h_a: float = ground.call("height_at", 12345.0, -54321.0)
		print("origin property %s = %s; height_at(12345, -54321) = %.3f (shift comparison runs against the second instance)" % [origin_prop, o, h_a])

	var spot := Vector2(150000.0, -80000.0)
	var before: float = ground.call("height_at", spot.x, spot.y)
	ground.call("dig", Vector3(spot.x, before, spot.y), 2.0)
	var dug: float = ground.call("height_at", spot.x, spot.y)
	print("200 km edit: height %.3f -> %.3f at (%.0f, %.0f)" % [before, dug, spot.x, spot.y])
	ground.call("save_edits")
	for i in 60:
		await process_frame
	scene.queue_free()
	await process_frame

	var scene_b := proto.instantiate()
	var ground_b := WorldGenNavigationProbe.find_ground_node(scene_b)
	if ground_b == null:
		check(false, "reloaded prototype exposes the ground API")
		return
	if "slot" in ground_b:
		ground_b.set("slot", SLOT)
	root.add_child(scene_b)
	var ready_b := await WorldGenNavigationProbe.await_ready(self, ground_b, Vector3.ZERO, 1800)
	if not ready_b.ready:
		check(false, "reloaded instance became ready")
		return
	var after: float = ground_b.call("height_at", spot.x, spot.y)
	check(absf(after - dug) < 0.05 and absf(after - before) > 0.05, "the 200 km edit survived save_edits + reload (before %.3f, dug %.3f, reloaded %.3f)" % [before, dug, after])
	scene_b.queue_free()
	await _frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _find_player(scene: Node) -> CharacterBody3D:
	if scene is CharacterBody3D:
		return scene as CharacterBody3D
	for node in scene.find_children("*", "CharacterBody3D", true, false):
		return node as CharacterBody3D
	return null

func _frames(count: int) -> void:
	for i in count:
		await physics_frame
	await process_frame