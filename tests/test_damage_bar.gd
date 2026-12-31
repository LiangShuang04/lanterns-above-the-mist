extends SceneTree
## DamageBar / EnemyBars damage-trail tests (fixed-delta step() calls, no wall clock):
##   godot --headless --path . --script res://tests/test_damage_bar.gd

const DT := 1.0 / 60.0
const EPS := 0.001

const FAKE_ENEMY := """extends Node3D
signal barked(enemy, text: String)
signal died(enemy)
var enemy_id := "test_beast"
var health := 100.0
var max_health := 100.0
var elite: Variant = false
func _ready() -> void:
	add_to_group("enemy")
"""

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(90.0).timeout.connect(func():
		push_error("Damage bar test suite timed out")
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

func _pump(bars: EnemyBars, dt: float) -> void:
	bars._process(dt)
	for w in bars.widgets:
		w.bar.set_process(false)
		w.bar.advance(dt)

func _fake_enemy(parent: Node, name: String, pos: Vector3, script: GDScript) -> Node3D:
	var e := Node3D.new()
	e.set_script(script)
	e.name = name
	parent.add_child(e)
	e.global_position = pos
	return e

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var opts := root.get_node_or_null("Options") as GameOptions
	opts.set_option("colorblind_markers", false, false)

	# --- UiTheme.damage_bar helper and colours
	var host := Control.new()
	root.add_child(host)
	var b: DamageBar = UiTheme.damage_bar(host, UiTheme.HEALTH, Vector2(200, 10))
	check(b is ProgressBar and not b.show_percentage and b.max_value == 100.0 and b.mouse_filter == Control.MOUSE_FILTER_IGNORE, "UiTheme.damage_bar makes a DamageBar styled like UiTheme.bar")
	var fill_col: Color = (b.get_theme_stylebox("fill") as StyleBoxFlat).bg_color
	check(fill_col == UiTheme.HEALTH, "Damage bar carries its fill colour")
	check(_color_dist(DamageBar.TRAIL_COLOR, UiTheme.HEALTH) > 0.35 and _color_dist(DamageBar.TRAIL_COLOR, UiTheme.WARM) > 0.35, "Orange trail is clearly different from red health and pale-gold elite")

	# --- single hit: value at once, hold 0.2 s, ease-out slide 0.35-0.5 s, monotonic
	b.set_health(100.0, 100.0, true)
	check(is_equal_approx(b.value, 100.0) and is_equal_approx(b.trail, 100.0) and not b.busy(), "First set_health snaps to full and idle")
	b.set_health(60.0, 100.0)
	check(is_equal_approx(b.value, 60.0) and is_equal_approx(b.trail, 100.0) and b.busy(), "Hit sets value at once, lost part is orange at once, busy")
	var t := 0.0
	var mono := true
	var above := true
	var prev := b.trail
	while t < 0.19:
		b.advance(0.02)
		t += 0.02
		if b.trail > prev + 1e-4:
			mono = false
		if b.trail < b.value - 1e-4:
			above = false
		prev = b.trail
	check(is_equal_approx(b.trail, 100.0), "Orange block holds during the 0.2 s hold (trail %.2f at %.2f s)" % [b.trail, t])
	var drain_start := t
	while b.busy() and t < 2.0:
		b.advance(0.01)
		t += 0.01
		if b.trail > prev + 1e-4:
			mono = false
		if b.trail < b.value - 1e-4:
			above = false
		prev = b.trail
	var slide_time := t - drain_start
	check(is_equal_approx(b.trail, 60.0) and is_equal_approx(b.value, 60.0) and not b.busy(), "Single hit settles with trail == value")
	check(mono and above, "trail is monotonic non-increasing and never below value")
	check(slide_time >= 0.33 and slide_time <= 0.48, "Slide eases out in 0.35-0.5 s after the hold (%.2f s)" % slide_time)

	# --- bigger hits take slightly longer
	var b_small: DamageBar = UiTheme.damage_bar(host, UiTheme.HEALTH, Vector2(100, 8))
	var b_big: DamageBar = UiTheme.damage_bar(host, UiTheme.HEALTH, Vector2(100, 8))
	b_small.set_health(100.0, 100.0, true)
	b_big.set_health(100.0, 100.0, true)
	b_small.set_health(90.0, 100.0)
	b_big.set_health(10.0, 100.0)
	var ts := 0.0
	var tb := 0.0
	while b_small.busy() or b_big.busy():
		if b_small.busy():
			b_small.advance(0.01)
			ts += 0.01
		if b_big.busy():
			b_big.advance(0.01)
			tb += 0.01
	check(tb > ts and tb <= 0.62, "Bigger hit slides slightly longer (%.2f s vs %.2f s)" % [tb, ts])

	# --- stacked hits: extends from where it is, never snaps back or restarts
	var s: DamageBar = UiTheme.damage_bar(host, UiTheme.HEALTH, Vector2(100, 8))
	s.set_health(100.0, 100.0, true)
	s.set_health(80.0, 100.0)
	s.advance(0.1)
	s.set_health(50.0, 100.0)
	check(is_equal_approx(s.trail, 100.0) and is_equal_approx(s.value, 50.0), "Second hit during hold extends the block, trail stays at 100")
	s.advance(0.2)
	s.advance(0.1)
	var mid_trail := s.trail
	check(mid_trail < 100.0 and mid_trail > 50.0, "Block starts sliding after a burst of hits (trail %.1f)" % mid_trail)
	s.set_health(30.0, 100.0)
	check(s.trail <= mid_trail + 1e-4 and s.trail >= 30.0 - 1e-4 and is_equal_approx(s.value, 30.0), "Hit mid-slide keeps trail from jumping back and stays >= value")
	var s_mono := true
	var s_above := true
	var s_prev := s.trail
	var s_t := 0.0
	while s.busy() and s_t < 2.0:
		s.advance(DT)
		s_t += DT
		if s.trail > s_prev + 1e-4:
			s_mono = false
		if s.trail < s.value - 1e-4:
			s_above = false
		s_prev = s.trail
	check(is_equal_approx(s.trail, 30.0) and not s.busy() and s_mono and s_above, "Stacked damage drains cleanly to 30")

	# --- hit late in a slide: trail stays put, the new chunk is visible, no jump
	var lj: DamageBar = UiTheme.damage_bar(host, UiTheme.HEALTH, Vector2(100, 8))
	lj.set_health(100.0, 100.0, true)
	lj.set_health(50.0, 100.0)
	lj.advance(0.2)
	lj.advance(0.25)
	var lj_before := lj.trail
	check(lj.busy() and lj_before > 50.0 and lj_before < 56.0, "Late in the slide (trail %.2f)" % lj_before)
	lj.set_health(20.0, 100.0)
	check(is_equal_approx(lj.trail, lj_before) and is_equal_approx(lj.value, 20.0) and lj.trail - lj.value > 30.0, "Hit late in slide keeps the trail exactly and shows the new chunk")
	lj.advance(DT)
	check(absf(lj.trail - lj_before) < 0.02, "Next 1/60 step after a late hit moves the trail only a tiny amount (%.3f)" % (lj.trail - lj_before))
	var lj_prev := lj.trail
	var lj_ok := true
	var lj_t := 0.0
	while lj.busy() and lj_t < 2.0:
		lj.advance(DT)
		lj_t += DT
		if lj.trail > lj_prev + 1e-4 or lj.trail < lj.value - 1e-4:
			lj_ok = false
		lj_prev = lj.trail
	check(lj_ok and is_equal_approx(lj.trail, 20.0) and not lj.busy(), "Late-hit bar drains monotonically from the old trail to 20")

	# --- constant small hits (fire / multi-hit) drain even under constant damage
	var c: DamageBar = UiTheme.damage_bar(host, UiTheme.HEALTH, Vector2(100, 8))
	c.set_health(100.0, 100.0, true)
	var c_hp := 100.0
	var c_mono := true
	var c_above := true
	var c_prev := c.trail
	for i in 40:
		c.set_health(c_hp, 100.0)
		c.advance(0.05)
		c_hp -= 0.5
		if c.trail > c_prev + 1e-4:
			c_mono = false
		if c.trail < c.value - 1e-4:
			c_above = false
		c_prev = c.trail
	check(c.trail < 92.0 and c_mono and c_above, "Constant small hits grow one block that keeps draining (trail %.1f, health %.1f)" % [c.trail, c.value])
	var c_t := 0.0
	while c.busy() and c_t < 2.0:
		c.advance(DT)
		c_t += DT
		if c.trail > c_prev + 1e-4:
			c_mono = false
		if c.trail < c.value - 1e-4:
			c_above = false
		c_prev = c.trail
	check(is_equal_approx(c.trail, c.value) and not c.busy() and c_mono and c_above, "Constant-hit block drains to the new health once hits stop")

	# --- heal: fill slides up smoothly, no orange; heal mid-slide keeps trail >= value
	var h: DamageBar = UiTheme.damage_bar(host, UiTheme.HEALTH, Vector2(100, 8))
	h.set_health(100.0, 100.0, true)
	check(not h.busy() and is_equal_approx(h.trail, h.value), "Idle bar trail == value")
	h.set_health(50.0, 100.0)
	h.advance(0.3)
	var trail_before_heal := h.trail
	check(trail_before_heal > 50.0, "Mid-slide before heal (trail %.1f)" % trail_before_heal)
	h.set_health(80.0, 100.0)
	h.advance(0.05)
	check(h.value > 50.0 and h.value < 80.0, "Heal slides the fill up instead of jumping (value %.1f)" % h.value)
	var h_ok := h.trail >= h.value - 1e-4 and h.trail <= maxf(trail_before_heal, h.value) + 1e-4
	var h_t := 0.0
	while h.busy() and h_t < 2.0:
		h.advance(DT)
		h_t += DT
		if h.trail < h.value - 1e-4:
			h_ok = false
		if h.trail > maxf(trail_before_heal, h.value) + 1e-4:
			h_ok = false
	check(h_ok and is_equal_approx(h.value, 80.0) and is_equal_approx(h.trail, 80.0) and not h.busy(), "Heal mid-slide keeps trail >= value, adds no orange, settles at 80")
	var h2: DamageBar = UiTheme.damage_bar(host, UiTheme.HEALTH, Vector2(100, 8))
	h2.set_health(30.0, 100.0, true)
	h2.set_health(70.0, 100.0)
	h2.advance(0.05)
	check(h2.value > 30.0 and h2.value < 70.0 and is_equal_approx(h2.trail, h2.value), "Heal from idle slides with trail == value (no orange)")
	while h2.busy():
		h2.advance(DT)
	check(is_equal_approx(h2.value, 70.0) and is_equal_approx(h2.trail, 70.0), "Heal settles at 70 with no orange")

	# --- hit while a heal is sliding: fill never jumps up, orange starts from what is shown
	var hi: DamageBar = UiTheme.damage_bar(host, UiTheme.HEALTH, Vector2(100, 8))
	hi.set_health(100.0, 100.0, true)
	hi.set_health(30.0, 100.0)
	while hi.busy():
		hi.advance(DT)
	hi.set_health(80.0, 100.0)
	while hi.value < 45.0 and hi.busy():
		hi.advance(0.02)
	var hi_shown := hi.value
	check(hi_shown >= 45.0 and hi_shown < 70.0, "Mid-heal showing %.1f while healing to 80" % hi_shown)
	hi.set_health(70.0, 100.0)
	check(hi.value <= hi_shown + 1e-4 and hi.trail <= hi_shown + 1e-4, "Hit above the fill during heal keeps the fill (%.1f) and starts no orange from the unshown 80 target (trail %.1f)" % [hi.value, hi.trail])
	var hi_last := hi.value
	var hi_ok := true
	var hi_t := 0.0
	while hi.busy() and hi_t < 2.0:
		hi.advance(DT)
		hi_t += DT
		if hi.value < hi_last - 1e-4:
			hi_ok = false
		hi_last = hi.value
	check(hi_ok and is_equal_approx(hi.value, 70.0) and is_equal_approx(hi.trail, 70.0) and not hi.busy(), "After the hit the heal continues smoothly up to 70 with no orange")
	var hb: DamageBar = UiTheme.damage_bar(host, UiTheme.HEALTH, Vector2(100, 8))
	hb.set_health(100.0, 100.0, true)
	hb.set_health(30.0, 100.0)
	while hb.busy():
		hb.advance(DT)
	hb.set_health(80.0, 100.0)
	while hb.value < 55.0 and hb.busy():
		hb.advance(0.02)
	var hb_shown := hb.value
	hb.set_health(40.0, 100.0)
	check(is_equal_approx(hb.value, 40.0) and absf(hb.trail - hb_shown) < 1e-3 and hb.trail < 79.0, "Hit below the fill during heal drops the fill to 40 and starts orange from shown %.1f, not heal target 80" % hb_shown)
	var hb_ok := true
	var hb_t := 0.0
	while hb.busy() and hb_t < 2.0:
		hb.advance(DT)
		hb_t += DT
		if hb.trail < hb.value - 1e-4:
			hb_ok = false
	check(hb_ok and is_equal_approx(hb.trail, 40.0) and is_equal_approx(hb.value, 40.0), "Hit-below-fill orange drains cleanly to 40")

	# --- snap: reset/respawn and max change (no false damage)
	var snap: DamageBar = UiTheme.damage_bar(host, UiTheme.HEALTH, Vector2(100, 8))
	snap.set_health(100.0, 100.0, true)
	snap.set_health(40.0, 100.0)
	snap.advance(0.3)
	check(snap.busy() and snap.trail > snap.value, "Snap test bar is mid-slide")
	snap.set_health(80.0, 100.0, true)
	check(is_equal_approx(snap.value, 80.0) and is_equal_approx(snap.trail, 80.0) and not snap.busy(), "snap=true jumps with no orange (respawn/reset/load)")
	snap.set_health(50.0, 100.0)
	snap.advance(0.3)
	snap.set_health(50.0, 200.0)
	check(is_equal_approx(snap.max_value, 200.0) and is_equal_approx(snap.value, 50.0) and is_equal_approx(snap.trail, 50.0) and not snap.busy(), "Changed max_health snaps with no false damage")

	# --- colour-blind: trail colour switches to sky blue (contrasts orange and pale gold)
	var normal_trail := DamageBar.TRAIL_COLOR
	opts.set_option("colorblind_markers", true, false)
	b.refresh_options()
	var alt_trail := b.trail_color()
	var alt_fill := GameOptions.marker_color(UiTheme.HEALTH)
	check(alt_trail != normal_trail and _color_dist(alt_trail, alt_fill) > 0.5 and _color_dist(alt_trail, UiTheme.HEALTH) > 0.5 and _color_dist(alt_trail, UiTheme.WARM) > 0.5 and _color_dist(GameOptions.marker_color(UiTheme.WARM), alt_trail) > 0.5, "Colour-blind trail (sky blue) contrasts with both the orange fill and the pale-gold elite fill")
	opts.set_option("colorblind_markers", false, false)
	b.refresh_options()
	check(b.trail_color() == DamageBar.TRAIL_COLOR, "Trail colour returns to orange when colour-blind markers are off")

	# --- enemy bars: kill drain, fade, pool, freed enemy, never-visible death, pool reuse
	var script := GDScript.new()
	script.source_code = FAKE_ENEMY
	script.reload()
	var vp := SubViewport.new()
	vp.size = Vector2i(640, 360)
	root.add_child(vp)
	var cam := Camera3D.new()
	vp.add_child(cam)
	cam.position = Vector3(0, 0, 5)
	cam.current = true
	var bars := EnemyBars.new()
	vp.add_child(bars)
	bars.size = Vector2(640, 360)
	bars.set_process(false)
	bars._rescan_t = 999.0

	var e1 := _fake_enemy(vp, "DrainEnemy", Vector3(0, -1.5, 0), script)
	bars.rescan()
	for i in 3:
		_pump(bars, DT)
	var tag: EnemyBars.Tag = bars.widgets[bars.enemies.find(e1)] if bars.enemies.has(e1) else null
	check(tag != null and tag.visible and tag.bar.visible and tag.bar is DamageBar, "Enemy widget shows a DamageBar when close")
	if tag == null:
		quit(1)
		return
	e1.set("health", 40.0)
	_pump(bars, DT)
	check(is_equal_approx(tag.bar.value, 0.4) and is_equal_approx(tag.bar.trail, 1.0), "Enemy hit: fill drops at once, orange block appears")
	for i in 18:
		_pump(bars, DT)
	check(tag.bar.trail < 1.0 and tag.bar.trail > 0.4, "Enemy orange block slides downward (trail %.2f)" % tag.bar.trail)
	e1.set("health", 0.0)
	_pump(bars, DT)
	check(tag.dying and tag.visible, "Killing blow keeps the bar visible while the orange drains")
	var kill_t := 0.0
	var drain_done_at := -1.0
	var hidden_at := -1.0
	var stayed_while_busy := true
	while tag.visible and kill_t < 1.5:
		_pump(bars, DT)
		kill_t += DT
		if tag.bar.busy():
			if not tag.visible:
				stayed_while_busy = false
		elif drain_done_at < 0.0:
			drain_done_at = kill_t
		if not tag.visible:
			hidden_at = kill_t
	check(stayed_while_busy and drain_done_at >= 0.0 and drain_done_at <= 0.64, "Enemy kill drain finishes in <= 0.6 s (%.2f s)" % drain_done_at)
	check(hidden_at >= drain_done_at and hidden_at <= drain_done_at + 0.25 + DT * 2.0, "Bar fades out ~0.2 s after draining (fade %.2f s)" % (hidden_at - drain_done_at))
	check(not bars.enemies.has(e1) and bars.widgets.is_empty() and bars._pool.size() == 1 and not tag.bar.busy() and tag.modulate.a == 1.0, "Dead enemy widget returns to the pool with clean alpha")

	# enemy freed while its bar is still draining: keeps last position, finishes, pools
	var e2 := _fake_enemy(vp, "FreedEnemy", Vector3(1.0, -1.5, 0), script)
	bars.rescan()
	for i in 3:
		_pump(bars, DT)
	var tag2: EnemyBars.Tag = bars.widgets[bars.enemies.find(e2)] if bars.enemies.has(e2) else null
	check(tag2 != null and tag2.visible, "Second enemy picks up the pooled widget")
	if tag2 != null:
		check(tag2.modulate.a == 1.0 and is_equal_approx(tag2.bar.trail, tag2.bar.value), "Pooled widget has no stale orange or alpha")
		e2.set("health", 25.0)
		for i in 5:
			_pump(bars, DT)
		check(tag2.bar.busy() and tag2.bar.trail > tag2.bar.value, "Second enemy hit is orange")
		var keep_pos := tag2.position
		e2.set("health", 0.0)
		_pump(bars, DT)
		e2.free()
		_pump(bars, DT)
		var freed_t := 0.0
		var pos_held := true
		while tag2.visible and freed_t < 1.5:
			_pump(bars, DT)
			freed_t += DT
			if tag2.visible and tag2.position.distance_to(keep_pos) > 0.01:
				pos_held = false
		check(not tag2.visible and tag2.modulate.a == 1.0 and bars.enemies.is_empty() and bars._pool.size() == 1, "Freed enemy's widget drains, fades and returns to the pool (%.2f s)" % freed_t)
		check(pos_held, "Freed enemy's bar stays at its last screen position")

	# a dead enemy that was never damaged-while-visible must not pop a bar
	var e3 := _fake_enemy(vp, "DeadOnArrival", Vector3(0, -1.5, 0), script)
	e3.set("health", 0.0)
	bars.rescan()
	check(bars.enemies.is_empty() and bars.widgets.is_empty(), "Already-dead enemy does not pop a bar")

	# one-shot kill of an unhurt enemy farther than CLOSE (alive, tracked, on screen, in RANGE)
	# shows the drain from its last ratio
	var e4 := _fake_enemy(vp, "FarEnemy", Vector3(0, -1.5, -25.0), script)
	bars.rescan()
	for i in 3:
		_pump(bars, DT)
	var tag4: EnemyBars.Tag = bars.widgets[bars.enemies.find(e4)] if bars.enemies.has(e4) else null
	check(tag4 != null and not tag4.visible, "Full-health enemy beyond CLOSE shows no bar while alive")
	if tag4 != null:
		e4.set("health", 0.0)
		_pump(bars, DT)
		check(tag4.dying and tag4.visible and is_equal_approx(tag4.bar.trail, 1.0) and is_equal_approx(tag4.bar.value, 0.0), "One-shot unhurt enemy in view beyond CLOSE shows the drain from full")
		var far_t := 0.0
		var far_busy_done := -1.0
		while tag4.visible and far_t < 1.5:
			_pump(bars, DT)
			far_t += DT
			if far_busy_done < 0.0 and not tag4.bar.busy():
				far_busy_done = far_t
		check(far_busy_done >= 0.0 and far_busy_done <= 0.64, "One-shot kill drain finishes within 0.6 s (%.2f s)" % far_busy_done)
	e4.free()
	for i in 2:
		_pump(bars, DT)
	check(bars.enemies.is_empty() and bars._pool.size() == 1, "Far enemy widget returned to pool")

	# dead beyond RANGE or behind the camera (never seen alive on screen): no pop
	var e6 := _fake_enemy(vp, "OutOfRangeEnemy", Vector3(0, -1.5, -40.0), script)
	bars.rescan()
	for i in 2:
		_pump(bars, DT)
	var tag6: EnemyBars.Tag = bars.widgets[bars.enemies.find(e6)] if bars.enemies.has(e6) else null
	if tag6 != null:
		e6.set("health", 0.0)
		for i in 2:
			_pump(bars, DT)
		check(not tag6.dying and not tag6.visible, "Enemy killed beyond RANGE does not pop a bar")
	e6.free()
	for i in 2:
		_pump(bars, DT)
	var e7 := _fake_enemy(vp, "BehindEnemy", Vector3(0, -1.5, 10.0), script)
	bars.rescan()
	for i in 2:
		_pump(bars, DT)
	var tag7: EnemyBars.Tag = bars.widgets[bars.enemies.find(e7)] if bars.enemies.has(e7) else null
	if tag7 != null:
		e7.set("health", 0.0)
		for i in 2:
			_pump(bars, DT)
		check(not tag7.dying and not tag7.visible, "Enemy killed behind the camera does not pop a bar")
	e7.free()
	e3.free()
	for i in 2:
		_pump(bars, DT)
	check(bars.enemies.is_empty() and bars._pool.size() == 1, "All enemy widgets returned to pool")

	# dying enemy going off screen hides the widget (timers keep running); drain <= 0.6 s
	var e8 := _fake_enemy(vp, "DyingOffscreenEnemy", Vector3(0, -1.5, 0), script)
	bars.rescan()
	for i in 3:
		_pump(bars, DT)
	var tag8: EnemyBars.Tag = bars.widgets[bars.enemies.find(e8)] if bars.enemies.has(e8) else null
	if tag8 != null:
		e8.set("health", 80.0)
		for i in 3:
			_pump(bars, DT)
		e8.set("health", 60.0)
		for i in 2:
			_pump(bars, DT)
		e8.set("health", 0.0)
		_pump(bars, DT)
		check(tag8.dying and tag8.visible, "Dying enemy bar visible before it leaves view")
		e8.global_position = Vector3(0, -1.5, 10.0)
		_pump(bars, DT)
		check(not tag8.visible and tag8.dying and tag8.bar.busy(), "Dying enemy off screen hides the widget while the turn timers keep running")
		var off_t := 0.0
		var off_busy_done := -1.0
		while tag8.dying and off_t < 1.5:
			_pump(bars, DT)
			off_t += DT
			if off_busy_done < 0.0 and not tag8.bar.busy():
				off_busy_done = off_t
		check(off_busy_done >= 0.0 and 2.0 * DT + off_busy_done <= 0.62, "Dying bar drain finishes within 0.6 s even off screen (%.2f s)" % (2.0 * DT + off_busy_done))
		check(not tag8.visible, "Dying off-screen enemy widget stays hidden through the fade")
	e8.free()
	for i in 2:
		_pump(bars, DT)
	check(bars.enemies.is_empty() and bars._pool.size() == 1, "Dying off-screen widget returned to pool")

	# pool reuse: next enemy starts clean and shows fresh damage
	var e5 := _fake_enemy(vp, "ReuseEnemy", Vector3(0, -1.5, 0), script)
	bars.rescan()
	for i in 3:
		_pump(bars, DT)
	var tag5: EnemyBars.Tag = bars.widgets[bars.enemies.find(e5)] if bars.enemies.has(e5) else null
	check(tag5 != null and tag5.visible and tag5.modulate.a == 1.0 and is_equal_approx(tag5.bar.value, 1.0) and is_equal_approx(tag5.bar.trail, 1.0), "Reused pooled widget starts clean at full health")
	if tag5 != null:
		# colour-blind enemy bar: fill follows marker_color, trail sky blue contrasts both fills
		opts.set_option("colorblind_markers", true, false)
		var efill: Color = (tag5.bar.get_theme_stylebox("fill") as StyleBoxFlat).bg_color
		check(efill == GameOptions.marker_color(UiTheme.HEALTH) and tag5.bar.trail_color() != DamageBar.TRAIL_COLOR and _color_dist(tag5.bar.trail_color(), efill) > 0.5 and _color_dist(tag5.bar.trail_color(), GameOptions.marker_color(UiTheme.WARM)) > 0.5, "Enemy bar reacts to colour-blind markers (trail contrasts with orange and pale-gold fills)")
		opts.set_option("colorblind_markers", false, false)
		check((tag5.bar.get_theme_stylebox("fill") as StyleBoxFlat).bg_color == UiTheme.HEALTH, "Enemy bar fill restores to HEALTH")
		e5.set("health", 60.0)
		_pump(bars, DT)
		check(is_equal_approx(tag5.bar.value, 0.6) and is_equal_approx(tag5.bar.trail, 1.0) and tag5.bar.busy(), "Reused widget shows fresh orange on damage")
		# max_health change snaps instead of animating as damage
		e5.set("max_health", 200.0)
		_pump(bars, DT)
		check(is_equal_approx(tag5.bar.value, 0.3) and is_equal_approx(tag5.bar.trail, 0.3) and not tag5.bar.busy(), "Enemy max_health change snaps with no false damage (value %.2f, trail %.2f)" % [tag5.bar.value, tag5.bar.trail])
	vp.free()
	host.free()

	# --- player HUD: hurt orange, direct assignment snap, respawn snap, heal slide, colour-blind
	opts.set_option("colorblind_markers", false, false)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	await seconds(0.4)
	var hud: Hud = main.get_node_or_null("HUD") as Hud
	var vitals := Game.vitals()
	check(hud != null and hud.health_bar is DamageBar, "HUD health_bar is a DamageBar (ProgressBar subtype)")
	if hud != null:
		vitals.reset()
		vitals.health = 80.0
		vitals.changed.emit()
		hud.health_bar.set_health(80.0, 100.0, true)
		hud._shown_health = 80.0
		var took := vitals.damage(20.0)
		var hp := float(vitals.health)
		check(is_equal_approx(took, 20.0) and is_equal_approx(hud.health_bar.value, hp) and hud.health_bar.trail > hud.health_bar.value and hud.health_bar.trail >= 80.0 - EPS, "Player hurt sets value at once with an orange trail (hp %.0f, trail %.0f)" % [hud.health_bar.value, hud.health_bar.trail])
		check(is_equal_approx(hud.health_bar.value, hp) and hud.values[0].text == str(roundi(hp)), "Player HP label still follows health")
		# direct drop without Vitals.hurt snaps (no false damage)
		vitals.health = 42.0
		vitals.changed.emit()
		check(is_equal_approx(hud.health_bar.value, 42.0) and is_equal_approx(hud.health_bar.trail, 42.0) and not hud.health_bar.busy(), "Direct health drop (load/assignment) snaps with no orange")
		# heal slides up smoothly, no orange
		vitals.apply({"stats": {"heal": 20.0}})
		check(is_equal_approx(hud.health_bar.value, 42.0) and is_equal_approx(hud.health_bar.trail, 42.0), "Heal starts sliding from the old value with no orange (value %.1f)" % hud.health_bar.value)
		hud.health_bar.advance(0.1)
		check(hud.health_bar.value > 42.0 and hud.health_bar.value < 62.0 and is_equal_approx(hud.health_bar.trail, hud.health_bar.value), "Player heal fill slides smoothly up (value %.1f)" % hud.health_bar.value)
		while hud.health_bar.busy():
			hud.health_bar.advance(0.05)
		check(is_equal_approx(hud.health_bar.value, 62.0) and is_equal_approx(hud.health_bar.trail, 62.0), "Player heal settles at 62, trail >= value")
		# respawn/reset after death snaps
		vitals.damage(1000.0)
		check(vitals.dead, "Player died for respawn test")
		vitals.reset()
		check(is_equal_approx(hud.health_bar.value, 80.0) and is_equal_approx(hud.health_bar.trail, 80.0) and not hud.health_bar.busy(), "Respawn/reset snaps to full with no animation")
		# colour-blind option updates the player fill and trail
		opts.set_option("colorblind_markers", true, false)
		var pfill: Color = (hud.health_bar.get_theme_stylebox("fill") as StyleBoxFlat).bg_color
		check(pfill == GameOptions.marker_color(UiTheme.HEALTH) and pfill != UiTheme.HEALTH, "Player fill follows GameOptions.marker_color when colour-blind markers are on")
		check(_color_dist(hud.health_bar.trail_color(), pfill) > 0.5 and _color_dist(hud.health_bar.trail_color(), UiTheme.WARM) > 0.5, "Player trail colour contrasts with the colour-blind orange and pale-gold fills")
		check(hud.health_bar.trail_color() == DamageBar.TRAIL_ALT and DamageBar.TRAIL_ALT != Color.WHITE, "Colour-blind trail is sky blue, not near-white")
		opts.set_option("colorblind_markers", false, false)
		pfill = (hud.health_bar.get_theme_stylebox("fill") as StyleBoxFlat).bg_color
		check(pfill == UiTheme.HEALTH and hud.health_bar.trail_color() == DamageBar.TRAIL_COLOR, "Player fill and trail restore when colour-blind markers are off")
		vitals.reset()
	if main:
		main.queue_free()
		await frames(2)

	# --- perf: 30 bars animating (step + queue_redraw; headless, no draw)
	var host2 := Control.new()
	root.add_child(host2)
	var many: Array[DamageBar] = []
	for i in 30:
		var db: DamageBar = UiTheme.damage_bar(host2, UiTheme.HEALTH, Vector2(70, 7))
		db.set_health(1.0, 1.0, true)
		db.set_health(0.5, 1.0, false)
		db.set_process(false)
		many.append(db)
	var perf_frames := 300
	var perf_t0 := Time.get_ticks_usec()
	for f in perf_frames:
		var hit := f % 15 == 0
		var hp := maxf(0.1, 1.0 - 0.8 * float(f) / float(perf_frames))
		for db in many:
			if hit:
				db.set_health(hp, 1.0, false)
				db.set_process(false)
			db.advance(DT)
	var perf_ms := float(Time.get_ticks_usec() - perf_t0) / 1000.0 / float(perf_frames)
	print("PERF: 30 DamageBars animating: %.4f ms/frame (step + queue_redraw, headless)" % perf_ms)
	check(perf_ms < 0.1, "30 bars animating cost %.4f ms/frame (<= 0.1 ms budget)" % perf_ms)
	host2.free()

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
