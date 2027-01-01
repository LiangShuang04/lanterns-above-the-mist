extends SceneTree
## Story 011: spells hit what they are aimed at.
## godot --headless --path . --script res://tests/test_spell_aim.gd
## One standing target at 4, 8 and 12 m, level, 1 m higher and 1 m lower, every spell in data/spells.json.

var failures := 0
var caster: SpellCaster
var vfx: SpellVFX
var player: CharacterBody3D
var main: Node3D
var dummy: Node3D
var rows: Array[Dictionary] = []

const DISTANCES := [4.0, 8.0, 12.0]
const HEIGHTS := [0.0, 1.0, -1.0]
const HEIGHT_NAMES := ["level", "high", "low"]
const NEEDLE_HITS_MIN := 2
const NEEDLE_HITS_MAX := 3

const DUMMY := """
extends Node3D
var health := 500.0
var max_health := 500.0
var faction := "raider"
var state := "idle"
var hits := 0
var damage_taken := 0.0
var slowness := 0.0
var slow_time := 0.0
func _ready() -> void:
	add_to_group("enemy")
func take_hit(amount: float, from: Vector3, force := Vector3.ZERO) -> void:
	health -= amount
	damage_taken += amount
	hits += 1
func apply_slow(factor: float, duration: float) -> void:
	slowness = factor
	slow_time = duration
"""

func _initialize() -> void:
	call_deferred("_run")
	create_timer(300.0).timeout.connect(func():
		push_error("Spell aim tests timed out")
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

func wait_until(cond: Callable, max_frames := 240) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await physics_frame
	return cond.call()

func _make_script(src: String) -> GDScript:
	var sc := GDScript.new()
	sc.source_code = src
	sc.reload()
	return sc

func _run() -> void:
	var table: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/spells.json"))
	check(table is Array and table.size() == 5, "spells.json parsed (%d spells)" % (table.size() if table is Array else 0))
	if not table is Array:
		quit(1)
		return
	var scene := load("res://scenes/main.tscn") as PackedScene
	main = scene.instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	for e in get_nodes_in_group("enemy"):
		e.remove_from_group("enemy")
		e.set_physics_process(false)
		e.set_process(false)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	Game.inventory().clear()
	Game.vitals().reset()
	player = main.get_node("Player") as CharacterBody3D
	var rig = player.get_node_or_null("CameraRig")
	if rig != null:
		rig.set("yaw", 0.0)
		rig.set("pitch", deg_to_rad(20.0))
		if rig.has_method("_update_rotation"):
			rig.call("_update_rotation")
	player.global_position = Vector3(0, 0.05, 0)
	player.velocity = Vector3.ZERO
	await frames(10)
	caster = player.get_node_or_null("SpellCaster") as SpellCaster
	check(caster != null, "SpellCaster attached under the player")
	if caster == null:
		quit(1)
		return
	vfx = caster.vfx
	Game.spells().learn("hoarfrost_needles")
	Game.spells().learn("stonewake")
	Game.spells().learn("loomlight_thunder")
	dummy = Node3D.new()
	dummy.set_script(_make_script(DUMMY))
	dummy.name = "AimDummy"
	main.add_child(dummy)
	await frames(2)
	var aim := _aim_dir()
	var side := aim.cross(Vector3.UP).normalized()
	print("AIM_TABLE spell shape dist height hits damage data_damage")
	for entry in table:
		var id := str(entry.get("id", ""))
		var shape := str(entry.get("shape", ""))
		var dmg := float(entry.get("damage", 0.0))
		var rng_range := float(entry.get("range", 0.0))
		var slot: int = Game.spells().slots.find(id)
		for di in DISTANCES.size():
			var dist: float = DISTANCES[di]
			if dist > rng_range:
				continue
			for hi in HEIGHTS.size():
				var dy: float = HEIGHTS[hi]
				await _measure(id, shape, slot, dmg, aim, side, dist, dy, HEIGHT_NAMES[hi])
	print("AIM_TABLE_END")
	_evaluate(table)
	_drive_checks()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	Game.inventory().clear()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _aim_dir() -> Vector3:
	var cam := caster._camera()
	var dir := -player.global_basis.z
	if cam != null:
		dir = -cam.global_basis.z
	dir.y = 0.0
	if dir.length_squared() < 0.001:
		dir = Vector3.FORWARD
	return dir.normalized()

func _measure(id: String, shape: String, slot: int, dmg: float, aim: Vector3, side: Vector3, dist: float, dy: float, height_name: String) -> void:
	_clear_state()
	dummy.global_position = player.global_position + aim * dist + Vector3.UP * dy
	dummy.set("health", 500.0)
	dummy.set("max_health", 500.0)
	dummy.set("hits", 0)
	dummy.set("damage_taken", 0.0)
	dummy.set("slowness", 0.0)
	dummy.set("slow_time", 0.0)
	Game.vitals().reset()
	Game.spells().clear_cooldowns()
	await frames(2)
	var ok: bool = slot >= 0 and caster.cast(slot, false)
	if ok:
		await wait_until(func(): return caster._pending.is_empty(), 120)
		await wait_until(func(): return caster._projectiles.is_empty(), 240)
	await frames(2)
	var hits := int(dummy.get("hits"))
	var dealt := float(dummy.get("damage_taken"))
	print("AIM_TABLE %s %s %.0f %s %d %.2f %.2f" % [id, shape, dist, height_name, hits, dealt, dmg])
	rows.append({
		"id": id, "shape": shape, "dist": dist, "height": dy, "height_name": height_name,
		"hits": hits, "damage": dealt, "data_damage": dmg, "cast_ok": ok,
	})

func _evaluate(table: Array) -> void:
	var by_id := {}
	for e in table:
		by_id[str(e.get("id", ""))] = e
	print("AIM_SUMMARY")
	for cell in rows:
		var id := str(cell.id)
		var shape := str(cell.shape)
		var dealt: float = cell.damage
		var dmg: float = cell.data_damage
		var label := "%s %.0fm %s" % [id, cell.dist, cell.height_name]
		check(bool(cell.cast_ok), "%s: cast accepted" % label)
		check(dealt > 0.0, "%s: target takes damage (%.2f, %d hits)" % [label, dealt, int(cell.hits)])
		if shape == "fan":
			var per := dmg / float(SpellCaster.NEEDLE_COUNT)
			check(absf(dealt - float(int(cell.hits)) * per) <= 0.05, "%s: damage is %d needle(s) of %.2f (got %.2f)" % [label, int(cell.hits), per, dealt])
			if is_equal_approx(float(cell.dist), 8.0):
				check(int(cell.hits) >= NEEDLE_HITS_MIN and int(cell.hits) <= NEEDLE_HITS_MAX, "%s: %d-%d needles hit one target at 8 m (%d hits)" % [label, NEEDLE_HITS_MIN, NEEDLE_HITS_MAX, int(cell.hits)])
		else:
			check(absf(dealt - dmg) <= 0.05, "%s: total damage matches the data %.2f (got %.2f)" % [label, dmg, dealt])
	# Data keeps its intended totals: each spell's damage field is unchanged from the table.
	var expected_damage := {"cinder_sparrows": 30.0, "hoarfrost_needles": 26.0, "stonewake": 38.0, "loomlight_thunder": 30.0, "tide_bell": 24.0}
	for id in expected_damage.keys():
		var e: Dictionary = by_id.get(id, {})
		check(absf(float(e.get("damage", 0.0)) - float(expected_damage[id])) <= 0.001, "%s keeps its data damage %.0f" % [id, float(expected_damage[id])])

## Fixed-delta drive of SpellCaster._process: a slow 20 Hz frame step and a single 0.2 s hitch
## must land the same hits and damage as the real-time table (swept hit test).
func _drive_checks() -> void:
	print("AIM_STEP fixed-delta checks")
	for mode in ["slow_0.05", "hitch_0.2"]:
		var mismatches: Array[String] = []
		var needle_8_ok := true
		for cell in rows:
			var result := _drive_cell(cell, mode)
			var label := "%s %.0fm %s" % [str(cell.id), cell.dist, cell.height_name]
			if not bool(result.cast_ok) or int(result.hits) != int(cell.hits) or absf(float(result.damage) - float(cell.damage)) > 0.05:
				mismatches.append("%s: got %d hits %.2f, table %d hits %.2f" % [label, int(result.hits), float(result.damage), int(cell.hits), float(cell.damage)])
			if str(cell.shape) == "fan" and is_equal_approx(float(cell.dist), 8.0):
				if int(result.hits) < NEEDLE_HITS_MIN or int(result.hits) > NEEDLE_HITS_MAX:
					needle_8_ok = false
					mismatches.append("%s: %d hits at 8 m (need %d-%d)" % [label, int(result.hits), NEEDLE_HITS_MIN, NEEDLE_HITS_MAX])
			if mode == "hitch_0.2" and str(cell.shape) == "fan" and is_equal_approx(float(cell.dist), 8.0) and not bool(result.hitch_done):
				mismatches.append("%s: the 0.2 s hitch was never applied in flight" % label)
		check(mismatches.is_empty(), "fixed-delta %s: every spell lands the same hits/damage as the real-time table (%d cells)%s" % [mode, rows.size(), "" if mismatches.is_empty() else " — " + ", ".join(mismatches)])
		check(needle_8_ok, "fixed-delta %s: 2-3 needles still hit one target at 8 m" % mode)

func _drive_cell(cell: Dictionary, mode: String) -> Dictionary:
	_clear_state()
	caster.set_process(false)
	if vfx != null:
		vfx.set_process(false)
	var spells := Game.spells()
	if spells != null:
		spells.set_process(false)
	var aim := _aim_dir()
	dummy.global_position = player.global_position + aim * float(cell.dist) + Vector3.UP * float(cell.height)
	dummy.set("health", 500.0)
	dummy.set("max_health", 500.0)
	dummy.set("hits", 0)
	dummy.set("damage_taken", 0.0)
	dummy.set("slowness", 0.0)
	dummy.set("slow_time", 0.0)
	Game.vitals().reset()
	var slot: int = spells.slots.find(str(cell.id)) if spells != null else -1
	if spells != null:
		spells.clear_cooldowns()
	var ok: bool = slot >= 0 and caster.cast(slot, false)
	var base_dt := 0.05 if mode == "slow_0.05" else 1.0 / 60.0
	var hitch := mode == "hitch_0.2"
	var hitch_done := false
	var guard := 0
	if ok:
		while (not caster._pending.is_empty() or not caster._projectiles.is_empty()) and guard < 4000:
			var dt := base_dt
			if hitch and not hitch_done and caster._pending.is_empty() and not caster._projectiles.is_empty():
				if float(caster._projectiles[0].travel) >= 6.0:
					dt = 0.2
					hitch_done = true
			caster._process(dt)
			if vfx != null:
				vfx._process(dt)
			if spells != null and spells.has_method("_process"):
				spells.call("_process", dt)
			guard += 1
	caster.set_process(true)
	if vfx != null:
		vfx.set_process(true)
	if spells != null:
		spells.set_process(true)
	return {
		"cast_ok": ok,
		"hits": int(dummy.get("hits")),
		"damage": float(dummy.get("damage_taken")),
		"hitch_done": hitch_done,
	}

func _clear_state() -> void:
	Game.vitals().reset()
	var s := Game.spells()
	if s != null:
		s.clear_cooldowns()
	if not caster._pending.is_empty():
		caster._finish_cast()
	for p in caster._projectiles:
		if p.get("node"):
			vfx.release_projectile(p.node)
	caster._projectiles.clear()
