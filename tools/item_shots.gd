extends SceneTree
## Windowed item-art screenshots:
##   godot --path . --script res://tools/item_shots.gd -- <out_dir>
## Saves into <out_dir> (default ./shots_out): backpack.png, backpack2.png, craft.png,
## spells.png, ground.png, ground_close.png from the real game viewport.
## Never saves the player's game: the world runs in scripted mode (no autosave) and
## GameState's save folder is pointed at a temporary user:// location.

const MAIN_SCENE := "res://scenes/main.tscn"

const PACK_ITEMS := [
	"scrap_knife", "rusty_rapier", "bone_lockpick", "scrap_helmet", "scrap_armplates",
	"ninefold_dew_pill_crude", "ninefold_dew_pill_sublime", "marrowspring_pill_sound",
	"scroll_cinder_sparrows", "scroll_hoarfrost_needles", "scroll_stonewake",
	"scroll_loomlight_thunder", "scroll_tide_bell",
	"dim_fog_core", "thunderheart_core", "mistfire_core",
	"mistvein_grass", "dewspring_root", "cloudgauge_fern",
	"copper_wire_spool", "box_of_screws", "duct_tape_roll",
	"scavenger_cloth_bundle", "broken_bottle_glass",
]

const GROUND_ROWS := [
	["canned_mystery_meat", "stagnant_water_jug", "pre_war_trauma_kit", "cave_scum_brew", "stale_bread", "twisted_scrap_metal"],
	["road_sign_pauldrons", "scrap_armplates", "scrap_helmet", "scrap_chestplate", "scrap_coat", "pre_war_coffee_tin"],
]

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("item_shots timed out")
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
		gs.set("save_dir", "user://item_shots_tmp_saves")
		if gs.has_method("reset_progress"):
			gs.call("reset_progress")
	Game.vitals().reset()

	# wait for the loading overlay to finish and fade away
	for i in 240:
		var loading := main.get_node_or_null("Loading")
		if loading == null or not is_instance_valid(loading):
			break
		await process_frame
	await _frames(20)

	# --- pack ---------------------------------------------------------------
	var inv := Game.inventory()
	inv.clear()
	for id in PACK_ITEMS:
		if inv.add(id, 1) <= 0:
			push_warning("item_shots: could not add %s to the pack" % id)
	var filled := 0
	for s in inv.slots:
		if not s.is_empty():
			filled += 1
	print("item_shots: pack slots filled %d / %d" % [filled, Game.Pack.SLOTS])
	inv.equip(_slot_of(inv, "scrap_knife"))
	inv.equip(_slot_of(inv, "scrap_helmet"))

	var pack := get_first_node_in_group("pack_ui") as InventoryUI
	if pack == null:
		push_error("item_shots: no InventoryUI in the world")
		quit(1)
		return
	if not pack.visible:
		pack.toggle()
	await _frames(10)
	pack.select(_slot_of(inv, "scrap_helmet"))
	await _frames(6)
	var img_back := await _capture(out_dir, "backpack")

	pack.sort_by("value")
	await _frames(6)
	pack.select(_slot_of(inv, "scroll_tide_bell"))
	await _frames(6)
	await _capture(out_dir, "backpack2")
	_report_ui_region(img_back, "backpack")

	pack.open_craft()
	await _frames(10)
	var rows := pack.craft.rows.get_child_count() if pack.craft else 0
	print("item_shots: craft panel visible=%s recipes=%d" % [str(pack.craft.visible if pack.craft else false), rows])
	var img_craft := await _capture(out_dir, "craft")
	_report_ui_region(img_craft, "craft")

	if pack.visible:
		pack.toggle()
	await _frames(6)

	# --- spells HUD ---------------------------------------------------------
	var sp := Game.spells()
	if sp:
		sp.reset()
		for id in ["hoarfrost_needles", "stonewake", "loomlight_thunder"]:
			sp.learn(id)
		sp.select(1)
		sp.slots_changed.emit()
		await _frames(8)
		var filled_spells := 0
		for d in sp.hotbar_slots():
			if d is Dictionary and not (d as Dictionary).is_empty():
				filled_spells += 1
		print("item_shots: spells known=%s hotbar filled=%d" % [str(sp.known), filled_spells])
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await _frames(10)
	var img_spells := await _capture(out_dir, "spells")
	_report_ui_region(img_spells, "spells")

	# --- ground pickups -----------------------------------------------------
	var player := main.get_node("Player") as CharacterBody3D
	var rig := main.get_node("Player/CameraRig")
	var terrain := main.get_node("Terrain") as Terrain3D
	var holder := Node3D.new()
	holder.name = "ItemShotsGround"
	main.add_child(holder)
	var pickups: Array[Pickup] = []
	var x_offsets := [-2.0, -1.2, -0.4, 0.4, 1.2, 2.0]
	var z_offsets := [-1.9, -2.9]
	var inter := player.get_node_or_null("Interactor")
	if inter:
		inter.set_physics_process(false)
		if inter.get("prompt") is Label:
			(inter.get("prompt") as Label).visible = false
		var old_target: Variant = inter.get("target")
		if old_target is Pickup:
			(old_target as Pickup).highlight(false)
		inter.set("target", null)
	for r in GROUND_ROWS.size():
		for c in GROUND_ROWS[r].size():
			var id := str(GROUND_ROWS[r][c])
			var p := Pickup.create(id, 1)
			holder.add_child(p)
			var x := player.global_position.x + float(x_offsets[c])
			var z := player.global_position.z + float(z_offsets[r])
			var y := terrain.data.get_height(Vector3(x, 0.0, z)) + 0.005
			p.global_position = Vector3(x, y, z)
			p.rotation.y = deg_to_rad(12.0 * float((r + c) % 4))
			pickups.append(p)
	await _frames(6)
	# hide the player model so it never blocks the front rows (the real camera/HUD stay)
	rig.set("yaw", 0.0)
	rig.set("pitch", deg_to_rad(46.0))
	_set_camera_length(rig, 1.6)
	await _frames(25)
	rig.set_process(false)
	rig.set_physics_process(false)
	player.model.visible = false
	await _frames(4)
	await _capture(out_dir, "ground")
	_report_ground(pickups, "ground")

	rig.set_process(true)
	rig.set_physics_process(true)
	rig.set("yaw", 0.0)
	rig.set("pitch", deg_to_rad(46.0))
	_set_camera_length(rig, 0.84)
	await _frames(25)
	rig.set_process(false)
	rig.set_physics_process(false)
	player.model.visible = false
	await _frames(4)
	await _capture(out_dir, "ground_close")
	_report_ground(pickups, "ground_close")

	print("item_shots: saved 6 PNGs into %s" % out_dir)
	quit(0)

func _slot_of(inv, id: String) -> int:
	for i in inv.slots.size():
		if inv.slots[i].get("id", "") == id:
			return i
	return -1

func _set_camera_length(rig: Node, length: float) -> void:
	rig.set("max_length", length)
	rig.set("distance", length)
	var arm := rig.get_node_or_null("SpringArm3D")
	if arm is SpringArm3D:
		(arm as SpringArm3D).spring_length = length

func _capture(out_dir: String, name: String) -> Image:
	await _frames(6)
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	img.save_png(out_dir.path_join(name + ".png"))
	print("item_shots: %s.png %dx%d mean=%.3f" % [name, img.get_width(), img.get_height(), _mean_lum(img)])
	return img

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

func _region_stats(img: Image, rect: Rect2i, label: String) -> void:
	if img == null:
		return
	var lo := 1.0
	var hi := 0.0
	var total := 0.0
	var n := 0
	for y in range(maxi(0, rect.position.y), mini(img.get_height(), rect.end.y), 4):
		for x in range(maxi(0, rect.position.x), mini(img.get_width(), rect.end.x), 4):
			var c := img.get_pixel(x, y)
			var l := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			lo = minf(lo, l)
			hi = maxf(hi, l)
			total += l
			n += 1
	print("  %s region %s: mean=%.3f range=%.3f..%.3f" % [label, str(rect), total / maxf(1.0, float(n)), lo, hi])

func _report_ui_region(img: Image, what: String) -> void:
	match what:
		"backpack", "backpack2":
			_region_stats(img, Rect2i(810, 50, 446, 620), what)
		"craft":
			_region_stats(img, Rect2i(40, 150, 460, 420), what)
		"spells":
			_region_stats(img, Rect2i(440, 600, 400, 110), what)

func _report_ground(pickups: Array[Pickup], label: String) -> void:
	var cam := root.get_viewport().get_camera_3d()
	if cam == null:
		print("  %s: no camera" % label)
		return
	var w := float(root.get_viewport().get_visible_rect().size.x)
	var h := float(root.get_viewport().get_visible_rect().size.y)
	var visible_count := 0
	var min_long := INF
	var min_short := INF
	var outside: Array[String] = []
	var rects: Array = []
	for p in pickups:
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		var have := false
		for m in p._meshes:
			if m == null or m.mesh == null:
				continue
			var a: AABB = m.global_transform * m.mesh.get_aabb()
			for i in 8:
				var pt := a.get_endpoint(i)
				if cam.is_position_behind(pt):
					continue
				var s := cam.unproject_position(pt)
				lo = lo.min(s)
				hi = hi.max(s)
				have = true
		if not have:
			continue
		var rect := Rect2(lo, hi - lo)
		rects.append([p.item_id, rect])
		var ok := rect.position.x >= 4.0 and rect.position.y >= 4.0 and rect.end.x <= w - 4.0 and rect.end.y <= h - 4.0
		min_long = minf(min_long, maxf(rect.size.x, rect.size.y))
		min_short = minf(min_short, minf(rect.size.x, rect.size.y))
		if ok:
			visible_count += 1
		else:
			outside.append("%s@%s size=%s" % [p.item_id, str(rect.position), str(rect.size)])
	var overlaps: Array[String] = []
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			var a: Rect2 = rects[i][1]
			var b: Rect2 = rects[j][1]
			if a.grow(-2.0).intersects(b.grow(-2.0)):
				overlaps.append("%s/%s" % [str(rects[i][0]), str(rects[j][0])])
	print("  %s: %d/%d pickups inside view, long>=%.1f px, short>=%.1f px%s%s" % [label, visible_count, pickups.size(), min_long, min_short, (" outside=" + str(outside)) if not outside.is_empty() else "", (" overlaps=" + str(overlaps)) if not overlaps.is_empty() else ""])
