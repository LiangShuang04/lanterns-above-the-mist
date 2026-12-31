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

const NOTES_ITEMS := [
	"note_last_train_out", "note_depot_closure_memo", "note_last_will_and_canteen", "note_foremans_safety_notice",
	"note_map_fragment_hint", "note_childs_drawing_caption",
	"note_merchants_price_list", "note_water_purifier_instructions", "note_shelter_diary_scrap",
	"note_raider_toll_tally", "note_scavengers_pickings_ledger",
	"note_track_warning_sign", "note_graffiti_on_track_sign", "note_raider_gate_rules", "note_old_town_sign",
	"emberheart_pill_crude", "emberheart_pill_sound", "emberheart_pill_sublime",
	"marrowspring_pill_crude", "marrowspring_pill_sound", "marrowspring_pill_sublime",
	"ninefold_dew_pill_crude", "ninefold_dew_pill_sound", "ninefold_dew_pill_sublime",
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

	# --- notes pack: all 15 note_* items and the 9 pill grades -----------------
	rig.set_process(true)
	rig.set_physics_process(true)
	player.model.visible = true
	if pack.visible:
		pack.toggle()
	inv.clear()
	for id in NOTES_ITEMS:
		if inv.add(id, 1) <= 0:
			push_warning("item_shots: could not add %s to the pack" % id)
	var note_filled := 0
	for s in inv.slots:
		if not s.is_empty():
			note_filled += 1
	print("item_shots: notes pack slots filled %d / %d" % [note_filled, Game.Pack.SLOTS])
	if not pack.visible:
		pack.toggle()
	await _frames(10)
	pack.select(0)
	await _frames(6)
	var img_notes := await _capture(out_dir, "notes")
	_report_ui_region(img_notes, "notes")
	if pack.visible:
		pack.toggle()
	await _frames(6)

	# --- story notes: one unread and one read prop side by side ---------------
	var story_stub := Story.new()
	story_stub.name = "StoryNotesShotStory"
	main.add_child(story_stub)
	var note_holder := Node3D.new()
	note_holder.name = "StoryNotesShot"
	main.add_child(note_holder)
	var unread_data: Dictionary = story_stub._make_note_prop("note_pilgrims_stele", false)
	var read_data: Dictionary = story_stub._make_note_prop("note_pilgrims_stele", true)
	var unread_prop: Node3D = unread_data["node"]
	var read_prop: Node3D = read_data["node"]
	var pairs: Array = [[unread_prop, -0.42], [read_prop, 0.42]]
	for pair in pairs:
		var pr: Node3D = pair[0]
		note_holder.add_child(pr)
		var x: float = player.global_position.x + float(pair[1])
		var z: float = player.global_position.z - 2.2
		var gy: float = terrain.data.get_height(Vector3(x, 0.0, z)) + 0.005
		pr.position = Vector3(x, gy + 1.05, z)
		pr.rotation.y = PI
	rig.set("yaw", 0.0)
	rig.set("pitch", deg_to_rad(8.0))
	_set_camera_length(rig, 1.5)
	await _frames(25)
	rig.set_process(false)
	rig.set_physics_process(false)
	player.model.visible = false
	await _frames(4)
	var img_story := await _capture(out_dir, "story_notes")
	var shot_cam := root.get_viewport().get_camera_3d()
	if shot_cam != null:
		for pair in [["unread", unread_prop], ["read", read_prop]]:
			var pn: Node3D = pair[1]
			var screen_pos := shot_cam.unproject_position(pn.global_position)
			var rect := Rect2i(int(screen_pos.x) - 55, int(screen_pos.y) - 75, 110, 150)
			_region_stats(img_story, rect, "story_notes %s" % str(pair[0]))
	else:
		print("  story_notes: no camera to sample")
	print("  story_notes: unread emission %.2f vs read emission %.2f" % [
		_emission_of(unread_data["mats"]), _emission_of(read_data["mats"])])

	# --- story notes: one prop of each look side by side -----------------------
	note_holder.visible = false
	var looks_holder := Node3D.new()
	looks_holder.name = "StoryNotesLooksShot"
	main.add_child(looks_holder)
	var looks: Array = [
		["letter", "note_letter_rival"],
		["map", "note_map_fragment_hint"],
		["torn_page", "note_keepers_case"],
		["ledger", "note_tidewatch_ledger"],
		["tablet", "note_pilgrims_stele"],
	]
	var look_props: Array = []
	for li in looks.size():
		var ldata: Dictionary = story_stub._make_note_prop(str(looks[li][1]), false)
		var lprop: Node3D = ldata["node"]
		looks_holder.add_child(lprop)
		var lx: float = player.global_position.x - 1.1 + 0.55 * float(li)
		var lz: float = player.global_position.z - 2.2
		var lgy: float = terrain.data.get_height(Vector3(lx, 0.0, lz)) + 0.005
		lprop.position = Vector3(lx, lgy + 1.05, lz)
		lprop.rotation.y = PI
		look_props.append([str(looks[li][0]), lprop])
	await _frames(10)
	var img_looks := await _capture(out_dir, "story_notes4")
	if shot_cam != null:
		for lp in look_props:
			var lpn: Node3D = lp[1]
			var lscreen := shot_cam.unproject_position(lpn.global_position)
			_region_stats(img_looks, Rect2i(int(lscreen.x) - 36, int(lscreen.y) - 50, 72, 100), "story_notes4 %s" % str(lp[0]))

	print("item_shots: saved 9 PNGs into %s" % out_dir)
	quit(0)

func _emission_of(mats: Variant) -> float:
	var e := 0.0
	if mats is Array:
		for m in mats:
			if m is StandardMaterial3D:
				e = maxf(e, (m as StandardMaterial3D).emission_energy_multiplier)
	return e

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
		"backpack", "backpack2", "notes":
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
