extends RefCounted
## Data-driven attack shape lookup for the enemy_types attacks. The JSON telegraphs
## describe the shape; this table maps each (enemy id, attack name) to its hit volume.
## Unknown attacks fall back to keyword matching so new enemy types work without code.

const TABLE := {
	"bell_warden": {
		"chain_slam": {"shape": "arc", "arc": 100.0, "strength": 5.0},
		"beam_thrust": {"shape": "line", "width": 1.3, "strength": 3.0},
		"toll": {"shape": "ring", "start_radius": 0.4, "jump_height": 0.35},
		"drop": {"shape": "leap", "radius": 2.6, "moving": true, "strength": 5.0},
	},
	"pangolin": {
		"roll": {"shape": "line", "width": 1.5, "moving": true},
		"sweep": {"shape": "arc", "arc": 150.0},
		"slam": {"shape": "arc", "arc": 80.0},
	},
	"heron": {
		"spit": {"shape": "projectile", "targeted": true, "radius": 1.8, "arc_height": 1.8},
		"stab": {"shape": "line", "width": 0.9},
		"gust": {"shape": "arc", "arc": 110.0, "strength": 5.0},
	},
	"cairnback_mimic": {
		"slam": {"shape": "ring", "start_radius": 0.4},
		"shard_volley": {"shape": "projectile", "targeted": false, "fan": 3, "spread": 0.28, "width": 0.55, "arc_height": 0.2},
		"crumble_dash": {"shape": "line", "width": 1.6, "moving": true},
	},
	"slagtusk": {
		"molten_rush": {"shape": "line", "width": 1.5, "moving": true},
		"tusk_gore": {"shape": "arc", "arc": 90.0},
		"fault_stomp": {"shape": "ring", "start_radius": 0.4},
	},
	"sleeve_silk_weaver": {
		"veil_snare": {"shape": "ring", "start_radius": 0.5},
		"silk_drop": {"shape": "leap", "radius": 2.2, "moving": true},
		"fang_lash": {"shape": "arc", "arc": 90.0},
	},
	"cinderbill": {
		"dive": {"shape": "line", "width": 1.8, "moving": true},
		"rake": {"shape": "arc", "arc": 80.0},
		"gust": {"shape": "arc", "arc": 110.0, "strength": 5.0},
	},
	"rimebelly_toad": {
		"icy_tongue": {"shape": "line", "width": 0.9},
		"frost_leap": {"shape": "leap", "radius": 2.0, "moving": true},
		"rime_burst": {"shape": "ring", "start_radius": 0.4},
	},
}

static func config(enemy_id: String, attack_name: String, attack_data: Dictionary = {}) -> Dictionary:
	var result := {
		"shape": "arc",
		"arc": 90.0,
		"width": 1.5,
		"radius": 2.4,
		"start_radius": 0.4,
		"jump_height": 0.35,
		"strength": 2.0,
		"moving": false,
		"targeted": false,
		"fan": 1,
		"spread": 0.0,
		"arc_height": 0.35,
	}
	if attack_data.has("shape"):
		result["shape"] = str(attack_data.shape)
		return merge(result, attack_data)
	var by_enemy: Dictionary = TABLE.get(enemy_id, {})
	if by_enemy.has(attack_name):
		return merge(result, by_enemy[attack_name])
	# Keyword fallback for attacks added later.
	var lower := attack_name.to_lower()
	if "spit" in lower or "volley" in lower or "shard" in lower or "shot" in lower or "bolt" in lower:
		result["shape"] = "projectile"
		result["targeted"] = "spit" in lower or "shot" in lower
	elif "toll" in lower or "stomp" in lower or "ring" in lower or "shock" in lower:
		result["shape"] = "ring"
	elif "drop" in lower or "leap" in lower or "pounce" in lower:
		result["shape"] = "leap"
		result["moving"] = true
	elif "thrust" in lower or "stab" in lower or "gore" in lower or "beam" in lower or "rush" in lower or "dash" in lower or "roll" in lower or "charge" in lower:
		result["shape"] = "line"
		result["moving"] = "rush" in lower or "dash" in lower or "roll" in lower or "charge" in lower
	return result

static func merge(base: Dictionary, extra: Dictionary) -> Dictionary:
	var out := base.duplicate(true)
	for key in extra:
		if key in ["telegraph", "counter", "name", "windup", "active", "recover", "damage", "range"]:
			continue
		out[key] = extra[key]
	return out
