class_name HitReact
extends RefCounted
## Story 012: directional hit recoil for enemies.
## A small damped spring in the enemy's local space: a blow pushes the pose away from its
## source, the spring swings it back and it settles to rest. All numbers live in
## data/hit-reactions.json. enemy.gd calls attach(), trigger(), tick() and pose_offset();
## nothing here touches damage, attack timing, AI, loot or saves.

const DATA_PATH := "res://data/hit-reactions.json"

static var _config: Dictionary = {}
static var _loaded := false

var recoil := Vector3.ZERO
var velocity := Vector3.ZERO
var strength_scale := 1.0
var material := "flesh"
var active := false
var last_impulse := 0.0

static func config() -> Dictionary:
	if not _loaded:
		_loaded = true
		if FileAccess.file_exists(DATA_PATH):
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
			if parsed is Dictionary:
				_config = parsed as Dictionary
	return _config

static func reset_config() -> void:
	_loaded = false
	_config = {}

static func valid_materials() -> Array:
	var raw: Variant = config().get("valid_materials", ["flesh", "cloth", "stone", "metal", "wood"])
	return raw if raw is Array else ["flesh", "cloth", "stone", "metal", "wood"]

static func material_for(enemy_id: String, data: Dictionary = {}, faction := "") -> String:
	var valid := valid_materials()
	var explicit := str(data.get("material", ""))
	if explicit != "" and explicit in valid:
		return explicit
	var table: Variant = config().get("materials", {})
	if table is Dictionary and (table as Dictionary).has(enemy_id):
		var mapped := str((table as Dictionary)[enemy_id])
		if mapped in valid:
			return mapped
	var fallbacks: Variant = config().get("faction_materials", {})
	if fallbacks is Dictionary and (fallbacks as Dictionary).has(faction):
		var fallback := str((fallbacks as Dictionary)[faction])
		if fallback in valid:
			return fallback
	var unknown := str(config().get("default_material", "flesh"))
	return unknown if unknown in valid else "flesh"

static func attach(host: Node) -> HitReact:
	var react := HitReact.new()
	var data: Dictionary = {}
	var raw_data: Variant = host.get("data")
	if raw_data is Dictionary:
		data = raw_data as Dictionary
	var enemy_id := str(host.get("enemy_id"))
	var faction := str(host.get("faction"))
	var elite: Dictionary = {}
	var raw_elite: Variant = host.get("elite")
	if raw_elite is Dictionary:
		elite = raw_elite as Dictionary
	react.material = material_for(enemy_id, data, faction)
	host.set_meta("material", react.material)
	var cfg := config()
	var body: Dictionary = {}
	var raw_body: Variant = data.get("body", {})
	if raw_body is Dictionary:
		body = raw_body as Dictionary
	var build := str(body.get("build", "humanoid"))
	var build_scales: Variant = cfg.get("build_scale", {})
	var scale := float(cfg.get("default_scale", 1.0))
	if build_scales is Dictionary and (build_scales as Dictionary).has(build):
		scale = float((build_scales as Dictionary)[build])
	var height := maxf(float(body.get("height", cfg.get("height_reference", 1.8))), 0.1)
	scale *= clampf(float(cfg.get("height_reference", 1.8)) / height, float(cfg.get("height_scale_min", 0.45)), float(cfg.get("height_scale_max", 1.25)))
	var enemy_scales: Variant = cfg.get("enemy_scale", {})
	if enemy_scales is Dictionary and (enemy_scales as Dictionary).has(enemy_id):
		scale *= float((enemy_scales as Dictionary)[enemy_id])
	if not elite.is_empty():
		scale *= float(cfg.get("elite_multiplier", 0.6))
	var boss := false
	if host.has_method("is_boss_enemy"):
		boss = bool(host.call("is_boss_enemy"))
	if boss:
		scale *= float(cfg.get("boss_multiplier", 0.45))
	react.strength_scale = clampf(scale, 0.0, float(cfg.get("max_scale", 1.6)))
	return react

func in_range(host: Node3D) -> bool:
	if not is_instance_valid(host):
		return false
	var target: Variant = host.get("player")
	if target is Node3D and is_instance_valid(target):
		var cutoff := float(config().get("distance_cutoff", 45.0))
		var here := host.global_position if host.is_inside_tree() else host.position
		if here.distance_squared_to((target as Node3D).global_position) > cutoff * cutoff:
			return false
	return true

func trigger(host: Node3D, damage: float, from: Vector3, force: Vector3, weak_hit: bool) -> bool:
	if damage <= 0.0 or not in_range(host):
		return false
	var cfg := config()
	var force_length := force.length()
	var world_dir := Vector3(force.x, 0.0, force.z)
	if world_dir.length_squared() < 0.000001:
		var here := host.global_position if host.is_inside_tree() else host.position
		world_dir = here - from
		world_dir.y = 0.0
	if world_dir.length_squared() < 0.000001:
		return false
	world_dir = world_dir.normalized()
	var local_dir := world_dir
	var model: Variant = host.get("model")
	if model is Node3D:
		var model_basis := (model as Node3D).global_basis.orthonormalized()
		local_dir = model_basis.inverse() * world_dir
		local_dir.y = 0.0
		if local_dir.length_squared() < 0.000001:
			return false
		local_dir = local_dir.normalized()
	var amount := float(cfg.get("base_strength", 0.35)) + minf(force_length, float(cfg.get("max_force", 8.0))) * float(cfg.get("force_scale", 0.22))
	if force_length >= float(cfg.get("heavy_force", 2.0)):
		amount *= float(cfg.get("heavy_multiplier", 1.35))
	if weak_hit:
		amount *= float(cfg.get("weak_point_multiplier", 1.6))
	amount *= strength_scale
	if amount <= 0.0:
		return false
	var max_angle := deg_to_rad(float(cfg.get("max_angle_deg", 14.0)))
	var angle := clampf(amount * float(cfg.get("degrees_per_unit", 12.0)) * PI / 180.0, 0.0, max_angle)
	if angle <= 0.0:
		return false
	# Local push: top of the body leans toward local +Z on a front hit (pitch around +X)
	# and toward local +X on a left hit (negative roll around +Z).
	var push := Vector3(local_dir.z, 0.0, -local_dir.x) * angle
	recoil += push
	velocity += push * float(cfg.get("kick_velocity", 4.0))
	var limit := max_angle * float(cfg.get("accumulate_limit", 1.25))
	if recoil.length() > limit:
		recoil = recoil.normalized() * limit
	last_impulse = angle
	active = true
	return true

func tick(host: Node3D, delta: float) -> void:
	if not active:
		return
	if not in_range(host):
		reset()
		return
	var cfg := config()
	var stiffness := float(cfg.get("stiffness", 150.0))
	var damping := float(cfg.get("damping", 14.0))
	var max_step := maxf(float(cfg.get("max_step", 0.02)), 0.001)
	var remaining := minf(delta, float(cfg.get("max_delta", 0.25)))
	var rest := float(cfg.get("rest_epsilon", 0.0005))
	while remaining > 0.0:
		var step := minf(remaining, max_step)
		velocity += (-recoil * stiffness - velocity * damping) * step
		recoil += velocity * step
		remaining -= step
	if recoil.length_squared() <= rest * rest and velocity.length_squared() <= rest * rest:
		recoil = Vector3.ZERO
		velocity = Vector3.ZERO
		active = false

func reset() -> void:
	recoil = Vector3.ZERO
	velocity = Vector3.ZERO
	active = false

func pose_offset(key: String) -> Vector3:
	if not active or recoil.length_squared() <= 0.0:
		return Vector3.ZERO
	var weights: Variant = config().get("part_weights", {})
	if weights is Dictionary and (weights as Dictionary).has(key):
		return recoil * float((weights as Dictionary)[key])
	return Vector3.ZERO
