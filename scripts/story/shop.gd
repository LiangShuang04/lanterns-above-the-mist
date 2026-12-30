class_name Shop
extends RefCounted
## The Shardscale Guild's merchant logic: pure data and rules, no nodes, unit-testable.
## Reads data/shops.json (guild flavour, buy/sell rates, each merchant's small stock),
## spends and earns Game.state().caps (spirit shards), moves items through Game.inventory(),
## and keeps the stock in user://shop_stock.json so it survives restarts. When a quest
## completes the merfolk restock their shelves to the listed counts and save again.
## `state`, `inventory` and `catalog` may be overridden for tests; otherwise the real
## autoloads are used through Game. UI lives in shop_ui.gd.

signal changed

const DATA_PATH := "res://data/shops.json"
const STOCK_PATH := "user://shop_stock.json"
const SCRIPTED_STOCK_PATH := "user://shop_stock_scripted.json"
const STOCK_VERSION := 1
const CATEGORIES := ["weapon", "armor", "tool", "consumable", "material", "junk"]

static var _shared: Shop = null

var data: Dictionary = {}
var guild: Dictionary = {}
var shops: Dictionary = {}
var shop_order: Array[String] = []
var buy_rate := 1.0
var sell_rate := 0.4
## shop id -> {item id: count left}
var stock: Dictionary = {}
## How many quests were done when the shelves were last full.
var done_at_restock := 0

## Optional overrides for tests (null = the real autoloads through Game).
var state: Object = null
var inventory: Object = null
var catalog: Object = null
var persist_path := STOCK_PATH
var persist_enabled := true
var _attached_state: Object = null

func _init(data_path := DATA_PATH, persist_override := "") -> void:
	if persist_override != "":
		persist_path = persist_override
	elif scripted():
		persist_path = SCRIPTED_STOCK_PATH
	else:
		persist_path = STOCK_PATH
	load_data(data_path)
	load_stock()

static func scripted() -> bool:
	var loop := Engine.get_main_loop()
	return loop != null and loop.get_script() != null

## The one shop shared by the world; attaches to the current GameState so quests restock it.
static func shared() -> Shop:
	if _shared == null:
		_shared = Shop.new()
	_shared.attach()
	return _shared

## Builds a fresh shared shop (tests pass their own temp stock path; "" = default).
static func reset_shared(path := "") -> Shop:
	if _shared != null:
		_shared.detach()
	_shared = Shop.new(DATA_PATH, path)
	return _shared

static func drop_shared() -> void:
	if _shared != null:
		_shared.detach()
	_shared = null

# --- data ----------------------------------------------------------------------------

func load_data(path: String) -> void:
	guild = {}
	shops = {}
	shop_order = []
	data = {}
	buy_rate = 1.0
	sell_rate = 0.4
	if not FileAccess.file_exists(path):
		push_warning("Shop: missing file %s" % path)
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		push_warning("Shop: %s is not a JSON object" % path)
		return
	data = parsed
	if parsed.get("guild") is Dictionary:
		guild = (parsed.get("guild") as Dictionary).duplicate(true)
	if _num(parsed.get("buy_rate")):
		buy_rate = float(parsed.get("buy_rate"))
	if _num(parsed.get("sell_rate")):
		sell_rate = float(parsed.get("sell_rate"))
	var list: Variant = parsed.get("shops")
	if not list is Array:
		push_warning("Shop: %s has no shops array" % path)
		return
	for raw in list:
		if not raw is Dictionary:
			continue
		var sid := str(raw.get("id", ""))
		if sid == "" or shops.has(sid):
			continue
		var base := {}
		var order: Array = []
		var raw_stock: Variant = raw.get("stock", [])
		if raw_stock is Array:
			for entry in raw_stock:
				if not entry is Dictionary:
					continue
				var iid := str(entry.get("id", ""))
				if iid == "" or base.has(iid):
					continue
				base[iid] = maxi(1, int(entry.get("count", 1)))
				order.append(iid)
		shops[sid] = {
			"id": sid,
			"npc": str(raw.get("npc", sid)),
			"merchant": str(raw.get("merchant", "")),
			"title": str(raw.get("title", "")),
			"greeting": str(raw.get("greeting", "")),
			"stock": base,
			"order": order,
		}
		shop_order.append(sid)

## Checks data/shops.json: guild, rates, unique merchant ids and stock entries that name real
## items. `item_ids` is an id -> item dictionary (empty skips the cross-file checks).
static func validate_data(d: Variant, item_ids := {}) -> PackedStringArray:
	var errors := PackedStringArray()
	if not d is Dictionary:
		errors.append("root must be an object")
		return errors
	var g: Variant = d.get("guild")
	if not g is Dictionary:
		errors.append("guild must be an object")
	else:
		for k in ["id", "name", "flavour"]:
			if not (g as Dictionary).get(k) is String or str((g as Dictionary).get(k, "")).strip_edges().is_empty():
				errors.append("guild.%s must be a non-empty string" % k)
		if (g as Dictionary).has("motto") and not (g as Dictionary).get("motto") is String:
			errors.append("guild.motto must be a string")
	for k in ["buy_rate", "sell_rate"]:
		var v: Variant = d.get(k)
		if not _num(v):
			errors.append("%s must be a number" % k)
		elif k == "sell_rate" and (float(v) <= 0.0 or float(v) > 1.0):
			errors.append("sell_rate must be in (0, 1]")
		elif k == "buy_rate" and (float(v) < 0.5 or float(v) > 3.0):
			errors.append("buy_rate must be in [0.5, 3]")
	var sr := float(d.get("sell_rate")) if _num(d.get("sell_rate")) else 0.4
	var list: Variant = d.get("shops")
	if not list is Array or (list as Array).is_empty():
		errors.append("shops must be a non-empty array")
		return errors
	var seen := {}
	for i in (list as Array).size():
		var s: Variant = list[i]
		var at := "shops[%d]" % i
		if not s is Dictionary:
			errors.append("%s must be an object" % at)
			continue
		if not s.get("id") is String or str(s.get("id", "")).strip_edges().is_empty():
			errors.append("%s: missing id" % at)
		else:
			at = "shop %s" % str(s.id)
			if not str(s.id).is_valid_ascii_identifier() or str(s.id) != str(s.id).to_lower():
				errors.append("%s: id must be lower_snake_case" % at)
			if seen.has(s.id):
				errors.append("%s: duplicate id" % at)
			seen[s.id] = true
		for k in ["npc", "merchant", "title", "greeting"]:
			if not s.get(k) is String or str(s.get(k, "")).strip_edges().is_empty():
				errors.append("%s: '%s' must be a non-empty string" % [at, k])
		var st: Variant = s.get("stock")
		if not st is Array or (st as Array).is_empty():
			errors.append("%s: stock must be a non-empty array" % at)
			continue
		var seen_items := {}
		for j in (st as Array).size():
			var e: Variant = st[j]
			var ea := "%s stock[%d]" % [at, j]
			if not e is Dictionary:
				errors.append("%s must be an object" % ea)
				continue
			var iid := ""
			if not e.get("id") is String or str(e.get("id", "")).strip_edges().is_empty():
				errors.append("%s: missing item id" % ea)
			else:
				iid = str(e.id)
				if seen_items.has(iid):
					errors.append("%s: duplicate item '%s'" % [ea, iid])
				seen_items[iid] = true
				if not item_ids.is_empty() and not item_ids.has(iid):
					errors.append("%s: unknown item '%s'" % [ea, iid])
				elif item_ids.has(iid):
					var it: Dictionary = item_ids[iid]
					if float(it.get("value", 0.0)) * sr <= 0.0:
						errors.append("%s: item '%s' has no value" % [ea, iid])
			var c: Variant = e.get("count")
			if not _num(c) or float(c) != floorf(float(c)) or int(c) < 1 or int(c) > 20:
				errors.append("%s: count must be a whole number in [1, 20]" % ea)
	return errors

static func _num(v: Variant) -> bool:
	return (v is int or v is float) and is_finite(float(v))

# --- queries -------------------------------------------------------------------------

func guild_name() -> String:
	return str(guild.get("name", ""))

func guild_motto() -> String:
	return str(guild.get("motto", ""))

func guild_flavour() -> String:
	return str(guild.get("flavour", ""))

func has_shop(shop_id: String) -> bool:
	return shops.has(shop_id)

func shop_ids() -> Array:
	return shop_order.duplicate()

func shop_info(shop_id: String) -> Dictionary:
	if not shops.has(shop_id):
		return {}
	return (shops[shop_id] as Dictionary).duplicate(true)

func stock_count(shop_id: String, item_id: String) -> int:
	if not stock.has(shop_id):
		return 0
	return int((stock[shop_id] as Dictionary).get(item_id, 0))

func _item(item_id: String) -> Dictionary:
	var db: Object = catalog if catalog != null else Game.items()
	if db == null or not db.has_method("get_item"):
		return {}
	var v: Variant = db.call("get_item", item_id)
	return v if v is Dictionary else {}

func item_info(item_id: String) -> Dictionary:
	return _item(item_id)

func _inv() -> Object:
	return inventory if inventory != null else Game.inventory()

func _st() -> Object:
	return state if state != null else Game.state()

func buy_price(item_id: String) -> int:
	var item := _item(item_id)
	if item.is_empty():
		return 0
	return maxi(1, roundi(float(item.get("value", 0.0)) * buy_rate))

func sell_price(item_id: String) -> int:
	var item := _item(item_id)
	if item.is_empty():
		return 0
	return maxi(1, floori(float(item.get("value", 0.0)) * sell_rate))

## The merchant's wares in listed order: {id, item, count, max, price}.
func stock_list(shop_id: String) -> Array:
	var out: Array = []
	if not shops.has(shop_id):
		return out
	var def: Dictionary = shops[shop_id]
	for iid in def.order:
		var item := _item(str(iid))
		if item.is_empty():
			continue
		out.append({
			"id": str(iid),
			"item": item,
			"count": stock_count(shop_id, str(iid)),
			"max": int((def.stock as Dictionary).get(iid, 0)),
			"price": buy_price(str(iid)),
		})
	return out

func is_sellable(item: Dictionary) -> bool:
	return not item.is_empty() and not bool(item.get("readable", false))

## What the pack can sell, one row per item id, in pack order: {id, item, count, price, sellable}.
func pack_sell_list() -> Array:
	var out: Array = []
	var inv_obj := _inv()
	if inv_obj == null:
		return out
	var slots: Variant = inv_obj.get("slots")
	if not slots is Array:
		return out
	var seen := {}
	for s in slots:
		if not s is Dictionary or (s as Dictionary).is_empty():
			continue
		var iid := str(s.get("id", ""))
		if iid == "" or seen.has(iid):
			continue
		seen[iid] = true
		var item := _item(iid)
		if item.is_empty():
			continue
		var count := 0
		for s2 in slots:
			if s2 is Dictionary and str(s2.get("id", "")) == iid:
				count += int(s2.get("count", 0))
		out.append({
			"id": iid,
			"item": item,
			"count": count,
			"price": sell_price(iid),
			"sellable": is_sellable(item),
		})
	return out

# --- trading -------------------------------------------------------------------------

## "" when the purchase can go through, otherwise the reason.
func buy_error(shop_id: String, item_id: String, count := 1) -> String:
	if count < 1:
		return "bad_count"
	if not shops.has(shop_id):
		return "unknown_shop"
	if not (shops[shop_id].stock as Dictionary).has(item_id):
		return "not_stocked"
	if _item(item_id).is_empty():
		return "unknown_item"
	if stock_count(shop_id, item_id) < count:
		return "sold_out"
	var st := _st()
	if st == null:
		return "no_state"
	var caps_v: Variant = st.get("caps")
	var caps := int(caps_v) if caps_v != null else 0
	if caps < buy_price(item_id) * count:
		return "no_shards"
	var pack := _inv()
	if pack == null or not pack.has_method("room_for") or int(pack.call("room_for", item_id, count)) < count:
		return "pack_full"
	return ""

## Buys `count` of a stocked item: shards -> merchant, item -> pack, stock down, saved.
func buy(shop_id: String, item_id: String, count := 1) -> bool:
	if buy_error(shop_id, item_id, count) != "":
		return false
	var pack := _inv()
	var got: int = int(pack.call("add", item_id, count))
	if got <= 0:
		return false
	var st := _st()
	var caps_v: Variant = st.get("caps")
	var caps := int(caps_v) if caps_v != null else 0
	st.set("caps", maxi(0, caps - buy_price(item_id) * got))
	var shop_stock: Dictionary = stock[shop_id]
	shop_stock[item_id] = maxi(0, int(shop_stock.get(item_id, 0)) - got)
	save_stock()
	changed.emit()
	return got == count

## "" when the sale can go through, otherwise the reason.
func sell_error(shop_id: String, item_id: String, count := 1) -> String:
	if count < 1:
		return "bad_count"
	if not shops.has(shop_id):
		return "unknown_shop"
	var item := _item(item_id)
	if item.is_empty():
		return "unknown_item"
	if not is_sellable(item):
		return "not_sellable"
	var pack := _inv()
	if pack == null or not pack.has_method("count_of") or int(pack.call("count_of", item_id)) < count:
		return "not_owned"
	if _st() == null:
		return "no_state"
	return ""

## Sells `count` from the pack at the Guild's sell rate (about 40% of value).
func sell(shop_id: String, item_id: String, count := 1) -> bool:
	if sell_error(shop_id, item_id, count) != "":
		return false
	var pack := _inv()
	var removed: int = int(pack.call("remove", item_id, count))
	if removed <= 0:
		return false
	var st := _st()
	var caps_v: Variant = st.get("caps")
	var caps := int(caps_v) if caps_v != null else 0
	st.set("caps", maxi(0, caps + sell_price(item_id) * removed))
	changed.emit()
	return removed == count

# --- stock: persistence and restock --------------------------------------------------

func _base_all() -> Dictionary:
	var out := {}
	for sid in shops:
		var base := {}
		var def: Dictionary = shops[sid]
		for iid in def.stock:
			base[iid] = int((def.stock as Dictionary)[iid])
		out[sid] = base
	return out

func load_stock() -> void:
	stock = _base_all()
	done_at_restock = 0
	if not persist_enabled or persist_path == "" or not FileAccess.file_exists(persist_path):
		return
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(persist_path)) != OK or not json.data is Dictionary:
		return
	var parsed: Variant = json.data
	if int(parsed.get("version", 0)) != STOCK_VERSION:
		return
	var saved: Variant = parsed.get("stock")
	if saved is Dictionary:
		for sid in stock:
			var sv: Variant = (saved as Dictionary).get(sid)
			if not sv is Dictionary:
				continue
			for iid in stock[sid]:
				var c: Variant = (sv as Dictionary).get(iid)
				if _num(c):
					stock[sid][iid] = clampi(int(c), 0, int((shops[sid].stock as Dictionary)[iid]))
	var done_v: Variant = parsed.get("done_at_restock", 0)
	if _num(done_v):
		done_at_restock = maxi(0, int(done_v))

func save_stock() -> bool:
	if not persist_enabled or persist_path == "":
		return false
	var payload := {"version": STOCK_VERSION, "done_at_restock": done_at_restock, "stock": stock}
	var dir := persist_path.get_base_dir()
	if dir != "" and dir != "user://" and dir != "res://":
		DirAccess.make_dir_recursive_absolute(dir)
	var tmp := persist_path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(payload, "\t"))
	f.flush()
	f.close()
	var err := DirAccess.rename_absolute(tmp, persist_path)
	if err != OK:
		DirAccess.remove_absolute(persist_path)
		err = DirAccess.rename_absolute(tmp, persist_path)
	if err != OK:
		DirAccess.remove_absolute(tmp)
	return err == OK

func restock_all() -> void:
	for sid in stock:
		for iid in stock[sid]:
			stock[sid][iid] = int((shops[sid].stock as Dictionary)[iid])
	changed.emit()

func restock_shop(shop_id: String) -> void:
	if not stock.has(shop_id):
		return
	for iid in stock[shop_id]:
		stock[shop_id][iid] = int((shops[shop_id].stock as Dictionary)[iid])
	changed.emit()

## Hooks quest completion on the state (null = current Game.state()) and syncs stock.
func attach(state_obj: Object = null) -> void:
	var st := state_obj if state_obj != null else _st()
	if st != _attached_state:
		_disconnect_state()
		_attached_state = st
		if st != null and st.has_signal("quest_done"):
			var cb := Callable(self, "_on_state_quest_done")
			if not st.is_connected("quest_done", cb):
				st.connect("quest_done", cb)
	sync_quests()

func detach() -> void:
	_disconnect_state()

func _disconnect_state() -> void:
	if _attached_state != null and is_instance_valid(_attached_state):
		var cb := Callable(self, "_on_state_quest_done")
		if _attached_state.has_signal("quest_done") and _attached_state.is_connected("quest_done", cb):
			_attached_state.disconnect("quest_done", cb)
	_attached_state = null

func _on_state_quest_done(_quest_id: String = "") -> void:
	restock_all()
	done_at_restock = _quests_done_count()
	save_stock()

## Restocks when quests were completed while no shop was listening; never restocks on load.
func sync_quests() -> void:
	var n := _quests_done_count()
	if n > done_at_restock:
		restock_all()
		done_at_restock = n
		save_stock()
	elif n < done_at_restock:
		done_at_restock = n

func _quests_done_count() -> int:
	var st := _st()
	if st == null:
		return 0
	var q: Variant = st.get("quests")
	if q == null:
		return 0
	var done: Variant = q.get("done")
	if done is Array:
		return (done as Array).size()
	return 0
