class_name SignalPopup
extends Label3D
## The "+20 SIGNAL" that floats up from where a kill landed: a billboard Label3D with no
## depth test, cyan with an outline, rising 0.8 m and fading over 1.1 s, then freeing
## itself. The ProgressionHud keeps at most six alive and expires the oldest first.
## The text and world position are set before adding to the tree and applied in _ready
## (setting a Node3D's global transform needs it to be inside the tree).

const RISE := 0.8
const LIFE := 1.1
const TINT := Color("#7fd4ff")   # the Signal colour (Arc cyan); re-skin point

var popup_text := ""
var popup_at := Vector3.ZERO
var _tween: Tween

func _ready() -> void:
	text = popup_text
	global_position = popup_at
	billboard = BaseMaterial3D.BILLBOARD_ENABLED
	no_depth_test = true
	font_size = 48
	pixel_size = 0.004
	outline_size = 8
	outline_modulate = Color(0, 0, 0, 0.7)
	modulate = TINT
	_tween = create_tween().set_parallel(true)
	_tween.tween_property(self, "global_position:y", popup_at.y + RISE, LIFE)
	_tween.tween_property(self, "modulate:a", 0.0, LIFE)
	_tween.chain().tween_callback(queue_free)

## Die now (the HUD drops the oldest popup when more than six are alive).
func expire() -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	queue_free()