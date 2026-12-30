extends SceneTree
## Scripted playthrough of the whole game, the way a player would drive it:
## title -> New Game -> walk, dodge, attack (and cast if the player exposes it) -> fight an
## enemy and die -> respawn -> loot -> pack -> journal -> map -> pause -> settings -> save to
## a slot -> quit to title -> Continue -> load a slot.
## Everything is driven with synthetic input events and fixed-delta frames (run with
## `--fixed-fps 60`), never wall-clock waits. A temp save_dir and temp options/settings paths
## are used, never the player's files.
##   godot --headless --path . --fixed-fps 60 --script res://tests/test_playthrough.gd

const TITLE_SCENE := "res://scenes/menus/title.tscn"
var TEST_SAVES := "user://test_playthrough_saves_%d" % OS.get_process_id()
var TEST_OPTIONS := "user://test_playthrough_options_%d.cfg" % OS.get_process_id()
var TEST_SETTINGS := "user://test_playthrough_settings_%d.cfg" % OS.get_process_id()
const OLD_WORDS := [
	"wasteland", "radiation", "radioactive", "mutant", "scavenger", "pre-war", "prewar",
	"apocalypse", "bunker", "ammo", "pistol", "rifle", "shotgun", "robot", "android",
	"cyber", "laser", "plasma", "neon", "radio",
]

class LogCapture:
	extends Logger
	var errors: Array[String] = []
	var warnings: Array[String] = []
	var messages: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		var text := "%s:%d (%s) [%s] %s (type %d)" % [file, line, function, code, rationale, error_type]
		errors.append(text)
		print("LOG_ERROR: " + text)

	func _log_warning(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, _script_backtraces: Array[ScriptBacktrace]) -> void:
		var text := "%s:%d (%s) [%s] %s" % [file, line, function, code, rationale]
		warnings.append(text)
		print("LOG_WARNING: " + text)

	func _log_message(message: String, error: bool) -> void:
		messages.append(message)
		if error:
			errors.append(message)
			print("LOG_MESSAGE_ERROR: " + message)

var failures := 0
var logger := LogCapture.new()
var gs: Node
var opts: GameOptions
var real_save_dir := ""
var real_settings_path := ""
var real_cfg_path := ""
var real_options := {}
var real_settings := {}
var real_autosave := true
var real_continue := true
var real_root_size := Vector2i.ZERO
var baseline_orphans := 0
var baseline_objects := 0
var world: Node3D
var title: TitleScreen
var player
var rig: Node3D
var combat: Node
var old_words_seen := {}
var can_capture := false
var shim_note_printed := false
var shim_captured := false

func _initialize() -> void:
	call_deferred("_run")
	create_timer(240.0).timeout.connect(func():
		push_error("Playthrough test timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func note_bug(message: String) -> void:
	print("BUG: " + message)

## Fixed-delta stepping: one physics tick and one idle frame per call (run with --fixed-fps 60).
func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
		await process_frame

func seconds(t: float) -> void:
	await frames(maxi(1, roundi(t * 60.0)))

func _key(code: Key, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = pressed
	e.echo = false
	Input.parse_input_event(e)
	Input.flush_buffered_events()

func tap_key(code: Key, hold_frames := 2) -> void:
	_key(code, true)
	await frames(hold_frames)
	_key(code, false)
	await frames(2)

func hold_key(code: Key, count: int) -> void:
	_key(code, true)
	await frames(count)
	_key(code, false)
	await frames(1)

func _mouse_button(pos: Vector2, button: MouseButton, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.position = pos
	e.global_position = pos
	e.button_index = button
	e.pressed = pressed
	Input.parse_input_event(e)
	Input.flush_buffered_events()

func mouse_move(pos: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = pos
	e.global_position = pos
	e.relative = Vector2.ZERO
	Input.parse_input_event(e)
	Input.flush_buffered_events()

func click_at(pos: Vector2, button := MOUSE_BUTTON_LEFT) -> void:
	mouse_move(pos)
	await frames(1)
	_mouse_button(pos, button, true)
	await frames(2)
	_mouse_button(pos, button, false)
	await frames(2)

func click_ctrl(ctrl: Control, button := MOUSE_BUTTON_LEFT) -> bool:
	if ctrl == null or not is_instance_valid(ctrl) or not ctrl.is_visible_in_tree():
		return false
	var rect := ctrl.get_global_rect()
	await click_at(rect.get_center(), button)
	return true

func capture_mouse() -> void:
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return
	if not can_capture and shim_captured:
		return
	shim_captured = true
	var center := Vector2(root.size) * 0.5
	_mouse_button(center, MOUSE_BUTTON_LEFT, true)
	await frames(2)
	_mouse_button(center, MOUSE_BUTTON_LEFT, false)
	await frames(2)

func _wipe(dir_path: String) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)

func _remove_file(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _wait_world(old_id := -1, max_frames := 4000) -> Node3D:
	for i in range(max_frames):
		await process_frame
		var cur := current_scene
		if cur != null and is_instance_valid(cur) and cur.get_instance_id() != old_id and cur.has_node("Player") and cur.has_node("HUD"):
			return cur as Node3D
	return null

## In headless runs DisplayServer cannot capture the mouse (mouse_mode always reads VISIBLE),
## so PlayerCombat.mouse_captured() can never be true. Use a thin subclass that overrides
## only that query; all the real PlayerCombat input, timing, hit and hitstop code still runs.
func _install_combat() -> void:
	combat = player.get_node_or_null("PlayerCombat")
	if can_capture or combat == null:
		return
	var old: Node = combat
	player.remove_child(old)
	old.queue_free()
	var sc := GDScript.new()
	sc.source_code = "extends \"res://scripts/combat/player_combat.gd\"\nvar sim_captured := false\nfunc mouse_captured() -> bool:\n\treturn sim_captured\nfunc _input(event: InputEvent) -> void:\n\tsuper._input(event)\n\tif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:\n\t\tsim_captured = true\n"
	sc.reload()
	var shim: Node = sc.new()
	shim.name = "PlayerCombat"
	player.add_child(shim)
	combat = shim
	if not shim_note_printed:
		shim_note_printed = true
		print("NOTE: headless display cannot capture the mouse; PlayerCombat uses a thin subclass overriding mouse_captured() only")

func _wait_scene(kind: Variant, old_id := -1, max_frames := 600) -> Node:
	for i in range(max_frames):
		await process_frame
		var cur := current_scene
		if cur != null and is_instance_valid(cur) and is_instance_of(cur, kind) and cur.get_instance_id() != old_id:
			return cur
	return null

func _wait_loading_gone(w: Node3D, max_frames := 600) -> bool:
	for i in range(max_frames):
		await process_frame
		if w == null or not is_instance_valid(w):
			return false
		if w.get_node_or_null("Loading") == null:
			return true
	return false

func _wait_focus(ctrl: Control, max_frames := 60) -> bool:
	for i in range(max_frames):
		await frames(1)
		if root.get_viewport().gui_get_focus_owner() == ctrl:
			return true
	return root.get_viewport().gui_get_focus_owner() == ctrl

func _all_text(n: Node, visible_only := true) -> String:
	if n is CanvasItem and visible_only and not (n as CanvasItem).is_visible_in_tree():
		return ""
	var out := ""
	if n is Label:
		out += (n as Label).text + "\n"
	elif n is Button:
		out += (n as Button).text + "\n"
	elif n is RichTextLabel:
		out += (n as RichTextLabel).text + "\n"
	elif n is LineEdit:
		out += (n as LineEdit).text + "\n"
	elif n is OptionButton:
		out += (n as OptionButton).text + "\n"
	for c in n.get_children():
		out += _all_text(c, visible_only)
	return out

func _scan_words(text: String, where: String) -> void:
	var low := text.to_lower()
	for w in OLD_WORDS:
		if low.contains(w):
			var key := "%s|%s" % [where, w]
			if not old_words_seen.has(key):
				old_words_seen[key] = true
				note_bug("leftover wording '%s' visible in %s" % [w, where])

func _scan_tree(n: Node, where: String) -> void:
	_scan_words(_all_text(n), where)

func _action(action: String, hold_frames := 2) -> void:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	await frames(hold_frames)
	var up := InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await frames(2)

func _run() -> void:
	OS.add_logger(logger)
	can_capture = DisplayServer.get_name() != "headless"
	gs = root.get_node("GameState")
	opts = root.get_node("Options")
	real_save_dir = gs.save_dir
	real_settings_path = gs.settings_path
	real_cfg_path = opts.cfg_path
	real_options = opts.options.duplicate(true)
	real_settings = (gs.settings as Dictionary).duplicate(true)
	real_autosave = gs.autosave_enabled
	real_continue = gs.continue_on_start
	real_root_size = root.size
	baseline_orphans = Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	baseline_objects = Performance.get_monitor(Performance.OBJECT_COUNT)
	root.size = Vector2i(1280, 720)
	_wipe(TEST_SAVES)
	_remove_file(TEST_OPTIONS)
	_remove_file(TEST_SETTINGS)
	gs.save_dir = TEST_SAVES
	gs.settings_path = TEST_SETTINGS
	opts.cfg_path = TEST_OPTIONS
	gs.autosave_enabled = false
	gs.continue_on_start = false
	opts.reset_options(false)
	opts.reset_bindings(false)
	gs.settings = gs.SETTINGS_DEFAULTS.duplicate(true)
	Game.inventory().clear()
	Game.vitals().reset()
	gs.reset_progress()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	await frames(2)

	# --- 1. title screen -------------------------------------------------------------
	title = load(TITLE_SCENE).instantiate() as TitleScreen
	root.add_child(title)
	current_scene = title
	await frames(20)
	check(title.buttons.has("new") and title.buttons.has("continue") and title.buttons.has("load"), "Title shows New Game, Continue (hidden without a save) and Load Game")
	check(not title.continue_button.visible and not title.load_button.visible, "No save yet: Continue and Load Game hidden")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Title leaves the mouse visible")
	var title_focus := root.get_viewport().gui_get_focus_owner()
	check(title_focus == title.buttons["new"], "Title focuses New Game for keyboard/gamepad (%s)" % (title_focus.name if title_focus else "none"))
	_scan_tree(title, "title")
	_scan_words(_all_text(title, false), "title (all)")
	var title_id := title.get_instance_id()
	await click_ctrl(title.buttons["new"])
	await frames(2)
	check(title.loading != null, "Clicking New Game starts the loading screen")

	world = await _wait_world(title_id)
	check(world != null, "Loading reaches the main world")
	if world == null:
		await _finish()
		return
	check(not is_instance_valid(title), "Title is freed once the world is running")
	check(absf(Game.vitals().health - 80.0) < 2.0 and Game.vitals().water > 50.0 and Game.vitals().food > 50.0 and not Game.vitals().dead, "New Game starts with fresh vitals (hp %.1f)" % Game.vitals().health)
	check(Game.inventory().slots.all(func(s): return s.is_empty()), "New Game starts with an empty pack")
	check(gs.get("world") == world, "GameState attached the new world")
	await frames(10)
	var loading_gone := await _wait_loading_gone(world)
	check(loading_gone, "Loading overlay fades away after the world settles")
	player = world.get_node("Player") as CharacterBody3D
	rig = player.get_node("CameraRig") as Node3D
	_install_combat()
	var hud := world.get_node_or_null("HUD")
	check(player != null and rig != null and combat != null and hud != null, "World has Player, CameraRig, PlayerCombat and HUD")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "World starts with the mouse free (no capture until a click)")
	_scan_tree(hud, "HUD")

	# --- 2. walk, dodge, attack, cast -----------------------------------------------
	await frames(20)
	var start_pos: Vector3 = player.global_position
	check(player.is_on_floor(), "Player starts standing on the terrain")
	_key(KEY_W, true)
	await frames(45)
	var walking_state: String = str(player.state)
	_key(KEY_W, false)
	await frames(6)
	var walked: float = (player.global_position as Vector3).distance_to(start_pos)
	check(walked > 0.5, "W moves the player forward (%.2f m)" % walked)
	check(walking_state in ["walk", "run"], "Moving sets the walk state ('%s')" % walking_state)
	check(player.state in ["idle", "walk", "land"], "Releasing W settles the player ('%s')" % player.state)
	# mouse capture click does not itself attack
	await capture_mouse()
	if can_capture:
		check(Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "Left click captures the mouse for the camera")
	check(combat.pending == "" and combat.active_kind == "", "The capture click does not start an attack")
	# dodge: i-frames sit inside the roll (0.10-0.40 s), not on its first tick
	await capture_mouse()
	_key(KEY_C, true)
	await frames(2)
	_key(KEY_C, false)
	var dodge_seen: bool = str(player.state) == "dodge"
	if not dodge_seen:
		for i in range(4):
			await frames(1)
			if str(player.state) == "dodge":
				dodge_seen = true
				break
	check(dodge_seen, "C triggers a dodge ('%s')" % player.state)
	var dodge_ticks := 0
	var saw_invulnerable := false
	for i in range(50):
		await frames(1)
		if str(player.state) == "dodge":
			dodge_ticks += 1
			if bool(player.get("invulnerable")):
				saw_invulnerable = true
	check(saw_invulnerable and dodge_ticks >= 10, "Dodge grants i-frames during the roll (%d ticks, invulnerable %s)" % [dodge_ticks, saw_invulnerable])
	check(str(player.state) != "dodge" and not bool(player.get("invulnerable")), "Dodge ends and clears i-frames")
	# light attack
	await frames(15)
	await tap_key(KEY_F)
	var light_meta: Dictionary = player.get_meta("combat_attack", {}) if player.has_meta("combat_attack") else {}
	check(not light_meta.is_empty() and str(light_meta.get("kind", "")) == "light", "F starts a light attack (kind %s)" % str(light_meta.get("kind", "none")))
	var attack_state_seen: bool = str(player.state) == "attack"
	for i in range(10):
		await frames(1)
		if str(player.state) == "attack":
			attack_state_seen = true
	check(attack_state_seen, "Attack sets the player's attack state")
	await frames(60)
	# heavy attack: hold 0.45 s
	await frames(10)
	_key(KEY_F, true)
	await frames(28)
	_key(KEY_F, false)
	await frames(3)
	var heavy_meta: Dictionary = player.get_meta("combat_attack", {}) if player.has_meta("combat_attack") else {}
	check(str(heavy_meta.get("kind", "")) == "heavy", "Holding attack 0.4 s starts a heavy attack (kind %s)" % str(heavy_meta.get("kind", "none")))
	await frames(80)
	# cast: player has the cast API, but no spell system/input exposes it
	if player.has_method("play_cast"):
		var cast_fired := [""]
		var on_cast := func(kind: String): cast_fired[0] = kind
		player.connect("cast_released", on_cast)
		var cast_time: float = float(player.call("play_cast", "bolt"))
		await frames(maxi(1, roundi(cast_time * 60.0) + 8))
		if player.is_connected("cast_released", on_cast):
			player.disconnect("cast_released", on_cast)
		check(cast_time > 0.0 and cast_fired[0] == "bolt", "Player.play_cast('bolt') releases after %.2fs" % cast_time)
	else:
		note_bug("player.gd has no play_cast API")
	var spells := root.get_node_or_null("Spells")
	var has_spell_input := InputMap.has_action("cast") or InputMap.has_action("spell") or InputMap.has_action("spell_1")
	if spells == null and not has_spell_input:
		note_bug("no spell system or cast input exists in the build (only Player.play_cast API); hotbar stays hidden")
	await frames(20)

	# --- 3. fight a real enemy and die ------------------------------------------------
	await capture_mouse()
	var enemies: Array = []
	for n in get_nodes_in_group("enemy"):
		if is_instance_valid(n) and (n as Node3D).global_position.distance_to(Vector3.ZERO) < 500.0 and float(n.get("health") if n.get("health") != null else 0.0) > 0.0:
			enemies.append(n)
	check(enemies.size() > 0, "The world spawns living enemies (%d)" % enemies.size())
	var hit_seen := [0, ""]
	if combat.has_signal("attack_hit"):
		combat.connect("attack_hit", func(kind: String, count: int):
			if count > 0:
				hit_seen[0] += count
				hit_seen[1] = kind)
	if enemies.size() > 0:
		var enemy: Node3D = enemies[0]
		var enemy_health0 := float(enemy.get("health"))
		var landed := false
		for attempt in 10:
			if not is_instance_valid(enemy) or float(enemy.get("health")) <= 0.0:
				break
			if bool(Game.vitals().dead):
				break
			var ep := enemy.global_position
			player.global_position = ep + Vector3(0.72, 0.15, 0.0)
			player.velocity = Vector3.ZERO
			player.reset_physics_interpolation()
			await frames(8)
			var off: Vector3 = (enemy.global_position as Vector3) - (player.global_position as Vector3)
			off.y = 0.0
			if off.length() > 0.001:
				(player.get_node("Model") as Node3D).rotation.y = atan2(-off.x, -off.z)
			if not combat.mouse_captured():
				await capture_mouse()
			await tap_key(KEY_F)
			for i in range(30):
				await frames(1)
				if float(enemy.get("health")) < enemy_health0 or hit_seen[0] > 0:
					landed = true
					break
				if combat.hitstop_until > 0:
					await frames(2)
			if landed:
				break
			for i in range(80):
				await frames(1)
				if combat.recovery <= 0.0 and combat.pending == "" and combat.active_kind == "":
					break
		check(landed and (float(enemy.get("health")) < enemy_health0 or hit_seen[0] > 0), "Player attack lands on a real enemy (hits %d, enemy hp %.2f -> %.2f)" % [hit_seen[0], enemy_health0, float(enemy.get("health"))])
		# keep fighting / stand in reach until the enemy (or the fight) kills the player
		player.global_position = enemy.global_position + Vector3(0.9, 0.15, 0.0)
		player.velocity = Vector3.ZERO
		var died := false
		for i in range(900):
			await frames(1)
			if Game.vitals().dead:
				died = true
				break
			if i % 120 == 119 and is_instance_valid(enemy) and float(enemy.get("health")) > 0.0:
				# stay next to it and keep swinging; the enemy will eventually land a blow
				player.global_position = enemy.global_position + Vector3(0.9, 0.15, 0.0)
				if combat.mouse_captured() and combat.recovery <= 0.0 and combat.pending == "":
					_key(KEY_F, true)
					await frames(2)
					_key(KEY_F, false)
		if not died:
			note_bug("enemy did not kill the player in 15 s of standing in reach; applying a lethal blow through Vitals.damage")
			Game.vitals().damage(999.0, enemy.global_position)
			await frames(2)
			died = Game.vitals().dead
		check(died, "Vitals.died fires when the player falls")
	else:
		Game.vitals().damage(999.0, Vector3.ZERO)
	var death_screen := world.get_node("DeathScreen") as DeathScreen
	var death_shown := false
	for i in range(240):
		await frames(1)
		if death_screen.visible:
			death_shown = true
			break
	check(death_shown, "Death screen appears after the player dies")
	check(not world.get_node("PauseMenu").visible, "Pause menu does not cover the death screen")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Death screen frees the mouse")
	_scan_tree(death_screen, "death screen")
	var death_focus := root.get_viewport().gui_get_focus_owner()
	check(death_shown and death_focus == death_screen.respawn_button, "Death screen focuses Rise Again for keyboard/gamepad (%s)" % (death_focus.name if death_focus else "none"))
	await frames(45)
	# activate with the keyboard if it has focus, otherwise click it
	if root.get_viewport().gui_get_focus_owner() == death_screen.respawn_button:
		await tap_key(KEY_ENTER)
	else:
		await click_ctrl(death_screen.respawn_button)
	await frames(4)
	check(not death_screen.visible and not Game.vitals().dead and Game.vitals().health > 0.0, "Rise Again respawns the player (hp %.0f)" % Game.vitals().health)
	check(not paused, "Respawn leaves the tree unpaused")
	check(player.global_position.distance_to(gs.start_position) < 3.0, "Respawn returns the player to the start point (%.1f m away)" % player.global_position.distance_to(gs.start_position))
	await frames(10)

	# --- 4. loot a pickup --------------------------------------------------------------
	var pickup: Pickup = null
	var pick_count_before := {}
	for n in get_nodes_in_group("pickup"):
		var pk := n as Pickup
		if pk != null and not pk.is_queued_for_deletion() and pk.count > 0:
			pickup = pk
			break
	check(pickup != null, "The world lays loot pickups")
	if pickup != null:
		var item_id := pickup.item_id
		var item_name := str(pickup.item.get("name", item_id))
		var already := Game.inventory().count_of(item_id)
		var interactor: Node = player.get_node("Interactor")
		var found_target := false
		for off_v in [Vector3(0.0, 0.4, 0.75), Vector3(0.0, 0.4, -0.75), Vector3(0.75, 0.4, 0.0), Vector3(-0.75, 0.4, 0.0)]:
			player.global_position = pickup.global_position + off_v
			player.velocity = Vector3.ZERO
			player.reset_physics_interpolation()
			await frames(12)
			var off: Vector3 = (pickup.global_position as Vector3) - (player.global_position as Vector3)
			off.y = 0.0
			if off.length() > 0.001:
				(player.get_node("Model") as Node3D).rotation.y = atan2(-off.x, -off.z)
			await frames(4)
			if interactor.target == pickup:
				found_target = true
				break
		check(found_target, "Interactor targets the nearby pickup '%s'" % item_name)
		if found_target:
			var uid := str(pickup.get_meta("loot_uid", "")) if pickup.has_meta("loot_uid") else ""
			await tap_key(KEY_E, 2)
			var got := false
			for i in range(180):
				await frames(1)
				if Game.inventory().count_of(item_id) > already:
					got = true
					break
			check(got, "Pressing E takes the pickup into the pack (%s)" % item_name)
			await frames(4)
			check(uid == "" or gs.taken.has(uid), "Taken loot uid '%s' is recorded in GameState.taken" % uid)
			var hud2 := world.get_node_or_null("HUD")
			if hud2:
				_scan_tree(hud2, "HUD after loot")

	# --- 5. pack -----------------------------------------------------------------------
	await capture_mouse()
	var mode_before_pack := Input.mouse_mode
	await tap_key(KEY_TAB)
	var pack := get_first_node_in_group("pack_ui") as InventoryUI
	check(pack != null and pack.visible, "Tab opens the pack")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Opening the pack frees the mouse")
	_scan_tree(pack, "pack screen")
	var slot_idx := -1
	for i in Game.inventory().slots.size():
		if not Game.inventory().slots[i].is_empty():
			slot_idx = i
			break
	check(slot_idx >= 0, "The pack shows the looted item")
	if pack != null and slot_idx >= 0:
		var slot_btn := pack.grid.get_child(slot_idx) as Button
		await click_ctrl(slot_btn)
		check(pack.selected == slot_idx, "Clicking a slot selects it (%d)" % pack.selected)
		var item := Game.items().get_item(Game.inventory().slots[slot_idx].id)
		check(pack.title.text == item.name and pack.body.text.contains(str(item.category)), "Pack detail shows the selected item '%s'" % item.name)
		check(not pack.body.text.to_lower().contains("radiation") and not pack.vitals.text.to_lower().contains("radiation"), "Pack labels the hazard as Fog, never Radiation")
		var sort_before := pack.sort_index
		var sort_text_before := pack.sort_button.text
		await click_ctrl(pack.sort_button)
		check(pack.sort_button.text != sort_text_before and pack.sort_index == (sort_before + 1) % pack.SORTS.size(), "Sort button cycles the pack sort (%s)" % pack.sort_button.text)
		var gear: bool = item.category in ["weapon", "armor"]
		if gear:
			await click_ctrl(pack.equip_button)
			check(Game.inventory().equipped.get(item.category, "") == item.id, "Equip button equips the %s" % item.name)
		if item.category == "consumable" or item.get("readable", false):
			check(not pack.use_button.disabled or not pack.read_button.disabled, "Consumable/readable buttons are enabled for %s" % item.name)
	await tap_key(KEY_TAB)
	await frames(4)
	check(pack == null or not pack.visible, "Tab closes the pack")
	check(Input.mouse_mode == mode_before_pack, "Closing the pack restores the mouse mode (%d)" % Input.mouse_mode)

	# --- 6. journal --------------------------------------------------------------------
	var mode_before_journal := Input.mouse_mode
	await tap_key(KEY_J)
	var journal := world.get_node_or_null("Journal") as Journal
	check(journal != null and journal.visible, "J opens the journal")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Opening the journal frees the mouse")
	_scan_tree(journal, "journal")
	var journal_focus := root.get_viewport().gui_get_focus_owner()
	check(journal != null and journal_focus != null and journal.is_ancestor_of(journal_focus), "Journal takes keyboard/gamepad focus")
	if journal != null:
		var tab0 := journal.tabs.current_tab
		await tap_key(KEY_PAGEDOWN)
		check(journal.tabs.current_tab != tab0 and journal.tabs.current_tab == 1, "Page Down switches to the Bestiary tab (%d)" % journal.tabs.current_tab)
		_scan_tree(journal.tabs.get_current_tab_control(), "bestiary")
		await tap_key(KEY_PAGEUP)
		check(journal.tabs.current_tab == 0, "Page Up returns to the Quests tab")
	await tap_key(KEY_J)
	await frames(4)
	check(journal == null or not journal.visible, "J closes the journal")
	check(Input.mouse_mode == mode_before_journal, "Closing the journal restores the mouse mode (%d)" % Input.mouse_mode)

	# --- 7. map ------------------------------------------------------------------------
	var mode_before_map := Input.mouse_mode
	await tap_key(KEY_M)
	var map := world.get_node_or_null("WorldMap") as WorldMap
	check(map != null and map.is_open and map.visible, "M opens the world map")
	check(paused, "The world map pauses the game")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "The map frees the mouse")
	_scan_tree(map, "world map")
	await frames(20)
	await tap_key(KEY_M)
	await frames(25)
	check(map != null and not map.is_open and not paused, "M rolls the map shut and unpauses")
	check(Input.mouse_mode == mode_before_map, "Closing the map restores the mouse mode (%d)" % Input.mouse_mode)
	await capture_mouse()

	# --- 8. pause + settings ------------------------------------------------------------
	var mode_before_pause := Input.mouse_mode
	await tap_key(KEY_P)
	var pause := world.get_node_or_null("PauseMenu") as PauseMenu
	check(pause != null and pause.visible and paused, "P pauses the game and shows the pause menu")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Pause menu frees the mouse")
	await frames(3)
	check(root.get_viewport().gui_get_focus_owner() == pause.resume_button, "Pause menu focuses Resume")
	_scan_tree(pause, "pause menu")
	# open Settings through the focused menu: Down then Enter
	await tap_key(KEY_DOWN)
	var focus_after_down := root.get_viewport().gui_get_focus_owner()
	check(focus_after_down is Button and (focus_after_down as Button).text == "Settings", "Down moves pause focus to Settings (%s)" % ((focus_after_down as Button).text if focus_after_down is Button else "none"))
	await tap_key(KEY_ENTER)
	await frames(3)
	var sp := pause.settings_panel
	check(sp != null and sp.visible and not pause.main_col.visible, "Enter opens the Settings panel in the pause menu")
	check(sp != null and sp.current_tab == "graphics" and root.get_viewport().gui_get_focus_owner() == sp.tabs["graphics"], "Settings opens on Graphics with focus on its tab")
	_scan_tree(sp, "settings panel")
	if sp != null:
		# switch tabs with synthetic clicks
		await click_ctrl(sp.tabs["audio"])
		check(sp.current_tab == "audio" and sp.pages["audio"].visible and not sp.pages["graphics"].visible, "Clicking Audio shows the Audio page (%s)" % sp.current_tab)
		# drag the Master slider with a click at ~40 %
		var master: HSlider = sp.sliders["master"][0]
		var mr := master.get_global_rect()
		await click_at(Vector2(mr.position.x + mr.size.x * 0.4, mr.position.y + mr.size.y * 0.5))
		var master_val := float(gs.settings.get("master", 1.0))
		check(master_val < 0.8 and master_val > 0.1 and absf(float(master.value) - master_val) < 0.05, "Clicking the Master slider changes the volume (%.2f)" % master_val)
		check(FileAccess.file_exists(TEST_SETTINGS), "Changing a sound setting persists to the temp settings path")
		check(gs.settings_path == TEST_SETTINGS, "GameState.settings_path is the temp path")
		await click_ctrl(sp.tabs["controls"])
		check(sp.current_tab == "controls" and sp.pages["controls"].visible, "Clicking Controls shows the Controls page")
		check(sp.action_buttons.has("move_forward") and sp.action_buttons["move_forward"].text.contains("W"), "Controls page lists move_forward (%s)" % sp.action_buttons["move_forward"].text)
		await click_ctrl(sp.tabs["gameplay"])
		check(sp.current_tab == "gameplay" and sp.pages["gameplay"].visible, "Clicking Gameplay shows the Gameplay page")
		_scan_tree(sp, "settings panel (all tabs)")
		await tap_key(KEY_ESCAPE)
		await frames(3)
		check(not sp.visible and pause.main_col.visible and pause.visible and paused, "Esc closes Settings back to the pause menu, still paused")
		check(root.get_viewport().gui_get_focus_owner() == pause.resume_button, "Closing Settings returns focus to Resume")
	# resume with P: mouse returns to captured
	await tap_key(KEY_P)
	await frames(4)
	check(not paused and not pause.visible, "P resumes the game")
	check(Input.mouse_mode == mode_before_pause, "Resume restores the mouse mode (%d)" % Input.mouse_mode)

	# --- 9. save to a slot --------------------------------------------------------------
	await tap_key(KEY_P)
	await frames(3)
	check(paused and pause.visible, "P pauses again for saving")
	await click_ctrl(pause.save_button)
	await frames(3)
	check(pause.save_slots.visible and pause.save_slots.mode == "save" and not pause.main_col.visible, "Save Game opens the slot screen in save mode")
	_scan_tree(pause.save_slots, "save slots")
	await click_ctrl(pause.save_slots._cards["slot1"])
	await frames(4)
	check(gs.has_save("slot1") and gs.save_path("slot1").begins_with(TEST_SAVES), "Saving to Slot 1 writes a file in the temp save dir")
	var slot_info: Dictionary = gs.slot_info("slot1")
	check(slot_info.status == "ok" and slot_info.realm != "", "Slot 1 card info is valid (realm '%s', location '%s')" % [slot_info.realm, slot_info.location])
	check(not pause.save_slots.visible and pause.main_col.visible and pause.visible and paused, "After saving the slot screen closes back to the pause menu")
	var slot_json: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(gs.save_path("slot1")))
	var slot_pos: Array = slot_json.get("player", {}).get("position", [0, 0, 0]) if slot_json.get("player") is Dictionary else [0, 0, 0]
	var slot_pos_v := Vector3(float(slot_pos[0]), float(slot_pos[1]), float(slot_pos[2]))
	var slot_pack_count := 0
	for e in slot_json.get("pack", []):
		slot_pack_count += int(e.count)
	check(slot_json.get("format") == gs.FORMAT and slot_json.get("player") is Dictionary, "Slot 1 save holds the player's position and pack (%d items)" % slot_pack_count)
	await tap_key(KEY_P)
	await frames(4)
	check(not paused and not pause.visible, "P resumes after saving")
	# move away and pick a second thing so the auto save differs from Slot 1
	var moved_before: Vector3 = player.global_position
	await hold_key(KEY_S, 45)
	await hold_key(KEY_D, 35)
	await frames(6)
	var moved_after: Vector3 = player.global_position
	check(moved_after.distance_to(moved_before) > 0.5, "Player walks away from the Slot 1 spot (%.2f m)" % moved_after.distance_to(moved_before))
	check(moved_after.distance_to(slot_pos_v) > 0.5, "Position now differs from the Slot 1 save (%.2f m)" % moved_after.distance_to(slot_pos_v))

	# --- 10. quit to title, Continue, load --------------------------------------------
	await tap_key(KEY_P)
	await frames(3)
	check(paused and pause.visible, "Pause opens for quitting to title")
	var quit_btn: Button = null
	for c in pause.main_col.get_children():
		if c is Button and (c as Button).text == "Quit to Title":
			quit_btn = c as Button
			break
	check(quit_btn != null, "Pause menu has Quit to Title")
	if quit_btn == null:
		await _finish()
		return
	var old_world_id := world.get_instance_id()
	await click_ctrl(quit_btn)
	var title2 := await _wait_scene(TitleScreen, old_world_id, 600) as TitleScreen
	check(title2 != null, "Quit to Title loads the title screen")
	check(not is_instance_valid(world), "The world is freed after quitting to title")
	check(not paused, "Quitting to title leaves the tree unpaused")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Quitting to title leaves the mouse visible")
	check(gs.has_save("auto"), "Quit to Title writes the autosave")
	if title2 == null:
		await _finish()
		return
	await frames(20)
	check(title2.continue_button.visible and title2.load_button.visible, "Title shows Continue and Load Game after quitting to title")
	check(title2._newest_save() == "auto", "Continue targets the newest (auto) save (%s)" % title2._newest_save())
	_scan_tree(title2, "title after quit")
	var auto_json: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(gs.save_path("auto")))
	var auto_pos: Array = auto_json.get("player", {}).get("position", [0, 0, 0]) if auto_json.get("player") is Dictionary else [0, 0, 0]
	var auto_pos_v := Vector3(float(auto_pos[0]), float(auto_pos[1]), float(auto_pos[2]))
	check(auto_pos_v.distance_to(slot_pos_v) > 0.5, "Autosave position differs from Slot 1 (%.2f m)" % auto_pos_v.distance_to(slot_pos_v))
	var loaded_slots: Array[String] = []
	var on_loaded := func(slot: String): loaded_slots.append(slot)
	gs.loaded.connect(on_loaded)
	var title2_id := title2.get_instance_id()
	await click_ctrl(title2.continue_button)
	await frames(2)
	check(title2.loading != null, "Continue starts the loading screen")
	var world2 := await _wait_world(title2_id)
	check(world2 != null, "Continue loads the world")
	if world2 == null:
		await _finish()
		return
	world = world2
	await frames(10)
	await _wait_loading_gone(world)
	player = world.get_node("Player") as CharacterBody3D
	rig = player.get_node("CameraRig") as Node3D
	_install_combat()
	check(loaded_slots.has("auto"), "Continue emits GameState.loaded('auto') (%s)" % str(loaded_slots))
	check(not paused and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Continued world is unpaused with the mouse free")
	check(player.global_position.distance_to(auto_pos_v) < 2.5, "Continue restores the autosaved player position (%.2f m away)" % player.global_position.distance_to(auto_pos_v))
	var hud3 := world.get_node_or_null("HUD") as Hud
	check(hud3 != null and hud3.toast_label.text == "Continued" and _has_save_ui_line(hud3, "loaded"), "Continue shows the Continued toast and loaded line (toast '%s', note '%s')" % [hud3.toast_label.text if hud3 else "no HUD", hud3.save_note.text if hud3 else ""])
	var pack_after_continue := 0
	for s in Game.inventory().slots:
		if not s.is_empty():
			pack_after_continue += int(s.count)
	check(pack_after_continue == slot_pack_count, "Continue restores the pack count (%d vs saved %d)" % [pack_after_continue, slot_pack_count])

	# load Slot 1 from the pause menu: it must restore the Slot 1 position
	await tap_key(KEY_P)
	await frames(3)
	var pause2 := world.get_node_or_null("PauseMenu") as PauseMenu
	check(pause2 != null and pause2.visible and paused, "Pause opens in the continued world")
	if pause2 != null:
		await click_ctrl(pause2.load_button)
		await frames(3)
		check(pause2.save_slots.visible and pause2.save_slots.mode == "load" and not pause2.main_col.visible, "Load Game opens the slot screen in load mode")
		check(not pause2.save_slots._cards["slot1"].disabled and pause2.save_slots._cards["slot2"].disabled, "Slot 1 is loadable and empty Slot 2 is not")
		var old_id3 := world.get_instance_id()
		await click_ctrl(pause2.save_slots._cards["slot1"])
		var world3 := await _wait_world(old_id3, 600)
		check(world3 != null, "Loading Slot 1 rebuilds the world")
		if world3 != null:
			world = world3
			await frames(10)
			await _wait_loading_gone(world)
			player = world.get_node("Player") as CharacterBody3D
			rig = player.get_node("CameraRig") as Node3D
			_install_combat()
			check(loaded_slots.has("slot1"), "Loading Slot 1 emits GameState.loaded('slot1') (%s)" % str(loaded_slots))
			check(not paused and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Loaded world is unpaused with the mouse free")
			check(player.global_position.distance_to(slot_pos_v) < 2.5, "Load restores the Slot 1 player position (%.2f m away)" % player.global_position.distance_to(slot_pos_v))
			var hud4 := world.get_node_or_null("HUD") as Hud
			check(hud4 != null and hud4.toast_label.text == "Loaded" and _has_save_ui_line(hud4, "loaded"), "Loading a slot shows the Loaded toast and loaded line (toast '%s', note '%s')" % [hud4.toast_label.text if hud4 else "no HUD", hud4.save_note.text if hud4 else ""])
			_scan_tree(world, "loaded world")
	if gs.loaded.is_connected(on_loaded):
		gs.loaded.disconnect(on_loaded)

	await _finish()

func _has_save_ui_line(hud: Hud, key: String) -> bool:
	if hud == null or hud.save_note == null:
		return false
	UiTheme.lines("_")
	var grp: Variant = UiTheme._text.get("save_ui", {})
	if not grp is Dictionary:
		return false
	var lines_v: Variant = (grp as Dictionary).get(key, [])
	if not lines_v is Array or (lines_v as Array).is_empty():
		return false
	if hud.save_note.modulate.a <= 0.5:
		return false
	for line in lines_v:
		if str(line) in hud.save_note.text:
			return true
	return false

func _scan_data_wording() -> void:
	var texts: Array = []
	for item in Game.items().all_items():
		texts.append(str(item.get("name", "")))
		texts.append(str(item.get("description", "")))
	for entry in Bestiary.defs():
		for k in ["name", "habitat", "lore", "description"]:
			if entry.get(k) != null:
				texts.append(str(entry.get(k)))
	for id in QuestLog.defs():
		var q: Dictionary = QuestLog.defs()[id]
		texts.append(str(q.get("title", "")))
		texts.append(str(q.get("summary", "")))
		for st in q.get("steps", []):
			if st is Dictionary:
				texts.append(str(st.get("text", "")))
	for key in ["game_title", "game_subtitle", "loading_tips", "death_messages", "pause_quotes", "low_health", "pack_full", "radio_chatter", "elite_warnings"]:
		for line in UiTheme.lines(key):
			texts.append(str(line))
	var names = UiTheme._text.get("level_names", {}) if UiTheme._text is Dictionary else {}
	if names is Dictionary:
		for k in names:
			texts.append(str(names[k]))
	for key in ["quest_ui", "craft_ui", "save_ui"]:
		var grp = UiTheme._text.get(key, {})
		if grp is Dictionary:
			for k in grp:
				var arr = grp[k]
				if arr is Array:
					for line in arr:
						texts.append(str(line))
	_scan_words("\n".join(texts), "data/UI text")

func _finish() -> void:
	if gs != null and gs.has_signal("loaded"):
		pass
	_scan_data_wording()
	# cleanup / restore
	if world != null and is_instance_valid(world):
		world.queue_free()
		await frames(5)
	if title != null and is_instance_valid(title):
		title.queue_free()
		await frames(5)
	current_scene = null
	await frames(3)
	if gs != null:
		gs.save_dir = real_save_dir
		gs.settings_path = real_settings_path
		gs.autosave_enabled = real_autosave
		gs.continue_on_start = real_continue
		gs.settings = real_settings
		gs.reset_progress()
		gs.game_time = 0.0
		Game.inventory().clear()
		Game.vitals().reset()
		_wipe(TEST_SAVES)
		if DirAccess.dir_exists_absolute(TEST_SAVES):
			DirAccess.remove_absolute(TEST_SAVES)
	_remove_file(TEST_OPTIONS)
	_remove_file(TEST_SETTINGS)
	if opts != null:
		opts.cfg_path = real_cfg_path
		opts.options = real_options
		opts.apply_graphics()
		opts.reset_bindings(false)
	opts = null
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	root.size = real_root_size
	await frames(5)
	# log capture
	check(logger.errors.is_empty(), "No ERROR / SCRIPT ERROR logged during the playthrough (%d)" % logger.errors.size())
	for e in logger.errors:
		print("  ERROR: " + e)
	check(logger.warnings.is_empty(), "No engine warnings logged during the playthrough (%d)" % logger.warnings.size())
	for w in logger.warnings:
		print("  WARNING: " + w)
	check(old_words_seen.is_empty(), "No wasteland/sci-fi wording visible to the player (%d)" % old_words_seen.size())
	for k in old_words_seen:
		print("  OLD WORDING: " + k)
	var orphans := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var objects := Performance.get_monitor(Performance.OBJECT_COUNT)
	check(orphans <= baseline_orphans + 2, "No leaked nodes after the playthrough (orphans %d, baseline %d)" % [orphans, baseline_orphans])
	print("Objects: start %d, end %d (delta %d)" % [baseline_objects, objects, objects - baseline_objects])
	OS.remove_logger(logger)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
