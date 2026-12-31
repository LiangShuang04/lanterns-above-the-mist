class_name MistseaRayFx
extends RefCounted
## Asset-phase VFX for the Mistsea Ray Sovereign (data/enemy_types/mistsea_ray.json, death_fx "mistsea_ray").
## Static, allocation-light effects only: every burst is one_shot (<= 64 particles per emitter),
## lights are short-range and tween-faded, and nothing leaves a per-frame script running —
## effects free themselves through SceneTreeTimers and die with their tweens.
## `at`/`point` arguments are world-space; model arguments may be the enemy root or its model node.
## The ray fronts -Z in Godot (sculta +y forward), so its whip tails trail behind it at +Z.
## Part-local constants below come from enemy_mistsea_ray.sculta (sculta (x, y, z) -> model (x, z, -y)):
## the storm pearl sits at weak_point-local (0, 0.07, 0); the four drowned lantern cores on the
## raised tails hang in model space at (±0.52, 1.69, 2.50) and (±0.80, 2.11, 3.35); two more
## lanterns hang at the wing tips (part of arm_l/arm_r); the right wingtip is arm_r-local
## (3.17, 0.31, 0.92); the lantern centroid between the raised tails is model (0, 1.9, 2.9).

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const VIOLET := Color(0.66, 0.45, 1.0)
const STORM := Color(0.82, 0.86, 1.0)
const GOLD := Color(1.0, 0.74, 0.28)
const MIST := Color(0.62, 0.74, 0.72, 0.45)
const STONE := Color(0.41, 0.47, 0.43)
const PEARL_LOCAL := Vector3(0, 0.07, 0)
const WINGTIP_LOCAL := Vector3(3.17, 0.31, 0.92)
const TAIL_CENTRE := Vector3(0, 1.9, 2.9)
const LANTERN_LOCALS: Array[Vector3] = [
	Vector3(-0.26, 1.04, 2.15), Vector3(0.26, 1.04, 2.15),
	Vector3(-0.26, 0.86, 2.90), Vector3(0.26, 0.86, 2.90),
]
const SFX := {"surge": "gust", "wing_slash": "swing_heavy", "tail_lash": "swing_light"}

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "MistseaRayDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	# Anchor the bursts on the real parts when they can be found: the storm burst on the
	# crown pearl, the gold burst and shards on the hanging lanterns, the mist over all of it.
	var pearl_at := Vector3(0, 1.97, -0.95)
	var tail := parent.find_child("tail", true, false) as Node3D
	if root.is_inside_tree():
		var weak_point := parent.find_child("weak_point", true, false) as Node3D
		if weak_point:
			pearl_at = root.to_local(weak_point.global_position + PEARL_LOCAL)
	_lantern_bursts(root, parent, tail)
	_burst(root, pearl_at, 40, 1.4, _spark_mat(6.0, VIOLET), _spark_mesh(VIOLET))
	_burst(root, pearl_at, 18, 0.9, _spark_mat(4.0, STORM), _spark_mesh(STORM))
	_burst(root, Vector3(0, 1.4, 0), 30, 1.8, _mist_mat(1.1), _puff_mesh(MIST))
	var light := OmniLight3D.new()
	light.light_color = VIOLET
	light.omni_range = 9.0
	light.light_energy = 3.2
	light.shadow_enabled = false
	root.add_child(light)
	light.position = pearl_at
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.6).set_ease(Tween.EASE_OUT)
	_death_ring(root, pearl_at)
	_hurl_lantern_shards(root, _lantern_centre(root, tail))
	_droop_wings(parent)
	_sag_tails(parent)
	_flicker_pearl_out(parent, root)
	_flicker_lanterns_out(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "MistseaRayTelegraph"
	model.add_child(root)
	var arm_r := model.find_child("arm_r", true, false) as Node3D
	var tail := model.find_child("tail", true, false) as Node3D
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx(SFX.get(attack, "beast_growl"), model.global_position)
	match attack:
		"surge":
			# Storm clouds whirl inside the lanterns while a widening ring marks the surge.
			_lantern_bursts(root, model, tail)
			_ground_ring(root, duration)
			_pulse_light(root, _pearl_local(weak_point), 4.2, VIOLET, duration)
			_pulse_light(root, TAIL_CENTRE, 3.4, GOLD, duration)
		"wing_slash":
			_rear_wing(root, arm_r, duration)
			_pulse_light(root, _arm_local(arm_r, WINGTIP_LOCAL), 2.8, GOLD, duration)
			_burst(root, _arm_local(arm_r, WINGTIP_LOCAL), 14, 0.5, _spark_mat(3.0, GOLD), _spark_mesh(GOLD))
		"tail_lash":
			_whip_tails(root, tail, duration)
			_ground_mark(root, Vector3(0, 0.12, 2.6), 2.2, GOLD, duration)
			_pulse_light(root, TAIL_CENTRE, 3.0, GOLD, duration)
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
		light.omni_range = 3.8
		light.shadow_enabled = false
		light.position = PEARL_LOCAL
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
	root.name = "MistseaRayHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := VIOLET if on_weak_point else Color(0.78, 0.86, 0.82)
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

static func _pearl_local(weak_point: Node3D) -> Vector3:
	if weak_point:
		return weak_point.position + PEARL_LOCAL
	return Vector3(0, 1.97, -0.95)

static func _arm_local(arm: Node3D, offset: Vector3) -> Vector3:
	if arm:
		return arm.position + offset
	return Vector3(3.5, 1.9, 0.6)

static func _lantern_centre(root: Node3D, tail: Node3D) -> Vector3:
	# Lantern centroid in death-root space: anchor on the real tail part when possible.
	if tail and root.is_inside_tree():
		return root.to_local(tail.global_position) + Vector3(0, -0.5, 1.2)
	return TAIL_CENTRE

static func _lantern_bursts(root: Node3D, parent: Node3D, tail: Node3D) -> void:
	# One small gold-whirl burst per drowned lantern: the clouds gathering inside them.
	# Tail-local lantern offsets: model (±0.52, 1.69, 2.50) / (±0.80, 2.11, 3.35) minus the
	# tail pivot at model (0, 1.5, 1.25).
	var tail_locals: Array[Vector3] = [
		Vector3(-0.52, 0.19, 1.25), Vector3(0.52, 0.19, 1.25),
		Vector3(-0.80, 0.61, 2.10), Vector3(0.80, 0.61, 2.10),
	]
	for lantern_local in tail_locals:
		var at := lantern_local
		if tail and root.is_inside_tree():
			at = root.to_local(tail.global_position + lantern_local)
		_burst(root, at, 10, 0.7, _swirl_mat(), _puff_mesh(Color(GOLD.r, GOLD.g, GOLD.b, 0.7)))
	# The two wing-tip lanterns hang from the arm parts (arm-local (±3.17, -0.33, 0.92)).
	for arm_name in ["arm_l", "arm_r"]:
		var arm := parent.find_child(arm_name, true, false) as Node3D
		if arm == null or not arm.is_inside_tree() or not root.is_inside_tree():
			continue
		var arm_at := root.to_local(arm.global_position + Vector3(3.17 * signf(arm.position.x), -0.33, 0.92))
		_burst(root, arm_at, 10, 0.7, _swirl_mat(), _puff_mesh(Color(GOLD.r, GOLD.g, GOLD.b, 0.7)))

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
	m.color = GOLD
	return m

static func _ground_ring(root: Node3D, duration: float) -> void:
	# Widening violet rim + translucent fill under the whole ray: reads as "the surge
	# grounds everything inside this ring". Unshaded, shadow-free, above the terrain.
	var radius := 5.0
	var rim := MeshInstance3D.new()
	rim.name = "SurgeRingRim"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = radius * 0.92
	rim_mesh.outer_radius = radius
	rim_mesh.rings = 32
	rim_mesh.ring_segments = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(VIOLET.r, VIOLET.g, VIOLET.b, 0.85)
	rim_mesh.material = mat
	rim.mesh = rim_mesh
	rim.position = Vector3(0, 0.12, 0)
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rim.scale = Vector3(0.25, 1.0, 0.25)
	root.add_child(rim)
	var disc := MeshInstance3D.new()
	disc.name = "SurgeRingFill"
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius * 0.9
	mesh.bottom_radius = radius * 0.9
	mesh.height = 0.02
	mesh.radial_segments = 24
	var fill := StandardMaterial3D.new()
	fill.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fill.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fill.albedo_color = Color(VIOLET.r, VIOLET.g, VIOLET.b, 0.16)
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
	# Bright rim ring + translucent fill that grows over the windup (the tail-lash circle).
	var rim := MeshInstance3D.new()
	rim.name = "LashMarkRim"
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
	disc.name = "LashMarkFill"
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

static func _rear_wing(root: Node3D, arm_r: Node3D, duration: float) -> void:
	# The near wing rears up until the bone tip gleams, then snaps back level for the arc.
	if arm_r == null or not root.is_inside_tree():
		return
	var rest := arm_r.rotation
	var half := maxf(duration, 0.3) / 5.0
	var tw := root.create_tween()
	tw.tween_property(arm_r, "rotation", Vector3(rest.x, rest.y, rest.z + 0.30), half * 2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_interval(half)
	tw.tween_property(arm_r, "rotation", Vector3(rest.x, rest.y, rest.z - 0.16), half).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(arm_r, "rotation", rest, half).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _whip_tails(root: Node3D, tail: Node3D, duration: float) -> void:
	# Both whip tails snap taut, the hanging lanterns swinging in a slow wide circle.
	if tail == null or not root.is_inside_tree():
		return
	var rest := tail.rotation
	var half := maxf(duration, 0.3) / 6.0
	var tw := root.create_tween()
	for i in 2:
		tw.tween_property(tail, "rotation", Vector3(rest.x, rest.y + 0.09, rest.z + 0.05), half).set_trans(Tween.TRANS_SINE)
		tw.tween_property(tail, "rotation", Vector3(rest.x, rest.y - 0.09, rest.z - 0.05), half).set_trans(Tween.TRANS_SINE)
	tw.tween_property(tail, "rotation", Vector3(rest.x, rest.y, rest.z + 0.12), half).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(tail, "rotation", rest, half).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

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
	# One last expanding ring of storm light rolling out through the mist.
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
	mat.albedo_color = Color(VIOLET.r, VIOLET.g, VIOLET.b, 0.6)
	mesh.material = mat
	ring.mesh = mesh
	ring.position = at + Vector3(0, -1.2, 0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.scale = Vector3(0.6, 0.2, 0.6)
	root.add_child(ring)
	if not root.is_inside_tree():
		return
	var tw := root.create_tween()
	tw.tween_property(ring, "scale", Vector3(9.0, 0.4, 9.0), 1.4).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, 1.4)

static func _hurl_lantern_shards(root: Node3D, base_at: Vector3) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 23
	for i in 5:
		var shard := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(rng.randf_range(0.06, 0.12), rng.randf_range(0.04, 0.08), rng.randf_range(0.06, 0.12))
		shard.mesh = box
		var mat := StandardMaterial3D.new()
		mat.albedo_color = STONE
		mat.roughness = 0.95
		shard.material_override = mat
		root.add_child(shard)
		shard.position = base_at + Vector3(0, 0.3, 0)
		var landing := base_at + Vector3(rng.randf_range(-1.8, 1.8), rng.randf_range(-0.5, 0.2), rng.randf_range(-1.8, 1.8))
		var spin := Vector3(rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0))
		var tw := root.create_tween()
		tw.tween_property(shard, "position", landing + Vector3(0, 0.5, 0), 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(shard, "rotation", spin, 0.8)
		tw.tween_property(shard, "position", landing, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_interval(0.8)
		tw.tween_property(mat, "albedo_color:a", 0.0, 0.4)

static func _droop_wings(parent: Node3D) -> void:
	for arm_name in ["arm_l", "arm_r"]:
		var arm := parent.find_child(arm_name, true, false) as Node3D
		if arm == null or not arm.is_inside_tree():
			continue
		var tw := arm.create_tween()
		tw.tween_interval(0.2)
		tw.tween_property(arm, "rotation:z", arm.rotation.z + (0.38 if arm_name == "arm_r" else -0.38), 1.2).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _sag_tails(parent: Node3D) -> void:
	var tail := parent.find_child("tail", true, false) as Node3D
	if tail == null or not tail.is_inside_tree():
		return
	var tw := tail.create_tween()
	tw.tween_interval(0.2)
	tw.tween_property(tail, "rotation:x", tail.rotation.x + 0.30, 1.1).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(tail, "position:y", tail.position.y - 0.25, 1.1)

static func _flicker_pearl_out(parent: Node3D, root: Node3D) -> void:
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = VIOLET
	light.omni_range = 3.4
	light.light_energy = 2.6
	light.shadow_enabled = false
	weak_point.add_child(light)
	light.position = PEARL_LOCAL
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.1, 1.3).set_trans(Tween.TRANS_SINE)
	tw.tween_callback(light.queue_free)
	for mesh_instance in weak_point.find_children("*", "MeshInstance3D", true, false):
		_flicker_surfaces(mesh_instance as MeshInstance3D, root, "emit_violet", 3.0)

static func _flicker_lanterns_out(parent: Node3D, root: Node3D) -> void:
	# Lanterns hang from the raised tails AND the wing tips, so flicker them all out.
	for part_name in ["tail", "arm_l", "arm_r"]:
		var part := parent.find_child(part_name, true, false) as Node3D
		if part == null or not part.is_inside_tree():
			continue
		for mesh_instance in part.find_children("*", "MeshInstance3D", true, false):
			_flicker_surfaces(mesh_instance as MeshInstance3D, root, "emit_gold", 2.6)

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
		if existing and existing.has_meta("mistsea_ray_glow"):
			existing.emission_energy_multiplier = 3.0 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_violet" in String(base.resource_name):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("mistsea_ray_glow", true)
		dup.emission_enabled = true
		dup.emission = Color(0.62, 0.42, 1.0)
		dup.emission_energy_multiplier = 3.0 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)
