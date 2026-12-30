extends SceneTree
## Look-and-measure pass (run with a window, not --headless):
##   godot --path . --script res://tools/shots.gd -- <out_dir> [label]
## Takes the same five views every time, saves <out_dir>/<label>_<view>.png, prints brightness
## numbers per view (0 black .. 1 white) and the average frame rate.
## Targets (day): whole 0.35-0.50, white% < 1, hero mean >= 0.22, hero bright >= 0.48,
## hero dark <= 0.16, ground in front >= 0.16, darkest corner nearly black.

const VIEWS := [
	# name, yaw deg, pitch deg, walk action, walk frames
	["start", 0.0, 20.0, "", 0],
	["walk", 150.0, 25.0, "move_forward", 100],
	["toward", -30.0, 5.0, "move_back", 40],
	["sun", 0.0, 8.0, "", 0],          # yaw replaced by the sun's direction
	["high", 60.0, 50.0, "", 0],
]

## Time-of-day views: name, hour, storm (0 = calm). Same camera as the start view so the
## before/after compare. DayNight is paused and the hour set by hand for determinism.
const TIME_VIEWS := [
	["dusk", 19.2, 0.0],
	["night", 23.5, 0.0],
	["storm", 16.5, 1.0],
]

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://shots"
	var label: String = args[1] if args.size() > 1 else "shot"
	DirAccess.make_dir_recursive_absolute(out_dir)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(120)
	var player: Node3D = main.get_node("Player")
	var rig = main.get_node("Player/CameraRig")
	var dn: Node = main.get_node_or_null("DayNight")
	var weather: Node = main.get_node_or_null("Weather")
	if dn and dn.has_method("set_hour"):
		dn.paused = true                 # the five standard views stay at the opening hour
		dn.set_hour(16.5)
	for v in VIEWS:
		var yaw: float = deg_to_rad(v[1])
		if v[0] == "sun":
			var sun := _find_sun(main)
			if sun:
				var to_sun := sun.global_transform.basis.z  # a light shines along -Z, so +Z points at the sun
				# camera forward = (-sin yaw, 0, -cos yaw); point it at the sun
				yaw = atan2(-to_sun.x, -to_sun.z)
		rig.yaw = yaw
		rig.pitch = deg_to_rad(v[2])
		if v[3] != "":
			Input.action_press(v[3])
			# physics ticks, not rendered frames: the walk is the same length at any fps
			for i in v[4]:
				await physics_frame
			Input.action_release(v[3])
		await _frames(30)
		var img := root.get_viewport().get_texture().get_image()
		img.save_png("%s/%s_%s.png" % [out_dir, label, v[0]])
		print("%-7s %s" % [v[0], _measure(img, player, main)])
	for tv in TIME_VIEWS:
		if dn:
			dn.set_hour(tv[1])
		if weather:
			weather.force(tv[2])
		rig.yaw = 0.0
		rig.pitch = deg_to_rad(20.0)
		await _frames(30)
		var timg := root.get_viewport().get_texture().get_image()
		timg.save_png("%s/%s_%s.png" % [out_dir, label, tv[0]])
		print("%-7s %s" % [tv[0], _measure(timg, player, main)])
	if weather:
		weather.force(0.0)             # the fps number below compares with the calm baseline
	if dn:
		dn.set_hour(16.5)
	await _frames(30)
	var t0 := Time.get_ticks_usec()
	await _frames(180)
	print("fps     %.1f" % (180.0 / ((Time.get_ticks_usec() - t0) / 1e6)))
	quit()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _find_sun(n: Node) -> DirectionalLight3D:
	if n is DirectionalLight3D and n.visible:
		return n
	for c in n.get_children():
		var s := _find_sun(c)
		if s:
			return s
	return null

func _lum(c: Color) -> float:
	return c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722

func _measure(img: Image, player: Node3D, main: Node) -> String:
	var w := img.get_width()
	var h := img.get_height()
	var all := PackedFloat32Array()
	var white := 0
	for y in range(0, h, 4):
		for x in range(0, w, 4):
			var l := _lum(img.get_pixel(x, y))
			all.append(l)
			if l > 0.98:
				white += 1
	var cam := root.get_viewport().get_camera_3d()
	var box := _hero_box(player, cam, w, h)
	var hero := PackedFloat32Array()
	var ground := PackedFloat32Array()
	if box.size.x > 2:
		var inner := box.grow_individual(-box.size.x * 0.2, -box.size.y * 0.05, -box.size.x * 0.2, -box.size.y * 0.02)
		for y in range(int(inner.position.y), int(inner.end.y), 2):
			for x in range(int(inner.position.x), int(inner.end.x), 2):
				if x >= 0 and y >= 0 and x < w and y < h:
					hero.append(_lum(img.get_pixel(x, y)))
		for y in range(int(box.end.y), mini(h, int(box.end.y + box.size.y * 0.25)), 2):
			for x in range(int(box.position.x - box.size.x * 0.3), int(box.end.x + box.size.x * 0.3), 2):
				if x >= 0 and y >= 0 and x < w and y < h:
					ground.append(_lum(img.get_pixel(x, y)))
	var s := "whole %.2f  white %.1f%%  darkest %.2f" % [_mean(all), 100.0 * white / all.size(), _pct(all, 0.01)]
	if hero.size() > 0:
		s += "  | hero %.2f dark %.2f bright %.2f  ground %.2f" % [_mean(hero), _pct(hero, 0.05), _pct(hero, 0.95), _mean(ground)]
	else:
		s += "  | hero not in view"
	return s

func _hero_box(player: Node3D, cam: Camera3D, w: int, h: int) -> Rect2:
	var aabb := AABB()
	var first := true
	for m in player.find_children("*", "MeshInstance3D", true, false):
		var a: AABB = m.global_transform * m.get_aabb()
		aabb = a if first else aabb.merge(a)
		first = false
	if first:
		return Rect2()
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for i in 8:
		var p := aabb.get_endpoint(i)
		if cam.is_position_behind(p):
			return Rect2()
		var s := cam.unproject_position(p)
		lo = lo.min(s)
		hi = hi.max(s)
	return Rect2(lo, hi - lo).intersection(Rect2(0, 0, w, h))

func _mean(a: PackedFloat32Array) -> float:
	var t := 0.0
	for v in a:
		t += v
	return t / maxf(1, a.size())

func _pct(a: PackedFloat32Array, q: float) -> float:
	if a.is_empty():
		return 0.0
	var b := a.duplicate()
	b.sort()
	return b[mini(b.size() - 1, int(b.size() * q))]
