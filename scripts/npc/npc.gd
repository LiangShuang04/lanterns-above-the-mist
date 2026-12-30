class_name Npc
extends Node3D
## A story NPC standing in the world: scavenger model tinted from the dialogue's `look`,
## a primitive hat/prop, a billboard name tag, a capsule collider, breathing bob, turns to
## the player, shows "[E] Talk to <name>" in reach and opens the DialogueUI on interact.

const MODEL := "res://assets/models/scavenger.glb"
const TALK_REACH := 2.2
const FACE_REACH := 4.0
const TAG_REACH := 8.0

var npc_id := ""
var display_name := ""
var title := ""
var data: Dictionary = {}

var player: Node3D
var prompt_label: Label
var _prompt_layer: CanvasLayer
var _visual: Node3D
var _name_tag: Label3D
var _bob_t := 0.0
var _prompt_text := ""

func setup(d: Dictionary) -> void:
	data = d
	npc_id = str(d.get("npc", ""))
	display_name = str(d.get("name", npc_id))
	title = str(d.get("title", ""))

func _ready() -> void:
	add_to_group("npc")
	if npc_id == "":
		npc_id = name
	else:
		name = "Npc_%s" % npc_id.validate_node_name()
	_build_visual()
	_build_tag()
	_build_collider()
	_build_prompt()
	player = _find_player()

func _build_visual() -> void:
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)
	if ResourceLoader.exists(MODEL):
		_visual.add_child((load(MODEL) as PackedScene).instantiate())
	else:
		var fallback := MeshInstance3D.new()
		var capsule := CapsuleMesh.new()
		capsule.radius = 0.3
		capsule.height = 1.7
		fallback.mesh = capsule
		fallback.position.y = 0.85
		_visual.add_child(fallback)
	var look: Variant = data.get("look", {})
	if not look is Dictionary:
		look = {}
	var tint := _tint(look.get("tint", [1.0, 1.0, 1.0]))
	for mi in _visual.find_children("*", "MeshInstance3D", true, false):
		_tint_instance(mi as MeshInstance3D, tint)
	_add_hat(str(look.get("hat", "none")), tint)
	_add_prop(str(look.get("prop", "none")), tint)

func _tint(t: Variant) -> Color:
	if t is Array and (t as Array).size() >= 3:
		return Color(float(t[0]), float(t[1]), float(t[2]))
	return Color(1, 1, 1)

func _tint_instance(mi: MeshInstance3D, tint: Color) -> void:
	if mi.mesh == null:
		return
	for i in mi.mesh.get_surface_count():
		var src := mi.mesh.surface_get_material(i)
		if src is BaseMaterial3D:
			var mat := src.duplicate() as BaseMaterial3D
			var c := mat.albedo_color
			mat.albedo_color = Color(clampf(c.r * tint.r, 0.0, 1.0), clampf(c.g * tint.g, 0.0, 1.0), clampf(c.b * tint.b, 0.0, 1.0), c.a)
			mi.set_surface_override_material(i, mat)
		elif src == null:
			var mat := StandardMaterial3D.new()
			mat.albedo_color = tint
			mat.roughness = 0.85
			mi.set_surface_override_material(i, mat)

func _mat(color: Color, emission := Color(0, 0, 0), energy := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.85
	if energy > 0.0:
		m.emission_enabled = true
		m.emission = emission
		m.emission_energy_multiplier = energy
	return m

func _part(parent: Node3D, mesh: Mesh, pos: Vector3, material: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation = rot
	mi.material_override = material
	parent.add_child(mi)
	return mi

func _add_hat(kind: String, tint: Color) -> void:
	if kind == "" or kind == "none":
		return
	var cloth := _mat(Color(0.20, 0.18, 0.16).lerp(tint, 0.35))
	var metal := _mat(Color(0.36, 0.34, 0.31))
	match kind:
		"hood":
			var hood_m := SphereMesh.new()
			hood_m.radius = 0.18
			hood_m.height = 0.34
			_part(_visual, hood_m, Vector3(0, 1.69, 0.02), cloth)
		"cap":
			var top := CylinderMesh.new()
			top.top_radius = 0.10
			top.bottom_radius = 0.125
			top.height = 0.09
			_part(_visual, top, Vector3(0, 1.74, 0), cloth)
			var brim := BoxMesh.new()
			brim.size = Vector3(0.22, 0.02, 0.14)
			_part(_visual, brim, Vector3(0, 1.70, -0.14), cloth)
		"helmet":
			var helmet_m := SphereMesh.new()
			helmet_m.radius = 0.165
			helmet_m.height = 0.32
			_part(_visual, helmet_m, Vector3(0, 1.72, 0), metal)
			var rim := CylinderMesh.new()
			rim.top_radius = 0.19
			rim.bottom_radius = 0.19
			rim.height = 0.025
			_part(_visual, rim, Vector3(0, 1.66, 0), metal)

func _add_prop(kind: String, tint: Color) -> void:
	if kind == "" or kind == "none":
		return
	var wood := _mat(Color(0.34, 0.25, 0.16).lerp(tint, 0.25))
	var metal := _mat(Color(0.38, 0.36, 0.33))
	var cloth := _mat(Color(0.28, 0.22, 0.15).lerp(tint, 0.3))
	match kind:
		"lantern":
			var body := CylinderMesh.new()
			body.top_radius = 0.05
			body.bottom_radius = 0.065
			body.height = 0.16
			_part(_visual, body, Vector3(0.32, 0.86, -0.08), metal)
			var glass := SphereMesh.new()
			glass.radius = 0.045
			glass.height = 0.09
			var glow := _mat(Color(1.0, 0.82, 0.45), Color(1.0, 0.72, 0.32), 2.2)
			_part(_visual, glass, Vector3(0.32, 0.86, -0.08), glow)
			var handle := TorusMesh.new()
			handle.inner_radius = 0.035
			handle.outer_radius = 0.05
			_part(_visual, handle, Vector3(0.32, 0.98, -0.08), metal, Vector3(PI * 0.5, 0, 0))
		"crossbow":
			var stock := BoxMesh.new()
			stock.size = Vector3(0.06, 0.06, 0.48)
			_part(_visual, stock, Vector3(0.26, 1.05, 0.06), wood)
			var prod := BoxMesh.new()
			prod.size = Vector3(0.38, 0.04, 0.05)
			_part(_visual, prod, Vector3(0.26, 1.05, 0.28), metal)
		"staff":
			var staff := CylinderMesh.new()
			staff.top_radius = 0.022
			staff.bottom_radius = 0.028
			staff.height = 1.75
			_part(_visual, staff, Vector3(0.34, 0.90, -0.06), wood)
			var knob := SphereMesh.new()
			knob.radius = 0.045
			knob.height = 0.09
			_part(_visual, knob, Vector3(0.34, 1.79, -0.06), metal)
		"satchel":
			var bag := BoxMesh.new()
			bag.size = Vector3(0.12, 0.26, 0.22)
			_part(_visual, bag, Vector3(-0.24, 0.95, 0.02), cloth)
			var strap := BoxMesh.new()
			strap.size = Vector3(0.04, 0.62, 0.04)
			_part(_visual, strap, Vector3(-0.20, 1.25, 0.02), cloth, Vector3(0, 0, 0.25))

func _build_tag() -> void:
	_name_tag = Label3D.new()
	_name_tag.name = "NameTag"
	_name_tag.text = display_name
	_name_tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_name_tag.font_size = 40
	_name_tag.pixel_size = 0.0035
	_name_tag.outline_size = 10
	_name_tag.outline_modulate = Color(0.05, 0.04, 0.03, 0.95)
	_name_tag.modulate = Color(0.95, 0.86, 0.70)
	_name_tag.position = Vector3(0, 2.1, 0)
	_name_tag.no_depth_test = false
	add_child(_name_tag)

func _build_collider() -> void:
	var body := StaticBody3D.new()
	body.name = "Body"
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.75
	col.shape = cap
	col.position.y = 0.875
	body.add_child(col)
	add_child(body)

func _build_prompt() -> void:
	_prompt_layer = CanvasLayer.new()
	_prompt_layer.layer = 5
	add_child(_prompt_layer)
	var root := UiRoot.on(_prompt_layer)
	prompt_label = Label.new()
	prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	prompt_label.anchor_left = 0.0
	prompt_label.anchor_right = 1.0
	prompt_label.anchor_top = 0.66
	prompt_label.anchor_bottom = 0.66
	prompt_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	prompt_label.add_theme_font_size_override("font_size", 17)
	prompt_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	prompt_label.add_theme_constant_override("shadow_offset_y", 2)
	root.add_child(prompt_label)

func _find_player() -> Node3D:
	if not is_inside_tree():
		return null
	var p := get_tree().get_first_node_in_group("player") as Node3D
	if p == null:
		p = get_tree().root.find_child("Player", true, false) as Node3D
	return p

func _ui() -> Node:
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group("dialogue_ui")

func _ui_open() -> bool:
	var ui := _ui()
	return ui != null and ui.has_method("is_open") and bool(ui.call("is_open"))

func _player_target() -> bool:
	if player == null:
		return false
	var it := player.get_node_or_null("Interactor")
	return it != null and it.get("target") != null

func _in_front_of_camera() -> bool:
	if not is_inside_tree():
		return false
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return true
	var to := (global_position + Vector3.UP * 1.2) - cam.global_position
	if to.length_squared() < 0.001:
		return true
	return (-cam.global_transform.basis.z).dot(to.normalized()) > 0.05

func _distance_to_player() -> float:
	if player == null or not is_instance_valid(player):
		return INF
	var to := player.global_position - global_position
	to.y = 0.0
	return to.length()

func _can_talk() -> bool:
	if data.is_empty():
		return false
	if _ui_open() or _player_target():
		return false
	if not _in_front_of_camera():
		return false
	return _distance_to_player() <= TALK_REACH

func _process(delta: float) -> void:
	if player == null or not is_instance_valid(player):
		player = _find_player()
	var d := _distance_to_player()
	if player != null and is_instance_valid(player):
		var to := player.global_position - global_position
		to.y = 0.0
		if to.length() > 0.05 and d <= FACE_REACH:
			var target_yaw := atan2(-to.x, -to.z)
			rotation.y = lerp_angle(rotation.y, target_yaw, clampf(delta * 6.0, 0.0, 1.0))
	_bob_t += delta
	if _visual:
		_visual.position.y = sin(_bob_t * 1.7) * 0.012
	if _name_tag:
		var a := clampf((TAG_REACH - d) / 1.5, 0.0, 1.0) if not _ui_open() else 0.0
		_name_tag.modulate.a = a
		_name_tag.visible = a > 0.01
	_update_prompt()

func _update_prompt() -> void:
	if prompt_label == null:
		return
	var show := _can_talk()
	var text := ("[E]  Talk to %s" % display_name) if show else ""
	if text != _prompt_text:
		_prompt_text = text
		prompt_label.text = text

func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("interact"):
		return
	if not _can_talk():
		return
	var ui := _ui()
	if ui == null:
		ui = _ensure_ui()
	if ui == null:
		return
	get_viewport().set_input_as_handled()
	ui.call("open", self, data)
	_update_prompt()

func _ensure_ui() -> Node:
	if not is_inside_tree():
		return null
	var ui := DialogueUI.new()
	ui.name = "DialogueUI"
	var host: Node = get_tree().current_scene
	if host == null:
		host = get_parent()
	host.add_child(ui)
	return ui
