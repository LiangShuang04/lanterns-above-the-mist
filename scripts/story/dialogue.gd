class_name Dialogue
extends RefCounted
## Data-driven dialogue runner: pure logic, no UI. Reads the dictionary shape of
## data/dialogue_<npc_id>.json (see TASK.md), validates it, walks start -> node ->
## choices -> next, checks conditions against the game state and runs effects.
## Unit-testable with a stand-in `state` (or a swapped GameState autoload).

signal ended
signal flag_set(flag: String)
signal shop_requested(shop_id: String)

const COND_KEYS := ["quest_active", "quest_done", "quest_not_started", "step", "flag", "not_flag", "has_item"]
const EFFECT_KEYS := ["start_quest", "flag", "give", "take", "caps", "spawn_boss", "shop"]
const SPEAKERS := ["npc", "player"]
const SPAWNER_PATH := "res://scripts/enemies/spawner.gd"
const LANDMARKS_PATH := "res://data/landmarks.json"

## Optional state override for tests; when null Game.state() is used.
var state: Object = null
## Optional world for spawn_boss; when null the state's `world` property is used.
var world: Node3D = null

var data: Dictionary = {}
var _current := ""
var _local_flags := {}

static func load_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		push_warning("Dialogue: missing file %s" % path)
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		push_warning("Dialogue: %s is not a JSON object" % path)
		return {}
	var errors := validate(parsed)
	if not errors.is_empty():
		for e in errors:
			push_warning("Dialogue: %s: %s" % [path, e])
		return {}
	return parsed

static func validate(d: Dictionary) -> PackedStringArray:
	var errors := PackedStringArray()
	if not d.get("npc") is String or str(d.get("npc", "")).strip_edges().is_empty():
		errors.append("missing npc id")
	if not d.get("name") is String or str(d.get("name", "")).strip_edges().is_empty():
		errors.append("missing name")
	var nodes_v: Variant = d.get("nodes")
	if not nodes_v is Dictionary or (nodes_v as Dictionary).is_empty():
		errors.append("missing nodes")
		return errors
	var nodes: Dictionary = nodes_v
	var start_v: Variant = d.get("start")
	if not start_v is Array:
		errors.append("missing start")
	elif (start_v as Array).is_empty():
		errors.append("start is empty")
	else:
		var si := 0
		for entry in start_v:
			if not entry is Dictionary:
				errors.append("start[%d] must be an object" % si)
				si += 1
				continue
			if not entry.get("node") is String or not nodes.has(entry.get("node")):
				errors.append("start[%d]: node points nowhere: %s" % [si, str(entry.get("node"))])
			if entry.has("if"):
				_validate_cond(entry.get("if"), "start[%d]" % si, errors)
			si += 1
	for id in nodes:
		var node: Variant = nodes[id]
		if not node is Dictionary:
			errors.append("node %s must be an object" % str(id))
			continue
		var lines_v: Variant = node.get("lines")
		if not lines_v is Array or (lines_v as Array).is_empty():
			errors.append("node %s: lines missing or empty" % str(id))
		else:
			var li := 0
			for line in lines_v:
				if not line is Dictionary:
					errors.append("node %s: line %d must be an object" % [str(id), li])
				else:
					if not line.get("text") is String or str(line.get("text", "")).strip_edges().is_empty():
						errors.append("node %s: line %d has empty text" % [str(id), li])
					if line.has("speaker") and not str(line.get("speaker")) in SPEAKERS:
						errors.append("node %s: line %d has unknown speaker: %s" % [str(id), li, str(line.get("speaker"))])
				li += 1
		if node.has("do"):
			_validate_effects(node.get("do"), "node %s" % str(id), errors)
		var choices_v: Variant = node.get("choices")
		if choices_v != null:
			if not choices_v is Array:
				errors.append("node %s: choices must be an array" % str(id))
			else:
				var ci := 0
				for choice in choices_v:
					if not choice is Dictionary:
						errors.append("node %s: choice %d must be an object" % [str(id), ci])
						ci += 1
						continue
					if not choice.get("text") is String or str(choice.get("text", "")).strip_edges().is_empty():
						errors.append("node %s: choice %d has empty text" % [str(id), ci])
					if choice.has("next") and choice.get("next") != null:
						if not choice.get("next") is String or not nodes.has(choice.get("next")):
							errors.append("node %s: choice %d next points nowhere: %s" % [str(id), ci, str(choice.get("next"))])
					if choice.has("if"):
						_validate_cond(choice.get("if"), "node %s choice %d" % [str(id), ci], errors)
					if choice.has("do"):
						_validate_effects(choice.get("do"), "node %s choice %d" % [str(id), ci], errors)
					ci += 1
	return errors

static func _validate_cond(cond: Variant, where: String, errors: PackedStringArray) -> void:
	if not cond is Dictionary:
		errors.append("%s: condition must be an object" % where)
		return
	for key in cond:
		if not str(key) in COND_KEYS:
			errors.append("%s: unknown cond key: %s" % [where, str(key)])
			continue
		var v: Variant = cond[key]
		if str(key) == "step":
			if not v is Array or (v as Array).size() != 2:
				errors.append("%s: step must be [quest_id, step_index]" % where)
		elif str(key) == "has_item":
			if not v is Array or (v as Array).size() < 1:
				errors.append("%s: has_item must be [item_id, count]" % where)

static func _validate_effects(list: Variant, where: String, errors: PackedStringArray) -> void:
	if not list is Array:
		errors.append("%s: do must be an array" % where)
		return
	for effect in list:
		if not effect is Dictionary or (effect as Dictionary).is_empty():
			errors.append("%s: effect must be an object" % where)
			continue
		for key in effect:
			if not str(key) in EFFECT_KEYS:
				errors.append("%s: unknown effect key: %s" % [where, str(key)])
			elif str(key) in ["give", "take"]:
				if not effect[key] is Array or (effect[key] as Array).size() < 1:
					errors.append("%s: %s must be [item_id, count]" % [where, str(key)])
			elif str(key) == "spawn_boss":
				if not effect[key] is Array or (effect[key] as Array).size() != 2:
					errors.append("%s: spawn_boss must be [enemy_id, site]" % where)
			elif str(key) == "shop":
				if not effect[key] is String or str(effect[key]).strip_edges().is_empty():
					errors.append("%s: shop must be a non-empty shop id" % where)

## Enters the first node whose start condition holds. Returns the entered node, or {}.
func start(d: Dictionary) -> Dictionary:
	data = d if d is Dictionary else {}
	_current = ""
	var nodes: Dictionary = data.get("nodes", {}) if data.get("nodes") is Dictionary else {}
	var entries: Variant = data.get("start", [])
	if entries is Array:
		for entry in entries:
			if not entry is Dictionary:
				continue
			var cond: Variant = entry.get("if", {})
			if cond == null or (cond is Dictionary and check(cond)):
				var id := str(entry.get("node", ""))
				if nodes.has(id):
					return _enter(id)
				return {}
	return {}

## The node currently being shown (for the UI to read its lines), or {}.
func current_node() -> Dictionary:
	var nodes: Dictionary = data.get("nodes", {}) if data.get("nodes") is Dictionary else {}
	return nodes.get(_current, {}) if _current != "" and nodes.has(_current) else {}

## Only the choices whose `if` condition holds.
func choices() -> Array:
	var out: Array = []
	var node := current_node()
	var list: Variant = node.get("choices", [])
	if list is Array:
		for c in list:
			if c is Dictionary and check(c.get("if", {})):
				out.append(c)
	return out

## Picks the i-th visible choice: runs its `do`, then enters the next node or ends ({}).
func choose(i: int) -> Dictionary:
	var vis := choices()
	if i < 0 or i >= vis.size():
		return {}
	var c: Dictionary = vis[i]
	_run_effects(c.get("do", []))
	var nxt: Variant = c.get("next", null)
	if nxt == null or str(nxt) == "":
		end()
		return {}
	var nodes: Dictionary = data.get("nodes", {}) if data.get("nodes") is Dictionary else {}
	if not nodes.has(str(nxt)):
		end()
		return {}
	return _enter(str(nxt))

## Ends the dialogue and emits `ended` (the UI calls this when lines run out without choices).
func end() -> void:
	if _current == "":
		return
	_current = ""
	ended.emit()

func check(cond: Variant) -> bool:
	if cond == null:
		return true
	if not cond is Dictionary:
		return false
	for key in cond:
		var v: Variant = cond[key]
		match str(key):
			"quest_active":
				if not _quest_active(str(v)):
					return false
			"quest_done":
				if not _quest_done(str(v)):
					return false
			"quest_not_started":
				if _quest_active(str(v)) or _quest_done(str(v)):
					return false
			"step":
				if not _step_ok(v):
					return false
			"flag":
				if not _has_flag(str(v)):
					return false
			"not_flag":
				if _has_flag(str(v)):
					return false
			"has_item":
				if not _has_item(v):
					return false
			_:
				push_warning("Dialogue: unknown cond key: %s" % str(key))
				return false
	return true

func _enter(id: String) -> Dictionary:
	_current = id
	var node := current_node()
	_run_effects(node.get("do", []))
	var result := node.duplicate(true)
	result["id"] = id
	return result

# --- state queries -----------------------------------------------------------------

func _st() -> Object:
	if state != null:
		return state
	return Game.state()

func _quests() -> Variant:
	var st := _st()
	if st == null:
		return null
	return st.get("quests")

func _quest_active(id: String) -> bool:
	var q: Variant = _quests()
	if q == null:
		return false
	var active: Variant = q.get("active")
	return active is Dictionary and (active as Dictionary).has(id)

func _quest_done(id: String) -> bool:
	var q: Variant = _quests()
	if q == null:
		return false
	var done: Variant = q.get("done")
	return done is Array and id in done

func _step_ok(v: Variant) -> bool:
	if not v is Array or (v as Array).size() < 2:
		return false
	var q: Variant = _quests()
	if q == null:
		return false
	var active: Variant = q.get("active")
	if not active is Dictionary or not (active as Dictionary).has(str(v[0])):
		return false
	var entry: Variant = active[str(v[0])]
	if not entry is Dictionary:
		return false
	return int(entry.get("step", -1)) == int(v[1])

func _has_flag(flag: String) -> bool:
	if _local_flags.has(flag):
		return true
	var q: Variant = _quests()
	if q != null:
		var rn: Variant = q.get("read_notes")
		if rn is Array and flag in rn:
			return true
	return false

func _has_item(v: Variant) -> bool:
	if not v is Array or (v as Array).is_empty():
		return false
	var id := str(v[0])
	var count := int(v[1]) if (v as Array).size() > 1 else 1
	var inv := _inventory()
	if inv == null or not inv.has_method("count_of"):
		return false
	return int(inv.call("count_of", id)) >= count

func _inventory() -> Node:
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null:
		return null
	return loop.root.get_node_or_null("Inventory")

# --- effects -----------------------------------------------------------------------

func _run_effects(list: Variant) -> void:
	if not list is Array:
		return
	for effect in list:
		if not effect is Dictionary:
			continue
		for key in effect:
			_run_effect(str(key), effect[key])

func _run_effect(key: String, v: Variant) -> void:
	match key:
		"start_quest":
			var q: Variant = _quests()
			if q != null and q.has_method("start"):
				q.call("start", str(v))
		"flag":
			var f := str(v)
			_local_flags[f] = true
			var st := _st()
			if st != null and st.has_method("read_note"):
				st.call("read_note", f)
			flag_set.emit(f)
		"give":
			var parts := _pair(v)
			var inv := _inventory()
			if inv != null and inv.has_method("add"):
				inv.call("add", parts[0], parts[1])
		"take":
			var parts := _pair(v)
			var inv := _inventory()
			if inv != null and inv.has_method("remove"):
				inv.call("remove", parts[0], parts[1])
		"caps":
			var st := _st()
			if st != null:
				var before: Variant = st.get("caps")
				st.set("caps", (int(before) if before != null else 0) + int(v))
		"spawn_boss":
			_spawn_boss(v)
		"shop":
			var shop_id := str(v)
			if shop_id.strip_edges().is_empty():
				push_warning("Dialogue: empty shop id")
				return
			shop_requested.emit(shop_id)
			if state == null:
				ShopUI.request_shop(shop_id)
		_:
			push_warning("Dialogue: unknown effect key: %s" % key)

func _pair(v: Variant) -> Array:
	if not v is Array or (v as Array).is_empty():
		return ["", 1]
	var id := str(v[0])
	var n := int(v[1]) if (v as Array).size() > 1 else 1
	return [id, n]

func _spawn_boss(v: Variant) -> void:
	if not v is Array or (v as Array).size() < 2:
		return
	var enemy_id := str(v[0])
	var site := str(v[1])
	var w: Node3D = world
	if w == null:
		var st := _st()
		if st != null:
			var wv: Variant = st.get("world")
			if wv is Node3D:
				w = wv
	if w == null:
		push_warning("Dialogue: spawn_boss %s: no world" % enemy_id)
		return
	var sc := load(SPAWNER_PATH) as Script
	if sc == null:
		push_warning("Dialogue: spawn_boss %s: spawner missing" % enemy_id)
		return
	var found := false
	for m in sc.get_script_method_list():
		if str(m.get("name", "")) == "spawn_boss":
			found = true
			break
	if not found:
		push_warning("Dialogue: spawn_boss %s: Spawner has no spawn_boss" % enemy_id)
		return
	var at := _site_position(w, site)
	sc.call("spawn_boss", w, enemy_id, at)

static func _site_position(w: Node3D, site: String) -> Vector3:
	if w == null or site == "":
		return Vector3.ZERO
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(LANDMARKS_PATH)) if FileAccess.file_exists(LANDMARKS_PATH) else null
	if parsed is Dictionary and parsed.get("sites") is Array:
		for s in parsed.sites:
			if s is Dictionary and str(s.get("name", "")) == site and s.get("ruins") is Array and not (s.ruins as Array).is_empty():
				var ruin := w.get_node_or_null("Ruins/%s" % str(s.ruins[0])) as Node3D
				if ruin:
					return ruin.global_position
	return Vector3.ZERO
