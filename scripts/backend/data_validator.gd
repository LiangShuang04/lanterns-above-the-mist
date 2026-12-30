class_name DataValidator
## Checks every game-content file in data/ against its schema: required keys, types, ranges,
## enums, duplicate ids, and cross-file references (enemy loot must name items that exist).
## Pure functions: give it a folder, get back a list of human-readable errors ([] = all good).
## Run from the command line with tools/validate_data.gd.

const FILES := ["items", "enemies", "elites", "enemy_names", "barks", "enemy_barks", "sounds", "ui_text", "survival", "landmarks", "quests", "recipes", "movesets"]

const CATEGORIES := ["weapon", "armor", "tool", "consumable", "material", "junk"]
const RARITIES := ["common", "uncommon", "rare", "epic", "legendary"]
const SHAPES := ["box", "cylinder", "can", "jar", "bottle", "pipe", "rod", "blade", "sphere", "bundle", "bag", "crate", "sheet"]
const WHERE := ["ruin", "car", "barrels", "track", "open"]
const STAT_RANGES := {"damage": [0.0, 200.0], "attackSpeed": [0.1, 5.0], "armor": [0.0, 100.0], "heal": [-100.0, 100.0], "radiation": [-100.0, 100.0], "water": [-100.0, 100.0], "food": [-100.0, 100.0]}
const FACTIONS := ["beast", "raider", "ghoul", "construct"]
const BEHAVIOURS := ["rusher", "flanker", "thrower", "pack", "brute", "ambusher"]
const BUILDS := ["humanoid", "quadruped", "crawler", "hulk"]
const EFFECTS := ["none", "burning", "irradiated", "armored", "frenzied", "regenerating", "explosive_death", "shielded"]
## world.gd lays out exactly this many ruins, named Ruin00..Ruin19.
const RUIN_COUNT := 20
const ENEMY_BARK_KINDS := ["alert", "attack", "hurt", "death", "idle", "player_low_health"]
const ENEMY_BARK_OPTIONAL := ["flee"]
const GIVERS := ["radio", "note", "npc"]
const STEP_TYPES := ["collect", "kill", "visit", "read"]
const STATIONS := ["hands", "workbench", "campfire"]
const UNLOCKS := ["start", "found_note", "quest"]
const ARCHETYPES := ["fists", "knife", "blade", "blunt", "heavy", "spear", "torch"]
const SPECIALS := ["none", "bleed", "burn", "pierce", "stagger"]
const BARK_KINDS := ["alert", "attack", "hurt", "death", "idle"]
const WAVES := ["sine", "square", "saw", "triangle", "noise", "brown"]
const FILTERS := ["lowpass", "highpass", "bandpass"]
const UI_LISTS := ["loading_tips", "death_messages", "pause_quotes", "low_health", "pack_full"]
## Every sound event the game asks for (contract); sounds.json must have each.
const SOUND_EVENTS := ["step_sand", "step_concrete", "step_metal", "jump", "land_soft", "land_hard", "pickup", "drop", "equip", "ui_open", "ui_close", "ui_click", "ui_error", "use_item", "swing_light", "swing_heavy", "hit_flesh", "hit_metal", "hit_block", "player_hurt", "player_death", "enemy_alert", "enemy_attack", "enemy_hurt", "enemy_death", "beast_growl", "construct_whir", "gust"]

var errors: Array[String] = []
var _where := ""

## Validates every file in `dir`; returns the errors. A missing file is an error.
static func validate_dir(dir := "res://data") -> Array[String]:
	var v := DataValidator.new()
	var data := {}
	for f in FILES:
		var path := "%s/%s.json" % [dir, f]
		v._where = f + ".json"
		if not FileAccess.file_exists(path):
			v._err("file missing (%s)" % path)
			continue
		var json := JSON.new()
		if json.parse(FileAccess.get_file_as_string(path)) != OK:
			v._err("not valid JSON, line %d: %s" % [json.get_error_line(), json.get_error_message()])
			continue
		data[f] = json.data
	var item_ids := {}
	if data.has("items"):
		v._where = "items.json"
		item_ids = v.check_items(data.items)
	var enemy_ids := {}
	if data.has("enemies"):
		v._where = "enemies.json"
		enemy_ids = v.check_enemies(data.enemies, item_ids)
	if data.has("elites"):
		v._where = "elites.json"
		v.check_elites(data.elites)
	if data.has("enemy_names"):
		v._where = "enemy_names.json"
		v.check_enemy_names(data.enemy_names)
	if data.has("landmarks"):
		v._where = "landmarks.json"
		v.check_landmarks(data.landmarks)
	if data.has("enemy_barks"):
		v._where = "enemy_barks.json"
		v.check_enemy_barks(data.enemy_barks, enemy_ids)
	var sites := {}
	if data.get("landmarks") is Dictionary and data.landmarks.get("sites") is Array:
		for s in data.landmarks.sites:
			if s is Dictionary and s.get("name") is String:
				sites[s.name] = true
	var crafted := {}
	if data.has("recipes"):
		v._where = "recipes.json"
		crafted = v.check_recipes(data.recipes, item_ids)
	var story_notes := {}
	var notes_path := "%s/notes_story.json" % dir
	if FileAccess.file_exists(notes_path):
		v._where = "notes_story.json"
		var nj := JSON.new()
		if nj.parse(FileAccess.get_file_as_string(notes_path)) != OK:
			v._err("not valid JSON, line %d: %s" % [nj.get_error_line(), nj.get_error_message()])
		elif not nj.data is Array:
			v._err("expected an array of story notes")
		else:
			for n in nj.data:
				if n is Dictionary and n.get("id") is String:
					story_notes[n.id] = true
	var bestiary_ids := {}
	var bestiary_path := "%s/bestiary.json" % dir
	if FileAccess.file_exists(bestiary_path):
		var bj := JSON.new()
		if bj.parse(FileAccess.get_file_as_string(bestiary_path)) == OK and bj.data is Array:
			for e in bj.data:
				if e is Dictionary and e.get("id") is String:
					bestiary_ids[e.id] = true
	if data.has("quests"):
		v._where = "quests.json"
		v.check_quests(data.quests, item_ids, enemy_ids, sites, crafted, data.get("enemies", []), story_notes, bestiary_ids)
	if data.has("movesets"):
		v._where = "movesets.json"
		v.check_movesets(data.movesets, item_ids, data.get("sounds", {}))
	if data.has("barks"):
		v._where = "barks.json"
		v.check_barks(data.barks)
	if data.has("sounds"):
		v._where = "sounds.json"
		v.check_sounds(data.sounds)
	if data.has("ui_text"):
		v._where = "ui_text.json"
		v.check_ui_text(data.ui_text)
	if data.has("survival"):
		v._where = "survival.json"
		v.check_survival(data.survival)
	return v.errors

# --- items ---------------------------------------------------------------

func check_items(d: Variant) -> Dictionary:
	var ids := {}
	if not d is Array or d.is_empty():
		_err("expected a non-empty array of items")
		return ids
	for i in d.size():
		var it: Variant = d[i]
		var at := "item %d" % i
		if not it is Dictionary:
			_err("%s: not an object" % at)
			continue
		if _str(it, "id", at):
			at = it.id
			_id_ok(it.id, at)
			if ids.has(it.id):
				_err("%s: duplicate id" % at)
			ids[it.id] = it
		_str(it, "name", at)
		_str(it, "description", at)
		_enum(it, "category", CATEGORIES, at)
		_enum(it, "rarity", RARITIES, at)
		_num(it, "value", at, 0, 100000)
		_num(it, "weight", at, 0, 100)
		_int(it, "stack", at, 1, 999)
		if _dict(it, "stats", at):
			for k in it.stats:
				if not STAT_RANGES.has(k):
					_err("%s: unknown stat '%s'" % [at, k])
				else:
					_num(it.stats, k, at + ".stats", STAT_RANGES[k][0], STAT_RANGES[k][1])
			if it.get("category") == "weapon" and not it.stats.has("damage"):
				_err("%s: a weapon needs stats.damage" % at)
		# readable notes: "readable": true with a "text" of 80-520 characters
		if it.has("readable") and not it.readable is bool:
			_err("%s: 'readable' must be true or false" % at)
		elif it.get("readable", false):
			if _str(it, "text", at) and (it.text.length() < 80 or it.text.length() > 520):
				_err("%s: 'text' is %d characters, must be 80-520" % [at, it.text.length()])
		elif it.has("text"):
			_err("%s: has 'text' but is not readable" % at)
		if _dict(it, "look", at):
			var lk: Dictionary = it.look
			_enum(lk, "shape", SHAPES, at + ".look")
			_vec(lk, "size", 3, at + ".look", 0.001, 5.0)
			_color(lk, "color", at + ".look")
			_num(lk, "metal", at + ".look", 0, 1)
			_num(lk, "rough", at + ".look", 0, 1)
		if _dict(it, "spawn", at):
			_enum_list(it.spawn, "where", WHERE, at + ".spawn", true)
			_int(it.spawn, "count", at + ".spawn", 0, 100)
	return ids

# --- enemies -------------------------------------------------------------

func check_enemies(d: Variant, item_ids: Dictionary) -> Dictionary:
	var ids := {}
	if not d is Array or d.is_empty():
		_err("expected a non-empty array of enemies")
		return ids
	for i in d.size():
		var e: Variant = d[i]
		var at := "enemy %d" % i
		if not e is Dictionary:
			_err("%s: not an object" % at)
			continue
		if _str(e, "id", at):
			at = e.id
			_id_ok(e.id, at)
			if ids.has(e.id):
				_err("%s: duplicate id" % at)
			ids[e.id] = true
		_str(e, "name", at)
		_str(e, "description", at)
		_enum(e, "faction", FACTIONS, at)
		_enum(e, "behaviour", BEHAVIOURS, at)
		_int(e, "tier", at, 1, 5)
		_num(e, "health", at, 1, 2000)
		_num(e, "damage", at, 0, 200)
		_num(e, "move_speed", at, 0.5, 15)
		_num(e, "attack_range", at, 0.5, 30)
		_num(e, "attack_cooldown", at, 0.1, 10)
		_num(e, "windup", at, 0.15, 3)  # every attack has a readable telegraph
		_num(e, "sight_range", at, 2, 80)
		if _vec(e, "pack_size", 2, at, 1, 12, true) and e.pack_size[0] > e.pack_size[1]:
			_err("%s: pack_size min > max" % at)
		if _dict(e, "body", at):
			var b: Dictionary = e.body
			_enum(b, "build", BUILDS, at + ".body")
			_num(b, "height", at + ".body", 0.2, 5)
			_color(b, "color", at + ".body")
			_color(b, "accent", at + ".body")
			_str_list(b, "features", at + ".body", false)
		if not e.get("loot") is Array:
			_err("%s: loot must be an array" % at)
		else:
			for j in e.loot.size():
				var l: Variant = e.loot[j]
				var la := "%s.loot[%d]" % [at, j]
				if not l is Dictionary:
					_err("%s: not an object" % la)
					continue
				if _str(l, "id", la) and not item_ids.is_empty() and not item_ids.has(l.id):
					_err("%s: unknown item '%s'" % [la, l.id])
				_num(l, "chance", la, 0.0, 1.0)
				if _vec(l, "count", 2, la, 1, 99, true) and l.count[0] > l.count[1]:
					_err("%s: count min > max" % la)
		if _dict(e, "spawn", at):
			_enum_list(e.spawn, "where", WHERE, at + ".spawn", true)
			_int(e.spawn, "groups", at + ".spawn", 0, 20)
	return ids

# --- elites: [{id, prefix, description, factions[], *_mult, tint, effect, effect_value, loot_bonus, spawn_chance}]

func check_elites(d: Variant) -> void:
	if not d is Array or d.is_empty():
		_err("expected a non-empty array of elite variants")
		return
	var ids := {}
	var prefixes := {}
	for i in d.size():
		var e: Variant = d[i]
		var at := "elite %d" % i
		if not e is Dictionary:
			_err("%s: not an object" % at)
			continue
		if _str(e, "id", at):
			at = e.id
			_id_ok(e.id, at)
			if ids.has(e.id):
				_err("%s: duplicate id" % at)
			ids[e.id] = true
		if _str(e, "prefix", at):
			if prefixes.has(e.prefix):
				_err("%s: duplicate prefix '%s'" % [at, e.prefix])
			prefixes[e.prefix] = true
		_str(e, "description", at)
		_enum_list(e, "factions", FACTIONS, at, true)
		_num(e, "health_mult", at, 0.5, 4.0)
		_num(e, "damage_mult", at, 0.5, 4.0)
		_num(e, "speed_mult", at, 0.5, 2.0)
		_num(e, "windup_mult", at, 0.5, 2.0)  # an elite still telegraphs its blows
		_color(e, "tint", at)
		_enum(e, "effect", EFFECTS, at)
		_num(e, "effect_value", at, 0, 100)
		_num(e, "loot_bonus", at, 1.0, 5.0)
		_num(e, "spawn_chance", at, 0.0, 0.5)

# --- enemy_names: {faction: [name]}, no name in two factions ------------------------

func check_enemy_names(d: Variant) -> void:
	if not d is Dictionary or d.is_empty():
		_err("expected an object of faction name lists")
		return
	var faction_of := {}
	for f in d:
		if not f in FACTIONS:
			_err("unknown faction '%s', expected one of %s" % [f, FACTIONS])
		_str_list(d, f, "enemy_names", true, 40)
		if d[f] is Array:
			for n in d[f]:
				if n is String and faction_of.has(n) and faction_of[n] != f:
					_err("'%s' is in both %s and %s" % [n, faction_of[n], f])
				faction_of[n] = f

# --- landmarks: {ruins: {RuinNN: {name, description}}, sites: [{name, ruins[], description}]}

func check_landmarks(d: Variant) -> void:
	if not d is Dictionary:
		_err("expected an object")
		return
	var names := {}
	if _dict(d, "ruins", "landmarks"):
		for i in RUIN_COUNT:
			if not d.ruins.has("Ruin%02d" % i):
				_err("ruins: missing Ruin%02d" % i)
		for r in d.ruins:
			var at := "ruins.%s" % r
			if not r is String or not r.begins_with("Ruin") or not r.substr(4).is_valid_int() or r.length() != 6 or int(r.substr(4)) >= RUIN_COUNT:
				_err("%s: not a ruin id (Ruin00-Ruin%02d)" % [at, RUIN_COUNT - 1])
			if not d.ruins[r] is Dictionary:
				_err("%s: not an object" % at)
				continue
			if _str(d.ruins[r], "name", at):
				if names.has(d.ruins[r].name):
					_err("%s: name '%s' already used by %s" % [at, d.ruins[r].name, names[d.ruins[r].name]])
				names[d.ruins[r].name] = r
			_str(d.ruins[r], "description", at)
	if not d.get("sites") is Array:
		_err("landmarks: 'sites' must be an array")
		return
	var site_of := {}
	var site_names := {}
	for i in d.sites.size():
		var s: Variant = d.sites[i]
		var at := "sites[%d]" % i
		if not s is Dictionary:
			_err("%s: not an object" % at)
			continue
		if _str(s, "name", at):
			at = "site '%s'" % s.name
			if site_names.has(s.name):
				_err("%s: duplicate site name" % at)
			site_names[s.name] = true
		_str(s, "description", at)
		if not s.get("ruins") is Array or s.ruins.is_empty():
			_err("%s: 'ruins' must be a non-empty array" % at)
			continue
		for r in s.ruins:
			if not d.get("ruins") is Dictionary or not d.ruins.has(r):
				_err("%s: unknown ruin '%s'" % [at, r])
			elif site_of.has(r):
				_err("%s: %s is already in %s" % [at, r, site_of[r]])
			else:
				site_of[r] = at

# --- enemy_barks: {enemy id: {alert|attack|hurt|death|idle|player_low_health: [line], flee?}}

func check_enemy_barks(d: Variant, enemy_ids: Dictionary) -> void:
	if not d is Dictionary or d.is_empty():
		_err("expected an object of enemy ids")
		return
	for e in enemy_ids:
		if not d.has(e):
			_err("no barks for enemy '%s'" % e)
	for e in d:
		if not enemy_ids.is_empty() and not enemy_ids.has(e):
			_err("%s: not an enemy id" % e)
		if not d[e] is Dictionary:
			_err("%s: expected an object of bark kinds" % e)
			continue
		for kind in d[e]:
			if not kind in ENEMY_BARK_KINDS and not kind in ENEMY_BARK_OPTIONAL:
				_err("%s: unknown bark kind '%s'" % [e, kind])
		for kind in ENEMY_BARK_KINDS:
			_str_list(d[e], kind, e, true, 140)
		for kind in ENEMY_BARK_OPTIONAL:
			if d[e].has(kind):
				_str_list(d[e], kind, e, true, 140)

# --- recipes: [{id, output, output_count, inputs [{id, count}], time, station, unlock}] ---

## Returns the set of item ids some recipe makes.
func check_recipes(d: Variant, items: Dictionary) -> Dictionary:
	var made := {}
	if not d is Array or d.is_empty():
		_err("expected a non-empty array of recipes")
		return made
	var ids := {}
	for i in d.size():
		var r: Variant = d[i]
		var at := "recipe %d" % i
		if not r is Dictionary:
			_err("%s: not an object" % at)
			continue
		if _str(r, "id", at):
			at = r.id
			_id_ok(r.id, at)
			if ids.has(r.id):
				_err("%s: duplicate id" % at)
			ids[r.id] = true
		var out_ok := _str(r, "output", at)
		if out_ok and not items.is_empty() and not items.has(r.output):
			_err("%s: unknown output item '%s'" % [at, r.output])
			out_ok = false
		if out_ok:
			made[r.output] = true
		if _int(r, "output_count", at, 1, 50) and out_ok and items.has(r.output) and int(r.output_count) > int(items[r.output].get("stack", 1)):
			_err("%s: output_count %d is more than one stack of %s (%d)" % [at, int(r.output_count), r.output, int(items[r.output].get("stack", 1))])
		_num(r, "time", at, 0.1, 120)
		_enum(r, "station", STATIONS, at)
		_enum(r, "unlock", UNLOCKS, at)
		if not r.get("inputs") is Array or r.inputs.is_empty():
			_err("%s: inputs must be a non-empty array" % at)
			continue
		var seen := {}
		for j in r.inputs.size():
			var inp: Variant = r.inputs[j]
			var ia := "%s.inputs[%d]" % [at, j]
			if not inp is Dictionary:
				_err("%s: not an object" % ia)
				continue
			if _str(inp, "id", ia):
				if not items.is_empty() and not items.has(inp.id):
					_err("%s: unknown item '%s'" % [ia, inp.id])
				if seen.has(inp.id):
					_err("%s: %s listed twice" % [ia, inp.id])
				if inp.id == r.get("output"):
					_err("%s: the output is also an input" % ia)
				seen[inp.id] = true
			_int(inp, "count", ia, 1, 99)
	return made

# --- quests ----------------------------------------------------------------------

func check_quests(d: Variant, items: Dictionary, enemies: Dictionary, sites: Dictionary, crafted: Dictionary, enemy_list: Variant, story_notes := {}, bestiary_ids := {}) -> void:
	if not d is Array or d.is_empty():
		_err("expected a non-empty array of quests")
		return
	# where an item can come from: the ground, a recipe, or an enemy's loot
	var obtainable := crafted.duplicate()
	for id in items:
		if items[id] is Dictionary and float(items[id].get("spawn", {}).get("count", 0)) > 0:
			obtainable[id] = true
	if enemy_list is Array:
		for e in enemy_list:
			if e is Dictionary and e.get("loot") is Array:
				for l in e.loot:
					if l is Dictionary and l.get("id") is String:
						obtainable[l.id] = true
	var ids := {}
	var titles := {}
	var start_notes := {}
	for i in d.size():
		var q: Variant = d[i]
		var at := "quest %d" % i
		if not q is Dictionary:
			_err("%s: not an object" % at)
			continue
		if _str(q, "id", at):
			at = q.id
			_id_ok(q.id, at)
			if ids.has(q.id):
				_err("%s: duplicate id" % at)
			ids[q.id] = true
		if _str(q, "title", at):
			if titles.has(q.title):
				_err("%s: duplicate title '%s'" % [at, q.title])
			titles[q.title] = true
		_str(q, "summary", at)
		_str(q, "complete_text", at)
		if _enum(q, "giver", GIVERS, at):
			if q.giver in ["radio", "npc"] and q.get("start_note") != null:
				_err("%s: a %s quest has start_note null" % [at, q.giver])
			elif q.giver == "note":
				if not q.get("start_note") is String or not _readable(items, q.start_note):
					_err("%s: start_note '%s' is not a readable item" % [at, q.get("start_note")])
				elif start_notes.has(q.start_note):
					_err("%s: start_note %s already starts %s" % [at, q.start_note, start_notes[q.start_note]])
				else:
					start_notes[q.start_note] = at
		if not q.get("steps") is Array or q.steps.is_empty():
			_err("%s: steps must be a non-empty array" % at)
		else:
			for j in q.steps.size():
				var st: Variant = q.steps[j]
				var sa := "%s.steps[%d]" % [at, j]
				if not st is Dictionary:
					_err("%s: not an object" % sa)
					continue
				_str(st, "text", sa)
				var counted := _int(st, "count", sa, 1, 99)
				if not _enum(st, "type", STEP_TYPES, sa) or not _str(st, "target", sa):
					continue
				match st.type:
					"collect":
						if not items.is_empty() and not items.has(st.target):
							_err("%s: unknown item '%s'" % [sa, st.target])
						elif not items.is_empty() and not obtainable.has(st.target):
							_err("%s: %s never spawns, drops or gets crafted" % [sa, st.target])
						elif counted and items.has(st.target) and int(st.count) > 24 * int(items[st.target].get("stack", 1)):
							_err("%s: count %d cannot fit in the pack" % [sa, int(st.count)])
					"kill":
						if not enemies.is_empty() and not enemies.has(st.target) and not bestiary_ids.has(st.target):
							_err("%s: unknown enemy '%s'" % [sa, st.target])
					"visit":
						if not sites.has(st.target):
							_err("%s: unknown landmarks site '%s'" % [sa, st.target])
					"read":
						if not _readable(items, st.target) and not story_notes.has(st.target) and not _talk_flag(st.target):
							_err("%s: '%s' is not a readable item, story note or talk_ flag" % [sa, st.target])
				if st.type in ["visit", "read"] and counted and int(st.count) != 1:
					_err("%s: a %s step has count 1" % [sa, st.type])
		if _dict(q, "reward", at):
			_int(q.reward, "caps", at + ".reward", 0, 10000)
			if not q.reward.get("items") is Array:
				_err("%s.reward: items must be an array" % at)
			else:
				for r in q.reward.items:
					if not r is Dictionary or not r.get("id") is String:
						_err("%s.reward: bad item entry %s" % [at, r])
						continue
					if not items.is_empty() and not items.has(r.id):
						_err("%s.reward: unknown item '%s'" % [at, r.id])
					_int(r, "count", at + ".reward." + r.id, 1, 50)

func _readable(items: Dictionary, id: Variant) -> bool:
	return id is String and items.get(id) is Dictionary and items[id].get("readable", false) == true

func _talk_flag(id: Variant) -> bool:
	if not id is String or not id.begins_with("talk_") or id.length() <= 5:
		return false
	var s: String = id
	for i in range(5, s.length()):
		var code: int = s.unicode_at(i)
		if not ((code >= 97 and code <= 122) or code == 95):
			return false
	return true

# --- movesets: {weapon id | "fists": {archetype, reach, arc, light, heavy, combo, hit_sound, swing, special}}

func check_movesets(d: Variant, items: Dictionary, sounds: Variant) -> void:
	if not d is Dictionary or d.is_empty():
		_err("expected an object of weapon movesets")
		return
	if not d.has("fists"):
		_err("no moveset for bare fists ('fists')")
	for id in items:
		if items[id] is Dictionary and items[id].get("category") == "weapon" and not d.has(id):
			_err("weapon '%s' has no moveset" % id)
	for id in d:
		var m: Variant = d[id]
		var at: String = id
		if id != "fists" and not items.is_empty() and (not items.has(id) or items[id].get("category") != "weapon"):
			_err("%s: not a weapon item" % at)
		if not m is Dictionary:
			_err("%s: not an object" % at)
			continue
		_enum(m, "archetype", ARCHETYPES, at)
		_num(m, "reach", at, 0.3, 4.0)
		_num(m, "arc", at, 10, 360)
		_int(m, "combo", at, 1, 6)
		_enum(m, "special", SPECIALS, at)
		for k in ["hit_sound", "swing"]:
			if _str(m, k, at) and sounds is Dictionary and not sounds.is_empty() and not sounds.has(m[k]):
				_err("%s: '%s' = %s is not a sound event" % [at, k, m[k]])
		for kind in ["light", "heavy"]:
			if not _dict(m, kind, at):
				continue
			var a: Dictionary = m[kind]
			var ka := "%s.%s" % [at, kind]
			_num(a, "windup", ka, 0.05, 2.0)  # a visible telegraph, never instant
			_num(a, "active", ka, 0.02, 1.0)
			_num(a, "recover", ka, 0.05, 3.0)
			_num(a, "stamina", ka, 0, 100)
			_num(a, "knockback", ka, 0, 20)
			_num(a, "hitstop", ka, 0, 0.3)
		if m.get("light") is Dictionary and m.get("heavy") is Dictionary and is_number(m.light.get("windup")) and is_number(m.heavy.get("windup")) and m.heavy.windup < m.light.windup:
			_err("%s: heavy windup is shorter than light" % at)

# --- barks: {voice: {alert|attack|hurt|death|idle: [line]}} ----------------

func check_barks(d: Variant) -> void:
	if not d is Dictionary or d.is_empty():
		_err("expected an object of voices")
		return
	for voice in d:
		var v: Variant = d[voice]
		if not v is Dictionary:
			_err("%s: expected an object of bark kinds" % voice)
			continue
		for kind in v:
			if not kind in BARK_KINDS:
				_err("%s: unknown bark kind '%s'" % [voice, kind])
		for kind in BARK_KINDS:
			_str_list(v, kind, voice, true, 140)

# --- sounds: {event: {duration, variants, gain, layers[]}} ------------------

func check_sounds(d: Variant) -> void:
	if not d is Dictionary or d.is_empty():
		_err("expected an object of sound events")
		return
	for ev in SOUND_EVENTS:
		if not d.has(ev):
			_err("missing event '%s'" % ev)
	for ev in d:
		var s: Variant = d[ev]
		if not s is Dictionary:
			_err("%s: not an object" % ev)
			continue
		_num(s, "duration", ev, 0.01, 10)
		_int(s, "variants", ev, 1, 16)
		_num(s, "gain", ev, 0, 1)
		if not s.get("layers") is Array or s.layers.is_empty():
			_err("%s: layers must be a non-empty array" % ev)
			continue
		for j in s.layers.size():
			var l: Variant = s.layers[j]
			var la := "%s.layers[%d]" % [ev, j]
			if not l is Dictionary:
				_err("%s: not an object" % la)
				continue
			_enum(l, "wave", WAVES, la)
			# noise layers are shaped by their filter alone; freq is only required on pitched waves
			if (l as Dictionary).has("freq") or not str((l as Dictionary).get("wave", "")) in ["noise", "brown"]:
				_vec(l, "freq", 2, la, 1, 20000)
			_num(l, "attack", la, 0, 5)
			_num(l, "decay", la, 0.001, 10)
			_num(l, "gain", la, 0, 1)
			_num(l, "delay", la, 0, 5)
			_num(l, "pitch_jitter", la, 0, 1)
			if l.has("filter"):
				if _dict(l, "filter", la):
					_enum(l.filter, "type", FILTERS, la + ".filter")
					_vec(l.filter, "hz", 2, la + ".filter", 10, 22000)
					_num(l.filter, "q", la + ".filter", 0.05, 30)

# --- ui_text ---------------------------------------------------------------

func check_ui_text(d: Variant) -> void:
	if not d is Dictionary:
		_err("expected an object")
		return
	for k in UI_LISTS:
		_str_list(d, k, "ui_text", true, 200)
	for k in ["game_title", "game_subtitle"]:
		if d.has(k) and (not d[k] is String or d[k].strip_edges().is_empty()):
			_err("ui_text.%s: expected a non-empty string" % k)
	if _dict(d, "level_names", "ui_text"):
		for k in d.level_names:
			if not d.level_names[k] is String or d.level_names[k].strip_edges().is_empty():
				_err("ui_text.level_names.%s: expected a non-empty string" % k)

# --- survival --------------------------------------------------------------

func check_survival(d: Variant) -> void:
	if not d is Dictionary:
		_err("expected an object")
		return
	_int(d, "version", "survival", 1, 1000)
	for need in ["water", "food"]:
		if _dict(d, need, "survival"):
			# full to empty in ~25 min: allow 15-45 min
			_num(d[need], "drain_per_min", "survival." + need, 100.0 / 45.0, 100.0 / 15.0)
			_num(d[need], "empty_damage_per_sec", "survival." + need, 0, 5)
	if _dict(d, "radiation", "survival"):
		_num(d.radiation, "hurt_above", "survival.radiation", 0, 99)
		_num(d.radiation, "damage_per_sec", "survival.radiation", 0, 10)
		_num(d.radiation, "decay_per_min", "survival.radiation", 0, 20)
	if _dict(d, "health", "survival"):
		_num(d.health, "regen_per_sec", "survival.health", 0, 5)
		for k in ["regen_needs_water_above", "regen_needs_food_above", "regen_max_radiation"]:
			_num(d.health, k, "survival.health", 0, 100)
	if _dict(d, "respawn", "survival"):
		_num(d.respawn, "health", "survival.respawn", 1, 100)
		for k in ["water", "food", "radiation"]:
			_num(d.respawn, k, "survival.respawn", 0, 100)

# --- helpers ---------------------------------------------------------------

func _err(msg: String) -> void:
	errors.append("%s: %s" % [_where, msg])

static func is_number(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))

func _id_ok(id: String, at: String) -> void:
	if not id.is_valid_ascii_identifier() or id != id.to_lower():
		_err("%s: id must be lower_snake_case" % at)

func _str(d: Dictionary, k: String, at: String) -> bool:
	if not d.get(k) is String or d[k].strip_edges().is_empty():
		_err("%s: '%s' must be a non-empty string" % [at, k])
		return false
	return true

func _num(d: Dictionary, k: String, at: String, lo: float, hi: float) -> bool:
	var v: Variant = d.get(k)
	if not is_number(v):
		_err("%s: '%s' must be a number" % [at, k])
		return false
	if float(v) < lo or float(v) > hi:
		_err("%s: '%s' = %s out of range [%s, %s]" % [at, k, v, lo, hi])
		return false
	return true

func _int(d: Dictionary, k: String, at: String, lo: int, hi: int) -> bool:
	if not _num(d, k, at, lo, hi):
		return false
	if float(d[k]) != floorf(float(d[k])):
		_err("%s: '%s' must be a whole number" % [at, k])
		return false
	return true

func _dict(d: Dictionary, k: String, at: String) -> bool:
	if not d.get(k) is Dictionary:
		_err("%s: '%s' must be an object" % [at, k])
		return false
	return true

func _enum(d: Dictionary, k: String, allowed: Array, at: String) -> bool:
	if not d.get(k) in allowed:
		_err("%s: '%s' = %s, expected one of %s" % [at, k, d.get(k), allowed])
		return false
	return true

func _enum_list(d: Dictionary, k: String, allowed: Array, at: String, non_empty: bool) -> void:
	var v: Variant = d.get(k)
	if not v is Array or (non_empty and v.is_empty()):
		_err("%s: '%s' must be a%s array" % [at, k, " non-empty" if non_empty else "n"])
		return
	for x in v:
		if not x in allowed:
			_err("%s: '%s' has %s, expected one of %s" % [at, k, x, allowed])

func _str_list(d: Dictionary, k: String, at: String, non_empty: bool, max_len := 1000) -> void:
	var v: Variant = d.get(k)
	if not v is Array or (non_empty and v.is_empty()):
		_err("%s: '%s' must be a%s array of strings" % [at, k, " non-empty" if non_empty else "n"])
		return
	var seen := {}
	for x in v:
		if not x is String or x.strip_edges().is_empty():
			_err("%s.%s: every entry must be a non-empty string" % [at, k])
		elif x.length() > max_len:
			_err("%s.%s: line longer than %d characters: %s" % [at, k, max_len, x.left(40)])
		elif seen.has(x):
			_err("%s.%s: duplicate line: %s" % [at, k, x.left(40)])
		else:
			seen[x] = true

func _vec(d: Dictionary, k: String, n: int, at: String, lo: float, hi: float, whole := false) -> bool:
	var v: Variant = d.get(k)
	if not v is Array or v.size() != n:
		_err("%s: '%s' must be an array of %d numbers" % [at, k, n])
		return false
	for x in v:
		if not is_number(x) or float(x) < lo or float(x) > hi or (whole and float(x) != floorf(float(x))):
			_err("%s: '%s' = %s, each must be a %s in [%s, %s]" % [at, k, v, "whole number" if whole else "number", lo, hi])
			return false
	return true

func _color(d: Dictionary, k: String, at: String) -> void:
	var v: Variant = d.get(k)
	if not v is String or not v.begins_with("#") or not Color.html_is_valid(v):
		_err("%s: '%s' must be a #rrggbb colour" % [at, k])
