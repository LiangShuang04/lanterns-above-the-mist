class_name QuestSpawner
extends Node
## Keeps active kill quest steps supplied: while a kill step is active, at least
## (remaining kills + 1) of its target are kept alive in the world, spawned at valid places
## at least 45 m from the start and 25 m from the player. Uses unique uids that respect
## Game.state().killed. Only tops up kill quest steps; never respawns anything else.

const MIN_START_DISTANCE := 45.0
const MIN_PLAYER_DISTANCE := 25.0
const SPACING := 4.0
const MAX_ATTEMPTS := 800
const UID_PREFIX := "quest_"

var world: Node3D
var terrain: Terrain3D
var rects: Array[Rect2] = []
var player: CharacterBody3D
var enemies_root: Node3D
var nav: EnemyNavigation
var defs: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _next_serial: Dictionary = {}
var _state: Node

func setup(target_world: Node3D, target_terrain: Terrain3D, target_rects: Array[Rect2], target_player: CharacterBody3D) -> void:
	world = target_world
	terrain = target_terrain
	rects = target_rects.duplicate()
	player = target_player
	enemies_root = world.get_node_or_null("Enemies") if world else null
	nav = enemies_root.get_node_or_null("Navigation") as EnemyNavigation if enemies_root else null
	for entry in Spawner.definitions():
		if entry is Dictionary and entry.get("id") is String:
			defs[str(entry.id)] = entry
	_rng.seed = 93117
	_state = Game.state()
	if _state:
		for sig in ["quest_started", "quest_updated", "quest_done", "loaded"]:
			if _state.has_signal(sig) and not _state.is_connected(sig, _on_state_changed):
				_state.connect(sig, _on_state_changed)
	_initial_top_up.call_deferred()

func _initial_top_up() -> void:
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if is_inside_tree():
		top_up()

func _on_state_changed(_arg = null) -> void:
	top_up()

func _is_alive(e: Node) -> bool:
	if not is_instance_valid(e) or e.is_queued_for_deletion():
		return false
	if not e.is_in_group("enemy"):
		return false
	if not bool(e.get("visible")) or e.process_mode == Node.PROCESS_MODE_DISABLED:
		return false
	var hp: Variant = e.get("health")
	if hp != null and float(hp) <= 0.0:
		return false
	if str(e.get("state")) == "dead":
		return false
	return true

func _alive_count(enemy_id: String) -> int:
	var count := 0
	if enemies_root == null:
		return 0
	for child in enemies_root.get_children():
		if _is_alive(child) and str(child.get("enemy_id")) == enemy_id:
			count += 1
	return count

func _occupied() -> Array[Vector2]:
	var out: Array[Vector2] = []
	if enemies_root:
		for child in enemies_root.get_children():
			if child is Node3D and child.is_in_group("enemy"):
				out.append(Vector2((child as Node3D).global_position.x, (child as Node3D).global_position.z))
	return out

func _existing_uids() -> Dictionary:
	var out := {}
	if enemies_root:
		for child in enemies_root.get_children():
			var uid: Variant = child.get("spawn_uid")
			if uid is String and str(uid) != "":
				out[str(uid)] = true
	return out

func _unique_uid(enemy_id: String, existing: Dictionary) -> String:
	var serial := int(_next_serial.get(enemy_id, 0))
	while true:
		var uid := "%s%s#%d" % [UID_PREFIX, enemy_id, serial]
		serial += 1
		var killed: Variant = _state.get("killed") if _state else null
		if killed is Array and uid in killed:
			continue
		if existing.has(uid):
			continue
		_next_serial[enemy_id] = serial
		return uid
	return ""

func _spawn_one(enemy_id: String, def: Dictionary, occupied: Array[Vector2], existing_uids: Dictionary) -> Node:
	var rules := Spawner.spawn_rules()
	var min_start := maxf(MIN_START_DISTANCE, float(rules.get("min_start_distance", MIN_START_DISTANCE)))
	var max_start := float(rules.get("max_start_distance", 56.0))
	var min_player := maxf(MIN_PLAYER_DISTANCE, float(rules.get("min_player_distance", MIN_PLAYER_DISTANCE)))
	var player_pos := Vector2(player.global_position.x, player.global_position.z) if player and is_instance_valid(player) else Vector2.ZERO
	var spot := Spawner.find_spawn_spot(_rng, rects, Vector2.ZERO, player_pos, min_start, max_start, min_player, occupied, SPACING, MAX_ATTEMPTS)
	if spot == Vector2.INF:
		return null
	var at := Vector3(spot.x, 0.0, spot.y)
	if terrain and terrain.data:
		at.y = terrain.data.get_height(at) + 0.05
	var uid := _unique_uid(enemy_id, existing_uids)
	if uid == "":
		return null
	var enemy := Spawner.make_enemy(def, uid, at, world)
	if enemy != null:
		existing_uids[uid] = true
		occupied.append(spot)
	return enemy

## Spawns the missing live targets for every active kill quest step. Returns how many.
func top_up() -> int:
	if _state == null or not is_instance_valid(_state):
		_state = Game.state()
	if _state == null or world == null or not is_instance_valid(world):
		return 0
	var quests: Variant = _state.get("quests")
	if quests == null:
		return 0
	var active: Variant = quests.get("active")
	if not active is Dictionary:
		return 0
	var spawned := 0
	var occupied := _occupied()
	var existing_uids := _existing_uids()
	for id in (active as Dictionary).keys():
		var step: Variant = quests.call("current_step", id)
		if not step is Dictionary:
			continue
		var s := step as Dictionary
		if str(s.get("type", "")) != "kill":
			continue
		var target := str(s.get("target", ""))
		if target == "" or target == "bell_warden":
			continue
		var def: Dictionary = defs.get(target, {})
		if def.is_empty():
			continue
		var progress := int(((active as Dictionary)[id] as Dictionary).get("progress", 0))
		var remaining := maxi(0, int(s.get("count", 0)) - progress)
		var required := remaining + 1
		var alive := _alive_count(target)
		var guard := 0
		while alive < required and guard < 64:
			guard += 1
			var enemy := _spawn_one(target, def, occupied, existing_uids)
			if enemy == null:
				break
			spawned += 1
			alive += 1
	return spawned
