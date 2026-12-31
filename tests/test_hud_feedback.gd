extends SceneTree
## HUD feedback wiring tests (story 008):
##   godot --headless --path . --script res://tests/test_hud_feedback.gd
## Checks the HUD carries DamageNumbers and HitDirection from Hud._ready, the
## "damage_numbers" option (default ON, saved/loaded, settings row, live toggle) and that
## hiding the HUD (travel, photo mode, pause settings) hides numbers and arcs with it.
## Uses its own user:// temp cfg and deletes it afterwards; never writes res:// or the real
## settings file.

const TEST_CFG := "user://test_hud_feedback_options.cfg"
const MISSING_CFG := "user://test_hud_feedback_missing.cfg"

var failures := 0
var opts: GameOptions
var real_cfg := ""
var real_options := {}

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("HUD feedback test suite timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _slot_for(dn: DamageNumbers, e: Node3D) -> DamageNumbers.Number:
	var id := e.get_instance_id()
	for n in dn.numbers:
		if n.alive and n.enemy_id == id:
			return n
	return null

func _select_choice(ob: OptionButton, value: Variant) -> void:
	for i in ob.item_count:
		if ob.get_item_metadata(i) == value:
			ob.select(i)
			ob.item_selected.emit(i)
			return

func _run() -> void:
	root.size = Vector2i(1280, 720)
	opts = root.get_node("Options") as GameOptions
	real_cfg = opts.cfg_path
	real_options = opts.options.duplicate(true)
	_remove(TEST_CFG)
	_remove(MISSING_CFG)
	opts.cfg_path = TEST_CFG
	opts.reset_options(false)

	# --- AC-2: option defaults ON, absent key falls back to ON, absent cfg loads ON --------
	check(bool(GameOptions.default_options().get("damage_numbers", false)), "default_options has damage_numbers ON")
	check(opts.option("damage_numbers") == true and GameOptions.damage_numbers() and DamageNumbers.enabled(), "fresh options: damage_numbers is ON through option(), accessor and DamageNumbers.enabled()")
	opts.options.erase("damage_numbers")
	check(DamageNumbers.enabled(), "damage_numbers absent from the options table: numbers still ON")
	opts.options["damage_numbers"] = true
	var fresh_missing := load("res://scripts/settings/options.gd").new() as GameOptions
	fresh_missing.cfg_path = MISSING_CFG
	fresh_missing.load_options(false)
	check(fresh_missing.option("damage_numbers") == true, "loading with no cfg file defaults damage_numbers ON")
	fresh_missing.free()

	# --- AC-1: the real HUD from main.tscn carries both nodes (Hud._ready) ----------------
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	var loading := main.get_node_or_null("Loading")
	if loading != null:
		loading.queue_free()
	await frames(3)
	var hud := main.get_node_or_null("HUD") as Hud
	check(hud != null, "world has the HUD")
	if hud == null:
		_finish(main)
		return
	Game.vitals().reset()
	var dns: Array[DamageNumbers] = []
	var hds: Array[HitDirection] = []
	for c in hud.root.get_children():
		if c is DamageNumbers:
			dns.append(c as DamageNumbers)
		elif c is HitDirection:
			hds.append(c as HitDirection)
	check(dns.size() == 1, "Hud._ready adds exactly one DamageNumbers under hud.root (found %d)" % dns.size())
	check(hds.size() == 1, "Hud._ready adds exactly one HitDirection under hud.root (found %d)" % hds.size())
	if dns.is_empty() or hds.is_empty():
		_finish(main)
		return
	var dn: DamageNumbers = dns[0]
	var hd: HitDirection = hds[0]
	check(dn.get_parent() == hud.root and hd.get_parent() == hud.root, "both nodes are children of hud.root (they hide with the HUD)")
	check(dn.mouse_filter == Control.MOUSE_FILTER_IGNORE and hd.mouse_filter == Control.MOUSE_FILTER_IGNORE, "neither node eats mouse input")
	check(is_equal_approx(dn.anchor_right, 1.0) and is_equal_approx(dn.anchor_bottom, 1.0) and is_equal_approx(hd.anchor_right, 1.0) and is_equal_approx(hd.anchor_bottom, 1.0), "both are full-rect")
	check(HitDirection.attach(hud) == hd, "HitDirection.attach returns the HUD's existing indicator (no duplicate)")
	check(not dn.is_processing() and dn.alive_count() == 0 and hd.active_count() == 0 and not hd.is_processing(), "both start idle: no numbers, no arcs, no per-frame work")

	# --- AC-2: one settings row; turning it off/on takes effect at once ------------------
	var panel := SettingsPanel.new()
	root.add_child(panel)
	await frames(2)
	var ob := panel.choices.get("damage_numbers") as OptionButton
	check(ob != null, "SettingsPanel has a damage_numbers row")
	if ob != null:
		var labels: Array[String] = []
		var values: Array = []
		for i in ob.item_count:
			labels.append(ob.get_item_text(i))
			values.append(ob.get_item_metadata(i))
		check(labels == ["Off", "On"] and values == [false, true], "damage_numbers row is an Off/On choice")
		check(ob.selected == 1, "damage_numbers row shows On by default")
		check(panel.pages["gameplay"].is_ancestor_of(ob), "the row lives on the Gameplay/Accessibility page")
		var row := ob.get_parent()
		var lbl: Label = null
		if row != null and row.get_child_count() > 0:
			lbl = row.get_child(0) as Label
		check(lbl != null and lbl.text == "Damage numbers", "row label reads 'Damage numbers'")

	var player := main.get_node("Player") as CharacterBody3D
	var cam := root.get_viewport().get_camera_3d()
	var fwd := Vector3.FORWARD
	if cam != null:
		fwd = -cam.global_basis.z
		fwd.y = 0.0
		fwd = fwd.normalized()
	var dummy := Node3D.new()
	main.add_child(dummy)
	dummy.global_position = player.global_position + fwd * 4.0 + Vector3.UP * 1.0
	dn.clear()
	dn.report_hit(dummy, 12.0)
	check(dn.alive_count() == 1 and dn.is_processing(), "ON: a hit puts a live number on screen")
	if ob != null:
		_select_choice(ob, false)
		await frames(1)
		check(not DamageNumbers.enabled() and opts.option("damage_numbers") == false, "choosing Off in the panel flips the option at once")
		check(dn.alive_count() == 0 and not dn.is_processing(), "choosing Off clears live numbers and stops processing at once")
		check(FileAccess.file_exists(TEST_CFG), "the choice is persisted to the injectable temp cfg (%s)" % TEST_CFG)
		dn.report_hit(dummy, 15.0)
		check(dn.alive_count() == 0 and dn.visible_count() == 0, "OFF: new hits draw nothing")
		_select_choice(ob, true)
		await frames(1)
		check(DamageNumbers.enabled() and opts.option("damage_numbers") == true, "choosing On in the panel flips it back at once")
		dn.report_hit(dummy, 9.0)
		var n_on := _slot_for(dn, dummy)
		check(n_on != null and n_on.shown == 9 and dn.alive_count() == 1, "ON again: new hits show numbers again (9)")
		dn.clear()

	# --- AC-2: saved and loaded together with the other settings (temp path) ------------
	opts.set_option("damage_numbers", false, true)
	opts.set_option("text_size", 20, true)
	var cfg := ConfigFile.new()
	var loaded := cfg.load(TEST_CFG) == OK
	check(loaded and cfg.has_section_key("options", "damage_numbers") and cfg.get_value("options", "damage_numbers") == false and cfg.get_value("options", "text_size") == 20, "temp cfg stores damage_numbers=false beside the other options")
	var fresh := load("res://scripts/settings/options.gd").new() as GameOptions
	fresh.cfg_path = TEST_CFG
	fresh.load_options(false)
	check(fresh.option("damage_numbers") == false and fresh.option("text_size") == 20, "a fresh Options loads damage_numbers=false with the other settings")
	fresh.free()
	opts.reset_options(false)
	check(opts.option("damage_numbers") == true and DamageNumbers.enabled(), "reset_options restores damage numbers ON")
	panel.queue_free()
	await frames(2)

	# --- AC-4: hiding the HUD hides numbers and arcs with it -----------------------------
	var v := Game.vitals()
	v.reset()
	hd.clear_all()
	hd.set_process(false)
	dn.clear()
	dn.set_process(false)
	dn.report_hit(dummy, 18.0)
	dn.set_process(false)
	v.health = 100.0
	v.damage(8.0, player.global_position + Vector3(12, 0, 0))
	hd.set_process(false)
	check(dn.alive_count() == 1 and hd.active_count() == 1, "fixture: one live number and one live arc")
	check(dn.is_visible_in_tree() and hd.is_visible_in_tree(), "fixture: both draw while the HUD is up")

	# travel: ArrayTravel._hide_hud sets the HUD CanvasLayer (and hint/compass/crosshair) invisible
	var hud_was := hud.visible
	hud.visible = false
	check(not dn.is_visible_in_tree() and not hd.is_visible_in_tree(), "HUD hidden (travel): numbers and arcs are hidden with it")
	hud.visible = hud_was
	check(dn.is_visible_in_tree() and hd.is_visible_in_tree(), "HUD restored after travel: numbers and arcs are visible again")

	# photo mode: open() hides every HUD CanvasLayer and restores it on close()
	var pms := get_nodes_in_group("photo_mode")
	check(pms.size() == 1, "world has the photo mode node")
	if pms.size() == 1:
		var pm := pms[0] as PhotoMode
		pm.open()
		await frames(2)
		check(bool(pm.get("active")) and not hud.visible, "photo mode open hides the HUD CanvasLayer")
		check(not dn.is_visible_in_tree() and not hd.is_visible_in_tree(), "photo mode open: numbers and arcs are hidden with the HUD")
		check(dn.alive_count() == 1 and hd.active_count() == 1, "photo mode open: live numbers and arcs are kept, just not drawn")
		pm.close()
		await frames(2)
		check(hud.visible and dn.is_visible_in_tree() and hd.is_visible_in_tree(), "photo mode close restores the HUD, numbers and arcs")

	# pause menu settings: the settings panel sits on a higher layer with a full-screen dim,
	# so the HUD (and its numbers and arcs) are covered while it is open.
	var pause := main.get_node_or_null("PauseMenu") as PauseMenu
	check(pause != null, "world has the pause menu")
	if pause != null:
		pause.pause()
		await frames(2)
		pause.show_settings(true)
		await frames(2)
		var dim_node := pause.settings_panel.get_node_or_null("Dim") as ColorRect
		check(pause.settings_panel.visible and dim_node != null and dim_node.size.x >= 1279.0 and dim_node.size.y >= 719.0, "pause settings open: full-screen settings panel and dim")
		check(hud.layer < pause.layer and hud.is_ancestor_of(dn) and hud.is_ancestor_of(hd), "pause settings open: numbers and arcs are on the HUD layer beneath the settings dim (covered, never drawn over the menu)")
		pause.show_settings(false)
		pause.resume()
		await frames(2)
		check(not pause.visible and hud.visible, "leaving pause settings shows the HUD again")

	_finish(main)

func _finish(main: Node) -> void:
	if main != null and is_instance_valid(main):
		var pm_nodes := get_nodes_in_group("photo_mode")
		if not pm_nodes.is_empty() and bool(pm_nodes[0].get("active")):
			pm_nodes[0].call("close")
		var pause := main.get_node_or_null("PauseMenu") as PauseMenu
		if pause != null and pause.visible:
			pause.resume()
		main.queue_free()
	await frames(3)
	current_scene = null
	opts.cfg_path = real_cfg
	opts.options = real_options
	opts.apply_graphics()
	_remove(TEST_CFG)
	_remove(MISSING_CFG)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
