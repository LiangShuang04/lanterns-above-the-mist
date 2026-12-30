extends BTAction
## Walk straight at the player and stop inside attack range.

func _tick(_delta: float) -> int:
	var enemy := agent as WastelandEnemy
	if enemy == null or not is_instance_valid(enemy.player):
		return BT.FAILURE
	var distance := enemy.distance_to_player()
	enemy.goal = enemy.player.global_position
	enemy.moving = distance > float(enemy.data.attack_range) * 0.85
	return BT.SUCCESS
