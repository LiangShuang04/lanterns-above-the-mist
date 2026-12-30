extends "res://scripts/enemies/enemy.gd"
## The Unstruck Bell: three health phases with their own attack sets.

const PHASE_ATTACKS := {
	1: ["chain_slam", "beam_thrust"],
	2: ["chain_slam", "beam_thrust", "toll"],
	3: ["toll", "drop", "chain_slam"],
}

func current_boss_phase() -> int:
	var ratio := health / maxf(max_health, 0.001)
	if ratio > 0.66:
		return 1
	if ratio > 0.33:
		return 2
	return 3

func phase_number() -> int:
	return current_boss_phase()

func attack_names() -> Array[String]:
	var result: Array[String] = []
	for attack_name in PHASE_ATTACKS.get(current_boss_phase(), []):
		if not attack_data(str(attack_name)).is_empty():
			result.append(str(attack_name))
	if result.is_empty():
		for attack_name in super.attack_names():
			result.append(attack_name)
	return result
