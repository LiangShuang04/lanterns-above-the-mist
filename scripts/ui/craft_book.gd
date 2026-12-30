class_name CraftBook
## Recipes for the crafting panel: data/recipes.json, with the backend's Crafting script
## doing the real work when it exists. Every backend call is in this file.
##
## Consumed, whichever exists: an autoload "Crafting", or res://scripts/backend/crafting.gd
## (instance or static methods): recipes_for(station) -> Array of recipe ids or dicts,
## can_craft(recipe_id) -> bool, craft(recipe_id) -> bool (or anything truthy).
## Without it: every recipe of the station is known, crafting takes the inputs from the
## pack and puts the output in, at once.

const PATH := "res://data/recipes.json"
const SCRIPT := "res://scripts/backend/crafting.gd"

static var _recipes := {}
static var _order: Array[String] = []
static var _provider: Object
static var _looked := false

static func all() -> Dictionary:
	if _recipes.is_empty():
		var f := FileAccess.open(PATH, FileAccess.READ)
		var data = JSON.parse_string(f.get_as_text()) if f else null
		if data is Array:
			for r in data:
				if r is Dictionary and r.get("id") is String:
					_recipes[r.id] = r
					_order.append(r.id)
	return _recipes

static func provider() -> Object:
	var node := Game._root().get_node_or_null("Crafting")
	if node:
		return node
	# the backend keeps its Crafting instance on GameState
	var state := Game.state()
	var owned: Variant = state.get("crafting") if state else null
	if owned is Object:
		return owned
	if not _looked:
		_looked = true
		if ResourceLoader.exists(SCRIPT):
			var s := load(SCRIPT) as Script
			if s:
				if s.can_instantiate() and not s.get_instance_base_type() in ["Node", "Node3D"]:
					var init := s.get_script_method_list().filter(func(m): return m.name == "_init")
					var argc: int = init[0].args.size() if not init.is_empty() else 0
					# a Crafting that needs its owner comes from GameState (above), never built here
					_provider = s.new() if argc == 0 else null
				else:
					_provider = s
	return _provider

static func _has(p: Object, method: String) -> bool:
	return p != null and (p.has_method(method) or (p is Script and (p as Script).get_script_method_list().any(func(m): return m.name == method)))

## The recipes known at a station, as dicts from recipes.json.
static func recipes_for(station: String) -> Array[Dictionary]:
	all()
	var out: Array[Dictionary] = []
	var p := provider()
	if _has(p, "recipes_for"):
		for r in p.call("recipes_for", station):
			var d: Dictionary = r if r is Dictionary else _recipes.get(str(r), {})
			if not d.is_empty():
				out.append(d)
		return out
	for id in _order:
		if _recipes[id].get("station", "") == station:
			out.append(_recipes[id])
	return out

## How many recipes need another station than `station`.
static func elsewhere(station: String) -> int:
	return all().values().filter(func(r): return r.get("station", "") != station).size()

static func owned(id: String) -> int:
	return Game.inventory().count_of(id)

static func can_craft(recipe: Dictionary) -> bool:
	var p := provider()
	if _has(p, "can_craft"):
		return bool(p.call("can_craft", recipe.id))
	for i in recipe.get("inputs", []):
		if owned(i.id) < int(i.count):
			return false
	return Game.inventory().room_for(recipe.output, int(recipe.get("output_count", 1))) >= int(recipe.get("output_count", 1))

## Crafts once; true on success.
static func craft(recipe: Dictionary) -> bool:
	var p := provider()
	if _has(p, "craft"):
		var r = p.call("craft", recipe.id)
		return r != null and r != false and not (r is Dictionary and r.is_empty())
	if not can_craft(recipe):
		return false
	for i in recipe.inputs:
		Game.inventory().remove(i.id, int(i.count))
	Game.inventory().add(recipe.output, int(recipe.get("output_count", 1)))
	return true
