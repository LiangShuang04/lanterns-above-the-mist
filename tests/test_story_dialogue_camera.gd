extends SceneTree
## Dialogue camera tests: godot --headless --path . --script res://tests/test_story_dialogue_camera.gd

var failures := 0

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
		await process_frame

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Dialogue camera test suite timed out")
		quit(1)
	)

func _run() -> void:
	await _framing_test()
	await _dof_test()
	await _live_return_test()
	await _mid_transition_close_test()
	await _collision_tests()
	await _disable_tests()
	await _prev_camera_test()
	await _takeover_during_return_test()
	await _yield_handback_test()
	await _world_test()
	await _live_return_prompt_test()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _make_world(walls: Array = []) -> Dictionary:
	var w := Node3D.new()
	w.name = "ShotWorld"
	root.add_child(w)
	var player := Node3D.new()
	player.name = "Player"
	w.add_child(player)
	player.position = Vector3.ZERO
	var rig := Node3D.new()
	rig.name = "CameraRig"
	player.add_child(rig)
	rig.position = Vector3(0, 1.5, 0)
	var cam := Camera3D.new()
	cam.name = "Camera3D"
	rig.add_child(cam)
	cam.position = Vector3(0, 0, 4.5)
	cam.fov = 72.0
	cam.current = true
	var speaker := Node3D.new()
	speaker.name = "Speaker"
	w.add_child(speaker)
	speaker.position = Vector3(0, 0, -2.0)
	for spec in walls:
		var d := spec as Dictionary
		var body := StaticBody3D.new()
		body.name = "Wall"
		w.add_child(body)
		body.position = d.get("pos", Vector3.ZERO)
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = d.get("size", Vector3.ONE)
		cs.shape = box
		body.add_child(cs)
	return {"world": w, "player": player, "rig": rig, "camera": cam, "speaker": speaker}

func _free_world(d: Dictionary) -> void:
	var w := d.get("world") as Node
	if w != null and is_instance_valid(w):
		w.queue_free()
	await frames(2)

func _new_dc(w: Node3D) -> DialogueCamera:
	var dc := DialogueCamera.new()
	dc.name = "DialogueCamera"
	w.add_child(dc)
	return dc

func _project_progress(start: Vector3, end: Vector3, p: Vector3) -> float:
	var d := end - start
	var len_sq := d.length_squared()
	if len_sq < 0.0001:
		return 0.0
	return clampf((p - start).dot(d) / len_sq, -0.5, 1.5)

func _framing_test() -> void:
	var d := _make_world()
	await frames(3)
	var w := d["world"] as Node3D
	var player := d["player"] as Node3D
	var rig := d["rig"] as Node3D
	var cam := d["camera"] as Camera3D
	var speaker := d["speaker"] as Node3D
	var dc := _new_dc(w)
	await frames(1)
	check(DialogueCamera.ENABLED, "ENABLED const is on by default")
	check(DialogueCamera.DURATION >= 0.5 and DialogueCamera.DURATION <= 0.75, "glide duration is about 0.6 s (%.2f)" % DialogueCamera.DURATION)
	var saved := cam.global_transform
	var rig_mode := rig.process_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	dc.start(speaker, player)
	check(dc.is_active() and dc.phase == DialogueCamera.Phase.MOVING_IN, "start begins the glide in")
	check(dc.get_camera() != null and dc.get_camera().current, "dialogue camera becomes current")
	check(root.get_viewport().get_camera_3d() == dc.get_camera(), "viewport uses the dialogue camera")
	check(rig.process_mode == Node.PROCESS_MODE_DISABLED, "gameplay camera rig is paused while the shot plays")
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var mouse_before_shot := Input.mouse_mode
	var start_pos := saved.origin
	var samples: Array[Vector3] = []
	var guard := 0
	while dc.phase == DialogueCamera.Phase.MOVING_IN and guard < 90:
		await frames(1)
		samples.append(dc.get_camera().global_position)
		guard += 1
	check(dc.phase == DialogueCamera.Phase.HOLD, "glide in reaches the held shot (after %d frames)" % guard)
	check(guard >= 30 and guard <= 44, "glide in takes about 0.6 s at 60 Hz (%d frames)" % guard)
	var cshot := dc.get_camera()
	var end_pos := cshot.global_position
	var total := start_pos.distance_to(end_pos)
	check(total > 1.0, "camera actually moved to the two-shot (%.2f m)" % total)
	var monotonic := true
	var prev_prog := 0.0
	var max_step := 0.0
	var prev_p := start_pos
	for p in samples:
		var prog := _project_progress(start_pos, end_pos, p)
		if prog + 0.0005 < prev_prog:
			monotonic = false
		max_step = maxf(max_step, prev_p.distance_to(p))
		prev_p = p
		prev_prog = prog
	check(monotonic, "glide in is monotonic (no overshoot or shake)")
	check(samples.size() >= 8, "sampled glide frames (%d)" % samples.size())
	if samples.size() >= 8:
		var n := samples.size()
		var iq := int(round(float(n - 1) * 0.25))
		var i3 := int(round(float(n - 1) * 0.75))
		var pq := _project_progress(start_pos, end_pos, samples[iq])
		var p3 := _project_progress(start_pos, end_pos, samples[i3])
		var tq := float(iq) / float(n - 1)
		var t3 := float(i3) / float(n - 1)
		check(pq < tq - 0.02, "ease in: quarter-time progress %.2f is behind linear %.2f" % [pq, tq])
		check(p3 > t3 + 0.02, "ease out: three-quarter progress %.2f is ahead of linear %.2f" % [p3, t3])
		check(max_step < total * 0.12, "no jump during glide in (max step %.3f m)" % max_step)
	check(absf(cshot.fov - DialogueCamera.SHOT_FOV) < 0.01, "shot uses the calm FOV (%.1f)" % cshot.fov)
	var axis := speaker.global_position - player.global_position
	axis.y = 0.0
	axis = axis.normalized()
	var from_player := end_pos - player.global_position
	check(from_player.dot(axis) < -0.5, "camera sits behind the player, opposite the speaker")
	var right := axis.cross(Vector3.UP).normalized()
	check(absf(from_player.dot(right)) > 0.2, "camera is offset over one shoulder (%.2f m)" % absf(from_player.dot(right)))
	var head := speaker.global_position + Vector3.UP * 1.45
	var fwd := -cshot.global_transform.basis.z
	check(fwd.dot((head - end_pos).normalized()) > 0.9, "shot looks at the speaker (dot %.3f)" % fwd.dot((head - end_pos).normalized()))
	var vp := root.get_viewport().get_visible_rect().size
	var p_head := player.global_position + Vector3.UP * DialogueCamera.PLAYER_HEAD_HEIGHT
	var s_head := speaker.global_position + Vector3.UP * DialogueCamera.SPEAKER_HEAD_HEIGHT
	var p_pt := cshot.unproject_position(p_head)
	var s_pt := cshot.unproject_position(s_head)
	var sep := absf(s_pt.x - p_pt.x) / vp.x
	var hy := s_pt.y / vp.y
	check(not cshot.is_position_behind(p_head) and not cshot.is_position_behind(s_head), "both heads are in front of the shot camera")
	check(sep >= 0.22, "two-shot: player and speaker heads are horizontally separated by >= 22%% of the width (%.1f%%)" % (sep * 100.0))
	check(hy >= 0.25 and hy <= 0.40, "two-shot: speaker head sits at 25-40%% of screen height (%.1f%%)" % (hy * 100.0))
	check(p_pt.x / vp.x < s_pt.x / vp.x and p_pt.x / vp.x < 0.42, "two-shot: player's head sits in the left part (x=%.1f%%)" % (p_pt.x / vp.x * 100.0))
	check(s_pt.x / vp.x > 0.50, "two-shot: speaker sits in the other part (x=%.1f%%)" % (s_pt.x / vp.x * 100.0))
	var head_clear := _point_segment_distance(p_head, end_pos, s_head)
	check(head_clear >= 0.35, "two-shot: camera-to-speaker-head ray clears the player's head by >= 0.35 m (%.2f m)" % head_clear)

	var hold_pos := end_pos
	dc.stop()
	check(dc.phase == DialogueCamera.Phase.MOVING_OUT, "stop begins the glide back")
	check(rig.process_mode == rig_mode, "rig resumes for the glide back")
	var out_samples: Array[Vector3] = []
	var out_guard := 0
	while dc.phase == DialogueCamera.Phase.MOVING_OUT and out_guard < 90:
		await frames(1)
		var active_cam := root.get_viewport().get_camera_3d()
		if active_cam != null:
			out_samples.append(active_cam.global_position)
		out_guard += 1
	check(dc.phase == DialogueCamera.Phase.IDLE, "glide back finishes idle (after %d frames)" % out_guard)
	check(out_guard >= 30 and out_guard <= 44, "glide back takes about 0.6 s (%d frames)" % out_guard)
	check(root.get_viewport().get_camera_3d() == cam, "gameplay camera is current again")
	check(not dc.get_camera().current, "dialogue camera is released")
	check(cam.global_transform.origin.distance_to(saved.origin) < 0.0001, "gameplay camera returned to its exact transform")
	check(is_equal_approx(cam.fov, 72.0), "gameplay camera keeps its FOV (%.1f)" % cam.fov)
	check(rig.process_mode == rig_mode, "rig process mode restored")
	check(Input.mouse_mode == mouse_before_shot, "dialogue camera never changes the mouse mode (%d -> %d)" % [int(mouse_before_shot), int(Input.mouse_mode)])
	var out_prev := hold_pos
	var out_max_step := 0.0
	for p in out_samples:
		out_max_step = maxf(out_max_step, out_prev.distance_to(p))
		out_prev = p
	if not out_samples.is_empty():
		check(out_prev.distance_to(saved.origin) < 0.0001, "last glide-back frame matches the gameplay camera (no jump)")
	check(out_max_step < 3.0 * total + 0.2, "no jump during glide back (max step %.3f m)" % out_max_step)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	await _free_world(d)

func _dof_test() -> void:
	check(not DialogueCamera.DOF_ENABLED, "DOF stays behind the off const until measured under 0.3 ms per frame")
	var attrs := DialogueCamera.dof_attributes()
	check(attrs != null and attrs.dof_blur_far_enabled and not attrs.dof_blur_near_enabled, "DOF attributes: far blur on, near blur off")
	check(attrs != null and attrs.dof_blur_far_distance > 0.0 and attrs.dof_blur_far_transition > 0.0 and attrs.dof_blur_amount > 0.0 and attrs.dof_blur_amount <= 0.25, "DOF far blur is soft and starts in the background (distance %.1f, transition %.1f, amount %.2f)" % [attrs.dof_blur_far_distance, attrs.dof_blur_far_transition, attrs.dof_blur_amount] if attrs != null else "no attributes")
	var d := _make_world()
	await frames(3)
	var w := d["world"] as Node3D
	var player := d["player"] as Node3D
	var cam := d["camera"] as Camera3D
	var speaker := d["speaker"] as Node3D
	var dc := _new_dc(w)
	await frames(1)
	dc.start(speaker, player)
	await frames(45)
	var shot := dc.get_camera()
	if DialogueCamera.DOF_ENABLED:
		check(shot.attributes is CameraAttributesPractical and (shot.attributes as CameraAttributesPractical).dof_blur_far_enabled, "dialogue camera carries the far-background DOF when enabled")
	else:
		check(shot.attributes == null, "dialogue camera has no attributes while DOF_ENABLED is false")
	check(cam.attributes == null, "gameplay camera never gets the dialogue DOF attributes")
	dc.stop()
	await frames(45)
	check(shot.attributes == null, "DOF attributes are cleared when the shot ends")
	await _free_world(d)

func _live_return_test() -> void:
	var d := _make_world()
	await frames(3)
	var w := d["world"] as Node3D
	var player := d["player"] as Node3D
	var rig := d["rig"] as Node3D
	var cam := d["camera"] as Camera3D
	var speaker := d["speaker"] as Node3D
	var dc := _new_dc(w)
	await frames(1)
	var saved_local := cam.transform
	var saved_fov := cam.fov
	dc.start(speaker, player)
	await frames(45)
	check(dc.is_holding(), "live-return test reaches the held shot")
	dc.stop()
	check(dc.phase == DialogueCamera.Phase.MOVING_OUT, "live-return: stop starts the glide out")
	await frames(6)
	player.position += Vector3(100.0, 0.0, 0.0)
	rig.position += Vector3(100.0, 0.0, 0.0)
	rig.rotation.y = PI * 0.5
	await frames(2)
	check(cam.transform.is_equal_approx(saved_local), "live-return: gameplay camera local transform untouched while the player moves during the glide")
	var guard := 0
	while dc.phase != DialogueCamera.Phase.IDLE and guard < 90:
		await frames(1)
		guard += 1
	check(dc.phase == DialogueCamera.Phase.IDLE, "live-return: glide out finishes idle")
	check(cam.transform.is_equal_approx(saved_local), "live-return: gameplay camera local transform is what it was after close+move+turn")
	check(is_equal_approx(cam.fov, saved_fov), "live-return: gameplay camera FOV untouched (%.1f)" % cam.fov)
	check(root.get_viewport().get_camera_3d() == cam, "live-return: gameplay camera is current again")
	check(cam.global_transform.is_equal_approx(rig.global_transform * saved_local), "live-return: gameplay camera follows the moved rig at the final frame")
	await _free_world(d)

	# open -> close -> open quickly
	var d2 := _make_world()
	await frames(3)
	var w2 := d2["world"] as Node3D
	var player2 := d2["player"] as Node3D
	var rig2 := d2["rig"] as Node3D
	var cam2 := d2["camera"] as Camera3D
	var speaker2 := d2["speaker"] as Node3D
	var dc2 := _new_dc(w2)
	await frames(1)
	var saved_local2 := cam2.transform
	dc2.start(speaker2, player2)
	await frames(8)
	dc2.stop()
	await frames(5)
	player2.position += Vector3(100.0, 0.0, 0.0)
	rig2.position += Vector3(100.0, 0.0, 0.0)
	rig2.rotation.y = PI * 0.5
	dc2.start(speaker2, player2)
	await frames(8)
	dc2.stop()
	await frames(45)
	check(dc2.phase == DialogueCamera.Phase.IDLE, "live-return: quick re-open finishes idle")
	check(cam2.transform.is_equal_approx(saved_local2), "live-return: quick open/close/open keeps the gameplay camera local transform")
	check(root.get_viewport().get_camera_3d() == cam2, "live-return: gameplay camera current after quick re-open")
	await _free_world(d2)

func _live_return_prompt_test() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(60)
	if not main.is_inside_tree():
		return
	var terrain := main.get_node("Terrain") as Terrain3D
	var fixture := Dialogue.load_file("res://data/dialogue_test.json")
	var rects: Array[Rect2] = main.get("ruin_rects")
	var npc := Story.place_npc(main, terrain, rects, fixture)
	await frames(4)
	var ui := get_first_node_in_group("dialogue_ui") as DialogueUI
	var player := main.get_node("Player") as CharacterBody3D
	var rig := player.get_node_or_null("CameraRig") as Node3D if player != null else null
	var cam := root.get_viewport().get_camera_3d()
	check(ui != null and cam != null and rig != null, "live-return world: dialogue ui, gameplay camera and rig exist")
	if ui == null or cam == null or rig == null:
		main.queue_free()
		await frames(3)
		return
	var ppos := npc.global_position
	var yaw := 0.0
	var hands := player.get_node_or_null("Interactor")
	var story := main.get_node_or_null("Story")
	var placed := false
	for r in [1.35, 1.0, 1.7]:
		for k in 12:
			var ang := float(k) * TAU / 12.0
			var off := Vector3(cos(ang), 0.0, sin(ang)) * float(r)
			var p := npc.global_position + off
			p.y = (terrain.data.get_height(p) + 0.05) if terrain != null and terrain.data != null else npc.global_position.y
			var y := atan2(off.x, off.z)
			player.global_position = p
			player.velocity = Vector3.ZERO
			rig.global_position = p + Vector3.UP * 1.5
			rig.set("yaw", y)
			rig.set("pitch", deg_to_rad(18.0))
			if "distance" in rig and "max_length" in rig:
				rig.set("distance", float(rig.get("max_length")))
			if rig.has_method("_update_rotation"):
				rig.call("_update_rotation")
			await frames(4)
			var prompt := npc.prompt_label.text if npc.prompt_label != null else ""
			var story_prompt := str(story.get("_prompt_text")) if story != null else ""
			var pickup_target: Variant = hands.get("target") if hands != null else null
			if prompt.begins_with("[E]") and story_prompt == "" and pickup_target == null:
				ppos = p
				yaw = y
				placed = true
				break
		if placed:
			break
	check(placed, "live-return world: NPC prompt shows before the talk (last '%s')" % (npc.prompt_label.text if npc.prompt_label != null else ""))
	var prompt_before := npc.prompt_label.text if npc.prompt_label != null else ""
	check(prompt_before.begins_with("[E]"), "live-return world: NPC prompt shows before the talk (%s)" % prompt_before)
	await frames(10)
	var saved_local := cam.transform
	ui.open(npc, fixture)
	await frames(5)
	ui.close()
	await frames(4)
	rig.set("yaw", yaw + PI * 0.5)
	if rig.has_method("_update_rotation"):
		rig.call("_update_rotation")
	player.global_position = ppos + Vector3(100.0, 0.0, 0.0)
	player.velocity = Vector3.ZERO
	rig.global_position = player.global_position + Vector3.UP * 1.5
	await frames(45)
	player.global_position = ppos
	player.velocity = Vector3.ZERO
	rig.global_position = ppos + Vector3.UP * 1.5
	rig.set("yaw", yaw)
	rig.set("pitch", deg_to_rad(18.0))
	if "distance" in rig and "max_length" in rig:
		rig.set("distance", float(rig.get("max_length")))
	if rig.has_method("_update_rotation"):
		rig.call("_update_rotation")
	await frames(90)
	check(cam.transform.is_equal_approx(saved_local), "live-return world: gameplay camera local transform untouched after talk + teleport")
	check(root.get_viewport().get_camera_3d() == cam, "live-return world: gameplay camera current after the glide")
	var prompt_after := npc.prompt_label.text if npc.prompt_label != null else ""
	check(prompt_after.begins_with("[E]"), "live-return world: NPC prompt shows again after talk + teleport (%s)" % prompt_after)
	ui.open(npc, fixture)
	await frames(6)
	ui.close()
	await frames(5)
	ui.open(npc, fixture)
	await frames(6)
	ui.close()
	await frames(45)
	check(cam.transform.is_equal_approx(saved_local), "live-return world: quick open/close/open keeps the gameplay camera local transform")
	var prompt_quick := npc.prompt_label.text if npc.prompt_label != null else ""
	check(prompt_quick.begins_with("[E]"), "live-return world: NPC prompt shows after a quick re-open (%s)" % prompt_quick)
	main.queue_free()
	await frames(3)

func _mid_transition_close_test() -> void:
	var d := _make_world()
	await frames(3)
	var w := d["world"] as Node3D
	var player := d["player"] as Node3D
	var cam := d["camera"] as Camera3D
	var speaker := d["speaker"] as Node3D
	var dc := _new_dc(w)
	await frames(1)
	var saved := cam.global_transform
	dc.start(speaker, player)
	await frames(12)
	check(dc.phase == DialogueCamera.Phase.MOVING_IN, "still gliding in at 0.2 s")
	var before := root.get_viewport().get_camera_3d().global_transform
	dc.stop()
	await frames(1)
	var after_one := root.get_viewport().get_camera_3d().global_position
	check(after_one.distance_to(before.origin) < 0.5, "closing mid-glide turns back smoothly (step %.3f m)" % after_one.distance_to(before.origin))
	var guard := 0
	while dc.phase != DialogueCamera.Phase.IDLE and guard < 90:
		await frames(1)
		guard += 1
	check(dc.phase == DialogueCamera.Phase.IDLE, "closing mid-glide still finishes idle")
	check(root.get_viewport().get_camera_3d() == cam, "closing mid-glide restores the gameplay camera")
	check(cam.global_transform.origin.distance_to(saved.origin) < 0.0001, "closing mid-glide returns to the exact camera")
	await _free_world(d)

func _collision_tests() -> void:
	var d := _make_world([{"pos": Vector3(1.25, 1.5, 1.0), "size": Vector3(0.7, 3.0, 0.4)}])
	await frames(3)
	var w := d["world"] as Node3D
	var player := d["player"] as Node3D
	var cam := d["camera"] as Camera3D
	var speaker := d["speaker"] as Node3D
	var dc := _new_dc(w)
	await frames(1)
	dc.start(speaker, player)
	await frames(45)
	check(dc.is_holding(), "wall test reaches the held shot")
	var pos := dc.get_camera().global_position
	var ex := _exclusions(player, speaker)
	check(pos.x < -0.15, "wall on the right shoulder picks the left shoulder (x=%.2f)" % pos.x)
	check(_sphere_clear(w, pos, ex), "shot camera is not inside the wall or ground")
	check(_line_clear(w, pos, speaker.global_position + Vector3.UP * 1.45, ex), "wall test keeps a clear line to the speaker")
	dc.stop()
	await frames(45)
	await _free_world(d)

	var walls := [
		{"pos": Vector3(1.25, 1.5, 1.0), "size": Vector3(0.7, 3.0, 0.4)},
		{"pos": Vector3(-1.25, 1.5, 1.0), "size": Vector3(0.7, 3.0, 0.4)},
	]
	var d2 := _make_world(walls)
	await frames(3)
	var w2 := d2["world"] as Node3D
	var player2 := d2["player"] as Node3D
	var speaker2 := d2["speaker"] as Node3D
	var dc2 := _new_dc(w2)
	await frames(1)
	dc2.start(speaker2, player2)
	await frames(45)
	check(dc2.is_holding(), "double wall test reaches the held shot")
	var pos2 := dc2.get_camera().global_position
	var ex2 := _exclusions(player2, speaker2)
	check(pos2.z < 1.55, "walls on both shoulders move the camera closer (z=%.2f)" % pos2.z)
	check(_sphere_clear(w2, pos2, ex2), "closer camera is clear of both walls")
	check(_line_clear(w2, pos2, speaker2.global_position + Vector3.UP * 1.45, ex2), "closer camera still sees the speaker")
	dc2.stop()
	await frames(45)
	await _free_world(d2)

func _disable_tests() -> void:
	check(DialogueCamera.settings_allow({}), "no setting means enabled")
	check(DialogueCamera.settings_allow({"dialogue_camera": true}), "setting true keeps it on")
	check(not DialogueCamera.settings_allow({"dialogue_camera": false}), "setting false turns it off")
	var d := _make_world()
	await frames(3)
	var w := d["world"] as Node3D
	var player := d["player"] as Node3D
	var cam := d["camera"] as Camera3D
	var speaker := d["speaker"] as Node3D
	var dc := _new_dc(w)
	await frames(1)
	dc.enabled = false
	dc.start(speaker, player)
	check(not dc.is_active(), "enabled = false keeps the dialogue camera off")
	check(root.get_viewport().get_camera_3d() == cam, "disabled dialogue camera leaves the gameplay camera current")
	dc.enabled = true

	var real := root.get_node_or_null("GameState")
	if real != null:
		root.remove_child(real)
		real.queue_free()
	var fake := Node.new()
	fake.name = "GameState"
	var sc := GDScript.new()
	sc.source_code = "extends Node\nvar settings: Dictionary = {\"dialogue_camera\": false}\n"
	sc.reload()
	fake.set_script(sc)
	root.add_child(fake)
	dc.start(speaker, player)
	check(not dc.is_active(), "GameState setting dialogue_camera=false turns the shot off")
	check(root.get_viewport().get_camera_3d() == cam, "setting-disabled dialogue camera leaves the gameplay camera current")
	root.remove_child(fake)
	fake.queue_free()
	var gs_sc := load("res://scripts/backend/game_state.gd") as Script
	if gs_sc != null:
		var gs: Node = gs_sc.new()
		gs.name = "GameState"
		root.add_child(gs)
	await _free_world(d)

func _prev_camera_test() -> void:
	var d := _make_world()
	await frames(3)
	var w := d["world"] as Node3D
	var player := d["player"] as Node3D
	var speaker := d["speaker"] as Node3D
	var dc := _new_dc(w)
	await frames(1)
	var cinema := Camera3D.new()
	cinema.name = "CinemaStandIn"
	w.add_child(cinema)
	cinema.position = Vector3(20, 15, 20)
	cinema.current = true
	await frames(2)
	check(root.get_viewport().get_camera_3d() == cinema, "stand-in cinematic camera is current before the dialogue")
	dc.start(speaker, player)
	check(dc.get_camera().current and root.get_viewport().get_camera_3d() == dc.get_camera(), "dialogue camera takes over from the cinematic camera")
	await frames(45)
	dc.stop()
	await frames(45)
	check(dc.phase == DialogueCamera.Phase.IDLE, "shot over a cinematic camera returns idle")
	check(root.get_viewport().get_camera_3d() == cinema and cinema.current, "cinematic camera is current again after close")
	check(not dc.get_camera().current, "dialogue camera released after a cinematic hand-over")
	check(cinema.global_transform.origin.distance_to(Vector3(20, 15, 20)) < 0.001, "cinematic camera transform untouched")
	await _free_world(d)

func _takeover_during_return_test() -> void:
	var d := _make_world()
	await frames(3)
	var w := d["world"] as Node3D
	var player := d["player"] as Node3D
	var rig := d["rig"] as Node3D
	var cam := d["camera"] as Camera3D
	var speaker := d["speaker"] as Node3D
	var dc := _new_dc(w)
	await frames(1)
	var saved := cam.global_transform
	var rig_mode := rig.process_mode
	var rig_was_processing := rig.is_processing()
	dc.start(speaker, player)
	await frames(45)
	check(dc.is_holding(), "takeover test reaches the held shot")
	dc.stop()
	await frames(8)
	check(dc.phase == DialogueCamera.Phase.MOVING_OUT, "still gliding back before the takeover")
	var cinema := Camera3D.new()
	cinema.name = "CinemaStandIn"
	w.add_child(cinema)
	cinema.position = Vector3(8, 9, 10)
	cinema.current = true
	await frames(3)
	check(dc.phase == DialogueCamera.Phase.IDLE, "dialogue camera yields when another camera takes over during the glide back")
	check(root.get_viewport().get_camera_3d() == cinema and cinema.current, "the other camera keeps the view")
	check(cam.global_transform.origin.distance_to(saved.origin) < 0.0001, "gameplay camera transform is home again after yielding")
	check(cam.global_transform.basis.is_equal_approx(saved.basis), "gameplay camera rotation is home again after yielding")
	check(rig.process_mode == rig_mode, "rig process mode restored after yielding")
	check(rig.is_processing() == rig_was_processing, "rig processing flag is restored after yielding")
	cinema.current = false
	cam.current = true
	await frames(2)
	check(root.get_viewport().get_camera_3d() == cam, "gameplay camera can resume after the other camera releases")
	await _free_world(d)

func _yield_handback_test() -> void:
	var d := _make_world()
	await frames(3)
	var w := d["world"] as Node3D
	var player := d["player"] as Node3D
	var cam := d["camera"] as Camera3D
	var speaker := d["speaker"] as Node3D
	var dc := _new_dc(w)
	await frames(1)
	var saved_local := cam.transform
	dc.start(speaker, player)
	await frames(45)
	check(dc.is_holding(), "yield hand-back test reaches the held shot")
	var dialogue_cam := dc.get_camera()
	dc.stop()
	await frames(8)
	# A cinematic takes over while the dialogue camera is gliding back, capturing the
	# current camera (the dialogue camera) as the one to restore when it ends.
	var cinema := Camera3D.new()
	cinema.name = "CinemaHandBack"
	w.add_child(cinema)
	cinema.position = Vector3(12, 8, 14)
	cinema.current = true
	await frames(4)
	check(dc.phase == DialogueCamera.Phase.IDLE, "yield hand-back: dialogue camera yields to the cinematic")
	check(root.get_viewport().get_camera_3d() == cinema, "yield hand-back: the cinematic keeps the view")
	player.position += Vector3(30.0, 0.0, 0.0)
	await frames(30)
	# The cinematic ends and restores the camera it captured (the dialogue camera).
	cinema.current = false
	dialogue_cam.current = true
	await frames(3)
	check(root.get_viewport().get_camera_3d() == cam, "yield hand-back: the restored dialogue camera hands the view to the live gameplay camera")
	check(not dialogue_cam.current, "yield hand-back: the dialogue camera is not current after the hand-back")
	check(cam.transform.is_equal_approx(saved_local), "yield hand-back: gameplay camera local transform untouched")
	check(cam.global_transform.is_equal_approx(rig_xform(w, d) * saved_local), "yield hand-back: gameplay camera is at the live moved pose")
	await _free_world(d)

func rig_xform(_w: Node3D, d: Dictionary) -> Transform3D:
	var rig := d.get("rig") as Node3D
	return rig.global_transform if rig != null else Transform3D.IDENTITY

func _point_segment_distance(point: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq < 0.000001:
		return point.distance_to(a)
	var t := clampf((point - a).dot(ab) / len_sq, 0.0, 1.0)
	return point.distance_to(a + ab * t)

func _exclusions(player: Node3D, speaker: Node3D) -> Array[RID]:
	var rids: Array[RID] = []
	for n in [player, speaker]:
		if n == null or not is_instance_valid(n):
			continue
		if n is CollisionObject3D:
			rids.append((n as CollisionObject3D).get_rid())
		for c in n.find_children("*", "CollisionObject3D", true, false):
			if c is CollisionObject3D:
				var r := (c as CollisionObject3D).get_rid()
				if not rids.has(r):
					rids.append(r)
	return rids

func _sphere_clear(w: Node3D, at: Vector3, ex: Array[RID]) -> bool:
	var space := w.get_world_3d().direct_space_state
	if space == null:
		return true
	var shape := SphereShape3D.new()
	shape.radius = 0.18
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.collision_mask = 1
	q.exclude = ex
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.transform = Transform3D(Basis.IDENTITY, at)
	return space.intersect_shape(q, 1).is_empty()

func _line_clear(w: Node3D, from: Vector3, to: Vector3, ex: Array[RID]) -> bool:
	var space := w.get_world_3d().direct_space_state
	if space == null:
		return true
	var q := PhysicsRayQueryParameters3D.create(from, to, 1, ex)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	return space.intersect_ray(q).is_empty()

func _world_test() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(60)
	var terrain := main.get_node("Terrain") as Terrain3D
	var fixture := Dialogue.load_file("res://data/dialogue_test.json")
	var rects: Array[Rect2] = main.get("ruin_rects")
	var npc := Story.place_npc(main, terrain, rects, fixture)
	await frames(4)
	var ui := get_first_node_in_group("dialogue_ui") as DialogueUI
	check(ui != null, "DialogueUI exists in group dialogue_ui")
	if ui == null:
		main.queue_free()
		await frames(2)
		return
	var player := main.get_node("Player") as Node3D
	var front := -npc.global_transform.basis.z
	front.y = 0.0
	front = front.normalized() if front.length() > 0.01 else Vector3.BACK
	var ppos := npc.global_position + front * 2.2
	if terrain != null and terrain.data != null:
		ppos.y = terrain.data.get_height(ppos) + 0.1
	player.global_position = ppos
	await frames(25)
	var gameplay_cam := root.get_viewport().get_camera_3d()
	check(gameplay_cam != null, "a gameplay camera is current before the dialogue")
	if gameplay_cam == null:
		main.queue_free()
		await frames(2)
		return
	var saved_t := gameplay_cam.global_transform
	var had_lock := "input_locked" in player
	var mode_before := player.process_mode
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var mouse_before_dialogue := Input.mouse_mode
	ui.open(npc, fixture)
	await frames(2)
	var dc := DialogueCamera.find_for(ui)
	check(dc != null and dc.is_active(), "opening an NPC dialogue starts the dialogue camera")
	check(dc != null and dc.get_camera().current and root.get_viewport().get_camera_3d() == dc.get_camera(), "dialogue camera takes over the view for NPC dialogue")
	var locked: bool = (had_lock and player.get("input_locked") == true) or (not had_lock and player.process_mode == Node.PROCESS_MODE_DISABLED)
	check(locked, "player is still locked while the shot plays")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "mouse stays freed during the dialogue")
	if dc != null:
		await frames(45)
		check(dc.is_holding(), "world dialogue shot reaches the held two-shot")
		var shot := dc.get_camera()
		var ex := _exclusions(player, npc)
		var shot_pos := shot.global_position
		check(_sphere_clear(main, shot_pos, ex), "world shot camera is clear of walls and terrain")
		var head := npc.global_position + Vector3.UP * 1.45
		check(_line_clear(main, shot_pos, head, ex), "world shot camera has a clear line to the speaker")
		if terrain != null and terrain.data != null:
			var ground_h: float = terrain.data.get_height(shot_pos)
			check(shot_pos.y > ground_h + 0.15, "world shot camera stays above terrain (y=%.2f ground=%.2f)" % [shot_pos.y, ground_h])
		var fwd := -shot.global_transform.basis.z
		check(fwd.dot((head - shot_pos).normalized()) > 0.85, "world shot frames the speaker (dot %.3f)" % fwd.dot((head - shot_pos).normalized()))
		var vp := root.get_viewport().get_visible_rect().size
		var p_head := player.global_position + Vector3.UP * DialogueCamera.PLAYER_HEAD_HEIGHT
		var s_head := npc.global_position + Vector3.UP * DialogueCamera.SPEAKER_HEAD_HEIGHT
		var p_pt := shot.unproject_position(p_head)
		var s_pt := shot.unproject_position(s_head)
		var sep := absf(s_pt.x - p_pt.x) / vp.x
		var hy := s_pt.y / vp.y
		check(sep >= 0.22, "world two-shot: heads are horizontally separated by >= 22%% of the width (%.1f%%)" % (sep * 100.0))
		check(hy >= 0.25 and hy <= 0.40, "world two-shot: speaker head sits at 25-40%% of screen height (%.1f%%)" % (hy * 100.0))
		var head_clear := _point_segment_distance(p_head, shot_pos, s_head)
		check(head_clear >= 0.35, "world two-shot: camera-to-speaker-head ray clears the player's head by >= 0.35 m (%.2f m)" % head_clear)
		var axis := npc.global_position - player.global_position
		axis.y = 0.0
		axis = axis.normalized()
		check((shot_pos - player.global_position).dot(axis) < -0.1, "world shot is behind the player's shoulder")
	ui.close()
	await frames(50)
	if dc != null:
		check(not dc.is_active(), "closing the dialogue ends the shot")
	check(root.get_viewport().get_camera_3d() == gameplay_cam, "gameplay camera is current again after closing")
	check(gameplay_cam.global_transform.origin.distance_to(saved_t.origin) < 0.05, "gameplay camera returns to its pre-dialogue position (moved %.3f m)" % gameplay_cam.global_transform.origin.distance_to(saved_t.origin))
	check(Input.mouse_mode == mouse_before_dialogue, "mouse mode restored after closing the dialogue (%d -> %d)" % [int(mouse_before_dialogue), int(Input.mouse_mode)])
	if had_lock:
		check(player.get("input_locked") != true, "player input unlocked after closing")
	else:
		check(player.process_mode == mode_before, "player process mode restored after closing")

	ui.show_note("Fixture Note", "Some readable text.")
	await frames(4)
	check(dc == null or not dc.is_active(), "note reader does not move the camera")
	check(root.get_viewport().get_camera_3d() == gameplay_cam, "note reader leaves the gameplay camera current")
	ui.close()
	await frames(4)

	ui.open(null, fixture)
	await frames(4)
	check(dc == null or not dc.is_active(), "speakerless dialogue does not move the camera")
	check(root.get_viewport().get_camera_3d() == gameplay_cam, "speakerless dialogue leaves the gameplay camera current")
	ui.close()
	await frames(4)

	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	main.queue_free()
	await frames(3)
