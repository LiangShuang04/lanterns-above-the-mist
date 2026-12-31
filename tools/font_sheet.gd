extends SceneTree
## One-sheet comparison of the ink-brush title font candidates (story 012):
##   godot --path . --script res://tools/font_sheet.gd -- <out_dir>
## Saves font_sheet.png (1280x720): one column per candidate font in
## .font_candidates/, each showing "Dew Gathering", "Pilgrim's Rest" and
## "Tide Bell" at 14, 20 and 32 px on a dark ink panel, the column labelled
## with the font name in the default font. Then it checks the saved pixels:
## every label sits inside its column and inside the image, nothing overlaps,
## and each column actually has ink-brush strokes on it.

const CANDIDATES := [
	["KaushanScript", "res://.font_candidates/KaushanScript-Regular.ttf"],
	["MaShanZheng", "res://.font_candidates/MaShanZheng-Regular.ttf"],
	["ShipporiMincho", "res://.font_candidates/ShipporiMincho-Regular.ttf"],
	["YujiSyuku", "res://.font_candidates/YujiSyuku-Regular.ttf"],
]
const WORDS := ["Dew Gathering", "Pilgrim's Rest", "Tide Bell"]
const SIZES := [14, 20, 32]

const SHEET_W := 1280
const SHEET_H := 720
const MARGIN_X := 24.0
const GAP_X := 16.0
const COL_TOP := 76.0
const COL_BOTTOM := 24.0
const PAD := 12.0

const INK_LUM := 0.12

var failures := 0
var sheet: Control
var columns: Array[Panel] = []
var name_labels: Array[Label] = []
var word_labels: Array[Label] = []
var word_col_of: Array[int] = []

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir := args[0] if args.size() > 0 else "user://font_sheet"
	call_deferred("_run", out_dir)
	create_timer(90.0).timeout.connect(func():
		push_error("font_sheet timed out")
		quit(1))

func _check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _frames(count: int) -> void:
	for i in count:
		await process_frame

func _load_font(path: String, name: String) -> FontFile:
	var f := FontFile.new()
	var err := f.load_dynamic_font(path)
	if err != OK:
		push_error("font_sheet: cannot load %s (%s): %d" % [name, path, err])
		return null
	if f.get_string_size("Dew Gathering", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 32).x <= 0.0:
		push_error("font_sheet: %s renders no text" % name)
		return null
	return f

func _ink_panel() -> StyleBoxFlat:
	var s := UiTheme.box(UiTheme.INK, UiTheme.BORDER, 1, 0.0, 3)
	return s

func _build_sheet(fonts: Array) -> void:
	sheet = Control.new()
	sheet.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sheet.theme = UiTheme.theme()
	root.add_child(sheet)
	var bg := ColorRect.new()
	bg.color = Color(0.10, 0.12, 0.11)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.add_child(bg)

	var header := Label.new()
	header.text = "Ink-brush title fonts — one column per candidate"
	header.position = Vector2(0, 14)
	header.size = Vector2(SHEET_W, 30)
	header.add_theme_font_size_override("font_size", 22)
	header.add_theme_color_override("font_color", UiTheme.TEXT)
	header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.add_child(header)

	var sub := Label.new()
	sub.text = "Dew Gathering · Pilgrim's Rest · Tide Bell at 14, 20 and 32 px"
	sub.position = Vector2(0, 44)
	sub.size = Vector2(SHEET_W, 20)
	sub.add_theme_font_size_override("font_size", 14)
	sub.add_theme_color_override("font_color", UiTheme.DIM)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.add_child(sub)

	var n := CANDIDATES.size()
	var col_w := (SHEET_W - 2.0 * MARGIN_X - float(n - 1) * GAP_X) / float(n)
	var col_h := SHEET_H - COL_TOP - COL_BOTTOM
	for i in n:
		var x := MARGIN_X + float(i) * (col_w + GAP_X)
		var panel := Panel.new()
		panel.add_theme_stylebox_override("panel", _ink_panel())
		panel.position = Vector2(x, COL_TOP)
		panel.size = Vector2(col_w, col_h)
		panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		sheet.add_child(panel)
		columns.append(panel)

		var font: Font = fonts[i]
		var name_label := Label.new()
		name_label.text = str(CANDIDATES[i][0])
		name_label.position = Vector2(PAD, 10)
		name_label.size = Vector2(col_w - 2.0 * PAD, 24)
		name_label.add_theme_font_override("font", UiTheme.font())
		name_label.add_theme_font_size_override("font_size", 16)
		name_label.add_theme_color_override("font_color", UiTheme.WARM)
		name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(name_label)
		name_labels.append(name_label)

		var y := 44.0
		for s in SIZES:
			var size := int(s)
			for w in WORDS:
				var word := str(w)
				var line_h := int(ceilf(font.get_height(size))) if font else size + 8
				var line_w := font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x if font else 0.0
				var l := Label.new()
				l.text = word
				l.position = Vector2(PAD, y)
				l.size = Vector2(maxf(line_w + 4.0, 8.0), float(line_h + 8))
				if font:
					l.add_theme_font_override("font", font)
				l.add_theme_font_size_override("font_size", size)
				l.add_theme_color_override("font_color", UiTheme.TEXT)
				l.mouse_filter = Control.MOUSE_FILTER_IGNORE
				panel.add_child(l)
				word_labels.append(l)
				word_col_of.append(i)
				y += float(line_h + 8)
			y += 10.0

func _run(out_dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	root.size = Vector2i(SHEET_W, SHEET_H)

	var fonts: Array = []
	for i in CANDIDATES.size():
		var entry: Array = CANDIDATES[i]
		var f := _load_font(str(entry[1]), str(entry[0]))
		_check(f != null, "%s loads from %s" % [entry[0], entry[1]])
		fonts.append(f)

	_build_sheet(fonts)
	await _frames(4)
	await create_timer(0.35).timeout
	await _frames(2)
	root.size = Vector2i(SHEET_W, SHEET_H)
	await _frames(2)

	var img := root.get_viewport().get_texture().get_image()
	if img == null:
		push_error("font_sheet: could not read the viewport image")
		quit(1)
		return
	img.convert(Image.FORMAT_RGBA8)
	if img.get_width() != SHEET_W or img.get_height() != SHEET_H:
		img.resize(SHEET_W, SHEET_H, Image.INTERPOLATE_LANCZOS)
	var path := ProjectSettings.globalize_path(out_dir) + "/font_sheet.png"
	var err := img.save_png(path)
	_check(err == OK and img.get_width() == SHEET_W and img.get_height() == SHEET_H,
		"saved %dx%d sheet %s" % [img.get_width(), img.get_height(), path])

	_check_layout(img)
	_check_render(img)

	print("FONT_SHEET %s: %s" % ["OK" if failures == 0 else "FAILED", path])
	quit(0 if failures == 0 else 1)

func _encloses(a: Rect2, b: Rect2) -> bool:
	return a.position.x <= b.position.x and a.end.x >= b.end.x \
		and a.position.y <= b.position.y and a.end.y >= b.end.y

func _intersects(a: Rect2, b: Rect2) -> bool:
	return a.position.x < b.end.x and b.position.x < a.end.x \
		and a.position.y < b.end.y and b.position.y < a.end.y

func _check_layout(img: Image) -> void:
	var sheet_rect := Rect2(0, 0, img.get_width(), img.get_height())
	var all_ok := true
	var overlaps := 0
	var i := 0
	while i < columns.size():
		var pr := columns[i].get_global_rect()
		if not _encloses(sheet_rect, pr):
			all_ok = false
			print("  column %d leaves the image: %s" % [i, pr])
		var names_r := name_labels[i].get_global_rect()
		if not _encloses(pr, names_r):
			all_ok = false
			print("  name label of column %d leaves its panel" % i)
		var j := 0
		while j < word_labels.size():
			if word_col_of[j] != i:
				j += 1
				continue
			var wr := word_labels[j].get_global_rect()
			if not _encloses(pr, wr):
				all_ok = false
				print("  word label '%s' (col %d) leaves its panel: %s" % [word_labels[j].text, i, wr])
			if not _encloses(sheet_rect, wr):
				all_ok = false
				print("  word label '%s' leaves the image" % word_labels[j].text)
			var k := j + 1
			while k < word_labels.size():
				if word_col_of[k] == i:
					var kr := word_labels[k].get_global_rect()
					if _intersects(wr, kr):
						overlaps += 1
						print("  overlap: '%s' with '%s' (col %d)" % [word_labels[j].text, word_labels[k].text, i])
				k += 1
			j += 1
		i += 1
	_check(all_ok, "every column and label stays inside its panel and inside the 1280x720 image")
	_check(overlaps == 0, "no two word labels overlap (%d overlaps)" % overlaps)

func _ink_pixels(img: Image, rect: Rect2) -> int:
	var n := 0
	var x := int(rect.position.x)
	while x < int(rect.end.x):
		var y := int(rect.position.y)
		while y < int(rect.end.y):
			var c := img.get_pixel(x, y)
			if c.get_luminance() > INK_LUM:
				n += 1
			y += 1
		x += 1
	return n

func _check_render(img: Image) -> void:
	var i := 0
	while i < columns.size():
		var pr := columns[i].get_global_rect()
		var area := Rect2(pr.position + Vector2(PAD, 40.0), Vector2(pr.size.x - 2.0 * PAD, pr.size.y - 50.0))
		var n := _ink_pixels(img, area)
		_check(n > 200, "column %d (%s): %d lit pixels — strokes are drawn on the ink panel" % [i, CANDIDATES[i][0], n])
		i += 1