class_name RimebellyToadFx
extends RefCounted
## Asset-phase VFX for the Rime-belly Toad (data/enemy_types/rimebelly_toad.json, death_fx "rimebelly_toad").
## Static, allocation-light effects only: every burst is one_shot (<= 64 particles per emitter),
## lights are short-range and tween-faded, and nothing leaves a per-frame script running —
## effects free themselves through SceneTreeTimers and die with their tweens.
## `at`/`point` arguments are world-space; model arguments may be the enemy root or its model node.
## The toad fronts -Z in Godot (sculta +y forward). Part-local constants below come from
## enemy_rimebelly_toad.sculta through the (x, z, -y) mapping: head pivots at model (0, 0.46, -0.58),
## weak_point at (0, 0.27, -0.62); the mouth front is head-local (0, -0.12, -0.44); the webbed feet
## touch ground at model (±0.50, 0.02, -0.26); the frost-leap landing mark sits 3.2 m ahead.
## Attack names in data/enemy_types/rimebelly_toad.json: "icy_tongue", "frost_leap", "rime_burst".

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const CYAN := Color(0.45, 0.88, 1.0)
const RIME := Color(0.70, 0.92, 1.0)
const MIST := Color(0.72, 0.86, 0.92, 0.42)
const MUD := Color(0.42, 0.36, 0.30, 0.45)
const HEAD_LOCAL := Vector3(0, 0.46, -0.58)
const MOUTH_LOCAL := Vector3(0, -0.12, -0.44)
const TORSO_LOCAL := Vector3(0, 0.40, 0)
const FOOT_GROUND := Vector3(0.50, 0.02, -0.26)
const LAND_MARK := Vector3(0, 0.05, -3.2)
const SFX := {"icy_tongue": "swing_light", "frost_leap": "beast_growl", "rime_burst": "gust"}

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "RimebellyToadDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	# Anchor bursts on the real parts: rime shards at the throat sac, mud and frost
	# on the ground under the belly.
	var core_at := Vector3(0, 0.27, -0.62)
	var base_at := Vector3(0, 0.05, 0)
	if root.is_inside_tree():
		var weak_point := parent.find_child("weak_point", true, false) as Node3D
		var torso := parent.find_child("torso", true, false) as Node3D
		if weak_point:
			core_at = root.to_local(weak_point.global_position)
		if torso:
			base_at = root.to_local(torso.global_position + Vector3(0, -0.36, 0))
	_burst(root, core_at, 40, 1.3, _spark_mat(5.5, CYAN), _shard_mesh(CYAN))
	_burst(root, base_at + Vector3(0, 0.35, 0), 26, 1.7, _mist_mat(1.0), _puff_mesh(MIST))
	_burst(root, core_at, 20, 0.9, _spark_mat(4.0, RIME), _shard_mesh(RIME))
	var light := OmniLight3D.new()
	light.light_color = CYAN
	light.omni_range = 5.5
	light.light_energy = 2.6
	light.shadow_enabled = false
	root.add_child(light)
	light.position = core_at
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.4).set_ease(Tween.EASE_OUT)
	_frost_ring(root, base_at, 2.4)
	_hurl_shards(root, base_at)
	_droop(parent)
	_sink_torso(parent)
	_flicker_rime_out(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "RimebellyToadTelegraph"
	model.add_child(root)
	var head := model.find_child("head", true, false) as Node3D
	var torso := model.find_child("torso", true, false) as Node3D
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx(SFX.get(attack, "gust"), model.global_position)
	match attack:
		"icy_tongue":
			_icicle(root, head, duration)
			_pulse_light(root, _part_local(weak_point, Vector3.ZERO), 2.4, CYAN, duration)
			_mist_puff(root, HEAD_LOCAL + MOUTH_LOCAL)
			_dip_head(root, head, duration)
		"frost_leap":
			_ground_mark(root, LAND_MARK, 1.5, CYAN, duration)
			_squat(root, torso, duration)
			_pulse_light(root, TORSO_LOCAL + Vector3(0, -0.1, 0), 2.8, RIME, duration)
		"rime_burst":
			_warning_ring(root, duration)
			_pulse_light(root, TORSO_LOCAL, 3.2, CYAN, duration)
			_shiver(root, torso, duration)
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
		light.light_color = CYAN
		light.omni_range = 2.6
		light.shadow_enabled = false
		light.position = Vector3.ZERO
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
	root.name = "RimebellyToadHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := RIME if on_weak_point else Color(0.78, 0.84, 0.86)
	_burst(root, Vector3.ZERO, 34 if on_weak_point else 14, 0.45, _spark_mat(6.5 if on_weak_point else 4.0, tint), _shard_mesh(tint))
	_burst(root, Vector3.ZERO, 12 if on_weak_point else 0, 0.5, _mist_mat(0.5), _puff_mesh(MIST))
	var light := OmniLight3D.new()
	light.light_color = CYAN if on_weak_point else tint
	light.omni_range = 3.6 if on_weak_point else 2.2
	light.light_energy = 2.4 if on_weak_point else 1.3
	light.shadow_enabled = false
	root.add_child(light)
	var tree := root.get_tree()
	if tree:
		root.create_tween().tween_property(light, "light_energy", 0.0, 0.3).set_ease(Tween.EASE_OUT)
		tree.create_timer(FREE_SPARK).timeout.connect(root.queue_free)
	return root

# ---- helpers ----

static func _part_local(part: Node3D, offset: Vector3) -> Vector3:
	if part:
		return part.position + offset
	return Vector3(0, 0.3, -0.6)

static func _icicle(root: Node3D, head: Node3D, duration: float) -> void:
	# The tongue freezing into a spike: an unshaded translucent cone at the mouth that
	# grows over the windup, shadow-free so it never fights the terrain.
	var spike := MeshInstance3D.new()
	spike.name = "IcicleSpike"
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.006
	mesh.bottom_radius = 0.045
	mesh.height = 0.55
	mesh.radial_segments = 10
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(RIME.r, RIME.g, RIME.b, 0.8)
	mesh.material = mat
	spike.mesh = mesh
	spike.rotation_degrees = Vector3(-90, 0, 0)
	spike.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(spike)
	spike.position = _part_local(head, MOUTH_LOCAL) + Vector3(0, 0, -0.3)
	if not root.is_inside_tree():
		spike.scale = Vector3.ONE
		return
	spike.scale = Vector3(0.15, 0.15, 0.15)
	var span := maxf(duration, 0.3)
	var tw := spike.create_tween()
	tw.tween_property(spike, "scale", Vector3.ONE, span).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	var cycles := maxi(int(duration / 0.35), 1)
	var tw_mat := spike.create_tween()
	tw_mat.set_loops(cycles)
	tw_mat.tween_property(mat, "albedo_color:a", 0.5, 0.17).set_ease(Tween.EASE_IN)
	tw_mat.tween_property(mat, "albedo_color:a", 0.8, 0.17).set_ease(Tween.EASE_OUT)

static func _ground_mark(root: Node3D, pos: Vector3, radius: float, tint: Color, duration: float) -> void:
	# Bright rim ring + translucent fill that grows over the windup: reads as "impact here".
	# Both unshaded, shadow-free, and offset above the ground so they never depth-fight.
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

static func _warning_ring(root: Node3D, duration: float) -> void:
	# Expanding translucent ring around the whole body: the burst reach made visible.
	var ring := MeshInstance3D.new()
	ring.name = "BurstRing"
	var mesh := TorusMesh.new()
	mesh.inner_radius = 0.86
	mesh.outer_radius = 1.0
	mesh.rings = 32
	mesh.ring_segments = 6
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(CYAN.r, CYAN.g, CYAN.b, 0.55)
	mesh.material = mat
	ring.mesh = mesh
	ring.position = Vector3(0, 0.25, 0)
	ring.scale = Vector3(0.5, 0.2, 0.5)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ring)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(ring, "scale", Vector3(3.4, 0.5, 3.4), span).set_ease(Tween.EASE_IN)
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

static func _dip_head(root: Node3D, head: Node3D, duration: float) -> void:
	if head == null or not root.is_inside_tree():
		return
	var rest := head.rotation
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(head, "rotation", Vector3(rest.x - 0.16, rest.y, rest.z), span * 0.7).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_property(head, "rotation", rest, span * 0.3)

static func _squat(root: Node3D, torso: Node3D, duration: float) -> void:
	if torso == null or not root.is_inside_tree():
		return
	var rest := torso.rotation
	var rest_pos := torso.position
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(torso, "rotation", Vector3(rest.x + 0.14, rest.y, rest.z), span * 0.7).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.parallel().tween_property(torso, "position", rest_pos + Vector3(0, -0.05, 0), span * 0.7).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_property(torso, "rotation", rest, span * 0.2).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(torso, "position", rest_pos, span * 0.2).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

static func _shiver(root: Node3D, torso: Node3D, duration: float) -> void:
	if torso == null or not root.is_inside_tree():
		return
	var rest := torso.position
	var step := maxf(duration, 0.3) / 10.0
	var amp := 0.008
	var tw := root.create_tween()
	for i in 9:
		var offset := Vector3(randf_range(-amp, amp), 0.0, randf_range(-amp, amp))
		tw.tween_property(torso, "position", rest + offset, step)
		amp += 0.002
	tw.tween_property(torso, "position", rest, step)

static func _mist_puff(root: Node3D, pos: Vector3) -> void:
	_burst(root, pos, 14, 0.7, _mist_mat(0.7), _puff_mesh(MIST))

static func _burst(parent: Node3D, pos: Vector3, amount: int, lifetime: float, process: ParticleProcessMaterial, mesh: Mesh) -> GPUParticles3D:
	if amount <= 0:
		return null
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
	m.spread = 72.0
	m.initial_velocity_min = speed * 0.6
	m.initial_velocity_max = speed
	m.gravity = Vector3(0, -8.0, 0)
	m.damping_min = 1.0
	m.damping_max = 2.5
	m.scale_min = 0.6
	m.scale_max = 1.0
	m.color = tint
	return m

static func _mist_mat(rise: float) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 48.0
	m.initial_velocity_min = 0.5 * rise
	m.initial_velocity_max = 1.4 * rise
	m.gravity = Vector3(0, 0.35 * rise, 0)
	m.scale_min = 0.7
	m.scale_max = 1.5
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

static func _shard_mesh(tint: Color) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 0.016
	mesh.height = 0.032
	mesh.radial_segments = 4
	mesh.rings = 2
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = tint.lightened(0.25)
	mesh.material = mat
	return mesh

static func _frost_ring(root: Node3D, base_at: Vector3, radius: float) -> void:
	# A last frost ring racing outward over the mud as the toad falls.
	var ring := MeshInstance3D.new()
	ring.name = "DeathFrostRing"
	var mesh := TorusMesh.new()
	mesh.inner_radius = 0.86
	mesh.outer_radius = 1.0
	mesh.rings = 32
	mesh.ring_segments = 6
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(RIME.r, RIME.g, RIME.b, 0.6)
	mesh.material = mat
	ring.mesh = mesh
	ring.position = base_at + Vector3(0, 0.05, 0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.scale = Vector3(radius * 0.2, 0.2, radius * 0.2)
	root.add_child(ring)
	if not root.is_inside_tree():
		return
	var tw := root.create_tween()
	tw.tween_property(ring, "scale", Vector3(radius * 1.4, 0.3, radius * 1.4), 1.1).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, 1.1)

static func _hurl_shards(root: Node3D, base_at: Vector3) -> void:
	# Frozen rime shards tumbling off the body and skittering over the mud.
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for i in 5:
		var shard := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(rng.randf_range(0.05, 0.10), rng.randf_range(0.10, 0.20), rng.randf_range(0.05, 0.10))
		shard.mesh = box
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.62, 0.82, 0.92, 0.85)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.roughness = 0.25
		shard.material_override = mat
		root.add_child(shard)
		shard.position = base_at + Vector3(0, 0.45, 0)
		var landing := base_at + Vector3(rng.randf_range(-1.3, 1.3), rng.randf_range(0.03, 0.10), rng.randf_range(-1.3, 1.3))
		var spin := Vector3(rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0))
		var tw := root.create_tween()
		tw.tween_property(shard, "position", landing + Vector3(0, 0.55, 0), 0.32).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(shard, "rotation", spin, 0.75)
		tw.tween_property(shard, "position", landing, 0.42).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_interval(0.75)
		tw.tween_property(mat, "albedo_color:a", 0.0, 0.4)

static func _droop(parent: Node3D) -> void:
	var head := parent.find_child("head", true, false) as Node3D
	if head == null or not head.is_inside_tree():
		return
	var tw := head.create_tween()
	tw.tween_interval(0.15)
	tw.tween_property(head, "rotation:x", head.rotation.x - 0.42, 0.8).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	tw.tween_interval(0.6)
	tw.tween_property(head, "rotation:x", head.rotation.x - 0.34, 0.4)

static func _sink_torso(parent: Node3D) -> void:
	var torso := parent.find_child("torso", true, false) as Node3D
	if torso == null or not torso.is_inside_tree():
		return
	var tw := torso.create_tween()
	tw.tween_interval(0.2)
	tw.tween_property(torso, "position:y", torso.position.y - 0.07, 1.2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

static func _flicker_rime_out(parent: Node3D, root: Node3D) -> void:
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = CYAN
	light.omni_range = 2.8
	light.light_energy = 2.2
	light.shadow_enabled = false
	weak_point.add_child(light)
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
		if base == null or not "emit_cyan" in String(base.resource_name):
			continue
		var dark: StandardMaterial3D = base.duplicate()
		dark.emission_energy_multiplier = 0.0
		mesh_instance.set_surface_override_material(si, dark)
		var tw := root.create_tween()
		for i in 4:
			tw.tween_callback(dark.set.bind("emission_energy_multiplier", 2.6 if i % 2 == 0 else 0.0))
			tw.tween_interval(0.13 + i * 0.08)
		tw.tween_callback(dark.set.bind("emission_energy_multiplier", 0.0))

static func _glow_surfaces(mesh_instance: MeshInstance3D, exposed: bool) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var existing := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if existing and existing.has_meta("rimebelly_toad_glow"):
			existing.emission_energy_multiplier = 2.6 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_cyan" in String(base.resource_name):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("rimebelly_toad_glow", true)
		dup.emission_enabled = true
		dup.emission = Color(0.45, 0.88, 1.0)
		dup.emission_energy_multiplier = 2.6 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)
