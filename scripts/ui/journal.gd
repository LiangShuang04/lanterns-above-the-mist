class_name Journal
extends UiScreen
## The journal (J): active and finished jobs on the left, the chosen one on the right with
## who gave it, the summary, every step (done, current with progress, still to come), the
## reward, and Track (the HUD tracker follows it). Real-time like the pack: the world keeps
## running and the mouse is freed. Rebuilt on open and on quest signals while open.

var list: VBoxContainer
var title: Label
var giver: Label
var summary: Label
var steps: VBoxContainer
var reward: Label
var outcome: Label
var track_button: Button
var empty: Label
var selected := ""
var _mouse_before := Input.MOUSE_MODE_VISIBLE

func _ready() -> void:
	layer = 7
	add_to_group("ui_screen")
	_build_base(Color(0, 0, 0, 0.35))
	var p := PanelContainer.new()
	p.set_anchors_preset(Control.PRESET_CENTER)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.grow_vertical = Control.GROW_DIRECTION_BOTH
	p.custom_minimum_size = Vector2(800, 520)
	root.add_child(p)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	p.add_child(col)
	var head := HBoxContainer.new()
	col.add_child(head)
	var t := UiTheme.label(head, 22, UiTheme.WARM)
	t.text = "Journal"
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiTheme.button(head, "Close", toggle, Vector2(80, 28))
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 16)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(body)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(250, 0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	list = VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 4)
	scroll.add_child(list)
	var rule := ColorRect.new()
	rule.color = Color(UiTheme.BORDER, 0.5)
	rule.custom_minimum_size = Vector2(1, 0)
	body.add_child(rule)
	var detail := VBoxContainer.new()
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.add_theme_constant_override("separation", 8)
	body.add_child(detail)
	title = UiTheme.label(detail, 20)
	giver = UiTheme.label(detail, 12, UiTheme.DIM)
	summary = _wrap(detail, 14)
	steps = VBoxContainer.new()
	steps.add_theme_constant_override("separation", 4)
	detail.add_child(steps)
	reward = _wrap(detail, 13, UiTheme.FOOD)
	outcome = _wrap(detail, 14, UiTheme.DIM)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail.add_child(spacer)
	track_button = UiTheme.button(detail, "Track", track_selected, Vector2(110, 32))
	track_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	empty = _wrap(detail, 14, UiTheme.DIM)
	empty.text = "No jobs yet. Notes, the radio and the people out here hand them out."
	visible = false
	QuestLog.listen(self, func(_kind, _id):
		if visible:
			refresh())

func _wrap(parent: Node, size: int, color := UiTheme.TEXT) -> Label:
	var l := UiTheme.label(parent, size, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 480
	return l

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("journal"):
		if visible or not UiScreen.any_open(get_tree(), self):
			toggle()
		get_viewport().set_input_as_handled()
	elif visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		toggle()
		get_viewport().set_input_as_handled()

func toggle() -> void:
	visible = not visible
	if visible:
		_mouse_before = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		refresh()
		Game.sfx("ui_open")
	else:
		Input.mouse_mode = _mouse_before
		Game.sfx("ui_close")

func refresh() -> void:
	for c in list.get_children():
		c.queue_free()
	var active := QuestLog.by_state("active")
	var done := QuestLog.by_state("done")
	var failed := QuestLog.by_state("failed")
	if selected == "" or QuestLog.status(selected).state == "":
		selected = QuestLog.current() if QuestLog.current() != "" else (done[0] if not done.is_empty() else "")
	_section("ACTIVE", active)
	_section("DONE", done)
	_section("FAILED", failed)
	show_quest(selected)

func _section(name: String, ids: Array[String]) -> void:
	if ids.is_empty():
		return
	var h := UiTheme.label(list, 11, UiTheme.DIM)
	h.text = name
	for id in ids:
		var q := QuestLog.get_def(id)
		var b := Button.new()
		b.text = ("◆ " if id == QuestLog.current() and name == "ACTIVE" else "") + str(q.get("title", id))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.focus_mode = Control.FOCUS_NONE
		b.toggle_mode = true
		b.button_pressed = id == selected
		b.add_theme_font_size_override("font_size", 14)
		if name != "ACTIVE":
			b.add_theme_color_override("font_color", UiTheme.DIM)
		b.pressed.connect(func():
			Game.sfx("ui_click")
			selected = id
			refresh())
		list.add_child(b)

func show_quest(id: String) -> void:
	for c in steps.get_children():
		c.queue_free()
	var q := QuestLog.get_def(id)
	var none := q.is_empty()
	empty.visible = none
	for n in [title, giver, summary, reward, outcome, track_button]:
		n.visible = not none
	if none:
		return
	var s := QuestLog.status(id)
	title.text = str(q.get("title", id))
	giver.text = {"radio": "OVER THE RADIO", "note": "FROM A NOTE"}.get(q.get("giver", ""), str(q.get("giver", "")).to_upper())
	summary.text = str(q.get("summary", ""))
	var list_steps: Array = q.get("steps", [])
	for i in list_steps.size():
		var st: Dictionary = list_steps[i]
		var row := UiTheme.label(steps, 14)
		var finished: bool = s.state == "done" or i < s.step
		if finished:
			row.text = "✓  " + str(st.get("text", ""))
			row.modulate = Color(0.6, 0.8, 0.5)
		elif i == s.step and s.state == "active":
			row.text = "▸  " + QuestLog.step_line(id)
		else:
			row.text = "·  " + str(st.get("text", ""))
			row.modulate = UiTheme.DIM
	reward.text = "Reward: " + QuestLog.reward_line(id)
	outcome.text = str(q.get("complete_text", "")) if s.state == "done" else ""
	outcome.visible = s.state == "done"
	track_button.visible = s.state == "active"
	track_button.text = "Tracked" if QuestLog.current() == id else "Track"
	track_button.disabled = QuestLog.current() == id

func track_selected() -> void:
	QuestLog.tracked = selected
	var hud := get_tree().get_first_node_in_group("hud")
	if hud and hud.has_method("update_tracker"):
		hud.update_tracker()
	refresh()
