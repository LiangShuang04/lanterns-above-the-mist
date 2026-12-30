class_name TamperFx
extends RefCounted
## Asset-phase VFX for the Ballast Tamper (data/enemy_types/tamper.json, death_fx "tamper").
## Static, allocation-light effects only: every burst is one_shot (<= 64 particles per emitter),
## lights are short-range and tween-faded, and nothing leaves a per-frame script running —
## effects free themselves through SceneTreeTimers and die with their tweens.
## `at`/`point` arguments are world-space; model arguments may be the enemy root or its model node.

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const AMBER := Color(1.0, 0.58, 0.14)
const STEAM := Color(0.85, 0.62, 0.40, 0.5)
const CYAN := Color(0.25, 0.90, 1.0)
## Tamper-specific part-space constants: the eye sits at head-local (0, 0.36, 0.26)
## because the head part pivots at its base (0, 0.50, 1.14) in enemy_tamper.sculta.
const EYE_LOCAL := Vector3(0, 0.36, 0.26)

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "TamperDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	_burst(root, Vector3.ZERO, 40, 1.6, _steam_mat(1.0), _puff_mesh(STEAM))
	_burst(root, Vector3(0, 0.1, 0), 28, 0.9, _spark_mat(4.5, AMBER), _spark_mesh(AMBER))
	var light := OmniLight3D.new()
	light.light_color = AMBER
	light.omni_range = 6.0
	light.light_energy = 2.4
	light.shadow_enabled = false
	root.add_child(light)
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.4).set_ease(Tween.EASE_OUT)
	_hurl_chunks(root)
	_drop_tines(parent)
	_flicker_eye_out(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "TamperTelegraph"
	model.add_child(root)
	var tines := model.find_child("tines", true, false) as Node3D
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx({"tamp": "construct_whir", "sweep": "swing_heavy", "vent": "gust"}.get(attack, "construct_whir"), model.global_position)
	match attack:
		"tamp":
			_shake_tines(root, tines, duration)
			_pulse_light(root, _part_local(model, tines, Vector3(0, -0.2, 0)), 3.2, AMBER, duration)
		"sweep":
			_rock_tines(root, tines, duration)
			_pulse_light(root, _part_local(model, tines, Vector3.ZERO), 2.6, Color(0.9, 0.95, 1.0), duration)
		"vent":
			if weak_point:
				_steam(root, weak_point.position + Vector3(0, 0.25, 0))
			_pulse_light(root, _part_local(model, weak_point, Vector3(0, 0.1, 0)), 3.0, AMBER, duration)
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
		light.light_color = AMBER
		light.omni_range = 3.4
		light.shadow_enabled = false
		light.position = Vector3.ZERO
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
	root.name = "TamperHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := AMBER if on_weak_point else Color(1.0, 0.80, 0.45)
	_burst(root, Vector3.ZERO, 36 if on_weak_point else 14, 0.45, _spark_mat(7.0 if on_weak_point else 4.0, tint), _spark_mesh(tint))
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

static func _shake_tines(root: Node3D, tines: Node3D, duration: float) -> void:
	if tines == null or not root.is_inside_tree():
		return
	var rest := tines.position
	var step := maxf(duration, 0.3) / 10.0
	var amp := 0.014
	var tw := root.create_tween()
	for i in 9:
		var offset := Vector3(randf_range(-amp, amp), randf_range(-amp, amp), 0.0)
		tw.tween_property(tines, "position", rest + offset, step)
		amp += 0.004
	tw.tween_property(tines, "position", rest, step)

static func _rock_tines(root: Node3D, tines: Node3D, duration: float) -> void:
	if tines == null or not root.is_inside_tree():
		return
	var rest := tines.rotation
	var half := maxf(duration, 0.3) / 6.0
	var tw := root.create_tween()
	for i in 3:
		tw.tween_property(tines, "rotation", Vector3(rest.x, rest.y, rest.z + 0.10), half).set_trans(Tween.TRANS_SINE)
		tw.tween_property(tines, "rotation", Vector3(rest.x, rest.y, rest.z - 0.10), half).set_trans(Tween.TRANS_SINE)
	tw.tween_property(tines, "rotation", rest, half)

static func _steam(root: Node3D, pos: Vector3) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "VentSteam"
	p.amount = 24
	p.lifetime = 1.0
	p.process_material = _steam_mat(0.9)
	p.draw_pass_1 = _puff_mesh(Color(0.92, 0.90, 0.86, 0.4))
	p.position = pos
	root.add_child(p)
	p.emitting = true
	return p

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

static func _steam_mat(rise: float) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 32.0
	m.initial_velocity_min = 0.7 * rise
	m.initial_velocity_max = 1.8 * rise
	m.gravity = Vector3(0, 0.5 * rise, 0)
	m.scale_min = 0.5
	m.scale_max = 1.2
	m.color = STEAM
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

static func _hurl_chunks(root: Node3D) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for i in 5:
		var chunk := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3.ONE * rng.randf_range(0.05, 0.09)
		chunk.mesh = box
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.45, 0.30, 0.13)
		mat.roughness = 0.9
		chunk.material_override = mat
		root.add_child(chunk)
		var landing := Vector3(rng.randf_range(-0.9, 0.9), rng.randf_range(0.1, 0.4), rng.randf_range(-0.9, 0.9))
		var spin := Vector3(rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0))
		var tw := root.create_tween()
		tw.tween_property(chunk, "position", landing + Vector3(0, 0.5, 0), 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(chunk, "rotation", spin, 0.8)
		tw.tween_property(chunk, "position", landing, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_interval(0.7)
		tw.tween_property(mat, "albedo_color:a", 0.0, 0.4)

static func _drop_tines(parent: Node3D) -> void:
	var tines := parent.find_child("tines", true, false) as Node3D
	if tines == null or not tines.is_inside_tree():
		return
	var tw := tines.create_tween()
	tw.tween_interval(0.2)
	tw.tween_property(tines, "rotation:z", tines.rotation.z + 0.45, 0.9).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(tines, "position:y", tines.position.y - 0.08, 0.9)

static func _flicker_eye_out(parent: Node3D, root: Node3D) -> void:
	var head := parent.find_child("head", true, false) as Node3D
	if head == null or not head.is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = CYAN
	light.omni_range = 2.2
	light.light_energy = 1.6
	light.shadow_enabled = false
	head.add_child(light)
	light.position = EYE_LOCAL
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.1, 1.1).set_trans(Tween.TRANS_SINE)
	tw.tween_callback(light.queue_free)
	for mesh_instance in head.find_children("*", "MeshInstance3D", true, false):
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
			tw.tween_callback(dark.set.bind("emission_energy_multiplier", 2.8 if i % 2 == 0 else 0.0))
			tw.tween_interval(0.12 + i * 0.08)
		tw.tween_callback(dark.set.bind("emission_energy_multiplier", 0.0))

static func _glow_surfaces(mesh_instance: MeshInstance3D, exposed: bool) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var existing := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if existing and existing.has_meta("tamper_glow"):
			existing.emission_energy_multiplier = 2.8 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_amber" in String(base.resource_name):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("tamper_glow", true)
		dup.emission_enabled = true
		dup.emission = Color(1.0, 0.55, 0.10)
		dup.emission_energy_multiplier = 2.8 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)
