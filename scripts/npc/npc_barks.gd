class_name NpcBarks
extends Node
## Ambient barks for the story NPCs: when the player is within `reach`, an NPC says a short
## line in a floating Label3D above the head (fading out after a few seconds). Lines come
## from data/npc_barks.json and vary by ending choice, main-quest progress, finished side
## quests (`done_<quest_id>`), player realm band (`realm_low`/`realm_middle`/`realm_high`),
## time of day (DayNight.period) and weather (Weather.weather_state). Rate-limited per NPC
## and globally, and silent during dialogue, cinematics and combat.

signal barked(npc_id: String, text: String)
signal rumor_heard(beast_id: String)

const DATA_PATH := "res://data/npc_barks.json"
const MAIN_ORDER := [
	"q_main_cold_wick",
	"q_main_oil_round",
	"q_main_quiet_tide",
	"q_main_crane_wager",
	"q_main_weirs",
	"q_main_unstruck_bell",
]
const CHOICE_REST := "lantern_choice_rest"
const CHOICE_RELIGHT := "lantern_choice_relight"
const SIDE_PREFIX := "done_"
const SIDE_QUEST_PREFIX := "q_side_"
const REALM_NAMES := ["realm_low", "realm_middle", "realm_high"]
const REALM_COUNT := 9
const WEATHER_STATES := ["clear", "rain", "storm", "tribulation"]
const POLL_EVERY := 0.25
const FADE_IN := 0.16
const BUBBLE_Y := 2.92
const RISE := 0.14
const COL := Color(0.99, 0.94, 0.84, 1.0)
const OUTLINE := Color(0.05, 0.04, 0.03, 0.96)

var data: Dictionary = {}
var reach := 7.0
var cooldown := 14.0
var min_gap := 3.0
var hold_sec := 3.2
var fade_sec := 0.95
var threat_cooldown := 12.0
var threat_min_gap := 1.5
var auto_enabled := true
var rng := RandomNumberGenerator.new()

var _story: Node
var _clock := 0.0
var _last_t := -1000.0
var _poll_t := 0.0
var _npc_last := {}
var _threat_last := {}
var _last_line := {}
var _last_bark := {}
var _bubbles := {}
var _player_ref: Node3D
var _combat_ref: Node
var _day_night_ref: Node
var _weather_ref: Node
var _combat_until := -1000.0
var _vitals_ref: Node

static func install(story_node: Node) -> NpcBarks:
	if story_node == null:
		return null
	var existing := story_node.get_node_or_null("NpcBarks") as NpcBarks
	if existing != null:
		return existing
	var barks := NpcBarks.new()
	barks.name = "NpcBarks"
	barks._story = story_node
	barks._load_data()
	story_node.add_child(barks)
	return barks

func _ready() -> void:
	if data.is_empty():
		_load_data()
	rng.randomize()
	_watch_vitals()

func _load_data() -> void:
	data = {}
	if not FileAccess.file_exists(DATA_PATH):
		push_warning("NpcBarks: missing %s" % DATA_PATH)
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	if not parsed is Dictionary:
		push_warning("NpcBarks: %s is not a JSON object" % DATA_PATH)
		return
	data = parsed
	reach = clampf(float(data.get("reach", reach)), 2.0, 12.0)
	cooldown = maxf(0.0, float(data.get("cooldown", cooldown)))
	min_gap = maxf(0.0, float(data.get("min_gap", min_gap)))
	hold_sec = maxf(0.2, float(data.get("hold_sec", hold_sec)))
	fade_sec = maxf(0.05, float(data.get("fade_sec", fade_sec)))
	threat_cooldown = maxf(0.0, float(data.get("threat_cooldown", threat_cooldown)))
	threat_min_gap = maxf(0.0, float(data.get("threat_min_gap", threat_min_gap)))

func reload() -> void:
	_load_data()

func npc_ids() -> Array[String]:
	var out: Array[String] = []
	var npcs_v: Variant = data.get("npcs", {})
	if npcs_v is Dictionary:
		for id in (npcs_v as Dictionary).keys():
			out.append(str(id))
	out.sort()
	return out

func _rumor_table(npc_id: String) -> Dictionary:
	var npcs_v: Variant = data.get("npcs", {})
	if not npcs_v is Dictionary:
		return {}
	var entry: Variant = (npcs_v as Dictionary).get(npc_id, {})
	if not entry is Dictionary:
		return {}
	var r: Variant = (entry as Dictionary).get("rumors", {})
	return r if r is Dictionary else {}

func rumor_ids(npc_id: String) -> Array[String]:
	var out: Array[String] = []
	for id in _rumor_table(npc_id).keys():
		out.append(str(id))
	out.sort()
	return out

func _strings_from(arr: Variant) -> Array:
	var out: Array = []
	if not arr is Array:
		return out
	for s in arr:
		if s is String and not (s as String).strip_edges().is_empty():
			out.append(str(s))
	return out

func lines_for(npc_id: String, category: String) -> Array:
	var npcs_v: Variant = data.get("npcs", {})
	if not npcs_v is Dictionary:
		return []
	var entry: Variant = (npcs_v as Dictionary).get(npc_id, {})
	if not entry is Dictionary:
		return []
	if category == "rumor":
		var out: Array = []
		var table := _rumor_table(npc_id)
		for id in table.keys():
			out.append_array(_strings_from(table[id]))
		return out
	if category.begins_with("rumor_"):
		return _strings_from(_rumor_table(npc_id).get(category.substr(6), []))
	var arr: Variant = (entry as Dictionary).get(category, [])
	return _strings_from(arr)

func rumor_id_for_line(npc_id: String, text: String) -> String:
	var table := _rumor_table(npc_id)
	for id in table.keys():
		if text in _strings_from(table[id]):
			return str(id)
	return ""

func _ending_choice() -> String:
	var st := Game.state()
	if st == null:
		return ""
	var q: Variant = st.get("quests")
	if q == null:
		return ""
	var rn: Variant = q.get("read_notes")
	if not rn is Array:
		return ""
	if CHOICE_REST in (rn as Array):
		return "rest"
	if CHOICE_RELIGHT in (rn as Array):
		return "relight"
	return ""

func _quest_stage() -> String:
	var st := Game.state()
	if st == null:
		return ""
	var q: Variant = st.get("quests")
	if q == null:
		return ""
	var done: Array = q.get("done") if q.get("done") is Array else []
	var active: Dictionary = q.get("active") if q.get("active") is Dictionary else {}
	var done_count := 0
	for id in MAIN_ORDER:
		if id in done:
			done_count += 1
	if done_count >= 5 or active.has(MAIN_ORDER[5]):
		return "late"
	if done_count >= 2 or active.has(MAIN_ORDER[4]) or active.has(MAIN_ORDER[3]):
		return "mid"
	return "early"

func _realm_index() -> int:
	var st := Game.state()
	if st != null and st.has_method("realm_info"):
		var info: Variant = st.call("realm_info")
		if info is Dictionary and not (info as Dictionary).is_empty():
			var d: Dictionary = info
			if d.has("realm_index"):
				return int(d.get("realm_index", -1))
			if d.has("realm"):
				return int(d.get("realm", 1)) - 1
	if not is_inside_tree():
		return -1
	var prog := get_tree().root.get_node_or_null("Progression")
	if prog != null and prog.has_method("realm_info"):
		var p_info: Variant = prog.call("realm_info")
		if p_info is Dictionary and (p_info as Dictionary).has("realm_index"):
			return int((p_info as Dictionary).get("realm_index", -1))
	return -1

func _realm_category() -> String:
	var idx := _realm_index()
	if idx < 0:
		return ""
	var band := clampi(int(floor(float(idx) * 3.0 / float(REALM_COUNT))), 0, 2)
	return str(REALM_NAMES[band])

func _done_side_quests() -> Array[String]:
	var out: Array[String] = []
	var st := Game.state()
	if st == null:
		return out
	var q: Variant = st.get("quests")
	if q == null:
		return out
	var done: Variant = q.get("done")
	if not done is Array:
		return out
	for id in (done as Array):
		var s := str(id)
		if s.begins_with(SIDE_QUEST_PREFIX) and not s in out:
			out.append(s)
	return out

func _day_night() -> Node:
	if _day_night_ref != null and is_instance_valid(_day_night_ref):
		return _day_night_ref
	if not is_inside_tree():
		return null
	_day_night_ref = get_tree().get_first_node_in_group("DayNight")
	if _day_night_ref == null:
		_day_night_ref = get_tree().root.find_child("DayNight", true, false)
	return _day_night_ref

func _weather() -> Node:
	if _weather_ref != null and is_instance_valid(_weather_ref):
		return _weather_ref
	if not is_inside_tree():
		return null
	_weather_ref = get_tree().root.find_child("Weather", true, false)
	return _weather_ref

func _period() -> String:
	var dn := _day_night()
	if dn == null or not dn.has_method("period"):
		return ""
	var p := str(dn.call("period"))
	if p in ["dawn", "day", "dusk", "night"]:
		return p
	return ""

func _weather_key() -> String:
	var w := _weather()
	if w == null:
		return ""
	if w.has_method("weather_state"):
		var state := str(w.call("weather_state"))
		if state in WEATHER_STATES:
			return "weather_" + state
	if w.has_method("is_storm") and bool(w.call("is_storm")):
		return "weather_storm"
	return "weather_clear"

func categories_for(npc_id: String) -> Array[String]:
	var out: Array[String] = []
	var choice := _ending_choice()
	if choice != "" and not lines_for(npc_id, "ending_" + choice).is_empty():
		out.append("ending_" + choice)
	var stage := _quest_stage()
	if stage != "" and not lines_for(npc_id, "quest_" + stage).is_empty():
		out.append("quest_" + stage)
	for qid in _done_side_quests():
		var cat := SIDE_PREFIX + qid
		if not lines_for(npc_id, cat).is_empty():
			out.append(cat)
	var realm_cat := _realm_category()
	if realm_cat != "" and not lines_for(npc_id, realm_cat).is_empty():
		out.append(realm_cat)
	var period := _period()
	if period != "" and not lines_for(npc_id, "time_" + period).is_empty():
		out.append("time_" + period)
	var weather := _weather_key()
	if weather != "" and not lines_for(npc_id, weather).is_empty():
		out.append(weather)
	if not lines_for(npc_id, "rumor").is_empty():
		out.append("rumor")
	if not lines_for(npc_id, "default").is_empty():
		out.append("default")
	return out

func _category_weight(category: String) -> float:
	if category.begins_with("ending_"):
		return 3.0
	if category.begins_with(SIDE_PREFIX):
		return 3.0
	if category.begins_with("quest_"):
		return 2.0
	if category == "default":
		return 2.0
	return 1.0

func pick_line(npc_id: String, category := "") -> String:
	var lines: Array = []
	if category != "":
		lines = lines_for(npc_id, category)
	else:
		var cats := categories_for(npc_id)
		var total := 0.0
		for c in cats:
			total += _category_weight(c)
		if total <= 0.0:
			return ""
		var roll := rng.randf() * total
		var picked := ""
		for c in cats:
			roll -= _category_weight(c)
			if roll <= 0.0:
				picked = c
				break
		if picked == "":
			picked = cats[cats.size() - 1]
		lines = lines_for(npc_id, picked)
	if lines.is_empty():
		return ""
	var idx := rng.randi_range(0, lines.size() - 1)
	var last := str(_last_line.get(npc_id, ""))
	for tries in 2:
		if lines.size() > 1 and str(lines[idx]) == last:
			idx = (idx + 1) % lines.size()
	var text := str(lines[idx])
	_last_line[npc_id] = text
	return text

func _npc_id(npc: Node) -> String:
	if npc == null:
		return ""
	var v: Variant = npc.get("npc_id")
	if v != null and str(v) != "":
		return str(v)
	return str(npc.name)

func _player() -> Node3D:
	if _player_ref != null and is_instance_valid(_player_ref):
		return _player_ref
	if not is_inside_tree():
		return null
	_player_ref = get_tree().get_first_node_in_group("player") as Node3D
	if _player_ref == null:
		_player_ref = get_tree().root.find_child("Player", true, false) as Node3D
	return _player_ref

func _watch_combat() -> void:
	_watch_vitals()
	var p := _player()
	if p == null:
		return
	if _combat_ref == null or not is_instance_valid(_combat_ref):
		_combat_ref = p.get_node_or_null("PlayerCombat")

func _watch_vitals() -> void:
	var v := Game.vitals()
	if v == _vitals_ref and v != null:
		return
	_vitals_ref = v
	if v != null and v.has_signal("hurt") and not v.is_connected("hurt", _on_player_hurt):
		v.connect("hurt", _on_player_hurt)

func _on_player_hurt(_amount: float, _from: Vector3 = Vector3.INF) -> void:
	_combat_until = _clock + 2.0

func _cinematics_active() -> bool:
	if not is_inside_tree():
		return false
	var c: Node = null
	if _story != null and is_instance_valid(_story):
		c = _story.get_node_or_null("Cinematics")
	if c == null:
		c = get_tree().root.find_child("Cinematics", true, false)
	if c != null and c.has_method("is_active"):
		return bool(c.call("is_active"))
	return false

func blocked() -> bool:
	if not is_inside_tree():
		return true
	if get_tree().paused:
		return true
	var ui := get_tree().get_first_node_in_group("dialogue_ui")
	if ui != null and ui.has_method("is_open") and bool(ui.call("is_open")):
		return true
	return _cinematics_active()

func in_combat() -> bool:
	_watch_combat()
	if _clock < _combat_until:
		return true
	var p := _player()
	if p == null or not is_instance_valid(p):
		return false
	var state := str(p.get("state")) if p.get("state") != null else ""
	if state in ["attack", "cast", "dodge", "ragdoll"]:
		return true
	var pc := p.get_node_or_null("PlayerCombat")
	if pc != null:
		if str(pc.get("active_kind")) != "" or str(pc.get("pending")) != "":
			return true
	for e in get_tree().get_nodes_in_group("enemy"):
		if not is_instance_valid(e):
			continue
		var h: Variant = e.get("health")
		if h != null and float(h) <= 0.0:
			continue
		var es := str(e.get("state")) if e.get("state") != null else ""
		if not es in ["chase", "windup", "attack", "recover", "flee"]:
			continue
		var ep: Variant = e.get("global_position")
		if ep is Vector3 and (ep as Vector3).distance_to(p.global_position) < 24.0:
			return true
	return false

func _dist(npc: Node3D, player: Node3D) -> float:
	return npc.global_position.distance_to(player.global_position)

func try_bark(npc: Node3D) -> String:
	if npc == null or not is_instance_valid(npc):
		return ""
	var npc_id := _npc_id(npc)
	if npc_id == "" or lines_for(npc_id, "default").is_empty():
		return ""
	if blocked() or in_combat():
		return ""
	var player := _player()
	if player == null or not is_instance_valid(player):
		return ""
	if _dist(npc, player) > reach:
		return ""
	if _clock - float(_npc_last.get(npc_id, -1000.0)) < cooldown:
		return ""
	if _clock - _last_t < min_gap:
		return ""
	var text := pick_line(npc_id)
	if text == "":
		return ""
	_show(npc, text)
	_report_rumor(npc_id, text)
	_npc_last[npc_id] = _clock
	_last_t = _clock
	_last_bark[npc_id] = text
	barked.emit(npc_id, text)
	return text

func force_bark(npc: Node3D, category := "") -> String:
	if npc == null or not is_instance_valid(npc):
		return ""
	var npc_id := _npc_id(npc)
	if npc_id == "":
		return ""
	var text := pick_line(npc_id, category)
	if text == "":
		return ""
	_show(npc, text)
	_report_rumor(npc_id, text)
	_last_bark[npc_id] = text
	barked.emit(npc_id, text)
	return text

## Danger barks (categories "frightened" / "relieved") from NpcThreat: allowed during combat,
## but suppressed by dialogue/cinematics/pause and rate-limited per NPC and category and by
## the global min gap.
func threat_bark(npc: Node3D, category: String) -> String:
	if npc == null or not is_instance_valid(npc):
		return ""
	var npc_id := _npc_id(npc)
	if npc_id == "" or lines_for(npc_id, category).is_empty():
		return ""
	if blocked():
		return ""
	if _clock - _last_t < threat_min_gap:
		return ""
	var key := npc_id + "|" + category
	if _clock - float(_threat_last.get(key, -1000.0)) < threat_cooldown:
		return ""
	var text := pick_line(npc_id, category)
	if text == "":
		return ""
	_show(npc, text)
	_last_bark[npc_id] = text
	_threat_last[key] = _clock
	_last_t = _clock
	_npc_last[npc_id] = _clock
	barked.emit(npc_id, text)
	return text

func _report_rumor(npc_id: String, text: String) -> void:
	var beast_id := rumor_id_for_line(npc_id, text)
	if beast_id == "":
		return
	if is_inside_tree():
		get_tree().call_group("map_data", "hear_rumor", beast_id)
	rumor_heard.emit(beast_id)

func _show(npc: Node3D, text: String) -> void:
	var id := npc.get_instance_id()
	var entry: Dictionary = _bubbles.get(id, {})
	var label: Label3D = entry.get("label") as Label3D
	if label == null or not is_instance_valid(label):
		label = Label3D.new()
		label.name = "BarkBubble"
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.font_size = 32
		label.pixel_size = 0.0030
		label.outline_size = 14
		label.outline_modulate = OUTLINE
		label.width = 620.0
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.no_depth_test = true
		label.modulate = Color(COL.r, COL.g, COL.b, 0.0)
		label.position = Vector3(0.0, BUBBLE_Y, 0.0)
		npc.add_child(label)
	label.text = text
	label.visible = true
	label.modulate = Color(COL.r, COL.g, COL.b, 0.0)
	label.position = Vector3(0.0, BUBBLE_Y, 0.0)
	_bubbles[id] = {"label": label, "npc": npc, "t": 0.0, "text": text}

func _tick_bubbles(delta: float) -> void:
	for id in _bubbles.keys():
		var entry: Dictionary = _bubbles[id]
		var label: Label3D = entry.get("label") as Label3D
		var npc: Node3D = entry.get("npc") as Node3D
		if label == null or not is_instance_valid(label) or npc == null or not is_instance_valid(npc):
			if label != null and is_instance_valid(label):
				label.queue_free()
			_bubbles.erase(id)
			continue
		var t := float(entry.get("t", 0.0)) + delta
		entry["t"] = t
		var total := hold_sec + fade_sec
		var alpha := 0.0
		if t < FADE_IN:
			alpha = t / FADE_IN
		elif t <= hold_sec:
			alpha = 1.0
		elif t < total:
			alpha = 1.0 - (t - hold_sec) / fade_sec
		else:
			label.queue_free()
			_bubbles.erase(id)
			continue
		label.modulate = Color(COL.r, COL.g, COL.b, clampf(alpha, 0.0, 1.0))
		label.visible = alpha > 0.01
		label.position = Vector3(0.0, BUBBLE_Y + RISE * clampf(t / maxf(total, 0.01), 0.0, 1.0), 0.0)
		_bubbles[id] = entry

func bubble_text(npc: Node) -> String:
	if npc == null or not is_instance_valid(npc):
		return ""
	var entry: Dictionary = _bubbles.get(npc.get_instance_id(), {})
	var label: Label3D = entry.get("label") as Label3D
	if label == null or not is_instance_valid(label) or not label.visible:
		return ""
	return label.text

func bubble_alpha(npc: Node) -> float:
	if npc == null or not is_instance_valid(npc):
		return 0.0
	var entry: Dictionary = _bubbles.get(npc.get_instance_id(), {})
	var label: Label3D = entry.get("label") as Label3D
	if label == null or not is_instance_valid(label) or not label.visible:
		return 0.0
	return label.modulate.a

func is_barking(npc: Node) -> bool:
	return bubble_text(npc) != ""

func last_bark(npc_id: String) -> String:
	return str(_last_bark.get(npc_id, ""))

func reset_timers() -> void:
	_npc_last.clear()
	_threat_last.clear()
	_last_line.clear()
	_last_t = -1000.0
	_combat_until = -1000.0

func _auto_poll() -> void:
	if not auto_enabled:
		return
	if blocked() or in_combat():
		return
	var player := _player()
	if player == null or not is_instance_valid(player):
		return
	var candidates: Array = []
	for n in get_tree().get_nodes_in_group("npc"):
		var npc := n as Node3D
		if npc == null or not is_instance_valid(npc):
			continue
		var npc_id := _npc_id(npc)
		if npc_id == "" or lines_for(npc_id, "default").is_empty():
			continue
		if _dist(npc, player) > reach:
			continue
		if _clock - float(_npc_last.get(npc_id, -1000.0)) < cooldown:
			continue
		candidates.append(npc)
	if candidates.is_empty():
		return
	var pick: Node3D = candidates[rng.randi_range(0, candidates.size() - 1)]
	try_bark(pick)

func _process(delta: float) -> void:
	_clock += delta
	_tick_bubbles(delta)
	_watch_combat()
	_poll_t += delta
	if _poll_t >= POLL_EVERY:
		_poll_t = 0.0
		_auto_poll()
