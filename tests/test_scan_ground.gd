extends SceneTree
## tests/test_scan_ground.gd — the ground layers: slot 0 (which fills the flat world
## background) must not detile-rotate (a checkerboard there), and no terrain layer may carry
## an over-bright albedo tint.
##
## Run: godot --headless --path . --script res://tests/test_scan_ground.gd

var failures := 0


func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("test_scan_ground timed out")
		quit(1)
	)


func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1


func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame


func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(10)
	var terrain := main.get_node_or_null("Terrain") as Terrain3D
	check(terrain != null, "world has a Terrain3D")
	if terrain == null:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	var count := terrain.assets.get_texture_count()
	check(count >= 1, "terrain has texture assets (%d)" % count)
	var slot0 := terrain.assets.get_texture_asset(0)
	check(slot0 != null and slot0.detiling_rotation == 0.0, "slot 0 texture asset has detiling_rotation == 0.0 (was %.2f)" % (slot0.detiling_rotation if slot0 != null else -1.0))
	var tint_ok := true
	var worst := 0.0
	for i in count:
		var ta := terrain.assets.get_texture_asset(i)
		if ta == null:
			tint_ok = false
			continue
		var c: Color = ta.albedo_color
		worst = maxf(worst, maxf(c.r, maxf(c.g, c.b)))
		if c.r > 1.3 or c.g > 1.3 or c.b > 1.3:
			tint_ok = false
	check(tint_ok, "no terrain texture asset has an albedo_color channel above 1.3 (max %.2f)" % worst)
	main.queue_free()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
