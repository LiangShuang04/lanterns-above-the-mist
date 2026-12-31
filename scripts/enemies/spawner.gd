class_name Spawner
extends RefCounted

static func definitions() -> Array:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/enemies.json"))
	var result: Array = []
	if parsed is Array:
		result = (parsed as Array).duplicate()
	elif parsed is Dictionary:
		result = (parsed.get("enemies", []) as Array).duplicate()
	var dir := DirAccess.open("res://data/enemy_types")
	if dir:
		var names: Array[String] = []
		for file_name in dir.get_files():
			if file_name.ends_with(".json"):
				names.append(file_name)
		names.sort()
		for file_name in names:
			var item: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/enemy_types/" + file_name))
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
	if not FileAccess.file_exists("res://data/encounters.json"):
		return false
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/encounters.json"))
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
	enemy.configure(EliteAffixes.roll(def, uid), uid, player, nav)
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
		return root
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
	return root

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
