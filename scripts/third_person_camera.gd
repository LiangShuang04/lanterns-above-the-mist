extends Node3D

const SENSITIVITY := 0.0025
var yaw := 0.0
var pitch := deg_to_rad(20.0)
@onready var player: CharacterBody3D = get_parent()
@onready var arm: SpringArm3D = $SpringArm3D
@onready var hint_label: Label = $HUD/Hint
@onready var camera: Camera3D = $SpringArm3D/Camera3D
var shake := FastNoiseLite.new()
var t := 0.0

func _ready() -> void:
	top_level = true
	global_position = player.global_position + Vector3.UP * 1.5
	arm.add_excluded_object(player.get_rid())
	_update_rotation()
	shake.frequency = 1.6
	_style_hint()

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
	# held by someone: a tiny drift, never still (85)
	t += delta
	var amount := deg_to_rad(0.12) * (1.0 + player.velocity.length() * 0.08)
	camera.rotation = Vector3(shake.get_noise_2d(t * 60.0, 0.0), shake.get_noise_2d(0.0, t * 60.0), shake.get_noise_2d(t * 60.0, 50.0) * 0.5) * amount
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
