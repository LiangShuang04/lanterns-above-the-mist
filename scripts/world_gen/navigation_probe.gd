class_name WorldGenNavigationProbe
## Evidence probes for the world milestone: dual smooth SDF (VoxelLodTerrain) + sparse
## blocky (VoxelTerrain) ground, against the REAL core API in scripts/world_gen/ground.gd
## (configure/world_seed/slot, query_surface/query_height, dig/raise/place_block/
## remove_block/block_at, raycast, is_ready_at, awaited save_edits). Shared by
## tests/test_world_gen_*.gd and tools/world_gen_*.gd. Read-only toward the game and
## other teams: it instantiates its own nodes and duck-types nothing it can type.
## Exit codes used by the callers: 0 all checks ran and passed, 1 a check failed,
## 2 blocked (core files missing; checks printed as NOT RUN).

const CORE_GROUND := "res://scripts/world_gen/ground.gd"
const CORE_PROTOTYPE := "res://scenes/world_gen/prototype.tscn"

const VOXEL_CLASSES := [
	"VoxelTerrain", "VoxelLodTerrain", "VoxelViewer", "VoxelInstancer",
	"VoxelAStarGrid3D", "VoxelAStarGrid3DTask",
	"VoxelMesherTransvoxel", "VoxelMesherBlocky", "VoxelBlockyLibrary", "VoxelBlockyTypeLibrary",
	"VoxelStreamSQLite", "VoxelGeneratorNoise2D", "VoxelGeneratorGraph", "VoxelTool",
	"ZN_FastNoiseLite", "FastNoise2",
]

## The real ground API (scripts/world_gen/ground.gd), checked member by member.
const GROUND_API := [
	"configure", "height_at", "normal_at", "is_ready_at", "dig", "raise",
	"place_block", "remove_block", "block_at", "query_surface", "query_height",
	"raycast", "save_edits", "smooth_db_path", "blocks_db_path", "block_ids",
	"follow_target", "set_viewer_position", "smooth_tool", "block_tool",
]

static func core_files() -> Dictionary:
	return {
		"ground": ResourceLoader.exists(CORE_GROUND),
		"prototype": ResourceLoader.exists(CORE_PROTOTYPE),
	}

static func core_ready() -> bool:
	var f := core_files()
	return bool(f.ground) and bool(f.prototype)

static func voxel_classes() -> Dictionary:
	var report := voxel_class_report()
	var out := {}
	for c in VOXEL_CLASSES:
		out[c] = bool(report.get(c, false))
	return out

static func voxel_class_report() -> Dictionary:
	var out := {}
	for c in VOXEL_CLASSES:
		out[c] = ClassDB.class_exists(c)
	return out

## Full registered API of a class (inheritance, methods with argument types, properties,
## signals) — the audit tool for "does this dynamic API actually exist".
static func class_api_report(target_class: String) -> Dictionary:
	if not ClassDB.class_exists(target_class):
		return {"exists": false}
	var methods: Array = []
	for m in ClassDB.class_get_method_list(target_class, true):
		var args: Array = []
		for a in m.get("args", []):
			args.append("%s:%s" % [a.get("name", ""), a.get("type", 0)])
		methods.append({"name": m.get("name", ""), "args": args})
	var props: Array = []
	for p in ClassDB.class_get_property_list(target_class, true):
		props.append({"name": p.get("name", ""), "type": p.get("type", 0)})
	var signals: Array = []
	for s in ClassDB.class_get_signal_list(target_class, true):
		signals.append(String(s.get("name", "")))
	return {
		"exists": true,
		"parent": ClassDB.get_parent_class(target_class),
		"is_refcounted": ClassDB.is_parent_class(target_class, "RefCounted"),
		"methods": methods,
		"properties": props,
		"signals": signals,
	}

static func find_ground_node(scene: Node) -> Node:
	if scene == null:
		return null
	if scene.has_method("height_at"):
		return scene
	var ground := scene.get_node_or_null("Ground")
	if ground != null and ground.has_method("height_at"):
		return ground
	for c in scene.find_children("*", "Node", true, false):
		if c.has_method("height_at"):
			return c
	return null

static func api_gaps(ground: Node) -> Array:
	var out: Array = []
	if ground == null:
		return ["ground node missing"]
	for m in GROUND_API:
		if not ground.has_method(m):
			out.append(m)
	return out

## A fresh ground on its own host, configured BEFORE _ready (the core contract).
static func make_ground(host: Node, seed_value: int, slot: String) -> Node:
	if not ResourceLoader.exists(CORE_GROUND):
		return null
	var script: Script = load(CORE_GROUND)
	var ground: Node = script.new()
	ground.call("configure", seed_value, slot)
	host.add_child(ground)
	return ground

## Waits (bounded) until is_ready_at(at) is true, reporting when readiness started and
## the wall time, so collision readiness is told apart from data readiness.
static func await_ready(tree: SceneTree, ground: Node, at: Vector3, max_frames := 1800) -> Dictionary:
	var started := Time.get_ticks_usec()
	var frames := 0
	var ready_at_start := bool(ground.call("is_ready_at", at)) if ground.has_method("is_ready_at") else false
	while frames < max_frames:
		await tree.process_frame
		frames += 1
		if ground.has_method("is_ready_at") and bool(ground.call("is_ready_at", at)):
			return {
				"ready": true,
				"frames": frames,
				"ms": (Time.get_ticks_usec() - started) / 1000.0,
				"ready_at_start": ready_at_start,
			}
	return {"ready": false, "frames": frames, "ms": (Time.get_ticks_usec() - started) / 1000.0, "ready_at_start": ready_at_start}

## One vertical column of the world, sampled volumetrically: rays keep going below every
## hit, so caves, tunnel floors and multi-level building interiors all appear (a single
## top-down heightfield hit cannot represent them). Returns the list of surfaces,
## topmost first: {position, normal, up}.
static func sample_column(space: PhysicsDirectSpaceState3D, x: float, z: float, y_top: float, y_bottom: float, max_levels := 6, exclude: Array = []) -> Array:
	var out: Array = []
	var from := y_top
	for level in max_levels:
		if from <= y_bottom:
			break
		var query := PhysicsRayQueryParameters3D.create(Vector3(x, from, z), Vector3(x, y_bottom, z))
		query.exclude = exclude
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			break
		var p: Vector3 = hit.position
		var n: Vector3 = hit.normal
		out.append({"position": p, "normal": n, "up": n.y > 0.5})
		from = p.y - 0.05
	return out

## Recast source faces over any collision (both voxel layers, buildings, Terrain3D):
## floor quads at every up-facing surface level, ceiling quads at down-facing surfaces,
## and wall ribbons sampled RELATIVE to each floor level (foot +0.5, head +1.7), so the
## sampling stays correct where the terrain is not at y=0. Holes stay holes (no quad).
static func surface_faces_volumetric(space: PhysicsDirectSpaceState3D, rect: Rect2, step: float, y_top: float, y_bottom: float, exclude: Array = [], max_levels := 6) -> Dictionary:
	var faces := PackedVector3Array()
	var wall_faces := PackedVector3Array()
	var floor_hits := 0
	var ceiling_hits := 0
	var wall_hits := 0
	var misses := 0
	var x := rect.position.x
	while x < rect.end.x - 0.001:
		var z := rect.position.y
		while z < rect.end.y - 0.001:
			var column := sample_column(space, x + step * 0.5, z + step * 0.5, y_top, y_bottom, max_levels, exclude)
			if column.is_empty():
				misses += 1
			for surface in column:
				var p: Vector3 = surface.position
				if bool(surface.up):
					floor_hits += 1
					_append_quad(faces, x, p.y, z, step)
					for dir in [Vector3.RIGHT, Vector3.FORWARD]:
						for height in [0.5, 1.7]:
							var side := PhysicsRayQueryParameters3D.create(Vector3(x + step * 0.5, p.y + height, z + step * 0.5), Vector3(x + step * 0.5, p.y + height, z + step * 0.5) + dir * step)
							side.exclude = exclude
							var wall := space.intersect_ray(side)
							if not wall.is_empty():
								wall_hits += 1
								_append_ribbon(wall_faces, wall.position, p.y)
				else:
					ceiling_hits += 1
					_append_quad(faces, x, p.y, z, step)
			z += step
		x += step
	return {"faces": faces, "wall_faces": wall_faces, "floor_hits": floor_hits, "ceiling_hits": ceiling_hits, "wall_hits": wall_hits, "misses": misses}

static func _append_quad(faces: PackedVector3Array, x: float, y: float, z: float, step: float) -> void:
	var quad := PackedVector3Array()
	for offset in [Vector2(0, 0), Vector2(step, 0), Vector2(step, step), Vector2(0, step)]:
		quad.append(Vector3(x + offset.x, y, z + offset.y))
	faces.append(quad[0])
	faces.append(quad[1])
	faces.append(quad[2])
	faces.append(quad[0])
	faces.append(quad[2])
	faces.append(quad[3])

static func _append_ribbon(wall_faces: PackedVector3Array, hit: Vector3, floor_y: float) -> void:
	var side := Vector3(0.05, 0, 0)
	var lo := floor_y
	var hi := maxf(floor_y + 2.5, hit.y)
	var a := Vector3(hit.x, lo, hit.z)
	var b := Vector3(hit.x, hi, hit.z)
	var c := a + side
	var d := b + side
	wall_faces.append(a)
	wall_faces.append(b)
	wall_faces.append(c)
	wall_faces.append(b)
	wall_faces.append(d)
	wall_faces.append(c)
	wall_faces.append(a)
	wall_faces.append(c)
	wall_faces.append(b)
	wall_faces.append(b)
	wall_faces.append(d)
	wall_faces.append(c)

## Bakes one Recast mesh from source faces and reports the bake cost.
static func bake_recast(faces: PackedVector3Array, cell_size := 0.25, agent_radius := 0.4, agent_height := 1.8, max_climb := 0.5, max_slope := 45.0) -> Dictionary:
	if faces.is_empty():
		return {"mesh": null, "bake_ms": 0.0, "polys": 0}
	var started := Time.get_ticks_usec()
	var mesh := NavigationMesh.new()
	mesh.cell_size = cell_size
	mesh.cell_height = cell_size
	mesh.agent_radius = agent_radius
	mesh.agent_height = agent_height
	mesh.agent_max_climb = max_climb
	mesh.agent_max_slope = max_slope
	mesh.region_min_size = 2
	var source := NavigationMeshSourceGeometryData3D.new()
	source.add_faces(faces, Transform3D.IDENTITY)
	NavigationServer3D.bake_from_source_geometry_data(mesh, source)
	var ms := (Time.get_ticks_usec() - started) / 1000.0
	return {"mesh": mesh, "bake_ms": ms, "polys": mesh.get_polygon_count()}

static func map_path(map: RID, from: Vector3, to: Vector3) -> Dictionary:
	var started := Time.get_ticks_usec()
	var path := NavigationServer3D.map_get_path(map, from, to, true)
	var ms := (Time.get_ticks_usec() - started) / 1000.0
	return {"found": not path.is_empty(), "path": path, "ms": ms}

## Route validation at agent-width spacing: every path point needs floor support and
## headroom, and every segment is resampled at segment_step with clearance rays on both
## sides and ahead at foot/head heights. Point checks alone miss a wall across a step.
static func validate_route(path: PackedVector3Array, space: PhysicsDirectSpaceState3D, agent_radius := 0.4, agent_height := 1.8, segment_step := 0.4, exclude: Array = []) -> Dictionary:
	var unsupported := 0
	var low_ceiling := 0
	var wall_blocks := 0
	var checked := 0
	var worst_support := 0.0
	for i in path.size():
		var p: Vector3 = path[i]
		checked += 1
		var down := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 1.0, p - Vector3.UP * 1.2, 0xFFFFFFFF, exclude)
		var floor_hit := space.intersect_ray(down)
		if floor_hit.is_empty():
			unsupported += 1
		else:
			worst_support = maxf(worst_support, absf(p.y - (floor_hit.position as Vector3).y))
		var up := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 0.2, p + Vector3.UP * agent_height, 0xFFFFFFFF, exclude)
		if not space.intersect_ray(up).is_empty():
			low_ceiling += 1
		if i + 1 < path.size():
			var nxt: Vector3 = path[i + 1]
			var seg := nxt - p
			var seg_len := seg.length()
			if seg_len < 0.001:
				continue
			var dir := seg / seg_len
			var flat := dir
			flat.y = 0.0
			if flat.length_squared() < 0.001:
				flat = Vector3.FORWARD
			flat = flat.normalized()
			var side := flat.cross(Vector3.UP)
			var samples := maxi(1, int(ceil(seg_len / segment_step)))
			for s in range(1, samples):
				var q := p.lerp(nxt, float(s) / float(samples))
				for height in [0.5, 1.2, minf(1.8, agent_height - 0.1)]:
					var ahead := PhysicsRayQueryParameters3D.create(q + Vector3.UP * height, q + Vector3.UP * height + dir * (segment_step * 1.2), 0xFFFFFFFF, exclude)
					if not space.intersect_ray(ahead).is_empty():
						wall_blocks += 1
					var left := PhysicsRayQueryParameters3D.create(q + Vector3.UP * height, q + Vector3.UP * height - side * agent_radius, 0xFFFFFFFF, exclude)
					var right := PhysicsRayQueryParameters3D.create(q + Vector3.UP * height, q + Vector3.UP * height + side * agent_radius, 0xFFFFFFFF, exclude)
					if not space.intersect_ray(left).is_empty() or not space.intersect_ray(right).is_empty():
						wall_blocks += 1
						break
	return {
		"checked": checked,
		"unsupported": unsupported,
		"low_ceiling": low_ceiling,
		"wall_blocks": wall_blocks,
		"worst_support": worst_support,
		"valid": unsupported == 0 and low_ceiling == 0 and wall_blocks == 0,
	}

## --- VoxelAStarGrid3D: RefCounted (NOT a Node — never add_child/queue_free it).
## The installed grid takes set_terrain(VoxelTerrain) + set_region(...); VoxelLodTerrain
## (the smooth SDF layer) is never a valid argument. Call shapes are verified at runtime
## against ClassDB (class_api_report) and the results reported, not assumed.

static func astar_make(terrain: Node) -> Object:
	if not ClassDB.class_exists("VoxelAStarGrid3D") or terrain == null:
		return null
	## set_terrain is bound to VoxelTerrain (MethodBindT<VoxelTerrain> in the binary);
	## VoxelLodTerrain — the smooth SDF layer — is never a valid argument (docs +
	## manager amendment), so it is reported, not passed.
	if str(terrain.get_class()) != "VoxelTerrain":
		return null
	var grid = ClassDB.instantiate("VoxelAStarGrid3D")
	if grid == null:
		return null
	grid.call("set_terrain", terrain)
	return grid

## Sets the search region (the installed grid takes set_region(box: AABB) and has
## get_region() — acceptance is read back from the grid, never assumed).
static func astar_set_region(grid: Object, from_cell: Vector3i, to_cell: Vector3i, padding := 8) -> String:
	var lo := Vector3i(mini(from_cell.x, to_cell.x) - padding, mini(from_cell.y, to_cell.y) - padding, mini(from_cell.z, to_cell.z) - padding)
	var hi := Vector3i(maxi(from_cell.x, to_cell.x) + padding, maxi(from_cell.y, to_cell.y) + padding, maxi(from_cell.z, to_cell.z) + padding)
	var box := AABB(Vector3(lo), Vector3(hi - lo + Vector3i.ONE))
	grid.call("set_region", box)
	var readback = grid.call("get_region")
	if readback is AABB:
		var rb: AABB = readback
		if rb.position == box.position and rb.size == box.size:
			return "AABB accepted (get_region readback matches)"
		return "AABB set but readback differs: %s" % str(rb)
	return "no AABB readback (got %s)" % type_string(typeof(readback))

## Sets a power-of-two aligned region box (voxel grids sometimes want aligned, uniform
## regions); acceptance is read back with get_region().
static func astar_set_region_aligned(grid: Object, aligned_lo: Vector3i, size: int) -> String:
	var box := AABB(Vector3(aligned_lo), Vector3(size, size, size))
	grid.call("set_region", box)
	var readback = grid.call("get_region")
	if readback is AABB:
		var rb: AABB = readback
		if rb.position == box.position and rb.size == box.size:
			return "aligned AABB at %s size %d" % [aligned_lo, size]
		return "aligned AABB set but readback differs: %s" % str(rb)
	return "no AABB readback (got %s)" % type_string(typeof(readback))

static func astar_find(grid: Object, from_cell: Vector3i, to_cell: Vector3i) -> Dictionary:
	if grid == null:
		return {"found": false, "cells": [], "ms": 0.0, "visited": 0, "result_type": "none", "error": "no grid"}
	var started := Time.get_ticks_usec()
	var result = grid.call("find_path", from_cell, to_cell)
	var ms := (Time.get_ticks_usec() - started) / 1000.0
	var cells: Array = []
	if result is Array or result is PackedVector3Array:
		cells = result
	var visited := 0
	if grid.has_method("debug_get_visited_positions"):
		var v = grid.call("debug_get_visited_positions")
		if v is Array or v is PackedVector3Array:
			visited = v.size()
	return {
		"found": not cells.is_empty(),
		"cells": cells,
		"ms": ms,
		"visited": visited,
		"result_type": type_string(typeof(result)),
		"error": "" if not cells.is_empty() else "find_path returned no path (result type %s)" % type_string(typeof(result)),
	}

static func cells_to_world(cells: Array, voxel_size: float, origin: Vector3) -> PackedVector3Array:
	var path := PackedVector3Array()
	for cell in cells:
		if cell is Vector3i:
			path.append(Vector3(cell) * voxel_size + origin + Vector3(0.5, 0.5, 0.5) * voxel_size)
	return path

## Engine-side memory and rendering counters. RSS is not readable from inside Godot:
## the tools print the pid so the manager can sample it with ps -p <pid> -o rss=.
static func memory_report() -> Dictionary:
	var out := {"pid": OS.get_process_id()}
	out["memory_static"] = Performance.get_monitor(Performance.MEMORY_STATIC)
	out["objects"] = Performance.get_monitor(Performance.OBJECT_COUNT)
	out["resources"] = Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	out["vram_bytes"] = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)
	return out

static func hardware_report() -> Dictionary:
	return {
		"os": OS.get_name(),
		"engine": "%s %s" % [Engine.get_version_info().string, ProjectSettings.get_setting("physics/3d/physics_engine")],
		"adapter": RenderingServer.get_video_adapter_name(),
		"vendor": RenderingServer.get_video_adapter_vendor(),
		"headless": DisplayServer.get_name() == "HeadlessDisplay",
	}

## float32 spacing (the single-precision risk) at the given magnitudes, in metres.
static func float32_spacing(magnitude: float) -> float:
	var e: float = floor(log(absf(magnitude)) / log(2.0))
	return pow(2.0, e - 23.0)

static func spacing_table() -> Array:
	var out: Array = []
	var kms: Array[float] = [10.0, 50.0, 200.0]
	for km in kms:
		var m := km * 1000.0
		out.append({"km": km, "spacing_m": float32_spacing(m), "int32_blocks_at_1m": float(2147483647.0) * 1.0 / m})
	return out

## A real beast from the enemies team's own scripts, configured like Spawner.make_enemy
## does (EliteAffixes.roll when present), against a caller-provided nav region (the
## prototype has no Enemies node and the core scene must not grow one).
static func make_beast(def: Dictionary, uid: String, at: Vector3, host: Node, player: CharacterBody3D, nav: Node) -> Node:
	if not ResourceLoader.exists("res://scripts/enemies/enemy.gd"):
		return null
	var id := str(def.get("id", ""))
	var script_path := "res://scripts/enemies/types/%s.gd" % id
	var script: Script = load(script_path) if ResourceLoader.exists(script_path) else load("res://scripts/enemies/enemy.gd")
	var entry: Dictionary = def
	var affixes_path := "res://scripts/enemies/elite_affixes.gd"
	if ResourceLoader.exists(affixes_path):
		var rolled = (load(affixes_path) as Script).call("roll", def, uid)
		if rolled is Dictionary:
			entry = rolled
	var enemy: Node = script.new()
	enemy.call("configure", entry, uid, player, nav)
	host.add_child(enemy)
	enemy.global_position = at
	if "home" in enemy:
		enemy.set("home", at)
	return enemy