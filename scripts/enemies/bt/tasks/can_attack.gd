extends BTCondition
## In range, off cooldown and with line of sight.

func _tick(_delta: float) -> int:
	var enemy := agent as WastelandEnemy
	if enemy == null or not is_instance_valid(enemy.player):
		return BT.FAILURE
	if Game.vitals().dead:
		return BT.FAILURE
	if enemy.cooldown <= 0 and enemy.can_see_player and enemy.distance_to_player() <= float(enemy.data.attack_range):
		return BT.SUCCESS
	return BT.FAILURE
