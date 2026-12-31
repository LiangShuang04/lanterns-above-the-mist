class_name PhotoMode
extends Node
## Photo mode (F1): a free camera for framing shots of the peaks. It pauses the world, hides
## every HUD CanvasLayer, flies with WASD (Q up / E down, Shift fast, clamped to the map),
## looks by dragging the mouse, and controls the hour (DayNight.set_hour), field of view,
## depth of field (CameraAttributesPractical) and a few colour filters. Enter keeps a PNG in
## user://photos/ with a toast. Esc or F1 restores EVERYTHING exactly: camera, pause state,
## hour, mouse mode, HUD visibility and the environment. Never opens external programs.

const MAP_LIMIT := 60.0          # the play area is ±64 m, the walls stand at ±60.5
const MIN_HEIGHT := 0.4
const MAX_HEIGHT := 60.0
const SPEED := 8.0               # metres per second
const FAST_MULT := 3.0
const MOUSE_SENS := 0.0025       # radians per pixel; the settings sensitivity is applied
                                 # upstream by the Options autoload, so not repeated here
const PITCH_LIMIT := deg_to_rad(89.0)
const PHOTO_DIR := "user://photos"
const FILTER_NAMES := ["none", "vivid", "noir", "faded"]
## The adjustment_* values are multiplicative post-process dials with 1.0 neutral (Godot's
## defaults for this world: brightness 1.0, contrast 1.06, saturation 0.78, enabled).
const FILTERS := {
	"vivid": {"adjustment_brightness": 1.05, "adjustment_contrast": 1.12, "adjustment_saturation": 1.3},
	"noir": {"adjustment_brightness": 0.95, "adjustment_contrast": 1.3, "adjustment_saturation": 0.0},
	"faded": {"adjustment_brightness": 1.12, "adjustment_contrast": 0.85, "adjustment_saturation": 0.65},
}

var active := false
var last_toast := ""

var _world: Node
var _env: Environment
var _cam: Camera3D
var _attrs: CameraAttributesPractical
var _ui: CanvasLayer
var _toast: Label
var _hour_label: Label
var _yaw := 0.0
var _pitch := 0.0
var _dragging := false
var _toast_tween: Tween

# everything open() touches, restored exactly by close()
var _paused_before := false
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _hour_before := 16.5
var _canvases: Array = []        # [CanvasLayer, visible]
var _old_cam: Camera3D
var _old_cam_current := true
var _adj := {}                   # original environment adjustment_* values

static func install(world: Node3D) -> Node:
	var p := PhotoMode.new()
	p.name = "PhotoMode"
	world.add_child(p)
	return p

func _ready() -> void:
	add_to_group("photo_mode")
	process_mode = Node.PROCESS_MODE_ALWAYS

func toggle() -> void:
	if active:
		close()
	else:
		open()

func open() -> void:
	if active:
		return
	var tree := get_tree()
	if tree == null or tree.paused:
		return
	if Game.vitals() != null and Game.vitals().dead:
		return
	if UiScreen.any_open(tree, null):
		return
	_world = get_parent()
	if _world == null:
		return
	_paused_before = tree.paused
	_mouse_before = Input.mouse_mode
	_hour_before = _hour()
	_capture_environment()
	_capture_cameras(tree)
	_hide_canvases()
	_build_camera()
	_build_ui()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	tree.paused = true
	active = true
	Game.sfx("ui_open")

func close() -> void:
	if not active:
		return
	active = false
	_dragging = false
	var tree := get_tree()
	if tree != null:
		tree.paused = _paused_before
	Input.mouse_mode = _mouse_before
	set_hour(_hour_before)
	set_filter("none")
	for e in _canvases:
		var n: Node = e[0]
		if is_instance_valid(n):
			n.visible = bool(e[1])
	_canvases.clear()
	if _old_cam != null and is_instance_valid(_old_cam):
		_old_cam.current = _old_cam_current
		_old_cam.make_current()
	if _cam != null and is_instance_valid(_cam):
		_cam.current = false
		_cam.queue_free()
	_cam = null
	_attrs = null
	if _ui != null and is_instance_valid(_ui):
		_ui.queue_free()
	_ui = null
	_toast = null
	Game.sfx("ui_close")

# --- the free camera ----------------------------------------------------------------------

func _capture_cameras(_tree: SceneTree) -> void:
	_old_cam = null
	_old_cam_current = true
	var vp := get_viewport()
	if vp != null:
		_old_cam = vp.get_camera_3d()
	if _old_cam != null:
		_old_cam_current = _old_cam.current
		var f := -_old_cam.global_basis.z
		_yaw = atan2(-f.x, -f.z)
		_pitch = asin(clampf(-f.y, -1.0, 1.0))

func _build_camera() -> void:
	_cam = Camera3D.new()
	_cam.name = "PhotoCamera"
	_cam.top_level = true
	_cam.near = 0.05
	_cam.fov = _old_cam.fov if _old_cam != null else 50.0
	_attrs = CameraAttributesPractical.new()
	_attrs.dof_blur_near_enabled = true
	_attrs.dof_blur_near_distance = 3.0
	_attrs.dof_blur_near_transition = 1.0
	_attrs.dof_blur_far_enabled = true
	_attrs.dof_blur_far_distance = 24.0
	_attrs.dof_blur_far_transition = 5.0
	_attrs.dof_blur_amount = 0.1
	_cam.attributes = _attrs
	_world.add_child(_cam)
	if _old_cam != null and is_instance_valid(_old_cam):
		_cam.global_position = _old_cam.global_position
	else:
		_cam.global_position = _world.global_position + Vector3(0.0, 4.0, 10.0)
	_apply_look_rotation()
	_cam.current = true
	_cam.make_current()

func _apply_look_rotation() -> void:
	if _cam != null and is_instance_valid(_cam):
		_cam.global_basis = Basis(Vector3.UP, _yaw) * Basis(Vector3.RIGHT, -_pitch)

func _clamp_camera() -> void:
	if _cam == null or not is_instance_valid(_cam):
		return
	var p := _cam.global_position
	_cam.global_position = Vector3(
		clampf(p.x, -MAP_LIMIT, MAP_LIMIT),
		clampf(p.y, MIN_HEIGHT, MAX_HEIGHT),
		clampf(p.z, -MAP_LIMIT, MAP_LIMIT))

func _process(delta: float) -> void:
	if not active or _cam == null or not is_instance_valid(_cam):
		return
	var dir := Vector3.ZERO
	var basis := _cam.global_basis
	if Input.is_action_pressed("move_forward"):
		dir -= basis.z
	if Input.is_action_pressed("move_back"):
		dir += basis.z
	if Input.is_action_pressed("move_left"):
		dir -= basis.x
	if Input.is_action_pressed("move_right"):
		dir += basis.x
	if Input.is_key_pressed(KEY_Q):
		dir += Vector3.UP
	if Input.is_key_pressed(KEY_E):
		dir -= Vector3.UP
	if dir.length_squared() > 0.0:
		var speed := SPEED * (FAST_MULT if Input.is_action_pressed("sprint") else 1.0)
		_cam.global_position += dir.normalized() * speed * delta
	_clamp_camera()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("photo_mode"):
		toggle()
		get_viewport().set_input_as_handled()
		return
	if not active:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		if k.keycode == KEY_ESCAPE:
			close()
			get_viewport().set_input_as_handled()
			return
		if k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
			save_photo()
			get_viewport().set_input_as_handled()
			return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
		if _dragging:
			get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseMotion and (Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or _dragging):
		var rel: Vector2 = event.relative
		_yaw -= rel.x * MOUSE_SENS
		_pitch = clampf(_pitch + rel.y * MOUSE_SENS, -PITCH_LIMIT, PITCH_LIMIT)
		_apply_look_rotation()
		get_viewport().set_input_as_handled()

# --- the controls -------------------------------------------------------------------------

func _hour() -> float:
	var dn := _day_night()
	if dn != null and "hour" in dn:
		return float(dn.get("hour"))
	return _hour_before

func _day_night() -> Node:
	if _world == null or not is_instance_valid(_world):
		return null
	return _world.get_node_or_null("DayNight")

func set_hour(h: float) -> void:
	var dn := _day_night()
	if dn != null and dn.has_method("set_hour"):
		dn.set_hour(h)
	if _hour_label != null and is_instance_valid(_hour_label):
		_hour_label.text = _hour_text(h)

func _hour_text(h: float) -> String:
	var total := int(round(fmod(h, 24.0) * 60.0))
	return "%02d:%02d" % [total / 60, total % 60]

func set_fov(v: float) -> void:
	if _cam != null and is_instance_valid(_cam):
		_cam.fov = clampf(v, 30.0, 110.0)

func set_focus(f: float) -> void:
	if _attrs == null:
		return
	_attrs.dof_blur_near_distance = maxf(0.5, f * 0.4)
	_attrs.dof_blur_far_distance = f * 2.0 + 4.0

func set_blur(a: float) -> void:
	if _attrs != null:
		_attrs.dof_blur_amount = clampf(a, 0.0, 1.0)

func set_filter(name: String) -> void:
	if not FILTER_NAMES.has(name):
		name = "none"
	if _env == null or not is_instance_valid(_env):
		return
	if name == "none":
		for key in _adj:
			_env.set(key, _adj[key])
		return
	_env.adjustment_enabled = true
	var spec: Dictionary = FILTERS[name]
	for key in spec:
		_env.set(key, spec[key])

func _capture_environment() -> void:
	_env = null
	var we := _world.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we != null:
		_env = we.environment
	_adj = {
		"adjustment_enabled": _env.adjustment_enabled if _env != null else false,
		"adjustment_brightness": _env.adjustment_brightness if _env != null else 0.0,
		"adjustment_contrast": _env.adjustment_contrast if _env != null else 1.0,
		"adjustment_saturation": _env.adjustment_saturation if _env != null else 1.0,
	}

func _hide_canvases() -> void:
	_canvases.clear()
	for n in _world.find_children("*", "CanvasLayer", true, false):
		_canvases.append([n, n.visible])
		n.visible = false

# --- saving -------------------------------------------------------------------------------

func save_photo() -> String:
	if not active or _ui == null or not is_instance_valid(_ui):
		return ""
	_ui.visible = false
	await get_tree().process_frame
	var img: Image = null
	var vp := get_viewport()
	if vp != null:
		var tex := vp.get_texture()
		if tex != null:
			img = tex.get_image()
	_ui.visible = true
	if img == null or img.is_empty():
		_show_toast("No image to keep in this renderer")
		return ""
	var da := DirAccess.open("user://")
	if da != null:
		da.make_dir_recursive("photos")
	var stamp := Time.get_datetime_string_from_system(false, true).replace(":", "-").replace(" ", "T")
	var path := "%s/photo_%s.png" % [PHOTO_DIR, stamp]
	var err: int = img.save_png(path)
	if err != OK:
		_show_toast("Could not write the photo")
		return ""
	Game.sfx("ui_click")
	_show_toast("A moment, kept · " + path)
	return path

func _show_toast(text: String) -> void:
	last_toast = text
	if _toast == null or not is_instance_valid(_toast):
		return
	_toast.text = text
	_toast.modulate.a = 1.0
	if _toast_tween != null:
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(1.8)
	_toast_tween.tween_property(_toast, "modulate:a", 0.0, 0.5)

# --- the on-screen panel -------------------------------------------------------------------

func _build_ui() -> void:
	_ui = CanvasLayer.new()
	_ui.name = "PhotoUI"
	_ui.layer = 30
	_ui.process_mode = Node.PROCESS_MODE_ALWAYS
	_ui.add_to_group("ui_screen")
	_world.add_child(_ui)
	var root := UiRoot.on(_ui)

	var help := UiTheme.label(root, 13, UiTheme.DIM)
	help.text = "Photo mode · WASD move · Q up / E down · Shift fast · drag the mouse to look · Enter save · Esc or F1 close"
	help.anchor_top = 1.0
	help.anchor_bottom = 1.0
	help.offset_left = 24.0
	help.offset_top = -34.0
	help.offset_right = 940.0
	help.offset_bottom = -12.0

	_toast = UiTheme.label(root, 16, UiTheme.WARM)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.anchor_right = 1.0
	_toast.anchor_top = 0.12
	_toast.anchor_bottom = 0.12
	_toast.modulate.a = 0.0

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiTheme.box(Color(0.06, 0.07, 0.065, 0.9), UiTheme.BORDER, 1, 14.0))
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 0.0
	panel.anchor_bottom = 1.0
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.offset_left = -320.0
	panel.offset_right = -16.0
	panel.offset_top = 60.0
	panel.offset_bottom = -60.0
	root.add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	panel.add_child(col)
	var title := UiTheme.label(col, 20, UiTheme.WARM)
	title.text = "Photo mode"

	var hour_row := _row(col, "Hour")
	var hour_slider := _slider(hour_row, 0.0, 24.0, 0.05, _hour())
	hour_slider.value_changed.connect(set_hour)
	_hour_label = UiTheme.label(hour_row, 13, UiTheme.TEXT)
	_hour_label.custom_minimum_size = Vector2(52, 0)
	_hour_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hour_label.text = _hour_text(_hour())

	var fov_row := _row(col, "Field of view")
	var fov_slider := _slider(fov_row, 30.0, 110.0, 1.0, _cam.fov if _cam != null else 50.0)
	fov_slider.value_changed.connect(set_fov)

	var focus_row := _row(col, "Focus")
	var focus_slider := _slider(focus_row, 1.0, 50.0, 0.5, 10.0)
	focus_slider.value_changed.connect(set_focus)
	set_focus(10.0)

	var blur_row := _row(col, "Blur")
	var blur_slider := _slider(blur_row, 0.0, 0.5, 0.01, 0.1)
	blur_slider.value_changed.connect(set_blur)

	var filter_row := _row(col, "Filter")
	var filter_btn := OptionButton.new()
	filter_btn.focus_mode = Control.FOCUS_NONE
	filter_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in FILTER_NAMES.size():
		filter_btn.add_item(str(FILTER_NAMES[i]).capitalize())
	filter_btn.item_selected.connect(func(i: int): set_filter(str(FILTER_NAMES[i])))
	filter_row.add_child(filter_btn)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	col.add_child(buttons)
	UiTheme.button(buttons, "Save photo", func(): save_photo(), Vector2(150, 32))
	UiTheme.button(buttons, "Close", func(): close(), Vector2(120, 32))

func _row(col: VBoxContainer, text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	col.add_child(row)
	var l := UiTheme.label(row, 13, UiTheme.DIM)
	l.custom_minimum_size = Vector2(92, 0)
	l.text = text
	return row

func _slider(row: HBoxContainer, lo: float, hi: float, step: float, value: float) -> HSlider:
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = clampf(value, lo, hi)
	s.focus_mode = Control.FOCUS_NONE
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(s)
	return s