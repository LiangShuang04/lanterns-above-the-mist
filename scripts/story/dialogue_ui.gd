class_name DialogueUI
extends CanvasLayer
## Bottom-centre dialogue panel (layer 7): speaker, typewriter RichTextLabel, numbered
## choice buttons, and a paper note reader panel. Freezes the player and frees the mouse
## while open, restores both on close.

signal closed

const CHARS_PER_SEC := 45.0
const PAPER := Color(0.86, 0.80, 0.66, 0.98)
const EDGE := Color(0.52, 0.42, 0.28)
const INK := Color(0.17, 0.13, 0.09)

static var _serif: SystemFont
static var _serif_bold: SystemFont

var runner: Dialogue
var npc: Node
var _open := false
var _data: Dictionary = {}
var _root: UiRoot
var _panel: PanelContainer
var _speaker: Label
var _text: RichTextLabel
var _choices_box: VBoxContainer
var _hint: Label
var _note_panel: PanelContainer
var _note_title: Label
var _note_text: Label
var _lines: Array = []
var _line_i := 0
var _typing := false
var _tween: Tween
var _choice_count := 0
var _player: Node
var _had_input_locked := false
var _prev_input_locked: Variant = null
var _prev_mode := Node.PROCESS_MODE_INHERIT
var _mouse_before := Input.MOUSE_MODE_VISIBLE

static func serif(bold: bool) -> SystemFont:
	if _serif == null:
		_serif = SystemFont.new()
		_serif.font_names = PackedStringArray(["Georgia", "Iowan Old Style", "Times New Roman", "Noto Serif", "DejaVu Serif", "serif"])
		_serif.font_weight = 400
		_serif_bold = _serif.duplicate()
		_serif_bold.font_weight = 700
	return _serif_bold if bold else _serif

func _init() -> void:
	layer = 7

func _ready() -> void:
	add_to_group("dialogue_ui")
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()

func _build() -> void:
	if _root != null:
		return
	_root = UiRoot.on(self)
	_panel = PanelContainer.new()
	_panel.name = "DialoguePanel"
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 1.0
	_panel.anchor_bottom = 1.0
	_panel.offset_left = -450
	_panel.offset_right = 450
	_panel.offset_top = -236
	_panel.offset_bottom = -28
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_theme_stylebox_override("panel", UiTheme.box(UiTheme.BG, UiTheme.BORDER, 1, 18.0, 3))
	_root.add_child(_panel)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 6)
	_panel.add_child(col)
	_speaker = UiTheme.label(col, 17, UiTheme.WARM)
	_text = RichTextLabel.new()
	_text.bbcode_enabled = false
	_text.fit_content = true
	_text.scroll_active = false
	_text.custom_minimum_size = Vector2(860, 66)
	_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_text.add_theme_font_size_override("normal_font_size", 17)
	_text.add_theme_color_override("default_color", UiTheme.TEXT)
	col.add_child(_text)
	_choices_box = VBoxContainer.new()
	_choices_box.add_theme_constant_override("separation", 4)
	col.add_child(_choices_box)
	_hint = UiTheme.label(col, 12, UiTheme.DIM)
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_panel.visible = false

	_note_panel = PanelContainer.new()
	_note_panel.name = "NotePanel"
	_note_panel.anchor_left = 0.5
	_note_panel.anchor_right = 0.5
	_note_panel.anchor_top = 0.5
	_note_panel.anchor_bottom = 0.5
	_note_panel.offset_left = -270
	_note_panel.offset_right = 270
	_note_panel.offset_top = -190
	_note_panel.offset_bottom = 190
	var paper := UiTheme.box(PAPER, EDGE, 1, 24.0, 2)
	paper.shadow_color = Color(0, 0, 0, 0.45)
	paper.shadow_size = 10
	paper.shadow_offset = Vector2(3, 5)
	_note_panel.add_theme_stylebox_override("panel", paper)
	_note_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(_note_panel)
	var ncol := VBoxContainer.new()
	ncol.add_theme_constant_override("separation", 12)
	_note_panel.add_child(ncol)
	_note_title = _ink(ncol, serif(true), 22)
	_note_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var rule := ColorRect.new()
	rule.color = Color(EDGE, 0.6)
	rule.custom_minimum_size = Vector2(0, 1)
	ncol.add_child(rule)
	_note_text = _ink(ncol, serif(false), 16)
	_note_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note_text.custom_minimum_size = Vector2(480, 190)
	_note_text.add_theme_constant_override("line_spacing", 4)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	ncol.add_child(row)
	UiTheme.button(row, "Close", close, Vector2(90, 30))
	_note_panel.visible = false

func _ink(parent: Node, f: Font, size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", f)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", INK)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0))
	parent.add_child(l)
	return l

func is_open() -> bool:
	return _open

func open(npc_node: Node, data: Dictionary) -> void:
	if not is_node_ready():
		_build()
	if _open:
		close()
	npc = npc_node
	_data = data if data is Dictionary else {}
	runner = Dialogue.new()
	runner.ended.connect(_on_runner_ended)
	_lines = []
	_line_i = 0
	_clear_choices()
	_note_panel.visible = false
	_open = true
	_lock()
	var node := runner.start(_data)
	if node.is_empty():
		close()
		return
	DialogueCamera.open_for(self, npc_node)
	_panel.visible = true
	Game.sfx("ui_open")
	_show_node(node)

func close() -> void:
	if not _open:
		return
	_open = false
	_typing = false
	if _tween and _tween.is_valid():
		_tween.kill()
	if _panel:
		_panel.visible = false
	if _note_panel:
		_note_panel.visible = false
	_clear_choices()
	_unlock()
	DialogueCamera.close_for(self)
	Game.sfx("ui_close")
	closed.emit()

func show_note(note_title: String, note_text: String) -> void:
	if not is_node_ready():
		_build()
	if _open:
		close()
	_note_title.text = note_title
	_note_text.text = note_text
	_open = true
	_panel.visible = false
	_choices_box.visible = true
	_note_panel.visible = true
	_lock()
	Game.sfx("ui_open")

func _show_node(node: Dictionary) -> void:
	var lines_v: Variant = node.get("lines", [])
	_lines = lines_v if lines_v is Array else []
	_line_i = 0
	_clear_choices()
	if _lines.is_empty():
		_after_lines()
	else:
		_show_line(0)

func _speaker_name(speaker: String) -> String:
	if speaker == "player":
		return "You"
	var n := str(_data.get("name", ""))
	if n == "" and npc != null:
		var nv: Variant = npc.get("display_name")
		if nv is String:
			n = nv
	var t := str(_data.get("title", ""))
	if t != "":
		return "%s  ·  %s" % [n, t]
	return n

func _show_line(i: int) -> void:
	var line: Variant = _lines[i]
	if not line is Dictionary:
		_advance_index()
		return
	var speaker := str(line.get("speaker", "npc"))
	_speaker.text = _speaker_name(speaker)
	_speaker.visible = true
	var text := str(line.get("text", ""))
	_text.text = text
	_text.visible_ratio = 0.0
	_hint.text = "E / Space / click to continue"
	_typing = true
	if _tween and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(_text, "visible_ratio", 1.0, maxf(0.05, float(text.length()) / CHARS_PER_SEC))
	_tween.finished.connect(func(): _typing = false)

func _advance_index() -> void:
	if _line_i + 1 < _lines.size():
		_line_i += 1
		_show_line(_line_i)
	else:
		_after_lines()

func advance() -> void:
	if not _open or _note_panel.visible:
		return
	if _typing or _text.visible_ratio < 1.0:
		if _tween and _tween.is_valid():
			_tween.kill()
		_text.visible_ratio = 1.0
		_typing = false
		return
	if _line_i + 1 < _lines.size():
		_line_i += 1
		_show_line(_line_i)
		return
	_after_lines()

func _after_lines() -> void:
	if runner == null:
		close()
		return
	if _lines.is_empty() and _line_i == 0 and not runner.choices().is_empty():
		_show_choices(runner.choices())
		return
	var cs := runner.choices()
	if cs.is_empty():
		runner.end()
		if _open:
			close()
		return
	_show_choices(cs)

func _show_choices(cs: Array) -> void:
	_clear_choices()
	_typing = false
	if _tween and _tween.is_valid():
		_tween.kill()
	_text.visible_ratio = 1.0
	_hint.text = "1-4 to choose · E / Space / click to continue · Esc to close"
	for i in cs.size():
		var c: Variant = cs[i]
		if not c is Dictionary:
			continue
		var label := "%d.  %s" % [i + 1, str(c.get("text", ""))]
		var b := UiTheme.button(_choices_box, label, Callable(_pick).bind(i), Vector2(0, 30))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_choice_count += 1

func _clear_choices() -> void:
	_choice_count = 0
	if _choices_box == null:
		return
	for child in _choices_box.get_children():
		_choices_box.remove_child(child)
		child.queue_free()

func _pick(i: int) -> void:
	if not _open or _note_panel.visible or runner == null:
		return
	var node := runner.choose(i)
	_clear_choices()
	if node.is_empty() or not _open:
		return
	_panel.visible = true
	_show_node(node)

func _on_runner_ended() -> void:
	if _open:
		close()

func _input(event: InputEvent) -> void:
	if not _open:
		return
	if _note_panel.visible:
		var key_ev := event as InputEventKey
		var mouse_ev := event as InputEventMouseButton
		var esc_note: bool = event.is_action_pressed("ui_cancel") or (key_ev != null and key_ev.pressed and not key_ev.echo and key_ev.physical_keycode == KEY_ESCAPE)
		var click_note: bool = mouse_ev != null and mouse_ev.pressed and mouse_ev.button_index == MOUSE_BUTTON_LEFT
		if esc_note or click_note:
			get_viewport().set_input_as_handled()
			close()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var k: Key = (event as InputEventKey).physical_keycode
		if k == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			close()
			return
		if event.is_action_pressed("interact") or k == KEY_E or k == KEY_SPACE or k == KEY_ENTER or k == KEY_KP_ENTER:
			get_viewport().set_input_as_handled()
			advance()
			return
		var num := -1
		if k >= KEY_1 and k <= KEY_4:
			num = int(k - KEY_1)
		elif k >= KEY_KP_1 and k <= KEY_KP_4:
			num = int(k - KEY_KP_1)
		if num >= 0 and num < _choice_count:
			get_viewport().set_input_as_handled()
			_pick(num)
			return
	elif event is InputEventMouseButton and event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var hovered := get_viewport().gui_get_hovered_control()
		if hovered is BaseButton:
			return
		get_viewport().set_input_as_handled()
		advance()

func _lock() -> void:
	_player = _find_player()
	_mouse_before = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if _player == null:
		return
	_had_input_locked = "input_locked" in _player
	if _had_input_locked:
		_prev_input_locked = _player.get("input_locked")
		_player.set("input_locked", true)
	else:
		_prev_mode = _player.process_mode
		_player.process_mode = Node.PROCESS_MODE_DISABLED

func _unlock() -> void:
	if _player != null and is_instance_valid(_player):
		if _had_input_locked:
			_player.set("input_locked", _prev_input_locked)
		else:
			_player.process_mode = _prev_mode
	_player = null
	Input.mouse_mode = _mouse_before

func _find_player() -> Node:
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null:
		return null
	var p := loop.get_first_node_in_group("player")
	if p == null:
		p = loop.root.find_child("Player", true, false)
	return p
