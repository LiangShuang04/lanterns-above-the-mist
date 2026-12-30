class_name HeronFx
extends RefCounted
## Asset-phase VFX for the Lantern-craw Heron (data/enemy_types/heron.json, death_fx "heron").
## Static, allocation-light effects only: every burst is one_shot (<= 64 particles per emitter),
## lights are short-range and tween-faded, and nothing leaves a per-frame script running —
## effects free themselves through SceneTreeTimers and die with their tweens.
## `at`/`point` arguments are world-space; model arguments may be the enemy root or its model node.
## Spirit-beast palette: gold spirit fire (GOLD), the crimson lantern sac (CRIMSON/MIST),
## ink-black plume scraps (INK).

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const GOLD := Color(1.0, 0.72, 0.22)
const CRIMSON_MOTE := Color(0.90, 0.30, 0.22)
const MIST := Color(0.62, 0.14, 0.16, 0.45)
const INK := Color(0.07, 0.07, 0.09)
const GUST := Color(0.78, 0.80, 0.84, 0.35)
## Attack names in data/enemy_types/heron.json: "spit", "stab", "gust".
const SFX_BY_ATTACK := {"spit": "beast_growl", "stab": "enemy_attack", "gust": "gust"}

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "HeronDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	_burst(root, Vector3.ZERO, 40, 1.4, _spark_mat(5.0, GOLD), _spark_mesh(GOLD))
	_burst(root, Vector3(0, 0.05, 0), 24, 1.6, _mist_mat(), _puff_mesh(MIST))
	var light := OmniLight3D.new()
	light.light_color = GOLD
	light.omni_range = 5.5
	light.light_energy = 2.6
	light.shadow_enabled = false
	root.add_child(light)
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.2).set_ease(Tween.EASE_OUT)
	_hurl_feathers(root)
	_sag_neck(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "HeronTelegraph"
	model.add_child(root)
	var tree := root.get_tree()
	if tree:
		Game.sfx(SFX_BY_ATTACK.get(attack, "enemy_alert"), model.global_position)
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var head := model.find_child("head", true, false) as Node3D
	var torso := model.find_child("torso", true, false) as Node3D
	match attack:
		"spit":
			_swell_sac(root, weak_point, duration)
			_pulse_light(root, _part_local(model, weak_point, Vector3.ZERO), 3.5, GOLD, duration)
			_motes(root, _part_local(model, weak_point, Vector3(0, -0.1, 0)))
		"stab":
			_coil_head(root, model, duration)
			_pulse_light(root, _part_local(model, head, Vector3(0, 0, -0.15)), 2.2, CRIMSON_MOTE, duration)
		"gust":
			_open_wings(root, model, duration)
			_gust_stream(root, _part_local(model, torso, Vector3(0, 0, -0.4)))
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
		light.light_color = GOLD
		light.omni_range = 3.6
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
	root.name = "HeronHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := GOLD if on_weak_point else Color(1.0, 0.85, 0.5)
	_burst(root, Vector3.ZERO, 36 if on_weak_point else 14, 0.45, _spark_mat(7.0 if on_weak_point else 4.0, tint), _spark_mesh(tint))
	if on_weak_point:
		_burst(root, Vector3.ZERO, 12, 0.5, _mist_mat(), _puff_mesh(MIST))
	var light := OmniLight3D.new()
	light.light_color = tint
	light.omni_range = 4.0 if on_weak_point else 2.2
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
	return Vector3(0, 0.9, 0.8)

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

static func _swell_sac(root: Node3D, weak_point: Node3D, duration: float) -> void:
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var grow := maxf(duration * 0.6, 0.15)
	var ease := maxf(duration * 0.4, 0.1)
	var tw := root.create_tween()
	tw.tween_property(weak_point, "scale", Vector3(1.25, 1.25, 1.25), grow).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_property(weak_point, "scale", Vector3.ONE, ease).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

static func _coil_head(root: Node3D, model: Node3D, duration: float) -> void:
	var head := model.find_child("head", true, false) as Node3D
	var neck := model.find_child("neck", true, false) as Node3D
	if head == null or not head.is_inside_tree():
		return
	var head_rest := head.rotation.x
	var neck_rest := neck.rotation.x if neck and neck.is_inside_tree() else head_rest
	var half := maxf(duration * 0.45, 0.1)
	var hold := maxf(duration - half * 2.0, 0.05)
	var tw := root.create_tween()
	if neck and neck.is_inside_tree():
		tw.tween_property(neck, "rotation:x", neck_rest + 0.22, half).set_trans(Tween.TRANS_SINE)
	tw.tween_property(head, "rotation:x", head_rest + 0.55, half).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_interval(hold)
	tw.tween_property(head, "rotation:x", head_rest, half).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	if neck and neck.is_inside_tree():
		tw.parallel().tween_property(neck, "rotation:x", neck_rest, half).set_trans(Tween.TRANS_SINE)

static func _open_wings(root: Node3D, model: Node3D, duration: float) -> void:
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

static func _motes(root: Node3D, pos: Vector3) -> void:
	var p := GPUParticles3D.new()
	p.name = "SacMotes"
	p.amount = 24
	p.lifetime = 0.9
	p.process_material = _mote_mat()
	p.draw_pass_1 = _spark_mesh(GOLD)
	p.position = pos
	root.add_child(p)
	p.emitting = true

static func _gust_stream(root: Node3D, pos: Vector3) -> void:
	var p := GPUParticles3D.new()
	p.name = "WingGust"
	p.amount = 30
	p.lifetime = 0.7
	p.process_material = _gust_mat()
	p.draw_pass_1 = _puff_mesh(GUST)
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

static func _mist_mat() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 34.0
	m.initial_velocity_min = 0.5
	m.initial_velocity_max = 1.4
	m.gravity = Vector3(0, 0.35, 0)
	m.scale_min = 0.5
	m.scale_max = 1.2
	m.color = MIST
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
	m.color = CRIMSON_MOTE
	return m

static func _gust_mat() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 0, -1)
	m.spread = 16.0
	m.initial_velocity_min = 3.0
	m.initial_velocity_max = 5.0
	m.gravity = Vector3(0, -0.2, 0)
	m.scale_min = 0.7
	m.scale_max = 1.6
	m.color = GUST
	return m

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

static func _puff_mesh(tint: Color) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 0.055
	mesh.height = 0.11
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

static func _hurl_feathers(root: Node3D) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 17
	for i in 6:
		var feather := MeshInstance3D.new()
		var quad := BoxMesh.new()
		quad.size = Vector3(rng.randf_range(0.07, 0.12), 0.006, rng.randf_range(0.03, 0.05))
		feather.mesh = quad
		var mat := StandardMaterial3D.new()
		mat.albedo_color = INK
		mat.roughness = 0.95
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		feather.material_override = mat
		root.add_child(feather)
		var landing := Vector3(rng.randf_range(-0.7, 0.7), rng.randf_range(0.05, 0.3), rng.randf_range(-0.7, 0.7))
		var spin := Vector3(rng.randf_range(-7.0, 7.0), rng.randf_range(-7.0, 7.0), rng.randf_range(-7.0, 7.0))
		var tw := root.create_tween()
		tw.tween_property(feather, "position", landing + Vector3(0, 0.6, 0), 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(feather, "rotation", spin, 1.0)
		tw.tween_property(feather, "position", landing, 0.55).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_interval(0.6)
		tw.tween_property(mat, "albedo_color:a", 0.0, 0.5)

static func _sag_neck(parent: Node3D, root: Node3D) -> void:
	var neck := parent.find_child("neck", true, false) as Node3D
	var head := parent.find_child("head", true, false) as Node3D
	if neck == null or not neck.is_inside_tree():
		return
	var neck_rest := neck.rotation.x
	var head_rest := head.rotation.x if head and head.is_inside_tree() else neck_rest
	var tw := root.create_tween()
	tw.tween_property(neck, "rotation:x", neck_rest - 0.5, 0.8).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if head and head.is_inside_tree():
		tw.parallel().tween_property(head, "rotation:x", head_rest - 0.6, 0.8).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

static func _glow_surfaces(mesh_instance: MeshInstance3D, exposed: bool) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var existing := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if existing and existing.has_meta("heron_glow"):
			existing.emission_energy_multiplier = 3.0 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null:
			continue
		var name_text := String(base.resource_name)
		if not ("emit_gold" in name_text or "sac" in name_text):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("heron_glow", true)
		dup.emission_enabled = true
		dup.emission = GOLD
		dup.emission_energy_multiplier = 3.0 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)