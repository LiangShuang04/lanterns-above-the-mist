extends SceneTree
## Windowed damage-bar capture (run with a window, not --headless):
##   godot --path . --script res://tools/damage_bar_shots.gd -- <out_dir>
## Loads main.tscn, puts a normal and an elite enemy near the camera, and saves viewport
## PNGs for the player and the enemies at: before, just hit, mid-slide, settled, killing
## blow mid-drain, elite, and colour-blind mode (option restored, not saved).

const FAKE_ENEMY := """extends Node3D
signal barked(enemy, text)
signal died(enemy)
var enemy_id := "test_beast"
var health := 100.0
var max_health := 100.0
var elite: Variant = false
func _ready() -> void:
	add_to_group("enemy")
"""

const DT := 1.0 / 60.0

func _init() -> void:
	call_deferred("_run")

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _for(bar: DamageBar, seconds: float) -> void:
	var t := 0.0
	while t < seconds and bar.busy():
		bar.advance(DT)
		t += DT
	bar.set_process(false)

func _pump(bars: EnemyBars, dt: float) -> void:
	bars._process(dt)
	for w in bars.widgets:
		w.bar.set_process(false)
		w.bar.advance(dt)

func _pump_for(bars: EnemyBars, seconds: float) -> void:
	var t := 0.0
	while t < seconds:
		_pump(bars, DT)
		t += DT

func _tag(bars: EnemyBars, e: Node3D) -> EnemyBars.Tag:
	var i := bars.enemies.find(e)
	return bars.widgets[i] if i >= 0 else null

func _shot(path: String) -> void:
	await process_frame
	await process_frame
	var img := root.get_viewport().get_texture().get_image()
	img.save_png(path)
	print("shot %s  %dx%d" % [path, img.get_width(), img.get_height()])

func _fake(parent: Node, name: String, pos: Vector3, script: GDScript, elite: bool) -> Node3D:
	var e := Node3D.new()
	e.set_script(script)
	e.name = name
	parent.add_child(e)
	e.set("elite", elite)
	e.global_position = pos
	return e

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://damage_bar_shots"
	DirAccess.make_dir_recursive_absolute(out_dir)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(60)
	await create_timer(0.3).timeout
	var st := Game.state()
	if st != null:
		st.set_physics_process(false)
		st.set_process(false)
	var hud := main.get_node_or_null("HUD") as Hud
	var cam := root.get_viewport().get_camera_3d()
	if hud == null or cam == null:
		push_error("damage_bar_shots: HUD or camera missing")
		quit(1)
		return
	var opts := GameOptions.instance()
	if opts != null:
		opts.set_option("colorblind_markers", false, false)
	var bars := hud.enemy_bars
	bars.set_process(false)
	var script := GDScript.new()
	script.source_code = FAKE_ENEMY
	script.reload()
	var fwd := -cam.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var right := cam.global_basis.x
	right.y = 0.0
	right = right.normalized()
	var base := cam.global_position + fwd * 9.0 + Vector3.DOWN * 1.5
	var normal := _fake(main, "ShotNormalEnemy", base - right * 3.6, script, false)
	var elite := _fake(main, "ShotEliteEnemy", base + right * 3.6, script, true)
	bars.rescan()
	_pump_for(bars, 3.0 * DT)

	# --- player bar
	var v := Game.vitals()
	hud.health_bar.set_process(false)
	v.health = 100.0
	v.changed.emit()
	hud.health_bar.set_health(100.0, 100.0, true)
	hud._shown_health = 100.0
	await _shot("%s/player_before.png" % out_dir)
	var took := v.damage(45.0)
	hud.health_bar.set_process(false)
	print("player hit: took %.1f hp=%.1f value=%.1f trail=%.1f" % [took, v.health, hud.health_bar.value, hud.health_bar.trail])
	await _shot("%s/player_just_hit.png" % out_dir)
	_for(hud.health_bar, 0.32)
	print("player mid-slide: value=%.1f trail=%.1f" % [hud.health_bar.value, hud.health_bar.trail])
	await _shot("%s/player_mid_slide.png" % out_dir)
	_for(hud.health_bar, 2.0)
	print("player settled: value=%.1f trail=%.1f busy=%s" % [hud.health_bar.value, hud.health_bar.trail, str(hud.health_bar.busy())])
	await _shot("%s/player_settled.png" % out_dir)

	# --- enemy bar: before, just hit, mid-slide, settled
	var tag_n := _tag(bars, normal)
	print("normal tag=%s visible=%s" % [str(tag_n != null), str(tag_n != null and tag_n.visible)])
	await _shot("%s/enemy_before.png" % out_dir)
	normal.set("health", 55.0)
	_pump(bars, DT)
	tag_n = _tag(bars, normal)
	if tag_n != null:
		print("enemy just hit: value=%.2f trail=%.2f" % [tag_n.bar.value, tag_n.bar.trail])
	await _shot("%s/enemy_just_hit.png" % out_dir)
	_pump_for(bars, 0.34)
	tag_n = _tag(bars, normal)
	if tag_n != null:
		print("enemy mid-slide: value=%.2f trail=%.2f" % [tag_n.bar.value, tag_n.bar.trail])
	await _shot("%s/enemy_mid_slide.png" % out_dir)
	_pump_for(bars, 1.0)
	tag_n = _tag(bars, normal)
	if tag_n != null:
		print("enemy settled: value=%.2f trail=%.2f" % [tag_n.bar.value, tag_n.bar.trail])
	await _shot("%s/enemy_settled.png" % out_dir)

	# --- killing blow mid-drain (bar stays until orange drains, then fades)
	normal.set("health", 25.0)
	_pump_for(bars, 0.12)
	normal.set("health", 0.0)
	_pump_for(bars, 0.18)
	tag_n = _tag(bars, normal)
	print("killing blow mid-drain: visible=%s dying=%s trail=%.2f" % [str(tag_n != null and tag_n.visible), str(tag_n != null and tag_n.dying), tag_n.bar.trail if tag_n != null else -1.0])
	await _shot("%s/enemy_killing_blow.png" % out_dir)
	_pump_for(bars, 1.2)

	# --- elite enemy hit mid-slide (pale-gold fill + orange block)
	elite.set("health", 50.0)
	_pump(bars, DT)
	_pump_for(bars, 0.34)
	var tag_e := _tag(bars, elite)
	print("elite mid-slide: value=%.2f trail=%.2f" % [tag_e.bar.value, tag_e.bar.trail] if tag_e != null else "elite tag missing")
	await _shot("%s/elite.png" % out_dir)

	# --- colour-blind mode: red fill turns orange, trail turns near-white
	if opts != null:
		opts.set_option("colorblind_markers", true, false)
	v.damage(20.0)
	hud.health_bar.set_process(false)
	_for(hud.health_bar, 0.25)
	print("colour-blind: fill=%s trail=%s" % [str((hud.health_bar.get_theme_stylebox("fill") as StyleBoxFlat).bg_color), str(hud.health_bar.trail_color())])
	await _shot("%s/colorblind.png" % out_dir)
	if opts != null:
		opts.set_option("colorblind_markers", false, false)

	# --- cost of 30 enemy-sized bars animating (script step + queue_redraw, no draw)
	var holder := Control.new()
	hud.root.add_child(holder)
	var many: Array[DamageBar] = []
	for i in 30:
		var db: DamageBar = UiTheme.damage_bar(holder, UiTheme.HEALTH, Vector2(180, 6))
		db.position = Vector2(20 + (i % 2) * 200, 80 + (i / 2) * 12)
		db.set_health(1.0, 1.0, true)
		db.set_process(false)
		many.append(db)
	var perf_frames := 300
	var anim_t0 := Time.get_ticks_usec()
	for f in perf_frames:
		if f % 20 == 0:
			var hp := 0.25 if (f / 20) % 2 == 0 else 0.7
			for db in many:
				db.set_health(hp, 1.0, false)
				db.set_process(false)
		for db in many:
			db.advance(DT)
	var anim_ms := float(Time.get_ticks_usec() - anim_t0) / 1000.0 / float(perf_frames)
	print("perf: 30 bars animating %.4f ms/frame (step + queue_redraw, headless-equivalent)" % anim_ms)
	holder.queue_free()
	quit(0)
