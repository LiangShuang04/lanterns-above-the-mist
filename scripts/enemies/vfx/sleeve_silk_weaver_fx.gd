class_name SleeveSilkWeaverFx
extends RefCounted
## Asset-phase VFX for the Sleeve-silk Weaver (data/enemy_types/sleeve_silk_weaver.json,
## death_fx "sleeve_silk_weaver"). Static, allocation-light effects only: every burst is
## one_shot (<= 64 particles per emitter), lights are short-range and tween-faded, and
## nothing leaves a per-frame script running — effects free themselves through
## SceneTreeTimers and die with their tweens.
## `at`/`point` arguments are world-space; model arguments may be the enemy root or its
## model node. The spider fronts -Z in Godot (sculta +y forward): the abdomen and its jade
## silk core trail toward +Z, the fangs point toward -Z. Part-local constants come from
## enemy_sleeve_silk_weaver.sculta: the weak_point pivots exactly on the silk-core orb
## (CORE_LOCAL is the part origin), the head pivots at (0, 0.31, -0.28) model-local with
## its fangs at head-local (0, -0.135, -0.065), and the torso pivots at (0, 0.35, 0.05).

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const JADE := Color(0.50, 0.90, 0.70)
const PALE := Color(0.85, 0.95, 0.90)
const MIST := Color(0.80, 0.92, 0.86, 0.40)
const CORE_LOCAL := Vector3.ZERO
const FANG_LOCAL := Vector3(0, -0.135, -0.065)
const SFX := {"veil_snare": "gust", "silk_drop": "swing_light", "fang_lash": "beast_growl"}

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "SleeveSilkWeaverDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	# Anchor the bursts on the real parts when they can be found: the silk tears away from
	# the core and the veils dissolve into mist around the whole body.
	var core_at := CORE_LOCAL
	var body_at := Vector3(0, 0.35, 0)
	if root.is_inside_tree():
		var weak_point := parent.find_child("weak_point", true, false) as Node3D
		var torso := parent.find_child("torso", true, false) as Node3D
		if weak_point:
			core_at = root.to_local(weak_point.global_position)
		if torso:
			body_at = root.to_local(torso.global_position) + Vector3(0, 0.1, 0)
	_burst(root, core_at, 30, 1.2, _spark_mat(4.5, JADE), _spark_mesh(JADE))
	_burst(root, body_at, 40, 1.8, _mist_mat(1.0), _puff_mesh(MIST))
	_burst(root, body_at, 20, 1.4, _veil_mat(), _puff_mesh(Color(0.88, 0.96, 0.92, 0.35)))
	var light := OmniLight3D.new()
	light.light_color = JADE
	light.omni_range = 6.0
	light.light_energy = 2.6
	light.shadow_enabled = false
	root.add_child(light)
	light.position = core_at
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.5).set_ease(Tween.EASE_OUT)
	_curl_legs(parent)
	_flicker_core_out(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "SleeveSilkWeaverTelegraph"
	model.add_child(root)
	var torso := model.find_child("torso", true, false) as Node3D
	var head := model.find_child("head", true, false) as Node3D
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx(SFX.get(attack, "beast_growl"), model.global_position)
	match attack:
		"veil_snare":
			_snare_net(root, 4.2, duration)
			_arch_torso(root, torso, duration)
			_pulse_light(root, _part_local(model, weak_point, CORE_LOCAL), 3.6, JADE, duration)
		"silk_drop":
			_anchor_thread(root, duration)
			_ground_mark(root, 1.2, duration)
			_pulse_light(root, _part_local(model, head, FANG_LOCAL), 2.6, JADE, duration)
		"fang_lash":
			_lower_head(root, head, duration)
			_ground_mark(root, 0.9, duration)
			_pulse_light(root, _part_local(model, head, FANG_LOCAL), 2.2, PALE, duration)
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
		light.light_color = JADE
		light.omni_range = 3.2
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
	root.name = "SleeveSilkWeaverHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := JADE if on_weak_point else PALE
	_burst(root, Vector3.ZERO, 32 if on_weak_point else 12, 0.45, _spark_mat(6.5 if on_weak_point else 4.0, tint), _spark_mesh(tint))
	if on_weak_point:
		# A struck core sheds a puff of loose silk with the sparks.
		_burst(root, Vector3.ZERO, 12, 0.5, _mist_mat(0.6), _puff_mesh(MIST))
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
	return Vector3(0, 0.3, 0)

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

# The Veil Snare: a wide translucent net of glowing silk spreads over the ground in front
# of the weaver, growing over the windup; the rim and radial threads pulse jade.
static func _snare_net(root: Node3D, radius: float, duration: float) -> void:
	var net := Node3D.new()
	net.name = "SnareNet"
	net.position = Vector3(0, 0.06, 0)
	net.scale = Vector3(0.15, 1.0, 0.15)
	root.add_child(net)
	var rim_mat := StandardMaterial3D.new()
	rim_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rim_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rim_mat.albedo_color = Color(JADE.r, JADE.g, JADE.b, 0.85)
	var rim := MeshInstance3D.new()
	rim.name = "SnareRim"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = radius * 0.94
	rim_mesh.outer_radius = radius
	rim_mesh.rings = 32
	rim_mesh.ring_segments = 4
	rim_mesh.material = rim_mat
	rim.mesh = rim_mesh
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	net.add_child(rim)
	var fill_mat := StandardMaterial3D.new()
	fill_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fill_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fill_mat.albedo_color = Color(JADE.r, JADE.g, JADE.b, 0.16)
	var disc := MeshInstance3D.new()
	disc.name = "SnareFill"
	var disc_mesh := CylinderMesh.new()
	disc_mesh.top_radius = radius * 0.94
	disc_mesh.bottom_radius = radius * 0.94
	disc_mesh.height = 0.01
	disc_mesh.radial_segments = 28
	disc_mesh.material = fill_mat
	disc.mesh = disc_mesh
	disc.position = Vector3(0, -0.02, 0)
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	net.add_child(disc)
	var thread_mat := StandardMaterial3D.new()
	thread_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	thread_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	thread_mat.albedo_color = Color(JADE.r, JADE.g, JADE.b, 0.5)
	for i in 6:
		var thread := MeshInstance3D.new()
		var thread_mesh := BoxMesh.new()
		thread_mesh.size = Vector3(0.02, 0.008, radius * 0.9)
		thread_mesh.material = thread_mat
		thread.mesh = thread_mesh
		thread.rotation = Vector3(0, i * PI / 3.0, 0)
		thread.position = Vector3(sin(i * PI / 3.0) * radius * 0.45, -0.01, cos(i * PI / 3.0) * radius * 0.45)
		thread.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		net.add_child(thread)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(net, "scale", Vector3.ONE, span).set_ease(Tween.EASE_IN)
	var cycles := maxi(int(duration / 0.4), 1)
	var tw_rim := root.create_tween()
	tw_rim.set_loops(cycles)
	tw_rim.tween_property(rim_mat, "albedo_color:a", 0.45, 0.2).set_ease(Tween.EASE_IN)
	tw_rim.tween_property(rim_mat, "albedo_color:a", 0.85, 0.2).set_ease(Tween.EASE_OUT)

# A bright rim ring + translucent fill that grows over the windup: reads as "impact here,
# in this long". Unshaded, shadow-free and above the ground so it never depth-fights.
static func _ground_mark(root: Node3D, radius: float, duration: float) -> void:
	var rim_mat := StandardMaterial3D.new()
	rim_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rim_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rim_mat.albedo_color = Color(JADE.r, JADE.g, JADE.b, 0.85)
	var rim := MeshInstance3D.new()
	rim.name = "GroundMarkRim"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = radius * 0.92
	rim_mesh.outer_radius = radius
	rim_mesh.rings = 32
	rim_mesh.ring_segments = 4
	rim_mesh.material = rim_mat
	rim.mesh = rim_mesh
	rim.position = Vector3(0, 0.12, 0)
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(rim)
	var fill_mat := StandardMaterial3D.new()
	fill_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fill_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fill_mat.albedo_color = Color(JADE.r, JADE.g, JADE.b, 0.22)
	var disc := MeshInstance3D.new()
	disc.name = "GroundMarkFill"
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius * 0.9
	mesh.bottom_radius = radius * 0.9
	mesh.height = 0.02
	mesh.radial_segments = 24
	mesh.material = fill_mat
	disc.mesh = mesh
	disc.position = Vector3(0, 0.1, 0)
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

# The anchor thread the weaver waits on before the silk drop: a pale strand hanging from
# above the model, swaying gently, with the silk-core light rising along it.
static func _anchor_thread(root: Node3D, duration: float) -> void:
	var pivot := Node3D.new()
	pivot.name = "AnchorThreadPivot"
	pivot.position = Vector3(0, 7.0, 0)
	root.add_child(pivot)
	var thread_mat := StandardMaterial3D.new()
	thread_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	thread_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	thread_mat.albedo_color = Color(PALE.r, PALE.g, PALE.b, 0.55)
	var thread := MeshInstance3D.new()
	thread.name = "AnchorThread"
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.008
	mesh.bottom_radius = 0.012
	mesh.height = 6.4
	mesh.radial_segments = 6
	mesh.material = thread_mat
	thread.mesh = mesh
	thread.position = Vector3(0, -3.2, 0)
	thread.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pivot.add_child(thread)
	if not root.is_inside_tree():
		return
	var cycles := maxi(int(duration / 0.5), 1)
	var tw := root.create_tween()
	tw.set_loops(cycles)
	tw.tween_property(pivot, "rotation:z", 0.05, 0.5).set_trans(Tween.TRANS_SINE)
	tw.tween_property(pivot, "rotation:z", -0.05, 0.5).set_trans(Tween.TRANS_SINE)
	tw.tween_property(pivot, "rotation:z", 0.0, 0.5)

static func _arch_torso(root: Node3D, torso: Node3D, duration: float) -> void:
	if torso == null or not root.is_inside_tree():
		return
	var rest := torso.rotation
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(torso, "rotation", Vector3(rest.x + 0.35, rest.y, rest.z), span * 0.6).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_interval(span * 0.2)
	tw.tween_property(torso, "rotation", rest, span * 0.2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)

static func _lower_head(root: Node3D, head: Node3D, duration: float) -> void:
	if head == null or not root.is_inside_tree():
		return
	var rest := head.rotation
	var half := maxf(duration, 0.3) / 4.0
	var tw := root.create_tween()
	tw.tween_property(head, "rotation", Vector3(rest.x - 0.3, rest.y, rest.z), half).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(head, "rotation", rest, half).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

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

static func _spark_mat(speed: float, tint: Color) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 75.0
	m.initial_velocity_min = speed * 0.6
	m.initial_velocity_max = speed
	m.gravity = Vector3(0, -9.0, 0)
	m.damping_min = 1.0
	m.damping_max = 2.5
	m.scale_min = 0.6
	m.scale_max = 1.0
	m.color = tint
	return m

static func _mist_mat(rise: float) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 42.0
	m.initial_velocity_min = 0.5 * rise
	m.initial_velocity_max = 1.6 * rise
	m.gravity = Vector3(0, 0.4 * rise, 0)
	m.scale_min = 0.6
	m.scale_max = 1.4
	m.color = MIST
	return m

# Loose veil motes: silk fibres drifting up and away like fog rather than falling.
static func _veil_mat() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 60.0
	m.initial_velocity_min = 0.3
	m.initial_velocity_max = 0.9
	m.gravity = Vector3(0, 0.25, 0)
	m.damping_min = 0.6
	m.damping_max = 1.4
	m.scale_min = 0.8
	m.scale_max = 1.8
	m.color = Color(0.88, 0.96, 0.92, 0.5)
	return m

static func _puff_mesh(tint: Color) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 0.075
	mesh.height = 0.15
	mesh.radial_segments = 6
	mesh.rings = 3
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = tint
	mesh.material = mat
	return mesh

static func _spark_mesh(tint: Color) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 0.014
	mesh.height = 0.028
	mesh.radial_segments = 4
	mesh.rings = 2
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = tint.lightened(0.3)
	mesh.material = mat
	return mesh

# A dead weaver folds: the leg groups curl inward under the body while the core gutters.
static func _curl_legs(parent: Node3D) -> void:
	var curls := {"thigh_l": Vector3(0.5, 0, 0.15), "thigh_r": Vector3(0.5, 0, -0.15), "shin_l": Vector3(-0.45, 0, 0.15), "shin_r": Vector3(-0.45, 0, -0.15)}
	for part_name in curls:
		var part := parent.find_child(part_name, true, false) as Node3D
		if part == null or not part.is_inside_tree():
			continue
		var target: Vector3 = curls[part_name]
		var tw := part.create_tween()
		tw.tween_interval(0.2)
		tw.tween_property(part, "rotation", part.rotation + target, 1.0).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

static func _flicker_core_out(parent: Node3D, root: Node3D) -> void:
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = JADE
	light.omni_range = 2.8
	light.light_energy = 2.2
	light.shadow_enabled = false
	weak_point.add_child(light)
	light.position = CORE_LOCAL
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.1, 1.3).set_trans(Tween.TRANS_SINE)
	tw.tween_callback(light.queue_free)
	for mesh_instance in weak_point.find_children("*", "MeshInstance3D", true, false):
		_flicker_surfaces(mesh_instance as MeshInstance3D, root)

static func _flicker_surfaces(mesh_instance: MeshInstance3D, root: Node3D) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var base := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if base == null:
			base = mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_jade" in String(base.resource_name):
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
		if existing and existing.has_meta("sleeve_silk_glow"):
			existing.emission_energy_multiplier = 2.8 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_jade" in String(base.resource_name):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("sleeve_silk_glow", true)
		dup.emission_enabled = true
		dup.emission = JADE
		dup.emission_energy_multiplier = 2.8 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)