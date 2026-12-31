extends SceneTree
## Windowed floating damage number capture (run with a window, not --headless):
##   godot --path . --script res://tools/damage_number_shots.gd -- <out_dir>
## Loads main.tscn, puts fake enemies in front of the camera, attaches DamageNumbers and
## saves viewport PNGs for: a single hit, merged hits, a heavy hit, several enemies at once,
## a killed/freed enemy's number finishing, the off switch, and colour-blind mode.
## Also prints the cost of 24 numbers animating per frame.

const FAKE_ENEMY := """extends Node3D
signal damaged(enemy, amount)
signal died(enemy)
signal barked(enemy, text)
var enemy_id := "test_beast"
var health := 100.0
var max_health := 100.0
var elite: Variant = false
func _ready() -> void:
	add_to_group("enemy")
func hit(amount: float) -> void:
	health = maxf(0.0, health - amount)
	damaged.emit(self, amount)
"""

const DT := 1.0 / 60.0

func _init() -> void:
	call_deferred("_run")

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _pump(dn: DamageNumbers, seconds: float) -> void:
	var t := 0.0
	while t < seconds:
		dn.step(DT)
		t += DT

func _shot(path: String) -> void:
	await process_frame
	await process_frame
	var img := root.get_viewport().get_texture().get_image()
	img.save_png(path)
	print("shot %s  %dx%d" % [path, img.get_width(), img.get_height()])

func _fake(parent: Node, name: String, pos: Vector3, script: GDScript) -> Node3D:
	var e := Node3D.new()
	e.set_script(script)
	e.name = name
	parent.add_child(e)
	e.global_position = pos
	return e

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://damage_number_shots"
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
		push_error("damage_number_shots: HUD or camera missing")
		quit(1)
		return
	var dn := DamageNumbers.attach(hud)
	dn.set_process(false)
	var script := GDScript.new()
	script.source_code = FAKE_ENEMY
	script.reload()
	var fwd := -cam.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var right := cam.global_basis.x
	right.y = 0.0
	right = right.normalized()
	var base := cam.global_position + fwd * 12.0 + Vector3.DOWN * 3.6
	var a := _fake(main, "ShotDmgA", base - right * 3.2, script)
	var b := _fake(main, "ShotDmgB", base + right * 0.2, script)
	var c := _fake(main, "ShotDmgC", base + right * 3.4, script)
	dn.rescan()

	# --- single small hit
	a.call("hit", 12.0)
	_pump(dn, 0.08)
	var s0 := _slot_for(dn, a)
	print("one_hit number at %s hidden=%s" % [str(s0.screen if s0 != null else Vector2.ZERO), str(s0.hidden if s0 != null else true)])
	await _shot("%s/one_hit.png" % out_dir)
	_pump(dn, 1.0)

	# --- two hits on the same enemy within 0.25 s merge into one larger number
	b.call("hit", 10.0)
	_pump(dn, 0.1)
	b.call("hit", 7.0)
	_pump(dn, 0.08)
	await _shot("%s/merged.png" % out_dir)
	_pump(dn, 1.0)

	# --- heavy hit: larger number
	c.call("hit", 86.0)
	_pump(dn, 0.08)
	await _shot("%s/heavy.png" % out_dir)
	_pump(dn, 1.0)

	# --- several enemies hit at once, mid-rise
	a.call("hit", 9.0)
	b.call("hit", 14.0)
	c.call("hit", 23.0)
	_pump(dn, 0.25)
	await _shot("%s/multi.png" % out_dir)
	_pump(dn, 1.0)

	# --- killed enemy freed right after the blow: its number finishes in place
	a.call("hit", 31.0)
	_pump(dn, 0.12)
	var keep := _slot_for(dn, a)
	print("killed enemy last pos=%s hidden=%s" % [str(keep.screen if keep != null else Vector2.ZERO), str(keep.hidden if keep != null else true)])
	a.free()
	_pump(dn, 0.2)
	await _shot("%s/freed_finishing.png" % out_dir)
	_pump(dn, 1.0)

	# --- colour-blind marker option
	var opts := GameOptions.instance()
	if opts != null:
		opts.options[DamageNumbers.OPTION] = true
		opts.set_option("colorblind_markers", true, false)
	b.call("hit", 18.0)
	_pump(dn, 0.08)
	print("colour-blind fill=%s" % str(DamageNumbers.fill_color(DamageNumbers.size_for(18.0))))
	await _shot("%s/colorblind.png" % out_dir)
	_pump(dn, 1.0)
	if opts != null:
		opts.set_option("colorblind_markers", false, false)

	# --- off switch: nothing drawn
	if opts != null:
		opts.options[DamageNumbers.OPTION] = false
		opts.options_changed.emit()
	b.call("hit", 18.0)
	_pump(dn, 0.08)
	print("off switch: alive=%d visible=%d" % [dn.alive_count(), dn.visible_count()])
	await _shot("%s/off.png" % out_dir)
	if opts != null:
		opts.options.erase(DamageNumbers.OPTION)
		opts.options_changed.emit()

	# --- cost of 24 numbers animating (fixed-delta step + queue_redraw)
	dn.clear()
	var pool_enemies: Array[Node3D] = []
	for i in 24:
		var e := _fake(main, "ShotDmgPerf%02d" % i, base + right * (-5.0 + (i % 8) * 1.4) + fwd * (0.5 + (i / 8) * 0.5), script)
		e.call("hit", 6.0 + i * 2.0)
		pool_enemies.append(e)
	dn.step(DT)
	var perf_frames := 300
	var t0 := Time.get_ticks_usec()
	for f in perf_frames:
		dn.step(DT)
		if f % 40 == 39:
			for e in pool_enemies:
				e.call("hit", 3.0)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0 / float(perf_frames)
	print("perf: 24 damage numbers animating %.4f ms/frame (alive %d)" % [ms, dn.alive_count()])
	_pump(dn, 1.2)
	quit(0)

func _slot_for(dn: DamageNumbers, e: Node3D) -> DamageNumbers.Number:
	var id := e.get_instance_id()
	for n in dn.numbers:
		if n.alive and n.enemy_id == id:
			return n
	return null
