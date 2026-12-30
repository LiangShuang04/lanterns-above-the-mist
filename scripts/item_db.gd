extends Node

var _items: Dictionary = {}

func _init() -> void:
	var file := FileAccess.open("res://data/items.json", FileAccess.READ)
	if file == null:
		push_error("ItemDB: cannot open items.json")
		return
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK or not json.data is Array:
		push_error("ItemDB: expected a JSON array of items")
		return
	for item in json.data:
		if not _valid_item(item):
			push_error("ItemDB: invalid item: %s" % str(item))
			continue
		if _items.has(item.id):
			push_error("ItemDB: duplicate id: %s" % item.id)
			continue
		_items[item.id] = _with_defaults(item)

func _valid_item(item: Variant) -> bool:
	if not item is Dictionary:
		return false
	for key in ["id", "name", "category", "rarity", "description"]:
		if not item.get(key) is String or item[key].is_empty():
			return false
	for key in ["value", "weight"]:
		if not _is_number(item.get(key)):
			return false
	if not item.get("stats") is Dictionary:
		return false
	for key in item.stats:
		if not key is String or not _is_number(item.stats[key]):
			return false
	# optional: how many fit in one slot, how it looks lying in the world, where it lies
	if item.has("stack") and not (_is_number(item.stack) and int(item.stack) >= 1):
		return false
	if item.has("look"):
		var look: Variant = item.look
		if not look is Dictionary or not look.get("shape") is String or not look.get("size") is Array or look.size.size() != 3:
			return false
		for v in look.size:
			if not _is_number(v) or v <= 0.0:
				return false
	if item.has("spawn"):
		var sp: Variant = item.spawn
		if not sp is Dictionary or not sp.get("where") is Array or not _is_number(sp.get("count")):
			return false
	return true

const SINGLE := ["weapon", "armor", "tool"]

func _with_defaults(item: Dictionary) -> Dictionary:
	if not item.has("stack"):
		item.stack = 1 if item.category in SINGLE else 10
	item.stack = int(item.stack)
	if not item.has("look"):
		item.look = {"shape": "box", "size": [0.3, 0.12, 0.2], "color": "#6b6258", "metal": 0.3, "rough": 0.8}
	if not item.has("spawn"):
		item.spawn = {"where": [], "count": 0}
	return item

func _is_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))

func get_item(id: String) -> Dictionary:
	return _items.get(id, {}).duplicate(true)

func all_items() -> Array:
	return _items.values().duplicate(true)
