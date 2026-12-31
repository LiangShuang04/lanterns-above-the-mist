extends SceneTree
## Screenshot evidence for the dual-layer world (manager-run, needs a window):
##   godot --path . --script res://tools/world_gen_shots.gd -- <out_dir> [label]
## Blocked (exit 2) until scripts/world_gen/ground.gd + scenes/world_gen/prototype.tscn
## exist. Three labelled views (teleports, never physical movement — every shot prints
## its method): the start view, a foliage close-up, and a wide view showing the fog.
## Prints the VoxelInstancer instance counts (debug_get_instance_counts), the foliage
## material paths from ground.gd's FOLIAGE table (existing Poly Haven assets — checked
## with ResourceLoader.exists, no new assets), the fog settings of the prototype's
## WorldEnvironment, brightness numbers and fps like tools/shots.gd.
## Exit codes: 0 pass, 1 fail, 2 blocked.

const TIMEOUT := 600.0

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("world_gen_shots timed out")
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
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://shots"
	var label: String = args[1] if args.size() > 1 else "worldgen"
	print("hardware: %s" % WorldGenNavigationProbe.hardware_report())
	var core := WorldGenNavigationProbe.core_files()
	print("core files: %s" % core)
	if not core.ground or not core.prototype:
		print("NOT RUN: foliage/fog shots need scripts/world_gen/ground.gd + scenes/world_gen/prototype.tscn")
		print("Result: 0 failure(s), blocked (exit 2)")
		quit(2)
		return
	if DisplayServer.get_name() != "HeadlessDisplay":
		DisplayServer.window_set_size(Vector2i(1920, 1080))
	DirAccess.make_dir_recursive_absolute(out_dir)

	var proto: PackedScene = load(WorldGenNavigationProbe.CORE_PROTOTYPE)
	var scene := proto.instantiate()
	var ground := scene.get_node("Ground")
	ground.call("configure", 1337, "wv_shots_%d" % Time.get_ticks_usec())
	root.add_child(scene)
	await frames(60)
	var player := scene.get_node("Player") as CharacterBody3D
	if ground == null or player == null:
		check(false, "prototype exposes Ground and the real Player")
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	var ready := await WorldGenNavigationProbe.await_ready(self, ground, player.global_position, 1800)
	check(ready.ready, "ground ready at spawn (%d frames)" % ready.frames)
	if not ready.ready:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	for i in 120:
		await frames(1)
		if player.is_on_floor() and player.is_physics_processing():
			break

	var instancer = ground.get("instancer")
	check(instancer != null, "the ground exposes its VoxelInstancer (ground.instancer)")
	if instancer != null and instancer.has_method("debug_get_instance_counts"):
		print("VoxelInstancer instance counts: %s" % str(instancer.call("debug_get_instance_counts")))
	var foliage = (load(WorldGenNavigationProbe.CORE_GROUND) as Script).get("FOLIAGE")
	var foliage_ok := 0
	if foliage is Dictionary:
		for key in foliage:
			var path := String(foliage[key][0])
			var exists := ResourceLoader.exists(path)
			if exists:
				foliage_ok += 1
			print("foliage %s: %s (exists %s)" % [key, path, exists])
	check(foliage_ok > 0, "foliage meshes come from existing project assets (%d/%d present)" % [foliage_ok, foliage.size() if foliage is Dictionary else 0])

	var env: Environment = _find_environment(scene)
	if env:
		print("fog: enabled=%s density=%.4f height=%.1f light=%s" % [env.fog_enabled, env.fog_density, env.fog_height, env.fog_light_color])
		check(env.fog_enabled, "the prototype world has fog enabled")
	else:
		check(false, "the prototype has a WorldEnvironment to report fog from")

	var rig = player.get_node_or_null("CameraRig")
	await _shot(out_dir, label, "start", player, rig, Vector3.INF, 0.0, 15.0, "teleport: none (start view at the spawn)")
	await _shot(out_dir, label, "foliage", player, rig, player.global_position + Vector3(2.0, 0.0, 2.0), 40.0, 25.0, "teleport: player moved 2.8 m into the grass for the close-up")
	await _shot(out_dir, label, "wide_fog", player, rig, player.global_position + Vector3(0.0, 12.0, 0.0), 0.0, -10.0, "teleport: player lifted 12 m for the wide fog view")

	var t0 := Time.get_ticks_usec()
	await frames(120)
	print("fps %.1f over 120 frames" % (120.0 / ((Time.get_ticks_usec() - t0) / 1e6)))
	scene.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _shot(out_dir: String, label: String, name: String, player: CharacterBody3D, rig: Node, position: Vector3, yaw_deg: float, pitch_deg: float, method: String) -> void:
	if position != Vector3.INF:
		player.global_position = position
		player.velocity = Vector3.ZERO
	if rig and "yaw" in rig:
		rig.set("yaw", deg_to_rad(yaw_deg))
		rig.set("pitch", deg_to_rad(pitch_deg))
	await frames(40)
	if DisplayServer.get_name().to_lower().contains("headless"):
		print("%-9s skipped PNG (headless display has no rendered viewport; run in a window for 1080p shots) (%s)" % [name, method])
		return
	var img := root.get_viewport().get_texture().get_image()
	if img == null:
		print("%-9s skipped PNG (viewport image unavailable) (%s)" % [name, method])
		return
	var path := "%s/%s_%s.png" % [out_dir, label, name]
	img.save_png(path)
	print("%-9s saved %s (%s)" % [name, path, method])
	print("          %s" % _measure(img))

func _find_environment(scene: Node) -> Environment:
	for node in scene.find_children("*", "WorldEnvironment", true, false):
		return (node as WorldEnvironment).environment
	return null

func _lum(c: Color) -> float:
	return c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722

func _measure(img: Image) -> String:
	var total := 0.0
	var n := 0
	for y in range(0, img.get_height(), 8):
		for x in range(0, img.get_width(), 8):
			total += _lum(img.get_pixel(x, y))
			n += 1
	return "mean brightness %.3f over %d samples" % [total / maxf(1.0, n), n]