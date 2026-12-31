extends SceneTree
## Floating damage number tests (story 005), fixed-delta via DamageNumbers.step():
##   godot --headless --path . --script res://tests/test_damage_numbers.gd

const DT := 1.0 / 60.0

const FAKE_ENEMY := """extends Node3D
signal damaged(enemy, amount)
signal died(enemy)
signal barked(enemy, text)
var enemy_id := "test_beast"
var health := 100.0
var max_health := 100.0
var elite: Variant = false
func _ready() -> void:
	add_to_group("enemy")
func hit(amount: float) -> void:
	health = maxf(0.0, health - amount)
	damaged.emit(self, amount)
func spell(amount: float) -> void:
	hit(amount)
func burn(amount: float) -> void:
	hit(amount)
"""

const FAKE_HUD := """extends Node
var root: Control
"""

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(90.0).timeout.connect(func():
		push_error("Damage numbers test suite timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _make_fake(script: GDScript, name: String, pos: Vector3) -> Node3D:
	var e := Node3D.new()
	e.set_script(script)
	e.name = name
	root.add_child(e)
	e.global_position = pos
	return e

func _slot_for(dn: DamageNumbers, e: Node3D) -> DamageNumbers.Number:
	var id := e.get_instance_id()
	for n in dn.numbers:
		if n.alive and n.enemy_id == id:
			return n
	return null

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var enemy_script := GDScript.new()
	enemy_script.source_code = FAKE_ENEMY
	enemy_script.reload()
	var hud_script := GDScript.new()
	hud_script.source_code = FAKE_HUD
	hud_script.reload()

	# --- world: camera at (0,0,10) looking down -Z, HUD-like node with a UiRoot
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(0, 0, 10)
	cam.current = true
	var layer := CanvasLayer.new()
	root.add_child(layer)
	var hud := Node.new()
	hud.set_script(hud_script)
	root.add_child(hud)
	hud.set("root", UiRoot.on(layer))
	var ui_root: UiRoot = hud.get("root") as UiRoot
	check(ui_root != null and is_equal_approx(ui_root.scale.x, 1.0), "HUD root is a 1x UiRoot at 1280x720")

	var dn := DamageNumbers.attach(hud)
	check(dn != null and dn is DamageNumbers and dn is Control, "attach() returns a DamageNumbers Control")
	check(dn.get_parent() == ui_root, "attach() adds itself under hud.root")
	check(is_equal_approx(dn.anchor_left, 0.0) and is_equal_approx(dn.anchor_top, 0.0) and is_equal_approx(dn.anchor_right, 1.0) and is_equal_approx(dn.anchor_bottom, 1.0), "DamageNumbers is full-rect")
	check(dn.mouse_filter == Control.MOUSE_FILTER_IGNORE, "DamageNumbers does not eat mouse input")
	check(dn.numbers.size() == DamageNumbers.MAX_NUMBERS and dn.alive_count() == 0, "Pool of %d slots, all idle" % DamageNumbers.MAX_NUMBERS)
	check(not dn.is_processing(), "No processing while no number is alive")

	# --- AC-1: one rounded number per damaged signal, melee / spell / burn all covered
	var front := Vector3(0, 0, 0)
	var e_melee := _make_fake(enemy_script, "MeleeEnemy", front)
	var e_spell := _make_fake(enemy_script, "SpellEnemy", front + Vector3(-3, 0, 0))
	var e_burn := _make_fake(enemy_script, "BurnEnemy", front + Vector3(3, 0, 0))
	check(e_melee.is_in_group("enemy"), "Fake enemy joins group 'enemy' on spawn")
	check(dn.is_processing() == false, "Spawning enemies adds no per-frame work")
	e_melee.call("hit", 12.3)
	e_spell.call("spell", 8.6)
	e_burn.call("burn", 3.4)
	dn.step(DT)
	check(dn.alive_count() == 3, "Three damaged signals -> three numbers (alive %d)" % dn.alive_count())
	var n_melee := _slot_for(dn, e_melee)
	var n_spell := _slot_for(dn, e_spell)
	var n_burn := _slot_for(dn, e_burn)
	check(n_melee != null and n_melee.shown == 12, "Melee hit shows rounded amount 12 (got %s)" % str(n_melee.shown if n_melee else -1))
	check(n_spell != null and n_spell.shown == 9, "Spell hit shows rounded amount 9 (got %s)" % str(n_spell.shown if n_spell else -1))
	check(n_burn != null and n_burn.shown == 3, "Burn hit shows rounded amount 3 (got %s)" % str(n_burn.shown if n_burn else -1))
	check(dn.is_processing(), "A live number turns processing on")
	var body_top := cam.unproject_position(e_melee.global_position + Vector3.UP * 1.8)
	check(n_melee != null and not n_melee.hidden and absf(n_melee.screen.x - (640.0 + DamageNumbers.SIDE)) < 1.0 and n_melee.screen.y > 60.0 and n_melee.screen.y < body_top.y, "Number projects above the enemy and to the side at %s (body top %s)" % [str(n_melee.screen if n_melee else Vector2.ZERO), str(body_top)])
	var n_tiny_e := _make_fake(enemy_script, "TinyEnemy", front + Vector3(0, 0, -2))
	n_tiny_e.call("hit", 0.2)
	dn.step(DT)
	var n_tiny := _slot_for(dn, n_tiny_e)
	check(n_tiny != null and n_tiny.shown == 1, "A sub-1 hit still shows 1 (got %s)" % str(n_tiny.shown if n_tiny else -1))
	dn.clear()
	check(dn.alive_count() == 0 and not dn.is_processing(), "clear() empties the pool and stops processing")

	# --- AC-2: same enemy within 0.25 s merges into one growing (larger) number
	var e_merge := _make_fake(enemy_script, "MergeEnemy", front + Vector3(0, 0, 1))
	e_merge.call("hit", 10.0)
	dn.step(DT)
	var m := _slot_for(dn, e_merge)
	var size0 := m.size if m != null else 0.0
	dn.step(0.1)
	e_merge.call("hit", 7.0)
	dn.step(DT)
	var same := _slot_for(dn, e_merge)
	check(dn.alive_count() == 1 and same == m and same != null, "Hit within 0.25 s adds into the same number (alive %d)" % dn.alive_count())
	check(same != null and same.shown == 17, "Merged number shows 10 + 7 = 17 (got %s)" % str(same.shown if same else -1))
	check(same != null and same.size > size0 and is_equal_approx(same.size, DamageNumbers.size_for(17.0)), "Merged number grows (%.1f -> %.1f)" % [size0, same.size if same else 0.0])
	check(same != null and same.age < 0.05, "Merge refreshes the number's life (age %.3f)" % (same.age if same else -1.0))
	dn.step(0.3)
	e_merge.call("hit", 5.0)
	dn.step(DT)
	check(dn.alive_count() == 2, "Hit after the 0.25 s window starts a second number (alive %d)" % dn.alive_count())
	check(same != null and same.shown == 17, "The first number keeps its total 17 after the second starts")
	dn.clear()

	# --- size scaling: bigger hits larger, capped
	check(DamageNumbers.size_for(5.0) < DamageNumbers.size_for(50.0), "Bigger hit draws larger (%.1f < %.1f)" % [DamageNumbers.size_for(5.0), DamageNumbers.size_for(50.0)])
	check(DamageNumbers.size_for(500.0) == DamageNumbers.MAX_SIZE and DamageNumbers.size_for(99999.0) == DamageNumbers.MAX_SIZE, "Size is capped at MAX_SIZE (%.0f)" % DamageNumbers.MAX_SIZE)
	check(DamageNumbers.size_for(0.0) == DamageNumbers.BASE_SIZE and DamageNumbers.size_for(1.0) > DamageNumbers.BASE_SIZE, "Smallest hits use at least BASE_SIZE")

	# --- pool: never more than 24 alive, no per-hit nodes
	var child_count_before := dn.get_child_count()
	var many: Array[Node3D] = []
	for i in 30:
		var e := _make_fake(enemy_script, "PoolEnemy%02d" % i, front + Vector3(-6 + (i % 10) * 1.3, 0, -2))
		e.call("hit", 4.0 + i)
		many.append(e)
	dn.step(DT)
	check(dn.alive_count() <= DamageNumbers.MAX_NUMBERS and dn.alive_count() == DamageNumbers.MAX_NUMBERS, "30 hits cap at 24 alive (alive %d)" % dn.alive_count())
	check(dn.numbers.size() == DamageNumbers.MAX_NUMBERS and dn.get_child_count() == child_count_before, "Pool is fixed-size and creates no nodes per hit")
	var newest := _slot_for(dn, many[29])
	check(newest != null and newest.shown == 33, "With the pool full the newest hit still gets a slot (got %s)" % str(newest.shown if newest else -1))
	dn.clear()

	# --- AC-3: behind the camera / beyond 40 m are not drawn
	var e_behind := _make_fake(enemy_script, "BehindEnemy", cam.position + Vector3(0, 0, 5))
	e_behind.call("hit", 20.0)
	dn.step(DT)
	var nb := _slot_for(dn, e_behind)
	check(nb != null and nb.alive and nb.hidden and dn.visible_count() == 0, "Behind the camera: number is alive but not drawn")
	var e_far := _make_fake(enemy_script, "FarEnemy", cam.position + Vector3(0, 0, -40.5))
	e_far.call("hit", 20.0)
	dn.step(DT)
	var nf := _slot_for(dn, e_far)
	check(nf != null and nf.alive and nf.hidden and dn.visible_count() == 0, "Beyond 40 m: not drawn")
	e_far.global_position = cam.position + Vector3(0, 0, -38.5)
	dn.step(DT)
	check(nf != null and not nf.hidden and dn.visible_count() == 1, "Inside 40 m: drawn (visible %d)" % dn.visible_count())
	dn.clear()

	# --- AC-3: freed enemy -- the number finishes where it was, no errors
	var e_free := _make_fake(enemy_script, "FreedEnemy", front + Vector3(1, 0, 1))
	e_free.call("hit", 25.0)
	dn.step(DT)
	var nfree := _slot_for(dn, e_free)
	var keep_screen := nfree.screen if nfree != null else Vector2.ZERO
	var keep_world := nfree.last_world if nfree != null else Vector3.ZERO
	check(nfree != null and not nfree.hidden, "Freed-enemy number starts visible")
	e_free.free()
	var steps := 0
	var drifted := false
	var finished_hidden := false
	while nfree != null and nfree.alive and steps < 120:
		dn.step(DT)
		steps += 1
		if nfree.alive and nfree.screen.distance_to(keep_screen) > 0.01:
			drifted = true
	check(nfree != null and not nfree.alive, "Freed enemy: number finishes after its life (%d steps)" % steps)
	check(nfree != null and nfree.last_world.distance_to(keep_world) < 0.001 and not drifted, "Freed enemy: number stays where the enemy was")
	check(nfree != null and nfree.hidden, "Freed enemy: finished number is hidden")
	check(not dn.is_processing() and dn.alive_count() == 0, "After the last number ends, processing stops (no per-frame work)")

	# --- off switch: GameOptions "damage_numbers" (absent = on); reacts to options_changed
	var opts := root.get_node_or_null("Options") as GameOptions
	check(opts != null, "GameOptions autoload exists")
	if opts != null:
		opts.options.erase(DamageNumbers.OPTION)
		opts.options_changed.emit()
		check(DamageNumbers.enabled(), "Option absent: damage numbers are on by default")
		var e_opt := _make_fake(enemy_script, "OptionEnemy", front + Vector3(0, 0, 2))
		e_opt.call("hit", 11.0)
		dn.step(DT)
		check(dn.alive_count() == 1 and dn.visible_count() == 1, "Default on: hit shows a number")
		opts.options[DamageNumbers.OPTION] = false
		opts.options_changed.emit()
		check(not DamageNumbers.enabled() and dn.alive_count() == 0 and not dn.is_processing(), "Switched off: live numbers cleared and processing stopped")
		e_opt.call("hit", 11.0)
		var e_off := _make_fake(enemy_script, "OffEnemy", front + Vector3(2, 0, 2))
		e_off.call("hit", 14.0)
		dn.step(DT)
		check(dn.alive_count() == 0 and dn.visible_count() == 0, "Switched off: hits collected and drawn nothing")
		opts.options[DamageNumbers.OPTION] = true
		opts.options_changed.emit()
		check(dn.alive_count() == 0 and not dn.is_processing(), "Switched back on: no stale numbers appear")
		e_off.call("hit", 9.0)
		dn.step(DT)
		var n_on := _slot_for(dn, e_off)
		check(n_on != null and n_on.shown == 9 and dn.visible_count() == 1, "Switched back on: new hits show again")
		dn.clear()
		opts.options.erase(DamageNumbers.OPTION)
		opts.options_changed.emit()

	# --- AC-4: 24 animating within 0.3 ms per frame (fixed-delta step, includes queue_redraw)
	var perf_enemies: Array[Node3D] = []
	for i in 24:
		var e := _make_fake(enemy_script, "PerfEnemy%02d" % i, front + Vector3(-5 + (i % 8) * 1.4, 0, -1 - (i / 8) * 0.8))
		e.call("hit", 6.0 + i * 2.0)
		perf_enemies.append(e)
	dn.step(DT)
	check(dn.alive_count() == 24, "24 numbers alive for the cost check")
	var frames := 240
	var t0 := Time.get_ticks_usec()
	for f in frames:
		dn.step(DT)
		if f % 40 == 39:
			for e in perf_enemies:
				e.call("hit", 3.0)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0 / float(frames)
	check(ms < 0.3, "24 animating numbers cost %.4f ms/frame (< 0.3 ms)" % ms)
	dn.clear()
	check(not dn.is_processing() and dn.alive_count() == 0, "Idle again after the cost check")

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
