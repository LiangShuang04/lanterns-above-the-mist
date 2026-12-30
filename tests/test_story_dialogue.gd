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

func _npc_tests(main: Node3D, fixture_npc: Npc) -> void:
	check(Npc.MODEL == "res://assets/models/cultivator.glb", "Npc uses res://assets/models/cultivator.glb (got %s)" % Npc.MODEL)
	var arm_l := fixture_npc.find_child("arm_l", true, false) as Node3D
	var fore_l := fixture_npc.find_child("fore_l", true, false) as Node3D
	var head := fixture_npc.find_child("head", true, false) as Node3D
	check(arm_l != null and fore_l != null and head != null, "NPC visual is the cultivator model (arm/forearm/head parts present)")
	check(arm_l != null and arm_l.rotation.length() > 0.02, "NPC idle pose: upper arm is posed, not the straight rest pose (%s)" % (str(arm_l.rotation) if arm_l != null else "missing"))
	check(fore_l != null and fore_l.rotation.x > 0.2, "NPC idle pose: elbow is bent forward (%s)" % (str(fore_l.rotation) if fore_l != null else "missing"))
	var head_yaw := head.rotation.y if head != null else 0.0
	await frames(15)
	check(head != null and absf(head.rotation.y - head_yaw) > 0.0005, "NPC idle pose animates (head drifts %.4f rad over 15 frames)" % (absf(head.rotation.y - head_yaw) if head != null else 0.0))

	var ids := ["elder_mu", "herbalist_lin", "rival_shu", "trader_an"]
	var npcs := {}
	for n in get_nodes_in_group("npc"):
		if str(n.get("npc_id")) in ids:
			npcs[str(n.get("npc_id"))] = n
	check(npcs.size() == 4, "4 story dialogue NPCs are in the world (%d)" % npcs.size())
	var robes := {}
	var signatures := {}
	for id in ids:
		var n := npcs.get(id) as Npc
		if n == null:
			continue
		var look: Dictionary = n.data.get("look", {})
		var robe_ok: bool = look.get("robe") is Array and (look.robe as Array).size() >= 3
		check(robe_ok, "%s: look carries a robe colour" % id)
		var rc: Color = n.robe_color
		var coat_ok := false
		var torso := n.find_child("torso", true, false) as MeshInstance3D
		if torso != null and torso.mesh != null:
			for si in torso.mesh.get_surface_count():
				var src := torso.mesh.surface_get_material(si)
				if src is BaseMaterial3D and (src as BaseMaterial3D).resource_name == "coat":
					var ov := torso.get_surface_override_material(si) as BaseMaterial3D
					if ov != null and ov.albedo_color.is_equal_approx(Color(rc.r, rc.g, rc.b, ov.albedo_color.a)):
						coat_ok = true
		check(coat_ok, "%s: robe colour is applied to the cultivator's coat material" % id)
		var hat_kind := str(look.get("hat", "none"))
		var hair_kind := str(look.get("hair", "none"))
		var prop_kind := str(look.get("prop", "none"))
		var acc_ok: bool = (hat_kind == "none" or n.find_child("Hat", true, false) != null) and (hair_kind == "none" or n.find_child("HairAccessory", true, false) != null) and (prop_kind == "none" or n.find_child("Prop", true, false) != null)
		check(acc_ok, "%s: look accessories exist (hat=%s hair=%s prop=%s)" % [id, hat_kind, hair_kind, prop_kind])
		robes[id] = rc
		signatures[id] = "%s|%s|%s" % [hat_kind, hair_kind, prop_kind]
	var robe_list: Array = robes.values()
	var distinct_robes := true
	for i in robe_list.size():
		for j in range(i + 1, robe_list.size()):
			if (robe_list[i] as Color).is_equal_approx(robe_list[j] as Color):
				distinct_robes = false
	check(robe_list.size() == 4 and distinct_robes, "all 4 NPC robes have distinct colours")
	var sig_list: Array = signatures.values()
	check(sig_list.size() == 4 and sig_list.size() == _unique_count(sig_list), "all 4 NPCs have distinct hat/hair/prop combinations (%s)" % str(sig_list))

	# elder_mu's hood must leave the face visible (no hat mesh in front of the face plane)
	var mu_npc := npcs.get("elder_mu") as Npc
	var face_covered := false
	if mu_npc != null:
		var face_pt := mu_npc.global_transform * Vector3(0, 1.64, -0.09)
		for mi in mu_npc.find_children("*", "MeshInstance3D", true, false):
			var mesh_i := mi as MeshInstance3D
			if mesh_i == null or mesh_i.mesh == null:
				continue
			var anc := mesh_i.get_parent()
			var in_hat := false
			while anc != null and anc != mu_npc:
				if str(anc.name) == "Hat":
					in_hat = true
					break
				anc = anc.get_parent()
			if not in_hat:
				continue
			var box: AABB = mesh_i.global_transform * mesh_i.get_aabb()
			if box.has_point(face_pt):
				face_covered = true
	check(not face_covered, "elder_mu: hood is open, no hat mesh covers the face")

	# every NPC stands on clear ground: nothing within 1 m and a clear line 3 m in front
	await frames(2)
	for id in ids:
		var n := npcs.get(id) as Npc
		if n == null:
			continue
		var clr := _physics_clear(main, n)
		check(bool(clr.get("ok", false)), "%s: clear ground, nothing within 1 m and a clear line 3 m in front (%s)" % [id, str(clr.get("why", "clear"))])

	var st := Game.state()
	if st == null or not st.has_method("reset_progress") or not ("quests" in st):
		check(false, "backend GameState with quests is present for the NPC marker tests")
		return
	st.call("reset_progress")
	await frames(2)
	for id in ids:
		var n := npcs.get(id) as Npc
		if n == null:
			continue
		check(n.marker != null and n.marker.visible and n.marker.text == "!", "%s: shows the '!' quest marker while it has a quest to offer (got '%s')" % [id, n.marker_text()])
	var mu := npcs.get("elder_mu") as Npc
	var lin := npcs.get("herbalist_lin") as Npc
	var qs: Variant = st.get("quests")
	qs.start("q_main_cold_wick")
	await frames(2)
	check(mu != null and mu.marker.visible and mu.marker.text == "?", "elder_mu: '?' while q_main_cold_wick's talk step waits (got '%s')" % (mu.marker_text() if mu != null else "no npc"))
	check(lin != null and lin.marker.visible and lin.marker.text == "!", "herbalist_lin: keeps '!' while it still has another quest to offer (got '%s')" % (lin.marker_text() if lin != null else "no npc"))
	st.call("read_note", "talk_elder_mu_cold_wick")
	await frames(2)
	check(mu != null and mu.marker_text() == "", "elder_mu: marker clears when the talk step is flagged (got '%s')" % (mu.marker_text() if mu != null else "no npc"))
	qs.start("q_main_oil_round")
	await frames(2)
	check(lin != null and lin.marker.visible and lin.marker.text == "?", "herbalist_lin: '?' on q_main_oil_round's talk step (got '%s')" % (lin.marker_text() if lin != null else "no npc"))
	st.call("read_note", "talk_herbalist_lin_oil_round")
	await frames(2)
	check(lin != null and lin.marker.visible and lin.marker.text == "!", "herbalist_lin: '!' again once the talk step is done and the Gloomcap offer remains (got '%s')" % (lin.marker_text() if lin != null else "no npc"))
	qs.start("q_side_lin_gloomcaps")
	await frames(2)
	check(lin != null and lin.marker.visible and lin.marker.text == "?", "herbalist_lin: '?' on the side quest's talk step (got '%s')" % (lin.marker_text() if lin != null else "no npc"))
	st.call("read_note", "talk_herbalist_lin_gloomcaps")
	await frames(2)
	check(lin != null and lin.marker_text() != "?", "herbalist_lin: '?' clears once the side talk step is flagged (got '%s')" % (lin.marker_text() if lin != null else "no npc"))

	var md := main.get_node_or_null("MapData")
	check(md != null, "MapData is in the world for the NPC map markers")
	if md != null:
		await create_timer(0.35).timeout
		var types: Dictionary = md.get("types") if md.get("types") is Dictionary else {}
		var extra: Array = md.get("extra") if md.get("extra") is Array else []
		var found := 0
		for id in ids:
			var n := npcs.get(id) as Npc
			if n == null:
				continue
			var marks: Array = extra.filter(func(m): return str(m.id) == "npc:" + id)
			var near: bool = marks.size() == 1 and marks[0].pos.distance_to(Vector2(n.global_position.x, n.global_position.z)) < 0.5
			var ok: bool = near and types.has(str(marks[0].type)) and str(marks[0].label).begins_with(n.display_name)
			if ok:
				found += 1
		check(found == 4, "all 4 NPCs are on the minimap/full map through MapData.add_marker (%d/4)" % found)

	st.call("reset_progress")
	await create_timer(0.3).timeout
	check(mu != null and mu.marker.visible and mu.marker.text == "!", "elder_mu: '!' returns after reset_progress (poll update, got '%s')" % (mu.marker_text() if mu != null else "no npc"))

## Independent real-physics check of an NPC's spot: sphere of radius 1 m around the body
## (own collider excluded, terrain ignored as ground) and three rays 3 m ahead (-Z facing).
func _physics_clear(main: Node3D, npc: Npc) -> Dictionary:
	var space := main.get_world_3d().direct_space_state
	if space == null:
		return {"ok": false, "why": "no physics space"}
	var sphere := SphereShape3D.new()
	sphere.radius = 1.0
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = sphere
	q.transform = Transform3D(Basis.IDENTITY, npc.global_position + Vector3.UP * 1.0)
	q.collision_mask = 0xFFFFFFFF
	q.collide_with_bodies = true
	q.collide_with_areas = false
	var body := npc.get_node_or_null("Body") as CollisionObject3D
	if body != null:
		q.exclude = [body.get_rid()]
	for hit in space.intersect_shape(q, 64):
		var col: Variant = hit.get("collider")
		if col is Terrain3D:
			continue
		return {"ok": false, "why": "collider %s within 1 m" % str(col)}
	var front := -npc.global_transform.basis.z
	front.y = 0.0
	if front.length() < 0.01:
		front = Vector3(0, 0, -1)
	front = front.normalized()
	for h in [0.9, 1.3, 1.7]:
		var from: Vector3 = npc.global_position + Vector3.UP * float(h)
		var to: Vector3 = from + front * 3.0
		var rq := PhysicsRayQueryParameters3D.create(from, to)
		rq.collision_mask = 0xFFFFFFFF
		rq.collide_with_bodies = true
		rq.collide_with_areas = false
		var ray := space.intersect_ray(rq)
		if not ray.is_empty():
			return {"ok": false, "why": "line 3 m in front blocked by %s at %.2f m" % [str(ray.get("collider")), from.distance_to(ray.get("position"))]}
	return {"ok": true, "why": "clear"}

func _unique_count(arr: Array) -> int:
	var seen := {}
	for v in arr:
		seen[v] = true
	return seen.size()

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
	await _npc_tests(main, npc)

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
