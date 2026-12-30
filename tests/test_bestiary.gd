extends SceneTree
## Bestiary journal tab tests: godot --headless --path . --script res://tests/test_bestiary.gd
## Uses a fixture in user:// for data/bestiary.json (story team owns the real one) and a
## stand-in GameState for killed/seen.

var fixture_path := ""
var broken_path := ""
var missing_path := ""
const FAKE_STATE := """
extends Node
var killed: Array = []
var seen: Variant = null
"""
const FAKE_ENEMY := """
extends Node3D
var enemy_id := ""
var health := 10.0
func _ready() -> void:
	add_to_group("enemy")
"""
const FIXTURE := [
	{"id": "rust_hound", "name": "Mistgaunt Hound", "habitat": "Dusty tracks by the old well", "danger": 2, "lore": "A lean grey hound half-drunk on spirit fog; it hunts by scent and lunges out of the mist."},
	{"id": "sump_crawler", "name": "Oil-mire Crawler", "habitat": "Oily sumps and broken wells", "danger": 1, "lore": "A low, many-legged beast that nests in oily sumps and snapping at anything that moves."},
	{"id": "bell_warden", "name": "The Unstruck Bell", "habitat": "The ninth lantern atop the Stair", "danger": 5, "lore": "The Hall's last stone guardian, carrying a great bronze bell which never sounds."},
]

var failures := 0
var fake_state: Node

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		_cleanup()
		push_error("Bestiary test suite timed out")
		quit(1)
	)

func _cleanup() -> void:
	for p in [fixture_path, broken_path, missing_path]:
		if str(p) != "":
			DirAccess.remove_absolute(ProjectSettings.globalize_path(str(p)))

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func seconds(t: float) -> void:
	await create_timer(t, true).timeout
	await process_frame

func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	var up := e.duplicate()
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()

func _action(action: String) -> void:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await process_frame
	var up := InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await process_frame

func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

func _node(src: String, name: String) -> Node:
	var sc := GDScript.new()
	sc.source_code = src
	sc.reload()
	var n := Node.new()
	n.set_script(sc)
	n.name = name
	var real := root.get_node_or_null(NodePath(name))
	if real:
		root.remove_child(real)
		real.queue_free()
	root.add_child(n)
	return n

func _spawn_enemy(main: Node3D, id: String, at: Vector3) -> Node3D:
	var sc := GDScript.new()
	sc.source_code = FAKE_ENEMY
	sc.reload()
	var n := Node3D.new()
	n.set_script(sc)
	n.set("enemy_id", id)
	main.add_child(n)
	n.global_position = at
	return n

func _button_texts(bestiary: Bestiary) -> Array:
	return bestiary.list.get_children().filter(func(c): return c is Button).map(func(b): return (b as Button).text)

func _run() -> void:
	var run_id := "%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	fixture_path = "user://test_bestiary_fixture_%s.json" % run_id
	broken_path = "user://test_bestiary_broken_%s.json" % run_id
	missing_path = "user://test_bestiary_missing_%s.json" % run_id
	_write(fixture_path, JSON.stringify(FIXTURE))
	_write(broken_path, "{\"not\": \"a list\"}")
	fake_state = _node(FAKE_STATE, "GameState")
	fake_state.killed = ["rust_hound#3", "not_a_beast#1"]
	Bestiary.path = fixture_path
	Bestiary.invalidate()
	Bestiary.reset_run()
	Bestiary.met.clear()

	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	var journal: Journal = main.get_node("Journal")
	var bestiary: Bestiary = journal.bestiary
	var player := main.get_node("Player") as Node3D

	# data: test fixture only (never touches data/bestiary.json)
	var defs := Bestiary.defs()
	check(defs.size() == 3 and defs.all(func(e): return e.has("id") and e.has("name") and e.has("habitat") and e.has("danger") and e.has("lore")), "Bestiary fixture: %d entries with id, name, habitat, danger, lore" % defs.size())
	check(Bestiary.met.is_empty(), "No beast is met just by spawning far from the player (met %s)" % str(Bestiary.met.keys()))

	# tabs Quests / Bestiary in the journal
	check(journal.tabs != null and journal.tabs.get_tab_count() == 2 and journal.tabs.get_tab_title(0) == "Quests" and journal.tabs.get_tab_title(1) == "Bestiary", "Journal has Quests / Bestiary tabs (%s)" % str([journal.tabs.get_tab_title(0), journal.tabs.get_tab_title(1)]) if journal.tabs else "no tabs")

	# killed reveals from state killed spawn_uids ("rust_hound#3" -> rust_hound)
	var revealed := Bestiary.revealed_set()
	check(revealed.has("rust_hound") and not revealed.has("sump_crawler") and not revealed.has("bell_warden") and not revealed.has("not_a_beast"), "Killed spawn_uid reveals its enemy_id only, unknown ids ignored (%s)" % str(revealed.keys()))

	# open the journal: keyboard J, focus lands on the quest tab
	_key(KEY_J)
	await frames(2)
	check(journal.visible, "J opens the journal")
	check(journal.tabs.current_tab == 0 and journal.get_viewport().gui_get_focus_owner() is Button, "Journal opens on Quests with keyboard focus on a button")
	check(bestiary.list.get_child_count() == 3, "Bestiary lists all %d entries" % bestiary.list.get_child_count())

	# keyboard / gamepad tab switch to Bestiary
	await _action("ui_page_down")
	check(journal.tabs.current_tab == 1 and bestiary.selected == "rust_hound", "ui_page_down opens the Bestiary tab on the first entry (%s)" % bestiary.selected)
	var fo := journal.get_viewport().gui_get_focus_owner()
	check(fo is Button and bestiary._buttons.values().has(fo), "Focus moves into the Bestiary list (%s)" % (fo.text if fo is Button else "none"))
	var texts := _button_texts(bestiary)
	check(texts == ["Mistgaunt Hound", "???", "???"], "Killed beast named, unmet beasts show '???' (%s)" % str(texts))
	check(bestiary.title.text == "Mistgaunt Hound" and "Dusty tracks" in bestiary.habitat.text and "2" in bestiary.danger.text and "lean grey hound" in bestiary.lore.text and not bestiary.silhouette.visible, "Revealed entry shows name, habitat, danger and lore, no silhouette")
	check(bestiary.habitat.visible and bestiary.danger.visible and bestiary.lore.visible, "Revealed entry shows all fields")

	# D-pad / arrow focus moves down to the second (unrevealed) entry; ui_accept selects it
	await _action("ui_down")
	fo = journal.get_viewport().gui_get_focus_owner()
	check(fo is Button and (fo as Button).text == "???", "ui_down moves focus to the next entry (%s)" % ((fo as Button).text if fo is Button else "none"))
	await _action("ui_accept")
	await frames(1)
	check(bestiary.selected == "sump_crawler", "ui_accept selects the focused entry (%s)" % bestiary.selected)
	check(bestiary.title.text == "???" and bestiary.silhouette.visible and bestiary.silhouette_panel.visible and bestiary.silhouette.texture != null, "Unrevealed entry shows a silhouette and '???'")
	check(not bestiary.habitat.visible and not bestiary.danger.visible and not ("many-legged" in bestiary.lore.text) and not ("Oil-mire" in bestiary.title.text), "Unrevealed entry hides habitat, danger and lore text")
	check(bestiary.empty != null and not bestiary.empty.visible, "No empty page while entries exist")
	check(journal.get_viewport().gui_get_focus_owner() == bestiary._buttons["sump_crawler"], "Selection keeps focus on the chosen entry after refresh")

	# tab bar is focusable and left/right switches tabs with keyboard/gamepad
	var bar := journal._tab_bar()
	var bar_focus_ok := bar != null and bar.focus_mode != Control.FOCUS_NONE and (not ("tab_focus_mode" in bar) or int(bar.get("tab_focus_mode")) != Control.FOCUS_NONE)
	check(bar_focus_ok, "Tab bar accepts focus (focus_mode %s)" % (str(bar.focus_mode) if bar else "no bar"))
	bar.grab_focus()
	await frames(1)
	await _action("ui_left")
	check(journal.tabs.current_tab == 0, "ui_left on the tab bar switches back to Quests (tab %d)" % journal.tabs.current_tab)
	await _action("ui_page_down")
	check(journal.tabs.current_tab == 1, "ui_page_down returns to Bestiary")

	# gamepad B / Esc (ui_cancel) closes the journal
	await _action("ui_cancel")
	check(not journal.visible, "ui_cancel closes the journal")
	_key(KEY_J)
	await frames(2)
	check(journal.visible, "J reopens the journal")
	# clinking an entry stays in the bestiary tab
	bestiary._buttons["rust_hound"].pressed.emit()
	await frames(1)
	check(bestiary.selected == "rust_hound" and journal.tabs.current_tab == 1, "Clicking an entry keeps the Bestiary tab and selects it")
	_key(KEY_ESCAPE)
	await frames(2)
	check(not journal.visible, "Esc closes the journal")

	# met: enemies in group "enemy" that come near the player (no seen list on the state)
	var at := player.global_position
	var near := _spawn_enemy(main, "sump_crawler", at + Vector3(4.0, 0.0, 0.0))
	var far := _spawn_enemy(main, "bell_warden", at + Vector3(40.0, 0.0, 0.0))
	await seconds(0.5)
	check(Bestiary.met.has("sump_crawler") and not Bestiary.met.has("bell_warden"), "Nearby enemy is met, distant one is not (%s)" % str(Bestiary.met.keys()))
	bestiary.refresh()
	texts = _button_texts(bestiary)
	check(texts == ["Mistgaunt Hound", "Oil-mire Crawler", "???"], "Met beast is revealed in the list (%s)" % str(texts))
	bestiary.selected = "sump_crawler"
	bestiary.refresh()
	check(bestiary.title.text == "Oil-mire Crawler" and "Oily sumps" in bestiary.habitat.text and "many-legged" in bestiary.lore.text and not bestiary.silhouette.visible, "Met beast shows its entry details")
	near.queue_free()
	far.queue_free()
	await frames(2)

	# seen list on the state takes precedence over tracking
	Bestiary.reset_run()
	fake_state.seen = ["bell_warden"]
	await seconds(0.4)
	check(Bestiary.state_seen() != null and Bestiary.is_revealed("bell_warden") and not Bestiary.is_revealed("sump_crawler"), "State seen list reveals its entries (%s)" % str(Bestiary.met_ids().keys()))
	var seen_near := _spawn_enemy(main, "sump_crawler", at + Vector3(3.0, 0.0, 0.0))
	await seconds(0.5)
	check(Bestiary.met.is_empty() and not Bestiary.is_revealed("sump_crawler"), "With a seen list, own tracking is not used")
	# dropping the seen list returns to run tracking (the near enemy is already there)
	fake_state.seen = null
	await seconds(0.5)
	check(Bestiary.met.has("sump_crawler") and not Bestiary.is_revealed("bell_warden"), "Without a seen list, a nearby enemy is tracked again (%s)" % str(Bestiary.met.keys()))
	seen_near.queue_free()
	await frames(2)

	# missing / broken data file is handled: empty page, no crash
	Bestiary.path = missing_path
	Bestiary.invalidate()
	check(Bestiary.defs().is_empty(), "Missing bestiary file gives no entries")
	bestiary.refresh()
	check(bestiary.empty.visible and bestiary.list.get_child_count() == 0 and not bestiary.title.visible and not bestiary.silhouette.visible, "Missing bestiary file shows the empty page")
	Bestiary.path = broken_path
	Bestiary.invalidate()
	check(Bestiary.defs().is_empty(), "Broken bestiary file gives no entries")
	bestiary.refresh()
	check(bestiary.empty.visible and bestiary.list.get_child_count() == 0, "Broken bestiary file keeps the empty page")

	# the real data file (once the story team's file is merged): schema check
	Bestiary.path = Bestiary.PATH
	Bestiary.invalidate()
	if FileAccess.file_exists(Bestiary.PATH):
		var real_defs := Bestiary.defs()
		var ok := real_defs.size() > 0
		for e in real_defs:
			var d: Variant = e.get("danger")
			ok = ok and e.get("id") is String and str(e.get("name", "")) != "" and str(e.get("habitat", "")) != "" and str(e.get("lore", "")) != "" and (d is int or d is float) and int(d) >= 1 and int(d) <= 5
		check(ok, "data/bestiary.json: %d entries match the schema (id, name, habitat, danger 1-5, lore)" % real_defs.size())
	else:
		print("PASS: data/bestiary.json not merged yet (missing file handled)")

	_cleanup()
	main.queue_free()
	fake_state.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
