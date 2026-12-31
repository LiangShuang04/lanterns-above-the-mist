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
	"abacus_adept": {
		"bead_volley": {"shape": "projectile", "targeted": true, "radius": 2.0, "arc_height": 0.9},
		"abacus_sweep": {"shape": "arc", "arc": 130.0},
		"debt_mark": {"shape": "ring", "start_radius": 0.4},
	},
	"petalgill_serpent": {
		"coil_strike": {"shape": "line", "width": 0.9},
		"petal_burst": {"shape": "ring", "start_radius": 0.4},
		"spring_jet": {"shape": "line", "width": 1.1},
	},
	"stele_warden": {
		"seal_stamp": {"shape": "leap", "radius": 2.2, "moving": false, "strength": 4.0},
		"arm_sweep": {"shape": "arc", "arc": 140.0, "strength": 3.0},
		"inscription_line": {"shape": "line", "width": 1.4, "strength": 3.5},
	},
	"thousandwick_motes": {
		"cyclone_surge": {"shape": "ring", "start_radius": 0.4},
		"wick_gust": {"shape": "line", "width": 1.1},
		"mote_rain": {"shape": "leap", "radius": 2.4, "moving": false},
	},
	"mistsea_ray": {
		"surge": {"shape": "ring", "start_radius": 0.6},
		"wing_slash": {"shape": "arc", "arc": 140.0},
		"tail_lash": {"shape": "ring", "start_radius": 0.4},
	},
	"hollow_antler_king": {
		"eclipse_burst": {"shape": "ring", "start_radius": 0.6},
		"crown_gore": {"shape": "line", "width": 1.6, "moving": true},
		"frost_gale": {"shape": "arc", "arc": 110.0, "strength": 4.0},
	},
	"stormknot_elder": {
		"stormlash": {"shape": "arc", "arc": 130.0, "strength": 3.0},
		"rootburst": {"shape": "ring", "start_radius": 0.8},
		"bough_swing": {"shape": "arc", "arc": 90.0, "strength": 2.0},
	},
}

static func config(enemy_id: String, attack_name: String, attack_data: Dictionary = {}, build: String = "") -> Dictionary:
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
	if not by_enemy.is_empty() and by_enemy.has(attack_name):
		return merge(result, by_enemy[attack_name])
	if not build.is_empty() and build != enemy_id:
		var by_build: Dictionary = TABLE.get(build, {})
		if by_build.has(attack_name):
			return merge(result, by_build[attack_name])
	if not by_enemy.is_empty():
		# The enemy has its own table but this is a new attack: use keyword rules.
		pass
	# Keyword fallback for attacks added later.
	var lower := attack_name.to_lower()
	if "spit" in lower or "volley" in lower or "shard" in lower or "shot" in lower or "bolt" in lower or "spray" in lower or "droplet" in lower or "dart" in lower or "mote" in lower:
		result["shape"] = "projectile"
		result["targeted"] = "spit" in lower or "shot" in lower or "volley" in lower
		result["fan"] = 3 if "volley" in lower or "fan" in lower else 1
		result["spread"] = 0.28 if int(result["fan"]) > 1 else 0.0
	elif "toll" in lower or "stomp" in lower or "ring" in lower or "shock" in lower or "burst" in lower or "surge" in lower or "cyclone" in lower or "storm" in lower or "nova" in lower:
		result["shape"] = "ring"
	elif "stamp" in lower or "drop" in lower or "leap" in lower or "pounce" in lower:
		result["shape"] = "leap"
		result["moving"] = not ("stamp" in lower)
	elif "thrust" in lower or "stab" in lower or "gore" in lower or "beam" in lower or "rush" in lower or "dash" in lower or "roll" in lower or "charge" in lower or "jet" in lower or "line" in lower or "lance" in lower or "inscription" in lower:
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
