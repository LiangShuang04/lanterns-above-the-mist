extends SceneTree
## Windowed preview for the Thousand-Wick Motes asset phase: builds its own lit stage,
## instantiates the glb, exercises ThousandwickMotesFx (telegraph -> weak point -> death)
## and saves PNGs into <dir> (first user arg not starting with "-", default user://preview).
## Headless cannot render, so PNG saves are skipped there, but every call still runs.

const MODEL := "res://assets/models/enemy_thousandwick_motes.glb"
const DATA := "res://data/enemy_types/thousandwick_motes.json"

var _dir := "user://preview"

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func() -> void:
		push_error("Preview timed out")
		quit(1)
	)

func _frames(count: int) -> void:
	for i in count:
		await process_frame

func _snap(file: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await _frames(2)
	var img := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(_dir)
	img.save_png(_dir.path_join(file))
	print("saved ", _dir.path_join(file))

func _look(cam: Camera3D, from: Vector3, target: Vector3) -> void:
	cam.position = from
	cam.look_at(target)

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("-"):
			_dir = arg
			break
	var raw := FileAccess.get_file_as_string(DATA)
	var data := JSON.parse_string(raw) as Dictionary
	if data == null or not data.has("attacks"):
		push_error("thousandwick_motes.json missing or unreadable")
		quit(1)
		return
	print("json: id=%s name=%s tier=%s behaviour=%s" % [data.id, data.name, data.tier, data.behaviour])
	for attack in data.attacks:
		print("attack: %s windup=%.2f active=%.2f damage=%.0f" % [attack.name, attack.windup, attack.active, attack.damage])

	var env := WorldEnvironment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	# Explicit lit mist-mountain sky: bright horizon, mid-blue zenith, earthy ground.
	sky_mat.sky_top_color = Color(0.30, 0.44, 0.66)
	sky_mat.sky_horizon_color = Color(0.78, 0.80, 0.82)
	sky_mat.ground_horizon_color = Color(0.72, 0.72, 0.70)
	sky_mat.ground_bottom_color = Color(0.30, 0.27, 0.22)
	sky.sky_material = sky_mat
	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_sky_contribution = 1.0
	environment.ambient_light_energy = 1.0
	env.environment = environment
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -32, 0)
	sun.light_energy = 1.2
	sun.shadow_enabled = true
	root.add_child(sun)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(20, 20)
	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_color = Color(0.42, 0.35, 0.24)
	ground_mat.roughness = 1.0
	plane.material = ground_mat
	ground.mesh = plane
	root.add_child(ground)

	var model := (load(MODEL) as PackedScene).instantiate() as Node3D
	if model == null:
		push_error("enemy_thousandwick_motes.glb failed to load")
		quit(1)
		return
	root.add_child(model)
	var missing := 0
	for part_name in ["torso", "head", "weak_point"]:
		var part := model.find_child(part_name, true, false) as Node3D
		if part == null:
			push_error("thousandwick_motes model missing part " + part_name)
			missing += 1
		else:
			print("part %s pivot=%s" % [part_name, part.position])
	var materials := {}
	for mesh_instance in model.find_children("*", "MeshInstance3D", true, false):
		var mesh := (mesh_instance as MeshInstance3D).mesh
		if mesh == null:
			continue
		for si in mesh.get_surface_count():
			var mat := mesh.surface_get_material(si)
			if mat:
				materials[mat.resource_name] = true
	print("materials: ", ", ".join(materials.keys()))
	for want in ["ink", "emit_amber", "emit_gold", "emit_violet"]:
		if not materials.has(want):
			push_error("thousandwick_motes model missing material " + want)
			missing += 1
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	# The swarm fronts -Z in Godot (sculta +y): 3/4 front view from the left flank,
	# high enough to read the full ~2 m cyclone column against the lit sky.
	_look(cam, Vector3(-3.4, 2.2, -4.0), Vector3(0, 1.05, 0))
	await _frames(30)
	await _snap("thousandwick_motes_idle.png")

	var first: Dictionary = data.attacks[0]
	var windup := maxf(float(first.windup), 0.2)
	ThousandwickMotesFx.telegraph(model, str(first.name), windup)
	await create_timer(windup * 0.5).timeout
	await _snap("thousandwick_motes_telegraph.png")

	ThousandwickMotesFx.weak_point_glow(model, true)
	# The core beats at the heart of the column, about 1.05 m up on the axis: a high
	# front-left angle looks down through the swirl so the violet heart is in frame.
	_look(cam, Vector3(-2.2, 2.7, -2.9), Vector3(0, 1.05, 0))
	await _frames(4)
	await _snap("thousandwick_motes_weak.png")

	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var at := weak_point.global_transform if weak_point else model.global_transform
	ThousandwickMotesFx.death(model, at)
	await create_timer(0.25).timeout
	await _snap("thousandwick_motes_death.png")
	print("PREVIEW OK thousandwick_motes")
	quit(0)
