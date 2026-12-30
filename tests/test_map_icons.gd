extends SceneTree
## Map icon / minimap / beacon tests: godot --headless --path . --script res://tests/test_map_icons.gd
## Runs against the real autoloads and the real world, like test_map.gd.

var failures := 0

## Draws every glyph inside _draw() (the only legal place) and records that it finished.
class GlyphProbe extends Control:
	var glyphs: Array = []
	var drew := false
	func _draw() -> void:
		var x := 20.0
		for g in glyphs:
			MapArt.draw_glyph(self, str(g), Vector2(x, 20), 8.0, Color.WHITE)
			x += 22.0
		drew = true

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("map icons test suite timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	Input.parse_input_event(e)
	var up := e.duplicate() as InputEventKey
	up.pressed = false
	Input.parse_input_event(up)

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(6)
	var mini := main.get_node_or_null("Minimap") as Minimap
	var data := main.get_node_or_null("MapData") as MapData
	var player := main.get_node("Player") as CharacterBody3D
	var beacon := main.get_node_or_null("WaypointBeacon") as WaypointBeacon
	var terrain := main.get_node_or_null("Terrain") as Terrain3D
	check(mini != null and data != null and beacon != null, "minimap, map data and the waypoint beacon are in the world")
	if mini == null or data == null or beacon == null:
		quit(1)
		return

	# --- MapArt keeps its public surface (world_map.gd depends on it; every call below is
	#     compile-checked, so a missing function fails the test file itself)
	check(MapArt.serif() != null and MapArt.hand() != null and MapArt.caps() != null, "MapArt keeps serif, hand and caps")
	check(MapArt.glyph_of(data, "quest") != "" and MapArt.color_of(data, "quest") != Color.WHITE, "MapArt keeps glyph_of and color_of")
	check("expanded" in mini and mini.has_method("set_expanded"), "the minimap exposes expanded and set_expanded()")
	check(InputMap.has_action("map_expand"), "the map_expand input action exists (N)")

	# --- marker types: the new camp and waypoint, cultivation wording
	# Expected display strings come from data/map_markers.json (the story team renames them).
	var mm: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/map_markers.json"))
	var mt: Dictionary = mm.get("marker_types", {}) if mm is Dictionary else {}
	var label_of := func(k: String) -> String: return str(mt.get(k, {}).get("label", ""))
	check(data.types.has("camp") and data.types.has("waypoint"), "camp and waypoint marker types loaded (%d types)" % data.types.size())
	check(data.types["camp"].label == label_of.call("camp") and data.types["workbench"].label == label_of.call("workbench") and data.types["campfire"].label == label_of.call("campfire"), "cultivation labels (%s, %s, %s)" % [label_of.call("camp"), label_of.call("workbench"), label_of.call("campfire")])
	check(data.types["loot_common"].label == label_of.call("loot_common") and data.types["enemy"].label == label_of.call("enemy") and data.types["elite"].label == label_of.call("elite"), "cultivation loot and foe labels")
	var expected_title := str(mm.get("map_title", "")) if mm is Dictionary else ""
	check(expected_title != "" and str(data.info.get("map_title", "")) == expected_title, "the map is titled %s" % expected_title)

	# --- every type has its own glyph; every glyph triangulates and draws
	var glyphs := {}
	for t in data.type_list:
		glyphs[MapArt.glyph_of(data, t)] = t
	check(glyphs.size() == data.type_list.size(), "every marker type has a distinct glyph (%d/%d)" % [glyphs.size(), data.type_list.size()])
	check(MapArt.glyph_of(data, "waypoint") != MapArt.glyph_of(data, "quest"), "the waypoint glyph is distinct from the quest glyph")
	check(MapArt.color_of(data, "waypoint") != MapArt.color_of(data, "quest"), "the waypoint colour is distinct from the quest colour")
	var built := true
	for g in MapArt._glyphs:
		var gl: Array = MapArt._glyphs[g]
		var idx: PackedInt32Array = (gl[2].surface_get_arrays(0)[Mesh.ARRAY_INDEX] as PackedInt32Array)
		built = built and idx.size() >= 3
	check(built, "all %d glyphs triangulate" % MapArt._glyphs.size())
	var probe := GlyphProbe.new()
	probe.glyphs = MapArt._glyphs.keys()
	root.add_child(probe)
	probe.queue_redraw()
	await _frames(2)
	check(probe.drew, "every glyph draws without a script error")
	probe.queue_free()
	var missing: Array = []
	if mm is Dictionary:
		for k in mm.get("marker_types", {}):
			var gname := str(mm.marker_types[k].get("glyph", ""))
			if not MapArt._glyphs.has(gname):
				missing.append("%s:%s" % [k, gname])
	check(missing.is_empty(), "every glyph name in map_markers.json exists (%s)" % str(missing))
	var site_glyph := str(mt.get("site", {}).get("glyph", ""))
	check(site_glyph != "" and MapArt.glyph_of(data, "site") == site_glyph and MapArt._glyphs.has(site_glyph), "the site glyph is a real pagoda, not the square fallback")

	# --- landmarks: data/lore.json exists and sites show their name_map.json "sites" names
	check(FileAccess.file_exists("res://data/lore.json"), "data/lore.json exists")
	var sites := data.places.filter(func(m): return m.type == "site")
	var nm: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/name_map.json"))
	var expected: Array = nm.get("sites", {}).values() if nm is Dictionary else []
	expected.sort()
	var shown := sites.map(func(m): return m.label)
	shown.sort()
	check(not expected.is_empty() and shown == expected, "sites show the name_map.json \"sites\" names (%s)" % str(shown))
	check(sites.any(func(m): return m.label == data.mapped_name("Freight Switchyard")), "sites are mapped through MapData.mapped_name")

	# --- N expands and collapses the round minimap with a tween
	_key(KEY_N)
	await _frames(2)
	check(mini.expanded, "N expands the minimap")
	await create_timer(0.4).timeout
	check(is_equal_approx(mini.frame.scale.x, Minimap.EXPAND_SCALE), "the minimap grew to %.1fx (%.2f)" % [Minimap.EXPAND_SCALE, mini.frame.scale.x])
	check(is_equal_approx(mini.rim_scale, Minimap.EXPAND_SCALE), "rim text keeps its size while expanded")
	var hud := main.get_node("HUD")
	var tracker: Control = hud.get("tracker")
	check(tracker.offset_top > 300.0, "the quest tracker slid down under the big minimap (%.0f)" % tracker.offset_top)
	mini.set_expanded(false)
	await create_timer(0.4).timeout
	check(not mini.expanded and is_equal_approx(mini.frame.scale.x, 1.0), "set_expanded(false) shrinks it back")
	check(is_equal_approx(tracker.offset_top, 224.0), "the tracker slid back (%.0f)" % tracker.offset_top)

	# --- a far waypoint clamps to the rim with its distance (the draw path runs, no errors)
	var p0 := Vector2(player.global_position.x, player.global_position.z)
	data.set_waypoint(Vector2(clampf(p0.x + 45.0, -60.0, 60.0), clampf(p0.y + 45.0, -60.0, 60.0)))
	mini.redraw_marks()
	await _frames(2)
	var full := main.get_node_or_null("WorldMap") as WorldMap
	var wp_type := WorldMap.marker_type(data, data.waypoint) if full != null else "quest"
	check(full != null and wp_type == "waypoint", "the full map draws the player's waypoint as the waypoint pin, not the quest glyph")
	check(MapArt.glyph_of(data, wp_type) == MapArt.glyph_of(data, "waypoint") and MapArt.color_of(data, wp_type) == MapArt.color_of(data, "waypoint") and MapArt.glyph_of(data, "waypoint") != MapArt.glyph_of(data, "quest"), "waypoint pin glyph and colour are used (not the quest ones)")
	var qmark := data.add_marker("quest", Vector3(-40, 0, -40), "Test quest")
	check(WorldMap.marker_type(data, qmark) == "quest" and WorldMap.marker_type(data, data.waypoint) == "waypoint", "a plain quest marker keeps the quest type while the waypoint is the pin")
	data.remove_marker(qmark)
	check(data.waypoint != null and mini.project(Vector3(data.waypoint.pos.x, 0, data.waypoint.pos.y)).z == 1.0, "a far waypoint clamps to the rim")
	data.clear_waypoint()

	# --- the beacon: hidden, then planted on the terrain at the waypoint, fading up close
	check(not beacon.visible, "the beacon is hidden while there is no waypoint")
	player.global_position = Vector3(-50, 2, -50)
	data.set_waypoint(Vector2(30, 30))
	await _frames(2)
	check(beacon.visible, "the beacon appears with the waypoint")
	var h := terrain.data.get_height(Vector3(30, 0, 30)) if terrain and terrain.data else 0.0
	check(absf(beacon.global_position.x - 30.0) < 0.01 and absf(beacon.global_position.z - 30.0) < 0.01 and absf(beacon.global_position.y - h) < 0.01, "the beacon stands on the terrain at the waypoint (y %.2f)" % beacon.global_position.y)
	check(beacon.fade > 0.95, "the beacon is at full strength far away (%.2f)" % beacon.fade)
	player.global_position = Vector3(30, player.global_position.y, 27)  # 3 m off
	await _frames(2)
	check(beacon.fade > 0.3 and beacon.fade < 0.7, "the beacon fades within 4 m (%.2f at 3 m)" % beacon.fade)
	player.global_position = Vector3(30, player.global_position.y, 29.2)  # inside 2 m
	await _frames(3)
	check(data.waypoint == null and not beacon.visible, "standing on the waypoint clears it and hides the beacon")
	player.global_position = Vector3(0, 2, 0)
	await _frames(2)

	# --- a sect camp marker draws with the tent glyph
	var camp := data.add_marker("camp", Vector3(-40, 0, -40), "Test sect camp")
	mini.redraw_marks()
	await _frames(2)
	check(data.extra.has(camp) and MapArt.glyph_of(data, "camp") == str(mt.get("camp", {}).get("glyph", "")), "a sect camp marker draws with the tent glyph")
	data.remove_marker(camp)

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)