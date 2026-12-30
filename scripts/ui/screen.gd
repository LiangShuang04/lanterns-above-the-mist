class_name UiScreen
extends CanvasLayer
## Shared parts of the full-screen menus (pause, death, loading): a scaled root, a dimmer
## that also swallows clicks (so they don't recapture the camera), and a centred panel.

var root: UiRoot
var dim: ColorRect

func _build_base(color: Color) -> void:
	root = UiRoot.on(self)
	dim = ColorRect.new()
	dim.color = color
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(dim)

func _center_panel(width: float) -> VBoxContainer:
	var p := PanelContainer.new()
	p.set_anchors_preset(Control.PRESET_CENTER)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.grow_vertical = Control.GROW_DIRECTION_BOTH
	p.custom_minimum_size = Vector2(width, 0)
	root.add_child(p)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	p.add_child(col)
	return col

## Is any other blocking screen (pack, pause, death) open?
static func any_open(tree: SceneTree, except: Node = null) -> bool:
	for n in tree.get_nodes_in_group("ui_screen"):
		if n != except and n.visible:
			return true
	return false
