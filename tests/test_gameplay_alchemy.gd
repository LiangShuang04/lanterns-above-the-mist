extends SceneTree
## Spirit herbs and pill refining tests (gp-alchemy).
##   godot --headless --path . --script res://tests/test_gameplay_alchemy.gd

var failures := 0
var world: Node3D
var inv: Node
var prog: Node

const FAKE_ENEMY := """extends Node3D
var health := 100.0
var max_health := 100.0
var taken := 0.0
func _ready():
	add_to_group("enemy")
func take_hit(damage: float, _from: Vector3, _impulse: Vector3 = Vector3.ZERO) -> void:
	health -= damage
	taken += damage
"""

func _initialize() -> void:
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("Alchemy tests timed out")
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
	prog = root.get_node_or_null("Progression")
	await frames(90)

	# --- world wiring ----------------------------------------------------------------
	var herbs_root := world.get_node_or_null("Herbs") as Node3D
	check(herbs_root != null, "world has a Herbs root (installed through Gameplay.install)")
	var herbs := get_nodes_in_group("herb")
	check(herbs.size() >= 42, "herb nodes scattered: %d (p1=%d p2=%d p3=%d)" % [herbs.size(), by_pot_count(herbs, 1), by_pot_count(herbs, 2), by_pot_count(herbs, 3)])
	var kilns := get_nodes_in_group("furnace")
	check(kilns.size() == 1, "exactly one kiln")
	var kiln := kilns[0] as Node3D
	check(Vector2(kiln.global_position.x, kiln.global_position.z).length() < 12.0,
		"the kiln stands near the start (%.1f m)" % Vector2(kiln.global_position.x, kiln.global_position.z).length())

	# herb layout by potency: commons near the start, potent ones far and near ruins
	var by_potency := {1: [], 2: [], 3: []}
	var glow_ok := true
	var live := 0
	for h in herbs:
		var pot: int = h.get_meta("potency", 0)
		check_cont(by_potency.has(pot) and pot in [1, 2, 3], "herb potency meta 1..3 (%s)" % str(pot))
		by_potency[pot].append(Vector2(h.global_position.x, h.global_position.z))
		var p: Pickup = h.get("pickup")
		if p and p.is_in_group("pickup"):
			live += 1
			if p._meshes.is_empty() or not (p._meshes[0].material_override as StandardMaterial3D).emission_enabled:
				glow_ok = false
	check(live == herbs.size(), "every herb node has a live pickup in reach of the hand (%d/%d)" % [live, herbs.size()])
	check(glow_ok, "herb pickups glow (emission on)")
	var r1min := 999.0
	var r1max := 0.0
	for p in by_potency[1]:
		r1min = minf(r1min, p.length())
		r1max = maxf(r1max, p.length())
	check(r1min >= 11.0 and r1max <= 56.0 and r1min < 20.0,
		"potency-1 herbs: near-ish the start, r %.1f..%.1f" % [r1min, r1max])
	for pot in [2, 3]:
		var rmin := 999.0
		for p in by_potency[pot]:
			rmin = minf(rmin, p.length())
		check(rmin >= 21.0, "potency-%d herbs stay away from the start (nearest %.1f m)" % [pot, rmin])
	var rects: Array = world.get("ruin_rects")
	var near_ruin := 0
	for h in herbs:
		if int(h.get_meta("potency")) < 3:
			continue
		var p2 := Vector2(h.global_position.x, h.global_position.z)
		for r in rects:
			if Dressing.dist_to_rect(p2, r) < 7.5:
				near_ruin += 1
				break
	check(near_ruin == by_potency[3].size(), "every potency-3 herb hugs a ruin (%d/%d)" % [near_ruin, by_potency[3].size()])

	# --- data ------------------------------------------------------------------------
	var db := root.get_node("ItemDB")
	var sublime: Dictionary = db.get_item("ninefold_dew_pill_sublime")
	check(sublime.get("stats", {}).get("heal", 0.0) == 50.0, "ninefold_dew_pill_sublime heals 50")
	check(db.get_item("mistvein_grass").get("stack", 0) == 20, "herbs stack by 20")
	check(not Loot.placed.has("mistvein_grass#0") and not Loot.placed.has("palefire_bloom#0"),
		"Loot never lays herbs out (they belong to the herb nodes)")

	# --- the refining screen ----------------------------------------------------------
	var alchemy := herbs_root.get_node_or_null("Alchemy")
	check(alchemy != null and alchemy is CanvasLayer, "the refining screen exists under Herbs")
	check(not alchemy.visible, "the screen starts closed")
	var recipes: Array = alchemy.call("_furnace_recipes")
	check(recipes.size() == 3, "three kiln recipes found: %d" % recipes.size())
	var ids := []
	for r in recipes:
		ids.append(str(r.id))
	check(ids.has("r_refine_ninefold_dew") and ids.has("r_refine_marrowspring") and ids.has("r_refine_emberheart"),
		"recipe ids match data/recipes.json")
	check(String(alchemy.grade_for(0.8)) == "sublime" and String(alchemy.grade_for(0.5)) == "sound" and String(alchemy.grade_for(0.1)) == "crude",
		"grade thresholds: 0.8 sublime, 0.5 sound, 0.1 crude")

	# availability follows the pack
	check(not bool(alchemy.call("_can", recipes[0])), "cannot refine without the herbs")
	inv.add("mistvein_grass", 3)
	inv.add("dewspring_root", 1)
	var dew: Dictionary = alchemy.call("_recipe", "r_refine_ninefold_dew")
	check(bool(alchemy.call("_can", dew)), "with 3 mistvein + 1 dewspring the dew recipe lights up")
	var room_before: int = inv.room_for("ninefold_dew_pill_crude", 1)
	check(room_before > 0, "room for the output before refining")

	# stand at the kiln (the run aborts when the alchemist wanders off)
	var player := world.get_node("Player") as CharacterBody3D
	var kiln3 := kiln as Node3D
	player.velocity = Vector3.ZERO
	player.global_position = kiln3.global_position - kiln3.global_basis.z * 1.7 + Vector3.UP * 0.2
	await frames(20)
	# clear the area: a wandering beast interrupts the careful work (it may, in play)
	for e in get_nodes_in_group("enemy"):
		e.queue_free()
	await frames(10)

	# --- a full run: hold the heat in the band, get a graded pellet --------------------
	alchemy.call("open")  # the fire only burns while the alchemist watches the gauge
	var done := await _refine(alchemy, "r_refine_ninefold_dew")
	check(done, "the minigame ran to the end")
	check(inv.count_of("mistvein_grass") == 0 and inv.count_of("dewspring_root") == 0, "the herbs went into the fire")
	var got := 0
	var grade := ""
	for g in ["crude", "sound", "sublime"]:
		var n: int = inv.count_of("ninefold_dew_pill_" + g)
		got += n
		if n > 0:
			grade = g
	check(got == 1, "exactly one pellet came out (grade: %s)" % grade)
	check(grade == "sublime" or grade == "sound", "holding the band earns sound or better (got %s)" % grade)

	# --- abort refunds ------------------------------------------------------------------
	inv.add("dewspring_root", 2)
	inv.add("cloudgauge_fern", 2)
	var mar: Dictionary = alchemy.call("_recipe", "r_refine_marrowspring")
	alchemy.call("_start", "r_refine_marrowspring")
	await frames(5)
	check(alchemy.get("running") == true, "refining started")
	check(inv.count_of("dewspring_root") == 0 and inv.count_of("cloudgauge_fern") == 0, "inputs consumed at the start of the run")
	alchemy.call("_abort", "test abort")
	check(alchemy.get("running") == false, "abort stops the run")
	check(inv.count_of("dewspring_root") == 2 and inv.count_of("cloudgauge_fern") == 2, "abort refunds the herbs")

	# --- pills: the Signal and the heart-fire -------------------------------------------
	if prog:
		prog.reset()
		var xp0: int = prog.xp
		inv.add("marrowspring_pill_sound", 1)
		var slot := _slot_of("marrowspring_pill_sound")
		check(slot >= 0, "marrowspring pill in the pack")
		if slot >= 0:
			inv.use(slot)
		check(prog.xp == xp0 + 65, "marrowspring_pill_sound deepens the Signal by 65 (%d -> %d)" % [xp0, prog.xp])
	var combat := world.get_node_or_null("Player/PlayerCombat")
	check(combat != null, "PlayerCombat exists to hook")
	var fake_src := GDScript.new()
	fake_src.source_code = FAKE_ENEMY
	fake_src.reload()
	var enemy: Node3D = fake_src.new()
	world.add_child(enemy)
	await frames(5)
	inv.add("emberheart_pill_sound", 1)
	var slot2 := _slot_of("emberheart_pill_sound")
	if slot2 >= 0:
		inv.use(slot2)
	await frames(3)
	var before: float = enemy.get("taken")
	combat.emit_signal("hit_landed", enemy, enemy.global_position, "hit_flesh")
	await frames(2)
	var bonus: float = float(enemy.get("taken")) - before
	check(absf(bonus - 5.0 * 0.45) < 0.01, "emberheart buff adds 45%% of fist damage to a landed blow (%.2f)" % bonus)
	enemy.set("buff_test", true)
	alchemy.set("buff_until", Time.get_ticks_msec() - 1)
	await frames(3)
	check(float(alchemy.get("buff_mult")) == 0.0, "the buff expires on its own")
	var before2: float = enemy.get("taken")
	combat.emit_signal("hit_landed", enemy, enemy.global_position, "hit_flesh")
	await frames(2)
	check(absf(float(enemy.get("taken")) - before2) < 0.001, "no bonus after the buff ends")
	enemy.queue_free()

	# --- the pack still holds it all -----------------------------------------------------
	var all_items: Array = db.all_items()
	check(all_items.size() >= 90, "ItemDB grew with the herbs and pills (%d items)" % all_items.size())

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func check_cont(condition: bool, message: String) -> void:
	if not condition:
		print("FAIL: %s" % message)
		failures += 1

func by_pot_count(herbs: Array, pot: int) -> int:
	var n := 0
	for h in herbs:
		if int(h.get_meta("potency", 0)) == pot:
			n += 1
	return n

## Drives the minigame like a careful alchemist: stoke when the needle is low, ease off
## when high. Returns true when the run finished on its own.
func _refine(alchemy: Node, id: String) -> bool:
	alchemy.call("_start", id)
	if alchemy.get("running") != true:
		return false
	for i in range(1500):
		await physics_frame
		if alchemy.get("running") != true:
			Input.action_release("attack")
			return true
		var heat: float = alchemy.get("heat")
		var phase: int = alchemy.get("phase")
		var phases: Array = alchemy.PHASES
		var band: Array = phases[mini(phase, phases.size() - 1)]
		if heat < float(band[0]) + 5.0:
			Input.action_press("attack")
		elif heat > float(band[1]) - 5.0:
			Input.action_release("attack")
	Input.action_release("attack")
	return false

func _slot_of(id: String) -> int:
	for i in inv.slots.size():
		if inv.slots[i].get("id", "") == id:
			return i
	return -1
