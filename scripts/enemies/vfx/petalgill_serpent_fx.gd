class_name PetalgillSerpentFx
extends RefCounted
## Asset-phase VFX for the Petal-gill Serpent (data/enemy_types/petalgill_serpent.json, death_fx "petalgill_serpent").
## Static, allocation-light effects only: every burst is one_shot (<= 64 particles per emitter),
## lights are short-range and tween-faded, and nothing leaves a per-frame script running —
## effects free themselves through SceneTreeTimers and die with their tweens.
## `at`/`point` arguments are world-space; model arguments may be the enemy root or its model node.
## The serpent fronts -Z in Godot (sculta +y forward). Part-local constants below come from
## enemy_petalgill_serpent.sculta through the (x, z, -y) mapping: weak_point pivots at model
## (0.08, 0.40, -0.72) with the Lotus Core bud at its part-local origin; head pivots at
## (0.02, 0.84, -0.87) with the mouth front at head-local (0, 0.005, -0.365); gill_l/gill_r
## (the small neck frills) pivot at (±0.045, 0.50, -0.70) and flare by rotating about Z;
## the large lotus collar behind the head pivots at (0.004, 0.76, -0.74) and flares by
## scaling; the coils settle around (0.05, 0.17, 0.05).
## Attack names in data/enemy_types/petalgill_serpent.json: "coil_strike", "petal_burst", "spring_jet".

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const PETAL := Color(0.93, 0.82, 0.88)
const JADE := Color(0.34, 0.95, 0.60)
const DROP := Color(0.72, 0.92, 0.94)
const MIST := Color(0.62, 0.90, 0.82, 0.42)
const WEAK_LOCAL := Vector3(0.08, 0.40, -0.72)
const HEAD_LOCAL := Vector3(0.02, 0.84, -0.87)
const MOUTH_LOCAL := Vector3(0.0, 0.005, -0.365)
const COIL_LOCAL := Vector3(0.05, 0.17, 0.05)
const BURST_REACH := 4.2
const SFX := {"coil_strike": "swing_light", "petal_burst": "gust", "spring_jet": "swing_heavy"}

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "PetalgillSerpentDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	# Anchor bursts on the real parts: petal shards and jade sparks at the throat bud,
	# water mist on the ground under the coils.
	var core_at := WEAK_LOCAL
	var base_at := COIL_LOCAL + Vector3(0, -0.15, 0)
	if root.is_inside_tree():
		var weak_point := parent.find_child("weak_point", true, false) as Node3D
		var torso := parent.find_child("torso", true, false) as Node3D
		if weak_point:
			core_at = root.to_local(weak_point.global_position)
		if torso:
			base_at = root.to_local(torso.global_position + Vector3(0, -0.15, 0))
	_burst(root, core_at, 40, 1.3, _spark_mat(5.0, PETAL), _petal_mesh(PETAL))
	_burst(root, base_at + Vector3(0, 0.35, 0), 26, 1.7, _mist_mat(1.0), _puff_mesh(MIST))
	_burst(root, core_at, 20, 0.9, _spark_mat(4.0, JADE), _drop_mesh(JADE))
	var light := OmniLight3D.new()
	light.light_color = JADE
	light.omni_range = 5.0
	light.light_energy = 2.4
	light.shadow_enabled = false
	root.add_child(light)
	light.position = core_at
	var tree := root.get_tree()
	if tree == null:
		return root
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 1.4).set_ease(Tween.EASE_OUT)
	_water_ring(root, base_at, 2.4)
	_hurl_droplets(root, base_at)
	_unfurl_gills(parent)
	_droop_head(parent)
	_sink_coils(parent)
	_flicker_core_out(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "PetalgillSerpentTelegraph"
	model.add_child(root)
	var head := model.find_child("head", true, false) as Node3D
	var weak_point := model.find_child("weak_point", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx(SFX.get(attack, "gust"), model.global_position)
	match attack:
		"coil_strike":
			_snap_gills(root, model, duration)
			_pulse_light(root, _part_local(head, Vector3.ZERO), 2.2, PETAL, duration)
			_mist_puff(root, _part_local(head, MOUTH_LOCAL))
			_rear_back(root, head, duration)
		"petal_burst":
			_flare_gills(root, model, duration)
			_pulse_collar(root, model, duration)
			_ground_ring(root, BURST_REACH, duration)
			_pulse_light(root, _part_local(weak_point, Vector3.ZERO), 3.2, JADE, duration)
			_droplet_rain(root, COIL_LOCAL, duration)
		"spring_jet":
			_water_spike(root, head, duration)
			_pulse_light(root, _part_local(weak_point, Vector3.ZERO), 2.4, JADE, duration)
			_mist_puff(root, _part_local(head, MOUTH_LOCAL))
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
		light.light_color = JADE
		light.omni_range = 2.4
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
	root.name = "PetalgillSerpentHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := JADE if on_weak_point else PETAL
	_burst(root, Vector3.ZERO, 34 if on_weak_point else 14, 0.45, _spark_mat(6.0 if on_weak_point else 4.0, tint), _drop_mesh(tint))
	_burst(root, Vector3.ZERO, 12 if on_weak_point else 0, 0.5, _mist_mat(0.5), _puff_mesh(MIST))
	var light := OmniLight3D.new()
	light.light_color = JADE if on_weak_point else tint
	light.omni_range = 3.4 if on_weak_point else 2.2
	light.light_energy = 2.2 if on_weak_point else 1.2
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
	return WEAK_LOCAL

static func _flare_gills(root: Node3D, model: Node3D, duration: float) -> void:
	# Frill petals swing outward and hold wide: the burst is coming.
	for side in [-1.0, 1.0]:
		var gill := model.find_child("gill_l" if side < 0.0 else "gill_r", true, false) as Node3D
		if gill == null or not root.is_inside_tree():
			continue
		var rest := gill.rotation
		var span := maxf(duration, 0.3)
		var tw := root.create_tween()
		tw.tween_property(gill, "rotation:z", rest.z + side * 0.55, span * 0.5).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		tw.tween_property(gill, "rotation:z", rest.z + side * 0.42, span * 0.5)

static func _pulse_collar(root: Node3D, model: Node3D, duration: float) -> void:
	# The big lotus collar drinks in the burst: it swells wide, then settles open.
	var collar := model.find_child("collar", true, false) as Node3D
	if collar == null or not root.is_inside_tree():
		return
	var rest := collar.scale
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(collar, "scale", rest * 1.14, span * 0.45).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_property(collar, "scale", rest * 1.06, span * 0.55)

static func _snap_gills(root: Node3D, model: Node3D, duration: float) -> void:
	# Petals snap shut against the neck twice, then hang half open: the bite is loaded.
	for side in [-1.0, 1.0]:
		var gill := model.find_child("gill_l" if side < 0.0 else "gill_r", true, false) as Node3D
		if gill == null or not root.is_inside_tree():
			continue
		var rest := gill.rotation
		var step := maxf(duration, 0.3) / 6.0
		var tw := root.create_tween()
		for i in 2:
			tw.tween_property(gill, "rotation:z", rest.z - side * 0.30, step).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
			tw.tween_property(gill, "rotation:z", rest.z, step).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		tw.tween_property(gill, "rotation:z", rest.z - side * 0.14, step)
		tw.tween_property(gill, "rotation:z", rest.z, step)

static func _rear_back(root: Node3D, head: Node3D, duration: float) -> void:
	if head == null or not root.is_inside_tree():
		return
	var rest := head.rotation
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(head, "rotation", Vector3(rest.x + 0.20, rest.y, rest.z), span * 0.7).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_property(head, "rotation", Vector3(rest.x - 0.12, rest.y, rest.z), span * 0.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

static func _water_spike(root: Node3D, head: Node3D, duration: float) -> void:
	# Pressure building at the mouth: an unshaded translucent spike that grows over the
	# windup, shadow-free so it never fights the terrain.
	var spike := MeshInstance3D.new()
	spike.name = "WaterSpike"
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.008
	mesh.bottom_radius = 0.05
	mesh.height = 0.6
	mesh.radial_segments = 10
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(DROP.r, DROP.g, DROP.b, 0.75)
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
	tw_mat.tween_property(mat, "albedo_color:a", 0.45, 0.17).set_ease(Tween.EASE_IN)
	tw_mat.tween_property(mat, "albedo_color:a", 0.75, 0.17).set_ease(Tween.EASE_OUT)

static func _ground_ring(root: Node3D, reach: float, duration: float) -> void:
	# A translucent water ring racing out to the burst reach: "this whole pool is hit".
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
	mat.albedo_color = Color(DROP.r, DROP.g, DROP.b, 0.55)
	mesh.material = mat
	ring.mesh = mesh
	ring.position = COIL_LOCAL + Vector3(0, -0.12, 0)
	ring.scale = Vector3(0.4, 0.2, 0.4)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ring)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(ring, "scale", Vector3(reach, 0.5, reach), span).set_ease(Tween.EASE_IN)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.15, span)

static func _droplet_rain(root: Node3D, pos: Vector3, duration: float) -> void:
	# Droplets hissing off the flaring petals: a burst above the coils that falls.
	var rain := GPUParticles3D.new()
	rain.name = "DropletRain"
	rain.amount = 48
	rain.lifetime = 1.0
	rain.one_shot = true
	rain.explosiveness = 0.85
	rain.process_material = _rain_mat()
	rain.draw_pass_1 = _drop_mesh(DROP)
	rain.position = pos + Vector3(0, 0.75, 0)
	root.add_child(rain)
	if root.is_inside_tree():
		rain.emitting = true

static func _mist_puff(root: Node3D, pos: Vector3) -> void:
	_burst(root, pos, 14, 0.7, _mist_mat(0.7), _puff_mesh(MIST))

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
	if parent.is_inside_tree():
		p.emitting = true
	return p

static func _spark_mat(speed: float, tint: Color) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 72.0
	m.initial_velocity_min = speed * 0.6
	m.initial_velocity_max = speed
	m.gravity = Vector3(0, -7.0, 0)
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

static func _rain_mat() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 80.0
	m.initial_velocity_min = 1.2
	m.initial_velocity_max = 2.6
	m.gravity = Vector3(0, -9.0, 0)
	m.scale_min = 0.7
	m.scale_max = 1.3
	m.color = DROP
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

static func _drop_mesh(tint: Color) -> SphereMesh:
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

static func _petal_mesh(tint: Color) -> QuadMesh:
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.05, 0.075)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = tint.lightened(0.2)
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mesh.material = mat
	return mesh

static func _water_ring(root: Node3D, base_at: Vector3, radius: float) -> void:
	# A last water ring racing outward over the ground as the serpent falls.
	var ring := MeshInstance3D.new()
	ring.name = "DeathWaterRing"
	var mesh := TorusMesh.new()
	mesh.inner_radius = 0.86
	mesh.outer_radius = 1.0
	mesh.rings = 32
	mesh.ring_segments = 6
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(DROP.r, DROP.g, DROP.b, 0.6)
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

static func _hurl_droplets(root: Node3D, base_at: Vector3) -> void:
	# Watery beads tumbling off the petals and skittering over the ground.
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in 5:
		var bead := MeshInstance3D.new()
		var mesh := SphereMesh.new()
		mesh.radius = rng.randf_range(0.025, 0.045)
		mesh.height = mesh.radius * 2.0
		mesh.radial_segments = 8
		mesh.rings = 4
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.62, 0.90, 0.82, 0.8)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.roughness = 0.2
		bead.mesh = mesh
		bead.material_override = mat
		root.add_child(bead)
		bead.position = base_at + Vector3(0, 0.4, 0)
		var landing := base_at + Vector3(rng.randf_range(-1.4, 1.4), rng.randf_range(0.02, 0.08), rng.randf_range(-1.4, 1.4))
		var tw := root.create_tween()
		tw.tween_property(bead, "position", landing + Vector3(0, 0.5, 0), 0.32).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(bead, "position", landing, 0.42).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.tween_interval(0.75)
		tw.tween_property(mat, "albedo_color:a", 0.0, 0.4)

static func _unfurl_gills(parent: Node3D) -> void:
	# The frill petals sag open and down, the lotus collar wilts, as the serpent dies.
	for gill_name in ["gill_l", "gill_r"]:
		var gill := parent.find_child(gill_name, true, false) as Node3D
		if gill == null or not gill.is_inside_tree():
			continue
		var side := -1.0 if gill_name == "gill_l" else 1.0
		var tw := gill.create_tween()
		tw.tween_interval(0.15)
		tw.tween_property(gill, "rotation:z", gill.rotation.z + side * 0.9, 1.2).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	var collar := parent.find_child("collar", true, false) as Node3D
	if collar != null and collar.is_inside_tree():
		var tw := collar.create_tween()
		tw.tween_interval(0.2)
		tw.tween_property(collar, "scale", collar.scale * 0.9, 1.4).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

static func _droop_head(parent: Node3D) -> void:
	var head := parent.find_child("head", true, false) as Node3D
	if head == null or not head.is_inside_tree():
		return
	var tw := head.create_tween()
	tw.tween_interval(0.15)
	tw.tween_property(head, "rotation:x", head.rotation.x - 0.40, 0.8).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	tw.tween_interval(0.6)
	tw.tween_property(head, "rotation:x", head.rotation.x - 0.32, 0.4)

static func _sink_coils(parent: Node3D) -> void:
	var torso := parent.find_child("torso", true, false) as Node3D
	if torso == null or not torso.is_inside_tree():
		return
	var tw := torso.create_tween()
	tw.tween_interval(0.2)
	tw.tween_property(torso, "position:y", torso.position.y - 0.06, 1.2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

static func _flicker_core_out(parent: Node3D, root: Node3D) -> void:
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = JADE
	light.omni_range = 2.6
	light.light_energy = 2.0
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
		if base == null or not "emit_jade" in String(base.resource_name):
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
		if existing and existing.has_meta("petalgill_serpent_glow"):
			existing.emission_energy_multiplier = 2.6 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_jade" in String(base.resource_name):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("petalgill_serpent_glow", true)
		dup.emission_enabled = true
		dup.emission = Color(0.34, 0.95, 0.60)
		dup.emission_energy_multiplier = 2.6 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)
