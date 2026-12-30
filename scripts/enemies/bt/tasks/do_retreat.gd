extends BTAction
## Retreat directly away from the player.

func _tick(_delta: float) -> int:
	var enemy := agent as WastelandEnemy
	if enemy == null or not is_instance_valid(enemy.player):
		return BT.FAILURE
	var away := enemy.global_position - enemy.player.global_position
	away.y = 0
	away = away.normalized() if away.length_squared() > 0.001 else Vector3.FORWARD
	enemy.goal = enemy.global_position + away * 5.0
	enemy.moving = true
	return BT.SUCCESS
