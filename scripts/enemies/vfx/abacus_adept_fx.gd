class_name AbacusAdeptFx
extends RefCounted
## Asset-phase VFX for the Abacus Adept (data/enemy_types/abacus_adept.json, death_fx
## "abacus_adept"). Static, allocation-light effects only: every burst is one_shot
## (<= 64 particles per emitter), lights are short-range and tween-faded, and nothing
## leaves a per-frame script running — effects free themselves through SceneTreeTimers
## and die with their tweens. `at`/`point` arguments are world-space; model arguments
## may be the enemy root or its model node.
## The adept fronts -Z in Godot (sculta +y forward). Part-space constants below come
## from enemy_abacus_adept.sculta: the violet master bead sits exactly at the
## weak_point pivot (model-local (0, 1.13, -0.315)), the right hand hangs at
## arm_r-local (0.033, -0.538, -0.008), the torso pivots at model-local (0, 1.03, 0),
## and the loose orbiting beads are a top-level part named "beads".

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const VIOLET := Color(0.60, 0.25, 1.0)
const AMBER := Color(0.95, 0.60, 0.15)
const GOLD := Color(0.98, 0.78, 0.32)
const MIST := Color(0.55, 0.78, 0.62, 0.4)
const CORE_LOCAL := Vector3.ZERO
const HAND_LOCAL := Vector3(0.033, -0.538, -0.008)
const TORSO_LOCAL := Vector3(0, 1.03, 0)
const SFX := {"bead_volley": "swing_light", "abacus_sweep": "swing_heavy", "debt_mark": "gust"}

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "AbacusAdeptDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	# Anchor on the real parts: the violet burst at the master bead, the mist and the
	# scattered counting-beads at the ground under the adept.
	var core_at := CORE_LOCAL
	var base_at := Vector3(0, -1.13, 0)
	if root.is_inside_tree():
		var weak_point := parent.find_child("weak_point", true, false) as Node3D
		var torso := parent.find_child("torso", true, false) as Node3D
		if weak_point:
			core_at = root.to_local(weak_point.global_position + CORE_LOCAL)
		if torso:
			base_at = root.to_local(torso.global_position - TORSO_LOCAL)
	_burst(root, core_at, 40, 1.3, _spark_mat(5.5, VIOLET), _spark_mesh(VIOLET))
	_burst(root, core_at, 22, 0.9, _spark_mat(4.0, GOLD), _spark_mesh(GOLD))
	_burst(root, base_at + Vector3(0, 0.4, 0), 26, 1.6, _mist_mat(1.0), _puff_mesh(MIST))
	var light := OmniLight3D.new()
	light.light_color = VIOLET
	light.omni_range = 6.0
	light.light_energy = 2.6
	light.shadow_enabled = false
	root.add_child(light)
	light.position = core_at
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.4).set_ease(Tween.EASE_OUT)
	_ledger_ring_out(root, base_at)
	_scatter_beads(parent, root, base_at)
	_slump_robes(parent)
	_flicker_core_out(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "AbacusAdeptTelegraph"
	model.add_child(root)
	var arm_r := model.find_child("arm_r", true, false) as Node3D
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var beads_part := model.find_child("beads", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx(SFX.get(attack, "swing_light"), model.global_position)
	match attack:
		"bead_volley":
			_rock_arm(root, arm_r, duration)
			_spin_orbit(root, beads_part, duration)
			_pulse_light(root, _arm_local(arm_r, HAND_LOCAL), 2.6, AMBER, duration)
			_burst(root, _arm_local(arm_r, HAND_LOCAL), 14, 0.5, _spark_mat(2.8, AMBER), _spark_mesh(AMBER))
		"abacus_sweep":
			_wind_frame(root, model, duration)
			_pulse_light(root, _core_local(weak_point), 3.0, VIOLET, duration)
		"debt_mark":
			_ledger_ring(root, duration)
			_spin_orbit(root, beads_part, duration * 2.0)
			_pulse_light(root, _core_local(weak_point), 3.6, VIOLET, duration)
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
		light.omni_range = 3.2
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
	root.name = "AbacusAdeptHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := VIOLET if on_weak_point else GOLD
	_burst(root, Vector3.ZERO, 36 if on_weak_point else 14, 0.45, _spark_mat(7.0 if on_weak_point else 4.5, tint), _spark_mesh(tint))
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

static func _arm_local(arm: Node3D, offset: Vector3) -> Vector3:
	if arm:
		return arm.position + offset
	return Vector3(0.235, 0.9, 0.0)

static func _core_local(weak_point: Node3D) -> Vector3:
	if weak_point:
		return weak_point.position + CORE_LOCAL
	return Vector3(0, 1.1, -0.3)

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

static func _rock_arm(root: Node3D, arm: Node3D, duration: float) -> void:
	if arm == null or not root.is_inside_tree():
		return
	var rest := arm.rotation
	var half := maxf(duration, 0.3) / 6.0
	var tw := root.create_tween()
	for i in 2:
		var lift := 0.12 + 0.10 * i
		tw.tween_property(arm, "rotation", Vector3(rest.x + lift, rest.y, rest.z), half).set_trans(Tween.TRANS_SINE)
		tw.tween_property(arm, "rotation", rest, half).set_trans(Tween.TRANS_SINE)
	tw.tween_property(arm, "rotation", Vector3(rest.x + 0.30, rest.y, rest.z), half).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(arm, "rotation", rest, half).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _spin_orbit(root: Node3D, beads_part: Node3D, duration: float) -> void:
	# The loose spirit beads whirl faster while the adept works the abacus.
	if beads_part == null or not root.is_inside_tree():
		return
	var rest := beads_part.rotation
	var tw := root.create_tween()
	tw.tween_property(beads_part, "rotation:y", rest.y + TAU, maxf(duration, 0.4)).set_ease(Tween.EASE_IN)
	tw.tween_property(beads_part, "rotation", rest, 0.4).set_ease(Tween.EASE_OUT)

static func _wind_frame(root: Node3D, model: Node3D, duration: float) -> void:
	# The whole abacus frame is torso-mounted: wind the torso up in a Z-twist, release.
	var torso := model.find_child("torso", true, false) as Node3D
	if torso == null or not root.is_inside_tree():
		return
	var rest := torso.rotation
	var half := maxf(duration, 0.3) / 2.0
	var tw := root.create_tween()
	tw.tween_property(torso, "rotation:z", rest.z + 0.22, half).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_property(torso, "rotation", rest, half * 0.6).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(torso, "rotation:z", rest.z - 0.10, half * 0.4).set_trans(Tween.TRANS_SINE)
	tw.tween_property(torso, "rotation", rest, 0.3).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _ledger_ring(root: Node3D, duration: float) -> void:
	# The debt-mark: a violet ledger-ring etched outward from the adept's feet. It grows
	# through the windup, hums, then flares. Unshaded, shadow-free, above the ground.
	var ring := MeshInstance3D.new()
	ring.name = "DebtMarkRing"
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
	ring.position = Vector3(0, 0.18, 0)
	ring.scale = Vector3(0.4, 0.25, 0.4)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ring)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var cycles := maxi(int(duration / 0.35), 1)
	var tw := root.create_tween()
	tw.tween_property(ring, "scale", Vector3(7.0, 0.5, 7.0), span).set_ease(Tween.EASE_IN)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.2, span)
	var tw_rim := ring.create_tween()
	tw_rim.set_loops(cycles)
	tw_rim.tween_property(mat, "albedo_color:a", 0.85, 0.18).set_ease(Tween.EASE_OUT)
	tw_rim.tween_property(mat, "albedo_color:a", 0.3, 0.17).set_ease(Tween.EASE_IN)

static func _ledger_ring_out(root: Node3D, base_at: Vector3) -> void:
	# The last tally settles at death: one ring expands from where the adept stood.
	var ring := MeshInstance3D.new()
	ring.name = "DeathLedger"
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
	ring.position = base_at + Vector3(0, 0.25, 0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.scale = Vector3(0.5, 0.25, 0.5)
	root.add_child(ring)
	if not root.is_inside_tree():
		return
	var tw := root.create_tween()
	tw.tween_property(ring, "scale", Vector3(5.0, 0.4, 5.0), 1.2).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, 1.2)

static func _scatter_beads(parent: Node3D, root: Node3D, base_at: Vector3) -> void:
	# The orbiting beads come loose: each drifts out, spins and drops; a handful of
	# thrown counting-beads accompanies the scatter, all rooted to the death effect.
	if not root.is_inside_tree():
		return
	var beads_part := parent.find_child("beads", true, false) as Node3D
	if beads_part:
		var rng := RandomNumberGenerator.new()
		rng.seed = 11
		var meshes := beads_part.find_children("*", "MeshInstance3D", true, false)
		for mesh_instance: MeshInstance3D in meshes:
			var start := mesh_instance.position
			var out := Vector3(rng.randf_range(-1.0, 1.0), 0, rng.randf_range(-1.0, 1.0)).normalized() * rng.randf_range(0.9, 1.8)
			var spin := Vector3(rng.randf_range(-7.0, 7.0), rng.randf_range(-7.0, 7.0), rng.randf_range(-7.0, 7.0))
			var tw := mesh_instance.create_tween()
			tw.tween_property(mesh_instance, "position", start + out + Vector3(0, 0.7, 0), 0.4).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			tw.parallel().tween_property(mesh_instance, "rotation", spin, 1.0)
			tw.tween_property(mesh_instance, "position", start + out * 1.15, 0.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	var rng2 := RandomNumberGenerator.new()
	rng2.seed = 29
	for i in 5:
		var bead := MeshInstance3D.new()
		var ball := SphereMesh.new()
		ball.radius = 0.035
		ball.height = 0.07
		ball.radial_segments = 8
		ball.rings = 4
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.76, 0.72, 0.61)
		mat.roughness = 0.6
		ball.material = mat
		bead.mesh = ball
		root.add_child(bead)
		bead.position = base_at + Vector3(0, 0.9, 0)
		var landing := base_at + Vector3(rng2.randf_range(-1.5, 1.5), rng2.randf_range(0.02, 0.08), rng2.randf_range(-1.5, 1.5))
		var spin2 := Vector3(rng2.randf_range(-8.0, 8.0), rng2.randf_range(-8.0, 8.0), rng2.randf_range(-8.0, 8.0))
		var tw := root.create_tween()
		tw.tween_property(bead, "position", landing + Vector3(0, 0.55, 0), 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(bead, "rotation", spin2, 0.8)
		tw.tween_property(bead, "position", landing, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_interval(0.9)

static func _slump_robes(parent: Node3D) -> void:
	var torso := parent.find_child("torso", true, false) as Node3D
	if torso == null or not torso.is_inside_tree():
		return
	var rest := torso.rotation
	var tw := torso.create_tween()
	tw.tween_interval(0.2)
	tw.tween_property(torso, "rotation:x", rest.x + 0.30, 1.1).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _flicker_core_out(parent: Node3D, root: Node3D) -> void:
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = VIOLET
	light.omni_range = 3.0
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
		if existing and existing.has_meta("abacus_adept_glow"):
			existing.emission_energy_multiplier = 3.0 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_violet" in String(base.resource_name):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("abacus_adept_glow", true)
		dup.emission_enabled = true
		dup.emission = Color(0.60, 0.25, 1.0)
		dup.emission_energy_multiplier = 3.0 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)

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
