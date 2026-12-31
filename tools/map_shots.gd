extends SceneTree
## Map screenshots (needs a window):
##   godot --path . --script res://tools/map_shots.gd -- <dir> [label]
## Walks the player through a few places (revealing fog), then saves: the play view with
## the minimap, a close crop of the minimap, the minimap with the body facing east and south
## against a camera looking elsewhere (head_east, head_south), the full map at the open zoom,
## zoomed out (1×) and zoomed in (3×) on a site, with the keyboard hint (full_kbd) and the
## gamepad hint (full_pad).

var dir := "user://map_shots"
var label := "map"

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		dir = args[0]
	if args.size() > 1:
		label = args[1]
	DirAccess.make_dir_recursive_absolute(dir)
	call_deferred("_run")

func _shot(name: String, crop := Rect2i()) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	if crop.size.x > 0:
		img = img.get_region(crop)
	var path := "%s/%s_%s.png" % [dir, label, name]
	img.save_png(path)
	print("saved ", path)

func _wait(s: float) -> void:
	await create_timer(s, true).timeout

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await _wait(1.5)
	var player := main.get_node("Player") as CharacterBody3D
	var rig = main.get_node("Player/CameraRig")
	var data := main.get_node("MapData") as MapData
	var full := main.get_node("WorldMap") as WorldMap
	var mini := main.get_node("Minimap") as Minimap
	# walk the fog open: the depot, the platform, the dispatch quarter, the east platform
	for p in [Vector3(-26, 2, 8), Vector3(-8, 2, 6), Vector3(-14, 2, -14), Vector3(-30, 2, 30), Vector3(20, 2, 4), Vector3(12, 2, -20), Vector3(0, 2, 0)]:
		player.global_position = p
		await _wait(0.35)
	player.global_position = Vector3(14, 2, 2)
	rig.yaw = deg_to_rad(-70)
	data.add_marker("quest", Vector3(-28, 0, -34), "Switchyard Shed")
	data.set_waypoint(Vector2(30, 30))
	data.refresh()
	await _wait(1.0)
	await _shot("play")
	var s: float = root.size.x / 1280.0
	var mini_crop := Rect2i(Vector2i(int((1280 - 22 - 180 - 30) * s), 0), Vector2i(int(240 * s), int(240 * s)))
	await _shot("minimap", mini_crop)
	# the minimap follows the body, not the camera: camera stays at -70°, body faces east then south
	var model := player.get_node("Model") as Node3D
	model.rotation.y = -PI / 2
	await _wait(1.1)
	await _shot("head_east", mini_crop)
	model.rotation.y = PI
	await _wait(1.1)
	await _shot("head_south", mini_crop)
	full.open()
	await _wait(0.6)
	await _shot("full")
	await _shot("full_kbd")
	var pad := InputEventJoypadButton.new()
	pad.button_index = JOY_BUTTON_LEFT_SHOULDER
	pad.pressed = true
	full._handle_pad_button(pad)
	await _wait(0.3)
	await _shot("full_pad")
	full._pad_mode = false
	full._sync_hint()
	full.set_zoom(1.0)
	await _wait(0.2)
	await _shot("full_1x")
	full.set_zoom(3.0)
	full.center = Vector2(-22, 6)
	full._clamp_center()
	full._apply_view()
	await _wait(0.2)
	await _shot("full_3x")
	full.close()
	await _wait(0.4)
	quit(0)
