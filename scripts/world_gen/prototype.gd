extends Node3D
## Standalone playable prototype for the isolated dual-layer world.
## Reuses the real scenes/player.tscn unchanged (including the real Player's sword
## flight, mounted with the existing "fly" action G). No shared input settings are
## touched: prototype hotkeys are raw key events in _unhandled_input. The real Player
## position/yaw are physical world coordinates (logical - ground.origin_shift).

const BLOCK_KEYS := [KEY_1, KEY_2, KEY_3]
const DIG_RADIUS := 2.0
const RAISE_RADIUS := 2.0
const REACH := 16.0
const SPAWN_CELL := Vector2(0, 0)
const STATUS_INTERVAL := 0.25

@onready var ground: Node3D = $Ground
@onready var player: CharacterBody3D = $Player
@onready var camera: Camera3D = $Player/CameraRig/SpringArm3D/Camera3D
@onready var controls_label: Label = $UI/Controls
@onready var status_label: Label = $UI/Status

var selected_block := 1
var _spawn := Vector3.ZERO
var _status_text := "Loading terrain..."
var _last_action := ""
var _started := false
var _loaded := false
var _usable := true
var _save_busy := false
var _closing := false
var _status_clock := 0.0

func _ready() -> void:
	get_tree().auto_accept_quit = false
	_usable = ground.is_usable()
	selected_block = 1
	var ids: Array = ground.block_ids()
	if ids.size() > 0:
		selected_block = int(ids[0])
	controls_label.text = _controls_text()
	status_label.text = _status_text
	player.set_physics_process(false)
	player.set_process_unhandled_input(false)
	if not _usable:
		_last_action = "refused: " + ground.error_text()
		status_label.text = "World refused\n" + ground.error_text()
		return
	var h: float = ground.base_height_at(SPAWN_CELL.x, SPAWN_CELL.y)
	_spawn = Vector3(SPAWN_CELL.x, h + 1.2, SPAWN_CELL.y)
	player.global_position = ground.logical_to_world(_spawn)
	ground.follow_target(player, Vector3(0, 1.5, 0))
	_started = true

func player_flight() -> Node3D:
	return player.get("flight") as Node3D

func _exit_tree() -> void:
	if get_tree():
		get_tree().auto_accept_quit = true

func _controls_text() -> String:
	var parts := ""
	for id in ground.block_ids():
		if parts != "":
			parts += ", "
		parts += "%d=%s" % [int(id), ground.block_name(int(id))]
	return "\n".join([
		"World prototype (isolated dual-layer terrain)",
		"WASD move · Space jump · Shift walk · Mouse look (click capture, Esc release)",
		"G / sword flight: Space rise · X descend · Shift boost · LMB plunge · G dismount",
		"Q dig 2 m sphere · Z raise 2 m sphere",
		"1 / 2 / 3 select block  [" + parts + "]",
		"B place block at aim · N remove block at aim",
		"F8 save edits · F9 save + reload scene (persistence)",
		"Closing the window saves edits before quitting",
	])

func _process(delta: float) -> void:
	if not _usable:
		return
	if get_tree() and get_tree().auto_accept_quit:
		get_tree().auto_accept_quit = false
	if not _started:
		return
	if not _loaded:
		_wait_for_ground()
	_status_clock += delta
	if _status_clock >= STATUS_INTERVAL:
		_status_clock = 0.0
		_update_status()

func _wait_for_ground() -> void:
	if _loaded:
		return
	var logical_spawn: Vector3 = _spawn
	if ground.is_ready_at(logical_spawn):
		var surface: float = ground.query_height(logical_spawn.x, logical_spawn.z)
		var logical_pos := Vector3(logical_spawn.x, surface + 0.15, logical_spawn.z)
		player.global_position = ground.logical_to_world(logical_pos)
		player.velocity = Vector3.ZERO
		player.set_physics_process(true)
		player.set_process_unhandled_input(true)
		_loaded = true
		_last_action = "world ready"
		_update_status()
		return
	# keep the player pinned at the logical spawn until collision exists there
	if not player.is_physics_processing():
		player.global_position = ground.logical_to_world(logical_spawn)
	_update_status()

func _update_status() -> void:
	if not _started:
		return
	var logical: Vector3 = ground.world_to_logical(player.global_position)
	var ready_txt := "ready" if ground.is_ready_at(logical) else "streaming"
	var dirty := " (unsaved)" if ground.has_unsaved_edits() else ""
	var shift_txt := ""
	if ground.origin_shift != Vector3i.ZERO:
		shift_txt = " | origin %s" % str(ground.origin_shift)
	status_label.text = "%s | block %d: %s\npos logical %.1f, %.1f, %.1f%s | collision: %s%s\n%s" % [
		"Loaded" if _loaded else "Loading terrain",
		selected_block, ground.block_name(selected_block),
		logical.x, logical.y, logical.z, shift_txt, ready_txt, dirty, _last_action]

func _unhandled_input(event: InputEvent) -> void:
	if not _started:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var key: int = (event as InputEventKey).physical_keycode
		var handled := true
		if key == KEY_Q:
			_do_dig()
		elif key == KEY_Z:
			_do_raise()
		elif key == KEY_B:
			_do_place()
		elif key == KEY_N:
			_do_remove()
		elif key in BLOCK_KEYS:
			_select_block(BLOCK_KEYS.find(key))
		elif key == KEY_F8:
			_save_ui(false)
		elif key == KEY_F9:
			_save_ui(true)
		else:
			handled = false
		if handled:
			get_viewport().set_input_as_handled()
			_update_status()

func _select_block(index: int) -> void:
	var ids: Array = ground.block_ids()
	if index >= 0 and index < ids.size():
		selected_block = int(ids[index])
		_last_action = "selected block %d (%s)" % [selected_block, ground.block_name(selected_block)]

func _aim() -> Dictionary:
	if not camera:
		return {"hit": false}
	var origin: Vector3 = ground.world_to_logical(camera.global_position)
	var dir := -camera.global_transform.basis.z
	return ground.raycast(origin, dir, REACH)

func _do_dig() -> void:
	var hit := _aim()
	if not hit.get("hit", false):
		_last_action = "dig: no terrain within %.0f m" % REACH
		return
	var pos: Vector3 = hit.position - hit.normal * 0.4
	var ok: bool = ground.dig(pos, DIG_RADIUS)
	_last_action = "dug %.1f m sphere" % DIG_RADIUS if ok else "dig failed: area not loaded for editing"
	Game.sfx("hit_block", player.global_position)

func _do_raise() -> void:
	var hit := _aim()
	if not hit.get("hit", false):
		_last_action = "raise: no terrain within %.0f m" % REACH
		return
	var pos: Vector3 = hit.position + hit.normal * 0.4
	var ok: bool = ground.raise(pos, RAISE_RADIUS)
	_last_action = "raised %.1f m sphere" % RAISE_RADIUS if ok else "raise failed: area not loaded for editing"
	Game.sfx("hit_block", player.global_position)

func _do_place() -> void:
	var hit := _aim()
	if not hit.get("hit", false):
		_last_action = "place: no target within %.0f m" % REACH
		return
	var p: Vector3 = hit.position + hit.normal * 0.25
	var cell: Vector3i = ground.logical_to_cell(p)
	var ok: bool = ground.place_block(cell, selected_block)
	_last_action = "placed %s at %s" % [ground.block_name(selected_block), str(cell)] if ok else "place failed at %s" % str(cell)
	Game.sfx("hit_metal", player.global_position)

func _do_remove() -> void:
	var hit := _aim()
	if not hit.get("hit", false):
		_last_action = "remove: no target within %.0f m" % REACH
		return
	var p: Vector3 = hit.position - hit.normal * 0.25
	var cell: Vector3i = ground.logical_to_cell(p)
	var removed: int = ground.remove_block(cell)
	if removed > 0:
		_last_action = "removed %s at %s" % [ground.block_name(removed), str(cell)]
	elif removed == 0:
		_last_action = "no block at %s" % str(cell)
	else:
		_last_action = "remove failed at %s (not loaded)" % str(cell)
	Game.sfx("hit_block", player.global_position)

func _save_ui(reload: bool) -> void:
	if _save_busy or _closing:
		return
	_save_busy = true
	_last_action = "saving edits..."
	_update_status()
	var ok: bool = await ground.save_edits()
	_save_busy = false
	if reload:
		if ok:
			_last_action = "saved (ok), reloading..."
			_update_status()
			await get_tree().process_frame
			get_tree().reload_current_scene()
		else:
			_last_action = "save failed (%s); not reloading" % ground.last_save_error()
			_update_status()
	else:
		if ok:
			_last_action = "saved edits (ok)"
		else:
			_last_action = "save failed (%s); edits still unsaved" % ground.last_save_error()
		_update_status()

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_close_with_save()

func _close_with_save() -> void:
	if _closing:
		return
	_closing = true
	if _usable and ground.is_usable():
		_last_action = "saving before close..."
		_update_status()
		var ok: bool = await ground.save_edits()
		_last_action = "close save %s" % ("ok" if ok else "failed: " + ground.last_save_error())
		_update_status()
		if get_tree():
			get_tree().auto_accept_quit = true
			get_tree().quit(0 if ok else 1)
	else:
		if get_tree():
			get_tree().auto_accept_quit = true
			get_tree().quit(0)
