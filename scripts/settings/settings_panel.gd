class_name SettingsPanel
extends Control
## The full settings screen shared by the title screen and the pause menu. Self-contained:
## usable with no world. Tabs: Graphics, Audio, Controls, Gameplay/Accessibility.
## Graphics options live in the Options autoload (GraphicsPresets); audio bus volumes,
## mouse sensitivity and FOV stay in Game.state().settings via set_setting (with a local
## fallback when the backend is absent). Controls rebinds every non "ui_" InputMap action.
## Signal closed is emitted by Back / close(); the owner hides or frees the panel.

signal closed
signal option_changed(key: String, value: Variant)

const TABS := [["graphics", "Graphics"], ["audio", "Audio"], ["controls", "Controls"], ["gameplay", "Gameplay"]]
const BUSES := {"master": "Master", "sfx": "SFX", "music": "Music", "ambience": "Ambience", "ui": "UI"}
const SENSITIVITY := 0.0025
const BOOL_ITEMS := [["Off", false], ["On", true]]
const GRAPHICS_CHOICES := {
	"preset": [["Auto", "auto"], ["Low", "low"], ["Medium", "medium"], ["High", "high"], ["Ultra", "ultra"]],
	"fsr": [["Off", "off"], ["FSR 1", "fsr1"], ["FSR 2", "fsr2"]],
	"shadows": [["Low", "low"], ["Medium", "medium"], ["High", "high"], ["Ultra", "ultra"]],
	"sky_detail": [["Low", "low"], ["Medium", "medium"], ["High", "high"], ["Ultra", "ultra"]],
	"fps_cap": [["Unlimited", 0], ["30", 30], ["60", 60], ["90", 90], ["120", 120], ["144", 144], ["165", 165], ["240", 240]],
}
const SLIDER_FORMATS := {
	"render_scale": "percent", "view_distance": "float2", "text_size": "int",
	"master": "percent", "sfx": "percent", "music": "percent", "ambience": "percent", "ui": "percent",
	"mouse_sensitivity": "float2", "fov": "float1", "pad_sensitivity": "float2",
}

var tabs := {}
var pages := {}
var current_tab := "graphics"
var sliders := {}
var choices := {}
var actions: Array[String] = []
var action_buttons := {}
var action_pad_buttons := {}
var actions_box: VBoxContainer
var warning_label: Label
var status_label: Label
var capture_action := ""
var capture_category := "kb"
var local_settings := {"master": 1.0, "sfx": 1.0, "music": 1.0, "ambience": 1.0, "ui": 1.0, "mouse_sensitivity": 1.0, "fov": 50.0}
var _fallback_options: GameOptions
var _syncing := false
var _built := false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	theme = UiTheme.theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()
	var o := _opt()
	if not o.options_changed.is_connected(_on_options_changed):
		o.options_changed.connect(_on_options_changed)
	if not o.bindings_changed.is_connected(_on_bindings_changed):
		o.bindings_changed.connect(_on_bindings_changed)
	_refresh_all()
	show_tab(current_tab, false)

func _opt() -> GameOptions:
	if _fallback_options == null:
		var inst := GameOptions.instance()
		if inst == null:
			_fallback_options = GameOptions.new()
			_fallback_options.options = GameOptions.default_options()
			_fallback_options.last_applied = _fallback_options.options.duplicate()
			return _fallback_options
		return inst
	return _fallback_options

# --- build ----------------------------------------------------------------------------

func _build() -> void:
	if _built:
		return
	_built = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.02, 0.025, 0.02, 0.72)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	panel.custom_minimum_size = Vector2(900, 610)
	add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	panel.add_child(col)
	var head := HBoxContainer.new()
	col.add_child(head)
	var title := UiTheme.label(head, 26, UiTheme.WARM)
	title.text = "Settings"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 8)
	col.add_child(tab_row)
	for def in TABS:
		var b := _focusable_button(tab_row, def[1], show_tab.bind(def[0]), Vector2(140, 34))
		b.name = "Tab_" + def[0]
		b.toggle_mode = true
		tabs[def[0]] = b
	var rule := ColorRect.new()
	rule.color = UiTheme.BORDER
	rule.custom_minimum_size = Vector2(0, 1)
	col.add_child(rule)
	var content := Control.new()
	content.name = "Content"
	content.custom_minimum_size = Vector2(0, 450)
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(content)
	_build_graphics(content)
	_build_audio(content)
	_build_controls(content)
	_build_gameplay(content)
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 12)
	col.add_child(foot)
	status_label = UiTheme.label(foot, 12, UiTheme.DIM)
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var back := _focusable_button(foot, "Back", close, Vector2(120, 36))
	back.name = "Back"

func _make_page(content: Control, name: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = "Page_" + name
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	content.add_child(scroll)
	var v := VBoxContainer.new()
	v.name = "Rows"
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 8)
	scroll.add_child(v)
	pages[name] = scroll
	return v

func _focusable_button(parent: Node, text: String, action: Callable, min_size := Vector2(120, 34)) -> Button:
	var b := UiTheme.button(parent, text, action, min_size)
	b.focus_mode = Control.FOCUS_ALL
	var focus := UiTheme.box(Color(0, 0, 0, 0), UiTheme.WARM, 2, 6.0)
	focus.draw_center = false
	b.add_theme_stylebox_override("focus", focus)
	b.mouse_entered.connect(func():
		if not b.disabled and b.focus_mode != Control.FOCUS_NONE:
			b.grab_focus()
	)
	return b

func _row(page: VBoxContainer, text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	page.add_child(row)
	var l := UiTheme.label(row, 15)
	l.text = text
	l.custom_minimum_size = Vector2(250, 28)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return row

func _add_slider(page: VBoxContainer, key: String, text: String, lo: float, hi: float, step: float) -> void:
	var row := _row(page, text)
	var s := HSlider.new()
	s.name = "Slider_" + key
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.custom_minimum_size = Vector2(260, 22)
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.focus_mode = Control.FOCUS_ALL
	s.value_changed.connect(_on_slider_changed.bind(key))
	row.add_child(s)
	var v := UiTheme.label(row, 13, UiTheme.DIM)
	v.custom_minimum_size = Vector2(54, 0)
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	sliders[key] = [s, v]

func _add_choice(page: VBoxContainer, key: String, text: String, items: Array) -> void:
	var row := _row(page, text)
	var ob := OptionButton.new()
	ob.name = "Choice_" + key
	ob.custom_minimum_size = Vector2(220, 32)
	ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ob.focus_mode = Control.FOCUS_ALL
	for it in items:
		ob.add_item(str(it[0]))
		ob.set_item_metadata(ob.item_count - 1, it[1])
	ob.item_selected.connect(_on_choice_selected.bind(key, ob))
	row.add_child(ob)
	choices[key] = ob

func _build_graphics(content: Control) -> void:
	var v := _make_page(content, "graphics")
	_add_choice(v, "preset", "Quality preset", GRAPHICS_CHOICES["preset"])
	_add_slider(v, "render_scale", "Render scale", 0.5, 1.0, 0.05)
	_add_choice(v, "fsr", "Upscaling", GRAPHICS_CHOICES["fsr"])
	_add_choice(v, "fps_cap", "FPS cap", GRAPHICS_CHOICES["fps_cap"])
	_add_choice(v, "vsync", "VSync", BOOL_ITEMS)
	_add_choice(v, "fullscreen", "Fullscreen", BOOL_ITEMS)
	_add_choice(v, "shadows", "Shadow detail", GRAPHICS_CHOICES["shadows"])
	_add_choice(v, "sky_detail", "Sky detail", GRAPHICS_CHOICES["sky_detail"])
	_add_slider(v, "view_distance", "View distance", 0.5, 1.5, 0.05)
	_add_slider(v, "fov", "Field of view", 40.0, 90.0, 1.0)
	_add_choice(v, "ssao", "Ambient occlusion (SSAO)", BOOL_ITEMS)
	_add_choice(v, "ssil", "Indirect lighting (SSIL)", BOOL_ITEMS)
	_add_choice(v, "sdfgi", "Global illumination (SDFGI)", BOOL_ITEMS)
	_add_choice(v, "volumetric_fog", "Volumetric fog", BOOL_ITEMS)
	_add_choice(v, "taa", "Temporal anti-aliasing (TAA)", BOOL_ITEMS)

func _build_audio(content: Control) -> void:
	var v := _make_page(content, "audio")
	for k in BUSES:
		_add_slider(v, k, "%s volume" % BUSES[k], 0.0, 1.0, 0.01)

func _build_controls(content: Control) -> void:
	var v := _make_page(content, "controls")
	_add_slider(v, "mouse_sensitivity", "Mouse sensitivity", 0.2, 3.0, 0.05)
	_add_slider(v, "pad_sensitivity", "Gamepad look sensitivity", 0.2, 3.0, 0.05)
	_add_choice(v, "invert_y", "Invert Y axis", BOOL_ITEMS)
	var rule := ColorRect.new()
	rule.color = Color(UiTheme.BORDER, 0.45)
	rule.custom_minimum_size = Vector2(0, 1)
	v.add_child(rule)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	v.add_child(head)
	var hl := UiTheme.label(head, 12, UiTheme.DIM)
	hl.text = "Action"
	hl.custom_minimum_size = Vector2(190, 20)
	var hk := UiTheme.label(head, 12, UiTheme.DIM)
	hk.text = "Keyboard / Mouse"
	hk.custom_minimum_size = Vector2(190, 20)
	hk.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var hp := UiTheme.label(head, 12, UiTheme.DIM)
	hp.text = "Gamepad"
	hp.custom_minimum_size = Vector2(190, 20)
	hp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	warning_label = UiTheme.label(v, 13, UiTheme.WARM)
	warning_label.name = "Warning"
	warning_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	warning_label.custom_minimum_size = Vector2(0, 22)
	actions_box = VBoxContainer.new()
	actions_box.name = "Actions"
	actions_box.add_theme_constant_override("separation", 4)
	actions_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(actions_box)
	_focusable_button(v, "Reset controls to defaults", reset_controls, Vector2(260, 34))

func _build_gameplay(content: Control) -> void:
	var v := _make_page(content, "gameplay")
	_add_slider(v, "text_size", "Subtitle and bark text size", 12, 28, 1)
	_add_choice(v, "colorblind_markers", "Colour-blind safe markers", BOOL_ITEMS)
	_add_choice(v, "damage_numbers", "Damage numbers", BOOL_ITEMS)

# --- refresh --------------------------------------------------------------------------

func _refresh_all() -> void:
	_syncing = true
	_refresh_options()
	_refresh_game_settings()
	_syncing = false
	_refresh_bindings()

func _refresh_options() -> void:
	var o := _opt()
	var was := _syncing
	_syncing = true
	for key in choices:
		var ob: OptionButton = choices[key]
		var val: Variant = o.option(key)
		for i in ob.item_count:
			if _same(ob.get_item_metadata(i), val):
				ob.select(i)
				break
	for key in sliders:
		if key in GraphicsPresets.GRAPHICS_KEYS or key in GameOptions.EXTRA_KEYS:
			var v := float(o.option(key, 0))
			(sliders[key][0] as HSlider).set_value_no_signal(v)
			_show_value(key, v)
	if status_label != null:
		var eff := GraphicsPresets.resolve_preset(str(o.option("preset", "auto")))
		var preset := str(o.option("preset", "auto"))
		status_label.text = "Quality: %s%s" % [preset.capitalize(), (" (%s)" % eff.capitalize()) if preset == "auto" else ""]
	_syncing = was

func _refresh_game_settings() -> void:
	var s := settings()
	var was := _syncing
	_syncing = true
	for k in BUSES:
		if sliders.has(k):
			var v := float(s.get(k, local_settings[k]))
			(sliders[k][0] as HSlider).set_value_no_signal(v)
			_show_value(k, v)
	for k in ["mouse_sensitivity", "fov"]:
		if sliders.has(k):
			var v := float(s.get(k, local_settings[k]))
			(sliders[k][0] as HSlider).set_value_no_signal(v)
			_show_value(k, v)
	_syncing = was

func _refresh_bindings() -> void:
	if actions_box == null:
		return
	var o := _opt()
	o.apply_pending_bindings()
	actions = o.gameplay_actions()
	for c in actions_box.get_children():
		actions_box.remove_child(c)
		c.queue_free()
	action_buttons.clear()
	action_pad_buttons.clear()
	for a in actions:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		actions_box.add_child(row)
		var l := UiTheme.label(row, 14)
		l.text = o.action_label(a)
		l.custom_minimum_size = Vector2(190, 26)
		l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var kb := _focusable_button(row, _binding_cell(o, a, "kb"), begin_rebind.bind(a, "kb"), Vector2(190, 30))
		kb.name = "Bind_" + a
		kb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if a == capture_action and capture_category == "kb":
			kb.text = "Press a key..."
		action_buttons[a] = kb
		var pad := _focusable_button(row, _binding_cell(o, a, "pad"), begin_rebind.bind(a, "pad"), Vector2(190, 30))
		pad.name = "BindPad_" + a
		pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if a == capture_action and capture_category == "pad":
			pad.text = "Press a pad button..."
		action_pad_buttons[a] = pad

func _binding_cell(o: GameOptions, action: String, category: String) -> String:
	return o.binding_text_for(action, category)

func _show_value(key: String, value: float) -> void:
	if not sliders.has(key):
		return
	var v: Label = sliders[key][1]
	match str(SLIDER_FORMATS.get(key, "float2")):
		"percent":
			v.text = "%d%%" % roundi(value * 100.0)
		"int":
			v.text = "%d" % roundi(value)
		"float1":
			v.text = "%.0f" % value
		_:
			v.text = "%.2f" % value

func _same(a: Variant, b: Variant) -> bool:
	if a is bool or b is bool:
		return (a is bool) and (b is bool) and a == b
	if a is String or b is String:
		return (a is String) and (b is String) and a == b
	if (a is int or a is float) and (b is int or b is float):
		return is_equal_approx(float(a), float(b))
	return a == b

func _on_options_changed() -> void:
	if _syncing:
		return
	_refresh_options()

func _on_bindings_changed() -> void:
	if _syncing:
		return
	_refresh_bindings()

# --- changing values ------------------------------------------------------------------

func _on_slider_changed(value: float, key: String) -> void:
	if _syncing:
		return
	_show_value(key, value)
	if key in GraphicsPresets.GRAPHICS_KEYS or key in GameOptions.EXTRA_KEYS:
		var val: Variant = int(round(value)) if key == "text_size" else value
		_opt().set_option(key, val)
		option_changed.emit(key, val)
	else:
		set_setting(value, key)
		option_changed.emit(key, value)

func _on_choice_selected(idx: int, key: String, ob: OptionButton) -> void:
	if _syncing:
		return
	var val: Variant = ob.get_item_metadata(idx)
	_opt().set_option(key, val)
	option_changed.emit(key, val)

## Audio bus volumes, mouse sensitivity and FOV go through the backend's
## GameState.settings / set_setting, with a local fallback when there is no backend.
func settings() -> Dictionary:
	var st := Game.state()
	if st and "settings" in st and st.get("settings") is Dictionary:
		return st.get("settings")
	return local_settings

func set_setting(value: float, key: String) -> void:
	var st := Game.state()
	if st and st.has_method("set_setting"):
		st.call("set_setting", key, value)
	else:
		settings()[key] = value
		if st and st.has_signal("settings_changed"):
			st.emit_signal("settings_changed")
	_apply_value(key, value)
	if sliders.has(key):
		(sliders[key][0] as HSlider).set_value_no_signal(value)
		_show_value(key, value)

func _apply_value(key: String, value: float) -> void:
	if BUSES.has(key):
		var bus := AudioServer.get_bus_index(BUSES[key])
		if bus >= 0:
			AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(value, 0.0001)))
			AudioServer.set_bus_mute(bus, value <= 0.001)
	elif key == "fov":
		var cam := get_viewport().get_camera_3d()
		if cam:
			cam.fov = value
	elif key == "mouse_sensitivity":
		var cam := get_viewport().get_camera_3d()
		var rig := cam.get_parent().get_parent() if cam and cam.get_parent() else null
		if rig and "sensitivity" in rig:
			rig.set("sensitivity", SENSITIVITY * value)

func apply_all() -> void:
	var s := settings()
	for k in s:
		if (s[k] is float or s[k] is int) and not (s[k] is bool):
			_apply_value(k, float(s[k]))

# --- bindings UI ----------------------------------------------------------------------

func begin_rebind(action: String, category := "kb") -> void:
	capture_action = action
	capture_category = "pad" if category == "pad" else "kb"
	var o := _opt()
	if warning_label != null:
		if capture_category == "pad":
			warning_label.text = "Press a gamepad button for %s (Esc cancels)." % o.action_label(action)
		else:
			warning_label.text = "Press a key or mouse button for %s (Esc cancels)." % o.action_label(action)
	if capture_category == "pad":
		if action_pad_buttons.has(action):
			(action_pad_buttons[action] as Button).text = "Press a pad button..."
	else:
		if action_buttons.has(action):
			(action_buttons[action] as Button).text = "Press a key..."

func is_capturing() -> bool:
	return capture_action != ""

func cancel_rebind() -> void:
	if capture_action == "":
		return
	capture_action = ""
	if warning_label != null:
		warning_label.text = "Binding cancelled."
	_refresh_bindings()

func _finish_rebind(event: InputEvent) -> void:
	var action := capture_action
	var category := capture_category
	capture_action = ""
	var o := _opt()
	var conflicts: Array[String] = o.rebind(action, event, true, category)
	var key_name := GameOptions.event_text(event)
	var label := o.action_label(action)
	if warning_label != null:
		if conflicts.is_empty():
			warning_label.text = "%s is now bound to %s." % [label, key_name]
		else:
			var names: Array[String] = []
			for c in conflicts:
				names.append(o.action_label(c))
			warning_label.text = "Conflict: %s is also used by %s; unbound from %s." % [key_name, ", ".join(names), ", ".join(names)]
	_refresh_bindings()
	option_changed.emit("binding:" + action, key_name)

func reset_controls() -> void:
	capture_action = ""
	var o := _opt()
	o.reset_bindings()
	if warning_label != null:
		warning_label.text = "Controls reset to defaults."
	_refresh_bindings()

func _input(event: InputEvent) -> void:
	if not visible:
		return
	if capture_action != "":
		if event is InputEventKey:
			var k := event as InputEventKey
			if not k.pressed or k.echo:
				return
			get_viewport().set_input_as_handled()
			if k.keycode == KEY_ESCAPE or k.physical_keycode == KEY_ESCAPE:
				cancel_rebind()
				return
			if capture_category != "kb":
				return
			if k.keycode in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META] or k.physical_keycode in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]:
				return
			_finish_rebind(k)
		elif event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if not mb.pressed:
				return
			get_viewport().set_input_as_handled()
			if capture_category == "kb":
				_finish_rebind(mb)
		elif event is InputEventJoypadButton:
			var jb := event as InputEventJoypadButton
			if not jb.pressed:
				return
			get_viewport().set_input_as_handled()
			if capture_category == "pad":
				_finish_rebind(jb)
		return
	# Settings tabs switch with the shoulder buttons (LB / RB).
	if event is InputEventJoypadButton and event.pressed:
		var btn := event as InputEventJoypadButton
		if btn.button_index == JOY_BUTTON_LEFT_SHOULDER:
			cycle_tab(-1)
			get_viewport().set_input_as_handled()
		elif btn.button_index == JOY_BUTTON_RIGHT_SHOULDER:
			cycle_tab(1)
			get_viewport().set_input_as_handled()

func cycle_tab(step: int) -> void:
	var names: Array = []
	for def in TABS:
		names.append(def[0])
	var i := names.find(current_tab)
	if i < 0:
		i = 0
	var next: String = names[(i + step + names.size()) % names.size()]
	show_tab(next, true)

# --- open / close / tabs --------------------------------------------------------------

func open() -> void:
	visible = true
	_opt().apply_pending_bindings()
	_refresh_all()
	show_tab(current_tab, false)
	if tabs.has(current_tab) and is_instance_valid(tabs[current_tab]):
		(tabs[current_tab] as Button).grab_focus()

func close() -> void:
	if capture_action != "":
		capture_action = ""
	visible = false
	closed.emit()

func show_tab(name: String, focus := true) -> void:
	if not pages.has(name):
		name = "graphics"
	current_tab = name
	for k in pages:
		(pages[k] as Control).visible = k == name
	for k in tabs:
		(tabs[k] as Button).button_pressed = k == name
	if focus and tabs.has(name) and is_instance_valid(tabs[name]):
		(tabs[name] as Button).grab_focus()
