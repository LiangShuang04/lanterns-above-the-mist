class_name LoadingOverlay
extends UiScreen
## Covers the first frames of a world (shaders compiling, terrain streaming in) with the
## level name and a tip from data/ui_text.json loading_tips, then fades out once the frames
## come steadily: at least MIN_TIME seconds and SETTLE frames in a row under 50 ms.

const MIN_TIME := 0.8
const SETTLE := 12

var tip: Label
var heading: Label
var _t := 0.0
var _steady := 0
var _done := false

func _ready() -> void:
	layer = 10
	_build_base(Color(0.055, 0.048, 0.04, 1.0))
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var col := VBoxContainer.new()
	col.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	col.grow_horizontal = Control.GROW_DIRECTION_BOTH
	col.grow_vertical = Control.GROW_DIRECTION_BEGIN
	col.offset_bottom = -80
	col.custom_minimum_size = Vector2(640, 0)
	col.add_theme_constant_override("separation", 12)
	root.add_child(col)
	heading = UiTheme.label(col, 30, UiTheme.WARM)
	heading.text = UiTheme.level_name()
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var rule := ColorRect.new()
	rule.color = UiTheme.BORDER
	rule.custom_minimum_size = Vector2(0, 1)
	col.add_child(rule)
	tip = UiTheme.label(col, 15)
	tip.text = UiTheme.pick("loading_tips")
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

func _process(delta: float) -> void:
	if _done:
		return
	_t += delta
	_steady = _steady + 1 if delta < 0.05 else 0
	if _t >= MIN_TIME and _steady >= SETTLE:
		_done = true
		var tw := create_tween()
		tw.tween_property(root, "modulate:a", 0.0, 0.5)
		tw.tween_callback(queue_free)
