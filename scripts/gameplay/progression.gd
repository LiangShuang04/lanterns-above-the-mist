extends Node
## Cultivation progression (autoload "Progression"): cultivation base (xp), REALMS x STAGES
## (`tier` is the linear stage index across the realms) and comprehended insights (formerly
## perks, grouped in three schools). Data lives in data/progression.json; realm names are
## overridden by data/realms.json when the story team ships it. Saved as a sidecar next to
## the backend's save file.

signal xp_gained(amount: int, source: String, at: Vector3)
signal tier_up(tier: int, points: int)
signal traces_changed
signal trace_fired(id: String, at: Vector3)
signal breakthrough_started
signal breakthrough_ended(success: bool)
signal realm_changed(info: Dictionary)

const DATA_PATH := "res://data/progression.json"
const SIDECAR_SUFFIX := ".progress.json"
const DROP_CATEGORIES := ["material", "consumable", "junk", "weapon", "armor"]
const DEFAULT_REALMS_PATH := "res://data/realms.json"

var realms_path := DEFAULT_REALMS_PATH
var realms: Array = []
var breakthrough: Node = null

var xp := 0
var tier := 1
var points := 0
var ranks: Dictionary = {}
var spring_pools: Dictionary = {}
var data: Dictionary = {}
var found: Array[String] = []
## Seedable RNG for extra drops and cap rolls (tests set the seed).
var rng := RandomNumberGenerator.new()

var _traces: Dictionary = {}
var _trace_order: Array = []
var _drop_items: Array = []

var _world: Node3D
var _player: Node3D
var _combat: Node
var _interactor: Node

var _hooked_enemies: Dictionary = {}
var _hooked_picked: Dictionary = {}
var _counted_ids: Dictionary = {}
var _counted_uids: Dictionary = {}

var _discover_t := 0.0
var _blow_count := 0
var _ring_frame := -1
var _clot_left := 0.0
var _clot_per_sec := 2.0
var _clot_cd_left := 0.0
var _last_light_cd_left := 0.0
var _vitals_handles_damage_taken := false
var _hurt_clock := 999.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	rng.randomize()
	_ensure_data()
	_vitals_handles_damage_taken = FileAccess.get_file_as_string("res://scripts/vitals.gd").contains("damage_taken")
	get_tree().node_added.connect(_on_node_added)
	var v := Game.vitals()
	if v and not v.hurt.is_connected(_on_hurt):
		v.hurt.connect(_on_hurt)
	var state := Game.state()
	if state:
		if state.has_signal("saved") and not state.saved.is_connected(_on_saved):
			state.saved.connect(_on_saved)
		if state.has_signal("loaded") and not state.loaded.is_connected(_on_loaded):
			state.loaded.connect(_on_loaded)
		if state.has_signal("quest_done") and not state.quest_done.is_connected(_on_quest_done):
			state.quest_done.connect(_on_quest_done)
		if state.has_signal("realm_changed") and not realm_changed.is_connected(_relay_realm_changed):
			realm_changed.connect(_relay_realm_changed.bind(state))
		var cont: Variant = state.get("continue_on_start")
		if (cont == null or bool(cont)) and state.has_method("has_save") and state.has_method("save_path") and state.has_save("auto"):
			var path := _sidecar_path(state, "auto")
			if FileAccess.file_exists(path):
				_load_sidecar(path)

func _ensure_data() -> void:
	if not data.is_empty():
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	if not parsed is Dictionary:
		push_error("Progression: cannot read %s" % DATA_PATH)
		data = {"version": 2, "max_tier": 3, "xp_curve": {"base": 100, "growth": 1.3}, "points_per_tier": 1, "tier_up_heal": 30, "xp": {"kill_tier": {"1": 20, "2": 45, "3": 110}, "elite_mult": 2.5, "discover_site": 40, "quest_done": 150, "rare_pickup": 15}, "realms": [{"id": "realm_1", "name": "Realm 1", "stages": 3}], "circuits": []}
	else:
		data = parsed
	_traces.clear()
	_trace_order.clear()
	for circuit in data.get("circuits", []):
		var cid := str(circuit.get("id", ""))
		var entries: Array = circuit.get("traces", circuit.get("insights", []))
		for t in entries:
			var entry: Dictionary = (t as Dictionary).duplicate(true)
			entry["circuit"] = cid
			var id := str(entry.get("id", ""))
			_traces[id] = entry
			_trace_order.append(id)
	_parse_realms()

## Realms come from progression.json (structure, stages, placeholder names); when the story
## team's data/realms.json exists its names, stage names (array or count), descriptions and
## breakthrough texts override ours by index.
func _parse_realms() -> void:
	realms.clear()
	for r in data.get("realms", []):
		if r is Dictionary:
			var e: Dictionary = (r as Dictionary).duplicate(true)
			e["stages"] = maxi(1, int(e.get("stages", 3)))
			realms.append(e)
	if realms.is_empty():
		var mt := maxi(1, int(data.get("max_tier", 3)))
		realms.append({"id": "realm_1", "name": "Realm 1", "stages": mt})
	_load_realms_override()
	data["max_tier"] = max_tier()

func _load_realms_override() -> void:
	if realms_path == "" or not FileAccess.file_exists(realms_path):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(realms_path))
	var entries: Array = []
	if parsed is Array:
		entries = parsed
	elif parsed is Dictionary and parsed.get("realms") is Array:
		entries = parsed["realms"]
	else:
		return
	for i in entries.size():
		var e: Variant = entries[i]
		var nm := ""
		var rid := ""
		var stages := 0
		var stage_names: Array = []
		var desc := ""
		var breakthrough := ""
		if e is String:
			nm = e
		elif e is Dictionary:
			var ed: Dictionary = e
			nm = str(ed.get("name", ed.get("title", "")))
			rid = str(ed.get("id", ""))
			var raw_stages: Variant = ed.get("stages", null)
			if raw_stages is Array:
				for s in raw_stages:
					stage_names.append(str(s))
				stages = maxi(1, stage_names.size())
			elif raw_stages is int or raw_stages is float:
				stages = maxi(0, int(raw_stages))
			elif raw_stages is String and str(raw_stages).is_valid_int():
				stages = maxi(0, int(str(raw_stages)))
			desc = str(ed.get("description", ed.get("blurb", "")))
			breakthrough = str(ed.get("breakthrough", ""))
		if nm == "":
			continue
		var entry: Dictionary
		if i < realms.size():
			entry = realms[i]
		else:
			entry = {"id": rid if rid != "" else "realm_%d" % (i + 1), "name": nm, "stages": stages if stages > 0 else 3}
			realms.append(entry)
		entry["name"] = nm
		if rid != "":
			entry["id"] = rid
		if stages > 0:
			entry["stages"] = stages
		if not stage_names.is_empty():
			entry["stage_names"] = stage_names
		if desc != "":
			entry["blurb"] = desc
			entry["description"] = desc
		if breakthrough != "":
			entry["breakthrough"] = breakthrough

## Re-reads progression.json and realms.json (used after data changes and by tests).
func reload_data() -> void:
	data.clear()
	_traces.clear()
	_trace_order.clear()
	realms.clear()
	_ensure_data()

func breakthrough_tuning() -> Dictionary:
	_ensure_data()
	var t: Variant = data.get("breakthrough", {})
	return t if t is Dictionary else {}

func spring_tuning() -> Dictionary:
	_ensure_data()
	var t: Variant = data.get("springs", {})
	return t if t is Dictionary else {}

## Spirit left in one spring (0..capacity); a spring not yet drained holds its full pool.
func spring_pool(id: String, capacity: float) -> float:
	var cap := maxf(capacity, 0.0)
	if not spring_pools.has(id):
		spring_pools[id] = cap
	return clampf(float(spring_pools[id]), 0.0, cap)

func set_spring_pool(id: String, value: float, capacity: float) -> void:
	spring_pools[id] = clampf(value, 0.0, maxf(capacity, 0.0))

func max_tier() -> int:
	_ensure_data()
	var total := 0
	for r in realms:
		total += maxi(1, int((r as Dictionary).get("stages", 1)))
	return maxi(1, total)

func _realm_of_tier(t: int) -> int:
	_ensure_data()
	var acc := 0
	for i in realms.size():
		var s := maxi(1, int((realms[i] as Dictionary).get("stages", 1)))
		if t <= acc + s:
			return i
		acc += s
	return maxi(0, realms.size() - 1)

func _realm_last_tier(i: int) -> int:
	_ensure_data()
	var acc := 0
	for k in range(mini(i + 1, realms.size())):
		acc += maxi(1, int((realms[k] as Dictionary).get("stages", 1)))
	return acc

func _realm_stage(t: int) -> int:
	var i := _realm_of_tier(t)
	var acc := 0
	for k in range(i):
		acc += maxi(1, int((realms[k] as Dictionary).get("stages", 1)))
	return t - acc

## 0-based realm index of a linear stage.
func realm_index_for_tier(t: int) -> int:
	return _realm_of_tier(t)

## 1-based stage within the realm of a linear stage.
func stage_in_realm(t: int) -> int:
	return _realm_stage(t)

## True when the stage is the last one of its realm and another realm follows.
func _at_gate(t: int) -> bool:
	var i := _realm_of_tier(t)
	return t == _realm_last_tier(i) and i < realms.size() - 1

# --- stages, realms and cultivation base --------------------------------------------

func xp_for_tier(t: int) -> int:
	_ensure_data()
	var max_t := max_tier()
	var top := clampi(t, 1, max_t)
	var curve: Dictionary = data.get("xp_curve", {})
	var base := float(curve.get("base", 100))
	var growth := float(curve.get("growth", 1.3))
	var total := 0
	for step in range(1, top):
		total += roundi(base * pow(growth, step - 1))
	return total

func tier_progress() -> float:
	_ensure_data()
	if tier >= max_tier():
		return 1.0
	var lo := xp_for_tier(tier)
	var hi := xp_for_tier(tier + 1)
	if hi <= lo:
		return 1.0
	return clampf(float(xp - lo) / float(hi - lo), 0.0, 1.0)

func ready_to_break() -> bool:
	_ensure_data()
	if tier >= max_tier():
		return false
	if not _at_gate(tier):
		return false
	return xp >= xp_for_tier(tier + 1)

func _stage_name_at(r: Dictionary, stage: int) -> String:
	var names_v: Variant = r.get("stage_names", [])
	if names_v is Array and stage >= 1 and stage <= (names_v as Array).size():
		return str((names_v as Array)[stage - 1])
	return "Stage %d" % stage

## "Dew Gathering · Middle" for any linear stage index (used for insight unlock labels).
func stage_name(t: int) -> String:
	_ensure_data()
	var tt := clampi(t, 1, max_tier())
	var i := _realm_of_tier(tt)
	var r: Dictionary = realms[i] if i >= 0 and i < realms.size() else {}
	return "%s · %s" % [str(r.get("name", "Realm %d" % (i + 1))), _stage_name_at(r, _realm_stage(tt))]

## {realm (1-based), stage (1-based within the realm), stage_name, name, blurb,
## description, breakthrough, progress, ready_to_break, ...}
func realm_info() -> Dictionary:
	_ensure_data()
	var idx := _realm_of_tier(tier)
	var r: Dictionary = realms[idx] if idx >= 0 and idx < realms.size() else {}
	var stages := maxi(1, int(r.get("stages", 1)))
	var stage := _realm_stage(tier)
	var stage_nm := _stage_name_at(r, stage)
	var ready := ready_to_break()
	var prog := tier_progress()
	if ready:
		prog = 1.0
	var names_v: Variant = r.get("stage_names", [])
	var desc := str(r.get("description", r.get("blurb", "")))
	var blurb := str(r.get("blurb", r.get("description", "")))
	return {
		"realm": idx + 1,
		"realm_index": idx,
		"realm_id": str(r.get("id", "")),
		"stage": stage,
		"stage_name": stage_nm,
		"stage_names": (names_v as Array).duplicate() if names_v is Array else [],
		"stages": stages,
		"name": str(r.get("name", "Realm %d" % (idx + 1))),
		"blurb": blurb,
		"description": desc,
		"breakthrough": str(r.get("breakthrough", "")),
		"progress": clampf(prog, 0.0, 1.0),
		"ready_to_break": ready,
		"tier": tier,
		"xp": xp,
		"at_max": tier >= max_tier(),
	}

func add_xp(amount: int, source := "", at := Vector3.INF) -> int:
	_ensure_data()
	if amount <= 0:
		return 0
	var added := roundi(float(amount) * mult("xp_gain"))
	if added < 0:
		added = 0
	xp += added
	xp_gained.emit(added, source, at)
	_level_up()
	return added

func _advance_once() -> void:
	tier += 1
	var ppt := int(data.get("points_per_tier", 1))
	var heal := float(data.get("tier_up_heal", 0.0))
	points += ppt
	var v: Variant = Game.vitals()
	if heal > 0.0 and v:
		v.health = clampf(float(v.health) + heal, 0.0, 100.0)
		v.changed.emit()
	tier_up.emit(tier, points)

## Advances stages automatically, stopping at the last stage of a realm (where a
## breakthrough is needed to enter the next realm).
func _level_up() -> void:
	_ensure_data()
	var mt := max_tier()
	while tier < mt and xp >= xp_for_tier(tier + 1) and not _at_gate(tier):
		_advance_once()

## Called by Breakthrough when the tribulation is survived: enter the next realm.
func complete_breakthrough() -> bool:
	_ensure_data()
	if not ready_to_break():
		return false
	_advance_once()
	_level_up()
	realm_changed.emit(realm_info())
	breakthrough_ended.emit(true)
	return true

## Called by Breakthrough on interruption: small loss of cultivation base, never below the
## current stage's floor.
func fail_breakthrough() -> void:
	_ensure_data()
	if tier < max_tier():
		var lo := xp_for_tier(tier)
		var hi := xp_for_tier(tier + 1)
		var loss := maxi(1, roundi(float(breakthrough_tuning().get("fail_loss", 0.15)) * float(hi - lo)))
		xp = maxi(lo, xp - loss)
	breakthrough_ended.emit(false)

func seconds_since_hurt() -> float:
	return _hurt_clock

func _relay_realm_changed(info: Dictionary, state: Node) -> void:
	if is_instance_valid(state) and state.has_signal("realm_changed"):
		state.realm_changed.emit(info)

# --- traces -------------------------------------------------------------------------

func trace(id: String) -> Dictionary:
	_ensure_data()
	var t: Variant = _traces.get(id)
	if t is Dictionary:
		return (t as Dictionary).duplicate(true)
	return {}

func all_traces() -> Array:
	_ensure_data()
	var out: Array = []
	for id in _trace_order:
		out.append((_traces[id] as Dictionary).duplicate(true))
	return out

func rank(id: String) -> int:
	return maxi(0, int(ranks.get(id, 0)))

func can_buy(id: String) -> String:
	_ensure_data()
	if not _traces.has(id):
		return "max_rank"
	var t: Dictionary = _traces[id]
	if rank(id) >= int(t.get("ranks", 1)):
		return "max_rank"
	if tier < int(t.get("min_tier", 1)):
		return "locked_tier"
	for req in t.get("requires", []):
		if rank(str(req)) < 1:
			return "needs:%s" % str(req)
	if points <= 0:
		return "no_points"
	return ""

func buy(id: String) -> bool:
	if can_buy(id) != "":
		return false
	points -= 1
	ranks[id] = rank(id) + 1
	traces_changed.emit()
	return true

func reroute() -> int:
	var refunded := 0
	for id in ranks:
		refunded += maxi(0, int(ranks[id]))
	ranks.clear()
	points += refunded
	traces_changed.emit()
	return refunded

func mult(stat: String) -> float:
	_ensure_data()
	var value := 1.0
	for id in ranks:
		var r := maxi(0, int(ranks[id]))
		if r <= 0:
			continue
		var t: Variant = _traces.get(id)
		if not t is Dictionary:
			continue
		for effect in (t as Dictionary).get("effects", []):
			if str(effect.get("stat", "")) == stat:
				value += float(effect.get("per_rank", 0.0)) * r
	return clampf(value, 0.1, 5.0)

# --- save / load --------------------------------------------------------------------

func to_save() -> Dictionary:
	return {"version": 2, "xp": xp, "tier": tier, "points": points, "ranks": ranks.duplicate(), "found": found.duplicate(), "springs": spring_pools.duplicate()}

func from_save(d: Dictionary) -> void:
	_ensure_data()
	var max_t := max_tier()
	var ppt := int(data.get("points_per_tier", 1))
	var raw_xp: Variant = d.get("xp", 0)
	xp = maxi(0, int(raw_xp)) if (raw_xp is int or raw_xp is float) and is_finite(float(raw_xp)) else 0
	var raw_tier: Variant = d.get("tier", 1)
	tier = clampi(int(raw_tier), 1, max_t) if (raw_tier is int or raw_tier is float) and is_finite(float(raw_tier)) else 1
	ranks.clear()
	var raw_ranks: Variant = d.get("ranks", {})
	if raw_ranks is Dictionary:
		for key in raw_ranks:
			var id := str(key)
			if not _traces.has(id):
				continue
			var rv: Variant = raw_ranks[key]
			if not (rv is int or rv is float) or not is_finite(float(rv)):
				continue
			var r := clampi(int(rv), 0, int((_traces[id] as Dictionary).get("ranks", 1)))
			if r > 0:
				ranks[id] = r
	var spent := 0
	for id in ranks:
		spent += int(ranks[id])
	# Points are derived from tier and spending: a corrupted/negative value is repaired.
	points = maxi(0, (tier - 1) * ppt - spent)
	found.clear()
	var raw_found: Variant = d.get("found", [])
	if raw_found is Array:
		for n in raw_found:
			if n is String and not str(n) in found:
				found.append(str(n))
	_reset_transient()
	var raw_springs: Variant = d.get("springs", {})
	if raw_springs is Dictionary:
		var cap := maxf(float(spring_tuning().get("gather_cap", 60.0)), 0.0)
		for key in raw_springs:
			if spring_pools.size() >= 64:
				break
			if not (key is String or key is StringName):
				continue
			var sid := str(key)
			if sid == "" or sid.length() > 128:
				continue
			var sv: Variant = (raw_springs as Dictionary)[key]
			if not (sv is int or sv is float) or not is_finite(float(sv)):
				continue
			spring_pools[sid] = clampf(float(sv), 0.0, cap)
	traces_changed.emit()

func reset() -> void:
	_ensure_data()
	xp = 0
	tier = 1
	points = 0
	ranks.clear()
	found.clear()
	spring_pools.clear()
	_reset_transient()
	traces_changed.emit()

func _reset_transient() -> void:
	_blow_count = 0
	_ring_frame = -1
	_clot_left = 0.0
	_clot_cd_left = 0.0
	_last_light_cd_left = 0.0
	_hurt_clock = 999.0
	spring_pools.clear()
	_counted_ids.clear()
	_counted_uids.clear()
	if is_instance_valid(breakthrough) and breakthrough.has_method("cancel"):
		breakthrough.call("cancel")

func _sidecar_path(state: Node, slot: String) -> String:
	return str(state.save_path(slot)).get_basename() + SIDECAR_SUFFIX

func _on_saved(slot: String) -> void:
	var state := Game.state()
	if state == null:
		return
	var path := _sidecar_path(state, slot)
	var payload := to_save()
	if state.has_method("write_json_atomic"):
		state.write_json_atomic(path, payload)
	else:
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f:
			f.store_string(JSON.stringify(payload, "\t"))
			f.close()

func _on_loaded(slot: String) -> void:
	var state := Game.state()
	if state == null:
		return
	var path := _sidecar_path(state, slot)
	if FileAccess.file_exists(path):
		_load_sidecar(path)
	else:
		reset()

func _load_sidecar(path: String) -> bool:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		from_save(parsed)
		return true
	reset()
	return false

# --- world hooks --------------------------------------------------------------------

func attach_world(world: Node3D) -> void:
	if world == null or not is_instance_valid(world):
		return
	if is_instance_valid(_world) and _world == world:
		return
	if is_instance_valid(_world):
		_detach_world()
	_world = world
	_counted_ids.clear()
	_counted_uids.clear()
	_blow_count = 0
	_ring_frame = -1
	_player = world.get_node_or_null("Player") as Node3D
	if _player:
		_combat = _player.get_node_or_null("PlayerCombat")
		if _combat and _combat.has_signal("attack_hit") and not _combat.attack_hit.is_connected(_on_attack_hit):
			_combat.attack_hit.connect(_on_attack_hit)
		var hands := _player.get_node_or_null("Interactor")
		if hands:
			_hook_interactor(hands)
	world.tree_exiting.connect(_on_world_exiting.bind(world), CONNECT_ONE_SHOT)
	if _player:
		for e in get_tree().get_nodes_in_group("enemy"):
			_hook_enemy(e)
	_make_breakthrough(world)
	_hurt_clock = 999.0

func _make_breakthrough(world: Node3D) -> void:
	var existing := world.get_node_or_null("Breakthrough")
	if existing and existing.has_method("setup"):
		breakthrough = existing
	else:
		var script: Script = load("res://scripts/gameplay/breakthrough.gd")
		if script == null:
			return
		var node: Node = script.new()
		if node == null:
			return
		node.name = "Breakthrough"
		world.add_child(node)
		if node.has_method("setup"):
			node.call("setup", self, world)
		breakthrough = node

func _detach_world() -> void:
	if is_instance_valid(breakthrough) and breakthrough.has_method("cancel"):
		breakthrough.call("cancel")
	breakthrough = null
	if is_instance_valid(_combat) and _combat.has_signal("attack_hit") and _combat.attack_hit.is_connected(_on_attack_hit):
		_combat.attack_hit.disconnect(_on_attack_hit)
	_world = null
	_player = null
	_combat = null
	_interactor = null
	_hooked_enemies.clear()
	_hooked_picked.clear()
	_counted_ids.clear()
	_counted_uids.clear()
	_blow_count = 0
	_ring_frame = -1

func _on_world_exiting(world: Node3D) -> void:
	if is_instance_valid(_world) and _world == world:
		_detach_world()

func _on_node_added(node: Node) -> void:
	if node.has_signal(&"died") and (node.is_in_group("enemy") or node.get(&"spawn_uid") != null):
		_hook_enemy(node)
	if node.has_signal(&"picked") and _player != null and is_instance_valid(_player) and node.get_parent() == _player:
		_hook_interactor(node)

func _hook_enemy(enemy: Node) -> void:
	if not is_instance_valid(enemy):
		return
	if not enemy.has_signal(&"died"):
		return
	if not (enemy.is_in_group("enemy") or enemy.get(&"spawn_uid") != null):
		return
	var id := enemy.get_instance_id()
	if _hooked_enemies.has(id) or enemy.has_meta(&"_prog_hooked"):
		_hooked_enemies[id] = true
		return
	_hooked_enemies[id] = true
	enemy.set_meta(&"_prog_hooked", true)
	var argc := 0
	for s in enemy.get_signal_list():
		if s.name == "died":
			argc = s.args.size()
	var cb := Callable(self, "_on_enemy_died").bind(enemy)
	if argc > 0:
		enemy.connect(&"died", cb.unbind(argc))
	else:
		enemy.connect(&"died", cb)

func _hook_interactor(hands: Node) -> void:
	if not is_instance_valid(hands) or not hands.has_signal(&"picked"):
		return
	var id := hands.get_instance_id()
	if _hooked_picked.has(id):
		return
	_hooked_picked[id] = true
	_interactor = hands
	hands.connect(&"picked", _on_picked)

func _on_picked(id: String, _count: int) -> void:
	_ensure_data()
	var item := Game.items().get_item(id)
	if str(item.get("rarity", "")) != "rare":
		return
	var at := Vector3.INF
	if is_instance_valid(_player):
		at = _player.global_position
	add_xp(int(data.get("xp", {}).get("rare_pickup", 15)), "loot", at)

func _on_quest_done(_id: String) -> void:
	_ensure_data()
	add_xp(int(data.get("xp", {}).get("quest_done", 150)), "quest", Vector3.INF)

# --- kills and triggers -------------------------------------------------------------

func _on_enemy_died(enemy: Variant) -> void:
	if not is_instance_valid(enemy) or not enemy is Node:
		return
	var node := enemy as Node
	var id := node.get_instance_id()
	if _counted_ids.has(id):
		return
	_counted_ids[id] = true
	var uid_val: Variant = node.get(&"spawn_uid")
	var uid := str(uid_val) if uid_val != null else ""
	if uid != "":
		if _counted_uids.has(uid):
			return
		_counted_uids[uid] = true
	var at := Vector3.ZERO
	if node is Node3D:
		at = (node as Node3D).global_position
	_ensure_data()
	var xp_cfg: Dictionary = data.get("xp", {})
	var kill_tiers: Dictionary = xp_cfg.get("kill_tier", {})
	var etier := 1
	var edata: Variant = node.get("data")
	if edata is Dictionary and (edata as Dictionary).has("tier"):
		etier = int((edata as Dictionary).get("tier", 1))
	if not kill_tiers.has(str(etier)):
		etier = 1
	var amount := int(kill_tiers.get(str(etier), 20))
	var elite: Variant = node.get("elite")
	if elite is Dictionary and not (elite as Dictionary).is_empty():
		amount = roundi(float(amount) * float(xp_cfg.get("elite_mult", 2.5)))
	add_xp(amount, "kill", at)
	var parent: Node = _world
	if node.get_parent() and node.get_parent().get_parent():
		parent = node.get_parent().get_parent()
	_trigger_kill_ring(at)
	_trigger_extra_drop(at, parent)
	_trigger_kill_caps(at)
	_trigger_kill_heal(at)

func _trigger_kill_ring(at: Vector3) -> void:
	if rank("discharge") <= 0:
		return
	if not is_instance_valid(_world):
		return
	var frame := Engine.get_physics_frames()
	if _ring_frame == frame:
		return
	_ring_frame = frame
	var trig: Dictionary = (_traces["discharge"] as Dictionary).get("trigger", {})
	ArcDischarge.ring(_world, at, float(trig.get("radius", 4.0)), float(trig.get("damage", 15.0)))
	trace_fired.emit("discharge", at)

func _trigger_extra_drop(at: Vector3, parent: Node) -> void:
	var r := rank("magpie_eye")
	if r <= 0:
		return
	var trig: Dictionary = (_traces["magpie_eye"] as Dictionary).get("trigger", {})
	var chance := float(trig.get("chance_per_rank", 0.1)) * r
	if rng.randf() >= chance:
		return
	var rarity := _roll_rarity()
	if rank("lucky_static") > 0:
		rarity = _rarity_up(rarity)
	var pool := _items_of_rarity(rarity)
	if pool.is_empty():
		pool = _all_drop_items()
	if pool.is_empty():
		return
	var item_id := str(pool[rng.randi_range(0, pool.size() - 1)].get("id", ""))
	if item_id == "" or parent == null or not is_instance_valid(parent):
		return
	var pickup := Pickup.create(item_id, 1)
	parent.add_child(pickup)
	var offset := Vector3(rng.randf_range(-0.4, 0.4), 0.0, rng.randf_range(-0.4, 0.4))
	pickup.global_position = at + offset
	var terrain := parent.get_node_or_null("Terrain") as Terrain3D
	if terrain and terrain.data:
		var h: float = terrain.data.get_height(pickup.global_position)
		if is_finite(h):
			pickup.global_position.y = h
		else:
			pickup.global_position.y = at.y
	else:
		pickup.global_position.y = at.y
	trace_fired.emit("magpie_eye", at)

func _roll_rarity() -> String:
	var roll := rng.randf() * 100.0
	if roll < 70.0:
		return "common"
	if roll < 95.0:
		return "uncommon"
	return "rare"

func _rarity_up(rarity: String) -> String:
	match rarity:
		"common":
			return "uncommon"
		"uncommon", "rare":
			return "rare"
	return "common"

func _all_drop_items() -> Array:
	if _drop_items.is_empty():
		for item in Game.items().all_items():
			if item is Dictionary and str(item.get("category", "")) in DROP_CATEGORIES:
				_drop_items.append(item)
	return _drop_items

func _items_of_rarity(rarity: String) -> Array:
	var out: Array = []
	for item in _all_drop_items():
		if str(item.get("rarity", "")) == rarity:
			out.append(item)
	return out

func _trigger_kill_caps(at: Vector3) -> void:
	var r := rank("strip_down")
	if r <= 0:
		return
	var state := Game.state()
	if state == null:
		return
	var current: Variant = state.get("caps")
	if current == null:
		return
	var trig: Dictionary = (_traces["strip_down"] as Dictionary).get("trigger", {})
	var lo := int(trig.get("min", 2))
	var hi := int(trig.get("max", 5))
	var gain := rng.randi_range(lo, hi) * r
	state.set("caps", int(current) + gain)
	trace_fired.emit("strip_down", at)

func _trigger_kill_heal(at: Vector3) -> void:
	var r := rank("gutter_feed")
	if r <= 0:
		return
	var trig: Dictionary = (_traces["gutter_feed"] as Dictionary).get("trigger", {})
	var heal := float(trig.get("per_rank", 4.0)) * r
	var v := Game.vitals()
	if v and not v.dead:
		v.health = clampf(float(v.health) + heal, 0.0, 100.0)
		v.changed.emit()
	trace_fired.emit("gutter_feed", at)

func _on_attack_hit(_kind: String, count: int) -> void:
	if rank("overvolt") <= 0 or count <= 0:
		return
	if not is_instance_valid(_world):
		return
	var trig: Dictionary = (_traces["overvolt"] as Dictionary).get("trigger", {})
	var every := maxi(1, int(trig.get("every", 5)))
	_blow_count += count
	while _blow_count >= every:
		_blow_count -= every
		var player_pos := _player.global_position if is_instance_valid(_player) else Vector3.ZERO
		var from_pos := player_pos + Vector3.UP * 1.2
		ArcDischarge.chain(_world, from_pos, int(trig.get("targets", 3)), float(trig.get("radius", 5.0)), float(trig.get("damage", 12.0)))
		trace_fired.emit("overvolt", from_pos)

# --- vitals hook: damage taken, Last Light, Clotting --------------------------------

func _on_hurt(amount: float, from: Vector3) -> void:
	_hurt_clock = 0.0
	var v := Game.vitals()
	if v == null:
		return
	if not _vitals_handles_damage_taken:
		var m := mult("damage_taken")
		if m < 1.0 and float(v.health) > 0.0 and amount > 0.0:
			var refund := amount * (1.0 - m)
			if refund > 0.0:
				v.health = clampf(float(v.health) + refund, 0.0, 100.0)
				v.changed.emit()
	if rank("last_light") > 0 and float(v.health) <= 0.0 and _last_light_cd_left <= 0.0:
		var trig: Dictionary = (_traces["last_light"] as Dictionary).get("trigger", {})
		v.health = clampf(float(trig.get("health", 25)), 0.0, 100.0)
		_last_light_cd_left = float(trig.get("cooldown", 180.0))
		trace_fired.emit("last_light", from)
		v.changed.emit()
		return
	if rank("clotting") > 0 and _clot_cd_left <= 0.0:
		var trig: Dictionary = (_traces["clotting"] as Dictionary).get("trigger", {})
		if float(v.health) > 0.0 and float(v.health) < float(trig.get("below", 30.0)):
			_clot_left = float(trig.get("seconds", 6.0))
			_clot_per_sec = float(trig.get("per_sec", 2.0))
			_clot_cd_left = float(trig.get("cooldown", 90.0))
			trace_fired.emit("clotting", from)

# --- per-frame: discovery timer, clotting regen -------------------------------------

func _physics_process(delta: float) -> void:
	_hurt_clock = minf(_hurt_clock + delta, 999.0)
	if _clot_cd_left > 0.0:
		_clot_cd_left = maxf(0.0, _clot_cd_left - delta)
	if _last_light_cd_left > 0.0:
		_last_light_cd_left = maxf(0.0, _last_light_cd_left - delta)
	if _clot_left > 0.0:
		_clot_left -= delta
		var v := Game.vitals()
		if v and not v.dead:
			v.health = clampf(float(v.health) + _clot_per_sec * delta, 0.0, 100.0)
			v.changed.emit()
		if _clot_left <= 0.0:
			_clot_left = 0.0
	_discover_t -= delta
	if _discover_t <= 0.0:
		_discover_t = 0.5
		check_discoveries()

func check_discoveries() -> void:
	_ensure_data()
	if not is_instance_valid(_world) or not is_instance_valid(_player):
		return
	var ruins := _world.get_node_or_null("Ruins")
	if ruins == null:
		return
	var p := _player.global_position
	var radius := float(data.get("discover_radius", 9.0))
	for r in ruins.get_children():
		if not (r is Node3D):
			continue
		var rname := str(r.name)
		if rname in found:
			continue
		var rp: Vector3 = (r as Node3D).global_position
		if Vector2(p.x - rp.x, p.z - rp.z).length() <= radius:
			found.append(rname)
			add_xp(int(data.get("xp", {}).get("discover_site", 40)), "discover", rp)
