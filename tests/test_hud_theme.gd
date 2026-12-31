extends SceneTree
## HUD theme tests (story 009): recoloured textures, 9-slice margins, fonts.
## Run: godot --headless --path . --script res://tests/test_hud_theme.gd

var failures := 0

const HUD := "res://assets/ui/hud/"
const SRC := "res://assets/ui/third_party/crisp_quest/"
const FRAMES := ["panel", "tooltip", "ribbon", "quest_entry", "bar_frame", "slot_empty", "slot_filled", "slot_selected"]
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
	for pair in [["panel", "panel"], ["tooltip", "tooltip"], ["ribbon", "ribbon"], ["quest_entry", "quest_entry"], ["bar_frame", "bar_frame"], ["slot_empty", "slot"], ["slot_filled", "slot_hover"], ["slot_selected", "slot_selected"], ["bar_fill", "bar_fill_health"]]:
		var out_img := _img(HUD + pair[0] + ".png")
		var src_img := _img(SRC + pair[1] + ".png")
		var same := out_img != null and src_img != null and _opaque_count(out_img) == _opaque_count(src_img)
		if not same:
			alpha_ok = false
			print("  alpha mismatch ", pair[0], " ", _opaque_count(out_img), " vs ", _opaque_count(src_img))
	check(alpha_ok, "source alpha silhouette kept on all textures")
	var qe_out := _img(HUD + "quest_entry.png")
	var qe_src := _img(SRC + "quest_entry.png")
	check(qe_out != null and qe_src != null and is_equal_approx(qe_out.get_pixel(220, 44).a, qe_src.get_pixel(220, 44).a), "quest_entry keeps its translucent alpha (%.2f)" % (qe_out.get_pixel(220, 44).a if qe_out != null else -1.0))

	# flat ink body, thin gold line, no wood grain / studs (only ink, inner shadow, one gold per texture)
	for name in FRAMES:
		var img := _img(HUD + name + ".png")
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
		var ts := _trim_stats(img)
		var frac: float = float(ts.count) / maxf(float(ts.opaque), 1.0)
		check(ts.count > 20 and frac <= 0.20, "%s.png: thin muted-gold trim (%d px, %.1f%% of body)" % [name, ts.count, frac * 100.0])

	# AC-3: empty slot is an intentional quiet frame, states get clearer in order
	var s_empty := _img(HUD + "slot_empty.png")
	var s_filled := _img(HUD + "slot_filled.png")
	var s_sel := _img(HUD + "slot_selected.png")
	var st_e := _trim_stats(s_empty)
	var st_f := _trim_stats(s_filled)
	var st_s := _trim_stats(s_sel)
	check(st_e.count > 100 and st_e.opaque > 5000, "empty slot frame present: %d gold px on %d opaque px" % [st_e.count, st_e.opaque])
	check(st_e.avg_lum < st_f.avg_lum and st_f.avg_lum < st_s.avg_lum, "slot trim brightens empty %.2f < filled %.2f < selected %.2f" % [st_e.avg_lum, st_f.avg_lum, st_s.avg_lum])
	check(st_e.count > 100 and st_s.count > st_f.count, "slot trim lines thin: empty %d, filled %d, selected %d px" % [st_e.count, st_f.count, st_s.count])

	# AC-1: neutral light bar fill (tintable any colour)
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

	# AC-2: title font is Cinzel, body font stays the shared SystemFont
	var title_font := UiTheme.title_font()
	var body_font := UiTheme.font()
	check(title_font != null and title_font is FontFile and title_font.resource_path.ends_with("assets/ui/fonts/Cinzel-Variable.ttf"), "title_font() loads Cinzel-Variable.ttf (%s)" % (title_font.resource_path if title_font != null else "null"))
	check(UiTheme.title_font() == title_font, "title_font() is cached")
	var title_size := title_font.get_string_size("Lanterns", HORIZONTAL_ALIGNMENT_LEFT, -1, 32)
	check(title_size.x > 0.0 and title_size.y > 0.0, "title_font() measures text: %s" % str(title_size))
	check(body_font is SystemFont and UiTheme.theme().default_font == body_font, "body font unchanged: theme() still uses the shared SystemFont")
	var old_panel := UiTheme.theme().get_stylebox("panel", "PanelContainer")
	check(old_panel is StyleBoxFlat and not old_panel is StyleBoxTexture, "existing theme() panel is not restyled (still StyleBoxFlat)")

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
