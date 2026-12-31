extends SceneTree
## Story choice tests: the dilemma at the ninth lantern (relight vs let it rest).
##   godot --headless --path . --script res://tests/test_story_choice.gd

const CINEMATICS_PATH := "res://data/cinematics.json"
const LANDMARKS_PATH := "res://data/landmarks.json"
const ELDER_PATH := "res://data/dialogue_elder_mu.json"
const SHU_PATH := "res://data/dialogue_rival_shu.json"
const NINTH_PATH := "res://data/dialogue_ninth_lantern.json"
const NOTES_PATH := "res://data/notes_story.json"
const MAIN_SCENE := "res://scenes/main.tscn"
const REST_FLAG := "lantern_choice_rest"
const RELIGHT_FLAG := "lantern_choice_relight"

var failures := 0
var main: Node3D
var story: Story
var cin: Cinematics
var ui: DialogueUI
var player: CharacterBody3D
var gs: Node
var qs: Quests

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
	create_timer(150.0).timeout.connect(func():
		push_error("story choice test suite timed out")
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

func _color(v: Variant, fallback: Array) -> Color:
	var a: Array = v if v is Array and (v as Array).size() >= 3 else fallback
	return Color(float(a[0]), float(a[1]), float(a[2]))

func _color_dist(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))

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

func _run() -> void:
	_data_tests()
	gs = Game.state()
	if gs != null and gs.has_method("reset_progress"):
		gs.call("reset_progress")
	Game.inventory().clear()
	Game.vitals().reset()
	main = load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(90)
	story = main.get_node_or_null("Story") as Story
	ui = get_first_node_in_group("dialogue_ui") as DialogueUI
	cin = main.get_node_or_null("Story/Cinematics") as Cinematics
	player = main.get_node_or_null("Player") as CharacterBody3D
	qs = gs.get("quests") if gs != null else null
	check(story != null and ui != null and cin != null and qs != null, "world: Story, DialogueUI, Cinematics and quest log exist")
	if story != null and ui != null and cin != null and qs != null:
		await _flow_tests()
		await _ending_tests()
		await _reaction_tests()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _data_tests() -> void:
	var data: Variant = _parse(CINEMATICS_PATH)
	var ending: Dictionary = data.get("ending", {}) if data is Dictionary and data.get("ending") is Dictionary else {}
	var rest: Dictionary = data.get("ending_rest", {}) if data is Dictionary and data.get("ending_rest") is Dictionary else {}
	check(not ending.is_empty() and not rest.is_empty(), "cinematics.json has ending and ending_rest blocks")
	var lines: Variant = rest.get("lines", [])
	var lines_ok: bool = lines is Array and (lines as Array).size() >= 3 and (lines as Array).size() <= 6
	if lines is Array:
		for line in lines:
			if not (line is String) or str(line).strip_edges() == "":
				lines_ok = false
	check(lines_ok, "ending_rest has 3-6 epilogue lines of its own (%d)" % ((lines as Array).size() if lines is Array else 0))
	var rest_joined := " ".join(PackedStringArray((lines as Array).map(func(x): return str(x)))) if lines is Array else ""
	var end_joined := " ".join(PackedStringArray((ending.get("lines", []) as Array).map(func(x): return str(x)))) if ending.get("lines") is Array else ""
	check(rest_joined != "" and rest_joined != end_joined, "ending_rest epilogue differs from the relight epilogue")
	check(str(rest.get("end_title", "")) == "THE END" and str(rest.get("end_subtitle", "")) != str(ending.get("end_subtitle", "")), "ending_rest has THE END and its own subtitle")
	var sites: Array = []
	var l: Variant = _parse(LANDMARKS_PATH)
	if l is Dictionary and l.get("sites") is Array:
		for s in l.sites:
			if s is Dictionary and s.get("name") is String:
				sites.append(str(s.name))
	check(str(rest.get("site", "")) in sites and str(rest.get("site", "")) == str(ending.get("site", "")), "ending_rest happens at the same ninth-lantern site (%s)" % str(rest.get("site", "")))
	check(_is_color(rest.get("sea_light_color")) and _is_num(rest.get("sea_light_energy")) and float(rest.sea_light_energy) > 0.0 and _is_num(rest.get("sea_light_range")) and float(rest.sea_light_range) > 0.0, "ending_rest has a cool sea light colour/energy/range")
	check(_is_num(rest.get("lantern_energy")) and float(rest.lantern_energy) <= 0.0, "ending_rest keeps the ninth lantern dark (lantern_energy %.2f)" % float(rest.get("lantern_energy", 1.0)))
	check(_is_color(rest.get("mist_color")) and _is_color(rest.get("ambient_color")) and _is_num(rest.get("mist_energy")) and _is_num(rest.get("ambient_energy")), "ending_rest mist and ambient colours/energies are valid")
	var cold := _color(rest.get("mist_color"), [1, 1, 1])
	var warm := _color(ending.get("mist_warm_color"), [0, 0, 0])
	check(cold.b > cold.r and _color_dist(cold, warm) > 0.2, "ending_rest mist is cool and differs from the warm relight mist")
	var cam: Variant = rest.get("camera", {})
	check(cam is Dictionary and _is_vec3(cam.get("start")) and _is_vec3(cam.get("look_start")) and _is_vec3(cam.get("end")) and _is_vec3(cam.get("look_end")), "ending_rest camera keys are valid")
	for k in ["fade_in", "light_start", "light_time", "camera_start", "rise_time", "lines_start", "line_time", "line_fade", "end_start", "end_fade", "total", "outro_fade"]:
		check(_is_num(rest.get(k)) and float(rest[k]) > 0.0, "ending_rest.%s is a positive number" % k)

	var ninth: Dictionary = Dialogue.load_file(NINTH_PATH)
	check(not ninth.is_empty(), "dialogue_ninth_lantern.json loads and validates (%s)" % "; ".join(Dialogue.validate(ninth)))
	var choose: Dictionary = ninth.get("nodes", {}).get("choose", {}) if ninth.get("nodes") is Dictionary else {}
	var cs: Variant = choose.get("choices", [])
	var flags: Array = []
	if cs is Array:
		for c in cs:
			if c is Dictionary:
				for eff in c.get("do", []):
					if eff is Dictionary and eff.has("flag"):
						flags.append(str(eff.flag))
	check((cs as Array).size() == 2 if cs is Array else false, "the ninth lantern offers exactly two choices")
	check(REST_FLAG in flags and RELIGHT_FLAG in flags, "both choices set their own persisted flag (%s)" % str(flags))
	var rest_text := str(cs[1].get("text", "")).to_lower() if cs is Array and (cs as Array).size() > 1 else ""
	check("rest" in rest_text, "second choice is letting the lantern rest (%s)" % rest_text)

	var notes: Variant = _parse(NOTES_PATH)
	var note_by_id := {}
	if notes is Array:
		for n in notes:
			if n is Dictionary and n.get("id") is String:
				note_by_id[str(n.id)] = n
	var n_relight: Dictionary = note_by_id.get("note_keepers_case", {}) if note_by_id.get("note_keepers_case") is Dictionary else {}
	var n_rest: Dictionary = note_by_id.get("note_sea_case", {}) if note_by_id.get("note_sea_case") is Dictionary else {}
	check(not n_relight.is_empty() and not n_rest.is_empty(), "two new pre-boss notes argue the two sides (note_keepers_case, note_sea_case)")
	check(str(n_relight.get("text", "")).to_lower().find("quiet tide") != -1 and str(n_relight.get("text", "")).to_lower().find("valley") != -1, "the relight note makes the Hall/valleys case fairly")
	check(str(n_rest.get("text", "")).to_lower().find("heart") != -1 and str(n_rest.get("text", "")).to_lower().find("own light") != -1, "the rest note makes the Quiet Tide case fairly")

	var elder: Dictionary = Dialogue.load_file(ELDER_PATH)
	check(not elder.is_empty(), "dialogue_elder_mu.json loads and validates")
	var elder_rest_gate := false
	for entry in elder.get("start", []):
		if entry is Dictionary and str(entry.get("node", "")) == "ending_rest":
			var cond: Variant = entry.get("if", {})
			if cond is Dictionary and cond.get("quest_done") == "q_main_unstruck_bell" and cond.get("flag") == REST_FLAG:
				elder_rest_gate = true
	check(elder_rest_gate and elder.get("nodes", {}).has("ending_rest"), "Elder Mu has a separate ending_rest reaction gated on the rest flag")
	var bell_cost := false
	for c in elder.get("nodes", {}).get("offer_bell", {}).get("choices", []):
		if c is Dictionary and str(c.get("next", "")) == "bell_cost":
			bell_cost = true
	check(bell_cost and elder.get("nodes", {}).has("bell_cost"), "Elder Mu can be asked before the boss what relighting costs the sea (bell_cost)")

	var shu: Dictionary = Dialogue.load_file(SHU_PATH)
	check(not shu.is_empty(), "dialogue_rival_shu.json loads and validates")
	var shu_nodes: Dictionary = shu.get("nodes", {}) if shu.get("nodes") is Dictionary else {}
	check(shu_nodes.has("ending_rest") and shu_nodes.has("ending_relight") and shu_nodes.has("quiet_view"), "Shu has pre-boss and post-ending reactions for both choices")
	var shu_rest_gate := false
	var shu_relight_gate := false
	for entry in shu.get("start", []):
		if entry is Dictionary:
			var cond: Variant = entry.get("if", {})
			if cond is Dictionary and cond.get("quest_done") == "q_main_unstruck_bell":
				if str(entry.get("node", "")) == "ending_rest" and cond.get("flag") == REST_FLAG:
					shu_rest_gate = true
				if str(entry.get("node", "")) == "ending_relight" and not cond.has("flag"):
					shu_relight_gate = true
	check(shu_rest_gate and shu_relight_gate, "Shu's post-ending lines switch on the lantern choice")

func _flow_tests() -> void:
	check(not (story.get("_lantern_data") as Dictionary).is_empty(), "Story loaded data/dialogue_ninth_lantern.json")
	check(not bool(story.call("_can_decide")), "no lantern choice is offered before the Unstruck Bell falls")
	qs.active["q_main_unstruck_bell"] = {"step": 3, "progress": 0}
	check(bool(story.call("_can_decide")), "the choice is offered once the quest is on the ninth-lantern inscription step")
	gs.call("read_note", "note_ninth_lantern")
	check("q_main_unstruck_bell" in qs.done and bool(story.call("_can_decide")), "reading the inscription completes the quest and keeps the choice open")
	# Note reader closes -> the lantern choice opens, as in the real note interaction.
	story.set("_pending_lantern_choice", true)
	ui.show_note("Inscription at the Ninth Lantern", "...")
	ui.close()
	await frames(2)
	check(ui.is_open() and ui.runner != null and str(ui.runner.get("_current")) == "choose", "closing the inscription opens the ninth-lantern choice dialogue (node=%s)" % (str(ui.runner.get("_current")) if ui.runner != null else "<none>"))
	check(ui.runner != null and ui.runner.choices().size() == 2, "the choice dialogue shows relight and rest")
	ui.call("_pick", 1)
	await frames(1)
	check(str(ui.runner.get("_current")) == "rest" and REST_FLAG in qs.read_notes and not (RELIGHT_FLAG in qs.read_notes), "picking rest stores lantern_choice_rest in the quest flags")
	await _close_dialogue()
	check(not ui.is_open(), "the choice dialogue closes after the final line")
	check(not bool(story.call("_can_decide")), "the choice is not offered again once made")
	var snap: Dictionary = gs.call("snapshot")
	var saved: Dictionary = snap.get("quests", {}) if snap.get("quests") is Dictionary else {}
	check(REST_FLAG in saved.get("read_notes", []), "the choice is part of the save snapshot (quests.read_notes)")
	check(str(gs.call("check_save", snap)) == "", "the save snapshot with the choice passes check_save")
	var restored := Quests.new(null)
	restored.from_save(saved)
	check(REST_FLAG in restored.read_notes, "loading the quests block restores the choice flag")
	check(Quests.check_save(saved) == "", "the quests block with the choice flag passes check_save")

func _ending_tests() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CINEMATICS_PATH)) as Dictionary
	var e: Dictionary = data.get("ending_rest", {}) as Dictionary
	var env: Environment = (main.get_node("WorldEnvironment") as WorldEnvironment).environment
	var before_cam := root.get_viewport().get_camera_3d()
	check(not cin.is_active() and cin.lantern_choice() == "rest", "cinematics reads the saved rest choice")
	check(cin.play_ending(), "the rest ending starts (auto selection from the saved flag)")
	await frames(2)
	check(cin.is_active() and cin.phase == "ending" and cin.is_rest_ending(), "cinematics is playing the rest ending")
	var lantern := cin.get_node_or_null("NinthLantern") as Node3D
	var light := cin.get_lantern_light()
	var particles := cin.get_lantern_particles()
	var sea := cin.get_sea_light()
	var sea_motes := cin.get_sea_particles()
	check(lantern != null and light is OmniLight3D and particles is GPUParticles3D, "the ninth lantern is built for the rest ending")
	check(sea is OmniLight3D and sea_motes is GPUParticles3D and sea.global_position.y < lantern.global_position.y + 4.0, "a cool SeaGlow light and motes sit low in the mist for the rest ending")
	check(sea != null and sea.light_color.b > sea.light_color.r, "SeaGlow is a cool blue light")
	var light_t := float(e.get("light_start", 0.8)) + float(e.get("light_time", 2.6)) + 0.1
	cin.seek(light_t)
	await frames(2)
	var sea_energy := float(e.get("sea_light_energy", 3.4))
	check(light != null and absf(light.light_energy) <= 0.001, "the ninth lantern stays dark during the rest ending (energy %.3f)" % (light.light_energy if light else -1.0))
	check(particles != null and not particles.emitting, "the lantern's warm motes do not emit in the rest ending")
	check(sea != null and sea.light_energy > sea_energy * 0.5, "the sea's own cool light rises (energy %.2f)" % (sea.light_energy if sea else -1.0))
	check(sea_motes != null and sea_motes.emitting and sea_motes.amount_ratio > 0.5, "cool sea motes drift up from the mist")
	var cool := _color(e.get("mist_color"), [0.46, 0.68, 0.84])
	check(_color_dist(env.fog_light_color, cool) < 0.08, "the mist cools toward the configured colour")
	var lines: Array = e.get("lines", [])
	check(cin._narration.text == str(lines[0]) and cin._narration.modulate.a > 0.4, "the rest epilogue's first line is showing")
	var all_lines := true
	for i in lines.size():
		cin.seek(float(e.get("lines_start", 3.0)) + float(i) * float(e.get("line_time", 4.2)) + float(e.get("line_fade", 0.5)) + 0.1)
		await frames(1)
		if cin._narration.text != str(lines[i]) or cin._narration.modulate.a <= 0.4:
			all_lines = false
	check(all_lines, "all %d rest epilogue lines appear in order" % lines.size())
	cin.seek(float(e.get("camera_start", 0.6)) + 0.2)
	await frames(1)
	var cam_y_a := cin._cam.global_position.y
	cin.seek(float(e.get("camera_start", 0.6)) + float(e.get("rise_time", 14.0)) + 0.2)
	await frames(1)
	var cam_y_b := cin._cam.global_position.y
	check(cam_y_b > cam_y_a + 5.0, "the rest ending camera rises (%.1f -> %.1f)" % [cam_y_a, cam_y_b])
	cin.seek(float(e.get("end_start", 20.6)) + float(e.get("end_fade", 0.9)) + 0.2)
	await frames(2)
	check(cin._end_title.text == "THE END" and cin._end_subtitle.text == str(e.get("end_subtitle", "")), "the rest ending's own subtitle shows on THE END card")
	cin.skip()
	await frames(3)
	check(not cin.is_active() and cin.ending_played and not cin.is_overlay_visible(), "the rest ending finishes and hides its overlay")
	check(light != null and absf(light.light_energy) <= 0.001 and particles != null and not particles.emitting, "after the rest ending the ninth lantern remains dark")
	check(sea != null and sea.light_energy >= sea_energy * 0.9 and sea_motes != null and sea_motes.emitting, "after the rest ending the sea's cool light stays")
	check(_color_dist(env.fog_light_color, cool) < 0.02, "cool mist stays after the rest ending")
	check(root.get_viewport().get_camera_3d() == before_cam, "gameplay camera is restored after the rest ending")
	check(player.process_mode != Node.PROCESS_MODE_DISABLED or player.get("input_locked") != true, "player controls return after the rest ending")

func _reaction_tests() -> void:
	var elder: Dictionary = Dialogue.load_file(ELDER_PATH)
	var shu: Dictionary = Dialogue.load_file(SHU_PATH)
	ui.open(null, elder)
	await frames(2)
	check(ui.is_open() and str(ui.runner.get("_current")) == "ending_rest", "Elder Mu's ending dialogue reacts to the rest choice (ending_rest)")
	await _close_dialogue()
	await frames(2)
	check(not cin.is_active(), "the ending does not replay in a scripted run")
	# With the side spar done, Shu's opening line also reflects the rest choice.
	if not ("q_side_rival_spar" in qs.done):
		qs.done.append("q_side_rival_spar")
	ui.open(null, shu)
	await frames(2)
	check(ui.is_open() and str(ui.runner.get("_current")) == "ending_rest", "Shu's post-ending dialogue reacts to the rest choice (ending_rest)")
	await _close_dialogue()
	await frames(2)
	# The relight path still switches both NPCs to their relight reactions.
	qs.read_notes.erase(REST_FLAG)
	if not (RELIGHT_FLAG in qs.read_notes):
		qs.read_notes.append(RELIGHT_FLAG)
	ui.open(null, elder)
	await frames(2)
	check(ui.is_open() and str(ui.runner.get("_current")) == "ending", "Elder Mu's ending dialogue reacts to the relight choice (ending)")
	await _close_dialogue()
	await frames(2)
	ui.open(null, shu)
	await frames(2)
	check(ui.is_open() and str(ui.runner.get("_current")) == "ending_relight", "Shu's post-ending dialogue reacts to the relight choice (ending_relight)")
	await _close_dialogue()
	await frames(2)
