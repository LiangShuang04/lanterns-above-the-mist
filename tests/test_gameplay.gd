extends SceneTree
## Progression core tests: Signal / Lattice Tier / Traces, save sidecar, kills, triggers.
##   godot --headless --path . --script res://tests/test_gameplay.gd

var failures := 0
var gs: Node
const TEST_SAVES := "user://test_gameplay_saves"

const FAKE_TARGET := """extends Node3D
var health := 100.0
var max_health := 100.0
var taken := 0.0
func _ready():
	add_to_group("enemy")
func take_hit(damage: float, _from: Vector3, _impulse: Vector3 = Vector3.ZERO) -> void:
	health -= damage
	taken += damage
"""

const FAKE_RING := """extends Node3D
signal died(enemy)
var spawn_uid := ""
var health := 10.0
var max_health := 10.0
var data := {"tier": 1}
var hits := 0
var died_count := 0
func _ready():
	add_to_group("enemy")
func take_hit(damage: float, _from: Vector3, _impulse: Vector3 = Vector3.ZERO) -> void:
	if health <= 0.0:
		return
	hits += 1
	health -= damage
	if health <= 0.0:
		died_count += 1
		died.emit(self)
"""

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Gameplay tests timed out")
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

func _wipe(dir: String) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(dir)

func _script(src: String) -> GDScript:
	var s := GDScript.new()
	s.source_code = src
	s.reload()
	return s

func _clear(events: Dictionary) -> void:
	events.xp.clear()
	events.tier.clear()
	events.fired.clear()
	events.traces = 0

func _count(events: Dictionary, what: String, field: String, value: Variant = null) -> int:
	var n := 0
	for e in events[what]:
		if field == "id" and e is Array and e.size() > 1 and e[1] == value:
			n += 1
	return n

func _fired(events: Dictionary, id: String) -> int:
	var n := 0
	for e in events.fired:
		if e is Array and e.size() > 0 and e[0] == id:
			n += 1
	return n

func _run() -> void:
	var prog := root.get_node("Progression")
	gs = root.get_node("GameState")
	var vitals := root.get_node("Vitals")
	var inv := root.get_node("Inventory")
	var events := {"xp": [], "tier": [], "fired": [], "traces": 0}
	prog.xp_gained.connect(func(amount, source, at): events.xp.append([amount, source, at]))
	prog.tier_up.connect(func(t, p): events.tier.append([t, p]))
	prog.trace_fired.connect(func(id, at): events.fired.append([id, at]))
	prog.traces_changed.connect(func(): events.traces += 1)
	check(Gameplay.progression() == prog, "Gameplay.progression() finds the autoload")

	# --- pure progression -----------------------------------------------------------
	prog.reset()
	check(prog.xp_for_tier(1) == 0 and prog.xp_for_tier(2) == 100 and prog.xp_for_tier(3) == 230 and prog.xp_for_tier(4) == 399,
		"xp_for_tier: 1=%d 2=%d 3=%d 4=%d" % [prog.xp_for_tier(1), prog.xp_for_tier(2), prog.xp_for_tier(3), prog.xp_for_tier(4)])
	var all_traces: Array = prog.all_traces()
	var circuits := {}
	for t in all_traces:
		circuits[t.get("circuit", "")] = true
	check(all_traces.size() == 12 and circuits.has("arc") and circuits.has("scrounge") and circuits.has("marrow"), "all_traces: 12 traces in 3 circuits")
	var lw: Dictionary = prog.trace("live_wire")
	check(lw.get("circuit", "") == "arc" and lw.get("name", "") == "Live Wire", "trace(live_wire) carries its circuit")

	# tier up heals: health 50 -> 80
	prog.reset()
	_clear(events)
	vitals.dead = false
	vitals.health = 50.0
	var added: int = prog.add_xp(100, "test", Vector3.INF)
	check(added == 100 and prog.tier == 2 and prog.points == 1, "add_xp(100) reaches tier 2 with 1 point (tier %d, points %d)" % [prog.tier, prog.points])
	check(is_equal_approx(vitals.health, 80.0), "tier_up heals 30 (health %.1f)" % vitals.health)
	check(events.tier.size() == 1 and events.tier[0][0] == 2 and events.tier[0][1] == 1, "tier_up emitted once with (2, 1): %s" % str(events.tier))

	# crossing two tiers at once gives 2 points and 2 signals
	prog.reset()
	_clear(events)
	vitals.health = 10.0
	prog.add_xp(230, "test", Vector3.INF)
	check(prog.tier == 3 and prog.points == 2 and events.tier.size() == 2 and events.tier[0][0] == 2 and events.tier[1][0] == 3,
		"add_xp crossing two tiers: tier %d, points %d, tier_up %s" % [prog.tier, prog.points, str(events.tier)])
	check(is_equal_approx(vitals.health, 70.0), "two tier-ups heal twice (health %.1f)" % vitals.health)

	# xp_gain mult
	prog.reset()
	prog.ranks["tuned_ear"] = 2
	var gain: float = prog.mult("xp_gain")
	var got: int = prog.add_xp(100, "test", Vector3.INF)
	check(is_equal_approx(gain, 1.3) and got == 130 and prog.xp == 130, "xp_gain mult x2 = %.2f, add_xp(100) -> %d" % [gain, got])
	check(is_equal_approx(Gameplay.mult("xp_gain"), 1.3), "Gameplay.mult delegates to Progression")

	# can_buy reasons
	prog.reset()
	prog.tier = 1
	prog.points = 0
	check(prog.can_buy("live_wire") == "no_points", "can_buy(live_wire) with no points -> no_points")
	prog.points = 1
	check(prog.can_buy("hammer_coil") == "locked_tier", "can_buy(hammer_coil) at tier 1 -> locked_tier")
	prog.tier = 3
	check(prog.can_buy("hammer_coil") == "needs:live_wire", "can_buy(hammer_coil) without Live Wire -> needs:live_wire")
	prog.ranks["live_wire"] = 1
	check(prog.can_buy("hammer_coil") == "", "can_buy(hammer_coil) with Live Wire and a point -> allowed")
	prog.ranks["hammer_coil"] = 2
	check(prog.can_buy("hammer_coil") == "max_rank", "can_buy(hammer_coil) at max rank -> max_rank")

	# buy + reroute refunds all
	prog.reset()
	prog.add_xp(399, "test", Vector3.INF)
	_clear(events)
	var bought: bool = prog.buy("live_wire") and prog.buy("live_wire") and prog.buy("hammer_coil")
	check(bought and prog.rank("live_wire") == 2 and prog.rank("hammer_coil") == 1 and prog.points == 0 and events.traces == 3,
		"buy x3: live_wire %d, hammer_coil %d, points %d, traces_changed %d" % [prog.rank("live_wire"), prog.rank("hammer_coil"), prog.points, events.traces])
	var refunded: int = prog.reroute()
	check(refunded == 3 and prog.points == 3 and prog.ranks.is_empty(), "reroute refunds %d points, ranks cleared" % refunded)

	# mults
	prog.reset()
	prog.ranks["live_wire"] = 2
	check(is_equal_approx(prog.mult("melee_damage"), 1.16), "mult(melee_damage) with live_wire x2 = %.2f" % prog.mult("melee_damage"))
	check(is_equal_approx(prog.mult("unknown"), 1.0), "mult(unknown) = %.2f" % prog.mult("unknown"))
	prog.ranks["hammer_coil"] = 1
	check(is_equal_approx(prog.mult("heavy_damage"), 1.31), "mult(heavy_damage) live_wire x2 + hammer_coil x1 = %.2f" % prog.mult("heavy_damage"))
	prog.ranks.clear()
	prog.ranks["scab_weave"] = 3
	check(is_equal_approx(prog.mult("damage_taken"), 0.82), "mult(damage_taken) scab_weave x3 = %.2f" % prog.mult("damage_taken"))

	# tier_progress and cap
	prog.reset()
	prog.add_xp(50, "test", Vector3.INF)
	check(is_equal_approx(prog.tier_progress(), 0.5), "tier_progress at 50/100 = %.2f" % prog.tier_progress())
	prog.reset()
	prog.add_xp(1000000, "test", Vector3.INF)
	check(prog.tier == 15 and is_equal_approx(prog.tier_progress(), 1.0) and prog.xp == 1000000, "capped at max_tier 15, progress 1.0, xp keeps counting (%d)" % prog.tier)

	# to_save / from_save round trip
	prog.reset()
	prog.tier = 4
	prog.xp = 500
	prog.ranks = {"live_wire": 2, "scab_weave": 1}
	prog.points = 0
	prog.found.clear()
	prog.found.append("Ruin03")
	var saved: Dictionary = prog.to_save()
	check(saved.get("version") == 1 and saved.get("xp") == 500 and saved.get("tier") == 4 and saved.get("points") == 0 and saved.get("found") == ["Ruin03"],
		"to_save shape: %s" % str(saved))
	prog.reset()
	_clear(events)
	prog.from_save(saved)
	check(prog.xp == 500 and prog.tier == 4 and prog.points == 0 and prog.rank("live_wire") == 2 and prog.rank("scab_weave") == 1 and prog.found == ["Ruin03"] and events.traces == 1,
		"from_save round trip restores xp/tier/points/ranks/found, emits traces_changed")
	prog.from_save({"version": 1, "xp": -50, "tier": 2, "points": -5, "ranks": {"live_wire": 99, "bogus": 4, "scab_weave": -2}, "found": ["Ruin01", 7, "Ruin01"]})
	check(prog.xp == 0 and prog.tier == 2 and prog.points == 0 and prog.rank("live_wire") == 3 and prog.rank("bogus") == 0 and prog.rank("scab_weave") == 0 and prog.found == ["Ruin01"],
		"corrupted save repaired: xp %d tier %d points %d ranks %s found %s" % [prog.xp, prog.tier, prog.points, str(prog.ranks), str(prog.found)])
	prog.reset()
	check(prog.xp == 0 and prog.tier == 1 and prog.points == 0 and prog.ranks.is_empty(), "reset -> tier 1, xp 0, no ranks, 0 points")

	# --- sidecar save / load --------------------------------------------------------
	_wipe(TEST_SAVES)
	gs.save_dir = TEST_SAVES
	vitals.dead = false
	prog.reset()
	prog.add_xp(130, "test", Vector3.INF)
	prog.buy("live_wire")
	prog.found.clear()
	prog.found.append("Ruin05")
	_clear(events)
	var ok_save: bool = gs.save_game("t1")
	var sidecar: String = gs.save_path("t1").get_basename() + ".progress.json"
	check(ok_save and FileAccess.file_exists(sidecar) and events.traces >= 0, "sidecar written at %s on saved" % sidecar)
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(sidecar))
	check(parsed is Dictionary and int(parsed.get("xp", -1)) == 130 and int(parsed.get("tier", -1)) == 2 and int(parsed.get("ranks", {}).get("live_wire", 0)) == 1 and parsed.get("found", []) == ["Ruin05"],
		"sidecar holds xp 130, tier 2, live_wire 1, found [Ruin05]")
	prog.reset()
	gs.loaded.emit("t1")
	check(prog.xp == 130 and prog.tier == 2 and prog.points == 0 and prog.rank("live_wire") == 1 and prog.found == ["Ruin05"],
		"loaded signal reads the sidecar: xp %d tier %d ranks %s found %s" % [prog.xp, prog.tier, str(prog.ranks), str(prog.found)])
	# missing sidecar -> reset
	var sid: String = gs.save_path("t1").get_basename() + ".progress.json"
	if FileAccess.file_exists(sid):
		DirAccess.remove_absolute(sid)
	prog.reset()
	prog.add_xp(50, "test", Vector3.INF)
	gs.loaded.emit("t1")
	check(prog.xp == 0 and prog.tier == 1 and prog.ranks.is_empty(), "loaded with no sidecar resets progression")
	gs.save_dir = "user://saves"
	_wipe(TEST_SAVES)

	# --- world: main.tscn -----------------------------------------------------------
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	var player := main.get_node("Player") as CharacterBody3D
	var used := {}
	prog.reset()

	# real enemy kill gives the right Signal exactly once
	_clear(events)
	var enemy := _alive_enemy(null, used)
	var expected := _kill_xp(prog, enemy)
	var enemy_pos: Vector3 = enemy.global_position
	var guard := 0
	while float(enemy.get("health")) > 0.0 and guard < 5:
		enemy.take_hit(99999.0, player.global_position)
		guard += 1
	check(float(enemy.get("health")) <= 0.0 and events.xp.size() == 1 and events.xp[0][0] == expected and events.xp[0][1] == "kill",
		"real kill: xp_gained %s (expected %d, source kill)" % [str(events.xp), expected])
	check(prog.xp == expected and events.xp[0][2].distance_to(enemy_pos) < 0.2, "real kill: xp %d, at position near corpse" % prog.xp)
	enemy.emit_signal("died", enemy)
	check(events.xp.size() == 1 and prog.xp == expected, "real kill: a duplicate died does not give Signal twice")

	# Gutter Feed heals on kill
	prog.reset()
	prog.ranks["gutter_feed"] = 1
	vitals.dead = false
	vitals.health = 50.0
	_clear(events)
	var e_heal := _alive_enemy(null, used)
	var heal_guard := 0
	while float(e_heal.get("health")) > 0.0 and heal_guard < 5:
		e_heal.take_hit(99999.0, player.global_position)
		heal_guard += 1
	check(is_equal_approx(vitals.health, 54.0) and _fired(events, "gutter_feed") == 1,
		"Gutter Feed rank 1: health 50 -> %.1f, trace_fired %d" % [vitals.health, _fired(events, "gutter_feed")])

	# Magpie Eye rank 3 with a seeded rng drops an item next to the corpse
	prog.reset()
	prog.ranks["magpie_eye"] = 3
	var seed_ok := 1
	var probe := RandomNumberGenerator.new()
	while true:
		probe.seed = seed_ok
		if probe.randf() < 0.3:
			break
		seed_ok += 1
	prog.rng.seed = seed_ok
	_clear(events)
	var e_drop := _alive_enemy(null, used)
	e_drop.data["loot"] = []
	var drop_pos: Vector3 = e_drop.global_position
	var before_pickups: Array = get_nodes_in_group("pickup")
	var drop_guard := 0
	while float(e_drop.get("health")) > 0.0 and drop_guard < 5:
		e_drop.take_hit(99999.0, player.global_position)
		drop_guard += 1
	var new_pickups: Array = []
	for p in get_nodes_in_group("pickup"):
		if not p in before_pickups and not p.is_queued_for_deletion():
			new_pickups.append(p)
	var near_ok: bool = new_pickups.size() == 1 and new_pickups[0].global_position.distance_to(drop_pos) <= 1.2
	var item_ok := false
	if new_pickups.size() == 1:
		var item: Dictionary = new_pickups[0].item
		item_ok = str(item.get("category", "")) in ["material", "consumable", "junk", "weapon", "armor"] and str(item.get("rarity", "")) in ["common", "uncommon", "rare"]
	check(near_ok and item_ok and _fired(events, "magpie_eye") == 1,
		"Magpie Eye rank 3 (seed %d): %d extra pickup near corpse, valid item=%s, trace_fired %d" % [seed_ok, new_pickups.size(), str(item_ok), _fired(events, "magpie_eye")])
	for p in new_pickups:
		p.queue_free()
	await frames(1)

	# Last Light saves from a lethal hit once, then the next lethal hit kills
	prog.reset()
	prog.ranks["last_light"] = 1
	vitals.dead = false
	vitals.health = 100.0
	_clear(events)
	vitals.damage(999.0)
	check(not vitals.dead and is_equal_approx(vitals.health, 25.0) and _fired(events, "last_light") == 1,
		"Last Light: lethal hit leaves health %.1f, dead=%s, fired %d" % [vitals.health, str(vitals.dead), _fired(events, "last_light")])
	vitals.damage(999.0)
	check(vitals.dead and _fired(events, "last_light") == 1, "Last Light: second lethal hit within cooldown kills (dead=%s)" % str(vitals.dead))
	var vsrc := FileAccess.get_file_as_string("res://scripts/vitals.gd")
	var hurt_at := vsrc.find("hurt.emit")
	var dead_at := vsrc.find("if health <= 0.0")
	check(hurt_at >= 0 and dead_at >= 0 and hurt_at < dead_at, "Vitals still emits hurt BEFORE checking health <= 0 (ordering Last Light relies on)")
	vitals.dead = false
	vitals.reset()

	# Scab Weave refunds damage taken
	prog.reset()
	prog.ranks["scab_weave"] = 1
	vitals.dead = false
	vitals.health = 100.0
	var taken: float = vitals.damage(10.0)
	check(is_equal_approx(vitals.health, 100.0 - taken * 0.94), "Scab Weave rank 1: took %.2f, health %.2f (expected %.2f)" % [taken, vitals.health, 100.0 - taken * 0.94])
	vitals.reset()

	# Clotting triggers below 30 and regenerates
	prog.reset()
	prog.ranks["clotting"] = 1
	vitals.dead = false
	vitals.health = 25.0
	_clear(events)
	vitals.damage(1.0)
	var low_health: float = vitals.health
	await frames(30)
	check(_fired(events, "clotting") == 1 and vitals.health > low_health, "Clotting: fires under 30 (%d) and regens (%.1f -> %.1f)" % [_fired(events, "clotting"), low_health, vitals.health])
	vitals.reset()

	# Overvolt fires on the 5th landed blow and damages a second enemy
	prog.reset()
	prog.ranks["overvolt"] = 1
	player.global_position = Vector3(0.0, 0.1, 0.0)
	player.velocity = Vector3.ZERO
	var target_script := _script(FAKE_TARGET)
	var f1: Node3D = target_script.new()
	var f2: Node3D = target_script.new()
	main.add_child(f1)
	main.add_child(f2)
	f1.global_position = player.global_position + Vector3(1.5, 0.0, 0.0)
	f2.global_position = player.global_position + Vector3(3.0, 0.0, 0.0)
	var combat: Node = player.get_node_or_null("PlayerCombat")
	if combat == null:
		combat = player.find_child("PlayerCombat", true, false)
	check(combat != null, "PlayerCombat exists under the player")
	_clear(events)
	if combat:
		for i in range(4):
			combat.attack_hit.emit("light", 1)
		var before_fifth: float = f2.taken
		combat.attack_hit.emit("light", 1)
		check(is_equal_approx(before_fifth, 0.0) and is_equal_approx(f1.taken, 12.0) and is_equal_approx(f2.taken, 12.0) and _fired(events, "overvolt") == 1,
			"Overvolt: 4 blows dealt %.1f, 5th arcs for %.1f / %.1f, trace_fired %d" % [before_fifth, f1.taken, f2.taken, _fired(events, "overvolt")])
	f1.queue_free()
	f2.queue_free()
	await frames(2)

	# Discharge ring: killing one of two enemies 1 m apart is finite (no recursion)
	prog.reset()
	prog.ranks["discharge"] = 1
	player.global_position = Vector3(0.0, 0.1, 0.0)
	var ring_script := _script(FAKE_RING)
	var r1 = ring_script.new()
	r1.spawn_uid = "fake_ring#1"
	r1.health = 10.0
	r1.max_health = 10.0
	r1.data = {"tier": 1}
	main.add_child(r1)
	r1.global_position = player.global_position + Vector3(1.5, 0.0, 0.0)
	var r2 = ring_script.new()
	r2.spawn_uid = "fake_ring#2"
	r2.health = 10.0
	r2.max_health = 10.0
	r2.data = {"tier": 1}
	main.add_child(r2)
	r2.global_position = r1.global_position + Vector3(1.0, 0.0, 0.0)
	_clear(events)
	r1.take_hit(999.0, player.global_position)
	check(r1.hits == 1 and r2.hits == 1 and r1.died_count == 1 and r2.died_count == 1 and r2.health <= 0.0 and _fired(events, "discharge") == 1,
		"Discharge ring: two enemies 1 m apart both die, one ring fired (%d), hits %d/%d" % [_fired(events, "discharge"), r1.hits, r2.hits])
	r1.queue_free()
	r2.queue_free()
	await frames(25)

	# shock visuals live 0.25 s then go away
	var before_meshes: int = main.find_children("*", "MeshInstance3D", true, false).size()
	ArcDischarge.ring(main, Vector3(0.0, 0.0, 30.0), 0.5, 0.0)
	var peak_meshes: int = main.find_children("*", "MeshInstance3D", true, false).size()
	check(peak_meshes == before_meshes + 1, "ArcDischarge ring adds a visible mesh (%d -> %d)" % [before_meshes, peak_meshes])
	await frames(25)
	var after_meshes: int = main.find_children("*", "MeshInstance3D", true, false).size()
	check(after_meshes == before_meshes, "ArcDischarge visual is gone after 0.25 s (%d -> %d)" % [peak_meshes, after_meshes])

	# site discovery
	prog.reset()
	var ruin := main.get_node("Ruins/Ruin00") as Node3D
	var ruin_pos: Vector3 = ruin.global_position
	player.global_position = ruin_pos + Vector3(0.0, 0.2, 0.0)
	player.velocity = Vector3.ZERO
	_clear(events)
	await frames(45)
	var discover_count := 0
	for e in events.xp:
		if e[1] == "discover" and e[2].distance_to(ruin_pos) < 0.2:
			discover_count += 1
	check(prog.found.has("Ruin00") and discover_count == 1 and prog.xp >= 40 and events.xp.any(func(e): return e[1] == "discover" and e[0] == 40),
		"site discover: found %s, discover xp signals %d, xp %d" % [str(prog.found), discover_count, prog.xp])
	await frames(35)
	var discover_after := 0
	for e in events.xp:
		if e[1] == "discover" and e[2].distance_to(ruin_pos) < 0.2:
			discover_after += 1
	check(discover_after == 1, "site discover pays once per ruin (signals %d after more frames)" % discover_after)
	player.global_position = Vector3(0.0, 0.1, 0.0)
	player.velocity = Vector3.ZERO

	# rare pickup via Interactor.picked
	prog.reset()
	var hands := player.get_node_or_null("Interactor")
	var rare_id := ""
	var common_id := ""
	for it in Game.items().all_items():
		if str(it.get("rarity", "")) == "rare" and rare_id == "":
			rare_id = str(it.get("id", ""))
		if str(it.get("rarity", "")) == "common" and common_id == "":
			common_id = str(it.get("id", ""))
	check(hands != null and rare_id != "" and common_id != "", "Interactor + rare item in the table (%s)" % rare_id)
	_clear(events)
	if hands:
		hands.picked.emit(common_id, 1)
		var before_rare: int = prog.xp
		hands.picked.emit(rare_id, 1)
		check(events.xp.size() == 1 and events.xp[0][0] == 15 and events.xp[0][1] == "loot" and prog.xp == before_rare + 15,
			"rare pickup gives 15 Signal from 'loot' (%s)" % str(events.xp))

	# quest done hook
	prog.reset()
	_clear(events)
	gs.quest_done.emit("q_test")
	check(events.xp.size() == 1 and events.xp[0][0] == 150 and events.xp[0][1] == "quest", "quest_done gives 150 Signal from 'quest'")

	prog.reset()
	main.queue_free()
	await frames(3)
	# after the world is freed, Progression still answers without errors
	check(prog.get("_world") == null and is_equal_approx(prog.mult("melee_damage"), 1.0), "world freed cleanly, Progression detaches")
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _alive_enemy(_unused: Variant, used: Dictionary) -> Node:
	var fallback: Node = null
	for e in get_nodes_in_group("enemy"):
		if not is_instance_valid(e):
			continue
		var hp: Variant = e.get("health")
		if hp == null or float(hp) <= 0.0 or used.has(e.get_instance_id()):
			continue
		var d: Variant = e.get("data")
		if d is Dictionary and int(d.get("tier", 1)) == 1:
			used[e.get_instance_id()] = true
			return e
		if fallback == null:
			fallback = e
	if fallback:
		used[fallback.get_instance_id()] = true
	return fallback

func _kill_xp(prog: Node, enemy: Node) -> int:
	var xp_cfg: Dictionary = prog.data.get("xp", {})
	var kill_tiers: Dictionary = xp_cfg.get("kill_tier", {})
	var etier := 1
	var edata: Variant = enemy.get("data")
	if edata is Dictionary:
		etier = int(edata.get("tier", 1))
	if not kill_tiers.has(str(etier)):
		etier = 1
	var amount := int(kill_tiers.get(str(etier), 20))
	var elite: Variant = enemy.get("elite")
	if elite is Dictionary and not elite.is_empty():
		amount = roundi(float(amount) * float(xp_cfg.get("elite_mult", 2.5)))
	return amount
