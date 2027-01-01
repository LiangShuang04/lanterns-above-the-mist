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
const SPEAK_BLEND_SPEED := 4.0
const UI_GROUP := "dialogue_ui"
const UI_RETRY := 0.25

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
var speak_weight := 0.0
var turn_locked := false
var _ui: Node
var _ui_retry := 0.0
var _speak_line := -1
var _speak_time := 0.0
var _speak_amp := 1.0
var _speak_rhythm := 1.0
var _speak_nod := 1.0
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

func set_turn_locked(locked: bool) -> void:
	turn_locked = locked

func sync_yaw() -> void:
	if body != null and is_instance_valid(body):
		_last_yaw = body.rotation.y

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
	_update_speech(delta, dialogue)
	# If something else (the routine) rotated the body, adopt its yaw as the new rest yaw.
	if not turn_locked and not is_equal_approx(body.rotation.y, _last_yaw):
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
		if turn_locked:
			pass
		elif dialogue:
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
		if not turn_locked:
			_last_yaw = body.rotation.y
		rel = angle_difference(body.rotation.y, _target_yaw)
		yaw_target = clampf(rel, -HEAD_YAW_LIMIT, HEAD_YAW_LIMIT)
		var dy := (player_pos.y + PLAYER_CHEST) - (_body_pos().y + HEAD_HEIGHT)
		pitch_target = clampf(atan2(dy, maxf(_distance, 0.3)), -HEAD_PITCH_LIMIT, HEAD_PITCH_LIMIT)
	else:
		# Out of reach or no player: body and head ease back to rest.
		_body_turning = false
		if not turn_locked and _looking_back_off():
			body.rotation.y = _step_angle(body.rotation.y, rest_yaw, BODY_RETURN_SPEED * delta)
			_last_yaw = body.rotation.y
		_distance = INF if not has_player else _flat_distance(player_pos)
	_approach_head(delta, yaw_target, pitch_target)
	_animate_idle()

func talk_variant() -> Dictionary:
	return {"amplitude": _speak_amp, "rhythm": _speak_rhythm, "nod": _speak_nod}

func _update_speech(delta: float, dialogue: bool) -> void:
	if _ui_retry > 0.0:
		_ui_retry = maxf(0.0, _ui_retry - delta)
	if not dialogue:
		speak_weight = move_toward(speak_weight, 0.0, delta * SPEAK_BLEND_SPEED)
		_speak_line = -1
		return
	var ui := _dialogue_ui()
	var key := -1
	var typing := true
	if ui != null:
		key = _ui_line_key(ui)
		typing = _ui_typing(ui)
	if key >= 0:
		if key != _speak_line:
			_speak_line = key
			_roll_variant(key)
	else:
		if _speak_line != -1:
			_speak_line = -1
			_roll_default()
	speak_weight = move_toward(speak_weight, 1.0 if typing else 0.0, delta * SPEAK_BLEND_SPEED)
	if typing:
		_speak_time += delta

func _roll_default() -> void:
	_speak_time = 0.0
	_speak_amp = 1.0
	_speak_rhythm = 1.0
	_speak_nod = 1.0

func _roll_variant(key: int) -> void:
	_speak_time = 0.0
	var s := int(round(pose_seed * 1000.0)) * 73856093 + key * 19349663 + 83492791
	var rng := RandomNumberGenerator.new()
	rng.seed = s & 0x7fffffff
	_speak_amp = rng.randf_range(0.65, 1.25)
	_speak_rhythm = rng.randf_range(0.75, 1.35)
	if rng.randf() < 0.28:
		_speak_nod = 0.0
	else:
		_speak_nod = rng.randf_range(0.7, 1.3)

func _dialogue_ui() -> Node:
	if _ui != null and is_instance_valid(_ui) and _ui.is_inside_tree() and _ui.is_in_group(UI_GROUP):
		return _ui
	_ui = null
	if _ui_retry > 0.0 or not is_inside_tree():
		return null
	_ui = get_tree().get_first_node_in_group(UI_GROUP)
	if _ui == null:
		_ui_retry = UI_RETRY
	return _ui

func _ui_line_key(ui: Node) -> int:
	var has_line := false
	var line := 0
	var lv: Variant = ui.get("_line_i")
	if lv is int or lv is float:
		line = int(lv)
		has_line = true
	var page := 0
	var pv: Variant = ui.get("_page_i")
	if pv is int or pv is float:
		page = int(pv)
	var text_hash := 0
	var tv: Variant = ui.get("_text")
	if tv is RichTextLabel:
		text_hash = (tv as RichTextLabel).text.hash()
	elif tv is Label:
		text_hash = (tv as Label).text.hash()
	if not has_line and text_hash == 0:
		return -1
	return (line * 4099 + page * 131 + text_hash) & 0x7fffffff

func _ui_typing(ui: Node) -> bool:
	if ui.has_method("is_open") and not bool(ui.call("is_open")):
		return false
	var note: Variant = ui.get("_note_panel")
	if note is CanvasItem and (note as CanvasItem).visible:
		return false
	var t: Variant = ui.get("_typing")
	if t is bool:
		return bool(t)
	if t is int or t is float:
		return float(t) != 0.0
	var tv: Variant = ui.get("_text")
	if tv is RichTextLabel:
		return (tv as RichTextLabel).visible_ratio < 0.999
	if tv is Label:
		return false
	return true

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
		if talk_weight > 0.0 and speak_weight > 0.0 and _speak_nod > 0.0:
			var nt := _speak_time * _speak_rhythm
			nod = (sin(nt * TALK_NOD_SPEED) * TALK_NOD_AMOUNT + sin(nt * TALK_NOD_SWAY_SPEED) * TALK_NOD_SWAY) * talk_weight * speak_weight * _speak_amp * _speak_nod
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
	if talk_weight > 0.0 and speak_weight > 0.0:
		var g := talk_weight * speak_weight
		var gt := _speak_time * _speak_rhythm
		var ga := _speak_amp
		if parts.has("arm_l"):
			var arm := parts["arm_l"] as Node3D
			arm.rotation += Vector3((TALK_ARM_LIFT + sin(gt * TALK_GESTURE_SPEED * 0.5) * TALK_ARM_SWAY) * ga, 0.0, 0.0) * g
		if parts.has("fore_l"):
			var fore := parts["fore_l"] as Node3D
			fore.rotation += Vector3((TALK_FORE_LIFT + sin(gt * TALK_GESTURE_SPEED) * TALK_FORE_SWAY) * ga, 0.0, 0.0) * g
	if parts.has("hand_l"):
		var hand := parts["hand_l"] as Node3D
		var hand_base: Vector3 = base_pose.get("hand_l", Vector3.ZERO)
		if talk_weight > 0.0 and speak_weight > 0.0:
			var g2 := talk_weight * speak_weight
			var ht := _speak_time * _speak_rhythm
			hand.rotation = hand_base + Vector3(sin(ht * TALK_GESTURE_SPEED + 0.6) * TALK_HAND_WAVE, 0.0, sin(ht * TALK_GESTURE_SWAY_SPEED) * TALK_HAND_SWAY) * g2 * _speak_amp
		else:
			hand.rotation = hand_base
	if visual != null and is_instance_valid(visual):
		idle_bob_y = sin(t * IDLE_BOB_SPEED) * IDLE_BOB_HEIGHT
		visual.position.y = idle_bob_y
