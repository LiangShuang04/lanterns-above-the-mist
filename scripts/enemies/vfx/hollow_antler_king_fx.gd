class_name HollowAntlerKingFx
extends RefCounted
## Asset-phase VFX for the Hollow-Antler King (data/enemy_types/hollow_antler_king.json,
## death_fx "hollow_antler_king"). Static, allocation-light effects only: every burst is
## one_shot (<= 64 particles per emitter), lights are short-range and tween-faded, and
## nothing leaves a per-frame script running — effects free themselves through SceneTreeTimers
## and die with their tweens. `at`/`point` arguments are world-space; model arguments may be
## the enemy root or its model node.
## The king fronts -Z in Godot (sculta +y forward), so its antler crowns sweep up over -Z.
## Part-local constants below come from enemy_hollow_antler_king.sculta (sculta (x, y, z)
## -> model (x, z, -y)): the Hollow Moon pearl sits at weak_point-local (0, 0, 0); the two
## antler crown bends (where the biggest tines root) are in head part space at (±0.72, 0.78,
## 0.12); the muzzle breath glow is head part space (0, -0.08, -0.84). Anchors use
## part.to_global(...) so they stay correct even after enemy.gd reparents head under neck
## and weak_point under neck.

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const ICE := Color(0.62, 0.90, 1.0)
const MOON := Color(0.80, 0.94, 1.0)
const PALE := Color(0.78, 0.86, 0.88)
const MIST := Color(0.62, 0.76, 0.80, 0.45)
const JADE := Color(0.55, 0.72, 0.78)
const CROWN_LOCALS: Array[Vector3] = [Vector3(-0.72, 0.78, 0.12), Vector3(0.72, 0.78, 0.12)]
const MUZZLE_LOCAL := Vector3(0, -0.08, -0.84)
const BODY_BASE := Vector3(0, 1.0, 0.05)
const SFX := {"eclipse_burst": "gust", "crown_gore": "swing_heavy", "frost_gale": "gust"}

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "HollowAntlerKingDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	# Anchor the bursts on the real parts when they can be found: the ice burst on the
	# Hollow Moon, the mist over the hovering body, the ring on the ground below.
	var moon_at := Vector3(0, 3.36, -1.24)
	var base_at := BODY_BASE
	if root.is_inside_tree():
		var weak_point := parent.find_child("weak_point", true, false) as Node3D
		var torso := parent.find_child("torso", true, false) as Node3D
		if weak_point:
			moon_at = root.to_local(weak_point.global_position)
		if torso:
			base_at = root.to_local(torso.global_position) + Vector3(0, -0.85, 0.05)
	_burst(root, moon_at, 40, 1.4, _spark_mat(6.0, ICE), _spark_mesh(ICE))
	_burst(root, moon_at, 18, 0.9, _spark_mat(4.0, MOON), _spark_mesh(MOON))
	_burst(root, base_at + Vector3(0, 0.4, 0), 30, 1.8, _mist_mat(1.1), _puff_mesh(MIST))
	var light := OmniLight3D.new()
	light.light_color = ICE
	light.omni_range = 9.0
	light.light_energy = 3.2
	light.shadow_enabled = false
	root.add_child(light)
	light.position = moon_at
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.6).set_ease(Tween.EASE_OUT)
	_death_ring(root, base_at)
	_hurl_ice_shards(root, moon_at)
	_droop_head(parent)
	_sag_tail(parent)
	_flicker_moon_out(parent, root)
	_flicker_gates_out(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "HollowAntlerKingTelegraph"
	model.add_child(root)
	var head := model.find_child("head", true, false) as Node3D
	var neck := model.find_child("neck", true, false) as Node3D
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx(SFX.get(attack, "beast_growl"), model.global_position)
	match attack:
		"eclipse_burst":
			# The antler seams blaze, swallow their light and dim the glade; the widening
			# frost ring marks how far the eclipse will freeze.
			_crown_bursts(root, model)
			_ground_ring(root, duration, 6.5)
			_pulse_light(root, _moon_local(weak_point), 4.2, ICE, duration)
			for crown_local in CROWN_LOCALS:
				_pulse_light(root, _head_offset(root, model, crown_local), 2.6, MOON, duration)
		"crown_gore":
			# The crown drops low, beam tips aimed forward, then the charge.
			_dip_crown(root, head, duration)
			_ground_mark(root, Vector3(0, 0.12, -3.2), 1.7, ICE, duration)
			_pulse_light(root, _moon_local(weak_point), 3.0, ICE, duration)
			for crown_local in CROWN_LOCALS:
				_burst(root, _head_offset(root, model, crown_local), 8, 0.5, _spark_mat(2.0, MOON), _spark_mesh(MOON))
		"frost_gale":
			# The neck rears, mist pours into the hollows, then a freezing gale fans out.
			_rear_neck(root, neck, duration)
			_ground_mark(root, Vector3(0, 0.12, -2.8), 2.6, PALE, duration)
			_breath_mist(root, model)
			_pulse_light(root, _head_offset(root, model, MUZZLE_LOCAL), 2.8, MOON, duration)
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
		light.light_color = ICE
		light.omni_range = 3.8
		light.shadow_enabled = false
		light.position = Vector3.ZERO
		part.add_child(light)
	var target := 2.8 if exposed else 0.5
	light.visible = true
	if light.is_inside_tree():
		light.create_tween().tween_property(light, "light_energy", target, 0.25)
	else:
		light.light_energy = target
	for mesh_instance in part.find_children("*", "MeshInstance3D", true, false):
		_glow_surfaces(mesh_instance as MeshInstance3D, exposed)

static func hit_spark(parent: Node3D, point: Vector3, on_weak_point: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "HollowAntlerKingHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := ICE if on_weak_point else PALE
	_burst(root, Vector3.ZERO, 36 if on_weak_point else 14, 0.45, _spark_mat(7.0 if on_weak_point else 4.5, tint), _spark_mesh(tint))
	var light := OmniLight3D.new()
	light.light_color = tint
	light.omni_range = 4.4 if on_weak_point else 2.4
	light.light_energy = 2.8 if on_weak_point else 1.5
	light.shadow_enabled = false
	root.add_child(light)
	var tree := root.get_tree()
	if tree:
		root.create_tween().tween_property(light, "light_energy", 0.0, 0.3).set_ease(Tween.EASE_OUT)
		tree.create_timer(FREE_SPARK).timeout.connect(root.queue_free)
	return root

# ---- helpers ----

static func _moon_local(weak_point: Node3D) -> Vector3:
	if weak_point:
		return weak_point.position
	return Vector3(0, 3.36, -1.24)

static func _head_offset(root: Node3D, model: Node3D, offset: Vector3) -> Vector3:
	# Part-space -> root-space through the live part transform, so the anchor stays on the
	# antlers both in the raw preview model and after enemy.gd reparents head under neck.
	if not root.is_inside_tree():
		return offset + Vector3(0, 2.96, -1.06)
	var head := model.find_child("head", true, false) as Node3D
	if head == null or not head.is_inside_tree():
		return offset + Vector3(0, 2.96, -1.06)
	return root.to_local(head.to_global(offset))

static func _crown_bursts(root: Node3D, model: Node3D) -> void:
	for crown_local in CROWN_LOCALS:
		_burst(root, _head_offset(root, model, crown_local), 12, 0.7, _swirl_mat(), _puff_mesh(Color(MOON.r, MOON.g, MOON.b, 0.7)))

static func _breath_mist(root: Node3D, model: Node3D) -> void:
	for i in 3:
		var at := _head_offset(root, model, MUZZLE_LOCAL + Vector3(0, 0.05 * i, -0.3 - 0.45 * i))
		_burst(root, at, 10, 0.9, _mist_mat(0.8), _puff_mesh(MIST))

static func _swirl_mat() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 180.0
	m.initial_velocity_min = 0.3
	m.initial_velocity_max = 0.9
	m.gravity = Vector3.ZERO
	m.orbit_velocity_min = 0.6
	m.orbit_velocity_max = 1.4
	m.scale_min = 0.5
	m.scale_max = 1.0
	m.color = MOON
	return m

static func _ground_ring(root: Node3D, duration: float, radius: float) -> void:
	# Widening ice rim + translucent fill under the whole king: reads as "the eclipse freezes
	# everything inside this ring". Unshaded, shadow-free, above the terrain.
	var rim := MeshInstance3D.new()
	rim.name = "EclipseRingRim"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = radius * 0.92
	rim_mesh.outer_radius = radius
	rim_mesh.rings = 32
	rim_mesh.ring_segments = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(ICE.r, ICE.g, ICE.b, 0.85)
	rim_mesh.material = mat
	rim.mesh = rim_mesh
	rim.position = Vector3(0, 0.12, 0)
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rim.scale = Vector3(0.25, 1.0, 0.25)
	root.add_child(rim)
	var disc := MeshInstance3D.new()
	disc.name = "EclipseRingFill"
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius * 0.9
	mesh.bottom_radius = radius * 0.9
	mesh.height = 0.02
	mesh.radial_segments = 24
	var fill := StandardMaterial3D.new()
	fill.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fill.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fill.albedo_color = Color(ICE.r, ICE.g, ICE.b, 0.16)
	mesh.material = fill
	disc.mesh = mesh
	disc.position = Vector3(0, 0.06, 0)
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	disc.scale = Vector3(0.1, 1.0, 0.1)
	root.add_child(disc)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(rim, "scale", Vector3.ONE, span).set_ease(Tween.EASE_IN)
	tw.parallel().tween_property(disc, "scale", Vector3.ONE, span).set_ease(Tween.EASE_IN)
	tw.parallel().tween_property(fill, "albedo_color:a", 0.3, span)
	var cycles := maxi(int(duration / 0.4), 1)
	var tw_rim := rim.create_tween()
	tw_rim.set_loops(cycles)
	tw_rim.tween_property(mat, "albedo_color:a", 0.55, 0.2).set_ease(Tween.EASE_IN)
	tw_rim.tween_property(mat, "albedo_color:a", 0.85, 0.2).set_ease(Tween.EASE_OUT)

static func _ground_mark(root: Node3D, pos: Vector3, radius: float, tint: Color, duration: float) -> void:
	# Bright rim ring + translucent fill that grows over the windup (the gore line / gale fan).
	var rim := MeshInstance3D.new()
	rim.name = "FrostMarkRim"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = radius * 0.92
	rim_mesh.outer_radius = radius
	rim_mesh.rings = 32
	rim_mesh.ring_segments = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.9)
	rim_mesh.material = mat
	rim.mesh = rim_mesh
	rim.position = pos + Vector3(0, 0.05, 0)
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(rim)
	var disc := MeshInstance3D.new()
	disc.name = "FrostMarkFill"
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius * 0.9
	mesh.bottom_radius = radius * 0.9
	mesh.height = 0.02
	mesh.radial_segments = 24
	var fill := StandardMaterial3D.new()
	fill.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fill.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fill.albedo_color = Color(tint.r, tint.g, tint.b, 0.3)
	mesh.material = fill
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
	tw_rim.tween_property(mat, "albedo_color:a", 0.6, 0.2).set_ease(Tween.EASE_IN)
	tw_rim.tween_property(mat, "albedo_color:a", 0.9, 0.2).set_ease(Tween.EASE_OUT)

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

static func _dip_crown(root: Node3D, head: Node3D, duration: float) -> void:
	# The crown drops low, moon-gates aimed forward, then snaps back up for the charge.
	if head == null or not root.is_inside_tree():
		return
	var rest := head.rotation
	var half := maxf(duration, 0.3) / 4.0
	var tw := root.create_tween()
	tw.tween_property(head, "rotation", Vector3(rest.x + 0.42, rest.y, rest.z), half * 2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_interval(half)
	tw.tween_property(head, "rotation", Vector3(rest.x - 0.14, rest.y, rest.z), half).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(head, "rotation", rest, half).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _rear_neck(root: Node3D, neck: Node3D, duration: float) -> void:
	# The neck rears up while the hollows fill with mist.
	if neck == null or not root.is_inside_tree():
		return
	var rest := neck.rotation
	var half := maxf(duration, 0.3) / 4.0
	var tw := root.create_tween()
	tw.tween_property(neck, "rotation", Vector3(rest.x - 0.30, rest.y, rest.z), half * 2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_interval(half)
	tw.tween_property(neck, "rotation", Vector3(rest.x + 0.10, rest.y, rest.z), half).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(neck, "rotation", rest, half).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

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
	m.scale_min = 0.8
	m.scale_max = 1.8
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

static func _death_ring(root: Node3D, at: Vector3) -> void:
	# One last expanding ring of frost light rolling out through the mist.
	var ring := MeshInstance3D.new()
	ring.name = "DeathRing"
	var mesh := TorusMesh.new()
	mesh.inner_radius = 0.86
	mesh.outer_radius = 1.0
	mesh.rings = 32
	mesh.ring_segments = 6
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(ICE.r, ICE.g, ICE.b, 0.6)
	mesh.material = mat
	ring.mesh = mesh
	ring.position = at + Vector3(0, -0.8, 0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.scale = Vector3(0.6, 0.2, 0.6)
	root.add_child(ring)
	if not root.is_inside_tree():
		return
	var tw := root.create_tween()
	tw.tween_property(ring, "scale", Vector3(9.0, 0.4, 9.0), 1.4).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, 1.4)

static func _hurl_ice_shards(root: Node3D, moon_at: Vector3) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 31
	for i in 5:
		var shard := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(rng.randf_range(0.06, 0.12), rng.randf_range(0.04, 0.08), rng.randf_range(0.06, 0.12))
		shard.mesh = box
		var mat := StandardMaterial3D.new()
		mat.albedo_color = JADE
		mat.roughness = 0.25
		shard.material_override = mat
		root.add_child(shard)
		shard.position = moon_at
		var landing := Vector3(rng.randf_range(-2.0, 2.0), rng.randf_range(-2.8, -1.8), rng.randf_range(-1.4, 1.4))
		var spin := Vector3(rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0))
		var tw := root.create_tween()
		tw.tween_property(shard, "position", landing + Vector3(0, 0.6, 0), 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(shard, "rotation", spin, 0.8)
		tw.tween_property(shard, "position", landing, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_interval(0.8)
		tw.tween_property(mat, "albedo_color:a", 0.0, 0.4)

static func _droop_head(parent: Node3D) -> void:
	var head := parent.find_child("head", true, false) as Node3D
	if head == null or not head.is_inside_tree():
		return
	var tw := head.create_tween()
	tw.tween_interval(0.2)
	tw.tween_property(head, "rotation:x", head.rotation.x + 0.38, 1.2).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _sag_tail(parent: Node3D) -> void:
	var tail := parent.find_child("tail", true, false) as Node3D
	if tail == null or not tail.is_inside_tree():
		return
	var tw := tail.create_tween()
	tw.tween_interval(0.2)
	tw.tween_property(tail, "rotation:x", tail.rotation.x + 0.30, 1.1).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(tail, "position:y", tail.position.y - 0.25, 1.1)

static func _flicker_moon_out(parent: Node3D, root: Node3D) -> void:
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = ICE
	light.omni_range = 3.4
	light.light_energy = 2.6
	light.shadow_enabled = false
	weak_point.add_child(light)
	light.position = Vector3.ZERO
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.1, 1.3).set_trans(Tween.TRANS_SINE)
	tw.tween_callback(light.queue_free)
	for mesh_instance in weak_point.find_children("*", "MeshInstance3D", true, false):
		_flicker_surfaces(mesh_instance as MeshInstance3D, root, "emit_ice", 3.0)

static func _flicker_gates_out(parent: Node3D, root: Node3D) -> void:
	# The antler seams, glowing hollows and breath glow live on the head: flicker them all out.
	var head := parent.find_child("head", true, false) as Node3D
	if head == null or not head.is_inside_tree():
		return
	for mesh_instance in head.find_children("*", "MeshInstance3D", true, false):
		_flicker_surfaces(mesh_instance as MeshInstance3D, root, "emit_ice", 2.6)

static func _flicker_surfaces(mesh_instance: MeshInstance3D, root: Node3D, glow_name: String, peak: float) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var base := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if base == null:
			base = mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not glow_name in String(base.resource_name):
			continue
		var dark: StandardMaterial3D = base.duplicate()
		dark.emission_energy_multiplier = 0.0
		mesh_instance.set_surface_override_material(si, dark)
		var tw := root.create_tween()
		for i in 4:
			tw.tween_callback(dark.set.bind("emission_energy_multiplier", peak if i % 2 == 0 else 0.0))
			tw.tween_interval(0.14 + i * 0.09)
		tw.tween_callback(dark.set.bind("emission_energy_multiplier", 0.0))

static func _glow_surfaces(mesh_instance: MeshInstance3D, exposed: bool) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var existing := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if existing and existing.has_meta("hollow_antler_king_glow"):
			existing.emission_energy_multiplier = 3.0 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_ice" in String(base.resource_name):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("hollow_antler_king_glow", true)
		dup.emission_enabled = true
		dup.emission = Color(0.45, 0.85, 1.0)
		dup.emission_energy_multiplier = 3.0 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)
