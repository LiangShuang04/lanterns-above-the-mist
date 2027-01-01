class_name Scenery
extends Node3D
## The mountain biome around the play area: bamboo groves, distant karst cliffs (with a few
## floating mountains), mossy boulders, ferns, grass and a spirit spring sunk in a rock basin.
## Everything is built from fixed seeds (same world every run), batched into multimeshes per
## 24 m cell with visibility ranges and LODs, and nothing inside the play area ever sits inside
## a ruin rect, on the old track, in the start view corridor, round the spring or on the cars.
## Scanned Poly Haven models (rock_moss_set_01, fern_02, grass_medium_01) are used when
## present with procedural fallbacks when they are missing.
##
## Frozen-team interface: static build(world, terrain, rects) -> Node3D (child "Scenery").

const SEED := 7100
const ROCK_TEX := "res://assets/polyhaven/textures/rocky_terrain_02/rocky_terrain_02_diff_1k.jpg"
const PEAK_ROCK_TEX := "res://assets/polyhaven/textures/rock_face_03/rock_face_03_diff_1k.jpg"
const MOSS_TEX := "res://assets/polyhaven/textures/dry_ground_rocks/dry_ground_rocks_diff_1k.jpg"
const SPRING_RADIUS := 2.4
const PLAY_LIMIT := 55.0
const GROVE_MIN_DIST := 18.0
const VIEW_CORRIDOR_HALF := 9.0
const SCAN_PATHS := ["res://assets/polyhaven/models/%s/%s_lite.gltf", "res://assets/polyhaven/models/%s/%s_1k.gltf"]
const COVER_LEAF_BASE := 30.0
const COVER_LEAF_FULL := 48.0
const COVER_SNOW_BASE := 72.0
const COVER_SNOW_FULL := 96.0
const COVER_OFFSET := 0.35
const COVER_SLOPE_MIN := 0.35
const COVER_SLOPE_FULL := 0.80
const COVER_PATCH_LO := -0.05
const COVER_PATCH_HI := 0.42
const PEAK_STREAK_MIN := 0.68
const PEAK_STREAK_AMP := 0.52
const PEAK_SCAN_STONE_SCALE := 0.07
const PEAK_SCAN_NORMAL_STRENGTH := 1.45
const PEAK_SCAN_ROCK_CONTRAST := 2.15
const PEAK_SCAN_DETAIL_CONTRAST := 1.12
const PEAK_SCAN_STRATA_GAIN := 1.35
const PINE_SCAN_SPOTS := 20

var spring_position := Vector3.ZERO
var spring_water_mat: ShaderMaterial = null
var spring_light: OmniLight3D = null
var spring_mote_mat: StandardMaterial3D = null
var _floaters: Array = []  # [node, base_y, phase, amp, speed]
var _peak_mats: Array = []
var _peak_extras: Array = []  # [node, ring_node] visibility follows the ring (quality presets)
var _clock := 0.0
var _night := -1.0

static var _scan_cache := {}
static var _rock_variants := []
static var _fern_variants := []
static var _grass_variants := []
static var _cliff_cache := {}
static var _pine_scan_cache: Array = []
static var _peak_scan := false

## Drops the static scan caches (tests switch the CC0 root and rebuild the peaks).
static func reset_scan_caches() -> void:
	_scan_cache = {}
	_rock_variants = []
	_fern_variants = []
	_grass_variants = []
	_cliff_cache = {}
	_pine_scan_cache = []
	_peak_scan = false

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
	var night := 0.0
	var parent := get_parent()
	if parent:
		var dn := parent.get_node_or_null("DayNight")
		if dn and dn.has_method("_night_factor"):
			night = clampf(float(dn.call("_night_factor")), 0.0, 1.0)
	if absf(night - _night) > 0.01:
		_night = night
		if spring_water_mat:
			spring_water_mat.set_shader_parameter("night", night)
		if spring_light:
			spring_light.light_energy = lerpf(0.10, 1.8, night)
		if spring_mote_mat:
			spring_mote_mat.albedo_color = Color(lerpf(0.45, 0.9, night), lerpf(0.85, 1.0, night), lerpf(0.75, 0.95, night), lerpf(0.55, 0.9, night))
		for pm in _peak_mats:
			if pm is ShaderMaterial:
				(pm as ShaderMaterial).set_shader_parameter("night", night)
	for e in _peak_extras:
		var node: Node3D = e[0]
		var ring: Node3D = e[1]
		if is_instance_valid(node) and is_instance_valid(ring) and node.visible != ring.visible:
			node.visible = ring.visible

# ------------------------------------------------------------------ helpers

static func _ground(terrain: Terrain3D, p: Vector2) -> float:
	return terrain.data.get_height(Vector3(p.x, 0.0, p.y))

static func _clear_of_ruins(p: Vector2, rects: Array[Rect2], margin: float) -> bool:
	for r in rects:
		if Dressing.dist_to_rect(p, r) < margin:
			return false
	return true

## Keep off the cars and barrel clusters Dressing placed (Dressing.spots holds their x, z).
static func _clear_of_spots(p: Vector2, radius: float) -> bool:
	for key in ["car", "barrels"]:
		var gap: float = radius + (3.4 if key == "car" else 2.2)
		for s in Dressing.spots.get(key, []):
			var sp: Vector2 = s
			if p.distance_to(sp) < gap:
				return false
	return true

## Play-area scatter rule: inside the walls, away from the start, the old track, the ruins,
## the spring, the cars and (optionally) the corridor the opening camera looks down.
static func _open_ground(p: Vector2, rects: Array[Rect2], radius: float, spring: Vector3, start_dist: float, track_gap: float, ruin_gap: float, corridor: bool) -> bool:
	if absf(p.x) > PLAY_LIMIT or absf(p.y) > PLAY_LIMIT:
		return false
	if p.length() < start_dist:
		return false
	if absf(p.y - Dressing.track_z(p.x)) < Dressing.TRACK_HALF + track_gap + radius:
		return false
	if not _clear_of_ruins(p, rects, ruin_gap + radius):
		return false
	if not _clear_of_spots(p, radius):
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
	var scan := ScanLibrary.texture("rocky_terrain_02", "albedo")
	if scan != null:
		return scan
	if ResourceLoader.exists(ROCK_TEX):
		return load(ROCK_TEX)
	return _fallback_texture(31)

static func _peak_stone_texture() -> Texture2D:
	# Cliff scans by need id, best fit first: rock_cliff (mountainside) and rock_formation
	# (rock_face_01) are models whose texture folders ScanLibrary now reads, rock_surface
	# (cliff_side) is a surface scan. Without CC0 files every call is null and the old
	# Poly Haven rock_face_03 texture is used as before.
	for key in ["rock_cliff", "rock_formation", "rock_surface"]:
		var scan := ScanLibrary.texture(key, "albedo")
		if scan != null:
			return scan
	if ResourceLoader.exists(PEAK_ROCK_TEX):
		return load(PEAK_ROCK_TEX)
	return _stone_texture()

## Scan normal map for the karst towers and floating peaks (rock_cliff -> rock_formation ->
## rock_surface, the same order as the albedo). Null when the CC0 files are missing.
static func _peak_scan_normal() -> Texture2D:
	for key in ["rock_cliff", "rock_formation", "rock_surface"]:
		if ScanLibrary.texture(key, "albedo") != null:
			var nor := ScanLibrary.texture(key, "normal")
			if nor != null:
				return nor
	return null

static func _moss_texture() -> Texture2D:
	var scan := ScanLibrary.texture("dry_ground_rocks", "albedo")
	if scan != null:
		return scan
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

static func _textured_foliage_material(source: Material, sway: float, flutter: float, backlight_tint: Color, backlight: float) -> ShaderMaterial:
	var m := _foliage_material(sway, flutter, backlight_tint, backlight)
	m.set_shader_parameter("use_texture", 1.0)
	m.set_shader_parameter("alpha_cut", 0.45)
	if source is StandardMaterial3D:
		var sm := source as StandardMaterial3D
		if sm.albedo_texture:
			m.set_shader_parameter("albedo_tex", sm.albedo_texture)
		if sm.normal_texture:
			m.set_shader_parameter("normal_tex", sm.normal_texture)
	return m

static func _boulder_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = _stone_texture()
	m.uv1_triplanar = true
	m.uv1_scale = Vector3(0.55, 0.55, 0.55)
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.roughness = 0.95
	m.metallic_specular = 0.3
	return m

## Batches copies of a few meshes into one MultiMesh per 24 m cell (one draw call per cell,
## frustum culling per cell, instance colours and custom data for the foliage wind shader).
class Batch:
	const CELL := 24.0
	var groups := {}

	func add(key: String, xf: Transform3D, color: Color, custom: Color, local := Transform3D.IDENTITY) -> void:
		if not groups.has(key):
			groups[key] = {"local": local, "xf": [], "color": [], "custom": []}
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
			var local: Transform3D = g.local
			for i in g.xf.size():
				mm.set_instance_transform(i, (g.xf[i] as Transform3D) * local)
				mm.set_instance_color(i, g.color[i])
				mm.set_instance_custom_data(i, g.custom[i])
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "%s_%s_%d_%d" % [prefix, parts[0], cx, cz]
			mmi.multimesh = mm
			if material != null:
				mmi.material_override = material
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mmi.visibility_range_end = range_end
			mmi.visibility_range_end_margin = margin
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			parent.add_child(mmi)
			total += g.xf.size()
		return total

# ------------------------------------------------------------------ scanned models

static func _scan_raw(slug: String) -> Array:
	if _scan_cache.has(slug):
		return _scan_cache[slug]
	var out := []
	var scan_meshes := ScanLibrary.meshes(slug)
	if not scan_meshes.is_empty():
		for e in scan_meshes:
			out.append({"mesh": e["mesh"], "local": e["local"]})
	else:
		for p in SCAN_PATHS:
			var path: String = p % [slug, slug]
			if ResourceLoader.exists(path):
				var scene: PackedScene = load(path)
				if scene:
					var root: Node3D = scene.instantiate() as Node3D
					for m in root.find_children("*", "MeshInstance3D", true, false):
						var x := Transform3D.IDENTITY
						var node: Node = m
						while node != root:
							x = (node as Node3D).transform * x
							node = node.get_parent()
						var mesh: Mesh = (m as MeshInstance3D).mesh
						if mesh:
							out.append({"mesh": mesh, "local": x})
					root.free()
				break
	_scan_cache[slug] = out
	return out

static func _surface_arrays(mesh: Mesh, s: int) -> Array:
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

static func _mesh_with_lods(mesh: Mesh, materials: Array) -> ArrayMesh:
	var im := ImporterMesh.new()
	for s in mesh.get_surface_count():
		var arrays := _surface_arrays(mesh, s)
		var mat: Material = materials[s] if s < materials.size() else mesh.surface_get_material(s)
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, mat)
	im.generate_lods(25.0, 60.0, [])
	return im.get_mesh()

static func _tinted_material(mat: Material) -> Material:
	if mat is StandardMaterial3D:
		var m: StandardMaterial3D = (mat as StandardMaterial3D).duplicate()
		m.vertex_color_use_as_albedo = true
		return m
	return mat

## Centred transform: bottom of the scan at y=0, footprint centre at x=z=0.
static func _centred(local: Transform3D, mesh: Mesh) -> Array:
	var aabb: AABB = local * mesh.get_aabb()
	var centre := aabb.get_center()
	var local_c := Transform3D(Basis(), Vector3(-centre.x, -aabb.position.y, -centre.z)) * local
	var aabb_c := AABB(Vector3(-aabb.size.x * 0.5, 0.0, -aabb.size.z * 0.5), aabb.size)
	return [local_c, aabb_c]

static func _rock_scan_variants(slug: String) -> Array:
	if slug == "rock_moss_set_01" and not _rock_variants.is_empty():
		return _rock_variants
	var out := []
	for raw in _scan_raw(slug):
		var mesh: Mesh = raw["mesh"]
		var local: Transform3D = raw["local"]
		if mesh.get_surface_count() == 0:
			continue
		var c := _centred(local, mesh)
		var mats := []
		for s in mesh.get_surface_count():
			mats.append(_tinted_material(mesh.surface_get_material(s)))
		var lod := _mesh_with_lods(mesh, mats)
		var aabb: AABB = c[1]
		var max_d := maxf(aabb.size.x, aabb.size.z)
		if max_d < 0.05:
			continue
		out.append({"mesh": lod, "local": c[0], "size": aabb.size, "diameter": max_d, "tris": _mesh_tris(lod)})
	if slug == "rock_moss_set_01":
		_rock_variants = out
	return out

static func _mesh_tris(mesh: Mesh) -> int:
	var n := 0
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		var idx: Variant = arr[Mesh.ARRAY_INDEX]
		if idx != null:
			n += (idx as PackedInt32Array).size() / 3
		else:
			n += (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	return n

## Scanned fern / grass variants: foliage wind shader with the scan's textures, LODs.
static func _foliage_scan_variants(slug: String, cache: Array, sway: float, flutter: float, backlight_tint: Color, backlight: float, pick: Array, max_tris: int) -> Array:
	if not cache.is_empty():
		return cache
	var raw := _scan_raw(slug)
	var use_pick: Array = pick
	if not use_pick.is_empty() and raw.size() <= use_pick.size():
		use_pick = []
	var all := []
	for ri in raw.size():
		if not use_pick.is_empty() and not use_pick.has(ri):
			continue
		var mesh: Mesh = raw[ri]["mesh"]
		var local: Transform3D = raw[ri]["local"]
		if mesh.get_surface_count() == 0:
			continue
		var mats := []
		for s in mesh.get_surface_count():
			mats.append(_textured_foliage_material(mesh.surface_get_material(s), sway, flutter, backlight_tint, backlight))
		var lod := _mesh_with_lods(mesh, mats)
		if max_tris > 0 and _mesh_tris(lod) > max_tris:
			continue
		var c := _centred(local, mesh)
		var aabb: AABB = c[1]
		all.append({"mesh": lod, "local": c[0], "size": aabb.size, "diameter": maxf(aabb.size.x, aabb.size.z), "height": maxf(aabb.size.y, 0.05)})
	cache.assign(all)
	return cache

## CC0 rock scans used for the floating mountains and the far peak rings (rock_cliff ->
## mountainside, rock_formation -> rock_face_01): centred, with LODs, textured by the scan's
## own albedo+normal material. Empty when the CC0 files are missing (callers keep today's mesh).
static func _scan_rock_variants(need: String) -> Array:
	if _cliff_cache.has(need):
		return _cliff_cache[need]
	var out := []
	for raw in ScanLibrary.meshes(need):
		var mesh: Mesh = raw["mesh"]
		var local: Transform3D = raw["local"]
		if mesh.get_surface_count() == 0:
			continue
		var mats := []
		for s in mesh.get_surface_count():
			mats.append(mesh.surface_get_material(s))
		var lod := _mesh_with_lods(mesh, mats)
		var c := _centred(local, mesh)
		var aabb: AABB = c[1]
		var max_d := maxf(aabb.size.x, aabb.size.z)
		if max_d < 0.05:
			continue
		out.append({"mesh": lod, "local": c[0], "size": aabb.size, "diameter": max_d, "height": maxf(aabb.size.y, 0.05), "tris": _mesh_tris(lod)})
	_cliff_cache[need] = out
	return out

## Scanned pine saplings (pine_tree -> pine_sapling_small), centred with LODs, scaled up to
## tree height when instanced. Empty when the CC0 files are missing (today's cone pines stay).
static func _pine_scan_variants() -> Array:
	if not _pine_scan_cache.is_empty():
		return _pine_scan_cache
	var out := []
	for raw in ScanLibrary.meshes("pine_tree"):
		var mesh: Mesh = raw["mesh"]
		var local: Transform3D = raw["local"]
		if mesh.get_surface_count() == 0:
			continue
		var mats := []
		for s in mesh.get_surface_count():
			var m: Material = mesh.surface_get_material(s)
			if m is BaseMaterial3D:
				var bm: BaseMaterial3D = (m as BaseMaterial3D).duplicate()
				bm.cull_mode = BaseMaterial3D.CULL_DISABLED
				m = bm
			mats.append(m)
		var lod := _mesh_with_lods(mesh, mats)
		var c := _centred(local, mesh)
		var aabb: AABB = c[1]
		var max_d := maxf(aabb.size.x, aabb.size.z)
		if max_d < 0.05:
			continue
		out.append({"mesh": lod, "local": c[0], "size": aabb.size, "diameter": max_d, "height": maxf(aabb.size.y, 0.05)})
	_pine_scan_cache.assign(out)
	return _pine_scan_cache

# ------------------------------------------------------------------ spirit spring

func _build_spring(terrain: Terrain3D, rects: Array[Rect2]) -> Vector3:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 1
	var best := Vector2(26.0, 10.0)
	var best_flat := INF
	var best_rim := 0.0
	if terrain.has_meta("scenery_spring"):
		var saved: Array = terrain.get_meta("scenery_spring")
		best = Vector2(saved[0], saved[1])
		best_rim = float(saved[2])
	else:
		for attempt in 500:
			var p := Vector2(rng.randf_range(-46.0, 46.0), rng.randf_range(-46.0, 46.0))
			if p.length() < 20.0:
				continue
			if absf(p.y - Dressing.track_z(p.x)) < Dressing.TRACK_HALF + SPRING_RADIUS + 2.5:
				continue
			if not _clear_of_ruins(p, rects, SPRING_RADIUS + 4.0):
				continue
			if not _clear_of_spots(p, SPRING_RADIUS + 3.0):
				continue
			if absf(p.x) < VIEW_CORRIDOR_HALF + 2.0 and p.y < 4.0:
				continue
			var hmin := INF
			var hmax := -INF
			for s in 24:
				var a := TAU * float(s) / 24.0
				var rr := 4.6
				var h := terrain.data.get_height(Vector3(p.x + cos(a) * rr, 0.0, p.y + sin(a) * rr))
				hmin = minf(hmin, h)
				hmax = maxf(hmax, h)
			var flat := hmax - hmin
			if flat < best_flat:
				best_flat = flat
				best = p
				best_rim = hmin
		# dig a basin: the pool floor sits below the lowest surrounding ground, the bank rises
		# back to the original terrain over a short rocky slope between 2.2 and 3.4 m
		var basin_water := best_rim - 0.22
		# (water_y is declared after the branch; keep the basin height in its own name here)
		for x in range(floori(best.x - 4.4), ceili(best.x + 4.4) + 1):
			for z in range(floori(best.y - 4.4), ceili(best.y + 4.4) + 1):
				var ang := atan2(float(z) - best.y, float(x) - best.x)
				var wob := 0.20 * sin(ang * 3.0 + 0.7) + 0.11 * sin(ang * 5.0 + 2.3) + 0.06 * sin(ang * 9.0 - 1.1)
				var d := Vector2(x, z).distance_to(best) - wob
				if d > 4.0:
					continue
				var p3 := Vector3(x, 0.0, z)
				var h_orig := terrain.data.get_height(p3)
				var floor_y := basin_water - 0.14 - 0.48 * maxf(0.0, 1.0 - smoothstep(1.2, 2.6, d))
				var cut := lerpf(floor_y, h_orig, smoothstep(2.2, 3.4, d))
				if cut < h_orig - 0.002:
					terrain.data.set_height(p3, cut)
		# the cut bank is steeper than the ground GroundPaint saw: repaint its layers, then
		# darken the wet bank and moss at the waterline so the basin reads damp, not dusty
		GroundPaint.paint_region(terrain, rects, best, 5.0)
		_paint_wet_bank(terrain, best, basin_water)
		terrain.data.update_maps()
		terrain.set_meta("scenery_spring", [best.x, best.y, best_rim])
	var water_y := best_rim - 0.22
	spring_position = Vector3(best.x, water_y, best.y)

	# the small cascade spills from a spout rock on the far rim (seen across the pool from the
	# start) and lands just inside the near edge, feeding ripples and foam in the pool shader
	var to_origin := Vector2(-best.x, -best.y)
	if to_origin.length() < 0.1:
		to_origin = Vector2(0.0, 1.0)
	to_origin = to_origin.normalized()
	var fall_dir := -to_origin
	var fall_side := Vector2(-fall_dir.y, fall_dir.x)
	var fall_top_r := 2.08
	var fall_land_r := 1.74
	var fall_top_y := 0.62
	var fall_land := Vector2(best.x + fall_dir.x * fall_land_r, best.y + fall_dir.y * fall_land_r)

	var spring := Node3D.new()
	spring.name = "Spring"
	add_child(spring)
	spring.position = spring_position

	# the pool plane is sized to tuck under the bank all the way round, so the visible
	# shoreline is where the terrain crosses the water surface (soft depth fade in the
	# shader) and never the square mesh edge or a painted circle
	var extent := _spring_water_extent(terrain, best, water_y)
	var plane := PlaneMesh.new()
	plane.size = Vector2(extent * 2.0, extent * 2.0)
	plane.subdivide_width = 28
	plane.subdivide_depth = 28
	var wmat := ShaderMaterial.new()
	wmat.shader = load("res://shaders/spring_water.gdshader")
	wmat.set_shader_parameter("centre", Vector2(spring_position.x, spring_position.z))
	wmat.set_shader_parameter("night", 0.0)
	wmat.set_shader_parameter("fall_pos", fall_land)
	wmat.set_shader_parameter("refraction", 0.02)
	wmat.set_shader_parameter("ripple_strength", 1.2)
	wmat.set_shader_parameter("normal_scale", 0.30)
	wmat.set_shader_parameter("shallow_color", Color(0.06, 0.24, 0.18))
	wmat.set_shader_parameter("deep_color", Color(0.006, 0.065, 0.050))
	wmat.set_shader_parameter("foam_color", Color(0.86, 0.94, 0.90))
	wmat.set_shader_parameter("absorption", Vector3(2.6, 0.95, 1.25))
	wmat.set_shader_parameter("foam", 0.8)
	wmat.set_shader_parameter("shore_width", 0.055)
	wmat.set_shader_parameter("fall_radius", 0.78)
	wmat.set_shader_parameter("fall_foam", 1.0)
	wmat.set_shader_parameter("roughness", 0.06)
	wmat.set_shader_parameter("glow", 0.5)
	wmat.set_shader_parameter("glow_color", Color(0.30, 0.95, 0.80))
	# shared water uniforms (same names as the world team's scripts/world_gen/water.gdshader)
	wmat.set_shader_parameter("depth_fade_m", 1.0)
	wmat.set_shader_parameter("shore_softness_m", 0.30)
	wmat.set_shader_parameter("ripple_scale", 1.0)
	wmat.set_shader_parameter("ripple_speed", 1.0)
	wmat.set_shader_parameter("fresnel_strength", 1.0)
	wmat.set_shader_parameter("glow_strength", 0.5)
	wmat.set_shader_parameter("wave_offset", Vector2.ZERO)
	# two seamless noise normal maps scrolled in the shader for the moving ripples
	var noise_specs := [[SEED + 71, 0.018, 4.0], [SEED + 72, 0.031, 3.4]]
	var noise_tex := []
	for spec in noise_specs:
		var fl := FastNoiseLite.new()
		fl.seed = int(spec[0])
		fl.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		fl.frequency = float(spec[1])
		fl.fractal_octaves = 3
		var nt := NoiseTexture2D.new()
		nt.width = 128
		nt.height = 128
		nt.seamless = true
		nt.as_normal_map = true
		nt.bump_strength = float(spec[2])
		nt.generate_mipmaps = true
		nt.noise = fl
		noise_tex.append(nt)
	wmat.set_shader_parameter("normal_a", noise_tex[0])
	wmat.set_shader_parameter("normal_b", noise_tex[1])
	plane.material = wmat
	spring_water_mat = wmat
	var water := MeshInstance3D.new()
	water.name = "Water"
	water.mesh = plane
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water.visibility_range_end = 110.0
	spring.add_child(water)

	# small waterfall into the pool: a spout rock on the far rim and a curved ribbon of falling
	# water (shared waterfall.gdshader, tuned so it fades only at the water's surface)
	var fall_holder := Node3D.new()
	fall_holder.name = "Fall"
	spring.add_child(fall_holder)
	var spout := MeshInstance3D.new()
	spout.name = "FallRock"
	var ribbon_st := SurfaceTool.new()
	ribbon_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var fall_point := func(tt: float, side_off: float) -> Vector3:
		var rr := lerpf(fall_top_r, fall_land_r, tt) + 0.03 * sin(tt * PI)
		var yy := fall_top_y * (1.0 - tt * 0.55 - tt * tt * 0.45)
		var ww := 0.34 + 0.14 * tt
		var v2 := fall_dir * rr + fall_side * (side_off * ww * 0.5)
		return Vector3(v2.x, yy, v2.y)
	var fall_segs := 14
	var fall_n := Vector3(-fall_dir.x, 0.25, -fall_dir.y).normalized()
	for j in fall_segs:
		var t0 := float(j) / float(fall_segs)
		var t1 := float(j + 1) / float(fall_segs)
		var q00: Vector3 = fall_point.call(t0, -1.0)
		var q01: Vector3 = fall_point.call(t0, 1.0)
		var q10: Vector3 = fall_point.call(t1, -1.0)
		var q11: Vector3 = fall_point.call(t1, 1.0)
		for tri in [[q00, Vector2(0.0, t0)], [q01, Vector2(1.0, t0)], [q11, Vector2(1.0, t1)],
				[q00, Vector2(0.0, t0)], [q11, Vector2(1.0, t1)], [q10, Vector2(0.0, t1)]]:
			ribbon_st.set_normal(fall_n)
			ribbon_st.set_uv(tri[1])
			ribbon_st.add_vertex(tri[0])
	var fall_mat := ShaderMaterial.new()
	fall_mat.shader = load("res://shaders/waterfall.gdshader")
	fall_mat.set_shader_parameter("flow_speed", 3.2)
	fall_mat.set_shader_parameter("opacity", 0.62)
	fall_mat.set_shader_parameter("foot_fade", 0.88)
	fall_mat.set_shader_parameter("foam_amount", 0.65)
	fall_mat.set_shader_parameter("night", 0.0)
	var ribbon := MeshInstance3D.new()
	ribbon.name = "FallRibbon"
	ribbon.mesh = ribbon_st.commit()
	ribbon.material_override = fall_mat
	ribbon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ribbon.visibility_range_end = 90.0
	fall_holder.add_child(ribbon)

	# pooled mist puffs at the foot of the fall; hidden and stopped on the low preset
	var mist := GPUParticles3D.new()
	mist.name = "FallMist"
	mist.amount = 18
	mist.lifetime = 1.9
	mist.preprocess = 1.9
	mist.local_coords = false
	mist.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mist.visibility_aabb = AABB(Vector3(-2.0, -0.3, -2.0), Vector3(4.0, 3.5, 4.0))
	mist.visibility_range_end = 42.0
	var mpm := ParticleProcessMaterial.new()
	mpm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	mpm.emission_box_extents = Vector3(0.42, 0.05, 0.42)
	mpm.direction = Vector3(0.0, 1.0, 0.0)
	mpm.spread = 55.0
	mpm.initial_velocity_min = 0.12
	mpm.initial_velocity_max = 0.42
	mpm.gravity = Vector3(0.0, 0.06, 0.0)
	mpm.turbulence_enabled = true
	mpm.turbulence_noise_strength = 0.35
	mpm.turbulence_noise_scale = 1.8
	mpm.scale_min = 0.55
	mpm.scale_max = 1.45
	mpm.color = Color(0.86, 0.94, 1.0, 0.5)
	var mist_alpha := Curve.new()
	mist_alpha.add_point(Vector2(0.0, 0.0))
	mist_alpha.add_point(Vector2(0.14, 1.0))
	mist_alpha.add_point(Vector2(0.70, 0.55))
	mist_alpha.add_point(Vector2(1.0, 0.0))
	var mist_curve := CurveTexture.new()
	mist_curve.curve = mist_alpha
	mpm.alpha_curve = mist_curve
	mist.process_material = mpm
	var mist_quad := QuadMesh.new()
	mist_quad.size = Vector2(0.5, 0.5)
	var mist_mat := StandardMaterial3D.new()
	mist_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mist_mat.billboard_keep_scale = true
	mist_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mist_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mist_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mist_mat.vertex_color_use_as_albedo = true
	mist_mat.albedo_color = Color(0.80, 0.90, 0.96, 0.8)
	mist_mat.albedo_texture = Dressing._soft_dot()
	mist_mat.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mist_mat.distance_fade_min_distance = 0.8
	mist_mat.distance_fade_max_distance = 3.5
	mist_quad.material = mist_mat
	mist.draw_pass_1 = mist_quad
	mist.position = Vector3(fall_dir.x * fall_land_r, 0.06, fall_dir.y * fall_land_r)
	fall_holder.add_child(mist)

	# quality + day/night watch for the spring extras (polled 4x/s, freed with the spring):
	# low turns refraction off and stops/hides the fall mist; the fall ribbon follows the night
	var world_ref: Node = get_parent()
	var watch := Timer.new()
	watch.name = "QualityWatch"
	watch.wait_time = 0.25
	watch.one_shot = false
	watch.autostart = true
	fall_holder.add_child(watch)
	watch.timeout.connect(func() -> void:
		if not is_instance_valid(wmat):
			return
		var go: Node = world_ref.get_node_or_null("GraphicsOptions") if is_instance_valid(world_ref) else null
		var preset := "ultra"
		if go != null:
			var pv: Variant = go.get("preset")
			if pv is String:
				preset = pv
		var low := preset == "low"
		wmat.set_shader_parameter("refraction", 0.0 if low else 0.02)
		wmat.set_shader_parameter("normal_scale", 0.22 if low else 0.30)
		if is_instance_valid(mist):
			mist.emitting = not low
			mist.visible = not low
		if is_instance_valid(fall_mat) and is_instance_valid(world_ref):
			var dn: Node = world_ref.get_node_or_null("DayNight")
			var night := 0.0
			if dn != null and dn.has_method("_night_factor"):
				night = clampf(float(dn.call("_night_factor")), 0.0, 1.0)
			fall_mat.set_shader_parameter("night", night)
	)

	# pebble bed under the water (always above the dug terrain, below the water surface)
	var bed := MeshInstance3D.new()
	bed.name = "Bed"
	bed.mesh = _pool_bed_mesh(SEED + 33, SPRING_RADIUS + 0.05)
	bed.material_override = _boulder_material()
	bed.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	spring.add_child(bed)

	# rim of real mossy rocks, half sunk, ringed round the basin; low pebbles overlap the
	# waterline so the shore reads as a broken, natural outline instead of a clean circle
	var rocks := _rock_scan_variants("rock_moss_set_01")
	var rim := Node3D.new()
	rim.name = "Rim"
	spring.add_child(rim)
	var rb := Batch.new()
	var rng_rim := RandomNumberGenerator.new()
	rng_rim.seed = SEED + 5
	var rock_meshes := {}
	if not rocks.is_empty():
		var pick := []
		for wanted in [2, 0, 1, 3]:
			if wanted < rocks.size():
				pick.append(wanted)
		for vi in pick:
			rock_meshes[str(vi)] = rocks[vi]["mesh"]
		for i in 16:
			var a := TAU * float(i) / 16.0 + rng_rim.randf_range(-0.13, 0.13)
			var rr := rng_rim.randf_range(SPRING_RADIUS - 0.10, SPRING_RADIUS + 0.52)
			var wp := Vector2(best.x + cos(a) * rr, best.y + sin(a) * rr)
			var gy := terrain.data.get_height(Vector3(wp.x, 0.0, wp.y))
			var vi: int = pick[rng_rim.randi() % pick.size()]
			var rock: Dictionary = rocks[vi]
			var sc: float = rng_rim.randf_range(0.55, 0.95) * 2.1 / maxf(rock["diameter"], 0.1)
			var h: float = rock["size"].y
			var ink := rng_rim.randf_range(0.2, 0.35)
			var yaw := rng_rim.randf() * TAU
			var xf := Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(sc, sc, sc)), Vector3(wp.x, gy - water_y - ink * h * sc, wp.y))
			rb.add("%d|%d|%d" % [vi, floori(wp.x / Batch.CELL), floori(wp.y / Batch.CELL)], xf, Color(0.95, 0.98, 0.94), Color(0, 0, 0, 1), rock["local"])
		# low pebbles breaking the waterline, some half in the pool (gap left at the fall landing)
		for i in 14:
			var a := rng_rim.randf() * TAU
			if fall_dir.dot(Vector2(cos(a), sin(a))) > 0.90:
				continue
			var rr := rng_rim.randf_range(SPRING_RADIUS - 0.42, SPRING_RADIUS + 0.18)
			var wp := Vector2(best.x + cos(a) * rr, best.y + sin(a) * rr)
			var gy := terrain.data.get_height(Vector3(wp.x, 0.0, wp.y))
			var vi: int = pick[rng_rim.randi() % pick.size()]
			var rock: Dictionary = rocks[vi]
			var sc: float = rng_rim.randf_range(0.22, 0.48) / maxf(rock["diameter"], 0.1)
			var h: float = rock["size"].y
			var ink := rng_rim.randf_range(0.28, 0.46)
			var yaw := rng_rim.randf() * TAU
			var xf := Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(sc, sc * 0.8, sc)), Vector3(wp.x, gy - water_y - ink * h * sc, wp.y))
			rb.add("%d|%d|%d" % [vi, floori(wp.x / Batch.CELL), floori(wp.y / Batch.CELL)], xf, Color(0.9, 0.95, 0.92), Color(0, 0, 0, 1), rock["local"])
		rb.build(rim, "Rim", rock_meshes, null, 75.0, true)
		# spout rock: a scanned mossy boulder on the far rim, half sunk, the cascade pours off it
		var sp_vi: int = pick[rng_rim.randi() % pick.size()]
		var sp_rock: Dictionary = rocks[sp_vi]
		var sp_sc: float = 1.65 / maxf(sp_rock["diameter"], 0.1)
		var sp_h: float = sp_rock["size"].y
		var sp_wp := Vector2(best.x + fall_dir.x * 2.52, best.y + fall_dir.y * 2.52)
		var sp_gy := terrain.data.get_height(Vector3(sp_wp.x, 0.0, sp_wp.y))
		var sp_yaw := atan2(fall_dir.x, fall_dir.y) + rng_rim.randf_range(-0.35, 0.35)
		var sp_basis := Basis(Vector3.UP, sp_yaw).scaled(Vector3(sp_sc * 1.1, sp_sc * 0.92, sp_sc))
		spout.mesh = sp_rock["mesh"]
		spout.transform = Transform3D(sp_basis, Vector3(sp_wp.x - best.x, sp_gy - water_y - 0.16 * sp_h * sp_sc, sp_wp.y - best.y)) * (sp_rock["local"] as Transform3D)
	else:
		# procedural fallback rocks when the scan is missing
		for i in 10:
			var a := TAU * float(i) / 10.0 + rng_rim.randf_range(-0.15, 0.15)
			if fall_dir.dot(Vector2(cos(a), sin(a))) > 0.92:
				continue
			var rr := rng_rim.randf_range(SPRING_RADIUS - 0.25, SPRING_RADIUS + 0.45)
			var wp := Vector2(best.x + cos(a) * rr, best.y + sin(a) * rr)
			var gy := terrain.data.get_height(Vector3(wp.x, 0.0, wp.y))
			var mi := MeshInstance3D.new()
			mi.name = "RimRock%d" % i
			mi.mesh = _fallback_rock_mesh(SEED + 120 + i, rng_rim.randf_range(0.26, 0.5), 0.5)
			mi.material_override = _boulder_material()
			mi.position = Vector3(wp.x - best.x, gy - water_y, wp.y - best.y)
			mi.rotation.y = rng_rim.randf() * TAU
			mi.scale = Vector3(1.0, rng_rim.randf_range(0.55, 0.85), 1.0)
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			rim.add_child(mi)
		spout.mesh = _fallback_rock_mesh(SEED + 44, 0.62, 0.5)
		spout.material_override = _boulder_material()
		spout.position = Vector3(fall_dir.x * 2.52, 0.38, fall_dir.y * 2.52)
		spout.rotation.y = atan2(fall_dir.x, fall_dir.y)
		spout.scale = Vector3(1.15, 0.85, 1.0)
	fall_holder.add_child(spout)
	_add_spring_pebbles_and_moss(spring, terrain, best, water_y, fall_dir)
	# ferns tucked round the rocks are placed by _build_ferns; motes + glow here
	var motes := GPUParticles3D.new()
	motes.name = "Motes"
	motes.amount = 90
	motes.lifetime = 7.0
	motes.preprocess = 7.0
	motes.local_coords = false
	motes.visibility_aabb = AABB(Vector3(-3.6, -0.5, -3.6), Vector3(7.2, 10.0, 7.2))
	motes.visibility_range_end = 90.0
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_axis = Vector3.UP
	pm.emission_ring_radius = SPRING_RADIUS * 0.72
	pm.emission_ring_inner_radius = 0.15
	pm.emission_ring_height = 0.12
	pm.direction = Vector3(0.05, 1.0, 0.03)
	pm.spread = 16.0
	pm.initial_velocity_min = 0.18
	pm.initial_velocity_max = 0.62
	pm.gravity = Vector3(0.0, 0.10, 0.0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.55
	pm.turbulence_noise_scale = 2.5
	pm.scale_min = 0.55
	pm.scale_max = 1.8
	pm.color = Color(0.62, 1.0, 0.86, 1.0)
	var alpha := Curve.new()
	alpha.add_point(Vector2(0.0, 0.0))
	alpha.add_point(Vector2(0.18, 1.0))
	alpha.add_point(Vector2(0.78, 1.0))
	alpha.add_point(Vector2(1.0, 0.0))
	var at := CurveTexture.new()
	at.curve = alpha
	pm.alpha_curve = at
	motes.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.10, 0.10)
	var mm := StandardMaterial3D.new()
	mm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mm.vertex_color_use_as_albedo = true
	mm.albedo_color = Color(0.55, 1.0, 0.80, 0.9)
	mm.albedo_texture = Dressing._soft_dot()
	mm.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mm.distance_fade_min_distance = 1.2
	mm.distance_fade_max_distance = 5.0
	quad.material = mm
	motes.draw_pass_1 = quad
	motes.position = Vector3(0.0, 0.08, 0.0)
	spring.add_child(motes)
	spring_mote_mat = mm
	var light := OmniLight3D.new()
	light.name = "Glow"
	light.light_color = Color(0.45, 1.0, 0.78)
	light.light_energy = 0.25
	light.omni_range = 8.5
	light.omni_attenuation = 1.7
	light.shadow_enabled = false
	light.position = Vector3(0.0, 0.7, 0.0)
	spring.add_child(light)
	spring_light = light
	return spring_position

static func _pool_bed_mesh(seed_value: int, radius: float) -> ArrayMesh:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.frequency = 0.9
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings := 4
	var segs := 18
	var prev := []
	for j in rings + 1:
		var f := float(j) / float(rings)
		var row := []
		for i in segs + 1:
			var a := TAU * float(i % segs) / float(segs)
			var rr := radius * f
			var n := noise.get_noise_2d(cos(a) * rr * 1.3, sin(a) * rr * 1.3) * 0.5 + 0.5
			var y := -0.50 + 0.20 * f * f + (n - 0.5) * 0.07
			var stone := Color(0.20, 0.22, 0.19).lerp(Color(0.32, 0.34, 0.28), n)
			var mossy := Color(0.12, 0.22, 0.14).lerp(Color(0.22, 0.34, 0.18), n)
			var col := stone.lerp(mossy, clampf(n * 0.9, 0.0, 1.0))
			row.append([Vector3(cos(a) * rr, y, sin(a) * rr), col, Vector3.UP])
		if j > 0:
			for i in segs:
				for q in [prev[i], row[i], row[i + 1], prev[i], row[i + 1], prev[i + 1]]:
					st.set_color(q[1])
					st.set_normal((q[2] as Vector3).normalized())
					st.set_uv(Vector2(0.5, 0.5))
					st.set_uv2(Vector2(0.0, 0.0))
					st.add_vertex(q[0])
		prev = row
	st.index()
	return st.commit()

## Radius the pool surface must reach to tuck under the bank all the way round: the
## farthest point where the terrain is still below the waterline, plus a margin so the
## depth fade (not the mesh edge) closes the shoreline.
static func _spring_water_extent(terrain: Terrain3D, best: Vector2, water_y: float) -> float:
	var max_r := SPRING_RADIUS
	if terrain != null and terrain.data != null:
		for i in 72:
			var a := TAU * float(i) / 72.0
			var last_below := 0.0
			var above_run := 0.0
			var r := 1.0
			while r <= 6.5:
				var h := terrain.data.get_height(Vector3(best.x + cos(a) * r, 0.0, best.y + sin(a) * r))
				if h < water_y + 0.05:
					last_below = r
					above_run = 0.0
				else:
					above_run += 0.15
					if above_run > 0.8:
						break
				r += 0.15
			max_r = maxf(max_r, last_below + 0.65)
	return clampf(max_r, SPRING_RADIUS, 7.0)

## Darkens the terrain colour map around the basin (wet bank and bed) and tints moss at
## the damp rim just above the waterline, so the shore reads wet rather than dusty.
static func _paint_wet_bank(terrain: Terrain3D, best: Vector2, water_y: float) -> void:
	if terrain == null or terrain.data == null:
		return
	var data := terrain.data
	var noise := FastNoiseLite.new()
	noise.seed = SEED + 91
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.55
	noise.fractal_octaves = 2
	for wx in range(floori(best.x - 4.6), ceili(best.x + 4.6) + 1):
		for wz in range(floori(best.y - 4.6), ceili(best.y + 4.6) + 1):
			if wx < -64 or wx > 63 or wz < -64 or wz > 63:
				continue
			var d := Vector2(wx, wz).distance_to(best)
			var wob := 0.25 * noise.get_noise_2d(wx, wz)
			if d > 4.4 + wob:
				continue
			var p3 := Vector3(wx, 0.0, wz)
			var dh := data.get_height(p3) - water_y
			if dh < -0.75 or dh > 0.85:
				continue
			var n := noise.get_noise_2d(wx * 1.7 + 3.0, wz * 1.7 - 5.0) * 0.5 + 0.5
			var wet := (1.0 - smoothstep(0.05, 0.70, dh)) * (0.65 + 0.45 * n)
			wet = clampf(wet, 0.0, 1.0)
			var c: Color = data.get_color(p3)
			var dark := 1.0 - 0.42 * wet
			var r := c.r * dark
			var g := c.g * dark
			var b := c.b * dark
			var moss := smoothstep(0.42, 0.80, n) * smoothstep(-0.05, 0.18, dh) * (1.0 - smoothstep(0.45, 0.85, dh))
			r = lerpf(r, r * 0.70, moss * 0.55)
			g = lerpf(g, g * 1.02, moss * 0.55)
			b = lerpf(b, b * 0.62, moss * 0.55)
			data.set_color(p3, Color(clampf(r, 0.0, 1.0), clampf(g, 0.0, 1.0), clampf(b, 0.0, 1.0), c.a))

## Rounded pebbles half sunk along the waterline and flattened moss clumps on the damp
## bank, one MultiMesh each (two draw calls, distance-cut) so the rim reads as a real
## natural shore whether or not the CC0 rock scans are installed.
static func _add_spring_pebbles_and_moss(spring: Node3D, terrain: Terrain3D, best: Vector2, water_y: float, fall_dir: Vector2) -> void:
	if spring == null or terrain == null or terrain.data == null:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 23
	var pebble_mesh := SphereMesh.new()
	pebble_mesh.radius = 0.5
	pebble_mesh.height = 0.72
	pebble_mesh.radial_segments = 8
	pebble_mesh.rings = 4
	var pebble_xf: Array[Transform3D] = []
	var pebble_col: Array[Color] = []
	for i in 140:
		if pebble_xf.size() >= 42:
			break
		var a := rng.randf() * TAU
		var rr := rng.randf_range(1.15, 3.15)
		var wp := Vector2(best.x + cos(a) * rr, best.y + sin(a) * rr)
		var gy := terrain.data.get_height(Vector3(wp.x, 0.0, wp.y))
		if absf(gy - water_y) > 0.24:
			continue
		if fall_dir.dot(Vector2(cos(a), sin(a))) > 0.93 and rr > 1.25:
			continue
		var sc := rng.randf_range(0.09, 0.22)
		var yaw := rng.randf() * TAU
		var sy := rng.randf_range(0.45, 0.75)
		var pos := Vector3(wp.x - best.x, gy - water_y + sc * 0.72 * sy * 0.16, wp.y - best.y)
		var basis := Basis(Vector3.UP, yaw).scaled(Vector3(sc, sc * sy, sc * rng.randf_range(0.75, 1.15)))
		pebble_xf.append(Transform3D(basis, pos))
		var tone := rng.randf_range(0.30, 0.56)
		var warm := rng.randf_range(0.0, 0.08)
		pebble_col.append(Color(tone + warm, tone + warm * 0.4, tone - 0.03))
	_spring_multimesh(spring, "Pebbles", pebble_mesh, pebble_xf, pebble_col, _boulder_material(), 48.0)

	var moss_mesh := SphereMesh.new()
	moss_mesh.radius = 0.5
	moss_mesh.height = 0.34
	moss_mesh.radial_segments = 10
	moss_mesh.rings = 4
	var moss_xf: Array[Transform3D] = []
	var moss_col: Array[Color] = []
	for i in 90:
		if moss_xf.size() >= 22:
			break
		var a := rng.randf() * TAU
		var rr := rng.randf_range(1.6, 3.4)
		var wp := Vector2(best.x + cos(a) * rr, best.y + sin(a) * rr)
		var gy := terrain.data.get_height(Vector3(wp.x, 0.0, wp.y))
		var dh := gy - water_y
		if dh < 0.02 or dh > 0.55:
			continue
		var sc := rng.randf_range(0.18, 0.42)
		var yaw := rng.randf() * TAU
		var pos := Vector3(wp.x - best.x, dh - 0.02 + sc * 0.34 * 0.12, wp.y - best.y)
		var basis := Basis(Vector3.UP, yaw).scaled(Vector3(sc, sc * rng.randf_range(0.35, 0.6), sc * rng.randf_range(0.75, 1.1)))
		moss_xf.append(Transform3D(basis, pos))
		var g := rng.randf_range(0.55, 0.85)
		moss_col.append(Color(g * 0.66, g, g * 0.44))
	var moss_mat := StandardMaterial3D.new()
	moss_mat.albedo_texture = _stone_texture()
	moss_mat.uv1_triplanar = true
	moss_mat.uv1_scale = Vector3(2.0, 2.0, 2.0)
	moss_mat.vertex_color_use_as_albedo = true
	moss_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	moss_mat.roughness = 1.0
	moss_mat.metallic_specular = 0.2
	_spring_multimesh(spring, "Moss", moss_mesh, moss_xf, moss_col, moss_mat, 42.0)

static func _spring_multimesh(parent: Node3D, node_name: String, mesh: Mesh, xfs: Array[Transform3D], cols: Array[Color], mat: Material, range_end: float) -> MultiMeshInstance3D:
	if parent == null or mesh == null or xfs.is_empty():
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])
		mm.set_instance_color(i, cols[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = range_end
	mmi.visibility_range_end_margin = 6.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	parent.add_child(mmi)
	return mmi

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
	for attempt in 1400:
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

## Procedural fallback rock (closed, lit with explicit outward normals; the material disables
## culling so a wrong winding can never show as black shards).
static func _fallback_rock_mesh(seed_value: int, radius: float, flatten_bottom: float) -> ArrayMesh:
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
			row.append([p, stone.lerp(moss, m), dir])
		grid.append(row)
	for j in lat_n:
		for i in lon_n:
			var a: Array = grid[j][i]
			var b: Array = grid[j][i + 1]
			var c: Array = grid[j + 1][i + 1]
			var d: Array = grid[j + 1][i]
			for q in [a, b, c, a, c, d]:
				st.set_color(q[1])
				st.set_normal(q[2])
				st.set_uv(Vector2(0.5, 0.5))
				st.set_uv2(Vector2(0.0, 0.0))
				st.add_vertex(q[0])
	st.index()
	return st.commit()

func _build_boulders(terrain: Terrain3D, rects: Array[Rect2], spring: Vector3) -> void:
	var holder := Node3D.new()
	holder.name = "Boulders"
	add_child(holder)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 3
	var meshes := {}
	var variants: Array = []
	var scanned := _rock_scan_variants("rock_moss_set_01")
	if not scanned.is_empty():
		for vi in scanned.size():
			var rock: Dictionary = scanned[vi]
			if _mesh_tris(rock["mesh"]) > 14000:
				continue
			variants.append(rock)
			meshes[str(variants.size() - 1)] = rock["mesh"]
	if variants.is_empty():
		for v in 3:
			var m := _fallback_rock_mesh(SEED + 40 + v, [0.72, 0.5, 0.36][v], 0.5)
			meshes[str(v)] = m
			variants.append({"mesh": m, "local": Transform3D.IDENTITY, "size": Vector3(1.0, 0.7, 1.0), "diameter": 1.0})
	var batch := Batch.new()
	var placed := 0
	var target := 34 if not scanned.is_empty() else 60
	for attempt in 900:
		if placed >= target:
			break
		var p := Vector2(rng.randf_range(-54.0, 54.0), rng.randf_range(-54.0, 54.0))
		var roll := rng.randf()
		if roll < 0.28 and rects.size() > 0:
			var r: Rect2 = rects[rng.randi() % rects.size()]
			var side := rng.randi_range(0, 3)
			var s := rng.randf()
			var o := rng.randf_range(1.2, 3.6)
			match side:
				0: p = Vector2(r.position.x - o, r.position.y + s * r.size.y)
				1: p = Vector2(r.end.x + o, r.position.y + s * r.size.y)
				2: p = Vector2(r.position.x + s * r.size.x, r.position.y - o)
				_: p = Vector2(r.position.x + s * r.size.x, r.end.y + o)
		elif roll < 0.42 and spring != Vector3.ZERO:
			var a := rng.randf() * TAU
			var rr := rng.randf_range(SPRING_RADIUS + 2.2, SPRING_RADIUS + 6.5)
			p = Vector2(spring.x + cos(a) * rr, spring.z + sin(a) * rr)
		var vi := rng.randi() % variants.size()
		var rock: Dictionary = variants[vi]
		var target_w := rng.randf_range(1.1, 2.6) * (1.0 if rng.randf() < 0.85 else 1.35)
		var sc := target_w / maxf(rock["diameter"], 0.1)
		var h: float = rock["size"].y * sc
		var rad := target_w * 0.5
		if absf(p.x) > PLAY_LIMIT or absf(p.y) > PLAY_LIMIT:
			continue
		if p.length() < 7.0:
			continue
		if absf(p.y - Dressing.track_z(p.x)) < Dressing.TRACK_HALF + rad + 0.3:
			continue
		if not _clear_of_ruins(p, rects, rad + 0.2):
			continue
		if not _clear_of_spots(p, rad + 0.6):
			continue
		if spring != Vector3.ZERO and p.distance_to(Vector2(spring.x, spring.z)) < SPRING_RADIUS + 0.9 + rad:
			continue
		if absf(p.x) < 7.0 and p.y < 4.0 and rad > 0.7:
			continue
		var gy := _ground(terrain, p)
		var yaw := rng.randf() * TAU
		var ink := rng.randf_range(0.18, 0.32)
		var xf := Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(sc, sc, sc)), Vector3(p.x, gy - ink * h, p.y))
		var tint := Color(rng.randf_range(0.88, 1.05), rng.randf_range(0.92, 1.06), rng.randf_range(0.86, 1.02))
		batch.add("%d|%d|%d" % [vi, floori(p.x / Batch.CELL), floori(p.y / Batch.CELL)], xf, tint, Color(0, 0, 0, 1), rock.get("local", Transform3D.IDENTITY))
		placed += 1
	batch.build(holder, "Rocks", meshes, null if not scanned.is_empty() else _boulder_material(), 72.0, true)

# ------------------------------------------------------------------ ferns and grass

## Procedural fallback fern: small (<= 0.7 m), dark saturated green, many thin curved fronds.
static func _fallback_fern_mesh(seed_value: int, height: float, fronds: int) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for f in fronds:
		var ang := TAU * float(f) / float(fronds) + rng.randf_range(-0.25, 0.25)
		var out := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-sin(ang), 0.0, cos(ang))
		var flen := height * rng.randf_range(1.05, 1.45)
		var wmax := height * rng.randf_range(0.085, 0.12)
		var segs := 7
		var arch := rng.randf_range(1.2, 1.8)
		var rows := []
		for j in segs + 1:
			var t := float(j) / float(segs)
			var radial := flen * (t * 0.92 + 0.06 * t * t)
			var yy := height * (sin(t * PI * 0.62) * (0.95 - 0.72 * t * arch))
			var w := wmax * (pow(sin(maxf(t, 0.03) * PI), 0.7) * 0.8 + 0.1)
			var c := Vector3(0.0, yy, 0.0) + out * radial
			var l := c - side * w + Vector3(0.0, -w * 0.4, 0.0)
			var r := c + side * w + Vector3(0.0, -w * 0.4, 0.0)
			var m := c + Vector3(0.0, w * 0.4, 0.0)
			var tone := rng.randf_range(0.88, 1.08)
			var col_mid := Color(0.10, 0.26, 0.08).lerp(Color(0.16, 0.34, 0.11), t) * tone
			var col_edge := Color(0.12, 0.30, 0.09).lerp(Color(0.22, 0.42, 0.14), t) * tone
			rows.append([[l, col_edge, t], [m, col_mid, t], [r, col_edge, t]])
		for j in segs:
			var ra: Array = rows[j]
			var rb: Array = rows[j + 1]
			_quad(st, [ra[0], ra[1], rb[1], rb[0]])
			_quad(st, [ra[1], ra[2], rb[2], rb[1]])
	st.index()
	st.generate_normals()
	return Dressing._lod_mesh(st)

## Procedural fallback grass: darker, dense clump of many thin curving blades.
static func _fallback_grass_mesh(seed_value: int, blades: int, height: float) -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for bl in blades:
		var ang := rng.randf() * TAU
		var rr := sqrt(rng.randf()) * 0.22
		var base := Vector3(cos(ang) * rr, 0.0, sin(ang) * rr)
		var out := Vector3(cos(ang + rng.randf_range(-0.7, 0.7)), 0.0, sin(ang + rng.randf_range(-0.7, 0.7)))
		var side := Vector3(-out.z, 0.0, out.x)
		var h := height * rng.randf_range(0.6, 1.2)
		var lean_amt := rng.randf_range(0.15, 0.5)
		var w := rng.randf_range(0.016, 0.03)
		var col_base := Color(0.08, 0.17, 0.05) * rng.randf_range(0.88, 1.1)
		var col_tip := Color(0.22, 0.36, 0.11) * rng.randf_range(0.85, 1.12)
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
				for q in [ra[0], rb[0], ra[1]]:
					st.set_color(q[1])
					st.set_uv2(Vector2(float(q[2]), 0.0))
					st.set_uv(Vector2(0.5, float(q[2])))
					st.add_vertex(q[0])
	st.index()
	st.generate_normals()
	return Dressing._lod_mesh(st)

static func _quad(st: SurfaceTool, pts: Array) -> void:
	var order := [0, 2, 1, 0, 3, 2]
	for idx in order:
		var q: Array = pts[idx]
		st.set_color(q[1])
		st.set_uv2(Vector2(float(q[2]), 0.0))
		st.set_uv(Vector2(0.5, float(q[2])))
		st.add_vertex(q[0])

func _build_ferns(terrain: Terrain3D, rects: Array[Rect2], spring: Vector3) -> void:
	var holder := Node3D.new()
	holder.name = "Ferns"
	add_child(holder)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 4
	var meshes := {}
	var variants: Array = []
	var scanned := _foliage_scan_variants("fern_02", _fern_variants, 0.07, 0.02, Color(0.32, 0.5, 0.2), 0.5, [], 0)
	if not scanned.is_empty():
		for vi in scanned.size():
			variants.append(scanned[vi])
			meshes[str(vi)] = scanned[vi]["mesh"]
	else:
		var fh := [0.42, 0.56, 0.36]
		for v in 3:
			var m := _fallback_fern_mesh(SEED + 50 + v, fh[v], 9)
			meshes[str(v)] = m
			variants.append({"mesh": m, "local": Transform3D.IDENTITY, "size": Vector3(0.7, fh[v], 0.7), "diameter": 0.7, "height": fh[v]})
	var mat := null if not scanned.is_empty() else _foliage_material(0.10, 0.025, Color(0.40, 0.58, 0.22), 0.6)
	var batch := Batch.new()
	var placed := 0
	for attempt in 1100:
		if placed >= 86:
			break
		var p := Vector2.ZERO
		var roll := rng.randf()
		if roll < 0.36 and rects.size() > 0:
			var r: Rect2 = rects[rng.randi() % rects.size()]
			var side := rng.randi_range(0, 3)
			var s := rng.randf()
			var o := rng.randf_range(0.35, 2.4)
			match side:
				0: p = Vector2(r.position.x - o, r.position.y + s * r.size.y)
				1: p = Vector2(r.end.x + o, r.position.y + s * r.size.y)
				2: p = Vector2(r.position.x + s * r.size.x, r.position.y - o)
				_: p = Vector2(r.position.x + s * r.size.x, r.end.y + o)
		elif roll < 0.62 and spring != Vector3.ZERO:
			var a := rng.randf() * TAU
			var rr := rng.randf_range(SPRING_RADIUS + 0.35, SPRING_RADIUS + 2.6)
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
		if not _clear_of_spots(p, 1.2):
			continue
		if spring != Vector3.ZERO and p.distance_to(Vector2(spring.x, spring.z)) < SPRING_RADIUS + 0.3:
			continue
		var vi := rng.randi() % variants.size()
		var fern: Dictionary = variants[vi]
		var base_h: float = fern["height"]
		# ferns stay small: 0.32 .. 0.68 m tall
		var sc := rng.randf_range(0.32, 0.68) / maxf(base_h, 0.05)
		sc = clampf(sc, 0.35, 2.2)
		var gy := _ground(terrain, p)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc, sc))
		var xf := Transform3D(basis, Vector3(p.x, gy - 0.02, p.y))
		# darker, more saturated green than the scan
		var tint := Color(rng.randf_range(0.66, 0.82), rng.randf_range(0.92, 1.08), rng.randf_range(0.60, 0.78))
		batch.add("%d|%d|%d" % [vi, floori(p.x / Batch.CELL), floori(p.y / Batch.CELL)], xf, tint, Color(p.x, gy, p.y, base_h * sc), fern.get("local", Transform3D.IDENTITY))
		placed += 1
	batch.build(holder, "Fronds", meshes, mat, 45.0, false)

func _build_grass(terrain: Terrain3D, rects: Array[Rect2], spring: Vector3) -> void:
	var holder := Node3D.new()
	holder.name = "Grass"
	add_child(holder)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 5
	var meshes := {}
	var variants: Array = []
	# pick the cheapest scanned grass plants (tall/mid/small); LODs handle the distance
	var scanned := _foliage_scan_variants("grass_medium_01", _grass_variants, 0.14, 0.03, Color(0.38, 0.5, 0.2), 0.5, [3, 4, 5, 2, 0, 6], 1700)
	if not scanned.is_empty():
		for vi in scanned.size():
			variants.append(scanned[vi])
			meshes[str(vi)] = scanned[vi]["mesh"]
	else:
		var gh := [0.42, 0.34, 0.50]
		for v in 3:
			var m := _fallback_grass_mesh(SEED + 60 + v, 14, gh[v])
			meshes[str(v)] = m
			variants.append({"mesh": m, "local": Transform3D.IDENTITY, "size": Vector3(0.4, gh[v], 0.4), "diameter": 0.4, "height": gh[v]})
	var mat := null if not scanned.is_empty() else _foliage_material(0.16, 0.03, Color(0.45, 0.55, 0.22), 0.55)
	var batch := Batch.new()
	var placed := 0
	for attempt in 1600:
		if placed >= 420:
			break
		var p := Vector2.ZERO
		var roll := rng.randf()
		if roll < 0.24 and rects.size() > 0:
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
			p = Vector2(x, Dressing.track_z(x) + side_sign * rng.randf_range(Dressing.TRACK_HALF + 0.25, Dressing.TRACK_HALF + 2.0))
		elif roll < 0.56 and spring != Vector3.ZERO:
			var a := rng.randf() * TAU
			var rr := rng.randf_range(SPRING_RADIUS + 0.5, SPRING_RADIUS + 6.5)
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
		if not _clear_of_spots(p, 0.9):
			continue
		if spring != Vector3.ZERO and p.distance_to(Vector2(spring.x, spring.z)) < SPRING_RADIUS + 0.25:
			continue
		var vi := rng.randi() % variants.size()
		var grass: Dictionary = variants[vi]
		var base_h: float = grass["height"]
		# scanned plants are 0.24..0.32 m tall; scale them to 0.28 .. 0.55 m clumps
		var sc := rng.randf_range(0.30, 0.58) / maxf(base_h, 0.05)
		sc = clampf(sc, 0.9, 3.2)
		var gy := _ground(terrain, p)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc * rng.randf_range(0.85, 1.2), sc))
		var xf := Transform3D(basis, Vector3(p.x, gy - 0.02, p.y))
		# darker dense green
		var tint := Color(rng.randf_range(0.62, 0.8), rng.randf_range(0.86, 1.02), rng.randf_range(0.54, 0.72))
		batch.add("%d|%d|%d" % [vi, floori(p.x / Batch.CELL), floori(p.y / Batch.CELL)], xf, tint, Color(p.x, gy, p.y, base_h * sc), grass.get("local", Transform3D.IDENTITY))
		placed += 1
	batch.build(holder, "Tufts", meshes, mat, 34.0, false, 6.0)

# ------------------------------------------------------------------ karst cliffs and floating mountains

## Vertical water-streak variation baked into the stone vertex colour (enabled only when the
## CC0 rock scans are present): bands vary around the tower and only slowly with height.
static func _karst_streaked(rgb: Color, p: Vector3) -> Color:
	var s1 := 0.5 + 0.5 * sin(p.x * 0.115 + p.z * 0.083 + sin(p.y * 0.035) * 1.1)
	var s2 := 0.5 + 0.5 * sin(p.x * 0.29 - p.z * 0.17 + sin(p.y * 0.07 + 0.8) * 0.7 + 1.7)
	var s := 0.55 * s1 + 0.45 * s2
	var v := PEAK_STREAK_MIN + PEAK_STREAK_AMP * s
	return Color(rgb.r * v, rgb.g * v * (0.985 + 0.03 * s), rgb.b * v * 0.95)

static func _karst_vert(st: SurfaceTool, p: Vector3, veg: float, n: Vector3, rgb: Color) -> void:
	if _peak_scan:
		rgb = _karst_streaked(rgb, p)
	st.set_color(Color(rgb.r, rgb.g, rgb.b, veg))
	st.set_normal(n.normalized())
	st.set_uv(Vector2(p.x + p.z, p.y) * 0.01)
	st.set_uv2(Vector2(0.0, 0.0))
	st.add_vertex(p)

static func _karst_quad(st: SurfaceTool, a: Array, b: Array, c: Array, d: Array, rgb: Color) -> void:
	for q in [a, b, c, a, c, d]:
		_karst_vert(st, q[0], q[1], q[2], rgb)

static func _karst_tri(st: SurfaceTool, a: Array, b: Array, c: Array, rgb: Color) -> void:
	for q in [a, b, c]:
		_karst_vert(st, q[0], q[1], q[2], rgb)

## Snow (snow) and dry leaf litter (red_leaf_ground) on the high peaks: blended by world
## height (cross-fading between dry leaves and snow), only on up-facing ledges and tops, and
## broken into patches by position noise so it reads as patches, never a flat wash. Returns
## (leaf alpha, snow alpha, patch shade). cover is [leaf dict or null, snow dict or null];
## empty when no CC0 files are fetched.
static func _cover_patch(p: Vector3) -> float:
	var q1 := sin(p.x * 0.052 + sin(p.z * 0.041 + 1.3) * 1.6 + sin(p.y * 0.037))
	var q2 := sin(p.z * 0.081 - p.x * 0.029 + sin(p.y * 0.06 + p.x * 0.02) * 1.1 + 2.1)
	var q3 := sin(p.x * 0.21 + p.z * 0.17 + p.y * 0.13 + 0.6)
	return smoothstep(COVER_PATCH_LO, COVER_PATCH_HI, q1 * 0.5 + q2 * 0.32 + q3 * 0.18)

static func _cover_weights(p: Vector3, n: Vector3) -> Vector3:
	var snow_h := smoothstep(COVER_SNOW_BASE, COVER_SNOW_FULL, p.y)
	var leaf_h := smoothstep(COVER_LEAF_BASE, COVER_LEAF_FULL, p.y) * (1.0 - snow_h)
	var up := smoothstep(COVER_SLOPE_MIN, COVER_SLOPE_FULL, n.y)
	var patch := _cover_patch(p)
	var cover := up * patch
	return Vector3(leaf_h * cover, snow_h * cover, patch)

static func _cover_put(st: SurfaceTool, p: Vector3, n: Vector3, alpha: float, shade: float) -> void:
	var tone := 0.76 + 0.26 * shade
	st.set_color(Color(tone, tone, tone, clampf(alpha, 0.0, 1.0)))
	st.set_normal(n)
	st.set_uv(Vector2(p.x + p.z, p.y) * 0.1)
	st.set_uv2(Vector2.ZERO)
	st.add_vertex(p + n * COVER_OFFSET)

static func _cover_tri(cover: Array, p0: Vector3, p1: Vector3, p2: Vector3, n0: Vector3, n1: Vector3, n2: Vector3) -> void:
	if cover.size() != 2:
		return
	var w0 := _cover_weights(p0, n0)
	var w1 := _cover_weights(p1, n1)
	var w2 := _cover_weights(p2, n2)
	var leaf: Dictionary = cover[0]
	var leaf_st: SurfaceTool = leaf.get("st", null)
	if leaf_st != null and maxf(w0.x, maxf(w1.x, w2.x)) > 0.02:
		_cover_put(leaf_st, p0, n0, w0.x, w0.z)
		_cover_put(leaf_st, p1, n1, w1.x, w1.z)
		_cover_put(leaf_st, p2, n2, w2.x, w2.z)
		leaf["count"] = int(leaf.get("count", 0)) + 3
	var snow: Dictionary = cover[1]
	var snow_st: SurfaceTool = snow.get("st", null)
	if snow_st != null and maxf(w0.y, maxf(w1.y, w2.y)) > 0.02:
		_cover_put(snow_st, p0, n0, w0.y, w0.z)
		_cover_put(snow_st, p1, n1, w1.y, w1.z)
		_cover_put(snow_st, p2, n2, w2.y, w2.z)
		snow["count"] = int(snow.get("count", 0)) + 3

static func _cover_quad(cover: Array, a: Array, b: Array, c: Array, d: Array, na: Vector3, nb: Vector3, nc: Vector3, nd: Vector3) -> void:
	_cover_tri(cover, a[0] as Vector3, b[0] as Vector3, c[0] as Vector3, na, nb, nc)
	_cover_tri(cover, a[0] as Vector3, c[0] as Vector3, d[0] as Vector3, na, nc, nd)

## One karst tower: near-vertical cliffs carved by deep vertical fluting and sharp cracks,
## horizontal erosion shelves, non-circular sections and strongly irregular silhouettes.
## kind: 0 flat/table top, 1 broken jagged top, 2 shoulder bench, 3 overhang + undercut,
## 4 slender spire, 5 twin summit. Vertex tuples are [position, vegetation hint]; normals are
## computed from the grid and oriented outward. Tree spots [position, scale] are collected
## for the pine clumps on crowns and ledges. cover (optional) receives the height-blended
## snow / leaf-litter copy of the upper faces.
static func _add_karst(st: SurfaceTool, noise: FastNoiseLite, cx: float, cz: float, base_radius: float, height: float, sides: int, segs: int, tint: Color, phase: float, lean_x: float, lean_z: float, kind: int, tree_spots: Array, cover: Array = []) -> void:
	var rgb := Color(tint.r, tint.g, tint.b * 0.97)
	var flutes := int(4.0 + fmod(absf(phase * 1.37), 4.0))
	var crown_amt := 0.25
	var crown_start := 0.82
	var shoulder_bulge := 0.0
	var shoulder_t := 0.48
	var overhang_bulge := 0.0
	var undercut := 0.0
	var top_var := 0.05
	var twin_a := phase * 1.7
	match kind:
		0:
			crown_amt = 0.20
			crown_start = 0.86
			top_var = 0.04
		1:
			crown_amt = 0.34
			crown_start = 0.74
			top_var = 0.15
		2:
			crown_amt = 0.32
			crown_start = 0.84
			shoulder_bulge = 0.22
			shoulder_t = 0.48
			top_var = 0.06
		3:
			crown_amt = 0.26
			crown_start = 0.88
			overhang_bulge = 0.30
			undercut = 0.18
			top_var = 0.06
		4:
			crown_amt = 0.66
			crown_start = 0.56
			top_var = 0.05
		5:
			crown_amt = 0.14
			crown_start = 0.90
			top_var = 0.0
	var cols := sides
	var grid := []
	for j in segs + 1:
		var t := float(j) / float(segs)
		var row := []
		for i in cols:
			var a := TAU * float(i) / float(cols)
			var col_top := 1.0
			if kind == 5:
				var da1 := wrapf(a - twin_a, -PI, PI)
				var da2 := wrapf(a - twin_a - PI, -PI, PI)
				var lobe := maxf(exp(-pow(da1 / 0.62, 2.0)), exp(-pow(da2 / 0.62, 2.0)))
				col_top = 0.72 + 0.28 * lobe
			elif kind == 1:
				col_top = 1.0 - top_var * (0.5 + 0.5 * noise.get_noise_2d(cos(a) * 2.3 + phase, sin(a) * 2.3 + phase * 0.71))
			elif kind == 0:
				col_top = 1.0 - top_var * (0.5 + 0.5 * sin(a + phase)) - 0.02 * (0.5 + 0.5 * noise.get_noise_1d(a * 2.0 + phase))
			else:
				col_top = 1.0 - top_var * (0.5 + 0.5 * noise.get_noise_1d(a * 1.3 + phase))
			var y := -8.0 + (height * col_top + 8.0) * t
			var foot := 1.0 + 0.18 * exp(-t * 7.0)
			var crown := 1.0 - crown_amt * pow(smoothstep(crown_start, 1.0, t), 1.5)
			var prof := foot * crown * (1.0 - 0.10 * t)
			prof += shoulder_bulge * exp(-pow((t - shoulder_t) / 0.075, 2.0))
			prof += overhang_bulge * exp(-pow((t - 0.72) / 0.13, 2.0)) * (1.0 - smoothstep(0.86, 0.98, t))
			prof -= undercut * smoothstep(0.08, 0.45, t) * (1.0 - smoothstep(0.50, 0.78, t))
			prof = maxf(prof, 0.18)
			# deep vertical fluting (two harmonics), wandering cracks and a non-circular section
			var wobble := 0.40 * sin(a * 2.0 + y * 0.04 + phase) + 0.22 * sin(a * 3.0 - y * 0.03 + phase * 2.0)
			var g1 := 0.5 + 0.5 * sin(a * flutes + wobble + phase)
			var g2 := 0.5 + 0.5 * sin(a * (flutes * 2 + 1) + wobble * 1.6 + phase * 1.7 + y * 0.021)
			var slit := pow(maxf(0.0, sin(a * (flutes + 2) + phase * 1.9 + y * 0.033 + wobble * 0.5)), 14.0)
			var flute_factor := 1.0 - 0.26 * pow(1.0 - g1, 2.0) - 0.07 * pow(1.0 - g2, 2.0) - 0.10 * slit
			var n := noise.get_noise_3d(cos(a) * 1.5 + phase, y * 0.05 + phase * 2.0, sin(a) * 1.5) * 0.5 + 0.5
			var lobe_a := 1.0 + 0.11 * sin(a * 2.0 + phase * 0.6) + 0.07 * sin(a * 3.0 + phase * 1.3)
			var shelf := smoothstep(0.34, 0.60, noise.get_noise_2d(phase * 5.0 + a * 0.22, y * 0.13))
			var r := base_radius * prof * lobe_a * flute_factor * (0.88 + 0.24 * n) * (1.0 - 0.09 * shelf)
			var yy := y + 0.7 * noise.get_noise_2d(cos(a) * 2.4 + phase, y * 0.16) * (0.15 + t * 0.85)
			var lead := t * t
			var p := Vector3(cx + cos(a) * r + lean_x * lead, yy, cz + sin(a) * r + lean_z * lead)
			var veg := clampf(smoothstep(0.84, 0.99, t) * 0.90 + 0.62 * shelf * smoothstep(0.22, 0.58, t), 0.0, 0.90)
			row.append([p, veg])
		grid.append(row)
	# normals from the grid, oriented outward (and upward on ledges)
	var nrm_grid := []
	for j in segs + 1:
		var nrow := []
		for i in cols:
			var im := (i - 1 + cols) % cols
			var ip := (i + 1) % cols
			var p_a: Vector3 = grid[j][ip][0] - grid[j][im][0]
			var p_t: Vector3
			if j == 0:
				p_t = grid[1][i][0] - grid[0][i][0]
			elif j == segs:
				p_t = grid[segs][i][0] - grid[segs - 1][i][0]
			else:
				p_t = grid[j + 1][i][0] - grid[j - 1][i][0]
			var nr := p_t.cross(p_a)
			var pv: Vector3 = grid[j][i][0]
			var rad := Vector3(pv.x - cx, 0.0, pv.z - cz)
			if nr.length() < 0.000001:
				nr = rad if rad.length() > 0.01 else Vector3.UP
			elif nr.dot(rad) < 0.0:
				nr = -nr
			nrow.append(nr.normalized())
		nrm_grid.append(nrow)
	# sides
	for j in segs:
		for i in cols:
			var i1 := (i + 1) % cols
			var a: Array = grid[j][i]
			var b: Array = grid[j][i1]
			var c: Array = grid[j + 1][i1]
			var d: Array = grid[j + 1][i]
			var na: Vector3 = nrm_grid[j][i]
			var nb: Vector3 = nrm_grid[j][i1]
			var nc: Vector3 = nrm_grid[j + 1][i1]
			var nd: Vector3 = nrm_grid[j + 1][i]
			_karst_vert(st, a[0], a[1], na, rgb)
			_karst_vert(st, b[0], b[1], nb, rgb)
			_karst_vert(st, c[0], c[1], nc, rgb)
			_karst_vert(st, a[0], a[1], na, rgb)
			_karst_vert(st, c[0], c[1], nc, rgb)
			_karst_vert(st, d[0], d[1], nd, rgb)
			if not cover.is_empty():
				_cover_quad(cover, a, b, c, d, na, nb, nc, nd)
	# flat / broken / twin crown: crisp rim, inner ring, center point
	var top_row: Array = grid[segs]
	var mean_top := 0.0
	for i in cols:
		mean_top += (top_row[i][0] as Vector3).y
	mean_top /= float(cols)
	var cap_frac := 0.58
	if kind == 4:
		cap_frac = 0.34
	elif kind == 5:
		cap_frac = 0.50
	var center := Vector3(cx + lean_x, mean_top - 0.03 * height, cz + lean_z)
	var cap_rgb := Color(rgb.r * 1.04, rgb.g * 1.03, rgb.b)
	var inner := []
	for i in cols:
		var tp: Vector3 = top_row[i][0]
		var rad := Vector3(tp.x - cx, 0.0, tp.z - cz)
		var in_p := Vector3(center.x + rad.x * cap_frac, lerpf(center.y, tp.y, 0.62) - 0.02 * height, center.z + rad.z * cap_frac)
		inner.append(in_p)
	for i in cols:
		var i1 := (i + 1) % cols
		var tp0: Vector3 = top_row[i][0]
		var tp1: Vector3 = top_row[i1][0]
		var in0: Vector3 = inner[i]
		var in1: Vector3 = inner[i1]
		var n0 := (Vector3(tp0.x - cx, 0.0, tp0.z - cz).normalized() * 0.45 + Vector3.UP).normalized()
		var n1 := (Vector3(tp1.x - cx, 0.0, tp1.z - cz).normalized() * 0.45 + Vector3.UP).normalized()
		var ni0 := (Vector3(in0.x - cx, 0.0, in0.z - cz).normalized() * 0.2 + Vector3.UP).normalized()
		var ni1 := (Vector3(in1.x - cx, 0.0, in1.z - cz).normalized() * 0.2 + Vector3.UP).normalized()
		_karst_vert(st, tp0, 0.85, n0, cap_rgb)
		_karst_vert(st, tp1, 0.85, n1, cap_rgb)
		_karst_vert(st, in1, 0.85, ni1, cap_rgb)
		_karst_vert(st, tp0, 0.85, n0, cap_rgb)
		_karst_vert(st, in1, 0.85, ni1, cap_rgb)
		_karst_vert(st, in0, 0.85, ni0, cap_rgb)
		_karst_vert(st, in0, 0.85, ni0, cap_rgb)
		_karst_vert(st, in1, 0.85, ni1, cap_rgb)
		_karst_vert(st, center, 0.85, Vector3.UP, cap_rgb)
		if not cover.is_empty():
			_cover_tri(cover, tp0, tp1, in1, n0, n1, ni1)
			_cover_tri(cover, tp0, in1, in0, n0, ni1, ni0)
			_cover_tri(cover, in0, in1, center, ni0, ni1, Vector3.UP)
	# tree spots on the crown (and on the shoulder bench)
	var n_trees := 1
	match kind:
		0, 1:
			n_trees = 2 + int(absf(phase * 3.1)) % 2
		2:
			n_trees = 3
		3:
			n_trees = 2 if absf(sin(phase * 2.1)) > 0.45 else 1
		4:
			n_trees = 2 if absf(sin(phase * 1.7)) > 0.55 else 1
		5:
			n_trees = 3
	for k in n_trees:
		var rim_idx := int(floor(fposmod(phase * 2.3 + float(k) * 2.1, TAU) / TAU * float(cols))) % cols
		var tp: Vector3 = top_row[rim_idx][0]
		var in_pt: Vector3 = inner[rim_idx]
		var f := 0.12 + 0.55 * absf(sin(phase * 0.9 + float(k) * 2.7 + 0.4))
		var base := in_pt.lerp(tp, f).lerp(center, 0.15)
		base.y -= 0.25
		var sc := 0.85 + 0.55 * absf(sin(phase * 1.3 + float(k) * 1.7))
		tree_spots.append([base, sc])
	if kind == 2:
		var ji := clampi(int(round(shoulder_t * float(segs))), 1, segs - 1)
		var si := int(floor(fposmod(phase * 1.9, TAU) / TAU * float(cols))) % cols
		var sp: Vector3 = grid[ji][si][0]
		var out := Vector3(sp.x - cx, 0.0, sp.z - cz).normalized()
		tree_spots.append([sp + out * base_radius * 0.05 + Vector3(0.0, -0.2, 0.0), 0.72 + 0.22 * absf(sin(phase * 1.3))])
	# mossy ledges on the flanks get an extra pine
	if absf(sin(phase * 2.7)) > 0.35:
		var best_j := -1
		var best_i := -1
		var best_up := 0.0
		for j in range(2, segs):
			for i in cols:
				var ny: float = nrm_grid[j][i].y
				if ny > 0.5 and ny > best_up:
					best_up = ny
					best_j = j
					best_i = i
		if best_j > 0:
			var lp: Vector3 = grid[best_j][best_i][0]
			if lp.y > 8.0:
				tree_spots.append([lp + Vector3(0.0, -0.2, 0.0), 0.72 + 0.20 * absf(sin(phase * 1.1))])

## Tiny conifer for floating mountain tops: trunk + three ragged foliage cones.
static func _add_tree(st: SurfaceTool, x: float, y: float, z: float, height: float, rng: RandomNumberGenerator) -> void:
	var trunk_h := height * 0.32
	var trunk_col := Color(0.30, 0.24, 0.17)
	var green_col := Color(0.30 + rng.randf_range(-0.05, 0.08), 0.48 + rng.randf_range(-0.06, 0.08), 0.19 + rng.randf_range(-0.03, 0.04))
	var r := height * 0.045
	for i in 5:
		var a0 := TAU * float(i) / 5.0
		var a1 := TAU * float(i + 1) / 5.0
		var p0 := Vector3(x + cos(a0) * r, y, z + sin(a0) * r)
		var p1 := Vector3(x + cos(a1) * r, y, z + sin(a1) * r)
		var p2 := Vector3(x + cos(a0) * r * 0.7, y + trunk_h, z + sin(a0) * r * 0.7)
		var p3 := Vector3(x + cos(a1) * r * 0.7, y + trunk_h, z + sin(a1) * r * 0.7)
		var nrm := Vector3(cos(a0), 0.15, sin(a0))
		for q in [p0, p1, p3, p0, p3, p2]:
			st.set_color(Color(trunk_col.r, trunk_col.g, trunk_col.b, 0.12))
			st.set_normal(nrm)
			st.set_uv(Vector2(0.5, 0.5))
			st.set_uv2(Vector2(0.0, 0.0))
			st.add_vertex(q)
	for tier in 3:
		var t := float(tier) / 2.0
		var base_y := y + trunk_h * 0.55 + height * 0.58 * t
		var ch := height * (0.38 - 0.06 * t)
		var cr := height * (0.36 - 0.11 * t)
		_cone(st, x, base_y, z, cr, ch, 7, green_col, 1.0)

static func _cone(st: SurfaceTool, x: float, base_y: float, z: float, radius: float, h: float, sides: int, col: Color, veg: float) -> void:
	var apex := Vector3(x, base_y + h, z)
	for i in sides:
		var a0 := TAU * float(i) / float(sides)
		var a1 := TAU * float(i + 1) / float(sides)
		var p0 := Vector3(x + cos(a0) * radius, base_y, z + sin(a0) * radius)
		var p1 := Vector3(x + cos(a1) * radius, base_y, z + sin(a1) * radius)
		var n0 := Vector3(cos(a0) * h, radius, sin(a0) * h).normalized()
		var n1 := Vector3(cos(a1) * h, radius, sin(a1) * h).normalized()
		var na := Vector3.UP
		for q in [[p0, n0], [apex, na], [p1, n1]]:
			st.set_color(Color(col.r, col.g, col.b, veg))
			st.set_normal(q[1])
			st.set_uv(Vector2(0.5, 0.5))
			st.set_uv2(Vector2(0.0, 0.0))
			st.add_vertex(q[0])

## Small ragged pine-like tree (trunk + four ragged cone tiers, ~70 triangles) for the pine
## clumps batched into a MultiMesh on the karst crowns and ledges.
static func _pine_mesh(seed_value: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk_col := Color(0.26, 0.21, 0.14)
	var green := Color(0.13, 0.26, 0.11)
	var base_h := 3.0
	for i in 4:
		var a0 := TAU * float(i) / 4.0
		var a1 := TAU * float(i + 1) / 4.0
		var r0 := 0.11
		var r1 := 0.065
		var h := 0.95
		var p0 := Vector3(cos(a0) * r0, 0.0, sin(a0) * r0)
		var p1 := Vector3(cos(a1) * r0, 0.0, sin(a1) * r0)
		var p2 := Vector3(cos(a0) * r1, h, sin(a0) * r1)
		var p3 := Vector3(cos(a1) * r1, h, sin(a1) * r1)
		for q in [p0, p2, p3, p0, p3, p1]:
			st.set_color(trunk_col)
			st.set_uv(Vector2(0.5, 0.5))
			st.set_uv2(Vector2(0.0, 0.0))
			st.add_vertex(q)
	for tier in 4:
		var tt := float(tier) / 3.0
		var by := 0.65 + base_h * 0.60 * tt
		var ch := base_h * (0.34 - 0.09 * tt)
		var cr := base_h * (0.30 - 0.12 * tt) * rng.randf_range(0.88, 1.1)
		var sides := 6
		var apex := Vector3(rng.randf_range(-0.07, 0.07), by + ch, rng.randf_range(-0.07, 0.07))
		for i in sides:
			var a0 := TAU * float(i) / float(sides)
			var a1 := TAU * float(i + 1) / float(sides)
			var rad0 := cr * rng.randf_range(0.85, 1.12)
			var rad1 := cr * rng.randf_range(0.85, 1.12)
			var yy := by + rng.randf_range(-0.09, 0.09)
			var p0 := Vector3(cos(a0) * rad0, yy, sin(a0) * rad0)
			var p1 := Vector3(cos(a1) * rad1, yy, sin(a1) * rad1)
			var tone := rng.randf_range(0.85, 1.12)
			var col := Color(green.r * tone, green.g * tone, green.b * tone)
			for q in [p0, apex, p1]:
				st.set_color(col)
				st.set_uv(Vector2(0.5, 0.5))
				st.set_uv2(Vector2(0.0, 0.0))
				st.add_vertex(q)
	st.index()
	st.generate_normals()
	return st.commit()

## Floating mountain: a rocky plateau with dark green patches and tiny conifers on top, a
## fluted rim cliff and a ragged inverted-cone rock root underneath.
static func _add_floating_mountain(st: SurfaceTool, noise: FastNoiseLite, rng: RandomNumberGenerator, plateau_r: float, rise: float, under: float, tint: Color, phase: float) -> void:
	var sides := 14
	var rim := []
	for i in sides + 1:
		var a := TAU * float(i % sides) / float(sides)
		var n := noise.get_noise_2d(cos(a) * 1.7 + phase, sin(a) * 1.7 + phase * 0.6) * 0.5 + 0.5
		var rr := plateau_r * (0.78 + 0.42 * n)
		var yy := 0.3 * noise.get_noise_2d(cos(a) * 3.0 + phase, sin(a) * 3.0) - 0.1
		rim.append([Vector3(cos(a) * rr, yy, sin(a) * rr), 0.55, Vector3.UP])
	var top_rgb := Color(tint.r * 0.92, tint.g, tint.b * 0.88)
	# plateau top (green)
	var top_rings := 4
	var prev := rim
	for j in top_rings:
		var f := 1.0 - float(j + 1) / float(top_rings)
		var row := []
		if j == top_rings - 1:
			var c := Vector3(0.0, rise + 0.25 * noise.get_noise_2d(phase, phase), 0.0)
			row.append([c, 0.60, Vector3.UP])
			for i in sides:
				_karst_tri(st, prev[i], prev[i + 1], row[0], top_rgb)
		else:
			for i in sides + 1:
				var a := TAU * float(i % sides) / float(sides)
				var base: Vector3 = prev[i][0]
				var c := Vector3(base.x * f, base.y * f + rise * (1.0 - f * f) + 0.4 * noise.get_noise_2d(base.x * 0.3 + phase, base.z * 0.3) * (1.0 - f), base.z * f)
				row.append([c, 0.60, Vector3.UP])
			for i in sides:
				_karst_quad(st, prev[i], prev[i + 1], row[i + 1], row[i], top_rgb)
		prev = row
	# rocky rim cliff flaring out below the green rim
	var cliff_rgb := Color(tint.r, tint.g, tint.b * 0.98)
	for k in 3:
		var f := float(k + 1) / 3.0
		var row := []
		for i in sides + 1:
			var base: Vector3 = rim[i][0]
			var n := noise.get_noise_3d(base.x * 0.25 + phase, -f * 3.0, base.z * 0.25) * 0.5 + 0.5
			var rr := 1.0 + 0.16 * f + 0.12 * n * f
			var pp := Vector3(base.x * rr, base.y - f * 4.6, base.z * rr)
			var rad := Vector3(pp.x, 0.0, pp.z)
			var nrm := (rad.normalized() + Vector3.UP * 0.15).normalized() if rad.length() > 0.01 else Vector3.UP
			row.append([pp, (0.42 * (1.0 - f) + 0.16), nrm])
		if k == 0:
			for i in sides:
				_karst_quad(st, rim[i], rim[i + 1], row[i + 1], row[i], cliff_rgb)
		else:
			for i in sides:
				_karst_quad(st, prev[i], prev[i + 1], row[i + 1], row[i], cliff_rgb)
		prev = row
	# ragged inverted-cone rock root
	var root_rgb := Color(tint.r * 0.95, tint.g * 0.95, tint.b * 0.92)
	var root_rings := 9
	for k in root_rings:
		var t := float(k + 1) / float(root_rings)
		var row := []
		var y := -4.6 - under * t
		for i in sides + 1:
			var base: Vector3 = rim[i][0]
			var a := atan2(base.z, base.x)
			var n := noise.get_noise_3d(cos(a) * 2.2 + phase, y * 0.12, sin(a) * 2.2) * 0.5 + 0.5
			var spur := 0.55 + 0.65 * n + 0.30 * absf(sin(a * 3.5 + phase + t * 2.5))
			var rr := pow(1.0 - t, 0.62) * spur
			var pp := Vector3(base.x * 1.16 * rr, y - 1.3 * n * t, base.z * 1.16 * rr)
			var rad := Vector3(pp.x, 0.0, pp.z)
			var nrm := (rad.normalized() + Vector3.DOWN * (0.35 + 0.4 * t)).normalized() if rad.length() > 0.01 else Vector3.DOWN
			row.append([pp, 0.22 + 0.22 * n * (1.0 - t), nrm])
		for i in sides:
			_karst_quad(st, prev[i], prev[i + 1], row[i + 1], row[i], root_rgb)
		prev = row
	var tip := Vector3(1.5 * noise.get_noise_2d(phase * 2.0, 1.0), -4.6 - under - 2.2, 1.5 * noise.get_noise_2d(phase * 2.0, 5.0))
	var tip_v := [tip, 0.2, Vector3.DOWN]
	for i in sides:
		_karst_tri(st, prev[i], prev[i + 1], tip_v, root_rgb)
	# tiny trees on the green top
	var tree_count := 16 + rng.randi_range(0, 6)
	for k in tree_count:
		var a := rng.randf() * TAU
		var rr := sqrt(rng.randf()) * plateau_r * 0.66
		var tx := cos(a) * rr
		var tz := sin(a) * rr
		var ty := rise * (1.0 - pow(rr / maxf(plateau_r, 0.1), 2.0)) + 0.35
		_add_tree(st, tx, ty, tz, rng.randf_range(2.4, 4.2), rng)

static func _peak_material(haze := 0.0) -> ShaderMaterial:
	var scan_normal := _peak_scan_normal()
	var scanned := scan_normal != null
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/karst_stone.gdshader")
	m.set_shader_parameter("stone_tex", _peak_stone_texture())
	m.set_shader_parameter("moss_tex", _moss_texture())
	m.set_shader_parameter("stone_scale", PEAK_SCAN_STONE_SCALE if scanned else 0.04)
	m.set_shader_parameter("moss_scale", 0.12)
	m.set_shader_parameter("stone_tint", Color(0.53, 0.47, 0.38) if scanned else Color(0.58, 0.52, 0.42))
	m.set_shader_parameter("grey_tint", Color(0.485, 0.465, 0.435) if scanned else Color(0.48, 0.47, 0.44))
	m.set_shader_parameter("dark_tint", Color(0.22, 0.21, 0.20) if scanned else Color(0.27, 0.26, 0.24))
	m.set_shader_parameter("moss_tint", Color(0.11, 0.25, 0.08))
	m.set_shader_parameter("grass_tint", Color(0.18, 0.34, 0.10))
	m.set_shader_parameter("veg_coverage", 0.40)
	m.set_shader_parameter("haze", haze)
	m.set_shader_parameter("haze_color", Vector3(0.24, 0.29, 0.36))
	m.set_shader_parameter("night", 0.0)
	if scanned:
		m.set_shader_parameter("normal_tex", scan_normal)
		m.set_shader_parameter("normal_strength", PEAK_SCAN_NORMAL_STRENGTH)
		m.set_shader_parameter("rock_contrast", PEAK_SCAN_ROCK_CONTRAST)
		m.set_shader_parameter("detail_contrast", PEAK_SCAN_DETAIL_CONTRAST)
		m.set_shader_parameter("strata_gain", PEAK_SCAN_STRATA_GAIN)
	else:
		m.set_shader_parameter("normal_strength", 0.0)
		m.set_shader_parameter("rock_contrast", 1.76)
		m.set_shader_parameter("detail_contrast", 0.84)
		m.set_shader_parameter("strata_gain", 1.0)
	return m

## Alpha-blended, height-dithered cover material for the snow / leaf-litter shell on the
## peak tops. Null when the scan is not fetched (the cover mesh is then not built at all).
static func _cover_material(key: String, tint: Color, priority: int) -> BaseMaterial3D:
	var m: BaseMaterial3D = ScanLibrary.triplanar_material(key, tint)
	if m == null:
		return null
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.render_priority = priority
	return m

static func _new_cover_st() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st

static func _build_cover_mesh(cover: Array) -> ArrayMesh:
	var im := ImporterMesh.new()
	var any := false
	for ci in cover.size():
		var d: Dictionary = cover[ci]
		if int(d.get("count", 0)) <= 0:
			continue
		var st: SurfaceTool = d["st"]
		if st == null:
			continue
		st.index()
		st.generate_tangents()
		var arr: Array = st.commit_to_arrays()
		if arr.is_empty() or arr[Mesh.ARRAY_VERTEX] == null:
			continue
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if verts.is_empty():
			continue
		var mat: BaseMaterial3D = d.get("mat", null)
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, mat, "", Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
		any = true
	if not any:
		return null
	im.generate_lods(25.0, 60.0, [])
	return im.get_mesh()

static func _add_scan_mesh_child(parent: Node3D, node_name: String, mesh: Mesh, xf: Transform3D) -> void:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.transform = xf
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)

## CC0 cliff rock (rock_cliff -> mountainside, rock_formation -> rock_face_01) tucked into the
## floating mountains: a hanging cliff core inside the procedural root and two outcrops on
## the underside. Nothing is added when the CC0 files are missing.
static func _add_floating_rocks(parent: MeshInstance3D, index: int, rng: RandomNumberGenerator, plateau_r: float) -> void:
	var cliffs := _scan_rock_variants("rock_cliff")
	var forms := _scan_rock_variants("rock_formation")
	if cliffs.is_empty() and forms.is_empty():
		return
	var core_y := -8.2 - 1.4 * absf(sin(float(index) * 1.9 + 0.7))
	if not cliffs.is_empty():
		var core: Dictionary = cliffs[index % cliffs.size()]
		var target_h := clampf(plateau_r * 0.62, 7.5, 12.0)
		var sc := target_h / maxf(float(core["height"]), 0.1)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc * 0.92, sc))
		var xf := Transform3D(basis, Vector3(rng.randf_range(-1.2, 1.2), core_y, rng.randf_range(-1.2, 1.2))) * (core["local"] as Transform3D)
		_add_scan_mesh_child(parent, "ScanCliff", core["mesh"], xf)
	if not forms.is_empty():
		for k in 2:
			var rock: Dictionary = forms[rng.randi() % forms.size()]
			var a := TAU * (float(index) / 4.0 + float(k) * 0.5) + rng.randf_range(-0.3, 0.3)
			var rr := plateau_r * rng.randf_range(0.45, 0.78)
			var target_h := rng.randf_range(4.2, 6.6)
			var sc := target_h / maxf(float(rock["height"]), 0.1)
			var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc * rng.randf_range(0.9, 1.15), sc))
			var y := rng.randf_range(-6.8, -4.2)
			var xf := Transform3D(basis, Vector3(cos(a) * rr, y, sin(a) * rr)) * (rock["local"] as Transform3D)
			_add_scan_mesh_child(parent, "ScanRock%d" % k, rock["mesh"], xf)

## CC0 cliff outcrops at the feet of the far peak towers (one MultiMesh per ring and scan need,
## sharing the scan's albedo+normal material, synced to the ring's quality-preset visibility).
static func _add_ring_scan_rocks(ring_mi: MeshInstance3D, towers: Array, ri: int, holder: Node3D, extras: Array) -> void:
	if towers.is_empty():
		return
	var plans := [["rock_cliff", [3, 2, 1, 1]], ["rock_formation", [4, 3, 2, 1]]]
	for plan in plans:
		var need: String = plan[0]
		var counts: Array = plan[1]
		var count: int = counts[mini(ri, counts.size() - 1)]
		var variants := _scan_rock_variants(need)
		if count <= 0 or variants.is_empty():
			continue
		var rng := RandomNumberGenerator.new()
		rng.seed = SEED + 160 + ri * 11 + (0 if need == "rock_cliff" else 5)
		var groups := {}
		for k in count:
			var tw: Dictionary = towers[rng.randi() % towers.size()]
			var vi := rng.randi() % variants.size()
			var rock: Dictionary = variants[vi]
			var tx := float(tw["x"])
			var tz := float(tw["z"])
			var dir := Vector2(tx, tz).normalized()
			var pos := Vector2(tx, tz) + dir * float(tw["br"]) * rng.randf_range(0.55, 0.95)
			if pos.length() < 66.0:
				pos = pos.normalized() * 66.0
			var h := float(tw["h"])
			var target_h: float
			if need == "rock_cliff":
				target_h = clampf(h * rng.randf_range(0.42, 0.62), 11.0, 55.0)
			else:
				target_h = clampf(h * rng.randf_range(0.22, 0.34), 6.0, 26.0)
			var sc := target_h / maxf(float(rock["height"]), 0.1)
			var xf := Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc, sc)), Vector3(pos.x, rng.randf_range(-5.0, -2.5), pos.y))
			if not groups.has(vi):
				groups[vi] = []
			groups[vi].append(xf * (rock["local"] as Transform3D))
		for vi in groups:
			var xfs: Array = groups[vi]
			if xfs.is_empty():
				continue
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = variants[vi]["mesh"]
			mm.instance_count = xfs.size()
			for j in xfs.size():
				mm.set_instance_transform(j, xfs[j])
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "%s_%s" % [String(ring_mi.name), need]
			mmi.multimesh = mm
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			holder.add_child(mmi)
			extras.append([mmi, ring_mi])

func _build_peaks() -> void:
	var holder := Node3D.new()
	holder.name = "Peaks"
	add_child(holder)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 6
	# Wider height and width ranges than before; smin/smax are the tower radius / height ratio
	# (slender spires up to broad massifs). haze grows with distance for aerial perspective.
	var rings := [
		{"name": "KarstNear", "count": 11, "rmin": 122.0, "rmax": 164.0, "hmin": 20.0, "hmax": 58.0, "smin": 0.16, "smax": 0.46, "sides": 20, "segs": 10, "sats": [1, 2], "sky_gap": true, "haze": 0.04},
		{"name": "KarstMid", "count": 10, "rmin": 186.0, "rmax": 290.0, "hmin": 42.0, "hmax": 108.0, "smin": 0.14, "smax": 0.44, "sides": 18, "segs": 9, "sats": [1, 2], "sky_gap": true, "haze": 0.14},
		{"name": "KarstFar", "count": 10, "rmin": 330.0, "rmax": 480.0, "hmin": 70.0, "hmax": 180.0, "smin": 0.13, "smax": 0.40, "sides": 16, "segs": 8, "sats": [0, 2], "sky_gap": false, "haze": 0.27},
		{"name": "KarstHorizon", "count": 9, "rmin": 540.0, "rmax": 730.0, "hmin": 100.0, "hmax": 250.0, "smin": 0.12, "smax": 0.36, "sides": 14, "segs": 7, "sats": [0, 1], "sky_gap": false, "haze": 0.40},
	]
	# CC0 rock scans present: world-triplanar normal + deeper contrast + vertex streaks.
	_peak_scan = _peak_scan_normal() != null
	# azimuth of the start view's forward direction (camera yaw 0 looks down -Z)
	var forward := -PI * 0.5
	var pine_spots := []
	# High-peak snow and dry leaf litter: only built when those CC0 scans are fetched.
	var leaf_mat: BaseMaterial3D = _cover_material("red_leaf_ground", Color(0.84, 0.78, 0.70), 0)
	var snow_mat: BaseMaterial3D = _cover_material("snow", Color(0.88, 0.91, 0.95), 1)
	var cover_holder: Node3D = null
	if leaf_mat != null or snow_mat != null:
		cover_holder = Node3D.new()
		cover_holder.name = "PeakCover"
		add_child(cover_holder)
	var rock_holder: Node3D = null
	if not _scan_rock_variants("rock_cliff").is_empty() or not _scan_rock_variants("rock_formation").is_empty():
		rock_holder = Node3D.new()
		rock_holder.name = "PeakRocks"
		add_child(rock_holder)
	for ri in rings.size():
		var spec: Dictionary = rings[ri]
		var ring_mat := _peak_material(float(spec["haze"]))
		_peak_mats.append(ring_mat)
		var noise := FastNoiseLite.new()
		noise.seed = SEED + 70 + ri
		noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		noise.frequency = 1.0
		noise.fractal_octaves = 3
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var cover: Array = []
		if cover_holder != null:
			cover = [
				{"st": _new_cover_st() if leaf_mat != null else null, "mat": leaf_mat, "count": 0},
				{"st": _new_cover_st() if snow_mat != null else null, "mat": snow_mat, "count": 0},
			]
		var towers := []
		var count: int = spec["count"]
		# clusters of 1-3 towers with real gaps between them; the opening view keeps a sky gap
		var az_list: Array[float] = []
		while az_list.size() < count:
			var left := count - az_list.size()
			var group := mini(left, rng.randi_range(1, 3))
			var base_a := rng.randf() * TAU
			if bool(spec["sky_gap"]):
				base_a = forward + 0.38 + fposmod(base_a, TAU - 0.76)
			var spread := 0.035 + 0.045 * float(group - 1)
			for k in group:
				var a := base_a + rng.randf_range(-spread, spread)
				if bool(spec["sky_gap"]):
					var da := wrapf(a - forward, -PI, PI)
					if absf(da) < 0.34:
						a = forward + (0.34 if da >= 0.0 else -0.34)
				az_list.append(a)
		var kinds_used := {}
		for ti in az_list.size():
			var a: float = az_list[ti]
			var radius := rng.randf_range(float(spec["rmin"]), float(spec["rmax"]))
			var h := lerpf(float(spec["hmin"]), float(spec["hmax"]), pow(rng.randf(), 1.25))
			var br := clampf(h * rng.randf_range(float(spec["smin"]), float(spec["smax"])), 4.0, 60.0)
			var x := cos(a) * radius
			var z := sin(a) * radius
			var tone := rng.randf_range(0.88, 1.02)
			var col := Color(tone, tone * rng.randf_range(0.96, 1.03), tone * rng.randf_range(0.92, 1.0))
			var phase := rng.randf() * 60.0
			var kind := rng.randi() % 6
			if br / maxf(h, 1.0) < 0.20 and kind != 4:
				kind = 4 if rng.randf() < 0.65 else kind
			kinds_used[kind] = true
			_add_karst(st, noise, x, z, br, h, int(spec["sides"]), int(spec["segs"]), col, phase, rng.randf_range(-br * 0.28, br * 0.28), rng.randf_range(-br * 0.28, br * 0.28), kind, pine_spots, cover)
			towers.append({"x": x, "z": z, "br": br, "h": h})
			# satellite towers make clusters / massifs of varied width
			var sats := rng.randi_range(int(spec["sats"][0]), int(spec["sats"][1]))
			for k in sats:
				var sa := rng.randf() * TAU
				var sd := br * rng.randf_range(0.8, 1.45)
				var sx := x + cos(sa) * sd
				var sz := z + sin(sa) * sd
				if bool(spec["sky_gap"]) and Vector2(sx, sz).length() > 1.0:
					var s_az := atan2(sz, sx)
					if absf(wrapf(s_az - forward, -PI, PI)) < 0.30:
						continue
				var sh := h * rng.randf_range(0.30, 0.82)
				var sb := maxf(3.5, br * rng.randf_range(0.35, 0.68))
				var skind := rng.randi() % 6
				kinds_used[skind] = true
				var st_tone := tone * rng.randf_range(0.9, 1.05)
				_add_karst(st, noise, sx, sz, sb, sh, maxi(9, int(spec["sides"]) - 8), maxi(6, int(spec["segs"]) - 2), Color(st_tone, st_tone, st_tone * 0.96), phase + (k + 1) * 7.3, rng.randf_range(-sb * 0.24, sb * 0.24), rng.randf_range(-sb * 0.24, sb * 0.24), skind, pine_spots, cover)
				towers.append({"x": sx, "z": sz, "br": sb, "h": sh})
		st.index()
		var mi := MeshInstance3D.new()
		mi.name = String(spec["name"])
		mi.mesh = st.commit()
		mi.material_override = ring_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.set_meta("peak_kinds", kinds_used.keys())
		holder.add_child(mi)
		if cover_holder != null and not cover.is_empty():
			var cover_mesh := _build_cover_mesh(cover)
			if cover_mesh != null:
				var cmi := MeshInstance3D.new()
				cmi.name = "%sCover" % String(spec["name"])
				cmi.mesh = cover_mesh
				cmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				cover_holder.add_child(cmi)
				_peak_extras.append([cmi, mi])
		if rock_holder != null:
			_add_ring_scan_rocks(mi, towers, ri, rock_holder, _peak_extras)

	# pine clumps on the crowns and ledges, batched into MultiMeshes under Peaks: the nearest
	# crowns use the CC0 pine saplings scaled up to tree height when fetched, the rest keep
	# today's procedural cone pines; without CC0 files every clump is procedural as before.
	if not pine_spots.is_empty():
		var pine_mesh := _pine_mesh(SEED + 91)
		var pine_xf := []
		var upgraded := {}
		var pine_scan := _pine_scan_variants()
		if not pine_scan.is_empty():
			var order := []
			for si in pine_spots.size():
				var b: Vector3 = pine_spots[si][0]
				if b.y >= 8.0:
					order.append([Vector2(b.x, b.z).length(), si])
			order.sort_custom(func(p1, p2): return float(p1[0]) < float(p2[0]))
			var take := mini(PINE_SCAN_SPOTS, order.size())
			var rngp := RandomNumberGenerator.new()
			rngp.seed = SEED + 95
			var scan_groups := {}
			for k in take:
				var si: int = order[k][1]
				upgraded[si] = true
				var sbase: Vector3 = pine_spots[si][0]
				var sc0: float = pine_spots[si][1]
				var trees := 1 + (1 if rngp.randf() < 0.45 else 0)
				for t in trees:
					var vi := rngp.randi() % pine_scan.size()
					var pv: Dictionary = pine_scan[vi]
					var target_h := (8.5 + 4.5 * absf(sin(sbase.x * 0.13 + sbase.z * 0.17 + float(t) * 1.7))) * clampf(sc0, 0.85, 1.25)
					var s := target_h / maxf(float(pv["height"]), 0.1)
					var off := Vector3.ZERO
					if t > 0:
						var oa := rngp.randf() * TAU
						off = Vector3(cos(oa) * rngp.randf_range(1.4, 2.8), 0.0, sin(oa) * rngp.randf_range(1.4, 2.8))
					var basis := Basis(Vector3.UP, rngp.randf() * TAU).scaled(Vector3(s, s * rngp.randf_range(0.9, 1.1), s))
					var xf := Transform3D(basis, sbase + off + Vector3(0.0, -0.25, 0.0)) * (pv["local"] as Transform3D)
					if not scan_groups.has(vi):
						scan_groups[vi] = []
					scan_groups[vi].append(xf)
			for vi in scan_groups:
				var sxf: Array = scan_groups[vi]
				if sxf.is_empty():
					continue
				var smm := MultiMesh.new()
				smm.transform_format = MultiMesh.TRANSFORM_3D
				smm.mesh = pine_scan[vi]["mesh"]
				smm.instance_count = sxf.size()
				for j in sxf.size():
					smm.set_instance_transform(j, sxf[j])
				var smmi := MultiMeshInstance3D.new()
				smmi.name = "PinesScan%d" % vi
				smmi.multimesh = smm
				smmi.visibility_range_end = 420.0
				smmi.visibility_range_end_margin = 20.0
				smmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
				smmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				holder.add_child(smmi)
		for si in pine_spots.size():
			if upgraded.has(si):
				continue
			var sp: Array = pine_spots[si]
			var base: Vector3 = sp[0]
			if base.y < 8.0:
				continue
			var sc: float = sp[1]
			var rngc := RandomNumberGenerator.new()
			rngc.seed = int(absf(base.x * 13.7 + base.z * 7.3 + base.y * 3.1)) + 17
			var clump := 2 + rngc.randi() % 3
			if rngc.randf() < 0.35:
				clump += 1
			for k in clump:
				var off := Vector3.ZERO
				if k > 0:
					var oa := rngc.randf() * TAU
					var od := rngc.randf_range(1.5, 3.4) * sc
					off = Vector3(cos(oa) * od, 0.0, sin(oa) * od)
				# bigger, fuller clumps read as green crowns from the play area
				var s := sc * rngc.randf_range(1.55, 2.15)
				var basis := Basis(Vector3.UP, rngc.randf() * TAU).scaled(Vector3(s, s * rngc.randf_range(0.9, 1.25), s))
				pine_xf.append(Transform3D(basis, base + off + Vector3(0.0, -0.15, 0.0)))
		if not pine_xf.is_empty():
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = pine_mesh
			mm.instance_count = pine_xf.size()
			var min_rad := INF
			var min_y := INF
			for i in pine_xf.size():
				var xf: Transform3D = pine_xf[i]
				mm.set_instance_transform(i, xf)
				min_rad = minf(min_rad, maxf(absf(xf.origin.x), absf(xf.origin.z)))
				min_y = minf(min_y, xf.origin.y)
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "Pines"
			mmi.multimesh = mm
			mmi.set_meta("min_radius", min_rad)
			mmi.set_meta("min_y", min_y)
			var pm := StandardMaterial3D.new()
			pm.vertex_color_use_as_albedo = true
			pm.roughness = 0.95
			pm.metallic_specular = 0.2
			pm.cull_mode = BaseMaterial3D.CULL_DISABLED
			mmi.material_override = pm
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			holder.add_child(mmi)

	# floating mountains: low enough to peek into the top of the opening view down -Z,
	# rocky plateau with green patches, tiny trees and a ragged rock root bobbing slowly
	var float_mat := _peak_material(0.06)
	_peak_mats.append(float_mat)
	var float_holder := Node3D.new()
	float_holder.name = "FloatingPeaks"
	add_child(float_holder)
	var float_specs := [
		{"a": -1.62, "r": 185.0, "y": 13.0, "R": 14.0, "rise": 2.0, "under": 10.0, "seed": 1},
		{"a": -1.38, "r": 235.0, "y": 17.5, "R": 17.0, "rise": 2.4, "under": 12.0, "seed": 2},
		{"a": -1.88, "r": 210.0, "y": 15.0, "R": 15.0, "rise": 2.2, "under": 11.0, "seed": 3},
		{"a": 0.85, "r": 190.0, "y": 24.0, "R": 14.0, "rise": 2.2, "under": 18.0, "seed": 4},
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
		var rng_f := RandomNumberGenerator.new()
		rng_f.seed = SEED + 130 + int(spec["seed"])
		var tone := 0.9 + 0.03 * fi
		_add_floating_mountain(st, noise, rng_f, float(spec["R"]), float(spec["rise"]), float(spec["under"]), Color(tone, tone, tone * 0.95), fi * 13.0 + 3.0)
		st.index()
		var mi := MeshInstance3D.new()
		mi.name = "FloatingPeak%d" % fi
		mi.mesh = st.commit()
		mi.material_override = float_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var a: float = spec["a"]
		var r: float = spec["r"]
		var base_y: float = spec["y"]
		mi.position = Vector3(cos(a) * r, base_y, sin(a) * r)
		mi.rotation.y = fi * 0.9
		mi.set_meta("base_position", mi.position)
		float_holder.add_child(mi)
		_add_floating_rocks(mi, fi, rng_f, float(spec["R"]))
		_floaters.append([mi, base_y, fi * 1.7 + 0.4, 0.75 + fi * 0.18, 0.24 + fi * 0.05])
