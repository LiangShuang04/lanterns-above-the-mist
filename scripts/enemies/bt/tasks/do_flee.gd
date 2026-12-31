extends BTAction
## Enter the flee state and pick a point away from the player.

func _tick(_delta: float) -> int:
	var enemy := agent as WastelandEnemy
	if enemy == null:
		return BT.FAILURE
	var target := enemy.target_node()
	if target == null:
		return BT.FAILURE
	var away := enemy.global_position - target.global_position
	away.y = 0
	away = away.normalized() if away.length_squared() > 0.001 else Vector3.FORWARD
	enemy.goal = enemy.global_position + away * 9.0
	enemy.moving = true
	enemy.transition("flee")
	return BT.SUCCESS
