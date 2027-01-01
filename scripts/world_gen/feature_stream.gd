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

const CHUNK_SIZE := CELL_SIZE * 0.5
const PINE_SCAN_RANGE := 95.0
const PINE_CONE_RANGE := 340.0
const PINE_THRESHOLD := -0.02
const ROCK_SCAN_RANGE := 150.0
const ROCK_FALLBACK_RANGE := 230.0
const ROCK_THRESHOLD := -0.35
const COVER_THRESHOLD := 0.05
const COVER_RANGE := 95.0
const CLIFF_RANGE := 420.0
const COVER_ATTEMPTS_SHRUB := 12
const COVER_ATTEMPTS_HERB := 18
const COVER_ATTEMPTS_WEED := 18
const COVER_ATTEMPTS_STUMP := 2

const STAGE_ROCKS := 0
const STAGE_PINES := 1
const STAGE_GROVE := 2
const STAGE_UNDERSTORY := 3
const STAGE_KARST := 4
const STAGE_KARST_FINISH := 5
const STAGE_BODIES := 6
const STAGE_BODIES_TRUNK := 7
const STAGE_BODIES_KARST := 8
const STAGE_DONE := 9

# Real CC0 scan uses (ScanLibrary): each entry keeps the old procedural mesh as fallback
# and as the cheap distance LOD step.
const SCAN_ROCK_NEEDS := ["rock_boulder", "rock_mossy_small"]
const SCAN_PINE_NEEDS := ["pine_tree"]
const SCAN_CLIFF_NEEDS := ["rock_cliff", "rock_formation"]
const SCAN_COVER_SPECS := [
	{"kind": "shrub", "need": "shrub", "attempts": COVER_ATTEMPTS_SHRUB, "hmin": 0.8, "hmax": 1.7, "foot": 0.45},
	{"kind": "herb", "need": "herbs", "attempts": COVER_ATTEMPTS_HERB, "hmin": 0.35, "hmax": 0.85, "foot": 0.28},
	{"kind": "weed", "need": "weed", "attempts": COVER_ATTEMPTS_WEED, "hmin": 0.25, "hmax": 0.6, "foot": 0.28},
	{"kind": "stump", "need": "fallen_trunk", "attempts": COVER_ATTEMPTS_STUMP, "hmin": 0.5, "hmax": 1.1, "foot": 0.9},
]

# Scan variant cache shared by every FeatureStream in the process, keyed by the roots so a
# ScanLibrary test that swaps roots gets its own (empty) answer.
static var _scan_variant_cache: Dictionary = {}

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
var _rock_far_mat: Material = null
var _pine_mat: StandardMaterial3D = null
var _bamboo_mat: ShaderMaterial = null
var _karst_mat: ShaderMaterial = null

var _pine_noise: FastNoiseLite = null
var _pine_noise_fine: FastNoiseLite = null
var _cover_noise: FastNoiseLite = null
var _rock_noise: FastNoiseLite = null
var _scan_rocks: Array = []
var _scan_pines: Array = []
var _scan_cliffs: Array = []
var _scan_cover: Dictionary = {}
var _c_scan_pines := 0
var _c_cone_pines := 0
var _c_scan_rocks := 0
var _c_scan_cliffs := 0
var _c_understory := 0
var _tint_lo := Vector3(9.0, 9.0, 9.0)
var _tint_hi := Vector3(-9.0, -9.0, -9.0)
var _scale_lo := INF
var _scale_hi := -INF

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
		"scan_pines": _c_scan_pines,
		"cone_pines": _c_cone_pines,
		"scan_rocks": _c_scan_rocks,
		"scan_cliffs": _c_scan_cliffs,
		"understory": _c_understory,
		"tint_spread": _tint_spread(),
		"scale_spread": _scale_spread(),
	}

func _tint_spread() -> float:
	if _tint_hi.x < _tint_lo.x:
		return 0.0
	return maxf(_tint_hi.x - _tint_lo.x, maxf(_tint_hi.y - _tint_lo.y, _tint_hi.z - _tint_lo.z))

func _scale_spread() -> float:
	if _scale_hi < _scale_lo:
		return 0.0
	return _scale_hi - _scale_lo

func _track_tint(c: Color) -> void:
	_tint_lo = Vector3(minf(_tint_lo.x, c.r), minf(_tint_lo.y, c.g), minf(_tint_lo.z, c.b))
	_tint_hi = Vector3(maxf(_tint_hi.x, c.r), maxf(_tint_hi.y, c.g), maxf(_tint_hi.z, c.b))

func _track_scale(s: float) -> void:
	_scale_lo = minf(_scale_lo, s)
	_scale_hi = maxf(_scale_hi, s)

func reset_stats() -> void:
	_last_frame_ms = 0.0
	_max_frame_ms = 0.0
	_total_work_ms = 0.0
	_frames_worked = 0
	_cells_built = 0
	_features_built = 0
	_stages_done = 0
	_max_stages_per_frame = 0
	_c_scan_pines = 0
	_c_cone_pines = 0
	_c_scan_rocks = 0
	_c_scan_cliffs = 0
	_c_understory = 0
	_tint_lo = Vector3(9.0, 9.0, 9.0)
	_tint_hi = Vector3(-9.0, -9.0, -9.0)
	_scale_lo = INF
	_scale_hi = -INF

func _build_caches() -> void:
	_rock_mesh = Scenery._fallback_rock_mesh(world_seed + 401, 1.0, 0.55)
	_pine_mesh = Scenery._pine_mesh(world_seed + 911)
	_bamboo_mesh = Scenery._bamboo_mesh(world_seed + 920, GROVE_HEIGHT, Vector2(0.4, 0.2))
	_rock_mat = StandardMaterial3D.new()
	_rock_mat.vertex_color_use_as_albedo = true
	_rock_mat.roughness = 0.95
	_rock_mat.metallic_specular = 0.2
	_rock_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# The procedural rock LOD/fallback mesh has no usable UVs (and its plain vertex colour
	# read as a white blob in the mist): give it the same CC0 boulder scan material as the
	# near scan rocks (world triplanar, so no UVs needed), keeping _rock_mat when unfetched.
	_rock_far_mat = _rock_mat
	var far_rock := ScanLibrary.triplanar_material("rock_boulder", Color(1, 1, 1), 2.0)
	if far_rock != null:
		_rock_far_mat = far_rock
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
	_pine_noise = _make_noise(world_seed + 511, 0.016, 3, 0.5)
	_pine_noise_fine = _make_noise(world_seed + 517, 0.055, 2, 0.5)
	_cover_noise = _make_noise(world_seed + 701, 0.030, 3, 0.55)
	_rock_noise = _make_noise(world_seed + 811, 0.022, 2, 0.5)
	_load_scan_caches()

func _make_noise(seed_value: int, freq: float, octaves: int, gain: float) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = seed_value
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = freq
	n.fractal_octaves = octaves
	n.fractal_gain = gain
	return n

func _load_scan_caches() -> void:
	_scan_rocks = []
	for need in SCAN_ROCK_NEEDS:
		var limit := 1 if need == "rock_boulder" else 2
		for v in _scan_variants(String(need), false, limit):
			_scan_rocks.append(v)
	_scan_pines = []
	for need in SCAN_PINE_NEEDS:
		for v in _scan_variants(String(need), true, 2):
			_scan_pines.append(v)
	_scan_cliffs = []
	for need in SCAN_CLIFF_NEEDS:
		for v in _scan_variants(String(need), false, 1):
			# Drop a scan whose own orientation is not upright: cliff instances are yaw-only
			# and must stand within 8 degrees of vertical.
			var up: Vector3 = ((v["local"] as Transform3D).basis.orthonormalized() * Vector3.UP).normalized()
			if rad_to_deg(acos(clampf(up.y, -1.0, 1.0))) < 8.0:
				_scan_cliffs.append(v)
	_scan_cover = {}
	for spec in SCAN_COVER_SPECS:
		var kind := String(spec["kind"])
		var need := String(spec["need"])
		var foliage := kind != "stump"
		_scan_cover[kind] = _scan_variants(need, foliage, 2)

## Noise fields used to gate placement so scenery sits in clumps with bare patches between
## them. "pine" (low + fine octave), "cover" (understory) and "rock" (rock clusters).
func density_at(kind: String, x: float, z: float) -> float:
	match kind:
		"pine":
			if _pine_noise == null:
				return 0.0
			return _pine_noise.get_noise_2d(x, z) + 0.35 * _pine_noise_fine.get_noise_2d(x, z)
		"cover":
			if _cover_noise == null:
				return 0.0
			return _cover_noise.get_noise_2d(x, z)
		"rock":
			if _rock_noise == null:
				return 0.0
			return _rock_noise.get_noise_2d(x, z)
	return 0.0

func _pine_density(x: float, z: float) -> float:
	return density_at("pine", x, z)

# ---------------------------------------------------------------- scan variants
# One variant = one mesh of a scan set (sets like fir_sapling hold 3 separate saplings:
# ScanLibrary.multimesh() would merge them into a clump, so each mesh is its own variant).
static func _scan_variants(need: String, foliage: bool, limit: int) -> Array:
	var key := "%s|%s|%s|%s|%d" % [ScanLibrary.root, ScanLibrary.cc0_root, need, str(foliage), limit]
	if _scan_variant_cache.has(key):
		return _scan_variant_cache[key] as Array
	var out: Array = []
	for raw in ScanLibrary.meshes(need):
		if limit > 0 and out.size() >= limit:
			break
		var src: Mesh = raw["mesh"] as Mesh
		var local: Transform3D = raw["local"] as Transform3D
		if src == null or src.get_surface_count() == 0:
			continue
		var raw_mats: Array = raw.get("materials", []) as Array
		var mats: Array = []
		for s in src.get_surface_count():
			var sm: Material = null
			if s < raw_mats.size():
				sm = raw_mats[s] as Material
			if sm == null:
				sm = src.surface_get_material(s)
			if sm == null and raw.has("material"):
				sm = raw["material"] as Material
			mats.append(_tint_scan_material(sm, foliage))
		var lod := _scan_mesh_lods(src, mats)
		if lod == null:
			continue
		var aabb: AABB = local * src.get_aabb()
		if aabb.size == Vector3.ZERO:
			continue
		var centre := Transform3D(Basis(), Vector3(-aabb.get_center().x, -aabb.position.y, -aabb.get_center().z))
		var aabb_c: AABB = centre * aabb
		out.append({
			"need": need,
			"mesh": lod,
			"local": centre * local,
			"aabb": aabb_c,
			"height": maxf(aabb_c.size.y, 0.05),
			"diameter": maxf(maxf(aabb_c.size.x, aabb_c.size.z), 0.05),
		})
	_scan_variant_cache[key] = out
	return out

static func _tint_scan_material(src: Material, foliage: bool) -> Material:
	if src is BaseMaterial3D:
		var m: BaseMaterial3D = (src as BaseMaterial3D).duplicate() as BaseMaterial3D
		m.vertex_color_use_as_albedo = true
		if foliage:
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		return m
	return src

static func _scan_arrays(mesh: Mesh, s: int) -> Array:
	var arr := mesh.surface_get_arrays(s)
	if arr[Mesh.ARRAY_INDEX] == null or arr[Mesh.ARRAY_NORMAL] == null or arr[Mesh.ARRAY_TANGENT] == null:
		var st := SurfaceTool.new()
		st.create_from(mesh, s)
		st.index()
		if arr[Mesh.ARRAY_NORMAL] == null:
			st.generate_normals()
		if arr[Mesh.ARRAY_TANGENT] == null:
			st.generate_tangents()
		arr = st.commit_to_arrays()
	return arr

static func _scan_mesh_lods(src: Mesh, mats: Array) -> ArrayMesh:
	var im := ImporterMesh.new()
	var any := false
	for s in src.get_surface_count():
		var arr := _scan_arrays(src, s)
		if arr[Mesh.ARRAY_VERTEX] == null:
			continue
		var mat: Material = mats[s] as Material if s < mats.size() else src.surface_get_material(s)
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, mat)
		any = true
	if not any:
		return null
	im.generate_lods(25.0, 60.0, [])
	return im.get_mesh()

func _tint_for(rng: RandomNumberGenerator, kind: String) -> Color:
	match kind:
		"pine":
			return Color(rng.randf_range(0.74, 1.10), rng.randf_range(0.84, 1.18), rng.randf_range(0.70, 1.02))
		"rock":
			return Color(rng.randf_range(0.78, 1.12), rng.randf_range(0.80, 1.12), rng.randf_range(0.72, 1.04))
		"cliff":
			return Color(rng.randf_range(0.78, 1.10), rng.randf_range(0.80, 1.10), rng.randf_range(0.76, 1.06))
		"shrub":
			return Color(rng.randf_range(0.76, 1.10), rng.randf_range(0.86, 1.16), rng.randf_range(0.70, 1.00))
		"herb":
			return Color(rng.randf_range(0.78, 1.12), rng.randf_range(0.88, 1.18), rng.randf_range(0.70, 1.02))
		"weed":
			return Color(rng.randf_range(0.80, 1.14), rng.randf_range(0.86, 1.16), rng.randf_range(0.74, 1.04))
		"stump":
			return Color(rng.randf_range(0.80, 1.12), rng.randf_range(0.78, 1.08), rng.randf_range(0.70, 1.00))
	return Color.WHITE

func _centroid(xfs: Array) -> Vector3:
	var sum := Vector3.ZERO
	for xf in xfs:
		sum += (xf as Transform3D).origin
	return sum / float(maxi(1, xfs.size()))

func _add_mm_node(parent: Node3D, node_name: String, mesh: Mesh, xfs: Array, cols: Array,
		origin: Vector3, material: Material, vis_begin: float, vis_end: float, shadow: bool) -> MultiMeshInstance3D:
	if xfs.is_empty() or mesh == null:
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = xfs.size()
	var inv := Transform3D(Basis(), -origin)
	for i in xfs.size():
		mm.set_instance_transform(i, inv * (xfs[i] as Transform3D))
		var col: Color = Color.WHITE
		if i < cols.size():
			col = cols[i] as Color
		mm.set_instance_color(i, col)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.position = origin
	if material != null:
		mmi.material_override = material
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if vis_begin > 0.0:
		mmi.visibility_range_begin = vis_begin
		mmi.visibility_range_begin_margin = 12.0
	mmi.visibility_range_end = vis_end
	mmi.visibility_range_end_margin = 20.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	parent.add_child(mmi)
	return mmi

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
		STAGE_UNDERSTORY:
			_build_understory(job)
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
# Rock clusters: gate each cluster by the rock density field (bare patches between
# clusters), swap scan boulders (rock_boulder / rock_mossy_small) for the procedural rock
# in the near range and keep the cheap procedural rock as the far LOD step.
func _build_rocks(job: _Job) -> void:
	var cell := job.cell
	var ox := float(cell.x) * CELL_SIZE
	var oz := float(cell.y) * CELL_SIZE
	var rng := _rng_for(cell, 0x524F434B)
	var has_scan := not _scan_rocks.is_empty()
	var scan_xfs: Array = []
	var scan_cols: Array = []
	for i in _scan_rocks.size():
		scan_xfs.append([])
		scan_cols.append([])
	var fb_xfs: Array = []
	var fb_cols: Array = []
	for ci in ROCK_CLUSTERS_PER_CELL:
		var center := Vector2(rng.randf_range(8.0, 120.0), rng.randf_range(8.0, 120.0))
		var count := rng.randi_range(ROCKS_PER_CLUSTER_MIN, ROCKS_PER_CLUSTER_MAX)
		var has_cluster := _rock_noise.get_noise_2d(ox + center.x, oz + center.y) >= ROCK_THRESHOLD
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
			var tint := _tint_for(rng, "rock")
			var vi := 0
			var d_factor := 1.0
			if has_scan:
				vi = rng.randi() % _scan_rocks.size()
				d_factor = rng.randf_range(0.85, 1.15)
			if not has_cluster:
				continue
			var wx := ox + lx
			var wz := oz + lz
			var sc_eff := sc * d_factor
			var foot := sc_eff * 0.9
			if _blocked(Vector2(wx, wz), foot):
				continue
			var hy := _height_at(wx, wz)
			var shape_local := Vector3(lx, hy + 0.22 * sc, lz)
			var shape_h := sc * sy * 1.35
			if has_scan:
				var v: Dictionary = _scan_rocks[vi]
				var vh := float(v["height"])
				var vd := float(v["diameter"])
				var s := 2.0 * sc_eff / maxf(vd, 0.05)
				var s_y := s * sy
				var basis := Basis.from_euler(Vector3(tilt_x, yaw, tilt_z)).scaled(Vector3(s, s_y, s))
				var local_pos := Vector3(lx, hy - 0.08 * s, lz)
				var xarr: Array = scan_xfs[vi]
				var carr: Array = scan_cols[vi]
				xarr.append(Transform3D(basis, local_pos) * (v["local"] as Transform3D))
				carr.append(tint)
				shape_h = maxf(shape_h, vh * s_y * 0.9)
				_c_scan_rocks += 1
			var fb_basis := Basis.from_euler(Vector3(tilt_x, yaw, tilt_z)).scaled(Vector3(sc_eff, sc_eff * sy, sc_eff))
			fb_xfs.append(Transform3D(fb_basis, Vector3(lx, hy + 0.22 * sc_eff, lz)))
			fb_cols.append(tint)
			job.rock_shapes.append([shape_local, foot * 0.82, shape_h])
			job.features.append({"kind": "rock", "pos": Vector3(wx, hy, wz), "radius": foot})
			_track_tint(tint)
			_track_scale(sc_eff)
	if not (fb_xfs as Array).is_empty():
		var origin := _centroid(fb_xfs)
		if has_scan:
			for vi in _scan_rocks.size():
				var sxfs: Array = scan_xfs[vi]
				if (sxfs as Array).is_empty():
					continue
				_add_mm_node(job.node, "RocksScan_%d" % vi, _scan_rocks[vi]["mesh"] as Mesh, sxfs,
					scan_cols[vi] as Array, origin, null, 0.0, ROCK_SCAN_RANGE, true)
			_add_mm_node(job.node, "Rocks", _rock_mesh, fb_xfs, fb_cols, origin, _rock_far_mat,
				ROCK_SCAN_RANGE, ROCK_FALLBACK_RANGE, true)
			_features_built += fb_xfs.size() * 2
		else:
			_add_mm_node(job.node, "Rocks", _rock_mesh, fb_xfs, fb_cols, origin, _rock_far_mat,
				0.0, 220.0, true)
			_features_built += fb_xfs.size()

# ------------------------------------------------------------------ stage 1: pines
# Conifer clumps gated by the pine noise field. Near pines use the CC0 pine scan
# (pine_tree -> pine_sapling_small; conifer_small/conifer_medium are bare until the scans
# are fixed) per 64 m chunk with a visibility range; the procedural cone pine is both the
# distance LOD step and the fallback when scans are missing.
func _build_pines(job: _Job) -> void:
	var cell := job.cell
	var ox := float(cell.x) * CELL_SIZE
	var oz := float(cell.y) * CELL_SIZE
	var rng := _rng_for(cell, 0x50494E45)
	var count := rng.randi_range(PINES_MIN, PINES_MAX)
	var has_scan := not _scan_pines.is_empty()
	var q_vi: Array[int] = [0, 0, 0, 0]
	if has_scan:
		for qi in 4:
			q_vi[qi] = rng.randi() % _scan_pines.size()
	var scan_groups: Dictionary = {}
	var cone_groups: Dictionary = {}
	for k in count:
		var lx0 := rng.randf_range(4.0, CELL_SIZE - 4.0)
		var lz0 := rng.randf_range(4.0, CELL_SIZE - 4.0)
		var sc0 := rng.randf_range(PINE_SCALE_MIN, PINE_SCALE_MAX)
		var yaw0 := rng.randf() * TAU
		var h0 := rng.randf_range(0.95, 1.3)
		var tint0 := _tint_for(rng, "pine")
		var wf0 := rng.randf_range(0.86, 1.14)
		# A clump: 1-3 trees close together so the pine noise field reads as stands.
		var clump_n := rng.randi_range(1, 3)
		var trees: Array = [[lx0, lz0, sc0, yaw0, h0, tint0, wf0]]
		for e in clump_n - 1:
			var ea := rng.randf() * TAU
			var ed := rng.randf_range(1.4, 3.6)
			var ex := clampf(lx0 + cos(ea) * ed, 4.0, CELL_SIZE - 4.0)
			var ez := clampf(lz0 + sin(ea) * ed, 4.0, CELL_SIZE - 4.0)
			var esc := rng.randf_range(PINE_SCALE_MIN, PINE_SCALE_MAX)
			var eyaw := rng.randf() * TAU
			var eh := rng.randf_range(0.95, 1.3)
			var etint := _tint_for(rng, "pine")
			var ewf := rng.randf_range(0.86, 1.14)
			trees.append([ex, ez, esc, eyaw, eh, etint, ewf])
		for t in trees:
			var tr: Array = t
			var lx := float(tr[0])
			var lz := float(tr[1])
			var sc := float(tr[2])
			var yaw := float(tr[3])
			var hscale := float(tr[4])
			var tint := tr[5] as Color
			var wf := float(tr[6])
			var wx := ox + lx
			var wz := oz + lz
			var trunk_r := 0.22 * sc
			if _pine_density(wx, wz) < PINE_THRESHOLD:
				continue
			if _blocked(Vector2(wx, wz), trunk_r):
				continue
			var hy := _height_at(wx, wz)
			var q := (2 if lx >= CHUNK_SIZE else 0) + (1 if lz >= CHUNK_SIZE else 0)
			if has_scan:
				var vi := q_vi[q]
				var v: Dictionary = _scan_pines[vi]
				var target_h := 3.3 * sc * hscale
				var s := target_h / maxf(float(v["height"]), 0.1)
				var basis := Basis(Vector3.UP, yaw).scaled(Vector3(s * wf, s, s * wf))
				var base_pos := Vector3(lx, hy - 0.06 * s, lz)
				var xf := Transform3D(basis, base_pos) * (v["local"] as Transform3D)
				if not scan_groups.has(q):
					scan_groups[q] = {"vi": vi, "xfs": [], "cols": []}
				var sg: Dictionary = scan_groups[q]
				var sg_x: Array = sg["xfs"]
				var sg_c: Array = sg["cols"]
				sg_x.append(xf)
				sg_c.append(tint)
				_c_scan_pines += 1
			var cbasis := Basis(Vector3.UP, yaw).scaled(Vector3(sc * 1.15, sc * hscale, sc * 1.15))
			var cpos := Vector3(lx, hy - 0.15, lz)
			if not cone_groups.has(q):
				cone_groups[q] = {"xfs": [], "cols": []}
			var cg0: Dictionary = cone_groups[q]
			var cg0_x: Array = cg0["xfs"]
			var cg0_c: Array = cg0["cols"]
			cg0_x.append(Transform3D(cbasis, cpos))
			cg0_c.append(tint)
			_c_cone_pines += 1
			_track_tint(tint)
			_track_scale(sc * hscale)
			job.trunk_shapes.append([cpos, trunk_r, 3.0 * sc * hscale])
			job.features.append({"kind": "pine", "pos": Vector3(wx, hy, wz), "radius": trunk_r})
	var cone_i := 0
	var qkeys: Array = cone_groups.keys()
	qkeys.sort()
	for qk in qkeys:
		var cg: Dictionary = cone_groups[qk]
		var cxfs: Array = cg["xfs"]
		if (cxfs as Array).is_empty():
			continue
		var origin := _centroid(cxfs)
		var qnum := int(qk)
		if has_scan and scan_groups.has(qnum):
			var sg2: Dictionary = scan_groups[qnum]
			var sxfs: Array = sg2["xfs"]
			_add_mm_node(job.node, "PinesScan_q%d" % qnum,
				_scan_pines[int(sg2["vi"])]["mesh"] as Mesh, sxfs, sg2["cols"] as Array,
				origin, null, 0.0, PINE_SCAN_RANGE, true)
			_features_built += sxfs.size()
		var nm := "Pines" if cone_i == 0 else "Pines_q%d" % qnum
		_add_mm_node(job.node, nm, _pine_mesh, cxfs, cg["cols"] as Array, origin,
			_pine_mat, PINE_SCAN_RANGE if has_scan else 0.0, PINE_CONE_RANGE if has_scan else 270.0, true)
		_features_built += cxfs.size()
		cone_i += 1

# ------------------------------------------------------------------ stage 2b: understory
# Shrubs, nettles (herbs), periwinkle (weed) and a fallen stump: real scan meshes placed in
# noise patches (lush clumps with bare ground between them), size and hue varied per
# instance. Skipped when the scans are not fetched.
func _build_understory(job: _Job) -> void:
	var cell := job.cell
	var ox := float(cell.x) * CELL_SIZE
	var oz := float(cell.y) * CELL_SIZE
	for spec_i in SCAN_COVER_SPECS.size():
		var spec: Dictionary = SCAN_COVER_SPECS[spec_i]
		var kind := String(spec["kind"])
		var variants: Array = _scan_cover.get(kind, []) as Array
		if variants.is_empty():
			continue
		var rng := _rng_for(cell, 0x434F5645 + spec_i * 7919)
		var vi := rng.randi() % variants.size()
		var v: Dictionary = variants[vi]
		var attempts := int(spec["attempts"])
		var foot := float(spec["foot"])
		var groups: Dictionary = {}
		for k in attempts:
			var lx := rng.randf_range(2.0, CELL_SIZE - 2.0)
			var lz := rng.randf_range(2.0, CELL_SIZE - 2.0)
			var yaw := rng.randf() * TAU
			var h_target := rng.randf_range(float(spec["hmin"]), float(spec["hmax"]))
			var wf := rng.randf_range(0.84, 1.18)
			var tint := _tint_for(rng, kind)
			var wx := ox + lx
			var wz := oz + lz
			if _cover_noise.get_noise_2d(wx, wz) < COVER_THRESHOLD:
				continue
			if _blocked(Vector2(wx, wz), foot):
				continue
			var hy := _height_at(wx, wz)
			var s := h_target / maxf(float(v["height"]), 0.05)
			var basis := Basis(Vector3.UP, yaw).scaled(Vector3(s * wf, s, s * wf))
			var base_pos := Vector3(lx, hy - 0.04 * h_target, lz)
			var xf := Transform3D(basis, base_pos) * (v["local"] as Transform3D)
			var q := (2 if lx >= CHUNK_SIZE else 0) + (1 if lz >= CHUNK_SIZE else 0)
			if not groups.has(q):
				groups[q] = {"xfs": [], "cols": []}
			var ug: Dictionary = groups[q]
			var ug_x: Array = ug["xfs"]
			var ug_c: Array = ug["cols"]
			ug_x.append(xf)
			ug_c.append(tint)
			job.features.append({"kind": kind, "pos": Vector3(wx, hy, wz), "radius": foot})
			_c_understory += 1
			_track_tint(tint)
			_track_scale(h_target)
		for qk in groups:
			var g: Dictionary = groups[qk]
			var xfs: Array = g["xfs"]
			_add_mm_node(job.node, "Understory_%s_%d" % [kind, int(qk)], v["mesh"] as Mesh, xfs,
				g["cols"] as Array, _centroid(xfs), null, 0.0, COVER_RANGE, false)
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
	_add_karst_cliffs(job, lx, lz, hy, h, br, phase)

# Cliff scans (rock_cliff -> mountainside, rock_formation -> rock_face_01) hugging the foot
# of a karst peak so the smooth procedural base reads as broken rock. Every instance is
# yaw-only upright, placed so its transformed AABB overlaps the flared karst foot, and
# seated sink (20-40 % of its height) below the lowest ground under its whole footprint
# (centre + 4 AABB corners), so no corner hangs in the air on a slope. Visual only (the
# exact karst mesh collision stays the single KarstShape_0); skipped when scans are missing.
func _add_karst_cliffs(job: _Job, lx: float, lz: float, _hy: float, h: float, br: float, phase: float) -> void:
	if _scan_cliffs.is_empty():
		return
	var cell := job.cell
	var ox := float(cell.x) * CELL_SIZE
	var oz := float(cell.y) * CELL_SIZE
	var rng := _rng_for(cell, 0x434C4946)
	var count := rng.randi_range(3, 5)
	var xfs: Array = []
	var cols: Array = []
	for i in _scan_cliffs.size():
		xfs.append([])
		cols.append([])
	for ci in count:
		var a := phase * 0.05 + TAU * float(ci) / float(count) + rng.randf_range(-0.35, 0.35)
		var vi := rng.randi() % _scan_cliffs.size()
		var th := clampf(h * rng.randf_range(0.12, 0.22), 5.0, 22.0)
		var yaw := rng.randf() * TAU
		var wf := rng.randf_range(0.88, 1.12)
		var sink := rng.randf_range(0.24, 0.36)
		var near_d := br * rng.randf_range(0.50, 0.78)
		var tint := _tint_for(rng, "cliff")
		var v: Dictionary = _scan_cliffs[vi]
		var s := th / maxf(float(v["height"]), 0.1)
		var basis := Basis(Vector3.UP, yaw).scaled(Vector3(s * wf, s, s * wf))
		var base_xf := Transform3D(basis, Vector3.ZERO) * (v["local"] as Transform3D)
		var up := (base_xf.basis.orthonormalized() * Vector3.UP).normalized()
		var tilt_deg := rad_to_deg(acos(clampf(up.y, -1.0, 1.0)))
		if tilt_deg >= 8.0:
			continue
		var taabb: AABB = base_xf * (v["aabb"] as AABB)
		var hx := taabb.size.x * 0.5
		var hz := taabb.size.z * 0.5
		var c_off := Vector2(taabb.get_center().x, taabb.get_center().z)
		var dir := Vector2(cos(a), sin(a))
		if dir.length() < 0.001:
			dir = Vector2.RIGHT
		dir = dir.normalized()
		var support := absf(dir.x) * hx + absf(dir.y) * hz
		# Put the cliff AABB's inner face near_d metres from the tower axis (inside the
		# flared foot radius br) so the cliff volume overlaps the karst mesh.
		var p2 := Vector2(lx, lz) + dir * (near_d + support) - c_off
		var rx0 := p2.x + taabb.position.x
		var rx1 := p2.x + taabb.end.x
		var rz0 := p2.y + taabb.position.z
		var rz1 := p2.y + taabb.end.z
		var gap := Vector2(lx, lz).distance_to(Vector2(clampf(lx, rx0, rx1), clampf(lz, rz0, rz1)))
		if gap > br * 0.80:
			p2 -= dir * (gap - br * 0.78)
			rx0 = p2.x + taabb.position.x
			rx1 = p2.x + taabb.end.x
			rz0 = p2.y + taabb.position.z
			rz1 = p2.y + taabb.end.z
			gap = Vector2(lx, lz).distance_to(Vector2(clampf(lx, rx0, rx1), clampf(lz, rz0, rz1)))
		if gap >= br * 0.85:
			continue
		var wx := p2.x
		var wz := p2.y
		var gwx := ox + wx
		var gwz := oz + wz
		if _blocked(Vector2(gwx, gwz), maxf(hx, hz) * 0.6):
			continue
		# Ground under the centre and the four transformed-AABB footprint corners.
		var gy_centre := _height_at(gwx, gwz)
		var min_g := gy_centre
		var c0x := ox + rx0
		var c1x := ox + rx1
		var c0z := oz + rz0
		var c1z := oz + rz1
		min_g = minf(min_g, _height_at(c0x, c0z))
		min_g = minf(min_g, _height_at(c1x, c0z))
		min_g = minf(min_g, _height_at(c0x, c1z))
		min_g = minf(min_g, _height_at(c1x, c1z))
		# Seat the transformed AABB bottom sink * height below the lowest ground point.
		var p_y := min_g - sink * taabb.size.y - taabb.position.y
		var base_pos := Vector3(wx, p_y, wz)
		var xf := Transform3D(basis, base_pos) * (v["local"] as Transform3D)
		var xarr: Array = xfs[vi]
		var carr: Array = cols[vi]
		xarr.append(xf)
		carr.append(tint)
		job.features.append({
			"kind": "cliff", "pos": Vector3(gwx, gy_centre, gwz),
			"radius": maxf(float(v["diameter"]) * s * 0.35, 0.5),
			"need": String(v["need"]),
			"bottom": p_y + taabb.position.y,
			"height": th,
			"footprint": Rect2(c0x, c0z, c1x - c0x, c1z - c0z),
			"tilt_deg": tilt_deg,
			"sink": sink,
		})
		_c_scan_cliffs += 1
		_track_tint(tint)
	for vi in _scan_cliffs.size():
		var sxfs: Array = xfs[vi]
		if (sxfs as Array).is_empty():
			continue
		_add_mm_node(job.node, "KarstCliff_%d" % vi, _scan_cliffs[vi]["mesh"] as Mesh, sxfs,
			cols[vi] as Array, _centroid(sxfs), null, 0.0, CLIFF_RANGE, false)
		_features_built += sxfs.size()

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
