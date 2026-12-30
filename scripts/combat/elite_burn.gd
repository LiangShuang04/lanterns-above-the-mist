extends Node
## Three one-second ticks; repeated hits refresh rather than stack burn instances.
var damage := 0.0
var ticks_left := 0
var clock := 0.0
var source := Vector3.ZERO

func ignite(amount: float, from: Vector3) -> void:
	damage = maxf(damage, amount)
	ticks_left = 3
	source = from

func _physics_process(delta: float) -> void:
	if Game.vitals().dead:
		queue_free()
		return
	clock += delta
	if clock >= 1:
		clock -= 1
		ticks_left -= 1
		CombatDamage.hurt_player(get_parent() as Node3D, damage, source, 0)
		if ticks_left <= 0:
			queue_free()
