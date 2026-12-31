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
const GENERATOR_ID := "world_gen_graph_v2_ridges"
const FOLIAGE := {
	"grass": "res://assets/polyhaven/models/grass_medium_01/grass_medium_01_1k.gltf",
	"fern": "res://assets/polyhaven/models/fern_02/fern_02_1k.gltf",
}
## Wide coordinates (INT64 X19_Y19_Z19_L7): 19 signed bits per axis -> about ±262144
## logical voxels/block cells, LOD index 7 bits. Deliberately not the X16/L16 format.
const COORD_FORMAT := VoxelStreamSQLite.COORDINATE_FORMAT_INT64_X19_Y19_Z19_L7
const SMOOTH_VIEW_DISTANCE := 4
const SMOOTH_LOD_COUNT := 3
const BLOCKS_MAX_VIEW_DISTANCE := 96
const SMOOTH_VIEWER_DISTANCE := 160
const BLOCKS_VIEWER_DISTANCE := 40
const TERRAIN_LAYER_MASK := 1
## Base height terms (metres); the generator graph uses identical constants/noises.
const MACRO_FREQ := 0.0025
const MACRO_AMP := 28.0
const BIG_FREQ := 0.007
const BIG_AMP := 10.0
const FINE_FREQ := 0.035
const FINE_AMP := 1.0
const HEIGHT_OFFSET := 20.0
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
var _block_materials: Array[Material] = []
var _edit_serial := 0
var _last_saved_serial := 0
var _saving := false
var _pending_smooth: Array = []
var _usable := true
var _data_error := ""
var _last_save_error := ""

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
	_build_block_terrain()
	_build_instancer()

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

## Analytic base surface height (metres) at logical x, z. Same formula as the generator
## graph. Ignores edits, caves and blocks (migration reference only).
func base_height_at(x: float, z: float) -> float:
	return HEIGHT_OFFSET + _macro_noise.get_noise_2d(x, z) * MACRO_AMP \
		+ _big_noise.get_noise_2d(x, z) * BIG_AMP + _fine_noise.get_noise_2d(x, z) * FINE_AMP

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

func _make_generator() -> VoxelGeneratorGraph:
	var g := VoxelGeneratorGraph.new()
	var gf := VoxelGraphFunction.new()
	var x := gf.create_node(VoxelGraphFunction.NODE_INPUT_X, Vector2(0, 0))
	var z := gf.create_node(VoxelGraphFunction.NODE_INPUT_Z, Vector2(0, 80))
	var macro := gf.create_node(VoxelGraphFunction.NODE_NOISE_2D, Vector2(180, -60))
	gf.set_node_param(macro, 0, _macro_noise)
	gf.add_connection(x, 0, macro, 0)
	gf.add_connection(z, 0, macro, 1)
	var macro_mul := gf.create_node(VoxelGraphFunction.NODE_MULTIPLY, Vector2(360, -60))
	gf.set_node_default_input(macro_mul, 1, MACRO_AMP)
	gf.add_connection(macro, 0, macro_mul, 0)
	var big := gf.create_node(VoxelGraphFunction.NODE_NOISE_2D, Vector2(180, 20))
	gf.set_node_param(big, 0, _big_noise)
	gf.add_connection(x, 0, big, 0)
	gf.add_connection(z, 0, big, 1)
	var big_mul := gf.create_node(VoxelGraphFunction.NODE_MULTIPLY, Vector2(360, 20))
	gf.set_node_default_input(big_mul, 1, BIG_AMP)
	gf.add_connection(big, 0, big_mul, 0)
	var sm := gf.create_node(VoxelGraphFunction.NODE_ADD, Vector2(540, -20))
	gf.add_connection(macro_mul, 0, sm, 0)
	gf.add_connection(big_mul, 0, sm, 1)
	var base := gf.create_node(VoxelGraphFunction.NODE_ADD, Vector2(700, -20))
	gf.set_node_default_input(base, 1, HEIGHT_OFFSET)
	gf.add_connection(sm, 0, base, 0)
	var fine := gf.create_node(VoxelGraphFunction.NODE_NOISE_2D, Vector2(180, 110))
	gf.set_node_param(fine, 0, _fine_noise)
	gf.add_connection(x, 0, fine, 0)
	gf.add_connection(z, 0, fine, 1)
	var fine_mul := gf.create_node(VoxelGraphFunction.NODE_MULTIPLY, Vector2(360, 110))
	gf.set_node_default_input(fine_mul, 1, FINE_AMP)
	gf.add_connection(fine, 0, fine_mul, 0)
	var height := gf.create_node(VoxelGraphFunction.NODE_ADD, Vector2(860, 20))
	gf.add_connection(base, 0, height, 0)
	gf.add_connection(fine_mul, 0, height, 1)
	var y := gf.create_node(VoxelGraphFunction.NODE_INPUT_Y, Vector2(860, 180))
	var plane := gf.create_node(VoxelGraphFunction.NODE_SDF_PLANE, Vector2(1040, 40))
	gf.add_connection(y, 0, plane, 0)
	gf.add_connection(height, 0, plane, 1)
	var out := gf.create_node(VoxelGraphFunction.NODE_OUTPUT_SDF, Vector2(1200, 40))
	gf.add_connection(plane, 0, out, 0)
	g.graph_data = gf.graph_data
	var result: Dictionary = g.compile()
	if not result.get("success", false):
		push_error("world_gen: VoxelGeneratorGraph compile failed: %s" % str(result))
	return g

func _ensure_stream_dir() -> void:
	var abs_dir := ProjectSettings.globalize_path(STREAM_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)

func _safe_slot() -> String:
	var out := ""
	for ch in slot:
		if ch.is_valid_identifier() or ch.is_valid_int() or ch == "_" or ch == "-":
			out += ch
		else:
			out += "_"
	return out if out != "" else "default"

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
	var mat := StandardMaterial3D.new()
	mat.roughness = 0.95
	mat.metallic = 0.0
	var slug := "forrest_ground_01"
	var alb := "%s/%s/%s_diff_1k.jpg" % [TEX_DIR, slug, slug]
	var nrm := "%s/%s/%s_nor_gl_1k.jpg" % [TEX_DIR, slug, slug]
	if ResourceLoader.exists(alb):
		mat.albedo_texture = load(alb)
		mat.albedo_color = Color(0.88, 0.92, 0.84)
		mat.uv1_triplanar = true
		mat.uv1_scale = Vector3(0.16, 0.16, 0.16)
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		if ResourceLoader.exists(nrm):
			mat.normal_enabled = true
			mat.normal_texture = load(nrm)
			mat.normal_scale = 0.8
	else:
		mat.albedo_color = Color(0.5, 0.47, 0.36)
	return mat

func _terrain_pos() -> Vector3:
	return -Vector3(origin_shift)

func _build_smooth_terrain() -> void:
	var lod := VoxelLodTerrain.new()
	lod.name = "SmoothTerrain"
	lod.generator = _make_generator()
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
	for spec in [["grass", 0.16, 0.6, 1.3, 0.0, 32.0], ["fern", 0.07, 0.5, 1.1, 0.0, 30.0]]:
		var key: String = spec[0]
		if not ResourceLoader.exists(FOLIAGE[key]):
			continue
		var mesh := _foliage_mesh(FOLIAGE[key])
		if mesh == null:
			continue
		var item := VoxelInstanceLibraryMultiMeshItem.new()
		item.resource_name = key
		item.mesh = mesh
		item.collision_distance = 0.0
		item.set_cast_shadows_setting(RenderingServer.SHADOW_CASTING_SETTING_OFF)
		var gen := VoxelInstanceGenerator.new()
		gen.emit_mode = VoxelInstanceGenerator.EMIT_FROM_FACES
		gen.density = spec[1]
		gen.min_scale = spec[2]
		gen.max_scale = spec[3]
		gen.min_slope_degrees = spec[4]
		gen.max_slope_degrees = spec[5]
		gen.random_rotation = true
		gen.noise = _big_noise
		gen.noise_dimension = VoxelInstanceGenerator.DIMENSION_2D
		gen.noise_threshold = 0.05
		gen.noise_falloff = 0.1
		item.generator = gen
		lib.add_item(id, item)
		id += 1
	inst.library = lib
	smooth_terrain.add_child(inst)
	instancer = inst

func _foliage_mesh(path: String) -> Mesh:
	var packed: PackedScene = load(path)
	if packed == null:
		return null
	var scene := packed.instantiate()
	var mesh: Mesh = null
	if scene is MeshInstance3D:
		mesh = (scene as MeshInstance3D).mesh
	else:
		for c in scene.find_children("*", "MeshInstance3D", true, false):
			var mi := c as MeshInstance3D
			if mi and mi.mesh:
				mesh = mi.mesh
				break
	scene.free()
	return mesh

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
	var tool := smooth_terrain.get_voxel_tool()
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
	var tool := smooth_terrain.get_voxel_tool()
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
	var tool := smooth_terrain.get_voxel_tool()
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
