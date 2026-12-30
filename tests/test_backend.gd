extends SceneTree
## Backend tests: save/load round trip, refused saves, settings, survival, respawn, kills,
## stable loot uids, data validation.
##   godot --headless --path . --script res://tests/test_backend.gd

var failures := 0
var gs: Node
var run_id := ""
var TEST_SAVES := ""
var TEST_SETTINGS := ""
var TEST_DATA := ""

func _initialize() -> void:
	run_id = "p%d_t%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	TEST_SAVES = "user://test_saves_" + run_id
	TEST_SETTINGS = "user://test_settings_" + run_id + ".cfg"
	TEST_DATA = "user://test_data_" + run_id
	call_deferred("_run")
	create_timer(90.0).timeout.connect(func():
		push_error("Backend tests timed out")
		_cleanup()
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

func _wipe(dir: String) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	DirAccess.remove_absolute(dir)

func _cleanup() -> void:
	if TEST_SAVES != "":
		_wipe(TEST_SAVES)
	if TEST_DATA != "":
		_wipe(TEST_DATA)
	if TEST_SETTINGS != "":
		DirAccess.remove_absolute(TEST_SETTINGS)

func _finalize() -> void:
	_cleanup()

const FAKE_ENEMY := """extends Node3D
signal died(enemy)
var spawn_uid := ""
func _ready():
	add_to_group("enemy")
func kill():
	died.emit(self)
"""
const FAKE_KIND := """extends Node3D
signal died(enemy)
var spawn_uid := ""
var enemy_id := ""
func kill():
	died.emit(self)
"""
const FAKE_ENEMY_NO_ARG := """extends Node3D
signal died
var spawn_uid := ""
func kill():
	died.emit()
"""

func _fake_enemy(parent: Node, uid: String, src := FAKE_ENEMY) -> Node:
	var s := GDScript.new()
	s.source_code = src
	s.reload()
	var e: Node3D = s.new()
	e.spawn_uid = uid
	parent.add_child(e)
	return e

func _pickup(main: Node, uid: String) -> Node:
	for p in main.get_tree().get_nodes_in_group("pickup"):
		if p.get_meta("loot_uid", "") == uid and not p.is_queued_for_deletion():
			return p
	return null

func _run() -> void:
	gs = root.get_node("GameState")
	_wipe(TEST_SAVES)
	gs.save_dir = TEST_SAVES
	gs.settings_path = TEST_SETTINGS
	check(not gs.autosave_enabled and not gs.continue_on_start, "GameState: no autosave or auto-continue under a test script")
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	var inv := root.get_node("Inventory")
	var vitals := root.get_node("Vitals")
	var player := main.get_node("Player") as CharacterBody3D
	var terrain := main.get_node("Terrain") as Terrain3D
	var hands := player.get_node("Interactor")

	# --- stable loot uids (herb nodes and dropped items are pickups but not loot) ---
	var placed: Dictionary = Loot.placed.duplicate(true)
	var loot := get_nodes_in_group("pickup").filter(func(p): return p.has_meta("loot_uid"))
	var uid_ok := loot.all(func(p): return placed.has(p.get_meta("loot_uid")) and p.get_meta("loot_uid") == Loot.uid(p.item_id, int(p.get_meta("loot_uid").get_slice("#", 1))))
	check(gs.world == main and loot.size() >= 60 and uid_ok, "Loot uids: %d loot pickups, each '<item id>#<k>', world attached" % loot.size())

	# --- build a game state worth saving ---
	inv.clear()
	inv.add("rusty_machete")
	inv.add("tire_tread_vest")
	inv.add("box_of_screws", 5)
	inv.equip(inv.slots.find_custom(func(s): return s.get("id") == "rusty_machete"))
	inv.equip(inv.slots.find_custom(func(s): return s.get("id") == "tire_tread_vest"))
	# loot: take two copies whole, one stack in part
	var uids: Array = placed.keys()
	uids.sort()
	var whole: Array = []
	var partial := ""
	for u in uids:
		var p := _pickup(main, u)
		if p == null:
			continue
		if partial == "" and p.count > 1:
			partial = u
		elif whole.size() < 2 and p.count == 1 and Game.items().get_item(p.item_id).weight < 3.0:
			whole.append(u)
	for u in whole:
		await hands.take(_pickup(main, u))
	var part := _pickup(main, partial)
	part.count -= 1
	var partial_left: int = part.count
	await frames(2)
	check(whole.all(func(u): return u in gs.taken) and not partial in gs.taken, "Taken loot recorded: %s (partial %s left %d)" % [whole, partial, partial_left])
	# kills, duck typed
	var a := _fake_enemy(main, "raider#1")
	var z := _fake_enemy(main, "beast#7", FAKE_ENEMY_NO_ARG)
	a.kill()
	z.kill()
	check(Array(gs.killed) == ["raider#1", "beast#7"], "Kills recorded from died(enemy) and died(): %s" % str(gs.killed))
	# a dropped item lies in the world
	inv.add("duct_tape_roll", 2)
	var dropped: Node3D = hands.drop(inv.slots.find_custom(func(s): return s.get("id") == "duct_tape_roll"))
	await frames(2)
	var drop_at := dropped.global_position
	# where the player stands and looks
	var spot := Vector3(10.0, 0.0, 12.0)
	spot.y = terrain.data.get_height(spot)
	player.global_position = spot
	player.velocity = Vector3.ZERO
	player.get_node("CameraRig").yaw = 1.2
	await frames(10)
	var saved_pos := player.global_position
	vitals.health = 55.0
	vitals.water = 40.0
	vitals.food = 33.0
	vitals.radiation = 12.0
	var want_pack: Array = inv.slots.duplicate(true)
	var want_equipped: Dictionary = inv.equipped.duplicate()
	var saved_slot := [""]
	gs.saved.connect(func(s): saved_slot[0] = s, CONNECT_ONE_SHOT)
	var ok: bool = gs.save_game("t1")
	var path: String = gs.save_path("t1")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	check(ok and saved_slot[0] == "t1" and parsed is Dictionary and parsed.version == gs.SAVE_VERSION and not FileAccess.file_exists(path + ".tmp"), "Save: %s written atomically (no temp left), version %d" % [path, int(parsed.version) if parsed is Dictionary else -1])

	# --- change everything ---
	inv.clear()
	inv.add("rebar_cudgel")
	inv.equip(0)
	vitals.reset()
	await hands.take(_pickup(main, uids[uids.size() - 1]) if _pickup(main, uids[uids.size() - 1]) else _pickup(main, uids[0]))
	_fake_enemy(main, "ghoul#2").kill()
	player.global_position = Vector3(-20, 5, -20)
	player.get_node("CameraRig").yaw = -2.0
	await frames(2)
	var taken_after_save: Array = gs.taken.filter(func(u): return not u in whole)

	# --- load: the world is rebuilt as saved ---
	var got := [""]
	gs.loaded.connect(func(s): got[0] = s, CONNECT_ONE_SHOT)
	var load_ok: bool = gs.load_game("t1")
	for i in 600:
		if got[0] != "":
			break
		await process_frame
	await frames(5)
	main = current_scene as Node3D
	player = main.get_node("Player") as CharacterBody3D
	var pack_same := true
	for i in want_pack.size():
		if inv.slots[i] != want_pack[i]:
			pack_same = false
	check(load_ok and got[0] == "t1" and pack_same and inv.equipped == want_equipped, "Load: pack (%d stacks) and equipment %s restored" % [want_pack.filter(func(s): return not s.is_empty()).size(), str(inv.equipped)])
	check(absf(vitals.health - 55.0) < 0.5 and absf(vitals.water - 40.0) < 0.5 and absf(vitals.food - 33.0) < 0.5 and absf(vitals.radiation - 12.0) < 0.5 and not vitals.dead, "Load: vitals restored (health %.1f water %.1f food %.1f rad %.1f)" % [vitals.health, vitals.water, vitals.food, vitals.radiation])
	var yaw: float = player.get_node("CameraRig").yaw
	check(player.global_position.distance_to(saved_pos) < 0.3 and is_equal_approx(yaw, 1.2), "Load: player back at (%.1f, %.1f, %.1f), %.2f m off, yaw %.2f" % [player.global_position.x, player.global_position.y, player.global_position.z, player.global_position.distance_to(saved_pos), yaw])
	var gone := whole.all(func(u): return _pickup(main, u) == null)
	var back := taken_after_save.all(func(u): return _pickup(main, u) != null)
	var part_now := _pickup(main, partial)
	var same_places := true
	for p in get_nodes_in_group("pickup"):
		var u: String = p.get_meta("loot_uid", "")
		if u != "" and (p.global_position.distance_to(placed[u].position) > 0.001 or p.item_id != placed[u].id):
			same_places = false
	check(gone and back and taken_after_save.size() > 0 and part_now != null and part_now.count == partial_left and same_places and gs.taken.size() == 2, "Load: taken loot stays gone, loot taken after the save is back, partial stack has %s, every uid in the same place" % (str(part_now.count) if part_now else "none"))
	check(Array(gs.killed) == ["raider#1", "beast#7"], "Load: kills restored %s" % str(gs.killed))
	var tape: Array = get_nodes_in_group("pickup").filter(func(p): return p.item_id == "duct_tape_roll" and not p.has_meta("loot_uid"))
	check(tape.size() == 1 and tape[0].count == 2 and tape[0].global_position.distance_to(drop_at) < 0.01, "Load: the dropped duct tape lies where it was")

	# --- refused saves never break the game ---
	var before: Array = inv.slots.duplicate(true)
	var fails := []
	var on_fail := func(slot, reason): fails.append([slot, reason])
	gs.load_failed.connect(on_fail)
	var good := FileAccess.get_file_as_string(path)
	var cases := {
		"garbage": "{ this is not json",
		"truncated": good.left(good.length() / 2),
		"newer": JSON.stringify({"format": "wasteland-save", "version": 99}),
		"older": good.replace("\"version\": %d" % gs.SAVE_VERSION, "\"version\": 0"),
		"badtypes": good.replace("\"pack\": [", "\"pack\": \"lots\", \"was\": ["),
		"foreign": JSON.stringify([1, 2, 3]),
	}
	var refused := 0
	for slot in cases:
		var f := FileAccess.open(gs.save_path(slot), FileAccess.WRITE)
		f.store_string(cases[slot])
		f.close()
		if not gs.load_game(slot) and FileAccess.file_exists(TEST_SAVES + "/%s.broken.json" % slot) and not gs.has_save(slot):
			refused += 1
	await frames(2)
	check(refused == cases.size() and fails.size() == cases.size() and current_scene == main and inv.slots == before, "Bad saves refused (%d/%d: %s), moved aside, game untouched" % [refused, cases.size(), ", ".join(fails.map(func(x): return "%s: %s" % [x[0], x[1].left(32)]))])
	check(not gs.load_game("nothing_here") and not gs.load_game("../escape"), "Missing slot and a path-like slot name are refused")
	gs.load_failed.disconnect(on_fail)

	# --- settings persist across a restart ---
	var real_settings: String = gs.settings_path
	DirAccess.remove_absolute(TEST_SETTINGS)
	gs.settings_path = TEST_SETTINGS
	var changed := [0]
	gs.settings_changed.connect(func(): changed[0] += 1)
	gs.set_setting("music", 0.25)
	gs.set_setting("mouse_sensitivity", 1.7)
	gs.set_setting("fov", 500)
	var cam := player.get_node("CameraRig/SpringArm3D/Camera3D") as Camera3D
	var again: Node = load("res://scripts/backend/game_state.gd").new()
	again.settings_path = TEST_SETTINGS
	again.name = "GameState2"
	root.add_child(again)
	check(changed[0] == 3 and again.settings.music == 0.25 and again.settings.mouse_sensitivity == 1.7 and again.settings.fov == 110.0 and again.settings.master == 1.0 and is_equal_approx(cam.fov, 110.0), "Settings persist across a restart: music %.2f, sensitivity %.1f, fov %.0f (clamped), camera fov %.0f" % [again.settings.music, again.settings.mouse_sensitivity, again.settings.fov, cam.fov])
	again.queue_free()
	gs.set_setting("fov", 50)
	gs.settings_path = real_settings
	DirAccess.remove_absolute(TEST_SETTINGS)

	# --- survival over 10 simulated minutes, by survival.json ---
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/survival.json"))
	var surv = gs.survival
	check(surv.cfg == cfg, "Survival uses data/survival.json")
	vitals.reset()
	vitals.health = 20.0
	vitals.water = 100.0
	vitals.food = 100.0
	vitals.radiation = 0.0
	for i in 600 * 60:
		surv.step(vitals, 1.0 / 60.0)
	var want_water: float = 100.0 - cfg.water.drain_per_min * 10.0
	var want_food: float = 100.0 - cfg.food.drain_per_min * 10.0
	var want_health := minf(100.0, 20.0 + cfg.health.regen_per_sec * 600.0)
	check(absf(vitals.water - want_water) < 0.01 and absf(vitals.food - want_food) < 0.01 and absf(vitals.health - want_health) < 0.01, "Survival 10 min: water %.2f (want %.2f), food %.2f (want %.2f), health %.2f (want %.2f, regen)" % [vitals.water, want_water, vitals.food, want_food, vitals.health, want_health])
	vitals.health = 100.0
	vitals.water = 0.0
	vitals.food = 100.0
	for i in 600:
		surv.step(vitals, 1.0 / 60.0)
	var thirst: float = 100.0 - vitals.health
	check(absf(thirst - cfg.water.empty_damage_per_sec * 10.0) < 0.01, "Survival: empty water hurts %.2f in 10 s (want %.2f)" % [thirst, cfg.water.empty_damage_per_sec * 10.0])
	vitals.health = 100.0
	vitals.water = 100.0
	vitals.radiation = 80.0
	for i in 600:
		surv.step(vitals, 1.0 / 60.0)
	var above: float = cfg.radiation.hurt_above
	var want_rad: float = cfg.radiation.damage_per_sec * ((80.0 - cfg.radiation.decay_per_min / 12.0) - above) / (100.0 - above) * 10.0
	check(absf((100.0 - vitals.health) - want_rad) < 0.02, "Survival: radiation 80 hurts %.2f in 10 s (want %.2f), below %.0f it does not" % [100.0 - vitals.health, want_rad, above])
	var died := [false]
	vitals.died.connect(func(): died[0] = true, CONNECT_ONE_SHOT)
	vitals.health = 1.0
	vitals.radiation = 0.0
	vitals.water = 0.0
	vitals.food = 0.0
	for i in 600:
		surv.step(vitals, 1.0 / 60.0)
	check(vitals.dead and died[0] and vitals.health == 0.0, "Survival: starving to death sets dead and emits died")

	# --- respawn ---
	player.global_position = Vector3(30, 4, -25)
	await frames(2)
	gs.respawn()
	await frames(20)
	check(not vitals.dead and absf(vitals.health - float(cfg.respawn.health)) < 0.1 and absf(vitals.water - float(cfg.respawn.water)) < 0.1 and Vector2(player.global_position.x - gs.start_position.x, player.global_position.z - gs.start_position.z).length() < 0.2 and player.is_on_floor() and Vector2(gs.start_position.x, gs.start_position.z).length() < 3.0, "Respawn: health %.0f water %.0f, dead=%s, at the start %s (%.2f m from it)" % [vitals.health, vitals.water, vitals.dead, gs.start_position, player.global_position.distance_to(gs.start_position)])
	check(not gs.save_game("x/y") and not gs.save_game(""), "Bad slot names are refused")
	vitals.damage(1000.0)
	check(not gs.save_game("dead"), "No saving while dead")
	gs.respawn()

	# --- data validation ---
	var errors: Array[String] = DataValidator.validate_dir("res://data")
	check(errors.is_empty(), "validate_data: repo data valid (%d errors%s)" % [errors.size(), (": " + errors[0]) if errors.size() > 0 else ""])
	_wipe(TEST_DATA)
	DirAccess.make_dir_recursive_absolute(TEST_DATA)
	var broken := {}
	for f in DataValidator.FILES:
		broken[f] = JSON.parse_string(FileAccess.get_file_as_string("res://data/%s.json" % f))
	# story files the validator also reads (not in FILES): copy them beside the temp data
	for extra in ["notes_story", "bestiary"]:
		var src_path := "res://data/%s.json" % extra
		if FileAccess.file_exists(src_path):
			var xf := FileAccess.open(TEST_DATA + "/%s.json" % extra, FileAccess.WRITE)
			xf.store_string(FileAccess.get_file_as_string(src_path))
			xf.close()
	broken.items.append(broken.items[0].duplicate(true))  # duplicate id
	broken.items[1].weight = -3  # out of range
	broken.enemies[0].loot[0].id = "no_such_item"  # loot that does not exist
	broken.enemies[1].erase("windup")  # missing key
	broken.sounds.erase("gust")  # an event the game plays
	broken.barks[broken.barks.keys()[0]].alert = []  # empty list
	broken.ui_text.loading_tips = "tips"  # wrong type
	broken.survival.water.drain_per_min = 50  # empties in 2 minutes
	broken.items[broken.items.find_custom(func(it): return it.get("readable", false))].text = "Too short."  # note text 80-520
	broken.elites[0].effect = "sparkles"  # unknown effect
	var factions: Array = broken.enemy_names.keys()
	broken.enemy_names[factions[1]].append(broken.enemy_names[factions[0]][0])  # a name in two factions
	broken.landmarks.ruins.erase("Ruin19")  # every ruin needs a name
	broken.landmarks.sites[1].ruins.append(broken.landmarks.sites[0].ruins[0])  # one ruin, two sites
	broken.quests[0].steps[0].target = "space_wolf"  # kill an enemy that does not exist
	broken.quests[1].steps[0] = {"type": "visit", "target": "Moon Base", "count": 1, "text": "Go"}  # no such site
	broken.recipes[0].inputs[0].id = "unobtainium"  # input item does not exist
	broken.movesets.erase("rusty_machete")  # a weapon without a moveset
	broken.movesets.rebar_cudgel.heavy.windup = 0.1  # heavy faster than light
	broken.enemy_barks.erase("rust_hound")  # an enemy with no barks
	for f in broken:
		var fa := FileAccess.open(TEST_DATA + "/%s.json" % f, FileAccess.WRITE)
		fa.store_string(JSON.stringify(broken[f]))
		fa.close()
	var bad: Array[String] = DataValidator.validate_dir(TEST_DATA)
	var expect := ["duplicate id", "'weight'", "unknown item 'no_such_item'", "'windup' must be a number", "missing event 'gust'", "'alert' must be a non-empty", "'loading_tips' must be", "'drain_per_min' = 50", "'text' is 10 characters", "'effect' = sparkles", "is in both", "missing Ruin19", "is already in", "unknown enemy 'space_wolf'", "unknown landmarks site 'Moon Base'", "unknown item 'unobtainium'", "'rusty_machete' has no moveset", "heavy windup is shorter", "no barks for enemy 'rust_hound'"]
	var missing := expect.filter(func(x): return not bad.any(func(e): return x in e))
	check(missing.is_empty() and bad.size() == expect.size(), "validate_data: broken sample fails with %d errors (missed: %s)" % [bad.size(), str(missing)])
	_wipe(TEST_DATA)

	# --- story quest validation: giver "npc", read targets (notes_story ids / talk_ flags), kill targets ---
	DirAccess.make_dir_recursive_absolute(TEST_DATA)
	var story_data := {}
	for f in DataValidator.FILES:
		story_data[f] = JSON.parse_string(FileAccess.get_file_as_string("res://data/%s.json" % f))
	var bfa := FileAccess.open(TEST_DATA + "/bestiary.json", FileAccess.WRITE)
	bfa.store_string(FileAccess.get_file_as_string("res://data/bestiary.json"))
	bfa.close()
	# keep only non-npc quests as the base, so the repo's own story note ids do not need
	# to resolve here; the test quest supplies the note id it checks
	story_data.quests = story_data.quests.filter(func(q): return q is Dictionary and q.get("giver") != "npc")
	var npc_quest := {
		"id": "q_main_test", "title": "Test Story Quest", "giver": "npc", "start_note": null,
		"summary": "A test.", "complete_text": "Done.",
		"steps": [
			{"type": "read", "target": "note_story_test", "count": 1, "text": "Read the story note"},
			{"type": "read", "target": "talk_odessa_dead_air", "count": 1, "text": "Hear Odessa out"},
		],
		"reward": {"items": [], "caps": 40},
	}
	story_data.quests.append(npc_quest)
	var story_notes: Array = []
	var repo_notes: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/notes_story.json"))
	if repo_notes is Array:
		story_notes = repo_notes.duplicate(true)
	story_notes.append({"id": "note_story_test", "title": "Story Note", "site": "Passenger Platform", "text": "A note."})
	var write_story := func(notes: Variant):
		for f in story_data:
			var sfa := FileAccess.open(TEST_DATA + "/%s.json" % f, FileAccess.WRITE)
			sfa.store_string(JSON.stringify(story_data[f]))
			sfa.close()
		var np := TEST_DATA + "/notes_story.json"
		if notes == null:
			if FileAccess.file_exists(np):
				DirAccess.remove_absolute(np)
		else:
			var nf := FileAccess.open(np, FileAccess.WRITE)
			nf.store_string(JSON.stringify(notes))
			nf.close()
	write_story.call(story_notes)
	var story_ok: Array[String] = DataValidator.validate_dir(TEST_DATA)
	check(story_ok.is_empty(), "validate_data: story quest with giver npc, notes_story id and talk_ flag passes (%d errors%s)" % [story_ok.size(), (": " + story_ok[0]) if story_ok.size() > 0 else ""])
	var best_quest := {
		"id": "q_side_bestiary_test", "title": "Bestiary Kill Test", "giver": "radio", "start_note": null,
		"summary": "A test.", "complete_text": "Done.",
		"steps": [{"type": "kill", "target": "bell_warden", "count": 1, "text": "Defeat The Unstruck Bell"}],
		"reward": {"items": [], "caps": 40},
	}
	var quests_before: Array = story_data.quests.duplicate(true)
	story_data.quests.append(best_quest)
	write_story.call(story_notes)
	var bestiary_ok: Array[String] = DataValidator.validate_dir(TEST_DATA)
	check(bestiary_ok.is_empty(), "validate_data: kill target declared in bestiary.json (bell_warden) accepted (%d errors%s)" % [bestiary_ok.size(), (": " + bestiary_ok[0]) if bestiary_ok.size() > 0 else ""])
	story_data.quests = quests_before
	write_story.call(null)
	var no_notes: Array[String] = DataValidator.validate_dir(TEST_DATA)
	check(no_notes.size() == 1 and "note_story_test" in no_notes[0], "validate_data: read step needs a notes_story id or talk_ flag when notes_story.json is missing (%s)" % str(no_notes))
	write_story.call(story_notes)
	var bad_quest := npc_quest.duplicate(true)
	bad_quest.id = "q_main_bad"
	bad_quest.title = "Bad Story Quest"
	bad_quest.start_note = "note_story_test"
	bad_quest.steps = [
		{"type": "read", "target": "talk_BadCase", "count": 1, "text": "Bad flag"},
		{"type": "read", "target": "note_missing", "count": 1, "text": "Missing note"},
		{"type": "kill", "target": "space_wolf", "count": 1, "text": "Kill a thing that does not exist"},
	]
	var want_story := ["start_note null", "'talk_BadCase'", "'note_missing'", "unknown enemy 'space_wolf'"]
	if not story_data.enemies.any(func(e): return e is Dictionary and e.get("id") == "yardmaster"):
		bad_quest.steps.append({"type": "kill", "target": "yardmaster", "count": 1, "text": "Kill a yardmaster that is not in enemies.json"})
		want_story.append("unknown enemy 'yardmaster'")
	story_data.quests = story_data.quests.slice(0, story_data.quests.size() - 1) + [npc_quest, bad_quest]
	write_story.call(story_notes)
	var bad_story: Array[String] = DataValidator.validate_dir(TEST_DATA)
	var missed_story := want_story.filter(func(x): return not bad_story.any(func(e): return x in e))
	check(missed_story.is_empty() and bad_story.size() == want_story.size(), "validate_data: bad story read targets, npc start_note and unknown kill target rejected (%d errors, missed: %s)" % [bad_story.size(), str(missed_story)])
	_wipe(TEST_DATA)

	await _quest_tests(main)
	main = current_scene as Node3D
	_crafting_tests()

	# --- start-up continue: the save is read before the world exists, the world builds from it ---
	main.queue_free()
	await frames(3)
	var t1 := FileAccess.get_file_as_string(TEST_SAVES + "/t1.json")
	var fa := FileAccess.open(TEST_SAVES + "/boot.json", FileAccess.WRITE)
	fa.store_string(t1)
	fa.close()
	var boot_ok: bool = gs.load_game("boot") and gs.world == null
	var booted := [""]
	gs.loaded.connect(func(s): booted[0] = s, CONNECT_ONE_SHOT)
	main = load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(10)
	player = main.get_node("Player") as CharacterBody3D
	check(boot_ok and booted[0] == "boot" and player.global_position.distance_to(saved_pos) < 0.3 and whole.all(func(u): return _pickup(main, u) == null) and inv.equipped == want_equipped, "Start-up continue: world built from the save, player at the saved spot, taken loot absent")

	_wipe(TEST_SAVES)
	inv.clear()
	vitals.reset()
	main.queue_free()
	await frames(3)
	_cleanup()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)

var _kills := 0

func _kill(main: Node, kind: String, n := 1) -> void:
	for i in n:
		_kills += 1
		var e := _fake_enemy(main, "%s#q%d" % [kind, _kills], FAKE_KIND)
		e.enemy_id = kind
		e.kill()
		e.queue_free()

func _stand_at_ruin(main: Node, ruin: String) -> void:
	var body := main.get_node("Ruins/" + ruin) as Node3D
	var half: Vector3 = (body.get_node("CollisionShape3D").shape as BoxShape3D).size * 0.5
	var terrain := main.get_node("Terrain") as Terrain3D
	var at := body.global_position + body.global_basis.z * (half.z + 2.0)
	at.y = terrain.data.get_height(at) + 0.05
	var player := main.get_node("Player") as CharacterBody3D
	player.global_position = at
	player.velocity = Vector3.ZERO

func _wait_loaded(slot: String) -> bool:
	var got := [""]
	var cb := func(s): got[0] = s
	gs.loaded.connect(cb)
	for i in 600:
		if got[0] == slot:
			break
		await process_frame
	gs.loaded.disconnect(cb)
	await frames(5)
	return got[0] == slot

func _quest_tests(main: Node) -> void:
	var inv := root.get_node("Inventory")
	var q = gs.quests
	gs.reset_progress()
	inv.clear()
	var started: Array = []
	var finished: Array = []
	var updates := [0]
	gs.quest_started.connect(func(id): started.append(id))
	gs.quest_done.connect(func(id): finished.append(id))
	gs.quest_updated.connect(func(_id): updates[0] += 1)
	var radio: Array = q.radio_quests()
	# radio: one at a time
	q.radio_t = 0.0
	q.tick(Quests.RADIO_FIRST - 1.0)
	var none_yet: bool = q.active.is_empty()
	q.tick(1.5)
	var first: bool = q.active.keys() == [radio[0]]
	q.tick(Quests.RADIO_EVERY)
	check(none_yet and first and q.active.has(radio[1]) and q.active.size() == 2 and started == [radio[0], radio[1]], "Quests: radio quests come one at a time (%s, then %s)" % [radio[0], radio[1]])
	# kill: q_hound_cull, 6 rust hounds; other kinds do not count
	_kill(main, "rust_hound", 5)
	_kill(main, "cinder_ghoul", 2)
	var mid: int = q.active.q_hound_cull.progress
	_kill(main, "rust_hound")
	check(mid == 5 and "q_hound_cull" in finished and "q_hound_cull" in q.done and gs.caps == 60 and inv.count_of("scrap_knife") == 1 and inv.count_of("charred_radroach_jerky") == 2, "Kill quest: 5/6 then done, reward in the pack, caps %d" % gs.caps)
	# note start + visit + read
	gs.read_note("note_old_town_sign")
	var note_started: bool = q.active.has("q_ticket_yard_tour")
	_stand_at_ruin(main, q.sites["Depot Ticket Yard"][0])
	await frames(45)
	var visited: bool = q.active.has("q_ticket_yard_tour") and q.active.q_ticket_yard_tour.step == 1
	gs.read_note("note_childs_drawing_caption")
	check(note_started and visited and "q_ticket_yard_tour" in q.done, "Note quest: started by reading its note, visit step done at the site, read step done")
	# a note read before its step counts when the step comes up
	gs.read_note("note_map_fragment_hint")
	gs.read_note("note_merchants_price_list")
	_stand_at_ruin(main, q.sites["Dispatch Quarter"][0])
	await frames(45)
	var skipped: int = q.active.get("q_dispatch_errands", {}).get("step", -1)
	gs.read_note("note_raider_gate_rules")
	check(skipped == 2 and "q_dispatch_errands" in q.done, "Read earlier counts: visit done, the already-read note step passed at once (step %d), last note finishes it" % skipped)
	# collect, from pack changes
	gs.read_note("note_depot_closure_memo")
	inv.add("rubber_tire_strip", 4)
	var collect_mid: int = q.active.q_tires_for_the_wall.progress
	inv.add("rubber_tire_strip", 1)
	check(collect_mid == 4 and "q_tires_for_the_wall" in q.done and inv.count_of("tire_tread_vest") >= 1, "Collect quest: 4/5 from the pack, done at 5, reward vest")
	# a reward that does not fit lands at the player's feet
	gs.read_note("note_raider_toll_tally")
	var items: Array = Game.items().all_items()
	items.sort_custom(func(a, b): return a.weight > b.weight)
	for it in items:
		if it.weight > 0.0:
			inv.add(it.id, 100)
	var no_room: bool = inv.room_for("kevlar_rag_coat") == 0
	_kill(main, "scrap_slinger", 4)
	await frames(2)
	var coat_on_ground := get_nodes_in_group("pickup").any(func(p): return p.item_id == "kevlar_rag_coat" and not p.has_meta("loot_uid") and p.global_position.distance_to(main.get_node("Player").global_position) < 2.0)
	check(no_room and "q_slinger_silence" in q.done and coat_on_ground, "Full pack: the quest reward is laid at the player's feet")
	# saved and loaded mid-quest
	inv.clear()
	gs.read_note("note_foremans_safety_notice")
	_kill(main, "cinder_ghoul", 3)
	var caps_saved: int = gs.caps
	var done_saved: Array = q.done.duplicate()
	var read_saved: Array = q.read_notes.duplicate()
	var ok: bool = gs.save_game("q1")
	_kill(main, "cinder_ghoul", 2)
	gs.caps += 500
	gs.read_note("note_last_train_out")
	var loaded: bool = gs.load_game("q1") and await _wait_loaded("q1")
	q = gs.quests
	check(ok and loaded and q.active.q_ghouls_on_the_line.progress == 3 and q.done == done_saved and q.read_notes == read_saved and gs.caps == caps_saved and not q.active.has("q_last_train_vigil"), "Quests saved: progress 3/8, %d done, %d notes read, %d caps restored" % [q.done.size(), q.read_notes.size(), gs.caps])
	# a version-1 save (before quests) still loads
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(gs.save_path("q1")))
	d.erase("quests")
	d.erase("caps")
	d.version = 1
	gs.write_json_atomic(gs.save_path("v1"), d)
	var v1: bool = gs.load_game("v1") and await _wait_loaded("v1")
	check(v1 and gs.quests.active.is_empty() and gs.quests.done.is_empty() and gs.caps == 0, "A version-1 save migrates: loads with an empty quest log")

func _crafting_tests() -> void:
	var inv := root.get_node("Inventory")
	var c = gs.crafting
	gs.reset_progress()
	inv.clear()
	var hands: Array = c.recipes_for("hands")
	var bench: Array = c.recipes_for("workbench")
	var fire: Array = c.recipes_for("campfire")
	var all: Array = JSON.parse_string(FileAccess.get_file_as_string("res://data/recipes.json"))
	var n_hands := all.filter(func(r): return r.station == "hands").size()
	check(hands.all(func(r): return r.station == "hands") and hands.size() == n_hands and bench.size() == n_hands + all.filter(func(r): return r.station == "workbench").size() and fire.all(func(r): return r.station in ["hands", "campfire"]), "Crafting: recipes_for hands %d, workbench %d, campfire %d" % [hands.size(), bench.size(), fire.size()])
	var made := [""]
	c.crafted.connect(func(id): made[0] = id)
	inv.add("twisted_scrap_metal", 1)
	inv.add("scavenger_cloth_bundle", 1)
	var why: String = c.why_not("r_rebar_cudgel", "hands")
	var by_hand: bool = c.craft("r_rebar_cudgel", "hands")
	var ok: bool = c.craft("r_rebar_cudgel", "workbench")
	check(why == "Needs a workbench" and not by_hand, "Crafting: a workbench recipe is refused by hand (%s)" % why)
	check(ok and made[0] == "r_rebar_cudgel" and inv.count_of("rebar_cudgel") == 1 and inv.count_of("twisted_scrap_metal") == 0 and inv.count_of("scavenger_cloth_bundle") == 0, "Crafting: rebar cudgel at the workbench, inputs used up")
	var before: Array = inv.slots.duplicate(true)
	check(not c.craft("r_rebar_cudgel", "workbench") and inv.slots == before and c.why_not("r_rebar_cudgel", "workbench").begins_with("Needs 1"), "Crafting: missing inputs, nothing changes (%s)" % c.why_not("r_rebar_cudgel", "workbench"))
	# found_note unlocks: one recipe per note read, in file order
	var notes := Game.items().all_items().filter(func(it): return it.get("readable", false)).map(func(it): return it.id)
	var rank: int = all.filter(func(r): return r.unlock == "found_note").map(func(r): return r.id).find("r_mix_expired_iodine_tablets")
	inv.clear()
	for i in c.get_recipe("r_mix_expired_iodine_tablets").inputs:
		inv.add(i.id, int(i.count))
	for k in rank:
		gs.read_note(notes[k])
	var locked: bool = c.why_not("r_mix_expired_iodine_tablets") == "Not learned yet"
	gs.read_note(notes[rank])
	check(locked and c.craft("r_mix_expired_iodine_tablets") and inv.count_of("expired_iodine_tablets") == 3, "Crafting: iodine (by hand) learned with note %d, makes 3" % (rank + 1))
	gs.quests.done.clear()
	var quest_locked: bool = not c.is_unlocked("r_forge_radiator_axe")
	gs.quests.done.append("q_hound_cull")
	check(quest_locked and c.is_unlocked("r_forge_radiator_axe"), "Crafting: the first quest recipe is learned with the first quest done (locked before: %s, done %s)" % [quest_locked, gs.quests.done])
	# weight: an output heavier than its inputs is refused when it would not be carried
	var heavy: Dictionary = {}
	for r in bench:
		if r.unlock != "start":
			continue
		var delta: float = Game.items().get_item(r.output).weight * r.output_count
		for i in r.inputs:
			delta -= Game.items().get_item(i.id).weight * i.count
		if delta > 0.3:
			heavy = r
			break
	inv.clear()
	for i in heavy.inputs:
		inv.add(i.id, int(i.count))
	var skip: Array = heavy.inputs.map(func(i): return i.id) + [heavy.output]
	var fillers := Game.items().all_items().filter(func(it): return it.weight > 0.0 and not it.id in skip)
	fillers.sort_custom(func(a, b): return a.weight > b.weight)
	for it in fillers:
		inv.add(it.id, 100)
	before = inv.slots.duplicate(true)
	check(not heavy.is_empty() and not c.craft(heavy.id, "workbench") and c.why_not(heavy.id, "workbench") == "Too heavy to carry" and inv.slots == before, "Crafting: %s refused at %.1f / %.0f kg, pack unchanged (%s, slots used %d)" % [heavy.get("id", "?"), inv.weight(), inv.MAX_WEIGHT, c.why_not(heavy.id, "workbench"), inv.slots.filter(func(s): return not s.is_empty()).size()])
	# slots: every slot full and the inputs free none
	inv.clear()
	inv.add("twisted_scrap_metal", 2)
	inv.add("scavenger_cloth_bundle", 2)
	inv.add("note_last_train_out", inv.SLOTS)
	before = inv.slots.duplicate(true)
	check(inv.slots.all(func(s): return not s.is_empty()) and not c.craft("r_rebar_cudgel", "workbench") and c.why_not("r_rebar_cudgel", "workbench") == "No room in the pack" and inv.slots == before, "Crafting: no free slot for the output, refused, pack unchanged")
	inv.clear()
	gs.reset_progress()
