class_name CampLife
extends Node
## Idle-camp life: while an enemy is idle and unaware it shifts its weight, looks
## around, turns toward a nearby comrade or warms its hands (beasts sway the tail).
## All numbers live in data/camp-life.json; every enemy keeps its own seeded rhythm
## (hash of its spawn_uid) so a camp is never in step. Any alert, damage or brawl
## restores the rest pose at once through the enemy's own signals. The enemy's AI rng
## stream is never touched, and enemies beyond view_distance are skipped entirely.

const DATA_PATH := "res://data/camp-life.json"
const DEFAULTS := {
	"view_distance": 45.0,
	"first_delay": [0.4, 1.6],
	"cooldown": [0.8, 2.4],
	"ease_in": 0.5,
	"ease_out": 0.7,
	"ease_rate": 5.0,
	"comrade_scan_interval": 1.2,
	"gestures": {
		"weight_shift": {
			"weight": 1.0,
			"duration": [1.8, 3.0],
			"period": 2.2,
			"torso_roll": 0.06,
			"torso_pitch": 0.025,
			"thigh_roll": 0.045,
		},
		"look_around": {
			"weight": 1.25,
			"duration": [2.0, 3.0],
			"yaw": 0.65,
			"pitch": 0.18,
			"neck_share": 0.4,
			"hold": [0.5, 1.1],
		},
		"face_comrade": {
			"weight": 1.1,
			"duration": [2.0, 3.0],
			"comrade_range": 9.0,
			"torso_yaw": 0.35,
			"neck_yaw": 0.3,
			"head_yaw": 0.35,
		},
		"warm_hands": {
			"weight": 0.9,
			"duration": [2.2, 3.0],
			"arm_lift": 0.55,
			"arm_in": 0.22,
			"fore_bend": 0.85,
			"hunch": 0.09,
			"head_down": 0.2,
			"shiver": 0.035,
			"shiver_hz": 6.5,
		},
		"tail_sway": {
			"weight": 0.9,
			"duration": [2.0, 3.0],
			"yaw": 0.4,
			"hz": 0.55,
		},
	},
}
## Minimum parts a build needs for a gesture to be offered (builds are per-species
## models — abacus_adept, pangolin, ... — so availability is decided by parts, not by
## name); per-part offsets are applied only when the part exists, so neck, thighs and
## forearms stay optional extras.
const GESTURE_PARTS := {
	"weight_shift": ["torso"],
	"look_around": ["head"],
	"face_comrade": ["torso", "head"],
	"warm_hands": ["torso", "head", "arm_l", "arm_r"],
	"tail_sway": ["tail"],
}
## Human-only gestures: beasts (faction "beast") never perform these, whatever arm parts
## their model happens to expose (quadruped forelegs are still named arm_l/arm_r).
const HUMAN_GESTURES := ["warm_hands"]

static var content := {}

var enemy: Node3D
var rng := RandomNumberGenerator.new()
var time := 0.0
var wait := 0.0
var active := ""
var last_gesture := ""
var duration := 0.0
var progress := 0.0
var gstate := {}
var applied := {}
var comrade: Node3D
var scan_clock := 0.0

static func attach(target: Node3D) -> CampLife:
	var life := CampLife.new()
	life.name = "CampLife"
	life.enemy = target
	life.rng.seed = hash("%s:camp" % str(target.get("spawn_uid")))
	life.wait = life._roll(_root(), "first_delay", [0.4, 1.6])
	if target.has_signal("state_changed"):
		target.connect("state_changed", life._on_state_changed)
	if target.has_signal("damaged"):
		target.connect("damaged", life._on_damaged)
	return life

static func config() -> Dictionary:
	return _root()

static func _root() -> Dictionary:
	if content.is_empty():
		var parsed: Variant = null
		if FileAccess.file_exists(DATA_PATH):
			parsed = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
		content = (parsed as Dictionary).duplicate(true) if parsed is Dictionary else DEFAULTS.duplicate(true)
	return content

static func _gesture(gesture: String) -> Dictionary:
	var gestures: Variant = _root().get("gestures")
	if gestures is Dictionary:
		var entry: Variant = (gestures as Dictionary).get(gesture)
		if entry is Dictionary:
			return entry as Dictionary
	return {}

static func _num(source: Dictionary, key: String, fallback: float) -> float:
	var value: Variant = source.get(key)
	return float(value) if (value is float or value is int) else fallback

static func _pair(source: Dictionary, key: String, fallback: Array) -> Array:
	var value: Variant = source.get(key)
	if value is Array and (value as Array).size() >= 2:
		return value as Array
	return fallback

func _roll(source: Dictionary, key: String, fallback: Array) -> float:
	var pair := _pair(source, key, fallback)
	return rng.randf_range(float(pair[0]), float(pair[1]))

func _physics_process(delta: float) -> void:
	var started := Time.get_ticks_usec() if EnemyProfiler.enabled else 0
	_step(delta)
	if EnemyProfiler.enabled:
		EnemyProfiler.add("camp", started)

func _step(delta: float) -> void:
	var e := enemy
	if e == null or not is_instance_valid(e) or not e.is_inside_tree():
		return
	if not _eligible(e):
		if active != "":
			_stop()
		return
	time += delta
	scan_clock -= delta
	if active == "":
		wait -= delta
		if wait <= 0.0:
			_begin_next(e)
		return
	progress += delta
	if progress >= duration:
		_stop()
		return
	_apply(e, delta)

func _eligible(e: Node3D) -> bool:
	var state_v: Variant = e.get("state")
	if not (state_v is String) or str(state_v) != "idle":
		return false
	var reaction_v: Variant = e.get("reaction")
	if reaction_v is float and float(reaction_v) > 0.0:
		return false
	var seen_v: Variant = e.get("can_see_player")
	if seen_v is bool and bool(seen_v):
		return false
	if e.has_method("has_rival") and bool(e.call("has_rival")):
		return false
	var health_v: Variant = e.get("health")
	if health_v is float and float(health_v) <= 0.0:
		return false
	return _in_range(e)

func _in_range(e: Node3D) -> bool:
	var player: Variant = e.get("player")
	if not (player is Node3D) or not (player as Node3D).is_inside_tree():
		return false
	var limit := _num(_root(), "view_distance", 45.0)
	return e.global_position.distance_squared_to((player as Node3D).global_position) <= limit * limit

func _stop() -> void:
	active = ""
	duration = 0.0
	progress = 0.0
	gstate = {}
	for part in applied:
		var node := part as Node3D
		if node != null and is_instance_valid(node) and node.has_meta("rest"):
			node.transform = node.get_meta("rest") as Transform3D
	applied.clear()
	var e := enemy
	if e != null and is_instance_valid(e):
		wait = _roll(_root(), "cooldown", [0.8, 2.4])

func _begin_next(e: Node3D) -> void:
	var gestures: Variant = _root().get("gestures")
	if not (gestures is Dictionary) or (gestures as Dictionary).is_empty():
		wait = _roll(_root(), "cooldown", [0.8, 2.4])
		return
	var build := _build_of(e)
	var candidates: Array[String] = []
	var weights: Array[float] = []
	for gesture_name: String in (gestures as Dictionary):
		if (gestures as Dictionary).size() > 1 and gesture_name == last_gesture:
			continue
		var cfg := _gesture(gesture_name)
		if cfg.is_empty() or not _available(e, gesture_name, cfg, build):
			continue
		candidates.append(gesture_name)
		weights.append(maxf(_num(cfg, "weight", 1.0), 0.01))
	if candidates.is_empty():
		wait = _roll(_root(), "cooldown", [0.8, 2.4])
		return
	var total := 0.0
	for weight in weights:
		total += weight
	var pick := rng.randf() * total
	var index := candidates.size() - 1
	for i in candidates.size():
		pick -= weights[i]
		if pick <= 0.0:
			index = i
			break
	_begin(e, candidates[index], _gesture(candidates[index]))

func _available(e: Node3D, gesture: String, cfg: Dictionary, build: String) -> bool:
	if gesture in HUMAN_GESTURES and _is_beast(e):
		return false
	var builds: Variant = cfg.get("builds")
	if builds is Array and not (build in (builds as Array)):
		return false
	var parts: Variant = e.get("parts")
	if not (parts is Dictionary):
		return false
	for part_name: String in GESTURE_PARTS.get(gesture, []):
		if not ((parts as Dictionary).has(part_name)):
			return false
	if gesture == "face_comrade":
		scan_clock = 0.0
		return _refresh_comrade(e)
	return true

func _refresh_comrade(e: Node3D) -> bool:
	if scan_clock > 0.0 and comrade != null and is_instance_valid(comrade):
		return true
	scan_clock = maxf(_num(_root(), "comrade_scan_interval", 1.2), 0.2) + rng.randf() * 0.4
	comrade = null
	var tree := e.get_tree()
	if tree == null:
		return false
	var reach := _num(_gesture("face_comrade"), "comrade_range", 9.0)
	var best := reach * reach
	for node in tree.get_nodes_in_group("enemy"):
		var other := node as Node3D
		if other == null or other == e:
			continue
		var health_v: Variant = other.get("health")
		if health_v is float and float(health_v) <= 0.0:
			continue
		var state_v: Variant = other.get("state")
		if state_v is String and str(state_v) == "dead":
			continue
		var distance := e.global_position.distance_squared_to(other.global_position)
		if distance > 0.25 and distance <= best:
			best = distance
			comrade = other
	return comrade != null

func _begin(e: Node3D, gesture: String, cfg: Dictionary) -> void:
	active = gesture
	last_gesture = gesture
	duration = maxf(_roll(cfg, "duration", [2.0, 3.0]), 0.4)
	progress = 0.0
	gstate = {}
	match gesture:
		"look_around":
			gstate["yaw"] = 0.0
			gstate["pitch"] = 0.0
			gstate["target_yaw"] = rng.randf_range(-_num(cfg, "yaw", 0.65), _num(cfg, "yaw", 0.65))
			gstate["target_pitch"] = rng.randf_range(-_num(cfg, "pitch", 0.18), _num(cfg, "pitch", 0.18))
			gstate["hold"] = _roll(cfg, "hold", [0.5, 1.1])
		"face_comrade":
			gstate["yaw"] = 0.0
		_:
			pass

func _apply(e: Node3D, delta: float) -> void:
	var cfg := _gesture(active)
	var env := _envelope()
	var offsets := {}
	match active:
		"weight_shift":
			var cycle := TAU * progress / maxf(_num(cfg, "period", 2.2), 0.1)
			var sway := sin(cycle) * env
			offsets["torso"] = Vector3(
				sin(cycle * 0.5) * _num(cfg, "torso_pitch", 0.025) * env,
				0.0,
				sin(cycle) * _num(cfg, "torso_roll", 0.06) * env)
			offsets["thigh_l"] = Vector3(0.0, 0.0, sway * _num(cfg, "thigh_roll", 0.045))
			offsets["thigh_r"] = Vector3(0.0, 0.0, sway * _num(cfg, "thigh_roll", 0.045))
		"look_around":
			var blend := 1.0 - exp(-_num(_root(), "ease_rate", 5.0) * delta)
			gstate["yaw"] = lerpf(float(gstate["yaw"]), float(gstate["target_yaw"]), blend)
			gstate["pitch"] = lerpf(float(gstate["pitch"]), float(gstate["target_pitch"]), blend)
			gstate["hold"] = float(gstate["hold"]) - delta
			if float(gstate["hold"]) <= 0.0 or absf(float(gstate["yaw"]) - float(gstate["target_yaw"])) < 0.04:
				gstate["target_yaw"] = rng.randf_range(-_num(cfg, "yaw", 0.65), _num(cfg, "yaw", 0.65))
				gstate["target_pitch"] = rng.randf_range(-_num(cfg, "pitch", 0.18), _num(cfg, "pitch", 0.18))
				gstate["hold"] = _roll(cfg, "hold", [0.5, 1.1])
			var share := clampf(_num(cfg, "neck_share", 0.4), 0.0, 0.9)
			offsets["neck"] = Vector3(float(gstate["pitch"]) * 0.3 * env, float(gstate["yaw"]) * share * env, 0.0)
			offsets["head"] = Vector3(float(gstate["pitch"]) * 0.7 * env, float(gstate["yaw"]) * (1.0 - share) * env, 0.0)
		"face_comrade":
			if not _refresh_comrade(e) or comrade == null:
				_stop()
				return
			var model: Variant = e.get("model")
			if not (model is Node3D):
				return
			var to: Vector3 = (model as Node3D).global_transform.basis.inverse() * (comrade.global_position - e.global_position)
			to.y = 0.0
			var target_yaw := atan2(-to.x, -to.z) if to.length_squared() > 0.001 else 0.0
			var turn := 1.0 - exp(-_num(_root(), "ease_rate", 5.0) * delta)
			gstate["yaw"] = lerpf(float(gstate["yaw"]), target_yaw, turn)
			var limit := _num(cfg, "torso_yaw", 0.35) + _num(cfg, "neck_yaw", 0.3) + _num(cfg, "head_yaw", 0.35)
			var fraction := clampf(float(gstate["yaw"]), -limit, limit) / maxf(limit, 0.001)
			offsets["torso"] = Vector3(0.0, fraction * _num(cfg, "torso_yaw", 0.35) * env, 0.0)
			offsets["neck"] = Vector3(0.0, fraction * _num(cfg, "neck_yaw", 0.3) * env, 0.0)
			offsets["head"] = Vector3(0.0, fraction * _num(cfg, "head_yaw", 0.35) * env, 0.0)
		"warm_hands":
			var shiver := sin(TAU * _num(cfg, "shiver_hz", 6.5) * time) * _num(cfg, "shiver", 0.035)
			offsets["torso"] = Vector3(-_num(cfg, "hunch", 0.09) * env, 0.0, 0.0)
			offsets["head"] = Vector3((-_num(cfg, "head_down", 0.2) + shiver * 0.4) * env, 0.0, 0.0)
			offsets["arm_l"] = Vector3(-_num(cfg, "arm_lift", 0.55) * env, 0.0, _num(cfg, "arm_in", 0.22) * env)
			offsets["arm_r"] = Vector3(-_num(cfg, "arm_lift", 0.55) * env, 0.0, -_num(cfg, "arm_in", 0.22) * env)
			offsets["fore_l"] = Vector3((_num(cfg, "fore_bend", 0.85) + shiver) * env, 0.0, 0.0)
			offsets["fore_r"] = Vector3((_num(cfg, "fore_bend", 0.85) - shiver) * env, 0.0, 0.0)
		"tail_sway":
			offsets["tail"] = Vector3(0.0, sin(TAU * _num(cfg, "hz", 0.55) * time) * _num(cfg, "yaw", 0.4) * env, 0.0)
		_:
			_stop()
			return
	var parts: Variant = e.get("parts")
	if not (parts is Dictionary):
		return
	for part_name: String in offsets:
		var part := (parts as Dictionary).get(part_name) as Node3D
		if part != null and part.has_meta("rest"):
			_compose(part, offsets[part_name] as Vector3)

func _compose(part: Node3D, offset: Vector3) -> void:
	var rest: Transform3D = part.get_meta("rest")
	var offset_basis := Basis.from_euler(offset)
	var previous: Variant = applied.get(part)
	if previous is Basis and part.basis == (previous as Basis):
		# Nothing has touched the part since we posed it (the enemy's animate() is not
		# running at this distance): write the absolute pose so offsets never drift.
		part.basis = rest.basis * offset_basis
	else:
		# animate() rewrote the part from its rest transform this tick; layer the
		# gesture on top so its walk and breathing offsets stay intact.
		part.basis = part.basis * offset_basis
	applied[part] = part.basis

func _envelope() -> float:
	var ease_in := maxf(_num(_root(), "ease_in", 0.5), 0.01)
	var ease_out := maxf(_num(_root(), "ease_out", 0.7), 0.01)
	return clampf(minf(progress / ease_in, (duration - progress) / ease_out), 0.0, 1.0)

func _build_of(e: Node3D) -> String:
	var data_v: Variant = e.get("data")
	if data_v is Dictionary:
		var body_v: Variant = (data_v as Dictionary).get("body")
		if body_v is Dictionary:
			return str((body_v as Dictionary).get("build", "humanoid"))
	return "humanoid"

func _is_beast(e: Node3D) -> bool:
	var faction_v: Variant = e.get("faction")
	if faction_v is String and str(faction_v) == "beast":
		return true
	var data_v: Variant = e.get("data")
	if data_v is Dictionary:
		var faction_data: Variant = (data_v as Dictionary).get("faction")
		if faction_data is String and str(faction_data) == "beast":
			return true
	return false

func _on_state_changed(_source: Node, state_value: String) -> void:
	if state_value != "idle":
		_stop()

func _on_damaged(_source: Node, _amount: float) -> void:
	_stop()

func active_gesture() -> String:
	return active

func gesture_progress() -> float:
	return progress

func touched_parts() -> int:
	return applied.size()

func start_gesture(gesture: String, at := -1.0) -> bool:
	var e := enemy
	if e == null or not is_instance_valid(e) or not _eligible(e):
		return false
	var cfg := _gesture(gesture)
	if cfg.is_empty() or not _available(e, gesture, cfg, _build_of(e)):
		return false
	_begin(e, gesture, cfg)
	if at >= 0.0:
		progress = clampf(at, 0.0, duration * 0.75)
	return true
