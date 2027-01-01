class_name SalvageCache
extends StaticBody3D
## A sealed spirit chest guarded by a waystation: its front seal glows crimson while any
## guardian lives, jade once the site is clear. Interactable (handled by Encounters) once
## unsealed; opening it tilts the lid, dims the seal, and spills its rolled loot as Pickups.
## Built from the CC0 iron-bound wooden chest model (Chest_Wood.gltf, shared mesh and
## materials across every cache) plus a glowing seal pearl so it reads as cultivation,
## not machinery. Stacked-box build stays as the fallback when the model cannot load.

const LOCKED_COLOR := Color(1.0, 0.26, 0.15)
const OPEN_COLOR := Color(0.30, 1.0, 0.66)
const OPEN_LID_DEG := -105.0
const LID_OVERSHOOT_DEG := -112.0
const LID_OPEN_TIME := 0.44
const LID_SETTLE_TIME := 0.16
const SEAL_FADE_TIME := 0.28
const SEAL_DIM_TIME := 0.32
const PROMPT_LOCKED := "Sealed chest is bound — defeat its guardians"
const PROMPT_OPEN := "[E]  Open sealed chest"

const CHEST_MODEL_PATH := "res://assets/items/models/quaternius/Chest_Wood.gltf"
const CHEST_MODEL_SCALE := 0.8
const CHEST_MODEL_Y := 0.018
const MODEL_HINGE_POS := Vector3(0.0, 0.361, -0.251)
const MODEL_SEAL_POS := Vector3(0.0, 0.34, 0.29)
const MODEL_LIGHT_POS := Vector3(0.0, 0.56, 0.52)
const BOX_HINGE_POS := Vector3(0.0, 0.64, 0.29)
const BOX_SEAL_POS := Vector3(0.0, 0.56, 0.285)
const BOX_LIGHT_POS := Vector3(0.0, 0.78, 0.52)
const LID_BONE := &"Chest_Top"
const SEAL_RADIUS := 0.035
const SEAL_RING_INNER := 0.029
const SEAL_RING_OUTER := 0.052
## The seal pearl is lit by its own lamp light as well as the sun, so its body is a dark
## copy of the seal colour and only the emission carries the full hue: otherwise the lit
## sphere clips to a white disc. Emission stays low and keeps the exact crimson/jade colour.
const SEAL_BODY_DARKEN := 0.28
const SEAL_LOCKED_GLOW := 0.09
const SEAL_OPEN_GLOW := 0.13
const SEAL_DIM_GLOW := 0.04
const SEAL_LOCKED_ENERGY := 0.28
const SEAL_OPEN_ENERGY := 0.4
const SEAL_DIM_ENERGY := 0.14
const LIGHT_RANGE := 2.4
const IRON_TINT := Color(0.35, 0.35, 0.36)
const IRON_ROUGHNESS := 0.85
const WOOD_TINT := Color(0.78, 0.80, 0.84)
## Own bronze for the seal ring: rusty_metal_02 (not the library's metal_plate scan, which
## is diamond tread plate and reads as wicker on small props); low normal strength.
const BRONZE_TEX := "res://assets/polyhaven/textures/rusty_metal_02/rusty_metal_02_%s_1k.jpg"
const BRONZE_TINT := Color(0.92, 0.74, 0.46)

signal opened(cache: SalvageCache)

static var _chest_scene: PackedScene
static var _chest_scene_checked := false
static var _wood_mat: StandardMaterial3D
static var _iron_mat: StandardMaterial3D
static var _bronze_mat: StandardMaterial3D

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
var _lid_tween: Tween
var _seal_tween: Tween
var _lid_skeleton: Skeleton3D
var _lid_bone := -1
var _lid_deg := 0.0
var _pending_loot: Array[Node3D] = []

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
	_apply_lamp(LOCKED_COLOR, SEAL_LOCKED_GLOW, SEAL_LOCKED_ENERGY)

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

## The seal ring's bronze: its own rusty_metal_02 copy (warm bronze tint, fine detail, low
## normal strength) shared by every cache; deliberately not Materials' bronze/iron (their
## metal_plate scan is diamond tread plate).
static func _seal_bronze() -> StandardMaterial3D:
	if _bronze_mat != null:
		return _bronze_mat
	var m := StandardMaterial3D.new()
	m.resource_name = "SalvageSealBronze"
	m.albedo_color = BRONZE_TINT
	m.metallic = 0.85
	m.roughness = 0.48
	m.uv1_triplanar = true
	m.uv1_scale = Vector3(3.0, 3.0, 3.0)
	var diff := BRONZE_TEX % "diff"
	if ResourceLoader.exists(diff):
		m.albedo_texture = load(diff)
		m.albedo_color = BRONZE_TINT
	var nor := BRONZE_TEX % "nor_gl"
	if ResourceLoader.exists(nor):
		m.normal_enabled = true
		m.normal_texture = load(nor)
		m.normal_scale = 0.35
	_bronze_mat = m
	return m

func _seal_body(color: Color) -> Color:
	return Color(color.r * SEAL_BODY_DARKEN, color.g * SEAL_BODY_DARKEN, color.b * SEAL_BODY_DARKEN, 1.0)

func _build_lamp(seal_pos: Vector3, light_pos: Vector3) -> void:
	lamp_mat = StandardMaterial3D.new()
	lamp_mat.albedo_color = _seal_body(LOCKED_COLOR)
	lamp_mat.emission_enabled = true
	lamp_mat.emission = LOCKED_COLOR
	lamp_mat.emission_energy_multiplier = SEAL_LOCKED_GLOW
	lamp_mat.metallic = 0.0
	lamp_mat.roughness = 0.85
	# no specular highlight: the nearby lamp light and sun would turn the small pearl white
	lamp_mat.metallic_specular = 0.0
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
	var ring := MeshInstance3D.new()
	ring.name = "SealRing"
	var torus := TorusMesh.new()
	torus.inner_radius = SEAL_RING_INNER
	torus.outer_radius = SEAL_RING_OUTER
	torus.rings = 24
	torus.ring_segments = 12
	ring.mesh = torus
	ring.material_override = _seal_bronze()
	ring.position = seal_pos + Vector3(0.0, 0.0, 0.004)
	ring.rotation.x = PI * 0.5
	add_child(ring)
	light = OmniLight3D.new()
	light.name = "LampLight"
	light.position = light_pos
	light.omni_range = LIGHT_RANGE
	light.light_energy = SEAL_LOCKED_ENERGY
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

func _set_lid_angle(deg: float) -> void:
	_lid_deg = deg
	if lid_pivot:
		lid_pivot.rotation.x = deg_to_rad(deg)
	if _lid_skeleton and _lid_bone >= 0:
		_lid_skeleton.set_bone_pose_rotation(_lid_bone, Quaternion(Vector3.RIGHT, deg_to_rad(deg)))

func _kill_tweens() -> void:
	if _lid_tween and _lid_tween.is_valid():
		_lid_tween.kill()
	_lid_tween = null
	if _seal_tween and _seal_tween.is_valid():
		_seal_tween.kill()
	_seal_tween = null

## Instant open pose (restoring a saved open chest, or fallback when the tween cannot run).
func _set_lid_open() -> void:
	if _lid_tween and _lid_tween.is_valid():
		_lid_tween.kill()
	_lid_tween = null
	_set_lid_angle(OPEN_LID_DEG)

func _apply_lamp(color: Color, glow: float, energy: float) -> void:
	if lamp_mat:
		lamp_mat.albedo_color = _seal_body(color)
		lamp_mat.emission = color
		lamp_mat.emission_energy_multiplier = glow
	if light:
		light.light_color = color
		light.light_energy = energy

## Tween step helper: blends the seal from one state to another by t (0..1).
func _set_seal_phase(t: float, color_from: Color, color_to: Color, glow_from: float, glow_to: float, energy_from: float, energy_to: float) -> void:
	_apply_lamp(color_from.lerp(color_to, t), lerpf(glow_from, glow_to, t), lerpf(energy_from, energy_to, t))

## The seal breaks red -> jade over ~0.28 s, then dims to the open glow by ~0.6 s.
func _animate_seal_open() -> void:
	if _seal_tween and _seal_tween.is_valid():
		_seal_tween.kill()
	_apply_lamp(LOCKED_COLOR, SEAL_LOCKED_GLOW, SEAL_LOCKED_ENERGY)
	if not is_inside_tree():
		_apply_lamp(OPEN_COLOR, SEAL_DIM_GLOW, SEAL_DIM_ENERGY)
		return
	_seal_tween = create_tween()
	_seal_tween.tween_method(
		_set_seal_phase.bind(LOCKED_COLOR, OPEN_COLOR, SEAL_LOCKED_GLOW, SEAL_OPEN_GLOW, SEAL_LOCKED_ENERGY, SEAL_OPEN_ENERGY),
		0.0, 1.0, SEAL_FADE_TIME).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_seal_tween.tween_method(
		_set_seal_phase.bind(OPEN_COLOR, OPEN_COLOR, SEAL_OPEN_GLOW, SEAL_DIM_GLOW, SEAL_OPEN_ENERGY, SEAL_DIM_ENERGY),
		0.0, 1.0, SEAL_DIM_TIME).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

## Eases the lid open over LID_OPEN_TIME with a small overshoot that settles over
## LID_SETTLE_TIME (total ~0.6 s), then reveals the loot.
func _animate_lid_open() -> void:
	if _lid_tween and _lid_tween.is_valid():
		_lid_tween.kill()
	if not is_inside_tree():
		_set_lid_angle(OPEN_LID_DEG)
		_on_lid_opened()
		return
	_lid_tween = create_tween()
	_lid_tween.tween_method(_set_lid_angle, _lid_deg, LID_OVERSHOOT_DEG, LID_OPEN_TIME).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_lid_tween.tween_method(_set_lid_angle, LID_OVERSHOOT_DEG, OPEN_LID_DEG, LID_SETTLE_TIME).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_lid_tween.tween_callback(_on_lid_opened)

func _on_lid_opened() -> void:
	for pickup in _pending_loot:
		if not is_instance_valid(pickup):
			continue
		pickup.visible = true
		if is_inside_tree():
			var tw := pickup.create_tween()
			tw.tween_property(pickup, "scale", Vector3.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		else:
			pickup.scale = Vector3.ONE
	_pending_loot.clear()

## Called when every guardian is dead. `pulse` plays a short bright flash of the seal.
func unlock(pulse := true) -> void:
	if unlocked:
		return
	unlocked = true
	_apply_lamp(OPEN_COLOR, SEAL_OPEN_GLOW, SEAL_OPEN_ENERGY)
	if pulse and is_inside_tree():
		if _pulse and _pulse.is_valid():
			_pulse.kill()
		_pulse = create_tween()
		_pulse.tween_property(light, "light_energy", SEAL_OPEN_ENERGY * 2.4, 0.15)
		_pulse.tween_property(light, "light_energy", SEAL_OPEN_ENERGY, 0.55)

func is_interactable() -> bool:
	return unlocked and not is_open

func prompt() -> String:
	if is_open:
		return ""
	if not unlocked:
		return PROMPT_LOCKED
	return PROMPT_OPEN

## True when the chest was opened and its loot spilled. A chest restored from a save starts
## open and empty without rolling again: open pose at once, no animation, no loot.
func mark_open_empty() -> void:
	unlocked = true
	is_open = true
	_kill_tweens()
	for pickup in _pending_loot:
		if is_instance_valid(pickup):
			pickup.queue_free()
	_pending_loot.clear()
	_apply_lamp(OPEN_COLOR, SEAL_DIM_GLOW, SEAL_DIM_ENERGY)
	_set_lid_open()

## Opens the chest: the seal fades red -> jade, the lid eases open over ~0.6 s with a small
## settle, and only then do the rolled Pickups show (they exist in the world hidden from the
## start so saves, loot contents and the opened signal stay unchanged).
func open(world: Node3D = null, terrain: Terrain3D = null) -> bool:
	if is_open or not unlocked:
		return false
	if world == null:
		world = get_parent().get_parent() if get_parent() and get_parent().get_parent() else null
	if terrain == null and world:
		terrain = world.get_node_or_null("Terrain") as Terrain3D
	is_open = true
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
			pickup.visible = false
			pickup.scale = Vector3.ONE * 0.05
			_pending_loot.append(pickup)
	_animate_seal_open()
	_animate_lid_open()
	Game.sfx("pickup", global_position)
	opened.emit(self)
	return true
