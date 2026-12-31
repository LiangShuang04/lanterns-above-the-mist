class_name SalvageCache
extends StaticBody3D
## A sealed spirit chest guarded by a waystation: its front seal glows crimson while any
## guardian lives, jade once the site is clear. Interactable (handled by Encounters) once
## unsealed; opening it tilts the lid, dims the seal, and spills its rolled loot as Pickups.
## Built from the CC0 iron-bound wooden chest model (Chest_Wood.gltf, shared mesh and
## materials across every cache) plus a glowing seal pearl so it reads as cultivation,
## not machinery. Stacked-box build stays as the fallback when the model cannot load.

const LOCKED_COLOR := Color(1.0, 0.32, 0.20)
const OPEN_COLOR := Color(0.55, 1.0, 0.78)
const OPEN_LID_DEG := -105.0
const PROMPT_LOCKED := "Sealed chest is bound — defeat its guardians"
const PROMPT_OPEN := "[E]  Open sealed chest"

const CHEST_MODEL_PATH := "res://assets/items/models/quaternius/Chest_Wood.gltf"
const CHEST_MODEL_SCALE := 0.8
const CHEST_MODEL_Y := 0.018
const MODEL_HINGE_POS := Vector3(0.0, 0.361, -0.251)
const MODEL_SEAL_POS := Vector3(0.0, 0.34, 0.29)
const MODEL_LIGHT_POS := Vector3(0.0, 0.71, 0.42)
const BOX_HINGE_POS := Vector3(0.0, 0.64, 0.29)
const BOX_SEAL_POS := Vector3(0.0, 0.56, 0.285)
const BOX_LIGHT_POS := Vector3(0.0, 0.88, 0.46)
const LID_BONE := &"Chest_Top"
const SEAL_RADIUS := 0.035
const SEAL_LOCKED_GLOW := 0.8
const SEAL_OPEN_GLOW := 1.1
const SEAL_DIM_GLOW := 0.3
const IRON_TINT := Color(0.35, 0.35, 0.36)
const IRON_ROUGHNESS := 0.85
const WOOD_TINT := Color(0.78, 0.80, 0.84)

signal opened(cache: SalvageCache)

static var _chest_scene: PackedScene
static var _chest_scene_checked := false
static var _wood_mat: StandardMaterial3D
static var _iron_mat: StandardMaterial3D

var cache_id := ""
var tier := 1
var rolls := 3
var unlocked := false
var is_open := false
var lamp_mat: StandardMaterial3D
var light: OmniLight3D
var lid_pivot: Node3D
var _built := false
var _pulse: Tween
var _lid_skeleton: Skeleton3D
var _lid_bone := -1

func _ready() -> void:
	add_to_group("interactable")
	add_to_group("salvage_cache")
	add_to_group("sealed_chest")
	if not _built:
		_build()

func _build() -> void:
	_built = true
	name = "Chest_%s" % cache_id
	collision_layer = 1
	collision_mask = 1
	if _build_model():
		lid_pivot = _make_lid_pivot(MODEL_HINGE_POS)
		_build_lamp(MODEL_SEAL_POS, MODEL_LIGHT_POS)
		_build_collider()
	else:
		_build_boxes()
	_apply_lamp(LOCKED_COLOR, SEAL_LOCKED_GLOW, 0.75)

static func _load_chest_scene() -> PackedScene:
	if _chest_scene_checked:
		return _chest_scene
	_chest_scene_checked = true
	if ResourceLoader.exists(CHEST_MODEL_PATH):
		_chest_scene = load(CHEST_MODEL_PATH) as PackedScene
	return _chest_scene

## Instantiates the shared wooden chest scene, scaled to the old cache's footprint. Its
## mesh and materials come from the one cached PackedScene, so all caches share them.
func _build_model() -> bool:
	var scene := _load_chest_scene()
	if scene == null:
		return false
	var source := scene.instantiate() as Node3D
	if source == null:
		return false
	var meshes := source.find_children("*", "MeshInstance3D", true, false)
	if meshes.is_empty():
		source.free()
		return false
	source.name = "ChestModel"
	source.scale = Vector3.ONE * CHEST_MODEL_SCALE
	source.position = Vector3(0.0, CHEST_MODEL_Y, 0.0)
	for node in meshes:
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			mi.set_surface_override_material(i, _forged_material(src, _is_metal_surface(src, i)))
	var skeletons := source.find_children("*", "Skeleton3D", true, false)
	if not skeletons.is_empty():
		_lid_skeleton = skeletons[0] as Skeleton3D
		if _lid_skeleton:
			_lid_bone = _lid_skeleton.find_bone(LID_BONE)
	add_child(source)
	return true

static func _is_metal_surface(src: Material, index: int) -> bool:
	if src is StandardMaterial3D and (src as StandardMaterial3D).resource_name != "":
		return (src as StandardMaterial3D).resource_name.to_lower().contains("metal")
	return index == 1

## One shared wood copy and one shared dark forged iron copy for every cache, made from
## the model's imported materials so the normal/PBR maps stay. Iron is darkened to about
## 0.35x with a matte forge finish; wood is slightly darker and pushed off orange.
static func _forged_material(src: Material, metal: bool) -> StandardMaterial3D:
	if metal:
		if _iron_mat == null:
			_iron_mat = _material_copy(src, "SalvageChestForgedIron")
			_iron_mat.albedo_color = IRON_TINT
			_iron_mat.metallic = 0.85
			_iron_mat.roughness = IRON_ROUGHNESS
			_iron_mat.roughness_texture = null
		return _iron_mat
	if _wood_mat == null:
		_wood_mat = _material_copy(src, "SalvageChestWood")
		_wood_mat.albedo_color = WOOD_TINT
	return _wood_mat

static func _material_copy(src: Material, mat_name: String) -> StandardMaterial3D:
	var m: StandardMaterial3D
	if src is StandardMaterial3D:
		m = (src as StandardMaterial3D).duplicate() as StandardMaterial3D
	else:
		m = StandardMaterial3D.new()
	m.resource_name = mat_name
	# Marked so ModelDresser._is_protected leaves these kit-textured copies untouched.
	m.set_meta("salvage_chest_kit_texture", true)
	return m

## Fallback: the old stacked-box chest (stone base, wood body, two bands, dark lid).
func _build_boxes() -> void:
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.36, 0.24, 0.14)
	wood.roughness = 0.88
	var dark_wood := StandardMaterial3D.new()
	dark_wood.albedo_color = Color(0.23, 0.15, 0.09)
	dark_wood.roughness = 0.92
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.42, 0.40, 0.36)
	stone.roughness = 0.95
	var base := MeshInstance3D.new()
	var base_mesh := BoxMesh.new()
	base_mesh.size = Vector3(1.02, 0.10, 0.72)
	base.mesh = base_mesh
	base.material_override = stone
	base.position = Vector3(0, 0.05, 0)
	add_child(base)
	var body := MeshInstance3D.new()
	var body_mesh := BoxMesh.new()
	body_mesh.size = Vector3(0.88, 0.54, 0.58)
	body.mesh = body_mesh
	body.material_override = wood
	body.position = Vector3(0, 0.37, 0)
	add_child(body)
	for x in [-0.36, 0.36]:
		var band := MeshInstance3D.new()
		var band_mesh := BoxMesh.new()
		band_mesh.size = Vector3(0.07, 0.56, 0.62)
		band.mesh = band_mesh
		band.material_override = stone
		band.position = Vector3(x, 0.37, 0)
		add_child(band)
	lid_pivot = _make_lid_pivot(BOX_HINGE_POS)
	var lid := MeshInstance3D.new()
	var lid_mesh := BoxMesh.new()
	lid_mesh.size = Vector3(0.92, 0.10, 0.62)
	lid.mesh = lid_mesh
	lid.material_override = dark_wood
	lid.position = Vector3(0, 0.05, -0.29)
	lid_pivot.add_child(lid)
	_build_lamp(BOX_SEAL_POS, BOX_LIGHT_POS)
	_build_collider()

func _make_lid_pivot(pos: Vector3) -> Node3D:
	var pivot := Node3D.new()
	pivot.name = "LidPivot"
	pivot.position = pos
	add_child(pivot)
	return pivot

func _build_lamp(seal_pos: Vector3, light_pos: Vector3) -> void:
	lamp_mat = StandardMaterial3D.new()
	lamp_mat.albedo_color = LOCKED_COLOR
	lamp_mat.emission_enabled = true
	lamp_mat.emission = LOCKED_COLOR
	lamp_mat.emission_energy_multiplier = SEAL_LOCKED_GLOW
	lamp_mat.roughness = 0.35
	var seal := MeshInstance3D.new()
	seal.name = "Lamp"
	var seal_mesh := SphereMesh.new()
	seal_mesh.radius = SEAL_RADIUS
	seal_mesh.height = SEAL_RADIUS * 2.0
	seal_mesh.radial_segments = 24
	seal_mesh.rings = 12
	seal.mesh = seal_mesh
	seal.material_override = lamp_mat
	seal.position = seal_pos
	add_child(seal)
	light = OmniLight3D.new()
	light.name = "LampLight"
	light.position = light_pos
	light.omni_range = 4.5
	light.light_energy = 0.75
	light.light_color = LOCKED_COLOR
	add_child(light)

func _build_collider() -> void:
	var collider := CollisionShape3D.new()
	collider.name = "CollisionShape3D"
	var shape := BoxShape3D.new()
	shape.size = Vector3(0.9, 0.6, 0.6)
	collider.shape = shape
	collider.position = Vector3(0, 0.3, 0)
	add_child(collider)

func _set_lid_open() -> void:
	if lid_pivot:
		lid_pivot.rotation.x = deg_to_rad(OPEN_LID_DEG)
	if _lid_skeleton and _lid_bone >= 0:
		_lid_skeleton.set_bone_pose_rotation(_lid_bone, Quaternion(Vector3.RIGHT, deg_to_rad(OPEN_LID_DEG)))

func _apply_lamp(color: Color, glow: float, energy: float) -> void:
	if lamp_mat:
		lamp_mat.albedo_color = color
		lamp_mat.emission = color
		lamp_mat.emission_energy_multiplier = glow
	if light:
		light.light_color = color
		light.light_energy = energy

## Called when every guardian is dead. `pulse` plays a short bright flash of the seal.
func unlock(pulse := true) -> void:
	if unlocked:
		return
	unlocked = true
	_apply_lamp(OPEN_COLOR, SEAL_OPEN_GLOW, 1.0)
	if pulse and is_inside_tree():
		if _pulse and _pulse.is_valid():
			_pulse.kill()
		_pulse = create_tween()
		_pulse.tween_property(light, "light_energy", 3.2, 0.15)
		_pulse.tween_property(light, "light_energy", 1.0, 0.55)

func is_interactable() -> bool:
	return unlocked and not is_open

func prompt() -> String:
	if is_open:
		return ""
	if not unlocked:
		return PROMPT_LOCKED
	return PROMPT_OPEN

## True when the chest was opened and its loot spilled. A chest restored from a save starts
## open and empty without rolling again.
func mark_open_empty() -> void:
	unlocked = true
	is_open = true
	_apply_lamp(OPEN_COLOR, SEAL_DIM_GLOW, 0.35)
	_set_lid_open()

## Opens the chest: spill its tier loot as Pickups around it and play the pickup sound.
func open(world: Node3D = null, terrain: Terrain3D = null) -> bool:
	if is_open or not unlocked:
		return false
	if world == null:
		world = get_parent().get_parent() if get_parent() and get_parent().get_parent() else null
	if terrain == null and world:
		terrain = world.get_node_or_null("Terrain") as Terrain3D
	is_open = true
	_apply_lamp(OPEN_COLOR, SEAL_DIM_GLOW, 0.35)
	_set_lid_open()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(cache_id + ":loot")
	var loot := LootTiers.roll(tier, rolls, rng)
	if world and not loot.is_empty():
		var at := global_position
		for i in loot.size():
			var entry: Dictionary = loot[i]
			var pickup := Pickup.create(str(entry.id), int(entry.count))
			world.add_child(pickup)
			var angle := TAU * float(i) / float(loot.size()) + rng.randf() * 0.5
			var spot := at + Vector3(cos(angle) * 0.85, 0, sin(angle) * 0.85)
			if terrain and terrain.data:
				spot.y = terrain.data.get_height(spot)
			pickup.global_position = spot
			pickup.rotation.y = rng.randf() * TAU
	Game.sfx("pickup", global_position)
	opened.emit(self)
	return true
