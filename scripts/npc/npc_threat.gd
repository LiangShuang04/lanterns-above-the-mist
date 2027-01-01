class_name NpcThreat
extends Node
## Villager danger reaction: when a living enemy that is alerted or fighting comes within
## THREAT_REACH the NPC stops its routine walk, faces the enemy and holds a guarded crouch
## with raised forearms and one frightened line; after calm_after seconds without a threat
## it relaxes, eases back to its day yaw and says one relieved line. Enemy checks are
## staggered across NPCs (one group scan every CHECK_EVERY seconds per NPC) so the cost per
## frame stays tiny. Calm (idle/patrol) and dead enemies never count.

const THREAT_REACH := 12.0
const CALM_AFTER := 6.0
const CHECK_EVERY := 0.25
const STAGGER_SLOTS := 8
const ENEMY_STATES := ["alert", "chase", "windup", "attack", "recover", "flee"]
const FACE_TURN_SPEED := 4.5
const GUARD_BLEND_SPEED := 6.0
const CROUCH_DROP := 0.12
const LEAN_BACK := 0.09
const ARM_LIFT := 0.30
const FORE_LIFT := 0.85
const HEAD_DOWN := 0.10
const FRIGHTENED_CATEGORY := "frightened"
const RELIEVED_CATEGORY := "relieved"
const IK = preload("res://scripts/character/limb_ik.gd")

static var _next_slot := 0

var npc: Node3D
var visual: Node3D
var parts: Dictionary = {}
var base_pose: Dictionary = {}
var look: NpcLook
var walk: NpcWalk
var calm_after := CALM_AFTER
var guarded := false
var guarded_weight := 0.0
var threat_pos := Vector3.ZERO
var threat_enemy: Node3D
var rest_yaw := 0.0
var scan_count := 0

var _check_t := 0.0
var _calm_left := 0.0
var _barks: NpcBarks
var _legs: Dictionary = {}
var _legs_dirty := false

func setup(p_npc: Node3D, p_visual: Node3D, p_parts: Dictionary, p_base_pose: Dictionary, p_look: NpcLook, p_walk: NpcWalk, seed_value := 0.0) -> void:
	npc = p_npc
	visual = p_visual
	parts = p_parts
	base_pose = p_base_pose
	look = p_look
	walk = p_walk
	var slot := _next_slot % STAGGER_SLOTS
	_next_slot += 1
	_check_t = CHECK_EVERY * float(slot) / float(STAGGER_SLOTS) + fposmod(seed_value, 0.01)
	rest_yaw = npc.rotation.y if npc != null and is_instance_valid(npc) else 0.0
	_setup_legs()

func _setup_legs() -> void:
	_legs.clear()
	if npc == null or not is_instance_valid(npc) or not npc.is_inside_tree():
		return
	var root := npc.global_transform
	for side in ["l", "r"]:
		var thigh := parts.get("thigh_" + side) as Node3D
		var shin := parts.get("shin_" + side) as Node3D
		var foot := parts.get("foot_" + side) as Node3D
		if thigh == null or shin == null or foot == null:
			continue
		_legs[side] = {
			"thigh": thigh,
			"shin": shin,
			"foot": foot,
			"rest_thigh": thigh.quaternion,
			"rest_shin": shin.quaternion,
			"rest_foot": foot.quaternion,
			"rest_foot_basis": root.basis.inverse() * foot.global_basis,
			"ankle": root.affine_inverse() * foot.global_position,
		}

func is_guarded() -> bool:
	return guarded

func _physics_process(delta: float) -> void:
	if npc == null or not is_instance_valid(npc) or not npc.is_inside_tree():
		return
	_check_t += delta
	if _check_t >= CHECK_EVERY:
		_check_t -= CHECK_EVERY
		if _check_t >= CHECK_EVERY:
			_check_t = 0.0
		_scan()
	var active := false
	if threat_enemy != null:
		if is_instance_valid(threat_enemy):
			active = _enemy_active(threat_enemy)
		else:
			threat_enemy = null
	if guarded:
		if active:
			_calm_left = calm_after
			threat_pos = threat_enemy.global_position
		else:
			if _calm_left > calm_after:
				_calm_left = calm_after
			_calm_left -= delta
			if _calm_left <= 0.0:
				_relax()
	_update_guard(delta, active)

func _scan() -> void:
	scan_count += 1
	if not is_inside_tree():
		return
	var best: Node3D = null
	var best_d := THREAT_REACH
	for n in get_tree().get_nodes_in_group("enemy"):
		var e := n as Node3D
		if e == null or not is_instance_valid(e) or not _enemy_active(e):
			continue
		var d := _flat_distance(npc.global_position, e.global_position)
		if d > THREAT_REACH:
			continue
		if best == null or d < best_d:
			best = e
			best_d = d
	if best != null:
		_on_threat(best)

func _enemy_active(e: Node3D) -> bool:
	if not is_instance_valid(e):
		return false
	var h: Variant = e.get("health")
	if h != null and float(h) <= 0.0:
		return false
	var sv: Variant = e.get("state")
	var s := str(sv) if sv != null else ""
	if s == "dead" or not s in ENEMY_STATES:
		return false
	if npc == null or not is_instance_valid(npc):
		return false
	if not e.is_inside_tree():
		return false
	return _flat_distance(npc.global_position, e.global_position) <= THREAT_REACH

func _on_threat(e: Node3D) -> void:
	threat_enemy = e
	threat_pos = e.global_position
	_calm_left = calm_after
	if guarded:
		return
	guarded = true
	if look != null and is_instance_valid(look):
		rest_yaw = look.rest_yaw
		look.set_turn_locked(true)
	elif npc != null and is_instance_valid(npc):
		rest_yaw = npc.rotation.y
	_bark(FRIGHTENED_CATEGORY)

func _relax() -> void:
	if not guarded:
		return
	guarded = false
	threat_enemy = null
	_calm_left = 0.0
	if look != null and is_instance_valid(look):
		look.set_turn_locked(false)
		look.sync_yaw()
	_bark(RELIEVED_CATEGORY)

func _update_guard(delta: float, active: bool) -> void:
	var target := 1.0 if guarded else 0.0
	guarded_weight = move_toward(guarded_weight, target, delta * GUARD_BLEND_SPEED)
	if visual != null and is_instance_valid(visual):
		visual.rotation.x = LEAN_BACK * guarded_weight
		visual.position.y -= CROUCH_DROP * guarded_weight
	if guarded_weight <= 0.0005:
		guarded_weight = 0.0
		_restore_legs()
		return
	if guarded and npc != null and is_instance_valid(npc):
		var dialogue_open := look != null and is_instance_valid(look) and look.talk_weight > 0.01
		if not dialogue_open and active and threat_enemy != null and is_instance_valid(threat_enemy):
			var to := threat_pos - npc.global_position
			to.y = 0.0
			if to.length_squared() > 0.0004:
				var yaw := NpcLook.yaw_vec(to)
				npc.rotation.y = _step_angle(npc.rotation.y, yaw, FACE_TURN_SPEED * delta)
	var w := guarded_weight
	_apply_legs(w)
	for key in ["arm_r", "arm_l", "fore_r", "fore_l"]:
		var node := parts.get(key) as Node3D
		if node == null or not is_instance_valid(node):
			continue
		var base: Vector3 = base_pose.get(key, Vector3.ZERO)
		var lift := ARM_LIFT if str(key).begins_with("arm") else FORE_LIFT
		var pose := Vector3(base.x + lift, base.y, base.z)
		node.rotation = node.rotation.lerp(pose, w)
	if parts.has("head"):
		var head := parts["head"] as Node3D
		if head != null and is_instance_valid(head):
			var hbase: Vector3 = base_pose.get("head", Vector3.ZERO)
			var hpose := Vector3(hbase.x - HEAD_DOWN, hbase.y, hbase.z)
			head.rotation = head.rotation.lerp(hpose, w)

func _apply_legs(w: float) -> void:
	if _legs.is_empty() or npc == null or not is_instance_valid(npc):
		return
	if not npc.is_inside_tree():
		return
	var forward := -npc.global_basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.000001:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var root := npc.global_transform
	for side in _legs.keys():
		var d: Dictionary = _legs[side]
		var thigh := d.thigh as Node3D
		var shin := d.shin as Node3D
		var foot := d.foot as Node3D
		if thigh == null or shin == null or foot == null:
			continue
		if not is_instance_valid(thigh) or not is_instance_valid(shin) or not is_instance_valid(foot):
			continue
		var ankle: Vector3 = d.ankle
		var target: Vector3 = root * ankle
		var rt: Quaternion = d.rest_thigh
		var rs: Quaternion = d.rest_shin
		IK.solve(thigh, shin, foot, target, forward)
		thigh.quaternion = rt.slerp(thigh.quaternion, w)
		shin.quaternion = rs.slerp(shin.quaternion, w)
		var flat_local: Basis = d.rest_foot_basis
		var flat_q := (root.basis * flat_local).get_rotation_quaternion()
		var foot_q := foot.global_basis.get_rotation_quaternion().slerp(flat_q, w)
		foot.global_basis = Basis(foot_q)
	_legs_dirty = true

func _restore_legs() -> void:
	if not _legs_dirty:
		return
	_legs_dirty = false
	for side in _legs.keys():
		var d: Dictionary = _legs[side]
		var thigh := d.thigh as Node3D
		var shin := d.shin as Node3D
		var foot := d.foot as Node3D
		var rt: Quaternion = d.rest_thigh
		var rs: Quaternion = d.rest_shin
		var rf: Quaternion = d.rest_foot
		if thigh != null and is_instance_valid(thigh):
			thigh.quaternion = rt
		if shin != null and is_instance_valid(shin):
			shin.quaternion = rs
		if foot != null and is_instance_valid(foot):
			foot.quaternion = rf

func _bark(category: String) -> void:
	var barks := _find_barks()
	if barks == null or npc == null or not is_instance_valid(npc):
		return
	barks.threat_bark(npc, category)

func _find_barks() -> NpcBarks:
	if _barks != null and is_instance_valid(_barks):
		return _barks
	if not is_inside_tree():
		return null
	var host: Node = npc.get_parent() if npc != null and is_instance_valid(npc) else null
	while host != null:
		var b := host.get_node_or_null("NpcBarks") as NpcBarks
		if b != null:
			_barks = b
			return _barks
		host = host.get_parent()
	_barks = get_tree().root.find_child("NpcBarks", true, false) as NpcBarks
	return _barks

func _flat_distance(a: Vector3, b: Vector3) -> float:
	var dx := a.x - b.x
	var dz := a.z - b.z
	return sqrt(dx * dx + dz * dz)

static func _step_angle(from: float, to: float, max_step: float) -> float:
	var diff := angle_difference(from, to)
	if absf(diff) <= max_step:
		return to
	return from + signf(diff) * max_step
