class_name BeastPack
extends RefCounted
## Story 040: the switch between our own beasts ("ours", the default) and the Quaternius
## pack animals ("pack") for the mapped four-legged beasts, plus the mapping table.
## Data: data/beast_pack.json. Our beasts are never deleted or changed; PackDriver simply
## swaps the visible body (and its clips) on mapped enemies while everything else (AI,
## behaviour, hitbox, health, damage) stays the enemy's own.

const SET_OURS := "ours"
const SET_PACK := "pack"

static var active_set := SET_OURS

static func config() -> Dictionary:
	return PackBody.config()

static func pair(enemy_id: String) -> Dictionary:
	var pairs: Variant = config().get("pairs", {})
	if pairs is Dictionary and (pairs as Dictionary).get(enemy_id) is Dictionary:
		return (pairs as Dictionary)[enemy_id] as Dictionary
	return {}

static func pack_for(enemy_id: String) -> String:
	return str(pair(enemy_id).get("pack", ""))

static func is_mapped(enemy_id: String) -> bool:
	return pack_for(enemy_id) != ""

static func mapped_ids() -> Array[String]:
	var out: Array[String] = []
	var pairs: Variant = config().get("pairs", {})
	if pairs is Dictionary:
		for enemy_id in (pairs as Dictionary).keys():
			out.append(str(enemy_id))
	return out

static func sets() -> Array:
	var raw: Variant = config().get("sets", [SET_OURS, SET_PACK])
	return raw if raw is Array else [SET_OURS, SET_PACK]

static func set_active_set(next: String) -> String:
	if next != SET_OURS and next != SET_PACK:
		return active_set
	active_set = next
	return active_set

static func toggle() -> String:
	return set_active_set(SET_PACK if active_set == SET_OURS else SET_OURS)

static func reset() -> void:
	active_set = str(config().get("default_set", SET_OURS))

## Target rendered height for a mapped beast's pack counterpart: our own beast model's
## measured rest-pose height (stored per pair) so both stand the same size on the ground.
static func target_height(enemy_id: String, fallback: float) -> float:
	var height := float(pair(enemy_id).get("ours_height", 0.0))
	return height if height > 0.0 else fallback

## Called from enemy.gd once per enemy after its own model is built. Unmapped enemies get
## nothing at all (no extra node, no cost).
static func attach(enemy: Node) -> Node:
	var enemy_id := str(enemy.get("enemy_id"))
	if not is_mapped(enemy_id):
		return null
	var existing := enemy.get_node_or_null("PackDriver")
	if existing != null:
		return existing
	var driver := PackDriver.create(enemy)
	enemy.add_child(driver)
	return driver
