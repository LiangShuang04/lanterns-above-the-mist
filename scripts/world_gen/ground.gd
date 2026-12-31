extends Node3D
## Isolated dual-layer xianxia world:
##  - SmoothTerrain: VoxelLodTerrain + VoxelMesherTransvoxel + seeded VoxelGeneratorGraph
##    (endless analytic SDF hills and distant misty ridges; digging/raising edits).
##  - BlockTerrain: VoxelTerrain + VoxelMesherBlocky with an air-only default library
##    (sparse crisp 1 m blocks placed with place_block, removed with remove_block).
##  - Instancer: VoxelInstancer child of SmoothTerrain (grass and fern; CLIPBOX streaming).
##  - One VoxelStreamSQLite database per layer under user://world_gen/<slot>_<layer>.sqlite
##    plus <slot>_meta.json (schema, generator id, seed).
##
## Coordinate contract
##  - LOGICAL coordinates are stable world coordinates used by every public method
##    (height_at, query_surface, dig, raise, place_block, raycast, is_ready_at, ...).
##    Edit database keys are logical block positions too, so they never change.
##  - Physical Godot world coordinates are W = L - origin_shift (origin_shift starts at 0).
##    Both terrain nodes sit at position -origin_shift, viewers/player live at W, so the
##    terrain-local voxel coordinates (voxel tools, streams, generator inputs) stay equal
##    to logical coordinates L. shift_origin() moves the terrain nodes and the followed
##    target; it keeps logical edits and SQLite addressing intact and shrinks physics /
##    render world coordinates, but generator inputs remain logical L (no noise precision
##    gain; see REPORT.md measurements).
##
## Configure world_seed / slot (and optionally initial_origin) before add_child/_ready.
## A slot whose meta file has a different seed/generator/schema is refused: the node
## exposes is_usable() == false and error_text() instead of mixing incompatible edits.

signal edits_saved
signal save_failed(reason: String)
signal load_refused(reason: String)

const STREAM_DIR := "user://world_gen"
const BLOCKS_PATH := "res://data/world_gen/blocks.json"
const TEX_DIR := "res://assets/polyhaven/textures"
const SCHEMA_VERSION := 1
const GENERATOR_ID := "world_gen_graph_v4_misty_peaks_cliffs"
const TERRAIN_SHADER := "res://scripts/world_gen/ground_terrain.gdshader"
const VOXEL_FOLIAGE_SHADER := "res://scripts/world_gen/voxel_foliage.gdshader"
const WIND_FOLIAGE_SHADER := "res://shaders/foliage_wind.gdshader"
## Foliage / rock library: key -> glTF path, density, min scale, max scale,
## min slope, max slope, min height, max height, height falloff, casts shadows.
const FOLIAGE := {
	"grass": ["res://assets/polyhaven/models/grass_medium_01/grass_medium_01_1k.gltf", 1.5, 2.2, 4.4, 0.0, 32.0, -20.0, 55.0, 16.0, false],
	"fern": ["res://assets/polyhaven/models/fern_02/fern_02_1k.gltf", 0.45, 0.85, 1.6, 0.0, 30.0, -20.0, 48.0, 14.0, false],
	"weed": ["res://assets/polyhaven/models/weed_plant_02/weed_plant_02_1k.gltf", 0.2, 1.8, 3.6, 0.0, 27.0, -20.0, 42.0, 12.0, false],
	"shrub_02": ["res://assets/polyhaven/models/shrub_02/shrub_02_1k.gltf", 0.07, 0.35, 0.8, 0.0, 25.0, 2.0, 68.0, 14.0, true],
	"shrub_04": ["res://assets/polyhaven/models/shrub_04/shrub_04_1k.gltf", 0.06, 1.0, 2.2, 0.0, 24.0, 2.0, 70.0, 14.0, true],
	"dead_tree": ["res://assets/polyhaven/models/dead_tree_trunk/dead_tree_trunk_1k.gltf", 0.025, 0.7, 1.3, 0.0, 24.0, 10.0, 90.0, 10.0, true],
	# Instancer rocks sit only on steep slopes (>= 30 deg) and high ground (>= 30 m), so
	# none of them enter the flat spawn meadow or the first 60 m around spawn.
	"rock_07": ["res://assets/polyhaven/models/rock_07/rock_07_1k.gltf", 0.12, 0.8, 3.2, 30.0, 55.0, 30.0, 120.0, 0.0, true],
	"rock_moss": ["res://assets/polyhaven/models/rock_moss_set_01/rock_moss_set_01_1k.gltf", 0.12, 0.35, 0.95, 30.0, 52.0, 30.0, 118.0, 0.0, true],
	"boulder": ["res://assets/polyhaven/models/namaqualand_boulder_02/namaqualand_boulder_02_1k.gltf", 0.05, 0.35, 0.95, 30.0, 50.0, 30.0, 112.0, 0.0, true],
}
## Dense near-spawn meadow cover (MultiMesh chunks around the spawn basin).
## key -> [count within radius, min scale, max scale, casts shadows]
## Grass dominates as a short, dense cover; ferns and weeds are scattered in noise patches.
## rock_07/boulders are placed by _build_rock_clusters() in clusters on slopes well outside
## 60 m; rock_07 near entries are small pebbles (<= 0.6 m) scattered on the meadow; the
## rock_moss MultiMesh meadow layer is retired (large rocks only on instancer cliffs).
const NEAR_FOLIAGE := {
	"grass": [5600, 2.2, 3.6, false],
	"fern": [360, 0.85, 1.5, false],
	"weed": [140, 1.8, 3.0, false],
	"shrub_02": [56, 0.35, 0.78, true],
	"shrub_04": [48, 1.0, 2.1, true],
	"rock_07": [46, 0.9, 3.2, true],
	"rock_moss": [0, 0.35, 0.9, true],
	"boulder": [10, 0.35, 0.85, true],
	"dead_tree": [8, 0.7, 1.2, true],
}
## Small meadow pebbles (rock_07 asset, width 0.32 m base -> <= 0.56 m at max scale, so
## every near rock stays under the 0.6 m "larger rock" budget of AC-1).
const PEBBLE_COUNT := 90
const PEBBLE_SCALE_MIN := 0.55
const PEBBLE_SCALE_MAX := 1.75
const LARGE_ROCK_MIN_WIDTH_M := 0.6
const NEAR_FOLIAGE_RADIUS := 40.0
const NEAR_FOLIAGE_CELL := 16.0
## Large rock clusters on slopes/ledges well outside the 60 m spawn budget.
const ROCK_CLUSTER_RING_MIN := 66.0
const ROCK_CLUSTER_RING_MAX := 120.0
const ROCK_CLUSTER_COUNT := 8
const ROCK_CLUSTER_ROCK07_TOTAL := 46
const ROCK_CLUSTER_BOULDER_TOTAL := 10
const ROCK_CLUSTER_SCALES := {"rock_07": [0.9, 3.2], "boulder": [0.35, 0.85]}
const GROVE_RING_MAX := 140.0
const PINE_RING_MIN := 48.0
const PINE_RING_MAX := 210.0
const KARST_MIN_HEIGHT := 100.0
## Story 002 karst read: denser mesh (32 sides x 18 rings), stronger noise, larger rock
## texture scale so strata/rock grain read at 100-200 m, more vegetation hints, and a
## talus/skirt flaring out at the base. Peaks stay outside 90 m from spawn.
const KARST_SIDES := 32
const KARST_SEGMENTS := 18
const KARST_NOISE_FREQUENCY := 1.35
const KARST_NOISE_OCTAVES := 4
const KARST_STONE_SCALE := 0.11
const KARST_MOSS_SCALE := 0.24
const KARST_VEG_COVERAGE := 0.38
const KARST_HAZE := 0.05
const KARST_STONE_TINT := Color(0.64, 0.56, 0.43)
const KARST_GREY_TINT := Color(0.45, 0.44, 0.41)
const KARST_DARK_TINT := Color(0.20, 0.185, 0.16)
const KARST_MOSS_TINT := Color(0.09, 0.23, 0.065)
const KARST_GRASS_TINT := Color(0.15, 0.33, 0.08)
const KARST_MIN_RADIUS := 96.0
const KARST_BASE_CLEARANCE := 100.0
const KARST_SKIRT_MIN_FACTOR := 1.25
const KARST_SKIRT_MAX_FACTOR := 1.55
const KARST_SKIRT_HEIGHT_FRAC := 0.16
const KARST_CROWN_PINES_PER_TOWER := 5
const KARST_PINE_SCALE_MIN := 2.0
const KARST_PINE_SCALE_MAX := 2.8
## Wide coordinates (INT64 X19_Y19_Z19_L7): 19 signed bits per axis -> about ±262144
## logical voxels/block cells, LOD index 7 bits. Deliberately not the X16/L16 format.
const COORD_FORMAT := VoxelStreamSQLite.COORDINATE_FORMAT_INT64_X19_Y19_Z19_L7
const SMOOTH_VIEW_DISTANCE := 6
const SMOOTH_LOD_COUNT := 4
const BLOCKS_MAX_VIEW_DISTANCE := 96
const SMOOTH_VIEWER_DISTANCE := 320
const BLOCKS_VIEWER_DISTANCE := 40
const TERRAIN_LAYER_MASK := 1
## Base height terms (metres); the generator graph uses identical constants/noises.
## Rolling walkable valley: low-amplitude broad slopes around the spawn.
const MACRO_FREQ := 0.0018
const MACRO_AMP := 10.0
const BIG_FREQ := 0.006
const BIG_AMP := 5.0
const FINE_FREQ := 0.035
const FINE_AMP := 1.0
const HEIGHT_OFFSET := 14.0
## Misty peaks: ridged noise crests gated by a low-frequency range mask and held
## away from the spawn basin so the start area stays gentle and walkable.
const RIDGE_FREQ := 0.0065
const RIDGE_AMP := 75.0
const CRAG_FREQ := 0.022
const CRAG_AMP := 19.0
const RANGE_FREQ := 0.0014
const RANGE_LO := -0.05
const RANGE_HI := 0.40
const SPAWN_FLAT_INNER := 40.0
const SPAWN_FLAT_OUTER := 95.0
## Stepped rock cliffs: terrace band height and blend weight in the mountains.
const CLIFF_STEP := 5.0
const CLIFF_BLEND := 0.45
## Snow cover band on the smooth terrain (metres): none below LOW, full above HIGH.
## Steep cliff faces stay rock; gentle high ground turns to snow.
const SNOW_HEIGHT_LOW := 78.0
const SNOW_HEIGHT_HIGH := 98.0
## query_surface scans the loaded block column up to this many metres above the smooth
## surface for build roofs; limited=true when that range is incomplete or hit its cap.
const ROOF_SCAN_ABOVE := 96
## Smooth-edit replay fence: an edit issued while the LOD block's mesh update task is
## in flight can update voxel data but leave the visual/collision mesh stale. The same
## SDF sphere union/subtract is idempotent, so ground replays a recent edit (once
## unconditionally, then only while collision evidence disagrees) on a bounded schedule.
const SMOOTH_REPLAY_DELAY_MS := 350
const SMOOTH_REPLAY_RETRY_MS := 500
const SMOOTH_REPLAY_MAX_ATTEMPTS := 8

var world_seed: int = 1337
var slot: String = "default"
var initial_origin: Vector3i = Vector3i.ZERO
var origin_shift: Vector3i = Vector3i.ZERO
## Test hook: set before add_child to a Callable returning a VoxelGraphFunction (or
## graph_data Dictionary) to stand in for the built-in generator graph. Used to verify
## that a failed VoxelGeneratorGraph.compile() refuses the world with no terrain built.
var graph_builder: Callable = Callable()

var smooth_terrain: VoxelLodTerrain
var block_terrain: VoxelTerrain
var instancer: VoxelInstancer
var blocks: Array = []

var _smooth_viewer: VoxelViewer
var _blocks_viewer: VoxelViewer
var _smooth_tool_ref: VoxelTool
var _block_tool_ref: VoxelTool
var _follow: Node3D
var _follow_offset := Vector3(0, 1.5, 0)
var _manual_logical := Vector3(0, 0, 0)
var _macro_noise := FastNoiseLite.new()
var _big_noise := FastNoiseLite.new()
var _fine_noise := FastNoiseLite.new()
var _ridge_noise := FastNoiseLite.new()
var _crag_noise := FastNoiseLite.new()
var _range_noise := FastNoiseLite.new()
var _block_materials: Array[Material] = []
var _edit_serial := 0
var _last_saved_serial := 0
var _saving := false
var _pending_smooth: Array = []
var _usable := true
var _data_error := ""
var _last_save_error := ""
var _foliage_assets := {}
var _near_positions := {}
var _near_meta := {}
var _near_root: Node3D
var _features_root: Node3D
var _fern_patch_noise := FastNoiseLite.new()
var _rock_clusters: Array = []
var _groves: Array = []
var _pines: Array = []
var _peak_pines := 0
var _peaks: Array = []
var _bamboo_effective_green := Color(1, 1, 1)
var _pine_effective_green := Color(1, 1, 1)
var _pine_xz_factor := 1.0

func configure(p_seed: int, p_slot: String = "default", p_origin: Vector3i = Vector3i.ZERO) -> void:
	world_seed = p_seed
	slot = p_slot
	initial_origin = p_origin

func is_usable() -> bool:
	return _usable

func error_text() -> String:
	return _data_error

func last_save_error() -> String:
	return _last_save_error

func _ready() -> void:
	origin_shift = initial_origin
	_build_noises()
	_ensure_stream_dir()
	_load_blocks()
	_load_or_create_metadata()
	if not _usable:
		return
	_manual_logical = Vector3(0, base_height_at(0, 0), 0)
	_build_smooth_terrain()
	if not _usable:
		return
	add_to_group("ground_provider")
	_build_block_terrain()
	_build_instancer()
	_build_near_foliage()
	_build_features()

func _build_noises() -> void:
	_macro_noise.seed = world_seed + 7
	_macro_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_macro_noise.frequency = MACRO_FREQ
	_macro_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_macro_noise.fractal_octaves = 3
	_macro_noise.fractal_gain = 0.5
	_macro_noise.fractal_lacunarity = 2.0
	_big_noise.seed = world_seed
	_big_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_big_noise.frequency = BIG_FREQ
	_big_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_big_noise.fractal_octaves = 4
	_big_noise.fractal_gain = 0.5
	_big_noise.fractal_lacunarity = 2.0
	_fine_noise.seed = world_seed + 101
	_fine_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_fine_noise.frequency = FINE_FREQ
	_fine_noise.fractal_octaves = 2
	_ridge_noise.seed = world_seed + 31
	_ridge_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_ridge_noise.frequency = RIDGE_FREQ
	_ridge_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_ridge_noise.fractal_octaves = 3
	_ridge_noise.fractal_gain = 0.5
	_ridge_noise.fractal_lacunarity = 2.0
	_crag_noise.seed = world_seed + 53
	_crag_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_crag_noise.frequency = CRAG_FREQ
	_crag_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_crag_noise.fractal_octaves = 3
	_crag_noise.fractal_gain = 0.5
	_crag_noise.fractal_lacunarity = 2.0
	_range_noise.seed = world_seed + 77
	_range_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_range_noise.frequency = RANGE_FREQ
	_range_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_range_noise.fractal_octaves = 2
	_range_noise.fractal_gain = 0.5
	_range_noise.fractal_lacunarity = 2.0
	_fern_patch_noise.seed = world_seed + 211
	_fern_patch_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_fern_patch_noise.frequency = 0.045
	_fern_patch_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_fern_patch_noise.fractal_octaves = 2
	_fern_patch_noise.fractal_gain = 0.5
	_fern_patch_noise.fractal_lacunarity = 2.0

## Analytic base surface height (metres) at logical x, z. Same formula as the generator
## graph. Ignores edits, caves and blocks (migration reference only).
func base_height_at(x: float, z: float) -> float:
	var valley := HEIGHT_OFFSET + _macro_noise.get_noise_2d(x, z) * MACRO_AMP \
		+ _big_noise.get_noise_2d(x, z) * BIG_AMP + _fine_noise.get_noise_2d(x, z) * FINE_AMP
	var range_mask := smoothstep(RANGE_LO, RANGE_HI, _range_noise.get_noise_2d(x, z))
	var dist := sqrt(x * x + z * z)
	var gentle := smoothstep(SPAWN_FLAT_INNER, SPAWN_FLAT_OUTER, dist)
	var r1 := pow(maxf(1.0 - absf(_ridge_noise.get_noise_2d(x, z)), 0.0), 2.0)
	var r2 := pow(maxf(1.0 - absf(_crag_noise.get_noise_2d(x, z)), 0.0), 2.5)
	var raw := valley + (r1 * RIDGE_AMP + r2 * CRAG_AMP) * range_mask * gentle
	var t := raw / CLIFF_STEP
	var fl: float = floorf(t)
	var terr: float = (fl + smoothstep(0.25, 0.75, t - fl)) * CLIFF_STEP
	raw = lerpf(raw, terr, CLIFF_BLEND * range_mask * gentle)
	return raw * gentle + HEIGHT_OFFSET * (1.0 - gentle)

## Analytic up-facing normal of the base surface at logical x, z.
func base_normal_at(x: float, z: float) -> Vector3:
	const E := 0.5
	var dx := (base_height_at(x + E, z) - base_height_at(x - E, z)) / (2.0 * E)
	var dz := (base_height_at(x, z + E) - base_height_at(x, z - E)) / (2.0 * E)
	return Vector3(-dx, 1.0, -dz).normalized()

## Actual top surface height at logical x, z (edits and build roofs included) when the
## column is loaded; falls back to base_height_at when it is not loaded. Tunnels and
## overhangs are not representable by a height: use raycast() in 3D for caves.
func height_at(x: float, z: float) -> float:
	return query_surface(x, z).position.y

## Actual surface normal at logical x, z when loaded, else the analytic base normal.
func normal_at(x: float, z: float) -> Vector3:
	var q := query_surface(x, z)
	if q.get("valid", false):
		return q.normal
	return base_normal_at(x, z)

func _g_mul(gf: VoxelGraphFunction, a: int, b: int, pos: Vector2) -> int:
	var id := gf.create_node(VoxelGraphFunction.NODE_MULTIPLY, pos)
	gf.add_connection(a, 0, id, 0)
	gf.add_connection(b, 0, id, 1)
	return id

func _g_add(gf: VoxelGraphFunction, a: int, b: int, pos: Vector2) -> int:
	var id := gf.create_node(VoxelGraphFunction.NODE_ADD, pos)
	gf.add_connection(a, 0, id, 0)
	gf.add_connection(b, 0, id, 1)
	return id

func _g_mul_const(gf: VoxelGraphFunction, a: int, v: float, pos: Vector2) -> int:
	var id := gf.create_node(VoxelGraphFunction.NODE_MULTIPLY, pos)
	gf.add_connection(a, 0, id, 0)
	gf.set_node_default_input(id, 1, v)
	return id

func _g_add_const(gf: VoxelGraphFunction, a: int, v: float, pos: Vector2) -> int:
	var id := gf.create_node(VoxelGraphFunction.NODE_ADD, pos)
	gf.add_connection(a, 0, id, 0)
	gf.set_node_default_input(id, 1, v)
	return id

func _g_const_minus(gf: VoxelGraphFunction, a: int, v: float, pos: Vector2) -> int:
	var id := gf.create_node(VoxelGraphFunction.NODE_SUBTRACT, pos)
	gf.set_node_default_input(id, 0, v)
	gf.add_connection(a, 0, id, 1)
	return id

func _g_pow(gf: VoxelGraphFunction, a: int, p: float, pos: Vector2) -> int:
	var id := gf.create_node(VoxelGraphFunction.NODE_POW, pos)
	gf.add_connection(a, 0, id, 0)
	gf.set_node_default_input(id, 1, p)
	return id

func _g_smoothstep(gf: VoxelGraphFunction, a: int, e0: float, e1: float, pos: Vector2) -> int:
	var id := gf.create_node(VoxelGraphFunction.NODE_SMOOTHSTEP, pos)
	gf.add_connection(a, 0, id, 0)
	gf.set_node_param(id, 0, e0)
	gf.set_node_param(id, 1, e1)
	return id

func _g_noise2d(gf: VoxelGraphFunction, x: int, z: int, noise: FastNoiseLite, pos: Vector2) -> int:
	var id := gf.create_node(VoxelGraphFunction.NODE_NOISE_2D, pos)
	gf.set_node_param(id, 0, noise)
	gf.add_connection(x, 0, id, 0)
	gf.add_connection(z, 0, id, 1)
	return id

func _make_generator() -> VoxelGeneratorGraph:
	var g := VoxelGeneratorGraph.new()
	if graph_builder.is_valid():
		var built: Variant = graph_builder.call()
		if built is VoxelGraphFunction:
			g.graph_data = (built as VoxelGraphFunction).graph_data
		elif built is Dictionary:
			g.graph_data = built
	else:
		var gf := _build_graph_function()
		g.graph_data = gf.graph_data
	var result: Dictionary = g.compile()
	if not result.get("success", false):
		_refuse("generator graph compile failed: %s" % str(result))
		return null
	return g

func _build_graph_function() -> VoxelGraphFunction:
	var gf := VoxelGraphFunction.new()
	var x := gf.create_node(VoxelGraphFunction.NODE_INPUT_X, Vector2(0, 0))
	var z := gf.create_node(VoxelGraphFunction.NODE_INPUT_Z, Vector2(0, 80))
	# rolling valley floor
	var macro := _g_noise2d(gf, x, z, _macro_noise, Vector2(180, -80))
	var macro_mul := _g_mul_const(gf, macro, MACRO_AMP, Vector2(340, -80))
	var big := _g_noise2d(gf, x, z, _big_noise, Vector2(180, 0))
	var big_mul := _g_mul_const(gf, big, BIG_AMP, Vector2(340, 0))
	var fine := _g_noise2d(gf, x, z, _fine_noise, Vector2(180, 80))
	var fine_mul := _g_mul_const(gf, fine, FINE_AMP, Vector2(340, 80))
	var valley := _g_add(gf, macro_mul, big_mul, Vector2(500, -40))
	valley = _g_add(gf, valley, fine_mul, Vector2(640, 0))
	valley = _g_add_const(gf, valley, HEIGHT_OFFSET, Vector2(780, 0))
	# mountain range mask
	var rng := _g_noise2d(gf, x, z, _range_noise, Vector2(180, 200))
	var range_mask := _g_smoothstep(gf, rng, RANGE_LO, RANGE_HI, Vector2(360, 200))
	# spawn basin: distance from origin, kept flat inside SPAWN_FLAT_INNER
	var xx := _g_mul(gf, x, x, Vector2(180, 320))
	var zz := _g_mul(gf, z, z, Vector2(180, 400))
	var d2 := _g_add(gf, xx, zz, Vector2(340, 360))
	var dist := gf.create_node(VoxelGraphFunction.NODE_SQRT, Vector2(500, 360))
	gf.add_connection(d2, 0, dist, 0)
	var gentle := _g_smoothstep(gf, dist, SPAWN_FLAT_INNER, SPAWN_FLAT_OUTER, Vector2(660, 320))
	var mask := _g_mul(gf, range_mask, gentle, Vector2(840, 240))
	# ridged crests (1 - |noise|)^p gives sharp crest lines and steep flanks
	var ridge_n := _g_noise2d(gf, x, z, _ridge_noise, Vector2(180, 520))
	var ridge_abs := gf.create_node(VoxelGraphFunction.NODE_ABS, Vector2(360, 520))
	gf.add_connection(ridge_n, 0, ridge_abs, 0)
	var ridge_inv := _g_const_minus(gf, ridge_abs, 1.0, Vector2(500, 520))
	var ridge_shape := _g_pow(gf, ridge_inv, 2.0, Vector2(640, 520))
	var ridge := _g_mul_const(gf, ridge_shape, RIDGE_AMP, Vector2(800, 520))
	var crag_n := _g_noise2d(gf, x, z, _crag_noise, Vector2(180, 680))
	var crag_abs := gf.create_node(VoxelGraphFunction.NODE_ABS, Vector2(360, 680))
	gf.add_connection(crag_n, 0, crag_abs, 0)
	var crag_inv := _g_const_minus(gf, crag_abs, 1.0, Vector2(500, 680))
	var crag_shape := _g_pow(gf, crag_inv, 2.5, Vector2(640, 680))
	var crag := _g_mul_const(gf, crag_shape, CRAG_AMP, Vector2(800, 680))
	var peaks := _g_add(gf, ridge, crag, Vector2(980, 600))
	var mountains := _g_mul(gf, peaks, mask, Vector2(1140, 520))
	var raw := _g_add(gf, valley, mountains, Vector2(1300, 300))
	# stepped rock cliffs: floors/risers of CLIFF_STEP blended into the mountains
	var td := gf.create_node(VoxelGraphFunction.NODE_DIVIDE, Vector2(1300, 760))
	gf.add_connection(raw, 0, td, 0)
	gf.set_node_default_input(td, 1, CLIFF_STEP)
	var fl := gf.create_node(VoxelGraphFunction.NODE_FLOOR, Vector2(1440, 760))
	gf.add_connection(td, 0, fl, 0)
	var fr := gf.create_node(VoxelGraphFunction.NODE_FRACT, Vector2(1440, 840))
	gf.add_connection(td, 0, fr, 0)
	var riser := _g_smoothstep(gf, fr, 0.25, 0.75, Vector2(1580, 840))
	var steps := _g_add(gf, fl, riser, Vector2(1720, 780))
	var terr := _g_mul_const(gf, steps, CLIFF_STEP, Vector2(1860, 780))
	var mixw := _g_mul_const(gf, mask, CLIFF_BLEND, Vector2(1580, 620))
	var mixed := gf.create_node(VoxelGraphFunction.NODE_MIX, Vector2(1740, 420))
	gf.add_connection(raw, 0, mixed, 0)
	gf.add_connection(terr, 0, mixed, 1)
	gf.add_connection(mixw, 0, mixed, 2)
	# flat spawn meadow: blend to HEIGHT_OFFSET inside SPAWN_FLAT_INNER
	var inv_gentle := _g_const_minus(gf, gentle, 1.0, Vector2(1580, 300))
	var raw_scaled := _g_mul(gf, mixed, gentle, Vector2(1880, 360))
	var flat_term := _g_mul_const(gf, inv_gentle, HEIGHT_OFFSET, Vector2(1740, 260))
	var height := _g_add(gf, raw_scaled, flat_term, Vector2(2040, 360))
	var y := gf.create_node(VoxelGraphFunction.NODE_INPUT_Y, Vector2(2040, 500))
	var plane := gf.create_node(VoxelGraphFunction.NODE_SDF_PLANE, Vector2(1460, 340))
	gf.add_connection(y, 0, plane, 0)
	gf.add_connection(height, 0, plane, 1)
	var out := gf.create_node(VoxelGraphFunction.NODE_OUTPUT_SDF, Vector2(1640, 340))
	gf.add_connection(plane, 0, out, 0)
	return gf

func _ensure_stream_dir() -> void:
	var abs_dir := ProjectSettings.globalize_path(STREAM_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)

## Injective slot -> safe file stem. Valid identifier-like slot names map to themselves
## (existing saves stay reachable); names that need sanitising (or an empty name) get a
## SHA-256 suffix of the ORIGINAL slot, so two different slot names never share one file.
func _safe_slot() -> String:
	var out := ""
	for ch in slot:
		if ch.is_valid_identifier() or ch.is_valid_int() or ch == "_" or ch == "-":
			out += ch
		else:
			out += "_"
	if out == "":
		out = "default"
	if out != slot:
		out += "_" + slot.sha256_text().substr(0, 12)
	return out

func smooth_db_path() -> String:
	return "%s/%s_smooth.sqlite" % [STREAM_DIR, _safe_slot()]

func blocks_db_path() -> String:
	return "%s/%s_blocks.sqlite" % [STREAM_DIR, _safe_slot()]

func meta_path() -> String:
	return "%s/%s_meta.json" % [STREAM_DIR, _safe_slot()]

func _refuse(reason: String) -> void:
	_usable = false
	_data_error = reason
	push_error("world_gen: " + reason)
	load_refused.emit(reason)

func _load_or_create_metadata() -> void:
	var path := meta_path()
	var abs_path := ProjectSettings.globalize_path(path)
	var smooth_exists := FileAccess.file_exists(smooth_db_path())
	var blocks_exists := FileAccess.file_exists(blocks_db_path())
	if FileAccess.file_exists(path):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not (parsed is Dictionary):
			_refuse("slot '%s' metadata is corrupt; refusing to load" % _safe_slot())
			return
		var schema := int(parsed.get("schema", -1))
		var generator := String(parsed.get("generator", ""))
		var saved_seed := int(parsed.get("world_seed", 0))
		if schema != SCHEMA_VERSION:
			_refuse("slot '%s' schema %d is incompatible with %d" % [_safe_slot(), schema, SCHEMA_VERSION])
			return
		if generator != GENERATOR_ID:
			_refuse("slot '%s' generator '%s' is incompatible with '%s'" % [_safe_slot(), generator, GENERATOR_ID])
			return
		if saved_seed != world_seed:
			_refuse("slot '%s' was created with seed %d, current seed is %d; use a matching seed or another slot" % [_safe_slot(), saved_seed, world_seed])
			return
		# Metadata promises a saved world; silently regenerating would lose edits, and
		# mixing a fresh layer with the other layer's database would corrupt the save.
		if not smooth_exists or not blocks_exists:
			var missing := "smooth and block"
			if smooth_exists:
				missing = "block"
			elif blocks_exists:
				missing = "smooth"
			_refuse("slot '%s' has metadata but its %s database is missing; refusing to load (nothing is regenerated or mixed)" % [_safe_slot(), missing])
			return
		return
	# No metadata: database files without metadata are an orphaned/partial save. Adopting
	# them would load old edits into this seed's world; refuse instead of regenerating.
	if smooth_exists or blocks_exists:
		_refuse("slot '%s' has database files but no metadata; refusing to load or regenerate (delete the databases to start a fresh save)" % _safe_slot())
		return
	var meta := {
		"schema": SCHEMA_VERSION,
		"generator": GENERATOR_ID,
		"world_seed": world_seed,
		"slot": _safe_slot(),
		"created_unix": int(Time.get_unix_time_from_system()),
	}
	var tmp := abs_path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		_refuse("cannot write metadata for slot '%s'" % _safe_slot())
		return
	f.store_string(JSON.stringify(meta, "  "))
	f.close()
	if FileAccess.file_exists(abs_path):
		DirAccess.remove_absolute(abs_path)
	var err := DirAccess.rename_absolute(tmp, abs_path)
	if err != OK:
		_refuse("cannot store metadata for slot '%s' (error %d)" % [_safe_slot(), err])

func _load_blocks() -> void:
	blocks = []
	if FileAccess.file_exists(BLOCKS_PATH):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(BLOCKS_PATH))
		if parsed is Dictionary and parsed.get("ids") is Array:
			blocks = parsed["ids"]
	if blocks.is_empty():
		blocks = [
			{"id": 0, "key": "air", "name": "Air", "color": [0.0, 0.0, 0.0, 0.0]},
			{"id": 1, "key": "pale_timber", "name": "Pale Timber", "color": [0.62, 0.48, 0.31, 1.0], "roughness": 0.85},
			{"id": 2, "key": "mist_stone", "name": "Mist Stone", "color": [0.55, 0.56, 0.54, 1.0], "roughness": 0.95},
		]

func block_ids() -> Array:
	var out := []
	for b in blocks:
		var id := int(b.get("id", 0))
		if id > 0:
			out.append(id)
	return out

func block_name(id: int) -> String:
	for b in blocks:
		if int(b.get("id", 0)) == id:
			return String(b.get("name", str(id)))
	return ""

func _smooth_material() -> Material:
	if not ResourceLoader.exists(TERRAIN_SHADER):
		var fallback := StandardMaterial3D.new()
		fallback.roughness = 0.95
		fallback.albedo_color = Color(0.42, 0.44, 0.34)
		return fallback
	var mat := ShaderMaterial.new()
	mat.shader = load(TERRAIN_SHADER)
	# [ScanLibrary need id, current Poly Haven slug (fallback), tint]. Scans win when
	# downloaded/listed (docs/megascans/INTERFACE.md); otherwise the current Poly Haven
	# paths (or procedural colour textures) are used unchanged.
	# Ground and grass keep the Poly Haven files: the ground_forest scan (brown leaf
	# litter) and ground_grass need (sand/leafy_grass) turned the spawn meadow brown,
	# so only rock_surface, ground_mud and snow come from ScanLibrary.
	var layers := {
		"ground": ["", "forrest_ground_01", Color(0.82, 0.92, 0.80)],
		"grass": ["", "leafy_grass", Color(0.74, 0.92, 0.68)],
		"rock": ["rock_surface", "rock_face_03", Color(0.82, 0.84, 0.90)],
		"mud": ["ground_mud", "brown_mud_leaves_01", Color(0.95, 0.92, 0.84)],
		"snow": ["snow", "", Color(0.92, 0.95, 1.0)],
	}
	for key in layers:
		var need: String = layers[key][0]
		var slug: String = layers[key][1]
		var tint: Color = layers[key][2]
		mat.set_shader_parameter("%s_albedo" % key, _layer_tex(need, slug, "albedo", "_diff_1k.jpg", tint))
		mat.set_shader_parameter("%s_normal" % key, _layer_tex(need, slug, "normal", "_nor_gl_1k.jpg", Color(0.5, 0.5, 1.0)))
		mat.set_shader_parameter("%s_tint" % key, tint)
	mat.set_shader_parameter("snow_height_low", SNOW_HEIGHT_LOW)
	mat.set_shader_parameter("snow_height_high", SNOW_HEIGHT_HIGH)
	return mat

## ScanLibrary texture first (need id, kind "albedo"|"normal"), else the current Poly Haven
## file path for the slug, else a procedural fallback texture.
func _layer_tex(need: String, slug: String, kind: String, suffix: String, fallback: Color) -> Texture2D:
	var scan: Texture2D = null
	if need != "":
		scan = ScanLibrary.texture(need, kind)
	if scan != null:
		return scan
	if slug == "":
		return _tex_or("", fallback)
	return _tex_or("%s/%s/%s%s" % [TEX_DIR, slug, slug, suffix], fallback)

func _tex_or(path: String, fallback: Color) -> Texture2D:
	if path != "" and ResourceLoader.exists(path):
		return load(path) as Texture2D
	var img := Image.create(4, 4, false, Image.FORMAT_RGB8)
	img.fill(fallback)
	return ImageTexture.create_from_image(img)

func _terrain_pos() -> Vector3:
	return -Vector3(origin_shift)

func _build_smooth_terrain() -> void:
	var generator := _make_generator()
	if generator == null:
		return
	var lod := VoxelLodTerrain.new()
	lod.name = "SmoothTerrain"
	lod.generator = generator
	lod.mesher = VoxelMesherTransvoxel.new()
	var stream := VoxelStreamSQLite.new()
	stream.database_path = smooth_db_path()
	stream.preferred_coordinate_format = COORD_FORMAT
	stream.save_generator_output = false
	lod.stream = stream
	lod.view_distance = SMOOTH_VIEW_DISTANCE
	lod.lod_count = SMOOTH_LOD_COUNT
	lod.lod_distance = 1.0
	lod.mesh_block_size = 16
	lod.generate_collisions = true
	lod.collision_lod_count = 0
	lod.collision_update_delay = 0
	lod.collision_layer = TERRAIN_LAYER_MASK
	lod.collision_mask = 0
	lod.collision_margin = 0.0
	lod.streaming_system = VoxelLodTerrain.STREAMING_SYSTEM_CLIPBOX
	lod.set_process_callback(VoxelLodTerrain.PROCESS_CALLBACK_PHYSICS)
	lod.material = _smooth_material()
	lod.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	lod.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	lod.position = _terrain_pos()
	add_child(lod)
	smooth_terrain = lod
	_smooth_viewer = VoxelViewer.new()
	_smooth_viewer.name = "SmoothViewer"
	_smooth_viewer.view_distance = SMOOTH_VIEWER_DISTANCE
	_smooth_viewer.requires_visuals = true
	_smooth_viewer.requires_collisions = true
	lod.add_child(_smooth_viewer)
	_smooth_viewer.global_position = logical_to_world(_manual_logical) + Vector3(0, 2, 0)
	# One persistent tool per layer: recreating/freeing a VoxelToolLodTerrain around an
	# edit can stall the post-edit mesh/collision update (measured in tests).
	_smooth_tool_ref = lod.get_voxel_tool()

func _build_block_terrain() -> void:
	var terrain := VoxelTerrain.new()
	terrain.name = "BlockTerrain"
	terrain.max_view_distance = BLOCKS_MAX_VIEW_DISTANCE
	terrain.mesh_block_size = 16
	terrain.generate_collisions = true
	terrain.collision_layer = TERRAIN_LAYER_MASK
	terrain.collision_mask = 0
	terrain.collision_margin = 0.0
	var lib := VoxelBlockyLibrary.new()
	var empty := VoxelBlockyModelEmpty.new()
	empty.resource_name = "air"
	lib.add_model(empty)
	_block_materials.clear()
	var max_id := 0
	for b in blocks:
		max_id = maxi(max_id, int(b.get("id", 0)))
	for id in range(1, max_id + 1):
		var def := _block_def(id)
		if def.is_empty():
			var pad := VoxelBlockyModelEmpty.new()
			pad.resource_name = "air_%d" % id
			lib.add_model(pad)
			_block_materials.append(null)
			continue
		var model := VoxelBlockyModelCube.new()
		model.resource_name = String(def.get("key", "block_%d" % id))
		var col: Array = def.get("color", [0.6, 0.6, 0.6, 1.0])
		var color := Color(float(col[0]), float(col[1]), float(col[2]), float(col[3]) if col.size() > 3 else 1.0)
		model.color = color
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		mat.roughness = float(def.get("roughness", 0.85))
		mat.metallic = 0.0
		model.set_material_override(0, mat)
		_block_materials.append(mat)
		lib.add_model(model)
	lib.bake()
	var mesher := VoxelMesherBlocky.new()
	mesher.library = lib
	mesher.occlusion_enabled = true
	terrain.mesher = mesher
	var stream := VoxelStreamSQLite.new()
	stream.database_path = blocks_db_path()
	stream.preferred_coordinate_format = COORD_FORMAT
	stream.save_generator_output = false
	terrain.stream = stream
	terrain.position = _terrain_pos()
	add_child(terrain)
	block_terrain = terrain
	_blocks_viewer = VoxelViewer.new()
	_blocks_viewer.name = "BlocksViewer"
	_blocks_viewer.view_distance = BLOCKS_VIEWER_DISTANCE
	_blocks_viewer.requires_visuals = true
	_blocks_viewer.requires_collisions = true
	terrain.add_child(_blocks_viewer)
	_blocks_viewer.global_position = logical_to_world(_manual_logical) + Vector3(0, 2, 0)
	_block_tool_ref = terrain.get_voxel_tool()

func _block_def(id: int) -> Dictionary:
	for b in blocks:
		if int(b.get("id", 0)) == id:
			return b
	return {}

func _build_instancer() -> void:
	var inst := VoxelInstancer.new()
	inst.name = "Instancer"
	inst.up_mode = VoxelInstancer.UP_MODE_POSITIVE_Y
	inst.fading_enabled = true
	inst.mesh_lod_update_budget_microseconds = 2000
	inst.collision_update_budget_microseconds = 1000
	var lib := VoxelInstanceLibrary.new()
	var id := 1
	for key in FOLIAGE:
		var spec: Array = FOLIAGE[key]
		var asset := _foliage_asset(spec[0])
		if asset.is_empty():
			continue
		var mat: Material = _solid_material(asset, false) if _is_solid(key) else _voxel_plant_material(asset, key)
		var mesh := _mesh_with_material(asset, mat)
		var item := VoxelInstanceLibraryMultiMeshItem.new()
		item.resource_name = key
		item.set_item_name(key)
		item.mesh = mesh
		item.collision_distance = 0.0
		var shadows: bool = spec[9]
		item.set_cast_shadows_setting(RenderingServer.SHADOW_CASTING_SETTING_ON if shadows else RenderingServer.SHADOW_CASTING_SETTING_OFF)
		var gen := VoxelInstanceGenerator.new()
		gen.emit_mode = VoxelInstanceGenerator.EMIT_FROM_FACES
		gen.density = float(spec[1])
		gen.min_scale = float(spec[2])
		gen.max_scale = float(spec[3])
		gen.min_slope_degrees = float(spec[4])
		gen.max_slope_degrees = float(spec[5])
		gen.min_slope_falloff_degrees = 0.0
		gen.max_slope_falloff_degrees = 4.0
		gen.min_height = float(spec[6])
		gen.max_height = float(spec[7])
		gen.max_height_falloff = float(spec[8])
		gen.random_rotation = true
		gen.random_vertical_flip = false
		gen.noise_on_scale = true
		gen.noise_dimension = VoxelInstanceGenerator.DIMENSION_2D
		# Slope/height rules shape every layer; no noise cutoff so all seeds stay lush.
		item.generator = gen
		lib.add_item(id, item)
		id += 1
	inst.library = lib
	smooth_terrain.add_child(inst)
	instancer = inst

func _is_solid(key: String) -> bool:
	return key == "rock_07" or key == "rock_moss" or key == "boulder" or key == "dead_tree"

func _plant_tint(key: String) -> Color:
	match key:
		"grass": return Color(0.76, 0.93, 0.62)
		"fern": return Color(0.72, 0.90, 0.60)
		"weed": return Color(0.88, 0.86, 0.60)
		"shrub_02": return Color(0.78, 0.90, 0.64)
		"shrub_04": return Color(0.78, 0.90, 0.64)
	return Color(0.8, 0.9, 0.7)

func _plant_sway(key: String) -> float:
	match key:
		"grass": return 0.020
		"fern": return 0.045
		"weed": return 0.025
		"shrub_02": return 0.06
		"shrub_04": return 0.035
	return 0.03

## Loads the first mesh of a Poly Haven glTF, bakes its node transform and centres the
## base at y=0 (same idea as Scenery._centred / Dressing._meshes) so it can be instanced.
func _foliage_asset(path: String) -> Dictionary:
	if path == "":
		return {}
	if _foliage_assets.has(path):
		return _foliage_assets[path]
	var out := {}
	if ResourceLoader.exists(path):
		var packed: PackedScene = load(path)
		if packed != null:
			var root := packed.instantiate() as Node3D
			if root != null:
				for c in root.find_children("*", "MeshInstance3D", true, false):
					var mi := c as MeshInstance3D
					if mi == null or mi.mesh == null or mi.mesh.get_surface_count() == 0:
						continue
					var x := Transform3D.IDENTITY
					var node: Node = mi
					while node != root:
						x = (node as Node3D).transform * x
						node = node.get_parent()
					var aabb: AABB = x * mi.mesh.get_aabb()
					if aabb.size.x < 0.001 and aabb.size.z < 0.001:
						continue
					var centre := aabb.get_center()
					var local_c := Transform3D(Basis(), Vector3(-centre.x, -aabb.position.y, -centre.z)) * x
					var baked := ArrayMesh.new()
					for s in mi.mesh.get_surface_count():
						var st := SurfaceTool.new()
						st.begin(Mesh.PRIMITIVE_TRIANGLES)
						st.append_from(mi.mesh, s, local_c)
						var arr: Array = mi.mesh.surface_get_arrays(s)
						if arr[Mesh.ARRAY_NORMAL] == null:
							st.generate_normals()
						if arr[Mesh.ARRAY_TANGENT] == null:
							st.generate_tangents()
						st.commit(baked)
					var lods := _mesh_with_lods(baked)
					var source: Material = mi.mesh.surface_get_material(0)
					out = {
						"mesh": lods,
						"source": source,
						"height": maxf(aabb.size.y, 0.02),
						"width": maxf(aabb.size.x, aabb.size.z),
					}
					break
				root.free()
	_foliage_assets[path] = out
	return out

func _mesh_with_lods(baked: ArrayMesh) -> ArrayMesh:
	var im := ImporterMesh.new()
	for s in baked.get_surface_count():
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, baked.surface_get_arrays(s), [], {}, null)
	im.generate_lods(25.0, 60.0, [])
	var out := im.get_mesh() as ArrayMesh
	return out if out != null else baked

func _mesh_with_material(asset: Dictionary, mat: Material) -> Mesh:
	var src: ArrayMesh = asset.get("mesh")
	if src == null:
		return null
	var m := src.duplicate() as ArrayMesh
	for s in m.get_surface_count():
		m.surface_set_material(s, mat)
	return m

func _voxel_plant_material(asset: Dictionary, key: String) -> Material:
	var source := asset.get("source") as StandardMaterial3D
	if ResourceLoader.exists(VOXEL_FOLIAGE_SHADER):
		var m := ShaderMaterial.new()
		m.shader = load(VOXEL_FOLIAGE_SHADER)
		if source != null:
			if source.albedo_texture != null:
				m.set_shader_parameter("albedo_tex", source.albedo_texture)
			if source.normal_texture != null:
				m.set_shader_parameter("normal_tex", source.normal_texture)
		m.set_shader_parameter("height_ref", float(asset.get("height", 0.5)))
		m.set_shader_parameter("sway", _plant_sway(key))
		m.set_shader_parameter("tint", _plant_tint(key))
		return m
	var fallback := StandardMaterial3D.new()
	if source != null:
		fallback = source.duplicate() as StandardMaterial3D
	fallback.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	fallback.alpha_scissor_threshold = 0.4
	fallback.cull_mode = BaseMaterial3D.CULL_DISABLED
	fallback.albedo_color = _plant_tint(key)
	return fallback

## Wind shader material for the near-field MultiMesh (foliage_wind expects
## INSTANCE_CUSTOM = base world xyz + height in metres; near foliage sets those).
func _wind_plant_material(asset: Dictionary, key: String) -> Material:
	if not ResourceLoader.exists(WIND_FOLIAGE_SHADER):
		return _voxel_plant_material(asset, key)
	var source := asset.get("source") as StandardMaterial3D
	var m := ShaderMaterial.new()
	m.shader = load(WIND_FOLIAGE_SHADER)
	m.set_shader_parameter("use_texture", 1.0)
	m.set_shader_parameter("alpha_cut", 0.42)
	m.set_shader_parameter("sway", 0.10)
	m.set_shader_parameter("flutter", 0.03)
	m.set_shader_parameter("backlight_tint", Color(0.42, 0.58, 0.24))
	m.set_shader_parameter("backlight_amount", 0.55)
	if source != null:
		if source.albedo_texture != null:
			m.set_shader_parameter("albedo_tex", source.albedo_texture)
		if source.normal_texture != null:
			m.set_shader_parameter("normal_tex", source.normal_texture)
	return m

func _solid_material(asset: Dictionary, use_instance_color: bool) -> Material:
	var source := asset.get("source") as StandardMaterial3D
	var m: StandardMaterial3D
	if source != null:
		m = source.duplicate() as StandardMaterial3D
	else:
		m = StandardMaterial3D.new()
		m.albedo_color = Color(0.45, 0.43, 0.38)
	m.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	m.vertex_color_use_as_albedo = use_instance_color
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.roughness = 0.93
	return m

func _build_near_foliage() -> void:
	_near_positions.clear()
	_near_meta.clear()
	if not _usable:
		return
	var root := Node3D.new()
	root.name = "NearFoliage"
	root.position = _terrain_pos()
	add_child(root)
	_near_root = root
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed + 900
	for key in NEAR_FOLIAGE:
		if not FOLIAGE.has(key):
			continue
		var spec: Array = NEAR_FOLIAGE[key]
		var asset := _foliage_asset(FOLIAGE[key][0])
		_near_positions[key] = []
		_near_meta[key] = []
		# Large boulders are placed in slope/ledge clusters by _build_rock_clusters().
		if key == "boulder":
			continue
		if asset.is_empty():
			continue
		var count := int(spec[0])
		var smin := float(spec[1])
		var smax := float(spec[2])
		# Near rock_07 entries are small pebbles (large rock_07 clusters live outside 60 m).
		if key == "rock_07":
			count = PEBBLE_COUNT
			smin = PEBBLE_SCALE_MIN
			smax = PEBBLE_SCALE_MAX
		if count <= 0:
			continue
		var shadows := bool(spec[3])
		var solid := _is_solid(key)
		var mat: Material = _solid_material(asset, true) if solid else _wind_plant_material(asset, key)
		var mesh := _mesh_with_material(asset, mat)
		if mesh == null:
			continue
		var buckets := {}
		var positions: Array = []
		var meta: Array = []
		var placed := 0
		var attempts := 0
		while placed < count and attempts < count * 10:
			attempts += 1
			var a := rng.randf() * TAU
			var r := sqrt(rng.randf()) * NEAR_FOLIAGE_RADIUS
			if r < 1.6:
				continue
			var px := cos(a) * r
			var pz := sin(a) * r
			var patch := _fern_patch_noise.get_noise_2d(px, pz)
			# Grass covers the meadow densely (only tiny bare late-summer patches);
			# ferns grow in noise patches, not an even grid.
			if key == "grass" and patch < -0.9:
				continue
			if key == "fern" and patch < 0.0:
				continue
			if key == "weed" and patch < 0.15:
				continue
			if (key == "shrub_02" or key == "shrub_04") and patch < 0.05:
				continue
			var n := base_normal_at(px, pz)
			if not solid and n.y < 0.88:
				continue
			if solid and n.y < 0.55:
				continue
			var py := base_height_at(px, pz) - 0.04
			var sc := rng.randf_range(smin, smax)
			var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc, sc))
			var xf := Transform3D(basis, Vector3(px, py, pz))
			var tint: Color
			if solid:
				tint = Color(rng.randf_range(0.82, 1.0), rng.randf_range(0.82, 1.0), rng.randf_range(0.82, 1.0))
			else:
				tint = _plant_tint(key) * Color(rng.randf_range(0.84, 1.04), rng.randf_range(0.9, 1.05), rng.randf_range(0.84, 1.02))
				tint.a = 1.0
			var custom := Color(px, py, pz, float(asset.get("height", 0.4)) * sc)
			var cell := Vector2i(floori(px / NEAR_FOLIAGE_CELL), floori(pz / NEAR_FOLIAGE_CELL))
			if not buckets.has(cell):
				buckets[cell] = []
			buckets[cell].append([xf, tint, custom])
			positions.append(Vector2(px, pz))
			meta.append({
				"pos": Vector2(px, pz), "scale": sc,
				"width_m": float(asset.get("width", 0.0)) * sc,
				"height_m": float(asset.get("height", 0.0)) * sc,
			})
			placed += 1
		_near_positions[key] = positions
		_near_meta[key] = meta
		for cell in buckets:
			var items: Array = buckets[cell]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.use_custom_data = true
			mm.mesh = mesh
			mm.instance_count = items.size()
			for k in items.size():
				mm.set_instance_transform(k, items[k][0])
				mm.set_instance_color(k, items[k][1])
				mm.set_instance_custom_data(k, items[k][2])
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "Near_%s_%d_%d" % [key, cell.x, cell.y]
			mmi.multimesh = mm
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.visibility_range_end = 120.0
			mmi.visibility_range_end_margin = 12.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			root.add_child(mmi)

func _build_features() -> void:
	if not _usable:
		return
	var root := Node3D.new()
	root.name = "TerrainFeatures"
	root.position = _terrain_pos()
	add_child(root)
	_features_root = root
	_build_rock_clusters()
	_build_groves()
	_build_pines()
	_build_karst()

## Large rocks clustered on slopes and ledges around the meadow (none on the flat spawn).
## Uses NEAR_FOLIAGE counts for totals; every cluster sits where base_normal slope is
## steepest in the ring, with 4-8 rocks gathered around the cluster centre.
func _build_rock_clusters() -> void:
	_rock_clusters.clear()
	if _features_root == null:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed + 950
	var candidates: Array = []
	for i in 3600:
		var a := rng.randf() * TAU
		var r := rng.randf_range(ROCK_CLUSTER_RING_MIN, ROCK_CLUSTER_RING_MAX)
		var px := cos(a) * r
		var pz := sin(a) * r
		var n := base_normal_at(px, pz)
		var slope_deg := rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))
		# Slopes and ledges, never vertical cliff faces or flat meadow.
		if slope_deg < 12.0 or slope_deg > 55.0:
			continue
		candidates.append({"pos": Vector2(px, pz), "slope": slope_deg, "normal_y": n.y})
	candidates.sort_custom(func(a, b): return float(a.slope) > float(b.slope))
	var centers: Array = []
	for c in candidates:
		if centers.size() >= ROCK_CLUSTER_COUNT:
			break
		var p: Vector2 = c.pos
		var crowded := false
		for other in centers:
			if p.distance_to(other.pos) < 15.0:
				crowded = true
				break
		if crowded:
			continue
		centers.append(c)
	var rock07_total := ROCK_CLUSTER_ROCK07_TOTAL
	var boulder_total := ROCK_CLUSTER_BOULDER_TOTAL
	var per_key_items := {"rock_07": [], "boulder": []}
	var rock07_left := rock07_total
	var boulder_left := boulder_total
	for ci in centers.size():
		var center: Vector2 = centers[ci].pos
		var slope_deg: float = centers[ci].slope
		var base_y: float = base_height_at(center.x, center.y)
		var remaining_clusters := centers.size() - ci
		var want_rock07 := int(ceil(float(rock07_left) / float(maxi(1, remaining_clusters))))
		want_rock07 = mini(want_rock07, rock07_left)
		rock07_left -= want_rock07
		var want_boulder := 0
		if ci < 4 and boulder_left > 0:
			var b_clusters_left := mini(4 - ci, remaining_clusters)
			want_boulder = int(ceil(float(boulder_left) / float(maxi(1, b_clusters_left))))
			want_boulder = mini(want_boulder, boulder_left)
			boulder_left -= want_boulder
		var placed_here := 0
		for key in ["rock_07", "boulder"]:
			var total_key := want_rock07 if key == "rock_07" else want_boulder
			var scale_spec: Array = ROCK_CLUSTER_SCALES[key]
			var asset := _foliage_asset(FOLIAGE[key][0])
			if asset.is_empty():
				continue
			for k in total_key:
				var ra := rng.randf() * TAU
				var rr := sqrt(rng.randf()) * 3.0
				var px := center.x + cos(ra) * rr
				var pz := center.y + sin(ra) * rr
				var sc := rng.randf_range(float(scale_spec[0]), float(scale_spec[1]))
				var py := base_height_at(px, pz) - 0.05 * sc
				var yaw := rng.randf() * TAU
				var tilt := Vector3(rng.randf_range(-0.12, 0.12), yaw, rng.randf_range(-0.12, 0.12))
				var basis := Basis.from_euler(tilt).scaled(Vector3(sc, sc, sc))
				var xf := Transform3D(basis, Vector3(px, py, pz))
				var tint := Color(rng.randf_range(0.82, 1.0), rng.randf_range(0.82, 1.0), rng.randf_range(0.82, 1.0))
				var custom := Color(px, py, pz, float(asset.get("height", 0.4)) * sc)
				per_key_items[key].append([xf, tint, custom])
				_near_positions[key].append(Vector2(px, pz))
				_near_meta[key].append({
					"pos": Vector2(px, pz), "scale": sc,
					"width_m": float(asset.get("width", 0.0)) * sc,
					"height_m": float(asset.get("height", 0.0)) * sc,
					"cluster": ci,
				})
				placed_here += 1
		_rock_clusters.append({
			"center": center, "radius_m": 3.0, "rocks": placed_here,
			"rock_07": want_rock07, "boulder": want_boulder,
			"slope_deg": slope_deg, "normal_y": float(centers[ci].normal_y),
			"base_height_m": base_y,
		})
	for key in ["rock_07", "boulder"]:
		var items: Array = per_key_items[key]
		if items.is_empty():
			continue
		var spec: Array = NEAR_FOLIAGE[key]
		var asset := _foliage_asset(FOLIAGE[key][0])
		if asset.is_empty():
			continue
		var mat := _solid_material(asset, true)
		var mesh := _mesh_with_material(asset, mat)
		if mesh == null:
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = mesh
		mm.instance_count = items.size()
		for k in items.size():
			mm.set_instance_transform(k, items[k][0])
			mm.set_instance_color(k, items[k][1])
			mm.set_instance_custom_data(k, items[k][2])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "RockClusters_%s" % key
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if bool(spec[3]) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_end = 160.0
		mmi.visibility_range_end_margin = 16.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		_features_root.add_child(mmi)

## Average vertex colour of the green parts of a mesh (G clearly dominant), used to
## audit foliage tint darkness/saturation without a rendering server.
func _mesh_green_average(mesh: Mesh) -> Color:
	if mesh == null or mesh.get_surface_count() == 0:
		return Color(1, 1, 1)
	var arr: Array = mesh.surface_get_arrays(0)
	if arr.size() <= Mesh.ARRAY_COLOR or arr[Mesh.ARRAY_COLOR] == null:
		return Color(1, 1, 1)
	var cols: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	var sum := Color(0, 0, 0)
	var n := 0
	for c in cols:
		if c.g > c.r * 1.15 and c.g > c.b * 1.15:
			sum.r += c.r
			sum.g += c.g
			sum.b += c.b
			n += 1
	if n == 0:
		for c in cols:
			sum.r += c.r
			sum.g += c.g
			sum.b += c.b
			n += 1
	if n == 0:
		return Color(1, 1, 1)
	return Color(sum.r / float(n), sum.g / float(n), sum.b / float(n))

## Bamboo groves visible from the meadow, built with Scenery._bamboo_mesh (existing project
## generator, never edited). Three or more groves sit within 150 m of the spawn. Each grove
## is a wide, dense clump (34-52 stalks on a 3.2 m disc) tinted darker and more saturated.
func _build_groves() -> void:
	_groves.clear()
	if _features_root == null:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed + 960
	var heights := [8.2, 10.0, 11.6]
	var leans := [Vector2(0.5, 0.2), Vector2(-0.4, 0.5), Vector2(0.7, -0.3)]
	var meshes: Array = []
	for v in 3:
		meshes.append(Scenery._bamboo_mesh(world_seed + 20 + v, float(heights[v]), leans[v]))
	var mat := Scenery._foliage_material(0.55, 0.035, Color(0.34, 0.52, 0.16), 0.60)
	var proc_tint := Color(0.78, 0.92, 0.62)
	mat.set_shader_parameter("proc_tint", proc_tint)
	var grove_radius := 3.2
	var per_variant: Array = [[], [], []]
	var tint_sum := Color(0, 0, 0)
	var tint_n := 0
	# Fixed sectors around the meadow (one straight ahead of the start view down -Z),
	# jittered by the world seed so each seed places its groves differently.
	var sectors := [-PI * 0.5, -PI * 0.5 + 0.86, PI * 0.5, -PI * 0.35, PI * 0.9]
	var radii := [48.0, 92.0, 63.0, 112.0, 128.0]
	for gi in sectors.size():
		var ang: float = float(sectors[gi]) + rng.randf_range(-0.18, 0.18)
		var rad: float = minf(GROVE_RING_MAX - 4.0, float(radii[gi]) + rng.randf_range(-5.0, 5.0))
		var cx := cos(ang) * rad
		var cz := sin(ang) * rad
		var count := rng.randi_range(34, 52)
		var min_top := INF
		var max_top := 0.0
		for k in count:
			var a := rng.randf() * TAU
			var rr := sqrt(rng.randf()) * grove_radius
			var sx := cx + cos(a) * rr
			var sz := cz + sin(a) * rr
			var sy := base_height_at(sx, sz) - 0.05
			var v := rng.randi() % 3
			var sc := rng.randf_range(0.82, 1.08)
			var yaw := rng.randf() * TAU
			var tilt_x := rng.randf_range(-0.055, 0.055)
			var tilt_z := rng.randf_range(-0.055, 0.055)
			var basis := Basis.from_euler(Vector3(tilt_x, yaw, tilt_z)).scaled(Vector3.ONE * sc)
			var xf := Transform3D(basis, Vector3(sx, sy, sz))
			var tint := Color(rng.randf_range(0.72, 0.93), rng.randf_range(0.88, 1.04), rng.randf_range(0.68, 0.90))
			tint_sum.r += tint.r
			tint_sum.g += tint.g
			tint_sum.b += tint.b
			tint_n += 1
			var hlen := float(heights[v]) * sc
			min_top = minf(min_top, hlen)
			max_top = maxf(max_top, hlen)
			per_variant[v].append([xf, tint, Color(sx, sy, sz, hlen)])
		_groves.append({
			"center": Vector2(cx, cz), "distance_m": rad, "radius_m": grove_radius,
			"stalks": count, "height_min_m": min_top, "height_max_m": max_top,
			"base_height_m": base_height_at(cx, cz),
		})
	var avg_mesh_green := _mesh_green_average(meshes[0])
	var avg_tint := Color(tint_sum.r / float(maxi(1, tint_n)), tint_sum.g / float(maxi(1, tint_n)), tint_sum.b / float(maxi(1, tint_n)))
	_bamboo_effective_green = Color(
		avg_mesh_green.r * proc_tint.r * avg_tint.r,
		avg_mesh_green.g * proc_tint.g * avg_tint.g,
		avg_mesh_green.b * proc_tint.b * avg_tint.b)
	for v in 3:
		var items: Array = per_variant[v]
		if items.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = meshes[v]
		mm.instance_count = items.size()
		for k in items.size():
			mm.set_instance_transform(k, items[k][0])
			mm.set_instance_color(k, items[k][1])
			mm.set_instance_custom_data(k, items[k][2])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "BambooGrove_%d" % v
		mmi.multimesh = mm
		mmi.material_override = mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mmi.visibility_range_end = 190.0
		mmi.visibility_range_end_margin = 20.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		_features_root.add_child(mmi)

## Pines on the mid-distance slopes (Scenery._pine_mesh, ~70 tris each, one MultiMesh).
func _build_pines() -> void:
	_pines.clear()
	if _features_root == null:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed + 965
	var variants: Array = []
	for v in 3:
		variants.append(Scenery._pine_mesh(world_seed + 91 + v))
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(0.72, 0.95, 0.55)
	mat.roughness = 0.95
	mat.metallic_specular = 0.2
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var xz_factor := 1.15
	_pine_xz_factor = xz_factor
	var pine_green := _mesh_green_average(variants[0])
	_pine_effective_green = Color(pine_green.r * mat.albedo_color.r, pine_green.g * mat.albedo_color.g, pine_green.b * mat.albedo_color.b)
	var per_variant: Array = [[], [], []]
	var placed := 0
	var attempts := 0
	while placed < 132 and attempts < 5200:
		attempts += 1
		var a := rng.randf() * TAU
		var r := rng.randf_range(PINE_RING_MIN, PINE_RING_MAX)
		var px := cos(a) * r
		var pz := sin(a) * r
		var n := base_normal_at(px, pz)
		var slope_deg := rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))
		if slope_deg < 6.0:
			continue
		var sc := rng.randf_range(1.15, 2.35)
		var yaw := rng.randf() * TAU
		var basis := Basis(Vector3.UP, yaw).scaled(Vector3(sc * xz_factor, sc * rng.randf_range(0.95, 1.3), sc * xz_factor))
		var py := base_height_at(px, pz) - 0.12
		var xf := Transform3D(basis, Vector3(px, py, pz))
		var v := rng.randi() % 3
		per_variant[v].append(xf)
		_pines.append({
			"pos": Vector2(px, pz), "radius_m": r,
			"slope_deg": slope_deg, "height_m": 3.0 * sc,
		})
		placed += 1
	for v in 3:
		var xfs: Array = per_variant[v]
		if xfs.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = variants[v]
		mm.instance_count = xfs.size()
		for k in xfs.size():
			mm.set_instance_transform(k, xfs[k])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "MidSlopePines_%d" % v
		mmi.multimesh = mm
		mmi.material_override = mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mmi.visibility_range_end = 270.0
		mmi.visibility_range_end_margin = 30.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		_features_root.add_child(mmi)

func _skirt_vert(st: SurfaceTool, p: Vector3, n: Vector3, veg: float, rgb: Color) -> void:
	st.set_color(Color(rgb.r, rgb.g, rgb.b, veg))
	st.set_normal(n.normalized())
	st.set_uv(Vector2(p.x + p.z, p.y) * 0.01)
	st.set_uv2(Vector2.ZERO)
	st.add_vertex(p)

## Irregular talus/skirt flaring out from a karst tower's base into the ground, built in the
## tower's local space (mesh node sits at y = base_y) with the same rock shader, stone tone
## and vegetation hints. Returns the largest outer radius in metres.
func _add_karst_skirt(st: SurfaceTool, noise: FastNoiseLite, cx: float, cz: float, br: float, height: float, local_ground: float, phase: float, tone: float) -> float:
	var cols := KARST_SIDES
	var rows := 5
	var top_y := local_ground + height * KARST_SKIRT_HEIGHT_FRAC
	var bottom_y := local_ground - 3.0
	var base_factor := KARST_SKIRT_MIN_FACTOR + (KARST_SKIRT_MAX_FACTOR - KARST_SKIRT_MIN_FACTOR) * (0.5 + 0.5 * sin(phase * 1.9))
	var rgb := Color(tone * 0.96, tone * 0.92, tone * 0.85)
	var grid := []
	var max_r := 0.0
	for j in rows + 1:
		var t := float(j) / float(rows)
		var row := []
		for i in cols:
			var a := TAU * float(i) / float(cols)
			var lobe := 1.0 + 0.16 * sin(a * 3.0 + phase * 1.3) + 0.10 * sin(a * 5.0 - phase * 0.7)
			lobe += 0.14 * noise.get_noise_2d(cos(a) * 2.1 + phase, sin(a) * 2.1 + phase * 0.4)
			var r_bottom := br * base_factor * lobe
			var r_top := br * 0.94 * lobe
			var r := lerpf(r_bottom, r_top, pow(t, 0.62))
			max_r = maxf(max_r, r)
			var wob := noise.get_noise_2d(cos(a) * 2.6 + phase * 1.7, sin(a) * 2.6 + t * 3.0) * (1.0 - t) * 1.6
			var y := lerpf(bottom_y, top_y, t) + wob
			var veg_n := 0.5 + 0.5 * noise.get_noise_3d(cos(a) * 2.3 + phase, y * 0.12, sin(a) * 2.3)
			var veg := clampf(0.16 + 0.40 * veg_n * (1.0 - t * 0.55), 0.0, 0.55)
			row.append([Vector3(cx + cos(a) * r, y, cz + sin(a) * r), veg])
		grid.append(row)
	var nrm_grid := []
	for j in rows + 1:
		var nrow := []
		for i in cols:
			var im := (i - 1 + cols) % cols
			var ip := (i + 1) % cols
			var p_a: Vector3 = grid[j][ip][0] - grid[j][im][0]
			var p_t: Vector3
			if j == 0:
				p_t = grid[1][i][0] - grid[0][i][0]
			elif j == rows:
				p_t = grid[rows][i][0] - grid[rows - 1][i][0]
			else:
				p_t = grid[j + 1][i][0] - grid[j - 1][i][0]
			var nr := p_t.cross(p_a)
			var pv: Vector3 = grid[j][i][0]
			var rad := Vector3(pv.x - cx, 0.0, pv.z - cz)
			if nr.length() < 0.000001:
				nr = (rad + Vector3.UP * br).normalized()
			elif nr.dot(rad) < 0.0:
				nr = -nr
			nrow.append(nr.normalized())
		nrm_grid.append(nrow)
	for j in rows:
		for i in cols:
			var i1 := (i + 1) % cols
			var a: Array = grid[j][i]
			var b: Array = grid[j][i1]
			var c: Array = grid[j + 1][i1]
			var d: Array = grid[j + 1][i]
			_skirt_vert(st, a[0], nrm_grid[j][i], float(a[1]), rgb)
			_skirt_vert(st, b[0], nrm_grid[j][i1], float(b[1]), rgb)
			_skirt_vert(st, c[0], nrm_grid[j + 1][i1], float(c[1]), rgb)
			_skirt_vert(st, a[0], nrm_grid[j][i], float(a[1]), rgb)
			_skirt_vert(st, c[0], nrm_grid[j + 1][i1], float(c[1]), rgb)
			_skirt_vert(st, d[0], nrm_grid[j + 1][i], float(d[1]), rgb)
	return max_r

## Tall, narrow, steep karst towers (80+ m) around the meadow using Scenery._add_karst and
## Scenery._peak_material (the existing rock-textured karst stone shader). Peaks stay
## outside 90 m, use a finer irregular mesh (32x18 + stronger noise), a larger stone
## texture scale with strong strata tints and vegetation coverage, a talus skirt at the
## base and fuller pine clumps on crowns and ledges.
func _build_karst() -> void:
	_peaks.clear()
	_peak_pines = 0
	if _features_root == null:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed + 970
	var specs := [
		{"az": -PI * 0.5 - 0.55, "r": 118.0, "h": 132.0, "br": 0.16, "kind": 4},
		{"az": -PI * 0.5 + 0.26, "r": 162.0, "h": 156.0, "br": 0.15, "kind": 5},
		{"az": -PI * 0.5 + 0.82, "r": 104.0, "h": 112.0, "br": 0.19, "kind": 2},
		{"az": -PI * 0.5 - 1.12, "r": 188.0, "h": 148.0, "br": 0.17, "kind": 0},
		{"az": -0.35, "r": 138.0, "h": 124.0, "br": 0.18, "kind": 1},
		{"az": 0.55, "r": 172.0, "h": 140.0, "br": 0.16, "kind": 3},
		{"az": 1.25, "r": 126.0, "h": 108.0, "br": 0.20, "kind": 4},
		{"az": 2.25, "r": 160.0, "h": 144.0, "br": 0.16, "kind": 5},
		{"az": 2.95, "r": 116.0, "h": 102.0, "br": 0.21, "kind": 0},
		{"az": 3.75, "r": 196.0, "h": 164.0, "br": 0.15, "kind": 4},
	]
	var mat := Scenery._peak_material(KARST_HAZE)
	mat.set_shader_parameter("stone_scale", KARST_STONE_SCALE)
	mat.set_shader_parameter("moss_scale", KARST_MOSS_SCALE)
	mat.set_shader_parameter("stone_tint", KARST_STONE_TINT)
	mat.set_shader_parameter("grey_tint", KARST_GREY_TINT)
	mat.set_shader_parameter("dark_tint", KARST_DARK_TINT)
	mat.set_shader_parameter("moss_tint", KARST_MOSS_TINT)
	mat.set_shader_parameter("grass_tint", KARST_GRASS_TINT)
	mat.set_shader_parameter("veg_coverage", KARST_VEG_COVERAGE)
	mat.set_shader_parameter("haze", KARST_HAZE)
	var stone_tex_present := mat.get_shader_parameter("stone_tex") != null
	var tint_contrast := (0.2126 * KARST_STONE_TINT.r + 0.7152 * KARST_STONE_TINT.g + 0.0722 * KARST_STONE_TINT.b) \
		- (0.2126 * KARST_DARK_TINT.r + 0.7152 * KARST_DARK_TINT.g + 0.0722 * KARST_DARK_TINT.b)
	var dark_luma := 0.2126 * KARST_DARK_TINT.r + 0.7152 * KARST_DARK_TINT.g + 0.0722 * KARST_DARK_TINT.b
	var peak_holder := Node3D.new()
	peak_holder.name = "KarstPeaks"
	_features_root.add_child(peak_holder)
	var pine_spots: Array = []
	for i in specs.size():
		var spec: Dictionary = specs[i]
		var az: float = float(spec["az"]) + rng.randf_range(-0.08, 0.08)
		var h: float = maxf(KARST_MIN_HEIGHT, float(spec["h"]) + rng.randf_range(-6.0, 8.0))
		var br := h * clampf(float(spec["br"]) + rng.randf_range(-0.015, 0.015), 0.12, 0.22)
		# Keep the whole footprint (tower + talus skirt) clear of the spawn meadow.
		var footprint_clear := KARST_BASE_CLEARANCE + br * KARST_SKIRT_MAX_FACTOR * 1.3
		var rad: float = maxf(maxf(KARST_MIN_RADIUS, footprint_clear), float(spec["r"]) + rng.randf_range(-6.0, 6.0))
		var cx := cos(az) * rad
		var cz := sin(az) * rad
		var ground_y := base_height_at(cx, cz)
		var base_y := maxf(ground_y - 6.0, 0.0)
		var local_ground := ground_y - base_y
		var noise := FastNoiseLite.new()
		noise.seed = world_seed + 970 + i
		noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		noise.frequency = KARST_NOISE_FREQUENCY
		noise.fractal_octaves = KARST_NOISE_OCTAVES
		noise.fractal_gain = 0.55
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var tone := rng.randf_range(0.88, 1.02)
		var col := Color(tone, tone * rng.randf_range(0.96, 1.03), tone * rng.randf_range(0.92, 1.0))
		var phase := rng.randf() * 60.0
		var kind := int(spec["kind"])
		var spots_for_tower: Array = []
		var lean_x := rng.randf_range(-br * 0.18, br * 0.18)
		var lean_z := rng.randf_range(-br * 0.18, br * 0.18)
		Scenery._add_karst(st, noise, cx, cz, br, h, KARST_SIDES, KARST_SEGMENTS, col, phase,
			lean_x, lean_z, kind, spots_for_tower)
		var skirt_radius := _add_karst_skirt(st, noise, cx, cz, br, h, local_ground, phase, tone)
		st.index()
		var mesh := st.commit()
		var vert_count := 0
		var greenery_vertices := 0
		var ledge_greenery_vertices := 0
		if mesh != null and mesh.get_surface_count() > 0:
			var arr: Array = mesh.surface_get_arrays(0)
			var cols_arr: PackedColorArray = arr[Mesh.ARRAY_COLOR]
			var nrms_arr: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
			vert_count = cols_arr.size()
			for vi in mini(cols_arr.size(), nrms_arr.size()):
				if cols_arr[vi].a >= 0.5:
					greenery_vertices += 1
					if nrms_arr[vi].y >= 0.35:
						ledge_greenery_vertices += 1
		var mi := MeshInstance3D.new()
		mi.name = "KarstPeak%02d" % i
		mi.mesh = mesh
		mi.material_override = mat
		mi.position = Vector3(0.0, base_y, 0.0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		peak_holder.add_child(mi)
		for ts in spots_for_tower:
			pine_spots.append([Vector3(ts[0].x, base_y + ts[0].y, ts[0].z), float(ts[1])])
		for k in KARST_CROWN_PINES_PER_TOWER:
			var ca := rng.randf() * TAU
			var cr := sqrt(rng.randf()) * br * 0.55
			var cpy := base_y + h * rng.randf_range(0.90, 0.97)
			pine_spots.append([Vector3(cx + lean_x * 0.9 + cos(ca) * cr, cpy, cz + lean_z * 0.9 + sin(ca) * cr), rng.randf_range(0.85, 1.35)])
		_peaks.append({
			"position": Vector2(cx, cz), "distance_m": rad,
			"height_m": h, "base_radius_m": br, "narrow_ratio": br / h,
			"base_y": base_y, "top_y": base_y + h,
			"kind": kind, "sides": KARST_SIDES, "segments": KARST_SEGMENTS,
			"noise_frequency": KARST_NOISE_FREQUENCY, "noise_octaves": KARST_NOISE_OCTAVES,
			"skirt": true, "skirt_radius_m": skirt_radius,
			"greenery_vertices": greenery_vertices, "ledge_greenery_vertices": ledge_greenery_vertices,
			"vertices": vert_count,
			"stone_scale": KARST_STONE_SCALE, "moss_scale": KARST_MOSS_SCALE,
			"veg_coverage": KARST_VEG_COVERAGE, "haze": KARST_HAZE,
			"stone_tex_present": stone_tex_present,
			"tint_contrast": tint_contrast, "dark_luma": dark_luma,
			"rock_textured": mat is ShaderMaterial and ResourceLoader.exists("res://shaders/karst_stone.gdshader"),
		})
	if not pine_spots.is_empty():
		var pine_rng := RandomNumberGenerator.new()
		pine_rng.seed = world_seed + 975
		var pine_variants: Array = []
		for v in 3:
			pine_variants.append(Scenery._pine_mesh(world_seed + 96 + v))
		var mat_pine := StandardMaterial3D.new()
		mat_pine.vertex_color_use_as_albedo = true
		mat_pine.albedo_color = Color(0.72, 0.95, 0.55)
		mat_pine.roughness = 0.95
		mat_pine.metallic_specular = 0.2
		mat_pine.cull_mode = BaseMaterial3D.CULL_DISABLED
		var per_variant: Array = [[], [], []]
		for sp in pine_spots:
			var base: Vector3 = sp[0]
			var sc: float = float(sp[1]) * pine_rng.randf_range(KARST_PINE_SCALE_MIN, KARST_PINE_SCALE_MAX)
			var basis := Basis(Vector3.UP, pine_rng.randf() * TAU).scaled(Vector3(sc * 1.15, sc * pine_rng.randf_range(0.95, 1.25), sc * 1.15))
			var xf := Transform3D(basis, base + Vector3(0.0, -0.15, 0.0))
			per_variant[pine_rng.randi() % 3].append(xf)
			_peak_pines += 1
		for v in 3:
			var xfs: Array = per_variant[v]
			if xfs.is_empty():
				continue
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = pine_variants[v]
			mm.instance_count = xfs.size()
			for k in xfs.size():
				mm.set_instance_transform(k, xfs[k])
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "KarstPines_%d" % v
			mmi.multimesh = mm
			mmi.material_override = mat_pine
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.visibility_range_end = 300.0
			mmi.visibility_range_end_margin = 30.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			peak_holder.add_child(mmi)

## Count of near-meadow foliage instances within radius of a logical xz centre.
func near_foliage_counts(center: Vector2 = Vector2.ZERO, radius: float = 30.0) -> Dictionary:
	var out := {}
	var r2 := radius * radius
	for key in _near_positions:
		var n := 0
		for p in _near_positions[key]:
			if (p as Vector2).distance_squared_to(center) <= r2:
				n += 1
		out[key] = n
	return out

## Composition evidence for the meadow pass: large-rock budget near spawn, rock clusters
## on slopes/ledges, grass cover continuity, fern patches, groves, slope pines and karst
## peaks. Pure read-only summary of the built nodes (no rendering needed).
func composition_summary() -> Dictionary:
	var near30 := near_foliage_counts(Vector2.ZERO, 30.0)
	var large_rocks_30 := 0
	var rock_audit := {
		"total_60": 0, "large_60": 0, "meta_total": 0,
		"by_key_60": {}, "by_key_all": {},
	}
	for key in ["rock_07", "rock_moss", "boulder"]:
		var key_60 := {"total": 0, "large": 0}
		var meta_all: Array = _near_meta.get(key, [])
		for entry in meta_all:
			var width := float(entry.get("width_m", 0.0))
			var pos: Vector2 = entry.pos
			rock_audit.meta_total = int(rock_audit.meta_total) + 1
			(rock_audit.by_key_all as Dictionary)[key] = int((rock_audit.by_key_all as Dictionary).get(key, 0)) + 1
			if pos.length() <= 60.0:
				key_60.total = int(key_60.total) + 1
				if width > LARGE_ROCK_MIN_WIDTH_M:
					key_60.large = int(key_60.large) + 1
			if pos.length() <= 30.0 and width > LARGE_ROCK_MIN_WIDTH_M:
				large_rocks_30 += 1
		(rock_audit.by_key_60 as Dictionary)[key] = key_60
		rock_audit.total_60 = int(rock_audit.total_60) + int(key_60.total)
		rock_audit.large_60 = int(rock_audit.large_60) + int(key_60.large)
	var grass_max_h := 0.0
	for entry in _near_meta.get("grass", []):
		grass_max_h = maxf(grass_max_h, float(entry.height_m))
	var grass_min_h := INF
	for entry in _near_meta.get("grass", []):
		grass_min_h = minf(grass_min_h, float(entry.height_m))
	if grass_min_h == INF:
		grass_min_h = 0.0
	var grass_cells := {}
	for p in _near_positions.get("grass", []):
		var pv: Vector2 = p
		if pv.length() <= 24.0:
			var key := Vector2i(floori(pv.x / 2.0), floori(pv.y / 2.0))
			var c := Vector2(float(key.x) * 2.0 + 1.0, float(key.y) * 2.0 + 1.0)
			if c.length() <= 24.0:
				grass_cells[key] = true
	var grass_total_cells := 0
	for gx in range(-12, 13):
		for gz in range(-12, 13):
			if Vector2(float(gx) * 2.0 + 1.0, float(gz) * 2.0 + 1.0).length() <= 24.0:
				grass_total_cells += 1
	var fern_cells := {}
	var fern_max := 0
	var fern_total := 0
	for p in _near_positions.get("fern", []):
		var pv: Vector2 = p
		if pv.length() <= 30.0:
			fern_total += 1
			var c := Vector2i(floori(pv.x / 5.0), floori(pv.y / 5.0))
			fern_cells[c] = int(fern_cells.get(c, 0)) + 1
			fern_max = maxi(fern_max, int(fern_cells[c]))
	var fern_total_cells := 0
	for fx in range(-6, 7):
		for fz in range(-6, 7):
			if Vector2(float(fx) * 5.0 + 2.5, float(fz) * 5.0 + 2.5).length() <= 30.0:
				fern_total_cells += 1
	var groves_150 := 0
	for g in _groves:
		if float(g.distance_m) <= 150.0 and int(g.stalks) >= 10:
			groves_150 += 1
	var pines_mid := 0
	for p in _pines:
		if float(p.radius_m) >= 45.0 and float(p.radius_m) <= 230.0 and float(p.slope_deg) >= 5.0:
			pines_mid += 1
	var tall_peaks := 0
	var narrow_peaks := 0
	for pk in _peaks:
		if float(pk.height_m) >= 80.0:
			tall_peaks += 1
		if float(pk.narrow_ratio) <= 0.30:
			narrow_peaks += 1
	var grove_stalk_total := 0
	for g in _groves:
		grove_stalk_total += int(g.stalks)
	var cluster_rocks_total := 0
	for key in ["rock_07", "boulder"]:
		for entry in _near_meta.get(key, []):
			if entry.has("cluster"):
				cluster_rocks_total += 1
	return {
		"near_30": near30,
		"large_rocks_30": large_rocks_30,
		"rock_audit": rock_audit,
		"small_rocks_30": int(near30.get("rock_moss", 0)),
		"rock_clusters": _rock_clusters.duplicate(true),
		"rock_cluster_count": _rock_clusters.size(),
		"rocks_in_clusters": cluster_rocks_total,
		"grass_30": int(near30.get("grass", 0)),
		"grass_min_height_m": grass_min_h,
		"grass_max_height_m": grass_max_h,
		"grass_cover_fraction_24": float(grass_cells.size()) / float(maxi(1, grass_total_cells)),
		"grass_density_30": float(int(near30.get("grass", 0))) / (PI * 900.0),
		"fern_30": fern_total,
		"fern_patch_cells": fern_cells.size(),
		"fern_total_cells": fern_total_cells,
		"fern_cell_fraction": float(fern_cells.size()) / float(maxi(1, fern_total_cells)),
		"fern_max_per_5m_cell": fern_max,
		"groves": _groves.duplicate(true),
		"grove_count_150": groves_150,
		"grove_stalk_total": grove_stalk_total,
		"pines": _pines.duplicate(true),
		"pine_count": _pines.size(),
		"pines_mid_slope": pines_mid,
		"pine_xz_factor": _pine_xz_factor,
		"pine_effective_green": _pine_effective_green,
		"bamboo_effective_green": _bamboo_effective_green,
		"peak_pines": _peak_pines,
		"peaks": _peaks.duplicate(true),
		"peak_count": _peaks.size(),
		"tall_peaks_80": tall_peaks,
		"narrow_peaks": narrow_peaks,
		"peak_node_present": _features_root != null and _features_root.get_node_or_null("KarstPeaks") != null,
		"bamboo_node_present": _features_root != null and _features_root.get_node_or_null("BambooGrove_0") != null,
		"pine_node_present": _features_root != null and _features_root.get_node_or_null("MidSlopePines_0") != null,
		"rock_cluster_node_present": _features_root != null and _features_root.get_node_or_null("RockClusters_rock_07") != null,
	}

## Summary used by tests: near instance counts, real metre heights/scales and
## material/texture presence for every foliage/rock asset, plus VoxelInstancer counts.
func foliage_summary() -> Dictionary:
	var out := {
		"near_30": near_foliage_counts(Vector2.ZERO, 30.0),
		"items": {},
		"near_nodes": 0,
		"instancer_counts": {},
	}
	if _near_root != null and is_instance_valid(_near_root):
		out["near_nodes"] = _near_root.get_child_count()
	for key in NEAR_FOLIAGE:
		if not FOLIAGE.has(key):
			continue
		var arr: Array = NEAR_FOLIAGE[key]
		var asset := _foliage_asset(FOLIAGE[key][0])
		if asset.is_empty():
			continue
		var solid := _is_solid(key)
		var src = asset.get("source")
		var has_albedo := src is StandardMaterial3D and (src as StandardMaterial3D).albedo_texture != null
		var h := float(asset.get("height", 0.0))
		out["items"][key] = {
			"solid": solid,
			"has_albedo": has_albedo,
			"height_min_m": h * float(arr[1]),
			"height_max_m": h * float(arr[2]),
			"width_max_m": float(asset.get("width", 0.0)) * float(arr[2]),
			"material": "solid" if solid else ("foliage_wind" if ResourceLoader.exists(WIND_FOLIAGE_SHADER) else "voxel_foliage"),
		}
	if instancer != null and instancer.has_method("debug_get_instance_counts"):
		out["instancer_counts"] = instancer.debug_get_instance_counts()
	return out

# ---------------------------------------------------------------- coordinates / origin

## Logical -> physical Godot world position.
func logical_to_world(p: Vector3) -> Vector3:
	return p - Vector3(origin_shift)

## Physical Godot world -> logical position.
func world_to_logical(p: Vector3) -> Vector3:
	return p + Vector3(origin_shift)

## Logical -> terrain-local voxel coordinates (always identical by contract).
func logical_to_local(p: Vector3) -> Vector3:
	return p

func local_to_logical(p: Vector3) -> Vector3:
	return p

func local_to_world(p: Vector3) -> Vector3:
	return logical_to_world(p)

func world_to_local(p: Vector3) -> Vector3:
	return world_to_logical(p)

func logical_to_cell(p: Vector3) -> Vector3i:
	return Vector3i(floori(p.x), floori(p.y), floori(p.z))

func world_to_cell(p: Vector3) -> Vector3i:
	return logical_to_cell(world_to_logical(p))

## Move the origin to new_origin (integer metres). Terrain nodes move to -new_origin and
## the followed node / viewers are re-based so their logical positions stay unchanged.
## Logical coordinates, voxel tool coordinates, generator shape and SQLite block keys
## are all unchanged (voxel/DB keys are logical). Returns false when unusable.
func shift_origin(new_origin: Vector3i) -> bool:
	if not _usable or smooth_terrain == null or block_terrain == null:
		return false
	if new_origin == origin_shift:
		return true
	var delta := new_origin - origin_shift
	var follow_logical := Vector3.ZERO
	var has_follow := _follow != null and is_instance_valid(_follow)
	if has_follow:
		follow_logical = _follow.global_position + Vector3(origin_shift)
	origin_shift = new_origin
	smooth_terrain.position = _terrain_pos()
	block_terrain.position = _terrain_pos()
	if _near_root != null and is_instance_valid(_near_root):
		_near_root.position = _terrain_pos()
	if _features_root != null and is_instance_valid(_features_root):
		_features_root.position = _terrain_pos()
	if has_follow:
		_follow.global_position = logical_to_world(follow_logical)
	_sync_viewers()
	return true

## Make the viewers follow a node (physical world node, e.g. the Player). Its logical
## position is its global position + origin_shift; shift_origin() re-bases it.
func follow_target(node: Node3D, offset: Vector3 = Vector3(0, 1.5, 0)) -> void:
	_follow = node
	_follow_offset = offset
	_sync_viewers()

## Place the viewers at a logical position (used when there is no followed node).
func set_viewer_position(pos: Vector3) -> void:
	_follow = null
	_manual_logical = pos
	if _smooth_viewer:
		_smooth_viewer.global_position = logical_to_world(pos)
	if _blocks_viewer:
		_blocks_viewer.global_position = logical_to_world(pos)

func _sync_viewers() -> void:
	if _follow != null and is_instance_valid(_follow):
		var w := _follow.global_position + _follow_offset
		if _smooth_viewer:
			_smooth_viewer.global_position = w
		if _blocks_viewer:
			_blocks_viewer.global_position = w
	else:
		var wl := logical_to_world(_manual_logical)
		if _smooth_viewer:
			_smooth_viewer.global_position = wl
		if _blocks_viewer:
			_blocks_viewer.global_position = wl

func _process(_delta: float) -> void:
	if _usable:
		_sync_viewers()
		_service_pending_smooth()

# ---------------------------------------------------------------- readiness / edit fences

func _smooth_data_loaded(cell: Vector3i) -> bool:
	if smooth_terrain == null:
		return false
	var tool := smooth_tool()
	if tool == null:
		return false
	return tool.is_area_editable(AABB(cell, Vector3i(1, 1, 1)))

## True when smooth LOD 0 data+mesh, block data, and real physics collision exist around
## logical pos. The physics ray is cast in physical world space (logical_to_world).
func is_ready_at(pos: Vector3) -> bool:
	if not _usable or smooth_terrain == null or block_terrain == null:
		return false
	if not is_inside_tree():
		return false
	var cell := logical_to_cell(pos)
	var area := AABB(cell - Vector3i(2, 2, 2), Vector3i(5, 5, 5))
	if not smooth_terrain.is_area_meshed(area, 0):
		return false
	if not _smooth_data_loaded(cell):
		return false
	var block_data := block_terrain.voxel_to_data_block(cell)
	if not block_terrain.has_data_block(block_data):
		return false
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var wpos := logical_to_world(pos)
	var q := PhysicsRayQueryParameters3D.create(
		wpos + Vector3(0, 12, 0), wpos - Vector3(0, 40, 0), TERRAIN_LAYER_MASK)
	q.collide_with_areas = false
	for attempt in range(4):
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			return false
		var collider = hit.get("collider")
		if collider == smooth_terrain or collider == block_terrain:
			return true
		q.from = (hit.get("position", wpos) as Vector3) - Vector3(0, 0.05, 0)
		if q.from.y <= wpos.y - 40.0:
			return false
	return false

## Bounded evidence-based wait for is_ready_at (wall-clock ms). Returns from an idle
## frame, safe for an immediate edit: editing inside the same physics tick in which a
## LOD mesh block first becomes ready can be lost by the addon's in-flight mesh update.
func wait_until_ready(pos: Vector3, timeout_ms: int = 15000) -> bool:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < timeout_ms:
		if is_ready_at(pos):
			await get_tree().process_frame
			return is_ready_at(pos)
		await get_tree().physics_frame
	return is_ready_at(pos)

## True when query_surface's physical surface (edits/roofs included) matches the
## physics collision ray at logical x, z.
func is_collision_synced_at(x: float, z: float) -> bool:
	if not _usable:
		return false
	var q := query_surface(x, z)
	if not q.get("valid", false):
		return false
	var top: Vector3 = q.position
	var hit := raycast(Vector3(x, top.y + 4.0, z), Vector3.DOWN, 12.0)
	if not hit.get("hit", false):
		return false
	if not (hit.source == "smooth" or hit.source == "block"):
		return false
	var tol := 0.05 if q.get("source", "") == "block" else 0.4
	return absf(hit.position.y - top.y) <= tol

## Bounded wait until collision matches query_surface (after dig/raise remesh).
func await_surface_settled(x: float, z: float, timeout_ms: int = 10000) -> bool:
	var start := Time.get_ticks_msec()
	# Do not query the edited LOD block in the same frame as the edit: an early
	# voxel-tool query can race the pending mesh/collision task. Give the replay fence
	# and the remesh a bounded grace, then poll collision evidence.
	await get_tree().create_timer(0.6).timeout
	while Time.get_ticks_msec() - start < timeout_ms:
		if is_collision_synced_at(x, z):
			_prune_pending_smooth_evidence()
			return true
		await get_tree().create_timer(0.4).timeout
	var ok := is_collision_synced_at(x, z)
	if ok:
		_prune_pending_smooth_evidence()
	return ok

## Evidence that a block cell's collision state is synced with its voxel data.
func is_block_collision_ready(cell: Vector3i, present: bool) -> bool:
	var tool := block_tool()
	if tool == null:
		return false
	if not tool.is_area_editable(AABB(cell, Vector3i(1, 1, 1))):
		return false
	var id := tool.get_voxel(cell)
	var has_block := id != 0
	if has_block != present:
		return false
	var hit := raycast(Vector3(cell.x + 0.5, cell.y + 1.25, cell.z + 0.5), Vector3.DOWN, 1.6)
	if present:
		if not hit.get("hit", false) or hit.source != "block":
			return false
		return absf(hit.position.y - float(cell.y + 1)) <= 0.05
	if not hit.get("hit", false):
		return true
	return hit.position.y < float(cell.y) - 0.001

## Bounded wait for a block's mesh/collision remesh (wall-clock ms).
func await_block_collision(cell: Vector3i, present: bool, timeout_ms: int = 8000) -> bool:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < timeout_ms:
		if is_block_collision_ready(cell, present):
			return true
		await get_tree().process_frame
	return is_block_collision_ready(cell, present)

# ---------------------------------------------------------------- tools / edits

func smooth_tool() -> VoxelTool:
	if smooth_terrain == null:
		return null
	if _smooth_tool_ref == null:
		_smooth_tool_ref = smooth_terrain.get_voxel_tool()
	return _smooth_tool_ref

func block_tool() -> VoxelTool:
	if block_terrain == null:
		return null
	if _block_tool_ref == null:
		_block_tool_ref = block_terrain.get_voxel_tool()
	return _block_tool_ref

func _sphere_box(center: Vector3, radius: float) -> AABB:
	var lo := Vector3i(floori(center.x - radius) - 1, floori(center.y - radius) - 1, floori(center.z - radius) - 1)
	var hi := Vector3i(ceili(center.x + radius) + 1, ceili(center.y + radius) + 1, ceili(center.z + radius) + 1)
	return AABB(lo, hi - lo)

func _smooth_evidence(entry: Dictionary) -> bool:
	var pos: Vector3 = entry.pos
	if is_collision_synced_at(pos.x, pos.z):
		return true
	# Interior edits: confirm the physics collision no longer passes through the carved
	# air ball (dig), or that a raised solid ball has collision above the old surface.
	var tool := smooth_tool()
	if tool == null:
		return false
	var r: float = entry.radius
	var points: Array[Vector3] = [pos]
	for d in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.FORWARD, Vector3.BACK]:
		points.append(pos + d * r * 0.35)
	if int(entry.mode) == VoxelTool.MODE_REMOVE:
		for pt in points:
			if tool.get_voxel_f(Vector3i(floori(pt.x), floori(pt.y), floori(pt.z))) <= 0.02:
				continue
			var hit := raycast(pt, Vector3.UP, 0.25)
			if hit.get("hit", false) and (hit.source == "smooth" or hit.source == "block"):
				return false
			var hit2 := raycast(pt, Vector3.DOWN, 0.25)
			if hit2.get("hit", false) and (hit2.source == "smooth" or hit2.source == "block"):
				return false
		return true
	for pt in points:
		if tool.get_voxel_f(Vector3i(floori(pt.x), floori(pt.y), floori(pt.z))) >= -0.02:
			continue
		var top := raycast(pt + Vector3.UP * 0.2, Vector3.DOWN, 0.5)
		if not top.get("hit", false) or not (top.source == "smooth" or top.source == "block"):
			return false
	return true

func _replay_smooth_edit(entry: Dictionary) -> void:
	if smooth_terrain == null:
		return
	var tool := smooth_tool()
	if tool == null:
		return
	tool.mode = int(entry.mode)
	tool.do_sphere(entry.pos, entry.radius)

func _service_pending_smooth() -> void:
	if _pending_smooth.is_empty() or smooth_terrain == null:
		return
	var now := Time.get_ticks_msec()
	var keep: Array = []
	for e in _pending_smooth:
		if now < int(e.next_ms):
			keep.append(e)
			continue
		var attempts := int(e.attempts)
		if attempts < 2:
			_replay_smooth_edit(e)
			e.attempts = attempts + 1
			e.next_ms = now + SMOOTH_REPLAY_RETRY_MS
			keep.append(e)
			continue
		if _smooth_evidence(e):
			continue
		if attempts >= SMOOTH_REPLAY_MAX_ATTEMPTS:
			push_warning("world_gen: smooth edit at %s did not sync collision after %d attempts" % [str(e.pos), attempts])
			continue
		_replay_smooth_edit(e)
		e.attempts = attempts + 1
		e.next_ms = now + SMOOTH_REPLAY_RETRY_MS
		keep.append(e)
	_pending_smooth = keep

func _queue_smooth_edit(pos: Vector3, radius: float, mode: int) -> void:
	var box := _sphere_box(pos, radius).grow(1.0)
	var keep: Array = []
	for e in _pending_smooth:
		var eb := _sphere_box(e.pos, float(e.radius))
		if eb.intersects(box):
			# A newer overlapping edit triggers a remesh with the current (already
			# edited) voxel data, so the older pending replay is superseded.
			continue
		keep.append(e)
	_pending_smooth = keep
	_pending_smooth.append({
		"pos": pos,
		"radius": radius,
		"mode": mode,
		"attempts": 1,
		"next_ms": Time.get_ticks_msec() + SMOOTH_REPLAY_DELAY_MS,
	})

func _prune_pending_smooth_evidence() -> void:
	if _pending_smooth.is_empty():
		return
	var keep: Array = []
	for e in _pending_smooth:
		if _smooth_evidence(e):
			continue
		keep.append(e)
	_pending_smooth = keep

## Carve a sphere out of the smooth terrain at logical pos (SDF subtract). LOD 0 only.
## Returns after the voxel data changed; collision remesh is async: await
## await_surface_settled(x, z) when collision evidence is needed.
func dig(pos: Vector3, radius: float = 2.0) -> bool:
	if not _usable:
		return false
	if smooth_terrain == null or radius <= 0.0:
		return false
	var tool := smooth_tool()
	if tool == null:
		return false
	if not tool.is_area_editable(_sphere_box(pos, radius)):
		return false
	tool.mode = VoxelTool.MODE_REMOVE
	tool.do_sphere(pos, radius)
	_edit_serial += 1
	_queue_smooth_edit(pos, radius, VoxelTool.MODE_REMOVE)
	return true

## Add a sphere of smooth terrain at logical pos (SDF union). LOD 0 only.
func raise(pos: Vector3, radius: float = 2.0) -> bool:
	if not _usable:
		return false
	if smooth_terrain == null or radius <= 0.0:
		return false
	var tool := smooth_tool()
	if tool == null:
		return false
	if not tool.is_area_editable(_sphere_box(pos, radius)):
		return false
	tool.mode = VoxelTool.MODE_ADD
	tool.do_sphere(pos, radius)
	_edit_serial += 1
	_queue_smooth_edit(pos, radius, VoxelTool.MODE_ADD)
	return true

## Put a crisp 1 m block in logical cell. id must be a non-zero block id from
## data/world_gen/blocks.json. Collision remesh is async: await await_block_collision.
func place_block(cell: Vector3i, id: int) -> bool:
	if not _usable:
		return false
	var tool := block_tool()
	if tool == null or id <= 0:
		return false
	if _block_def(id).is_empty():
		return false
	if not tool.is_area_editable(AABB(cell, Vector3i(1, 1, 1))):
		return false
	tool.mode = VoxelTool.MODE_SET
	tool.set_voxel(cell, id)
	_edit_serial += 1
	return true

## Remove the block in logical cell and return its previous id (0 = air / none,
## -1 = not loaded).
func remove_block(cell: Vector3i) -> int:
	if not _usable:
		return -1
	var tool := block_tool()
	if tool == null:
		return -1
	if not tool.is_area_editable(AABB(cell, Vector3i(1, 1, 1))):
		return -1
	var prev := tool.get_voxel(cell)
	if prev != 0:
		tool.mode = VoxelTool.MODE_SET
		tool.set_voxel(cell, 0)
		_edit_serial += 1
	return prev

## Block id at logical cell (0 = air, -1 = not loaded).
func block_at(cell: Vector3i) -> int:
	if not _usable:
		return -1
	var tool := block_tool()
	if tool == null:
		return -1
	if not tool.is_area_editable(AABB(cell, Vector3i(1, 1, 1))):
		return -1
	return tool.get_voxel(cell)

# ---------------------------------------------------------------- surface queries

## Highest loaded logical surface at x, z, including smooth edits and build roofs.
## Returns a dictionary:
##   valid: bool               an actual loaded voxel surface was found (smooth/block)
##   found: bool               alias of valid
##   position: Vector3         logical hit position (top surface); base height if invalid
##   normal: Vector3           surface normal (block = UP)
##   source: "smooth"|"block"|"base"
##   loaded: bool              smooth voxel data loaded at this column
##   block_loaded: bool        at least one block column cell in scan range was loaded
##   limited: bool             roof scan was not exhaustive (unloaded cells or cap)
##   limit_reason: String      "" | "not_loaded" | "roof_scan_incomplete" |
##                             "roof_scan_cap" | "refused"
##   roof_scan_above: float    roof scan range above the smooth hit (metres)
##   base_height: float        analytic base_height_at(x, z)
## The block column is scanned from smooth_y + ROOF_SCAN_ABOVE down to the smooth hit;
## blocks below the smooth surface are ignored (never replace a higher smooth hit).
func query_surface(x: float, z: float) -> Dictionary:
	var base := base_height_at(x, z)
	var out := {
		"valid": false, "found": false,
		"position": Vector3(x, base, z), "normal": Vector3.UP, "source": "base",
		"loaded": false, "block_loaded": false, "limited": true,
		"limit_reason": "", "roof_scan_above": ROOF_SCAN_ABOVE, "base_height": base,
	}
	if not _usable:
		out.limit_reason = "refused"
		return out
	var st := smooth_tool()
	if st == null:
		out.limit_reason = "not_loaded"
		return out
	if st.has_method("set_raycast_binary_search_iterations"):
		st.set_raycast_binary_search_iterations(8)
	# VoxelToolLodTerrain.raycast expects physical world coordinates for the ray; its
	# distance is in world units. The returned logical surface is origin-independent.
	var ray_origin := logical_to_world(Vector3(x, 127.0, z))
	var r = st.raycast(ray_origin, Vector3.DOWN, 200.0, 1)
	if r == null:
		var base_cell := Vector3i(floori(x), floori(base), floori(z))
		out.loaded = _smooth_data_loaded(base_cell)
		out.limit_reason = "not_loaded" if not out.loaded else "no_hit"
		return out
	var smooth_pos := Vector3(x, 127.0 - float(r.distance), z)
	out.valid = true
	out.found = true
	out.loaded = true
	out.limited = false
	out.position = smooth_pos
	out.normal = r.normal
	out.source = "smooth"
	var best_y := smooth_pos.y
	var bt := block_tool()
	if bt == null:
		return out
	var cx := floori(x)
	var cz := floori(z)
	var top_cell := floori(smooth_pos.y) + ROOF_SCAN_ABOVE
	var bottom_cell := floori(smooth_pos.y)
	for cy in range(top_cell, bottom_cell - 1, -1):
		var cell := Vector3i(cx, cy, cz)
		if not bt.is_area_editable(AABB(cell, Vector3i(1, 1, 1))):
			out.limited = true
			out.limit_reason = "roof_scan_incomplete"
			continue
		out.block_loaded = true
		if bt.get_voxel(cell) != 0:
			var by := float(cy + 1)
			if by > best_y + 0.0001:
				best_y = by
				out.position = Vector3(x, by, z)
				out.normal = Vector3.UP
				out.source = "block"
			if not out.limited and cy == top_cell:
				out.limited = true
				out.limit_reason = "roof_scan_cap"
			return out
	return out

## Actual surface height at logical x, z (see query_surface).
func query_height(x: float, z: float) -> float:
	return query_surface(x, z).position.y

## Physics raycast against terrain collision in LOGICAL coordinates (both layers).
## Returns {hit, position (logical), normal, collider, source: smooth|block|other}.
func raycast(origin: Vector3, direction: Vector3, max_distance: float = 64.0) -> Dictionary:
	if not _usable:
		return {"hit": false, "position": Vector3.ZERO, "normal": Vector3.UP, "collider": null, "source": ""}
	var space := get_world_3d().direct_space_state
	if space == null or direction.is_zero_approx():
		return {"hit": false, "position": Vector3.ZERO, "normal": Vector3.UP, "collider": null, "source": ""}
	var w0 := logical_to_world(origin)
	var q := PhysicsRayQueryParameters3D.create(w0, w0 + direction.normalized() * max_distance, TERRAIN_LAYER_MASK)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return {"hit": false, "position": Vector3.ZERO, "normal": Vector3.UP, "collider": null, "source": ""}
	var collider = hit.get("collider")
	var source := "other"
	if collider == smooth_terrain:
		source = "smooth"
	elif collider == block_terrain:
		source = "block"
	return {
		"hit": true,
		"position": world_to_logical(hit.get("position", Vector3.ZERO)),
		"normal": hit.get("normal", Vector3.UP),
		"collider": collider,
		"source": source,
	}

# ---------------------------------------------------------------- persistence

## Serialized save of both layers. Snapshots the edit serial, calls
## save_modified_blocks() on both terrains, awaits the VoxelSaveCompletionTrackers with
## a frame bound, flushes streams, and only then clears the dirty state / emits
## edits_saved. Abort/timeout returns false, keeps edits dirty, emits save_failed.
## Edits made while the save is running stay dirty (never lost). Concurrent calls wait
## for the save in progress, then run their own save. Await it:
##   var ok: bool = await ground.save_edits()
func save_edits(timeout_frames: int = 1800) -> bool:
	if not _usable or smooth_terrain == null or block_terrain == null:
		return false
	while _saving:
		await get_tree().process_frame
	_saving = true
	var serial_at_start := _edit_serial
	var trackers: Array[VoxelSaveCompletionTracker] = []
	var st := smooth_terrain.save_modified_blocks()
	if st != null:
		trackers.append(st)
	var bt := block_terrain.save_modified_blocks()
	if bt != null:
		trackers.append(bt)
	var frames := 0
	if timeout_frames > 0:
		# Yield at least one process frame so the save is a real async gate: concurrent
		# calls serialize and edits made while saving are visible as newer serials.
		await get_tree().process_frame
		frames = 1
	while frames < maxi(0, timeout_frames):
		var all_done := true
		for t in trackers:
			if not t.is_complete() and not t.is_aborted():
				all_done = false
				break
		if all_done:
			break
		await get_tree().process_frame
		frames += 1
	var ok := true
	var aborted := false
	for t in trackers:
		if t.is_aborted():
			aborted = true
			ok = false
		elif not t.is_complete():
			ok = false
	if not ok:
		_last_save_error = "aborted" if aborted else "timeout"
		_saving = false
		save_failed.emit(_last_save_error)
		return false
	var smooth_stream := smooth_terrain.get_stream()
	if smooth_stream != null:
		smooth_stream.flush()
	var block_stream := block_terrain.get_stream()
	if block_stream != null:
		block_stream.flush()
	if serial_at_start > _last_saved_serial:
		_last_saved_serial = serial_at_start
	if _edit_serial == serial_at_start:
		_last_save_error = ""
	else:
		_last_save_error = ""
	_saving = false
	edits_saved.emit()
	return true

func is_saving() -> bool:
	return _saving

## Resource used by the smooth layer's VoxelStreamSQLite.
func smooth_stream() -> VoxelStreamSQLite:
	if smooth_terrain == null:
		return null
	return smooth_terrain.get_stream() as VoxelStreamSQLite

func block_stream() -> VoxelStreamSQLite:
	if block_terrain == null:
		return null
	return block_terrain.get_stream() as VoxelStreamSQLite

## True when edits happened since the last successful complete save (including edits
## made while a save was running).
func has_unsaved_edits() -> bool:
	return _edit_serial > _last_saved_serial
