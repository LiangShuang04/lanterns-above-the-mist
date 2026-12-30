class_name TitleScreen
extends Node3D
## The game's boot screen: a live diorama of misty peaks and an old sect gate behind the logo
## and menu. Continue (when a save exists), New Game (with overwrite confirm), Settings when
## scripts/settings/settings_panel.gd is present, Credits, Quit. Keyboard, mouse and gamepad
## work through Control focus and the ui_* actions. Starting a run goes through LoadingScreen.

const WORLD_SCENE := "res://scenes/main.tscn"
const SETTINGS_PANEL := "res://scripts/settings/settings_panel.gd"
const SMOKE_WORLD_ARG := "--smoke-world"
const SMOKE_WORLD_MARKER := "SMOKE_WORLD_READY"
const CREDITS := [
	["Godot Engine 4.8", "MIT License", "engine, Control focus, threaded loading"],
	["Terrain3D", "MIT License", "terrain system addon"],
	["godot_voxel (Zylann Voxel Tools)", "MIT License", "voxel addon"],
	["Effekseer for Godot 4", "MIT License", "particle effects addon"],
	["LimboAI", "MIT License", "behaviour trees addon"],
	["Poly Haven", "CC0 (public domain)", "scanned textures and HDRIs"],
	["Sculta", "MIT License", "3D model authoring scripts"],
	["This game", "Original work", "code, design, writing and in-engine key art"],
]

var ui_layer: CanvasLayer
var root: UiRoot
var logo: TitleLogo
var menu: VBoxContainer
var buttons := {}
var continue_button: Button
var load_button: Button
var settings_button: Button
var note: Label
var hint: Label
var save_slots: SaveSlots

var confirm_dim: ColorRect
var confirm_panel: PanelContainer
var confirm_cancel: Button
var confirm_start: Button

var credits_dim: ColorRect
var credits_panel: PanelContainer
var credits_back: Button

var settings_panel: Control
var loading: LoadingScreen

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var st := Game.state()
	if st:
		st.set("continue_on_start", false)
	_atmosphere()
	_build_ui()
	_build_confirm()
	_build_credits()
	_build_slots()
	_ensure_settings()
	_refresh()
	if OS.get_cmdline_user_args().has(SMOKE_WORLD_ARG):
		_smoke_world.call_deferred()
		return
	_focus_default.call_deferred()

## Export smoke mode (<app> ... -- --smoke-world): go straight to the loading screen and the
## main world without touching any save, then print SMOKE_WORLD_READY once the world is up.
func _smoke_world() -> void:
	var st := Game.state()
	if st:
		st.set("continue_on_start", false)
		st.set("autosave_enabled", false)
	var tree := get_tree()
	tree.current_scene = null  # keep this node alive to watch the load (change_scene frees the old scene)
	_start_loading()
	var world: Node = await _wait_for_world()
	if world == null:
		return
	for i in 5:
		await tree.process_frame
	print(SMOKE_WORLD_MARKER)
	queue_free()

func _wait_for_world() -> Node:
	var tree := get_tree()
	while is_inside_tree():
		await tree.process_frame
		var current := tree.current_scene
		if current != null and current != self and current.has_node("Player") and current.has_node("HUD"):
			return current
	return null

func _atmosphere() -> void:
	var env: Environment = get_node("WorldEnvironment").environment
	var sun: DirectionalLight3D = get_node("Sun")
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 0.42
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.06
	env.tonemap_agx_contrast = 1.3
	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 2.5
	env.ssao_power = 1.5
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.40, 0.56, 0.64)
	env.fog_light_energy = 0.85
	env.fog_density = 0.0085
	env.fog_aerial_perspective = 0.5
	env.fog_sky_affect = 0.35
	env.fog_sun_scatter = 0.38
	env.fog_height = 2.0
	env.fog_height_density = 0.045
	env.glow_enabled = true
	env.glow_hdr_threshold = 1.15
	env.glow_intensity = 0.36
	env.glow_bloom = 0.0
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.12
	env.adjustment_saturation = 1.08
	sun.rotation_degrees = Vector3(-12.0, -52.0, 0.0)
	sun.light_color = Color(1.0, 0.76, 0.44)
	sun.light_energy = 3.0
	sun.shadow_enabled = true
	sun.shadow_blur = 1.6
	sun.directional_shadow_max_distance = 45.0

func _build_ui() -> void:
	ui_layer = CanvasLayer.new()
	ui_layer.name = "TitleUI"
	ui_layer.layer = 5
	add_child(ui_layer)
	root = UiRoot.on(ui_layer)
	var shade := TextureRect.new()
	var grad := Gradient.new()
	grad.set_color(0, Color(0.015, 0.030, 0.038, 0.88))
	grad.set_color(1, Color(0.015, 0.030, 0.038, 0.0))
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.width = 512
	gt.height = 8
	gt.fill_from = Vector2(0.0, 0.5)
	gt.fill_to = Vector2(1.0, 0.5)
	shade.texture = gt
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.position = Vector2.ZERO
	shade.size = Vector2(820, 720)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(shade)
	logo = TitleLogo.new()
	logo.name = "Logo"
	logo.position = Vector2(58, 40)
	logo.size = Vector2(650, 320)
	root.add_child(logo)
	menu = VBoxContainer.new()
	menu.name = "Menu"
	menu.position = Vector2(82, 392)
	menu.add_theme_constant_override("separation", 6)
	root.add_child(menu)
	continue_button = _menu_button("Continue", _on_continue)
	buttons["continue"] = continue_button
	buttons["new"] = _menu_button("New Game", _on_new_game)
	load_button = _menu_button("Load Game", _on_load_game)
	buttons["load"] = load_button
	settings_button = _menu_button("Settings", _on_settings)
	buttons["settings"] = settings_button
	buttons["credits"] = _menu_button("Credits", _open_credits)
	buttons["quit"] = _menu_button("Quit", _on_quit)
	note = UiTheme.label(root, 14, UiTheme.WARM)
	note.position = Vector2(84, 660)
	note.visible = false
	hint = UiTheme.label(root, 12, UiTheme.DIM)
	hint.position = Vector2(84, 684)
	hint.text = "Arrows / D-pad to choose  ·  Enter / A to confirm"

func _menu_button(label: String, action: Callable, width := 300.0, height := 38.0) -> Button:
	var b := UiTheme.button(menu, label, action, Vector2(width, height))
	b.focus_mode = Control.FOCUS_ALL
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_font_size_override("font_size", 18)
	var focus := UiTheme.box(Color(0, 0, 0, 0), UiTheme.WARM, 2, 6.0)
	focus.draw_center = false
	focus.content_margin_left = 12
	focus.content_margin_right = 12
	b.add_theme_stylebox_override("focus", focus)
	b.mouse_entered.connect(func():
		if not b.disabled and b.focus_mode != Control.FOCUS_NONE:
			b.grab_focus()
	)
	return b

func _dialog_button(parent: Node, label: String, action: Callable, width := 160.0) -> Button:
	var b := UiTheme.button(parent, label, action, Vector2(width, 38))
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_font_size_override("font_size", 16)
	var focus := UiTheme.box(Color(0, 0, 0, 0), UiTheme.WARM, 2, 6.0)
	focus.draw_center = false
	b.add_theme_stylebox_override("focus", focus)
	b.mouse_entered.connect(func(): b.grab_focus())
	return b

func _build_confirm() -> void:
	confirm_dim = ColorRect.new()
	confirm_dim.color = Color(0.015, 0.025, 0.022, 0.62)
	confirm_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	confirm_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	confirm_dim.visible = false
	root.add_child(confirm_dim)
	confirm_panel = PanelContainer.new()
	confirm_panel.set_anchors_preset(Control.PRESET_CENTER)
	confirm_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	confirm_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	confirm_panel.custom_minimum_size = Vector2(440, 0)
	root.add_child(confirm_panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	confirm_panel.add_child(col)
	var title := UiTheme.label(col, 24, UiTheme.WARM)
	title.text = "Start a new game?"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var body := UiTheme.label(col, 15)
	body.text = "Your current journey will be overwritten. The path begins again."
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.custom_minimum_size = Vector2(380, 40)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 12)
	col.add_child(row)
	confirm_cancel = _dialog_button(row, "Cancel", _close_confirm)
	confirm_start = _dialog_button(row, "Start New", start_new_game)
	confirm_start.add_theme_color_override("font_color", Color(1.0, 0.86, 0.68))
	confirm_panel.visible = false

func _build_credits() -> void:
	credits_dim = ColorRect.new()
	credits_dim.color = Color(0.015, 0.025, 0.022, 0.68)
	credits_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	credits_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	credits_dim.visible = false
	root.add_child(credits_dim)
	credits_panel = PanelContainer.new()
	credits_panel.set_anchors_preset(Control.PRESET_CENTER)
	credits_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	credits_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	credits_panel.custom_minimum_size = Vector2(650, 0)
	credits_panel.visible = false
	root.add_child(credits_panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	credits_panel.add_child(col)
	var title := UiTheme.label(col, 26, UiTheme.WARM)
	title.text = "Credits"
	var sub := UiTheme.label(col, 13, UiTheme.DIM)
	sub.text = "Third-party pieces in this build, and their licences"
	var rule := ColorRect.new()
	rule.color = UiTheme.BORDER
	rule.custom_minimum_size = Vector2(0, 1)
	col.add_child(rule)
	for e in CREDITS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 14)
		col.add_child(row)
		var name_col := VBoxContainer.new()
		name_col.custom_minimum_size.x = 330
		name_col.add_theme_constant_override("separation", 0)
		row.add_child(name_col)
		var n := UiTheme.label(name_col, 15)
		n.text = e[0]
		var d := UiTheme.label(name_col, 12, UiTheme.DIM)
		d.text = e[2]
		var lic := UiTheme.label(row, 14, UiTheme.WARM)
		lic.text = e[1]
		lic.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lic.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		lic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var foot := HBoxContainer.new()
	foot.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_child(foot)
	credits_back = _dialog_button(foot, "Back", _close_credits)
	credits_back.name = "CreditsBack"

func _build_slots() -> void:
	save_slots = SaveSlots.new()
	save_slots.name = "SaveSlots"
	save_slots.visible = false
	root.add_child(save_slots)
	save_slots.slot_chosen.connect(_on_slot_chosen)
	save_slots.slot_deleted.connect(func(_slot): _refresh())
	save_slots.closed.connect(_on_slots_closed)

func _ensure_settings() -> void:
	settings_panel = null
	if not ResourceLoader.exists(SETTINGS_PANEL):
		settings_button.visible = false
		return
	var sc := load(SETTINGS_PANEL) as Script
	if sc == null:
		settings_button.visible = false
		return
	settings_panel = sc.new() as Control
	if settings_panel == null:
		settings_button.visible = false
		return
	settings_panel.name = "SettingsPanel"
	settings_panel.visible = false
	root.add_child(settings_panel)
	if settings_panel.has_signal("closed"):
		settings_panel.connect("closed", _close_settings)

func _has_save() -> bool:
	var st := Game.state()
	if st == null:
		return false
	if st.has_method("any_save"):
		return bool(st.call("any_save"))
	return st.has_method("has_save") and bool(st.call("has_save", "auto"))

func _newest_save() -> String:
	var st := Game.state()
	if st == null:
		return ""
	if st.has_method("newest_slot"):
		return str(st.call("newest_slot"))
	if st.has_method("has_save") and bool(st.call("has_save", "auto")):
		return "auto"
	return ""

func _refresh() -> void:
	var any := _has_save()
	continue_button.visible = _newest_save() != ""
	load_button.visible = any
	if not buttons.is_empty():
		_focus_default()

func _focus_default() -> void:
	if loading != null or confirm_panel.visible or credits_panel.visible:
		return
	if save_slots != null and save_slots.visible:
		return
	if settings_panel != null and settings_panel.visible:
		return
	var target: Button = continue_button if continue_button.visible else buttons["new"]
	if is_instance_valid(target) and target.visible and not target.disabled:
		target.grab_focus()

func _menu_locked(locked: bool) -> void:
	for b in buttons.values():
		(b as Button).disabled = locked

func _say(text: String) -> void:
	note.text = text
	note.visible = text != ""

func _on_continue() -> void:
	var st := Game.state()
	if st == null or not st.has_method("load_game"):
		return
	var slot := _newest_save()
	if slot == "":
		_say("No save to continue.")
		_refresh()
		return
	if bool(st.call("load_game", slot)):
		_start_loading()
	else:
		_say("That save could not be read.")
		_refresh()

func _on_load_game() -> void:
	if loading != null or save_slots == null:
		return
	_say("")
	_menu_locked(true)
	save_slots.open("load")

func _on_slot_chosen(slot: String, mode: String) -> void:
	if mode != "load":
		return
	var st := Game.state()
	if st == null or not st.has_method("load_game"):
		return
	if bool(st.call("load_game", slot)):
		if save_slots != null:
			save_slots.visible = false
		_start_loading()
	elif save_slots != null:
		save_slots.show_error("That save could not be read.")

func _on_slots_closed() -> void:
	_menu_locked(false)
	if save_slots != null:
		save_slots.visible = false
	_refresh()

func _on_new_game() -> void:
	if _has_save():
		_show_confirm()
	else:
		start_new_game()

func _show_confirm() -> void:
	_show_confirm_ui()
	confirm_start.grab_focus()

func _show_confirm_ui() -> void:
	_say("")
	_menu_locked(true)
	confirm_dim.visible = true
	confirm_panel.visible = true

func _close_confirm() -> void:
	confirm_dim.visible = false
	confirm_panel.visible = false
	_menu_locked(false)
	_focus_default()

func start_new_game() -> void:
	confirm_dim.visible = false
	confirm_panel.visible = false
	var st := Game.state()
	if st:
		if st.has_method("reset_progress"):
			st.call("reset_progress")
		if st.has_method("save_path"):
			var path := str(st.call("save_path", "auto"))
			if path != "" and FileAccess.file_exists(path):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		st.set("continue_on_start", false)
	Game.inventory().clear()
	Game.vitals().reset()
	_start_loading()

func _on_quit() -> void:
	get_tree().quit()

func _open_credits() -> void:
	_say("")
	menu.visible = false
	credits_dim.visible = true
	credits_panel.visible = true
	credits_back.grab_focus()

func _close_credits() -> void:
	credits_dim.visible = false
	credits_panel.visible = false
	menu.visible = true
	_focus_default.call_deferred()

func _on_settings() -> void:
	if settings_panel == null:
		return
	_say("")
	_menu_locked(true)
	if settings_panel.size == Vector2.ZERO:
		settings_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	settings_panel.visible = true
	if settings_panel.has_method("open"):
		settings_panel.call("open")

func _close_settings() -> void:
	if settings_panel:
		settings_panel.visible = false
	_menu_locked(false)
	_focus_default.call_deferred()

func _start_loading() -> void:
	if loading != null:
		return
	for b in buttons.values():
		(b as Button).disabled = true
	_say("")
	loading = LoadingScreen.new()
	loading.name = "LoadingScreen"
	add_child(loading)
	root.visible = false
	loading.begin(WORLD_SCENE)

func _input(event: InputEvent) -> void:
	if loading != null:
		return
	if save_slots != null and save_slots.visible:
		return
	if settings_panel != null and settings_panel.visible and settings_panel.has_method("is_capturing") and settings_panel.call("is_capturing"):
		return
	if not event.is_action_pressed("ui_cancel"):
		return
	if settings_panel != null and settings_panel.visible:
		if settings_panel.has_method("close"):
			settings_panel.call("close")
		else:
			_close_settings()
		get_viewport().set_input_as_handled()
	elif confirm_panel.visible:
		_close_confirm()
		get_viewport().set_input_as_handled()
	elif credits_panel.visible:
		_close_credits()
		get_viewport().set_input_as_handled()
