class_name SaveSlots
extends Control
## The save-slot screen shared by the title (Load Game) and the pause menu (Save Game /
## Load Game): five cards (Autosave, Slot 1-3, Quicksave) showing realm / location, play
## time and date. Empty, damaged and valid saves are told apart; overwriting and deleting
## ask first; a corrupt file is shown as damaged and never crashes. Keyboard and gamepad
## navigation go through Control focus (arrows / d-pad, ui_accept, ui_cancel / B closes).

signal slot_chosen(slot: String, mode: String)
signal slot_deleted(slot: String)
signal closed

const SLOT_ORDER := ["auto", "slot1", "slot2", "slot3", "quick"]
const SLOT_TITLES := {"auto": "Autosave", "slot1": "Slot 1", "slot2": "Slot 2", "slot3": "Slot 3", "quick": "Quicksave"}
const ERROR_COLOR := Color(1.0, 0.58, 0.48)

var mode := "load"
var panel: PanelContainer
var backdrop: ColorRect
var title: Label
var subtitle: Label
var list: VBoxContainer
var back_button: Button
var message: Label
var confirm_layer: Control
var confirm_panel: PanelContainer
var confirm_backdrop: ColorRect
var confirm_title: Label
var confirm_body: Label
var confirm_cancel: Button
var confirm_ok: Button
var _built := false
var _cards := {}
var _deletes := {}
var _infos := {}
var _pending_action := ""
var _pending_slot := ""

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	_ensure_built()
	_fit_to_parent()
	var p := get_parent_control()
	if p != null and not p.resized.is_connected(_fit_to_parent):
		p.resized.connect(_fit_to_parent)

## The dialog always covers its parent UI root, whatever the window size.
func _fit_to_parent() -> void:
	var p := get_parent_control()
	if p == null:
		return
	position = Vector2.ZERO
	size = p.size

func _ensure_built() -> void:
	if _built:
		return
	_built = true
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0.015, 0.025, 0.022, 0.68)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop = dim
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel = PanelContainer.new()
	panel.custom_minimum_size = Vector2(780, 0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	panel.add_child(col)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	col.add_child(head)
	title = UiTheme.label(head, 24, UiTheme.WARM)
	title.text = "Load Game"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	back_button = _make_button(head, "Back", close, Vector2(88, 32))
	back_button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle = UiTheme.label(col, 13, UiTheme.DIM)
	subtitle.text = "Choose a save to load."
	var rule := ColorRect.new()
	rule.color = Color(UiTheme.BORDER, 0.6)
	rule.custom_minimum_size = Vector2(0, 1)
	col.add_child(rule)
	list = VBoxContainer.new()
	list.add_theme_constant_override("separation", 8)
	col.add_child(list)
	message = UiTheme.label(col, 13, ERROR_COLOR)
	message.visible = false
	_build_confirm()

func _build_confirm() -> void:
	confirm_layer = Control.new()
	confirm_layer.mouse_filter = Control.MOUSE_FILTER_STOP
	confirm_layer.visible = false
	add_child(confirm_layer)
	confirm_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dim := ColorRect.new()
	dim.color = Color(0.015, 0.025, 0.022, 0.5)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	confirm_layer.add_child(dim)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	confirm_backdrop = dim
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	confirm_layer.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	confirm_panel = PanelContainer.new()
	confirm_panel.custom_minimum_size = Vector2(460, 0)
	center.add_child(confirm_panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	confirm_panel.add_child(col)
	confirm_title = UiTheme.label(col, 22, UiTheme.WARM)
	confirm_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	confirm_body = UiTheme.label(col, 14)
	confirm_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	confirm_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	confirm_body.custom_minimum_size = Vector2(400, 40)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 12)
	col.add_child(row)
	confirm_cancel = _make_button(row, "Cancel", _cancel_confirm, Vector2(140, 36))
	confirm_cancel.alignment = HORIZONTAL_ALIGNMENT_CENTER
	confirm_ok = _make_button(row, "Overwrite", _confirm_ok, Vector2(140, 36))
	confirm_ok.alignment = HORIZONTAL_ALIGNMENT_CENTER
	confirm_ok.add_theme_color_override("font_color", Color(1.0, 0.86, 0.68))

func _make_button(parent: Node, text: String, action: Callable, min_size := Vector2(0, 40)) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = min_size
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_font_size_override("font_size", 15)
	var focus := UiTheme.box(Color(0, 0, 0, 0), UiTheme.WARM, 2, 6.0)
	focus.draw_center = false
	focus.content_margin_left = 12
	focus.content_margin_right = 12
	b.add_theme_stylebox_override("focus", focus)
	b.pressed.connect(func(): Game.sfx("ui_click"))
	b.pressed.connect(action)
	b.mouse_entered.connect(func():
		if not b.disabled and b.focus_mode != Control.FOCUS_NONE and b.is_visible_in_tree():
			b.grab_focus()
	)
	parent.add_child(b)
	return b

func open(new_mode := "load") -> void:
	_ensure_built()
	_fit_to_parent()
	mode = "save" if new_mode == "save" else "load"
	title.text = "Save Game" if mode == "save" else "Load Game"
	subtitle.text = "Choose a slot to save to." if mode == "save" else "Choose a save to load."
	message.visible = false
	_hide_confirm()
	visible = true
	refresh()
	_focus_first.call_deferred()

func close() -> void:
	if not visible:
		return
	_hide_confirm()
	visible = false
	closed.emit()

func show_error(text: String) -> void:
	if message == null:
		return
	message.text = text
	message.visible = text != ""

func refresh() -> void:
	_ensure_built()
	var st := Game.state()
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	_cards.clear()
	_deletes.clear()
	_infos.clear()
	var slots: Array = []
	if st != null and st.has_method("list_slots"):
		slots = st.call("list_slots")
	else:
		for slot in SLOT_ORDER:
			slots.append({"slot": slot, "exists": false, "status": "empty"})
	for info in slots:
		if not info is Dictionary:
			continue
		var slot := str(info.get("slot", ""))
		if slot == "":
			continue
		_infos[slot] = info
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		list.add_child(row)
		var card := _make_button(row, _card_text(slot, info), _on_card.bind(slot), Vector2(0, 66))
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.alignment = HORIZONTAL_ALIGNMENT_LEFT
		card.disabled = not _card_enabled(slot, info)
		if str(info.get("status", "empty")) == "damaged":
			card.add_theme_color_override("font_color", ERROR_COLOR)
		_cards[slot] = card
		var del := _make_button(row, "Delete", _on_delete.bind(slot), Vector2(92, 66))
		del.alignment = HORIZONTAL_ALIGNMENT_CENTER
		del.visible = bool(info.get("exists", false))
		_deletes[slot] = del

func _card_enabled(_slot: String, info: Dictionary) -> bool:
	if mode == "save":
		return true
	return str(info.get("status", "empty")) == "ok"

func _card_text(slot: String, info: Dictionary) -> String:
	var head := str(SLOT_TITLES.get(slot, slot.capitalize()))
	var status := str(info.get("status", "empty"))
	if status == "empty":
		return "%s\nEmpty" % head
	if status == "damaged":
		return "%s\nDamaged - unreadable save" % head
	var realm := str(info.get("realm", "")).strip_edges()
	if realm == "":
		realm = "Unknown realm"
	var loc := str(info.get("location", "")).strip_edges()
	if loc == "":
		loc = UiTheme.level_name("wasteland")
	var play := format_play_time(float(info.get("play_time", 0.0)))
	var date := format_date(str(info.get("saved_at", "")))
	return "%s\n%s  ·  %s\nPlay time %s  ·  %s" % [head, realm, loc, play, date]

func _on_card(slot: String) -> void:
	if slot == "" or not _infos.has(slot):
		return
	var info: Dictionary = _infos[slot]
	if not _card_enabled(slot, info):
		return
	var label := str(SLOT_TITLES.get(slot, slot))
	if mode == "save":
		if bool(info.get("exists", false)):
			_ask_confirm("save", slot, "Overwrite %s?" % label, "The save in %s will be replaced. This cannot be undone." % label, "Overwrite")
		else:
			slot_chosen.emit(slot, "save")
	else:
		slot_chosen.emit(slot, "load")

func _on_delete(slot: String) -> void:
	if slot == "" or not _infos.has(slot):
		return
	if not bool(_infos[slot].get("exists", false)):
		return
	var label := str(SLOT_TITLES.get(slot, slot))
	_ask_confirm("delete", slot, "Delete %s?" % label, "This save will be removed from %s. This cannot be undone." % label, "Delete")

func _ask_confirm(kind: String, slot: String, title_text: String, body_text: String, ok_text: String) -> void:
	_pending_action = kind
	_pending_slot = slot
	confirm_title.text = title_text
	confirm_body.text = body_text
	confirm_ok.text = ok_text
	panel.visible = false
	confirm_layer.visible = true
	confirm_cancel.grab_focus()

func _hide_confirm() -> void:
	if confirm_layer != null:
		confirm_layer.visible = false
	if panel != null:
		panel.visible = true

func _cancel_confirm() -> void:
	var slot := _pending_slot
	_pending_action = ""
	_pending_slot = ""
	_hide_confirm()
	if visible:
		_focus_slot(slot)

func _confirm_ok() -> void:
	var kind := _pending_action
	var slot := _pending_slot
	_pending_action = ""
	_pending_slot = ""
	_hide_confirm()
	if kind == "save":
		slot_chosen.emit(slot, "save")
	elif kind == "delete":
		var st := Game.state()
		if st != null and st.has_method("delete_slot"):
			st.call("delete_slot", slot)
		refresh()
		slot_deleted.emit(slot)
		_focus_first()

func _focus_first() -> void:
	if not visible or (confirm_layer != null and confirm_layer.visible):
		return
	for slot in SLOT_ORDER:
		if _cards.has(slot) and is_instance_valid(_cards[slot]) and not (_cards[slot] as Button).disabled and (_cards[slot] as Button).is_visible_in_tree():
			(_cards[slot] as Button).grab_focus()
			return
	if back_button != null and is_instance_valid(back_button):
		back_button.grab_focus()

func _focus_slot(slot: String) -> void:
	if _cards.has(slot) and is_instance_valid(_cards[slot]) and not (_cards[slot] as Button).disabled:
		(_cards[slot] as Button).grab_focus()
	else:
		_focus_first()

func _input(event: InputEvent) -> void:
	if not visible or event.is_echo():
		return
	if not event.is_action_pressed("ui_cancel"):
		return
	if confirm_layer != null and confirm_layer.visible:
		_cancel_confirm()
	else:
		close()
	get_viewport().set_input_as_handled()

static func format_play_time(seconds: float) -> String:
	var total := maxi(0, int(seconds))
	var h := total / 3600
	var m := (total % 3600) / 60
	var s := total % 60
	if h > 0:
		return "%dh %02dm" % [h, m]
	if m > 0:
		return "%dm %02ds" % [m, s]
	return "%ds" % s

static func format_date(saved_at: String) -> String:
	var t := saved_at.strip_edges()
	if t == "":
		return "Unknown date"
	t = t.replace("T", " ")
	return t.left(16) if t.length() >= 16 else t
