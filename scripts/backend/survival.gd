class_name Survival
extends RefCounted
## The survival loop: water and food drain, an empty one hurts, radiation above a threshold
## hurts (more the higher it is) and slowly fades, and a fed, watered, clean body heals slowly.
## Every number comes from data/survival.json. `step` is pure arithmetic on the Vitals node,
## so a test can run ten minutes in a loop.

const PATH := "res://data/survival.json"
## Used when survival.json is missing or broken, so the game still runs.
const DEFAULTS := {
	"version": 1,
	"water": {"drain_per_min": 4.0, "empty_damage_per_sec": 1.0},
	"food": {"drain_per_min": 3.5, "empty_damage_per_sec": 0.6},
	"radiation": {"hurt_above": 60.0, "damage_per_sec": 1.5, "decay_per_min": 1.0},
	"health": {"regen_per_sec": 0.1, "regen_needs_water_above": 30.0, "regen_needs_food_above": 30.0, "regen_max_radiation": 50.0},
	"respawn": {"health": 60.0, "water": 50.0, "food": 50.0, "radiation": 10.0},
}
## Hurt is announced in batches, not every frame: one `hurt` per this many seconds at most.
const HURT_EVERY := 3.0
const CHANGED_EVERY := 0.25

var cfg: Dictionary = DEFAULTS.duplicate(true)
var _hurt_acc := 0.0
var _hurt_t := 0.0
var _changed_t := 0.0

func _init() -> void:
	var text := FileAccess.get_file_as_string(PATH)
	var data: Variant = JSON.parse_string(text) if text != "" else null
	var errs := DataValidator.new()
	errs.check_survival(data)
	if data is Dictionary and errs.errors.is_empty():
		cfg = data
	else:
		push_warning("Survival: data/survival.json missing or invalid, using defaults: %s" % str(errs.errors))

func value(group: String, key: String) -> float:
	return float(cfg[group][key])

## Advances the body by `dt` seconds. Returns the health lost.
func step(v: Node, dt: float) -> float:
	if v.dead or dt <= 0.0:
		return 0.0
	v.water = maxf(0.0, v.water - value("water", "drain_per_min") * dt / 60.0)
	v.food = maxf(0.0, v.food - value("food", "drain_per_min") * dt / 60.0)
	var dmg := 0.0
	if v.water <= 0.0:
		dmg += value("water", "empty_damage_per_sec") * dt
	if v.food <= 0.0:
		dmg += value("food", "empty_damage_per_sec") * dt
	var above := value("radiation", "hurt_above")
	if v.radiation > above:
		dmg += value("radiation", "damage_per_sec") * (v.radiation - above) / maxf(1.0, 100.0 - above) * dt
	v.radiation = maxf(0.0, v.radiation - value("radiation", "decay_per_min") * dt / 60.0)
	if dmg <= 0.0 and v.water > value("health", "regen_needs_water_above") and v.food > value("health", "regen_needs_food_above") and v.radiation <= value("health", "regen_max_radiation"):
		v.health = minf(100.0, v.health + value("health", "regen_per_sec") * dt)
	_changed_t += dt
	if dmg > 0.0:
		v.health = maxf(0.0, v.health - dmg)
		_hurt_acc += dmg
	_hurt_t += dt
	if v.health <= 0.0:
		v.dead = true
		v.changed.emit()
		v.hurt.emit(_hurt_acc, Vector3.INF)
		v.died.emit()
		_hurt_acc = 0.0
		return dmg
	if _hurt_acc > 0.0 and _hurt_t >= HURT_EVERY:
		v.hurt.emit(_hurt_acc, Vector3.INF)
		_hurt_acc = 0.0
		_hurt_t = 0.0
	if _changed_t >= CHANGED_EVERY:
		_changed_t = 0.0
		v.changed.emit()
	return dmg

## Puts the body back to the respawn values.
func respawn(v: Node) -> void:
	v.reset()
	v.health = value("respawn", "health")
	v.water = value("respawn", "water")
	v.food = value("respawn", "food")
	v.radiation = value("respawn", "radiation")
	_hurt_acc = 0.0
	v.changed.emit()
