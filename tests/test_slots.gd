extends SceneTree
## Save slot tests: three manual slots plus autosave/quicksave, slot cards (realm,
## location, play time, date), newest-save Continue, overwrite/delete confirmations,
## damaged saves shown as damaged, version migration, persisted seen beasts, the title
## and pause menus, the save indicator signal, and EnemyBars accessibility options.
## Uses a temp GameState.save_dir only, never the player's saves.
##   godot --headless --path . --script res://tests/test_slots.gd

const TITLE_SCENE := "res://scenes/menus/title.tscn"
const FAKE_ENEMY := """extends Node3D
var enemy_id := ""
var health := 10.0
func _ready() -> void:
	add_to_group("enemy")
"""
const FAKE_BAR_ENEMY := """extends Node3D
signal barked(enemy, text)
var enemy_id := ""
var health := 10.0
var max_health := 10.0
var elite: Variant = false
func _ready() -> void:
	add_to_group("enemy")
"""

var failures := 0
var gs: Node
var TEST_SAVES := ""
var real_dir := ""
var old_root_size := Vector2i.ZERO

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("Slot test suite timed out")
		_cleanup()
		quit(1)
	)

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

func _joy_button(button: JoyButton) -> void:
	var e := InputEventJoypadButton.new()
	e.button_index = button
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await process_frame
	var up := InputEventJoypadButton.new()
	up.button_index = button
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await process_frame

## Asserts `ctrl` is centred in the viewport and `backdrop` (when given) covers it,
## at both 1280x720 and 1920x1080, then restores the window size.
func _assert_centred(ctrl: Control, ui: UiRoot, what: String, backdrop: Control = null) -> void:
	var old := root.size
	for sz in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.size = sz
		await frames(3)
		ui.fit()
		await frames(3)
		var vp := Vector2(root.size)
		var want := vp * 0.5
		var got := ctrl.get_global_rect().get_center()
		check(got.distance_to(want) <= 1.0, "%s: panel centred at %s (viewport centre %s) at %dx%d" % [what, str(got), str(want), sz.x, sz.y])
		if backdrop != null:
			var br := backdrop.get_global_rect()
			check(br.position.distance_to(Vector2.ZERO) <= 1.0 and (br.end - vp).length() <= 1.0, "%s: dimmed backdrop covers the viewport %s at %dx%d" % [what, str(br), sz.x, sz.y])
	root.size = old
	await frames(2)
	ui.fit()
	await frames(2)

func _wipe(dir_path: String) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)

func _write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(text)
		f.close()

func _seconds_frames() -> void:
	await seconds(0.5)

func _wait_loaded(slot: String) -> bool:
	var got := [""]
	var cb := func(s): got[0] = s
	gs.loaded.connect(cb)
	for i in 600:
		if got[0] == slot:
			break
		await process_frame
	gs.loaded.disconnect(cb)
	await frames(5)
	return got[0] == slot

func _script_node(src: String, parent: Node) -> Node3D:
	var sc := GDScript.new()
	sc.source_code = src
	sc.reload()
	var n := Node3D.new()
	n.set_script(sc)
	parent.add_child(n)
	return n

func _cleanup() -> void:
	if gs != null and real_dir != "":
		gs.save_dir = real_dir
		gs.settings_path = "user://settings.cfg"
		gs.autosave_enabled = false
		gs.continue_on_start = false
	if TEST_SAVES != "":
		_wipe(TEST_SAVES)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and args[0] == "shots":
		await _shots(args[1] if args.size() > 1 else ".godot/slot_shots")
		return
	gs = root.get_node("GameState")
	old_root_size = root.size
	real_dir = gs.save_dir
	TEST_SAVES = "user://test_slots_saves_%d" % OS.get_process_id()
	_wipe(TEST_SAVES)
	gs.save_dir = TEST_SAVES
	var inv := Game.inventory()
	var vitals := Game.vitals()
	inv.clear()
	vitals.reset()
	gs.reset_progress()

	# --- helpers: card formatting ---
	check(SaveSlots.format_play_time(0.0) == "0s" and SaveSlots.format_play_time(65.0) == "1m 05s" and SaveSlots.format_play_time(3725.0) == "1h 02m", "Play time formats 0s, 1m 05s, 1h 02m")
	check(SaveSlots.format_date("2026-12-31T14:03:22") == "2026-12-31 14:03" and SaveSlots.format_date("") == "Unknown date", "Date formats to 'YYYY-MM-DD HH:MM' and handles a missing date")

	# --- empty state: 5 slots, no Continue ---
	var empty_infos: Array = gs.list_slots()
	check(empty_infos.size() == 5 and empty_infos.map(func(i): return i.slot) == ["auto", "slot1", "slot2", "slot3", "quick"] and empty_infos.all(func(i): return i.status == "empty" and not i.exists), "Five slots in order auto, slot1-3, quick; all empty at first")
	check(not gs.any_save() and gs.newest_slot() == "" and not gs.has_save("slot1"), "No save yet: any_save false, newest empty")

	# --- save to a manual slot: card metadata, seen list, saved signal ---
	gs.game_time = 3725.0
	gs.mark_seen("rust_hound")
	gs.mark_seen("slagtusk")
	gs.mark_seen("rust_hound")
	gs.mark_seen("")
	check(Array(gs.seen) == ["rust_hound", "slagtusk"], "mark_seen adds unique enemy ids and ignores blanks (%s)" % str(gs.seen))
	var saved_slots: Array = []
	var on_saved := func(slot): saved_slots.append(slot)
	gs.saved.connect(on_saved)
	var ok1: bool = gs.save_game("slot1")
	var info1: Dictionary = gs.slot_info("slot1")
	var raw: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(gs.save_path("slot1")))
	check(ok1 and saved_slots == ["slot1"] and info1.exists and info1.status == "ok" and info1.version == gs.SAVE_VERSION and info1.play_time == 3725.0 and info1.saved_at != "" and raw.version == 3, "Slot 1 saved: version 3, play time 1h 02m, saved_at set, saved signal emitted")
	check(info1.realm != "" and "Dew Gathering" in info1.realm and raw.get("realm") == info1.realm and raw.get("seen") == ["rust_hound", "slagtusk"], "Card data saved: realm '%s', seen %s" % [info1.realm, str(raw.get("seen"))])

	# --- newest save among autosave, manual and quick ---
	OS.delay_msec(1100)
	gs.game_time = 100.0
	var ok2: bool = gs.save_game("slot2")
	check(ok2 and gs.newest_slot() == "slot2", "Newest save is slot 2 after slot 1 (%s)" % gs.newest_slot())
	OS.delay_msec(1100)
	gs.save_game("quick")
	check(gs.newest_slot() == "quick", "Quicksave becomes the newest save after it (%s)" % gs.newest_slot())
	OS.delay_msec(1100)
	gs.save_game("auto")
	check(gs.newest_slot() == "auto", "Autosave becomes the newest save after it (%s)" % gs.newest_slot())
	var infos: Array = gs.list_slots()
	check(infos[0].status == "ok" and infos[1].status == "ok" and infos[2].status == "ok" and infos[3].status == "empty" and infos[4].status == "ok", "List: auto/slot1/slot2/quick ok, slot3 empty")
	check(gs.saved.is_connected(on_saved), "saved signal connection kept")

	# --- load returns the seen list and play time ---
	gs.seen.clear()
	gs.mark_seen("bell_warden")
	var load1: bool = gs.load_game("slot1")
	check(load1 and Array(gs.seen) == ["rust_hound", "slagtusk"] and is_equal_approx(gs.game_time, 3725.0), "Load restores seen beasts and play time (%s, %.0f s)" % [str(gs.seen), gs.game_time])

	# --- delete a slot, its progression sidecar and broken backup ---
	_write(TEST_SAVES + "/slot2.progress.json", "{\"tier\": 2}")
	_write(TEST_SAVES + "/slot2.broken.json", "junk")
	var del2: bool = gs.delete_slot("slot2")
	check(del2 and not gs.has_save("slot2") and not FileAccess.file_exists(TEST_SAVES + "/slot2.progress.json") and not FileAccess.file_exists(TEST_SAVES + "/slot2.broken.json") and gs.slot_info("slot2").status == "empty", "delete_slot removes the save, its sidecar and broken backup")
	check(not gs.delete_slot("slot2") and not gs.delete_slot("../escape") and not gs.delete_slot(""), "Delete of an empty/invalid slot is refused")

	# --- corrupt saves: shown damaged, never crash; load still refuses and moves aside ---
	_write(gs.save_path("slot3"), "{ not json at all")
	var dmg: Dictionary = gs.slot_info("slot3")
	var bad_seen := raw.duplicate(true)
	bad_seen.seen = "lots"
	_write(gs.save_path("slot2"), JSON.stringify(bad_seen))
	var dmg_type: Dictionary = gs.slot_info("slot2")
	var newer := raw.duplicate(true)
	newer.version = 99
	_write(gs.save_path("slot3"), JSON.stringify(newer))
	var dmg_ver: Dictionary = gs.slot_info("slot3")
	check(dmg.exists and dmg.status == "damaged" and dmg_type.status == "damaged" and dmg_ver.status == "damaged", "Corrupt, wrong-type and future-version saves are all reported damaged")
	var newest_with_damaged: String = gs.newest_slot()
	check(newest_with_damaged == "auto", "Newest save ignores damaged slots (%s)" % newest_with_damaged)
	_write(gs.save_path("slot3"), "{ bad again")
	var load_fails := [0]
	var on_fail := func(_slot, _why): load_fails[0] += 1
	gs.load_failed.connect(on_fail)
	var bad_load: bool = gs.load_game("slot3")
	gs.load_failed.disconnect(on_fail)
	check(not bad_load and load_fails[0] == 1 and not gs.has_save("slot3") and FileAccess.file_exists(TEST_SAVES + "/slot3.broken.json"), "Loading a damaged save is refused, reported and moved aside")
	_write(gs.save_path("slot3"), JSON.stringify(bad_seen))
	check(gs.slot_info("slot3").status == "damaged" and gs.check_save(bad_seen) != "", "check_save rejects a v3 save with a non-array seen list")

	# --- old saves still load: version 2 without seen and version 1 without quests ---
	var v2 := raw.duplicate(true)
	v2.version = 2
	v2.erase("seen")
	v2.erase("realm")
	v2.erase("location")
	_write(gs.save_path("slot2"), JSON.stringify(v2))
	gs.mark_seen("bell_warden")
	var inf2: Dictionary = gs.slot_info("slot2")
	var load2: bool = gs.load_game("slot2")
	check(inf2.status == "ok" and inf2.version == 2 and load2 and gs.seen.is_empty(), "A version-2 save shows ok and loads with an empty seen list (%s)" % str(gs.seen))
	var v1 := v2.duplicate(true)
	v1.version = 1
	v1.erase("quests")
	v1.erase("caps")
	_write(gs.save_path("slot3"), JSON.stringify(v1))
	var inf1: Dictionary = gs.slot_info("slot3")
	var load1_old: bool = gs.load_game("slot3")
	check(inf1.status == "ok" and load1_old and gs.seen.is_empty() and gs.quests.active.is_empty() and gs.caps == 0, "A version-1 save migrates and loads")
	gs.delete_slot("slot2")
	gs.delete_slot("slot3")

	# --- New Game (reset_progress) clears seen ---
	gs.mark_seen("bell_warden")
	gs.reset_progress()
	check(gs.seen.is_empty(), "reset_progress (New Game) clears the seen list")

	# --- world: Bestiary fills GameState.seen while the journal is closed; location saved ---
	for s in ["auto", "quick", "slot1", "slot2", "slot3"]:
		gs.delete_slot(s)
	inv.clear()
	vitals.reset()
	gs.reset_progress()
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	var journal: Journal = main.get_node("Journal")
	var bestiary: Bestiary = journal.bestiary
	Bestiary.reset_run()
	gs.seen.clear()
	var player := main.get_node("Player") as Node3D
	var fake := _script_node(FAKE_ENEMY, main)
	fake.set("enemy_id", "slagtusk")
	fake.global_position = player.global_position + Vector3(3.0, 0.0, 0.0)
	await _seconds_frames()
	check(not journal.visible and gs.seen.has("slagtusk") and Bestiary.is_revealed("slagtusk") and Bestiary.met.is_empty(), "Bestiary.track fills GameState.seen while the journal is closed (%s)" % str(gs.seen))
	fake.queue_free()
	await frames(2)
	# stand next to a ruin so the card records a location
	var ruin := main.get_node("Ruins/Ruin00") as Node3D
	player.global_position = ruin.global_position + Vector3(2.0, 0.5, 0.0)
	player.velocity = Vector3.ZERO
	await frames(4)
	var loc: String = gs.location_name()
	var ok_world: bool = gs.save_game("slot1")
	check(ok_world and loc != "", "World save written for slot 1 (location '%s')" % loc)
	await frames(2)
	var sw: Dictionary = gs.slot_info("slot1")
	check(loc != "" and sw.status == "ok" and sw.location == loc and sw.realm != "", "Save card records the location '%s' and realm '%s'" % [sw.location, sw.realm])
	# persisted seen survives a load with a world rebuild
	var got := [""]
	gs.loaded.connect(func(s): got[0] = s, CONNECT_ONE_SHOT)
	gs.seen.clear()
	var ld: bool = gs.load_game("slot1")
	for i in 600:
		if got[0] != "":
			break
		await process_frame
	await frames(5)
	check(ld and got[0] == "slot1" and gs.seen.has("slagtusk"), "Seen beasts persist across save and load (%s)" % str(gs.seen))
	main = current_scene as Node3D
	var hud := main.get_node_or_null("HUD") as Hud
	var auto_ok: bool = gs.save_game("auto")
	await frames(2)
	check(auto_ok and hud != null and hud.save_note.text != "" and hud.save_note.modulate.a > 0.5, "Autosave shows the unobtrusive saved indicator on the HUD ('%s')" % (hud.save_note.text if hud else "no HUD"))
	main.queue_free()
	await frames(5)
	current_scene = null

	# --- SaveSlots screen: cards, damaged, confirmations, keyboard cancel ---
	for s in ["auto", "quick", "slot1", "slot2", "slot3"]:
		gs.delete_slot(s)
	gs.reset_progress()
	inv.clear()
	vitals.reset()
	gs.game_time = 65.0
	gs.save_game("slot1")
	_write(gs.save_path("slot2"), "not a save")
	gs.game_time = 0.0
	var layer := CanvasLayer.new()
	root.add_child(layer)
	var ui := UiRoot.on(layer)
	await frames(2)
	var screen := SaveSlots.new()
	ui.add_child(screen)
	await frames(2)
	var chosen: Array = []
	var deleted: Array = []
	var closed_count := [0]
	screen.slot_chosen.connect(func(slot, mode): chosen.append([slot, mode]))
	screen.slot_deleted.connect(func(slot): deleted.append(slot))
	screen.closed.connect(func(): closed_count[0] += 1)
	screen.open("load")
	await frames(2)
	var t1: String = screen._cards["slot1"].text
	var t2: String = screen._cards["slot2"].text
	var t3: String = screen._cards["slot3"].text
	check(screen.visible and screen.title.text == "Load Game" and screen._cards.size() == 5, "Load screen shows 5 cards")
	var pr := screen.panel.get_global_rect()
	check(pr.position.x >= 0.0 and pr.position.y >= 0.0 and pr.end.x <= 1280.0 and pr.end.y <= 720.0 and screen._cards["slot1"].size.y >= 66.0, "Slot panel fits the 1280x720 design area (%s)" % str(pr))
	await _assert_centred(screen.panel, ui, "Slot dialog", screen.backdrop)
	check(not screen._cards["slot1"].disabled and screen._cards["slot2"].disabled and screen._cards["slot3"].disabled, "Valid slot enabled, damaged and empty slots not loadable")
	check("Slot 1" in t1 and "Dew Gathering" in t1 and UiTheme.level_name("wasteland") in t1 and "Play time 1m 05s" in t1 and SaveSlots.format_date(gs.slot_info("slot1").saved_at) in t1, "Slot 1 card: %s" % t1.replace("\n", " | "))
	check("Damaged" in t2 and "Empty" in t3, "Damaged and empty cards say so (%s / %s)" % [t2.replace("\n", " | "), t3.replace("\n", " | ")])
	var fo := root.get_viewport().gui_get_focus_owner()
	check(fo != null and screen.is_ancestor_of(fo), "Opening the screen puts keyboard/gamepad focus on a card (%s)" % (fo.name if fo else "none"))
	screen._cards["slot1"].pressed.emit()
	await frames(1)
	check(chosen == [["slot1", "load"]], "Pressing a valid card chooses it to load (%s)" % str(chosen))
	chosen.clear()
	screen._cards["slot2"].pressed.emit()
	screen._on_card("slot3")
	await frames(1)
	check(chosen.is_empty(), "Damaged/empty cards do not load")
	screen.open("save")
	await frames(2)
	check(screen.title.text == "Save Game" and not screen._cards["slot3"].disabled, "Save screen: all slots writable")
	screen._on_card("slot3")
	await frames(1)
	check(chosen == [["slot3", "save"]], "Saving to an empty slot asks nothing and emits save (%s)" % str(chosen))
	chosen.clear()
	screen._on_card("slot1")
	await frames(1)
	check(screen.confirm_layer.visible and not screen.panel.visible and "Overwrite Slot 1" in screen.confirm_title.text and screen.confirm_ok.text == "Overwrite" and chosen.is_empty(), "Saving over an occupied slot asks for overwrite confirmation")
	await _assert_centred(screen.confirm_panel, ui, "Overwrite confirm", screen.confirm_backdrop)
	screen.confirm_cancel.pressed.emit()
	await frames(1)
	check(not screen.confirm_layer.visible and screen.panel.visible and chosen.is_empty(), "Cancel closes the overwrite confirmation without saving")
	screen._on_card("slot1")
	await frames(1)
	screen.confirm_ok.pressed.emit()
	await frames(1)
	check(chosen == [["slot1", "save"]] and not screen.confirm_layer.visible, "Confirming overwrite emits save (%s)" % str(chosen))
	chosen.clear()
	screen.refresh()
	await frames(1)
	screen._on_delete("slot1")
	await frames(1)
	check(screen.confirm_layer.visible and "Delete Slot 1" in screen.confirm_title.text and screen.confirm_ok.text == "Delete", "Delete asks for confirmation")
	screen.confirm_ok.pressed.emit()
	await frames(2)
	check(not gs.has_save("slot1") and deleted == ["slot1"] and screen._cards["slot1"].text.contains("Empty") and not screen.confirm_layer.visible, "Confirming delete removes the save and refreshes the card")
	await _action("ui_cancel")
	await frames(1)
	check(not screen.visible and closed_count[0] == 1, "ui_cancel / B closes the slot screen")
	screen.queue_free()
	layer.queue_free()
	await frames(2)

	# --- title: Load Game, Continue newest, damaged shown ---
	for s in ["auto", "quick", "slot1", "slot2", "slot3"]:
		gs.delete_slot(s)
	inv.clear()
	vitals.reset()
	gs.reset_progress()
	gs.game_time = 120.0
	gs.save_game("slot1")
	var title := load(TITLE_SCENE).instantiate() as TitleScreen
	root.add_child(title)
	current_scene = title
	await frames(10)
	check(title.buttons.has("load") and title.buttons["load"].text == "Load Game" and title.continue_button.visible and title.load_button.visible, "Title shows Continue and Load Game when a save exists")
	var mr := title.menu.get_global_rect()
	check(mr.end.y <= title.note.position.y and title.note.position.y < title.hint.position.y and title.hint.position.y + 24.0 <= 720.0, "Title menu with 6 buttons fits above the note and hint (%s, note y %.0f, hint y %.0f)" % [str(mr), title.note.position.y, title.hint.position.y])
	check(title._newest_save() == "slot1", "Continue targets the newest save (%s)" % title._newest_save())
	title._on_load_game()
	await frames(2)
	check(title.save_slots.visible and title.save_slots.mode == "load" and title.buttons["new"].disabled, "Load Game opens the slot screen and locks the title menu")
	var tfo := root.get_viewport().gui_get_focus_owner()
	check(tfo != null and title.save_slots.is_ancestor_of(tfo), "Slot screen takes focus in the title")
	await _assert_centred(title.save_slots.panel, title.root, "Title slot dialog", title.save_slots.backdrop)
	await _action("ui_cancel")
	await frames(2)
	check(not title.save_slots.visible and not title.buttons["new"].disabled, "Esc closes the slot screen and unlocks the title menu")
	gs.delete_slot("slot1")
	_write(gs.save_path("auto"), "{ broken")
	title._refresh()
	await frames(2)
	check(not title.continue_button.visible and title.load_button.visible, "With only a damaged save: Continue hidden, Load Game still opens the screen")
	title.save_slots.open("load")
	await frames(2)
	check("Damaged" in title.save_slots._cards["auto"].text, "Damaged autosave is shown as damaged on the card")
	title.save_slots.close()
	title.queue_free()
	await frames(5)
	current_scene = null

	# --- pause menu: Save Game / Load Game buttons and slot flows ---
	for s in ["auto", "quick", "slot1", "slot2", "slot3"]:
		gs.delete_slot(s)
	inv.clear()
	vitals.reset()
	gs.reset_progress()
	var pause := PauseMenu.new()
	root.add_child(pause)
	await frames(2)
	pause.visible = true
	var pause_labels: Array = []
	for b in pause.main_col.get_children():
		if b is Button:
			pause_labels.append((b as Button).text)
	check(pause_labels.has("Save Game") and pause_labels.has("Load Game") and pause.save_button.focus_mode == Control.FOCUS_ALL and pause.load_button.focus_mode == Control.FOCUS_ALL, "Pause menu has focusable Save Game and Load Game (%s)" % str(pause_labels))
	var pause_saved: Array = []
	gs.saved.connect(func(slot): pause_saved.append(slot))
	pause.open_save()
	await frames(2)
	check(pause.save_slots.visible and pause.save_slots.mode == "save" and not pause.main_col.visible, "Pause Save Game opens the slot screen in save mode")
	pause.save_slots._on_card("slot3")
	await frames(2)
	check(gs.has_save("slot3") and pause_saved.has("slot3") and not pause.save_slots.visible and pause.main_col.visible, "Pause save writes the slot, emits saved and returns to the pause menu")
	pause.open_load()
	await frames(2)
	check(pause.save_slots.visible and pause.save_slots.mode == "load" and not pause.save_slots._cards["slot3"].disabled and pause.save_slots._cards["auto"].disabled, "Pause Load Game lists valid slots and leaves empty ones unloadable")
	await _assert_centred(pause.save_slots.panel, pause.root, "Pause slot dialog", pause.save_slots.backdrop)
	await _action("ui_cancel")
	await frames(2)
	check(not pause.save_slots.visible and pause.main_col.visible and pause.visible, "Esc closes the slot screen back to the pause menu without resuming")
	pause.open_load()
	await frames(2)
	await _joy_button(JOY_BUTTON_B)
	await frames(2)
	check(not pause.save_slots.visible and pause.main_col.visible and pause.visible, "Pad B backs out of the slot screen to the pause menu without resuming")
	pause.open_save()
	await frames(2)
	pause.save_slots._on_card("slot3")
	await frames(1)
	var confirm_was: bool = pause.save_slots.confirm_layer.visible
	await _assert_centred(pause.save_slots.confirm_panel, pause.root, "Pause overwrite confirm", pause.save_slots.confirm_backdrop)
	await _joy_button(JOY_BUTTON_B)
	await frames(2)
	check(confirm_was and not pause.save_slots.confirm_layer.visible and pause.save_slots.visible, "Pad B cancels the overwrite confirmation first")
	await _joy_button(JOY_BUTTON_B)
	await frames(2)
	check(not pause.save_slots.visible and pause.main_col.visible, "Pad B then closes the slot screen")
	pause.visible = false
	pause.queue_free()
	await frames(3)

	# --- EnemyBars: bark text size and colour-blind elite colour follow GameOptions ---
	var opts := root.get_node("Options") as GameOptions
	opts.set_option("text_size", 20, false)
	opts.set_option("colorblind_markers", false, false)
	var bars := EnemyBars.new()
	bars.size = Vector2(640, 360)
	root.add_child(bars)
	var normal := _script_node(FAKE_BAR_ENEMY, root)
	normal.name = "SlotTestNormalEnemy"
	normal.set("enemy_id", "rust_hound")
	normal.set("elite", false)
	var elite := _script_node(FAKE_BAR_ENEMY, root)
	elite.name = "SlotTestEliteEnemy"
	elite.set("enemy_id", "rust_hound")
	elite.set("elite", true)
	await frames(2)
	bars.rescan()
	var tag_n: EnemyBars.Tag = bars.widgets[bars.enemies.find(normal)] if bars.enemies.has(normal) else null
	var tag_e: EnemyBars.Tag = bars.widgets[bars.enemies.find(elite)] if bars.enemies.has(elite) else null
	var fill_n: Color = (tag_n.bar.get_theme_stylebox("fill") as StyleBoxFlat).bg_color if tag_n else Color.BLACK
	var fill_e: Color = (tag_e.bar.get_theme_stylebox("fill") as StyleBoxFlat).bg_color if tag_e else Color.BLACK
	normal.emit_signal("barked", normal, "Test bark")
	await frames(1)
	check(tag_n != null and tag_e != null and tag_n.bark.get_theme_font_size("font_size") == 20 and tag_n.bark.get_theme_font_size("font_size") == GameOptions.bark_text_size() and tag_n.bark.visible and tag_n.bark.text == "Test bark", "Bark text uses GameOptions.bark_text_size() (20 px)")
	check(fill_n == UiTheme.HEALTH and fill_e == UiTheme.WARM, "Normal and elite bars keep their normal colours without colour-blind markers")
	opts.set_option("text_size", 24, false)
	opts.set_option("colorblind_markers", true, false)
	await frames(1)
	var fill_n2: Color = (tag_n.bar.get_theme_stylebox("fill") as StyleBoxFlat).bg_color
	var fill_e2: Color = (tag_e.bar.get_theme_stylebox("fill") as StyleBoxFlat).bg_color
	check(tag_n.bark.get_theme_font_size("font_size") == 24 and fill_n2 == GameOptions.marker_color(UiTheme.HEALTH) and fill_e2 == GameOptions.marker_color(UiTheme.WARM) and fill_n2 != UiTheme.HEALTH, "Changing options re-sizes open barks and uses GameOptions.marker_color() for bar colours")
	opts.set_option("text_size", 14, false)
	opts.set_option("colorblind_markers", false, false)
	await frames(1)
	check(tag_n.bark.get_theme_font_size("font_size") == 14 and (tag_e.bar.get_theme_stylebox("fill") as StyleBoxFlat).bg_color == UiTheme.WARM, "Resetting options restores 14 px barks and the normal elite colour")
	normal.queue_free()
	elite.queue_free()
	bars.queue_free()
	await frames(2)

	# --- cleanup ---
	if gs.saved.is_connected(on_saved):
		gs.saved.disconnect(on_saved)
	inv.clear()
	vitals.reset()
	gs.reset_progress()
	gs.game_time = 0.0
	gs.save_dir = real_dir
	root.size = old_root_size
	_wipe(TEST_SAVES)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _capture(dir: String, name: String) -> void:
	var img := root.get_viewport().get_texture().get_image()
	img.save_png(dir.path_join(name + ".png"))
	var w := img.get_width()
	var h := img.get_height()
	var total := 0.0
	var dark := 0
	var n := 0
	for y in range(0, h, 8):
		for x in range(0, w, 8):
			var l := img.get_pixel(x, y).get_luminance()
			total += l
			if l < 0.04:
				dark += 1
			n += 1
	print("SHOT %-20s %dx%d mean %.3f dark %.1f%%" % [name, w, h, total / maxf(1.0, float(n)), 100.0 * float(dark) / maxf(1.0, float(n))])

## Windowed captures of the title, slot screens, pause menu and autosave indicator:
##   godot --path . --script res://tests/test_slots.gd -- shots .godot/slot_shots
func _shots(out_dir: String) -> void:
	var dir := out_dir
	if not dir.is_absolute_path():
		dir = ProjectSettings.globalize_path("res://" + dir)
	DirAccess.make_dir_recursive_absolute(dir)
	gs = root.get_node("GameState")
	real_dir = gs.save_dir
	TEST_SAVES = "user://test_slots_shots_%d" % OS.get_process_id()
	_wipe(TEST_SAVES)
	gs.save_dir = TEST_SAVES
	var inv := Game.inventory()
	var vitals := Game.vitals()
	inv.clear()
	vitals.reset()
	gs.reset_progress()
	gs.game_time = 3725.0
	gs.mark_seen("rust_hound")
	gs.save_game("slot1")
	OS.delay_msec(1100)
	gs.game_time = 730.0
	gs.save_game("slot2")
	_write(gs.save_path("slot3"), "{ not json")
	OS.delay_msec(1100)
	gs.game_time = 18.0
	gs.save_game("quick")
	var title := load(TITLE_SCENE).instantiate() as TitleScreen
	root.add_child(title)
	current_scene = title
	await frames(30)
	_capture(dir, "title_slots")
	title._on_load_game()
	await frames(10)
	_capture(dir, "slots_load")
	title.save_slots.close()
	await frames(3)
	title.save_slots.open("save")
	await frames(5)
	_capture(dir, "slots_save")
	title.save_slots._on_card("slot1")
	await frames(5)
	_capture(dir, "slots_confirm")
	title.queue_free()
	await frames(5)
	current_scene = null
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	for i in range(600):
		await process_frame
		if main.get_node_or_null("Loading") == null:
			break
	await frames(10)
	var pause := main.get_node_or_null("PauseMenu") as PauseMenu
	if pause:
		pause.pause()
		await frames(5)
		_capture(dir, "pause_slots")
		pause.resume()
		await frames(5)
	gs.save_game("auto")
	await frames(3)
	_capture(dir, "autosave_indicator")
	print("shots saved to %s" % dir)
	main.queue_free()
	await frames(3)
	current_scene = null
	_wipe(TEST_SAVES)
	gs.save_dir = real_dir
	gs.reset_progress()
	quit(0)
