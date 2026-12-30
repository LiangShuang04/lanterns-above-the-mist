class_name PauseMenu
extends UiScreen
## Pause (P, or Esc when the mouse is already free): stops the tree and shows Resume,
## Settings, Quit to Title (when the title scene exists; saves first) and Quit to Desktop,
## with a line from data/ui_text.json pause_quotes and keyboard / gamepad focus navigation.
## Settings opens the shared SettingsPanel (graphics, audio, controls, gameplay) in place.
## Audio buses, mouse sensitivity and FOV still go through Game.state().settings.

const BUSES := {"master": "Master", "sfx": "SFX", "music": "Music", "ambience": "Ambience", "ui": "UI"}
const SENSITIVITY := 0.0025  # the camera's radians per pixel at sensitivity 1.0
const TITLE_SCENE := "res://scenes/menus/title.tscn"

var quote: Label
var main_col: VBoxContainer
var settings_col: Control
var settings_panel: SettingsPanel
var resume_button: Button
var save_button: Button
var load_button: Button
var save_slots: SaveSlots
var sliders := {}
var local_settings := {"master": 1.0, "sfx": 1.0, "music": 1.0, "ambience": 1.0, "ui": 1.0, "mouse_sensitivity": 1.0, "fov": 50.0}
var _mouse_before := Input.MOUSE_MODE_VISIBLE

func _ready() -> void:
	layer = 8
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("ui_screen")
	_build_base(Color(0.02, 0.02, 0.015, 0.55))
	var col := _center_panel(380)
	var title := UiTheme.label(col, 26, UiTheme.WARM)
	title.text = "Paused"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	quote = UiTheme.label(col, 14, UiTheme.DIM)
	quote.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	quote.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	quote.custom_minimum_size = Vector2(340, 40)
	main_col = VBoxContainer.new()
	main_col.add_theme_constant_override("separation", 8)
	col.add_child(main_col)
	resume_button = _menu_button(main_col, "Resume", resume, Vector2(0, 36))
	_menu_button(main_col, "Settings", show_settings.bind(true), Vector2(0, 36))
	save_button = _menu_button(main_col, "Save Game", open_save, Vector2(0, 36))
	load_button = _menu_button(main_col, "Load Game", open_load, Vector2(0, 36))
	if ResourceLoader.exists(TITLE_SCENE):
		_menu_button(main_col, "Quit to Title", quit_to_title, Vector2(0, 36))
	_menu_button(main_col, "Quit to Desktop", func(): get_tree().quit(), Vector2(0, 36))
	settings_panel = SettingsPanel.new()
	settings_panel.name = "SettingsPanel"
	settings_panel.visible = false
	root.add_child(settings_panel)
	settings_col = settings_panel
	settings_panel.closed.connect(_on_settings_closed)
	for k in ["master", "sfx", "music", "ambience", "ui", "mouse_sensitivity", "fov"]:
		if settings_panel.sliders.has(k):
			sliders[k] = settings_panel.sliders[k]
	save_slots = SaveSlots.new()
	save_slots.name = "SaveSlots"
	save_slots.visible = false
	root.add_child(save_slots)
	save_slots.slot_chosen.connect(_on_slot_chosen)
	save_slots.closed.connect(_on_slots_closed)
	visible = false
	var st := Game.state()
	if st and "settings" in st:
		apply_all()
		if st.has_signal("settings_changed"):
			st.connect("settings_changed", apply_all)

func _menu_button(parent: Node, label: String, action: Callable, min_size := Vector2(0, 36)) -> Button:
	var b := UiTheme.button(parent, label, action, min_size)
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_font_size_override("font_size", 16)
	var focus := UiTheme.box(Color(0, 0, 0, 0), UiTheme.WARM, 2, 6.0)
	focus.draw_center = false
	b.add_theme_stylebox_override("focus", focus)
	b.mouse_entered.connect(func():
		if not b.disabled and b.focus_mode != Control.FOCUS_NONE:
			b.grab_focus()
	)
	return b

func settings() -> Dictionary:
	if settings_panel != null:
		return settings_panel.settings()
	var st := Game.state()
	if st and "settings" in st and st.get("settings") is Dictionary:
		return st.get("settings")
	return local_settings

func set_setting(value: float, key: String) -> void:
	if settings_panel != null:
		settings_panel.set_setting(value, key)
	else:
		var st := Game.state()
		if st and st.has_method("set_setting"):
			st.call("set_setting", key, value)
		else:
			settings()[key] = value
			if st and st.has_signal("settings_changed"):
				st.emit_signal("settings_changed")
		_apply(key, value)

func _apply(key: String, value: float) -> void:
	if settings_panel != null:
		settings_panel._apply_value(key, value)

func apply_all() -> void:
	if settings_panel != null:
		settings_panel.apply_all()

func show_settings(on: bool) -> void:
	if settings_panel == null:
		return
	main_col.visible = not on
	if on:
		settings_panel.open()
	else:
		if settings_panel.is_capturing():
			settings_panel.capture_action = ""
		settings_panel.visible = false
		if visible:
			_focus_default.call_deferred()

func _on_settings_closed() -> void:
	if settings_panel != null:
		settings_panel.visible = false
	main_col.visible = true
	if visible:
		_focus_default.call_deferred()

func open_save() -> void:
	if save_slots == null:
		return
	main_col.visible = false
	save_slots.open("save")

func open_load() -> void:
	if save_slots == null:
		return
	main_col.visible = false
	save_slots.open("load")

func _on_slots_closed() -> void:
	if save_slots != null:
		save_slots.visible = false
	main_col.visible = true
	if visible:
		_focus_default.call_deferred()

func _on_slot_chosen(slot: String, mode: String) -> void:
	var st := Game.state()
	if mode == "save":
		if st != null and st.has_method("save_game") and bool(st.call("save_game", slot)):
			save_slots.close()
		elif save_slots != null:
			save_slots.show_error("Could not save here.")
		return
	if st == null or not st.has_method("load_game"):
		return
	visible = false
	get_tree().paused = false
	if bool(st.call("load_game", slot)):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	else:
		get_tree().paused = true
		visible = true
		if save_slots != null:
			save_slots.show_error("That save could not be read.")

func _focus_default() -> void:
	if resume_button != null and is_instance_valid(resume_button) and resume_button.visible and main_col.visible:
		resume_button.grab_focus()

func quit_to_title() -> void:
	if not ResourceLoader.exists(TITLE_SCENE):
		return
	var st := Game.state()
	if st and st.has_method("save_game"):
		st.call("save_game", "auto")
	visible = false
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_tree().change_scene_to_file(TITLE_SCENE)

func _input(event: InputEvent) -> void:
	var key_ev: bool = event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo
	var pad_ev: bool = event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed
	if not (key_ev or pad_ev):
		return
	if settings_panel != null and settings_panel.visible and settings_panel.is_capturing():
		return
	if save_slots != null and save_slots.visible:
		return
	var esc: bool = key_ev and (event as InputEventKey).keycode == KEY_ESCAPE
	var cancel_pad: bool = pad_ev and event.is_action_pressed("ui_cancel")
	var cancel: bool = esc or cancel_pad
	var pause_act: bool = event.is_action_pressed("pause")
	if not (cancel or pause_act):
		return
	if visible:
		if cancel and settings_panel != null and settings_panel.visible:
			show_settings(false)
		else:
			resume()
		get_viewport().set_input_as_handled()
	elif not UiScreen.any_open(get_tree(), self) and not Game.vitals().dead:
		# Esc with the mouse captured only frees it (the camera does that); Esc again pauses.
		# Pad B is dodge/cancel, only Start pauses from gameplay.
		if esc and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			return
		if not (pause_act or esc):
			return
		pause()
		get_viewport().set_input_as_handled()

func pause() -> void:
	if visible:
		return
	_mouse_before = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	quote.text = UiTheme.pick("pause_quotes")
	show_settings(false)
	visible = true
	get_tree().paused = true
	Game.sfx("ui_open")
	_focus_default.call_deferred()

func resume() -> void:
	if not visible:
		return
	if settings_panel != null and settings_panel.is_capturing():
		settings_panel.capture_action = ""
	visible = false
	get_tree().paused = false
	Input.mouse_mode = _mouse_before
	Game.sfx("ui_close")
