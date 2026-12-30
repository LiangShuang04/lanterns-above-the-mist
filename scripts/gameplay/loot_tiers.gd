class_name LootTiers
extends RefCounted
## Roll tables for sealed spirit chests: pick items from the whole item table by rarity
## weights for the chest's tier, never junk, with at least one consumable in every roll.

const RARITY_ORDER := ["common", "uncommon", "rare"]
const WEIGHTS := {
	1: {"common": 75.0, "uncommon": 22.0, "rare": 3.0},
	2: {"common": 45.0, "uncommon": 43.0, "rare": 12.0},
	3: {"common": 15.0, "uncommon": 50.0, "rare": 35.0},
}
const CATEGORIES := ["weapon", "armor", "consumable", "material", "tool"]

static var _pool: Array = []

## Returns an array of {"id": String, "count": int}, one entry per rolled stack.
static func roll(tier: int, rolls: int, rng: RandomNumberGenerator) -> Array:
	var weights: Dictionary = WEIGHTS.get(clampi(tier, 1, 3), WEIGHTS[1])
	var pool := _items()
	var out: Array = []
	var has_consumable := false
	for i in maxi(0, rolls):
		var only_consumable := i == 0
		var picked := _pick(weights, rng, pool, only_consumable)
		if picked.is_empty():
			picked = _pick(weights, rng, pool, false)
		if picked.is_empty():
			continue
		var id := str(picked.id)
		if picked.category == "consumable":
			has_consumable = true
		var stack := maxi(1, int(picked.get("stack", 1)))
		var count := 1 if stack <= 1 else rng.randi_range(1, mini(stack, 3))
		var merged := false
		for entry: Dictionary in out:
			if entry.id == id:
				entry.count = int(entry.count) + count
				merged = true
				break
		if not merged:
			out.append({"id": id, "count": count})
	if rolls > 0 and not has_consumable:
		var fallback := _pick(weights, rng, pool, true)
		if not fallback.is_empty():
			out.append({"id": str(fallback.id), "count": 1})
	return out

static func _items() -> Array:
	if _pool.is_empty():
		for item: Dictionary in Game.items().all_items():
			if str(item.get("category", "")) in CATEGORIES:
				_pool.append(item)
	return _pool

static func _pick(weights: Dictionary, rng: RandomNumberGenerator, pool: Array, only_consumable: bool) -> Dictionary:
	var available: Array = []
	for item: Dictionary in pool:
		if only_consumable and item.category != "consumable":
			continue
		if not weights.has(item.rarity):
			continue
		available.append(item)
	if available.is_empty():
		return {}
	var total := 0.0
	for rarity in RARITY_ORDER:
		if weights.has(rarity) and available.any(func(it: Dictionary) -> bool: return it.rarity == rarity):
			total += float(weights[rarity])
	if total <= 0.0:
		return available[rng.randi() % available.size()]
	var target := rng.randf() * total
	var chosen_rarity := ""
	for rarity in RARITY_ORDER:
		if not weights.has(rarity):
			continue
		if not available.any(func(it: Dictionary) -> bool: return it.rarity == rarity):
			continue
		target -= float(weights[rarity])
		if target < 0.0:
			chosen_rarity = rarity
			break
	if chosen_rarity == "":
		chosen_rarity = RARITY_ORDER[0]
	var bucket: Array = available.filter(func(it: Dictionary) -> bool: return it.rarity == chosen_rarity)
	if bucket.is_empty():
		bucket = available
	return bucket[rng.randi() % bucket.size()]
