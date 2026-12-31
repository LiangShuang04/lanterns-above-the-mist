class_name RelayMast
extends StaticBody3D
## A dormant spirit beacon: a carved stone-and-wood beacon pillar (Sculta model, with a
## box-built fallback) holding a stone bowl with a dim pearl. Awakening it lights the
## pearl jade and makes it the respawn beacon (Encounters handles the interaction).

const LIT_COLOR := Color(0.55, 1.0, 0.78)
const DARK_COLOR := Color(0.10, 0.11, 0.10)
const PROMPT_AWAKEN := "[E]  Awaken spirit beacon"
const PROMPT_CURRENT := "[E]  Make this your spirit beacon"
const MODEL_PATH := "res://assets/items/own/beacon_mast.glb"

static var _model_scene: PackedScene
static var _model_checked := false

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
	add_to_group("spirit_beacon")
	if not _built:
		_build()

func _build() -> void:
	_built = true
	name = "Beacon_%s" % relay_id
	collision_layer = 1
	collision_mask = 1
	if not _build_model():
		_build_box_fallback()
	lamp_mat = StandardMaterial3D.new()
	lamp_mat.albedo_color = DARK_COLOR
	lamp_mat.emission_enabled = true
	lamp_mat.emission = DARK_COLOR
	lamp_mat.emission_energy_multiplier = 0.1
	lamp_mat.roughness = 0.25
	var lamp := MeshInstance3D.new()
	lamp.name = "Lamp"
	var lamp_mesh := SphereMesh.new()
	lamp_mesh.radius = 0.14
	lamp_mesh.height = 0.28
	lamp_mesh.radial_segments = 12
	lamp_mesh.rings = 6
	lamp.mesh = lamp_mesh
	lamp.material_override = lamp_mat
	lamp.position = Vector3(0, 2.46, 0)
	add_child(lamp)
	light = OmniLight3D.new()
	light.name = "LampLight"
	light.position = Vector3(0, 2.46, 0)
	light.omni_range = 6.5
	light.light_energy = 0.0
	light.light_color = LIT_COLOR
	add_child(light)
	var collider := CollisionShape3D.new()
	collider.name = "CollisionShape3D"
	var shape := BoxShape3D.new()
	shape.size = Vector3(0.5, 2.6, 0.5)
	collider.shape = shape
	collider.position = Vector3(0, 1.3, 0)
	add_child(collider)
	_refresh_lamp()

## One shared model scene for every mast (the imported mesh is shared by all instances).
static func shared_model() -> PackedScene:
	if not _model_checked:
		_model_checked = true
		if ResourceLoader.exists(MODEL_PATH):
			_model_scene = load(MODEL_PATH) as PackedScene
	return _model_scene

## Builds the carved beacon mesh under the mast; false when the model is missing so
## _build() falls back to the old box pillar.
func _build_model() -> bool:
	var scene := shared_model()
	if scene == null:
		return false
	var instance := scene.instantiate() as Node3D
	if instance == null:
		return false
	instance.name = "MastModel"
	Materials.dress(instance)
	add_child(instance)
	return true

## The original box-built pillar (base, step, post, bands, dish, roof), kept as fallback.
func _build_box_fallback() -> void:
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.44, 0.42, 0.38)
	stone.roughness = 0.95
	var dark_stone := StandardMaterial3D.new()
	dark_stone.albedo_color = Color(0.33, 0.32, 0.30)
	dark_stone.roughness = 0.92
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.33, 0.23, 0.14)
	wood.roughness = 0.9
	var base := MeshInstance3D.new()
	var base_mesh := BoxMesh.new()
	base_mesh.size = Vector3(0.86, 0.18, 0.86)
	base.mesh = base_mesh
	base.material_override = stone
	base.position = Vector3(0, 0.09, 0)
	add_child(base)
	var step := MeshInstance3D.new()
	var step_mesh := BoxMesh.new()
	step_mesh.size = Vector3(0.58, 0.14, 0.58)
	step.mesh = step_mesh
	step.material_override = dark_stone
	step.position = Vector3(0, 0.25, 0)
	add_child(step)
	var post := MeshInstance3D.new()
	var post_mesh := CylinderMesh.new()
	post_mesh.top_radius = 0.065
	post_mesh.bottom_radius = 0.095
	post_mesh.height = 1.9
	post_mesh.radial_segments = 10
	post_mesh.rings = 1
	post.mesh = post_mesh
	post.material_override = wood
	post.position = Vector3(0, 1.25, 0)
	add_child(post)
	for band_i in 2:
		var band := MeshInstance3D.new()
		var band_mesh := BoxMesh.new()
		band_mesh.size = Vector3(0.28, 0.05, 0.28)
		band.mesh = band_mesh
		band.material_override = dark_stone
		band.position = Vector3(0, 0.75 + band_i * 0.5, 0)
		band.rotation.y = band_i * 0.6
		add_child(band)
	var dish := MeshInstance3D.new()
	var dish_mesh := CylinderMesh.new()
	dish_mesh.top_radius = 0.26
	dish_mesh.bottom_radius = 0.12
	dish_mesh.height = 0.16
	dish_mesh.radial_segments = 12
	dish_mesh.rings = 1
	dish.mesh = dish_mesh
	dish.material_override = stone
	dish.position = Vector3(0, 2.28, 0)
	add_child(dish)
	var roof := MeshInstance3D.new()
	var roof_mesh := BoxMesh.new()
	roof_mesh.size = Vector3(0.54, 0.09, 0.54)
	roof.mesh = roof_mesh
	roof.material_override = dark_stone
	roof.position = Vector3(0, 2.68, 0)
	add_child(roof)

## `is_current` = the beacon you woke at (bright jade); awakened but not current stays dim.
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
	return PROMPT_AWAKEN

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
