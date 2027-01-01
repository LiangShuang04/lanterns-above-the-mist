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
const EDIT_KEYS := [KEY_Q, KEY_Z, KEY_B, KEY_N]
const SAVE_RESAVE_MAX_ROUNDS := 8
## Slot left in prototype.tscn by older generator builds; the default slot is now
## derived from ground.GENERATOR_ID (one source of truth) and set in _enter_tree.
const LEGACY_SCENE_SLOT := "prototype_misty_v4"

const CLOUD_INNER := 150.0
const CLOUD_OUTER := 980.0
const CLOUD_Y := 8.0
const CLOUD_SHELLS := 6
const CLOUD_SEGS := 72
const CLOUD_SHADER := "res://shaders/cloud_sea.gdshader"

@onready var ground: Node3D = $Ground
@onready var player: CharacterBody3D = $Player
@onready var camera: Camera3D = $Player/CameraRig/SpringArm3D/Camera3D
@onready var controls_label: Label = $UI/Controls
@onready var status_label: Label = $UI/Status
@onready var world_env: WorldEnvironment = $WorldEnvironment
@onready var sun: DirectionalLight3D = $Sun

var selected_block := 1
var _spawn := Vector3.ZERO
var _status_text := "Loading terrain..."
var _last_action := ""
var _started := false
var _loaded := false
var _usable := true
var _save_busy := false
var _closing := false
var _save_fail_reason := ""
var _status_clock := 0.0
var _cloud_mat: ShaderMaterial
var _day_night: Node
var feature_stream: Node3D
var water: Node3D
var nav_tiles: Node3D

func _enter_tree() -> void:
	var g := get_node_or_null("Ground")
	if g == null or bool(g.get("slot_explicit")):
		return
	var current := String(g.get("slot"))
	if current == "" or current == LEGACY_SCENE_SLOT:
		g.call("reset_default_slot")

func _ready() -> void:
	get_tree().auto_accept_quit = false
	_setup_atmosphere()
	_build_cloud_sea()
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
	_setup_modules()
	_started = true

## Streamed scenery with collision (feature_stream.gd), lakes/rivers (water.gd) and tiled
## navigation (nav_tiles.gd) all follow the real Player; ground edits forward to the
## scenery/nav modules through ground.feature_stream / ground.nav_tiles.
func _setup_modules() -> void:
	var fs_script: Script = load("res://scripts/world_gen/feature_stream.gd")
	if fs_script != null:
		feature_stream = fs_script.new() as Node3D
		feature_stream.name = "FeatureStream"
		add_child(feature_stream)
		feature_stream.call("setup", ground, int(ground.get("world_seed")))
		feature_stream.call("follow", player)
		ground.set("feature_stream", feature_stream)
	var water_script: Script = load("res://scripts/world_gen/water.gd")
	if water_script != null:
		water = water_script.new() as Node3D
		water.name = "Water"
		add_child(water)
		water.call("setup", ground)
		water.call("follow", player)
	var nav_script: Script = load("res://scripts/world_gen/nav_tiles.gd")
	if nav_script != null:
		nav_tiles = nav_script.new() as Node3D
		nav_tiles.name = "NavTiles"
		add_child(nav_tiles)
		nav_tiles.call("setup", ground)
		nav_tiles.call("follow", player)
		ground.set("nav_tiles", nav_tiles)

func player_flight() -> Node3D:
	return player.get("flight") as Node3D

## Sword flight is unbounded on the voxel world and reads ground height through the
## ground_provider group (ground.gd joins it); also bind it explicitly.
func _setup_flight() -> void:
	var flight := player_flight()
	if flight == null:
		return
	if "ground_provider" in flight:
		flight.set("ground_provider", ground)
	if flight.has_method("set_bounds"):
		flight.call("set_bounds")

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
		"World prototype · H hide help",
		"WASD move · Space jump · Shift walk · Mouse look (click capture, Esc release)",
		"G / sword flight: Space rise · X descend · Shift boost · LMB plunge · G dismount",
		"Q dig 2 m · Z raise 2 m · B place · N remove · 1/2/3 block [" + parts + "]",
		"F8 save · F9 save + reload · closing the window saves",
	])

## Reuses the main game's atmosphere look unchanged: AgX exposure, volumetric mountain
## mist, SkyDome cultivation sky, DayNight cycle and Weather.
func _setup_atmosphere() -> void:
	if world_env == null or world_env.environment == null or sun == null:
		return
	_day_night = Atmosphere.install(self, world_env.environment, sun)
	if _day_night == null:
		_day_night = get_node_or_null("DayNight")

## Cloud sea ring from the graphics team's shader, matching the main valley's mist bank.
func _build_cloud_sea() -> void:
	if not ResourceLoader.exists(CLOUD_SHADER):
		return
	var mi := MeshInstance3D.new()
	mi.name = "CloudSea"
	mi.mesh = _cloud_ring_mesh(CLOUD_INNER, CLOUD_OUTER, CLOUD_Y)
	_cloud_mat = ShaderMaterial.new()
	_cloud_mat.shader = load(CLOUD_SHADER)
	_cloud_mat.set_shader_parameter("inner_radius", CLOUD_INNER)
	_cloud_mat.set_shader_parameter("outer_radius", CLOUD_OUTER)
	mi.material_override = _cloud_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

func _cloud_ring_mesh(inner: float, outer: float, y: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for s in CLOUD_SHELLS:
		var t := float(s) / float(CLOUD_SHELLS - 1)
		var r := lerpf(inner, outer, pow(t, 1.25))
		for i in CLOUD_SEGS:
			var a0 := TAU * float(i) / float(CLOUD_SEGS)
			var a1 := TAU * float(i + 1) / float(CLOUD_SEGS)
			var top0 := _cloud_top(a0, t)
			var top1 := _cloud_top(a1, t)
			var p00 := Vector3(cos(a0) * r, y, sin(a0) * r)
			var p01 := Vector3(cos(a1) * r, y, sin(a1) * r)
			var p10 := Vector3(cos(a0) * r, top0, sin(a0) * r)
			var p11 := Vector3(cos(a1) * r, top1, sin(a1) * r)
			var am := (a0 + a1) * 0.5
			var n := Vector3(-cos(am), 0.0, -sin(am))
			_cloud_vertex(st, p00, Vector2(0.0, 0.0), n)
			_cloud_vertex(st, p01, Vector2(1.0, 0.0), n)
			_cloud_vertex(st, p11, Vector2(1.0, 1.0), n)
			_cloud_vertex(st, p00, Vector2(0.0, 0.0), n)
			_cloud_vertex(st, p11, Vector2(1.0, 1.0), n)
			_cloud_vertex(st, p10, Vector2(0.0, 1.0), n)
	return st.commit()

func _cloud_vertex(st: SurfaceTool, p: Vector3, uv: Vector2, n: Vector3) -> void:
	st.set_normal(n)
	st.set_uv(uv)
	st.add_vertex(p)

func _cloud_top(a: float, t: float) -> float:
	return 13.0 + 5.0 * (1.0 - t) + 3.5 * sin(a * 3.0 + t * 5.0) + 2.0 * sin(a * 5.0 - t * 9.0 + 1.3) + 1.2 * sin(a * 9.0 + t * 17.0)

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
	if _cloud_mat != null:
		var light := 0.0
		if _day_night != null and _day_night.has_method("light_level"):
			light = float(_day_night.light_level())
		_cloud_mat.set_shader_parameter("night", clampf(1.0 - light * 1.35, 0.0, 1.0))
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
		_setup_flight()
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
		if _edits_locked() and key in EDIT_KEYS:
			_last_action = "edits locked while %s" % ("closing" if _closing else "saving")
			get_viewport().set_input_as_handled()
			_update_status()
			return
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
		elif key == KEY_H:
			controls_label.visible = not controls_label.visible
			_last_action = "help %s" % ("shown" if controls_label.visible else "hidden")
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

func _edits_locked() -> bool:
	return _save_busy or _closing

func _reject_locked_edit() -> bool:
	if not _edits_locked():
		return false
	_last_action = "edits locked while %s" % ("closing" if _closing else "saving")
	_update_status()
	return true

## Sound event for an edit: timber/wood blocks get hit_wood, stone/earth gets hit_block.
func _edit_sound_for_block(id: int) -> String:
	if id > 0:
		var tag: String = String(ground.block_name(id)).to_lower()
		if tag.contains("timber") or tag.contains("wood") or tag.contains("plank"):
			return "hit_wood"
	return "hit_block"

func _do_dig() -> void:
	if _reject_locked_edit():
		return
	var hit := _aim()
	if not hit.get("hit", false):
		_last_action = "dig: no terrain within %.0f m" % REACH
		return
	var pos: Vector3 = hit.position - hit.normal * 0.4
	var ok: bool = ground.dig(pos, DIG_RADIUS)
	_last_action = "dug %.1f m sphere" % DIG_RADIUS if ok else "dig failed: area not loaded for editing"
	if ok:
		Game.sfx("hit_block", player.global_position)

func _do_raise() -> void:
	if _reject_locked_edit():
		return
	var hit := _aim()
	if not hit.get("hit", false):
		_last_action = "raise: no terrain within %.0f m" % REACH
		return
	var pos: Vector3 = hit.position + hit.normal * 0.4
	var ok: bool = ground.raise(pos, RAISE_RADIUS)
	_last_action = "raised %.1f m sphere" % RAISE_RADIUS if ok else "raise failed: area not loaded for editing"
	if ok:
		Game.sfx("hit_block", player.global_position)

func _do_place() -> void:
	if _reject_locked_edit():
		return
	var hit := _aim()
	if not hit.get("hit", false):
		_last_action = "place: no target within %.0f m" % REACH
		return
	var p: Vector3 = hit.position + hit.normal * 0.25
	var cell: Vector3i = ground.logical_to_cell(p)
	var ok: bool = ground.place_block(cell, selected_block)
	_last_action = "placed %s at %s" % [ground.block_name(selected_block), str(cell)] if ok else "place failed at %s" % str(cell)
	if ok:
		Game.sfx(_edit_sound_for_block(selected_block), player.global_position)

func _do_remove() -> void:
	if _reject_locked_edit():
		return
	var hit := _aim()
	if not hit.get("hit", false):
		_last_action = "remove: no target within %.0f m" % REACH
		return
	var p: Vector3 = hit.position - hit.normal * 0.25
	var cell: Vector3i = ground.logical_to_cell(p)
	var removed: int = ground.remove_block(cell)
	if removed > 0:
		_last_action = "removed %s at %s" % [ground.block_name(removed), str(cell)]
		Game.sfx(_edit_sound_for_block(removed), player.global_position)
	elif removed == 0:
		_last_action = "no block at %s" % str(cell)
	else:
		_last_action = "remove failed at %s (not loaded)" % str(cell)

## Saves both layers until no newer edits remain: an edit made while a save is running
## is caught by the next round, so F9 reload and close-save never drop it. Returns true
## only when save_edits() succeeded and has_unsaved_edits() is false.
func _save_until_clean(max_rounds: int = SAVE_RESAVE_MAX_ROUNDS) -> bool:
	_save_fail_reason = ""
	var rounds := maxi(1, max_rounds)
	for round_index in rounds:
		var ok: bool = await ground.save_edits()
		if not ok:
			_save_fail_reason = ground.last_save_error()
			if _save_fail_reason == "":
				_save_fail_reason = "save failed"
			return false
		if not ground.has_unsaved_edits():
			return true
		_last_action = "saving edits... (newer edits found, round %d)" % (round_index + 2)
		_update_status()
	_save_fail_reason = "newer edits kept arriving after %d save round(s)" % rounds
	return false

func _save_ui(reload: bool) -> void:
	if _save_busy or _closing:
		return
	_save_busy = true
	_last_action = "saving edits..."
	_update_status()
	var ok: bool = await _save_until_clean()
	if reload:
		if ok:
			_last_action = "saved (ok), reloading..."
			_update_status()
			await get_tree().process_frame
			get_tree().reload_current_scene()
		else:
			_save_busy = false
			_last_action = "save failed (%s); not reloading" % _save_fail_reason
			_update_status()
	else:
		_save_busy = false
		if ok:
			_last_action = "saved edits (ok)"
		else:
			_last_action = "save failed (%s); edits still unsaved" % _save_fail_reason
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
		var ok: bool = await _save_until_clean()
		_last_action = "close save %s" % ("ok" if ok else "failed: " + _save_fail_reason)
		_update_status()
		if get_tree():
			get_tree().auto_accept_quit = true
			get_tree().quit(0 if ok else 1)
	else:
		if get_tree():
			get_tree().auto_accept_quit = true
			get_tree().quit(0)
