class_name CairnbackMimicFx
extends RefCounted
## Asset-phase VFX for the Cairnback Mimic (data/enemy_types/cairnback_mimic.json, death_fx "cairnback_mimic").
## Static, allocation-light effects only: every burst is one_shot (<= 64 particles per emitter),
## lights are short-range and tween-faded, and nothing leaves a per-frame script running —
## effects free themselves through SceneTreeTimers and die with their tweens.
## `at`/`point` arguments are world-space; model arguments may be the enemy root or its model node.
## The mimic fronts -Z in Godot (sculta +y forward): its crevice niches and eye face -Z and the
## heart-stone part pivots at the gold stone in the front step, so most anchors are read from
## the parts themselves instead of baked offsets.

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const JADE := Color(0.25, 0.95, 0.58)
const GOLD := Color(1.0, 0.76, 0.24)
const DUST := Color(0.62, 0.58, 0.50, 0.45)
const STONE := Color(0.45, 0.47, 0.41)
## Fissure patches for the crumble_dash telegraph: model-local points scattered over the
## front faces of the boulder stack (the stack spans roughly x -0.5..0.5, y 0.3..1.3, z -0.5..0).
const FISSURES: Array[Vector3] = [
	Vector3(-0.25, 0.55, -0.45), Vector3(0.20, 0.75, -0.38), Vector3(-0.10, 0.95, -0.33),
	Vector3(0.30, 0.45, -0.52), Vector3(-0.35, 0.70, -0.42), Vector3(0.05, 1.20, -0.26),
]
## Volley shards gather off the right flank before they shoot forward.
const SHARD_SPOTS: Array[Vector3] = [Vector3(0.58, 0.72, -0.10), Vector3(0.64, 0.58, -0.28), Vector3(0.54, 0.88, -0.24)]
const SFX := {"slam": "swing_heavy", "shard_volley": "beast_growl", "crumble_dash": "gust"}

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "CairnbackDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	# Anchor the bursts on the real parts: gold on the heart-stone, dust and chips at the base.
	var heart_at := Vector3(0.04, 0.86, -0.44)
	var base_at := Vector3(0, 0.3, 0)
	if root.is_inside_tree():
		var weak_point := parent.find_child("weak_point", true, false) as Node3D
		if weak_point:
			heart_at = root.to_local(weak_point.global_position)
		var torso := parent.find_child("torso", true, false) as Node3D
		if torso:
			base_at = root.to_local(torso.global_position + Vector3(0, -0.4, 0))
	_burst(root, base_at + Vector3(0, 0.2, 0), 30, 1.8, _dust_mat(1.1), _puff_mesh(DUST))
	_burst(root, heart_at, 26, 1.2, _spark_mat(5.0, JADE), _spark_mesh(JADE))
	_burst(root, heart_at, 20, 0.9, _spark_mat(4.2, GOLD), _spark_mesh(GOLD))
	var light := OmniLight3D.new()
	light.light_color = GOLD
	light.omni_range = 5.5
	light.light_energy = 2.6
	light.shadow_enabled = false
	root.add_child(light)
	light.position = heart_at
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.5).set_ease(Tween.EASE_OUT)
	_hurl_slabs(root, base_at)
	_crumble_stack(parent)
	_flicker_seams_out(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "CairnbackTelegraph"
	model.add_child(root)
	var torso := model.find_child("torso", true, false) as Node3D
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx(SFX.get(attack, "beast_growl"), model.global_position)
	match attack:
		"slam":
			_rear_back(root, torso, duration)
			_ground_mark(root, Vector3(0, 0.12, -1.5), 1.5, JADE, duration)
			_pulse_light(root, _heart_local(weak_point), 3.4, JADE, duration)
		"shard_volley":
			_gather_shards(root, duration)
			_pulse_light(root, Vector3(0.55, 0.72, -0.2), 2.6, JADE, duration)
			_grind(root, torso, duration)
		"crumble_dash":
			_lane_mark(root, duration)
			_fissures(root, duration)
			_pulse_light(root, _heart_local(weak_point), 3.6, GOLD, duration)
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
		light.omni_range = 3.2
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
	root.name = "CairnbackHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := GOLD if on_weak_point else STONE
	_burst(root, Vector3.ZERO, 36 if on_weak_point else 14, 0.45, _spark_mat(6.5 if on_weak_point else 3.8, tint), _spark_mesh(tint))
	var light := OmniLight3D.new()
	light.light_color = GOLD if on_weak_point else JADE
	light.omni_range = 4.0 if on_weak_point else 2.2
	light.light_energy = 2.6 if on_weak_point else 1.3
	light.shadow_enabled = false
	root.add_child(light)
	var tree := root.get_tree()
	if tree:
		root.create_tween().tween_property(light, "light_energy", 0.0, 0.28).set_ease(Tween.EASE_OUT)
		tree.create_timer(FREE_SPARK).timeout.connect(root.queue_free)
	return root

# ---- helpers ----

static func _heart_local(weak_point: Node3D) -> Vector3:
	if weak_point:
		return weak_point.position
	return Vector3(0.04, 0.86, -0.44)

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

static func _ground_mark(root: Node3D, pos: Vector3, radius: float, tint: Color, duration: float) -> void:
	# Bright rim ring + translucent fill that grows over the windup: "the slabs land here".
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

static func _lane_mark(root: Node3D, duration: float) -> void:
	# A long cracked lane in front of the mimic: "it surges down this strip".
	var lane := MeshInstance3D.new()
	lane.name = "DashLane"
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(1.6, 5.6)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(JADE.r, JADE.g, JADE.b, 0.10)
	mesh.material = mat
	lane.mesh = mesh
	lane.position = Vector3(0, 0.07, -3.4)
	lane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(lane)
	# An elongated elliptical ring framing the lane: an uneven cracked outline, not a strip.
	var rim := MeshInstance3D.new()
	rim.name = "DashLaneRim"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = 0.86
	rim_mesh.outer_radius = 1.0
	rim_mesh.rings = 32
	rim_mesh.ring_segments = 4
	var rim_mat := StandardMaterial3D.new()
	rim_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rim_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rim_mat.albedo_color = Color(JADE.r, JADE.g, JADE.b, 0.55)
	rim_mesh.material = rim_mat
	rim.mesh = rim_mesh
	rim.position = Vector3(0, 0.08, -3.2)
	rim.scale = Vector3(1.6, 0.25, 3.2)
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(rim)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := lane.create_tween()
	tw.tween_property(mat, "albedo_color:a", 0.30, span).set_ease(Tween.EASE_IN)
	var cycles := maxi(int(duration / 0.35), 1)
	var tw_rim := rim.create_tween()
	tw_rim.set_loops(cycles)
	tw_rim.tween_property(rim_mat, "albedo_color:a", 0.25, 0.175).set_ease(Tween.EASE_IN)
	tw_rim.tween_property(rim_mat, "albedo_color:a", 0.6, 0.175).set_ease(Tween.EASE_OUT)

static func _fissures(root: Node3D, duration: float) -> void:
	# Glowing cracks waking up across the boulder faces: the Reflective Crumble telegraph.
	# Each patch is a squashed, unevenly rotated glint — never a straight strip.
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(JADE.r, JADE.g, JADE.b, 0.85)
	var patch_mesh := SphereMesh.new()
	patch_mesh.radius = 0.05
	patch_mesh.height = 0.05
	patch_mesh.radial_segments = 6
	patch_mesh.rings = 4
	patch_mesh.material = mat
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in FISSURES.size():
		var patch := MeshInstance3D.new()
		patch.name = "Fissure%d" % i
		patch.mesh = patch_mesh
		patch.position = FISSURES[i]
		patch.rotation = Vector3(rng.randf_range(-0.9, 0.9), rng.randf_range(-0.8, 0.8), rng.randf_range(-0.9, 0.9))
		patch.scale = Vector3(rng.randf_range(1.6, 2.4), rng.randf_range(0.35, 0.6), rng.randf_range(1.2, 2.0))
		patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(patch)
		if not root.is_inside_tree():
			continue
		var tw := patch.create_tween()
		tw.set_loops(maxi(int(duration / 0.3), 1))
		tw.tween_property(patch, "scale", Vector3(2.4, 0.6, 2.4), 0.15).set_ease(Tween.EASE_IN)
		tw.tween_property(patch, "scale", Vector3(1.2, 0.35, 1.0), 0.15).set_ease(Tween.EASE_OUT)

static func _gather_shards(root: Node3D, duration: float) -> void:
	var mesh := _spark_mesh(JADE)
	for i in SHARD_SPOTS.size():
		var shard := MeshInstance3D.new()
		shard.name = "VolleyShard%d" % i
		shard.mesh = mesh
		shard.position = SHARD_SPOTS[i] + Vector3(0, -0.18, 0)
		shard.scale = Vector3(2.2, 2.2, 2.2)
		root.add_child(shard)
		if not root.is_inside_tree():
			continue
		var tw := shard.create_tween()
		tw.tween_property(shard, "position", SHARD_SPOTS[i], maxf(duration, 0.3)).set_trans(Tween.TRANS_SINE)
		tw.parallel().tween_property(shard, "scale", Vector3(3.0, 3.0, 3.0), maxf(duration, 0.3))

static func _rear_back(root: Node3D, torso: Node3D, duration: float) -> void:
	if torso == null or not root.is_inside_tree():
		return
	var rest := torso.rotation
	var half := maxf(duration, 0.3) / 2.0
	var tw := root.create_tween()
	tw.tween_property(torso, "rotation", Vector3(rest.x + 0.14, rest.y, rest.z), half).set_trans(Tween.TRANS_SINE)
	tw.tween_property(torso, "rotation", Vector3(rest.x - 0.05, rest.y, rest.z), half * 0.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(torso, "rotation", rest, half * 0.5).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)

static func _grind(root: Node3D, torso: Node3D, duration: float) -> void:
	if torso == null or not root.is_inside_tree():
		return
	var rest := torso.rotation
	var half := maxf(duration, 0.3) / 6.0
	var tw := root.create_tween()
	for i in 3:
		tw.tween_property(torso, "rotation", Vector3(rest.x, rest.y, rest.z + 0.05), half).set_trans(Tween.TRANS_SINE)
		tw.tween_property(torso, "rotation", Vector3(rest.x, rest.y, rest.z - 0.05), half).set_trans(Tween.TRANS_SINE)
	tw.tween_property(torso, "rotation", rest, half)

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

static func _dust_mat(rise: float) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 42.0
	m.initial_velocity_min = 0.5 * rise
	m.initial_velocity_max = 1.6 * rise
	m.gravity = Vector3(0, 0.4 * rise, 0)
	m.scale_min = 0.6
	m.scale_max = 1.4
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

static func _hurl_slabs(root: Node3D, base_at: Vector3) -> void:
	# Tumbling rubble chips: squashed irregular spheres, no straight-edged boxes.
	var rng := RandomNumberGenerator.new()
	rng.seed = 13
	for i in 6:
		var slab := MeshInstance3D.new()
		var rock := SphereMesh.new()
		rock.radius = 0.05
		rock.height = 0.1
		rock.radial_segments = 6
		rock.rings = 3
		slab.mesh = rock
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.45, 0.47, 0.41)
		mat.roughness = 0.95
		slab.material_override = mat
		root.add_child(slab)
		slab.position = base_at + Vector3(0, 0.5, 0)
		slab.scale = Vector3(rng.randf_range(1.6, 2.8), rng.randf_range(0.6, 1.0), rng.randf_range(1.4, 2.4))
		var landing := base_at + Vector3(rng.randf_range(-1.3, 1.3), rng.randf_range(0.06, 0.2), rng.randf_range(-1.3, 1.3))
		var spin := Vector3(rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0))
		var tw := root.create_tween()
		tw.tween_property(slab, "position", landing + Vector3(0, 0.5, 0), 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.parallel().tween_property(slab, "rotation", spin, 0.8)
		tw.tween_property(slab, "position", landing, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_interval(0.8)
		tw.tween_property(mat, "albedo_color:a", 0.0, 0.4)

static func _crumble_stack(parent: Node3D) -> void:
	# The dead cairn slumps: torso sinks and rolls, the capstone tips off its seat,
	# the shanks splay out from under the settled slabs.
	for part_name in ["torso", "head", "thigh_l", "thigh_r", "shin_l", "shin_r"]:
		var part := parent.find_child(part_name, true, false) as Node3D
		if part == null or not part.is_inside_tree():
			continue
		var tw := part.create_tween()
		tw.tween_interval(0.15)
		match part_name:
			"torso":
				tw.tween_property(part, "position:y", part.position.y - 0.12, 1.2).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
				tw.parallel().tween_property(part, "rotation:z", part.rotation.z + 0.10, 1.2).set_trans(Tween.TRANS_SINE)
			"head":
				tw.tween_property(part, "rotation:z", part.rotation.z + 0.55, 1.1).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
			"thigh_l":
				tw.tween_property(part, "rotation:z", part.rotation.z - 0.45, 1.0).set_trans(Tween.TRANS_SINE)
			"thigh_r":
				tw.tween_property(part, "rotation:z", part.rotation.z + 0.45, 1.0).set_trans(Tween.TRANS_SINE)
			"shin_l", "shin_r":
				tw.tween_property(part, "rotation:x", part.rotation.x + 0.30, 1.0).set_trans(Tween.TRANS_SINE)

static func _flicker_seams_out(parent: Node3D, root: Node3D) -> void:
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = JADE
	light.omni_range = 3.0
	light.light_energy = 2.2
	light.shadow_enabled = false
	weak_point.add_child(light)
	light.position = Vector3.ZERO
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
		if base == null or not "emit_gold" in String(base.resource_name):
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
		if existing and existing.has_meta("cairnback_glow"):
			existing.emission_energy_multiplier = 3.0 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_gold" in String(base.resource_name):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("cairnback_glow", true)
		dup.emission_enabled = true
		dup.emission = Color(1.0, 0.72, 0.20)
		dup.emission_energy_multiplier = 3.0 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)
