extends SceneTree
## Map tests: godot --headless --path . --script res://tests/test_map.gd
## Runs against the real autoloads (GameState included): the map duck-types the backend.

var failures := 0

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("map test suite timed out")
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
	root.size = Vector2i(1280, 720)  # the layout checks are in design pixels at 720p
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(6)
	var mini := main.get_node_or_null("Minimap") as Minimap
	var full := main.get_node_or_null("WorldMap") as WorldMap
	var data := main.get_node_or_null("MapData") as MapData
	var player := main.get_node("Player") as CharacterBody3D
	var rig = main.get_node("Player/CameraRig")
	check(mini != null and full != null and data != null, "minimap, full map and map data are in the world")
	if mini == null or full == null or data == null:
		quit(1)
		return

	# --- data
	check(data.types.size() >= 10 and data.types.has("quest") and data.types.has("elite"), "marker types loaded from map_markers.json (%d)" % data.types.size())
	check(data.ruins.size() == 20, "20 ruin footprints (%d)" % data.ruins.size())
	var sites := data.places.filter(func(m): return m.type == "site")
	check(sites.size() == 6, "6 sites placed (%d)" % sites.size())
	check(data.regions.size() == 6 and data.notes.size() == 8, "6 region names and 8 notes placed (%d, %d)" % [data.regions.size(), data.notes.size()])
	check(data.enemies.size() > 0 and data.loot.size() > 0, "enemies and loot found (%d, %d)" % [data.enemies.size(), data.loot.size()])

	# --- minimap layout: top right, 180 px, clear of the compass and the quest tracker
	var r := mini.frame.get_global_rect()
	var vw: float = mini.root.size.x
	check(is_equal_approx(r.size.x / mini.root.scale.x, 180.0), "minimap is 180 px")
	check(r.end.x / mini.root.scale.x <= vw and r.end.x / mini.root.scale.x > vw - 60.0 and r.position.y / mini.root.scale.x < 40.0, "minimap sits in the top-right corner")
	var hud := main.get_node("HUD")
	var compass: Control = hud.get("compass")
	check(not compass.get_global_rect().intersects(r), "minimap does not overlap the compass (%s vs %s)" % [r, compass.get_global_rect()])
	var tracker: Control = hud.get("tracker")
	check(tracker.offset_top >= mini.frame.offset_bottom, "the quest tracker moved under the minimap")

	# --- heading follows the player's body (player.model), not the camera
	var model := player.get_node("Model") as Node3D
	check(model != null, "the player has a body model")
	rig.yaw = -PI / 2  # camera looks east
	model.rotation.y = 0.0
	mini._has_heading = false
	mini._follow(0.0)  # first valid frame snaps
	await _frames(2)
	check(absf(mini.heading) < 0.01, "facing north with the camera east: heading 0 (%.3f)" % mini.heading)
	rig.yaw = PI / 2  # camera looks west, body still north
	await _frames(2)
	check(absf(mini.heading) < 0.01, "turning only the camera leaves the heading unchanged (%.3f)" % mini.heading)
	model.rotation.y = -PI / 2  # body faces east
	mini._follow(10.0)
	await _frames(2)
	check(absf(mini.heading - PI / 2) < 0.01, "facing east: heading 90° (%.3f)" % mini.heading)
	check(absf(float(mini.ground.material.get_shader_parameter("heading")) - mini.heading) < 1e-4, "the ground shader turns with the heading")

	# --- a marker 30 m north lands in the right place
	var at := player.global_position + Vector3(0, 0, -30)
	var pin := data.add_marker("quest", at, "Test pin")
	model.rotation.y = 0.0
	mini._follow(10.0)
	await _frames(2)
	var s := mini.project(at)
	var k := mini.px_per_m
	check(s.z == 0.0 and absf(s.x) < 0.5 and absf(s.y + 30.0 * k) < 0.5, "30 m north, facing north: straight up %.1f px (%.1f, %.1f)" % [30.0 * k, s.x, s.y])
	model.rotation.y = -PI / 2
	mini._follow(10.0)
	await _frames(2)
	s = mini.project(at)
	check(s.z == 0.0 and absf(s.x + 30.0 * k) < 0.5 and absf(s.y) < 0.5, "30 m north, facing east: to the left (%.1f, %.1f)" % [s.x, s.y])
	# --- 60 m away clamps to the rim
	var far := player.global_position + Vector3(60, 0, 0)
	model.rotation.y = 0.0
	mini._follow(10.0)
	await _frames(2)
	s = mini.project(far)
	check(s.z == 1.0 and absf(Vector2(s.x, s.y).length() - mini.rim_px) < 0.5 and s.x > 0.0, "60 m east clamps to the rim on the right (%.1f, %.1f)" % [s.x, s.y])
	data.remove_marker(pin)
	model.rotation.y = 0.0
	mini._follow(10.0)

	# --- fog of war opens as the player moves
	var before := data.explored_count()
	check(before > 0 and data.is_explored(player.global_position), "fog is open round the start (%d cells)" % before)
	var spot := Vector3(-40, player.global_position.y + 2.0, -40)
	check(not data.is_explored(spot), "far corner starts fogged")
	player.global_position = spot
	await create_timer(0.6).timeout
	check(data.is_explored(spot) and data.explored_count() > before, "fog revealed after moving (%d → %d cells)" % [before, data.explored_count()])
	check(not data.is_explored(spot + Vector3(30, 0, 0)), "fog stays beyond 20 m")
	player.global_position = Vector3(0, 2, 0)
	await _frames(3)

	# --- M opens and closes the full map, which pauses the game
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_key(KEY_M)
	await _frames(3)
	check(full.is_open and full.visible and paused, "M opens the full map and pauses the game")
	check(not mini.frame.visible or full.layer > mini.layer, "the full map covers the minimap")
	# --- zoom stays within 1-4×
	for i in 40:
		var w := InputEventMouseButton.new()
		w.button_index = MOUSE_BUTTON_WHEEL_UP
		w.pressed = true
		w.position = full.sheet.size * 0.5
		full._on_gui_input(w)
	check(is_equal_approx(full.zoom, WorldMap.MAX_ZOOM), "wheel up stops at 4× (%.2f)" % full.zoom)
	for i in 40:
		var w := InputEventMouseButton.new()
		w.button_index = MOUSE_BUTTON_WHEEL_DOWN
		w.pressed = true
		w.position = Vector2(100, 100)
		full._on_gui_input(w)
	check(is_equal_approx(full.zoom, WorldMap.MIN_ZOOM), "wheel down stops at 1× (%.2f)" % full.zoom)
	full.set_zoom(2.0, full.sheet.size * 0.25)
	var pin_world := full.sheet_to_world(full.sheet.size * 0.25)
	full.set_zoom(3.0, full.sheet.size * 0.25)
	check(full.sheet_to_world(full.sheet.size * 0.25).distance_to(pin_world) < 0.01, "zoom keeps the point under the cursor still")
	var c0 := full.center
	full.pan(Vector2(100, 0))
	check(full.center.x < c0.x, "dragging pans the map")
	full.pan(Vector2(100000, 100000))
	check(absf(full.center.x) <= MapData.HALF + 6.0 and absf(full.center.y) <= MapData.HALF + 6.0, "panning stays on the sheet")
	# right-click: a waypoint
	var rc := InputEventMouseButton.new()
	rc.button_index = MOUSE_BUTTON_RIGHT
	rc.pressed = true
	rc.position = full.sheet.size * 0.5
	full._on_gui_input(rc)
	check(data.waypoint != null, "right-click sets a waypoint")
	await _frames(2)
	_key(KEY_M)
	await _frames(2)
	check(not full.is_open and not paused, "M again closes it and the game runs")
	await create_timer(0.4).timeout
	check(not full.visible, "it is hidden once the close animation ends")
	_key(KEY_M)
	await _frames(2)
	_key(KEY_ESCAPE)
	await _frames(2)
	check(not full.is_open and not paused, "Esc closes the full map")
	check(not main.get_node("PauseMenu").visible, "Esc on the map does not open the pause menu")
	await create_timer(0.4).timeout
	data.clear_waypoint()

	# --- quest targets from the real backend: a visit step marks its site, a kill step the nearest one
	var st := Game.state()
	if st and "quests" in st and st.get("quests").has_method("start"):
		st.get("quests").start("q_track_clearance")
		st.get("quests").start("q_hound_cull")
		data.refresh()
		var visit := data.dynamic.filter(func(m): return m.type == "quest" and m.id == "q_track_clearance")
		var yard := data.places.filter(func(m): return m.label == "The Old Weirs")
		check(visit.size() == 1 and yard.size() == 1 and visit[0].pos.distance_to(yard[0].pos) < 0.01, "a visit quest puts an objective on its site")
		var hunt := data.dynamic.filter(func(m): return m.type == "quest" and m.id == "q_hound_cull")
		check(hunt.size() == 1 and hunt[0].node != null and str(hunt[0].node.get("enemy_id")) == "rust_hound", "a kill quest puts an objective on the nearest target")
		st.call("reset_progress")
		data.refresh()
	else:
		check(false, "the backend runs quests (Game.state().quests.start)")

	# --- an enemy freed between refreshes: both maps skip it
	var victim: Node = data.enemies[0]
	victim.queue_free()
	await _frames(2)
	mini.redraw_marks()
	full.open()
	await _frames(3)
	full.close()
	await _frames(2)
	check(data.enemies.size() > 0, "a freed enemy is skipped until the next refresh")
	data.refresh()
	check(not data.enemies.has(victim), "the refresh drops it")

	# --- grave
	data._on_died()
	check(data.grave() != Vector2.INF, "the grave is marked where the player died")
	MapData.death_at = Vector2.INF

	# --- performance: marker redraw cost, no allocations in the per-frame path
	var draws := 0
	var total_us := 0
	for i in 30:
		mini.redraw_marks()
		await process_frame
		if mini.marks.last_draw_us > 0:
			draws += 1
			total_us += mini.marks.last_draw_us
	var avg := float(total_us) / maxf(draws, 1) / 1000.0
	print("minimap marker redraw: %.3f ms avg over %d draws (%d enemies, %d loot)" % [avg, draws, data.enemies.size(), data.loot.size()])
	check(draws == 0 or avg < 0.6, "a marker redraw costs < 0.6 ms (%.3f ms; at 20 Hz < 0.2 ms/frame)" % avg)
	var objs := Performance.get_monitor(Performance.OBJECT_COUNT)
	var t0 := Time.get_ticks_usec()
	for i in 600:
		mini._tick = 1.0  # the per-frame path, not the redraw
		mini._process(0.001)
	var per := (Time.get_ticks_usec() - t0) / 600.0 / 1000.0
	check(Performance.get_monitor(Performance.OBJECT_COUNT) == objs, "the minimap's per-frame path allocates no objects")
	check(per < 0.05, "the minimap's per-frame path costs < 0.05 ms (%.4f ms)" % per)
	t0 = Time.get_ticks_usec()
	data.refresh()
	var refresh_ms := (Time.get_ticks_usec() - t0) / 1000.0
	check(refresh_ms < 3.0, "the once-a-second refresh costs < 3 ms (%.2f ms)" % refresh_ms)

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
