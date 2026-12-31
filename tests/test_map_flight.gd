extends SceneTree
## Sword-flight fast travel: godot --headless --path . --script res://tests/test_map_flight.gd
## Steps the flight with a fixed delta (never wall-clock) and its own cfg file.

const TEST_CFG := "user://map_flight_test.cfg"
const STEP := 1.0 / 60.0

var failures := 0
var terrain: Terrain3D

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("map flight test suite timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	Input.parse_input_event(e)
	var up := e.duplicate() as InputEventKey
	up.pressed = false
	Input.parse_input_event(up)

func _key_event(code: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	return e

func _rm(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _ground(x: float, z: float) -> float:
	if terrain and terrain.data:
		var g := terrain.data.get_height(Vector3(x, 0.0, z))
		if is_finite(g):
			return g
	return 0.0

func _run() -> void:
	root.size = Vector2i(1280, 720)
	_rm(TEST_CFG)
	FastTravel.default_cfg_path = TEST_CFG
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(6)
	var world := main as Node3D
	var data := main.get_node_or_null("MapData") as MapData
	var full := main.get_node_or_null("WorldMap") as WorldMap
	var player := main.get_node("Player") as CharacterBody3D
	terrain = world.get_node_or_null("Terrain") as Terrain3D
	check(data != null and full != null and player != null and terrain != null, "world, map, player and terrain are present")
	if data == null or full == null or player == null:
		quit(1)
		return
	var ft := data.travel
	check(ft != null and ft.flight is SwordFlight and ft.flight.get_parent() == ft, "MapData's FastTravel owns a SwordFlight node")
	if ft == null or ft.flight == null:
		quit(1)
		return
	var flight: SwordFlight = ft.flight
	check(not flight.is_flying(), "the flight starts idle")
	for e in get_nodes_in_group("enemy"):
		e.queue_free()
	await _frames(3)
	ft._intensity = 0.0
	var rig := player.get_node("CameraRig") as Node3D
	var old_camera := root.get_viewport().get_camera_3d()
	var pause := world.get_node_or_null("PauseMenu")
	var hud := get_first_node_in_group("hud") as CanvasLayer
	var minimap := world.get_node_or_null("Minimap") as CanvasLayer
	var hint_label = hud.get("hint") if hud else null
	var compass = hud.get("compass") if hud else null
	check(old_camera != null and pause != null, "the player camera and pause menu exist")
	check(hud != null and minimap != null and hint_label is Label and compass is Control, "the HUD, hint, compass and minimap exist")
	var hud_was_visible: bool = hud.visible
	var minimap_was_visible: bool = minimap.visible
	var hint_was_visible: bool = hint_label.visible
	var compass_was_visible: bool = compass.visible
	check(hud_was_visible and minimap_was_visible and hint_was_visible and compass_was_visible, "HUD, minimap, hint and compass are visible before the flight")
	var a0: Dictionary = ft.arrays[0]
	var a1: Dictionary = ft.arrays[1]
	var a2: Dictionary = ft.arrays[2]
	ft.attuned[str(a0.id)] = true
	ft.attuned[str(a1.id)] = true
	ft.attuned[str(a2.id)] = true
	player.global_position = ft._ground_point(Vector2(0, 0))
	await _frames(3)
	var start_pos := player.global_position
	var dest := ft._ground_point(a0.pos)
	var yaw_before: float = rig.get("yaw")
	var state_before := str(player.get("state"))
	var model_was_visible: bool = player.model.visible
	var travelled_events: Array = []
	ft.travelled.connect(func(id: String) -> void: travelled_events.append(id))
	var started_events: Array = []
	ft.travel_started.connect(func(id: String) -> void: started_events.append(id))

	# --- 1. the scroll's confirmed trip starts a sword flight (no fade)
	full.open()
	check(full.request_travel(str(a0.id)) and full.pending_travel == str(a0.id), "the scroll requests travel to the attuned array")
	var ok: bool = full.confirm_travel()
	check(ok and flight.is_flying() and ft.is_travelling(), "confirming travel starts the sword flight")
	check(not full.is_open and not paused, "the map closes and the game unpauses for the flight")
	full._finish_close()
	check(not full.visible, "the map sheet is packed away")
	check(started_events == [str(a0.id)], "travel_started fires with the destination id")
	check(absf(ft.fade.modulate.a) < 0.001, "the old screen fade is not used (a=%.2f)" % ft.fade.modulate.a)
	check(flight.duration >= 3.0 and flight.duration <= 5.0, "the flight lasts 3-5 s (%.2f s)" % flight.duration)
	flight.set_process(false)

	# --- 2. rider, glowing sword, trail, motes, camera, input and pause/map lock
	check(flight.craft != null and flight.rider != null and flight.rider.get_parent() == flight.craft, "the player's model is duplicated onto the sword craft")
	check(flight.rider != player.model and flight.rider.find_children("*", "MeshInstance3D", true, false).size() == player.model.find_children("*", "MeshInstance3D", true, false).size(), "the rider is a read-only copy of the real model (same meshes)")
	check(not player.model.visible, "the real player model is hidden while flying")
	var blade := flight.sword_root.find_children("*", "MeshInstance3D", true, false)
	var emissive_ok := false
	for m in blade:
		var mat := (m as MeshInstance3D).material_override as StandardMaterial3D
		if mat and mat.emission_enabled and mat.emission_energy_multiplier > 0.5:
			emissive_ok = true
	check(blade.size() >= 1 and emissive_ok, "the flying sword has glow meshes (%d pieces)" % blade.size())
	check(flight.sword_light is OmniLight3D and flight.sword_light.light_energy > 0.3 and not flight.sword_light.shadow_enabled, "the sword carries a shadowless glow light")
	check(flight.trail is Trail3D and flight.trail.emitting and flight.trail.lifetime > 0.1 and flight.trail.width <= 0.3 and flight.trail.color_gradient != null, "a thin Trail3D sword-light ribbon is emitting (%.2f m wide)" % flight.trail.width)
	var trail_tail_alpha: float = (flight.trail.color_gradient as Gradient).colors[(flight.trail.color_gradient as Gradient).colors.size() - 1].a
	var trail_curve := flight.trail.width_curve as Curve
	check(trail_curve != null and trail_curve.sample(0.0) > 0.5 and trail_curve.sample(1.0) <= 0.01 and trail_tail_alpha <= 0.01, "the sword-light trail tapers to nothing and fades out")
	check(flight.trail_fine is Trail3D and flight.trail_fine.emitting and flight.trail_fine.width < flight.trail.width and (flight.trail_fine.width_curve as Curve) != null, "a second fine sword-light streak rides beside it")
	var pmat := flight.particles.process_material as ParticleProcessMaterial if flight.particles else null
	var quad := flight.particles.draw_pass_1 as QuadMesh if flight.particles else null
	var pmat_mat := quad.material as StandardMaterial3D if quad else null
	var ptex = pmat_mat.albedo_texture if pmat_mat else null
	check(flight.particles is GPUParticles3D and flight.particles.emitting and flight.particles.amount > 0 and ptex is GradientTexture2D and (ptex as GradientTexture2D).fill == GradientTexture2D.FILL_RADIAL, "the motes use a soft round radial-gradient texture")
	check(quad != null and quad.size.x <= 0.1 and pmat != null and pmat.scale_max > pmat.scale_min, "the motes are smaller and vary in size (%.3f m, %.2f..%.2f)" % [quad.size.x if quad else 0.0, pmat.scale_min if pmat else 0.0, pmat.scale_max if pmat else 0.0])
	var blade_node := flight.sword_root.get_node_or_null("Blade") as MeshInstance3D
	check(blade_node != null and blade_node.mesh != null and blade_node.mesh.get_aabb().size.z > 3.0, "the flying sword blade is long and clear (%.2f m)" % (blade_node.mesh.get_aabb().size.z if blade_node and blade_node.mesh else 0.0))
	check(absf(flight.rider.rotation.y) > 0.2, "the rider stands turned slightly side-on on the blade (%.2f rad)" % flight.rider.rotation.y)
	var travel_dir := Vector3(dest.x - start_pos.x, 0.0, dest.z - start_pos.z).normalized()
	var travel_right := travel_dir.cross(Vector3.UP).normalized()
	var lateral := absf((flight.flight_camera.global_position - player.global_position).dot(travel_right))
	check(lateral > 1.0, "the chase camera sits to the side in a three-quarter view (%.1f m off the travel line)" % lateral)
	check(not hud.visible and not minimap.visible and not hint_label.visible and not compass.visible, "the HUD, hint, compass and minimap are hidden during flight")
	check(flight.skip_layer is CanvasLayer and flight.skip_hint is Label and flight.skip_hint.text == "Space: skip" and flight.skip_hint.is_visible_in_tree(), "only a small 'Space: skip' line is shown during flight")
	check(flight.flight_camera is Camera3D and flight.flight_camera.current and root.get_viewport().get_camera_3d() == flight.flight_camera, "a temporary chase Camera3D is current")
	check(old_camera != null and not old_camera.current, "the gameplay camera is switched off during flight")
	check(not player.is_physics_processing() and not rig.is_processing() and not rig.is_processing_unhandled_input(), "player movement and the old camera rig are suspended")
	check(flight.is_in_group("ui_screen") and flight.visible and UiScreen.any_open(self, null), "an open flight blocks other screens")
	var m_ev := _key_event(KEY_M)
	full._input(m_ev)
	check(not full.is_open and not paused, "M cannot open the map mid-flight")
	var p_ev := _key_event(KEY_P)
	if pause.has_method("_input"):
		pause._input(p_ev)
	check(not pause.visible and not paused, "P cannot open the pause menu mid-flight")
	check(player.get("invulnerable") == true, "the flying player is invulnerable")
	var hp_before := float(Game.vitals().health)
	var hurt := CombatDamage.hurt_player(player, 30.0, player.global_position + Vector3(2, 0, 0), 4.0)
	check(not hurt and is_equal_approx(float(Game.vitals().health), hp_before), "enemy damage is ignored during flight")
	check(flight.wind_calls >= 1 and (root.get_node_or_null("Sfx") == null or root.get_node("Sfx").has_event(SwordFlight.WIND_EVENT)), "a wind sound is requested via Game.sfx (%d call(s))" % flight.wind_calls)
	check(flight.progress() == 0.0 and player.global_position.distance_to(start_pos) < 0.2, "the flight starts at the player's ground position")

	# --- 3. stepped flight: high arc over the mist, never through terrain, smooth camera
	var total := int(ceil(flight.duration / STEP)) + 2
	var peak_y := player.global_position.y
	var min_clear := INF
	var cam_prev := flight.flight_camera.global_position
	var cam_vel := Vector3.ZERO
	var max_cam_acc := 0.0
	var max_cam_fwd_jump := 0.0
	var prev_fwd := -flight.flight_camera.global_basis.z
	var camera_ok := true
	var terrain_ok := true
	var look_dot_min := 1.0
	var perf_usec := 0
	var perf_frames := 0
	var mid_checked := false
	for i in total:
		if not flight.is_flying():
			break
		var before_pos := player.global_position
		var t0 := Time.get_ticks_usec()
		flight.advance(STEP)
		if i >= 4 and i < 64:
			perf_usec += Time.get_ticks_usec() - t0
			perf_frames += 1
		if flight.is_flying():
			var p := player.global_position
			var g := _ground(p.x, p.z)
			if p.y < g - 0.0001:
				terrain_ok = false
			min_clear = minf(min_clear, p.y - g)
			peak_y = maxf(peak_y, p.y)
			var cam := flight.flight_camera
			if cam:
				var cp := cam.global_position
				var vel := (cp - cam_prev) / STEP
				var acc := (vel - cam_vel).length()
				max_cam_acc = maxf(max_cam_acc, acc)
				cam_vel = vel
				cam_prev = cp
				var fwd := -cam.global_basis.z
				var jump := fwd.angle_to(prev_fwd)
				max_cam_fwd_jump = maxf(max_cam_fwd_jump, jump)
				prev_fwd = fwd
				var to_rider := (p + Vector3.UP * 1.0 - cp).normalized()
				look_dot_min = minf(look_dot_min, fwd.dot(to_rider))
				if cp.y < _ground(cp.x, cp.z) + 1.0:
					camera_ok = false
			if not mid_checked and flight.progress() >= 0.48 and flight.progress() <= 0.6:
				mid_checked = true
				check(p.distance_to(before_pos) > 0.05, "the player travels along the arc")
				check(p.y > maxf(start_pos.y, dest.y) + 10.0, "mid-flight is high over the mist (%.1f m up)" % (p.y - start_pos.y))
				check(flight.wind_calls >= 2, "the wind sound repeats during the flight (%d calls)" % flight.wind_calls)
				check(flight.trail.emitting and flight.particles.emitting and flight.flight_camera != null, "trail, motes and chase camera stay live mid-flight")
	check(terrain_ok and min_clear > 0.0, "the flight never goes through terrain (min clearance %.2f m)" % min_clear)
	check(peak_y > maxf(start_pos.y, dest.y) + 15.0, "the arc rises high over the mist (peak %.1f m above start)" % (peak_y - start_pos.y))
	check(camera_ok and look_dot_min > 0.9, "the chase camera stays above ground and on the rider (look dot %.3f)" % look_dot_min)
	check(max_cam_fwd_jump < 0.06 and max_cam_acc < 3.0, "the chase camera is smooth with no shake (turn %.3f rad, accel %.2f m/s2)" % [max_cam_fwd_jump, max_cam_acc])
	var per_ms := (perf_usec / maxf(1.0, float(perf_frames))) / 1000.0
	check(perf_frames > 20 and per_ms < 0.5, "flight costs <= 0.5 ms per frame (%.4f ms)" % per_ms)

	# --- 4. arrival restores player, camera, input and unlocks the screens
	check(not flight.is_flying() and not ft.is_travelling(), "the flight ends on its own after 3-5 s")
	check(player.global_position.distance_to(dest) < 0.4, "the player arrives at the chosen spirit array (%.2f m off)" % player.global_position.distance_to(dest))
	check(player.velocity.length() < 0.05, "the player arrives still")
	check(player.model.visible == model_was_visible, "the player's real model is visible again")
	check(player.get("invulnerable") == false, "invulnerability is restored after arrival")
	check(str(player.get("state")) == state_before, "the player state is restored after arrival")
	check(player.is_physics_processing() and rig.is_processing() and rig.is_processing_unhandled_input(), "player input and the camera rig are running again")
	var combat := player.get_node_or_null("PlayerCombat")
	if combat:
		check(combat.is_physics_processing() and combat.is_processing_input(), "player combat input is restored")
	var hands := player.get_node_or_null("Interactor")
	if hands:
		check(hands.is_physics_processing(), "the interactor is restored")
	check(not flight.is_in_group("ui_screen") and not flight.visible, "the flight releases the screen lock")
	check(hud.visible == hud_was_visible and minimap.visible == minimap_was_visible and hint_label.visible == hint_was_visible and compass.visible == compass_was_visible, "the HUD, hint, compass and minimap are restored after arrival")
	check(flight.skip_layer == null and flight.skip_hint == null, "the Space: skip line is removed after arrival")
	check(root.get_viewport().get_camera_3d() == old_camera and old_camera.current, "the gameplay camera is current again")
	check(flight.flight_camera == null and flight.get_node_or_null("SwordFlightCamera") == null and flight.get_children().is_empty(), "the temporary camera and craft are freed")
	var rig_off := rig.global_position.distance_to(player.global_position + Vector3.UP * 1.5)
	check(rig_off < 0.5 and absf(float(rig.get("yaw")) - yaw_before) < 0.001, "the camera rig is back on the player with the same yaw (%.2f m)" % rig_off)
	check(absf(ft.fade.modulate.a) < 0.001, "no fade is left on screen")
	check(travelled_events == [str(a0.id)], "travelled fires once with the destination id")
	check(ft.last_toast.contains(str(a0.name)), "arrival shows the array toast (%s)" % ft.last_toast)
	check(not flight.skipped, "the completed flight was not marked skipped")

	# --- 5. Esc skips the flight and lands at the destination
	var start2 := player.global_position
	var ok2: bool = ft.travel_to(str(a1.id))
	check(ok2 and flight.is_flying(), "a second flight starts from the array")
	flight.set_process(false)
	for i in 30:
		flight.advance(STEP)
	check(flight.is_flying() and flight.progress() > 0.1 and flight.progress() < 0.5, "the second flight is under way")
	var dest1 := ft._ground_point(a1.pos)
	_key(KEY_ESCAPE)
	await _frames(2)
	check(not flight.is_flying() and flight.skipped and not ft.is_travelling(), "Esc skips the flight at once")
	check(player.global_position.distance_to(dest1) < 0.4, "skipping lands the player at the target array (%.2f m off)" % player.global_position.distance_to(dest1))
	check(root.get_viewport().get_camera_3d() == old_camera and old_camera.current and player.is_physics_processing(), "skipping restores camera, player and input")
	check(player.model.visible and player.get("invulnerable") == false and not flight.is_in_group("ui_screen"), "skipping restores the model, invulnerability and screen lock")
	check(hud.visible and minimap.visible and hint_label.visible and compass.visible and flight.skip_layer == null, "Esc skip restores the HUD, hint, compass, minimap and removes the skip line")
	check(travelled_events == [str(a0.id), str(a1.id)] and ft.last_toast.contains(str(a1.name)), "skipping still counts as arrival at the array")

	# --- 6. Space skips the flight too
	var ok3: bool = ft.travel_to(str(a2.id))
	check(ok3 and flight.is_flying(), "a third flight starts")
	flight.set_process(false)
	for i in 24:
		flight.advance(STEP)
	var dest2 := ft._ground_point(a2.pos)
	_key(KEY_SPACE)
	await _frames(2)
	check(not flight.is_flying() and flight.skipped and player.global_position.distance_to(dest2) < 0.4, "Space skips the flight and lands at the target (%.2f m off)" % player.global_position.distance_to(dest2))
	check(root.get_viewport().get_camera_3d() == old_camera and player.is_physics_processing() and flight.get_children().is_empty(), "Space skip restores camera, input and cleans up the craft")
	check(hud.visible and minimap.visible and hint_label.visible and compass.visible and flight.skip_layer == null, "Space skip restores the HUD, hint, compass, minimap and removes the skip line")
	check(travelled_events.size() == 3 and travelled_events[2] == str(a2.id), "every skipped flight emits travelled")

	# --- 7. after arrival the pause menu and map can open again
	if pause.has_method("_input"):
		pause._input(_key_event(KEY_P))
	check(pause.visible and paused, "the pause menu opens again after the flight")
	if pause.visible:
		pause.resume()
	await _frames(2)
	check(not paused, "the game resumes after the test")
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	full._input(_key_event(KEY_M))
	check(full.is_open, "the map opens again after the flight")
	full.close()
	await _frames(2)
	check(not paused, "the map closes cleanly after the test")

	_rm(TEST_CFG)
	check(not FileAccess.file_exists(TEST_CFG), "the test cfg file is deleted")
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
