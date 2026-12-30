class_name SalvageCache
extends StaticBody3D
## A locked supply crate guarded by a camp: red status lamp while any camp member lives,
## cyan once the camp is clear. Interactable (handled by Encounters) once unlocked; opening
## it tilts the lid, turns the lamp down, and spills its rolled loot as Pickups.

const LOCKED_COLOR := Color(1.0, 0.22, 0.16)
const OPEN_COLOR := Color(0.25, 0.95, 1.0)
const OPEN_LID_DEG := -105.0
const PROMPT_LOCKED := "Salvage cache locked — clear the camp"
const PROMPT_OPEN := "[E]  Open salvage cache"

signal opened(cache: SalvageCache)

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

func _ready() -> void:
	add_to_group("interactable")
	add_to_group("salvage_cache")
	if not _built:
		_build()

func _build() -> void:
	_built = true
	name = "Cache_%s" % cache_id
	collision_layer = 1
	collision_mask = 1
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.27, 0.25, 0.22)
	metal.metallic = 0.55
	metal.roughness = 0.72
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.16, 0.15, 0.14)
	dark.metallic = 0.35
	dark.roughness = 0.85
	var body := MeshInstance3D.new()
	var body_mesh := BoxMesh.new()
	body_mesh.size = Vector3(0.9, 0.6, 0.6)
	body.mesh = body_mesh
	body.material_override = metal
	body.position = Vector3(0, 0.3, 0)
	add_child(body)
	for x in [-0.41, 0.41]:
		var band := MeshInstance3D.new()
		var band_mesh := BoxMesh.new()
		band_mesh.size = Vector3(0.06, 0.62, 0.63)
		band.mesh = band_mesh
		band.material_override = dark
		band.position = Vector3(x, 0.3, 0)
		add_child(band)
	lid_pivot = Node3D.new()
	lid_pivot.name = "LidPivot"
	lid_pivot.position = Vector3(0, 0.61, 0.3)
	add_child(lid_pivot)
	var lid := MeshInstance3D.new()
	var lid_mesh := BoxMesh.new()
	lid_mesh.size = Vector3(0.94, 0.08, 0.64)
	lid.mesh = lid_mesh
	lid.material_override = dark
	lid.position = Vector3(0, 0.04, -0.3)
	lid_pivot.add_child(lid)
	lamp_mat = StandardMaterial3D.new()
	lamp_mat.albedo_color = LOCKED_COLOR
	lamp_mat.emission_enabled = true
	lamp_mat.emission = LOCKED_COLOR
	lamp_mat.emission_energy_multiplier = 1.4
	lamp_mat.roughness = 0.35
	var lamp := MeshInstance3D.new()
	lamp.name = "Lamp"
	var lamp_mesh := SphereMesh.new()
	lamp_mesh.radius = 0.055
	lamp_mesh.height = 0.11
	lamp_mesh.radial_segments = 12
	lamp_mesh.rings = 6
	lamp.mesh = lamp_mesh
	lamp.material_override = lamp_mat
	lamp.position = Vector3(0.34, 0.64, 0.31)
	add_child(lamp)
	light = OmniLight3D.new()
	light.name = "LampLight"
	light.position = Vector3(0.34, 0.95, 0.42)
	light.omni_range = 4.0
	light.light_energy = 0.75
	light.light_color = LOCKED_COLOR
	add_child(light)
	var collider := CollisionShape3D.new()
	collider.name = "CollisionShape3D"
	var shape := BoxShape3D.new()
	shape.size = Vector3(0.9, 0.6, 0.6)
	collider.shape = shape
	collider.position = Vector3(0, 0.3, 0)
	add_child(collider)
	_apply_lamp(LOCKED_COLOR, 1.4, 0.75)

func _apply_lamp(color: Color, glow: float, energy: float) -> void:
	if lamp_mat:
		lamp_mat.albedo_color = color
		lamp_mat.emission = color
		lamp_mat.emission_energy_multiplier = glow
	if light:
		light.light_color = color
		light.light_energy = energy

## Called when every camp member is dead. `pulse` plays a short bright flash of the lamp.
func unlock(pulse := true) -> void:
	if unlocked:
		return
	unlocked = true
	_apply_lamp(OPEN_COLOR, 1.8, 1.0)
	if pulse and is_inside_tree():
		if _pulse:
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

## True when the cache was opened and its loot spilled. A cache restored from a save starts
## open and empty without rolling again.
func mark_open_empty() -> void:
	unlocked = true
	is_open = true
	_apply_lamp(OPEN_COLOR, 0.5, 0.35)
	if lid_pivot:
		lid_pivot.rotation.x = deg_to_rad(OPEN_LID_DEG)

## Opens the crate: spill its tier loot as Pickups around it and play the pickup sound.
func open(world: Node3D = null, terrain: Terrain3D = null) -> bool:
	if is_open or not unlocked:
		return false
	if world == null:
		world = get_parent().get_parent() if get_parent() and get_parent().get_parent() else null
	if terrain == null and world:
		terrain = world.get_node_or_null("Terrain") as Terrain3D
	is_open = true
	_apply_lamp(OPEN_COLOR, 0.5, 0.35)
	if lid_pivot:
		lid_pivot.rotation.x = deg_to_rad(OPEN_LID_DEG)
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
