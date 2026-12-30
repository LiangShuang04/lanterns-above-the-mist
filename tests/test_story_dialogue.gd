extends SceneTree
## Story dialogue tests: godot --headless --path . --script res://tests/test_story_dialogue.gd

var failures := 0
var flags_seen: Array[String] = []
var ended_seen := 0
var closed_seen := 0

const FAKE_STATE := """
extends Node
signal quest_started(id: String)
signal quest_updated(id: String, step: int, progress: int)
signal quest_done(id: String)

class Q extends RefCounted:
	var active := {}
	var done := []
	var read_notes := []
	var start_calls := 0
	func start(id: String) -> bool:
		start_calls += 1
		if active.has(id) or id in done:
			return false
		active[id] = {"step": 0, "progress": 0}
		return true
	func read_note(note_id: String) -> void:
		if not note_id in read_notes:
			read_notes.append(note_id)

var quests := Q.new()
var caps := 0
func read_note(note_id: String) -> void:
	quests.read_note(note_id)
"""

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func _node(src: String, node_name: String) -> Node:
	var sc := GDScript.new()
	sc.source_code = src
	sc.reload()
	var n := Node.new()
	n.set_script(sc)
	n.name = node_name
	var real := root.get_node_or_null(NodePath(node_name))
	if real:
		root.remove_child(real)
		real.queue_free()
	root.add_child(n)
	return n

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("Story dialogue test suite timed out")
		quit(1)
	)

func _choice_index(cs: Array, prefix: String) -> int:
	for i in cs.size():
		if str(cs[i].get("text", "")).begins_with(prefix):
			return i
	return -1

func _run() -> void:
	_validate_tests()
	_logic_tests()
	_restore_real_state()
	await _world_tests()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _validate_tests() -> void:
	var d := Dialogue.load_file("res://data/dialogue_test.json")
	check(not d.is_empty(), "dialogue_test.json loads and validates")
	check(d.is_empty() or Dialogue.validate(d).is_empty(), "validate passes on data/dialogue_test.json")
	check(Dialogue.load_file("res://data/dialogue_missing.json").is_empty(), "load_file returns {} for a missing file")

	var bad_next := d.duplicate(true)
	bad_next.nodes.greet.choices[0].next = "nowhere"
	var e1 := Dialogue.validate(bad_next)
	check(not e1.is_empty() and str(e1).contains("nowhere"), "validate catches bad next (%s)" % str(e1))

	var bad_effect := d.duplicate(true)
	bad_effect.nodes.greet.choices[1].do.append({"teleport": "x"})
	var e2 := Dialogue.validate(bad_effect)
	check(not e2.is_empty() and str(e2).contains("teleport"), "validate catches unknown effect key (%s)" % str(e2))

	var bad_cond := d.duplicate(true)
	bad_cond.nodes.greet.choices[0]["if"]["mood"] = "happy"
	var e3 := Dialogue.validate(bad_cond)
	check(not e3.is_empty() and str(e3).contains("mood"), "validate catches unknown cond key (%s)" % str(e3))

	var bad_text := d.duplicate(true)
	bad_text.nodes.greet.lines[0].text = "   "
	var e4 := Dialogue.validate(bad_text)
	check(not e4.is_empty() and str(e4).contains("empty text"), "validate catches empty text (%s)" % str(e4))

	var no_nodes := d.duplicate(true)
	no_nodes.erase("nodes")
	check(not Dialogue.validate(no_nodes).is_empty(), "validate catches missing nodes")

func _logic_tests() -> void:
	var d := Dialogue.load_file("res://data/dialogue_test.json")
	var fake := _node(FAKE_STATE, "GameState")
	var inv = root.get_node("Inventory")
	inv.clear()
	inv.remove("twisted_scrap_metal", 99)
	inv.remove("canned_mystery_meat", 99)

	flags_seen.clear()
	ended_seen = 0
	var runner := Dialogue.new()
	runner.flag_set.connect(func(f: String): flags_seen.append(f))
	runner.ended.connect(func(): ended_seen += 1)

	var node := runner.start(d)
	check(node.get("id", "") == "greet", "start enters default node greet")
	check((node.get("lines", []) as Array).size() == 2, "entered node carries its lines")
	check(fake.quests.active.has("q_test_fixture") and int(fake.quests.start_calls) == 1, "node do effect start_quest calls quests.start")

	var cs := runner.choices()
	check(cs.size() == 3, "choices hide has_item and flag ones initially (got %d)" % cs.size())
	check(_choice_index(cs, "Ask about the rails") >= 0, "quest_not_started condition passes for unseen quest")
	check(_choice_index(cs, "Ask about the toll") >= 0, "quest_active condition passes for started quest")
	check(_choice_index(cs, "Offer scrap") < 0, "has_item condition hides choice without the item")
	check(_choice_index(cs, "Ask for caps") < 0, "flag condition hides choice before flag is set")

	var added: int = inv.add("twisted_scrap_metal", 1)
	cs = runner.choices()
	check(added == 1 and _choice_index(cs, "Offer scrap") >= 0, "has_item condition shows choice once item is in inventory")
	var meat_before: int = inv.count_of("canned_mystery_meat")
	var trade_i := _choice_index(cs, "Offer scrap")
	var next_node := runner.choose(trade_i)
	check(next_node.get("id", "") == "trade", "choose enters the next node")
	check(inv.count_of("twisted_scrap_metal") == 0 and inv.count_of("canned_mystery_meat") == meat_before + 1, "take/give effects change the inventory")
	check(fake.quests.read_notes.is_empty(), "no flag set yet")

	var runner2 := Dialogue.new()
	runner2.flag_set.connect(func(f: String): flags_seen.append(f))
	runner2.ended.connect(func(): ended_seen += 1)
	runner2.start(d)
	cs = runner2.choices()
	var toll_i := _choice_index(cs, "Ask about the toll")
	check(toll_i >= 0, "toll choice available while quest active")
	var toll_node := runner2.choose(toll_i)
	check(toll_node.get("id", "") == "toll", "choose returns toll node")
	check("talk_test_npc" in fake.quests.read_notes, "flag effect calls GameState.read_note")
	check("talk_test_npc" in flags_seen, "flag effect emits flag_set")

	var runner3 := Dialogue.new()
	runner3.ended.connect(func(): ended_seen += 1)
	var node3 := runner3.start(d)
	check(node3.get("id", "") == "after_flag", "start picks the first matching conditional node (flag)")
	check(runner3.choices().size() == 1, "after_flag has one choice")

	var d2 := d.duplicate(true)
	d2.start = [{"node": "greet"}]
	var runner4 := Dialogue.new()
	runner4.ended.connect(func(): ended_seen += 1)
	runner4.start(d2)
	fake.quests.done.append("q_test_done")
	cs = runner4.choices()
	check(_choice_index(cs, "Ask about the rails") < 0, "quest_not_started hides choice once quest is done")
	check(_choice_index(cs, "Ask for caps") >= 0, "flag condition shows choice after flag is set")
	var caps_i := _choice_index(cs, "Ask for caps")
	var caps_node := runner4.choose(caps_i)
	check(caps_node.get("id", "") == "caps" and int(fake.caps) == 5, "caps effect adds to state.caps (caps=%d)" % int(fake.caps))

	var before_end := ended_seen
	var goodbye_i := _choice_index(runner4.choices(), "Goodbye")
	# runner4 is on caps now; go back to greet via d2 to test ending
	var runner5 := Dialogue.new()
	runner5.ended.connect(func(): ended_seen += 1)
	runner5.start(d2)
	var g_i := _choice_index(runner5.choices(), "Goodbye")
	var ended_node := runner5.choose(g_i)
	check(ended_node.is_empty() and ended_seen == 1, "choose with next null ends and emits ended")
	check(runner5.choose(99).is_empty(), "out of range choose returns {}")

	check(runner4.check({"step": ["q_test_fixture", 0]}), "step condition checks active step")
	check(not runner4.check({"step": ["q_test_fixture", 3]}), "step condition fails on wrong step")
	check(runner4.check({"not_flag": "no_such_flag"}), "not_flag cond true for unset flag")
	check(not runner4.check({"not_flag": "talk_test_npc"}), "not_flag cond false for set flag")
	check(not runner4.check({"quest_active": "q_nope"}), "quest_active cond false for inactive quest")
	check(runner4.check({"quest_done": "q_test_done"}), "quest_done cond true for done quest")
	fake.quests.active.clear()
	check(not runner4.check({"quest_active": "q_test_fixture"}), "quest_active cond reacts to state")
	check(not runner4.check({"bogus": 1}), "unknown cond key makes check false")

func _restore_real_state() -> void:
	var fake := root.get_node_or_null("GameState")
	if fake:
		root.remove_child(fake)
		fake.queue_free()
	var sc := load("res://scripts/backend/game_state.gd") as Script
	if sc:
		var gs: Node = sc.new()
		gs.name = "GameState"
		root.add_child(gs)

func _world_tests() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(60)
	check(main.has_node("Story"), "main world has a Story node")
	check(main.get_node_or_null("Story") is Story, "Story node is a Story instance")

	var terrain := main.get_node("Terrain") as Terrain3D
	var fixture := Dialogue.load_file("res://data/dialogue_test.json")
	var rects: Array[Rect2] = main.get("ruin_rects")
	var npc := Story.place_npc(main, terrain, rects, fixture)
	await frames(2)
	check(is_instance_valid(npc) and npc.is_in_group("npc"), "placed NPC is in group npc")
	check(get_nodes_in_group("npc").size() >= 1, "scene tree finds an Npc in group npc")
	var labels := npc.find_children("*", "Label3D", true, false)
	check(not labels.is_empty() and (labels[0] as Label3D).text == "Test Keeper", "NPC has a Label3D name tag")
	check(npc.find_children("*", "StaticBody3D", true, false).size() >= 1, "NPC has a StaticBody3D collider")
	var ground := terrain.data.get_height(npc.global_position)
	check(absf(npc.global_position.y - ground) < 0.5, "NPC y is within 0.5 m of terrain height (y=%.3f ground=%.3f)" % [npc.global_position.y, ground])
	check(npc.get_node_or_null("Body") != null, "NPC capsule body exists")

	var ui := get_first_node_in_group("dialogue_ui") as DialogueUI
	check(ui != null, "DialogueUI exists in group dialogue_ui")
	if ui == null:
		main.queue_free()
		await frames(2)
		return
	var player := main.get_node("Player") as CharacterBody3D
	var had_input_locked := "input_locked" in player
	var mode_before := player.process_mode
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var captured_before := Input.mouse_mode
	ui.open(npc, fixture)
	check(ui.is_open(), "DialogueUI.open opens the panel")
	if had_input_locked:
		check(player.get("input_locked") == true, "open sets player.input_locked true")
	else:
		check(player.process_mode == Node.PROCESS_MODE_DISABLED, "open pauses player movement (PROCESS_MODE_DISABLED)")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "open frees the mouse (mode=%d)" % int(Input.mouse_mode))
	ui.close()
	check(not ui.is_open(), "DialogueUI.close closes the panel")
	if had_input_locked:
		check(player.get("input_locked") != true, "close restores player.input_locked")
	else:
		check(player.process_mode == mode_before, "close restores player process_mode")
	var captured_ok := captured_before == Input.MOUSE_MODE_CAPTURED
	check(Input.mouse_mode == captured_before and (not captured_ok or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED), "close restores the mouse mode (before=%d after=%d)" % [int(captured_before), int(Input.mouse_mode)])

	ui.show_note("Fixture Note", "Some readable text.")
	check(ui.is_open(), "show_note opens the note reader")
	ui.close()
	check(not ui.is_open(), "close closes the note reader")
	check(player.process_mode == mode_before if not had_input_locked else true, "player unlocked after note reader")

	closed_seen = 0
	ui.closed.connect(func(): closed_seen += 1)
	ui.open(npc, fixture)
	var panel := ui.get_node_or_null("Root/DialoguePanel") as Control
	check(ui.is_open() and panel != null and panel.visible, "open shows the dialogue panel")
	ui.advance()
	ui.advance()
	ui.advance()
	ui.advance()
	var choices_box: VBoxContainer = null
	if panel != null:
		choices_box = panel.get_child(0).get_child(2) as VBoxContainer
	var count := choices_box.get_child_count() if choices_box != null else -1
	check(count >= 1, "after the lines, choice buttons are shown (%d)" % count)
	if count >= 1:
		ui.call("_pick", count - 1)
	check(not ui.is_open() and closed_seen == 1, "choosing the ending choice closes the dialogue and emits closed")
	check(player.process_mode == mode_before if not had_input_locked else true, "player unlocked after dialogue ended")

	main.queue_free()
	await frames(3)
