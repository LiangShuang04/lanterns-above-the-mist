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
	## The pill kiln near the start: an old cast-bronze cauldron on a ring of bevelled
	## hearth stones, with an ash bed, glowing embers and small flames under the pot.
	const CAULDRON_PATH := "res://assets/items/models/quaternius/Cauldron.gltf"
	const CAULDRON_SCALE := 1.25
	const CAULDRON_Y := 0.18
	const BRONZE := Color(0.5, 0.36, 0.2)
	const STONE_TINT := Color(0.44, 0.41, 0.36)
	const EMBER := Color(1.0, 0.42, 0.12)
	const RUST := "res://assets/polyhaven/textures/rusty_metal_02/rusty_metal_02_%s_1k.%s"
	const HEARTH_IN := 0.55
	const HEARTH_OUT := 0.8
	const HEARTH_TOP := 0.24
	const STONES := 11
	const ASH_TOP := 0.165
	const EMBER_COUNT := 11
	const EMBER_SHADER := """shader_type spatial;
uniform float energy = 0.5;
uniform vec3 hot_color : source_color = vec3(1.0, 0.38, 0.09);
uniform vec3 char_color : source_color = vec3(0.05, 0.045, 0.04);
uniform vec3 ash_color : source_color = vec3(0.17, 0.14, 0.115);
varying float v_heat;
void vertex() {
	v_heat = COLOR.r;
}
void fragment() {
	float crack = smoothstep(0.42, 0.8, v_heat);
	float live = crack * (0.8 + 0.2 * sin(TIME * 2.7 + v_heat * 9.0));
	ALBEDO = mix(char_color, ash_color, smoothstep(0.0, 0.45, v_heat)) * (1.0 - crack * 0.55);
	ROUGHNESS = 0.92;
	METALLIC = 0.0;
	EMISSION = hot_color * live * energy;
}
"""
	static var _bronze_mat: StandardMaterial3D
	static var _ember_mat: ShaderMaterial
	static var _chunk_mesh: ArrayMesh
	static var _verdigris_tex: Texture2D
	static var _ash_tex: Texture2D
	static var _ember_tex: Texture2D
	static var _flame_tex: Texture2D
	var mouth_mat: StandardMaterial3D
	var ash_mat: StandardMaterial3D
	var _light: OmniLight3D
	var model_path := CAULDRON_PATH

	func _ready() -> void:
		add_to_group("furnace")
		mouth_mat = _ember_material()
		if _build_cauldron():
			_build_hearth()
			_build_fire()
		else:
			_build_fallback()
		_light = OmniLight3D.new()
		_light.name = "FireLight"
		_light.position = Vector3(0, 1.1, -0.7)
		_light.light_color = Color(1.0, 0.55, 0.28)
		_light.omni_range = 5.5
		_light.light_energy = 0.5
		_light.shadow_enabled = false
		add_child(_light)
		var col := CollisionShape3D.new()
		col.name = "Collider"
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
		if ash_mat:
			ash_mat.emission_energy_multiplier = 0.2 + v * 2.2
		if _ember_mat:
			_ember_mat.set_shader_parameter("energy", 0.45 + v * 2.4)
		if _light:
			_light.light_energy = 0.4 + v * 1.4

	## Places the bronze cauldron model on the hearth; false when it cannot be loaded.
	func _build_cauldron() -> bool:
		if model_path == "" or not ResourceLoader.exists(model_path):
			return false
		var scene := load(model_path) as PackedScene
		if scene == null:
			return false
		var cauldron := scene.instantiate() as Node3D
		if cauldron == null:
			return false
		cauldron.name = "Cauldron"
		cauldron.scale = Vector3.ONE * CAULDRON_SCALE
		cauldron.position = Vector3(0, CAULDRON_Y, 0)
		add_child(cauldron)
		_bronze(cauldron)
		return true

	## Ring of uneven, bevelled hearth stones around the ash bed. The material is the
	## library stone scan with per-vertex colour: charred dark near the fire, fading out
	## to stone at the outer rim (no hard-edged soot polygon).
	func _build_hearth() -> void:
		var stone := (Materials.get_material("stone", STONE_TINT, true, 1.0) as BaseMaterial3D).duplicate() as BaseMaterial3D
		stone.vertex_color_use_as_albedo = true
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var rng := RandomNumberGenerator.new()
		rng.seed = 9107
		for i in STONES:
			var a0 := TAU * float(i) / float(STONES)
			var a1 := TAU * float(i + 1) / float(STONES)
			var gap := rng.randf_range(0.008, 0.018)
			var top := HEARTH_TOP + rng.randf_range(-0.045, 0.04)
			var r_in := HEARTH_IN + rng.randf_range(-0.015, 0.02)
			var r_out := HEARTH_OUT + rng.randf_range(-0.03, 0.02)
			var tint := rng.randf_range(0.78, 1.0)
			_add_ring_stone(st, a0 + gap, a1 - gap, r_in, r_out, top, 0.035, tint, rng)
		var mi := MeshInstance3D.new()
		mi.name = "Hearth"
		mi.mesh = st.commit()
		mi.material_override = stone
		add_child(mi)

	## One wedge stone: an arc prism with a bevelled top, slightly uneven along the arc.
	func _add_ring_stone(st: SurfaceTool, a0: float, a1: float, r_in: float, r_out: float, top: float, bev: float, tint: float, rng: RandomNumberGenerator) -> void:
		var profile := [
			Vector2(r_in, 0.0), Vector2(r_out, 0.0), Vector2(r_out, top - bev),
			Vector2(r_out - bev, top), Vector2(r_in + bev, top), Vector2(r_in, top - bev),
		]
		var segs := 3
		var slices: Array[Array] = []
		var center := Vector3.ZERO
		var count := 0
		for s in segs + 1:
			var a := lerpf(a0, a1, float(s) / float(segs))
			var wob := rng.randf_range(-0.012, 0.012) if (s > 0 and s < segs) else 0.0
			var ring: Array[Vector3] = []
			for k in profile.size():
				var p: Vector2 = profile[k]
				var rr: float = p.x + wob
				ring.append(Vector3(cos(a) * rr, p.y, sin(a) * rr))
				center += ring[k]
				count += 1
			slices.append(ring)
		center /= float(count)
		# side faces around the profile, along the arc
		for s in segs:
			for k in profile.size():
				var k2 := (k + 1) % profile.size()
				_tri(st, slices[s][k], slices[s][k2], slices[s + 1][k2], tint, center)
				_tri(st, slices[s][k], slices[s + 1][k2], slices[s + 1][k], tint, center)
		# end caps (the seams between neighbouring stones)
		for end in [0, segs]:
			var ring2: Array = slices[end]
			for k in ring2.size():
				var k2 := (k + 1) % ring2.size()
				_tri(st, center, ring2[k], ring2[k2], tint, center)

	## One outward-facing triangle whose vertices carry the soot-faded stone colour.
	func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, tint: float, center: Vector3) -> void:
		var face := (c - a).cross(b - a)
		if face.length_squared() < 1e-10:
			return
		if face.dot((a + b + c) / 3.0 - center) < 0.0:
			var t := b
			b = c
			c = t
			face = -face
		var n := face.normalized()
		for p in [a, b, c]:
			st.set_normal(n)
			st.set_color(_stone_colour(p, tint))
			st.add_vertex(p)

	func _stone_colour(p: Vector3, tint: float) -> Color:
		var r := Vector2(p.x, p.z).length()
		var soot := smoothstep(HEARTH_IN - 0.02, HEARTH_OUT - 0.08, r)
		var v := lerpf(0.26, 1.0, soot) * tint
		return Color(v, v * 0.97, v * 0.93)

	## The fire under the pot: dark ash bed with glowing cracks, ember lumps, and
	## additive flame particles. mouth_mat and set_heat drive the glow.
	func _build_fire() -> void:
		ash_mat = StandardMaterial3D.new()
		ash_mat.resource_name = "furnace_ash"
		ash_mat.albedo_color = Color(0.13, 0.115, 0.1)
		ash_mat.albedo_texture = _ash_texture()
		ash_mat.roughness = 1.0
		ash_mat.metallic = 0.0
		ash_mat.uv1_triplanar = true
		ash_mat.uv1_scale = Vector3.ONE / 0.35
		ash_mat.emission_enabled = true
		ash_mat.emission = Color(1.0, 0.36, 0.09)
		ash_mat.emission_texture = _ember_texture()
		ash_mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
		ash_mat.emission_energy_multiplier = 0.5
		var ash := MeshInstance3D.new()
		ash.name = "AshBed"
		var disc := CylinderMesh.new()
		disc.top_radius = 0.58
		disc.bottom_radius = 0.58
		disc.height = 0.11
		disc.radial_segments = 20
		disc.rings = 1
		ash.mesh = disc
		ash.position = Vector3(0, 0.11, 0)  # top at ASH_TOP
		ash.material_override = ash_mat
		ash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(ash)
		# small irregular charcoal chunks clustered under the pot (one shared MultiMesh)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _ember_chunk_mesh()
		mm.instance_count = EMBER_COUNT
		var rng := RandomNumberGenerator.new()
		rng.seed = 3309
		var points := PackedVector3Array()
		for i in EMBER_COUNT:
			var a := TAU * (float(i) + rng.randf_range(-0.3, 0.3)) / float(EMBER_COUNT)
			var r := rng.randf_range(0.13, 0.42)
			var s := rng.randf_range(0.08, 0.145)
			var basis := Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(s * rng.randf_range(0.75, 1.2), s * rng.randf_range(0.5, 0.85), s * rng.randf_range(0.75, 1.15)))
			var pos := Vector3(cos(a) * r, ASH_TOP + s * 0.16, sin(a) * r)
			mm.set_instance_transform(i, Transform3D(basis, pos))
			points.append(pos)
		var embers := MultiMeshInstance3D.new()
		embers.name = "Embers"
		embers.multimesh = mm
		embers.set_meta("ember_points", points)
		embers.material_override = _ember_shader_material()
		embers.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		embers.visibility_range_end = 55.0
		add_child(embers)
		# modest flames licking up around the pot's belly (additive overlapping quads)
		var flames := CPUParticles3D.new()
		flames.name = "Flames"
		flames.position = Vector3(0, ASH_TOP, 0)
		flames.amount = 22
		flames.lifetime = 0.9
		flames.preprocess = 0.9
		flames.local_coords = false
		flames.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
		flames.emission_box_extents = Vector3(0.38, 0.02, 0.38)
		flames.direction = Vector3.UP
		flames.spread = 14.0
		flames.gravity = Vector3(0, 0.55, 0)
		flames.initial_velocity_min = 0.35
		flames.initial_velocity_max = 0.72
		flames.scale_amount_min = 0.6
		flames.scale_amount_max = 1.25
		var ramp := Gradient.new()
		ramp.set_color(0, Color(1.0, 0.85, 0.48, 0.95))
		ramp.add_point(0.45, Color(1.0, 0.48, 0.14, 0.8))
		ramp.set_color(ramp.get_point_count() - 1, Color(0.55, 0.1, 0.02, 0.0))
		ramp.set_offset(0, 0.0)
		ramp.set_offset(ramp.get_point_count() - 1, 1.0)
		flames.color_ramp = ramp
		var quad := QuadMesh.new()
		quad.size = Vector2(0.26, 0.42)
		quad.material = _flame_material()
		flames.mesh = quad
		flames.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		flames.visibility_range_end = 55.0
		add_child(flames)

	## Smooth cast bronze shared by every furnace: dark aged bronze colour, the
	## rusty_metal_02 normal at low strength (fine cast grain, not tread plate), a little
	## verdigris in the detail layer, roughness ~0.5.
	static func _bronze_material() -> StandardMaterial3D:
		if _bronze_mat != null:
			return _bronze_mat
		var m := StandardMaterial3D.new()
		m.resource_name = "furnace_bronze"
		m.albedo_color = BRONZE
		m.metallic = 0.85
		m.roughness = 0.5
		m.uv1_triplanar = true
		m.uv1_triplanar_sharpness = 4.0
		m.uv1_scale = Vector3.ONE / 0.6
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		var nor_p := RUST % ["nor_gl", "jpg"]
		if ResourceLoader.exists(nor_p):
			m.normal_enabled = true
			m.normal_texture = load(nor_p)
			m.normal_scale = 0.22
		m.detail_enabled = true
		m.detail_albedo = _verdigris_texture()
		m.detail_blend_mode = BaseMaterial3D.BLEND_MODE_MUL
		m.detail_uv_layer = BaseMaterial3D.DETAIL_UV_1
		_bronze_mat = m
		return m

	## Charcoal chunks: one lumpy low-poly rock mesh shared by every ember instance.
	## Vertex colour red = heat: mostly low (dark charcoal) with hotter cracks and edges;
	## the ember shader turns the heat into glowing veins (see EMBER_SHADER).
	static func _ember_chunk_mesh() -> ArrayMesh:
		if _chunk_mesh != null:
			return _chunk_mesh
		var t := (1.0 + sqrt(5.0)) * 0.5
		var verts: Array[Vector3] = [
			Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
			Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
			Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1),
		]
		for i in verts.size():
			verts[i] = verts[i].normalized()
		var faces: Array = [
			[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11],
			[1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
			[3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9],
			[4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1],
		]
		var cache := {}
		var sub: Array = []
		for f in faces:
			var a: int = f[0]
			var b: int = f[1]
			var c: int = f[2]
			var ab := _mid(verts, cache, a, b)
			var bc := _mid(verts, cache, b, c)
			var ca := _mid(verts, cache, c, a)
			sub.append([a, ab, ca])
			sub.append([b, bc, ab])
			sub.append([c, ca, bc])
			sub.append([ab, bc, ca])
		var n := FastNoiseLite.new()
		n.seed = 6151
		n.frequency = 1.0
		n.fractal_octaves = 2
		var n1 := FastNoiseLite.new()
		n1.seed = 2207
		n1.frequency = 1.0
		n1.fractal_octaves = 2
		var n2 := FastNoiseLite.new()
		n2.seed = 9043
		n2.frequency = 1.0
		var rng := RandomNumberGenerator.new()
		rng.seed = 4409
		for i in verts.size():
			var v := verts[i]
			var r := 0.5 * (1.0 + 0.34 * n.get_noise_3dv(v * 1.7) + 0.1 * rng.randf_range(-1.0, 1.0))
			verts[i] = v * r
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for f in sub:
			var a: Vector3 = verts[f[0]]
			var b: Vector3 = verts[f[1]]
			var c: Vector3 = verts[f[2]]
			var face := (c - a).cross(b - a)
			if face.length_squared() < 1e-12:
				continue
			if face.dot((a + b + c) / 3.0) < 0.0:
				var tp := b
				b = c
				c = tp
				face = -face
			var nrm := face.normalized()
			for p in [a, b, c]:
				st.set_normal(nrm)
				st.set_color(Color(_ember_heat(p, n1, n2), 0.0, 0.0))
				st.add_vertex(p)
		_chunk_mesh = st.commit()
		return _chunk_mesh

	static func _mid(verts: Array[Vector3], cache: Dictionary, a: int, b: int) -> int:
		var key := "%d_%d" % [mini(a, b), maxi(a, b)]
		if cache.has(key):
			return int(cache[key])
		var m := ((verts[a] + verts[b]) * 0.5).normalized()
		verts.append(m)
		var idx := verts.size() - 1
		cache[key] = idx
		return idx

	## Heat at a chunk vertex: mostly low (dark char) with brighter cracks/edges.
	static func _ember_heat(p: Vector3, n1: FastNoiseLite, n2: FastNoiseLite) -> float:
		var a := n1.get_noise_3dv(p * 2.8) * 0.5 + 0.5
		var b := n2.get_noise_3dv(p * 6.0) * 0.5 + 0.5
		var cracks := maxf(smoothstep(0.6, 0.82, a) * 0.9, smoothstep(0.7, 0.9, b) * 0.7)
		var base := 0.1 + 0.12 * b
		return clampf(maxf(base, cracks), 0.0, 1.0)

	## Shared ember shader material: dark charcoal with glowing cracks driven by `energy`
	## (set_heat). One instance shared by every furnace's embers.
	static func _ember_shader_material() -> ShaderMaterial:
		if _ember_mat != null:
			return _ember_mat
		var sh := Shader.new()
		sh.code = EMBER_SHADER
		var m := ShaderMaterial.new()
		m.resource_name = "furnace_ember"
		m.shader = sh
		m.set_shader_parameter("energy", 0.5)
		m.set_shader_parameter("hot_color", Color(1.0, 0.38, 0.09))
		m.set_shader_parameter("char_color", Color(0.05, 0.045, 0.04))
		m.set_shader_parameter("ash_color", Color(0.17, 0.14, 0.115))
		_ember_mat = m
		return m

	static func _ember_material() -> StandardMaterial3D:
		var m := StandardMaterial3D.new()
		m.resource_name = "furnace_mouth"
		m.albedo_color = Color(0.24, 0.07, 0.025)
		m.roughness = 0.85
		m.emission_enabled = true
		m.emission = EMBER
		m.emission_energy_multiplier = 0.8
		return m

	static func _flame_material() -> StandardMaterial3D:
		var m := StandardMaterial3D.new()
		m.resource_name = "furnace_flame"
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.albedo_texture = _flame_texture()
		m.vertex_color_use_as_albedo = true
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		m.billboard_keep_scale = true
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		m.disable_receive_shadows = true
		return m

	## Shared small noise textures (generated once, reused by every furnace).
	## Verdigris: soft, low-contrast patina patches tucked into the low/creased areas.
	static func _verdigris_texture() -> Texture2D:
		if _verdigris_tex != null:
			return _verdigris_tex
		var size := 128
		var img := Image.create(size, size, false, Image.FORMAT_RGB8)
		var n1 := FastNoiseLite.new()
		n1.seed = 4411
		n1.frequency = 0.028
		n1.fractal_octaves = 3
		var n2 := FastNoiseLite.new()
		n2.seed = 8821
		n2.frequency = 0.045
		n2.fractal_octaves = 3
		for y in size:
			for x in size:
				var a := n1.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
				var b := n2.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
				var g := 0.84 + 0.16 * a
				var w := (1.0 - a) * 0.6 + b * 0.4
				var p := smoothstep(0.35, 0.75, w) * 0.3
				img.set_pixel(x, y, Color(g, g, g).lerp(Color(g * 0.72, g * 0.9, g * 0.84), p))
		_verdigris_tex = ImageTexture.create_from_image(img)
		return _verdigris_tex

	static func _ash_texture() -> Texture2D:
		if _ash_tex != null:
			return _ash_tex
		var size := 64
		var img := Image.create(size, size, false, Image.FORMAT_RGB8)
		var n := FastNoiseLite.new()
		n.seed = 5123
		n.frequency = 0.12
		n.fractal_octaves = 3
		for y in size:
			for x in size:
				var a := n.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
				var g := 0.55 + 0.45 * a
				img.set_pixel(x, y, Color(g, g * 0.96, g * 0.9))
		_ash_tex = ImageTexture.create_from_image(img)
		return _ash_tex

	static func _ember_texture() -> Texture2D:
		if _ember_tex != null:
			return _ember_tex
		var size := 64
		var img := Image.create(size, size, false, Image.FORMAT_RGB8)
		var n := FastNoiseLite.new()
		n.seed = 7711
		n.frequency = 0.13
		n.fractal_octaves = 2
		for y in size:
			for x in size:
				var a := n.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
				var hot := smoothstep(0.58, 0.82, a)
				img.set_pixel(x, y, Color(hot, hot * 0.72, hot * 0.5))
		_ember_tex = ImageTexture.create_from_image(img)
		return _ember_tex

	static func _flame_texture() -> Texture2D:
		if _flame_tex != null:
			return _flame_tex
		var size := 32
		var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
		for y in size:
			for x in size:
				var d := Vector2(float(x) - 15.5, float(y) - 15.5).length() / 16.0
				var v := clampf(1.0 - d, 0.0, 1.0)
				v = v * v * (3.0 - 2.0 * v)
				img.set_pixel(x, y, Color(v, v, v, v))
		_flame_tex = ImageTexture.create_from_image(img)
		return _flame_tex

	## Bronze over the loaded model: every surface gets the shared cast-bronze material.
	func _bronze(node: Node) -> void:
		for child in node.get_children():
			_bronze(child)
		if not (node is MeshInstance3D):
			return
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			return
		for i in mi.mesh.get_surface_count():
			mi.set_surface_override_material(i, _bronze_material())

	## Today's squat furnace, used when the cauldron model is missing.
	func _build_fallback() -> void:
		var bronze := StandardMaterial3D.new()
		bronze.albedo_color = Color(0.38, 0.3, 0.22)
		bronze.metallic = 0.7
		bronze.roughness = 0.5
		var stone := StandardMaterial3D.new()
		stone.albedo_color = Color(0.42, 0.4, 0.36)
		stone.roughness = 0.9
		_part(_cyl(0.5, 0.58, 1.0), Vector3(0, 0.72, 0), bronze, "BronzeBody")
		_part(_cyl(0.6, 0.44, 0.22), Vector3(0, 1.3, 0), bronze, "BronzeRim")
		_part(_box(Vector3(1.0, 0.14, 1.0)), Vector3(0, 0.07, 0), stone, "StonePlinth")
		_part(_box(Vector3(0.3, 0.22, 0.1)), Vector3(0, 0.62, -0.5), mouth_mat, "Mouth")

	func _part(mesh: Mesh, pos: Vector3, mat: Material, node_name := "") -> MeshInstance3D:
		var mi := MeshInstance3D.new()
		if node_name != "":
			mi.name = node_name
		mi.mesh = mesh
		mi.position = pos
		mi.material_override = mat
		add_child(mi)
		return mi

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
