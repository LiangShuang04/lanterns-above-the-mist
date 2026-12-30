extends Node
## The scavenger's condition (autoload "Vitals"), 0-100 each. Consumables change it through
## Game.inventory().used; nothing drains it over time yet (that belongs to the survival loop later).

signal changed
signal hurt(amount: float, from: Vector3)
signal died

var health := 80.0
var water := 60.0
var food := 60.0
var radiation := 0.0

func _ready() -> void:
	Game.inventory().used.connect(apply)

var dead := false

## Damage from anything (enemies, falls, radiation). Equipped armor's "armor" stat soaks
## a share: each point takes 2 %, up to 60 %. Returns the damage actually taken.
func damage(amount: float, from := Vector3.INF) -> float:
	if dead or amount <= 0.0:
		return 0.0
	var armor := float(Game.inventory().equipped_item("armor").get("stats", {}).get("armor", 0.0))
	var taken := amount * (1.0 - minf(0.6, armor * 0.02))
	health = maxf(0.0, health - taken)
	hurt.emit(taken, from)
	changed.emit()
	if health <= 0.0:
		dead = true
		died.emit()
	return taken

func reset() -> void:
	dead = false
	health = 80.0
	water = 60.0
	food = 60.0
	radiation = 0.0
	changed.emit()

func apply(item: Dictionary) -> void:
	var st: Dictionary = item.get("stats", {})
	health = clampf(health + float(st.get("heal", 0.0)), 0.0, 100.0)
	water = clampf(water + float(st.get("water", 0.0)), 0.0, 100.0)
	food = clampf(food + float(st.get("food", 0.0)), 0.0, 100.0)
	radiation = clampf(radiation + float(st.get("radiation", 0.0)), 0.0, 100.0)
	changed.emit()
