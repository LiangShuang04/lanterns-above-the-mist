extends SceneTree
## Studio shots of every weapon alone (story 006): large, on a neutral grey ground with soft light,
## not in the hand. Each weapon gets a side view (<id>.png) and a three-quarter view (<id>_34.png).
## Long weapons are laid diagonally so they fill the square; every shot is framed to FILL of the frame.
## Windowed run: godot --path . --script res://tools/weapon_shots.gd [-- <out_dir>]  (default ./shots_out)

const SIZE := 1024
const FOV := 28.0
const FILL := 0.88
const DIAGONAL_ASPECT := 2.4
const DIAGONAL_DEG := 35.0
const TIMEOUT := 300.0
const GROUND_GREY := Color(0.40, 0.40, 0.40)
const VIEWS := [
	["", Vector3(1.0, 0.0, 0.0)],
	["_34", Vector3(0.74, 0.22, 0.64)],
]

var viewport: SubViewport
var camera: Camera3D
var stage: Node3D
var ground: MeshInstance3D
var key_light: DirectionalLight3D
var fill_light: DirectionalLight3D
var rim_light: DirectionalLight3D
var out_dir := ""

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func() -> void:
		push_error("weapon_shots: timed out")
		quit(1)
	)

func _run() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var args := OS.get_cmdline_user_args()
	out_dir = ProjectSettings.globalize_path("res://shots_out")
	if args.size() > 0:
		out_dir = str(args[0])
		if not out_dir.begins_with("/") and not out_dir.begins_with("user://") and not out_dir.begins_with("res://"):
			out_dir = ProjectSettings.globalize_path("res://").path_join(out_dir)
	var mk := DirAccess.make_dir_recursive_absolute(out_dir)
	if mk != OK and mk != ERR_ALREADY_EXISTS:
		push_error("weapon_shots: cannot create %s (error %d)" % [out_dir, mk])
		quit(1)
		return
	print("weapon_shots: out_dir=%s (side + three-quarter views, fill %.2f)" % [out_dir, FILL])
	_setup_viewport()
	var weapons: Array[String] = []
	for raw in Game.items().all_items():
		if raw is Dictionary and str((raw as Dictionary).get("category", "")) == "weapon":
			weapons.append(str((raw as Dictionary).get("id", "")))
	weapons.sort()
	var rendered := 0
	var failed := 0
	for id in weapons:
		var count := await _render_weapon(id)
		if count > 0:
			rendered += count
		else:
			failed += 1
	print("weapon_shots: rendered %d PNGs for %d weapons into %s, failures %d" % [rendered, weapons.size(), out_dir, failed])
	quit(1 if failed > 0 else 0)

func _setup_viewport() -> void:
	viewport = SubViewport.new()
	viewport.size = Vector2i(SIZE, SIZE)
	viewport.transparent_bg = false
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.msaa_3d = Viewport.MSAA_4X
	root.add_child(viewport)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.36, 0.36, 0.36)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.64, 0.64, 0.64)
	env.ambient_light_energy = 0.65
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.ssao_enabled = true
	env.ssao_radius = 0.25
	env.ssao_intensity = 1.4
	var we := WorldEnvironment.new()
	we.environment = env
	viewport.add_child(we)
	var grey := StandardMaterial3D.new()
	grey.albedo_color = GROUND_GREY
	grey.metallic = 0.0
	grey.roughness = 0.96
	ground = MeshInstance3D.new()
	var floor_mesh := PlaneMesh.new()
	floor_mesh.size = Vector2(40.0, 40.0)
	ground.mesh = floor_mesh
	ground.material_override = grey
	viewport.add_child(ground)
	key_light = DirectionalLight3D.new()
	key_light.light_color = Color(1.0, 0.96, 0.90)
	key_light.light_energy = 1.30
	key_light.shadow_enabled = true
	key_light.set("light_angular_distance", 2.5)
	key_light.set("shadow_blur", 2.0)
	viewport.add_child(key_light)
	fill_light = DirectionalLight3D.new()
	fill_light.light_color = Color(0.82, 0.88, 1.0)
	fill_light.light_energy = 0.42
	viewport.add_child(fill_light)
	rim_light = DirectionalLight3D.new()
	rim_light.light_color = Color(1.0, 0.97, 0.92)
	rim_light.light_energy = 0.48
	viewport.add_child(rim_light)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.fov = FOV
	camera.near = 0.01
	camera.far = 100.0
	camera.current = true
	viewport.add_child(camera)

func _render_weapon(id: String) -> int:
	var model := WeaponVisuals.model(id)
	if model == null:
		push_error("weapon_shots: no model for %s (run godot --headless --path . --import first)" % id)
		return 0
	stage = Node3D.new()
	stage.name = "Stage_%s" % id
	viewport.add_child(stage)
	stage.add_child(model)
	await process_frame
	var raw := _bounds(stage)
	if raw.size == Vector3.ZERO:
		push_error("weapon_shots: %s has no mesh bounds" % id)
		_cleanup()
		return 0
	var width := maxf(raw.size.x, raw.size.z)
	var aspect := raw.size.y / maxf(width, 0.001)
	var diagonal := aspect >= DIAGONAL_ASPECT
	if diagonal:
		stage.rotation = Vector3(deg_to_rad(DIAGONAL_DEG), 0.0, 0.0)
	await process_frame
	var box := _bounds(stage)
	stage.position = Vector3(-box.get_center().x, -box.position.y, -box.get_center().z)
	await process_frame
	box = _bounds(stage)
	var center := box.get_center()
	var tris := _tris(model)
	var saved := 0
	for spec in VIEWS:
		var suffix := str(spec[0])
		var dir: Vector3 = spec[1]
		_frame(center, box, dir)
		key_light.look_at_from_position(center + Vector3(2.4, 3.2, 1.8), center, Vector3.UP)
		fill_light.look_at_from_position(center + Vector3(1.9, 1.1, -2.4), center, Vector3.UP)
		rim_light.look_at_from_position(center + Vector3(-2.4, 1.8, 1.6), center, Vector3.UP)
		var img := await _shoot()
		if img == null:
			push_error("weapon_shots: %s%s produced no image" % [id, suffix])
			continue
		var path := out_dir.path_join(id + suffix + ".png")
		var err := img.save_png(path)
		if err != OK:
			push_error("weapon_shots: save_png failed for %s%s (error %d)" % [id, suffix, err])
			continue
		saved += 1
		print("  %-24s %-4s %dx%d  h=%.3f m  %s  tris=%d" % [id, "side" if suffix == "" else "3/4", SIZE, SIZE, raw.size.y, "diagonal" if diagonal else "upright", tris])
	_cleanup()
	return saved

func _frame(center: Vector3, box: AABB, view_dir: Vector3) -> void:
	var dir := view_dir.normalized()
	var basis := Basis.looking_at(-dir, Vector3.UP)
	var tan_v := tan(deg_to_rad(FOV * 0.5))
	var need := 0.0
	for i in 8:
		var p := box.get_endpoint(i) - center
		var lateral := maxf(absf(p.dot(basis.x)), absf(p.dot(basis.y)))
		var depth := p.dot(dir)
		need = maxf(need, lateral / (tan_v * FILL) + depth)
	camera.position = center + dir * maxf(need * 1.02, 0.05)
	camera.look_at(center, Vector3.UP)

func _shoot() -> Image:
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var img := viewport.get_texture().get_image()
	return img

func _cleanup() -> void:
	if is_instance_valid(stage):
		viewport.remove_child(stage)
		stage.free()
	stage = null

func _bounds(root_node: Node) -> AABB:
	var result := AABB()
	var have := false
	var nodes: Array[Node] = root_node.find_children("*", "MeshInstance3D", true, false)
	if root_node is MeshInstance3D:
		nodes.append(root_node)
	for raw in nodes:
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var own: AABB = mi.global_transform * mi.mesh.get_aabb()
		if own.size == Vector3.ZERO:
			continue
		result = result.merge(own) if have else own
		have = true
	return result

func _tris(node: Node) -> int:
	var total := 0
	var nodes: Array[Node] = node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		nodes.append(node)
	for raw in nodes:
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(s)
			if arrays.is_empty():
				continue
			var idx: Variant = arrays[Mesh.ARRAY_INDEX]
			if idx is PackedInt32Array and (idx as PackedInt32Array).size() > 0:
				total += int((idx as PackedInt32Array).size() / 3.0)
			elif arrays[Mesh.ARRAY_VERTEX] != null:
				total += int((arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3.0)
	return total
