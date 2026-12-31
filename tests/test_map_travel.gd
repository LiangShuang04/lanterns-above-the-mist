extends SceneTree
## Spirit-array fast travel, region discovery and player margin notes:
## godot --headless --path . --script res://tests/test_map_travel.gd
## Uses its own user://map_travel_test.cfg and deletes it afterwards.

const TEST_CFG := "user://map_travel_test.cfg"
const ROUNDTRIP_CFG := "user://map_travel_roundtrip.cfg"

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
		push_error("map travel test suite timed out")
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

func _rm(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _run() -> void:
	root.size = Vector2i(1280, 720)
	_rm(TEST_CFG)
	_rm(ROUNDTRIP_CFG)
	FastTravel.default_cfg_path = TEST_CFG
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(6)
	var world := main.get_node_or_null("World") as Node3D
	var data := main.get_node_or_null("MapData") as MapData
	var full := main.get_node_or_null("WorldMap") as WorldMap
	var player := main.get_node("Player") as CharacterBody3D
	check(data != null and full != null and player != null, "world, map data and full map are present")
	if data == null or full == null or player == null:
		quit(1)
		return
	var ft := data.travel
	check(ft != null and ft.get_parent() == data, "MapData creates the FastTravel node (no world.gd hook)")
	if ft == null:
		quit(1)
		return
	check(ft.cfg_path == TEST_CFG, "the test config path is used (%s)" % ft.cfg_path)
	var rig := player.get_node("CameraRig") as Node3D

	# --- 1. data/map_travel.json: four original spirit arrays on open ground away from ruins
	var raw: Dictionary = _json("res://data/map_travel.json")
	check(raw is Dictionary and raw.get("arrays", []).size() == 4, "4 spirit arrays in map_travel.json")
	check(ft.arrays.size() == 4, "FastTravel loaded 4 arrays")
	var ids := {}
	var names := {}
	var open_ok := true
	var spread_ok := true
	for a in ft.arrays:
		ids[a.id] = true
		names[a.name] = true
		var p: Vector2 = a.pos
		if absf(p.x) > 55.0 or absf(p.y) > 55.0 or p.length() < 6.0:
			spread_ok = false
		for r in data.ruins:
			if (r as Rect2).grow(2.5).has_point(p):
				open_ok = false
	for i in ft.arrays.size():
		for j in range(i + 1, ft.arrays.size()):
			if (ft.arrays[i].pos as Vector2).distance_to(ft.arrays[j].pos) < 12.0:
				spread_ok = false
	check(ids.size() == 4 and names.size() == 4, "array ids and names are unique")
	check(spread_ok, "arrays are spread over the map, clear of the start")
	check(open_ok, "arrays sit on open ground, away from ruins")

	# --- 1b. story names: sites through name_map.json "sites", regions/notes fit lore.json places
	var name_map: Dictionary = _json("res://data/name_map.json")
	var site_map: Dictionary = name_map.get("sites", {}) if name_map is Dictionary else {}
	var landmarks: Dictionary = _json("res://data/landmarks.json")
	var lore: Dictionary = _json("res://data/lore.json")
	var place_names := {}
	if lore is Dictionary:
		for p in lore.get("places", []):
			if p is Dictionary and str(p.get("name", "")) != "":
				place_names[str(p.name).to_lower()] = true
	var sites_mapped := true
	var sites_expected := {}
	if landmarks is Dictionary and site_map is Dictionary:
		for k in site_map:
			sites_expected[str(site_map[k])] = true
	var site_marks: Array = data.places.filter(func(m): return m.type == "site")
	for m in site_marks:
		if site_map.has(str(m.label)) or not sites_expected.has(str(m.label)):
			sites_mapped = false
	check(site_marks.size() == 6 and sites_mapped and sites_expected.size() == 6, "every site name on the map is a name_map.json site target (%s)" % str(site_marks.map(func(m): return m.label)))
	var ruins_mapped := true
	if landmarks is Dictionary and landmarks.get("ruins") is Dictionary:
		for i in data.ruins.size():
			var nm := str(landmarks.ruins.get("Ruin%02d" % i, {}).get("name", ""))
			if str(data.ruin_names[i]) != data.mapped_name(nm) or (site_map.has(str(data.ruin_names[i]))):
				ruins_mapped = false
	check(ruins_mapped, "ruin/landmark names shown on the map go through name_map.json sites")
	var layout: Dictionary = _json("res://data/map_layout.json")
	var regions_fit: bool = layout is Dictionary and layout.get("regions", []).size() == 6
	var notes_fit: bool = layout is Dictionary and layout.get("notes", []).size() == 8
	var old_words := ["Cinder Junction", "Bone Orchard", "Ashfall Ridge", "Dead Signal Mesa", "Slag Hollow", "Rustwater Flats", "raider", "depot", "Barrel dump", "rust", "Cloudrift", "Bamboo Hush", "Pine-Lantern", "Bellwater", "Cranesleep", "Frostreed"]
	if layout is Dictionary:
		for r in layout.get("regions", []):
			var nm := str(r.get("name", ""))
			if not place_names.has(nm.to_lower()):
				regions_fit = false
		for n in layout.get("notes", []):
			var txt := str(n.get("text", ""))
			if txt.strip_edges() == "":
				notes_fit = false
			for w in old_words:
				if txt.contains(w) or str(layout.get("regions", [])).contains(w):
					notes_fit = false
	check(regions_fit, "the six region names come from lore.json places (%s)" % str(layout.get("regions", []).map(func(r): return r.get("name", ""))))
	check(notes_fit, "margin notes fit the lore places and carry no old-world wording")

	# --- visuals: glowing rune circle with ripple shader and a light
	var shader_ok := true
	var meshes_ok := true
	var lights_ok := true
	for a in ft.arrays:
		var mi: MeshInstance3D = a.node
		var light: OmniLight3D = a.light
		if mi == null or not mi.is_inside_tree() or mi.get_parent().name != FastTravel.ARRAY_NODE:
			meshes_ok = false
			continue
		if light == null or not light.is_inside_tree() or light.shadow_enabled:
			lights_ok = false
		var mat := mi.material_override as ShaderMaterial
		if mat == null or mat.shader == null:
			shader_ok = false
			continue
		var code := mat.shader.code
		if not (code.contains("ripple") and code.contains("TIME") and code.contains("attuned")):
			shader_ok = false
	check(meshes_ok, "all four rune circles are built in the world")
	check(lights_ok, "each array has a glow light without shadows")
	check(shader_ok, "the spirit-array shader draws rings, runes and a TIME ripple")
	check(data.types.has("travel") and MapArt.glyph_of(data, "travel") == "diamond", "a spirit-array marker type is available")

	# --- 2. region discovery: banner, signal, duck-typed insight, once only, persisted
	var discovered_events: Array = []
	var on_region := func(nm: String) -> void: discovered_events.append(nm)
	ft.region_discovered.connect(on_region)
	var prog := root.get_node_or_null("Progression")
	var xp_events: Array = []
	if prog and prog.has_signal("xp_gained"):
		prog.connect("xp_gained", func(amount: int, source: String, _at: Vector3) -> void: xp_events.append([amount, source]))
	var target_region := "The Ninth Lantern"
	var region_idx := ft.region_names.find(target_region)
	check(region_idx >= 0, "region layout has The Ninth Lantern")
	if region_idx < 0:
		quit(1)
		return
	var rc: Vector2 = ft.region_centers[region_idx]
	player.global_position = ft._ground_point(rc)
	await _wait(0.4)
	check(ft.discovered.has(target_region), "reaching a region discovers it (%s)" % target_region)
	check(discovered_events == [target_region], "region_discovered(name) is emitted once with the region name")
	check(ft.banner != null and ft.banner.visible and ft.banner_label.text == target_region, "a calligraphy banner shows the region name")
	check(ft.banner_label.get_theme_font("font") is Font and ft.banner_top.text == "ENTERING", "the banner is lettered in the map calligraphy")
	var insight_ok := true
	if prog and prog.has_method("add_xp"):
		insight_ok = xp_events.any(func(e): return int(e[0]) == ft.insight and str(e[1]) == "discover_region")
	else:
		insight_ok = not ft._grant_insight("Test Region")
	check(insight_ok, "insight is granted through the progression API duck-typed (or skipped when absent)")
	var cfg := ConfigFile.new()
	check(cfg.load(ProjectSettings.globalize_path(TEST_CFG)) == OK and bool(cfg.get_value("regions", target_region, false)), "discovered region is saved in the cfg")
	# leaving and returning does not discover it again
	player.global_position = ft._ground_point(Vector2(0, 0))
	await _wait(0.35)
	player.global_position = ft._ground_point(rc)
	await _wait(0.4)
	check(discovered_events.size() == 1, "returning to a discovered region does not trigger again")

	# --- 3. attuning by walking into an array
	player.global_position = ft._ground_point(Vector2(0, 0))
	await _wait(0.3)
	var attuned_events: Array = []
	ft.array_attuned.connect(func(id: String, nm: String) -> void: attuned_events.append([id, nm]))
	var a0: Dictionary = ft.arrays[0]
	check(not ft.attuned.has(a0.id), "array starts un-attuned")
	player.global_position = ft._ground_point(a0.pos)
	await _wait(0.4)
	check(ft.attuned.has(a0.id), "walking into the array attunes it")
	check(attuned_events.size() == 1 and attuned_events[0][1] == a0.name, "array_attuned fires with the array name")
	check(is_equal_approx(float((a0.mat as ShaderMaterial).get_shader_parameter("attuned")), 1.0), "the attuned rune circle lights up")
	check((a0.light as OmniLight3D).light_energy > 0.9, "the attuned array's glow brightens")
	var marker_ok := data.extra.any(func(m): return m.id == "travel:" + str(a0.id) and m.label == str(a0.name) and m.type == "travel")
	check(marker_ok, "the attuned array places a map marker")
	check(ft.last_toast.contains(str(a0.name)), "attuning shows a toast through the Interactor (%s)" % ft.last_toast)
	check(not ft.attuned.has(ft.arrays[1].id), "other arrays stay un-attuned")
	check(cfg.load(ProjectSettings.globalize_path(TEST_CFG)) == OK and bool(cfg.get_value("attuned", str(a0.id), false)), "attuned array is saved in the cfg")

	# --- 4. round-trip persistence with its own cfg file
	var saver := FastTravel.new()
	saver.cfg_path = ROUNDTRIP_CFG
	saver.attuned = {"dewglass": true}
	saver.discovered = {"The Mistsea": true}
	saver.notes = [{"pos": Vector2(4.5, -3.25), "text": "Test note"}]
	check(saver.save_cfg() and FileAccess.file_exists(ROUNDTRIP_CFG), "a FastTravel writes its cfg file")
	var loader := FastTravel.new()
	loader.cfg_path = ROUNDTRIP_CFG
	loader._load_data()
	loader._load_layout()
	loader.load_cfg()
	check(loader.attuned.has("dewglass") and loader.discovered.has("The Mistsea"), "attuned arrays and discovered regions load back")
	check(loader.notes.size() == 1 and loader.notes[0].text == "Test note" and loader.notes[0].pos.distance_to(Vector2(4.5, -3.25)) < 0.001, "player notes load back with position and text")
	saver.free()
	loader.free()

	# --- 5. fast travel from the full map: confirm, enemy/combat block, fade, camera
	for e in get_nodes_in_group("enemy"):
		e.queue_free()
	await _frames(3)
	ft._intensity = 0.0
	player.global_position = ft._ground_point(Vector2(0, 0))
	await _wait(0.35)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_key(KEY_M)
	await _wait(0.35)
	check(full.is_open and paused, "the full map opens")
	var sheet_at := full.world_to_sheet(a0.pos)
	check(full.travel_target_at_screen(sheet_at) == str(a0.id), "left-clicking the attuned array marker finds it")
	check(full.travel_target_at_screen(full.world_to_sheet(ft.arrays[1].pos)) == "", "un-attuned arrays are not travel targets")
	check(full.request_travel(str(a0.id)) and full.pending_travel == str(a0.id), "requesting travel opens the confirmation")
	check(not full.request_travel(str(ft.arrays[1].id)), "travel to an un-attuned array is refused")

	var enemy := Node3D.new()
	enemy.name = "TestEnemy"
	enemy.add_to_group("enemy")
	main.add_child(enemy)
	enemy.global_position = player.global_position + Vector3(4, 0, 0)
	check(ft.enemy_near() and ft.can_travel(str(a0.id)) == "enemy", "an enemy within 15 m blocks travel")
	var before_block := player.global_position
	var blocked: bool = full.confirm_travel()
	await _frames(2)
	check(not blocked and full.is_open and player.global_position.distance_to(before_block) < 0.01, "blocked travel keeps the map open and the player in place")
	check(ft.last_toast.contains("enemies near"), "blocked travel explains why (%s)" % ft.last_toast)
	enemy.global_position = player.global_position + Vector3(20, 0, 0)
	check(not ft.enemy_near(), "an enemy 20 m away does not block travel")
	var old_intensity: float = ft._intensity
	ft._intensity = 0.6
	check(ft.can_travel(str(a0.id)) == "combat", "being in combat blocks travel")
	ft._intensity = old_intensity

	var travelled_events: Array = []
	ft.travelled.connect(func(id: String) -> void: travelled_events.append(id))
	full.request_travel(str(a0.id))
	var yaw_before: float = rig.get("yaw")
	var ok: bool = full.confirm_travel()
	check(ok, "confirming travel starts the trip")
	check(not full.is_open and not paused, "the map closes and the game unpauses for travel")
	check(ft.flight != null and ft.flight.is_flying(), "travel starts a sword flight")
	ft.flight.set_process(false)
	var step := 1.0 / 60.0
	for i in 30:
		ft.flight.advance(step)
	check(ft.flight.is_flying() and ft.flight.progress() > 0.05 and ft.flight.progress() < 0.5, "the sword flight is under way after 0.5 s (p=%.2f)" % ft.flight.progress())
	check(absf(ft.fade.modulate.a) < 0.02, "the old fade is not used")
	var dest := ft._ground_point(a0.pos)
	check(player.global_position.distance_to(dest) > 1.0, "the player is still airborne before arrival")
	ft.flight.skip()
	await _frames(2)
	check(player.global_position.distance_to(dest) < 0.4, "the player is moved to the chosen spirit array (%.1f m off)" % player.global_position.distance_to(dest))
	check(player.velocity.length() < 0.05, "the player arrives still (no fling)")
	var rig_off := rig.global_position.distance_to(player.global_position + Vector3.UP * 1.5)
	check(rig_off < 0.5 and absf(float(rig.get("yaw")) - yaw_before) < 0.001, "the camera follows the player without shake (%.2f m, yaw %.3f)" % [rig_off, float(rig.get("yaw"))])
	check(absf(ft.fade.modulate.a) < 0.02 and not ft.is_travelling(), "the flight finishes and travel ends")
	check(travelled_events == [str(a0.id)], "travelled fires with the destination id")
	check(ft.last_toast.contains(str(a0.name)), "arrival shows a toast (%s)" % ft.last_toast)
	enemy.queue_free()
	await _frames(2)

	# --- 6. player notes: T opens a LineEdit, Enter keeps, max 20, right-click removes
	_key(KEY_M)
	await _wait(0.35)
	check(full.is_open, "map reopened for notes")
	var note_world := Vector2((a0.pos as Vector2).x + 5.0, (a0.pos as Vector2).y - 5.0)
	full._set_pointer_sheet(full.world_to_sheet(note_world))
	_key(KEY_T)
	await _frames(1)
	check(full.is_editing_note() and full.note_edit.visible, "T opens the note editor at the pointer")
	check(full.note_edit.max_length == ft.note_max_length, "the note editor caps the length (%d)" % full.note_edit.max_length)
	full.note_edit.text = "Spirit herbs grow here."
	full.commit_note("Spirit herbs grow here.")
	await _frames(2)
	check(not full.is_editing_note() and not full.note_edit.visible, "the editor closes after keeping the note")
	check(ft.notes.size() == 1 and ft.notes[0].text == "Spirit herbs grow here.", "the note is stored")
	check(data.player_notes.size() == 1 and data.player_notes[0].label == "Spirit herbs grow here.", "the map data carries the player note")
	check(cfg.load(ProjectSettings.globalize_path(TEST_CFG)) == OK and int(cfg.get_value("notes", "count", 0)) == 1, "the note is saved in the cfg")
	full.ink._ensure_placement()
	var drawn_note := false
	for i in full.ink._l_text.size():
		if full.ink._l_kind[i] == full.ink.K_PNOTE and full.ink._l_text[i] == "Spirit herbs grow here.":
			drawn_note = true
	check(drawn_note, "the note is drawn as a margin note on the scroll")
	# Esc cancels editing without closing the map
	_key(KEY_T)
	await _frames(1)
	check(full.is_editing_note(), "T starts a second note")
	full.note_edit.text = "typo"
	_key(KEY_ESCAPE)
	await _frames(1)
	check(not full.is_editing_note() and full.is_open, "Esc cancels the note editor and keeps the map open")
	check(ft.notes.size() == 1, "a cancelled note is not stored")
	# max 20
	var added := 0
	for i in 25:
		if ft.add_note(Vector2(-20.0 + i * 1.5, 20.0), "note %d" % i):
			added += 1
	check(ft.notes.size() == ft.max_notes and added == ft.max_notes - 1, "notes stop at the maximum of %d (added %d)" % [ft.max_notes, added])
	check(not ft.add_note(Vector2(2, 2), "overflow"), "a 21st note is refused")
	check(not ft.add_note(Vector2(2, 2), "   "), "an empty note is refused")
	full._invalidate()
	full.ink.queue_redraw()
	await _frames(2)
	# right-click on the first note removes it (and not the waypoint)
	var note_sheet := full.world_to_sheet(ft.notes[0].pos)
	var wp_before: MapData.Mark = data.waypoint
	var removed := full.remove_note_at_screen(note_sheet)
	await _frames(1)
	check(removed and ft.notes.size() == ft.max_notes - 1, "right-clicking a note removes it")
	check(data.waypoint == wp_before, "removing a note does not place a waypoint")
	full._set_pointer_sheet(Vector2.INF)
	full.close()
	await _wait(0.35)

	# --- 7. the sensing path stays cheap and allocation-free
	player.global_position = ft._ground_point(Vector2(0, 0))
	await _frames(2)
	var objs := Performance.get_monitor(Performance.OBJECT_COUNT)
	var t0 := Time.get_ticks_usec()
	for i in 300:
		ft._tick = 0.0
		ft._process(0.001)
	var per := (Time.get_ticks_usec() - t0) / 300.0 / 1000.0
	check(Performance.get_monitor(Performance.OBJECT_COUNT) == objs, "fast-travel sensing allocates no objects")
	check(per < 0.3, "fast-travel sensing costs < 0.3 ms per tick (%.4f ms)" % per)

	if full.is_open:
		full.close()
		await _wait(0.35)
	_rm(TEST_CFG)
	_rm(ROUNDTRIP_CFG)
	check(not FileAccess.file_exists(TEST_CFG) and not FileAccess.file_exists(ROUNDTRIP_CFG), "the test cfg files are deleted")
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
