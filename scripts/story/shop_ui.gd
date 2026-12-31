class_name ShopUI
extends CanvasLayer
## The Shardscale Guild shop panel (layer 8): merchant header and guild flavour, the shard
## balance, a Buy list from the merchant's small stock and a Sell list from the pack, with
## prices from Shop (buy at value, sell ~40%), status feedback and Esc to leave. Freezes the
## player and frees the mouse while open, restoring both on close (same lock as DialogueUI).
## Opened by Dialogue's {"shop": id} effect through request_shop(), or directly with open().

signal closed

const RARITY := {
	"common": Color(0.86, 0.84, 0.78),
	"uncommon": Color(0.62, 0.86, 0.52),
	"rare": Color(0.55, 0.76, 1.0),
	"epic": Color(0.82, 0.60, 1.0),
	"legendary": Color(1.0, 0.80, 0.40),
}

var shop: Shop = null
var shop_id := ""
var _open := false
var _root: UiRoot
var _panel: PanelContainer
var _guild_label: Label
var _motto_label: Label
var _merchant_label: Label
var _flavour_label: Label
var _shards_label: Label
var _weight_label: Label
var _buy_list: VBoxContainer
var _sell_list: VBoxContainer
var _status_label: Label
var _close_button: Button
var _player: Node
var _had_input_locked := false
var _prev_input_locked: Variant = null
var _prev_mode := Node.PROCESS_MODE_INHERIT
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _state_connected: Object = null

## Called by Dialogue when a {"shop": id} effect runs: finds or creates the panel in the
## running scene and opens it on the next idle frame (after the dialogue has closed).
static func request_shop(id: String) -> void:
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null:
		return
	var host: Node = loop.current_scene
	if host == null:
		return
	var ui := loop.get_first_node_in_group("shop_ui") as ShopUI
	if ui == null or not is_instance_valid(ui) or ui.is_queued_for_deletion():
		ui = ShopUI.new()
		ui.name = "ShopUI"
		host.add_child(ui)
	ui.call_deferred("open", id)

func _init() -> void:
	layer = 8

func _ready() -> void:
	add_to_group("shop_ui")
	add_to_group("ui_screen")
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	visible = false
	Game.inventory().changed.connect(_on_external_change)
	Game.inventory().equipped_changed.connect(_on_external_change)

func is_open() -> bool:
	return _open

func open(id: String) -> bool:
	if not is_node_ready():
		_build()
	if _open:
		close()
	var s := Shop.shared()
	if s == null or not s.has_shop(id):
		push_warning("ShopUI: unknown shop '%s'" % id)
		return false
	if shop != null and shop != s and shop.changed.is_connected(_on_shop_changed):
		shop.changed.disconnect(_on_shop_changed)
	shop = s
	shop_id = id
	if not shop.changed.is_connected(_on_shop_changed):
		shop.changed.connect(_on_shop_changed)
	_connect_state()
	_open = true
	visible = true
	_status_label.text = str(shop.shop_info(id).get("greeting", ""))
	_status_label.add_theme_color_override("font_color", UiTheme.DIM)
	_lock()
	refresh()
	Game.sfx("ui_open")
	return true

func close() -> void:
	if not _open:
		return
	_open = false
	visible = false
	if _status_label != null:
		_status_label.text = ""
	_unlock()
	Game.sfx("ui_close")
	closed.emit()

# --- building ------------------------------------------------------------------------

func _build() -> void:
	if _root != null:
		return
	_root = UiRoot.on(self)
	var dim := ColorRect.new()
	dim.name = "Dimmer"
	dim.color = Color(0, 0, 0, 0.38)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(dim)

	_panel = PanelContainer.new()
	_panel.name = "ShopPanel"
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_bottom = 0.5
	_panel.offset_left = -500
	_panel.offset_right = 500
	_panel.offset_top = -330
	_panel.offset_bottom = 330
	_panel.add_theme_stylebox_override("panel", UiTheme.box(UiTheme.BG, UiTheme.BORDER, 1, 16.0, 4))
	_root.add_child(_panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	_panel.add_child(col)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	col.add_child(head)
	var title_col := VBoxContainer.new()
	title_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_col.add_theme_constant_override("separation", 1)
	head.add_child(title_col)
	_guild_label = UiTheme.label(title_col, 21, UiTheme.WARM)
	_motto_label = UiTheme.label(title_col, 12, UiTheme.DIM)
	_merchant_label = UiTheme.label(title_col, 15, UiTheme.TEXT)
	_flavour_label = UiTheme.label(title_col, 12, Color(0.74, 0.78, 0.72))
	_flavour_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_flavour_label.custom_minimum_size = Vector2(600, 0)

	var right_col := VBoxContainer.new()
	right_col.alignment = BoxContainer.ALIGNMENT_BEGIN
	right_col.add_theme_constant_override("separation", 6)
	head.add_child(right_col)
	_shards_label = UiTheme.label(right_col, 18, UiTheme.WARM)
	_shards_label.name = "ShardsLabel"
	_shards_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_close_button = UiTheme.button(right_col, "Leave", close, Vector2(90, 30))
	_close_button.size_flags_horizontal = Control.SIZE_SHRINK_END

	var rule := ColorRect.new()
	rule.color = Color(UiTheme.BORDER, 0.5)
	rule.custom_minimum_size = Vector2(0, 1)
	col.add_child(rule)

	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 14)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(body)

	var buy_col := VBoxContainer.new()
	buy_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buy_col.size_flags_stretch_ratio = 1.15
	buy_col.add_theme_constant_override("separation", 4)
	body.add_child(buy_col)
	var buy_head := HBoxContainer.new()
	buy_col.add_child(buy_head)
	var buy_title := UiTheme.label(buy_head, 16, UiTheme.JADE)
	buy_title.text = "Wares for sale"
	buy_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var buy_hint := UiTheme.label(buy_head, 11, UiTheme.DIM)
	buy_hint.text = "Restocks when a quest is done"
	var buy_scroll := ScrollContainer.new()
	buy_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	buy_scroll.custom_minimum_size = Vector2(0, 400)
	buy_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	buy_col.add_child(buy_scroll)
	_buy_list = VBoxContainer.new()
	_buy_list.name = "BuyList"
	_buy_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_buy_list.add_theme_constant_override("separation", 4)
	buy_scroll.add_child(_buy_list)

	var sell_col := VBoxContainer.new()
	sell_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sell_col.add_theme_constant_override("separation", 4)
	body.add_child(sell_col)
	var sell_head := HBoxContainer.new()
	sell_col.add_child(sell_head)
	var sell_title := UiTheme.label(sell_head, 16, UiTheme.JADE)
	sell_title.text = "Sell from your pack"
	sell_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_weight_label = UiTheme.label(sell_head, 11, UiTheme.DIM)
	var sell_scroll := ScrollContainer.new()
	sell_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sell_scroll.custom_minimum_size = Vector2(0, 400)
	sell_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sell_col.add_child(sell_scroll)
	_sell_list = VBoxContainer.new()
	_sell_list.name = "SellList"
	_sell_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sell_list.add_theme_constant_override("separation", 4)
	sell_scroll.add_child(_sell_list)

	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 10)
	col.add_child(foot)
	_status_label = UiTheme.label(foot, 13, UiTheme.DIM)
	_status_label.name = "StatusLabel"
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var leave_hint := UiTheme.label(foot, 11, UiTheme.DIM)
	leave_hint.text = "Esc to leave"

func _row(parent: VBoxContainer) -> Dictionary:
	var row := PanelContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_theme_stylebox_override("panel", UiTheme.box(Color(0.10, 0.13, 0.115, 0.85), Color(0.42, 0.50, 0.42, 0.35), 1, 6.0, 2))
	parent.add_child(row)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	row.add_child(h)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 0)
	h.add_child(left)
	var name_l := UiTheme.label(left, 15)
	var meta_l := UiTheme.label(left, 11, UiTheme.DIM)
	return {"row": row, "h": h, "name": name_l, "meta": meta_l}

func _clear(container: Node) -> void:
	if container == null:
		return
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()

# --- refreshing ----------------------------------------------------------------------

func refresh() -> void:
	if _root == null or not _open or shop == null:
		return
	_refresh_header()
	_refresh_buy()
	_refresh_sell()

func _refresh_header() -> void:
	var info := shop.shop_info(shop_id)
	_guild_label.text = shop.guild_name()
	_motto_label.text = ("“%s”" % shop.guild_motto()) if shop.guild_motto() != "" else ""
	_merchant_label.text = "%s  ·  %s" % [str(info.get("merchant", "")), str(info.get("title", ""))]
	_flavour_label.text = shop.guild_flavour()
	var st := _state_obj()
	var caps := 0
	if st != null:
		var cv: Variant = st.get("caps")
		caps = int(cv) if cv != null else 0
	_shards_label.text = "%d spirit shards" % caps
	var pack := _inv_obj()
	var w := 0.0
	var max_w := 30.0
	if pack != null:
		if pack.has_method("weight"):
			w = float(pack.call("weight"))
		var mw: Variant = pack.get("MAX_WEIGHT")
		if mw != null:
			max_w = float(mw)
	_weight_label.text = "Packed %.1f / %.0f" % [w, max_w]

func _refresh_buy() -> void:
	_clear(_buy_list)
	for entry in shop.stock_list(shop_id):
		var iid := str(entry.get("id", ""))
		var item: Dictionary = entry.get("item", {})
		var count := int(entry.get("count", 0))
		var price := int(entry.get("price", 0))
		var r := _row(_buy_list)
		r.row.tooltip_text = _item_tooltip(item)
		r.name.text = str(item.get("name", iid))
		r.name.add_theme_color_override("font_color", _rarity_color(str(item.get("rarity", ""))))
		var stat := _stat_line(item)
		r.meta.text = "%s%s" % [str(item.get("category", "")), (" · " + stat) if stat != "" else ""]
		var stock_l := UiTheme.label(r.h, 12, UiTheme.WARM if count > 0 else UiTheme.DIM)
		stock_l.text = ("x%d" % count) if count > 0 else "sold out"
		stock_l.custom_minimum_size = Vector2(46, 0)
		stock_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var price_l := UiTheme.label(r.h, 13, UiTheme.TEXT)
		price_l.text = "%d" % price
		price_l.custom_minimum_size = Vector2(40, 0)
		price_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var b := UiTheme.button(r.h, "Buy", Callable(buy_item).bind(iid, 1), Vector2(62, 28))
		b.name = "Buy_%s" % iid.validate_node_name()
		b.add_theme_font_size_override("font_size", 12)
		if count <= 0:
			b.text = "Sold out"
			b.disabled = true

func _refresh_sell() -> void:
	_clear(_sell_list)
	var rows := shop.pack_sell_list()
	if rows.is_empty():
		var empty := UiTheme.label(_sell_list, 13, UiTheme.DIM)
		empty.text = "Your pack is empty."
		empty.custom_minimum_size = Vector2(0, 40)
		return
	for entry in rows:
		var iid := str(entry.get("id", ""))
		var item: Dictionary = entry.get("item", {})
		var count := int(entry.get("count", 0))
		var price := int(entry.get("price", 0))
		var sellable := bool(entry.get("sellable", true))
		var r := _row(_sell_list)
		r.row.tooltip_text = _item_tooltip(item)
		r.name.text = str(item.get("name", iid))
		r.name.add_theme_color_override("font_color", _rarity_color(str(item.get("rarity", ""))))
		var stat := _stat_line(item)
		r.meta.text = "%s%s" % [str(item.get("category", "")), (" · " + stat) if stat != "" else ""]
		var count_l := UiTheme.label(r.h, 12, UiTheme.DIM)
		count_l.text = "×%d" % count
		count_l.custom_minimum_size = Vector2(34, 0)
		count_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var price_l := UiTheme.label(r.h, 13, UiTheme.TEXT)
		price_l.text = "%d" % price
		price_l.custom_minimum_size = Vector2(34, 0)
		price_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		if not sellable:
			var keep := UiTheme.label(r.h, 11, UiTheme.DIM)
			keep.text = "Keepsake"
			keep.custom_minimum_size = Vector2(72, 0)
			keep.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			continue
		var b := UiTheme.button(r.h, "Sell", Callable(sell_item).bind(iid, 1), Vector2(62, 28))
		b.name = "Sell_%s" % iid.validate_node_name()
		b.add_theme_font_size_override("font_size", 12)
		if count > 1:
			var all_b := UiTheme.button(r.h, "×%d" % count, Callable(sell_item).bind(iid, count), Vector2(48, 28))
			all_b.name = "SellAll_%s" % iid.validate_node_name()
			all_b.add_theme_font_size_override("font_size", 12)
			all_b.tooltip_text = "Sell all %d for %d spirit shards." % [count, price * count]

# --- trading actions -----------------------------------------------------------------

func buy_item(item_id: String, count := 1) -> bool:
	if shop == null or not _open:
		return false
	var err := shop.buy_error(shop_id, item_id, count)
	if err != "":
		_set_status(_error_text(err), true)
		Game.sfx("ui_error")
		refresh()
		return false
	var item := shop.item_info(item_id)
	var item_name := str(item.get("name", item_id))
	var spent := shop.buy_price(item_id) * count
	var ok := shop.buy(shop_id, item_id, count)
	if ok:
		_set_status("Bought %s ×%d for %d spirit shards." % [item_name, count, spent], false)
		Game.sfx("pickup")
	else:
		_set_status("The Guild's scale would not take that sale.", true)
		Game.sfx("ui_error")
	refresh()
	return ok

func sell_item(item_id: String, count := 1) -> bool:
	if shop == null or not _open:
		return false
	var err := shop.sell_error(shop_id, item_id, count)
	if err != "":
		_set_status(_error_text(err), true)
		Game.sfx("ui_error")
		refresh()
		return false
	var item := shop.item_info(item_id)
	var item_name := str(item.get("name", item_id))
	var earned := shop.sell_price(item_id) * count
	var ok := shop.sell(shop_id, item_id, count)
	if ok:
		_set_status("Sold %s ×%d for %d spirit shards." % [item_name, count, earned], false)
		Game.sfx("equip")
	else:
		_set_status("The trade could not be made.", true)
		Game.sfx("ui_error")
	refresh()
	return ok

func _set_status(text: String, is_error: bool) -> void:
	if _status_label == null:
		return
	_status_label.text = text
	_status_label.add_theme_color_override("font_color", UiTheme.HEALTH if is_error else UiTheme.WARM)

func _error_text(err: String) -> String:
	match err:
		"no_shards":
			return "Not enough spirit shards."
		"pack_full":
			return "Your pack cannot carry that."
		"sold_out":
			return "Sold out for now; the stall restocks when a quest is done."
		"not_owned":
			return "There is none of that in your pack."
		"not_sellable":
			return "The Guild does not buy keepsakes or written notes."
		"unknown_shop", "not_stocked", "unknown_item":
			return "The Guild has no such wares."
		"bad_count":
			return "That is not a sensible amount."
		_:
			return "The trade could not be made."

func _rarity_color(rarity: String) -> Color:
	return RARITY.get(rarity, UiTheme.TEXT)

func _stat_line(item: Dictionary) -> String:
	return InventoryUI._stats(item)

func _item_tooltip(item: Dictionary) -> String:
	var parts: Array[String] = []
	var desc := str(item.get("description", ""))
	if desc != "":
		parts.append(desc)
	var stat := _stat_line(item)
	if stat != "":
		parts.append(stat)
	parts.append("%s · %s · value %d" % [str(item.get("category", "")), str(item.get("rarity", "")), int(item.get("value", 0))])
	return "\n".join(parts)

# --- signals and locking -------------------------------------------------------------

func _on_shop_changed() -> void:
	if _open:
		refresh()

func _on_external_change(_a: Variant = null) -> void:
	if _open:
		refresh()

func _state_obj() -> Object:
	if shop != null and shop.state != null:
		return shop.state
	return Game.state()

func _inv_obj() -> Object:
	if shop != null and shop.inventory != null:
		return shop.inventory
	return Game.inventory()

func _connect_state() -> void:
	var st := _state_obj()
	if st == _state_connected:
		return
	if _state_connected != null and is_instance_valid(_state_connected):
		if _state_connected.has_signal("caps_changed") and _state_connected.is_connected("caps_changed", _on_external_change):
			_state_connected.disconnect("caps_changed", _on_external_change)
	_state_connected = st
	if st != null and st.has_signal("caps_changed") and not st.is_connected("caps_changed", _on_external_change):
		st.connect("caps_changed", _on_external_change)

func _unhandled_input(event: InputEvent) -> void:
	if not _open:
		return
	var key := event as InputEventKey
	var esc: bool = event.is_action_pressed("ui_cancel") or (key != null and key.pressed and not key.echo and key.physical_keycode == KEY_ESCAPE)
	if esc:
		get_viewport().set_input_as_handled()
		close()

func _lock() -> void:
	_player = _find_player()
	_mouse_before = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if _player == null:
		return
	_had_input_locked = "input_locked" in _player
	if _had_input_locked:
		_prev_input_locked = _player.get("input_locked")
		_player.set("input_locked", true)
	else:
		_prev_mode = _player.process_mode
		_player.process_mode = Node.PROCESS_MODE_DISABLED

func _unlock() -> void:
	if _player != null and is_instance_valid(_player):
		if _had_input_locked:
			_player.set("input_locked", _prev_input_locked)
		else:
			_player.process_mode = _prev_mode
	_player = null
	Input.mouse_mode = _mouse_before

func _find_player() -> Node:
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null:
		return null
	var p := loop.get_first_node_in_group("player")
	if p == null:
		p = loop.root.find_child("Player", true, false)
	return p
