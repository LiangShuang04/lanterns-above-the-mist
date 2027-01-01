extends RefCounted
## Story 014/015: family attack motions. Key poses and per-frame hand targets live in
## data/attack_motion/_<family>.json (shared by the family) and optionally
## data/attack_motion/<weapon_id>.json (overrides one family member). See
## scripts/weapons/ATTACK_MOTION.md for the frozen schema.
## Spear thrusts point the shaft forward, right hand at the rear grip and the
## left hand on the shaft by two-bone IK.

const DATA_ROOT := "res://data/attack_motion"
const MOVESETS_PATH := "res://data/movesets.json"
const DESIGNS_PATH := "res://data/weapon_designs.json"
const IK = preload("res://scripts/character/limb_ik.gd")
const FAMILY := "spear"
const HELD_SCALE := 1.1
const IK_SLACK := 0.985
const MIN_LEFT_GRIP := 0.12
const DEFAULT_SECOND_GRIP := 0.4
const BISECT_STEPS := 12

## Directory holding _<family>.json and optional <weapon_id>.json files.
## Tests/tools may point it at another folder (e.g. user://); call reload() after.
static var data_root := DATA_ROOT
static var _family_cache: Dictionary = {}
static var _weapon_cache: Dictionary = {}
static var _movesets: Dictionary = {}
static var _designs: Dictionary = {}
static var _loaded := false

## Clear the cached data files (call after changing data_root).
static func reload_data() -> void:
	_family_cache.clear()
	_weapon_cache.clear()
	_movesets = {}
	_designs = {}
	_loaded = false
	_ensure_loaded()

static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_movesets = _load_json(MOVESETS_PATH)
	_designs = _load_json(DESIGNS_PATH)

static func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		return parsed as Dictionary
	return {}

static func _equipped_id(player: Node) -> String:
	if player == null:
		return ""
	var item: Variant = Game.inventory().equipped_item("weapon")
	if item is Dictionary:
		return str((item as Dictionary).get("id", ""))
	return ""

static func _design_for(player: Node) -> Dictionary:
	_ensure_loaded()
	var id := _equipped_id(player)
	if id.is_empty():
		return {}
	var design: Variant = _designs.get(id, {})
	if design is Dictionary:
		return design as Dictionary
	return {}

static func _second_grip(player: Node) -> float:
	var design := _design_for(player)
	var raw: Variant = design.get("second_grip", DEFAULT_SECOND_GRIP)
	if raw is Array:
		var arr := raw as Array
		if arr.size() >= 2:
			return float(arr[1])
		return DEFAULT_SECOND_GRIP
	if raw == null:
		return DEFAULT_SECOND_GRIP
	return float(raw)

static func _length(player: Node) -> float:
	var design := _design_for(player)
	return float(design.get("length", 1.4))

static func _grip_length(player: Node) -> float:
	var design := _design_for(player)
	return float(design.get("grip_length", 0.2))

static func _vec3(value: Variant, fallback := Vector3.ZERO) -> Vector3:
	if value is Array:
		var arr := value as Array
		if arr.size() >= 3:
			return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
		if arr.size() == 2:
			return Vector3(float(arr[0]), float(arr[1]), 0.0)
		if arr.size() == 1:
			return Vector3(float(arr[0]), 0.0, 0.0)
	elif value is Vector3:
		return value as Vector3
	return fallback

static func _model(player: Node) -> Node3D:
	if player == null:
		return null
	var model: Variant = player.get("model")
	if model is Node3D:
		return model as Node3D
	if player is Node3D:
		return (player as Node3D).get_node_or_null("Model") as Node3D
	return null

static func _palm(player: Node, side: String) -> Node3D:
	if player == null:
		return null
	if player.has_method("get_hand"):
		var palm: Variant = player.call("get_hand", side)
		if palm is Node3D:
			return palm as Node3D
	var parts: Variant = player.get("parts")
	if parts is Dictionary:
		var hand: Variant = (parts as Dictionary).get("hand_" + side)
		if hand is Node3D:
			return (hand as Node3D).get_node_or_null("PalmGrip") as Node3D
	return null

static func _attack_kind(player: Node) -> String:
	if player == null:
		return ""
	var kind := str(player.get("attack_kind"))
	if kind != "light" and kind != "heavy":
		return ""
	return kind

static func _family_of(weapon_id: String) -> String:
	_ensure_loaded()
	if weapon_id.is_empty():
		return ""
	var moveset: Variant = _movesets.get(weapon_id, {})
	if moveset is Dictionary:
		return str((moveset as Dictionary).get("archetype", ""))
	return ""

static func _family_data(family: String) -> Dictionary:
	if family.is_empty():
		return {}
	if _family_cache.has(family):
		return _family_cache[family] as Dictionary
	var path := data_root.path_join("_%s.json" % family)
	var loaded := _load_json(path)
	_family_cache[family] = loaded
	return loaded

static func _weapon_data(weapon_id: String) -> Dictionary:
	if weapon_id.is_empty():
		return {}
	if _weapon_cache.has(weapon_id):
		return _weapon_cache[weapon_id] as Dictionary
	var path := data_root.path_join("%s.json" % weapon_id)
	var loaded: Dictionary = {}
	if FileAccess.file_exists(path):
		loaded = _load_json(path)
	_weapon_cache[weapon_id] = loaded
	return loaded

## Frozen data interface (story 015): the per-weapon file data/attack_motion/<weapon_id>.json
## wins when it has the requested kind; otherwise the family file
## data/attack_motion/_<family>.json supplies it. Returns the kind config
## {"keys": [...]} or {} when none is authored.
static func config_for(weapon_id: String, kind: String) -> Dictionary:
	_ensure_loaded()
	if weapon_id.is_empty() or kind.is_empty():
		return {}
	var override := _weapon_data(weapon_id)
	var from_weapon: Variant = override.get(kind, {})
	if from_weapon is Dictionary and not (from_weapon as Dictionary).is_empty():
		return from_weapon as Dictionary
	var family := str(override.get("family", _family_of(weapon_id)))
	var family_data := _family_data(family)
	var from_family: Variant = family_data.get(kind, {})
	if from_family is Dictionary:
		return from_family as Dictionary
	return {}

## True when the equipped weapon's moveset archetype is "spear".
static func is_spear(player: Node) -> bool:
	_ensure_loaded()
	if player == null:
		return false
	var id := _equipped_id(player)
	if not id.is_empty():
		var moveset: Variant = _movesets.get(id, {})
		if moveset is Dictionary and not (moveset as Dictionary).is_empty():
			return str((moveset as Dictionary).get("archetype", "")) == FAMILY
	if player.has_meta("combat_attack"):
		var meta: Variant = player.get_meta("combat_attack")
		if meta is Dictionary:
			return str((meta as Dictionary).get("archetype", "")) == FAMILY
	return false

static func _config(player: Node) -> Dictionary:
	_ensure_loaded()
	if not is_spear(player):
		return {}
	var kind := _attack_kind(player)
	if kind.is_empty():
		return {}
	return config_for(_equipped_id(player), kind)

static func _key_state(key: Dictionary) -> Dictionary:
	var pose_in: Variant = key.get("pose", {})
	var pose: Dictionary = {}
	if pose_in is Dictionary:
		for name in (pose_in as Dictionary):
			pose[str(name)] = _vec3((pose_in as Dictionary)[name])
	return {
		"pose": pose,
		"body_dy": float(key.get("body_dy", 0.0)),
		"r_hand": _vec3(key.get("r_hand", [0.2, 1.25, 0.2])),
		"pitch_deg": float(key.get("pitch_deg", 0.0)),
		"step_l": _vec3(key.get("step_l", [0, 0, 0])),
		"step_r": _vec3(key.get("step_r", [0, 0, 0])),
	}

static func _lerp_state(a: Dictionary, b: Dictionary, w: float) -> Dictionary:
	var pose: Dictionary = {}
	var pose_a: Dictionary = a.get("pose", {})
	var pose_b: Dictionary = b.get("pose", {})
	var names := {}
	for name in pose_a:
		names[name] = true
	for name in pose_b:
		names[name] = true
	for name in names:
		var va: Vector3 = pose_a.get(name, Vector3.ZERO)
		var vb: Vector3 = pose_b.get(name, Vector3.ZERO)
		pose[name] = va.lerp(vb, w)
	return {
		"pose": pose,
		"body_dy": lerpf(float(a.get("body_dy", 0.0)), float(b.get("body_dy", 0.0)), w),
		"r_hand": (a.get("r_hand", Vector3.ZERO) as Vector3).lerp(b.get("r_hand", Vector3.ZERO) as Vector3, w),
		"pitch_deg": lerpf(float(a.get("pitch_deg", 0.0)), float(b.get("pitch_deg", 0.0)), w),
		"step_l": (a.get("step_l", Vector3.ZERO) as Vector3).lerp(b.get("step_l", Vector3.ZERO) as Vector3, w),
		"step_r": (a.get("step_r", Vector3.ZERO) as Vector3).lerp(b.get("step_r", Vector3.ZERO) as Vector3, w),
	}

## Sample the current motion state: key times are relative to contact.
static func _sample(player: Node) -> Dictionary:
	var config := _config(player)
	if config.is_empty():
		return {}
	var keys: Variant = config.get("keys", [])
	if not (keys is Array) or (keys as Array).is_empty():
		return {}
	var list := keys as Array
	var t := float(player.get("attack_clock")) - float(player.get("attack_contact"))
	var first: Dictionary = _key_state(list[0] as Dictionary)
	if t <= float((list[0] as Dictionary).get("t", 0.0)):
		return first
	var last: Dictionary = _key_state(list[list.size() - 1] as Dictionary)
	if t >= float((list[list.size() - 1] as Dictionary).get("t", 0.0)):
		return last
	for i in range(1, list.size()):
		var a: Dictionary = list[i - 1]
		var b: Dictionary = list[i]
		var ta := float(a.get("t", 0.0))
		var tb := float(b.get("t", 0.0))
		if t <= tb:
			var span := maxf(tb - ta, 0.0001)
			return _lerp_state(_key_state(a), _key_state(b), clampf((t - ta) / span, 0.0, 1.0))
	return last

static func _shaft_dir(model: Node3D, pitch_deg: float) -> Vector3:
	var forward := -model.global_basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		forward = -model.global_basis.z
	forward = forward.normalized()
	var up := model.global_basis.y
	up = (up - forward * up.dot(forward))
	if up.length_squared() < 0.0001:
		up = Vector3.UP
	up = up.normalized()
	var pitch := deg_to_rad(pitch_deg)
	return (forward * cos(pitch) - up * sin(pitch)).normalized()

static func _shaft_basis(model: Node3D, direction: Vector3) -> Basis:
	var up := model.global_basis.y
	up = up - direction * up.dot(direction)
	if up.length_squared() < 0.0001:
		up = Vector3.UP - direction * Vector3.UP.dot(direction)
	up = up.normalized()
	var right := direction.cross(up)
	if right.length_squared() < 0.0001:
		right = model.global_basis.x
	right = right.normalized()
	var z := right.cross(direction).normalized()
	return Basis(right, direction, z)

## Weapon-local transform (in the right PalmGrip space) that points the spear
## forward from the right hand. Keeps HELD_SCALE in the basis like the hold grips.
static func spear_grip(player: Node) -> Transform3D:
	var model := _model(player)
	var palm := _palm(player, "r")
	if model == null or palm == null:
		return Transform3D.IDENTITY
	var state := _sample(player)
	var pitch := float(state.get("pitch_deg", 0.0)) if not state.is_empty() else 0.0
	var direction := _shaft_dir(model, pitch)
	var basis := _shaft_basis(model, direction)
	var origin := palm.global_position
	var target := Transform3D(basis.scaled(Vector3.ONE * HELD_SCALE), origin)
	return palm.global_transform.affine_inverse() * target

static func _hand_basis(palm_basis: Basis, palm_local: Transform3D) -> Basis:
	return palm_basis * palm_local.basis.inverse()

static func _wrist_distance(player: Node, side: String, palm_target: Vector3, palm_basis: Basis) -> float:
	var parts: Variant = player.get("parts")
	if not (parts is Dictionary):
		return INF
	var arm: Variant = (parts as Dictionary).get("arm_" + side)
	var palm := _palm(player, side)
	if not (arm is Node3D) or palm == null:
		return INF
	var hand_basis := _hand_basis(palm_basis, palm.transform)
	var wrist := palm_target - hand_basis * palm.transform.origin
	return (arm as Node3D).global_position.distance_to(wrist)

static func _arm_reach(player: Node, side: String) -> float:
	var parts: Variant = player.get("parts")
	if not (parts is Dictionary):
		return 0.0
	var arm: Variant = (parts as Dictionary).get("arm_" + side)
	var fore: Variant = (parts as Dictionary).get("fore_" + side)
	var hand: Variant = (parts as Dictionary).get("hand_" + side)
	if not (arm is Node3D) or not (fore is Node3D) or not (hand is Node3D):
		return 0.0
	var a := (arm as Node3D).global_position.distance_to((fore as Node3D).global_position)
	var b := (fore as Node3D).global_position.distance_to((hand as Node3D).global_position)
	return (a + b) * IK_SLACK

static func _place_palm(player: Node, side: String, palm_target: Vector3, palm_basis: Basis) -> void:
	var parts: Variant = player.get("parts")
	if not (parts is Dictionary):
		return
	var arm: Variant = (parts as Dictionary).get("arm_" + side)
	var fore: Variant = (parts as Dictionary).get("fore_" + side)
	var hand: Variant = (parts as Dictionary).get("hand_" + side)
	var palm := _palm(player, side)
	if not (arm is Node3D) or not (fore is Node3D) or not (hand is Node3D) or palm == null:
		return
	var palm_local := palm.transform
	var hand_basis := _hand_basis(palm_basis, palm_local)
	var wrist := palm_target - hand_basis * palm_local.origin
	var model := _model(player)
	var base_basis: Basis = model.global_basis if model != null else Basis.IDENTITY
	if model == null and player is Node3D:
		base_basis = (player as Node3D).global_basis
	var pole := base_basis * Vector3(-1.0 if side == "l" else 1.0, -0.5, 0.4)
	IK.solve(arm as Node3D, fore as Node3D, hand as Node3D, wrist, pole)
	(hand as Node3D).global_basis = hand_basis

## Add this frame's spear pose on top of the default targets. Returns false for
## every other family so the player keeps its existing motion.
static func pose(player: Node, targets: Dictionary, _delta: float) -> bool:
	if player == null or str(player.get("state")) != "attack":
		return false
	if not is_spear(player):
		return false
	var state := _sample(player)
	if state.is_empty():
		return false
	var pose_data: Dictionary = state.get("pose", {})
	for name in pose_data:
		var add: Vector3 = pose_data[name]
		var base: Vector3 = targets.get(name, Vector3.ZERO)
		targets[name] = base + add
	var body: Variant = player.get("body")
	if body is Node3D:
		(body as Node3D).position.y += float(state.get("body_dy", 0.0))
	return true

## After the player writes the part transforms: two-bone IK puts the right palm
## on the rear grip point and the left palm on the shaft (second grip), so the
## spear points forward down a straight thrust line.
static func post_pose(player: Node) -> void:
	if player == null or str(player.get("state")) != "attack":
		return
	if not is_spear(player):
		return
	var state := _sample(player)
	if state.is_empty():
		return
	var model := _model(player)
	if model == null:
		return
	var direction := _shaft_dir(model, float(state.get("pitch_deg", 0.0)))
	var palm_basis := _shaft_basis(model, direction)
	var right_target := model.global_transform * (state.get("r_hand", Vector3.ZERO) as Vector3)
	_place_palm(player, "r", right_target, palm_basis)
	var palm_r := _palm(player, "r")
	if palm_r == null:
		return
	var grip := spear_grip(player)
	var weapon_node := palm_r.get_node_or_null("EquippedWeapon") as Node3D
	if weapon_node != null:
		weapon_node.transform = grip
	var weapon_global := palm_r.global_transform * grip
	var shaft_origin := weapon_global.origin
	var shaft_dir := weapon_global.basis.y.normalized()
	var second := _second_grip(player)
	var point := shaft_origin + shaft_dir * (second * HELD_SCALE)
	var reach := _arm_reach(player, "l")
	if reach > 0.0 and _wrist_distance(player, "l", point, palm_basis) > reach:
		var lo := MIN_LEFT_GRIP
		var hi := maxf(lo, second)
		for i in BISECT_STEPS:
			var mid := (lo + hi) * 0.5
			var probe := shaft_origin + shaft_dir * (mid * HELD_SCALE)
			if _wrist_distance(player, "l", probe, palm_basis) <= reach:
				lo = mid
			else:
				hi = mid
		point = shaft_origin + shaft_dir * (lo * HELD_SCALE)
	_place_palm(player, "l", point, palm_basis)

## Model-local metres the heavy lunge moves each foot (front left foot steps
## forward, rear right foot digs in); zero outside a spear attack or for light.
static func foot_offset(player: Node, side: String) -> Vector3:
	if player == null or str(player.get("state")) != "attack":
		return Vector3.ZERO
	if not is_spear(player):
		return Vector3.ZERO
	var state := _sample(player)
	if state.is_empty():
		return Vector3.ZERO
	if side == "l" or side == "left":
		var step_l: Vector3 = state.get("step_l", Vector3.ZERO)
		return step_l
	if side == "r" or side == "right":
		var step_r: Vector3 = state.get("step_r", Vector3.ZERO)
		return step_r
	return Vector3.ZERO

## Shaft endpoints in world space for the currently posed spear (tests/tools).
static func shaft_segment(player: Node) -> Array[Vector3]:
	var palm_r := _palm(player, "r")
	if palm_r == null:
		return []
	var weapon_global := palm_r.global_transform * spear_grip(player)
	var length := _length(player)
	var grip_len := _grip_length(player)
	var out: Array[Vector3] = [
		weapon_global * Vector3(0.0, -grip_len, 0.0),
		weapon_global * Vector3(0.0, length, 0.0),
	]
	return out

static func _key_at(config: Dictionary, t: float) -> Dictionary:
	var keys: Variant = config.get("keys", [])
	if not (keys is Array) or (keys as Array).is_empty():
		return {}
	for raw in (keys as Array):
		var key := raw as Dictionary
		if is_equal_approx(float(key.get("t", 0.0)), t):
			return _key_state(key)
	var best: Dictionary = {}
	var best_d := INF
	for raw in (keys as Array):
		var key := raw as Dictionary
		var d := absf(float(key.get("t", 0.0)) - t)
		if d < best_d:
			best_d = d
			best = _key_state(key)
	return best

## State dictionary at a time relative to contact (diagnostics/tests).
static func state_at(player: Node, kind: String, relative_t: float) -> Dictionary:
	_ensure_loaded()
	var config := config_for(_equipped_id(player), kind)
	if config.is_empty():
		return {}
	return _key_at(config, relative_t)
