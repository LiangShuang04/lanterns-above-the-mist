extends CharacterBody3D

const SPEED := 5.0
@onready var model: Node3D = $Model
@onready var camera_rig: Node3D = $CameraRig
var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)

# Walk with weight (upgrade 62): the cycle is tied to the distance walked so feet never slide.
var body: Node3D
var parts := {}
var phase := 0.0
var walk := 0.0
var last_cos := 1.0
var time := 0.0
var steps: Pool
var rng := RandomNumberGenerator.new()

func _ready() -> void:
	body = model.get_child(0)
	for n in ["thigh_l", "thigh_r", "shin_l", "shin_r", "torso", "head", "arm_l", "arm_r", "fore_l", "fore_r"]:
		var node := body.find_child(n, true, false) as Node3D
		if node:
			parts[n] = node
	# Chain the separate pieces at their joints: knee under hip, elbow under shoulder.
	for pair in [["shin_l", "thigh_l"], ["shin_r", "thigh_r"], ["fore_l", "arm_l"], ["fore_r", "arm_r"], ["arm_l", "torso"], ["arm_r", "torso"], ["head", "torso"]]:
		if parts.has(pair[0]) and parts.has(pair[1]):
			parts[pair[0]].reparent(parts[pair[1]], true)
	for n in parts:
		parts[n].set_meta("rest", parts[n].transform)
	_dress(body)
	# four footstep voices, so a step never cuts off the one before it
	steps = Pool.new(func():
		var a := AudioStreamPlayer3D.new()
		a.unit_size = 4.0
		return a, 4)
	add_child(steps)

func _physics_process(delta: float) -> void:
	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction := Vector3(input.x, 0.0, input.y).rotated(Vector3.UP, camera_rig.get_yaw())
	velocity.x = direction.x * SPEED
	velocity.z = direction.z * SPEED
	if not is_on_floor():
		velocity.y -= gravity * delta
	else:
		velocity.y = 0.0
	if direction.length_squared() > 0.0001:
		# Imported goggles point along -Z; zero rotation already faces forward.
		var target_yaw := atan2(-direction.x, -direction.z)
		model.rotation.y = lerp_angle(model.rotation.y, target_yaw, 1.0 - exp(-12.0 * delta))
	var before := global_position
	move_and_slide()
	_animate(delta, Vector2(global_position.x - before.x, global_position.z - before.z).length())

func _animate(delta: float, moved: float) -> void:
	time += delta
	if parts.size() < 10:
		return
	var speed := moved / maxf(delta, 1e-5)
	walk = move_toward(walk, clampf(speed / SPEED, 0.0, 1.0), delta / 0.25)
	var stride := lerpf(0.7, 1.1, clampf(speed / SPEED, 0.0, 1.0)) * 2.0  # one cycle = two steps
	phase = fmod(phase + moved / stride * TAU, TAU)
	var s := sin(phase)
	var c := cos(phase)
	var b := walk
	var breath := sin(time * 1.6) * 0.012
	_pose("thigh_l", Vector3(s * 0.55 * b, 0, 0))
	_pose("thigh_r", Vector3(-s * 0.55 * b, 0, 0))
	_pose("shin_l", Vector3(-b * (0.12 + 0.95 * maxf(0.0, c)), 0, 0))
	_pose("shin_r", Vector3(-b * (0.12 + 0.95 * maxf(0.0, -c)), 0, 0))
	_pose("torso", Vector3(-0.11 * b + breath, s * 0.08 * b, 0))
	_pose("head", Vector3(0.08 * b - breath, -s * 0.06 * b, 0))
	_pose("arm_l", Vector3(-s * 0.45 * b, 0, -0.07))
	_pose("arm_r", Vector3(s * 0.45 * b, 0, 0.07))
	_pose("fore_l", Vector3(0.12 + b * (0.30 + 0.30 * maxf(0.0, -s)), 0, 0))
	_pose("fore_r", Vector3(0.12 + b * (0.30 + 0.30 * maxf(0.0, s)), 0, 0))
	# the hip drops at each contact (legs furthest apart)
	body.position.y = -absf(s) * 0.03 * b
	# a footstep at each contact
	if signf(c) != signf(last_cos) and b > 0.4 and not Ambience.steps.is_empty():
		var voice := steps.take() as AudioStreamPlayer3D
		voice.stream = Ambience.steps[rng.randi() % Ambience.steps.size()]
		voice.pitch_scale = rng.randf_range(0.92, 1.08)
		voice.volume_db = -10.0 + rng.randf_range(-2.0, 2.0)
		voice.play()
	last_cos = c

func _pose(n: String, rot: Vector3) -> void:
	var p: Node3D = parts[n]
	var rest: Transform3D = p.get_meta("rest")
	p.transform = Transform3D(rest.basis * Basis.from_euler(rot), rest.origin)

## Cloth with weave (37): the sculpt's colours stay, the scanned weave gives the light
## something to break on.
func _dress(root: Node) -> void:
	var weave := {"coat": "cotton_jersey", "trousers": "denim_fabric", "scarf": "cotton_jersey", "wrap": "cotton_jersey", "canvas": "cotton_jersey", "bedroll": "cotton_jersey"}
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i) as StandardMaterial3D
			if m == null or not weave.has(m.resource_name):
				continue
			var slug: String = weave[m.resource_name]
			var path := "res://assets/polyhaven/textures/%s/%s_nor_gl_1k.jpg" % [slug, slug]
			if not ResourceLoader.exists(path):
				continue
			var d: StandardMaterial3D = m.duplicate()
			d.normal_enabled = true
			d.normal_texture = load(path)
			d.normal_scale = 0.8
			d.uv1_triplanar = true
			d.uv1_scale = Vector3.ONE / 0.3
			d.roughness = 0.95
			mi.set_surface_override_material(i, d)
