extends SceneTree
## Opening and ending cinematic tests:
##   godot --headless --path . --script res://tests/test_story_cinema.gd

const DATA_PATH := "res://data/cinematics.json"
const LANDMARKS_PATH := "res://data/landmarks.json"
const UI_TEXT_PATH := "res://data/ui_text.json"
const ELDER_PATH := "res://data/dialogue_elder_mu.json"
const MAIN_SCENE := "res://scenes/main.tscn"

class FakeState:
	var _pending := {}
	var save_now := false
	func has_save(_slot: String) -> bool:
		return save_now

var failures := 0
var data: Dictionary = {}
var ui_text: Dictionary = {}
var landmarks: Dictionary = {}
var site_names: Array = []
var main: Node3D
var cin: Cinematics
var player: CharacterBody3D
var rig: Node3D
var ui: DialogueUI
var orig_camera: Camera3D
var elder: Node3D
var opened_events: Array = []
var ending_events := 0

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
		await process_frame

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("story cinema test suite timed out")
		quit(1)
	)

func _parse(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		check(false, "%s exists" % path)
		return null
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed == null:
		check(false, "%s parses as JSON" % path)
	return parsed

func _is_num(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))

func _is_vec3(v: Variant) -> bool:
	return v is Array and (v as Array).size() == 3 and (v as Array).all(func(x): return _is_num(x))

func _is_color(v: Variant) -> bool:
	return _is_vec3(v) and (v as Array).all(func(x): return float(x) >= 0.0 and float(x) <= 1.0)

func _send_key(code: Key) -> void:
	var down := InputEventKey.new()
	down.keycode = code
	down.physical_keycode = code
	down.pressed = true
	Input.parse_input_event(down)
	Input.flush_buffered_events()
	await process_frame
	var up := InputEventKey.new()
	up.keycode = code
	up.physical_keycode = code
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await process_frame

func _run() -> void:
	var d: Variant = _parse(DATA_PATH)
	if d is Dictionary:
		data = d
	var u: Variant = _parse(UI_TEXT_PATH)
	if u is Dictionary:
		ui_text = u
	var l: Variant = _parse(LANDMARKS_PATH)
	if l is Dictionary:
		landmarks = l
		if l.get("sites") is Array:
			for s in l.sites:
				if s is Dictionary and s.get("name") is String:
					site_names.append(str(s.name))
	_data_tests()
	var gs := Game.state()
	if gs != null and gs.has_method("reset_progress"):
		gs.call("reset_progress")
	Game.inventory().clear()
	Game.vitals().reset()
	main = load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(90)
	player = main.get_node_or_null("Player") as CharacterBody3D
	rig = player.get_node_or_null("CameraRig") as Node3D if player != null else null
	orig_camera = root.get_viewport().get_camera_3d()
	ui = get_first_node_in_group("dialogue_ui") as DialogueUI
	cin = main.get_node_or_null("Story/Cinematics") as Cinematics
	for n in get_nodes_in_group("npc"):
		if str(n.get("npc_id")) == "elder_mu":
			elder = n as Node3D
	_inert_tests()
	await _opening_tests()
	await _ending_tests()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _data_tests() -> void:
	check(not data.is_empty(), "data/cinematics.json loads")
	var opening: Dictionary = data.get("opening", {}) if data.get("opening") is Dictionary else {}
	var ending: Dictionary = data.get("ending", {}) if data.get("ending") is Dictionary else {}
	check(not opening.is_empty() and not ending.is_empty(), "cinematics.json has opening and ending blocks")
	check(str(ui_text.get("game_title", "")) == "Lanterns Above the Mist", "ui_text game_title is Lanterns Above the Mist")
	check(str(opening.get("title_fallback", "")) == str(ui_text.get("game_title", "")), "opening title fallback matches ui_text game_title")
	check(str(opening.get("subtitle_fallback", "")) == str(ui_text.get("game_subtitle", "")), "opening subtitle fallback matches ui_text game_subtitle")
	var narration: Variant = opening.get("narration", [])
	var narr_ok: bool = narration is Array and (narration as Array).size() >= 4 and (narration as Array).size() <= 6
	if narr_ok:
		for line in narration:
			if not (line is String) or str(line).strip_edges() == "" or str(line).length() > 130:
				narr_ok = false
	check(narr_ok and narration is Array, "opening has 4-6 short non-empty narration lines (%d)" % ((narration as Array).size() if narration is Array else 0))
	var joined := " ".join(PackedStringArray(narration.map(func(x): return str(x)))) if narration is Array else ""
	var low := joined.to_lower()
	check("mistsea" in low and "lantern" in low and "hall" in low and "disciple" in low, "narration carries the lore premise (Mistsea, lanterns, Hall, last disciple)")
	check(_is_num(opening.get("total")) and float(opening.total) >= 20.0 and float(opening.total) <= 40.0, "opening fits the first 40 seconds (total %.1f)" % float(opening.get("total", 0.0)))
	for k in ["fade_in", "title_start", "title_time", "line_start", "line_time", "line_fade", "outro_fade"]:
		check(_is_num(opening.get(k)) and float(opening[k]) > 0.0, "opening.%s is a positive number" % k)
	check(str(opening.get("skip_hint", "")).contains("Esc") and str(opening.get("skip_hint", "")).contains("Space"), "opening skip hint names Esc and Space")
	check(str(opening.get("handoff_hint", "")).contains("Elder Mu"), "opening handoff hint tells the player to talk to Elder Mu")
	var shots: Variant = opening.get("shots", [])
	var shots_ok: bool = shots is Array and (shots as Array).size() >= 4
	var used_sites := {}
	var elder_shot := false
	if shots is Array:
		for s in shots:
			if not s is Dictionary:
				shots_ok = false
				continue
			var shot: Dictionary = s
			var site := str(shot.get("site", ""))
			if site != "" and not site in site_names:
				shots_ok = false
			if site != "":
				used_sites[site] = true
			if not _is_vec3(shot.get("offset")):
				shots_ok = false
			if shot.has("look_npc"):
				if str(shot.look_npc) == "elder_mu":
					elder_shot = true
			elif not _is_vec3(shot.get("look_offset")):
				shots_ok = false
			elif str(shot.get("look_site", "")) != "" and not str(shot.get("look_site", "")) in site_names:
				shots_ok = false
	check(shots_ok, "opening shots are valid site-based camera keys (%d shots)" % ((shots as Array).size() if shots is Array else 0))
	check(used_sites.size() >= 4, "opening fly-over visits at least 4 real sites (%d)" % used_sites.size())
	check(elder_shot, "opening fly-over ends on Elder Mu")
	var lines: Variant = ending.get("lines", [])
	var end_lines_ok: bool = lines is Array and (lines as Array).size() >= 3 and (lines as Array).size() <= 6
	if lines is Array:
		for line in lines:
			if not (line is String) or str(line).strip_edges() == "":
				end_lines_ok = false
	check(end_lines_ok, "ending has 3-6 epilogue lines (%d)" % ((lines as Array).size() if lines is Array else 0))
	check(str(ending.get("end_title", "")) == "THE END", "ending end card reads THE END")
	check(str(ending.get("continue_hint", "")) != "", "ending has a continue-playing hint")
	var last_site := str(site_names[site_names.size() - 1]) if not site_names.is_empty() else ""
	check(str(ending.get("site", "")) in site_names and str(ending.get("site", "")) == last_site, "ending lantern lights at the last site (%s)" % str(ending.get("site", "")))
	check(_is_color(ending.get("lantern_color")) and _is_num(ending.get("lantern_energy")) and float(ending.lantern_energy) > 0.0 and _is_num(ending.get("lantern_range")) and float(ending.lantern_range) > 0.0, "ending lantern colour/energy/range are valid")
	check(_is_num(ending.get("particle_count")) and int(ending.particle_count) >= 16, "ending lantern has a meaningful GPUParticles3D count")
	check(_is_color(ending.get("mist_warm_color")) and _is_num(ending.get("mist_warm_energy")) and _is_num(ending.get("ambient_warm_energy")), "ending mist warm colour and energy are valid")
	var cam: Variant = ending.get("camera", {})
	check(cam is Dictionary and _is_vec3(cam.get("start")) and _is_vec3(cam.get("look_start")) and _is_vec3(cam.get("end")) and _is_vec3(cam.get("look_end")), "ending camera start/look/end keys are valid")
	check(_vec3_y(cam.get("end") if cam is Dictionary else null) > _vec3_y(cam.get("start") if cam is Dictionary else null) + 5.0, "ending camera rises (end above start)")
	for k in ["light_start", "light_time", "camera_start", "rise_time", "lines_start", "line_time", "end_start", "end_fade", "end_hold", "total", "outro_fade"]:
		check(_is_num(ending.get(k)) and float(ending[k]) > 0.0, "ending.%s is a positive number" % k)
	check(float(ending.get("total", 0.0)) > float(ending.get("end_start", 0.0)) + float(ending.get("end_fade", 0.0)), "ending total leaves time to read THE END")

	var fresh := FakeState.new()
	check(Cinematics._looks_like_new_game(fresh), "new-game check is true with no save and no pending load")
	var saved := FakeState.new()
	saved.save_now = true
	check(not Cinematics._looks_like_new_game(saved), "new-game check is false when an auto save exists (loaded save)")
	var pending := FakeState.new()
	pending._pending = {"player": {}}
	check(not Cinematics._looks_like_new_game(pending), "new-game check is false while a load is pending")
	check(not Cinematics._looks_like_new_game(null), "new-game check is false without a game state")

func _vec3_y(v: Variant) -> float:
	return float(v[1]) if v is Array and (v as Array).size() >= 3 else 0.0

func _canvas_layers() -> Array:
	var out: Array = []
	for n in root.find_children("*", "CanvasLayer", true, false):
		var l := n as CanvasLayer
		if l != null and cin != null and l != cin._layer:
			out.append([l, l.visible])
	return out

func _all_layers_hidden(layers: Array) -> bool:
	for pair in layers:
		var l: CanvasLayer = pair[0]
		if is_instance_valid(l) and l.visible:
			return false
	return true

func _layers_match(layers: Array) -> bool:
	for pair in layers:
		var l: CanvasLayer = pair[0]
		if is_instance_valid(l) and l.visible != bool(pair[1]):
			return false
	return true

func _color_dist(a: Color, b: Color) -> float:
	return Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length()

func _inert_tests() -> void:
	check(cin != null, "world has Story/Cinematics")
	check(ui != null and player != null and elder != null, "world has DialogueUI, Player and Elder Mu")
	if cin == null:
		return
	check(not cin.is_active() and cin.phase == "idle", "cinematics starts idle in a scripted test run")
	check(not cin.is_overlay_visible(), "cinematics overlay is hidden while idle")
	check(cin.get_node_or_null("NinthLantern") == null and cin.get_lantern_light() == null and cin.get_lantern_particles() == null, "no lantern is built until the ending starts")
	check(player.process_mode != Node.PROCESS_MODE_DISABLED, "player is not frozen while cinematics is idle")
	check(root.get_viewport().get_camera_3d() == orig_camera, "the gameplay camera stays current while idle")
	check(cin._scripted() and not cin._auto_allowed(), "automatic triggers are off in scripted runs")

func _opening_tests() -> void:
	if cin == null:
		return
	var o: Dictionary = data.get("opening", {})
	var lines: Array = o.get("narration", [])
	cin.opening_finished.connect(func(skipped: bool): opened_events.append(skipped))
	var layers_before := _canvas_layers()
	check(layers_before.size() >= 3 and layers_before.any(func(pair): return bool(pair[1])), "world has several visible CanvasLayers before the opening (%d)" % layers_before.size())
	var ok := cin.play_opening()
	await frames(1)
	check(ok and cin.is_active() and cin.phase == "opening", "play_opening starts the opening sequence")
	var hud_layer := get_first_node_in_group("hud") as CanvasLayer
	check(hud_layer != null and not hud_layer.visible, "HUD CanvasLayer is hidden while the opening plays")
	check(ui != null and not ui.visible, "DialogueUI CanvasLayer is hidden while the opening plays")
	check(_all_layers_hidden(layers_before), "every other CanvasLayer is hidden while the opening plays")
	check(cin._title_box is VBoxContainer and cin._title_label.get_parent() == cin._title_box and cin._subtitle_label.get_parent() == cin._title_box, "title and subtitle live in a VBoxContainer")
	var title_rect := cin._title_label.get_global_rect()
	var sub_rect := cin._subtitle_label.get_global_rect()
	check(title_rect.size.y > 10.0 and sub_rect.position.y >= title_rect.end.y - 0.5, "subtitle does not overlap the big title (title ends %.1f, subtitle starts %.1f)" % [title_rect.end.y, sub_rect.position.y])
	var player_frozen: bool = player.process_mode == Node.PROCESS_MODE_DISABLED or player.get("input_locked") == true
	check(player_frozen, "opening freezes the player")
	check(root.get_viewport().get_camera_3d() == cin._cam and cin._cam != null and cin._cam.current, "opening makes its Camera3D current")
	check(cin.is_overlay_visible(), "opening shows its CanvasLayer overlay")
	check(cin._title_label.text == "Lanterns Above the Mist", "title label shows ui_text game_title")
	check(cin._subtitle_label.text == str(ui_text.get("game_subtitle", "")), "subtitle label shows ui_text game_subtitle")
	check(cin._skip_label.text == str(o.get("skip_hint", "")), "skip hint shows Esc / Space")
	check(cin._layer.layer > 10 and cin._layer.is_in_group("ui_screen"), "overlay sits above the HUD and blocks the pause menu")
	var title_mid := float(o.title_start) + float(o.title_fade) + 0.2
	cin.seek(title_mid)
	await frames(1)
	check(cin._title_label.modulate.a > 0.5, "title is visible during its hold")
	check(cin._fade.color.a < 0.1, "screen has faded in from black by the title hold")
	var all_lines := true
	var cam_start := Vector3.ZERO
	for i in lines.size():
		cin.seek(float(o.line_start) + float(i) * float(o.line_time) + float(o.line_fade) + 0.1)
		await frames(1)
		var line_ok: bool = cin._narration.text == str(lines[i]) and cin._narration.modulate.a > 0.5
		if not line_ok:
			all_lines = false
		if i == 1:
			cam_start = cin._cam.global_position
	check(all_lines, "all %d narration lines appear in order with readable alpha" % lines.size())
	cin.seek(float(o.total) - 6.0)
	await frames(1)
	check(cin._cam.global_position.distance_to(cam_start) > 2.0, "camera flies along the map path (moved %.1f m)" % cin._cam.global_position.distance_to(cam_start))
	var y_at_5 := 0.0
	cin.seek(float(o.line_start) + 1.0)
	await frames(1)
	y_at_5 = cin._cam.global_position.y
	check(cin._cam.global_position.distance_to(Vector3.ZERO) > 1.0 and is_finite(y_at_5), "opening camera is positioned on the real map")
	cin.seek(5.0)
	await frames(1)
	await _send_key(KEY_SPACE)
	await frames(2)
	check(not cin.is_active() and cin.phase == "idle", "Space skips the opening")
	check(cin.last_skipped and opened_events == [true], "skip reports skipped=true through opening_finished")
	check(not cin.is_overlay_visible(), "overlay hides on skip")
	check(_layers_match(layers_before), "all CanvasLayers are restored to their previous visibility after skip")
	check(hud_layer != null and hud_layer.visible, "HUD is visible again after skip")
	check(player.process_mode != Node.PROCESS_MODE_DISABLED or player.get("input_locked") != true, "control returns to the player after skip")
	check(root.get_viewport().get_camera_3d() == orig_camera, "gameplay camera is current again after skip")
	check(cin.last_hint == str(o.get("handoff_hint", "")), "handoff hint points to Elder Mu")
	var hud := get_first_node_in_group("hud")
	var hint_shown := false
	if hud != null:
		var lbl: Variant = hud.get("toast_label")
		if lbl is Label and (lbl as Label).text == str(o.get("handoff_hint", "")):
			hint_shown = true
	check(hint_shown and cin.last_hint == str(o.get("handoff_hint", "")), "handoff hint is delivered through the visible HUD toast")

	cin.opening_played = false
	check(cin.play_opening(), "opening can be started explicitly again after a reset")
	cin.seek(4.0)
	await frames(1)
	await _send_key(KEY_ESCAPE)
	await frames(2)
	check(not cin.is_active() and cin.last_skipped, "Esc skips the opening")
	check(_layers_match(layers_before), "all CanvasLayers are restored after Esc skip")

	cin.opening_played = false
	check(cin.play_opening(), "opening starts for the natural-end check")
	cin.rate = 1.0
	cin.seek(float(o.total))
	await frames(2)
	check(not cin.is_active() and not cin.last_skipped, "opening finishes by itself at total time")
	check(root.get_viewport().get_camera_3d() == orig_camera, "camera restored on natural opening finish")
	check(_layers_match(layers_before), "all CanvasLayers are restored to their previous visibility after natural finish")
	await create_timer(1.2).timeout
	check(not cin.is_overlay_visible(), "overlay fades out and hides after natural finish")

func _close_dialogue() -> void:
	var guard := 0
	while ui.is_open() and guard < 80:
		guard += 1
		var box := ui.get("_choices_box") as VBoxContainer
		var buttons: Array = []
		if box != null:
			for ch in box.get_children():
				if ch is Button and not ch.is_queued_for_deletion() and (ch as Button).visible:
					buttons.append(ch)
		if not buttons.is_empty():
			ui.call("_pick", 0)
		else:
			ui.advance()
		await frames(1)

func _ending_tests() -> void:
	if cin == null or ui == null or elder == null:
		return
	var gs := Game.state()
	var q: Variant = gs.get("quests") if gs != null else null
	if q != null:
		var done: Variant = q.get("done")
		if done is Array and not "q_main_unstruck_bell" in (done as Array):
			(done as Array).append("q_main_unstruck_bell")
	var elder_data := Dialogue.load_file(ELDER_PATH)
	# Inert trigger check: in a scripted run closing the ending dialogue must not auto-start.
	ui.open(elder, elder_data)
	await frames(2)
	var end_node_id := str(ui.runner.get("_current")) if ui.runner != null else "<no runner>"
	check(ui.is_open() and ui.runner != null and end_node_id == "ending", "Elder Mu opens his ending node once q_main_unstruck_bell is done (data=%d open=%s node=%s)" % [elder_data.size(), str(ui.is_open()), end_node_id])
	await _close_dialogue()
	await frames(3)
	check(not cin.is_active() and not cin.ending_played, "ending does not auto-start in a scripted run")
	check(cin.get_node_or_null("NinthLantern") == null, "no lantern appears during an inert run")

	# Explicit trigger path: force the auto trigger and close Elder Mu's ending dialogue.
	var ending_layers_before := _canvas_layers()
	cin.force_auto = true
	cin.ending_finished.connect(func(): ending_events += 1)
	ui.open(elder, elder_data)
	await frames(3)
	check(cin._elder_ending_seen, "cinematics watches the elder ending node while the dialogue is open")
	await _close_dialogue()
	await frames(4)
	check(cin.is_active() and cin.phase == "ending", "ending starts when the elder's ending dialogue closes and the quest is done (phase=%s)" % cin.phase)
	check(_all_layers_hidden(ending_layers_before), "every other CanvasLayer is hidden while the ending plays")
	var hud_layer_end := get_first_node_in_group("hud") as CanvasLayer
	check(hud_layer_end != null and not hud_layer_end.visible, "HUD CanvasLayer is hidden while the ending plays")
	var e: Dictionary = data.get("ending", {})
	var light := cin.get_lantern_light()
	var particles := cin.get_lantern_particles()
	var lantern := cin.get_node_or_null("NinthLantern") as Node3D
	check(lantern != null and light is OmniLight3D and particles is GPUParticles3D, "ending builds the ninth lantern with an OmniLight3D and GPUParticles3D")
	check(lantern != null and lantern.is_inside_tree() and lantern.global_position.distance_to(cin._site_center(str(e.get("site", "")))) < 0.5, "lantern stands at the last site (%s)" % str(e.get("site", "")))
	check(particles != null and particles.amount == int(e.get("particle_count", 0)), "lantern particles use the configured count")
	check(player.process_mode == Node.PROCESS_MODE_DISABLED or player.get("input_locked") == true, "ending freezes the player during the sequence")
	check(root.get_viewport().get_camera_3d() == cin._cam and cin._cam.current, "ending uses its own Camera3D")
	check(cin.is_overlay_visible(), "ending shows the cinematic overlay")
	var env: Environment = (main.get_node("WorldEnvironment") as WorldEnvironment).environment
	var fog0 := env.fog_light_color
	var cam_y0 := cin._cam.global_position.y
	var light_t := float(e.light_start) + float(e.light_time) + 0.1
	cin.seek(light_t)
	await frames(2)
	var target_energy := float(e.lantern_energy)
	check(light != null and light.light_energy > target_energy * 0.5, "warm OmniLight3D lights up (energy %.2f)" % (light.light_energy if light else -1.0))
	check(particles != null and particles.emitting and particles.amount_ratio > 0.5, "GPUParticles3D motes emit once the lantern catches")
	var warm := Color(float(e.mist_warm_color[0]), float(e.mist_warm_color[1]), float(e.mist_warm_color[2]))
	check(_color_dist(env.fog_light_color, warm) < 0.08 and not env.fog_light_color.is_equal_approx(fog0), "mist light warms toward the configured colour")
	check(env.fog_light_energy > 1.0, "mist light energy rises while warming (%.2f)" % env.fog_light_energy)
	var lines: Array = e.get("lines", [])
	check(cin._narration.text == str(lines[0]) and cin._narration.modulate.a > 0.4, "first epilogue line is showing early in the ending")
	var all_lines := true
	for i in lines.size():
		cin.seek(float(e.lines_start) + float(i) * float(e.line_time) + float(e.line_fade) + 0.1)
		await frames(1)
		if cin._narration.text != str(lines[i]) or cin._narration.modulate.a <= 0.4:
			all_lines = false
	check(all_lines, "all %d epilogue lines appear in order" % lines.size())
	cin.seek(float(e.camera_start) + 0.2)
	await frames(1)
	var cam_y_a := cin._cam.global_position.y
	cin.seek(float(e.camera_start) + float(e.rise_time) * 0.5)
	await frames(1)
	var cam_y_b := cin._cam.global_position.y
	cin.seek(float(e.camera_start) + float(e.rise_time) + 0.2)
	await frames(1)
	var cam_y_c := cin._cam.global_position.y
	check(cam_y_c > cam_y_a + 5.0 and cam_y_b > cam_y_a, "ending camera rises (%.1f -> %.1f -> %.1f)" % [cam_y_a, cam_y_b, cam_y_c])
	check(cam_y0 <= cam_y_a + 0.5, "camera starts low before rising")
	var end_t := float(e.end_start) + float(e.end_fade) + 0.2
	cin.seek(end_t)
	await frames(2)
	check(cin._end_title.text == "THE END" and cin._end_title.modulate.a > 0.8, "THE END card is fully visible after its fade in")
	check(cin._end_subtitle.text == str(e.get("end_subtitle", "")) and cin._continue_hint.modulate.a > 0.0, "ending card carries subtitle and continue hint")
	await _send_key(KEY_SPACE)
	await frames(3)
	check(not cin.is_active() and cin.phase == "idle", "Space on the end card hands control back (continue playing)")
	check(ending_events == 1, "ending_finished emits once")
	check(not cin.is_overlay_visible(), "overlay hides when the ending closes")
	check(_layers_match(ending_layers_before), "all CanvasLayers are restored to their previous visibility after the ending")
	check(hud_layer_end != null and hud_layer_end.visible, "HUD is visible again after the ending")
	check(player.process_mode != Node.PROCESS_MODE_DISABLED or player.get("input_locked") != true, "player controls return after the ending")
	check(root.get_viewport().get_camera_3d() == orig_camera, "gameplay camera is current again after the ending")
	check(light != null and light.light_energy >= target_energy * 0.9 and particles != null and particles.emitting, "ninth lantern stays lit after the ending")
	check(_color_dist(env.fog_light_color, warm) < 0.02, "warm mist light stays after the ending")
	check(cin.ending_played and not cin.is_active(), "ending is marked played and does not replay")

	# With the ending done, closing the dialogue again must not start a second ending.
	ui.open(elder, elder_data)
	await frames(3)
	await _close_dialogue()
	await frames(3)
	check(not cin.is_active(), "ending never plays twice")
