extends SceneTree
## Story 017 HUD drawing pass checks (ink smears, faint bar frames, no panels):
##   godot --headless --path . --script res://tests/test_hud_drawing.gd
## AC-1 fonts, AC-2 bars without a panel, AC-3 compass smear/no slab/40% narrower,
## AC-4 tracker boxes gone + one smear with >=10 px side padding, AC-5 banner smear and
## 34 px+ title, AC-6 toast/subtitle lower and clear of hotbar and spell name.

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
		push_error("hud drawing test suite timed out")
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

func _row_label(bar: Control) -> Label:
	if bar == null:
		return null
	var n: Node = bar.get_parent()
	while n != null and not (n is HBoxContainer):
		n = n.get_parent()
	if n == null:
		return null
	return (n as HBoxContainer).get_child(0) as Label

func _longest(arr: Array) -> String:
	var best := ""
	for v in arr:
		var s := str(v)
		if s.length() > best.length():
			best = s
	return best

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(30)
	await create_timer(0.4).timeout
	var hud: Hud = main.get_node_or_null("HUD") as Hud
	check(hud != null, "world has the HUD")
	if hud == null:
		quit(1)
		return
	var src := FileAccess.get_file_as_string("res://scripts/ui/hud.gd")
	var smear := Hud.smear_texture()

	# --- AC-1: realm label uses heading_font; no title_font below 26 px
	check(hud.realm_label.get_theme_font("font") == UiTheme.heading_font() and hud.realm_label.get_theme_font_size("font_size") == 14,
		"realm label 14 px uses heading_font()")
	var small_title: Array[String] = []
	for n in hud.find_children("*", "Label", true, false):
		var l := n as Label
		if l != null and l.get_theme_font("font") == UiTheme.title_font() and l.get_theme_font_size("font_size") < 26:
			small_title.append(str(l.name))
	check(small_title.is_empty(), "no title_font() label below 26 px (%s)" % str(small_title))

	# --- AC-2: no surrounding box on the vitals; faint bar_frame stroke under HP and QI
	var vstyle := hud.vitals_panel.get_theme_stylebox("panel")
	check(vstyle is StyleBoxEmpty, "vitals block draws no surrounding panel box (%s)" % str(vstyle))
	for pair in [["HP", hud.health_bar], ["QI", hud.qi_bar]]:
		var bar: DamageBar = pair[1]
		var frame := bar.get_parent() as Control
		var fstyle: StyleBox = frame.get_theme_stylebox("panel") if frame != null else null
		var ok := fstyle is StyleBoxTexture and (fstyle as StyleBoxTexture).texture != null \
			and (fstyle as StyleBoxTexture).texture.resource_path.ends_with("bar_frame.png") \
			and (fstyle as StyleBoxTexture).modulate_color.a >= 0.2 and (fstyle as StyleBoxTexture).modulate_color.a <= 0.65
		check(ok and not (frame is PanelContainer), "%s bar keeps only a faint bar_frame stroke (alpha %.2f), frame is not a PanelContainer" % [pair[0], (fstyle as StyleBoxTexture).modulate_color.a if fstyle is StyleBoxTexture else -1.0])
	check(hud.health_bar is DamageBar and hud.qi_bar is DamageBar, "HP and QI stay DamageBar")

	# --- AC-3: compass is 40 % narrower, faint smear, no slab
	check(absf(hud.compass.size.x - 240.0) <= 0.5, "compass is 240 px wide, 40 %% narrower than 400 (size %s, offsets %s..%s)" % [str(hud.compass.size), str(hud.compass.offset_left), str(hud.compass.offset_right)])
	check(hud.compass.BG.a <= 0.65 and hud.compass.BG.a > 0.2, "compass smear is faint (ink alpha %.2f)" % hud.compass.BG.a)
	check(hud.compass._smear == smear and smear is Texture2D and smear.resource_path.ends_with("assets/ui/hud/ink_stroke.png"), "compass uses the one cached ink_stroke brush smear (%s)" % (smear.resource_path if smear != null else "null"))
	check(not src.contains("draw_rect(Rect2(Vector2.ZERO, size), BG)") and src.contains("draw_style_box(_smear_box"),
		"compass draws the 9-sliced ink brush stroke, not a slab rect")
	check(src.contains("draw_line(Vector2(0, size.y - 0.5), Vector2(w, size.y - 0.5)"), "compass keeps its thin tick line")
	check(Hud.smear_texture() == smear, "smear texture is loaded once and shared")

	# --- AC-4: tracker entry boxes removed, one smear behind the whole tracker
	hud.tracker.visible = true
	hud.tracker_title.text = "◆  A Letter at Eastwind Shrine"
	hud.tracker_step.text = "A long quest step that wraps onto two lines in the tracker   2/4"
	await _frames(3)
	var title_row := hud.tracker.get_child(0) as PanelContainer
	var step_row := hud.tracker.get_child(1) as PanelContainer
	check(title_row != null and title_row.get_theme_stylebox("panel") is StyleBoxEmpty \
		and step_row != null and step_row.get_theme_stylebox("panel") is StyleBoxEmpty,
		"tracker entry boxes are gone (StyleBoxEmpty rows)")
	check(hud.tracker_smear != null and hud.tracker_smear.visible and hud.tracker_smear.texture == smear,
		"one ink smear is shown behind the tracker")
	var tr := hud.tracker.get_global_rect()
	var sr := hud.tracker_smear.get_global_rect()
	check(sr.encloses(tr) and sr.position.x <= tr.position.x - 10.0 and sr.end.x >= tr.end.x + 10.0,
		"tracker smear covers the whole tracker with >= 10 px side padding (tracker %s, smear %s)" % [str(tr), str(sr)])
	check(is_equal_approx(title_row.get_theme_stylebox("panel").content_margin_left, 14.0) \
		and is_equal_approx(title_row.get_theme_stylebox("panel").content_margin_top, 6.0),
		"tracker rows keep the old 14 x 6 px text padding so text stays put")
	hud.tracker.visible = false
	await _frames(1)
	check(not hud.tracker_smear.visible, "tracker smear hides with the tracker")

	# --- AC-5: banner has a soft dark ink smear and a 34 px+ title_font
	hud.banner_line("ENTERING", "Tidewatch Terrace")
	await _frames(2)
	var bstyle := hud.banner.get_theme_stylebox("panel")
	check(bstyle is StyleBoxTexture and (bstyle as StyleBoxTexture).texture == smear \
		and (bstyle as StyleBoxTexture).modulate_color.a >= 0.6,
		"banner paints a soft dark ink smear behind it (alpha %.2f)" % ((bstyle as StyleBoxTexture).modulate_color.a if bstyle is StyleBoxTexture else -1.0))
	check(hud.banner_site.get_theme_font_size("font_size") >= 34 and hud.banner_site.get_theme_font("font") == UiTheme.title_font(),
		"banner title uses title_font() at %d px (>= 34)" % hud.banner_site.get_theme_font_size("font_size"))
	# --- Story 019 AC-1: the smear is an original ink-wash brush stroke PNG, lighter in the
	# middle and about half as dark as the old radial smear
	var st_img := Image.load_from_file(ProjectSettings.globalize_path("res://assets/ui/hud/ink_stroke.png"))
	check(st_img != null, "tools/recolor_hud_textures.gd generated ink_stroke.png")
	if st_img != null:
		st_img.convert(Image.FORMAT_RGBA8)
		var sw := st_img.get_width()
		var sh := st_img.get_height()
		var neutral := true
		var max_a := 0.0
		for y in sh:
			for x in sw:
				var c := st_img.get_pixel(x, y)
				if c.a > 0.02:
					max_a = maxf(max_a, c.a)
					if absf(c.r - 1.0) > 0.01 or absf(c.g - 1.0) > 0.01 or absf(c.b - 1.0) > 0.01:
						neutral = false
		check(neutral and sw == 192 and sh == 48, "ink_stroke.png is neutral white %dx%d (tinted dark ink by callers)" % [sw, sh])
		check(max_a >= 0.40 and max_a <= 0.62, "ink_stroke.png is about half as dark as the old 0.95 smear (max alpha %.2f)" % max_a)
		var mid_sum := 0.0
		var mid_n := 0
		var band_sum := 0.0
		var band_n := 0
		for y in sh:
			var ay := float(y) / float(sh - 1)
			for x in range(36, sw - 36):
				var a := st_img.get_pixel(x, y).a
				if absf(ay - 0.5) <= 0.12:
					mid_sum += a
					mid_n += 1
				elif absf(ay - 0.5) >= 0.22 and absf(ay - 0.5) <= 0.38:
					band_sum += a
					band_n += 1
		var mid_a := mid_sum / float(maxi(mid_n, 1))
		var band_a := band_sum / float(maxi(band_n, 1))
		check(mid_a > 0.10 and mid_a < band_a, "ink_stroke.png wash is lighter in the middle (centre %.2f < band %.2f)" % [mid_a, band_a])
		var head_dense := false
		for y in sh:
			if st_img.get_pixel(10, y).a > max_a * 0.7:
				head_dense = true
		var head_ragged := st_img.get_pixel(2, sh / 2).a <= 0.02
		var dry_tail := st_img.get_pixel(sw - 2, sh / 2).a < max_a * 0.5
		check(head_dense and head_ragged and dry_tail, "ink_stroke.png has a ragged dense head and a dry-brush tail (head col 10 dense %s, col 2 alpha %.2f, right edge alpha %.2f)" % [str(head_dense), st_img.get_pixel(2, sh / 2).a, st_img.get_pixel(sw - 2, sh / 2).a])
		check(UiTheme.HUD_STROKE_MARGIN_X == 36 and UiTheme.HUD_STROKE_MARGIN_Y == 16 and hud.tracker_smear is NinePatchRect and hud.tracker_smear.patch_margin_left == 36,
			"smear 9-slice margins 36 x 16 keep the dry ends fixed")

	# --- Story 018: every smear tint is dark ink (luminance < 0.2), never white
	var bcol := (bstyle as StyleBoxTexture).modulate_color if bstyle is StyleBoxTexture else Color.WHITE
	var tcol := hud.tracker_smear.modulate
	for pair in [["banner", bcol], ["tracker", tcol], ["compass", hud.compass.BG]]:
		var c: Color = pair[1]
		check(c.get_luminance() < 0.2, "%s smear tint is dark ink (luminance %.3f < 0.2, alpha %.2f)" % [pair[0], c.get_luminance(), c.a])
	check(bcol == Color(UiTheme.INK, 0.88), "banner smear is UiTheme.INK at alpha 0.88 (%s)" % str(bcol))
	check(tcol == Color(UiTheme.INK, 0.80), "tracker smear is UiTheme.INK at alpha 0.80 (%s)" % str(tcol))

	# --- Story 019 AC-2: hotbar selected ring + cooldown ring, no filled disc
	check(not src.contains("draw_colored_polygon(pts") and src.contains("_draw_cooldown_ring") and src.contains("_draw_selected_ring") and src.contains("_brushed_ring"),
		"hotbar draws thin brushed rings for the selected slot and the cooldown (no filled cooldown polygon)")
	check(not src.contains("_slot_sel"), "selected slot no longer uses the heavy glowing filled slot texture")

	# --- Story 019 AC-3 + Story 022 AC-2: weapon/armor panel uses the dense ink
	# brush-stroke style (clearly darker), and its text stays normal-bright
	var dense := Hud.dense_smear_texture()
	var eq_style := hud.equipment.get_theme_stylebox("panel")
	check(dense is Texture2D and dense.resource_path.ends_with("assets/ui/hud/ink_stroke_dense.png") and dense != smear,
		"dense smear is its own brush stroke (%s)" % (dense.resource_path if dense != null else "null"))
	check(eq_style is StyleBoxTexture and (eq_style as StyleBoxTexture).texture == dense \
		and (eq_style as StyleBoxTexture).modulate_color.a >= 0.9 \
		and (eq_style as StyleBoxTexture).modulate_color.get_luminance() < 0.2 \
		and (eq_style as StyleBoxTexture).content_margin_right >= 40.0,
		"weapon/armor panel background is the dense ink brush-stroke style (%s), right margin %.0f clears the dry tail" % [str(eq_style), (eq_style as StyleBoxTexture).content_margin_right if eq_style is StyleBoxTexture else -1.0])
	var dense_img := Image.load_from_file(ProjectSettings.globalize_path("res://assets/ui/hud/ink_stroke_dense.png"))
	var old_img := Image.load_from_file(ProjectSettings.globalize_path("res://assets/ui/hud/ink_stroke.png"))
	var dense_max := 0.0
	if dense_img != null:
		dense_img.convert(Image.FORMAT_RGBA8)
		for y in dense_img.get_height():
			for x in dense_img.get_width():
				dense_max = maxf(dense_max, dense_img.get_pixel(x, y).a)
	var old_max := 0.0
	if old_img != null:
		old_img.convert(Image.FORMAT_RGBA8)
		for y in old_img.get_height():
			for x in old_img.get_width():
				old_max = maxf(old_max, old_img.get_pixel(x, y).a)
	check(dense_img != null and dense_img.get_width() == 192 and dense_img.get_height() == 48 \
		and dense_max >= 0.75 and dense_max > old_max + 0.25,
		"ink_stroke_dense.png is the same 192x48 stroke with a clearly denser wash (max alpha %.2f vs %.2f)" % [dense_max, old_max])
	check(hud.weapon_label.modulate == Color.WHITE and hud.armor_label.modulate == Color.WHITE \
		and hud.weapon_label.get_theme_color("font_color").get_luminance() >= 0.7 \
		and hud.armor_label.get_theme_color("font_color").get_luminance() >= 0.7,
		"weapon/armor text is normal-bright (modulate %s, font luminance %.2f)" % [str(hud.weapon_label.modulate), hud.weapon_label.get_theme_color("font_color").get_luminance()])

	# --- Story 022 AC-1: one soft ink brush stroke behind the whole vitals block,
	# drawn as a sibling below the vitals stack (no new PanelContainer above health_bar)
	check(hud.vitals_smear != null and hud.vitals_smear is NinePatchRect and hud.vitals_smear.visible \
		and hud.vitals_smear.texture == dense and hud.vitals_smear.modulate == Color(UiTheme.INK, UiTheme.HUD_DENSE_ALPHA) \
		and hud.vitals_smear.patch_margin_left == UiTheme.HUD_STROKE_MARGIN_X and hud.vitals_smear.patch_margin_top == UiTheme.HUD_STROKE_MARGIN_Y,
		"vitals smear is one dense ink brush stroke NinePatchRect behind the block (tint %s)" % str(hud.vitals_smear.modulate if hud.vitals_smear != null else Color.TRANSPARENT))
	var vp_rect := hud.vitals_panel.get_global_rect()
	var vs_rect := hud.vitals_smear.get_global_rect()
	check(vs_rect.encloses(vp_rect) and vs_rect.position.x <= vp_rect.position.x - 10.0 and vs_rect.end.x >= vp_rect.end.x + 36.0,
		"vitals smear covers the whole vitals panel with side overhang (panel %s, smear %s)" % [str(vp_rect), str(vs_rect)])
	var vitals_stack := hud.vitals_panel.get_parent()
	check(hud.vitals_smear.get_parent() == hud.root and vitals_stack != null and hud.vitals_smear.get_index() < vitals_stack.get_index(),
		"vitals smear is a root sibling drawn below the vitals stack")
	var hb_anchor: Node = hud.health_bar
	var panel_anc: Node = null
	while hb_anchor != null:
		if hb_anchor is PanelContainer:
			panel_anc = hb_anchor
			break
		hb_anchor = hb_anchor.get_parent()
	check(panel_anc == hud.vitals_panel and hud.vitals_panel.get_theme_stylebox("panel") is StyleBoxEmpty,
		"first PanelContainer above health_bar is still vitals_panel (no new ancestor)")
	hud.vitals_panel.visible = false
	await _frames(2)
	check(not hud.vitals_smear.visible, "vitals smear hides with the vitals panel")
	hud.vitals_panel.visible = true
	await _frames(2)
	check(hud.vitals_smear.visible and hud.vitals_smear.get_global_rect().encloses(hud.vitals_panel.get_global_rect()),
		"vitals smear shows again with the vitals panel and keeps covering it (visible %s, panel %s, smear %s)" % [str(hud.vitals_smear.visible), str(hud.vitals_panel.get_global_rect()), str(hud.vitals_smear.get_global_rect())])

	# --- Story 022 AC-4: HP/QI labels are brighter than DIM; Stage bright too
	var hp_lbl: Label = _row_label(hud.health_bar)
	var qi_lbl: Label = _row_label(hud.qi_bar)
	check(hp_lbl != null and qi_lbl != null and hp_lbl.text == "HP" and qi_lbl.text == "QI" \
		and hp_lbl.get_theme_color("font_color") == UiTheme.HUD_LABEL \
		and qi_lbl.get_theme_color("font_color") == UiTheme.HUD_LABEL \
		and UiTheme.HUD_LABEL.get_luminance() > UiTheme.DIM.get_luminance() + 0.1,
		"HP/QI labels use the brighter HUD_LABEL ink (lum %.2f > DIM %.2f)" % [UiTheme.HUD_LABEL.get_luminance(), UiTheme.DIM.get_luminance()])
	check(hud.realm_stage.get_theme_color("font_color").get_luminance() > UiTheme.DIM.get_luminance() + 0.1,
		"Stage text is bright over the vitals stroke (lum %.2f)" % hud.realm_stage.get_theme_color("font_color").get_luminance())

	# --- Story 022 AC-3: spell costs sit inside the slot with the cooldown number's
	# dark outline (shared helper) and a dark ink dab behind them
	var slot_box := Rect2(0.0, 0.0, Hud.Hotbar.SLOT, Hud.Hotbar.SLOT)
	var cost_box := Rect2(Vector2(Hud.SPELL_COST_X - 2.0, Hud.SPELL_COST_BASELINE - Hud.SPELL_COST_FONT - 1.0), Vector2(Hud.SPELL_COST_W + 4.0, Hud.SPELL_COST_FONT + 4.0))
	var cost_fit := slot_box.encloses(cost_box) and cost_box.position.x >= 16.0 and cost_box.end.x <= Hud.Hotbar.SLOT - 8.0 and cost_box.end.y <= Hud.Hotbar.SLOT - 8.0
	check(cost_fit, "spell cost box %s sits inside the slot %s clear of the torn edge" % [str(cost_box), str(slot_box)])
	var cost_line := "Hud.SPELL_COST_FONT, cc)"
	var cd_line := "Hud.SPELL_COOLDOWN_FONT, Hud.SPELL_COOLDOWN_COLOR)"
	check(src.contains("func _draw_outlined(") and src.contains(cost_line) and src.contains(cd_line) and src.contains("Hud.SPELL_OUTLINE_OFFSETS") \
		and src.contains("draw_style_box(_cost_badge"),
		"cost and cooldown numbers both draw through the shared dark outline helper, cost over its ink dab")
	check(Hud.SPELL_COST_BADGE.a >= 0.9 and Hud.SPELL_COST_BADGE.get_luminance() < 0.06 and Hud.SPELL_COST_COLOR.get_luminance() >= 0.7,
		"spell cost ink dab is near-opaque dark (alpha %.2f) and cost text bright (lum %.2f)" % [Hud.SPELL_COST_BADGE.a, Hud.SPELL_COST_COLOR.get_luminance()])
	check(hud.hotbar.draw_cost_text, "hotbar draws cost text")
	check(not src.contains("Vector2(SLOT - 26.0, 52)"), "hotbar no longer draws the cost at the torn bottom edge")

	# --- Story 019 AC-5: realm name has a dark outline so it reads over bright grass
	check(hud.realm_label.get_theme_constant("outline_size") >= 3 \
		and hud.realm_label.get_theme_color("font_outline_color").a >= 0.8 \
		and hud.realm_label.get_theme_color("font_outline_color").get_luminance() < 0.1,
		"realm name has a dark text outline (size %d)" % hud.realm_label.get_theme_constant("outline_size"))

	# --- Story 019 AC-4: quest tracker wraps no single word alone and stays clear of the ink edge
	var qdata: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/quests.json"))
	var qfont := hud.tracker_step.get_theme_font("font")
	var qfs := hud.tracker_step.get_theme_font_size("font_size")
	var tfont := hud.tracker_title.get_theme_font("font")
	var tfs := hud.tracker_title.get_theme_font_size("font_size")
	var row_pad := 28.0
	var tr_width := 384.0 - 22.0
	var alone: Array[String] = []
	var wrap_re := RegEx.create_from_string("\\s*\\(\\d+\\)\\s*$")
	for q in qdata:
		if not (q is Dictionary):
			continue
		var texts: Array = [[str((q as Dictionary).get("title", "")), tfont, tfs, "◆  "]]
		for st in (q as Dictionary).get("steps", []):
			if st is Dictionary:
				var txt := str((st as Dictionary).get("text", ""))
				var cnt := int((st as Dictionary).get("count", 1))
				if cnt > 1:
					txt = wrap_re.sub(txt, "") + "   %d/%d" % [cnt, cnt]
				texts.append([txt, qfont, qfs, ""])
		for t in texts:
			var full: String = t[3] + str(t[0])
			var width: float = tr_width - row_pad
			var words := full.split(" ", false)
			var lines: Array[String] = []
			var line := ""
			for w in words:
				var cand: String = str(w) if line == "" else line + " " + str(w)
				if line == "" or (t[1] as Font).get_string_size(cand, HORIZONTAL_ALIGNMENT_LEFT, -1, int(t[2])).x <= width:
					line = cand
				else:
					lines.append(line)
					line = str(w)
			if line != "":
				lines.append(line)
			if lines.size() > 1:
				for ln in lines:
					if ln.split(" ", false).size() == 1:
						alone.append("%s -> '%s'" % [full, ln])
	check(alone.is_empty(), "no quest title/step leaves a single word alone on a wrapped line (%s)" % (str(alone) if not alone.is_empty() else "all fine"))
	check(is_equal_approx(hud.tracker.offset_right, -22.0) and is_equal_approx(hud.tracker.offset_top, 224.0) \
		and tr_width > 298.0 and row_pad >= 12.0 and UiTheme.HUD_STROKE_MARGIN_X <= 36,
		"quest tracker keeps its right edge %.0f and top %.0f (under the minimap), widened left to %.0f px, text clear of the dry ends" % [hud.tracker.offset_right, hud.tracker.offset_top, tr_width])

	# --- AC-6: toast and subtitle sit above hotbar + spell name, clear of each other
	var radio_text := _longest(UiTheme.lines("radio_chatter"))
	var toast_text := "The mist thins and the ward-stones hum along the lantern path."
	for sz in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.size = sz
		await _frames(6)
		hud.say_radio(radio_text)
		hud.toast(toast_text)
		await _frames(3)
		var s: float = hud.root.scale.x
		var name_r := hud.hotbar.name_label.get_global_rect()
		var hot_r := hud.hotbar.get_global_rect()
		var radio_r := hud.radio.get_global_rect()
		var toast_r := hud.toast_label.get_global_rect()
		var tag := "%dx%d" % [sz.x, sz.y]
		check(hud.radio.visible and hud.toast_label.modulate.a > 0.9 and hud.hotbar.name_label.visible,
			"%s: subtitle, toast and spell name are all showing" % tag)
		check(_overlap(radio_r, name_r) <= 0.5 and radio_r.end.y <= name_r.position.y + 0.5,
			"%s: subtitle %s sits above the spell name %s" % [tag, str(radio_r), str(name_r)])
		check(_overlap(toast_r, name_r) <= 0.5 and toast_r.end.y <= name_r.position.y + 0.5,
			"%s: toast %s sits above the spell name" % [tag, str(toast_r)])
		check(_overlap(toast_r, radio_r) <= 0.5, "%s: toast does not overlap the subtitle" % tag)
		check(_overlap(radio_r, hot_r) <= 0.5 and _overlap(toast_r, hot_r) <= 0.5,
			"%s: neither line overlaps the hotbar" % tag)
		check(toast_r.position.y / s > 0.70 * 720.0, "%s: toast sits lower than the old 0.70 anchor (design y %.0f)" % [tag, toast_r.position.y / s])

	main.queue_free()
	await _frames(3)
	current_scene = null
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
