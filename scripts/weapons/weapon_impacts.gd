class_name WeaponImpacts
extends Node3D
## Fixed pools (no nodes/resources allocated on hit): 12 particle emitters (sparks/blood/dust
## sub-pools), one pooled OmniLight3D flash for sparks, and 24 pooled ground Decals.
const POOL_SIZE := 12
const LIFETIME := 0.6
const FLASH_TIME := 0.06
const DECAL_POOL_SIZE := 24
const DECAL_LIFETIME := 4.0
const DECAL_FADE := 1.5
const SUB_POOL_COUNTS := {"sparks": 5, "blood": 4, "dust": 3}
var pool: Array[GPUParticles3D] = []
var sub_pools := {}
var remaining: Array[float] = []
var flash_light: OmniLight3D
var flash_left := 0.0
var decals: Array[Decal] = []
var decal_remaining: Array[float] = []
var decal_base_alpha: Array[float] = []
var decal_textures := {}
var _decal_ray := PhysicsRayQueryParameters3D.new()
var _decal_rng := RandomNumberGenerator.new()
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
	_build_decals()

func _build_decals() -> void:
	decal_textures["blood"] = _make_splat_texture("blood")
	decal_textures["scorch"] = _make_splat_texture("scorch")
	decal_textures["dust"] = _make_splat_texture("dust")
	_decal_ray.collision_mask = 1
	_decal_rng.seed = 1337
	for i in DECAL_POOL_SIZE:
		var d := Decal.new()
		d.name = "ImpactDecal%02d" % i
		d.size = Vector3(0.7, 0.5, 0.7)
		d.texture_albedo = decal_textures["scorch"]
		d.upper_fade = 0.7
		d.lower_fade = 0.7
		d.normal_fade = 0.5
		d.modulate = Color(1, 1, 1, 0)
		d.visible = false
		d.set_meta("decal_kind", "")
		add_child(d)
		decals.append(d)
		decal_remaining.append(0.0)
		decal_base_alpha.append(1.0)

func _make_splat_texture(kind: String) -> ImageTexture:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			var u := (float(x) + 0.5) / 64.0 * 2.0 - 1.0
			var v := (float(y) + 0.5) / 64.0 * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var ang := atan2(v, u)
			var edge := 0.72 + 0.09 * sin(ang * 5.0 + 1.3) + 0.05 * sin(ang * 11.0 - 0.7)
			var a := clampf((edge - r) / 0.16, 0.0, 1.0)
			var col := Color(0, 0, 0, 0)
			match kind:
				"blood":
					var speck := 0.85 + 0.15 * sin(ang * 9.0 + r * 12.0)
					col = Color(0.36, 0.018, 0.012, a * 0.92 * speck)
				"scorch":
					var ring := clampf((r - 0.18) / 0.45, 0.0, 1.0)
					col = Color(0.05, 0.045, 0.04, a * 0.85).lerp(Color(0.20, 0.11, 0.055, a * 0.65), ring)
				_:
					col = Color(0.55, 0.47, 0.36, a * 0.45)
			img.set_pixel(x, y, col)
	if kind == "blood":
		for spot in [Vector2(0.72, 0.15), Vector2(-0.66, 0.32), Vector2(0.28, -0.74), Vector2(-0.35, -0.62), Vector2(0.80, -0.42)]:
			var center: Vector2 = spot
			for y in 64:
				for x in 64:
					var u := (float(x) + 0.5) / 64.0 * 2.0 - 1.0
					var v := (float(y) + 0.5) / 64.0 * 2.0 - 1.0
					var sd := Vector2(u, v).distance_to(center)
					if sd < 0.06:
						var sa := clampf((0.06 - sd) / 0.025, 0.0, 1.0)
						var prev := img.get_pixel(x, y)
						if sa > prev.a:
							img.set_pixel(x, y, Color(0.36, 0.018, 0.012, sa * 0.9))
	return ImageTexture.create_from_image(img)

func _spawn_decal(point: Vector3, effect: String) -> Decal:
	var index := -1
	for i in decal_remaining.size():
		if decal_remaining[i] == 0.0:
			index = i
			break
	if index < 0:
		return null
	var kind := "blood" if effect == "blood" else ("dust" if effect == "dust" else "scorch")
	var ground := Vector3(point.x, 0.0, point.z)
	var normal := Vector3.UP
	if is_inside_tree() and get_world_3d():
		_decal_ray.from = point + Vector3.UP * 1.5
		_decal_ray.to = point - Vector3.UP * 4.0
		var hit := get_world_3d().direct_space_state.intersect_ray(_decal_ray)
		if not hit.is_empty():
			ground = hit.position
			normal = hit.normal
	var up := normal.normalized()
	var ref := Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT
	var x_axis := ref.cross(up).normalized()
	var z_axis := x_axis.cross(up).normalized()
	var basis := Basis(x_axis, up, z_axis).rotated(up, _decal_rng.randf_range(0.0, TAU))
	var footprint := 0.62 + _decal_rng.randf_range(0.0, 0.30)
	var d := decals[index]
	d.size = Vector3(footprint, 0.5, footprint)
	d.texture_albedo = decal_textures[kind]
	d.set_meta("decal_kind", kind)
	var alpha := 0.9 if kind == "blood" else (0.78 if kind == "scorch" else 0.45)
	d.modulate = Color(1, 1, 1, alpha)
	d.global_transform = Transform3D(basis, ground + up * 0.14)
	d.visible = true
	decal_remaining[index] = DECAL_LIFETIME
	decal_base_alpha[index] = alpha
	return d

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
	_spawn_decal(point, effect)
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
	for i in decals.size():
		if decal_remaining[i] > 0:
			decal_remaining[i] = maxf(0, decal_remaining[i] - delta)
			if decal_remaining[i] == 0:
				decals[i].visible = false
				decals[i].modulate = Color(1, 1, 1, 0)
			else:
				var fade := clampf(decal_remaining[i] / DECAL_FADE, 0.0, 1.0)
				var mod := decals[i].modulate
				mod.a = decal_base_alpha[i] * fade
				decals[i].modulate = mod

func active_count() -> int:
	var count := 0
	for t in remaining:
		if t > 0:
			count += 1
	return count

func active_decal_count() -> int:
	var count := 0
	for t in decal_remaining:
		if t > 0:
			count += 1
	return count
