extends Node3D

const SENSITIVITY := 0.0025
const WORLD_MASK := 3  # layer 1 world (terrain, ruins, props), layer 2 enemies
const MIN_DISTANCE := 0.85
const OPTIONS_PATH := "res://scripts/settings/options.gd"
var yaw := 0.0
var pitch := deg_to_rad(20.0)
var max_length := 6.7
var distance := 0.0
var excluded_rids: Array[RID] = []
var options_script = null
@onready var player: CharacterBody3D = get_parent()
@onready var arm: SpringArm3D = $SpringArm3D
@onready var hint_label: Label = $HUD/Hint
@onready var camera: Camera3D = $SpringArm3D/Camera3D

func _ready() -> void:
	top_level = true
	# moved in _process, so the engine must not interpolate it a second time
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	global_position = player.global_position + Vector3.UP * 1.5
	max_length = arm.spring_length
	distance = max_length
	arm.collision_mask = WORLD_MASK
	arm.set_process_internal(false)
	arm.set_physics_process_internal(false)
	if ResourceLoader.exists(OPTIONS_PATH):
		options_script = load(OPTIONS_PATH)
	_collect_exclusions()
	_update_rotation()
	_style_hint()

## The player and every collision object under it (interactor area, weapon models,
## ragdoll parts if parented) must never block the camera.
func _collect_exclusions() -> void:
	for rid in excluded_rids:
		arm.remove_excluded_object(rid)
	excluded_rids.clear()
	excluded_rids.append(player.get_rid())
	for node in player.find_children("*", "CollisionObject3D", true, false):
		var body := node as CollisionObject3D
		if body:
			excluded_rids.append(body.get_rid())
	for rid in excluded_rids:
		arm.add_excluded_object(rid)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_apply_look(event.relative)

func _apply_look(relative: Vector2) -> void:
	var scale := SENSITIVITY * _mouse_sensitivity()
	yaw -= relative.x * scale
	var dy := relative.y * scale
	if _invert_y():
		dy = -dy
	pitch = clampf(pitch + dy, deg_to_rad(-10.0), deg_to_rad(60.0))
	_update_rotation()

func _mouse_sensitivity() -> float:
	var value := 1.0
	var st := Game.state()
	if st and "settings" in st:
		var settings = st.get("settings")
		if settings is Dictionary:
			value = float(settings.get("mouse_sensitivity", 1.0))
	return maxf(0.0, value)

func _invert_y() -> bool:
	if options_script == null or not options_script.has_method("invert_y"):
		return false
	return bool(options_script.invert_y())

## Every rendered frame, following the player's interpolated position: physics runs at 60 Hz,
## the screen faster, and following the raw physics position made the view judder.
## No camera shake.
func _process(delta: float) -> void:
	var target := player.get_global_transform_interpolated().origin + Vector3.UP * 1.5
	global_position = global_position.lerp(target, 1.0 - exp(-12.0 * delta))
	_update_rotation()
	_resolve_camera_collision(delta)
	hint_label.visible = Input.mouse_mode != Input.MOUSE_MODE_CAPTURED

func _update_rotation() -> void:
	rotation = Vector3(-pitch, yaw, 0.0)

func get_yaw() -> float:
	return yaw

## One quiet typeface, white at 85 %, soft shadow, no box (100).
func _style_hint() -> void:
	var font := SystemFont.new()
	font.font_weight = 600
	var v := FontVariation.new()
	v.base_font = font
	v.spacing_glyph = 1
	hint_label.add_theme_font_override("font", v)
	hint_label.add_theme_font_size_override("font_size", 15)
	hint_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.85))
	hint_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.45))
	hint_label.add_theme_constant_override("shadow_outline_size", 6)
	hint_label.add_theme_constant_override("shadow_offset_x", 0)
	hint_label.add_theme_constant_override("shadow_offset_y", 1)

## Resolve after interpolation, not only at the spring arm's physics tick.
## Pulls in instantly on a hit and eases back out over ~0.3 s. If the obstacle is
## closer than MIN_DISTANCE, the player model is hidden so the camera is never
## looking through the head.
func _resolve_camera_collision(delta: float) -> void:
	_collect_exclusions()
	var space := get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = arm.shape
	query.collision_mask = WORLD_MASK
	query.exclude = excluded_rids
	query.transform = Transform3D(Basis.IDENTITY, global_position)
	query.motion = global_basis.z * max_length
	query.margin = 0.06
	var fractions := space.cast_motion(query)
	var raw := max_length * fractions[0]
	if fractions[0] <= 0.0:
		var probe := PhysicsShapeQueryParameters3D.new()
		probe.shape = arm.shape
		probe.collision_mask = WORLD_MASK
		probe.exclude = excluded_rids
		probe.transform = Transform3D(Basis.IDENTITY, global_position)
		var blocked := false
		for hit in space.intersect_shape(probe, 8):
			var collider = hit.get("collider")
			if collider is Node and (collider == player or player.is_ancestor_of(collider)):
				continue
			blocked = true
			break
		if blocked:
			raw = 0.0
		else:
			var ray := PhysicsRayQueryParameters3D.create(global_position, global_position + global_basis.z * max_length, WORLD_MASK, excluded_rids)
			var hit := space.intersect_ray(ray)
			raw = global_position.distance_to(hit.position) - 0.05 if not hit.is_empty() else max_length
	raw = clampf(raw, 0.0, max_length)
	if raw < distance:
		distance = raw
	else:
		distance = lerpf(distance, raw, 1.0 - exp(-delta / 0.1))
	camera.global_position = global_position + global_basis.z * distance
	player.model.visible = distance >= MIN_DISTANCE
