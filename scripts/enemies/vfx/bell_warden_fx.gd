class_name BellWardenFx
extends RefCounted
## Asset-phase VFX for The Unstruck Bell (data/enemy_types/bell_warden.json, death_fx "bell_warden").
## Static, allocation-light effects only: every burst is one_shot (<= 64 particles per emitter),
## lights are short-range and tween-faded, and nothing leaves a per-frame script running —
## effects free themselves through SceneTreeTimers and die with their tweens.
## `at`/`point` arguments are world-space; model arguments may be the enemy root or its model node.
## The bell fronts -Z in Godot (sculta +y forward). Part-local constants below come from
## enemy_bell_warden.sculta: weak_point pivots at model (0, 2.04, 0) with its orb hanging
## below the mouth at weak_point-local (0, -1.32, 0) (model-local (0, 0.72, 0)); the mouth
## centre is weak_point-local (0, -1.04, 0); the arms pivot at (±1.06, 2.88, ∓0.06) with
## their ends hanging at arm-local (±0.76, -2.06..-2.42, ~0).

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const VIOLET := Color(0.60, 0.25, 1.0)
const GOLD := Color(0.98, 0.78, 0.32)
const MIST := Color(0.55, 0.78, 0.62, 0.45)
const CORE_LOCAL := Vector3(0, -1.32, 0)
const MOUTH_LOCAL := Vector3(0, -1.04, 0)
const WEIGHT_LOCAL := Vector3(-0.74, -2.42, 0)
const BEAM_LOCAL := Vector3(0.76, -2.06, 0.06)
const SFX := {"chain_slam": "swing_heavy", "beam_thrust": "swing_light", "toll": "gust", "drop": "construct_whir"}

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "BellWardenDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	# Anchor the bursts on the real parts when they can be found: the core burst goes on
	# the hanging orb, the ring and shards on the ground under the bell base.
	var core_at := CORE_LOCAL
	var base_at := Vector3(0, -1.85, 0)
	if root.is_inside_tree():
		var weak_point := parent.find_child("weak_point", true, false) as Node3D
		var torso := parent.find_child("torso", true, false) as Node3D
		if weak_point:
			core_at = root.to_local(weak_point.global_position + CORE_LOCAL)
		if torso:
			base_at = root.to_local(torso.global_position + Vector3(0, -2.15, 0))
	_burst(root, core_at, 40, 1.4, _spark_mat(5.5, VIOLET), _spark_mesh(VIOLET))
	_burst(root, base_at + Vector3(0, 0.5, 0), 30, 1.8, _mist_mat(1.1), _puff_mesh(MIST))
	_burst(root, core_at, 24, 0.9, _spark_mat(4.0, GOLD), _spark_mesh(GOLD))
	var light := OmniLight3D.new()
	light.light_color = VIOLET
	light.omni_range = 7.0
	light.light_energy = 3.0
	light.shadow_enabled = false
	root.add_child(light)
	light.position = core_at
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.5).set_ease(Tween.EASE_OUT)
	_last_toll(root, base_at)
	_hurl_shards(root, base_at)
	_sag_arms(parent)
	_flicker_core_out(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "BellWardenTelegraph"
	model.add_child(root)
	var arm_l := model.find_child("arm_l", true, false) as Node3D
	var arm_r := model.find_child("arm_r", true, false) as Node3D
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx(SFX.get(attack, "construct_whir"), model.global_position)
	match attack:
		"chain_slam":
			_rock_arm(root, arm_r, duration)
			_ground_mark(root, Vector3(-1.4, 0.12, -2.2), 1.8, VIOLET, duration)
			_pulse_light(root, _arm_local(arm_r, WEIGHT_LOCAL), 3.4, VIOLET, duration)
		"beam_thrust":
			_rock_arm(root, arm_l, duration)
			_pulse_light(root, _arm_local(arm_l, BEAM_LOCAL), 2.8, GOLD, duration)
			_burst(root, _arm_local(arm_l, BEAM_LOCAL), 12, 0.4, _spark_mat(2.5, GOLD), _spark_mesh(GOLD))
		"toll":
			_warning_ring(root, model, duration)
			_pulse_light(root, _core_local(weak_point), 4.2, VIOLET, duration)
		"drop":
			_ground_mark(root, Vector3(0, 0.12, 0), 2.4, VIOLET, duration)
			_pulse_light(root, _core_local(weak_point), 3.6, VIOLET, duration)
			if weak_point:
				_burst(root, weak_point.position + MOUTH_LOCAL, 20, 1.2, _mist_mat(0.6), _puff_mesh(MIST))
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
		light.omni_range = 3.6
		light.shadow_enabled = false
		light.position = CORE_LOCAL
		part.add_child(light)
	var target := 2.6 if exposed else 0.5
	light.visible = true
	if light.is_inside_tree():
		light.create_tween().tween_property(light, "light_energy", target, 0.25)
	else:
		light.light_energy = target
	for mesh_instance in part.find_children("*", "MeshInstance3D", true, false):
		_glow_surfaces(mesh_instance as MeshInstance3D, exposed)

static func hit_spark(parent: Node3D, point: Vector3, on_weak_point: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "BellWardenHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := VIOLET if on_weak_point else GOLD
	_burst(root, Vector3.ZERO, 36 if on_weak_point else 14, 0.45, _spark_mat(7.0 if on_weak_point else 4.5, tint), _spark_mesh(tint))
	var light := OmniLight3D.new()
	light.light_color = tint
	light.omni_range = 4.2 if on_weak_point else 2.4
	light.light_energy = 2.8 if on_weak_point else 1.5
	light.shadow_enabled = false
	root.add_child(light)
	var tree := root.get_tree()
	if tree:
		root.create_tween().tween_property(light, "light_energy", 0.0, 0.3).set_ease(Tween.EASE_OUT)
		tree.create_timer(FREE_SPARK).timeout.connect(root.queue_free)
	return root

# ---- helpers ----

static func _arm_local(arm: Node3D, offset: Vector3) -> Vector3:
	if arm:
		return arm.position + offset
	return Vector3(1.5, 1.0, 0.0)

static func _core_local(weak_point: Node3D) -> Vector3:
	if weak_point:
		return weak_point.position + CORE_LOCAL
	return Vector3(0, 0.8, 0)

static func _ground_mark(root: Node3D, pos: Vector3, radius: float, tint: Color, duration: float) -> void:
	# Bright rim ring + translucent fill that grows over the windup: reads as "impact here,
	# in this long". Both unshaded, shadow-free, and offset above the ground so they never
	# depth-fight with the terrain.
	var rim := MeshInstance3D.new()
	rim.name = "GroundMarkRim"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = radius * 0.92
	rim_mesh.outer_radius = radius
	rim_mesh.rings = 32
	rim_mesh.ring_segments = 4
	var rim_mat := StandardMaterial3D.new()
	rim_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rim_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rim_mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.85)
	rim_mesh.material = rim_mat
	rim.mesh = rim_mesh
	rim.position = pos + Vector3(0, 0.05, 0)
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(rim)
	var disc := MeshInstance3D.new()
	disc.name = "GroundMarkFill"
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius * 0.9
	mesh.bottom_radius = radius * 0.9
	mesh.height = 0.02
	mesh.radial_segments = 24
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.25)
	mesh.material = mat
	disc.mesh = mesh
	disc.position = pos
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	disc.scale = Vector3(0.15, 1.0, 0.15)
	root.add_child(disc)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(disc, "scale", Vector3.ONE, span).set_ease(Tween.EASE_IN)
	var cycles := maxi(int(duration / 0.4), 1)
	var tw_rim := rim.create_tween()
	tw_rim.set_loops(cycles)
	tw_rim.tween_property(rim_mat, "albedo_color:a", 0.45, 0.2).set_ease(Tween.EASE_IN)
	tw_rim.tween_property(rim_mat, "albedo_color:a", 0.85, 0.2).set_ease(Tween.EASE_OUT)

static func _warning_ring(root: Node3D, model: Node3D, duration: float) -> void:
	var ring := MeshInstance3D.new()
	ring.name = "TollRing"
	var mesh := TorusMesh.new()
	mesh.inner_radius = 0.86
	mesh.outer_radius = 1.0
	mesh.rings = 32
	mesh.ring_segments = 6
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(VIOLET.r, VIOLET.g, VIOLET.b, 0.55)
	mesh.material = mat
	ring.mesh = mesh
	ring.position = Vector3(0, 0.25, 0)
	ring.scale = Vector3(0.5, 0.2, 0.5)
	root.add_child(ring)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(ring, "scale", Vector3(8.0, 0.5, 8.0), span).set_ease(Tween.EASE_IN)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.15, span)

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

static func _rock_arm(root: Node3D, arm: Node3D, duration: float) -> void:
	if arm == null or not root.is_inside_tree():
		return
	var rest := arm.rotation
	var half := maxf(duration, 0.3) / 6.0
	var tw := root.create_tween()
	for i in 2:
		var lift := 0.10 + 0.08 * i
		tw.tween_property(arm, "rotation", Vector3(rest.x - lift, rest.y, rest.z), half).set_trans(Tween.TRANS_SINE)
		tw.tween_property(arm, "rotation", rest, half).set_trans(Tween.TRANS_SINE)
	tw.tween_property(arm, "rotation", Vector3(rest.x - 0.26, rest.y, rest.z), half).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(arm, "rotation", rest, half).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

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

static func _puff_mesh(tint: Color) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 0.09
	mesh.height = 0.18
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

static func _last_toll(root: Node3D, base_at: Vector3) -> void:
	var ring := MeshInstance3D.new()
	ring.name = "DeathToll"
	var mesh := TorusMesh.new()
	mesh.inner_radius = 0.86
	mesh.outer_radius = 1.0
	mesh.rings = 32
	mesh.ring_segments = 6
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(VIOLET.r, VIOLET.g, VIOLET.b, 0.6)
	mesh.material = mat
	ring.mesh = mesh
	ring.position = base_at + Vector3(0, 0.3, 0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.scale = Vector3(0.6, 0.2, 0.6)
	root.add_child(ring)
	if not root.is_inside_tree():
		return
	var tw := root.create_tween()
	tw.tween_property(ring, "scale", Vector3(5.0, 0.4, 5.0), 1.2).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, 1.2)

static func _hurl_shards(root: Node3D, base_at: Vector3) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 5:
		var shard := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(rng.randf_range(0.06, 0.12), rng.randf_range(0.04, 0.08), rng.randf_range(0.06, 0.12))
		shard.mesh = box
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.55, 0.42, 0.22)
		mat.metallic = 0.7
		mat.roughness = 0.5
		shard.material_override = mat
		root.add_child(shard)
		shard.position = base_at + Vector3(0, 0.5, 0)
		var landing := base_at + Vector3(rng.randf_range(-1.4, 1.4), rng.randf_range(0.1, 0.5), rng.randf_range(-1.4, 1.4))
		var spin := Vector3(rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0))
		var tw := root.create_tween()
		tw.tween_property(shard, "position", landing + Vector3(0, 0.6, 0), 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(shard, "rotation", spin, 0.8)
		tw.tween_property(shard, "position", landing, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_interval(0.8)
		tw.tween_property(mat, "albedo_color:a", 0.0, 0.4)

static func _sag_arms(parent: Node3D) -> void:
	for arm_name in ["arm_l", "arm_r"]:
		var arm := parent.find_child(arm_name, true, false) as Node3D
		if arm == null or not arm.is_inside_tree():
			continue
		var tw := arm.create_tween()
		tw.tween_interval(0.2)
		tw.tween_property(arm, "rotation:x", arm.rotation.x + 0.35, 1.1).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _flicker_core_out(parent: Node3D, root: Node3D) -> void:
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = VIOLET
	light.omni_range = 3.2
	light.light_energy = 2.4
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
		if base == null or not "emit_violet" in String(base.resource_name):
			continue
		var dark: StandardMaterial3D = base.duplicate()
		dark.emission_energy_multiplier = 0.0
		mesh_instance.set_surface_override_material(si, dark)
		var tw := root.create_tween()
		for i in 4:
			tw.tween_callback(dark.set.bind("emission_energy_multiplier", 3.0 if i % 2 == 0 else 0.0))
			tw.tween_interval(0.14 + i * 0.09)
		tw.tween_callback(dark.set.bind("emission_energy_multiplier", 0.0))

static func _glow_surfaces(mesh_instance: MeshInstance3D, exposed: bool) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var existing := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if existing and existing.has_meta("bell_warden_glow"):
			existing.emission_energy_multiplier = 3.0 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_violet" in String(base.resource_name):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("bell_warden_glow", true)
		dup.emission_enabled = true
		dup.emission = Color(0.60, 0.25, 1.0)
		dup.emission_energy_multiplier = 3.0 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)
