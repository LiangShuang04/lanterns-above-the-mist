extends BTCondition
## Throwers back away when the player closes inside 60% of their attack range.

func _tick(_delta: float) -> int:
	var enemy := agent as WastelandEnemy
	if enemy and enemy.behaviour == "thrower" and enemy.distance_to_player() < float(enemy.data.attack_range) * 0.6:
		return BT.SUCCESS
	return BT.FAILURE
