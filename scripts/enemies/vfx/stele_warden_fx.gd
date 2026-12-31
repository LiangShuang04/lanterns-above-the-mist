class_name SteleWardenFx
extends RefCounted
## Asset-phase VFX for the Stele Warden (data/enemy_types/stele_warden.json, death_fx "stele_warden").
## Static, allocation-light effects only: every burst is one_shot (<= 64 particles per emitter),
## lights are short-range and tween-faded, and nothing leaves a per-frame script running —
## effects free themselves through SceneTreeTimers and die with their tweens.
## `at`/`point` arguments are world-space; model arguments may be the enemy root or its model node.
## The stele fronts -Z in Godot (sculta +y forward). Part-local constants below come from
## enemy_stele_warden.sculta: the weak_point pivots at the jade seal on the back (model-local
## (0, 1.60, 0.27)); the arm seals hang below the shoulder pivots at arm-local (±0.34, -1.36, -0.15);
## the roof cap tops out near y = 2.6.

const FREE_DEATH := 2.5
const FREE_SPARK := 0.6
const JADE := Color(0.22, 0.95, 0.56)
const PALE := Color(0.78, 0.95, 0.76)
const STONE_DUST := Color(0.58, 0.56, 0.48, 0.5)
const STONE_CHIP := Color(0.52, 0.52, 0.46)
const SEAL_L_LOCAL := Vector3(-0.34, -1.36, -0.15)
const SEAL_R_LOCAL := Vector3(0.34, -1.36, -0.15)
const STAMP_MARK_LOCAL := Vector3(0.0, 0.06, -1.7)
const STAMP_RADIUS := 2.2
const SWEEP_RADIUS := 3.6
const SWEEP_ARC := 140.0
const LINE_LENGTH := 7.5
const LINE_WIDTH := 1.4
const SFX := {"seal_stamp": "construct_whir", "arm_sweep": "swing_heavy", "inscription_line": "gust"}

static func death(parent: Node3D, at: Transform3D) -> Node3D:
	var root := Node3D.new()
	root.name = "SteleWardenDeath"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_transform = at
	else:
		root.transform = at
	var base_at := Vector3.ZERO
	var seal_at := Vector3(0, 1.55, 0)
	var torso := parent.find_child("torso", true, false) as Node3D
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if root.is_inside_tree():
		if torso:
			base_at = root.to_local(torso.global_position + Vector3(0, -1.55, 0))
		elif parent is Node3D:
			base_at = Vector3.ZERO
		if weak_point:
			seal_at = root.to_local(weak_point.global_position)
		else:
			seal_at = base_at + Vector3(0, 1.55, 0.27)
	else:
		seal_at = Vector3(0, 1.55, 0.27)
	# Dust cloud bursting out from under the slab and around the stamp seals;
	# jade sparks and a gold spark burst at the seal; stone chips hurled outward.
	_burst(root, base_at + Vector3(0, 0.35, 0), 36, 1.5, _dust_mat(), _puff_mesh(STONE_DUST))
	_burst(root, seal_at, 44, 0.95, _spark_mat(5.0, JADE), _spark_mesh(JADE))
	_burst(root, seal_at, 18, 0.8, _spark_mat(3.4, PALE), _spark_mesh(PALE))
	_burst(root, seal_at + Vector3(0, -0.4, 0), 16, 1.2, _chip_mat(), _chip_mesh(STONE_CHIP))
	var light := OmniLight3D.new()
	light.light_color = JADE
	light.omni_range = 6.0
	light.light_energy = 3.0
	light.shadow_enabled = false
	root.add_child(light)
	light.position = seal_at
	var tree := root.get_tree()
	if tree == null:
		return root
	root.create_tween().tween_property(light, "light_energy", 0.0, 1.4).set_ease(Tween.EASE_OUT)
	_last_seal_ring(root, base_at)
	_sag_parts(parent)
	_flicker_seal_out(parent, root)
	tree.create_timer(FREE_DEATH).timeout.connect(root.queue_free)
	return root

static func telegraph(model: Node3D, attack: String, duration: float) -> Node3D:
	var root := Node3D.new()
	root.name = "SteleWardenTelegraph"
	model.add_child(root)
	var arm_l := model.find_child("arm_l", true, false) as Node3D
	var arm_r := model.find_child("arm_r", true, false) as Node3D
	var tree := root.get_tree()
	if tree:
		Game.sfx(SFX.get(attack, "construct_whir"), model.global_position)
	match attack:
		"seal_stamp":
			var stamp_local := _stamp_mark_local(model)
			_stamp_circle(root, stamp_local, STAMP_RADIUS, duration)
			_lift_arms(root, arm_l, arm_r, duration)
			_pulse_light(root, stamp_local + Vector3(0, 0.5, 0), 4.0, JADE, duration)
			_pulse_light(root, _part_local(model, arm_l, SEAL_L_LOCAL), 2.8, JADE, duration)
			_pulse_light(root, _part_local(model, arm_r, SEAL_R_LOCAL), 2.8, JADE, duration)
		"arm_sweep":
			_sweep_arc(root, SWEEP_RADIUS, SWEEP_ARC, duration)
			_pulse_light(root, _part_local(model, arm_r, SEAL_R_LOCAL), 3.2, JADE, duration)
			_pulse_light(root, _part_local(model, arm_l, SEAL_L_LOCAL), 2.4, JADE, duration)
		"inscription_line":
			_inscription_lane(root, duration)
			_pulse_light(root, Vector3(0, 1.6, -0.55), 3.4, JADE, duration)
			_pulse_light(root, Vector3(0, 0.5, -LINE_LENGTH * 0.7), 3.0, JADE, duration)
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
		light.omni_range = 3.2
		light.shadow_enabled = false
		light.position = Vector3(0, 0, 0.04)
		part.add_child(light)
	var target := 2.6 if exposed else 0.5
	light.visible = true
	if light.is_inside_tree():
		light.create_tween().tween_property(light, "light_energy", target, 0.25)
	else:
		light.light_energy = target
	var aura := part.find_child("WeakPointAura", true, false) as MeshInstance3D
	if aura == null:
		aura = _make_aura()
		part.add_child(aura)
		aura.position = Vector3(0, 0, 0.05)
		aura.visible = false
	aura.visible = exposed
	var aura_mat := aura.material_override as ShaderMaterial
	if aura_mat:
		if exposed and aura.is_inside_tree():
			aura_mat.set_shader_parameter("tint", Color(JADE.r, JADE.g, JADE.b, 0.5))
			aura.scale = Vector3(0.7, 0.7, 0.7)
			var tw := aura.create_tween()
			tw.tween_property(aura, "scale", Vector3(1.15, 1.15, 1.15), 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		else:
			aura_mat.set_shader_parameter("tint", Color(JADE.r, JADE.g, JADE.b, 0.5 if exposed else 0.0))
			aura.scale = Vector3.ONE
	for mesh_instance in part.find_children("*", "MeshInstance3D", true, false):
		if mesh_instance == aura:
			continue
		_glow_surfaces(mesh_instance as MeshInstance3D, exposed)

static func hit_spark(parent: Node3D, point: Vector3, on_weak_point: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "SteleWardenHitSpark"
	parent.add_child(root)
	if root.is_inside_tree():
		root.global_position = point
	else:
		root.position = point
	var tint := JADE if on_weak_point else PALE
	_burst(root, Vector3.ZERO, 32 if on_weak_point else 12, 0.4, _spark_mat(6.5 if on_weak_point else 4.0, tint), _spark_mesh(tint))
	if on_weak_point:
		_burst(root, Vector3.ZERO, 8, 0.5, _chip_mat(), _chip_mesh(STONE_CHIP))
		_spark_ring(root, tint)
	var light := OmniLight3D.new()
	light.light_color = tint
	light.omni_range = 3.6 if on_weak_point else 2.2
	light.light_energy = 2.6 if on_weak_point else 1.4
	light.shadow_enabled = false
	root.add_child(light)
	var tree := root.get_tree()
	if tree:
		root.create_tween().tween_property(light, "light_energy", 0.0, 0.3).set_ease(Tween.EASE_OUT)
		tree.create_timer(FREE_SPARK).timeout.connect(root.queue_free)
	return root

# ---- helpers ----

static func _stamp_mark_local(model: Node3D) -> Vector3:
	var holder := model.get_parent()
	if holder and model.is_inside_tree():
		var tp: Variant = holder.get("attack_target_point")
		if tp is Vector3:
			var world: Vector3 = (tp as Vector3) * Vector3(1, 0, 1) + Vector3(0, model.global_position.y + 0.06, 0)
			var local := model.to_local(world)
			local.y = 0.06
			return local
	return STAMP_MARK_LOCAL

static func _part_local(model: Node3D, part: Node3D, offset: Vector3) -> Vector3:
	if part and model.is_inside_tree() and part.is_inside_tree():
		return model.to_local(part.global_transform * offset)
	if part:
		return part.position + offset
	return offset

static func _arc_mesh(inner: float, outer: float, arc_deg: float, tint: Color, alpha: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs := 24
	var half := deg_to_rad(arc_deg) * 0.5
	var span := deg_to_rad(arc_deg)
	for i in segs:
		var a0 := -half + span * float(i) / float(segs)
		var a1 := -half + span * float(i + 1) / float(segs)
		var d0 := Vector3(sin(a0), 0.0, -cos(a0))
		var d1 := Vector3(sin(a1), 0.0, -cos(a1))
		var p01 := d0 * outer
		var p11 := d1 * outer
		if inner > 0.0:
			var p00 := d0 * inner
			var p10 := d1 * inner
			for v in [p00, p01, p11, p00, p11, p10]:
				st.add_vertex(v)
		else:
			for v in [Vector3.ZERO, p01, p11]:
				st.add_vertex(v)
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(tint.r, tint.g, tint.b, alpha)
	mesh.surface_set_material(0, mat)
	return mesh

static func _stamp_circle(root: Node3D, pos: Vector3, radius: float, duration: float) -> void:
	var disc := MeshInstance3D.new()
	disc.name = "StampMarkFill"
	var disc_mesh := CylinderMesh.new()
	disc_mesh.top_radius = radius * 0.92
	disc_mesh.bottom_radius = radius * 0.92
	disc_mesh.height = 0.02
	disc_mesh.radial_segments = 24
	var disc_mat := StandardMaterial3D.new()
	disc_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	disc_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	disc_mat.albedo_color = Color(JADE.r, JADE.g, JADE.b, 0.22)
	disc_mesh.material = disc_mat
	disc.mesh = disc_mesh
	disc.position = pos
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	disc.scale = Vector3(0.15, 1.0, 0.15)
	root.add_child(disc)
	var rim := MeshInstance3D.new()
	rim.name = "StampMarkRim"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = radius * 0.93
	rim_mesh.outer_radius = radius
	rim_mesh.rings = 32
	rim_mesh.ring_segments = 4
	var rim_mat := StandardMaterial3D.new()
	rim_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rim_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rim_mat.albedo_color = Color(JADE.r, JADE.g, JADE.b, 0.85)
	rim_mesh.material = rim_mat
	rim.mesh = rim_mesh
	rim.position = pos + Vector3(0, 0.04, 0)
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(rim)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(disc, "scale", Vector3.ONE, span).set_ease(Tween.EASE_IN)
	var cycles := maxi(int(duration / 0.35), 1)
	var tw_rim := rim.create_tween()
	tw_rim.set_loops(cycles)
	tw_rim.tween_property(rim_mat, "albedo_color:a", 0.4, 0.175).set_ease(Tween.EASE_IN)
	tw_rim.tween_property(rim_mat, "albedo_color:a", 0.85, 0.175).set_ease(Tween.EASE_OUT)

static func _sweep_arc(root: Node3D, radius: float, arc_deg: float, duration: float) -> void:
	var fill := MeshInstance3D.new()
	fill.name = "SweepArcFill"
	var fill_mat_color := JADE
	var fill_mesh := _arc_mesh(0.0, radius, arc_deg, fill_mat_color, 0.20)
	fill.mesh = fill_mesh
	fill.position = Vector3(0, 0.06, 0)
	fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fill.scale = Vector3(0.85, 1.0, 0.85)
	root.add_child(fill)
	var rim := MeshInstance3D.new()
	rim.name = "SweepArcRim"
	rim.mesh = _arc_mesh(radius * 0.92, radius, arc_deg, fill_mat_color, 0.8)
	rim.position = Vector3(0, 0.075, 0)
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rim.scale = Vector3(0.85, 1.0, 0.85)
	root.add_child(rim)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.set_parallel(true)
	tw.tween_property(fill, "scale", Vector3.ONE, span).set_ease(Tween.EASE_OUT)
	tw.tween_property(rim, "scale", Vector3.ONE, span).set_ease(Tween.EASE_OUT)
	var fill_mat := fill.mesh.surface_get_material(0) as StandardMaterial3D
	if fill_mat:
		var cycles := maxi(int(duration / 0.25), 1)
		var tw_alpha := fill.create_tween()
		tw_alpha.set_loops(cycles)
		tw_alpha.tween_property(fill_mat, "albedo_color:a", 0.42, 0.125).set_ease(Tween.EASE_IN)
		tw_alpha.tween_property(fill_mat, "albedo_color:a", 0.16, 0.125).set_ease(Tween.EASE_OUT)

static func _inscription_lane(root: Node3D, duration: float) -> void:
	var pivot := Node3D.new()
	pivot.name = "InscriptionLane"
	pivot.position = Vector3(0, 0.06, -0.4)
	root.add_child(pivot)
	var lane := MeshInstance3D.new()
	lane.name = "LaneFill"
	var lane_mesh := BoxMesh.new()
	lane_mesh.size = Vector3(LINE_WIDTH, 0.02, 1.0)
	var lane_mat := StandardMaterial3D.new()
	lane_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lane_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lane_mat.albedo_color = Color(JADE.r, JADE.g, JADE.b, 0.22)
	lane_mesh.material = lane_mat
	lane.mesh = lane_mesh
	lane.position = Vector3(0, 0, -0.5)
	lane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pivot.add_child(lane)
	var spine := MeshInstance3D.new()
	spine.name = "LaneSpine"
	var spine_mesh := BoxMesh.new()
	spine_mesh.size = Vector3(0.12, 0.03, 1.0)
	spine_mesh.material = lane_mat
	spine.mesh = spine_mesh
	spine.position = Vector3(0, 0.012, -0.5)
	spine.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pivot.add_child(spine)
	pivot.scale = Vector3(1.0, 1.0, 0.1)
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var tw := root.create_tween()
	tw.tween_property(pivot, "scale", Vector3(1.0, 1.0, LINE_LENGTH), span).set_ease(Tween.EASE_IN)
	var cycles := maxi(int(duration / 0.3), 1)
	var tw_alpha := pivot.create_tween()
	tw_alpha.set_loops(cycles)
	tw_alpha.tween_property(lane_mat, "albedo_color:a", 0.4, 0.15).set_ease(Tween.EASE_IN)
	tw_alpha.tween_property(lane_mat, "albedo_color:a", 0.2, 0.15).set_ease(Tween.EASE_OUT)

static func _lift_arms(root: Node3D, arm_l: Node3D, arm_r: Node3D, duration: float) -> void:
	if not root.is_inside_tree():
		return
	var span := maxf(duration, 0.3)
	var arms: Array[Node3D] = [arm_l, arm_r]
	for arm in arms:
		if arm == null or not arm.is_inside_tree():
			continue
		var rest: Vector3 = arm.rotation
		var tw := root.create_tween()
		tw.tween_property(arm, "rotation", Vector3(-0.42, rest.y, rest.z), span * 0.75).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		tw.tween_property(arm, "rotation", Vector3(rest.x, rest.y, rest.z), span * 0.25).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)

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

static func _dust_mat() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 55.0
	m.initial_velocity_min = 0.8
	m.initial_velocity_max = 2.6
	m.gravity = Vector3(0, 0.5, 0)
	m.damping_min = 1.2
	m.damping_max = 2.4
	m.scale_min = 0.7
	m.scale_max = 1.5
	m.color = STONE_DUST
	return m

static func _chip_mat() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3(0, 1, 0)
	m.spread = 70.0
	m.initial_velocity_min = 1.6
	m.initial_velocity_max = 4.0
	m.gravity = Vector3(0, -12.0, 0)
	m.angular_velocity_min = -300.0
	m.angular_velocity_max = 300.0
	m.scale_min = 0.6
	m.scale_max = 1.3
	m.color = STONE_CHIP
	return m

static func _puff_mesh(tint: Color) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = 0.10
	mesh.height = 0.20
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

static func _chip_mesh(tint: Color) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.07, 0.05, 0.06)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.roughness = 0.95
	mesh.material = mat
	return mesh

static func _make_aura() -> MeshInstance3D:
	var aura := MeshInstance3D.new()
	aura.name = "WeakPointAura"
	var sphere := SphereMesh.new()
	sphere.radius = 0.19
	sphere.height = 0.38
	sphere.radial_segments = 12
	sphere.rings = 6
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://scripts/enemies/effect_field.gdshader")
	mat.set_shader_parameter("tint", Color(JADE.r, JADE.g, JADE.b, 0.5))
	aura.mesh = sphere
	aura.material_override = mat
	aura.set_surface_override_material(0, preload("res://scripts/graphics/materials.gd").get_material("spirit_glow", Color(JADE.r, JADE.g, JADE.b), false, 1.0))
	aura.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return aura

static func _spark_ring(root: Node3D, tint: Color) -> void:
	var ring := MeshInstance3D.new()
	ring.name = "HitRing"
	var mesh := TorusMesh.new()
	mesh.inner_radius = 0.62
	mesh.outer_radius = 0.8
	mesh.rings = 18
	mesh.ring_segments = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.7)
	mesh.material = mat
	ring.mesh = mesh
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.rotation = Vector3(0, 0, 0)
	ring.scale = Vector3(0.3, 0.3, 0.3)
	root.add_child(ring)
	if not root.is_inside_tree():
		return
	var tw := root.create_tween()
	tw.set_parallel(true)
	tw.tween_property(ring, "scale", Vector3(2.0, 2.0, 0.5), 0.35).set_ease(Tween.EASE_OUT)
	tw.tween_property(mat, "albedo_color:a", 0.0, 0.35)

static func _last_seal_ring(root: Node3D, base_at: Vector3) -> void:
	var ring := MeshInstance3D.new()
	ring.name = "DeathSealRing"
	var mesh := TorusMesh.new()
	mesh.inner_radius = 0.86
	mesh.outer_radius = 1.0
	mesh.rings = 28
	mesh.ring_segments = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(JADE.r, JADE.g, JADE.b, 0.6)
	mesh.material = mat
	ring.mesh = mesh
	ring.position = base_at + Vector3(0, 0.12, 0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.scale = Vector3(0.5, 0.2, 0.5)
	root.add_child(ring)
	if not root.is_inside_tree():
		return
	var tw := root.create_tween()
	tw.tween_property(ring, "scale", Vector3(4.2, 0.3, 4.2), 1.1).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, 1.1)

static func _sag_parts(parent: Node3D) -> void:
	for arm_name in ["arm_l", "arm_r"]:
		var arm := parent.find_child(arm_name, true, false) as Node3D
		if arm == null or not arm.is_inside_tree():
			continue
		var tw := arm.create_tween()
		tw.tween_interval(0.15)
		tw.tween_property(arm, "rotation:x", arm.rotation.x + 0.4, 0.9).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	var torso := parent.find_child("torso", true, false) as Node3D
	if torso and torso.is_inside_tree():
		var tw_torso := torso.create_tween()
		tw_torso.tween_interval(0.1)
		tw_torso.tween_property(torso, "rotation:z", torso.rotation.z + 0.06, 0.8).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

static func _flicker_seal_out(parent: Node3D, root: Node3D) -> void:
	var weak_point := parent.find_child("weak_point", true, false) as Node3D
	if weak_point == null or not weak_point.is_inside_tree():
		return
	var light := OmniLight3D.new()
	light.light_color = JADE
	light.omni_range = 3.2
	light.light_energy = 2.4
	light.shadow_enabled = false
	weak_point.add_child(light)
	light.position = Vector3(0, 0, 0.05)
	var tw := root.create_tween()
	tw.tween_property(light, "light_energy", 0.1, 1.2).set_trans(Tween.TRANS_SINE)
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
			tw.tween_callback(dark.set.bind("emission_energy_multiplier", 3.0 if i % 2 == 0 else 0.0))
			tw.tween_interval(0.13 + i * 0.08)
		tw.tween_callback(dark.set.bind("emission_energy_multiplier", 0.0))

static func _glow_surfaces(mesh_instance: MeshInstance3D, exposed: bool) -> void:
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	for si in mesh_instance.mesh.get_surface_count():
		var existing := mesh_instance.get_surface_override_material(si) as StandardMaterial3D
		if existing and existing.has_meta("stele_warden_glow"):
			existing.emission_energy_multiplier = 3.2 if exposed else 0.9
			continue
		var base := mesh_instance.mesh.surface_get_material(si) as StandardMaterial3D
		if base == null or not "emit_jade" in String(base.resource_name):
			continue
		var dup: StandardMaterial3D = base.duplicate()
		dup.set_meta("stele_warden_glow", true)
		dup.emission_enabled = true
		dup.emission = JADE
		dup.emission_energy_multiplier = 3.2 if exposed else 0.9
		mesh_instance.set_surface_override_material(si, dup)
