extends Node
## The pack (autoload "Inventory"): a fixed number of slots, each one item id with a count up
## to that item's stack size, and a carry-weight limit. Pure data: no nodes, no UI.

signal changed
signal used(item: Dictionary)
signal equipped_changed

## What is in hand and on the body: item ids from the pack ("" = nothing). An equipped item
## stays in its slot; when the last copy leaves the pack it is unequipped.
var equipped := {"weapon": "", "armor": ""}

const SLOTS := 24
const MAX_WEIGHT := 30.0

var slots: Array[Dictionary] = []  # {"id": String, "count": int}

func _init() -> void:
	clear()

func clear() -> void:
	slots.clear()
	for i in SLOTS:
		slots.append({})
	equipped = {"weapon": "", "armor": ""}
	changed.emit()
	equipped_changed.emit()

## Equips the item in a pack slot if it is a weapon or armor. Returns true on success.
func equip(index: int) -> bool:
	if index < 0 or index >= slots.size() or slots[index].is_empty():
		return false
	var item := Game.items().get_item(slots[index].id)
	if not item.category in ["weapon", "armor"]:
		return false
	equipped[item.category] = item.id
	equipped_changed.emit()
	changed.emit()
	return true

func unequip(kind: String) -> void:
	if equipped.get(kind, "") != "":
		equipped[kind] = ""
		equipped_changed.emit()
		changed.emit()

## The equipped item's data, or {} (kind: "weapon" or "armor").
func equipped_item(kind: String) -> Dictionary:
	var id: String = equipped.get(kind, "")
	return {} if id == "" else Game.items().get_item(id)

func _drop_missing_equipment() -> void:
	for kind in equipped:
		if equipped[kind] != "" and count_of(equipped[kind]) == 0:
			equipped[kind] = ""
			equipped_changed.emit()

func weight() -> float:
	var w := 0.0
	for s in slots:
		if not s.is_empty():
			w += float(Game.items().get_item(s.id).get("weight", 0.0)) * s.count
	return w

func count_of(id: String) -> int:
	var n := 0
	for s in slots:
		if s.get("id") == id:
			n += s.count
	return n

## How many of `count` would fit right now (by stacks, free slots and weight).
func room_for(id: String, count := 1) -> int:
	var item := Game.items().get_item(id)
	if item.is_empty():
		return 0
	var each := float(item.weight)
	var by_weight := count if each <= 0.0 else mini(count, int(floor((MAX_WEIGHT - weight()) / each + 1e-6)))
	var space := 0
	for s in slots:
		if s.is_empty():
			space += item.stack
		elif s.id == id:
			space += item.stack - s.count
	return maxi(0, mini(by_weight, space))

## Adds up to `count`; returns how many were taken (the rest stay where they were).
func add(id: String, count := 1) -> int:
	var take := room_for(id, count)
	if take <= 0:
		return 0
	var left := take
	var stack: int = Game.items().get_item(id).stack
	for s in slots:  # top up existing stacks first
		if left > 0 and s.get("id") == id and s.count < stack:
			var n := mini(left, stack - s.count)
			s.count += n
			left -= n
	for i in slots.size():
		if left <= 0:
			break
		if slots[i].is_empty():
			var n := mini(left, stack)
			slots[i] = {"id": id, "count": n}
			left -= n
	changed.emit()
	return take

## Removes up to `count` of an item (from the last stacks first); returns how many.
func remove(id: String, count := 1) -> int:
	var left := count
	for i in range(slots.size() - 1, -1, -1):
		if left <= 0:
			break
		if slots[i].get("id") == id:
			var n := mini(left, slots[i].count)
			slots[i].count -= n
			left -= n
			if slots[i].count <= 0:
				slots[i] = {}
	if left != count:
		_drop_missing_equipment()
		changed.emit()
	return count - left

## Takes everything out of one slot; returns {"id", "count"} or {}.
func take_slot(index: int, count := -1) -> Dictionary:
	if index < 0 or index >= slots.size() or slots[index].is_empty():
		return {}
	var s := slots[index]
	var n: int = s.count if count < 0 else mini(count, s.count)
	s.count -= n
	var out := {"id": s.id, "count": n}
	if s.count <= 0:
		slots[index] = {}
	_drop_missing_equipment()
	changed.emit()
	return out

## Consumables only: uses one from the slot and announces it (whoever tracks health, water,
## food and radiation listens to `used`).
func use(index: int) -> bool:
	if index < 0 or index >= slots.size() or slots[index].is_empty():
		return false
	var item := Game.items().get_item(slots[index].id)
	if item.category != "consumable":
		return false
	take_slot(index, 1)
	used.emit(item)
	return true
