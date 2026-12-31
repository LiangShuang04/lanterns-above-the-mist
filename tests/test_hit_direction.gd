extends SceneTree
## Hit-direction indicator tests (story 006), fixed-delta where it matters:
##   godot --headless --path . --script res://tests/test_hit_direction.gd
## Uses the real Vitals and Options autoloads; the arcs are stepped by hand (set_process(false)
## plus direct _process(dt) calls) so fade and lifetime are deterministic.

const DT := 1.0 / 60.0
const TOL_DEG := 5.0

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(90.0).timeout.connect(func():
		push_error("Hit direction test suite timed out")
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

func seconds(t: float) -> void:
	await create_timer(t, true).timeout
	await process_frame

func _close(got: float, expected: float) -> bool:
	return absf(rad_to_deg(angle_difference(deg_to_rad(got), deg_to_rad(expected)))) <= TOL_DEG

## Points the camera rig at `yaw` radians and lets the basis settle.
func _aim(main: Node, yaw: float) -> void:
	var rig := main.get_node("Player/CameraRig")
	rig.set("yaw", yaw)
	await frames(2)

## One hurt from `dir` (world offset from the player) with the given damage; the caller
## stops processing first so arcs never age on their own.
func _hurt(v: Node, player: Node3D, dir: Vector3, amount: float) -> void:
	v.health = 100.0
	v.damage(amount, player.global_position + dir)

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	await seconds(0.4)
	var hud: Hud = main.get_node("HUD")
	var player: Node3D = main.get_node("Player")
	var v := Game.vitals()
	var hd := HitDirection.attach(hud)
	check(hd != null and hd.get_parent() == hud.root, "attach adds the indicator under hud.root")
	check(HitDirection.attach(hud) == hd, "attach is idempotent")
	await frames(1)
	check(hd.anchor_left == 0.0 and hd.anchor_top == 0.0 and hd.anchor_right == 1.0 and hd.anchor_bottom == 1.0
			and hd.mouse_filter == Control.MOUSE_FILTER_IGNORE, "full-rect, mouse-ignoring Control")
	check(is_equal_approx(hd.size.x, hud.root.size.x) and is_equal_approx(hd.size.y, hud.root.size.y), "fills the root (%s vs %s)" % [str(hd.size), str(hud.root.size)])
	check(not hd.is_processing() and hd.active_count() == 0, "idle at attach: no arcs, no processing")

	# --- AC-1: right / left / behind / front, relative to the camera yaw, within 5 degrees
	await _aim(main, 0.0)
	for case in [["right", Vector3(12, 0, 0), 90.0], ["left", Vector3(-12, 0, 0), -90.0],
			["behind", Vector3(0, 0, 12), 180.0], ["front", Vector3(0, 0, -12), 0.0]]:
		hd.clear_all()
		hd.set_process(false)
		_hurt(v, player, case[1], 20.0)
		check(hd.active_count() == 1, "hit from the %s: one arc" % case[0])
		check(_close(hd.arc_angle(0), case[2]), "arc from the %s sits at %.0f degrees (got %.1f, within %.0f)" % [case[0], case[2], hd.arc_angle(0), TOL_DEG])
	# a rotated camera: the same world source lands elsewhere on the ring
	await _aim(main, deg_to_rad(90.0))
	hd.clear_all()
	hd.set_process(false)
	_hurt(v, player, Vector3(0, 0, -12), 20.0)   # world -Z is to the right of a camera facing -X
	check(_close(hd.arc_angle(0), 90.0), "camera yaw 90: world -Z reads right (got %.1f)" % hd.arc_angle(0))
	_hurt(v, player, Vector3(-12, 0, 0), 20.0)   # world -X is straight ahead of it
	check(_close(hd.arc_angle(1), 0.0), "camera yaw 90: world -X reads front (got %.1f)" % hd.arc_angle(1))
	# keeps pointing at the source as the camera turns (arc stored in world space)
	hd.clear_all()
	hd.set_process(false)
	await _aim(main, 0.0)
	_hurt(v, player, Vector3(12, 0, 0), 20.0)
	check(_close(hd.arc_angle(0), 90.0), "arc from the right at yaw 0 (got %.1f)" % hd.arc_angle(0))
	await _aim(main, deg_to_rad(90.0))
	check(_close(hd.arc_angle(0), 180.0), "same arc follows to behind as the camera turns left (got %.1f)" % hd.arc_angle(0))

	# --- AC-2: fade in under 0.05 s, gone after about 1.2 s, bigger hits thicker, max 4, refresh
	hd.clear_all()
	hd.set_process(false)
	_hurt(v, player, Vector3(12, 0, 0), 20.0)
	check(hd.is_processing(), "a hit wakes processing")
	hd.set_process(false)
	check(is_equal_approx(hd.arc_alpha(0), 0.0), "arc starts at alpha 0")
	hd._process(0.02)
	check(hd.arc_alpha(0) > 0.0 and hd.arc_alpha(0) < 1.0, "alpha rising mid fade-in (%.2f at 0.02 s)" % hd.arc_alpha(0))
	hd._process(0.02)
	check(is_equal_approx(hd.arc_alpha(0), 1.0), "full alpha at 0.04 s (fade-in under 0.05 s)")
	hd._process(0.66)
	check(hd.arc_alpha(0) > 0.99, "still full at 0.70 s")
	hd._process(0.25)
	check(is_equal_approx(hd.arc_alpha(0), 0.5), "half faded at 0.95 s (%.2f)" % hd.arc_alpha(0))
	hd._process(0.30)
	check(hd.active_count() == 0, "gone after 1.2 s")
	check(not hd.is_processing(), "processing stops once idle again")
	hd.clear_all()
	hd.set_process(false)
	_hurt(v, player, Vector3(12, 0, 0), 6.0)
	var thin := hd.arc_thickness(0)
	hd.clear_all()
	hd.set_process(false)
	_hurt(v, player, Vector3(12, 0, 0), 60.0)
	var thick := hd.arc_thickness(0)
	check(thick > thin and is_equal_approx(thin, HitDirection.THICK_MIN + 6.0 * HitDirection.THICK_PER_POINT)
			and is_equal_approx(thick, HitDirection.THICK_MAX), "bigger hits are thicker (%.1f -> %.1f px)" % [thin, thick])
	hd.clear_all()
	hd.set_process(false)
	for d in [Vector3(0, 0, -12), Vector3(12, 0, 0), Vector3(0, 0, 12), Vector3(-12, 0, 0)]:
		_hurt(v, player, d, 10.0)
	check(hd.active_count() == HitDirection.MAX_ARCS, "four hits from four sides: %d arcs" % hd.active_count())
	hd._process(0.1)
	_hurt(v, player, Vector3(9, 0, -9), 10.0)
	check(hd.active_count() == HitDirection.MAX_ARCS, "a fifth hit from a new side does not exceed %d" % HitDirection.MAX_ARCS)
	var angles: Array[float] = []
	for i in hd.active_count():
		angles.append(hd.arc_angle(i))
	check(not angles.any(func(a: float): return _close(a, 90.0)), "the oldest arc was replaced (angles %s)" % str(angles))
	hd.clear_all()
	hd.set_process(false)
	_hurt(v, player, Vector3(12, 0, 0), 10.0)
	hd._process(0.3)
	_hurt(v, player, Vector3(11.8, 0, 2.1), 10.0)
	check(hd.active_count() == 1, "a hit from the same direction refreshes one arc")
	check(hd.arc_age(0) < 0.001, "the refresh restarts the arc's life (age %.3f)" % hd.arc_age(0))

	# --- AC-3: Vector3.INF draws nothing; death and respawn clear all
	hd.clear_all()
	hd.set_process(false)
	v.health = 100.0
	v.damage(10.0, Vector3.INF)
	check(hd.active_count() == 0 and not hd.is_processing(), "from = Vector3.INF draws nothing (survival damage ignored)")
	hd.clear_all()
	hd.set_process(false)
	v.health = 100.0
	v.damage(20.0, player.global_position + Vector3(12, 0, 0))
	check(hd.active_count() == 1, "an arc is up before the killing blow")
	v.health = 5.0
	v.damage(50.0, player.global_position + Vector3(0, 0, 12))
	check(v.dead, "vitals report dead")
	check(hd.active_count() == 0, "death clears every arc")
	v.reset()
	check(not v.dead and hd.active_count() == 0 and not hd.is_processing(), "respawn leaves the screen clear")

	# --- AC-4: clear of crosshair and bars at 1280x720 and 1920x1080; marker colour respected
	for size in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.size = size
		await frames(6)
		var blocked: Array[String] = []
		var s := hud.root.scale.x
		var center := hd.size * 0.5
		var inner := hd.ring_radius() - HitDirection.THICK_MAX * 0.5 - HitDirection.INK_EDGE
		var outer := hd.ring_radius() + HitDirection.THICK_MAX * 0.5 + HitDirection.INK_EDGE
		var hd_origin := hd.get_global_rect().position
		for item in [["crosshair", hud.crosshair], ["vitals", hud.vitals_panel], ["hotbar", hud.hotbar],
				["compass", hud.compass], ["equipment", hud.equipment], ["tracker", hud.tracker], ["radio", hud.radio]]:
			var c: Control = item[1]
			if c == null:
				continue
			var gr: Rect2 = c.get_global_rect()
			var r := Rect2((gr.position - hd_origin) / s, gr.size / s)
			if item[0] == "crosshair":
				r = r.grow(14.0)   # it draws a 12 px mark around its anchor point
			else:
				r = r.grow(4.0)
			var d := _rect_range(center, r)
			if d.x <= outer and d.y >= inner:
				blocked.append(str(item[0]))
		check(blocked.is_empty(), "%dx%d: the ring (inner %.0f, outer %.0f) stays clear of %s" % [size.x, size.y, inner, outer, "all bars and the crosshair" if blocked.is_empty() else str(blocked)])
	root.size = Vector2i(1280, 720)
	await frames(4)
	var opts := GameOptions.instance()
	if opts != null:
		opts.set_option("colorblind_markers", false, false)
		var normal := hd.arc_color()
		opts.set_option("colorblind_markers", true, false)
		var cb := hd.arc_color()
		check(normal == HitDirection.ARC_COLOR and cb != normal, "respects GameOptions.marker_color (%s -> %s)" % [str(normal), str(cb)])
		opts.set_option("colorblind_markers", false, false)
	else:
		check(hd.arc_color() == HitDirection.ARC_COLOR, "no Options autoload: marker colour unchanged")

	# --- cleanup so later suites see fresh vitals
	hd.clear_all()
	v.reset()
	if current_scene:
		current_scene.queue_free()
	await frames(5)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

## (min, max) distance from `center` to any point of rect `r`.
func _rect_range(center: Vector2, r: Rect2) -> Vector2:
	var min_d := 0.0
	if not r.has_point(center):
		var clamped := Vector2(clampf(center.x, r.position.x, r.end.x), clampf(center.y, r.position.y, r.end.y))
		min_d = center.distance_to(clamped)
	var max_d := 0.0
	for corner in [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]:
		max_d = maxf(max_d, center.distance_to(corner))
	return Vector2(min_d, max_d)