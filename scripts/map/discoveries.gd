class_name Discoveries
extends Node
## Points of interest for the maps: spirit springs, caves and sect sites for one world.
## Places come from two sources: hand-placed sites in data/map_poi.json (names fitting
## data/lore.json) and things the world really builds (nodes in groups spring / cave /
## temple / water or named Spring, Cave, Temple..., duck-typed and deduplicated by spot).
## A place stays hidden until the player walks within discover_radius (12 m) of it, or
## Spirit Sense shows a faint "?" over it. Finding one shows a calligraphy banner, puts
## its own ink glyph on the minimap and the scroll, grants duck-typed insight (the same
## chain FastTravel uses) and persists it in user://map_poi.cfg. Sitting within
## spring_radius (2 m) of a discovered spring restores health and qi through any
## duck-typed API, with a cooldown. Created by MapUI.install; owned on MapData.discoveries.

signal poi_discovered(id: String, display_name: String, kind: String)
signal rested(kind: String)

const DATA_PATH := "res://data/map_poi.json"
const TICK := 0.15
const KIND_MARKER := {"spring": "poi_spring", "cave": "poi_cave", "sect": "poi_sect"}
const KIND_LABEL := {"spring": "Spirit Spring", "cave": "Mist Cave", "sect": "Sect Site"}
const KIND_GROUPS := {
	"spring": ["spring", "poi_spring", "spirit_spring", "water", "water_spring"],
	"cave": ["cave", "poi_cave", "cavern"],
	"sect": ["sect", "sect_site", "poi_sect", "temple", "shrine", "pagoda"],
}
const KIND_NAMES := {
	"spring": ["spring", "spirit_spring", "spiritspring", "water_spring", "spring_site", "water"],
	"cave": ["cave", "cavern", "cavemouth", "caveentrance", "cave_mouth", "cave_entrance"],
	"sect": ["temple", "shrine", "sect", "sectsite", "sect_site", "pagoda", "sect_gate"],
}

## One point of interest on the maps. `node` (optional) moves it: its position is read live.
class Poi:
	var id := ""
	var kind := ""
	var name := ""
	var pos := Vector2.ZERO
	var node: Node3D
	var discovered := false
	var mark: MapData.Mark
	var hint: MapData.Mark
	var hint_left := 0.0

## Tests point this elsewhere so they never touch the player's own file.
const PROD_CFG := "user://map_poi.cfg"
static var default_cfg_path := PROD_CFG

var cfg_path := ""
var pois: Array[Poi] = []
var world: Node3D
var player: Node3D
var data: MapData
var discover_radius := 12.0
var spring_radius := 2.0
var rest_cooldown := 8.0
var spring_heal := 8.0
var spring_qi := 12.0
var insight := 15
var hint_time := 60.0
var rest_cooldown_left := 0.0
var last_toast := ""
var banner: PanelContainer
var banner_top: Label
var banner_label: Label

var _places: Array[Dictionary] = []
var _by_id := {}
var _default_names := {}
var _discover_r2 := 144.0
var _spring_r2 := 4.0
var _tick := 0.0
var _banner_tween: Tween
var _own_banner_queue: BannerQueue

func setup(world_node: Node3D, who: Node3D, map_data: MapData) -> void:
	world = world_node
	player = who
	data = map_data
	name = "Discoveries"
	if cfg_path == "":
		cfg_path = default_cfg_path
	_load_data()
	_build_ui()
	rescan()
	if data:
		data.discoveries = self
	_tick = 0.0

# ---------------------------------------------------------------- data

func _load_data() -> void:
	_places.clear()
	_default_names.clear()
	var parsed: Variant = _json(DATA_PATH)
	if not (parsed is Dictionary):
		return
	discover_radius = maxf(float(parsed.get("discover_radius", discover_radius)), 1.0)
	spring_radius = maxf(float(parsed.get("spring_radius", spring_radius)), 0.25)
	rest_cooldown = maxf(float(parsed.get("rest_cooldown", rest_cooldown)), 0.0)
	spring_heal = maxf(float(parsed.get("spring_heal", spring_heal)), 0.0)
	spring_qi = maxf(float(parsed.get("spring_qi", spring_qi)), 0.0)
	insight = maxi(int(parsed.get("insight", insight)), 0)
	hint_time = maxf(float(parsed.get("hint_time", hint_time)), 1.0)
	_discover_r2 = discover_radius * discover_radius
	_spring_r2 = spring_radius * spring_radius
	var dn = parsed.get("default_names", {})
	if dn is Dictionary:
		for k in dn:
			_default_names[str(k)] = str(dn[k])
	var list = parsed.get("places", [])
	if not (list is Array):
		return
	for raw in list:
		if not (raw is Dictionary):
			continue
		var kind := str(raw.get("kind", ""))
		var id := str(raw.get("id", ""))
		var nm := str(raw.get("name", ""))
		var at: Array = raw.get("position", [])
		if not KIND_MARKER.has(kind) or id == "" or nm == "" or at.size() < 2:
			continue
		var x := float(at[0])
		var y := float(at[1])
		if not (is_finite(x) and is_finite(y)) or absf(x) > 63.5 or absf(y) > 63.5:
			continue
		_places.append({"id": id, "kind": kind, "name": nm, "pos": Vector2(x, y)})

static func _json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	return JSON.parse_string(f.get_as_text()) if f else null

## Rebuilds the place list from data/map_poi.json and the world, keeping discoveries.
func rescan() -> void:
	var old := {}
	for p in pois:
		old[p.id] = p
	pois.clear()
	_by_id.clear()
	_build_from_data()
	_scan_world()
	for p in pois:
		if old.has(p.id):
			var op: Poi = old[p.id]
			p.discovered = op.discovered
			p.mark = op.mark
			if p.mark != null:
				p.mark.node = p.node if is_instance_valid(p.node) else null
			old.erase(p.id)
	for id in old:
		var gone: Poi = old[id]
		if gone.hint != null:
			_drop_hint(gone)
		if gone.mark != null and data:
			data.remove_marker(gone.mark)
	load_cfg()

func _build_from_data() -> void:
	for raw in _places:
		var id := str(raw.id)
		if _by_id.has(id):
			continue
		_append_poi(id, str(raw.kind), str(raw.name), raw.pos, null)

func _append_poi(id: String, kind: String, nm: String, pos: Vector2, node: Node3D) -> void:
	var p := Poi.new()
	p.id = id
	p.kind = kind
	p.name = _unique_name(nm)
	p.pos = pos
	p.node = node
	pois.append(p)
	_by_id[id] = p

func _unique_name(base: String) -> String:
	var taken := false
	for p in pois:
		if p.name == base:
			taken = true
			break
	if not taken:
		return base
	for i in range(2, 100):
		var cand := "%s %s" % [base, _roman(i)]
		taken = false
		for p in pois:
			if p.name == cand:
				taken = true
				break
		if not taken:
			return cand
	return base

static func _roman(n: int) -> String:
	const ONES := ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX"]
	if n > 0 and n < ONES.size():
		return ONES[n]
	return str(n)

# ---------------------------------------------------------------- world scan

func _scan_world() -> void:
	if world == null or not is_instance_valid(world):
		return
	_walk(world)

func _walk(n: Node) -> void:
	if n is Node3D:
		var kind := kind_of_node(n)
		if kind != "":
			_add_world_poi(n as Node3D, kind)
	for c in n.get_children():
		_walk(c)

## The kind a world node stands for (spring / cave / sect), or "" — duck-typed by group,
## meta "poi_kind", or node name. SpringArm3D and Waterfall0 never match.
static func kind_of_node(node: Node) -> String:
	for g in node.get_groups():
		var gl := str(g).to_lower()
		for kind in KIND_GROUPS:
			if KIND_GROUPS[kind].has(gl):
				return kind
	if node.has_meta("poi_kind"):
		var mk := str(node.get_meta("poi_kind"))
		if KIND_MARKER.has(mk):
			return mk
	var nm := str(node.name).to_lower()
	for kind in KIND_NAMES:
		for token in KIND_NAMES[kind]:
			if _name_matches(nm, str(token)):
				return kind
	return ""

static func _name_matches(nm: String, token: String) -> bool:
	if nm == token:
		return true
	if not nm.begins_with(token):
		return false
	var rest := nm.substr(token.length())
	if rest == "":
		return true
	var c := rest[0]
	return c == "_" or c == "-" or c >= "0" and c <= "9"

func _add_world_poi(node: Node3D, kind: String) -> void:
	if not node.is_inside_tree():
		return
	var pos := Vector2(node.global_position.x, node.global_position.z)
	for p in pois:
		if p.kind == kind and p.pos.distance_squared_to(pos) < 6.25:
			return
	var path := str(world.get_path_to(node)) if world else str(node.name)
	var id := "world:%s:%s" % [kind, path]
	var nm := _world_name(node, kind)
	_append_poi(id, kind, nm, pos, node)

func _world_name(node: Node, kind: String) -> String:
	for key in ["poi_name", "display_name", "label"]:
		if node.has_meta(key):
			var v := str(node.get_meta(key)).strip_edges()
			if v != "":
				return v
	if "poi_name" in node:
		var pn = node.get("poi_name")
		if pn is String and str(pn).strip_edges() != "":
			return str(pn).strip_edges()
	if "display_name" in node:
		var dn = node.get("display_name")
		if dn is String and str(dn).strip_edges() != "":
			return str(dn).strip_edges()
	var base := str(_default_names.get(kind, KIND_LABEL.get(kind, kind)))
	return base

# ---------------------------------------------------------------- persistence

func load_cfg() -> void:
	if cfg_path == "":
		cfg_path = default_cfg_path
	if data != null and data.uses_slot_store:
		return
	if cfg_path == "" or not FileAccess.file_exists(cfg_path):
		return
	var cfg := ConfigFile.new()
	if cfg.load(cfg_path) != OK:
		return
	for p in pois:
		if not p.discovered and bool(cfg.get_value("discovered", p.id, false)):
			p.discovered = true
			_place_marker(p)

func save_cfg() -> bool:
	if cfg_path == "":
		cfg_path = default_cfg_path
	if data != null and data.uses_slot_store:
		# Slot state is written with the save (MapData listens to GameState.saved), so
		# changes after loading a slot never clobber that slot's file before it is saved.
		return true
	var cfg := ConfigFile.new()
	for p in pois:
		if p.discovered:
			cfg.set_value("discovered", p.id, true)
	return cfg.save(cfg_path) == OK

## The discovery state as plain data, for the save-slot sidecar (MapData).
func to_state() -> Dictionary:
	var ids: Array = []
	for p in pois:
		if p.discovered:
			ids.append(p.id)
	return {"discovered": ids}

## Replaces the discovered places and their markers with saved state.
func apply_state(d: Dictionary) -> void:
	_banner_queue().cancel_all()
	var want := {}
	for id in d.get("discovered", []):
		want[str(id)] = true
	for p in pois:
		_drop_hint(p)
		if want.has(p.id):
			if not p.discovered:
				p.discovered = true
				_place_marker(p)
		else:
			p.discovered = false
			if p.mark != null and data != null:
				data.remove_marker(p.mark)
			p.mark = null

func _place_marker(p: Poi) -> void:
	if p.mark != null or data == null:
		return
	var at := p.pos
	if is_instance_valid(p.node) and p.node.is_inside_tree():
		at = Vector2(p.node.global_position.x, p.node.global_position.z)
		p.pos = at
	var type := str(KIND_MARKER.get(p.kind, "poi_sect"))
	p.mark = data.add_marker(type, Vector3(at.x, 0.0, at.y), p.name, "poi:" + p.id)
	if p.mark != null and is_instance_valid(p.node):
		p.mark.node = p.node

# ---------------------------------------------------------------- discovery

func total_count() -> int:
	return pois.size()

func discovery_count() -> int:
	var n := 0
	for p in pois:
		if p.discovered:
			n += 1
	return n

func discover_id(id: String) -> bool:
	if not _by_id.has(id):
		return false
	for i in pois.size():
		if pois[i].id == id:
			return discover(i)
	return false

func discover(i: int) -> bool:
	if i < 0 or i >= pois.size():
		return false
	var p := pois[i]
	if p.discovered:
		return false
	p.discovered = true
	_drop_hint(p)
	_place_marker(p)
	save_cfg()
	poi_discovered.emit(p.id, p.name, p.kind)
	_show_banner(p)
	_grant_insight(p)
	notify("Discovered: %s" % p.name)
	var at := Vector3(p.pos.x, 0.0, p.pos.y)
	if is_instance_valid(player):
		at.y = player.global_position.y
	Game.sfx("map_ping", at)
	return true

## Same duck-typed insight chain FastTravel._grant_insight uses.
func _grant_insight(p: Poi) -> bool:
	var loop := Engine.get_main_loop()
	if not (loop is SceneTree):
		return false
	var root := (loop as SceneTree).root
	var at := player.global_position if is_instance_valid(player) else Vector3.INF
	var prog := root.get_node_or_null("Progression")
	if prog and prog.has_method("add_xp"):
		prog.call("add_xp", insight, "discover_poi", at)
		return true
	var st := Game.state()
	if st:
		for m in ["grant_insight", "add_insight"]:
			if st.has_method(m):
				st.call(m, insight, p.name)
				return true
		if st.has_method("add_xp"):
			st.call("add_xp", insight, "discover_poi", at)
			return true
	return false

# ---------------------------------------------------------------- spirit sense hints

## Spirit Sense cast: shows a faint "?" over each still-hidden place within `reach`.
## Returns how many places were hinted.
func reveal_hints(origin := Vector3.INF, reach := 35.0) -> int:
	if not is_instance_valid(player):
		return 0
	var o := player.global_position if origin == Vector3.INF else origin
	var ox := o.x
	var oz := o.z
	var r2 := reach * reach
	var n := 0
	for p in pois:
		if p.discovered:
			continue
		var at := p.pos
		if is_instance_valid(p.node) and p.node.is_inside_tree():
			at = Vector2(p.node.global_position.x, p.node.global_position.z)
			p.pos = at
		var dx := at.x - ox
		var dz := at.y - oz
		if dx * dx + dz * dz <= r2:
			if p.hint == null and data:
				p.hint = data.add_marker("poi_hint", Vector3(at.x, 0.0, at.y), "", "hint:" + p.id)
				if p.hint != null and is_instance_valid(p.node):
					p.hint.node = p.node
			p.hint_left = hint_time
			n += 1
	return n

func _drop_hint(p: Poi) -> void:
	if p.hint != null:
		if data:
			data.remove_marker(p.hint)
		p.hint = null
	p.hint_left = 0.0

func _update_hints(delta: float) -> void:
	for p in pois:
		if p.hint != null:
			p.hint_left -= delta
			if p.hint_left <= 0.0:
				_drop_hint(p)

func hint_count() -> int:
	var n := 0
	for p in pois:
		if p.hint != null:
			n += 1
	return n

# ---------------------------------------------------------------- per-frame

func _process(delta: float) -> void:
	step(delta)

## Advances hint timers, rest cooldown and proximity discovery by `delta` seconds. Tests
## call this directly (with _process turned off) so timing never depends on wall-clock.
func step(delta: float) -> void:
	if rest_cooldown_left > 0.0:
		rest_cooldown_left = maxf(0.0, rest_cooldown_left - delta)
	_update_hints(delta)
	_tick -= delta
	if _tick > 0.0:
		return
	_tick = TICK
	_sense()

func _sense() -> void:
	if not is_instance_valid(player):
		return
	var pp := player.global_position
	var px := pp.x
	var pz := pp.z
	var i := 0
	var n := pois.size()
	while i < n:
		var p := pois[i]
		if not p.discovered:
			var at := _live_pos(p)
			var dx := at.x - px
			var dz := at.y - pz
			if dx * dx + dz * dz <= _discover_r2:
				discover(i)
		i += 1
	if rest_cooldown_left <= 0.0:
		i = 0
		while i < n:
			var p := pois[i]
			if p.discovered and p.kind == "spring":
				var at := _live_pos(p)
				var dx := at.x - px
				var dz := at.y - pz
				if dx * dx + dz * dz <= _spring_r2 and _rest(p):
					rest_cooldown_left = rest_cooldown
					rested.emit(p.kind)
					notify("The spring's cool water restores you.")
					Game.sfx("use_item", pp)
					break
			i += 1

func _live_pos(p: Poi) -> Vector2:
	if is_instance_valid(p.node) and p.node.is_inside_tree():
		p.pos = Vector2(p.node.global_position.x, p.node.global_position.z)
	return p.pos

## Restores health and qi through any duck-typed API on the vitals, backend state, player
## or Spells node. Returns true when anything actually rose.
func _rest(_p: Poi) -> bool:
	var did := false
	var checks: Array = [Game.vitals(), Game.state(), player]
	var spells := get_tree().root.get_node_or_null("Spells")
	if spells:
		checks.append(spells)
	for node in checks:
		if not (node is Object):
			continue
		if node.has_method("restore_health"):
			node.call("restore_health", spring_heal)
			did = true
		elif node.has_method("heal"):
			node.call("heal", spring_heal)
			did = true
		elif "health" in node:
			var h = node.get("health")
			if (h is float or h is int) and not ("dead" in node and bool(node.get("dead"))):
				var mx := 100.0
				if "max_health" in node:
					var m = node.get("max_health")
					if (m is float or m is int) and float(m) > 0.0:
						mx = float(m)
				var cur := float(h)
				var nxt := minf(mx, cur + spring_heal)
				if nxt > cur + 0.0001:
					node.set("health", nxt)
					if node.has_signal("changed"):
						node.emit_signal("changed")
					did = true
		if node.has_method("restore_qi"):
			node.call("restore_qi", spring_qi)
			did = true
		elif node.has_method("add_qi"):
			node.call("add_qi", spring_qi)
			did = true
		elif node.has_method("grant_qi"):
			node.call("grant_qi", spring_qi)
			did = true
		elif "qi" in node:
			var q = node.get("qi")
			if q is float or q is int:
				var qmax := 100.0
				if "max_qi" in node:
					var mq = node.get("max_qi")
					if (mq is float or mq is int) and float(mq) > 0.0:
						qmax = float(mq)
				var curq := float(q)
				var nxtq := minf(qmax, curq + spring_qi)
				if nxtq > curq + 0.0001:
					node.set("qi", nxtq)
					if node.has_signal("qi_changed"):
						node.emit_signal("qi_changed", nxtq, qmax)
					elif node.has_signal("changed"):
						node.emit_signal("changed")
					did = true
	return did

func notify(text: String) -> void:
	last_toast = text
	if not is_instance_valid(player):
		return
	var hands := player.get_node_or_null("Interactor")
	if hands and hands.has_method("show_toast"):
		hands.call("show_toast", text)

# ---------------------------------------------------------------- banner

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.name = "DiscoveryBannerLayer"
	layer.layer = 9
	add_child(layer)
	var root := Control.new()
	root.name = "DiscoveryBannerRoot"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)
	banner = PanelContainer.new()
	banner.name = "DiscoveryBanner"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.93, 0.89, 0.80, 0.94)
	sb.border_color = Color(MapArt.INK, 0.85)
	sb.set_border_width_all(1)
	sb.content_margin_left = 34.0
	sb.content_margin_right = 34.0
	sb.content_margin_top = 9.0
	sb.content_margin_bottom = 11.0
	banner.add_theme_stylebox_override("panel", sb)
	banner.anchor_left = 0.5
	banner.anchor_right = 0.5
	banner.anchor_top = 0.0
	banner.anchor_bottom = 0.0
	banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(banner)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 0)
	banner.add_child(col)
	banner_top = Label.new()
	banner_top.text = "DISCOVERED"
	banner_top.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var caps := FontVariation.new()
	caps.base_font = MapArt.serif()
	caps.spacing_glyph = 5
	banner_top.add_theme_font_override("font", caps)
	banner_top.add_theme_font_size_override("font_size", 12)
	banner_top.add_theme_color_override("font_color", MapArt.RED_INK)
	col.add_child(banner_top)
	banner_label = Label.new()
	banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner_label.add_theme_font_override("font", MapArt.serif())
	banner_label.add_theme_font_size_override("font_size", 30)
	banner_label.add_theme_color_override("font_color", MapArt.INK)
	col.add_child(banner_label)
	var rule := ColorRect.new()
	rule.color = Color(MapArt.RED_INK, 0.7)
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(rule)
	banner.visible = false
	banner.modulate.a = 0.0

func _show_banner(p: Poi) -> void:
	if banner == null:
		return
	var kind_text := str(KIND_LABEL.get(p.kind, "Place")).to_upper()
	_banner_queue().request(self, "DISCOVERED  ·  " + kind_text, p.name)

## The map's banners share one FIFO (on the MapData node) so they never show together.
func _banner_queue() -> BannerQueue:
	if data != null and is_instance_valid(data):
		var q = data.get_meta("map_banner_queue") if data.has_meta("map_banner_queue") else null
		if not (q is BannerQueue):
			q = BannerQueue.new()
			data.set_meta("map_banner_queue", q)
		return q as BannerQueue
	if _own_banner_queue == null:
		_own_banner_queue = BannerQueue.new()
	return _own_banner_queue

## Lays the banner out for its text without showing it (queued banners stay measured).
func _prepare_banner(top: String, main_text: String) -> void:
	if banner == null:
		return
	banner_top.text = top
	banner_label.text = main_text
	banner.reset_size()
	var col := banner.get_child(0) if banner.get_child_count() > 0 else null
	if not banner.visible and col is Container:
		col.queue_sort()
		banner_label.position = Vector2(0.0, banner_top.get_minimum_size().y)
	var w := banner.size.x
	var h := banner.size.y
	banner.offset_left = -w * 0.5
	banner.offset_right = w * 0.5
	banner.offset_top = 150.0
	banner.offset_bottom = 150.0 + h

## Called by BannerQueue when it is this banner's turn. Returns the duration Tween.
func _present_banner(top: String, main_text: String) -> Tween:
	if banner == null:
		return null
	_prepare_banner(top, main_text)
	banner.visible = true
	banner.modulate.a = 0.0
	if _banner_tween and _banner_tween.is_valid():
		_banner_tween.kill()
	_banner_tween = create_tween()
	_banner_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_banner_tween.tween_property(banner, "modulate:a", 1.0, 0.45)
	_banner_tween.tween_interval(2.4)
	_banner_tween.tween_property(banner, "modulate:a", 0.0, 0.7)
	return _banner_tween
