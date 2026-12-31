extends SceneTree
## Map heading tests: godot --headless --path . --script res://tests/test_map_heading.gd
## The minimap and the full map follow the player's body (player.model), not the camera.

var failures := 0

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("map heading test suite timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _model_yaw_for_heading(h: float) -> float:
	return -h

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(6)
	var mini := main.get_node_or_null("Minimap") as Minimap
	var full := main.get_node_or_null("WorldMap") as WorldMap
	var data := main.get_node_or_null("MapData") as MapData
	var player := main.get_node("Player") as CharacterBody3D
	var rig = main.get_node("Player/CameraRig")
	var model := player.get_node_or_null("Model") as Node3D
	check(mini != null and full != null and data != null and model != null, "minimap, full map, map data and player model exist")
	if mini == null or full == null or data == null or model == null:
		quit(1)
		return

	# --- first valid frame snaps to the model's facing (north)
	model.rotation.y = 0.0
	mini._has_heading = false
	mini._follow(0.0)
	check(mini._has_heading and absf(mini.heading) < 1e-6, "first valid frame snaps heading to the body (%.4f)" % mini.heading)

	# --- rotating ONLY the camera changes nothing on the minimap
	var h0 := mini.heading
	var ground0 = mini.ground.material.get_shader_parameter("heading")
	var north0 := mini.north.position
	var marks0: float = mini.marks.drawn_heading
	rig.yaw = -PI / 2
	for i in 10:
		mini._process(0.016)
		await process_frame
	rig.yaw = PI / 2
	for i in 10:
		mini._process(0.016)
		await process_frame
	check(absf(mini.heading - h0) < 1e-6, "camera-only turn leaves heading unchanged (%.6f)" % mini.heading)
	check(absf(float(mini.ground.material.get_shader_parameter("heading")) - h0) < 1e-6, "ground shader ignores the camera")
	check(mini.north.position.distance_to(north0) < 1e-4, "the N label ignores the camera")
	check(absf(mini.marks.drawn_heading - marks0) < 1e-6, "drawn marks ignore the camera")

	# --- rotating ONLY player.model turns the heading, smoothly and to convergence
	model.rotation.y = _model_yaw_for_heading(PI / 2)  # body faces east
	mini._process(0.016)
	var first := mini.heading
	check(first > 0.0 and first < PI / 2 - 0.05, "a body turn eases in instead of snapping (%.4f)" % first)
	for i in 120:
		mini._process(1.0 / 60.0)
	check(absf(mini.heading - PI / 2) < 0.005, "the heading converges on the body facing (%.4f)" % mini.heading)
	check(absf(float(mini.ground.material.get_shader_parameter("heading")) - mini.heading) < 1e-4, "the ground shader uses the same smoothed heading")
	var expect_n := Vector2(SIZE_PX_CENTER(mini), SIZE_PX_CENTER(mini)) + Vector2(0, -1).rotated(-mini.heading) * (Minimap.SIZE * 0.5 - Minimap.BEZEL * 0.5) - mini.north.size * 0.5
	check(mini.north.position.distance_to(expect_n) < 1e-3, "the N label uses the same smoothed heading")
	check(mini.north.position.x < Minimap.SIZE * 0.5, "facing east puts N on the left of the minimap")

	# --- frame-rate independence: same time, same angle
	mini.heading = 0.0
	mini._has_heading = true
	model.rotation.y = _model_yaw_for_heading(PI / 2)
	for i in 10:
		mini._follow(0.05)
	var a := mini.heading
	mini.heading = 0.0
	mini._has_heading = true
	for i in 50:
		mini._follow(0.01)
	var b := mini.heading
	check(absf(a - b) < 1e-4, "heading smoothing is frame-rate independent (%.4f vs %.4f)" % [a, b])

	# --- crossing +-180 takes the short way, every intermediate on the short arc
	var start_h := deg_to_rad(170.0)
	var end_h := deg_to_rad(-170.0)
	var arc := wrapf(end_h - start_h, -PI, PI)  # +20 degrees
	model.rotation.y = _model_yaw_for_heading(start_h)
	mini._has_heading = false
	mini._follow(0.0)
	check(absf(wrapf(mini.heading - start_h, -PI, PI)) < 1e-4, "starts at +170° (%.4f)" % mini.heading)
	model.rotation.y = _model_yaw_for_heading(end_h)
	var prev := mini.heading
	var total := 0.0
	var max_step := 0.0
	var off_arc := false
	var dt := 0.02
	for i in 400:
		mini._follow(dt)
		var d := wrapf(mini.heading - prev, -PI, PI)
		total += d
		max_step = maxf(max_step, absf(d))
		if total < -1e-4 or total > arc + 1e-4:
			off_arc = true
		prev = mini.heading
	check(not off_arc, "every intermediate stays on the short arc (total %.4f of %.4f)" % [total, arc])
	check(max_step < 0.25, "no jump or spin across 180° (max step %.4f rad)" % max_step)
	check(absf(total - arc) < 1e-3, "the turn crosses +-180 the short way (%.4f rad)" % total)
	check(absf(wrapf(mini.heading - end_h, -PI, PI)) < 0.005, "and settles at -170° (%.4f)" % mini.heading)

	# --- between redraws the marker layer is glued with that same heading
	model.rotation.y = _model_yaw_for_heading(0.0)
	mini._has_heading = false
	mini._follow(0.0)
	mini._tick = 10.0
	mini.redraw_marks()
	model.rotation.y = _model_yaw_for_heading(0.5)
	mini._follow(0.1)
	await process_frame
	check(absf(mini.marks.rotation - (mini.marks.drawn_heading - mini.heading)) < 1e-5, "between redraws the marks turn with the smoothed heading")
	var expected_glue := -(mini.player_xz - mini.marks.drawn_at).rotated(-mini.heading) * mini.px_per_m
	check(mini.marks.position.distance_to(expected_glue) < 1e-3, "between redraws the marks slide with the player")

	# --- the big map's arrow and cone use the same player facing, not the camera
	model.rotation.y = _model_yaw_for_heading(PI / 2)
	rig.yaw = PI
	check(absf(full.player_heading() - PI / 2) < 1e-4, "big-map heading follows the body model (%.4f)" % full.player_heading())
	model.rotation.y = _model_yaw_for_heading(0.0)
	check(absf(full.player_heading()) < 1e-4, "big-map heading follows the body back to north")
	model.rotation.y = _model_yaw_for_heading(PI / 2)

	# --- the big map's control hint fits inside the scroll at 1280x720, per device
	full.open()
	await _frames(3)
	await create_timer(0.45).timeout
	var hint: Label = full.hint
	var kb_text := WorldMap.HINT_TEXT
	check(hint.text == kb_text, "mouse/keyboard hint is shown by default")
	var font := hint.get_theme_font("font")
	var fs := hint.get_theme_font_size("font_size")
	var w := font.get_string_size(hint.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	check(w <= hint.size.x and hint.size.x <= full.sheet.size.x, "keyboard hint width %.1f fits inside the sheet (%.1f of %.1f)" % [w, hint.size.x, full.sheet.size.x])
	check(hint.position.x >= 0.0 and hint.position.x + hint.size.x <= full.sheet.size.x, "hint rect is inside the scroll horizontally")
	check(hint.position.y >= 0.0 and hint.position.y + hint.size.y <= full.sheet.size.y, "hint rect is inside the scroll vertically")
	var mh := font.get_multiline_string_size(hint.text, HORIZONTAL_ALIGNMENT_CENTER, hint.size.x, fs).y
	check(mh <= hint.size.y + 0.5, "keyboard hint's drawn height %.1f fits its box (%.1f)" % [mh, hint.size.y])
	for token in ["Drag", "Wheel", "Left-click", "travel", "T:", "Right-click", "waypoint", "L:", "M / Esc"]:
		check(kb_text.contains(token), "keyboard hint still mentions '%s'" % token)

	# pad use switches the hint to the gamepad variant
	var motion := InputEventJoypadMotion.new()
	motion.axis = JOY_AXIS_LEFT_X
	motion.axis_value = 0.4
	full._handle_pad_motion(motion)
	full._process(0.016)
	var pad_text := WorldMap.PAD_HINT_TEXT
	check(hint.text == pad_text, "using the pad shows the gamepad hint")
	var pw := font.get_string_size(hint.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	check(pw <= hint.size.x, "gamepad hint width %.1f fits inside the sheet (%.1f)" % [pw, hint.size.x])
	var pmh := font.get_multiline_string_size(hint.text, HORIZONTAL_ALIGNMENT_CENTER, hint.size.x, fs).y
	check(pmh <= hint.size.y + 0.5, "gamepad hint's drawn height %.1f fits its box (%.1f)" % [pmh, hint.size.y])
	for token in ["stick", "Triggers", "A:", "travel", "Y:", "waypoint", "X:", "note", "B:"]:
		check(pad_text.contains(token), "gamepad hint still mentions '%s'" % token)
	check(not kb_text.contains("Pad:") and not pad_text.contains("Wheel"), "hints are split per input device")
	full._pad_mode = false
	full._sync_hint()
	check(hint.text == kb_text, "mouse use switches back to the keyboard hint")

	full.close()
	await _frames(3)

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func SIZE_PX_CENTER(mini: Minimap) -> float:
	return Minimap.SIZE * 0.5
