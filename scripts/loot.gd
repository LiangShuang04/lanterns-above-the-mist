class_name Loot
## Lays every item's world copies (data/items.json "spawn": where + count) on the ground:
## at ruin feet, by the cars, by barrel clusters, along the track, or out on the plain.
## Seeded, so the same world has the same loot.

const SEED := 4242

static func spawn(world: Node3D, terrain: Terrain3D, rects: Array[Rect2]) -> Node3D:
	var root := Node3D.new()
	root.name = "Loot"
	world.add_child(root)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var items := Game.items().all_items()
	items.sort_custom(func(a, b): return a.id < b.id)
	for item in items:
		var where: Array = item.spawn.where
		for k in int(item.spawn.count):
			if where.is_empty():
				break
			var p := Vector2.INF
			for attempt in 20:
				var q := _spot(where[rng.randi() % where.size()], rng, rects)
				if q != Vector2.INF and _free(q, rects):
					p = q
					break
			if p == Vector2.INF:
				continue
			var stack: int = item.stack
			var n := 1 if stack == 1 else rng.randi_range(1, mini(stack, 4))
			var pick := Pickup.create(item.id, n)
			root.add_child(pick)
			var y := terrain.data.get_height(Vector3(p.x, 0, p.y))
			pick.global_position = Vector3(p.x, y - 0.01, p.y)
			pick.rotation.y = rng.randf() * TAU
	return root

static func _spot(kind: String, rng: RandomNumberGenerator, rects: Array[Rect2]) -> Vector2:
	match kind:
		"ruin":
			var r: Rect2 = rects[rng.randi() % rects.size()]
			var o := rng.randf_range(0.3, 1.6)
			var s := rng.randf()
			match rng.randi_range(0, 3):
				0: return Vector2(r.position.x - o, r.position.y + s * r.size.y)
				1: return Vector2(r.end.x + o, r.position.y + s * r.size.y)
				2: return Vector2(r.position.x + s * r.size.x, r.position.y - o)
				_: return Vector2(r.position.x + s * r.size.x, r.end.y + o)
		"car", "barrels":
			var list: Array = Dressing.spots.get(kind, [])
			if list.is_empty():
				return Vector2.INF
			var c: Vector2 = list[rng.randi() % list.size()]
			var a := rng.randf() * TAU
			return c + Vector2(cos(a), sin(a)) * rng.randf_range(2.8 if kind == "car" else 1.2, 4.0)
		"track":
			var x := rng.randf_range(-52, 52)
			return Vector2(x, Dressing.track_z(x) + rng.randf_range(-Dressing.TRACK_HALF, Dressing.TRACK_HALF))
		_:
			return Vector2(rng.randf_range(-54, 54), rng.randf_range(-54, 54))

## Inside the walls, not inside a ruin, not right at the start.
static func _free(p: Vector2, rects: Array[Rect2]) -> bool:
	if absf(p.x) > 57.0 or absf(p.y) > 57.0 or p.length() < 4.0:
		return false
	for r in rects:
		if Dressing.dist_to_rect(p, r) < 0.25:
			return false
	return true
