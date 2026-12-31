extends "res://tests/run_tests.gd"
## Sword flight: mount, rise/hover, camera-relative move, bank and flare, ceiling, walls,
## ruins, qi drain and glide, dismounts, and the plunge strike.

class FakeGround extends Node3D:
	var base := 12.0
	func height_at(x: float, z: float) -> float:
		return base + x * 0.5 + z * 0.25

class DummyEnemy extends Node3D:
	var health := 100.0
	var hits := 0
	var last_damage := 0.0
	var last_impulse := Vector3.ZERO
	func _ready() -> void:
		add_to_group("enemy")
	func take_hit(damage: float, _from: Vector3, impulse := Vector3.ZERO) -> void:
		hits += 1
		last_damage = damage
		last_impulse = impulse
		health -= damage

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Test suite timed out")
		quit(1)
	)

func tap(action: String) -> void:
	Input.action_press(action)
	await physics_frame
	await physics_frame
	Input.action_release(action)

func release_all() -> void:
	for action in ["move_forward", "move_back", "move_left", "move_right", "sprint", "jump", "dodge", "attack", "fly", "fly_down"]:
		Input.action_release(action)

var terrain: Terrain3D
var player: CharacterBody3D
var flight
var rig

func ground_at(x: float, z: float) -> float:
	return float(terrain.data.get_height(Vector3(x, 0.0, z)))

func place(x: float, z: float, height := 0.0) -> void:
	release_all()
	if flight.active:
		flight.dismount("test")
	player.velocity = Vector3.ZERO
	if player.state == "ragdoll":
		player.set_ragdoll(false)
	player.set_meditating(false)
	player.attack_clock = -1.0
	player.cast_clock = -1.0
	player.dodge_clock = -1.0
	player.air_dashing = false
	player.jump_pending = false
	player.jump_buffer = 0.0
	player.fall_peak = 0.0
	var g := ground_at(x, z)
	var p := Vector3(x, g + height + 0.03, z)
	player.global_position = p
	player.fall_peak = p.y
	player.model.rotation = Vector3(0.0, 0.0, 0.0)
	player._set_state("idle")
	if rig:
		rig.yaw = 0.0

func mount_at(x: float, z: float, height := 0.0) -> void:
	place(x, z, height)
	await frames(4)
	await tap("fly")
	await frames(2)

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	player = main.get_node("Player") as CharacterBody3D
	terrain = main.get_node("Terrain") as Terrain3D
	rig = player.get_node("CameraRig")
	flight = player.get_node_or_null("SwordFlight")
	if Game.state():
		Game.state().set_physics_process(false)
	for enemy in get_nodes_in_group("enemy"):
		enemy.set_physics_process(false)
		enemy.remove_from_group("enemy")
	check(flight != null, "Player has the SwordFlight node")
	var g_bound := false
	for ev in InputMap.action_get_events("fly"):
		if ev is InputEventKey and (ev as InputEventKey).physical_keycode == KEY_G:
			g_bound = true
	var hint_text := ""
	if flight != null:
		hint_text = str(flight.get_script().get_script_constant_map().get("HINT", ""))
	check(g_bound and "G dismount" in hint_text and not "V dismount" in hint_text, "Fly action is bound to G and hint says G")
	if flight == null:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	await mount_checks(main)
	await move_checks()
	await ceiling_checks()
	await wall_checks()
	await ruin_checks()
	await qi_glide_checks()
	await dismount_checks()
	await plunge_checks(main)
	await bounds_checks()
	await provider_checks()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func scarf_deviation() -> float:
	var rest: Quaternion = player.rests["scarf"].basis.get_rotation_quaternion()
	return rad_to_deg((player.parts.scarf.quaternion as Quaternion).angle_to(rest))

func soles_on_blade(label: String) -> void:
	var blade: Node3D = flight.blade
	var inv: Transform3D = blade.global_transform.affine_inverse()
	var worst := 0.0
	var in_extents := true
	var detail := ""
	for side in ["foot_l", "foot_r"]:
		var sole: Vector3 = flight._sole_world(player.parts[side])
		var lp: Vector3 = inv * sole
		worst = maxf(worst, absf(lp.y - 0.012))
		if lp.y < -0.01 or lp.y > 0.05:
			in_extents = false
		if absf(lp.x) > 0.09 or absf(lp.z) > 0.72:
			in_extents = false
			detail = " (%s at %.2f,%.2f,%.2f)" % [side, lp.x, lp.y, lp.z]
	check(blade.visible and in_extents and worst < 0.02, "Both soles rest on the blade in %s (max gap %.3f m)%s" % [label, worst, detail])

func mount_checks(_main: Node3D) -> void:
	place(0.0, 0.0)
	await frames(10)
	var ground := ground_at(0.0, 0.0)
	await tap("fly")
	await frames(3)
	check(flight.active and player.state == "fly" and flight.mode == "fly", "Pressing fly mounts: active, state = fly")
	check(flight.blade.visible and flight.trail != null and flight.trail.emitting, "Blade forms under the feet with a jade trail")
	check(flight.form <= 0.6, "Blade forms over a short time (form %.2f)" % flight.form)
	check(flight.trail.width <= 0.14 and flight.trail.width_curve != null and flight.trail.material_mode == 1, "Trail is thin, tapered and additive (width %.2f m)" % flight.trail.width)
	var trail_grad: Gradient = flight.trail.color_gradient
	check(trail_grad != null and trail_grad.colors[0].a <= 0.4 and trail_grad.colors[trail_grad.colors.size() - 1].a <= 0.01, "Trail alpha fades to zero")
	await frames(35)
	check(player.global_position.y > ground + 0.2, "Flight rises after mounting: %.2f m above ground" % (player.global_position.y - ground))
	var hover_y: float = player.global_position.y
	await frames(30)
	check(absf(player.global_position.y - hover_y) < 0.12 and player.state == "fly", "Flight hovers in place (drift %.3f m)" % absf(player.global_position.y - hover_y))
	soles_on_blade("hover")
	var hint: Label = main_hint()
	check(hint == null or hint.text.length() >= 0, "Control hint path does not error")
	check(player.play_cast("bolt") == 0.0 and player.play_attack("light") == 0.0, "Casts and normal attacks are disabled while flying")
	var combat := player.get_node_or_null("PlayerCombat")
	check(combat == null or not combat.is_processing_input(), "PlayerCombat input is suspended while flying")
	check(scarf_deviation() < 2.0, "Collar stays at rest in flight (%.2f deg)" % scarf_deviation())
	check(absf(player.parts.arm_l.rotation.z) > 0.4 and absf(player.parts.arm_r.rotation.z) > 0.4, "Surfing stance spreads the arms")
	dismount("start")

func main_hint() -> Label:
	var it := player.get_node_or_null("Interactor")
	if it == null:
		return null
	var toast: Variant = it.get("toast")
	return toast as Label if toast is Label else null

func dismount(reason: String) -> void:
	if flight.active:
		flight.dismount(reason)

func move_checks() -> void:
	await mount_at(0.0, 0.0)
	rig.yaw = 0.0
	var start: Vector3 = player.global_position
	Input.action_press("move_forward")
	var max_collar := 0.0
	for i in 45:
		await frames(1)
		max_collar = maxf(max_collar, scarf_deviation())
	Input.action_release("move_forward")
	var offset: Vector3 = player.global_position - start
	offset.y = 0.0
	check(offset.length() > 3.5 and offset.normalized().dot(Vector3(0, 0, -1)) > 0.85, "WASD flies relative to the camera: %.1f m forward, heading %.2f" % [offset.length(), offset.normalized().dot(Vector3(0, 0, -1))])
	check(max_collar < 2.0, "Collar stays at rest while flying forward (max %.2f deg)" % max_collar)
	soles_on_blade("forward")
	# camera yaw turns the flight direction with it
	place(0.0, 0.0)
	await frames(4)
	await tap("fly")
	await frames(2)
	rig.yaw = -PI * 0.5
	start = player.global_position
	Input.action_press("move_forward")
	await frames(30)
	Input.action_release("move_forward")
	offset = player.global_position - start
	offset.y = 0.0
	check(offset.length() > 2.0 and offset.normalized().dot(Vector3(1, 0, 0)) > 0.8, "Camera yaw steers flight (+X at yaw -90): %.2f" % offset.normalized().dot(Vector3(1, 0, 0)))
	# boost
	rig.yaw = 0.0
	Input.action_press("move_forward")
	Input.action_press("sprint")
	await frames(60)
	var boosted := Vector2(player.velocity.x, player.velocity.z).length()
	Input.action_release("sprint")
	await frames(30)
	var cruise := Vector2(player.velocity.x, player.velocity.z).length()
	Input.action_release("move_forward")
	check(boosted > cruise + 3.0 and boosted > 14.0, "Sprint boosts flight speed: %.1f vs %.1f m/s" % [boosted, cruise])
	# bank into a turn
	Input.action_press("move_forward")
	await frames(20)
	Input.action_release("move_forward")
	Input.action_press("move_right")
	var max_bank := 0.0
	var bank_checked := false
	for i in 25:
		await frames(1)
		max_bank = maxf(max_bank, absf(player.model.rotation.z))
		if not bank_checked and absf(player.model.rotation.z) > 0.08:
			bank_checked = true
			soles_on_blade("bank")
	Input.action_release("move_right")
	check(max_bank > 0.08, "Flight banks into turns (max roll %.2f rad)" % max_bank)
	# vertical controls
	var y0: float = player.global_position.y
	Input.action_press("jump")
	await frames(30)
	var rise_y: float = player.global_position.y
	Input.action_release("jump")
	check(rise_y > y0 + 0.5, "Jump rises while flying: +%.2f m" % (rise_y - y0))
	Input.action_press("fly_down")
	await frames(30)
	var down_y: float = player.global_position.y
	Input.action_release("fly_down")
	check(down_y < rise_y - 0.4, "X descends while flying: %.2f m" % (down_y - rise_y))
	dismount("test")

func ceiling_checks() -> void:
	await mount_at(0.0, 0.0)
	var ground := ground_at(0.0, 0.0)
	player.global_position.y = ground + 23.5
	player.velocity = Vector3(0.0, 0.0, 0.0)
	Input.action_press("jump")
	var max_y := -INF
	for i in 120:
		await frames(1)
		max_y = maxf(max_y, player.global_position.y - ground)
	Input.action_release("jump")
	check(max_y <= 25.1 and max_y >= 24.0, "Ceiling holds about 25 m above terrain: max %.2f m" % max_y)
	check(flight.active and player.state == "fly", "Still flying at the ceiling")
	dismount("test")

func wall_checks() -> void:
	await mount_at(0.0, 0.0)
	var g := ground_at(55.0, -10.0)
	player.global_position = Vector3(55.0, g + 14.0, -10.0)
	player.velocity = Vector3.ZERO
	rig.yaw = -PI * 0.5  # +X
	Input.action_press("move_forward")
	var max_x := -INF
	for i in 150:
		await frames(1)
		max_x = maxf(max_x, player.global_position.x)
	Input.action_release("move_forward")
	check(max_x <= 59.6 and player.global_position.x >= 58.5, "Map wall holds at height (above the 12 m physical wall): max x %.2f" % max_x)
	check(flight.active and player.state == "fly", "Wall clamp keeps flight active")
	dismount("test")

func ruin_checks() -> void:
	var nearest: StaticBody3D
	var nearest_d := INF
	for body in player.get_parent().get_node("Ruins").get_children():
		var planar := Vector2(body.position.x, body.position.z).length()
		if planar < nearest_d:
			nearest_d = planar
			nearest = body
	if nearest == null:
		check(false, "A ruin exists for the ruin collision test")
		return
	var shape := nearest.get_node("CollisionShape3D").shape as BoxShape3D
	var outward := nearest.global_basis.z
	var face := nearest.global_position + outward * shape.size.z * 0.5
	var approach := face + outward * 3.0
	await mount_at(approach.x, approach.z, 0.6)
	rig.yaw = atan2(-outward.x, -outward.z)
	Input.action_press("move_forward")
	var min_clear := INF
	for i in 90:
		await frames(1)
		min_clear = minf(min_clear, (player.global_position - face).dot(outward))
	Input.action_release("move_forward")
	check(min_clear > 0.05, "Flight never goes through a ruin (min clearance %.2f m from face)" % min_clear)
	check(flight.active and player.state == "fly", "Still flying after hitting a ruin")
	dismount("test")

func qi_glide_checks() -> void:
	await mount_at(0.0, 0.0)
	var max_q: float = flight.max_qi()
	var qi0: float = flight.qi()
	await frames(60)
	var qi1: float = flight.qi()
	var drained_in_sec := (qi0 - qi1) / max_q
	check(drained_in_sec > 1.0 / 35.0 and drained_in_sec < 1.0 / 15.0, "Qi drains at ~25 s per full bar (%.1f%% in 1 s)" % (drained_in_sec * 100.0))
	var g := ground_at(0.0, 0.0)
	player.global_position.y = g + 2.2
	player.velocity = Vector3.ZERO
	flight._drain_qi(maxf(0.0, flight.qi() - 0.5))
	await frames(30)
	check(flight.gliding and flight.qi() <= 0.01, "Empty qi starts the glide (qi %.2f)" % flight.qi())
	var glide_y: float = player.global_position.y
	Input.action_press("jump")
	var peak := -INF
	var min_vy := INF
	var max_vy := -INF
	for i in 30:
		await frames(1)
		peak = maxf(peak, player.global_position.y)
		min_vy = minf(min_vy, player.velocity.y)
		max_vy = maxf(max_vy, player.velocity.y)
	Input.action_release("jump")
	check(peak <= glide_y + 0.05 and max_vy < 0.05, "Jump cannot rise while gliding")
	check(min_vy >= -3.0 and max_vy <= -0.4, "Empty qi glides down gently (vy %.2f..%.2f)" % [min_vy, max_vy])
	var landed := false
	for i in 180:
		await frames(1)
		if not flight.active:
			landed = true
			break
	check(landed and player.state != "fly" and player.global_position.y <= g + 0.12, "Glide ends when touching the ground (y %.2f vs ground %.2f)" % [player.global_position.y, g])
	check(player.state in ["idle", "walk", "land"] and not flight.blade.visible, "Ground touch dismounts and hides the blade")

func dismount_checks() -> void:
	# Press fly again
	await mount_at(0.0, 0.0)
	await frames(15)
	await tap("fly")
	await frames(3)
	check(not flight.active and player.state != "fly" and not flight.blade.visible and not flight.trail.emitting, "Pressing fly again dismounts")
	check(absf(player.model.rotation.z) < 0.01, "Bank resets on dismount")
	# Take a hit
	await mount_at(0.0, 0.0)
	await frames(15)
	Game.vitals().reset()
	var before_health := Game.vitals().health
	Game.vitals().damage(5.0, player.global_position + Vector3(1, 0, 0))
	await frames(3)
	check(not flight.active and player.state != "fly" and Game.vitals().health < before_health, "Taking a hit dismounts (%s, health %.1f -> %.1f)" % [player.state, before_health, Game.vitals().health])
	# apply_hit without damage also dismounts
	await mount_at(0.0, 0.0)
	await frames(10)
	player.apply_hit(Vector3(1.0, 0.0, 0.0))
	await frames(2)
	check(not flight.active and player.state != "fly", "An external hit impulse dismounts")
	# Touch down while descending
	await mount_at(0.0, 0.0)
	await frames(15)
	Input.action_press("fly_down")
	var landed := false
	for i in 120:
		await frames(1)
		if not flight.active:
			landed = true
			break
	Input.action_release("fly_down")
	check(landed and player.state != "fly" and player.is_on_floor(), "Touching ground while descending dismounts (%s)" % player.state)
	check(player.global_position.y >= ground_at(player.global_position.x, player.global_position.z) - 0.0, "Player rests on the terrain after landing")
	Game.vitals().reset()

func plunge_checks(main: Node3D) -> void:
	# Low attack does not plunge.
	await mount_at(0.0, 0.0)
	await frames(20)
	var low_plunge: bool = flight.start_plunge()
	await frames(2)
	check(not low_plunge and flight.active and flight.mode == "fly" and player.state == "fly", "Plunge is refused below 6 m (height %.2f m)" % (player.global_position.y - ground_at(0.0, 0.0)))
	dismount("test")

	# High plunge: leaps off, dives, shockwave hits nearby enemies, costs qi, makes particles.
	var px := 10.0
	var pz := 10.0
	var g := ground_at(px, pz)
	await mount_at(px, pz)
	var height := 11.0
	player.global_position = Vector3(px, g + height, pz)
	player.velocity = Vector3.ZERO
	await frames(4)
	var near := DummyEnemy.new()
	near.name = "PlungeNear"
	main.add_child(near)
	near.global_position = Vector3(px + 2.5, ground_at(px + 2.5, pz), pz)
	var far := DummyEnemy.new()
	far.name = "PlungeFar"
	main.add_child(far)
	far.global_position = Vector3(px + 9.0, ground_at(px + 9.0, pz), pz)
	await frames(2)
	var qi_before: float = flight.qi()
	var signal_info := [Vector3.INF, 0.0, -1]
	var on_land := func(pos: Vector3, damage: float, hits: int):
		signal_info[0] = pos
		signal_info[1] = damage
		signal_info[2] = hits
	flight.plunge_landed.connect(on_land)
	Input.action_press("attack")
	await frames(2)
	Input.action_release("attack")
	check(flight.mode == "plunge" and player.state == "plunge", "Attack at height leaps off into a plunge (mode %s, state %s)" % [flight.mode, player.state])
	soles_on_blade("plunge")
	var qi_after_start: float = flight.qi()
	check(absf((qi_before - qi_after_start) - 12.0) < 0.6, "Plunge costs qi (%.1f -> %.1f)" % [qi_before, qi_after_start])
	var landed := false
	var max_fall_speed := 0.0
	for i in 120:
		await frames(1)
		max_fall_speed = maxf(max_fall_speed, -player.velocity.y)
		if not flight.active and flight.mode == "fly":
			landed = true
			break
	check(landed and player.state != "fly" and player.is_on_floor(), "Plunge lands and dismounts (state %s)" % player.state)
	check(max_fall_speed > 10.0, "Blade dives fast with the player (%.1f m/s)" % max_fall_speed)
	check(near.hits == 1 and near.health < 100.0 and far.hits == 0, "Shockwave hits the enemy within 5 m (%d hit, %.1f dmg) and spares the far one" % [near.hits, near.last_damage])
	check(near.last_damage > 18.0 and near.last_impulse.length() > 5.0, "Shockwave damage scales with fall height (%.1f dmg, impulse %.1f)" % [near.last_damage, near.last_impulse.length()])
	var land_pos: Vector3 = signal_info[0]
	var landed_fall := maxf(flight.plunge_start_y - land_pos.y, 6.0)
	var expected := clampf(18.0 + landed_fall * 2.5, 18.0, 140.0)
	check(is_equal_approx(float(signal_info[1]), expected) and int(signal_info[2]) == 1, "Plunge signal reports scaled damage %.1f (expected %.1f) and %d hit" % [float(signal_info[1]), expected, int(signal_info[2])])
	var burst := main.get_node_or_null("PlungeBurst") as GPUParticles3D
	check(burst != null and burst.one_shot and burst.amount > 0, "Plunge landing spawns a particle burst")
	var quad := burst.draw_pass_1 as QuadMesh if burst else null
	var pmat := quad.material as StandardMaterial3D if quad else null
	check(pmat != null and pmat.albedo_texture != null and pmat.billboard_mode == BaseMaterial3D.BILLBOARD_ENABLED, "Burst particles are small soft round billboards")
	var ring := main.get_node_or_null("PlungeRing") as MeshInstance3D
	check(ring != null and ring.mesh is TorusMesh, "Plunge landing spawns one expanding thin ground ring")
	check(not flight.blade.visible and not flight.trail.emitting, "Blade is stowed after the plunge")
	near.queue_free()
	far.queue_free()
	if flight.plunge_landed.is_connected(on_land):
		flight.plunge_landed.disconnect(on_land)

func bounds_checks() -> void:
	var consts: Dictionary = flight.get_script().get_script_constant_map()
	check(flight.wall_limit == 59.5 and flight.ceiling == 25.0, "Default flight bounds are unchanged (%.1f m wall, %.1f m ceiling)" % [flight.wall_limit, flight.ceiling])
	check(consts.get("WALL_LIMIT", 0.0) == 59.5 and consts.get("CEILING", 0.0) == 25.0 and consts.get("DEFAULT_WALL_LIMIT", 0.0) == 59.5 and consts.get("DEFAULT_CEILING", 0.0) == 25.0, "Bound constants keep their default values")
	check(consts.get("BOUND_NONE", 0.0) == INF, "BOUND_NONE disables a bound")

	await mount_at(0.0, 0.0)
	var g := ground_at(0.0, 0.0)
	flight.set_bounds(10.0, 5.0)
	check(flight.wall_limit == 10.0 and flight.ceiling == 5.0, "set_bounds overrides wall and ceiling")
	player.global_position = Vector3(15.0, g + 8.0, -15.0)
	player.velocity = Vector3(3.0, 2.0, -3.0)
	flight._clamp_bounds(g)
	var p := player.global_position
	check(is_equal_approx(p.x, 10.0) and is_equal_approx(p.z, -10.0) and is_equal_approx(p.y, g + 5.0), "Overridden bounds clamp position (%.1f, %.1f, %.1f)" % [p.x, p.y - g, p.z])
	check(player.velocity.x == 0.0 and player.velocity.z == 0.0 and player.velocity.y == 0.0, "Overridden bounds zero outgoing velocity")
	player.global_position = Vector3(-15.0, g + 1.0, 15.0)
	player.velocity = Vector3(-3.0, 0.0, 3.0)
	flight._clamp_bounds(g)
	p = player.global_position
	check(is_equal_approx(p.x, -10.0) and is_equal_approx(p.z, 10.0) and is_equal_approx(p.y, g + 1.0), "Negative wall side clamps too")

	flight.set_bounds(INF, INF)
	player.global_position = Vector3(300.0, g + 200.0, -300.0)
	player.velocity = Vector3(1.0, 1.0, 1.0)
	flight._clamp_bounds(g)
	p = player.global_position
	check(p.is_equal_approx(Vector3(300.0, g + 200.0, -300.0)) and player.velocity.is_equal_approx(Vector3(1.0, 1.0, 1.0)), "No bounds (INF) leaves position and velocity untouched")
	flight.set_bounds(0.0, -1.0)
	flight._clamp_bounds(g)
	check(player.global_position.is_equal_approx(Vector3(300.0, g + 200.0, -300.0)), "Non-positive bounds also mean no limit")

	# Live flight obeys the overridden ceiling and wall.
	flight.set_bounds(INF, 5.0)
	player.global_position = Vector3(0.0, g + 4.0, 0.0)
	player.velocity = Vector3.ZERO
	Input.action_press("jump")
	var max_h := -INF
	for i in 50:
		await frames(1)
		max_h = maxf(max_h, player.global_position.y - g)
	Input.action_release("jump")
	check(max_h <= 5.05 and max_h >= 4.3, "Overridden ceiling holds while rising (max %.2f m)" % max_h)
	flight.set_bounds(10.0, INF)
	player.global_position = Vector3(8.0, g + 3.0, 0.0)
	player.velocity = Vector3.ZERO
	rig.yaw = -PI * 0.5
	Input.action_press("move_forward")
	var max_x := -INF
	for i in 90:
		await frames(1)
		max_x = maxf(max_x, player.global_position.x)
	Input.action_release("move_forward")
	check(max_x <= 10.05 and player.global_position.x >= 9.0, "Overridden wall holds while flying (max x %.2f)" % max_x)
	flight.reset_bounds()
	check(flight.wall_limit == 59.5 and flight.ceiling == 25.0, "reset_bounds restores defaults")
	dismount("test")

func provider_checks() -> void:
	await mount_at(0.0, 0.0)
	var world: Node = player.get_parent()
	var g_terrain := ground_at(3.0, 4.0)
	var expected := 12.0 + 3.0 * 0.5 + 4.0 * 0.25
	check(absf(flight._ground_height(3.0, 4.0) - g_terrain) < 0.001, "Without a provider ground height comes from Terrain3D")

	# Provider appearing at runtime in the group.
	var fake := FakeGround.new()
	fake.name = "FakeGround"
	world.add_child(fake)
	fake.add_to_group("ground_provider")
	check(absf(flight._ground_height(3.0, 4.0) - expected) < 0.001, "Group ground_provider with height_at supplies ground height (%.2f)" % flight._ground_height(3.0, 4.0))
	player.global_position = Vector3(3.0, expected + 1.5, 4.0)
	player.velocity = Vector3.ZERO
	Input.action_press("fly_down")
	var landed := false
	for i in 120:
		await frames(1)
		if not flight.active:
			landed = true
			break
	Input.action_release("fly_down")
	check(landed and absf(player.global_position.y - expected) < 0.15, "Flight lands on the provider's surface (y %.2f vs %.2f)" % [player.global_position.y, expected])

	# Freed provider falls back to Terrain3D.
	fake.queue_free()
	await frames(3)
	check(absf(flight._ground_height(3.0, 4.0) - g_terrain) < 0.001, "After the provider is freed ground height falls back to Terrain3D")

	# Provider added back, then a second provider takes over; explicit sets override group.
	var fake2 := FakeGround.new()
	fake2.name = "FakeGround2"
	fake2.base = 20.0
	world.add_child(fake2)
	fake2.add_to_group("ground_provider")
	check(absf(flight._ground_height(3.0, 4.0) - (20.0 + 1.5 + 1.0)) < 0.001, "A new ground_provider is picked up at runtime")
	flight.ground_provider = fake2
	check(absf(flight._ground_height(3.0, 4.0) - (20.0 + 1.5 + 1.0)) < 0.001, "Explicit ground_provider is used")
	fake2.remove_from_group("ground_provider")
	flight.ground_provider = null
	fake2.queue_free()
	await frames(3)
	check(absf(flight._ground_height(3.0, 4.0) - g_terrain) < 0.001, "Removed provider falls back to Terrain3D")

	# An explicit provider freed while assigned falls back cleanly.
	var fake3 := FakeGround.new()
	fake3.name = "FakeGround3"
	fake3.base = 30.0
	world.add_child(fake3)
	flight.ground_provider = fake3
	check(absf(flight._ground_height(3.0, 4.0) - (30.0 + 1.5 + 1.0)) < 0.001, "Explicit provider supplies ground height")
	fake3.queue_free()
	await frames(3)
	check(absf(flight._ground_height(3.0, 4.0) - g_terrain) < 0.001, "Freed explicit provider falls back to Terrain3D")
	dismount("test")
