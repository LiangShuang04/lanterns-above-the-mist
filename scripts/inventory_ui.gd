class_name InventoryUI
extends CanvasLayer
## The pack screen (Tab / I): a grid of slots with the item's colour and count, the carried
## weight, the scavenger's vitals, and the selected item's details with Use and Drop.
## The world keeps running while it is open (real-time); the mouse is freed for it.

const RARITY := {"common": Color(0.78, 0.76, 0.72), "uncommon": Color(0.55, 0.78, 0.45), "rare": Color(0.45, 0.68, 0.95)}

var interactor: Interactor
var panel: PanelContainer
var grid: GridContainer
var header: Label
var vitals: Label
var title: Label
var body: Label
var use_button: Button
var drop_button: Button
var selected := -1
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _font := SystemFont.new()

func _ready() -> void:
	layer = 6
	_font.font_weight = 600
	_build()
	visible = false
	Game.inventory().changed.connect(refresh)
	Game.vitals().changed.connect(refresh)
	refresh()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("inventory"):
		toggle()
		get_viewport().set_input_as_handled()
	elif visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		toggle()
		get_viewport().set_input_as_handled()

func toggle() -> void:
	visible = not visible
	if visible:
		_mouse_before = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		refresh()
	else:
		Input.mouse_mode = _mouse_before

func _build() -> void:
	# clicks on the empty screen around the pack must not recapture the camera
	var blocker := Control.new()
	blocker.set_anchors_preset(Control.PRESET_FULL_RECT)
	blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(blocker)
	panel = PanelContainer.new()
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -470
	panel.offset_right = -24
	panel.offset_top = -300
	panel.offset_bottom = 300
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.09, 0.08, 0.07, 0.86)
	bg.border_color = Color(0.45, 0.38, 0.30, 0.9)
	bg.set_border_width_all(1)
	bg.set_corner_radius_all(3)
	bg.set_content_margin_all(14)
	panel.add_theme_stylebox_override("panel", bg)
	add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	panel.add_child(col)
	header = _text(col, 18)
	vitals = _text(col, 14)
	vitals.modulate = Color(0.85, 0.82, 0.76)
	grid = GridContainer.new()
	grid.columns = 6
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	col.add_child(grid)
	for i in Game.Pack.SLOTS:
		var b := Button.new()
		b.custom_minimum_size = Vector2(64, 64)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_override("font", _font)
		b.add_theme_font_size_override("font_size", 13)
		b.expand_icon = true
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
		b.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		b.pressed.connect(select.bind(i))
		grid.add_child(b)
	title = _text(col, 17)
	body = _text(col, 14)
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size = Vector2(0, 120)
	body.modulate = Color(0.88, 0.85, 0.8)
	var row := HBoxContainer.new()
	col.add_child(row)
	use_button = _button(row, "Use", func():
		var name := title.text
		if Game.inventory().use(selected) and interactor:
			interactor.show_toast("Used %s" % name)
		_keep_selection())
	drop_button = _button(row, "Drop", func():
		if interactor:
			interactor.drop(selected)
		_keep_selection())

func _text(parent: Control, size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", _font)
	l.add_theme_font_size_override("font_size", size)
	parent.add_child(l)
	return l

func _button(parent: Control, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(96, 32)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", _font)
	b.pressed.connect(action)
	parent.add_child(b)
	return b

func _keep_selection() -> void:
	if selected >= 0 and Game.inventory().slots[selected].is_empty():
		selected = -1
	refresh()

func select(i: int) -> void:
	selected = i if not Game.inventory().slots[i].is_empty() else -1
	refresh()

func refresh() -> void:
	if grid == null:
		return
	# the selected slot can empty under us (dropped, used up): then nothing is selected
	if selected >= 0 and Game.inventory().slots[selected].is_empty():
		selected = -1
	header.text = "Pack    %.1f / %.0f kg" % [Game.inventory().weight(), Game.Pack.MAX_WEIGHT]
	vitals.text = "Health %d    Water %d    Food %d    Rads %d" % [Game.vitals().health, Game.vitals().water, Game.vitals().food, Game.vitals().radiation]
	for i in Game.Pack.SLOTS:
		var b := grid.get_child(i) as Button
		var s: Dictionary = Game.inventory().slots[i]
		if s.is_empty():
			b.icon = null
			b.text = ""
			b.tooltip_text = ""
		else:
			var item := Game.items().get_item(s.id)
			b.icon = _swatch(item)
			b.text = str(s.count) if s.count > 1 else ""
			b.tooltip_text = item.name
		b.modulate = Color(1.25, 1.15, 0.95) if i == selected else Color.WHITE
	if selected < 0:
		title.text = ""
		body.text = "E takes what is in reach.  Click a slot to see it." if Game.inventory().weight() == 0.0 else ""
		use_button.disabled = true
		drop_button.disabled = true
		return
	var item := Game.items().get_item(Game.inventory().slots[selected].id)
	title.text = item.name
	title.modulate = RARITY.get(item.rarity, Color.WHITE)
	var stats := []
	for k in item.stats:
		stats.append("%s %s" % [k, str(item.stats[k])])
	body.text = "%s · %s · %d caps · %.2f kg\n%s\n%s" % [item.category, item.rarity, item.value, item.weight, "  ".join(stats), item.description]
	use_button.disabled = item.category != "consumable"
	drop_button.disabled = false

static var _swatches := {}

## A small painted icon from the item's look: its colour, shaded, in its rough shape.
static func _swatch(item: Dictionary) -> Texture2D:
	if _swatches.has(item.id):
		return _swatches[item.id]
	var look: Dictionary = item.look
	var c := Color.html(look.get("color", "#6b6258"))
	var img := Image.create(48, 48, false, Image.FORMAT_RGBA8)
	var long: bool = look.shape in ["rod", "pipe", "blade", "bottle"]
	var round: bool = look.shape in ["sphere", "can", "jar", "cylinder", "bundle", "bag"]
	for y in 48:
		for x in 48:
			var u := (x - 23.5) / 20.0
			var v := (y - 23.5) / 20.0
			var inside: bool
			if long:
				var r := (u + v) * 0.7071
				var q := (u - v) * 0.7071
				inside = absf(r) < 1.0 and absf(q) < 0.16
			elif round:
				inside = u * u + v * v < 0.8
			else:
				inside = absf(u) < 0.85 and absf(v) < 0.6
			if inside:
				var shade := 1.15 - 0.45 * (v * 0.5 + 0.5) + 0.1 * (1.0 - u * u)
				img.set_pixel(x, y, Color(c.r * shade, c.g * shade, c.b * shade, 1.0))
	var t := ImageTexture.create_from_image(img)
	_swatches[item.id] = t
	return t
