class_name Scenery
extends Node3D
## The mountain biome around the play area: bamboo groves, distant karst peaks (with a few
## floating ones), mossy boulders, ferns, grass and a spirit spring. Everything is built
## procedurally from fixed seeds (same world every run), batched into multimeshes per 16 m
## cell with visibility ranges, and nothing inside the play area ever sits inside a ruin
## rect, on the old track, in the start view corridor or round the spring.
##
## Frozen-team interface: static build(world, terrain, rects) -> Node3D (child "Scenery").

const SEED := 7100
const ROCK_TEX := "res://assets/polyhaven/textures/rocky_terrain_02/rocky_terrain_02_diff_1k.jpg"
const MOSS_TEX := "res://assets/polyhaven/textures/dry_ground_rocks/dry_ground_rocks_diff_1k.jpg"
const SPRING_RADIUS := 2.6
const PLAY_LIMIT := 55.0
const GROVE_MIN_DIST := 18.0
const VIEW_CORRIDOR_HALF := 9.0

var spring_position := Vector3.ZERO
var _floaters: Array = []  # [node, base_y, phase, amp, speed]
var _clock := 0.0

static func build(world: Node3D, terrain: Terrain3D, rects: Array[Rect2]) -> Node3D:
	var old := world.get_node_or_null("Scenery")
	if old:
		world.remove_child(old)
		old.queue_free()
	var s := Scenery.new()
	s.name = "Scenery"
	world.add_child(s)
	var spring := s._build_spring(terrain, rects)
	s._build_groves(terrain, rects, spring)
	s._build_boulders(terrain, rects, spring)
	s._build_ferns(terrain, rects, spring)
	s._build_grass(terrain, rects, spring)
	s._build_peaks()
	return s

func _process(delta: float) -> void:
	_clock += delta
	for f in _floaters:
		var node: Node3D = f[0]
		if is_instance_valid(node):
			node.position.y = float(f[1]) + sin(_clock * float(f[4]) + float(f[2])) * float(f[3])

# ------------------------------------------------------------------ helpers

static func _ground(terrain: Terrain3D, p: Vector2) -> float:
	return terrain.data.get_height(Vector3(p.x, 0.0, p.y))

static func _clear_of_ruins(p: Vector2, rects: Array[Rect2], margin: float) -> bool:
	for r in rects:
		if Dressing.dist_to_rect(p, r) < margin:
			return false
	return true

## Play-area scatter rule: inside the walls, away from the start, the old track, the ruins,
## the spring and (optionally) the corridor the opening camera looks down.
static func _open_ground(p: Vector2, rects: Array[Rect2], radius: float, spring: Vector3, start_dist: float, track_gap: float, ruin_gap: float, corridor: bool) -> bool:
	if absf(p.x) > PLAY_LIMIT or absf(p.y) > PLAY_LIMIT:
		return false
	if p.length() < start_dist:
		return false
	if absf(p.y - Dressing.track_z(p.x)) < Dressing.TRACK_HALF + track_gap + radius:
		return false
	if not _clear_of_ruins(p, rects, ruin_gap + radius):
		return false
	if spring != Vector3.ZERO and p.distance_to(Vector2(spring.x, spring.z)) < SPRING_RADIUS + 1.2 + radius:
		return false
	if corridor and absf(p.x) < VIEW_CORRIDOR_HALF and p.y < 4.0:
		return false
	return true

static func _fallback_texture(seed_value: int, base := Color(0.55, 0.52, 0.47)) -> ImageTexture:
	var n := FastNoiseLite.new()
	n.seed = seed_value
	n.frequency = 0.07
	n.fractal_octaves = 3
	var img := n.get_seamless_image(128, 128)
	img.convert(Image.FORMAT_RGBA8)
	for y in 128:
		for x in 128:
			var v := img.get_pixel(x, y).r
			img.set_pixel(x, y, Color(base.r * (0.7 + 0.6 * v), base.g * (0.7 + 0.6 * v), base.b * (0.7 + 0.6 * v), 1.0))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

static func _stone_texture() -> Texture2D:
	if ResourceLoader.exists(ROCK_TEX):
		return load(ROCK_TEX)
	return _fallback_texture(31)

static func _moss_texture() -> Texture2D:
	if ResourceLoader.exists(MOSS_TEX):
		return load(MOSS_TEX)
	return _fallback_texture(32, Color(0.36, 0.48, 0.25))

static func _foliage_material(sway: float, flutter: float, backlight_tint: Color, backlight: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/foliage_wind.gdshader")
	m.set_shader_parameter("sway", sway)
	m.set_shader_parameter("flutter", flutter)
	m.set_shader_parameter("backlight_tint", backlight_tint)
	m.set_shader_parameter("backlight_amount", backlight)
	return m

static func _boulder_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = _stone_texture()
	m.uv1_triplanar = true
	m.uv1_scale = Vector3(0.55, 0.55, 0.55)
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.95
	m.metallic_specular = 0.3
	return m

## Batches copies of a few meshes into one MultiMesh per 16 m cell (one draw call per cell,
## frustum culling per cell, instance colours and custom data for the foliage wind shader).
class Batch:
	const CELL := 24.0
	var groups := {}

	func add(key: String, xf: Transform3D, color: Color, custom: Color) -> void:
		if not groups.has(key):
			groups[key] = {"xf": [], "color": [], "custom": []}
		var g: Dictionary = groups[key]
		g.xf.append(xf)
		g.color.append(color)
		g.custom.append(custom)

	func build(parent: Node3D, prefix: String, meshes: Dictionary, material: Material, range_end: float, shadow: bool, margin := 8.0) -> int:
		var total := 0
		for key in groups:
			var g: Dictionary = groups[key]
			var parts := String(key).split("|")
			var mesh: Mesh = meshes.get(parts[0], null)
			if mesh == null:
				continue
			var cx := int(parts[1])
			var cz := int(parts[2])
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.use_custom_data = true
			mm.mesh = mesh
			mm.instance_count = g.xf.size()
			for i in g.xf.size():
				mm.set_instance_transform(i, g.xf[i])
				mm.set_instance_color(i, g.color[i])
				mm.set_instance_custom_data(i, g.custom[i])
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "%s_%s_%d_%d" % [prefix, parts[0], cx, cz]
			mmi.multimesh = mm
			mmi.material_override = material
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.visibility_range_end = range_end
			mmi.visibility_range_end_margin = margin
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			parent.add_child(mmi)
			total += g.xf.size()
		return total

# ------------------------------------------------------------------ spirit spring

func _build_spring(terrain: Terrain3D, rects: Array[Rect2]) -> Vector3:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 1
	var best := Vector2(26.0, 10.0)
	var best_flat := INF
	var best_h := 0.0
	for attempt in 500:
		var p := Vector2(rng.randf_range(-46.0, 46.0), rng.randf_range(-46.0, 46.0))
		if p.length() < 20.0:
			continue
		if absf(p.y - Dressing.track_z(p.x)) < Dressing.TRACK_HALF + SPRING_RADIUS + 2.0:
			continue
		if not _clear_of_ruins(p, rects, SPRING_RADIUS + 4.0):
			continue
		if absf(p.x) < VIEW_CORRIDOR_HALF + 2.0 and p.y < 4.0:
			continue
		var hmin := INF
		var hmax := -INF
		for s in 17:
			var a := TAU * float(s) / 16.0
			var rr := 3.0 if s > 0 else 0.0
			var h := terrain.data.get_height(Vector3(p.x + cos(a) * rr, 0.0, p.y + sin(a) * rr))
			hmin = minf(hmin, h)
			hmax = maxf(hmax, h)
		var flat := hmax - hmin
		if flat < best_flat:
			best_flat = flat
			best = p
			best_h = hmax
	var water_y := best_h + 0.04
	spring_position = Vector3(best.x, water_y, best.y)

	var spring := Node3D.new()
	spring.name = "Spring"
	add_child(spring)
	spring.position = spring_position

	var plane := PlaneMesh.new()
	plane.size = Vector2(SPRING_RADIUS * 2.0, SPRING_RADIUS * 2.0)
	var wmat := ShaderMaterial.new()
	wmat.shader = load("res://shaders/spring_water.gdshader")
	plane.material = wmat
	var water := MeshInstance3D.new()
	water.name = "Water"
	water.mesh = plane
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	spring.add_child(water)

	# mossy stone rim round the pool, in two variants, no collision
	var rock_meshes := {}
	var rock_sizes := [0.46, 0.34]
	for v in rock_sizes.size():
		rock_meshes[str(v)] = _rock_mesh(SEED + 30 + v, float(rock_sizes[v]), 0.55)
	var rim := Node3D.new()
	rim.name = "Rim"
	spring.add_child(rim)
	var rb := Batch.new()
	var rng_rim := RandomNumberGenerator.new()
	rng_rim.seed = SEED + 5
	for i in 18:
		var a := TAU * float(i) / 18.0 + rng_rim.randf_range(-0.08, 0.08)
		var rr := rng_rim.randf_range(SPRING_RADIUS + 0.05, SPRING_RADIUS + 0.38)
		var wp := Vector2(best.x + cos(a) * rr, best.y + sin(a) * rr)
		var gy := terrain.data.get_height(Vector3(wp.x, 0.0, wp.y))
		var sc := rng_rim.randf_range(0.75, 1.35)
		var xf := Transform3D(Basis.from_euler(Vector3(rng_rim.randf_range(-0.2, 0.2), rng_rim.randf() * TAU, rng_rim.randf_range(-0.2, 0.2))).scaled(Vector3.ONE * sc), Vector3(wp.x, gy - water_y + 0.02, wp.y))
		var v := rng_rim.randi() % rock_sizes.size()
		rb.add("%d|%d|%d" % [v, floori(wp.x / Batch.CELL), floori(wp.y / Batch.CELL)], xf, Color(1, 1, 1), Color(0, 0, 0, 1))
	rb.build(rim, "Rim", rock_meshes, _boulder_material(), 70.0, true)

	# rising jade motes
	var motes := GPUParticles3D.new()
	motes.name = "Motes"
	motes.amount = 56
	motes.lifetime = 6.0
	motes.preprocess = 6.0
	motes.local_coords = false
	motes.visibility_aabb = AABB(Vector3(-3.5, -0.5, -3.5), Vector3(7.0, 9.0, 7.0))
	motes.visibility_range_end = 85.0
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_axis = Vector3.UP
	pm.emission_ring_radius = SPRING_RADIUS * 0.75
	pm.emission_ring_inner_radius = 0.15
	pm.emission_ring_height = 0.1
	pm.direction = Vector3(0.05, 1.0, 0.03)
	pm.spread = 18.0
	pm.initial_velocity_min = 0.15
	pm.initial_velocity_max = 0.55
	pm.gravity = Vector3(0.0, 0.12, 0.0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.5
	pm.turbulence_noise_scale = 2.5
	pm.scale_min = 0.5
	pm.scale_max = 1.6
	pm.color = Color(0.65, 1.0, 0.85, 1.0)
	var alpha := Curve.new()
	alpha.add_point(Vector2(0.0, 0.0))
	alpha.add_point(Vector2(0.2, 1.0))
	alpha.add_point(Vector2(0.75, 1.0))
	alpha.add_point(Vector2(1.0, 0.0))
	var at := CurveTexture.new()
	at.curve = alpha
	pm.alpha_curve = at
	motes.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.075, 0.075)
	var mm := StandardMaterial3D.new()
	mm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mm.vertex_color_use_as_albedo = true
	mm.albedo_color = Color(0.65, 1.0, 0.85, 0.9)
	mm.albedo_texture = Dressing._soft_dot()
	mm.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mm.distance_fade_min_distance = 1.0
	mm.distance_fade_max_distance = 4.0
	quad.material = mm
	motes.draw_pass_1 = quad
	motes.position = Vector3(0.0, 0.06, 0.0)
	spring.add_child(motes)
	return spring_position

# ------------------------------------------------------------------ bamboo

static func _stalk_point(y: float, radius: float, angle: float, height: float, lean: Vector2) -> Vector3:
	var t := clampf(y / height, 0.0, 1.0)
	var wobble := 1.0 + 0.06 * sin(angle * 3.0 + y * 2.3)
	var off := lean * (t * t)
	return Vector3(cos(angle) * radius * wobble + off.x, y, sin(angle) * radius * wobble + off.y)

static func _add_leaf(st: SurfaceTool, base: Vector3, dir: Vector3, side: Vector3, length: float, width: float, col: Color, droop: float, flutter := 1.0) -> void:
	var d := dir.normalized()
	var s := side
	if s.length() < 0.05:
		s = Vector3.RIGHT
	s = s.normalized()
	var mid := base + d * (length * 0.5) + Vector3(0.0, -droop * 0.25, 0.0)
	var tip := base + d * length + Vector3(0.0, -droop, 0.0)
	var l := mid + s * (width * 0.5)
	var r := mid - s * (width * 0.5)
	var verts := [[base, 0.3], [l, 0.75], [tip, 1.0], [base, 0.3], [tip, 1.0], [r, 0.75]]
	for v in verts:
		st.set_color(col)
		st.set_uv2(Vector2(float(v[1]) * flutter, 0.0))
		st.set_uv(Vector2(0.5, float(v[1])))
		st.add_vertex(v[0])

static func _bamboo_mesh(seed_value: int, height: float, lean: Vector2) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var sides := 6
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings: Array = []
	var rbase := rng.randf_range(0.045, 0.062)
	var node_col := Color(0.23, 0.32, 0.13)
	var mid_col := Color(0.34, 0.52, 0.24)
	rings.append([0.0, rbase * 1.14, node_col])
	var y := 0.0
	while y < height:
		var step := rng.randf_range(0.52, 0.76)
		var y1 := minf(height, y + step)
		var t0 := y / height
		var t1 := y1 / height
		var r0 := rbase * (1.0 - 0.42 * t0)
		var r1 := rbase * (1.0 - 0.42 * t1)
		var tint := rng.randf_range(-0.035, 0.045)
		var mid := Color(mid_col.r + tint, mid_col.g + tint * 0.5, mid_col.b - tint * 0.4)
		rings.append([(y + y1) * 0.5, (r0 + r1) * 0.5, mid])
		rings.append([y1, r1 * (1.14 if y1 < height else 1.02), node_col])
		y = y1
	for j in rings.size() - 1:
		var a_ring: Array = rings[j]
		var b_ring: Array = rings[j + 1]
		for s in sides:
			var a0 := TAU * float(s) / float(sides)
			var a1 := TAU * float(s + 1) / float(sides)
			var p00 := _stalk_point(a_ring[0], a_ring[1], a0, height, lean)
			var p01 := _stalk_point(a_ring[0], a_ring[1], a1, height, lean)
			var p10 := _stalk_point(b_ring[0], b_ring[1], a0, height, lean)
			var p11 := _stalk_point(b_ring[0], b_ring[1], a1, height, lean)
			var ca: Color = a_ring[2]
			var cb: Color = b_ring[2]
			for q in [[p00, ca], [p10, cb], [p11, cb], [p00, ca], [p11, cb], [p01, ca]]:
				st.set_color(q[1])
				st.set_uv(Vector2(0.5, 0.5))
				st.set_uv2(Vector2(0.0, 0.0))
				st.add_vertex(q[0])
	# branches with leaf sprays on the upper half
	for j in range(2, rings.size(), 2):
		var node: Array = rings[j]
		var ny: float = node[0]
		if ny < height * 0.38:
			continue
		if rng.randf() > 0.82:
			continue
		var ang := rng.randf() * TAU
		var out := Vector3(cos(ang), 0.0, sin(ang))
		var up := rng.randf_range(0.3, 0.75)
		var blen := rng.randf_range(0.34, 0.66)
		var start := _stalk_point(ny, float(node[1]), ang, height, lean)
		var tip := start + (out + Vector3.UP * up).normalized() * blen
		var bside := Vector3.UP.cross(out)
		_add_leaf(st, start, tip - start, bside, blen, 0.028, Color(0.27, 0.39, 0.17), 0.03, 0.0)
		for k in 4:
			var spread := rng.randf_range(-1.15, 1.15)
			var ldir := out.rotated(Vector3.UP, spread) + Vector3.UP * rng.randf_range(-0.4, 0.25)
			var lside := ldir.cross(Vector3.UP)
			var lcol := Color(0.30 + rng.randf_range(-0.05, 0.09), 0.52 + rng.randf_range(-0.07, 0.09), 0.19 + rng.randf_range(-0.03, 0.06))
			_add_leaf(st, tip, ldir, lside, rng.randf_range(0.30, 0.50), rng.randf_range(0.075, 0.115), lcol, rng.randf_range(0.05, 0.17), 1.0)
		var bmid := start.lerp(tip, 0.55)
		for k in 2:
			var ldir2 := out.rotated(Vector3.UP, rng.randf_range(-1.3, 1.3)) + Vector3.UP * rng.randf_range(-0.45, 0.15)
			var lside2 := ldir2.cross(Vector3.UP)
			var lcol2 := Color(0.29 + rng.randf_range(-0.05, 0.08), 0.50 + rng.randf_range(-0.06, 0.08), 0.18 + rng.randf_range(-0.03, 0.05))
			_add_leaf(st, bmid, ldir2, lside2, rng.randf_range(0.28, 0.44), rng.randf_range(0.07, 0.11), lcol2, rng.randf_range(0.04, 0.14), 1.0)
	st.index()
	st.generate_normals()
	return Dressing._lod_mesh(st)

func _build_groves(terrain: Terrain3D, rects: Array[Rect2], spring: Vector3) -> void:
	var holder := Node3D.new()
	holder.name = "Bamboo"
	add_child(holder)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 2
	var heights := [8.2, 10.0, 11.6]
	var leans := [Vector2(0.5, 0.2), Vector2(-0.4, 0.5), Vector2(0.7, -0.3)]
	var meshes := {}
	for v in 3:
		meshes[str(v)] = _bamboo_mesh(SEED + 20 + v, heights[v], leans[v])
	var mat := _foliage_material(0.55, 0.035, Color(0.45, 0.62, 0.22), 0.65)
	var batch := Batch.new()
	var colliders := Node3D.new()
	colliders.name = "Colliders"
	holder.add_child(colliders)
	var centers: Array[Vector2] = []
	var target_clusters := 16
	var clusters := 0
	for attempt in 1200:
		if clusters >= target_clusters:
			break
		var p := Vector2(rng.randf_range(-52.0, 52.0), rng.randf_range(-52.0, 52.0))
		if not _open_ground(p, rects, 2.6, spring, GROVE_MIN_DIST, 1.9, 2.5, true):
			continue
		var crowded := false
		for c in centers:
			if p.distance_to(c) < 7.5:
				crowded = true
				break
		if crowded:
			continue
		centers.append(p)
		var idx := centers.size() - 1
		var gy := _ground(terrain, p)
		var body := StaticBody3D.new()
		body.name = "BambooCollider%02d" % idx
		var cs := CollisionShape3D.new()
		cs.name = "CollisionShape3D"
		var cyl := CylinderShape3D.new()
		cyl.radius = 1.15
		cyl.height = 5.0
		cs.shape = cyl
		body.add_child(cs)
		body.position = Vector3(p.x, gy + 2.5, p.y)
		colliders.add_child(body)
		var count := rng.randi_range(14, 22)
		for k in count:
			var a := rng.randf() * TAU
			var rr := sqrt(rng.randf()) * 2.0
			var sp := p + Vector2(cos(a), sin(a)) * rr
			var sy := _ground(terrain, sp)
			var v := rng.randi() % 3
			var sc := rng.randf_range(0.82, 1.08)
			var yaw := rng.randf() * TAU
			var tilt_x := rng.randf_range(-0.055, 0.055)
			var tilt_z := rng.randf_range(-0.055, 0.055)
			var basis := Basis.from_euler(Vector3(tilt_x, yaw, tilt_z)).scaled(Vector3.ONE * sc)
			var xf := Transform3D(basis, Vector3(sp.x, sy - 0.05, sp.y))
			var tint := Color(rng.randf_range(0.86, 1.08), rng.randf_range(0.9, 1.06), rng.randf_range(0.82, 1.04))
			var custom := Color(sp.x, sy, sp.y, float(heights[v]) * sc)
			batch.add("%d|%d|%d" % [v, floori(sp.x / Batch.CELL), floori(sp.y / Batch.CELL)], xf, tint, custom)
		clusters += 1
	batch.build(holder, "Stalks", meshes, mat, 82.0, true)

# ------------------------------------------------------------------ rocks

static func _rock_mesh(seed_value: int, radius: float, flatten_bottom: float) -> ArrayMesh:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 1.0
	noise.fractal_octaves = 3
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var lat_n := 7
	var lon_n := 10
	var grid := []
	for j in lat_n + 1:
		var v := -PI * 0.5 + PI * float(j) / float(lat_n)
		var row := []
		for i in lon_n + 1:
			var u := TAU * float(i) / float(lon_n)
			var dir := Vector3(cos(v) * cos(u), sin(v), cos(v) * sin(u))
			var n := noise.get_noise_3dv(dir * 1.7) * 0.5 + noise.get_noise_3dv(dir * 3.6) * 0.25 + 0.5
			var r := radius * (0.78 + 0.36 * n)
			var p := dir * r
			if p.y < -radius * flatten_bottom:
				p.y = -radius * flatten_bottom + (p.y + radius * flatten_bottom) * 0.15
			var up := clampf(dir.y * 0.85 + (n - 0.5) * 0.9, 0.0, 1.0)
			var m := smoothstep(0.22, 0.72, up)
			var stone := Color(0.56 + (n - 0.5) * 0.12, 0.54 + (n - 0.5) * 0.10, 0.49 + (n - 0.5) * 0.08)
			var moss := Color(0.30 + (n - 0.5) * 0.10, 0.46 + (n - 0.5) * 0.12, 0.20 + (n - 0.5) * 0.06)
			row.append([p, stone.lerp(moss, m)])
		grid.append(row)
	for j in lat_n:
		for i in lon_n:
			var a: Array = grid[j][i]
			var b: Array = grid[j][i + 1]
			var c: Array = grid[j + 1][i + 1]
			var d: Array = grid[j + 1][i]
			for q in [a, c, b, a, d, c]:
				st.set_color(q[1])
				st.set_uv(Vector2(0.5, 0.5))
				st.set_uv2(Vector2(0.0, 0.0))
				st.add_vertex(q[0])
	st.index()
	st.generate_normals()
	return st.commit()

func _build_boulders(terrain: Terrain3D, rects: Array[Rect2], spring: Vector3) -> void:
	var holder := Node3D.new()
	holder.name = "Boulders"
	add_child(holder)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 3
	var meshes := {}
	var radii := [0.72, 0.5, 0.36]
	for v in radii.size():
		meshes[str(v)] = _rock_mesh(SEED + 40 + v, float(radii[v]), 0.5)
	var batch := Batch.new()
	var placed := 0
	for attempt in 900:
		if placed >= 78:
			break
		var p := Vector2(rng.randf_range(-54.0, 54.0), rng.randf_range(-54.0, 54.0))
		var roll := rng.randf()
		if roll < 0.25 and rects.size() > 0:
			var r: Rect2 = rects[rng.randi() % rects.size()]
			var side := rng.randi_range(0, 3)
			var s := rng.randf()
			var o := rng.randf_range(0.7, 3.0)
			match side:
				0: p = Vector2(r.position.x - o, r.position.y + s * r.size.y)
				1: p = Vector2(r.end.x + o, r.position.y + s * r.size.y)
				2: p = Vector2(r.position.x + s * r.size.x, r.position.y - o)
				_: p = Vector2(r.position.x + s * r.size.x, r.end.y + o)
		elif roll < 0.4 and spring != Vector3.ZERO:
			var a := rng.randf() * TAU
			var rr := rng.randf_range(SPRING_RADIUS + 0.9, SPRING_RADIUS + 4.5)
			p = Vector2(spring.x + cos(a) * rr, spring.z + sin(a) * rr)
		var v := rng.randi() % 3
		var sc := rng.randf_range(0.55, 1.55) if v < 2 else rng.randf_range(0.7, 1.7)
		var rr2 := float(radii[v]) * sc
		if absf(p.x) > PLAY_LIMIT or absf(p.y) > PLAY_LIMIT:
			continue
		if p.length() < 7.0:
			continue
		if absf(p.y - Dressing.track_z(p.x)) < Dressing.TRACK_HALF + rr2 + 0.3:
			continue
		if not _clear_of_ruins(p, rects, rr2 + 0.1):
			continue
		if spring != Vector3.ZERO and p.distance_to(Vector2(spring.x, spring.z)) < SPRING_RADIUS + 0.4 + rr2:
			continue
		if absf(p.x) < 6.0 and p.y < 4.0 and rr2 > 0.6:
			continue
		var gy := _ground(terrain, p)
		var basis := Basis.from_euler(Vector3(rng.randf_range(-0.18, 0.18), rng.randf() * TAU, rng.randf_range(-0.18, 0.18))).scaled(Vector3(sc, sc * rng.randf_range(0.75, 1.05), sc))
		var xf := Transform3D(basis, Vector3(p.x, gy - rr2 * 0.22, p.y))
		var tint := Color(rng.randf_range(0.88, 1.08), rng.randf_range(0.9, 1.08), rng.randf_range(0.86, 1.05))
		batch.add("%d|%d|%d" % [v, floori(p.x / Batch.CELL), floori(p.y / Batch.CELL)], xf, tint, Color(0, 0, 0, 1))
		placed += 1
	batch.build(holder, "Rocks", meshes, _boulder_material(), 68.0, true)

# ------------------------------------------------------------------ ferns and grass

static func _fern_mesh(seed_value: int, height: float, fronds: int) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for f in fronds:
		var ang := TAU * float(f) / float(fronds) + rng.randf_range(-0.22, 0.22)
		var out := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-sin(ang), 0.0, cos(ang))
		var flen := height * rng.randf_range(1.25, 1.75)
		var wmax := height * rng.randf_range(0.16, 0.24)
		var segs := 6
		var rows := []
		for j in segs + 1:
			var t := float(j) / float(segs)
			var radial := flen * t * 0.95
			var yy := height * (0.88 * sin(t * PI * 0.6) * (1.0 - 0.62 * t) + 0.04)
			var w := wmax * (pow(sin(maxf(t, 0.02) * PI), 0.6) * 0.85 + 0.12)
			var droop := w * 0.35
			var c := Vector3(0.0, yy, 0.0) + out * radial
			var l := c - side * w + Vector3(0.0, -droop, 0.0)
			var r := c + side * w + Vector3(0.0, -droop, 0.0)
			var m := c + Vector3(0.0, w * 0.35, 0.0)
			var col_mid := Color(0.20, 0.36, 0.14).lerp(Color(0.30, 0.46, 0.18), t)
			var col_edge := Color(0.24, 0.42, 0.16).lerp(Color(0.38, 0.58, 0.24), t)
			col_mid = col_mid * Color(rng.randf_range(0.92, 1.08), rng.randf_range(0.94, 1.08), 0.96)
			col_edge = col_edge * Color(rng.randf_range(0.92, 1.08), rng.randf_range(0.94, 1.08), 0.96)
			rows.append([[l, col_edge, t], [m, col_mid, t], [r, col_edge, t]])
		for j in segs:
			var ra: Array = rows[j]
			var rb: Array = rows[j + 1]
			# left half and right half of the folded frond
			_quad(st, [ra[0], ra[1], rb[1], rb[0]])
			_quad(st, [ra[1], ra[2], rb[2], rb[1]])
	st.index()
	st.generate_normals()
	return Dressing._lod_mesh(st)

static func _quad(st: SurfaceTool, pts: Array) -> void:
	# pts: [left/bottom, right/bottom, right/top, left/top] each [pos, color, flutter]
	var order := [0, 2, 1, 0, 3, 2]
	for idx in order:
		var q: Array = pts[idx]
		st.set_color(q[1])
		st.set_uv2(Vector2(float(q[2]), 0.0))
		st.set_uv(Vector2(0.5, float(q[2])))
		st.add_vertex(q[0])

static func _grass_mesh(seed_value: int, blades: int, height: float) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for bl in blades:
		var ang := rng.randf() * TAU
		var rr := sqrt(rng.randf()) * 0.2
		var base := Vector3(cos(ang) * rr, 0.0, sin(ang) * rr)
		var out := Vector3(cos(ang + rng.randf_range(-0.7, 0.7)), 0.0, sin(ang + rng.randf_range(-0.7, 0.7)))
		var side := Vector3(-out.z, 0.0, out.x)
		var h := height * rng.randf_range(0.65, 1.2)
		var lean_amt := rng.randf_range(0.12, 0.42)
		var w := rng.randf_range(0.022, 0.042)
		var col_base := Color(0.17, 0.29, 0.10) * rng.randf_range(0.9, 1.1)
		var col_tip := Color(0.42, 0.56, 0.24) * rng.randf_range(0.88, 1.12)
		var segs := 2
		var rows := []
		for j in segs + 1:
			var t := float(j) / float(segs)
			var y := h * t
			var offset := out * (lean_amt * h * t * t)
			var ww := w * (1.0 - t * 0.75)
			var col := col_base.lerp(col_tip, t)
			var c := base + offset + Vector3(0.0, y, 0.0)
			if j == segs:
				rows.append([[c, col, t]])
			else:
				rows.append([[c - side * ww, col, t], [c + side * ww, col, t]])
		for j in segs:
			var ra: Array = rows[j]
			var rb: Array = rows[j + 1]
			if rb.size() == 2:
				_quad(st, [ra[0], ra[1], rb[1], rb[0]])
			else:
				# tip triangle
				for q in [ra[0], rb[0], ra[1]]:
					st.set_color(q[1])
					st.set_uv2(Vector2(float(q[2]), 0.0))
					st.set_uv(Vector2(0.5, float(q[2])))
					st.add_vertex(q[0])
	st.index()
	st.generate_normals()
	return Dressing._lod_mesh(st)

func _build_ferns(terrain: Terrain3D, rects: Array[Rect2], spring: Vector3) -> void:
	var holder := Node3D.new()
	holder.name = "Ferns"
	add_child(holder)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 4
	var meshes := {}
	var heights := [0.62, 0.78, 0.52]
	for v in 3:
		meshes[str(v)] = _fern_mesh(SEED + 50 + v, heights[v], 7)
	var mat := _foliage_material(0.10, 0.025, Color(0.40, 0.58, 0.22), 0.6)
	var batch := Batch.new()
	var placed := 0
	for attempt in 900:
		if placed >= 110:
			break
		var p := Vector2.ZERO
		var roll := rng.randf()
		if roll < 0.35 and rects.size() > 0:
			var r: Rect2 = rects[rng.randi() % rects.size()]
			var side := rng.randi_range(0, 3)
			var s := rng.randf()
			var o := rng.randf_range(0.35, 2.4)
			match side:
				0: p = Vector2(r.position.x - o, r.position.y + s * r.size.y)
				1: p = Vector2(r.end.x + o, r.position.y + s * r.size.y)
				2: p = Vector2(r.position.x + s * r.size.x, r.position.y - o)
				_: p = Vector2(r.position.x + s * r.size.x, r.end.y + o)
		elif roll < 0.5 and spring != Vector3.ZERO:
			var a := rng.randf() * TAU
			var rr := rng.randf_range(SPRING_RADIUS + 0.8, SPRING_RADIUS + 5.0)
			p = Vector2(spring.x + cos(a) * rr, spring.z + sin(a) * rr)
		else:
			p = Vector2(rng.randf_range(-54.0, 54.0), rng.randf_range(-54.0, 54.0))
		if absf(p.x) > PLAY_LIMIT or absf(p.y) > PLAY_LIMIT:
			continue
		if p.length() < 4.0:
			continue
		if absf(p.y - Dressing.track_z(p.x)) < Dressing.TRACK_HALF + 0.4:
			continue
		if not _clear_of_ruins(p, rects, 0.25):
			continue
		if spring != Vector3.ZERO and p.distance_to(Vector2(spring.x, spring.z)) < SPRING_RADIUS + 0.3:
			continue
		var v := rng.randi() % 3
		var sc := rng.randf_range(0.75, 1.3)
		var gy := _ground(terrain, p)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * sc)
		var xf := Transform3D(basis, Vector3(p.x, gy - 0.02, p.y))
		var tint := Color(rng.randf_range(0.85, 1.1), rng.randf_range(0.88, 1.08), rng.randf_range(0.82, 1.05))
		batch.add("%d|%d|%d" % [v, floori(p.x / Batch.CELL), floori(p.y / Batch.CELL)], xf, tint, Color(p.x, gy, p.y, float(heights[v]) * sc))
		placed += 1
	batch.build(holder, "Fronds", meshes, mat, 42.0, false)

func _build_grass(terrain: Terrain3D, rects: Array[Rect2], spring: Vector3) -> void:
	var holder := Node3D.new()
	holder.name = "Grass"
	add_child(holder)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 5
	var meshes := {}
	var heights := [0.44, 0.34, 0.52]
	for v in 3:
		meshes[str(v)] = _grass_mesh(SEED + 60 + v, 10, heights[v])
	var mat := _foliage_material(0.16, 0.03, Color(0.45, 0.55, 0.22), 0.55)
	var batch := Batch.new()
	var placed := 0
	for attempt in 1400:
		if placed >= 480:
			break
		var p := Vector2.ZERO
		var roll := rng.randf()
		if roll < 0.25 and rects.size() > 0:
			var r: Rect2 = rects[rng.randi() % rects.size()]
			var side := rng.randi_range(0, 3)
			var s := rng.randf()
			var o := rng.randf_range(0.25, 2.8)
			match side:
				0: p = Vector2(r.position.x - o, r.position.y + s * r.size.y)
				1: p = Vector2(r.end.x + o, r.position.y + s * r.size.y)
				2: p = Vector2(r.position.x + s * r.size.x, r.position.y - o)
				_: p = Vector2(r.position.x + s * r.size.x, r.end.y + o)
		elif roll < 0.42:
			var x := rng.randf_range(-54.0, 54.0)
			var side_sign := 1.0 if rng.randf() < 0.5 else -1.0
			p = Vector2(x, Dressing.track_z(x) + side_sign * rng.randf_range(Dressing.TRACK_HALF + 0.25, Dressing.TRACK_HALF + 1.8))
		elif roll < 0.52 and spring != Vector3.ZERO:
			var a := rng.randf() * TAU
			var rr := rng.randf_range(SPRING_RADIUS + 0.5, SPRING_RADIUS + 5.5)
			p = Vector2(spring.x + cos(a) * rr, spring.z + sin(a) * rr)
		else:
			p = Vector2(rng.randf_range(-55.0, 55.0), rng.randf_range(-55.0, 55.0))
		if absf(p.x) > PLAY_LIMIT or absf(p.y) > PLAY_LIMIT:
			continue
		if p.length() < 3.0:
			continue
		if absf(p.y - Dressing.track_z(p.x)) < Dressing.TRACK_HALF + 0.15:
			continue
		if not _clear_of_ruins(p, rects, 0.2):
			continue
		if spring != Vector3.ZERO and p.distance_to(Vector2(spring.x, spring.z)) < SPRING_RADIUS + 0.2:
			continue
		var v := rng.randi() % 3
		var sc := rng.randf_range(0.7, 1.35)
		var gy := _ground(terrain, p)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, rng.randf_range(0.8, 1.25) * sc, sc))
		var xf := Transform3D(basis, Vector3(p.x, gy - 0.02, p.y))
		var tint := Color(rng.randf_range(0.85, 1.12), rng.randf_range(0.9, 1.1), rng.randf_range(0.8, 1.05))
		batch.add("%d|%d|%d" % [v, floori(p.x / Batch.CELL), floori(p.y / Batch.CELL)], xf, tint, Color(p.x, gy, p.y, float(heights[v]) * sc))
		placed += 1
	batch.build(holder, "Tufts", meshes, mat, 32.0, false, 6.0)

# ------------------------------------------------------------------ karst peaks

static func _add_pinnacle(st: SurfaceTool, noise: FastNoiseLite, x: float, z: float, base_radius: float, height: float, sides: int, segs: int, col: Color, phase: float, lean_x: float, lean_z: float, floating: bool, under_depth: float) -> void:
	if floating:
		# inverted-cone underside: rings from the tip up to the widest belt
		var u_segs := maxi(4, segs / 2)
		var prev := []
		for j in u_segs + 1:
			var t := float(j) / float(u_segs)
			var y := -under_depth + under_depth * t
			var row := []
			for i in sides + 1:
				var a := TAU * float(i) / float(sides)
				var n := noise.get_noise_3d(cos(a) * 1.3 + phase, y * 0.07, sin(a) * 1.3 + phase * 0.7) * 0.5 + 0.5
				var spur := 1.0 + 0.45 * n + 0.18 * sin(a * 5.0 + phase + y * 0.2)
				var r := base_radius * pow(t, 0.72) * spur
				row.append(Vector3(x + cos(a) * r + lean_x * t, y, z + sin(a) * r + lean_z * t))
			if j > 0:
				for i in sides:
					_pinnacle_quad(st, prev[i], prev[i + 1], row[i + 1], row[i], col)
			prev = row
	# upper pinnacle: steep tower narrowing with height, noise-displaced
	var prev_top := []
	for j in segs:
		var t := float(j) / float(segs)
		var y := -8.0 + (height + 8.0) * t
		var row := []
		for i in sides + 1:
			var a := TAU * float(i) / float(sides)
			var n := noise.get_noise_3d(cos(a) * 1.6 + phase, y * 0.06 + phase * 2.0, sin(a) * 1.6) * 0.5 + 0.5
			var ridge := 1.0 + 0.30 * n + 0.14 * sin(a * 4.0 + phase + y * 0.12)
			var profile := pow(1.0 - t, 0.62) * (1.0 - 0.15 * t) + 0.03
			var r := base_radius * profile * ridge
			row.append(Vector3(x + cos(a) * r + lean_x * t * t, y, z + sin(a) * r + lean_z * t * t))
		if j > 0:
			for i in sides:
				_pinnacle_quad(st, prev_top[i], prev_top[i + 1], row[i + 1], row[i], col)
		prev_top = row
	var top := Vector3(x + lean_x, height, z + lean_z)
	for i in sides:
		_pinnacle_tri(st, prev_top[i], prev_top[i + 1], top, col)

static func _pinnacle_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color) -> void:
	for p in [a, b, c, a, c, d]:
		st.set_color(col)
		st.set_uv(Vector2(p.x + p.z, p.y) * 0.01)
		st.set_uv2(Vector2(0.0, 0.0))
		st.add_vertex(p)

static func _pinnacle_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	for p in [a, b, c]:
		st.set_color(col)
		st.set_uv(Vector2(p.x + p.z, p.y) * 0.01)
		st.set_uv2(Vector2(0.0, 0.0))
		st.add_vertex(p)

static func _peak_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/karst_stone.gdshader")
	m.set_shader_parameter("stone_tex", _stone_texture())
	m.set_shader_parameter("moss_tex", _moss_texture())
	m.set_shader_parameter("stone_scale", 0.045)
	m.set_shader_parameter("moss_scale", 0.10)
	m.set_shader_parameter("moss_amount", 0.62)
	return m

func _build_peaks() -> void:
	var mat := _peak_material()
	var holder := Node3D.new()
	holder.name = "Peaks"
	add_child(holder)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 6
	var rings := [
		{"name": "KarstNear", "count": 17, "rmin": 98.0, "rmax": 134.0, "hmin": 26.0, "hmax": 46.0, "bmin": 9.0, "bmax": 15.0, "sides": 12, "segs": 12},
		{"name": "KarstMid", "count": 15, "rmin": 190.0, "rmax": 284.0, "hmin": 52.0, "hmax": 92.0, "bmin": 18.0, "bmax": 30.0, "sides": 12, "segs": 11},
		{"name": "KarstFar", "count": 14, "rmin": 336.0, "rmax": 476.0, "hmin": 90.0, "hmax": 165.0, "bmin": 30.0, "bmax": 52.0, "sides": 12, "segs": 10},
		{"name": "KarstHorizon", "count": 12, "rmin": 540.0, "rmax": 720.0, "hmin": 120.0, "hmax": 225.0, "bmin": 46.0, "bmax": 78.0, "sides": 10, "segs": 9},
	]
	for ri in rings.size():
		var spec: Dictionary = rings[ri]
		var noise := FastNoiseLite.new()
		noise.seed = SEED + 70 + ri
		noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		noise.frequency = 1.0
		noise.fractal_octaves = 3
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var count: int = spec["count"]
		var offset := rng.randf() * TAU
		for i in count:
			var a := offset + TAU * float(i) / float(count) + rng.randf_range(-0.14, 0.14)
			var radius := rng.randf_range(spec["rmin"], spec["rmax"])
			var h := rng.randf_range(spec["hmin"], spec["hmax"])
			var br := rng.randf_range(spec["bmin"], spec["bmax"])
			var x := cos(a) * radius
			var z := sin(a) * radius
			var tone := rng.randf_range(0.82, 1.05)
			var col := Color(tone, tone * rng.randf_range(0.95, 1.03), tone * rng.randf_range(0.9, 1.0))
			_add_pinnacle(st, noise, x, z, br, h, int(spec["sides"]), int(spec["segs"]), col, rng.randf() * 50.0, rng.randf_range(-br * 0.25, br * 0.25), rng.randf_range(-br * 0.25, br * 0.25), false, 0.0)
		st.index()
		st.generate_normals()
		var mi := MeshInstance3D.new()
		mi.name = String(spec["name"])
		mi.mesh = st.commit()
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(mi)

	# floating peaks: a few tall massifs high over the valley, slow gentle bob
	var float_holder := Node3D.new()
	float_holder.name = "FloatingPeaks"
	add_child(float_holder)
	var float_specs := [
		{"a": -1.48, "r": 122.0, "y": 84.0, "br": 11.0, "h": 30.0, "under": 22.0, "seed": 1},
		{"a": -1.02, "r": 176.0, "y": 112.0, "br": 14.0, "h": 38.0, "under": 26.0, "seed": 2},
		{"a": 0.62, "r": 152.0, "y": 96.0, "br": 12.0, "h": 32.0, "under": 24.0, "seed": 3},
		{"a": 2.42, "r": 194.0, "y": 124.0, "br": 15.0, "h": 40.0, "under": 28.0, "seed": 4},
	]
	for fi in float_specs.size():
		var spec: Dictionary = float_specs[fi]
		var noise := FastNoiseLite.new()
		noise.seed = SEED + 110 + int(spec["seed"])
		noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		noise.frequency = 1.0
		noise.fractal_octaves = 3
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var tone := 0.86 + 0.04 * fi
		_add_pinnacle(st, noise, 0.0, 0.0, float(spec["br"]), float(spec["h"]), 14, 12, Color(tone, tone, tone * 0.94), fi * 13.0 + 3.0, 2.0 - fi, fi * 0.8 - 1.0, true, float(spec["under"]))
		st.index()
		st.generate_normals()
		var mi := MeshInstance3D.new()
		mi.name = "FloatingPeak%d" % fi
		mi.mesh = st.commit()
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var a: float = spec["a"]
		var r: float = spec["r"]
		var base_y: float = spec["y"]
		mi.position = Vector3(cos(a) * r, base_y, sin(a) * r)
		mi.rotation.y = fi * 0.9
		mi.set_meta("base_position", mi.position)
		float_holder.add_child(mi)
		_floaters.append([mi, base_y, fi * 1.7 + 0.4, 1.6 + fi * 0.35, 0.22 + fi * 0.05])
