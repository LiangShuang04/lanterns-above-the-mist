extends SceneTree
## Story 014 spear attack motion tests:
## godot --headless --path . --script res://tests/test_attack_motion.gd

const AttackMotion = preload("res://scripts/weapons/attack_motion.gd")
const MAIN_SCENE := "res://scenes/main.tscn"
const MOTION_PATH := "res://data/attack_motion.json"
const SPEARS := ["salvaged_spear", "glass_shard_spear", "rebar_trident"]
const OTHER_WEAPON := "rusty_machete"
const ATTACK_RECOVER := 0.36
const FIXED_DT := 1.0 / 60.0
const LEFT_HAND_MAX_ERROR := 0.03
const SHAFT_MAX_ANGLE_DEG := 15.0
const SIDEWAYS_MAX := 0.25
const STRAIGHT_MAX := 0.06
const BODY_RADIUS := 0.12
const GROUND_MARGIN := 0.03
const PLATFORM_Y := 30.0

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("Attack motion tests timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func _run() -> void:
	_check_data()
	var main := load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	await _gameplay_checks(main)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	Game.inventory().clear()
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _check_data() -> void:
	check(FileAccess.file_exists(MOTION_PATH), "data/attack_motion.json exists")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MOTION_PATH)) if FileAccess.file_exists(MOTION_PATH) else null
	var data: Dictionary = {}
	if parsed is Dictionary:
		data = parsed as Dictionary
	var families: Dictionary = {}
	if data.get("families") is Dictionary:
		families = data.get("families") as Dictionary
	var spear: Dictionary = {}
	if families.get("spear") is Dictionary:
		spear = families.get("spear") as Dictionary
	check(not spear.is_empty(), "spear family is authored in data/attack_motion.json")
	for kind in ["light", "heavy"]:
		var config: Dictionary = {}
		if spear.get(kind) is Dictionary:
			config = spear.get(kind) as Dictionary
		var keys: Array = []
		if config.get("keys") is Array:
			keys = config.get("keys") as Array
		var times: Array[float] = []
		var has_contact := false
		var has_start := false
		var pose_ok := true
		var hand_ok := true
		for raw in keys:
			var key: Dictionary = raw as Dictionary
			var t := float(key.get("t", 0.0))
			times.append(t)
			if is_equal_approx(t, 0.0):
				has_contact = true
			if t <= -0.2:
				has_start = true
			var pose: Variant = key.get("pose", {})
			if not (pose is Dictionary) or not (pose as Dictionary).has("torso") or not (pose as Dictionary).has("pelvis") or not (pose as Dictionary).has("fore_l") or not (pose as Dictionary).has("fore_r"):
				pose_ok = false
			var rh: Variant = key.get("r_hand", null)
			if not (rh is Array) or (rh as Array).size() != 3:
				hand_ok = false
		var sorted := true
		for i in range(1, times.size()):
			if times[i] <= times[i - 1]:
				sorted = false
		check(keys.size() >= 4 and sorted and has_contact and has_start, "%s: %d key poses sorted with times relative to contact (start <= -0.2 s, contact at 0)" % [kind, keys.size()])
		check(pose_ok and hand_ok, "%s: every key has body pose eulers and a 3D rear-hand target" % kind)
	var light_cfg: Dictionary = spear.get("light", {}) as Dictionary
	var heavy_cfg: Dictionary = spear.get("heavy", {}) as Dictionary
	check(not light_cfg.is_empty() and not heavy_cfg.is_empty() and _config_differs(light_cfg, heavy_cfg), "light and heavy are distinct authored motions")

func _config_differs(a: Dictionary, b: Dictionary) -> bool:
	var ka: Array = a.get("keys", []) as Array
	var kb: Array = b.get("keys", []) as Array
	if ka.size() != kb.size():
		return true
	for i in ka.size():
		if str((ka[i] as Dictionary).get("pose", {})) != str((kb[i] as Dictionary).get("pose", {})):
			return true
		if str((ka[i] as Dictionary).get("r_hand", [])) != str((kb[i] as Dictionary).get("r_hand", [])):
			return true
	return false

func _gameplay_checks(main: Node3D) -> void:
	# A clean flat platform at the standard test height keeps the ground check exact.
	var platform := StaticBody3D.new()
	platform.name = "AttackMotionFloor"
	var shape := BoxShape3D.new()
	shape.size = Vector3(40, 1, 40)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	platform.add_child(collision)
	main.add_child(platform)
	platform.global_position = Vector3(100, PLATFORM_Y - 0.5, 100)
	for group in ["enemy", "npc"]:
		for actor in get_nodes_in_group(group):
			if actor.has_method("set_physics_process"):
				actor.set_physics_process(false)
				actor.set_process(false)
	if Game.state():
		Game.state().set_physics_process(false)
	var player := main.get_node("Player") as CharacterBody3D
	var visuals := player.get_node_or_null("WeaponVisuals") as WeaponVisuals
	check(visuals != null, "WeaponVisuals is attached to the player")
	if visuals == null:
		return
	player.global_position = Vector3(100, PLATFORM_Y + 0.05, 100)
	player.velocity = Vector3.ZERO
	player.get_node("Model").rotation.y = 0.0
	for i in 90:
		await frames(1)
		if player.is_on_floor() and str(player.get("state")) == "idle":
			break
	await frames(10)
	check(player.is_on_floor(), "Player settles on the test platform")
	var inv := Game.inventory()
	inv.clear()
	var light_metrics := {}
	var heavy_metrics := {}
	for id in SPEARS:
		inv.clear()
		inv.add(id, 1)
		var slot: int = inv.slots.find_custom(func(s): return s.get("id") == id)
		check(slot >= 0 and inv.equip(slot), "%s is added and equipped" % id)
		await frames(4)
		if visuals.weapon_id != id or visuals.weapon == null:
			check(false, "%s weapon model is attached before the attack" % id)
			continue
		player.set_physics_process(false)
		player.velocity = Vector3.ZERO
		player.get_node("Model").rotation.y = 0.0
		var idle_grip := visuals.weapon.transform
		var metrics_light := _drive_attack(player, visuals, "light")
		var metrics_heavy := _drive_attack(player, visuals, "heavy")
		if id == "salvaged_spear":
			light_metrics = metrics_light
			heavy_metrics = metrics_heavy
		# Idle/carry grip is restored after the spear attack.
		player._set_state("idle")
		player.attack_clock = -1.0
		visuals._physics_process(FIXED_DT)
		var restored := visuals.weapon.transform if visuals.weapon else Transform3D.IDENTITY
		check(_tf_diff(restored, idle_grip) < 0.002, "%s: idle/carry grip is restored after the attack (diff %.4f)" % [id, _tf_diff(restored, idle_grip)])
	await _other_family_checks(player, visuals, inv)
	_check_heavy_vs_light(light_metrics, heavy_metrics)

func _drive_attack(player: CharacterBody3D, visuals: WeaponVisuals, kind: String) -> Dictionary:
	player._set_state("idle")
	player.attack_clock = -1.0
	player.set_physics_process(false)
	var base_body_y: float = player.body.position.y
	var contact: float = float(player.play_attack(kind))
	var handled_all := true
	if contact <= 0.0 or str(player.get("state")) != "attack":
		check(false, "%s attack starts on the player (contact %.2f)" % [kind, contact])
		return {}
	var total := contact + ATTACK_RECOVER
	var times: Array[float] = []
	var step_index := 0
	while float(step_index) * FIXED_DT < total:
		var sample_t := float(step_index) * FIXED_DT
		if sample_t > contact and (times.is_empty() or times[times.size() - 1] < contact - 0.0001):
			times.append(contact)
		times.append(sample_t)
		step_index += 1
	if times.is_empty() or times[times.size() - 1] < contact - 0.0001:
		times.append(contact)
	times.append(total)
	var weapon_len := float(AttackMotion._length(player))
	var ground_y := player.global_position.y
	var model := player.get_node("Model") as Node3D
	var max_left_error := 0.0
	var max_angle := 0.0
	var min_ground := INF
	var body_clear := true
	var hands_clear := true
	var right_rear := true
	var tip_start := Vector3.ZERO
	var tip_contact := Vector3.ZERO
	var have_start := false
	var tip_points: Array[Vector3] = []
	var tip_forwards: Array[float] = []
	var contact_index := -1
	var min_forward := INF
	var min_body_y := INF
	var step_l_contact := Vector3.ZERO
	var step_r_contact := Vector3.ZERO
	var saw_contact := false
	for idx in times.size():
		var t: float = times[idx]
		player.attack_clock = t
		player.body.position.y = base_body_y
		var targets: Dictionary = {}
		for n in player.parts:
			targets[n] = Vector3.ZERO
		var handled := AttackMotion.pose(player, targets, FIXED_DT)
		if not handled:
			handled_all = false
		_apply_targets(player, targets)
		player.call("_feet", FIXED_DT, 0.0, 1.0)
		AttackMotion.post_pose(player)
		visuals._physics_process(FIXED_DT)
		var weapon: Node3D = visuals.weapon
		if weapon == null:
			continue
		var palm_l: Node3D = player.call("get_hand", "left") as Node3D
		var palm_r: Node3D = player.call("get_hand", "right") as Node3D
		if palm_l == null or palm_r == null:
			continue
		var weapon_tf := weapon.global_transform
		var inv_xf := weapon_tf.affine_inverse()
		max_left_error = maxf(max_left_error, _point_to_shaft_distance(inv_xf * palm_l.global_position, weapon_len))
		var left_local := inv_xf * palm_l.global_position
		var right_local := inv_xf * palm_r.global_position
		if absf(right_local.y) > 0.05 or left_local.y < right_local.y + 0.15:
			right_rear = false
		var shaft_dir := weapon_tf.basis.y.normalized()
		var facing := -model.global_basis.z
		facing.y = 0.0
		facing = facing.normalized()
		var angle := rad_to_deg(acos(clampf(shaft_dir.dot(facing), -1.0, 1.0)))
		var tip := weapon_tf * Vector3(0.0, weapon_len, 0.0)
		var upper_tip := weapon_tf * Vector3(0.0, -float(AttackMotion._grip_length(player)), 0.0)
		min_ground = minf(min_ground, minf(tip.y, upper_tip.y) - ground_y)
		min_ground = minf(min_ground, minf(palm_l.global_position.y, palm_r.global_position.y) - ground_y)
		var foot_l: Node3D = player.parts["foot_l"]
		var foot_r: Node3D = player.parts["foot_r"]
		min_ground = minf(min_ground, minf(foot_l.global_position.y, foot_r.global_position.y) - 0.235 - ground_y)
		if not _shaft_clear_of_body(weapon_tf, weapon_len, float(AttackMotion._grip_length(player)), model):
			body_clear = false
		if not _palm_clear_of_body(palm_l.global_position, model) or not _palm_clear_of_body(palm_r.global_position, model):
			hands_clear = false
		var forward_pos := (tip - player.global_position).dot(facing)
		if not have_start:
			have_start = true
			tip_start = tip
		if t <= contact:
			tip_points.append(tip)
			tip_forwards.append(forward_pos)
			min_forward = minf(min_forward, forward_pos)
			if absf(t - contact) < 0.0001:
				tip_contact = tip
				contact_index = tip_points.size() - 1
				max_angle = maxf(max_angle, angle)
				step_l_contact = AttackMotion.foot_offset(player, "l")
				step_r_contact = AttackMotion.foot_offset(player, "r")
				saw_contact = true
		min_body_y = minf(min_body_y, (player.body.position.y - base_body_y))
	var facing := -model.global_basis.z
	facing.y = 0.0
	facing = facing.normalized()
	var contact_forward := (tip_contact - player.global_position).dot(facing)
	var straight_error := 0.0
	var sideways := 0.0
	var forward_travel := (tip_contact - tip_start).dot(facing)
	if contact_index >= 0 and tip_points.size() >= 2:
		# The wind-up is the coiled/drawn-back extreme; from there to contact the tip
		# must travel forward along a near-straight line.
		var windup_index := 0
		var lowest := INF
		for i in range(0, contact_index + 1):
			if tip_forwards[i] < lowest:
				lowest = tip_forwards[i]
				windup_index = i
		tip_start = tip_points[windup_index]
		forward_travel = (tip_contact - tip_start).dot(facing)
		var start_p := tip_start
		var end_p := tip_contact
		var span := end_p - start_p
		var span_len := span.length()
		for i in range(windup_index, contact_index + 1):
			var p := tip_points[i]
			sideways = maxf(sideways, _lateral_offset(p - start_p, facing))
			if span_len > 0.05:
				var u := clampf((p - start_p).dot(span) / (span_len * span_len), 0.0, 1.0)
				straight_error = maxf(straight_error, p.distance_to(start_p + span * u))
	# Timing/damage/reach untouched: the player's contact times are still 0.28 / 0.52.
	var expected_contact := 0.28 if kind == "light" else 0.52
	check(is_equal_approx(contact, expected_contact), "%s: contact time is unchanged (%.2f s)" % [kind, contact])
	check(handled_all, "%s: AttackMotion.pose handles the spear attack on every frame" % kind)
	check(max_left_error <= LEFT_HAND_MAX_ERROR, "%s: left hand stays on the shaft (max %.4f m <= %.2f)" % [kind, max_left_error, LEFT_HAND_MAX_ERROR])
	check(right_rear, "%s: right hand is the rear hand and left hand the front hand on the shaft" % kind)
	check(saw_contact and max_angle <= SHAFT_MAX_ANGLE_DEG, "%s: shaft at contact is within 15 deg of facing (%.2f deg)" % [kind, max_angle])
	check(contact_forward > 0.5, "%s: spear tip at contact is in front of the player (%.2f m)" % [kind, contact_forward])
	check(forward_travel > 0.05, "%s: tip moves forward from wind-up to contact (%.3f m)" % [kind, forward_travel])
	check(sideways < SIDEWAYS_MAX and straight_error < STRAIGHT_MAX, "%s: wind-up to contact tip path is near straight (sideways %.3f m, line error %.3f m)" % [kind, sideways, straight_error])
	check(min_ground >= -GROUND_MARGIN, "%s: spear, hands and boots stay out of the ground (min %.3f m)" % [kind, min_ground])
	check(body_clear and hands_clear, "%s: shaft and hands never pass through the body" % kind)
	player.body.position.y = base_body_y
	return {
		"forward_travel": forward_travel,
		"body_drop": min_body_y,
		"draw_forward": min_forward,
		"contact_forward": contact_forward,
		"step_l": step_l_contact,
		"step_r": step_r_contact,
		"kind": kind,
	}

func _check_heavy_vs_light(light: Dictionary, heavy: Dictionary) -> void:
	if light.is_empty() or heavy.is_empty():
		check(false, "light and heavy metrics were collected")
		return
	check(float(heavy.get("forward_travel", 0.0)) > float(light.get("forward_travel", 0.0)) * 1.25, "heavy thrust travels longer than light (%.3f m > %.3f m)" % [float(heavy.get("forward_travel", 0.0)), float(light.get("forward_travel", 0.0))])
	check(float(heavy.get("body_drop", 0.0)) < float(light.get("body_drop", 0.0)) - 0.03, "heavy stance is deeper than light (%.3f m vs %.3f m)" % [float(heavy.get("body_drop", 0.0)), float(light.get("body_drop", 0.0))])
	var light_step: Vector3 = light.get("step_l", Vector3.ZERO)
	var heavy_step: Vector3 = heavy.get("step_l", Vector3.ZERO)
	check(heavy_step.z < -0.12 and absf(light_step.z) <= 0.06, "heavy takes a forward lunge step, light does not (heavy z %.2f, light z %.2f)" % [heavy_step.z, light_step.z])
	check(float(heavy.get("draw_forward", INF)) < float(light.get("draw_forward", -INF)) - 0.05, "heavy draws the spear back further than light (tip forward %.2f vs %.2f at the draw)" % [float(heavy.get("draw_forward", INF)), float(light.get("draw_forward", -INF))])

func _other_family_checks(player: CharacterBody3D, visuals: WeaponVisuals, inv) -> void:
	inv.clear()
	inv.add(OTHER_WEAPON, 1)
	var slot: int = inv.slots.find_custom(func(s): return s.get("id") == OTHER_WEAPON)
	inv.equip(slot)
	await frames(4)
	player.set_physics_process(false)
	player._set_state("idle")
	player.attack_clock = -1.0
	var contact: float = float(player.play_attack("light"))
	check(contact > 0.0 and str(player.get("state")) == "attack", "non-spear attack starts for the family guard check")
	check(not AttackMotion.is_spear(player), "%s is not a spear" % OTHER_WEAPON)
	player.attack_clock = contact * 0.5
	var sentinel := Vector3(0.11, 0.22, 0.33)
	var targets := {"torso": sentinel}
	var body_before: float = player.body.position.y
	var hand_before: Vector3 = player.parts["hand_l"].global_position
	var handled := AttackMotion.pose(player, targets, FIXED_DT)
	AttackMotion.post_pose(player)
	var unchanged := targets.size() == 1 and (targets["torso"] as Vector3).is_equal_approx(sentinel)
	check(not handled and unchanged, "other families are not handled: targets keep today's motion")
	check(is_equal_approx(player.body.position.y, body_before) and player.parts["hand_l"].global_position.is_equal_approx(hand_before), "other families keep their body and arm pose")
	var offset := AttackMotion.foot_offset(player, "l")
	check(offset.is_equal_approx(Vector3.ZERO), "other families get no spear lunge foot offset")
	# A non-spear two-hand weapon also keeps its grip through an attack.
	var two_hand := "junk_sledgehammer"
	inv.clear()
	inv.add(two_hand, 1)
	slot = inv.slots.find_custom(func(s): return s.get("id") == two_hand)
	inv.equip(slot)
	await frames(4)
	player.set_physics_process(false)
	player._set_state("idle")
	player.attack_clock = -1.0
	var base_grip: Transform3D = visuals.weapon.transform if visuals.weapon else Transform3D.IDENTITY
	player._set_state("attack")
	player.attack_kind = "light"
	player.attack_clock = 0.1
	visuals._physics_process(FIXED_DT)
	var during: Transform3D = visuals.weapon.transform if visuals.weapon else Transform3D.IDENTITY
	check(visuals.weapon_id == two_hand and _tf_diff(base_grip, during) < 0.002, "non-spear two-hand attack leaves the weapon grip untouched")
	player._set_state("idle")
	player.attack_clock = -1.0
	player.attack_kind = ""
	visuals._physics_process(FIXED_DT)

func _apply_targets(player: CharacterBody3D, targets: Dictionary) -> void:
	var parts: Dictionary = player.parts
	var rests: Dictionary = player.rests
	for n in targets:
		if not parts.has(n):
			continue
		var p: Node3D = parts[n]
		var rest: Transform3D = rests[n]
		var e: Vector3 = targets[n]
		var goal: Quaternion = rest.basis.get_rotation_quaternion() * Quaternion.from_euler(e)
		p.transform = Transform3D(Basis(goal), rest.origin)

func _point_to_shaft_distance(local: Vector3, length: float) -> float:
	var y := clampf(local.y, 0.0, length)
	return Vector3(local.x, local.y - y, local.z).length()

func _lateral_offset(delta_point: Vector3, facing: Vector3) -> float:
	var forward_part := delta_point.dot(facing) * facing
	return (delta_point - forward_part).length()

func _shaft_clear_of_body(weapon_tf: Transform3D, length: float, grip_len: float, model: Node3D) -> bool:
	var inv_model := model.global_transform.affine_inverse()
	var steps := int(ceil((length + grip_len) / 0.04))
	for i in steps + 1:
		var y := lerpf(-grip_len, length, float(i) / float(maxi(steps, 1)))
		var world := weapon_tf * Vector3(0.0, y, 0.0)
		var local := inv_model * world
		if local.y < 0.7 or local.y > 1.55:
			continue
		if Vector2(local.x, local.z).length() < BODY_RADIUS:
			return false
	return true

func _palm_clear_of_body(palm: Vector3, model: Node3D) -> bool:
	var local := model.global_transform.affine_inverse() * palm
	if local.y < 0.7 or local.y > 1.55:
		return true
	return Vector2(local.x, local.z).length() >= BODY_RADIUS

func _tf_diff(a: Transform3D, b: Transform3D) -> float:
	var basis_diff := maxf((a.basis.x - b.basis.x).length(), maxf((a.basis.y - b.basis.y).length(), (a.basis.z - b.basis.z).length()))
	return maxf(a.origin.distance_to(b.origin), basis_diff)
