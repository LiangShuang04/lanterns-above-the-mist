extends Node3D
## Story 011 — lakes and rivers in the endless valleys.
## One flat water plane (built-in PlaneMesh, one draw call) at a constant world level.
## The mesh follows a target node (the player) in snapped steps on the physics step; the
## shader computes all waves, refraction, shoreline foam and the distance fade in world
## space, so the snapped movement never makes the surface swim. setup(ground) gives
## is_underwater() the real surface height and ground.origin_shift for floating-origin
## alignment: the plane sits at WORLD level WATER_LEVEL - origin_shift.y, is_underwater()
## takes a physical world position, and wave_offset keeps waves in logical space so they
## stay locked to the terrain after a shift.

const SHADER_PATH := "res://scripts/world_gen/water.gdshader"
## Constant water level in logical world Y. Below HEIGHT_OFFSET (14.0) so the flat spawn
## basin (r <= 40 m) stays dry; chosen so 5-20 % of sampled columns are below it (see
## REPORT.md). Physical plane Y is WATER_LEVEL - ground.origin_shift.y.
const WATER_LEVEL := 13.0
const PLANE_SIZE := 640.0
const FOLLOW_SNAP := 2.0
const MESH_NAME := "WaterPlane"

var _ground: Node
var _target: Node3D
var _surface: MeshInstance3D
var _mat: ShaderMaterial
var _applied_shift := Vector3(INF, INF, INF)


func setup(ground: Node) -> void:
	_ground = ground
	_update_origin()


func follow(node: Node3D) -> void:
	_target = node


func water_level() -> float:
	return WATER_LEVEL


## Physical world Y of the water plane (logical level shifted by ground.origin_shift).
func world_water_level() -> float:
	var shift := _origin_shift()
	if _ground != null and _ground.has_method("logical_to_world"):
		return float((_ground.call("logical_to_world", Vector3(0.0, WATER_LEVEL, 0.0)) as Vector3).y)
	return WATER_LEVEL - shift.y


func surface() -> MeshInstance3D:
	return _surface


## pos is a physical world position (as seen by the player/camera).
func is_underwater(pos: Vector3) -> bool:
	var logical := pos
	if _ground != null and is_instance_valid(_ground) and _ground.has_method("world_to_logical"):
		logical = _ground.call("world_to_logical", pos)
	if logical.y >= WATER_LEVEL:
		return false
	if _ground != null and _ground.has_method("height_at"):
		return float(_ground.call("height_at", logical.x, logical.z)) < WATER_LEVEL
	return true


func _origin_shift() -> Vector3:
	if _ground != null and is_instance_valid(_ground) and "origin_shift" in _ground:
		return Vector3(_ground.get("origin_shift"))
	return Vector3.ZERO


func _ready() -> void:
	_surface = MeshInstance3D.new()
	_surface.name = MESH_NAME
	var plane := PlaneMesh.new()
	plane.size = Vector2(PLANE_SIZE, PLANE_SIZE)
	_surface.mesh = plane
	_mat = ShaderMaterial.new()
	_mat.shader = load(SHADER_PATH)
	_surface.material_override = _mat
	_surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_surface)
	_update_origin()
	_surface.global_position = Vector3(0.0, world_water_level(), 0.0)


## Keep the plane height and the shader's wave offset in step with ground.origin_shift.
func _update_origin() -> void:
	if _mat != null and _surface != null:
		var shift := _origin_shift()
		if shift != _applied_shift:
			_applied_shift = shift
			_mat.set_shader_parameter("wave_offset", Vector2(shift.x, shift.z))
		_surface.global_position.y = world_water_level()


func _physics_process(_delta: float) -> void:
	_update_origin()
	if _surface == null:
		return
	var level_y := world_water_level()
	if _target == null or not is_instance_valid(_target):
		if not is_equal_approx(_surface.global_position.y, level_y):
			_surface.global_position.y = level_y
		return
	var tp := _target.global_position
	var snapped := Vector3(
		roundf(tp.x / FOLLOW_SNAP) * FOLLOW_SNAP,
		level_y,
		roundf(tp.z / FOLLOW_SNAP) * FOLLOW_SNAP)
	if _surface.global_position != snapped:
		_surface.global_position = snapped