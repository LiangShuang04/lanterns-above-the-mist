class_name GameOptions
extends Node
## Autoload "Options" (scripts/settings/options.gd): the new settings that live beside the
## backend's GameState.settings (audio buses, mouse sensitivity, FOV): graphics preset and
## per-option values (GraphicsPresets), invert Y, subtitle/bark text size, colour-blind safe
## markers, and the gameplay InputMap bindings. Persisted in user://options.cfg
## (cfg_path is overridable for tests). Re-applies graphics whenever a WorldEnvironment or a
## graphics_options node enters the tree, so a world loaded later gets the chosen preset.
##
## Other teams read options through the static accessors (no bare autoload name needed):
##   GameOptions.invert_y() -> bool
##   GameOptions.bark_text_size() -> int        (also subtitle_text_size())
##   GameOptions.colorblind_markers() -> bool
##   GameOptions.get_value("render_scale")       (any option key)
##   GameOptions.marker_color(default: Color) -> Color  (colour-blind safe marker colour)

signal options_changed
signal bindings_changed

const EXTRA_KEYS := ["invert_y", "text_size", "colorblind_markers"]
const TEXT_SIZE_MIN := 12
const TEXT_SIZE_MAX := 28
const TEXT_SIZE_DEFAULT := 14

var cfg_path := "user://options.cfg"
var options: Dictionary = {}
var last_applied: Dictionary = {}
var _default_bindings: Dictionary = {}
var _pending_bindings: Dictionary = {}
var _reapply_queued := false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_capture_defaults()
	options = default_options()
	load_options(true)
	get_tree().node_added.connect(_on_node_added)

static func default_options() -> Dictionary:
	var d := GraphicsPresets.preset_options("auto", {})
	d["invert_y"] = false
	d["text_size"] = TEXT_SIZE_DEFAULT
	d["colorblind_markers"] = false
	return d

static func _extra_key(key: String) -> String:
	match key:
		"bark_text_size", "subtitle_text_size", "subtitle_bark_text_size":
			return "text_size"
	return key

static func _coerce_extra(key: String, value: Variant, fallback: Variant) -> Variant:
	match key:
		"invert_y", "colorblind_markers":
			return bool(value) if value is bool else fallback
		"text_size":
			if value is int or value is float:
				return clampi(int(round(float(value))), TEXT_SIZE_MIN, TEXT_SIZE_MAX)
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

func binding_text(action: String) -> String:
	var events := InputMap.action_get_events(action)
	if events.is_empty():
		return "Unbound"
	return event_text(events[0])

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
		return "Pad Button %d" % (e as InputEventJoypadButton).button_index
	if e is InputEventJoypadMotion:
		var jm := e as InputEventJoypadMotion
		return "Pad Axis %d%s" % [jm.axis, "+" if jm.axis_value >= 0.0 else "-"]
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

## Binds `action` to `event` (replacing its events). Any other gameplay action using the
## same key/mouse/pad button is unbound from it; the list of those actions is returned as a
## conflict warning. Persisted to options.cfg.
func rebind(action: String, event: InputEvent, save := true) -> Array[String]:
	var conflicts: Array[String] = []
	if not InputMap.has_action(action) or event == null:
		return conflicts
	var ev := _normalize_event(event)
	conflicts = find_conflict(action, ev)
	for other in conflicts:
		_remove_matching(other, ev)
	InputMap.action_erase_events(action)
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

func default_binding_text(action: String) -> String:
	if not _default_bindings.has(action):
		return binding_text(action)
	var enc: Array = _default_bindings[action]
	if enc.is_empty():
		return "Unbound"
	var ev := _decode_event(enc[0])
	return event_text(ev) if ev != null else "Unbound"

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
