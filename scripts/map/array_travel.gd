class_name ArrayTravel
extends Node3D
## Scripted spirit-array travel cinematic. Reuses the character team's sword flight
## (player.flight, scripts/character/sword_flight.gd): the real player mounts on their
## own jade blade with its flight pose and trail, while this node moves them along a
## high arc with a temporary chase camera. Owned by FastTravel.

signal finished(skipped: bool)

const PATH_STEPS := 96
const CLEARANCE := 5.0
const MIN_DURATION := 3.0
const MAX_DURATION := 5.0
const CAM_BACK := 4.6
const CAM_SIDE := 3.8
const CAM_UP := 2.3
const CAM_LOOK_UP := 0.75
const CAM_LOOK_AHEAD := 0.35
const CAM_TERRAIN_CLEAR := 2.2
const WIND_INTERVAL := 1.15
const WIND_EVENT := "gust"

var world: Node3D
var player: Node3D
var terrain: Terrain3D
var flying := false
var skipped := false
var duration := 4.0
var elapsed := 0.0
var start_point := Vector3.ZERO
var end_point := Vector3.ZERO
var wind_calls := 0

var flight_camera: Camera3D
var old_camera: Camera3D
var skip_layer: CanvasLayer
var skip_hint: Label

var _path := PackedVector3Array()
var _yaw := 0.0
var _pitch := 0.0
var _forward := Vector3.FORWARD
var _cam_pos := Vector3.ZERO
var _cam_look := Vector3.ZERO
var _wind_timer := 0.0
var _last_pos := Vector3.ZERO

var _invulnerable_was := false
var _player_physics := true
var _combat: Node
var _combat_physics := true
var _combat_input := true
var _interactor: Node
var _interactor_physics := true
var _rig: Node3D
var _rig_process := true
var _rig_unhandled := true
var _hidden_hud: Array = []

func setup(world_node: Node3D, who: Node3D) -> void:
	world = world_node
	player = who
	terrain = world_node.get_node_or_null("Terrain") as Terrain3D if world_node else null
	name = "ArrayTravel"
	top_level = true
	visible = false
	set_process(false)
	set_process_input(false)

func is_flying() -> bool:
	return flying

func progress() -> float:
	return clampf(elapsed / maxf(duration, 0.001), 0.0, 1.0)

# ---------------------------------------------------------------- start / finish

func start(from_pos: Vector3, to_pos: Vector3) -> bool:
	if flying or not is_instance_valid(player):
		return false
	start_point = from_pos
	end_point = to_pos
	elapsed = 0.0
	skipped = false
	wind_calls = 0
	_last_pos = from_pos
	_build_path()
	_end_own_flight()
	_take_control()
	_mount_own_flight()
	_hide_hud()
	_build_skip_hint()
	flying = true
	visible = true
	add_to_group("ui_screen")
	set_process(true)
	set_process_input(true)
	_update_pose(0.0, 0.0)
	_wind_timer = WIND_INTERVAL
	_play_wind()
	return true

func skip() -> void:
	if not flying:
		return
	skipped = true
	_finish(true)

func advance(delta: float) -> void:
	if not flying:
		return
	elapsed += maxf(delta, 0.0)
	var t := clampf(elapsed / maxf(duration, 0.001), 0.0, 1.0)
	_update_pose(delta, t)
	_wind_timer -= delta
	if _wind_timer <= 0.0 and t < 1.0:
		_wind_timer += WIND_INTERVAL
		_play_wind()
	if elapsed >= duration:
		_finish(false)

func _process(delta: float) -> void:
	advance(delta)

func _input(event: InputEvent) -> void:
	if not flying:
		return
	if event is InputEventMouseButton:
		# Block attack / plunge clicks while the cinematic owns the player.
		get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	var code := key.keycode if key.keycode != KEY_NONE else key.physical_keycode
	if code == KEY_SPACE or code == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		skip()
		return
	# Every other key (including fly, fly_down, attack, map, pause, pack, journal,
	# quickload and world interactions) is swallowed while the travel is in progress.
	get_viewport().set_input_as_handled()

func _finish(was_skipped: bool) -> void:
	if not flying:
		return
	flying = false
	skipped = was_skipped
	elapsed = duration
	if is_instance_valid(player):
		player.global_position = end_point
		if "velocity" in player:
			player.set("velocity", Vector3.ZERO)
		_end_own_flight()
		player.reset_physics_interpolation()
	_release_control()
	_restore_hud()
	_clear_skip_hint()
	_sync_interpolation()
	if is_in_group("ui_screen"):
		remove_from_group("ui_screen")
	visible = false
	set_process(false)
	set_process_input(false)
	finished.emit(was_skipped)

## Makes the teleported player's interpolated transform current immediately so the restored
## camera rig does not lag toward the pre-flight position for a frame.
func _sync_interpolation() -> void:
	if not is_inside_tree():
		return
	var tree := get_tree()
	if tree.physics_interpolation:
		tree.physics_interpolation = false
		tree.physics_interpolation = true
	if is_instance_valid(player):
		player.reset_physics_interpolation()
		var rig := player.get_node_or_null("CameraRig") as Node3D
		if rig:
			rig.reset_physics_interpolation()

func _exit_tree() -> void:
	if flying:
		flying = false
		_end_own_flight()
		_release_control()
		_restore_hud()
		_clear_skip_hint()
		if is_in_group("ui_screen"):
			remove_from_group("ui_screen")

func _hide_hud() -> void:
	_hidden_hud.clear()
	if is_instance_valid(world):
		for raw in world.find_children("*", "CanvasLayer", true, false):
			if raw is CanvasLayer and not raw.is_in_group("ui_screen"):
				_hide_node(raw)
	if is_inside_tree():
		var hud := get_tree().get_first_node_in_group("hud")
		if hud:
			_hide_node(hud)
			for key in ["hint", "compass", "crosshair"]:
				var part = hud.get(key)
				if part is CanvasLayer or part is CanvasItem:
					_hide_node(part)

func _hide_node(n: Node) -> void:
	if n == null or not is_instance_valid(n):
		return
	if not (n is CanvasLayer or n is CanvasItem or n is Node3D):
		return
	for e in _hidden_hud:
		if e[0] == n:
			return
	_hidden_hud.append([n, bool(n.get("visible"))])
	n.set("visible", false)

func _restore_hud() -> void:
	for e in _hidden_hud:
		if is_instance_valid(e[0]):
			var node: Node = e[0]
			node.set("visible", bool(e[1]))
	_hidden_hud.clear()

func _build_skip_hint() -> void:
	skip_layer = CanvasLayer.new()
	skip_layer.name = "FlightHintLayer"
	skip_layer.layer = 8
	add_child(skip_layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	skip_layer.add_child(root)
	skip_hint = Label.new()
	skip_hint.name = "SkipHint"
	skip_hint.text = "Space: skip"
	skip_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	skip_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	skip_hint.anchor_left = 0.5
	skip_hint.anchor_right = 0.5
	skip_hint.anchor_top = 1.0
	skip_hint.anchor_bottom = 1.0
	skip_hint.offset_left = -90.0
	skip_hint.offset_right = 90.0
	skip_hint.offset_top = -58.0
	skip_hint.offset_bottom = -30.0
	skip_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var font := FontVariation.new()
	font.base_font = MapArt.serif()
	font.spacing_glyph = 1
	skip_hint.add_theme_font_override("font", font)
	skip_hint.add_theme_font_size_override("font_size", 15)
	skip_hint.add_theme_color_override("font_color", Color(0.96, 0.94, 0.86, 0.88))
	skip_hint.add_theme_color_override("font_shadow_color", Color(0.04, 0.035, 0.03, 0.75))
	skip_hint.add_theme_constant_override("shadow_offset_x", 0)
	skip_hint.add_theme_constant_override("shadow_offset_y", 1)
	skip_hint.add_theme_constant_override("shadow_outline_size", 4)
	root.add_child(skip_hint)

func _clear_skip_hint() -> void:
	if is_instance_valid(skip_layer):
		if skip_layer.get_parent():
			skip_layer.get_parent().remove_child(skip_layer)
		skip_layer.free()
	skip_layer = null
	skip_hint = null

# ---------------------------------------------------------------- path

func _build_path() -> void:
	_path.clear()
	var flat := Vector2(end_point.x - start_point.x, end_point.z - start_point.z).length()
	duration = clampf(3.2 + flat * 0.02, MIN_DURATION, MAX_DURATION)
	var peak := clampf(20.0 + flat * 0.14, 22.0, 36.0)
	var mid_x := (start_point.x + end_point.x) * 0.5
	var mid_z := (start_point.z + end_point.z) * 0.5
	var base := maxf(start_point.y, end_point.y)
	peak = maxf(peak, _terrain_y(mid_x, mid_z) + 14.0 - base)
	_path.resize(PATH_STEPS + 1)
	for i in PATH_STEPS + 1:
		var t := float(i) / float(PATH_STEPS)
		var s := t * t * (3.0 - 2.0 * t)
		var x := lerpf(start_point.x, end_point.x, s)
		var z := lerpf(start_point.z, end_point.z, s)
		var y := lerpf(start_point.y, end_point.y, t) + 4.0 * t * (1.0 - t) * peak
		if i > 0 and i < PATH_STEPS:
			var env := clampf(minf(t, 1.0 - t) / 0.12, 0.0, 1.0)
			env = env * env * (3.0 - 2.0 * env)
			var need := _terrain_y(x, z) + CLEARANCE * env
			if y < need:
				y = need
		_path[i] = Vector3(x, y, z)
	_path[0] = start_point
	_path[PATH_STEPS] = end_point
	var horizontal := Vector3(end_point.x - start_point.x, 0.0, end_point.z - start_point.z)
	if horizontal.length_squared() > 0.0001:
		_forward = horizontal.normalized()
	else:
		_forward = Vector3.FORWARD
	_yaw = atan2(-_forward.x, -_forward.z)
	_pitch = 0.0

func _sample_path(t: float) -> Vector3:
	var f := clampf(t, 0.0, 1.0) * float(PATH_STEPS)
	var i := mini(int(f), PATH_STEPS - 1)
	return _path[i].lerp(_path[i + 1], f - float(i))

func _terrain_y(x: float, z: float) -> float:
	if terrain and terrain.data:
		var g := terrain.data.get_height(Vector3(x, 0.0, z))
		if is_finite(g):
			return g
	return 0.0

# ---------------------------------------------------------------- player's own flight

func _own_flight() -> Node:
	if not is_instance_valid(player):
		return null
	var f = player.get("flight")
	if f is Node and is_instance_valid(f):
		return f
	return null

## Ends the character's sword flight cleanly before the cinematic takes over.
func _end_own_flight() -> void:
	var f := _own_flight()
	if f and bool(f.get("active")) and f.has_method("dismount"):
		f.call("dismount", "ground")

## Mounts the real player on the character's jade blade; the cinematic then drives
## the flight pose and motion itself (tick() is never called, so qi never drains).
func _mount_own_flight() -> bool:
	var f := _own_flight()
	if f and f.has_method("mount"):
		if not bool(f.get("active")):
			f.call("mount")
		if bool(f.get("active")):
			# The cinematic never calls tick(), so form would stay 0 and fit_blade()
			# would shrink the blade to 30%; show it fully formed from the first frame.
			if "form" in f:
				f.set("form", 1.0)
			if "gliding" in f:
				f.set("gliding", false)
		return bool(f.get("active"))
	return false

# ---------------------------------------------------------------- control / camera

func _take_control() -> void:
	old_camera = get_viewport().get_camera_3d() if is_inside_tree() else null
	var inv = player.get("invulnerable")
	_invulnerable_was = bool(inv) if inv != null else false
	_player_physics = player.is_physics_processing()
	player.set_physics_process(false)
	_combat = player.get_node_or_null("PlayerCombat")
	if _combat:
		_combat_physics = _combat.is_physics_processing()
		_combat_input = _combat.is_processing_input()
		_combat.set_physics_process(false)
		_combat.set_process_input(false)
	_interactor = player.get_node_or_null("Interactor")
	if _interactor:
		_interactor_physics = _interactor.is_physics_processing()
		_interactor.set_physics_process(false)
	_rig = player.get_node_or_null("CameraRig") as Node3D
	if _rig:
		_rig_process = _rig.is_processing()
		_rig_unhandled = _rig.is_processing_unhandled_input()
		_rig.set_process(false)
		_rig.set_process_unhandled_input(false)
	if is_inside_tree():
		if old_camera:
			old_camera.current = false
		flight_camera = Camera3D.new()
		flight_camera.name = "ArrayTravelCamera"
		flight_camera.fov = 58.0
		flight_camera.near = 0.05
		flight_camera.far = 500.0
		add_child(flight_camera)
		var right := _forward.cross(Vector3.UP)
		if right.length_squared() < 0.0001:
			right = Vector3.RIGHT
		flight_camera.global_position = start_point - _forward * CAM_BACK + right.normalized() * CAM_SIDE + Vector3.UP * CAM_UP
		flight_camera.current = true

func _release_control() -> void:
	if is_instance_valid(player):
		player.set("invulnerable", _invulnerable_was)
		if "velocity" in player:
			player.set("velocity", Vector3.ZERO)
		if is_instance_valid(_rig):
			_rig.global_position = end_point + Vector3.UP * 1.5
			_rig.reset_physics_interpolation()
		player.reset_physics_interpolation()
		player.set_physics_process(_player_physics)
	if is_instance_valid(_combat):
		_combat.set_physics_process(_combat_physics)
		_combat.set_process_input(_combat_input)
	if is_instance_valid(_interactor):
		_interactor.set_physics_process(_interactor_physics)
	if is_instance_valid(_rig):
		_rig.set_process(_rig_process)
		_rig.set_process_unhandled_input(_rig_unhandled)
	if is_instance_valid(old_camera):
		old_camera.current = true
		old_camera.make_current()
	if is_instance_valid(flight_camera):
		flight_camera.current = false
		if flight_camera.get_parent():
			flight_camera.get_parent().remove_child(flight_camera)
		flight_camera.free()
	flight_camera = null
	old_camera = null
	_combat = null
	_interactor = null
	_rig = null

func _play_wind() -> void:
	wind_calls += 1
	var at := Vector3.INF
	if is_instance_valid(player):
		at = player.global_position
	Game.sfx(WIND_EVENT, at)

func _update_pose(delta: float, t: float) -> void:
	var pos := _sample_path(t)
	var eps := 0.02
	var tangent := _sample_path(minf(t + eps, 1.0)) - _sample_path(maxf(t - eps, 0.0))
	var horizontal := Vector3(tangent.x, 0.0, tangent.z)
	if horizontal.length_squared() > 0.0001:
		_forward = _forward.lerp(horizontal.normalized(), 1.0 - exp(-9.0 * delta)).normalized() if delta > 0.0 else horizontal.normalized()
	var target_yaw := atan2(-_forward.x, -_forward.z)
	var target_pitch := clampf(atan2(tangent.y, maxf(Vector2(tangent.x, tangent.z).length(), 0.001)), -0.5, 0.5)
	if delta > 0.0:
		_yaw = lerp_angle(_yaw, target_yaw, 1.0 - exp(-6.0 * delta))
		_pitch = lerpf(_pitch, target_pitch, 1.0 - exp(-4.0 * delta))
	else:
		_yaw = target_yaw
		_pitch = target_pitch
	if is_instance_valid(player):
		var speed := 0.0
		if delta > 0.0:
			var vel := (pos - _last_pos) / delta
			speed = Vector2(vel.x, vel.z).length()
			if "velocity" in player:
				player.set("velocity", vel)
			if "time" in player:
				player.set("time", float(player.get("time")) + delta)
			if "state_age" in player:
				player.set("state_age", float(player.get("state_age")) + delta)
		elif "velocity" in player:
			player.set("velocity", _forward * 11.0)
		_last_pos = pos
		player.global_position = pos
		if player.get("invulnerable") != true:
			player.set("invulnerable", true)
		var model := player.get("model") as Node3D
		if model:
			model.rotation.x = _pitch * 0.5
			model.rotation.y = _yaw
			model.rotation.z = 0.0
		player.reset_physics_interpolation()
		var f := _own_flight()
		if f and "form" in f and float(f.get("form")) < 1.0:
			f.set("form", 1.0)
		if player.has_method("_animate"):
			player.call("_animate", delta, speed)
	_update_camera(pos, delta)

func _update_camera(pos: Vector3, delta: float) -> void:
	if not is_instance_valid(flight_camera):
		return
	var right := _forward.cross(Vector3.UP)
	if right.length_squared() < 0.0001:
		right = Vector3.RIGHT
	right = right.normalized()
	var cam_target := pos - _forward * CAM_BACK + right * CAM_SIDE + Vector3.UP * CAM_UP
	cam_target.x = clampf(cam_target.x, -59.0, 59.0)
	cam_target.z = clampf(cam_target.z, -59.0, 59.0)
	cam_target.y = maxf(cam_target.y, _terrain_y(cam_target.x, cam_target.z) + CAM_TERRAIN_CLEAR)
	var look_target := pos + Vector3.UP * CAM_LOOK_UP + _forward * CAM_LOOK_AHEAD
	if delta <= 0.0:
		_cam_pos = cam_target
		_cam_look = look_target
	else:
		_cam_pos = _cam_pos.lerp(cam_target, 1.0 - exp(-5.5 * delta))
		_cam_look = _cam_look.lerp(look_target, 1.0 - exp(-8.0 * delta))
	var ground := _terrain_y(_cam_pos.x, _cam_pos.z)
	if _cam_pos.y < ground + 1.6:
		_cam_pos.y = ground + 1.6
	var dir := _cam_look - _cam_pos
	if dir.length_squared() > 0.0001:
		flight_camera.global_transform = Transform3D(Basis.looking_at(dir.normalized(), Vector3.UP), _cam_pos)
	else:
		flight_camera.global_position = _cam_pos
