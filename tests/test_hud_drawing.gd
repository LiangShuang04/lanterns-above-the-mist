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
		var frame := bar.get_parent() as PanelContainer
		var fstyle: StyleBox = frame.get_theme_stylebox("panel") if frame != null else null
		var ok := fstyle is StyleBoxTexture and (fstyle as StyleBoxTexture).texture != null \
			and (fstyle as StyleBoxTexture).texture.resource_path.ends_with("bar_frame.png") \
			and (fstyle as StyleBoxTexture).modulate_color.a >= 0.2 and (fstyle as StyleBoxTexture).modulate_color.a <= 0.65
		check(ok, "%s bar keeps only a faint bar_frame stroke (alpha %.2f)" % [pair[0], (fstyle as StyleBoxTexture).modulate_color.a if fstyle is StyleBoxTexture else -1.0])
	check(hud.health_bar is DamageBar and hud.qi_bar is DamageBar, "HP and QI stay DamageBar")

	# --- AC-3: compass is 40 % narrower, faint smear, no slab
	check(absf(hud.compass.size.x - 240.0) <= 0.5, "compass is 240 px wide, 40 %% narrower than 400 (size %s, offsets %s..%s)" % [str(hud.compass.size), str(hud.compass.offset_left), str(hud.compass.offset_right)])
	check(hud.compass.BG.a <= 0.65 and hud.compass.BG.a > 0.2, "compass smear is faint (ink alpha %.2f)" % hud.compass.BG.a)
	check(hud.compass._smear == smear and smear is GradientTexture2D, "compass uses the one cached GradientTexture2D smear")
	check(not src.contains("draw_rect(Rect2(Vector2.ZERO, size), BG)") and src.contains("draw_texture_rect(_smear"),
		"compass draws the smear texture, not a slab rect")
	check(src.contains("draw_line(Vector2(0, size.y - 0.5), Vector2(w, size.y - 0.5)"), "compass keeps its thin tick line")
	check(Hud.smear_texture() == smear, "smear texture is built once and shared")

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
	var grad := smear.gradient
	check(grad.get_color(0).a >= 0.8 and grad.get_color(grad.get_point_count() - 1).a <= 0.05,
		"smear gradient fades softly to transparent")

	# --- Story 018: every smear tint is dark ink (luminance < 0.2), never white
	var bcol := (bstyle as StyleBoxTexture).modulate_color if bstyle is StyleBoxTexture else Color.WHITE
	var tcol := hud.tracker_smear.modulate
	for pair in [["banner", bcol], ["tracker", tcol], ["compass", hud.compass.BG]]:
		var c: Color = pair[1]
		check(c.get_luminance() < 0.2, "%s smear tint is dark ink (luminance %.3f < 0.2, alpha %.2f)" % [pair[0], c.get_luminance(), c.a])
	check(bcol == Color(UiTheme.INK, 0.88), "banner smear is UiTheme.INK at alpha 0.88 (%s)" % str(bcol))
	check(tcol == Color(UiTheme.INK, 0.80), "tracker smear is UiTheme.INK at alpha 0.80 (%s)" % str(tcol))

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
