extends SceneTree
## Spirit Sense tests: godot --headless --path . --script res://tests/test_map_sense.gd
## Runs against the real autoloads and the real world. Uses its own user://map_sense_test.cfg
## for the fast-travel arrays and deletes it afterwards.

const TEST_CFG := "user://map_sense_test.cfg"

class FakeQi extends Node:
	var qi := 25.0
	func spend_qi(cost: float) -> bool:
		if qi + 0.0001 < cost:
			return false
		qi -= cost
		return true

class SpendOnly extends Node:
	var spent := 0.0
	func spend(cost: float) -> bool:
		spent += cost
		return true

class FakeFoe extends Node3D:
	var state := "idle"
	var health := 10.0
	var elite := {}

var failures := 0

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(90.0).timeout.connect(func():
		push_error("map sense test suite timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

## Steps SpiritSense with a fixed delta (its own _process is turned off in the test), so
## ripple, glow, mark and cooldown checks never depend on wall-clock time.
func _advance(sense: SpiritSense, seconds: float, dt := 0.05) -> void:
	var t := 0.0
	while t < seconds - 0.000001:
		var d := minf(dt, seconds - t)
		sense.step(d)
		t += d

func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	Input.parse_input_event(e)
	var up := e.duplicate() as InputEventKey
	up.pressed = false
	Input.parse_input_event(up)

func _rm(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _sense_marks(data: MapData) -> Array:
	return data.extra.filter(func(m): return MapData.is_sense_type(m.type))

func _run() -> void:
	root.size = Vector2i(1280, 720)
	_rm(TEST_CFG)
	FastTravel.default_cfg_path = TEST_CFG
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(8)
	var sense := main.get_node_or_null("SpiritSense") as SpiritSense
	var data := main.get_node_or_null("MapData") as MapData
	var mini := main.get_node_or_null("Minimap") as Minimap
	var full := main.get_node_or_null("WorldMap") as WorldMap
	var player := main.get_node("Player") as CharacterBody3D
	var terrain := main.get_node("Terrain") as Terrain3D
	check(sense != null and data != null and mini != null and full != null and terrain != null, "SpiritSense, map data, minimap, full map and terrain are in the world")
	if sense == null or data == null or mini == null or full == null or terrain == null:
		quit(1)
		return
	# Keep the character safe from wandering beasts while the checks run.
	if "invulnerable" in player:
		player.set("invulnerable", true)
	Game.vitals().reset()
	# Deterministic clock: the test drives SpiritSense.step() with a fixed delta instead.
	sense.set_process(false)

	# --- constants and interfaces
	check(SpiritSense.RANGE == 35.0 and SpiritSense.RIPPLE_TIME == 1.2 and SpiritSense.GLOW_TIME == 8.0 and SpiritSense.MARK_TIME == 60.0 and SpiritSense.COOLDOWN == 12.0, "range 35 m, ripple 1.2 s, glow 8 s, mark 60 s, cooldown 12 s")
	check(sense.glow_pool_size() == 32 and SpiritSense.MAX_GLOWS == 32, "glow pool is capped at 32 nodes (%d)" % sense.glow_pool_size())

	# --- input action: spirit_sense exists, on V, no clash with another action
	check(InputMap.has_action("spirit_sense"), "the spirit_sense input action exists")
	var on_v := false
	for ev in InputMap.action_get_events("spirit_sense"):
		if ev is InputEventKey and (ev.physical_keycode == KEY_V or ev.keycode == KEY_V):
			on_v = true
	check(on_v, "spirit_sense is bound to V")
	var clash := false
	var modifier_v_only := false
	for a in InputMap.get_actions():
		if str(a) == "spirit_sense":
			continue
		for ev in InputMap.action_get_events(a):
			if ev is InputEventKey and (ev.physical_keycode == KEY_V or ev.keycode == KEY_V):
				if ev.ctrl_pressed or ev.alt_pressed or ev.meta_pressed:
					modifier_v_only = true
				else:
					clash = true
	check(not clash, "V is free (no other input action uses it without a modifier; Ctrl+V is %s)" % ("ui_paste" if modifier_v_only else "unused"))

	# --- shader file and map marker type
	var sh := load("res://shaders/spirit_ripple.gdshader") as Shader
	check(sh != null and sh.code.contains("shader_type spatial") and sh.code.contains("void fragment") and sh.code.contains("uniform float progress") and sh.code.contains("ALBEDO") and sh.code.contains("ALPHA"), "spirit_ripple.gdshader is a spatial ground ring shader with progress, ALBEDO and ALPHA")
	check(not sh.code.contains("POSITION") and not sh.code.contains("VERTEX"), "the ripple shader uses no VERTEX/POSITION writes (fragment only)")
	var ripple_node := sense.get_node_or_null("Ripple") as MeshInstance3D
	check(ripple_node != null and ripple_node.material_override is ShaderMaterial and (ripple_node.material_override as ShaderMaterial).shader == sh and not ripple_node.visible, "the ripple mesh uses the shader and starts hidden")
	check(data.types.has("sense_herb") and data.types.has("sense_beast") and data.types.has("sense_demon") and data.types.has("sense_array"), "four sense marker types are registered (herb, beast, demon, array)")
	check(MapArt.glyph_of(data, "sense_herb") == "herb" and MapArt.glyph_of(data, "sense_beast") == "beast" and MapArt.glyph_of(data, "sense_demon") == "demon" and MapArt.glyph_of(data, "sense_array") == "diamond", "each sense kind keeps its own glyph (herb, beast, demon, spirit array)")
	var jade := MapArt.color_of(data, "sense_herb")
	check(jade != Color.WHITE and MapArt.color_of(data, "sense_beast") == jade and MapArt.color_of(data, "sense_demon") == jade and MapArt.color_of(data, "sense_array") == jade, "all sense marks keep the same jade tint")
	check(str(data.types["sense_herb"].label) == "Spirit Sense" and str(data.types["sense_demon"].label) == "Spirit Sense", "sense types carry the Spirit Sense label")
	check(Minimap.extra_radius("sense_herb") < Minimap.extra_radius("sense_beast") and Minimap.extra_radius("sense_herb") < Minimap.extra_radius("sense_array") and Minimap.extra_radius("sense_beast") < Minimap.extra_radius("sense_demon"), "minimap herb marks are smaller than beast, demon and array marks")
	check(WorldMap.extra_scale("sense_herb") < WorldMap.extra_scale("sense_beast") and WorldMap.extra_scale("sense_herb") < WorldMap.extra_scale("sense_array") and WorldMap.extra_scale("sense_beast") < WorldMap.extra_scale("sense_demon"), "scroll herb marks are smaller than beast, demon and array marks")

	# --- qi duck-typing
	var fake_qi := FakeQi.new()
	var r1 := SpiritSense.spend_qi_from(fake_qi, SpiritSense.QI_COST)
	var r2 := SpiritSense.spend_qi_from(fake_qi, 20.0)
	check(r1 == 1 and is_equal_approx(fake_qi.qi, 15.0), "spend_qi_from spends QI_COST through spend_qi and a qi property")
	check(r2 == 0 and is_equal_approx(fake_qi.qi, 15.0), "spend_qi_from refuses when the qi is short and leaves it alone")
	var plain := Node.new()
	check(SpiritSense.spend_qi_from(plain, SpiritSense.QI_COST) == -1, "no qi API returns -1 (casts are free)")
	var spend_only := SpendOnly.new()
	check(SpiritSense.spend_qi_from(spend_only, SpiritSense.QI_COST) == -1 and spend_only.spent == 0.0, "a generic spend() without a qi property is not treated as qi")
	fake_qi.free()
	plain.free()
	spend_only.free()

	# --- controlled targets around an (unattuned) spirit array
	var ft := data.travel
	check(ft != null and ft.cfg_path == TEST_CFG and ft.arrays.size() == 4, "fast travel uses the test cfg with 4 spirit arrays")
	var arr: Dictionary = ft.arrays[0]
	var arr_pos: Vector2 = arr.pos
	var arr_node: Node3D = arr.node as Node3D
	check(not ft.attuned.has(str(arr.id)), "the spirit array starts unattuned")
	var px := arr_pos.x + 10.0
	var pz := arr_pos.y
	player.global_position = Vector3(px, terrain.data.get_height(Vector3(px, 0, pz)) + 0.25, pz)
	player.velocity = Vector3.ZERO
	await _frames(15)
	var p0 := player.global_position
	check(Vector2(p0.x, p0.z).distance_to(arr_pos) > 2.5 and Vector2(p0.x, p0.z).distance_to(arr_pos) < SpiritSense.RANGE, "the player stands 10 m from the array (outside attune range)")

	var item_id := str(Game.items().all_items()[0].id)
	var near := Pickup.create(item_id, 1)
	main.add_child(near)
	var np := p0 + Vector3(6, 0, 0)
	near.global_position = Vector3(np.x, terrain.data.get_height(np), np.z)
	var far := Pickup.create(item_id, 1)
	main.add_child(far)
	var fp := p0 + Vector3(45, 0, 0)
	far.global_position = Vector3(fp.x, terrain.data.get_height(fp), fp.z)
	var foe := FakeFoe.new()
	main.add_child(foe)
	foe.add_to_group("enemy")
	var ep := p0 + Vector3(0, 0, 12)
	foe.global_position = Vector3(ep.x, terrain.data.get_height(ep), ep.z)
	var dead_foe := FakeFoe.new()
	dead_foe.state = "dead"
	dead_foe.health = 0.0
	main.add_child(dead_foe)
	dead_foe.add_to_group("enemy")
	var dp := p0 + Vector3(0, 0, -6)
	dead_foe.global_position = Vector3(dp.x, terrain.data.get_height(dp), dp.z)
	var elite_foe := FakeFoe.new()
	elite_foe.elite = {"title": "Test"}
	main.add_child(elite_foe)
	elite_foe.add_to_group("enemy")
	var lp := p0 + Vector3(-15, 0, -16)
	elite_foe.global_position = Vector3(lp.x, terrain.data.get_height(lp), lp.z)
	await _frames(4)

	# --- performance while idle and the cast's per-frame path allocates nothing
	sense.cooldown = 0.0
	sense.step(0.0)
	var dial := mini.sense_dial
	check(dial != null and dial.full and is_equal_approx(dial.ratio, 1.0), "the cooldown dial sits under the minimap and is full when ready")
	var objs := Performance.get_monitor(Performance.OBJECT_COUNT)
	var t0 := Time.get_ticks_usec()
	for i in 600:
		sense.step(0.0)
	var per := (Time.get_ticks_usec() - t0) / 600.0 / 1000.0
	check(Performance.get_monitor(Performance.OBJECT_COUNT) == objs, "the idle per-frame path allocates no objects")
	check(per < 0.3, "the idle per-frame path costs < 0.3 ms (%.4f ms)" % per)

	# --- cast: costs nothing without a qi API, starts the ripple and the 12 s cooldown
	check(sense.cast(), "cast() succeeds with no qi API")
	check(sense.rippling and ripple_node.visible, "the jade ripple starts")
	check(is_equal_approx(sense.cooldown, SpiritSense.COOLDOWN), "the cast starts the 12 s cooldown")
	check(sense.pending_count() >= 3, "targets within 35 m are queued as the ring expands (%d)" % sense.pending_count())
	check(sense.mark_count() == 0, "nothing is marked before the ring reaches it")
	check(not sense.cast(), "casting again during the cooldown is refused")
	objs = Performance.get_monitor(Performance.OBJECT_COUNT)
	t0 = Time.get_ticks_usec()
	for i in 600:
		sense.step(0.0)
	per = (Time.get_ticks_usec() - t0) / 600.0 / 1000.0
	check(Performance.get_monitor(Performance.OBJECT_COUNT) == objs, "the rippling per-frame path allocates no objects")
	check(per < 0.3, "the rippling per-frame path costs < 0.3 ms (%.4f ms)" % per)
	sense.step(0.0)
	check(not dial.full and dial.ratio < 0.2, "the dial starts filling during the cooldown (ratio %.2f)" % dial.ratio)

	# --- as the ring expands: the near pickup is reached before the 12 m foe and the array
	_advance(sense, 0.3)
	var marks_mid := _sense_marks(data)
	var mid_near := marks_mid.any(func(m): return m.node == near)
	var mid_foe := marks_mid.any(func(m): return m.node == foe)
	var mid_arr := marks_mid.any(func(m): return m.node == arr_node)
	check(sense.rippling and sense.ripple_progress > 0.15 and sense.ripple_progress < 0.45, "mid-ripple ring progress is deterministic (%.2f at 0.30 s)" % sense.ripple_progress)
	check(mid_near and not mid_foe and not mid_arr, "the ring has passed the 6 m pickup but not the 12 m foe or 10 m array (near=%s foe=%s array=%s)" % [mid_near, mid_foe, mid_arr])
	check(sense.active_glows() > 0 and sense.active_glows() <= SpiritSense.MAX_GLOWS, "soft glow pillars are active and within the 32 pool (%d)" % sense.active_glows())
	var glow_child := sense.get_node_or_null("Glow00") as MeshInstance3D
	check(glow_child != null and glow_child.visible and glow_child.mesh is QuadMesh and glow_child.material_override is ShaderMaterial, "a pooled glow pillar is a visible billboard quad with its shader")

	# --- after 1.2 s: all targets within 35 m have a mark and a glow; far and dead are skipped
	_advance(sense, 0.95)
	check(not sense.rippling and not ripple_node.visible, "the ripple finishes after about 1.2 s and hides")
	var marks := _sense_marks(data)
	var has_near := marks.any(func(m): return m.node == near)
	var has_foe := marks.any(func(m): return m.node == foe)
	var has_arr := marks.any(func(m): return m.node == arr_node or m.pos.distance_to(arr_pos) < 0.1)
	var has_far := marks.any(func(m): return m.node == far)
	var has_dead := marks.any(func(m): return m.node == dead_foe)
	check(has_near and has_foe and has_arr, "the pickup, the living foe and the unattuned array all got an ink mark")
	var near_mark: MapData.Mark = marks.filter(func(m): return m.node == near).front() if has_near else null
	var foe_mark: MapData.Mark = marks.filter(func(m): return m.node == foe).front() if has_foe else null
	var arr_mark: MapData.Mark = marks.filter(func(m): return m.node == arr_node or m.pos.distance_to(arr_pos) < 0.1).front() if has_arr else null
	var elite_mark: MapData.Mark = marks.filter(func(m): return m.node == elite_foe).front() if marks.any(func(m): return m.node == elite_foe) else null
	check(near_mark != null and near_mark.type == "sense_herb", "a pickup's sense mark uses the herb glyph type")
	check(foe_mark != null and foe_mark.type == "sense_beast", "a spirit beast's sense mark uses the beast glyph type")
	check(elite_mark != null and elite_mark.type == "sense_demon", "a demonic cultivator's sense mark uses the demon glyph type")
	check(arr_mark != null and arr_mark.type == "sense_array" and MapArt.glyph_of(data, arr_mark.type) == "diamond", "an unattuned spirit array's sense mark uses the array glyph")
	check(not has_far, "a pickup 45 m away is out of range and not marked")
	check(not has_dead, "a dead foe is not marked")
	check(marks.all(func(m): return MapData.is_sense_type(m.type) and m.id.begins_with("sense:") and m.label == ""), "sense marks use sense_* types with a sense: id and no floating label")
	check(sense.active_glows() >= 3 and sense.active_glows() <= SpiritSense.MAX_GLOWS, "glow pillars are active for the sensed targets (%d of 32)" % sense.active_glows())
	check(sense._mark_left.all(func(t): return t > SpiritSense.MARK_TIME - 3.0 and t <= SpiritSense.MARK_TIME), "ink marks last 60 s (remaining %.1f..%.1f)" % [sense._mark_left.min(), sense._mark_left.max()])
	check(sense._glow_left.any(func(t): return t > 0.0 and t <= SpiritSense.GLOW_TIME) and sense._glow_left.all(func(t): return t <= SpiritSense.GLOW_TIME), "glow pillars last 8 s")

	# --- the ink marks draw on the minimap and the scroll, with the Spirit Sense label
	mini.redraw_marks()
	await _frames(2)
	check(mini.marks.last_draw_us > 0, "the minimap draws its marks with the sense marks present (%.3f ms)" % (mini.marks.last_draw_us / 1000.0))
	full.open()
	await _frames(4)
	full.ink._ensure_placement()
	var hs := full._hover_at(full.world_to_sheet(Vector2(near.global_position.x, near.global_position.z)))
	check(hs.contains(data.types["sense_herb"].label), "hovering a sense mark on the scroll names it Spirit Sense (%s)" % hs)
	full.close()
	full._finish_close()
	check(not full.is_open and not full.visible and not paused, "the scroll closes cleanly over the sense marks")

	# --- glowing pillars expire after 8 s and the nodes return to the pool hidden
	var gi := 0
	while gi < sense._glow_left.size():
		if sense._glow_left[gi] > 0.0:
			sense._glow_left[gi] = 0.05
		gi += 1
	_advance(sense, 0.06)
	check(sense.active_glows() == 0, "glow pillars expire and return to the pool")
	var hidden := true
	for c in sense.get_children():
		if c is MeshInstance3D and str(c.name).begins_with("Glow") and (c as MeshInstance3D).visible:
			hidden = false
	check(hidden, "no pooled glow node stays visible after expiry")

	# --- a picked-up target loses its ink mark on the next prune
	sense.cooldown = 0.0
	check(sense.cast(), "recast after the cooldown is reset")
	_advance(sense, 1.25)
	check(_sense_marks(data).any(func(m): return is_instance_valid(near) and m.node == near), "the recast marks the near pickup again")
	var near_id := near.get_instance_id()
	near.queue_free()
	await _frames(1)
	sense._prune_tick = 0.0
	_advance(sense, 0.01)
	check(not _sense_marks(data).any(func(m): return m.id == "sense:%d" % near_id), "a freed pickup's ink mark is dropped on prune")
	# a newly attuned array loses its mark too
	ft.attuned[str(arr.id)] = true
	sense._prune_tick = 0.0
	_advance(sense, 0.01)
	check(not _sense_marks(data).any(func(m): return m.node == arr_node or m.pos.distance_to(arr_pos) < 0.1), "an array that becomes attuned loses its sense mark")
	ft.attuned.erase(str(arr.id))

	# --- the ink marks expire after 60 s (their timer is shortened here)
	var mi := 0
	while mi < sense._mark_left.size():
		sense._mark_left[mi] = 0.05
		mi += 1
	_advance(sense, 0.06)
	check(sense.mark_count() == 0 and _sense_marks(data).is_empty(), "ink marks expire and leave both maps clean")

	# --- the V key triggers the sense through the input map
	Game.vitals().reset()
	sense.cooldown = 0.0
	var casts_before := sense.cast_count
	await _frames(2)
	_key(KEY_V)
	await _frames(2)
	check(sense.cast_count == casts_before + 1 and sense.rippling, "pressing V triggers Spirit Sense")
	_advance(sense, 1.25)
	check(not sense.rippling, "the V-triggered ripple finishes")

	# --- a Spells system node exposing a qi API is charged; short qi refuses the cast
	var spells := FakeQi.new()
	spells.name = "Spells"
	spells.qi = 25.0
	root.add_child(spells)
	sense.cooldown = 0.0
	var casts_qi := sense.cast_count
	var ok_qi := sense.cast()
	check(ok_qi and sense.cast_count == casts_qi + 1 and is_equal_approx(spells.qi, 15.0), "a Spells node with qi/spend_qi is charged 10 qi on cast (%.1f left)" % spells.qi)
	_advance(sense, 1.25)
	spells.qi = 5.0
	sense.cooldown = 0.0
	var casts_short := sense.cast_count
	check(not sense.cast() and sense.cast_count == casts_short and is_equal_approx(spells.qi, 5.0), "with too little qi the cast is refused and nothing is charged (%.1f left)" % spells.qi)
	root.remove_child(spells)
	spells.free()

	# --- cleanup
	var k := sense._mark_objs.size() - 1
	while k >= 0:
		sense._drop_mark(k)
		k -= 1
	foe.queue_free()
	dead_foe.queue_free()
	elite_foe.queue_free()
	far.queue_free()
	if "invulnerable" in player:
		player.set("invulnerable", false)
	await _frames(3)
	_rm(TEST_CFG)
	FastTravel.default_cfg_path = "user://map_travel.cfg"
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
