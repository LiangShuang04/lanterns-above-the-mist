class_name Npc
extends Node3D
## A story NPC standing in the world: the cultivator model dressed from the dialogue's
## `look` (robe/accent colours, hat/hair accessory, prop) in a relaxed idle pose, a
## billboard name tag and quest marker ("!" a quest to offer, "?" a talk_ step waiting),
## a capsule collider, turns to the player, shows "[E] Talk to <name>" in reach and opens
## the DialogueUI on interact.

const MODEL := "res://assets/models/cultivator.glb"
const TALK_REACH := 2.2
const FACE_REACH := 4.0
const TAG_REACH := 8.0
const MARKER_POLL := 0.25

var npc_id := ""
var display_name := ""
var title := ""
var data: Dictionary = {}

var player: Node3D
var prompt_label: Label
var marker: Label3D
var robe_color := Color(0.085, 0.115, 0.22)
var accent_color := Color(0.60, 0.13, 0.09)
var _prompt_layer: CanvasLayer
var _visual: Node3D
var _name_tag: Label3D
var _bob_t := 0.0
var _prompt_text := ""
var _marker_kind := ""
var _marker_t := 0.0
var _pose_seed := 0.0
var _parts := {}
var _base_pose := {}
var _state_ref: Object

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
	_pose_seed = float(abs(npc_id.hash()) % 628) / 100.0
	_build_visual()
	_build_tag()
	_build_marker()
	_build_collider()
	_build_prompt()
	player = _find_player()
	_watch_state()
	refresh_marker()

# ---------------------------------------------------------------- visuals

func _col(v: Variant, fallback: Color) -> Color:
	if v is Array and (v as Array).size() >= 3:
		return Color(float(v[0]), float(v[1]), float(v[2]))
	return fallback

func _look() -> Dictionary:
	var look: Variant = data.get("look", {})
	return look if look is Dictionary else {}

func _build_visual() -> void:
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)
	var model: Node3D
	if ResourceLoader.exists(MODEL):
		model = (load(MODEL) as PackedScene).instantiate() as Node3D
	else:
		model = Node3D.new()
		var fallback := MeshInstance3D.new()
		var capsule := CapsuleMesh.new()
		capsule.radius = 0.3
		capsule.height = 1.7
		fallback.mesh = capsule
		fallback.position.y = 0.85
		model.add_child(fallback)
	_visual.add_child(model)
	var look := _look()
	var tint := _col(look.get("tint", null), Color(1, 1, 1))
	robe_color = _col(look.get("robe", null), Color(0.085, 0.115, 0.22))
	if not look.has("robe") and look.has("tint"):
		robe_color = tint
	accent_color = _col(look.get("accent", null), Color(0.60, 0.13, 0.09))
	_apply_look(model, look)
	_pose_idle(model, look)
	_add_hat(str(look.get("hat", "none")), look)
	_add_hair(look)
	_add_prop(str(look.get("prop", "none")), look)

func _apply_look(model: Node3D, look: Dictionary) -> void:
	var has_hair_color := look.has("hair_color")
	var hair_color := _col(look.get("hair_color", null), Color(0.045, 0.038, 0.035))
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			if src is BaseMaterial3D:
				var mat := (src as BaseMaterial3D).duplicate() as BaseMaterial3D
				var mname := mat.resource_name
				match mname:
					"coat":
						mat.albedo_color = Color(robe_color.r, robe_color.g, robe_color.b, mat.albedo_color.a)
					"coat_lapel":
						var lapel := robe_color.lightened(0.08)
						mat.albedo_color = Color(lapel.r, lapel.g, lapel.b, mat.albedo_color.a)
					"coat_trim":
						var trim := accent_color.lerp(robe_color.lightened(0.25), 0.35)
						mat.albedo_color = Color(trim.r, trim.g, trim.b, mat.albedo_color.a)
					"scarf", "collar_rust":
						mat.albedo_color = Color(accent_color.r, accent_color.g, accent_color.b, mat.albedo_color.a)
					"trousers", "wrap", "wrap_edge":
						mat.albedo_color = mat.albedo_color.lerp(robe_color, 0.16)
					"hair":
						if has_hair_color:
							mat.albedo_color = Color(hair_color.r, hair_color.g, hair_color.b, mat.albedo_color.a)
					_:
						pass
				mi.set_surface_override_material(i, mat)
			elif src == null:
				var mat := StandardMaterial3D.new()
				mat.albedo_color = robe_color
				mat.roughness = 0.85
				mi.set_surface_override_material(i, mat)

## Relaxed standing pose: arms hang slightly forward, elbows bent, left hand near the sash,
## head a touch lowered. The model has no skeleton, so the joint-pivoted parts are posed.
func _pose_idle(model: Node3D, look: Dictionary) -> void:
	_parts.clear()
	_base_pose.clear()
	for pname in ["arm_l", "arm_r", "fore_l", "fore_r", "hand_l", "hand_r", "head"]:
		var p := model.get_node_or_null(pname) as Node3D
		if p != null:
			_parts[pname] = p
	_base_pose = {
		"arm_r": Vector3(0.10, 0.0, 0.09),
		"arm_l": Vector3(0.06, 0.0, -0.09),
		"fore_r": Vector3(0.42, 0.0, -0.06),
		"fore_l": Vector3(0.62, 0.12, 0.14),
		"hand_r": Vector3(0.06, 0.0, 0.0),
		"hand_l": Vector3(0.10, 0.0, 0.0),
		"head": Vector3(-0.03, 0.0, 0.0),
	}
	if str(look.get("prop", "")) == "staff":
		_base_pose["arm_r"] = Vector3(0.10, 0.0, 0.07)
		_base_pose["fore_r"] = Vector3(0.50, 0.0, -0.04)
	elif str(look.get("prop", "")) == "lantern":
		_base_pose["arm_r"] = Vector3(0.10, 0.0, 0.10)
		_base_pose["fore_r"] = Vector3(0.55, 0.0, -0.04)
	for k in _base_pose.keys():
		if _parts.has(k):
			(_parts[k] as Node3D).rotation = _base_pose[k]

func _animate_idle() -> void:
	if _parts.is_empty():
		return
	var t := _bob_t + _pose_seed
	var breath := sin(t * 1.3)
	var sway := sin(t * 0.42)
	var arm_r: Vector3 = _base_pose["arm_r"]
	var arm_l: Vector3 = _base_pose["arm_l"]
	var fore_r: Vector3 = _base_pose["fore_r"]
	var fore_l: Vector3 = _base_pose["fore_l"]
	var head: Vector3 = _base_pose["head"]
	if _parts.has("arm_r"):
		(_parts["arm_r"] as Node3D).rotation = Vector3(arm_r.x + breath * 0.010, 0.0, arm_r.z + breath * 0.006)
	if _parts.has("arm_l"):
		(_parts["arm_l"] as Node3D).rotation = Vector3(arm_l.x + breath * 0.008, 0.0, arm_l.z - breath * 0.006)
	if _parts.has("fore_r"):
		(_parts["fore_r"] as Node3D).rotation = Vector3(fore_r.x + breath * 0.018, 0.0, fore_r.z)
	if _parts.has("fore_l"):
		(_parts["fore_l"] as Node3D).rotation = Vector3(fore_l.x + breath * 0.014, fore_l.y + sway * 0.04, fore_l.z)
	if _parts.has("head"):
		(_parts["head"] as Node3D).rotation = Vector3(head.x + breath * 0.012, sway * 0.12, head.z)

func _mat(color: Color, emission := Color(0, 0, 0), energy := 0.0, metal := 0.0, rough := 0.85) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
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

func _accessory_parent(node_name: String) -> Node3D:
	var old := _visual.get_node_or_null(node_name)
	if old != null:
		_visual.remove_child(old)
		old.queue_free()
	var p := Node3D.new()
	p.name = node_name
	_visual.add_child(p)
	return p

func _add_hat(kind: String, look: Dictionary) -> void:
	if kind == "" or kind == "none":
		return
	var hat := _accessory_parent("Hat")
	var cloth_col := _col(look.get("hat_color", null), robe_color.darkened(0.35))
	var cloth := _mat(cloth_col)
	var cloth_dark := _mat(cloth_col.darkened(0.25))
	var metal := _mat(Color(0.36, 0.34, 0.31), Color(0, 0, 0), 0.0, 0.6, 0.5)
	match kind:
		"hood":
			# Open hood: cloth cowl behind the head, a rim framing the face, a shoulder drape.
			# Nothing sits in front of the face plane (z < -0.03), so the face stays visible.
			var cowl_m := SphereMesh.new()
			cowl_m.radius = 0.145
			cowl_m.height = 0.32
			var cowl := _part(hat, cowl_m, Vector3(0, 1.69, 0.115), cloth)
			cowl.scale = Vector3(1.08, 1.05, 1.0)
			var rim_m := TorusMesh.new()
			rim_m.inner_radius = 0.098
			rim_m.outer_radius = 0.13
			_part(hat, rim_m, Vector3(0, 1.69, 0.022), cloth_dark, Vector3(PI * 0.5, 0, 0))
			var side_l := BoxMesh.new()
			side_l.size = Vector3(0.035, 0.26, 0.055)
			_part(hat, side_l, Vector3(-0.128, 1.62, 0.015), cloth_dark, Vector3(0.0, 0.0, -0.06))
			var side_r := BoxMesh.new()
			side_r.size = Vector3(0.035, 0.26, 0.055)
			_part(hat, side_r, Vector3(0.128, 1.62, 0.015), cloth_dark, Vector3(0.0, 0.0, 0.06))
			var collar_m := CylinderMesh.new()
			collar_m.top_radius = 0.115
			collar_m.bottom_radius = 0.215
			collar_m.height = 0.15
			_part(hat, collar_m, Vector3(0, 1.49, 0.03), cloth_dark)
			var drape_back := BoxMesh.new()
			drape_back.size = Vector3(0.32, 0.20, 0.04)
			_part(hat, drape_back, Vector3(0, 1.50, 0.13), cloth, Vector3(0.18, 0.0, 0.0))
		"cap":
			var cone := CylinderMesh.new()
			cone.top_radius = 0.012
			cone.bottom_radius = 0.29
			cone.height = 0.13
			_part(hat, cone, Vector3(0, 1.80, 0.005), cloth)
			var knob := SphereMesh.new()
			knob.radius = 0.022
			knob.height = 0.044
			_part(hat, knob, Vector3(0, 1.875, 0.005), cloth_dark)
			var band := TorusMesh.new()
			band.inner_radius = 0.12
			band.outer_radius = 0.135
			_part(hat, band, Vector3(0, 1.76, 0.005), cloth_dark)
		"helmet":
			var helmet_m := SphereMesh.new()
			helmet_m.radius = 0.16
			helmet_m.height = 0.31
			_part(hat, helmet_m, Vector3(0, 1.71, 0.01), metal)
			var rim := TorusMesh.new()
			rim.inner_radius = 0.145
			rim.outer_radius = 0.19
			_part(hat, rim, Vector3(0, 1.66, 0), metal)

func _add_hair(look: Dictionary) -> void:
	var kind := str(look.get("hair", "none"))
	var beard: Variant = look.get("beard", null)
	var has_hair_color := look.has("hair_color")
	var hair_col := _col(beard, _col(look.get("hair_color", null), Color(0.045, 0.038, 0.035)))
	var hair_mat := _mat(hair_col, Color(0, 0, 0), 0.0, 0.0, 0.72)
	if kind != "" and kind != "none":
		var acc := _accessory_parent("HairAccessory")
		match kind:
			"topknot_pin":
				var pin := CylinderMesh.new()
				pin.top_radius = 0.006
				pin.bottom_radius = 0.007
				pin.height = 0.24
				var pin_m := _mat(accent_color, accent_color, 0.25, 0.55, 0.45)
				_part(acc, pin, Vector3(0, 1.79, 0.045), pin_m, Vector3(0, 0, PI * 0.5 + 0.15))
				var bead := SphereMesh.new()
				bead.radius = 0.019
				bead.height = 0.038
				var jade := _mat(Color(0.55, 0.95, 0.78), Color(0.35, 0.95, 0.65), 1.4, 0.0, 0.3)
				_part(acc, bead, Vector3(0.115, 1.805, 0.048), jade)
				var bead2 := SphereMesh.new()
				bead2.radius = 0.014
				bead2.height = 0.028
				_part(acc, bead2, Vector3(-0.115, 1.77, 0.042), jade)
			"bun":
				var bun := SphereMesh.new()
				bun.radius = 0.068
				bun.height = 0.11
				_part(acc, bun, Vector3(0, 1.77, 0.075), hair_mat)
				var ribbon := TorusMesh.new()
				ribbon.inner_radius = 0.05
				ribbon.outer_radius = 0.068
				var ribbon_m := _mat(accent_color)
				_part(acc, ribbon, Vector3(0, 1.74, 0.07), ribbon_m, Vector3(PI * 0.5, 0, 0))
			"headband":
				var band := TorusMesh.new()
				band.inner_radius = 0.088
				band.outer_radius = 0.108
				var band_m := _mat(accent_color)
				_part(acc, band, Vector3(0, 1.70, 0.005), band_m, Vector3(PI * 0.5, 0, 0))
				var tail := BoxMesh.new()
				tail.size = Vector3(0.035, 0.18, 0.012)
				_part(acc, tail, Vector3(0.045, 1.61, 0.115), band_m, Vector3(0.25, 0.0, 0.18))
				var tail2 := BoxMesh.new()
				tail2.size = Vector3(0.03, 0.14, 0.012)
				_part(acc, tail2, Vector3(0.085, 1.63, 0.11), band_m, Vector3(0.25, 0.0, 0.32))
	if beard != null and (beard is Array or beard is bool or beard is String):
		var bcol := _col(beard, Color(0.76, 0.74, 0.70))
		if beard is bool:
			bcol = Color(0.76, 0.74, 0.70)
		var bacc := _accessory_parent("Beard")
		var bmat := _mat(bcol, Color(0, 0, 0), 0.0, 0.0, 0.9)
		var chin := CylinderMesh.new()
		chin.top_radius = 0.058
		chin.bottom_radius = 0.012
		chin.height = 0.18
		_part(bacc, chin, Vector3(0, 1.50, -0.072), bmat)
		var stache := BoxMesh.new()
		stache.size = Vector3(0.085, 0.018, 0.02)
		_part(bacc, stache, Vector3(0, 1.585, -0.088), bmat)

func _add_prop(kind: String, look: Dictionary) -> void:
	if kind == "" or kind == "none":
		return
	var prop := _accessory_parent("Prop")
	var wood_col := _col(look.get("prop_color", null), Color(0.34, 0.25, 0.16))
	var wood := _mat(wood_col, Color(0, 0, 0), 0.0, 0.0, 0.7)
	var metal := _mat(Color(0.38, 0.36, 0.33), Color(0, 0, 0), 0.0, 0.6, 0.5)
	var cloth := _mat(robe_color.lerp(Color(0.28, 0.22, 0.15), 0.6))
	match kind:
		"lantern":
			var body := CylinderMesh.new()
			body.top_radius = 0.045
			body.bottom_radius = 0.06
			body.height = 0.15
			var frame_m := _mat(Color(0.42, 0.30, 0.16), Color(0, 0, 0), 0.0, 0.65, 0.45)
			_part(prop, body, Vector3(0.34, 0.86, -0.10), frame_m, Vector3(0, 0, 0.08))
			var glass := SphereMesh.new()
			glass.radius = 0.043
			glass.height = 0.085
			var glow := _mat(Color(1.0, 0.82, 0.45), Color(1.0, 0.72, 0.32), 2.4)
			_part(prop, glass, Vector3(0.34, 0.86, -0.10), glow)
			var handle := TorusMesh.new()
			handle.inner_radius = 0.032
			handle.outer_radius = 0.048
			_part(prop, handle, Vector3(0.34, 0.97, -0.10), metal, Vector3(PI * 0.5, 0, 0))
			var tassel := CylinderMesh.new()
			tassel.top_radius = 0.008
			tassel.bottom_radius = 0.004
			tassel.height = 0.14
			_part(prop, tassel, Vector3(0.34, 0.72, -0.10), _mat(accent_color))
		"crossbow":
			var stock := BoxMesh.new()
			stock.size = Vector3(0.05, 0.055, 0.42)
			_part(prop, stock, Vector3(0.26, 1.00, 0.10), wood, Vector3(-0.3, 0, 0))
			var prod := BoxMesh.new()
			prod.size = Vector3(0.36, 0.035, 0.045)
			_part(prop, prod, Vector3(0.26, 1.06, 0.28), metal, Vector3(-0.3, 0, 0))
			var string_m := BoxMesh.new()
			string_m.size = Vector3(0.33, 0.008, 0.008)
			_part(prop, string_m, Vector3(0.26, 1.03, 0.20), _mat(Color(0.72, 0.68, 0.58)), Vector3(-0.3, 0, 0))
			var bolt := CylinderMesh.new()
			bolt.top_radius = 0.006
			bolt.bottom_radius = 0.006
			bolt.height = 0.34
			_part(prop, bolt, Vector3(0.26, 1.03, 0.10), wood, Vector3(PI * 0.5 - 0.3, 0, 0))
			var quiver := CylinderMesh.new()
			quiver.top_radius = 0.045
			quiver.bottom_radius = 0.038
			quiver.height = 0.34
			_part(prop, quiver, Vector3(-0.20, 1.12, 0.16), cloth, Vector3(0.2, 0, 0.18))
		"staff":
			var staff_m := CylinderMesh.new()
			staff_m.top_radius = 0.020
			staff_m.bottom_radius = 0.026
			staff_m.height = 1.90
			_part(prop, staff_m, Vector3(0.31, 0.96, -0.12), wood)
			var knob := SphereMesh.new()
			knob.radius = 0.042
			knob.height = 0.084
			var jade := _mat(Color(0.55, 0.95, 0.78), Color(0.35, 0.95, 0.65), 1.2, 0.0, 0.3)
			_part(prop, knob, Vector3(0.31, 1.92, -0.12), jade)
			var collar := TorusMesh.new()
			collar.inner_radius = 0.022
			collar.outer_radius = 0.038
			_part(prop, collar, Vector3(0.31, 1.86, -0.12), _mat(accent_color), Vector3(PI * 0.5, 0, 0))
			var tassel := CylinderMesh.new()
			tassel.top_radius = 0.010
			tassel.bottom_radius = 0.004
			tassel.height = 0.18
			_part(prop, tassel, Vector3(0.345, 1.80, -0.11), _mat(accent_color))
		"satchel":
			var bag := BoxMesh.new()
			bag.size = Vector3(0.11, 0.24, 0.22)
			_part(prop, bag, Vector3(-0.25, 0.94, 0.02), cloth)
			var strap := BoxMesh.new()
			strap.size = Vector3(0.035, 0.66, 0.035)
			_part(prop, strap, Vector3(-0.19, 1.26, 0.02), cloth, Vector3(0, 0, 0.25))
			var leaf_m := _mat(Color(0.30, 0.46, 0.24))
			for i in 3:
				var sprig := CylinderMesh.new()
				sprig.top_radius = 0.008
				sprig.bottom_radius = 0.012
				sprig.height = 0.22
				_part(prop, sprig, Vector3(-0.25 + 0.03 * float(i - 1), 1.10, 0.02), leaf_m, Vector3(0.12 * float(i - 1), 0, 0.22 * float(i - 1)))
				var leaf := SphereMesh.new()
				leaf.radius = 0.032
				leaf.height = 0.075
				_part(prop, leaf, Vector3(-0.25 + 0.05 * float(i - 1), 1.22, 0.02), leaf_m)

# ---------------------------------------------------------------- tag, marker, collider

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

func _build_marker() -> void:
	marker = Label3D.new()
	marker.name = "QuestMarker"
	marker.text = ""
	marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	marker.font_size = 110
	marker.pixel_size = 0.0042
	marker.outline_size = 22
	marker.outline_modulate = Color(0.06, 0.04, 0.02, 0.98)
	marker.modulate = Color(1.0, 0.84, 0.32)
	marker.position = Vector3(0, 2.52, 0)
	marker.no_depth_test = true
	marker.visible = false
	add_child(marker)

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

# ---------------------------------------------------------------- quest markers

func _watch_state() -> void:
	var st := Game.state()
	if st == _state_ref:
		return
	if _state_ref != null and is_instance_valid(_state_ref):
		for sig in ["quest_started", "quest_updated", "quest_done", "loaded"]:
			if _state_ref.has_signal(sig) and _state_ref.is_connected(sig, _on_state_signal):
				_state_ref.disconnect(sig, _on_state_signal)
	_state_ref = st
	if st != null:
		for sig in ["quest_started", "quest_updated", "quest_done", "loaded"]:
			if st.has_signal(sig) and not st.is_connected(sig, _on_state_signal):
				st.connect(sig, _on_state_signal)

func _on_state_signal(_a: Variant = null, _b: Variant = null, _c: Variant = null) -> void:
	refresh_marker()

func _quests() -> Variant:
	var st := Game.state()
	if st == null:
		return null
	return st.get("quests")

func _quest_active(id: String) -> bool:
	var q: Variant = _quests()
	if q == null:
		return false
	var active: Variant = q.get("active")
	return active is Dictionary and (active as Dictionary).has(id)

func _quest_done(id: String) -> bool:
	var q: Variant = _quests()
	if q == null:
		return false
	var done: Variant = q.get("done")
	return done is Array and id in done

func _has_start_quest(list: Variant) -> bool:
	if not list is Array:
		return false
	for eff in list:
		if eff is Dictionary and eff.has("start_quest"):
			var qid := str(eff.start_quest)
			if not _quest_active(qid) and not _quest_done(qid):
				return true
	return false

## True when the dialogue would currently start at a node (or a visible choice path from it)
## that offers a quest not yet started.
func _has_offer() -> bool:
	if data.is_empty():
		return false
	var nodes_v: Variant = data.get("nodes")
	if not nodes_v is Dictionary:
		return false
	var nodes: Dictionary = nodes_v
	var runner := Dialogue.new()
	runner.state = Game.state()
	var start_id := ""
	var entries: Variant = data.get("start", [])
	if not entries is Array:
		return false
	for entry in entries:
		if not entry is Dictionary:
			continue
		var cond: Variant = entry.get("if", {})
		if cond == null or (cond is Dictionary and runner.check(cond)):
			start_id = str(entry.get("node", ""))
			break
	if start_id == "" or not nodes.has(start_id):
		return false
	var queue: Array[String] = [start_id]
	var seen := {}
	while not queue.is_empty():
		var nid: String = queue.pop_front()
		if seen.has(nid):
			continue
		seen[nid] = true
		if seen.size() > 64:
			break
		var node: Variant = nodes.get(nid, {})
		if not node is Dictionary:
			continue
		if _has_start_quest(node.get("do", [])):
			return true
		var choices: Variant = node.get("choices", [])
		if not choices is Array:
			continue
		for ch in choices:
			if not ch is Dictionary:
				continue
			if not runner.check(ch.get("if", {})):
				continue
			if _has_start_quest(ch.get("do", [])):
				return true
			var nx: Variant = ch.get("next", null)
			if nx is String and nodes.has(nx) and not seen.has(nx):
				queue.append(str(nx))
	return false

## True when an active quest's current step waits for this NPC to be talked to
## (a "talk_<npc>_..." read flag not set yet, or a "talk" step aimed at this npc).
func _wants_talk() -> bool:
	var q: Variant = _quests()
	if q == null:
		return false
	var active: Variant = q.get("active")
	if not active is Dictionary:
		return false
	var read_notes: Variant = q.get("read_notes")
	var notes: Array = read_notes if read_notes is Array else []
	var prefix := "talk_%s_" % npc_id
	for qid in (active as Dictionary).keys():
		var step: Dictionary = {}
		if q.has_method("current_step"):
			var s: Variant = q.call("current_step", str(qid))
			if s is Dictionary:
				step = s
		if step.is_empty():
			continue
		var typ := str(step.get("type", ""))
		var target := str(step.get("target", ""))
		if typ == "read" and (target.begins_with(prefix) or target == "talk_" + npc_id):
			if not target in notes:
				return true
		elif typ == "talk" and target == npc_id:
			return true
	return false

func wanted_marker() -> String:
	if _wants_talk():
		return "?"
	if _has_offer():
		return "!"
	return ""

func refresh_marker() -> void:
	if marker == null:
		return
	var kind := wanted_marker()
	if kind == _marker_kind:
		return
	_marker_kind = kind
	marker.text = kind
	marker.visible = kind != ""
	if kind == "?":
		marker.modulate = Color(0.74, 0.88, 1.0)
	else:
		marker.modulate = Color(1.0, 0.84, 0.32)

func marker_text() -> String:
	return marker.text if marker != null and marker.visible else ""

# ---------------------------------------------------------------- interaction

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
	_watch_state()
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
		_visual.position.y = sin(_bob_t * 1.7) * 0.010
	_animate_idle()
	if marker != null and marker.visible:
		marker.position.y = 2.52 + sin(_bob_t * 2.6) * 0.05
	_marker_t += delta
	if _marker_t >= MARKER_POLL:
		_marker_t = 0.0
		refresh_marker()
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
	if data.is_empty():
		return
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
