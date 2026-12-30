class_name WeaponImpacts
extends Node3D
## Fixed pool: no nodes allocated on hit, deterministic return even headless.
const POOL_SIZE := 12
const LIFETIME := 0.38
var pool: Array[GPUParticles3D] = []
var remaining: Array[float] = []

func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	for i in POOL_SIZE:
		var p := GPUParticles3D.new()
		p.name = "Impact%02d" % i
		p.emitting = false
		p.one_shot = true
		p.explosiveness = 1.0
		p.amount = 18
		p.lifetime = LIFETIME
		p.local_coords = false
		p.visibility_aabb = AABB(Vector3.ONE * -2, Vector3.ONE * 4)
		var process := ParticleProcessMaterial.new()
		process.direction = Vector3.UP
		process.spread = 65.0
		process.initial_velocity_min = 0.6
		process.initial_velocity_max = 2.3
		process.gravity = Vector3(0, -4, 0)
		p.process_material = process
		var shape := SphereMesh.new()
		shape.radius = 0.008
		shape.height = 0.016
		shape.radial_segments = 6
		shape.rings = 3
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.vertex_color_use_as_albedo = true
		shape.material = mat
		p.draw_pass_1 = shape
		add_child(p)
		pool.append(p)
		remaining.append(0.0)

func burst(point: Vector3, impact: String, faction: String) -> GPUParticles3D:
	var index := remaining.find(0.0)
	if index < 0:
		return null # Saturation drops a burst instead of stealing a visible one.
	var effect := "dust"
	if faction in ["construct", "machine", "robot"] or impact in ["metal", "spark", "sparks", "shock"]:
		effect = "sparks"
	elif faction in ["raider", "human", "mutant", "beast", "feral", "wildlife"] or impact in ["flesh", "blood", "slash", "pierce"]:
		effect = "blood"
	var p := pool[index]
	var mat := p.process_material as ParticleProcessMaterial
	mat.color = Color(1, 0.63, 0.17) if effect == "sparks" else (Color(0.34, 0.035, 0.02) if effect == "blood" else Color(0.47, 0.39, 0.27))
	mat.scale_min = 0.7 if effect == "sparks" else 1.2
	mat.scale_max = 1.3 if effect == "sparks" else 2.7
	p.set_meta("effect_kind", effect)
	p.global_position = point
	remaining[index] = LIFETIME + 0.08
	p.restart()
	p.emitting = true
	return p

func _process(delta: float) -> void:
	for i in remaining.size():
		if remaining[i] > 0:
			remaining[i] = maxf(0, remaining[i] - delta)
			if remaining[i] == 0:
				pool[i].emitting = false

func active_count() -> int:
	var count := 0
	for t in remaining:
		if t > 0:
			count += 1
	return count
