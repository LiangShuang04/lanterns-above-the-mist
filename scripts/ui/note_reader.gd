class_name NoteReader
extends PanelContainer
## A readable note (items with "readable": true and a "text"), shown on a sheet of paper:
## the item's name as its title, the text in ink, a Close button. Lives in the pack screen.

const PAPER := Color(0.86, 0.80, 0.66, 0.98)
const EDGE := Color(0.52, 0.42, 0.28)
const INK := Color(0.17, 0.13, 0.09)

static var _serif: SystemFont
static var _serif_bold: SystemFont

var title: Label
var text: Label
var close_button: Button
var item_id := ""

static func serif(bold: bool) -> SystemFont:
	if _serif == null:
		_serif = SystemFont.new()
		_serif.font_names = PackedStringArray(["Georgia", "Iowan Old Style", "Times New Roman", "Noto Serif", "DejaVu Serif", "serif"])
		_serif.font_weight = 400
		_serif_bold = _serif.duplicate()
		_serif_bold.font_weight = 700
	return _serif_bold if bold else _serif

func _init() -> void:
	var paper := UiTheme.box(PAPER, EDGE, 1, 26.0, 2)
	paper.shadow_color = Color(0, 0, 0, 0.45)
	paper.shadow_size = 10
	paper.shadow_offset = Vector2(3, 5)
	add_theme_stylebox_override("panel", paper)
	custom_minimum_size = Vector2(440, 0)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	add_child(col)
	title = _ink(col, serif(true), 22)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var rule := ColorRect.new()
	rule.color = Color(EDGE, 0.6)
	rule.custom_minimum_size = Vector2(0, 1)
	col.add_child(rule)
	text = _ink(col, serif(false), 16)
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.custom_minimum_size = Vector2(388, 0)
	text.add_theme_constant_override("line_spacing", 4)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	col.add_child(row)
	close_button = UiTheme.button(row, "Close", close, Vector2(90, 30))
	visible = false

func _ink(parent: Node, f: Font, size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", f)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", INK)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0))
	parent.add_child(l)
	return l

## Shows the note; false if the item has nothing to read.
func open(item: Dictionary) -> bool:
	if not item.get("readable", false) or str(item.get("text", "")).is_empty():
		return false
	item_id = item.id
	title.text = item.name
	text.text = str(item.text)
	visible = true
	reset_size()
	Game.sfx("ui_open")
	var st := Game.state()
	if st and st.has_method("read_note"):
		st.call("read_note", item_id)
	return true

func close() -> void:
	if visible:
		visible = false
		item_id = ""
		Game.sfx("ui_close")
