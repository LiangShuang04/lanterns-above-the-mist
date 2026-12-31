extends SceneTree
## Story 001: a heard rumour marks a real place (map, minimap, journal, save/load).
##   godot --headless --path . --script res://tests/test_story_rumor.gd
## Uses its own user:// save folder and never writes inside res://.

const MAIN_SCENE := "res://scenes/main.tscn"
const TEST_SAVES := "user://story_rumor_test_saves"
const KING_A := "mistsea_ray"
const KING_B := "hollow_antler_king"

class KingStub extends Node3D:
	var enemy_id := ""
	var state := "idle"
	var health := 10.0

var failures := 0
var gs: Node
var main: Node3D
var data: MapData
var journal: Journal
var bestiary: Bestiary
var hud: Hud
var mini: Minimap
var full: WorldMap
var spawned: Array[Node3D] = []
var heard_line := ""

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("story rumor test suite timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _wipe(dir_path: String) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(dir_path))

func _spawn_king(id: String, at: Vector3) -> KingStub:
	var k := KingStub.new()
	k.name = "%s_stub" % id
	k.enemy_id = id
	root.add_child(k)
	k.global_position = at
	k.add_to_group("enemy")
	k.set_physics_process(false)
	spawned.append(k)
	return k

func _live_king(id: String) -> Node3D:
	var k := data.find_king(id)
	if k == null:
		k = _spawn_king(id, Vector3(24.0, 0.0, -28.0 if id == KING_A else 28.0))
	return k

func _rumor_marks(id: String) -> Array:
	return data.dynamic.filter(func(m): return m.type == "rumor" and str(m.id) == id)

func _run() -> void:
	root.size = Vector2i(1280, 720)
	gs = root.get_node("GameState")
	var real_dir: String = gs.save_dir
	gs.save_dir = TEST_SAVES
	gs.continue_on_start = false
	gs.autosave_enabled = false
	_wipe(TEST_SAVES)
	FastTravel.default_cfg_path = FastTravel.PROD_CFG
	Discoveries.default_cfg_path = Discoveries.PROD_CFG

	main = load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(30)
	data = main.get_node_or_null("MapData") as MapData
	journal = main.get_node_or_null("Journal") as Journal
	hud = main.get_node_or_null("HUD") as Hud
	mini = main.get_node_or_null("Minimap") as Minimap
	full = main.get_node_or_null("WorldMap") as WorldMap
	check(data != null and journal != null and hud != null and mini != null and full != null, "world has MapData, Journal, HUD, Minimap and WorldMap")
	if data == null or journal == null or hud == null or mini == null or full == null:
		_cleanup(real_dir)
		quit(1)
		return
	bestiary = journal.bestiary
	if "invulnerable" in main.get_node("Player"):
		main.get_node("Player").set("invulnerable", true)
	Game.vitals().reset()

	# --- AC-1: MapData is in group "map_data"; the rumour type is distinct
	check(data.is_in_group("map_data"), "MapData is in group map_data")
	var group_has := false
	for n in get_nodes_in_group("map_data"):
		if n == data:
			group_has = true
	check(group_has, "get_nodes_in_group('map_data') reaches MapData")
	check(data.types.has("rumor"), "map_markers.json defines the rumor marker type")
	check(MapArt.glyph_of(data, "rumor") != MapArt.glyph_of(data, "enemy") and MapArt.glyph_of(data, "rumor") != MapArt.glyph_of(data, "elite") and MapArt.glyph_of(data, "rumor") != MapArt.glyph_of(data, "quest") and MapArt.glyph_of(data, "rumor") != MapArt.glyph_of(data, "note"), "the rumor glyph is distinct from enemy, elite, quest and note")
	check(MapArt.color_of(data, "rumor") != MapArt.color_of(data, "enemy") and MapArt.color_of(data, "rumor") != MapArt.color_of(data, "quest"), "the rumor colour is distinct")
	var rumor_col := MapArt.color_of(data, "rumor")
	var other_same := false
	for k in data.types.keys():
		if str(k) != "rumor" and MapArt.color_of(data, str(k)) == rumor_col:
			other_same = true
	check(not other_same and rumor_col != Color("#d96bb0"), "the rumor colour differs from every other marker type and the old pink")
	check(data.types["rumor"].glyph == "rumor", "the rumor type points at the rumor glyph")
	check(not journal.has_method("_process"), "the journal updates its rumour line by signals, not in _process")

	var king_a := _live_king(KING_A)
	var king_b := _live_king(KING_B)
	king_a.global_position = Vector3(23.4, 0.0, -26.8)
	king_b.global_position = Vector3(-19.2, 0.0, 31.6)
	king_a.set_physics_process(false)
	king_b.set_physics_process(false)
	await _frames(2)

	# --- AC-1: hearing a rumour marks the living king's rounded area on the maps
	heard_line = ""
	var heard_cb := func(id: String, line: String):
		if id == KING_A:
			heard_line = line
	data.rumor_heard.connect(heard_cb)
	var fresh: bool = data.hear_rumor(KING_A)
	check(fresh, "hear_rumor('mistsea_ray') accepts a living beast king")
	check(heard_line != "" and heard_line == data.rumor_line(KING_A), "rumor_heard fires with the journal line (%s)" % heard_line)
	var marks := _rumor_marks(KING_A)
	check(marks.size() == 1, "one rumor mark is on the map for mistsea_ray (%d)" % marks.size())
	var mark: MapData.Mark = marks[0] if not marks.is_empty() else null
	var expected_pos := MapData._round_rumor(Vector2(23.4, -26.8))
	check(mark != null and mark.pos.distance_to(expected_pos) < 0.01, "the rumor mark sits at the rounded area of the living king (%s vs %s)" % [str(mark.pos) if mark else "none", str(expected_pos)])
	check(mark != null and mark.pos.distance_to(Vector2(23.4, -26.8)) <= MapData.RUMOR_ROUND_M, "the mark is rounded to a few metres")
	check(mark != null and mark.label == "Mistsea Ray Sovereign", "the rumor mark is labelled with the display name (%s)" % (mark.label if mark else ""))
	check(mark != null and mark.node == null, "the rumor mark is not tied to a live node (not a live tracker)")
	# a live tracker would follow the moved king; the mark stays put
	king_a.global_position = Vector3(41.0, 0.0, -44.0)
	data.refresh()
	marks = _rumor_marks(KING_A)
	check(marks.size() == 1 and marks[0].pos.distance_to(expected_pos) < 0.01, "the rumor mark does not follow the king when it moves")
	king_a.global_position = Vector3(23.4, 0.0, -26.8)

	# --- AC-4: a toast once for a new rumour
	check(hud.toast_label.text == heard_line and hud.toast_label.modulate.a > 0.5, "a new rumour shows a toast (%s)" % hud.toast_label.text)
	hud.toast_label.text = "sentinel"
	var again: bool = data.hear_rumor(KING_A)
	check(not again, "hearing the same rumour again is ignored")
	check(_rumor_marks(KING_A).size() == 1 and data.rumors.size() == 1, "repeated rumours do not duplicate the mark")
	check(hud.toast_label.text == "sentinel", "a repeated rumour does not toast again")
	var unknown: bool = data.hear_rumor("not_a_beast")
	check(not unknown and data.rumors.size() == 1 and _rumor_marks("not_a_beast").is_empty(), "unknown ids are ignored")

	# --- AC-2: the journal's bestiary entry shows the rumour line (even unseen)
	var heard_b: bool = data.hear_rumor(KING_B)
	check(heard_b and data.has_rumor(KING_B), "hear_rumor('hollow_antler_king') works too")
	check(not Bestiary.is_revealed(KING_A) and not Bestiary.is_revealed(KING_B), "neither king has been seen or killed yet")
	journal.visible = true
	journal.tabs.current_tab = 1
	bestiary.selected = KING_A
	bestiary.refresh()
	check(journal.rumor_line.text == data.rumor_line(KING_A), "the rumour line follows a bestiary selection change at once")
	await _frames(3)
	check(journal.rumor_line != null and journal.rumor_line.visible, "the bestiary entry shows a rumour line")
	var line_a: String = data.rumor_line(KING_A)
	var site_a := data.nearest_site(expected_pos)
	var dir_a := MapData.compass_dir(site_a.pos, expected_pos) if site_a != null else ""
	check(site_a != null and line_a.contains(site_a.label) and line_a.contains(dir_a), "the line names the nearest site and compass direction (%s)" % line_a)
	check(journal.rumor_line.text == line_a, "the journal shows the map's rumour line (%s)" % journal.rumor_line.text)
	bestiary.selected = KING_B
	bestiary.refresh()
	await _frames(3)
	var line_b: String = data.rumor_line(KING_B)
	check(journal.rumor_line.visible and journal.rumor_line.text == line_b and not Bestiary.is_revealed(KING_B), "an unseen beast still shows its rumour line (%s)" % journal.rumor_line.text)
	journal.selected = ""
	journal.visible = false
	await _frames(2)

	# --- AC-3: save/load through the existing map sidecar, reset on a new game
	var saves_ok: bool = gs != null and data.uses_slot_store
	check(saves_ok, "the map persists through save slots")
	var side := data.sidecar_path("rumor_test")
	if saves_ok:
		check(data.save_slot_state("rumor_test") and FileAccess.file_exists(side), "save_slot_state writes the sidecar with the rumours")
		data.reset_state()
		check(data.rumors.is_empty() and _rumor_marks(KING_A).is_empty() and _rumor_marks(KING_B).is_empty(), "reset_state (new game) clears the heard rumours and their marks")
		check(data.load_slot_state("rumor_test"), "load_slot_state restores the sidecar")
		check(data.has_rumor(KING_A) and data.has_rumor(KING_B), "heard rumours survive save/load (%s)" % str(data.rumors.keys()))
		var marks_a := _rumor_marks(KING_A)
		var marks_b := _rumor_marks(KING_B)
		check(marks_a.size() == 1 and marks_a[0].pos.distance_to(expected_pos) < 0.01 and marks_b.size() == 1, "the restored rumours put their marks back")
		# an old sidecar without rumours loads with none
		data.reset_state()
		var old_cfg := ConfigFile.new()
		old_cfg.set_value("meta", "slot", "rumor_test")
		old_cfg.save(side)
		data.load_slot_state("rumor_test")
		check(data.rumors.is_empty(), "a sidecar without rumours restores none")
		DirAccess.remove_absolute(ProjectSettings.globalize_path(side))
	else:
		data.reset_state()
		check(data.rumors.is_empty(), "reset_state clears heard rumours")

	# --- AC-3: the mark disappears once that beast king is dead
	check(data.hear_rumor(KING_A) and data.has_rumor(KING_A), "a fresh rumour can be heard after a reset")
	check(data.hear_rumor(KING_B) and data.has_rumor(KING_B), "the second king can be heard after a reset")
	king_a.set("health", 0.0)
	data.refresh()
	check(not data.has_rumor(KING_A) and _rumor_marks(KING_A).is_empty(), "the rumor mark disappears when the beast king dies")
	check(data.has_rumor(KING_B) and _rumor_marks(KING_B).size() == 1, "the other king's rumor mark remains")
	check(data.rumor_line(KING_A) == "", "the journal line goes with the dead king")

	# --- _prune_rumors only erases on evidence of death, not when the king is absent
	king_a.set("health", 10.0)
	data.refresh()
	check(data.find_king(KING_A) != null and data.find_king(KING_B) != null, "both kings are alive again for the absence checks")
	data.reset_state()
	check(data.hear_rumor(KING_A) and data.hear_rumor(KING_B), "rumours for both kings can be heard")
	var absent_side := data.sidecar_path("absent_test")
	check(saves_ok and data.save_slot_state("absent_test") and FileAccess.file_exists(absent_side), "a sidecar with both rumours is saved")
	king_a.remove_from_group("enemy")
	king_b.remove_from_group("enemy")
	data.reset_state()
	check(data.rumors.is_empty(), "the map state is reset before the load")
	var loaded_absent: bool = data.load_slot_state("absent_test") if saves_ok else false
	check(loaded_absent and data.has_rumor(KING_A) and data.has_rumor(KING_B), "a load with no king in the tree yet keeps the heard rumours")
	data.refresh()
	check(data.has_rumor(KING_A) and data.has_rumor(KING_B) and _rumor_marks(KING_A).size() == 1 and _rumor_marks(KING_B).size() == 1, "refreshing while the kings are absent keeps the rumours and their marks")
	# killed while unobserved: the backend records its spawn_uid, no node in the tree
	var killed_before: int = gs.killed.size()
	gs.killed.append("planned_%s#0" % KING_A)
	data.refresh()
	check(not data.has_rumor(KING_A) and _rumor_marks(KING_A).is_empty(), "a king killed while unobserved (spawn_uid in Game.state().killed) loses its mark")
	check(data.has_rumor(KING_B) and _rumor_marks(KING_B).size() == 1, "the absent king with no death record keeps its mark")
	gs.killed.append("%s#0" % KING_B)
	data.refresh()
	check(not data.has_rumor(KING_B) and _rumor_marks(KING_B).is_empty(), "a plain <id>#0 spawn_uid also counts as death evidence")
	while gs.killed.size() > killed_before:
		gs.killed.pop_back()
	king_a.add_to_group("enemy")
	king_b.add_to_group("enemy")
	if saves_ok:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(absent_side))

	# --- group call as NPC barks do it
	data.reset_state()
	call_group("map_data", "hear_rumor", KING_B)
	check(data.has_rumor(KING_B) and _rumor_marks(KING_B).size() == 1, "call_group('map_data', 'hear_rumor', id) reaches MapData")

	# --- draw paths run with a rumor mark on both maps
	mini.redraw_marks()
	full.open()
	await _frames(3)
	full.close()
	await _frames(2)
	check(true, "minimap and world map draw with a rumor mark without errors")

	for k in spawned:
		k.queue_free()
	spawned.clear()
	_cleanup(real_dir)
	main.queue_free()
	await _frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _cleanup(real_dir: String) -> void:
	if gs != null:
		gs.save_dir = real_dir
		gs.autosave_enabled = false
		gs.continue_on_start = false
	_wipe(TEST_SAVES)
