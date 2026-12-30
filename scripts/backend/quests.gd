class_name Quests
extends RefCounted
## Quests from data/quests.json, run by GameState (Game.state().quests). Steps go in order;
## the current step advances from:
##   collect: how many of the item the pack holds (checked whenever the pack changes),
##   kill:    enemies whose enemy_id matches dying (GameState passes every died signal on),
##   visit:   standing near any ruin of the landmarks.json site named by the target,
##   read:    read_note(id), which the UI calls when a note is opened. A note read earlier
##            counts the moment its step comes up.
## A note quest starts when its start_note is read; radio quests come one at a time, the
## first after RADIO_FIRST seconds of play and then every RADIO_EVERY. Rewards go into the
## pack (what does not fit is laid at the player's feet) and caps onto GameState.caps.
## Signals are GameState's: quest_started, quest_updated, quest_done (id).

const PATH := "res://data/quests.json"
const LANDMARKS := "res://data/landmarks.json"
const RADIO_FIRST := 60.0
const RADIO_EVERY := 180.0
## How close to a ruin's footprint counts as being there, in metres.
const VISIT_REACH := 3.0
const VISIT_CHECK_EVERY := 0.5

var state: Node
var defs := {}          # id -> quest
var order: Array = []   # quest ids in file order
var sites := {}         # site name -> [ruin ids]
var active := {}        # id -> {"step": int, "progress": int}
var done: Array[String] = []
var read_notes: Array[String] = []
var radio_t := 0.0
var radio_started := 0  # how many radio quests have come so far
var _visit_t := 0.0

func _init(owner_state: Node) -> void:
	state = owner_state
	var q: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if q is Array:
		for e in q:
			if e is Dictionary and e.get("id") is String:
				defs[e.id] = e
				order.append(e.id)
	else:
		push_warning("Quests: data/quests.json missing or not an array")
	var l: Variant = JSON.parse_string(FileAccess.get_file_as_string(LANDMARKS))
	if l is Dictionary and l.get("sites") is Array:
		for s in l.sites:
			sites[s.name] = s.ruins

func reset() -> void:
	active = {}
	done.clear()
	read_notes.clear()
	radio_t = 0.0
	radio_started = 0

func radio_quests() -> Array:
	return order.filter(func(id): return defs[id].giver == "radio")

## The step a quest is on, or {} (not active).
func current_step(id: String) -> Dictionary:
	if not active.has(id):
		return {}
	return defs[id].steps[active[id].step]

func start(id: String) -> bool:
	if not defs.has(id) or active.has(id) or id in done:
		return false
	active[id] = {"step": 0, "progress": 0}
	state.quest_started.emit(id)
	Game.sfx("ui_open")
	_settle(id)
	return true

# --- events -----------------------------------------------------------------------

func read_note(note_id: String) -> void:
	if not note_id in read_notes:
		read_notes.append(note_id)
	for id in order:
		if defs[id].giver == "note" and defs[id].start_note == note_id:
			start(id)
	for id in active.keys():
		var s := current_step(id)
		if s.get("type") == "read" and s.target == note_id:
			_advance(id, 1)

func on_kill(enemy_id: String) -> void:
	for id in active.keys():
		var s := current_step(id)
		if s.get("type") == "kill" and s.target == enemy_id:
			_advance(id, 1)

func on_pack_changed() -> void:
	for id in active.keys():
		if current_step(id).get("type") == "collect":
			_settle(id)

## Radio unlocks and visit checks; GameState calls this every physics tick with a world.
func tick(delta: float) -> void:
	radio_t += delta
	var radio := radio_quests()
	if radio_started < radio.size() and radio_t >= RADIO_FIRST + RADIO_EVERY * radio_started:
		var id: String = radio[radio_started]
		radio_started += 1
		start(id)
	_visit_t += delta
	if _visit_t >= VISIT_CHECK_EVERY:
		_visit_t = 0.0
		for id in active.keys():
			if current_step(id).get("type") == "visit":
				_settle(id)

# --- progress ----------------------------------------------------------------------

## Re-reads the progress of steps that depend on the present (collect, visit, read earlier).
func _settle(id: String) -> void:
	var s := current_step(id)
	match s.get("type"):
		"collect":
			var have := Game.inventory().count_of(s.target)
			if have != int(active[id].progress):
				active[id].progress = mini(have, int(s.count))
				_after_progress(id)
		"visit":
			if at_site(s.target):
				_advance(id, 1)
		"read":
			if s.target in read_notes:
				_advance(id, 1)

func _advance(id: String, n: int) -> void:
	active[id].progress = int(active[id].progress) + n
	_after_progress(id)

func _after_progress(id: String) -> void:
	var s := current_step(id)
	if int(active[id].progress) < int(s.count):
		state.quest_updated.emit(id)
		return
	active[id].step += 1
	active[id].progress = 0
	if active[id].step >= defs[id].steps.size():
		_complete(id)
	else:
		state.quest_updated.emit(id)
		_settle(id)

func _complete(id: String) -> void:
	active.erase(id)
	done.append(id)
	var reward: Dictionary = defs[id].reward
	for r in reward.get("items", []):
		var got := Game.inventory().add(r.id, int(r.count))
		if got < int(r.count):
			_drop_at_feet(r.id, int(r.count) - got)
	state.caps += int(reward.get("caps", 0))
	state.quest_done.emit(id)
	Game.sfx("equip")
	state.call("_toast", "%s — done  (+%d spirit shards)" % [defs[id].title, int(reward.get("caps", 0))])

func _drop_at_feet(item_id: String, n: int) -> void:
	var player: Node3D = state.player
	if player == null:
		push_warning("Quests: no room for %d %s and no world to drop it in" % [n, item_id])
		return
	var p := Pickup.create(item_id, n)
	player.get_parent().add_child(p)
	p.global_position = player.global_position + player.global_basis.x * 0.6

## True when the player stands within VISIT_REACH of the footprint of a ruin of that site.
func at_site(site: String) -> bool:
	var player: Node3D = state.player
	var world: Node = state.world
	if player == null or world == null or not sites.has(site):
		return false
	for r in sites[site]:
		var body := world.get_node_or_null("Ruins/%s" % r) as Node3D
		if body == null:
			continue
		var shape := body.get_node_or_null("CollisionShape3D") as CollisionShape3D
		var half := Vector3.ONE * 0.5
		if shape and shape.shape is BoxShape3D:
			half = (shape.shape as BoxShape3D).size * 0.5
		var local := body.global_transform.affine_inverse() * player.global_position
		var outside := Vector2(maxf(0.0, absf(local.x) - half.x), maxf(0.0, absf(local.z) - half.z))
		if outside.length() <= VISIT_REACH:
			return true
	return false

# --- save --------------------------------------------------------------------------

func to_save() -> Dictionary:
	return {"active": active.duplicate(true), "done": done.duplicate(), "read_notes": read_notes.duplicate(), "radio_t": radio_t, "radio_started": radio_started}

func from_save(d: Dictionary) -> void:
	reset()
	for id in d.active:
		if defs.has(id):
			var a: Dictionary = d.active[id]
			active[id] = {"step": clampi(int(a.step), 0, defs[id].steps.size() - 1), "progress": maxi(0, int(a.progress))}
	for id in d.done:
		if defs.has(id) and not id in done:
			done.append(id)
	read_notes.assign(d.read_notes)
	radio_t = float(d.radio_t)
	radio_started = clampi(int(d.radio_started), 0, radio_quests().size())

static func check_save(d: Variant) -> String:
	if not d is Dictionary or not d.get("active") is Dictionary or not d.get("done") is Array or not d.get("read_notes") is Array:
		return "bad quests block"
	for id in d.active:
		var a: Variant = d.active[id]
		if not a is Dictionary or not _whole(a.get("step")) or not _whole(a.get("progress")):
			return "bad quest progress for %s" % id
	for k in ["done", "read_notes"]:
		if not d[k].all(func(x): return x is String):
			return "quests.%s must hold strings" % k
	if not _whole(d.get("radio_started")) or not ((d.get("radio_t") is float or d.get("radio_t") is int) and is_finite(float(d.radio_t))):
		return "bad radio timer"
	return ""

static func _whole(v: Variant) -> bool:
	return (v is int or v is float) and is_finite(float(v)) and float(v) == floorf(float(v)) and float(v) >= 0.0
