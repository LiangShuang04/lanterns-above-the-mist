extends SceneTree
## Cultivation HUD and death screen tests (stand-ins for qi, spells, realm):
##   godot --headless --path . --script res://tests/test_hud.gd

var failures := 0

const FAKE_VITALS := """
extends "res://scripts/vitals.gd"
func _enter_tree() -> void:
	super._enter_tree()
	qi = 60.0
	set_process(false)
func _process(_delta: float) -> void:
	pass
func set_qi(v: float) -> void:
	qi = clampf(v, 0.0, max_qi)
	qi_changed.emit(qi, max_qi)
func reset() -> void:
	super.reset()
	qi = 60.0
"""

const FAKE_STATE := """
extends Node
signal saved(slot: String)
signal loaded(slot: String)
signal load_failed(slot: String, reason: String)
var quests := {}
var caps := 0
var realm := {"name": "Dew Gathering", "stage": "Low", "progress": 0.18}
var realm_on := true
func realm_info() -> Dictionary:
	return realm if realm_on else {}
"""

const FAKE_SPELLS := """
extends Node
signal slots_changed
signal selected_changed(index: int)
var selected := 0
var slots: Array = []
func _init() -> void:
	slots = [
		{"id": "cloud_palm", "name": "Cloud Palm", "icon_color": Color(0.55, 0.80, 0.70), "cooldown_left": 0.0, "cooldown": 4.0, "qi_cost": 10.0},
		{"id": "jade_needle", "name": "Jade Needle", "icon_color": Color(0.85, 0.76, 0.52), "cooldown_left": 2.0, "cooldown": 6.0, "qi_cost": 15.0},
		{"id": "mist_step", "name": "Mist Step", "icon_color": Color(0.50, 0.62, 0.78), "cooldown_left": 0.0, "cooldown": 8.0, "qi_cost": 70.0},
		{}, {}, {}
	]
func hotbar_slots() -> Array:
	return slots
func select(i: int) -> void:
	selected = i
	selected_changed.emit(i)
func set_cd(i: int, left: float) -> void:
	slots[i]["cooldown_left"] = left
	slots_changed.emit()
"""

func _node(src: String, name: String) -> Node:
	var sc := GDScript.new()
	sc.source_code = src
	sc.reload()
	var n := Node.new()
	n.set_script(sc)
	n.name = name
	var real := root.get_node_or_null(NodePath(name))
	if real:
		root.remove_child(real)
		real.queue_free()
	root.add_child(n)
	return n

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and args[0] == "shots":
		call_deferred("_shots", args[1] if args.size() > 1 else "res://.godot/hud_shots")
		return
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("HUD test suite timed out")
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

func seconds(t: float) -> void:
	await create_timer(t, true).timeout
	await process_frame

func _run() -> void:
	root.size = Vector2i(1280, 720)
	var temp_poi := "user://test_hud_map_poi.cfg"
	if FileAccess.file_exists(temp_poi):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_poi))
	Discoveries.default_cfg_path = temp_poi
	var temp_travel := "user://test_hud_map_travel.cfg"
	if FileAccess.file_exists(temp_travel):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_travel))
	FastTravel.default_cfg_path = temp_travel
	var fake_state := _node(FAKE_STATE, "GameState")
	var fake_vitals := _node(FAKE_VITALS, "Vitals")
	var spells := _node(FAKE_SPELLS, "Spells")
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	await seconds(0.4)
	var hud: Hud = main.get_node("HUD")
	var death: DeathScreen = main.get_node("DeathScreen")
	check(hud != null and death != null and hud.hotbar != null, "HUD and death screen installed with a hotbar")

	# --- controls hint shows at first, then fades after its time
	check(hud.hint != null and hud.hint.visible and hud.hint.modulate.a > 0.9, "Controls hint starts visible")
	hud._hint_t = 0.05
	hud._hint_last_pos = hud._compass_player.global_position + Vector3(0.5, 0.0, 0.0)
	hud._process(0.05)
	await seconds(0.25)
	check(hud.hint.visible and hud.hint.modulate.a < 1.0, "Controls hint starts fading after its time (alpha %.2f)" % hud.hint.modulate.a)
	await seconds(Hud.HINT_FADE + 0.25)
	check(not hud.hint.visible and hud.hint.modulate.a <= 0.01, "Controls hint is faded out and hidden after its time (alpha %.2f)" % hud.hint.modulate.a)

	# --- HP + qi bars
	fake_vitals.health = 42.0
	fake_vitals.changed.emit()
	check(is_equal_approx(hud.health_bar.value, 42.0) and hud.values[0].text == "42", "HP bar follows Vitals.changed (%s)" % hud.values[0].text)
	check(hud.qi_bar.visible and hud.qi_row.visible and is_equal_approx(hud.qi_bar.value, 60.0) and is_equal_approx(hud.qi_bar.max_value, 100.0) and hud.qi_value.text == "60", "Qi bar reads qi/max_qi (%s / %s)" % [hud.qi_bar.value, hud.qi_bar.max_value])
	fake_vitals.set_qi(35.0)
	await process_frame
	check(is_equal_approx(hud.qi_bar.value, 35.0) and hud.qi_value.text == "35", "qi_changed signal updates the qi bar (%s)" % hud.qi_value.text)
	var dummy := Node.new()
	hud._update_qi(dummy)
	check(not hud.qi_row.visible and not hud._has_qi, "Qi row hides gracefully when vitals has no qi")
	dummy.free()
	fake_vitals.changed.emit()
	check(hud.qi_row.visible, "Qi row returns when vitals has qi again")

	# --- realm name, stage and cultivation progress
	check(hud.realm_box.visible and hud.realm_label.text == "Dew Gathering" and hud.realm_stage.text == "Low" and is_equal_approx(hud.progress_bar.value, 0.18), "Realm: '%s' / '%s' at %.0f%%" % [hud.realm_label.text, hud.realm_stage.text, hud.progress_bar.value * 100.0])
	fake_state.realm = {"name": "Rill Opening", "stage": "Middle", "progress": 0.7}
	await seconds(0.35)
	check(hud.realm_label.text == "Rill Opening" and hud.realm_stage.text == "Middle" and is_equal_approx(hud.progress_bar.value, 0.7), "Realm updates from realm_info: '%s' / '%s'" % [hud.realm_label.text, hud.realm_stage.text])
	fake_state.realm = {"name": "Deep Well", "stage": 2, "progress": 0.5}
	await seconds(0.35)
	check(hud.realm_stage.text == "Stage 2", "Numeric stage reads '%s'" % hud.realm_stage.text)
	fake_state.realm_on = false
	await seconds(0.35)
	check(not hud.realm_box.visible, "Realm row hides gracefully when realm_info is missing")
	fake_state.realm_on = true
	fake_state.realm = {"name": "Dew Gathering", "stage": "Low", "progress": 0.18}
	await seconds(0.35)
	check(hud.realm_box.visible, "Realm row returns when realm_info is back")

	# --- compact needs strip only shows when low
	fake_vitals.water = 60.0
	fake_vitals.food = 60.0
	fake_vitals.radiation = 10.0
	fake_vitals.changed.emit()
	check(not hud.needs_panel.visible and not hud.need_rows[0].visible and not hud.need_rows[1].visible and not hud.need_rows[2].visible, "Needs strip hidden when water, food and miasma are fine")
	fake_vitals.water = 17.0
	fake_vitals.changed.emit()
	check(hud.needs_panel.visible and hud.need_rows[0].visible and not hud.need_rows[1].visible and not hud.need_rows[2].visible and is_equal_approx(hud.water_bar.value, 17.0) and hud.need_values[0].text == "17", "Thirst chip appears when water is low (%s)" % hud.need_values[0].text)
	fake_vitals.food = 10.0
	fake_vitals.radiation = 63.0
	fake_vitals.changed.emit()
	check(hud.need_rows[1].visible and hud.need_rows[2].visible and is_equal_approx(hud.food_bar.value, 10.0) and is_equal_approx(hud.rads_bar.value, 63.0), "Hunger and miasma chips appear when low/high")
	fake_vitals.water = 60.0
	fake_vitals.food = 60.0
	fake_vitals.radiation = 0.0
	fake_vitals.changed.emit()
	check(not hud.needs_panel.visible, "Needs strip hides again once recovered")

	# --- 6-slot technique hotbar, bottom centre
	var hb := hud.hotbar
	check(hb.visible and hb.has_spells and hb.slots.size() == 6 and not (hb.slots[0] as Dictionary).is_empty() and (hb.slots[3] as Dictionary).is_empty(), "Hotbar visible with 6 slots from Spells.hotbar_slots()")
	var r0 := hb.slot_rect(0)
	var r5 := hb.slot_rect(5)
	var gr := hb.get_global_rect()
	check(is_equal_approx(r0.position.x, 0.0) and is_equal_approx(r5.end.x, 376.0) and is_equal_approx(r5.position.x, 320.0) and is_equal_approx(r0.size.x, 56.0), "Slot geometry: 6 x 56 px, 8 px gaps, total 376 px")
	check(is_equal_approx(gr.position.x + gr.size.x * 0.5, 640.0) and is_equal_approx(gr.end.y, 700.0) and is_equal_approx(gr.size.x, 376.0) and is_equal_approx(gr.size.y, 56.0), "Hotbar anchored bottom-centre at %s" % str(gr))
	spells.select(1)
	await process_frame
	check(hb.selected == 1 and hb.name_label.visible and hb.name_label.text == "Jade Needle" and hb.selected_name == "Jade Needle", "Selected technique full name above the bar: '%s'" % hb.name_label.text)
	var long_name := "Thousand-Wick Cloud-Splitting Palm"
	spells.slots[1]["name"] = long_name
	spells.slots_changed.emit()
	await process_frame
	check(hb.name_label.visible and hb.name_label.text == long_name and hb.selected_name == long_name and hb.name_label.position.y < 0.0, "Long selected name shown in full above the bar: '%s'" % hb.name_label.text)
	spells.slots[1]["name"] = "Jade Needle"
	spells.slots_changed.emit()
	await process_frame
	spells.select(3)
	await process_frame
	check(not hb.name_label.visible and hb.selected_name == "", "Empty selected slot hides the technique name")
	spells.select(1)
	await process_frame
	check(hb.name_label.visible and hb.name_label.text == "Jade Needle", "Technique name returns with a filled selected slot")
	check(is_equal_approx(hb.cooldown_fraction(1), 2.0 / 6.0) and hb.cooldown_fraction(0) == 0.0, "Cooldown sweep fraction %.2f on slot 2" % hb.cooldown_fraction(1))
	spells.set_cd(1, 1.0)
	await process_frame
	check(is_equal_approx(hb.cooldown_fraction(1), 1.0 / 6.0), "Cooldown sweep follows slots_changed")
	check(hb.is_dimmed(2) and not hb.is_dimmed(0), "Slot dims when qi is below its cost (qi %.0f, cost %.0f)" % [hb.qi, float((hb.slots[2] as Dictionary).get("qi_cost", 0.0))])
	fake_vitals.set_qi(90.0)
	await process_frame
	check(not hb.is_dimmed(2), "Dim clears once qi is enough")
	hud._bind_spells(null)
	await process_frame
	check(not hb.visible and hb.slots.is_empty(), "Hotbar hides gracefully when Spells is missing")
	hud._bind_spells(spells)
	await process_frame
	check(hb.visible and hb.slots.size() == 6, "Hotbar returns when Spells is back")

	# --- name_map display names for the ENTERING banner, compass and minimap area
	var temp_map := "user://test_hud_name_map.json"
	var name_map := {"sites": {
		"Depot Ticket Yard": "Shardgate Market",
		"Passenger Platform": "Pilgrim's Rest",
		"Dispatch Quarter": "Tidewatch Terrace",
		"Freight Switchyard": "The Old Weirs",
		"East Freight Platform": "Eastwind Shrine",
		"Northern Loading Docks": "The Lantern Stair",
	}}
	var mf := FileAccess.open(temp_map, FileAccess.WRITE)
	mf.store_string(JSON.stringify(name_map))
	mf.close()
	var lm := hud.landmarks
	lm.reload_names(temp_map)
	check(lm.sites.size() == 6 and lm.sites.all(func(m): return m.name == name_map.sites.get(m.old_name, m.old_name)) and lm.sites.any(func(m): return m.name == "Shardgate Market"), "Landmarks show name_map display names on sites: %s" % str(lm.sites.map(func(m): return m.name)))
	check(lm.mapped_name("Depot Ticket Yard") == "Shardgate Market" and lm.mapped_name("Unknown Place") == "Unknown Place", "mapped_name uses sites and leaves unknown names unchanged")
	var player: Node3D = main.get_node("Player")
	var terrain := main.get_node("Terrain") as Terrain3D
	var found_site := lm.sites.filter(func(m): return m.name == "Shardgate Market")
	var site = found_site[0]
	var ruin_at: Vector2 = site.ruins[0]
	var near_at := Vector3(ruin_at.x + 6.0, 0, ruin_at.y)
	near_at.y = terrain.data.get_height(near_at) + 0.1
	# Teleporting here also enters the undiscovered "The Tide Lanterns" region, so the
	# FastTravel region banner appears a few frames later and holds our ENTERING banner
	# (hud._banner_blocked). The banner must stay held while that blocker is visible and
	# show once it is gone; wait on both states with a frame limit, never a fixed delay.
	var travel: FastTravel = main.get_node("MapData").get("travel") as FastTravel
	player.global_position = near_at
	lm.update()
	var blocked_seen := await _wait_condition(func() -> bool: return travel != null and travel.banner != null and travel.banner.visible, 600)
	check(blocked_seen, "map region banner appears at the site (the blocker for the ENTERING banner)")
	var held := not hud.banner.visible
	var shown_while_blocked := hud.banner.visible
	var waited := 0
	while blocked_seen and travel.banner.visible and waited < 900:
		await physics_frame
		waited += 1
		if travel.banner.visible and hud.banner.visible:
			held = false
			shown_while_blocked = true
	check(blocked_seen and held, "ENTERING banner is held while the map banner is visible (blocker=%s, shown while blocked=%s)" % [str(blocked_seen), str(shown_while_blocked)])
	var shown := await _wait_condition(func() -> bool: return not travel.banner.visible and hud.banner.visible and hud.banner_site.text == "Shardgate Market", 900)
	var banner_ok := lm.current == "Shardgate Market" and shown and hud.banner_site.text == "Shardgate Market"
	if not banner_ok:
		print("ENTERING banner state: %s" % _blocker_report(hud))
	check(banner_ok, "ENTERING banner shows display name '%s' once the blocker is gone (current '%s', blocked=%s)" % [hud.banner_site.text, lm.current, str(travel.banner.visible)])
	check(hud.compass.marks.any(func(m): return m.name == "Shardgate Market") and not hud.compass.marks.any(func(m): return m.name == "Depot Ticket Yard"), "Compass shows display names, not old site names")
	player.global_position = Vector3(0, terrain.data.get_height(Vector3.ZERO) + 0.1, 0)
	lm.update()
	await frames(2)
	lm.reload_names("user://test_hud_missing_name_map.json")
	check(lm.sites.any(func(m): return m.old_name == "Shardgate Market" and m.name == "Shardgate Market"), "Missing name_map falls back to the data site name")
	lm.reload_names(temp_map)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_map))

	# --- death screen: fallen theme, original wording, no shake
	var death_src := FileAccess.get_file_as_string("res://scripts/ui/death_screen.gd").to_lower()
	check(not ("wasteland" in death_src) and not ("radiation" in death_src) and not ("scavenger" in death_src) and not ("mutant" in death_src), "Death screen code has no wasteland/sci-fi wording")
	fake_vitals.reset()
	await frames(2)
	fake_vitals.damage(1000.0, Vector3.ZERO)
	await seconds(DeathScreen.DELAY + 0.35)
	check(death.visible and death.title.text == "FALLEN" and DeathScreen.FALLEN_LINES.has(death.message.text), "Death screen: '%s' / '%s'" % [death.title.text, death.message.text])
	check(death.message.autowrap_mode != TextServer.AUTOWRAP_OFF and death.respawn_button.text == "Rise Again", "Death screen message wraps, button '%s'" % death.respawn_button.text)
	check(death.root.position.is_equal_approx(Vector2.ZERO) and death.root.scale.is_equal_approx(Vector2.ONE), "Death screen root is not shaken (position %s, scale %s)" % [str(death.root.position), str(death.root.scale)])
	death.respawn_button.pressed.emit()
	await frames(8)
	var fresh := current_scene
	check(not fake_vitals.dead and is_equal_approx(fake_vitals.health, 80.0) and fresh != null and fresh != main and fresh.has_node("HUD"), "Rise Again resets vitals and reloads the scene")
	if fresh:
		fresh.queue_free()
	await frames(5)
	for path in [temp_map, temp_poi, temp_travel, "user://test_hud_missing_name_map.json"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	FastTravel.default_cfg_path = FastTravel.PROD_CFG
	Discoveries.default_cfg_path = Discoveries.PROD_CFG
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

func _wait_condition(cond: Callable, max_frames: int) -> bool:
	for i in range(max_frames):
		if cond.call():
			return true
		await physics_frame
	return cond.call()

func _blocker_report(hud: Hud) -> String:
	var parts: Array[String] = []
	parts.append("banner.visible=%s held=%s active=%s top='%s' site='%s' rect=%s" % [str(hud.banner.visible), str(hud.get("_banner_held")), str(hud.get("_banner_active")), hud.banner_top.text, hud.banner_site.text, str(hud.banner.get_global_rect())])
	var world := hud.get_parent()
	var md := world.get_node_or_null("MapData") if world else null
	if md != null:
		for key in ["travel", "discoveries"]:
			var owner = md.get(key)
			if owner != null and is_instance_valid(owner):
				var b = owner.get("banner")
				if b is CanvasItem:
					var ci := b as CanvasItem
					parts.append("%s.banner visible=%s in_tree=%s" % [key, str(ci.visible), str(ci.is_visible_in_tree())])
				else:
					parts.append("%s.banner=null" % key)
			else:
				parts.append("%s=null" % key)
	else:
		parts.append("MapData=null")
	if world != null:
		var prog: Node = null
		for c in world.get_children():
			if c is ProgressionHud:
				prog = c
				break
		if prog != null:
			var lbl = prog.get("breakthrough_label")
			if lbl is Control:
				var c2 := lbl as Control
				parts.append("breakthrough(%s) visible=%s in_tree=%s text='%s' rect=%s intersects=%s" % [prog.name, str(c2.visible), str(c2.is_visible_in_tree()), str((lbl as Label).text), str(c2.get_global_rect()), str(hud.banner.get_global_rect().intersects(c2.get_global_rect()))])
		else:
			parts.append("ProgressionHud=missing")
	return ", ".join(parts)

func _design_rect(c: Control, root: UiRoot) -> Rect2:
	var g := c.get_global_rect()
	return Rect2(g.position / root.scale.x, g.size / root.scale.x)

func _report(label: String, hud: Hud) -> void:
	var r: UiRoot = hud.root
	print("SHOT %s  root scale %.2f  design %s" % [label, r.scale.x, str(r.size)])
	for item in [["vitals", hud.vitals_panel], ["needs", hud.needs_panel], ["hotbar", hud.hotbar], ["compass", hud.compass]]:
		var c: Control = item[1]
		var g := c.get_global_rect()
		var d := _design_rect(c, r)
		print("SHOT %-7s %-8s visible=%s  design=(%.0f, %.0f, %.0f×%.0f)  screen=(%.0f, %.0f, %.0f×%.0f)" % [label, item[0], str(c.visible), d.position.x, d.position.y, d.size.x, d.size.y, g.position.x, g.position.y, g.size.x, g.size.y])
	for i in hud.hotbar.slots.size():
		var sr := hud.hotbar.slot_rect(i)
		var p := hud.hotbar.get_global_rect().position / r.scale.x + sr.position
		print("SHOT %-7s slot %d  design=(%.0f, %.0f, %.0f×%.0f)" % [label, i + 1, p.x, p.y, sr.size.x, sr.size.y])

func _shots(out_dir: String) -> void:
	var dir := ProjectSettings.globalize_path(out_dir)
	DirAccess.make_dir_recursive_absolute(dir)
	root.size = Vector2i(1280, 720)
	var fake_state := _node(FAKE_STATE, "GameState")
	var fake_vitals := _node(FAKE_VITALS, "Vitals")
	var spells := _node(FAKE_SPELLS, "Spells")
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(40)
	await seconds(0.5)
	var hud: Hud = main.get_node("HUD")
	var death: DeathScreen = main.get_node("DeathScreen")
	fake_vitals.health = 72.0
	fake_vitals.water = 60.0
	fake_vitals.food = 60.0
	fake_vitals.radiation = 0.0
	fake_vitals.qi = 35.0
	fake_vitals.changed.emit()
	fake_vitals.qi_changed.emit(35.0, 100.0)
	spells.select(1)
	spells.set_cd(1, 2.0)
	fake_state.realm = {"name": "Dew Gathering", "stage": "Low", "progress": 0.18}
	fake_state.realm_info()
	await seconds(0.4)
	_report("1280", hud)
	var img := root.get_viewport().get_texture().get_image()
	img.save_png("%s/hud_1280x720.png" % dir)
	# low needs strip
	fake_vitals.water = 17.0
	fake_vitals.food = 22.0
	fake_vitals.radiation = 63.0
	fake_vitals.changed.emit()
	await frames(3)
	_report("low", hud)
	img = root.get_viewport().get_texture().get_image()
	img.save_png("%s/hud_low_1280x720.png" % dir)
	fake_vitals.water = 60.0
	fake_vitals.food = 60.0
	fake_vitals.radiation = 0.0
	fake_vitals.changed.emit()
	# 1920x1080
	root.size = Vector2i(1920, 1080)
	await frames(8)
	await seconds(0.3)
	_report("1920", hud)
	img = root.get_viewport().get_texture().get_image()
	img.save_png("%s/hud_1920x1080.png" % dir)
	# death screen
	root.size = Vector2i(1280, 720)
	await frames(8)
	fake_vitals.health = 80.0
	fake_vitals.dead = false
	fake_vitals.damage(1000.0, Vector3.ZERO)
	await seconds(DeathScreen.DELAY + 0.5)
	img = root.get_viewport().get_texture().get_image()
	img.save_png("%s/death_1280x720.png" % dir)
	print("SHOT death   '%s' — '%s'  design=(%.0f, %.0f, %.0f×%.0f)" % [death.title.text, death.message.text, _design_rect(death.title, hud.root).position.x, _design_rect(death.title, hud.root).position.y, _design_rect(death.title, hud.root).size.x, _design_rect(death.title, hud.root).size.y])
	print("shots saved to %s" % dir)
	quit(0)
