class_name RelayMast
extends StaticBody3D
## A dead depot signal relay: a thin pole with a box and a dark lamp. Rewiring it lights
## the lamp cyan and makes it the respawn point (Encounters handles the interaction).

const LIT_COLOR := Color(0.25, 0.95, 1.0)
const DARK_COLOR := Color(0.09, 0.12, 0.13)
const PROMPT_REWIRE := "[E]  Rewire relay"
const PROMPT_CURRENT := "[E]  Make this your respawn relay"

var relay_id := ""
var display_name := ""
var xp_bonus := 25
var lit := false
var current := false
var lamp_mat: StandardMaterial3D
var light: OmniLight3D
var _built := false

func _ready() -> void:
	add_to_group("interactable")
	add_to_group("relay_mast")
	if not _built:
		_build()

func _build() -> void:
	_built = true
	name = "Relay_%s" % relay_id
	collision_layer = 1
	collision_mask = 1
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(0.33, 0.32, 0.30)
	steel.metallic = 0.7
	steel.roughness = 0.55
	var box_mat := StandardMaterial3D.new()
	box_mat.albedo_color = Color(0.22, 0.24, 0.23)
	box_mat.metallic = 0.45
	box_mat.roughness = 0.75
	var base := MeshInstance3D.new()
	var base_mesh := BoxMesh.new()
	base_mesh.size = Vector3(0.55, 0.16, 0.55)
	base.mesh = base_mesh
	base.material_override = steel
	base.position = Vector3(0, 0.08, 0)
	add_child(base)
	var pole := MeshInstance3D.new()
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.045
	pole_mesh.bottom_radius = 0.065
	pole_mesh.height = 2.6
	pole_mesh.radial_segments = 10
	pole_mesh.rings = 1
	pole.mesh = pole_mesh
	pole.material_override = steel
	pole.position = Vector3(0, 1.38, 0)
	add_child(pole)
	var box := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = Vector3(0.4, 0.32, 0.26)
	box.mesh = box_mesh
	box.material_override = box_mat
	box.position = Vector3(0.16, 1.45, 0)
	add_child(box)
	for rung in 3:
		var step := MeshInstance3D.new()
		var step_mesh := BoxMesh.new()
		step_mesh.size = Vector3(0.3, 0.03, 0.03)
		step.mesh = step_mesh
		step.material_override = steel
		step.position = Vector3(0, 0.6 + rung * 0.45, 0.06)
		step.rotation.y = rung * 0.7
		add_child(step)
	lamp_mat = StandardMaterial3D.new()
	lamp_mat.albedo_color = DARK_COLOR
	lamp_mat.emission_enabled = true
	lamp_mat.emission = DARK_COLOR
	lamp_mat.emission_energy_multiplier = 0.1
	lamp_mat.roughness = 0.3
	var lamp := MeshInstance3D.new()
	lamp.name = "Lamp"
	var lamp_mesh := SphereMesh.new()
	lamp_mesh.radius = 0.09
	lamp_mesh.height = 0.18
	lamp_mesh.radial_segments = 12
	lamp_mesh.rings = 6
	lamp.mesh = lamp_mesh
	lamp.material_override = lamp_mat
	lamp.position = Vector3(0, 2.76, 0)
	add_child(lamp)
	light = OmniLight3D.new()
	light.name = "LampLight"
	light.position = Vector3(0, 2.76, 0)
	light.omni_range = 6.0
	light.light_energy = 0.0
	light.light_color = LIT_COLOR
	add_child(light)
	var collider := CollisionShape3D.new()
	collider.name = "CollisionShape3D"
	var shape := BoxShape3D.new()
	shape.size = Vector3(0.4, 2.6, 0.4)
	collider.shape = shape
	collider.position = Vector3(0, 1.3, 0)
	add_child(collider)
	_refresh_lamp()

## `is_current` = the relay you wake at (bright cyan); rewired but not current stays dim.
func set_lit(on: bool, is_current := false) -> void:
	lit = on
	current = on and is_current
	_refresh_lamp()

func is_interactable() -> bool:
	return true

func prompt() -> String:
	if current:
		return ""
	if lit:
		return PROMPT_CURRENT
	return PROMPT_REWIRE

func _refresh_lamp() -> void:
	if lamp_mat == null:
		return
	if not lit:
		lamp_mat.albedo_color = DARK_COLOR
		lamp_mat.emission = DARK_COLOR
		lamp_mat.emission_energy_multiplier = 0.1
		light.light_energy = 0.0
		light.light_color = LIT_COLOR
	elif current:
		lamp_mat.albedo_color = LIT_COLOR
		lamp_mat.emission = LIT_COLOR
		lamp_mat.emission_energy_multiplier = 3.2
		light.light_energy = 2.0
		light.light_color = LIT_COLOR
	else:
		lamp_mat.albedo_color = LIT_COLOR
		lamp_mat.emission = LIT_COLOR
		lamp_mat.emission_energy_multiplier = 1.0
		light.light_energy = 0.55
		light.light_color = LIT_COLOR
