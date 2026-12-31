class_name LoadingScreen
extends UiScreen
## Threaded world load over the live title diorama: requests main.tscn with
## ResourceLoader.load_threaded_request, shows the game title and a thin progress bar with a
## lore tip from data/ui_text.json loading_tips along the bottom, then swaps the scene.

const MIN_SHOW := 0.35

var scene_path := "res://scenes/main.tscn"
var heading: Label
var subtitle_label: Label
var art: TextureRect
var bar: ProgressBar
var status_label: Label
var tip_label: Label
var _requested := false
var _done := false
var _t := 0.0
var _progress := 0.0
var _sync := false

func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("ui_screen")
	_build_base(Color(0.015, 0.03, 0.038, 0.0))
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	art = TextureRect.new()
	art.name = "Backdrop"
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.32, 0.62, 1.0])
	grad.colors = PackedColorArray([Color(0.015, 0.03, 0.038, 0.72), Color(0.015, 0.03, 0.038, 0.0), Color(0.015, 0.03, 0.038, 0.05), Color(0.015, 0.03, 0.038, 0.9)])
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.width = 8
	gt.height = 256
	gt.fill_from = Vector2(0.0, 0.0)
	gt.fill_to = Vector2(0.0, 1.0)
	art.texture = gt
	art.stretch_mode = TextureRect.STRETCH_SCALE
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.set_anchors_preset(Control.PRESET_FULL_RECT)
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(art)
	heading = UiTheme.label(root, 46, Color(0.95, 0.86, 0.62))
	heading.position = Vector2(72, 52)
	heading.text = UiTheme.game_title()
	subtitle_label = UiTheme.label(root, 17, UiTheme.TEXT)
	subtitle_label.position = Vector2(76, 114)
	subtitle_label.text = UiTheme.game_subtitle()
	var rule := ColorRect.new()
	rule.color = Color(UiTheme.WARM, 0.6)
	rule.position = Vector2(76, 148)
	rule.size = Vector2(280, 2)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(rule)
	var col := VBoxContainer.new()
	col.name = "Bottom"
	col.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	col.grow_horizontal = Control.GROW_DIRECTION_BOTH
	col.grow_vertical = Control.GROW_DIRECTION_BEGIN
	col.offset_bottom = -44
	col.custom_minimum_size = Vector2(720, 0)
	col.add_theme_constant_override("separation", 10)
	root.add_child(col)
	bar = UiTheme.bar(col, UiTheme.WARM, Vector2(720, 5))
	bar.min_value = 0.0
	bar.max_value = 100.0
	bar.value = 0.0
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_label = UiTheme.label(col, 12, UiTheme.DIM)
	status_label.text = "LOADING"
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tip_label = UiTheme.label(col, 16, UiTheme.TEXT)
	tip_label.text = UiTheme.pick("loading_tips", "The path does not wait.")
	tip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tip_label.custom_minimum_size = Vector2(720, 44)

func begin(path := "res://scenes/main.tscn") -> void:
	scene_path = path
	# Scripted main loops (tests, tools, --fixed-fps) run frames without real-time pauses,
	# and threaded loading of scripts with preloaded shaders can fail there; load on the
	# main thread instead. The real game keeps the threaded load over the title diorama.
	if Engine.get_main_loop() != null and Engine.get_main_loop().get_script() != null:
		_sync = true
		_requested = true
		status_label.text = "LOADING"
		return
	var err := ResourceLoader.load_threaded_request(scene_path)
	if err != OK:
		_sync = true
		_requested = true
		return
	_requested = true

func _process(delta: float) -> void:
	if not _requested or _done:
		return
	_t += delta
	if _sync:
		if _t < MIN_SHOW:
			return
		_done = true
		bar.value = 100.0
		status_label.text = "LOADING  100%"
		_finish_sync()
		return
	var prog := []
	var state := ResourceLoader.load_threaded_get_status(scene_path, prog)
	if prog.size() > 0:
		_progress = clampf(float(prog[0]), 0.0, 1.0)
	bar.value = _progress * 100.0
	match state:
		ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			status_label.text = "LOADING  %d%%" % int(_progress * 100.0)
		ResourceLoader.THREAD_LOAD_LOADED:
			bar.value = 100.0
			status_label.text = "LOADING  100%"
			if _t < MIN_SHOW:
				return
			_done = true
			var packed := ResourceLoader.load_threaded_get(scene_path) as PackedScene
			if packed == null:
				status_label.text = "Could not load the world"
				return
			_swap_to(packed)
		_:
			# threaded load failed: retry once on the main thread so a missed worker
			# resource never strands the player on the title screen
			_done = true
			_finish_sync()

func _finish_sync() -> void:
	var packed := load(scene_path) as PackedScene
	if packed == null:
		status_label.text = "Could not load the world"
		return
	_swap_to(packed)

func _swap_to(packed: PackedScene) -> void:
	var tree := get_tree()
	if tree.paused:
		tree.paused = false
	tree.call_deferred("change_scene_to_packed", packed)
