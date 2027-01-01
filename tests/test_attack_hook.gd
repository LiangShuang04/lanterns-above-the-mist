extends "res://tests/run_tests.gd"
## Story 008: player.gd hook for per-weapon attack motion (scripts/weapons/attack_motion.gd).
## A stub script written to user:// proves the three guarded calls (pose, foot_offset,
## post_pose), true/false pose handling (default twist skipped vs kept), the foot offset
## applied and never accumulating in the stored plant point (both _feet and _run_pose),
## and that a missing file leaves behaviour identical to the default motion and timing.

const STUB_PATH := "user://test_attack_hook_stub.gd"
const MISSING_PATH := "user://test_attack_hook_missing.gd"
const DT := 1.0 / 60.0
const PLATFORM_POS := Vector3(100, 29.5, 100)
const PLAYER_POS := Vector3(100, 30.05, 100)
const OFFSET_L := Vector3(0.12, 0.0, 0.0)
const RUN_OFFSET_L := Vector3(0.2, 0.0, 0.0)
const STUB_SOURCE := """extends RefCounted

static func _bump(player: Node, key: String) -> void:
	player.set_meta(key, int(player.get_meta(key, 0)) + 1)

static func pose(player: Node, targets: Dictionary, delta: float) -> bool:
	_bump(player, "am_pose_calls")
	if str(player.get("state")) != "attack":
		_bump(player, "am_bad_state")
	player.set_meta("am_pose_delta", delta)
	if not bool(player.get_meta("am_pose_handled", false)):
		return false
	var head: Vector3 = targets.get("head", Vector3.ZERO)
	targets["head"] = head + Vector3(0.5, 0.0, 0.0)
	return true

static func foot_offset(player: Node, side: String) -> Vector3:
	_bump(player, "am_foot_calls")
	if str(player.get("state")) != "attack":
		_bump(player, "am_bad_state")
	var sides: Dictionary = player.get_meta("am_foot_sides", {})
	sides[side] = int(sides.get(side, 0)) + 1
	player.set_meta("am_foot_sides", sides)
	if side == "l":
		var off_l: Vector3 = player.get_meta("am_offset_l", Vector3.ZERO)
		return off_l
	var off_r: Vector3 = player.get_meta("am_offset_r", Vector3.ZERO)
	return off_r

static func post_pose(player: Node) -> void:
	_bump(player, "am_post_calls")
	if str(player.get("state")) != "attack":
		_bump(player, "am_bad_state")
	var parts: Dictionary = player.get("parts")
	var foot_l: Node3D = parts["foot_l"]
	player.set_meta("am_post_foot_l", foot_l.global_position)
"""

func _initialize() -> void:
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("Test suite timed out")
		quit(1)
	)

func _run() -> void:
	if Game.state():
		Game.state().set_physics_process(false)
	if Game.vitals():
		Game.vitals().reset()
	for enemy in get_nodes_in_group("enemy"):
		if enemy is Node:
			(enemy as Node).set_physics_process(false)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	var player := main.get_node("Player") as CharacterBody3D
	var platform := StaticBody3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(100, 1, 100)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	platform.add_child(collision)
	main.add_child(platform)
	platform.position = PLATFORM_POS
	_write_stub()
	await _no_file_checks(player)
	await _stub_direct_checks(player)
	await _stub_frame_checks(player)
	await _direct_paths_checks(player)
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _write_stub() -> void:
	var f := FileAccess.open(STUB_PATH, FileAccess.WRITE)
	check(f != null, "stub script can be written to user://")
	if f == null:
		return
	f.store_string(STUB_SOURCE)
	f.close()
	check(ResourceLoader.exists(STUB_PATH), "stub script exists at %s" % STUB_PATH)

func _reset_meta(player: CharacterBody3D) -> void:
	player.set_meta("am_pose_calls", 0)
	player.set_meta("am_foot_calls", 0)
	player.set_meta("am_post_calls", 0)
	player.set_meta("am_bad_state", 0)
	player.set_meta("am_foot_sides", {})
	player.set_meta("am_pose_handled", false)
	player.set_meta("am_pose_delta", 0.0)
	player.set_meta("am_offset_l", Vector3.ZERO)
	player.set_meta("am_offset_r", Vector3.ZERO)
	player.set_meta("am_post_foot_l", Vector3.ZERO)

func _reset_player(player: CharacterBody3D, pos: Vector3) -> void:
	for action in ["move_forward", "move_back", "move_left", "move_right", "sprint", "jump", "dodge", "attack"]:
		Input.action_release(action)
	if player.state == "ragdoll":
		player.set_ragdoll(false)
	player.set_meditating(false)
	player.attack_clock = -1.0
	player.cast_clock = -1.0
	player.dodge_clock = -1.0
	player.invulnerable = false
	player.air_dashing = false
	player.air_dash_available = true
	player.jump_pending = false
	player.jump_buffer = 0.0
	player.attack_buffer = ""
	player.attack_buffer_clock = 0.0
	player.dodge_buffer = Vector3.ZERO
	player.dodge_buffer_clock = 0.0
	player.stagger = 0.0
	player.coyote_clock = 0.0
	player.flinch = Vector3.ZERO
	player.landing_compression = 0.0
	player.landing_penalty = 0.0
	player.recovering = false
	player.recovery_pose.clear()
	player.previous_ground_speed = 0.0
	player.global_position = pos
	player.velocity = Vector3.ZERO
	player.fall_peak = pos.y
	player.model.rotation.y = 0.0
	player.get_node("CameraRig").yaw = 0.0
	player._set_state("idle")

func _zero_targets(player: CharacterBody3D) -> Dictionary:
	var targets := {}
	for n in player.parts:
		targets[n] = Vector3.ZERO
	return targets

func _default_torso_yaw(clock: float, contact: float) -> float:
	var t := clock - 0.035
	var wind := smoothstep(0.0, contact * 0.5, t)
	var swing := smoothstep(contact * 0.5, contact - 0.105, t)
	var settle := 1.0 - smoothstep(contact, contact + 0.25, t)
	var angle := (wind * -0.45 + swing * 1.3) * settle
	return angle * 0.55

func _no_file_checks(player: CharacterBody3D) -> void:
	player.attack_motion_path = MISSING_PATH
	_reset_player(player, PLAYER_POS)
	player.set_physics_process(true)
	await frames(60)
	check(not player._attack_motion_can("pose") and not player._attack_motion_can("foot_offset") and not player._attack_motion_can("post_pose"),
		"no-file: all three hooks resolve to no-ops")
	check(player._attack_motion_resolved and player._attack_motion_script == null,
		"no-file: missing path is resolved once and ignored")
	player.set_physics_process(false)
	player.state = "attack"
	player.attack_clock = 0.14
	player.attack_contact = 0.28
	player.attack_kind = "light"
	player.flinch = Vector3.ZERO
	var targets := _zero_targets(player)
	player._combat_pose(targets, DT)
	var expected_yaw := _default_torso_yaw(0.14, 0.28)
	var got_yaw: float = (targets["torso"] as Vector3).y
	check(absf(expected_yaw) > 0.05 and is_equal_approx(got_yaw, expected_yaw),
		"no-file: default attack twist unchanged (torso yaw %.4f, expected %.4f)" % [got_yaw, expected_yaw])
	check((targets["head"] as Vector3).length() < 1e-6, "no-file: no pose hook mutation")
	player.attack_clock = -1.0
	_reset_player(player, PLAYER_POS)
	player.set_physics_process(true)
	await frames(45)
	var base_l: Vector3 = player.parts["foot_l"].global_position
	var inv: Basis = player.model.global_basis.inverse()
	var hits := [0]
	var cb := func(kind: String):
		if kind == "light":
			hits[0] += 1
	player.attack_landed.connect(cb)
	var start_time: float = player.time
	var delay: float = player.play_attack("light")
	var contact_time := -1.0
	var max_foot_drift := 0.0
	var frames_attacking := 0
	for i in 100:
		await frames(1)
		if contact_time < 0.0 and hits[0] > 0:
			contact_time = player.time - start_time
		if player.state == "attack":
			frames_attacking += 1
			max_foot_drift = maxf(max_foot_drift, (inv * (player.parts["foot_l"].global_position - base_l)).length())
		elif frames_attacking > 0:
			break
	player.attack_landed.disconnect(cb)
	var total_time: float = player.time - start_time
	check(delay == 0.28 and hits[0] == 1, "no-file: light attack timing unchanged (delay %.3f, landed %d time(s))" % [delay, hits[0]])
	check(contact_time > 0.0 and absf(contact_time - delay) <= 0.05, "no-file: contact lands at %.3f s (expected %.3f)" % [contact_time, delay])
	check(absf(total_time - (delay + 0.36)) <= 0.08, "no-file: attack ends after contact + 0.36 s (%.3f s)" % total_time)
	check(frames_attacking >= 10 and max_foot_drift < 0.08, "no-file: feet stay near their neutral stance through the attack (drift %.4f m)" % max_foot_drift)

func _stub_direct_checks(player: CharacterBody3D) -> void:
	player.attack_motion_path = STUB_PATH
	_reset_meta(player)
	player.set_physics_process(false)
	player._set_state("attack")
	player.state = "attack"
	player.attack_clock = 0.14
	player.attack_contact = 0.28
	player.attack_kind = "light"
	player.flinch = Vector3.ZERO
	var first_targets := _zero_targets(player)
	player._combat_pose(first_targets, DT)
	var loaded: Script = player._attack_motion_script
	var expected_yaw := _default_torso_yaw(0.14, 0.28)
	var first_yaw: float = (first_targets["torso"] as Vector3).y
	check(loaded != null and int(player.get_meta("am_pose_calls", 0)) == 1, "stub: pose called once from _combat_pose")
	check(is_equal_approx(first_yaw, expected_yaw), "stub: pose -> false keeps the default twist (torso yaw %.4f, expected %.4f)" % [first_yaw, expected_yaw])
	check(absf(float(player.get_meta("am_pose_delta", 0.0)) - DT) < 1e-6, "stub: pose receives delta")
	player.set_meta("am_pose_handled", true)
	var handled := _zero_targets(player)
	player._combat_pose(handled, DT)
	check(int(player.get_meta("am_pose_calls", 0)) == 2 and player._attack_motion_script == loaded,
		"stub: script is cached (loaded once, same Script object on repeated calls)")
	check((handled["torso"] as Vector3).length() < 1e-6 and absf((handled["head"] as Vector3).x - 0.5) < 1e-6,
		"stub: pose -> true skips the default twist and keeps its own targets (torso %s, head %s)" % [str(handled["torso"]), str(handled["head"])])
	player.state = "idle"
	var idle_targets := _zero_targets(player)
	player._combat_pose(idle_targets, DT)
	check(int(player.get_meta("am_pose_calls", 0)) == 2, "stub: pose is not called outside state == attack")
	player.attack_clock = -1.0
	player.attack_motion_path = MISSING_PATH
	check(not player._attack_motion_resolved and player._attack_motion_script == null,
		"stub: overriding the path resets the cached script")
	player.set_physics_process(true)

func _stub_frame_checks(player: CharacterBody3D) -> void:
	player.attack_motion_path = STUB_PATH
	_reset_meta(player)
	player.set_meta("am_pose_handled", true)
	player.set_meta("am_offset_l", OFFSET_L)
	player.set_meta("am_offset_r", Vector3.ZERO)
	_reset_player(player, PLAYER_POS)
	player.set_physics_process(true)
	await frames(60)
	var base_l := Vector3.ZERO
	var base_r := Vector3.ZERO
	var samples := 5
	for i in samples:
		await frames(1)
		base_l += player.parts["foot_l"].global_position
		base_r += player.parts["foot_r"].global_position
	base_l /= float(samples)
	base_r /= float(samples)
	var base_point_l: Vector3 = player.feet["l"].point
	var inv: Basis = player.model.global_basis.inverse()
	player.play_attack("light")
	var attacking_frames := 0
	var max_apply_err := 0.0
	var min_off := INF
	var max_off := -INF
	var max_point_drift := 0.0
	var max_right_delta := 0.0
	var max_post_err := 0.0
	var post_samples := 0
	for i in 90:
		await frames(1)
		if player.state != "attack":
			break
		attacking_frames += 1
		var dl: Vector3 = inv * (player.parts["foot_l"].global_position - base_l)
		var dr: Vector3 = inv * (player.parts["foot_r"].global_position - base_r)
		var pl: Vector3 = player.feet["l"].point
		max_point_drift = maxf(max_point_drift, Vector2(pl.x - base_point_l.x, pl.z - base_point_l.z).length())
		max_right_delta = maxf(max_right_delta, dr.length())
		if attacking_frames > 3:
			max_apply_err = maxf(max_apply_err, absf(dl.x - OFFSET_L.x))
			min_off = minf(min_off, dl.x)
			max_off = maxf(max_off, dl.x)
		var post_foot: Variant = player.get_meta("am_post_foot_l", null)
		if post_foot is Vector3:
			post_samples += 1
			max_post_err = maxf(max_post_err, (post_foot as Vector3).distance_to(player.parts["foot_l"].global_position))
	var pose_calls: int = int(player.get_meta("am_pose_calls", 0))
	var foot_calls: int = int(player.get_meta("am_foot_calls", 0))
	var post_calls: int = int(player.get_meta("am_post_calls", 0))
	var bad_state: int = int(player.get_meta("am_bad_state", 0))
	var sides: Dictionary = player.get_meta("am_foot_sides", {})
	check(attacking_frames >= 10 and pose_calls >= 10 and post_calls == pose_calls,
		"stub: pose (%d) and post_pose (%d) called once per attacking frame (%d frames)" % [pose_calls, post_calls, attacking_frames])
	check(foot_calls == pose_calls * 2 and int(sides.get("l", 0)) == pose_calls and int(sides.get("r", 0)) == pose_calls,
		"stub: foot_offset called for both feet every attack frame (l %d, r %d, total %d)" % [int(sides.get("l", 0)), int(sides.get("r", 0)), foot_calls])
	check(bad_state == 0, "stub: all hook calls happen in state == attack (bad-state calls %d)" % bad_state)
	check(max_apply_err < 0.03, "stub: foot_offset shifts the left foot IK target (local x error %.4f m)" % max_apply_err)
	check(max_off - min_off < 0.01, "stub: foot offset does not accumulate over the attack (span %.4f m)" % (max_off - min_off))
	check(max_point_drift < 0.01, "stub: stored plant point stays at its base (drift %.4f m)" % max_point_drift)
	check(max_right_delta < 0.02, "stub: right foot (zero offset) stays at its neutral stance (drift %.4f m)" % max_right_delta)
	check(post_samples > 0 and max_post_err < 0.005, "stub: post_pose runs after foot IK (foot mismatch %.4f m, %d samples)" % [max_post_err, post_samples])
	await frames(30)
	var after_l: Vector3 = inv * (player.parts["foot_l"].global_position - base_l)
	var point_after: Vector3 = player.feet["l"].point
	var point_after_drift := Vector2(point_after.x - base_point_l.x, point_after.z - base_point_l.z).length()
	check(after_l.length() < 0.02 and point_after_drift < 0.02,
		"stub: feet return to their stance after the attack (foot %.4f m, point %.4f m)" % [after_l.length(), point_after_drift])

func _direct_paths_checks(player: CharacterBody3D) -> void:
	player.attack_motion_path = STUB_PATH
	player.set_physics_process(false)
	_reset_meta(player)
	player.set_meta("am_offset_l", OFFSET_L)
	player.state = "attack"
	player.attack_clock = 0.1
	player.attack_contact = 0.28
	player.phase = 0.0
	player.previous_ground_speed = 0.0
	for side in player.feet:
		player.feet[side].planted = false
		player.feet[side].was_stance = false
	var point0 := Vector3.ZERO
	var foot0 := Vector3.ZERO
	var max_point_move := 0.0
	var max_foot_move := 0.0
	var inv: Basis = player.model.global_basis.inverse()
	for i in 12:
		player._feet(DT, 2.0, 1.0)
		var point: Vector3 = player.feet["l"].point
		var foot: Vector3 = player.parts["foot_l"].global_position
		if i == 0:
			point0 = point
			foot0 = foot
		else:
			max_point_move = maxf(max_point_move, Vector2(point.x - point0.x, point.z - point0.z).length())
			max_foot_move = maxf(max_foot_move, (inv * (foot - foot0)).length())
	check(max_point_move < 0.01, "_feet: constant attack foot offset never accumulates in the stored plant point (drift %.4f m over 12 frames)" % max_point_move)
	check(max_foot_move < 0.02, "_feet: the planted foot holds a constant offset (span %.4f m)" % max_foot_move)
	player.state = "attack"
	player.phase = 0.0
	player.set_meta("am_offset_l", Vector3.ZERO)
	player.set_meta("am_offset_r", Vector3.ZERO)
	player._run_pose(8.0, 1.0)
	var p0: Vector3 = player.parts["foot_l"].global_position
	player.set_meta("am_offset_l", RUN_OFFSET_L)
	player.phase = 0.0
	player._run_pose(8.0, 1.0)
	var p1: Vector3 = player.parts["foot_l"].global_position
	var run_delta: Vector3 = inv * (p1 - p0)
	check(absf(run_delta.x - RUN_OFFSET_L.x) < 0.03 and absf(run_delta.y) < 0.03 and absf(run_delta.z) < 0.03,
		"_run_pose: foot offset applied to the stance foot IK target (%s vs %s)" % [str(run_delta), str(RUN_OFFSET_L)])
	player.state = "idle"
	player.phase = 0.0
	player._run_pose(8.0, 1.0)
	var p2: Vector3 = player.parts["foot_l"].global_position
	var idle_delta: Vector3 = inv * (p2 - p0)
	check(idle_delta.length() < 0.02, "_run_pose: offset is ignored outside state == attack (delta %s)" % str(idle_delta))
	player.attack_clock = -1.0
	player._set_state("idle")
