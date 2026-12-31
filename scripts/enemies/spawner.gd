class_name Spawner
extends RefCounted

const SPAWN_DATA := "res://data/enemy_spawns.json"
const ENEMIES_DATA := "res://data/enemies.json"
const ENCOUNTERS_DATA := "res://data/encounters.json"
const ENEMY_TYPES_DIR := "res://data/enemy_types"
static var encounters_path := ENCOUNTERS_DATA
static var enemy_types_dir := ENEMY_TYPES_DIR
static var _spawn_config_cache: Dictionary = {}

static func set_data_paths(p_encounters: String = ENCOUNTERS_DATA, p_enemy_types: String = ENEMY_TYPES_DIR) -> void:
	if encounters_path == p_encounters and enemy_types_dir == p_enemy_types:
		return
	encounters_path = p_encounters
	enemy_types_dir = p_enemy_types
	_spawn_config_cache = {}
	_array_positions = []

static func reset_data_paths() -> void:
	set_data_paths(ENCOUNTERS_DATA, ENEMY_TYPES_DIR)

static func spawn_config() -> Dictionary:
	if _spawn_config_cache.is_empty() and FileAccess.file_exists(SPAWN_DATA):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SPAWN_DATA))
		if parsed is Dictionary:
			_spawn_config_cache = parsed
	return _spawn_config_cache

static func spawn_rules() -> Dictionary:
	var rules: Variant = spawn_config().get("rules", {})
	return rules if rules is Dictionary else {}

static func planned_spawn_entries() -> Array:
	var entries: Variant = spawn_config().get("spawns", [])
	return entries if entries is Array else []

static func min_elite_distance() -> float:
	return float(spawn_rules().get("min_elite_distance", 45.0))

static func definitions() -> Array:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ENEMIES_DATA))
	var result: Array = []
	if parsed is Array:
		result = (parsed as Array).duplicate()
	elif parsed is Dictionary:
		result = (parsed.get("enemies", []) as Array).duplicate()
	var dir := DirAccess.open(enemy_types_dir)
	if dir:
		var names: Array[String] = []
		for file_name in dir.get_files():
			if file_name.ends_with(".json"):
				names.append(file_name)
		names.sort()
		for file_name in names:
			var item: Variant = JSON.parse_string(FileAccess.get_file_as_string(enemy_types_dir.path_join(file_name)))
			if item is Dictionary:
				var replaced := false
				for index in result.size():
					if result[index] is Dictionary and str((result[index] as Dictionary).get("id", "")) == str((item as Dictionary).get("id", "")):
						result[index] = item
						replaced = true
						break
				if not replaced:
					result.append(item)
	return result

static func encounters_replace_random_spawns() -> bool:
	if not FileAccess.file_exists(encounters_path):
		return false
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(encounters_path))
	return parsed is Dictionary and bool((parsed as Dictionary).get("replace_random_spawns", false))

static func enemy_script(id: String) -> Script:
	var path := "res://scripts/enemies/types/%s.gd" % id
	if ResourceLoader.exists(path):
		return load(path) as Script
	return load("res://scripts/enemies/enemy.gd") as Script

static func make_enemy(def: Dictionary, uid: String, at: Vector3, world: Node3D) -> WastelandEnemy:
	var killed: Variant = Game.state().get("killed") if Game.state() else null
	if killed is Array and uid in killed:
		return null
	var root := world.get_node_or_null("Enemies")
	if root == null:
		return null
	var player := world.get_node_or_null("Player") as CharacterBody3D
	var nav := root.get_node_or_null("Navigation") as EnemyNavigation
	var script := enemy_script(str(def.get("id", "")))
	if script == null or player == null or nav == null:
		return null
	var enemy := script.new() as WastelandEnemy
	if enemy == null:
		return null
	var rolled: Dictionary = def
	if Vector2(at.x, at.z).length() < min_elite_distance():
		rolled = def.duplicate(true)
	else:
		rolled = EliteAffixes.roll(def, uid)
	enemy.configure(rolled, uid, player, nav)
	root.add_child(enemy)
	enemy.global_position = at
	enemy.home = at
	return enemy

static func spawn_boss(world: Node3D, id: String, at: Vector3) -> Node:
	for entry: Dictionary in definitions():
		if str(entry.get("id", "")) == id:
			return make_enemy(entry, "%s#0" % id, at, world)
	return null

static func spawn(world: Node3D, terrain: Terrain3D, rects: Array[Rect2]) -> Node3D:
	var root := Node3D.new()
	root.name = "Enemies"
	world.add_child(root)
	var nav := EnemyNavigation.new()
	nav.name = "Navigation"
	root.add_child(nav)
	nav.build(terrain, world.get_node("Ruins"), rects)
	var player := world.get_node("Player") as CharacterBody3D
	var combat := preload("res://scripts/combat/player_combat.gd").new()
	combat.name = "PlayerCombat"
	player.add_child(combat)
	if encounters_replace_random_spawns():
		_spawn_planned(world, terrain, rects, player)
	else:
		_spawn_random(world, terrain, rects, player)
	_install_quest_spawner(root, world, terrain, rects, player)
	Infighting.install(root, world)
	return root

static func _spawn_planned(world: Node3D, terrain: Terrain3D, rects: Array[Rect2], player: CharacterBody3D) -> void:
	var root := world.get_node_or_null("Enemies")
	if root == null:
		return
	var rules := spawn_rules()
	var min_start := float(rules.get("min_start_distance", 45.0))
	var max_start := float(rules.get("max_start_distance", 56.0))
	var spacing := float(rules.get("min_spacing", 8.0))
	var cap := int(rules.get("max_alive", 30))
	var per_species := maxi(1, int(rules.get("per_species", 1)))
	var min_player := float(rules.get("min_player_distance", 25.0))
	var player_pos := Vector2(player.global_position.x, player.global_position.z) if player else Vector2.ZERO
	var defs := {}
	for entry in definitions():
		if entry is Dictionary and entry.get("id") is String:
			defs[str(entry.id)] = entry
	var occupied: Array[Vector2] = []
	for child in root.get_children():
		if child is Node3D and child.is_in_group("enemy"):
			occupied.append(Vector2((child as Node3D).global_position.x, (child as Node3D).global_position.z))
	var rng := RandomNumberGenerator.new()
	rng.seed = 55219
	for raw in planned_spawn_entries():
		if not raw is Dictionary:
			continue
		var entry := raw as Dictionary
		var enemy_id := str(entry.get("enemy", ""))
		var def: Dictionary = defs.get(enemy_id, {})
		if def.is_empty():
			continue
		var count := mini(int(entry.get("count", 1)), per_species)
		var entry_min := maxf(min_start, float(entry.get("min_distance", 0.0)))
		for index in count:
			if occupied.size() >= cap:
				break
			var spot := find_spawn_spot(rng, rects, Vector2.ZERO, player_pos, entry_min, max_start, min_player, occupied, spacing)
			if spot == Vector2.INF:
				continue
			var at := Vector3(spot.x, 0.0, spot.y)
			if terrain and terrain.data:
				at.y = terrain.data.get_height(at) + 0.05
			var uid := "planned_%s#%d" % [enemy_id, index]
			var enemy := make_enemy(def, uid, at, world)
			if enemy == null:
				continue
			occupied.append(spot)

static func _spawn_random(world: Node3D, terrain: Terrain3D, rects: Array[Rect2], player: CharacterBody3D) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 71239
	var occupied: Array[Vector2] = []
	for data: Dictionary in definitions():
		var groups := int(data.get("spawn", {}).get("groups", 0))
		if groups <= 0:
			continue
		var serial := 0
		for group_index in groups:
			var center := _location(data.spawn.where, rng, rects)
			var count := rng.randi_range(int(data.pack_size[0]), int(data.pack_size[1]))
			for member in count:
				var uid := "%s#%d" % [data.id, serial]
				serial += 1
				var location := Vector2.INF
				for attempt in 120:
					var candidate := center + Vector2(rng.randf_range(-4, 4), rng.randf_range(-4, 4))
					if valid_location(candidate, rects, Vector2(player.position.x, player.position.z)) and occupied.all(func(p): return p.distance_to(candidate) > 1.6):
						location = candidate
						break
					if attempt % 20 == 19:
						center = _location(data.spawn.where, rng, rects)
				if location == Vector2.INF:
					continue
				occupied.append(location)
				var p := Vector3(location.x, 0, location.y)
				p.y = terrain.data.get_height(p) + 0.05
				var enemy := make_enemy(data, uid, p, world)
				if enemy == null:
					continue
				enemy.pack_slot = member

static func _install_quest_spawner(root: Node3D, world: Node3D, terrain: Terrain3D, rects: Array[Rect2], player: CharacterBody3D) -> void:
	if root.get_node_or_null("QuestSpawner") != null:
		return
	var script: Script = load("res://scripts/enemies/quest_spawner.gd") as Script
	if script == null:
		return
	var node: Node = script.new()
	if node == null:
		return
	node.name = "QuestSpawner"
	root.add_child(node)
	if node.has_method("setup"):
		node.call("setup", world, terrain, rects, player)

static func valid_spawn_spot(p: Vector2, rects: Array[Rect2], start: Vector2, player_pos: Vector2, min_start: float, max_radius: float, min_player: float, occupied: Array[Vector2], spacing: float) -> bool:
	var d_start := p.distance_to(start)
	if d_start < min_start or d_start > max_radius:
		return false
	if p.distance_to(player_pos) < min_player:
		return false
	for array_pos in spirit_array_positions():
		if p.distance_to(array_pos) < 5.0:
			return false
	for r in rects:
		if r.grow(1.0).has_point(p):
			return false
	for kind in Dressing.spots:
		for prop: Vector2 in Dressing.spots[kind]:
			if p.distance_to(prop) < (3.4 if kind == "car" else 2.2):
				return false
	for other in occupied:
		if p.distance_to(other) < spacing:
			return false
	return true

static func find_spawn_spot(rng: RandomNumberGenerator, rects: Array[Rect2], start: Vector2, player_pos: Vector2, min_start: float, max_radius: float, min_player: float, occupied: Array[Vector2], spacing: float, attempts := 600) -> Vector2:
	for attempt in attempts:
		var angle := rng.randf() * TAU
		var radius := rng.randf_range(min_start, max_radius)
		var candidate := start + Vector2(cos(angle), sin(angle)) * radius
		if valid_spawn_spot(candidate, rects, start, player_pos, min_start, max_radius, min_player, occupied, spacing):
			return candidate
	return Vector2.INF

static var _array_positions: Array[Vector2] = []

static func spirit_array_positions() -> Array[Vector2]:
	if _array_positions.is_empty() and FileAccess.file_exists("res://data/map_travel.json"):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/map_travel.json"))
		if parsed is Dictionary:
			for entry in parsed.get("arrays", []):
				if entry is Dictionary:
					var pos: Variant = entry.get("position", [])
					if pos is Array and (pos as Array).size() >= 2:
						_array_positions.append(Vector2(float(pos[0]), float(pos[1])))
	return _array_positions

static func valid_location(p: Vector2, rects: Array[Rect2], start: Vector2) -> bool:
	if absf(p.x) > 57.5 or absf(p.y) > 57.5 or p.distance_to(start) < 40:
		return false
	for array_pos in spirit_array_positions():
		if p.distance_to(array_pos) < 5.0:
			return false
	for r in rects:
		if r.grow(1.0).has_point(p):
			return false
	for kind in Dressing.spots:
		for prop: Vector2 in Dressing.spots[kind]:
			if p.distance_to(prop) < (3.4 if kind == "car" else 2.2):
				return false
	return true

static func _location(where: Array, rng: RandomNumberGenerator, rects: Array[Rect2]) -> Vector2:
	var kind: String = where[rng.randi() % where.size()] if not where.is_empty() else "open"
	match kind:
		"ruins", "ruin":
			if not rects.is_empty():
				var r := rects[rng.randi() % rects.size()]
				return r.get_center() + Vector2(r.size.x * 0.5 + 3, 0).rotated(rng.randf() * TAU)
		"cars", "car", "barrels":
			var spots: Array = Dressing.spots.get("car" if kind in ["cars", "car"] else "barrels", [])
			if not spots.is_empty():
				return spots[rng.randi() % spots.size()] + Vector2(5, 0).rotated(rng.randf() * TAU)
		"track":
			var x := rng.randf_range(-54, 54)
			return Vector2(x, Dressing.track_z(x))
	return Vector2(rng.randf_range(-54, 54), rng.randf_range(-54, 54))
