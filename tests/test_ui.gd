extends SceneTree
## Game UI tests: godot --headless --path . --script res://tests/test_ui.gd

var failures := 0

const FAKE_ENEMY := """
extends Node3D
signal barked(enemy, text: String)
var health := 100.0
var max_health := 100.0
func _ready() -> void:
	add_to_group("enemy")
"""

## Stands in for the backend's GameState: quest signals with different argument lists,
## a `quests` table, read_note, saved. No respawn or settings, so those tests take the
## no-backend path.
const FAKE_STATE := """
extends Node
signal quest_started(id: String)
signal quest_updated(id: String, step: int, progress: int)
signal quest_done(id: String)
signal saved(slot: String)
var quests := {}
var notes_read: Array[String] = []
func read_note(id: String) -> void:
	notes_read.append(id)
"""
const FAKE_CRAFTING := """
extends Node
var crafted: Array[String] = []
func recipes_for(station: String) -> Array:
	return ["r_salvaged_saline_pouch"] if station == "hands" else []
func can_craft(id: String) -> bool:
	return true
func craft(id: String) -> bool:
	crafted.append(id)
	return true
"""

func _node(src: String, name: String) -> Node:
	var sc := GDScript.new()
	sc.source_code = src
	sc.reload()
	var n := Node.new()
	n.set_script(sc)
	n.name = name
	# the real autoload (e.g. the backend's GameState) is swapped out so the stand-in gets its name
	var real := root.get_node_or_null(NodePath(name))
	if real:
		root.remove_child(real)
		real.queue_free()
	root.add_child(n)
	return n

func _initialize() -> void:
	call_deferred("_run")
	create_timer(40.0).timeout.connect(func():
		push_error("UI test suite timed out")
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

func _key(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	var up := e.duplicate()
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()

func _run() -> void:
	var fake_state := _node(FAKE_STATE, "GameState")
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	var hud: Hud = main.get_node("HUD")
	var pause: PauseMenu = main.get_node("PauseMenu")
	var death: DeathScreen = main.get_node("DeathScreen")
	var pack: InventoryUI = main.get_tree().get_first_node_in_group("pack_ui")
	var vitals := Game.vitals()
	var inv := Game.inventory()
	vitals.reset()
	inv.clear()
	check(hud != null and pause != null and death != null and pack != null and main.has_node("Loading"), "UI installed: HUD, pause, death, pack, loading overlay")
	check(UiTheme.lines("loading_tips").size() >= 10 and UiTheme.level_name() == "The Mistsea Terraces", "ui_text.json: %d tips, level name %s" % [UiTheme.lines("loading_tips").size(), UiTheme.level_name()])

	# HUD follows the vitals
	vitals.health = 42.0
	vitals.water = 17.0
	vitals.radiation = 63.0
	vitals.changed.emit()
	check(is_equal_approx(hud.health_bar.value, 42.0) and hud.values[0].text == "42" and is_equal_approx(hud.water_bar.value, 17.0) and is_equal_approx(hud.rads_bar.value, 63.0), "HUD bars follow Vitals.changed (hp %s, water %s, rads %s)" % [hud.health_bar.value, hud.water_bar.value, hud.rads_bar.value])
	vitals.health = 20.0
	vitals.changed.emit()
	check(UiTheme.lines("low_health").has(hud.toast_label.text) and hud.vignette.visible, "Low health: toast '%s' and a standing vignette" % hud.toast_label.text)
	vitals.reset()
	await frames(2)
	check(not hud.vignette.visible, "Vignette gone once health is back up")

	# vignette on hurt, fading back out
	var player := main.get_node("Player") as Node3D
	vitals.damage(12.0, player.global_position + Vector3(5, 1, 0))
	await process_frame
	var amount: float = hud.vignette.material.get_shader_parameter("amount")
	check(hud.vignette.visible and amount > 0.3, "Damage vignette shows on hurt (amount %.2f)" % amount)
	await seconds(1.4)
	check(not hud.vignette.visible, "Damage vignette fades out")
	vitals.reset()

	# equip from the pack screen
	inv.clear()
	inv.add("box_of_screws", 3)
	inv.add("rusty_machete")
	var blade: int = inv.slots.find_custom(func(s): return s.get("id") == "rusty_machete")
	pack.toggle()
	pack.select(blade)
	check(not pack.equip_button.disabled and pack.equip_button.text == "Equip", "Pack: Equip offered for a weapon")
	pack.equip_button.pressed.emit()
	await process_frame
	check(inv.equipped.weapon == "rusty_machete" and pack.marks[blade].visible and pack.equip_button.text == "Unequip", "Pack: Equip puts the machete in hand, slot marked")
	check("Patinated Cleaver" in hud.weapon_label.text, "HUD shows the weapon: '%s'" % hud.weapon_label.text)
	check("damage" in pack.grid.get_child(blade).tooltip_text and "Patinated Cleaver" in pack.grid.get_child(blade).tooltip_text, "Pack slot tooltip has name and stats")
	pack.equip_button.pressed.emit()
	await process_frame
	check(inv.equipped.weapon == "" and not pack.marks[blade].visible and "Fists" in hud.weapon_label.text, "Pack: Unequip, HUD back to fists")
	pack.select(inv.slots.find_custom(func(s): return s.get("id") == "box_of_screws"))
	check(pack.equip_button.disabled, "Pack: no Equip for junk")
	# sorting by value: most valuable stack first
	inv.add("canned_mystery_meat", 1)
	pack.sort_by("value")
	var vals := []
	for s in inv.slots:
		if not s.is_empty():
			vals.append(float(Game.items().get_item(s.id).value) * s.count)
	var sorted := vals.duplicate()
	sorted.sort()
	sorted.reverse()
	check(vals == sorted and vals.size() == 3 and inv.slots[3].is_empty(), "Pack sort by value: %s" % str(vals))
	pack.toggle()
	inv.clear()

	# pause: P stops the tree, P again resumes; Esc with a free mouse pauses too
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_key(KEY_P)
	await process_frame
	check(paused and pause.visible and not player.can_process() and pause.can_process(), "Pause (P): tree paused, menu up, player stopped")
	pause.show_settings(true)
	check(pause.settings_col.visible and pause.sliders.size() == 7, "Pause settings: %d sliders" % pause.sliders.size())
	var slider: HSlider = pause.sliders["fov"][0]
	slider.value = 62.0
	check(is_equal_approx(main.get_viewport().get_camera_3d().fov, 62.0), "FOV slider changes the camera (%.0f)" % main.get_viewport().get_camera_3d().fov)
	slider.value = 50.0
	_key(KEY_ESCAPE)  # Esc leaves settings first
	await process_frame
	check(paused and not pause.settings_col.visible, "Esc in settings goes back, still paused")
	_key(KEY_P)
	await process_frame
	check(not paused and not pause.visible and player.can_process(), "Resume (P): tree runs again")
	_key(KEY_ESCAPE)
	await process_frame
	check(paused and pause.visible, "Esc with the mouse free pauses")
	pause.resume()
	await process_frame
	check(not paused, "Resume button path unpauses")

	# enemy bars and barks over a fake enemy
	var script := GDScript.new()
	script.source_code = FAKE_ENEMY
	script.reload()
	var enemy := Node3D.new()
	enemy.set_script(script)
	main.add_child(enemy)
	var cam := main.get_viewport().get_camera_3d()
	var fwd := -cam.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	enemy.global_position = cam.global_position + fwd * 10.0 + Vector3.DOWN * 1.5
	await seconds(0.4)
	var tag_i := hud.enemy_bars.enemies.find(enemy)
	check(tag_i >= 0, "Enemy bars pick up the enemy group")
	var tag: EnemyBars.Tag = hud.enemy_bars.widgets[tag_i] if tag_i >= 0 else null
	var want := cam.unproject_position(enemy.global_position + Vector3.UP * EnemyBars.HEIGHT) / hud.root.scale.x
	check(tag != null and tag.visible and tag.position.distance_to(want) < 2.0, "Bar over the enemy at %s (want %s)" % [str(tag.position if tag else Vector2.ZERO), str(want)])
	enemy.health = 40.0
	enemy.global_position += cam.global_basis.x * 3.0
	await frames(2)
	want = cam.unproject_position(enemy.global_position + Vector3.UP * EnemyBars.HEIGHT) / hud.root.scale.x
	check(tag.visible and is_equal_approx(tag.bar.value, 0.4) and tag.position.distance_to(want) < 2.0, "Bar follows the enemy and shows 40 %% (%.2f)" % tag.bar.value)
	enemy.emit_signal("barked", enemy, "Dibs on the boots!")
	await process_frame
	check(tag.bark.visible and tag.bark.text == "Dibs on the boots!", "Bark text shows over the enemy")
	enemy.global_position = cam.global_position - fwd * 10.0
	await frames(2)
	check(not tag.visible, "Bar hides when the enemy is behind the camera")
	enemy.global_position = cam.global_position + fwd * 10.0 + cam.global_basis.x * 60.0
	await frames(2)
	check(not tag.visible, "Bar hides when the enemy is off-screen to the side")
	enemy.global_position = cam.global_position + fwd * 10.0
	enemy.health = 0.0
	await frames(2)
	check(not tag.visible, "Bar hides when the enemy is dead")
	var pool_before: int = hud.enemy_bars._pool.size()
	enemy.queue_free()
	await seconds(0.1)
	# real enemies from the spawner may be on screen too, so only the fake's bar is checked
	check(not hud.enemy_bars.enemies.has(enemy) and hud.enemy_bars._pool.size() == pool_before + 1, "Freed enemy's widget goes back to the pool")

	# scaling: the 1280×720 design area fills the window, ×1 at 720p, ×3 at 4K, wider when ultrawide
	var r: UiRoot = hud.root
	r.fit_to(Vector2(1280, 720))
	var s1 := r.scale.x
	r.fit_to(Vector2(3840, 2160))
	var s4 := r.scale.x
	var size4 := r.size
	r.fit_to(Vector2(2560, 1080))
	var wide := r.size
	r.fit()
	check(is_equal_approx(s1, 1.0) and is_equal_approx(s4, 3.0) and size4.is_equal_approx(Vector2(1280, 720)) and wide.y == 720.0 and wide.x > 1280.0, "UiRoot: ×%.1f at 720p, ×%.1f at 4K, ultrawide design area %s" % [s1, s4, str(wide)])
	# the controls hint wraps inside a 1280×720 window instead of running off the right edge
	var hint: Label = hud.hint
	r.fit_to(Vector2(1280, 720))
	await process_frame
	var hr := hint.get_rect()
	var lines := hint.get_line_count()
	check(hint != null and hint.visible and hr.position.x >= 0.0 and hr.end.x <= 1280.0 and hr.end.y <= 720.0 and lines >= 2, "Controls hint wraps inside 1280×720: %d line(s), rect %s" % [lines, str(hr)])
	r.fit()

	# readable notes: Read opens the paper sheet with the note's name and text; Esc closes it first
	var note_item: Dictionary = {}
	for it in Game.items().all_items():
		if it.get("readable", false):
			note_item = it
			break
	inv.clear()
	inv.add("rusty_machete")
	inv.add(note_item.id)
	pack.toggle()
	pack.select(0)
	check(pack.read_button.disabled, "Pack: no Read for a machete")
	var note_slot: int = inv.slots.find_custom(func(s): return s.get("id") == note_item.id)
	pack.select(note_slot)
	check(not pack.read_button.disabled and "(readable)" in pack.grid.get_child(note_slot).tooltip_text, "Pack: Read offered for '%s'" % note_item.name)
	pack.read_button.pressed.emit()
	await process_frame
	check(pack.note.visible and pack.note.title.text == note_item.name and pack.note.text.text == note_item.text, "Note sheet shows '%s' (%d chars)" % [pack.note.title.text, pack.note.text.text.length()])
	_key(KEY_ESCAPE)
	await process_frame
	check(not pack.note.visible and pack.visible, "Esc closes the note, the pack stays open")
	pack.read_button.pressed.emit()
	pack.drop_button.pressed.emit()
	await process_frame
	check(not pack.note.visible, "Dropping the note closes the sheet")
	pack.toggle()
	inv.clear()

	# landmarks: sites on the compass, "entering" banner within 10 m of a site's ruin
	var lm := hud.landmarks
	var names := lm.sites.map(func(m): return m.name)
	check(lm.sites.size() == 6 and lm.ruins.size() == 20 and hud.compass.marks.size() >= 6 and names.all(func(n): return hud.compass.marks.any(func(m): return m.name == n)), "Landmarks: %d sites and %d named ruins, all sites on the compass" % [lm.sites.size(), lm.ruins.size()])
	var site = lm.sites[0]
	var ruin_at: Vector2 = site.ruins[0]
	var near_at := Vector3(ruin_at.x + 6.0, 0, ruin_at.y)
	var bearing_before: float = site.bearing
	var terrain := main.get_node("Terrain") as Terrain3D
	near_at.y = terrain.data.get_height(near_at) + 0.1
	player.global_position = near_at
	lm.update()
	await process_frame
	check(lm.current == site.name and hud.banner.visible and hud.banner_site.text == site.name, "Entering banner: '%s' at 6 m from its ruin" % hud.banner_site.text)
	var d: Vector2 = site.at - Vector2(player.global_position.x, player.global_position.z)
	check(absf(angle_difference(site.bearing, atan2(d.x, -d.y))) < 0.01 and not is_equal_approx(site.bearing, bearing_before), "Site bearing follows the player (%.1f deg)" % rad_to_deg(site.bearing))
	check(hud.compass.marks.any(func(m): return not m.site), "A named ruin nearby shows on the compass")
	player.global_position = Vector3(0, terrain.data.get_height(Vector3.ZERO) + 0.1, 0)
	lm.update()
	var still_in := lm.current
	await frames(2)
	check(still_in == "" or still_in != site.name, "Leaving the site clears it (now '%s')" % still_in)

	# quests: banners from quest_ui, the HUD tracker, the journal (J)
	check(not hud.tracker.visible, "No tracker without an active job")
	fake_state.quests = {"q_hound_cull": {"state": "active", "step": 0, "progress": 2}, "q_rainwater_run": {"state": "done", "step": 1, "progress": 5}}
	fake_state.quest_started.emit("q_hound_cull")
	await process_frame
	check(hud.banner.visible and hud.banner_site.text == "Mistgaunt Cull" and UiTheme._text.quest_ui.new.any(func(l): return l.to_upper() == hud.banner_top.text), "Quest banner: '%s / %s'" % [hud.banner_top.text, hud.banner_site.text])
	check(hud.tracker.visible and "Mistgaunt Cull" in hud.tracker_title.text and hud.tracker_step.text.ends_with("2/4") and not "(4)" in hud.tracker_step.text, "Tracker: '%s' — '%s'" % [hud.tracker_title.text, hud.tracker_step.text])
	fake_state.quests.q_hound_cull.progress = 4
	fake_state.quest_updated.emit("q_hound_cull", 0, 4)
	await process_frame
	check(hud.tracker_step.text.ends_with("4/4") and UiTheme._text.quest_ui.updated.any(func(l): return l.to_upper() == hud.banner_top.text), "quest_updated (3 args): tracker 4/4, banner '%s'" % hud.banner_top.text)
	var journal: Journal = main.get_node("Journal")
	_key(KEY_J)
	await process_frame
	var titles := journal.list.get_children().filter(func(c): return c is Button).map(func(b): return b.text)
	check(journal.visible and titles.size() == 2 and journal.title.text == "Mistgaunt Cull" and journal.steps.get_child_count() == 1 and "4/4" in journal.steps.get_child(0).text, "Journal (J): %s, showing '%s'" % [str(titles), journal.title.text])
	journal.selected = "q_rainwater_run"
	journal.refresh()
	await process_frame
	check(journal.outcome.visible and journal.outcome.text != "" and "✓" in journal.steps.get_child(0).text and not journal.track_button.visible and "Reward:" in journal.reward.text, "Journal: done job shows its ending, ticked steps and reward")
	_key(KEY_ESCAPE)
	await process_frame
	check(not journal.visible and not paused, "Esc closes the journal (and does not pause)")
	fake_state.quests.q_hound_cull.state = "done"
	fake_state.quest_done.emit("q_hound_cull")
	await process_frame
	check(not hud.tracker.visible and hud.banner_site.text == "Mistgaunt Cull" and UiTheme._text.quest_ui.done.any(func(l): return l.to_upper() == hud.banner_top.text), "quest_done: banner '%s', tracker gone" % hud.banner_top.text)
	# reading a note tells the backend
	inv.clear()
	inv.add(note_item.id)
	pack.toggle()
	pack.select(0)
	pack.read_selected()
	check(not fake_state.notes_read.is_empty() and fake_state.notes_read.back() == note_item.id, "Reading a note calls GameState.read_note(%s)" % note_item.id)
	# crafting by hand (no backend Crafting): inputs owned/needed, Craft makes it
	pack.craft_button.pressed.emit()
	await process_frame
	var cp := pack.craft
	check(cp.visible and not pack.note.visible and cp.rows.get_child_count() == 3, "Craft panel opens from the pack, note closes, %d hand recipes" % cp.rows.get_child_count())
	var saline: Dictionary = CraftBook.all()["r_salvaged_saline_pouch"]
	var btn := cp.rows.find_child("Craft_r_salvaged_saline_pouch", true, false) as Button
	check(btn != null and btn.disabled, "Craft disabled without the inputs")
	for i in saline.inputs:
		inv.add(i.id, int(i.count))
	await process_frame
	btn = cp.rows.find_child("Craft_r_salvaged_saline_pouch", true, false) as Button
	var needs_text: String = btn.get_parent().get_child(1).get_child(1).text
	check(not btn.disabled and "1/1" in needs_text and "#9fcf86" in needs_text, "Inputs shown owned/needed in green: %s" % needs_text.left(60))
	btn.pressed.emit()
	await process_frame
	check(inv.count_of("salvaged_saline_pouch") == 1 and saline.inputs.all(func(i): return inv.count_of(i.id) == 0) and UiTheme._text.craft_ui.crafted.any(func(l): return hud.toast_label.text.begins_with(l)), "Crafted: '%s'" % hud.toast_label.text)
	# with a backend Crafting node, the panel asks it
	var fake_craft := _node(FAKE_CRAFTING, "Crafting")
	cp.refresh()
	await process_frame
	(cp.rows.find_child("Craft_r_salvaged_saline_pouch", true, false) as Button).pressed.emit()
	check(cp.rows.get_child_count() >= 1 and fake_craft.crafted == ["r_salvaged_saline_pouch"], "Craft panel uses Crafting.recipes_for/can_craft/craft when present")
	fake_craft.queue_free()
	pack.toggle()
	inv.clear()
	# radio subtitle, save line, elite warning
	hud.say_radio()
	await process_frame
	check(hud.radio.visible and UiTheme.lines("radio_chatter").has(hud.radio_line.text), "Radio subtitle: '%s'" % hud.radio_line.text.left(50))
	fake_state.saved.emit("auto")
	await process_frame
	check(hud.save_note.modulate.a > 0.5 and UiTheme._text.save_ui.saved.any(func(l): return l in hud.save_note.text), "Save line: '%s'" % hud.save_note.text)
	var elite_src := GDScript.new()
	elite_src.source_code = FAKE_ENEMY + "\nvar elite := true\n"
	elite_src.reload()
	var boss := Node3D.new()
	boss.set_script(elite_src)
	main.add_child(boss)
	boss.global_position = cam.global_position + fwd * 12.0
	await seconds(0.4)
	check(UiTheme.lines("elite_warnings").has(hud.toast_label.text), "Elite warning: '%s'" % hud.toast_label.text)
	boss.queue_free()
	fake_state.queue_free()
	await frames(2)

	# live quests: the real backend Quests object (Game.state().quests), not a table
	var real_gs: Node = load("res://scripts/backend/game_state.gd").new()
	real_gs.name = "GameState"
	root.add_child(real_gs)
	await frames(2)
	var rq: Variant = real_gs.get("quests")
	QuestLog.listen(hud, hud._on_quest)
	QuestLog.listen(journal, journal._on_quest)
	check(rq != null and rq.active.is_empty() and rq.done.is_empty() and QuestLog.status("q_hound_cull").state == "", "Real Quests: fresh run reads as not started")
	rq.start("q_hound_cull")
	await process_frame
	var st0 := QuestLog.status("q_hound_cull")
	check(st0.state == "active" and int(st0.step) == 0 and int(st0.progress) == 0, "Real Quests: accepted quest is active at step 0, progress 0 (%s)" % str(st0))
	check(hud.tracker.visible and "Mistgaunt Cull" in hud.tracker_title.text and hud.tracker_step.text.ends_with("0/4"), "Real Quests: HUD tracker follows accept: '%s' — '%s'" % [hud.tracker_title.text, hud.tracker_step.text])
	_key(KEY_J)
	await process_frame
	check(journal.visible and journal.title.text == "Mistgaunt Cull" and journal.steps.get_child_count() == 1 and "0/4" in journal.steps.get_child(0).text and "Mistgaunt Hounds" in journal.steps.get_child(0).text, "Real Quests: journal shows the accepted job (%s)" % (journal.steps.get_child(0).text if journal.steps.get_child_count() > 0 else "no steps"))
	for i in 2:
		rq.on_kill("rust_hound")
	await process_frame
	var st1 := QuestLog.status("q_hound_cull")
	check(st1.state == "active" and int(st1.progress) == 2 and "2/4" in journal.steps.get_child(0).text and hud.tracker_step.text.ends_with("2/4"), "Real Quests: progress updates the journal live (%s, tracker '%s')" % [str(st1), hud.tracker_step.text])
	for i in 2:
		rq.on_kill("rust_hound")
	await process_frame
	var st2 := QuestLog.status("q_hound_cull")
	check(st2.state == "done" and "q_hound_cull" in rq.done and not rq.active.has("q_hound_cull") and not hud.tracker.visible, "Real Quests: completing the job leaves the tracker and marks it done (%s)" % str(st2))
	check(journal.visible and journal.outcome.visible and journal.outcome.text != "" and journal.steps.get_child_count() == 1 and "✓" in journal.steps.get_child(0).text and not journal.track_button.visible, "Real Quests: journal shows the finished job live")
	_key(KEY_ESCAPE)
	await process_frame
	check(not journal.visible, "Real Quests: Esc closes the journal")
	# a story job from a person (giver 'npc') reads as a person, not raw 'npc'
	QuestLog.defs()
	QuestLog._defs["_t_npc"] = {"id": "_t_npc", "title": "Story Job", "giver": "npc", "summary": "s", "steps": [{"type": "kill", "target": "rust_hound", "count": 1, "text": "Help out"}], "reward": {"items": [], "caps": 0}, "complete_text": "Done"}
	QuestLog._order.append("_t_npc")
	rq.active["_t_npc"] = {"step": 0, "progress": 0}
	journal.selected = "_t_npc"
	journal.visible = true
	journal.refresh()
	check(QuestLog.status("_t_npc").state == "active" and QuestLog.giver_line("_t_npc") == "FROM A KEEPER" and journal.giver.text == "FROM A KEEPER" and "npc" not in journal.giver.text.to_lower(), "Journal: giver 'npc' shows as '%s'" % journal.giver.text)
	rq.active.erase("_t_npc")
	QuestLog._defs.erase("_t_npc")
	QuestLog._order.erase("_t_npc")
	journal.visible = false
	journal.selected = ""
	real_gs.queue_free()
	await frames(2)
	inv.clear()

	# death screen and respawn
	check(not main.has_node("Loading"), "Loading overlay has faded away")
	vitals.damage(1000.0)
	await seconds(DeathScreen.DELAY + 0.3)
	check(death.visible and death.title.text == "FALLEN" and DeathScreen.FALLEN_LINES.has(death.message.text), "Death screen on died: '%s' / '%s'" % [death.title.text, death.message.text])
	_key(KEY_P)
	await process_frame
	check(not paused and not pause.visible, "No pause over the death screen")
	death.respawn_button.pressed.emit()
	await frames(5)
	var fresh := current_scene
	check(not vitals.dead and vitals.health > 0.0 and fresh != null and fresh != main and fresh.has_node("HUD") and not is_instance_valid(main), "Respawn: alive (hp %.0f), scene reloaded" % vitals.health)
	fresh.queue_free()
	await frames(30)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
