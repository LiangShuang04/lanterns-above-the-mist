class_name MapUI
## The one hook world.gd calls: the map data, the minimap and the full map (M).

static func install(world: Node3D) -> Dictionary:
	var player := world.get_node("Player") as Node3D
	var data := MapData.new()
	world.add_child(data)
	data.setup(world, player)
	var t0 := Time.get_ticks_usec()
	var tex := MapArt.bake_terrain(world.get_node_or_null("Terrain") as Terrain3D)
	print("Map: terrain baked in %.1f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
	var mini := Minimap.new()
	world.add_child(mini)
	mini.setup(data, tex)
	var full := WorldMap.new()
	world.add_child(full)
	full.setup(data, tex)
	return {"data": data, "minimap": mini, "map": full}
