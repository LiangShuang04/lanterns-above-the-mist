extends SceneTree
## Windowed sample sheet for the ink-and-gold HUD theme (story 009, AC-6):
##   godot --path . --script res://tools/hud_theme_preview.gd -- <out_dir>
## Saves hud_theme_preview.png with a panel, three slot states, bars at two widths,
## a quest entry and a Cinzel title, then checks the saved pixels: flat dark ink,
## thin muted-gold lines, no wood grain or studs.

var failures := 0
var sheet: Control
var panel: Panel
var slots: Array[Panel] = []
var slot_names: Array[String] = ["empty", "filled", "selected"]
var bar_small: Panel
var bar_wide: Panel
var entry: Panel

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

func _add_label(parent: Control, text: String, pos: Vector2, size: Vector2, font_size: int, color: Color, title := false) -> Label:
	var l := Label.new()
	l.text = text
	l.position = pos
	l.size = size
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	if title:
		l.add_theme_font_override("font", UiTheme.title_font())
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _add_bar(parent: Control, caption: String, pos: Vector2, width: float, value: float, color: Color) -> Panel:
	_add_label(parent, caption, pos, Vector2(width, 20), 14, UiTheme.DIM)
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
	bg.color = Color(0.22, 0.27, 0.25)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.add_child(bg)
	_add_label(sheet, UiTheme.game_title(), Vector2(0, 18), Vector2(1280, 60), 46, UiTheme.TEXT, true).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add_label(sheet, "HUD theme sample — ink lacquer, thin muted gold, Cinzel titles", Vector2(0, 82), Vector2(1280, 24), 15, UiTheme.DIM).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	panel = _add_panel(sheet, UiTheme.panel_style(), Vector2(60, 130), Vector2(520, 230))
	_add_label(panel, "Cultivation Record", Vector2(24, 16), Vector2(460, 40), 30, UiTheme.WARM, true)
	_add_label(panel, "Body text keeps the shared font and stays readable over flat ink.", Vector2(24, 64), Vector2(470, 24), 16, UiTheme.TEXT)
	_add_label(panel, "Health 72  ·  Qi 58  ·  Foundation Realm", Vector2(24, 94), Vector2(470, 24), 15, UiTheme.DIM)

	for i in 3:
		var state := slot_names[i]
		var s := _add_panel(sheet, UiTheme.slot_style(state), Vector2(660.0 + 130.0 * i, 150), Vector2(96, 96))
		slots.append(s)
		_add_label(sheet, state, Vector2(660.0 + 130.0 * i, 250), Vector2(96, 20), 14, UiTheme.DIM).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	bar_small = _add_bar(sheet, "Health bar — 240 px", Vector2(660, 300), 240.0, 72.0, UiTheme.HEALTH)
	bar_wide = _add_bar(sheet, "Qi bar — 420 px", Vector2(660, 370), 420.0, 58.0, UiTheme.JADE)

	entry = _add_panel(sheet, UiTheme.entry_style(), Vector2(60, 400), Vector2(500, 84))
	_add_label(entry, "Mistgaunt Cull", Vector2(22, 12), Vector2(440, 28), 19, UiTheme.WARM, true)
	_add_label(entry, "Hunt the mistgaunt pack  —  2 / 4", Vector2(22, 44), Vector2(260, 22), 14, UiTheme.DIM)

	_add_label(sheet, "Flat dark ink panels, thin muted-gold lines: no wood grain, no brass, no rivets or studs.", Vector2(0, 660), Vector2(1280, 24), 14, UiTheme.DIM).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

func _rgb_key(c: Color) -> int:
	var r := clampi(int(round(c.r * 255.0)), 0, 255)
	var g := clampi(int(round(c.g * 255.0)), 0, 255)
	var b := clampi(int(round(c.b * 255.0)), 0, 255)
	return (r << 16) | (g << 8) | b

func _goldish(c: Color) -> bool:
	var l := c.get_luminance()
	return c.r > c.g and c.g > c.r * 0.70 and c.g > c.b * 1.05 and l > 0.20 and l < 0.85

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

func _edge_band(img: Image, rect: Rect2, sx: float, sy: float, x_from: float, x_to: float) -> Dictionary:
	var gold_cols := 0
	var cols := 0
	var gold_px := 0
	var lum_sum := 0.0
	var wood_px := 0
	var x := rect.position.x + x_from
	while x <= rect.position.x + x_to:
		var col_gold := false
		var y := rect.position.y + 0.5
		while y <= rect.position.y + 7.0:
			var c := _sample(img, Vector2(x, y), sx, sy)
			if _goldish(c):
				gold_px += 1
				lum_sum += c.get_luminance()
				col_gold = true
			if _woodish(c):
				wood_px += 1
			y += 1.0
		if col_gold:
			gold_cols += 1
		cols += 1
		x += 2.0
	return {"gold_cols": gold_cols, "cols": cols, "gold_px": gold_px, "avg_lum": lum_sum / maxf(float(gold_px), 1.0), "wood_px": wood_px}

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

func _check_frame(img: Image, tag: String, ctrl: Control, sx: float, sy: float, blank_local: Rect2, max_lum: float) -> float:
	var r := ctrl.get_global_rect()
	var blank := Rect2(r.position + blank_local.position, blank_local.size)
	var pal := _interior_palette(img, blank, sx, sy)
	_check(pal.size() <= 1 and _interior_dark(img, blank, sx, sy, max_lum), "%s: interior blank region is flat dark ink (%d colour, lum %.3f)" % [tag, pal.size(), _sample(img, blank.get_center(), sx, sy).get_luminance()])
	var wood := _count_wood_in_rect(img, r, sx, sy)
	_check(wood == 0, "%s: 0 wood-like brown pixels in the panel" % tag)
	var band := _edge_band(img, r, sx, sy, 60.0, r.size.x - 60.0)
	var frac := float(band.gold_cols) / maxf(float(band.cols), 1.0)
	_check(frac > 0.85, "%s: continuous thin gold line along the top edge (%.0f%% of columns, %d gold px, avg lum %.2f)" % [tag, frac * 100.0, band.gold_px, band.avg_lum])
	_check(band.avg_lum > 0.25 and band.avg_lum < 0.78, "%s: trim is muted gold, not bright brass (lum %.2f)" % [tag, band.avg_lum])
	var mid_x := r.position.x + r.size.x * 0.5
	var thin := 0
	var y := r.position.y
	while y <= r.position.y + 9.0:
		if _goldish(_sample(img, Vector2(mid_x, y), sx, sy)):
			thin += 1
		y += 1.0
	_check(thin >= 1 and thin <= 5, "%s: gold line is thin (%d px through the top border)" % [tag, thin])
	return band.avg_lum

func _check_bar(img: Image, tag: String, frame: Panel, color_kind: String, sx: float, sy: float) -> void:
	var r := frame.get_global_rect()
	var fill := frame.get_child(0) as ProgressBar
	var fr := fill.get_global_rect()
	var hit := 0
	var cols := 0
	var x := fr.position.x + 12.0
	while x <= fr.position.x + fr.size.x * 0.45:
		var c := _sample(img, Vector2(x, fr.position.y + fr.size.y * 0.5), sx, sy)
		var ok := false
		if color_kind == "red":
			ok = c.r > c.g * 1.3 and c.r > c.b * 1.3 and c.get_luminance() > 0.15
		else:
			ok = c.g > c.r * 1.05 and c.g >= c.b and c.get_luminance() > 0.15
		if ok:
			hit += 1
		cols += 1
		x += 2.0
	var frac := float(hit) / maxf(float(cols), 1.0)
	_check(frac > 0.5, "%s bar (%d px wide): %s tint visible (%.0f%% of samples)" % [tag, int(round(r.size.x)), color_kind, frac * 100.0])
	var band := _edge_band(img, r, sx, sy, 20.0, r.size.x - 20.0)
	var gfrac := float(band.gold_cols) / maxf(float(band.cols), 1.0)
	_check(gfrac > 0.8, "%s bar: gold frame line stretches across the width (%.0f%% of columns)" % [tag, gfrac * 100.0])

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

	_check_frame(img, "panel", panel, sx, sy, Rect2(24, 128, 472, 82), 0.12)
	_check_frame(img, "entry", entry, sx, sy, Rect2(360, 24, 120, 44), 0.25)

	var lums: Array[float] = []
	for i in slots.size():
		var r := slots[i].get_global_rect()
		var pal := _interior_palette(img, Rect2(r.position + Vector2(20, 20), Vector2(56, 56)), sx, sy)
		_check(pal.size() <= 1 and _interior_dark(img, Rect2(r.position + Vector2(20, 20), Vector2(56, 56)), sx, sy, 0.12), "slot %s: quiet flat ink interior (%d colour)" % [slot_names[i], pal.size()])
		var band := _edge_band(img, r, sx, sy, 20.0, 76.0)
		var frac := float(band.gold_cols) / maxf(float(band.cols), 1.0)
		_check(frac > 0.9, "slot %s: gold frame outline present (%.0f%% of columns, avg lum %.2f)" % [slot_names[i], frac * 100.0, band.avg_lum])
		lums.append(band.avg_lum)
	_check(lums.size() == 3 and lums[0] < lums[1] and lums[1] < lums[2], "slots build up empty %.2f < filled %.2f < selected %.2f" % [lums[0], lums[1], lums[2]])

	_check(not is_equal_approx(bar_small.size.x, bar_wide.size.x), "bars drawn at two widths: %d px and %d px" % [int(bar_small.size.x), int(bar_wide.size.x)])
	_check_bar(img, "health", bar_small, "red", sx, sy)
	_check_bar(img, "qi", bar_wide, "jade", sx, sy)

	print("PREVIEW %s: %s" % ["OK" if failures == 0 else "FAILED", path])
	quit(0 if failures == 0 else 1)
