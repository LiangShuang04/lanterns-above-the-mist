class_name Dressing
## Everything that makes the place look lived-in and old: painted ground, broken concrete
## ruins, rubble, scrap, weeds, far ridges and dust in the air. Nothing here changes the
## game's rules: the ruins keep their exact collision boxes, and the few new solid props
## stay clear of the start area and of every ruin.

const MODELS := "res://assets/polyhaven/models/%s/%s_%s.gltf"
const TEX := "res://assets/polyhaven/textures/%s/%s_%s_1k.%s"
const TRACK_HALF := 1.7
## Layer names world.gd gives the two ground textures this file paints with (rocky gravel
## track and the forest-floor base); terrain assets pack into lower slots when a scan is
## missing, so the control ids are looked up by name, never assumed.
const GROUND_FOREST_LAYER := "forest floor"
const GROUND_ROCKY_LAYER := "rocky"

static var rubble: Array[Transform3D] = []
## where things were put, for the loot: car and barrel-cluster centres (x, z)
static var spots := {"car": [], "barrels": []}

# ---------------------------------------------------------------- ground

## A winding gravel track that crosses the view 9 m in front of the start.
static func track_z(x: float) -> float:
	return -9.0 + 12.0 * sin(x * 0.045) + 4.0 * sin(x * 0.11 + 1.0)

static func dist_to_rect(p: Vector2, r: Rect2) -> float:
	var q := Vector2(clampf(p.x, r.position.x, r.end.x), clampf(p.y, r.position.y, r.end.y))
	return p.distance_to(q)

## Sand piles up against the walls (blended into the terrain, never a patch on top).
static func sand_drifts(terrain: Terrain3D, rects: Array[Rect2]) -> void:
	var n := FastNoiseLite.new()
	n.seed = 5
	n.frequency = 0.4
	for r in rects:
		var g := r.grow(2.0)
		for x in range(floori(g.position.x), ceili(g.end.x) + 1):
			for z in range(floori(g.position.y), ceili(g.end.y) + 1):
				var d := dist_to_rect(Vector2(x, z), r)
				if d <= 0.0 or d > 2.0:
					continue
				var p := Vector3(x, 0, z)
				var add := 0.28 * pow(1.0 - d / 2.0, 2.0) * (0.6 + 0.4 * n.get_noise_2d(x, z))
				terrain.data.set_height(p, terrain.data.get_height(p) + add)

## Terrain texture slot of the named layer, -1 when that layer is not loaded. Same lookup
## as GroundPaint.layer_slots.
static func layer_slot(terrain: Terrain3D, layer_name: String) -> int:
	if terrain == null or terrain.assets == null:
		return -1
	for i in terrain.assets.get_texture_count():
		var t := terrain.assets.get_texture_asset(i)
		if t != null and String(t.name) == layer_name:
			return i
	return -1

## Three scans: sand everywhere, stony hardpan in patches and round the ruins, gravel track.
static func paint_ground(terrain: Terrain3D, rects: Array[Rect2]) -> void:
	if terrain == null or terrain.data == null:
		return
	var forest := layer_slot(terrain, GROUND_FOREST_LAYER)
	if forest < 0:
		return
	var rocky := layer_slot(terrain, GROUND_ROCKY_LAYER)
	if rocky < 0:
		rocky = forest
	var macro := FastNoiseLite.new()
	macro.seed = 21
	macro.frequency = 0.035
	macro.fractal_octaves = 3
	var edge := FastNoiseLite.new()
	edge.seed = 22
	edge.frequency = 0.3
	for x in range(-64, 64):
		for z in range(-64, 64):
			var p := Vector3(x, 0, z)
			var ragged := edge.get_noise_2d(x, z) * 0.18
			var stony := smoothstep(0.12, 0.45, macro.get_noise_2d(x, z) + ragged)
			var near := 99.0
			for r in rects:
				near = minf(near, dist_to_rect(Vector2(x, z), r))
			stony = maxf(stony, (1.0 - smoothstep(1.0, 4.5, near + ragged * 6.0)) * 0.85)
			var track := 1.0 - smoothstep(TRACK_HALF - 0.6, TRACK_HALF + 0.6, absf(z - track_z(x)) + ragged * 2.0)
			if track > 0.02:
				terrain.data.set_control_base_id(p, rocky)
				terrain.data.set_control_overlay_id(p, forest)
				terrain.data.set_control_blend(p, 1.0 - track * (0.45 + 0.25 * (edge.get_noise_2d(x * 0.4, z * 0.4) * 0.5 + 0.5)))
			else:
				terrain.data.set_control_base_id(p, forest)
				terrain.data.set_control_overlay_id(p, rocky)
				terrain.data.set_control_blend(p, stony)

## Light baking: contact shade (sky occlusion) round every ruin and solid prop is computed
## once and stored in the terrain's colour map, so the ground darkens at the foot of things
## at every distance, also where the screen-space AO fades out.
static func bake_contact_shade(terrain: Terrain3D, rects: Array[Rect2], blockers: Array[Vector3]) -> void:
	var dark := {}
	var touch := func(x: int, z: int, v: float) -> void:
		var k := Vector2i(x, z)
		dark[k] = maxf(dark.get(k, 0.0), v)
	for r in rects:
		var reach := 1.2 + 0.25 * maxf(r.size.x, r.size.y)
		var g := r.grow(reach)
		for x in range(floori(g.position.x), ceili(g.end.x) + 1):
			for z in range(floori(g.position.y), ceili(g.end.y) + 1):
				var d := dist_to_rect(Vector2(x, z), r)
				touch.call(x, z, 0.38 * pow(1.0 - clampf(d / reach, 0.0, 1.0), 2.0))
	for b in blockers:
		var reach := b.z * 1.6 + 0.6
		for x in range(floori(b.x - reach), ceili(b.x + reach) + 1):
			for z in range(floori(b.y - reach), ceili(b.y + reach) + 1):
				var d := maxf(0.0, Vector2(x, z).distance_to(Vector2(b.x, b.y)) - b.z * 0.6)
				touch.call(x, z, 0.30 * pow(1.0 - clampf(d / reach, 0.0, 1.0), 2.0))
	for k in dark:
		var p := Vector3(k.x, 0, k.y)
		if absf(p.x) >= 64 or absf(p.z) >= 64:
			continue
		var c := terrain.data.get_color(p)
		var v: float = 1.0 - dark[k]
		terrain.data.set_color(p, Color(c.r * v, c.g * v, c.b * v, c.a))

# ---------------------------------------------------------------- ruins

## Ruin walls and slabs use the temple's pale carved granite: the carved_stone need (CC0
## rock_08, 2 m real size) through ScanLibrary, with a pale albedo tint so the mean stays
## 0.35-0.45. The trim-sheet textures stay bound as the fallback when the scan is not
## fetched (never swapped for an arbitrary wall scan), and vertex colour red marks the rebar
## trim so a ruin stays one mesh, one material, one draw call.
static func ruin_material() -> Material:
	var path := "res://assets/polyhaven/textures/trim_ruin/trim_ruin_%s.png"
	if not ResourceLoader.exists(path % "diff"):
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.46, 0.45, 0.42)
		m.roughness = 0.95
		return m
	var s := ShaderMaterial.new()
	s.shader = load("res://shaders/ruin.gdshader")
	s.set_shader_parameter("albedo_tex", load(path % "diff"))
	s.set_shader_parameter("normal_tex", load(path % "nor_gl"))
	s.set_shader_parameter("arm_tex", load(path % "arm"))
	s.set_shader_parameter("metres", 2.7)
	var stone_alb := ScanLibrary.texture("carved_stone", "albedo")
	var stone_nor := ScanLibrary.texture("carved_stone", "normal")
	if stone_alb != null and stone_nor != null:
		s.set_shader_parameter("stone_albedo", stone_alb)
		s.set_shader_parameter("stone_normal", stone_nor)
		var stone_arm := ScanLibrary.texture("carved_stone", "arm")
		if stone_arm != null:
			s.set_shader_parameter("stone_arm", stone_arm)
		s.set_shader_parameter("stone_scan", 1.0)
		s.set_shader_parameter("scan_metres", ScanLibrary.size_m("carved_stone"))
	s.set_shader_parameter("tint", Color(0.85, 0.84, 0.82))
	s.set_shader_parameter("bump", 2.0)
	return s

## Level of detail + mesh quantisation for generated meshes: meshoptimizer (inside Godot)
## builds the LOD chain, and the vertices are stored compressed (16-bit positions relative to
## the bounding box, octahedral normals and tangents, 16-bit UVs).
static func _lod_mesh(st: SurfaceTool) -> ArrayMesh:
	var im := ImporterMesh.new()
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, st.commit_to_arrays(), [], {}, null, "", Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	im.generate_lods(25.0, 60.0, [])
	return im.get_mesh()

## Replaces the plain box with a broken slab of the same footprint: a jagged, stepped top,
## chipped surfaces, rebar sticking out, rubble at the foot. The collision box is untouched.
static func dress_ruin(body: StaticBody3D, size: Vector3, pillar: bool, mat: Material, index: int, terrain: Terrain3D) -> void:
	var n := FastNoiseLite.new()
	n.seed = 400 + index
	n.frequency = 0.55
	n.fractal_octaves = 2
	var jitter := FastNoiseLite.new()
	jitter.seed = 900 + index
	jitter.frequency = 2.2
	var h := size.y
	var break_depth := h * (0.28 if pillar else 0.55)
	var top := func(x: float, z: float) -> float:
		var along := (x / maxf(size.x, 0.1) + 0.5)  # walls crumble toward one end
		var v := clampf(n.get_noise_2d(x * 1.3, z * 1.3) * 0.5 + 0.5, 0.0, 1.0)
		var b := break_depth * (0.25 + 0.75 * (along if index % 2 == 0 else 1.0 - along)) * smoothstep(0.25, 0.85, v)
		b = floorf(b / 0.14) * 0.14 + b * 0.16  # broken stone breaks in hard steps
		var jag := jitter.get_noise_2d(x * 3.7, z * 3.7) * 0.5 + 0.5
		b += 0.08 * floorf(jag * 3.0) / 3.0 * smoothstep(0.2, 0.8, v)
		return h * 0.5 - b
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cell := 0.22
	var half := size * 0.5
	var lean := (0.018 + 0.02 * jitter.get_noise_1d(index * 13.0)) * (1.0 if index % 2 == 0 else -1.0)
	var shape := func(p: Vector3, nrm: Vector3) -> Vector3:
		var t: float = top.call(p.x, p.z)
		p.y = -half.y + (p.y + half.y) * (t + half.y) / h
		# broken block corners: a hard 45-degree chamfer slices each vertical corner, its
		# depth stepped by noise so the silhouette is chipped and angular, never rounded
		var corner_n := jitter.get_noise_2d(p.y * 2.6 + signf(p.x) * 5.0, signf(p.z) * 9.0 + index) * 0.5 + 0.5
		var cut := floorf((0.06 + 0.42 * corner_n) / 0.07) * 0.07
		cut *= smoothstep(-half.y, half.y * 0.6, p.y)
		var over := (absf(p.x) - half.x) + (absf(p.z) - half.z) + cut
		if over > 0.0:
			p.x -= signf(p.x) * over * 0.5
			p.z -= signf(p.z) * over * 0.5
		# top edges chipped away in stepped bites just below the broken top
		var top_bite := smoothstep(t - 0.30, t, p.y) * (jitter.get_noise_2d(p.x * 3.4, p.z * 3.4 + index * 7.0) * 0.5 + 0.5)
		top_bite = floorf(top_bite * 4.0) / 4.0 * minf(0.14, minf(half.x, half.z) * 0.3)
		p.x -= signf(p.x) * top_bite * absf(nrm.x)
		p.z -= signf(p.z) * top_bite * absf(nrm.z)
		# nothing stands perfectly straight
		p.x += (p.y + half.y) * lean
		# crisp angular chips: quantised steps make flat chipped facets instead of a bulge
		var chip_n := jitter.get_noise_3dv(p * 2.4) * 0.5 + 0.5
		var chip := (floorf(chip_n * 4.0) / 4.0 - 0.5) * 0.045 + jitter.get_noise_3dv(p * 5.1) * 0.006
		return p + nrm * chip
	var faces := [
		[Vector3(1, 0, 0), Vector3(0, 0, -1), Vector3(0, 1, 0)], [Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0)],
		[Vector3(0, 0, 1), Vector3(1, 0, 0), Vector3(0, 1, 0)], [Vector3(0, 0, -1), Vector3(-1, 0, 0), Vector3(0, 1, 0)],
		[Vector3(0, 1, 0), Vector3(1, 0, 0), Vector3(0, 0, -1)]]
	for f in faces:
		var nrm: Vector3 = f[0]
		var u: Vector3 = f[1]
		var v: Vector3 = f[2]
		var ext_u := absf(u.dot(size))
		var ext_v := absf(v.dot(size))
		var nu := maxi(1, ceili(ext_u / cell))
		var nv := maxi(1, ceili(ext_v / cell))
		var origin := nrm * absf(nrm.dot(half)) - u * ext_u * 0.5 - v * ext_v * 0.5
		var grid := []
		for j in nv + 1:
			var row := []
			for i in nu + 1:
				var p: Vector3 = origin + u * ext_u * i / nu + v * ext_v * j / nv
				row.append(shape.call(p, nrm))
			grid.append(row)
		for j in nv:
			for i in nu:
				var a: Vector3 = grid[j][i]
				var b: Vector3 = grid[j][i + 1]
				var c: Vector3 = grid[j + 1][i + 1]
				var d: Vector3 = grid[j + 1][i]
				# hard (per-face) normals: every triangle keeps its own crisp plane normal
				for tri in [[a, c, b], [a, d, c]]:
					var p0: Vector3 = tri[0]
					var p1: Vector3 = tri[1]
					var p2: Vector3 = tri[2]
					var fn := (p1 - p0).cross(p2 - p0).normalized()
					if fn.dot(nrm) < 0.0:
						fn = -fn
					for q in tri:
						st.set_normal(fn)
						st.set_color(Color(0, 0, 0))
						st.set_uv(Vector2(q.dot(u), q.dot(v)))
						st.add_vertex(q)
	# rebar sticking out of the broken top, built into the same mesh (vertex colour red = dark
	# trim: stone or dull aged bronze), so the ruin stays one draw call
	var rng := RandomNumberGenerator.new()
	rng.seed = 77 + index
	var bar := CylinderMesh.new()
	bar.top_radius = 0.009
	bar.bottom_radius = 0.009
	bar.radial_segments = 6
	bar.rings = 1
	bar.cap_top = true
	bar.cap_bottom = false
	for k in (1 if pillar else rng.randi_range(3, 6)):
		var x := rng.randf_range(-half.x * 0.85, half.x * 0.85)
		var z := rng.randf_range(-half.z * 0.5, half.z * 0.5)
		var len := rng.randf_range(0.25, 0.75)
		bar.height = len
		var xf := Transform3D(Basis.from_euler(Vector3(rng.randf_range(-0.45, 0.45), rng.randf() * TAU, rng.randf_range(-0.45, 0.45))), Vector3(x, top.call(x, z) + len * 0.45, z))
		var arr := bar.get_mesh_arrays()
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
		var bar_nrm: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		for i in arr[Mesh.ARRAY_INDEX]:
			st.set_normal((xf.basis * bar_nrm[i]).normalized())
			st.set_color(Color(1, 0, 0))
			st.set_uv(uvs[i])
			st.add_vertex(xf * verts[i])
	st.index()
	st.generate_tangents()
	var mi := MeshInstance3D.new()
	mi.mesh = _lod_mesh(st)
	mi.material_override = mat
	body.add_child(mi)
	var ground := terrain.data.get_height(body.position)
	mi.set_instance_shader_parameter("base_y", ground)
	mi.set_instance_shader_parameter("top_y", body.position.y + half.y)
	mi.set_instance_shader_parameter("shade", 0.95 + 0.025 * (index % 5))
	mi.set_instance_shader_parameter("warm", 0.8 if index % 3 == 2 else 0.0)
	# occlusion culling: tall walls hide what stands behind them (inset, below the broken top)
	if size.y >= 1.8 and maxf(size.x, size.z) >= 2.0:
		var occ := OccluderInstance3D.new()
		var box := BoxOccluder3D.new()
		box.size = Vector3(maxf(0.1, size.x - 0.5), size.y - break_depth - 0.3, maxf(0.1, size.z - 0.5))
		occ.occluder = box
		occ.position.y = -(break_depth + 0.3) * 0.5
		body.add_child(occ)
	# rubble along the foot, collected into one multimesh later
	var count := int(10 + (size.x + size.z) * 4.0)
	for k in count:
		var side := rng.randi_range(0, 3)
		var s := rng.randf_range(-1.0, 1.0)
		var out := absf(rng.randfn(0.0, 0.6)) + 0.1
		var lp := Vector3()
		match side:
			0: lp = Vector3(half.x + out, 0, s * half.z)
			1: lp = Vector3(-half.x - out, 0, s * half.z)
			2: lp = Vector3(s * half.x, 0, half.z + out)
			3: lp = Vector3(s * half.x, 0, -half.z - out)
		var wp := body.transform * lp
		var sc := rng.randf_range(1.0, 4.5) * (1.0 if rng.randf() < 0.8 else 1.6)
		wp.y = terrain.data.get_height(wp) - 0.03 * sc
		rubble.append(Transform3D(Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU)).scaled(Vector3.ONE * sc), wp))

# ---------------------------------------------------------------- props

static var _mesh_cache := {}
static var _scene_cache := {}

## Held here: a PackedScene nobody references is freed, and the next load reads the disk again.
static func _scene(slug: String) -> PackedScene:
	if _scene_cache.has(slug):
		return _scene_cache[slug]
	_scene_cache[slug] = _find_scene(slug)
	return _scene_cache[slug]

static func _find_scene(slug: String) -> PackedScene:
	for kind in ["lite", "1k"]:
		var p := MODELS % [slug, slug, kind]
		if ResourceLoader.exists(p):
			return load(p)
	return null

## True when the prop has geometry: a downloaded Megascans scan first, else the Poly Haven model.
static func _has_model(slug: String) -> bool:
	return not ScanLibrary.meshes(slug).is_empty() or _scene(slug) != null

## The meshes of a scan with their transform inside it (cached: each scan is opened once).
static func _meshes(slug: String) -> Array:
	if _mesh_cache.has(slug):
		return _mesh_cache[slug]
	var out := []
	var scan_meshes := ScanLibrary.meshes(slug)
	if not scan_meshes.is_empty():
		for e in scan_meshes:
			out.append([e["mesh"], e["local"]])
	else:
		var scene := _scene(slug)
		if scene:
			var root: Node3D = scene.instantiate()
			for m in root.find_children("*", "MeshInstance3D", true, false):
				var x := Transform3D.IDENTITY
				var node: Node = m
				while node != root:
					x = (node as Node3D).transform * x
					node = node.get_parent()
				out.append([m.mesh, x])
			root.free()
	if ScanLibrary.is_rock(slug):
		for i in out.size():
			var src_mesh: Mesh = out[i][0]
			if src_mesh == null:
				continue
			var dry_mesh: Mesh = src_mesh.duplicate() as Mesh
			if dry_mesh == null:
				continue
			for s in dry_mesh.get_surface_count():
				var mat: Material = src_mesh.surface_get_material(s)
				if mat == null:
					mat = dry_mesh.surface_get_material(s)
				if mat != null:
					dry_mesh.surface_set_material(s, ScanLibrary.dry_rock(mat))
			out[i][0] = dry_mesh
	_mesh_cache[slug] = out
	return out

## Batching, frustum culling and LOD for everything scattered: every copy of a mesh goes
## into a MultiMesh per 16 m cell, so one draw call draws a whole cell, cells outside the
## view are culled, and each cell picks its own level of detail from the mesh's LODs.
class Batch:
	const CELL := 16.0
	var groups := {}

	## opts: shadow (bool), range (m), foliage (ShaderMaterial or null), impostor (bool)
	func add(key: String, mesh: Mesh, local: Transform3D, xf: Transform3D, color := Color(1, 1, 1), opts := {}, base := Vector4()) -> void:
		if not groups.has(key):
			groups[key] = {"mesh": mesh, "local": local, "xf": [], "color": [], "base": [], "opts": opts}
		var g: Dictionary = groups[key]
		g.xf.append(xf)
		g.color.append(color)
		g.base.append(base)

	func build(parent: Node) -> void:
		for key in groups:
			var g: Dictionary = groups[key]
			var opts: Dictionary = g.opts
			var mesh: Mesh = _prepare(g.mesh, opts)
			var cells := {}
			for i in g.xf.size():
				var o: Vector3 = (g.xf[i] as Transform3D).origin
				var c := Vector2i(floori(o.x / CELL), floori(o.z / CELL))
				if not cells.has(c):
					cells[c] = []
				cells[c].append(i)
			for c in cells:
				var idx: Array = cells[c]
				var mm := MultiMesh.new()
				mm.transform_format = MultiMesh.TRANSFORM_3D
				mm.use_colors = true
				mm.use_custom_data = true
				mm.mesh = mesh
				mm.instance_count = idx.size()
				for k in idx.size():
					var i: int = idx[k]
					mm.set_instance_transform(k, g.xf[i] * g.local)
					mm.set_instance_color(k, g.color[i])
					mm.set_instance_custom_data(k, Color(g.base[i].x, g.base[i].y, g.base[i].z, g.base[i].w))
				var mmi := MultiMeshInstance3D.new()
				mmi.name = "%s_%d_%d" % [key, c.x, c.y]
				mmi.multimesh = mm
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if opts.get("shadow", true) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				mmi.visibility_range_end = opts.get("range", 90.0)
				mmi.visibility_range_end_margin = 8.0
				mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
				parent.add_child(mmi)
				if opts.get("impostor", false):
					_impostor_cell(parent, mmi.name, g, idx, opts)

	## Tint per copy through the instance colour; foliage gets the foliage shader.
	func _prepare(source: Mesh, opts: Dictionary) -> Mesh:
		var mesh: Mesh = source.duplicate()
		for s in mesh.get_surface_count():
			var m := mesh.surface_get_material(s) as StandardMaterial3D
			if m == null:
				continue
			if opts.get("foliage") != null:
				var f: ShaderMaterial = (opts.foliage as ShaderMaterial).duplicate()
				f.set_shader_parameter("albedo_tex", m.albedo_texture)
				f.set_shader_parameter("normal_tex", m.normal_texture)
				mesh.surface_set_material(s, f)
			else:
				m = m.duplicate()
				m.vertex_color_use_as_albedo = true
				mesh.surface_set_material(s, m)
		return mesh

	## Billboard impostors: past 30 m a shrub is one camera-facing card painted from the
	## real shrub (see Dressing.impostor_texture), 2 triangles instead of thousands.
	func _impostor_cell(parent: Node, name: String, g: Dictionary, idx: Array, opts: Dictionary) -> void:
		var card: Array = opts.impostor_card  # [QuadMesh, height offset]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = card[0]
		mm.instance_count = idx.size()
		for k in idx.size():
			var i: int = idx[k]
			var xf: Transform3D = g.xf[i]
			var s := xf.basis.get_scale().x
			mm.set_instance_transform(k, Transform3D(Basis().scaled(Vector3.ONE * s), xf.origin))
			mm.set_instance_color(k, g.color[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = name + "_far"
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_begin = opts.get("range", 30.0) - 2.0
		mmi.visibility_range_begin_margin = 4.0
		mmi.visibility_range_end = 140.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		parent.add_child(mmi)

## Paints one shrub variant once into a texture with an orthographic camera (albedo only,
## the card is lit in the scene like the real shrub). Returns [card mesh, viewport].
static func impostor_card(world: Node, mesh: Mesh, local: Transform3D, centre: Vector3) -> Array:
	var aabb: AABB = local * mesh.get_aabb()
	var side := maxf(aabb.size.x, maxf(aabb.size.y, aabb.size.z)) * 1.04
	var vp := SubViewport.new()
	vp.size = Vector2i(256, 256)
	vp.transparent_bg = true
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.transform = local
	for s in mesh.get_surface_count():
		var src := mesh.surface_get_material(s) as StandardMaterial3D
		if src:
			var m: StandardMaterial3D = src.duplicate()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mi.set_surface_override_material(s, m)
	vp.add_child(mi)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = side
	cam.position = Vector3(aabb.get_center().x, aabb.position.y + side * 0.5, aabb.end.z + 5.0)
	cam.near = 0.1
	cam.far = 20.0 + aabb.size.z
	vp.add_child(cam)
	world.add_child(vp)
	var quad := QuadMesh.new()
	quad.size = Vector2(side, side)
	quad.center_offset = Vector3(0, side * 0.5 + (aabb.position.y - centre.y), 0)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = vp.get_texture()
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	mat.alpha_scissor_threshold = 0.45
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	mat.billboard_keep_scale = true
	mat.backlight_enabled = true
	mat.backlight = Color(0.35, 0.28, 0.12)
	mat.roughness = 1.0
	quad.material = mat
	return [quad, vp]

## Tree shading for the shrubs and weeds: wind sway rising with height, normals pushed out
## from the middle of the bush so it shades as one volume, light through the leaves.
static func foliage_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/foliage.gdshader")
	return m

class Placer:
	var terrain: Terrain3D
	var rects: Array[Rect2]
	var rng := RandomNumberGenerator.new()
	var solid: Array[Vector3] = []  # x, z, radius of props that block the player
	var shade: Array[Vector3] = []  # x, z, radius of everything that darkens the ground (light bake)

	## Solid props stay away from the start (the tests walk 10 m from it), from every ruin
	## (the tests walk up to the nearest one), from the walls and from each other.
	func free_for_solid(p: Vector2, radius: float) -> bool:
		if p.length() < 16.0 or absf(p.x) > 56.0 or absf(p.y) > 56.0:
			return false
		if absf(p.y - Dressing.track_z(p.x)) < Dressing.TRACK_HALF + radius:
			return false
		for r in rects:
			if Dressing.dist_to_rect(p, r) < 5.0 + radius:
				return false
		for s in solid:
			if p.distance_to(Vector2(s.x, s.y)) < s.z + radius + 1.0:
				return false
		return true

	func ground(p: Vector2, sink := 0.0) -> Vector3:
		return Vector3(p.x, terrain.data.get_height(Vector3(p.x, 0, p.y)) - sink, p.y)

	func normal(p: Vector2) -> Vector3:
		var e := 0.5
		var hx := terrain.data.get_height(Vector3(p.x + e, 0, p.y)) - terrain.data.get_height(Vector3(p.x - e, 0, p.y))
		var hz := terrain.data.get_height(Vector3(p.x, 0, p.y + e)) - terrain.data.get_height(Vector3(p.x, 0, p.y - e))
		return Vector3(-hx, 2.0 * e, -hz).normalized()

	func pick_solid(radius: float, near := Vector2.INF, spread := 6.0) -> Vector2:
		for attempt in 300:
			var p := Vector2(rng.randf_range(-55, 55), rng.randf_range(-55, 55)) if near == Vector2.INF else near + Vector2(rng.randfn(0, spread), rng.randfn(0, spread))
			if free_for_solid(p, radius):
				solid.append(Vector3(p.x, p.y, radius))
				shade.append(Vector3(p.x, p.y, radius))
				return p
		return Vector2.INF

	## A point at the foot of a random ruin (decoration only, never solid).
	func by_ruin(out := 0.6) -> Vector2:
		var r: Rect2 = rects[rng.randi() % rects.size()]
		var side := rng.randi_range(0, 3)
		var s := rng.randf()
		var o := rng.randf_range(0.15, out)
		match side:
			0: return Vector2(r.position.x - o, r.position.y + s * r.size.y)
			1: return Vector2(r.end.x + o, r.position.y + s * r.size.y)
			2: return Vector2(r.position.x + s * r.size.x, r.position.y - o)
			_: return Vector2(r.position.x + s * r.size.x, r.end.y + o)

	func lie(p: Vector2, yaw: float, sink: float, scale := 1.0, tilt := 0.0) -> Transform3D:
		var up := normal(p)
		var b := Basis(Vector3.UP, yaw)
		b = Basis(Vector3.UP.cross(up).normalized(), Vector3.UP.angle_to(up)) * b if up.angle_to(Vector3.UP) > 0.01 else b
		if tilt != 0.0:
			b = b * Basis(Vector3.RIGHT, tilt)
		return Transform3D(b.scaled(Vector3.ONE * scale), ground(p, sink))

## A scanned prop: its meshes go into the batch; if it blocks the player it gets a bare
## collision body (no visual node of its own).
static func _place(parent: Node, B: Batch, slug: String, xf: Transform3D, collider: Shape3D = null, shape_offset := Vector3.ZERO, tint := Color(1, 1, 1), opts := {}) -> void:
	var meshes := _meshes(slug)
	for i in meshes.size():
		B.add("%s%d" % [slug, i], meshes[i][0], meshes[i][1], xf, tint, opts)
	if collider:
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		cs.shape = collider
		cs.position = shape_offset
		body.add_child(cs)
		body.transform = xf
		parent.add_child(body)

static func scatter(world: Node3D, terrain: Terrain3D, rects: Array[Rect2]) -> Array[Vector3]:
	var props := Node3D.new()
	props.name = "Props"
	world.add_child(props)
	var B := Batch.new()
	var P := Placer.new()
	P.terrain = terrain
	P.rects = rects
	P.rng.seed = 2024
	var rng := P.rng
	var stone := {"shadow": false, "range": 45.0}
	var rock_meshes := _meshes("rock_07")
	# many small things: rubble at the ruins, pebbles and stones everywhere (27)
	if not rock_meshes.is_empty():
		var stones := rubble.duplicate()
		for i in 700:
			var p := Vector2(rng.randf_range(-58, 58), rng.randf_range(-58, 58))
			if rng.randf() < 0.5:
				p = P.by_ruin(4.0)
			var sc := rng.randf_range(0.25, 1.4) if rng.randf() < 0.85 else rng.randf_range(1.5, 3.0)
			stones.append(P.lie(p, rng.randf() * TAU, 0.025 * sc, sc, rng.randf_range(-0.5, 0.5)))
		var tint := Color(0.78, 0.76, 0.74)
		for xf in stones:
			# pebbles cast no shadow (contact shade covers them) and fade out early
			var big: bool = (xf as Transform3D).basis.get_scale().x > 1.4
			_place(props, B, "rock_07", xf, null, Vector3.ZERO, tint * rng.randf_range(0.9, 1.08), {"shadow": true, "range": 90.0} if big else stone)
	# dry weeds and scrub where nobody walks: ruin feet, the track's edges, the open plain (28)
	_plants(world, B, P, "weed_plant_02", 150, 0.7, 1.5, Color(0.95, 0.80, 0.55), 0.5, false)
	_plants(world, B, P, "shrub_02", 70, 0.25, 0.55, Color(0.78, 0.66, 0.45), 0.3, true)
	# fallen slabs of the same broken concrete in the middle distance; solid, so kept clear
	var concrete := ruin_material()
	for i in 16:
		var size := Vector3(rng.randf_range(1.2, 3.5), rng.randf_range(0.25, 0.6), rng.randf_range(0.8, 2.0))
		var p := P.pick_solid(size.x * 0.5 + 0.3)
		if p == Vector2.INF:
			continue
		var slab := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = size
		cs.shape = box
		slab.add_child(cs)
		slab.transform = P.lie(p, rng.randf() * TAU, size.y * 0.5 - size.y * 0.45, 1.0, rng.randf_range(-0.12, 0.12))
		slab.position.y += size.y * 0.5 - 0.08
		props.add_child(slab)
		dress_ruin(slab, size, false, concrete, 100 + i, terrain)
	# lying scrap that does not block: branches, logs, tyres, jerrycans
	for i in (18 if _has_model("dry_branches_medium_01") else 0):
		var p := P.by_ruin(1.2) if rng.randf() < 0.6 else Vector2(rng.randf_range(-55, 55), rng.randf_range(-55, 55))
		_place(props, B, "dry_branches_medium_01", P.lie(p, rng.randf() * TAU, 0.05, rng.randf_range(0.8, 1.3)), null, Vector3.ZERO, Color(1, 1, 1), {"range": 60.0})
	for i in (6 if _has_model("dead_tree_trunk") else 0):
		var p := Vector2(rng.randf_range(-52, 52), rng.randf_range(-52, 52))
		if p.length() < 8.0:
			continue
		_place(props, B, "dead_tree_trunk", P.lie(p, rng.randf() * TAU, 0.08, rng.randf_range(0.8, 1.2)))
	for i in (14 if _has_model("old_tyre") else 0):
		var p := P.by_ruin(0.5) if rng.randf() < 0.5 else Vector2(rng.randf_range(-55, 55), rng.randf_range(-55, 55))
		if p.length() < 3.0:
			continue
		var flat := rng.randf() < 0.6
		# the scan stands upright; lay most of them down, half buried
		_place(props, B, "old_tyre", P.lie(p, rng.randf() * TAU, 0.06 if flat else 0.12, 1.0, PI * 0.5 + rng.randf_range(-0.15, 0.15) if flat else rng.randf_range(-0.3, 0.3)), null, Vector3.ZERO, Color(1, 1, 1), {"range": 70.0})
	# solid things the player walks around: boulders, a half-buried car, barrels, barriers
	for i in (7 if _has_model("namaqualand_boulder_02") else 0):
		var p := P.pick_solid(1.6)
		if p == Vector2.INF:
			continue
		var sc := rng.randf_range(0.8, 1.6)
		var box := BoxShape3D.new()
		box.size = Vector3(2.0, 0.9, 1.0) * sc
		_place(props, B, "namaqualand_boulder_02", P.lie(p, rng.randf() * TAU, 0.25 * sc, sc), box, Vector3(0, 0.45 * sc, 0))
	var car_spots: Array[Vector2] = []
	for i in (2 if _has_model("covered_car") else 0):
		var x := rng.randf_range(-40, 40) * (1 if i == 0 else -1)
		var p := P.pick_solid(2.6, Vector2(x, track_z(x) + 5.0), 3.0)
		if p == Vector2.INF:
			continue
		car_spots.append(p)
		spots.car.append(p)
		var box := BoxShape3D.new()
		box.size = Vector3(1.8, 1.5, 4.4)
		_place(props, B, "covered_car", P.lie(p, rng.randf() * TAU, 0.22, 1.0, rng.randf_range(-0.04, 0.04)), box, Vector3(0, 0.75, 0))
	for i in (6 if _has_model("metal_jerrycan") else 0):
		if car_spots.is_empty():
			break
		var p: Vector2 = car_spots[i % car_spots.size()] + Vector2(rng.randfn(0, 2.2), rng.randfn(0, 2.2))
		_place(props, B, "metal_jerrycan", P.lie(p, rng.randf() * TAU, 0.02, 1.0, PI * 0.5 if rng.randf() < 0.4 else 0.0), null, Vector3.ZERO, Color(1, 1, 1), {"range": 50.0})
	for cluster in (3 if _has_model("Barrel_01") else 0):
		var c := P.pick_solid(2.5)
		if c == Vector2.INF:
			continue
		P.solid.pop_back()
		spots.barrels.append(c)
		for k in rng.randi_range(2, 4):
			var p := P.pick_solid(0.35, c, 1.0)
			if p == Vector2.INF:
				continue
			var cyl := CylinderShape3D.new()
			cyl.radius = 0.29
			cyl.height = 0.88
			var tipped := rng.randf() < 0.3
			var xf := P.lie(p, rng.randf() * TAU, 0.05 if not tipped else 0.0, 1.0, PI * 0.5 if tipped else rng.randf_range(-0.06, 0.06))
			if tipped:
				xf.origin.y += 0.26
			_place(props, B, "Barrel_01", xf, cyl, Vector3(0, 0.44, 0), Color(0.55, 0.50, 0.46).lerp(Color(0.75, 0.62, 0.5), rng.randf()))
	if _has_model("concrete_road_barrier"):
		var x0 := rng.randf_range(18, 30)
		for k in 7:
			var x := x0 + k * 1.75 + rng.randf_range(-0.2, 0.2)
			var z := track_z(x) - TRACK_HALF - 1.4
			var p := Vector2(x, z)
			if not P.free_for_solid(p, 0.9) or rng.randf() < 0.15:
				continue
			P.solid.append(Vector3(p.x, p.y, 0.9))
			P.shade.append(Vector3(p.x, p.y, 0.9))
			var slope := track_z(x + 0.5) - track_z(x - 0.5)
			var box := BoxShape3D.new()
			box.size = Vector3(1.55, 0.83, 0.64)
			var fallen := k == 4
			_place(props, B, "concrete_road_barrier", P.lie(p, -atan(slope) + rng.randf_range(-0.12, 0.12), 0.06, 1.0, PI * 0.5 if fallen else rng.randf_range(-0.05, 0.05)), box, Vector3(0, 0.42, 0))
	# CC0 scan props (only when fetched; with no CC0 files these loops add nothing and the
	# random draws above stay exactly as they were): roots, moss, herbs, jars, pots, bucket, fire pit
	for i in (12 if _has_model("tree_roots") else 0):
		var p := P.by_ruin(1.6)
		if p.length() < 5.0:
			continue
		_place(props, B, "tree_roots", P.lie(p, rng.randf() * TAU, 0.05, rng.randf_range(0.7, 1.1)), null, Vector3.ZERO, Color(1, 1, 1), {"range": 60.0})
	for i in (16 if _has_model("moss_patch") else 0):
		var p := P.by_ruin(1.0)
		if p.length() < 3.0:
			continue
		_place(props, B, "moss_patch", P.lie(p, rng.randf() * TAU, 0.03, rng.randf_range(0.8, 1.6)), null, Vector3.ZERO, Color(0.85, 0.95, 0.82), {"shadow": false, "range": 50.0})
	_plants(world, B, P, "herbs", 48, 0.3, 0.6, Color(0.85, 0.95, 0.75), 0.35, false)
	for i in (12 if _has_model("pottery") else 0):
		var p := P.by_ruin(0.9)
		if p.length() < 3.0:
			continue
		_place(props, B, "pottery", P.lie(p, rng.randf() * TAU, 0.02, rng.randf_range(0.8, 1.2)), null, Vector3.ZERO, Color(1, 1, 1), {"range": 45.0})
	for i in (7 if _has_model("brass_pot") else 0):
		var p := P.by_ruin(0.9)
		if p.length() < 3.0:
			continue
		_place(props, B, "brass_pot", P.lie(p, rng.randf() * TAU, 0.02, rng.randf_range(0.8, 1.2)), null, Vector3.ZERO, Color(0.95, 0.88, 0.72), {"range": 45.0})
	for i in (7 if _has_model("bucket") else 0):
		var p := P.by_ruin(1.1)
		if p.length() < 3.0:
			continue
		_place(props, B, "bucket", P.lie(p, rng.randf() * TAU, 0.02, rng.randf_range(0.8, 1.1)), null, Vector3.ZERO, Color(1, 1, 1), {"range": 45.0})
	for i in (4 if _has_model("fire_pit") else 0):
		var p := P.by_ruin(2.0)
		if p.length() < 5.0:
			continue
		_place(props, B, "fire_pit", P.lie(p, rng.randf() * TAU, 0.02, rng.randf_range(0.9, 1.2)), null, Vector3.ZERO, Color(1, 1, 1), {"range": 60.0})
	B.build(props)
	return P.shade

static func _plants(world: Node, B: Batch, P: Placer, slug: String, count: int, smin: float, smax: float, tint: Color, ruin_share: float, impostor: bool) -> void:
	var variants := _meshes(slug).map(func(e): return e.duplicate())  # copies: the cache stays clean
	if variants.is_empty():
		return
	var rng := P.rng
	var foliage := foliage_material()
	for v in variants.size():
		var local: Transform3D = variants[v][1]
		var aabb: AABB = local * (variants[v][0] as Mesh).get_aabb()
		variants[v].append(Vector3(aabb.get_center().x, aabb.position.y, aabb.get_center().z))
		variants[v].append(aabb.size.y)
		var opts := {"shadow": impostor, "range": 32.0 if impostor else 40.0, "foliage": foliage}
		if impostor:
			opts["impostor"] = true
			opts["impostor_card"] = impostor_card(world, variants[v][0], local, variants[v][2])
		variants[v].append(opts)
	for i in count:
		var p: Vector2
		var roll := rng.randf()
		if roll < ruin_share:
			p = P.by_ruin(1.2)
		elif roll < ruin_share + 0.25:
			var x := rng.randf_range(-55, 55)
			p = Vector2(x, track_z(x) + (TRACK_HALF + rng.randf_range(0.1, 1.2)) * (1 if rng.randf() < 0.5 else -1))
		else:
			p = Vector2(rng.randf_range(-58, 58), rng.randf_range(-58, 58))
		if p.length() < 3.0:
			continue
		var v := rng.randi() % variants.size()
		# The variants sit side by side in the scan; centre each one on its own spot.
		var centre: Vector3 = variants[v][2]
		var sc := rng.randf_range(smin, smax)
		var xf := P.lie(p, rng.randf() * TAU, 0.03, sc)
		var shade := tint * rng.randf_range(0.85, 1.1)
		B.add("%s%d" % [slug, v], variants[v][0], Transform3D(Basis(), -centre) * variants[v][1], xf, shade, variants[v][4], Vector4(xf.origin.x, xf.origin.y, xf.origin.z, variants[v][3] * sc))

# ---------------------------------------------------------------- far ridges (22)

## Receding ridge rings beyond the karst horizon: each spec is one silhouette layer with its
## own seed, noise frequencies, resolution, aerial-perspective haze and foot-mist height.
## Radius/depth/height are metres; noise_scale sets the world-space detail size in the shader;
## f1 is the broad-mass frequency, fm a slower mass-height noise, f2/f3 the (small-share)
## ridged and fine crag frequencies; flat picks how many masses get flat-topped mesas and
## crest_lo/crest_span set the crest height band. Every layer differs in all of them.
const RIDGE_SPECS := [
	{"radius": 860.0, "depth": 120.0, "height": 185.0, "seed": 311.0, "segs": 1040, "rows": 12, "haze": 0.10, "mist_top": 36.0, "noise_scale": 0.016, "f1": 1.5, "f2": 2.8, "f3": 8.6, "fm": 0.8, "flat": 0.85, "crest_lo": 0.34, "crest_span": 0.66},
	{"radius": 1400.0, "depth": 190.0, "height": 300.0, "seed": 733.0, "segs": 800, "rows": 11, "haze": 0.23, "mist_top": 52.0, "noise_scale": 0.010, "f1": 1.7, "f2": 3.0, "f3": 9.8, "fm": 0.7, "flat": 0.6, "crest_lo": 0.30, "crest_span": 0.70},
	{"radius": 2150.0, "depth": 280.0, "height": 440.0, "seed": 1291.0, "segs": 560, "rows": 10, "haze": 0.37, "mist_top": 76.0, "noise_scale": 0.0065, "f1": 1.9, "f2": 3.4, "f3": 11.2, "fm": 0.9, "flat": 0.7, "crest_lo": 0.36, "crest_span": 0.64},
	{"radius": 3000.0, "depth": 400.0, "height": 640.0, "seed": 2017.0, "segs": 380, "rows": 9, "haze": 0.52, "mist_top": 110.0, "noise_scale": 0.0045, "f1": 1.5, "f2": 2.6, "f3": 9.0, "fm": 0.5, "flat": 0.5, "crest_lo": 0.28, "crest_span": 0.72},
]
const RIDGE_BASE_Y := -45.0
const RIDGE_SHADER := "res://shaders/far_ridge.gdshader"

## Builds the "FarRidges" driver node under world with four ridge rings, each one draw call
## sharing shaders/far_ridge.gdshader. The driver follows the day/night fog colour and the
## graphics quality preset.
static func far_ridges(world: Node3D) -> void:
	var path := TEX % ["rocky_terrain_02", "rocky_terrain_02", "diff", "jpg"]
	var rock_tex: Texture2D = ScanLibrary.texture("rocky_terrain_02", "albedo")
	if rock_tex == null and ResourceLoader.exists(path):
		rock_tex = load(path)
	# The ridges take the CC0 cliff scan (rock_cliff / rock_surface) when it is fetched; with no
	# CC0 files the old rocky terrain scan is used instead, and with neither the ridge shader
	# keeps its procedural rock detail alone.
	var scan_mat: BaseMaterial3D = ScanLibrary.triplanar_material("rock_cliff", Color(0.86, 0.82, 0.78))
	if scan_mat == null:
		scan_mat = ScanLibrary.triplanar_material("rock_surface", Color(0.86, 0.82, 0.78))
	var cliff_tex: Texture2D = rock_tex
	if scan_mat != null and scan_mat.albedo_texture != null:
		cliff_tex = scan_mat.albedo_texture
	var old := world.get_node_or_null("FarRidges")
	if old != null:
		world.remove_child(old)
		old.queue_free()
	var shader: Shader = load(RIDGE_SHADER)
	var driver := FarRidgeDriver.new()
	driver.name = "FarRidges"
	for i in RIDGE_SPECS.size():
		var spec: Dictionary = RIDGE_SPECS[i]
		var built := _ridge_mesh(spec)
		var mesh: ArrayMesh = built[0]
		var samples: PackedFloat32Array = built[1]
		var mi := MeshInstance3D.new()
		mi.name = "Layer%d" % i
		mi.mesh = mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		var m := ShaderMaterial.new()
		m.shader = shader
		m.set_shader_parameter("haze", float(spec["haze"]))
		m.set_shader_parameter("mist_top", float(spec["mist_top"]))
		m.set_shader_parameter("seed", float(spec["seed"]))
		m.set_shader_parameter("noise_scale", float(spec["noise_scale"]))
		m.set_shader_parameter("mist_strength", 0.85)
		m.set_shader_parameter("detail", 1.0)
		if cliff_tex != null:
			m.set_shader_parameter("cliff_tex", cliff_tex)
			m.set_shader_parameter("cliff_mix", 1.0)
			m.set_shader_parameter("cliff_scale", 1.0 / (55.0 * float(i + 1)))
			m.set_shader_parameter("cliff_tint", Vector3(0.86, 0.82, 0.78))
		mi.material_override = m
		mi.set_meta("ridge_layer", i)
		mi.set_meta("ridge_radius", float(spec["radius"]))
		mi.set_meta("ridge_haze", float(spec["haze"]))
		mi.set_meta("ridge_crest", samples)
		driver.add_child(mi)
		driver.layers.append(mi)
		driver.mats.append(m)
	world.add_child(driver)

## Builds one ridge ring: the crest line comes from a layered noise profile (broad masses +
## a slower mass-height noise + a small share of ridged/fine crags), some masses get
## flat-topped mesas and the rest rounded domes, the slope carries spurs and ribs so the
## normals vary, and vertices keep explicit inward/up normals and UV (u = angle fraction,
## v = 0 foot .. 1 crest). Returns [ArrayMesh, crest height samples for checks].
static func _ridge_mesh(spec: Dictionary) -> Array:
	var radius: float = float(spec["radius"])
	var depth: float = float(spec["depth"])
	var height: float = float(spec["height"])
	var seed_v: float = float(spec["seed"])
	var segs: int = int(spec["segs"])
	var rows: int = int(spec["rows"])
	var f1: float = float(spec["f1"])
	var f2: float = float(spec["f2"])
	var f3: float = float(spec["f3"])
	var fm: float = float(spec.get("fm", 1.0))
	var flat_amount: float = float(spec.get("flat", 0.6))
	var crest_lo: float = float(spec.get("crest_lo", 0.30))
	var crest_span: float = float(spec.get("crest_span", 0.70))
	var profile_noise := FastNoiseLite.new()
	profile_noise.seed = int(seed_v)
	profile_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	profile_noise.frequency = 1.0
	var char_noise := FastNoiseLite.new()
	char_noise.seed = int(seed_v) + 197
	char_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	char_noise.frequency = 1.0
	var bump_noise := FastNoiseLite.new()
	bump_noise.seed = int(seed_v) + 97
	bump_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	bump_noise.fractal_octaves = 2
	bump_noise.frequency = 1.0
	var off_x := fposmod(seed_v * 0.137, 17.0)
	var off_y := fposmod(seed_v * 0.291, 23.0)
	var stride := maxi(1, segs / 64)
	var crest := PackedFloat32Array()
	crest.resize(segs)
	var samples := PackedFloat32Array()
	for i in segs:
		var a := TAU * float(i) / float(segs)
		var ca := cos(a)
		var sa := sin(a)
		# Broad masses dominate the silhouette; a slower second noise lifts and lowers
		# whole masses so neighbouring mountains sit at clearly different heights.
		var low := profile_noise.get_noise_2d(ca * f1 + off_x, sa * f1 + off_y) * 0.5 + 0.5
		var mass := profile_noise.get_noise_2d(ca * fm + off_y + 5.3, sa * fm + off_x - 2.9) * 0.5 + 0.5
		# The ridged and fine terms keep a small share (halved-to-thirded frequencies,
		# about a third of the old weight): crag accents, not a saw blade.
		var ridged := 1.0 - absf(profile_noise.get_noise_2d(ca * f2 + off_y, sa * f2 + off_x))
		var fine := profile_noise.get_noise_2d(ca * f3 + 7.7, sa * f3 + 3.1) * 0.5 + 0.5
		var profile := pow(clampf(low, 0.0, 1.0), 1.15) * 0.62 + clampf(mass, 0.0, 1.0) * 0.24 + pow(clampf(ridged, 0.0, 1.0), 2.0) * 0.04 + (fine - 0.5) * 0.05
		# Crest character per mass: a very slow selector turns some masses into
		# flat-topped mesas and leaves the rest as rounded domes.
		var ch := char_noise.get_noise_2d(ca * 0.7 + 4.1, sa * 0.7 - 6.3)
		var flat_mix := smoothstep(0.05, 0.55, ch) * flat_amount
		var rounded := profile * profile * (3.0 - 2.0 * profile)
		var plateau := smoothstep(0.30, 0.64, profile)
		profile = lerpf(rounded, plateau, flat_mix)
		crest[i] = height * (crest_lo + crest_span * clampf(profile, 0.0, 1.0))
		if i % stride == 0:
			samples.append(crest[i])
	var grid: Array = []
	for j in rows + 1:
		var t := float(j) / float(rows)
		var row: Array = []
		for i in segs:
			var a := TAU * float(i) / float(segs)
			var ca := cos(a)
			var sa := sin(a)
			var spur := bump_noise.get_noise_2d(ca * f2 * 0.6 + 3.1, sa * f2 * 0.6 + t * 1.7)
			var rib := bump_noise.get_noise_2d(ca * f2 * 1.4 + 9.2, sa * f2 * 1.4 + t * 2.3)
			var rr := radius - depth * pow(1.0 - t, 1.6) + depth * 0.07 * spur * (1.0 - t * t)
			var yy := RIDGE_BASE_Y + (crest[i] - RIDGE_BASE_Y) * pow(t, 1.12)
			yy += height * 0.022 * rib * t * (1.0 - t) * 4.0
			row.append(Vector3(sa * rr, yy, ca * rr))
		grid.append(row)
	var nrm: Array = []
	for j in rows + 1:
		var nrow: Array = []
		for i in segs:
			var im := (i - 1 + segs) % segs
			var ip := (i + 1) % segs
			var ta: Vector3 = grid[j][ip] - grid[j][im]
			var tt: Vector3
			if j == 0:
				tt = grid[1][i] - grid[0][i]
			elif j == rows:
				tt = grid[rows][i] - grid[rows - 1][i]
			else:
				tt = grid[j + 1][i] - grid[j - 1][i]
			var nv: Vector3 = ta.cross(tt)
			var pv: Vector3 = grid[j][i]
			var inward := Vector3(-pv.x, 0.0, -pv.z).normalized() + Vector3(0.0, 0.8, 0.0)
			if nv.length_squared() < 0.000001:
				nv = inward
			elif nv.dot(inward) < 0.0:
				nv = -nv
			nrow.append(nv.normalized())
		nrm.append(nrow)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in rows:
		var t0 := float(j) / float(rows)
		var t1 := float(j + 1) / float(rows)
		for i in segs:
			var i1 := (i + 1) % segs
			var u0 := float(i) / float(segs)
			var u1 := float(i + 1) / float(segs)
			var p0: Vector3 = grid[j][i]
			var p1: Vector3 = grid[j][i1]
			var p2: Vector3 = grid[j + 1][i1]
			var p3: Vector3 = grid[j + 1][i]
			var n0: Vector3 = nrm[j][i]
			var n1: Vector3 = nrm[j][i1]
			var n2: Vector3 = nrm[j + 1][i1]
			var n3: Vector3 = nrm[j + 1][i]
			_ridge_vert(st, p0, n0, Vector2(u0, t0))
			_ridge_vert(st, p1, n1, Vector2(u1, t0))
			_ridge_vert(st, p2, n2, Vector2(u1, t1))
			_ridge_vert(st, p0, n0, Vector2(u0, t0))
			_ridge_vert(st, p2, n2, Vector2(u1, t1))
			_ridge_vert(st, p3, n3, Vector2(u0, t1))
	st.index()
	var mesh: ArrayMesh = _lod_mesh(st)
	return [mesh, samples]

static func _ridge_vert(st: SurfaceTool, p: Vector3, n: Vector3, uv: Vector2) -> void:
	st.set_normal(n)
	st.set_uv(uv)
	st.add_vertex(p)

## Drives the far ridge shaders: refreshes key light, ambient, day/night haze and foot mist
## colours from the world (Sun/Moon, Environment fog colour, DayNight, Weather) and applies
## the graphics quality preset. Polls at 4 Hz, no per-frame shader work.
class FarRidgeDriver:
	extends Node3D
	const REFRESH_SEC := 0.25
	const COOL := Color(0.42, 0.62, 0.90)
	const PRESETS_VISIBLE := {"low": 3, "medium": 3, "high": 4, "ultra": 4}
	const PRESETS_DETAIL := {"low": 0.0, "medium": 0.6, "high": 1.0, "ultra": 1.0}

	var layers: Array[MeshInstance3D] = []
	var mats: Array[ShaderMaterial] = []
	var preset := "high"
	var env: Environment
	var sun: DirectionalLight3D
	var moon: DirectionalLight3D
	var day_night: Node
	var weather: Node
	var go: Node
	var _clock := 0.0
	var _go_key := ""

	func _ready() -> void:
		var w := get_parent()
		if w != null:
			var we := w.get_node_or_null("WorldEnvironment") as WorldEnvironment
			if we != null:
				env = we.environment
			sun = w.get_node_or_null("Sun") as DirectionalLight3D
			moon = w.get_node_or_null("MoonLight") as DirectionalLight3D
			day_night = w.get_node_or_null("DayNight")
			weather = w.get_node_or_null("Weather")
			go = w.get_node_or_null("GraphicsOptions")
		apply_preset(preset, {})
		update_light()

	func _process(delta: float) -> void:
		_clock += delta
		if _clock < REFRESH_SEC:
			return
		_clock = 0.0
		_sync_options()
		update_light()

	func _sync_options() -> void:
		if go == null or not is_instance_valid(go):
			var w := get_parent()
			if w != null:
				go = w.get_node_or_null("GraphicsOptions")
		if go == null:
			return
		var pv: Variant = go.get("preset")
		var preset_name: String = str(pv) if pv != null else "high"
		var opts: Dictionary = {}
		var lo: Variant = go.get("last_options")
		if lo is Dictionary:
			opts = lo
		var key := preset_name + "|" + str(opts.get("view_distance", ""))
		if key == _go_key:
			return
		_go_key = key
		apply_preset(preset_name, opts)

	## Quality: low/medium show the three nearer layers with reduced shader detail; high and
	## ultra show all four at full detail. Unknown presets fall back to high.
	func apply_preset(preset_name: String, _options: Dictionary) -> void:
		var key: String = preset_name if PRESETS_VISIBLE.has(preset_name) else "high"
		if preset_name == "auto":
			key = "high"
		preset = key
		var shown: int = int(PRESETS_VISIBLE[key])
		var detail: float = float(PRESETS_DETAIL[key])
		for i in layers.size():
			var mi := layers[i]
			if is_instance_valid(mi):
				mi.visible = i < shown
			var m := mats[i]
			if is_instance_valid(m):
				m.set_shader_parameter("detail", detail)

	func update_light() -> void:
		if env == null:
			return
		var light: DirectionalLight3D = sun
		if light == null or not light.visible or light.light_energy <= 0.01:
			if moon != null and moon.visible and moon.light_energy > 0.01:
				light = moon
		var dir := Vector3(0.3, 0.5, -0.8)
		var lcol := Color(1.0, 0.92, 0.82)
		var lenergy := 1.0
		if light != null:
			dir = light.global_transform.basis.z.normalized()
			lcol = light.light_color
			lenergy = light.light_energy
		var night := 0.0
		if day_night != null and is_instance_valid(day_night) and day_night.has_method("light_level"):
			night = 1.0 - clampf(float(day_night.call("light_level")), 0.0, 1.0)
		var storm := 0.0
		if weather != null and is_instance_valid(weather):
			var sv: Variant = weather.get("storm")
			if sv is float or sv is int:
				storm = clampf(float(sv), 0.0, 1.0)
		var fog_col: Color = env.fog_light_color
		var lum := clampf(fog_col.get_luminance(), 0.0, 1.0)
		var cool := COOL * clampf(lum * 1.15, 0.18, 1.0)
		var haze_col := fog_col.lerp(cool, 0.62)
		var mist_col := haze_col.lerp(fog_col, 0.45) * 1.06
		mist_col = Color(clampf(mist_col.r, 0.0, 1.0), clampf(mist_col.g, 0.0, 1.0), clampf(mist_col.b, 0.0, 1.0), 1.0)
		var amb: Color = env.ambient_light_color
		var amb_e: float = env.ambient_light_energy
		var lv := Vector3(lcol.r, lcol.g, lcol.b)
		var av := Vector3(amb.r, amb.g, amb.b)
		var hv := Vector3(haze_col.r, haze_col.g, haze_col.b)
		var mv := Vector3(mist_col.r, mist_col.g, mist_col.b)
		var fv := Vector3(fog_col.r, fog_col.g, fog_col.b)
		for m in mats:
			if not is_instance_valid(m):
				continue
			m.set_shader_parameter("light_dir", dir)
			m.set_shader_parameter("light_color", lv)
			m.set_shader_parameter("light_energy", lenergy)
			m.set_shader_parameter("amb_color", av)
			m.set_shader_parameter("amb_energy", amb_e)
			m.set_shader_parameter("haze_color", hv)
			m.set_shader_parameter("mist_color", mv)
			m.set_shader_parameter("fog_color", fv)
			m.set_shader_parameter("night", night)
			m.set_shader_parameter("storm", storm)

# ---------------------------------------------------------------- air (71, 72)

static func dust(player: Node3D) -> void:
	var holder := Node3D.new()
	holder.name = "Dust"
	player.add_child(holder)
	# motes drifting on the wind, only seen where the light catches them
	var motes := GPUParticles3D.new()
	motes.amount = 400
	motes.lifetime = 9.0
	motes.preprocess = 9.0
	motes.local_coords = false
	motes.visibility_aabb = AABB(Vector3(-12, -2, -12), Vector3(24, 8, 24))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(10, 2.5, 10)
	pm.direction = Vector3(1, 0.05, 0.3)
	pm.spread = 25.0
	pm.initial_velocity_min = 0.2
	pm.initial_velocity_max = 0.7
	pm.gravity = Vector3(0, -0.01, 0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.4
	pm.scale_min = 0.5
	pm.scale_max = 1.5
	motes.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.018, 0.018)
	var mm := StandardMaterial3D.new()
	mm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.albedo_color = Color(0.85, 0.75, 0.6, 0.5)
	mm.albedo_texture = _soft_dot()
	mm.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mm.distance_fade_min_distance = 0.4
	mm.distance_fade_max_distance = 1.5
	q.material = mm
	motes.draw_pass_1 = q
	motes.position = Vector3(0, 1.5, 0)
	holder.add_child(motes)
	# low veils of blowing sand crawling over the ground
	var veils := GPUParticles3D.new()
	veils.amount = 36
	veils.lifetime = 14.0
	veils.preprocess = 14.0
	veils.local_coords = false
	veils.visibility_aabb = AABB(Vector3(-40, -3, -40), Vector3(80, 8, 80))
	var vm := ParticleProcessMaterial.new()
	vm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	vm.emission_box_extents = Vector3(32, 0.2, 32)
	vm.direction = Vector3(1, 0, 0.3)
	vm.spread = 10.0
	vm.initial_velocity_min = 1.2
	vm.initial_velocity_max = 2.4
	vm.gravity = Vector3.ZERO
	vm.scale_min = 0.6
	vm.scale_max = 1.4
	var curve := Curve.new()
	curve.add_point(Vector2(0, 0))
	curve.add_point(Vector2(0.3, 1))
	curve.add_point(Vector2(0.7, 1))
	curve.add_point(Vector2(1, 0))
	var ct := CurveTexture.new()
	ct.curve = curve
	vm.alpha_curve = ct
	veils.process_material = vm
	var vq := QuadMesh.new()
	vq.size = Vector2(10, 1.1)
	vq.center_offset = Vector3(0, 0.45, 0)
	var vmat := StandardMaterial3D.new()
	vmat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	vmat.billboard_keep_scale = true
	vmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	vmat.vertex_color_use_as_albedo = true
	vmat.albedo_color = Color(0.80, 0.70, 0.56, 0.10)
	vmat.albedo_texture = _veil_texture()
	vmat.proximity_fade_enabled = true
	vmat.proximity_fade_distance = 0.8
	vmat.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	vmat.distance_fade_min_distance = 2.0
	vmat.distance_fade_max_distance = 9.0
	vmat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	vq.material = vmat
	veils.draw_pass_1 = vq
	holder.add_child(veils)

static func _soft_dot() -> ImageTexture:
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	for y in 16:
		for x in 16:
			var d := Vector2(x - 7.5, y - 7.5).length() / 8.0
			img.set_pixel(x, y, Color(1, 1, 1, clampf(1.0 - d, 0, 1) ** 2))
	return ImageTexture.create_from_image(img)

static func _veil_texture() -> ImageTexture:
	var n := FastNoiseLite.new()
	n.seed = 3
	n.frequency = 0.03
	n.fractal_octaves = 4
	var w := 256
	var h := 32
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var u := float(x) / w
			var v := float(y) / h
			var edge := sin(u * PI) * pow(1.0 - v, 1.5) * smoothstep(0.0, 0.25, v + 0.1)
			var a := clampf((n.get_noise_2d(x * 1.0, y * 4.0) * 0.5 + 0.5) * 1.4 - 0.25, 0, 1) * edge
			img.set_pixel(x, h - 1 - y, Color(1, 1, 1, a))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)
