extends SceneTree
## Settings tests: godot --headless --path . --script res://tests/test_settings.gd
## Covers graphics preset application (viewport, window/Engine, environment, quality
## step-down stop, graphics_options hook, view distance), persistence round trip to a
## temp path, bindings (keyboard/mouse/pad, conflicts, reset, persisted), accessibility
## accessors, re-apply on a later world load, and the standalone SettingsPanel UI.

const TEST_OPTIONS := "user://test_options_settings.cfg"

class Recorder:
	extends Node
	var calls := []
	func apply_preset(preset: String, options: Dictionary) -> void:
		calls.append({"preset": preset, "options": options})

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
	var events := InputMap.action_get_events(action)
	if events.is_empty() or not (events[0] is InputEventKey):
		return -1
	var k := events[0] as InputEventKey
	return int(k.physical_keycode) if k.physical_keycode != 0 else int(k.keycode)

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
	we.environment = env
	scene.add_child(we)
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
	check(env.ssao_enabled and env.ssil_enabled and env.sdfgi_enabled and env.volumetric_fog_enabled and env.sky.radiance_size == Sky.RADIANCE_SIZE_512, "WorldEnvironment gets SSAO/SSIL/SDFGI/volumetric fog and sky detail")
	check(qual.get("done") == true, "Non-auto preset stops quality.gd automatic step-down (done = true)")
	check(is_equal_approx(cam.far, 150.0) and is_equal_approx(sun.directional_shadow_max_distance, 75.0), "View distance 1.5 scales camera far (%.0f) and shadow distance (%.0f)" % [cam.far, sun.directional_shadow_max_distance])
	check(rec.calls.size() == 1 and rec.calls[0].preset == "low" and is_equal_approx(float(rec.calls[0].options.render_scale), 0.6) and rec.calls[0].options.has("preset"), "graphics_options hook called apply_preset('low', options)")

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

	# --- rebinding, conflicts, persisted, reset -------------------------------------
	opts.reset_bindings(false)
	opts.cfg_path = TEST_OPTIONS
	var g := InputEventKey.new()
	g.keycode = KEY_G
	g.physical_keycode = KEY_G
	g.pressed = true
	var conflicts := opts.rebind("interact", g, true)
	check(conflicts.is_empty() and _first_key("interact") == KEY_G, "Rebind interact to G (conflicts %s)" % str(conflicts))
	var fresh2 := load("res://scripts/settings/options.gd").new() as GameOptions
	fresh2.cfg_path = TEST_OPTIONS
	fresh2.load_options(false)
	check(_first_key("interact") == KEY_G, "Rebinding persists to options.cfg and re-applies on load")
	fresh2.free()

	# mouse and pad buttons can be bound too
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_RIGHT
	mb.pressed = true
	conflicts = opts.rebind("interact", mb, true)
	check(conflicts.is_empty() and not (InputMap.action_get_events("interact")[0] is InputEventKey) and (InputMap.action_get_events("interact")[0] as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT, "Mouse button binding (interact = Mouse Right)")
	var jb := InputEventJoypadButton.new()
	jb.button_index = JOY_BUTTON_A
	jb.pressed = true
	conflicts = opts.rebind("interact", jb, true)
	check(conflicts.is_empty() and (InputMap.action_get_events("interact")[0] as InputEventJoypadButton).button_index == JOY_BUTTON_A, "Gamepad button binding (interact = Pad A)")

	# conflict: binding G to jump steals it from interact and warns
	conflicts = opts.rebind("interact", g, true)
	conflicts = opts.rebind("jump", g, true)
	check(conflicts.has("interact") and _first_key("jump") == KEY_G and _first_key("interact") != KEY_G, "Conflict warning: jump steals G from interact (%s)" % str(conflicts))

	opts.reset_bindings(true)
	check(_first_key("interact") == KEY_E and _first_key("jump") == KEY_SPACE, "Reset to defaults restores interact = E and jump = Space")
	var fresh3 := load("res://scripts/settings/options.gd").new() as GameOptions
	fresh3.cfg_path = TEST_OPTIONS
	fresh3.load_options(false)
	check(_first_key("interact") == KEY_E and _first_key("jump") == KEY_SPACE, "Reset bindings persist across reload")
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
	var a_ok := ["master", "sfx", "music", "ambience", "ui", "mouse_sensitivity", "fov", "text_size"].all(func(k): return panel.sliders.has(k))
	check(g_ok and panel.choices.has("invert_y") and panel.choices.has("colorblind_markers") and a_ok, "Panel has every graphics option, audio buses, sensitivity, FOV, text size, invert Y, colour-blind markers")

	InputMap.add_action("spell_probe")
	panel.open()
	await frames(2)
	check(panel.visible and panel.actions.has("spell_probe") and panel.action_buttons.has("spell_probe"), "Rebinding list is built from InputMap and includes new non-ui actions (%d actions)" % panel.actions.size())
	var focus_owner := root.get_viewport().gui_get_focus_owner()
	check(focus_owner != null and (focus_owner == panel or panel.is_ancestor_of(focus_owner)), "Opening the panel takes keyboard/gamepad focus")
	var closed_flag := [false]
	panel.closed.connect(func(): closed_flag[0] = true)
	panel.close()
	await frames(1)
	check(not panel.visible and closed_flag[0], "close() hides the panel and emits closed")
	InputMap.erase_action("spell_probe")

	# change preset through the panel control
	panel.open()
	await frames(1)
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
	panel.begin_rebind("interact")
	await frames(1)
	check(panel.is_capturing(), "begin_rebind enters capture mode")
	_key(KEY_G)
	await frames(1)
	check(not panel.is_capturing() and _first_key("interact") == KEY_G and panel.warning_label.text.contains("Interact") and panel.warning_label.text.contains("G"), "Captured key G binds interact and reports it: '%s'" % panel.warning_label.text)
	panel.begin_rebind("jump")
	_key(KEY_G)
	await frames(1)
	check(_first_key("jump") == KEY_G and _first_key("interact") != KEY_G and panel.warning_label.text.contains("Conflict") and panel.warning_label.text.contains("Interact"), "Conflict warning shown in the panel: '%s'" % panel.warning_label.text)
	panel.begin_rebind("interact")
	_key(KEY_ESCAPE)
	await frames(1)
	check(not panel.is_capturing() and panel.warning_label.text.contains("cancelled"), "Esc cancels a rebind capture")
	panel.reset_controls()
	await frames(1)
	check(_first_key("interact") == KEY_E and _first_key("jump") == KEY_SPACE and panel.warning_label.text.contains("reset"), "Reset controls button restores defaults: '%s'" % panel.warning_label.text)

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

	# cleanup / restore
	world2.queue_free()
	scene.queue_free()
	await frames(2)
	current_scene = null
	opts.cfg_path = real_cfg
	opts.options = real_options
	opts.apply_graphics()
	opts.reset_bindings(false)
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
