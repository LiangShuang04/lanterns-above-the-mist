extends Node3D
## FeatureStream: streams deterministic scenery cells (rock clusters, pines, bamboo groves,
## karst peaks) around a followed node, with StaticBody3D collision and session-persistent
## clear_around().
##
## Units: metres, logical world coordinates (same space as ground.gd's features and edits:
## base_height_at(x, z), cell_features() pos, clear_around() pos). Cell nodes and collision
## are placed in physical world space through ground.logical_to_world(), and the followed
## node's physical global_position is mapped back with ground.world_to_logical(); when
## ground.origin_shift changes, loaded cell nodes are re-positioned to stay on the terrain.
## This node must sit at the world origin with an identity transform.
## Threading: setup(), follow(), clear_around() and all queries are main-thread only.
## Cell building is spread over frames in _process() under FRAME_BUDGET_MS per frame.
## Readiness: is_idle() query plus the `idle` and `cell_built(cell)` signals.
## Determinism: every cell is seeded from (world_seed, cell) only, so a cell is identical
## after leaving and returning; cleared areas only filter the same planned features.

signal cell_built(cell: Vector2i)
signal idle

const CELL_SIZE := 128.0
const LOAD_RADIUS := 2
const ORIGIN_CLEAR_RADIUS := 60.0
const FRAME_BUDGET_MS := 0.5
const MAX_STAGES_PER_FRAME := 64

const ROCK_CLUSTERS_PER_CELL := 3
const ROCKS_PER_CLUSTER_MIN := 3
const ROCKS_PER_CLUSTER_MAX := 5
const ROCK_SCALE_MIN := 0.45
const ROCK_SCALE_MAX := 1.7

const PINES_MIN := 5
const PINES_MAX := 8
const PINE_SCALE_MIN := 1.2
const PINE_SCALE_MAX := 2.4

const GROVE_CHANCE := 0.75
const GROVE_RADIUS := 2.6
const GROVE_STALKS_MIN := 14
const GROVE_STALKS_MAX := 22
const GROVE_HEIGHT := 9.8

const KARST_CHANCE := 0.6
const KARST_SIDES := 12
const KARST_SEGMENTS := 7
const KARST_HEIGHT_MIN := 55.0
const KARST_HEIGHT_MAX := 110.0
const KARST_PINE_SCALE := 2.2

const STAGE_ROCKS := 0
const STAGE_PINES := 1
const STAGE_GROVE := 2
const STAGE_KARST := 3
const STAGE_KARST_FINISH := 4
const STAGE_BODIES := 5
const STAGE_BODIES_TRUNK := 6
const STAGE_BODIES_KARST := 7
const STAGE_DONE := 8

class _KarstTask:
	extends RefCounted
	var mesh: Mesh = null
	var shape: Shape3D = null
	var spots: Array = []

class _Job:
	var cell: Vector2i = Vector2i.ZERO
	var node: Node3D = null
	var stage: int = STAGE_ROCKS
	var rock_shapes: Array = []
	var trunk_shapes: Array = []
	var karst_shapes: Array = []
	var features: Array[Dictionary] = []
	var body: StaticBody3D = null
	var karst_task_id: int = -1
	var karst_task: _KarstTask = null
	var k_lx: float = 0.0
	var k_lz: float = 0.0
	var k_hy: float = 0.0
	var k_br: float = 0.0
	var k_h: float = 0.0
	var k_phase: float = 0.0
	var k_pine_scale: float = 0.0

var world_seed: int = 1337

var _ground: Node = null
var _use_base := false
var _use_height := false
var _follow: Node3D = null
var _active := false
var _focus_cell := Vector2i(0x7fffffff, 0)
var _loaded: Dictionary = {}
var _features_by_cell: Dictionary = {}
var _jobs: Dictionary = {}
var _orphan_tasks: Array[int] = []
var _queue: Array[Vector2i] = []
var _cleared: Array[Dictionary] = []
var _origin_shift := Vector3i.ZERO
var _has_origin_shift := false

var _rock_mesh: Mesh = null
var _pine_mesh: Mesh = null
var _bamboo_mesh: Mesh = null
var _rock_mat: StandardMaterial3D = null
var _pine_mat: StandardMaterial3D = null
var _bamboo_mat: ShaderMaterial = null
var _karst_mat: ShaderMaterial = null

var _last_frame_ms := 0.0
var _max_frame_ms := 0.0
var _total_work_ms := 0.0
var _frames_worked := 0
var _cells_built := 0
var _features_built := 0
var _stages_done := 0
var _max_stages_per_frame := 0
var tasks_waited := 0

func _ready() -> void:
	set_process(true)

## ground: any Node with base_height_at(x, z) (preferred) or height_at(x, z) in metres.
func setup(ground: Node, seed_value: int) -> void:
	_ground = ground
	world_seed = seed_value
	_use_base = ground != null and ground.has_method("base_height_at")
	_use_height = ground != null and ground.has_method("height_at")
	_clear_all_cells()
	_cleared.clear()
	_build_caches()
	_has_origin_shift = _ground != null and is_instance_valid(_ground) and "origin_shift" in _ground
	_origin_shift = _current_origin_shift()
	_focus_cell = Vector2i(0x7fffffff, 0)
	_active = _follow != null and is_instance_valid(_follow)

## Follow a node; cells within LOAD_RADIUS (Chebyshev) of its logical cell stay loaded.
func follow(node: Node3D) -> void:
	_follow = node
	_active = node != null and is_instance_valid(node)
	_focus_cell = Vector2i(0x7fffffff, 0)
	_sync_origin()
	if _active:
		var pos: Vector3 = node.global_position if node.is_inside_tree() else node.position
		var logical := _to_logical(pos)
		_focus_cell = _cell_of(logical.x, logical.z)
		_refresh_cells()

## Remove every feature overlapping the logical XZ circle (pos.x, pos.z, radius) and keep
## it gone for the rest of the session (survives cell unload/reload). pos is in logical
## coordinates (same space as base_height_at and cell_features()).
func clear_around(pos: Vector3, radius: float) -> void:
	if radius <= 0.0:
		return
	var c := Vector2(pos.x, pos.z)
	_cleared.append({"pos": c, "radius": radius})
	var cx0 := int(floor((c.x - radius) / CELL_SIZE))
	var cx1 := int(floor((c.x + radius) / CELL_SIZE))
	var cz0 := int(floor((c.y - radius) / CELL_SIZE))
	var cz1 := int(floor((c.y + radius) / CELL_SIZE))
	var hit: Array[Vector2i] = []
	for cx in range(cx0, cx1 + 1):
		for cz in range(cz0, cz1 + 1):
			var cell := Vector2i(cx, cz)
			if _loaded.has(cell) or _jobs.has(cell):
				hit.append(cell)
	for cell in hit:
		_remove_cell(cell)
	if _active:
		_refresh_cells()

## True when no cell is queued, being built, or stale after the followed node moved cells.
func is_idle() -> bool:
	if not _queue.is_empty():
		return false
	if _follow != null and is_instance_valid(_follow):
		var pos: Vector3 = _to_logical(_follow.global_position)
		if _cell_of(pos.x, pos.z) != _focus_cell:
			return false
	return true

## Cells currently fully built.
func loaded_cells() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for cell in _loaded.keys():
		out.append(cell)
	return out

func cell_node(cell: Vector2i) -> Node3D:
	if _loaded.has(cell):
		return _loaded[cell] as Node3D
	return null

## Features placed in a loaded cell: [{kind: String, pos: Vector3 (world), radius: float}].
func cell_features(cell: Vector2i) -> Array[Dictionary]:
	if _features_by_cell.has(cell):
		return _features_by_cell[cell] as Array[Dictionary]
	return [] as Array[Dictionary]

func pending_count() -> int:
	return _queue.size()

## Measured build cost: max_frame_ms is the worst single _process build slice.
func stats() -> Dictionary:
	return {
		"max_frame_ms": _max_frame_ms,
		"last_frame_ms": _last_frame_ms,
		"total_work_ms": _total_work_ms,
		"frames_worked": _frames_worked,
		"cells_built": _cells_built,
		"features_built": _features_built,
		"stages_done": _stages_done,
		"max_stages_per_frame": _max_stages_per_frame,
		"loaded_cells": _loaded.size(),
		"pending_cells": _queue.size(),
		"cleared_areas": _cleared.size(),
	}

func reset_stats() -> void:
	_last_frame_ms = 0.0
	_max_frame_ms = 0.0
	_total_work_ms = 0.0
	_frames_worked = 0
	_cells_built = 0
	_features_built = 0
	_stages_done = 0
	_max_stages_per_frame = 0

func _build_caches() -> void:
	_rock_mesh = Scenery._fallback_rock_mesh(world_seed + 401, 1.0, 0.55)
	_pine_mesh = Scenery._pine_mesh(world_seed + 911)
	_bamboo_mesh = Scenery._bamboo_mesh(world_seed + 920, GROVE_HEIGHT, Vector2(0.4, 0.2))
	_rock_mat = StandardMaterial3D.new()
	_rock_mat.vertex_color_use_as_albedo = true
	_rock_mat.roughness = 0.95
	_rock_mat.metallic_specular = 0.2
	_rock_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_pine_mat = StandardMaterial3D.new()
	_pine_mat.vertex_color_use_as_albedo = true
	_pine_mat.albedo_color = Color(0.72, 0.95, 0.55)
	_pine_mat.roughness = 0.95
	_pine_mat.metallic_specular = 0.2
	_pine_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_bamboo_mat = Scenery._foliage_material(0.55, 0.035, Color(0.34, 0.52, 0.16), 0.60)
	_bamboo_mat.set_shader_parameter("proc_tint", Color(0.78, 0.92, 0.62))
	_karst_mat = Scenery._peak_material(0.08)
	_karst_mat.set_shader_parameter("stone_scale", 0.11)
	_karst_mat.set_shader_parameter("moss_scale", 0.24)

func _process(_delta: float) -> void:
	_sync_origin()
	if _follow != null and is_instance_valid(_follow):
		var pos: Vector3 = _to_logical(_follow.global_position)
		var fc := _cell_of(pos.x, pos.z)
		if fc != _focus_cell:
			_focus_cell = fc
			_refresh_cells()
	_reap_orphan_tasks()
	if _queue.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	var budget_usec := int(FRAME_BUDGET_MS * 1000.0)
	var waiting: Array[Vector2i] = []
	var count := _queue.size()
	var frame_stages := 0
	for _i in count:
		if _queue.is_empty():
			break
		var cell: Vector2i = _queue.pop_front()
		if not _jobs.has(cell):
			continue
		var job: _Job = _jobs[cell]
		if job.stage == STAGE_KARST_FINISH and job.karst_task_id >= 0 \
				and not WorkerThreadPool.is_task_completed(job.karst_task_id):
			waiting.append(cell)
			continue
		_run_stage(job)
		frame_stages += 1
		_stages_done += 1
		if job.stage >= STAGE_DONE:
			_finish_job(job)
		else:
			_queue.append(cell)
		if frame_stages >= MAX_STAGES_PER_FRAME or Time.get_ticks_usec() - t0 >= budget_usec:
			break
	for c in waiting:
		_queue.append(c)
	if frame_stages > _max_stages_per_frame:
		_max_stages_per_frame = frame_stages
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	_last_frame_ms = elapsed_ms
	_total_work_ms += elapsed_ms
	_frames_worked += 1
	if elapsed_ms > _max_frame_ms:
		_max_frame_ms = elapsed_ms
	if _queue.is_empty():
		emit_signal("idle")

# Wait for every unfinished WorkerThreadPool task this node started before leaving the
# tree, so no task slot or worker points at a freed FeatureStream.
func _exit_tree() -> void:
	for cell in _jobs:
		var job: _Job = _jobs[cell]
		if job.karst_task_id >= 0:
			WorkerThreadPool.wait_for_task_completion(job.karst_task_id)
			job.karst_task_id = -1
			tasks_waited += 1
		job.karst_task = null
	_jobs.clear()
	_queue.clear()
	for id in _orphan_tasks:
		WorkerThreadPool.wait_for_task_completion(id)
		tasks_waited += 1
	_orphan_tasks.clear()

# Karst meshes built on worker threads whose cell was unloaded before finishing must
# still be awaited so their task slots are released.
func _reap_orphan_tasks() -> void:
	if _orphan_tasks.is_empty():
		return
	var still: Array[int] = []
	for id in _orphan_tasks:
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
		else:
			still.append(id)
	_orphan_tasks = still

func _cell_of(x: float, z: float) -> Vector2i:
	return Vector2i(int(floor(x / CELL_SIZE)), int(floor(z / CELL_SIZE)))

# ---------------------------------------------------------------- logical <-> physical
func _current_origin_shift() -> Vector3i:
	if _ground != null and is_instance_valid(_ground) and "origin_shift" in _ground:
		return Vector3i(_ground.get("origin_shift"))
	return Vector3i.ZERO

func _to_logical(p: Vector3) -> Vector3:
	if _ground != null and is_instance_valid(_ground) and _ground.has_method("world_to_logical"):
		return _ground.call("world_to_logical", p)
	return p

func _to_world(p: Vector3) -> Vector3:
	if _ground != null and is_instance_valid(_ground) and _ground.has_method("logical_to_world"):
		return _ground.call("logical_to_world", p)
	return p

func _cell_origin(cell: Vector2i) -> Vector3:
	return Vector3(float(cell.x) * CELL_SIZE, 0.0, float(cell.y) * CELL_SIZE)

func _cell_physical(cell: Vector2i) -> Vector3:
	return _to_world(_cell_origin(cell))

## Re-position every loaded/building cell node when ground.origin_shift changes, so
## scenery and its collision stay on the (re-positioned) terrain after a floating-origin
## shift. The logical cell data itself never changes.
func _sync_origin() -> void:
	if _ground == null or not is_instance_valid(_ground):
		return
	var cur := _current_origin_shift()
	if _has_origin_shift and cur == _origin_shift:
		return
	_has_origin_shift = "origin_shift" in _ground
	_origin_shift = cur
	for cell in _loaded:
		var node: Node3D = _loaded[cell] as Node3D
		if node != null and is_instance_valid(node):
			node.position = _cell_physical(cell)
	for cell in _jobs:
		var job: _Job = _jobs[cell]
		if job.node != null and is_instance_valid(job.node):
			job.node.position = _cell_physical(cell)

func _cell_seed(cell: Vector2i) -> int:
	var h: int = (world_seed * 374761393 + cell.x * 668265263 + cell.y * 1442695041 + 1013904223) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return (h ^ (h >> 16)) & 0x7fffffff

func _rng_for(cell: Vector2i, salt: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = _cell_seed(cell) ^ salt
	return rng

func _height_at(x: float, z: float) -> float:
	if _use_base:
		return float(_ground.call("base_height_at", x, z))
	if _use_height:
		return float(_ground.call("height_at", x, z))
	return 0.0

func _blocked(world_xz: Vector2, footprint: float) -> bool:
	if world_xz.length() <= ORIGIN_CLEAR_RADIUS + footprint:
		return true
	for a in _cleared:
		var ap: Vector2 = a["pos"]
		if world_xz.distance_to(ap) <= float(a["radius"]) + footprint:
			return true
	return false

func _refresh_cells() -> void:
	if not _active:
		return
	var want: Array[Vector2i] = []
	for dx in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
		for dz in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
			want.append(Vector2i(_focus_cell.x + dx, _focus_cell.y + dz))
	want.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - _focus_cell).length_squared() < (b - _focus_cell).length_squared())
	var drop: Array[Vector2i] = []
	for cell in _loaded.keys():
		if not want.has(cell):
			drop.append(cell)
	for cell in _jobs.keys():
		if not want.has(cell):
			drop.append(cell)
	for cell in drop:
		_remove_cell(cell)
	for cell in want:
		if not _loaded.has(cell) and not _jobs.has(cell):
			_enqueue_cell(cell)

func _enqueue_cell(cell: Vector2i) -> void:
	var node := Node3D.new()
	node.name = "Cell_%d_%d" % [cell.x, cell.y]
	node.position = _cell_physical(cell)
	node.set_meta("cell", cell)
	add_child(node)
	var job := _Job.new()
	job.cell = cell
	job.node = node
	_jobs[cell] = job
	_queue.append(cell)

func _remove_cell(cell: Vector2i) -> void:
	var node: Node3D = null
	if _jobs.has(cell):
		var job: _Job = _jobs[cell]
		node = job.node
		if job.karst_task_id >= 0:
			_orphan_tasks.append(job.karst_task_id)
			job.karst_task_id = -1
		job.karst_task = null
		_jobs.erase(cell)
		var qi := _queue.find(cell)
		if qi >= 0:
			_queue.remove_at(qi)
	elif _loaded.has(cell):
		node = _loaded[cell] as Node3D
		_loaded.erase(cell)
		_features_by_cell.erase(cell)
	if node != null and is_instance_valid(node):
		if node.get_parent() == self:
			remove_child(node)
		node.queue_free()

func _clear_all_cells() -> void:
	var cells: Array[Vector2i] = []
	for cell in _loaded.keys():
		cells.append(cell)
	for cell in _jobs.keys():
		cells.append(cell)
	for cell in cells:
		_remove_cell(cell)
	_queue.clear()
	_jobs.clear()
	_loaded.clear()
	_features_by_cell.clear()

func _finish_job(job: _Job) -> void:
	var cell := job.cell
	_jobs.erase(cell)
	_loaded[cell] = job.node
	_features_by_cell[cell] = job.features
	_cells_built += 1
	emit_signal("cell_built", cell)

func _run_stage(job: _Job) -> void:
	match job.stage:
		STAGE_ROCKS:
			_build_rocks(job)
		STAGE_PINES:
			_build_pines(job)
		STAGE_GROVE:
			_build_grove(job)
		STAGE_KARST:
			_karst_start(job)
		STAGE_KARST_FINISH:
			_karst_finish(job)
		STAGE_BODIES:
			_build_bodies(job)
		STAGE_BODIES_TRUNK:
			_build_bodies_trunk(job)
		STAGE_BODIES_KARST:
			_build_bodies_karst(job)
		_:
			pass
	job.stage += 1

func _world_xz(cell: Vector2i, lx: float, lz: float) -> Vector2:
	return Vector2(float(cell.x) * CELL_SIZE + lx, float(cell.y) * CELL_SIZE + lz)

# ------------------------------------------------------------------ stage 0: rocks
func _build_rocks(job: _Job) -> void:
	var cell := job.cell
	var ox := float(cell.x) * CELL_SIZE
	var oz := float(cell.y) * CELL_SIZE
	var rng := _rng_for(cell, 0x524F434B)
	var xfs: Array[Transform3D] = []
	for ci in ROCK_CLUSTERS_PER_CELL:
		var center := Vector2(rng.randf_range(8.0, 120.0), rng.randf_range(8.0, 120.0))
		var count := rng.randi_range(ROCKS_PER_CLUSTER_MIN, ROCKS_PER_CLUSTER_MAX)
		for k in count:
			var a := rng.randf() * TAU
			var rr := sqrt(rng.randf()) * 3.5
			var lx := clampf(center.x + cos(a) * rr, 1.0, CELL_SIZE - 1.0)
			var lz := clampf(center.y + sin(a) * rr, 1.0, CELL_SIZE - 1.0)
			var sc := rng.randf_range(ROCK_SCALE_MIN, ROCK_SCALE_MAX)
			var yaw := rng.randf() * TAU
			var tilt_x := rng.randf_range(-0.12, 0.12)
			var tilt_z := rng.randf_range(-0.12, 0.12)
			var sy := rng.randf_range(0.75, 1.15)
			var wx := ox + lx
			var wz := oz + lz
			var foot := sc * 0.9
			if _blocked(Vector2(wx, wz), foot):
				continue
			var hy := _height_at(wx, wz)
			var basis := Basis.from_euler(Vector3(tilt_x, yaw, tilt_z)).scaled(Vector3(sc, sc * sy, sc))
			var local_pos := Vector3(lx, hy + 0.22 * sc, lz)
			xfs.append(Transform3D(basis, local_pos))
			job.rock_shapes.append([local_pos, foot * 0.82, sc * sy * 1.35])
			job.features.append({"kind": "rock", "pos": Vector3(wx, hy, wz), "radius": foot})
	if xfs.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _rock_mesh
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Rocks"
	mmi.multimesh = mm
	mmi.material_override = _rock_mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mmi.visibility_range_end = 220.0
	mmi.visibility_range_end_margin = 20.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	job.node.add_child(mmi)
	_features_built += xfs.size()

# ------------------------------------------------------------------ stage 1: pines
func _build_pines(job: _Job) -> void:
	var cell := job.cell
	var ox := float(cell.x) * CELL_SIZE
	var oz := float(cell.y) * CELL_SIZE
	var rng := _rng_for(cell, 0x50494E45)
	var count := rng.randi_range(PINES_MIN, PINES_MAX)
	var xfs: Array[Transform3D] = []
	for k in count:
		var lx := rng.randf_range(4.0, CELL_SIZE - 4.0)
		var lz := rng.randf_range(4.0, CELL_SIZE - 4.0)
		var sc := rng.randf_range(PINE_SCALE_MIN, PINE_SCALE_MAX)
		var yaw := rng.randf() * TAU
		var hscale := rng.randf_range(0.95, 1.3)
		var wx := ox + lx
		var wz := oz + lz
		var trunk_r := 0.22 * sc
		if _blocked(Vector2(wx, wz), trunk_r):
			continue
		var hy := _height_at(wx, wz)
		var basis := Basis(Vector3.UP, yaw).scaled(Vector3(sc * 1.15, sc * hscale, sc * 1.15))
		var local_pos := Vector3(lx, hy - 0.15, lz)
		xfs.append(Transform3D(basis, local_pos))
		job.trunk_shapes.append([local_pos, trunk_r, 3.0 * sc * hscale])
		job.features.append({"kind": "pine", "pos": Vector3(wx, hy, wz), "radius": trunk_r})
	if xfs.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _pine_mesh
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Pines"
	mmi.multimesh = mm
	mmi.material_override = _pine_mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mmi.visibility_range_end = 270.0
	mmi.visibility_range_end_margin = 30.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	job.node.add_child(mmi)
	_features_built += xfs.size()

# ------------------------------------------------------------------ stage 2: bamboo grove
func _build_grove(job: _Job) -> void:
	var cell := job.cell
	var ox := float(cell.x) * CELL_SIZE
	var oz := float(cell.y) * CELL_SIZE
	var rng := _rng_for(cell, 0x47524F56)
	var exists := rng.randf() <= GROVE_CHANCE
	var cx := rng.randf_range(12.0, CELL_SIZE - 12.0)
	var cz := rng.randf_range(12.0, CELL_SIZE - 12.0)
	var count := rng.randi_range(GROVE_STALKS_MIN, GROVE_STALKS_MAX)
	if not exists:
		return
	var xfs: Array[Transform3D] = []
	var cols: Array[Color] = []
	var customs: Array[Color] = []
	var kept_centers: Array[Vector2] = []
	for k in count:
		var a := rng.randf() * TAU
		var rr := sqrt(rng.randf()) * GROVE_RADIUS
		var lx := clampf(cx + cos(a) * rr, 1.0, CELL_SIZE - 1.0)
		var lz := clampf(cz + sin(a) * rr, 1.0, CELL_SIZE - 1.0)
		var sc := rng.randf_range(0.82, 1.08)
		var yaw := rng.randf() * TAU
		var tilt_x := rng.randf_range(-0.055, 0.055)
		var tilt_z := rng.randf_range(-0.055, 0.055)
		var tint := Color(rng.randf_range(0.72, 0.93), rng.randf_range(0.88, 1.04), rng.randf_range(0.68, 0.90))
		var wx := ox + lx
		var wz := oz + lz
		if _blocked(Vector2(wx, wz), 0.25):
			continue
		var hy := _height_at(wx, wz)
		var basis := Basis.from_euler(Vector3(tilt_x, yaw, tilt_z)).scaled(Vector3.ONE * sc)
		xfs.append(Transform3D(basis, Vector3(lx, hy - 0.05, lz)))
		cols.append(tint)
		customs.append(Color(lx, hy, lz, GROVE_HEIGHT * sc))
		kept_centers.append(Vector2(wx, wz))
		job.features.append({"kind": "grove", "pos": Vector3(wx, hy, wz), "radius": 0.25})
	if xfs.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = _bamboo_mesh
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
		mm.set_instance_color(i, cols[i])
		mm.set_instance_custom_data(i, customs[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Grove"
	mmi.multimesh = mm
	mmi.material_override = _bamboo_mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mmi.visibility_range_end = 200.0
	mmi.visibility_range_end_margin = 20.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	job.node.add_child(mmi)
	var sum := Vector3.ZERO
	for p in kept_centers:
		sum += Vector3(p.x, 0.0, p.y)
	var mid := sum / float(kept_centers.size())
	var mid_local := Vector3(mid.x - ox, _height_at(mid.x, mid.z) + 2.5, mid.z - oz)
	job.trunk_shapes.append([mid_local, GROVE_RADIUS, 5.0])
	_features_built += xfs.size()

# ------------------------------------------------------------------ stage 3/4: karst peak
# The karst mesh is the heaviest per-cell step, so its generation runs on a worker
# thread (STAGE_KARST submits, STAGE_KARST_FINISH installs it on the main thread).
func _karst_start(job: _Job) -> void:
	var cell := job.cell
	var ox := float(cell.x) * CELL_SIZE
	var oz := float(cell.y) * CELL_SIZE
	var rng := _rng_for(cell, 0x4B415253)
	var exists := rng.randf() <= KARST_CHANCE
	var lx := rng.randf_range(24.0, CELL_SIZE - 24.0)
	var lz := rng.randf_range(24.0, CELL_SIZE - 24.0)
	var h := rng.randf_range(KARST_HEIGHT_MIN, KARST_HEIGHT_MAX)
	var br_ratio := rng.randf_range(0.15, 0.22)
	var kind := rng.randi() % 6
	var tone := rng.randf_range(0.88, 1.02)
	var g_tone := rng.randf_range(0.96, 1.03)
	var b_tone := rng.randf_range(0.92, 1.0)
	var phase := rng.randf() * 60.0
	var lean_x := rng.randf_range(-0.18, 0.18)
	var lean_z := rng.randf_range(-0.18, 0.18)
	var pine_scale_a := rng.randf_range(0.85, 1.35)
	if not exists:
		return
	var br := h * br_ratio
	lean_x *= br
	lean_z *= br
	var wx := ox + lx
	var wz := oz + lz
	if _blocked(Vector2(wx, wz), br * 1.5):
		return
	var hy := _height_at(wx, wz)
	var col := Color(tone, tone * g_tone, tone * b_tone)
	job.k_lx = lx
	job.k_lz = lz
	job.k_hy = hy
	job.k_br = br
	job.k_h = h
	job.k_phase = phase
	job.k_pine_scale = pine_scale_a
	var task := _KarstTask.new()
	job.karst_task = task
	job.karst_task_id = WorkerThreadPool.add_task(
		_karst_mesh_task.bind(task, _cell_seed(cell) + 970, br, h, col, phase, lean_x, lean_z, kind))

func _karst_mesh_task(task: _KarstTask, seed_value: int, br: float, h: float, col: Color,
		phase: float, lean_x: float, lean_z: float, kind: int) -> void:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 1.35
	noise.fractal_octaves = 4
	noise.fractal_gain = 0.55
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var spots: Array = []
	Scenery._add_karst(st, noise, 0.0, 0.0, br, h, KARST_SIDES, KARST_SEGMENTS, col, phase,
		lean_x, lean_z, kind, spots)
	st.index()
	task.mesh = st.commit()
	task.spots = spots

func _karst_finish(job: _Job) -> void:
	var task := job.karst_task
	job.karst_task = null
	if job.karst_task_id >= 0:
		WorkerThreadPool.wait_for_task_completion(job.karst_task_id)
		job.karst_task_id = -1
	if task == null or task.mesh == null:
		return
	var cell := job.cell
	var ox := float(cell.x) * CELL_SIZE
	var oz := float(cell.y) * CELL_SIZE
	var lx := job.k_lx
	var lz := job.k_lz
	var hy := job.k_hy
	var h := job.k_h
	var br := job.k_br
	var phase := job.k_phase
	var pine_scale_a := job.k_pine_scale
	var mi := MeshInstance3D.new()
	mi.name = "KarstPeak"
	mi.mesh = task.mesh
	mi.material_override = _karst_mat
	mi.position = Vector3(lx, hy, lz)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	job.node.add_child(mi)
	# Exact mesh collision: follows the flared foot and the narrow irregular crown, so the
	# player neither walks into the flared foot nor stands on a wider cylinder cap in air.
	var shape: Shape3D = task.shape
	if shape == null:
		shape = task.mesh.create_trimesh_shape()
		task.shape = shape
	job.karst_shapes.append([Vector3(lx, hy, lz), 0.0, 0.0, shape])
	job.features.append({"kind": "karst", "pos": Vector3(ox + lx, hy, oz + lz), "radius": br})
	_features_built += 1
	var spots := task.spots
	if not spots.is_empty():
		var xfs: Array[Transform3D] = []
		for s in spots:
			var sp: Vector3 = s[0]
			var sc: float = float(s[1]) * pine_scale_a * KARST_PINE_SCALE
			var basis := Basis(Vector3.UP, phase + float(xfs.size()) * 1.7).scaled(Vector3(sc * 1.15, sc, sc * 1.15))
			xfs.append(Transform3D(basis, Vector3(lx + sp.x, hy + sp.y - 0.15, lz + sp.z)))
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _pine_mesh
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "KarstPines"
		mmi.multimesh = mm
		mmi.material_override = _pine_mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = 300.0
		mmi.visibility_range_end_margin = 30.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		job.node.add_child(mmi)
		_features_built += xfs.size()

# ------------------------------------------------------------------ stage 5-7: collision
func _build_bodies(job: _Job) -> void:
	if job.rock_shapes.is_empty() and job.trunk_shapes.is_empty() and job.karst_shapes.is_empty():
		return
	var body := StaticBody3D.new()
	body.name = "Bodies"
	body.collision_layer = 1
	body.collision_mask = 1
	job.node.add_child(body)
	job.body = body
	_add_shapes(body, "Rock", job.rock_shapes)

func _build_bodies_trunk(job: _Job) -> void:
	if job.body != null:
		_add_shapes(job.body, "Trunk", job.trunk_shapes)

func _build_bodies_karst(job: _Job) -> void:
	if job.body != null:
		_add_shapes(job.body, "Karst", job.karst_shapes)

func _add_shapes(body: StaticBody3D, kind: String, entries: Array) -> void:
	for i in entries.size():
		var e: Array = entries[i]
		var center: Vector3 = e[0]
		var radius: float = e[1]
		var height: float = e[2]
		var shape: Shape3D = null
		if e.size() >= 4 and e[3] is Shape3D:
			shape = e[3] as Shape3D
		else:
			var cyl := CylinderShape3D.new()
			cyl.radius = radius
			cyl.height = maxf(height, 0.2)
			shape = cyl
		var cs := CollisionShape3D.new()
		cs.name = "%sShape_%d" % [kind, i]
		cs.shape = shape
		cs.position = center
		body.add_child(cs)
