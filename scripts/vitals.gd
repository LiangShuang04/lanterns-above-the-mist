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
	refill_qi()
	changed.emit()

func apply(item: Dictionary) -> void:
	var st: Dictionary = item.get("stats", {})
	health = clampf(health + float(st.get("heal", 0.0)), 0.0, 100.0)
	water = clampf(water + float(st.get("water", 0.0)), 0.0, 100.0)
	food = clampf(food + float(st.get("food", 0.0)), 0.0, 100.0)
	radiation = clampf(radiation + float(st.get("radiation", 0.0)), 0.0, 100.0)
	changed.emit()

# --- qi (spells team) ---------------------------------------------------------
# Cultivation spirit energy. Owned here so survival/respawn reset it with the rest of
# the vitals; SpellCaster reads and spends it through Game.vitals().

signal qi_changed(qi: float, max_qi: float)

var qi := 100.0
var max_qi := 100.0

const QI_BASE_MAX := 100.0
const QI_REGEN_PER_SEC := 8.0

func _enter_tree() -> void:
	max_qi = _qi_cap()
	qi = max_qi

func _process(delta: float) -> void:
	_tick_qi(delta)

func _qi_cap() -> float:
	var gp := get_node_or_null("/root/Progression")
	var mult := 1.0
	if gp and gp.has_method("mult"):
		mult = float(gp.call("mult", "qi_max"))
	return QI_BASE_MAX * mult

var _qi_player: Node

func _tick_qi(delta: float) -> void:
	var cap := _qi_cap()
	if not is_equal_approx(cap, max_qi):
		max_qi = cap
		qi = minf(qi, max_qi)
	if not dead and qi < max_qi:
		# Sword flight drains the same gauge; do not regenerate against that drain.
		if _qi_player_state() in ["fly", "plunge"]:
			return
		qi = minf(max_qi, qi + QI_REGEN_PER_SEC * delta)
		qi_changed.emit(qi, max_qi)

func _qi_player_state() -> String:
	if _qi_player == null or not is_instance_valid(_qi_player) or not _qi_player.is_inside_tree():
		var loop := Engine.get_main_loop()
		if loop is SceneTree:
			_qi_player = (loop as SceneTree).root.find_child("Player", true, false)
	if _qi_player != null and is_instance_valid(_qi_player):
		return str(_qi_player.get("state"))
	return ""

func spend_qi(n: float) -> bool:
	if n < 0.0 or qi + 0.0001 < n:
		return false
	qi = maxf(0.0, qi - n)
	qi_changed.emit(qi, max_qi)
	return true

func restore_qi(n: float) -> void:
	if n <= 0.0:
		return
	max_qi = _qi_cap()
	qi = clampf(qi + n, 0.0, max_qi)
	qi_changed.emit(qi, max_qi)

func refill_qi() -> void:
	max_qi = _qi_cap()
	qi = max_qi
	qi_changed.emit(qi, max_qi)
