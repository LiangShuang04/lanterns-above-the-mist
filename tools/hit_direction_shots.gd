extends SceneTree
## Windowed hit-direction capture (run with a window, not --headless):
##   godot --path . --script res://tools/hit_direction_shots.gd -- <out_dir>
## Loads main.tscn, attaches HitDirection and saves viewport PNGs: one arc per side at
## three strengths, four arcs at once, a late fade, a colour-blind stroke and a 1920x1080
## view. Arcs are stepped by hand (fixed delta) so every shot is reproducible.

func _init() -> void:
	call_deferred("_run")

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _shot(path: String, ring_point := Vector2.INF) -> void:
	await _frames(2)
	var img := root.get_viewport().get_texture().get_image()
	img.save_png(path)
	var note := ""
	if ring_point != Vector2.INF:
		note = "  arc-coloured px near %s: %d" % [str(ring_point), _red_px(img, ring_point.x, ring_point.y)]
	print("shot %s  %dx%d%s" % [path, img.get_width(), img.get_height(), note])

## Reddish pixels within 40 px of (cx, cy): proof the stroke landed where the ring says.
func _red_px(img: Image, cx: float, cy: float) -> int:
	var hits := 0
	for y in range(int(maxf(0.0, cy - 40.0)), int(minf(float(img.get_height()), cy + 40.0))):
		for x in range(int(maxf(0.0, cx - 40.0)), int(minf(float(img.get_width()), cx + 40.0))):
			var c := img.get_pixel(x, y)
			if c.r > 0.55 and c.r > c.g * 1.2 and c.r > c.b * 2.5 and c.b < 0.45:
				hits += 1
	return hits

## One hurt from `dir` (world offset from the player), then step the arcs `age` seconds so
## the fade state is exact: 0.05 = fully in, 1.0 = late in the fade-out.
func _hit(v: Node, player: Node3D, hd: HitDirection, dir: Vector3, amount: float, age: float) -> void:
	v.health = 100.0
	v.damage(amount, player.global_position + dir)
	hd._process(age)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://hit_direction_shots"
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
		push_error("hit_direction_shots: HUD or camera missing")
		quit(1)
		return
	var hd := HitDirection.attach(hud)
	var player: Node3D = main.get_node("Player")
	var rig := main.get_node("Player/CameraRig")
	var v := Game.vitals()
	var opts := GameOptions.instance()
	if opts != null:
		opts.set_option("colorblind_markers", false, false)
	rig.set("yaw", 0.0)
	await _frames(2)
	print("ring radius %.1f design px, root scale %.2f" % [hd.ring_radius(), hud.root.scale.x])

	# --- one arc per side, mid strength (ring radius 187 design px around the 640,360 centre)
	hd.set_process(false)
	for case in [["front", Vector3(0, 0, -12), 18.0, Vector2(640, 173)],
			["right", Vector3(12, 0, 0), 30.0, Vector2(827, 360)],
			["behind", Vector3(0, 0, 12), 45.0, Vector2(640, 547)],
			["left", Vector3(-12, 0, 0), 12.0, Vector2(453, 360)]]:
		hd.clear_all()
		_hit(v, player, hd, case[1], case[2], 0.05)
		print("%s: angle %.1f deg, thickness %.1f" % [case[0], hd.arc_angle(0), hd.arc_thickness(0)])
		await _shot("%s/%s.png" % [out_dir, case[0]], case[3])

	# --- four arcs at once, growing with the blow
	hd.clear_all()
	for d in [Vector3(0, 0, -12), Vector3(12, 0, 0), Vector3(0, 0, 12), Vector3(-12, 0, 0)]:
		_hit(v, player, hd, d, 10.0 + 10.0 * Vector3(d.x, 0, d.z).length() / 12.0, 0.05)
	print("four arcs: %d" % hd.active_count())
	await _shot("%s/four.png" % out_dir, Vector2(640, 173))

	# --- late in the fade (about 1.0 s old)
	hd.clear_all()
	_hit(v, player, hd, Vector3(12, 0, 0), 30.0, 1.0)
	print("fading: alpha %.2f" % hd.arc_alpha(0))
	await _shot("%s/fading.png" % out_dir, Vector2(827, 360))

	# --- colour-blind safe marker colour
	if opts != null:
		opts.set_option("colorblind_markers", true, false)
	hd.clear_all()
	_hit(v, player, hd, Vector3(-12, 0, 0), 30.0, 0.05)
	print("colour-blind arc colour: %s" % str(hd.arc_color()))
	await _shot("%s/colorblind.png" % out_dir, Vector2(453, 360))
	if opts != null:
		opts.set_option("colorblind_markers", false, false)

	# --- the arc follows the source when the camera turns away
	hd.clear_all()
	rig.set("yaw", deg_to_rad(90.0))
	await _frames(2)
	_hit(v, player, hd, Vector3(12, 0, 0), 30.0, 0.05)
	print("turned 90 deg: angle %.1f deg (attacker world +X, camera faces -X)" % hd.arc_angle(0))
	await _shot("%s/turned_90.png" % out_dir, Vector2(640, 547))
	rig.set("yaw", 0.0)
	await _frames(2)

	# --- 1920x1080 (root scale 1.5: ring radius 280 px around the 960,540 centre)
	root.size = Vector2i(1920, 1080)
	await _frames(8)
	hd.clear_all()
	_hit(v, player, hd, Vector3(12, 0, 0), 30.0, 0.05)
	_hit(v, player, hd, Vector3(0, 0, 12), 45.0, 0.05)
	await _shot("%s/wide_1920x1080.png" % out_dir, Vector2(1240, 540))

	hd.clear_all()
	v.reset()
	print("shots saved to %s" % out_dir)
	quit(0)