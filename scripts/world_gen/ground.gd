extends Node3D
## Isolated dual-layer xianxia world:
##  - SmoothTerrain: VoxelLodTerrain + VoxelMesherTransvoxel + seeded VoxelGeneratorGraph
##    (endless analytic SDF hills, dig / raise edits).
##  - BlockTerrain: VoxelTerrain + VoxelMesherBlocky with an air-only default library
##    (sparse crisp 1 m blocks placed with place_block, removed with remove_block).
##  - Instancer: VoxelInstancer child of SmoothTerrain (grass and fern, requires the
##    CLIPBOX streaming system).
##  - One VoxelStreamSQLite database per layer under user://world_gen/<slot>_<layer>.sqlite.
##
## Configure world_seed / slot (or call configure()) before add_child/_ready.
## Logical world coordinates are the terrain's global coordinates: both terrain nodes sit
## at the origin (identity transform) and are never shifted, so an edit or block cell is
## always a stable world coordinate.

signal edits_saved

const STREAM_DIR := "user://world_gen"
const BLOCKS_PATH := "res://data/world_gen/blocks.json"
const TEX_DIR := "res://assets/polyhaven/textures"
const FOLIAGE := {
	"grass": "res://assets/polyhaven/models/grass_medium_01/grass_medium_01_1k.gltf",
	"fern": "res://assets/polyhaven/models/fern_02/fern_02_1k.gltf",
}
## Wide coordinates (INT64 X19_Y19_Z19_L7): 19 signed bits per axis -> about ±262144
## voxels/block cells (±262 km), LOD index 7 bits. Plenty for a 3 km traversal and far
## beyond; the earlier X16/L16 format only spans ±32768 and is deliberately not used.
const COORD_FORMAT := VoxelStreamSQLite.COORDINATE_FORMAT_INT64_X19_Y19_Z19_L7
const SMOOTH_VIEW_DISTANCE := 4
const SMOOTH_LOD_COUNT := 2
const BLOCKS_MAX_VIEW_DISTANCE := 96
const SMOOTH_VIEWER_DISTANCE := 96
const BLOCKS_VIEWER_DISTANCE := 40
const TERRAIN_LAYER_MASK := 1

var world_seed: int = 1337
var slot: String = "default"

var smooth_terrain: VoxelLodTerrain
var block_terrain: VoxelTerrain
var instancer: VoxelInstancer
var blocks: Array = []

var _smooth_viewer: VoxelViewer
var _blocks_viewer: VoxelViewer
var _follow: Node3D
var _follow_offset := Vector3(0, 1.5, 0)
var _big_noise := FastNoiseLite.new()
var _fine_noise := FastNoiseLite.new()
var _block_materials: Array[Material] = []
var _edits_dirty := false
var _building := false

func configure(p_seed: int, p_slot: String = "default") -> void:
	world_seed = p_seed
	slot = p_slot

func _ready() -> void:
	_build_noises()
	_ensure_stream_dir()
	_load_blocks()
	_build_smooth_terrain()
	_build_block_terrain()
	_build_instancer()
	_building = true

func _build_noises() -> void:
	_big_noise.seed = world_seed
	_big_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_big_noise.frequency = 0.006
	_big_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_big_noise.fractal_octaves = 4
	_big_noise.fractal_gain = 0.5
	_big_noise.fractal_lacunarity = 2.0
	_fine_noise.seed = world_seed + 101
	_fine_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_fine_noise.frequency = 0.035
	_fine_noise.fractal_octaves = 2

## Base surface height (metres) at logical world x, z. Same formula as the generator
## graph: big noise * 14 + 10 plus fine noise * 1.2. Does not include edits, caves or
## blocks (see query_surface / query_height / raycast for the real world).
func height_at(x: float, z: float) -> float:
	return _big_noise.get_noise_2d(x, z) * 14.0 + 10.0 + _fine_noise.get_noise_2d(x, z) * 1.2

## Analytic up-facing normal of the base surface at x, z (ignores edits and blocks).
func normal_at(x: float, z: float) -> Vector3:
	const E := 0.5
	var dx := (height_at(x + E, z) - height_at(x - E, z)) / (2.0 * E)
	var dz := (height_at(x, z + E) - height_at(x, z - E)) / (2.0 * E)
	return Vector3(-dx, 1.0, -dz).normalized()

func _make_generator() -> VoxelGeneratorGraph:
	var g := VoxelGeneratorGraph.new()
	var gf := VoxelGraphFunction.new()
	var x := gf.create_node(VoxelGraphFunction.NODE_INPUT_X, Vector2(0, 0))
	var z0 := gf.create_node(VoxelGraphFunction.NODE_INPUT_Z, Vector2(0, 80))
	var big := gf.create_node(VoxelGraphFunction.NODE_NOISE_2D, Vector2(180, 0))
	gf.set_node_param(big, 0, _big_noise)
	gf.add_connection(x, 0, big, 0)
	gf.add_connection(z0, 0, big, 1)
	var big_mul := gf.create_node(VoxelGraphFunction.NODE_MULTIPLY, Vector2(380, 0))
	gf.set_node_default_input(big_mul, 1, 14.0)
	gf.add_connection(big, 0, big_mul, 0)
	var base := gf.create_node(VoxelGraphFunction.NODE_ADD, Vector2(560, 0))
	gf.set_node_default_input(base, 1, 10.0)
	gf.add_connection(big_mul, 0, base, 0)
	var z1 := gf.create_node(VoxelGraphFunction.NODE_INPUT_Z, Vector2(0, 160))
	var fine := gf.create_node(VoxelGraphFunction.NODE_NOISE_2D, Vector2(180, 120))
	gf.set_node_param(fine, 0, _fine_noise)
	gf.add_connection(x, 0, fine, 0)
	gf.add_connection(z1, 0, fine, 1)
	var fine_mul := gf.create_node(VoxelGraphFunction.NODE_MULTIPLY, Vector2(380, 120))
	gf.set_node_default_input(fine_mul, 1, 1.2)
	gf.add_connection(fine, 0, fine_mul, 0)
	var height := gf.create_node(VoxelGraphFunction.NODE_ADD, Vector2(740, 40))
	gf.add_connection(base, 0, height, 0)
	gf.add_connection(fine_mul, 0, height, 1)
	var y := gf.create_node(VoxelGraphFunction.NODE_INPUT_Y, Vector2(740, 200))
	var plane := gf.create_node(VoxelGraphFunction.NODE_SDF_PLANE, Vector2(920, 60))
	gf.add_connection(y, 0, plane, 0)
	gf.add_connection(height, 0, plane, 1)
	var out := gf.create_node(VoxelGraphFunction.NODE_OUTPUT_SDF, Vector2(1100, 60))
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
	lod.collision_layer = TERRAIN_LAYER_MASK
	lod.collision_mask = 0
	lod.collision_margin = 0.0
	# The instancer only works with the clipbox streaming system (legacy octree blocks
	# LOD 0 whenever a VoxelInstancer is in the tree).
	lod.streaming_system = VoxelLodTerrain.STREAMING_SYSTEM_CLIPBOX
	lod.set_process_callback(VoxelLodTerrain.PROCESS_CALLBACK_PHYSICS)
	lod.material = _smooth_material()
	lod.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	lod.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(lod)
	smooth_terrain = lod
	_smooth_viewer = VoxelViewer.new()
	_smooth_viewer.name = "SmoothViewer"
	_smooth_viewer.view_distance = SMOOTH_VIEWER_DISTANCE
	_smooth_viewer.requires_visuals = true
	_smooth_viewer.requires_collisions = true
	_smooth_viewer.position = Vector3(0, height_at(0, 0) + 2.0, 0)
	add_child(_smooth_viewer)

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
	# Model index must equal the block id: pad missing ids with air.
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
	add_child(terrain)
	block_terrain = terrain
	_blocks_viewer = VoxelViewer.new()
	_blocks_viewer.name = "BlocksViewer"
	_blocks_viewer.view_distance = BLOCKS_VIEWER_DISTANCE
	_blocks_viewer.requires_visuals = true
	_blocks_viewer.requires_collisions = true
	_blocks_viewer.position = Vector3(0, height_at(0, 0) + 2.0, 0)
	add_child(_blocks_viewer)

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

## Make the viewers follow a node (the Player). Call before or after _ready.
func follow_target(node: Node3D, offset: Vector3 = Vector3(0, 1.5, 0)) -> void:
	_follow = node
	_follow_offset = offset
	_sync_viewers()

func set_viewer_position(pos: Vector3) -> void:
	_follow = null
	if _smooth_viewer:
		_smooth_viewer.global_position = pos
	if _blocks_viewer:
		_blocks_viewer.global_position = pos

func _sync_viewers() -> void:
	if _follow == null or not is_instance_valid(_follow):
		return
	var p := _follow.global_position + _follow_offset
	if _smooth_viewer:
		_smooth_viewer.global_position = p
	if _blocks_viewer:
		_blocks_viewer.global_position = p

func _process(_delta: float) -> void:
	_sync_viewers()

## True when the smooth layer has data and collision meshes around pos at LOD 0, the
## block layer has a loaded data block there, and a physics ray down from pos actually
## hits one of the two terrain nodes. (Generator availability alone is not enough.)
func is_ready_at(pos: Vector3) -> bool:
	if smooth_terrain == null or block_terrain == null:
		return false
	if not is_inside_tree():
		return false
	var cell := Vector3i(floor(pos.x), floor(pos.y), floor(pos.z))
	var area := AABB(cell - Vector3i(2, 2, 2), Vector3i(5, 5, 5))
	if not smooth_terrain.is_area_meshed(area, 0):
		return false
	var data_block := smooth_terrain.voxel_to_data_block_position(cell, 0)
	var info = smooth_terrain.debug_get_data_block_info(data_block, 0)
	if info == null or (info is Dictionary and info.is_empty()):
		return false
	var block_data := block_terrain.voxel_to_data_block(cell)
	if not block_terrain.has_data_block(block_data):
		return false
	var q := PhysicsRayQueryParameters3D.create(
		pos + Vector3(0, 12, 0), pos - Vector3(0, 40, 0), TERRAIN_LAYER_MASK)
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	q.collide_with_areas = false
	# A ray from above can hit the player or another body first; skip those and keep
	# going down until one of the two terrain nodes is hit.
	for attempt in range(4):
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			return false
		var collider = hit.get("collider")
		if collider == smooth_terrain or collider == block_terrain:
			return true
		q.from = (hit.get("position", pos) as Vector3) - Vector3(0, 0.05, 0)
		if q.from.y <= pos.y - 40.0:
			return false
	return false

## Voxel tool for the smooth layer (VoxelToolLodTerrain). Editing is LOD 0 only.
func smooth_tool() -> VoxelTool:
	if smooth_terrain == null:
		return null
	return smooth_terrain.get_voxel_tool()

## Voxel tool for the block layer (VoxelToolTerrain, 1 m cells).
func block_tool() -> VoxelTool:
	if block_terrain == null:
		return null
	return block_terrain.get_voxel_tool()

func _sphere_box(center: Vector3, radius: float) -> AABB:
	var lo := Vector3i(floori(center.x - radius) - 1, floori(center.y - radius) - 1, floori(center.z - radius) - 1)
	var hi := Vector3i(ceili(center.x + radius) + 1, ceili(center.y + radius) + 1, ceili(center.z + radius) + 1)
	return AABB(lo, hi - lo)

## Carve a sphere out of the smooth terrain (SDF subtract). LOD 0 only: returns false
## when the area is not loaded/editable there.
func dig(pos: Vector3, radius: float = 2.0) -> bool:
	var tool := smooth_tool()
	if tool == null or radius <= 0.0:
		return false
	if not tool.is_area_editable(_sphere_box(pos, radius)):
		return false
	tool.mode = VoxelTool.MODE_REMOVE
	tool.do_sphere(pos, radius)
	_edits_dirty = true
	return true

## Add a sphere of smooth terrain (SDF union). LOD 0 only.
func raise(pos: Vector3, radius: float = 2.0) -> bool:
	var tool := smooth_tool()
	if tool == null or radius <= 0.0:
		return false
	if not tool.is_area_editable(_sphere_box(pos, radius)):
		return false
	tool.mode = VoxelTool.MODE_ADD
	tool.do_sphere(pos, radius)
	_edits_dirty = true
	return true

## Put a crisp 1 m block in cell (logical world cell coordinates). id must be a
## non-zero block id from data/world_gen/blocks.json. Returns false if the cell's
## block data is not loaded or the id is unknown.
func place_block(cell: Vector3i, id: int) -> bool:
	var tool := block_tool()
	if tool == null or id <= 0:
		return false
	if _block_def(id).is_empty():
		return false
	if not tool.is_area_editable(AABB(cell, Vector3i(1, 1, 1))):
		return false
	tool.mode = VoxelTool.MODE_SET
	tool.set_voxel(cell, id)
	_edits_dirty = true
	return true

## Remove the block in cell and return its previous id (0 = air / none, or -1 when the
## cell is not loaded).
func remove_block(cell: Vector3i) -> int:
	var tool := block_tool()
	if tool == null:
		return -1
	if not tool.is_area_editable(AABB(cell, Vector3i(1, 1, 1))):
		return -1
	var prev := tool.get_voxel(cell)
	if prev != 0:
		tool.mode = VoxelTool.MODE_SET
		tool.set_voxel(cell, 0)
		_edits_dirty = true
	return prev

## Block id at cell (0 = air, -1 = not loaded).
func block_at(cell: Vector3i) -> int:
	var tool := block_tool()
	if tool == null:
		return -1
	if not tool.is_area_editable(AABB(cell, Vector3i(1, 1, 1))):
		return -1
	return tool.get_voxel(cell)

## Actual top of the world at x, z when the smooth layer is loaded there, including
## edits and build roofs: casts voxel rays down through both layers and takes the
## highest hit. Falls back to height_at when nothing is loaded/intersected.
func query_surface(x: float, z: float) -> Dictionary:
	var top := -INF
	var out := {"found": false, "position": Vector3(x, height_at(x, z), z), "normal": Vector3.UP, "source": "base"}
	var st := smooth_tool()
	if st != null:
		if st.has_method("set_raycast_binary_search_iterations"):
			st.set_raycast_binary_search_iterations(8)
		var r = st.raycast(Vector3(x, 127.0, z), Vector3.DOWN, 200.0, 1)
		if r != null:
			# VoxelToolLodTerrain reports the last solid voxel in .position; .distance is
			# the interpolated distance along the ray to the surface.
			var rp := Vector3(x, 127.0 - float(r.distance), z)
			top = rp.y
			out = {"found": true, "position": rp, "normal": r.normal, "source": "smooth"}
	# Build roofs: scan the loaded block column from well above the smooth surface down.
	var bt := block_tool()
	if bt != null and out.found:
		var cx := floori(x)
		var cz := floori(z)
		var top_cell := floori(top) + 24
		var bottom_cell := floori(top) - 2
		for cy in range(top_cell, bottom_cell - 1, -1):
			var cell := Vector3i(cx, cy, cz)
			if not bt.is_area_editable(AABB(cell, Vector3i(1, 1, 1))):
				continue
			if bt.get_voxel(cell) != 0:
				var pos := Vector3(x, float(cy) + 1.0, z)
				out = {"found": true, "position": pos, "normal": Vector3.UP, "source": "block"}
				break
	return out

## Actual surface height at x, z (see query_surface).
func query_height(x: float, z: float) -> float:
	var s := query_surface(x, z)
	return s.position.y

## Physics raycast against terrain collision (both voxel layers). Returns
## {hit: bool, position, normal, collider, source}. source is "smooth" or "block"
## (or "other" for a collider that is neither voxel terrain node).
func raycast(origin: Vector3, direction: Vector3, max_distance: float = 64.0) -> Dictionary:
	var space := get_world_3d().direct_space_state
	if space == null or direction.is_zero_approx():
		return {"hit": false, "position": Vector3.ZERO, "normal": Vector3.UP, "collider": null, "source": ""}
	var q := PhysicsRayQueryParameters3D.create(origin, origin + direction.normalized() * max_distance, TERRAIN_LAYER_MASK)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return {"hit": false, "position": Vector3.ZERO, "normal": Vector3.UP, "collider": null, "source": ""}
	var collider = hit.get("collider")
	var source := "other"
	if collider == smooth_terrain:
		source = "smooth"
	elif collider == block_terrain:
		source = "block"
	return {"hit": true, "position": hit.get("position", Vector3.ZERO), "normal": hit.get("normal", Vector3.UP), "collider": collider, "source": source}

## Flush edits of both layers to their SQLite streams and wait until the
## VoxelSaveCompletionTrackers report completion (or abort / timeout). Await it:
##   var ok = await ground.save_edits()
## Safe before a scene reload. Returns true when both trackers completed.
func save_edits(timeout_frames: int = 1800) -> bool:
	if smooth_terrain == null or block_terrain == null:
		return false
	var trackers: Array[VoxelSaveCompletionTracker] = []
	var st := smooth_terrain.save_modified_blocks()
	if st != null:
		trackers.append(st)
	var bt := block_terrain.save_modified_blocks()
	if bt != null:
		trackers.append(bt)
	var frames := 0
	while frames < timeout_frames:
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
	for t in trackers:
		if t.is_aborted() or not t.is_complete():
			ok = false
	var smooth_stream := smooth_terrain.get_stream()
	if smooth_stream != null:
		smooth_stream.flush()
	var block_stream := block_terrain.get_stream()
	if block_stream != null:
		block_stream.flush()
	_edits_dirty = false
	edits_saved.emit()
	return ok

## Resource used by the smooth layer's VoxelStreamSQLite.
func smooth_stream() -> VoxelStreamSQLite:
	return smooth_terrain.get_stream() as VoxelStreamSQLite

func block_stream() -> VoxelStreamSQLite:
	return block_terrain.get_stream() as VoxelStreamSQLite

func has_unsaved_edits() -> bool:
	return _edits_dirty
