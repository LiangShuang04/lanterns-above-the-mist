class_name NpcWalk
extends Node
## Procedural walk cycle for an Npc moved by NpcRoutine: the root glides at the routine's
## speed, so the cycle advances by the distance the root actually travelled (stride is
## fixed, cadence follows speed) and each planted boot is IK-solved to a fixed point on
## the ground, keeping its slide near zero. Reuses the player's limb IK and leg lengths.
## The foot keeps the shin's angle (local rest rotation only), never the ground normal.

const IK = preload("res://scripts/character/limb_ik.gd")

const CYCLE_DISTANCE := 1.1
const STANCE_FRACTION := 0.6
const STANCE_TRAVEL := STANCE_FRACTION * CYCLE_DISTANCE * 0.5
const STEP_LIFT := 0.075
const HIP_DROP := 0.100
const HIP_BOB := 0.012
const BLEND_SPEED := 8.0
const ARM_SWING := 0.42
const ARM_ELBOW_BASE := 0.10
const ARM_ELBOW_SWING := 0.16
const MIN_WALK_SPEED := 0.005
const SPEED_WINDOW := 0.08
const TELEPORT_SPEED := 20.0
const TELEPORT_MIN := 0.5
const FALLBACK_ANKLE := Vector3(0.11, 0.235, 0.01)

var body: Node3D
var visual: Node3D
var parts: Dictionary = {}
var base_pose: Dictionary = {}
var weight := 0.0
var phase := 0.0
var walking := false
var last_speed := 0.0
var leg_stance := {"l": true, "r": true}
var forward_offset := {"l": 0.0, "r": 0.0}
var lift := {"l": 0.0, "r": 0.0}

var _legs := {}
var _prev_pos := Vector3.ZERO
var _has_prev := false
var _rest_legs := false
var _window_time := 0.0
var _window_dist := 0.0
var _window_speed := 0.0

func setup(p_body: Node3D, p_visual: Node3D, p_parts: Dictionary, p_base_pose: Dictionary, seed_value: float = 0.0) -> void:
	body = p_body
	visual = p_visual
	parts = p_parts
	base_pose = p_base_pose
	phase = fposmod(seed_value / TAU, 1.0)
	_legs.clear()
	for side in ["l", "r"]:
		var thigh := parts.get("thigh_" + side) as Node3D
		var shin := parts.get("shin_" + side) as Node3D
		var foot := parts.get("foot_" + side) as Node3D
		if thigh == null or shin == null or foot == null:
			continue
		var ankle := FALLBACK_ANKLE
		if body != null and body.is_inside_tree():
			ankle = body.global_transform.affine_inverse() * foot.global_position
		ankle.x = absf(ankle.x) * (-1.0 if side == "l" else 1.0)
		var a := shin.position.length()
		var b := foot.position.length()
		if body != null and body.is_inside_tree():
			a = thigh.global_position.distance_to(shin.global_position)
			b = shin.global_position.distance_to(foot.global_position)
		_legs[side] = {
			"thigh": thigh,
			"shin": shin,
			"foot": foot,
			"rest_thigh": thigh.quaternion,
			"rest_shin": shin.quaternion,
			"rest_foot": foot.quaternion,
			"side_x": ankle.x,
			"ankle_y": ankle.y,
			"rest_z": ankle.z,
		}
	if body != null and body.is_inside_tree():
		_prev_pos = body.global_position
		_has_prev = true

func is_stance(side: String) -> bool:
	return bool(leg_stance.get(side, false))

func _body_pos() -> Vector3:
	if body == null:
		return Vector3.ZERO
	return body.global_position if body.is_inside_tree() else body.position

func _reset_legs() -> void:
	for side in _legs.keys():
		var d: Dictionary = _legs[side]
		(d.thigh as Node3D).quaternion = d.rest_thigh as Quaternion
		(d.shin as Node3D).quaternion = d.rest_shin as Quaternion
		(d.foot as Node3D).quaternion = d.rest_foot as Quaternion
		leg_stance[side] = true
		forward_offset[side] = 0.0
		lift[side] = 0.0

func _blend_arm(side: String, swing_x: float, forwardness: float, w: float) -> void:
	var arm := parts.get("arm_" + side) as Node3D
	if arm == null:
		return
	var base_arm: Vector3 = base_pose.get("arm_" + side, arm.rotation)
	var target_arm := Vector3(base_arm.x + swing_x, base_arm.y, base_arm.z)
	arm.rotation = arm.rotation.lerp(target_arm, w)
	var fore := parts.get("fore_" + side) as Node3D
	if fore == null:
		return
	var base_fore: Vector3 = base_pose.get("fore_" + side, fore.rotation)
	var bend := ARM_ELBOW_BASE + ARM_ELBOW_SWING * forwardness
	var target_fore := Vector3(base_fore.x + bend, base_fore.y, base_fore.z)
	fore.rotation = fore.rotation.lerp(target_fore, w)

func update(delta: float, base_y: float = 0.0) -> void:
	if body == null or not is_instance_valid(body) or delta <= 0.0:
		return
	if _legs.size() < 2:
		return
	var pos := _body_pos()
	if not _has_prev:
		_prev_pos = pos
		_has_prev = true
	var flat := Vector3(pos.x - _prev_pos.x, 0.0, pos.z - _prev_pos.z)
	var dist := flat.length()
	_prev_pos = pos
	if dist > maxf(TELEPORT_MIN, delta * TELEPORT_SPEED):
		dist = 0.0
	var speed := dist / delta
	last_speed = speed
	_window_time += delta
	_window_dist += dist
	if _window_time >= SPEED_WINDOW:
		_window_speed = _window_dist / _window_time
		_window_time = 0.0
		_window_dist = 0.0
	var moving := _window_speed > MIN_WALK_SPEED
	walking = moving
	if dist > 0.0:
		phase = fposmod(phase + dist / CYCLE_DISTANCE, 1.0)
	var target_w := 1.0 if moving else 0.0
	weight = move_toward(weight, target_w, delta * BLEND_SPEED)
	if weight <= 0.0005:
		weight = 0.0
		if not _rest_legs:
			_reset_legs()
			_rest_legs = true
		return
	_rest_legs = false
	var w := weight
	if visual != null and is_instance_valid(visual):
		var bob := (1.0 - cos(2.0 * TAU * phase)) * 0.5
		visual.position.y = base_y * (1.0 - w) + (-HIP_DROP + HIP_BOB * bob) * w
	var forward := -body.global_basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.000001:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var root_xf := body.global_transform
	for side in ["l", "r"]:
		var d: Dictionary = _legs[side]
		var f := fposmod(phase + (0.5 if side == "r" else 0.0), 1.0)
		var stance := f < STANCE_FRACTION
		leg_stance[side] = stance
		var off := 0.0
		var up := 0.0
		if stance:
			var u := f / STANCE_FRACTION
			off = STANCE_TRAVEL * (1.0 - 2.0 * u)
		else:
			var u := (f - STANCE_FRACTION) / (1.0 - STANCE_FRACTION)
			var s := smoothstep(0.0, 1.0, u)
			off = STANCE_TRAVEL * (2.0 * s - 1.0)
			up = STEP_LIFT * sin(PI * u)
		forward_offset[side] = off
		lift[side] = up
		var target_world: Vector3 = root_xf * Vector3(float(d.side_x), float(d.ankle_y) + up, float(d.rest_z) - off)
		var thigh := d.thigh as Node3D
		var shin := d.shin as Node3D
		var foot := d.foot as Node3D
		IK.solve(thigh, shin, foot, target_world, forward)
		var q_thigh := thigh.quaternion
		var q_shin := shin.quaternion
		thigh.quaternion = (d.rest_thigh as Quaternion).slerp(q_thigh, w)
		shin.quaternion = (d.rest_shin as Quaternion).slerp(q_shin, w)
		foot.quaternion = d.rest_foot as Quaternion
	var swing := cos(TAU * phase)
	_blend_arm("l", -ARM_SWING * swing, maxf(0.0, -swing), w)
	_blend_arm("r", ARM_SWING * swing, maxf(0.0, swing), w)
