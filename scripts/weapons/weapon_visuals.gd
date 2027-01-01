class_name WeaponVisuals
extends Node3D
## Public character API only: get_hand, set_off_hand_target.
const MODEL_PATH := "res://assets/models/weapon_%s.glb"
const AttackMotion = preload("res://scripts/weapons/attack_motion.gd")
const MAX_KICK := deg_to_rad(0.5)
const HELD_SCALE := 1.1
## Story 008: one-handed weapons hang clear of the robe and hips. The tip points
## down, forward and outward beside the leg; the aim is built from the hand node's
## position and the player's forward/side axes alone, never from body vertices.
const HOLD_STATES := ["idle", "walk", "run"]
const HOLD_OUT := 0.55
const HOLD_FWD := 0.30
const HOLD_DOWN := 0.78
const HOLD_GRIP_OUT := 0.05
const HOLD_REGRIP_RATE := 8.0
## Story 010: leaving the hold states blends the weapon back to the upright main
## grip in this time, so attacks and casts swing as before 008.
const HOLD_RETURN_TIME := 0.08
static var designs: Dictionary = {}
var player: Node3D
var combat: Node
var weapon: Node3D
var weapon_id := ""
var design: Dictionary = {}
var upgrades: Array = []
var trail: Trail3D
var trail_hold := 0.0
var impacts: WeaponImpacts
var camera: Camera3D
var kick_left := 0.0
var kick_applied := 0.0
var hold_active := false
var hold_blend := 1.0
var frozen_grip := Transform3D.IDENTITY
var return_from := Transform3D.IDENTITY
var return_blend := 1.0
var spear_override := false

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
	if id.is_empty():
		return
	var hand := _get_hand("right")
	if not hand:
		return
	weapon = model(id)
	if not weapon:
		return
	weapon.name = "EquippedWeapon"
	hand.add_child(weapon)
	weapon.transform = _grip_transform(design.get("hold", "one_hand") == "two_hand")
	weapon.scale = Vector3.ONE * HELD_SCALE
	trail = _make_trail(weapon, design)
	for upgrade in upgrades:
		var mesh := WeaponUpgrades.create(str(upgrade), design)
		if mesh:
			weapon.add_child(mesh)
	_brighten_equipped(weapon)
	if design.get("hold", "one_hand") == "two_hand":
		var grip: Variant = design.get("second_grip", 0.25)
		var second := Vector3(float(grip[0]), float(grip[1]), float(grip[2])) if grip is Array else Vector3(0, float(grip), 0)
		var marker := Marker3D.new()
		marker.name = "OffHandGrip"
		marker.position = second
		weapon.add_child(marker)
		if player.has_method("set_off_hand_target"):
			player.call("set_off_hand_target", marker)
	else:
		_begin_hold()

## Story 008 one-handed hold: start from the clear-hang pose of the current hand
## pose, so equipping never snaps the weapon. In other states the weapon starts
## on the upright main grip (Story 010).
func _begin_hold() -> void:
	hold_active = str(player.get("state")) in HOLD_STATES
	if hold_active:
		frozen_grip = _hold_grip()
		hold_blend = 1.0
		weapon.transform = frozen_grip
	else:
		frozen_grip = _main_grip()
		hold_blend = 0.0
		return_from = frozen_grip
		return_blend = 1.0
		weapon.transform = frozen_grip

## The upright one-handed grip on main: _grip_transform(false) at HELD_SCALE.
func _main_grip() -> Transform3D:
	var grip := _grip_transform(false)
	return Transform3D(grip.basis.scaled(Vector3.ONE * HELD_SCALE), grip.origin)

## Re-aims the one-handed weapon every physics frame while the player idles,
## walks or runs. Leaving a hold state blends back to the upright main grip over
## HOLD_RETURN_TIME so attacks and casts swing as before 008; re-entering blends
## into the hang pose over ~0.12 s.
func _update_one_hand_hold(delta: float) -> void:
	var want_hold: bool = str(player.get("state")) in HOLD_STATES
	if want_hold:
		if not hold_active:
			hold_blend = 0.0
		hold_active = true
		hold_blend = minf(1.0, hold_blend + delta * HOLD_REGRIP_RATE)
		weapon.transform = _blend_grip(frozen_grip, _hold_grip(), hold_blend)
		return
	if hold_active:
		hold_active = false
		return_from = weapon.transform
		return_blend = 0.0
	hold_blend = 0.0
	if return_blend < 1.0:
		return_blend = minf(1.0, return_blend + delta / HOLD_RETURN_TIME)
	if return_blend >= 1.0:
		weapon.transform = _main_grip()
	else:
		weapon.transform = _blend_grip(return_from, _main_grip(), smoothstep(0.0, 1.0, return_blend))

## The local transform that hangs the weapon clear of the body right now: the
## grip rests against the palm (a little outward), the shaft points down,
## forward and outward in the player's own axes, and the palm's rotation is
## divided out so the aim never depends on how the hand is turned.
func _hold_grip() -> Transform3D:
	var palm := weapon.get_parent() as Node3D
	if palm == null:
		return Transform3D.IDENTITY
	var axes := _player_axes()
	var tip_dir := (axes.x * HOLD_OUT - axes.y * HOLD_DOWN - axes.z * HOLD_FWD).normalized()
	var fwd := -axes.z
	var z_ax := fwd - tip_dir * fwd.dot(tip_dir)
	if z_ax.length_squared() < 0.0001:
		z_ax = axes.x - tip_dir * axes.x.dot(tip_dir)
	z_ax = z_ax.normalized()
	var x_ax := tip_dir.cross(z_ax)
	var basis := Basis(x_ax, tip_dir, z_ax) * Basis(Vector3.UP, deg_to_rad(_hold_rot()))
	var origin := palm.global_transform.origin + axes.x * HOLD_GRIP_OUT
	# The held scale rides in the transform: assigning it every frame must not
	# reset the node's scale the way a separate .scale assignment would.
	return palm.global_transform.affine_inverse() * Transform3D(basis.scaled(Vector3.ONE * HELD_SCALE), origin)

## Twist around the shaft in degrees: per-weapon "hold_rot" data wins, otherwise
## the archetype default — edged weapons carry the edge forward (0), blunt heads
## hang quarter-turned (90) so their faces read broadside to the leg.
func _hold_rot() -> float:
	if design.has("hold_rot"):
		return float(design.hold_rot)
	for raw in design.get("parts", []):
		var shape := str((raw as Dictionary).get("shape", ""))
		if shape == "blade" or shape == "wedge":
			return 0.0
	return 90.0

func _player_axes() -> Basis:
	var model := player.get_node_or_null("Model") as Node3D
	return model.global_basis if model else player.global_basis

func _blend_grip(from: Transform3D, to: Transform3D, weight: float) -> Transform3D:
	if weight >= 0.999:
		return to
	if weight <= 0.001:
		return from
	var q: Quaternion = from.basis.get_rotation_quaternion().slerp(to.basis.get_rotation_quaternion(), weight)
	return Transform3D(Basis(q).scaled(Vector3.ONE * HELD_SCALE), from.origin.lerp(to.origin, weight))

func _get_hand(side: String) -> Node3D:
	if player.has_method("get_hand"):
		return player.call("get_hand", side) as Node3D
	var parts = player.get("parts")
	if parts is Dictionary:
		var key := "hand_l" if side in ["l", "left"] else "hand_r"
		return parts.get(key) as Node3D
	return null

func _brighten_equipped(held: Node3D) -> void:
	var meshes: Array = held.find_children("*", "MeshInstance3D", true, false)
	if held is MeshInstance3D:
		meshes.append(held)
	for raw in meshes:
		var mi := raw as MeshInstance3D
		if mi.material_override is StandardMaterial3D:
			var dup := (mi.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
			_enhance_material(dup)
			mi.material_override = dup
		elif mi.mesh:
			for i in mi.mesh.get_surface_count():
				var mat := mi.mesh.surface_get_material(i) as StandardMaterial3D
				if mat:
					var dup := mat.duplicate() as StandardMaterial3D
					_enhance_material(dup)
					mi.set_surface_override_material(i, dup)

func _enhance_material(mat: StandardMaterial3D) -> void:
	mat.rim_enabled = true
	mat.rim = 0.55
	mat.rim_tint = 0.55
	mat.albedo_color = mat.albedo_color.lightened(0.08)

func _make_trail(held: Node3D, held_design: Dictionary) -> Trail3D:
	var length := float(held_design.get("length", 0.7))
	var tip_y := length - float(held_design.get("grip_length", 0.15)) * 0.5
	var t := Trail3D.new()
	t.name = "SwingTrail"
	t.position = Vector3(0, tip_y, 0)
	t.lifetime = 0.15
	t.width = 0.28 * length
	t.min_section_length = 0.05
	t.limit_mode = Trail3D.LIMIT_MODE_LIFETIME
	t.mesh_alignment = 1 # Billboard
	t.material_mode = 1 # Default Additive (unshaded)
	t.tiling_mode = 0 # Stretch the gradient along the trail
	t.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var tint := Color(str(held_design.get("trail_color", "#b9b0a0")))
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 1.0])
	grad.colors = PackedColorArray([Color(tint.r, tint.g, tint.b, 0.6), Color(tint.r, tint.g, tint.b, 0.0)])
	t.color_gradient = grad
	t.emitting = false
	held.add_child(t)
	return t

## Two-hand weapons angle across the body so the off-hand reaches the second
## grip. The one-handed branch is only the first pose of refresh(); _begin_hold
## replaces it with the Story 008 clear hang in the same call.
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
	spear_override = false
	hold_active = false
	hold_blend = 0.0
	frozen_grip = Transform3D.IDENTITY
	return_from = Transform3D.IDENTITY
	return_blend = 1.0
	if trail:
		trail.emitting = false
		trail.clear()
	trail = null
	trail_hold = 0.0
	if player and player.has_method("set_off_hand_target"):
		player.call("set_off_hand_target", null)

func _two_hand_base_grip() -> Transform3D:
	var grip := _grip_transform(true)
	return Transform3D(grip.basis.scaled(Vector3.ONE * HELD_SCALE), grip.origin)

func _physics_process(delta: float) -> void:
	if not combat:
		_connect_combat()
	if weapon and design.get("hold", "one_hand") != "two_hand":
		_update_one_hand_hold(delta)
	elif weapon and design.get("hold", "one_hand") == "two_hand":
		var spear_now: bool = str(player.get("state")) == "attack" and AttackMotion.is_spear(player)
		if spear_now:
			weapon.transform = AttackMotion.spear_grip(player)
			spear_override = true
		elif spear_override:
			spear_override = false
			weapon.transform = _two_hand_base_grip()
	if not weapon or not trail:
		return
	var attacking: bool = player.get("state") == "attack"
	var active := false
	if combat and combat.has_method("is_attack_active"):
		active = bool(combat.call("is_attack_active")) and attacking
	if active:
		trail_hold = 0.12
	else:
		trail_hold = maxf(0.0, trail_hold - delta)
	if not attacking:
		trail_hold = 0.0
	trail.emitting = active or trail_hold > 0.0

func _hit_landed(target: Node, point: Vector3, kind: String) -> void:
	var faction := str(target.get("faction")) if is_instance_valid(target) else ""
	impacts.burst(point, str(design.get("impact", "dust")), faction)
	# kind is the authored hit sound; the attack weight comes from the combat node.
	var attack_kind := str(combat.get("active_kind")) if combat else ""
	if attack_kind == "heavy":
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
