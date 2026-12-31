extends SceneTree
## Hero body state sheet for the lead (run WINDOWED, not --headless):
##   godot --path . --script res://tools/hero_shots.gd -- <out_dir>
## Builds a standalone HeroBody on a plain stage and saves a side view and a behind view
## PNG for every state to <out_dir>/<state>_side.png and <out_dir>/<state>_behind.png.
## Facing: the hero faces -Z; the side camera sits on -X, the behind camera on +Z.

const STAGE_HERO_POS := Vector3(0, 0, 0)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("hero_shots timed out")
		quit(1)
	)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://hero_shots"
	DirAccess.make_dir_recursive_absolute(out_dir)
	_stage()
	var hero := HeroBody.create({}, true)
	hero.position = STAGE_HERO_POS
	root.add_child(hero)
	await process_frame
	if not hero.built:
		push_error("hero_shots: HeroBody failed to build")
		quit(1)
		return
	var cam_side := _camera(Vector3(-4.0, 1.25, 0.0), Vector3(0.0, 0.95, 0.0))
	var cam_behind := _camera(Vector3(0.0, 1.7, 4.0), Vector3(0.0, 0.95, 0.0))
	var states := hero.states()
	for state in states:
		if state in ["idle", "walk", "run", "sprint"]:
			hero.play(state, 0.05)
		else:
			# Standing at rest: the action clip drives the whole body (no upper-body filter).
			hero.set_ground_speed(0.0)
			hero.play(state, 0.05)
		await _settle(hero, state)
		await _shoot(cam_side, "%s/%s_side.png" % [out_dir, state])
		await _shoot(cam_behind, "%s/%s_behind.png" % [out_dir, state])
		print("hero_shots: %s -> %s/%s_side.png, %s/%s_behind.png" % [state, out_dir, state, out_dir, state])
	hero.queue_free()
	await process_frame
	quit(0)

func _stage() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.16, 0.19, 0.22)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.60, 0.66)
	env.ambient_light_energy = 0.7
	var we := WorldEnvironment.new()
	we.environment = env
	root.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, -35.0, 0.0)
	sun.light_energy = 1.2
	sun.shadow_enabled = true
	root.add_child(sun)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(12.0, 12.0)
	ground.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.32, 0.34, 0.30)
	mat.roughness = 0.95
	ground.material_override = mat
	root.add_child(ground)

func _camera(pos: Vector3, target: Vector3) -> Camera3D:
	var cam := Camera3D.new()
	cam.fov = 40.0
	root.add_child(cam)
	cam.look_at_from_position(pos, target, Vector3.UP)
	cam.current = true
	return cam

func _settle(hero: HeroBody, state: String) -> void:
	var wait := 0.5
	if not (state in ["idle", "walk", "run", "sprint", "crouch", "meditate", "air"]):
		var anim := hero.animation_player.get_animation(state)
		if anim != null:
			# mid-swing: roughly halfway through the attack/cast clip
			wait = clampf(anim.length * 0.45, 0.12, 1.1)
	await create_timer(wait).timeout

func _shoot(cam: Camera3D, path: String) -> void:
	cam.current = true
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(path)
