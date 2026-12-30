class_name Spawner
extends RefCounted

static func definitions() -> Array:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/enemies.json"))
	return parsed if parsed is Array else parsed.get("enemies", [])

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
	var rng := RandomNumberGenerator.new()
	rng.seed = 71239
	var occupied: Array[Vector2] = []
	for data: Dictionary in definitions():
		var serial := 0
		for group_index in int(data.spawn.groups):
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
				# Still consume all RNG draws for killed enemies, preserving other spawns.
				var killed: Variant = Game.state().get("killed") if Game.state() else null
				if killed is Array and uid in killed:
					continue
				var enemy := preload("res://scripts/enemies/enemy.gd").new()
				enemy.configure(EliteAffixes.roll(data, uid), uid, player, nav)
				enemy.pack_slot = member
				root.add_child(enemy)
				var p := Vector3(location.x, 0, location.y)
				p.y = terrain.data.get_height(p) + 0.05
				enemy.global_position = p
				enemy.home = p
	return root

static func valid_location(p: Vector2, rects: Array[Rect2], start: Vector2) -> bool:
	if absf(p.x) > 57.5 or absf(p.y) > 57.5 or p.distance_to(start) < 20:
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
