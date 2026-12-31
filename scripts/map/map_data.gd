class_name MapData
extends Node
## What the minimap and the full map show, gathered once per world and kept up to date:
##   - marker types from data/map_markers.json (label, glyph, colour, priority),
##   - the fixed places: ruin footprints, the landmarks.json sites, car wrecks and barrel
##     dumps (Dressing.spots), the region names and scribbled notes of data/map_layout.json,
##   - the living things, refreshed once a second: enemies (group "enemy"), loot (group
##     "pickup", by rarity), quest targets, Game.state().map_markers() if the backend has it,
##   - the fog of war: Game.state().explored (64×64 cells over ±64 m, 1 = seen) when the
##     backend has it, else a grid of our own; cells within REVEAL m of the player open up,
##   - where the player last died, and waypoints / extra markers (add_marker).
## World (x, z) is map (x, y): north is -Z, up on the map, as on the compass.

signal revealed
signal markers_changed
signal rumor_heard(beast_id: String, line: String)

const MARKERS_PATH := "res://data/map_markers.json"
const SENSE_TYPES := {
	"sense_herb": ["Spirit Sense", "herb"],
	"sense_beast": ["Spirit Sense", "beast"],
	"sense_demon": ["Spirit Sense", "demon"],
	"sense_array": ["Spirit Sense", "diamond"],
}
const LAYOUT_PATH := "res://data/map_layout.json"
const LANDMARKS_PATH := "res://data/landmarks.json"
const NAME_MAP_PATH := "res://data/name_map.json"
const HALF := 64.0          # the map covers [-HALF, HALF) in x and z
const FOG_N := 64           # fog cells per side (2 m each)
const REVEAL := 20.0        # metres revealed around the player
const ENEMY_NEAR := 25.0    # enemies show within this, or when alerted
const LOOT_NEAR := 15.0     # loot shows within this
const CALM := ["idle", "patrol", "dead"]
const RUMOR_KINGS := ["mistsea_ray", "hollow_antler_king", "stormknot_elder"]
const RUMOR_ROUND_M := 4.0  # a rumour records the king's area on a grid this wide (not a live tracker)
const RUMOR_AREA_M := 3.0   # radius drawn round a rumour mark
const COMPASS_8 := ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]

## One thing on the map. `node` (optional) moves it: its position is read on refresh.
class Mark:
	var type := ""
	var pos := Vector2.ZERO
	var label := ""
	var id := ""
	var node: Node3D
	var t := 0          # index into MapData.types

var types := {}                    # type -> {label, glyph, color: Color, priority}
var type_list: Array[String] = []  # in file order (the legend)
var site_names := {}               # old site/landmark/ruin name -> new name (data/name_map.json "sites")
var info := {}                     # map_title, legend_title, fog_hint
var ruins: Array[Rect2] = []       # footprints (x, z)
var ruin_names: Array[String] = []
var places: Array[Mark] = []       # sites, wrecks, barrels: fixed
var regions: Array[Mark] = []      # region names (label at pos)
var notes: Array[Mark] = []        # scribbled notes (label at pos)
var player_notes: Array[Mark] = [] # the player's own margin notes (text at pos)
var travel: FastTravel             # spirit arrays, region discovery and player notes
var discoveries: Discoveries       # springs, caves and sect sites on the maps
var enemies := []                  # Node3D, refreshed every second (untyped: may hold freed ones until then)
var loot: Array[Mark] = []         # node + rarity type, refreshed every second
var dynamic: Array[Mark] = []      # quest targets and backend markers, refreshed every second
var extra: Array[Mark] = []        # add_marker(): waypoints, tests
var enemy_names := {}               # enemy_id -> display name (data/name_map.json "enemies")
var rumors := {}                    # beast king id -> {pos: Vector2 (rounded area), label: String}
var waypoint: Mark                 # the player's own pin, or null
var player: Node3D
var world: Node3D

## The last grave (static so the map and a reloaded world agree; reset on setup).
static var death_at := Vector2.INF
## Our own fog grid when the backend has none (reset on setup; persisted per save slot).
static var own_fog := PackedByteArray()
## True when this map stores its state in the save-slot sidecar instead of the old global cfg.
var uses_slot_store := false
var slot := ""
const SIDECAR_SUFFIX := ".map.cfg"

var _refresh := 0.0
var _new_loot: Array[Node3D] = []
var _reveal := 0.0
var _last_cell := Vector2i(-999, -999)

func setup(w: Node3D, who: Node3D) -> void:
	world = w
	player = who
	name = "MapData"
	add_to_group("map_data")
	_load_types()
	_load_places()
	own_fog.resize(FOG_N * FOG_N)
	own_fog.fill(0)
	death_at = Vector2.INF
	rumors.clear()
	uses_slot_store = _slot_store_available()
	if uses_slot_store:
		_bind_game_state()
	if Game.vitals().has_signal("died"):
		Game.vitals().died.connect(_on_died)
	for p in get_tree().get_nodes_in_group("pickup"):
		if p is Node3D and p.is_inside_tree():
			_add_loot(p)
	get_tree().node_added.connect(_on_node_added)
	refresh()
	reveal_around(player.global_position)
	travel = FastTravel.new()
	add_child(travel)
	travel.setup(world, player, self)

func _on_node_added(n: Node) -> void:
	if n is Pickup:
		_new_loot.append(n)

# ---------------------------------------------------------------- save-slot persistence

## The map persists through the backend's save slots (saved / loaded / slot_deleted) unless
## a test pointed the legacy cfg paths elsewhere.
func _slot_store_available() -> bool:
	if FastTravel.default_cfg_path != FastTravel.PROD_CFG:
		return false
	if Discoveries.default_cfg_path != Discoveries.PROD_CFG:
		return false
	var st := Game.state()
	if st == null or not st.has_signal("saved") or not st.has_signal("loaded"):
		return false
	return st.has_method("save_path")

func _bind_game_state() -> void:
	var st := Game.state()
	if st == null:
		return
	if not st.saved.is_connected(_on_game_saved):
		st.saved.connect(_on_game_saved)
	if not st.loaded.is_connected(_on_game_loaded):
		st.loaded.connect(_on_game_loaded)
	if st.has_signal("slot_deleted") and not st.slot_deleted.is_connected(_on_slot_deleted):
		st.slot_deleted.connect(_on_slot_deleted)

## Sidecar file beside a save slot: user://saves/<slot>.json.map.cfg.
func sidecar_path(slot_name: String) -> String:
	var st := Game.state()
	if st == null or not st.has_method("save_path") or slot_name == "":
		return ""
	return str(st.call("save_path", slot_name)) + SIDECAR_SUFFIX

func _on_game_saved(slot_name: String) -> void:
	if not uses_slot_store:
		return
	slot = slot_name
	save_slot_state(slot_name)

func _on_game_loaded(slot_name: String) -> void:
	if not uses_slot_store:
		return
	slot = slot_name
	load_slot_state(slot_name)

func _on_slot_deleted(slot_name: String) -> void:
	var path := sidecar_path(slot_name)
	if path != "" and FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if slot == slot_name:
		slot = ""
		reset_state()

## Writes the map's share of a run (fog, grave, travel, discoveries) beside `slot_name`.
func save_slot_state(slot_name := "") -> bool:
	if slot_name == "":
		slot_name = slot
	if slot_name == "" or not uses_slot_store:
		return false
	var path := sidecar_path(slot_name)
	if path == "":
		return false
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var cfg := ConfigFile.new()
	cfg.set_value("meta", "slot", slot_name)
	if travel != null:
		var ts: Dictionary = travel.to_state()
		for k in ts:
			cfg.set_value("travel", k, ts[k])
	if discoveries != null:
		cfg.set_value("poi", "discovered", discoveries.to_state().get("discovered", []))
	cfg.set_value("map", "fog", fog().duplicate())
	if is_finite(death_at.x) and is_finite(death_at.y):
		cfg.set_value("map", "death", death_at)
	if not rumors.is_empty():
		var saved := {}
		for id in rumors:
			var r: Dictionary = rumors[id]
			saved[str(id)] = {"pos": r.get("pos", Vector2.ZERO), "label": str(r.get("label", id))}
		cfg.set_value("rumor", "heard", saved)
	return cfg.save(path) == OK

## Restores the map state of `slot_name` (fog, grave, travel, discoveries) from its sidecar.
func load_slot_state(slot_name: String) -> bool:
	if not uses_slot_store or slot_name == "":
		return false
	var path := sidecar_path(slot_name)
	if path == "" or not FileAccess.file_exists(path):
		reset_state()
		return false
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		reset_state()
		return false
	var f: Variant = cfg.get_value("map", "fog", null) if cfg.has_section_key("map", "fog") else null
	if f is PackedByteArray and (f as PackedByteArray).size() == FOG_N * FOG_N:
		if backend_fog():
			Game.state().set("explored", (f as PackedByteArray).duplicate())
		else:
			own_fog = (f as PackedByteArray).duplicate()
	else:
		_reset_fog()
	var d: Variant = cfg.get_value("map", "death", null) if cfg.has_section_key("map", "death") else null
	death_at = d if d is Vector2 else Vector2.INF
	if travel != null:
		travel.apply_state({
			"attuned": cfg.get_value("travel", "attuned", []),
			"regions": cfg.get_value("travel", "regions", []),
			"note_pos": cfg.get_value("travel", "note_pos", []),
			"note_text": cfg.get_value("travel", "note_text", []),
		})
	if discoveries != null:
		discoveries.apply_state({"discovered": cfg.get_value("poi", "discovered", [])})
	rumors.clear()
	var heard: Variant = cfg.get_value("rumor", "heard", {}) if cfg.has_section_key("rumor", "heard") else {}
	if heard is Dictionary:
		for id in heard:
			var key := str(id)
			if not key in RUMOR_KINGS:
				continue
			var entry: Variant = heard[id]
			if entry is Dictionary and entry.get("pos") is Vector2:
				rumors[key] = {"pos": entry.pos, "label": str(entry.get("label", enemy_names.get(key, key)))}
	_last_cell = Vector2i(-999, -999)
	if is_instance_valid(player):
		reveal_around(player.global_position, true)
	refresh()
	revealed.emit()
	markers_changed.emit()
	return true

func _reset_fog() -> void:
	var n := FOG_N * FOG_N
	if backend_fog():
		var z := PackedByteArray()
		z.resize(n)
		z.fill(0)
		Game.state().set("explored", z)
	else:
		own_fog.resize(n)
		own_fog.fill(0)

## Clears discoveries, attuned arrays, notes, fog, rumours and the grave (New Game / deleted slot).
func reset_state() -> void:
	death_at = Vector2.INF
	_reset_fog()
	if travel != null:
		travel.apply_state({})
	if discoveries != null:
		discoveries.apply_state({})
	rumors.clear()
	extra.clear()
	waypoint = null
	_last_cell = Vector2i(-999, -999)
	if is_instance_valid(player):
		reveal_around(player.global_position, true)
	refresh()
	revealed.emit()
	markers_changed.emit()

func _add_loot(p: Node3D, check := false) -> void:
	if check:
		for m in loot:
			if m.node == p:
				return
	var item: Dictionary = Game.items().get_item(str(p.get("item_id")))
	var kind := "loot_" + str(item.get("rarity", "common"))
	if not types.has(kind):
		kind = "loot_common"
	var m := _mark(kind, _xz(p.global_position), str(item.get("name", "")))
	m.node = p
	loot.append(m)

func _process(delta: float) -> void:
	_refresh -= delta
	if _refresh <= 0.0:
		_refresh = 1.0
		refresh()
	_reveal -= delta
	if _reveal <= 0.0 and is_instance_valid(player):
		_reveal = 0.25
		reveal_around(player.global_position)

# ---------------------------------------------------------------- data

func _load_types() -> void:
	var data = _json(MARKERS_PATH)
	if not data is Dictionary:
		return
	for k in ["map_title", "legend_title", "fog_hint"]:
		info[k] = str(data.get(k, ""))
	var mt: Dictionary = data.get("marker_types", {})
	for k in mt:
		var v: Dictionary = mt[k]
		types[k] = {"label": str(v.get("label", k)), "glyph": str(v.get("glyph", "square")), "color": Color.from_string(str(v.get("color", "#ffffff")), Color.WHITE), "priority": int(v.get("priority", 1))}
		type_list.append(k)
	info["region_names"] = data.get("region_names", [])
	if not types.has("travel"):
		types["travel"] = {"label": "Spirit Array", "glyph": "diamond", "color": Color("#8fe6d0"), "priority": 4}
	# Spirit Sense ink marks (temporary, not legend rows, so the legend stays unchanged).
	# All jade, but each kind keeps its own glyph so herbs, beasts, cultivators and arrays
	# read apart on both maps.
	for kind in SENSE_TYPES:
		if not types.has(kind):
			var pair: Array = SENSE_TYPES[kind]
			types[kind] = {"label": "Spirit Sense", "glyph": str(pair[1]), "color": Color("#6fe6bf"), "priority": 4}
	# Fallbacks for the discovery types when data/map_markers.json has not been updated.
	for pair in [["poi_spring", "Spirit Spring", "spring", "#67d8e8", 3], ["poi_cave", "Mist Cave", "cave", "#b9a98a", 3], ["poi_sect", "Sect Site", "sect", "#e8c16a", 4]]:
		if not types.has(pair[0]):
			types[pair[0]] = {"label": pair[1], "glyph": pair[2], "color": Color.from_string(pair[3], Color.WHITE), "priority": pair[4]}
			type_list.append(pair[0])
	# Faint "?" mark shown briefly by Spirit Sense over an undiscovered place (not a legend row).
	if not types.has("poi_hint"):
		types["poi_hint"] = {"label": "Unknown Place", "glyph": "query", "color": Color(0.86, 0.82, 0.68, 0.55), "priority": 1}

func _load_places() -> void:
	var nm_data = _json(NAME_MAP_PATH)
	if nm_data is Dictionary and nm_data.get("sites") is Dictionary:
		for k in nm_data.sites:
			site_names[str(k)] = str(nm_data.sites[k])
	if nm_data is Dictionary and nm_data.get("enemies") is Dictionary:
		for k in nm_data.enemies:
			var e: Variant = nm_data.enemies[k]
			if e is Dictionary and e.get("name") != null:
				enemy_names[str(k)] = str(e.name)
	var rects = world.get("ruin_rects") if world else null
	var holder := world.get_node_or_null("Ruins") if world else null
	var lm = _json(LANDMARKS_PATH)
	var named: Dictionary = lm.get("ruins", {}) if lm is Dictionary else {}
	var where := {}
	if holder:
		var i := 0
		for body in holder.get_children():
			if not body is Node3D:
				continue
			var at := Vector2(body.global_position.x, body.global_position.z)
			where[String(body.name)] = at
			var r := Rect2(at - Vector2(2, 2), Vector2(4, 4))
			if rects is Array and i < rects.size():
				r = rects[i]
			ruins.append(r)
			ruin_names.append(mapped_name(str(named.get(String(body.name), {}).get("name", ""))))
			i += 1
	if lm is Dictionary:
		for s in lm.get("sites", []):
			var c := Vector2.ZERO
			var n := 0
			for id in s.get("ruins", []):
				if where.has(str(id)):
					c += where[str(id)]
					n += 1
			if n > 0:
				places.append(_mark("site", c / n, mapped_name(str(s.get("name", "")))))
	var spots: Dictionary = Dressing.spots
	var anchors := where.duplicate()
	for kind in ["car", "barrels"]:
		var list: Array = spots.get(kind, [])
		for i in list.size():
			places.append(_mark(kind, list[i], types.get(kind, {}).get("label", kind)))
			anchors["%s%d" % [kind, i]] = list[i]
	var layout = _json(LAYOUT_PATH)
	if layout is Dictionary:
		for r in layout.get("regions", []):
			regions.append(_mark("", Vector2(r.at[0], r.at[1]), str(r.name).to_upper()))
		var k := 0
		for n in layout.get("notes", []):
			var a := str(n.get("anchor", ""))
			var p := Vector2.INF
			if anchors.has(a):
				# just under the thing it is about, clear of its name above
				p = anchors[a] + Vector2(-3.0, 5.0)
			elif a == "track":
				p = Vector2(10.0, Dressing.track_z(10.0) - 5.0)
			elif a == "edge":
				p = Vector2(46.0, -50.0)
			if p != Vector2.INF:
				var m := _mark("note", p, str(n.get("text", "")))
				m.id = a
				notes.append(m)
			k += 1

## A site/landmark/ruin name shown on the maps: data/name_map.json "sites", unknown unchanged.
func mapped_name(old_name: String) -> String:
	return str(site_names.get(old_name, old_name))

func _mark(type: String, at: Vector2, label := "", id := "") -> Mark:
	var m := Mark.new()
	m.type = type
	m.pos = at
	m.label = label
	m.id = id
	m.t = type_list.find(type)
	return m

static func _json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	return JSON.parse_string(f.get_as_text()) if f else null

# ---------------------------------------------------------------- live things

## Re-reads the living things (once a second; the views move them between refreshes).
func refresh() -> void:
	enemies.clear()
	for e in get_tree().get_nodes_in_group("enemy"):
		if e is Node3D:
			enemies.append(e)
	# loot: taken pickups drop out; new ones (drops, rewards) came in through node_added
	for i in range(loot.size() - 1, -1, -1):
		var n := loot[i].node
		if not is_instance_valid(n) or not n.is_inside_tree():
			loot.remove_at(i)
		else:
			loot[i].pos = _xz(n.global_position)
	for p in _new_loot:
		if is_instance_valid(p) and p.is_inside_tree() and p.is_in_group("pickup"):
			_add_loot(p, true)
	_new_loot.clear()
	dynamic.clear()
	_quest_targets()
	_prune_rumors()
	_rumor_targets()
	var st := Game.state()
	if st and st.has_method("map_markers"):
		for d in st.call("map_markers"):
			if d is Dictionary and types.has(str(d.get("type", ""))) and d.get("position") is Vector3:
				dynamic.append(_mark(str(d.type), _xz(d.position), str(d.get("label", "")), str(d.get("id", ""))))
	markers_changed.emit()

## A star on the place the current step of each active quest points at.
func _quest_targets() -> void:
	var st := Game.state()
	if st == null:
		return
	var steps_now := _active_quests(st)
	for id in steps_now:
		var q := QuestLog.get_def(id)
		var steps: Array = q.get("steps", [])
		if steps.is_empty():
			continue
		var step: Dictionary = steps[clampi(int(steps_now[id]), 0, steps.size() - 1)]
		var target := str(step.get("target", ""))
		var title := str(q.get("title", id))
		match str(step.get("type", "")):
			"visit":
				for m in places:
					if m.type == "site" and (m.label == target or m.label == mapped_name(target)):
						dynamic.append(_mark("quest", m.pos, title, id))
			"kill":
				var best: Node3D = null
				var bd := INF
				for e in enemies:
					if str(e.get("enemy_id")) == target and str(e.get("state")) != "dead":
						var d := _xz(e.global_position).distance_squared_to(_xz(player.global_position))
						if d < bd:
							bd = d
							best = e
				if best:
					var m := _mark("quest", _xz(best.global_position), title, id)
					m.node = best
					dynamic.append(m)
			"collect", "read":
				var best: Mark = null
				var bd := INF
				for m in loot:
					if str(m.node.get("item_id")) == target:
						var d := m.pos.distance_squared_to(_xz(player.global_position))
						if d < bd:
							bd = d
							best = m
				if best:
					var m := _mark("quest", best.pos, title, id)
					m.node = best.node
					dynamic.append(m)

## Active quest id -> current step. The backend's Quests object (Game.state().quests.active:
## id -> {step, progress}) when it has one, else whatever QuestLog reads.
static func _active_quests(st: Node) -> Dictionary:
	var out := {}
	var q = st.get("quests") if "quests" in st else null
	if q is Object and "active" in q and q.get("active") is Dictionary:
		var active: Dictionary = q.get("active")
		for id in active:
			out[str(id)] = int(active[id].get("step", 0)) if active[id] is Dictionary else 0
		return out
	for id in QuestLog.by_state("active"):
		out[id] = QuestLog.status(id).step
	return out

# ---------------------------------------------------------------- rumours

## A bark or rumour-teller names `beast_id`. If it is one of the beast kings and is alive,
## its whereabouts are written down as a rounded area (not a live tracker), marked on both
## maps and in the journal, and a toast announces it once. Returns true for a new rumour.
func hear_rumor(beast_id: String) -> bool:
	var id := beast_id.strip_edges()
	if not id in RUMOR_KINGS or rumors.has(id):
		return false
	var king := find_king(id)
	if king == null:
		return false
	var pos := _round_rumor(_xz(king.global_position))
	rumors[id] = {"pos": pos, "label": str(enemy_names.get(id, id))}
	refresh()
	var line := rumor_line(id)
	rumor_heard.emit(id, line)
	_toast(line)
	return true

## True while a living enemy with this beast king id is in the world.
func find_king(beast_id: String) -> Node3D:
	if not is_inside_tree():
		return null
	for e in get_tree().get_nodes_in_group("enemy"):
		if not is_instance_valid(e) or not (e is Node3D) or not (e as Node3D).is_inside_tree():
			continue
		if str(e.get("enemy_id")) != beast_id:
			continue
		if _enemy_is_dead(e):
			continue
		return e as Node3D
	return null

func has_rumor(beast_id: String) -> bool:
	return rumors.has(beast_id)

## One short journal line for a heard rumour: nearest named site and compass direction.
func rumor_line(beast_id: String) -> String:
	if not rumors.has(beast_id):
		return ""
	var r: Dictionary = rumors[beast_id]
	var pos: Vector2 = r.get("pos", Vector2.ZERO)
	var site := nearest_site(pos)
	if site == null:
		return "Rumour heard: somewhere out in the mist."
	return "Rumour heard: %s of %s." % [compass_dir(site.pos, pos), site.label]

## The named site (data/landmarks.json sites placed by _load_places) nearest to `at`, or null.
func nearest_site(at: Vector2) -> Mark:
	var best: Mark = null
	var best_d := INF
	for m in places:
		if m.type != "site":
			continue
		var d := m.pos.distance_squared_to(at)
		if d < best_d:
			best_d = d
			best = m
	return best

## Compass word for the direction from `from` to `to` (north is -Z, east +X).
static func compass_dir(from: Vector2, to: Vector2) -> String:
	var d := to - from
	if d.length_squared() < 0.0001:
		return COMPASS_8[0]
	var step := PI / 4.0
	var idx := int(round(atan2(d.x, -d.y) / step)) & 7
	return COMPASS_8[idx]

static func _round_rumor(at: Vector2) -> Vector2:
	var q := RUMOR_ROUND_M
	return Vector2(clampf(roundf(at.x / q) * q, -HALF, HALF), clampf(roundf(at.y / q) * q, -HALF, HALF))

func _prune_rumors() -> void:
	if rumors.is_empty():
		return
	for id in rumors.keys():
		if king_dead(str(id)):
			rumors.erase(id)

## True only on evidence that this king is dead: a dead / zero-health node in the world,
## or its spawn_uid recorded in Game.state().killed. A king that is merely absent (not yet
## spawned, or gone while the world is reloading) is not dead, so its rumour is kept.
func king_dead(beast_id: String) -> bool:
	if is_inside_tree():
		var saw_dead := false
		for e in get_tree().get_nodes_in_group("enemy"):
			if not is_instance_valid(e) or not (e is Node3D) or str(e.get("enemy_id")) != beast_id:
				continue
			if _enemy_is_dead(e):
				saw_dead = true
			else:
				return false
		if saw_dead:
			return true
	var st := Game.state()
	if st != null and "killed" in st:
		var killed: Variant = st.get("killed")
		if killed is Array or killed is PackedStringArray:
			for uid in killed:
				if _uid_is_king(str(uid), beast_id):
					return true
	return false

static func _enemy_is_dead(e: Object) -> bool:
	var state: Variant = e.get("state")
	if state is String and str(state) == "dead":
		return true
	var health: Variant = e.get("health")
	if (health is float or health is int) and float(health) <= 0.0:
		return true
	return false

## Does a spawn_uid ("mistsea_ray#0", "planned_mistsea_ray#0", "quest_mistsea_ray#1")
## belong to this enemy id?
static func _uid_is_king(uid: String, beast_id: String) -> bool:
	var base := uid.get_slice("#", 0)
	return base == beast_id or base.ends_with("_" + beast_id)

func _rumor_targets() -> void:
	for id in rumors:
		var r: Dictionary = rumors[id]
		var pos: Vector2 = r.get("pos", Vector2.ZERO)
		dynamic.append(_mark("rumor", pos, str(r.get("label", str(id))), str(id)))

func _toast(text: String) -> void:
	if text == "" or not is_inside_tree():
		return
	var hud := get_tree().get_first_node_in_group("hud")
	if hud != null and hud.has_method("toast"):
		hud.call("toast", text)

## Puts an extra marker on both maps (a waypoint, a test pin). Returns it; remove_marker(m).
func add_marker(type: String, at: Vector3, label := "", id := "") -> Mark:
	var m := _mark(type, _xz(at), label, id)
	extra.append(m)
	markers_changed.emit()
	return m

func remove_marker(m: Mark) -> void:
	extra.erase(m)
	if m == waypoint:
		waypoint = null
	markers_changed.emit()

## Sets (or, given the same spot again, clears) the player's own pin.
func set_waypoint(at: Vector2) -> void:
	if waypoint:
		extra.erase(waypoint)
	waypoint = _mark("quest", at, "Waypoint", "waypoint")
	extra.append(waypoint)
	Game.sfx("map_ping")
	markers_changed.emit()

func clear_waypoint() -> void:
	if waypoint:
		remove_marker(waypoint)
		Game.sfx("map_ping")

func _on_died() -> void:
	if is_instance_valid(player):
		death_at = _xz(player.global_position)

## The grave: the backend's death marker if it has one, else where we saw the player die.
func grave() -> Vector2:
	for m in dynamic:
		if m.type == "death":
			return m.pos
	return death_at

## Is this enemy shown: alive, and close or hunting the player.
func enemy_shown(e: Node3D, from: Vector2) -> bool:
	var s := str(e.get("state"))
	if s == "dead" or not e.is_inside_tree():
		return false
	return not (s in CALM) or _xz(e.global_position).distance_squared_to(from) < ENEMY_NEAR * ENEMY_NEAR

static func is_elite(e: Node) -> bool:
	var el = e.get("elite")
	return el is Dictionary and not el.is_empty()

## A temporary Spirit Sense ink mark type (sense_herb / sense_beast / sense_demon / sense_array).
static func is_sense_type(type: String) -> bool:
	return type.begins_with("sense_")

## The sense mark type for a sensed target: pickup = herb, enemy = beast or demon (elite),
## unattuned spirit array = the array glyph (diamond).
static func sense_type_for(kind: int, elite := false) -> String:
	match kind:
		0:
			return "sense_herb"
		1:
			return "sense_demon" if elite else "sense_beast"
		2:
			return "sense_array"
	return "sense_herb"

static func _xz(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z)

# ---------------------------------------------------------------- fog of war

## The fog cells (1 = seen): the backend's when it has them, else our own.
func fog() -> PackedByteArray:
	return Game.state().get("explored") if backend_fog() else own_fog

## The node that carries the player's facing: the body model (front -Z), else the player.
static func facing_node(who: Node3D) -> Node3D:
	if not is_instance_valid(who):
		return null
	var m = who.get("model")
	if m is Node3D and is_instance_valid(m):
		return m
	return who

## Does the player have a usable facing (a horizontal forward vector)?
static func has_facing(who: Node3D) -> bool:
	var n := facing_node(who)
	if n == null:
		return false
	var f := -n.global_basis.z
	return absf(f.x) + absf(f.z) > 1e-4

## Heading of the player's body, clockwise from north (-Z), in radians.
static func facing_yaw(who: Node3D, fallback := 0.0) -> float:
	var n := facing_node(who)
	if n == null:
		return fallback
	var f := -n.global_basis.z
	if absf(f.x) + absf(f.z) <= 1e-4:
		return fallback
	return atan2(f.x, -f.z)

## Does the backend keep the fog (Game.state().explored, 64×64)?
static func backend_fog() -> bool:
	var st := Game.state()
	if st == null or not "explored" in st:
		return false
	var e = st.get("explored")
	return e is PackedByteArray and e.size() == FOG_N * FOG_N

static func cell_of(p: Vector2) -> Vector2i:
	var s := FOG_N / (HALF * 2.0)
	return Vector2i(clampi(floori((p.x + HALF) * s), 0, FOG_N - 1), clampi(floori((p.y + HALF) * s), 0, FOG_N - 1))

func is_explored(p: Vector3) -> bool:
	var c := cell_of(_xz(p))
	return fog()[c.y * FOG_N + c.x] != 0

func explored_count() -> int:
	return fog().count(1)

## Opens the fog within REVEAL m of `at` (only when the player has moved to another cell).
func reveal_around(at: Vector3, force := false) -> void:
	var c := cell_of(_xz(at))
	if c == _last_cell and not force:
		return
	_last_cell = c
	var backend := backend_fog()
	var grid := fog()
	var r := int(ceil(REVEAL / (HALF * 2.0 / FOG_N)))
	var cell_m := HALF * 2.0 / FOG_N
	var changed := false
	for y in range(maxi(0, c.y - r), mini(FOG_N, c.y + r + 1)):
		for x in range(maxi(0, c.x - r), mini(FOG_N, c.x + r + 1)):
			var centre := Vector2((x + 0.5) * cell_m - HALF, (y + 0.5) * cell_m - HALF)
			if centre.distance_to(_xz(at)) <= REVEAL and grid[y * FOG_N + x] == 0:
				grid[y * FOG_N + x] = 1
				changed = true
	if changed:
		if backend:
			Game.state().set("explored", grid)
		else:
			own_fog = grid
		revealed.emit()
