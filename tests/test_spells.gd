extends SceneTree
## Spell combat workstream tests: godot --headless --path . --script res://tests/test_spells.gd

var failures := 0
var caster: SpellCaster
var vfx: SpellVFX
var player: CharacterBody3D
var main: Node3D
var cast_ids: Array[String] = []
var hit_ids: Array[String] = []
var hit_targets: Array = []
var inject_slow := false
var stress_load := false
var _stress_threads: Array[Thread] = []
var _stress_stop := false
var _stress_mutex := Mutex.new()

const PERF_BUDGET_MS := 0.5
const PERF_DELTA := 1.0 / 60.0
const PERF_BATCH_STEPS := 30
const PERF_BATCHES := 12
const PERF_CAST_EVERY := 6
const STRESS_THREADS := 8
const SLOW_INJECT_SRC := """
extends Node
func _process(_delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	while Time.get_ticks_usec() - t0 < 1500:
		pass
"""

const DUMMY := """
extends Node3D
var health := 500.0
var max_health := 500.0
var faction := "raider"
var state := "idle"
var hits := 0
var damage_taken := 0.0
var last_impulse := Vector3.ZERO
var last_from := Vector3.ZERO
var slowness := 0.0
var slow_time := 0.0
func _ready() -> void:
	add_to_group("enemy")
func take_hit(amount: float, from: Vector3, force := Vector3.ZERO) -> void:
	health -= amount
	damage_taken += amount
	hits += 1
	last_impulse = force
	last_from = from
func apply_slow(factor: float, duration: float) -> void:
	slowness = factor
	slow_time = duration
"""

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Spell tests timed out")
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

func seconds(t: float) -> void:
	await create_timer(t, true).timeout
	await process_frame

func wait_until(cond: Callable, max_frames := 180) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await frames(1)
	return cond.call()

func _run() -> void:
	for a in OS.get_cmdline_user_args():
		if a == "--inject-slow":
			inject_slow = true
		elif a == "--stress":
			stress_load = true
	if inject_slow or stress_load:
		print("Test mode: inject_slow=%s stress=%s processors=%d" % [inject_slow, stress_load, OS.get_processor_count()])
	_data_checks()
	_api_checks()
	await _qi_checks()
	var scene := load("res://scenes/main.tscn") as PackedScene
	main = scene.instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	await _gameplay_checks()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	Game.inventory().clear()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

# --- data and autoload --------------------------------------------------------

func _data_checks() -> void:
	var path := "res://data/spells.json"
	check(FileAccess.file_exists(path), "data/spells.json exists")
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	check(parsed is Array and parsed.size() == 5, "spells.json has 5 spells")
	var ids := []
	var shapes := ["projectile", "fan", "line", "chain", "nova"]
	var elements := ["fire", "ice", "earth", "lightning", "water"]
	var required := ["name", "element", "shape", "qi_cost", "cooldown", "damage", "range", "cast_time", "charge_time", "charged_mult", "color", "description"]
	var fields_ok := true
	if parsed is Array:
		for entry in parsed:
			if not entry is Dictionary:
				fields_ok = false
				continue
			for k in required:
				if not entry.has(k):
					fields_ok = false
			ids.append(str(entry.get("id", "")))
			if not str(entry.get("shape", "")) in shapes or not str(entry.get("element", "")) in elements:
				fields_ok = false
			if float(entry.get("qi_cost", 0)) <= 0.0 or float(entry.get("cooldown", 0)) <= 0.0 or float(entry.get("damage", 0)) <= 0.0 or float(entry.get("range", 0)) <= 0.0 or float(entry.get("cast_time", 0)) <= 0.0 or float(entry.get("charged_mult", 0)) <= 1.0:
				fields_ok = false
			if not Color.html_is_valid(str(entry.get("color", ""))):
				fields_ok = false
	check(fields_ok, "every spell has the schema fields, valid shape/element/colour and positive tuning")
	check(ids == ["cinder_sparrows", "hoarfrost_needles", "stonewake", "loomlight_thunder", "tide_bell"], "spell ids and order match the task (%s)" % [ids])
	if parsed is Array and parsed.size() == 5:
		var by_id := {}
		for e in parsed:
			by_id[str(e.get("id", ""))] = e
		check(str(by_id.get("cinder_sparrows", {}).get("shape", "")) == "projectile" and str(by_id.get("hoarfrost_needles", {}).get("shape", "")) == "fan" and str(by_id.get("stonewake", {}).get("shape", "")) == "line" and str(by_id.get("loomlight_thunder", {}).get("shape", "")) == "chain" and str(by_id.get("tide_bell", {}).get("shape", "")) == "nova", "each spell uses its required shape")

func _api_checks() -> void:
	var s := Game.spells()
	check(s != null, "Spells autoload is reachable through Game.spells()")
	for action in ["cast", "spell_1", "spell_2", "spell_3", "spell_4", "spell_5", "spell_6"]:
		check(InputMap.has_action(action), "Input action '%s' is bound" % action)
	var cast_events := InputMap.action_get_events("cast")
	var right_mouse := false
	for ev in cast_events:
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_RIGHT:
			right_mouse = true
	check(right_mouse, "cast is bound to the right mouse button")
	var digits_ok := true
	for i in range(6):
		var found := false
		for ev in InputMap.action_get_events("spell_%d" % (i + 1)):
			if ev is InputEventKey and (ev.physical_keycode == KEY_1 + i or ev.keycode == KEY_1 + i):
				found = true
		if not found:
			digits_ok = false
	check(digits_ok, "spell_1..spell_6 are bound to keys 1-6")
	if s == null:
		return
	check(s.hotbar_slots().size() == 6, "hotbar_slots() always returns 6 entries")
	var slots: Array = s.hotbar_slots()
	var filled := 0
	for entry in slots:
		if not entry.is_empty():
			filled += 1
	check(filled == 2 and slots[2].is_empty() and slots[3].is_empty() and slots[4].is_empty() and slots[5].is_empty(), "first 2 hotbar slots are filled, slots 3-6 are empty")
	var first: Dictionary = slots[0]
	var keys_ok: bool = first.has("id") and first.has("name") and first.has("icon_color") and first.has("cooldown_left") and first.has("cooldown") and first.has("qi_cost")
	check(keys_ok and first.get("id") == "cinder_sparrows" and first.get("icon_color") is Color and first.get("icon_color") == Color.html("#ff7a2e"), "hotbar entry carries id, name, icon_color, cooldown_left, cooldown and qi_cost")
	check(s.known.size() == 2 and s.known.has("tide_bell") and s.known.has("cinder_sparrows"), "known starts with the 2 starting spells")
	var learned: bool = s.learn("cinder_sparrows")
	var learned_unknown: bool = s.learn("not_a_spell")
	check(not learned and not learned_unknown and s.known.size() == 2 and s.hotbar_slots().size() == 6, "learn() ignores known and unknown ids without growing the sticks")
	var selected_events: Array[int] = []
	var cb := func(i: int): selected_events.append(i)
	s.selected_changed.connect(cb)
	s.select(3)
	check(s.selected == 3 and selected_events == [3], "select() updates selected and emits selected_changed(index)")
	s.select(0)
	s.selected_changed.disconnect(cb)
	check(s.selected == 0, "selection can return to slot 0")

func _qi_checks() -> void:
	var v := Game.vitals()
	v.reset()
	check(is_equal_approx(v.qi, v.max_qi) and is_equal_approx(v.max_qi, 100.0), "reset() refills qi to max_qi (%.1f/%.1f)" % [v.qi, v.max_qi])
	var qi_events := []
	var cb := func(q: float, m: float): qi_events.append([q, m])
	v.qi_changed.connect(cb)
	var spent_ok := v.spend_qi(30.0)
	check(spent_ok and is_equal_approx(v.qi, 70.0), "spend_qi(30) takes qi from 100 to 70")
	check(not v.spend_qi(100.0) and is_equal_approx(v.qi, 70.0), "spend_qi refuses when qi is short and takes nothing")
	await seconds(0.5)
	var gained := v.qi - 70.0
	check(gained >= 3.0 and gained <= 5.5, "qi regenerates at ~8/s (gained %.2f in 0.5 s)" % gained)
	check(not qi_events.is_empty(), "qi_changed fires on spend and regen")
	v.qi_changed.disconnect(cb)
	v.reset()
	check(is_equal_approx(v.qi, 100.0), "reset() refills qi after spending")

# --- gameplay -----------------------------------------------------------------

func _make_script(src: String) -> GDScript:
	var sc := GDScript.new()
	sc.source_code = src
	sc.reload()
	return sc

func _make_dummy(pos: Vector3) -> Node3D:
	var dummy := Node3D.new()
	dummy.set_script(_make_script(DUMMY))
	dummy.name = "SpellDummy"
	main.add_child(dummy)
	dummy.global_position = pos
	return dummy

func _aim_dir() -> Vector3:
	var cam := caster._camera()
	var dir := -player.global_basis.z
	if cam != null:
		dir = -cam.global_basis.z
	dir.y = 0.0
	if dir.length_squared() < 0.001:
		dir = Vector3.FORWARD
	return dir.normalized()

func _ahead(dist: float, lateral := 0.0) -> Vector3:
	var dir := _aim_dir()
	var side := dir.cross(Vector3.UP).normalized()
	return player.global_position + dir * dist + side * lateral

func _clear_state() -> void:
	Game.vitals().reset()
	var s := Game.spells()
	if s != null:
		s.clear_cooldowns()
	if not caster._pending.is_empty():
		caster._finish_cast()
	if caster._projectiles.size() > 0:
		for p in caster._projectiles:
			if p.get("node"):
				vfx.release_projectile(p.node)
		caster._projectiles.clear()

func _count_nodes(node: Node) -> int:
	var total := 1
	for child in node.get_children():
		total += _count_nodes(child)
	return total

func _gameplay_checks() -> void:
	player = main.get_node("Player") as CharacterBody3D
	# Freeze the world's spawned enemies: tests only want their own dummies in the enemy group.
	for e in get_nodes_in_group("enemy"):
		e.remove_from_group("enemy")
		e.set_physics_process(false)
		e.set_process(false)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	Game.inventory().clear()
	Game.vitals().reset()
	var rig = player.get_node_or_null("CameraRig")
	if rig != null:
		rig.set("pitch", 0.0)
		if rig.has_method("_update_rotation"):
			rig.call("_update_rotation")
	player.global_position = Vector3(0, 0.05, 0)
	player.velocity = Vector3.ZERO
	await frames(4)

	caster = player.get_node_or_null("SpellCaster") as SpellCaster
	check(caster != null, "SpellCaster attached under the player by the world hook")
	if caster == null:
		return
	check(SpellCaster.attach(player) == caster and player.get_node_or_null("SpellCaster") == caster, "SpellCaster.attach is idempotent")
	vfx = caster.vfx
	check(vfx != null and vfx is SpellVFX and vfx.get_parent() == player.get_parent(), "SpellVFX is pooled with the world, outside the player subtree")
	if vfx == null:
		return
	# A fresh game knows only the two starting spells; the other three arrive by technique
	# scroll, so learn them here to exercise every spell's casting below.
	Game.spells().learn("hoarfrost_needles")
	Game.spells().learn("stonewake")
	Game.spells().learn("loomlight_thunder")
	check(vfx.pool_size("sparrow") == 12 and vfx.pool_size("needle") == 14 and vfx.pool_size("pillar") == 12 and vfx.pool_size("bolt") == 30 and vfx.pool_size("bell") == 3 and vfx.pool_size("pulse") == 24, "all visual pools are prewarmed before any cast")
	check(caster.slots.size() == 6 and caster.selected == 0 and caster.known.size() == 5 and is_equal_approx(caster.qi, 100.0) and is_equal_approx(caster.max_qi, 100.0), "SpellCaster exposes slots, selected, known, qi and max_qi")
	var hud = main.get_node_or_null("HUD")
	var hotbar_ok := false
	if hud != null:
		var hb = hud.get("hotbar")
		if hb != null:
			hotbar_ok = bool(hb.get("visible")) and bool(hb.get("has_spells")) and (hb.get("slots") as Array).size() == 6
	check(InputMap.has_action("cast") and _has_pad_event("cast") and Game.spells() != null and hotbar_ok, "HUD shows the 6-slot hotbar with the Spells autoload and cast input (D-pad Left pad default) present")
	var qi_events := []
	var qcb := func(q: float, m: float): qi_events.append([q, m])
	caster.qi_changed.connect(qcb)
	var slot_events: Array[int] = []
	var scb := func(i: int): slot_events.append(i)
	caster.slot_changed.connect(scb)
	caster.cast_started.connect(func(id: String): cast_ids.append(id))
	caster.spell_hit.connect(func(target: Node, _point: Vector3, id: String):
		hit_ids.append(id)
		hit_targets.append(target)
	)

	# --- cast timing, qi cost, cooldown and fallback animation ---
	var dummy := _make_dummy(_ahead(6.0))
	_clear_state()
	var cam := caster._camera()
	var cam_basis := cam.global_basis if cam else Basis.IDENTITY
	var qi_before := Game.vitals().qi
	var started_ok := caster.cast(0)
	check(started_ok, "cast(0) accepts Cinder Sparrows")
	check(is_equal_approx(Game.vitals().qi, qi_before - 12.0), "cast spends the spell's qi_cost (%.1f -> %.1f)" % [qi_before, Game.vitals().qi])
	check(caster.cooldown_left(0) > 1.0 and caster.cooldown_left(0) <= 1.2 + 0.01, "cast starts the slot cooldown (%.2f s)" % caster.cooldown_left(0))
	check(Game.spells().hotbar_slots()[0].get("cooldown_left", 0.0) > 0.0, "hotbar_slots() reports the running cooldown")
	var qi_mid := Game.vitals().qi
	check(not caster.cast(0) and is_equal_approx(Game.vitals().qi, qi_mid), "a second cast during cooldown is refused and spends no qi")
	check(caster.selected == 0, "SpellCaster.selected mirrors Spells.selected")
	Game.spells().select(1)
	check(caster.selected == 1 and slot_events.size() >= 1 and slot_events.back() == 1, "slot_changed follows selection changes")
	Game.spells().select(0)
	check(qi_events.size() >= 1, "caster relays qi_changed from Vitals")

	# --- Cinder Sparrows: 3 homing birds hit the dummy, no camera shake ---
	var hit_before := hit_ids.size()
	var saw_hit := await wait_until(func(): return dummy.hits >= 1 or hit_ids.size() > hit_before, 160)
	check(saw_hit and dummy.damage_taken > 0.0, "Cinder Sparrows damage the dummy (%.1f)" % dummy.damage_taken)
	check("cinder_sparrows" in cast_ids and hit_ids.size() > hit_before and hit_ids.back() == "cinder_sparrows" and hit_targets.back() == dummy, "cast_started and spell_hit(target, point, id) fire for Cinder Sparrows")
	check(cam == null or cam.global_basis.is_equal_approx(cam_basis) or cam.global_basis.get_rotation_quaternion().angle_to(cam_basis.get_rotation_quaternion()) < 0.0005, "casting does not move or shake the camera")
	await frames(2)
	check(caster.cooldown_left(0) > 0.0, "cooldown keeps ticking after the hit")
	# cooldown expiry lets the slot cast again
	await seconds(1.35)
	check(caster.cooldown_left(0) == 0.0, "cooldown_left reaches 0 after the cooldown elapses")
	Game.vitals().reset()
	check(caster.cast(0), "slot can cast again once the cooldown ends")
	await frames(2)
	_clear_state()
	dummy.remove_from_group("enemy")
	dummy.queue_free()
	await frames(2)

	# --- Hoarfrost Needles: fan hits and slows ---
	dummy = _make_dummy(_ahead(6.0))
	_clear_state()
	var hit_mark := hit_ids.size()
	var needle_ok := caster.cast(2)
	check(needle_ok, "cast(2) accepts Hoarfrost Needles")
	var needle_hit := await wait_until(func(): return dummy.hits >= 1 or hit_ids.size() > hit_mark, 160)
	check(needle_hit and dummy.damage_taken > 0.0, "Hoarfrost Needles damage the dummy (%.1f)" % dummy.damage_taken)
	check(dummy.slowness > 0.0 and dummy.slow_time > 0.0, "Hoarfrost Needles slow the target (factor %.2f for %.1f s)" % [dummy.slowness, dummy.slow_time])
	check(hit_ids.size() > hit_mark and hit_ids.back() == "hoarfrost_needles", "spell_hit carries hoarfrost_needles")
	dummy.remove_from_group("enemy")
	dummy.queue_free()
	await frames(2)

	# --- Stonewake: line hit with knockback ---
	dummy = _make_dummy(_ahead(5.0))
	_clear_state()
	hit_mark = hit_ids.size()
	check(caster.cast(3), "cast(3) accepts Stonewake")
	var stone_hit := await wait_until(func(): return dummy.hits >= 1 or hit_ids.size() > hit_mark, 160)
	check(stone_hit and dummy.damage_taken > 0.0, "Stonewake damages the dummy (%.1f)" % dummy.damage_taken)
	var away := _aim_dir()
	check(dummy.last_impulse.length() >= 5.0 and Vector3(dummy.last_impulse.x, 0, dummy.last_impulse.z).normalized().dot(away) > 0.5, "Stonewake knocks the target along the line (impulse %.1f m/s)" % dummy.last_impulse.length())
	check(hit_ids.size() > hit_mark and hit_ids.back() == "stonewake", "spell_hit carries stonewake")
	dummy.remove_from_group("enemy")
	dummy.queue_free()
	await frames(2)

	# --- Loomlight Thunder: chains to 3 targets ---
	var d0 := _make_dummy(_ahead(6.0))
	var d1 := _make_dummy(_ahead(6.0, 2.2))
	var d2 := _make_dummy(_ahead(6.0, -2.2))
	_clear_state()
	hit_mark = hit_ids.size()
	var targets_before := hit_targets.size()
	check(caster.cast(4), "cast(4) accepts Loomlight Thunder")
	var chain_hit := await wait_until(func(): return (d0.hits >= 1 and d1.hits >= 1 and d2.hits >= 1) or hit_targets.size() >= targets_before + 3, 160)
	check(chain_hit, "Loomlight Thunder chains across three targets (%d, %d, %d hits)" % [d0.hits, d1.hits, d2.hits])
	check(d0.damage_taken > 0.0 and d1.damage_taken > 0.0 and d2.damage_taken > 0.0, "every chained target took damage")
	var chained := hit_targets.slice(targets_before)
	check(chained.size() >= 3 and chained.has(d0) and chained.has(d1) and chained.has(d2) and hit_ids.slice(hit_mark).all(func(id): return id == "loomlight_thunder"), "spell_hit reports each chained target with loomlight_thunder (%d hits)" % chained.size())
	for d in [d0, d1, d2]:
		d.remove_from_group("enemy")
		d.queue_free()
	await frames(2)

	# --- Tide Bell: nova damage, pushback and the 2 s damage ward ---
	dummy = _make_dummy(_ahead(3.0))
	_clear_state()
	hit_mark = hit_ids.size()
	check(caster.cast(1), "cast(1) accepts Tide Bell")
	var bell_hit := await wait_until(func(): return dummy.hits >= 1 or hit_ids.size() > hit_mark, 160)
	check(bell_hit and dummy.damage_taken > 0.0, "Tide Bell damages the nearby dummy (%.1f)" % dummy.damage_taken)
	var outward := dummy.global_position - player.global_position
	outward.y = 0.0
	check(dummy.last_impulse.length() >= 5.0 and Vector3(dummy.last_impulse.x, 0, dummy.last_impulse.z).normalized().dot(outward.normalized()) > 0.5, "Tide Bell pushes the target away from the caster (impulse %.1f m/s)" % dummy.last_impulse.length())
	check(hit_ids.size() > hit_mark and hit_ids.back() == "tide_bell", "spell_hit carries tide_bell")
	check(caster.ward_left() > 0.0, "Tide Bell raises the ward for 2 s (%.2f s left)" % caster.ward_left())
	Game.vitals().reset()
	Game.vitals().health = 100.0
	var taken := Game.vitals().damage(20.0)
	check(is_equal_approx(taken, 20.0) and absf(Game.vitals().health - 90.0) <= 1.0, "Tide Bell ward halves incoming damage to the player (20 -> %.1f health)" % Game.vitals().health)
	Game.vitals().reset()
	Game.vitals().health = 5.0
	Game.vitals().damage(20.0)
	check(Game.vitals().dead and Game.vitals().health <= 0.0, "Tide Bell ward does not heal back a lethal hit")
	Game.vitals().reset()
	dummy.remove_from_group("enemy")
	dummy.queue_free()
	await frames(2)

	# --- charged cast multiplies damage ---
	dummy = _make_dummy(_ahead(5.0))
	_clear_state()
	check(caster.cast(0, true), "charged cast(0, true) is accepted")
	var charged_hit := await wait_until(func(): return dummy.hits >= 3 or dummy.damage_taken > 35.0, 200)
	check(charged_hit and dummy.damage_taken > 30.0, "charged Cinder Sparrows deal more than the base 30 damage (%.1f)" % dummy.damage_taken)
	dummy.remove_from_group("enemy")
	dummy.queue_free()
	await frames(2)

	# --- Amendment 5: projectiles spawn at the hand, fly along aim, birds/narrow trail ---
	var aim := _aim_dir()
	var sparrow_sample: Node3D = vfx._pools["sparrow"][0]
	var bird_mesh: MeshInstance3D = null
	for ch in sparrow_sample.get_children():
		if ch is MeshInstance3D:
			bird_mesh = ch
	var bird_box: AABB = bird_mesh.mesh.get_aabb() if bird_mesh and bird_mesh.mesh else AABB()
	var sparrow_trail: Trail3D = sparrow_sample.get_meta("trail")
	check(absf(bird_box.size.x - 0.72) <= 0.12 and sparrow_trail != null and sparrow_trail.width <= 0.15, "sparrow is a ~0.7 m wingspan bird with a narrow flame trail (span %.2f m, trail %.2f m)" % [bird_box.size.x, sparrow_trail.width if sparrow_trail else 0.0])
	var needle_sample: Node3D = vfx._pools["needle"][0]
	var needle_mesh: MeshInstance3D = null
	for ch in needle_sample.get_children():
		if ch is MeshInstance3D:
			needle_mesh = ch
	var needle_box: AABB = needle_mesh.mesh.get_aabb() if needle_mesh and needle_mesh.mesh else AABB()
	var needle_trail: Trail3D = needle_sample.get_meta("trail")
	check(absf(needle_box.size.z - 0.6) <= 0.08 and absf(needle_box.size.x - 0.08) <= 0.03 and SpellCaster.NEEDLE_SPEED <= 18.5 and needle_trail != null and needle_trail.width <= 0.18, "needle is ~0.6 x 0.08 m, speed %.1f m/s, with a frost trail" % SpellCaster.NEEDLE_SPEED)
	_clear_state()
	check(caster.cast(0), "Cinder Sparrows cast for the aim/hand probe")
	await wait_until(func(): return caster._pending.is_empty(), 120)
	var hand_release := caster._hand_position()
	await frames(1)
	var launched := caster._projectiles.size()
	var spawn_err := INF
	if launched > 0:
		spawn_err = (caster._projectiles[0].pos as Vector3).distance_to(hand_release)
	check(launched == 3 and spawn_err <= 0.65, "3 sparrows spawn at the casting hand (error %.2f m)" % spawn_err)
	await seconds(0.3)
	var active_now := caster._projectiles.size()
	var all_ahead := active_now == 3
	var max_lateral := 0.0
	var all_visible := true
	for p in caster._projectiles:
		var pos: Vector3 = p.pos
		var rel := pos - player.global_position
		var along := rel.dot(aim)
		var lateral := (rel - aim * along).length()
		max_lateral = maxf(max_lateral, lateral)
		if along <= 1.5:
			all_ahead = false
		var pnode: Node3D = p.node
		if pnode == null or not pnode.visible:
			all_visible = false
	check(all_ahead and max_lateral < 2.2 and all_visible, "projectiles are ahead of the player along aim 0.3 s after release (lateral %.2f m)" % max_lateral)
	await seconds(0.3)
	var life_ok := caster._projectiles.size() == 3 and caster._projectiles.all(func(p): return p.node != null and p.node.visible and float(p.life) >= 0.5)
	check(life_ok, "sparrows stay visible for at least 0.5 s (life %.2f s)" % (float(caster._projectiles[0].life) if caster._projectiles.size() > 0 else 0.0))
	_cleanup_effects()
	await frames(2)

	# --- Amendment 5: no-target thunder strikes the ground, jagged with 8+ kinks ---
	_clear_state()
	Game.vitals().reset()
	var thunder_slot: int = Game.spells().slots.find("loomlight_thunder")
	var thunder_ok := thunder_slot >= 0 and caster.cast(thunder_slot)
	await wait_until(func(): return caster._pending.is_empty(), 120)
	await frames(1)
	var segs: Array = vfx.bolt_segments()
	var endpoints: Array[Vector3] = []
	var unique := {}
	for seg in segs:
		for pt_v in seg:
			var pt: Vector3 = pt_v
			endpoints.append(pt)
			unique[Vector3i(roundi(pt.x * 20.0), roundi(pt.y * 20.0), roundi(pt.z * 20.0))] = true
	var origin_pt := player.global_position + Vector3.UP * 1.25
	var expected_ground := Vector3(player.global_position.x, player.global_position.y + 0.05, player.global_position.z) + aim * 9.0
	var max_dev := 0.0
	var min_ground_err := INF
	var max_end_y := -INF
	for pt in endpoints:
		var ab := expected_ground - origin_pt
		var t := clampf((pt - origin_pt).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
		var perp := (pt - (origin_pt + ab * t)).length()
		max_dev = maxf(max_dev, perp)
		min_ground_err = minf(min_ground_err, pt.distance_to(expected_ground))
		max_end_y = maxf(max_end_y, pt.y)
	check(thunder_ok and segs.size() >= 10 and unique.size() >= 9, "no-target lightning is jagged with 8+ kinks (%d segments, %d points)" % [segs.size(), unique.size()])
	check(max_dev >= 0.25, "lightning vertices deviate from the straight line (max %.2f m off axis)" % max_dev)
	check(min_ground_err <= 0.6 and max_end_y <= player.global_position.y + 3.0, "no-target lightning ends on the ground at the aim point, never the sky (ground error %.2f m, max y %.2f)" % [min_ground_err, max_end_y - player.global_position.y])
	check(vfx.active_count("pulse") > 0, "no-target lightning creates a ground impact burst")
	_cleanup_effects()
	await frames(2)

	# --- Amendment 6: homing only in front; opposite-facing player still casts along camera ---
	_clear_state()
	await frames(2)
	var pulse_sample: Node3D = vfx._pools["pulse"][0]
	var flare_mesh: MeshInstance3D = null
	for ch in pulse_sample.get_children():
		if ch is MeshInstance3D:
			flare_mesh = ch
	var flare_mat := flare_mesh.material_override as StandardMaterial3D if flare_mesh else null
	check(flare_mat != null and flare_mat.billboard_mode == BaseMaterial3D.BILLBOARD_ENABLED and flare_mat.blend_mode == BaseMaterial3D.BLEND_MODE_ADD and flare_mat.albedo_texture != null, "cast flare is a camera billboard soft additive glow (never a dark edge-on stick)")
	var rig6 = player.get_node_or_null("CameraRig")
	var yaw6 := deg_to_rad(120.0)
	if rig6 != null:
		rig6.set("yaw", yaw6)
		rig6.set("pitch", 0.0)
		rig6.call("_update_rotation")
	var model6 = player.get_node_or_null("Model")
	if model6 != null:
		model6.rotation.y = yaw6 + PI
	await frames(5)
	var cam6 := caster._camera()
	var cam_fwd := -cam6.global_basis.z
	cam_fwd.y = 0.0
	cam_fwd = cam_fwd.normalized()
	var side6 := cam_fwd.cross(Vector3.UP).normalized()
	var behind_dummy := _make_dummy(player.global_position - cam_fwd * 5.0 - side6 * 2.0)
	var far_behind := _make_dummy(player.global_position - cam_fwd * 10.0)
	_clear_state()
	var opposite_cast := caster.cast(0)
	check(opposite_cast and (player.has_method("play_cast") or player.state != "attack"), "cast with player facing away uses the cast timer, not a melee attack swing")
	await wait_until(func(): return caster._pending.is_empty(), 120)
	await frames(1)
	await seconds(0.3)
	var all_cam_forward := caster._projectiles.size() == 3
	for p in caster._projectiles:
		var pos6: Vector3 = p.pos
		if (pos6 - player.global_position).dot(cam_fwd) <= 0.0:
			all_cam_forward = false
	check(all_cam_forward, "with the player facing opposite the camera, every sparrow offset dot camera forward is > 0 after 0.3 s")
	check(behind_dummy.hits == 0 and far_behind.hits == 0, "homing ignores enemies behind the player/camera")
	_cleanup_effects()
	behind_dummy.remove_from_group("enemy")
	behind_dummy.queue_free()
	far_behind.remove_from_group("enemy")
	far_behind.queue_free()
	if rig6 != null:
		rig6.set("yaw", 0.0)
		rig6.set("pitch", 0.0)
		rig6.call("_update_rotation")
	if model6 != null:
		model6.rotation.y = 0.0
	await frames(4)

	# --- Amendment 8: LT is the technique modifier (LT + A/B/X/Y/LB/RB = spells 1..6) ---
	await _gamepad_modifier_checks()
	await _cast_guard_checks()
	_flight_meditation_checks()

	# --- pools do not grow over 30 casts, and casting creates no nodes ---
	var caster_nodes_before := _count_nodes(caster)
	var main_nodes_before := _count_nodes(main)
	var pool_sizes_before := [vfx.pool_size("sparrow"), vfx.pool_size("needle"), vfx.pool_size("pillar"), vfx.pool_size("bolt"), vfx.pool_size("bell"), vfx.pool_size("pulse")]
	for i in 30:
		Game.vitals().reset()
		Game.spells().clear_cooldowns()
		if not caster._pending.is_empty():
			caster._finish_cast()
		caster.cast(i % 5, i % 3 == 0)
		await frames(1)
		if not caster._pending.is_empty():
			caster._finish_cast()
		await frames(1)
	var caster_nodes_after := _count_nodes(caster)
	var main_nodes_after := _count_nodes(main)
	var pool_sizes_after := [vfx.pool_size("sparrow"), vfx.pool_size("needle"), vfx.pool_size("pillar"), vfx.pool_size("bolt"), vfx.pool_size("bell"), vfx.pool_size("pulse")]
	check(caster_nodes_after == caster_nodes_before, "30 casts create no nodes under SpellCaster (%d -> %d)" % [caster_nodes_before, caster_nodes_after])
	check(main_nodes_after == main_nodes_before, "30 casts create no nodes in the scene (%d -> %d)" % [main_nodes_before, main_nodes_after])
	check(pool_sizes_after == pool_sizes_before, "pool sizes stay fixed after 30 casts (%s)" % [pool_sizes_after])

	await _cast_glow_checks()

	# --- performance: <= 0.5 ms per frame (AC-1..AC-4) ---
	# Times the spell system's own per-frame work directly: SpellCaster._process
	# and SpellVFX._process (plus the --inject-slow injector when it is on) are
	# driven manually in a tight loop with the same sustained workload as before
	# (a cast of all 5 spells every 6 frames, effects kept in flight). No engine
	# frame or physics step runs inside the loop, so machine load cannot leak
	# into the samples, and the minimum over sub-batches rejects the odd OS
	# preemption. The budget stays 0.5 ms per frame.
	_cleanup_effects()
	await frames(30)
	var injector: Node = null
	if inject_slow:
		injector = Node.new()
		injector.name = "SlowSpellInjectorTest"
		injector.set_script(_make_script(SLOW_INJECT_SRC))
		player.add_child(injector)
	if stress_load:
		_start_stress()
	var cost := _measure_spell_work(injector)
	if stress_load:
		_stop_stress()
	if injector != null:
		injector.queue_free()
	print("Spell overhead: %.3f ms/frame of spell-system work (min of %d batches x %d manual _process steps, cast every %d steps)" % [cost, PERF_BATCHES, PERF_BATCH_STEPS, PERF_CAST_EVERY])
	check(cost <= PERF_BUDGET_MS, "spells add <= 0.5 ms per frame (%.3f ms, direct timing of SpellCaster/SpellVFX _process)" % cost)
	_cleanup_effects()
	caster.qi_changed.disconnect(qcb)
	caster.slot_changed.disconnect(scb)

func _has_pad_event(action: String) -> bool:
	if not InputMap.has_action(action):
		return false
	for ev in InputMap.action_get_events(action):
		if ev is InputEventJoypadButton or ev is InputEventJoypadMotion:
			return true
	return false

func _has_pad_button(action: String, button: int) -> bool:
	if not InputMap.has_action(action):
		return false
	for ev in InputMap.action_get_events(action):
		if ev is InputEventJoypadButton and (ev as InputEventJoypadButton).button_index == button:
			return true
	return false

func _send_event(ev: InputEvent) -> void:
	Input.parse_input_event(ev)
	Input.flush_buffered_events()
	await frames(1)

func _lt_event(value: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.axis = JOY_AXIS_TRIGGER_LEFT
	e.axis_value = value
	return e

func _pad_button_event(button: int, pressed: bool) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = button
	e.pressed = pressed
	return e

func _gamepad_modifier_checks() -> void:
	var death = main.get_node_or_null("DeathScreen")
	if death is CanvasLayer and (death as CanvasLayer).visible:
		(death as CanvasLayer).visible = false
	var focus_now := root.gui_get_focus_owner()
	if focus_now != null:
		focus_now.release_focus()
	await frames(1)
	check(_has_pad_event("cast") and InputMap.action_get_events("cast").any(func(ev): return ev is InputEventJoypadButton and (ev as InputEventJoypadButton).button_index == JOY_BUTTON_DPAD_LEFT), "cast has a real pad default (D-pad Left)")
	var sword_pad_ok := _has_pad_event("sword_art") and not InputMap.action_get_events("sword_art").any(func(ev): return ev is InputEventJoypadMotion and (ev as InputEventJoypadMotion).axis == JOY_AXIS_TRIGGER_LEFT)
	check(sword_pad_ok, "sword_art is on a free pad button, not the LT modifier")
	var t_key := InputMap.action_get_events("sword_art").any(func(ev): return ev is InputEventKey and int((ev as InputEventKey).physical_keycode) == KEY_T)
	check(t_key, "sword_art keyboard binding is T (meditate owns Q)")
	var clash: Array = []
	var left_clash: Array = []
	for a in InputMap.get_actions():
		var an := str(a)
		if not an.begins_with("ui_") and an != "cast":
			for ev in InputMap.action_get_events(a):
				if ev is InputEventJoypadButton and (ev as InputEventJoypadButton).button_index == JOY_BUTTON_DPAD_LEFT:
					left_clash.append(an)
		if an.begins_with("ui_") or an == "sword_art":
			continue
		for ev in InputMap.action_get_events(a):
			if ev is InputEventKey and int((ev as InputEventKey).physical_keycode) == KEY_T:
				clash.append(an + ":T")
			elif ev is InputEventJoypadButton and (ev as InputEventJoypadButton).button_index == JOY_BUTTON_DPAD_RIGHT:
				clash.append(an + ":D-Pad Right")
	check(clash.is_empty(), "no other in-game action uses T or D-pad Right, including runtime pad defaults (%s)" % str(clash))
	check(left_clash.is_empty(), "no other in-game action uses D-pad Left, including runtime pad defaults (%s)" % str(left_clash))
	var buttons := [JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y, JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER]
	var actions := ["jump", "dodge", "interact", "inventory", "ragdoll", "attack"]
	var expect_ids := ["cinder_sparrows", "tide_bell", "hoarfrost_needles", "stonewake", "loomlight_thunder"]
	var slot5_before: String = Game.spells().slots[5]
	Game.spells().slots[5] = "cinder_sparrows"
	var suppress_ok := true
	var restore_ok := true
	for idx in 6:
		_clear_state()
		if not _has_pad_button(actions[idx], buttons[idx]):
			restore_ok = false
		await _send_event(_lt_event(1.0))
		if not caster.lt_modifier_active() or _has_pad_button(actions[idx], buttons[idx]):
			suppress_ok = false
		await _send_event(_pad_button_event(buttons[idx], true))
		var expected: String = expect_ids[idx] if idx < 5 else "cinder_sparrows"
		var cast_ok: bool = Game.spells().selected == idx and not caster._pending.is_empty() and str(caster._pending.get("id", "")) == expected
		check(cast_ok and not Input.is_action_pressed(actions[idx]), "LT + %s casts spell %d (%s) and suppresses %s" % [actions[idx], idx + 1, expected, actions[idx]])
		await _send_event(_pad_button_event(buttons[idx], false))
		await _send_event(_lt_event(0.0))
		if not _has_pad_button(actions[idx], buttons[idx]):
			restore_ok = false
		_clear_state()
	check(suppress_ok, "LT modifier pulls A/B/X/Y/LB/RB out of their normal actions while held")
	check(restore_ok, "normal pad actions come back when LT is released")
	Game.spells().slots[5] = slot5_before

func _lt_a_casts() -> bool:
	_clear_state()
	var before := cast_ids.size()
	await _send_event(_lt_event(1.0))
	await _send_event(_pad_button_event(JOY_BUTTON_A, true))
	await _send_event(_pad_button_event(JOY_BUTTON_A, false))
	await _send_event(_lt_event(0.0))
	var did := cast_ids.size() > before or not caster._pending.is_empty()
	_clear_state()
	return did

func _cast_guard_checks() -> void:
	var ctl := Control.new()
	ctl.focus_mode = Control.FOCUS_ALL
	main.add_child(ctl)
	await frames(1)
	ctl.grab_focus()
	await frames(1)
	check(root.gui_get_focus_owner() == ctl and not await _lt_a_casts(), "LT technique cast is blocked while a UI control has focus")
	ctl.release_focus()
	ctl.queue_free()
	await frames(1)
	var screen := CanvasLayer.new()
	screen.name = "GuardTestMenu"
	main.add_child(screen)
	screen.add_to_group("ui_screen")
	screen.visible = true
	await frames(1)
	check(not await _lt_a_casts(), "LT technique cast is blocked while a menu/UI screen is open")
	screen.queue_free()
	await frames(1)
	var dlg_script := _make_script("extends CanvasLayer\nfunc is_open() -> bool:\n\treturn true")
	var dlg := CanvasLayer.new()
	dlg.set_script(dlg_script)
	main.add_child(dlg)
	dlg.add_to_group("dialogue_ui")
	dlg.visible = true
	await frames(1)
	check(not await _lt_a_casts(), "LT technique cast is blocked while dialogue is open")
	dlg.queue_free()
	await frames(1)
	var shop_script := _make_script("extends CanvasLayer\nfunc is_open() -> bool:\n\treturn true")
	var shop := CanvasLayer.new()
	shop.set_script(shop_script)
	main.add_child(shop)
	shop.add_to_group("shop_ui")
	shop.visible = true
	await frames(1)
	check(not await _lt_a_casts(), "LT technique cast is blocked while a shop is open")
	shop.queue_free()
	await frames(1)
	var cin = main.find_child("Cinematics", true, false)
	if cin == null:
		cin = root.find_child("Cinematics", true, false)
	check(cin != null, "Cinematics node exists for the cast guard")
	if cin != null:
		var prev_phase := str(cin.get("phase"))
		cin.set("phase", "opening")
		var blocked := CastGuard.blocked(caster)
		caster.call("_technique_cast", 0)
		check(blocked and caster._pending.is_empty(), "LT technique cast is blocked during a cinematic")
		cin.set("phase", prev_phase)

func _flight_meditation_checks() -> void:
	_clear_state()
	var v := Game.vitals()
	var qi_med := v.qi
	player.call("set_meditating", true)
	var med_state := str(player.get("state"))
	var med_cast := caster.cast(0)
	check(med_state == "meditate" and not med_cast and str(player.get("state")) == "meditate" and is_equal_approx(v.qi, qi_med) and caster._pending.is_empty(), "casting while meditating is refused; meditation and qi stay intact")
	player.call("set_meditating", false)
	_clear_state()
	var flight = player.get_node_or_null("SwordFlight")
	check(flight != null, "SwordFlight is attached to the player")
	if flight != null:
		var qi_fly := v.qi
		flight.call("mount")
		var fly_cast := caster.cast(0)
		check(str(player.get("state")) == "fly" and bool(flight.get("active")) and not fly_cast and is_equal_approx(v.qi, qi_fly) and caster._pending.is_empty(), "casting while flying is refused; flight and qi stay intact")
		if flight.has_method("dismount"):
			flight.call("dismount", "test")
	_clear_state()

func _cast_glow_checks() -> void:
	await wait_until(func(): return str(player.get("state")) != "cast", 120)
	_clear_state()
	await frames(3)
	Game.vitals().reset()
	Game.spells().clear_cooldowns()
	var inv2 := Game.inventory()
	var added := inv2.add("rusty_rapier", 1)
	var wi := inv2.slots.find_custom(func(s): return s.get("id") == "rusty_rapier")
	if wi >= 0:
		inv2.equip(wi)
	await frames(3)
	var wp := player.find_child("EquippedWeapon", true, false) as Node3D
	var grip: Node3D = wp.get_parent() as Node3D if wp != null and wp.get_parent() is Node3D else (player.call("get_hand", "right") as Node3D)
	check(grip != null and grip.name == "PalmGrip", "the held weapon hangs from the right PalmGrip node")
	var feet_y: float = player.global_position.y
	var seen := false
	var max_dist := 0.0
	var min_h := INF
	var max_h := -INF
	var max_scale := 0.0
	var started := caster.cast(0)
	if started:
		for i in 30:
			await physics_frame
			await process_frame
			var glow: MeshInstance3D = vfx.get("_cast_glow")
			if glow != null and glow.visible:
				seen = true
				if grip != null and is_instance_valid(grip):
					max_dist = maxf(max_dist, glow.global_position.distance_to(grip.global_position))
				min_h = minf(min_h, glow.global_position.y - feet_y)
				max_h = maxf(max_h, glow.global_position.y - feet_y)
				max_scale = maxf(max_scale, glow.scale.x)
	check(started and seen, "a real SpellCaster cast shows the cast glow")
	check(max_dist <= 0.15, "cast glow stays on the held weapon's PalmGrip node (max %.2f m)" % max_dist)
	check(min_h > 1.0, "cast glow is always higher than 1.0 m above the feet (%.2f-%.2f m)" % [min_h, max_h])
	check(max_scale >= 0.3 and max_scale <= 0.35, "cast glow grows to a bright core for 3 m viewing (max %.2f m)" % max_scale)
	await wait_until(func(): return caster._pending.is_empty(), 120)
	await seconds(0.25)
	var glow_after: MeshInstance3D = vfx.get("_cast_glow")
	check(glow_after != null and not glow_after.visible and glow_after.get_parent() == vfx, "cast glow hides within 0.15 s of release and returns to SpellVFX")
	_cleanup_effects()
	if added > 0:
		inv2.unequip("weapon")
		inv2.remove("rusty_rapier", added)
	await frames(2)

func _cleanup_effects() -> void:
	if caster == null:
		return
	if not caster._pending.is_empty():
		caster._finish_cast()
	for p in caster._projectiles:
		if p.get("node"):
			vfx.release_projectile(p.node)
	caster._projectiles.clear()

func _measure_spell_work(injector: Node) -> float:
	caster.set_process(false)
	vfx.set_process(false)
	var spells := Game.spells()
	if spells != null:
		spells.set_process(false)
	if injector != null:
		injector.set_process(false)
	var best := INF
	var step := 0
	for batch in PERF_BATCHES:
		var t0 := Time.get_ticks_usec()
		for i in PERF_BATCH_STEPS:
			if i % PERF_CAST_EVERY == 0:
				_cleanup_effects()
				Game.vitals().reset()
				Game.spells().clear_cooldowns()
				caster.cast((step / PERF_CAST_EVERY) % 5, false)
				caster._finish_cast()
			caster._process(PERF_DELTA)
			vfx._process(PERF_DELTA)
			if spells != null and spells.has_method("_process"):
				spells.call("_process", PERF_DELTA)
			if injector != null:
				injector._process(PERF_DELTA)
			step += 1
		best = minf(best, float(Time.get_ticks_usec() - t0) / 1000.0 / float(PERF_BATCH_STEPS))
	caster.set_process(true)
	vfx.set_process(true)
	if spells != null:
		spells.set_process(true)
	return best

func _start_stress() -> void:
	_stress_stop = false
	print("Stress: %d busy threads on %d processors" % [STRESS_THREADS, OS.get_processor_count()])
	for i in STRESS_THREADS:
		var th := Thread.new()
		_stress_threads.append(th)
		th.start(_stress_loop)

func _stress_loop(_user_data: Variant = null, _param: Variant = null) -> void:
	var x := 1.0
	var n := 0
	while true:
		for j in 4096:
			x = x * 1.0000001 + 0.5
		n += 1
		if (n & 15) == 0:
			_stress_mutex.lock()
			var stop := _stress_stop
			_stress_mutex.unlock()
			if stop:
				break

func _stop_stress() -> void:
	_stress_mutex.lock()
	_stress_stop = true
	_stress_mutex.unlock()
	for th in _stress_threads:
		if th.is_started():
			th.wait_to_finish()
	_stress_threads.clear()
