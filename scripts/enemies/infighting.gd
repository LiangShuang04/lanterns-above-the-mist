class_name Infighting
extends Node
## Rival brawls between idle hostile factions away from the player's start.
## Rules live in data/infighting.json (hostile pairs, immune factions/enemies, radii,
## damage scale, encounter health floor). One world node scans at most one enemy per
## physics frame, staggered per enemy, so far enemies think less and the frame cost stays
## flat. Credit stays inside scripts/enemies: a death with no player damage emits no
## `died` signal, drops no loot, grants no XP/quest/camp reward and is never remembered
## in the kill ledger (so it returns on load); encounter members can fight but are floored
## by enemy damage and can never die from it.

const DATA_PATH := "res://data/infighting.json"
const START_POINT := Vector2.ZERO
static var data_path := DATA_PATH
static var _config: Dictionary = {}

static func config() -> Dictionary:
	if _config.is_empty():
		var parsed: Variant = null
		if FileAccess.file_exists(data_path):
			parsed = JSON.parse_string(FileAccess.get_file_as_string(data_path))
		if parsed is Dictionary:
			_config = parsed
		else:
			_config = {
				"version": 1,
				"factions": {"beast": ["raider"], "raider": ["beast"]},
				"immune_factions": ["construct"],
				"immune_enemies": ["mistsea_ray", "hollow_antler_king", "bell_warden"],
				"search_radius": 16.0,
				"leash_radius": 26.0,
				"min_start_distance": 45.0,
				"player_watch_radius": 32.0,
				"player_leave_radius": 40.0,
				"player_notice_radius": 5.0,
				"damage_scale": 0.6,
				"encounter_health_floor": 1.0,
				"aftermath_health_ratio": 0.4,
				"scan_interval": 0.5,
				"heavy_fraction": 0.15,
				"heavy_force": 8.0,
				"windup_interrupt_share": 0.333,
			}
	return _config

static func reload() -> void:
	_config = {}

static func reset_data_path() -> void:
	set_data_path(DATA_PATH)

static func set_data_path(path: String) -> void:
	data_path = path
	_config = {}

static func damage_scale() -> float:
	return float(config().get("damage_scale", 0.6))

static func leash_radius() -> float:
	return float(config().get("leash_radius", 26.0))

static func player_leave_radius() -> float:
	return float(config().get("player_leave_radius", 40.0))

static func search_radius() -> float:
	return float(config().get("search_radius", 16.0))

static func scan_interval() -> float:
	return float(config().get("scan_interval", 0.5))

static func player_notice_radius() -> float:
	return float(config().get("player_notice_radius", 5.0))

static func encounter_health_floor() -> float:
	return float(config().get("encounter_health_floor", 1.0))

## After a brawl, encounter members that were hurt by enemy damage recover to this
## fraction of their health (never above it) once the player is out of sight.
static func aftermath_health_ratio() -> float:
	return clampf(float(config().get("aftermath_health_ratio", 0.4)), 0.0, 1.0)

## True when the enemy is a member of any Encounters record (camp, dread, ambush, patrol).
## Read-only duck typing: encounters' bookkeeping is never modified from here.
static func is_encounter_member(enemy: WastelandEnemy) -> bool:
	if enemy == null or not is_instance_valid(enemy):
		return false
	var enemies_root := enemy.get_parent()
	if enemies_root == null:
		return false
	var world := enemies_root.get_parent()
	if world == null:
		return false
	var encounters := world.get_node_or_null("Encounters")
	if encounters == null:
		return false
	var records: Variant = encounters.get("records")
	if not records is Dictionary:
		return false
	for id in (records as Dictionary).keys():
		var rec: Variant = (records as Dictionary)[id]
		if not rec is Dictionary:
			continue
		var members: Variant = (rec as Dictionary).get("enemies", [])
		if not members is Array:
			continue
		for member in (members as Array):
			if is_instance_valid(member) and member == enemy:
				return true
	return false

static func hostile(a: String, b: String) -> bool:
	if a == "" or b == "" or a == b:
		return false
	var table: Variant = config().get("factions", {})
	if not table is Dictionary:
		return false
	var targets: Variant = (table as Dictionary).get(a, [])
	return targets is Array and b in targets

static func has_hostile_targets(faction: String) -> bool:
	if faction == "":
		return false
	var table: Variant = config().get("factions", {})
	if not table is Dictionary:
		return false
	var targets: Variant = (table as Dictionary).get(faction, [])
	return targets is Array and not (targets as Array).is_empty()

static func immune(enemy: WastelandEnemy) -> bool:
	if enemy == null or not is_instance_valid(enemy):
		return true
	if enemy.is_boss_enemy():
		return true
	var immune_factions: Variant = config().get("immune_factions", [])
	if immune_factions is Array and enemy.faction in immune_factions:
		return true
	var immune_enemies: Variant = config().get("immune_enemies", [])
	if immune_enemies is Array and enemy.enemy_id in immune_enemies:
		return true
	return false

## Story-spawned enemies (the dialogue spawn_boss path) never start or join brawls.
static func story_spawned(enemy: WastelandEnemy) -> bool:
	if enemy == null:
		return false
	var immune_enemies: Variant = config().get("immune_enemies", [])
	if immune_enemies is Array and enemy.enemy_id in immune_enemies:
		return true
	return enemy.spawn_uid.begins_with("bell_warden")

static func _position_ok(enemy: WastelandEnemy, player: CharacterBody3D) -> bool:
	if player == null or not is_instance_valid(player):
		return false
	var watch := float(config().get("player_watch_radius", 32.0))
	var p := enemy.global_position
	var pp := player.global_position
	if Vector2(p.x - pp.x, p.z - pp.z).length() > watch:
		return false
	var min_start := float(config().get("min_start_distance", 45.0))
	return Vector2(p.x, p.z - START_POINT.y).length() >= min_start

static func eligible(enemy: WastelandEnemy, player: CharacterBody3D) -> bool:
	if enemy == null or not is_instance_valid(enemy):
		return false
	if enemy.health <= 0.0 or enemy.state == "dead":
		return false
	if enemy.rival != null or enemy.player_damaged:
		return false
	if enemy.state not in ["idle", "patrol"]:
		return false
	if not enemy.visible or enemy.process_mode == Node.PROCESS_MODE_DISABLED:
		return false
	if not enemy.is_physics_processing():
		return false
	if immune(enemy) or story_spawned(enemy):
		return false
	if not has_hostile_targets(enemy.faction):
		return false
	return _position_ok(enemy, player)

## Called on an uncredited death (killed by another enemy, never damaged by the player).
## No `died` signal is emitted, so loot, XP, quest progress and camp/cache rewards stay
## untouched; nothing is written to the kill ledger or gameplay records, so the enemy
## returns on load. Active kill quests are only kept topped up through QuestSpawner.
static func on_uncredited_death(enemy: WastelandEnemy) -> void:
	if enemy == null or not is_instance_valid(enemy):
		return
	var enemies_root := enemy.get_parent()
	var world: Node = enemies_root.get_parent() if enemies_root != null else null
	if world == null:
		return
	var spawner := world.get_node_or_null("Enemies/QuestSpawner")
	if spawner != null and spawner.has_method("top_up"):
		spawner.call("top_up")

var enemies_root: Node3D
var world: Node3D
var player: CharacterBody3D
var cursor := 0
var clock := 0.0
var scans := 0
var pairings := 0

func setup(root_node: Node3D, target_world: Node3D) -> void:
	enemies_root = root_node
	world = target_world
	player = world.get_node_or_null("Player") as CharacterBody3D if world != null else null
	cursor = 0
	clock = 0.0
	scans = 0
	pairings = 0

func _physics_process(delta: float) -> void:
	clock += delta
	if enemies_root == null or not is_instance_valid(enemies_root):
		return
	if player == null or not is_instance_valid(player):
		player = world.get_node_or_null("Player") as CharacterBody3D if world != null and is_instance_valid(world) else null
		if player == null:
			return
	if Game.vitals().dead:
		return
	var children := enemies_root.get_children()
	var count := children.size()
	if count == 0:
		return
	for step in count:
		cursor = (cursor + 1) % count
		var node := children[cursor]
		if not node is WastelandEnemy:
			continue
		var enemy := node as WastelandEnemy
		if not enemy.is_physics_processing() or not enemy.visible:
			continue
		if enemy.rival != null:
			continue
		if clock < enemy.infight_next_scan:
			continue
		var interval := scan_interval()
		enemy.infight_next_scan = clock + interval * (0.75 + enemy.rng.randf() * 0.5)
		scan(enemy)
		return

func scan(enemy: WastelandEnemy) -> bool:
	scans += 1
	if recover_aftermath(enemy):
		return false
	if not eligible(enemy, player):
		return false
	var only_enemy := enemy
	var radius := search_radius()
	var best: WastelandEnemy = null
	var best_distance := INF
	for node in enemies_root.get_children():
		if not node is WastelandEnemy:
			continue
		var candidate := node as WastelandEnemy
		if candidate == only_enemy:
			continue
		if not eligible(candidate, player):
			continue
		if not hostile(enemy.faction, candidate.faction):
			continue
		var reach := minf(float(enemy.data.get("sight_range", radius)), float(candidate.data.get("sight_range", radius)))
		reach = minf(reach, radius)
		var d := enemy.global_position.distance_to(candidate.global_position)
		if d > reach:
			continue
		if d > best_distance or (d == best_distance and best != null and str(candidate.spawn_uid) >= str(best.spawn_uid)):
			continue
		if not CombatDamage.clear_line(enemy, candidate.global_position + Vector3.UP * 0.8, candidate):
			continue
		best = candidate
		best_distance = d
	if best == null:
		return false
	enemy.engage_rival(best)
	best.engage_rival(enemy)
	pairings += 1
	return true

func _view_forward(target: CharacterBody3D) -> Vector3:
	var forward := Vector3.FORWARD
	if target != null and is_instance_valid(target) and target.is_inside_tree():
		var cam := target.get_viewport().get_camera_3d()
		if cam == null:
			cam = target.get_node_or_null("CameraRig/SpringArm3D/Camera3D") as Camera3D
		if cam != null:
			forward = -cam.global_transform.basis.z
		else:
			var rig := target.get_node_or_null("CameraRig") as Node3D
			forward = -rig.global_transform.basis.z if rig != null else -target.global_transform.basis.z
		forward.y = 0.0
	return forward.normalized() if forward.length_squared() > 0.0001 else Vector3.FORWARD

## True when the player cannot see the enemy: beyond the watch radius, or behind the camera.
func hidden_from_player(enemy: WastelandEnemy, target: CharacterBody3D) -> bool:
	if enemy == null or not is_instance_valid(enemy):
		return false
	if target == null or not is_instance_valid(target):
		return true
	var watch := float(config().get("player_watch_radius", 32.0))
	var p := enemy.global_position
	var pp := target.global_position
	var flat := Vector2(p.x - pp.x, p.z - pp.z)
	if flat.length() > watch:
		return true
	if flat.length_squared() < 0.0001:
		return false
	var to_enemy := Vector3(flat.x, 0.0, flat.y).normalized()
	return _view_forward(target).dot(to_enemy) < 0.0

## Brawl aftermath (Amendment 1): once the brawl has ended, an encounter member hurt by
## enemy damage recovers to aftermath_health_ratio of its health while out of the player's
## sight. Never heals damage the player dealt, and never heals where the player can see it.
func recover_aftermath(enemy: WastelandEnemy) -> bool:
	if enemy == null or not is_instance_valid(enemy):
		return false
	if enemy.health <= 0.0 or enemy.state == "dead" or enemy.player_damaged:
		return false
	if enemy.rival != null or enemy.state not in ["idle", "patrol"]:
		return false
	if not is_encounter_member(enemy):
		return false
	var cap := enemy.max_health * aftermath_health_ratio()
	if cap <= 0.0 or enemy.health >= cap - 0.001:
		return false
	if not hidden_from_player(enemy, player):
		return false
	enemy.health = maxf(enemy.health, cap)
	enemy.since_hit = 0.0
	return true

static func install(root_node: Node3D, target_world: Node3D) -> Infighting:
	if root_node == null or target_world == null:
		return null
	var existing := root_node.get_node_or_null("Infighting")
	if existing is Infighting:
		return existing as Infighting
	var manager := Infighting.new()
	manager.name = "Infighting"
	root_node.add_child(manager)
	manager.setup(root_node, target_world)
	return manager
