class_name SpellCaster
extends Node
## Attached under the player (world.gd). Owns the input (cast = right mouse, spell_1..6),
## aim (camera centre ray with a 10 degree soft lock), cast timing and spell simulation, and
## casts from the Spells autoload (slot/known/cooldown state) with qi from Game.vitals().

signal qi_changed(qi: float, max_qi: float)
signal slot_changed(selected: int)
signal cast_started(id: String)
signal spell_hit(target: Node, point: Vector3, id: String)

const SPARROW_COUNT := 3
const NEEDLE_COUNT := 7
const CHAIN_TARGETS := 5
const CHAIN_RANGE := 8.0
const LOCK_CONE_DEG := 10.0
const SLOW_FACTOR := 0.5
const SLOW_TIME := 2.2
const WARD_TIME := 2.0
const WARD_HEAL_SHARE := 0.5
const SPARROW_SPEED := 10.5
const NEEDLE_SPEED := 18.0
const NEEDLE_FAN_DEG := 34.0
## The needle fan is sized so its outer needles land about this far to either side of the
## aim point at any distance: the spread angle narrows as the target gets farther away.
const NEEDLE_FAN_HALF_WIDTH := 1.1
const NEEDLE_FAN_DEFAULT_FRACTION := 0.5
## Gamepad technique modifier: hold LT, then A/B/X/Y/LB/RB casts spell 1..6.
const LT_MODIFIER_THRESHOLD := 0.35
const TECHNIQUE_BUTTONS := [JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y, JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER]
const TECHNIQUE_ACTIONS := ["jump", "dodge", "interact", "inventory", "ragdoll", "attack"]
const IMPACT_SOUND_GAP_MS := 60  # at most one impact sound per hit target per 0.06 s

var player: Node3D
var vfx: SpellVFX
var _pending: Dictionary = {}
var _projectiles: Array = []
var _ward_left := 0.0
var _cast_hold := -1.0
var _rng := RandomNumberGenerator.new()
var _lt_held := false
var _suppressed_pad_events: Dictionary = {}
var _impact_last := {}  # target instance id -> ms of its last impact sound

var qi: float:
	get:
		var v := Game.vitals()
		return v.qi if v != null else 0.0
var max_qi: float:
	get:
		var v := Game.vitals()
		return v.max_qi if v != null else 0.0
var slots: Array[String]:
	get:
		var s := Game.spells()
		return s.slots if s != null else _empty_slots()
var selected: int:
	get:
		var s := Game.spells()
		return s.selected if s != null else 0
	set(v):
		var s := Game.spells()
		if s != null:
			s.select(v)
var known: Array[String]:
	get:
		var s := Game.spells()
		return s.known if s != null else _empty_slots()

static func attach(actor: Node3D) -> Node:
	var existing := actor.get_node_or_null("SpellCaster")
	if existing:
		return existing
	var caster := SpellCaster.new()
	caster.name = "SpellCaster"
	actor.add_child(caster)
	return caster

func _empty_slots() -> Array[String]:
	var empty: Array[String] = []
	return empty

func _ready() -> void:
	player = get_parent() as Node3D
	_rng.seed = 9001
	vfx = SpellVFX.new()
	vfx.name = "VFX"
	# Keep the pooled spell meshes out of the player subtree so graphics systems that dress
	# every player mesh (ModelDresser / test_graphics_dresser) never see the spell pools.
	var host: Node = player.get_parent() if player != null and player.get_parent() != null else self
	host.add_child(vfx)
	var s := Game.spells()
	if s != null:
		if not s.slots_changed.is_connected(_on_slots_changed):
			s.slots_changed.connect(_on_slots_changed)
		if not s.selected_changed.is_connected(_on_selected_changed):
			s.selected_changed.connect(_on_selected_changed)
	var v := Game.vitals()
	if v != null:
		if not v.qi_changed.is_connected(_on_qi_changed):
			v.qi_changed.connect(_on_qi_changed)
		if not v.hurt.is_connected(_on_player_hurt):
			v.hurt.connect(_on_player_hurt)
	if player != null and player.has_signal("cast_released"):
		if not player.is_connected("cast_released", _on_cast_released):
			player.connect("cast_released", _on_cast_released)

func _on_slots_changed() -> void:
	slot_changed.emit(selected)

func _on_selected_changed(index: int) -> void:
	slot_changed.emit(index)

func _on_qi_changed(q: float, m: float) -> void:
	qi_changed.emit(q, m)

func _action_blocked() -> bool:
	if player != null and is_instance_valid(player) and player.has_method("action_blocked"):
		return bool(player.call("action_blocked", "cast"))
	var v := Game.vitals()
	return v != null and bool(v.get("dead"))

func _input(event: InputEvent) -> void:
	if player == null:
		return
	if event is InputEventJoypadMotion and (event as InputEventJoypadMotion).axis == JOY_AXIS_TRIGGER_LEFT:
		var value := (event as InputEventJoypadMotion).axis_value
		if CastGuard.blocked(self):
			_set_lt_modifier(false)
		else:
			_set_lt_modifier(value >= LT_MODIFIER_THRESHOLD)
		return
	if _lt_held and event is InputEventJoypadButton:
		var jb := event as InputEventJoypadButton
		var slot := TECHNIQUE_BUTTONS.find(jb.button_index)
		if slot >= 0:
			if jb.pressed and not CastGuard.blocked(self):
				_technique_cast(slot)
			get_viewport().set_input_as_handled()
			return
	for i in range(6):
		if event.is_action_pressed("spell_%d" % (i + 1)) and not event.is_echo():
			if event is InputEventJoypadButton or event is InputEventJoypadMotion:
				continue  # pad spares do not cast; the LT modifier handles gamepad
			var s := Game.spells()
			if s != null:
				s.select(i)
			Game.sfx("ui_click")
			return
	if event.is_action_pressed("cast") and not event.is_echo():
		if not _action_blocked():
			_cast_hold = 0.0
	elif event.is_action_released("cast") and _cast_hold >= 0.0:
		var held := _cast_hold
		_cast_hold = -1.0
		var s := Game.spells()
		if s == null:
			return
		var d: Dictionary = s.def(s.slot_id(s.selected))
		var charge_time := float(d.get("charge_time", 0.0))
		var charged := charge_time > 0.0 and held >= charge_time
		cast(s.selected, charged)

func lt_modifier_active() -> bool:
	return _lt_held

func _technique_cast(slot: int) -> void:
	if CastGuard.blocked(self) or _action_blocked():
		return
	var s := Game.spells()
	if s == null:
		return
	s.select(slot)
	cast(slot, false)

## While LT is held the six face/shoulder buttons are taken out of their normal actions,
## so LT+A casts spell 1 without also jumping, LT+RB casts spell 6 without attacking, etc.
func _set_lt_modifier(on: bool) -> void:
	if _lt_held == on:
		return
	_lt_held = on
	if on:
		for i in TECHNIQUE_BUTTONS.size():
			var action: String = TECHNIQUE_ACTIONS[i]
			var button: int = TECHNIQUE_BUTTONS[i]
			var removed: Array = []
			if InputMap.has_action(action):
				for ev in InputMap.action_get_events(action):
					if ev is InputEventJoypadButton and (ev as InputEventJoypadButton).button_index == button:
						removed.append(ev)
						InputMap.action_erase_event(action, ev)
			_suppressed_pad_events[action] = removed
	else:
		for action in _suppressed_pad_events.keys():
			if InputMap.has_action(action):
				for ev in _suppressed_pad_events[action]:
					InputMap.action_add_event(action, ev)
		_suppressed_pad_events.clear()

func _process(delta: float) -> void:
	if _lt_held and CastGuard.blocked(self):
		_set_lt_modifier(false)
	if _cast_hold >= 0.0:
		_cast_hold += delta
	if _ward_left > 0.0:
		_ward_left = maxf(0.0, _ward_left - delta)
	_update_pending(delta)
	_update_projectiles(delta)

func cooldown_left(slot: int) -> float:
	var s := Game.spells()
	return s.cooldown_left(slot) if s != null else 0.0

func learn(id: String) -> bool:
	var s := Game.spells()
	return s.learn(id) if s != null else false

func ward_left() -> float:
	return _ward_left

func charge_held() -> float:
	return maxf(0.0, _cast_hold)

func active_projectiles() -> int:
	return _projectiles.size()

# --- casting -----------------------------------------------------------------

func cast(slot: int, charged := false) -> bool:
	if player == null or not is_instance_valid(player):
		return false
	var v := Game.vitals()
	if v == null or v.dead or _action_blocked():
		return false
	if str(player.get("state")) in ["dodge", "ragdoll", "climb", "fly", "plunge", "meditate", "emote", "wallrun"]:
		return false
	if not _pending.is_empty():
		return false
	var s := Game.spells()
	if s == null:
		return false
	var id: String = s.slot_id(slot)
	if id == "" or not s.known.has(id):
		return false
	var d: Dictionary = s.def(id)
	if d.is_empty():
		return false
	if s.cooldown_left(slot) > 0.0:
		return false
	var cost := float(d.get("qi_cost", 0.0))
	if not v.spend_qi(cost):
		return false
	s.start_cooldown(slot)
	var ctime := maxf(0.01, float(d.get("cast_time", 0.4)))
	var kind := _cast_kind(d, charged)
	var wait := ctime
	if player.has_method("play_cast"):
		var r = player.call("play_cast", kind)
		if (r is float or r is int) and float(r) > 0.0:
			wait = float(r)
		if player.has_signal("cast_released") and not player.is_connected("cast_released", _on_cast_released):
			player.connect("cast_released", _on_cast_released)
	_pending = {
		"id": id, "slot": slot, "charged": charged, "time": wait,
		"released": false, "kind": kind,
	}
	cast_started.emit(id)
	var element := str(d.get("element", "fire"))
	Game.sfx(id + "_cast", player.global_position)
	if vfx != null:
		vfx.impact(_hand_position(), element)
	return true

func _hand_position() -> Vector3:
	if player == null or not is_instance_valid(player):
		return Vector3.ZERO
	if player.has_method("get_hand"):
		var h = player.call("get_hand", "right")
		if h is Node3D and is_instance_valid(h):
			return (h as Node3D).global_position
	var parts = player.get("parts")
	if parts is Dictionary and parts.has("hand_r") and parts["hand_r"] is Node3D:
		var hand := parts["hand_r"] as Node3D
		if is_instance_valid(hand):
			return hand.global_position
	return player.global_position + Vector3.UP * 1.25

func _cast_kind(d: Dictionary, charged: bool) -> String:
	if charged:
		return "charge"
	match str(d.get("shape", "")):
		"line": return "beam"
		"nova": return "area"
		_: return "bolt"

func _on_cast_released(kind: String) -> void:
	if _pending.is_empty() or _pending.released:
		return
	if str(_pending.kind) == kind:
		_finish_cast()

func _update_pending(delta: float) -> void:
	if _pending.is_empty() or _pending.released:
		return
	_pending.time = float(_pending.time) - delta
	if float(_pending.time) <= 0.0:
		_finish_cast()

func _finish_cast() -> void:
	if _pending.is_empty() or _pending.released:
		return
	if _action_blocked():
		_pending = {}
		return
	_pending.released = true
	var p := _pending
	_pending = {}
	_release_spell(str(p.id), p.charged)

func _progression_mult(key: String) -> float:
	var gp := get_node_or_null("/root/Progression")
	if gp and gp.has_method("mult"):
		return float(gp.call("mult", key))
	return 1.0

func _camera() -> Camera3D:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam != null:
		return cam
	if player != null:
		return player.get_node_or_null("CameraRig/SpringArm3D/Camera3D") as Camera3D
	return null

func _center(enemy: Node3D) -> Vector3:
	return enemy.global_position + Vector3.UP * 0.9

func _release_spell(id: String, charged: bool) -> void:
	if player == null or not is_instance_valid(player):
		return
	var s := Game.spells()
	if s == null:
		return
	var d: Dictionary = s.def(id)
	if d.is_empty():
		return
	var mult := float(d.get("charged_mult", 1.0)) if charged else 1.0
	mult *= _progression_mult("spell_damage")
	var dmg := float(d.get("damage", 10.0)) * mult
	var rng_range := float(d.get("range", 10.0))
	var origin := player.global_position + Vector3.UP * 1.25
	var cam := _camera()
	var dir := -player.global_basis.z
	if cam != null:
		dir = -cam.global_basis.z
	dir = dir.normalized()
	var shape := str(d.get("shape", ""))
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length_squared() < 0.001:
		flat = -player.global_basis.z
		flat.y = 0.0
	flat = flat.normalized()
	var lock := _soft_lock(origin, dir, rng_range)
	var fan_dist := rng_range * NEEDLE_FAN_DEFAULT_FRACTION
	if lock != null:
		dir = (_center(lock) - origin).normalized()
		fan_dist = origin.distance_to(_center(lock))
	elif shape == "fan":
		var eye: Vector3 = cam.global_position if cam != null else player.global_position
		var near := _nearest_enemy_ahead(origin, rng_range, flat, eye)
		if near != null:
			dir = (_center(near) - origin).normalized()
			fan_dist = origin.distance_to(_center(near))
		else:
			dir = flat
	elif shape == "projectile":
		dir = flat
	match shape:
		"projectile": _cast_sparrows(d, dmg, origin, dir, id)
		"fan": _cast_needles(d, dmg, origin, dir, id, fan_dist)
		"line": _cast_stonewake(d, dmg, origin, dir, id)
		"chain": _cast_thunder(d, dmg, origin, dir, lock, id)
		"nova": _cast_tide_bell(d, dmg, origin, id)
		_: _cast_bolts(d, dmg, origin, dir, id)

# --- aim ----------------------------------------------------------------------

func _soft_lock(origin: Vector3, dir: Vector3, max_range: float) -> Node3D:
	var best: Node3D = null
	var best_angle := deg_to_rad(LOCK_CONE_DEG)
	var best_dist := INF
	for enemy in get_tree().get_nodes_in_group("enemy"):
		if not _alive(enemy) or not enemy is Node3D:
			continue
		var to: Vector3 = _center(enemy) - origin
		var dist := to.length()
		if dist > max_range or dist < 0.01:
			continue
		var angle := dir.angle_to(to / dist)
		if angle > best_angle + 0.0001:
			continue
		if angle < best_angle - 0.0005 or dist < best_dist:
			best = enemy
			best_angle = angle
			best_dist = dist
	return best

func _alive(enemy: Variant) -> bool:
	if not is_instance_valid(enemy) or not enemy is Node:
		return false
	if not enemy.is_inside_tree():
		return false
	var hp = enemy.get("health")
	if hp != null and float(hp) <= 0.0:
		return false
	return true

func _nearest_enemy(pos: Vector3, max_dist: float) -> Node3D:
	var best: Node3D = null
	var best_d := max_dist
	for enemy in get_tree().get_nodes_in_group("enemy"):
		if not _alive(enemy) or not enemy is Node3D:
			continue
		var d: float = _center(enemy).distance_to(pos)
		if d <= best_d:
			best_d = d
			best = enemy
	return best

## Homing only considers enemies in front of the camera/player (never behind the shooter).
func _nearest_enemy_ahead(pos: Vector3, max_dist: float, forward: Vector3, eye: Vector3) -> Node3D:
	var best: Node3D = null
	var best_d := max_dist
	for enemy in get_tree().get_nodes_in_group("enemy"):
		if not _alive(enemy) or not enemy is Node3D:
			continue
		var c := _center(enemy)
		if (c - eye).dot(forward) <= 0.1:
			continue
		if (c - player.global_position).dot(forward) <= 0.0:
			continue
		var to := c - pos
		var d := to.length()
		if d > best_d or d < 0.001:
			continue
		if to.normalized().dot(forward) < 0.25:
			continue
		best_d = d
		best = enemy
	return best

# --- damage -------------------------------------------------------------------

func _damage(target: Node, amount: float, from: Vector3, impulse: Vector3, id: String, element: String) -> bool:
	if not _alive(target) or amount <= 0.0:
		return false
	var ok := false
	if target.has_method("take_hit"):
		target.call("take_hit", amount, from, impulse)
		ok = true
	elif target.has_method("damage"):
		target.call("damage", amount, from)
		ok = true
	elif target.has_method("apply_damage"):
		target.call("apply_damage", amount)
		ok = true
	if not ok:
		return false
	var point: Vector3 = _center(target) if target is Node3D else from
	spell_hit.emit(target, point, id)
	var now := Time.get_ticks_msec()
	var key := target.get_instance_id()
	if now - int(_impact_last.get(key, -IMPACT_SOUND_GAP_MS)) >= IMPACT_SOUND_GAP_MS:
		_impact_last[key] = now
		Game.sfx(id + "_impact", point)
	if vfx != null:
		vfx.impact(point, element)
	return true

func _apply_slow(target: Node, factor: float, duration: float) -> void:
	if not is_instance_valid(target):
		return
	if target.has_method("apply_slow"):
		target.call("apply_slow", factor, duration)
	elif target.has_method("slow"):
		target.call("slow", factor, duration)
	elif target.has_method("set_slow"):
		target.call("set_slow", factor, duration)
	target.set_meta("slow_factor", factor)
	target.set_meta("slow_until", Time.get_ticks_msec() / 1000.0 + duration)

func _on_player_hurt(amount: float, _from: Vector3) -> void:
	if _ward_left <= 0.0 or amount <= 0.0:
		return
	var v := Game.vitals()
	if v == null or v.dead:
		return
	if v.health <= 0.0:
		return
	v.apply({"stats": {"heal": amount * WARD_HEAL_SHARE}})

# --- spell shapes -------------------------------------------------------------

func _cast_sparrows(d: Dictionary, dmg: float, origin: Vector3, dir: Vector3, id: String) -> void:
	if vfx == null:
		return
	var element := str(d.get("element", "fire"))
	var range_max := float(d.get("range", 20.0))
	var per := dmg / float(SPARROW_COUNT)
	var side := dir.cross(Vector3.UP)
	if side.length_squared() < 0.001:
		side = Vector3.RIGHT
	side = side.normalized()
	var hand := _hand_position()
	var cam := _camera()
	var cam_forward := (-cam.global_basis.z) if cam != null else -player.global_basis.z
	cam_forward.y = 0.0
	if cam_forward.length_squared() < 0.001:
		cam_forward = Vector3.FORWARD
	cam_forward = cam_forward.normalized()
	var eye := cam.global_position if cam != null else player.global_position
	for i in SPARROW_COUNT:
		var node := vfx.take_projectile("sparrow")
		if node == null:
			break
		var offset := side * (float(i) - 1.0) * 0.24 + Vector3.UP * (0.07 if i == 1 else 0.0)
		var start_pos := hand + dir * 0.15 + offset
		var launch := (dir + side * (float(i) - 1.0) * 0.045).normalized()
		_projectiles.append({
			"kind": "sparrow", "node": node, "spell": id, "element": element,
			"pos": start_pos, "dir": launch, "speed": SPARROW_SPEED, "travel": 0.0,
			"range": range_max, "damage": per, "origin": player.global_position,
			"radius": 0.55, "life": 0.0, "max_life": range_max / SPARROW_SPEED + 0.6,
			"homing": 6.5, "phase": float(i) * 1.7,
			"forward": cam_forward, "eye": eye,
		})
		vfx.place(node, start_pos, launch)
	Game.sfx(id + "_travel", player.global_position)

func _cast_needles(d: Dictionary, dmg: float, origin: Vector3, dir: Vector3, id: String, fan_dist: float) -> void:
	if vfx == null:
		return
	var element := str(d.get("element", "ice"))
	var range_max := float(d.get("range", 18.0))
	var per := dmg / float(NEEDLE_COUNT)
	var right := dir.cross(Vector3.UP)
	if right.length_squared() < 0.001:
		right = Vector3.RIGHT
	right = right.normalized()
	var spread := minf(deg_to_rad(NEEDLE_FAN_DEG), 2.0 * atan(NEEDLE_FAN_HALF_WIDTH / maxf(fan_dist, 0.1)))
	for i in NEEDLE_COUNT:
		var node := vfx.take_projectile("needle")
		if node == null:
			break
		var f := (float(i) / float(NEEDLE_COUNT - 1)) - 0.5
		var launch := dir.rotated(Vector3.UP, f * spread)
		launch = launch.rotated(right, -f * deg_to_rad(5.0)).normalized()
		_projectiles.append({
			"kind": "needle", "node": node, "spell": id, "element": element,
			"pos": origin, "dir": launch, "speed": NEEDLE_SPEED, "travel": 0.0,
			"range": range_max, "damage": per, "origin": player.global_position,
			"radius": 0.5, "life": 0.0, "max_life": range_max / NEEDLE_SPEED + 0.5,
			"homing": 0.0, "phase": float(i),
		})
		vfx.place(node, origin, launch)
	Game.sfx(id + "_travel", player.global_position)

func _cast_bolts(d: Dictionary, dmg: float, origin: Vector3, dir: Vector3, id: String) -> void:
	var target := _soft_lock(origin, dir, float(d.get("range", 15.0)))
	if target == null:
		target = _nearest_enemy(origin, float(d.get("range", 15.0)))
	if target != null:
		_damage(target, dmg, player.global_position, dir * 2.0, id, str(d.get("element", "fire")))
	else:
		if vfx != null:
			vfx.impact(origin + dir * 4.0, str(d.get("element", "fire")))
	Game.sfx(id + "_travel", player.global_position)

func _cast_stonewake(d: Dictionary, dmg: float, origin: Vector3, dir: Vector3, id: String) -> void:
	var element := str(d.get("element", "earth"))
	var range_max := float(d.get("range", 14.0))
	var ground := Vector3(origin.x, player.global_position.y, origin.z)
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length_squared() < 0.001:
		flat = -player.global_basis.z
		flat.y = 0.0
	flat = flat.normalized()
	for enemy in get_tree().get_nodes_in_group("enemy"):
		if not _alive(enemy) or not enemy is Node3D:
			continue
		var pos: Vector3 = enemy.global_position
		var rel := Vector3(pos.x - ground.x, 0.0, pos.z - ground.z)
		var along := rel.dot(flat)
		if along < -0.5 or along > range_max:
			continue
		var lateral := rel - flat * along
		var perp := lateral.length()
		if perp > 1.25:
			continue
		var push := flat * 8.0 + Vector3.UP * 1.2
		if perp > 0.01:
			push += lateral.normalized() * 2.5
		_damage(enemy, dmg, ground, push, id, element)
	if vfx != null:
		vfx.play_stonewake(ground, flat, range_max, element)
	Game.sfx(id + "_travel", ground)

func _cast_thunder(d: Dictionary, dmg: float, origin: Vector3, dir: Vector3, lock: Node3D, id: String) -> void:
	var element := str(d.get("element", "lightning"))
	var range_max := float(d.get("range", 20.0))
	var first: Node3D = lock
	if first == null:
		var best_score := INF
		for enemy in get_tree().get_nodes_in_group("enemy"):
			if not _alive(enemy) or not enemy is Node3D:
				continue
			var to: Vector3 = _center(enemy) - origin
			var dist := to.length()
			if dist > range_max or dist < 0.01:
				continue
			var ang := dir.angle_to(to / dist)
			if ang > deg_to_rad(70.0):
				continue
			var score := dist + ang * 8.0
			if score < best_score:
				best_score = score
				first = enemy
	var hits: Array[Node3D] = []
	var points: Array[Vector3] = [origin]
	if first != null:
		var current: Node3D = first
		var hit_set := {}
		while current != null and hits.size() < CHAIN_TARGETS:
			hit_set[current.get_instance_id()] = true
			hits.append(current)
			var c := _center(current)
			points.append(c)
			var next: Node3D = null
			var best := CHAIN_RANGE
			for enemy in get_tree().get_nodes_in_group("enemy"):
				if not _alive(enemy) or not enemy is Node3D:
					continue
				if hit_set.has(enemy.get_instance_id()):
					continue
				var dd: float = _center(enemy).distance_to(c)
				if dd <= best:
					best = dd
					next = enemy
			current = next
		var prev := origin
		for target in hits:
			var c := _center(target)
			var push_dir := c - prev
			push_dir.y = 0.0
			var impulse := push_dir.normalized() * 2.0 if push_dir.length_squared() > 0.01 else Vector3.ZERO
			_damage(target, dmg, prev, impulse, id, element)
			prev = c
	else:
		var ground_y: float = player.global_position.y
		var flat := Vector3(dir.x, 0.0, dir.z)
		if flat.length_squared() < 0.001:
			flat = -player.global_basis.z
			flat.y = 0.0
		flat = flat.normalized()
		var strike_dist := minf(maxf(range_max * 0.45, 6.0), 10.0)
		var ground_point := Vector3(origin.x, ground_y + 0.05, origin.z) + flat * strike_dist
		if dir.y < -0.02:
			var hit_dist := (origin.y - (ground_y + 0.05)) / (-dir.y)
			if hit_dist > 0.5:
				ground_point = origin + dir * clampf(hit_dist, 2.0, range_max)
				ground_point.y = ground_y + 0.05
		points.append(ground_point)
		if vfx != null:
			vfx.impact(ground_point + Vector3.UP * 0.12, element)
		Game.sfx(id + "_impact", ground_point)
	if vfx != null:
		vfx.play_thunder(points, element)
	Game.sfx(id + "_travel", player.global_position)

func _cast_tide_bell(d: Dictionary, dmg: float, origin: Vector3, id: String) -> void:
	var element := str(d.get("element", "water"))
	var radius := float(d.get("range", 6.5))
	var center := player.global_position
	for enemy in get_tree().get_nodes_in_group("enemy"):
		if not _alive(enemy) or not enemy is Node3D:
			continue
		var pos: Vector3 = enemy.global_position
		if absf(pos.y - center.y) > 4.0:
			continue
		var off := Vector3(pos.x - center.x, 0.0, pos.z - center.z)
		var dist := off.length()
		if dist > radius:
			continue
		var push := (off.normalized() if dist > 0.01 else Vector3.FORWARD) * 9.0 + Vector3.UP * 2.0
		_damage(enemy, dmg, center, push, id, element)
	_ward_left = WARD_TIME
	if vfx != null:
		vfx.play_bell(center, radius, element)
	Game.sfx(id + "_travel", center)

# --- projectile simulation ----------------------------------------------------

## Sweeps the projectile's hit sphere along the segment from its previous position to the new
## one and returns the first target along the path (smallest entry parameter), so a slow frame
## cannot jump a fast needle over a target.
func _projectile_hit(p: Dictionary, from_pos: Vector3, to_pos: Vector3) -> Node3D:
	var radius: float = p.radius
	var seg := to_pos - from_pos
	var seg_sq := seg.length_squared()
	var best: Node3D = null
	var best_s := INF
	var best_d := INF
	for enemy in get_tree().get_nodes_in_group("enemy"):
		if not _alive(enemy) or not enemy is Node3D:
			continue
		var c := _center(enemy)
		var rel := from_pos - c
		var s := 0.0
		if seg_sq > 0.000001:
			var bq := rel.dot(seg)
			var cq := rel.length_squared() - radius * radius
			if cq > 0.0:
				var disc := bq * bq - seg_sq * cq
				if disc < 0.0:
					continue
				s = (-bq - sqrt(disc)) / seg_sq
				if s < 0.0 or s > 1.0:
					continue
			else:
				s = 0.0
		elif rel.length_squared() > radius * radius:
			continue
		var d := c.distance_to(from_pos + seg * s)
		if s < best_s - 0.0001 or (absf(s - best_s) <= 0.0001 and d < best_d):
			best_s = s
			best_d = d
			best = enemy
	return best

func _update_projectiles(delta: float) -> void:
	var i := _projectiles.size() - 1
	while i >= 0:
		var p: Dictionary = _projectiles[i]
		var node: Node3D = p.node
		if node == null or not is_instance_valid(node):
			_projectiles.remove_at(i)
			i -= 1
			continue
		p.life = float(p.life) + delta
		var pos: Vector3 = p.pos
		var dir: Vector3 = p.dir
		if str(p.kind) == "sparrow":
			var tgt := _nearest_enemy_ahead(pos, 16.0, p.forward, p.eye)
			if tgt != null:
				var desired: Vector3 = (_center(tgt) - pos).normalized()
				dir = dir.lerp(desired, clampf(float(p.homing) * delta, 0.0, 1.0))
				if dir.length_squared() > 0.0001:
					dir = dir.normalized()
				else:
					dir = desired
			p.dir = dir
		var step: float = float(p.speed) * delta
		var prev_pos := pos
		pos += dir * step
		p.pos = pos
		p.travel = float(p.travel) + step
		var hit := _projectile_hit(p, prev_pos, pos)
		if hit != null:
			var element := str(p.element)
			if str(p.kind) == "needle":
				_apply_slow(hit, SLOW_FACTOR, SLOW_TIME)
			_damage(hit, float(p.damage), p.origin, dir * 1.5, str(p.spell), element)
			if vfx != null:
				vfx.release_projectile(node)
			_projectiles.remove_at(i)
			i -= 1
			continue
		if float(p.travel) >= float(p.range) or float(p.life) >= float(p.max_life) or pos.y < -5.0:
			if vfx != null:
				vfx.release_projectile(node)
			_projectiles.remove_at(i)
			i -= 1
			continue
		var disp := pos
		if str(p.kind) == "sparrow":
			disp.y += sin(float(p.phase) + float(p.life) * 14.0) * 0.06
		if vfx != null:
			vfx.place(node, disp, dir)
		i -= 1

func _exit_tree() -> void:
	_set_lt_modifier(false)
	if vfx != null and is_instance_valid(vfx):
		vfx.queue_free()
	_projectiles.clear()
	_pending = {}
	_impact_last.clear()
	if player != null and is_instance_valid(player) and player.has_signal("cast_released"):
		if player.is_connected("cast_released", _on_cast_released):
			player.disconnect("cast_released", _on_cast_released)
