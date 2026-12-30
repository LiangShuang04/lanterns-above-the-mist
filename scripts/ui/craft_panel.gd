class_name CraftPanel
extends PanelContainer
## Crafting, opened from the pack: the recipes known at a station ("hands" for now), each
## with its output, every input as owned / needed (green when there is enough), and Craft.
## Lines from data/ui_text.json craft_ui. Redrawn on open and when the pack changes.

var station := "hands"
var rows: VBoxContainer
var footer: Label
var heading: Label

func _init() -> void:
	custom_minimum_size = Vector2(460, 0)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	add_child(col)
	var head := HBoxContainer.new()
	col.add_child(head)
	heading = UiTheme.label(head, 18, UiTheme.WARM)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiTheme.button(head, "Close", close, Vector2(80, 28))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 340)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	rows = VBoxContainer.new()
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override("separation", 6)
	scroll.add_child(rows)
	footer = UiTheme.label(col, 12, UiTheme.DIM)
	footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	visible = false

func open(at := "hands") -> void:
	station = at
	visible = true
	refresh()
	Game.sfx("ui_open")

func close() -> void:
	if visible:
		visible = false
		Game.sfx("ui_close")

func refresh() -> void:
	if not visible:
		return
	heading.text = "Crafting · %s" % ("by hand" if station == "hands" else station)
	for c in rows.get_children():
		c.queue_free()
	var list := CraftBook.recipes_for(station)
	for r in list:
		_row(r)
	if list.is_empty():
		var l := UiTheme.label(rows, 14, UiTheme.DIM)
		l.text = "Nothing you can make here yet."
	var more := CraftBook.elsewhere(station)
	footer.text = "%s  %d more recipes need a workbench or a campfire." % [UiTheme.pick_in("craft_ui", "station_needed", "Needs a workbench."), more] if more > 0 else ""

func _row(r: Dictionary) -> void:
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", UiTheme.box(Color(0.13, 0.115, 0.10, 0.9), Color(0.45, 0.38, 0.30, 0.4), 1, 8.0))
	rows.add_child(box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	box.add_child(row)
	var out := Game.items().get_item(r.output)
	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(40, 40)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	if not out.is_empty():
		icon.texture = InventoryUI._swatch(out)
	row.add_child(icon)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override("separation", 2)
	row.add_child(text)
	var n := int(r.get("output_count", 1))
	var name := UiTheme.label(text, 15)
	name.text = str(out.get("name", r.output)) + ("  ×%d" % n if n > 1 else "")
	var needs := RichTextLabel.new()
	needs.bbcode_enabled = true
	needs.fit_content = true
	needs.scroll_active = false
	needs.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	needs.custom_minimum_size = Vector2(290, 0)
	needs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	needs.add_theme_font_size_override("normal_font_size", 12)
	var parts := []
	for i in r.get("inputs", []):
		var have := CraftBook.owned(i.id)
		var need := int(i.count)
		var c := "#9fcf86" if have >= need else "#d98a6c"
		parts.append("[color=%s]%s %d/%d[/color]" % [c, Game.items().get_item(i.id).get("name", i.id), have, need])
	needs.text = "  ·  ".join(parts)
	text.add_child(needs)
	var ok := CraftBook.can_craft(r)
	var b := UiTheme.button(row, "Craft", craft.bind(r), Vector2(78, 32))
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.disabled = not ok
	b.name = "Craft_" + str(r.id)

func craft(r: Dictionary) -> void:
	var hud := get_tree().get_first_node_in_group("hud")
	if CraftBook.craft(r):
		var out := Game.items().get_item(r.output)
		_say(hud, "%s  %s" % [UiTheme.pick_in("craft_ui", "crafted", "Crafted."), out.get("name", r.output)])
	else:
		Game.sfx("ui_error")
		_say(hud, UiTheme.pick_in("craft_ui", "missing", "Not enough parts."))
	refresh()

func _say(hud: Node, text: String) -> void:
	if hud and hud.has_method("toast"):
		hud.toast(text)
