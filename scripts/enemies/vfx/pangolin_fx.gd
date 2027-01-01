class_name PangolinFx
extends RefCounted
## Asset-phase VFX for the Glazeback Pangolin (data/enemy_types/pangolin.json, death_fx "pangolin").
## Static, allocation-light effects only: every burst is one_shot (<= 64 particles per emitter),
## lights are short-range and tween-faded, and nothing leaves a per-frame script running —
## effects free themselves through SceneTreeTimers and die with their tweens.
## `at`/`point` arguments are world-space; model arguments may be the enemy root or its model node.

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const JADE := Color(0.35, 0.95, 0.62)
const JADE_BRIGHT := Color(0.55, 1.0, 0.75)
const GOLD := Color(0.92, 0.74, 0.26)
const CELADON := Color(0.62, 0.78, 0.68)
const DUST := Color(0.72, 0.68, 0.58, 0.45)
const EYE_GLINT := Color(0.32, 0.85, 0.58)
const EYE_GLINT_ENERGY := 0.45
const UNDER_LIGHT_ENERGY := 0.85
const UNDER_LIGHT_RANGE := 2.8

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "PangolinDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	_burst(root, Vector3.ZERO, 34, 1.4, _dust_mat(0.8), _puff_mesh(DUST))
	_burst(root, Vector3(0, 0.1, 0), 24, 0.9, _spark_mat(4.5, JADE), _spark_mesh(JADE))
	var light := OmniLight3D.new()
	light.light_color = JADE_BRIGHT
	light.omni_range = 6.0
	light.light_energy = 2.4
	light.shadow_enabled = false
	root.add_child(light)
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.4).set_ease(Tween.EASE_OUT)
	_hurl_shards(root)
	_limp_tail(parent)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "PangolinTelegraph"
	model.add_child(root)
	var tail := model.find_child("tail", true, false) as Node3D
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var torso := model.find_child("torso", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx({"roll": "beast_growl", "sweep": "swing_light", "slam": "swing_heavy"}.get(attack, "beast_growl"), model.global_position)
	skill_state(model, "windup")
	match attack:
		"roll":
			_tuck_torso(root, torso, duration)
			_pulse_light(root, _part_local(model, weak_point, Vector3.ZERO), 2.8, GOLD, duration)
		"sweep":
			_cock_tail(root, tail, duration)
			_pulse_light(root, _part_local(model, tail, Vector3.ZERO), 2.4, JADE, duration)
		"slam":
			_raise_claws(root, model, duration)
			_pulse_light(root, _part_local(model, weak_point, Vector3(0, 0.15, 0)), 3.0, GOLD, duration)
	if tree:
		tree.create_timer(maxf(duration, 0.1)).timeout.connect(root.queue_free)
	return root

## State hook from WastelandEnemy: faint green eye glint only while charging (windup),
## green under-light only while it uses a skill (windup/attack/recover), all off otherwise.
static func skill_state(model: Node3D, state_name: String) -> void:
	if model == null or not is_instance_valid(model):
		return
	_set_eye_glint(model, state_name == "windup")
	_set_under_light(model, state_name in ["windup", "attack", "recover"])
	if state_name == "dead":
		weak_point_glow(model, false)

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
		light.position = Vector3.ZERO
		light.light_energy = 0.0
		light.visible = false
		part.add_child(light)
	var target := 2.4 if exposed else 0.0
	_fade_light(light, target, 0.25, exposed)
	for mesh_instance in _part_meshes(part):
		_glow_surfaces(mesh_instance, exposed)

static func hit_spark(parent: Node3D, point: Vector3, on_weak_point: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "PangolinHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := JADE_BRIGHT if on_weak_point else CELADON
	_burst(root, Vector3.ZERO, 32 if on_weak_point else 12, 0.45, _spark_mat(6.5 if on_weak_point else 3.5, tint), _spark_mesh(tint))
	if on_weak_point:
		_burst(root, Vector3(0, 0.05, 0), 10, 0.5, _dust_mat(0.5), _puff_mesh(DUST))
	var light := OmniLight3D.new()
	light.light_color = tint
	light.omni_range = 4.0 if on_weak_point else 2.0
	light.light_energy = 2.4 if on_weak_point else 1.2
	light.shadow_enabled = false
	root.add_child(light)
	var tree := root.get_tree()
	if tree:
		root.create_tween().tween_property(light, "light_energy", 0.0, 0.28).set_ease(Tween.EASE_OUT)
		tree.create_timer(FREE_SPARK).timeout.connect(root.queue_free)
	return root

# ---- helpers ----

static func _part_meshes(part: Node3D) -> Array:
	var out: Array = []
	if part is MeshInstance3D:
		out.append(part as MeshInstance3D)
	for node in part.find_children("*", "MeshInstance3D", true, false):
		out.append(node as MeshInstance3D)
	return out

static func _fade_light(light: OmniLight3D, target: float, duration: float, keep_visible: bool) -> void:
	if light == null:
		return
	var previous: Variant = null
	if light.has_meta("fade_tween"):
		previous = light.get_meta("fade_tween")
	if previous is Tween and (previous as Tween).is_valid():
		(previous as Tween).kill()
	if keep_visible or target > 0.0:
		light.visible = true
	if light.is_inside_tree():
		var tw := light.create_tween()
		tw.tween_property(light, "light_energy", target, duration).set_ease(Tween.EASE_OUT)
		if not keep_visible:
			tw.tween_callback(light.hide)
		light.set_meta("fade_tween", tw)
	else:
		light.light_energy = target
		if not keep_visible:
			light.visible = false

## Eye surfaces dressed by BeastSkin (or the raw eye_dark material before skinning).
static func _eye_entries(model: Node3D) -> Array:
	var out: Array = []
	if model == null:
		return out
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance == null or mesh_instance.mesh == null:
			continue
		for index in mesh_instance.mesh.get_surface_count():
			var over := mesh_instance.get_surface_override_material(index) as StandardMaterial3D
			if over != null and over.has_meta("beast_skin_slot") and str(over.get_meta("beast_skin_slot")) == "eye":
				out.append(over)
				continue
			var source := mesh_instance.mesh.surface_get_material(index) as StandardMaterial3D
			if source == null or not "eye" in source.resource_name.to_lower() or "eyes" in source.resource_name.to_lower():
				continue
			if over == null and not source.emission_enabled:
				over = source.duplicate() as StandardMaterial3D
				over.resource_name = "pangolin_eye_runtime"
				mesh_instance.set_surface_override_material(index, over)
				out.append(over)
	return out

static func _set_eye_glint(model: Node3D, on: bool) -> void:
	for mat in _eye_entries(model):
		var eye := mat as StandardMaterial3D
		if eye == null:
			continue
		eye.emission_enabled = on
		eye.emission = EYE_GLINT
		eye.emission_energy_multiplier = EYE_GLINT_ENERGY if on else 0.0

static func _set_under_light(model: Node3D, on: bool) -> void:
	var light := model.find_child("PangolinUnderLight", true, false) as OmniLight3D
	if light == null:
		if not on:
			return
		light = OmniLight3D.new()
		light.name = "PangolinUnderLight"
		light.light_color = JADE
		light.omni_range = UNDER_LIGHT_RANGE
		light.omni_attenuation = 1.6
		light.shadow_enabled = false
		light.light_energy = 0.0
		light.visible = false
		light.position = Vector3(0.0, 0.16, -0.42)
		model.add_child(light)
	_fade_light(light, UNDER_LIGHT_ENERGY if on else 0.0, 0.22, on)

static func _part_local(model: Node3D, part: Node3D, offset: Vector3) -> Vector3:
	if part:
		return model.to_local(part.global_position) + offset if model.is_inside_tree() else part.position + offset
	return Vector3(0, 0.5, 0)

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

static func _tuck_torso(root: Node3D, torso: Node3D, duration: float) -> void:
	if torso == null or not root.is_inside_tree():
		return
	var rest := torso.position
	var step := maxf(duration, 0.3) / 8.0
	var tw := root.create_tween()
	tw.tween_property(torso, "position", rest + Vector3(0, -0.05, 0), step * 2).set_trans(Tween.TRANS_SINE)
	for i in 5:
		var offset := Vector3(randf_range(-0.012, 0.012), randf_range(-0.012, 0.012), 0.0)
		tw.tween_property(torso, "position", rest + Vector3(0, -0.05, 0) + offset, step)
	tw.tween_property(torso, "position", rest, step)

static func _cock_tail(root: Node3D, tail: Node3D, duration: float) -> void:
	if tail == null or not root.is_inside_tree():
		return
	var rest := tail.rotation
	var half := maxf(duration, 0.3) / 2.0
	var tw := root.create_tween()
	tw.tween_property(tail, "rotation", Vector3(rest.x, rest.y, rest.z + 0.45), half).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_interval(maxf(duration, 0.3) - half)
	tw.tween_property(tail, "rotation", rest, 0.1)

static func _raise_claws(root: Node3D, model: Node3D, duration: float) -> void:
	if not root.is_inside_tree():
		return
	var half := maxf(duration, 0.3) / 2.0
	var side_list: Array[String] = []
	if model.find_child("arm_l", true, false) != null:
		side_list.append("arm_l")
		side_list.append("arm_r")
	else:
		side_list.append("thigh_l")
		side_list.append("thigh_r")
	for side in side_list:
		var leg := model.find_child(side, true, false) as Node3D
		if leg == null:
			continue
		var rest := leg.rotation
		var tw := root.create_tween()
		tw.tween_property(leg, "rotation", Vector3(rest.x + 0.5, rest.y, rest.z), half).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		tw.tween_interval(maxf(duration, 0.3) - half)
		tw.tween_property(leg, "rotation", rest, 0.12)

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

static func _dust_mat(rise: float) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 42.0
	m.initial_velocity_min = 0.9 * rise
	m.initial_velocity_max = 2.2 * rise
	m.gravity = Vector3(0, 0.6 * rise, 0)
	m.scale_min = 0.6
	m.scale_max = 1.4
	m.color = DUST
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
	mesh.radius = 0.06
	mesh.height = 0.12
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

static func _hurl_shards(root: Node3D) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 6:
		var shard := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3(rng.randf_range(0.05, 0.1), rng.randf_range(0.02, 0.04), rng.randf_range(0.05, 0.1))
		shard.mesh = mesh
		var mat := StandardMaterial3D.new()
		if i == 2:
			mat.albedo_color = GOLD
			mat.metallic = 0.8
			mat.roughness = 0.35
		else:
			mat.albedo_color = CELADON
			mat.roughness = 0.3
		shard.material_override = mat
		root.add_child(shard)
		var landing := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(0.1, 0.4), rng.randf_range(-1.0, 1.0))
		var spin := Vector3(rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0))
		var tw := root.create_tween()
		tw.tween_property(shard, "position", landing + Vector3(0, 0.6, 0), 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(shard, "rotation", spin, 0.8)
		tw.tween_property(shard, "position", landing, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_interval(0.6)
		tw.tween_property(mat, "albedo_color:a", 0.0, 0.4)

static func _limp_tail(parent: Node3D) -> void:
	var tail := parent.find_child("tail", true, false) as Node3D
	if tail == null or not tail.is_inside_tree():
		return
	var tw := tail.create_tween()
	tw.tween_interval(0.2)
	tw.tween_property(tail, "rotation:x", tail.rotation.x + 0.35, 0.9).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(tail, "position:y", tail.position.y - 0.06, 0.9)

static func _glow_surfaces(mesh_instance: MeshInstance3D, exposed: bool) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var existing := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if existing and existing.has_meta("pangolin_glow"):
			existing.emission_enabled = exposed
			existing.emission_energy_multiplier = 2.8 if exposed else 0.0
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_jade" in String(base.resource_name):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("pangolin_glow", true)
		dup.emission = JADE
		dup.emission_enabled = exposed
		dup.emission_energy_multiplier = 2.8 if exposed else 0.0
		mesh_instance.set_surface_override_material(si, dup)
