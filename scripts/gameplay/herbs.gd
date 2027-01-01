class_name Herbs
## Spirit herbs and the pill kiln (gp-alchemy). install(world) is the one hook, called
## from Gameplay.install: it scatters glowing herb nodes across the map (more potent ones
## farther from the start and near the ruins), places the kiln near the start, and adds
## the refining screen. Herbs are ordinary Pickups (take them with E, pack, weight and
## all), but each node regrows after a while instead of being gone for good. Herbs carry
## no loot spawn of their own (count 0 in data/items.json), so Loot never lays them out.
## The kiln itself lives in scripts/gameplay/furnace.gd (story 019), aliased as Furnace.

const Furnace := preload("res://scripts/gameplay/furnace.gd")

const SEED := 7729
const FURNACE_AT := Vector2(7.5, 5.0)
## potency -> herb ids, node count, radius band from the start, whether it hugs the ruins.
const PLAN := {
	1: {"herbs": ["mistvein_grass"], "count": 24, "rmin": 12.0, "rmax": 55.0, "ruins": false},
	2: {"herbs": ["dewspring_root", "cloudgauge_fern"], "count": 13, "rmin": 22.0, "rmax": 55.0, "ruins": true},
	3: {"herbs": ["palefire_bloom"], "count": 10, "rmin": 32.0, "rmax": 55.0, "ruins": true},
}
## The spirit-light of each grade of herb.
const GLOW := {
	1: Color(0.55, 1.0, 0.6),
	2: Color(0.62, 1.0, 0.58),
	3: Color(1.0, 0.85, 0.45),
}

## The one install hook: herbs, the kiln and the refining screen, under one root.
static func install(world: Node3D) -> void:
	if world == null:
		return
	var root := Node3D.new()
	root.name = "Herbs"
	world.add_child(root)
	var terrain := world.get_node_or_null("Terrain") as Terrain3D
	var rects: Array[Rect2] = []
	var rv: Variant = world.get("ruin_rects")
	if rv is Array:
		for r in rv:
			if r is Rect2:
				rects.append(r)
	_spawn_herbs(root, terrain, rects)
	var fp := Vector3(FURNACE_AT.x, 0.0, FURNACE_AT.y)
	if terrain:
		fp.y = terrain.data.get_height(fp)
	var kiln := Furnace.new()
	kiln.name = "Kiln"
	kiln.position = fp
	root.add_child(kiln)
	kiln.look_at(Vector3(0.0, fp.y, 0.0))  # the mouth faces the start
	var screen := Alchemy.new()
	screen.name = "Alchemy"
	screen.world = world
	root.add_child(screen)

static func _spawn_herbs(root: Node3D, terrain: Terrain3D, rects: Array[Rect2]) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var taken: Array[Vector2] = []
	for potency in [1, 2, 3]:
		var plan: Dictionary = PLAN[potency]
		for i in int(plan.count):
			var id: String = plan.herbs[rng.randi() % plan.herbs.size()]
			var p := _spot(rng, plan, rects, taken)
			if p == Vector2.INF:
				continue
			taken.append(p)
			var node := HerbNode.new()
			node.item_id = id
			node.potency = potency
			node.regrow = (80.0 + potency * 25.0) * rng.randf_range(0.85, 1.2)
			root.add_child(node)
			var y := terrain.data.get_height(Vector3(p.x, 0.0, p.y)) if terrain else 0.0
			node.position = Vector3(p.x, y - 0.02, p.y)
			node.rotation.y = fposmod(p.x * 1.7 + p.y * 2.3, TAU)

## A free spot for one node: in its radius band, on open ground (never inside a ruin,
## off the track, clear of the kiln and of the herbs already placed).
static func _spot(rng: RandomNumberGenerator, plan: Dictionary, rects: Array[Rect2], taken: Array[Vector2]) -> Vector2:
	for attempt in 80:
		var p := Vector2.INF
		if plan.ruins and not rects.is_empty():
			var r: Rect2 = rects[rng.randi() % rects.size()]
			var o := rng.randf_range(1.8, 6.5)
			var s := rng.randf()
			match rng.randi_range(0, 3):
				0: p = Vector2(r.position.x - o, r.position.y + s * r.size.y)
				1: p = Vector2(r.end.x + o, r.position.y + s * r.size.y)
				2: p = Vector2(r.position.x + s * r.size.x, r.position.y - o)
				_: p = Vector2(r.position.x + s * r.size.x, r.end.y + o)
		else:
			var a := rng.randf() * TAU
			var rad := sqrt(rng.randf()) * (float(plan.rmax) - float(plan.rmin)) + float(plan.rmin)
			p = Vector2(cos(a), sin(a)) * rad
		if _free(p, plan, rects, taken):
			return p
	return Vector2.INF

static func _free(p: Vector2, plan: Dictionary, rects: Array[Rect2], taken: Array[Vector2]) -> bool:
	var r := p.length()
	if r < float(plan.rmin) - 0.5 or r > float(plan.rmax) + 0.5:
		return false
	if absf(p.x) > 56.0 or absf(p.y) > 56.0:
		return false
	if absf(p.y - Dressing.track_z(p.x)) < Dressing.TRACK_HALF + 1.2:
		return false
	if p.distance_to(FURNACE_AT) < 3.2:
		return false
	for rect in rects:
		if Dressing.dist_to_rect(p, rect) < 0.7:
			return false
	for q in taken:
		if p.distance_to(q) < 1.6:
			return false
	return true


class HerbNode extends Node3D:
	## One regrowing herb: a shaded leafy Pickup (lit leaf material with per-leaf colour
	## variation), a small star-shaped glint that twinkles above it (visible from about
	## 8 m by day, additive billboard quad, no sphere/ball, no light) and a few tiny
	## additive spirit sparks. The glint is a pooled single quad per node, culled by
	## distance; nothing is allocated per frame.
	const SPARK_LIFE := 2.8
	const SPARK_SIZE := 0.026
	const SPARK_RADIUS := 0.08
	const SPARK_HEIGHT := 0.2
	const SPARK_VIEW := 55.0
	const SPARK_FADE := 5.0
	const SPARK_DAY_DIM := 0.58
	const SPARK_NIGHT_BRIGHT := 1.0
	const SPARK_BOOST := 1.2
	const HERB_GLOW_BASE := 0.06
	const HERB_GLOW_STEP := 0.03
	const HERB_HEIGHT := 0.35
	const HERB_HEIGHTS := {"mistvein_grass": 0.4, "palefire_bloom": 0.4}
	const HERB_CLUMPS := {"mistvein_grass": 3, "palefire_bloom": 3}
	const CLUMP_SIDE_SCALE := 0.84
	const GLINT_SIZE := 0.18
	const GLINT_HEIGHT := 0.46
	const GLINT_DEPTH_OFFSET := 0.12
	const GLINT_VIEW := 48.0
	const GLINT_FADE := 6.0
	const GLINT_REF_DIST := 8.0
	const GLINT_MAX_SCALE := 6.0
	const GLINT_NEAR_FADE_FROM := 2.0
	const GLINT_NEAR_FADE_TO := 3.0
	const GLINT_DAY_ALPHA := 0.8
	const GLINT_NIGHT_ALPHA := 1.0
	const GLINT_ALPHA_PULSE := 0.92
	const GLINT_PULSE := 0.1
	const GLINT_PULSE_SPEED := 1.7
	const GLINT_WHITE := 0.55
	const GLINT_BOOST := 1.5
	const GLINT_TEX_SIZE := 64
	const GLINT_RAY_THIN := 0.24
	const LEAF_ROUGHNESS := 0.86
	const LEAF_SPECULAR := 0.35
	const LEAF_BACKLIGHT := Color(0.38, 0.52, 0.22)

	static var _spark_dot_tex: ImageTexture
	static var _spark_base_mat: StandardMaterial3D
	static var _spark_quad: QuadMesh
	static var _spark_base_proc: Dictionary = {}
	static var _glint_tex: ImageTexture
	static var _glint_quad: QuadMesh
	static var _leaf_meshes: Dictionary = {}
	static var _leaf_noise: FastNoiseLite
	static var _herb_mats: Dictionary = {}

	var item_id := ""
	var potency := 1
	var regrow := 105.0  # seconds until it grows back after being taken
	var pickup: Pickup
	var mote: GPUParticles3D
	var glint: MeshInstance3D
	var _glint_mat: StandardMaterial3D
	var _glint_phase := 0.0
	var _glint_light := 1.0
	var _phase_ready := false
	var _t := 0.0
	var _regrow_left := -1.0
	var _spark_proc: ParticleProcessMaterial
	var _day_night: Node
	var _day_check := 0.0
	var _day_light := -1.0

	func _ready() -> void:
		add_to_group("herb")
		set_meta("potency", potency)
		_grow()
		mote = _make_sparks()
		add_child(mote)
		glint = _make_glint()
		add_child(glint)
		_refresh_glow(1.0)

	func _grow() -> void:
		pickup = Pickup.create(item_id, 1)
		add_child(pickup)
		pickup.tree_exited.connect(_picked_up)
		_fit_height(pickup, float(HERB_HEIGHTS.get(item_id, HERB_HEIGHT)))
		# every herb gets its own shaded leaf material (shared per item + potency): lit
		# per pixel, double-sided alpha-cutout leaves with a soft backlight, translucent
		# leaf colour variation per vertex and only a very faint grade-coloured emission.
		for mesh in pickup._meshes:
			if not is_instance_valid(mesh) or mesh.mesh == null:
				continue
			var base := mesh.material_override as StandardMaterial3D
			if base == null:
				continue
			var mat := _herb_material(base, item_id, potency)
			mesh.material_override = mat
			mesh.set_meta("base_mat", mat)
			mesh.mesh = _leaf_mesh(mesh.mesh, item_id)
		_add_clump(pickup, int(HERB_CLUMPS.get(item_id, 1)))

	## Transform of a pickup mesh piece relative to the Pickup root.
	static func _rel_xform(mesh: Node3D, root: Node) -> Transform3D:
		var xf := Transform3D.IDENTITY
		var n: Node = mesh
		while n != null and n != root:
			if n is Node3D:
				xf = (n as Node3D).transform * xf
			n = n.get_parent()
		return xf

	## A fuller plant: extra yawed copies of the leaf pieces around the root, slightly
	## smaller, sharing the same leaf mesh and material (no extra draw passes of new
	## resources; one extra surface per copy). Used for the sparse grass and flower scans.
	func _add_clump(p: Pickup, count: int) -> void:
		if p == null or count <= 1:
			return
		var bases: Array[MeshInstance3D] = []
		for m in p._meshes:
			if m != null and m.mesh != null:
				bases.append(m)
		if bases.is_empty():
			return
		var step := TAU / float(count)
		for i in range(1, count):
			var yaw := step * float(i)
			var k := CLUMP_SIDE_SCALE if i % 2 == 1 else (CLUMP_SIDE_SCALE + 1.0) * 0.5
			var rot := Transform3D(Basis(Vector3.UP, yaw), Vector3.ZERO)
			var sc := Transform3D(Basis.from_scale(Vector3(k, k, k)), Vector3.ZERO)
			for m in bases:
				var clone := MeshInstance3D.new()
				clone.name = "Clump%d" % i
				clone.mesh = m.mesh
				clone.material_override = m.material_override
				clone.transform = sc * rot * _rel_xform(m, p)
				clone.visibility_range_end = m.visibility_range_end
				clone.visibility_range_end_margin = m.visibility_range_end_margin
				clone.visibility_range_fade_mode = m.visibility_range_fade_mode
				clone.cast_shadow = m.cast_shadow
				clone.gi_mode = m.gi_mode
				p.add_child(clone)
				p._meshes.append(clone)

	## Scales the pickup's model holder so the plant stands about `target` metres tall
	## (scan plants are sized for the ground pickup and would otherwise be 0.13 m high).
	func _fit_height(p: Pickup, target: float) -> void:
		if p == null:
			return
		var holder := p.get_node_or_null("ItemModel") as Node3D
		if holder == null:
			return
		var box := AABB()
		var have := false
		for mesh in p._meshes:
			if mesh == null or mesh.mesh == null:
				continue
			var xf := _rel_xform(mesh, holder)
			var b := xf * mesh.mesh.get_aabb()
			box = box.merge(b) if have else b
			have = true
		if not have or box.size.y <= 0.0001:
			return
		holder.scale = holder.scale * (target / box.size.y)

	func _picked_up() -> void:
		# also fires when the whole scene is torn down; only regrow inside a live world
		if not is_inside_tree() or is_queued_for_deletion():
			return
		pickup = null
		if mote:
			mote.visible = false
			mote.emitting = false
		if glint:
			glint.visible = false
		_regrow_left = regrow

	func _process(delta: float) -> void:
		_t += delta
		if _regrow_left > 0.0:
			_regrow_left -= delta
			if _regrow_left <= 0.0:
				_regrow_left = -1.0
				_grow()
				if mote:
					mote.visible = true
					mote.emitting = true
				if glint:
					glint.visible = true
			return
		if glint and glint.visible and is_visible_in_tree():
			_update_glint()
		_day_check += delta
		if _day_check < 0.5 or mote == null or not mote.visible:
			return
		_day_check = 0.0
		var cam := get_viewport().get_camera_3d()
		if cam and cam.global_position.distance_squared_to(global_position) > 2025.0:
			return  # 45 m: no need to tune the spark brightness where nobody can see it
		_refresh_glow(_light_level())

	## Shared per item + potency leaf material copied from the pickup's base scan material.
	## Lit (never unshaded), cutout leaves, leaf translucency, vertex-colour variation and a
	## faint grade-coloured emission (never white).
	static func _herb_material(base: StandardMaterial3D, item_id: String, potency: int) -> StandardMaterial3D:
		var key := "%s|%d" % [item_id, potency]
		if _herb_mats.has(key):
			return _herb_mats[key] as StandardMaterial3D
		var m := base.duplicate() as StandardMaterial3D
		if m == null:
			m = StandardMaterial3D.new()
		m.resource_name = "herb_leaf_%s" % item_id
		m.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		if m.alpha_scissor_threshold <= 0.0:
			m.alpha_scissor_threshold = 0.45
		m.vertex_color_use_as_albedo = true
		m.vertex_color_is_srgb = false
		m.roughness = LEAF_ROUGHNESS
		m.metallic = 0.0
		m.metallic_specular = LEAF_SPECULAR
		m.backlight_enabled = true
		m.backlight = LEAF_BACKLIGHT
		m.rim_enabled = false
		m.emission_enabled = true
		m.emission = Herbs.GLOW[clampi(potency, 1, 3)]
		m.emission_energy_multiplier = HERB_GLOW_BASE + HERB_GLOW_STEP * potency
		_herb_mats[key] = m
		return m

	## Copy of a scan mesh piece with per-vertex leaf colour variation baked in (cached and
	## shared per item + piece, so all herbs of one kind share one mesh). Patches of leaves
	## shift between warm yellow-green, cool blue-green and darker/lighter greens, and the
	## lower inside leaves stay darker than the tips.
	static func _leaf_mesh(mesh: Mesh, item_id: String) -> Mesh:
		if mesh == null or mesh.get_surface_count() == 0:
			return mesh
		var key := "%s|%d" % [item_id, mesh.get_instance_id()]
		if _leaf_meshes.has(key):
			return _leaf_meshes[key] as Mesh
		if _leaf_noise == null:
			_leaf_noise = FastNoiseLite.new()
			_leaf_noise.seed = 6329
			_leaf_noise.frequency = 1.0
			_leaf_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
			_leaf_noise.fractal_octaves = 2
		var out := ArrayMesh.new()
		out.resource_name = "herb_leaf_mesh_%s" % item_id
		for s in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(s)
			if arrays.is_empty() or arrays[Mesh.ARRAY_VERTEX] == null:
				continue
			if arrays.size() <= Mesh.ARRAY_COLOR:
				arrays.resize(Mesh.ARRAY_MAX)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var lo := Vector3.INF
			var hi := -Vector3.INF
			for v in verts:
				lo = lo.min(v)
				hi = hi.max(v)
			var span := hi - lo
			var inv := Vector3(1.0 / maxf(span.x, 0.0001), 1.0 / maxf(span.y, 0.0001), 1.0 / maxf(span.z, 0.0001))
			var cols := PackedColorArray()
			cols.resize(verts.size())
			for i in verts.size():
				var q := (verts[i] - lo) * inv
				var patch := 0.5 + 0.5 * _leaf_noise.get_noise_3dv(q * Vector3(4.2, 3.1, 4.2))
				var fine := 0.5 + 0.5 * _leaf_noise.get_noise_3dv(q * Vector3(11.0, 9.0, 11.0) + Vector3(7.3, 1.1, 2.9))
				var hue := 0.5 + 0.5 * _leaf_noise.get_noise_3dv(q * Vector3(2.6, 2.2, 2.6) + Vector3(11.2, 4.8, 6.1))
				var lum := lerpf(0.66, 1.0, patch) * lerpf(0.9, 1.04, fine) * lerpf(0.7, 1.0, q.y)
				var r := lum * lerpf(1.10, 0.86, hue)
				var g := lum * lerpf(0.99, 1.02, hue)
				var b := lum * lerpf(0.60, 0.88, hue)
				cols[i] = Color(clampf(r, 0.0, 1.0), clampf(g, 0.0, 1.0), clampf(b, 0.0, 1.0), 1.0)
			arrays[Mesh.ARRAY_COLOR] = cols
			out.add_surface_from_arrays(mesh.surface_get_primitive_type(s), arrays)
		_leaf_meshes[key] = out
		return out

	static func _spark_texture() -> ImageTexture:
		if _spark_dot_tex != null:
			return _spark_dot_tex
		var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
		for y in 16:
			for x in 16:
				var d := Vector2(x - 7.5, y - 7.5).length() / 8.0
				img.set_pixel(x, y, Color(1.0, 1.0, 1.0, clampf(1.0 - d, 0.0, 1.0) ** 2))
		_spark_dot_tex = ImageTexture.create_from_image(img)
		return _spark_dot_tex

	static func _spark_material() -> StandardMaterial3D:
		if _spark_base_mat != null:
			return _spark_base_mat
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m.billboard_keep_scale = true
		m.vertex_color_use_as_albedo = true
		m.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
		m.albedo_texture = _spark_texture()
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
		m.disable_receive_shadows = true
		m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		_spark_base_mat = m
		return m

	static func _spark_quad_mesh() -> QuadMesh:
		if _spark_quad != null:
			return _spark_quad
		_spark_quad = QuadMesh.new()
		_spark_quad.size = Vector2(SPARK_SIZE, SPARK_SIZE)
		_spark_quad.material = _spark_material()
		return _spark_quad

	static func _spark_process(potency_key: int) -> ParticleProcessMaterial:
		if _spark_base_proc.has(potency_key):
			return (_spark_base_proc[potency_key] as ParticleProcessMaterial).duplicate() as ParticleProcessMaterial
		var pm := ParticleProcessMaterial.new()
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		pm.emission_sphere_radius = SPARK_RADIUS
		pm.direction = Vector3(0.0, 1.0, 0.0)
		pm.spread = 24.0
		pm.initial_velocity_min = 0.03
		pm.initial_velocity_max = 0.11
		pm.gravity = Vector3(0.0, 0.02, 0.0)
		pm.scale_min = 0.8
		pm.scale_max = 1.15
		pm.color = Herbs.GLOW[clampi(potency_key, 1, 3)]
		var fade := Curve.new()
		fade.add_point(Vector2(0.0, 0.0))
		fade.add_point(Vector2(0.15, 1.0))
		fade.add_point(Vector2(0.72, 1.0))
		fade.add_point(Vector2(1.0, 0.0))
		var alpha := CurveTexture.new()
		alpha.curve = fade
		pm.alpha_curve = alpha
		_spark_base_proc[potency_key] = pm
		return pm

	## 3-6 tiny soft additive sparks (one quad, one draw pass, no shadow/light) rising slowly
	## from the herb heart, brightened at night and culled at 55 m.
	func _make_sparks() -> GPUParticles3D:
		var p := GPUParticles3D.new()
		p.name = "HerbSparks"
		p.amount = 3 + clampi(potency, 1, 3)
		p.lifetime = SPARK_LIFE
		p.preprocess = SPARK_LIFE
		p.explosiveness = 0.0
		p.randomness = 0.4
		p.local_coords = true
		p.draw_passes = 1
		p.draw_pass_1 = _spark_quad_mesh()
		_spark_proc = _spark_process(potency)
		p.process_material = _spark_proc
		p.position = Vector3(0.0, SPARK_HEIGHT, 0.0)
		p.visibility_aabb = AABB(Vector3(-0.5, -0.4, -0.5), Vector3(1.0, 1.2, 1.0))
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		p.visibility_range_end = SPARK_VIEW
		p.visibility_range_end_margin = SPARK_FADE
		p.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		return p

	## One shared 64x64 star-glint texture: a small bright core with four long thin tapered
	## rays and two fainter short diagonal rays, alpha fading to zero at the edges. Clearly
	## a twinkling star, never a disc or ball.
	static func _glint_texture() -> ImageTexture:
		if _glint_tex != null:
			return _glint_tex
		var n := GLINT_TEX_SIZE
		var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
		for y in n:
			for x in n:
				var u := (float(x) + 0.5) / float(n) * 2.0 - 1.0
				var v := (float(y) + 0.5) / float(n) * 2.0 - 1.0
				var ax := absf(u)
				var ay := absf(v)
				var core := exp(-(u * u + v * v) * 9.0)
				var ray_h := pow(maxf(0.0, 1.0 - ax), 1.2) * pow(maxf(0.0, 1.0 - ay / GLINT_RAY_THIN), 2.0)
				var ray_v := pow(maxf(0.0, 1.0 - ay), 1.2) * pow(maxf(0.0, 1.0 - ax / GLINT_RAY_THIN), 2.0)
				var ud := (u + v) * 0.70710678
				var vd := (u - v) * 0.70710678
				var rd1 := pow(maxf(0.0, 1.0 - absf(ud) / 0.8), 2.0) * pow(maxf(0.0, 1.0 - absf(vd) / 0.12), 2.0)
				var rd2 := pow(maxf(0.0, 1.0 - absf(vd) / 0.8), 2.0) * pow(maxf(0.0, 1.0 - absf(ud) / 0.12), 2.0)
				var a := clampf(core * 0.9 + maxf(ray_h, ray_v) * 0.95 + maxf(rd1, rd2) * 0.3, 0.0, 1.0)
				img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
		img.generate_mipmaps()
		_glint_tex = ImageTexture.create_from_image(img)
		_glint_tex.resource_name = "herb_glint_star"
		return _glint_tex

	## Pale grade-tinted colour (softened toward warm white so no teal blob) with alpha;
	## boosted above 1 so the small additive star still reads clearly by day at 8 m.
	static func _glint_colour(potency_key: int, alpha: float) -> Color:
		var g: Color = Herbs.GLOW[clampi(potency_key, 1, 3)]
		var c := g.lerp(Color(1.0, 1.0, 1.0), GLINT_WHITE)
		return Color(c.r * GLINT_BOOST, c.g * GLINT_BOOST, c.b * GLINT_BOOST, clampf(alpha, 0.0, 1.0))

	## Per-herb additive star billboard material (the star texture is shared).
	static func _glint_material(potency_key: int) -> StandardMaterial3D:
		var m := StandardMaterial3D.new()
		m.resource_name = "herb_glint_%d" % potency_key
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		m.billboard_keep_scale = true
		m.albedo_color = _glint_colour(potency_key, GLINT_DAY_ALPHA)
		m.albedo_texture = _glint_texture()
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		m.disable_receive_shadows = true
		m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		m.no_depth_test = false
		m.render_priority = 2
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		return m

	static func _glint_quad_mesh() -> QuadMesh:
		if _glint_quad != null:
			return _glint_quad
		_glint_quad = QuadMesh.new()
		_glint_quad.size = Vector2(GLINT_SIZE, GLINT_SIZE)
		return _glint_quad

	## One pooled star-glint quad floating above the herb heart: no shadow, no light, sectioned
	## GI, distance-culled at GLINT_VIEW with a fade.
	func _make_glint() -> MeshInstance3D:
		var mi := MeshInstance3D.new()
		mi.name = "HerbGlint"
		mi.mesh = _glint_quad_mesh()
		_glint_mat = _glint_material(potency)
		mi.material_override = _glint_mat
		mi.position = Vector3(0.0, GLINT_HEIGHT, 0.0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		mi.visibility_range_end = GLINT_VIEW
		mi.visibility_range_end_margin = GLINT_FADE
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		return mi

	## Slow twinkle: the star breathes in size and alpha, dimmer by day, brighter at night.
	## Its world size scales with camera distance (constant ~11 px on a 720p frame at 8 m)
	## and it fades out below 3 m so it never crowds the close-up plant. Depth test stays
	## on (never shines through boulders/walls); height plus a small offset toward the
	## camera keeps it clear of the grass blades in front of the herb.
	func _update_glint() -> void:
		if _glint_mat == null or glint == null:
			return
		if not _phase_ready:
			_glint_phase = fposmod(global_position.x * 0.83 + global_position.z * 1.27 + float(potency) * 0.7, TAU)
			_phase_ready = true
		var wave := 0.5 + 0.5 * sin(_t * GLINT_PULSE_SPEED + _glint_phase)
		var dist := GLINT_REF_DIST
		var base := Vector3(0.0, GLINT_HEIGHT, 0.0)
		var cam: Camera3D = null
		if is_inside_tree():
			var vp := get_viewport()
			cam = vp.get_camera_3d() if vp else null
		if cam:
			var anchor := global_position + base
			dist = cam.global_position.distance_to(anchor)
			var toward := (cam.global_position - anchor).normalized()
			var local_dir := global_transform.basis.inverse() * toward
			glint.position = base + local_dir * GLINT_DEPTH_OFFSET
		else:
			glint.position = base
		var near := smoothstep(GLINT_NEAR_FADE_FROM, GLINT_NEAR_FADE_TO, dist)
		var k := clampf(dist / GLINT_REF_DIST, 0.05, GLINT_MAX_SCALE) * lerpf(1.0 - GLINT_PULSE, 1.0, wave)
		glint.scale = Vector3(k, k, k)
		var alpha := lerpf(GLINT_NIGHT_ALPHA, GLINT_DAY_ALPHA, _glint_light) * lerpf(GLINT_ALPHA_PULSE, 1.0, wave) * near
		_glint_mat.albedo_color = _glint_colour(potency, alpha)

	## 1.0 at noon (DayNight light_level) .. 0.0 at night. With no DayNight, day.
	func _light_level() -> float:
		if _day_night == null or not is_instance_valid(_day_night):
			_day_night = _find_day_night()
		if _day_night != null and _day_night.has_method("light_level"):
			return clampf(float(_day_night.call("light_level")), 0.0, 1.0)
		return 1.0

	func _find_day_night() -> Node:
		var p := get_parent()
		if p != null:
			var w := p.get_parent()
			if w != null:
				var dn := w.get_node_or_null("DayNight")
				if dn != null:
					return dn
		if is_inside_tree():
			for n in get_tree().get_nodes_in_group("DayNight"):
				return n
			var scene := get_tree().current_scene
			if scene != null:
				var dn2 := scene.get_node_or_null("DayNight")
				if dn2 != null:
					return dn2
		return null

	## Dim by day, bright at night, in the herb's potency colour.
	func _refresh_glow(light: float) -> void:
		if _spark_proc == null or absf(light - _day_light) < 0.01:
			return
		_day_light = light
		_glint_light = clampf(light, 0.0, 1.0)
		var k := lerpf(SPARK_NIGHT_BRIGHT, SPARK_DAY_DIM, light) * SPARK_BOOST
		var glow: Color = Herbs.GLOW[clampi(potency, 1, 3)]
		_spark_proc.color = Color(clampf(glow.r * k, 0.0, 1.0), clampf(glow.g * k, 0.0, 1.0), clampf(glow.b * k, 0.0, 1.0), 1.0)
