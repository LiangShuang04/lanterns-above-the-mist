extends SceneTree
## HUD theme tests (stories 009 + 013): ink-wash HUD art, 9-slice margins, lantern
## motif, brush-stroke bar fill, selected-slot glow, credits and fonts.
## Run: godot --headless --path . --script res://tests/test_hud_theme.gd

var failures := 0

const HUD := "res://assets/ui/hud/"
const SRC := "res://assets/ui/third_party/crisp_quest/"
const FRAMES := ["panel", "tooltip", "ribbon", "quest_entry", "bar_frame", "slot_empty", "slot_filled", "slot_selected"]
const FLAT_FRAMES := ["panel", "tooltip", "ribbon", "quest_entry", "bar_frame", "slot_empty", "slot_filled"]
const DIMS := {
	"panel": Vector2i(192, 192),
	"tooltip": Vector2i(240, 112),
	"ribbon": Vector2i(480, 112),
	"quest_entry": Vector2i(440, 88),
	"bar_frame": Vector2i(320, 40),
	"slot_empty": Vector2i(96, 96),
	"slot_filled": Vector2i(96, 96),
	"slot_selected": Vector2i(96, 96),
	"bar_fill": Vector2i(49, 25),
}

func _initialize() -> void:
	call_deferred("_run")
	create_timer(40.0).timeout.connect(func():
		push_error("HUD theme tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _img(path: String) -> Image:
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	if img == null:
		return null
	img.convert(Image.FORMAT_RGBA8)
	return img

func _rgb_key(c: Color) -> int:
	var r := clampi(int(round(c.r * 255.0)), 0, 255)
	var g := clampi(int(round(c.g * 255.0)), 0, 255)
	var b := clampi(int(round(c.b * 255.0)), 0, 255)
	return (r << 16) | (g << 8) | b

func _palette(img: Image, x0: int, y0: int, x1: int, y1: int) -> Dictionary:
	var seen := {}
	for y in range(maxi(y0, 0), mini(y1, img.get_height())):
		for x in range(maxi(x0, 0), mini(x1, img.get_width())):
			var c := img.get_pixel(x, y)
			if c.a <= 0.02:
				continue
			seen[_rgb_key(c)] = true
	return seen

func _opaque_count(img: Image) -> int:
	var n := 0
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a > 0.02:
				n += 1
	return n

func _trim_stats(img: Image) -> Dictionary:
	var count := 0
	var lum_sum := 0.0
	var opaque := 0
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.a <= 0.02:
				continue
			opaque += 1
			var l := c.get_luminance()
			if c.r > c.g and c.g > c.b and l > 0.20 and l < 0.85:
				count += 1
				lum_sum += l
	return {"count": count, "avg_lum": lum_sum / maxf(float(count), 1.0), "opaque": opaque}

func _res_path(tex: Texture2D) -> String:
	return tex.resource_path if tex != null else ""

func _style_ok(tag: String, sb: StyleBoxTexture, dim_x: int, dim_y: int) -> void:
	var tex: Texture2D = sb.texture if sb != null else null
	var ok := sb != null and tex != null and tex.get_width() == dim_x and tex.get_height() == dim_y
	if sb != null:
		ok = ok and sb.texture_margin_left > 0 and sb.texture_margin_right > 0 and sb.texture_margin_top > 0 and sb.texture_margin_bottom > 0
		ok = ok and sb.texture_margin_left * 2 < dim_x and sb.texture_margin_right * 2 < dim_x
		ok = ok and sb.texture_margin_top * 2 < dim_y and sb.texture_margin_bottom * 2 < dim_y
		ok = ok and sb.content_margin_left >= 0.0 and sb.content_margin_top >= 0.0
	var m := [0, 0, 0, 0]
	if sb != null:
		m = [sb.texture_margin_left, sb.texture_margin_top, sb.texture_margin_right, sb.texture_margin_bottom]
	check(ok, "%s: 9-slice margins L/T/R/B %d/%d/%d/%d within %dx%d texture" % [tag, m[0], m[1], m[2], m[3], dim_x, dim_y])

func _goldish(c: Color) -> bool:
	var l := c.get_luminance()
	return c.r > c.g and c.g > c.b and l > 0.20 and l < 0.85

func _warm(c: Color) -> bool:
	return c.r > c.g * 1.06 and c.g > c.b * 1.04 and c.get_luminance() > 0.11

func _gold_in_rect(img: Image, x0: int, y0: int, x1: int, y1: int) -> int:
	var n := 0
	for y in range(maxi(y0, 0), mini(y1, img.get_height())):
		for x in range(maxi(x0, 0), mini(x1, img.get_width())):
			if _goldish(img.get_pixel(x, y)):
				n += 1
	return n

func _warm_in_rect(img: Image, x0: int, y0: int, x1: int, y1: int) -> Dictionary:
	var n := 0
	var levels := {}
	var min_l := 1.0
	var max_l := 0.0
	for y in range(maxi(y0, 0), mini(y1, img.get_height())):
		for x in range(maxi(x0, 0), mini(x1, img.get_width())):
			var c := img.get_pixel(x, y)
			if _warm(c):
				n += 1
				var l := c.get_luminance()
				min_l = minf(min_l, l)
				max_l = maxf(max_l, l)
				levels[int(round(l * 100.0))] = true
	return {"count": n, "levels": levels.size(), "min_lum": min_l, "max_lum": max_l}

func _alpha_col(img: Image, x: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(img.get_height())
	for y in img.get_height():
		out[y] = img.get_pixel(x, y).a
	return out

func _alpha_sum_col(img: Image, x: int) -> float:
	var s := 0.0
	for y in img.get_height():
		s += img.get_pixel(x, y).a
	return s

func _line_info(img: Image, x: int, rows: int) -> Dictionary:
	var thickness := 0
	var max_lum := 0.0
	for y in range(0, mini(rows, img.get_height())):
		var c := img.get_pixel(x, y)
		if _goldish(c):
			thickness += 1
			max_lum = maxf(max_lum, c.get_luminance())
	return {"thickness": thickness, "lum": max_lum}

func _run() -> void:
	# AC-1: every output texture exists, loads as a Texture2D, right size, original alpha kept
	var all_ok := true
	for key in DIMS:
		var name := str(key)
		var path: String = HUD + name + ".png"
		var tex := load(path) as Texture2D if ResourceLoader.exists(path) else null
		var dim: Vector2i = DIMS[key]
		var img := _img(path)
		var ok := tex != null and img != null and tex.get_width() == dim.x and tex.get_height() == dim.y and img.get_width() == dim.x and img.get_height() == dim.y
		if not ok:
			all_ok = false
		check(ok, "texture %s.png loads at %dx%d" % [name, dim.x, dim.y])
	check(all_ok, "all %d HUD textures load" % DIMS.size())

	var src_panel := _img(SRC + "panel.png")
	check(src_panel != null and src_panel.get_pixel(96, 96).r > src_panel.get_pixel(96, 96).g and src_panel.get_pixel(96, 96).g > src_panel.get_pixel(96, 96).b, "source panel.png still the original brown wood (untouched)")

	var alpha_ok := true
	for pair in [["panel", "panel"], ["tooltip", "tooltip"], ["ribbon", "ribbon"], ["quest_entry", "quest_entry"], ["bar_frame", "bar_frame"], ["slot_empty", "slot"], ["slot_filled", "slot_hover"], ["slot_selected", "slot_selected"]]:
		var out_img := _img(HUD + pair[0] + ".png")
		var src_img := _img(SRC + pair[1] + ".png")
		var same := out_img != null and src_img != null and _opaque_count(out_img) == _opaque_count(src_img)
		if not same:
			alpha_ok = false
			print("  alpha mismatch ", pair[0], " ", _opaque_count(out_img), " vs ", _opaque_count(src_img))
	check(alpha_ok, "source silhouette kept on the 8 frame textures")
	var qe_out := _img(HUD + "quest_entry.png")
	var qe_src := _img(SRC + "quest_entry.png")
	check(qe_out != null and qe_src != null and is_equal_approx(qe_out.get_pixel(220, 44).a, qe_src.get_pixel(220, 44).a), "quest_entry keeps its translucent alpha (%.2f)" % (qe_out.get_pixel(220, 44).a if qe_out != null else -1.0))

	# flat ink body, thin gold line, no wood grain / studs (only ink, inner shadow, one gold per texture)
	for name in FRAMES:
		var img := _img(HUD + name + ".png")
		if name != "slot_selected":
			var pal := _palette(img, 0, 0, img.get_width(), img.get_height())
			check(pal.size() <= 3, "%s.png: flat palette of %d colours (ink, inner shadow, gold; no grain or studs)" % [name, pal.size()])
		var inset := mini(16, img.get_height() / 4)
		if name == "ribbon":
			inset = 28
		var body := _palette(img, inset, inset, img.get_width() - inset, img.get_height() - inset)
		var body_ok := body.size() == 1
		var body_lum := 1.0
		if body_ok:
			var c := img.get_pixel(img.get_width() / 2, img.get_height() / 2)
			body_lum = c.get_luminance()
			body_ok = body_lum < 0.12 and c.r < 0.12 and c.g < 0.12 and c.b < 0.12
		check(body_ok, "%s.png: interior is one flat dark ink colour (lum %.3f, %d colours)" % [name, body_lum, body.size()])
		if name != "slot_selected":
			var ts := _trim_stats(img)
			var frac: float = float(ts.count) / maxf(float(ts.opaque), 1.0)
			check(ts.count > 20 and frac <= 0.20, "%s.png: thin muted-gold trim (%d px, %.1f%% of body)" % [name, ts.count, frac * 100.0])

	# AC-1 + AC-2: panel ink-wash edge, thin gold line, corner lantern, ~70 % interior
	var pimg := _img(HUD + "panel.png")
	var pw := pimg.get_width()
	var ph := pimg.get_height()
	var center_a := pimg.get_pixel(pw / 2, ph / 2).a
	check(absf(center_a - 0.70) <= 0.04, "panel interior is about 70%% opaque (centre alpha %.2f)" % center_a)
	var interior_flat := true
	var interior_a := pimg.get_pixel(30, 30).a
	for y in range(24, ph - 24, 7):
		for x in range(24, pw - 24, 7):
			if absf(pimg.get_pixel(x, y).a - interior_a) > 0.01:
				interior_flat = false
	check(interior_flat and absf(interior_a - 0.70) <= 0.04, "panel interior alpha is uniform ~70%% away from the edge (%.2f)" % interior_a)
	var rim_min := 1.0
	var rim_max := 0.0
	for x in range(24, pw - 24):
		var a := pimg.get_pixel(x, 0).a
		rim_min = minf(rim_min, a)
		rim_max = maxf(rim_max, a)
	check(rim_max - rim_min > 0.05 and rim_min > 0.02 and rim_max < 0.95, "panel: soft irregular ink-wash rim on the outer edge (alpha %.2f..%.2f)" % [rim_min, rim_max])
	var wash_levels := {}
	var wash_min := 1.0
	var wash_max := 0.0
	for x in range(24, pw - 24):
		var a := pimg.get_pixel(x, 7).a
		wash_levels[int(round(a * 100.0))] = true
		wash_min = minf(wash_min, a)
		wash_max = maxf(wash_max, a)
	check(wash_levels.size() >= 3 and wash_max - wash_min > 0.02, "panel: ink-wash band varies irregularly inside the gold line (alpha %.2f..%.2f, %d levels)" % [wash_min, wash_max, wash_levels.size()])
	var motif_n := _gold_in_rect(pimg, 7, 5, 15, 16)
	check(motif_n >= 15, "panel: small original lantern motif in the top-left corner (%d gold px)" % motif_n)
	var other_n := _gold_in_rect(pimg, pw - 16, 6, pw - 6, 16) + _gold_in_rect(pimg, 6, ph - 16, 16, ph - 6) + _gold_in_rect(pimg, pw - 16, ph - 16, pw - 6, ph - 6)
	check(other_n == 0, "panel: motif in one corner only (%d gold px in the other three)" % other_n)
	check(UiTheme.HUD_PANEL_MARGIN >= 20, "panel: 9-slice margin %d px covers the lantern motif so it cannot stretch" % UiTheme.HUD_PANEL_MARGIN)

	# AC-3: bar fill is a neutral brush stroke tapering in its fixed right 8 px slice
	var bf := _img(HUD + "bar_fill.png")
	var neutral := true
	var bf_lum := 1.0
	var bf_spread := 0.0
	for y in bf.get_height():
		for x in bf.get_width():
			var c := bf.get_pixel(x, y)
			if c.a > 0.5:
				var spread := maxf(c.r, maxf(c.g, c.b)) - minf(c.r, minf(c.g, c.b))
				bf_spread = maxf(bf_spread, spread)
				bf_lum = minf(bf_lum, c.get_luminance())
				if spread > 0.02 or c.get_luminance() < 0.7:
					neutral = false
	check(neutral, "bar_fill.png is neutral light grey (min lum %.2f, max channel spread %.3f)" % [bf_lum, bf_spread])
	var bw := bf.get_width()
	var body_col := _alpha_col(bf, 24)
	var center_same := true
	for x in range(8, bw - 8):
		if _alpha_col(bf, x) != body_col:
			center_same = false
	check(center_same, "bar_fill.png: centre columns 8..%d share one alpha profile (uniform under 9-slice stretch)" % (bw - 9))
	var sum_body := _alpha_sum_col(bf, 24)
	var sum_head := _alpha_sum_col(bf, 0)
	var sum_41 := _alpha_sum_col(bf, 41)
	var sum_44 := _alpha_sum_col(bf, 44)
	var sum_48 := _alpha_sum_col(bf, 48)
	check(sum_head > 0.2 and sum_head < sum_body * 0.75, "bar_fill.png: rounded brush head at the start (%.1f vs body %.1f)" % [sum_head, sum_body])
	check(sum_48 > 0.05 and sum_48 < sum_body * 0.35 and sum_44 < sum_41 and sum_48 < sum_44, "bar_fill.png: brush stroke tapers at its right end (alpha sum 41:%.1f > 44:%.1f > 48:%.1f, body %.1f)" % [sum_41, sum_44, sum_48, sum_body])
	check(UiTheme.HUD_BAR_FILL_MARGIN_X == 8 and UiTheme.HUD_BAR_FILL_MARGIN_Y == 6, "bar_fill: 9-slice margins %dx%d keep the taper in the fixed 8 px end slice" % [UiTheme.HUD_BAR_FILL_MARGIN_X, UiTheme.HUD_BAR_FILL_MARGIN_Y])

	# AC-4: slots: empty/filled stay quiet, selected gets a soft warm lantern glow (same thin line)
	var s_empty := _img(HUD + "slot_empty.png")
	var s_filled := _img(HUD + "slot_filled.png")
	var s_sel := _img(HUD + "slot_selected.png")
	var st_e := _trim_stats(s_empty)
	var st_f := _trim_stats(s_filled)
	check(st_e.count > 100 and st_e.opaque > 5000, "empty slot frame present: %d gold px on %d opaque px" % [st_e.count, st_e.opaque])
	var sw := s_sel.get_width()
	var sh := s_sel.get_height()
	var glow_e := _warm_in_rect(s_empty, 6, 6, sw - 6, sh - 6)
	var glow_f := _warm_in_rect(s_filled, 6, 6, sw - 6, sh - 6)
	var glow_s := _warm_in_rect(s_sel, 6, 6, sw - 6, sh - 6)
	check(int(glow_e.count) == 0 and int(glow_f.count) == 0, "empty and filled slots stay quiet (no warm glow: %d / %d px)" % [int(glow_e.count), int(glow_f.count)])
	var sel_inner := _warm_in_rect(s_sel, 20, 20, sw - 20, sh - 20)
	check(int(sel_inner.count) == 0, "selected slot: glow stays out of the quiet interior (%d warm px)" % int(sel_inner.count))
	check(int(glow_s.count) >= 30 and int(glow_s.levels) >= 3 and float(glow_s.max_lum) - float(glow_s.min_lum) > 0.04, "selected slot: soft graduated warm lantern glow in the border (%d warm px, lum %.2f..%.2f, %d levels)" % [int(glow_s.count), float(glow_s.min_lum), float(glow_s.max_lum), int(glow_s.levels)])
	var line_e := _line_info(s_empty, sw / 2, 5)
	var line_f := _line_info(s_filled, sw / 2, 5)
	var line_s := _line_info(s_sel, sw / 2, 5)
	check(int(line_e.thickness) >= 1 and int(line_e.thickness) <= 4 and int(line_f.thickness) >= 1 and int(line_f.thickness) <= 4 and int(line_s.thickness) == int(line_f.thickness), "selected slot: same thin line as filled, not a thicker box (empty %d, filled %d, selected %d px)" % [int(line_e.thickness), int(line_f.thickness), int(line_s.thickness)])
	check(float(line_e.lum) < float(line_f.lum) and float(line_f.lum) < float(line_s.lum), "slot line builds up empty %.2f < filled %.2f < selected %.2f" % [float(line_e.lum), float(line_f.lum), float(line_s.lum)])

	# AC-5: credits line and AC-6: preview clips or wraps text
	var credits := FileAccess.open("res://CREDITS.md", FileAccess.READ)
	var credits_text := credits.get_as_text() if credits != null else ""
	var credit_line := "Crisp Quest Free Theme by Anipixels - https://anipixels.itch.io/crisp-quest - CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/). Changes made: recoloured, wood texture and studs removed, ink edge and motif added."
	check(credits_text.contains(credit_line), "CREDITS.md carries the exact CC BY 4.0 credit and changes line")
	var preview_text := FileAccess.open("res://tools/hud_theme_preview.gd", FileAccess.READ)
	var pv := preview_text.get_as_text() if preview_text != null else ""
	check(pv.contains("clip_text") or pv.contains("autowrap_mode"), "hud_theme_preview.gd clips or wraps text inside panels")

	# AC-2: helpers and 9-slice margins
	var panel := UiTheme.panel_style()
	_style_ok("panel_style()", panel, 192, 192)
	check(panel != null and _res_path(panel.texture).ends_with("assets/ui/hud/panel.png"), "panel_style() uses hud/panel.png")
	var empty_style := UiTheme.slot_style("empty")
	var filled_style := UiTheme.slot_style("filled")
	var sel_style := UiTheme.slot_style("selected")
	_style_ok("slot_style(empty)", empty_style, 96, 96)
	_style_ok("slot_style(filled)", filled_style, 96, 96)
	_style_ok("slot_style(selected)", sel_style, 96, 96)
	var slot_paths := [_res_path(empty_style.texture), _res_path(filled_style.texture), _res_path(sel_style.texture)]
	check(slot_paths[0].ends_with("slot_empty.png") and slot_paths[1].ends_with("slot_filled.png") and slot_paths[2].ends_with("slot_selected.png"), "slot_style states map to their own textures")
	var unknown_style := UiTheme.slot_style("bogus")
	check(unknown_style != null and empty_style != null and unknown_style.texture != null and unknown_style.texture == empty_style.texture, "slot_style unknown state falls back to the quiet empty frame")
	var bar_frame := UiTheme.bar_frame_style()
	_style_ok("bar_frame_style()", bar_frame, 320, 40)
	check(bar_frame != null and _res_path(bar_frame.texture).ends_with("bar_frame.png"), "bar_frame_style() uses hud/bar_frame.png")
	var tint := Color(0.76, 0.34, 0.27)
	var bar_fill := UiTheme.bar_fill_style(tint)
	_style_ok("bar_fill_style(color)", bar_fill, 49, 25)
	check(bar_fill != null and bar_fill.modulate_color == tint and _res_path(bar_fill.texture).ends_with("bar_fill.png"), "bar_fill_style(color) tints hud/bar_fill.png with %s" % str(tint))
	var entry := UiTheme.entry_style()
	_style_ok("entry_style()", entry, 440, 88)
	check(entry != null and _res_path(entry.texture).ends_with("quest_entry.png"), "entry_style() uses hud/quest_entry.png")

	# AC-2: fonts: Ma Shan Zheng for titles 26 px+, Shippori Mincho for 14-24 px, SystemFont body
	var title_font := UiTheme.title_font()
	var heading_font := UiTheme.heading_font()
	var body_font := UiTheme.font()
	check(title_font != null and title_font is FontFile and title_font.resource_path.ends_with("assets/ui/fonts/MaShanZheng-Latin.ttf"), "title_font() loads MaShanZheng-Latin.ttf (%s)" % (title_font.resource_path if title_font != null else "null"))
	check(UiTheme.title_font() == title_font, "title_font() is cached")
	check(heading_font != null and heading_font is FontFile and heading_font.resource_path.ends_with("assets/ui/fonts/ShipporiMincho-Latin.ttf"), "heading_font() loads ShipporiMincho-Latin.ttf (%s)" % (heading_font.resource_path if heading_font != null else "null"))
	check(UiTheme.heading_font() == heading_font, "heading_font() is cached")
	check(heading_font != title_font and heading_font != body_font and title_font != body_font, "title, heading and body fonts are distinct")
	var title_size := title_font.get_string_size("Lanterns", HORIZONTAL_ALIGNMENT_LEFT, -1, 32)
	check(title_size.x > 0.0 and title_size.y > 0.0, "title_font() measures text at 32 px: %s" % str(title_size))
	var heading_size := heading_font.get_string_size("Cultivation", HORIZONTAL_ALIGNMENT_LEFT, -1, 18)
	check(heading_size.x > 0.0 and heading_size.y > 0.0, "heading_font() measures text at 18 px: %s" % str(heading_size))
	check(body_font is SystemFont and UiTheme.theme().default_font == body_font, "body font unchanged: theme() still uses the shared SystemFont")
	var old_panel := UiTheme.theme().get_stylebox("panel", "PanelContainer")
	check(old_panel is StyleBoxFlat and not old_panel is StyleBoxTexture, "existing theme() panel is not restyled (still StyleBoxFlat)")
	check(credits_text.contains("Ma Shan Zheng, Copyright 2018 The Ma Shan Zheng Project Authors, SIL OFL 1.1, subset to Latin") and credits_text.contains("Shippori Mincho, Copyright 2021 The Shippori Mincho Project Authors, SIL OFL 1.1, subset to Latin") and not credits_text.contains("Cinzel"), "CREDITS.md credits the Latin subsets and no longer lists Cinzel")

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
