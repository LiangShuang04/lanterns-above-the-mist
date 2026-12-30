class_name UiRoot
extends Control
## The root of every UI layer: a 1280×720 design area (or wider/taller with the window's
## aspect) scaled to fill the window, so the UI reads the same at 720p and at 4K. Children
## anchor to it as to the screen. Carries the shared Theme.

const DESIGN := Vector2(1280, 720)

## Adds a scaled root under `layer` and returns it.
static func on(layer: CanvasLayer) -> UiRoot:
	var r := UiRoot.new()
	r.name = "Root"
	layer.add_child(r)
	return r

func _ready() -> void:
	theme = UiTheme.theme()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	get_viewport().size_changed.connect(fit)
	fit()

func fit() -> void:
	fit_to(get_viewport().get_visible_rect().size)

func fit_to(vp: Vector2) -> void:
	var s := maxf(0.5, minf(vp.x / DESIGN.x, vp.y / DESIGN.y))
	scale = Vector2(s, s)
	position = Vector2.ZERO
	size = vp / s

## Screen pixels to this root's design coordinates.
func to_local_px(p: Vector2) -> Vector2:
	return p / scale.x
