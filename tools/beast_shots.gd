extends SceneTree
## Windowed compare shots + fps with 10 of each (Story 040, Amendment 1):
##   godot --path . --script res://tools/beast_shots.gd -- <out_dir> [label]
## Hides the HUD and every other actor/label while shooting, saves
## <label>_<beast>_front.png / _side.png for every pair (one row, nothing in the way), a wide
## shot of the row, and prints fps with 10 of ours, 10 pack animals and both sets on screen.

var _out_dir := "user://beast_shots"
var _label := "animals_q"

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out_dir = args[0]
	if args.size() > 1:
		_label = args[1]
	DirAccess.make_dir_recursive_absolute(_out_dir)
	call_deferred("_run")

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _snap(file: String) -> void:
	await _frames(2)
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/%s" % [_out_dir, file])
	print("saved ", file)

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(90)
	var compare := main.get_node_or_null("BeastCompare") as BeastCompare
	if compare == null:
		push_error("BeastCompare missing from main scene")
		quit(1)
		return
	compare.set_compare(true)
	await _frames(10)
	print("compare spot at (%.1f, %.1f) yaw %.0f deg: %d obstacles, clearance %.2f m (nearest %s), row span %.2f m, local %.2f m" % [compare.center.x, compare.center.z, rad_to_deg(compare.row_yaw), compare.obstacle_count, compare.spot_clearance, compare.spot_nearest, compare.spot_flatness_span, compare.spot_local_flatness])
	# no HUD in the pictures: hide every CanvasLayer while shooting
	var hidden_canvases: Array[CanvasLayer] = []
	for node in main.find_children("*", "CanvasLayer", true, false):
		var layer := node as CanvasLayer
		if layer != null and layer.visible:
			hidden_canvases.append(layer)
			layer.visible = false
	var world_labels: Array[Label3D] = []
	for node in main.find_children("*", "Label3D", true, false):
		var lbl := node as Label3D
		if lbl != null and lbl.visible:
			world_labels.append(lbl)
	var cam := Camera3D.new()
	cam.name = "BeastShotCamera"
	cam.fov = 50.0
	cam.near = 0.05
	cam.far = 400.0
	main.add_child(cam)
	cam.current = true
	cam.make_current()
	var actors := compare.actors
	var pairs: Array = []
	for i in range(0, actors.size(), 2):
		pairs.append([actors[i], actors[i + 1]])
	var center := compare.center
	var row3 := Vector3(compare.row_dir.x, 0.0, compare.row_dir.y)
	var face3 := Vector3(compare.face_dir.x, 0.0, compare.face_dir.y)
	for index in pairs.size():
		var ours: BeastCompareActor = pairs[index][0]
		var pack: BeastCompareActor = pairs[index][1]
		# nothing in the way: only this pair and its two labels are visible
		for actor in actors:
			actor.visible = actor == ours or actor == pack
		for lbl in world_labels:
			lbl.visible = lbl == ours.label or lbl == pack.label
		await _frames(2)
		var mid := (ours.global_position + pack.global_position) * 0.5
		var height := maxf(float(BeastPack.pair(ours.enemy_id).get("ours_height", 1.0)), 0.5)
		var dist := clampf(height * 1.8 + 1.6, 3.4, 8.0)
		var look := mid + Vector3(0.0, height * 0.52 + 0.25, 0.0)
		var name := ours.enemy_id
		cam.global_position = mid + face3 * (dist * 1.15) + Vector3(0.0, height * 0.55 + 0.6, 0.0)
		cam.look_at(look)
		await _snap("%s_%s_front.png" % [_label, name])
		cam.global_position = mid + row3 * (dist * 1.25) + face3 * 0.25 + Vector3(0.0, height * 0.55 + 0.6, 0.0)
		cam.look_at(look)
		await _snap("%s_%s_side.png" % [_label, name])
	# restore actors/labels for the wide shot; keep the sign hidden so the row reads clean
	for actor in actors:
		actor.visible = true
	var actor_labels: Array[Label3D] = []
	for actor in actors:
		actor_labels.append(actor.label)
	for lbl in world_labels:
		lbl.visible = lbl in actor_labels
	if compare.sign_label != null:
		compare.sign_label.visible = false
	cam.fov = 55.0
	cam.global_position = center + face3 * (float(compare.compare_config().get("stand_distance", 12.0)) + 3.5) + Vector3(0.0, 4.2, 0.0)
	cam.look_at(center + Vector3(0.0, 1.4, 0.0))
	await _snap("%s_wide.png" % _label)
	cam.fov = 50.0
	# ---- fps with 10 of each -------------------------------------------------------------
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	if compare.actors_root != null:
		compare.actors_root.visible = false
	var arena := Node3D.new()
	arena.name = "FpsArena"
	main.add_child(arena)
	var definitions := {}
	for entry in Spawner.definitions():
		if entry is Dictionary and entry.get("id") is String:
			definitions[str(entry.id)] = entry
	var ids := BeastPack.mapped_ids()
	var ours_group: Array[BeastCompareActor] = []
	var pack_group: Array[BeastCompareActor] = []
	var arena_center := center - face3 * 1.0
	var terrain := main.get_node_or_null("Terrain") as Terrain3D
	for slot in 10:
		var def: Dictionary = definitions[ids[slot % ids.size()]]
		var pair := BeastPack.pair(ids[slot % ids.size()])
		var height := float(pair.get("ours_height", 1.0))
		var row := slot / 5
		var col := slot % 5
		var at := arena_center + row3 * ((col - 2) * 3.0) + face3 * (-row * 3.4)
		if terrain != null and terrain.data != null:
			at.y = float(terrain.data.get_height(at))
		var ours := BeastCompareActor.new()
		arena.add_child(ours)
		ours.setup_ours(def, "")
		ours.label.visible = false
		ours.base_pos = at
		ours.global_position = at
		ours.lane_dir = face3
		ours.walk_range = 0.01
		ours.cycle_offset = 0.0
		ours_group.append(ours)
		var pack := BeastCompareActor.new()
		arena.add_child(pack)
		pack.setup_pack(str(pair.get("pack", "")), height, "")
		pack.label.visible = false
		pack.base_pos = at + face3 * 1.5
		pack.global_position = pack.base_pos
		pack.lane_dir = face3
		pack.walk_range = 0.01
		pack.cycle_offset = 0.0
		pack_group.append(pack)
	cam.global_position = arena_center + face3 * 9.5 + Vector3(0.0, 3.0, 0.0)
	cam.look_at(arena_center - face3 * 1.7 + Vector3(0.0, 1.0, 0.0))
	await _frames(20)
	var fps_ours := await _measure_fps(ours_group, pack_group, true, false)
	print("fps 10 ours: %.1f" % fps_ours)
	var fps_pack := await _measure_fps(ours_group, pack_group, false, true)
	print("fps 10 pack: %.1f" % fps_pack)
	var fps_both := await _measure_fps(ours_group, pack_group, true, true)
	print("fps 10 each (both visible): %.1f" % fps_both)
	await _snap("%s_fps_10_each.png" % _label)
	for layer in hidden_canvases:
		if is_instance_valid(layer):
			layer.visible = true
	print("Result: 0 failure(s)")
	quit(0)

func _measure_fps(ours_group: Array[BeastCompareActor], pack_group: Array[BeastCompareActor], show_ours: bool, show_pack: bool) -> float:
	for actor in ours_group:
		actor.visible = show_ours
	for actor in pack_group:
		actor.visible = show_pack
	await _frames(30)
	var step := 1.0 / 60.0
	for i in 30:
		for actor in ours_group:
			if show_ours:
				actor.step("walk", 0.0, step)
		for actor in pack_group:
			if show_pack:
				actor.step("walk", 0.0, step)
		await process_frame
	var t0 := Time.get_ticks_usec()
	for i in 160:
		for actor in ours_group:
			if show_ours:
				actor.step("walk", 0.0, step)
		for actor in pack_group:
			if show_pack:
				actor.step("walk", 0.0, step)
		await process_frame
	return 160.0 / ((Time.get_ticks_usec() - t0) / 1e6)
