class_name BeastCompareActor
extends Node3D
## One display actor in the compare spot: either our own beast (procedural poses copied from
## enemy.gd's animate) or its Quaternius pack counterpart (PackBody clips). Both walk back
## and forth, eat and attack on the shared timeline from data/beast_pack.json.

const PARTS := ["torso", "head", "neck", "thigh_l", "thigh_r", "shin_l", "shin_r", "arm_l", "arm_r", "fore_l", "fore_r", "tail", "weak_point"]
const REPARENT_PAIRS := [["shin_l", "thigh_l"], ["shin_r", "thigh_r"], ["fore_l", "arm_l"], ["fore_r", "arm_r"], ["head", "torso"], ["arm_l", "torso"], ["arm_r", "torso"], ["tail", "torso"]]
const BASE_HEIGHT := {"humanoid": 1.8, "quadruped": 0.95, "crawler": 0.55, "hulk": 2.35}
const ATTACK_WINDUP := 0.75
const ATTACK_ACTIVE := 0.3
const LABEL_FONT_SIZE := 56
const LABEL_PIXEL_SIZE := 0.005
const LABEL_LIFT := 0.6

var kind := "ours"
var enemy_id := ""
var pack_name := ""
var def: Dictionary = {}
var label: Label3D
var pack_body: PackBody
var ours_model: Node3D
var parts: Dictionary = {}
var base_pos := Vector3.ZERO
var base_yaw := PI
var lane_dir := Vector3(0.0, 0.0, 1.0)
var walk_speed := 1.1
var walk_range := 2.2
var lane_offset := 0.0
var lane_sign := 1.0
var cycle_offset := 0.0
var action := "idle"
var action_t := 0.0
var last_action := ""
var idle_phase := 0.0
var walk_phase := 0.0
var _yaw := PI

func setup_ours(p_def: Dictionary, p_label: String) -> void:
	kind = "ours"
	def = p_def.duplicate(true)
	enemy_id = str(def.get("id", ""))
	var body: Dictionary = def.get("body", {}) if def.get("body") is Dictionary else {}
	var path := "res://assets/models/enemy_%s.glb" % str(body.get("build", "quadruped"))
	ours_model = Node3D.new()
	ours_model.name = "OursModel"
	add_child(ours_model)
	if ResourceLoader.exists(path):
		var scene := load(path) as PackedScene
		if scene != null:
			ours_model.add_child(scene.instantiate())
	var base_height := float(BASE_HEIGHT.get(str(body.get("build", "")), float(body.get("height", 1.0))))
	ours_model.scale = Vector3.ONE * float(body.get("height", 1.0)) / maxf(base_height, 0.001)
	for part_name in PARTS:
		var part := ours_model.find_child(part_name, true, false) as Node3D
		if part != null:
			parts[part_name] = part
	for pair in REPARENT_PAIRS:
		if parts.has(pair[0]) and parts.has(pair[1]):
			(parts[pair[0]] as Node3D).reparent(parts[pair[1]] as Node3D, true)
	if parts.has("neck") and parts.has("torso"):
		(parts["neck"] as Node3D).reparent(parts["torso"] as Node3D, true)
		if parts.has("head"):
			(parts["head"] as Node3D).reparent(parts["neck"] as Node3D, true)
	if parts.has("weak_point"):
		var weak_parent: Node3D = parts.get("neck") if parts.has("neck") else parts.get("torso")
		if weak_parent != null:
			(parts["weak_point"] as Node3D).reparent(weak_parent, true)
	for key in parts:
		(parts[key] as Node3D).set_meta("rest", (parts[key] as Node3D).transform)
	_dress_ours(body)
	_add_label(p_label, float(body.get("height", 1.0)) + LABEL_LIFT)

func setup_pack(p_pack_name: String, target_height: float, p_label: String) -> void:
	kind = "pack"
	pack_name = p_pack_name
	pack_body = PackBody.new()
	pack_body.name = "PackBody"
	add_child(pack_body)
	if not pack_body.build(pack_name, target_height):
		push_warning("BeastCompareActor: pack body %s failed" % pack_name)
	walk_speed = pack_body.walk_ground_speed() if pack_body.built else 1.5
	_add_label(p_label, target_height + LABEL_LIFT)

func _add_label(text: String, height: float) -> void:
	var compare_cfg: Variant = PackBody.config().get("compare", {})
	var font_size := LABEL_FONT_SIZE
	var pixel_size := LABEL_PIXEL_SIZE
	if compare_cfg is Dictionary:
		font_size = int((compare_cfg as Dictionary).get("label_font_size", LABEL_FONT_SIZE))
		pixel_size = float((compare_cfg as Dictionary).get("label_pixel_size", LABEL_PIXEL_SIZE))
	label = Label3D.new()
	label.name = "NameLabel"
	label.text = text
	label.font_size = font_size
	label.pixel_size = pixel_size
	label.outline_size = 12
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = Color(0.98, 0.95, 0.86)
	label.outline_modulate = Color(0.05, 0.05, 0.06, 0.9)
	label.position = Vector3(0.0, height, 0.0)
	label.visibility_range_end = 80.0
	add_child(label)

func _dress_ours(body: Dictionary) -> void:
	var accent := Color(str(body.get("accent", "#ffffff")))
	var body_color := Color(str(body.get("color", "#ffffff")))
	var build := str(body.get("build", ""))
	for node in ours_model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance == null or mesh_instance.mesh == null:
			continue
		mesh_instance.visibility_range_end = 70.0
		for index in mesh_instance.mesh.get_surface_count():
			var source := mesh_instance.mesh.surface_get_material(index) as StandardMaterial3D
			if source == null:
				continue
			var material_name := source.resource_name.to_lower()
			var source_color := source.albedo_color
			var family := _material_family(material_name, source.metallic, build)
			var emissive := "emit" in material_name or "glow" in material_name or "lens" in material_name or "eyes" in material_name
			var tint := source_color
			if emissive:
				tint = source_color.lerp(accent, 0.2) if "emit" in material_name else source_color
			else:
				tint = source_color.lerp(accent if "accent" in material_name else body_color, 0.35 if family in [0.0, 1.0, 2.0] else 0.06)
			var material_kind := Materials.kind_for(material_name)
			if material_kind == "spirit_glow" and tint.v < 0.45:
				material_kind = "stone"
			mesh_instance.set_surface_override_material(index, Materials.get_material(material_kind, tint, false, 1.0))

func _material_family(material_name: String, metallic: float, build: String) -> float:
	if "lens" in material_name or "eyes" in material_name:
		return 4
	if "bone" in material_name or "teeth" in material_name:
		return 5
	if "skin" in material_name or "sinew" in material_name or "hide" in material_name or "ribs" in material_name or build in ["quadruped", "crawler"]:
		return 2
	if metallic > 0.3 or "metal" in material_name or "plate" in material_name or "grille" in material_name or "buckle" in material_name:
		return 1
	if "leather" in material_name or "boot" in material_name or "glove" in material_name or "sole" in material_name or "strap" in material_name or "hair" in material_name:
		return 3
	return 0

## Called once per physics tick by BeastCompare with the actor's position on the timeline.
func step(p_action: String, p_time: float, delta: float) -> void:
	action = p_action
	action_t = p_time
	idle_phase += delta
	_advance_lane(delta)
	if kind == "pack":
		_step_pack()
	else:
		_animate_ours(delta)
	last_action = action

func _advance_lane(delta: float) -> void:
	if action == "walk":
		lane_offset += lane_sign * walk_speed * delta
		if lane_offset >= walk_range * 0.5:
			lane_offset = walk_range * 0.5
			lane_sign = -1.0
		elif lane_offset <= -walk_range * 0.5:
			lane_offset = -walk_range * 0.5
			lane_sign = 1.0
	var target_yaw := base_yaw
	if action == "walk":
		target_yaw = base_yaw if lane_sign > 0.0 else wrapf(base_yaw + PI, -PI, PI)
	_yaw = lerp_angle(_yaw, target_yaw, 1.0 - exp(-delta * 7.0))
	rotation.y = _yaw
	global_position = base_pos + lane_dir * lane_offset

func _step_pack() -> void:
	if pack_body == null or not pack_body.built:
		return
	match action:
		"walk":
			pack_body.play_role("walk", walk_speed)
		"eat":
			pack_body.play_role("eat")
		"attack_pack":
			if last_action != "attack_pack":
				pack_body.restart_role("attack", 1.2)
		_:
			pack_body.play_role("idle")

func _animate_ours(_delta: float) -> void:
	if ours_model == null:
		return
	for key in parts:
		var part: Node3D = parts[key]
		part.transform = part.get_meta("rest")
	var breath := sin(idle_phase * 1.7)
	var bob := 0.0
	match action:
		"walk":
			if last_action != "walk":
				walk_phase = 0.0
			walk_phase += walk_speed * 5.0 * _delta
			var s := sin(walk_phase)
			pose("torso", Vector3(-0.14 + breath * 0.01, s * 0.08, 0.0))
			pose("neck", Vector3(0.0, 0.0, 0.0))
			pose("head", Vector3(breath * 0.01, -s * 0.06, 0.0))
			pose("thigh_l", Vector3(s * 0.65, 0.0, 0.0))
			pose("thigh_r", Vector3(-s * 0.65, 0.0, 0.0))
			pose("shin_l", Vector3(-maxf(0.0, cos(walk_phase - 0.3)) * 0.8, 0.0, 0.0))
			pose("shin_r", Vector3(-maxf(0.0, -cos(walk_phase - 0.3)) * 0.8, 0.0, 0.0))
			pose("arm_l", Vector3(-s * 0.5, 0.0, 0.0))
			pose("arm_r", Vector3(s * 0.5, 0.0, 0.0))
			pose("fore_l", Vector3(0.15 + sin(walk_phase - 0.5) * 0.2, 0.0, 0.0))
			pose("fore_r", Vector3(0.15 - sin(walk_phase - 0.5) * 0.2, 0.0, 0.0))
			pose("tail", Vector3(0.0, sin(walk_phase - 0.7) * 0.2, 0.0))
			bob = -absf(s) * 0.035
		"eat":
			var chew := sin(action_t * 3.2)
			pose("torso", Vector3(0.12 + chew * 0.015, 0.0, 0.0))
			pose("neck", Vector3(0.25, 0.0, 0.0))
			pose("head", Vector3(0.5 + chew * 0.06, 0.0, 0.0))
			pose("fore_l", Vector3(0.25, 0.0, 0.0))
			pose("fore_r", Vector3(0.25, 0.0, 0.0))
			pose("tail", Vector3(0.0, sin(idle_phase * 1.3) * 0.12, 0.0))
			bob = -0.045
		"attack_ours":
			var charge := 0.0
			var swing := 0.0
			if action_t < ATTACK_WINDUP:
				charge = clampf(action_t / ATTACK_WINDUP, 0.0, 1.0)
			elif action_t < ATTACK_WINDUP + ATTACK_ACTIVE:
				swing = 1.0 - clampf((action_t - ATTACK_WINDUP) / ATTACK_ACTIVE, 0.0, 1.0)
			pose("torso", Vector3(charge * 0.25 - swing * 0.45, 0.0, 0.0))
			pose("neck", Vector3(charge * 0.08, 0.0, 0.0))
			pose("head", Vector3(-charge * 0.25 - swing * 0.25, 0.0, 0.0))
			pose("arm_l", Vector3(charge * 1.5 - swing * 1.1, 0.0, -charge * 0.3))
			pose("arm_r", Vector3(charge * 2.0 - swing * 1.4, 0.0, charge * 0.35))
			pose("fore_l", Vector3(0.15 + charge * 0.6, 0.0, 0.0))
			pose("fore_r", Vector3(0.15 + charge * 0.8, 0.0, 0.0))
			pose("thigh_l", Vector3(-charge * 0.15, 0.0, 0.0))
			pose("thigh_r", Vector3(-charge * 0.15, 0.0, 0.0))
			bob = -charge * 0.09
		_:
			pose("torso", Vector3(breath * 0.012, 0.0, 0.0))
			pose("neck", Vector3(breath * 0.008, 0.0, 0.0))
			pose("head", Vector3(breath * 0.015 + sin(idle_phase * 0.6) * 0.04, sin(idle_phase * 0.7) * 0.12, 0.0))
			pose("tail", Vector3(0.0, sin(idle_phase * 0.9) * 0.15, 0.0))
			pose("fore_l", Vector3(0.15, 0.0, 0.0))
			pose("fore_r", Vector3(0.15, 0.0, 0.0))
			bob = breath * 0.006
	ours_model.position.y = bob

func pose(key: String, rotation_offset: Vector3) -> void:
	if not parts.has(key):
		return
	var part: Node3D = parts[key]
	var rest: Transform3D = part.get_meta("rest")
	part.transform = Transform3D(rest.basis * Basis.from_euler(rotation_offset), rest.origin)
