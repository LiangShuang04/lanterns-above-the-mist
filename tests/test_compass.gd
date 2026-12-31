extends SceneTree
## Compass heading tests: godot --headless --path . --script res://tests/test_compass.gd
## The compass strip follows the player's body (model), smoothed like the minimap, never the camera.

var failures := 0
const DT := 1.0 / 60.0

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		failures += 1
		print("FAIL ", what)

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("compass test suite timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _deg(d: float) -> float:
	return deg_to_rad(d)

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(10)
	var hud := main.get_node_or_null("HUD") as Hud
	var mini := main.get_node_or_null("Minimap") as Minimap
	var player := main.get_node_or_null("Player") as CharacterBody3D
	check(hud != null and mini != null and player != null, "HUD, minimap and player exist")
	if hud == null or mini == null or player == null:
		quit(1)
		return
	var compass := hud.compass
	var model := player.get_node_or_null("Model") as Node3D
	var rig = player.get_node_or_null("CameraRig")
	check(compass != null and model != null and rig != null, "compass, player model and camera rig exist")
	if compass == null or model == null or rig == null:
		quit(1)
		return

	# Deterministic stepping: drive both the HUD and the minimap by hand, fixed delta.
	hud.set_process(false)
	mini.set_process(false)

	# --- initial snap to the body (north)
	model.rotation.y = 0.0
	rig.yaw = 0.0
	hud._has_heading = false
	mini._has_heading = false
	hud._process(DT)
	mini._follow(DT)
	check(absf(angle_difference(compass.heading, 0.0)) < 1e-5, "compass first frame snaps to the body facing north (%.5f)" % compass.heading)

	# --- AC-1: camera turned 180 degrees while the player stands still
	var h0 := compass.heading
	var m0 := mini.heading
	rig.yaw = PI
	for i in 90:
		hud._process(DT)
		mini._follow(DT)
	check(absf(angle_difference(compass.heading, h0)) < 1e-6, "AC-1 camera turn leaves compass heading unchanged (%.6f)" % compass.heading)
	check(absf(angle_difference(mini.heading, m0)) < 1e-6, "AC-1 camera turn leaves minimap heading unchanged")
	rig.yaw = -PI * 0.5
	for i in 30:
		hud._process(DT)
		mini._follow(DT)
	check(absf(angle_difference(compass.heading, h0)) < 1e-6, "AC-1 any camera yaw leaves compass heading unchanged")
	rig.yaw = 0.0
	hud._process(DT)
	mini._follow(DT)

	# --- AC-2: body turns east, eased (no jump on one frame) and converges
	model.rotation.y = -PI * 0.5  # body faces east (heading +90 deg)
	hud._process(DT)
	mini._follow(DT)
	var first := compass.heading
	check(first > 0.0 and first < PI * 0.5 - 0.05, "AC-2 a body turn eases in instead of snapping (%.4f)" % first)
	var max_diff := absf(angle_difference(compass.heading, mini.heading))
	for i in 180:
		hud._process(DT)
		mini._follow(DT)
		max_diff = maxf(max_diff, absf(angle_difference(compass.heading, mini.heading)))
	check(absf(angle_difference(compass.heading, PI * 0.5)) < 0.005, "AC-2 compass converges on the body facing (%.4f)" % compass.heading)
	check(max_diff <= deg_to_rad(2.0), "AC-3 compass and minimap agree while turning (max %.4f deg)" % rad_to_deg(max_diff))

	# --- AC-2: 350 -> 10 degrees takes the short way through 0 (north)
	var start_h := _deg(350.0)
	var end_h := _deg(10.0)
	var arc := angle_difference(start_h, end_h)  # +20 deg
	model.rotation.y = -start_h
	hud._has_heading = false
	mini._has_heading = false
	hud._process(DT)
	mini._follow(DT)
	check(absf(angle_difference(compass.heading, start_h)) < 1e-4, "AC-2 starts at 350 deg (%.4f)" % compass.heading)
	model.rotation.y = -end_h
	var prev := compass.heading
	var total := 0.0
	var max_step := 0.0
	var off_arc := false
	var crossed_zero := false
	var turn_diff := absf(angle_difference(compass.heading, mini.heading))
	var dt := 0.02
	for i in 400:
		hud._process(dt)
		mini._follow(dt)
		var d := angle_difference(prev, compass.heading)
		total += d
		max_step = maxf(max_step, absf(d))
		var rel := angle_difference(start_h, compass.heading)
		if rel < -1e-4 or rel > arc + 1e-4:
			off_arc = true
		if absf(compass.heading) < 0.02:
			crossed_zero = true
		turn_diff = maxf(turn_diff, absf(angle_difference(compass.heading, mini.heading)))
		prev = compass.heading
	check(not off_arc, "AC-2 every intermediate stays on the short arc (total %.4f of %.4f)" % [total, arc])
	check(crossed_zero, "AC-2 the turn 350 -> 10 passes through 0 (north)")
	check(max_step < 0.25, "AC-2 no jump on one frame across north (max step %.4f rad)" % max_step)
	check(absf(total - arc) < 1e-3, "AC-2 the turn crosses north the short way (%.4f rad)" % total)
	check(absf(angle_difference(compass.heading, end_h)) < 0.005, "AC-2 settles at 10 deg (%.4f)" % compass.heading)
	check(turn_diff <= deg_to_rad(2.0), "AC-3 compass and minimap agree while turning across north (max %.4f deg)" % rad_to_deg(turn_diff))

	# --- AC-3: settled agreement at an arbitrary heading
	model.rotation.y = -_deg(217.0)
	for i in 180:
		hud._process(DT)
		mini._follow(DT)
	var settled_diff := absf(angle_difference(compass.heading, mini.heading))
	check(settled_diff <= deg_to_rad(2.0), "AC-3 compass and minimap agree when settled (%.4f deg)" % rad_to_deg(settled_diff))

	# --- AC-4: marks sit relative to the compass heading
	model.rotation.y = 0.0
	hud._has_heading = false
	mini._has_heading = false
	hud._process(DT)
	mini._follow(DT)
	var mid := compass.size.x * 0.5
	check(compass.size.x > 0.0 and absf(angle_difference(compass.heading, 0.0)) < 1e-5, "AC-4 facing north with a laid-out strip (w %.0f)" % compass.size.x)
	var east := Landmarks.Mark.new()
	east.name = "East Mark"
	east.site = true
	east.bearing = PI * 0.5
	compass.marks.append(east)
	check(compass.mark_x(PI * 0.5) > mid, "AC-4 a mark due east sits right of centre when facing north (x %.1f > %.1f)" % [compass.mark_x(PI * 0.5), mid])
	var ne := PI * 0.25
	check(compass.mark_x(ne) > mid and compass.mark_x(ne) < compass.size.x, "AC-4 a north-east mark sits in the right half of the strip (x %.1f)" % compass.mark_x(ne))
	check(compass.mark_x(-ne) < mid and compass.mark_x(-ne) > 0.0, "AC-4 a north-west mark sits in the left half of the strip (x %.1f)" % compass.mark_x(-ne))
	# after the body faces east the same mark is ahead (centre) and NE moves to the left
	model.rotation.y = -PI * 0.5
	for i in 180:
		hud._process(DT)
		mini._follow(DT)
	check(absf(compass.mark_x(PI * 0.5) - mid) < 1.0, "AC-4 facing east puts the east mark at centre (x %.1f)" % compass.mark_x(PI * 0.5))
	check(compass.mark_x(ne) < mid, "AC-4 facing east moves the north-east mark left of centre (x %.1f)" % compass.mark_x(ne))
	compass.marks.erase(east)

	# --- AC-5: no usable facing / no player keeps the last heading, no errors
	var kept := compass.heading
	hud._compass_player = null
	hud._process(DT)
	check(absf(angle_difference(compass.heading, kept)) < 1e-6, "AC-5 no player keeps the last heading (%.4f)" % compass.heading)
	hud._compass_player = player
	model.rotation.x = PI * 0.5  # body pitched vertical: forward vector has no horizontal part
	hud._process(DT)
	check(absf(angle_difference(compass.heading, kept)) < 1e-6, "AC-5 no horizontal facing keeps the last heading (%.4f)" % compass.heading)
	model.rotation.x = 0.0
	hud._process(DT)
	check(absf(angle_difference(compass.heading, kept)) < 1e-6, "AC-5 heading resumes smoothly when the facing returns (%.4f)" % compass.heading)

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
