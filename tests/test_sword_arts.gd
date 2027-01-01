extends SceneTree
## Sword-arts and technique-scroll tests: godot --headless --path . --script res://tests/test_sword_arts.gd

var failures := 0
var main: Node3D
var player: CharacterBody3D
var combat: PlayerCombat
var sword_arts: SwordArts
var scrolls: Node
var crescent_cost := 14.0
var flying_cost := 30.0
var flying_cd := 6.0
var max_targets := 3
var released := 0
var launched := 0
var hits_by_art: Dictionary = {}

class TestCombat extends PlayerCombat:
	var captured := true
	func mouse_captured() -> bool:
		return captured

const DUMMY := """
extends Node3D
var health := 500.0
var max_health := 500.0
var faction := "raider"
var state := "idle"
var hits := 0
var damage_taken := 0.0
var last_impulse := Vector3.ZERO
func _ready() -> void:
	add_to_group("enemy")
func take_hit(amount: float, _from: Vector3, force := Vector3.ZERO) -> void:
	health -= amount
	damage_taken += amount
	hits += 1
	last_impulse = force
"""

const STEP_STUB := """
extends Node3D
var steps: Array[float] = []
func attack_step(distance: float) -> void:
	steps.append(distance)
"""

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Sword-arts tests timed out")
		quit(1))

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func wait_until(cond: Callable, max_frames := 180) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await frames(1)
	return cond.call()

func _run() -> void:
	_data_checks()
	var scene := load("res://scenes/main.tscn") as PackedScene
	main = scene.instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	player = main.get_node("Player") as CharacterBody3D
	combat = player.get_node_or_null("PlayerCombat") as PlayerCombat
	sword_arts = player.get_node_or_null("SwordArts") as SwordArts
	scrolls = player.get_node_or_null("TechniqueScrolls")
	for e in get_nodes_in_group("enemy"):
		e.remove_from_group("enemy")
		e.set_physics_process(false)
		e.set_process(false)
	Game.inventory().clear()
	Game.vitals().reset()
	await _scroll_checks()
	await _crescent_checks()
	await _flying_sword_checks()
	await _ui_guard_checks()
	await _combo_hook_checks()
	await _gating_checks()
	await _pool_checks()
	await _visual_fx_checks()
	await _footwork_checks()
	await _perf_checks()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	Game.inventory().clear()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

# --- data and autoload --------------------------------------------------------

func _data_checks() -> void:
	check(FileAccess.file_exists("res://data/sword_arts.json"), "data/sword_arts.json exists")
	var parsed = JSON.parse_string(FileAccess.get_file_as_string("res://data/sword_arts.json"))
	check(parsed is Dictionary and parsed.has("crescent") and parsed.has("flying_sword"), "sword_arts.json has crescent and flying_sword")
	if parsed is Dictionary:
		var c: Dictionary = parsed.get("crescent", {})
		var f: Dictionary = parsed.get("flying_sword", {})
		crescent_cost = float(c.get("qi_cost", 0.0))
		flying_cost = float(f.get("qi_cost", 0.0))
		flying_cd = float(f.get("cooldown", 0.0))
		max_targets = int(f.get("max_targets", 3))
		var c_ok := crescent_cost > 0.0 and float(c.get("damage", 0.0)) > 0.0 and float(c.get("range", 0.0)) > 0.0 and float(c.get("speed", 0.0)) > 0.0 and int(c.get("combo_step", 0)) == 3 and Color.html_is_valid(str(c.get("color", "")))
		var f_ok := flying_cost > 0.0 and flying_cd > 0.0 and float(f.get("damage", 0.0)) > 0.0 and max_targets >= 1 and float(f.get("range", 0.0)) > 0.0 and float(f.get("speed", 0.0)) > 0.0 and Color.html_is_valid(str(f.get("color", "")))
		check(c_ok, "crescent tuning is present and positive (qi %.0f, combo_step 3)" % crescent_cost)
		check(f_ok, "flying sword tuning is present and positive (qi %.0f, cooldown %.0f, %d targets)" % [flying_cost, flying_cd, max_targets])
		var fw: Dictionary = parsed.get("footwork", {})
		check(is_equal_approx(float(fw.get("light", 0.0)), 0.35) and is_equal_approx(float(fw.get("heavy", 0.0)), 0.7), "footwork tuning is in data/sword_arts.json (light 0.35 m, heavy 0.7 m)")
	check(InputMap.has_action("sword_art"), "input action 'sword_art' is bound")
	var q := false
	for ev in InputMap.action_get_events("sword_art"):
		if ev is InputEventKey and ev.physical_keycode == KEY_T:
			q = true
	check(q, "sword_art is bound to the T key")
	var db := root.get_node("ItemDB")
	var scroll_ids := ["scroll_cinder_sparrows", "scroll_hoarfrost_needles", "scroll_stonewake", "scroll_loomlight_thunder", "scroll_tide_bell"]
	var all_ok := true
	for id in scroll_ids:
		var it: Dictionary = db.get_item(id)
		if it.is_empty() or it.get("category") != "consumable" or not it.get("stats", {}).is_empty():
			all_ok = false
	check(all_ok, "one technique scroll per spell exists, all consumable with empty stats")
	var spawn_ok := true
	for id in ["scroll_hoarfrost_needles", "scroll_stonewake", "scroll_loomlight_thunder"]:
		if int(db.get_item(id).get("spawn", {}).get("count", 0)) <= 0:
			spawn_ok = false
	for id in ["scroll_cinder_sparrows", "scroll_tide_bell"]:
		if int(db.get_item(id).get("spawn", {}).get("count", 0)) != 0:
			spawn_ok = false
	check(spawn_ok, "the three learnable scrolls spawn in the world; the two starting-spell scrolls do not")
	var s := Game.spells()
	check(s != null and s.known.size() == 2 and s.known.has("cinder_sparrows") and s.known.has("tide_bell"), "a new game knows only cinder_sparrows and tide_bell")

# --- technique scrolls --------------------------------------------------------

func _scroll_checks() -> void:
	check(scrolls != null, "TechniqueScrolls is attached under the player by the world hook")
	if scrolls == null:
		return
	var inv := Game.inventory()
	var s := Game.spells()
	s.reset()
	check(s.known.size() == 2, "reset() returns to the two starting spells")
	# A scroll for an unknown spell teaches it and is consumed.
	inv.clear()
	inv.add("scroll_hoarfrost_needles", 1)
	var slot := inv.slots.find_custom(func(x): return x.get("id") == "scroll_hoarfrost_needles")
	var qi_before := Game.vitals().qi
	var used := inv.use(slot)
	check(used and s.known.has("hoarfrost_needles") and inv.count_of("scroll_hoarfrost_needles") == 0, "using a Hoarfrost Needles scroll teaches the spell and is consumed")
	check(is_equal_approx(Game.vitals().qi, qi_before), "reading a scroll grants no qi")
	# A duplicate scroll is handed back, not consumed, and teaches nothing new.
	inv.clear()
	inv.add("scroll_hoarfrost_needles", 1)
	slot = inv.slots.find_custom(func(x): return x.get("id") == "scroll_hoarfrost_needles")
	var known_before: int = s.known.size()
	inv.use(slot)
	check(s.known.size() == known_before and inv.count_of("scroll_hoarfrost_needles") == 1, "a duplicate scroll is returned, not consumed, and re-teaches nothing")
	# A scroll for a starting spell is always a duplicate.
	inv.clear()
	inv.add("scroll_cinder_sparrows", 1)
	slot = inv.slots.find_custom(func(x): return x.get("id") == "scroll_cinder_sparrows")
	inv.use(slot)
	check(inv.count_of("scroll_cinder_sparrows") == 1 and s.known.has("cinder_sparrows"), "a scroll for an already-known starting spell is returned")
	# The other two learnable scrolls teach their spells too.
	inv.clear()
	inv.add("scroll_stonewake", 1)
	inv.add("scroll_loomlight_thunder", 1)
	s.reset()
	inv.use(inv.slots.find_custom(func(x): return x.get("id") == "scroll_stonewake"))
	inv.use(inv.slots.find_custom(func(x): return x.get("id") == "scroll_loomlight_thunder"))
	check(s.known.has("stonewake") and s.known.has("loomlight_thunder"), "Stonewake and Loomlight Thunder scrolls teach their spells")
	inv.clear()

func _make_dummy(pos: Vector3) -> Node3D:
	var sc := GDScript.new()
	sc.source_code = DUMMY
	sc.reload()
	var dummy := Node3D.new()
	dummy.set_script(sc)
	dummy.name = "SwordDummy"
	main.add_child(dummy)
	dummy.global_position = pos
	return dummy

func _forward() -> Vector3:
	var f := -player.global_basis.z
	f.y = 0.0
	return f.normalized() if f.length_squared() > 0.001 else Vector3.FORWARD

func _ahead(dist: float, lateral := 0.0) -> Vector3:
	var f := _forward()
	var r := f.cross(Vector3.UP).normalized()
	return player.global_position + f * dist + r * lateral

func _clear_effects() -> void:
	for c in sword_arts._crescents.duplicate():
		sword_arts._release_crescent(c.node)
	sword_arts._crescents.clear()
	for w in sword_arts._swords.duplicate():
		sword_arts._release_sword(w.node, w)
	sword_arts._swords.clear()
	sword_arts._fly_cooldown = 0.0
	sword_arts.clear_fx()

# --- crescent -----------------------------------------------------------------

func _crescent_checks() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	player.global_position = Vector3(0, 0.05, 0)
	player.velocity = Vector3.ZERO
	await frames(10)
	sword_arts.crescent_released.connect(func(_d): released += 1)
	var dummy := _make_dummy(_ahead(4.0))
	_clear_effects()
	Game.vitals().reset()
	var cam := player.get_node_or_null("CameraRig/SpringArm3D/Camera3D") as Camera3D
	var cam_before := cam.global_basis if cam else Basis.IDENTITY
	var qi_before := Game.vitals().qi
	var ok := sword_arts.release_crescent(_forward())
	check(ok, "release_crescent is accepted with full qi")
	check(is_equal_approx(Game.vitals().qi, qi_before - crescent_cost), "the crescent spends its qi_cost (%.1f -> %.1f)" % [qi_before, Game.vitals().qi])
	var hit := await wait_until(func(): return dummy.damage_taken > 0.0, 90)
	check(hit, "the crescent wave damages a foe in its path (%.1f)" % dummy.damage_taken)
	var expired := await wait_until(func(): return sword_arts.active_crescents() == 0, 90)
	check(expired, "the crescent expires and returns to the pool")
	if cam:
		check(cam.global_basis.is_equal_approx(cam_before) or cam.global_basis.get_rotation_quaternion().angle_to(cam_before.get_rotation_quaternion()) < 0.0005, "the crescent does not shake the camera")
	dummy.remove_from_group("enemy")
	dummy.queue_free()
	await frames(2)

# --- flying sword -------------------------------------------------------------

func _flying_sword_checks() -> void:
	sword_arts.flying_sword_launched.connect(func(_d): launched += 1)
	sword_arts.sword_hit.connect(func(target: Node, _p: Vector3, art: String):
		hits_by_art[art] = int(hits_by_art.get(art, 0)) + 1)
	var dummies: Array[Node3D] = []
	for i in 6:
		dummies.append(_make_dummy(_ahead(4.0 + float(i % 3) * 0.4, float(i - 3) * 0.4)))
	_clear_effects()
	Game.vitals().reset()
	hits_by_art = {}
	var qi_before := Game.vitals().qi
	var ok := sword_arts.launch_flying_sword()
	check(ok, "launch_flying_sword is accepted with full qi")
	check(is_equal_approx(Game.vitals().qi, qi_before - flying_cost), "the flying sword spends its qi_cost (%.1f -> %.1f)" % [qi_before, Game.vitals().qi])
	check(sword_arts.flying_cooldown() > 0.0, "the flying sword starts its cooldown (%.1f s)" % sword_arts.flying_cooldown())
	check(not sword_arts.launch_flying_sword(), "a second launch during the cooldown is refused")
	check(is_equal_approx(Game.vitals().qi, qi_before - flying_cost), "the refused launch spends no qi")
	await wait_until(func(): return sword_arts.active_swords() == 0, 200)
	var hit_count := int(hits_by_art.get("flying_sword", 0))
	check(hit_count >= 1 and hit_count <= max_targets, "the flying sword strikes %d foes (capped at %d)" % [hit_count, max_targets])
	check(sword_arts.active_swords() == 0, "the flying sword returned and was released to the pool")
	for d in dummies:
		d.remove_from_group("enemy")
		d.queue_free()
	await frames(2)

# --- UI guard (map / menus use T for notes, sword_art must not fire over them) ---

func _ui_guard_checks() -> void:
	_clear_effects()
	Game.vitals().reset()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var qi_before := Game.vitals().qi
	var launched_before := launched
	var map = main.find_child("WorldMap", true, false)
	var made := false
	var screen: CanvasLayer = null
	if map is CanvasLayer:
		screen = map as CanvasLayer
		screen.visible = true
	else:
		screen = CanvasLayer.new()
		screen.name = "MapGuardTest"
		main.add_child(screen)
		screen.add_to_group("ui_screen")
		screen.visible = true
		made = true
	var press := InputEventKey.new()
	press.physical_keycode = KEY_T
	press.keycode = KEY_T
	press.pressed = true
	sword_arts._unhandled_input(press)
	check(CastGuard.blocked(sword_arts) and sword_arts.active_swords() == 0 and sword_arts.flying_cooldown() == 0.0 and is_equal_approx(Game.vitals().qi, qi_before) and launched == launched_before, "sword_art (T) does not fire while the map/UI screen is open")
	if made:
		screen.queue_free()
	elif screen != null:
		screen.visible = false
	await frames(2)
	var unblocked := not CastGuard.blocked(sword_arts)
	var pad := InputEventJoypadButton.new()
	pad.button_index = JOY_BUTTON_DPAD_RIGHT
	pad.pressed = true
	var launched_free := launched
	sword_arts._unhandled_input(pad)
	check(unblocked and (sword_arts.active_swords() > 0 or launched > launched_free), "sword_art fires again once the map/UI screen is closed")
	_clear_effects()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await frames(2)

# --- combo hook ---------------------------------------------------------------

func _combo_hook_checks() -> void:
	var inv := Game.inventory()
	inv.clear()
	inv.add("rusty_machete")
	inv.equip(inv.slots.find_custom(func(x): return x.get("id") == "rusty_machete"))
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	Game.vitals().reset()
	_clear_effects()
	# A headless display cannot capture the mouse, so swap in a combat with capture mocked (the
	# same trick test_weapons uses). It inherits the crescent hook from PlayerCombat.
	var visuals := player.get_node_or_null("WeaponVisuals") as WeaponVisuals
	combat.free()
	var test_combat := TestCombat.new()
	test_combat.name = "PlayerCombat"
	player.add_child(test_combat)
	if visuals:
		visuals.combat = test_combat
		test_combat.hit_landed.connect(Callable(visuals, "_hit_landed"))
	combat = test_combat
	released = 0
	combat.recovery = 0.0
	combat.pending = ""
	combat.active_kind = ""
	combat.combo_step = 2
	combat.combo_weapon = "rusty_machete"
	combat.combo_expires = 10.0
	var began: bool = combat.begin_attack("light")
	check(began, "begin_attack('light') is accepted on a captured mouse")
	var fired := await wait_until(func(): return released > 0, 90)
	check(fired, "the third light blow of the combo releases the crescent sword-qi")
	await frames(4)
	_clear_effects()

# --- qi gating ----------------------------------------------------------------

func _gating_checks() -> void:
	_clear_effects()
	Game.vitals().qi = 5.0
	released = 0
	check(not sword_arts.release_crescent(_forward()), "the crescent is refused when qi is short")
	check(released == 0 and is_equal_approx(Game.vitals().qi, 5.0), "a refused crescent releases nothing and spends no qi")
	launched = 0
	check(not sword_arts.launch_flying_sword(), "the flying sword is refused when qi is short")
	check(launched == 0 and sword_arts.active_swords() == 0, "a refused flying sword launches nothing")
	Game.vitals().reset()

# --- pooling and performance --------------------------------------------------

func _count_nodes(node: Node) -> int:
	var total := 1
	for child in node.get_children():
		total += _count_nodes(child)
	return total

func _pool_checks() -> void:
	_clear_effects()
	await frames(20)
	var before := _count_nodes(sword_arts)
	for i in 12:
		Game.vitals().refill_qi()
		sword_arts.release_crescent(_forward())
		sword_arts._fly_cooldown = 0.0
		Game.vitals().refill_qi()
		sword_arts.launch_flying_sword()
		await frames(1)
	await frames(60)
	_clear_effects()
	var after := _count_nodes(sword_arts)
	check(before == after, "12 crescents and 12 flying swords create no nodes under SwordArts (%d -> %d)" % [before, after])
	check(sword_arts.active_crescents() == 0 and sword_arts.active_swords() == 0, "all effects return to the pool")

## Measures the sword-art code itself: with automatic _process off, step _process(1/60)
## manually and time only that call (idle vs casting). Frame monitors (e.g.
## Performance.TIME_PROCESS) report the whole frame delta under headless load (33.334 ms).
func _measure(cast: bool) -> float:
	_clear_effects()
	sword_arts.set_process(false)
	await frames(4)
	var step := 1.0 / 60.0
	var total_usec := 0
	var steps := 120
	for i in steps:
		if cast and i % 5 == 0:
			Game.vitals().refill_qi()
			sword_arts.release_crescent(_forward())
		var t0 := Time.get_ticks_usec()
		sword_arts._process(step)
		total_usec += Time.get_ticks_usec() - t0
		if i % 4 == 0:
			await frames(1)
	sword_arts.set_process(true)
	_clear_effects()
	return float(total_usec) / float(steps) / 1000.0

# --- impact visuals: ground light, sparks, fading cut mark (AC-2) -------------

func _first_active_cut() -> Decal:
	for i in sword_arts._cut_left.size():
		if sword_arts._cut_left[i] > 0.0:
			return sword_arts._cuts[i] as Decal
	return null

func _visual_fx_checks() -> void:
	_clear_effects()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	Game.vitals().reset()
	player.global_position = Vector3(0, 0.05, 0)
	player.velocity = Vector3.ZERO
	await frames(6)
	# --- crescent: ground light under the blade, sparks and cut mark on impact
	var dummy := _make_dummy(_ahead(4.0))
	var ok := sword_arts.release_crescent(_forward())
	check(ok and sword_arts.active_crescents() == 1, "crescent released for the impact-visual checks")
	var glow: Decal = sword_arts._crescents[0].get("glow") if not sword_arts._crescents.is_empty() else null
	check(glow != null and glow.is_visible_in_tree() and glow.texture_albedo != null and glow.texture_emission != null and glow.emission_energy > 0.0, "the crescent casts a ground light decal while it travels")
	if glow != null and not sword_arts._crescents.is_empty():
		var project_y: float = glow.global_position.y - SwordArts.GLOW_HEIGHT * SwordArts.GLOW_LIFT_FRACTION
		check(project_y < float(sword_arts._crescents[0].pos.y) - 0.2, "the crescent's light lands on the ground under the blade (ground y %.2f)" % project_y)
	var hit := await wait_until(func(): return dummy.damage_taken > 0.0, 90)
	check(hit, "a crescent impact lands for the visual checks")
	check(sword_arts.active_spark_count() >= 1, "crescent impact throws sparks (%d active)" % sword_arts.active_spark_count())
	check(sword_arts.active_cut_count() >= 1, "crescent impact leaves a fading cut mark (%d active)" % sword_arts.active_cut_count())
	var cut := _first_active_cut()
	check(cut != null and cut.visible and cut.texture_albedo != null and cut.global_position.y <= 1.0, "the cut mark is a Decal on the ground with a slash texture")
	await wait_until(func(): return sword_arts.active_crescents() == 0, 90)
	if glow != null:
		check(not glow.is_visible_in_tree(), "the crescent's ground light hides when it expires")
	var faded := await wait_until(func(): return sword_arts.active_cut_count() == 0, 320)
	check(faded and (cut == null or not cut.visible), "the cut mark fades out and returns to its pool")
	_clear_effects()
	dummy.remove_from_group("enemy")
	dummy.queue_free()
	await frames(2)
	# --- flying sword: ground light while flying, sparks and cut mark on impact
	var dummy2 := _make_dummy(_ahead(4.0))
	Game.vitals().reset()
	check(sword_arts.launch_flying_sword() and sword_arts.active_swords() == 1, "flying sword launched for the impact-visual checks")
	var sglow: Decal = sword_arts._swords[0].get("glow") if not sword_arts._swords.is_empty() else null
	check(sglow != null and sglow.is_visible_in_tree() and sglow.emission_energy > 0.0, "the flying sword casts a ground light decal while it flies")
	var hit2 := await wait_until(func(): return dummy2.damage_taken > 0.0, 120)
	check(hit2, "a flying-sword impact lands for the visual checks")
	check(sword_arts.active_spark_count() >= 1, "flying-sword impact throws sparks (%d active)" % sword_arts.active_spark_count())
	check(sword_arts.active_cut_count() >= 1, "flying-sword impact leaves a fading cut mark (%d active)" % sword_arts.active_cut_count())
	await wait_until(func(): return sword_arts.active_swords() == 0, 200)
	if sglow != null:
		check(not sglow.is_visible_in_tree(), "the flying sword's ground light hides when it returns")
	_clear_effects()
	dummy2.remove_from_group("enemy")
	dummy2.queue_free()
	await frames(2)

# --- footwork (AC-3) ----------------------------------------------------------

func _make_step_stub(pos: Vector3) -> Node3D:
	var sc := GDScript.new()
	sc.source_code = STEP_STUB
	sc.reload()
	var stub := Node3D.new()
	stub.set_script(sc)
	stub.name = "StepStub"
	main.add_child(stub)
	stub.global_position = pos
	return stub

func _footwork_checks() -> void:
	check(is_equal_approx(sword_arts.footwork_distance("light"), 0.35) and is_equal_approx(sword_arts.footwork_distance("heavy"), 0.7), "footwork_distance reads data (light %.2f m, heavy %.2f m)" % [sword_arts.footwork_distance("light"), sword_arts.footwork_distance("heavy")])
	check(is_equal_approx(sword_arts.footwork_distance("unknown"), 0.0), "an unknown swing kind asks for no step")
	var stub := _make_step_stub(player.global_position + Vector3(3.0, 0.0, 3.0))
	var stub_arts := SwordArts.attach(stub) as SwordArts
	check(stub_arts != null and stub_arts != sword_arts, "a second SwordArts attaches to a stub with attack_step")
	var before := stub.global_position
	var light_dict := {"kind": "light", "combo": 1}
	stub.set_meta("combat_attack", light_dict)
	await frames(3)
	var steps: Array = stub.get("steps")
	check(steps.size() == 1 and is_equal_approx(float(steps[0]), 0.35), "the start of a light swing calls attack_step(0.35) once")
	await frames(3)
	steps = stub.get("steps")
	check(steps.size() == 1, "the same swing does not step again on later frames")
	stub.set_meta("combat_attack", {"kind": "light", "combo": 2})
	await frames(3)
	stub.set_meta("combat_attack", {"kind": "heavy", "combo": 1})
	await frames(3)
	steps = stub.get("steps")
	check(steps.size() == 3 and is_equal_approx(float(steps[1]), 0.35) and is_equal_approx(float(steps[2]), 0.7), "each new swing steps once with its own distance (light 0.35, heavy 0.7)")
	stub.set_meta("combat_attack", {"kind": "kick"})
	await frames(2)
	check((stub.get("steps") as Array).size() == 3, "a non-melee kind asks for no step")
	check(stub.global_position.is_equal_approx(before), "sword arts never moves the body itself")
	# Real player without attack_step: publishing a swing must not error or move the player.
	_clear_effects()
	var p_before := player.global_position
	player.set_meta("combat_attack", {"kind": "light", "combo": 1})
	await frames(3)
	if player.has_meta("combat_attack"):
		player.remove_meta("combat_attack")
	check(player.global_position.is_equal_approx(p_before), "without attack_step the player is left untouched")
	stub.queue_free()
	await frames(2)

func _perf_checks() -> void:
	_clear_effects()
	await frames(30)
	var idle := await _measure(false)
	var active := await _measure(true)
	print("SwordArts overhead: %.3f ms/frame (idle %.3f / casting %.3f)" % [active - idle, idle, active])
	check(active - idle <= 0.5, "sword arts add <= 0.5 ms per frame (%.3f ms)" % (active - idle))
	_clear_effects()