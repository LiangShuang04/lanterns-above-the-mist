extends Node
## Spells autoload: the spell table (data/spells.json), the 6-slot hotbar, known spells,
## selection and cooldowns. SpellCaster casts from here; the HUD reads hotbar_slots().

signal slots_changed
signal selected_changed(index: int)

const SPELLS_PATH := "res://data/spells.json"
const SLOT_COUNT := 6
const DEFAULT_SLOTS := ["cinder_sparrows", "tide_bell"]

var spells: Dictionary = {}
var slots: Array[String] = []
var known: Array[String] = []
var selected := 0
var _cooldowns: Dictionary = {}

func _ready() -> void:
	load_spells()
	reset()

func load_spells() -> void:
	spells.clear()
	if not FileAccess.file_exists(SPELLS_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(SPELLS_PATH))
	if parsed is Array:
		for entry in parsed:
			if entry is Dictionary and entry.get("id") is String:
				spells[entry.id] = entry

## Back to a fresh run: the two starting spells learned and slotted, the rest empty until
## technique scrolls are read.
func reset() -> void:
	_cooldowns.clear()
	selected = 0
	slots.clear()
	for i in SLOT_COUNT:
		slots.append("")
	var fill := 0
	for id in DEFAULT_SLOTS:
		if spells.has(id) and fill < SLOT_COUNT:
			slots[fill] = id
			fill += 1
	known.clear()
	for i in SLOT_COUNT:
		var id := slots[i]
		if id != "" and not known.has(id):
			known.append(id)
	slots_changed.emit()
	selected_changed.emit(selected)

func def(id: String) -> Dictionary:
	return spells.get(id, {})

func slot_id(slot: int) -> String:
	if slot < 0 or slot >= slots.size():
		return ""
	return slots[slot]

func select(index: int) -> void:
	if index < 0 or index >= SLOT_COUNT or index == selected:
		return
	selected = index
	selected_changed.emit(selected)

func learn(id: String) -> bool:
	if not spells.has(id) or known.has(id):
		return false
	known.append(id)
	for i in SLOT_COUNT:
		if slots[i] == "":
			slots[i] = id
			break
	slots_changed.emit()
	return true

func cooldown_of(id: String) -> float:
	return float(_cooldowns.get(id, 0.0))

func cooldown_left(slot: int) -> float:
	var id := slot_id(slot)
	if id == "":
		return 0.0
	return cooldown_of(id)

func start_cooldown(slot: int, amount := -1.0) -> void:
	var id := slot_id(slot)
	if id == "":
		return
	var cd := float(def(id).get("cooldown", 0.0)) if amount < 0.0 else amount
	_cooldowns[id] = maxf(0.0, cd)
	slots_changed.emit()

func clear_cooldowns() -> void:
	if _cooldowns.is_empty():
		return
	_cooldowns.clear()
	slots_changed.emit()

func hotbar_slots() -> Array:
	var out: Array = []
	for i in SLOT_COUNT:
		var id := slot_id(i)
		var d := def(id)
		if id == "" or d.is_empty() or not known.has(id):
			out.append({})
			continue
		var hex := str(d.get("color", "#ffffff"))
		var col := Color.html(hex) if Color.html_is_valid(hex) else Color.WHITE
		out.append({
			"id": id,
			"name": str(d.get("name", id)),
			"icon_color": col,
			"cooldown_left": cooldown_of(id),
			"cooldown": float(d.get("cooldown", 0.0)),
			"qi_cost": float(d.get("qi_cost", 0.0)),
		})
	return out

func _process(delta: float) -> void:
	if _cooldowns.is_empty():
		return
	var finished := false
	for id in _cooldowns.keys():
		var left := float(_cooldowns[id]) - delta
		if left <= 0.0:
			_cooldowns.erase(id)
			finished = true
		else:
			_cooldowns[id] = left
	if finished:
		slots_changed.emit()
