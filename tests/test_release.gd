extends SceneTree
## Release menu tests: godot --headless --path . --script res://tests/test_release.gd
## Uses a temp GameState.save_dir, never the player's saves.

const TEST_SAVES := "user://test_release_saves"
const TITLE_SCENE := "res://scenes/menus/title.tscn"

var failures := 0
var gs: Node

func _initialize() -> void:
	call_deferred("_run")
	create_timer(150.0).timeout.connect(func():
		push_error("Release test suite timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await process_frame

func _wipe(dir_path: String) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)

func _action(action: String) -> void:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await process_frame
	var up := InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await process_frame

func _all_text(n: Node) -> String:
	var out := ""
	if n is Label:
		out += (n as Label).text + "\n"
	for c in n.get_children():
		out += _all_text(c)
	return out

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and args[0] == "shots":
		await _shots(args[1] if args.size() > 1 else "/tmp/rel_menu_shots")
		return
	gs = root.get_node("GameState")
	var real_dir: String = gs.save_dir
	gs.save_dir = TEST_SAVES
	_wipe(TEST_SAVES)
	var inv := Game.inventory()
	var vitals := Game.vitals()
	inv.clear()
	vitals.reset()
	gs.reset_progress()

	check(str(ProjectSettings.get_setting("application/run/main_scene")) == TITLE_SCENE, "project main_scene is the title screen")
	check(str(ProjectSettings.get_setting("application/config/name")) == "Lanterns Above the Mist", "project name is 'Lanterns Above the Mist'")
	_check_migration(gs)
	check(gs.has_method("_starts_in_menu") and gs._starts_in_menu(), "GameState knows the game starts in the menu")
	check(UiTheme.game_title() != "" and UiTheme.game_subtitle() != "" and "Rust Flats" not in UiTheme.game_title(), "game title '%s' / subtitle '%s'" % [UiTheme.game_title(), UiTheme.game_subtitle()])

	# 1) title loads with no save
	var title := load(TITLE_SCENE).instantiate() as TitleScreen
	root.add_child(title)
	current_scene = title
	await frames(20)
	check(title.get_node_or_null("Diorama") != null and title.get_node_or_null("WorldEnvironment") != null and root.get_viewport().get_camera_3d() != null and root.get_viewport().get_camera_3d().current, "title scene loads: diorama, environment and live camera")
	check(title.get_node_or_null("Diorama/Steps/SectGate") != null and title.get_node_or_null("Diorama/Steps") != null and title.get_node_or_null("Diorama/SpiritMotes") != null and title.get_node_or_null("Diorama/GroundMist") != null, "diorama: sect gate, stone steps, spirit motes, mist")
	var diorama := title.get_node("Diorama")
	var lantern_holders: Array = diorama.find_children("Lantern*", "Node3D", true, false)
	var glow_energies := []
	for l in lantern_holders:
		var glow := l.get_node_or_null("Glow") as MeshInstance3D
		if glow and glow.material_override is StandardMaterial3D:
			glow_energies.append((glow.material_override as StandardMaterial3D).emission_energy_multiplier)
	glow_energies.sort()
	check(lantern_holders.size() == 9 and glow_energies.size() == 9 and glow_energies.back() > glow_energies[-2] and glow_energies.back() >= 7.0, "nine lanterns, one lit brightest (energies %s)" % str(glow_energies))
	var falls: Array = diorama.find_children("Waterfall*", "GPUParticles3D", true, false)
	var peaks: Array = diorama.find_children("FloatingIsland*", "Node3D", true, false)
	check(peaks.size() == 4 and falls.size() == 4 and falls.all(func(f): return (f as GPUParticles3D).amount > 0), "jagged floating islands with waterfalls (%d islands, %d waterfalls)" % [peaks.size(), falls.size()])
	check(diorama.find_children("BambooCluster*", "Node3D", true, false).size() >= 6 and diorama.find_children("Leaves", "MultiMeshInstance3D", true, false).size() >= 6, "bamboo clumps with leaf sprays")
	var leaf_count := 0
	var slim_leaf := true
	for mmi in diorama.find_children("Leaves", "MultiMeshInstance3D", true, false):
		var mm: MultiMesh = (mmi as MultiMeshInstance3D).multimesh
		leaf_count += mm.instance_count
		var aabb := mm.mesh.get_aabb()
		if mm.mesh is QuadMesh or mm.mesh.get_faces().size() <= 12 or aabb.size.x > 0.1 or aabb.size.y < aabb.size.x * 4.0 or aabb.size.z > 0.05:
			slim_leaf = false
	check(leaf_count >= 900 and slim_leaf, "bamboo leaves are slim pointed blades, smaller and more numerous (%d leaves)" % leaf_count)
	var env: Environment = title.get_node("WorldEnvironment").environment
	check(env.fog_enabled and env.fog_density > 0.005, "misty atmosphere: fog on (density %.3f)" % env.fog_density)
	var names: Array = title.buttons.keys()
	check(names == ["continue", "new", "load", "settings", "credits", "quit"] and title.buttons.values().all(func(b): return b is Button and b.text != ""), "menu buttons present: %s" % str(title.buttons.values().map(func(b): return b.text)))
	check(title.logo.title == UiTheme.game_title() and title.logo.subtitle == UiTheme.game_subtitle(), "logo shows the game title and subtitle from data")
	check(not title.continue_button.visible, "Continue hidden without a save")
	check(title.settings_button.visible == ResourceLoader.exists(TitleScreen.SETTINGS_PANEL), "Settings button follows scripts/settings/settings_panel.gd presence (%s)" % str(title.settings_button.visible))
	await _check_title_layout(title)

	# settings panel opens/closes from the title with focus and gamepad/keyboard navigation
	var sp = title.settings_panel
	check(sp != null and not sp.visible and sp.tabs.size() == 4, "Title has the settings panel (hidden, %s tabs)" % (str(sp.tabs.keys()) if sp else "none"))
	if sp != null:
		title.buttons["settings"].pressed.emit()
		await frames(3)
		var focus_in := root.get_viewport().gui_get_focus_owner()
		check(sp.visible and focus_in != null and (focus_in == sp or sp.is_ancestor_of(focus_in)) and title.buttons["new"].disabled, "Title Settings opens the panel, takes focus and locks the menu")
		await _action("ui_cancel")
		await frames(2)
		check(not sp.visible and not title.buttons["new"].disabled and root.get_viewport().gui_get_focus_owner() == title.buttons["new"], "Esc closes the title Settings panel and returns focus to the menu")

	# keyboard focus navigation
	await process_frame
	var focus0 := root.get_viewport().gui_get_focus_owner()
	check(focus0 == title.buttons["new"], "initial focus on New Game when there is no save")
	await _action("ui_down")
	var focus1 := root.get_viewport().gui_get_focus_owner()
	check(focus1 != focus0 and focus1 is Button and (focus1 as Button).visible, "ui_down moves focus to the next menu button (%s)" % (focus1.text if focus1 is Button else "none"))
	await _action("ui_up")
	check(root.get_viewport().gui_get_focus_owner() == title.buttons["new"], "ui_up moves focus back")
	title.buttons["new"].grab_focus()

	# credits
	title.buttons["credits"].pressed.emit()
	await frames(2)
	var ct := _all_text(title.credits_panel)
	var cred_ok := "Godot" in ct and "Terrain3D" in ct and "godot_voxel" in ct and "Effekseer" in ct and "Poly Haven" in ct and "CC0" in ct and "Sculta" in ct and "MIT" in ct
	check(title.credits_panel.visible and not title.menu.visible and cred_ok, "Credits panel lists third-party pieces with licences")
	await _action("ui_cancel")
	check(not title.credits_panel.visible and title.menu.visible, "Esc closes Credits and restores the menu")
	title.queue_free()
	await frames(5)

	# 2) a save exists: Continue shows, but booting the title does not load it
	gs.save_dir = TEST_SAVES
	inv.clear()
	vitals.reset()
	gs.reset_progress()
	inv.add("rusty_machete")
	gs.caps = 7
	gs.taken.append("a#1")
	check(gs.save_game("auto") and gs.has_save("auto"), "temp auto save written to %s" % TEST_SAVES)
	inv.clear()
	vitals.reset()
	gs.reset_progress()
	var title2 := load(TITLE_SCENE).instantiate() as TitleScreen
	root.add_child(title2)
	current_scene = title2
	await frames(10)
	check(inv.count_of("rusty_machete") == 0 and gs.caps == 0 and gs.get("world") == null, "booting the title does not auto-load the auto save")
	check(title2.continue_button.visible, "Continue shown once a save exists")

	# New Game asks first when it would overwrite, then starts fresh
	inv.add("box_of_screws", 3)
	vitals.health = 17.0
	vitals.water = 5.0
	gs.caps = 99
	gs.taken.append("stale#1")
	gs.killed.append("raider#9")
	title2.buttons["new"].pressed.emit()
	await frames(2)
	check(title2.confirm_panel.visible and title2.loading == null and gs.has_save("auto"), "New Game with a save asks for confirmation and keeps the save")
	title2.confirm_cancel.pressed.emit()
	await frames(2)
	check(not title2.confirm_panel.visible and title2.loading == null, "Cancel closes the confirmation")
	title2.buttons["new"].pressed.emit()
	await frames(2)
	title2.confirm_start.pressed.emit()
	await frames(2)

	# 3) loading screen shows progress and a tip, then reaches the world
	var loading: LoadingScreen = title2.loading
	check(loading != null and loading.scene_path == "res://scenes/main.tscn" and loading.heading.text == UiTheme.game_title() and UiTheme.lines("loading_tips").has(loading.tip_label.text), "loading screen: title heading, lore tip, progress bar")
	check(loading != null and loading.bar != null and loading.bar.max_value == 100.0 and loading.art != null and loading.subtitle_label.text == UiTheme.game_subtitle() and not title2.root.visible, "loading screen has full-screen backdrop art, subtitle and progress bar over the diorama")
	check(not gs.has_save("auto"), "New Game removed the old auto save")
	check(inv.slots.all(func(s): return s.is_empty()) and inv.equipped.weapon == "" and inv.equipped.armor == "" and is_equal_approx(vitals.health, 80.0) and is_equal_approx(vitals.water, 60.0) and is_equal_approx(vitals.food, 60.0), "New Game cleared the pack and reset vitals before the world builds")
	var world: Node = null
	for i in range(3000):
		await process_frame
		if current_scene != null and current_scene != title2 and current_scene.has_node("Player") and current_scene.has_node("HUD"):
			world = current_scene
			break
	await frames(10)
	check(world != null and not is_instance_valid(title2), "loading reaches the world (main scene running, title freed)")
	check(inv.slots.all(func(s): return s.is_empty()) and inv.equipped.weapon == "" and inv.equipped.armor == "", "New Game cleared inventory and equipment")
	check(absf(vitals.health - 80.0) < 1.5 and vitals.water <= 60.5 and vitals.water > 55.0 and vitals.food <= 60.5 and vitals.food > 55.0 and vitals.radiation < 0.2 and not vitals.dead, "New Game reset vitals (hp %.1f, water %.1f, food %.1f)" % [vitals.health, vitals.water, vitals.food])
	check(gs.caps == 0 and gs.taken.is_empty() and gs.killed.is_empty() and gs.get("world") == world and not gs.has_save("auto"), "New Game reset GameState progress, attached the world, no auto save")
	if world:
		world.queue_free()
		await frames(10)
	current_scene = null
	_wipe(TEST_SAVES)
	gs.save_dir = real_dir
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _write_file(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(text)
		f.close()

func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var d := DirAccess.open(path)
	if d == null:
		return
	for sub in d.get_directories():
		_remove_tree(path.path_join(sub))
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(path)

func _check_migration(gs: Node) -> void:
	var base := OS.get_temp_dir().path_join("rel_polish_mig_%d" % OS.get_process_id())
	_remove_tree(base)
	var old_root := base.path_join("Wasteland")
	var new_root := base.path_join("Lanterns Above the Mist")
	_write_file(old_root.path_join("saves").path_join("auto.json"), "old-auto")
	_write_file(old_root.path_join("saves").path_join("quick.json"), "old-quick")
	_write_file(old_root.path_join("settings.cfg"), "old-settings")
	OS.delay_msec(1100)
	_write_file(new_root.path_join("settings.cfg"), "new-settings")
	var copied: int = gs.migrate_legacy_data(old_root, new_root)
	check(copied == 2 and FileAccess.get_file_as_string(new_root.path_join("saves").path_join("auto.json")) == "old-auto" and FileAccess.get_file_as_string(new_root.path_join("saves").path_join("quick.json")) == "old-quick", "old Wasteland saves are copied into the new folder (%d copied)" % copied)
	check(FileAccess.get_file_as_string(new_root.path_join("settings.cfg")) == "new-settings", "migration never overwrites a newer settings file")
	check(FileAccess.file_exists(old_root.path_join("saves").path_join("auto.json")) and FileAccess.file_exists(old_root.path_join("settings.cfg")), "migration copies and never deletes the old files")
	DirAccess.remove_absolute(new_root.path_join("saves").path_join("auto.json"))
	var again: int = gs.migrate_legacy_data(old_root, new_root)
	check(again == 0 and not FileAccess.file_exists(new_root.path_join("saves").path_join("auto.json")), "migration runs only once (marker written, deleted copy is not resurrected)")
	var old2 := base.path_join("old2")
	var new2 := base.path_join("new2")
	_write_file(new2.path_join("saves").path_join("auto.json"), "stale")
	OS.delay_msec(1100)
	_write_file(old2.path_join("saves").path_join("auto.json"), "fresh")
	var copied2: int = gs.migrate_legacy_data(old2, new2)
	check(copied2 == 1 and FileAccess.get_file_as_string(new2.path_join("saves").path_join("auto.json")) == "fresh", "migration copies over an older destination file")
	check(gs.migrate_legacy_data(base.path_join("missing"), base.path_join("new3")) == 0, "migration no-op when there is no old folder")
	_remove_tree(base)

func _check_title_layout(title: TitleScreen) -> void:
	var old_size := root.size
	var diorama := title.get_node("Diorama")
	var lanterns: Array = diorama.find_children("Lantern*", "Node3D", true, false)
	for vp_size in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.size = vp_size
		await frames(3)
		var ui := title.ui_layer.get_node_or_null("Root") as Control
		if ui:
			ui.fit()
		var cam := root.get_viewport().get_camera_3d()
		var logo_rect := title.logo.get_global_rect()
		var menu_rect := title.menu.get_global_rect()
		var hits := []
		var calm := true
		for phase in range(24):
			diorama.set("_t", phase * 5.0)
			await process_frame
			for l in lanterns:
				var at := cam.unproject_position((l as Node3D).global_position)
				var inside_logo := logo_rect.grow(18.0).has_point(at)
				var inside_menu := menu_rect.grow(12.0).has_point(at)
				if inside_logo or inside_menu:
					calm = false
					hits.append("%s at (%.0f, %.0f)%s" % [l.name, at.x, at.y, " logo" if inside_logo else " menu"])
		check(lanterns.size() == 9 and calm, "title %dx%d: all lanterns clear of the logo (%s) and menu over the camera drift; %s" % [vp_size.x, vp_size.y, str(logo_rect), ", ".join(hits) if hits else "none in the way"])
	root.size = old_size
	await frames(2)

func _measure(img: Image, label: String) -> void:
	var w := img.get_width()
	var h := img.get_height()
	var total := 0.0
	var right := 0.0
	var rn := 0
	var white := 0
	var dark := 0
	var n := 0
	for y in range(0, h, 4):
		for x in range(0, w, 4):
			var c := img.get_pixel(x, y)
			var l := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			total += l
			n += 1
			if x > w * 0.35:
				right += l
				rn += 1
			if l > 0.95:
				white += 1
			if l < 0.03:
				dark += 1
	print("SHOT %-8s mean %.3f  right %.3f  white %.1f%%  dark %.1f%%" % [label, total / maxf(1, n), right / maxf(1, rn), 100.0 * white / maxf(1, n), 100.0 * dark / maxf(1, n)])

func _shots(out_dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	gs = root.get_node("GameState")
	var real_dir: String = gs.save_dir
	gs.save_dir = TEST_SAVES
	_wipe(TEST_SAVES)
	var title := load(TITLE_SCENE).instantiate() as TitleScreen
	root.add_child(title)
	current_scene = title
	await frames(90)
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/title.png" % out_dir)
	_measure(img, "title")
	var cam := root.get_viewport().get_camera_3d()
	var diorama := title.get_node("Diorama")
	var gate := diorama.find_child("SectGate", true, false) as Node3D
	var figure := diorama.find_child("Cultivator", true, false) as Node3D
	if figure == null:
		figure = diorama.find_child("RobedFigure", true, false) as Node3D
	var marks := [
		["gate_top", gate.global_position + Vector3(0, 4.5, 0)],
		["figure", figure.global_position + Vector3(0, 1.2, 0)] if figure else ["figure", Vector3.ZERO],
		["motes", (diorama.get_node("SpiritMotes") as Node3D).global_position],
	]
	for f in diorama._floating:
		marks.append(["peak", (f[0] as Node3D).global_position])
	for m in marks:
		var p: Vector3 = m[1]
		var behind := cam.is_position_behind(p)
		var sp := cam.unproject_position(p)
		print("SHOT %-8s behind=%s screen=(%.0f, %.0f)" % [m[0], str(behind), sp.x, sp.y])
	title.buttons["credits"].pressed.emit()
	await frames(10)
	var ci := root.get_viewport().get_texture().get_image()
	ci.save_png("%s/title_credits.png" % out_dir)
	_measure(ci, "credits")
	title._close_credits()
	await frames(5)
	var inv := Game.inventory()
	inv.add("rusty_machete")
	gs.save_game("auto")
	title._refresh()
	title._show_confirm()
	await frames(10)
	var fi := root.get_viewport().get_texture().get_image()
	fi.save_png("%s/title_confirm.png" % out_dir)
	_measure(fi, "confirm")
	title.confirm_dim.visible = false
	title.confirm_panel.visible = false
	title._menu_locked(false)
	title.start_new_game()
	await frames(3)
	var li := root.get_viewport().get_texture().get_image()
	li.save_png("%s/loading.png" % out_dir)
	_measure(li, "loading")
	for i in range(3000):
		await process_frame
		if current_scene != null and current_scene != title and current_scene.has_node("Player"):
			break
	await frames(5)
	_wipe(TEST_SAVES)
	gs.save_dir = real_dir
	print("shots saved to %s" % out_dir)
	quit(0)
