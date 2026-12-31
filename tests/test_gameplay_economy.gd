extends SceneTree
## Beast core tests (gp-economy): slain beasts condense graded cores by tier, the Beast
## Kings always yield the sovereign core, and the cores are ordinary items the Guild's
## merchants weigh by value (reference/shops.json.txt sell_rate 0.4). There is no shop of
## ours to test: the drop path, the items and their name_map entries are the deliverable.
##   godot --headless --path . --script res://tests/test_gameplay_economy.gd

var failures := 0
var world: Node3D
var inv: Node
var econ: Node
var src: GDScript

const FAKE_BEAST := """extends Node3D
signal died(enemy)
var enemy_id := ""
var spawn_uid := ""
var faction := "beast"
var data := {"tier": 1}
var elite := {}
func kill() -> void:
	died.emit(self)
"""

const CORE_IDS := ["dim_fog_core", "cloudvein_core", "thunderheart_core", "mistfire_core", "sovereign_core"]
const KING_IDS := ["mistsea_ray", "hollow_antler_king", "stormknot_elder"]

func _initialize() -> void:
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("Economy tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	world = main
	inv = root.get_node("Inventory")
	await frames(90)
	econ = world.get_node_or_null("Economy")
	src = GDScript.new()
	src.source_code = FAKE_BEAST
	src.reload()

	# --- wiring ------------------------------------------------------------------------------
	check(econ != null, "world has an Economy node (installed through Gameplay.install)")
	if econ == null:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return

	# --- the five graded cores: items, values, name_map ---------------------------------------
	var db := root.get_node("ItemDB")
	var name_map: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/name_map.json"))
	var nm_items: Variant = name_map.get("items", {}) if name_map is Dictionary else {}
	var last_value := 0.0
	var values_ascend := true
	for id in CORE_IDS:
		var it: Dictionary = db.get_item(id)
		check(not it.is_empty(), "%s exists in data/items.json" % id)
		if it.is_empty():
			continue
		check(str(it.get("category", "")) == "material" and int(it.get("stack", 0)) == 20, "%s is a stackable material" % id)
		var v := float(it.get("value", 0.0))
		check(v > 0.0 and not bool(it.get("readable", false)), "%s has a value (%.0f) and no readable flag, so the Guild weighs it (floor %.0f shards)" % [id, v, floori(v * 0.4)])
		if v <= last_value:
			values_ascend = false
		last_value = v
		var e: Variant = nm_items.get(id)
		check(e is Dictionary and str((e as Dictionary).get("name", "")) != "" and str((e as Dictionary).get("description", "")) != "", "%s has a name_map name and description" % id)
	check(values_ascend, "the cores ascend in value with their tier")
	check(not Loot.placed.has("dim_fog_core#0"), "Loot never lays cores out (they drop from beasts)")

	# --- the grade follows the enemy tier (pure rolls) ------------------------------------------
	var tiers_ok := true
	for tier in range(1, 6):
		var want: String = CORE_IDS[tier - 1]
		var f := _fake("grade#t%d" % tier, "rust_hound", tier, "beast", {})
		var got: String = econ.call("core_for", f)
		if got != want:
			tiers_ok = false
	check(tiers_ok, "a slain beast condenses its tier's core: 1 dim_fog, 2 cloudvein, 3 thunderheart, 4 mistfire, 5 sovereign")
	var factions_ok := true
	for faction in ["raider", "ghoul", "construct"]:
		if econ.call("core_for", _fake("grade#f" + faction, "dust_reaver", 3, faction, {})) != "":
			factions_ok = false
	check(factions_ok, "only beasts condense cores (raiders, ghouls and constructs keep theirs)")
	var kings_ok := true
	for kid in KING_IDS:
		if econ.call("core_for", _fake("grade#king_" + kid, kid, 1, "beast", {})) != "sovereign_core":
			kings_ok = false
	check(kings_ok, "the Beast Kings yield the sovereign core whatever their tier")

	# --- the roll is seeded and not a constant ----------------------------------------------------
	var f1 := _fake("roll#same", "rust_hound", 1, "beast", {})
	var f2 := _fake("roll#same", "rust_hound", 1, "beast", {})
	check(econ.call("rolls_drop", f1) == econ.call("rolls_drop", f2), "the same spawn_uid always rolls the same way")
	var dropped := 0
	var kept := 0
	for i in 60:
		if econ.call("rolls_drop", _fake("roll#%d" % i, "rust_hound", 1, "beast", {})):
			dropped += 1
		else:
			kept += 1
	check(dropped > 0 and kept > 0, "the tier-1 roll is a real chance, not a constant (%d drop, %d kept of 60)" % [dropped, kept])
	var elite_found := 0
	for i in 60:
		var plain: bool = econ.call("rolls_drop", _fake("elite#%d" % i, "sump_crawler", 2, "beast", {}))
		var armed: bool = econ.call("rolls_drop", _fake("elite#%d" % i, "sump_crawler", 2, "beast", {"id": "dire"}))
		if armed and not plain:
			elite_found += 1
	check(elite_found > 0, "an elite condenses more readily (%d of 60 uids flip with the elite bonus)" % elite_found)

	# --- a slain beast leaves its core on the ground ------------------------------------------------
	var tier1_uid := ""
	var tier1_pickup: Node = null
	for attempt in 60:
		var uid := "coretest_t1#%d" % attempt
		var fake := _beast(uid, "rust_hound", 1, "beast", {})
		var before := get_nodes_in_group("pickup").size()
		fake.call("kill")
		await frames(2)
		if get_nodes_in_group("pickup").size() > before:
			tier1_uid = uid
			for p in get_nodes_in_group("pickup"):
				if (p as Pickup).item_id == "dim_fog_core" and not p in get_nodes_in_group("pickup").slice(0, before):
					tier1_pickup = p
			break
		fake.queue_free()
		await frames(1)
	check(tier1_uid != "", "a tier-1 beast condenses a core (uid %s)" % tier1_uid)
	if tier1_pickup != null:
		check((tier1_pickup as Pickup).item_id == "dim_fog_core", "the tier-1 drop is a dim_fog_core pickup in the world")
		var terrain := world.get_node("Terrain") as Terrain3D
		var gy: float = terrain.data.get_height(tier1_pickup.global_position)
		check(absf(tier1_pickup.global_position.y - gy) < 0.1, "the core lies on the ground")
		check(Vector2(tier1_pickup.global_position.x, tier1_pickup.global_position.z).distance_to(Vector2(20, 20)) < 1.5, "the core lies by the corpse")
		# a second died from the same beast drops nothing again
		var before_dup := get_nodes_in_group("pickup").size()
		var dup := _beast(tier1_uid, "rust_hound", 1, "beast", {})
		dup.call("kill")
		dup.call("kill")  # the same uid again: the run's kill is already counted
		await frames(2)
		check(get_nodes_in_group("pickup").size() == before_dup, "a repeated kill of the same beast drops nothing twice")
		dup.queue_free()
	else:
		check(false, "the tier-1 drop is a dim_fog_core pickup in the world")

	# --- the king always yields ------------------------------------------------------------------------
	var king := _beast("coretest_king#0", "mistsea_ray", 4, "beast", {})
	var before_king := get_nodes_in_group("pickup").size()
	king.call("kill")
	await frames(2)
	var king_core: Node = null
	for p in get_nodes_in_group("pickup"):
		if (p as Pickup).item_id == "sovereign_core" and not p in get_nodes_in_group("pickup").slice(0, before_king):
			king_core = p
	check(king_core != null, "a Beast King yields the sovereign core without a roll")

	# --- non-beasts condense nothing -------------------------------------------------------------------
	var raider := _beast("coretest_raider#0", "dust_reaver", 2, "raider", {})
	var before_raider := get_nodes_in_group("pickup").size()
	raider.call("kill")
	await frames(2)
	check(get_nodes_in_group("pickup").size() == before_raider, "a raider condenses no core")
	raider.queue_free()

	# --- a real beast of the world drops as promised ------------------------------------------------------
	var real: Node = null
	for e in get_nodes_in_group("enemy"):
		if str(e.get("faction")) == "beast" and float(e.get("health")) > 0.0 and e.has_method("take_hit"):
			real = e
			break
	check(real != null, "a live beast stands in the world")
	if real != null:
		var want: String = econ.call("core_for", real) if econ.call("rolls_drop", real) else ""
		var real_uid := str(real.get("spawn_uid"))
		var before_real := {}
		for p in get_nodes_in_group("pickup"):
			before_real[p] = true
		var guard := 0
		while float(real.get("health")) > 0.0 and guard < 6:
			real.call("take_hit", 99999.0, real.global_position + Vector3.UP)
			guard += 1
		await frames(3)
		var found_core: Node = null
		for p in get_nodes_in_group("pickup"):
			if before_real.has(p):
				continue
			if (p as Pickup).item_id == want:
				found_core = p
		if want != "":
			check(found_core != null, "the real beast %s left its %s (uid %s)" % [str(real.get("enemy_id")), want, real_uid])
			if found_core != null:
				check(Vector2(found_core.global_position.x, found_core.global_position.z).distance_to(Vector2(real.global_position.x, real.global_position.z)) < 2.0, "the real drop lies by the corpse")
		else:
			check(found_core == null, "the real beast %s kept its core this time (uid %s)" % [str(real.get("enemy_id")), real_uid])

	# --- the backend persists the dropped cores with the run ---------------------------------------------
	var state := Game.state()
	check(state != null, "GameState exists")
	if state and state.has_method("snapshot"):
		var snap: Dictionary = state.snapshot()
		var dropped_ids: Array = []
		for d in snap.get("dropped", []):
			dropped_ids.append(str((d as Dictionary).get("id", "")))
		check("dim_fog_core" in dropped_ids and "sovereign_core" in dropped_ids, "the save's dropped list carries the cores (%s)" % str(dropped_ids.slice(0, 6)))

	# --- the pack takes them like any loot ------------------------------------------------------------------
	inv.clear()
	var taken: int = inv.add("dim_fog_core", 3)
	check(taken == 3 and inv.count_of("dim_fog_core") == 3, "cores go into the pack through the ordinary inventory")

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

## A configured beast that is not in the tree: for the pure roll tests.
func _fake(uid: String, enemy_id: String, tier: int, faction: String, elite: Dictionary) -> Node:
	var node: Node = src.new()
	node.set("enemy_id", enemy_id)
	node.set("spawn_uid", uid)
	node.set("faction", faction)
	node.set("data", {"tier": tier})
	node.set("elite", elite)
	return node

## A configured beast under world/Enemies, where the drop path looks for the world.
func _beast(uid: String, enemy_id: String, tier: int, faction: String, elite: Dictionary) -> Node:
	var node := _fake(uid, enemy_id, tier, faction, elite)
	var host: Node = world.get_node_or_null("Enemies") if world.get_node_or_null("Enemies") != null else world
	host.add_child(node)
	node.global_position = Vector3(20.0, 0.0, 20.0)
	return node