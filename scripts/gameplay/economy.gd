class_name Economy
extends Node
## Beast cores (gp-economy): slain beasts condense graded beast cores — the grade follows
## the enemy's tier (1 dim fog, 2 cloudvein, 3 thunderheart, 4 mistfire, 5 sovereign), the
## Beast Kings always yield the sovereign core, and only beasts do it (raiders, ghouls and
## constructs keep theirs). The core lies where the beast fell, through the ordinary Pickup
## path, so the hand takes it like any other loot and the backend saves it with the run.
## The drop roll is deterministic per spawn_uid, like the enemy's own loot, so a reload
## cannot re-roll a kill. Installs through Gameplay.install as the "Economy" node under
## the world; the shop that spends these cores is not part of this team's scope (the old
## shop design is kept in reference/sect_shop.gd.txt and reference/sect_shop.json.txt).

const CORE_BY_TIER := {1: "dim_fog_core", 2: "cloudvein_core", 3: "thunderheart_core", 4: "mistfire_core", 5: "sovereign_core"}
const KING_CORE := "sovereign_core"
## The Beast Kings of the bestiary: their cores are never weighed, only valued.
const KING_IDS := ["mistsea_ray", "hollow_antler_king", "stormknot_elder"]
## Drop chance per enemy tier and the elite bonus (the tuning data/sect_shop.json carried).
const CORE_CHANCES := {1: 0.4, 2: 0.5, 3: 0.65, 4: 0.85, 5: 0.85}
const ELITE_CORE_BONUS := 0.25

var _world: Node3D
var _hooked_enemies: Dictionary = {}
var _counted_ids: Dictionary = {}
var _counted_uids: Dictionary = {}

## The one install hook, called from Gameplay.install: creates the Economy node under the
## world and hooks the beasts' deaths.
static func install(world: Node3D) -> Node:
	if world == null:
		return null
	var existing := world.get_node_or_null("Economy")
	if existing != null:
		return existing
	var node := Economy.new()
	node.name = "Economy"
	world.add_child(node)
	node._setup(world)
	return node

func _setup(world: Node3D) -> void:
	get_tree().node_added.connect(_on_node_added)
	attach_world(world)

# --- the grade and the roll -----------------------------------------------------------------

## The core a beast of this node condenses, "" when it condenses nothing: only beasts,
## the kings yield the sovereign core whatever their tier, everyone else the core of
## their own tier. Works on nodes that are not in the tree (tests roll it directly).
func core_for(node: Node) -> String:
	if node == null:
		return ""
	if str(node.get(&"faction")) != "beast":
		return ""
	var eid := str(node.get(&"enemy_id"))
	if eid == "":
		eid = str(node.name).trim_prefix("Enemy_")
	if eid in KING_IDS:
		return KING_CORE
	var edata: Variant = node.get(&"data")
	if not edata is Dictionary:
		return ""
	var tier := clampi(int((edata as Dictionary).get("tier", 1)), 1, 5)
	return str(CORE_BY_TIER.get(tier, CORE_BY_TIER[5]))

## The drop roll for one beast: the kings always condense; everyone else rolls a chance
## seeded by their spawn_uid, so the same beast always gives the same answer and a reload
## cannot re-roll a kill. The elite affixes help it condense.
func rolls_drop(node: Node) -> bool:
	if node == null:
		return false
	if str(node.get(&"enemy_id")) in KING_IDS:
		return true
	var uid := str(node.get(&"spawn_uid"))
	var r := RandomNumberGenerator.new()
	r.seed = hash(uid + ":core") if uid != "" else node.get_instance_id()
	var tier := 1
	var edata: Variant = node.get(&"data")
	if edata is Dictionary:
		tier = clampi(int((edata as Dictionary).get("tier", 1)), 1, 5)
	var chance := float(CORE_CHANCES.get(tier, 0.4))
	var elite: Variant = node.get(&"elite")
	if elite is Dictionary and not (elite as Dictionary).is_empty():
		chance += ELITE_CORE_BONUS
	return r.randf() < clampf(chance, 0.0, 1.0)

# --- world hooks: the beasts' cores ----------------------------------------------------------

func attach_world(world: Node3D) -> void:
	if world == null or not is_instance_valid(world):
		return
	if is_instance_valid(_world) and _world == world:
		return
	_world = world
	_counted_ids.clear()
	_counted_uids.clear()
	world.tree_exiting.connect(_on_world_exiting.bind(world), CONNECT_ONE_SHOT)
	for e in get_tree().get_nodes_in_group("enemy"):
		_hook_enemy(e)

func _on_world_exiting(world: Node3D) -> void:
	if is_instance_valid(_world) and _world == world:
		_world = null
		_hooked_enemies.clear()

func _on_node_added(node: Node) -> void:
	if node.has_signal(&"died") and (node.is_in_group("enemy") or node.get(&"spawn_uid") != null):
		_hook_enemy(node)

func _hook_enemy(enemy: Node) -> void:
	if not is_instance_valid(enemy):
		return
	if not enemy.has_signal(&"died"):
		return
	if not (enemy.is_in_group("enemy") or enemy.get(&"spawn_uid") != null):
		return
	var id := enemy.get_instance_id()
	if _hooked_enemies.has(id):
		return
	_hooked_enemies[id] = true
	var argc := 0
	for s in enemy.get_signal_list():
		if s.name == "died":
			argc = s.args.size()
	var cb := Callable(self, "_on_enemy_died").bind(enemy)
	if argc > 0:
		enemy.connect(&"died", cb.unbind(argc))
	else:
		enemy.connect(&"died", cb)

func _on_enemy_died(enemy: Variant) -> void:
	if not is_instance_valid(enemy) or not enemy is Node:
		return
	var node := enemy as Node
	var id := node.get_instance_id()
	if _counted_ids.has(id):
		return
	_counted_ids[id] = true
	var uid_val: Variant = node.get(&"spawn_uid")
	var uid := str(uid_val) if uid_val != null else ""
	if uid != "":
		if _counted_uids.has(uid):
			return
		_counted_uids[uid] = true
	var core_id := core_for(node)
	if core_id == "":
		return
	if not rolls_drop(node):
		return
	_drop_core(core_id, node)

## Lays the core where the beast fell, on the ground, through the ordinary Pickup path so
## the hand can take it like any other loot.
func _drop_core(core_id: String, node: Node) -> void:
	var parent: Node = _world
	if node.get_parent() and node.get_parent().get_parent():
		parent = node.get_parent().get_parent()
	if parent == null or not is_instance_valid(parent):
		return
	var at := Vector3.ZERO
	if node is Node3D:
		at = (node as Node3D).global_position
	var pickup := Pickup.create(core_id, 1)
	parent.add_child(pickup)
	var r := RandomNumberGenerator.new()
	r.seed = hash(str(node.get(&"spawn_uid")) + ":core_pos")
	var offset := Vector3(r.randf_range(-0.4, 0.4), 0.0, r.randf_range(-0.4, 0.4))
	pickup.global_position = at + offset
	var terrain := parent.get_node_or_null("Terrain") as Terrain3D
	if terrain and terrain.data:
		var h: float = terrain.data.get_height(pickup.global_position)
		if is_finite(h):
			pickup.global_position.y = h
		else:
			pickup.global_position.y = at.y
	else:
		pickup.global_position.y = at.y