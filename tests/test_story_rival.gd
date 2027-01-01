extends SceneTree
## Story 004 tests: Pei Hanlu of Cranecliff Pavilion.
##   godot --headless --path . --script res://tests/test_story_rival.gd
## Data tests for lore, name_map and data/dialogue_pei_hanlu.json, then world tests with
## a stub enemy node exposing the enemies team's pei_hanlu API.

const MAIN_SCENE := "res://scenes/main.tscn"
const LORE_PATH := "res://data/lore.json"
const NAME_MAP_PATH := "res://data/name_map.json"
const DIALOGUE_PATH := "res://data/dialogue_pei_hanlu.json"
const ITEMS_PATH := "res://data/items.json"
const LANDMARKS_PATH := "res://data/landmarks.json"
const NOTES_PATH := "res://data/notes_story.json"
const DATA_DIR := "res://data"
const FLAG_SPARED := "pei_hanlu_spared"
const FLAG_TOKEN := "pei_hanlu_token_taken"
const FLAG_LOST := "pei_hanlu_lost_once"
const ITEM_TOKEN := "tarnished_brass_candlestick"
const YIELD_MARKER := "pei_hanlu@yield_reward"
const PLANNED_UID := "planned_pei_hanlu#0"
const SPAWN_DATA_PATH := "res://data/enemy_spawns.json"
const RIVAL_TYPE_PATH := "res://data/enemy_types/pei_hanlu.json"

var failures := 0
var main: Node3D
var story: Story
var rival: Rival
var ui: DialogueUI
var player: CharacterBody3D
var gs: Node
var qs: Variant
var inv: Node
var terrain: Terrain3D
var world_pei: Node3D
var duel_signal_count := 0
var near_pos := Vector3.ZERO

class StubPei extends Node3D:
	signal duel_started(enemy)
	signal duel_yielded(enemy)
	var enemy_id := "pei_hanlu"
	var spawn_uid := "planned_pei_hanlu#0"
	var duel_state := "waiting"
	var radius := 4.5
	var duel_calls := 0
	func _ready() -> void:
		if not is_in_group("enemy"):
			add_to_group("enemy")
	func is_waiting() -> bool:
		return duel_state == "waiting"
	func is_fighting() -> bool:
		return duel_state == "fighting"
	func is_yielded() -> bool:
		return duel_state == "yielded"
	func challenge_radius() -> float:
		return radius
	func start_duel() -> void:
		if duel_state != "waiting":
			return
		duel_state = "fighting"
		duel_calls += 1
		duel_started.emit(self)
	func break_off() -> void:
		if duel_state == "fighting":
			duel_state = "waiting"
	func yield_duel() -> void:
		duel_state = "yielded"
		duel_yielded.emit(self)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _keep_player_safe() -> void:
	if player != null and is_instance_valid(player) and "invulnerable" in player:
		player.set("invulnerable", true)

func frames(count: int) -> void:
	for i in count:
		_keep_player_safe()
		await physics_frame
		await process_frame
		_keep_player_safe()

func _initialize() -> void:
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("story rival test suite timed out")
		quit(1)
	)

func _load_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		check(false, "%s exists" % path)
		return null
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed == null:
		check(false, "%s parses as JSON" % path)
	return parsed

func _is_str(v: Variant) -> bool:
	return v is String and not (v as String).strip_edges().is_empty()

func _tap_action(action: String, pressed: bool) -> void:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = pressed
	Input.parse_input_event(e)
	Input.flush_buffered_events()

func _press_interact() -> void:
	_tap_action("interact", true)
	await frames(2)
	_tap_action("interact", false)
	await frames(2)

func _collect_strings(v: Variant, out: Array) -> void:
	if v is Dictionary:
		for k in (v as Dictionary).keys():
			_collect_strings((v as Dictionary)[k], out)
	elif v is Array:
		for e in (v as Array):
			_collect_strings(e, out)
	elif v is String:
		out.append(str(v))

func _prose_from_dialogue(d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var nodes_v: Variant = d.get("nodes", {})
	if nodes_v is Dictionary:
		for nid in (nodes_v as Dictionary).keys():
			var node: Variant = (nodes_v as Dictionary)[nid]
			if not node is Dictionary:
				continue
			var lines_v: Variant = (node as Dictionary).get("lines", [])
			if lines_v is Array:
				for ln in (lines_v as Array):
					if ln is Dictionary and _is_str((ln as Dictionary).get("text", "")):
						out.append(str((ln as Dictionary).text).strip_edges())
			var cs: Variant = (node as Dictionary).get("choices", [])
			if cs is Array:
				for ch in (cs as Array):
					if ch is Dictionary and _is_str((ch as Dictionary).get("text", "")):
						out.append(str((ch as Dictionary).text).strip_edges())
	var notes_v: Variant = d.get("notes", [])
	if notes_v is Array:
		for n in (notes_v as Array):
			if not n is Dictionary:
				continue
			for k in ["title", "text"]:
				if _is_str((n as Dictionary).get(k, "")):
					out.append(str((n as Dictionary)[k]).strip_edges())
	return out

func _check_cond_nouns(cond: Variant, where: String) -> void:
	if cond is Dictionary:
		for key in (cond as Dictionary).keys():
			if not str(key) in ["flag", "not_flag", "quest_active", "quest_done", "quest_not_started", "step", "has_item"]:
				check(false, "%s: unknown condition key %s" % [where, str(key)])

func _data_tests() -> void:
	var lore: Variant = _load_json(LORE_PATH)
	var nm: Variant = _load_json(NAME_MAP_PATH)
	var items: Variant = _load_json(ITEMS_PATH)
	var landmarks: Variant = _load_json(LANDMARKS_PATH)
	var notes_story: Variant = _load_json(NOTES_PATH)
	if not (lore is Dictionary and nm is Dictionary and items is Array and landmarks is Dictionary and notes_story is Array):
		check(false, "lore, name_map, items, landmarks and notes_story parse with expected types")
		return

	# AC-1: lore has Pei Hanlu (history, why they wait, tie to Hall and player)
	var rv: Variant = (lore as Dictionary).get("rival", null)
	var r: Dictionary = rv if rv is Dictionary else {}
	check(not r.is_empty(), "lore.json has a rival entry for Pei Hanlu")
	check(str(r.get("id", "")) == "pei_hanlu" and str(r.get("name", "")) == "Pei Hanlu", "lore rival is pei_hanlu / Pei Hanlu")
	check(str(r.get("faction", "")) == "cranecliff_pavilion", "lore rival belongs to cranecliff_pavilion")
	check(_is_str(r.get("history", "")) and str(r.history.to_lower()).contains("cranecliff") and str(r.history.to_lower()).contains("lantern hall"), "lore rival history ties Cranecliff Pavilion to the Lantern Hall")
	check(_is_str(r.get("why_they_wait", "")) and str(r.why_they_wait.to_lower()).contains("outer path") and str(r.why_they_wait.to_lower()).contains("bout"), "lore rival says why they wait on the outer path for a bout")
	check(_is_str(r.get("tie_to_hall", "")) and str(r.tie_to_hall.to_lower()).contains("hall") and str(r.tie_to_hall.to_lower()).contains("long night"), "lore rival ties them to the Hall on the Long Night")
	check(_is_str(r.get("tie_to_player", "")) and str(r.tie_to_player.to_lower()).contains("you") and str(r.tie_to_player.to_lower()).contains("carrier"), "lore rival ties them to the player as the Hall's oil-carrier")
	check(_is_str(r.get("voice", "")), "lore rival has a voice note")
	var rival_prose := ""
	for k in ["role", "history", "why_they_wait", "tie_to_hall", "tie_to_player", "voice"]:
		rival_prose += " " + str(r.get(k, "")).to_lower()
	var gendered := false
	for w in [" he ", " she ", " his ", " her ", " him ", " himself ", " herself "]:
		if rival_prose.find(w) != -1:
			gendered = true
	check(not gendered, "lore rival uses they/them throughout")

	var nm_en: Variant = (nm as Dictionary).get("enemies", {})
	var nm_pei: Variant = (nm_en as Dictionary).get("pei_hanlu", null) if nm_en is Dictionary else null
	var pn: Dictionary = nm_pei if nm_pei is Dictionary else {}
	check(str(pn.get("name", "")) == "Pei Hanlu" and _is_str(pn.get("description", "")), "name_map enemies lists Pei Hanlu with a display name and description")

	var item_ids := {}
	for it in (items as Array):
		if it is Dictionary and it.get("id") is String:
			item_ids[str(it.id)] = true
	check(item_ids.has(ITEM_TOKEN), "token item id %s exists in items.json" % ITEM_TOKEN)

	var site_names := {}
	var sites_v: Variant = (landmarks as Dictionary).get("sites", [])
	if sites_v is Array:
		for s in (sites_v as Array):
			if s is Dictionary and s.get("name") is String:
				site_names[str(s.name)] = true

	# AC-2 / AC-3 / AC-4 / AC-5: dialogue data
	var dv: Variant = _load_json(DIALOGUE_PATH)
	var d: Dictionary = dv if dv is Dictionary else {}
	check(not d.is_empty(), "dialogue_pei_hanlu.json parses")
	var errors := Dialogue.validate(d)
	check(errors.is_empty(), "dialogue_pei_hanlu.json passes Dialogue.validate (%s)" % "; ".join(errors))
	check(str(d.get("npc", "")) == "pei_hanlu" and str(d.get("name", "")) == "Pei Hanlu", "dialogue npc is pei_hanlu / Pei Hanlu")
	var nodes_v: Variant = d.get("nodes", {})
	var nodes: Dictionary = nodes_v if nodes_v is Dictionary else {}
	for nid in ["hail", "hail_return", "why_wait", "accept", "yield_choice", "spared", "token_taken", "after_spare", "after_token"]:
		check(nodes.has(nid), "dialogue has node %s" % nid)

	# start entries pick outcome / return / first-meeting nodes by saved flags
	var start_nodes := {}
	var start_ok := true
	var entries_v: Variant = d.get("start", [])
	if entries_v is Array:
		for entry in (entries_v as Array):
			if not entry is Dictionary:
				start_ok = false
				continue
			var cond: Variant = (entry as Dictionary).get("if", {})
			_check_cond_nouns(cond, "start")
			if cond is Dictionary and cond.has("flag") and cond.size() == 1:
				start_nodes[str(cond.flag)] = str((entry as Dictionary).get("node", ""))
	check(start_ok and str(start_nodes.get(FLAG_SPARED, "")) == "after_spare", "start uses spared flag to enter after_spare")
	check(str(start_nodes.get(FLAG_TOKEN, "")) == "after_token", "start uses token flag to enter after_token")
	check(str(start_nodes.get(FLAG_LOST, "")) == "hail_return", "start uses lost/fled flag to enter hail_return")

	# hail and hail_return offer accept or walk away, with different opening lines
	var hail: Dictionary = nodes.get("hail", {}) if nodes.get("hail") is Dictionary else {}
	var hail_ret: Dictionary = nodes.get("hail_return", {}) if nodes.get("hail_return") is Dictionary else {}
	var hail_lines: Array = hail.get("lines", []) if hail.get("lines") is Array else []
	var ret_lines: Array = hail_ret.get("lines", []) if hail_ret.get("lines") is Array else []
	var hail_first := str((hail_lines[0] as Dictionary).get("text", "")) if not hail_lines.is_empty() and hail_lines[0] is Dictionary else ""
	var ret_first := str((ret_lines[0] as Dictionary).get("text", "")) if not ret_lines.is_empty() and ret_lines[0] is Dictionary else ""
	check(hail_first != "" and ret_first != "" and hail_first != ret_first, "hail_return speaks differently on return after losing or fleeing")
	check(ret_first.to_lower().contains("broke off") or ret_first.to_lower().contains("came back"), "hail_return refers to the broken-off bout")
	for pair in [["hail", hail], ["hail_return", hail_ret]]:
		var n: Dictionary = pair[1]
		var cs: Array = n.get("choices", []) if n.get("choices") is Array else []
		var has_accept := false
		var has_walk := false
		for c in cs:
			if c is Dictionary:
				var effs: Array = c.get("do", []) if c.get("do") is Array else []
				var this_accept := false
				for eff in effs:
					if eff is Dictionary and str(eff.get("flag", "")) == "pei_hanlu_duel_accept":
						this_accept = true
				if this_accept:
					has_accept = true
				elif c.get("next", null) == null:
					has_walk = true
				_check_cond_nouns(c.get("if", {}), "node %s choice" % str(pair[0]))
		check(has_accept and has_walk, "%s offers accepting the duel and walking away" % str(pair[0]))

	# yield choice: spare or take the Pavilion token (existing item)
	var yc: Dictionary = nodes.get("yield_choice", {}) if nodes.get("yield_choice") is Dictionary else {}
	var ycs: Array = yc.get("choices", []) if yc.get("choices") is Array else []
	check(ycs.size() == 2, "yield_choice offers exactly two choices (%d)" % ycs.size())
	var spare_ok := false
	var token_ok := false
	for c in ycs:
		if not c is Dictionary:
			continue
		var effs: Array = c.get("do", []) if c.get("do") is Array else []
		var flags: Array = []
		var gifts: Array = []
		for eff in effs:
			if eff is Dictionary:
				if eff.has("flag"):
					flags.append(str(eff.flag))
				if eff.has("give") and eff.give is Array:
					gifts.append(eff.give)
		if FLAG_SPARED in flags and str(c.get("next", "")) == "spared":
			spare_ok = true
		if FLAG_TOKEN in flags and str(c.get("next", "")) == "token_taken":
			var gave_item := false
			for g in gifts:
				if (g as Array).size() >= 1 and str((g as Array)[0]) == ITEM_TOKEN and str((g as Array)[0]) in item_ids:
					gave_item = true
			token_ok = gave_item
	check(spare_ok, "yield_choice can spare Pei Hanlu (flag %s -> spared)" % FLAG_SPARED)
	check(token_ok, "yield_choice can take the Pavilion token (flag %s + existing item %s)" % [FLAG_TOKEN, ITEM_TOKEN])

	# challenge notes at two named sites
	var notes_v: Variant = d.get("notes", [])
	var challenge_notes: Array = []
	var outcome_notes: Array = []
	if notes_v is Array:
		for n in (notes_v as Array):
			if not n is Dictionary:
				continue
			var site := str((n as Dictionary).get("site", ""))
			if site != "":
				challenge_notes.append(n)
			else:
				outcome_notes.append(n)
	check(challenge_notes.size() >= 2, "dialogue has at least two challenge notes at named sites (%d)" % challenge_notes.size())
	var note_ids_seen := {}
	var site_ok := true
	for n in challenge_notes:
		var nd := n as Dictionary
		var nid := str(nd.get("id", ""))
		check(_is_str(nid) and _is_str(nd.get("title", "")) and _is_str(nd.get("text", "")), "challenge note %s has id, title and text" % nid)
		if not site_names.has(str(nd.get("site", ""))):
			site_ok = false
		if note_ids_seen.has(nid):
			site_ok = false
		note_ids_seen[nid] = true
	check(site_ok, "each challenge note names a landmarks site and has a unique id")
	check(outcome_notes.size() >= 2, "dialogue has outcome notes for spare and token (%d)" % outcome_notes.size())

	# every node reachable ignoring conditions
	var reachable := {}
	var queue: Array[String] = []
	queue.append("yield_choice")
	reachable["yield_choice"] = true
	var entries_check: Variant = d.get("start", [])
	if entries_check is Array:
		for entry in (entries_check as Array):
			if entry is Dictionary and nodes.has(str(entry.get("node", ""))):
				var nid0 := str(entry.node)
				if not reachable.has(nid0):
					reachable[nid0] = true
					queue.append(nid0)
	while not queue.is_empty():
		var cur: String = queue.pop_front()
		var node: Dictionary = nodes.get(cur, {}) if nodes.get(cur) is Dictionary else {}
		var cs2: Array = node.get("choices", []) if node.get("choices") is Array else []
		for c in cs2:
			if c is Dictionary and c.get("next") is String and nodes.has(str(c.next)):
				var nx := str(c.next)
				if not reachable.has(nx):
					reachable[nx] = true
					queue.append(nx)
	var unreachable: Array[String] = []
	for nid in nodes.keys():
		if not reachable.has(str(nid)):
			unreachable.append(str(nid))
	check(unreachable.is_empty(), "every dialogue node is reachable (%s)" % str(unreachable))

	# AC-5: all prose is new and used exactly once across data/
	var all_data_strings: Array = []
	var dir := DirAccess.open(DATA_DIR)
	if dir != null:
		var files := dir.get_files()
		files.sort()
		for f in files:
			if not f.ends_with(".json"):
				continue
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("%s/%s" % [DATA_DIR, f]))
			if parsed != null:
				_collect_strings(parsed, all_data_strings)
	var counts := {}
	for s in all_data_strings:
		var key := str(s).strip_edges()
		counts[key] = int(counts.get(key, 0)) + 1
	var our_prose: Array[String] = []
	our_prose.append_array(_prose_from_dialogue(d))
	for k in ["role", "history", "why_they_wait", "tie_to_hall", "tie_to_player", "voice"]:
		if _is_str(r.get(k, "")):
			our_prose.append(str(r[k]).strip_edges())
	if _is_str(pn.get("description", "")):
		our_prose.append(str(pn.description).strip_edges())
	var dups: Array[String] = []
	var reused: Array[String] = []
	var seen_ours := {}
	for s in our_prose:
		if s == "":
			continue
		if seen_ours.has(s):
			dups.append(s)
		seen_ours[s] = true
		if int(counts.get(s, 0)) != 1:
			reused.append(s)
	check(dups.is_empty(), "no new prose line is repeated within our own text (%d)" % dups.size())
	check(reused.is_empty(), "every new prose line appears exactly once across data/ (%d reused%s)" % [reused.size(), (": " + str(reused.slice(0, 2))) if not reused.is_empty() else ""])
	var total_new := 0
	for s in our_prose:
		if s != "":
			total_new += 1
	check(total_new >= 30, "dialogue, notes and lore add substantial new prose (%d strings)" % total_new)

func _wait_frames_until(cond: Callable, max_frames := 60) -> bool:
	for i in max_frames:
		if bool(cond.call()):
			return true
		await frames(1)
	return bool(cond.call())

func _open_world(pre_enemy: Node3D = null) -> void:
	main = load(MAIN_SCENE).instantiate() as Node3D
	if pre_enemy != null:
		main.add_child(pre_enemy)
	root.add_child(main)
	current_scene = main
	await frames(90)
	story = main.get_node_or_null("Story") as Story
	rival = main.get_node_or_null("Story/Rival") as Rival
	ui = get_first_node_in_group("dialogue_ui") as DialogueUI
	player = main.get_node_or_null("Player") as CharacterBody3D
	terrain = main.get_node_or_null("Terrain") as Terrain3D
	if player != null:
		if "invulnerable" in player:
			player.set("invulnerable", true)
		var it := player.get_node_or_null("Interactor")
		if it != null:
			it.set_process(false)
			it.set_physics_process(false)
			if "target" in it:
				it.set("target", null)

func _close_world() -> void:
	if main != null and is_instance_valid(main):
		main.queue_free()
	main = null
	await frames(6)

func _ground_at(x: float, z: float) -> float:
	if terrain != null and terrain.data != null:
		return terrain.data.get_height(Vector3(x, 0.0, z))
	return 0.0

func _place_player_now(pos: Vector3) -> void:
	player.global_position = pos
	player.velocity = Vector3.ZERO
	var it := player.get_node_or_null("Interactor")
	if it != null and "target" in it:
		it.set("target", null)
	_keep_player_safe()

func _move_player_to(pos: Vector3) -> void:
	_place_player_now(pos)
	await frames(3)

func _is_stub_node(n: Node) -> bool:
	return n is StubPei

func _real_pei() -> Node3D:
	for n in get_nodes_in_group("enemy"):
		if not n is Node3D or _is_stub_node(n):
			continue
		if str(n.get("enemy_id")) == "pei_hanlu":
			return n as Node3D
	return null

func _attach_stub(state_name: String, at: Vector3, node_name: String) -> StubPei:
	var s := StubPei.new()
	s.name = node_name
	s.duel_state = state_name
	main.add_child(s)
	s.global_position = at
	await frames(4)
	return s

func _track_duel(enemy: Node3D) -> void:
	duel_signal_count = 0
	if enemy != null and enemy.has_signal("duel_started") and not enemy.is_connected("duel_started", _on_duel_signal):
		enemy.connect("duel_started", _on_duel_signal)

func _on_duel_signal(_enemy_node: Variant = null) -> void:
	duel_signal_count += 1

func _is_fighting(enemy: Node3D) -> bool:
	return enemy != null and enemy.has_method("is_fighting") and bool(enemy.call("is_fighting"))

func _is_waiting(enemy: Node3D) -> bool:
	return enemy != null and enemy.has_method("is_waiting") and bool(enemy.call("is_waiting"))

func _m(real: bool, text: String) -> String:
	return text if real else "stub path: " + text

func _break_off(enemy: Node3D, real: bool) -> void:
	if not real and enemy is StubPei:
		(enemy as StubPei).break_off()
		await frames(3)
		return
	var dir := Vector3(-enemy.global_position.x, 0.0, -enemy.global_position.z)
	if dir.length() < 0.5:
		dir = Vector3(0.0, 0.0, -1.0)
	dir = dir.normalized()
	var back := float(enemy.call("reset_distance")) + 6.0
	var far := enemy.global_position + dir * back
	far.x = clampf(far.x, -56.0, 56.0)
	far.z = clampf(far.z, -56.0, 56.0)
	far.y = _ground_at(far.x, far.z)
	await _move_player_to(far)
	await _wait_frames_until(func(): return not _is_fighting(enemy) and rival.enemy_state() == "waiting", 180)

func _force_yield(enemy: Node3D, real: bool) -> void:
	if not real and enemy is StubPei:
		(enemy as StubPei).yield_duel()
	else:
		var hp := float(enemy.get("health"))
		enemy.call("take_hit", hp + 50.0, player.global_position)
	await frames(3)

func _close_dialogue_ui() -> void:
	ui.close()
	await frames(2)

func _world_tests() -> void:
	gs = Game.state()
	inv = Game.inventory()
	if gs != null and gs.has_method("reset_progress"):
		gs.call("reset_progress")
	inv.clear()
	Game.vitals().reset()

	# --- Path 1: no real Pei Hanlu in the world (the planned spawn is hidden through
	#     the backend killed list, the same check Spawner.make_enemy does), so the
	#     stub enemy stands in for the enemies branch.
	var killed: Variant = gs.get("killed") if gs != null else null
	if killed is Array and not (PLANNED_UID in (killed as Array)):
		(killed as Array).append(PLANNED_UID)
	await _open_world()
	qs = gs.get("quests") if gs != null else null
	check(story != null and rival != null and ui != null and player != null and qs != null, "world has Story, Story/Rival, DialogueUI, Player and quest log")
	if rival == null or ui == null or player == null or qs == null:
		return
	check(_real_pei() == null, "world without the planned spawn has no real pei_hanlu")

	# no enemy yet: safe, silent, and no extra NPC / story notes
	check(rival.enemy_state() == "none" and not rival.talk_available(), "without the Pei Hanlu enemy node, rival is silent and safe")
	check(get_nodes_in_group("npc").size() == 4, "dialogue_pei_hanlu.json does not spawn a duplicate story NPC (%d NPCs)" % get_nodes_in_group("npc").size())
	var expected_story_notes: int = 0
	var ns: Variant = _load_json(NOTES_PATH)
	if ns is Array:
		expected_story_notes = (ns as Array).size()
	var story_note_count := 0
	for n in get_nodes_in_group("story_note"):
		if str(n.name).begins_with("StoryNote_"):
			story_note_count += 1
	check(story_note_count == expected_story_notes, "story note count is untouched (%d/%d)" % [story_note_count, expected_story_notes])

	# AC-1: no Pei Hanlu enemy yet -> challenge notes do not spawn
	var start_pos := player.global_position
	check(rival.challenge_note_ids().is_empty() and get_nodes_in_group("rival_note").is_empty(), "challenge notes do not spawn before a Pei Hanlu enemy exists (%d notes)" % get_nodes_in_group("rival_note").size())
	var other := StubPei.new()
	other.name = "OtherEnemy"
	other.enemy_id = "mist_wolf"
	other.spawn_uid = "mist_wolf#0"
	main.add_child(other)
	other.global_position = Vector3(start_pos.x + 20.0, _ground_at(start_pos.x + 20.0, start_pos.z), start_pos.z)
	await frames(4)
	check(rival.challenge_note_ids().is_empty() and get_nodes_in_group("rival_note").is_empty(), "another enemy in group enemy does not spawn Pei Hanlu's challenge notes")
	other.queue_free()
	await frames(3)
	var near_x := start_pos.x + 20.0
	near_pos = Vector3(near_x, _ground_at(near_x, start_pos.z), start_pos.z)

	# AC-2 (stub side): a stub spawned during the world build, before Story/Rival first
	# look at the tree, is found; then the whole duel flow runs against it.
	await _close_world()
	var pre_stub := StubPei.new()
	pre_stub.name = "StubPei"
	pre_stub.position = near_pos
	await _open_world(pre_stub)
	qs = gs.get("quests") if gs != null else null
	if story == null or rival == null or ui == null or player == null or qs == null:
		check(false, "stub world has Story, Story/Rival, DialogueUI, Player and quest log")
		return
	await frames(4)
	await _run_duel_flow(false, pre_stub)

	# --- Path 2: the real Pei Hanlu spawned by the world (data/enemy_spawns.json)
	await _close_world()
	if not FileAccess.file_exists(RIVAL_TYPE_PATH):
		print("SKIP real enemy: duel code not present")
		return
	if gs.has_method("reset_progress"):
		gs.call("reset_progress")
	inv.clear()
	Game.vitals().reset()
	await _open_world()
	qs = gs.get("quests") if gs != null else null
	if story == null or rival == null or ui == null or player == null or qs == null:
		check(false, "real world has Story, Story/Rival, DialogueUI, Player and quest log")
		return
	start_pos = player.global_position
	_real_spawn_checks(start_pos)
	if world_pei == null:
		return
	await _run_duel_flow(true, world_pei)

func _real_spawn_checks(start_pos: Vector3) -> void:
	world_pei = _real_pei()
	check(world_pei != null, "world spawns a real Pei Hanlu enemy")
	if world_pei == null:
		return
	var real_nodes := 0
	for n in get_nodes_in_group("enemy"):
		if not n is Node3D or _is_stub_node(n):
			continue
		if str(n.get("enemy_id")) == "pei_hanlu":
			real_nodes += 1
	check(real_nodes == 1, "exactly one real Pei Hanlu is spawned by the world (%d)" % real_nodes)
	var spawn_data: Variant = _load_json(SPAWN_DATA_PATH)
	var entry: Dictionary = {}
	var rules: Dictionary = {}
	if spawn_data is Dictionary:
		var rv: Variant = (spawn_data as Dictionary).get("rules", {})
		if rv is Dictionary:
			rules = rv
		var sv: Variant = (spawn_data as Dictionary).get("spawns", [])
		if sv is Array:
			for s in (sv as Array):
				if s is Dictionary and str((s as Dictionary).get("enemy", "")) == "pei_hanlu":
					entry = s
	check(not entry.is_empty() and int(entry.get("count", 0)) == 1, "data/enemy_spawns.json plans one pei_hanlu spawn")
	check(world_pei.is_in_group("enemy") and str(world_pei.get("enemy_id")) == "pei_hanlu" and str(world_pei.get("spawn_uid")) == PLANNED_UID, "real Pei Hanlu is in group enemy with enemy_id pei_hanlu and spawn_uid %s" % PLANNED_UID)
	var api_ok := world_pei.has_signal("duel_started") and world_pei.has_signal("duel_yielded")
	for m in ["is_waiting", "is_fighting", "is_yielded", "start_duel", "challenge_radius"]:
		api_ok = api_ok and world_pei.has_method(m)
	check(api_ok, "real Pei Hanlu exposes the agreed duel interface (signals duel_started/duel_yielded and is_waiting/is_fighting/is_yielded/start_duel/challenge_radius)")
	check(bool(world_pei.call("is_waiting")) and not bool(world_pei.call("is_fighting")) and not bool(world_pei.call("is_yielded")), "real Pei Hanlu starts the duel waiting")
	check(str(world_pei.get("state")) == "idle", "real Pei Hanlu starts idle")
	var type_data: Variant = _load_json(RIVAL_TYPE_PATH)
	var want_radius := 4.5
	if type_data is Dictionary and not ((type_data as Dictionary).get("challenge_radius", null) == null):
		want_radius = float((type_data as Dictionary).get("challenge_radius"))
	check(absf(float(world_pei.call("challenge_radius")) - want_radius) < 0.001, "real Pei Hanlu challenge_radius matches data/enemy_types/pei_hanlu.json (%.2f)" % want_radius)
	var min_d := float(entry.get("min_distance", rules.get("min_start_distance", 45.0)))
	var max_d := float(rules.get("max_start_distance", 56.0))
	var world_dist := _flat(start_pos, world_pei.global_position)
	check(world_dist >= min_d - 0.5 and world_dist <= max_d + 0.5, "real Pei Hanlu stands in the planned spawn ring [%.1f, %.1f] m from start (%.1f m)" % [min_d, max_d, world_dist])
	check(rival.enemy_state() == "waiting", "rival finds the world-spawned Pei Hanlu and waits for the bout")

func _run_duel_flow(real: bool, first_enemy: Node3D) -> void:
	var e: Node3D = first_enemy if not real else _real_pei()
	if e == null:
		check(false, _m(real, "Pei Hanlu enemy exists for the duel flow"))
		return
	_track_duel(e)
	# AC-2 stub side: real Pei Hanlu is the pre-existing enemy the world spawned
	check(rival.enemy_state() == "waiting", _m(real, "Pei Hanlu enemy in group enemy is found and waiting") if real else "stub Pei Hanlu in group enemy is found and waiting")

	# AC-2/AC-3: challenge notes at named sites, shared look, resting, readable and saved
	var cids := rival.challenge_note_ids()
	check(cids.size() >= 2, _m(real, "challenge notes spawn once the Pei Hanlu enemy exists (%d)" % cids.size()))
	var noted_ok := true
	var landmarks: Variant = _load_json(LANDMARKS_PATH)
	var site_bases := {}
	if landmarks is Dictionary and (landmarks as Dictionary).get("sites") is Array:
		for s in (landmarks as Dictionary).sites:
			if s is Dictionary and s.get("name") is String:
				site_bases[str(s.name)] = Story.site_base(main, str(s.name))
	var d: Dictionary = Dialogue.load_file(DIALOGUE_PATH)
	var note_sites := {}
	if d.get("notes") is Array:
		for n in d.notes:
			if n is Dictionary and str(n.get("site", "")) != "":
				note_sites[str(n.get("id", ""))] = str(n.get("site", ""))
	var rest_ok := true
	var look_ok := true
	for id in cids:
		var node := rival.note_node(id)
		if node == null or not is_instance_valid(node):
			noted_ok = false
			continue
		if not node.is_in_group("rival_note"):
			noted_ok = false
		var site := str(note_sites.get(id, ""))
		if not site_bases.has(site):
			noted_ok = false
			continue
		var bp: Vector2 = site_bases[site]
		if Vector2(node.global_position.x, node.global_position.z).distance_to(bp) > 14.0:
			noted_ok = false
		if not _note_rests(node):
			rest_ok = false
		if not _note_looks_shared(node):
			look_ok = false
	check(noted_ok, _m(real, "each challenge note stands near its named site with its own prop"))
	check(rest_ok, _m(real, "each challenge note rests on a stone that reaches the ground and is not buried (AC-3)"))
	check(look_ok, _m(real, "each challenge note uses the shared story-note look: model/box, motes, no light, no orange glow (AC-2)"))
	# AC-2: rival notes do not spin or bob
	var before_tf := {}
	var before_ok := not cids.is_empty()
	for id in cids:
		var node := rival.note_node(id)
		if node == null:
			before_ok = false
			continue
		before_tf[id] = [node.global_position, node.rotation.y]
	await frames(30)
	var still_ok := before_ok
	for id in before_tf.keys():
		var node := rival.note_node(id)
		if node == null:
			still_ok = false
			continue
		var bt: Array = before_tf[id]
		if node.global_position.distance_to(bt[0]) > 0.001 or absf(node.rotation.y - float(bt[1])) > 0.001:
			still_ok = false
	check(still_ok, _m(real, "rival notes stay still (no spin, no bob) (AC-2)"))
	var first_note := str(cids[0]) if not cids.is_empty() else ""
	if first_note != "":
		var opened := rival.open_note(first_note)
		var panel := ui.get("_note_panel") as Control
		check(opened and ui.is_open() and panel != null and panel.visible, _m(real, "challenge note %s opens in the note reader" % first_note))
		check(first_note in qs.read_notes, _m(real, "reading challenge note %s is saved in read_notes" % first_note))
		await _close_dialogue_ui()
		check(not ui.is_open(), _m(real, "note reader closes"))
	# AC-3: still readable with [E] near the second challenge note
	if cids.size() >= 2:
		var second := rival.note_node(cids[1])
		if second != null:
			await _move_player_to(second.global_position + Vector3(0.0, 0.0, 1.4))
			await frames(50)
			check(rival.active_note_id() == cids[1] and rival.prompt_label.text.begins_with("[E]") and rival.prompt_label.text.contains("Read"), _m(real, "standing by the second challenge note offers [E] to read it (%s)" % rival.prompt_label.text))
			await _press_interact()
			var panel2 := ui.get("_note_panel") as Control
			check(ui.is_open() and panel2 != null and panel2.visible and cids[1] in qs.read_notes, _m(real, "pressing [E] at the challenge note opens it and records it read"))
			await _close_dialogue_ui()
	# inside the challenge radius there is no talk prompt (checked before the enemy can
	# tick: approaching the real Pei Hanlu that close starts the bout on its own)
	var ch_radius := float(e.call("challenge_radius"))
	var inside := e.global_position + Vector3(ch_radius - 0.5, 0.0, 0.0)
	_place_player_now(inside)
	check(not rival.talk_available(), _m(real, "no talk prompt inside challenge_radius"))
	# just beyond the radius the prompt appears
	var just_out := e.global_position + Vector3(ch_radius + 1.0, 0.0, 0.0)
	await _move_player_to(just_out)
	check(rival.talk_available(), _m(real, "talk is available just beyond challenge_radius (%.1f m)" % just_out.distance_to(e.global_position)))
	check(rival.prompt_label.text.begins_with("[E]") and rival.prompt_label.text.contains("Pei Hanlu"), _m(real, "prompt offers to hail Pei Hanlu (%s)" % rival.prompt_label.text))
	check(rival.talk_node_id() == "hail", _m(real, "first talk opens the first-meeting node"))
	await _press_interact()
	check(ui.is_open() and ui.runner != null and str(ui.runner.get("_current")) == "hail", _m(real, "interact near the waiting rival opens the hail dialogue"))
	if ui.runner != null:
		var cs := ui.runner.choices()
		check(cs.size() >= 2, _m(real, "hail offers at least accept and walk away (%d choices)" % cs.size()))
		ui.call("_pick", 0)
		await frames(2)
		check(str(ui.runner.get("_current")) == "accept", _m(real, "accepting the bout enters the accept node"))
	await _close_dialogue_ui()
	await frames(3)
	check(duel_signal_count == 1 and _is_fighting(e) and rival.enemy_state() == "fighting", _m(real, "closing after accepting starts the duel on the enemy (calls=%d)" % duel_signal_count))
	check(not ("pei_hanlu_duel_accept" in qs.read_notes), _m(real, "the transient accept flag is not left in the save flags"))

	# walk away path
	await _break_off(e, real)
	check(not _is_fighting(e) and _is_waiting(e), ("real Pei Hanlu resets to waiting beyond reset_distance (loss or flee)" if real else "stub reset to waiting (loss or flee)"))
	check(FLAG_LOST in qs.read_notes, _m(real, "losing or fleeing once is remembered in saved flags"))
	check(rival.talk_node_id() == "hail_return", _m(real, "return talk switches to hail_return after a loss/flee"))
	just_out = e.global_position + Vector3(ch_radius + 1.0, 0.0, 0.0)
	await _move_player_to(just_out)
	await _press_interact()
	check(ui.is_open() and ui.runner != null and str(ui.runner.get("_current")) == "hail_return", _m(real, "talking after a loss/flee opens hail_return"))
	if ui.runner != null:
		var ret_cs := ui.runner.choices()
		var walk_i := -1
		for i in ret_cs.size():
			if str((ret_cs[i] as Dictionary).get("text", "")).to_lower().find("today") != -1:
				walk_i = i
		check(walk_i >= 0, _m(real, "hail_return offers a walk-away choice"))
		if walk_i >= 0:
			ui.call("_pick", walk_i)
			await frames(3)
	check(not ui.is_open(), _m(real, "walking away closes the dialogue"))
	await frames(3)
	check(duel_signal_count == 1 and _is_waiting(e), _m(real, "walking away does not start the duel"))

	# AC-4: yield without a choice survives a world reload and can still be chosen later
	just_out = e.global_position + Vector3(ch_radius + 1.0, 0.0, 0.0)
	await _move_player_to(just_out)
	check(rival.talk_available(), _m(real, "return talk still available at the circle's edge"))
	rival.open_talk()
	await frames(2)
	if ui.runner != null:
		ui.call("_pick", 0)
		await frames(2)
	await _close_dialogue_ui()
	await frames(3)
	check(duel_signal_count == 2 and _is_fighting(e), _m(real, "second accepted bout starts the duel"))
	await _force_yield(e, real)
	if real:
		check(YIELD_MARKER in gs.taken, "real Pei Hanlu persists the yield marker in taken")
	if not (YIELD_MARKER in gs.taken):
		gs.taken.append(YIELD_MARKER)
	await frames(3)
	check(rival.enemy_state() == "yielded" and not rival.marker_for(FLAG_SPARED) and not rival.marker_for(FLAG_TOKEN), _m(real, "yielded with no choice yet: no outcome marker built"))
	check(rival.talk_available() or _flat(player.global_position, e.global_position) < 200.0, _m(real, "yielded rival can be approached"))
	var snap: Dictionary = gs.call("snapshot") if gs.has_method("snapshot") else {}
	var snap_quests: Dictionary = snap.get("quests", {}) if snap.get("quests") is Dictionary else {}
	check(not (FLAG_SPARED in snap_quests.get("read_notes", [])) and not (FLAG_TOKEN in snap_quests.get("read_notes", [])), _m(real, "yield without a choice saves neither outcome flag"))
	if gs.has_method("check_save"):
		check(str(gs.call("check_save", snap)) == "", _m(real, "save snapshot after yield without choice passes check_save"))

	# reload the world: enemy restored yielded (from taken), choice still open
	await _close_world()
	await _open_world()
	qs = gs.get("quests") if gs != null else null
	var e2: Node3D
	if real:
		e2 = _real_pei()
		_track_duel(e2)
		await frames(4)
	else:
		e2 = await _attach_stub("yielded", near_pos, "StubPei2")
	check(e2 != null, _m(real, "reloaded world has a Pei Hanlu enemy"))
	if e2 == null:
		return
	check(rival.enemy_state() == "yielded", _m(real, "reloaded world: restored enemy is yielded"))
	check(rival.talk_node_id() == "yield_choice" and rival.marker_for(FLAG_SPARED) == null and rival.marker_for(FLAG_TOKEN) == null, _m(real, "yield left unchosen before reload is still open as a choice"))
	await _move_player_to(e2.global_position + Vector3(3.0, 0.0, 0.0))
	check(rival.talk_available(), _m(real, "yielded rival can be spoken to up close"))
	await _press_interact()
	check(ui.is_open() and ui.runner != null and str(ui.runner.get("_current")) == "yield_choice", _m(real, "interact on yielded rival opens the spare/take choice"))
	if ui.runner != null:
		var ycs := ui.runner.choices()
		check(ycs.size() == 2, _m(real, "yield dialogue shows spare and take-token choices (%d)" % ycs.size()))

	# choose the token path
	var token_before: int = int(inv.count_of(ITEM_TOKEN))
	var token_marker_before := rival.marker_for(FLAG_TOKEN)
	if ui.runner != null:
		ui.call("_pick", 1)
		await frames(3)
	check(str(ui.runner.get("_current")) == "token_taken" if ui.runner != null else false, _m(real, "taking the token enters the token_taken node"))
	check(FLAG_TOKEN in qs.read_notes and not (FLAG_SPARED in qs.read_notes), _m(real, "taking the token persists %s (and not %s)" % [FLAG_TOKEN, FLAG_SPARED]))
	check(int(inv.count_of(ITEM_TOKEN)) == token_before + 1, _m(real, "taking the token gives the existing item %s (+%d)" % [ITEM_TOKEN, int(inv.count_of(ITEM_TOKEN)) - token_before]))
	var token_marker := rival.marker_for(FLAG_TOKEN)
	var token_note := rival.note_node("pei_hanlu_note_token")
	check(token_marker != null and token_marker_before == null and token_marker.is_in_group("rival_mark_token"), _m(real, "token outcome leaves a visible forfeit marker at the duel site"))
	check(token_note != null and token_note.is_in_group("rival_note"), _m(real, "token outcome leaves a readable forfeit slip at the duel site"))
	if token_marker != null:
		var dm := Vector2(token_marker.global_position.x, token_marker.global_position.z).distance_to(Vector2(e2.global_position.x, e2.global_position.z))
		check(dm <= 5.0, _m(real, "forfeit marker stands at the duel site (%.1f m from Pei Hanlu)" % dm))
	if token_note != null:
		var dn := Vector2(token_note.global_position.x, token_note.global_position.z).distance_to(Vector2(e2.global_position.x, e2.global_position.z))
		check(dn <= 6.0, _m(real, "forfeit slip lies at the duel site (%.1f m from Pei Hanlu)" % dn))
		check(_note_rests(token_note) and _note_looks_shared(token_note), _m(real, "token outcome slip rests on a stone and uses the shared story-note look (AC-2, AC-3)"))
		var token_tf0 := [token_note.global_position, token_note.rotation.y]
		await frames(25)
		check(token_note.global_position.distance_to(token_tf0[0]) <= 0.001 and absf(token_note.rotation.y - float(token_tf0[1])) <= 0.001, _m(real, "token outcome slip stays still (no spin or bob) (AC-2)"))
	await _close_dialogue_ui()
	await frames(3)
	check(rival.talk_node_id() == "after_token", _m(real, "after the choice, talk switches to after_token"))
	rival.open_talk()
	await frames(2)
	check(ui.is_open() and ui.runner != null and str(ui.runner.get("_current")) == "after_token", _m(real, "reopening talk after the token choice speaks the afterspeak, not the choice again"))
	await _close_dialogue_ui()
	check(rival.marker_for(FLAG_TOKEN) != null and rival.note_node("pei_hanlu_note_token") != null, _m(real, "outcome marker and note are not duplicated"))
	var snap2: Dictionary = gs.call("snapshot") if gs.has_method("snapshot") else {}
	if gs.has_method("check_save"):
		check(str(gs.call("check_save", snap2)) == "", _m(real, "save snapshot with token outcome passes check_save"))
	var restored := Quests.new(null)
	if snap2.get("quests") is Dictionary:
		restored.from_save(snap2.quests)
	check(FLAG_TOKEN in restored.read_notes, _m(real, "loading quests restores the token outcome flag"))
	check(Quests.check_save(snap2.quests) == "" if snap2.get("quests") is Dictionary else false, _m(real, "quests block with token outcome passes check_save"))

	# reload with token flag: marker, note, dialogue and item persist
	await _close_world()
	await _open_world()
	qs = gs.get("quests") if gs != null else null
	var e3: Node3D
	if real:
		e3 = _real_pei()
		_track_duel(e3)
		await frames(4)
	else:
		e3 = await _attach_stub("yielded", near_pos, "StubPei3")
	check(e3 != null, _m(real, "reloaded token world has a Pei Hanlu enemy"))
	check(rival.enemy_state() == "yielded", _m(real, "reloaded world with token outcome: enemy yielded"))
	check(rival.talk_node_id() == "after_token", _m(real, "reloaded world with token outcome: dialogue stays after_token"))
	check(rival.marker_for(FLAG_TOKEN) != null and rival.note_node("pei_hanlu_note_token") != null, _m(real, "reloaded world rebuilds the token forfeit marker and slip"))
	check(rival.marker_for(FLAG_SPARED) == null, _m(real, "reloaded token world has no spare marker"))
	check(int(inv.count_of(ITEM_TOKEN)) >= token_before + 1, _m(real, "taken token item is still in the pack after reload"))

	# spare path on a fresh run
	await _close_world()
	if gs.has_method("reset_progress"):
		gs.call("reset_progress")
	if not real:
		var killed_now: Variant = gs.get("killed")
		if killed_now is Array and not (PLANNED_UID in (killed_now as Array)):
			(killed_now as Array).append(PLANNED_UID)
	inv.clear()
	Game.vitals().reset()
	await _open_world()
	qs = gs.get("quests") if gs != null else null
	var e4: Node3D
	if real:
		e4 = _real_pei()
		_track_duel(e4)
		await frames(4)
		if e4 != null:
			await _force_yield(e4, true)
	else:
		e4 = await _attach_stub("yielded", near_pos, "StubPei4")
	check(e4 != null, _m(real, "fresh spare run has a Pei Hanlu enemy"))
	if e4 == null:
		return
	await _move_player_to(e4.global_position + Vector3(3.0, 0.0, 0.0))
	check(rival.talk_node_id() == "yield_choice", _m(real, "fresh yielded rival offers the spare/take choice"))
	rival.open_talk()
	await frames(2)
	if ui.runner != null:
		ui.call("_pick", 0)
		await frames(3)
	check(str(ui.runner.get("_current")) == "spared" if ui.runner != null else false, _m(real, "sparing enters the spared node"))
	check(FLAG_SPARED in qs.read_notes and not (FLAG_TOKEN in qs.read_notes), _m(real, "sparing persists %s" % FLAG_SPARED))
	var spare_marker := rival.marker_for(FLAG_SPARED)
	var spare_note := rival.note_node("pei_hanlu_note_spared")
	check(spare_marker != null and spare_marker.is_in_group("rival_mark_spared"), _m(real, "sparing leaves a planted training blade at the duel site"))
	check(spare_note != null and spare_note.is_in_group("rival_note"), _m(real, "sparing leaves a readable farewell note at the duel site"))
	check(spare_note != null and _note_rests(spare_note) and _note_looks_shared(spare_note), _m(real, "spare outcome note rests on a stone and uses the shared story-note look (AC-2, AC-3)"))
	if spare_note != null:
		var spare_tf0 := [spare_note.global_position, spare_note.rotation.y]
		await frames(25)
		check(spare_note.global_position.distance_to(spare_tf0[0]) <= 0.001 and absf(spare_note.rotation.y - float(spare_tf0[1])) <= 0.001, _m(real, "spare outcome note stays still (no spin or bob) (AC-2)"))
	await _close_dialogue_ui()
	await frames(3)
	check(rival.talk_node_id() == "after_spare", _m(real, "after sparing, talk switches to after_spare"))
	rival.open_talk()
	await frames(2)
	check(ui.is_open() and ui.runner != null and str(ui.runner.get("_current")) == "after_spare", _m(real, "reopening talk after sparing speaks the afterspeak, not the choice again"))
	await _close_dialogue_ui()
	var snap3: Dictionary = gs.call("snapshot") if gs.has_method("snapshot") else {}
	if gs.has_method("check_save"):
		check(str(gs.call("check_save", snap3)) == "", _m(real, "save snapshot with spare outcome passes check_save"))
	var restored3 := Quests.new(null)
	if snap3.get("quests") is Dictionary:
		restored3.from_save(snap3.quests)
	check(FLAG_SPARED in restored3.read_notes, _m(real, "loading quests restores the spare outcome flag"))

	# reload with spare flag
	await _close_world()
	await _open_world()
	qs = gs.get("quests") if gs != null else null
	var e5: Node3D
	if real:
		e5 = _real_pei()
		await frames(4)
	else:
		e5 = await _attach_stub("yielded", near_pos, "StubPei5")
	check(e5 != null, _m(real, "reloaded spare world has a Pei Hanlu enemy"))
	check(rival.marker_for(FLAG_SPARED) != null and rival.note_node("pei_hanlu_note_spared") != null, _m(real, "reloaded world rebuilds the spare blade marker and farewell note"))
	check(rival.marker_for(FLAG_TOKEN) == null, _m(real, "reloaded spare world has no token marker"))
	check(rival.talk_node_id() == "after_spare", _m(real, "reloaded world with spare outcome: dialogue stays after_spare"))

	await _close_world()

func _flat(a: Vector3, b: Vector3) -> float:
	var d := a - b
	d.y = 0.0
	return d.length()

func _note_mats(node: Node3D) -> Array[StandardMaterial3D]:
	var out: Array[StandardMaterial3D] = []
	if node == null:
		return out
	var box := node.get_node_or_null("NoteBox") as MeshInstance3D
	if box != null and box.material_override is StandardMaterial3D:
		out.append(box.material_override as StandardMaterial3D)
	var model := node.get_node_or_null("NoteModel") as Node3D
	if model != null:
		out.append_array(ItemArt.story_note_materials(model))
	return out

func _note_rests(node: Node3D) -> bool:
	if node == null:
		return false
	var rest := node.get_node_or_null("NoteRest") as MeshInstance3D
	if rest == null or not (rest.mesh is CylinderMesh):
		return false
	var ground := _ground_at(node.global_position.x, node.global_position.z)
	var top_y := node.global_position.y + rest.position.y + (rest.mesh as CylinderMesh).height * 0.5
	var bot_y := node.global_position.y + rest.position.y - (rest.mesh as CylinderMesh).height * 0.5
	if node.global_position.y < ground + 0.2 or node.global_position.y > ground + 1.0:
		return false
	if absf(top_y - node.global_position.y) > 0.08:
		return false
	return bot_y <= ground + 0.08 and bot_y >= ground - 0.25

func _note_looks_shared(node: Node3D) -> bool:
	if node == null:
		return false
	if node.find_children("*", "Light3D", true, false).size() > 0:
		return false
	if node.get_node_or_null("NoteMotes") == null:
		return false
	var mats := _note_mats(node)
	if mats.is_empty():
		return false
	for m in mats:
		if m.emission_enabled and m.emission.r > 0.8 and m.emission.g < 0.6 and m.emission.b < 0.35:
			return false
		if not m.has_meta("base_albedo"):
			return false
	return true

func _run() -> void:
	_data_tests()
	await _world_tests()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
