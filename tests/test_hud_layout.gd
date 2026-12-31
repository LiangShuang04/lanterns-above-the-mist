extends SceneTree
## HUD layout tests (stories 002 + amendment 1):
##   godot --headless --path . --script res://tests/test_hud_layout.gd
## AC-1 non-overlapping top text rects + banner vs crosshair at 1280x720 and 1920x1080,
## banner held for map banners / breakthrough label (both orders, not lost),
## hint breaks only between " · " entries and survives camera/minimap re-setting,
## AC-2 fixed-delta hint timer, AC-4 compass background alpha, AC-6 no `tr` in damage_bar.gd.

var failures := 0
const DT := 1.0 / 60.0

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(90.0).timeout.connect(func():
		push_error("hud layout test suite timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _overlap(a: Rect2, b: Rect2) -> float:
	var x := minf(a.end.x, b.end.x) - maxf(a.position.x, b.position.x)
	var y := minf(a.end.y, b.end.y) - maxf(a.position.y, b.position.y)
	if x > 0.0 and y > 0.0:
		return minf(x, y)
	return 0.0

func _longest_string(arr: Array) -> String:
	var best := ""
	for v in arr:
		var s := str(v)
		if s.length() > best.length():
			best = s
	return best

func _check_rects(texts: Array, obstacles: Array, tag: String) -> void:
	var hit := false
	for i in texts.size():
		var an: String = texts[i][0]
		var ar: Rect2 = texts[i][1]
		if ar.size.x <= 0.0 or ar.size.y <= 0.0:
			check(false, "%s: %s has a measurable rect (%s)" % [tag, an, str(ar)])
			hit = true
		for j in range(i + 1, texts.size()):
			var bn: String = texts[j][0]
			var br: Rect2 = texts[j][1]
			var o := _overlap(ar, br)
			if o > 0.5:
				hit = true
				print("    overlap %s %s with %s %s by %.1f px" % [an, str(ar), bn, str(br), o])
		for ob in obstacles:
			var on: String = ob[0]
			var orr: Rect2 = ob[1]
			var oo := _overlap(ar, orr)
			if oo > 0.5:
				hit = true
				print("    overlap %s %s with %s %s by %.1f px" % [an, str(ar), on, str(orr), oo])
	check(not hit, "%s: rects do not intersect each other or the obstacles" % tag)

func _crosshair_rect(hud: Hud) -> Rect2:
	var s: float = hud.root.scale.x
	var p: Vector2 = hud.crosshair.get_global_rect().position
	var r := 14.0 * s
	return Rect2(p - Vector2(r, r), Vector2(r * 2.0, r * 2.0))

func _hide_map_banner(owner_node: Node) -> void:
	if owner_node == null or not is_instance_valid(owner_node):
		return
	var tw = owner_node.get("_banner_tween")
	if tw is Tween and (tw as Tween).is_valid():
		(tw as Tween).kill()
	var b = owner_node.get("banner")
	if b is CanvasItem:
		(b as CanvasItem).modulate.a = 0.0
		(b as CanvasItem).visible = false

func _clear_hud_banner(hud: Hud) -> void:
	if hud._banner_tween and hud._banner_tween.is_valid():
		hud._banner_tween.kill()
	hud.banner.visible = false
	hud.banner.modulate.a = 0.0
	hud._banner_active = false
	hud._banner_held = false

func _check_hint_entries(hud: Hud, tag: String) -> void:
	var hint: Label = hud.hint
	var raw: String = hud._hint_raw
	var lines: PackedStringArray = hint.text.split("\n")
	var f := hint.get_theme_font("font")
	var fs := hint.get_theme_font_size("font_size")
	var rebuilt := hint.text.replace("\n", " · ")
	var fits := true
	var widest := 0.0
	var has_dodge_entry := false
	for ln in lines:
		if ln.strip_edges() == "":
			fits = false
		if ln.contains("C / Left Alt dodge"):
			has_dodge_entry = true
		var w := f.get_string_size(ln, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		widest = maxf(widest, w)
		if w > Hud.HINT_W + 0.5:
			fits = false
	check(hint.autowrap_mode == TextServer.AUTOWRAP_OFF, "%s: hint uses explicit entry lines (autowrap off)" % tag)
	check(rebuilt == raw and raw.contains(" · "), "%s: hint only breaks between entries (%s)" % [tag, str(lines)])
	check(lines.size() >= 2 and fits and absf(hint.size.x - Hud.HINT_W) <= 0.5,
		"%s: hint %d lines, widest %.1f <= %.0f, box width %.1f" % [tag, lines.size(), widest, Hud.HINT_W, hint.size.x])
	check(has_dodge_entry, "%s: 'C / Left Alt dodge' stays whole on one line" % tag)

func _run() -> void:
	# --- static check AC-6: the local `tr` in damage_bar.gd is renamed
	var dmg_src := FileAccess.get_file_as_string("res://scripts/ui/damage_bar.gd")
	check(not dmg_src.contains("var tr :=") and not dmg_src.contains("var tr="), "AC-6 damage_bar.gd no longer declares a local `tr` (shadowing Object.tr)")
	check(dmg_src.contains("trail_f"), "AC-6 damage_bar.gd uses the renamed local `trail_f`")

	root.size = Vector2i(1280, 720)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(30)
	await create_timer(0.4).timeout
	var hud: Hud = main.get_node_or_null("HUD") as Hud
	var data := main.get_node_or_null("MapData") as MapData
	var minimap := main.get_node_or_null("Minimap") as Minimap
	var player := main.get_node_or_null("Player") as CharacterBody3D
	check(hud != null and data != null and minimap != null and player != null, "HUD, map data, minimap and player exist")
	if hud == null or data == null or minimap == null or player == null:
		quit(1)
		return
	var compass := hud.compass
	var rig = player.get_node_or_null("CameraRig")
	check(compass.BG.a >= 0.30 and compass.BG.a <= 0.65, "compass smear is faint ink, no opaque slab (ink alpha %.2f)" % compass.BG.a)

	# --- longest text from the real data
	var quests: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/quests.json"))
	var quest_titles: Array = []
	var quest_steps: Array = []
	for q in quests:
		if q is Dictionary:
			quest_titles.append(str(q.get("title", "")))
			for st in q.get("steps", []):
				if st is Dictionary:
					quest_steps.append(str(st.get("text", "")))
	var longest_quest := _longest_string(quest_titles)
	var longest_step := _longest_string(quest_steps)
	var site_names: Array = hud.landmarks.sites.map(func(m): return m.name)
	var longest_site := _longest_string(site_names)
	var region_names: Array = []
	if data.travel != null:
		for rn in data.travel.region_names:
			region_names.append(str(rn))
	var longest_region := _longest_string(region_names) if region_names.size() > 0 else "The Tide Lanterns"
	var poi_names: Array = []
	if data.discoveries != null:
		for p in data.discoveries.pois:
			poi_names.append(str(p.name))
	var longest_poi := _longest_string(poi_names) if poi_names.size() > 0 else "Quiet Tide Hermitage"
	check(longest_quest != "" and longest_site != "" and longest_region != "" and longest_poi != "", "longest texts loaded (quest '%s', site '%s', region '%s', place '%s')" % [longest_quest, longest_site, longest_region, longest_poi])

	# --- amendment 1 item 2: hint lines break only between " · " entries, and survive re-setting
	await _frames(2)
	_check_hint_entries(hud, "startup")
	rig.call("_style_hint")
	hud.hint.visible = true
	await process_frame
	_check_hint_entries(hud, "after camera restyle")
	hud.hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	await process_frame
	_check_hint_entries(hud, "after camera/minimap autowrap")
	hud.hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hud.hint.size = Vector2(1030.0, 0.0)
	await process_frame
	_check_hint_entries(hud, "after minimap resize")

	# --- keep the hint up for the layout part
	hud._hint_t = 999.0
	hud.hint.visible = true
	hud.hint.modulate.a = 1.0

	# --- tracker with a long active job (top-right, under the minimap)
	hud.tracker.visible = true
	hud.tracker_title.text = "◆  " + longest_quest
	hud.tracker_step.text = longest_step + "   2/4"

	# --- map banners at their fixed positions (files we must not change)
	var ft: FastTravel = data.travel
	var disc: Discoveries = data.discoveries
	var poi := Discoveries.Poi.new()
	poi.id = "layout_test"
	poi.kind = "sect"
	poi.name = longest_poi
	var toast_text := "The mist thins and the ward-stones hum: a long toast about the road ahead."

	for sz in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.size = sz
		await _frames(8)
		await create_timer(0.1).timeout
		var tag := "%dx%d" % [sz.x, sz.y]
		_hide_map_banner(ft)
		_hide_map_banner(disc)
		_clear_hud_banner(hud)
		await _frames(1)

		# L1: HUD banner showing (no map banner), with hint + toast + compass + tracker
		hud.toast(toast_text)
		for scen in [["QUEST BANNER", "ERRAND POSTED", longest_quest], ["ENTERING BANNER", "ENTERING", longest_site]]:
			hud.banner_line(scen[1], scen[2])
			await _frames(2)
			check(hud.banner.visible, "%s %s: HUD banner shows when no map banner is up" % [tag, scen[0]])
			var cr := _crosshair_rect(hud)
			var texts: Array = [
				["hint", hud.hint.get_global_rect()],
				["toast", hud.toast_label.get_global_rect()],
				["compass", compass.get_global_rect()],
				["banner_top", hud.banner_top.get_global_rect()],
				["banner_main", hud.banner_site.get_global_rect()],
			]
			var obstacles: Array = [
				["minimap", minimap.frame.get_global_rect()],
				["tracker", hud.tracker.get_global_rect()],
				["crosshair", cr],
			]
			_check_rects(texts, obstacles, "%s %s" % [tag, scen[0]])
			check(_overlap(hud.banner.get_global_rect(), cr) <= 0.5,
				"%s %s: HUD banner %s never intersects the crosshair rect %s" % [tag, scen[0], str(hud.banner.get_global_rect()), str(cr)])
			print("  %s %s banner=%s crosshair=%s hint=%s tracker=%s minimap=%s" % [tag, scen[0], str(hud.banner.get_global_rect()), str(cr), str(hud.hint.get_global_rect()), str(hud.tracker.get_global_rect()), str(minimap.frame.get_global_rect())])

		# L2: map banners showing (HUD banner hidden), with the rest of the HUD
		_clear_hud_banner(hud)
		_hide_map_banner(ft)
		_hide_map_banner(disc)
		await _frames(1)
		if ft != null and ft.banner != null:
			ft._show_banner(longest_region)
		if disc != null and disc.banner != null:
			disc._show_banner(poi)
		hud.toast(toast_text)
		await _frames(2)
		check(not hud.banner.visible, "%s map banners: HUD banner stays hidden under a map banner" % tag)
		var mtexts: Array = [
			["hint", hud.hint.get_global_rect()],
			["toast", hud.toast_label.get_global_rect()],
			["compass", compass.get_global_rect()],
		]
		if ft != null and ft.banner != null:
			mtexts.append(["region_top", ft.banner_top.get_global_rect()])
			mtexts.append(["region_main", ft.banner_label.get_global_rect()])
		if disc != null and disc.banner != null:
			mtexts.append(["discovery_top", disc.banner_top.get_global_rect()])
			mtexts.append(["discovery_main", disc.banner_label.get_global_rect()])
		var mobs: Array = [
			["minimap", minimap.frame.get_global_rect()],
			["tracker", hud.tracker.get_global_rect()],
			["crosshair", _crosshair_rect(hud)],
		]
		_check_rects(mtexts, mobs, "%s MAP BANNERS" % tag)
		_hide_map_banner(ft)
		_hide_map_banner(disc)
		_clear_hud_banner(hud)
		await _frames(1)

	# --- amendment 1 item 1: banner hold behaviour (fixed-delta, both orders)
	root.size = Vector2i(1280, 720)
	await _frames(8)
	hud.set_process(false)
	_hide_map_banner(ft)
	_hide_map_banner(disc)
	_clear_hud_banner(hud)

	# order 1: map banner appears first, then the HUD banner is raised
	if ft != null and ft.banner != null:
		ft._show_banner(longest_region)
		hud.banner_line("ENTERING", longest_site)
		hud._process(DT)
		var both := ft.banner.visible and hud.banner.visible
		check(ft.banner.visible and not hud.banner.visible and not both, "Amendment 1: a map banner already up holds the new HUD banner")
		check(hud._banner_active and hud._banner_held, "Amendment 1: the held HUD banner is kept pending, not lost")
		for i in 10:
			hud._process(DT)
			if ft.banner.visible and hud.banner.visible:
				both = true
		check(not both, "Amendment 1: HUD banner and map banner never visible overlapping (map first)")
		_hide_map_banner(ft)
		hud._process(DT)
		check(hud.banner.visible and hud.banner_site.text == longest_site and hud.banner_top.text == "ENTERING",
			"Amendment 1: the held HUD banner shows after the map banner leaves, text '%s'" % hud.banner_site.text)

	# order 2: HUD banner already up, map banner appears
	_clear_hud_banner(hud)
	_hide_map_banner(ft)
	hud.banner_line("ERRAND POSTED", longest_quest)
	hud._process(DT)
	check(hud.banner.visible, "Amendment 1: HUD banner shows before any map banner appears")
	if ft != null and ft.banner != null:
		ft._show_banner(longest_region)
		var both2 := ft.banner.visible and hud.banner.visible
		check(not both2 and not hud.banner.visible and hud._banner_held, "Amendment 1: a map banner appearing holds a HUD banner already up")
		for i in 10:
			hud._process(DT)
			if ft.banner.visible and hud.banner.visible:
				both2 = true
		check(not both2, "Amendment 1: HUD banner and map banner never visible overlapping (HUD first)")
		_hide_map_banner(ft)
		hud._process(DT)
		check(hud.banner.visible and hud.banner_site.text == longest_quest and hud.banner_top.text == "ERRAND POSTED",
			"Amendment 1: the held quest banner shows afterwards, text '%s'" % hud.banner_site.text)

	# order 3: both map banners; held until both have gone
	_clear_hud_banner(hud)
	_hide_map_banner(ft)
	_hide_map_banner(disc)
	hud.banner_line("ENTERING", longest_site)
	hud._process(DT)
	if ft != null and ft.banner != null and disc != null and disc.banner != null:
		ft._show_banner(longest_region)
		check(not hud.banner.visible and hud._banner_held, "Amendment 1: FastTravel banner holds the HUD banner")
		disc._show_banner(poi)
		_hide_map_banner(ft)
		hud._process(DT)
		check(not hud.banner.visible and disc.banner.visible, "Amendment 1: still held while the Discoveries banner is up")
		_hide_map_banner(disc)
		hud._process(DT)
		check(hud.banner.visible and hud.banner_site.text == longest_site, "Amendment 1: shown once both map banners have left")

	# order 4: an intersecting breakthrough label holds the HUD banner too
	_clear_hud_banner(hud)
	_hide_map_banner(ft)
	_hide_map_banner(disc)
	var ph: ProgressionHud = null
	for n in main.get_children():
		if n is ProgressionHud:
			ph = n
	check(ph != null and ph.breakthrough_label != null, "Amendment 1: ProgressionHud breakthrough label exists")
	if ph != null and ph.breakthrough_label != null:
		var bl := ph.breakthrough_label
		bl.text = "BREAKTHROUGH READY"
		bl.anchor_left = 0.5
		bl.anchor_right = 0.5
		bl.anchor_top = 0.0
		bl.anchor_bottom = 0.0
		bl.offset_left = -200.0
		bl.offset_right = 200.0
		bl.offset_top = 130.0
		bl.offset_bottom = 160.0
		bl.visible = true
		hud.banner_line("ENTERING", longest_site)
		hud._process(DT)
		check(not hud.banner.visible and hud._banner_held, "Amendment 1: an intersecting breakthrough label holds the HUD banner (banner %s, label %s)" % [str(hud.banner.get_global_rect()), str(bl.get_global_rect())])
		bl.visible = false
		hud._process(DT)
		check(hud.banner.visible and hud.banner_site.text == longest_site, "Amendment 1: it shows once the breakthrough label is gone")
	_clear_hud_banner(hud)

	# --- AC-2: fixed-delta hint timer (8 s of actual movement, 45 s fallback standing still)
	var dt := DT
	hud._hint_t = Hud.HINT_MOVE_TIME
	hud._hint_elapsed = 0.0
	hud._hint_last_pos = player.global_position
	hud._hint_faded = false
	hud.hint.visible = true
	hud.hint.modulate.a = 1.0
	for i in 300:
		hud._update_hint(dt)
	check(is_equal_approx(hud._hint_t, Hud.HINT_MOVE_TIME) and absf(hud._hint_elapsed - 5.0) < 0.05 and not hud._hint_faded,
		"AC-2 standing still 5 s does not count down the hint (left %.2f s, elapsed %.2f s)" % [hud._hint_t, hud._hint_elapsed])
	var p := player.global_position
	hud._hint_last_pos = p
	var fade_step := -1
	for i in 600:
		p += Vector3(0.0, 0.0, -0.08)   # 4.8 m/s, well above the movement threshold
		player.global_position = p
		hud._update_hint(dt)
		if hud._hint_t <= 0.0:
			fade_step = i + 1
			break
	check(fade_step >= 478 and fade_step <= 482,
		"AC-2 the hint fades after about 8 s of movement (%d steps at 60 Hz = %.2f s)" % [fade_step, fade_step * dt])

	# fallback: never moving still fades after about 45 s
	hud._hint_t = Hud.HINT_MOVE_TIME
	hud._hint_elapsed = 0.0
	hud._hint_last_pos = player.global_position
	hud._hint_faded = false
	hud.hint.visible = true
	hud.hint.modulate.a = 1.0
	var fdt := 0.05
	for i in 880:
		hud._update_hint(fdt)
	check(hud._hint_t > 0.0 and not hud._hint_faded,
		"AC-2 the long fallback keeps the hint up before 45 s (left %.2f s at %.1f s)" % [hud._hint_t, hud._hint_elapsed])
	for i in 25:
		hud._update_hint(fdt)
	check(hud._hint_t <= 0.0,
		"AC-2 the fallback fades the hint after about 45 s standing still (%.2f s)" % hud._hint_elapsed)

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
