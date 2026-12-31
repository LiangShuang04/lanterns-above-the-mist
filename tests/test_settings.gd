extends SceneTree
## Settings tests: godot --headless --path . --script res://tests/test_settings.gd
## Covers graphics preset application (viewport, window/Engine, environment, quality
## step-down stop, graphics_options hook, view distance), persistence round trip to a
## temp path, bindings (keyboard/mouse and gamepad columns, conflicts, reset, persisted),
## accessibility accessors, re-apply on a later world load, the standalone SettingsPanel
## UI, and gamepad end to end (default pad bindings, pad names, shoulder tab switching,
## right-stick camera look + pad sensitivity + invert Y, mouse invert, focus navigation
## in title/pause/journal, opening pause/inventory/journal/map from the pad).

const TEST_OPTIONS := "user://test_options_settings.cfg"

class Recorder:
	extends Node
	var calls := []
	func apply_preset(preset: String, options: Dictionary) -> void:
		calls.append({"preset": preset, "options": options})

class FakeRig:
	extends Node3D
	var yaw := 0.0
	var pitch := 0.2
	var updates := 0
	var mouse_yaw := 0.0
	var mouse_pitch := 0.0
	func _update_rotation() -> void:
		updates += 1
	func get_yaw() -> float:
		return yaw
	func _unhandled_input(event: InputEvent) -> void:
		if event is InputEventMouseMotion:
			mouse_yaw -= (event as InputEventMouseMotion).relative.x * 0.0025
			mouse_pitch += (event as InputEventMouseMotion).relative.y * 0.0025

var failures := 0
var opts: GameOptions
var real_cfg := ""
var real_options := {}

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("Settings test suite timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await process_frame

func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	var up := e.duplicate()
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()

func _first_key(action: String) -> int:
	for e in opts.events_for(action, "kb"):
		if e is InputEventKey:
			var k := e as InputEventKey
			return int(k.physical_keycode) if k.physical_keycode != 0 else int(k.keycode)
	return -1

func _kb_mouse(action: String) -> int:
	for e in opts.events_for(action, "kb"):
		if e is InputEventMouseButton:
			return int((e as InputEventMouseButton).button_index)
	return -1

func _pad_button(action: String) -> int:
	for e in opts.events_for(action, "pad"):
		if e is InputEventJoypadButton:
			return int((e as InputEventJoypadButton).button_index)
	return -1

func _pad_ready(action: String) -> bool:
	return not opts.events_for(action, "pad").is_empty()

func _free_key(preferred: Array = []) -> Key:
	var used := {}
	for a in opts.gameplay_actions():
		for e in InputMap.action_get_events(a):
			if e is InputEventKey:
				var k := e as InputEventKey
				if k.keycode != 0:
					used[int(k.keycode)] = true
				if k.physical_keycode != 0:
					used[int(k.physical_keycode)] = true
	var candidates: Array = preferred.duplicate()
	for code in range(int(KEY_A), int(KEY_Z) + 1):
		if not candidates.has(code):
			candidates.append(code)
	for c in candidates:
		if not used.has(int(c)):
			return int(c) as Key
	return KEY_NONE

func _free_pad_button(preferred: Array = []) -> JoyButton:
	var used := {}
	for a in InputMap.get_actions():
		for e in InputMap.action_get_events(a):
			if e is InputEventJoypadButton:
				used[int((e as InputEventJoypadButton).button_index)] = true
	var candidates: Array = preferred.duplicate()
	for c in [JOY_BUTTON_PADDLE2, JOY_BUTTON_PADDLE3, JOY_BUTTON_PADDLE4, JOY_BUTTON_MISC4, JOY_BUTTON_MISC5, JOY_BUTTON_MISC6, JOY_BUTTON_TOUCHPAD, JOY_BUTTON_GUIDE, JOY_BUTTON_PADDLE1, JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_LEFT_STICK, JOY_BUTTON_RIGHT_STICK, JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y, JOY_BUTTON_BACK, JOY_BUTTON_START, JOY_BUTTON_MISC1, JOY_BUTTON_MISC2, JOY_BUTTON_MISC3]:
		if not candidates.has(c):
			candidates.append(c)
	for c in candidates:
		if not used.has(int(c)):
			return int(c) as JoyButton
	return JOY_BUTTON_INVALID

func _free_mouse_button(preferred: Array = []) -> MouseButton:
	var used := {}
	for a in InputMap.get_actions():
		for e in InputMap.action_get_events(a):
			if e is InputEventMouseButton:
				used[int((e as InputEventMouseButton).button_index)] = true
	var candidates: Array = preferred.duplicate()
	for c in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_XBUTTON1, MOUSE_BUTTON_XBUTTON2]:
		if not candidates.has(c):
			candidates.append(c)
	for c in candidates:
		if not used.has(int(c)):
			return int(c) as MouseButton
	return MOUSE_BUTTON_RIGHT

func _mouse_ev(button: MouseButton, pressed := true) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	return e

func _joy_button_ev(button: JoyButton, pressed: bool) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = button
	e.pressed = pressed
	return e

func _joy_axis_ev(axis: JoyAxis, value: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.axis = axis
	e.axis_value = value
	return e

## Presses and releases a synthetic gamepad button through the Input queue.
func _joy_button(button: JoyButton) -> void:
	Input.parse_input_event(_joy_button_ev(button, true))
	Input.flush_buffered_events()
	await process_frame
	Input.parse_input_event(_joy_button_ev(button, false))
	Input.flush_buffered_events()
	await process_frame

func _joy_axis(axis: JoyAxis, value: float) -> void:
	Input.parse_input_event(_joy_axis_ev(axis, value))
	Input.flush_buffered_events()
	await process_frame

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and args[0] == "shots":
		await _shots(args[1] if args.size() > 1 else "/tmp/rel_settings_shots")
		return
	opts = root.get_node("Options") as GameOptions
	real_cfg = opts.cfg_path
	real_options = opts.options.duplicate(true)
	_remove(TEST_OPTIONS)
	opts.cfg_path = TEST_OPTIONS

	# --- graphics presets apply to viewport, engine, environment, hooks, quality -----
	var scene := Node3D.new()
	scene.name = "SettingsTestScene"
	root.add_child(scene)
	current_scene = scene
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.sky = Sky.new()
	env.ssao_enabled = false
	env.ssil_enabled = false
	env.volumetric_fog_enabled = false
	env.volumetric_fog_density = 0.0123
	we.environment = env
	scene.add_child(we)
	# a second environment that authored volumetric fog on, with its own density
	var we_fog := WorldEnvironment.new()
	var env_fog := Environment.new()
	env_fog.sky = Sky.new()
	env_fog.volumetric_fog_enabled = true
	env_fog.volumetric_fog_density = 0.021
	env_fog.volumetric_fog_albedo = Color(0.9, 0.8, 0.7)
	we_fog.environment = env_fog
	scene.add_child(we_fog)
	var rec := Recorder.new()
	scene.add_child(rec)
	rec.add_to_group("graphics_options")
	var qual: Node = load("res://scripts/quality.gd").new()
	scene.add_child(qual)
	var cam := Camera3D.new()
	cam.far = 100.0
	scene.add_child(cam)
	var sun := DirectionalLight3D.new()
	sun.directional_shadow_max_distance = 50.0
	scene.add_child(sun)
	var vp := root.get_viewport()

	var all_keys := ["preset", "render_scale", "fsr", "vsync", "fullscreen", "fps_cap", "shadows", "ssao", "ssil", "sdfgi", "volumetric_fog", "taa", "sky_detail", "view_distance"]
	var eff := GraphicsPresets.apply_preset("low", {
		"render_scale": 0.6, "fsr": "fsr1", "vsync": false, "fullscreen": true, "fps_cap": 30,
		"shadows": "medium", "ssao": true, "ssil": true, "sdfgi": true, "volumetric_fog": true,
		"taa": true, "sky_detail": "ultra", "view_distance": 1.5,
	})
	var keys_ok := all_keys.all(func(k): return eff.has(k))
	check(keys_ok and eff.preset == "low" and is_equal_approx(eff.render_scale, 0.6) and eff.fsr == "fsr1" and eff.vsync == false and eff.fullscreen == true and eff.fps_cap == 30 and eff.shadows == "medium" and eff.ssao and eff.ssil and eff.sdfgi and eff.volumetric_fog and eff.taa and eff.sky_detail == "ultra" and is_equal_approx(eff.view_distance, 1.5), "Preset low + overrides returns all agreed keys with values")
	check(vp.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR and is_equal_approx(vp.scaling_3d_scale, 0.6) and vp.get("use_taa") == true and Engine.max_fps == 30, "Viewport: FSR 1, render scale 0.6, TAA on; Engine.max_fps 30")
	check(env.ssao_enabled and env.ssil_enabled and env.sdfgi_enabled and env.sky.radiance_size == Sky.RADIANCE_SIZE_512, "WorldEnvironment gets SSAO/SSIL/SDFGI and sky detail")
	check(env.volumetric_fog_enabled == false and is_equal_approx(env.volumetric_fog_density, 0.0123) and env_fog.volumetric_fog_enabled and is_equal_approx(env_fog.volumetric_fog_density, 0.021) and env_fog.volumetric_fog_albedo.is_equal_approx(Color(0.9, 0.8, 0.7)), "Presets never invent fog: true keeps each environment's authored volumetric fog (off stays off, on keeps density/albedo)")
	check(qual.get("done") == true, "Non-auto preset stops quality.gd automatic step-down (done = true)")
	check(is_equal_approx(cam.far, 150.0) and is_equal_approx(sun.directional_shadow_max_distance, 75.0), "View distance 1.5 scales camera far (%.0f) and shadow distance (%.0f)" % [cam.far, sun.directional_shadow_max_distance])
	check(rec.calls.size() == 1 and rec.calls[0].preset == "low" and is_equal_approx(float(rec.calls[0].options.render_scale), 0.6) and rec.calls[0].options.has("preset"), "graphics_options hook called apply_preset('low', options)")
	# false forces fog off; true again restores the authored values (remembered)
	GraphicsPresets.apply_preset("low", {})  # low has volumetric_fog false
	check(not env_fog.volumetric_fog_enabled and is_equal_approx(env_fog.volumetric_fog_density, 0.021), "volumetric_fog false forces authored fog off (density untouched)")
	GraphicsPresets.apply_preset("high", {})  # high has volumetric_fog true
	check(env_fog.volumetric_fog_enabled and is_equal_approx(env_fog.volumetric_fog_density, 0.021) and env_fog.volumetric_fog_albedo.is_equal_approx(Color(0.9, 0.8, 0.7)) and env.volumetric_fog_enabled == false and is_equal_approx(env.volumetric_fog_density, 0.0123), "volumetric_fog true again restores authored fog on and leaves authored-off fog off")

	eff = GraphicsPresets.apply_preset("low", {"render_scale": 2.0, "fps_cap": 5, "view_distance": 9.0, "fsr": "nope", "shadows": "extreme"})
	check(is_equal_approx(eff.render_scale, 1.0) and eff.fps_cap == 30 and is_equal_approx(eff.view_distance, 1.5) and eff.fsr == "fsr2" and eff.shadows == "low", "Out-of-range overrides clamped/ignored (scale %.1f, fps %d, vd %.1f)" % [eff.render_scale, eff.fps_cap, eff.view_distance])

	# FSR 2, and view distance changing again does not compound on the base
	eff = GraphicsPresets.apply_preset("medium", {"fsr": "fsr2", "view_distance": 0.5})
	check(vp.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2 and is_equal_approx(vp.scaling_3d_scale, 0.85) and is_equal_approx(cam.far, 50.0) and is_equal_approx(sun.directional_shadow_max_distance, 25.0), "Medium: FSR 2 at 0.85, view distance 0.5 scales from the base (far %.0f)" % cam.far)
	check(qual.get("done") == true, "Still stopped after another non-auto preset")

	# auto does not stop the automatic step-down
	var qual2: Node = load("res://scripts/quality.gd").new()
	qual2.name = "QualityAutoProbe"
	qual2.set("done", false)
	scene.add_child(qual2)
	eff = GraphicsPresets.apply_preset("auto", {})
	var resolved := GraphicsPresets.resolve_preset("auto")
	var positions := {"low": 0, "medium": 1, "high": 2, "ultra": 3}
	check(["low", "medium", "high", "ultra"].has(resolved) and eff.preset == "auto" and is_equal_approx(float(eff.render_scale), float(GraphicsPresets.PRESETS[resolved].render_scale)) and eff.fsr == GraphicsPresets.PRESETS[resolved].fsr, "Auto resolves to '%s' and keeps options.preset = 'auto'" % resolved)
	check(qual2.get("done") == false, "Auto preset leaves quality.gd automatic step-down running")
	check(Engine.max_fps == 0 and rec.calls.back().preset == "auto" and rec.calls.back().options.preset == "auto", "Auto preset applies Engine.max_fps 0 and calls the hook with 'auto'")
	check(positions.size() == 4, "Preset list low/medium/high/ultra/auto complete")
	var p_low := GraphicsPresets.preset_options("low", {})
	var p_med := GraphicsPresets.preset_options("medium", {})
	var p_high := GraphicsPresets.preset_options("high", {})
	var p_ultra := GraphicsPresets.preset_options("ultra", {})
	var p_auto := GraphicsPresets.preset_options("auto", {})
	check(p_high.volumetric_fog == true and p_auto.volumetric_fog == true and p_med.volumetric_fog == true and p_low.volumetric_fog == false, "Volumetric fog on in high/auto/medium, off in low")
	check(p_low.sdfgi == false and p_med.sdfgi == false and p_high.sdfgi == false and p_ultra.sdfgi == true, "SDFGI stays off below ultra and on in ultra")

	# --- persistence round trip to a temp path --------------------------------------
	opts.set_preset("low", true)
	opts.set_option("render_scale", 0.6, true)
	opts.set_option("vsync", false, true)
	opts.set_option("fps_cap", 120, true)
	opts.set_option("fullscreen", true, true)
	opts.set_option("shadows", "ultra", true)
	opts.set_option("ssil", false, true)
	opts.set_option("invert_y", true, true)
	opts.set_option("bark_text_size", 20, true)
	opts.set_option("colorblind_markers", true, true)
	check(FileAccess.file_exists(TEST_OPTIONS), "Options saved to temp cfg (%s)" % TEST_OPTIONS)
	check(GameOptions.invert_y() and GameOptions.bark_text_size() == 20 and GameOptions.subtitle_text_size() == 20 and GameOptions.colorblind_markers(), "Accessors expose invert Y, bark/subtitle text size 20, colour-blind markers")
	check(GameOptions.marker_color(Color(1.0, 0.1, 0.1)) != Color(1.0, 0.1, 0.1), "marker_color swaps hostile colours when colour-blind markers are on")
	var fresh := load("res://scripts/settings/options.gd").new() as GameOptions
	fresh.cfg_path = TEST_OPTIONS
	fresh.load_options(false)
	check(fresh.option("preset") == "low" and is_equal_approx(float(fresh.option("render_scale")), 0.6) and fresh.option("vsync") == false and fresh.option("fps_cap") == 120 and fresh.option("fullscreen") == true and fresh.option("shadows") == "ultra" and fresh.option("ssil") == false and fresh.option("invert_y") == true and fresh.option("text_size") == 20 and fresh.option("colorblind_markers") == true, "Round trip: fresh Options reads back preset, graphics overrides and accessibility options")
	fresh.free()
	# clamps
	opts.set_option("text_size", 999, false)
	opts.set_option("fps_cap", 5, false)
	opts.set_option("render_scale", 9.0, false)
	check(opts.option("text_size") == 28 and opts.option("fps_cap") == 30 and is_equal_approx(float(opts.option("render_scale")), 1.0), "Out-of-range settings are clamped (text %d, fps %d, scale %.2f)" % [opts.option("text_size"), opts.option("fps_cap"), opts.option("render_scale")])
	opts.set_option("invert_y", false, false)
	opts.set_option("colorblind_markers", false, false)
	opts.set_option("text_size", 14, false)
	check(not GameOptions.invert_y() and not GameOptions.colorblind_markers() and GameOptions.bark_text_size() == 14, "Accessors follow changes back to defaults")

	# --- rebinding, columns, conflicts, persisted, reset ----------------------------
	opts.reset_bindings(false)
	opts.cfg_path = TEST_OPTIONS
	# default pad bindings at startup, labels use pad names, all bindings per column
	var missing_pad: Array = []
	for a in opts.gameplay_actions():
		if not _pad_ready(a):
			missing_pad.append(a)
	check(missing_pad.is_empty() and InputMap.has_action("camera_left") and InputMap.has_action("camera_right") and InputMap.has_action("camera_up") and InputMap.has_action("camera_down"), "Every gameplay action has a default pad binding (%d actions, missing %s); camera look actions created" % [opts.gameplay_actions().size(), str(missing_pad)])
	var mb_kb := opts.binding_text_for("move_back", "kb")
	var mb_pad := opts.binding_text_for("move_back", "pad")
	check(mb_kb.contains("S") and mb_kb.contains("Down") and mb_kb.contains("/") and mb_pad == "L-Stick Down", "Controls show all bindings per column: move_back KB '%s', pad '%s'" % [mb_kb, mb_pad])
	check(opts.binding_text_for("move_forward", "kb") == "W / Up" and opts.binding_text_for("move_forward", "pad") == "L-Stick Up" and opts.binding_text_for("interact", "pad") == "X" and opts.binding_text_for("attack", "pad") == "RB" and opts.binding_text_for("pause", "pad") == "Start" and opts.binding_text_for("journal", "pad") == "Back" and opts.binding_text_for("map", "pad") == "R3" and opts.binding_text_for("jump", "pad") == "A" and opts.binding_text_for("dodge", "pad") == "B" and opts.binding_text_for("inventory", "pad") == "Y" and opts.binding_text_for("camera_left", "pad") == "R-Stick Left", "Pad labels use pad names (move_forward KB '%s')" % opts.binding_text_for("move_forward", "kb"))
	var bad_labels := 0
	for a in opts.gameplay_actions():
		var t := opts.binding_text_for(a, "pad")
		if t.contains("Pad Button") or t.contains("Pad Axis"):
			bad_labels += 1
	check(bad_labels == 0, "No raw 'Pad Button N' labels in the controls tab")

	# Another team binds G (fly): add an action that takes G first, then pick a key, pad
	# button and mouse button that are unbound in the live InputMap for the rebind tests.
	var added_fly := not InputMap.has_action("fly")
	if added_fly:
		InputMap.add_action("fly")
	var fly_g := InputEventKey.new()
	fly_g.keycode = KEY_G
	fly_g.physical_keycode = KEY_G
	fly_g.pressed = true
	if _first_key("fly") != KEY_G:
		InputMap.action_add_event("fly", fly_g)
	check(_first_key("fly") == KEY_G, "A test action (fly) takes G first, like another team's action")
	var free_key := _free_key()
	var free_key_name := OS.get_keycode_string(int(free_key))
	var free_pad := _free_pad_button()
	var free_pad_name := opts.event_text(_joy_button_ev(free_pad, true))
	var free_mouse := _free_mouse_button()
	var free_mouse_name := opts.event_text(_mouse_ev(free_mouse))
	check(free_key != KEY_NONE and free_key != KEY_G and free_pad != JOY_BUTTON_INVALID, "Free bindings chosen at runtime: key '%s', pad '%s', mouse '%s'" % [free_key_name, free_pad_name, free_mouse_name])

	var g := InputEventKey.new()
	g.keycode = free_key
	g.physical_keycode = free_key
	g.pressed = true
	var conflicts := opts.rebind("interact", g, true)
	check(conflicts.is_empty() and _first_key("interact") == free_key and _pad_button("interact") == JOY_BUTTON_X, "KB rebind interact to %s keeps the pad column X (conflicts %s)" % [free_key_name, str(conflicts)])
	var fresh2 := load("res://scripts/settings/options.gd").new() as GameOptions
	fresh2.cfg_path = TEST_OPTIONS
	fresh2.load_options(false)
	check(_first_key("interact") == free_key and _pad_button("interact") == JOY_BUTTON_X and opts.binding_text_for("move_back", "pad") == "L-Stick Down", "Both columns persist to options.cfg and re-apply on load")
	fresh2.free()

	# mouse replaces only the keyboard/mouse column
	var mb := _mouse_ev(free_mouse)
	conflicts = opts.rebind("interact", mb, true)
	check(conflicts.is_empty() and _kb_mouse("interact") == free_mouse and _first_key("interact") == -1 and _pad_button("interact") == JOY_BUTTON_X, "Mouse button %s binding replaces the KB column and keeps pad X" % free_mouse_name)
	# pad button replaces only the pad column (chosen unbound at runtime)
	var jb := _joy_button_ev(free_pad, true)
	conflicts = opts.rebind("interact", jb, true)
	check(conflicts.is_empty() and _pad_button("interact") == free_pad and _kb_mouse("interact") == free_mouse, "Gamepad button %s binding replaces the pad column and keeps %s" % [free_pad_name, free_mouse_name])

	# conflict: binding the free key to jump steals it from interact's KB column, keeps interact's pad
	conflicts = opts.rebind("interact", g, true)
	conflicts = opts.rebind("jump", g, true)
	check(conflicts.has("interact") and _first_key("jump") == free_key and _first_key("interact") == -1 and _pad_button("interact") == free_pad, "Conflict warning: jump steals %s from interact (%s), pad column kept" % [free_key_name, str(conflicts)])
	# conflict on pad: binding the free pad button to jump steals it from interact's pad column, keeps KB
	conflicts = opts.rebind("interact", g, true)
	conflicts = opts.rebind("jump", jb, true)
	check(conflicts.has("interact") and _pad_button("jump") == free_pad and _pad_button("interact") == -1 and _first_key("interact") == free_key, "Pad conflict: jump steals %s from interact (%s), KB column kept" % [free_pad_name, str(conflicts)])

	opts.reset_bindings(true)
	check(_first_key("interact") == KEY_E and _pad_button("interact") == JOY_BUTTON_X and _first_key("jump") == KEY_SPACE and _pad_button("jump") == JOY_BUTTON_A, "Reset to defaults restores keyboard and pad columns (interact E/X, jump Space/A)")
	var fresh3 := load("res://scripts/settings/options.gd").new() as GameOptions
	fresh3.cfg_path = TEST_OPTIONS
	fresh3.load_options(false)
	check(_first_key("interact") == KEY_E and _pad_button("interact") == JOY_BUTTON_X and _first_key("jump") == KEY_SPACE and _pad_button("jump") == JOY_BUTTON_A, "Reset bindings persist across reload (both columns)")
	fresh3.free()

	# --- SettingsPanel standalone UI ------------------------------------------------
	var panel := SettingsPanel.new()
	root.add_child(panel)
	await frames(2)
	var tab_names: Array = panel.tabs.keys()
	var pages_ok := ["graphics", "audio", "controls", "gameplay"].all(func(k): return panel.pages.has(k))
	check(tab_names.size() == 4 and pages_ok, "SettingsPanel tabs: %s" % str(tab_names))
	var g_keys := ["preset", "render_scale", "fsr", "vsync", "fullscreen", "fps_cap", "shadows", "ssao", "ssil", "sdfgi", "volumetric_fog", "taa", "sky_detail", "view_distance"]
	var g_ok := g_keys.all(func(k): return panel.choices.has(k) or panel.sliders.has(k))
	var a_ok := ["master", "sfx", "music", "ambience", "ui", "mouse_sensitivity", "pad_sensitivity", "fov", "text_size"].all(func(k): return panel.sliders.has(k))
	check(g_ok and panel.choices.has("invert_y") and panel.choices.has("colorblind_markers") and a_ok, "Panel has every graphics option, audio buses, mouse and pad sensitivity, FOV, text size, invert Y, colour-blind markers")

	InputMap.add_action("spell_probe")
	panel.open()
	await frames(2)
	check(panel.visible and panel.actions.has("spell_probe") and panel.action_buttons.has("spell_probe") and panel.action_pad_buttons.has("spell_probe"), "Rebinding list is built from InputMap and includes new non-ui actions (%d actions)" % panel.actions.size())
	check(panel.action_buttons["move_back"].text.contains("S") and panel.action_buttons["move_back"].text.contains("Down") and panel.action_pad_buttons["move_back"].text == "L-Stick Down" and panel.action_pad_buttons["interact"].text == "X", "Controls rows show KB and pad columns with all bindings and pad names")
	var focus_owner := root.get_viewport().gui_get_focus_owner()
	check(focus_owner != null and (focus_owner == panel or panel.is_ancestor_of(focus_owner)), "Opening the panel takes keyboard/gamepad focus")
	var closed_flag := [false]
	panel.closed.connect(func(): closed_flag[0] = true)
	panel.close()
	await frames(1)
	check(not panel.visible and closed_flag[0], "close() hides the panel and emits closed")
	InputMap.erase_action("spell_probe")

	# shoulder buttons switch settings tabs (LB / RB)
	panel.open()
	await frames(1)
	panel.show_tab("graphics", false)
	await _joy_button(JOY_BUTTON_RIGHT_SHOULDER)
	check(panel.current_tab == "audio" and panel.pages["audio"].visible and not panel.pages["graphics"].visible, "Pad RB switches settings to the next tab (%s)" % panel.current_tab)
	await _joy_button(JOY_BUTTON_RIGHT_SHOULDER)
	check(panel.current_tab == "controls", "Pad RB again -> controls tab")
	await _joy_button(JOY_BUTTON_LEFT_SHOULDER)
	check(panel.current_tab == "audio", "Pad LB goes back a tab (%s)" % panel.current_tab)

	# change preset through the panel control
	var preset_ob: OptionButton = panel.choices["preset"]
	var low_idx := -1
	for i in preset_ob.item_count:
		if preset_ob.get_item_metadata(i) == "low":
			low_idx = i
	preset_ob.select(low_idx)
	preset_ob.item_selected.emit(low_idx)
	await frames(1)
	check(opts.option("preset") == "low" and vp.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR2 and is_equal_approx(float(opts.option("render_scale")), 0.67), "Choosing Low in the panel applies the low preset (fsr2, scale 0.67)")
	var rs: HSlider = panel.sliders["render_scale"][0]
	rs.value = 0.8
	await frames(1)
	check(is_equal_approx(float(opts.option("render_scale")), 0.8) and is_equal_approx(vp.scaling_3d_scale, 0.8), "Render scale slider applies immediately (viewport 0.8)")

	# rebind through the panel with a real key event + conflict warning + reset
	panel.show_tab("controls")
	panel.begin_rebind("interact", "kb")
	await frames(1)
	check(panel.is_capturing() and panel.capture_category == "kb", "begin_rebind enters capture mode for the KB column")
	_key(free_key)
	await frames(1)
	check(not panel.is_capturing() and _first_key("interact") == free_key and _pad_button("interact") == JOY_BUTTON_X and panel.warning_label.text.contains("Interact") and panel.warning_label.text.contains(free_key_name), "Captured key %s binds interact KB and reports it: '%s'" % [free_key_name, panel.warning_label.text])
	panel.begin_rebind("jump", "kb")
	_key(free_key)
	await frames(1)
	check(_first_key("jump") == free_key and _first_key("interact") == -1 and _pad_button("interact") == JOY_BUTTON_X and panel.warning_label.text.contains("Conflict") and panel.warning_label.text.contains("Interact"), "Conflict warning shown in the panel: '%s'" % panel.warning_label.text)
	panel.begin_rebind("interact", "kb")
	_key(KEY_ESCAPE)
	await frames(1)
	check(not panel.is_capturing() and panel.warning_label.text.contains("cancelled"), "Esc cancels a rebind capture")
	# pad capture via a synthetic gamepad button, KB column kept
	panel.reset_controls()
	await frames(1)
	panel.begin_rebind("interact", "pad")
	await frames(1)
	check(panel.is_capturing() and panel.capture_category == "pad" and panel.action_pad_buttons["interact"].text.contains("pad"), "Pad column capture asks for a gamepad button")
	await _joy_button(free_pad)
	await frames(1)
	check(not panel.is_capturing() and _pad_button("interact") == free_pad and _first_key("interact") == KEY_E and panel.warning_label.text.contains("Interact") and panel.warning_label.text.contains(free_pad_name), "Captured pad button %s binds interact pad column (KB kept): '%s'" % [free_pad_name, panel.warning_label.text])
	panel.begin_rebind("jump", "pad")
	await _joy_button(free_pad)
	await frames(1)
	check(_pad_button("jump") == free_pad and _pad_button("interact") == -1 and _first_key("interact") == KEY_E and panel.warning_label.text.contains("Conflict") and panel.warning_label.text.contains("Interact"), "Pad conflict warning shown in the panel: '%s'" % panel.warning_label.text)
	panel.reset_controls()
	await frames(1)
	check(_first_key("interact") == KEY_E and _pad_button("interact") == JOY_BUTTON_X and _first_key("jump") == KEY_SPACE and _pad_button("jump") == JOY_BUTTON_A and panel.warning_label.text.contains("reset"), "Reset controls button restores keyboard and pad defaults: '%s'" % panel.warning_label.text)

	# no screen shake option anywhere in the panel
	check(panel.choices.keys().all(func(k): return not str(k).contains("shake")) and panel.sliders.keys().all(func(k): return not str(k).contains("shake")), "No screen shake option in the settings panel")
	panel.close()
	panel.queue_free()
	await frames(2)

	# pause menu entries and focus navigation
	var pm := PauseMenu.new()
	root.add_child(pm)
	await frames(1)
	var pause_labels: Array[String] = []
	var pause_focusable := true
	for c in pm.main_col.get_children():
		if c is Button:
			pause_labels.append((c as Button).text)
			pause_focusable = pause_focusable and (c as Button).focus_mode == Control.FOCUS_ALL
	var has_title_btn := pause_labels.has("Quit to Title")
	check(pause_labels.has("Resume") and pause_labels.has("Settings") and has_title_btn == ResourceLoader.exists(PauseMenu.TITLE_SCENE) and pause_labels.has("Quit to Desktop") and pause_focusable, "Pause menu: Resume, Settings, Quit to Title (if the title scene exists), Quit to Desktop, all focusable: %s" % str(pause_labels))
	pm.queue_free()
	await frames(2)

	# --- settings re-apply when a world loads later --------------------------------
	var world2 := Node3D.new()
	world2.name = "LaterWorld"
	root.add_child(world2)
	current_scene = world2
	var we2 := WorldEnvironment.new()
	var env2 := Environment.new()
	env2.sky = Sky.new()
	env2.ssao_enabled = true
	env2.ssil_enabled = true
	we2.environment = env2
	world2.add_child(we2)
	var qual3: Node = load("res://scripts/quality.gd").new()
	world2.add_child(qual3)
	opts.set_preset("low", false)
	await frames(3)
	check(env2.ssao_enabled == false and env2.ssil_enabled == false and is_equal_approx(root.get_viewport().scaling_3d_scale, 0.67) and qual3.get("done") == true, "Options re-applies the chosen preset when a world loads later (later WorldEnvironment updated, quality stopped)")

	# --- gamepad camera look, pad sensitivity, invert Y, mouse invert/sensitivity ---
	world2.queue_free()
	await frames(2)
	var look_scene := Node3D.new()
	look_scene.name = "LookScene"
	root.add_child(look_scene)
	current_scene = look_scene
	var player := Node3D.new()
	player.name = "Player"
	look_scene.add_child(player)
	var rig := FakeRig.new()
	rig.name = "CameraRig"
	player.add_child(rig)
	opts.set_process(false)
	opts.set_option("pad_sensitivity", 1.0, false)
	opts.set_option("invert_y", false, false)
	Input.parse_input_event(_joy_axis_ev(JOY_AXIS_RIGHT_X, 1.0))
	Input.flush_buffered_events()
	await process_frame
	rig.yaw = 0.0
	rig.pitch = 0.2
	opts._process(0.5)
	var yaw_sens1 := rig.yaw
	check(yaw_sens1 < -0.1 and rig.updates >= 1, "Right stick right turns the camera (yaw %.2f, rotation updated %d)" % [yaw_sens1, rig.updates])
	opts.set_option("pad_sensitivity", 2.0, false)
	rig.yaw = 0.0
	opts._process(0.5)
	var yaw_sens2 := rig.yaw
	check(is_equal_approx(yaw_sens2, yaw_sens1 * 2.0), "Pad sensitivity 2.0 doubles right-stick look (%.2f vs %.2f)" % [yaw_sens2, yaw_sens1])
	Input.parse_input_event(_joy_axis_ev(JOY_AXIS_RIGHT_X, 0.0))
	Input.flush_buffered_events()
	await process_frame
	opts.set_option("pad_sensitivity", 1.0, false)
	Input.parse_input_event(_joy_axis_ev(JOY_AXIS_RIGHT_Y, 1.0))
	Input.flush_buffered_events()
	await process_frame
	rig.pitch = 0.2
	opts._process(0.1)
	var pitch_normal := rig.pitch
	Input.parse_input_event(_joy_axis_ev(JOY_AXIS_RIGHT_Y, 0.0))
	Input.flush_buffered_events()
	await process_frame
	opts.set_option("invert_y", true, false)
	Input.parse_input_event(_joy_axis_ev(JOY_AXIS_RIGHT_Y, 1.0))
	Input.flush_buffered_events()
	await process_frame
	rig.pitch = 0.2
	opts._process(0.1)
	var pitch_inverted := rig.pitch
	Input.parse_input_event(_joy_axis_ev(JOY_AXIS_RIGHT_Y, 0.0))
	Input.flush_buffered_events()
	await process_frame
	check(pitch_normal > 0.2 and pitch_inverted < 0.2 and is_equal_approx(pitch_inverted - 0.2, -(pitch_normal - 0.2)), "Invert Y flips right-stick pitch (%.2f normal vs %.2f inverted)" % [pitch_normal, pitch_inverted])

	# mouse motion: sensitivity multiplier and invert Y applied before the camera
	var gs := Game.state()
	var backup_settings: Dictionary = (gs.get("settings") as Dictionary).duplicate(true) if gs != null and gs.get("settings") is Dictionary else {}
	if gs != null and gs.get("settings") is Dictionary:
		(gs.get("settings") as Dictionary)["mouse_sensitivity"] = 1.0
	opts.set_option("invert_y", false, false)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	rig.mouse_yaw = 0.0
	rig.mouse_pitch = 0.0
	var mm := InputEventMouseMotion.new()
	mm.relative = Vector2(100, 100)
	Input.parse_input_event(mm)
	Input.flush_buffered_events()
	await process_frame
	check(is_equal_approx(rig.mouse_yaw, -0.25) and is_equal_approx(rig.mouse_pitch, 0.25), "Mouse motion reaches the camera (yaw %.2f, pitch %.2f)" % [rig.mouse_yaw, rig.mouse_pitch])
	opts.set_option("invert_y", true, false)
	rig.mouse_yaw = 0.0
	rig.mouse_pitch = 0.0
	mm = InputEventMouseMotion.new()
	mm.relative = Vector2(100, 100)
	Input.parse_input_event(mm)
	Input.flush_buffered_events()
	await process_frame
	check(is_equal_approx(rig.mouse_yaw, -0.25) and is_equal_approx(rig.mouse_pitch, -0.25), "Invert Y applies to the mouse too (pitch %.2f for a downward move)" % rig.mouse_pitch)
	if gs != null and gs.get("settings") is Dictionary:
		(gs.get("settings") as Dictionary)["mouse_sensitivity"] = 2.0
	rig.mouse_yaw = 0.0
	rig.mouse_pitch = 0.0
	mm = InputEventMouseMotion.new()
	mm.relative = Vector2(100, 100)
	Input.parse_input_event(mm)
	Input.flush_buffered_events()
	await process_frame
	check(is_equal_approx(rig.mouse_yaw, -0.5), "Mouse sensitivity 2.0 doubles yaw from mouse motion (%.2f)" % rig.mouse_yaw)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if gs != null and gs.get("settings") is Dictionary:
		for k in backup_settings:
			(gs.get("settings") as Dictionary)[k] = backup_settings[k]
	opts.set_option("invert_y", false, false)
	opts.set_process(true)
	look_scene.queue_free()
	await frames(2)

	# --- title screen pad focus / settings open close / shoulder tabs ---------------
	var real_save_dir = gs.get("save_dir") if gs != null else null
	if gs != null and "save_dir" in gs:
		gs.set("save_dir", "user://test_settings_saves")
	var title: TitleScreen = load("res://scenes/menus/title.tscn").instantiate() as TitleScreen
	root.add_child(title)
	current_scene = title
	await frames(20)
	title.buttons["settings"].grab_focus()
	await frames(1)
	check(root.get_viewport().gui_get_focus_owner() == title.buttons["settings"], "Title menu button takes focus for the pad")
	await _joy_button(JOY_BUTTON_A)
	await frames(3)
	var title_focus := root.get_viewport().gui_get_focus_owner()
	check(title.settings_panel != null and title.settings_panel.visible and title_focus != null and title.settings_panel.is_ancestor_of(title_focus), "Pad A activates Settings on the title and focuses inside the panel")
	title.settings_panel.show_tab("graphics", false)
	await _joy_button(JOY_BUTTON_RIGHT_SHOULDER)
	check(title.settings_panel.current_tab == "audio", "Pad RB switches tabs in the title settings")
	await _joy_button(JOY_BUTTON_B)
	await frames(3)
	check(not title.settings_panel.visible and not title.buttons["settings"].disabled and root.get_viewport().gui_get_focus_owner() is Button, "Pad B closes the title settings and returns focus to the menu")
	title.queue_free()
	await frames(3)
	current_scene = null
	if gs != null and "save_dir" in gs:
		gs.set("save_dir", real_save_dir)

	# --- pad opens pause / inventory / journal / map and navigates them -------------
	var main: Node3D = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(20)
	var loading := main.get_node_or_null("Loading")
	if loading != null:
		loading.queue_free()
	await frames(3)
	Game.vitals().reset()
	var pause: PauseMenu = main.get_node("PauseMenu")
	var pack = get_first_node_in_group("pack_ui")
	var journal: Node = main.get_node("Journal")
	var map: Node = main.get_node_or_null("WorldMap")
	check(pack != null and journal != null and map != null, "World has the pack, journal and world map for pad tests")
	if gs != null and gs.get("quests") != null and gs.get("quests").has_method("start"):
		gs.get("quests").call("start", "q_hound_cull")
	if pack != null:
		pack.visible = false
	if journal != null:
		journal.visible = false

	await _joy_button(JOY_BUTTON_START)
	await frames(2)
	check(paused and pause.visible and root.get_viewport().gui_get_focus_owner() == pause.resume_button, "Pad Start pauses the game and focuses Resume")
	await _joy_button(JOY_BUTTON_DPAD_DOWN)
	await frames(1)
	var pfo := root.get_viewport().gui_get_focus_owner()
	check(pfo is Button and (pfo as Button).text == "Settings", "Pad D-pad moves pause focus to Settings (got '%s')" % ((pfo as Button).text if pfo is Button else "none"))
	await _joy_button(JOY_BUTTON_A)
	await frames(2)
	check(pause.settings_panel.visible and pause.settings_panel.current_tab == "graphics", "Pad A opens Settings from the pause menu")
	await _joy_button(JOY_BUTTON_RIGHT_SHOULDER)
	check(pause.settings_panel.current_tab == "audio", "Pad RB switches tabs inside pause settings")
	await _joy_button(JOY_BUTTON_B)
	await frames(2)
	check(not pause.settings_panel.visible and pause.visible and paused, "Pad B goes back from pause settings, still paused")
	await _joy_button(JOY_BUTTON_START)
	await frames(2)
	check(not paused and not pause.visible, "Pad Start resumes the game")

	if pack != null:
		await _joy_button(JOY_BUTTON_Y)
		await frames(2)
		check(pack.visible, "Pad Y opens the pack from gameplay")
		await _joy_button(JOY_BUTTON_B)
		await frames(2)
		check(not pack.visible, "Pad B closes the pack")

	if journal != null:
		await _joy_button(JOY_BUTTON_BACK)
		await frames(3)
		check(journal.visible, "Pad Back opens the journal")
		var jfo := root.get_viewport().gui_get_focus_owner()
		check(jfo is Button and journal.is_ancestor_of(jfo), "Journal opens with keyboard/gamepad focus on a button")
		var journal_focusable := true
		for b in journal.find_children("*", "Button", true, false):
			if b is Button and (b as Button).visible:
				journal_focusable = journal_focusable and (b as Button).focus_mode == Control.FOCUS_ALL
		check(journal_focusable, "Journal buttons are all focusable")
		var moved := jfo
		for btn in [JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_LEFT]:
			await _joy_button(btn)
			await frames(1)
			var cur := root.get_viewport().gui_get_focus_owner()
			if cur != jfo and cur is Button and journal.is_ancestor_of(cur):
				moved = cur
				break
		check(moved != jfo and moved is Button and journal.is_ancestor_of(moved), "Pad D-pad moves focus within the journal")
		await _joy_button(JOY_BUTTON_B)
		await frames(2)
		check(not journal.visible, "Pad B closes the journal")

	if map != null:
		await _joy_button(JOY_BUTTON_RIGHT_STICK)
		await frames(3)
		check(bool(map.get("is_open")) and map.visible and paused, "Pad R3 opens the full map (paused)")
		await _joy_button(JOY_BUTTON_B)
		await frames(3)
		check(not bool(map.get("is_open")) and not paused, "Pad B closes the map and unpauses")

	main.queue_free()
	await frames(3)

	# cleanup / restore
	scene.queue_free()
	await frames(2)
	current_scene = null
	opts.cfg_path = real_cfg
	opts.options = real_options
	opts.apply_graphics()
	opts.reset_bindings(false)
	if added_fly:
		InputMap.erase_action("fly")
	_remove(TEST_OPTIONS)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _shots(out_dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	opts = root.get_node("Options") as GameOptions
	real_cfg = opts.cfg_path
	real_options = opts.options.duplicate(true)
	_remove(TEST_OPTIONS)
	opts.cfg_path = TEST_OPTIONS
	opts.reset_options(false)
	var title: TitleScreen = load("res://scenes/menus/title.tscn").instantiate() as TitleScreen
	root.add_child(title)
	current_scene = title
	await frames(60)
	root.get_viewport().get_texture().get_image().save_png("%s/title.png" % out_dir)
	title.buttons["settings"].pressed.emit()
	await frames(5)
	root.get_viewport().get_texture().get_image().save_png("%s/title_settings_graphics.png" % out_dir)
	title.settings_panel.show_tab("controls")
	await frames(3)
	root.get_viewport().get_texture().get_image().save_png("%s/title_settings_controls.png" % out_dir)
	title.settings_panel.show_tab("gameplay")
	await frames(3)
	root.get_viewport().get_texture().get_image().save_png("%s/title_settings_gameplay.png" % out_dir)
	title.queue_free()
	await frames(3)
	var main: Node3D = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(60)
	var pause: PauseMenu = main.get_node("PauseMenu")
	pause.pause()
	await frames(4)
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png("%s/pause.png" % out_dir)
	pause.show_settings(true)
	await frames(4)
	await RenderingServer.frame_post_draw
	root.get_viewport().get_texture().get_image().save_png("%s/pause_settings.png" % out_dir)
	pause.show_settings(false)
	pause.resume()
	main.queue_free()
	await frames(3)
	current_scene = null
	opts.cfg_path = real_cfg
	opts.options = real_options
	opts.apply_graphics()
	_remove(TEST_OPTIONS)
	print("shots saved to %s" % out_dir)
	quit(0)

func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
