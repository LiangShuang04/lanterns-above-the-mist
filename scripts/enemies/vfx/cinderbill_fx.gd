class_name CinderbillFx
extends RefCounted
## Asset-phase VFX for the Cinderbill (data/enemy_types/cinderbill.json, death_fx "cinderbill").
## Static, allocation-light effects only: every burst is one_shot (<= 64 particles per emitter),
## lights are short-range and tween-faded, and nothing leaves a per-frame script running —
## effects free themselves through SceneTreeTimers and die with their tweens.
## `at`/`point` arguments are world-space; model arguments may be the enemy root or its model node.
## The bird fronts -Z in Godot (sculta +y forward). Part-local constants below come from
## enemy_cinderbill.sculta: the weak_point pivots at model (0, 0.90, -0.24) with its crop coal
## hanging at weak_point-local (0, -0.10, 0); the beak tip is head-local (0, 0.02, -0.26).
## Fire-spirit palette: banked embers (EMBER), deep crop coal (COAL), hot ash (ASH),
## gray plume scraps (PLUME), the pale lens glare (GLARE).

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const EMBER := Color(1.0, 0.42, 0.10)
const COAL := Color(0.88, 0.22, 0.08)
const ASH := Color(0.62, 0.60, 0.57, 0.40)
const PLUME := Color(0.20, 0.19, 0.18)
const GLARE := Color(1.0, 0.80, 0.45)
const COAL_LOCAL := Vector3(0, -0.10, 0)
const BEAK_LOCAL := Vector3(0, 0.02, -0.26)
const FALL_LOCAL := Vector3(0, 0.12, -2.6)
## Attack names in data/enemy_types/cinderbill.json: "dive", "rake", "gust".
const SFX_BY_ATTACK := {"dive": "beast_growl", "rake": "enemy_attack", "gust": "gust"}

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "CinderbillDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	# Anchor the bursts on the real parts when they can be found: the coal burst on the
	# hanging crop coal, the ash and feathers on the ground under the body.
	var coal_at := COAL_LOCAL
	var body_at := Vector3(0, -0.9, 0.2)
	if root.is_inside_tree():
		var weak_point := parent.find_child("weak_point", true, false) as Node3D
		var torso := parent.find_child("torso", true, false) as Node3D
		if weak_point:
			coal_at = root.to_local(weak_point.global_position + COAL_LOCAL)
		if torso:
			body_at = root.to_local(torso.global_position + Vector3(0, -0.9, 0.2))
	_burst(root, coal_at, 40, 1.3, _spark_mat(5.0, EMBER), _spark_mesh(EMBER))
	_burst(root, coal_at, 24, 0.9, _spark_mat(4.0, COAL), _spark_mesh(COAL))
	_burst(root, body_at + Vector3(0, 0.4, 0), 26, 1.8, _ash_mat(1.0), _puff_mesh(ASH))
	var light := OmniLight3D.new()
	light.light_color = EMBER
	light.omni_range = 5.5
	light.light_energy = 2.4
	light.shadow_enabled = false
	root.add_child(light)
	light.position = coal_at
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.2).set_ease(Tween.EASE_OUT)
	_last_ember(root, body_at)
	_hurl_feathers(root, body_at)
	_sag_wings(parent)
	_droop_head(parent, root)
	_flicker_coal_out(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "CinderbillTelegraph"
	model.add_child(root)
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var head := model.find_child("head", true, false) as Node3D
	var neck := model.find_child("neck", true, false) as Node3D
	var torso := model.find_child("torso", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx(SFX_BY_ATTACK.get(attack, "enemy_alert"), model.global_position)
	match attack:
		"dive":
			_ground_mark(root, FALL_LOCAL, 1.7, EMBER, duration)
			_crack_wings(root, model, duration)
			_level_neck(root, neck, head, duration)
			_flare_coal(root, weak_point, duration)
			_ember_streak(root, _part_local(model, torso, Vector3(0, -0.1, -0.3)))
			_motes(root, _part_local(model, torso, Vector3(0, 0.3, 0.1)))
		"rake":
			_rear_head(root, head, duration)
			_pulse_light(root, _part_local(model, head, BEAK_LOCAL), 2.2, COAL, duration)
			_burst(root, _part_local(model, head, BEAK_LOCAL), 10, 0.35, _spark_mat(2.0, GLARE), _spark_mesh(GLARE))
		"gust":
			_snap_wings(root, model, duration)
			_ash_stream(root, _part_local(model, torso, Vector3(0, -0.1, -0.5)))
		_:
			pass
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
		light.light_color = EMBER
		light.omni_range = 3.4
		light.shadow_enabled = false
		light.position = COAL_LOCAL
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
	root.name = "CinderbillHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := COAL if on_weak_point else GLARE
	_burst(root, Vector3.ZERO, 36 if on_weak_point else 14, 0.45, _spark_mat(7.0 if on_weak_point else 4.5, tint), _spark_mesh(tint))
	if on_weak_point:
		_burst(root, Vector3.ZERO, 14, 0.5, _ash_mat(0.8), _puff_mesh(ASH))
	var light := OmniLight3D.new()
	light.light_color = EMBER if on_weak_point else GLARE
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

static func _part_local(model: Node3D, part: Node3D, offset: Vector3) -> Vector3:
	if part:
		return model.to_local(part.global_position) + offset if model.is_inside_tree() else part.position + offset
	return Vector3(0, 0.9, -0.2)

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
	tw.tween_property(light, "light_energy", 1.8, 0.15).set_ease(Tween.EASE_IN)
	tw.tween_property(light, "light_energy", 0.4, 0.15).set_ease(Tween.EASE_OUT)

static func _flare_coal(root: Node3D, weak_point: Node3D, duration: float) -> void:
	# The dive's tell: the hanging crop coal swells and its light ramps as it rekindles.
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var grow := maxf(duration * 0.6, 0.15)
	var ease := maxf(duration * 0.4, 0.1)
	var tw := root.create_tween()
	tw.tween_property(weak_point, "scale", Vector3(1.3, 1.3, 1.3), grow).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_property(weak_point, "scale", Vector3.ONE, ease).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	var light := OmniLight3D.new()
	light.light_color = COAL
	light.omni_range = 3.2
	light.light_energy = 0.3
	light.shadow_enabled = false
	root.add_child(light)
	light.position = weak_point.position + COAL_LOCAL
	var span := maxf(duration, 0.2)
	var tw_l := root.create_tween()
	tw_l.tween_property(light, "light_energy", 2.2, span).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw_l.tween_property(light, "light_energy", 0.3, maxf(span * 0.4, 0.1))

static func _ground_mark(root: Node3D, pos: Vector3, radius: float, tint: Color, duration: float) -> void:
	# Bright rim ring + translucent fill that grows over the windup: reads as "the stoop
	# lands here, in this long". Both unshaded, shadow-free, and offset above the ground.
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

static func _crack_wings(root: Node3D, model: Node3D, duration: float) -> void:
	var arm_r := model.find_child("arm_r", true, false) as Node3D
	var arm_l := model.find_child("arm_l", true, false) as Node3D
	if arm_r == null or not arm_r.is_inside_tree():
		return
	var rr := arm_r.rotation.z
	var lr := arm_l.rotation.z if arm_l and arm_l.is_inside_tree() else rr
	var span := maxf(duration, 0.2)
	var tw := root.create_tween()
	tw.tween_property(arm_r, "rotation:z", rr + 0.45, span * 0.6).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	if arm_l and arm_l.is_inside_tree():
		tw.parallel().tween_property(arm_l, "rotation:z", lr - 0.45, span * 0.6).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_interval(maxf(span * 0.2, 0.05))
	tw.tween_property(arm_r, "rotation:z", rr, span * 0.3).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	if arm_l and arm_l.is_inside_tree():
		tw.parallel().tween_property(arm_l, "rotation:z", lr, span * 0.3).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)

static func _level_neck(root: Node3D, neck: Node3D, head: Node3D, duration: float) -> void:
	if neck == null or not neck.is_inside_tree():
		return
	var neck_rest := neck.rotation.x
	var head_rest := head.rotation.x if head and head.is_inside_tree() else neck_rest
	var span := maxf(duration, 0.2)
	var tw := root.create_tween()
	tw.tween_property(neck, "rotation:x", neck_rest - 0.18, span * 0.6).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	if head and head.is_inside_tree():
		tw.parallel().tween_property(head, "rotation:x", head_rest - 0.25, span * 0.6).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_interval(maxf(span * 0.2, 0.05))
	tw.tween_property(neck, "rotation:x", neck_rest, span * 0.3).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	if head and head.is_inside_tree():
		tw.parallel().tween_property(head, "rotation:x", head_rest, span * 0.3).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

static func _rear_head(root: Node3D, head: Node3D, duration: float) -> void:
	if head == null or not head.is_inside_tree():
		return
	var rest := head.rotation.x
	var half := maxf(duration * 0.4, 0.1)
	var hold := maxf(duration - half * 2.0, 0.05)
	var tw := root.create_tween()
	tw.tween_property(head, "rotation:x", rest + 0.45, half).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_interval(hold)
	tw.tween_property(head, "rotation:x", rest - 0.30, half * 0.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(head, "rotation:x", rest, maxf(half * 0.5, 0.05)).set_trans(Tween.TRANS_SINE)

static func _snap_wings(root: Node3D, model: Node3D, duration: float) -> void:
	var arm_r := model.find_child("arm_r", true, false) as Node3D
	var arm_l := model.find_child("arm_l", true, false) as Node3D
	if arm_r == null or not arm_r.is_inside_tree():
		return
	var rr := arm_r.rotation.z
	var lr := arm_l.rotation.z if arm_l and arm_l.is_inside_tree() else rr
	var half := maxf(duration * 0.45, 0.1)
	var hold := maxf(duration - half * 2.0, 0.05)
	var tw := root.create_tween()
	tw.tween_property(arm_r, "rotation:z", rr + 0.55, half).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	if arm_l and arm_l.is_inside_tree():
		tw.parallel().tween_property(arm_l, "rotation:z", lr - 0.55, half).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_interval(hold)
	tw.tween_property(arm_r, "rotation:z", rr, half).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	if arm_l and arm_l.is_inside_tree():
		tw.parallel().tween_property(arm_l, "rotation:z", lr, half).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)

static func _ember_streak(root: Node3D, pos: Vector3) -> void:
	var p := GPUParticles3D.new()
	p.name = "DiveStreak"
	p.amount = 24
	p.lifetime = 0.7
	p.process_material = _streak_mat()
	p.draw_pass_1 = _spark_mesh(EMBER)
	p.position = pos
	root.add_child(p)
	p.emitting = true

static func _ash_stream(root: Node3D, pos: Vector3) -> void:
	var p := GPUParticles3D.new()
	p.name = "WingAsh"
	p.amount = 30
	p.lifetime = 0.7
	p.process_material = _ash_stream_mat()
	p.draw_pass_1 = _puff_mesh(ASH)
	p.position = pos
	root.add_child(p)
	p.emitting = true

static func _motes(root: Node3D, pos: Vector3) -> void:
	var p := GPUParticles3D.new()
	p.name = "MantleMotes"
	p.amount = 16
	p.lifetime = 0.9
	p.process_material = _mote_mat()
	p.draw_pass_1 = _spark_mesh(EMBER)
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

static func _streak_mat() -> ParticleProcessMaterial:
	# Embers torn forward along the dive line (the model fronts -Z).
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 0, -1)
	m.spread = 12.0
	m.initial_velocity_min = 4.0
	m.initial_velocity_max = 7.0
	m.gravity = Vector3(0, -2.5, 0)
	m.damping_min = 1.0
	m.damping_max = 2.0
	m.scale_min = 0.6
	m.scale_max = 1.2
	m.color = EMBER
	return m

static func _ash_mat(rise: float) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 42.0
	m.initial_velocity_min = 0.5 * rise
	m.initial_velocity_max = 1.6 * rise
	m.gravity = Vector3(0, 0.4 * rise, 0)
	m.scale_min = 0.6
	m.scale_max = 1.4
	m.color = ASH
	return m

static func _ash_stream_mat() -> ParticleProcessMaterial:
	# Hot ash hurled forward by the wing snap.
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 0, -1)
	m.spread = 18.0
	m.initial_velocity_min = 3.0
	m.initial_velocity_max = 5.5
	m.gravity = Vector3(0, -0.4, 0)
	m.scale_min = 0.7
	m.scale_max = 1.6
	m.color = ASH
	return m

static func _mote_mat() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 42.0
	m.initial_velocity_min = 0.3
	m.initial_velocity_max = 0.9
	m.gravity = Vector3(0, 0.4, 0)
	m.scale_min = 0.5
	m.scale_max = 1.0
	m.color = EMBER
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
	mesh.radius = 0.013
	mesh.height = 0.026
	mesh.radial_segments = 4
	mesh.rings = 2
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = tint.lightened(0.3)
	mesh.material = mat
	return mesh

static func _last_ember(root: Node3D, body_at: Vector3) -> void:
	# The crop coal's last flare: an expanding ember ring that dies with the light.
	var ring := MeshInstance3D.new()
	ring.name = "DeathEmberRing"
	var mesh := TorusMesh.new()
	mesh.inner_radius = 0.30
	mesh.outer_radius = 0.36
	mesh.rings = 24
	mesh.ring_segments = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(COAL.r, COAL.g, COAL.b, 0.6)
	mesh.material = mat
	ring.mesh = mesh
	ring.position = body_at + Vector3(0, 0.25, 0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.scale = Vector3(0.5, 0.2, 0.5)
	root.add_child(ring)
	if not root.is_inside_tree():
		return
	var tw := root.create_tween()
	tw.tween_property(ring, "scale", Vector3(4.0, 0.4, 4.0), 1.1).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, 1.1)

static func _hurl_feathers(root: Node3D, body_at: Vector3) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for i in 6:
		var feather := MeshInstance3D.new()
		var quad := BoxMesh.new()
		quad.size = Vector3(rng.randf_range(0.07, 0.12), 0.006, rng.randf_range(0.03, 0.05))
		feather.mesh = quad
		var mat := StandardMaterial3D.new()
		mat.albedo_color = PLUME
		mat.roughness = 0.95
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		feather.material_override = mat
		root.add_child(feather)
		feather.position = body_at + Vector3(0, 0.6, 0)
		var landing := body_at + Vector3(rng.randf_range(-0.7, 0.7), rng.randf_range(0.05, 0.3), rng.randf_range(-0.7, 0.7))
		var spin := Vector3(rng.randf_range(-7.0, 7.0), rng.randf_range(-7.0, 7.0), rng.randf_range(-7.0, 7.0))
		var tw := root.create_tween()
		tw.tween_property(feather, "position", landing + Vector3(0, 0.6, 0), 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(feather, "rotation", spin, 1.0)
		tw.tween_property(feather, "position", landing, 0.55).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_interval(0.6)
		tw.tween_property(mat, "albedo_color:a", 0.0, 0.5)

static func _sag_wings(parent: Node3D) -> void:
	# The wings point along +/-x, so a symmetric droop is a z rotation: r falls with -z,
	# l falls with +z, both tips sag toward the ground like a slumped dead bird.
	var arm_r := parent.find_child("arm_r", true, false) as Node3D
	var arm_l := parent.find_child("arm_l", true, false) as Node3D
	if arm_r and arm_r.is_inside_tree():
		var tw := arm_r.create_tween()
		tw.tween_interval(0.2)
		tw.tween_property(arm_r, "rotation:z", arm_r.rotation.z - 0.30, 1.1).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	if arm_l and arm_l.is_inside_tree():
		var tw := arm_l.create_tween()
		tw.tween_interval(0.2)
		tw.tween_property(arm_l, "rotation:z", arm_l.rotation.z + 0.30, 1.1).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _droop_head(parent: Node3D, root: Node3D) -> void:
	var neck := parent.find_child("neck", true, false) as Node3D
	var head := parent.find_child("head", true, false) as Node3D
	if neck == null or not neck.is_inside_tree():
		return
	var neck_rest := neck.rotation.x
	var head_rest := head.rotation.x if head and head.is_inside_tree() else neck_rest
	var tw := root.create_tween()
	tw.tween_property(neck, "rotation:x", neck_rest + 0.5, 0.8).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if head and head.is_inside_tree():
		tw.parallel().tween_property(head, "rotation:x", head_rest + 0.6, 0.8).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

static func _flicker_coal_out(parent: Node3D, root: Node3D) -> void:
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = COAL
	light.omni_range = 3.0
	light.light_energy = 2.4
	light.shadow_enabled = false
	weak_point.add_child(light)
	light.position = COAL_LOCAL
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
		if base == null or not "emit_ember" in String(base.resource_name):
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
		if existing and existing.has_meta("cinderbill_glow"):
			existing.emission_energy_multiplier = 3.0 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null:
			continue
		var name_text := String(base.resource_name)
		if not "emit_ember" in name_text:
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("cinderbill_glow", true)
		dup.emission_enabled = true
		dup.emission = EMBER
		dup.emission_energy_multiplier = 3.0 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)
