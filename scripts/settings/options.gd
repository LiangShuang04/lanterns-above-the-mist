class_name GameOptions
extends Node
## Autoload "Options" (scripts/settings/options.gd): the new settings that live beside the
## backend's GameState.settings (audio buses, mouse sensitivity, FOV): graphics preset and
## per-option values (GraphicsPresets), invert Y, subtitle/bark text size, colour-blind safe
## markers, damage numbers, and the gameplay InputMap bindings. Persisted in user://options.cfg
## (cfg_path is overridable for tests). Re-applies graphics whenever a WorldEnvironment or a
## graphics_options node enters the tree, so a world loaded later gets the chosen preset.
##
## Other teams read options through the static accessors (no bare autoload name needed):
##   GameOptions.invert_y() -> bool
##   GameOptions.bark_text_size() -> int        (also subtitle_text_size())
##   GameOptions.colorblind_markers() -> bool
##   GameOptions.pad_sensitivity() -> float
##   GameOptions.get_value("render_scale")       (any option key)
##   GameOptions.marker_color(default: Color) -> Color  (colour-blind safe marker colour)
##
## Gamepad (round 2): default pad bindings are added to every gameplay action at startup
## (and the camera look actions are created), right-stick camera look is polled here (with
## pad sensitivity and invert Y), mouse sensitivity/invert Y are applied to mouse motion
## before the camera sees it, and pad B / map pad events drive the menus that only knew
## keyboard keys. The journal gets keyboard/gamepad focusable buttons and focus.

signal options_changed
signal bindings_changed

const EXTRA_KEYS := ["invert_y", "text_size", "colorblind_markers", "pad_sensitivity", "damage_numbers"]
const TEXT_SIZE_MIN := 12
const TEXT_SIZE_MAX := 28
const TEXT_SIZE_DEFAULT := 14
const PAD_SENS_MIN := 0.2
const PAD_SENS_MAX := 3.0
const PAD_SENS_DEFAULT := 1.0
const PAD_LOOK_SPEED := 2.8
const PAD_DEADZONE := 0.15

## Default gamepad binding per gameplay action (input actions are created/updated in code,
## project.godot is not edited). Each entry is encoded like saved bindings.
const PAD_DEFAULTS := {
	"move_forward": [{"type": "axis", "axis": JOY_AXIS_LEFT_Y, "axis_value": -1.0}],
	"move_back": [{"type": "axis", "axis": JOY_AXIS_LEFT_Y, "axis_value": 1.0}],
	"move_left": [{"type": "axis", "axis": JOY_AXIS_LEFT_X, "axis_value": -1.0}],
	"move_right": [{"type": "axis", "axis": JOY_AXIS_LEFT_X, "axis_value": 1.0}],
	"camera_left": [{"type": "axis", "axis": JOY_AXIS_RIGHT_X, "axis_value": -1.0}],
	"camera_right": [{"type": "axis", "axis": JOY_AXIS_RIGHT_X, "axis_value": 1.0}],
	"camera_up": [{"type": "axis", "axis": JOY_AXIS_RIGHT_Y, "axis_value": -1.0}],
	"camera_down": [{"type": "axis", "axis": JOY_AXIS_RIGHT_Y, "axis_value": 1.0}],
	"interact": [{"type": "joy", "button_index": JOY_BUTTON_X}],
	"attack": [{"type": "joy", "button_index": JOY_BUTTON_RIGHT_SHOULDER}],
	"inventory": [{"type": "joy", "button_index": JOY_BUTTON_Y}],
	"sprint": [{"type": "joy", "button_index": JOY_BUTTON_LEFT_STICK}],
	"jump": [{"type": "joy", "button_index": JOY_BUTTON_A}],
	"ragdoll": [{"type": "joy", "button_index": JOY_BUTTON_LEFT_SHOULDER}],
	"dodge": [{"type": "joy", "button_index": JOY_BUTTON_B}],
	"quicksave": [{"type": "joy", "button_index": JOY_BUTTON_MISC1}],
	"quickload": [{"type": "joy", "button_index": JOY_BUTTON_MISC2}],
	"pause": [{"type": "joy", "button_index": JOY_BUTTON_START}],
	"journal": [{"type": "joy", "button_index": JOY_BUTTON_BACK}],
	"map": [{"type": "joy", "button_index": JOY_BUTTON_RIGHT_STICK}],
	"perks": [{"type": "joy", "button_index": JOY_BUTTON_DPAD_DOWN}],
}

## Built-in ui_* actions get pad navigation if the engine defaults lack it.
const UI_PAD_DEFAULTS := {
	"ui_accept": [{"type": "joy", "button_index": JOY_BUTTON_A}],
	"ui_cancel": [{"type": "joy", "button_index": JOY_BUTTON_B}],
	"ui_left": [{"type": "joy", "button_index": JOY_BUTTON_DPAD_LEFT}, {"type": "axis", "axis": JOY_AXIS_LEFT_X, "axis_value": -1.0}],
	"ui_right": [{"type": "joy", "button_index": JOY_BUTTON_DPAD_RIGHT}, {"type": "axis", "axis": JOY_AXIS_LEFT_X, "axis_value": 1.0}],
	"ui_up": [{"type": "joy", "button_index": JOY_BUTTON_DPAD_UP}, {"type": "axis", "axis": JOY_AXIS_LEFT_Y, "axis_value": -1.0}],
	"ui_down": [{"type": "joy", "button_index": JOY_BUTTON_DPAD_DOWN}, {"type": "axis", "axis": JOY_AXIS_LEFT_Y, "axis_value": 1.0}],
}

var cfg_path := "user://options.cfg"
var options: Dictionary = {}
var last_applied: Dictionary = {}
var _default_bindings: Dictionary = {}
var _pad_defaults: Dictionary = {}
var _pending_bindings: Dictionary = {}
var _reapply_queued := false
var _look_rig: Node3D
var _journal_focus_node: Node

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_ui_pad_defaults()
	_ensure_pad_defaults()
	_capture_defaults()
	options = default_options()
	load_options(true)
	get_tree().node_added.connect(_on_node_added)

static func default_options() -> Dictionary:
	var d := GraphicsPresets.preset_options("auto", {})
	d["invert_y"] = false
	d["text_size"] = TEXT_SIZE_DEFAULT
	d["colorblind_markers"] = false
	d["pad_sensitivity"] = PAD_SENS_DEFAULT
	d["damage_numbers"] = true
	return d

static func _extra_key(key: String) -> String:
	match key:
		"bark_text_size", "subtitle_text_size", "subtitle_bark_text_size":
			return "text_size"
		"gamepad_sensitivity", "pad_look_sensitivity", "gamepad_look_sensitivity":
			return "pad_sensitivity"
	return key

static func _coerce_extra(key: String, value: Variant, fallback: Variant) -> Variant:
	match key:
		"invert_y", "colorblind_markers", "damage_numbers":
			return bool(value) if value is bool else fallback
		"text_size":
			if value is int or value is float:
				return clampi(int(round(float(value))), TEXT_SIZE_MIN, TEXT_SIZE_MAX)
			return fallback
		"pad_sensitivity":
			if value is int or value is float:
				return clampf(float(value), PAD_SENS_MIN, PAD_SENS_MAX)
			return fallback
	return value

# --- static accessors for other systems ------------------------------------------------

static func instance() -> GameOptions:
	var ml := Engine.get_main_loop()
	if ml is SceneTree:
		return (ml as SceneTree).root.get_node_or_null("Options") as GameOptions
	return null

static func get_value(key: String, fallback: Variant = null) -> Variant:
	var k := _extra_key(key)
	var o := instance()
	if o != null and o.options.has(k):
		return o.options[k]
	return fallback

static func invert_y() -> bool:
	return bool(get_value("invert_y", false))

static func bark_text_size() -> int:
	return int(get_value("text_size", TEXT_SIZE_DEFAULT))

static func subtitle_text_size() -> int:
	return bark_text_size()

static func colorblind_markers() -> bool:
	return bool(get_value("colorblind_markers", false))

static func damage_numbers() -> bool:
	return bool(get_value("damage_numbers", true))

static func pad_sensitivity() -> float:
	return float(get_value("pad_sensitivity", PAD_SENS_DEFAULT))

## High-contrast orange/blue swap for marker colours when the colour-blind option is on.
static func marker_color(normal: Color) -> Color:
	if not colorblind_markers():
		return normal
	var l := normal.get_luminance()
	if normal.r > normal.g * 1.15:
		return Color(1.0, 0.62, 0.08, normal.a).lerp(Color(1.0, 0.75, 0.3, normal.a), l * 0.4)
	if normal.g > normal.r * 1.15:
		return Color(0.18, 0.55, 1.0, normal.a).lerp(Color(0.55, 0.8, 1.0, normal.a), l * 0.4)
	return normal

# --- reading / writing options --------------------------------------------------------

func option(key: String, fallback: Variant = null) -> Variant:
	var k := _extra_key(key)
	return options.get(k, fallback)

func set_option(key: String, value: Variant, save := true) -> void:
	var k := _extra_key(key)
	if k == "preset":
		set_preset(str(value), save)
		return
	if k in GraphicsPresets.GRAPHICS_KEYS:
		options[k] = GraphicsPresets.coerce_value(k, value, options.get(k, 0))
		if save:
			save_options()
		apply_graphics()
		options_changed.emit()
		return
	if k in EXTRA_KEYS:
		options[k] = _coerce_extra(k, value, options.get(k, 0))
		if save:
			save_options()
		options_changed.emit()
		return
	push_warning("Options: unknown option '%s'" % key)

func set_preset(preset: String, save := true) -> void:
	var g := GraphicsPresets.preset_options(preset, {})
	for k in GraphicsPresets.KEYS:
		options[k] = g[k]
	if save:
		save_options()
	apply_graphics()
	options_changed.emit()

func apply_graphics() -> void:
	last_applied = GraphicsPresets.apply_preset(str(options.get("preset", "auto")), options)

func reset_options(save := true) -> void:
	options = default_options()
	if save:
		save_options()
	apply_graphics()
	options_changed.emit()

func load_options(apply := true) -> void:
	options = default_options()
	_pending_bindings.clear()
	var cfg := ConfigFile.new()
	if cfg.load(cfg_path) == OK:
		if cfg.has_section("options"):
			var raw := {}
			for k in cfg.get_section_keys("options"):
				raw[k] = cfg.get_value("options", k)
			var preset := str(raw.get("preset", "auto"))
			var g := GraphicsPresets.preset_options(preset, raw)
			for k in GraphicsPresets.KEYS:
				options[k] = g[k]
			for k in EXTRA_KEYS:
				if raw.has(k):
					options[k] = _coerce_extra(k, raw[k], options[k])
		if cfg.has_section("bindings"):
			for a in cfg.get_section_keys("bindings"):
				var enc = cfg.get_value("bindings", a, [])
				if not enc is Array:
					continue
				if InputMap.has_action(str(a)):
					_apply_encoded(str(a), enc)
				else:
					_pending_bindings[str(a)] = enc
		# configs saved before round 2 have no pad bindings: add the default pad column
		for a in _pad_defaults:
			if InputMap.has_action(a) and not _action_has_pad_event(a):
				_apply_pad_defaults(a)
	if apply:
		apply_graphics()

func save_options() -> bool:
	var cfg := ConfigFile.new()
	for k in options:
		cfg.set_value("options", k, options[k])
	for a in gameplay_actions():
		cfg.set_value("bindings", a, _encode_events(InputMap.action_get_events(a)))
	for a in _pending_bindings:
		if not InputMap.has_action(a):
			cfg.set_value("bindings", a, _pending_bindings[a])
	var dir := cfg_path.get_base_dir()
	if dir != "" and dir != "user://" and dir != "res://":
		DirAccess.make_dir_recursive_absolute(dir)
	return cfg.save(cfg_path) == OK

func apply_pending_bindings() -> void:
	if _pending_bindings.is_empty():
		return
	for a in _pending_bindings.keys():
		if InputMap.has_action(a):
			_apply_encoded(a, _pending_bindings[a])
			_pending_bindings.erase(a)

# --- bindings -------------------------------------------------------------------------

func gameplay_actions() -> Array[String]:
	var out: Array[String] = []
	for a in InputMap.get_actions():
		var s := str(a)
		if s.begins_with("ui_"):
			continue
		out.append(s)
	out.sort()
	return out

func action_label(action: String) -> String:
	return action.replace("_", " ").capitalize()

static func is_pad_event(e: InputEvent) -> bool:
	return e is InputEventJoypadButton or e is InputEventJoypadMotion

static func is_kb_event(e: InputEvent) -> bool:
	return e is InputEventKey or e is InputEventMouseButton

## Input events of one action for one column: "kb" (keyboard and mouse) or "pad".
func events_for(action: String, category: String = "kb") -> Array:
	var out := []
	for e in InputMap.action_get_events(action):
		if category == "pad":
			if is_pad_event(e):
				out.append(e)
		elif is_kb_event(e):
			out.append(e)
	if category != "pad":
		out.sort_custom(func(a, b): return _kb_sort_key(a) < _kb_sort_key(b))
	return out

func _kb_sort_key(e: InputEvent) -> int:
	if e is InputEventKey:
		var k := e as InputEventKey
		var code := int(k.physical_keycode) if k.physical_keycode != 0 else int(k.keycode)
		if (code >= KEY_A and code <= KEY_Z) or (code >= KEY_0 and code <= KEY_9):
			return code
		return 1000 + code
	if e is InputEventMouseButton:
		return 100000 + int((e as InputEventMouseButton).button_index)
	return 200000

func binding_text(action: String, category: String = "kb") -> String:
	return binding_text_for(action, category)

func binding_text_for(action: String, category: String = "kb") -> String:
	var names: Array[String] = []
	for e in events_for(action, category):
		names.append(event_text(e))
	return "Unbound" if names.is_empty() else " / ".join(names)

static func event_text(e: InputEvent) -> String:
	if e is InputEventKey:
		var k := e as InputEventKey
		var code := int(k.physical_keycode) if k.physical_keycode != 0 else int(k.keycode)
		var s := OS.get_keycode_string(code)
		return s if s != "" else "Key %d" % code
	if e is InputEventMouseButton:
		var m := e as InputEventMouseButton
		match m.button_index:
			MOUSE_BUTTON_LEFT:
				return "Mouse Left"
			MOUSE_BUTTON_RIGHT:
				return "Mouse Right"
			MOUSE_BUTTON_MIDDLE:
				return "Mouse Middle"
			_:
				return "Mouse %d" % m.button_index
	if e is InputEventJoypadButton:
		match (e as InputEventJoypadButton).button_index:
			JOY_BUTTON_A: return "A"
			JOY_BUTTON_B: return "B"
			JOY_BUTTON_X: return "X"
			JOY_BUTTON_Y: return "Y"
			JOY_BUTTON_BACK: return "Back"
			JOY_BUTTON_GUIDE: return "Guide"
			JOY_BUTTON_START: return "Start"
			JOY_BUTTON_LEFT_STICK: return "L3"
			JOY_BUTTON_RIGHT_STICK: return "R3"
			JOY_BUTTON_LEFT_SHOULDER: return "LB"
			JOY_BUTTON_RIGHT_SHOULDER: return "RB"
			JOY_BUTTON_DPAD_UP: return "D-Pad Up"
			JOY_BUTTON_DPAD_DOWN: return "D-Pad Down"
			JOY_BUTTON_DPAD_LEFT: return "D-Pad Left"
			JOY_BUTTON_DPAD_RIGHT: return "D-Pad Right"
			JOY_BUTTON_MISC1: return "Misc 1"
			JOY_BUTTON_MISC2: return "Misc 2"
			JOY_BUTTON_MISC3: return "Misc 3"
			JOY_BUTTON_MISC4: return "Misc 4"
			JOY_BUTTON_MISC5: return "Misc 5"
			JOY_BUTTON_MISC6: return "Misc 6"
			JOY_BUTTON_PADDLE1: return "Paddle 1"
			JOY_BUTTON_PADDLE2: return "Paddle 2"
			JOY_BUTTON_PADDLE3: return "Paddle 3"
			JOY_BUTTON_PADDLE4: return "Paddle 4"
			JOY_BUTTON_TOUCHPAD: return "Touchpad"
			_: return "Pad %d" % (e as InputEventJoypadButton).button_index
	if e is InputEventJoypadMotion:
		var jm := e as InputEventJoypadMotion
		var pos := jm.axis_value >= 0.0
		match jm.axis:
			JOY_AXIS_LEFT_X: return "L-Stick Right" if pos else "L-Stick Left"
			JOY_AXIS_LEFT_Y: return "L-Stick Down" if pos else "L-Stick Up"
			JOY_AXIS_RIGHT_X: return "R-Stick Right" if pos else "R-Stick Left"
			JOY_AXIS_RIGHT_Y: return "R-Stick Down" if pos else "R-Stick Up"
			JOY_AXIS_TRIGGER_LEFT: return "LT"
			JOY_AXIS_TRIGGER_RIGHT: return "RT"
			_: return "Pad Axis %d%s" % [jm.axis, "+" if pos else "-"]
	return "Unbound"

static func _sig(e: InputEvent) -> String:
	if e is InputEventKey:
		var k := e as InputEventKey
		var code := int(k.physical_keycode) if k.physical_keycode != 0 else int(k.keycode)
		return "k:%d" % code
	if e is InputEventMouseButton:
		return "m:%d" % (e as InputEventMouseButton).button_index
	if e is InputEventJoypadButton:
		return "j:%d" % (e as InputEventJoypadButton).button_index
	if e is InputEventJoypadMotion:
		var jm := e as InputEventJoypadMotion
		return "a:%d:%d" % [jm.axis, 1 if jm.axis_value >= 0.0 else -1]
	return ""

func find_conflict(action: String, event: InputEvent) -> Array[String]:
	var out: Array[String] = []
	var want := _sig(event)
	if want == "":
		return out
	for a in gameplay_actions():
		if a == action:
			continue
		for e in InputMap.action_get_events(a):
			if _sig(e) == want:
				out.append(a)
				break
	return out

## Binds `action` to `event` in its column (keyboard/mouse or pad); the other column's
## bindings are kept. Any other gameplay action using the same key/mouse/pad button loses
## it; the list of those actions is returned as a conflict warning. Persisted to options.cfg.
func rebind(action: String, event: InputEvent, save := true, category := "") -> Array[String]:
	var conflicts: Array[String] = []
	if not InputMap.has_action(action) or event == null:
		return conflicts
	var cat := category if category in ["kb", "pad"] else ("pad" if is_pad_event(event) else "kb")
	var ev := _normalize_event(event)
	conflicts = find_conflict(action, ev)
	for other in conflicts:
		_remove_matching(other, ev)
	for e in InputMap.action_get_events(action):
		if (cat == "pad" and is_pad_event(e)) or (cat == "kb" and is_kb_event(e)):
			InputMap.action_erase_event(action, e)
	InputMap.action_add_event(action, ev)
	if save:
		save_options()
	bindings_changed.emit()
	return conflicts

func reset_bindings(save := true) -> void:
	for action in _default_bindings:
		if not InputMap.has_action(action):
			continue
		InputMap.action_erase_events(action)
		for d in _default_bindings[action]:
			var ev := _decode_event(d)
			if ev != null:
				InputMap.action_add_event(action, ev)
	if save:
		save_options()
	bindings_changed.emit()

func default_binding_text(action: String, category: String = "kb") -> String:
	if not _default_bindings.has(action):
		return binding_text(action, category)
	var names: Array[String] = []
	for d in _default_bindings[action]:
		var ev := _decode_event(d)
		if ev == null:
			continue
		if category == "pad" and is_pad_event(ev):
			names.append(event_text(ev))
		elif category != "pad" and is_kb_event(ev):
			names.append(event_text(ev))
	return "Unbound" if names.is_empty() else " / ".join(names)

func _normalize_event(event: InputEvent) -> InputEvent:
	var ev: InputEvent = event.duplicate()
	if ev is InputEventKey:
		var k := ev as InputEventKey
		var physical := int(k.physical_keycode)
		var logical := int(k.keycode)
		if physical == 0:
			physical = logical
		if logical == 0:
			logical = physical
		k.physical_keycode = physical as Key
		k.keycode = logical as Key
		k.pressed = false
		k.echo = false
	elif ev is InputEventMouseButton:
		(ev as InputEventMouseButton).pressed = false
	elif ev is InputEventJoypadButton:
		(ev as InputEventJoypadButton).pressed = false
	elif ev is InputEventJoypadMotion:
		(ev as InputEventJoypadMotion).axis_value = 1.0 if (ev as InputEventJoypadMotion).axis_value >= 0.0 else -1.0
	return ev

func _remove_matching(action: String, event: InputEvent) -> void:
	var want := _sig(event)
	if want == "":
		return
	for e in InputMap.action_get_events(action):
		if _sig(e) == want:
			InputMap.action_erase_event(action, e)

func _apply_encoded(action: String, enc: Array) -> void:
	InputMap.action_erase_events(action)
	for d in enc:
		if not d is Dictionary:
			continue
		var ev := _decode_event(d)
		if ev != null:
			InputMap.action_add_event(action, ev)

func _capture_defaults() -> void:
	_default_bindings.clear()
	for a in gameplay_actions():
		_default_bindings[a] = _encode_events(InputMap.action_get_events(a))

func _encode_events(events: Array) -> Array:
	var out := []
	for e in events:
		if e is InputEvent:
			out.append(_encode_event(e))
	return out

static func _encode_event(e: InputEvent) -> Dictionary:
	if e is InputEventKey:
		var k := e as InputEventKey
		return {"type": "key", "physical_keycode": int(k.physical_keycode), "keycode": int(k.keycode)}
	if e is InputEventMouseButton:
		return {"type": "mouse", "button_index": int((e as InputEventMouseButton).button_index)}
	if e is InputEventJoypadButton:
		return {"type": "joy", "button_index": int((e as InputEventJoypadButton).button_index)}
	if e is InputEventJoypadMotion:
		var jm := e as InputEventJoypadMotion
		return {"type": "axis", "axis": int(jm.axis), "axis_value": 1.0 if jm.axis_value >= 0.0 else -1.0}
	return {}

static func _decode_event(d: Dictionary) -> InputEvent:
	match str(d.get("type", "")):
		"key":
			var k := InputEventKey.new()
			k.physical_keycode = int(d.get("physical_keycode", 0)) as Key
			k.keycode = int(d.get("keycode", 0)) as Key
			return k
		"mouse":
			var m := InputEventMouseButton.new()
			m.button_index = int(d.get("button_index", 1)) as MouseButton
			return m
		"joy":
			var j := InputEventJoypadButton.new()
			j.button_index = int(d.get("button_index", 0)) as JoyButton
			return j
		"axis":
			var jm := InputEventJoypadMotion.new()
			jm.axis = int(d.get("axis", 0)) as JoyAxis
			jm.axis_value = float(d.get("axis_value", 1.0))
			return jm
	return null

# --- gamepad defaults, look, menus, journal focus -------------------------------------

func _ensure_pad_defaults() -> void:
	_pad_defaults.clear()
	for a in PAD_DEFAULTS:
		if not InputMap.has_action(a):
			InputMap.add_action(a, 0.2)
		if not _action_has_pad_event(a):
			for d in PAD_DEFAULTS[a]:
				var ev := _decode_event(d)
				if ev != null:
					InputMap.action_add_event(a, ev)
			_pad_defaults[a] = (PAD_DEFAULTS[a] as Array).duplicate(true)
	# Any other gameplay action (e.g. spell slots added later) gets a free pad button.
	var spare := [JOY_BUTTON_TOUCHPAD, JOY_BUTTON_MISC4, JOY_BUTTON_PADDLE1, JOY_BUTTON_PADDLE2, JOY_BUTTON_PADDLE3, JOY_BUTTON_PADDLE4, JOY_BUTTON_GUIDE, JOY_BUTTON_MISC5, JOY_BUTTON_MISC6]
	var si := 0
	for a in gameplay_actions():
		if _action_has_pad_event(a) or si >= spare.size():
			continue
		var d := {"type": "joy", "button_index": spare[si]}
		si += 1
		var ev := _decode_event(d)
		if ev != null:
			InputMap.action_add_event(a, ev)
			_pad_defaults[a] = [d]

func _ensure_ui_pad_defaults() -> void:
	for a in UI_PAD_DEFAULTS:
		if not InputMap.has_action(a):
			continue
		for d in UI_PAD_DEFAULTS[a]:
			var ev := _decode_event(d)
			if ev != null and not _action_has_sig(a, _sig(ev)):
				InputMap.action_add_event(a, ev)

func _action_has_pad_event(action: String) -> bool:
	for e in InputMap.action_get_events(action):
		if is_pad_event(e):
			return true
	return false

func _action_has_sig(action: String, sig: String) -> bool:
	for e in InputMap.action_get_events(action):
		if _sig(e) == sig:
			return true
	return false

func _apply_pad_defaults(action: String) -> void:
	if not _pad_defaults.has(action):
		return
	for d in _pad_defaults[action]:
		var ev := _decode_event(d)
		if ev != null and not _action_has_sig(action, _sig(ev)):
			InputMap.action_add_event(action, ev)

func _process(delta: float) -> void:
	_update_journal_focus()
	_update_pad_look(delta)

func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		_apply_mouse_options(event as InputEventMouseMotion)
	elif event is InputEventJoypadButton and event.pressed:
		_handle_pad_menu(event)

func _apply_mouse_options(mm: InputEventMouseMotion) -> void:
	var sens := 1.0
	var st := Game.state()
	if st != null and "settings" in st and st.get("settings") is Dictionary:
		sens = float((st.get("settings") as Dictionary).get("mouse_sensitivity", 1.0))
	if sens <= 0.0:
		sens = 1.0
	var sy := -1.0 if invert_y() else 1.0
	if not is_equal_approx(sens, 1.0) or sy < 0.0:
		mm.relative = Vector2(mm.relative.x * sens, mm.relative.y * sens * sy)

func _handle_pad_menu(event: InputEvent) -> void:
	var t := get_tree()
	var cs := t.current_scene
	if cs == null:
		return
	var map := cs.get_node_or_null("WorldMap")
	if map != null and map.has_method("toggle") and map.has_method("close"):
		if event.is_action_pressed("map"):
			if bool(map.get("is_open")):
				map.call("close")
			elif not UiScreen.any_open(t, map) and not Game.vitals().dead:
				map.call("open")
			else:
				return
			get_viewport().set_input_as_handled()
			return
		if bool(map.get("is_open")) and event.is_action_pressed("ui_cancel"):
			map.call("close")
			get_viewport().set_input_as_handled()
			return
	var journal := cs.get_node_or_null("Journal")
	if journal != null and journal.visible and event.is_action_pressed("ui_cancel"):
		if journal.has_method("toggle"):
			journal.call("toggle")
		get_viewport().set_input_as_handled()
		return
	var pack := t.get_first_node_in_group("pack_ui")
	if pack != null and pack.visible and event.is_action_pressed("ui_cancel"):
		var note = pack.get("note")
		var craft = pack.get("craft")
		if note != null and note.visible and note.has_method("close"):
			note.call("close")
		elif craft != null and craft.visible and craft.has_method("close"):
			craft.call("close")
		elif pack.has_method("toggle"):
			pack.call("toggle")
		get_viewport().set_input_as_handled()

func _update_pad_look(delta: float) -> void:
	if get_tree().paused:
		return
	var vitals := Game.vitals()
	if vitals != null and vitals.dead:
		return
	for n in get_tree().get_nodes_in_group("ui_screen"):
		if n is CanvasLayer and (n as CanvasLayer).visible:
			return
	for n in get_tree().get_nodes_in_group("pack_ui"):
		if n is CanvasLayer and (n as CanvasLayer).visible:
			return
	if not is_instance_valid(_look_rig) or not _look_rig.is_inside_tree():
		_look_rig = null
		var cs := get_tree().current_scene
		if cs != null:
			_look_rig = cs.get_node_or_null("Player/CameraRig") as Node3D
		if _look_rig == null:
			return
	var v := Vector2(Input.get_axis("camera_left", "camera_right"), Input.get_axis("camera_up", "camera_down"))
	var mag := v.length()
	if mag <= PAD_DEADZONE:
		return
	v = v.normalized() * ((mag - PAD_DEADZONE) / (1.0 - PAD_DEADZONE))
	var speed := PAD_LOOK_SPEED * pad_sensitivity()
	var yaw := float(_look_rig.get("yaw")) - v.x * speed * delta
	var sign_y := -1.0 if invert_y() else 1.0
	var pitch := float(_look_rig.get("pitch")) + v.y * speed * delta * sign_y
	pitch = clampf(pitch, deg_to_rad(-10.0), deg_to_rad(60.0))
	_look_rig.set("yaw", yaw)
	_look_rig.set("pitch", pitch)
	if _look_rig.has_method("_update_rotation"):
		_look_rig.call("_update_rotation")

func _update_journal_focus() -> void:
	var cs := get_tree().current_scene
	var j: Node = cs.get_node_or_null("Journal") if cs != null else null
	if j == null or not (j is CanvasLayer) or not (j as CanvasLayer).visible:
		if _journal_focus_node != null and is_instance_valid(_journal_focus_node):
			var fo := get_viewport().gui_get_focus_owner()
			if fo != null and (_journal_focus_node == fo or _journal_focus_node.is_ancestor_of(fo)):
				get_viewport().gui_release_focus()
		_journal_focus_node = null
		return
	_journal_focus_node = j
	var buttons: Array = []
	for n in j.find_children("*", "Button", true, false):
		if n is Button:
			buttons.append(n)
	var selected: Button = null
	for b in buttons:
		var btn := b as Button
		if btn.focus_mode != Control.FOCUS_ALL:
			btn.focus_mode = Control.FOCUS_ALL
		if not btn.has_meta("options_focus_style"):
			btn.set_meta("options_focus_style", true)
			var focus := UiTheme.box(Color(0, 0, 0, 0), UiTheme.WARM, 2, 6.0)
			focus.draw_center = false
			btn.add_theme_stylebox_override("focus", focus)
		if btn.visible and not btn.disabled and btn.button_pressed:
			if selected == null:
				selected = btn
	var fo := get_viewport().gui_get_focus_owner()
	var inside := fo != null and (fo == j or j.is_ancestor_of(fo))
	if not inside:
		var target: Button = selected
		if target == null:
			for b in buttons:
				var btn := b as Button
				if btn.visible and not btn.disabled:
					target = btn
					break
		if target != null:
			target.grab_focus()

# --- later world loads ----------------------------------------------------------------

func _on_node_added(n: Node) -> void:
	if n is WorldEnvironment or n.is_in_group("graphics_options"):
		_queue_reapply()

func _queue_reapply() -> void:
	if _reapply_queued:
		return
	_reapply_queued = true
	call_deferred("_reapply")

func _reapply() -> void:
	_reapply_queued = false
	apply_graphics()
