class_name Journal
extends UiScreen
## The journal (J): two tabs, Quests and Bestiary, in the shared UiTheme style.
## Quests: active and finished jobs on the left, the chosen one on the right with who gave
## it, the summary, every step (done, current with progress, still to come), the reward,
## and Track (the HUD tracker follows it). Bestiary: the beasts met or killed (Bestiary).
## Real-time like the pack: the world keeps running and the mouse is freed. Rebuilt on open
## and on quest signals while open; keyboard and gamepad focus navigation (d-pad / arrows,
## ui_accept, ui_page_up/down or the tab bar for tabs, B / Esc to close).

var tabs: TabContainer
var bestiary: Bestiary
var close_button: Button
var list: VBoxContainer
var title: Label
var giver: Label
var summary: Label
var steps: VBoxContainer
var reward: Label
var outcome: Label
var track_button: Button
var empty: Label
var rumor_line: Label
var selected := ""
var _quest_buttons := {}
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _map_data: Node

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
	close_button = UiTheme.button(head, "Close", toggle, Vector2(80, 28))
	close_button.focus_mode = Control.FOCUS_ALL
	tabs = TabContainer.new()
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.focus_mode = Control.FOCUS_ALL
	if "tab_focus_mode" in tabs:
		tabs.set("tab_focus_mode", Control.FOCUS_ALL)
	_style_tabs()
	col.add_child(tabs)
	var quests := HBoxContainer.new()
	quests.name = "Quests"
	quests.add_theme_constant_override("separation", 16)
	quests.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.add_child(quests)
	bestiary = Bestiary.new()
	bestiary.name = "Bestiary"
	tabs.add_child(bestiary)
	if bestiary.lore != null and bestiary.lore.get_parent() != null:
		rumor_line = _wrap(bestiary.lore.get_parent(), 13, UiTheme.WARM)
		rumor_line.visible = false
		bestiary.lore.get_parent().move_child(rumor_line, bestiary.lore.get_index() + 1)
	tabs.tab_changed.connect(_on_tab_changed)
	_setup_tab_bar()
	if bestiary.list != null:
		bestiary.list.child_entered_tree.connect(_on_bestiary_list_changed)
	_bind_map()
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(250, 0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	quests.add_child(scroll)
	list = VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 4)
	scroll.add_child(list)
	var rule := ColorRect.new()
	rule.color = Color(UiTheme.BORDER, 0.5)
	rule.custom_minimum_size = Vector2(1, 0)
	quests.add_child(rule)
	var detail := VBoxContainer.new()
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.add_theme_constant_override("separation", 8)
	quests.add_child(detail)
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
	track_button.focus_mode = Control.FOCUS_ALL
	track_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	empty = _wrap(detail, 14, UiTheme.DIM)
	empty.text = "No jobs yet. Notes, the resonance bowl and the people out here hand them out."
	visible = false
	QuestLog.listen(self, _on_quest)

func _style_tabs() -> void:
	tabs.add_theme_stylebox_override("panel", UiTheme.box(Color(0, 0, 0, 0), Color(UiTheme.BORDER, 0.45), 1, 10.0, 3))
	tabs.add_theme_stylebox_override("tab_selected", UiTheme.box(Color(0.10, 0.135, 0.12, 0.95), UiTheme.WARM, 1, 8.0, 3))
	tabs.add_theme_stylebox_override("tab_unselected", UiTheme.box(Color(0.065, 0.080, 0.074, 0.75), Color(0.42, 0.50, 0.42, 0.5), 1, 8.0, 3))
	tabs.add_theme_stylebox_override("tab_hovered", UiTheme.box(Color(0.15, 0.19, 0.16, 0.95), UiTheme.WARM, 1, 8.0, 3))
	tabs.add_theme_stylebox_override("tab_focus", UiTheme.box(Color(0, 0, 0, 0), UiTheme.WARM, 2, 8.0, 3))
	tabs.add_theme_color_override("font_selected_color", UiTheme.WARM)
	tabs.add_theme_color_override("font_unselected_color", UiTheme.DIM)
	tabs.add_theme_color_override("font_hovered_color", Color(1.0, 0.96, 0.86))
	tabs.add_theme_font_size_override("font_size", 15)

func _tab_bar() -> TabBar:
	if tabs.has_method("get_tab_bar"):
		var bar: Variant = tabs.call("get_tab_bar")
		if bar is TabBar:
			return bar
	for c in tabs.get_children():
		if c is TabBar:
			return c
	return null

func _setup_tab_bar() -> void:
	var bar := _tab_bar()
	if bar == null:
		return
	if "tab_focus_mode" in bar:
		bar.set("tab_focus_mode", Control.FOCUS_ALL)
	bar.focus_mode = Control.FOCUS_ALL
	bar.mouse_filter = Control.MOUSE_FILTER_STOP

func _on_tab_changed(index: int) -> void:
	if index == 1 and bestiary:
		bestiary.refresh()
		_update_rumor_line()
	if visible:
		focus_current()

## The bestiary list is rebuilt whenever its selection changes (a click, a refresh), so the
## rumour line follows the chosen entry through that signal, and hears new rumours through
## MapData.rumor_heard.
func _on_bestiary_list_changed(_node: Node) -> void:
	_update_rumor_line()

func _on_rumor_heard(_beast_id: String, _line: String) -> void:
	_update_rumor_line()

func _bind_map() -> Node:
	if is_instance_valid(_map_data) and _map_data.is_inside_tree():
		return _map_data
	var md: Node = null
	if get_parent() != null:
		md = get_parent().get_node_or_null("MapData")
	if md == null and is_inside_tree():
		md = get_tree().get_first_node_in_group("map_data")
	if md == null:
		return null
	_map_data = md
	if md.has_signal("rumor_heard") and not md.is_connected("rumor_heard", _on_rumor_heard):
		md.connect("rumor_heard", _on_rumor_heard)
	return _map_data

func _update_rumor_line() -> void:
	if rumor_line == null or bestiary == null:
		return
	var text := ""
	if bestiary.selected != "":
		var md := _bind_map()
		if md != null and md.has_method("rumor_line"):
			text = str(md.call("rumor_line", bestiary.selected))
	rumor_line.visible = text != ""
	if rumor_line.text != text:
		rumor_line.text = text

func _on_quest(_kind: String, _id: String) -> void:
	if visible:
		refresh()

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
	elif visible and event.is_action_pressed("ui_cancel"):
		toggle()
		get_viewport().set_input_as_handled()
	elif visible and event.is_action_pressed("ui_page_up"):
		switch_tab(-1)
		get_viewport().set_input_as_handled()
	elif visible and event.is_action_pressed("ui_page_down"):
		switch_tab(1)
		get_viewport().set_input_as_handled()
	elif visible and (event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right")) and _tab_bar_focused():
		switch_tab(-1 if event.is_action_pressed("ui_left") else 1)
		get_viewport().set_input_as_handled()

func _tab_bar_focused() -> bool:
	var bar := _tab_bar()
	return bar != null and get_viewport().gui_get_focus_owner() == bar

## Moves the tab strip (wrapping); tab_changed refreshes the page and takes focus.
func switch_tab(step: int) -> void:
	var n := tabs.get_tab_count()
	if n <= 0:
		return
	tabs.current_tab = (tabs.current_tab + step + n) % n

## Keyboard / gamepad focus inside the open journal: the chosen quest or beast.
func focus_current() -> void:
	if not visible:
		return
	if tabs.current_tab == 0:
		var b: Variant = _quest_buttons.get(selected) if _quest_buttons.has(selected) else null
		if b is Button and is_instance_valid(b):
			(b as Button).grab_focus()
		elif close_button:
			close_button.grab_focus()
	else:
		if not bestiary.focus_selected() and close_button:
			close_button.grab_focus()

func toggle() -> void:
	if not visible and Game.vitals().dead:
		return
	visible = not visible
	if visible:
		_mouse_before = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		refresh()
		focus_current()
		Game.sfx("ui_open")
	else:
		Input.mouse_mode = _mouse_before
		Game.sfx("ui_close")

func refresh() -> void:
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	_quest_buttons.clear()
	var active := QuestLog.by_state("active")
	var done := QuestLog.by_state("done")
	var failed := QuestLog.by_state("failed")
	if selected == "" or QuestLog.status(selected).state == "":
		selected = QuestLog.current() if QuestLog.current() != "" else (done[0] if not done.is_empty() else "")
	_section("ACTIVE", active)
	_section("DONE", done)
	_section("FAILED", failed)
	show_quest(selected)
	if bestiary:
		bestiary.refresh()
		_update_rumor_line()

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
		b.focus_mode = Control.FOCUS_ALL
		b.toggle_mode = true
		b.button_pressed = id == selected
		b.add_theme_font_size_override("font_size", 14)
		if name != "ACTIVE":
			b.add_theme_color_override("font_color", UiTheme.DIM)
		b.pressed.connect(func():
			Game.sfx("ui_click")
			selected = id
			refresh()
			focus_current())
		list.add_child(b)
		_quest_buttons[id] = b

func show_quest(id: String) -> void:
	for c in steps.get_children():
		steps.remove_child(c)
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
	giver.text = QuestLog.giver_line(id)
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
