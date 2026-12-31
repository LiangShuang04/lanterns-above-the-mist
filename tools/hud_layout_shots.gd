extends SceneTree
## Windowed layout capture for the lead (story 002 AC-5 + amendment 1):
##   godot --path . --script res://tools/hud_layout_shots.gd -- <out_dir>
## Saves hud_layout_1280x720.png and hud_layout_1920x1080.png with the controls hint,
## the crosshair, an ENTERING banner and a toast all showing, and prints their rects.

func _hide_map_banner(owner_node: Node) -> void:
	if owner_node == null or not is_instance_valid(owner_node):
		return
	var tw = owner_node.get("_banner_tween")
	if tw is Tween and (tw as Tween).is_valid():
		(tw as Tween).kill()
	var b = owner_node.get("banner")
	if b is CanvasItem:
		(b as CanvasItem).modulate.a = 0.0
		(b as CanvasItem).visible = false

func _crosshair_rect(hud: Hud) -> Rect2:
	var s: float = hud.root.scale.x
	var p: Vector2 = hud.crosshair.get_global_rect().position
	var r := 14.0 * s
	return Rect2(p - Vector2(r, r), Vector2(r * 2.0, r * 2.0))

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir := args[0] if args.size() > 0 else "user://hud_layout_shots"
	call_deferred("_run", out_dir)
	create_timer(90.0).timeout.connect(func():
		push_error("hud_layout_shots timed out")
		quit(1))

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _run(out_dir: String) -> void:
	var dir := ProjectSettings.globalize_path(out_dir)
	DirAccess.make_dir_recursive_absolute(dir)
	root.size = Vector2i(1280, 720)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(60)
	await create_timer(1.0).timeout
	var hud: Hud = main.get_node_or_null("HUD") as Hud
	check(hud != null, "HUD exists")
	if hud == null:
		quit(1)
		return
	var site := "Tidewatch Terrace"
	if hud.landmarks != null and hud.landmarks.sites.size() > 0:
		var best := ""
		for m in hud.landmarks.sites:
			if m.name.length() > best.length():
				best = m.name
		if best != "":
			site = best
	# Freeze the map's banner producers so no map banner pops over the shot, and stop the
	# camera from hiding the hint while the mouse is captured for the crosshair.
	var data := main.get_node_or_null("MapData") as MapData
	if data != null:
		if data.travel != null:
			data.travel.set_process(false)
			_hide_map_banner(data.travel)
		if data.discoveries != null:
			data.discoveries.set_process(false)
			_hide_map_banner(data.discoveries)
	var player := main.get_node_or_null("Player") as Node3D
	var rig = player.get_node_or_null("CameraRig") if player != null else null
	if rig != null:
		rig.set_process(false)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	var toast_text := "The mist thins and the ward-stones hum along the lantern path."
	for sz in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.size = sz
		await _frames(12)
		hud._hint_t = 999.0
		hud._hint_elapsed = 0.0
		hud.hint.visible = true
		hud.hint.modulate.a = 1.0
		hud.crosshair.visible = true
		hud.banner_line("ENTERING", site)
		hud.toast(toast_text)
		await create_timer(0.6).timeout
		await _frames(2)
		hud.crosshair.visible = true
		hud.hint.visible = true
		hud.hint.modulate.a = 1.0
		var tag := "%dx%d" % [sz.x, sz.y]
		var img := root.get_viewport().get_texture().get_image()
		var path := "%s/hud_layout_%s.png" % [dir, tag]
		img.save_png(path)
		print("SHOT %s  hint=%s banner=%s toast=%s crosshair=%s (visible %s)  -> %s" % [tag, str(hud.hint.get_global_rect()), str(hud.banner.get_global_rect()), str(hud.toast_label.get_global_rect()), str(_crosshair_rect(hud)), str(hud.crosshair.visible), path])
	print("shots saved to %s" % dir)
	quit(0)

func check(cond: bool, what: String) -> void:
	if cond:
		print("PASS ", what)
	else:
		print("FAIL ", what)
