extends Node3D
## Standalone playable prototype for the isolated dual-layer world.
## Reuses the real scenes/player.tscn unchanged; no shared input settings are touched
## (controls use raw key events in _unhandled_input).

const BLOCK_KEYS := [KEY_1, KEY_2, KEY_3]
const DIG_RADIUS := 2.0
const RAISE_RADIUS := 2.0
const REACH := 16.0
const SPAWN_CELL := Vector2(0, 0)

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

func _ready() -> void:
	selected_block = 1
	var ids: Array = ground.block_ids()
	if ids.size() > 0:
		selected_block = int(ids[0])
	controls_label.text = _controls_text()
	status_label.text = _status_text
	player.set_physics_process(false)
	player.set_process_unhandled_input(false)
	var h: float = ground.height_at(SPAWN_CELL.x, SPAWN_CELL.y)
	_spawn = Vector3(SPAWN_CELL.x, h + 1.2, SPAWN_CELL.y)
	player.global_position = _spawn
	ground.follow_target(player, Vector3(0, 1.5, 0))
	_started = true

func _controls_text() -> String:
	var parts := ""
	for id in ground.block_ids():
		if parts != "":
			parts += ", "
		parts += "%d=%s" % [int(id), ground.block_name(int(id))]
	return "\n".join([
		"World prototype (isolated dual-layer terrain)",
		"WASD move · Space jump · Shift walk · Mouse look (click capture, Esc release)",
		"Q dig 2 m sphere · Z raise 2 m sphere",
		"1 / 2 / 3 select block  [" + parts + "]",
		"B place block at aim · N remove block at aim",
		"F8 save edits · F9 save + reload scene (persistence)",
	])

func _process(_delta: float) -> void:
	if not _started or _loaded:
		return
	_wait_for_ground()

func _wait_for_ground() -> void:
	if ground.is_ready_at(_spawn):
		var surface: float = ground.query_height(_spawn.x, _spawn.z)
		player.global_position = Vector3(_spawn.x, surface + 0.15, _spawn.z)
		player.velocity = Vector3.ZERO
		player.set_physics_process(true)
		player.set_process_unhandled_input(true)
		_loaded = true
		_last_action = "world ready"
		_update_status()
		return
	# keep the player pinned at the spawn height until collision exists there
	if not player.is_physics_processing():
		player.global_position = _spawn
	_update_status()

func _update_status() -> void:
	if not _started:
		return
	var p := player.global_position
	var ready_txt := "ready" if ground.is_ready_at(p) else "streaming"
	var dirty := " (unsaved)" if ground.has_unsaved_edits() else ""
	status_label.text = "%s | block %d: %s\npos %.1f, %.1f, %.1f | collision: %s%s\n%s" % [
		"Loaded" if _loaded else "Loading terrain",
		selected_block, ground.block_name(selected_block),
		p.x, p.y, p.z, ready_txt, dirty, _last_action]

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
			_do_save(false)
		elif key == KEY_F9:
			_do_save(true)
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
	var origin := camera.global_position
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
	Game.sfx("hit_block", pos)

func _do_raise() -> void:
	var hit := _aim()
	if not hit.get("hit", false):
		_last_action = "raise: no terrain within %.0f m" % REACH
		return
	var pos: Vector3 = hit.position + hit.normal * 0.4
	var ok: bool = ground.raise(pos, RAISE_RADIUS)
	_last_action = "raised %.1f m sphere" % RAISE_RADIUS if ok else "raise failed: area not loaded for editing"
	Game.sfx("hit_block", pos)

func _do_place() -> void:
	var hit := _aim()
	if not hit.get("hit", false):
		_last_action = "place: no target within %.0f m" % REACH
		return
	var p: Vector3 = hit.position + hit.normal * 0.25
	var cell := Vector3i(floori(p.x), floori(p.y), floori(p.z))
	var ok: bool = ground.place_block(cell, selected_block)
	_last_action = "placed %s at %s" % [ground.block_name(selected_block), str(cell)] if ok else "place failed at %s" % str(cell)
	Game.sfx("hit_metal", hit.position)

func _do_remove() -> void:
	var hit := _aim()
	if not hit.get("hit", false):
		_last_action = "remove: no target within %.0f m" % REACH
		return
	var p: Vector3 = hit.position - hit.normal * 0.25
	var cell := Vector3i(floori(p.x), floori(p.y), floori(p.z))
	var removed: int = ground.remove_block(cell)
	if removed > 0:
		_last_action = "removed %s at %s" % [ground.block_name(removed), str(cell)]
	elif removed == 0:
		_last_action = "no block at %s" % str(cell)
	else:
		_last_action = "remove failed at %s (not loaded)" % str(cell)
	Game.sfx("hit_block", hit.position)

func _do_save(reload: bool) -> void:
	_last_action = "saving edits..."
	_update_status()
	var ok: bool = await ground.save_edits()
	if reload:
		_last_action = "saved (%s), reloading..." % ("ok" if ok else "incomplete")
		_update_status()
		await get_tree().process_frame
		get_tree().reload_current_scene()
	else:
		_last_action = "saved edits (%s)" % ("ok" if ok else "incomplete")
		_update_status()
