extends BTAction
## Commit to the telegraphed windup state.

func _tick(_delta: float) -> int:
	var enemy := agent as WastelandEnemy
	if enemy == null:
		return BT.FAILURE
	enemy.transition("windup")
	return BT.SUCCESS
