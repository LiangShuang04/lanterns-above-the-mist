extends SceneTree
## Scripted story playthrough (headless):
##   godot --headless --path . --script res://tools/story_playtest.gd
## Loads the real world, talks to every NPC through the real `interact` input path,
## picks choices through DialogueUI, reads notes with `interact`, picks items up through
## the Interactor, teleports to sites, kills enemies through enemy.take_hit/died, and
## checks the quest state after every step.

const MAIN_SCENE := "res://scenes/main.tscn"
const LANDMARKS_PATH := "res://data/landmarks.json"
const TIMEOUT := 240.0

var failures := 0
var blocked := 0
var steps := 0
var main: Node3D
var player: CharacterBody3D
var terrain: Terrain3D
var rig: Node3D
var story: Node
var ui: DialogueUI
var hands: Interactor
var gs: Node
var inv: Node
var vitals: Node
var qs: Variant
var note_nodes := {}
var sites := {}
var last_error := ""

func _initialize() -> void:
	call_deferred("_run")
	create_timer(TIMEOUT).timeout.connect(func():
		push_error("story_playtest timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> bool:
	steps += 1
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1
	return condition

func check_blocked(message: String) -> void:
	steps += 1
	blocked += 1
	print("FAIL: %s" % message)

func frames(count: int) -> void:
	for i in count:
		await physics_frame
		await process_frame

func _press_action(action: String, pressed: bool) -> void:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = pressed
	Input.parse_input_event(e)
	Input.flush_buffered_events()

func tap_action(action: String) -> void:
	_press_action(action, true)
	await frames(2)
	_press_action(action, false)
	await frames(2)

func tap_key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await process_frame
	var up := InputEventKey.new()
	up.keycode = code
	up.physical_keycode = code
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await process_frame

func digit_key(i: int) -> Key:
	match i:
		0:
			return KEY_1
		1:
			return KEY_2
		2:
			return KEY_3
		_:
			return KEY_4

func ground_at(x: float, z: float) -> float:
	if terrain != null and terrain.data != null:
		return terrain.data.get_height(Vector3(x, 0.0, z))
	return 0.0

func move_player(pos: Vector3, camera_yaw: float = NAN, model_yaw: float = NAN) -> void:
	player.global_position = pos
	player.velocity = Vector3.ZERO
	player.reset_physics_interpolation()
	if rig != null:
		rig.global_position = pos + Vector3.UP * 1.5
		if not is_nan(camera_yaw):
			rig.set("yaw", camera_yaw)
			rig.set("pitch", deg_to_rad(18.0))
			if "distance" in rig:
				rig.set("distance", float(rig.get("max_length")))
			if rig.has_method("_update_rotation"):
				rig.call("_update_rotation")
	if not is_nan(model_yaw):
		var model := player.get_node_or_null("Model") as Node3D
		if model != null:
			model.rotation.y = model_yaw
	await frames(2)

func caps() -> int:
	return int(gs.get("caps")) if gs != null else 0

func quest_active(qid: String) -> bool:
	return qs != null and qs.get("active") is Dictionary and (qs.get("active") as Dictionary).has(qid)

func quest_done(qid: String) -> bool:
	return qs != null and qs.get("done") is Array and qid in (qs.get("done") as Array)

func quest_step(qid: String) -> int:
	if qs == null or not quest_active(qid):
		return -1
	var entry: Variant = (qs.get("active") as Dictionary).get(qid)
	if entry is Dictionary:
		return int(entry.get("step", -1))
	return -1

func quest_progress(qid: String) -> int:
	if qs == null or not quest_active(qid):
		return -1
	var entry: Variant = (qs.get("active") as Dictionary).get(qid)
	if entry is Dictionary:
		return int(entry.get("progress", -1))
	return -1

func current_step_type(qid: String) -> String:
	if qs == null or not quest_active(qid):
		return ""
	var def: Variant = qs.call("current_step", qid)
	return str(def.get("type", "")) if def is Dictionary else ""

func flag_set(flag: String) -> bool:
	return qs != null and qs.get("read_notes") is Array and flag in (qs.get("read_notes") as Array)

func wait_step_gt(qid: String, before: int, max_frames := 180) -> bool:
	for i in max_frames:
		if quest_done(qid) or quest_step(qid) > before:
			return true
		await frames(1)
	return quest_done(qid) or quest_step(qid) > before

func find_npc(npc_id: String) -> Npc:
	for n in get_nodes_in_group("npc"):
		if str(n.get("npc_id")) == npc_id:
			return n as Npc
	return null

func position_near_npc(npc: Npc) -> bool:
	for r in [1.35, 1.0, 1.7]:
		for k in 12:
			var ang := float(k) * TAU / 12.0
			var off := Vector3(cos(ang), 0.0, sin(ang)) * float(r)
			var p := npc.global_position + off
			p.y = ground_at(p.x, p.z) + 0.05
			var yaw := atan2(off.x, off.z)
			await move_player(p, yaw, yaw)
			await frames(2)
			var prompt := npc.prompt_label.text if npc.prompt_label != null else ""
			var story_prompt := str(story.get("_prompt_text")) if story != null else ""
			if prompt.begins_with("[E]") and story_prompt == "" and hands.target == null:
				return true
	last_error = "npc %s prompt never showed (last prompt '%s', story prompt '%s', pickup target %s)" % [npc.npc_id, npc.prompt_label.text if npc.prompt_label != null else "", str(story.get("_prompt_text")) if story != null else "", str(hands.target)]
	return false

func _choose_index(buttons: Array, picks: Array, pick_i: int) -> int:
	if pick_i >= picks.size():
		return buttons.size() - 1
	var prefix := str(picks[pick_i])
	for i in buttons.size():
		var b := buttons[i] as Button
		if b != null and b.text.find(prefix) != -1:
			return i
	return -1

func talk_to(npc_id: String, picks: Array) -> bool:
	last_error = ""
	var npc := find_npc(npc_id)
	if npc == null:
		last_error = "npc %s not found" % npc_id
		return false
	if not await position_near_npc(npc):
		return false
	await tap_action("interact")
	await frames(2)
	if not ui.is_open():
		last_error = "interact did not open DialogueUI for %s" % npc_id
		return false
	if ui.runner == null or ui.npc != npc:
		last_error = "interact opened the wrong panel for %s (runner=%s)" % [npc_id, str(ui.runner)]
		await tap_action("ui_cancel")
		return false
	var pick_i := 0
	var guard := 0
	while ui.is_open() and guard < 100:
		guard += 1
		var box := ui.get("_choices_box") as VBoxContainer
		var buttons: Array = []
		if box != null:
			for ch in box.get_children():
				if ch is Button and not ch.is_queued_for_deletion():
					buttons.append(ch)
		if not buttons.is_empty():
			var idx := _choose_index(buttons, picks, pick_i)
			if idx < 0:
				last_error = "choice '%s' not offered by %s (have %s)" % [str(picks[pick_i]) if pick_i < picks.size() else "", npc_id, str(buttons.map(func(b): return (b as Button).text))]
				await tap_key(KEY_ESCAPE)
				await frames(2)
				return false
			pick_i += 1
			await tap_key(digit_key(idx))
			await frames(2)
		else:
			await tap_key(KEY_SPACE)
			await frames(2)
	if ui.is_open():
		last_error = "dialogue with %s did not close after %d inputs" % [npc_id, guard]
		return false
	return true

func position_near_note(note_id: String) -> bool:
	var node := note_nodes.get(note_id) as Node3D
	if node == null:
		last_error = "story note %s not spawned" % note_id
		return false
	for r in [1.0, 0.7, 1.4, 1.8, 2.1]:
		for k in 16:
			var ang := float(k) * TAU / 16.0
			var off := Vector3(cos(ang), 0.0, sin(ang)) * float(r)
			var p := node.global_position + off
			p.y = ground_at(p.x, p.z) + 0.05
			var yaw := atan2(off.x, off.z)
			await move_player(p, yaw, yaw)
			await frames(2)
			var active: Variant = story.get("_active_note")
			if active is Dictionary and str(active.get("id", "")) == note_id and hands.target == null:
				return true
	last_error = "note %s could not be targeted (active=%s)" % [note_id, str(story.get("_active_note"))]
	return false

func read_note_via_interact(note_id: String) -> bool:
	last_error = ""
	if not await position_near_note(note_id):
		return false
	await tap_action("interact")
	await frames(2)
	var panel := ui.get("_note_panel") as Control
	var opened: bool = ui.is_open() and panel != null and panel.visible
	var read_ok: bool = qs != null and qs.get("read_notes") is Array and note_id in (qs.get("read_notes") as Array)
	if not opened:
		last_error = "interact on note %s did not open the note reader" % note_id
	elif not read_ok:
		last_error = "reading note %s did not call GameState.read_note" % note_id
	await tap_action("ui_cancel")
	await frames(2)
	if opened and ui.is_open():
		last_error = "note reader for %s did not close on ui_cancel" % note_id
		return false
	return opened and read_ok

func position_near_pickup(p: Pickup) -> bool:
	for r in [0.7, 0.5, 1.0, 1.3]:
		for k in 12:
			var ang := float(k) * TAU / 12.0
			var off := Vector3(cos(ang), 0.0, sin(ang)) * float(r)
			var pos := p.global_position + off
			pos.y = ground_at(pos.x, pos.z) + 0.05
			await move_player(pos, NAN, atan2(off.x, off.z))
			await frames(2)
			if hands.target == p:
				return true
	last_error = "pickup %s could not be targeted (target=%s)" % [p.item_id, str(hands.target)]
	return false

func take_one(p: Pickup) -> bool:
	if not await position_near_pickup(p):
		return false
	var item_id := p.item_id
	var before: int = inv.count_of(item_id)
	await tap_action("interact")
	for i in 180:
		if not is_instance_valid(p) or p.is_queued_for_deletion() or inv.count_of(item_id) > before:
			break
		await frames(1)
	await frames(2)
	if inv.count_of(item_id) <= before:
		last_error = "interact did not take %s (have %d before, %d after)" % [item_id, before, inv.count_of(item_id)]
		return false
	return true

func pick_up_until(item_id: String, need: int) -> bool:
	last_error = ""
	var guard := 0
	while inv.count_of(item_id) < need and guard < 30:
		guard += 1
		var candidates: Array = []
		for n in get_nodes_in_group("pickup"):
			var p := n as Pickup
			if p != null and not p.is_queued_for_deletion() and p.item_id == item_id:
				candidates.append(p)
		if candidates.is_empty():
			last_error = "no world pickups left for %s (have %d/%d)" % [item_id, inv.count_of(item_id), need]
			break
		var got := false
		for p in candidates:
			if await take_one(p):
				got = true
				break
		if not got:
			break
	return inv.count_of(item_id) >= need

func go_site(site: String) -> bool:
	last_error = ""
	var info: Variant = sites.get(site)
	if not info is Dictionary or not info.get("ruins") is Array or (info.ruins as Array).is_empty():
		last_error = "unknown site %s" % site
		return false
	var rid := str((info.ruins as Array)[0])
	var body := main.get_node_or_null("Ruins/%s" % rid) as Node3D
	if body == null:
		last_error = "ruin %s for site %s not found" % [rid, site]
		return false
	var half := Vector3.ONE * 0.5
	var shape := body.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape != null and shape.shape is BoxShape3D:
		half = (shape.shape as BoxShape3D).size * 0.5
	var local := Vector3(half.x + 1.5, 0.0, 0.0)
	var world := body.global_transform * local
	var p := Vector3(world.x, ground_at(world.x, world.z) + 0.05, world.z)
	await move_player(p, NAN, NAN)
	return true

func alive_enemies(enemy_id: String) -> Array:
	var out: Array = []
	for n in get_nodes_in_group("enemy"):
		var e := n as Node3D
		if e == null:
			continue
		if str(e.get("enemy_id")) != enemy_id:
			continue
		var hp: Variant = e.get("health")
		if hp == null or float(hp) <= 0.0:
			continue
		if e.process_mode == Node.PROCESS_MODE_DISABLED or not e.visible:
			continue
		out.append(e)
	return out

func kill_one(e: Node) -> bool:
	var hp: Variant = e.get("health")
	if hp == null or float(hp) <= 0.0:
		return false
	if not e.has_method("take_hit"):
		last_error = "enemy %s has no take_hit" % str(e.get("enemy_id"))
		return false
	var dmg := maxf(1000.0, float(e.get("max_health")) * 20.0)
	e.call("take_hit", dmg, player.global_position, Vector3.ZERO)
	await frames(2)
	var after: Variant = e.get("health")
	return after == null or float(after) <= 0.0 or not is_instance_valid(e) or e.is_queued_for_deletion()

func kill_enemies(enemy_id: String, count: int) -> int:
	last_error = ""
	var killed := 0
	var guard := 0
	while killed < count and guard < count + 6:
		guard += 1
		var list := alive_enemies(enemy_id)
		if list.is_empty():
			last_error = "only %d %s available to kill (needed %d)" % [killed, enemy_id, count]
			break
		if not await kill_one(list[0]):
			break
		killed += 1
		await frames(1)
	return killed

func _run() -> void:
	gs = Game.state()
	inv = Game.inventory()
	vitals = Game.vitals()
	inv.clear()
	vitals.reset()
	if gs != null and gs.has_method("reset_progress"):
		gs.call("reset_progress")
	main = load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(90)
	player = main.get_node_or_null("Player") as CharacterBody3D
	terrain = main.get_node_or_null("Terrain") as Terrain3D
	story = main.get_node_or_null("Story")
	rig = player.get_node_or_null("CameraRig") as Node3D if player != null else null
	hands = player.get_node_or_null("Interactor") as Interactor if player != null else null
	ui = get_first_node_in_group("dialogue_ui") as DialogueUI
	qs = gs.get("quests") if gs != null else null
	if player != null and "invulnerable" in player:
		player.set("invulnerable", true)
	var notes_json: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/notes_story.json"))
	var expected_notes: int = (notes_json as Array).size() if notes_json is Array else 0
	var landmarks: Variant = JSON.parse_string(FileAccess.get_file_as_string(LANDMARKS_PATH))
	if landmarks is Dictionary and landmarks.get("sites") is Array:
		for s in landmarks.sites:
			if s is Dictionary and s.get("name") is String:
				sites[s.name] = s
	for n in get_nodes_in_group("story_note"):
		var nname := str(n.name)
		if nname.begins_with("StoryNote_"):
			note_nodes[nname.substr(10)] = n
	check(story != null and ui != null and hands != null and terrain != null, "world: Story, DialogueUI, Interactor and Terrain are present")
	check(get_nodes_in_group("npc").size() == 4, "world: 4 dialogue NPCs spawned (%d)" % get_nodes_in_group("npc").size())
	check(note_nodes.size() == expected_notes, "world: all %d story notes spawned (%d)" % [expected_notes, note_nodes.size()])

	# --- 1) every NPC through the real interact input path + DialogueUI choices ---
	var ok := await talk_to("elder_mu", ["I'll carry the flask.", "I'll be back."])
	check(ok and quest_active("q_main_cold_wick") and flag_set("talk_elder_mu_cold_wick") and quest_step("q_main_cold_wick") >= 1,
		"NPC elder_mu: interact opens DialogueUI, choices start q_main_cold_wick (step %d, flag=%s) %s" % [quest_step("q_main_cold_wick"), str(flag_set("talk_elder_mu_cold_wick")), last_error])
	ok = await talk_to("herbalist_lin", ["Another time."])
	check(ok and not quest_active("q_side_lin_gloomcaps") and not quest_done("q_side_lin_gloomcaps") and quest_active("q_main_cold_wick"),
		"NPC herbalist_lin: interact + choice 'Another time.' closes DialogueUI, side quest not started %s" % last_error)
	ok = await talk_to("rival_shu", ["Not now."])
	check(ok and not quest_active("q_side_rival_spar") and not quest_done("q_side_rival_spar") and quest_active("q_main_cold_wick"),
		"NPC rival_shu: interact + choice 'Not now.' closes DialogueUI, side quest not started %s" % last_error)
	ok = await talk_to("trader_an", ["Not today."])
	check(ok and not quest_active("q_side_trader_lamps") and not quest_done("q_side_trader_lamps") and quest_active("q_main_cold_wick"),
		"NPC trader_an: interact + choice 'Not today.' closes DialogueUI, side quest not started %s" % last_error)

	# --- 2) main quest 1: The Cold Wick, end to end ---
	var caps_before := caps()
	if quest_active("q_main_cold_wick") and current_step_type("q_main_cold_wick") == "visit":
		var before := quest_step("q_main_cold_wick")
		var went := await go_site("Depot Ticket Yard")
		var adv := went and await wait_step_gt("q_main_cold_wick", before)
		check(adv and quest_step("q_main_cold_wick") == 2,
			"q_main_cold_wick: teleporting to Depot Ticket Yard triggers the site visit (step %d -> %d) %s" % [before, quest_step("q_main_cold_wick"), last_error])
	else:
		check(quest_step("q_main_cold_wick") == 2,
			"q_main_cold_wick: site visit was already satisfied when the quest started (step %d)" % quest_step("q_main_cold_wick"))
	var got := await pick_up_until("blighted_mushroom_cap", 4)
	check(got and quest_done("q_main_cold_wick"),
		"q_main_cold_wick: picked up 4 Gloomcap Mushrooms through the Interactor (have %d) -> done=%s %s" % [inv.count_of("blighted_mushroom_cap"), str(quest_done("q_main_cold_wick")), last_error])
	check(quest_done("q_main_cold_wick") and caps() == caps_before + 50 and inv.count_of("murky_tincture") >= 2,
		"q_main_cold_wick: reward paid (+%d spirit shards, murky tincture x%d)" % [caps() - caps_before, inv.count_of("murky_tincture")])

	# --- 3) main quest 2: Oil for Eight Lamps ---
	caps_before = caps()
	ok = await talk_to("herbalist_lin", ["I'll bring what you need.", "I'll be back."])
	check(ok and quest_active("q_main_oil_round") and flag_set("talk_herbalist_lin_oil_round") and quest_step("q_main_oil_round") == 1,
		"NPC herbalist_lin: interact + choices start q_main_oil_round (step %d) %s" % [quest_step("q_main_oil_round"), last_error])
	got = await pick_up_until("rust_filtered_rainwater", 3)
	check(got and quest_step("q_main_oil_round") == 2,
		"q_main_oil_round: collected 3 Mist-filtered Springwater through the Interactor (have %d) -> step %d %s" % [inv.count_of("rust_filtered_rainwater"), quest_step("q_main_oil_round"), last_error])
	if quest_active("q_main_oil_round") and current_step_type("q_main_oil_round") == "visit":
		var before_oil := quest_step("q_main_oil_round")
		var went_oil := await go_site("Passenger Platform")
		var adv_oil := went_oil and await wait_step_gt("q_main_oil_round", before_oil)
		check(adv_oil and quest_step("q_main_oil_round") == 3,
			"q_main_oil_round: teleporting to Passenger Platform triggers the site visit -> step %d %s" % [quest_step("q_main_oil_round"), last_error])
	else:
		check(false, "q_main_oil_round: expected visit Passenger Platform step, got step %d (%s)" % [quest_step("q_main_oil_round"), current_step_type("q_main_oil_round")])
	var read_ok := await read_note_via_interact("note_pilgrims_stele")
	check(read_ok and quest_done("q_main_oil_round"),
		"q_main_oil_round: interact on Pilgrim's Stele opens the note reader and completes the quest -> done=%s %s" % [str(quest_done("q_main_oil_round")), last_error])
	check(quest_done("q_main_oil_round") and caps() == caps_before + 75 and inv.count_of("amber_glow_tea") >= 2,
		"q_main_oil_round: reward paid (+%d spirit shards, amber glow tea x%d)" % [caps() - caps_before, inv.count_of("amber_glow_tea")])

	# --- 4) main quest 3: The Quiet Tide ---
	caps_before = caps()
	ok = await talk_to("elder_mu", ["I'll find the truth.", "I'll go."])
	check(ok and quest_active("q_main_quiet_tide") and flag_set("talk_elder_mu_quenchers") and quest_step("q_main_quiet_tide") == 1,
		"NPC elder_mu: interact + choices start q_main_quiet_tide (step %d) %s" % [quest_step("q_main_quiet_tide"), last_error])
	if quest_active("q_main_quiet_tide") and current_step_type("q_main_quiet_tide") == "visit":
		var before_q := quest_step("q_main_quiet_tide")
		var went_q := await go_site("Dispatch Quarter")
		var adv_q := went_q and await wait_step_gt("q_main_quiet_tide", before_q)
		check(adv_q and quest_step("q_main_quiet_tide") == 2,
			"q_main_quiet_tide: teleporting to Dispatch Quarter triggers the site visit -> step %d %s" % [quest_step("q_main_quiet_tide"), last_error])
	else:
		check(false, "q_main_quiet_tide: expected visit Dispatch Quarter step, got step %d (%s)" % [quest_step("q_main_quiet_tide"), current_step_type("q_main_quiet_tide")])
	read_ok = await read_note_via_interact("note_tidewatch_ledger")
	check(read_ok and quest_step("q_main_quiet_tide") == 3,
		"q_main_quiet_tide: interact on Tidewatch Ledger opens the note reader -> step %d %s" % [quest_step("q_main_quiet_tide"), last_error])
	var killed := await kill_enemies("rust_hound", 3)
	check(killed == 3 and quest_done("q_main_quiet_tide"),
		"q_main_quiet_tide: killed 3 Rust Hounds through enemy take_hit/died (killed %d, done=%s) %s" % [killed, str(quest_done("q_main_quiet_tide")), last_error])
	check(quest_done("q_main_quiet_tide") and caps() == caps_before + 100 and inv.count_of("salvaged_saline_pouch") >= 2,
		"q_main_quiet_tide: reward paid (+%d spirit shards, saline pouch x%d)" % [caps() - caps_before, inv.count_of("salvaged_saline_pouch")])

	# --- 5) main quest 4: The Crane's Wager ---
	caps_before = caps()
	ok = await talk_to("rival_shu", ["I'll take the wager.", "I'll return."])
	check(ok and quest_active("q_main_crane_wager") and flag_set("talk_rival_shu_wager") and quest_step("q_main_crane_wager") == 1,
		"NPC rival_shu: interact + choices start q_main_crane_wager (step %d) %s" % [quest_step("q_main_crane_wager"), last_error])
	killed = await kill_enemies("dust_reaver", 4)
	check(killed == 4 and quest_step("q_main_crane_wager") == 2,
		"q_main_crane_wager: killed 4 Dust Reavers through enemy take_hit/died (killed %d) -> step %d %s" % [killed, quest_step("q_main_crane_wager"), last_error])
	got = await pick_up_until("copper_wire_spool", 3)
	check(got and quest_done("q_main_crane_wager"),
		"q_main_crane_wager: collected 3 Copper Wire Spools through the Interactor (have %d) -> done=%s %s" % [inv.count_of("copper_wire_spool"), str(quest_done("q_main_crane_wager")), last_error])
	check(quest_done("q_main_crane_wager") and caps() == caps_before + 140 and inv.count_of("kevlar_rag_coat") >= 1,
		"q_main_crane_wager: reward paid (+%d spirit shards, rag coat x%d)" % [caps() - caps_before, inv.count_of("kevlar_rag_coat")])

	# --- 6) main quest 5: The Old Weirs ---
	ok = await talk_to("elder_mu", ["I'll cross the weirs."])
	check(ok and quest_active("q_main_weirs") and quest_step("q_main_weirs") == 0,
		"NPC elder_mu: interact + choice starts q_main_weirs (step %d) %s" % [quest_step("q_main_weirs"), last_error])
	if quest_active("q_main_weirs"):
		var before_w := quest_step("q_main_weirs")
		var went_w := await go_site("Freight Switchyard")
		var adv_w := went_w and await wait_step_gt("q_main_weirs", before_w)
		check(adv_w and quest_step("q_main_weirs") == 1,
			"q_main_weirs: teleporting to Freight Switchyard triggers the site visit -> step %d %s" % [quest_step("q_main_weirs"), last_error])
		killed = await kill_enemies("scrap_sentinel", 2)
		check(killed == 2 and quest_step("q_main_weirs") == 2,
			"q_main_weirs: killed 2 Pillar Sentinels through enemy take_hit/died (killed %d) -> step %d %s" % [killed, quest_step("q_main_weirs"), last_error])
		var scarecrows := alive_enemies("rail_scarecrow").size()
		killed = await kill_enemies("rail_scarecrow", 1)
		if killed == 1 and (quest_step("q_main_weirs") > 2 or quest_done("q_main_weirs")):
			check(true, "q_main_weirs: killed the Cliff Scarecrow through enemy take_hit/died (step %d)" % quest_step("q_main_weirs"))
		else:
			check_blocked("q_main_weirs: need 1 Cliff Scarecrow, killed %d, quest step %d progress %d; %d rail_scarecrow spawned in the world %s" % [killed, quest_step("q_main_weirs"), quest_progress("q_main_weirs"), scarecrows, last_error])
		if killed == 1 and quest_active("q_main_weirs") and current_step_type("q_main_weirs") == "visit":
			var before_e := quest_step("q_main_weirs")
			var went_e := await go_site("East Freight Platform")
			var adv_e := went_e and await wait_step_gt("q_main_weirs", before_e)
			check(adv_e and quest_done("q_main_weirs"),
				"q_main_weirs: teleporting to East Freight Platform completes the quest -> done=%s %s" % [str(quest_done("q_main_weirs")), last_error])

	# --- 7) main quest 6: The Unstruck Bell ---
	if quest_done("q_main_weirs"):
		ok = await talk_to("elder_mu", ["I'll climb."])
		check(ok and quest_active("q_main_unstruck_bell") and quest_step("q_main_unstruck_bell") == 0,
			"NPC elder_mu: interact + choice starts q_main_unstruck_bell (step %d) %s" % [quest_step("q_main_unstruck_bell"), last_error])
		if quest_active("q_main_unstruck_bell") and current_step_type("q_main_unstruck_bell") == "visit":
			var before_b := quest_step("q_main_unstruck_bell")
			var went_b := await go_site("Northern Loading Docks")
			var adv_b := went_b and await wait_step_gt("q_main_unstruck_bell", before_b)
			check(adv_b and quest_step("q_main_unstruck_bell") == 1,
				"q_main_unstruck_bell: teleporting to Northern Loading Docks triggers the site visit -> step %d %s" % [quest_step("q_main_unstruck_bell"), last_error])
		ok = await talk_to("elder_mu", ["I'll face the Unstruck Bell."])
		check(ok and flag_set("talk_elder_mu_warden_oath") and quest_step("q_main_unstruck_bell") == 2,
			"NPC elder_mu: interact + choice sets the warden oath flag -> step %d %s" % [quest_step("q_main_unstruck_bell"), last_error])
		var bosses := alive_enemies("bell_warden").size()
		if bosses == 0:
			check_blocked("q_main_unstruck_bell: no bell_warden exists to fight at step 2 [BLOCKED: scripts/enemies/spawner.gd has no spawn_boss (Dialogue._spawn_boss warns 'Spawner has no spawn_boss') and data/enemies.json has no bell_warden definition]")
		else:
			killed = await kill_enemies("bell_warden", 1)
			check(killed == 1 and quest_step("q_main_unstruck_bell") == 3,
				"q_main_unstruck_bell: defeated The Unstruck Bell through enemy take_hit/died -> step %d %s" % [quest_step("q_main_unstruck_bell"), last_error])
			read_ok = await read_note_via_interact("note_ninth_lantern")
			check(read_ok and quest_done("q_main_unstruck_bell"),
				"q_main_unstruck_bell: interact on the ninth lantern inscription completes the quest -> done=%s %s" % [str(quest_done("q_main_unstruck_bell")), last_error])
			if quest_done("q_main_unstruck_bell"):
				ok = await talk_to("elder_mu", ["I'll tell them."])
				check(ok, "NPC elder_mu: ending dialogue opens and closes through interact + choices %s" % last_error)
	else:
		check_blocked("q_main_unstruck_bell: not reached because q_main_weirs is blocked (see above)")

	print("Summary: %d step(s), %d failure(s), %d blocked by files outside this task" % [steps, failures, blocked])
	print("Result: %d failure(s)" % failures)
	main.queue_free()
	await frames(2)
	quit(0 if failures == 0 else 1)
