extends SceneTree
## Automatic quality step-down must skip while the tree has no current scene (scene loading,
## title screen, tool scripts) without spending the step, then apply normally once a scene is back.

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(30.0).timeout.connect(func():
		push_error("Test suite timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _run() -> void:
	var vp := root
	var original_mode := vp.scaling_3d_mode
	var original_scale := vp.scaling_3d_scale

	var q: Node = load("res://scripts/quality.gd").new()
	root.add_child(q)
	q.set_process(false)
	q.frames = 119
	q.elapsed = 3.0
	q.done = false

	# --- no current scene: skip, keep the step and the counters for the next check
	current_scene = null
	q._process(0.0)
	q._process(0.0)
	check(not q.done and q.frames == 119 and is_equal_approx(q.elapsed, 3.0), "null current_scene: skipped without advancing state (done=%s frames=%d elapsed=%.2f)" % [q.done, q.frames, q.elapsed])
	check(vp.scaling_3d_mode == original_mode and is_equal_approx(vp.scaling_3d_scale, original_scale), "null current_scene: viewport quality unchanged")

	# --- a scene is back: the pending step runs normally
	var scene := Node3D.new()
	scene.name = "GuardTestScene"
	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	var env := Environment.new()
	env.ssil_enabled = true
	env.sdfgi_enabled = true
	env.ssao_detail = 1.0
	env.volumetric_fog_length = 64.0
	world_env.environment = env
	scene.add_child(world_env)
	var dust := GPUParticles3D.new()
	dust.name = "Dust"
	dust.amount_ratio = 1.0
	scene.add_child(dust)
	root.add_child(scene)
	current_scene = scene
	await process_frame

	q._process(0.0)
	check(q.done and q.frames == 120 and is_equal_approx(q.elapsed, 3.0), "scene back: step ran and advanced state (done=%s frames=%d)" % [q.done, q.frames])
	check(vp.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR and is_equal_approx(vp.scaling_3d_scale, 0.75), "scene back: FSR at 0.75 scale")
	check(not env.ssil_enabled and not env.sdfgi_enabled and is_equal_approx(env.ssao_detail, 0.0) and is_equal_approx(env.volumetric_fog_length, 32.0), "scene back: bounce light, ssao detail and fog length stepped down")
	check(is_equal_approx(dust.amount_ratio, 0.5), "scene back: dust particles halved")

	# --- done stays latched (never steps twice / back up)
	q._process(0.0)
	check(q.done and q.frames == 120, "after done no further state changes")

	vp.scaling_3d_mode = original_mode
	vp.scaling_3d_scale = original_scale
	current_scene = null
	scene.queue_free()
	q.queue_free()
	await process_frame
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
