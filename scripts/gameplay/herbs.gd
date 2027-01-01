class_name Herbs
## Spirit herbs and the pill kiln (gp-alchemy). install(world) is the one hook, called
## from Gameplay.install: it scatters glowing herb nodes across the map (more potent ones
## farther from the start and near the ruins), places the kiln near the start, and adds
## the refining screen. Herbs are ordinary Pickups (take them with E, pack, weight and
## all), but each node regrows after a while instead of being gone for good. Herbs carry
## no loot spawn of their own (count 0 in data/items.json), so Loot never lays them out.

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
	2: Color(0.45, 1.0, 0.85),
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
	## One regrowing herb: a glowing Pickup plus a few tiny additive spirit sparks
	## rising from the flower/leaf heart (no halo ball, no light).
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

	static var _spark_dot_tex: ImageTexture
	static var _spark_base_mat: StandardMaterial3D
	static var _spark_quad: QuadMesh
	static var _spark_base_proc: Dictionary = {}

	var item_id := ""
	var potency := 1
	var regrow := 105.0  # seconds until it grows back after being taken
	var pickup: Pickup
	var mote: GPUParticles3D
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
		_refresh_glow(1.0)

	func _grow() -> void:
		pickup = Pickup.create(item_id, 1)
		add_child(pickup)
		pickup.tree_exited.connect(_picked_up)
		# the herb keeps its own leaf/flower colours and shading; only a very faint emission
		# at its grade colour (the sparks carried by `mote` give the spirit light)
		for mesh in pickup._meshes:
			var mat := mesh.material_override as StandardMaterial3D
			if mat:
				mat.emission_enabled = true
				mat.emission = Herbs.GLOW[potency]
				mat.emission_energy_multiplier = HERB_GLOW_BASE + HERB_GLOW_STEP * potency
				mat.rim_enabled = false

	func _picked_up() -> void:
		# also fires when the whole scene is torn down; only regrow inside a live world
		if not is_inside_tree() or is_queued_for_deletion():
			return
		pickup = null
		if mote:
			mote.visible = false
			mote.emitting = false
		_regrow_left = regrow

	func _process(delta: float) -> void:
		if _regrow_left > 0.0:
			_regrow_left -= delta
			if _regrow_left <= 0.0:
				_regrow_left = -1.0
				_grow()
				if mote:
					mote.visible = true
					mote.emitting = true
			return
		_day_check += delta
		if _day_check < 0.5 or mote == null or not mote.visible:
			return
		_day_check = 0.0
		var cam := get_viewport().get_camera_3d()
		if cam and cam.global_position.distance_squared_to(global_position) > 2025.0:
			return  # 45 m: no need to tune the spark brightness where nobody can see it
		_refresh_glow(_light_level())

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
		var k := lerpf(SPARK_NIGHT_BRIGHT, SPARK_DAY_DIM, light) * SPARK_BOOST
		var glow: Color = Herbs.GLOW[clampi(potency, 1, 3)]
		_spark_proc.color = Color(clampf(glow.r * k, 0.0, 1.0), clampf(glow.g * k, 0.0, 1.0), clampf(glow.b * k, 0.0, 1.0), 1.0)


class Furnace extends StaticBody3D:
	## The pill kiln near the start: a squat bronze furnace whose mouth lights with the fire.
	var mouth_mat: StandardMaterial3D
	var _light: OmniLight3D

	func _ready() -> void:
		add_to_group("furnace")
		var bronze := StandardMaterial3D.new()
		bronze.albedo_color = Color(0.38, 0.3, 0.22)
		bronze.metallic = 0.7
		bronze.roughness = 0.5
		var stone := StandardMaterial3D.new()
		stone.albedo_color = Color(0.42, 0.4, 0.36)
		stone.roughness = 0.9
		_part(_cyl(0.5, 0.58, 1.0), Vector3(0, 0.72, 0), bronze)
		_part(_cyl(0.6, 0.44, 0.22), Vector3(0, 1.3, 0), bronze)
		_part(_box(Vector3(1.0, 0.14, 1.0)), Vector3(0, 0.07, 0), stone)
		mouth_mat = StandardMaterial3D.new()
		mouth_mat.albedo_color = Color(0.2, 0.05, 0.02)
		mouth_mat.emission_enabled = true
		mouth_mat.emission = Color(1.0, 0.42, 0.12)
		mouth_mat.emission_energy_multiplier = 0.8
		var mouth := MeshInstance3D.new()
		mouth.mesh = _box(Vector3(0.3, 0.22, 0.1))
		mouth.material_override = mouth_mat
		mouth.position = Vector3(0, 0.62, -0.5)  # the front is -Z, like everything else
		add_child(mouth)
		_light = OmniLight3D.new()
		_light.position = Vector3(0, 1.1, -0.7)
		_light.light_color = Color(1.0, 0.55, 0.28)
		_light.omni_range = 5.5
		_light.light_energy = 0.5
		_light.shadow_enabled = false
		add_child(_light)
		var col := CollisionShape3D.new()
		var shape := CylinderShape3D.new()
		shape.radius = 0.6
		shape.height = 1.5
		col.shape = shape
		col.position = Vector3(0, 0.75, 0)
		add_child(col)

	## v 0..1: how hard the fire is working right now.
	func set_heat(v: float) -> void:
		v = clampf(v, 0.0, 1.0)
		if mouth_mat:
			mouth_mat.emission_energy_multiplier = 0.7 + v * 3.2
		if _light:
			_light.light_energy = 0.4 + v * 1.4

	func _part(mesh: Mesh, pos: Vector3, mat: Material) -> void:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.position = pos
		mi.material_override = mat
		add_child(mi)

	func _cyl(rt: float, rb: float, h: float) -> CylinderMesh:
		var c := CylinderMesh.new()
		c.top_radius = rt
		c.bottom_radius = rb
		c.height = h
		c.radial_segments = 12
		c.rings = 1
		return c

	func _box(size: Vector3) -> BoxMesh:
		var b := BoxMesh.new()
		b.size = size
		return b
