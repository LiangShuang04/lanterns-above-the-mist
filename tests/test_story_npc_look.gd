extends SceneTree
## Story NPC look / idle tests (story 005):
##   godot --headless --path . --script res://tests/test_story_npc_look.gd

var failures := 0

const STEP := 1.0 / 60.0
const NEAR_FRONT := Vector3(1.8, 0.0, -3.2)
const BEHIND := Vector3(0.0, 0.0, 4.0)
const FAR := Vector3(30.0, 0.0, 0.0)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("Story NPC look test suite timed out")
		quit(1)
	)

func _make_body(seed_v := 0.0, y := 0.0) -> Array:
	var body := Node3D.new()
	var visual := Node3D.new()
	visual.name = "Visual"
	body.add_child(visual)
	var parts := {}
	var base_pose := {
		"arm_r": Vector3(0.10, 0.0, 0.09),
		"arm_l": Vector3(0.06, 0.0, -0.09),
		"fore_r": Vector3(0.42, 0.0, -0.06),
		"fore_l": Vector3(0.62, 0.12, 0.14),
		"hand_r": Vector3(0.06, 0.0, 0.0),
		"hand_l": Vector3(0.10, 0.0, 0.0),
		"head": Vector3(-0.03, 0.0, 0.0),
	}
	for k in ["arm_l", "arm_r", "fore_l", "fore_r", "head"]:
		var p := Node3D.new()
		p.name = k
		visual.add_child(p)
		parts[k] = p
	var look := NpcLook.new()
	body.add_child(look)
	look.setup(body, visual, parts, base_pose, seed_v)
	root.add_child(body)
	body.position = Vector3(0.0, y, 0.0)
	return [body, visual, parts, look]

func _step(look: NpcLook, pos: Vector3, frames: int, has_player := true, dialogue := false) -> void:
	for i in frames:
		look.update(STEP, pos, has_player, dialogue)

func _front_dot(body: Node3D, target: Vector3) -> float:
	var bpos := body.global_position if body.is_inside_tree() else body.position
	var to := target - bpos
	to.y = 0.0
	if to.length() < 0.001:
		return 1.0
	var front := Basis(Vector3.UP, body.rotation.y) * Vector3(0.0, 0.0, -1.0)
	return front.normalized().dot(to.normalized())

func _run() -> void:
	_ac1_front_and_behind()
	_ac2_no_tilt_and_dialogue()
	_ac3_idle()
	_ac4_far()
	await _integration()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _ac1_front_and_behind() -> void:
	# Player in front but off-center: head follows with clamped neck, body stays.
	var a := _make_body()
	var body: Node3D = a[0]
	var head: Node3D = a[2]["head"]
	var look: NpcLook = a[3]
	_step(look, NEAR_FRONT, 60)
	var rel_front := angle_difference(body.rotation.y, NpcLook.yaw_vec(NEAR_FRONT))
	check(look.is_looking(), "AC-1: player at 3.7 m in front is noticed")
	check(absf(head.rotation.y - rel_front) < 0.25, "AC-1: head follows player in front (head yaw %.2f, target %.2f)" % [head.rotation.y, rel_front])
	check(absf(head.rotation.y) <= NpcLook.HEAD_YAW_LIMIT + 0.15, "AC-1: head yaw within neck limit (%.2f <= %.2f)" % [head.rotation.y, NpcLook.HEAD_YAW_LIMIT])
	check(is_equal_approx(body.rotation.y, 0.0), "AC-1: body stays put for a front player")
	# Side edge: beyond the head limit -> body turns gradually, never snaps
	var b := _make_body()
	var body2: Node3D = b[0]
	var head2: Node3D = b[2]["head"]
	var look2: NpcLook = b[3]
	look2.update(STEP, Vector3(3.5, 0.0, 0.5), true, false)
	var first_yaw := body2.rotation.y
	check(absf(first_yaw) > 0.0 and absf(first_yaw) <= NpcLook.BODY_TURN_SPEED * STEP + 0.0001, "AC-1: body starts turning smoothly on the first frame (%.3f rad)" % first_yaw)
	var max_head := 0.0
	for i in 360:
		look2.update(STEP, Vector3(3.5, 0.0, 0.5), true, false)
		max_head = maxf(max_head, absf(head2.rotation.y - 0.0))
	check(max_head <= NpcLook.HEAD_YAW_LIMIT + 0.15, "AC-1: head never exceeds neck limit while body turns (max %.2f)" % max_head)
	check(_front_dot(body2, Vector3(3.5, 0.0, 0.5)) > 0.95, "AC-1: body ends facing a side/behind player (dot %.3f)" % _front_dot(body2, Vector3(3.5, 0.0, 0.5)))
	# Behind: body turns first, head clamped while it turns
	var c := _make_body()
	var body3: Node3D = c[0]
	var head3: Node3D = c[2]["head"]
	var look3: NpcLook = c[3]
	var clamped_all := true
	var turned_before_head := false
	for i in 240:
		look3.update(STEP, BEHIND, true, false)
		if absf(head3.rotation.y) > NpcLook.HEAD_YAW_LIMIT + 0.15:
			clamped_all = false
		if i == 5 and absf(body3.rotation.y) > 0.1:
			turned_before_head = true
	check(turned_before_head, "AC-1: body turns first for a player behind (yaw %.2f after 6 frames)" % body3.rotation.y)
	check(clamped_all, "AC-1: head stays clamped while body turns around")
	check(_front_dot(body3, BEHIND) > 0.95, "AC-1: faces the player behind after turning (dot %.3f)" % _front_dot(body3, BEHIND))
	# Leaving: returns to rest
	var rest_body := body3.rotation.y
	_step(look3, FAR, 240)
	check(not look3.is_looking(), "AC-1: far player is not watched")
	check(absf(angle_difference(rest_body, body3.rotation.y)) > 0.01 or absf(body3.rotation.y) < 0.01, "AC-1: body returns toward rest after player leaves")
	_step(look3, FAR, 600)
	check(absf(body3.rotation.y) < 0.02, "AC-1: body back at rest yaw (%.3f)" % body3.rotation.y)
	check(absf(look3.head_yaw) < 0.01 and absf(look3.head_pitch) < 0.01, "AC-1: head eases back to rest after player leaves")
	for n in [a[0], b[0], c[0]]:
		(n as Node).queue_free()

func _ac2_no_tilt_and_dialogue() -> void:
	var a := _make_body()
	var body: Node3D = a[0]
	var look: NpcLook = a[3]
	var max_tilt := 0.0
	for i in 240:
		var pos := BEHIND if i < 120 else NEAR_FRONT
		look.update(STEP, pos, true, false)
		max_tilt = maxf(max_tilt, absf(body.rotation.x) + absf(body.rotation.z))
	check(max_tilt < 0.0001, "AC-2: body/feet never tilt (max tilt %.5f)" % max_tilt)
	# During dialogue: faces the player even when behind
	var b := _make_body()
	var body2: Node3D = b[0]
	var head2: Node3D = b[2]["head"]
	var look2: NpcLook = b[3]
	_step(look2, BEHIND, 90, true, true)
	check(_front_dot(body2, BEHIND) > 0.95, "AC-2: during dialogue body faces the player (dot %.3f)" % _front_dot(body2, BEHIND))
	check(absf(head2.rotation.y) < 0.45, "AC-2: during dialogue head stays near forward (%.2f)" % head2.rotation.y)
	check(absf(body2.rotation.x) + absf(body2.rotation.z) < 0.0001, "AC-2: no tilt during dialogue")
	# Live position: body moved by routine keeps being tracked
	body2.position = Vector3(10.0, 0.0, 10.0)
	var np := Vector3(10.0, 0.0, 14.5)
	_step(look2, np, 180, true, true)
	check(_front_dot(body2, np) > 0.95, "AC-2: tracks player from the NPC's current position")
	for n in [a[0], b[0]]:
		(n as Node).queue_free()

func _ac3_idle() -> void:
	var a := _make_body(0.0)
	var b := _make_body(2.4)
	var head_a: Node3D = a[2]["head"]
	var head_b: Node3D = b[2]["head"]
	var look_a: NpcLook = a[3]
	var look_b: NpcLook = b[3]
	var ya0 := head_a.rotation.y
	var yb0 := head_b.rotation.y
	var diff_frames := 0
	var moved := 0.0
	var last := ya0
	for i in 30:
		look_a.update(STEP, Vector3.ZERO, false, false)
		look_b.update(STEP, Vector3.ZERO, false, false)
		moved = maxf(moved, absf(head_a.rotation.y - ya0))
		if absf(head_a.rotation.y - head_b.rotation.y) > 0.01:
			diff_frames += 1
		last = head_a.rotation.y
	check(moved > 0.005, "AC-3: idle motion is visible on an unattended NPC (head moved %.4f rad)" % moved)
	check(diff_frames > 20, "AC-3: two NPCs idle at different phases (%d/30 frames differ)" % diff_frames)
	var arm: Node3D = a[2]["arm_r"]
	check(arm.rotation.length() > 0.02, "AC-3: breathing moves the arms")
	for n in [a[0], b[0]]:
		(n as Node).queue_free()

func _ac4_far() -> void:
	var a := _make_body()
	var body: Node3D = a[0]
	var head: Node3D = a[2]["head"]
	var look: NpcLook = a[3]
	var body_before := body.rotation.y
	var head_start := head.rotation.y
	var looking_frames := 0
	for i in 60:
		look.update(STEP, FAR, true, false)
		if look.is_looking():
			looking_frames += 1
	check(looking_frames == 0, "AC-4: far player (> 7 m) never activates look")
	check(is_equal_approx(body.rotation.y, body_before), "AC-4: far player does not turn the body")
	check(absf(head.rotation.y - head_start) < 0.15, "AC-4: far player does not pull the head (only tiny idle sway)")
	# Cost of look work per update (far and near) stays tiny
	var t0 := Time.get_ticks_usec()
	_step(look, NEAR_FRONT, 600)
	var per_near := float(Time.get_ticks_usec() - t0) / 600.0 / 1000.0
	var t1 := Time.get_ticks_usec()
	_step(look, FAR, 600)
	var per_far := float(Time.get_ticks_usec() - t1) / 600.0 / 1000.0
	check(per_near < 0.3, "AC-4: look update cost %.4f ms/frame near (<= 0.3)" % per_near)
	check(per_far < 0.3, "AC-4: look update cost %.4f ms/frame far (<= 0.3)" % per_far)
	(a[0] as Node).queue_free()

func _integration() -> void:
	var holder := Node3D.new()
	root.add_child(holder)
	var npc := Npc.new()
	npc.setup({"npc": "test_look", "name": "Tester"})
	holder.add_child(npc)
	await process_frame
	var look := npc.get("look") as NpcLook
	check(look != null, "Npc builds an NpcLook controller in _ready")
	var head := npc.find_child("head", true, false) as Node3D
	check(head != null and look != null and look.parts.has("head"), "NpcLook drives the NPC's head part")
	holder.queue_free()
