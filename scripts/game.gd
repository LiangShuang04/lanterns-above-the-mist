class_name Game
## The autoloads, reached through the scene tree. Scripts that name an autoload directly
## (ItemDB.x) fail to compile when they are compiled before the autoloads exist, which is
## what `--check-only` and tool scripts do; through here they always compile.

const Pack := preload("res://scripts/inventory.gd")
const Items := preload("res://scripts/item_db.gd")
const Condition := preload("res://scripts/vitals.gd")

static func _root() -> Window:
	return (Engine.get_main_loop() as SceneTree).root

static func items() -> Items:
	return _root().get_node("ItemDB")

static func inventory() -> Pack:
	return _root().get_node("Inventory")

static func vitals() -> Condition:
	return _root().get_node("Vitals")

## Sound hook for every team: plays a named sound event if the audio autoload ("Sfx", from
## the audio team) exists, and does nothing otherwise. `at` = world position, INF = not 3D.
static func sfx(event: String, at := Vector3.INF) -> void:
	var s := _root().get_node_or_null("Sfx")
	if s:
		s.call("play", event, at)

## The backend's game state autoload ("GameState"), or null before it exists.
static func state() -> Node:
	return _root().get_node_or_null("GameState")

## The spells autoload ("Spells"), or null before it exists.
static func spells() -> Node:
	return _root().get_node_or_null("Spells")
