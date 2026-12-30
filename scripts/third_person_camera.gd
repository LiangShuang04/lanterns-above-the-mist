extends Node3D

const SENSITIVITY := 0.0025
var yaw := 0.0
var pitch := deg_to_rad(20.0)
@onready var player: CharacterBody3D = get_parent()
@onready var arm: SpringArm3D = $SpringArm3D
@onready var hint_label: Label = $HUD/Hint

func _ready() -> void:
	top_level = true
	global_position = player.global_position + Vector3.UP * 1.5
	arm.add_excluded_object(player.get_rid())
	_update_rotation()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= event.relative.x * SENSITIVITY
		pitch = clampf(pitch + event.relative.y * SENSITIVITY, deg_to_rad(-10.0), deg_to_rad(60.0))
		_update_rotation()

func _physics_process(delta: float) -> void:
	global_position = global_position.lerp(player.global_position + Vector3.UP * 1.5, 1.0 - exp(-12.0 * delta))
	_update_rotation()
	hint_label.visible = Input.mouse_mode != Input.MOUSE_MODE_CAPTURED

func _update_rotation() -> void:
	rotation = Vector3(-pitch, yaw, 0.0)

func get_yaw() -> float:
	return yaw
