extends SceneTree
## Windowed sample sheet for the torn ink-wash HUD theme (stories 013 + 015):
##   godot --path . --script res://tools/hud_theme_preview.gd -- <out_dir>
## Saves hud_theme_preview.png with a 600 px panel, a 260 px panel (the lantern mark
## and torn corners do not stretch), three slot states, brush-stroke bars at 120 / 240 /
## 420 px, a quest entry and a Ma Shan Zheng / Shippori Mincho title, then checks the
## saved pixels: torn soft ink-wash edge, NO outline or gold line, one corner lantern,
## ~70 % panel interior, faint ink bar frame (no box, no line), tapered bar fill at
## every width, soft selected-slot glow and no text past a panel edge.

const BG_COLOR := Color(0.22, 0.27, 0.25)
const INK := Color(0.045, 0.060, 0.055)
const ENTRY_INK := Color(0.052, 0.067, 0.062)
const SLOT_EMPTY_INK := Color(0.050, 0.063, 0.059)

var failures := 0
var sheet: Control
var panel: Panel
var panel_small: Panel
var slots: Array[Panel] = []
var slot_names: Array[String] = ["empty", "filled", "selected"]
var bar_tiny: Panel
var bar_small: Panel
var bar_wide: Panel
var entry: Panel
var inside_labels: Array[Label] = []

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir := args[0] if args.size() > 0 else "user://hud_theme_preview"
	call_deferred("_run", out_dir)
	create_timer(60.0).timeout.connect(func():
		push_error("hud_theme_preview timed out")
		quit(1))

func _check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _frames(count: int) -> void:
	for i in count:
		await process_frame

func _add_panel(parent: Control, style: StyleBox, pos: Vector2, size: Vector2) -> Panel:
	var p := Panel.new()
	p.add_theme_stylebox_override("panel", style)
	p.position = pos
	p.size = size
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(p)
	return p

func _add_label(parent: Control, text: String, pos: Vector2, size: Vector2, font_size: int, color: Color, _title := false, inside := false) -> Label:
	# Size rule: 26 px and up uses Ma Shan Zheng titles, 14-24 px Shippori Mincho
	# headings, below 14 px keeps the shared SystemFont body.
	var l := Label.new()
	l.text = text
	l.position = pos
	l.size = size
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	if font_size >= 26:
		l.add_theme_font_override("font", UiTheme.title_font())
	elif font_size >= 14:
		l.add_theme_font_override("font", UiTheme.heading_font())
	if inside:
		l.clip_text = true
		l.autowrap_mode = TextServer.AUTOWRAP_OFF
		inside_labels.append(l)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _add_bar(parent: Control, caption: String, pos: Vector2, width: float, value: float, color: Color) -> Panel:
	_add_label(parent, caption, pos, Vector2(maxf(width, 200.0), 20), 14, UiTheme.DIM)
	var frame := _add_panel(parent, UiTheme.bar_frame_style(), pos + Vector2(0, 24), Vector2(width, 28))
	var b := ProgressBar.new()
	b.show_percentage = false
	b.min_value = 0.0
	b.max_value = 100.0
	b.value = value
	b.position = Vector2(5, 5)
	b.size = Vector2(width - 10.0, 18)
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_theme_stylebox_override("background", StyleBoxEmpty.new())
	b.add_theme_stylebox_override("fill", UiTheme.bar_fill_style(color))
	frame.add_child(b)
	return frame

func _build_sheet() -> void:
	sheet = Control.new()
	sheet.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sheet.theme = UiTheme.theme()
	root.add_child(sheet)
	var bg := ColorRect.new()
	bg.color = BG_COLOR
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.add_child(bg)
	_add_label(sheet, UiTheme.game_title(), Vector2(0, 18), Vector2(1280, 60), 46, UiTheme.TEXT, true).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add_label(sheet, "HUD theme sample — torn ink wash, no outline, lantern corner, brush-stroke bars", Vector2(0, 82), Vector2(1280, 24), 15, UiTheme.DIM).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	panel = _add_panel(sheet, UiTheme.panel_style(), Vector2(30, 130), Vector2(600, 230))
	_add_label(panel, "Cultivation Record", Vector2(24, 16), Vector2(552, 40), 30, UiTheme.WARM, true, true)
	_add_label(panel, "Body text stays readable over the torn ink wash.", Vector2(24, 64), Vector2(552, 24), 16, UiTheme.TEXT, false, true)
	_add_label(panel, "Health 72  ·  Qi 58  ·  Foundation Realm", Vector2(24, 94), Vector2(552, 24), 15, UiTheme.DIM, false, true)

	for i in 3:
		var state := slot_names[i]
		var s := _add_panel(sheet, UiTheme.slot_style(state), Vector2(660.0 + 130.0 * i, 150), Vector2(96, 96))
		slots.append(s)
		_add_label(sheet, state, Vector2(660.0 + 130.0 * i, 250), Vector2(96, 20), 14, UiTheme.DIM).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	bar_tiny = _add_bar(sheet, "Health bar — 120 px", Vector2(660, 300), 120.0, 72.0, UiTheme.HEALTH)
	bar_small = _add_bar(sheet, "Health bar — 240 px", Vector2(660, 370), 240.0, 72.0, UiTheme.HEALTH)
	bar_wide = _add_bar(sheet, "Qi bar — 420 px", Vector2(660, 440), 420.0, 58.0, UiTheme.JADE)

	entry = _add_panel(sheet, UiTheme.entry_style(), Vector2(60, 400), Vector2(500, 84))
	_add_label(entry, "Mistgaunt Cull", Vector2(22, 12), Vector2(440, 28), 19, UiTheme.WARM, true, true)
	_add_label(entry, "Hunt the mistgaunt pack  —  2 / 4", Vector2(22, 44), Vector2(440, 22), 14, UiTheme.DIM, false, true)

	panel_small = _add_panel(sheet, UiTheme.panel_style(), Vector2(60, 520), Vector2(260, 120))
	_add_label(panel_small, "Ink-wash panel", Vector2(24, 12), Vector2(218, 30), 22, UiTheme.WARM, true, true)
	_add_label(panel_small, "Torn edge, never stretched.", Vector2(24, 46), Vector2(218, 22), 14, UiTheme.TEXT, false, true)
	_add_label(panel_small, "70 % ink, world visible.", Vector2(24, 74), Vector2(218, 22), 14, UiTheme.DIM, false, true)
	_add_label(panel_small, "Body text below 14 px.", Vector2(24, 94), Vector2(218, 18), 12, UiTheme.DIM, false, true)

	_add_label(sheet, "Torn ink-wash silhouette, soft uneven edge, no outline; lantern mark fixed by the 9-slice margin.", Vector2(0, 660), Vector2(1280, 24), 14, UiTheme.DIM).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

func _rgb_key(c: Color) -> int:
	var r := clampi(int(round(c.r * 255.0)), 0, 255)
	var g := clampi(int(round(c.g * 255.0)), 0, 255)
	var b := clampi(int(round(c.b * 255.0)), 0, 255)
	return (r << 16) | (g << 8) | b

func _goldish(c: Color) -> bool:
	var l := c.get_luminance()
	return c.r > c.g and c.g > c.r * 0.70 and c.g > c.b * 1.05 and l > 0.20 and l < 0.85

func _warm(c: Color) -> bool:
	return c.r > c.g * 1.06 and c.g > c.b * 1.04 and c.get_luminance() > 0.11

func _woodish(c: Color) -> bool:
	var l := c.get_luminance()
	return c.r > c.g * 1.25 and c.g > c.b * 1.2 and l > 0.14 and l < 0.48

func _sample(img: Image, logical: Vector2, sx: float, sy: float) -> Color:
	var px := clampi(int(round(logical.x * sx)), 0, img.get_width() - 1)
	var py := clampi(int(round(logical.y * sy)), 0, img.get_height() - 1)
	return img.get_pixel(px, py)

func _interior_palette(img: Image, rect: Rect2, sx: float, sy: float) -> Dictionary:
	var seen := {}
	var x := rect.position.x
	while x < rect.end.x:
		var y := rect.position.y
		while y < rect.end.y:
			seen[_rgb_key(_sample(img, Vector2(x, y), sx, sy))] = true
			y += 1.0
		x += 1.0
	return seen

func _interior_dark(img: Image, rect: Rect2, sx: float, sy: float, max_lum: float) -> bool:
	var mid := _sample(img, rect.get_center(), sx, sy)
	return mid.get_luminance() < max_lum and mid.r < max_lum and mid.g < max_lum and mid.b < max_lum

func _count_wood_in_rect(img: Image, rect: Rect2, sx: float, sy: float) -> int:
	var n := 0
	var x := rect.position.x
	while x < rect.end.x:
		var y := rect.position.y
		while y < rect.end.y:
			if _woodish(_sample(img, Vector2(x, y), sx, sy)):
				n += 1
			y += 1.0
		x += 1.0
	return n

func _gold_count(img: Image, rect: Rect2, sx: float, sy: float) -> int:
	var n := 0
	var x := rect.position.x
	while x < rect.end.x:
		var y := rect.position.y
		while y < rect.end.y:
			if _goldish(_sample(img, Vector2(x, y), sx, sy)):
				n += 1
			y += 1.0
		x += 1.0
	return n

func _alpha_est(c: Color, body: Color) -> float:
	var bg_l := BG_COLOR.get_luminance()
	var body_l := body.get_luminance()
	return clampf((bg_l - c.get_luminance()) / maxf(bg_l - body_l, 0.001), 0.0, 1.0)

func _gold_in_border(img: Image, r: Rect2, sx: float, sy: float, band: float, allow_local: Rect2) -> int:
	var n := 0
	var x := r.position.x
	while x < r.end.x:
		var y := r.position.y
		while y < r.end.y:
			var lx := x - r.position.x
			var ly := y - r.position.y
			var in_band := lx <= band or lx >= r.size.x - 1.0 - band or ly <= band or ly >= r.size.y - 1.0 - band
			var allowed := allow_local.size.x > 0.0 and allow_local.has_point(Vector2(lx, ly))
			if in_band and not allowed and _goldish(_sample(img, Vector2(x, y), sx, sy)):
				n += 1
			y += 1.0
		x += 1.0
	return n

func _check_soft_edge(img: Image, ctrl: Control, sx: float, sy: float, body: Color, tag: String) -> void:
	var r := ctrl.get_global_rect()
	var depths: Array[int] = []
	var covered: Array[int] = []
	var w := int(round(r.size.x))
	var h := int(round(r.size.y))
	for lx in range(0, w):
		var d := 999
		for ly in range(0, mini(24, h / 2)):
			if _alpha_est(_sample(img, r.position + Vector2(lx, ly), sx, sy), body) > 0.05:
				d = ly
				break
		depths.append(d)
		if d != 999:
			covered.append(d)
	var dmin := 999
	var dmax := -1
	for d in covered:
		dmin = mini(dmin, d)
		dmax = maxi(dmax, d)
	_check(covered.size() > w * 2 / 3 and dmax - dmin >= 2, "%s: torn silhouette, top boundary depth varies %d..%d px (%d/%d cols)" % [tag, dmin, dmax, covered.size(), w])
	var ragged := 0
	for x in range(1, mini(20, w)):
		if depths[x] != 999 and depths[x - 1] != 999:
			ragged = maxi(ragged, absi(depths[x] - depths[x - 1]))
	for x in range(maxi(w - 20, 1), w):
		if depths[x] != 999 and depths[x - 1] != 999:
			ragged = maxi(ragged, absi(depths[x] - depths[x - 1]))
	_check(ragged >= 1, "%s: ragged tears inside the fixed corner margin (max step %d px)" % [tag, ragged])
	# softness of the left edge at mid height (clear of text)
	var mid_y := r.position.y + float(h) * 0.5
	var levels := {}
	var first_a := 1.0
	var seen := false
	for lx in range(0, 24):
		var a := _alpha_est(_sample(img, Vector2(r.position.x + lx, mid_y), sx, sy), body)
		if a > 0.05:
			if not seen:
				seen = true
				first_a = a
			if a < 0.60:
				levels[int(round(a * 100.0))] = true
	_check(first_a <= 0.45 and levels.size() >= 3, "%s: soft uneven alpha edge (first alpha %.2f, %d levels)" % [tag, first_a, levels.size()])

func _check_frame(img: Image, tag: String, ctrl: Control, sx: float, sy: float, blank_local: Rect2, max_lum: float, body: Color, motif: bool) -> void:
	var r := ctrl.get_global_rect()
	var blank := Rect2(r.position + blank_local.position, blank_local.size)
	var pal := _interior_palette(img, blank, sx, sy)
	_check(pal.size() <= 1 and _interior_dark(img, blank, sx, sy, max_lum), "%s: interior blank region is flat dark ink (%d colour, lum %.3f)" % [tag, pal.size(), _sample(img, blank.get_center(), sx, sy).get_luminance()])
	var wood := _count_wood_in_rect(img, r, sx, sy)
	_check(wood == 0, "%s: 0 wood-like brown pixels in the panel" % tag)
	var allow := Rect2(7, 5, 8, 11) if motif else Rect2(0, 0, 0, 0)
	var gold_out := _gold_in_border(img, r, sx, sy, 12.0, allow)
	if motif:
		var motif_gold := _gold_count(img, Rect2(r.position + Vector2(7, 5), Vector2(8, 11)), sx, sy)
		_check(motif_gold >= 15, "%s: original lantern mark in the top-left corner (%d gold px)" % [tag, motif_gold])
	_check(gold_out == 0, "%s: NO outline or gold line (%d gold px in the border outside the lantern)" % [tag, gold_out])
	_check_soft_edge(img, ctrl, sx, sy, body, tag)

func _check_motif(img: Image, ctrl: Control, sx: float, sy: float, tag: String) -> void:
	var r := ctrl.get_global_rect()
	var mark := Rect2(r.position + Vector2(7, 5), Vector2(8, 11))
	var n := _gold_count(img, mark, sx, sy)
	_check(n >= 15, "%s: original lantern mark in the top-left corner (%d gold px)" % [tag, n])
	var w := r.size.x
	var h := r.size.y
	var others: Array[Rect2] = [
		Rect2(r.position + Vector2(w - 16.0, 6.0), Vector2(10.0, 10.0)),
		Rect2(r.position + Vector2(6.0, h - 16.0), Vector2(10.0, 10.0)),
		Rect2(r.position + Vector2(w - 16.0, h - 16.0), Vector2(10.0, 10.0)),
	]
	var other_total := 0
	for rect in others:
		other_total += _gold_count(img, rect, sx, sy)
	_check(other_total == 0, "%s: motif in one corner only (0 gold px in the other 3 corners)" % tag)

func _corner_sig(img: Image, ctrl: Control, sx: float, sy: float, size: int) -> Array[int]:
	var r := ctrl.get_global_rect()
	var sig: Array[int] = []
	for y in size:
		for x in size:
			sig.append(_rgb_key(_sample(img, r.position + Vector2(x, y), sx, sy)))
	return sig

func _check_translucent(img: Image, ctrl: Control, sx: float, sy: float, blank_local: Rect2, alpha: float, body: Color, tag: String) -> void:
	var r := ctrl.get_global_rect()
	var c := _sample(img, r.position + blank_local.get_center(), sx, sy)
	var expected := BG_COLOR.lerp(body, alpha)
	var delta := maxf(absf(c.r - expected.r), maxf(absf(c.g - expected.g), absf(c.b - expected.b)))
	_check(delta < 0.04, "%s: interior ~%d%% opaque over the background (rendered %.3f/%.3f/%.3f, expected %.3f/%.3f/%.3f)" % [tag, int(round(alpha * 100.0)), c.r, c.g, c.b, expected.r, expected.g, expected.b])

func _glow_stats(img: Image, ctrl: Control, sx: float, sy: float) -> Dictionary:
	var r := ctrl.get_global_rect()
	var w := int(round(r.size.x))
	var h := int(round(r.size.y))
	var count := 0
	var interior := 0
	var levels := {}
	var min_l := 1.0
	var max_l := 0.0
	for ly in h:
		for lx in w:
			var d := mini(mini(lx, ly), mini(w - 1 - lx, h - 1 - ly))
			var c := _sample(img, Vector2(r.position.x + lx, r.position.y + ly), sx, sy)
			var warm := _warm(c)
			if warm and d >= 6 and d <= 14:
				count += 1
				var l := c.get_luminance()
				min_l = minf(min_l, l)
				max_l = maxf(max_l, l)
				levels[int(round(l * 100.0))] = true
			if warm and d >= 20:
				interior += 1
	return {"count": count, "interior": interior, "lum_min": min_l, "lum_max": max_l, "levels": levels.size()}

func _is_fill(c: Color, kind: String) -> bool:
	if kind == "red":
		return c.r > c.g * 1.3 and c.r > c.b * 1.3 and c.get_luminance() > 0.15
	return c.g > c.r * 1.35 and c.g > c.b * 1.08 and c.get_luminance() > 0.15

func _stroke_heights(img: Image, fr: Rect2, kind: String, sx: float, sy: float) -> Dictionary:
	var heights: Array[float] = []
	var max_h := 0.0
	var x := fr.position.x
	while x < fr.end.x - 0.5:
		var h := 0
		var y := fr.position.y
		while y < fr.end.y - 0.5:
			if _is_fill(_sample(img, Vector2(x, y), sx, sy), kind):
				h += 1
			y += 1.0
		heights.append(float(h))
		max_h = maxf(max_h, float(h))
		x += 1.0
	return {"heights": heights, "max_height": max_h}

func _check_bar_frame(img: Image, frame: Panel, sx: float, sy: float, tag: String) -> void:
	var r := frame.get_global_rect()
	var gold := 0
	var x0 := r.position.x
	while x0 < r.end.x:
		var y0 := r.position.y
		while y0 < r.end.y:
			var lx := x0 - r.position.x
			var ly := y0 - r.position.y
			var inner := lx >= 5.0 and lx < r.size.x - 5.0 and ly >= 5.0 and ly < r.size.y - 5.0
			if not inner and _goldish(_sample(img, Vector2(x0, y0), sx, sy)):
				gold += 1
			y0 += 1.0
		x0 += 1.0
	_check(gold == 0, "%s bar: faint ink frame, no gold line or box (%d gold px)" % [tag, gold])
	var bg_l := BG_COLOR.get_luminance()
	var dark := 0
	var samples := 0
	var min_l := 1.0
	var x := r.position.x + 20.0
	while x <= r.end.x - 20.0:
		var c := _sample(img, Vector2(x, r.position.y + 4.0), sx, sy)
		var l := c.get_luminance()
		min_l = minf(min_l, l)
		samples += 1
		if l < bg_l - 0.008:
			dark += 1
		x += 2.0
	_check(samples > 0 and dark >= int(samples * 0.7), "%s bar: faint ink stroke visible under the fill (%d/%d samples darker than ground, min lum %.3f)" % [tag, dark, samples, min_l])
	_check(bg_l - min_l <= 0.13, "%s bar: ink stroke stays faint, not a dark box (max darkening %.3f)" % [tag, bg_l - min_l])
	var corner := _sample(img, r.position + Vector2(2.0, 2.0), sx, sy)
	var corner_delta := absf(corner.r - BG_COLOR.r) + absf(corner.g - BG_COLOR.g) + absf(corner.b - BG_COLOR.b)
	_check(corner_delta < 0.05, "%s bar: no box corner; frame fades into the ground (delta %.3f)" % [tag, corner_delta])

func _check_bar(img: Image, tag: String, frame: Panel, color_kind: String, sx: float, sy: float) -> Dictionary:
	var r := frame.get_global_rect()
	var fill := frame.get_child(0) as ProgressBar
	var fr := fill.get_global_rect()
	var hit := 0
	var cols := 0
	var x := fr.position.x + 12.0
	while x <= fr.end.x - 12.0:
		if _is_fill(_sample(img, Vector2(x, fr.position.y + fr.size.y * 0.5), sx, sy), color_kind):
			hit += 1
		cols += 1
		x += 2.0
	var frac := float(hit) / maxf(float(cols), 1.0)
	_check(frac > 0.5, "%s bar (%d px wide): %s tint visible (%.0f%% of samples)" % [tag, int(round(r.size.x)), color_kind, frac * 100.0])
	_check_bar_frame(img, frame, sx, sy, tag)
	var profile := _stroke_heights(img, fr, color_kind, sx, sy)
	var heights: Array[float] = profile.heights
	var body_h: float = profile.max_height
	var last := heights.size() - 1
	while last > 0 and heights[last] <= 0.0:
		last -= 1
	_check(last > 4 and body_h > 6.0, "%s bar: brush stroke drawn (body %d px tall over %d columns)" % [tag, int(body_h), last + 1])
	var tip_h: float = heights[last] if last >= 0 else 0.0
	var peak_idx := 0
	for i in range(0, last + 1):
		if heights[i] >= body_h * 0.75:
			peak_idx = i
			break
	var tip_col: float = heights[peak_idx] if peak_idx <= last else 0.0
	_check(tip_h > 0.0 and tip_h <= tip_col * 0.55, "%s bar: brush stroke tapers at its end (tip %d px vs body %d px)" % [tag, int(tip_h), int(tip_col)])
	var sample_heights: Array[float] = []
	for f in [0.3, 0.5, 0.7]:
		var idx := int(round(float(last) * float(f)))
		sample_heights.append(heights[idx])
	var spread := 99.0
	if sample_heights.size() > 0:
		spread = float(sample_heights.max()) - float(sample_heights.min())
	_check(spread <= 1.0, "%s bar: centre stroke height constant across width (%s)" % [tag, str(sample_heights)])
	var tail := 0
	var k := last
	var body_ref: float = maxf(sample_heights.max() if sample_heights.size() > 0 else body_h, 1.0)
	while k >= 0 and heights[k] <= body_ref * 0.75:
		tail += 1
		k -= 1
	_check(tail >= 2 and tail <= 13, "%s bar: dry tail stays inside the fixed 8 px end slice (%d px wide)" % [tag, tail])
	return {"tail": tail, "body": body_h, "width": int(round(r.size.x))}

func _check_text_fits() -> void:
	var inside := 0
	var all_ok := true
	var all_fit := true
	for l in inside_labels:
		var parent := l.get_parent() as Panel
		if parent == null:
			continue
		inside += 1
		var fits_rect := l.position.x >= 0.0 and l.position.y >= 0.0 and l.position.x + l.size.x <= parent.size.x + 0.5 and l.position.y + l.size.y <= parent.size.y + 0.5
		var font: Font = l.get_theme_font("font")
		var fs: int = l.get_theme_font_size("font_size")
		var w: float = font.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var clipped: bool = l.clip_text or l.autowrap_mode != TextServer.AUTOWRAP_OFF
		if not fits_rect or not clipped:
			all_ok = false
			print("  text outside panel or unclipped: ", l.text, " pos ", l.position, " size ", l.size, " parent ", parent.size, " clip ", clipped)
		if w > l.size.x + 0.5:
			all_fit = false
			print("  text wider than its box: ", l.text, " ", w, " > ", l.size.x)
	_check(inside >= 7 and all_ok, "no text runs past a panel edge (%d labels inside panels, clip/wrap set, rects inside)" % inside)
	_check(all_fit, "panel sample text fits its boxes without clipping (%d labels)" % inside)

func _run(out_dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	root.size = Vector2i(1280, 720)
	_build_sheet()
	await _frames(4)
	await create_timer(0.35).timeout
	await _frames(2)
	root.size = Vector2i(1280, 720)
	await _frames(2)
	var img := root.get_viewport().get_texture().get_image()
	if img == null:
		push_error("hud_theme_preview: could not read the viewport image")
		quit(1)
		return
	img.convert(Image.FORMAT_RGBA8)
	var path := ProjectSettings.globalize_path(out_dir) + "/hud_theme_preview.png"
	var err := img.save_png(path)
	_check(err == OK, "saved preview sheet %s (%dx%d)" % [path, img.get_width(), img.get_height()])
	var sx := float(img.get_width()) / float(maxi(root.size.x, 1))
	var sy := float(img.get_height()) / float(maxi(root.size.y, 1))

	_check_frame(img, "panel", panel, sx, sy, Rect2(24, 124, 552, 76), 0.16, INK, true)
	_check_frame(img, "entry", entry, sx, sy, Rect2(360, 24, 120, 44), 0.25, ENTRY_INK, false)
	_check_translucent(img, panel, sx, sy, Rect2(24, 124, 552, 76), 0.70, INK, "panel")
	_check_translucent(img, entry, sx, sy, Rect2(360, 24, 120, 44), 0.70, ENTRY_INK, "entry")
	_check_motif(img, panel, sx, sy, "panel")
	_check_motif(img, panel_small, sx, sy, "panel_small")
	_check_soft_edge(img, panel_small, sx, sy, INK, "panel_small")
	var sig_big := _corner_sig(img, panel, sx, sy, 20)
	var sig_small := _corner_sig(img, panel_small, sx, sy, 20)
	_check(not is_equal_approx(panel.size.x, panel_small.size.x) and sig_big == sig_small, "panel: lantern corner identical at %d px and %d px wide (9-slice does not stretch it)" % [int(panel.size.x), int(panel_small.size.x)])

	for i in slots.size():
		var r := slots[i].get_global_rect()
		var inner := Rect2(r.position + Vector2(20, 20), Vector2(56, 56))
		var pal := _interior_palette(img, inner, sx, sy)
		_check(pal.size() <= 1 and _interior_dark(img, inner, sx, sy, 0.16), "slot %s: quiet flat ink interior (%d colour)" % [slot_names[i], pal.size()])
		var glow := _glow_stats(img, slots[i], sx, sy)
		if slot_names[i] == "selected":
			_check(glow.count >= 20, "slot selected: soft warm lantern glow in the border band (%d warm px)" % glow.count)
			_check(glow.lum_max - glow.lum_min > 0.04 and glow.levels >= 3, "slot selected: glow is soft and graduated (lum %.2f..%.2f, %d levels)" % [glow.lum_min, glow.lum_max, glow.levels])
			_check(glow.interior == 0, "slot selected: glow stays in the border, interior quiet (%d warm px inside)" % glow.interior)
		else:
			var gold := _gold_count(img, r, sx, sy)
			_check(glow.count == 0 and glow.interior == 0 and gold == 0, "slot %s: quiet ink, no glow, no gold line (%d warm px, %d gold px)" % [slot_names[i], glow.count, gold])
	_check_soft_edge(img, slots[0], sx, sy, SLOT_EMPTY_INK, "slot empty")

	_check(not is_equal_approx(bar_tiny.size.x, bar_wide.size.x), "bars drawn at three widths: %d / %d / %d px" % [int(bar_tiny.size.x), int(bar_small.size.x), int(bar_wide.size.x)])
	var profiles: Array[Dictionary] = []
	profiles.append(_check_bar(img, "health 120", bar_tiny, "red", sx, sy))
	profiles.append(_check_bar(img, "health 240", bar_small, "red", sx, sy))
	profiles.append(_check_bar(img, "qi 420", bar_wide, "jade", sx, sy))
	var tails: Array[int] = []
	var bodies: Array[float] = []
	for p in profiles:
		tails.append(int(p.tail))
		bodies.append(float(p.body))
	_check(maxi(maxi(tails[0], tails[1]), tails[2]) - mini(mini(tails[0], tails[1]), tails[2]) <= 2, "bars 120/240/420 px: dry tail width unchanged at every width (%s px)" % str(tails))
	_check(absf(bodies[0] - bodies[2]) <= 1.0, "bars 120/420 px: stroke body height unchanged (%d vs %d px)" % [int(bodies[0]), int(bodies[2])])

	_check_text_fits()

	print("PREVIEW %s: %s" % ["OK" if failures == 0 else "FAILED", path])
	quit(0 if failures == 0 else 1)
