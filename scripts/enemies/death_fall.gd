class_name DeathFall
extends RefCounted
## Story 013: a killed enemy topples away from the killing blow, settles on the terrain
## slope and rests, then enemy.gd's existing dead-state effect (sink + queue_free at 12 s)
## finishes it. The meshes fade out through GeometryInstance3D.transparency while that
## existing effect runs. Every number lives in data/death-fall.json.

const DATA_PATH := "res://data/death-fall.json"
const DEFAULTS := {
	"max_distance": 45.0,
	"topple_seconds": 0.62,
	"rest_seconds": 2.0,
	"fade_seconds": 0.85,
	"landing_fraction": 0.82,
	"bounce": 0.045,
	"skid_distance": 0.18,
	"settle_roll": 1.45,
	"ground_lift": 0.03,
	"max_slope_degrees": 38.0,
	"build_topple_scale": {"humanoid": 1.0, "quadruped": 0.9, "crawler": 0.8, "hulk": 1.18},
}

static var _config_cache: Dictionary = {}

var enemy: WastelandEnemy = null
var settings: Dictionary = {}
var direction := Vector3.FORWARD
var ground_normal := Vector3.UP
var start_position := Vector3.ZERO
var end_position := Vector3.ZERO
var final_basis := Basis.IDENTITY
var elapsed := 0.0
var topple_seconds := 0.62
var rest_seconds := 2.0
var fade_seconds := 0.85
var phase := "topple"
var finished := false
var fade_started := false
var _start_quat := Quaternion.IDENTITY
var _final_quat := Quaternion.IDENTITY
var _roll_back := Basis.IDENTITY
var _landing := 0.82
var _bounce := 0.045
var _ground_lift := 0.03
var _rest_started_at := -1.0

static func config() -> Dictionary:
	if _config_cache.is_empty():
		var loaded: Dictionary = {}
		if FileAccess.file_exists(DATA_PATH):
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
			if parsed is Dictionary:
				loaded = (parsed as Dictionary).duplicate(true)
		for key in DEFAULTS:
			if not loaded.has(key):
				loaded[key] = DEFAULTS[key]
		_config_cache = loaded
	return _config_cache

static func reset_cache() -> void:
	_config_cache = {}

## Starts the fall for a freshly killed enemy. Returns null when the enemy is beyond
## max_distance (or has no model/in-tree position), leaving the old dead-state code in charge.
static func start(target: WastelandEnemy, from: Vector3) -> DeathFall:
	if target == null or not is_instance_valid(target) or target.model == null:
		return null
	if not target.is_inside_tree():
		return null
	var cfg := config()
	var max_distance := maxf(float(cfg.get("max_distance", 45.0)), 0.0)
	if is_instance_valid(target.player) and target.global_position.distance_to(target.player.global_position) > max_distance:
		return null
	var fall := DeathFall.new()
	fall.enemy = target
	fall.settings = cfg
	fall._landing = clampf(float(cfg.get("landing_fraction", 0.82)), 0.5, 1.0)
	fall._bounce = maxf(float(cfg.get("bounce", 0.045)), 0.0)
	fall._ground_lift = float(cfg.get("ground_lift", 0.03))
	fall.rest_seconds = maxf(float(cfg.get("rest_seconds", 2.0)), 0.0)
	fall.fade_seconds = maxf(float(cfg.get("fade_seconds", 0.85)), 0.0)
	var roll := float(cfg.get("settle_roll", 1.45))
	var body: Dictionary = target.data.get("body", {}) if target.data.get("body") is Dictionary else {}
	var build := str(body.get("build", ""))
	var build_scales: Variant = cfg.get("build_topple_scale", {})
	var topple_scale := float((build_scales as Dictionary).get(build, 1.0)) if build_scales is Dictionary else 1.0
	fall.topple_seconds = maxf(float(cfg.get("topple_seconds", 0.62)) * maxf(topple_scale, 0.1), 0.05)
	fall.direction = _away_direction(target, from)
	var model_scale := target.model.transform.basis.get_scale()
	var scale := maxf((absf(model_scale.x) + absf(model_scale.y) + absf(model_scale.z)) / 3.0, 0.001)
	var bounds := _model_bounds(target)
	var local_center := (bounds.position + bounds.size * 0.5) * scale
	var extents := bounds.size * scale
	var terrain := _find_terrain(target)
	var max_slope := float(cfg.get("max_slope_degrees", 38.0))
	var skid := maxf(float(cfg.get("skid_distance", 0.18)), 0.0)
	var feet := Vector3(target.global_position.x + fall.direction.x * skid, 0.0, target.global_position.z + fall.direction.z * skid)
	var reach := maxf(extents.y, maxf(extents.x, extents.z))
	var sample := Vector3(feet.x + fall.direction.x * reach * 0.5, 0.0, feet.z + fall.direction.z * reach * 0.5)
	var normal := _clamp_slope(_terrain_normal(terrain, sample, Vector3.UP), max_slope)
	var basis := _fall_basis(bounds, scale, fall.direction, normal)
	var offset := basis * local_center
	var center := Vector3(feet.x + offset.x, 0.0, feet.z + offset.z)
	normal = _clamp_slope(_terrain_normal(terrain, center, normal), max_slope)
	basis = _fall_basis(bounds, scale, fall.direction, normal)
	var corners: Array[Vector3] = []
	for bx in [bounds.position.x, bounds.end.x]:
		for by in [bounds.position.y, bounds.end.y]:
			for bz in [bounds.position.z, bounds.end.z]:
				corners.append(basis * (Vector3(float(bx), float(by), float(bz)) * scale))
	var lowest_offset := INF
	for corner in corners:
		lowest_offset = minf(lowest_offset, corner.y)
	var root_y := target.global_position.y - lowest_offset + fall._ground_lift
	if terrain != null and terrain.data != null:
		var needed := -INF
		for corner in corners:
			var ground := _terrain_height(terrain, Vector3(feet.x + corner.x, 0.0, feet.z + corner.z), target.global_position.y)
			needed = maxf(needed, fall._ground_lift + ground - corner.y)
		if needed > -INF:
			root_y = needed
	var root_rotation := target.global_basis.orthonormalized()
	var model_rotation := target.model.transform.basis.orthonormalized()
	fall._start_quat = (root_rotation * model_rotation).get_rotation_quaternion()
	fall._final_quat = basis.get_rotation_quaternion()
	fall._roll_back = Basis(Vector3(0, 0, 1), -roll)
	fall.final_basis = basis
	fall.ground_normal = normal
	fall.start_position = target.global_position
	fall.end_position = Vector3(feet.x, root_y, feet.z)
	var model_xform := target.model.transform
	target.model.transform = Transform3D(Basis(Vector3(0, 0, 1), roll) * Basis.from_scale(model_scale), model_xform.origin)
	target.global_basis = Basis(fall._start_quat) * fall._roll_back
	target.global_position = fall.start_position
	return fall

## Advances the fall; returns true while the fall owns the corpse pose. Once it returns
## false the existing dead branch in enemy.gd takes over (sink + queue_free) and the
## fade tween started here finishes the visuals.
func tick(delta: float) -> bool:
	if finished or enemy == null or not is_instance_valid(enemy):
		return false
	elapsed += delta
	if phase == "topple":
		var u := clampf(elapsed / maxf(topple_seconds, 0.001), 0.0, 1.0)
		_apply_pose(_fall_curve(u))
		if u >= 1.0:
			phase = "rest"
			_rest_started_at = elapsed
		return true
	if phase == "rest":
		if elapsed - _rest_started_at >= rest_seconds:
			phase = "finished"
			finished = true
			_start_fade()
			return false
		return true
	return false

func _apply_pose(fraction: float) -> void:
	if enemy == null or not is_instance_valid(enemy):
		return
	var f := clampf(fraction, 0.0, 1.0)
	var quat := _start_quat.slerp(_final_quat, f)
	enemy.global_basis = Basis(quat) * _roll_back
	enemy.global_position = start_position.lerp(end_position, f)

func _fall_curve(u: float) -> float:
	if u < _landing:
		var k := u / _landing
		return k * k
	var k2 := clampf((u - _landing) / maxf(1.0 - _landing, 0.001), 0.0, 1.0)
	return 1.0 - _bounce * sin(k2 * PI) * (1.0 - k2)

func _start_fade() -> void:
	if fade_started:
		return
	fade_started = true
	if enemy == null or not is_instance_valid(enemy) or not enemy.is_inside_tree():
		return
	var meshes: Array[GeometryInstance3D] = []
	for visual in enemy.visuals:
		if is_instance_valid(visual):
			meshes.append(visual)
	if meshes.is_empty() and enemy.model != null:
		for node in enemy.model.find_children("*", "MeshInstance3D", true, false):
			if node is GeometryInstance3D:
				meshes.append(node as GeometryInstance3D)
	if fade_seconds <= 0.0:
		for mesh in meshes:
			mesh.transparency = 1.0
		enemy.visible = false
		return
	for mesh in meshes:
		mesh.transparency = 0.0
	var tween := enemy.create_tween()
	tween.set_parallel(true)
	for mesh in meshes:
		tween.tween_property(mesh, "transparency", 1.0, fade_seconds).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.set_parallel(false)
	tween.tween_callback(func() -> void:
		if is_instance_valid(enemy):
			enemy.visible = false)

static func _away_direction(target: WastelandEnemy, from: Vector3) -> Vector3:
	var away := Vector3.ZERO
	if from.is_finite():
		away = target.global_position - from
		away.y = 0.0
	if away.length_squared() < 0.0001 and is_instance_valid(target.player):
		away = target.global_position - target.player.global_position
		away.y = 0.0
	if away.length_squared() < 0.0001:
		away = target.model.global_transform.basis.z
		away.y = 0.0
	if away.length_squared() < 0.0001:
		away = Vector3.BACK
	return away.normalized()

static func _fall_basis(bounds: AABB, scale: float, away: Vector3, normal: Vector3) -> Basis:
	var tangent := away - normal * away.dot(normal)
	if tangent.length_squared() < 0.0001:
		tangent = normal.cross(Vector3.RIGHT)
		if tangent.length_squared() < 0.0001:
			tangent = normal.cross(Vector3.FORWARD)
	tangent = tangent.normalized()
	var across := normal.cross(tangent)
	var extents := bounds.size * scale
	if extents.y >= extents.x * 0.85 and extents.y >= extents.z * 0.85:
		return Basis(tangent.cross(normal), tangent, normal)
	if extents.z >= extents.x:
		return Basis(normal, tangent, across)
	return Basis(across, tangent, -normal)

static func _model_bounds(target: WastelandEnemy) -> AABB:
	var model := target.model
	var meshes: Array[MeshInstance3D] = []
	for visual in target.visuals:
		if is_instance_valid(visual):
			meshes.append(visual)
	if meshes.is_empty() and model.is_inside_tree():
		for node in model.find_children("*", "MeshInstance3D", true, false):
			if node is MeshInstance3D:
				meshes.append(node as MeshInstance3D)
	var has := false
	var result := AABB()
	var inverse := model.global_transform.affine_inverse()
	for mesh_instance in meshes:
		if mesh_instance.mesh == null or not mesh_instance.is_inside_tree():
			continue
		var local := mesh_instance.get_aabb()
		var relative: Transform3D = inverse * mesh_instance.global_transform
		for index in 8:
			var corner := relative * local.get_endpoint(index)
			if not has:
				result = AABB(corner, Vector3.ZERO)
				has = true
			else:
				result = result.expand(corner)
	if has:
		return result
	var body: Dictionary = target.data.get("body", {}) if target.data.get("body") is Dictionary else {}
	var height := float(body.get("height", 1.8))
	var radius := float(body.get("radius", 0.32))
	return AABB(Vector3(-radius, 0.0, -radius), Vector3(radius * 2.0, height, radius * 2.0))

static func _find_terrain(target: WastelandEnemy) -> Terrain3D:
	var node: Node = target
	while node != null:
		if node is Terrain3D:
			return node as Terrain3D
		var terrain := node.get_node_or_null("Terrain") as Terrain3D
		if terrain != null:
			return terrain
		node = node.get_parent()
	return null

static func _terrain_height(terrain: Terrain3D, at: Vector3, fallback: float) -> float:
	if terrain == null or terrain.data == null or not terrain.data.has_method("get_height"):
		return fallback
	var value: Variant = terrain.data.get_height(Vector3(at.x, 0.0, at.z))
	if value is float or value is int:
		return float(value)
	return fallback

static func _terrain_normal(terrain: Terrain3D, at: Vector3, fallback: Vector3) -> Vector3:
	if terrain != null and terrain.data != null:
		var xz := Vector3(at.x, 0.0, at.z)
		if terrain.data.has_method("get_normal"):
			var value: Variant = terrain.data.get_normal(xz)
			if value is Vector3 and (value as Vector3).is_finite() and (value as Vector3).length_squared() > 0.25:
				var normal := (value as Vector3).normalized()
				return -normal if normal.y < 0.0 else normal
		if terrain.data.has_method("get_height"):
			var h := 0.5
			var hl := _terrain_height(terrain, xz + Vector3(-h, 0.0, 0.0), 0.0)
			var hr := _terrain_height(terrain, xz + Vector3(h, 0.0, 0.0), 0.0)
			var hu := _terrain_height(terrain, xz + Vector3(0.0, 0.0, -h), 0.0)
			var hd := _terrain_height(terrain, xz + Vector3(0.0, 0.0, h), 0.0)
			var sampled := Vector3((hl - hr) / (2.0 * h), 1.0, (hu - hd) / (2.0 * h))
			if sampled.length_squared() > 0.25:
				return sampled.normalized()
	return fallback

static func _clamp_slope(normal: Vector3, max_degrees: float) -> Vector3:
	var n := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	if n.y < 0.0:
		n = -n
	var min_y := cos(deg_to_rad(clampf(max_degrees, 1.0, 85.0)))
	if n.y >= min_y:
		return n
	var horizontal := Vector3(n.x, 0.0, n.z)
	if horizontal.length_squared() < 0.0001:
		return Vector3.UP
	horizontal = horizontal.normalized()
	return (horizontal * sqrt(maxf(1.0 - min_y * min_y, 0.0)) + Vector3.UP * min_y).normalized()
