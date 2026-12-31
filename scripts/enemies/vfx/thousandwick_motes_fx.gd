class_name ThousandwickMotesFx
extends RefCounted
## Asset-phase VFX for the Thousand-Wick Motes (data/enemy_types/thousandwick_motes.json,
## death_fx "thousandwick_motes"). Static, allocation-light effects only: every burst is
## one_shot (<= 64 particles per emitter), lights are short-range and tween-faded, and
## nothing leaves a per-frame script running — effects free themselves through
## SceneTreeTimers and die with their tweens. Godot built-ins only (GPUParticles3D +
## ParticleProcessMaterial, OmniLight3D, MeshInstance3D with StandardMaterial3D emission,
## Tween); no camera shake of any kind.
## `at`/`point` arguments are world-space; model arguments may be the enemy root or its
## model node. The swarm fronts -Z in Godot (sculta +y forward). Part-local constants
## come from enemy_thousandwick_motes.sculta: the weak_point pivots exactly on the violet
## core orb (CORE_LOCAL is the part origin), the head cluster pivots at (0, 0.60, 1.55)
## model-local, and the torso column pivots at (0, 0, 1.05). All three parts float: the
## lowest motes hang about 0.2 m above the ground.

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const GOLD := Color(1.0, 0.72, 0.30)
const VIOLET := Color(0.62, 0.42, 1.0)
const PALE := Color(0.95, 0.88, 0.66)
const PUFF := Color(0.90, 0.85, 0.70, 0.38)
const CORE_LOCAL := Vector3.ZERO
const HEAD_LOCAL := Vector3(0, 0.60, 1.55)
const SFX := {"cyclone_surge": "gust", "wick_gust": "swing_light", "mote_rain": "beast_growl"}

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "ThousandwickMotesDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	# Anchor the bursts on the real parts when they can be found: the core scatters the
	# swarm outward, embers spiral up out of the vortex and pale wing-down drifts below.
	var core_at := Vector3(0, 1.05, 0)
	var body_at := Vector3(0, 1.0, 0)
	if root.is_inside_tree():
		var weak_point := parent.find_child("weak_point", true, false) as Node3D
		var torso := parent.find_child("torso", true, false) as Node3D
		if weak_point:
			core_at = root.to_local(weak_point.global_position)
		if torso:
			body_at = root.to_local(torso.global_position)
	_scatter(root, core_at, 48, 1.6, _vortex_mat(2.2, 5.5, GOLD), _ember_mesh(GOLD))
	_scatter(root, core_at, 20, 1.2, _vortex_mat(1.4, 3.0, VIOLET), _ember_mesh(VIOLET))
	_burst(root, body_at + Vector3(0, -0.5, 0), 24, 1.9, _puff_mat(0.5), _puff_mesh(PUFF))
	var light := OmniLight3D.new()
	light.light_color = VIOLET
	light.omni_range = 6.0
	light.light_energy = 2.8
	light.shadow_enabled = false
	root.add_child(light)
	light.position = core_at
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.6).set_ease(Tween.EASE_OUT)
	_gutter_flames(parent, root)
	_gutter_core(parent, root, core_at)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "ThousandwickMotesTelegraph"
	model.add_child(root)
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx(SFX.get(attack, "gust"), model.global_position)
	match attack:
		"cyclone_surge":
			# The motes spin faster and pull inward: a gold column narrows over the windup,
			# orbiting embers thicken around the violet heart, and the core light pulses.
			_whirl_column(root, duration)
			_orbit_swarm(root, _part_local(model, weak_point, CORE_LOCAL), 48, duration)
			_pulse_light(root, _part_local(model, weak_point, CORE_LOCAL), 3.4, VIOLET, duration)
		"wick_gust":
			# The leading cluster flares and a straight streak of pale motes leans out
			# toward the player; embers stream along it for the whole windup.
			_gust_streak(root, duration)
			_stream(root, HEAD_LOCAL, duration)
			_pulse_light(root, _part_local(model, model.find_child("head", true, false) as Node3D, Vector3.ZERO), 2.6, GOLD, duration)
		"mote_rain":
			# A pale circle opens on the ground ahead while a ring of motes spirals up
			# out of the vortex and hangs trembling above the swarm.
			_ground_mark(root, 2.0, duration)
			_rise_ring(root, _part_local(model, weak_point, CORE_LOCAL), duration)
			_rise_swarm(root, _part_local(model, weak_point, CORE_LOCAL), duration)
			_pulse_light(root, _part_local(model, weak_point, CORE_LOCAL), 3.0, GOLD, duration)
	if tree:
		tree.create_timer(maxf(duration, 0.1)).timeout.connect(root.queue_free)
	return root

static func weak_point_glow(model: Node3D, exposed: bool) -> void:
	var part := model.find_child("weak_point", true, false) as Node3D
	if part == null:
		return
	var light := part.find_child("WeakPointGlow", true, false) as OmniLight3D
	if light == null:
		light = OmniLight3D.new()
		light.name = "WeakPointGlow"
		light.light_color = VIOLET
		light.omni_range = 3.4
		light.shadow_enabled = false
		light.position = CORE_LOCAL
		part.add_child(light)
	var target := 2.4 if exposed else 0.5
	light.visible = true
	if light.is_inside_tree():
		light.create_tween().tween_property(light, "light_energy", target, 0.25)
	else:
		light.light_energy = target
	for mesh_instance in part.find_children("*", "MeshInstance3D", true, false):
		_glow_surfaces(mesh_instance as MeshInstance3D, exposed)

static func hit_spark(parent: Node3D, point: Vector3, on_weak_point: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "ThousandwickMotesHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := VIOLET if on_weak_point else GOLD
	_burst(root, Vector3.ZERO, 32 if on_weak_point else 12, 0.45, _spark_mat(5.5 if on_weak_point else 3.5, tint), _ember_mesh(tint))
	if on_weak_point:
		# A struck core sheds a puff of wing-down with the sparks.
		_burst(root, Vector3.ZERO, 12, 0.5, _puff_mat(0.6), _puff_mesh(PUFF))
	var light := OmniLight3D.new()
	light.light_color = tint
	light.omni_range = 3.8 if on_weak_point else 2.2
	light.light_energy = 2.6 if on_weak_point else 1.4
	light.shadow_enabled = false
	root.add_child(light)
	var tree := root.get_tree()
	if tree:
		root.create_tween().tween_property(light, "light_energy", 0.0, 0.28).set_ease(Tween.EASE_OUT)
		tree.create_timer(FREE_SPARK).timeout.connect(root.queue_free)
	return root

# ---- helpers ----

static func _part_local(model: Node3D, part: Node3D, offset: Vector3) -> Vector3:
	if part:
		return model.to_local(part.global_position) + offset if model.is_inside_tree() else part.position + offset
	return Vector3(0, 1.05, 0)

static func _pulse_light(root: Node3D, pos: Vector3, radius: float, tint: Color, duration: float) -> void:
	var light := OmniLight3D.new()
	light.light_color = tint
	light.omni_range = radius
	light.light_energy = 0.4
	light.shadow_enabled = false
	root.add_child(light)
	light.position = pos
	if not root.is_inside_tree():
		light.light_energy = 1.6
		return
	var cycles := maxi(int(duration / 0.3), 1)
	var tw := root.create_tween()
	tw.set_loops(cycles)
	tw.tween_property(light, "light_energy", 1.9, 0.15).set_ease(Tween.EASE_IN)
	tw.tween_property(light, "light_energy", 0.4, 0.15).set_ease(Tween.EASE_OUT)

# The Cyclone Surge: a translucent gold column around the swarm that narrows over the
# windup — the vortex visibly tightening before it bursts. Unshaded, no shadows.
static func _whirl_column(root: Node3D, duration: float) -> void:
	var column := MeshInstance3D.new()
	column.name = "WhirlColumn"
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.28
	mesh.bottom_radius = 1.05
	mesh.height = 2.35
	mesh.radial_segments = 20
	mesh.rings = 2
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(GOLD.r, GOLD.g, GOLD.b, 0.16)
	mesh.material = mat
	column.mesh = mesh
	column.position = Vector3(0, 1.05, 0)
	column.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(column)
	# A turning thread on the column skin sells the spin without moving the model.
	var thread_mat := StandardMaterial3D.new()
	thread_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	thread_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	thread_mat.albedo_color = Color(PALE.r, PALE.g, PALE.b, 0.45)
	for i in 3:
		var thread := MeshInstance3D.new()
		var thread_mesh := BoxMesh.new()
		thread_mesh.size = Vector3(0.015, 2.15, 0.015)
		thread_mesh.material = thread_mat
		thread.mesh = thread_mesh
		thread.rotation = Vector3(0, i * TAU / 3.0, 0.22)
		thread.position = Vector3(sin(i * TAU / 3.0) * 0.68, 1.05, cos(i * TAU / 3.0) * 0.68)
		thread.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		column.add_child(thread)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(column, "scale", Vector3(0.38, 1.0, 0.38), span).set_ease(Tween.EASE_IN)
	var tw_spin := root.create_tween()
	tw_spin.set_loops(maxi(int(span / 0.7), 1))
	tw_spin.tween_property(column, "rotation:y", TAU / 3.0, 0.7).as_relative()

# A wide flat ring of motes spirals up out of the vortex and hovers, trembling.
static func _rise_ring(root: Node3D, pos: Vector3, duration: float) -> void:
	var ring := MeshInstance3D.new()
	ring.name = "RiseRing"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = 0.86
	rim_mesh.outer_radius = 0.94
	rim_mesh.rings = 28
	rim_mesh.ring_segments = 4
	var rim_mat := StandardMaterial3D.new()
	rim_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rim_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rim_mat.albedo_color = Color(GOLD.r, GOLD.g, GOLD.b, 0.6)
	rim_mesh.material = rim_mat
	ring.mesh = rim_mesh
	ring.position = pos + Vector3(0, 0.35, 0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ring)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(ring, "position:y", pos.y + 1.15, span).set_ease(Tween.EASE_OUT)
	var cycles := maxi(int(span / 0.4), 1)
	var tw_shiver := root.create_tween()
	tw_shiver.set_loops(cycles)
	tw_shiver.tween_property(ring, "position:x", 0.06, 0.2).set_trans(Tween.TRANS_SINE)
	tw_shiver.tween_property(ring, "position:x", -0.06, 0.2).set_trans(Tween.TRANS_SINE)

# The Wick Gust streak: a lean translucent cone of pale light reaching forward from the
# leading cluster, growing over the windup along the swarm's facing (-Z here).
static func _gust_streak(root: Node3D, duration: float) -> void:
	var pivot := Node3D.new()
	pivot.name = "GustPivot"
	pivot.position = HEAD_LOCAL
	pivot.rotation = Vector3(1.25, 0, 0)
	root.add_child(pivot)
	var cone := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.30
	mesh.bottom_radius = 0.03
	mesh.height = 5.6
	mesh.radial_segments = 14
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(PALE.r, PALE.g, PALE.b, 0.22)
	mesh.material = mat
	cone.mesh = mesh
	cone.position = Vector3(0, -2.8, 0)
	cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pivot.add_child(cone)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	cone.scale = Vector3(0.12, 0.12, 0.12)
	var tw := root.create_tween()
	tw.tween_property(cone, "scale", Vector3.ONE, span).set_ease(Tween.EASE_IN)

# A pale rim ring + translucent fill that grows over the windup: reads as "burning motes
# land here, in this long". Unshaded, shadow-free, above the ground so it never z-fights.
static func _ground_mark(root: Node3D, radius: float, duration: float) -> void:
	var rim_mat := StandardMaterial3D.new()
	rim_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rim_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rim_mat.albedo_color = Color(GOLD.r, GOLD.g, GOLD.b, 0.85)
	var rim := MeshInstance3D.new()
	rim.name = "GroundMarkRim"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = radius * 0.92
	rim_mesh.outer_radius = radius
	rim_mesh.rings = 28
	rim_mesh.ring_segments = 4
	rim_mesh.material = rim_mat
	rim.mesh = rim_mesh
	rim.position = Vector3(0, 0.12, -3.4)
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(rim)
	var fill_mat := StandardMaterial3D.new()
	fill_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fill_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fill_mat.albedo_color = Color(GOLD.r, GOLD.g, GOLD.b, 0.20)
	var disc := MeshInstance3D.new()
	disc.name = "GroundMarkFill"
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius * 0.9
	mesh.bottom_radius = radius * 0.9
	mesh.height = 0.02
	mesh.radial_segments = 22
	mesh.material = fill_mat
	disc.mesh = mesh
	disc.position = Vector3(0, 0.1, -3.4)
	disc.scale = Vector3(0.15, 1.0, 0.15)
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(disc)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(disc, "scale", Vector3.ONE, span).set_ease(Tween.EASE_IN)
	var cycles := maxi(int(duration / 0.4), 1)
	var tw_rim := root.create_tween()
	tw_rim.set_loops(cycles)
	tw_rim.tween_property(rim_mat, "albedo_color:a", 0.45, 0.2).set_ease(Tween.EASE_IN)
	tw_rim.tween_property(rim_mat, "albedo_color:a", 0.85, 0.2).set_ease(Tween.EASE_OUT)

# Embers orbiting the heart while the whirlwind gathers (continuous while the
# telegraph lasts; the telegraph root frees them at the end of the windup).
static func _orbit_swarm(root: Node3D, pos: Vector3, amount: int, duration: float) -> void:
	var p := GPUParticles3D.new()
	p.name = "OrbitSwarm"
	p.amount = amount
	p.lifetime = 0.9
	p.one_shot = false
	p.process_material = _vortex_mat(1.1, 0.4, GOLD)
	p.draw_pass_1 = _ember_mesh(GOLD)
	p.position = pos
	root.add_child(p)
	p.emitting = true
	if root.is_inside_tree() and duration > 0.3:
		var tw := root.create_tween()
		tw.tween_property(p, "speed_scale", 2.2, maxf(duration, 0.3)).set_ease(Tween.EASE_IN)

# A thin stream of embers running forward along the gust streak.
static func _stream(root: Node3D, pos: Vector3, duration: float) -> void:
	var p := GPUParticles3D.new()
	p.name = "GustStream"
	p.amount = 24
	p.lifetime = 0.7
	p.one_shot = false
	p.process_material = _stream_mat()
	p.draw_pass_1 = _ember_mesh(PALE)
	p.position = pos
	root.add_child(p)
	p.emitting = true

# A ring of motes climbing above the swarm while the rain circle opens.
static func _rise_swarm(root: Node3D, pos: Vector3, duration: float) -> void:
	var p := GPUParticles3D.new()
	p.name = "RiseSwarm"
	p.amount = 30
	p.lifetime = 1.1
	p.one_shot = false
	p.process_material = _rise_mat()
	p.draw_pass_1 = _ember_mesh(GOLD)
	p.position = pos
	root.add_child(p)
	p.emitting = true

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

static func _scatter(parent: Node3D, pos: Vector3, amount: int, lifetime: float, process: ParticleProcessMaterial, mesh: Mesh) -> GPUParticles3D:
	var p := _burst(parent, pos, amount, lifetime, process, mesh)
	return p

# Orbiting vortex drift: embers circle the emitter's Y axis while drifting outward and
# rising — a dying swirl, not a fountain.
static func _vortex_mat(orbit: float, push: float, tint: Color) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 70.0
	m.initial_velocity_min = push * 0.5
	m.initial_velocity_max = push
	m.gravity = Vector3(0, 0.9, 0)
	m.radial_accel_min = 1.0
	m.radial_accel_max = 2.4
	m.orbit_velocity_min = orbit * 0.6
	m.orbit_velocity_max = orbit
	m.damping_min = 0.8
	m.damping_max = 1.8
	m.scale_min = 0.6
	m.scale_max = 1.2
	m.color = tint
	return m

static func _spark_mat(speed: float, tint: Color) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 75.0
	m.initial_velocity_min = speed * 0.6
	m.initial_velocity_max = speed
	m.gravity = Vector3(0, -7.0, 0)
	m.damping_min = 1.0
	m.damping_max = 2.5
	m.scale_min = 0.6
	m.scale_max = 1.0
	m.color = tint
	return m

static func _puff_mat(rise: float) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 42.0
	m.initial_velocity_min = 0.5 * rise
	m.initial_velocity_max = 1.6 * rise
	m.gravity = Vector3(0, 0.4 * rise, 0)
	m.scale_min = 0.6
	m.scale_max = 1.4
	m.color = PUFF
	return m

static func _stream_mat() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 0, -1)
	m.spread = 6.0
	m.initial_velocity_min = 5.0
	m.initial_velocity_max = 7.5
	m.gravity = Vector3.ZERO
	m.scale_min = 0.5
	m.scale_max = 0.9
	m.color = PALE
	return m

static func _rise_mat() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 55.0
	m.initial_velocity_min = 1.2
	m.initial_velocity_max = 2.4
	m.gravity = Vector3(0, 1.4, 0)
	m.orbit_velocity_min = 0.8
	m.orbit_velocity_max = 1.6
	m.damping_min = 0.6
	m.damping_max = 1.2
	m.scale_min = 0.6
	m.scale_max = 1.1
	m.color = GOLD
	return m

static func _puff_mesh(tint: Color) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 0.07
	mesh.height = 0.14
	mesh.radial_segments = 6
	mesh.rings = 3
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = tint
	mesh.material = mat
	return mesh

static func _ember_mesh(tint: Color) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 0.018
	mesh.height = 0.036
	mesh.radial_segments = 4
	mesh.rings = 2
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = tint.lightened(0.3)
	mesh.material = mat
	return mesh

# A dead swarm goes dark mote by mote: the gold wick flames flicker out along the whole
# vortex while the violet heart gutters and dies.
static func _gutter_flames(parent: Node3D, root: Node3D) -> void:
	for mesh_instance in parent.find_children("*", "MeshInstance3D", true, false):
		_gutter_surfaces(mesh_instance as MeshInstance3D, root, "emit_gold")

static func _gutter_core(parent: Node3D, root: Node3D, core_at: Vector3) -> void:
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = VIOLET
	light.omni_range = 2.8
	light.light_energy = 2.2
	light.shadow_enabled = false
	weak_point.add_child(light)
	light.position = CORE_LOCAL
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.1, 1.3).set_trans(Tween.TRANS_SINE)
	tw.tween_callback(light.queue_free)
	for mesh_instance in weak_point.find_children("*", "MeshInstance3D", true, false):
		_gutter_surfaces(mesh_instance as MeshInstance3D, root, "emit_violet")

static func _gutter_surfaces(mesh_instance: MeshInstance3D, root: Node3D, tag: String) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var base := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if base == null:
			base = mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not tag in String(base.resource_name):
			continue
		var dark: StandardMaterial3D = base.duplicate()
		dark.emission_energy_multiplier = 0.0
		mesh_instance.set_surface_override_material(si, dark)
		var tw := root.create_tween()
		for i in 4:
			tw.tween_callback(dark.set.bind("emission_energy_multiplier", 2.8 if i % 2 == 0 else 0.0))
			tw.tween_interval(0.14 + i * 0.09)
		tw.tween_callback(dark.set.bind("emission_energy_multiplier", 0.0))

static func _glow_surfaces(mesh_instance: MeshInstance3D, exposed: bool) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var existing := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if existing and existing.has_meta("thousandwick_glow"):
			existing.emission_energy_multiplier = 2.8 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_" in String(base.resource_name):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("thousandwick_glow", true)
		dup.emission_enabled = true
		dup.emission = base.albedo_color
		dup.emission_energy_multiplier = 2.8 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)
