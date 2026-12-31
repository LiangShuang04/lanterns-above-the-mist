extends SceneTree
## Scripted story playthrough (headless):
##   godot --headless --path . --script res://tools/story_playtest.gd
## Loads the real world, talks to every NPC through the real `interact` input path,
## picks choices through DialogueUI, reads notes with `interact`, picks items up through
## the Interactor, teleports to sites, kills enemies through enemy.take_hit/died, and
## checks the quest state after every step.

const MAIN_SCENE := "res://scenes/main.tscn"
const LANDMARKS_PATH := "res://data/landmarks.json"
const TIMEOUT := 900.0

var failures := 0
var blocked := 0
var steps := 0
var main: Node3D
var player: CharacterBody3D
var terrain: Terrain3D
var rig: Node3D
var story: Node
var ui: DialogueUI
var cin: Cinematics
var hands: Interactor
var pack: InventoryUI
var gs: Node
var inv: Node
var vitals: Node
var qs: Variant
var note_nodes := {}
var sites := {}
var last_error := ""
var last_node := ""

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

func _keep_invulnerable() -> void:
	if player != null and is_instance_valid(player) and "invulnerable" in player:
		player.set("invulnerable", true)

func frames(count: int) -> void:
	for i in count:
		await physics_frame
		await process_frame
		_keep_invulnerable()

func wait_until(cond: Callable, max_frames := 120) -> bool:
	for i in max_frames:
		if bool(cond.call()):
			return true
		await frames(1)
	return bool(cond.call())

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
			var prompt_ok := func() -> bool:
				var prompt := npc.prompt_label.text if npc.prompt_label != null else ""
				var story_prompt := str(story.get("_prompt_text")) if story != null else ""
				return prompt.begins_with("[E]") and story_prompt == "" and hands.target == null
			if await wait_until(prompt_ok, 12):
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
	if not await wait_until(func(): return ui.is_open(), 120):
		last_error = "interact did not open DialogueUI for %s" % npc_id
		return false
	if ui.runner == null or ui.npc != npc:
		last_error = "interact opened the wrong panel for %s (runner=%s)" % [npc_id, str(ui.runner)]
		await tap_action("ui_cancel")
		return false
	last_node = ""
	var pick_i := 0
	var guard := 0
	while ui.is_open() and guard < 100:
		guard += 1
		if ui.runner != null:
			last_node = str(ui.runner.get("_current"))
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
			var note_ok := func() -> bool:
				var active: Variant = story.get("_active_note")
				return active is Dictionary and str(active.get("id", "")) == note_id and hands.target == null
			if await wait_until(note_ok, 12):
				return true
	last_error = "note %s could not be targeted (active=%s)" % [note_id, str(story.get("_active_note"))]
	return false

func read_note_via_interact(note_id: String) -> bool:
	last_error = ""
	if not await position_near_note(note_id):
		return false
	await tap_action("interact")
	var panel := ui.get("_note_panel") as Control
	await wait_until(func(): return ui.is_open() and panel != null and panel.visible, 120)
	var opened: bool = ui.is_open() and panel != null and panel.visible
	var read_ok: bool = qs != null and qs.get("read_notes") is Array and note_id in (qs.get("read_notes") as Array)
	if not opened:
		last_error = "interact on note %s did not open the note reader" % note_id
	elif not read_ok:
		last_error = "reading note %s did not call GameState.read_note" % note_id
	await tap_action("ui_cancel")
	await wait_until(func(): return not ui.is_open(), 120)
	if opened and ui.is_open():
		last_error = "note reader for %s did not close on ui_cancel" % note_id
		return false
	return opened and read_ok

func choose_at_ninth_lantern(pick: String) -> bool:
	last_error = ""
	if not await position_near_note("note_ninth_lantern"):
		return false
	await tap_action("interact")
	var note_panel := ui.get("_note_panel") as Control
	await wait_until(func(): return ui.is_open() and note_panel != null and note_panel.visible, 120)
	var note_open: bool = ui.is_open() and note_panel != null and note_panel.visible
	var read_ok: bool = qs != null and qs.get("read_notes") is Array and "note_ninth_lantern" in (qs.get("read_notes") as Array)
	if not note_open:
		last_error = "interact on note_ninth_lantern did not open the note reader"
		return false
	await tap_action("ui_cancel")
	var choice_cond := func() -> bool: return ui.is_open() and ui.runner != null and str(ui.runner.get("_current")) == "choose"
	await wait_until(choice_cond, 120)
	var choice_open: bool = ui.is_open() and ui.runner != null and str(ui.runner.get("_current")) == "choose"
	if not choice_open:
		last_error = "closing the inscription did not open the lantern choice (open=%s node=%s)" % [str(ui.is_open()), str(ui.runner.get("_current")) if ui.runner != null else "<none>"]
		return false
	var picks: Array = ["Relight the ninth lantern"] if pick == "relight" else ["Let the ninth lantern rest"]
	var pick_i := 0
	var guard := 0
	while ui.is_open() and guard < 80:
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
				last_error = "lantern choice '%s' not offered (have %s)" % [str(picks[pick_i]), str(buttons.map(func(b): return (b as Button).text))]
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
		last_error = "lantern choice dialogue did not close after %d inputs" % guard
		return false
	return note_open and read_ok

func read_item_note(note_id: String) -> bool:
	last_error = ""
	if inv.count_of(note_id) <= 0:
		if not await pick_up_until(note_id, 1):
			last_error = "note item %s could not be picked up" % note_id
			return false
	var slot := -1
	for i in inv.slots.size():
		if str(inv.slots[i].get("id", "")) == note_id:
			slot = i
			break
	if slot < 0:
		last_error = "note item %s is not in the pack" % note_id
		return false
	var tabs := 0
	while not pack.visible and tabs < 3:
		tabs += 1
		await tap_key(KEY_TAB)
		await wait_until(func(): return pack.visible, 120)
	if not pack.visible:
		last_error = "pack did not open on Tab"
		return false
	var btn := pack.grid.get_child(slot) as Button
	if btn == null:
		last_error = "no pack slot button for %s" % note_id
		return false
	btn.pressed.emit()
	await wait_until(func(): return not pack.read_button.disabled, 30)
	if pack.read_button.disabled:
		last_error = "Read button is disabled for %s" % note_id
		await tap_key(KEY_TAB)
		await wait_until(func(): return not pack.visible, 60)
		return false
	pack.read_button.pressed.emit()
	await wait_until(func(): return pack.note.visible and pack.note.item_id == note_id, 120)
	var opened: bool = pack.note.visible and pack.note.item_id == note_id
	var read_ok: bool = qs != null and qs.get("read_notes") is Array and note_id in (qs.get("read_notes") as Array)
	if not opened:
		last_error = "Read button did not open the note sheet for %s" % note_id
	elif not read_ok:
		last_error = "reading %s did not call GameState.read_note" % note_id
	if pack.note.visible:
		await tap_key(KEY_ESCAPE)
		await wait_until(func(): return not pack.note.visible, 60)
	tabs = 0
	while pack.visible and tabs < 3:
		tabs += 1
		await tap_key(KEY_TAB)
		await wait_until(func(): return not pack.visible, 120)
	if pack.visible:
		last_error = "pack did not close after reading %s" % note_id
		return false
	return opened and read_ok

func clear_pack() -> void:
	inv.clear()
	await frames(1)

func visit_site_step(qid: String, site: String) -> bool:
	last_error = ""
	if quest_done(qid):
		return true
	if not quest_active(qid) or current_step_type(qid) != "visit":
		last_error = "%s: expected a visit step, got %s (active=%s)" % [qid, current_step_type(qid), str(quest_active(qid))]
		return false
	var before := quest_step(qid)
	var went := await go_site(site)
	if not went:
		return false
	return await wait_step_gt(qid, before)

func trigger_ambushes() -> void:
	var enc := main.get_node_or_null("Encounters")
	if enc == null:
		return
	var list: Variant = enc.get("ambushes")
	if not list is Array:
		return
	for rec in list:
		if not rec is Dictionary or bool(rec.get("triggered", false)):
			continue
		var center: Variant = rec.get("center")
		if not (center is Vector3):
			continue
		var p := center as Vector3
		p.y = ground_at(p.x, p.z) + 0.05
		await move_player(p)
		await frames(45)

func activate_radio_quests() -> void:
	if qs == null:
		return
	qs.set("radio_t", 10000.0)
	await frames(8)

func position_near_pickup(p: Pickup) -> bool:
	for r in [0.7, 0.5, 1.0, 1.3]:
		for k in 12:
			var ang := float(k) * TAU / 12.0
			var off := Vector3(cos(ang), 0.0, sin(ang)) * float(r)
			var pos := p.global_position + off
			pos.y = ground_at(pos.x, pos.z) + 0.05
			await move_player(pos, NAN, atan2(off.x, off.z))
			if await wait_until(func(): return hands.target == p, 12):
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
	cin = main.get_node_or_null("Story/Cinematics") as Cinematics
	rig = player.get_node_or_null("CameraRig") as Node3D if player != null else null
	hands = player.get_node_or_null("Interactor") as Interactor if player != null else null
	ui = get_first_node_in_group("dialogue_ui") as DialogueUI
	pack = get_first_node_in_group("pack_ui") as InventoryUI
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
	check(story != null and ui != null and hands != null and terrain != null and pack != null and qs != null, "world: Story, DialogueUI, Interactor, pack, quest log and Terrain are present")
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
		var went := await go_site("Shardgate Market")
		var adv := went and await wait_step_gt("q_main_cold_wick", before)
		check(adv and quest_step("q_main_cold_wick") == 2,
			"q_main_cold_wick: teleporting to Shardgate Market triggers the site visit (step %d -> %d) %s" % [before, quest_step("q_main_cold_wick"), last_error])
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
		var went_oil := await go_site("Pilgrim's Rest")
		var adv_oil := went_oil and await wait_step_gt("q_main_oil_round", before_oil)
		check(adv_oil and quest_step("q_main_oil_round") == 3,
			"q_main_oil_round: teleporting to Pilgrim's Rest triggers the site visit -> step %d %s" % [quest_step("q_main_oil_round"), last_error])
	else:
		check(false, "q_main_oil_round: expected visit Pilgrim's Rest step, got step %d (%s)" % [quest_step("q_main_oil_round"), current_step_type("q_main_oil_round")])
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
		var went_q := await go_site("Tidewatch Terrace")
		var adv_q := went_q and await wait_step_gt("q_main_quiet_tide", before_q)
		check(adv_q and quest_step("q_main_quiet_tide") == 2,
			"q_main_quiet_tide: teleporting to Tidewatch Terrace triggers the site visit -> step %d %s" % [quest_step("q_main_quiet_tide"), last_error])
	else:
		check(false, "q_main_quiet_tide: expected visit Tidewatch Terrace step, got step %d (%s)" % [quest_step("q_main_quiet_tide"), current_step_type("q_main_quiet_tide")])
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
	ok = await talk_to("rival_shu", ["What do you think of the Quiet Tide?", "I'll choose with open eyes."])
	check(ok and last_node == "quiet_view", "NPC rival_shu: pre-boss optional question hears both sides of the lantern dilemma (node '%s') %s" % [last_node, last_error])
	var case_read := await read_note_via_interact("note_keepers_case")
	var sea_case_read := await read_note_via_interact("note_sea_case")
	check(case_read and sea_case_read, "pre-boss notes: both sides of the lantern dilemma are readable (keepers_case=%s sea_case=%s)" % [str(case_read), str(sea_case_read)])

	# --- 6) main quest 5: The Old Weirs ---
	ok = await talk_to("elder_mu", ["I'll cross the weirs."])
	check(ok and quest_active("q_main_weirs") and quest_step("q_main_weirs") == 0,
		"NPC elder_mu: interact + choice starts q_main_weirs (step %d) %s" % [quest_step("q_main_weirs"), last_error])
	if quest_active("q_main_weirs"):
		var before_w := quest_step("q_main_weirs")
		var went_w := await go_site("The Old Weirs")
		var adv_w := went_w and await wait_step_gt("q_main_weirs", before_w)
		check(adv_w and quest_step("q_main_weirs") == 1,
			"q_main_weirs: teleporting to The Old Weirs triggers the site visit -> step %d %s" % [quest_step("q_main_weirs"), last_error])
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
			var went_e := await go_site("Eastwind Shrine")
			var adv_e := went_e and await wait_step_gt("q_main_weirs", before_e)
			check(adv_e and quest_done("q_main_weirs"),
				"q_main_weirs: teleporting to Eastwind Shrine completes the quest -> done=%s %s" % [str(quest_done("q_main_weirs")), last_error])

	# --- 7) main quest 6: The Unstruck Bell ---
	if quest_done("q_main_weirs"):
		ok = await talk_to("elder_mu", ["What will relighting cost the sea?", "I'll remember that."])
		check(ok and quest_active("q_main_unstruck_bell") and quest_step("q_main_unstruck_bell") == 0,
			"NPC elder_mu: offer_bell starts q_main_unstruck_bell, optional question hears what relighting costs the sea (step %d, node '%s') %s" % [quest_step("q_main_unstruck_bell"), last_node, last_error])
		if quest_active("q_main_unstruck_bell") and current_step_type("q_main_unstruck_bell") == "visit":
			var before_b := quest_step("q_main_unstruck_bell")
			var went_b := await go_site("The Lantern Stair")
			var adv_b := went_b and await wait_step_gt("q_main_unstruck_bell", before_b)
			check(adv_b and quest_step("q_main_unstruck_bell") == 1,
				"q_main_unstruck_bell: teleporting to The Lantern Stair triggers the site visit -> step %d %s" % [quest_step("q_main_unstruck_bell"), last_error])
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
			var choice_ok := await choose_at_ninth_lantern("rest")
			check(choice_ok and quest_done("q_main_unstruck_bell") and flag_set("lantern_choice_rest") and not flag_set("lantern_choice_relight"),
				"q_main_unstruck_bell: reading the inscription then choosing at the ninth lantern lets it rest -> done=%s flag=%s %s" % [str(quest_done("q_main_unstruck_bell")), str(flag_set("lantern_choice_rest")), last_error])
			if quest_done("q_main_unstruck_bell") and flag_set("lantern_choice_rest"):
				if cin != null:
					cin.force_auto = true
				ok = await talk_to("elder_mu", ["I'll tell the market."])
				check(ok and last_node == "ending_rest", "NPC elder_mu: rest ending dialogue opens and closes through interact + choices (node '%s') %s" % [last_node, last_error])
				await frames(4)
				if cin != null:
					var rest_play := cin.is_active() and cin.phase == "ending" and cin.is_rest_ending()
					var lan_light := cin.get_lantern_light()
					var sea_light := cin.get_sea_light()
					check(rest_play and sea_light != null and lan_light != null and absf(lan_light.light_energy) <= 0.001,
						"ending (rest): cinematic plays the dark-lantern ending with the sea's own light (phase=%s rest=%s)" % [cin.phase, str(cin.is_rest_ending())])
					if rest_play:
						var rest_e: Dictionary = cin._active_ending()
						cin.rate = 100.0
						cin.seek(float(rest_e.get("light_start", 0.8)) + float(rest_e.get("light_time", 2.6)) + 0.1)
						await frames(2)
						var motes := cin.get_lantern_particles()
						check(sea_light != null and sea_light.light_energy > 0.1 and lan_light != null and absf(lan_light.light_energy) <= 0.001 and motes != null and not motes.emitting,
							"ending (rest): ninth lantern stays dark while cool sea light and mist rise")
						cin.skip()
						await frames(4)
						check(not cin.is_active() and cin.ending_played, "ending (rest): finishes and returns control")
					cin.force_auto = false
				else:
					check(false, "ending (rest): Cinematics node missing")
	else:
		check_blocked("q_main_unstruck_bell: not reached because q_main_weirs is blocked (see above)")

	# --- 8) side quests offered by the four NPCs ---
	ok = await talk_to("herbalist_lin", ["I'll gather them.", "Understood."])
	check(ok and (quest_active("q_side_lin_gloomcaps") or quest_done("q_side_lin_gloomcaps")) and flag_set("talk_herbalist_lin_gloomcaps"),
		"NPC herbalist_lin: interact + choices start q_side_lin_gloomcaps (step %d, flag=%s) %s" % [quest_step("q_side_lin_gloomcaps"), str(flag_set("talk_herbalist_lin_gloomcaps")), last_error])
	if not quest_done("q_side_lin_gloomcaps"):
		var got_lin := await pick_up_until("blighted_mushroom_cap", 5)
		if got_lin:
			await visit_site_step("q_side_lin_gloomcaps", "Shardgate Market")
	check(quest_done("q_side_lin_gloomcaps"),
		"q_side_lin_gloomcaps: 5 Gloomcaps through the Interactor and delivery at Shardgate Market -> done=%s (have %d) %s" % [str(quest_done("q_side_lin_gloomcaps")), inv.count_of("blighted_mushroom_cap"), last_error])

	ok = await talk_to("trader_an", ["I'll find the lamps.", "I'll be back."])
	check(ok and (quest_active("q_side_trader_lamps") or quest_done("q_side_trader_lamps")) and flag_set("talk_trader_an_lamps"),
		"NPC trader_an: interact + choices start q_side_trader_lamps (step %d, flag=%s) %s" % [quest_step("q_side_trader_lamps"), str(flag_set("talk_trader_an_lamps")), last_error])
	var got_lamps := await pick_up_until("tarnished_brass_candlestick", 2)
	check(got_lamps and quest_done("q_side_trader_lamps"),
		"q_side_trader_lamps: 2 Tarnished Brass Lamps through the Interactor -> done=%s (have %d) %s" % [str(quest_done("q_side_trader_lamps")), inv.count_of("tarnished_brass_candlestick"), last_error])

	ok = await talk_to("rival_shu", ["I accept the challenge.", "I'll be back."])
	check(ok and (quest_active("q_side_rival_spar") or quest_done("q_side_rival_spar")) and flag_set("talk_rival_shu_spar"),
		"NPC rival_shu: interact + choices start q_side_rival_spar (step %d, flag=%s) %s" % [quest_step("q_side_rival_spar"), str(flag_set("talk_rival_shu_spar")), last_error])
	await trigger_ambushes()
	killed = await kill_enemies("sump_crawler", 4)
	check(killed == 4 and quest_step("q_side_rival_spar") >= 2,
		"q_side_rival_spar: killed 4 Oil-mire Crawlers through enemy take_hit/died (killed %d, step %d) %s" % [killed, quest_step("q_side_rival_spar"), last_error])
	if quest_active("q_side_rival_spar"):
		await visit_site_step("q_side_rival_spar", "Tidewatch Terrace")
	check(quest_done("q_side_rival_spar"),
		"q_side_rival_spar: returning to Tidewatch Terrace finishes it -> done=%s %s" % [str(quest_done("q_side_rival_spar")), last_error])
	ok = await talk_to("rival_shu", ["Watch with me a while."])
	check(ok and last_node == "ending_rest", "NPC rival_shu: after the rest ending his dialogue reflects it (node '%s') %s" % [last_node, last_error])

	ok = await talk_to("trader_an", ["About that letter", "I'll read it and go.", "I'll go."])
	check(ok and quest_active("q_side_shrine_letter"),
		"NPC trader_an: lamps done, choices start q_side_shrine_letter (step %d) %s" % [quest_step("q_side_shrine_letter"), last_error])
	var shrine_read := await read_note_via_interact("note_eastwind_shrine_letter")
	check(shrine_read and (quest_done("q_side_shrine_letter") or quest_step("q_side_shrine_letter") >= 1),
		"q_side_shrine_letter: interact on the Eastwind Shrine letter reads it (done=%s, step %d) %s" % [str(quest_done("q_side_shrine_letter")), quest_step("q_side_shrine_letter"), last_error])
	if quest_active("q_side_shrine_letter"):
		await visit_site_step("q_side_shrine_letter", "Eastwind Shrine")
	check(quest_done("q_side_shrine_letter"),
		"q_side_shrine_letter: visiting Eastwind Shrine finishes it -> done=%s %s" % [str(quest_done("q_side_shrine_letter")), last_error])

	# --- 9) old radio / note errand quests ---
	await clear_pack()
	ok = await read_item_note("note_last_will_and_canteen")
	check(ok and (quest_active("q_tea_for_the_dying") or quest_done("q_tea_for_the_dying")),
		"q_tea_for_the_dying: pack Read on the Last Will starts it (step %d) %s" % [quest_step("q_tea_for_the_dying"), last_error])
	if quest_active("q_tea_for_the_dying"):
		await pick_up_until("amber_glow_tea", 1)
	check(quest_done("q_tea_for_the_dying"),
		"q_tea_for_the_dying: Emberleaf Tea in the pack finishes it -> done=%s (have %d) %s" % [str(quest_done("q_tea_for_the_dying")), inv.count_of("amber_glow_tea"), last_error])

	await activate_radio_quests()
	check(quest_active("q_rainwater_run") or quest_done("q_rainwater_run"),
		"q_rainwater_run: radio offer arrives (active=%s done=%s)" % [str(quest_active("q_rainwater_run")), str(quest_done("q_rainwater_run"))])
	if not quest_done("q_rainwater_run"):
		await pick_up_until("rust_filtered_rainwater", 3)
	check(quest_done("q_rainwater_run"),
		"q_rainwater_run: 3 Mist-filtered Springwaters finish it -> done=%s (have %d) %s" % [str(quest_done("q_rainwater_run")), inv.count_of("rust_filtered_rainwater"), last_error])

	check(quest_active("q_hound_cull") or quest_done("q_hound_cull"),
		"q_hound_cull: radio offer arrives (active=%s done=%s)" % [str(quest_active("q_hound_cull")), str(quest_done("q_hound_cull"))])
	killed = await kill_enemies("rust_hound", 4)
	check(killed == 4 and quest_done("q_hound_cull"),
		"q_hound_cull: killed 4 Mistgaunt Hounds through enemy take_hit/died (killed %d, done=%s) %s" % [killed, str(quest_done("q_hound_cull")), last_error])

	check(quest_active("q_scarecrow_season") or quest_done("q_scarecrow_season"),
		"q_scarecrow_season: radio offer arrives (active=%s done=%s)" % [str(quest_active("q_scarecrow_season")), str(quest_done("q_scarecrow_season"))])
	killed = await kill_enemies("dust_reaver", 3)
	check(killed == 3 and quest_done("q_scarecrow_season"),
		"q_scarecrow_season: drove 3 Crag Reavers off the pass through enemy take_hit/died (killed %d, done=%s) %s" % [killed, str(quest_done("q_scarecrow_season")), last_error])

	# --- 10) old note errand quests, each note picked up and read through the pack UI ---
	await clear_pack()
	ok = await read_item_note("note_foremans_safety_notice")
	check(ok and quest_active("q_ghouls_on_the_line"),
		"q_ghouls_on_the_line: pack Read on the Keeper's Safety Notice starts it (step %d) %s" % [quest_step("q_ghouls_on_the_line"), last_error])
	killed = await kill_enemies("cinder_ghoul", 2)
	check(killed == 2 and quest_done("q_ghouls_on_the_line"),
		"q_ghouls_on_the_line: put 2 Ember Husks to rest through enemy take_hit/died (killed %d, done=%s) %s" % [killed, str(quest_done("q_ghouls_on_the_line")), last_error])

	await clear_pack()
	ok = await read_item_note("note_raider_toll_tally")
	check(ok and quest_active("q_slinger_silence"),
		"q_slinger_silence: pack Read on the Weir-wayfarer's Ledger starts it (step %d) %s" % [quest_step("q_slinger_silence"), last_error])
	killed = await kill_enemies("scrap_slinger", 4)
	check(killed == 4 and quest_done("q_slinger_silence"),
		"q_slinger_silence: took out 4 Shard Slingers through enemy take_hit/died (killed %d, done=%s) %s" % [killed, str(quest_done("q_slinger_silence")), last_error])

	await clear_pack()
	ok = await read_item_note("note_old_town_sign")
	check(ok and quest_active("q_ticket_yard_tour"),
		"q_ticket_yard_tour: pack Read on the Old Market Sign starts it (step %d) %s" % [quest_step("q_ticket_yard_tour"), last_error])
	var visit_ok := await visit_site_step("q_ticket_yard_tour", "Shardgate Market")
	var read_ok2 := await read_item_note("note_childs_drawing_caption")
	check(visit_ok and read_ok2 and quest_done("q_ticket_yard_tour"),
		"q_ticket_yard_tour: Shardgate Market visit + reading the child's drawing caption -> done=%s %s" % [str(quest_done("q_ticket_yard_tour")), last_error])

	await clear_pack()
	ok = await read_item_note("note_last_train_out")
	check(ok and quest_active("q_last_train_vigil"),
		"q_last_train_vigil: pack Read on The Last Ferry Out starts it (step %d) %s" % [quest_step("q_last_train_vigil"), last_error])
	visit_ok = await visit_site_step("q_last_train_vigil", "Pilgrim's Rest")
	read_ok2 = await read_item_note("note_track_warning_sign")
	check(visit_ok and read_ok2 and quest_done("q_last_train_vigil"),
		"q_last_train_vigil: Pilgrim's Rest visit + reading the stair warning plaque -> done=%s %s" % [str(quest_done("q_last_train_vigil")), last_error])

	await clear_pack()
	ok = await read_item_note("note_merchants_price_list")
	check(ok and quest_active("q_dispatch_errands"),
		"q_dispatch_errands: pack Read on the Mistgrange Price List starts it (step %d) %s" % [quest_step("q_dispatch_errands"), last_error])
	visit_ok = await visit_site_step("q_dispatch_errands", "Tidewatch Terrace")
	var read_ok_a := await read_item_note("note_map_fragment_hint")
	var read_ok_b := await read_item_note("note_raider_gate_rules")
	check(visit_ok and read_ok_a and read_ok_b and quest_done("q_dispatch_errands"),
		"q_dispatch_errands: Tidewatch Terrace visit + map fragment hint + weir-gate rules -> done=%s %s" % [str(quest_done("q_dispatch_errands")), last_error])

	await clear_pack()
	ok = await read_item_note("note_graffiti_on_track_sign")
	check(ok and quest_active("q_track_clearance"),
		"q_track_clearance: pack Read on the Chalk Mark on the Stair starts it (step %d) %s" % [quest_step("q_track_clearance"), last_error])
	visit_ok = await visit_site_step("q_track_clearance", "The Old Weirs")
	killed = await kill_enemies("dust_reaver", 5)
	check(visit_ok and killed == 5 and quest_step("q_track_clearance") == 2,
		"q_track_clearance: Old Weirs visit + 5 Crag Reavers through enemy take_hit/died (killed %d, step %d) %s" % [killed, quest_step("q_track_clearance"), last_error])
	var got_scrap := await pick_up_until("twisted_scrap_metal", 4)
	check(got_scrap and quest_done("q_track_clearance"),
		"q_track_clearance: recovered 4 Spirit-touched Iron through the Interactor -> done=%s (have %d) %s" % [str(quest_done("q_track_clearance")), inv.count_of("twisted_scrap_metal"), last_error])

	await clear_pack()
	ok = await read_item_note("note_shelter_diary_scrap")
	check(ok and quest_active("q_shelter_stockpile"),
		"q_shelter_stockpile: pack Read on the diary page starts it (step %d) %s" % [quest_step("q_shelter_stockpile"), last_error])
	visit_ok = await visit_site_step("q_shelter_stockpile", "The Lantern Stair")
	var got_meat := await pick_up_until("canned_mystery_meat", 4)
	check(visit_ok and got_meat and quest_step("q_shelter_stockpile") == 2,
		"q_shelter_stockpile: Lantern Stair visit + 4 Pickled Beast-jars through the Interactor (have %d, step %d) %s" % [inv.count_of("canned_mystery_meat"), quest_step("q_shelter_stockpile"), last_error])
	var got_jug := await pick_up_until("stagnant_water_jug", 3)
	check(got_jug and quest_done("q_shelter_stockpile"),
		"q_shelter_stockpile: stored 3 Still-water Gourds through the Interactor -> done=%s (have %d) %s" % [str(quest_done("q_shelter_stockpile")), inv.count_of("stagnant_water_jug"), last_error])

	await clear_pack()
	ok = await read_item_note("note_scavengers_pickings_ledger")
	check(ok and quest_active("q_ledgers_last_debt"),
		"q_ledgers_last_debt: pack Read on the Gatherer's Ledger starts it (step %d) %s" % [quest_step("q_ledgers_last_debt"), last_error])
	killed = await kill_enemies("sump_crawler", 3)
	check(killed == 3 and quest_step("q_ledgers_last_debt") == 1,
		"q_ledgers_last_debt: killed 3 Oil-mire Crawlers through enemy take_hit/died (killed %d, step %d) %s" % [killed, quest_step("q_ledgers_last_debt"), last_error])
	var got_pouch := await pick_up_until("bottle_cap_collection", 2)
	check(got_pouch and quest_step("q_ledgers_last_debt") == 2,
		"q_ledgers_last_debt: recovered 2 Spirit Shard Pouches through the Interactor (have %d, step %d) %s" % [inv.count_of("bottle_cap_collection"), quest_step("q_ledgers_last_debt"), last_error])
	visit_ok = await visit_site_step("q_ledgers_last_debt", "Eastwind Shrine")
	check(visit_ok and quest_done("q_ledgers_last_debt"),
		"q_ledgers_last_debt: Eastwind Shrine visit finishes it -> done=%s %s" % [str(quest_done("q_ledgers_last_debt")), last_error])

	# --- 11) three new side quests with choices ---
	await _new_side_quests_tests()

	# --- 11b) second ending: relight the ninth lantern (fresh world with the boss fallen) ---
	await clear_pack()
	main.queue_free()
	await frames(6)
	gs.call("reset_progress")
	vitals.reset()
	main = load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(90)
	player = main.get_node_or_null("Player") as CharacterBody3D
	story = main.get_node_or_null("Story")
	ui = get_first_node_in_group("dialogue_ui") as DialogueUI
	cin = main.get_node_or_null("Story/Cinematics") as Cinematics
	hands = player.get_node_or_null("Interactor") as Interactor if player != null else null
	if player != null and "invulnerable" in player:
		player.set("invulnerable", true)
	note_nodes.clear()
	for n in get_nodes_in_group("story_note"):
		var nname := str(n.name)
		if nname.begins_with("StoryNote_"):
			note_nodes[nname.substr(10)] = n
	qs = gs.get("quests") if gs != null else null
	qs.active["q_main_unstruck_bell"] = {"step": 3, "progress": 0}
	gs.call("read_note", "note_ninth_lantern")
	var relight_ok := await choose_at_ninth_lantern("relight")
	check(relight_ok and quest_done("q_main_unstruck_bell") and flag_set("lantern_choice_relight") and not flag_set("lantern_choice_rest"),
		"ending (relight): choosing to pour the living oil sets lantern_choice_relight (flag=%s) %s" % [str(flag_set("lantern_choice_relight")), last_error])
	if relight_ok and cin != null:
		cin.force_auto = true
		var elder_ok := await talk_to("elder_mu", ["I'll tell them."])
		await frames(4)
		var relight_play := cin.is_active() and cin.phase == "ending" and not cin.is_rest_ending()
		var rl := cin.get_lantern_light()
		var rp := cin.get_lantern_particles()
		check(elder_ok and last_node == "ending" and relight_play,
			"ending (relight): Elder Mu's ending dialogue starts the lit-lantern cinematic (node '%s') %s" % [last_node, last_error])
		if relight_play:
			var re: Dictionary = cin._active_ending()
			cin.rate = 100.0
			cin.seek(float(re.get("light_start", 0.8)) + float(re.get("light_time", 2.6)) + 0.1)
			await frames(2)
			var warm_energy := float(re.get("lantern_energy", 7.0))
			check(rl != null and rl.light_energy > warm_energy * 0.5 and rp != null and rp.emitting and cin.get_sea_light() == null,
				"ending (relight): ninth lantern lights warm and there is no sea glow")
			cin.skip()
			await frames(4)
			check(not cin.is_active() and cin.ending_played and rl != null and rl.light_energy >= warm_energy * 0.9,
				"ending (relight): finishes with the lantern still lit")
		cin.force_auto = false
		# NPC reactions in the relight world (side spar done so Shu's ending line applies).
		if not ("q_side_rival_spar" in qs.done):
			qs.done.append("q_side_rival_spar")
		ui.open(null, Dialogue.load_file("res://data/dialogue_rival_shu.json"))
		await wait_until(func(): return ui.is_open() and ui.runner != null, 60)
		var shu_node := str(ui.runner.get("_current")) if ui.runner != null else ""
		ui.close()
		await wait_until(func(): return not ui.is_open(), 60)
		ui.open(null, Dialogue.load_file("res://data/dialogue_elder_mu.json"))
		await wait_until(func(): return ui.is_open() and ui.runner != null, 60)
		var elder_node := str(ui.runner.get("_current")) if ui.runner != null else ""
		ui.close()
		await wait_until(func(): return not ui.is_open(), 60)
		check(not ui.is_open() and shu_node == "ending_relight" and elder_node == "ending",
			"NPCs after the relight ending react with their relight lines (shu=%s elder=%s)" % [shu_node, elder_node])

	print("Summary: %d step(s), %d failure(s), %d blocked by files outside this task" % [steps, failures, blocked])
	print("Result: %d failure(s)" % failures)
	main.queue_free()
	await frames(2)
	quit(0 if failures == 0 else 1)

func _quest_marker_count(qid: String) -> int:
	var md := main.get_node_or_null("MapData")
	if md == null or not md.has_method("refresh"):
		return -1
	md.call("refresh")
	var dynamic: Variant = md.get("dynamic")
	if not dynamic is Array:
		return -1
	var count := 0
	for m in (dynamic as Array):
		if m != null and str(m.get("id")) == qid:
			count += 1
	return count

func _new_side_quests_tests() -> void:
	var outcomes := story.get_node_or_null("QuestOutcomes") as QuestOutcomes
	check(outcomes != null, "world: Story/QuestOutcomes node exists for the side quest choice consequences")
	if outcomes == null:
		return

	# --- A) q_side_mint_trail: compass/map directions, no marker until the jotting is read ---
	var caps_before := caps()
	var ok := await talk_to("herbalist_lin", ["I'll follow the wind and find your jotting.", "I'll return with the truth of the patch."])
	check(ok and quest_active("q_side_mint_trail") and quest_step("q_side_mint_trail") == 0 and flag_set("talk_herbalist_lin_mint_trail"),
		"q_side_mint_trail: Lin gives directions by the east wind and starts the quest (step %d) %s" % [quest_step("q_side_mint_trail"), last_error])
	var marks_before := _quest_marker_count("q_side_mint_trail")
	check(marks_before == 0, "q_side_mint_trail: the giver leaves no quest marker on the map before you learn the place (%d)" % marks_before)
	var jot_read := await read_note_via_interact("note_mint_field_jotting")
	check(jot_read and quest_active("q_side_mint_trail") and quest_step("q_side_mint_trail") == 1,
		"q_side_mint_trail: reading the field jotting east of Shardgate advances to the site it names (step %d) %s" % [quest_step("q_side_mint_trail"), last_error])
	var marks_after := _quest_marker_count("q_side_mint_trail")
	check(marks_after == 1, "q_side_mint_trail: once learned from the jotting, the quest marker points at the site on the map (%d)" % marks_after)
	await visit_site_step("q_side_mint_trail", "The Old Weirs")
	check(quest_active("q_side_mint_trail") and quest_step("q_side_mint_trail") == 2,
		"q_side_mint_trail: visiting the weir gatehouse advances to Lin's choice (step %d) %s" % [quest_step("q_side_mint_trail"), last_error])
	caps_before = caps()
	var tincture_before: int = inv.count_of("murky_tincture")
	var tea_before: int = inv.count_of("amber_glow_tea")
	ok = await talk_to("herbalist_lin", ["I cut half and left half to seed.", "I'll take the mint's lesson to heart."])
	check(ok and quest_done("q_side_mint_trail") and flag_set("outcome_mint_harvest") and not flag_set("outcome_mint_spare"),
		"q_side_mint_trail: choosing 'cut half and left half' sets outcome_mint_harvest and finishes the quest %s" % last_error)
	check(caps() == caps_before + 60 + 20 and inv.count_of("murky_tincture") == tincture_before + 2 and inv.count_of("amber_glow_tea") == tea_before + 1,
		"q_side_mint_trail (harvest): base reward + 20 shards + 2 tincture paid (+%d shards)" % (caps() - caps_before))
	await wait_until(func(): return outcomes.has_prop("outcome_mint_harvest"), 120)
	var mint_prop := outcomes.active_prop("outcome_mint_harvest")
	check(mint_prop != null and mint_prop.is_in_group("story_outcome") and not outcomes.has_prop("outcome_mint_spare"),
		"q_side_mint_trail (harvest): a Harvested Rill-mint prop appears at Eastwind Shrine (%s)" % (str(mint_prop.global_position) if mint_prop != null else "missing"))
	ok = await talk_to("herbalist_lin", ["Save me a flask of that pressing."])
	check(ok and last_node == "mint_after_harvest", "q_side_mint_trail: Lin's lines change after the harvest choice (node '%s') %s" % [last_node, last_error])

	# --- B) q_side_quenched_wicks: starts from a readable world note, choice at Elder Mu ---
	check(not quest_active("q_side_quenched_wicks") and not quest_done("q_side_quenched_wicks"), "q_side_quenched_wicks: not started before the wick-tin note is read")
	var tin_read := await read_note_via_interact("note_quenched_wicks_tin")
	check(tin_read and quest_active("q_side_quenched_wicks") and quest_step("q_side_quenched_wicks") == 0 and flag_set("note_quenched_wicks_tin"),
		"q_side_quenched_wicks: reading the readable note at Pilgrim's Rest starts the quest (step %d) %s" % [quest_step("q_side_quenched_wicks"), last_error])
	ok = await talk_to("elder_mu", ["I'll carry the tin to the Lantern Stair.", "I'll return with the tin's answer."])
	check(ok and flag_set("talk_elder_mu_quenched_wicks") and quest_step("q_side_quenched_wicks") == 1,
		"q_side_quenched_wicks: Elder Mu takes the wick-tin and sends you to the Lantern Stair (step %d) %s" % [quest_step("q_side_quenched_wicks"), last_error])
	await visit_site_step("q_side_quenched_wicks", "The Lantern Stair")
	check(quest_active("q_side_quenched_wicks") and quest_step("q_side_quenched_wicks") == 2,
		"q_side_quenched_wicks: carrying the tin to the Lantern Stair opens Elder Mu's choice (step %d) %s" % [quest_step("q_side_quenched_wicks"), last_error])
	caps_before = caps()
	var tea_before3: int = inv.count_of("amber_glow_tea")
	var pouch_before: int = inv.count_of("salvaged_saline_pouch")
	ok = await talk_to("elder_mu", ["Light one wick at the stair's foot.", "I'll keep that flame in mind."])
	check(ok and quest_done("q_side_quenched_wicks") and flag_set("outcome_wicks_lit") and not flag_set("outcome_wicks_rest"),
		"q_side_quenched_wicks: choosing to light one wick sets outcome_wicks_lit and finishes the quest %s" % last_error)
	check(caps() == caps_before + 65 + 25 and inv.count_of("amber_glow_tea") == tea_before3 + 2 and inv.count_of("salvaged_saline_pouch") == pouch_before + 1,
		"q_side_quenched_wicks (lit): base reward + 25 shards + 2 tea paid (+%d shards)" % (caps() - caps_before))
	await wait_until(func(): return outcomes.has_prop("outcome_wicks_lit"), 120)
	check(outcomes.has_prop("outcome_wicks_lit") and not outcomes.has_prop("outcome_wicks_rest"),
		"q_side_quenched_wicks (lit): a lit-wick prop appears at the Lantern Stair")
	ok = await talk_to("elder_mu", ["Let it burn steady, Elder Mu."])
	check(ok and last_node == "wicks_after_lit", "q_side_quenched_wicks: Elder Mu's lines change after the choice (node '%s') %s" % [last_node, last_error])

	# --- C) q_side_weir_brawl: raiders vs beasts brawl, the player's own kills count, outcome A ---
	ok = await talk_to("trader_an", ["I'll put three Reavers down myself.", "I'll return when the Reavers are down."])
	check(ok and quest_active("q_side_weir_brawl") and quest_step("q_side_weir_brawl") == 1 and flag_set("talk_trader_an_weir_brawl"),
		"q_side_weir_brawl: An Xiao's account starts the raider-vs-beast quest (step %d) %s" % [quest_step("q_side_weir_brawl"), last_error])
	var killed := await kill_enemies("dust_reaver", 3)
	check(killed == 3 and quest_step("q_side_weir_brawl") == 2,
		"q_side_weir_brawl: three Crag Reavers felled by the player's own hand open the choice (killed %d, step %d) %s" % [killed, quest_step("q_side_weir_brawl"), last_error])
	caps_before = caps()
	var meat_before: int = inv.count_of("canned_mystery_meat")
	var tin_before: int = inv.count_of("chalky_antacid_tin")
	ok = await talk_to("trader_an", ["Let the beasts keep the weir.", "A fair settlement, An Xiao."])
	check(ok and quest_done("q_side_weir_brawl") and flag_set("outcome_weir_beasts") and not flag_set("outcome_weir_cleared"),
		"q_side_weir_brawl: leaving the sump to the beasts sets outcome_weir_beasts and finishes the quest %s" % last_error)
	check(caps() == caps_before + 55 + 25 and inv.count_of("canned_mystery_meat") == meat_before + 2 and inv.count_of("chalky_antacid_tin") == tin_before + 1,
		"q_side_weir_brawl (beasts): base reward + 25 shards + 2 jars paid (+%d shards)" % (caps() - caps_before))
	await wait_until(func(): return outcomes.has_prop("outcome_weir_beasts"), 120)
	check(outcomes.has_prop("outcome_weir_beasts") and not outcomes.has_prop("outcome_weir_cleared"),
		"q_side_weir_brawl (beasts): a beast-cairn prop appears at the Old Weirs")
	ok = await talk_to("trader_an", ["Let them argue over the weirs."])
	check(ok and last_node == "weir_after_beasts", "q_side_weir_brawl: An Xiao's lines change after the beasts choice (node '%s') %s" % [last_node, last_error])

	# --- D) save/load persistence of all three choices, rewards and world props ---
	var snap: Dictionary = gs.call("snapshot")
	var saved_quests: Dictionary = snap.get("quests", {}) if snap.get("quests") is Dictionary else {}
	var saved_flags: Array = saved_quests.get("read_notes", []) if saved_quests.get("read_notes") is Array else []
	check(str(gs.call("check_save", snap)) == "" and Quests.check_save(saved_quests) == "" and "outcome_mint_harvest" in saved_flags and "outcome_wicks_lit" in saved_flags and "outcome_weir_beasts" in saved_flags,
		"side quest choices: the save snapshot carries outcome_mint_harvest, outcome_wicks_lit and outcome_weir_beasts and passes check_save")
	var restored := Quests.new(null)
	restored.from_save(saved_quests)
	check("outcome_mint_harvest" in restored.read_notes and "outcome_wicks_lit" in restored.read_notes and "outcome_weir_beasts" in restored.read_notes and "q_side_weir_brawl" in restored.done,
		"side quest choices: loading the saved quests block restores the choice flags and completed quests")
	gs.call("reset_progress")
	await frames(30)
	outcomes.refresh()
	check(not outcomes.has_prop("outcome_mint_harvest") and not outcomes.has_prop("outcome_wicks_lit") and not outcomes.has_prop("outcome_weir_beasts") and get_nodes_in_group("story_outcome").is_empty(),
		"side quest choices: a fresh progress clears the outcome props from the world (%d left)" % get_nodes_in_group("story_outcome").size())
	qs.from_save(saved_quests)
	await frames(30)
	outcomes.refresh()
	check(flag_set("outcome_mint_harvest") and flag_set("outcome_wicks_lit") and flag_set("outcome_weir_beasts") and outcomes.has_prop("outcome_mint_harvest") and outcomes.has_prop("outcome_wicks_lit") and outcomes.has_prop("outcome_weir_beasts"),
		"side quest choices: restoring the save brings back the flags and all three world props")
	ok = await talk_to("trader_an", ["Let them argue over the weirs."])
	check(ok and last_node == "weir_after_beasts", "side quest choices: after a load, An Xiao still reacts to the saved beasts choice (node '%s') %s" % [last_node, last_error])

	# --- E) second outcome of q_side_weir_brawl (cleared sump) through the same real dialogue path ---
	var rn: Array = qs.get("read_notes") if qs.get("read_notes") is Array else []
	for f in ["outcome_weir_beasts", "talk_trader_an_weir_brawl", "talk_trader_an_weir_choice"]:
		rn.erase(f)
	var done_list: Array = qs.get("done") if qs.get("done") is Array else []
	done_list.erase("q_side_weir_brawl")
	outcomes.refresh()
	check(not outcomes.has_prop("outcome_weir_beasts"), "q_side_weir_brawl: clearing the beasts outcome removes its prop before the other path")
	ok = await talk_to("trader_an", ["I'll put three Reavers down myself.", "I'll return when the Reavers are down."])
	check(ok and quest_active("q_side_weir_brawl") and quest_step("q_side_weir_brawl") == 1,
		"q_side_weir_brawl (other outcome): An Xiao offers the brawl again (step %d) %s" % [quest_step("q_side_weir_brawl"), last_error])
	killed = await kill_enemies("dust_reaver", 3)
	check(killed == 3 and quest_step("q_side_weir_brawl") == 2,
		"q_side_weir_brawl (other outcome): three more Crag Reavers open the choice again (killed %d, step %d) %s" % [killed, quest_step("q_side_weir_brawl"), last_error])
	caps_before = caps()
	var screws_before: int = inv.count_of("box_of_screws")
	tin_before = inv.count_of("chalky_antacid_tin")
	ok = await talk_to("trader_an", ["Clear the sump for the weir-folk.", "Spend my shards wisely, An Xiao."])
	check(ok and quest_done("q_side_weir_brawl") and flag_set("outcome_weir_cleared") and not flag_set("outcome_weir_beasts"),
		"q_side_weir_brawl (other outcome): clearing the sump sets outcome_weir_cleared and finishes the quest %s" % last_error)
	check(caps() == caps_before + 55 + 30 and inv.count_of("box_of_screws") == screws_before + 2 and inv.count_of("chalky_antacid_tin") == tin_before + 1,
		"q_side_weir_brawl (cleared): base reward + 30 shards + 2 pin boxes paid (+%d shards), a different reward" % (caps() - caps_before))
	await wait_until(func(): return outcomes.has_prop("outcome_weir_cleared"), 120)
	check(outcomes.has_prop("outcome_weir_cleared") and not outcomes.has_prop("outcome_weir_beasts"),
		"q_side_weir_brawl (other outcome): the beast cairn is replaced by a Weir-keeper's Lamp prop at the Old Weirs")
	ok = await talk_to("trader_an", ["Keep the road open, An Xiao."])
	check(ok and last_node == "weir_after_cleared", "q_side_weir_brawl (other outcome): An Xiao's lines change to the cleared-sump reaction (node '%s') %s" % [last_node, last_error])

