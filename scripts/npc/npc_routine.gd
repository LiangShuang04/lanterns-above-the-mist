class_name NpcRoutine
extends Node
## Day routines for the story NPCs: by time of day (DayNight.period) and weather they walk
## between small spots around their home spawn position (offsets in data/npc_routines.json),
## at a walking pace and facing the way they go. They never teleport, never move while the
## player is in talk range or a dialogue/cinematic is open, and every spot is checked at
## runtime for ground height and free clearance (else the NPC stays home). Walking uses a
## sphere sweep against real physics so they never slide through walls or props.

signal spot_changed(npc_id: String, spot: String)
signal arrived(npc_id: String, spot: String)
signal spot_rejected(npc_id: String, spot: String)

const DATA_PATH := "res://data/npc_routines.json"
const PERIODS := ["dawn", "day", "dusk", "night"]
const STORM_KEY := "storm"
const STORM_STATES := ["storm", "tribulation"]
const HOME_KEY := "home"
const DEFAULT_SPEED := 1.2
const MAX_OFFSET := 6.0
const MIN_SPEED := 0.1
const MAX_SPEED := 4.0
const POLL_EVERY := 0.25
const ARRIVE_EPS := 0.05
const TURN_RATE := 10.0
const SAMPLE_STEP := 0.5
const CLEAR_RADIUS := 1.0
const CLEAR_HEIGHT := 1.0
const FRONT_CLEAR := 3.0
const FRONT_HEIGHTS := [0.9, 1.3, 1.7]
const MAP_LIMIT := 56.0
const REF_SEARCH_START := POLL_EVERY
const REF_SEARCH_MAX := 2.0

class Mover:
	var npc: Node3D
	var npc_id: String = ""
	var home := Vector3.ZERO
	var home_yaw := 0.0
	var target := Vector3.ZERO
	var target_key: String = ""
	var resolved: String = ""
	var spot: String = ""
	var walking := false
	var failed_key: String = ""
	var body_rid := RID()

var data: Dictionary = {}
var npcs_data: Dictionary = {}
var walk_speed := DEFAULT_SPEED
var max_offset := MAX_OFFSET
var auto_enabled := true

var _story: Node
var _movers: Array[Mover] = []
var _mover_of := {}
var _poll_t := 0.0
var _ref_cooldown := 0.0
var _ref_interval := REF_SEARCH_START
var ref_searches := 0

var _world_ref: Node3D
var _terrain: Terrain3D
var _player: Node3D
var _day_night: Node
var _weather: Node
var _ui: Node
var _cinematics: Node

static func install(story_node: Node) -> NpcRoutine:
	if story_node == null:
		return null
	var existing := story_node.get_node_or_null("NpcRoutine") as NpcRoutine
	if existing != null:
		return existing
	var routine := NpcRoutine.new()
	routine.name = "NpcRoutine"
	routine._story = story_node
	routine._load_data()
	story_node.add_child(routine)
	return routine

func _ready() -> void:
	if data.is_empty():
		_load_data()
	_ensure_refs()
	_sync_movers()
	_poll()

func _load_data() -> void:
	data = {}
	npcs_data = {}
	if not FileAccess.file_exists(DATA_PATH):
		push_warning("NpcRoutine: missing %s" % DATA_PATH)
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	if not parsed is Dictionary:
		push_warning("NpcRoutine: %s is not a JSON object" % DATA_PATH)
		return
	data = parsed
	walk_speed = clampf(float(data.get("walk_speed", walk_speed)), MIN_SPEED, MAX_SPEED)
	max_offset = clampf(float(data.get("max_offset", max_offset)), 0.5, MAX_OFFSET)
	var npcs_v: Variant = data.get("npcs", {})
	if npcs_v is Dictionary:
		for id in (npcs_v as Dictionary).keys():
			var entry: Variant = (npcs_v as Dictionary)[id]
			if entry is Dictionary:
				npcs_data[str(id)] = entry

func reload() -> void:
	_load_data()
	for m in _movers:
		m.target_key = "__reload__"

func npc_ids() -> Array[String]:
	var out: Array[String] = []
	for id in npcs_data.keys():
		out.append(str(id))
	out.sort()
	return out

func has_spot(npc_id: String, key: String) -> bool:
	var entry: Variant = npcs_data.get(npc_id, null)
	if not entry is Dictionary:
		return false
	return (entry as Dictionary).has(key)

func offset_for(npc_id: String, key: String) -> Vector2:
	if key == "" or key == HOME_KEY:
		return Vector2.ZERO
	var entry: Variant = npcs_data.get(npc_id, null)
	if not entry is Dictionary:
		return Vector2.ZERO
	var off: Variant = (entry as Dictionary).get(key, null)
	if off is Array and (off as Array).size() >= 2:
		return Vector2(float(off[0]), float(off[1]))
	return Vector2.ZERO

# ---------------------------------------------------------------- public state for tests/tools

func target_key(npc_id: String) -> String:
	var m := _mover_by_id(npc_id)
	return m.target_key if m != null else ""

func target_position(npc_id: String) -> Vector3:
	var m := _mover_by_id(npc_id)
	return m.target if m != null else Vector3.ZERO

func current_spot(npc_id: String) -> String:
	var m := _mover_by_id(npc_id)
	return m.spot if m != null else ""

func home_position(npc_id: String) -> Vector3:
	var m := _mover_by_id(npc_id)
	return m.home if m != null else Vector3.ZERO

func is_walking(npc_id: String) -> bool:
	var m := _mover_by_id(npc_id)
	return m.walking if m != null else false

func _mover_by_id(npc_id: String) -> Mover:
	for m in _movers:
		if m.npc_id == npc_id:
			return m
	return null

# ---------------------------------------------------------------- refs

func _ensure_refs() -> void:
	if _world_ref == null or not is_instance_valid(_world_ref):
		_world_ref = _world()
	if _terrain == null or not is_instance_valid(_terrain):
		_terrain = _story_terrain()
	if is_inside_tree():
		if _ui == null or not is_instance_valid(_ui):
			_ui = get_tree().get_first_node_in_group("dialogue_ui")
		if _player == null or not is_instance_valid(_player):
			_player = get_tree().get_first_node_in_group("player") as Node3D
		if _day_night == null or not is_instance_valid(_day_night):
			_day_night = get_tree().get_first_node_in_group("DayNight")
	if (_cinematics == null or not is_instance_valid(_cinematics)) and _story != null and is_instance_valid(_story):
		_cinematics = _story.get_node_or_null("Cinematics")
	if not _needs_tree_search():
		_ref_interval = REF_SEARCH_START
		_ref_cooldown = 0.0
		return
	if _ref_cooldown > 0.001:
		return
	ref_searches += 1
	_tree_search()
	if _needs_tree_search():
		_ref_cooldown = _ref_interval
		_ref_interval = minf(_ref_interval * 2.0, REF_SEARCH_MAX)
	else:
		_ref_interval = REF_SEARCH_START
		_ref_cooldown = 0.0

func _story_terrain() -> Terrain3D:
	if _story != null and is_instance_valid(_story):
		var t: Variant = _story.get("terrain")
		if t is Terrain3D:
			return t as Terrain3D
	return null

func _needs_tree_search() -> bool:
	if _terrain == null or not is_instance_valid(_terrain):
		return true
	if _player == null or not is_instance_valid(_player):
		return true
	if _day_night == null or not is_instance_valid(_day_night):
		return true
	if _weather == null or not is_instance_valid(_weather):
		return true
	if _cinematics == null or not is_instance_valid(_cinematics):
		return true
	return false

func _tree_search() -> void:
	if not is_inside_tree():
		return
	if _terrain == null or not is_instance_valid(_terrain):
		_terrain = get_tree().root.find_child("Terrain", true, false) as Terrain3D
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().root.find_child("Player", true, false) as Node3D
	if _day_night == null or not is_instance_valid(_day_night):
		_day_night = get_tree().root.find_child("DayNight", true, false)
	if _weather == null or not is_instance_valid(_weather):
		_weather = get_tree().root.find_child("Weather", true, false)
	if _cinematics == null or not is_instance_valid(_cinematics):
		_cinematics = get_tree().root.find_child("Cinematics", true, false)

func _world() -> Node3D:
	if _story != null and is_instance_valid(_story):
		var w: Variant = _story.get("world")
		if w is Node3D:
			return w as Node3D
		if _story.get_parent() is Node3D:
			return _story.get_parent() as Node3D
	return null

func _find_terrain() -> Terrain3D:
	if _story != null and is_instance_valid(_story):
		var t: Variant = _story.get("terrain")
		if t is Terrain3D:
			return t as Terrain3D
	if not is_inside_tree():
		return null
	return get_tree().root.find_child("Terrain", true, false) as Terrain3D

func _current_period() -> String:
	if _day_night == null or not _day_night.has_method("period"):
		return ""
	var p := str(_day_night.call("period"))
	return p if p in PERIODS else ""

func _is_storm() -> bool:
	if _weather == null:
		return false
	if _weather.has_method("is_storm") and bool(_weather.call("is_storm")):
		return true
	if _weather.has_method("weather_state"):
		return str(_weather.call("weather_state")) in STORM_STATES
	return false

# ---------------------------------------------------------------- movers

func _npc_id_of(npc: Node) -> String:
	var v: Variant = npc.get("npc_id")
	if v != null and str(v) != "":
		return str(v)
	return str(npc.name)

func _sync_movers() -> void:
	if not is_inside_tree():
		return
	var seen := {}
	for n in get_tree().get_nodes_in_group("npc"):
		if not n is Node3D:
			continue
		var npc := n as Node3D
		var iid := npc.get_instance_id()
		seen[iid] = true
		if _mover_of.has(iid):
			continue
		var npc_id := _npc_id_of(npc)
		if not npcs_data.has(npc_id):
			continue
		var m := Mover.new()
		m.npc = npc
		m.npc_id = npc_id
		m.home = npc.global_position
		m.home_yaw = npc.rotation.y
		var body := npc.get_node_or_null("Body") as CollisionObject3D
		if body != null:
			m.body_rid = body.get_rid()
		_mover_of[iid] = m
		_movers.append(m)
	for i in range(_movers.size() - 1, -1, -1):
		var m := _movers[i]
		if m.npc == null or not is_instance_valid(m.npc) or not seen.has(m.npc.get_instance_id()):
			if m.npc != null and is_instance_valid(m.npc):
				_mover_of.erase(m.npc.get_instance_id())
			_movers.remove_at(i)

func _key_for(m: Mover, storm: bool, period: String) -> String:
	var entry: Variant = npcs_data.get(m.npc_id, null)
	if not entry is Dictionary:
		return ""
	var d: Dictionary = entry
	if storm and d.has(STORM_KEY):
		return STORM_KEY
	if period != "" and d.has(period):
		return period
	return ""

func _offset_in_range(offset: Vector2) -> bool:
	if not is_finite(offset.x) or not is_finite(offset.y):
		return false
	return offset.length() <= max_offset + 0.001

func _flat(a: Vector3, b: Vector3) -> Vector3:
	return Vector3(a.x - b.x, 0.0, a.z - b.z)

func _flat_dist(a: Vector3, b: Vector3) -> float:
	return _flat(a, b).length()

func _spot_position(home: Vector3, offset: Vector2) -> Vector3:
	var x := home.x + offset.x
	var z := home.z + offset.y
	var y := home.y
	if _terrain != null and _terrain.data != null:
		y = Story._ground_y(_terrain, x, z)
	return Vector3(x, y, z)

# ---------------------------------------------------------------- physics checks

func _space() -> PhysicsDirectSpaceState3D:
	if _world_ref == null or not _world_ref.is_inside_tree():
		return null
	var w3d := _world_ref.get_world_3d()
	if w3d == null:
		return null
	return w3d.direct_space_state

func _is_terrain_collider(col: Variant) -> bool:
	if col == null:
		return false
	if col is Terrain3D:
		return true
	var tn: Node = _terrain
	if tn == null and _world_ref != null:
		tn = _world_ref.get_node_or_null("Terrain")
	if col == tn:
		return true
	if col is Node and tn != null and (col as Node).is_ancestor_of(tn):
		return true
	return false

## The player is not a wall: it is stopped by the talk range, so leave it out of the
## clearance queries (otherwise standing next to an NPC would reject its route).
func _player_rid() -> RID:
	if _player != null and is_instance_valid(_player) and _player is CollisionObject3D:
		return (_player as CollisionObject3D).get_rid()
	return RID()

func _clear_around(at: Vector3, exclude_rid: RID, include_player := false) -> bool:
	var space := _space()
	if space == null:
		return false
	var sphere := SphereShape3D.new()
	sphere.radius = CLEAR_RADIUS
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = sphere
	q.transform = Transform3D(Basis.IDENTITY, at + Vector3.UP * CLEAR_HEIGHT)
	q.collision_mask = 0xFFFFFFFF
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.exclude = _excludes(exclude_rid, include_player)
	for hit in space.intersect_shape(q, 16):
		if _is_terrain_collider(hit.get("collider")):
			continue
		return false
	return true

func _excludes(own_rid: RID, include_player := false) -> Array[RID]:
	var out: Array[RID] = []
	if own_rid.is_valid():
		out.append(own_rid)
	if not include_player:
		var pr := _player_rid()
		if pr.is_valid() and pr != own_rid:
			out.append(pr)
	return out

func _front_clear(space: PhysicsDirectSpaceState3D, at: Vector3, dir: Vector3, exclude_rid: RID) -> bool:
	for h in FRONT_HEIGHTS:
		var from := at + Vector3.UP * float(h)
		var to := from + dir * FRONT_CLEAR
		var rq := PhysicsRayQueryParameters3D.create(from, to)
		rq.collision_mask = 0xFFFFFFFF
		rq.collide_with_bodies = true
		rq.collide_with_areas = false
		rq.exclude = _excludes(exclude_rid)
		if not space.intersect_ray(rq).is_empty():
			return false
	return true

## Runtime spot check: within the map, gentle ground, and nothing solid within 1 m.
func _spot_ok(home: Vector3, offset: Vector2, exclude_rid: RID) -> bool:
	if _terrain == null or _terrain.data == null:
		return false
	if _world_ref == null or not _world_ref.is_inside_tree():
		return false
	var x := home.x + offset.x
	var z := home.z + offset.y
	if absf(x) > MAP_LIMIT or absf(z) > MAP_LIMIT:
		return false
	if not Story._ground_ok(_terrain, x, z):
		return false
	var pos := Vector3(x, Story._ground_y(_terrain, x, z), z)
	return _clear_around(pos, exclude_rid)

## Whole straight path must keep the 1 m clearance and a clear 3 m line ahead at body
## heights, so a walking or arrived NPC is never inside or facing into a collider.
func _corridor_clear(m: Mover, from: Vector3, to: Vector3) -> bool:
	var space := _space()
	if space == null:
		return false
	var d := Vector3(to.x - from.x, 0.0, to.z - from.z)
	var length := d.length()
	if length <= ARRIVE_EPS:
		return _clear_around(to, m.body_rid)
	var dir := d / length
	var samples := int(ceil(length / SAMPLE_STEP))
	for i in samples + 1:
		var s := minf(float(i) * SAMPLE_STEP, length)
		var px := from.x + dir.x * s
		var pz := from.z + dir.z * s
		var py := from.y
		if _terrain != null and _terrain.data != null:
			if absf(px) > MAP_LIMIT or absf(pz) > MAP_LIMIT:
				return false
			if not Story._ground_ok(_terrain, px, pz):
				return false
			py = Story._ground_y(_terrain, px, pz)
		var p := Vector3(px, py, pz)
		if not _clear_around(p, m.body_rid):
			return false
		if not _front_clear(space, p, dir, m.body_rid):
			return false
	return true

func evaluate_spot(home: Vector3, offset: Vector2, exclude_rid := RID()) -> bool:
	if not _offset_in_range(offset):
		return false
	if offset.x == 0.0 and offset.y == 0.0:
		return _terrain != null and _terrain.data != null and _clear_around(home, exclude_rid)
	return _spot_ok(home, offset, exclude_rid)

func evaluate_route(from: Vector3, to: Vector3, exclude_rid := RID()) -> bool:
	var m := Mover.new()
	m.npc_id = ""
	m.home = from
	m.body_rid = exclude_rid
	return _corridor_clear(m, from, to)

# ---------------------------------------------------------------- choosing and walking

func _choose_target(m: Mover, key: String) -> void:
	m.target_key = key
	m.failed_key = ""
	var npc := m.npc
	if npc == null or not is_instance_valid(npc):
		return
	var from := npc.global_position
	var target := m.home
	var resolved := HOME_KEY
	var rejected := false
	if key != "":
		var offset := offset_for(m.npc_id, key)
		if not _offset_in_range(offset):
			rejected = true
		elif offset.x == 0.0 and offset.y == 0.0:
			resolved = key
		elif _spot_ok(m.home, offset, m.body_rid):
			target = _spot_position(m.home, offset)
			resolved = key
		else:
			rejected = true
	if rejected:
		spot_rejected.emit(m.npc_id, key)
	if _flat_dist(from, target) <= ARRIVE_EPS:
		m.target = target
		m.resolved = resolved
		m.walking = false
		if _flat_dist(target, m.home) <= ARRIVE_EPS:
			npc.rotation.y = m.home_yaw
		_set_spot(m, resolved)
		return
	if _corridor_clear(m, from, target):
		m.target = target
		m.resolved = resolved
		m.walking = true
		spot_changed.emit(m.npc_id, resolved)
		return
	if target != m.home and _corridor_clear(m, from, m.home):
		m.target = m.home
		m.resolved = HOME_KEY
		m.walking = true
		spot_changed.emit(m.npc_id, HOME_KEY)
		return
	m.walking = false
	m.resolved = HOME_KEY
	m.failed_key = key
	spot_rejected.emit(m.npc_id, key)

func _set_spot(m: Mover, resolved: String) -> void:
	if m.spot == resolved:
		return
	m.spot = resolved
	arrived.emit(m.npc_id, resolved)

func _moving_allowed(m: Mover) -> bool:
	if m.npc != null and is_instance_valid(m.npc) and m.npc.has_method("is_threatened") and bool(m.npc.call("is_threatened")):
		return false
	if _ui != null and is_instance_valid(_ui) and _ui.has_method("is_open") and bool(_ui.call("is_open")):
		return false
	if _cinematics != null and is_instance_valid(_cinematics) and _cinematics.has_method("is_active") and bool(_cinematics.call("is_active")):
		return false
	var player := _player
	if player != null and is_instance_valid(player) and m.npc != null and is_instance_valid(m.npc):
		if _flat_dist(player.global_position, m.npc.global_position) <= Npc.TALK_REACH:
			return false
	return true

func _player_far_for_facing(m: Mover) -> bool:
	var player := _player
	if player == null or not is_instance_valid(player) or m.npc == null or not is_instance_valid(m.npc):
		return true
	return _flat_dist(player.global_position, m.npc.global_position) > Npc.FACE_REACH

func _finish(m: Mover, at: Vector3) -> void:
	if m.npc != null and is_instance_valid(m.npc):
		m.npc.global_position = at
		if _flat_dist(at, m.home) <= ARRIVE_EPS:
			m.npc.rotation.y = m.home_yaw
	m.walking = false
	m.failed_key = ""
	_set_spot(m, m.resolved)

func _step(delta: float) -> void:
	for m in _movers:
		if not m.walking:
			continue
		var npc := m.npc
		if npc == null or not is_instance_valid(npc):
			m.walking = false
			continue
		if not _moving_allowed(m):
			continue
		var pos := npc.global_position
		var to := m.target - pos
		to.y = 0.0
		var dist := to.length()
		if dist <= ARRIVE_EPS:
			_finish(m, m.target)
			continue
		var dir := to / dist
		var step := minf(walk_speed * delta, dist)
		var next_pos := pos + dir * step
		if _terrain != null and _terrain.data != null:
			next_pos.y = Story._ground_y(_terrain, next_pos.x, next_pos.z)
		if not _clear_around(next_pos, m.body_rid):
			m.walking = false
			m.failed_key = m.target_key
			spot_rejected.emit(m.npc_id, m.target_key)
			continue
		npc.global_position = next_pos
		if _player_far_for_facing(m):
			var yaw := atan2(-dir.x, -dir.z)
			npc.rotation.y = lerp_angle(npc.rotation.y, yaw, clampf(delta * TURN_RATE, 0.0, 1.0))
		if dist - step <= ARRIVE_EPS:
			_finish(m, m.target)

func _poll() -> void:
	_ensure_refs()
	_sync_movers()
	if not auto_enabled or _movers.is_empty():
		return
	var period := _current_period()
	var storm := _is_storm()
	for m in _movers:
		if m.npc == null or not is_instance_valid(m.npc):
			continue
		var key := _key_for(m, storm, period)
		if key != m.target_key:
			_choose_target(m, key)

func _physics_process(delta: float) -> void:
	_ref_cooldown = maxf(0.0, _ref_cooldown - delta)
	_poll_t += delta
	if _poll_t + 0.0001 >= POLL_EVERY:
		_poll_t = 0.0
		_poll()
	if auto_enabled:
		_step(delta)
