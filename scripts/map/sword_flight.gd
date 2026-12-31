class_name SwordFlight
extends Node3D
## Short sword-flight between spirit arrays. Built from Godot built-ins only:
## an ArrayMesh sword with emissive StandardMaterial3D, OmniLight3D glow, Trail3D light
## ribbon, GPUParticles3D motes and a temporary smooth chase Camera3D. Owned by FastTravel.

signal finished(skipped: bool)

const PATH_STEPS := 96
const CLEARANCE := 5.0
const MIN_DURATION := 3.0
const MAX_DURATION := 5.0
const CAM_BACK := 5.8
const CAM_SIDE := 3.1
const CAM_UP := 2.5
const CAM_LOOK_UP := 0.75
const CAM_LOOK_AHEAD := 0.35
const CAM_TERRAIN_CLEAR := 2.2
const RIDER_TURN := -0.55
const WIND_INTERVAL := 1.15
const WIND_EVENT := "gust"
const JADE := Color(0.55, 1.0, 0.86)
const JADE_DEEP := Color(0.24, 0.72, 0.68)
const GOLD := Color(1.0, 0.82, 0.48)

var world: Node3D
var player: Node3D
var terrain: Terrain3D
var flying := false
var skipped := false
var duration := 4.0
var elapsed := 0.0
var start_point := Vector3.ZERO
var end_point := Vector3.ZERO
var wind_calls := 0

var craft: Node3D
var rider: Node3D
var sword_root: Node3D
var sword_light: OmniLight3D
var trail: Trail3D
var trail_fine: Trail3D
var particles: GPUParticles3D
var flight_camera: Camera3D
var old_camera: Camera3D
var skip_layer: CanvasLayer
var skip_hint: Label

var _path := PackedVector3Array()
var _yaw := 0.0
var _pitch := 0.0
var _forward := Vector3.FORWARD
var _cam_pos := Vector3.ZERO
var _cam_look := Vector3.ZERO
var _wind_timer := 0.0

var _model_was_visible := true
var _invulnerable_was := false
var _prior_state := "idle"
var _player_physics := true
var _combat: Node
var _combat_physics := true
var _combat_input := true
var _interactor: Node
var _interactor_physics := true
var _rig: Node3D
var _rig_process := true
var _rig_unhandled := true
var _hidden_hud: Array = []

func setup(world_node: Node3D, who: Node3D) -> void:
	world = world_node
	player = who
	terrain = world_node.get_node_or_null("Terrain") as Terrain3D if world_node else null
	name = "SwordFlight"
	top_level = true
	visible = false
	set_process(false)
	set_process_input(false)

func is_flying() -> bool:
	return flying

func progress() -> float:
	return clampf(elapsed / maxf(duration, 0.001), 0.0, 1.0)

# ---------------------------------------------------------------- start / finish

func start(from_pos: Vector3, to_pos: Vector3) -> bool:
	if flying or not is_instance_valid(player):
		return false
	start_point = from_pos
	end_point = to_pos
	elapsed = 0.0
	skipped = false
	wind_calls = 0
	_build_path()
	_build_craft()
	_take_control()
	_hide_hud()
	_build_skip_hint()
	flying = true
	visible = true
	add_to_group("ui_screen")
	set_process(true)
	set_process_input(true)
	_update_pose(0.0, 0.0)
	_wind_timer = WIND_INTERVAL
	_play_wind()
	return true

func skip() -> void:
	if not flying:
		return
	skipped = true
	_finish(true)

func advance(delta: float) -> void:
	if not flying:
		return
	elapsed += maxf(delta, 0.0)
	var t := clampf(elapsed / maxf(duration, 0.001), 0.0, 1.0)
	_update_pose(delta, t)
	_wind_timer -= delta
	if _wind_timer <= 0.0 and t < 1.0:
		_wind_timer += WIND_INTERVAL
		_play_wind()
	if elapsed >= duration:
		_finish(false)

func _process(delta: float) -> void:
	advance(delta)

func _input(event: InputEvent) -> void:
	if not flying or not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	var code := key.keycode if key.keycode != KEY_NONE else key.physical_keycode
	if code == KEY_SPACE or code == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		skip()
		return
	# Every other key is swallowed so the map, pause menu, pack, journal, quickload and
	# world interactions cannot open or fire while the flight is in progress.
	get_viewport().set_input_as_handled()

func _finish(was_skipped: bool) -> void:
	if not flying:
		return
	flying = false
	skipped = was_skipped
	elapsed = duration
	if is_instance_valid(player):
		player.global_position = end_point
		if "velocity" in player:
			player.set("velocity", Vector3.ZERO)
		player.reset_physics_interpolation()
	_release_control()
	_restore_hud()
	_clear_skip_hint()
	_sync_interpolation()
	_clear_craft()
	if is_in_group("ui_screen"):
		remove_from_group("ui_screen")
	visible = false
	set_process(false)
	set_process_input(false)
	finished.emit(was_skipped)

## Makes the teleported player's interpolated transform current immediately so the restored
## camera rig does not lag toward the pre-flight position for a frame.
func _sync_interpolation() -> void:
	if not is_inside_tree():
		return
	var tree := get_tree()
	if tree.physics_interpolation:
		tree.physics_interpolation = false
		tree.physics_interpolation = true
	if is_instance_valid(player):
		player.reset_physics_interpolation()
		var rig := player.get_node_or_null("CameraRig") as Node3D
		if rig:
			rig.reset_physics_interpolation()

func _exit_tree() -> void:
	if flying:
		flying = false
		_release_control()
		_restore_hud()
		_clear_skip_hint()
		_clear_craft()
		if is_in_group("ui_screen"):
			remove_from_group("ui_screen")

func _hide_hud() -> void:
	_hidden_hud.clear()
	if is_instance_valid(world):
		for raw in world.find_children("*", "CanvasLayer", true, false):
			if raw is CanvasLayer and not raw.is_in_group("ui_screen"):
				_hide_node(raw)
	if is_inside_tree():
		var hud := get_tree().get_first_node_in_group("hud")
		if hud:
			_hide_node(hud)
			for key in ["hint", "compass", "crosshair"]:
				var part = hud.get(key)
				if part is CanvasLayer or part is CanvasItem:
					_hide_node(part)

func _hide_node(n: Node) -> void:
	if n == null or not is_instance_valid(n):
		return
	if not (n is CanvasLayer or n is CanvasItem or n is Node3D):
		return
	for e in _hidden_hud:
		if e[0] == n:
			return
	_hidden_hud.append([n, bool(n.get("visible"))])
	n.set("visible", false)

func _restore_hud() -> void:
	for e in _hidden_hud:
		if is_instance_valid(e[0]):
			var node: Node = e[0]
			node.set("visible", bool(e[1]))
	_hidden_hud.clear()

func _build_skip_hint() -> void:
	skip_layer = CanvasLayer.new()
	skip_layer.name = "FlightHintLayer"
	skip_layer.layer = 8
	add_child(skip_layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	skip_layer.add_child(root)
	skip_hint = Label.new()
	skip_hint.name = "SkipHint"
	skip_hint.text = "Space: skip"
	skip_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	skip_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	skip_hint.anchor_left = 0.5
	skip_hint.anchor_right = 0.5
	skip_hint.anchor_top = 1.0
	skip_hint.anchor_bottom = 1.0
	skip_hint.offset_left = -90.0
	skip_hint.offset_right = 90.0
	skip_hint.offset_top = -58.0
	skip_hint.offset_bottom = -30.0
	skip_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var font := FontVariation.new()
	font.base_font = MapArt.serif()
	font.spacing_glyph = 1
	skip_hint.add_theme_font_override("font", font)
	skip_hint.add_theme_font_size_override("font_size", 15)
	skip_hint.add_theme_color_override("font_color", Color(0.96, 0.94, 0.86, 0.88))
	skip_hint.add_theme_color_override("font_shadow_color", Color(0.04, 0.035, 0.03, 0.75))
	skip_hint.add_theme_constant_override("shadow_offset_x", 0)
	skip_hint.add_theme_constant_override("shadow_offset_y", 1)
	skip_hint.add_theme_constant_override("shadow_outline_size", 4)
	root.add_child(skip_hint)

func _clear_skip_hint() -> void:
	if is_instance_valid(skip_layer):
		if skip_layer.get_parent():
			skip_layer.get_parent().remove_child(skip_layer)
		skip_layer.free()
	skip_layer = null
	skip_hint = null

# ---------------------------------------------------------------- path

func _build_path() -> void:
	_path.clear()
	var flat := Vector2(end_point.x - start_point.x, end_point.z - start_point.z).length()
	duration = clampf(3.2 + flat * 0.02, MIN_DURATION, MAX_DURATION)
	var peak := clampf(20.0 + flat * 0.14, 22.0, 36.0)
	var mid_x := (start_point.x + end_point.x) * 0.5
	var mid_z := (start_point.z + end_point.z) * 0.5
	var base := maxf(start_point.y, end_point.y)
	peak = maxf(peak, _terrain_y(mid_x, mid_z) + 14.0 - base)
	_path.resize(PATH_STEPS + 1)
	for i in PATH_STEPS + 1:
		var t := float(i) / float(PATH_STEPS)
		var s := t * t * (3.0 - 2.0 * t)
		var x := lerpf(start_point.x, end_point.x, s)
		var z := lerpf(start_point.z, end_point.z, s)
		var y := lerpf(start_point.y, end_point.y, t) + 4.0 * t * (1.0 - t) * peak
		if i > 0 and i < PATH_STEPS:
			var env := clampf(minf(t, 1.0 - t) / 0.12, 0.0, 1.0)
			env = env * env * (3.0 - 2.0 * env)
			var need := _terrain_y(x, z) + CLEARANCE * env
			if y < need:
				y = need
		_path[i] = Vector3(x, y, z)
	_path[0] = start_point
	_path[PATH_STEPS] = end_point
	var horizontal := Vector3(end_point.x - start_point.x, 0.0, end_point.z - start_point.z)
	if horizontal.length_squared() > 0.0001:
		_forward = horizontal.normalized()
	else:
		_forward = Vector3.FORWARD
	_yaw = atan2(-_forward.x, -_forward.z)
	_pitch = 0.0

func _sample_path(t: float) -> Vector3:
	var f := clampf(t, 0.0, 1.0) * float(PATH_STEPS)
	var i := mini(int(f), PATH_STEPS - 1)
	return _path[i].lerp(_path[i + 1], f - float(i))

func _terrain_y(x: float, z: float) -> float:
	if terrain and terrain.data:
		var g := terrain.data.get_height(Vector3(x, 0.0, z))
		if is_finite(g):
			return g
	return 0.0

# ---------------------------------------------------------------- craft visuals

func _build_craft() -> void:
	craft = Node3D.new()
	craft.name = "SwordCraft"
	add_child(craft)

	sword_root = Node3D.new()
	sword_root.name = "FlyingSword"
	sword_root.position = Vector3(0.0, -0.10, -0.35)
	craft.add_child(sword_root)

	var blade_mesh := _build_blade_mesh()
	var blade := MeshInstance3D.new()
	blade.name = "Blade"
	blade.mesh = blade_mesh
	blade.material_override = _blade_material()
	blade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sword_root.add_child(blade)

	var aura := MeshInstance3D.new()
	aura.name = "BladeAura"
	aura.mesh = blade_mesh
	aura.material_override = _aura_material()
	aura.scale = Vector3(1.4, 2.6, 1.01)
	aura.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sword_root.add_child(aura)

	var gold_mat := _metal_material(GOLD, 0.85, 0.55, 0.28)
	var guard := MeshInstance3D.new()
	guard.name = "Guard"
	var guard_mesh := BoxMesh.new()
	guard_mesh.size = Vector3(0.66, 0.07, 0.12)
	guard.mesh = guard_mesh
	guard.material_override = gold_mat
	guard.position = Vector3(0.0, 0.0, 1.2)
	guard.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sword_root.add_child(guard)
	for side in [-1.0, 1.0]:
		var wing := MeshInstance3D.new()
		wing.name = "GuardWing"
		var wing_mesh := BoxMesh.new()
		wing_mesh.size = Vector3(0.16, 0.05, 0.2)
		wing.mesh = wing_mesh
		wing.material_override = gold_mat
		wing.position = Vector3(0.33 * side, 0.0, 1.14)
		wing.rotation.y = 0.5 * side
		wing.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sword_root.add_child(wing)

	var grip := MeshInstance3D.new()
	grip.name = "Grip"
	var grip_mesh := CylinderMesh.new()
	grip_mesh.top_radius = 0.04
	grip_mesh.bottom_radius = 0.048
	grip_mesh.height = 0.48
	grip_mesh.radial_segments = 10
	grip.mesh = grip_mesh
	grip.material_override = _metal_material(Color(0.08, 0.24, 0.22), 0.25, 0.18, 0.55)
	grip.position = Vector3(0.0, 0.0, 1.48)
	grip.rotation.x = PI * 0.5
	grip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sword_root.add_child(grip)

	var pommel := MeshInstance3D.new()
	pommel.name = "Pommel"
	var pommel_mesh := SphereMesh.new()
	pommel_mesh.radius = 0.075
	pommel_mesh.height = 0.15
	pommel_mesh.radial_segments = 12
	pommel_mesh.rings = 6
	pommel.mesh = pommel_mesh
	pommel.material_override = gold_mat
	pommel.position = Vector3(0.0, 0.0, 1.76)
	pommel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sword_root.add_child(pommel)

	for i in 4:
		var rune := MeshInstance3D.new()
		rune.name = "Rune"
		var rune_mesh := BoxMesh.new()
		rune_mesh.size = Vector3(0.075, 0.022, 0.18)
		rune.mesh = rune_mesh
		rune.material_override = gold_mat
		rune.position = Vector3(0.0, 0.058, 0.72 - i * 0.6)
		rune.rotation.y = PI * 0.25
		rune.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sword_root.add_child(rune)

	sword_light = OmniLight3D.new()
	sword_light.name = "SwordGlow"
	sword_light.light_color = JADE
	sword_light.light_energy = 1.7
	sword_light.omni_range = 8.5
	sword_light.shadow_enabled = false
	sword_light.position = Vector3(0.0, 0.45, -0.1)
	craft.add_child(sword_light)

	trail = _make_trail("SwordLightTrail", Vector3(0.0, -0.02, 0.78), 0.22, 0.52)
	trail.color_gradient = _trail_gradient([
		Color(0.66, 1.0, 0.9, 0.55),
		Color(0.32, 0.82, 1.0, 0.2),
		Color(0.22, 0.6, 1.0, 0.0),
	])
	craft.add_child(trail)

	trail_fine = _make_trail("SwordLightFine", Vector3(0.07, 0.05, 0.84), 0.1, 0.4)
	trail_fine.color_gradient = _trail_gradient([
		Color(0.9, 1.0, 0.95, 0.5),
		Color(0.55, 0.95, 1.0, 0.18),
		Color(0.35, 0.75, 1.0, 0.0),
	])
	craft.add_child(trail_fine)

	particles = _build_particles()
	craft.add_child(particles)

	_build_rider()

func _make_trail(label: String, at: Vector3, width: float, life: float) -> Trail3D:
	var t := Trail3D.new()
	t.name = label
	t.position = at
	t.lifetime = life
	t.width = width
	t.min_section_length = 0.05
	t.limit_mode = Trail3D.LIMIT_MODE_LIFETIME
	t.mesh_alignment = 1
	t.material_mode = 1
	t.tiling_mode = 0
	t.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 1.0))
	curve.add_point(Vector2(0.5, 0.5))
	curve.add_point(Vector2(1.0, 0.0))
	t.width_curve = curve
	t.emitting = true
	return t

func _trail_gradient(colors: Array) -> Gradient:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	grad.colors = PackedColorArray(colors)
	return grad

func _build_rider() -> void:
	var source := player.get("model") as Node3D if is_instance_valid(player) else null
	if source == null and is_instance_valid(player):
		source = player.get_node_or_null("Model") as Node3D
	if source == null:
		return
	var dup := source.duplicate(0) as Node3D
	if dup == null:
		return
	dup.name = "FlightRider"
	var turn := Basis(Vector3.UP, RIDER_TURN)
	dup.transform = Transform3D(turn * source.transform.basis, source.transform.origin)
	dup.visible = true
	craft.add_child(dup)
	rider = dup

func _build_particles() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "SwordMotes"
	p.amount = 22
	p.lifetime = 0.62
	p.local_coords = false
	p.explosiveness = 0.0
	p.randomness = 0.85
	p.visibility_aabb = AABB(Vector3(-25.0, -25.0, -25.0), Vector3(50.0, 50.0, 50.0))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.28
	pm.direction = Vector3(0.0, 0.12, 1.0)
	pm.spread = 35.0
	pm.initial_velocity_min = 0.4
	pm.initial_velocity_max = 1.6
	pm.gravity = Vector3(0.0, -0.7, 0.0)
	pm.scale_min = 0.35
	pm.scale_max = 1.05
	pm.color = JADE
	p.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.075, 0.075)
	var tex := GradientTexture2D.new()
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.4, 1.0])
	grad.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.45), Color(1, 1, 1, 0)])
	tex.gradient = grad
	tex.width = 64
	tex.height = 64
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_color = Color(0.78, 1.0, 0.93, 0.95)
	mat.albedo_texture = tex
	quad.material = mat
	p.draw_pass_1 = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.position = Vector3(0.0, 0.04, 1.0)
	p.emitting = true
	return p

func _blade_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.74, 0.97, 0.9)
	m.emission_enabled = true
	m.emission = Color(0.42, 1.0, 0.86)
	m.emission_energy_multiplier = 2.8
	m.metallic = 0.55
	m.roughness = 0.22
	m.rim_enabled = true
	m.rim = 0.85
	m.rim_tint = 0.6
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m

func _aura_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(0.45, 1.0, 0.85, 0.2)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m

func _metal_material(albedo: Color, energy: float, metallic: float, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.emission_enabled = true
	m.emission = albedo
	m.emission_energy_multiplier = energy
	m.metallic = metallic
	m.roughness = roughness
	return m

func _build_blade_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings: Array = [
		[1.15, 0.11, 0.03],
		[0.35, 0.155, 0.042],
		[-0.85, 0.16, 0.045],
		[-1.75, 0.105, 0.03],
	]
	var tip := Vector3(0.0, 0.0, -2.35)
	for i in rings.size() - 1:
		var a := _blade_ring(rings[i])
		var b := _blade_ring(rings[i + 1])
		for k in 4:
			var k2 := (k + 1) % 4
			_add_flat_tri(st, a[k], a[k2], b[k2])
			_add_flat_tri(st, a[k], b[k2], b[k])
	var last := _blade_ring(rings[rings.size() - 1])
	for k in 4:
		var k2 := (k + 1) % 4
		_add_flat_tri(st, last[k], last[k2], tip)
	return st.commit()

func _blade_ring(r: Array) -> Array:
	var z: float = r[0]
	var w: float = r[1]
	var th: float = r[2]
	return [
		Vector3(-w, 0.0, z),
		Vector3(0.0, th, z),
		Vector3(w, 0.0, z),
		Vector3(0.0, -th, z),
	]

func _add_flat_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	var normal := (b - a).cross(c - a)
	if normal.length_squared() < 0.00000001:
		return
	normal = normal.normalized()
	var center := Vector3(0.0, 0.0, (a.z + b.z + c.z) / 3.0)
	if normal.dot(((a + b + c) / 3.0) - center) < 0.0:
		normal = -normal
		var tmp := b
		b = c
		c = tmp
	for v in [a, b, c]:
		st.set_normal(normal)
		st.add_vertex(v)

# ---------------------------------------------------------------- control / camera

func _take_control() -> void:
	old_camera = get_viewport().get_camera_3d() if is_inside_tree() else null
	var model := player.get("model") as Node3D
	if model == null:
		model = player.get_node_or_null("Model") as Node3D
	_model_was_visible = model.visible if model else true
	var inv = player.get("invulnerable")
	_invulnerable_was = bool(inv) if inv != null else false
	var st = player.get("state")
	_prior_state = str(st) if st != null else ""
	_player_physics = player.is_physics_processing()
	player.set_physics_process(false)
	if model:
		model.visible = false
	player.set("invulnerable", true)
	_combat = player.get_node_or_null("PlayerCombat")
	if _combat:
		_combat_physics = _combat.is_physics_processing()
		_combat_input = _combat.is_processing_input()
		_combat.set_physics_process(false)
		_combat.set_process_input(false)
	_interactor = player.get_node_or_null("Interactor")
	if _interactor:
		_interactor_physics = _interactor.is_physics_processing()
		_interactor.set_physics_process(false)
	_rig = player.get_node_or_null("CameraRig") as Node3D
	if _rig:
		_rig_process = _rig.is_processing()
		_rig_unhandled = _rig.is_processing_unhandled_input()
		_rig.set_process(false)
		_rig.set_process_unhandled_input(false)
	if is_inside_tree():
		if old_camera:
			old_camera.current = false
		flight_camera = Camera3D.new()
		flight_camera.name = "SwordFlightCamera"
		flight_camera.fov = 58.0
		flight_camera.near = 0.05
		flight_camera.far = 500.0
		add_child(flight_camera)
		var right := _forward.cross(Vector3.UP)
		if right.length_squared() < 0.0001:
			right = Vector3.RIGHT
		flight_camera.global_position = start_point - _forward * CAM_BACK + right.normalized() * CAM_SIDE + Vector3.UP * CAM_UP
		flight_camera.current = true

func _release_control() -> void:
	if is_instance_valid(player):
		var model := player.get("model") as Node3D
		if model == null:
			model = player.get_node_or_null("Model") as Node3D
		if model:
			model.visible = _model_was_visible
		player.set("invulnerable", _invulnerable_was)
		if "velocity" in player:
			player.set("velocity", Vector3.ZERO)
		if _prior_state != "" and "state" in player and str(player.get("state")) != _prior_state:
			player.set("state", _prior_state)
		if is_instance_valid(_rig):
			_rig.global_position = end_point + Vector3.UP * 1.5
			_rig.reset_physics_interpolation()
		player.reset_physics_interpolation()
		player.set_physics_process(_player_physics)
	if is_instance_valid(_combat):
		_combat.set_physics_process(_combat_physics)
		_combat.set_process_input(_combat_input)
	if is_instance_valid(_interactor):
		_interactor.set_physics_process(_interactor_physics)
	if is_instance_valid(_rig):
		_rig.set_process(_rig_process)
		_rig.set_process_unhandled_input(_rig_unhandled)
	if is_instance_valid(old_camera):
		old_camera.current = true
		old_camera.make_current()
	if is_instance_valid(flight_camera):
		flight_camera.current = false
		if flight_camera.get_parent():
			flight_camera.get_parent().remove_child(flight_camera)
		flight_camera.free()
	flight_camera = null
	old_camera = null
	_combat = null
	_interactor = null
	_rig = null

func _clear_craft() -> void:
	if is_instance_valid(craft):
		if craft.get_parent():
			craft.get_parent().remove_child(craft)
		craft.free()
	craft = null
	rider = null
	sword_root = null
	sword_light = null
	trail = null
	trail_fine = null
	particles = null

func _play_wind() -> void:
	wind_calls += 1
	var at := Vector3.INF
	if is_instance_valid(player):
		at = player.global_position
	Game.sfx(WIND_EVENT, at)

func _update_pose(delta: float, t: float) -> void:
	var pos := _sample_path(t)
	var eps := 0.02
	var tangent := _sample_path(minf(t + eps, 1.0)) - _sample_path(maxf(t - eps, 0.0))
	var horizontal := Vector3(tangent.x, 0.0, tangent.z)
	if horizontal.length_squared() > 0.0001:
		_forward = _forward.lerp(horizontal.normalized(), 1.0 - exp(-9.0 * delta)).normalized() if delta > 0.0 else horizontal.normalized()
	var target_yaw := atan2(-_forward.x, -_forward.z)
	var target_pitch := clampf(atan2(tangent.y, maxf(Vector2(tangent.x, tangent.z).length(), 0.001)), -0.5, 0.5)
	if delta > 0.0:
		_yaw = lerp_angle(_yaw, target_yaw, 1.0 - exp(-6.0 * delta))
		_pitch = lerpf(_pitch, target_pitch, 1.0 - exp(-4.0 * delta))
	else:
		_yaw = target_yaw
		_pitch = target_pitch
	if is_instance_valid(player):
		player.global_position = pos
		if "velocity" in player:
			player.set("velocity", Vector3.ZERO)
		if player.get("invulnerable") != true:
			player.set("invulnerable", true)
		player.reset_physics_interpolation()
	if is_instance_valid(craft):
		var basis := Basis(Vector3.UP, _yaw) * Basis(Vector3.RIGHT, _pitch)
		craft.transform = Transform3D(basis, pos)
	if is_instance_valid(sword_root):
		sword_root.position.y = -0.10 + sin(elapsed * 2.6) * 0.015
	_update_camera(pos, delta)

func _update_camera(pos: Vector3, delta: float) -> void:
	if not is_instance_valid(flight_camera):
		return
	var right := _forward.cross(Vector3.UP)
	if right.length_squared() < 0.0001:
		right = Vector3.RIGHT
	right = right.normalized()
	var cam_target := pos - _forward * CAM_BACK + right * CAM_SIDE + Vector3.UP * CAM_UP
	cam_target.x = clampf(cam_target.x, -59.0, 59.0)
	cam_target.z = clampf(cam_target.z, -59.0, 59.0)
	cam_target.y = maxf(cam_target.y, _terrain_y(cam_target.x, cam_target.z) + CAM_TERRAIN_CLEAR)
	var look_target := pos + Vector3.UP * CAM_LOOK_UP + _forward * CAM_LOOK_AHEAD
	if delta <= 0.0:
		_cam_pos = cam_target
		_cam_look = look_target
	else:
		_cam_pos = _cam_pos.lerp(cam_target, 1.0 - exp(-5.5 * delta))
		_cam_look = _cam_look.lerp(look_target, 1.0 - exp(-8.0 * delta))
	var ground := _terrain_y(_cam_pos.x, _cam_pos.z)
	if _cam_pos.y < ground + 1.6:
		_cam_pos.y = ground + 1.6
	var dir := _cam_look - _cam_pos
	if dir.length_squared() > 0.0001:
		flight_camera.global_transform = Transform3D(Basis.looking_at(dir.normalized(), Vector3.UP), _cam_pos)
	else:
		flight_camera.global_position = _cam_pos
