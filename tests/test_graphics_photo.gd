extends SceneTree
## Photo mode checks: opening pauses the tree, hides every HUD CanvasLayer and takes over
## the viewport camera with a free CameraAttributesPractical camera; WASD moves and the map
## clamp holds; hour, FOV, DOF and the colour filters act; a PNG save is attempted with a
## toast; and closing restores camera, pause state, hour, mouse mode, HUD visibility and the
## environment exactly. Also checks the F1 action and Esc close through real input events,
## and that P does not open the pause menu over photo mode.

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("Test suite timed out")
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

func _key(physical: int = 0, keycode: int = 0) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_keycode = physical as Key
	ev.keycode = keycode as Key
	ev.pressed = true
	return ev

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(40)

	check(InputMap.has_action("photo_mode"), "input action photo_mode exists")
	var group := get_nodes_in_group("photo_mode")
	check(group.size() == 1, "one node in group photo_mode (found %d)" % group.size())
	if group.size() == 0:
		_finish(main)
		return
	var pm := group[0] as PhotoMode
	check(pm.has_method("toggle") and pm.has_method("open") and pm.has_method("close"), "PhotoMode exposes toggle/open/close")

	var vp := main.get_viewport()
	var env: Environment = (main.get_node("WorldEnvironment") as WorldEnvironment).environment
	var dn := main.get_node_or_null("DayNight")
	var player_cam := main.get_node_or_null("Player/CameraRig/SpringArm3D/Camera3D") as Camera3D
	check(dn != null and player_cam != null and env != null, "world has DayNight, the player camera and an environment")
	if dn == null or player_cam == null or env == null:
		_finish(main)
		return

	# ---- originals
	var mouse_before := Input.mouse_mode
	var hour_before: float = dn.hour
	var layers := {}
	for n in main.find_children("*", "CanvasLayer", true, false):
		layers[n.get_instance_id()] = [n, n.visible]
	var adj_enabled_before: bool = env.adjustment_enabled
	var adj_b_before: float = env.adjustment_brightness
	var adj_c_before: float = env.adjustment_contrast
	var adj_s_before: float = env.adjustment_saturation
	var hud: CanvasLayer = main.get_node("HUD")
	var hint: CanvasLayer = main.get_node("Player/CameraRig/HUD")
	check(hud != null and hint != null and hud.visible, "HUD and the camera hint exist and are visible")

	# ---- open through the real input action (F1)
	Input.parse_input_event(_key(4194332))
	await frames(3)
	check(bool(pm.get("active")), "F1 (photo_mode action) opens photo mode")
	check(paused, "the tree is paused in photo mode")
	var all_hidden := true
	for e in layers.values():
		if (e[0] as CanvasLayer).visible:
			all_hidden = false
	check(not hud.visible and not hint.visible and all_hidden, "every HUD CanvasLayer is hidden")
	var photo_cam: Camera3D = vp.get_camera_3d()
	check(photo_cam != null and photo_cam != player_cam and String(photo_cam.name) == "PhotoCamera", "the viewport camera is the free PhotoCamera")
	check(photo_cam != null and photo_cam.attributes is CameraAttributesPractical, "the photo camera carries CameraAttributesPractical")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "the mouse is free for the photo UI")
	if photo_cam == null:
		_finish(main)
		return

	# ---- P must not open the pause menu over photo mode
	Input.parse_input_event(_key(80))
	await frames(2)
	var pause_menu: CanvasLayer = main.get_node("PauseMenu")
	check(bool(pm.get("active")) and not pause_menu.visible, "P does not open the pause menu over photo mode")

	# ---- WASD moves the free camera, the map clamp holds
	var start_pos: Vector3 = photo_cam.global_position
	Input.action_press("move_forward")
	await frames(6)
	Input.action_release("move_forward")
	check(photo_cam.global_position.distance_to(start_pos) > 0.3, "WASD flies the free camera (%.2f m)" % photo_cam.global_position.distance_to(start_pos))
	photo_cam.global_position = Vector3(200.0, -10.0, 200.0)
	await frames(3)
	check(photo_cam.global_position.x <= 60.01 and photo_cam.global_position.z <= 60.01 and photo_cam.global_position.y >= 0.39, "the free camera is clamped to the map (%s)" % photo_cam.global_position)

	# ---- hour, FOV, depth of field, filters
	pm.set_hour(8.0)
	await frames(2)
	check(absf(dn.hour - 8.0) < 0.01, "set_hour moves the DayNight hour (%.2f)" % dn.hour)
	pm.set_fov(80.0)
	check(is_equal_approx(photo_cam.fov, 80.0), "set_fov changes the photo camera FOV (%.0f)" % photo_cam.fov)
	var attrs := photo_cam.attributes as CameraAttributesPractical
	check(attrs.dof_blur_near_enabled and attrs.dof_blur_far_enabled, "depth of field is enabled on the photo camera")
	pm.set_focus(20.0)
	check(attrs.dof_blur_near_distance > 0.0 and attrs.dof_blur_far_distance > attrs.dof_blur_near_distance, "set_focus moves the DOF range (near %.1f, far %.1f)" % [attrs.dof_blur_near_distance, attrs.dof_blur_far_distance])
	pm.set_filter("noir")
	check(env.adjustment_enabled and is_equal_approx(env.adjustment_saturation, 0.0), "noir desaturates the environment")
	pm.set_filter("vivid")
	check(env.adjustment_enabled and env.adjustment_saturation > 1.0, "vivid saturates the environment")
	pm.set_filter("none")
	check(env.adjustment_enabled == adj_enabled_before and is_equal_approx(env.adjustment_saturation, adj_s_before) and is_equal_approx(env.adjustment_contrast, adj_c_before) and is_equal_approx(env.adjustment_brightness, adj_b_before), "filter none restores the environment adjustment")

	# ---- Enter saves a PNG (the renderer may provide no image in headless)
	var path: String = await pm.save_photo()
	if path != "":
		check(FileAccess.file_exists(path), "save_photo wrote %s" % path)
		check(pm.last_toast != "", "the save shows a toast ('%s')" % pm.last_toast)
	else:
		check(pm.last_toast != "", "save_photo handles a missing renderer image with a toast ('%s')" % pm.last_toast)
	check(bool(pm.get("active")), "saving does not leave photo mode")

	# ---- close through Esc and check everything is back exactly
	Input.parse_input_event(_key(0, KEY_ESCAPE))
	await frames(3)
	check(not bool(pm.get("active")), "Esc closes photo mode")
	check(not paused, "the tree is unpaused again")
	check(Input.mouse_mode == mouse_before, "the mouse mode is restored")
	check(absf(dn.hour - hour_before) < 0.01, "the hour is restored (%.2f vs %.2f)" % [dn.hour, hour_before])
	check(vp.get_camera_3d() == player_cam, "the viewport camera is the player camera again")
	var restored := true
	for e in layers.values():
		var n: CanvasLayer = e[0]
		if is_instance_valid(n) and n.visible != bool(e[1]):
			restored = false
	check(restored, "every CanvasLayer visibility is restored")
	check(env.adjustment_enabled == adj_enabled_before and is_equal_approx(env.adjustment_saturation, adj_s_before) and is_equal_approx(env.adjustment_contrast, adj_c_before) and is_equal_approx(env.adjustment_brightness, adj_b_before), "the environment adjustment is restored")
	check(main.get_node_or_null("PhotoCamera") == null, "the photo camera is freed")
	check(main.get_node_or_null("PhotoUI") == null, "the photo UI is freed")
	check(not UiScreen.any_open(self, null), "no ui_screen is left open")

	# ---- and it can be entered and left a second time
	pm.toggle()
	await frames(2)
	check(bool(pm.get("active")) and paused, "photo mode reopens with toggle()")
	pm.toggle()
	await frames(2)
	check(not bool(pm.get("active")) and not paused and vp.get_camera_3d() == player_cam, "and closes again with toggle()")

	_finish(main)

func _finish(main: Node3D) -> void:
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)