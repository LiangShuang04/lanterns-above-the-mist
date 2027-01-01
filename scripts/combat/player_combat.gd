class_name PlayerCombat
extends Node

signal combat_intensity(value: float)
signal attack_hit(kind: String, count: int)
signal hit_landed(target: Node, point: Vector3, kind: String)

const HITSTOP_MIN := 0.05
const HITSTOP_HEAVY := 0.10
const HITSTOP_KILL := 0.16

static var movesets: Dictionary = {}

var player: CharacterBody3D
var holding := false
var held_time := 0.0
var pending := ""
var impact_in := 0.0
var recovery := 0.0
var hitstop_until := 0  # compatibility mirror in wall ms for older tests
var hitstop_left := 0.0  # authoritative hit-stop time, accumulated in physics delta
var frozen: Array[Node] = []
var intensity_clock := 0.0
var weapon_stats := {}
var moveset: Dictionary = {}
var attack_move: Dictionary = {}
var active_kind := ""
var active_left := 0.0
var swing_hits := {}
var combo_step := 0
var combo_weapon := ""
var combo_expires := 0.0
var attack_forward := Vector3.FORWARD
var sword_arts: Node

func _ready() -> void:
	player = get_parent() as CharacterBody3D
	sword_arts = SwordArts.attach(player)
	# _input runs before CameraRig._unhandled_input: the capture click cannot arm a blow.
	process_physics_priority = 1

func _action_blocked() -> bool:
	if player != null and is_instance_valid(player) and player.has_method("action_blocked"):
		return bool(player.call("action_blocked", "attack"))
	var v := Game.vitals()
	return v != null and bool(v.get("dead"))

func _input(event: InputEvent) -> void:
	if _action_blocked():
		holding = false
		return
	if event.is_action_pressed("attack") and not event.is_echo():
		if mouse_captured() and recovery <= 0 and pending.is_empty() and active_kind.is_empty():
			holding = true
			held_time = 0
	elif event.is_action_released("attack") and holding:
		holding = false
		if mouse_captured():
			begin_attack("heavy" if held_time >= 0.4 else "light")

func _physics_process(delta: float) -> void:
	if hitstop_left > 0.0:
		hitstop_left -= delta
		if hitstop_left > 0.0:
			return
		_release_hitstop()
	if not mouse_captured() or _action_blocked() or player.get("state") in ["dodge", "ragdoll"]:
		holding = false
		pending = ""
		active_kind = ""
	if holding:
		held_time += delta
		if held_time >= 0.4:
			holding = false
			begin_attack("heavy")
	recovery = maxf(0, recovery - delta)
	combo_expires = maxf(0, combo_expires - delta)
	var active_delta := delta
	if not pending.is_empty():
		if not player.has_method("play_attack") and player.has_method("_pose"):
			var lift := clampf(impact_in / maxf(float(attack_move.windup), 0.001), 0, 1)
			var side := -1 if combo_step % 2 == 0 else 1
			player.call("_pose", "arm_r", Vector3(1.7 * lift - 0.8, 0, 0.2))
			player.call("_pose", "torso", Vector3(0, -0.35 * lift * side, 0))
		impact_in -= delta
		if impact_in <= 0:
			active_delta = -impact_in
			active_kind = pending
			pending = ""
			active_left = float(attack_move.active)
			if active_kind == "light" and combo_step == 3 and sword_arts and sword_arts.has_method("release_crescent"):
				sword_arts.call("release_crescent", attack_forward)
	if not active_kind.is_empty():
		# Query throughout the authored active window; each victim is hit once per swing.
		land_attack(active_kind)
		active_left -= active_delta
		if active_left <= 0:
			active_kind = ""
	intensity_clock -= delta
	if intensity_clock <= 0:
		intensity_clock = 0.25
		var engaged := 0
		for enemy in get_tree().get_nodes_in_group("enemy"):
			if float(enemy.get("health") if enemy.get("health") != null else 0.0) > 0 and str(enemy.get("state")) not in ["idle", "patrol", "dead", "<null>"] and enemy.global_position.distance_squared_to(player.global_position) < 900:
				engaged += 1
		combat_intensity.emit(minf(1, engaged / 4.0))

static func moveset_for(weapon_id: String) -> Dictionary:
	if movesets.is_empty():
		movesets = JSON.parse_string(FileAccess.get_file_as_string("res://data/movesets.json"))
	return movesets.get(weapon_id, movesets["fists"]).duplicate(true)

func begin_attack(kind: String) -> bool:
	if kind not in ["light", "heavy"] or not mouse_captured() or recovery > 0 or not pending.is_empty() or not active_kind.is_empty() or _action_blocked() or player.get("state") in ["dodge", "ragdoll"]:
		return false
	var weapon := Game.inventory().equipped_item("weapon")
	var weapon_id := str(weapon.get("id", "fists"))
	weapon_stats = weapon.get("stats", {}).duplicate()
	moveset = moveset_for(weapon_id)
	attack_move = moveset[kind].duplicate(true)
	impact_in = float(attack_move.windup)
	pending = kind
	swing_hits.clear()
	recovery = impact_in + float(attack_move.active) + float(attack_move.recover)
	combo_step = combo_step % maxi(1, int(moveset.combo)) + 1 if combo_weapon == weapon_id and combo_expires > 0 else 1
	combo_weapon = weapon_id
	combo_expires = recovery + float(attack_move.recover)
	# Authored seconds are authoritative, not multiplied by the legacy attackSpeed.
	# The character integration may use the timing metadata or optional timed API.
	player.set_meta("combat_attack", {"kind": kind, "timing": attack_move.duplicate(true), "combo": combo_step, "archetype": moveset.archetype, "special": moveset.special})
	if player.has_method("play_attack_timed"):
		player.call("play_attack_timed", kind, attack_move.duplicate(true), combo_step)
	elif player.has_method("play_attack"):
		player.call("play_attack", kind)
	var model := player.get_node_or_null("Model") as Node3D
	attack_forward = -model.global_basis.z if model else -player.global_basis.z
	attack_forward.y = 0
	attack_forward = attack_forward.normalized()
	Game.sfx("swing_heavy" if kind == "heavy" else str(moveset.swing), player.global_position)
	return true

func land_attack(kind: String) -> void:
	if _action_blocked():
		return
	var amount := float(weapon_stats.get("damage", 5)) * (1.8 if kind == "heavy" else 1.0)
	var gp := get_node_or_null("/root/Progression")
	if gp:
		amount *= gp.mult("heavy_damage" if kind == "heavy" else "melee_damage")
	var reach := float(moveset.reach)
	var arc_cos := cos(deg_to_rad(clampf(float(moveset.arc), 0, 360) * 0.5))
	var stop := maxf(maxf(0.0, float(attack_move.hitstop)), HITSTOP_MIN)
	var swing_stop := 0.0
	var force_mult := 1.35 if kind == "heavy" else 1.0
	var hits := 0
	for enemy in get_tree().get_nodes_in_group("enemy"):
		if enemy.health <= 0 or swing_hits.has(enemy.get_instance_id()):
			continue
		var offset: Vector3 = enemy.global_position - player.global_position
		if absf(offset.y) > 1.8:
			continue
		offset.y = 0
		if offset.length() > reach:
			continue
		if attack_forward.dot(offset.normalized()) < arc_cos:
			continue
		if not CombatDamage.clear_line(player, enemy.global_position + Vector3.UP * 0.5, enemy):
			continue
		swing_hits[enemy.get_instance_id()] = true
		var contact: Vector3 = enemy.global_position + Vector3.UP * 0.8 - offset.normalized() * 0.25
		var impulse_force: Vector3 = offset.normalized() * float(attack_move.knockback) * force_mult
		if takes_hit_point(enemy):
			enemy.take_hit(amount, player.global_position, impulse_force, contact)
		else:
			enemy.take_hit(amount, player.global_position, impulse_force)
		var hit_stop := stop
		if kind == "heavy":
			hit_stop = maxf(hit_stop, HITSTOP_HEAVY)
		if enemy.health <= 0:
			hit_stop = maxf(hit_stop, HITSTOP_KILL)
		enemy.hit_pause = maxf(float(enemy.hit_pause), hit_stop)
		swing_stop = maxf(swing_stop, hit_stop)
		Game.sfx(str(moveset.hit_sound), enemy.global_position)
		hit_landed.emit(enemy, contact, str(moveset.hit_sound))
		hits += 1
	if hits > 0 and swing_stop > 0:
		# Authored local freeze; UI/camera/audio keep running.
		hitstop_left = swing_stop
		hitstop_until = int(Time.get_ticks_usec() / 1000) + roundi(swing_stop * 1000)
		for node in [player, player.get_node_or_null("Model")]:
			if node and node.is_physics_processing():
				node.set_physics_process(false)
				frozen.append(node)
	attack_hit.emit(kind, hits)

func _release_hitstop() -> void:
	for node in frozen:
		if is_instance_valid(node):
			node.set_physics_process(true)
	frozen.clear()
	hitstop_left = 0.0
	hitstop_until = 0

func _exit_tree() -> void:
	_release_hitstop()

func is_attack_active() -> bool:
	return not active_kind.is_empty()

static var _hit_point_cache := {}

static func takes_hit_point(enemy: Node) -> bool:
	var script := enemy.get_script() as Script
	if script != null and _hit_point_cache.has(script):
		return bool(_hit_point_cache[script])
	var supported := false
	for method in enemy.get_method_list():
		if str(method.get("name", "")) == "take_hit":
			supported = (method.get("args", []) as Array).size() >= 4
			break
	if script != null:
		_hit_point_cache[script] = supported
	return supported

func mouse_captured() -> bool:
	return Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
