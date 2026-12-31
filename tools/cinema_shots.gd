extends SceneTree
## Windowed cinematic captures (run with a window, not --headless):
##   godot --path . --script res://tools/cinema_shots.gd -- <out_dir>
## Saves six PNGs to <out_dir>, two per sequence:
##   cinema_opening_1.png      (title + first narration), cinema_opening_2.png (mid fly-over)
##   cinema_ending_1.png       (ninth lantern lit + first epilogue line)
##   cinema_ending_2.png       (THE END card)
##   cinema_ending_rest_1.png  (ninth lantern dark + the sea's cool light)
##   cinema_ending_rest_2.png  (THE END card, rest subtitle)
## Also prints per-image mean brightness and the average frame rate.

const MAIN_SCENE := "res://scenes/main.tscn"
const DATA_PATH := "res://data/cinematics.json"

func _init() -> void:
	call_deferred("_run")

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir: String = args[0] if args.size() > 0 else "user://cinema_shots"
	DirAccess.make_dir_recursive_absolute(out_dir)
	var main := load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(120)
	var cin := main.get_node_or_null("Story/Cinematics") as Cinematics
	if cin == null:
		push_error("cinema_shots: Story/Cinematics not found")
		quit(1)
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	if not data is Dictionary:
		push_error("cinema_shots: cannot read %s" % DATA_PATH)
		quit(1)
		return
	var o: Dictionary = data.get("opening", {}) if data.get("opening") is Dictionary else {}
	var e: Dictionary = data.get("ending", {}) if data.get("ending") is Dictionary else {}

	if not cin.play_opening():
		push_error("cinema_shots: play_opening failed")
		quit(1)
		return
	cin.rate = 0.0001
	var t1 := maxf(float(o.get("title_start", 0.6)) + float(o.get("title_fade", 0.7)) + 0.3, float(o.get("line_start", 2.6)) + float(o.get("line_fade", 0.5)) + 0.3)
	cin.seek(t1)
	await _frames(10)
	_snap(out_dir, "cinema_opening_1.png")
	var t2 := float(o.get("line_start", 2.6)) + 3.0 * float(o.get("line_time", 4.5)) + float(o.get("line_fade", 0.5)) + 0.3
	t2 = minf(t2, float(o.get("total", 34.0)) - float(o.get("outro_fade", 1.4)) - 0.5)
	cin.seek(t2)
	await _frames(10)
	_snap(out_dir, "cinema_opening_2.png")
	cin.skip()
	await _frames(8)

	if not cin.play_ending():
		push_error("cinema_shots: play_ending failed")
		quit(1)
		return
	cin.rate = 0.0001
	cin.seek(float(e.get("light_start", 0.8)) + float(e.get("light_time", 2.6)) + 0.4)
	await _frames(40)
	_snap(out_dir, "cinema_ending_1.png")
	cin.seek(float(e.get("end_start", 20.6)) + float(e.get("end_fade", 0.9)) + 0.6)
	await _frames(12)
	_snap(out_dir, "cinema_ending_2.png")
	cin.skip()
	await _frames(6)

	# Second ending: the lantern is left dark, cool mist, the sea's own light.
	main.queue_free()
	await _frames(8)
	main = load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(120)
	cin = main.get_node_or_null("Story/Cinematics") as Cinematics
	if cin == null:
		push_error("cinema_shots: Story/Cinematics not found for the rest ending")
		quit(1)
		return
	var er: Dictionary = data.get("ending_rest", {}) if data.get("ending_rest") is Dictionary else {}
	if not cin.play_ending("rest"):
		push_error("cinema_shots: play_ending(rest) failed")
		quit(1)
		return
	cin.rate = 0.0001
	cin.seek(float(er.get("light_start", 0.8)) + float(er.get("light_time", 2.6)) + 0.4)
	await _frames(40)
	_snap(out_dir, "cinema_ending_rest_1.png")
	cin.seek(float(er.get("end_start", 20.6)) + float(er.get("end_fade", 0.9)) + 0.6)
	await _frames(12)
	_snap(out_dir, "cinema_ending_rest_2.png")
	cin.skip()
	await _frames(6)

	var t0 := Time.get_ticks_usec()
	await _frames(120)
	var fps := 120.0 / maxf(0.0001, (Time.get_ticks_usec() - t0) / 1e6)
	print("fps %.1f" % fps)
	print("cinema_shots: saved 6 PNGs to %s" % out_dir)
	quit(0)

func _snap(out_dir: String, file_name: String) -> void:
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/%s" % [out_dir, file_name])
	print("%-22s mean %.3f" % [file_name, _mean_lum(img)])

func _mean_lum(img: Image) -> float:
	if img == null:
		return 0.0
	var w := img.get_width()
	var h := img.get_height()
	var total := 0.0
	var n := 0
	for y in range(0, h, 8):
		for x in range(0, w, 8):
			var c := img.get_pixel(x, y)
			total += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			n += 1
	return total / maxf(1.0, float(n))
