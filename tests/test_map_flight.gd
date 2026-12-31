extends SceneTree
## Spirit-array travel cinematic (ArrayTravel): reuses the character's sword flight
## (player.flight), godot --headless --path . --script res://tests/test_map_flight.gd
## Steps the cinematic with a fixed delta (never wall-clock) and its own cfg file.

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

func _release_actions() -> void:
	for action in ["fly", "fly_down", "attack", "jump", "move_forward", "move_back", "move_left", "move_right"]:
		if InputMap.has_action(action):
			Input.action_release(action)

func _rm(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _ground(x: float, z: float) -> float:
	if terrain and terrain.data:
		var g := terrain.data.get_height(Vector3(x, 0.0, z))
		if is_finite(g):
			return g
	return 0.0

## The albedo of the first dyed coat surface on the player's real model, so the test
## can prove the travel leaves the robe dye/visuals untouched.
func _dye_swatch() -> Color:
	if not is_instance_valid(player):
		return Color(0, 0, 0, 0)
	var model := player.get("model") as Node3D
	if model == null:
		return Color(0, 0, 0, 0)
	for raw in model.find_children("*", "MeshInstance3D", true, false):
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			if src != null and str(src.resource_name).to_lower().begins_with("coat"):
				var mat := mi.get_active_material(i) as BaseMaterial3D
				if mat:
					return mat.albedo_color
	return Color(0, 0, 0, 0)

## The real world-space size (metres) of the blade: the largest dimension of the union
## AABB of all of its mesh surfaces after their global transforms.
func _blade_world_size(blade_node: Node3D) -> float:
	if blade_node == null or not blade_node.is_inside_tree():
		return 0.0
	var bounds := AABB()
	var has_bounds := false
	var meshes: Array = []
	if blade_node is MeshInstance3D:
		meshes.append(blade_node)
	for raw in blade_node.find_children("*", "MeshInstance3D", true, false):
		meshes.append(raw)
	for raw in meshes:
		var mi := raw as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var box := mi.mesh.get_aabb()
		for i in 8:
			var corner := box.get_endpoint(i)
			var world := mi.global_transform * corner
			if not has_bounds:
				bounds = AABB(world, Vector3.ZERO)
				has_bounds = true
			else:
				bounds = bounds.expand(world)
	if not has_bounds:
		return 0.0
	return maxf(bounds.size.x, maxf(bounds.size.y, bounds.size.z))

var player: CharacterBody3D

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
	player = main.get_node("Player") as CharacterBody3D
	terrain = world.get_node_or_null("Terrain") as Terrain3D
	check(data != null and full != null and player != null and terrain != null, "world, map, player and terrain are present")
	if data == null or full == null or player == null:
		quit(1)
		return
	var ft := data.travel
	check(ft != null and ft.flight is ArrayTravel and ft.flight.get_parent() == ft and ft.flight.name == "ArrayTravel", "MapData's FastTravel owns an ArrayTravel node")
	if ft == null or ft.flight == null:
		quit(1)
		return
	var flight: ArrayTravel = ft.flight
	var pflight = player.get("flight")
	check(pflight != null and pflight.name == "SwordFlight", "the player owns the character's SwordFlight node")
	check(not flight.is_flying(), "the travel starts idle")
	if pflight != null and bool(pflight.get("active")):
		pflight.call("dismount", "ground")
	_release_actions()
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
	var model_was_visible: bool = player.model.visible
	var robe_before := str(player.call("robe_id")) if player.has_method("robe_id") else ""
	var dye_before := _dye_swatch()
	var travelled_events: Array = []
	ft.travelled.connect(func(id: String) -> void: travelled_events.append(id))
	var started_events: Array = []
	ft.travel_started.connect(func(id: String) -> void: started_events.append(id))

	# --- 1. the scroll's confirmed trip starts the scripted travel cinematic
	full.open()
	check(full.request_travel(str(a0.id)) and full.pending_travel == str(a0.id), "the scroll requests travel to the attuned array")
	var ok: bool = full.confirm_travel()
	check(ok and flight.is_flying() and ft.is_travelling(), "confirming travel starts the ArrayTravel cinematic")
	check(not full.is_open and not paused, "the map closes and the game unpauses for the flight")
	full._finish_close()
	check(not full.visible, "the map sheet is packed away")
	check(started_events == [str(a0.id)], "travel_started fires with the destination id")
	check(absf(ft.fade.modulate.a) < 0.001, "the old screen fade is not used (a=%.2f)" % ft.fade.modulate.a)
	check(flight.duration >= 3.0 and flight.duration <= 5.0, "the travel lasts 3-5 s (%.2f s)" % flight.duration)
	flight.set_process(false)

	# --- 2. reuses the character's sword flight: real player on its blade, pose + trail
	check(pflight != null and bool(pflight.get("active")) and player.state == "fly", "the real player is mounted in the character's sword flight")
	check(player.model.visible, "the real player model stays visible (riding on the blade)")
	check(flight.get_node_or_null("SwordCraft") == null and player.model.get_node_or_null("FlightRider") == null, "no duplicate craft or rider is built by ArrayTravel")
	var blade: Node3D = pflight.get("blade") as Node3D
	var ptrail = pflight.get("trail")
	check(blade != null and blade.visible and blade.get_parent() == player.model, "the character's jade blade is visible under the player's feet")
	check(ptrail is Trail3D and ptrail.emitting and ptrail.width <= 0.2, "the character's jade trail is emitting during travel")
	var blade_size_start := _blade_world_size(blade)
	check(blade.is_visible_in_tree() and blade_size_start > 1.0, "the blade is fully formed at real world size from the first frame (%.2f m)" % blade_size_start)
	check(flight.flight_camera != null and flight.get_node_or_null("ArrayTravelCamera") == flight.flight_camera, "ArrayTravel owns its temporary chase camera")
	check(started_events == [str(a0.id)], "travel_started fires once with the destination id")
	var travel_dir := Vector3(dest.x - start_pos.x, 0.0, dest.z - start_pos.z).normalized()
	var travel_right := travel_dir.cross(Vector3.UP).normalized()
	var lateral := absf((flight.flight_camera.global_position - player.global_position).dot(travel_right))
	check(lateral > 2.5, "the chase camera sits to the side in a three-quarter view (%.1f m off the travel line)" % lateral)
	check(not hud.visible and not minimap.visible and not hint_label.visible and not compass.visible, "the HUD, hint, compass and minimap are hidden during travel")
	check(flight.skip_layer is CanvasLayer and flight.skip_hint is Label and flight.skip_hint.text == "Space: skip" and flight.skip_hint.is_visible_in_tree(), "only a small 'Space: skip' line is shown during travel")
	check(flight.flight_camera is Camera3D and flight.flight_camera.current and root.get_viewport().get_camera_3d() == flight.flight_camera, "the temporary chase Camera3D is current")
	check(old_camera != null and not old_camera.current, "the gameplay camera is switched off during travel")
	check(not player.is_physics_processing() and not rig.is_processing() and not rig.is_processing_unhandled_input(), "player movement and the old camera rig are suspended")
	check(flight.is_in_group("ui_screen") and flight.visible and UiScreen.any_open(self, null), "an open travel blocks other screens")
	var m_ev := _key_event(KEY_M)
	full._input(m_ev)
	check(not full.is_open and not paused, "M cannot open the map mid-travel")
	var p_ev := _key_event(KEY_P)
	if pause.has_method("_input"):
		pause._input(p_ev)
	check(not pause.visible and not paused, "P cannot open the paused menu mid-travel")
	check(player.get("invulnerable") == true, "the travelling player is invulnerable")
	var hp_before := float(Game.vitals().health)
	var hurt := CombatDamage.hurt_player(player, 30.0, player.global_position + Vector3(2, 0, 0), 4.0)
	check(not hurt and is_equal_approx(float(Game.vitals().health), hp_before), "enemy damage is ignored during travel")
	check(flight.wind_calls >= 1 and (root.get_node_or_null("Sfx") == null or root.get_node("Sfx").has_event(ArrayTravel.WIND_EVENT)), "a wind sound is requested via Game.sfx (%d call(s))" % flight.wind_calls)
	check(flight.progress() == 0.0 and player.global_position.distance_to(start_pos) < 0.2, "the travel starts at the player's position")
	var qi_start: float = pflight.call("qi")

	# --- 3. stepped travel: high arc over the mist, never through terrain, smooth camera,
	#        no qi drain, and fly/descend/plunge inputs do nothing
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
	var inputs_held := false
	var inputs_blocked_ok := true
	for i in total:
		if not flight.is_flying():
			break
		if i == 20 and not inputs_held:
			inputs_held = true
			for action in ["fly", "fly_down", "attack"]:
				if InputMap.has_action(action):
					Input.action_press(action)
		if i == 45 and inputs_held:
			for action in ["fly", "fly_down", "attack"]:
				if InputMap.has_action(action):
					Input.action_release(action)
		var before_pos := player.global_position
		var t0 := Time.get_ticks_usec()
		flight.advance(STEP)
		if i >= 4 and i < 64:
			perf_usec += Time.get_ticks_usec() - t0
			perf_frames += 1
		if inputs_held and i >= 20 and i <= 45:
			if not bool(pflight.get("active")) or str(pflight.get("mode")) != "fly" or player.state != "fly" or not flight.is_flying():
				inputs_blocked_ok = false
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
				check(bool(pflight.get("active")) and str(pflight.get("mode")) == "fly" and player.state == "fly" and blade.visible and ptrail.emitting, "the character's flight stays mounted with blade and trail live mid-travel")
				var blade_size_mid := _blade_world_size(blade)
				check(blade_size_mid > 1.0 and absf(blade_size_mid - blade_size_start) < 0.15, "the blade keeps its full world-space size mid-travel (%.2f m, start %.2f m)" % [blade_size_mid, blade_size_start])
				check(player.model.visible and absf(player.parts.arm_l.rotation.z) > 0.4 and absf(player.parts.arm_r.rotation.z) > 0.4, "the player keeps the sword-flight surfing pose mid-travel")
				check(absf(float(pflight.call("qi")) - qi_start) < 0.25, "the travel cinematic drains no qi (%.2f -> %.2f)" % [qi_start, float(pflight.call("qi"))])
				check(inputs_blocked_ok, "fly / descend / plunge inputs do nothing during travel")
	var released := false
	if inputs_held:
		for action in ["fly", "fly_down", "attack"]:
			if InputMap.has_action(action):
				Input.action_release(action)
		released = true
	check(released, "test actions are released")
	_release_actions()
	check(inputs_blocked_ok, "held fly/descend/plunge actions never dismounted or plunged the cinematic")
	check(terrain_ok and min_clear > 0.0, "the travel never goes through terrain (min clearance %.2f m)" % min_clear)
	check(peak_y > maxf(start_pos.y, dest.y) + 15.0, "the arc rises high over the mist (peak %.1f m above start)" % (peak_y - start_pos.y))
	check(camera_ok and look_dot_min > 0.9, "the chase camera stays above ground and on the rider (look dot %.3f)" % look_dot_min)
	check(max_cam_fwd_jump < 0.06 and max_cam_acc < 3.0, "the chase camera is smooth with no shake (turn %.3f rad, accel %.2f m/s2)" % [max_cam_fwd_jump, max_cam_acc])
	var per_ms := (perf_usec / maxf(1.0, float(perf_frames))) / 1000.0
	check(perf_frames > 20 and per_ms < 0.5, "travel costs <= 0.5 ms per frame (%.4f ms)" % per_ms)

	# --- 4. arrival: on the ground, not flying, character flight dismounted, robe intact
	check(not flight.is_flying() and not ft.is_travelling(), "the travel ends on its own after 3-5 s")
	check(player.global_position.distance_to(dest) < 0.4, "the player arrives at the chosen spirit array (%.2f m off)" % player.global_position.distance_to(dest))
	check(player.global_position.y - _ground(player.global_position.x, player.global_position.z) < 0.2, "the player is on the ground after arrival (%.2f m above ground)" % (player.global_position.y - _ground(player.global_position.x, player.global_position.z)))
	check(player.velocity.length() < 0.05, "the player arrives still")
	check(not bool(pflight.get("active")) and player.state in ["idle", "walk", "land"], "the character's sword flight is dismounted and the player is not flying (%s)" % player.state)
	check(blade != null and not blade.visible and not ptrail.emitting, "the character's blade is stowed and its trail stopped after arrival")
	check(player.model.visible == model_was_visible, "the player's real model is visible again")
	check(absf(player.model.rotation.x) < 0.001 and absf(player.model.rotation.z) < 0.001, "the flight pitch and bank are reset after arrival")
	var dye_after := _dye_swatch()
	check(dye_before.a > 0.0 and dye_after.is_equal_approx(dye_before) and (not player.has_method("robe_id") or str(player.call("robe_id")) == robe_before), "the robe dye and visuals are intact after arrival")
	check(player.get("invulnerable") == false, "invulnerability is restored after arrival")
	check(player.is_physics_processing() and rig.is_processing() and rig.is_processing_unhandled_input(), "player input and the camera rig are running again")
	var combat := player.get_node_or_null("PlayerCombat")
	if combat:
		check(combat.is_physics_processing() and combat.is_processing_input(), "player combat input is restored")
	var hands := player.get_node_or_null("Interactor")
	if hands:
		check(hands.is_physics_processing(), "the interactor is restored")
	check(not flight.is_in_group("ui_screen") and not flight.visible, "the travel releases the screen lock")
	check(hud.visible == hud_was_visible and minimap.visible == minimap_was_visible and hint_label.visible == hint_was_visible and compass.visible == compass_was_visible, "the HUD, hint, compass and minimap are restored after arrival")
	check(flight.skip_layer == null and flight.skip_hint == null, "the Space: skip line is removed after arrival")
	check(root.get_viewport().get_camera_3d() == old_camera and old_camera.current, "the gameplay camera is current again")
	check(flight.flight_camera == null and flight.get_node_or_null("ArrayTravelCamera") == null and flight.get_children().is_empty(), "the temporary camera is freed and no craft remains on ArrayTravel")
	var rig_off := rig.global_position.distance_to(player.global_position + Vector3.UP * 1.5)
	check(rig_off < 0.5 and absf(float(rig.get("yaw")) - yaw_before) < 0.001, "the camera rig is back on the player with the same yaw (%.2f m)" % rig_off)
	check(absf(ft.fade.modulate.a) < 0.001, "no fade is left on screen")
	check(travelled_events == [str(a0.id)], "travelled fires once with the destination id")
	check(ft.last_toast.contains(str(a0.name)), "arrival shows the array toast (%s)" % ft.last_toast)
	check(not flight.skipped, "the completed travel was not marked skipped")

	# --- 4b. travelling while the player is in their own sword flight ends it cleanly first
	_release_actions()
	player.global_position = ft._ground_point(Vector2(0, 0))
	await _frames(4)
	var own_start_pos := player.global_position
	var own_dismounts: Array = []
	var own_mounts: Array = []
	var on_own_dismount = func(reason: String) -> void: own_dismounts.append(reason)
	var on_own_mount = func() -> void: own_mounts.append(true)
	pflight.mounted.connect(on_own_mount)
	pflight.dismounted.connect(on_own_dismount)
	pflight.call("mount")
	await _frames(25)
	var own_flying: bool = bool(pflight.get("active")) and player.state == "fly" and player.global_position.y > own_start_pos.y + 0.2
	check(own_flying, "the player is flying in their own sword flight before travel")
	var own_mounts_before := own_mounts.size()
	var ok_own: bool = ft.travel_to(str(a1.id))
	check(ok_own and flight.is_flying(), "travel can be started while the player is in their own flight")
	check(own_dismounts.size() == 1 and str(own_dismounts[0]) == "ground", "the player's own flight is dismounted cleanly first (%s)" % str(own_dismounts))
	check(own_mounts.size() == own_mounts_before + 1 and bool(pflight.get("active")) and player.state == "fly" and blade.visible and ptrail.emitting, "the cinematic then mounts the character's flight on its blade")
	flight.set_process(false)
	var qi_own: float = pflight.call("qi")
	for i in 20:
		Input.action_press("fly_down")
		if InputMap.has_action("attack"):
			Input.action_press("attack")
		flight.advance(STEP)
	check(bool(pflight.get("active")) and str(pflight.get("mode")) == "fly" and player.state == "fly" and flight.is_flying(), "descend / plunge inputs do nothing during the travel started from flight")
	check(absf(float(pflight.call("qi")) - qi_own) < 0.25, "no qi is drained while travelling from the player's own flight (%.2f -> %.2f)" % [qi_own, float(pflight.call("qi"))])
	_release_actions()
	var dest1 := ft._ground_point(a1.pos)
	flight.skip()
	await _frames(2)
	check(not flight.is_flying() and flight.skipped and not ft.is_travelling(), "skipping ends the travel at once")
	check(player.global_position.distance_to(dest1) < 0.4, "the arrival is at the target array (%.2f m off)" % player.global_position.distance_to(dest1))
	check(not bool(pflight.get("active")) and player.state != "fly" and not blade.visible, "after arrival from flight the player is not flying and the blade is hidden (%s)" % player.state)
	check(player.global_position.y - _ground(player.global_position.x, player.global_position.z) < 0.2, "the player lands on the ground after travelling from flight")
	check(player.model.visible and absf(player.model.rotation.x) < 0.001 and absf(player.model.rotation.z) < 0.001 and _dye_swatch().is_equal_approx(dye_before), "the robe dye and visuals stay intact when travelling from flight")
	check(root.get_viewport().get_camera_3d() == old_camera and old_camera.current and player.is_physics_processing(), "skipping restores camera, player and input")
	check(player.get("invulnerable") == false and not flight.is_in_group("ui_screen"), "skipping restores invulnerability and the screen lock")
	check(hud.visible and minimap.visible and hint_label.visible and compass.visible and flight.skip_layer == null, "skipping restores the HUD, hint, compass, minimap and removes the skip line")
	check(travelled_events == [str(a0.id), str(a1.id)] and ft.last_toast.contains(str(a1.name)), "skipping still counts as arrival at the array")
	if pflight.mounted.is_connected(on_own_mount):
		pflight.mounted.disconnect(on_own_mount)
	if pflight.dismounted.is_connected(on_own_dismount):
		pflight.dismounted.disconnect(on_own_dismount)

	# --- 5. Space skips the travel too
	var ok3: bool = ft.travel_to(str(a2.id))
	check(ok3 and flight.is_flying(), "a third travel starts")
	flight.set_process(false)
	for i in 24:
		flight.advance(STEP)
	var dest2 := ft._ground_point(a2.pos)
	_key(KEY_SPACE)
	await _frames(2)
	check(not flight.is_flying() and flight.skipped and player.global_position.distance_to(dest2) < 0.4, "Space skips the travel and lands at the target (%.2f m off)" % player.global_position.distance_to(dest2))
	check(root.get_viewport().get_camera_3d() == old_camera and player.is_physics_processing() and flight.get_children().is_empty(), "Space skip restores camera, input and frees the temporary camera")
	check(not bool(pflight.get("active")) and player.state != "fly" and not blade.visible, "Space skip lands the player on the ground, not flying")
	check(hud.visible and minimap.visible and hint_label.visible and compass.visible and flight.skip_layer == null, "Space skip restores the HUD, hint, compass, minimap and removes the skip line")
	check(travelled_events.size() == 3 and travelled_events[2] == str(a2.id), "every skipped travel emits travelled")

	# --- 6. after arrival the pause menu and map can open again
	if pause.has_method("_input"):
		pause._input(_key_event(KEY_P))
	check(pause.visible and paused, "the pause menu opens again after the travel")
	if pause.visible:
		pause.resume()
	await _frames(2)
	check(not paused, "the game resumes after the test")
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	full._input(_key_event(KEY_M))
	check(full.is_open, "the map opens again after the travel")
	full.close()
	await _frames(2)
	check(not paused, "the map closes cleanly after the test")

	_rm(TEST_CFG)
	check(not FileAccess.file_exists(TEST_CFG), "the test cfg file is deleted")
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
