class_name ScrapSentinelFx
extends RefCounted
## VFX for the Scrap Sentinel (data/enemy_types/scrap_sentinel.json, death_fx "scrap_sentinel").
## Theme: pale stone, jade cracks, heavy dust. Static, allocation-light effects: world-space
## ground markers draped over the terrain, tweened stone pieces that fall and settle, slow
## billowing dust and jade cracks that race outward. Nothing leaves a per-frame script running;
## every effect frees itself through SceneTreeTimers.
## The sentinel uses the cairnback_mimic rig (fronts -Z in Godot; weak_point heart-stone).
## Attack names: column_topple (lane), plinth_stamp (ring), lintel_sweep (wide arc).

const FREE_DEATH := 2.6
const FREE_SPARK := 0.6
const PALE := Color(0.84, 0.82, 0.74)
const JADE := Color(0.36, 0.92, 0.68)
const DEEP_JADE := Color(0.12, 0.44, 0.34)
const DUST := Color(0.74, 0.70, 0.62, 0.55)
const STONE_SHADE := Color(0.55, 0.53, 0.48)
const MARKER_LIFT := 0.09
const LANE_LENGTH := 6.5
const LANE_WIDTH := 1.4
const RING_START := 0.4
const RING_REACH := 2.4
const SWEEP_RADIUS := 3.4
const SWEEP_ARC := 150.0
const SFX := {"column_topple": "swing_heavy", "plinth_stamp": "hit_metal", "lintel_sweep": "swing_light"}
const GROUND_SHADER := preload("res://scripts/enemies/vfx/telegraph_ground.gdshader")
static var _ground_noise: NoiseTexture2D

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "ScrapSentinelTelegraph"
	var host := _host_for(model)
	host.add_child(root)
	if root.is_inside_tree():
		root.global_transform = Transform3D.IDENTITY
	else:
		root.transform = Transform3D.IDENTITY
	var terrain := _terrain_for(model)
	var origin := _origin(model)
	var dir := _facing(model)
	var tint := _stone_tint(model)
	var tree := root.get_tree()
	if tree:
		Game.sfx(str(SFX.get(attack, "swing_heavy")), origin)
	match attack:
		"column_topple":
			root.set_meta("ground_shape", "lane")
			_lane_mark(root, terrain, origin, dir, duration)
			_topple_slab(root, terrain, origin, dir, duration, tint)
			_dust_emitter(root, origin + dir * 1.4, duration, "SentinelDustLane")
			_add_light(root, origin + dir * 1.8 + Vector3.UP * 0.5, 2.2, JADE, duration)
		"plinth_stamp":
			root.set_meta("ground_shape", "ring")
			_ring_mark(root, terrain, origin, duration)
			_plinth_pillar(root, terrain, origin, duration, tint)
			_dust_emitter(root, origin, duration, "SentinelDustRing")
			_add_light(root, origin + Vector3.UP * 0.5, 2.2, JADE.darkened(0.35), duration)
		"lintel_sweep":
			root.set_meta("ground_shape", "arc")
			_arc_mark(root, terrain, origin, dir, duration)
			_lintel_blade(root, terrain, model, origin, dir, duration, tint)
			_dust_emitter(root, origin + dir * 1.5, duration, "SentinelDustArc")
			_add_light(root, origin + dir * 1.3 + Vector3.UP * 0.5, 2.2, JADE, duration)
		_:
			root.set_meta("ground_shape", "none")
			_add_light(root, origin + Vector3.UP * 1.2, 1.8, PALE, duration)
	if tree:
		tree.create_timer(maxf(duration, 0.1) + 0.08).timeout.connect(root.queue_free)
	return root

static func weak_point_glow(model: Node3D, exposed: bool) -> void:
	var part := model.find_child("weak_point", true, false) as Node3D
	if part == null:
		return
	var light := part.find_child("WeakPointGlow", true, false) as OmniLight3D
	if light == null:
		light = OmniLight3D.new()
		light.name = "WeakPointGlow"
		light.light_color = JADE
		light.omni_range = 2.2
		light.shadow_enabled = false
		light.position = Vector3.ZERO
		part.add_child(light)
	var target := 1.0 if exposed else 0.2
	light.visible = true
	if light.is_inside_tree():
		light.create_tween().tween_property(light, "light_energy", target, 0.25)
	else:
		light.light_energy = target
	for mesh_instance in part.find_children("*", "MeshInstance3D", true, false):
		_glow_surfaces(mesh_instance as MeshInstance3D, exposed)

static func hit_spark(parent: Node3D, point: Vector3, on_weak_point: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "ScrapSentinelHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	_burst(root, Vector3.ZERO, 20 if on_weak_point else 12, 0.5, _chip_process(5.6 if on_weak_point else 3.8, PALE), _chip_mesh(PALE))
	if on_weak_point:
		_burst(root, Vector3.ZERO, 14, 0.42, _chip_process(6.4, JADE), _chip_mesh(JADE))
	var light := OmniLight3D.new()
	light.light_color = JADE if on_weak_point else PALE
	light.omni_range = 2.4 if on_weak_point else 1.6
	light.light_energy = 1.1 if on_weak_point else 0.6
	light.shadow_enabled = false
	root.add_child(light)
	var tree := root.get_tree()
	if tree:
		root.create_tween().tween_property(light, "light_energy", 0.0, 0.28).set_ease(Tween.EASE_OUT)
		tree.create_timer(FREE_SPARK).timeout.connect(root.queue_free)
	return root

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "ScrapSentinelDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	var heart_at := Vector3(0.04, 0.86, -0.44)
	var base_at := Vector3(0, 0.3, 0)
	if root.is_inside_tree():
		var weak_point := parent.find_child("weak_point", true, false) as Node3D
		if weak_point:
			heart_at = root.to_local(weak_point.global_position)
		var torso := parent.find_child("torso", true, false) as Node3D
		if torso:
			base_at = root.to_local(torso.global_position + Vector3(0, -0.4, 0))
	# Heavy pale dust billows up and rolls outward from the base, jade cracks race along
	# the ground, and pale stone slabs drop and settle with a bounce.
	_burst(root, base_at + Vector3(0, 0.15, 0), 40, 2.2, _dust_process(1.25), _dust_mesh(DUST))
	_burst(root, base_at + Vector3(0, 0.1, 0), 26, 2.0, _dust_process(2.1), _dust_mesh(DUST))
	_burst(root, heart_at, 22, 0.9, _chip_process(5.2, JADE), _chip_mesh(JADE))
	_burst(root, heart_at, 18, 0.85, _chip_process(4.0, PALE), _chip_mesh(PALE))
	var light := OmniLight3D.new()
	light.light_color = JADE
	light.omni_range = 3.4
	light.light_energy = 1.1
	light.shadow_enabled = false
	root.add_child(light)
	light.position = heart_at
	var tree := root.get_tree()
	if tree == null:
		return root
	root.create_tween().tween_property(light, "light_energy", 0.0, 1.5).set_ease(Tween.EASE_OUT)
	_pale_slabs(root, base_at, _stone_tint(null))
	_jade_cracks(root, parent, base_at)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

# ---- anchors ----

static func _enemy_root(model: Node3D) -> Node3D:
	if model != null and model.get_parent() is Node3D:
		return model.get_parent() as Node3D
	return model

static func _host_for(model: Node3D) -> Node3D:
	var enemy := _enemy_root(model)
	if enemy != null and enemy.get_parent() is Node3D:
		return enemy.get_parent() as Node3D
	return enemy if enemy != null else model

static func _terrain_for(model: Node3D) -> Terrain3D:
	var enemy := _enemy_root(model)
	if enemy == null:
		return null
	var world := enemy.get_parent()
	if world == null:
		return null
	var terrain := world.get_node_or_null("Terrain") as Terrain3D
	if terrain == null and world.get_parent() != null:
		terrain = world.get_parent().get_node_or_null("Terrain") as Terrain3D
	return terrain

static func _origin(model: Node3D) -> Vector3:
	var enemy := _enemy_root(model)
	return enemy.global_position if enemy != null else model.global_position

static func _facing(model: Node3D) -> Vector3:
	var enemy := _enemy_root(model)
	var dir := Vector3.ZERO
	if enemy != null:
		var v: Variant = enemy.get("attack_direction")
		if v is Vector3:
			dir = v as Vector3
	dir.y = 0.0
	if dir.length_squared() < 0.001 and model != null:
		dir = -model.global_transform.basis.z
		dir.y = 0.0
	return dir.normalized() if dir.length_squared() > 0.001 else Vector3.FORWARD

static func _ground_y(terrain: Terrain3D, pos: Vector3, fallback: float) -> float:
	if terrain != null and terrain.data != null:
		var h := terrain.data.get_height(Vector3(pos.x, 0.0, pos.z))
		if is_finite(h):
			return h
	return fallback

# ---- ground shapes (world space, drape over terrain) ----

static func _ground_noise_tex() -> NoiseTexture2D:
	if _ground_noise == null:
		var n := FastNoiseLite.new()
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		n.frequency = 0.045
		n.fractal_type = FastNoiseLite.FRACTAL_FBM
		n.fractal_octaves = 3
		var tex := NoiseTexture2D.new()
		tex.width = 256
		tex.height = 256
		tex.seamless = true
		tex.noise = n
		_ground_noise = tex
	return _ground_noise

static func _marker_material(tint: Color, alpha: float, shape := 0, origin := Vector3.ZERO, dir := Vector3.FORWARD, extent := 1.0, half_extent := 1.0, is_fill := false, root: Node3D = null, duration := 0.0) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = GROUND_SHADER
	mat.set_shader_parameter("tint", tint)
	mat.set_shader_parameter("base_alpha", alpha)
	mat.set_shader_parameter("progress", 0.0)
	mat.set_shader_parameter("shape", shape)
	mat.set_shader_parameter("origin_xz", Vector2(origin.x, origin.z))
	var axis := Vector2(dir.x, dir.z)
	mat.set_shader_parameter("axis_xz", axis.normalized() if axis.length_squared() > 0.0001 else Vector2(0.0, -1.0))
	mat.set_shader_parameter("extent", maxf(extent, 0.01))
	mat.set_shader_parameter("half_extent", maxf(half_extent, 0.01))
	mat.set_shader_parameter("is_fill", 1.0 if is_fill else 0.0)
	mat.set_shader_parameter("noise_tex", _ground_noise_tex())
	if root != null and root.is_inside_tree() and duration > 0.0:
		var tw := root.create_tween()
		tw.tween_property(mat, "shader_parameter/progress", 1.0, duration).set_trans(Tween.TRANS_LINEAR)
	return mat

static func _append_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, terrain: Terrain3D, fallback: float, lift: float) -> void:
	for p in [a, b, c]:
		var v: Vector3 = p
		v.y = _ground_y(terrain, p, fallback) + MARKER_LIFT + lift
		st.add_vertex(v)

static func _ribbon_mesh(terrain: Terrain3D, origin: Vector3, dir: Vector3, lateral_offset: float, half_width: float, from_offset: float, length: float, lift: float = 0.0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var right := Vector3(-dir.z, 0.0, dir.x)
	var segs := maxi(2, int(ceil(length / 0.45)))
	for i in segs:
		var t0 := float(i) / float(segs)
		var t1 := float(i + 1) / float(segs)
		var c0 := origin + dir * (from_offset + length * t0) + right * lateral_offset
		var c1 := origin + dir * (from_offset + length * t1) + right * lateral_offset
		var a := c0 - right * half_width
		var b := c0 + right * half_width
		var c := c1 + right * half_width
		var d := c1 - right * half_width
		_append_tri(st, a, b, c, terrain, origin.y - 0.05, lift)
		_append_tri(st, a, c, d, terrain, origin.y - 0.05, lift)
	return st.commit()

static func _sector_mesh(terrain: Terrain3D, origin: Vector3, dir: Vector3, r_inner: float, r_outer: float, arc_deg: float, lift: float = 0.0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := deg_to_rad(arc_deg) * 0.5
	var ang_segs := 26
	var rad_segs := 6
	var fallback := origin.y - 0.05
	for ai in ang_segs:
		var a0 := -half + (2.0 * half) * float(ai) / float(ang_segs)
		var a1 := -half + (2.0 * half) * float(ai + 1) / float(ang_segs)
		var d0 := dir.rotated(Vector3.UP, a0)
		var d1 := dir.rotated(Vector3.UP, a1)
		for ri in rad_segs:
			var r0 := lerpf(r_inner, r_outer, float(ri) / float(rad_segs))
			var r1 := lerpf(r_inner, r_outer, float(ri + 1) / float(rad_segs))
			var p00 := origin + d0 * r0
			var p01 := origin + d0 * r1
			var p11 := origin + d1 * r1
			var p10 := origin + d1 * r0
			_append_tri(st, p00, p01, p11, terrain, fallback, lift)
			_append_tri(st, p00, p11, p10, terrain, fallback, lift)
	return st.commit()

static func _disc_mesh(terrain: Terrain3D, center: Vector3, r_inner: float, r_outer: float, lift: float = 0.0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ang_segs := 30
	var rad_segs := 6
	var fallback := center.y - 0.05
	for ai in ang_segs:
		var a0 := TAU * float(ai) / float(ang_segs)
		var a1 := TAU * float(ai + 1) / float(ang_segs)
		var d0 := Vector3(cos(a0), 0.0, sin(a0))
		var d1 := Vector3(cos(a1), 0.0, sin(a1))
		for ri in rad_segs:
			var r0 := lerpf(r_inner, r_outer, float(ri) / float(rad_segs))
			var r1 := lerpf(r_inner, r_outer, float(ri + 1) / float(rad_segs))
			var p00 := center + d0 * r0
			var p01 := center + d0 * r1
			var p11 := center + d1 * r1
			var p10 := center + d1 * r0
			_append_tri(st, p00, p01, p11, terrain, fallback, lift)
			_append_tri(st, p00, p11, p10, terrain, fallback, lift)
	return st.commit()

static func _add_mesh(root: Node3D, node_name: String, mesh: Mesh, tint: Color, alpha: float, shape := 0, origin := Vector3.ZERO, dir := Vector3.FORWARD, extent := 1.0, half_extent := 1.0, is_fill := false, duration := 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.material_override = _marker_material(tint, alpha, shape, origin, dir, extent, half_extent, is_fill, root, duration)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)
	return mi

static func _pulse_alpha(root: Node3D, base_alpha: float, peak_alpha: float, duration: float) -> void:
	if not root.is_inside_tree():
		return
	var mat: StandardMaterial3D = null
	for child in root.get_children():
		if child is MeshInstance3D:
			var candidate := (child as MeshInstance3D).material_override as StandardMaterial3D
			if candidate != null and absf(candidate.albedo_color.a - base_alpha) < 0.02:
				mat = candidate
				break
	if mat == null:
		return
	var cycles := maxi(int(duration / 0.3), 1)
	var tw := root.create_tween()
	tw.set_loops(cycles)
	tw.tween_property(mat, "albedo_color:a", peak_alpha, 0.15).set_ease(Tween.EASE_OUT)
	tw.tween_property(mat, "albedo_color:a", base_alpha, 0.15).set_ease(Tween.EASE_IN)

static func _add_light(root: Node3D, pos: Vector3, radius: float, tint: Color, duration: float) -> void:
	var light := OmniLight3D.new()
	light.light_color = tint
	light.omni_range = radius
	light.light_energy = 0.12
	light.shadow_enabled = false
	root.add_child(light)
	light.position = pos
	if not root.is_inside_tree():
		light.light_energy = 0.5
		return
	var cycles := maxi(int(duration / 0.3), 1)
	var tw := root.create_tween()
	tw.set_loops(cycles)
	tw.tween_property(light, "light_energy", 0.55, 0.15).set_ease(Tween.EASE_IN)
	tw.tween_property(light, "light_energy", 0.12, 0.15).set_ease(Tween.EASE_OUT)

# ---- attack markers ----

static func _lane_mark(root: Node3D, terrain: Terrain3D, origin: Vector3, dir: Vector3, duration: float) -> void:
	var half := LANE_WIDTH * 0.5
	_add_mesh(root, "ColumnToppleFill", _ribbon_mesh(terrain, origin, dir, 0.0, half, 0.35, LANE_LENGTH, 0.0), PALE, 0.32, 1, origin + dir * 0.35, dir, LANE_LENGTH, half, true, duration)
	_add_mesh(root, "ColumnToppleRimL", _ribbon_mesh(terrain, origin, dir, -half, 0.07, 0.35, LANE_LENGTH, 0.02), JADE, 0.95)
	_add_mesh(root, "ColumnToppleRimR", _ribbon_mesh(terrain, origin, dir, half, 0.07, 0.35, LANE_LENGTH, 0.02), JADE, 0.95)
	var end_center := origin + dir * (0.35 + LANE_LENGTH)
	var right := Vector3(-dir.z, 0.0, dir.x)
	_add_mesh(root, "ColumnToppleEnd", _ribbon_mesh(terrain, end_center, right, 0.0, 0.09, -half, LANE_WIDTH + 0.18, 0.02), JADE, 0.95)
	_add_mesh(root, "ColumnToppleSeam", _ribbon_mesh(terrain, origin, dir, 0.0, 0.05, 0.5, LANE_LENGTH - 0.4, 0.02), DEEP_JADE, 0.75)
	_pulse_alpha(root, 0.32, 0.55, duration)

static func _ring_mark(root: Node3D, terrain: Terrain3D, origin: Vector3, duration: float) -> void:
	_add_mesh(root, "PlinthStampFill", _disc_mesh(terrain, origin, RING_START, RING_REACH, 0.0), PALE, 0.30, 3, origin, Vector3.FORWARD, RING_REACH, RING_REACH, true, duration)
	_add_mesh(root, "PlinthStampRim", _disc_mesh(terrain, origin, RING_REACH - 0.16, RING_REACH, 0.02), JADE, 0.95)
	_add_mesh(root, "PlinthStampInner", _disc_mesh(terrain, origin, RING_START, RING_START + 0.08, 0.02), JADE, 0.7)
	_add_mesh(root, "PlinthStampHub", _disc_mesh(terrain, origin, 0.0, RING_START, 0.0), DEEP_JADE, 0.45)
	for i in 6:
		var angle := TAU * float(i) / 6.0
		var spoke_dir := Vector3(cos(angle), 0.0, sin(angle))
		_add_mesh(root, "PlinthStampCrack%d" % i, _ribbon_mesh(terrain, origin, spoke_dir, 0.0, 0.07, RING_START + 0.15, RING_REACH - RING_START - 0.35, 0.02), JADE, 0.78)
	_pulse_alpha(root, 0.30, 0.52, duration)

static func _arc_mark(root: Node3D, terrain: Terrain3D, origin: Vector3, dir: Vector3, duration: float) -> void:
	_add_mesh(root, "LintelSweepFill", _sector_mesh(terrain, origin, dir, 0.25, SWEEP_RADIUS, SWEEP_ARC, 0.0), PALE, 0.30, 2, origin, dir, SWEEP_RADIUS, deg_to_rad(SWEEP_ARC) * 0.5, true, duration)
	_add_mesh(root, "LintelSweepRim", _sector_mesh(terrain, origin, dir, SWEEP_RADIUS * 0.93, SWEEP_RADIUS, SWEEP_ARC, 0.02), JADE, 0.95)
	var half := deg_to_rad(SWEEP_ARC) * 0.5
	for side in [-1.0, 1.0]:
		var edge_dir := dir.rotated(Vector3.UP, half * float(side))
		_add_mesh(root, "LintelSweepEdge%s" % ("L" if side < 0.0 else "R"), _ribbon_mesh(terrain, origin, edge_dir, 0.0, 0.06, 0.3, SWEEP_RADIUS - 0.3, 0.02), JADE, 0.95)
	for i in 5:
		var t := (float(i) / 4.0 - 0.5) * SWEEP_ARC
		var crack_dir := dir.rotated(Vector3.UP, deg_to_rad(t))
		_add_mesh(root, "LintelSweepCrack%d" % i, _ribbon_mesh(terrain, origin, crack_dir, 0.0, 0.05, 0.7, SWEEP_RADIUS - 1.0, 0.02), DEEP_JADE, 0.7)
	_pulse_alpha(root, 0.30, 0.52, duration)

# ---- moving stone and dust ----

static func _stone_tint(model: Node3D) -> Color:
	if model != null:
		var enemy := _enemy_root(model)
		if enemy != null:
			var data_value: Variant = enemy.get("data")
			if data_value is Dictionary:
				var body: Variant = (data_value as Dictionary).get("body", {})
				if body is Dictionary and (body as Dictionary).has("color"):
					var col := Color(str((body as Dictionary).get("color", "")))
					if col.a > 0.0 and col.v > 0.01:
						return col.lerp(PALE, 0.55)
	return PALE.darkened(0.18)

static func _stone_material(tint: Color, shade := 1.0) -> Material:
	var mat: Material = null
	if ResourceLoader.exists("res://scripts/graphics/materials.gd"):
		mat = Materials.get_material("stone", Color(tint.r * shade, tint.g * shade, tint.b * shade), false, 1.0)
	if mat != null:
		return mat
	var fallback := StandardMaterial3D.new()
	fallback.albedo_color = tint * shade
	fallback.roughness = 0.95
	return fallback

static func _seam_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(JADE.r, JADE.g, JADE.b, 0.92)
	mat.emission_enabled = true
	mat.emission = JADE
	mat.emission_energy_multiplier = 0.9
	return mat

static func _add_seam(parent: Node3D, index: int, size: Vector3, pos: Vector3, rot := Vector3.ZERO) -> void:
	var seam := MeshInstance3D.new()
	seam.name = "JadeSeam%d" % index
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = _seam_material()
	seam.mesh = mesh
	seam.position = pos
	seam.rotation = rot
	seam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(seam)

## Irregular chipped rock chunk built from a faceted cylinder whose vertices are displaced
## with deterministic noise (coincident vertices share the same hash, so the mesh stays welded).
static func _chipped_rock_mesh(size: Vector3, seed: int, chip: float, axis := "y") -> ArrayMesh:
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.5
	cyl.bottom_radius = 0.5
	cyl.height = 1.0
	cyl.radial_segments = 7
	cyl.rings = 3
	var arrays: Array = cyl.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var noise_map := {}
	for i in verts.size():
		var v := verts[i]
		var key := Vector3i(roundi(v.x * 1000.0), roundi(v.y * 1000.0), roundi(v.z * 1000.0))
		if not noise_map.has(key):
			var r := RandomNumberGenerator.new()
			r.seed = seed * 7919 + key.x * 31 + key.y * 17 + key.z * 13
			noise_map[key] = Vector3(r.randf_range(-1.0, 1.0), r.randf_range(-1.0, 1.0), r.randf_range(-1.0, 1.0))
		var n: Vector3 = noise_map[key]
		var radial := (v.x * v.x + v.z * v.z) / 0.25
		var scale_radial := 1.0 + n.x * chip * (0.35 + radial)
		var edge := absf(v.y) * 1.2
		scale_radial -= edge * chip * 0.7 * absf(n.z)
		var p := Vector3(v.x * scale_radial, v.y * (1.0 + n.y * chip * 0.4), v.z * scale_radial)
		p *= size
		if axis == "z":
			p = Vector3(p.x, p.z, p.y)
		verts[i] = p
	arrays[Mesh.ARRAY_VERTEX] = verts
	var st := SurfaceTool.new()
	st.create_from_arrays(arrays)
	st.generate_normals()
	return st.commit()

static func _topple_slab(root: Node3D, terrain: Terrain3D, origin: Vector3, dir: Vector3, duration: float, tint: Color) -> void:
	# A tall weathered column slab standing at the sentinel's feet; it leans back, then topples
	# forward flat along the lane (never hovering in the air).
	var pivot := Node3D.new()
	pivot.name = "TopplePivot"
	root.add_child(pivot)
	var base := origin + dir * 0.5
	base.y = _ground_y(terrain, base, origin.y - 0.05)
	pivot.position = base
	var heading := atan2(-dir.x, -dir.z)
	pivot.rotation.y = heading
	var height := 3.0
	var slab := MeshInstance3D.new()
	slab.name = "ToppleSlab"
	slab.mesh = _chipped_rock_mesh(Vector3(1.12, height, 0.42), 611, 0.10)
	slab.material_override = _stone_material(tint)
	slab.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	slab.position = Vector3(0, height * 0.5, 0)
	pivot.add_child(slab)
	for i in 3:
		var xs := -0.28 + 0.28 * float(i)
		var seam_h := height * (0.52 if i == 1 else 0.36)
		_add_seam(slab, i, Vector3(0.045, seam_h, 0.03), Vector3(xs, 0.06 + height * 0.06 * float(i % 2), -0.222))
		_add_seam(slab, i + 3, Vector3(0.04, height * 0.3, 0.03), Vector3(xs * 0.65, -0.22, 0.222))
	pivot.rotation.x = 0.18
	if not root.is_inside_tree():
		return
	var span := maxf(duration * 0.86, 0.3)
	var tw := pivot.create_tween()
	tw.tween_property(pivot, "rotation:x", 0.18, span * 0.32).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_property(pivot, "rotation:x", -1.26, span * 0.68).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(pivot, "rotation:x", -1.10, maxf(duration * 0.1, 0.08)).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _plinth_pillar(root: Node3D, terrain: Terrain3D, origin: Vector3, duration: float, tint: Color) -> void:
	var pillar := MeshInstance3D.new()
	pillar.name = "PlinthPillar"
	pillar.mesh = _chipped_rock_mesh(Vector3(0.92, 1.0, 0.92), 613, 0.12)
	pillar.material_override = _stone_material(tint)
	pillar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(pillar)
	for i in 4:
		var angle := TAU * float(i) / 4.0 + 0.3
		_add_seam(pillar, i, Vector3(0.035, 0.58, 0.045), Vector3(cos(angle) * 0.44, 0.0, sin(angle) * 0.44), Vector3(0.0, -angle + PI * 0.5, 0.0))
	var ground := _ground_y(terrain, origin, origin.y - 0.05)
	pillar.position = Vector3(origin.x, ground + 1.45, origin.z)
	if not root.is_inside_tree():
		return
	var span := maxf(duration * 0.62, 0.25)
	var tw := pillar.create_tween()
	tw.tween_property(pillar, "position:y", ground + 1.72, span * 0.35).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_property(pillar, "position:y", ground + 0.42, span * 0.65).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.parallel().tween_property(pillar, "rotation:y", 0.4, span * 0.65).set_trans(Tween.TRANS_SINE)

static func _lintel_blade(root: Node3D, terrain: Terrain3D, model: Node3D, origin: Vector3, dir: Vector3, duration: float, tint: Color) -> void:
	# Starts at the sentinel's hands (arm/torso anchor, or the upper front of the body) and
	# sweeps a short weathered lintel stone within the arc (blade + reach < SWEEP_RADIUS).
	var hand := origin + dir * 0.32 + Vector3.UP * 0.85
	if model != null:
		for part_name in ["arm_r", "arm_l", "torso"]:
			var part := model.find_child(part_name, true, false) as Node3D
			if part != null and part.is_inside_tree():
				hand = part.global_position
				break
		var offset := hand - origin
		offset.y = 0.0
		if offset.length() > 0.9:
			hand = origin + offset.normalized() * 0.45 + Vector3.UP * (hand.y - origin.y)
	hand += dir * 0.18
	var pivot := Node3D.new()
	pivot.name = "LintelPivot"
	root.add_child(pivot)
	pivot.position = hand
	var half := deg_to_rad(SWEEP_ARC) * 0.5
	var heading := atan2(-dir.x, -dir.z)
	var blade_len := minf(2.0, SWEEP_RADIUS - 0.9)
	var blade := MeshInstance3D.new()
	blade.name = "LintelBlade"
	blade.mesh = _chipped_rock_mesh(Vector3(0.32, blade_len, 0.24), 617, 0.08, "z")
	blade.material_override = _stone_material(tint, 0.95)
	blade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	blade.position = Vector3(0.0, 0.0, -(0.12 + blade_len * 0.5))
	pivot.add_child(blade)
	_add_seam(blade, 0, Vector3(0.03, 0.035, blade_len * 0.78), Vector3(0.0, 0.126, -0.04))
	_add_seam(blade, 1, Vector3(0.03, 0.035, blade_len * 0.58), Vector3(0.16, 0.0, 0.06), Vector3(0.0, 0.0, PI * 0.5))
	pivot.rotation.y = heading + half * 0.85
	if not root.is_inside_tree():
		return
	var tw := pivot.create_tween()
	tw.tween_property(pivot, "rotation:y", heading + half, maxf(duration * 0.35, 0.2)).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_property(pivot, "rotation:y", heading - half * 0.9, maxf(duration * 0.65, 0.25)).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)

static func _dust_emitter(root: Node3D, pos: Vector3, duration: float, node_name: String) -> void:
	var p := GPUParticles3D.new()
	p.name = node_name
	p.amount = 12
	p.lifetime = maxf(duration * 0.8, 0.5)
	p.one_shot = false
	p.explosiveness = 0.0
	p.process_material = _dust_process(0.65)
	p.draw_pass_1 = _dust_mesh(DUST)
	p.position = pos + Vector3(0, 0.12, 0)
	p.emitting = true
	root.add_child(p)

static func _dust_process(rise: float) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 65.0
	m.initial_velocity_min = 0.35 * rise
	m.initial_velocity_max = 1.2 * rise
	m.gravity = Vector3(0, 0.5 * rise, 0)
	m.damping_min = 0.4
	m.damping_max = 1.0
	m.scale_min = 0.6
	m.scale_max = 1.5
	m.color = DUST
	return m

static func _dust_mesh(tint: Color) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 0.085
	mesh.height = 0.17
	mesh.radial_segments = 6
	mesh.rings = 3
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = tint
	mesh.material = mat
	return mesh

# ---- death motion: pale slabs, jade cracks, dust ----

static func _pale_slabs(root: Node3D, base_at: Vector3, tint: Color) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 61
	for i in 8:
		var slab := MeshInstance3D.new()
		slab.name = "PaleSlab%d" % i
		var size := Vector3(rng.randf_range(0.26, 0.46), rng.randf_range(0.14, 0.22), rng.randf_range(0.22, 0.38))
		slab.mesh = _chipped_rock_mesh(size, 700 + i, 0.14)
		slab.material_override = _stone_material(tint, 0.86 if i % 3 == 0 else 1.0)
		slab.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(slab)
		var angle := TAU * float(i) / 8.0 + rng.randf_range(-0.2, 0.2)
		var reach := rng.randf_range(0.55, 1.35)
		var landing := base_at + Vector3(cos(angle) * reach, rng.randf_range(0.05, 0.14), sin(angle) * reach)
		slab.position = base_at + Vector3(cos(angle) * reach * 0.25, rng.randf_range(1.0, 1.55), sin(angle) * reach * 0.25)
		slab.rotation = Vector3(rng.randf_range(-0.6, 0.6), rng.randf_range(0.0, TAU), rng.randf_range(-0.6, 0.6))
		if not root.is_inside_tree():
			continue
		var spin := Vector3(rng.randf_range(-2.2, 2.2), rng.randf_range(-1.4, 1.4), rng.randf_range(-2.2, 2.2))
		var tw := slab.create_tween()
		tw.tween_interval(0.04 * float(i))
		tw.tween_property(slab, "position", landing + Vector3(0, 0.55, 0), 0.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(slab, "rotation", spin, 0.55)
		tw.tween_property(slab, "position", landing, 0.45).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(slab, "rotation", Vector3(0.0, spin.y, 0.0), 0.45).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _jade_cracks(root: Node3D, parent: Node3D, base_at: Vector3) -> void:
	var terrain: Terrain3D = null
	if parent != null and parent.get_parent() != null:
		terrain = parent.get_parent().get_node_or_null("Terrain") as Terrain3D
	var root_pos := root.global_position
	var rng := RandomNumberGenerator.new()
	rng.seed = 67
	var mat := _marker_material(JADE, 0.9)
	for i in 8:
		var angle := TAU * float(i) / 8.0 + rng.randf_range(-0.18, 0.18)
		var length := rng.randf_range(0.9, 1.7)
		var cx := root_pos.x + base_at.x + cos(angle) * (0.45 + length * 0.5)
		var cz := root_pos.z + base_at.z + sin(angle) * (0.45 + length * 0.5)
		var ground_y := _ground_y(terrain, Vector3(cx, 0.0, cz), root_pos.y + base_at.y)
		var crack := MeshInstance3D.new()
		crack.name = "JadeCrack%d" % i
		var mesh := BoxMesh.new()
		mesh.size = Vector3(length, 0.03, 0.075)
		mesh.material = mat
		crack.mesh = mesh
		crack.position = Vector3(cx, ground_y + 0.06, cz) - root_pos
		crack.rotation.y = -angle
		crack.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(crack)
		if not root.is_inside_tree():
			continue
		var full := Vector3(length, 0.03, 0.075)
		crack.scale = Vector3(0.15, 1.0, 0.5)
		var tw := crack.create_tween()
		tw.tween_property(crack, "scale", full / mesh.size, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

static func _burst(parent: Node3D, pos: Vector3, amount: int, lifetime: float, process: ParticleProcessMaterial, mesh: Mesh) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = lifetime
	p.one_shot = true
	p.explosiveness = 1.0
	p.process_material = process
	p.draw_pass_1 = mesh
	p.position = pos
	parent.add_child(p)
	p.emitting = true
	return p

static func _chip_process(speed: float, tint: Color) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 80.0
	m.initial_velocity_min = speed * 0.5
	m.initial_velocity_max = speed
	m.gravity = Vector3(0, -11.0, 0)
	m.damping_min = 0.8
	m.damping_max = 2.0
	m.scale_min = 0.6
	m.scale_max = 1.2
	m.angular_velocity_min = -260.0
	m.angular_velocity_max = 260.0
	m.color = tint
	return m

static func _chip_mesh(tint: Color) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.045, 0.03, 0.055)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = tint.lightened(0.2)
	mat.emission_enabled = true
	mat.emission = tint
	mat.emission_energy_multiplier = 0.6
	mesh.material = mat
	return mesh

static func _glow_surfaces(mesh_instance: MeshInstance3D, exposed: bool) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var existing := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if existing and existing.has_meta("scrap_sentinel_glow"):
			existing.emission_energy_multiplier = 2.8 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not ("emit" in String(base.resource_name)):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("scrap_sentinel_glow", true)
		dup.emission_enabled = true
		dup.emission = JADE
		dup.emission_energy_multiplier = 2.8 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)
