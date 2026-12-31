extends SceneTree
## Qi bar trail tests (fixed-delta DamageBar.advance calls, no wall clock):
##   godot --headless --path . --script res://tests/test_qi_bar.gd

const DT := 1.0 / 60.0
const EPS := 0.001

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(90.0).timeout.connect(func():
		push_error("Qi bar test suite timed out")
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

func _color_dist(a: Color, b: Color) -> float:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)

func _settle(bar: DamageBar) -> void:
	var n := 0
	while bar.busy() and n < 600:
		bar.advance(DT)
		n += 1

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var opts := root.get_node_or_null("Options") as GameOptions
	opts.set_option("colorblind_markers", false, false)

	# --- DamageBar configurable trail colour, orange by default
	var host := Control.new()
	root.add_child(host)
	var b: DamageBar = UiTheme.damage_bar(host, UiTheme.HEALTH, Vector2(200, 10))
	check(b.trail_color() == DamageBar.TRAIL_COLOR and DamageBar.TRAIL_COLOR == Color(1.0, 0.50, 0.06), "DamageBar default trail colour is still damage orange")
	var custom := Color(0.82, 0.97, 0.86)
	var custom_alt := Color(0.90, 1.0, 0.92)
	b.set_trail_color(custom)
	check(b.trail_color() == custom, "set_trail_color configures the normal trail colour (alt falls back to it)")
	opts.set_option("colorblind_markers", true, false)
	b.refresh_options()
	check(b.trail_color() == custom, "single-colour custom trail is kept in colour-blind mode")
	opts.set_option("colorblind_markers", false, false)
	b.set_trail_color(custom, custom_alt)
	opts.set_option("colorblind_markers", true, false)
	b.refresh_options()
	check(b.trail_color() == custom_alt, "set_trail_color takes a colour-blind alternative")
	opts.set_option("colorblind_markers", false, false)
	b.refresh_options()
	check(b.trail_color() == custom, "custom trail returns to normal when colour-blind markers are off")
	b.set_trail_color(DamageBar.TRAIL_COLOR, DamageBar.TRAIL_ALT)
	check(b.trail_color() == DamageBar.TRAIL_COLOR, "DamageBar can be restored to the orange/sky-blue default pair")
	host.free()

	# --- HUD qi row uses DamageBar with a pale jade trail
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	await seconds(0.4)
	var hud: Hud = main.get_node_or_null("HUD") as Hud
	check(hud != null and hud.qi_bar is DamageBar, "HUD qi_bar is a DamageBar (ProgressBar subtype)")
	if hud == null or not (hud.qi_bar is DamageBar):
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	var v := Game.vitals()
	v.set_process(false)
	var bar: DamageBar = hud.qi_bar
	check(hud.health_bar.trail_color() == DamageBar.TRAIL_COLOR, "HP bar keeps the orange damage trail")
	check(bar.trail_color() == Hud.QI_TRAIL, "Qi bar trail is pale jade")
	check(_color_dist(Hud.QI_TRAIL, DamageBar.TRAIL_COLOR) > 0.5 and _color_dist(Hud.QI_TRAIL, DamageBar.TRAIL_ALT) > 0.35, "Pale jade trail is clearly unlike the damage orange and its colour-blind blue")
	check(_color_dist(Hud.QI_TRAIL, Hud.QI_COLOR) > 0.35 and Hud.QI_TRAIL.get_luminance() > Hud.QI_COLOR.get_luminance() + 0.15, "Pale jade trail contrasts with the jade qi fill by hue and lightness")
	opts.set_option("colorblind_markers", true, false)
	check(bar.trail_color() == Hud.QI_TRAIL_ALT and _color_dist(bar.trail_color(), Hud.QI_COLOR) > 0.35 and _color_dist(bar.trail_color(), DamageBar.TRAIL_COLOR) > 0.5, "Qi trail follows colour-blind mode and stays clearly unlike damage orange")
	opts.set_option("colorblind_markers", false, false)
	check(bar.trail_color() == Hud.QI_TRAIL, "Qi trail restores to pale jade when colour-blind markers are off")

	# --- load: first value snaps, no false trail, idle
	check(is_equal_approx(bar.value, 100.0) and is_equal_approx(bar.trail, 100.0) and is_equal_approx(bar.max_value, 100.0) and not bar.busy() and not bar.is_processing(), "First qi value snaps to 100 with no trail and no processing")

	# --- spend: fill drops at once, pale jade trail holds then slides down
	v.qi = 100.0
	v.max_qi = 100.0
	v.changed.emit()
	v.qi_changed.emit(100.0, 100.0)
	_settle(bar)
	check(not bar.busy() and not bar.is_processing() and is_equal_approx(bar.value, 100.0), "Qi bar idle at full after setup")
	var spent := v.spend_qi(40.0)
	check(spent and is_equal_approx(bar.value, 60.0) and is_equal_approx(bar.trail, 100.0) and bar.busy() and bar.is_processing(), "Spend sets fill to 60 at once and shows the spent part as a trail from 100")
	check(hud.qi_value.text == "60", "Qi label updates to 60 at once")
	var t := 0.0
	var mono := true
	var above := true
	var prev := bar.trail
	while t < 0.19:
		bar.advance(0.02)
		t += 0.02
		if bar.trail > prev + 1e-4:
			mono = false
		if bar.trail < bar.value - 1e-4:
			above = false
		prev = bar.trail
	check(is_equal_approx(bar.trail, 100.0), "Pale jade trail holds during the brief hold (trail %.2f at %.2f s)" % [bar.trail, t])
	var slide_start := t
	while bar.busy() and t < 2.0:
		bar.advance(0.01)
		t += 0.01
		if bar.trail > prev + 1e-4:
			mono = false
		if bar.trail < bar.value - 1e-4:
			above = false
		prev = bar.trail
	var slide_time := t - slide_start
	check(mono and above, "Spent-qi trail is monotonic non-increasing and never below the fill")
	check(is_equal_approx(bar.trail, 60.0) and is_equal_approx(bar.value, 60.0) and not bar.busy(), "Spent-qi trail settles at the new level (60)")
	check(slide_time >= 0.30 and slide_time <= 0.50, "Trail slides in after the hold (%.2f s)" % slide_time)
	check(not bar.is_processing(), "Qi bar stops processing once settled after a spend")

	# --- regen ticks: slide up smoothly, no trail, no restarting jitter
	v.qi = 50.0
	v.qi_changed.emit(50.0, 100.0)
	_settle(bar)
	check(is_equal_approx(bar.value, 50.0) and is_equal_approx(bar.trail, 50.0) and not bar.busy(), "Qi bar snaps to 50 before regen test")
	var q := 50.0
	var regen_mono := true
	var regen_no_trail := true
	var prev_val := bar.value
	var prev_inc := -1.0
	var jitter := 0.0
	var warm := 0
	var regen_steps := 420
	for i in regen_steps:
		var step := minf(8.0 * DT, 100.0 - q)
		q += step
		v.qi = q
		v.qi_changed.emit(q, 100.0)
		bar.advance(DT)
		var inc := bar.value - prev_val
		if bar.value < prev_val - 1e-5:
			regen_mono = false
		if bar.trail > bar.value + 1e-4:
			regen_no_trail = false
		if warm > 20 and inc > 0.0:
			if prev_inc > 0.0 and inc < prev_inc - 0.03:
				jitter = maxf(jitter, prev_inc - inc)
		if inc > 0.0:
			prev_inc = inc
			warm += 1
		prev_val = bar.value
	check(regen_mono, "Regen ticks move the fill monotonically upward")
	check(regen_no_trail, "Regen shows no trail (trail stays on the fill)")
	check(jitter <= 0.03, "Regen has no restarting jitter (max upward deceleration %.4f qi/tick)" % jitter)
	check(bar.value > 99.0, "Regen fill tracks the rising qi closely (at %.2f after %.1f s)" % [bar.value, regen_steps * DT])
	var tail := 0
	while bar.busy() and tail < 120:
		bar.advance(DT)
		tail += 1
	check(is_equal_approx(bar.value, 100.0) and is_equal_approx(bar.trail, 100.0) and not bar.busy() and not bar.is_processing(), "Regen settles at max qi with no trail and no per-frame work")

	# --- failed cast for lack of qi: no animation at all
	v.qi = 10.0
	v.qi_changed.emit(10.0, 100.0)
	_settle(bar)
	var before := bar.value
	var failed := v.spend_qi(50.0)
	check(not failed and is_equal_approx(v.qi, 10.0) and is_equal_approx(bar.value, before) and is_equal_approx(bar.trail, before) and not bar.busy() and not bar.is_processing(), "Failed cast for lack of qi leaves the bar still and idle, no trail")

	# --- load snaps any direct drop with no false trail
	v.qi = 80.0
	v.qi_changed.emit(80.0, 100.0)
	_settle(bar)
	v.qi = 25.0
	v.changed.emit()
	v.qi_changed.emit(25.0, 100.0)
	check(bar.busy() and bar.trail > bar.value, "Direct qi drop before the load notice looks like a spend")
	hud.show_save("loaded")
	check(is_equal_approx(bar.value, 25.0) and is_equal_approx(bar.trail, 25.0) and not bar.busy() and not bar.is_processing(), "Load snaps the qi bar to 25 with no false trail")

	# --- new max qi: snaps at once, no false trail
	v.max_qi = 200.0
	v.qi = 150.0
	v.changed.emit()
	v.qi_changed.emit(150.0, 200.0)
	check(is_equal_approx(bar.max_value, 200.0) and is_equal_approx(bar.value, 150.0) and is_equal_approx(bar.trail, 150.0) and not bar.busy() and not bar.is_processing(), "New max qi snaps to 150/200 with no false trail")
	v.max_qi = 100.0
	v.qi = 100.0
	v.changed.emit()
	v.qi_changed.emit(100.0, 100.0)
	check(is_equal_approx(bar.value, 100.0) and is_equal_approx(bar.trail, 100.0) and not bar.busy(), "Lower max qi snaps back to 100/100")

	# --- respawn after death snaps to full
	v.spend_qi(70.0)
	_settle(bar)
	check(is_equal_approx(bar.value, 30.0) and not bar.busy(), "Bar at 30 before death")
	v.damage(1000.0)
	check(v.dead, "Player died for respawn test")
	v.reset()
	check(is_equal_approx(bar.value, 100.0) and is_equal_approx(bar.trail, 100.0) and not bar.busy() and not bar.is_processing(), "Respawn snaps qi to full with no trail")

	# --- Amendment 1: a large real refill (60 points to full) slides like any gain
	v.qi = 40.0
	v.qi_changed.emit(40.0, 100.0)
	_settle(bar)
	check(is_equal_approx(bar.value, 40.0) and not bar.busy(), "Bar at 40 before a large refill")
	v.restore_qi(60.0)
	check(is_equal_approx(bar.value, 40.0) and is_equal_approx(bar.trail, 40.0) and bar.busy() and bar.is_processing(), "A 60-point refill to full starts sliding from 40, no snap and no trail")
	bar.advance(DT)
	check(bar.value > 40.0 and bar.value < 100.0 and is_equal_approx(bar.trail, bar.value), "Large refill fill moves up smoothly with trail on the fill (value %.1f)" % bar.value)
	var refill_mono := true
	var refill_no_trail := true
	var refill_prev := bar.value
	var refill_t := DT
	while bar.busy() and refill_t < 2.0:
		bar.advance(DT)
		refill_t += DT
		if bar.value < refill_prev - 1e-4:
			refill_mono = false
		if bar.trail > bar.value + 1e-4:
			refill_no_trail = false
		refill_prev = bar.value
	check(refill_mono and refill_no_trail and is_equal_approx(bar.value, 100.0) and is_equal_approx(bar.trail, 100.0) and not bar.busy() and not bar.is_processing(), "Large refill slides monotonically up to 100 with no trail and settles idle (%.2f s)" % refill_t)
	v.reset()

	if main:
		main.queue_free()
		await frames(2)

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
