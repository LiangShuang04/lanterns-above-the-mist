class_name TestDeathFx
extends RefCounted
## Test support for WastelandEnemy.on_death_fx (data.death_fx class lookup).

static var calls: Array = []

static func death(enemy) -> void:
	calls.append(enemy)
