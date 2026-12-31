extends SceneTree
## Windowed shop capture (run with a window, not --headless):
##   godot --path . --script res://tools/shop_shots.gd -- <out_dir>
## Opens Trader An's Shardscale Guild stall over the real world with some shards and pack
## items, and saves one PNG: <out_dir>/shop.png. Prints its mean brightness and fps.

const MAIN_SCENE := "res://scenes/main.tscn"

func _initialize() -> void:
	call_deferred("_run")
	create_timer(90.0).timeout.connect(func():
		push_error("shop_shots timed out")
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
	var out_dir: String = args[0] if args.size() > 0 else "user://shop_shots"
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1280, 720)
	var main := load(MAIN_SCENE).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await _frames(90)

	var gs := root.get_node_or_null("GameState")
	if gs != null and gs.has_method("reset_progress"):
		gs.call("reset_progress")
	if gs != null:
		gs.set("caps", 120)
	var inv := root.get_node_or_null("Inventory")
	if inv != null and inv.has_method("clear"):
		inv.call("clear")
		inv.call("add", "murky_tincture", 2)
		inv.call("add", "stale_bread", 3)
		inv.call("add", "twisted_scrap_metal", 4)
		inv.call("add", "note_merchants_price_list", 1)

	Shop.drop_shared()
	var ui := get_first_node_in_group("shop_ui") as ShopUI
	if ui == null:
		ui = ShopUI.new()
		ui.name = "ShopUI"
		main.add_child(ui)
	if not ui.open("trader_an"):
		push_error("shop_shots: could not open trader_an's shop")
		quit(1)
		return
	await _frames(12)
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/shop.png" % out_dir)
	var t0 := Time.get_ticks_usec()
	await _frames(60)
	var fps := 60.0 / maxf(0.0001, (Time.get_ticks_usec() - t0) / 1e6)
	print("shop_shots: %s/shop.png  %dx%d mean=%.3f fps=%.1f" % [out_dir, img.get_width(), img.get_height(), _mean_lum(img), fps])
	ui.close()
	await _frames(2)
	Shop.drop_shared()
	quit(0)
