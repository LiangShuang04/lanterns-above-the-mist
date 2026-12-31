extends SceneTree
## Windowed preview for the Stele Warden asset phase: builds its own lit stage,
## instantiates the glb, loads data/enemy_types/stele_warden.json, exercises SteleWardenFx
## (telegraph -> weak point -> death -> hit sparks) and saves PNGs into <dir> (first user
## arg not starting with "-", default user://preview). Headless cannot render, so PNG
## saves are skipped there, but every call still runs.

const MODEL := "res://assets/models/enemy_stele_warden.glb"
const DATA := "res://data/enemy_types/stele_warden.json"
const PARTS := ["torso", "head", "arm_l", "arm_r", "thigh_l", "thigh_r", "shin_l", "shin_r", "weak_point"]
const MATERIALS := ["stone", "stone_dark", "moss", "glaze", "bronze", "emit_jade"]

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
		push_error("stele_warden.json missing or unreadable")
		quit(1)
		return
	print("json: id=%s name=%s tier=%s behaviour=%s" % [data.id, data.name, data.tier, data.behaviour])
	var attack_names: Array[String] = []
	for attack in data.attacks:
		attack_names.append(str(attack.name))
		print("attack: %s windup=%.2f active=%.2f damage=%.0f" % [attack.name, attack.windup, attack.active, attack.damage])
	print("attacks: ", ", ".join(attack_names))

	var env := WorldEnvironment.new()
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.environment = environment
	root.add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -32, 0)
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
		push_error("enemy_stele_warden.glb failed to load")
		quit(1)
		return
	root.add_child(model)
	var missing := 0
	for part_name in PARTS:
		var part := model.find_child(part_name, true, false) as Node3D
		if part == null:
			push_error("stele_warden model missing part " + part_name)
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
	for want in MATERIALS:
		if not materials.has(want):
			push_error("stele_warden model missing material " + want)
			missing += 1
	if missing > 0:
		quit(1)
		return
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	# The stele fronts -Z in Godot (sculta +y): 3/4 front view from the left flank,
	# framing the ~2.6 m tall, ~2.4 m wide construct with its seal arms.
	_look(cam, Vector3(-2.7, 1.9, -3.3), Vector3(0, 1.3, 0))
	await _frames(30)
	await _snap("stele_warden_idle.png")

	var first: Dictionary = data.attacks[0]
	var windup := maxf(float(first.windup), 0.2)
	SteleWardenFx.telegraph(model, str(first.name), windup)
	await create_timer(windup * 0.5).timeout
	await _snap("stele_warden_telegraph.png")

	SteleWardenFx.weak_point_glow(model, true)
	# The weak point is the jade seal on its BACK (+Z in Godot): swing to a 3/4 rear
	# angle so the glowing seal is the brightest thing in frame.
	_look(cam, Vector3(1.9, 1.8, 3.2), Vector3(0, 1.5, 0.27))
	await _frames(4)
	await _snap("stele_warden_weak.png")

	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var at := weak_point.global_transform if weak_point else model.global_transform
	SteleWardenFx.death(model, at)
	await create_timer(0.25).timeout
	await _snap("stele_warden_death.png")
	var seal := weak_point.global_position if weak_point and weak_point.is_inside_tree() else model.global_position + Vector3(0, 1.6, 0.27)
	SteleWardenFx.hit_spark(model, seal, true)
	SteleWardenFx.hit_spark(model, model.global_position + Vector3(0.4, 1.0, -0.3), false)
	SteleWardenFx.weak_point_glow(model, false)
	for attack in data.attacks:
		SteleWardenFx.telegraph(model, str(attack.name), 0.3)
	await _frames(2)
	print("PREVIEW OK stele_warden")
	quit(0)
