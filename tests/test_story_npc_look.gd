extends SceneTree
## Story NPC look / idle tests (story 005):
##   godot --headless --path . --script res://tests/test_story_npc_look.gd

var failures := 0

const STEP := 1.0 / 60.0
const NEAR_FRONT := Vector3(1.8, 0.0, -3.2)
const BEHIND := Vector3(0.0, 0.0, 4.0)
const FAR := Vector3(30.0, 0.0, 0.0)

class FakeDialogueUI extends Node:
	var _open := true
	var _typing := true
	var _line_i := 0
	var _page_i := 0
	var _text: Label
	var _note_panel: Control
	func is_open() -> bool:
		return _open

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
	for k in ["arm_l", "arm_r", "fore_l", "fore_r", "head", "hand_l"]:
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
	_dialogue_turn_and_talk()
	_talk_follows_ui()
	await _integration()
	await _walk_integration()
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

func _walk_integration() -> void:
	var holder := Node3D.new()
	holder.name = "WalkLookHolder"
	root.add_child(holder)
	var npc := Npc.new()
	npc.setup({"npc": "test_walk", "name": "Walker"})
	holder.add_child(npc)
	npc.set_process(false)
	npc.set_physics_process(false)
	npc.global_position = Vector3.ZERO
	var player_node := Node3D.new()
	player_node.name = "WalkTestPlayer"
	holder.add_child(player_node)
	player_node.global_position = Vector3(2.0, 0.0, -3.0)
	npc.player = player_node
	var look := npc.get("look") as NpcLook
	var walk := npc.get("walk") as NpcWalk
	check(walk != null, "walk: Npc builds an NpcWalk controller in _ready")
	check(look != null, "walk: Npc still builds its NpcLook controller")
	if walk == null or look == null:
		holder.queue_free()
		await process_frame
		return
	var thigh_l := npc.find_child("thigh_l", true, false) as Node3D
	var shin_l := npc.find_child("shin_l", true, false) as Node3D
	var foot_l := npc.find_child("foot_l", true, false) as Node3D
	var arm_l := npc.find_child("arm_l", true, false) as Node3D
	var head := npc.find_child("head", true, false) as Node3D
	check(thigh_l != null and shin_l != null and foot_l != null, "walk: NPC has thigh, shin and foot parts")
	check(arm_l != null and head != null, "walk: NPC has arm and head parts")
	if thigh_l == null or shin_l == null or foot_l == null or arm_l == null or head == null:
		holder.queue_free()
		await process_frame
		return
	check(shin_l.get_parent() == thigh_l and foot_l.get_parent() == shin_l and thigh_l.get_parent() == npc.find_child("pelvis", true, false), "walk: leg parts are rigged thigh -> shin -> foot -> pelvis")
	check(walk.weight <= 0.001, "walk AC-2: starts blended out in idle (weight %.3f)" % walk.weight)
	var speed := 1.2
	var prev_w := walk.weight
	var prev_thigh := thigh_l.quaternion
	var prev_shin := shin_l.quaternion
	var max_dw := 0.0
	var max_thigh_step := 0.0
	var max_shin_step := 0.0
	var shin_step_info := ""
	var max_foot_err := 0.0
	var max_foot_pitch := 0.0
	var head_looking := 0
	var head_yaw_max := 0.0
	var arm_l_min := 99.0
	var arm_l_max := -99.0
	var leg_l_min := 99.0
	var leg_l_max := -99.0
	for i in 90:
		npc.global_position += Vector3(0.0, 0.0, -speed * STEP)
		look.update(STEP, player_node.global_position, true, false)
		walk.update(STEP)
		max_dw = maxf(max_dw, absf(walk.weight - prev_w))
		prev_w = walk.weight
		max_thigh_step = maxf(max_thigh_step, prev_thigh.angle_to(thigh_l.quaternion))
		var shin_step := prev_shin.angle_to(shin_l.quaternion)
		if shin_step > max_shin_step:
			max_shin_step = shin_step
			shin_step_info = "frame %d phase %.3f weight %.2f" % [i, walk.phase, walk.weight]
		prev_thigh = thigh_l.quaternion
		prev_shin = shin_l.quaternion
		var foot_q := foot_l.global_basis.get_rotation_quaternion()
		var shin_q := shin_l.global_basis.get_rotation_quaternion()
		max_foot_err = maxf(max_foot_err, foot_q.angle_to(shin_q))
		max_foot_pitch = maxf(max_foot_pitch, foot_q.angle_to(Quaternion.IDENTITY))
		if look.is_looking():
			head_looking += 1
		head_yaw_max = maxf(head_yaw_max, absf(head.rotation.y))
		arm_l_min = minf(arm_l_min, arm_l.rotation.x)
		arm_l_max = maxf(arm_l_max, arm_l.rotation.x)
		leg_l_min = minf(leg_l_min, thigh_l.rotation.x)
		leg_l_max = maxf(leg_l_max, thigh_l.rotation.x)
	check(walk.weight > 0.99, "walk AC-2: blend reaches full walk weight (%.3f)" % walk.weight)
	check(max_dw <= NpcWalk.BLEND_SPEED * STEP * 1.05, "walk AC-2: idle -> walk blend is gradual (max weight step %.3f/frame)" % max_dw)
	check(max_thigh_step < 0.35 and max_shin_step < 0.35, "walk AC-2: leg joints change smoothly per frame (thigh %.3f, shin %.3f rad; %s)" % [max_thigh_step, max_shin_step, shin_step_info])
	check(max_foot_err < 0.01, "walk AC-2: foot keeps the shin's angle (max foot/shin diff %.4f rad)" % max_foot_err)
	check(max_foot_pitch > 0.05, "walk AC-2: the foot pitches with the shin instead of staying aligned to the ground normal (max pitch %.2f rad)" % max_foot_pitch)
	check(leg_l_max - leg_l_min > 0.25, "walk AC-1: thigh swings through a walk stride (range %.2f rad)" % (leg_l_max - leg_l_min))
	check(arm_l_max - arm_l_min > 0.25, "walk AC-1: arm swings through a walk stride (range %.2f rad)" % (arm_l_max - arm_l_min))
	check(head_looking == 90 and head_yaw_max > 0.2, "walk AC-2: head look still works while walking (%d/%d frames, max yaw %.2f rad)" % [head_looking, 90, head_yaw_max])
	var stop_prev_w := walk.weight
	var stop_max_dw := 0.0
	for i in 60:
		look.update(STEP, player_node.global_position, true, false)
		walk.update(STEP)
		stop_max_dw = maxf(stop_max_dw, absf(walk.weight - stop_prev_w))
		stop_prev_w = walk.weight
	check(walk.weight <= 0.001, "walk AC-2: blend back to idle when the NPC stops (weight %.3f)" % walk.weight)
	check(stop_max_dw <= NpcWalk.BLEND_SPEED * STEP * 1.05, "walk AC-2: walk -> idle blend is gradual (max weight step %.3f/frame)" % stop_max_dw)
	check(thigh_l.rotation.length() < 0.02 and shin_l.rotation.length() < 0.02 and foot_l.rotation.length() < 0.02, "walk AC-2: legs return to the idle rest pose")
	holder.queue_free()
	await process_frame

func _dialogue_turn_and_talk() -> void:
	check(NpcLook.DIALOGUE_TURN_SPEED <= 2.05 and NpcLook.DIALOGUE_TURN_SPEED > 1.5, "dialogue amendment: body turns slowly while talking (%.1f rad/s, ~2 rad/s)" % NpcLook.DIALOGUE_TURN_SPEED)
	var a := _make_body()
	var body: Node3D = a[0]
	var head: Node3D = a[2]["head"]
	var look: NpcLook = a[3]
	var prev_yaw := body.rotation.y
	look.update(STEP, BEHIND, true, true)
	var first_step := absf(angle_difference(prev_yaw, body.rotation.y))
	check(first_step > 0.0 and first_step <= NpcLook.DIALOGUE_TURN_SPEED * STEP + 0.0001, "dialogue amendment: body turn has no snap on the first frame (%.3f rad)" % first_step)
	var max_turn_step := 0.0
	var turned_frames := 0
	for i in 120:
		prev_yaw = body.rotation.y
		look.update(STEP, BEHIND, true, true)
		var step := absf(angle_difference(prev_yaw, body.rotation.y))
		max_turn_step = maxf(max_turn_step, step)
		if step > 0.0001:
			turned_frames += 1
	check(max_turn_step <= NpcLook.DIALOGUE_TURN_SPEED * STEP + 0.0005, "dialogue amendment: dialogue body turn stays ~2 rad/s every frame (max %.3f rad/frame)" % max_turn_step)
	check(turned_frames > 20, "dialogue amendment: body turns gradually over many frames (%d moving frames)" % turned_frames)
	check(_front_dot(body, BEHIND) > 0.95, "dialogue amendment: body faces the hero after the slow turn (dot %.3f)" % _front_dot(body, BEHIND))
	check(absf(head.rotation.y) < 0.35, "dialogue amendment: head keeps looking at the hero while the body turns (yaw %.2f)" % head.rotation.y)
	(a[0] as Node).queue_free()
	# Talking gesture: forearm/hand gesture + slight head nods blend in and out.
	var b := _make_body(1.3)
	var body2: Node3D = b[0]
	var parts2: Dictionary = b[2]
	var fore: Node3D = parts2["fore_l"]
	var hand: Node3D = parts2["hand_l"]
	var head2: Node3D = parts2["head"]
	var look2: NpcLook = b[3]
	_step(look2, NEAR_FRONT, 30, true, false)
	check(look2.talk_weight <= 0.001, "dialogue amendment: no talking gesture out of dialogue (weight %.3f)" % look2.talk_weight)
	var idle_fore := fore.rotation.x
	var idle_hand := hand.rotation.x
	var idle_head := head2.rotation.x
	check(absf(idle_fore - 0.62) < 0.05 and absf(idle_hand - 0.10) < 0.02, "dialogue amendment: idle hand/forearm rest at the idle pose (fore %.2f, hand %.2f)" % [idle_fore, idle_hand])
	var prev_w := look2.talk_weight
	var max_w_up := 0.0
	var fore_min := 99.0
	var fore_max := -99.0
	var hand_min := 99.0
	var hand_max := -99.0
	var head_x_min := 99.0
	var head_x_max := -99.0
	for i in 60:
		look2.update(STEP, NEAR_FRONT, true, true)
		max_w_up = maxf(max_w_up, absf(look2.talk_weight - prev_w))
		prev_w = look2.talk_weight
		if i >= 20:
			fore_min = minf(fore_min, fore.rotation.x)
			fore_max = maxf(fore_max, fore.rotation.x)
			hand_min = minf(hand_min, hand.rotation.x)
			hand_max = maxf(hand_max, hand.rotation.x)
			head_x_min = minf(head_x_min, head2.rotation.x)
			head_x_max = maxf(head_x_max, head2.rotation.x)
	check(look2.talk_weight > 0.99, "dialogue amendment: talking gesture blends in while in dialogue (weight %.3f)" % look2.talk_weight)
	check(max_w_up <= NpcLook.TALK_BLEND_SPEED * STEP * 1.05, "dialogue amendment: gesture blends in gradually (max %.3f/frame)" % max_w_up)
	check(fore_max - fore_min > 0.12 and fore_max > idle_fore + 0.25, "dialogue amendment: forearm talks with a visible gesture (range %.2f rad, peak %.2f vs idle %.2f)" % [fore_max - fore_min, fore_max, idle_fore])
	check(hand_max - hand_min > 0.10, "dialogue amendment: hand waves during the talking gesture (range %.2f rad)" % (hand_max - hand_min))
	check(head_x_max - head_x_min > 0.035, "dialogue amendment: head gives slight nods while talking (pitch range %.3f rad)" % (head_x_max - head_x_min))
	check(look2.is_looking() and absf(head2.rotation.y) < 0.9, "dialogue amendment: head look still aims at the hero during the gesture")
	prev_w = look2.talk_weight
	var max_w_down := 0.0
	for i in 60:
		look2.update(STEP, NEAR_FRONT, true, false)
		max_w_down = maxf(max_w_down, absf(look2.talk_weight - prev_w))
		prev_w = look2.talk_weight
	check(look2.talk_weight <= 0.001, "dialogue amendment: talking gesture blends out when dialogue ends (weight %.3f)" % look2.talk_weight)
	check(max_w_down <= NpcLook.TALK_BLEND_SPEED * STEP * 1.05, "dialogue amendment: gesture blends out gradually (max %.3f/frame)" % max_w_down)
	check(absf(fore.rotation.x - 0.62) < 0.05 and absf(hand.rotation.x - 0.10) < 0.03, "dialogue amendment: hand/forearm return to the idle pose (fore %.2f, hand %.2f)" % [fore.rotation.x, hand.rotation.x])
	check(absf(head2.rotation.x - idle_head) < 0.08, "dialogue amendment: head nods stop after dialogue (pitch %.3f vs idle %.3f)" % [head2.rotation.x, idle_head])
	(b[0] as Node).queue_free()

func _talk_follows_ui() -> void:
	var fake := FakeDialogueUI.new()
	fake.name = "FakeDialogueUI"
	root.add_child(fake)
	fake.add_to_group(NpcLook.UI_GROUP)
	var b := _make_body(0.7)
	var parts2: Dictionary = b[2]
	var fore: Node3D = parts2["fore_l"]
	var hand: Node3D = parts2["hand_l"]
	var head: Node3D = parts2["head"]
	var look: NpcLook = b[3]
	fake._typing = true
	fake._line_i = 0
	fake._page_i = 0
	_step(look, NEAR_FRONT, 30, true, true)
	check(look.speak_weight > 0.99, "talk UI: gesture is active while the line is typed out (weight %.3f)" % look.speak_weight)
	check(look.talk_weight > 0.99, "talk UI: dialogue blend weight is full")
	var fore_min := 99.0
	var fore_max := -99.0
	var hand_min := 99.0
	var hand_max := -99.0
	for i in 45:
		look.update(STEP, NEAR_FRONT, true, true)
		fore_min = minf(fore_min, fore.rotation.x)
		fore_max = maxf(fore_max, fore.rotation.x)
		hand_min = minf(hand_min, hand.rotation.x)
		hand_max = maxf(hand_max, hand.rotation.x)
	check(fore_max - fore_min > 0.08, "talk UI: forearm gestures while typing (range %.2f rad)" % (fore_max - fore_min))
	check(hand_max - hand_min > 0.06, "talk UI: hand waves while typing (range %.2f rad)" % (hand_max - hand_min))
	fake._typing = false
	_step(look, NEAR_FRONT, 40, true, true)
	check(look.speak_weight <= 0.001, "talk UI: gesture stops when the text is finished (weight %.3f)" % look.speak_weight)
	var f0 := fore.rotation.x
	var h0 := hand.rotation.x
	var hd0 := head.rotation.x
	var max_hand_move := 0.0
	var max_fore_move := 0.0
	var max_head_move := 0.0
	for i in 30:
		look.update(STEP, NEAR_FRONT, true, true)
		max_fore_move = maxf(max_fore_move, absf(fore.rotation.x - f0))
		max_hand_move = maxf(max_hand_move, absf(hand.rotation.x - h0))
		max_head_move = maxf(max_head_move, absf(head.rotation.x - hd0))
	check(max_hand_move < 0.002, "talk UI: hand gesture is paused once the text is finished (max move %.4f rad)" % max_hand_move)
	check(max_fore_move < 0.015 and max_head_move < 0.015, "talk UI: forearm and head only breathe once the text is finished (fore %.4f, head %.4f rad)" % [max_fore_move, max_head_move])
	check(absf(hand.rotation.x - 0.10) < 0.02, "talk UI: hand rests while paused (%.3f)" % hand.rotation.x)
	# between pages: still not typing across a page change -> stays paused
	fake._page_i = 1
	_step(look, NEAR_FRONT, 20, true, true)
	check(look.speak_weight <= 0.001, "talk UI: stays paused between pages (weight %.3f)" % look.speak_weight)
	var v_before := look.talk_variant()
	fake._typing = true
	fake._line_i = 1
	fake._page_i = 0
	_step(look, NEAR_FRONT, 25, true, true)
	check(look.speak_weight > 0.99, "talk UI: resumes when the next line starts typing (weight %.3f)" % look.speak_weight)
	var v_after := look.talk_variant()
	check(v_after != v_before, "talk UI: per-line variant changes between lines (%s -> %s)" % [str(v_before), str(v_after)])
	# many lines: amplitude and rhythm vary, some lines nod and some do not
	var amps := {}
	var rhythms := {}
	var no_nod := 0
	var with_nod := 0
	var still_lines := 0
	var nod_lines := 0
	for k in 28:
		fake._typing = true
		fake._line_i = k + 2
		fake._page_i = 0
		look.update(STEP, NEAR_FRONT, true, true)
		var v := look.talk_variant()
		amps[snappedf(float(v["amplitude"]), 0.01)] = true
		rhythms[snappedf(float(v["rhythm"]), 0.01)] = true
		var minx := 99.0
		var maxx := -99.0
		for i in 40:
			look.update(STEP, NEAR_FRONT, true, true)
			minx = minf(minx, head.rotation.x)
			maxx = maxf(maxx, head.rotation.x)
		if float(v["nod"]) <= 0.0:
			no_nod += 1
			if maxx - minx < 0.02:
				still_lines += 1
		else:
			with_nod += 1
			if maxx - minx > 0.02:
				nod_lines += 1
	check(amps.size() >= 5, "talk UI: amplitude varies per line (%d distinct)" % amps.size())
	check(rhythms.size() >= 5, "talk UI: rhythm varies per line (%d distinct)" % rhythms.size())
	check(no_nod > 0 and with_nod > 0, "talk UI: some lines have no nod, others nod (%d without, %d with)" % [no_nod, with_nod])
	check(still_lines == no_nod, "talk UI: no-nod lines keep the head pitch still while typing (%d/%d)" % [still_lines, no_nod])
	check(nod_lines == with_nod, "talk UI: nodding lines move the head pitch while typing (%d/%d)" % [nod_lines, with_nod])
	fake._open = false
	_step(look, NEAR_FRONT, 30, true, true)
	check(look.speak_weight <= 0.001, "talk UI: gesture stops when the UI is closed (weight %.3f)" % look.speak_weight)
	fake._open = true
	fake._typing = true
	fake._line_i = 99
	var t0 := Time.get_ticks_usec()
	for i in 600:
		look.update(STEP, NEAR_FRONT, true, true)
	var per_ms := float(Time.get_ticks_usec() - t0) / 600.0 / 1000.0
	check(per_ms < 0.3, "talk UI: update cost with typing UI %.4f ms/frame (<= 0.3)" % per_ms)
	root.remove_child(fake)
	fake.queue_free()
	(b[0] as Node).queue_free()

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
