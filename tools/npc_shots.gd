extends SceneTree
## Windowed NPC portraits: one PNG per NPC, camera 3 m in front at chest height.
##   godot --path . --script res://tools/npc_shots.gd -- <out_dir>
## Saves <out_dir>/npc_<id>.png and prints the quest marker shown above each NPC.

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://npc_shots"
	DirAccess.make_dir_recursive_absolute(out_dir)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _frames(90)
	var terrain := main.get_node_or_null("Terrain") as Terrain3D
	var old_cam := root.get_viewport().get_camera_3d()
	var cam := Camera3D.new()
	cam.name = "NpcShotCam"
	cam.fov = 42.0
	cam.near = 0.05
	main.add_child(cam)
	var npcs := get_nodes_in_group("npc")
	npcs.sort_custom(func(a, b): return str(a.get("npc_id")) < str(b.get("npc_id")))
	for n in npcs:
		var npc := n as Node3D
		if npc == null:
			continue
		var front := -npc.global_transform.basis.z
		front.y = 0.0
		if front.length() < 0.01:
			front = Vector3(0, 0, -1)
		front = front.normalized()
		# ~4 m in front, aimed at mid-height so the whole body, head and quest marker (y ~2.7) fit
		var eye := npc.global_position + front * 4.0 + Vector3.UP * 1.50
		if terrain != null and terrain.data != null:
			eye.y = maxf(eye.y, terrain.data.get_height(Vector3(eye.x, 0.0, eye.z)) + 1.50)
		var target := npc.global_position + Vector3.UP * 1.40
		cam.global_position = eye
		cam.look_at(target, Vector3.UP)
		cam.make_current()
		await _frames(8)
		var vp := root.get_viewport().get_visible_rect().size
		var top_pt := cam.unproject_position(npc.global_position + Vector3.UP * 2.75)
		var bot_pt := cam.unproject_position(npc.global_position + Vector3.UP * 0.05)
		var framed := top_pt.y >= 0.0 and bot_pt.y <= vp.y and top_pt.x >= 0.0 and top_pt.x <= vp.x
		var img := root.get_viewport().get_texture().get_image()
		var id := str(npc.get("npc_id"))
		var path := "%s/npc_%s.png" % [out_dir, id.validate_filename()]
		img.save_png(path)
		var sym := ""
		if npc.has_method("marker_text"):
			sym = str(npc.call("marker_text"))
		print("npc_shots: %s  %dx%d mean=%.3f  marker='%s'  head+marker_in_frame=%s (top=%.0f bottom=%.0f of %.0f)" % [path, img.get_width(), img.get_height(), _mean_lum(img), sym, str(framed), top_pt.y, bot_pt.y, vp.y])
	if old_cam != null and is_instance_valid(old_cam):
		old_cam.make_current()
	quit(0)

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

func _frames(n: int) -> void:
	for i in n:
		await process_frame
