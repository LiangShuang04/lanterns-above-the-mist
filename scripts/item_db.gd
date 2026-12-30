extends Node

var _items: Dictionary = {}

func _ready() -> void:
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
		_items[item.id] = item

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
	return true

func _is_number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))

func get_item(id: String) -> Dictionary:
	return _items.get(id, {}).duplicate(true)

func all_items() -> Array:
	return _items.values().duplicate(true)
