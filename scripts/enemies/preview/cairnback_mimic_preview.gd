extends SceneTree
## Windowed preview for the Cairnback Mimic asset phase: builds its own lit stage,
## instantiates the glb, exercises CairnbackMimicFx (telegraph -> weak point -> death) and
## saves PNGs into <dir> (first user arg not starting with "-", default user://preview).
## Headless cannot render, so PNG saves are skipped there, but every call still runs.

const MODEL := "res://assets/models/enemy_cairnback_mimic.glb"
const DATA := "res://data/enemy_types/cairnback_mimic.json"
const PARTS := ["torso", "head", "weak_point", "thigh_l", "thigh_r", "shin_l", "shin_r"]
const MATERIALS := ["stone", "stone_dark", "moss", "emit_jade", "emit_gold"]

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
		push_error("cairnback_mimic.json missing or unreadable")
		quit(1)
		return
	print("json: id=%s name=%s tier=%s behaviour=%s element=%s weakness=%s quirk=%s" % [data.id, data.name, data.tier, data.behaviour, data.element, data.weakness, data.quirk])
	for attack in data.attacks:
		print("attack: %s windup=%.2f active=%.2f damage=%.0f" % [attack.name, attack.windup, attack.active, attack.damage])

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
	ground_mat.albedo_color = Color(0.45, 0.38, 0.28)
	ground_mat.roughness = 1.0
	plane.material = ground_mat
	ground.mesh = plane
	root.add_child(ground)

	var model := (load(MODEL) as PackedScene).instantiate() as Node3D
	if model == null:
		push_error("enemy_cairnback_mimic.glb failed to load")
		quit(1)
		return
	root.add_child(model)
	var missing := 0
	for part_name in PARTS:
		var part := model.find_child(part_name, true, false) as Node3D
		if part == null:
			push_error("cairnback model missing part " + part_name)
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
			push_error("cairnback model missing material " + want)
			missing += 1
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	# The model fronts -Z in Godot (sculta +y): 3/4 front view from the left flank.
	_look(cam, Vector3(-2.4, 1.7, -3.0), Vector3(0, 0.65, 0))
	await _frames(30)
	await _snap("cairnback_mimic_idle.png")

	var first: Dictionary = data.attacks[0]
	var windup := maxf(float(first.windup), 0.2)
	CairnbackMimicFx.telegraph(model, str(first.name), windup)
	await create_timer(windup * 0.5).timeout
	await _snap("cairnback_mimic_telegraph.png")

	CairnbackMimicFx.weak_point_glow(model, true)
	# The heart-stone sits in the front step (-Z here): swing to a close 3/4 front-high angle.
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var heart := weak_point.global_position if weak_point and weak_point.is_inside_tree() else Vector3(0, 0.8, -0.44)
	_look(cam, heart + Vector3(-1.2, 0.9, -1.8), heart)
	await _frames(4)
	await _snap("cairnback_mimic_weak.png")

	var at := weak_point.global_transform if weak_point and weak_point.is_inside_tree() else model.global_transform
	CairnbackMimicFx.death(model, at)
	await create_timer(0.25).timeout
	await _snap("cairnback_mimic_death.png")

	# Exercise the remaining FX branches too, so every code path runs (headless included).
	CairnbackMimicFx.hit_spark(model, heart + Vector3(0.2, 0.1, -0.1), true)
	CairnbackMimicFx.hit_spark(model, model.global_position + Vector3(0.4, 0.6, 0.3), false)
	CairnbackMimicFx.weak_point_glow(model, false)
	await create_timer(0.7).timeout
	for attack in data.attacks:
		if str(attack.name) == str(first.name):
			continue
		CairnbackMimicFx.telegraph(model, str(attack.name), 0.4)
		await create_timer(0.45).timeout
	print("PREVIEW OK cairnback_mimic")
	quit(0)
