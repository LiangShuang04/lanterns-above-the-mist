class_name WeaponImpacts
extends Node3D
## Fixed pools (no nodes/resources allocated on hit): 12 particle emitters reconfigured per
## effect kind (sparks / blood / dust) plus one pooled OmniLight3D flash for sparks.
const POOL_SIZE := 12
const LIFETIME := 0.6
const FLASH_TIME := 0.06
const SUB_POOL_COUNTS := {"sparks": 5, "blood": 4, "dust": 3}
var pool: Array[GPUParticles3D] = []
var sub_pools := {}
var remaining: Array[float] = []
var flash_light: OmniLight3D
var flash_left := 0.0
var _meshes := {}
var _processes := {}
const _AMOUNTS := {"sparks": 24, "blood": 16, "dust": 10}
const _LIFETIMES := {"sparks": 0.35, "blood": 0.5, "dust": 0.6}

func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	_build_effects()
	var slot := 0
	for kind in ["sparks", "blood", "dust"]:
		sub_pools[kind] = []
		for j in int(SUB_POOL_COUNTS[kind]):
			var p := GPUParticles3D.new()
			p.name = "Impact_%s_%02d" % [kind, j]
			p.emitting = false
			p.one_shot = true
			p.explosiveness = 1.0
			p.local_coords = false
			p.visibility_aabb = AABB(Vector3.ONE * -4.0, Vector3.ONE * 8.0)
			p.process_material = _processes[kind]
			p.draw_pass_1 = _meshes[kind]
			p.amount = int(_AMOUNTS[kind])
			p.lifetime = float(_LIFETIMES[kind])
			p.set_meta("effect_kind", kind)
			p.set_meta("pool_index", slot)
			add_child(p)
			pool.append(p)
			remaining.append(0.0)
			sub_pools[kind].append(p)
			slot += 1
	flash_light = OmniLight3D.new()
	flash_light.name = "ImpactFlash"
	flash_light.light_color = Color(1.0, 0.72, 0.38)
	flash_light.light_energy = 2.0
	flash_light.omni_range = 2.0
	flash_light.shadow_enabled = false
	flash_light.visible = false
	add_child(flash_light)

func _build_effects() -> void:
	# --- sparks: 24 aligned streaks, hot HDR orange-white
	var spark_material := StandardMaterial3D.new()
	spark_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	spark_material.albedo_color = Color(1.0, 0.78, 0.42)
	spark_material.emission_enabled = true
	spark_material.emission = Color(1.0, 0.62, 0.22)
	spark_material.emission_energy_multiplier = 5.0
	spark_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var spark_mesh := QuadMesh.new()
	spark_mesh.size = Vector2(0.012, 0.09)
	spark_mesh.material = spark_material
	var spark_process := ParticleProcessMaterial.new()
	spark_process.direction = Vector3.UP
	spark_process.spread = 70.0
	spark_process.initial_velocity_min = 3.0
	spark_process.initial_velocity_max = 7.0
	spark_process.gravity = Vector3(0, -9, 0)
	spark_process.particle_flag_align_y = true
	spark_process.scale_min = 0.8
	spark_process.scale_max = 1.2
	spark_process.scale_curve = _curve_texture([Vector2(0, 1), Vector2(1, 0)])
	_meshes["sparks"] = spark_mesh
	_processes["sparks"] = spark_process

	# --- blood: 16 dark, non-glowing droplets 0.02-0.04 m across
	var blood_material := StandardMaterial3D.new()
	blood_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	blood_material.albedo_color = Color(0.34, 0.035, 0.02)
	blood_material.emission_enabled = false
	blood_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var blood_mesh := SphereMesh.new()
	blood_mesh.radius = 0.015
	blood_mesh.height = 0.03
	blood_mesh.radial_segments = 6
	blood_mesh.rings = 3
	blood_mesh.material = blood_material
	var blood_process := ParticleProcessMaterial.new()
	blood_process.direction = Vector3.UP
	blood_process.spread = 55.0
	blood_process.initial_velocity_min = 1.2
	blood_process.initial_velocity_max = 3.0
	blood_process.gravity = Vector3(0, -9, 0)
	blood_process.scale_min = 0.7
	blood_process.scale_max = 1.3
	_meshes["blood"] = blood_mesh
	_processes["blood"] = blood_process

	# --- dust: 10 soft billboard puffs 0.12-0.25 m, drifting up and fading out
	var dust_material := StandardMaterial3D.new()
	dust_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dust_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dust_material.albedo_color = Color(0.55, 0.47, 0.36, 0.35)
	dust_material.albedo_texture = _soft_puff_texture()
	dust_material.vertex_color_use_as_albedo = true
	dust_material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	dust_material.billboard_keep_scale = true
	dust_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var dust_mesh := QuadMesh.new()
	dust_mesh.size = Vector2(0.18, 0.18)
	dust_mesh.material = dust_material
	var dust_process := ParticleProcessMaterial.new()
	dust_process.direction = Vector3.UP
	dust_process.spread = 35.0
	dust_process.initial_velocity_min = 0.2
	dust_process.initial_velocity_max = 0.5
	dust_process.gravity = Vector3(0, 0.18, 0)
	dust_process.scale_min = 0.7
	dust_process.scale_max = 1.4
	dust_process.alpha_curve = _curve_texture([Vector2(0, 1), Vector2(0.55, 0.7), Vector2(1, 0)])
	_meshes["dust"] = dust_mesh
	_processes["dust"] = dust_process

func _soft_puff_texture() -> GradientTexture2D:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 1.0])
	grad.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	var tex := GradientTexture2D.new()
	tex.width = 64
	tex.height = 64
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.gradient = grad
	return tex

func _curve_texture(points: Array) -> CurveTexture:
	var curve := Curve.new()
	curve.min_value = 0.0
	curve.max_value = 1.0
	for p in points:
		var point: Vector2 = p
		curve.add_point(point)
	var tex := CurveTexture.new()
	tex.curve = curve
	return tex

func effect_kind(impact: String, faction: String) -> String:
	if faction == "construct" or impact in ["metal", "spark", "sparks", "shock"]:
		return "sparks"
	if faction in ["raider", "ghoul", "beast"] or impact in ["flesh", "blood", "slash", "pierce"]:
		return "blood"
	return "dust"

func burst(point: Vector3, impact: String, faction: String) -> GPUParticles3D:
	var effect := effect_kind(impact, faction)
	var chosen: GPUParticles3D = null
	var index := -1
	for raw in sub_pools[effect]:
		var candidate := raw as GPUParticles3D
		var candidate_index := int(candidate.get_meta("pool_index"))
		if remaining[candidate_index] == 0.0:
			chosen = candidate
			index = candidate_index
			break
	if chosen == null:
		return null # Saturation drops a burst instead of stealing another kind's emitter.
	chosen.global_position = point
	remaining[index] = float(chosen.lifetime) + 0.08
	if effect == "sparks":
		flash_light.global_position = point
		flash_light.light_energy = 2.0
		flash_light.visible = true
		flash_left = FLASH_TIME
	chosen.restart()
	chosen.emitting = true
	return chosen

func _process(delta: float) -> void:
	for i in remaining.size():
		if remaining[i] > 0:
			remaining[i] = maxf(0, remaining[i] - delta)
			if remaining[i] == 0:
				pool[i].emitting = false
	if flash_left > 0:
		flash_left = maxf(0, flash_left - delta)
		if flash_left == 0:
			flash_light.visible = false

func active_count() -> int:
	var count := 0
	for t in remaining:
		if t > 0:
			count += 1
	return count
