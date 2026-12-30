class_name WeaponVisuals
extends Node3D
## Public character API only: get_hand, set_weapon_grip, clear_weapon_grip.
const MODEL_PATH := "res://assets/models/weapon_%s.glb"
const MAX_KICK := deg_to_rad(0.5)
static var designs: Dictionary = {}
var player: Node3D
var combat: Node
var weapon: Node3D
var weapon_id := ""
var design: Dictionary = {}
var upgrades: Array = []
var trail: WeaponTrail
var impacts: WeaponImpacts
var camera: Camera3D
var kick_left := 0.0
var kick_applied := 0.0

static func attach(actor: Node3D) -> Node:
	var existing := actor.get_node_or_null("WeaponVisuals")
	if existing:
		return existing
	var visuals := WeaponVisuals.new()
	visuals.name = "WeaponVisuals"
	actor.add_child(visuals)
	return visuals

static func get_design(id: String) -> Dictionary:
	if designs.is_empty() and FileAccess.file_exists("res://data/weapon_designs.json"):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string("res://data/weapon_designs.json"))
		if parsed is Dictionary:
			designs = parsed
	return designs.get(id, {})

static func model(id: String) -> Node3D:
	var path := MODEL_PATH % id
	if not ResourceLoader.exists(path):
		return null
	var scene := load(path) as PackedScene
	return scene.instantiate() as Node3D if scene else null

static func bounds(node: Node3D, transform := Transform3D.IDENTITY) -> AABB:
	var result := AABB()
	var have := false
	for child in node.get_children():
		if child is Node3D:
			var t: Transform3D = transform * child.transform
			var box := bounds(child, t)
			if child is MeshInstance3D and child.mesh:
				var own: AABB = t * child.mesh.get_aabb()
				box = box.merge(own) if box.size != Vector3.ZERO else own
			if box.size != Vector3.ZERO:
				result = result.merge(box) if have else box
				have = true
	return result

## Called only by Pickup's weapon branch; preserve every authored material and its highlight.
static func build_pickup(pickup: Node3D, id: String, meshes: Array[MeshInstance3D]) -> bool:
	var source := model(id)
	if not source:
		return false
	var holder := Node3D.new()
	holder.name = "WeaponModel"
	pickup.add_child(holder)
	holder.add_child(source)
	source.rotation.x = PI * 0.5
	_split_pickup_surfaces(source, meshes)
	var box := bounds(holder)
	source.position = Vector3(-box.get_center().x, -box.position.y + 0.015, -box.get_center().z)
	return true

static func _split_pickup_surfaces(node: Node, meshes: Array[MeshInstance3D]) -> void:
	for child in node.get_children():
		_split_pickup_surfaces(child, meshes)
	if node is MeshInstance3D and node.mesh:
		var original: Mesh = node.mesh
		for i in original.get_surface_count():
			var piece := MeshInstance3D.new()
			var single := ArrayMesh.new()
			single.add_surface_from_arrays(original.surface_get_primitive_type(i), original.surface_get_arrays(i))
			piece.mesh = single
			var mat := original.surface_get_material(i) as StandardMaterial3D
			piece.material_override = mat.duplicate() if mat else StandardMaterial3D.new()
			node.add_child(piece)
			meshes.append(piece)
		node.mesh = null

func _ready() -> void:
	player = get_parent() as Node3D
	process_physics_priority = 10
	trail = WeaponTrail.new()
	trail.name = "SwingTrail"
	add_child(trail)
	trail.top_level = true
	trail.global_transform = Transform3D.IDENTITY
	impacts = WeaponImpacts.new()
	impacts.name = "Impacts"
	add_child(impacts)
	camera = player.get_node_or_null("CameraRig/SpringArm3D/Camera3D") as Camera3D
	Game.inventory().equipped_changed.connect(refresh)
	Game.inventory().changed.connect(refresh)
	_connect_combat()
	refresh()

func _connect_combat() -> void:
	combat = player.get_node_or_null("PlayerCombat")
	if combat and combat.has_signal("hit_landed") and not combat.is_connected("hit_landed", _hit_landed):
		combat.connect("hit_landed", _hit_landed)

func _slot_upgrades(id: String) -> Array:
	# Backend may expose the exact equipped slot once duplicate weapon slots are supported.
	if Game.inventory().has_method("equipped_slot"):
		var slot = Game.inventory().call("equipped_slot", "weapon")
		if slot is Dictionary:
			return slot.get("upgrades", []).duplicate()
	var item := Game.inventory().equipped_item("weapon")
	if item.has("upgrades"):
		return item.upgrades.duplicate()
	for slot in Game.inventory().slots:
		if slot.get("id", "") == id:
			return slot.get("upgrades", []).duplicate()
	return []

func refresh() -> void:
	var item := Game.inventory().equipped_item("weapon")
	var id := str(item.get("id", ""))
	var installed := _slot_upgrades(id)
	if id == weapon_id and installed == upgrades and (weapon != null or id.is_empty()):
		return
	_remove_weapon()
	weapon_id = id
	upgrades = installed
	design = get_design(id)
	if id.is_empty() or not player.has_method("get_hand"):
		return
	var hand := player.call("get_hand", "right") as Node3D
	if not hand:
		return
	weapon = model(id)
	if not weapon:
		return
	weapon.name = "EquippedWeapon"
	hand.add_child(weapon)
	weapon.transform = _grip_transform(design.get("hold", "one_hand") == "two_hand")
	for upgrade in upgrades:
		var mesh := WeaponUpgrades.create(str(upgrade), design)
		if mesh:
			weapon.add_child(mesh)

## Grip sits in the palm; one-hand weapons stand upright with the striking side forward,
## two-hand weapons angle across the body so the off-hand reaches the second grip.
static func _grip_transform(two_hand: bool) -> Transform3D:
	if two_hand:
		var s := sqrt(0.5)
		var basis := Basis(Vector3(-s, -s, 0), Vector3(-s, s, 0), Vector3(0, 0, -1))
		return Transform3D(basis, Vector3(0, -0.05, 0))
	return Transform3D(Basis(Vector3.UP, PI), Vector3(0, -0.05, 0))

func _remove_weapon() -> void:
	if is_instance_valid(weapon):
		weapon.get_parent().remove_child(weapon)
		weapon.queue_free()
	weapon = null
	if trail:
		trail.clear()
	if player and player.has_method("clear_weapon_grip"):
		player.call("clear_weapon_grip")

func _physics_process(delta: float) -> void:
	if not combat:
		_connect_combat()
	if not weapon:
		return
	var active := false
	if combat and combat.has_method("is_attack_active"):
		active = bool(combat.call("is_attack_active")) and player.get("state") == "attack"
	var length := float(design.get("length", 0.7))
	var tip_y := length - float(design.get("grip_length", 0.15)) * 0.5
	trail.sample(delta, active, weapon.to_global(Vector3(0, tip_y, 0)), weapon.to_global(Vector3(0, tip_y * 0.72, 0)), Color(str(design.get("trail_color", "#b9b0a0"))))
	if design.get("hold", "one_hand") == "two_hand" and player.has_method("set_weapon_grip"):
		var grip = design.get("second_grip", [0, 0.25, 0])
		var point := Vector3(float(grip[0]), float(grip[1]), float(grip[2])) if grip is Array else Vector3(0, float(grip), 0)
		player.call("set_weapon_grip", weapon.to_global(point))

func _hit_landed(target: Node3D, point: Vector3, kind: String) -> void:
	var faction := str(target.get("faction")) if is_instance_valid(target) else ""
	impacts.burst(point, str(design.get("impact", "dust")), faction)
	if kind == "heavy":
		kick_left = 0.12 # One bounded, non-oscillating impulse; never accumulated.

func _process(delta: float) -> void:
	if not camera:
		return
	camera.rotation.x -= kick_applied
	kick_left = maxf(0, kick_left - delta)
	kick_applied = MAX_KICK * pow(kick_left / 0.12, 2)
	camera.rotation.x += kick_applied

func _exit_tree() -> void:
	_remove_weapon()
	if is_instance_valid(camera):
		camera.rotation.x -= kick_applied
