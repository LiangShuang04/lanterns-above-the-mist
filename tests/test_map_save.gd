extends SceneTree
## Map bug-bash tests: per-save-slot persistence (discoveries, attuned arrays, notes, fog,
## grave) and gamepad controls (map expand, Spirit Sense, full map navigation).
## godot --headless --path . --script res://tests/test_map_save.gd
## Uses its own user:// save folder and never touches the player's saves or legacy cfgs.

const TEST_SAVES := "user://map_save_test_saves"
const MAIN_SCENE := "res://scenes/main.tscn"

var failures := 0
var gs: Node

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("map save test suite timed out")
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

func _wait_loaded(slot: String) -> bool:
	var got := [""]
	var cb := func(s): got[0] = s
	gs.loaded.connect(cb)
	for i in 600:
		if got[0] == slot:
			break
		await process_frame
	gs.loaded.disconnect(cb)
	await _frames(6)
	return got[0] == slot

func _load_world() -> Node:
	var main: Node = load(MAIN_SCENE).instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(8)
	return main

func _safe_player(player: Node3D) -> void:
	if "invulnerable" in player:
		player.set("invulnerable", true)
	player.set_physics_process(false)
	Game.vitals().reset()

func _pad_button(idx: int, pressed := true) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.device = 0
	e.button_index = idx
	e.pressed = pressed
	return e

func _pad_motion(axis: int, value: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.device = 0
	e.axis = axis
	e.axis_value = value
	return e

func _poi(disc: Discoveries, id: String) -> Discoveries.Poi:
	for p in disc.pois:
		if p.id == id:
			return p
	return null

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
	var legacy_travel_before := FileAccess.file_exists(FastTravel.PROD_CFG)
	var legacy_poi_before := FileAccess.file_exists(Discoveries.PROD_CFG)

	# --- 1. first run: state goes into the slot's sidecar, not a global cfg
	var main: Node = await _load_world()
	var data := main.get_node_or_null("MapData") as MapData
	var disc := main.get_node_or_null("Discoveries") as Discoveries
	var ft: FastTravel = data.travel if data else null
	var full := main.get_node_or_null("WorldMap") as WorldMap
	var player := main.get_node_or_null("Player") as Node3D
	check(data != null and disc != null and ft != null and full != null and player != null, "world map data, discoveries, fast travel and full map are in the world")
	if data == null or disc == null or ft == null or full == null or player == null:
		_cleanup(real_dir)
		quit(1)
		return
	check(data.uses_slot_store and data._slot_store_available(), "the map persists through save slots when the real backend is running")
	check(data.sidecar_path("slot1").ends_with("slot1.json.map.cfg"), "the map sidecar sits beside the save file (%s)" % data.sidecar_path("slot1"))
	_safe_player(player)
	disc.set_process(false)
	ft.set_process(false)

	# run A: two discoveries, two attuned arrays, two notes, fog and a grave
	check(disc.discover_id("rillmint_spring") and disc.discover_id("quiet_tide_hermitage"), "run A discovers two places")
	ft._attune(0)
	ft._attune(1)
	check(ft.attuned.size() == 2, "run A attunes two spirit arrays")
	ft.add_note(Vector2(4.5, -3.25), "Herbs by the spring")
	ft.add_note(Vector2(-12.0, 8.0), "East ridge")
	check(ft.notes.size() == 2 and data.player_notes.size() == 2, "run A writes two player notes")
	var fog_a := Vector3(40.0, 0.0, -40.0)
	data.reveal_around(fog_a, true)
	check(data.is_explored(fog_a), "run A reveals fog at (40, -40)")
	player.global_position = Vector3(-6.0, player.global_position.y, 14.0)
	data._on_died()
	var grave_a: Vector2 = data.grave()
	check(grave_a != Vector2.INF, "run A records a grave (%s)" % str(grave_a))
	var fog_a_before := data.explored_count()
	check(gs.save_game("slot1"), "slot1 saves")
	check(FileAccess.file_exists(data.sidecar_path("slot1")), "saving slot1 writes its map sidecar")
	var side1 := ConfigFile.new()
	check(side1.load(data.sidecar_path("slot1")) == OK and (side1.get_value("travel", "attuned", []) as Array).size() == 2 and (side1.get_value("poi", "discovered", []) as Array).size() == 2, "slot1 sidecar holds attuned arrays and discoveries")
	check((side1.get_value("map", "fog", PackedByteArray()) as PackedByteArray).size() == 4096, "slot1 sidecar holds the fog grid")

	# run B in the same world: clear everything, then a different state
	data.reset_state()
	check(disc.discovery_count() == 0 and ft.attuned.is_empty() and ft.notes.is_empty() and data.player_notes.is_empty(), "reset_state clears discoveries, attuned arrays and notes")
	check(data.grave() == Vector2.INF and not data.is_explored(fog_a), "reset_state clears the grave and fog")
	var fog_b := Vector3(-44.0, 0.0, 44.0)
	check(disc.discover_id("rillmint_spring"), "run B rediscovers the spring after reset")
	ft._attune(2)
	ft.add_note(Vector2(10.0, 10.0), "Only in slot two")
	data.reveal_around(fog_b, true)
	player.global_position = Vector3(22.0, player.global_position.y, -9.0)
	data._on_died()
	var grave_b: Vector2 = data.grave()
	check(gs.save_game("slot2"), "slot2 saves")
	check(FileAccess.file_exists(data.sidecar_path("slot2")), "saving slot2 writes its own map sidecar")

	# --- 2. loading slot1 restores only slot1's map state
	var ok1: bool = gs.load_game("slot1")
	var loaded1: bool = await _wait_loaded("slot1")
	check(ok1 and loaded1, "slot1 loads and emits loaded(slot1)")
	main = current_scene
	data = main.get_node_or_null("MapData") as MapData if main else null
	disc = main.get_node_or_null("Discoveries") as Discoveries if main else null
	ft = data.travel if data else null
	full = main.get_node_or_null("WorldMap") as WorldMap if main else null
	player = main.get_node_or_null("Player") as Node3D if main else null
	check(data != null and disc != null and ft != null and full != null and player != null, "the reloaded world has the map systems")
	if data == null or disc == null or ft == null:
		_cleanup(real_dir)
		quit(1)
		return
	check(disc.discovery_count() == 2 and _poi(disc, "rillmint_spring").discovered and _poi(disc, "quiet_tide_hermitage").discovered, "slot1 restores its two discoveries (%d)" % disc.discovery_count())
	check(ft.attuned.has(str(ft.arrays[0].id)) and ft.attuned.has(str(ft.arrays[1].id)) and not ft.attuned.has(str(ft.arrays[2].id)), "slot1 restores its attuned arrays only")
	check(ft.notes.size() == 2 and str(ft.notes[0].text) == "Herbs by the spring" and str(ft.notes[1].text) == "East ridge" and data.player_notes.size() == 2, "slot1 restores both player notes and their markers")
	check(data.is_explored(fog_a) and not data.is_explored(fog_b), "slot1 restores its fog grid only")
	check(data.explored_count() >= fog_a_before, "slot1 keeps the explored fog count (%d cells)" % data.explored_count())
	check(data.grave().distance_to(grave_a) < 0.6, "slot1 restores its grave (%s vs %s)" % [str(data.grave()), str(grave_a)])

	# --- 3. loading slot2 does not keep slot1's discoveries, arrays or notes
	var ok2: bool = gs.load_game("slot2")
	var loaded2: bool = await _wait_loaded("slot2")
	check(ok2 and loaded2, "slot2 loads and emits loaded(slot2)")
	main = current_scene
	data = main.get_node_or_null("MapData") as MapData if main else null
	disc = main.get_node_or_null("Discoveries") as Discoveries if main else null
	ft = data.travel if data else null
	player = main.get_node_or_null("Player") as Node3D if main else null
	check(data != null and disc != null and ft != null, "the slot2 world has the map systems")
	if data == null or disc == null or ft == null:
		_cleanup(real_dir)
		quit(1)
		return
	check(disc.discovery_count() == 1 and _poi(disc, "rillmint_spring").discovered and not _poi(disc, "quiet_tide_hermitage").discovered, "slot2 has only its own discovery (%d)" % disc.discovery_count())
	check(ft.attuned.size() == 1 and ft.attuned.has(str(ft.arrays[2].id)) and not ft.attuned.has(str(ft.arrays[0].id)), "slot2 has only its own attuned array")
	check(ft.notes.size() == 1 and str(ft.notes[0].text) == "Only in slot two" and data.player_notes.size() == 1, "slot2 has only its own note")
	check(data.is_explored(fog_b) and not data.is_explored(fog_a), "slot2 has only its own fog")
	check(data.grave().distance_to(grave_b) < 0.6, "slot2 restores its own grave")

	# --- 4. deleting a slot removes its map sidecar
	check(gs.delete_slot("slot2") and not FileAccess.file_exists(data.sidecar_path("slot2")), "deleting slot2 removes its map sidecar")

	# --- 5. New Game starts from a clean map (no loaded signal, stale sidecars ignored)
	var old := current_scene
	if old:
		old.queue_free()
	await _frames(6)
	gs.reset_progress()
	if gs.has_save("auto"):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(gs.save_path("auto")))
	main = await _load_world()
	data = main.get_node_or_null("MapData") as MapData
	disc = main.get_node_or_null("Discoveries") as Discoveries
	ft = data.travel if data else null
	full = main.get_node_or_null("WorldMap") as WorldMap
	player = main.get_node_or_null("Player") as Node3D
	var mini := main.get_node_or_null("Minimap") as Minimap
	var sense := main.get_node_or_null("SpiritSense") as SpiritSense
	check(data != null and disc != null and ft != null and full != null and player != null and mini != null and sense != null, "a new run builds all map systems")
	if data == null or disc == null or ft == null or full == null or player == null or mini == null or sense == null:
		_cleanup(real_dir)
		quit(1)
		return
	check(disc.discovery_count() == 0 and ft.attuned.is_empty() and ft.notes.is_empty() and data.player_notes.is_empty(), "New Game starts with no discoveries, attuned arrays or notes")
	check(data.grave() == Vector2.INF, "New Game starts with no grave")
	check(not data.is_explored(fog_a) and not data.is_explored(fog_b), "New Game starts with fresh fog")
	_safe_player(player)
	disc.set_process(false)
	ft.set_process(false)
	sense.set_process(false)

	# --- 6. joypad bindings: map_expand on D-pad Up, spirit_sense on RT, no clashing pad binds
	var expand_pad := false
	for ev in InputMap.action_get_events("map_expand"):
		if ev is InputEventJoypadButton and (ev as InputEventJoypadButton).button_index == JOY_BUTTON_DPAD_UP:
			expand_pad = true
	check(expand_pad, "map_expand has a gamepad event (D-pad Up)")
	var sense_pad := false
	for ev in InputMap.action_get_events("spirit_sense"):
		if ev is InputEventJoypadMotion and (ev as InputEventJoypadMotion).axis == JOY_AXIS_TRIGGER_RIGHT and (ev as InputEventJoypadMotion).axis_value > 0.5:
			sense_pad = true
	check(sense_pad, "spirit_sense has a gamepad event (right trigger)")
	var rt_clash := false
	var dpad_clash := false
	for a in InputMap.get_actions():
		var an := str(a)
		if an != "spirit_sense":
			for ev in InputMap.action_get_events(a):
				if ev is InputEventJoypadMotion and (ev as InputEventJoypadMotion).axis == JOY_AXIS_TRIGGER_RIGHT:
					rt_clash = true
		if an != "map_expand" and not an.begins_with("ui_"):
			for ev in InputMap.action_get_events(a):
				if ev is InputEventJoypadButton and (ev as InputEventJoypadButton).button_index == JOY_BUTTON_DPAD_UP:
					dpad_clash = true
	check(not rt_clash, "RT is bound to spirit_sense only")
	check(not dpad_clash, "D-pad Up is not bound to another gameplay action")

	# --- 7. minimap expand and Spirit Sense accept pad input
	mini.set_expanded(false)
	mini._input(_pad_button(JOY_BUTTON_DPAD_UP))
	check(mini.expanded, "D-pad Up expands the minimap")
	mini._input(_pad_button(JOY_BUTTON_DPAD_UP))
	check(not mini.expanded, "D-pad Up again shrinks the minimap")
	var casts_before := sense.cast_count
	sense._input(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0))
	check(sense.cast_count == casts_before + 1, "RT casts Spirit Sense (%d -> %d)" % [casts_before, sense.cast_count])

	# --- 8. full map gamepad navigation
	full.open()
	await _frames(3)
	check(full.is_open and paused, "the full map opens for the pad checks")
	var z0: float = full.zoom
	full._input(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0))
	full._step_pad(0.25)
	check(full.zoom > z0 + 0.01, "right trigger zooms in (%.2f -> %.2f)" % [z0, full.zoom])
	full._input(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 0.0))
	var z1: float = full.zoom
	full._input(_pad_motion(JOY_AXIS_TRIGGER_LEFT, 1.0))
	full._step_pad(0.25)
	check(full.zoom < z1 - 0.01, "left trigger zooms out (%.2f -> %.2f)" % [z1, full.zoom])
	full._input(_pad_motion(JOY_AXIS_TRIGGER_LEFT, 0.0))
	check(full._pad_mode, "pad input turns on the centre crosshair mode")
	full.set_zoom(4.0)
	var c0: Vector2 = full.center
	full._input(_pad_motion(JOY_AXIS_LEFT_X, 1.0))
	full._step_pad(0.25)
	check(full.center.x > c0.x + 1.0, "left stick pans the scroll east (%.1f -> %.1f)" % [c0.x, full.center.x])
	full._input(_pad_motion(JOY_AXIS_LEFT_X, 0.0))
	full._input(_pad_motion(JOY_AXIS_LEFT_Y, -1.0))
	full._step_pad(0.25)
	check(full.center.y < c0.y - 1.0, "left stick pans the scroll north (%.1f -> %.1f)" % [c0.y, full.center.y])
	full._input(_pad_motion(JOY_AXIS_LEFT_Y, 0.0))

	# A: travel/confirm on the attuned array under the centre crosshair
	ft._attune(0)
	var a0: Dictionary = ft.arrays[0]
	full.center = a0.pos
	full._clamp_center()
	full._apply_view()
	await _frames(1)
	check(full.pad_travel_target() == str(a0.id), "the attuned array under the centre crosshair is the travel target")
	full._input(_pad_button(JOY_BUTTON_A, true))
	check(full.pending_travel == str(a0.id) and full.travel_dialog.visible, "A opens travel for the array under the crosshair")
	ft._intensity = 1.0
	full._input(_pad_button(JOY_BUTTON_A, true))
	check(full.pending_travel == "" and not full.travel_dialog.visible and full.is_open, "A confirms the prompt (blocked in combat keeps the map open)")
	ft._intensity = 0.0

	# Y: waypoint at the crosshair, Y again removes it
	data.clear_waypoint()
	full.center = a0.pos
	full._apply_view()
	full._input(_pad_button(JOY_BUTTON_Y, true))
	check(data.waypoint != null and data.waypoint.pos.distance_to(a0.pos) < 1.0, "Y sets a waypoint under the centre crosshair")
	full._input(_pad_button(JOY_BUTTON_Y, true))
	check(data.waypoint == null, "Y again removes the waypoint")

	# X: note at the crosshair, B cancels the editor without closing the map
	full._input(_pad_button(JOY_BUTTON_X, true))
	check(full.is_editing_note() and full.note_edit.visible, "X opens the note editor at the crosshair")
	full._input(_pad_button(JOY_BUTTON_B, true))
	check(not full.is_editing_note() and full.is_open, "B cancels the note editor and keeps the map open")

	# B: close the map and unpause
	full._input(_pad_button(JOY_BUTTON_B, true))
	check(not full.is_open and not paused, "B closes the front map and unpauses the game")
	await _frames(2)

	# --- 9. legacy global cfg files are not written by the slot store
	check(legacy_travel_before or not FileAccess.file_exists(FastTravel.PROD_CFG), "the slot store does not create user://map_travel.cfg")
	check(legacy_poi_before or not FileAccess.file_exists(Discoveries.PROD_CFG), "the slot store does not create user://map_poi.cfg")

	_cleanup(real_dir)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _cleanup(real_dir: String) -> void:
	if gs != null:
		gs.save_dir = real_dir
		gs.autosave_enabled = false
		gs.continue_on_start = false
	_wipe(TEST_SAVES)
