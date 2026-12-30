class_name SlagtuskFx
extends RefCounted
## Asset-phase VFX for the Slagtusk (data/enemy_types/slagtusk.json, death_fx "slagtusk").
## Static, allocation-light effects only: every burst is one_shot (<= 64 particles per emitter),
## lights are short-range and tween-faded, and nothing leaves a per-frame script running —
## effects free themselves through SceneTreeTimers and die with their tweens.
## `at`/`point` arguments are world-space; model arguments may be the enemy root or its model node.
## The boar fronts -Z in Godot (sculta +y forward). Part-local constants below come from
## enemy_slagtusk.sculta through the (x, z, -y) mapping: head pivots at model (0, 1.02, -0.95),
## weak_point at (0, 0.47, -1.32); the flat snout face is head-local (0, -0.04, -0.64),
## the tusk mid-lines head-local (±0.26, -0.04, -0.49), the forehoof ground model (±0.45, 0.01, -0.55).

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const EMBER := Color(1.0, 0.45, 0.10)
const MOLTEN := Color(1.0, 0.62, 0.22)
const DUST := Color(0.52, 0.47, 0.42, 0.45)
const HEAD_LOCAL := Vector3(0, 1.02, -0.95)
const SNOUT_LOCAL := Vector3(0, -0.04, -0.64)
const TUSK_LOCAL := Vector3(0.26, -0.04, -0.49)
const HOOF_GROUND := Vector3(0.45, 0.01, -0.55)
const SFX := {"molten_rush": "swing_heavy", "tusk_gore": "swing_light", "fault_stomp": "beast_growl"}

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "SlagtuskDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	# Anchor bursts on the real parts: embers at the throat gland, dust and shards
	# on the ground under the barrel.
	var core_at := Vector3(0, 0.5, -1.2)
	var base_at := Vector3(0, 0.05, 0)
	if root.is_inside_tree():
		var weak_point := parent.find_child("weak_point", true, false) as Node3D
		var torso := parent.find_child("torso", true, false) as Node3D
		if weak_point:
			core_at = root.to_local(weak_point.global_position)
		if torso:
			base_at = root.to_local(torso.global_position + Vector3(0, -0.70, 0))
	_burst(root, core_at, 40, 1.4, _spark_mat(5.5, EMBER), _spark_mesh(EMBER))
	_burst(root, base_at + Vector3(0, 0.4, 0), 30, 1.8, _dust_mat(1.1), _puff_mesh(DUST))
	_burst(root, core_at, 24, 0.9, _spark_mat(4.0, MOLTEN), _spark_mesh(MOLTEN))
	var light := OmniLight3D.new()
	light.light_color = EMBER
	light.omni_range = 6.0
	light.light_energy = 2.8
	light.shadow_enabled = false
	root.add_child(light)
	light.position = core_at
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.5).set_ease(Tween.EASE_OUT)
	_ground_ring(root, base_at, 2.2, EMBER, 1.2)
	_hurl_plates(root, base_at)
	_drop_head(parent, root)
	_sink_torso(parent)
	_flicker_embers_out(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "SlagtuskTelegraph"
	model.add_child(root)
	var head := model.find_child("head", true, false) as Node3D
	var torso := model.find_child("torso", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx(SFX.get(attack, "beast_growl"), model.global_position)
	match attack:
		"molten_rush":
			_charge_lane(root, 5.5, EMBER, duration)
			_lower_head(root, head, duration)
			_pulse_light(root, HEAD_LOCAL + SNOUT_LOCAL, 2.8, EMBER, duration)
			_tremble(root, torso, duration)
		"tusk_gore":
			_hook_head(root, head, duration)
			_pulse_light(root, HEAD_LOCAL + TUSK_LOCAL, 2.2, MOLTEN, duration)
			_burst(root, HEAD_LOCAL + TUSK_LOCAL, 12, 0.4, _spark_mat(2.5, EMBER), _spark_mesh(EMBER))
		"fault_stomp":
			_rear_up(root, torso, duration)
			_ground_ring(root, HOOF_GROUND, 3.2, Color(0.85, 0.55, 0.25), duration)
			_pulse_light(root, HOOF_GROUND + Vector3(0, 0.4, 0), 3.0, EMBER, duration)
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
		light.omni_range = 2.8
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
	root.name = "SlagtuskHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := MOLTEN if on_weak_point else Color(1.0, 0.72, 0.35)
	_burst(root, Vector3.ZERO, 36 if on_weak_point else 14, 0.45, _spark_mat(7.0 if on_weak_point else 4.0, tint), _spark_mesh(tint))
	_burst(root, Vector3.ZERO, 10 if on_weak_point else 0, 0.5, _dust_mat(0.6), _puff_mesh(DUST))
	var light := OmniLight3D.new()
	light.light_color = tint
	light.omni_range = 3.8 if on_weak_point else 2.2
	light.light_energy = 2.6 if on_weak_point else 1.4
	light.shadow_enabled = false
	root.add_child(light)
	var tree := root.get_tree()
	if tree:
		root.create_tween().tween_property(light, "light_energy", 0.0, 0.3).set_ease(Tween.EASE_OUT)
		tree.create_timer(FREE_SPARK).timeout.connect(root.queue_free)
	return root

# ---- helpers ----

static func _charge_lane(root: Node3D, length: float, tint: Color, duration: float) -> void:
	# A scorched lane stretching ahead of the charge: oval rim + translucent fill that
	# grows over the windup, both unshaded and shadow-free so they never fight the terrain.
	var rim := MeshInstance3D.new()
	rim.name = "ChargeLaneRim"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = 0.42
	rim_mesh.outer_radius = 0.5
	rim_mesh.rings = 24
	rim_mesh.ring_segments = 4
	var rim_mat := StandardMaterial3D.new()
	rim_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rim_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rim_mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.8)
	rim_mesh.material = rim_mat
	rim.mesh = rim_mesh
	rim.position = Vector3(0, 0.05, -length * 0.5)
	rim.scale = Vector3(1.0, 1.0, length * 0.85)
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(rim)
	var fill := MeshInstance3D.new()
	fill.name = "ChargeLaneFill"
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.45
	mesh.bottom_radius = 0.45
	mesh.height = 0.02
	mesh.radial_segments = 20
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.22)
	mesh.material = mat
	fill.mesh = mesh
	fill.position = Vector3(0, 0.02, -length * 0.5)
	fill.scale = Vector3(1.0, 1.0, length * 0.85)
	fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(fill)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := fill.create_tween()
	fill.scale = Vector3(0.25, 1.0, length * 0.2)
	tw.tween_property(fill, "scale", Vector3(1.0, 1.0, length * 0.85), span).set_ease(Tween.EASE_IN)
	var cycles := maxi(int(duration / 0.4), 1)
	var tw_rim := rim.create_tween()
	tw_rim.set_loops(cycles)
	tw_rim.tween_property(rim_mat, "albedo_color:a", 0.4, 0.2).set_ease(Tween.EASE_IN)
	tw_rim.tween_property(rim_mat, "albedo_color:a", 0.8, 0.2).set_ease(Tween.EASE_OUT)

static func _ground_ring(root: Node3D, pos: Vector3, radius: float, tint: Color, duration: float) -> void:
	var rim := MeshInstance3D.new()
	rim.name = "GroundRingRim"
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
	rim.scale = Vector3(0.15, 1.0, 0.15)
	root.add_child(rim)
	var fill := MeshInstance3D.new()
	fill.name = "GroundRingFill"
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius * 0.9
	mesh.bottom_radius = radius * 0.9
	mesh.height = 0.02
	mesh.radial_segments = 24
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.22)
	mesh.material = mat
	fill.mesh = mesh
	fill.position = pos
	fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fill.scale = Vector3(0.15, 1.0, 0.15)
	root.add_child(fill)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := fill.create_tween()
	tw.tween_property(fill, "scale", Vector3.ONE, span).set_ease(Tween.EASE_IN)
	var tw_rim := rim.create_tween()
	tw_rim.tween_property(rim, "scale", Vector3.ONE, span).set_ease(Tween.EASE_IN)
	var cycles := maxi(int(duration / 0.4), 1)
	var tw_pulse := rim.create_tween()
	tw_pulse.set_loops(cycles)
	tw_pulse.tween_property(rim_mat, "albedo_color:a", 0.45, 0.2).set_ease(Tween.EASE_IN)
	tw_pulse.tween_property(rim_mat, "albedo_color:a", 0.85, 0.2).set_ease(Tween.EASE_OUT)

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

static func _lower_head(root: Node3D, head: Node3D, duration: float) -> void:
	if head == null or not root.is_inside_tree():
		return
	var rest := head.rotation
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(head, "rotation", Vector3(rest.x - 0.30, rest.y, rest.z), span * 0.7).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_property(head, "rotation", Vector3(rest.x - 0.34, rest.y, rest.z), span * 0.3)
	tw.tween_property(head, "rotation", rest, 0.2)

static func _hook_head(root: Node3D, head: Node3D, duration: float) -> void:
	if head == null or not root.is_inside_tree():
		return
	var rest := head.rotation
	var half := maxf(duration, 0.3) / 5.0
	var tw := root.create_tween()
	for i in 2:
		var side := 0.12 if i == 0 else -0.10
		tw.tween_property(head, "rotation", Vector3(rest.x - 0.10, rest.y + side, rest.z), half).set_trans(Tween.TRANS_SINE)
		tw.tween_property(head, "rotation", rest, half).set_trans(Tween.TRANS_SINE)
	tw.tween_property(head, "rotation", Vector3(rest.x - 0.22, rest.y, rest.z), half).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(head, "rotation", rest, half).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _rear_up(root: Node3D, torso: Node3D, duration: float) -> void:
	if torso == null or not root.is_inside_tree():
		return
	var rest := torso.rotation
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(torso, "rotation", Vector3(rest.x + 0.20, rest.y, rest.z), span * 0.8).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_property(torso, "rotation", rest, span * 0.2).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _tremble(root: Node3D, torso: Node3D, duration: float) -> void:
	if torso == null or not root.is_inside_tree():
		return
	var rest := torso.position
	var step := maxf(duration, 0.3) / 10.0
	var amp := 0.010
	var tw := root.create_tween()
	for i in 9:
		var offset := Vector3(randf_range(-amp, amp), 0.0, randf_range(-amp, amp))
		tw.tween_property(torso, "position", rest + offset, step)
		amp += 0.003
	tw.tween_property(torso, "position", rest, step)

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
	m.spread = 70.0
	m.initial_velocity_min = speed * 0.6
	m.initial_velocity_max = speed
	m.gravity = Vector3(0, -9.0, 0)
	m.damping_min = 1.0
	m.damping_max = 2.5
	m.scale_min = 0.6
	m.scale_max = 1.0
	m.color = tint
	return m

static func _dust_mat(rise: float) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 55.0
	m.initial_velocity_min = 0.5 * rise
	m.initial_velocity_max = 1.6 * rise
	m.gravity = Vector3(0, 0.3 * rise, 0)
	m.scale_min = 0.8
	m.scale_max = 1.6
	m.color = DUST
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

static func _hurl_plates(root: Node3D, base_at: Vector3) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 13
	for i in 5:
		var shard := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(rng.randf_range(0.08, 0.16), rng.randf_range(0.03, 0.06), rng.randf_range(0.08, 0.14))
		shard.mesh = box
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.05, 0.045, 0.06)
		mat.metallic = 0.3
		mat.roughness = 0.15
		shard.material_override = mat
		root.add_child(shard)
		shard.position = base_at + Vector3(0, 0.6, 0)
		var landing := base_at + Vector3(rng.randf_range(-1.5, 1.5), rng.randf_range(0.03, 0.1), rng.randf_range(-1.5, 1.5))
		var spin := Vector3(rng.randf_range(-7.0, 7.0), rng.randf_range(-7.0, 7.0), rng.randf_range(-7.0, 7.0))
		var tw := root.create_tween()
		tw.tween_property(shard, "position", landing + Vector3(0, 0.7, 0), 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(shard, "rotation", spin, 0.8)
		tw.tween_property(shard, "position", landing, 0.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_interval(0.7)
		tw.tween_property(mat, "albedo_color:a", 0.0, 0.4)

static func _drop_head(parent: Node3D, root: Node3D) -> void:
	var head := parent.find_child("head", true, false) as Node3D
	if head == null or not head.is_inside_tree():
		return
	var tw := head.create_tween()
	tw.tween_interval(0.15)
	tw.tween_property(head, "rotation:x", head.rotation.x - 0.5, 0.8).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	tw.tween_interval(0.6)
	tw.tween_property(head, "rotation:x", head.rotation.x - 0.42, 0.4)

static func _sink_torso(parent: Node3D) -> void:
	var torso := parent.find_child("torso", true, false) as Node3D
	if torso == null or not torso.is_inside_tree():
		return
	var tw := torso.create_tween()
	tw.tween_interval(0.2)
	tw.tween_property(torso, "position:y", torso.position.y - 0.10, 1.2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

static func _flicker_embers_out(parent: Node3D, root: Node3D) -> void:
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = EMBER
	light.omni_range = 3.0
	light.light_energy = 2.2
	light.shadow_enabled = false
	weak_point.add_child(light)
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.1, 1.3).set_trans(Tween.TRANS_SINE)
	tw.tween_callback(light.queue_free)
	for part_name in ["head", "weak_point"]:
		var part := parent.find_child(part_name, true, false) as Node3D
		if part == null:
			continue
		for mesh_instance in part.find_children("*", "MeshInstance3D", true, false):
			_flicker_surfaces(mesh_instance as MeshInstance3D, root)

static func _flicker_surfaces(mesh_instance: MeshInstance3D, root: Node3D) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var base := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if base == null:
			base = mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_amber" in String(base.resource_name):
			continue
		var dark: StandardMaterial3D = base.duplicate()
		dark.emission_energy_multiplier = 0.0
		mesh_instance.set_surface_override_material(si, dark)
		var tw := root.create_tween()
		for i in 4:
			tw.tween_callback(dark.set.bind("emission_energy_multiplier", 2.8 if i % 2 == 0 else 0.0))
			tw.tween_interval(0.13 + i * 0.08)
		tw.tween_callback(dark.set.bind("emission_energy_multiplier", 0.0))

static func _glow_surfaces(mesh_instance: MeshInstance3D, exposed: bool) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var existing := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if existing and existing.has_meta("slagtusk_glow"):
			existing.emission_energy_multiplier = 2.8 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_amber" in String(base.resource_name):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("slagtusk_glow", true)
		dup.emission_enabled = true
		dup.emission = Color(1.0, 0.45, 0.10)
		dup.emission_energy_multiplier = 2.8 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)
