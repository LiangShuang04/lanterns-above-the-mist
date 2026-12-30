class_name Crafting
extends RefCounted
## Recipes from data/recipes.json (Game.state().crafting). A recipe is made at its station:
## "hands" recipes anywhere, "workbench" / "campfire" ones only at that station (the world
## has none yet, so for now only "hands" works in play). craft() is all-or-nothing: the
## inputs leave the pack and the output goes in only if the output fits (weight and slots);
## otherwise nothing changes. `time` is how long the UI should show the work taking.
##
## Unlocks: "start" recipes are known from the start; "found_note" ones are learned one per
## note read, in file order; "quest" ones one per quest finished, in file order.

signal crafted(recipe_id: String)

const PATH := "res://data/recipes.json"
const STATIONS := ["hands", "workbench", "campfire"]

var state: Node
var defs := {}
var order: Array = []

func _init(owner_state: Node) -> void:
	state = owner_state
	var r: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if r is Array:
		for e in r:
			if e is Dictionary and e.get("id") is String:
				defs[e.id] = e
				order.append(e.id)
	else:
		push_warning("Crafting: data/recipes.json missing or not an array")

func get_recipe(id: String) -> Dictionary:
	return defs.get(id, {}).duplicate(true)

## Recipes that can be made at `station` (its own plus the "hands" ones), each a copy with
## "unlocked" and "can_craft" added, in file order.
func recipes_for(station: String) -> Array:
	var out := []
	for id in order:
		var r: Dictionary = defs[id]
		if r.station == "hands" or r.station == station:
			var c := r.duplicate(true)
			c.unlocked = is_unlocked(id)
			c.can_craft = can_craft(id, station)
			out.append(c)
	return out

func is_unlocked(id: String) -> bool:
	if not defs.has(id):
		return false
	var kind: String = defs[id].unlock
	if kind == "start":
		return true
	var rank := order.filter(func(x): return defs[x].unlock == kind).find(id)
	match kind:
		"found_note":
			return rank < _notes_read()
		"quest":
			return rank < state.quests.done.size()
	return false

func _notes_read() -> int:
	var n := 0
	for note in state.quests.read_notes:
		if Game.items().get_item(note).get("readable", false):
			n += 1
	return n

func can_craft(id: String, station := "hands") -> bool:
	return why_not(id, station) == ""

## "" when it can be made right now, otherwise the reason (for the UI).
func why_not(id: String, station := "hands") -> String:
	if not defs.has(id):
		return "No such recipe"
	var r: Dictionary = defs[id]
	if r.station != "hands" and r.station != station:
		return "Needs a %s" % r.station
	if not is_unlocked(id):
		return "Not learned yet"
	var inv := Game.inventory()
	for i in r.inputs:
		if inv.count_of(i.id) < int(i.count):
			return "Needs %d %s" % [int(i.count), Game.items().get_item(i.id).get("name", i.id)]
	var items := Game.items()
	var w := inv.weight() + float(items.get_item(r.output).get("weight", 0.0)) * int(r.output_count)
	for i in r.inputs:
		w -= float(items.get_item(i.id).get("weight", 0.0)) * int(i.count)
	if w > inv.MAX_WEIGHT + 1e-6:
		return "Too heavy to carry"
	if not _fits_after(r):
		return "No room in the pack"
	return ""

## Would the output find slots once the inputs are gone? Worked on a copy of the slots.
func _fits_after(r: Dictionary) -> bool:
	var slots: Array = Game.inventory().slots.duplicate(true)
	for i in r.inputs:
		var left := int(i.count)
		for k in range(slots.size() - 1, -1, -1):
			if left <= 0:
				break
			if slots[k].get("id") == i.id:
				var n := mini(left, int(slots[k].count))
				slots[k].count -= n
				left -= n
				if slots[k].count <= 0:
					slots[k] = {}
	var stack := int(Game.items().get_item(r.output).get("stack", 1))
	var space := 0
	for s in slots:
		if s.is_empty():
			space += stack
		elif s.id == r.output:
			space += stack - int(s.count)
	return space >= int(r.output_count)

## Makes one batch at `station`. Returns false (and changes nothing) when it can't.
func craft(id: String, station := "hands") -> bool:
	if not can_craft(id, station):
		return false
	var r: Dictionary = defs[id]
	var inv := Game.inventory()
	for i in r.inputs:
		inv.remove(i.id, int(i.count))
	var got := inv.add(r.output, int(r.output_count))
	if got < int(r.output_count):
		# cannot happen after can_craft; undo anyway rather than lose anything
		push_error("Crafting: %s did not fit after all, undoing" % id)
		inv.remove(r.output, got)
		for i in r.inputs:
			inv.add(i.id, int(i.count))
		return false
	Game.sfx("equip")
	crafted.emit(id)
	return true
