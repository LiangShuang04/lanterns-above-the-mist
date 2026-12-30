class_name EliteAffixes
extends RefCounted
## Eligible affixes occupy disjoint intervals of one seeded roll. This preserves
## each spawn_chance and permits at most one affix, with the remainder ordinary.
static var affixes: Array = []
static var names: Dictionary = {}

static func load_content() -> void:
	if affixes.is_empty():
		affixes = JSON.parse_string(FileAccess.get_file_as_string("res://data/elites.json"))
		names = JSON.parse_string(FileAccess.get_file_as_string("res://data/enemy_names.json"))

static func roll(entry: Dictionary, uid: String) -> Dictionary:
	load_content()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(uid + ":elite")
	var chance := rng.randf()
	for affix: Dictionary in affixes:
		if entry.faction not in affix.factions:
			continue
		chance -= float(affix.spawn_chance)
		if chance < 0:
			var pool: Array = names.get(entry.faction, [])
			var individual := str(pool[rng.randi() % pool.size()]) if not pool.is_empty() else ""
			return apply(entry, affix, individual)
	return entry.duplicate(true)

static func apply(entry: Dictionary, affix: Dictionary, individual := "") -> Dictionary:
	var result := entry.duplicate(true)
	result.elite = affix.duplicate(true)
	for pair in [["health", "health_mult"], ["damage", "damage_mult"], ["move_speed", "speed_mult"], ["windup", "windup_mult"]]:
		result[pair[0]] = float(entry[pair[0]]) * float(affix[pair[1]])
	result.name = "%s%s %s" % [individual + ", " if not individual.is_empty() else "", affix.prefix, entry.name]
	result.body.color = "#" + Color(str(entry.body.color)).lerp(Color(str(affix.tint)), 0.55).to_html(false)
	result.body.accent = str(affix.tint)
	return result

static func on_hit(player: Node3D, affix: Dictionary, from: Vector3) -> void:
	# Called only after a successful hit; the guard also makes direct calls safe.
	if affix.is_empty() or CombatDamage.invulnerable(player) or Game.vitals().dead:
		return
	match affix.get("effect", "none"):
		"irradiated":
			Game.vitals().radiation = clampf(Game.vitals().radiation + float(affix.effect_value), 0, 100)
			Game.vitals().changed.emit()
		"burning":
			var burn := player.get_node_or_null("EliteBurn")
			if not burn:
				burn = preload("res://scripts/combat/elite_burn.gd").new()
				burn.name = "EliteBurn"
				player.add_child(burn)
			burn.call("ignite", float(affix.effect_value), from)
