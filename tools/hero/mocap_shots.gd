extends SceneTree
## Side-view captures of the GEM-X mocap clips on the hero body (run WINDOWED):
##   godot --path . --script res://tools/hero/mocap_shots.gd -- <out_dir>
## Saves <out_dir>/<clip>_a.png and <out_dir>/<clip>_b.png for every clip.

const MOCAP_DIR := "res://data/anim/mocap"
const CLIPS: Array[String] = [
	"meditate_in", "meditate_loop", "meditate_out",
	"cast_push", "cast_ground", "cast_flick",
	"ride_idle", "ride_lean_forward", "ride_crouch",
]

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("mocap_shots timed out")
		quit(1)
	)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://mocap_shots"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	_stage()
	var hero := HeroBody.create({}, false)
	root.add_child(hero)
	await process_frame
	if not hero.built:
		push_error("mocap_shots: HeroBody failed to build")
		quit(1)
		return
	hero.animation_tree.active = false
	hero.auto_advance = false
	var skel_rel := hero._rel_path(hero.model_root, hero.skeleton)
	var player := AnimationPlayer.new()
	player.name = "MocapShotsPlayer"
	hero.model_root.add_child(player)
	player.root_node = NodePath("..")
	var lib := AnimationLibrary.new()
	for clip in CLIPS:
		var path := "%s/%s.tres" % [MOCAP_DIR, clip]
		var anim := load(path) as Animation
		if anim == null:
			push_error("mocap_shots: cannot load %s" % path)
			continue
		var copy := anim.duplicate(true) as Animation
		for tr in copy.get_track_count():
			var p := str(copy.track_get_path(tr))
			if p.begins_with("Skeleton3D:"):
				copy.track_set_path(tr, NodePath(skel_rel + ":" + p.get_slice(":", 1)))
		lib.add_animation(clip, copy)
	player.add_animation_library("", lib)
	var cam_side := _camera(Vector3(-4.0, 1.25, 0.0), Vector3(0.0, 0.95, 0.0))
	var cam_front := _camera(Vector3(-2.6, 1.35, -3.0), Vector3(0.0, 0.95, 0.0))
	for clip in CLIPS:
		if not lib.has_animation(clip):
			continue
		var anim := lib.get_animation(clip)
		var dur := anim.length
		player.play(clip)
		player.speed_scale = 0.0
		var t_a := clampf(dur * 0.2, 0.0, dur)
		var t_b := clampf(dur * 0.55, 0.0, dur)
		player.seek(t_a, true)
		await _shoot(cam_side, "%s/%s_a.png" % [out_dir, clip])
		player.seek(t_b, true)
		await _shoot(cam_side, "%s/%s_b.png" % [out_dir, clip])
		await _shoot(cam_front, "%s/%s_front.png" % [out_dir, clip])
		print("mocap_shots: %s -> %s/%s_a.png, %s/%s_b.png, %s/%s_front.png" % [clip, out_dir, clip, out_dir, clip, out_dir, clip])
	player.stop()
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

func _shoot(cam: Camera3D, path: String) -> void:
	cam.current = true
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(path)
