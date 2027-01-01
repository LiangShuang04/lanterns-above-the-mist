extends SceneTree
## HUD theme tests (stories 009 + 013 + 015): torn ink-wash HUD art, no outlines, soft
## uneven alpha edges, 9-slice margins, lantern mark, brush-stroke bar fill, faint ink
## bar frame, quiet slots with a selected-slot glow, credits and fonts.
## Run: godot --headless --path . --script res://tests/test_hud_theme.gd

var failures := 0

const HUD := "res://assets/ui/hud/"
const SRC := "res://assets/ui/third_party/crisp_quest/"
const FRAMES := ["panel", "tooltip", "ribbon", "quest_entry", "bar_frame", "slot_empty", "slot_filled", "slot_selected"]
const PANELS := ["panel", "tooltip", "ribbon", "quest_entry"]
const SLOTS := ["slot_empty", "slot_filled", "slot_selected"]
const MARGINS := {
	"panel": 20,
	"tooltip": 20,
	"ribbon": 20,
	"quest_entry": 16,
	"slot_empty": 16,
	"slot_filled": 16,
	"slot_selected": 16,
}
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
const SRC_OF := {
	"panel": "panel",
	"tooltip": "tooltip",
	"ribbon": "ribbon",
	"quest_entry": "quest_entry",
	"slot_empty": "slot",
	"slot_filled": "slot_hover",
	"slot_selected": "slot_selected",
}
const OPACITY := 0.70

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

func _opaque_count(img: Image) -> int:
	var n := 0
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).a > 0.02:
				n += 1
	return n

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

func _dark_ink(c: Color) -> bool:
	return c.get_luminance() < 0.12 and c.r < 0.12 and c.g < 0.12 and c.b < 0.12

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

func _top_depth(img: Image) -> Array[int]:
	var out: Array[int] = []
	for x in img.get_width():
		var d := img.get_height()
		for y in img.get_height():
			if img.get_pixel(x, y).a > 0.02:
				d = y
				break
		out.append(d)
	return out

func _soft_col(img: Image, x: int, rows: int) -> Dictionary:
	var first_a := 1.0
	var seen_first := false
	var levels := {}
	var soft := 0
	for y in range(0, mini(rows, img.get_height())):
		var a := img.get_pixel(x, y).a
		if a > 0.02:
			if not seen_first:
				seen_first = true
				first_a = a
			if a < 0.60:
				levels[int(round(a * 100.0))] = true
				soft += 1
	return {"first_a": first_a, "levels": levels.size(), "soft": soft}

func _is_motif(x: int, y: int) -> bool:
	return x >= 7 and x < 15 and y >= 5 and y < 16

func _nine_slice_img(src: Image, mx: int, my: int, tw: int, th: int) -> Image:
	var w := src.get_width()
	var h := src.get_height()
	var out := Image.create(tw, th, false, Image.FORMAT_RGBA8)
	for ty in th:
		var sy := ty
		if ty >= th - my:
			sy = h - (th - ty)
		elif ty >= my:
			sy = my + int(float(ty - my) * float(h - 2 * my) / float(th - 2 * my))
		for tx in tw:
			var sx := tx
			if tx >= tw - mx:
				sx = w - (tw - tx)
			elif tx >= mx:
				sx = mx + int(float(tx - mx) * float(w - 2 * mx) / float(tw - 2 * mx))
			out.set_pixel(tx, ty, src.get_pixel(clampi(sx, 0, w - 1), clampi(sy, 0, h - 1)))
	return out

func _check_stretch(name: String, img: Image, tw: int) -> void:
	var mx: int = MARGINS[name]
	var my: int = mx
	var h := img.get_height()
	var w := img.get_width()
	var sim := _nine_slice_img(img, mx, my, tw, h)
	var corners_ok := true
	for ty in my:
		for tx in mx:
			if sim.get_pixel(tx, ty) != img.get_pixel(tx, ty):
				corners_ok = false
			if sim.get_pixel(tw - 1 - tx, ty) != img.get_pixel(w - 1 - tx, ty):
				corners_ok = false
			if sim.get_pixel(tx, h - 1 - ty) != img.get_pixel(tx, h - 1 - ty):
				corners_ok = false
			if sim.get_pixel(tw - 1 - tx, h - 1 - ty) != img.get_pixel(w - 1 - tx, h - 1 - ty):
				corners_ok = false
	check(corners_ok, "%s @%dpx: 9-slice keeps the torn corners fixed" % [name, tw])
	var depths: Array[int] = []
	var dmin := 999
	var dmax := -1
	for x in range(mx, tw - mx):
		var d := h
		for y in h:
			if sim.get_pixel(x, y).a > 0.02:
				d = y
				break
		depths.append(d)
		dmin = mini(dmin, d)
		dmax = maxi(dmax, d)
	var max_step := 0
	for i in range(1, depths.size()):
		max_step = maxi(max_step, absi(depths[i] - depths[i - 1]))
	check(max_step <= 1, "%s @%dpx: edge strip has no stretched tear (adjacent boundary step %d px, depth %d..%d)" % [name, tw, max_step, dmin, dmax])
	check(dmax - dmin >= 1, "%s @%dpx: stretched edge strip keeps gentle torn variation (depth %d..%d)" % [name, tw, dmin, dmax])
	var period := 0
	var half := depths.size() / 2
	for p in range(8, half):
		var same := true
		for i in range(0, depths.size() - p):
			if depths[i] != depths[i + p]:
				same = false
				break
		if same:
			period = p
			break
	check(period == 0, "%s @%dpx: no repeating tear pattern across the stretched width" % [name, tw])
	var sc := _soft_col(sim, tw / 2, 24)
	check(sc.first_a <= 0.45 and int(sc.levels) >= 3, "%s @%dpx: stretched edge stays soft (first alpha %.2f, %d levels)" % [name, tw, sc.first_a, int(sc.levels)])

func _run() -> void:
	# AC-1: every output texture exists, loads as a Texture2D, right size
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

	# AC-1: torn ink-wash silhouette, NO outline/gold line, soft uneven alpha edge, ~70 % interior
	for name in PANELS:
		var img := _img(HUD + name + ".png")
		var w := img.get_width()
		var h := img.get_height()
		var src := _img(SRC + SRC_OF[name] + ".png")
		check(_opaque_count(img) != _opaque_count(src), "%s.png: torn silhouette differs from the clean source frame (%d vs %d px)" % [name, _opaque_count(img), _opaque_count(src)])
		# no outline / trim: every non-motif pixel is flat dark ink, no gold
		var pal := {}
		var bright := 0
		var gold_out := 0
		for y in h:
			for x in w:
				var c := img.get_pixel(x, y)
				if c.a <= 0.02:
					continue
				if name == "panel" and _is_motif(x, y):
					continue
				pal[_rgb_key(c)] = true
				if not _dark_ink(c):
					bright += 1
				if _goldish(c):
					gold_out += 1
		check(pal.size() == 1 and bright == 0, "%s.png: flat ink body, no outline, trim, shadow or grain (%d colour)" % [name, pal.size()])
		check(gold_out == 0, "%s.png: no gold line on the frame (%d gold px outside the lantern)" % [name, gold_out])
		# interior about 70 % opaque and uniform
		var center_a := img.get_pixel(w / 2, h / 2).a
		check(absf(center_a - OPACITY) <= 0.04, "%s.png: interior is about 70%% opaque (centre alpha %.2f)" % [name, center_a])
		var inset := 26
		var interior_a := img.get_pixel(inset + 4, inset + 4).a
		var uniform := true
		for y in range(inset, h - inset, 4):
			for x in range(inset, w - inset, 4):
				if absf(img.get_pixel(x, y).a - interior_a) > 0.01:
					uniform = false
		check(uniform and absf(interior_a - OPACITY) <= 0.04, "%s.png: interior alpha is uniform ~70%% away from the edge (%.2f)" % [name, interior_a])
		# soft uneven alpha edge: soft ramp at a mid column
		var mid := w / 2
		var sc := _soft_col(img, mid, 24)
		check(sc.first_a <= 0.45 and int(sc.levels) >= 3 and int(sc.soft) >= 3, "%s.png: soft uneven alpha edge (first alpha %.2f, %d levels, %d soft rows)" % [name, sc.first_a, int(sc.levels), int(sc.soft)])
		# irregular torn silhouette: boundary depth varies and is ragged in the corners
		var depths := _top_depth(img)
		var dmin := 999
		var dmax := -1
		for d in depths:
			dmin = mini(dmin, d)
			dmax = maxi(dmax, d)
		check(dmax - dmin >= 2, "%s.png: irregular torn silhouette, top boundary depth varies %d..%d px" % [name, dmin, dmax])
		var mg: int = MARGINS[name]
		var ragged := 0
		for x in range(1, mg):
			ragged = maxi(ragged, absi(depths[x] - depths[x - 1]))
		for x in range(w - mg + 1, w):
			ragged = maxi(ragged, absi(depths[x] - depths[x - 1]))
		check(ragged >= 1, "%s.png: ragged tears in the fixed corner margins (max corner step %d px)" % [name, ragged])
		# 9-slice stretch at 260..600 px: no repeats, no stretched tears
		var widths: Array[int] = []
		if w < 260:
			widths.append(260)
		elif w <= 300:
			widths.append(w)
		widths.append(600)
		if name == "panel":
			widths.append(420)
		for tw in widths:
			if tw > w + 4 or tw == 600:
				_check_stretch(name, img, tw)

	# panel lantern mark (kept): one corner only, inside the 9-slice margin
	var pimg := _img(HUD + "panel.png")
	var pw := pimg.get_width()
	var ph := pimg.get_height()
	var motif_n := _gold_in_rect(pimg, 7, 5, 15, 16)
	check(motif_n >= 15, "panel: small original lantern motif in the top-left corner (%d gold px)" % motif_n)
	var other_n := _gold_in_rect(pimg, pw - 16, 6, pw - 6, 16) + _gold_in_rect(pimg, 6, ph - 16, 16, ph - 6) + _gold_in_rect(pimg, pw - 16, ph - 16, pw - 6, ph - 6)
	check(other_n == 0, "panel: motif in one corner only (%d gold px in the other three)" % other_n)
	check(UiTheme.HUD_PANEL_MARGIN >= 20, "panel: 9-slice margin %d px covers the lantern motif so it cannot stretch" % UiTheme.HUD_PANEL_MARGIN)

	# AC-3: bar_fill is one neutral brush stroke with a dry tail in its fixed right 8 px slice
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
	check(sum_48 > 0.05 and sum_48 < sum_body * 0.35 and sum_44 < sum_41 and sum_48 < sum_44, "bar_fill.png: dry brush tail tapers at its right end (alpha sum 41:%.1f > 44:%.1f > 48:%.1f, body %.1f)" % [sum_41, sum_44, sum_48, sum_body])
	check(UiTheme.HUD_BAR_FILL_MARGIN_X == 8 and UiTheme.HUD_BAR_FILL_MARGIN_Y == 6, "bar_fill: 9-slice margins %dx%d keep the dry tail in the fixed 8 px end slice" % [UiTheme.HUD_BAR_FILL_MARGIN_X, UiTheme.HUD_BAR_FILL_MARGIN_Y])

	# AC-3: bar_frame is a faint ink stroke under the fill: no box, no line, no gold
	var bfr := _img(HUD + "bar_frame.png")
	var fw := bfr.get_width()
	var fh := bfr.get_height()
	var frame_pal := {}
	var frame_max_a := 0.0
	var frame_gold := 0
	var frame_bright := 0
	for y in fh:
		for x in fw:
			var c := bfr.get_pixel(x, y)
			if c.a <= 0.02:
				continue
			frame_pal[_rgb_key(c)] = true
			frame_max_a = maxf(frame_max_a, c.a)
			if _goldish(c):
				frame_gold += 1
			if not _dark_ink(c):
				frame_bright += 1
	check(frame_pal.size() == 1 and frame_bright == 0 and frame_gold == 0, "bar_frame.png: faint ink only, no box line or gold (%d colour, %d gold px)" % [frame_pal.size(), frame_gold])
	check(frame_max_a >= 0.15 and frame_max_a <= 0.40, "bar_frame.png: faint ink stroke (max alpha %.2f)" % frame_max_a)
	var fmid_col := _alpha_col(bfr, fw / 2)
	var ftop_a := fmid_col[0]
	var fbot_a := fmid_col[fh - 1]
	var fcenter_a := fmid_col[fh / 2]
	check(ftop_a <= 0.02 and fbot_a <= 0.02 and fcenter_a >= 0.15, "bar_frame.png: soft stroke without a top/bottom box edge (edge alpha %.2f/%.2f, centre %.2f)" % [ftop_a, fbot_a, fcenter_a])
	var f_levels := {}
	for y in fh:
		if fmid_col[y] > 0.02:
			f_levels[int(round(fmid_col[y] * 100.0))] = true
	check(f_levels.size() >= 5, "bar_frame.png: soft ink gradient, not a hard line (%d alpha levels)" % f_levels.size())
	var f_center_same := true
	for x in range(8, fw - 8):
		if _alpha_col(bfr, x) != fmid_col:
			f_center_same = false
	check(f_center_same, "bar_frame.png: centre columns 8..%d share one alpha profile (uniform under 9-slice stretch)" % (fw - 9))
	var fsum_body := _alpha_sum_col(bfr, fw / 2)
	var fsum_start := _alpha_sum_col(bfr, 0)
	var fsum_end := _alpha_sum_col(bfr, fw - 1)
	check(fsum_start > 0.02 and fsum_start < fsum_body * 0.5 and fsum_end > 0.02 and fsum_end < fsum_body * 0.5, "bar_frame.png: dry tapered ends inside the fixed 8 px slices (%.1f / %.1f vs body %.1f)" % [fsum_start, fsum_end, fsum_body])

	# AC-2: slots: empty/filled quiet ink, no gold line; selected gets a soft warm lantern glow
	var s_empty := _img(HUD + "slot_empty.png")
	var s_filled := _img(HUD + "slot_filled.png")
	var s_sel := _img(HUD + "slot_selected.png")
	var sw := s_sel.get_width()
	var sh := s_sel.get_height()
	for pair in [["slot_empty", s_empty], ["slot_filled", s_filled]]:
		var simg: Image = pair[1]
		var sname: String = pair[0]
		var spal := {}
		var sbright := 0
		var sgold := 0
		for y in sh:
			for x in sw:
				var c := simg.get_pixel(x, y)
				if c.a <= 0.02:
					continue
				spal[_rgb_key(c)] = true
				if not _dark_ink(c):
					sbright += 1
				if _goldish(c):
					sgold += 1
		check(spal.size() == 1 and sbright == 0 and sgold == 0, "%s.png: quiet flat ink, no gold line or box (%d colour, %d gold px)" % [sname, spal.size(), sgold])
	var st_e_op := _opaque_count(s_empty)
	check(st_e_op > 5000, "empty slot ink shape present: %d opaque px" % st_e_op)
	var sdepths := _top_depth(s_empty)
	var sdmin := 999
	var sdmax := -1
	for d in sdepths:
		sdmin = mini(sdmin, d)
		sdmax = maxi(sdmax, d)
	check(sdmax - sdmin >= 2, "slot empty.png: torn ink silhouette, top boundary depth varies %d..%d px" % [sdmin, sdmax])
	var ssc := _soft_col(s_empty, sw / 2, 24)
	check(ssc.first_a <= 0.45 and int(ssc.levels) >= 3, "slot empty.png: soft uneven alpha edge (first alpha %.2f, %d levels)" % [ssc.first_a, int(ssc.levels)])
	var sel_inner_pal := {}
	for y in range(20, sh - 20):
		for x in range(20, sw - 20):
			var c := s_sel.get_pixel(x, y)
			if c.a > 0.02:
				sel_inner_pal[_rgb_key(c)] = true
	check(sel_inner_pal.size() == 1, "selected slot: interior stays flat quiet ink (%d colour)" % sel_inner_pal.size())
	var glow_e := _warm_in_rect(s_empty, 6, 6, sw - 6, sh - 6)
	var glow_f := _warm_in_rect(s_filled, 6, 6, sw - 6, sh - 6)
	var glow_s := _warm_in_rect(s_sel, 6, 6, sw - 6, sh - 6)
	check(int(glow_e.count) == 0 and int(glow_f.count) == 0, "empty and filled slots stay quiet (no warm glow/gold: %d / %d px)" % [int(glow_e.count), int(glow_f.count)])
	var sel_inner := _warm_in_rect(s_sel, 20, 20, sw - 20, sh - 20)
	check(int(sel_inner.count) == 0, "selected slot: glow stays out of the quiet interior (%d warm px)" % int(sel_inner.count))
	check(int(glow_s.count) >= 30 and int(glow_s.levels) >= 3 and float(glow_s.max_lum) - float(glow_s.min_lum) > 0.04, "selected slot: soft graduated warm lantern glow in the border (%d warm px, lum %.2f..%.2f, %d levels)" % [int(glow_s.count), float(glow_s.min_lum), float(glow_s.max_lum), int(glow_s.levels)])
	var sel_center_a := s_sel.get_pixel(sw / 2, sh / 2).a
	check(absf(sel_center_a - OPACITY) <= 0.04, "selected slot: interior about 70%% opaque (centre alpha %.2f)" % sel_center_a)

	# AC-4: helpers and 9-slice margins unchanged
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

	# AC-4: fonts: Ma Shan Zheng for titles 26 px+, Shippori Mincho for 14-24 px, SystemFont body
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

	# AC-4: credits line and preview clips or wraps text
	var credits := FileAccess.open("res://CREDITS.md", FileAccess.READ)
	var credits_text := credits.get_as_text() if credits != null else ""
	var credit_line := "Crisp Quest Free Theme by Anipixels - https://anipixels.itch.io/crisp-quest - CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/). Changes made: recoloured, wood texture and studs removed, ink edge and motif added."
	check(credits_text.contains(credit_line), "CREDITS.md carries the exact CC BY 4.0 credit and changes line")
	var preview_text := FileAccess.open("res://tools/hud_theme_preview.gd", FileAccess.READ)
	var pv := preview_text.get_as_text() if preview_text != null else ""
	check(pv.contains("clip_text") or pv.contains("autowrap_mode"), "hud_theme_preview.gd clips or wraps text inside panels")
	check(credits_text.contains("Ma Shan Zheng, Copyright 2018 The Ma Shan Zheng Project Authors, SIL OFL 1.1, subset to Latin") and credits_text.contains("Shippori Mincho, Copyright 2021 The Shippori Mincho Project Authors, SIL OFL 1.1, subset to Latin") and not credits_text.contains("Cinzel"), "CREDITS.md credits the Latin subsets and no longer lists Cinzel")

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
