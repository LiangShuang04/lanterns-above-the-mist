class_name ArcDischarge
extends RefCounted
## Overvolt (chain arc) and Discharge (kill ring) shock effects: damage plus a short
## blue-white ImmediateMesh flash that is gone in 0.25 s. Never shakes the camera.

const VISUAL_TIME := 0.25

## Hits the nearest `targets` living enemies within `radius` of the player.
static func chain(world: Node3D, from_pos: Vector3, targets: int, radius: float, damage: float) -> Array:
	if world == null or not is_instance_valid(world) or not world.is_inside_tree():
		return []
	var tree := world.get_tree()
	if tree == null:
		return []
	var player := world.get_node_or_null("Player") as Node3D
	var center := player.global_position if player else from_pos
	var origin := player.global_position if player else from_pos
	var candidates: Array = []
	for e in tree.get_nodes_in_group("enemy"):
		if not is_instance_valid(e) or not (e is Node3D):
			continue
		var hp: Variant = e.get("health")
		if hp == null or float(hp) <= 0.0:
			continue
		var pos: Vector3 = (e as Node3D).global_position
		var d := Vector2(pos.x - center.x, pos.z - center.z).length()
		if d > radius:
			continue
		candidates.append([d, e])
	candidates.sort_custom(func(a, b): return a[0] < b[0])
	var hit: Array = []
	for i in mini(maxi(0, targets), candidates.size()):
		var e: Variant = candidates[i][1]
		if not is_instance_valid(e):
			continue
		var target_pos: Vector3 = (e as Node3D).global_position + Vector3.UP * 1.0
		if e.has_method("take_hit"):
			e.call("take_hit", damage, origin)
		hit.append(e)
		_draw_arc(world, from_pos, target_pos)
	return hit

## Hits every living enemy within `radius` of `at`.
static func ring(world: Node3D, at: Vector3, radius: float, damage: float) -> Array:
	if world == null or not is_instance_valid(world) or not world.is_inside_tree():
		return []
	var tree := world.get_tree()
	if tree == null:
		return []
	var hit: Array = []
	for e in tree.get_nodes_in_group("enemy"):
		if not is_instance_valid(e) or not (e is Node3D):
			continue
		var hp: Variant = e.get("health")
		if hp == null or float(hp) <= 0.0:
			continue
		var pos: Vector3 = (e as Node3D).global_position
		if Vector2(pos.x - at.x, pos.z - at.z).length() > radius:
			continue
		if e.has_method("take_hit"):
			e.call("take_hit", damage, at)
		hit.append(e)
	_draw_ring(world, at, radius)
	return hit

static func _material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.8, 0.93, 1.0, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(0.55, 0.82, 1.0)
	mat.emission_energy_multiplier = 2.5
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat

static func _draw_arc(world: Node3D, a: Vector3, b: Vector3) -> void:
	if not world.is_inside_tree():
		return
	var mid := a.lerp(b, 0.5) + Vector3(0.0, 0.35, 0.0)
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	var steps := 6
	for i in range(steps + 1):
		var t := float(i) / float(steps)
		var p := a.lerp(mid, t).lerp(mid.lerp(b, t), t)
		if i > 0 and i < steps:
			p += Vector3(randf_range(-0.12, 0.12), randf_range(-0.12, 0.12), randf_range(-0.12, 0.12))
		mesh.surface_add_vertex(p)
	mesh.surface_end()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := _material()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	world.add_child(mi)
	mi.global_transform = Transform3D.IDENTITY
	var tw := mi.create_tween()
	tw.tween_property(mat, "albedo_color", Color(0.8, 0.93, 1.0, 0.0), VISUAL_TIME)
	tw.tween_callback(mi.queue_free)

static func _draw_ring(world: Node3D, at: Vector3, radius: float) -> void:
	if not world.is_inside_tree():
		return
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	var seg := 32
	for i in range(seg + 1):
		var ang := TAU * float(i) / float(seg)
		mesh.surface_add_vertex(Vector3(cos(ang), 0.0, sin(ang)) * radius)
	mesh.surface_end()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := _material()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	world.add_child(mi)
	mi.global_position = at + Vector3(0.0, 0.15, 0.0)
	mi.scale = Vector3.ONE * 0.2
	var tw := mi.create_tween()
	tw.tween_property(mi, "scale", Vector3.ONE, VISUAL_TIME).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(mat, "albedo_color", Color(0.8, 0.93, 1.0, 0.0), VISUAL_TIME)
	tw.tween_callback(mi.queue_free)
