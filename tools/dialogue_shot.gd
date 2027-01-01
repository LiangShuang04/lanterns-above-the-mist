extends SceneTree
## Windowed dialogue camera capture (run with a window, not --headless):
##   godot --path . --script res://tools/dialogue_shot.gd -- <out_dir>
## Loads the real world with continue/autosave off, stands the player 2 m in front of
## each of the four story NPCs, opens their dialogue, waits for the two-shot glide and
## saves <out_dir>/<npc_id>.png. Also saves before_open.png (gameplay view before the
## first dialogue) and after_close.png (same view after closing it). Writes only to
## out_dir. Prints per-shot mean brightness and the dialogue camera state.

const MAIN_SCENE := "res://scenes/main.tscn"
const STAND_DISTANCE := 2.0
const SETTLE_FRAMES := 40
const MAX_GLIDE_FRAMES := 180
const MAX_LOADING_FRAMES := 300

func _initialize() -> void:
	call_deferred("_run")
	create_timer(180.0).timeout.connect(func():
		push_error("dialogue_shot timed out")
		quit(1)
	)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _mean_lum(img: Image) -> float:
	if img == null:
		return 0.0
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

func _capture(out_dir: String, file_name: String) -> Dictionary:
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	var path := "%s/%s.png" % [out_dir, file_name]
	var err := img.save_png(path)
	return {"path": path, "img": img, "err": err}

func _wait_idle(ui: DialogueUI) -> void:
	for i in MAX_GLIDE_FRAMES:
		var dc := DialogueCamera.find_for(ui)
		if dc == null or not dc.is_active():
			break
		await process_frame
	await _frames(2)

func _place_player(main: Node3D, npc: Npc, terrain: Terrain3D) -> void:
	var player := main.get_node_or_null("Player") as CharacterBody3D
	if player == null:
		return
	var front := -npc.global_transform.basis.z
	front.y = 0.0
	if front.length() < 0.01:
		front = Vector3(0, 0, -1)
	front = front.normalized()
	var pos := npc.global_position + front * STAND_DISTANCE
	if terrain != null and terrain.data != null:
		var h: float = terrain.data.get_height(Vector3(pos.x, 0.0, pos.z))
		if is_finite(h):
			pos.y = h + 0.1
	player.velocity = Vector3.ZERO
	player.global_position = pos
	var rig := main.get_node_or_null("Player/CameraRig") as Node3D
	if rig != null:
		var to_npc := npc.global_position - pos
		to_npc.y = 0.0
		if to_npc.length() > 0.01:
			to_npc = to_npc.normalized()
			rig.set("yaw", atan2(-to_npc.x, -to_npc.z))
		rig.set("pitch", deg_to_rad(14.0))

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://dialogue_shots"
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1280, 720)
	var gs := root.get_node_or_null("GameState")
	if gs != null:
		gs.set("continue_on_start", false)
		gs.set("autosave_enabled", false)
		gs.set("save_dir", "user://dialogue_shots_tmp_saves")
		if gs.has_method("reset_progress"):
			gs.call("reset_progress")
	var main := load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(20)
	for i in MAX_LOADING_FRAMES:
		var loading := main.get_node_or_null("Loading")
		if loading == null or not is_instance_valid(loading):
			break
		await process_frame
	await _frames(20)

	var terrain := main.get_node_or_null("Terrain") as Terrain3D
	var ui := get_first_node_in_group("dialogue_ui") as DialogueUI
	if ui == null:
		push_error("dialogue_shot: DialogueUI not found")
		quit(1)
		return
	if gs != null and gs.has_method("reset_progress"):
		gs.call("reset_progress")
	var barks := main.get_node_or_null("Story/NpcBarks") as NpcBarks
	if barks != null:
		barks.auto_enabled = false

	var npcs: Array[Npc] = []
	for n in get_nodes_in_group("npc"):
		if n is Npc:
			var npc := n as Npc
			if npc.npc_id != "" and not npc.data.is_empty():
				npcs.append(npc)
	npcs.sort_custom(func(a: Npc, b: Npc): return a.npc_id < b.npc_id)
	if npcs.is_empty():
		push_error("dialogue_shot: no story NPCs with dialogue found")
		quit(1)
		return
	print("dialogue_shot: %d NPCs (%s)" % [npcs.size(), ", ".join(npcs.map(func(n: Npc): return n.npc_id))])

	var first := true
	var failures := 0
	for npc in npcs:
		_place_player(main, npc, terrain)
		await _frames(SETTLE_FRAMES)
		if first:
			first = false
			var before := await _capture(out_dir, "before_open")
			var bimg := before["img"] as Image
			print("dialogue_shot: %s  %dx%d mean=%.3f" % [before["path"], bimg.get_width(), bimg.get_height(), _mean_lum(bimg)])
			if int(before["err"]) != OK:
				failures += 1

		ui.open(npc, npc.data)
		var dc := DialogueCamera.find_for(ui)
		var held := false
		for i in MAX_GLIDE_FRAMES:
			if dc != null and dc.is_holding():
				held = true
				break
			await process_frame
		await _frames(2)
		var active_cam := root.get_viewport().get_camera_3d()
		var shot := await _capture(out_dir, npc.npc_id.validate_filename())
		var simg := shot["img"] as Image
		var ok: bool = held and dc != null and dc.is_active() and ui.is_open() and int(shot["err"]) == OK
		var cam_name := str(active_cam.name) if active_cam != null else "<none>"
		print("dialogue_shot: %s  %dx%d mean=%.3f  npc=%s  held=%s  cam=%s" % [shot["path"], simg.get_width(), simg.get_height(), _mean_lum(simg), npc.npc_id, str(held), cam_name])
		if not ok:
			failures += 1
		ui.close()
		await _wait_idle(ui)

		if npc == npcs[0]:
			var after := await _capture(out_dir, "after_close")
			var aimg := after["img"] as Image
			print("dialogue_shot: %s  %dx%d mean=%.3f" % [after["path"], aimg.get_width(), aimg.get_height(), _mean_lum(aimg)])
			if int(after["err"]) != OK:
				failures += 1
	print("dialogue_shot: done, %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
