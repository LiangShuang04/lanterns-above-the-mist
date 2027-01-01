class_name UiTheme
## The one Theme every screen shares (HUD, pack, pause, death, loading, title): dark ink
## panels with jade and pale-gold accents, SystemFont weight 600. Sizes are for a 1280×720
## design area; UiRoot scales that area up to the real window (4K = ×3).
## Also the UI text from data/ui_text.json, the game title, and the shared colours.

const BG := Color(0.065, 0.080, 0.074, 0.88)
const BORDER := Color(0.42, 0.50, 0.42, 0.9)
const WARM := Color(0.85, 0.76, 0.52)
const TEXT := Color(0.92, 0.91, 0.85)
const DIM := Color(0.64, 0.68, 0.62)
const HEALTH := Color(0.76, 0.34, 0.27)
const WATER := Color(0.38, 0.60, 0.62)
const FOOD := Color(0.80, 0.64, 0.36)
const RADS := Color(0.48, 0.68, 0.52)
const JADE := Color(0.36, 0.56, 0.46)
const INK := Color(0.045, 0.060, 0.055)
const TEXT_PATH := "res://data/ui_text.json"
const DEFAULT_TITLE := "Lanterns Above the Mist"
const DEFAULT_SUBTITLE := "Nine lanterns. One last disciple."

static var _theme: Theme
static var _font: SystemFont
static var _text := {}
static var _rng := RandomNumberGenerator.new()

static func font() -> SystemFont:
	if _font == null:
		_font = SystemFont.new()
		_font.font_weight = 600
	return _font

static func box(bg: Color, border: Color, width := 1, margin := 14.0, radius := 3) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(width)
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(margin)
	return s

static func theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	t.default_font = font()
	t.default_font_size = 15
	var panel := box(BG, BORDER)
	t.set_stylebox("panel", "PanelContainer", panel)
	t.set_stylebox("panel", "Panel", panel)
	# Label: rice paper white with a soft ink shadow, readable over bright mist
	t.set_color("font_color", "Label", TEXT)
	t.set_color("font_shadow_color", "Label", Color(0.02, 0.04, 0.03, 0.6))
	t.set_constant("shadow_offset_x", "Label", 0)
	t.set_constant("shadow_offset_y", "Label", 1)
	# Button: ink plaque with a jade edge, pale gold on hover and press
	var normal := box(Color(0.10, 0.135, 0.12, 0.92), Color(0.42, 0.50, 0.42, 0.65), 1, 6.0)
	normal.content_margin_left = 12
	normal.content_margin_right = 12
	var hover: StyleBoxFlat = normal.duplicate()
	hover.bg_color = Color(0.15, 0.19, 0.16, 0.95)
	hover.border_color = WARM
	var pressed: StyleBoxFlat = normal.duplicate()
	pressed.bg_color = Color(0.05, 0.07, 0.06, 0.95)
	pressed.border_color = WARM
	var disabled: StyleBoxFlat = normal.duplicate()
	disabled.bg_color = Color(0.09, 0.11, 0.10, 0.6)
	disabled.border_color = Color(0.30, 0.34, 0.31, 0.4)
	for kind in ["Button", "OptionButton"]:
		t.set_stylebox("normal", kind, normal)
		t.set_stylebox("hover", kind, hover)
		t.set_stylebox("pressed", kind, pressed)
		t.set_stylebox("hover_pressed", kind, pressed)
		t.set_stylebox("disabled", kind, disabled)
		t.set_stylebox("focus", kind, StyleBoxEmpty.new())
		t.set_color("font_color", kind, TEXT)
		t.set_color("font_hover_color", kind, Color(1.0, 0.96, 0.86))
		t.set_color("font_pressed_color", kind, WARM)
		t.set_color("font_hover_pressed_color", kind, WARM)
		t.set_color("font_disabled_color", kind, Color(0.48, 0.52, 0.47))
	# ProgressBar: a thin ink trough; each bar overrides its own fill colour
	t.set_stylebox("background", "ProgressBar", box(Color(0.03, 0.045, 0.04, 0.7), Color(0.42, 0.50, 0.42, 0.45), 1, 0.0, 1))
	t.set_stylebox("fill", "ProgressBar", box(TEXT, Color(0, 0, 0, 0), 0, 0.0, 1))
	# HSlider: jade track, pale gold grabber
	t.set_stylebox("slider", "HSlider", box(Color(0.03, 0.045, 0.04, 0.8), Color(0.42, 0.50, 0.42, 0.6), 1, 2.0, 2))
	t.set_stylebox("grabber_area", "HSlider", box(Color(0.32, 0.50, 0.42), Color(0, 0, 0, 0), 0, 2.0, 2))
	t.set_stylebox("grabber_area_highlight", "HSlider", box(WARM, Color(0, 0, 0, 0), 0, 2.0, 2))
	t.set_icon("grabber", "HSlider", _grabber(Color(0.90, 0.82, 0.58)))
	t.set_icon("grabber_highlight", "HSlider", _grabber(Color(1.0, 0.94, 0.72)))
	# Tooltips in the same ink panel style
	t.set_stylebox("panel", "TooltipPanel", box(Color(0.05, 0.07, 0.06, 0.95), BORDER, 1, 8.0))
	t.set_color("font_color", "TooltipLabel", TEXT)
	t.set_font_size("font_size", "TooltipLabel", 14)
	_theme = t
	return t

static func _grabber(c: Color) -> Texture2D:
	var img := Image.create(14, 14, false, Image.FORMAT_RGBA8)
	for y in 14:
		for x in 14:
			var d := Vector2(x - 6.5, y - 6.5).length()
			img.set_pixel(x, y, Color(c, clampf(6.5 - d, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)

## A label in the shared font at a design size (px at 1280×720).
static func label(parent: Node, size := 15, color := TEXT) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	if color != TEXT:
		l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

static func button(parent: Node, text: String, action: Callable, min_size := Vector2(96, 32)) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = min_size
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(func(): Game.sfx("ui_click"))
	b.pressed.connect(action)
	parent.add_child(b)
	return b

## A ProgressBar with its own fill colour.
static func bar(parent: Node, fill: Color, size := Vector2(150, 8)) -> ProgressBar:
	var b := ProgressBar.new()
	b.show_percentage = false
	b.custom_minimum_size = size
	b.max_value = 100.0
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.add_theme_stylebox_override("fill", box(fill, Color(0, 0, 0, 0), 0, 0.0, 1))
	parent.add_child(b)
	return b

## A ProgressBar with its own fill colour, plus a trailing block (orange by default).
static func damage_bar(parent: Node, fill: Color, size := Vector2(150, 8), trail := Color(0, 0, 0, 0), trail_alt := Color(0, 0, 0, 0)) -> DamageBar:
	var b := DamageBar.new()
	b.custom_minimum_size = size
	b.max_value = 100.0
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.add_theme_stylebox_override("fill", box(fill, Color(0, 0, 0, 0), 0, 0.0, 1))
	if trail.a > 0.0:
		b.set_trail_color(trail, trail_alt)
	parent.add_child(b)
	return b

## Lines from data/ui_text.json (loading_tips, death_messages, pause_quotes, low_health,
## pack_full) and level_names; a fallback line when the file or key is missing.
static func lines(key: String) -> Array:
	if _text.is_empty():
		var f := FileAccess.open(TEXT_PATH, FileAccess.READ)
		var parsed = JSON.parse_string(f.get_as_text()) if f else null
		_text = parsed if parsed is Dictionary else {"_": true}
	var l = _text.get(key, [])
	return l if l is Array else []

static func pick(key: String, fallback := "") -> String:
	var l := lines(key)
	return fallback if l.is_empty() else str(l[_rng.randi() % l.size()])

static func level_name(id := "wasteland") -> String:
	lines("_")
	var names = _text.get("level_names", {})
	return str(names.get(id, "The Mistsea Terraces")) if names is Dictionary else "The Mistsea Terraces"

## The game's title from data/ui_text.json (key "game_title"), or the fallback when missing.
static func game_title() -> String:
	lines("_")
	var t = _text.get("game_title", "")
	return str(t).strip_edges() if t is String and str(t).strip_edges() != "" else DEFAULT_TITLE

## The one-line subtitle from data/ui_text.json (key "game_subtitle"), or the fallback.
static func game_subtitle() -> String:
	lines("_")
	var t = _text.get("game_subtitle", "")
	return str(t).strip_edges() if t is String and str(t).strip_edges() != "" else DEFAULT_SUBTITLE

## A line from a nested list in ui_text.json, e.g. pick_in("quest_ui", "done").
static func pick_in(group: String, key: String, fallback := "") -> String:
	lines("_")
	var g = _text.get(group, {})
	var l = g.get(key, []) if g is Dictionary else []
	return fallback if not l is Array or l.is_empty() else str(l[_rng.randi() % l.size()])

## Shared torn ink-wash HUD art (built by tools/recolor_hud_textures.gd) and its 9-slice
## helpers for the newer HUD screens. Existing theme() widgets are unchanged. The margins
## below are the 9-slice safe zones the tool keeps clear: the lantern mark and the ragged
## tears sit inside the panel margin, the selected slot's glow inside the slot margin, and
## the bar fill's dry tail inside the right 8 px. Frames are torn ink silhouettes with a
## soft uneven alpha edge and no outline; only the selected slot glows warm.
const HUD_DIR := "res://assets/ui/hud/"
const TITLE_FONT_PATH := "res://assets/ui/fonts/MaShanZheng-Latin.ttf"
const HEADING_FONT_PATH := "res://assets/ui/fonts/ShipporiMincho-Latin.ttf"
const HUD_PANEL_MARGIN := 20
const HUD_SLOT_MARGIN := 16
const HUD_BAR_FRAME_MARGIN_X := 8
const HUD_BAR_FRAME_MARGIN_Y := 8
const HUD_BAR_FILL_MARGIN_X := 8
const HUD_BAR_FILL_MARGIN_Y := 6
const HUD_ENTRY_MARGIN_X := 16
const HUD_ENTRY_MARGIN_Y := 16
const HUD_STROKE_MARGIN_X := 36
const HUD_STROKE_MARGIN_Y := 16
## Story 022: bright label ink for the bottom-corner HUD texts over dark ink strokes.
const HUD_LABEL := Color(0.95, 0.94, 0.88)
const HUD_DENSE_ALPHA := 0.96

static var _hud_textures := {}
static var _title_font: Font
static var _heading_font: Font

static func _hud_texture(name: String) -> Texture2D:
	var cached: Texture2D = _hud_textures.get(name) as Texture2D
	if cached != null:
		return cached
	var path := HUD_DIR + name + ".png"
	var tex: Texture2D = null
	if ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	if tex == null:
		push_warning("UiTheme: missing HUD texture " + path)
	_hud_textures[name] = tex
	return tex

static func _hud_box(name: String, margin_x: int, margin_y: int, content_x: float, content_y: float) -> StyleBoxTexture:
	var s := StyleBoxTexture.new()
	s.texture = _hud_texture(name)
	s.texture_margin_left = margin_x
	s.texture_margin_right = margin_x
	s.texture_margin_top = margin_y
	s.texture_margin_bottom = margin_y
	s.content_margin_left = content_x
	s.content_margin_right = content_x
	s.content_margin_top = content_y
	s.content_margin_bottom = content_y
	return s

## Torn ink-wash panel (about 70 % opaque) with a soft uneven edge, no outline, and a
## small lantern mark in the top-left corner, fixed inside the 9-slice margin so it
## never stretches.
static func panel_style() -> StyleBoxTexture:
	return _hud_box("panel", HUD_PANEL_MARGIN, HUD_PANEL_MARGIN, 16.0, 16.0)

## Slot frame: "empty" and "filled" are quiet ink with no line; "selected" adds a soft
## warm lantern glow inside the torn edge.
static func slot_style(state: String) -> StyleBoxTexture:
	var tex := "slot_empty"
	match state:
		"filled":
			tex = "slot_filled"
		"selected":
			tex = "slot_selected"
	return _hud_box(tex, HUD_SLOT_MARGIN, HUD_SLOT_MARGIN, 6.0, 6.0)

## Faint ink stroke under a bar (no box, no line).
static func bar_frame_style() -> StyleBoxTexture:
	return _hud_box("bar_frame", HUD_BAR_FRAME_MARGIN_X, HUD_BAR_FRAME_MARGIN_Y, 0.0, 0.0)

## Neutral light brush-stroke bar fill, tinted with color (health red, qi jade, trail
## orange...). One brush stroke with a dry tail inside the fixed right 8 px slice, so it
## holds at any bar width from 120 to 420 px.
static func bar_fill_style(color: Color) -> StyleBoxTexture:
	var s := _hud_box("bar_fill", HUD_BAR_FILL_MARGIN_X, HUD_BAR_FILL_MARGIN_Y, 0.0, 0.0)
	s.modulate_color = color
	return s

## Row background for quest entries.
static func entry_style() -> StyleBoxTexture:
	return _hud_box("quest_entry", HUD_ENTRY_MARGIN_X, HUD_ENTRY_MARGIN_Y, 14.0, 6.0)

## One ink-wash brush stroke (built by tools/recolor_hud_textures.gd as ink_stroke.png),
## neutral white so the caller's dark tint colours it: dry-brush ends in the fixed 36 px
## slices, lighter wash in the middle. 9-sliced so it holds at any width from 80 to 600 px.
static func stroke_style(color: Color, content_x := 0.0, content_y := 0.0) -> StyleBoxTexture:
	var s := _hud_box("ink_stroke", HUD_STROKE_MARGIN_X, HUD_STROKE_MARGIN_Y, content_x, content_y)
	s.modulate_color = color
	return s

## Story 022: the denser wash of the same ink brush stroke (ink_stroke_dense.png) for
## texts that must hold 4.5:1 contrast over sunlit grass (vitals block, weapon panel).
static func dense_stroke_style(color: Color, content_x := 0.0, content_y := 0.0) -> StyleBoxTexture:
	var s := _hud_box("ink_stroke_dense", HUD_STROKE_MARGIN_X, HUD_STROKE_MARGIN_Y, content_x, content_y)
	s.modulate_color = color
	return s

## Weapon/armor panel background: the dense brush-stroke wash, no boxed rectangle.
## The right content margin (44 px) keeps even the longest item line clear of the
## stroke's 36 px dry tail.
static func equipment_style() -> StyleBoxTexture:
	var s := _hud_box("ink_stroke_dense", HUD_STROKE_MARGIN_X, HUD_STROKE_MARGIN_Y, 18.0, 12.0)
	s.content_margin_right = 44.0
	s.modulate_color = Color(INK, HUD_DENSE_ALPHA)
	return s

## Ma Shan Zheng for titles 26 px and up only.
static func title_font() -> Font:
	if _title_font != null:
		return _title_font
	if ResourceLoader.exists(TITLE_FONT_PATH):
		_title_font = load(TITLE_FONT_PATH) as Font
	if _title_font == null:
		push_warning("UiTheme: missing title font " + TITLE_FONT_PATH)
		_title_font = font()
	return _title_font

## Shippori Mincho for headings and labels 14-24 px. Body text below 14 px keeps font().
static func heading_font() -> Font:
	if _heading_font != null:
		return _heading_font
	if ResourceLoader.exists(HEADING_FONT_PATH):
		_heading_font = load(HEADING_FONT_PATH) as Font
	if _heading_font == null:
		push_warning("UiTheme: missing heading font " + HEADING_FONT_PATH)
		_heading_font = font()
	return _heading_font
