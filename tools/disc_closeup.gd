extends SceneTree
## Windowed close-up of the bronze dais disc by the censer:
##   godot --path . --script res://tools/disc_closeup.gd [-- <out_dir>]
## Saves <out_dir>/dais_bronze_disc_closeup.png (default ./shots_out) from the real game
## viewport in clear midday light, HUD hidden, player moved away, dedicated camera 1.5 m
## from the disc centre looking down. Prints the mean colours of the recessed field and
## the raised rim, and the mean frame luminance.

const MAIN_SCENE := "res://scenes/main.tscn"
const DAY_HOUR := 12.0
const CAM_DIST := 1.5
const CAM_ELEV_DEG := 72.0
const CAM_AZIM_DEG := 20.0
const CAM_FOV := 50.0
const OUT_NAME := "dais_bronze_disc_closeup.png"

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("disc_closeup timed out")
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
	var ignore := out_dir.path_join(".gdignore")
	if not FileAccess.file_exists(ignore):
		var f := FileAccess.open(ignore, FileAccess.WRITE)
		if f != null:
			f.store_string("")
			f.close()
	root.size = Vector2i(1280, 720)

	var main := load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(4)

	var dn := main.get_node_or_null("DayNight")
	if dn and dn.has_method("set_hour"):
		dn.call("set_hour", DAY_HOUR)
		dn.set("paused", true)
	var weather := main.get_node_or_null("Weather")
	if weather and weather.has_method("force"):
		weather.call("force", 0.0)

	var gs := root.get_node_or_null("GameState")
	if gs:
		gs.set("autosave_enabled", false)
		gs.set("save_dir", "user://disc_closeup_tmp_saves")
		if gs.has_method("reset_progress"):
			gs.call("reset_progress")
	Game.vitals().reset()

	for i in 240:
		var loading := main.get_node_or_null("Loading")
		if loading == null or not is_instance_valid(loading):
			break
		await process_frame
	await _frames(20)

	var player := main.get_node("Player") as CharacterBody3D
	var inter := player.get_node_or_null("Interactor")
	if inter:
		inter.set_physics_process(false)
		if inter.get("prompt") is Label:
			(inter.get("prompt") as Label).visible = false
		inter.set("target", null)
	for node in main.find_children("*", "CanvasLayer", true, false):
		(node as CanvasLayer).visible = false
	for child in root.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = false
	player.set_physics_process(false)
	player.set_process(false)
	player.visible = false
	player.global_position += Vector3(32.0, 0.0, 32.0)

	var temple := main.get_node_or_null("SectTemple") as Node3D
	var dais := temple.get_node_or_null("Dais") as Node3D if temple != null else null
	if dais == null:
		push_error("disc_closeup: no SectTemple/Dais node")
		quit(1)
		return
	# The disc top surface is 0.345 + 0.038 m above the dais foot (see SectTemple._disc_rim).
	var disc_center := dais.global_position + Vector3(0.0, 0.345 + 0.030, 0.0)

	var cam := Camera3D.new()
	cam.name = "DiscCloseupCam"
	cam.near = 0.03
	cam.far = 600.0
	cam.fov = CAM_FOV
	main.add_child(cam)
	var el := deg_to_rad(CAM_ELEV_DEG)
	var az := deg_to_rad(CAM_AZIM_DEG)
	var dir := Vector3(cos(el) * sin(az), sin(el), cos(el) * cos(az)).normalized()
	cam.look_at_from_position(disc_center + dir * CAM_DIST, disc_center, Vector3.UP)
	cam.current = true
	await _frames(20)
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	img.save_png(out_dir.path_join(OUT_NAME))

	# 1) verdigris patch at disc angle 8 deg / r 0.62 (SectTemple.BRONZE_DISC_PATCHES[0]),
	# 2) sunlit dark bronze rim at r 0.92 on the far (180 deg) side, 3) a stud,
	# 4) bare bronze in the sunlit recessed field at 180 deg / r 0.70.
	var recess := _patch_mean(img, cam, disc_center + Vector3(cos(deg_to_rad(8.0)) * 0.62, 0.0, sin(deg_to_rad(8.0)) * 0.62))
	var rim := _patch_mean(img, cam, disc_center + Vector3(-0.92, 0.0, 0.0))
	var stud := _patch_mean(img, cam, disc_center + Vector3(cos(TAU * 0.5 / 12.0) * 0.68, 0.013, sin(TAU * 0.5 / 12.0) * 0.68))
	var field := _patch_mean(img, cam, disc_center + Vector3(-0.70, 0.0, 0.0))
	print("disc_closeup: saved %s %dx%d dist=%.2fm elev=%.0f fov=%.0f dais=%s" % [
		out_dir.path_join(OUT_NAME), img.get_width(), img.get_height(),
		(cam.global_position - disc_center).length(), CAM_ELEV_DEG, CAM_FOV,
		str(dais.global_position.snappedf(0.01))])
	print("disc_closeup: mean_lum=%.3f recess_rgb=(%.2f,%.2f,%.2f) rim_rgb=(%.2f,%.2f,%.2f) stud_rgb=(%.2f,%.2f,%.2f) field_rgb=(%.2f,%.2f,%.2f)" % [
		_mean_lum(img), recess.x, recess.y, recess.z, rim.x, rim.y, rim.z, stud.x, stud.y, stud.z, field.x, field.y, field.z])
	quit(0)

func _patch_mean(img: Image, cam: Camera3D, world_pos: Vector3) -> Vector3:
	if cam.is_position_behind(world_pos):
		return Vector3.ZERO
	var p := cam.unproject_position(world_pos)
	var cx := int(round(p.x))
	var cy := int(round(p.y))
	var sum := Vector3.ZERO
	var n := 0
	for dy in range(-4, 5):
		for dx in range(-4, 5):
			var x := cx + dx
			var y := cy + dy
			if x >= 0 and y >= 0 and x < img.get_width() and y < img.get_height():
				var c := img.get_pixel(x, y)
				sum += Vector3(c.r, c.g, c.b)
				n += 1
	return sum / maxf(1.0, float(n))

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
