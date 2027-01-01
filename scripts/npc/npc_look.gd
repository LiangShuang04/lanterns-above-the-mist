class_name NpcLook
extends Node
## Story NPC attention: the head follows a nearby player within limits, the body turns
## smoothly when the player is behind (or during dialogue), everything returns to rest when
## the player leaves, and the NPC breathes/sways while idle. Position is read live from the
## body node every update (the routine may move the root).

const LOOK_REACH := 7.0
const HEAD_YAW_LIMIT := 1.15
const HEAD_COMFORT := 0.15
const HEAD_PITCH_LIMIT := 0.42
const HEAD_HEIGHT := 1.62
const PLAYER_CHEST := 1.45
const BODY_TURN_SPEED := 2.6
const BODY_RETURN_SPEED := 1.4
const DIALOGUE_TURN_SPEED := 2.0
const HEAD_TURN_SPEED := 7.0
const IDLE_BREATH_SPEED := 1.3
const IDLE_SWAY_SPEED := 0.42
const IDLE_BOB_SPEED := 1.7
const IDLE_BOB_HEIGHT := 0.010
const IDLE_ARM_BREATH := 0.010
const IDLE_FORE_BREATH := 0.018
const IDLE_SWAY := 0.12
const IDLE_FORE_SWAY := 0.04
const IDLE_HEAD_BREATH := 0.012
const TALK_BLEND_SPEED := 4.0
const TALK_GESTURE_SPEED := 5.2
const TALK_GESTURE_SWAY_SPEED := 2.1
const TALK_ARM_LIFT := 0.22
const TALK_ARM_SWAY := 0.05
const TALK_FORE_LIFT := 0.42
const TALK_FORE_SWAY := 0.16
const TALK_HAND_WAVE := 0.22
const TALK_HAND_SWAY := 0.10
const TALK_NOD_SPEED := 3.8
const TALK_NOD_AMOUNT := 0.055
const TALK_NOD_SWAY_SPEED := 1.9
const TALK_NOD_SWAY := 0.025

var body: Node3D
var visual: Node3D
var parts: Dictionary = {}
var base_pose: Dictionary = {}
var pose_seed := 0.0
var rest_yaw := 0.0
var head_yaw := 0.0
var head_pitch := 0.0
var idle_bob_y := 0.0
var talk_weight := 0.0
var _t := 0.0
var _last_yaw := 0.0
var _looking := false
var _body_turning := false
var _target_yaw := 0.0
var _distance := INF

func setup(p_body: Node3D, p_visual: Node3D, p_parts: Dictionary, p_base_pose: Dictionary, seed_value: float) -> void:
	body = p_body
	visual = p_visual
	parts = p_parts
	base_pose = p_base_pose
	pose_seed = seed_value
	rest_yaw = body.rotation.y if body != null else 0.0
	_last_yaw = rest_yaw

func is_looking() -> bool:
	return _looking

func look_target() -> Vector3:
	return _body_pos() + Vector3(sin(-_target_yaw), 0.0, -cos(-_target_yaw)) * _distance if body != null else Vector3.ZERO

func _body_pos() -> Vector3:
	if body == null:
		return Vector3.ZERO
	return body.global_position if body.is_inside_tree() else body.position

## Advances the look and idle pose. `player_pos` is the live player position; pass
## `has_player = false` when the player is gone. `dialogue` forces facing the player.
func update(delta: float, player_pos: Vector3, has_player: bool, dialogue: bool) -> void:
	_t += delta
	if body == null or not is_instance_valid(body):
		return
	talk_weight = move_toward(talk_weight, 1.0 if dialogue else 0.0, delta * TALK_BLEND_SPEED)
	# If something else (the routine) rotated the body, adopt its yaw as the new rest yaw.
	if not is_equal_approx(body.rotation.y, _last_yaw):
		rest_yaw = wrapf(rest_yaw + angle_difference(_last_yaw, body.rotation.y), -PI, PI)
		_last_yaw = body.rotation.y
	var yaw_target := 0.0
	var pitch_target := 0.0
	_looking = false
	if has_player and (dialogue or _distance_to(player_pos) <= LOOK_REACH):
		_target_yaw = yaw_vec(player_pos - _body_pos())
		_distance = _flat_distance(player_pos)
		_looking = true
		var rel := angle_difference(body.rotation.y, _target_yaw)
		if dialogue:
			body.rotation.y = _step_angle(body.rotation.y, _target_yaw, DIALOGUE_TURN_SPEED * delta)
		else:
			if absf(rel) > HEAD_YAW_LIMIT:
				_body_turning = true
			if _body_turning:
				# Behind or too far off to the side: the body turns smoothly first
				# and keeps turning until the player is comfortably in front.
				body.rotation.y = _step_angle(body.rotation.y, _target_yaw, BODY_TURN_SPEED * delta)
				if absf(angle_difference(body.rotation.y, _target_yaw)) <= HEAD_COMFORT:
					_body_turning = false
		_last_yaw = body.rotation.y
		rel = angle_difference(body.rotation.y, _target_yaw)
		yaw_target = clampf(rel, -HEAD_YAW_LIMIT, HEAD_YAW_LIMIT)
		var dy := (player_pos.y + PLAYER_CHEST) - (_body_pos().y + HEAD_HEIGHT)
		pitch_target = clampf(atan2(dy, maxf(_distance, 0.3)), -HEAD_PITCH_LIMIT, HEAD_PITCH_LIMIT)
	else:
		# Out of reach or no player: body and head ease back to rest.
		_body_turning = false
		if _looking_back_off():
			body.rotation.y = _step_angle(body.rotation.y, rest_yaw, BODY_RETURN_SPEED * delta)
			_last_yaw = body.rotation.y
		_distance = INF if not has_player else _flat_distance(player_pos)
	_approach_head(delta, yaw_target, pitch_target)
	_animate_idle()

func _looking_back_off() -> bool:
	return not is_equal_approx(body.rotation.y, rest_yaw) if body != null else false

func _distance_to(player_pos: Vector3) -> float:
	return _flat_distance(player_pos)

func _flat_distance(player_pos: Vector3) -> float:
	var to := player_pos - _body_pos()
	to.y = 0.0
	return to.length()

static func yaw_vec(v: Vector3) -> float:
	if v.x == 0.0 and v.z == 0.0:
		return 0.0
	return atan2(-v.x, -v.z)

static func _step_angle(from: float, to: float, max_step: float) -> float:
	var diff := angle_difference(from, to)
	if absf(diff) <= max_step:
		return to
	return from + signf(diff) * max_step

func _approach_head(delta: float, yaw_target: float, pitch_target: float) -> void:
	var step := HEAD_TURN_SPEED * delta
	head_yaw = _step_angle(head_yaw, yaw_target, step)
	head_pitch = move_toward(head_pitch, pitch_target, step)
	if parts.has("head"):
		var base: Vector3 = base_pose.get("head", Vector3.ZERO)
		var t := _t + pose_seed
		var breath := sin(t * IDLE_BREATH_SPEED)
		var sway := sin(t * IDLE_SWAY_SPEED)
		var nod := 0.0
		if talk_weight > 0.0:
			nod = (sin(t * TALK_NOD_SPEED) * TALK_NOD_AMOUNT + sin(t * TALK_NOD_SWAY_SPEED) * TALK_NOD_SWAY) * talk_weight
		(parts["head"] as Node3D).rotation = Vector3(
			base.x + head_pitch + breath * IDLE_HEAD_BREATH + nod,
			base.y + head_yaw + sway * IDLE_SWAY,
			base.z)

func _animate_idle() -> void:
	var t := _t + pose_seed
	var breath := sin(t * IDLE_BREATH_SPEED)
	var sway := sin(t * IDLE_SWAY_SPEED)
	for key in ["arm_r", "arm_l", "fore_r", "fore_l"]:
		if not parts.has(key):
			continue
		var base: Vector3 = base_pose.get(key, Vector3.ZERO)
		var n := parts[key] as Node3D
		match key:
			"arm_r":
				n.rotation = Vector3(base.x + breath * IDLE_ARM_BREATH, base.y, base.z + breath * 0.006)
			"arm_l":
				n.rotation = Vector3(base.x + breath * 0.008, base.y, base.z - breath * 0.006)
			"fore_r":
				n.rotation = Vector3(base.x + breath * IDLE_FORE_BREATH, base.y, base.z)
			"fore_l":
				n.rotation = Vector3(base.x + breath * 0.014, base.y + sway * IDLE_FORE_SWAY, base.z)
	if talk_weight > 0.0:
		var g := talk_weight
		var gt := _t + pose_seed
		if parts.has("arm_l"):
			var arm := parts["arm_l"] as Node3D
			arm.rotation += Vector3(TALK_ARM_LIFT + sin(gt * TALK_GESTURE_SPEED * 0.5) * TALK_ARM_SWAY, 0.0, 0.0) * g
		if parts.has("fore_l"):
			var fore := parts["fore_l"] as Node3D
			fore.rotation += Vector3(TALK_FORE_LIFT + sin(gt * TALK_GESTURE_SPEED) * TALK_FORE_SWAY, 0.0, 0.0) * g
	if parts.has("hand_l"):
		var hand := parts["hand_l"] as Node3D
		var hand_base: Vector3 = base_pose.get("hand_l", Vector3.ZERO)
		var g2 := talk_weight
		var ht := _t + pose_seed
		hand.rotation = hand_base + Vector3(sin(ht * TALK_GESTURE_SPEED + 0.6) * TALK_HAND_WAVE, 0.0, sin(ht * TALK_GESTURE_SWAY_SPEED) * TALK_HAND_SWAY) * g2
	if visual != null and is_instance_valid(visual):
		idle_bob_y = sin(t * IDLE_BOB_SPEED) * IDLE_BOB_HEIGHT
		visual.position.y = idle_bob_y
