extends SceneTree
## Ink-scroll map tests: godot --headless --path . --script res://tests/test_map_scroll.gd
## Covers the cultivation wording, the scroll shader/art, the title slip and seal, the
## scroll unroll animation, waypoint distance labels clear of site names and the frame cost.

var failures := 0

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("map scroll test suite timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _wait(s: float) -> void:
	await create_timer(s, true).timeout

func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	Input.parse_input_event(e)
	var up := e.duplicate() as InputEventKey
	up.pressed = false
	Input.parse_input_event(up)

func _json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	return JSON.parse_string(f.get_as_text()) if f else null

func _labels_under(n: Node, out: Array[String]) -> void:
	if n is Label:
		out.append((n as Label).text)
	for c in n.get_children():
		_labels_under(c, out)

func _run() -> void:
	root.size = Vector2i(1280, 720)
	# --- wording helper: lore.json title when present, else the cultivation fallback
	check(ScrollArt.resolve_title({"title": "Record of Quiet Peaks"}) == "Record of Quiet Peaks", "a lore.json title is used")
	check(ScrollArt.resolve_title({}) == "Map of the Nine Mists", "a missing lore title falls back to Map of the Nine Mists")
	check(ScrollArt.resolve_title("not a dict") == "Map of the Nine Mists", "a malformed lore file falls back safely")
	check(ScrollArt.map_title("res://data/does_not_exist.json") == "Map of the Nine Mists", "map_title falls back when lore.json is absent")
	check(ScrollArt.vertical_text("Mist Vale") == "Mist\nVale", "vertical_text stacks one whole word per line")
	check(ScrollArt.vertical_text("Map of the Nine Mists") == "Map\nof\nthe\nNine\nMists", "the title stacks its five words")

	# --- layout data: original cultivation names, same six regions and eight anchors
	var layout: Dictionary = _json("res://data/map_layout.json")
	check(layout is Dictionary and layout.get("regions", []).size() == 6, "6 regions in map_layout.json")
	check(layout is Dictionary and layout.get("notes", []).size() == 8, "8 margin notes in map_layout.json")
	var want_regions := [Vector2(-38, -40), Vector2(32, -44), Vector2(-40, 18), Vector2(36, -16), Vector2(-30, 48), Vector2(30, 44)]
	var want_anchors := ["track", "Ruin01", "Ruin18", "Ruin15", "car0", "barrels0", "Ruin16", "edge"]
	var old_words := ["Cinder Junction", "Bone Orchard", "Ashfall Ridge", "Dead Signal Mesa", "Slag Hollow", "Rustwater Flats", "Ghoulish", "Ghouls", "raider", "depot", "Barrel dump", "rust"]
	var coords_ok := true
	var names_ok := true
	var words_ok := true
	if layout is Dictionary:
		var regs: Array = layout.get("regions", [])
		for i in mini(regs.size(), 6):
			var at: Array = regs[i].get("at", [])
			if at.size() != 2 or not is_equal_approx(float(at[0]), want_regions[i].x) or not is_equal_approx(float(at[1]), want_regions[i].y):
				coords_ok = false
			var nm := str(regs[i].get("name", ""))
			if nm.strip_edges() == "":
				names_ok = false
			for w in old_words:
				if nm.contains(str(w)):
					words_ok = false
		var notes: Array = layout.get("notes", [])
		for i in mini(notes.size(), 8):
			if str(notes[i].get("anchor", "")) != want_anchors[i]:
				coords_ok = false
			for w in old_words:
				if str(notes[i].get("text", "")).contains(str(w)):
					words_ok = false
	check(coords_ok, "regions and notes keep their coordinates and anchors")
	check(names_ok, "every region has a name")
	check(words_ok, "no old wasteland names or wording remain in the layout")

	# --- the living map
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(6)
	var full := main.get_node_or_null("WorldMap") as WorldMap
	var data := main.get_node_or_null("MapData") as MapData
	var player := main.get_node("Player") as CharacterBody3D
	check(full != null and data != null, "full map and map data are in the world")
	if full == null or data == null:
		quit(1)
		return
	var me_xz := func() -> Vector2: return Vector2(player.global_position.x, player.global_position.z)

	# --- title from lore.json (or fallback), vertical, with a red seal
	var want_title := ScrollArt.map_title()
	check(full.title_text == want_title, "the map title comes from lore.json or the fallback (%s)" % full.title_text)
	if FileAccess.file_exists("res://data/lore.json"):
		var lore: Variant = _json("res://data/lore.json")
		if lore is Dictionary and lore.has("title"):
			check(full.title_text == str(lore.title).strip_edges(), "title matches res://data/lore.json")
	else:
		check(full.title_text == "Map of the Nine Mists", "no lore.json yet: title is Map of the Nine Mists")
	check(full.title.text.contains("\n") and full.title.text == ScrollArt.vertical_text(want_title), "the title is stacked one word per line")
	check(full.title.text.split("\n").size() == want_title.split(" ", false).size(), "every title word has its own line (%s)" % full.title.text.replace("\n", " / "))
	check(full.title_panel != null and full.title_rect().size.x > 100.0 and full.title_rect().end.y <= full.sheet.size.y, "title slip is measured and inside the scroll (%s)" % str(full.title_rect()))
	check(full.seal != null and full.seal_rect.size.x >= 40.0 and full.seal_rect.size.y >= 40.0, "a cinnabar seal is stamped on the title slip (%s)" % str(full.seal_rect))
	check(full.seal_rect.position.y >= full.title_panel.position.y + full.title.position.y + full.title.size.y - 1.0, "the seal sits below the title")
	check(Rect2(Vector2.ZERO, full.sheet.size).encloses(full.seal_rect), "the seal stays on the scroll")

	# --- scroll shader: rollers, silk mounting, mist, stone road and ink painting
	var mat := full.paper.material as ShaderMaterial
	check(mat != null and mat.shader != null, "the paper uses a ShaderMaterial")
	var code := mat.shader.code if mat != null and mat.shader != null else ""
	check(code.contains("roller_paint") and code.contains("ROLLER_W"), "the scroll shader paints wooden rollers")
	check(code.contains("silk_paint"), "the scroll shader paints silk mounting")
	check(code.contains("mist") and code.contains("fogged") and code.contains("fbm") and code.contains("fog_at"), "the shader paints soft continuous mist bands over unexplored ground")
	check(code.contains("stone pilgrim road") and code.contains("track_z"), "the old rail is drawn as a stone pilgrim road")
	check(code.contains("water") and code.contains("contour"), "ink mountains and water come from the terrain")
	check(mat.get_shader_parameter("terrain") != null and mat.get_shader_parameter("fog") != null, "terrain and fog textures are bound")
	check(not code.contains("crease"), "the folded-sheet creases are gone")

	# --- words: hint, legend, mist row, regions and notes loaded
	check(full.hint.text == WorldMap.HINT_TEXT and full.hint.text.contains("scroll"), "the hint is in cultivation scroll wording")
	check(full.fog_tip.text == WorldMap.FOG_TEXT and full.fog_tip.text.contains("Mist"), "the fog hint speaks of mist")
	var labels: Array[String] = []
	_labels_under(full.legend, labels)
	var has_scroll_legend := false
	var has_mist_row := false
	var has_road_row := false
	var has_old_word := false
	for t in labels:
		if t.contains("Scroll Legend"):
			has_scroll_legend = true
		if t == "Mist":
			has_mist_row = true
		if t == "Pilgrim Road":
			has_road_row = true
		if t.contains("Wasteland") or t.contains("Unexplored"):
			has_old_word = true
	check(has_scroll_legend, "the legend is titled Scroll Legend")
	check(has_mist_row, "the fog row is called Mist")
	check(has_road_row, "the old rail row is called Pilgrim Road")
	check(not has_old_word, "no Wasteland / Unexplored wording is left in the legend")
	check(data.regions.size() == 6 and data.notes.size() == 8, "the map shows 6 regions and 8 notes")
	var region_names_ok := true
	if layout is Dictionary:
		var regs: Array = layout.get("regions", [])
		for i in mini(regs.size(), data.regions.size()):
			if data.regions[i].label != str(regs[i].get("name", "")).to_upper():
				region_names_ok = false
	check(region_names_ok, "the map uses the new region names")

	# --- 1. scroll unroll animation (scale.x eases from a rolled strip to the full sheet)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_key(KEY_M)
	await _frames(1)
	check(full.is_open and full.visible and paused, "M opens the map")
	check(full.root.modulate.a < 0.9 and full.sheet.scale.x < 0.5, "the scroll starts rolled and faded (a=%.2f sx=%.2f)" % [full.root.modulate.a, full.sheet.scale.x])
	var a0: float = full.root.modulate.a
	var sx0: float = full.sheet.scale.x
	await _wait(0.07)
	check(full.root.modulate.a > a0 and full.sheet.scale.x > sx0, "the unroll tween runs while the tree is paused (sx %.2f→%.2f)" % [sx0, full.sheet.scale.x])
	await _wait(0.4)
	check(absf(full.root.modulate.a - 1.0) < 0.02 and full.sheet.scale.distance_to(Vector2.ONE) < 0.02, "the scroll finishes fully unrolled")
	check(absf(full.sheet.rotation) < 0.0001, "no tilt or screen-shake rotation is left on the sheet")
	_key(KEY_M)
	await _wait(0.35)
	check(not full.is_open and not full.visible and not paused, "closing rolls it back up and hides it")
	_key(KEY_M)
	await _wait(0.45)

	# --- 2. waypoint distance stays clear of site names at several zooms
	var site: MapData.Mark = null
	for m in data.places:
		if m.type == "site":
			site = m
			break
	check(site != null, "a site exists for the waypoint check")
	if site != null:
		player.global_position = Vector3(site.pos.x - 10.0, player.global_position.y, site.pos.y + 8.0)
		await _frames(3)
		data.reveal_around(Vector3(site.pos.x, 0, site.pos.y), true)
		data.refresh()
		await _frames(1)
		var overlaps := 0
		var missing := 0
		for z in [1.0, 1.6, 2.5]:
			data.clear_waypoint()
			full.set_zoom(float(z))
			full.center = me_xz.call()
			full._clamp_center()
			full._apply_view()
			await _frames(1)
			full.set_waypoint_at_screen(full.world_to_sheet(site.pos) + Vector2(5, 4))
			await _frames(2)
			full.ink._ensure_placement()
			var wrect: Rect2 = full.ink.waypoint_label_rect()
			if data.waypoint == null or wrect.size.x <= 0.0 or full.ink._wp_dist == "":
				missing += 1
				continue
			var want_d := "%d m" % roundi(me_xz.call().distance_to(site.pos))
			if full.ink._wp_dist != want_d:
				missing += 1
			for sr in full.ink.site_label_rects():
				if wrect.intersects(sr):
					overlaps += 1
			for r in full.placed_label_rects():
				if r != wrect and r.intersects(wrect):
					overlaps += 1
		check(missing == 0, "the waypoint distance label is placed at 1×, 1.6× and 2.5×")
		check(overlaps == 0, "the waypoint distance never overlaps a site name or another label (%d)" % overlaps)
		data.clear_waypoint()
		full.set_zoom(1.6)
		full.center = me_xz.call()
		full._clamp_center()
		full._apply_view()
		await _frames(2)
		# a stacked loot cluster near the middle of the waypoint line: the distance label
		# must clear both its icon and its ×N count (both are hard rects)
		var midw: Vector2 = (me_xz.call() + site.pos) * 0.5
		var item_id := str(Game.items().all_items()[0].id)
		var spawned: Array[Pickup] = []
		for i in 4:
			var pk := Pickup.create(item_id, 1)
			main.add_child(pk)
			pk.global_position = Vector3(midw.x + 0.05 * i, player.global_position.y, midw.y + 0.05 * (i % 2))
			spawned.append(pk)
		await _frames(2)
		data.refresh()
		await _frames(1)
		full.set_waypoint_at_screen(full.world_to_sheet(site.pos) + Vector2(5, 4))
		await _frames(2)
		full.ink._ensure_placement()
		var wrect2: Rect2 = full.ink.waypoint_label_rect()
		var icon_hits := 0
		for ic in full.ink._icons:
			if wrect2.intersects(ic):
				icon_hits += 1
		check(full.cluster_count() >= 1, "a stacked loot cluster sits near the waypoint line (%d clusters)" % full.cluster_count())
		check(wrect2.size.x > 0.0 and icon_hits == 0, "the waypoint distance clears cluster icons and their ×N counts (%d hits)" % icon_hits)
		for pk in spawned:
			pk.queue_free()
		await _frames(2)
		data.refresh()
		data.clear_waypoint()
		await _frames(1)

	# --- 3. performance: the per-frame map path allocates nothing and stays cheap
	full._set_pointer_sheet(full.sheet.size * 0.4)
	await _frames(2)
	var objs := Performance.get_monitor(Performance.OBJECT_COUNT)
	var t0 := Time.get_ticks_usec()
	for i in 600:
		full._process(0.001)
	var per := (Time.get_ticks_usec() - t0) / 600.0 / 1000.0
	check(Performance.get_monitor(Performance.OBJECT_COUNT) == objs, "the map's per-frame path allocates no objects")
	check(per < 0.3, "the map's per-frame path costs < 0.3 ms (%.4f ms)" % per)
	full._set_pointer_sheet(Vector2.INF)

	full.close()
	await _wait(0.35)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
