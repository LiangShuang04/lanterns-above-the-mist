extends SceneTree
## Windowed bark capture: one PNG with a floating NPC bark visible above the head.
##   godot --path . --script res://tools/bark_shots.gd -- <out_dir>
## Saves <out_dir>/bark_<npc_id>.png and prints the line and bubble visibility.

func _init() -> void:
	call_deferred("_run")

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _mean_lum(img: Image) -> float:
	var w := img.get_width()
	var h := img.get_height()
	if w == 0 or h == 0:
		return 0.0
	var total := 0.0
	var n := 0
	for y in range(0, h, 8):
		for x in range(0, w, 8):
			var c := img.get_pixel(x, y)
			total += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			n += 1
	return total / maxf(1.0, float(n))

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://bark_shots"
	DirAccess.make_dir_recursive_absolute(out_dir)
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(90)
	var story := main.get_node_or_null("Story")
	var barks: NpcBarks = null
	if story != null:
		barks = story.get_node_or_null("NpcBarks") as NpcBarks
	if barks == null:
		push_error("bark_shots: Story/NpcBarks not found")
		quit(1)
		return
	var npcs := get_nodes_in_group("npc")
	npcs.sort_custom(func(a, b): return str(a.get("npc_id")) < str(b.get("npc_id")))
	var npc: Npc = null
	for n in npcs:
		if str(n.get("npc_id")) == "herbalist_lin":
			npc = n as Npc
			break
	if npc == null and not npcs.is_empty():
		npc = npcs[0] as Npc
	if npc == null:
		push_error("bark_shots: no story NPC found")
		quit(1)
		return
	barks.auto_enabled = false
	barks.reset_timers()
	var line := barks.force_bark(npc, "default")
	if line == "":
		push_error("bark_shots: force_bark returned no line")
		quit(1)
		return
	var terrain := main.get_node_or_null("Terrain") as Terrain3D
	var front := -npc.global_transform.basis.z
	front.y = 0.0
	if front.length() < 0.01:
		front = Vector3(0, 0, -1)
	front = front.normalized()
	var eye := npc.global_position + front * 5.0 + Vector3.UP * 1.75
	if terrain != null and terrain.data != null:
		eye.y = maxf(eye.y, terrain.data.get_height(Vector3(eye.x, 0.0, eye.z)) + 1.75)
	var target := npc.global_position + Vector3.UP * 1.75
	var old_cam := root.get_viewport().get_camera_3d()
	var cam := Camera3D.new()
	cam.name = "BarkShotCam"
	cam.fov = 44.0
	cam.near = 0.05
	main.add_child(cam)
	cam.global_position = eye
	cam.look_at(target, Vector3.UP)
	cam.make_current()
	for i in 90:
		if barks.bubble_alpha(npc) > 0.92:
			break
		await process_frame
	await _frames(2)
	var alpha := barks.bubble_alpha(npc)
	var shown := barks.bubble_text(npc)
	var vp := root.get_viewport().get_visible_rect().size
	var top_pt := cam.unproject_position(npc.global_position + Vector3.UP * 3.45)
	var bot_pt := cam.unproject_position(npc.global_position + Vector3.UP * 0.0)
	var framed := top_pt.y >= 0.0 and bot_pt.y <= vp.y and top_pt.x >= 0.0 and top_pt.x <= vp.x
	var img := root.get_viewport().get_texture().get_image()
	var id := str(npc.get("npc_id"))
	var path := "%s/bark_%s.png" % [out_dir, id.validate_filename()]
	img.save_png(path)
	var ok := shown == line and alpha > 0.5 and framed
	print("bark_shots: %s  %dx%d mean=%.3f  npc=%s  alpha=%.2f  visible=%s  in_frame=%s  line='%s'" % [path, img.get_width(), img.get_height(), _mean_lum(img), id, alpha, str(shown == line and alpha > 0.5), str(framed), shown])
	if old_cam != null and is_instance_valid(old_cam):
		old_cam.make_current()
	quit(0 if ok else 1)
