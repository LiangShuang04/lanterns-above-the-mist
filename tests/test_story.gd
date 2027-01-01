extends SceneTree
## Story/world data tests for the cultivation setting "Lanterns Above the Mist":
## lore, realms, quests, notes, name_map, bestiary and forbidden words.
##   godot --headless --path . --script res://tests/test_story.gd

var failures := 0
var lore: Variant
var notes: Variant
var quests: Variant
var items: Array
var enemies: Array
var sites: Array
var enemy_ids := {}
var item_ids := {}
var site_names := {}
var note_ids := {}
var realms: Variant
var name_map: Variant
var bestiary: Variant
var nm_enemy_ids := {}

const FORBIDDEN := [
	"vault", "pre-war", "radroach", "ghoul", "caps", "brotherhood", "wasteland ranger", "scorched",
	"scrap", "robot", "radio", "orbital", "rust", "qi condensation", "golden core", "heavenly flame", "dou",
	"tallies", "shadeline", "sextant", "rustbloom", "white noon", "noonburnt", "penitent", "foil", "kestrel",
	"toll",
]
const MAIN_IDS := [
	"q_main_cold_wick",
	"q_main_oil_round",
	"q_main_quiet_tide",
	"q_main_crane_wager",
	"q_main_weirs",
	"q_main_unstruck_bell",
]
const REALM_NAMES := [
	"Dew Gathering",
	"Rill Opening",
	"Deep Well",
	"River Forging",
	"Still Lake",
	"Cloud Rising",
	"Rain Calling",
	"Thunder Ford",
	"Sky Sea",
]
const REQUIRED_PLACES := [
	"Mistgrange",
	"The Mistsea",
	"The Tide Lanterns",
	"Lantern Hall",
	"The Ninth Lantern",
	"Shardgate Market",
	"Pilgrim's Rest",
	"Tidewatch Terrace",
	"The Old Weirs",
	"Eastwind Shrine",
	"The Lantern Stair",
]
const REQUIRED_TERMS := [
	"mistsea",
	"spirit fog",
	"tide lantern",
	"lantern hall",
	"spirit shards",
	"cultivation",
	"realm",
	"lamp-oil",
	"living oil",
	"the quiet tide",
	"the unstruck bell",
	"mistgrange",
	"mist-touched",
	"the long night",
	"beast king",
]
const REQUIRED_FACTIONS := [
	"The Lantern Hall",
	"The Mistgrange Compact",
	"The Quiet Tide",
	"Cranecliff Pavilion",
	"The Mist-touched",
	"The Shardscale Guild",
]
const REQUIRED_CHARACTERS := ["elder_mu", "rival_shu", "herbalist_lin", "trader_an"]
const ROSTER := {
	"sleeve_silk_weaver": "Sleeve-silk Weaver",
	"slagtusk": "Slagtusk",
	"cairnback_mimic": "Cairnback Mimic",
	"thousandwick_motes": "Thousand-Wick Motes",
	"petalgill_serpent": "Petal-gill Serpent",
	"cinderbill": "Cinderbill",
	"rimebelly_toad": "Rime-belly Toad",
	"stormknot_elder": "Stormknot Elder",
	"mistsea_ray": "Mistsea Ray Sovereign",
	"hollow_antler_king": "Hollow-Antler King",
}
const EXTRA_ENEMY_NAMES := {
	"pangolin": "Glazeback Pangolin",
	"heron": "Lantern-craw Heron",
	"bell_warden": "The Unstruck Bell",
}
const EXTRA_ENEMY_IDS := ["pangolin", "heron", "abacus_adept", "stele_warden", "bell_warden"]
const KING_IDS := ["mistsea_ray", "hollow_antler_king"]

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _initialize() -> void:
	_run()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _is_int(v: Variant) -> bool:
	return (v is int) or (v is float and is_finite(v) and v == floorf(v))

func _is_str(v: Variant) -> bool:
	return v is String and not (v as String).strip_edges().is_empty()

func _load_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		check(false, "%s exists" % path)
		return null
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed == null:
		check(false, "%s parses as JSON" % path)
	return parsed

func _snake(s: Variant) -> bool:
	if not _is_str(s):
		return false
	var re := RegEx.new()
	re.compile("^[a-z][a-z0-9_]*$")
	return re.search(s) != null

func _forbidden_in(s: String) -> String:
	var low := s.to_lower()
	for w in FORBIDDEN:
		if low.find(w) != -1:
			return w
	return ""

func _strings_in(v: Variant, out: Array) -> void:
	if v is Dictionary:
		for k in v.keys():
			_strings_in(v[k], out)
	elif v is Array:
		for e in v:
			_strings_in(e, out)
	elif v is String:
		out.append(v)

func _bad_words(strings: Array) -> Array:
	var bad: Array = []
	for s in strings:
		var w := _forbidden_in(s)
		if w != "" and not bad.has(w):
			bad.append(w)
	return bad

func _run() -> void:
	lore = _load_json("res://data/lore.json")
	notes = _load_json("res://data/notes_story.json")
	quests = _load_json("res://data/quests.json")
	items = _load_json("res://data/items.json")
	enemies = _load_json("res://data/enemies.json")
	var landmarks: Variant = _load_json("res://data/landmarks.json")
	realms = _load_json("res://data/realms.json")
	name_map = _load_json("res://data/name_map.json")
	bestiary = _load_json("res://data/bestiary.json")
	if not (lore is Dictionary and notes is Array and quests is Array and items is Array and enemies is Array and landmarks is Dictionary):
		check(false, "all story data files parse with expected top-level types")
		return
	if not (realms is Dictionary and name_map is Dictionary and bestiary is Array):
		check(false, "realms.json and name_map.json are objects and bestiary.json is an array")
		return
	for it in items:
		if it is Dictionary and it.get("id") is String:
			item_ids[it.id] = it
	for e in enemies:
		if e is Dictionary and e.get("id") is String:
			enemy_ids[e.id] = e
	if landmarks.get("sites") is Array:
		for s in landmarks.sites:
			if s is Dictionary and s.get("name") is String:
				sites.append(s.name)
				site_names[s.name] = s
	else:
		check(false, "landmarks.json has sites array")
	if notes is Array:
		for n in notes:
			if n is Dictionary and n.get("id") is String:
				note_ids[n.id] = n
	if name_map.get("enemies") is Dictionary:
		for k in name_map.enemies.keys():
			nm_enemy_ids[k] = true

	_check_lore()
	_check_realms()
	_check_notes()
	_check_quests()
	_check_side_quest_choices()
	_check_quest_spawn_counts()
	_check_name_map()
	_check_bestiary()
	_check_forbidden()

func _check_lore() -> void:
	var d: Dictionary = lore
	check(_is_str(d.get("title")) and d.title == "Lanterns Above the Mist", "lore: title is 'Lanterns Above the Mist'")
	var premise_ok: bool = d.get("premise") is String and d.premise.length() >= 400 and d.premise.length() <= 1200
	check(premise_ok, "lore: premise is 400-1200 chars (%d)" % (d.premise.length() if d.get("premise") is String else -1))
	var cur: Variant = d.get("currency")
	check(cur is Dictionary and cur.get("name") == "spirit shards" and _is_str(cur.get("description")), "lore: currency is spirit shards with a description")
	check(_is_str(d.get("old_world_term")) and d.get("old_world_term") != "Before-Noon", "lore: old_world_term is a new term (%s)" % str(d.get("old_world_term")))

	# timeline
	var tl: Variant = d.get("timeline")
	var tl_ok: bool = tl is Array and tl.size() >= 8 and tl.size() <= 14
	var sorted := true
	var prev := -999999
	if tl is Array:
		for e in tl:
			if not (e is Dictionary and _is_int(e.get("year")) and _is_str(e.get("event"))):
				tl_ok = false
				continue
			var y := int(e.year)
			if y > prev:
				prev = y
			elif y != prev:
				sorted = false
	check(tl_ok, "lore: timeline has 8-14 entries with int year and event (%d)" % (tl.size() if tl is Array else -1))
	check(tl_ok and sorted, "lore: timeline is sorted by year")

	# places
	var places: Variant = d.get("places")
	var p_ids := {}
	var p_names := {}
	var p_sites := {}
	var places_ok: bool = places is Array and places.size() >= 10
	if places is Array:
		for p in places:
			if not p is Dictionary:
				places_ok = false
				continue
			if not (_snake(p.get("id")) and _is_str(p.get("name")) and _is_str(p.get("description"))):
				places_ok = false
			var site: Variant = p.get("site")
			if not (site == null or (site is String and site_names.has(site))):
				places_ok = false
			if p.get("id") is String:
				if p_ids.has(p.id):
					places_ok = false
				p_ids[p.id] = true
			if p.get("name") is String:
				p_names[p.name] = true
			if site is String:
				p_sites[site] = true
	check(places_ok, "lore: %d places with snake ids, names, descriptions and valid site links" % (places.size() if places is Array else -1))
	check(places is Array and places.size() >= 10, "lore: at least 10 places")
	var missing_places: Array = REQUIRED_PLACES.filter(func(n): return not p_names.has(n))
	check(missing_places.is_empty(), "lore: places include every required location (missing: %s)" % str(missing_places))
	var missing_sites: Array = sites.filter(func(s): return not p_sites.has(s))
	check(missing_sites.is_empty(), "lore: places cover every landmarks site (missing: %s)" % str(missing_sites))

	# factions
	var factions: Variant = d.get("factions")
	var f_ids := {}
	var f_names := {}
	var factions_ok: bool = factions is Array and factions.size() == 6
	if factions is Array:
		for f in factions:
			if not f is Dictionary:
				factions_ok = false
				continue
			for k in ["id", "name", "short_name", "description", "belief", "look", "attitude_to_player"]:
				if not _is_str(f.get(k)):
					factions_ok = false
			if not _snake(f.get("id")):
				factions_ok = false
			if f.get("id") is String:
				if f_ids.has(f.id):
					factions_ok = false
				f_ids[f.id] = true
			if f.get("name") is String:
				f_names[f.name] = true
			var en: Variant = f.get("enemies")
			if not en is Array or not en.all(func(x): return x is String):
				factions_ok = false
			else:
				for eid in en:
					if not enemy_ids.has(eid) and not nm_enemy_ids.has(eid):
						factions_ok = false
	check(factions_ok, "lore: 6 factions with all text fields and valid enemy ids")
	var missing_factions: Array = REQUIRED_FACTIONS.filter(func(n): return not f_names.has(n))
	check(missing_factions.is_empty(), "lore: all six canon factions present (missing: %s)" % str(missing_factions))

	# characters
	var chars: Variant = d.get("characters")
	var c_ids := {}
	var chars_ok: bool = chars is Array and chars.size() == 4
	if chars is Array:
		for c in chars:
			if not c is Dictionary:
				chars_ok = false
				continue
			for k in ["id", "name", "faction", "role", "description", "voice"]:
				if not _is_str(c.get(k)):
					chars_ok = false
			if not _snake(c.get("id")):
				chars_ok = false
			if c.get("id") is String:
				if c_ids.has(c.id):
					chars_ok = false
				c_ids[c.id] = true
			if not f_ids.has(c.get("faction")):
				chars_ok = false
	check(chars_ok, "lore: 4 characters with all fields and valid faction ids")
	var missing_chars: Array = REQUIRED_CHARACTERS.filter(func(n): return not c_ids.has(n))
	check(missing_chars.is_empty(), "lore: all four canon characters present (missing: %s)" % str(missing_chars))

	# terms
	var terms: Variant = d.get("terms")
	var t_seen := {}
	var terms_ok: bool = terms is Array and terms.size() >= 10
	if terms is Array:
		for t in terms:
			if not (t is Dictionary and _is_str(t.get("term")) and _is_str(t.get("meaning"))):
				terms_ok = false
				continue
			var key: String = t.term.to_lower()
			if t_seen.has(key):
				terms_ok = false
			t_seen[key] = true
	check(terms_ok, "lore: %d unique terms with meaning" % (terms.size() if terms is Array else -1))
	var missing_terms: Array = REQUIRED_TERMS.filter(func(n): return not t_seen.has(n))
	check(missing_terms.is_empty(), "lore: terms include the core vocabulary (missing: %s)" % str(missing_terms))

	# rename suggestions
	var ren: Variant = d.get("rename_suggestions")
	var ren_ok: bool = ren is Array and not ren.is_empty()
	var ren_forbidden := []
	if ren is Array:
		for r in ren:
			if not (r is Dictionary and _is_str(r.get("file")) and _is_str(r.get("old")) and _is_str(r.get("new")) and _is_str(r.get("why"))):
				ren_ok = false
				continue
			for k in ["file", "new", "why"]:
				var bad := _forbidden_in(r[k])
				if bad != "":
					ren_forbidden.append("%s: %s" % [k, bad])
	check(ren_ok, "lore: rename_suggestions is a non-empty list of {file, old, new, why} (%d)" % (ren.size() if ren is Array else -1))
	check(ren_forbidden.is_empty(), "lore: rename_suggestions file/new/why avoid forbidden words %s" % str(ren_forbidden))

func _check_realms() -> void:
	var list: Variant = realms.get("realms")
	check(list is Array and list.size() == 9, "realms: exactly nine realms (%d)" % (list.size() if list is Array else -1))
	if not list is Array:
		return
	var ok := true
	var ids := {}
	for i in list.size():
		var r: Variant = list[i]
		if not r is Dictionary:
			ok = false
			continue
		if not _snake(r.get("id")):
			ok = false
		if r.get("id") is String:
			if ids.has(r.id):
				ok = false
			ids[r.id] = true
		if r.get("name") != REALM_NAMES[i]:
			ok = false
		if not _is_int(r.get("order")) or int(r.order) != i + 1:
			ok = false
		var stages: Variant = r.get("stages")
		if not (stages is Array and stages.size() == 3 and stages[0] == "Low" and stages[1] == "Middle" and stages[2] == "Full"):
			ok = false
		if not _is_str(r.get("description")) or not _is_str(r.get("breakthrough")):
			ok = false
	check(ok, "realms: nine realms in order 1-9 with the canon names, Low/Middle/Full stages, description and breakthrough")
	var strs: Array = []
	_strings_in(list, strs)
	var bad := _bad_words(strs)
	check(bad.is_empty(), "forbidden words: realms clean (found: %s)" % str(bad))

func _check_notes() -> void:
	var n_ok: bool = notes is Array and notes.size() >= 11
	var seen := {}
	var covered := {}
	if notes is Array:
		for n in notes:
			if not n is Dictionary:
				n_ok = false
				continue
			var id: Variant = n.get("id")
			if not (_is_str(id) and id.begins_with("note_")):
				n_ok = false
			if id is String:
				if seen.has(id):
					n_ok = false
				seen[id] = true
			if not _is_str(n.get("title")):
				n_ok = false
			var site: Variant = n.get("site")
			if not (site is String and site_names.has(site)):
				n_ok = false
			else:
				covered[site] = true
			var text: Variant = n.get("text")
			if not (text is String and text.length() >= 120 and text.length() <= 700):
				n_ok = false
	check(n_ok, "notes: %d notes with unique ids, titles, landmark sites and 120-700 char text" % (notes.size() if notes is Array else -1))
	var missing_sites: Array = sites.filter(func(s): return not covered.has(s))
	check(missing_sites.is_empty(), "notes: at least one note per landmarks site (missing: %s)" % str(missing_sites))

func _check_quests() -> void:
	var all_ids := {}
	var npc_quests: Array = []
	var npc_ok: bool = true
	for q in quests:
		if not q is Dictionary or not q.get("id") is String:
			npc_ok = false
			continue
		if all_ids.has(q.id):
			npc_ok = false
		all_ids[q.id] = true
		if q.get("giver") == "npc":
			npc_quests.append(q)
	check(npc_ok and all_ids.size() == quests.size(), "quests: %d quests, ids unique across all entries" % quests.size())
	check(npc_quests.size() == 13, "quests: 6 main + 7 side npc quests present (%d)" % npc_quests.size())

	var talk_re := RegEx.new()
	talk_re.compile("^talk_[a-z_]+$")
	var npc_valid := true
	var bad_reasons: Array = []
	for q in npc_quests:
		var at: String = q.get("id", "?")
		for k in ["id", "title", "summary", "complete_text"]:
			if not _is_str(q.get(k)):
				npc_valid = false
				bad_reasons.append("%s: bad %s" % [at, k])
		if q.get("giver") != "npc":
			npc_valid = false
		if q.get("start_note") != null:
			npc_valid = false
			bad_reasons.append("%s: start_note not null" % at)
		var steps: Variant = q.get("steps")
		var max_steps: int = 3 if at.begins_with("q_side_") else 4
		if not (steps is Array and steps.size() >= 1 and steps.size() <= max_steps):
			npc_valid = false
			bad_reasons.append("%s: steps count %s" % [at, steps.size() if steps is Array else "?"])
			continue
		for j in steps.size():
			var st: Variant = steps[j]
			var sa := "%s.steps[%d]" % [at, j]
			if not st is Dictionary:
				npc_valid = false
				bad_reasons.append("%s: not object" % sa)
				continue
			var typ: Variant = st.get("type")
			var target: Variant = st.get("target")
			var count: Variant = st.get("count")
			if not (typ is String and target is String and _is_int(count) and int(count) >= 1 and _is_str(st.get("text"))):
				npc_valid = false
				bad_reasons.append("%s: bad step fields" % sa)
				continue
			if typ in ["visit", "read"] and int(count) != 1:
				npc_valid = false
				bad_reasons.append("%s: %s count != 1" % [sa, typ])
			match typ:
				"kill":
					if target != "bell_warden" and not enemy_ids.has(target):
						npc_valid = false
						bad_reasons.append("%s: unknown enemy %s" % [sa, target])
				"collect":
					if not item_ids.has(target):
						npc_valid = false
						bad_reasons.append("%s: unknown item %s" % [sa, target])
				"visit":
					if not site_names.has(target):
						npc_valid = false
						bad_reasons.append("%s: unknown site %s" % [sa, target])
				"read":
					if not (note_ids.has(target) or talk_re.search(target) != null):
						npc_valid = false
						bad_reasons.append("%s: unknown read target %s" % [sa, target])
				_:
					npc_valid = false
					bad_reasons.append("%s: bad type %s" % [sa, typ])
		var reward: Variant = q.get("reward")
		if not reward is Dictionary:
			npc_valid = false
			bad_reasons.append("%s: no reward" % at)
			continue
		if not (_is_int(reward.get("caps")) and int(reward.caps) >= 0 and int(reward.caps) <= 10000):
			npc_valid = false
			bad_reasons.append("%s: bad caps" % at)
		var ritems: Variant = reward.get("items")
		if not ritems is Array:
			npc_valid = false
			bad_reasons.append("%s: reward items not array" % at)
		else:
			for r in ritems:
				if not (r is Dictionary and item_ids.has(r.get("id")) and _is_int(r.get("count")) and int(r.count) >= 1 and int(r.count) <= 50):
					npc_valid = false
					bad_reasons.append("%s: bad reward item %s" % [at, r])
	check(npc_valid, "quests: every npc quest has valid fields, steps, targets and rewards (%s)" % ", ".join(bad_reasons.slice(0, 5)))

	# main chain in order
	var main_in_order: Array = []
	for q in quests:
		if q is Dictionary and q.get("id") is String and q.id.begins_with("q_main_"):
			main_in_order.append(q.id)
	check(main_in_order == MAIN_IDS, "quests: main chain q_main_* is present in order %s" % str(main_in_order))
	var main_caps: Array = []
	var last_main: Variant = null
	for q in quests:
		if q is Dictionary and q.get("id") is String and q.id in MAIN_IDS:
			main_caps.append(int(q.reward.get("caps", -1)))
			if q.id == MAIN_IDS[MAIN_IDS.size() - 1]:
				last_main = q
	var escalating := main_caps.size() == 6
	for i in range(1, main_caps.size()):
		if main_caps[i] <= main_caps[i - 1]:
			escalating = false
	var in_range: bool = main_caps.size() == 6 and main_caps[0] >= 40 and main_caps[main_caps.size() - 1] <= 300
	check(escalating and in_range, "quests: main rewards escalate within 40..300 spirit shards %s" % str(main_caps))
	var final_boss := false
	if last_main is Dictionary:
		for st in last_main.steps:
			if st is Dictionary and st.get("type") == "kill" and st.get("target") == "bell_warden":
				final_boss = true
	check(final_boss, "quests: the final main quest ends the chain by killing bell_warden (The Unstruck Bell)")
	var side_ids: Array = npc_quests.map(func(q): return q.id).filter(func(id): return id.begins_with("q_side_"))
	check(side_ids.size() == 7, "quests: 7 side quests (q_side_*) %s" % str(side_ids))
	# every read step on a note id resolves in notes_story
	var bad_reads: Array = []
	for q in npc_quests:
		for st in q.steps:
			if st.type == "read" and st.target.begins_with("note_") and not note_ids.has(st.target):
				bad_reads.append(st.target)
	check(bad_reads.is_empty(), "quests: every read step note id exists in notes_story (missing: %s)" % str(bad_reads))

func _guaranteed_enemy_counts() -> Dictionary:
	var counts := {}
	for e in enemies:
		if not e is Dictionary or not e.get("id") is String:
			continue
		var spawn: Variant = e.get("spawn", {})
		var groups := int((spawn as Dictionary).get("groups", 0)) if spawn is Dictionary else 0
		var pack: Variant = e.get("pack_size", [1, 1])
		var min_pack := 1
		if pack is Array and not (pack as Array).is_empty():
			min_pack = int(pack[0])
		counts[e.id] = int(counts.get(e.id, 0)) + groups * min_pack
	var enc: Variant = _load_json("res://data/encounters.json")
	if enc is Dictionary and enc.get("encounters") is Array:
		for encounter in enc.encounters:
			if not encounter is Dictionary:
				continue
			var members: Variant = encounter.get("members", [])
			if not members is Array:
				continue
			for m in members:
				if m is Dictionary and m.get("enemy") is String:
					var eid := str(m.enemy)
					counts[eid] = int(counts.get(eid, 0)) + int(m.get("count", 1))
	# Bosses brought in by a dialogue spawn_boss effect count as guaranteed for their quest.
	var dir := DirAccess.open("res://data")
	if dir != null:
		for f in dir.get_files():
			if not (f.begins_with("dialogue_") and f.ends_with(".json")) or f == "dialogue_test.json":
				continue
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/%s" % f))
			if not parsed is Dictionary or not parsed.get("nodes") is Dictionary:
				continue
			for nid in parsed.nodes:
				var node: Variant = parsed.nodes[nid]
				if not node is Dictionary:
					continue
				for eff in node.get("do", []):
					if eff is Dictionary and eff.get("spawn_boss") is Array and not (eff.spawn_boss as Array).is_empty():
						var boss_id := str(eff.spawn_boss[0])
						counts[boss_id] = int(counts.get(boss_id, 0)) + 1
	return counts

func _guaranteed_item_counts() -> Dictionary:
	var counts := {}
	for it in items:
		if not it is Dictionary or not it.get("id") is String:
			continue
		var spawn: Variant = it.get("spawn", {})
		var n := int((spawn as Dictionary).get("count", 0)) if spawn is Dictionary else 0
		counts[it.id] = int(counts.get(it.id, 0)) + n
	return counts

func _check_quest_spawn_counts() -> void:
	var enemy_avail := _guaranteed_enemy_counts()
	var item_avail := _guaranteed_item_counts()
	var bad: Array = []
	for q in quests:
		if not q is Dictionary or not q.get("id") is String or not q.get("steps") is Array:
			continue
		var qi := 0
		for step in q.steps:
			if not step is Dictionary:
				qi += 1
				continue
			var typ := str(step.get("type", ""))
			var target := str(step.get("target", ""))
			var count := int(step.get("count", 0))
			if typ == "kill":
				var have_e := int(enemy_avail.get(target, 0))
				if count > have_e:
					bad.append("%s step %d: kill %s x%d > %d guaranteed" % [q.id, qi, target, count, have_e])
			elif typ == "collect":
				var have_i := int(item_avail.get(target, 0))
				if count > have_i:
					bad.append("%s step %d: collect %s x%d > %d guaranteed" % [q.id, qi, target, count, have_i])
			qi += 1
	check(bad.is_empty(), "quests: every kill/collect count fits what the world guarantees to spawn (spawner minimum + encounters + spawn_boss; item spawn copies) %s" % str(bad.slice(0, 5)))

const NEW_SIDE_QUESTS := ["q_side_weir_brawl", "q_side_mint_trail", "q_side_quenched_wicks"]
const NEW_NOTE_IDS := ["note_mint_field_jotting", "note_quenched_wicks_tin"]
const NEW_DIALOGUE_NODES := {
	"trader_an": ["offer_weir_brawl", "weir_brawl_why", "weir_brawl_accept", "weir_watch", "weir_choice", "weir_beasts_done", "weir_cleared_done", "weir_after_beasts", "weir_after_cleared"],
	"herbalist_lin": ["offer_mint_trail", "mint_why", "mint_accept", "mint_watch", "mint_choice", "mint_harvest_done", "mint_spare_done", "mint_after_harvest", "mint_after_spare"],
	"elder_mu": ["quenched_wicks_take", "wicks_take_why", "wicks_take_accept", "wicks_choice", "wicks_lit_done", "wicks_rest_done", "wicks_after_lit", "wicks_after_rest"],
}
const OUTCOME_KINDS := ["beast_cairn", "weir_lamp", "mint_basket", "mint_patch", "wick_lit", "wick_rest"]
const TRADE_CHOICE := "Trade with the Shardscale Guild."

func _all_data_strings(dir_path := "res://data") -> Array:
	var out: Array = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	var files: Array = []
	for f in dir.get_files():
		if f.ends_with(".json"):
			files.append(f)
	files.sort()
	for f in files:
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("%s/%s" % [dir_path, str(f)]))
		_strings_in(parsed, out)
	return out

func _dialogue_effect_flags(d: Dictionary) -> Dictionary:
	var flags := {}
	var nodes: Variant = d.get("nodes", {})
	if not nodes is Dictionary:
		return flags
	for nid in nodes:
		var node: Variant = nodes[nid]
		if not node is Dictionary:
			continue
		for eff in node.get("do", []):
			if eff is Dictionary and eff.has("flag"):
				flags[str(eff.flag)] = true
		for ch in node.get("choices", []):
			if not ch is Dictionary:
				continue
			for eff in ch.get("do", []):
				if eff is Dictionary and eff.has("flag"):
					flags[str(eff.flag)] = true
	return flags

func _check_side_quest_choices() -> void:
	var by_id := {}
	for q in quests:
		if q is Dictionary and q.get("id") is String:
			by_id[str(q.id)] = q
	var dialogue_flags := {}
	for npc_id in ["trader_an", "herbalist_lin", "elder_mu"]:
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/dialogue_%s.json" % npc_id))
		if d is Dictionary:
			for f in _dialogue_effect_flags(d).keys():
				dialogue_flags[str(f)] = true
	var problems: Array = []
	for qid in NEW_SIDE_QUESTS:
		var q: Variant = by_id.get(qid)
		if not q is Dictionary:
			problems.append("%s missing" % qid)
			continue
		var def: Dictionary = q
		if def.get("giver") != "npc" or def.get("start_note") != null:
			problems.append("%s: giver/start_note" % qid)
		if not (def.get("steps") is Array and (def.steps as Array).size() >= 1 and (def.steps as Array).size() <= 3):
			problems.append("%s: steps" % qid)
		var props: Variant = def.get("outcome_props")
		if not props is Array or (props as Array).size() != 2:
			problems.append("%s: outcome_props must have two outcomes" % qid)
			continue
		var flags := {}
		for p in (props as Array):
			if not p is Dictionary:
				problems.append("%s: outcome prop not an object" % qid)
				continue
			var flag := str((p as Dictionary).get("flag", ""))
			if flag == "" or flags.has(flag):
				problems.append("%s: outcome flags must be two distinct names" % qid)
			flags[flag] = true
			if not dialogue_flags.has(flag):
				problems.append("%s: outcome flag %s is never set by dialogue" % [qid, flag])
			if not site_names.has(str((p as Dictionary).get("site", ""))):
				problems.append("%s: outcome site %s is not a landmarks site" % [qid, str((p as Dictionary).get("site", ""))])
			if not str((p as Dictionary).get("kind", "")) in OUTCOME_KINDS:
				problems.append("%s: unknown outcome kind %s" % [qid, str((p as Dictionary).get("kind", ""))])
			if not _is_str((p as Dictionary).get("label")):
				problems.append("%s: outcome label missing" % qid)
	check(problems.is_empty(), "side quest choices: each of the three new side quests has two dialogue-set outcome flags, world props and valid steps (%s)" % ", ".join(problems.slice(0, 6)))

	var weir: Dictionary = by_id.get("q_side_weir_brawl", {}) if by_id.get("q_side_weir_brawl") is Dictionary else {}
	var mint: Dictionary = by_id.get("q_side_mint_trail", {}) if by_id.get("q_side_mint_trail") is Dictionary else {}
	var wicks: Dictionary = by_id.get("q_side_quenched_wicks", {}) if by_id.get("q_side_quenched_wicks") is Dictionary else {}
	var weir_kill := false
	for st in weir.get("steps", []):
		if st is Dictionary and st.get("type") == "kill" and st.get("target") == "dust_reaver" and int(st.get("count", 0)) == 3:
			weir_kill = true
	check(weir_kill, "q_side_weir_brawl: built around Crag Reavers (raider faction) with a 3-kill step the player must land personally")
	var mint_read := false
	var mint_visit := false
	for st in mint.get("steps", []):
		if st is Dictionary and st.get("type") == "read" and st.get("target") == "note_mint_field_jotting":
			mint_read = true
		if st is Dictionary and st.get("type") == "visit" and st.get("target") == "The Old Weirs":
			mint_visit = true
	check(mint_read and mint_visit and note_ids.has("note_mint_field_jotting"), "q_side_mint_trail: first step is a story note found by direction, then the site it names is visited")
	var mint_steps: Array = mint.get("steps", []) if mint.get("steps") is Array else []
	var mint_order_ok: bool = mint_steps.size() >= 2 and mint_steps[0] is Dictionary and mint_steps[1] is Dictionary and str(mint_steps[0].get("type", "")) == "read" and str(mint_steps[0].get("target", "")) == "note_mint_field_jotting" and str(mint_steps[1].get("type", "")) == "visit"
	check(mint_order_ok, "q_side_mint_trail: the map marker step (visit) only comes after the learning step (read note)")
	check(str(wicks.get("start_story_note", "")) == "note_quenched_wicks_tin" and note_ids.has("note_quenched_wicks_tin"), "q_side_quenched_wicks: starts from the readable story note note_quenched_wicks_tin")

	var notes_by_id := {}
	for n in notes:
		if n is Dictionary and n.get("id") is String:
			notes_by_id[str(n.id)] = n
	var new_title_seen := {}
	var new_text_seen := {}
	for nid in NEW_NOTE_IDS:
		var n: Variant = notes_by_id.get(nid)
		if not n is Dictionary:
			check(false, "note %s exists in notes_story.json" % nid)
			continue
		new_title_seen[str(n.title)] = true
		new_text_seen[str(n.text)] = true
	check(new_title_seen.size() == NEW_NOTE_IDS.size() and new_text_seen.size() == NEW_NOTE_IDS.size(), "new notes have distinct titles and texts")

	# every line of new content appears once in all of data/
	var new_strings: Array = []
	for qid in NEW_SIDE_QUESTS:
		var def: Variant = by_id.get(qid)
		if not def is Dictionary:
			continue
		for k in ["title", "summary", "complete_text"]:
			new_strings.append(str((def as Dictionary).get(k, "")))
		for st in (def as Dictionary).get("steps", []):
			if st is Dictionary:
				new_strings.append(str(st.get("text", "")))
		for p in (def as Dictionary).get("outcome_props", []):
			if p is Dictionary:
				new_strings.append(str(p.get("label", "")))
	for nid in NEW_NOTE_IDS:
		var n: Variant = notes_by_id.get(nid)
		if n is Dictionary:
			new_strings.append(str(n.title))
			new_strings.append(str(n.text))
	for npc_id in NEW_DIALOGUE_NODES.keys():
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/dialogue_%s.json" % npc_id))
		if not d is Dictionary:
			continue
		var nodes: Dictionary = d.get("nodes", {}) if d.get("nodes") is Dictionary else {}
		for nid in NEW_DIALOGUE_NODES[npc_id]:
			var node: Variant = nodes.get(nid)
			if not node is Dictionary:
				new_strings.append("")
				continue
			for line in (node as Dictionary).get("lines", []):
				if line is Dictionary:
					new_strings.append(str(line.get("text", "")))
			for ch in (node as Dictionary).get("choices", []):
				if ch is Dictionary:
					var t := str(ch.get("text", ""))
					if t != TRADE_CHOICE:
						new_strings.append(t)
	var all_strings := _all_data_strings()
	var counts := {}
	for s in all_strings:
		if s is String:
			counts[s] = int(counts.get(s, 0)) + 1
	var reused: Array = []
	var seen_new := {}
	for s in new_strings:
		if not s is String or str(s).strip_edges() == "" or seen_new.has(s):
			continue
		seen_new[s] = true
		if int(counts.get(s, 0)) != 1:
			reused.append("%s (x%d)" % [str(s).substr(0, 32), int(counts.get(s, 0))])
	check(reused.is_empty(), "no line of the new quest, note or dialogue text is used twice anywhere in data/ (%d new lines checked; reused: %s)" % [seen_new.size(), str(reused.slice(0, 4))])

func _check_name_map() -> void:
	var nm: Dictionary = name_map
	var m_items: Variant = nm.get("items")
	var items_ok: bool = m_items is Dictionary
	if m_items is Dictionary:
		for id in item_ids.keys():
			var e: Variant = m_items.get(id)
			if not (e is Dictionary and _is_str(e.get("name")) and _is_str(e.get("description"))):
				items_ok = false
		for id in m_items.keys():
			if not item_ids.has(id):
				items_ok = false
	check(items_ok, "name_map: items covers every item id with name and description (%d mapped, %d items)" % [m_items.size() if m_items is Dictionary else -1, item_ids.size()])

	var m_enemies: Variant = nm.get("enemies")
	var enemies_ok: bool = m_enemies is Dictionary
	if m_enemies is Dictionary:
		for id in enemy_ids.keys():
			var e: Variant = m_enemies.get(id)
			if not (e is Dictionary and _is_str(e.get("name")) and _is_str(e.get("description"))):
				enemies_ok = false
		for id in EXTRA_ENEMY_IDS:
			var e: Variant = m_enemies.get(id)
			if not (e is Dictionary and _is_str(e.get("name")) and _is_str(e.get("description"))):
				enemies_ok = false
		for id in ROSTER.keys():
			var e: Variant = m_enemies.get(id)
			if not (e is Dictionary and _is_str(e.get("name")) and _is_str(e.get("description"))):
				enemies_ok = false
			elif e.name != ROSTER[id]:
				enemies_ok = false
		for id in EXTRA_ENEMY_NAMES.keys():
			var e: Variant = m_enemies.get(id)
			if not (e is Dictionary and e.get("name") == EXTRA_ENEMY_NAMES[id]):
				enemies_ok = false
	check(enemies_ok, "name_map: enemies covers every enemy id, the five new enemies and the ten roster beasts with names and descriptions (%d mapped)" % (m_enemies.size() if m_enemies is Dictionary else -1))

	var m_sites: Variant = nm.get("sites")
	var sites_ok: bool = m_sites is Dictionary and m_sites.size() == sites.size()
	if m_sites is Dictionary:
		var mapped_sites := {}
		for k in m_sites.keys():
			if _is_str(m_sites[k]):
				mapped_sites[m_sites[k]] = true
		for s in sites:
			if not mapped_sites.has(s):
				sites_ok = false
	check(sites_ok, "name_map: sites maps every landmarks site to a new name (%d mapped)" % (m_sites.size() if m_sites is Dictionary else -1))

	for group in ["herbs", "pills", "insights"]:
		var g: Variant = nm.get(group)
		var ok: bool = g is Dictionary and g.size() == 8
		if g is Dictionary:
			for id in g.keys():
				var e: Variant = g[id]
				if not (_snake(id) and e is Dictionary and _is_str(e.get("name")) and _is_str(e.get("description"))):
					ok = false
		check(ok, "name_map: %s has 8 snake-named entries with name and description (%d)" % [group, g.size() if g is Dictionary else -1])
	check(_is_str(nm.get("comprehension_word")), "name_map: comprehension_word is the word shown for comprehension progress (%s)" % str(nm.get("comprehension_word")))

func _check_bestiary() -> void:
	var ok: bool = bestiary is Array and bestiary.size() == 13
	var seen := {}
	var by_id := {}
	if bestiary is Array:
		for b in bestiary:
			if not b is Dictionary:
				ok = false
				continue
			if not (_snake(b.get("id")) and _is_str(b.get("name")) and _is_str(b.get("habitat"))):
				ok = false
			if b.get("id") is String:
				if seen.has(b.id):
					ok = false
				seen[b.id] = true
				by_id[b.id] = b
			if not _is_int(b.get("danger")) or int(b.danger) < 1 or int(b.danger) > 5:
				ok = false
			var l: Variant = b.get("lore")
			if not (l is String and l.length() >= 200 and l.length() <= 500):
				ok = false
	check(ok, "bestiary: 13 beasts with unique ids, name, habitat, danger 1-5 and 200-500 char lore")
	for id in ROSTER.keys():
		var b: Variant = by_id.get(id)
		check(b is Dictionary and b.get("name") == ROSTER[id], "bestiary: roster beast %s is named '%s'" % [id, ROSTER[id]])
	for id in EXTRA_ENEMY_NAMES.keys():
		var b: Variant = by_id.get(id)
		check(b is Dictionary and b.get("name") == EXTRA_ENEMY_NAMES[id], "bestiary: %s is named '%s'" % [id, EXTRA_ENEMY_NAMES[id]])
	var king_ok := true
	for id in KING_IDS:
		var b: Variant = by_id.get(id)
		if not (b is Dictionary and b.get("lore") is String and b.lore.to_lower().find("beast king") != -1):
			king_ok = false
	check(king_ok, "bestiary: both tier-four king beasts are named as Beast Kings in their lore")

func _check_forbidden() -> void:
	# lore prose: ids and rename_suggestions.old quote enemy ids / old names, so they are skipped
	var lore_text: Array = []
	if lore is Dictionary:
		for k in ["title", "premise", "old_world_term"]:
			_strings_in(lore.get(k), lore_text)
		if lore.get("currency") is Dictionary:
			_strings_in(lore.currency.get("name"), lore_text)
			_strings_in(lore.currency.get("description"), lore_text)
		if lore.get("timeline") is Array:
			for e in lore.timeline:
				if e is Dictionary:
					_strings_in(e.get("event"), lore_text)
		if lore.get("places") is Array:
			for p in lore.places:
				if p is Dictionary:
					_strings_in(p.get("name"), lore_text)
					_strings_in(p.get("description"), lore_text)
		if lore.get("factions") is Array:
			for f in lore.factions:
				if f is Dictionary:
					for k in ["name", "short_name", "description", "belief", "look", "attitude_to_player"]:
						_strings_in(f.get(k), lore_text)
		if lore.get("characters") is Array:
			for c in lore.characters:
				if c is Dictionary:
					for k in ["name", "role", "description", "voice"]:
						_strings_in(c.get(k), lore_text)
		if lore.get("terms") is Array:
			for t in lore.terms:
				if t is Dictionary:
					_strings_in(t.get("term"), lore_text)
					_strings_in(t.get("meaning"), lore_text)
		if lore.get("rename_suggestions") is Array:
			for r in lore.rename_suggestions:
				if r is Dictionary:
					for k in ["file", "new", "why"]:
						_strings_in(r.get(k), lore_text)
	var lore_bad := _bad_words(lore_text)
	check(lore_bad.is_empty(), "forbidden words: lore prose clean (found: %s)" % str(lore_bad))

	var notes_bad: Array = []
	var notes_strings: Array = []
	if notes is Array:
		for n in notes:
			if n is Dictionary:
				for k in ["id", "title", "text", "site"]:
					notes_strings.append(str(n.get(k, "")))
	notes_bad = _bad_words(notes_strings)
	check(notes_bad.is_empty(), "forbidden words: notes_story clean (found: %s)" % str(notes_bad))

	var quest_strings: Array = []
	if quests is Array:
		for q in quests:
			if q is Dictionary and q.get("giver") == "npc":
				# legacy target ids (rust_hound, scrap_*) are checked separately; only player-visible text is prose
				for k in ["title", "summary", "complete_text"]:
					_strings_in(q.get(k), quest_strings)
				if q.get("steps") is Array:
					for st in q.steps:
						if st is Dictionary:
							_strings_in(st.get("text"), quest_strings)
	var quest_bad := _bad_words(quest_strings)
	check(quest_bad.is_empty(), "forbidden words: npc quest text clean, caps key allowed (found: %s)" % str(quest_bad.slice(0, 5)))

	var nm_strings: Array = []
	_strings_in(name_map, nm_strings)
	var nm_bad := _bad_words(nm_strings)
	check(nm_bad.is_empty(), "forbidden words: name_map values clean (found: %s)" % str(nm_bad))

	var best_strings: Array = []
	_strings_in(bestiary, best_strings)
	var best_bad := _bad_words(best_strings)
	check(best_bad.is_empty(), "forbidden words: bestiary clean (found: %s)" % str(best_bad))
