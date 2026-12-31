extends SceneTree
## Merchant guild tests: data/shops.json schema and content, Dialogue {"shop": id} effect
## and Trade choices, Shop logic (buy/sell prices, shards, pack, stock, persistence, restock
## on quest_done) and the live ShopUI opened through the real DialogueUI.
##   godot --headless --path . --script res://tests/test_story_shop.gd

const MAIN_SCENE := "res://scenes/main.tscn"
const SHOPS_PATH := "res://data/shops.json"
const TMP_DIR := "user://shop_test"
const TMP_STOCK := "user://shop_test/stock.json"

var failures := 0
var gs: Node
var inv: Node

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in count:
		await physics_frame
		await process_frame

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("Story shop test suite timed out")
		quit(1)
	)

func _clean_tmp() -> void:
	for f in [TMP_STOCK, TMP_STOCK + ".tmp"]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	if DirAccess.dir_exists_absolute(TMP_DIR):
		DirAccess.remove_absolute(TMP_DIR)

func _load_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))

func _item_map() -> Dictionary:
	var out := {}
	for it in Game.items().all_items():
		if it is Dictionary and it.get("id") is String:
			out[it.id] = it
	return out

func _find_choice(choices: Array, prefix: String) -> int:
	for i in choices.size():
		if str(choices[i].get("text", "")).begins_with(prefix):
			return i
	return -1

func _run() -> void:
	gs = Game.state()
	inv = Game.inventory()
	_clean_tmp()
	gs.reset_progress()
	gs.caps = 0
	inv.clear()
	Game.vitals().reset()
	_data_tests()
	_dialogue_tests()
	_logic_tests()
	await _world_tests()
	Shop.drop_shared()
	gs.reset_progress()
	gs.caps = 0
	inv.clear()
	Game.vitals().reset()
	_clean_tmp()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

# --- data ----------------------------------------------------------------------------

func _data_tests() -> void:
	var d: Variant = _load_json(SHOPS_PATH)
	check(d is Dictionary, "data/shops.json exists and parses as an object")
	if not d is Dictionary:
		return
	var item_ids := _item_map()
	check(item_ids.size() > 40, "ItemDB loaded items for the stock cross-check (%d)" % item_ids.size())
	var errors := Shop.validate_data(d, item_ids)
	check(errors.is_empty(), "Shop.validate_data passes on data/shops.json (%s)" % "; ".join(errors))

	var guild: Dictionary = d.get("guild", {})
	var gname := str(guild.get("name", ""))
	var gflavour := str(guild.get("flavour", ""))
	check(gname.length() >= 4 and gname.length() <= 40, "guild has a short original name (%s)" % gname)
	check(gflavour.length() >= 40 and (gflavour.contains("Shardgate Market") or gflavour.contains("Mistgrange")), "guild flavour names the Mistgrange market (%d chars)" % gflavour.length())
	check(guild.get("motto") is String and str(guild.get("motto")).length() > 4, "guild has a motto (%s)" % str(guild.get("motto", "")))
	var sell_rate := float(d.get("sell_rate", 0.0))
	check(absf(sell_rate - 0.4) <= 0.05, "sell rate is about 40%% (%.2f)" % sell_rate)
	check(float(d.get("buy_rate", 0.0)) >= 1.0, "buy rate is at least face value (%.2f)" % float(d.get("buy_rate", 0.0)))

	var shops: Array = d.get("shops", [])
	check(shops.size() == 2, "two merchants are defined (%d)" % shops.size())
	var by_id := {}
	for s in shops:
		if s is Dictionary:
			by_id[str(s.get("id", ""))] = s
	check(by_id.has("trader_an") and by_id.has("herbalist_lin"), "Trader An and Herbalist Lin are the merchants")
	for sid in by_id:
		var stock: Array = by_id[sid].get("stock", [])
		check(stock.size() >= 6 and stock.size() <= 15, "%s has a small stock of %d wares" % [sid, stock.size()])
	var cats := {}
	var stats_seen := {}
	for sid in by_id:
		for e in by_id[sid].get("stock", []):
			var it: Dictionary = item_ids.get(str(e.get("id", "")), {})
			if it.is_empty():
				continue
			cats[str(it.get("category", ""))] = true
			var st: Variant = it.get("stats", {})
			if st is Dictionary:
				for k in st:
					stats_seen[str(k)] = true
	check(cats.has("weapon") and cats.has("armor") and cats.has("tool") and cats.has("consumable"), "stock covers gear (weapon, armor, tool) and consumables (%s)" % str(cats.keys()))
	check(stats_seen.has("water") and stats_seen.has("food") and stats_seen.has("heal"), "stock covers water, food and healing items (%s)" % str(stats_seen.keys()))
	var lin_stock: Array = by_id.get("herbalist_lin", {}).get("stock", [])
	check(lin_stock.size() >= 6, "Herbalist Lin stocks herbs, pills, food and springwater (%d entries)" % lin_stock.size())

	# validator catches broken shops
	var bad := (d as Dictionary).duplicate(true)
	bad.shops[0].stock.append({"id": "no_such_item_xyz", "count": 1})
	bad.shops[1].stock[0].count = 0
	bad.shops.append(bad.shops[0].duplicate(true))
	var bad_errors := Shop.validate_data(bad, item_ids)
	check(not bad_errors.is_empty() and str(bad_errors).contains("no_such_item_xyz") and str(bad_errors).contains("count") and str(bad_errors).contains("duplicate id"), "Shop.validate_data catches unknown items, bad counts and duplicate shops (%s)" % str(bad_errors))

# --- dialogue effect and Trade choices -----------------------------------------------

func _dialogue_tests() -> void:
	var d: Variant = _load_json(SHOPS_PATH)
	var shop_ids := {}
	if d is Dictionary:
		for s in d.get("shops", []):
			if s is Dictionary and s.get("id") is String:
				shop_ids[s.id] = true

	for npc_id in ["trader_an", "herbalist_lin"]:
		var dd := Dialogue.load_file("res://data/dialogue_%s.json" % npc_id)
		check(not dd.is_empty(), "dialogue_%s.json loads and validates" % npc_id)
		if dd.is_empty():
			continue
		var nodes: Dictionary = dd.get("nodes", {})
		var nodes_with_trade := 0
		var bad := 0
		for nid in nodes:
			var node: Dictionary = nodes[nid]
			var choices: Array = node.get("choices", [])
			var found := false
			for ch in choices:
				if not ch is Dictionary:
					continue
				for eff in ch.get("do", []):
					if eff is Dictionary and eff.has("shop"):
						var sid := str(eff.shop)
						if sid == npc_id and str(ch.get("text", "")).begins_with("Trade") and ch.get("next") == null:
							found = true
						if not shop_ids.has(sid) or sid != npc_id:
							bad += 1
			if found:
				nodes_with_trade += 1
		check(nodes_with_trade == nodes.size() and nodes.size() > 0, "dialogue_%s.json offers a Trade choice on every node (%d/%d)" % [npc_id, nodes_with_trade, nodes.size()])
		check(bad == 0, "dialogue_%s.json shop effects name its own merchant (%d bad)" % [npc_id, bad])

		if npc_id == "trader_an":
			# Dialogue.validate checks the shop effect shape
			var d_empty := dd.duplicate(true)
			d_empty.nodes.idle.choices[0].do[0].shop = ""
			check(not Dialogue.validate(d_empty).is_empty() and str(Dialogue.validate(d_empty)).contains("shop"), "Dialogue.validate rejects an empty shop id (%s)" % str(Dialogue.validate(d_empty)))
			var d_num := dd.duplicate(true)
			d_num.nodes.idle.choices[0].do[0].shop = 7
			check(not Dialogue.validate(d_num).is_empty() and str(Dialogue.validate(d_num)).contains("shop"), "Dialogue.validate rejects a non-string shop id")

			# the effect emits shop_requested and ends the dialogue
			var runner := Dialogue.new()
			runner.state = gs
			var seen: Array[String] = []
			runner.shop_requested.connect(func(id: String): seen.append(id))
			var node := runner.start(dd)
			check(not node.is_empty(), "Trade dialogue starts on a real node")
			var cs := runner.choices()
			var ti := _find_choice(cs, "Trade")
			check(ti >= 0, "idle dialogue shows the Trade choice")
			var after := runner.choose(ti)
			check(after.is_empty() and seen.size() == 1 and seen[0] == "trader_an", "choosing Trade emits shop_requested('trader_an') and ends the dialogue (%s)" % str(seen))

	# other NPCs do not carry shop effects
	for other in ["elder_mu", "rival_shu"]:
		var od := Dialogue.load_file("res://data/dialogue_%s.json" % other)
		var has_shop := false
		if not od.is_empty():
			for nid in od.get("nodes", {}):
				for ch in od.nodes[nid].get("choices", []):
					if ch is Dictionary:
						for eff in ch.get("do", []):
							if eff is Dictionary and eff.has("shop"):
								has_shop = true
		check(not has_shop, "dialogue_%s.json has no shop effect" % other)

# --- logic ---------------------------------------------------------------------------

func _logic_tests() -> void:
	_clean_tmp()
	gs.reset_progress()
	gs.caps = 0
	inv.clear()
	var base_shop := Shop.new(Shop.DATA_PATH, "user://shop_test/no_such_stock.json")
	var shop := Shop.new(Shop.DATA_PATH, TMP_STOCK)
	shop.attach(gs)
	var changed := [0]
	shop.changed.connect(func(): changed[0] += 1)

	check(shop.guild_name() == "The Shardscale Guild", "Shop loads the guild name (%s)" % shop.guild_name())
	check(shop.has_shop("trader_an") and shop.has_shop("herbalist_lin") and not shop.has_shop("nobody"), "Shop knows both merchants")
	check(shop.guild_flavour().contains("Shardgate Market"), "Shop exposes the guild flavour")

	# prices from item value: buy at value, sell ~40%
	var tincture_value := float(Game.items().get_item("murky_tincture").get("value", 0))
	check(shop.buy_price("murky_tincture") == int(round(tincture_value)), "buy price is the item value (%d)" % shop.buy_price("murky_tincture"))
	check(shop.sell_price("murky_tincture") == int(floor(tincture_value * 0.4)), "sell price is ~40%% of value (%d of %d)" % [shop.sell_price("murky_tincture"), int(tincture_value)])
	var price_ok := true
	for sid in shop.shop_ids():
		for e in shop.stock_list(sid):
			var iid := str(e.id)
			var bp := int(e.price)
			var sp := shop.sell_price(iid)
			if bp <= 0 or sp <= 0 or sp >= bp:
				price_ok = false
	check(price_ok, "every stocked item has buy price > sell price > 0")
	check(shop.buy_price("no_such_item") == 0, "unknown items have no price")

	# buying spends shards, fills the pack and lowers the stock
	gs.caps = 100
	var stock_before := shop.stock_count("herbalist_lin", "murky_tincture")
	check(stock_before == base_shop.stock_count("herbalist_lin", "murky_tincture"), "stock starts from data/shops.json (%d)" % stock_before)
	var ok := shop.buy("herbalist_lin", "murky_tincture", 1)
	check(ok and gs.caps == 65 and inv.count_of("murky_tincture") == 1 and shop.stock_count("herbalist_lin", "murky_tincture") == stock_before - 1, "buy deducts shards, adds the item and lowers stock (caps=%d, pack=%d, stock=%d)" % [gs.caps, inv.count_of("murky_tincture"), shop.stock_count("herbalist_lin", "murky_tincture")])
	check(changed[0] >= 1, "buy emits changed")

	# not enough shards
	gs.caps = 0
	var inv_before: int = int(inv.count_of("amber_glow_tea"))
	var stock_amber := shop.stock_count("herbalist_lin", "amber_glow_tea")
	check(shop.buy_error("herbalist_lin", "amber_glow_tea", 1) == "no_shards", "buy_error reports no_shards")
	check(not shop.buy("herbalist_lin", "amber_glow_tea", 1) and gs.caps == 0 and inv.count_of("amber_glow_tea") == inv_before and shop.stock_count("herbalist_lin", "amber_glow_tea") == stock_amber, "failed buy leaves shards, pack and stock untouched")

	# unknown shop / item not stocked here
	check(shop.buy_error("nobody", "murky_tincture") == "unknown_shop", "buy_error reports unknown_shop")
	check(shop.buy_error("trader_an", "amber_glow_tea") == "not_stocked", "buy_error reports not_stocked for another merchant's ware")

	# sold out
	gs.caps = 100000
	var lamp_count := shop.stock_count("trader_an", "flickering_flashlight")
	check(lamp_count == 1, "trader's lantern starts with 1 in stock")
	check(shop.buy("trader_an", "flickering_flashlight", 1), "buying the last lantern succeeds")
	var caps_after_lamp: int = int(gs.caps)
	check(shop.stock_count("trader_an", "flickering_flashlight") == 0 and shop.buy_error("trader_an", "flickering_flashlight") == "sold_out", "buy_error reports sold_out once stock is 0")
	check(not shop.buy("trader_an", "flickering_flashlight", 1) and gs.caps == caps_after_lamp, "buying a sold-out item does nothing")
	inv.remove("flickering_flashlight", 99)

	# pack full: fill every slot with a heavy stack (real pack, over MAX_WEIGHT)
	inv.clear()
	for i in inv.slots.size():
		inv.slots[i] = {"id": "twisted_scrap_metal", "count": 10}
	inv.changed.emit()
	check(inv.room_for("stale_bread", 1) == 0 and inv.weight() > float(inv.MAX_WEIGHT), "pack is full (weight %.1f / %.0f, free slots 0)" % [inv.weight(), float(inv.MAX_WEIGHT)])
	check(shop.buy_error("trader_an", "stale_bread", 1) == "pack_full" and not shop.buy("trader_an", "stale_bread", 1), "buy_error reports pack_full and buy refuses")
	inv.clear()

	# selling from the pack earns shards at the sell rate
	gs.caps = 0
	inv.add("murky_tincture", 3)
	var sell_each := shop.sell_price("murky_tincture")
	var sold := shop.sell("trader_an", "murky_tincture", 1)
	check(sold and gs.caps == sell_each and inv.count_of("murky_tincture") == 2, "sell 1 removes one item and pays %d shards (caps=%d, left=%d)" % [sell_each, gs.caps, inv.count_of("murky_tincture")])
	ok = shop.sell("trader_an", "murky_tincture", 2)
	check(ok and gs.caps == sell_each * 3 and inv.count_of("murky_tincture") == 0, "selling the rest pays the full stack (caps=%d)" % gs.caps)
	check(shop.sell_error("trader_an", "murky_tincture", 1) == "not_owned" and not shop.sell("trader_an", "murky_tincture", 1), "selling an item you do not own is refused")
	check(shop.sell_error("nobody", "murky_tincture", 1) == "unknown_shop", "sell_error reports unknown_shop")

	# readable notes cannot be sold
	var readable_id := ""
	for it in Game.items().all_items():
		if bool(it.get("readable", false)):
			readable_id = str(it.get("id", ""))
			break
	check(readable_id != "", "found a readable note item for the not_sellable check")
	if readable_id != "":
		inv.add(readable_id, 1)
		var caps_before_note: int = int(gs.caps)
		check(shop.sell_error("trader_an", readable_id, 1) == "not_sellable" and not shop.sell("trader_an", readable_id, 1) and gs.caps == caps_before_note and inv.count_of(readable_id) == 1, "readable notes are keepsakes and cannot be sold")
		inv.clear()

	# stock persists across Shop instances
	gs.caps = 500
	inv.clear()
	var bread_base := base_shop.stock_count("trader_an", "stale_bread")
	check(shop.buy("trader_an", "stale_bread", 1) and shop.stock_count("trader_an", "stale_bread") == bread_base - 1, "buy lowers stale bread stock to %d" % (bread_base - 1))
	var shop2 := Shop.new(Shop.DATA_PATH, TMP_STOCK)
	check(shop2.stock_count("trader_an", "stale_bread") == bread_base - 1, "a new Shop reads the saved stock back (%d)" % shop2.stock_count("trader_an", "stale_bread"))
	check(shop2.done_at_restock == 0, "saved restock marker starts at 0")

	# a corrupt stock file falls back to the listed stock
	var cf := FileAccess.open(TMP_STOCK, FileAccess.WRITE)
	cf.store_string("not json at all {{{")
	cf.close()
	var shop3 := Shop.new(Shop.DATA_PATH, TMP_STOCK)
	check(shop3.stock_count("trader_an", "stale_bread") == bread_base, "a corrupt stock file falls back to data/shops.json stock")

	# quest_done restocks the shelves and saves it
	check(shop.stock_count("trader_an", "stale_bread") == bread_base - 1, "live shop still has the reduced stock before the quest")
	gs.quests.done.append("q_shop_test_1")
	gs.quest_done.emit("q_shop_test_1")
	check(shop.stock_count("trader_an", "stale_bread") == bread_base, "quest_done restocks stale bread to %d" % bread_base)
	check(shop.done_at_restock == 1, "restock records the quests done count (%d)" % shop.done_at_restock)
	var shop4 := Shop.new(Shop.DATA_PATH, TMP_STOCK)
	check(shop4.stock_count("trader_an", "stale_bread") == bread_base and shop4.done_at_restock == 1, "restocked shelves and marker persist across instances")

	# stock sold while detached restocks on the next attach/sync
	shop4.attach(gs)
	check(shop4.buy("trader_an", "stale_bread", 1) and shop4.stock_count("trader_an", "stale_bread") == bread_base - 1, "shop4 sells one bread")
	gs.quests.done.append("q_shop_test_2")
	shop4.sync_quests()
	check(shop4.stock_count("trader_an", "stale_bread") == bread_base and shop4.done_at_restock == 2, "sync_quests restocks when a quest was completed while detached")

	shop4.detach()
	shop.detach()
	gs.reset_progress()
	gs.caps = 0
	inv.clear()

# --- live UI -------------------------------------------------------------------------

func _advance_to_choices(ui: DialogueUI) -> Array:
	var guard := 0
	while ui.is_open() and guard < 60:
		guard += 1
		var box := ui.get("_choices_box") as VBoxContainer
		var buttons: Array = []
		if box != null:
			for ch in box.get_children():
				if ch is Button and not ch.is_queued_for_deletion():
					buttons.append(ch)
		if not buttons.is_empty():
			return buttons
		ui.advance()
		await frames(1)
	return []

func _pick_choice_text(ui: DialogueUI, prefix: String) -> bool:
	var buttons := await _advance_to_choices(ui)
	var idx := -1
	for i in buttons.size():
		var b := buttons[i] as Button
		if b != null and b.text.find(prefix) != -1:
			idx = i
			break
	if idx < 0:
		return false
	ui.call("_pick", idx)
	return true

func _find_npc(id: String) -> Npc:
	for n in get_nodes_in_group("npc"):
		if str(n.get("npc_id")) == id:
			return n as Npc
	return null

func _find_button(root_node: Node, node_name: String) -> Button:
	var n := root_node.find_child(node_name, true, false)
	return n as Button

func _world_tests() -> void:
	_clean_tmp()
	Shop.reset_shared(TMP_STOCK)
	gs.reset_progress()
	gs.caps = 100
	inv.clear()
	Game.vitals().reset()
	var main := load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(90)
	var ui := get_first_node_in_group("dialogue_ui") as DialogueUI
	var npc := _find_npc("trader_an")
	var player := main.get_node_or_null("Player") as CharacterBody3D
	check(ui != null and npc != null and player != null, "world has DialogueUI, Trader An and the player")
	if ui == null or npc == null or player == null:
		main.queue_free()
		await frames(3)
		return

	var trader_data := Dialogue.load_file("res://data/dialogue_trader_an.json")
	check(not trader_data.is_empty(), "Trader An's dialogue loads")
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var captured_before := Input.mouse_mode
	ui.open(npc, trader_data)
	check(ui.is_open(), "dialogue with Trader An opens")
	var picked := await _pick_choice_text(ui, "Trade")
	check(picked, "Trade choice is offered in the live dialogue")
	await frames(8)
	var shop_ui := get_first_node_in_group("shop_ui") as ShopUI
	check(shop_ui != null and shop_ui.is_open() and shop_ui.visible, "Trade closes the dialogue and opens the shop panel")
	check(not ui.is_open(), "dialogue is closed once the shop panel is up")
	if shop_ui == null or not shop_ui.is_open():
		main.queue_free()
		await frames(3)
		return
	check(shop_ui.shop_id == "trader_an", "shop panel is on Trader An's stall (%s)" % shop_ui.shop_id)
	check((player.process_mode == Node.PROCESS_MODE_DISABLED) or player.get("input_locked") == true, "shop freezes the player while open")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "shop frees the mouse while open")
	var shards_l := shop_ui.find_child("ShardsLabel", true, false) as Label
	check(shards_l != null and shards_l.text.contains("100"), "shop shows the shard balance (%s)" % (shards_l.text if shards_l != null else "missing"))
	check(shop_ui.shop.guild_name() == "The Shardscale Guild", "shop uses the Shardscale Guild data")
	check(shop_ui.find_child("ShopPanel", true, false) != null, "shop panel exists in the UI tree")
	var buy_list := shop_ui.find_child("BuyList", true, false) as VBoxContainer
	var sell_list := shop_ui.find_child("SellList", true, false) as VBoxContainer
	check(buy_list != null and buy_list.get_child_count() >= 6, "shop lists the merchant's stock (%d rows)" % (buy_list.get_child_count() if buy_list != null else -1))

	# item stats use the game's wording ("fog", not "radiation"), reusing InventoryUI._stats
	var water_item := Game.items().get_item("stagnant_water_jug")
	var water_stats: String = shop_ui.call("_stat_line", water_item)
	check(water_stats == InventoryUI._stats(water_item) and water_stats.contains("fog 12") and not water_stats.contains("radiation"), "shop stat line matches InventoryUI._stats and calls radiation 'fog' (%s)" % water_stats)
	var water_btn := _find_button(shop_ui, "Buy_stagnant_water_jug")
	var water_meta := ""
	if water_btn != null and water_btn.get_parent() != null:
		var left_col := water_btn.get_parent().get_child(0) as VBoxContainer
		if left_col != null and left_col.get_child_count() > 1:
			water_meta = (left_col.get_child(1) as Label).text
	check(water_btn != null and water_meta.contains("fog 12") and not water_meta.contains("radiation"), "shop Buy row shows 'fog' for a radiation item (%s)" % water_meta)
	var stats_ok := true
	for sid in Shop.shared().shop_ids():
		for entry in Shop.shared().stock_list(sid):
			if str(shop_ui.call("_stat_line", entry.item)) != InventoryUI._stats(entry.item):
				stats_ok = false
	check(stats_ok, "every stocked item's shop stat line uses InventoryUI._stats")
	var status_l := shop_ui.find_child("StatusLabel", true, false) as Label

	# buy through the real button
	var buy_btn := _find_button(shop_ui, "Buy_stale_bread")
	check(buy_btn != null and not buy_btn.disabled, "Trader An's Buy button for Trail Bread exists and is enabled")
	var bread_before := int(Shop.shared().stock_count("trader_an", "stale_bread"))
	if buy_btn != null:
		buy_btn.pressed.emit()
		await frames(2)
	var bread_price := Shop.shared().buy_price("stale_bread")
	check(gs.caps == 100 - bread_price and inv.count_of("stale_bread") == 1, "Buy button spends %d shards and adds Trail Bread (caps=%d, pack=%d)" % [bread_price, gs.caps, inv.count_of("stale_bread")])
	check(Shop.shared().stock_count("trader_an", "stale_bread") == bread_before - 1, "Buy button lowers the merchant stock (%d -> %d)" % [bread_before, Shop.shared().stock_count("trader_an", "stale_bread")])
	check(status_l != null and status_l.text.contains("Bought Trail Bread"), "shop shows the purchase message (%s)" % (status_l.text if status_l != null else "missing"))
	check(shards_l != null and shards_l.text.contains(str(gs.caps)), "shard balance label updates after buying (%s)" % (shards_l.text if shards_l != null else "missing"))

	# sell through the real button
	var sell_btn := _find_button(shop_ui, "Sell_stale_bread")
	check(sell_btn != null and sell_list != null and sell_list.get_child_count() >= 1, "the pack item appears in the sell list")
	var caps_before_sell: int = int(gs.caps)
	var sell_price := Shop.shared().sell_price("stale_bread")
	if sell_btn != null:
		sell_btn.pressed.emit()
		await frames(2)
	check(gs.caps == caps_before_sell + sell_price and inv.count_of("stale_bread") == 0, "Sell button pays %d shards and removes the item (caps=%d)" % [sell_price, gs.caps])
	check(status_l != null and status_l.text.contains("Sold Trail Bread"), "shop shows the sale message (%s)" % (status_l.text if status_l != null else "missing"))

	# buying without shards shows the error and changes nothing
	gs.caps = 0
	await frames(2)
	var cudgel_btn := _find_button(shop_ui, "Buy_rebar_cudgel")
	check(cudgel_btn != null, "Buy button for Ironwood Cudgel exists")
	if cudgel_btn != null:
		cudgel_btn.pressed.emit()
		await frames(2)
	check(gs.caps == 0 and inv.count_of("rebar_cudgel") == 0 and Shop.shared().stock_count("trader_an", "rebar_cudgel") == 1, "Buy without shards changes nothing")
	check(status_l != null and status_l.text.contains("Not enough spirit shards"), "shop explains the missing shards (%s)" % (status_l.text if status_l != null else "missing"))

	# Esc closes the shop, unlocking the player and restoring the mouse
	var esc := InputEventAction.new()
	esc.action = "ui_cancel"
	esc.pressed = true
	Input.parse_input_event(esc)
	Input.flush_buffered_events()
	await frames(3)
	check(not shop_ui.is_open() and not shop_ui.visible, "Esc closes the shop panel")
	check((player.process_mode != Node.PROCESS_MODE_DISABLED) and player.get("input_locked") != true, "closing the shop unlocks the player")
	check(Input.mouse_mode == captured_before, "closing the shop restores the mouse mode (before=%d after=%d)" % [int(captured_before), int(Input.mouse_mode)])

	# Herbalist Lin's Trade choice opens her stall
	var lin := _find_npc("herbalist_lin")
	var lin_data := Dialogue.load_file("res://data/dialogue_herbalist_lin.json")
	gs.caps = 200
	check(lin != null and not lin_data.is_empty(), "world has Herbalist Lin and her dialogue")
	if lin != null and not lin_data.is_empty():
		ui.open(lin, lin_data)
		var lin_picked := await _pick_choice_text(ui, "Trade")
		await frames(8)
		check(lin_picked and shop_ui.is_open() and shop_ui.shop_id == "herbalist_lin", "Herbalist Lin's Trade choice opens her shop (%s)" % shop_ui.shop_id)
		var herbs_btn := _find_button(shop_ui, "Buy_murky_tincture")
		check(herbs_btn != null, "Lin's shop lists Herbal Tincture")
		if herbs_btn != null:
			herbs_btn.pressed.emit()
			await frames(2)
		check(inv.count_of("murky_tincture") == 1 and gs.caps == 200 - Shop.shared().buy_price("murky_tincture"), "Lin sells an Herbal Tincture for shards")
		shop_ui.close()
		await frames(2)
		check(not shop_ui.is_open(), "shop closes cleanly")

	main.queue_free()
	await frames(3)
