class_name EnemyNavigation
extends NavigationRegion3D
## One Recast bake for the whole arena. Terrain is sampled at 2 m; ruin collision
## boxes are supplied explicitly, without parsing decorative meshes or foliage.
var bake_ms := 0.0
var ready_for_paths := false

func build(terrain: Terrain3D, ruins: Node3D, rects: Array[Rect2]) -> void:
	var started := Time.get_ticks_usec()
	var mesh := NavigationMesh.new()
	mesh.cell_size = 0.25
	mesh.cell_height = 0.25
	mesh.agent_radius = 0.5
	mesh.agent_height = 2.5
	mesh.agent_max_climb = 0.5
	mesh.agent_max_slope = 45
	mesh.region_min_size = 2
	var source := NavigationMeshSourceGeometryData3D.new()
	var faces := PackedVector3Array()
	for x in range(-59, 59, 2):
		for z in range(-59, 59, 2):
			var corners: Array[Vector3] = []
			for offset in [Vector2(0, 0), Vector2(2, 0), Vector2(2, 2), Vector2(0, 2)]:
				var p := Vector3(x + offset.x, 0, z + offset.y)
				p.y = terrain.data.get_height(p)
				corners.append(p)
			for i in [0, 1, 2, 0, 2, 3]:
				faces.append(corners[i])
	source.add_faces(faces, Transform3D.IDENTITY)
	for ruin in ruins.get_children():
		var collision := ruin.get_node("CollisionShape3D") as CollisionShape3D
		var half := (collision.shape as BoxShape3D).size * 0.5
		var box_faces := PackedVector3Array()
		var corners: Array[Vector3] = []
		for y in [-1, 1]:
			for z in [-1, 1]:
				for x in [-1, 1]:
					corners.append(Vector3(x, y, z) * half)
		for i in [4, 5, 7, 4, 7, 6, 0, 2, 3, 0, 3, 1, 0, 1, 5, 0, 5, 4, 2, 6, 7, 2, 7, 3, 0, 4, 6, 0, 6, 2, 1, 3, 7, 1, 7, 5]:
			box_faces.append(corners[i])
		source.add_faces(box_faces, collision.global_transform)
	for rect in rects:
		# Cut all vertical levels too: enemies must not route over a low ruin roof.
		var r := rect.grow(0.15)
		source.add_projected_obstruction(PackedVector3Array([
			Vector3(r.position.x, 0, r.position.y), Vector3(r.end.x, 0, r.position.y),
			Vector3(r.end.x, 0, r.end.y), Vector3(r.position.x, 0, r.end.y)]), -10, 30, false)
	NavigationServer3D.bake_from_source_geometry_data(mesh, source)
	navigation_mesh = mesh
	bake_ms = (Time.get_ticks_usec() - started) / 1000.0
	print("Enemy navigation: %.2f ms, %d polygons" % [bake_ms, mesh.get_polygon_count()])
	# Region changes become queryable after the navigation server's next sync.
	await get_tree().physics_frame
	await get_tree().physics_frame
	ready_for_paths = true

func route(start: Vector3, finish: Vector3) -> PackedVector3Array:
	if not ready_for_paths:
		return PackedVector3Array()
	return NavigationServer3D.map_get_path(get_navigation_map(), start, finish, true)

# Shared per-physics-frame budgets bound background bursts. Attack impact rays
# bypass these queues: a wall or dodge must still be checked at the actual blow.
var budget_frame := -1
var path_queries := 0
var sight_queries := 0

func refresh_budgets() -> void:
	var frame := Engine.get_physics_frames()
	if frame != budget_frame:
		budget_frame = frame
		path_queries = 0
		sight_queries = 0

func allow_path_query() -> bool:
	refresh_budgets()
	if path_queries >= 2:
		return false
	path_queries += 1
	return true

func allow_sight_query() -> bool:
	refresh_budgets()
	if sight_queries >= 3:
		return false
	sight_queries += 1
	return true
