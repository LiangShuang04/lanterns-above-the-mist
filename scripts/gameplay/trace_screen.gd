class_name TraceScreen
extends UiScreen
## The Insights screen (K, the "perks" action): cultivation progress, three schools
## (Thunder Palm, River's Bounty, Tide Body) of four insights each, bought with insight
## points and reset with "Reset Insights". Real-time like the Journal: the world keeps
## running, the mouse is freed while open and restored after, Esc or the key closes it,
## and it does not open over another ui_screen.

## Every player-facing string of the Insights screen lives here; school/insight names,
## colours and blurbs come from data/progression.json via the Progression autoload.
const CYAN := Color("#7fd4ff")          # cultivation bar colour
const CARD := Vector2(240, 78)
const CARD_PAD_X := 20.0
const CARD_PAD_Y := 10.0
const TITLE := "Insights"                # screen title
const TIER_LABEL := "%s · %d insight point%s"   # right of the title (realm · stage · points)
const STAGE_FALLBACK := "Stage %d"
const SIGNAL_TEXT := "%d / %d cultivation"   # under the title
const BTN_REROUTE := "Reset Insights"
const BTN_CLOSE := "Close"
const PIP_FILLED := "●"
const PIP_EMPTY := "○"
const REROUTE_TOAST := "Insights reset"
const REASON_NO_POINTS := "No insight points"
const REASON_MAXED := "Maxed"
const REASON_TIER := "Requires %s"
const REASON_NEEDS := "Needs %s"

var prog: Node
var tier_label: Label
var signal_bar: ProgressBar
var signal_text: Label
var columns: HBoxContainer
var reroute_button: Button
var close_button: Button
var cards: Array[Button] = []
var _card_ids: Array[String] = []
var _buyable_ids: Array[String] = []
var reason_labels: Dictionary = {}
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _pulse: Tween
var _pulse_styles: Array[StyleBoxFlat] = []
var _flash_id := ""

func _ready() -> void:
	layer = 7
	process_priority = 100
	add_to_group("ui_screen")
	add_to_group(ScreenBackdrop.SCREEN_GROUP)
	prog = get_node_or_null("/root/Progression")
	_build_base(Color(0.02, 0.02, 0.015, 0.85))
	var p := PanelContainer.new()
	p.set_anchors_preset(Control.PRESET_CENTER)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.grow_vertical = Control.GROW_DIRECTION_BOTH
	p.custom_minimum_size = Vector2(860, 0)
	root.add_child(p)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	p.add_child(col)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	col.add_child(head)
	var t := UiTheme.label(head, 22, UiTheme.WARM)
	t.text = TITLE
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tier_label = UiTheme.label(head, 13)
	reroute_button = UiTheme.button(head, BTN_REROUTE, _on_reroute, Vector2(132, 28))
	close_button = UiTheme.button(head, BTN_CLOSE, toggle, Vector2(80, 28))
	_make_focusable(reroute_button)
	_make_focusable(close_button)
	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", 10)
	col.add_child(srow)
	signal_bar = UiTheme.bar(srow, CYAN, Vector2(320, 8))
	signal_text = UiTheme.label(srow, 13, UiTheme.DIM)
	columns = HBoxContainer.new()
	columns.add_theme_constant_override("separation", 20)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(columns)
	visible = false
	if prog and prog.has_signal("traces_changed"):
		prog.traces_changed.connect(_on_traces_changed)
	refresh()

func _unhandled_input(event: InputEvent) -> void:
	if prog == null or Gameplay.cinematic_active(self):
		return
	var k := InputMap.has_action("perks") and event.is_action_pressed("perks")
	if not k and event is InputEventKey and event.pressed:
		k = event.physical_keycode == KEY_K or event.keycode == KEY_K
	if k:
		if visible or not UiScreen.any_open(get_tree(), self):
			toggle()
		get_viewport().set_input_as_handled()
	elif visible and (event.is_action_pressed("ui_cancel") or (event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE)):
		toggle()
		get_viewport().set_input_as_handled()

## Focus ring shared by the buttons and cards (the theme's focus style is empty).
static func focus_style(radius := 6.0, margin := 6.0) -> StyleBoxFlat:
	var s := UiTheme.box(Color(0, 0, 0, 0), UiTheme.WARM, 2, margin, int(radius))
	s.draw_center = false
	return s

func _make_focusable(b: BaseButton, radius := 6.0, margin := 6.0) -> void:
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_stylebox_override("focus", focus_style(radius, margin))
	b.mouse_entered.connect(func():
		if not b.disabled and b.focus_mode != Control.FOCUS_NONE and b.is_visible_in_tree():
			b.grab_focus()
	)

func toggle() -> void:
	if not visible and Gameplay.cinematic_active(self):
		return
	visible = not visible
	if visible:
		_mouse_before = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		refresh()
		focus_default()
		ScreenBackdrop.hold(self)
		Game.sfx("ui_open")
	else:
		ScreenBackdrop.release(self)
		Input.mouse_mode = _mouse_before
		_release_focus()
		_stop_pulse()
		Game.sfx("ui_close")

func _process(_delta: float) -> void:
	if visible:
		ScreenBackdrop.watch(self)

func _exit_tree() -> void:
	if visible:
		visible = false
		ScreenBackdrop.release(self)

func _release_focus() -> void:
	if not is_inside_tree():
		return
	var fo := get_viewport().gui_get_focus_owner()
	if fo != null and (fo == root or root.is_ancestor_of(fo)):
		get_viewport().gui_release_focus()

func _on_traces_changed() -> void:
	if visible:
		refresh()

func _realm_text() -> String:
	if prog and prog.has_method("realm_info"):
		var info: Variant = prog.call("realm_info")
		if info is Dictionary and str((info as Dictionary).get("name", "")) != "":
			var d: Dictionary = info
			var stage_nm := str(d.get("stage_name", ""))
			var stage_txt := stage_nm if stage_nm != "" else "Stage %d" % int(d.get("stage", 1))
			return "%s · %s" % [str(d.get("name", "")), stage_txt]
	return STAGE_FALLBACK % int(prog.tier) if prog else ""

func _stage_text(t: int) -> String:
	if prog and prog.has_method("stage_name"):
		return str(prog.call("stage_name", t))
	return STAGE_FALLBACK % t

func refresh() -> void:
	if prog == null:
		return
	var keep := _focused_card_id()
	_stop_pulse()
	cards.clear()
	reason_labels.clear()
	_card_ids.clear()
	_buyable_ids.clear()
	for c in columns.get_children():
		columns.remove_child(c)
		c.queue_free()
	var pts := int(prog.points)
	tier_label.text = TIER_LABEL % [_realm_text(), pts, "s" if pts != 1 else ""]
	signal_bar.value = clampf(float(prog.tier_progress()) * 100.0, 0.0, 100.0)
	signal_text.text = SIGNAL_TEXT % [int(prog.xp), int(prog.xp_for_tier(int(prog.tier) + 1))]
	for circuit in _circuits():
		_build_column(circuit)
	if _flash_id != "":
		var bought := find_child("Trace_%s" % _flash_id, true, false) as Button
		if keep == "" or bought != null:
			keep = _flash_id
		_flash_id = ""
		if bought:
			var tw := bought.create_tween()
			tw.tween_property(bought, "modulate", Color(1.7, 1.65, 1.55, 1.0), 0.10)
			tw.tween_property(bought, "modulate", Color.WHITE, 0.25)
	if visible:
		if keep == "" or not focus_card(keep):
			focus_default()
	if visible and not _pulse_styles.is_empty():
		_pulse = create_tween().set_loops()
		_pulse.tween_method(_set_pulse, 0.0, 1.0, 1.1)
		_pulse.tween_method(_set_pulse, 1.0, 0.0, 1.1)

func _focused_card_id() -> String:
	if not is_inside_tree():
		return ""
	var fo := get_viewport().gui_get_focus_owner()
	var card := fo as Button
	if card == null or not cards.has(card):
		return ""
	var n := str(card.name)
	return n.substr(6) if n.begins_with("Trace_") else ""

## Focuses the card with this trace id; false when it is not on screen.
func focus_card(id: String) -> bool:
	var b := find_child("Trace_%s" % id, true, false) as Button
	if b == null or not b.is_visible_in_tree():
		return false
	b.grab_focus()
	return get_viewport().gui_get_focus_owner() == b

## Initial focus for keyboard / pad: the first insight that can be bought, else the first
## card, else the reset or close button.
func focus_default() -> bool:
	if not visible:
		return false
	for id in _buyable_ids:
		if focus_card(id):
			return true
	for id in _card_ids:
		if focus_card(id):
			return true
	for b in [reroute_button, close_button]:
		if b != null and is_instance_valid(b) and b.is_visible_in_tree():
			b.grab_focus()
			if get_viewport().gui_get_focus_owner() == b:
				return true
	return false

func _build_column(circuit: Dictionary) -> void:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	column.custom_minimum_size.x = CARD.x
	columns.add_child(column)
	var color := _circuit_color(circuit)
	var name_l := UiTheme.label(column, 18, color)
	name_l.text = str(circuit.get("name", circuit.get("id", "?")))
	var blurb := UiTheme.label(column, 13, UiTheme.DIM)
	blurb.text = str(circuit.get("blurb", ""))
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 6)
	column.add_child(gap)
	var traces: Array = circuit.get("traces", [])
	for i in traces.size():
		if i > 0:
			var upper: Dictionary = traces[i - 1]
			var link := ColorRect.new()
			link.color = color if int(prog.rank(str(upper.get("id", "")))) > 0 else UiTheme.DIM
			link.custom_minimum_size = Vector2(2, 10)
			link.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			column.add_child(link)
		var card := _make_card(traces[i], color)
		card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		column.add_child(card)

## Card heights follow the wrapped description and lock reason so nothing overflows.
func _card_height(trace: Dictionary, reason: String) -> float:
	var font := UiTheme.font()
	var inner_w := CARD.x - CARD_PAD_X
	var h := font.get_height(15) + 2.0
	if reason != "":
		var rs := font.get_multiline_string_size(_reason_text(reason, trace), HORIZONTAL_ALIGNMENT_LEFT, inner_w, 11)
		h += maxf(rs.y, font.get_height(11)) + 2.0
	var ts := font.get_multiline_string_size(str(trace.get("text", "")), HORIZONTAL_ALIGNMENT_LEFT, inner_w, 12)
	h += maxf(ts.y, font.get_height(12))
	h += CARD_PAD_Y + 8.0
	return maxf(CARD.y, ceilf(h))

func _make_card(trace: Dictionary, color: Color) -> Button:
	var id := str(trace.get("id", ""))
	var r := clampi(int(prog.rank(id)), 0, int(trace.get("ranks", 1)))
	var max_r := int(trace.get("ranks", 1))
	var reason := str(prog.can_buy(id))
	var locked := reason != "" and reason != "max_rank"
	var b := Button.new()
	b.name = "Trace_%s" % id
	b.custom_minimum_size = Vector2(CARD.x, _card_height(trace, reason))
	_make_focusable(b, 10.0, 10.0)
	b.add_theme_font_size_override("font_size", 12)
	var style := _card_style(reason, r, max_r, color)
	b.add_theme_stylebox_override("normal", style)
	var hover: StyleBoxFlat = style.duplicate()
	hover.bg_color = Color(hover.bg_color, minf(1.0, hover.bg_color.a + 0.06))
	b.add_theme_stylebox_override("hover", hover)
	var pressed: StyleBoxFlat = style.duplicate()
	pressed.bg_color = Color(0.05, 0.05, 0.04, 0.95)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("disabled", style)
	if locked:
		b.modulate.a = 0.5
	if reason == "":
		_pulse_styles.append(style)
		_buyable_ids.append(id)
	_card_ids.append(id)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 10
	v.offset_top = 5
	v.offset_right = -10
	v.offset_bottom = -5
	v.add_theme_constant_override("separation", 2)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(v)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(row)
	var nm := UiTheme.label(row, 15)
	nm.text = str(trace.get("name", id))
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nm.clip_text = true
	nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if locked:
		nm.add_theme_color_override("font_color", UiTheme.DIM)
	elif r >= max_r:
		nm.add_theme_color_override("font_color", color)
	var pips := UiTheme.label(row, 13, color)
	pips.text = PIP_FILLED.repeat(r) + PIP_EMPTY.repeat(max_r - r)
	var reason_l := UiTheme.label(v, 11, UiTheme.DIM)
	reason_l.text = _reason_text(reason, trace)
	reason_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	reason_l.visible = reason != ""
	reason_labels[id] = reason_l
	var tx := UiTheme.label(v, 12, UiTheme.DIM if locked else UiTheme.TEXT)
	tx.text = str(trace.get("text", ""))
	tx.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tx.size_flags_vertical = Control.SIZE_EXPAND_FILL
	b.pressed.connect(_on_card_pressed.bind(id, reason))
	cards.append(b)
	return b

func _card_style(reason: String, r: int, max_r: int, color: Color) -> StyleBoxFlat:
	if r >= max_r:
		return UiTheme.box(Color(0.12, 0.11, 0.09, 0.92), color, 2, 10.0)
	if r > 0:
		return UiTheme.box(Color(0.10, 0.09, 0.08, 0.90), color, 1, 10.0)
	if reason == "":
		return UiTheme.box(Color(0.11, 0.10, 0.08, 0.92), UiTheme.WARM, 1, 10.0)
	return UiTheme.box(Color(0.09, 0.08, 0.07, 0.85), Color(UiTheme.BORDER, 0.5), 1, 10.0)

func _on_card_pressed(id: String, reason: String) -> void:
	if reason != "":
		Game.sfx("ui_error")
		return
	_flash_id = id
	if prog.buy(id):
		Game.sfx("equip")
	else:
		_flash_id = ""

func _on_reroute() -> void:
	prog.reroute()
	var hud := get_tree().get_first_node_in_group("hud")
	if hud and hud.has_method("toast"):
		hud.toast(REROUTE_TOAST)
	refresh()

func _reason_text(reason: String, trace: Dictionary) -> String:
	if reason == "no_points":
		return REASON_NO_POINTS
	if reason == "max_rank":
		return REASON_MAXED
	if reason.begins_with("locked_tier"):
		return REASON_TIER % _stage_text(int(trace.get("min_tier", 1)))
	if reason.begins_with("needs:"):
		var need := reason.get_slice(":", 1)
		return REASON_NEEDS % str(prog.trace(need).get("name", need))
	return reason

func _circuits() -> Array:
	var d: Dictionary = prog.data if prog.data is Dictionary else {}
	var cs = d.get("circuits", [])
	return cs if cs is Array else []

func _circuit_color(c: Dictionary) -> Color:
	var s := str(c.get("color", ""))
	if s.length() == 7 and s.begins_with("#"):
		return Color(s)
	return CYAN

func _set_pulse(v: float) -> void:
	for s in _pulse_styles:
		s.border_color = UiTheme.WARM.lerp(Color(1.0, 0.88, 0.60), v)

func _stop_pulse() -> void:
	if _pulse and _pulse.is_valid():
		_pulse.kill()
	_pulse = null
	_pulse_styles.clear()
