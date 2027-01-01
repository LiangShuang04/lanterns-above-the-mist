class_name WorldGenNavTiles
extends Node3D
## Tiled Recast navigation over world_gen's dual-layer ground (scripts/world_gen/ground.gd).
##
## Public API (story 010):
##   setup(ground)        attach a ground provider (height_at / base_height_at, optional
##                        world_to_logical). Safe to call with null or before the tree.
##   follow(node)         centre the tile window on a physical-world node (player).
##   dirty(pos, radius)   an edit touched the logical disc around pos; re-sample only the
##                        lattice points inside radius + margin and re-bake affected tiles.
##
## Tiles are TILE_SIZE metres square, sampled on a global 1 m lattice (cell centres) over
## the core grown by TILE_PAD so Recast's border erosion never eats into the core. Each
## tile has its own NavigationRegion3D; sampling is spread across frames by a fixed
## main-thread time budget, Recast bakes run on NavigationServer3D's worker thread, at
## most one bake is started per frame, and the number of live tiles is bounded.
## Coordinates: all tile keys, sampled heights and dirty(pos, radius) centres are in
## logical world coordinates (ground.height_at). The node itself is placed at
## ground.logical_to_world(Vector3.ZERO) so its regions line up with the shifted terrain
## after ground.shift_origin(). get_path() points are physical world positions.

const TILE_SIZE := 16.0
const TILE_PAD := 2.5
const SAMPLE_STEP := 1.0
const DIRTY_MARGIN := 2.5
const MAX_TILES := 16
const FOLLOW_RADIUS_TILES := 1
const MAX_BAKES_PER_FRAME := 1
const SAMPLE_BUDGET_USEC := 1100
const MAX_LATTICE_PER_FRAME := 256
const FOLLOW_CHECK_MS := 250
const DIRTY_PRIORITY := 1000.0
const FOLLOW_PRIORITY := 0.0
const NAV_CELL_SIZE := 0.25
const NAV_AGENT_RADIUS := 0.5
const NAV_AGENT_HEIGHT := 2.0
const NAV_MAX_CLIMB := 0.5
const NAV_MAX_SLOPE := 45.0
const NAV_REGION_MIN_SIZE := 2
const EDGE_CONNECTION_MARGIN := 0.5
const WELD_SCALE := 100.0

enum TileState { QUEUED, SAMPLING, BAKING, READY }

class Tile:
	var key: Vector2i
	var generation: int = 1
	var state: int = TileState.QUEUED
	var priority: float = 0.0
	var focus: Vector3 = Vector3.ZERO
	var region: NavigationRegion3D
	var ix0: int = 0
	var iz0: int = 0
	var nx: int = 0
	var nz: int = 0
	var heights: PackedFloat32Array = PackedFloat32Array()
	var has_heights: bool = false
	var needs_full: bool = true
	var cursor: int = 0
	var dirty_centers: Array[Vector3] = []
	var dirty_radii: Array[float] = []
	var bake_mesh: NavigationMesh

var tiles_baked: int = 0
var max_bakes_per_frame: int = 0
var samples_taken: int = 0
var max_lattice_per_frame: int = 0
var peak_frame_ms: float = 0.0
var avg_frame_ms: float = 0.0
var measured_frames: int = 0

var _ground: Node
var _follow: Node3D
var _tiles: Dictionary = {}
var _active: Tile
var _last_focus: Vector3 = Vector3.ZERO
var _focus_valid: bool = false
var _follow_tile: Vector2i = Vector2i(2147483647, 2147483647)
var _last_follow_check_ms: int = -100000
var _frame_bakes: int = 0
var _frame_lattice: int = 0
var _extra_usec: int = 0
var _stats_skip_frame: int = -1
var _sum_ms: float = 0.0
var _ground_warned: bool = false
var _map_configured: bool = false
var _next_generation: int = 1

func setup(ground: Node) -> void:
	_clear_tiles()
	_ground = null
	_ground_warned = false
	if ground != null and (ground.has_method("height_at") or ground.has_method("base_height_at")):
		_ground = ground
	_sync_origin()
	if _ground != null:
		if _follow != null and is_instance_valid(_follow):
			_follow_tile = Vector2i(2147483647, 2147483647)
			_update_follow(true)

func follow(node: Node3D) -> void:
	_follow = node if is_instance_valid(node) else null
	_follow_tile = Vector2i(2147483647, 2147483647)
	_sync_origin()
	if _ground != null:
		_update_follow(true)

func dirty(pos: Vector3, radius: float) -> void:
	if _ground == null:
		return
	_sync_origin()
	var r := maxf(radius, 0.0)
	var reach := r + DIRTY_MARGIN
	var k0x := floori((pos.x - reach) / TILE_SIZE)
	var k1x := floori((pos.x + reach) / TILE_SIZE)
	var k0z := floori((pos.z - reach) / TILE_SIZE)
	var k1z := floori((pos.z + reach) / TILE_SIZE)
	_last_focus = pos
	_focus_valid = true
	for kx in range(k0x, k1x + 1):
		for kz in range(k0z, k1z + 1):
			var key := Vector2i(kx, kz)
			var tile := _request_tile(key, pos, DIRTY_PRIORITY)
			if tile == null:
				continue
			_mark_dirty(tile, pos, r)

func tiles_count() -> int:
	return _tiles.size()

func pending_count() -> int:
	var n := 0
	for key in _tiles:
		var tile: Tile = _tiles[key]
		if tile.state != TileState.READY:
			n += 1
	return n

func is_baked_at(pos: Vector3) -> bool:
	var key := Vector2i(floori(pos.x / TILE_SIZE), floori(pos.z / TILE_SIZE))
	if not _tiles.has(key):
		return false
	var tile: Tile = _tiles[key]
	return tile.state == TileState.READY

func tile_state_at(pos: Vector3) -> String:
	var key := Vector2i(floori(pos.x / TILE_SIZE), floori(pos.z / TILE_SIZE))
	if not _tiles.has(key):
		return "none"
	var tile: Tile = _tiles[key]
	match tile.state:
		TileState.QUEUED:
			return "queued"
		TileState.SAMPLING:
			return "sampling"
		TileState.BAKING:
			return "baking"
		TileState.READY:
			return "ready"
	return "none"

func reset_stats() -> void:
	peak_frame_ms = 0.0
	avg_frame_ms = 0.0
	measured_frames = 0
	samples_taken = 0
	max_lattice_per_frame = 0
	_frame_lattice = 0
	_sum_ms = 0.0
	_stats_skip_frame = Engine.get_process_frames() + 1

func _clear_tiles() -> void:
	for key in _tiles:
		var tile: Tile = _tiles[key]
		if tile.region != null and is_instance_valid(tile.region):
			tile.region.queue_free()
	_tiles.clear()
	_active = null
	_follow_tile = Vector2i(2147483647, 2147483647)
	max_bakes_per_frame = 0
	_map_configured = false

func _process(_delta: float) -> void:
	var started := Time.get_ticks_usec()
	_frame_bakes = 0
	_frame_lattice = 0
	if _ground != null and is_instance_valid(_ground):
		_sync_origin()
		_tick_follow(false)
		_tick_work(started)
	else:
		if _ground != null and not _ground_warned:
			_ground_warned = true
			_ground = null
			_active = null
	if _frame_lattice > max_lattice_per_frame:
		max_lattice_per_frame = _frame_lattice
	var usec := Time.get_ticks_usec() - started + _extra_usec
	_extra_usec = 0
	var frame := Engine.get_process_frames()
	if frame > _stats_skip_frame:
		var ms := float(usec) / 1000.0
		peak_frame_ms = maxf(peak_frame_ms, ms)
		_sum_ms += ms
		measured_frames += 1
		avg_frame_ms = _sum_ms / float(measured_frames)

func _tick_follow(force: bool) -> void:
	if not force:
		var now := Time.get_ticks_msec()
		if now - _last_follow_check_ms < FOLLOW_CHECK_MS:
			return
		_last_follow_check_ms = now
	if _follow != null and not is_instance_valid(_follow):
		_follow = null
	if _follow == null:
		if _focus_valid:
			_update_follow_window(_last_focus)
		return
	var pos := _to_logical(_follow.global_position)
	_last_focus = pos
	_focus_valid = true
	var tile_key := Vector2i(floori(pos.x / TILE_SIZE), floori(pos.z / TILE_SIZE))
	if not force and tile_key == _follow_tile:
		return
	_follow_tile = tile_key
	_update_follow_window(pos)

func _update_follow_window(pos: Vector3) -> void:
	var base := Vector2i(floori(pos.x / TILE_SIZE), floori(pos.z / TILE_SIZE))
	for dx in range(-FOLLOW_RADIUS_TILES, FOLLOW_RADIUS_TILES + 1):
		for dz in range(-FOLLOW_RADIUS_TILES, FOLLOW_RADIUS_TILES + 1):
			var key := Vector2i(base.x + dx, base.y + dz)
			var tile := _request_tile(key, pos, FOLLOW_PRIORITY)
			if tile != null and tile.priority < FOLLOW_PRIORITY:
				tile.priority = FOLLOW_PRIORITY

func _update_follow(force: bool) -> void:
	_last_follow_check_ms = -100000
	_tick_follow(force)

func _request_tile(key: Vector2i, focus: Vector3, priority: float) -> Tile:
	if _tiles.has(key):
		var existing: Tile = _tiles[key]
		if existing.state != TileState.SAMPLING and existing.state != TileState.BAKING and priority > existing.priority:
			existing.priority = priority
			existing.focus = focus
		return existing
	if _tiles.size() >= MAX_TILES:
		if not _evict_one(focus):
			return null
	var tile := Tile.new()
	tile.key = key
	tile.generation = _next_generation
	_next_generation += 1
	tile.priority = priority
	tile.focus = focus
	_init_grid(tile)
	_configure_map()
	var region := NavigationRegion3D.new()
	region.name = "NavTile_%d_%d" % [key.x, key.y]
	region.use_edge_connections = true
	tile.region = region
	add_child(region)
	_tiles[key] = tile
	return tile

func _configure_map() -> void:
	if _map_configured or not is_inside_tree():
		return
	var world := get_world_3d()
	if world == null:
		return
	var map_rid := world.navigation_map
	if map_rid.is_valid():
		NavigationServer3D.map_set_edge_connection_margin(map_rid, EDGE_CONNECTION_MARGIN)
		_map_configured = true

func _init_grid(tile: Tile) -> void:
	var core_min_x := float(tile.key.x) * TILE_SIZE
	var core_min_z := float(tile.key.y) * TILE_SIZE
	var ix0 := floori(core_min_x - TILE_PAD)
	var ix1 := floori(core_min_x + TILE_SIZE + TILE_PAD)
	var iz0 := floori(core_min_z - TILE_PAD)
	var iz1 := floori(core_min_z + TILE_SIZE + TILE_PAD)
	tile.ix0 = ix0
	tile.iz0 = iz0
	tile.nx = ix1 - ix0 + 1
	tile.nz = iz1 - iz0 + 1
	tile.heights.resize(tile.nx * tile.nz)

func _evict_one(focus: Vector3) -> bool:
	var victim_key := Vector2i.ZERO
	var has_victim := false
	var worst := -1.0
	for key in _tiles:
		var tile: Tile = _tiles[key]
		if tile == _active:
			continue
		var centre := Vector3((float(tile.key.x) + 0.5) * TILE_SIZE, 0.0, (float(tile.key.y) + 0.5) * TILE_SIZE)
		var d := Vector2(centre.x - focus.x, centre.z - focus.z).length_squared()
		if tile.state == TileState.READY:
			d += 0.001
		if d > worst:
			worst = d
			victim_key = key
			has_victim = true
	if not has_victim:
		return false
	var victim: Tile = _tiles[victim_key]
	victim.generation = _next_generation
	_next_generation += 1
	if victim.region != null and is_instance_valid(victim.region):
		victim.region.queue_free()
	_tiles.erase(victim_key)
	return true

func _mark_dirty(tile: Tile, pos: Vector3, radius: float) -> void:
	tile.generation = _next_generation
	_next_generation += 1
	tile.priority = DIRTY_PRIORITY
	tile.focus = pos
	tile.dirty_centers.append(pos)
	tile.dirty_radii.append(radius)
	if not tile.has_heights:
		tile.needs_full = true
	tile.state = TileState.QUEUED
	tile.cursor = 0
	if _active == tile:
		_active = null

func _is_lattice_dirty(tile: Tile, idx: int) -> bool:
	if tile.needs_full:
		return true
	var gx := tile.ix0 + (idx % tile.nx)
	var gz := tile.iz0 + (idx / tile.nx)
	var px := float(gx) + SAMPLE_STEP * 0.5
	var pz := float(gz) + SAMPLE_STEP * 0.5
	for i in tile.dirty_centers.size():
		var c: Vector3 = tile.dirty_centers[i]
		var r: float = tile.dirty_radii[i] + DIRTY_MARGIN
		var dx := px - c.x
		var dz := pz - c.z
		if dx * dx + dz * dz <= r * r:
			return true
	return false

func _select_active() -> Tile:
	if _active != null:
		var active_valid: bool = _tiles.get(_active.key) == _active and (_active.state == TileState.SAMPLING or _active.state == TileState.QUEUED)
		if active_valid:
			var preempt := false
			for key in _tiles:
				var other: Tile = _tiles[key]
				if other == _active:
					continue
				if other.state == TileState.QUEUED and other.priority > _active.priority + 0.5:
					preempt = true
					break
			if not preempt:
				if _active.state == TileState.QUEUED:
					_active.state = TileState.SAMPLING
					_active.cursor = 0
				return _active
			_active.state = TileState.QUEUED
			_active.cursor = 0
		_active = null
	var best: Tile = null
	var best_priority: float = -INF
	var best_dist: float = INF
	for key in _tiles:
		var tile: Tile = _tiles[key]
		if tile.state != TileState.QUEUED:
			continue
		var centre := Vector3((float(tile.key.x) + 0.5) * TILE_SIZE, 0.0, (float(tile.key.y) + 0.5) * TILE_SIZE)
		var focus := _last_focus if _focus_valid else Vector3.ZERO
		var dist := Vector2(centre.x - focus.x, centre.z - focus.z).length_squared()
		if tile.priority > best_priority + 0.001 or (absf(tile.priority - best_priority) <= 0.001 and dist < best_dist):
			best = tile
			best_priority = tile.priority
			best_dist = dist
	if best == null:
		return null
	best.state = TileState.SAMPLING
	best.cursor = 0
	_active = best
	return best

func _tick_work(started_usec: int) -> void:
	var tile := _select_active()
	if tile == null:
		return
	var total := tile.nx * tile.nz
	var budget := float(SAMPLE_BUDGET_USEC)
	while tile.cursor < total:
		if _frame_lattice > 0 and (float(Time.get_ticks_usec() - started_usec) >= budget \
				or _frame_lattice >= MAX_LATTICE_PER_FRAME):
			break
		if not tile.has_heights or _is_lattice_dirty(tile, tile.cursor):
			var gx := tile.ix0 + (tile.cursor % tile.nx)
			var gz := tile.iz0 + (tile.cursor / tile.nx)
			tile.heights[tile.cursor] = _sample_height(float(gx) + SAMPLE_STEP * 0.5, float(gz) + SAMPLE_STEP * 0.5)
			samples_taken += 1
		tile.cursor += 1
		_frame_lattice += 1
	if tile.cursor >= total:
		if _frame_bakes >= MAX_BAKES_PER_FRAME:
			return
		tile.has_heights = true
		tile.needs_full = false
		tile.dirty_centers.clear()
		tile.dirty_radii.clear()
		_launch_bake(tile)

func _launch_bake(tile: Tile) -> void:
	var faces := _build_faces(tile)
	var mesh := NavigationMesh.new()
	mesh.cell_size = NAV_CELL_SIZE
	mesh.cell_height = NAV_CELL_SIZE
	mesh.agent_radius = NAV_AGENT_RADIUS
	mesh.agent_height = NAV_AGENT_HEIGHT
	mesh.agent_max_climb = NAV_MAX_CLIMB
	mesh.agent_max_slope = NAV_MAX_SLOPE
	mesh.region_min_size = NAV_REGION_MIN_SIZE
	var source := NavigationMeshSourceGeometryData3D.new()
	if not faces.is_empty():
		source.add_faces(faces, Transform3D.IDENTITY)
	tile.bake_mesh = mesh
	tile.state = TileState.BAKING
	tile.priority = 0.0
	_active = null
	_frame_bakes += 1
	max_bakes_per_frame = maxi(max_bakes_per_frame, _frame_bakes)
	tiles_baked += 1
	NavigationServer3D.bake_from_source_geometry_data_async(mesh, source, Callable(self, "_on_bake_done").bind(tile.key, tile.generation))

func _on_bake_done(key: Vector2i, generation: int, _extra: Variant = null) -> void:
	var started := Time.get_ticks_usec()
	if _tiles.has(key):
		var tile: Tile = _tiles[key]
		if tile.generation == generation and tile.state == TileState.BAKING:
			if tile.region != null and is_instance_valid(tile.region) and tile.bake_mesh != null:
				tile.region.navigation_mesh = _clip_to_core(tile.bake_mesh, tile.key)
			tile.state = TileState.READY
	_extra_usec += Time.get_ticks_usec() - started

func _clip_to_core(baked: NavigationMesh, key: Vector2i) -> NavigationMesh:
	var out := NavigationMesh.new()
	out.cell_size = baked.cell_size
	out.cell_height = baked.cell_height
	out.agent_radius = baked.agent_radius
	out.agent_height = baked.agent_height
	out.agent_max_climb = baked.agent_max_climb
	out.agent_max_slope = baked.agent_max_slope
	out.region_min_size = baked.region_min_size
	var min_x := float(key.x) * TILE_SIZE
	var min_z := float(key.y) * TILE_SIZE
	var max_x := min_x + TILE_SIZE
	var max_z := min_z + TILE_SIZE
	var verts := baked.get_vertices()
	var welded := PackedVector3Array()
	var index_of: Dictionary = {}
	var polygons: Array[PackedInt32Array] = []
	for pi in baked.get_polygon_count():
		var poly := baked.get_polygon(pi)
		var pts: Array[Vector3] = []
		for vi in poly:
			pts.append(verts[vi])
		var clipped := _clip_rect_xz(pts, min_x, min_z, max_x, max_z)
		if clipped.size() < 3:
			continue
		var indices := PackedInt32Array()
		var last_key := Vector3i(2147483647, 2147483647, 2147483647)
		for p in clipped:
			var wkey := Vector3i(roundi(p.x * WELD_SCALE), roundi(p.y * WELD_SCALE), roundi(p.z * WELD_SCALE))
			if wkey == last_key:
				continue
			last_key = wkey
			if not index_of.has(wkey):
				index_of[wkey] = welded.size()
				welded.append(p)
			indices.append(int(index_of[wkey]))
		if indices.size() >= 3:
			polygons.append(indices)
	out.set_vertices(welded)
	for indices in polygons:
		out.add_polygon(indices)
	return out

func _clip_rect_xz(pts: Array[Vector3], min_x: float, min_z: float, max_x: float, max_z: float) -> Array[Vector3]:
	var out := _clip_axis_xz(pts, true, min_x, true)
	out = _clip_axis_xz(out, true, max_x, false)
	out = _clip_axis_xz(out, false, min_z, true)
	out = _clip_axis_xz(out, false, max_z, false)
	return out

func _clip_axis_xz(pts: Array[Vector3], on_x: bool, limit: float, keep_greater: bool) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var n := pts.size()
	if n == 0:
		return out
	var prev := pts[n - 1]
	var prev_v := prev.x if on_x else prev.z
	var prev_in: bool = (prev_v >= limit) if keep_greater else (prev_v <= limit)
	for i in n:
		var cur := pts[i]
		var cur_v := cur.x if on_x else cur.z
		var cur_in: bool = (cur_v >= limit) if keep_greater else (cur_v <= limit)
		if cur_in != prev_in:
			var denom := cur_v - prev_v
			if absf(denom) > 0.000001:
				var t := (limit - prev_v) / denom
				out.append(prev.lerp(cur, clampf(t, 0.0, 1.0)))
		if cur_in:
			out.append(cur)
		prev = cur
		prev_v = cur_v
		prev_in = cur_in
	return out

func _build_faces(tile: Tile) -> PackedVector3Array:
	var faces := PackedVector3Array()
	var nx := tile.nx
	var nz := tile.nz
	var ix0 := tile.ix0
	var iz0 := tile.iz0
	var heights := tile.heights
	var x0 := float(ix0) + SAMPLE_STEP * 0.5
	var z0 := float(iz0) + SAMPLE_STEP * 0.5
	for j in range(nz - 1):
		var row0 := j * nx
		var row1 := row0 + nx
		var za := z0 + float(j) * SAMPLE_STEP
		var zb := za + SAMPLE_STEP
		for i in range(nx - 1):
			var xa := x0 + float(i) * SAMPLE_STEP
			var xb := xa + SAMPLE_STEP
			var a := Vector3(xa, heights[row0 + i], za)
			var b := Vector3(xb, heights[row0 + i + 1], za)
			var c := Vector3(xb, heights[row1 + i + 1], zb)
			var d := Vector3(xa, heights[row1 + i], zb)
			faces.append(a)
			faces.append(b)
			faces.append(c)
			faces.append(a)
			faces.append(c)
			faces.append(d)
	return faces

## Place this node in physical world space so its logical-coordinate regions (and their
## baked navigation meshes) coincide with the terrain after ground.shift_origin().
func _sync_origin() -> void:
	if _ground == null or not is_instance_valid(_ground):
		return
	var desired := Vector3.ZERO
	if _ground.has_method("logical_to_world"):
		desired = _ground.call("logical_to_world", Vector3.ZERO)
	elif "origin_shift" in _ground:
		desired = -Vector3(_ground.get("origin_shift"))
	if position != desired:
		position = desired

func _sample_height(x: float, z: float) -> float:
	if _ground.has_method("height_at"):
		return float(_ground.call("height_at", x, z))
	if _ground.has_method("base_height_at"):
		return float(_ground.call("base_height_at", x, z))
	return 0.0

func _to_logical(p: Vector3) -> Vector3:
	if _ground != null and is_instance_valid(_ground) and _ground.has_method("world_to_logical"):
		return _ground.call("world_to_logical", p)
	return p
