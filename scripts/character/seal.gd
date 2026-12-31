class_name ThreeStrokeSeal
extends Node3D
## Three-Stroke Seal: a perfect dodge paints one glowing brush stroke, marks the
## attacker and gives a short slow-motion beat. The third stroke releases spirit
## lightning at every marked living enemy through their normal take_hit path.

signal stroke_painted(count: int, attacker: Node3D)
signal seal_released(targets: Array)

const WINDOW := 0.3
const FADE_TIME := 8.0
const SLOW_SCALE := 0.35
const SLOW_SECONDS := 0.16
const STROKE_DAMAGE := 30.0
const STROKE_COUNT := 3
const ELEMENT := "lightning"
const STROKE_COLOR := Color(1.0, 0.78, 0.35, 0.95)
const INDICATOR_RADIUS := 0.55
const INDICATOR_Y := 0.07
const BURST_COLOR := Color(0.72, 1.0, 0.86, 1.0)
const BURST_CORE := Color(0.96, 1.0, 0.98, 1.0)
const BURST_TIME := 0.35
const SHAPES_PATH := "res://scripts/enemies/attack_shapes.gd"

static var _arg_counts := {}

var player: Node3D
var strokes := 0
var marks: Array = []
var stroke_clock := 0.0
var slow_left := 0.0
var _time_slowed := false
var _restore_scale := 1.0
var _toast_shown := false
var _world_strokes: Array = []
var _mark_visuals: Array = []
var _indicator: Node3D
var _indicator_strokes: Array = []
var _spark_tex: GradientTexture2D

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	player = get_parent() as Node3D
	if is_instance_valid(player) and player.has_signal("dodge_started") and not player.dodge_started.is_connected(_on_dodge_started):
		player.dodge_started.connect(_on_dodge_started)
	var vitals := Game.vitals()
	if vitals != null and not vitals.died.is_connected(_on_player_died):
		vitals.died.connect(_on_player_died)
	_build_indicator()

func _exit_tree() -> void:
	_restore_time()
	for node in _world_strokes:
		if is_instance_valid(node):
			if (node as Node).get_parent() == null:
				(node as Node).free()
			else:
				(node as Node).queue_free()
	_world_strokes.clear()
	for mark in _mark_visuals:
		if is_instance_valid(mark):
			if (mark as Node).get_parent() == null:
				(mark as Node).free()
			else:
				(mark as Node).queue_free()
	_mark_visuals.clear()
	if _indicator != null and is_instance_valid(_indicator):
		if _indicator.get_parent() == null:
			_indicator.free()
		else:
			_indicator.queue_free()
	_indicator = null
	_indicator_strokes.clear()

func _notification(what: int) -> void:
	if what == NOTIFICATION_PAUSED or what == NOTIFICATION_PREDELETE:
		_restore_time()

func _physics_process(delta: float) -> void:
	_follow_player()
	if not is_inside_tree() or get_tree().paused:
		_restore_time()
		return
	if slow_left > 0.0:
		var real_delta := delta / maxf(Engine.time_scale, 0.001)
		slow_left -= real_delta
		if slow_left <= 0.0:
			_restore_time()
	if strokes > 0:
		stroke_clock -= delta
		if stroke_clock <= 0.0:
			_clear_strokes(true)

func _on_player_died() -> void:
	_restore_time()

func _on_dodge_started(_air: bool, _direction: Vector3) -> void:
	if not is_instance_valid(player):
		return
	var vitals := Game.vitals()
	if vitals != null and vitals.dead:
		return
	var threat := _find_threat()
	if threat == null:
		return
	_paint(threat)

func is_time_slowed() -> bool:
	return _time_slowed

func indicator_count() -> int:
	var shown := 0
	for stroke in _indicator_strokes:
		if stroke is Node3D and (stroke as Node3D).visible:
			shown += 1
	return shown

func _paint(attacker: Node3D) -> void:
	strokes += 1
	stroke_clock = FADE_TIME
	if not marks.has(attacker):
		marks.append(attacker)
		_add_mark_visual(attacker)
	var dir := Vector3.FORWARD
	if attacker is Node3D and is_instance_valid(player) and (attacker as Node3D).is_inside_tree() and player.is_inside_tree():
		var off := (attacker as Node3D).global_position - player.global_position
		off.y = 0.0
		if off.length_squared() > 0.001:
			dir = off.normalized()
	_paint_world_stroke(dir)
	_update_indicator()
	_start_slow()
	_show_first_toast()
	stroke_painted.emit(strokes, attacker)
	if strokes >= STROKE_COUNT:
		_release_seal()
		_clear_strokes(false)

func _start_slow() -> void:
	if not _time_slowed:
		_restore_scale = Engine.time_scale
		_time_slowed = true
		Engine.time_scale = SLOW_SCALE
	slow_left = SLOW_SECONDS

func _restore_time() -> void:
	if not _time_slowed:
		slow_left = 0.0
		return
	_time_slowed = false
	slow_left = 0.0
	Engine.time_scale = _restore_scale
	_restore_scale = 1.0

func _show_first_toast() -> void:
	if _toast_shown or not is_instance_valid(player):
		return
	_toast_shown = true
	var hands := player.get_node_or_null("Interactor")
	if hands == null and is_inside_tree():
		var tree := get_tree()
		if tree != null and tree.current_scene != null:
			hands = tree.current_scene.get_node_or_null("Player/Interactor")
	if hands != null and hands.has_method("show_toast"):
		hands.call("show_toast", "Perfect dodge! Three strokes of the seal call spirit lightning.")

func _clear_strokes(fade: bool) -> void:
	strokes = 0
	marks.clear()
	stroke_clock = 0.0
	_update_indicator()
	for node in _world_strokes:
		if is_instance_valid(node):
			if fade:
				_fade_out(node as Node3D)
			else:
				(node as Node).queue_free()
	_world_strokes.clear()
	for mark in _mark_visuals:
		if is_instance_valid(mark):
			(mark as Node).queue_free()
	_mark_visuals.clear()

func _fade_out(node: Node3D) -> void:
	var mat := node.material_override as StandardMaterial3D
	if mat == null:
		node.queue_free()
		return
	var tw := node.create_tween()
	tw.tween_property(mat, "albedo_color", Color(STROKE_COLOR.r, STROKE_COLOR.g, STROKE_COLOR.b, 0.0), 0.4)
	tw.tween_callback(node.queue_free)

func _release_seal() -> void:
	var from := Vector3.ZERO
	if is_instance_valid(player) and player.is_inside_tree():
		from = player.global_position
	elif is_inside_tree():
		from = global_position
	var targets: Array = []
	for m in marks:
		if not is_instance_valid(m) or not (m is Node3D) or not m.has_method("take_hit"):
			continue
		var hp: Variant = m.get("health")
		if hp != null and float(hp) <= 0.0:
			continue
		targets.append(m)
	for e in targets:
		_strike(e as Node3D, from)
	_seal_burst(targets, from)
	seal_released.emit(targets)

func _strike(enemy: Node3D, from: Vector3) -> void:
	if not enemy.is_inside_tree():
		return
	var away := enemy.global_position - from
	away.y = 0.0
	if away.length_squared() < 0.0001:
		away = Vector3.FORWARD
	var force := away.normalized() * 2.0 + Vector3.UP * 0.5
	var point: Variant = Vector3.INF
	var weak := enemy.find_child("weak_point", true, false) as Node3D
	if weak != null and weak.is_inside_tree():
		point = weak.global_position
	var count := _take_hit_args(enemy)
	match count:
		0, 1:
			enemy.call("take_hit", STROKE_DAMAGE)
		2:
			enemy.call("take_hit", STROKE_DAMAGE, from)
		3:
			enemy.call("take_hit", STROKE_DAMAGE, from, force)
		4:
			enemy.call("take_hit", STROKE_DAMAGE, from, force, point)
		_:
			enemy.call("take_hit", STROKE_DAMAGE, from, force, point, ELEMENT)

func _take_hit_args(enemy: Object) -> int:
	var script := enemy.get_script() as Script
	if script != null and _arg_counts.has(script):
		return int(_arg_counts[script])
	var count := 2
	for method in enemy.get_method_list():
		if str(method.get("name", "")) == "take_hit":
			count = (method.get("args", []) as Array).size()
			break
	if script != null:
		_arg_counts[script] = count
	return count

func _find_threat() -> Node3D:
	if not is_inside_tree() or not is_instance_valid(player) or not player.is_inside_tree():
		return null
	var ppos := player.global_position
	var best: Node3D = null
	var best_time := WINDOW + 0.0001
	for e in get_tree().get_nodes_in_group("enemy"):
		if not is_instance_valid(e) or not (e is Node3D):
			continue
		if not e.has_method("take_hit"):
			continue
		var hp: Variant = e.get("health")
		if hp == null or float(hp) <= 0.0:
			continue
		if not _would_hit_player(e as Node3D, ppos):
			continue
		var t := _time_to_hit(e as Node3D, ppos)
		if t < 0.0 or t > WINDOW:
			continue
		if t < best_time:
			best_time = t
			best = e as Node3D
	var debris: Variant = _find_debris_threat(ppos)
	if debris != null:
		var dt := float(debris.get("time", INF))
		if debris.get("attacker") is Node3D and dt < best_time:
			best_time = dt
			best = debris.get("attacker") as Node3D
	return best

func _time_to_hit(e: Node3D, ppos: Vector3) -> float:
	var state := str(e.get("state")) if e.get("state") != null else ""
	var raw_time: Variant = e.get("state_time")
	var elapsed := float(raw_time) if raw_time != null else 0.0
	if state == "windup":
		var duration := 0.6
		if e.has_method("windup_duration"):
			duration = float(e.call("windup_duration"))
		else:
			var data: Variant = e.get("data")
			if data is Dictionary:
				duration = float((data as Dictionary).get("windup", 0.6))
		return maxf(duration - elapsed, 0.0)
	if state == "attack":
		return _attack_time_to_hit(e, ppos, elapsed)
	return -1.0

func _attack_time_to_hit(e: Node3D, ppos: Vector3, elapsed: float) -> float:
	var current: Variant = e.get("current_attack")
	var attack_name := str(current) if current != null else ""
	if attack_name == "" or not e.has_method("attack_data"):
		return -1.0
	var attack: Variant = e.call("attack_data", attack_name)
	if not (attack is Dictionary) or (attack as Dictionary).is_empty():
		return -1.0
	var resolved: Variant = e.get("attack_resolved")
	if resolved is bool and bool(resolved):
		return -1.0
	var shapes: Variant = _shapes()
	var cfg: Dictionary = {}
	if shapes != null:
		var enemy_id := str(e.get("enemy_id")) if e.get("enemy_id") != null else ""
		cfg = shapes.call("config", enemy_id, attack_name, attack)
	var shape := str(cfg.get("shape", "arc"))
	var active := 0.2
	if e.has_method("active_duration"):
		active = float(e.call("active_duration"))
	else:
		active = maxf(float((attack as Dictionary).get("active", 0.2)), 0.05)
	var remaining := -1.0
	if shape == "projectile":
		remaining = active - elapsed
	elif shape == "ring":
		var origin_value: Variant = e.get("attack_origin")
		var origin: Vector3 = origin_value if origin_value is Vector3 else (e.global_position if e.is_inside_tree() else ppos)
		var offset := ppos - origin
		offset.y = 0.0
		var reach := float((attack as Dictionary).get("range", _attack_range(e, attack_name)))
		var start_r := float(cfg.get("start_radius", 0.4))
		var progress := 1.0
		if reach > start_r + 0.001:
			progress = clampf((offset.length() - start_r) / (reach - start_r), 0.0, 1.0)
		remaining = progress * active - elapsed
	if remaining < -0.05:
		return -1.0
	return maxf(remaining, 0.0)

func _would_hit_player(e: Node3D, ppos: Vector3) -> bool:
	var attack_name := str(e.get("current_attack")) if e.get("current_attack") != null else ""
	var attack: Dictionary = {}
	if attack_name != "" and e.has_method("attack_data"):
		var raw: Variant = e.call("attack_data", attack_name)
		if raw is Dictionary:
			attack = raw
	var reach := float(attack.get("range", _attack_range(e, attack_name)))
	var offset := Vector3.ZERO
	var shape := "arc"
	if not attack.is_empty():
		var shapes: Variant = _shapes()
		if shapes != null:
			var enemy_id := str(e.get("enemy_id")) if e.get("enemy_id") != null else ""
			var cfg: Dictionary = shapes.call("config", enemy_id, attack_name, attack)
			shape = str(cfg.get("shape", "arc"))
			if shape == "leap":
				var target_value: Variant = e.get("attack_target_point")
				var target: Vector3 = target_value if target_value is Vector3 else ppos
				offset = ppos - target
				offset.y = 0.0
				return offset.length() <= float(cfg.get("radius", 2.4)) + 0.5
			elif shape == "ring":
				var origin_value: Variant = e.get("attack_origin")
				var origin: Vector3 = origin_value if origin_value is Vector3 else (e.global_position if e.is_inside_tree() else ppos)
				offset = ppos - origin
				offset.y = 0.0
				return offset.length() <= reach + 0.5
	offset = ppos - (e.global_position if e.is_inside_tree() else ppos)
	offset.y = 0.0
	return offset.length() <= reach + 0.6

func _attack_range(e: Node3D, attack_name: String) -> float:
	var data: Variant = e.get("data")
	var reach := 2.0
	if data is Dictionary:
		reach = float((data as Dictionary).get("attack_range", 2.0))
		var attacks: Variant = (data as Dictionary).get("attacks")
		if attacks is Array:
			for entry in attacks:
				if entry is Dictionary and str((entry as Dictionary).get("name", "")) == attack_name:
					reach = float((entry as Dictionary).get("range", reach))
					break
	return reach

func _find_debris_threat(ppos: Vector3) -> Variant:
	var world := _world()
	if world == null or not world.is_inside_tree():
		return null
	var container := world.get_node_or_null("Enemies")
	if container == null and is_inside_tree() and get_tree().current_scene != null:
		container = get_tree().current_scene.get_node_or_null("Enemies")
	if container == null:
		return null
	var target := ppos + Vector3.UP * 0.8
	for child in container.get_children():
		if not is_instance_valid(child) or not (child is Node3D) or not (child as Node3D).is_inside_tree():
			continue
		if child.has_method("take_hit"):
			continue
		var velocity_value: Variant = child.get("velocity")
		var shooter: Variant = child.get("shooter")
		if not (velocity_value is Vector3) or shooter == null:
			continue
		var vel: Vector3 = velocity_value
		var speed := vel.length()
		if speed < 0.5:
			continue
		var rel := target - (child as Node3D).global_position
		var along := rel.dot(vel) / speed
		if along < 0.0:
			continue
		var t := along / speed
		if t > WINDOW:
			continue
		var closest := (child as Node3D).global_position + vel.normalized() * along
		if closest.distance_to(target) > 0.9:
			continue
		if not is_instance_valid(shooter) or not (shooter is Node3D) or not shooter.has_method("take_hit"):
			continue
		var hp: Variant = shooter.get("health")
		if hp != null and float(hp) <= 0.0:
			continue
		return {"attacker": shooter, "time": t}
	return null

func _shapes() -> Variant:
	if ResourceLoader.exists(SHAPES_PATH):
		return load(SHAPES_PATH)
	return null

func _world() -> Node3D:
	if is_instance_valid(player):
		var parent := player.get_parent()
		if parent is Node3D:
			return parent as Node3D
	if is_inside_tree() and get_tree().current_scene is Node3D:
		return get_tree().current_scene as Node3D
	return null

func _seal_burst(targets: Array, from: Vector3) -> void:
	var world := _world()
	if world == null or not world.is_inside_tree():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Time.get_ticks_usec())
	_flare_glyph(world, from)
	for e in targets:
		if is_instance_valid(e) and e is Node3D and (e as Node3D).is_inside_tree():
			var target: Vector3 = (e as Node3D).global_position
			_sky_bolt(world, target, rng)
			_flash_light(world, target + Vector3.UP * 1.2)
			_spark_burst(world, target + Vector3.UP * 1.0)

func _attach(world: Node3D, node: Node) -> bool:
	if world == null or not is_instance_valid(world) or not world.is_inside_tree() or not is_inside_tree():
		if not node.is_inside_tree():
			node.free()
		return false
	world.add_child(node)
	if not node.is_inside_tree():
		node.free()
		return false
	return true

func _sky_bolt(world: Node3D, target: Vector3, rng: RandomNumberGenerator) -> void:
	var bottom := target + Vector3.UP * 1.0
	var top := bottom + Vector3(rng.randf_range(-1.6, 1.6), 14.0, rng.randf_range(-1.6, 1.6))
	var points := PackedVector3Array()
	var steps := 11
	for i in steps + 1:
		var t := float(i) / float(steps)
		var p := top.lerp(bottom, t)
		if i > 0 and i < steps:
			var wobble := 1.0 - t * 0.3
			p += Vector3(rng.randf_range(-0.55, 0.55) * wobble, 0.0, rng.randf_range(-0.55, 0.55) * wobble)
		points.append(p)
	var cam_pos := Vector3(0.0, 2.0, 5.0)
	var has_cam := false
	if is_inside_tree():
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			cam_pos = cam.global_position
			has_cam = true
	var outer := MeshInstance3D.new()
	outer.name = "SealBolt"
	outer.mesh = _camera_ribbon_mesh(points, 0.5, cam_pos, has_cam)
	outer.material_override = _additive_material(Color(BURST_COLOR, 0.75))
	outer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if not _attach(world, outer):
		return
	_fade_node(outer, outer.material_override as StandardMaterial3D, BURST_TIME)
	var core := MeshInstance3D.new()
	core.name = "SealBoltCore"
	core.mesh = _camera_ribbon_mesh(points, 0.2, cam_pos, has_cam)
	core.material_override = _additive_material(BURST_CORE)
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if not _attach(world, core):
		return
	_fade_node(core, core.material_override as StandardMaterial3D, BURST_TIME)
	var fork_start := int(steps * 0.45)
	var fork_pts := PackedVector3Array()
	var fork_origin := points[fork_start]
	var fork_dir := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.7, -0.2), rng.randf_range(-1.0, 1.0)).normalized()
	for k in 5:
		var ft := float(k) / 4.0
		fork_pts.append(fork_origin + fork_dir * 1.5 * ft + Vector3(rng.randf_range(-0.18, 0.18), rng.randf_range(-0.18, 0.18), rng.randf_range(-0.18, 0.18)) * ft)
	var fork := MeshInstance3D.new()
	fork.name = "SealBoltFork"
	fork.mesh = _camera_ribbon_mesh(fork_pts, 0.16, cam_pos, has_cam)
	fork.material_override = _additive_material(Color(BURST_COLOR, 0.7))
	fork.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if _attach(world, fork):
		_fade_node(fork, fork.material_override as StandardMaterial3D, BURST_TIME)

func _flash_light(world: Node3D, at: Vector3) -> void:
	var light := OmniLight3D.new()
	light.name = "SealFlash"
	light.light_color = Color(0.78, 1.0, 0.9)
	light.light_energy = 6.0
	light.omni_range = 8.0
	light.omni_attenuation = 1.6
	light.shadow_enabled = false
	if not _attach(world, light):
		return
	light.global_position = at
	var tw := light.create_tween()
	tw.tween_property(light, "light_energy", 0.0, BURST_TIME).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_callback(light.queue_free)

func _spark_burst(world: Node3D, at: Vector3) -> void:
	var sparks := CPUParticles3D.new()
	sparks.name = "SealSparks"
	sparks.amount = 16
	sparks.lifetime = 0.55
	sparks.one_shot = true
	sparks.explosiveness = 0.9
	sparks.randomness = 0.4
	sparks.direction = Vector3.UP
	sparks.spread = 75.0
	sparks.initial_velocity_min = 1.5
	sparks.initial_velocity_max = 4.5
	sparks.gravity = Vector3(0.0, -5.0, 0.0)
	sparks.scale_amount_min = 0.5
	sparks.scale_amount_max = 1.4
	sparks.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	sparks.emission_sphere_radius = 0.35
	sparks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.9, 1.0, 0.95, 0.9))
	ramp.set_color(1, Color(0.6, 1.0, 0.8, 0.0))
	sparks.color_ramp = ramp
	var quad := QuadMesh.new()
	quad.size = Vector2(0.16, 0.16)
	var mat := _additive_material(Color(0.86, 1.0, 0.93, 0.9))
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = _soft_dot()
	quad.material = mat
	sparks.mesh = quad
	if not _attach(world, sparks):
		return
	sparks.global_position = at
	sparks.emitting = true
	var tw := sparks.create_tween()
	tw.tween_interval(0.9)
	tw.tween_callback(sparks.queue_free)

func _soft_dot() -> GradientTexture2D:
	if _spark_tex != null:
		return _spark_tex
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	grad.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.55), Color(1, 1, 1, 0)])
	var tex := GradientTexture2D.new()
	tex.width = 64
	tex.height = 64
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.gradient = grad
	_spark_tex = tex
	return tex

func _flare_glyph(world: Node3D, from: Vector3) -> void:
	var base := Vector3(from.x, _ground_at(from) + 0.07, from.z)
	var glyph := Node3D.new()
	glyph.name = "SealGlyph"
	if not _attach(world, glyph):
		return
	glyph.global_position = base
	glyph.scale = Vector3(0.45, 1.0, 0.45)
	var mats: Array = []
	for k in STROKE_COUNT:
		var points := PackedVector3Array()
		var start := -PI * 0.5 + float(k) * TAU / float(STROKE_COUNT) - 0.55
		var span := 1.9
		for j in 13:
			var t := float(j) / 12.0
			var ang := start + span * t
			var r := 2.7 - 0.9 * t
			points.append(Vector3(cos(ang) * r, 0.0, sin(ang) * r))
		var mat := _additive_material(Color(0.86, 1.0, 0.92, 0.95))
		var stroke := MeshInstance3D.new()
		stroke.name = "GlyphStroke%d" % k
		stroke.mesh = _ribbon_mesh(points, 0.26)
		stroke.material_override = mat
		stroke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		glyph.add_child(stroke)
		mats.append(mat)
	var tw := glyph.create_tween()
	tw.set_parallel(true)
	tw.tween_property(glyph, "scale", Vector3.ONE, 0.18).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	for mat in mats:
		tw.tween_property(mat, "albedo_color", Color(0.86, 1.0, 0.92, 0.0), 0.62).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.chain().tween_callback(glyph.queue_free)

func _fade_node(node: Node3D, mat: StandardMaterial3D, duration: float) -> void:
	if mat == null:
		node.queue_free()
		return
	var c := mat.albedo_color
	var tw := node.create_tween()
	tw.tween_property(mat, "albedo_color", Color(c.r, c.g, c.b, 0.0), duration).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_callback(node.queue_free)

func _ground_at(at: Vector3) -> float:
	var world := _world()
	if world != null:
		var terrain := world.get_node_or_null("Terrain") as Terrain3D
		if terrain != null and terrain.data != null:
			var h: float = terrain.data.get_height(Vector3(at.x, 0.0, at.z))
			if is_finite(h):
				return h
	return at.y

func _follow_player() -> void:
	if _indicator == null or not is_instance_valid(_indicator):
		return
	if not _indicator.is_inside_tree():
		return
	if not is_instance_valid(player) or not player.is_inside_tree():
		return
	_indicator.global_position = player.global_position + Vector3(0.0, INDICATOR_Y, 0.0)

func _build_indicator() -> void:
	if _indicator != null and is_instance_valid(_indicator):
		return
	var world := _world()
	if world == null or not world.is_inside_tree():
		return
	_indicator = Node3D.new()
	_indicator.name = "SealIndicator"
	_indicator.position = Vector3.ZERO
	_indicator_strokes.clear()
	for i in STROKE_COUNT:
		var points := PackedVector3Array()
		var a0 := -PI * 0.8 + float(i) * (PI * 0.8)
		var span := PI * 0.55
		for k in 7:
			var t := float(k) / 6.0
			var ang := a0 + span * t
			var r := INDICATOR_RADIUS * (0.92 + 0.08 * sin(t * PI))
			points.append(Vector3(cos(ang) * r, 0.0, sin(ang) * r))
		var stroke := _ribbon(points, 0.055, STROKE_COLOR)
		stroke.name = "Stroke%d" % i
		stroke.visible = false
		_indicator.add_child(stroke)
		_indicator_strokes.append(stroke)
	# The player's _ready can run while the world is still setting up children.
	var world_parent := _world()
	_attach_indicator_deferred.call_deferred(world_parent, _indicator)

func _attach_indicator_deferred(world: Node3D, indicator: Node3D) -> void:
	if not is_inside_tree():
		return
	if not is_instance_valid(world) or not is_instance_valid(indicator):
		return
	if indicator != _indicator:
		return
	if not world.is_inside_tree() or indicator.get_parent() != null:
		return
	world.add_child(indicator)
	if indicator.is_inside_tree():
		_follow_player()
	elif is_instance_valid(indicator):
		indicator.free()
		_indicator = null
		_indicator_strokes.clear()

func _update_indicator() -> void:
	if _indicator == null or not is_instance_valid(_indicator):
		return
	for i in _indicator_strokes.size():
		var stroke := _indicator_strokes[i] as MeshInstance3D
		if stroke != null:
			stroke.visible = i < strokes

func _add_mark_visual(enemy: Node3D) -> void:
	if not is_instance_valid(enemy) or not enemy.is_inside_tree():
		return
	var height := 1.9
	var data: Variant = enemy.get("data")
	if data is Dictionary and (data as Dictionary).get("body") is Dictionary:
		height = float(((data as Dictionary).get("body") as Dictionary).get("height", 1.9))
	var mark := Node3D.new()
	mark.name = "SealMark"
	var points := PackedVector3Array()
	for k in 7:
		var t := float(k) / 6.0
		var ang := -PI * 0.7 + t * PI * 1.4
		points.append(Vector3(cos(ang) * 0.3, sin(ang) * 0.3, 0.0))
	var mesh := _ribbon(points, 0.06, STROKE_COLOR)
	mark.add_child(mesh)
	enemy.add_child(mark)
	mark.position = Vector3(0.0, height + 0.35, 0.0)
	_mark_visuals.append(mark)

func _paint_world_stroke(dir: Vector3) -> void:
	var world := _world()
	if world == null or not world.is_inside_tree() or not is_instance_valid(player) or not player.is_inside_tree():
		return
	var origin := player.global_position
	var forward := Vector3(dir.x, 0.0, dir.z)
	if forward.length_squared() < 0.001:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var side := Vector3(-forward.z, 0.0, forward.x)
	var points := PackedVector3Array()
	var count := 9
	for i in count:
		var t := float(i) / float(count - 1)
		var p := origin + forward * lerpf(-0.75, 0.95, t) + side * sin(t * PI) * 0.55
		p.y = origin.y + 0.95 + sin(t * PI) * 0.28
		points.append(p)
	var stroke := _ribbon(points, 0.09, STROKE_COLOR)
	if _attach(world, stroke):
		_world_strokes.append(stroke)

func _ribbon(points: PackedVector3Array, width: float, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _ribbon_mesh(points, width)
	var mat := _ink_material(color)
	mi.material_override = mat
	for surface in mi.mesh.get_surface_count():
		mi.set_surface_override_material(surface, mat)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi

func _ribbon_mesh(points: PackedVector3Array, width: float) -> ImmediateMesh:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := points.size()
	for i in n - 1:
		var t0 := float(i) / float(n - 1)
		var t1 := float(i + 1) / float(n - 1)
		var p0 := points[i]
		var p1 := points[i + 1]
		var tangent := (p1 - p0)
		var perp := tangent.cross(Vector3.UP)
		if perp.length_squared() < 0.0001:
			perp = Vector3.RIGHT
		perp = perp.normalized()
		var w0 := width * (0.25 + 0.75 * sin(t0 * PI))
		var w1 := width * (0.25 + 0.75 * sin(t1 * PI))
		var a0 := p0 - perp * w0 * 0.5
		var b0 := p0 + perp * w0 * 0.5
		var a1 := p1 - perp * w1 * 0.5
		var b1 := p1 + perp * w1 * 0.5
		mesh.surface_add_vertex(a0)
		mesh.surface_add_vertex(b0)
		mesh.surface_add_vertex(b1)
		mesh.surface_add_vertex(a0)
		mesh.surface_add_vertex(b1)
		mesh.surface_add_vertex(a1)
	mesh.surface_end()
	return mesh

func _camera_ribbon_mesh(points: PackedVector3Array, width: float, cam_pos: Vector3, has_cam: bool) -> ImmediateMesh:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := points.size()
	for i in n - 1:
		var t0 := float(i) / float(n - 1)
		var t1 := float(i + 1) / float(n - 1)
		var p0 := points[i]
		var p1 := points[i + 1]
		var tangent := p1 - p0
		var mid := p0.lerp(p1, 0.5)
		var to_cam := (cam_pos - mid) if has_cam else Vector3(0.0, 0.0, 4.0)
		var perp := tangent.cross(to_cam)
		if perp.length_squared() < 0.0001:
			perp = tangent.cross(Vector3.UP)
		if perp.length_squared() < 0.0001:
			perp = Vector3.RIGHT
		perp = perp.normalized()
		var w0 := width * (0.65 + 0.35 * t0)
		var w1 := width * (0.65 + 0.35 * t1)
		var a0 := p0 - perp * w0 * 0.5
		var b0 := p0 + perp * w0 * 0.5
		var a1 := p1 - perp * w1 * 0.5
		var b1 := p1 + perp * w1 * 0.5
		mesh.surface_add_vertex(a0)
		mesh.surface_add_vertex(b0)
		mesh.surface_add_vertex(b1)
		mesh.surface_add_vertex(a0)
		mesh.surface_add_vertex(b1)
		mesh.surface_add_vertex(a1)
	mesh.surface_end()
	return mesh

func _additive_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat

func _ink_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = Color(color.r, color.g, color.b)
	mat.emission_energy_multiplier = 2.4
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat
