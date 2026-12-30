class_name MapUI
## The one hook world.gd calls: the map data, the minimap, the full map (M) and the
## spirit-light beacon at the waypoint.

static func install(world: Node3D) -> Dictionary:
	var player := world.get_node("Player") as Node3D
	var data := MapData.new()
	world.add_child(data)
	data.setup(world, player)
	var t0 := Time.get_ticks_usec()
	var terrain := world.get_node_or_null("Terrain") as Terrain3D
	var tex := MapArt.bake_terrain(terrain)
	print("Map: terrain baked in %.1f ms" % ((Time.get_ticks_usec() - t0) / 1000.0))
	var disc := Discoveries.new()
	world.add_child(disc)
	disc.setup(world, player, data)
	var mini := Minimap.new()
	world.add_child(mini)
	mini.setup(data, tex)
	var full := WorldMap.new()
	world.add_child(full)
	full.setup(data, tex)
	var beacon := WaypointBeacon.new()
	world.add_child(beacon)
	beacon.setup(data, player, terrain)
	var sense := SpiritSense.new()
	world.add_child(sense)
	sense.setup(world, player, data, mini)
	return {"data": data, "minimap": mini, "map": full, "beacon": beacon, "sense": sense, "discoveries": disc}
