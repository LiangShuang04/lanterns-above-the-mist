class_name DialogueCamera
extends Node3D
## Calm over-the-shoulder two-shot camera for NPC conversations.
## Takes over the viewport camera like Cinematics does (own Camera3D, gameplay rig
## paused), glides in over DURATION with ease in/out, holds while the dialogue is open
## and glides back to the exact gameplay camera when it closes. Never touches mouse
## mode or player input (DialogueUI owns those). Never goes inside walls or terrain:
## a ray from the framing point to each shoulder candidate and a sphere check pick the
## other shoulder or move closer. Turn it off with ENABLED, `enabled`, or the
## GameState setting "dialogue_camera".

signal shot_ready
signal restored

const ENABLED := true
const GROUP := "dialogue_camera"
const DURATION := 0.6
const SHOT_FOV := 50.0
## Soft far-background blur on the dialogue camera only (built-in CameraAttributesPractical).
## Off: its GPU cost could not be measured under 0.3 ms per frame (headless cannot time the
## GPU, and the shared machine cannot). Flip to true once measured on the target hardware.
const DOF_ENABLED := false
const DOF_FAR_DISTANCE := 5.0
const DOF_FAR_TRANSITION := 6.0
const DOF_AMOUNT := 0.07

const WORLD_MASK := 1
const PLAYER_EYE_HEIGHT := 1.5
const PLAYER_HEAD_HEIGHT := 1.62
const SPEAKER_HEAD_HEIGHT := 1.62
const HEAD_CLEARANCE := 0.35
## Where the aim point sits between player (0) and speaker (1) horizontally.
## The camera stands well to the side and behind the player, so a smaller weight
## pushes the player into the left third and the speaker into the right third.
const LOOK_WEIGHT := 0.51
## Aim this far below the speaker's head (in metres): puts the head in the top third
## and keeps the chest above the dialogue panel.
const LOOK_DROP := 0.43
const CAMERA_BACK := 1.1
const CAMERA_SIDE := 1.3
const CAM_RAISE := 0.15
const CAM_RADIUS := 0.22
const CAM_MARGIN := 0.28
const MIN_FOCUS_DISTANCE := 0.35
const MIN_GROUND_CLEAR := 0.35
const CLOSE_SCALES := [1.0, 0.75, 0.5]

const FILL_LIGHT_GROUP := "dialogue_fill_light"
const FILL_COLOR := Color(1.0, 0.88, 0.72, 1.0)
const FILL_ENERGY := 0.55
const FILL_RANGE := 2.4
const FILL_FACE_HEIGHT := 1.55
const FILL_OFFSET := 0.55
const FILL_UP := 0.12
const FILL_SPECULAR := 0.2
const LOOK_SPEED := 4.0

enum Phase { IDLE, MOVING_IN, HOLD, MOVING_OUT }

var enabled := ENABLED
var duration := DURATION
var phase: int = Phase.IDLE

var _cam: Camera3D
var _dof: CameraAttributesPractical
var _fill: OmniLight3D
var _prev_camera: Camera3D
var _player: Node3D
var _speaker: Node3D
var _rig: Node3D
var _rig_prev_mode := Node.PROCESS_MODE_INHERIT
var _from_transform := Transform3D.IDENTITY
var _to_transform := Transform3D.IDENTITY
var _out_from := Transform3D.IDENTITY
var _from_fov := SHOT_FOV
var _out_fov := SHOT_FOV
var _elapsed := 0.0
var _prev_animated := false
var _yielding := false
var _yield_prev: Camera3D
var _yield_over: Camera3D
var _look_speaker: Node3D
var _look_player: Node3D

## Creates (once) and starts the dialogue camera for a DialogueUI host. Returns null
## when there is no speaker node (notes, narration) or when disabled.
static func open_for(host: Node, speaker: Node) -> DialogueCamera:
	if host == null or not is_instance_valid(host) or not (speaker is Node3D):
		return null
	if not speaker.is_inside_tree() or host.get_tree() == null:
		return null
	var dc := find_for(host)
	if dc == null:
		dc = DialogueCamera.new()
		dc.name = "DialogueCamera"
		dc.add_to_group(GROUP)
		var parent: Node = host.get_parent()
		if parent == null or not parent.is_inside_tree():
			parent = host.get_tree().current_scene
		if parent == null:
			parent = host.get_tree().root
		parent.add_child(dc)
	if not dc.enabled or not _settings_enabled():
		if dc.phase != Phase.IDLE:
			dc.stop()
		dc.engage_look(speaker as Node3D)
		return dc
	var player := dc._find_player()
	if player == null:
		dc.engage_look(speaker as Node3D)
		return dc
	dc.start(speaker as Node3D, player)
	return dc

static func close_for(host: Node) -> void:
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		return
	for n in host.get_tree().get_nodes_in_group(GROUP):
		if n is DialogueCamera and is_instance_valid(n):
			(n as DialogueCamera).stop()

static func find_for(host: Node) -> DialogueCamera:
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		return null
	for n in host.get_tree().get_nodes_in_group(GROUP):
		if n is DialogueCamera and is_instance_valid(n):
			return n as DialogueCamera
	return null

## Pure helper so the disabling setting can be checked and tested.
static func settings_allow(settings: Variant) -> bool:
	if settings is Dictionary:
		var d := settings as Dictionary
		if d.has("dialogue_camera"):
			var v: Variant = d["dialogue_camera"]
			if v is bool:
				return bool(v)
			if v is int or v is float:
				return float(v) != 0.0
	return true

static func _settings_enabled() -> bool:
	var st := Game.state()
	if st == null:
		return true
	if "settings" in st:
		return settings_allow(st.get("settings"))
	return true

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func _exit_tree() -> void:
	clear_look()

func is_active() -> bool:
	return phase != Phase.IDLE

func is_holding() -> bool:
	return phase == Phase.HOLD

func get_camera() -> Camera3D:
	return _cam

func get_fill_light() -> OmniLight3D:
	return _fill

func start(speaker: Node3D, player: Node3D = null) -> void:
	if speaker == null or not is_instance_valid(speaker):
		return
	if player == null:
		player = _find_player()
	if player == null or not is_instance_valid(player):
		return
	if not enabled or not _settings_enabled():
		if phase != Phase.IDLE:
			_restore_now()
		engage_look(speaker, player)
		return
	if _yielding:
		if _yield_prev != null and is_instance_valid(_yield_prev) and _cam != null and is_instance_valid(_cam) and is_inside_tree() and get_viewport().get_camera_3d() == _cam:
			_yield_prev.current = true
			_cam.current = false
		_stop_yield()
	if phase != Phase.IDLE:
		_restore_now()
	_player = player
	_speaker = speaker
	engage_look(speaker, player)
	_prev_camera = get_viewport().get_camera_3d() if is_inside_tree() else null
	_rig = player.get_node_or_null("CameraRig") as Node3D
	if _rig != null:
		_rig_prev_mode = _rig.process_mode
		_rig.process_mode = Node.PROCESS_MODE_DISABLED
	_ensure_camera()
	_apply_dof()
	_ensure_fill()
	if _prev_camera != null:
		_from_transform = _prev_camera.global_transform
		_from_fov = _prev_camera.fov
	else:
		_from_transform = _plan_shot(speaker, player)
		_from_fov = SHOT_FOV
	_cam.global_transform = _from_transform
	_cam.fov = _from_fov
	_cam.current = true
	_to_transform = _plan_shot(speaker, player)
	_out_from = _to_transform
	_update_fill(0.0)
	_prev_animated = false
	_elapsed = 0.0
	phase = Phase.MOVING_IN

## Glides back to the live gameplay camera. The gameplay camera is never written to:
## the dialogue camera keeps the view and eases toward the gameplay camera's current
## pose (re-read every frame, so walking, turning a view or being teleported during the
## glide stays seamless), then the gameplay camera is simply made current again.
func stop() -> void:
	clear_look()
	if phase == Phase.IDLE:
		return
	if _prev_camera != null and is_instance_valid(_prev_camera) and _rig != null and is_instance_valid(_rig) and _is_under(_prev_camera, _rig):
		if _cam != null and is_instance_valid(_cam):
			_out_from = _cam.global_transform
			_out_fov = _cam.fov
		else:
			_out_from = _prev_camera.global_transform
			_out_fov = _prev_camera.fov
		_rig.process_mode = _rig_prev_mode
		_prev_animated = true
		_elapsed = 0.0
		phase = Phase.MOVING_OUT
	else:
		_finish_return()

func _physics_process(delta: float) -> void:
	_update_player_look()
	if _yielding:
		_track_yield()
		if phase == Phase.IDLE:
			return
	match phase:
		Phase.MOVING_IN:
			_elapsed += delta
			var k := clampf(_elapsed / maxf(0.01, duration), 0.0, 1.0)
			var e := _ease(k)
			if _cam != null and is_instance_valid(_cam):
				_cam.global_transform = _blend(_from_transform, _to_transform, e)
				_cam.fov = lerpf(_from_fov, SHOT_FOV, e)
			_update_fill(e)
			if k >= 1.0:
				if _cam != null and is_instance_valid(_cam):
					_cam.global_transform = _to_transform
					_cam.fov = SHOT_FOV
				_update_fill(1.0)
				phase = Phase.HOLD
				shot_ready.emit()
		Phase.HOLD:
			if _cam == null or not is_instance_valid(_cam) or get_viewport().get_camera_3d() != _cam:
				# Another system (e.g. Cinematics) took the camera during the held shot.
				_abort_return()
				return
			_update_fill(1.0)
		Phase.MOVING_OUT:
			if _cam == null or not is_instance_valid(_cam) or _prev_camera == null or not is_instance_valid(_prev_camera) or get_viewport().get_camera_3d() != _cam:
				# Another system (e.g. Cinematics) took the camera; yield without stealing it back.
				_abort_return()
				return
			var live := _prev_camera.global_transform
			var live_fov := _prev_camera.fov
			_elapsed += delta
			var k := clampf(_elapsed / maxf(0.01, duration), 0.0, 1.0)
			var e := _ease(k)
			_cam.global_transform = _blend(_out_from, live, e)
			_cam.fov = lerpf(_out_fov, live_fov, e)
			_update_fill(1.0 - e)
			if k >= 1.0:
				_cam.global_transform = _prev_camera.global_transform
				_cam.fov = _prev_camera.fov
				_finish_return()

func _finish_return() -> void:
	if _prev_camera != null and is_instance_valid(_prev_camera):
		_prev_camera.current = true
	if _cam != null and is_instance_valid(_cam):
		_cam.current = false
	_cleanup()

func _abort_return() -> void:
	if _cam != null and is_instance_valid(_cam):
		_cam.current = false
	# Another camera may have captured our dialogue camera as its "previous" camera
	# (e.g. an ending cinematic started while we were gliding back). Track the live
	# gameplay pose so if that camera is handed back to us, we hand it on to gameplay.
	_yield_prev = _prev_camera
	_yield_over = get_viewport().get_camera_3d() if is_inside_tree() else null
	_yielding = _yield_prev != null and is_instance_valid(_yield_prev)
	_cleanup()

func _track_yield() -> void:
	if not _yielding:
		return
	if _yield_prev == null or not is_instance_valid(_yield_prev) or _cam == null or not is_instance_valid(_cam) or not is_inside_tree():
		_stop_yield()
		return
	_cam.global_transform = _yield_prev.global_transform
	_cam.fov = _yield_prev.fov
	var cur := get_viewport().get_camera_3d()
	if cur == _cam:
		_yield_prev.current = true
		_cam.current = false
		_stop_yield()
	elif cur == _yield_prev or cur == null:
		_stop_yield()
	elif _yield_over == null or not is_instance_valid(_yield_over) or cur != _yield_over:
		_stop_yield()

func _stop_yield() -> void:
	_yielding = false
	_yield_prev = null
	_yield_over = null

func _restore_now() -> void:
	if _prev_camera != null and is_instance_valid(_prev_camera):
		_prev_camera.current = true
	if _cam != null and is_instance_valid(_cam):
		_cam.current = false
	_cleanup()

func _cleanup() -> void:
	_restore_rig()
	_remove_fill()
	clear_look()
	if _cam != null and is_instance_valid(_cam):
		_cam.attributes = null
	_prev_animated = false
	phase = Phase.IDLE
	_elapsed = 0.0
	_prev_camera = null
	_speaker = null
	_player = null
	restored.emit()

func _restore_rig() -> void:
	if _rig != null and is_instance_valid(_rig):
		_rig.process_mode = _rig_prev_mode
	_rig = null

static func _is_under(node: Node, ancestor: Node) -> bool:
	if node == null or ancestor == null:
		return false
	var n: Node = node
	while n != null:
		if n == ancestor:
			return true
		n = n.get_parent()
	return false

func engage_look(speaker: Node3D, player: Node3D = null) -> void:
	if speaker == null or not is_instance_valid(speaker):
		return
	if player == null or not is_instance_valid(player):
		player = _find_player()
	if player == null or not is_instance_valid(player):
		return
	if _look_player != null and _look_player != player and is_instance_valid(_look_player):
		if _look_player.has_method("clear_look"):
			_look_player.call("clear_look")
	_look_speaker = speaker
	_look_player = player
	_update_player_look()

func clear_look() -> void:
	_look_speaker = null
	if _look_player != null and is_instance_valid(_look_player):
		if _look_player.has_method("clear_look"):
			_look_player.call("clear_look")
	_look_player = null

func _update_player_look() -> void:
	if _look_player == null and _look_speaker == null:
		return
	if _look_speaker == null or not is_instance_valid(_look_speaker):
		clear_look()
		return
	if _look_player == null or not is_instance_valid(_look_player):
		_look_speaker = null
		_look_player = null
		return
	if not _look_player.has_method("look_at_point"):
		return
	_look_player.call("look_at_point", _speaker_head(), LOOK_SPEED)

func _speaker_head() -> Vector3:
	var base := _look_speaker.global_position if _look_speaker.is_inside_tree() else _look_speaker.position
	return base + Vector3.UP * SPEAKER_HEAD_HEIGHT

func _ensure_camera() -> void:
	if _cam != null and is_instance_valid(_cam):
		return
	_cam = Camera3D.new()
	_cam.name = "DialogueShot"
	_cam.near = 0.05
	_cam.far = 400.0
	_cam.fov = SHOT_FOV
	add_child(_cam)

## Soft far-background focus, built on Godot's CameraAttributesPractical. Only the
## dialogue camera ever gets these attributes; the gameplay camera is left untouched.
static func dof_attributes() -> CameraAttributesPractical:
	var a := CameraAttributesPractical.new()
	a.dof_blur_near_enabled = false
	a.dof_blur_far_enabled = true
	a.dof_blur_far_distance = DOF_FAR_DISTANCE
	a.dof_blur_far_transition = DOF_FAR_TRANSITION
	a.dof_blur_amount = DOF_AMOUNT
	return a

func _apply_dof() -> void:
	if _cam == null or not is_instance_valid(_cam):
		return
	if not DOF_ENABLED:
		_cam.attributes = null
		return
	if _dof == null:
		_dof = dof_attributes()
	_cam.attributes = _dof

func _ensure_fill() -> void:
	if _fill != null and is_instance_valid(_fill):
		return
	_fill = OmniLight3D.new()
	_fill.name = "SpeakerFill"
	_fill.add_to_group(FILL_LIGHT_GROUP)
	_fill.light_color = FILL_COLOR
	_fill.light_energy = 0.0
	_fill.light_specular = FILL_SPECULAR
	_fill.omni_range = FILL_RANGE
	_fill.omni_attenuation = 1.0
	_fill.shadow_enabled = false
	add_child(_fill)

func _remove_fill() -> void:
	if _fill != null and is_instance_valid(_fill):
		_fill.light_energy = 0.0
		_fill.remove_from_group(FILL_LIGHT_GROUP)
		_fill.queue_free()
	_fill = null

func _update_fill(strength: float) -> void:
	if _fill == null or not is_instance_valid(_fill):
		return
	var s := clampf(strength, 0.0, 1.0)
	_fill.light_energy = FILL_ENERGY * s
	_fill.visible = s > 0.001
	if _speaker != null and is_instance_valid(_speaker):
		var pos := _fill_position()
		if _fill.is_inside_tree():
			_fill.global_position = pos
		else:
			_fill.position = pos

func _fill_position() -> Vector3:
	var face := _speaker.global_position + Vector3.UP * FILL_FACE_HEIGHT
	var to_cam := Vector3.ZERO
	if _cam != null and is_instance_valid(_cam):
		to_cam = _cam.global_position - face
		to_cam.y = 0.0
	if to_cam.length_squared() < 0.0001:
		to_cam = -_speaker.global_transform.basis.z
		to_cam.y = 0.0
	if to_cam.length_squared() > 0.0001:
		to_cam = to_cam.normalized()
	else:
		to_cam = Vector3.BACK
	return _above_ground(face + to_cam * FILL_OFFSET + Vector3.UP * FILL_UP)

func _find_player() -> Node3D:
	if not is_inside_tree():
		return null
	var p := get_tree().get_first_node_in_group("player")
	if p is Node3D:
		return p as Node3D
	var n := get_tree().root.find_child("Player", true, false)
	if n is Node3D:
		return n as Node3D
	return null

static func _ease(k: float) -> float:
	return k * k * (3.0 - 2.0 * k)

static func _blend(a: Transform3D, b: Transform3D, t: float) -> Transform3D:
	var qa := a.basis.orthonormalized().get_rotation_quaternion()
	var qb := b.basis.orthonormalized().get_rotation_quaternion()
	var q := qa.slerp(qb, t)
	var origin := a.origin.lerp(b.origin, t)
	return Transform3D(Basis(q), origin)

func _plan_shot(speaker: Node3D, player: Node3D) -> Transform3D:
	var p := player.global_position
	var s := speaker.global_position
	var player_focus := p + Vector3.UP * PLAYER_EYE_HEIGHT
	var player_head := p + Vector3.UP * PLAYER_HEAD_HEIGHT
	var speaker_head := s + Vector3.UP * SPEAKER_HEAD_HEIGHT
	var axis := speaker_head - player_head
	axis.y = 0.0
	var span := axis.length()
	if span < 0.05:
		var facing := -speaker.global_transform.basis.z
		facing.y = 0.0
		axis = facing if facing.length() > 0.05 else Vector3.BACK
		span = 2.0
	axis = axis.normalized()
	var right := axis.cross(Vector3.UP).normalized()
	var look_base := p + axis * (span * LOOK_WEIGHT)
	var look := Vector3(look_base.x, speaker_head.y - LOOK_DROP, look_base.z)
	var ex := _exclusions(player, speaker)
	var first_blocked := Vector3.INF
	# Pass 1: full-distance shot on either shoulder; an unobstructed candidate wins.
	for side_v in [1.0, -1.0]:
		var desired := _shoulder_point(player_focus, axis, right, float(side_v), 1.0)
		var cand := _resolve(look, desired, ex)
		if cand.distance_to(desired) > 0.01:
			if first_blocked == Vector3.INF:
				first_blocked = cand
			continue
		if _candidate_ok(cand, look, speaker_head, player_head, ex):
			return _look_transform(cand, look)
	# Pass 2: move closer to the player until the shot clears walls.
	for scale_v in CLOSE_SCALES:
		var scale := float(scale_v)
		if scale >= 1.0:
			continue
		for side_v in [1.0, -1.0]:
			var desired := _shoulder_point(player_focus, axis, right, float(side_v), scale)
			var cand := _resolve(look, desired, ex)
			if _candidate_ok(cand, look, speaker_head, player_head, ex):
				return _look_transform(cand, look)
	if first_blocked != Vector3.INF and first_blocked.distance_to(look) >= MIN_FOCUS_DISTANCE:
		return _look_transform(first_blocked, look)
	var fallback := _above_ground(player_focus - axis * CAMERA_BACK + Vector3.UP * CAM_RAISE)
	return _look_transform(fallback, look)

func _candidate_ok(cand: Vector3, look: Vector3, speaker_head: Vector3, player_head: Vector3, ex: Array[RID]) -> bool:
	if cand.distance_to(look) < MIN_FOCUS_DISTANCE:
		return false
	if not _sphere_clear(cand, ex):
		return false
	return _point_segment_distance(player_head, cand, speaker_head) >= HEAD_CLEARANCE

func _shoulder_point(player_focus: Vector3, axis: Vector3, right: Vector3, side: float, scale: float) -> Vector3:
	var desired := player_focus - axis * (CAMERA_BACK * scale) + right * (CAMERA_SIDE * scale * side) + Vector3.UP * CAM_RAISE
	return _above_ground(desired)

static func _point_segment_distance(point: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq < 0.000001:
		return point.distance_to(a)
	var t := clampf((point - a).dot(ab) / len_sq, 0.0, 1.0)
	return point.distance_to(a + ab * t)

func _resolve(look: Vector3, desired: Vector3, ex: Array[RID]) -> Vector3:
	var dist := look.distance_to(desired)
	if dist < 0.01 or not is_inside_tree():
		return desired
	var space := get_world_3d().direct_space_state
	if space == null:
		return desired
	var dir := (desired - look) / dist
	var q := PhysicsRayQueryParameters3D.create(look, desired, WORLD_MASK, ex)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return desired
	var pos: Vector3 = hit.get("position", desired)
	var hd := look.distance_to(pos) - CAM_MARGIN
	hd = maxf(MIN_FOCUS_DISTANCE, minf(dist, hd))
	return look + dir * hd

func _sphere_clear(at: Vector3, ex: Array[RID]) -> bool:
	if not is_inside_tree():
		return true
	var space := get_world_3d().direct_space_state
	if space == null:
		return true
	var shape := SphereShape3D.new()
	shape.radius = CAM_RADIUS
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.collision_mask = WORLD_MASK
	q.exclude = ex
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.transform = Transform3D(Basis.IDENTITY, at)
	return space.intersect_shape(q, 1).is_empty()

func _above_ground(pos: Vector3) -> Vector3:
	var t := _terrain()
	if t == null or t.data == null:
		return pos
	var h: float = t.data.get_height(Vector3(pos.x, 0.0, pos.z))
	if is_finite(h) and pos.y < h + MIN_GROUND_CLEAR:
		pos.y = h + MIN_GROUND_CLEAR
	return pos

func _terrain() -> Terrain3D:
	if not is_inside_tree():
		return null
	var scene := get_tree().current_scene
	if scene != null:
		var t := scene.get_node_or_null("Terrain") as Terrain3D
		if t != null:
			return t
	if _player != null and is_instance_valid(_player) and _player.get_parent() != null:
		return _player.get_parent().get_node_or_null("Terrain") as Terrain3D
	return null

func _exclusions(player: Node3D, speaker: Node3D) -> Array[RID]:
	var rids: Array[RID] = []
	_collect_rids(player, rids)
	if speaker != player:
		_collect_rids(speaker, rids)
	return rids

func _collect_rids(node: Node, out: Array[RID]) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node is CollisionObject3D:
		var rid := (node as CollisionObject3D).get_rid()
		if not out.has(rid):
			out.append(rid)
	for c in node.find_children("*", "CollisionObject3D", true, false):
		if c is CollisionObject3D:
			var r := (c as CollisionObject3D).get_rid()
			if not out.has(r):
				out.append(r)

func _look_transform(from: Vector3, look: Vector3) -> Transform3D:
	var t := Transform3D(Basis.IDENTITY, from)
	var dir := look - from
	if dir.length() < 0.01:
		return t
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() < 0.05:
		if dir.y >= 0.0:
			flat = Vector3.BACK
		else:
			flat = Vector3.FORWARD
	return t.looking_at(look if flat.length() >= 0.05 else from + flat, Vector3.UP)
