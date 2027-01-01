class_name InventoryUI
extends UiScreen
## The pack screen (Tab / I): a grid of slots with the item's colour and count, the carried
## weight, the scavenger's vitals, and the selected item's details with Use, Equip/Unequip
## and Drop. Equipped items carry a warm border and an "E"; every slot has a tooltip; Sort
## cycles category / value / weight / name. The world keeps running while it is open
## (real-time); the mouse is freed for it.

signal toggled(open: bool)

const RARITY := {"common": Color(0.78, 0.76, 0.72), "uncommon": Color(0.55, 0.78, 0.45), "rare": Color(0.45, 0.68, 0.95)}
const SORTS := ["category", "value", "weight", "name"]
const CATEGORY_ORDER := ["weapon", "armor", "consumable", "tool", "material", "junk"]

var interactor: Interactor
var panel: PanelContainer
var grid: GridContainer
var header: Label
var vitals: Label
var title: Label
var body: Label
var use_button: Button
var equip_button: Button
var drop_button: Button
var sort_button: Button
var read_button: Button
var note: NoteReader
var craft: CraftPanel
var craft_button: Button
var selected := -1
var sort_index := 0
var marks: Array[Label] = []
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _slot_normal: StyleBoxFlat
var _slot_equipped: StyleBoxFlat
var _slot_selected: StyleBoxFlat

func _ready() -> void:
	layer = 6
	add_to_group("ui_screen")
	add_to_group("pack_ui")
	_build()
	visible = false
	Game.inventory().changed.connect(refresh)
	Game.vitals().changed.connect(refresh)
	refresh()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("inventory"):
		if visible or not UiScreen.any_open(get_tree(), self):
			toggle()
		get_viewport().set_input_as_handled()
	elif visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		if note.visible:
			note.close()
		elif craft.visible:
			craft.close()
		else:
			toggle()
		get_viewport().set_input_as_handled()

func toggle() -> void:
	if not visible and Game.vitals().dead:
		return
	visible = not visible
	toggled.emit(visible)
	if visible:
		_mouse_before = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		refresh()
		Game.sfx("ui_open")
	else:
		note.close()
		craft.close()
		Input.mouse_mode = _mouse_before
		Game.sfx("ui_close")

func _build() -> void:
	# the dimmer swallows clicks on the empty screen around the pack, so they don't recapture the camera
	_build_base(Color(0, 0, 0, 0.18))
	panel = PanelContainer.new()
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -470
	panel.offset_right = -24
	panel.offset_top = -310
	panel.offset_bottom = 310
	root.add_child(panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	panel.add_child(col)
	var top := HBoxContainer.new()
	col.add_child(top)
	header = UiTheme.label(top, 18)
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sort_button = UiTheme.button(top, "Sort: category", sort_next, Vector2(130, 28))
	sort_button.add_theme_font_size_override("font_size", 13)
	craft_button = UiTheme.button(top, "Craft", open_craft, Vector2(80, 28))
	craft_button.add_theme_font_size_override("font_size", 13)
	vitals = UiTheme.label(col, 14, Color(0.85, 0.82, 0.76))
	_slot_normal = UiTheme.box(Color(0.13, 0.115, 0.10, 0.9), Color(0.45, 0.38, 0.30, 0.45), 1, 4.0)
	_slot_equipped = UiTheme.box(Color(0.17, 0.14, 0.10, 0.95), UiTheme.WARM, 2, 4.0)
	_slot_selected = UiTheme.box(Color(0.22, 0.19, 0.15, 0.95), Color(1.0, 0.92, 0.75), 2, 4.0)
	grid = GridContainer.new()
	grid.columns = 6
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	col.add_child(grid)
	for i in Game.Pack.SLOTS:
		var b := Button.new()
		b.custom_minimum_size = Vector2(64, 64)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", 13)
		b.expand_icon = true
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
		b.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		b.pressed.connect(select.bind(i))
		grid.add_child(b)
		var mark := UiTheme.label(b, 11, UiTheme.WARM)
		mark.text = "E"
		mark.position = Vector2(5, 2)
		mark.visible = false
		marks.append(mark)
	title = UiTheme.label(col, 17)
	body = UiTheme.label(col, 14, Color(0.88, 0.85, 0.8))
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size = Vector2(0, 120)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	col.add_child(row)
	use_button = UiTheme.button(row, "Use", func():
		var name := title.text
		if Game.inventory().use(selected):
			_toast("Used %s" % name)
		else:
			Game.sfx("ui_error")
		_keep_selection())
	equip_button = UiTheme.button(row, "Equip", toggle_equip)
	read_button = UiTheme.button(row, "Read", read_selected)
	drop_button = UiTheme.button(row, "Drop", func():
		if interactor:
			interactor.drop(selected)
		_keep_selection())
	# the note sheet, to the left of the pack panel
	note = NoteReader.new()
	note.anchor_left = 0.5
	note.anchor_right = 0.5
	note.anchor_top = 0.5
	note.anchor_bottom = 0.5
	note.offset_left = -560
	note.offset_right = -120
	note.grow_vertical = Control.GROW_DIRECTION_BOTH
	root.add_child(note)
	craft = CraftPanel.new()
	craft.anchor_left = 0.5
	craft.anchor_right = 0.5
	craft.anchor_top = 0.5
	craft.anchor_bottom = 0.5
	craft.offset_left = -600
	craft.offset_right = -140
	craft.grow_vertical = Control.GROW_DIRECTION_BOTH
	root.add_child(craft)

## The crafting panel beside the pack (by hand for now; stations come later).
func open_craft() -> void:
	note.close()
	if craft.visible:
		craft.close()
	else:
		craft.open("hands")

## Opens the selected note on the paper sheet.
func read_selected() -> void:
	craft.close()
	if selected < 0 or not note.open(Game.items().get_item(Game.inventory().slots[selected].id)):
		Game.sfx("ui_error")

func _toast(text: String) -> void:
	if interactor:
		interactor.show_toast(text)

## Equips the selected weapon or armor, or takes it off if it is already worn.
func toggle_equip() -> void:
	if selected < 0:
		return
	var item := Game.items().get_item(Game.inventory().slots[selected].id)
	if not item.category in ["weapon", "armor"]:
		Game.sfx("ui_error")
		return
	if Game.inventory().equipped.get(item.category, "") == item.id:
		Game.inventory().unequip(item.category)
		_toast("Unequipped %s" % item.name)
	elif Game.inventory().equip(selected):
		_toast("Equipped %s" % item.name)
	refresh()

## Reorders the pack by the next sort key; empty slots go to the end.
func sort_next() -> void:
	sort_by(SORTS[sort_index])
	sort_index = (sort_index + 1) % SORTS.size()
	sort_button.text = "Sort: %s" % SORTS[sort_index]

func sort_by(key: String) -> void:
	var inv := Game.inventory()
	var db := Game.items()
	var sel_id: String = inv.slots[selected].get("id", "") if selected >= 0 else ""
	var full: Array[Dictionary] = []
	for s in inv.slots:
		if not s.is_empty():
			full.append(s)
	full.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ia := db.get_item(a.id)
		var ib := db.get_item(b.id)
		var ka: Variant
		var kb: Variant
		match key:
			"value": ka = -float(ia.value) * a.count; kb = -float(ib.value) * b.count
			"weight": ka = -float(ia.weight) * a.count; kb = -float(ib.weight) * b.count
			"name": ka = ia.name; kb = ib.name
			_: ka = CATEGORY_ORDER.find(ia.category); kb = CATEGORY_ORDER.find(ib.category)
		if ka == kb:
			return ia.name < ib.name if ia.name != ib.name else a.count > b.count
		return ka < kb)
	for i in inv.slots.size():
		inv.slots[i] = full[i] if i < full.size() else {}
	selected = -1
	if sel_id != "":
		selected = inv.slots.find_custom(func(s): return s.get("id") == sel_id)
	inv.changed.emit()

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
	# closed: nothing to redraw (toggle refreshes on open)
	if not visible:
		return
	var inv := Game.inventory()
	if note.visible and inv.count_of(note.item_id) == 0:
		note.close()
	craft.refresh()
	header.text = "Pack    %.1f / %.0f kg" % [inv.weight(), Game.Pack.MAX_WEIGHT]
	vitals.text = "Health %d    Water %d    Food %d    Fog %d" % [Game.vitals().health, Game.vitals().water, Game.vitals().food, Game.vitals().radiation]
	var worn_marked := {}
	for i in Game.Pack.SLOTS:
		var b := grid.get_child(i) as Button
		var s: Dictionary = inv.slots[i]
		var worn := false
		if s.is_empty():
			b.icon = null
			b.text = ""
			b.tooltip_text = ""
		else:
			var item := Game.items().get_item(s.id)
			b.icon = _swatch(item)
			b.text = str(s.count) if s.count > 1 else ""
			b.tooltip_text = tooltip_for(item, s.count)
			# mark one slot per equipped item (two machetes: only the first is in hand)
			worn = inv.equipped.get(item.category, "") == item.id and not worn_marked.has(item.id)
			if worn:
				worn_marked[item.id] = true
		marks[i].visible = worn
		var style := _slot_selected if i == selected else (_slot_equipped if worn else _slot_normal)
		for k in ["normal", "hover", "pressed", "hover_pressed"]:
			b.add_theme_stylebox_override(k, style)
	if selected < 0:
		title.text = ""
		body.text = "E takes what is in reach.  Click a slot to see it." if inv.weight() == 0.0 else ""
		use_button.disabled = true
		read_button.disabled = true
		equip_button.disabled = true
		equip_button.text = "Equip"
		drop_button.disabled = true
		return
	var item := Game.items().get_item(inv.slots[selected].id)
	title.text = item.name
	title.modulate = RARITY.get(item.rarity, Color.WHITE)
	body.text = "%s · %s · %d spirit shards · %.2f kg\n%s\n%s" % [item.category, item.rarity, item.value, item.weight, _stats(item), item.description]
	use_button.disabled = item.category != "consumable"
	read_button.disabled = not item.get("readable", false)
	var gear: bool = item.category in ["weapon", "armor"]
	equip_button.disabled = not gear
	equip_button.text = "Unequip" if gear and inv.equipped.get(item.category, "") == item.id else "Equip"
	drop_button.disabled = false

static func _stats(item: Dictionary) -> String:
	var stats := []
	for k in item.stats:
		if float(item.stats[k]) != 0.0:
			var v := float(item.stats[k])
			var label: String = "fog" if k == "radiation" else str(k)
			stats.append("%s %s" % [label, str(roundi(v)) if is_equal_approx(v, roundf(v)) else str(v)])
	return "  ".join(stats)

static func tooltip_for(item: Dictionary, count: int) -> String:
	var n: String = item.name if count <= 1 else "%s  ×%d" % [item.name, count]
	if item.get("readable", false):
		n += "   (readable)"
	return "%s\n%s · %s · %.2f kg · %d spirit shards\n%s" % [n, item.category, item.rarity, float(item.weight) * count, item.value, _stats(item)]

static var _swatches := {}

## A small painted icon from the item's look: real rendered art from ItemArt when it
## exists, otherwise its colour, shaded, in its rough shape.
static func _swatch(item: Dictionary) -> Texture2D:
	if _swatches.has(item.id):
		return _swatches[item.id]
	var art := ItemArt.icon(item)
	if art != null:
		_swatches[item.id] = art
		return art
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
