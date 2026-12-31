extends SceneTree
## Living ink scroll tests: godot --headless --path . --script res://tests/test_map_ink.gd
## Covers the noise-driven ink-bleed reveal (and its replay on opening the map), the
## brush-wipe region borders and names, the Beast King lair red seals (proximity and the
## persisted hear_rumor hook) and the per-frame cost while animating.

var failures := 0

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("map ink test suite timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _wait(s: float) -> void:
	await create_timer(s, true).timeout

func _json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	return JSON.parse_string(f.get_as_text()) if f else null

func _run() -> void:
	root.size = Vector2i(1280, 720)
	# --- data/map_ink.json: original lair names, habitat positions, 1.5 s bleed, 30 m near
	var cfg: Variant = _json("res://data/map_ink.json")
	check(cfg is Dictionary, "data/map_ink.json parses")
	var lairs_cfg: Array = cfg.get("lairs", []) if cfg is Dictionary else []
	check(lairs_cfg.size() == 2, "two Beast King lairs are defined (%d)" % lairs_cfg.size())
	var ids: Array = lairs_cfg.map(func(l): return str(l.get("id", "")))
	check(ids.has("mistsea_ray") and ids.has("hollow_antler_king"), "the lairs are mistsea_ray and hollow_antler_king (%s)" % str(ids))
	var names_ok := true
	var pos_ok := true
	for l in lairs_cfg:
		if str(l.get("name", "")).strip_edges() == "":
			names_ok = false
		var at: Array = l.get("at", [])
		if at.size() != 2 or absf(float(at[0])) > MapData.HALF or absf(float(at[1])) > MapData.HALF:
			pos_ok = false
	check(names_ok, "each lair carries its original bestiary name")
	check(pos_ok, "each lair sits inside the ±64 m survey")
	check(is_equal_approx(float(cfg.get("bleed_seconds", 0.0)), 1.5), "the ink-bleed lasts about 1.5 s (%s)" % str(cfg.get("bleed_seconds", 0.0)))
	check(is_equal_approx(float(cfg.get("lair_near", 0.0)), 30.0), "the lair proximity is 30 m")

	# --- the world
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(6)
	var full := main.get_node_or_null("WorldMap") as WorldMap
	var data := main.get_node_or_null("MapData") as MapData
	var player := main.get_node_or_null("Player") as CharacterBody3D
	check(full != null and data != null and player != null, "full map, map data and player are in the world")
	if full == null or data == null or player == null:
		quit(1)
		return
	var travel := data.travel
	travel.cfg_path = "user://test_map_ink_travel.cfg"
	travel.set_process(false)
	travel.discovered.clear()
	data.inked_regions.clear()
	data.shown_lairs.clear()
	data.rumors.clear()
	full._region_shown.fill(0)
	full._region_start.fill(-1.0)
	full._seal_start.clear()
	full._seal_done.clear()

	# --- MapData hooks: group "map_data", lairs loaded, hear_rumor exists and is persisted
	check(data.is_in_group("map_data"), "MapData joins group map_data")
	check(data.lairs.size() == 2 and data.lair_by_id("mistsea_ray").get("name", "") == "Mistsea Ray Sovereign", "the two lairs load into MapData")
	check(data.has_method("hear_rumor"), "MapData exposes hear_rumor(beast_id)")
	check(not data.rumors.has("mistsea_ray") and not data.shown_lairs.has("mistsea_ray"), "no lair or rumor is shown before it is found")

	# --- shader: reveal-time texture, clock and wet-edge paperwork
	var mat := full.paper.material as ShaderMaterial
	check(mat != null and mat.shader != null, "the paper uses a ShaderMaterial")
	var code := mat.shader.code if mat != null and mat.shader != null else ""
	check(code.contains("uniform sampler2D reveal") and code.contains("uniform float now") and code.contains("reveal_dur"), "the scroll shader has a reveal-time texture, clock and bleed duration")
	check(code.contains("bleed") and code.contains("wet") and code.contains("rim") and code.contains("live"), "the shader spreads a noise-driven wet ink front")
	check(mat.get_shader_parameter("reveal") != null and mat.get_shader_parameter("reveal_dur") != null and mat.get_shader_parameter("now") != null, "the reveal texture, duration and clock are bound")
	check(full.reveal_img != null and full.reveal_tex != null and full.reveal_img.get_width() == MapData.FOG_N, "a 64×64 reveal-time image and texture exist")
	check(is_equal_approx(full.reveal_dur, 1.5), "the map uses the 1.5 s bleed duration")

	# --- region borders: six closed wobbly rings around the region names
	var borders_ok := full._region_pts.size() == 6
	var min_r := INF
	var max_r := 0.0
	for i in full._region_pts.size():
		var pts: PackedVector2Array = full._region_pts[i]
		if pts.size() < 16:
			borders_ok = false
			continue
		var c: Vector2 = data.regions[i].pos
		for p in pts:
			if absf(p.x) > MapData.HALF or absf(p.y) > MapData.HALF:
				borders_ok = false
			var d := p.distance_to(c)
			min_r = minf(min_r, d)
			max_r = maxf(max_r, d)
	check(borders_ok, "all six regions have a drawn border ring inside the survey")
	check(min_r > 4.0 and max_r > 15.0, "region borders surround their centres (r %.1f–%.1f m)" % [min_r, max_r])

	# --- open the map: ground explored so far bleeds in
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	full.open()
	await _frames(1)
	var pc: Vector2i = MapData.cell_of(Vector2(player.global_position.x, player.global_position.z))
	check(full.is_open and full.visible and paused, "M opens the map")
	check(data.is_explored(player.global_position) and full.reveal_start_at(pc) > 0.0, "explored ground starts a reveal on the first opening")
	check(full.is_reveal_animating(), "the ink-bleed animation is active on opening")
	var start_pc: float = full.reveal_start_at(pc)
	var now0 := float(mat.get_shader_parameter("now"))
	check(absf(now0 - start_pc) < 0.05, "the shader clock starts at the reveal stamp (%.2f vs %.2f)" % [now0, start_pc])
	full._process(0.1)
	var now1 := float(mat.get_shader_parameter("now"))
	check(is_equal_approx(now1 - now0, 0.1) or absf((now1 - now0) - 0.1) < 0.002, "stepping the map by a fixed delta advances the shader clock (%.3f)" % (now1 - now0))
	full._process(0.7)
	var now_mid := float(mat.get_shader_parameter("now"))
	check(full.is_reveal_animating() and now_mid < start_pc + full.reveal_dur, "mid-bleed the front is still spreading (%.2f s in)" % (now_mid - start_pc))
	full._process(0.8)
	check(not full.is_reveal_animating(), "after 1.5 s the ink-bleed settles")
	var now_end := float(mat.get_shader_parameter("now"))
	check(now_end >= start_pc + full.reveal_dur - 0.001, "the settled clock is past the bleed duration")
	check(full.reveal_start_at(pc) > 0.0, "the settled cell keeps its stamp so it can be cleared on reopening")

	# --- new ground revealed while open bleeds immediately; replayed on opening if explored closed
	var spot := Vector3(-52.0, player.global_position.y + 2.0, -52.0)
	data.reveal_around(spot, true)
	await _frames(1)
	var sc: Vector2i = MapData.cell_of(Vector2(spot.x, spot.z))
	check(full.is_reveal_animating() and full.reveal_start_at(sc) > 0.0, "ground explored while the map is open starts a live ink-bleed")
	for i in 20:
		full._process(0.1)
	check(not full.is_reveal_animating(), "the live bleed finishes after 1.5 s")
	full.close()
	await _wait(0.35)
	# old ground settles and is not replayed; ground explored while closed is replays on open
	var spot2 := Vector3(52.0, player.global_position.y + 2.0, 52.0)
	data.reveal_around(spot2, true)
	await _frames(1)
	check(not full.is_reveal_animating(), "exploring while the map is closed does not animate off-screen")
	full.open()
	await _frames(1)
	var c2: Vector2i = MapData.cell_of(Vector2(spot2.x, spot2.z))
	check(full.is_reveal_animating() and full.reveal_start_at(c2) > 0.0, "opening the map replays the bleed for ground explored since it was last open")
	check(full.reveal_start_at(sc) == 0.0 and full.reveal_start_at(pc) == 0.0, "ground shown on an earlier opening is not replayed")
	for i in 20:
		full._process(0.1)
	full.close()
	await _wait(0.35)
	full.open()
	await _frames(1)
	check(not full.is_reveal_animating() and full.reveal_start_at(c2) == 0.0, "reopening after the bleed stays settled")
	full.close()
	await _wait(0.35)

	# --- region brush-wipe: first time entered while open, then stays
	check(not full.region_shown(0), "an unentered region is not drawn")
	travel._discover(0)
	await _frames(1)
	var rname := full.region_name_at(0)
	check(travel.discovered.has(rname), "entering a region discovers it (%s)" % rname)
	full.open()
	await _frames(1)
	check(full.region_shown(0), "the entered region appears on the map")
	check(data.inked_regions.has(rname), "the inked region is recorded in the map sidecar state")
	var p0 := full.region_wipe_progress(0)
	check(p0 < 0.8, "the region starts a stroke wipe (progress %.2f)" % p0)
	full._process(0.3)
	var p1 := full.region_wipe_progress(0)
	check(p1 > p0 and p1 < 1.0, "the border and name stroke advances over time (%.2f → %.2f)" % [p0, p1])
	for i in 10:
		full._process(0.2)
	check(full.region_wipe_progress(0) >= 1.0, "the stroke wipe finishes")
	full.close()
	await _wait(0.35)
	# discovered while the map was closed: wipes on the next opening
	travel._discover(1)
	check(not full.region_shown(1), "a region entered while the map is closed waits for the opening")
	full.open()
	await _frames(1)
	check(full.region_shown(1) and full.region_wipe_progress(1) < 0.8, "the newly entered region wipes in on opening")
	for i in 10:
		full._process(0.2)
	full.close()
	await _wait(0.35)
	full.open()
	await _frames(1)
	check(full.region_wipe_progress(0) >= 1.0 and full.region_wipe_progress(1) >= 1.0, "previously inked regions stay written on the next opening")

	# --- Beast King lairs: red seal stamp on rumor (or within 30 m)
	full.close()
	await _wait(0.35)
	var revealed: Array = []
	var on_lair := func(id: String) -> void: revealed.append(id)
	data.lair_revealed.connect(on_lair)
	data.hear_rumor("mistsea_ray")
	check(data.rumors.has("mistsea_ray"), "hear_rumor records the rumor")
	check(data.shown_lairs.has("mistsea_ray") and revealed == ["mistsea_ray"], "a rumor reveals the Beast King's lair and emits lair_revealed")
	check(not data.shown_lairs.has("hollow_antler_king"), "the other lair stays hidden")
	full.open()
	await _frames(1)
	var st0 := full.lair_stamp_state("mistsea_ray")
	check(not st0.is_empty() and float(st0.scale) > 1.3 and float(st0.alpha) < 0.9, "the seal starts large and faint (a stamp-down, scale %.2f)" % float(st0.get("scale", 0.0)))
	full._process(0.2)
	var st1 := full.lair_stamp_state("mistsea_ray")
	check(float(st1.progress) > float(st0.progress) and float(st1.scale) < float(st0.scale), "the seal stamps down and darkens (scale %.2f → %.2f)" % [float(st0.scale), float(st1.scale)])
	full._process(0.5)
	var st2 := full.lair_stamp_state("mistsea_ray")
	check(float(st2.progress) >= 1.0 and absf(float(st2.scale) - 1.0) < 0.001 and float(st2.alpha) > 0.9, "the seal settles at full size and opacity")
	# proximity: 31 m away is too far, 29 m appears
	data.shown_lairs.clear()
	data.rumors.clear()
	full._seal_done.clear()
	full._seal_start.clear()
	travel.discovered.clear()
	var hl: Dictionary = data.lair_by_id("hollow_antler_king")
	var hp: Vector2 = hl.pos
	player.global_position = Vector3(hp.x - 31.0, player.global_position.y, hp.y)
	data._process(0.3)
	check(not data.shown_lairs.has("hollow_antler_king"), "a lair 31 m away stays hidden")
	player.global_position = Vector3(hp.x - 29.0, player.global_position.y, hp.y)
	data._process(0.3)
	await _frames(1)
	check(data.shown_lairs.has("hollow_antler_king"), "walking within 30 m of a lair reveals its seal")
	check(full.lair_stamp_state("hollow_antler_king").size() > 0, "the display opens with a fresh stamp-down animation")
	full._process(0.2)
	var hs := full.lair_stamp_state("hollow_antler_king")
	check(float(hs.progress) > 0.0 and float(hs.scale) < 1.75, "the proximity seal is mid-stamp")

	# --- persistence in the map sidecar: rumors, lairs and inked regions
	if data.uses_slot_store:
		var slot := "ink_test_slot"
		data.slot = slot
		var path := data.sidecar_path(slot)
		data.hear_rumor("mistsea_ray")
		var saved := ConfigFile.new()
		var loaded_ok := saved.load(path) == OK
		check(loaded_ok, "the sidecar is written beside the save slot (%s)" % path)
		check((saved.get_value("ink", "rumors", []) as Array).has("mistsea_ray"), "the rumor is saved in the sidecar")
		check((saved.get_value("ink", "lairs", []) as Array).has("mistsea_ray"), "the revealed lair is saved in the sidecar")
		data.reset_state()
		check(not data.rumors.has("mistsea_ray") and not data.shown_lairs.has("mistsea_ray") and not data.inked_regions.has(rname), "reset_state clears the ink state")
		data.load_slot_state(slot)
		check(data.rumors.has("mistsea_ray") and data.shown_lairs.has("mistsea_ray"), "the rumor and lair load back from the sidecar")
		check(data.inked_regions.has(rname), "inked regions load back from the sidecar")
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	else:
		check(true, "sidecar persistence skipped when the legacy cfg path is active")

	# --- 60 fps budget: stepping the animating map allocates nothing and stays under 1 ms
	data.shown_lairs["hollow_antler_king"] = true
	full._seal_done.clear()
	full._seal_start.clear()
	full._seal_start["hollow_antler_king"] = full._clock
	full._seal_done["hollow_antler_king"] = true
	full._clock = maxf(full._clock, 2.0)
	# make all three animations active at once
	var spot3 := Vector3(44.0, player.global_position.y + 2.0, -52.0)
	data.reveal_around(spot3, true)
	travel._discover(2)
	await _frames(1)
	check(full.is_reveal_animating(), "a bleed is active for the animation budget check")
	var objs := Performance.get_monitor(Performance.OBJECT_COUNT)
	var t0 := Time.get_ticks_usec()
	for i in 600:
		full._process(0.001)
	var per := (Time.get_ticks_usec() - t0) / 600.0 / 1000.0
	check(Performance.get_monitor(Performance.OBJECT_COUNT) == objs, "the animating map's per-frame path allocates no objects")
	check(per < 1.0, "the animating map's per-frame path costs <= 1 ms (%.4f ms)" % per)
	for i in 40:
		full._process(0.1)
	objs = Performance.get_monitor(Performance.OBJECT_COUNT)
	t0 = Time.get_ticks_usec()
	for i in 600:
		full._process(0.001)
	var idle := (Time.get_ticks_usec() - t0) / 600.0 / 1000.0
	check(not full.is_reveal_animating(), "animations settle after their durations")
	check(Performance.get_monitor(Performance.OBJECT_COUNT) == objs and idle < 0.3, "the idle map's per-frame path costs ~0 and allocates no objects (%.4f ms)" % idle)

	full.close()
	await _wait(0.35)
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_map_ink_travel.cfg"))
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
