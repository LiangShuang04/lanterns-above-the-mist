extends SceneTree
## Story ambient barks tests: data/npc_barks.json schema + NPC bark behaviour.
##   godot --headless --path . --script res://tests/test_story_barks.gd

const DATA_PATH := "res://data/npc_barks.json"
const MAIN_SCENE := "res://scenes/main.tscn"
const NPC_IDS := ["elder_mu", "rival_shu", "herbalist_lin", "trader_an"]
const CATEGORIES := [
	"default",
	"quest_early",
	"quest_mid",
	"quest_late",
	"ending_relight",
	"ending_rest",
	"time_dawn",
	"time_day",
	"time_dusk",
	"time_night",
	"weather_storm",
	"weather_clear",
	"weather_rain",
	"weather_tribulation",
]
const REALM_CATS := ["realm_low", "realm_middle", "realm_high"]
const THREAT_CATS := ["frightened", "relieved"]
const THIN_CATS := [
	"time_dawn",
	"time_day",
	"time_dusk",
	"time_night",
	"weather_storm",
	"weather_clear",
	"weather_rain",
	"weather_tribulation",
]
const SIDE_CARERS := {
	"q_side_lin_gloomcaps": "herbalist_lin",
	"q_side_trader_lamps": "trader_an",
	"q_side_rival_spar": "rival_shu",
	"q_side_shrine_letter": "elder_mu",
	"q_side_weir_brawl": "trader_an",
	"q_side_mint_trail": "herbalist_lin",
	"q_side_quenched_wicks": "elder_mu",
}
const STORY_FILES := [
	"res://data/npc_barks.json",
	"res://data/quests.json",
	"res://data/notes_story.json",
]
const DIALOGUE_DIR := "res://data"
const MAIN_ORDER := [
	"q_main_cold_wick",
	"q_main_oil_round",
	"q_main_quiet_tide",
	"q_main_crane_wager",
	"q_main_weirs",
	"q_main_unstruck_bell",
]

const KING_NAMES := {
	"mistsea_ray": "Mistsea Ray Sovereign",
	"hollow_antler_king": "Hollow-Antler King",
	"stormknot_elder": "Stormknot Elder",
}

class EnemyStub extends Node3D:
	var health := 10.0
	var state := "chase"

class MapStub extends Node:
	var heard: Array = []
	func hear_rumor(id: String) -> void:
		heard.append(id)

var failures := 0
var main: Node3D
var story: Story
var barks: NpcBarks
var ui: DialogueUI
var cin: Cinematics
var player: CharacterBody3D
var gs: Node
var qs: Quests
var terrain: Terrain3D
var day_night: DayNight
var weather: Weather
var npc_by_id := {}
var signal_log: Array = []
var rumor_log: Array = []

func _on_barked(npc_id: String, text: String) -> void:
	signal_log.append([npc_id, text])

func _on_rumor(beast_id: String) -> void:
	rumor_log.append(beast_id)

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
		push_error("story barks test suite timed out")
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
	barks = main.get_node_or_null("Story/NpcBarks") as NpcBarks
	ui = get_first_node_in_group("dialogue_ui") as DialogueUI
	cin = main.get_node_or_null("Story/Cinematics") as Cinematics
	player = main.get_node_or_null("Player") as CharacterBody3D
	terrain = main.get_node_or_null("Terrain") as Terrain3D
	day_night = root.find_child("DayNight", true, false) as DayNight
	weather = root.find_child("Weather", true, false) as Weather
	qs = gs.get("quests") if gs != null else null
	for n in get_nodes_in_group("npc"):
		var npc := n as Npc
		if npc != null:
			npc_by_id[npc.npc_id] = npc
	check(story != null and barks != null and ui != null and cin != null and player != null, "world: Story, NpcBarks, DialogueUI, Cinematics and Player exist")
	check(npc_by_id.size() == 4, "world: all four story NPCs are spawned (%d)" % npc_by_id.size())
	check(qs != null, "world: quest log exists")
	if barks != null and player != null and ui != null and cin != null and qs != null and npc_by_id.size() == 4:
		await _behaviour_tests()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _data_tests() -> void:
	var data: Variant = _parse(DATA_PATH)
	check(data is Dictionary, "npc_barks.json is an object")
	if not data is Dictionary:
		return
	var d: Dictionary = data
	var reach := float(d.get("reach", 0.0))
	check(reach >= 6.0 and reach <= 8.0, "reach is about 7 m (%.1f)" % reach)
	check(float(d.get("cooldown", 0.0)) > 0.0 and float(d.get("min_gap", 0.0)) > 0.0, "per-NPC cooldown and global min gap are positive")
	check(float(d.get("hold_sec", 0.0)) > 0.0 and float(d.get("fade_sec", 0.0)) > 0.0, "bubble hold and fade durations are positive")
	var npcs_v: Variant = d.get("npcs", {})
	check(npcs_v is Dictionary, "npcs is an object")
	if not npcs_v is Dictionary:
		return
	var npcs: Dictionary = npcs_v
	check(npcs.size() == NPC_IDS.size(), "exactly four NPCs have barks (%d)" % npcs.size())
	var seen_lines := {}
	var all_unique := true
	for id in NPC_IDS:
		check(npcs.has(id), "%s has barks" % id)
		if not npcs.has(id):
			continue
		var entry: Variant = npcs[id]
		check(entry is Dictionary, "%s entry is an object" % id)
		if not entry is Dictionary:
			continue
		var e: Dictionary = entry
		var total := 0
		var unique := {}
		var text_ok := true
		for cat in CATEGORIES:
			var arr: Variant = e.get(cat, null)
			check(arr is Array and not (arr as Array).is_empty(), "%s.%s has lines" % [id, cat])
			if not arr is Array:
				continue
			for line in arr:
				if not (line is String):
					text_ok = false
					continue
				var s := str(line)
				if s.strip_edges() != s or s == "" or s.length() > 140 or s.find("\n") >= 0:
					text_ok = false
				total += 1
				unique[s] = true
				if seen_lines.has(s):
					all_unique = false
				seen_lines[s] = true
		var rumors_v: Variant = e.get("rumors", {})
		if id in ["trader_an", "herbalist_lin"]:
			check(rumors_v is Dictionary and (rumors_v as Dictionary).has("mistsea_ray") and (rumors_v as Dictionary).has("hollow_antler_king") and (rumors_v as Dictionary).has("stormknot_elder"), "%s has rumours for all three beast kings" % id)
		if rumors_v is Dictionary:
			for king in (rumors_v as Dictionary).keys():
				var rarr: Variant = (rumors_v as Dictionary)[king]
				check(rarr is Array and not (rarr as Array).is_empty(), "%s.rumors.%s has lines" % [id, str(king)])
				if not rarr is Array:
					continue
				for line in rarr:
					if not (line is String):
						text_ok = false
						continue
					var s := str(line)
					if s.strip_edges() != s or s == "" or s.length() > 140 or s.find("\n") >= 0:
						text_ok = false
					if KING_NAMES.has(str(king)) and s.find(str(KING_NAMES[str(king)])) < 0:
						text_ok = false
					total += 1
					unique[s] = true
					if seen_lines.has(s):
						all_unique = false
					seen_lines[s] = true
		check(text_ok, "%s lines are non-empty trimmed strings within 140 chars (rumours name their king)" % id)
		check(unique.size() >= 8, "%s has 8+ unique lines (%d)" % [id, unique.size()])
		check(unique.size() == total, "%s has no duplicate lines (%d/%d)" % [id, unique.size(), total])
		check((e.get("default", []) as Array).size() >= 8, "%s default pool has 8+ lines" % id)
	check(all_unique, "no line is repeated across NPCs (%d unique lines)" % seen_lines.size())
	for id in NPC_IDS:
		if not npcs.has(id) or not npcs[id] is Dictionary:
			continue
		var e: Dictionary = npcs[id]
		for cat in REALM_CATS:
			var rarr: Variant = e.get(cat, null)
			check(rarr is Array and (rarr as Array).size() >= 2, "%s.%s has a few lines (%d)" % [id, cat, (rarr as Array).size() if rarr is Array else -1])
		for cat in THIN_CATS:
			var tarr: Variant = e.get(cat, null)
			check(tarr is Array and (tarr as Array).size() >= 3, "%s.%s has 3+ lines (%d)" % [id, cat, (tarr as Array).size() if tarr is Array else -1])
		for cat in THREAT_CATS:
			var darr: Variant = e.get(cat, null)
			check(darr is Array and (darr as Array).size() >= 2, "%s.%s has 2+ danger lines (%d)" % [id, cat, (darr as Array).size() if darr is Array else -1])
	var quests_v: Variant = _parse("res://data/quests.json")
	var side_ids: Array = []
	if quests_v is Array:
		for q in (quests_v as Array):
			if q is Dictionary and str(q.get("id", "")).begins_with("q_side_"):
				side_ids.append(str(q.id))
	check(side_ids.size() == 7, "quests.json defines 7 side quests (%d)" % side_ids.size())
	for qid in side_ids:
		var found := false
		var giver_line := false
		for id in NPC_IDS:
			if not npcs.has(id) or not npcs[id] is Dictionary:
				continue
			var pool: Variant = (npcs[id] as Dictionary).get("done_" + str(qid), [])
			if pool is Array and not (pool as Array).is_empty():
				found = true
				if str(SIDE_CARERS.get(qid, "")) == id:
					giver_line = true
		check(found, "side quest %s has a finished-quest bark" % str(qid))
		if SIDE_CARERS.has(qid):
			check(giver_line, "side quest %s giver (%s) comments on it" % [str(qid), str(SIDE_CARERS[qid])])
	for id in NPC_IDS:
		if not npcs.has(id) or not npcs[id] is Dictionary:
			continue
		for key in (npcs[id] as Dictionary).keys():
			var k := str(key)
			if k.begins_with("done_"):
				check(k.substr(5) in side_ids, "%s.%s refers to a real side quest" % [id, k])
	_check_duplicates()

func _collect_story_lines() -> Array:
	var out: Array = []
	var barks_v: Variant = _parse("res://data/npc_barks.json")
	if barks_v is Dictionary:
		var npcs_v: Variant = (barks_v as Dictionary).get("npcs", {})
		if npcs_v is Dictionary:
			for id in (npcs_v as Dictionary).keys():
				var entry: Variant = (npcs_v as Dictionary)[id]
				if not entry is Dictionary:
					continue
				for key in (entry as Dictionary).keys():
					var val: Variant = (entry as Dictionary)[key]
					if val is Array:
						for s in (val as Array):
							if s is String:
								out.append({"file": "npc_barks.json", "text": str(s)})
					elif val is Dictionary:
						for rk in (val as Dictionary).keys():
							var rv: Variant = (val as Dictionary)[rk]
							if rv is Array:
								for s in (rv as Array):
									if s is String:
										out.append({"file": "npc_barks.json", "text": str(s)})
	var dir := DirAccess.open(DIALOGUE_DIR)
	if dir != null:
		for fname in dir.get_files():
			if not (fname.begins_with("dialogue_") and fname.ends_with(".json")):
				continue
			var dv: Variant = _parse(DIALOGUE_DIR + "/" + fname)
			if not dv is Dictionary:
				continue
			var nodes_v: Variant = (dv as Dictionary).get("nodes", {})
			if not nodes_v is Dictionary:
				continue
			for nid in (nodes_v as Dictionary).keys():
				var node: Variant = (nodes_v as Dictionary)[nid]
				if not node is Dictionary:
					continue
				var lines_v: Variant = (node as Dictionary).get("lines", [])
				if not lines_v is Array:
					continue
				for ln in (lines_v as Array):
					if ln is Dictionary and (ln as Dictionary).get("text") is String:
						out.append({"file": fname, "text": str((ln as Dictionary).text)})
	var quests_v: Variant = _parse("res://data/quests.json")
	if quests_v is Array:
		for q in (quests_v as Array):
			if not q is Dictionary:
				continue
			for k in ["title", "summary", "complete_text"]:
				if (q as Dictionary).get(k) is String:
					out.append({"file": "quests.json", "text": str((q as Dictionary)[k])})
			var steps_v: Variant = (q as Dictionary).get("steps", [])
			if steps_v is Array:
				for st in (steps_v as Array):
					if st is Dictionary and (st as Dictionary).get("text") is String:
						out.append({"file": "quests.json", "text": str((st as Dictionary).text)})
	var notes_v: Variant = _parse("res://data/notes_story.json")
	if notes_v is Array:
		for n in (notes_v as Array):
			if not n is Dictionary:
				continue
			for k in ["title", "text"]:
				if (n as Dictionary).get(k) is String:
					out.append({"file": "notes_story.json", "text": str((n as Dictionary)[k])})
	return out

func _check_duplicates() -> void:
	var entries := _collect_story_lines()
	check(entries.size() > 100, "story text collected for the duplicate check (%d strings)" % entries.size())
	var seen := {}
	for e in entries:
		var t := str(e.text).strip_edges()
		if t == "":
			continue
		if not seen.has(t):
			seen[t] = []
		var files: Array = seen[t]
		if not str(e.file) in files:
			files.append(str(e.file))
	var dups: Array = []
	for t in seen.keys():
		var files: Array = seen[t]
		if files.size() > 1:
			dups.append("%s [%s]" % [str(t), ", ".join(files)])
	check(dups.is_empty(), "no story line appears twice across npc_barks, dialogue_*, quests and notes_story (%d duplicates: %s)" % [dups.size(), str(dups.slice(0, 8))])

func _teleport_near(npc: Node3D, offset := Vector3(1.8, 0.0, 0.0)) -> void:
	var pos := npc.global_position + offset
	if terrain != null and terrain.data != null:
		pos.y = maxf(pos.y, terrain.data.get_height(Vector3(pos.x, 0.0, pos.z)))
	player.global_position = pos
	player.velocity = Vector3.ZERO

func _teleport_far(npc: Node3D) -> void:
	var pos := npc.global_position + Vector3(25.0, 0.0, 0.0)
	if terrain != null and terrain.data != null:
		pos.y = terrain.data.get_height(Vector3(pos.x, 0.0, pos.z))
	player.global_position = pos
	player.velocity = Vector3.ZERO

func _reset_barks() -> void:
	barks.reset_timers()
	barks.cooldown = 14.0
	barks.min_gap = 3.0
	barks.reach = 7.0
	barks.hold_sec = 3.2
	barks.fade_sec = 0.95
	barks.auto_enabled = false
	barks.rng.seed = 20261231

func _behaviour_tests() -> void:
	var lin := npc_by_id["herbalist_lin"] as Npc
	var shu := npc_by_id["rival_shu"] as Npc
	_reset_barks()
	check(is_equal_approx(barks.reach, 7.0), "barks reach is ~7 m (%.1f)" % barks.reach)
	check(ui.is_open() == false, "dialogue is closed at the start")
	check(cin.is_active() == false, "cinematics are idle at the start")

	_teleport_far(lin)
	await frames(2)
	var far_line := barks.try_bark(lin)
	check(far_line == "" and not barks.is_barking(lin), "no bark when the player is out of reach")

	_teleport_near(lin)
	await frames(2)
	var line := barks.try_bark(lin)
	check(line != "", "NPC barks when the player is within ~7 m")
	check(barks.bubble_text(lin) == line and barks.is_barking(lin), "the bark text shows in a bubble above the NPC")
	check(barks.last_bark("herbalist_lin") == line, "last_bark records the line for herbalist_lin")
	await frames(12)
	check(barks.bubble_alpha(lin) > 0.5, "the bubble fades in (alpha %.2f)" % barks.bubble_alpha(lin))

	var repeat := barks.try_bark(lin)
	check(repeat == "", "the same NPC does not bark again during its cooldown")
	barks.cooldown = 0.0
	check(barks.try_bark(lin) == "", "the global min gap still holds before another bark")
	barks.min_gap = 0.0
	var line2 := barks.try_bark(lin)
	check(line2 != "" and line2 != line, "after the cooldown the NPC barks a different line (%s)" % line2)
	_reset_barks()

	barks.cooldown = 0.0
	barks.min_gap = 5.0
	barks.reset_timers()
	_teleport_near(shu)
	await frames(2)
	var s1 := barks.try_bark(shu)
	_teleport_near(shu, Vector3(1.9, 0.0, 0.0))
	var s2 := barks.try_bark(shu)
	check(s1 != "" and s2 == "", "global min gap blocks a second bark immediately after a first")
	_reset_barks()

	_teleport_near(lin)
	await frames(2)
	ui.open(lin, lin.data)
	await frames(2)
	check(ui.is_open(), "dialogue opens for the bark suppression test")
	barks.cooldown = 0.0
	barks.min_gap = 0.0
	barks.reset_timers()
	check(barks.blocked(), "barks report blocked while dialogue is open")
	check(barks.try_bark(lin) == "", "no bark while dialogue is open")
	ui.close()
	await frames(2)
	check(not ui.is_open(), "dialogue closes again")
	_reset_barks()

	cin.set_process(false)
	cin.phase = "opening"
	check(barks.blocked(), "barks report blocked during a cinematic")
	barks.cooldown = 0.0
	barks.min_gap = 0.0
	barks.reset_timers()
	check(barks.try_bark(lin) == "", "no bark during a cinematic")
	cin.phase = "idle"
	cin.set_process(true)
	await frames(2)
	_reset_barks()

	barks.cooldown = 0.0
	barks.min_gap = 0.0
	barks.reset_timers()
	player.set("state", "attack")
	check(barks.try_bark(lin) == "", "no bark while the player is attacking")
	player.set("state", "idle")
	barks.reset_timers()
	var stub := EnemyStub.new()
	stub.name = "BarkTestEnemy"
	stub.add_to_group("enemy")
	main.add_child(stub)
	stub.global_position = player.global_position + Vector3(2.0, 0.0, 0.0)
	await frames(1)
	check(barks.in_combat(), "an engaged nearby enemy counts as combat")
	check(barks.try_bark(lin) == "", "no bark while an enemy is engaged nearby")
	stub.queue_free()
	await frames(2)
	barks.reset_timers()
	barks._on_player_hurt(5.0, Vector3.INF)
	check(barks.in_combat(), "being hurt counts as combat")
	check(barks.try_bark(lin) == "", "no bark while the player has just been hurt")
	barks.reset_timers()
	await frames(1)

	barks.rng.seed = 7
	var got := barks.try_bark(lin)
	check(got != "", "barks resume after combat ends")
	_reset_barks()
	await frames(2)

	if gs.has_method("reset_progress"):
		gs.reset_progress()
	await frames(1)
	var cats_early := barks.categories_for("herbalist_lin")
	check("quest_early" in cats_early and not ("quest_mid" in cats_early) and not ("quest_late" in cats_early), "fresh progress uses the early quest pool")
	qs.done.append(MAIN_ORDER[0])
	qs.done.append(MAIN_ORDER[1])
	var cats_mid := barks.categories_for("herbalist_lin")
	check("quest_mid" in cats_mid and not ("quest_early" in cats_mid), "two main quests done uses the mid quest pool")
	qs.done.append(MAIN_ORDER[2])
	qs.done.append(MAIN_ORDER[3])
	qs.done.append(MAIN_ORDER[4])
	var cats_late := barks.categories_for("rival_shu")
	check("quest_late" in cats_late and not ("quest_mid" in cats_late), "five main quests done uses the late quest pool")

	qs.read_notes.append("lantern_choice_relight")
	var cats_relight := barks.categories_for("herbalist_lin")
	check("ending_relight" in cats_relight and not ("ending_rest" in cats_relight), "the relight ending adds the ending_relight pool")
	qs.read_notes.erase("lantern_choice_relight")
	qs.read_notes.append("lantern_choice_rest")
	var cats_rest := barks.categories_for("trader_an")
	check("ending_rest" in cats_rest and not ("ending_relight" in cats_rest), "the rest ending adds the ending_rest pool")
	qs.read_notes.erase("lantern_choice_rest")
	if gs.has_method("reset_progress"):
		gs.reset_progress()
	await frames(1)

	check(day_night != null and weather != null, "DayNight and Weather nodes exist in the world")
	if day_night != null:
		var old_hour := day_night.hour
		for pair in [["dawn", 6.0], ["day", 12.0], ["dusk", 18.0], ["night", 0.0]]:
			day_night.set_hour(float(pair[1]))
			var c := barks.categories_for("herbalist_lin")
			check(("time_" + str(pair[0])) in c, "time of day '%s' selects the time_%s pool" % [str(pair[0]), str(pair[0])])
		day_night.set_hour(old_hour)
	if weather != null:
		weather.force(1.0, 0.0)
		var c_storm := barks.categories_for("rival_shu")
		check("weather_storm" in c_storm and not ("weather_clear" in c_storm), "a storm selects the weather_storm pool")
		weather.force(0.0, 0.0)
		var c_clear := barks.categories_for("rival_shu")
		check("weather_clear" in c_clear and not ("weather_storm" in c_clear), "clear weather selects the weather_clear pool")
		weather.force_state("rain")
		var c_rain := barks.categories_for("rival_shu")
		check("weather_rain" in c_rain and not ("weather_storm" in c_rain), "mountain rain selects the weather_rain pool")
		weather.force_state("tribulation")
		var c_trib := barks.categories_for("rival_shu")
		check("weather_tribulation" in c_trib and not ("weather_storm" in c_trib), "a tribulation storm selects the weather_tribulation pool")
		weather.force_state("clear")

	var prog := root.get_node_or_null("Progression")
	check(prog != null, "the Progression autoload exists")
	if prog != null:
		if gs.has_method("reset_progress"):
			gs.reset_progress()
		await frames(1)
		var old_tier := int(prog.get("tier"))
		for pair in [["low", 1, "realm_low"], ["middle", 13, "realm_middle"], ["high", 22, "realm_high"]]:
			prog.set("tier", int(pair[1]))
			var rc := barks.categories_for("elder_mu")
			check(str(pair[2]) in rc, "realm band %s selects %s" % [str(pair[0]), str(pair[2])])
			for other in REALM_CATS:
				if other != str(pair[2]):
					check(not (other in rc), "realm band %s does not select %s" % [str(pair[0]), str(other)])
		prog.set("tier", old_tier)
		await frames(1)

	if gs.has_method("reset_progress"):
		gs.reset_progress()
	await frames(1)
	var lin_cats0 := barks.categories_for("herbalist_lin")
	check(not ("done_q_side_lin_gloomcaps" in lin_cats0), "an unfinished side quest adds no finished-quest category")
	barks.rng.seed = 4242
	var leaked := ""
	for i in 200:
		for npc_id in NPC_IDS:
			var picked := barks.pick_line(str(npc_id))
			if picked == "":
				continue
			for qid in SIDE_CARERS.keys():
				if picked in barks.lines_for(str(npc_id), "done_" + str(qid)):
					leaked = picked
	check(leaked == "", "no finished-quest line is picked before its quest is done (%s)" % leaked)
	qs.done.append("q_side_lin_gloomcaps")
	var lin_done := barks.categories_for("herbalist_lin")
	check("done_q_side_lin_gloomcaps" in lin_done, "a finished side quest adds done_q_side_lin_gloomcaps for Lin")
	check(not ("done_q_side_trader_lamps" in lin_done), "another unfinished side quest stays out of Lin's pools")
	check(not ("done_q_side_lin_gloomcaps" in barks.categories_for("rival_shu")), "an NPC who does not care gets no pool for that side quest")
	var side_line := barks.pick_line("herbalist_lin", "done_q_side_lin_gloomcaps")
	check(side_line != "" and side_line in barks.lines_for("herbalist_lin", "done_q_side_lin_gloomcaps"), "Lin barks a finished-quest line: %s" % side_line)
	gs.reset_progress()
	await frames(1)
	check(not ("done_q_side_lin_gloomcaps" in barks.categories_for("herbalist_lin")), "resetting progress removes the finished-quest pool again")

	barks.rng.seed = 99
	var pools_seen := {}
	for i in 120:
		var picked := barks.pick_line("herbalist_lin")
		if picked != "":
			pools_seen[picked] = true
	check(pools_seen.size() >= 5, "random picks draw from several pools (%d distinct lines in 120 picks)" % pools_seen.size())

	check("rumor" in barks.categories_for("trader_an") and "rumor" in barks.categories_for("herbalist_lin"), "the rumour pools of trader_an and herbalist_lin are in the rotation")
	check(barks.rumor_ids("trader_an") == ["hollow_antler_king", "mistsea_ray", "stormknot_elder"], "trader_an has rumours for all three beast kings")
	check(barks.rumor_ids("herbalist_lin") == ["hollow_antler_king", "mistsea_ray", "stormknot_elder"], "herbalist_lin has rumours for all three beast kings")
	var trader := npc_by_id["trader_an"] as Npc
	var stub_map := MapStub.new()
	stub_map.name = "BarkMapStub"
	root.add_child(stub_map)
	stub_map.add_to_group("map_data")
	rumor_log.clear()
	barks.rumor_heard.connect(_on_rumor)
	var ray_line := barks.force_bark(trader, "rumor_mistsea_ray")
	check(ray_line.find("Mistsea Ray Sovereign") >= 0, "a trader_an bark mentions the Mistsea Ray Sovereign")
	check(stub_map.heard == ["mistsea_ray"], "showing a Mistsea Ray rumour calls hear_rumor('mistsea_ray') on map_data (%s)" % str(stub_map.heard))
	check(rumor_log == ["mistsea_ray"], "rumor_heard fires with the beast id (%s)" % str(rumor_log))
	var antler_line := barks.force_bark(lin, "rumor_hollow_antler_king")
	check(antler_line.find("Hollow-Antler King") >= 0, "a herbalist_lin bark mentions the Hollow-Antler King")
	check(stub_map.heard == ["mistsea_ray", "hollow_antler_king"], "showing a Hollow-Antler rumour calls hear_rumor('hollow_antler_king') (%s)" % str(stub_map.heard))
	var any_rumor := barks.force_bark(trader, "rumor")
	check(any_rumor != "" and stub_map.heard.size() == 3 and stub_map.heard[2] in KING_NAMES, "a rumour-pool pick reports the matching beast id (%s)" % str(stub_map.heard))
	barks.rumor_heard.disconnect(_on_rumor)
	stub_map.queue_free()
	await frames(2)
	barks.reset_timers()
	var no_map_line := barks.force_bark(trader, "rumor_hollow_antler_king")
	check(no_map_line != "", "hear_rumor is a safe no-op when no map_data node exists")

	_teleport_far(lin)
	await frames(2)
	barks.rng.seed = 123
	signal_log.clear()
	barks.barked.connect(_on_barked)
	barks.hold_sec = 0.15
	barks.fade_sec = 0.15
	var forced := barks.force_bark(lin, "default")
	check(forced != "" and barks.bubble_text(lin) == forced, "force_bark shows a line from a chosen pool")
	await frames(2)
	check(barks.bubble_alpha(lin) > 0.0, "the forced bark bubble is visible")
	check(signal_log.size() == 1 and signal_log[0][0] == "herbalist_lin" and signal_log[0][1] == forced, "barked signal fires with npc id and text %s vs %s" % [str(signal_log), forced])
	await create_timer(0.7).timeout
	await frames(2)
	check(not barks.is_barking(lin), "the bark bubble fades out and clears")
	barks.barked.disconnect(_on_barked)

	_reset_barks()
	barks.auto_enabled = true
	barks.cooldown = 0.2
	barks.min_gap = 0.0
	barks.rng.seed = 5
	barks.reset_timers()
	_teleport_near(shu)
	await frames(1)
	signal_log.clear()
	barks.barked.connect(_on_barked)
	var auto_t := 0.0
	while auto_t < 3.0 and signal_log.is_empty():
		await frames(2)
		auto_t += 0.05
	check(not signal_log.is_empty(), "the player standing near an NPC triggers an automatic bark")
	var auto_id := str(signal_log[0][0]) if not signal_log.is_empty() else ""
	var auto_npc := npc_by_id.get(auto_id, null) as Npc
	check(auto_npc != null and barks.is_barking(auto_npc), "the automatic bark bubble is visible in the world (%s)" % auto_id)
	barks.barked.disconnect(_on_barked)

	_teleport_far(lin)
	_reset_barks()
	barks.auto_enabled = true
	barks.cooldown = 0.0
	barks.min_gap = 0.0
	barks.rng.seed = 5
	barks.reset_timers()
	signal_log.clear()
	barks.barked.connect(_on_barked)
	await create_timer(0.8).timeout
	check(signal_log.is_empty(), "no automatic barks fire when the player is far from every NPC")
	barks.barked.disconnect(_on_barked)
