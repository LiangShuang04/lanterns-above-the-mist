extends SceneTree
## Windowed hold screenshots for story 008:
##   godot --path . --script res://tools/hold_shots.gd -- <out_dir>
## Loads main.tscn (no autosave, like tools/item_shots.gd), hides every CanvasLayer,
## equips each of the 15 weapons in turn on the player standing idle and saves
## <id>_front.png and <id>_side.png with a camera 2.5 m from the player at hip
## height; then quits. Do not run it headless: the capture needs the windowed
## viewport texture.

const MAIN_SCENE := "res://scenes/main.tscn"
const HIP_HEIGHT := 0.95
const SHOT_DISTANCE := 2.5

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("hold_shots timed out")
		quit(1)
	)

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _run() -> void:
	var out_dir := "shots_out"
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if not out_dir.begins_with("/") and not out_dir.begins_with("user://") and not out_dir.begins_with("res://"):
		out_dir = ProjectSettings.globalize_path("res://").path_join(out_dir)
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1280, 720)

	var main := load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(4)

	var dn := main.get_node_or_null("DayNight")
	if dn and dn.has_method("set_hour"):
		dn.set("paused", true)
		dn.call("set_hour", 16.5)
	var weather := main.get_node_or_null("Weather")
	if weather and weather.has_method("force"):
		weather.call("force", 0.0)

	var gs := root.get_node_or_null("GameState")
	if gs:
		gs.set("autosave_enabled", false)
		gs.set("save_dir", "user://hold_shots_tmp_saves")
		if gs.has_method("reset_progress"):
			gs.call("reset_progress")
	Game.vitals().reset()

	# Wait for the loading overlay to finish and fade away.
	for i in 240:
		var loading := main.get_node_or_null("Loading")
		if loading == null or not is_instance_valid(loading):
			break
		await process_frame
	await _frames(20)

	# Hide every overlay (HUD, pack screen, toasts, hints) and freeze the world's
	# spawned enemies and NPCs so nothing wanders into or attacks during a shot.
	for layer in root.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	for group in ["enemy", "npc"]:
		for actor in get_nodes_in_group(group):
			if actor.has_method("set_physics_process"):
				actor.set_physics_process(false)
				actor.set_process(false)

	var player := main.get_node("Player") as CharacterBody3D
	var inv := Game.inventory()
	var rig := player.get_node_or_null("CameraRig")
	if rig:
		rig.set_process(false)
		rig.set_physics_process(false)
	var inter := player.get_node_or_null("Interactor")
	if inter:
		inter.set_physics_process(false)
		if inter.get("prompt") is Label:
			(inter.get("prompt") as Label).visible = false
	player.get_node("Model").rotation.y = 0.0
	player.velocity = Vector3.ZERO
	await _frames(10)

	# A dedicated shot camera; the rig's own camera must not fight for "current".
	var cam := Camera3D.new()
	cam.name = "HoldShotCamera"
	cam.fov = 50.0
	main.add_child(cam)
	cam.make_current()
	var focus := player.global_position + Vector3.UP * HIP_HEIGHT
	await _frames(6)

	var weapons: Array = Game.items().all_items().filter(func(it): return it.category == "weapon")
	print("hold_shots: %d weapons into %s" % [weapons.size(), out_dir])
	for item in weapons:
		var id := str(item.get("id", ""))
		inv.clear()
		if inv.add(id, 1) <= 0:
			push_warning("hold_shots: could not add %s" % id)
			continue
		var slot: int = inv.slots.find_custom(func(s): return s.get("id") == id)
		if not inv.equip(slot):
			push_warning("hold_shots: could not equip %s" % id)
			continue
		await _frames(12) # the idle hang settles into the palm
		for view in [["front", Vector3(0.0, 0.0, -SHOT_DISTANCE)], ["side", Vector3(SHOT_DISTANCE, 0.0, 0.0)]]:
			cam.global_position = player.global_position + Vector3.UP * HIP_HEIGHT + (view[1] as Vector3)
			cam.look_at_from_position(cam.global_position, focus, Vector3.UP)
			await _frames(8)
			await _capture(out_dir, "%s_%s" % [id, str(view[0])])
	print("hold_shots: saved %d PNGs into %s" % [weapons.size() * 2, out_dir])
	quit(0)

func _capture(out_dir: String, name: String) -> void:
	await _frames(6)
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	img.save_png(out_dir.path_join(name + ".png"))
	print("hold_shots: %s.png %dx%d mean=%.3f" % [name, img.get_width(), img.get_height(), _mean_lum(img)])

func _mean_lum(img: Image) -> float:
	if img == null:
		return 0.0
	var total := 0.0
	var n := 0
	for y in range(0, img.get_height(), 8):
		for x in range(0, img.get_width(), 8):
			var c := img.get_pixel(x, y)
			total += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			n += 1
	return total / maxf(1.0, float(n))