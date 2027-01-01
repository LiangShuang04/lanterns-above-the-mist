extends Node3D
## Sword flight: the jade-and-bronze blade forms under the player's feet; WASD flies
## relative to the camera, Space rises, X descends, Shift boosts, G dismounts.
## Qi drains while flying; at empty qi the flight slows to a gentle glide. Attack while
## at least 6 m up is a plunge strike: the blade dives with the player and the landing
## sends a shockwave through nearby enemies. Uses the built-in CharacterBody3D, Trail3D
## and GPUParticles3D; the pose hooks into player.gd's `pose()`.

signal mounted
signal dismounted(reason: String)
signal plunge_landed(position: Vector3, damage: float, hits: int)

const BLADE_PATH := "res://assets/models/flying_blade.glb"
const HINT := "Sword flight: G dismount · Space rise · X descend · Shift boost · LMB plunge"
const QI_DRAIN_TIME := 25.0
const BOOST_DRAIN := 1.25
const DEFAULT_CEILING := 25.0
const DEFAULT_WALL_LIMIT := 59.5
const CEILING := DEFAULT_CEILING
const WALL_LIMIT := DEFAULT_WALL_LIMIT
## Pass to set_bounds()/assign to wall_limit or ceiling to disable that bound.
const BOUND_NONE := INF
const GROUND_PROVIDER_GROUP := "ground_provider"
const FLY_SPEED := 11.0
const BOOST_SPEED := 17.0
const RISE_SPEED := 6.5
const DESCEND_SPEED := 7.5
const GLIDE_FALL := 1.6
const GLIDE_SPEED := 4.5
const HOVER_RISE := 3.4
const ACCEL := 28.0
const DECEL := 22.0
const VERTICAL_ACCEL := 32.0
const HOVER_ACCEL := 10.0
const PLUNGE_MIN_HEIGHT := 6.0
const PLUNGE_SPEED := 22.0
const PLUNGE_RADIUS := 5.0
const PLUNGE_QI := 12.0
const PLUNGE_BASE_DAMAGE := 18.0
const PLUNGE_PER_METER := 2.5
const PLUNGE_MAX_DAMAGE := 140.0
const BLADE_TOP := 0.012
## Wall slide: a steep collision (|normal.y| at most this) counts as a wall.
const WALL_MAX_NORMAL_Y := 0.35
## Flight direction dot wall normal at or below this is near head-on (-1 = dead-on).
## Glancing hits (larger dot) keep their normal slide.
const WALL_HEAD_ON_DOT := -0.80
## Side of the wall tangent chosen when the player arrives with no tangential motion.
const WALL_DEFAULT_SIDE := 1.0
## Tangential speed below which the arrival direction is treated as dead-on.
const WALL_SIDE_MIN_ALONG := 0.05

var player: CharacterBody3D
var model: Node3D
var camera_rig: Node3D
var terrain: Terrain3D
## Horizontal half-extent of the flight area (default WALL_LIMIT = 59.5 m).
## Set to BOUND_NONE (INF) or any value <= 0 to remove the wall.
var wall_limit: float = DEFAULT_WALL_LIMIT
## Maximum height above the ground (default CEILING = 25 m).
## Set to BOUND_NONE (INF) or any value <= 0 to remove the ceiling.
var ceiling: float = DEFAULT_CEILING
## Optional ground-height provider with height_at(x, z) -> float. When unset, the
## first node in group "ground_provider" that has the method is used, else Terrain3D.
var ground_provider: Node
var _group_ground_provider: Node
var blade: Node3D
var trail: Trail3D
var active := false
var mode := "fly"  # "fly" or "plunge"
var gliding := false
var animate_speed := 0.0
var local_qi := 100.0
var local_max_qi := 100.0
var hover_clock := 0.0
var form := 0.0
var bank := 0.0
var pitch := 0.0
var plunge_start_y := 0.0
var last_hits := 0
var last_damage := 0.0
var last_burst: GPUParticles3D
var combat: Node
var _combat_input := true
var _hinted := false
var _wall_normal := Vector3.ZERO
var _wall_tangent := Vector3.ZERO
var _wall_side := 0.0
var _dot_tex: GradientTexture2D

func _ready() -> void:
	player = get_parent() as CharacterBody3D
	model = player.get_node_or_null("Model") as Node3D
	camera_rig = player.get_node_or_null("CameraRig") as Node3D
	var parent := player.get_parent()
	if parent:
		terrain = parent.get_node_or_null("Terrain") as Terrain3D
	_build_blade()
	var v := Game.vitals()
	if v:
		if v.has_signal("hurt") and not v.is_connected("hurt", _on_vitals_hurt):
			v.connect("hurt", _on_vitals_hurt)
		if v.has_signal("died") and not v.is_connected("died", _on_vitals_died):
			v.connect("died", _on_vitals_died)

func _build_blade() -> void:
	blade = Node3D.new()
	blade.name = "FlyingBlade"
	blade.visible = false
	blade.position = Vector3(0.0, -BLADE_TOP, 0.0)
	if model:
		model.add_child(blade)
	var visual: Node3D
	if ResourceLoader.exists(BLADE_PATH):
		var scene := load(BLADE_PATH) as PackedScene
		if scene:
			visual = scene.instantiate() as Node3D
	if visual == null:
		visual = _fallback_blade()
	# The model is authored Z-up with the blade axis on +Y in Godot; lay it flat and
	# point the tip forward (-Z), with the flat faces up and down.
	visual.rotation.x = -PI * 0.5
	blade.add_child(visual)
	trail = Trail3D.new()
	trail.name = "JadeTrail"
	trail.position = Vector3(0.0, 0.0, 0.46)
	trail.lifetime = 0.34
	trail.width = 0.10
	trail.min_section_length = 0.05
	trail.limit_mode = Trail3D.LIMIT_MODE_LIFETIME
	trail.mesh_alignment = 1  # Billboard
	trail.material_mode = 1  # Additive
	trail.tiling_mode = 0
	trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var width_curve := Curve.new()
	width_curve.min_value = 0.0
	width_curve.max_value = 1.0
	width_curve.add_point(Vector2(0.0, 0.35))
	width_curve.add_point(Vector2(0.18, 1.0))
	width_curve.add_point(Vector2(1.0, 0.0))
	trail.width_curve = width_curve
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
	grad.colors = PackedColorArray([Color(0.42, 1.0, 0.72, 0.34), Color(0.36, 0.92, 0.66, 0.16), Color(0.16, 0.70, 0.52, 0.0)])
	trail.color_gradient = grad
	trail.emitting = false
	blade.add_child(trail)

func _fallback_blade() -> Node3D:
	var root := Node3D.new()
	var jade := StandardMaterial3D.new()
	jade.albedo_color = Color(0.16, 0.48, 0.38)
	jade.metallic = 0.05
	jade.roughness = 0.18
	var bronze := StandardMaterial3D.new()
	bronze.albedo_color = Color(0.56, 0.38, 0.17)
	bronze.metallic = 0.86
	bronze.roughness = 0.34
	var spirit := StandardMaterial3D.new()
	spirit.albedo_color = Color(0.34, 0.95, 0.68)
	spirit.emission_enabled = true
	spirit.emission = Color(0.28, 0.92, 0.62)
	spirit.emission_energy_multiplier = 2.4
	var body := MeshInstance3D.new()
	var body_mesh := BoxMesh.new()
	body_mesh.size = Vector3(0.13, 1.26, 0.028)
	body.mesh = body_mesh
	body.material_override = jade
	body.position = Vector3(0.0, 0.06, 0.0)
	root.add_child(body)
	var vein := MeshInstance3D.new()
	var vein_mesh := BoxMesh.new()
	vein_mesh.size = Vector3(0.02, 0.96, 0.04)
	vein.mesh = vein_mesh
	vein.material_override = spirit
	vein.position = Vector3(0.0, 0.08, 0.0)
	root.add_child(vein)
	var guard := MeshInstance3D.new()
	var guard_mesh := BoxMesh.new()
	guard_mesh.size = Vector3(0.28, 0.055, 0.07)
	guard.mesh = guard_mesh
	guard.material_override = bronze
	guard.position = Vector3(0.0, -0.56, 0.0)
	root.add_child(guard)
	return root

func _action_blocked(action: String) -> bool:
	if player != null and is_instance_valid(player) and player.has_method("action_blocked"):
		return bool(player.call("action_blocked", action))
	return false

func _action_just_pressed(action: String) -> bool:
	if _action_blocked(action):
		return false
	return InputMap.has_action(action) and Input.is_action_just_pressed(action)

func _action_pressed(action: String) -> bool:
	if _action_blocked(action):
		return false
	return InputMap.has_action(action) and Input.is_action_pressed(action)

func _can_mount() -> bool:
	if player == null or not is_instance_valid(player):
		return false
	var v := Game.vitals()
	if v and bool(v.get("dead")):
		return false
	return not (str(player.state) in ["ragdoll", "climb"])

## Called from player._physics_process before its normal movement. Returns true when the
## flight owns the player's physics this tick.
func tick(delta: float) -> bool:
	if not active:
		if _action_just_pressed("fly") and _can_mount():
			mount()
			return true
		return false
	if mode == "plunge":
		_tick_plunge(delta)
		return true
	_tick_fly(delta)
	return true

func mount() -> void:
	if player.state == "meditate" and player.has_method("set_meditating"):
		player.call("set_meditating", false)
	active = true
	mode = "fly"
	_clear_wall_slide()
	form = 0.0
	hover_clock = 0.0
	bank = 0.0
	pitch = 0.0
	player.attack_clock = -1.0
	player.cast_clock = -1.0
	player.dodge_clock = -1.0
	player.invulnerable = false
	player.air_dashing = false
	player.jump_pending = false
	player.jump_buffer = 0.0
	player.attack_buffer = ""
	player.attack_buffer_clock = 0.0
	player.dodge_buffer = Vector3.ZERO
	player.dodge_buffer_clock = 0.0
	player.fall_peak = player.global_position.y
	if not _has_vital_qi():
		local_qi = local_max_qi
	gliding = qi() <= 0.001
	var lift := 0.0 if gliding else HOVER_RISE
	player.velocity = Vector3(player.velocity.x * 0.4, maxf(player.velocity.y * 0.3, lift), player.velocity.z * 0.4)
	player._set_state("fly")
	# Normal swings and casts are off while flying; the attack action belongs to the plunge.
	if combat == null:
		combat = player.get_node_or_null("PlayerCombat")
	if combat and is_instance_valid(combat):
		_combat_input = combat.is_processing_input()
		for key in ["pending", "active_kind"]:
			if key in combat:
				combat.set(key, "")
		if "holding" in combat:
			combat.set("holding", false)
		if "recovery" in combat:
			combat.set("recovery", 0.0)
		combat.set_process_input(false)
	if blade:
		blade.visible = true
	if trail:
		trail.clear()
		trail.emitting = true
	if not _hinted:
		_hinted = true
		var it := player.get_node_or_null("Interactor")
		if it and it.has_method("show_toast"):
			it.call("show_toast", HINT)
	Game.sfx("jump", player.global_position)
	mounted.emit()

func _tick_fly(delta: float) -> void:
	if _action_just_pressed("fly"):
		dismount("toggle")
		return
	var input := Vector2.ZERO
	if InputMap.has_action("move_left"):
		input = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var yaw := 0.0
	if camera_rig and camera_rig.has_method("get_yaw"):
		yaw = float(camera_rig.call("get_yaw"))
	var direction := Vector3(input.x, 0.0, input.y).rotated(Vector3.UP, yaw)
	if direction.length_squared() > 1.0:
		direction = direction.normalized()
	var jump_held: bool = _action_pressed("jump")
	var down_held: bool = _action_pressed("fly_down")
	var boost: bool = _action_pressed("sprint")

	if not gliding:
		var max_q := max_qi()
		var rate := max_q / QI_DRAIN_TIME * (BOOST_DRAIN if boost else 1.0)
		_drain_qi(rate * delta)
		if qi() <= 0.001:
			gliding = true
	elif qi() > 0.5:
		gliding = false

	if _wall_normal != Vector3.ZERO:
		if direction.length_squared() < 0.0001 or direction.normalized().dot(_wall_normal) > WALL_HEAD_ON_DOT:
			_clear_wall_slide()
		else:
			direction = _wall_tangent
	var speed := GLIDE_SPEED if gliding else (BOOST_SPEED if boost else FLY_SPEED)
	var target := direction * speed
	var horizontal := Vector3(player.velocity.x, 0.0, player.velocity.z)
	horizontal = horizontal.move_toward(target, (ACCEL if target.length_squared() > 0.01 else DECEL) * delta)
	player.velocity.x = horizontal.x
	player.velocity.z = horizontal.z
	if gliding:
		player.velocity.y = move_toward(player.velocity.y, -3.6 if down_held else -GLIDE_FALL, 6.0 * delta)
	elif jump_held and not down_held:
		player.velocity.y = move_toward(player.velocity.y, RISE_SPEED, VERTICAL_ACCEL * delta)
	elif down_held and not jump_held:
		player.velocity.y = move_toward(player.velocity.y, -DESCEND_SPEED, VERTICAL_ACCEL * delta)
	else:
		player.velocity.y = move_toward(player.velocity.y, 0.0, HOVER_ACCEL * delta)

	if not gliding and _action_just_pressed("attack"):
		if start_plunge():
			return

	if model:
		if direction.length_squared() > 0.01:
			var old_yaw := model.rotation.y
			var new_yaw := lerp_angle(old_yaw, atan2(-direction.x, -direction.z), 1.0 - exp(-8.0 * delta))
			var turn := wrapf(new_yaw - old_yaw, -PI, PI) / maxf(delta, 0.0001)
			model.rotation.y = new_yaw
			bank = lerp(bank, clampf(-turn * 0.075, -0.55, 0.55), 1.0 - exp(-6.0 * delta))
		else:
			bank = lerp(bank, 0.0, 1.0 - exp(-5.0 * delta))
		var target_pitch := -0.04 if gliding else clampf(-horizontal.length() * 0.012, -0.20, 0.0)
		pitch = lerp(pitch, target_pitch, 1.0 - exp(-6.0 * delta))
		model.rotation.x = pitch
		model.rotation.z = bank

	var descending := player.velocity.y < -0.05
	var approach := Vector3(player.velocity.x, 0.0, player.velocity.z)
	player.move_and_slide()
	_wall_contact(approach)
	var ground := _ground_height(player.global_position.x, player.global_position.z)
	_clamp_bounds(ground)
	if descending and (player.is_on_floor() or player.global_position.y <= ground + 0.04):
		player.global_position.y = maxf(player.global_position.y, ground)
		player.velocity = Vector3.ZERO
		dismount("ground")
		return
	if player.global_position.y < ground:
		player.global_position.y = ground
		player.velocity.y = maxf(player.velocity.y, 0.0)
		if descending:
			dismount("ground")
			return

	form = minf(1.0, form + delta * 4.0)
	hover_clock += delta
	if trail:
		trail.emitting = true
	animate_speed = Vector2(player.velocity.x, player.velocity.z).length()

func _clear_wall_slide() -> void:
	_wall_normal = Vector3.ZERO
	_wall_tangent = Vector3.ZERO
	_wall_side = 0.0

## After move_and_slide: on a near head-on hit against a wall, keep the flight speed
## along the wall tangent (a stable side) so the hit does not stop the player.
func _wall_contact(approach: Vector3) -> void:
	var flat := Vector3(approach.x, 0.0, approach.z)
	if flat.length_squared() < 0.0001 or player.get_slide_collision_count() == 0:
		return
	var dir := flat.normalized()
	var wall_normal := Vector3.ZERO
	var best_dot := 0.0
	for i in player.get_slide_collision_count():
		var n := player.get_slide_collision(i).get_normal()
		if absf(n.y) > WALL_MAX_NORMAL_Y:
			continue
		var n_flat := Vector3(n.x, 0.0, n.z)
		if n_flat.length_squared() < 0.0001:
			continue
		n_flat = n_flat.normalized()
		var d := dir.dot(n_flat)
		if d <= WALL_HEAD_ON_DOT and d < best_dot:
			best_dot = d
			wall_normal = n_flat
	if wall_normal == Vector3.ZERO:
		return
	var tangent := wall_normal.cross(Vector3.UP)
	if tangent.length_squared() < 0.0001:
		return
	tangent = tangent.normalized()
	var vel := Vector3(player.velocity.x, 0.0, player.velocity.z)
	var side := _wall_side
	if side == 0.0:
		var along := vel.dot(tangent)
		side = WALL_DEFAULT_SIDE if absf(along) < WALL_SIDE_MIN_ALONG else signf(along)
	elif _wall_normal == Vector3.ZERO or _wall_normal.dot(wall_normal) < 0.8:
		side = WALL_DEFAULT_SIDE
	_wall_normal = wall_normal
	_wall_tangent = tangent * side
	_wall_side = side
	var speed := flat.length()
	var keep := vel.dot(_wall_tangent)
	if keep < speed:
		var add := _wall_tangent * (speed - keep)
		player.velocity.x += add.x
		player.velocity.z += add.z

func start_plunge() -> bool:
	if not active or mode != "fly" or gliding:
		return false
	var ground := _ground_height(player.global_position.x, player.global_position.z)
	if player.global_position.y - ground < PLUNGE_MIN_HEIGHT:
		return false
	if not _try_spend_qi(PLUNGE_QI):
		return false
	mode = "plunge"
	_clear_wall_slide()
	plunge_start_y = player.global_position.y
	player.velocity = Vector3(player.velocity.x * 0.25, -PLUNGE_SPEED, player.velocity.z * 0.25)
	player._set_state("plunge")
	player.fall_peak = plunge_start_y
	Game.sfx("swing_heavy", player.global_position)
	return true

func _tick_plunge(delta: float) -> void:
	player.velocity.y = move_toward(player.velocity.y, -PLUNGE_SPEED, 80.0 * delta)
	player.velocity.x = move_toward(player.velocity.x, 0.0, 4.0 * delta)
	player.velocity.z = move_toward(player.velocity.z, 0.0, 4.0 * delta)
	if model:
		model.rotation.x = lerp(model.rotation.x, -0.35, 1.0 - exp(-10.0 * delta))
		model.rotation.z = lerp(model.rotation.z, 0.0, 1.0 - exp(-10.0 * delta))
	player.move_and_slide()
	var ground := _ground_height(player.global_position.x, player.global_position.z)
	_clamp_bounds(ground)
	var landed := player.is_on_floor() or player.global_position.y <= ground + 0.06
	if not landed:
		for i in player.get_slide_collision_count():
			if player.get_slide_collision(i).get_normal().y > 0.5:
				landed = true
				break
	if landed:
		if player.global_position.y < ground:
			player.global_position.y = ground
		var fall := maxf(plunge_start_y - player.global_position.y, PLUNGE_MIN_HEIGHT)
		_land_plunge(fall)
		return
	if form < 1.0:
		form = 1.0
	animate_speed = Vector2(player.velocity.x, player.velocity.z).length()

func _land_plunge(fall_height: float) -> void:
	var pos := player.global_position
	var damage := clampf(PLUNGE_BASE_DAMAGE + fall_height * PLUNGE_PER_METER, PLUNGE_BASE_DAMAGE, PLUNGE_MAX_DAMAGE)
	var hits := 0
	for enemy in get_tree().get_nodes_in_group("enemy"):
		if not is_instance_valid(enemy) or not enemy.has_method("take_hit"):
			continue
		var health: Variant = enemy.get("health")
		if (health is float or health is int) and float(health) <= 0.0:
			continue
		var node := enemy as Node3D
		if node == null:
			continue
		var offset: Vector3 = node.global_position - pos
		var flat := Vector3(offset.x, 0.0, offset.z)
		if flat.length() > PLUNGE_RADIUS or absf(offset.y) > 3.5:
			continue
		var away := flat.normalized() if flat.length_squared() > 0.0001 else Vector3.FORWARD
		var impulse := away * (7.0 + fall_height * 0.5) + Vector3.UP * 1.5
		enemy.call("take_hit", damage, pos, impulse)
		hits += 1
	last_hits = hits
	last_damage = damage
	_burst(pos)
	Game.sfx("hit_metal" if hits > 0 else "land_hard", pos)
	dismount("plunge")
	player._set_state("land")
	player.landing_compression = 0.12
	plunge_landed.emit(pos, damage, hits)

func _soft_dot() -> GradientTexture2D:
	if _dot_tex != null:
		return _dot_tex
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
	_dot_tex = tex
	return tex

func _spawn_ring(pos: Vector3, parent: Node) -> void:
	var ring := MeshInstance3D.new()
	ring.name = "PlungeRing"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.93
	torus.outer_radius = 1.0
	torus.rings = 64
	torus.ring_segments = 6
	ring.mesh = torus
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(0.45, 1.0, 0.72, 0.8)
	mat.emission_enabled = true
	mat.emission = Color(0.30, 0.92, 0.62)
	mat.emission_energy_multiplier = 2.0
	ring.material_override = mat
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(ring)
	ring.global_position = pos + Vector3.UP * 0.05
	ring.scale = Vector3.ONE * 0.45
	var tween := ring.create_tween()
	tween.set_parallel(true)
	tween.tween_property(ring, "scale", Vector3.ONE * 5.0, 0.5).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(ring, "transparency", 1.0, 0.5)
	tween.finished.connect(ring.queue_free)

func _burst(pos: Vector3) -> void:
	var tree := get_tree()
	if tree == null:
		return
	var parent: Node = tree.current_scene
	if parent == null and player:
		parent = player.get_parent()
	if parent == null:
		return
	var burst := GPUParticles3D.new()
	burst.name = "PlungeBurst"
	burst.one_shot = true
	burst.amount = 36
	burst.lifetime = 0.55
	burst.explosiveness = 1.0
	burst.local_coords = false
	burst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	burst.visibility_aabb = AABB(Vector3(-6, -1, -6), Vector3(12, 8, 12))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.35
	pm.direction = Vector3(0, 0.35, 0)
	pm.spread = 80.0
	pm.initial_velocity_min = 4.0
	pm.initial_velocity_max = 9.0
	pm.gravity = Vector3(0, -7.0, 0)
	pm.damping_min = 2.0
	pm.damping_max = 3.5
	pm.scale_min = 0.45
	pm.scale_max = 1.15
	pm.color = Color(0.55, 1.0, 0.78, 1.0)
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.75), Color(1, 1, 1, 0)])
	var ramp := GradientTexture1D.new()
	ramp.gradient = fade
	pm.color_ramp = ramp
	burst.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.14, 0.14)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_texture = _soft_dot()
	mat.albedo_color = Color(0.55, 1.0, 0.78, 1.0)
	quad.material = mat
	burst.draw_pass_1 = quad
	parent.add_child(burst)
	burst.global_position = pos + Vector3.UP * 0.15
	burst.emitting = true
	last_burst = burst
	tree.create_timer(1.6).timeout.connect(func():
		if is_instance_valid(burst):
			burst.queue_free()
		if last_burst == burst:
			last_burst = null
	)
	_spawn_ring(pos, parent)

## The player's _animate calls this after its own targets are computed.
func pose(targets: Dictionary, _delta: float) -> void:
	if not active or player == null:
		return
	var t: float = player.time
	if mode == "plunge":
		if player.body:
			player.body.position.y -= 0.22
		targets.torso = (targets.get("torso", Vector3.ZERO) as Vector3) + Vector3(-0.45, 0.0, 0.0)
		targets.head = (targets.get("head", Vector3.ZERO) as Vector3) + Vector3(0.30, 0.0, 0.0)
		targets.arm_l = Vector3(-0.85, 0.0, -0.60)
		targets.arm_r = Vector3(-0.85, 0.0, 0.60)
		targets.fore_l = Vector3(0.55, 0.0, 0.0)
		targets.fore_r = Vector3(0.55, 0.0, 0.0)
		targets.thigh_l = Vector3(0.45, 0.0, 0.10)
		targets.thigh_r = Vector3(0.45, 0.0, -0.10)
		targets.shin_l = Vector3(-0.95, 0.0, 0.0)
		targets.shin_r = Vector3(-0.95, 0.0, 0.0)
		targets.foot_l = Vector3(0.3, 0.0, 0.0)
		targets.foot_r = Vector3(0.3, 0.0, 0.0)
		targets.backpack = Vector3(0.45, 0.0, 0.0)
		return
	var sway := sin(t * 2.6) * 0.035
	if player.body:
		player.body.position.y = -0.18 + sway
	var speed01 := clampf(Vector2(player.velocity.x, player.velocity.z).length() / BOOST_SPEED, 0.0, 1.0)
	targets.pelvis = Vector3(0.0, bank * 0.15, 0.0)
	targets.torso = (targets.get("torso", Vector3.ZERO) as Vector3) + Vector3(-0.24 - speed01 * 0.10, bank * 0.35, bank * 0.25)
	targets.head = (targets.get("head", Vector3.ZERO) as Vector3) + Vector3(0.16, -bank * 0.25, -bank * 0.12)
	targets.arm_l = Vector3(-0.18, 0.0, -0.98 + bank * 0.30)
	targets.arm_r = Vector3(-0.18, 0.0, 0.98 + bank * 0.30)
	targets.fore_l = Vector3(0.32, 0.0, 0.0)
	targets.fore_r = Vector3(0.32, 0.0, 0.0)
	targets.thigh_l = Vector3(0.34 + sway, 0.0, 0.11)
	targets.thigh_r = Vector3(-0.24 - sway, 0.0, -0.11)
	targets.shin_l = Vector3(-0.86, 0.0, 0.0)
	targets.shin_r = Vector3(-0.36, 0.0, 0.0)
	targets.foot_l = Vector3(0.22, 0.0, 0.0)
	targets.foot_r = Vector3(0.14, 0.0, 0.0)
	targets.backpack = Vector3(0.22 + speed01 * 0.10, -bank * 0.25, 0.0)

## The centre of the sole of a foot in world space (the lowest face of its mesh).
func _sole_world(foot: Node3D) -> Vector3:
	if foot == null:
		return Vector3.ZERO
	if foot is MeshInstance3D and (foot as MeshInstance3D).mesh:
		var box: AABB = (foot as MeshInstance3D).mesh.get_aabb()
		var sole := Vector3(box.position.x + box.size.x * 0.5, box.position.y, box.position.z + box.size.z * 0.5)
		return foot.global_transform * sole
	return foot.global_transform * Vector3(0.0, -0.235, -0.06)

## Rests both soles on the flat of the blade, computed from the feet's global positions.
## Called at the end of player._animate so it sees this frame's pose, in hover, flight,
## bank and plunge.
func fit_blade() -> void:
	if not active or blade == null or model == null or not is_instance_valid(model):
		return
	var parts: Dictionary = player.parts
	var left: Node3D = parts.get("foot_l") as Node3D
	var right: Node3D = parts.get("foot_r") as Node3D
	if left == null or right == null:
		return
	var sole_l := _sole_world(left)
	var sole_r := _sole_world(right)
	var inv := model.global_transform.affine_inverse()
	var mid_local: Vector3 = inv * ((sole_l + sole_r) * 0.5)
	var line: Vector3 = inv.basis * (sole_r - sole_l)
	var forward := Vector3(0.0, 0.0, -1.0)
	var normal := line.cross(forward)
	if normal.length_squared() < 0.000001:
		normal = Vector3.UP
	normal = normal.normalized()
	if normal.y < 0.0:
		normal = -normal
	var back := Vector3(0.0, 0.0, 1.0)
	var z_axis := back - normal * back.dot(normal)
	if z_axis.length_squared() < 0.000001:
		z_axis = Vector3(0.0, 0.0, 1.0)
	z_axis = z_axis.normalized()
	var x_axis := normal.cross(z_axis).normalized()
	var s := lerpf(0.3, 1.0, smoothstep(0.0, 1.0, form))
	var basis := Basis(x_axis, normal, z_axis)
	var origin := mid_local - normal * (BLADE_TOP * s)
	blade.transform = Transform3D(basis.scaled(Vector3.ONE * s), origin)

func dismount(reason := "toggle") -> void:
	if not active:
		return
	active = false
	mode = "fly"
	gliding = false
	_clear_wall_slide()
	animate_speed = 0.0
	bank = 0.0
	pitch = 0.0
	if model:
		model.rotation.x = 0.0
		model.rotation.z = 0.0
	if blade:
		blade.visible = false
	if trail:
		trail.emitting = false
		trail.clear()
	if combat and is_instance_valid(combat):
		combat.set_process_input(_combat_input)
	if not _has_vital_qi():
		local_qi = local_max_qi
	if player:
		player.fall_peak = player.global_position.y
		if reason == "ground":
			player.velocity = Vector3.ZERO
		if str(player.state) in ["fly", "plunge"]:
			if player.is_on_floor() or reason == "ground":
				player._set_state("idle")
				player.velocity.y = 0.0
			else:
				player.velocity.y = clampf(player.velocity.y, -2.0, 2.0)
				player._set_state("jump" if player.velocity.y > 0.0 else "fall")
		if reason == "hit":
			player.velocity = player.velocity.limit_length(6.0)
	dismounted.emit(reason)

func on_hit() -> void:
	if active:
		dismount("hit")

func _on_vitals_hurt(_amount: float, _from: Vector3 = Vector3.INF) -> void:
	on_hit()

func _on_vitals_died() -> void:
	on_hit()

## Sets the flight bounds. Use BOUND_NONE (INF) or a value <= 0 for no limit on that axis.
func set_bounds(wall: float = BOUND_NONE, top: float = BOUND_NONE) -> void:
	wall_limit = wall
	ceiling = top

## Restores the default bounds (WALL_LIMIT and CEILING).
func reset_bounds() -> void:
	wall_limit = DEFAULT_WALL_LIMIT
	ceiling = DEFAULT_CEILING

func _limit_active(limit: float) -> bool:
	return limit > 0.0 and not is_nan(limit) and not is_inf(limit)

func _clamp_bounds(ground: float) -> void:
	var p := player.global_position
	if _limit_active(wall_limit):
		if p.x > wall_limit:
			p.x = wall_limit
			player.velocity.x = minf(player.velocity.x, 0.0)
		elif p.x < -wall_limit:
			p.x = -wall_limit
			player.velocity.x = maxf(player.velocity.x, 0.0)
		if p.z > wall_limit:
			p.z = wall_limit
			player.velocity.z = minf(player.velocity.z, 0.0)
		elif p.z < -wall_limit:
			p.z = -wall_limit
			player.velocity.z = maxf(player.velocity.z, 0.0)
	if _limit_active(ceiling):
		var top := ground + ceiling
		if p.y > top:
			p.y = top
			player.velocity.y = minf(player.velocity.y, 0.0)
	player.global_position = p

func _resolve_ground_provider() -> Node:
	if ground_provider != null:
		if is_instance_valid(ground_provider) and ground_provider.is_inside_tree() and ground_provider.has_method("height_at"):
			return ground_provider
		if not is_instance_valid(ground_provider):
			ground_provider = null
	if _group_ground_provider != null:
		if not is_instance_valid(_group_ground_provider) or not _group_ground_provider.is_inside_tree() or not _group_ground_provider.has_method("height_at"):
			_group_ground_provider = null
	if _group_ground_provider == null and is_inside_tree():
		for node in get_tree().get_nodes_in_group(GROUND_PROVIDER_GROUP):
			if is_instance_valid(node) and node.has_method("height_at"):
				_group_ground_provider = node
				break
	return _group_ground_provider

func _ground_height(x: float, z: float) -> float:
	var provider := _resolve_ground_provider()
	if provider != null:
		return float(provider.call("height_at", x, z))
	if terrain == null or not is_instance_valid(terrain):
		var parent := player.get_parent() if player else null
		if parent:
			terrain = parent.get_node_or_null("Terrain") as Terrain3D
	if terrain and terrain.data:
		return float(terrain.data.get_height(Vector3(x, 0.0, z)))
	if player and player.is_inside_tree():
		var space := player.get_world_3d().direct_space_state
		var query := PhysicsRayQueryParameters3D.create(Vector3(x, 200.0, z), Vector3(x, -100.0, z), 1, [player.get_rid()])
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			return float(hit.position.y)
	return 0.0

# ---- Qi: prefer the vitals gauge when it exists; otherwise keep a local pool. ----
func _has_vital_qi() -> bool:
	var v := Game.vitals()
	if v == null or not v.has_method("spend_qi"):
		return false
	var q: Variant = v.get("qi")
	return q is float or q is int

func max_qi() -> float:
	var v := Game.vitals()
	if _has_vital_qi() and v:
		var m: Variant = v.get("max_qi")
		if m is float or m is int:
			return maxf(float(m), 1.0)
	return local_max_qi

func qi() -> float:
	var v := Game.vitals()
	if _has_vital_qi() and v:
		var q: Variant = v.get("qi")
		if q is float or q is int:
			return clampf(float(q), 0.0, max_qi())
	return clampf(local_qi, 0.0, local_max_qi)

func _drain_qi(amount: float) -> void:
	if amount <= 0.0:
		return
	var v := Game.vitals()
	if _has_vital_qi() and v:
		var before := float(v.get("qi"))
		v.call("spend_qi", amount)
		var after := float(v.get("qi"))
		if after >= before - 0.000001:
			var remaining := maxf(0.0, before - amount)
			v.set("qi", remaining)
			if v.has_signal("qi_changed"):
				v.emit_signal("qi_changed", remaining, max_qi())
		return
	local_qi = maxf(0.0, local_qi - amount)

func _try_spend_qi(amount: float) -> bool:
	if qi() + 0.0001 < amount:
		return false
	_drain_qi(amount)
	return true
