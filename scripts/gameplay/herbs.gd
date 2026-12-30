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
	## One regrowing herb: a glowing Pickup plus a floating mote of spirit light.
	var item_id := ""
	var potency := 1
	var regrow := 105.0  # seconds until it grows back after being taken
	var pickup: Pickup
	var mote: MeshInstance3D
	var _regrow_left := -1.0
	var _t := 0.0

	func _ready() -> void:
		add_to_group("herb")
		set_meta("potency", potency)
		_grow()
		mote = MeshInstance3D.new()
		var s := SphereMesh.new()
		s.radius = 0.055
		s.height = 0.11
		s.radial_segments = 8
		s.rings = 4
		mote.mesh = s
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Herbs.GLOW[potency]
		mote.material_override = m
		mote.position = Vector3(0, 0.5, 0)
		mote.visibility_range_end = 55.0
		mote.visibility_range_end_margin = 5.0
		mote.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		mote.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mote)
		# a soft halo so the light reads at daylight distance
		var halo := MeshInstance3D.new()
		var hs := SphereMesh.new()
		hs.radius = 0.16
		hs.height = 0.32
		hs.radial_segments = 8
		hs.rings = 4
		halo.mesh = hs
		var hm := StandardMaterial3D.new()
		hm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		hm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		hm.albedo_color = Color(Herbs.GLOW[potency], 0.2)
		hm.no_depth_test = false
		halo.material_override = hm
		halo.position = Vector3.ZERO
		halo.visibility_range_end = 45.0
		halo.visibility_range_end_margin = 5.0
		halo.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mote.add_child(halo)  # rides the bob for free, and hides with the mote

	func _grow() -> void:
		pickup = Pickup.create(item_id, 1)
		add_child(pickup)
		pickup.tree_exited.connect(_picked_up)
		# the same parts Pickup built get a permanent spirit-light of their grade
		for mesh in pickup._meshes:
			var mat := mesh.material_override as StandardMaterial3D
			if mat:
				mat.emission_enabled = true
				mat.emission = Herbs.GLOW[potency]
				mat.emission_energy_multiplier = 1.5 + 0.5 * potency

	func _picked_up() -> void:
		# also fires when the whole scene is torn down; only regrow inside a live world
		if not is_inside_tree() or is_queued_for_deletion():
			return
		pickup = null
		if mote:
			mote.visible = false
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
			return
		if mote == null or not mote.visible:
			return
		var cam := get_viewport().get_camera_3d()
		if cam and cam.global_position.distance_squared_to(global_position) > 2025.0:
			return  # 45 m: the mote only bobs where someone can see it
		mote.position.y = 0.5 + sin(_t * 2.2) * 0.05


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
