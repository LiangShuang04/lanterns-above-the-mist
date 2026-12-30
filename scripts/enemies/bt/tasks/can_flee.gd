extends BTCondition
## A hurt beast below 22% health breaks off and flees.

func _tick(_delta: float) -> int:
	var enemy := agent as WastelandEnemy
	if enemy and enemy.faction == "beast" and enemy.health < enemy.max_health * 0.22:
		return BT.SUCCESS
	return BT.FAILURE
