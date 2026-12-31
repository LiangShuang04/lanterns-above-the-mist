extends BTAction
## Circle to one side of the player (pack members alternate sides by slot).

func _tick(_delta: float) -> int:
	var enemy := agent as WastelandEnemy
	if enemy == null:
		return BT.FAILURE
	var target := enemy.target_node()
	if target == null:
		return BT.FAILURE
	var distance := enemy.target_distance()
	var goal := target.global_position
	if enemy.behaviour in ["flanker", "pack"] and distance > float(enemy.data.attack_range) * 1.3:
		var away := enemy.global_position - target.global_position
		away.y = 0
		var flank := (away.normalized() if away.length_squared() > 0.001 else Vector3.FORWARD).rotated(Vector3.UP, (-1 if enemy.pack_slot % 2 == 0 else 1) * 0.95)
		goal += flank * minf(3.5, distance * 0.4)
	enemy.goal = goal
	enemy.moving = distance > float(enemy.data.attack_range) * 0.85
	return BT.SUCCESS
