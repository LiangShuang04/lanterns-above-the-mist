class_name PauseMenu
extends UiScreen
## Pause (P, or Esc when the mouse is already free): stops the tree and shows Resume,
## Settings and Quit, with a line from data/ui_text.json pause_quotes. Settings: a volume per
## bus, mouse sensitivity and FOV, read from and written to Game.state().settings when the
## backend exists (else kept here), applied at once to the audio buses and the camera.

const BUSES := {"master": "Master", "sfx": "SFX", "music": "Music", "ambience": "Ambience", "ui": "UI"}
const SENSITIVITY := 0.0025  # the camera's radians per pixel at sensitivity 1.0

var quote: Label
var main_col: VBoxContainer
var settings_col: VBoxContainer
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
	UiTheme.button(main_col, "Resume", resume, Vector2(0, 36))
	UiTheme.button(main_col, "Settings", show_settings.bind(true), Vector2(0, 36))
	UiTheme.button(main_col, "Quit", func(): get_tree().quit(), Vector2(0, 36))
	settings_col = VBoxContainer.new()
	settings_col.add_theme_constant_override("separation", 6)
	col.add_child(settings_col)
	for k in BUSES:
		_slider(k, "%s volume" % BUSES[k], 0.0, 1.0, 0.01)
	_slider("mouse_sensitivity", "Mouse sensitivity", 0.2, 3.0, 0.05)
	_slider("fov", "Field of view", 40.0, 90.0, 1.0)
	UiTheme.button(settings_col, "Back", show_settings.bind(false), Vector2(0, 34))
	settings_col.visible = false
	visible = false
	var st := Game.state()
	if st and "settings" in st:
		apply_all()
		if st.has_signal("settings_changed"):
			st.connect("settings_changed", apply_all)

func _slider(key: String, text: String, lo: float, hi: float, step: float) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	settings_col.add_child(row)
	var l := UiTheme.label(row, 14)
	l.text = text
	l.custom_minimum_size.x = 150
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.custom_minimum_size = Vector2(150, 20)
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.focus_mode = Control.FOCUS_NONE
	s.value_changed.connect(set_setting.bind(key))
	row.add_child(s)
	var v := UiTheme.label(row, 13, UiTheme.DIM)
	v.custom_minimum_size.x = 38
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	sliders[key] = [s, v]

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
	_apply(key, value)
	_show_value(key, value)

func _show_value(key: String, value: float) -> void:
	var v: Label = sliders[key][1]
	v.text = str(roundi(value)) if key == "fov" else ("%.2f" % value if key == "mouse_sensitivity" else "%d%%" % roundi(value * 100.0))

## Puts every setting into effect: bus volumes, camera FOV, mouse sensitivity.
func apply_all() -> void:
	var s := settings()
	for k in s:
		if s[k] is float or s[k] is int:
			_apply(k, float(s[k]))

func _apply(key: String, value: float) -> void:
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

func show_settings(on: bool) -> void:
	main_col.visible = not on
	settings_col.visible = on
	if on:
		var s := settings()
		var cam := get_viewport().get_camera_3d()
		if cam and not s.has("fov"):
			s["fov"] = cam.fov
		for k in sliders:
			var v := float(s.get(k, local_settings[k]))
			(sliders[k][0] as HSlider).set_value_no_signal(v)
			_show_value(k, v)

func _input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var esc: bool = event.keycode == KEY_ESCAPE
	if not (esc or event.is_action_pressed("pause")):
		return
	if visible:
		if esc and settings_col.visible:
			show_settings(false)
		else:
			resume()
		get_viewport().set_input_as_handled()
	elif not UiScreen.any_open(get_tree(), self) and not Game.vitals().dead:
		# Esc with the mouse captured only frees it (the camera does that); Esc again pauses
		if esc and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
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

func resume() -> void:
	if not visible:
		return
	visible = false
	get_tree().paused = false
	Input.mouse_mode = _mouse_before
	Game.sfx("ui_close")
