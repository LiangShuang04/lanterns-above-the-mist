extends Node3D
## Story 011 — lakes and rivers in the endless valleys.
## One flat water plane (built-in PlaneMesh, one draw call) at a constant world level.
## The mesh follows a target node (the player) in snapped steps on the physics step; the
## shader computes all waves, refraction, shoreline foam and the distance fade in world
## space, so the snapped movement never makes the surface swim. setup(ground) gives
## is_underwater() the real surface height; without it, is_underwater() falls back to the
## level alone. NOTE: the level is world Y; if ground.origin_shift ever shifts in Y, the
## plane must be offset by the same amount (see REPORT.md).

const SHADER_PATH := "res://scripts/world_gen/water.gdshader"
## Constant water level. Below HEIGHT_OFFSET (14.0) so the flat spawn basin (r <= 40 m)
## stays dry; chosen so 5-20 % of sampled columns are below it (see REPORT.md).
const WATER_LEVEL := 13.0
const PLANE_SIZE := 640.0
const FOLLOW_SNAP := 2.0
const MESH_NAME := "WaterPlane"

var _ground: Node
var _target: Node3D
var _surface: MeshInstance3D


func setup(ground: Node) -> void:
	_ground = ground


func follow(node: Node3D) -> void:
	_target = node


func water_level() -> float:
	return WATER_LEVEL


func surface() -> MeshInstance3D:
	return _surface


func is_underwater(pos: Vector3) -> bool:
	if pos.y >= WATER_LEVEL:
		return false
	if _ground != null and _ground.has_method("height_at"):
		return float(_ground.call("height_at", pos.x, pos.z)) < WATER_LEVEL
	return true


func _ready() -> void:
	_surface = MeshInstance3D.new()
	_surface.name = MESH_NAME
	var plane := PlaneMesh.new()
	plane.size = Vector2(PLANE_SIZE, PLANE_SIZE)
	_surface.mesh = plane
	var mat := ShaderMaterial.new()
	mat.shader = load(SHADER_PATH)
	_surface.material_override = mat
	_surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_surface)
	_surface.global_position = Vector3(0.0, WATER_LEVEL, 0.0)


func _physics_process(_delta: float) -> void:
	if _target == null or _surface == null:
		return
	var tp := _target.global_position
	var snapped := Vector3(
		roundf(tp.x / FOLLOW_SNAP) * FOLLOW_SNAP,
		WATER_LEVEL,
		roundf(tp.z / FOLLOW_SNAP) * FOLLOW_SNAP)
	if _surface.global_position != snapped:
		_surface.global_position = snapped