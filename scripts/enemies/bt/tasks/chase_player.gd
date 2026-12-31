extends BTAction
## Walk straight at the player and stop inside attack range.

func _tick(_delta: float) -> int:
	var enemy := agent as WastelandEnemy
	if enemy == null:
		return BT.FAILURE
	var target := enemy.target_node()
	if target == null:
		return BT.FAILURE
	var distance := enemy.target_distance()
	enemy.goal = target.global_position
	enemy.moving = distance > float(enemy.data.attack_range) * 0.85
	return BT.SUCCESS
