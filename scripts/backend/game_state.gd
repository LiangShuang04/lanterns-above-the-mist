extends Node
## The run's memory (autoload "GameState", reached through Game.state()): save and load,
## settings, respawn, autosave, quicksave (F5) / quickload (F9), the survival loop, and the
## record of what the world has lost: loot taken (stable uids from Loot) and enemies killed
## (their spawn_uid, by duck typing: any node with `spawn_uid` and a `died` signal).
##
## Saves are versioned JSON in user://saves/<slot>.json, written atomically (a temp file,
## then a rename). A broken, foreign or unsupported save never crashes the game: it is
## reported (`load_failed`, a warning, a toast), moved aside as <slot>.broken.json, and the
## game goes on (fresh at start-up). Loading while a world is running rebuilds the world, so
## loot and enemies come back exactly as they were when the save was written.
## The world calls attach_world(self) once it is built (one line in world.gd).

signal settings_changed
signal saved(slot: String)
signal loaded(slot: String)
signal load_failed(slot: String, reason: String)
signal slot_deleted(slot: String)
signal quest_started(id: String)
signal quest_updated(id: String)
signal quest_done(id: String)
signal caps_changed(caps: int)

const FORMAT := "wasteland-save"
const SAVE_VERSION := 3  # 3: seen beasts and save card info (realm, location)
const ALL_SLOTS := ["auto", "slot1", "slot2", "slot3", "quick"]
const MANUAL_SLOTS := ["slot1", "slot2", "slot3"]
const PROGRESS_SUFFIX := ".progress.json"
const AUTOSAVE_EVERY := 90.0
const SETTINGS_DEFAULTS := {"master": 1.0, "sfx": 1.0, "music": 0.8, "ambience": 0.9, "ui": 1.0, "mouse_sensitivity": 1.0, "fov": 50.0}
const SETTINGS_RANGES := {"master": [0.0, 1.0], "sfx": [0.0, 1.0], "music": [0.0, 1.0], "ambience": [0.0, 1.0], "ui": [0.0, 1.0], "mouse_sensitivity": [0.1, 5.0], "fov": [30.0, 110.0]}
const BUSES := {"master": "Master", "sfx": "SFX", "music": "Music", "ambience": "Ambience", "ui": "UI"}

const LEGACY_FOLDER := "Wasteland"
const MIGRATED_MARKER := ".migrated_from_wasteland"

var save_dir := "user://saves"
var settings_path := "user://settings.cfg"
## Off when a tool or test script drives the engine (a custom main loop), so tests never
## overwrite a player's save and always start from the fixed opening.
var autosave_enabled := true
var continue_on_start := true

var killed: Array[String] = []
var taken: Array[String] = []
## enemy_id of every beast the player has met (filled by mark_seen; revealed in the Bestiary).
var seen: Array[String] = []
## Loot stacks only partly taken: uid -> count left.
var loot_counts: Dictionary = {}
var settings: Dictionary = SETTINGS_DEFAULTS.duplicate()
var survival := Survival.new()
var game_time := 0.0
## Quest log (scripts/backend/quests.gd) and recipes (scripts/backend/crafting.gd).
var quests := Quests.new(self)
var crafting := Crafting.new(self)
## The wasteland's money, from quest rewards.
var caps := 0:
	set(v):
		caps = maxi(0, v)
		caps_changed.emit(caps)

var world: Node3D
var player: CharacterBody3D
var start_position := Vector3.ZERO
var start_yaw := 0.0

var _autosave_t := 0.0
var _pending := {}  # what a load still has to put in the world: player, dropped, slot
var _pending_note := ""

static var _realms: Array = []
static var _realms_loaded := false
static var _ruin_names: Dictionary = {}
static var _site_defs: Array = []
static var _site_names: Dictionary = {}
static var _places_loaded := false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	var scripted := Engine.get_main_loop().get_script() != null
	autosave_enabled = not scripted
	continue_on_start = not scripted and not _starts_in_menu()
	if not scripted:
		migrate_legacy_data()
	load_settings()
	get_tree().node_added.connect(_on_node_added)
	Game.inventory().changed.connect(quests.on_pack_changed)
	if continue_on_start and has_save("auto"):
		load_game("auto")

## Copies saves and settings once from the old "Wasteland" user-data folder (before the
## rename) into the current one. Never deletes the old files and never overwrites a file
## that is the same age or newer than the old one. Returns the number of files copied.
## Both roots default to the real user-data folders; tests pass temp directories instead.
static func migrate_legacy_data(old_root := "", new_root := "") -> int:
	if old_root == "":
		old_root = OS.get_user_data_dir().get_base_dir().path_join(LEGACY_FOLDER)
	if new_root == "":
		new_root = OS.get_user_data_dir()
	var marker := new_root.path_join(MIGRATED_MARKER)
	if FileAccess.file_exists(marker) or not DirAccess.dir_exists_absolute(old_root):
		return 0
	var copied := 0
	if _copy_if_newer(old_root.path_join("settings.cfg"), new_root.path_join("settings.cfg")):
		copied += 1
	var old_saves := old_root.path_join("saves")
	if DirAccess.dir_exists_absolute(old_saves):
		var d := DirAccess.open(old_saves)
		if d:
			for f in d.get_files():
				if _copy_if_newer(old_saves.path_join(f), new_root.path_join("saves").path_join(f)):
					copied += 1
	DirAccess.make_dir_recursive_absolute(new_root)
	var m := FileAccess.open(marker, FileAccess.WRITE)
	if m:
		m.store_string(Time.get_datetime_string_from_system(true))
		m.close()
	return copied

static func _copy_if_newer(src: String, dst: String) -> bool:
	if not FileAccess.file_exists(src):
		return false
	if FileAccess.file_exists(dst):
		if FileAccess.get_modified_time(src) <= FileAccess.get_modified_time(dst):
			return false
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	return DirAccess.copy_absolute(src, dst) == OK

func _starts_in_menu() -> bool:
	return str(ProjectSettings.get_setting("application/run/main_scene", "")) == "res://scenes/menus/title.tscn"

# --- the world ------------------------------------------------------------------

## Called by the world once it is built (after the loot is laid). Remembers the start, puts
## the player where a load left them, lays dropped items back, applies settings.
func attach_world(w: Node3D) -> void:
	world = w
	player = w.get_node_or_null("Player") as CharacterBody3D
	_autosave_t = 0.0
	w.tree_exiting.connect(_detach.bind(w), CONNECT_ONE_SHOT)
	if player:
		start_position = player.global_position
		var rig := player.get_node_or_null("CameraRig")
		start_yaw = float(rig.get("yaw")) if rig else 0.0
	apply_settings()
	_finish_attach.call_deferred()

## After the rest of the world's _ready (the Interactor, the HUD) so toasts have somewhere to go.
func _finish_attach() -> void:
	var w := world
	if w == null:
		return
	if not _pending.is_empty():
		var p: Dictionary = _pending
		_pending = {}
		if p.get("player") is Dictionary and player:
			var pos: Array = p.player.position
			_place_player(Vector3(pos[0], pos[1] + 0.05, pos[2]), float(p.player.yaw))
		for d in p.get("dropped", []):
			var pick := Pickup.create(d.id, int(d.count))
			w.add_child(pick)
			pick.global_position = Vector3(d.position[0], d.position[1], d.position[2])
			pick.rotation.y = float(d.get("rotation", 0.0))
		_toast("Loaded" if p.slot != "auto" else "Continued")
		loaded.emit(p.slot)
	if _pending_note != "":
		_toast(_pending_note)
		_pending_note = ""

func _detach(w: Node3D) -> void:
	if world == w:
		world = null
		player = null

func _place_player(pos: Vector3, yaw: float) -> void:
	player.global_position = pos
	player.velocity = Vector3.ZERO
	player.reset_physics_interpolation()
	var rig := player.get_node_or_null("CameraRig") as Node3D
	if rig:
		rig.set("yaw", yaw)
		rig.global_position = pos + Vector3.UP * 1.5
		rig.reset_physics_interpolation()

## Back on your feet at the start with the respawn condition (survival.json); the pack stays.
func respawn() -> void:
	survival.respawn(Game.vitals())
	if player:
		if player.has_method("set_ragdoll"):
			player.call("set_ragdoll", false)
		var at := start_position
		var terrain := world.get_node_or_null("Terrain") as Terrain3D if world else null
		if terrain and terrain.data:
			var ground := terrain.data.get_height(at)
			if is_finite(ground):
				at.y = ground + 0.05
		_place_player(at, start_yaw)
	if autosave_enabled:
		save_game("auto")

func _physics_process(delta: float) -> void:
	if world == null:
		return
	game_time += delta
	survival.step(Game.vitals(), delta)
	quests.tick(delta)

func _process(delta: float) -> void:
	if world == null or not autosave_enabled:
		return
	_autosave_t += delta
	if _autosave_t >= AUTOSAVE_EVERY:
		_autosave_t = 0.0
		if not Game.vitals().dead:
			save_game("auto")

func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo():
		return
	if event.is_action_pressed("quicksave"):
		if save_game("quick"):
			_toast("Quicksaved")
		else:
			_toast("Can't save now")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("quickload"):
		if not has_save("quick"):
			_toast("No quicksave yet")
		elif not load_game("quick"):
			_toast("Quicksave is damaged")
		get_viewport().set_input_as_handled()

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		save_settings()
		if autosave_enabled and world and not Game.vitals().dead:
			save_game("auto")

# --- kills and loot (duck typed) ----------------------------------------------------

func _on_node_added(node: Node) -> void:
	if node.has_meta("loot_uid"):
		node.tree_exiting.connect(_on_loot_exiting.bind(node), CONNECT_ONE_SHOT)
	elif node.has_signal(&"died") and node.get(&"spawn_uid") != null:
		var argc := 0
		for s in node.get_signal_list():
			if s.name == "died":
				argc = s.args.size()
		var cb := Callable(self, "_on_enemy_died").bind(node)
		node.connect(&"died", cb.unbind(argc) if argc > 0 else cb)

func _on_enemy_died(enemy: Node) -> void:
	var uid := str(enemy.get(&"spawn_uid"))
	if uid != "" and not uid in killed:
		killed.append(uid)
	var kind: Variant = enemy.get(&"enemy_id")
	if kind is String and kind != "":
		quests.on_kill(kind)

## The UI calls this when the player opens a readable note (an item with "readable": true).
## It can start a note quest, advance a read step, and teaches found_note recipes.
func read_note(note_id: String) -> void:
	quests.read_note(note_id)

## Remembers a beast met in the wild. Called by Bestiary.track (also while the journal is
## closed); the list is saved and read back with the run.
func mark_seen(enemy_id: String) -> void:
	var id := enemy_id.strip_edges()
	if id != "" and not id in seen:
		seen.append(id)

## A new run: no quests, caps, taken loot, kills or seen beasts (the pack and vitals are the caller's).
func reset_progress() -> void:
	quests.reset()
	caps = 0
	taken.clear()
	killed.clear()
	seen.clear()
	loot_counts = {}
	game_time = 0.0

## A loot copy leaving the tree with nothing left in it was taken (not just unloaded).
func _on_loot_exiting(p: Node) -> void:
	var uid: String = p.get_meta("loot_uid")
	if int(p.get("count")) <= 0 and not uid in taken:
		taken.append(uid)
		loot_counts.erase(uid)

# --- save / load --------------------------------------------------------------------

func save_path(slot: String) -> String:
	return "%s/%s.json" % [save_dir, slot]

func has_save(slot: String) -> bool:
	return FileAccess.file_exists(save_path(slot))

## True when any of the save slots (auto, quick, slot1-3) has a file, damaged or not.
func any_save() -> bool:
	for slot in ALL_SLOTS:
		if has_save(slot):
			return true
	return false

## What a save card shows for `slot`: {slot, exists, status ("empty"|"ok"|"damaged"),
## realm, location, play_time, saved_at, version}. A corrupt file is reported as damaged,
## never moved and never an error.
func slot_info(slot: String) -> Dictionary:
	var info := {"slot": slot, "exists": false, "status": "empty", "realm": "", "location": "", "play_time": 0.0, "saved_at": "", "version": 0}
	if not _slot_ok(slot):
		return info
	var path := save_path(slot)
	if not FileAccess.file_exists(path):
		return info
	info.exists = true
	info.status = "damaged"
	var text := FileAccess.get_file_as_string(path)
	if text == "":
		return info
	var json := JSON.new()
	if json.parse(text) != OK:
		return info
	var data: Variant = json.data
	if check_save(data) != "":
		return info
	var d: Dictionary = data
	info.status = "ok"
	info.version = int(d.get("version", 0))
	for k in ["realm", "location", "saved_at"]:
		var v: Variant = d.get(k, "")
		info[k] = v if v is String else ""
	if _num(d.get("game_time")):
		info.play_time = float(d.game_time)
	return info

## Every slot in display order: autosave, the three manual slots, quicksave.
func list_slots() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for slot in ALL_SLOTS:
		out.append(slot_info(slot))
	return out

## The newest readable save (by saved_at, then file time), or "" when there is none.
func newest_slot() -> String:
	var best := ""
	var best_at := ""
	var best_mtime := -1
	for slot in ALL_SLOTS:
		var info := slot_info(slot)
		if info.status != "ok":
			continue
		var at := str(info.saved_at)
		var mtime := FileAccess.get_modified_time(save_path(slot))
		if best == "" or at > best_at or (at == best_at and mtime > best_mtime):
			best = slot
			best_at = at
			best_mtime = mtime
	return best

## Removes a slot's save (and its broken backup and progression sidecar). True if a file went.
func delete_slot(slot: String) -> bool:
	if not _slot_ok(slot):
		return false
	var path := save_path(slot)
	var removed := false
	for p in [path, path.get_basename() + ".broken.json", path.get_basename() + PROGRESS_SUFFIX]:
		if FileAccess.file_exists(p) and DirAccess.remove_absolute(p) == OK:
			removed = true
	if removed:
		slot_deleted.emit(slot)
	return removed

## The cultivator's realm from the progression tier and data/realms.json ("" when unknown).
func realm_name() -> String:
	if not _realms_loaded:
		_realms_loaded = true
		var f := FileAccess.open("res://data/realms.json", FileAccess.READ)
		var parsed = JSON.parse_string(f.get_as_text()) if f else null
		if parsed is Dictionary and parsed.get("realms") is Array:
			_realms = parsed.realms
	var prog := get_node_or_null("/root/Progression")
	if prog == null or _realms.is_empty():
		return ""
	var tier := 1
	var tv: Variant = prog.get("tier")
	if _num(tv):
		tier = maxi(1, int(tv))
	var left := tier
	for r in _realms:
		if not r is Dictionary:
			continue
		var stages: Array = r.stages if r.get("stages") is Array else []
		var n := maxi(1, stages.size())
		if left <= n:
			var nm := str(r.get("name", ""))
			var stage: Variant = stages[left - 1] if left - 1 < stages.size() else null
			return "%s · %s" % [nm, str(stage)] if stage is String and str(stage) != "" else nm
		left -= n
	var last: Variant = _realms.back()
	return str(last.get("name", "")) if last is Dictionary else ""

func _load_places() -> void:
	if _places_loaded:
		return
	_places_loaded = true
	var f := FileAccess.open("res://data/landmarks.json", FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text()) if f else null
	if data is Dictionary:
		if data.get("ruins") is Dictionary:
			for id in data.ruins:
				if data.ruins[id] is Dictionary:
					_ruin_names[str(id)] = str(data.ruins[id].get("name", ""))
		if data.get("sites") is Array:
			for s in data.sites:
				if s is Dictionary and str(s.get("name", "")) != "" and s.get("ruins") is Array:
					_site_defs.append({"name": str(s.name), "ruins": s.ruins})
	var nf := FileAccess.open("res://data/name_map.json", FileAccess.READ)
	var nm = JSON.parse_string(nf.get_as_text()) if nf else null
	if nm is Dictionary and nm.get("sites") is Dictionary:
		for k in nm.sites:
			_site_names[str(k)] = str(nm.sites[k])

func _place_display(old_name: String) -> String:
	return str(_site_names.get(old_name, old_name))

## The nearest named site (within 20 m of its ruins) or ruin (within 32 m), "" otherwise.
func location_name() -> String:
	_load_places()
	if world == null or player == null or not is_instance_valid(player):
		return ""
	var holder := world.get_node_or_null("Ruins")
	if holder == null:
		return ""
	var where := {}
	for body in holder.get_children():
		if body is Node3D:
			where[String(body.name)] = Vector2(body.global_position.x, body.global_position.z)
	var p := Vector2(player.global_position.x, player.global_position.z)
	var best_site := ""
	var best_d := 20.0
	for s in _site_defs:
		var near := INF
		for rid in s.ruins:
			if where.has(str(rid)):
				near = minf(near, p.distance_to(where[str(rid)]))
		if near < best_d:
			best_d = near
			best_site = str(s.name)
	if best_site != "":
		return _place_display(best_site)
	var best_ruin := ""
	var best_rd := 32.0
	for rid in _ruin_names:
		if where.has(rid):
			var d := p.distance_to(where[rid])
			if d < best_rd:
				best_rd = d
				best_ruin = str(_ruin_names[rid])
	return _place_display(best_ruin) if best_ruin != "" else ""

## Everything the run has changed, as plain JSON data.
func snapshot() -> Dictionary:
	var inv := Game.inventory()
	var v := Game.vitals()
	var pack := []
	for i in inv.slots.size():
		var s: Dictionary = inv.slots[i]
		if not s.is_empty():
			pack.append({"slot": i, "id": s.id, "count": s.count})
	var where: Variant = null
	if player:
		var rig := player.get_node_or_null("CameraRig")
		var p := player.global_position
		where = {"position": [p.x, p.y, p.z], "yaw": float(rig.get("yaw")) if rig else 0.0}
	elif _pending.get("player") is Dictionary:
		where = _pending.player
	var counts := loot_counts.duplicate()
	var dropped := []
	for n in get_tree().get_nodes_in_group("pickup"):
		var pk := n as Pickup
		if pk == null or pk.is_queued_for_deletion() or pk.count <= 0:
			continue
		if pk.has_meta("loot_uid"):
			var uid: String = pk.get_meta("loot_uid")
			if Loot.placed.has(uid) and pk.count != int(Loot.placed[uid].count):
				counts[uid] = pk.count
		else:
			var q := pk.global_position
			dropped.append({"id": pk.item_id, "count": pk.count, "position": [q.x, q.y, q.z], "rotation": pk.rotation.y})
	return {
		"format": FORMAT,
		"version": SAVE_VERSION,
		"saved_at": Time.get_datetime_string_from_system(true),
		"game_time": game_time,
		"realm": realm_name(),
		"location": location_name(),
		"player": where,
		"vitals": {"health": v.health, "water": v.water, "food": v.food, "radiation": v.radiation},
		"pack": pack,
		"equipped": inv.equipped.duplicate(),
		"taken": taken.duplicate(),
		"loot_counts": counts,
		"dropped": dropped,
		"killed": killed.duplicate(),
		"seen": seen.duplicate(),
		"quests": quests.to_save(),
		"caps": caps,
	}

func save_game(slot := "auto") -> bool:
	if not _slot_ok(slot) or Game.vitals().dead:
		return false
	if not write_json_atomic(save_path(slot), snapshot()):
		return false
	saved.emit(slot)
	return true

## Reads, checks and applies a save. On any problem: reports, moves the file aside, leaves
## the current game alone and returns false. With a world running, the world is rebuilt.
func load_game(slot := "auto") -> bool:
	if not _slot_ok(slot):
		return false
	var path := save_path(slot)
	if not FileAccess.file_exists(path):
		_refuse(slot, "no save in slot '%s'" % slot, false)
		return false
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK:
		_refuse(slot, "not valid JSON (line %d: %s)" % [json.get_error_line(), json.get_error_message()])
		return false
	var data: Variant = json.data
	var why := check_save(data)
	if why != "":
		_refuse(slot, why)
		return false
	data = _migrate(data)
	_apply(data, slot)
	print("GameState: loaded save '%s' (%s)" % [slot, data.get("saved_at", "?")])
	if world and world.is_inside_tree():
		get_tree().reload_current_scene()
	return true

func _refuse(slot: String, reason: String, move_aside := true) -> void:
	push_warning("GameState: save '%s' refused: %s" % [slot, reason])
	if move_aside:
		var path := save_path(slot)
		DirAccess.rename_absolute(path, path.get_basename() + ".broken.json")
		_pending_note = "Save '%s' was unreadable, starting fresh" % slot if world == null else ""
		if world:
			_toast("Save '%s' is damaged" % slot)
	load_failed.emit(slot, reason)

func _apply(d: Dictionary, slot: String) -> void:
	# quests first: restoring the pack re-checks collect steps against them
	quests.from_save(d.quests)
	caps = int(d.caps)
	var inv := Game.inventory()
	var items := Game.items()
	inv.clear()
	for e in d.pack:
		var item := items.get_item(e.id)
		var i := int(e.slot)
		if item.is_empty():
			push_warning("GameState: dropping unknown item '%s' from the save" % e.id)
			continue
		if i < inv.slots.size() and inv.slots[i].is_empty():
			inv.slots[i] = {"id": item.id, "count": clampi(int(e.count), 1, int(item.stack))}
	for kind in ["weapon", "armor"]:
		var id := str(d.equipped.get(kind, ""))
		if id != "" and inv.count_of(id) > 0 and items.get_item(id).get("category") == kind:
			inv.equipped[kind] = id
	inv.changed.emit()
	inv.equipped_changed.emit()
	var v := Game.vitals()
	v.dead = false
	for k in ["health", "water", "food", "radiation"]:
		v.set(k, clampf(float(d.vitals[k]), 0.0, 100.0))
	if v.health <= 0.0:
		survival.respawn(v)
	v.changed.emit()
	taken.assign(d.taken)
	killed.assign(d.killed)
	seen.assign(d.get("seen", []))
	loot_counts = {}
	for uid in d.loot_counts:
		loot_counts[uid] = int(d.loot_counts[uid])
	game_time = float(d.game_time)
	var dropped := []
	for e in d.dropped:
		if not items.get_item(e.id).is_empty():
			dropped.append(e)
	_pending = {"player": d.player, "dropped": dropped, "slot": slot}

## Older versions are upgraded here, one step at a time.
func _migrate(d: Dictionary) -> Dictionary:
	if int(d.version) < 2:  # 1 -> 2: quests and caps arrived, a version-1 run has none
		d.quests = {"active": {}, "done": [], "read_notes": [], "radio_t": 0.0, "radio_started": 0}
		d.caps = 0
		d.version = 2
	if int(d.version) < 3:  # 2 -> 3: seen beasts and the save card's realm/location
		d.seen = []
		d.realm = ""
		d.location = ""
		d.version = 3
	return d

## "" when the data is a save this game can load, otherwise why not.
func check_save(d: Variant) -> String:
	if not d is Dictionary:
		return "not an object"
	if d.get("format") != FORMAT:
		return "not a %s file" % FORMAT
	if not _is_whole(d.get("version")):
		return "no version"
	if int(d.version) < 1:
		return "version %d is too old" % int(d.version)
	if int(d.version) > SAVE_VERSION:
		return "version %d is from a newer game (this one reads %d)" % [int(d.version), SAVE_VERSION]
	for k in ["vitals", "equipped", "loot_counts"]:
		if not d.get(k) is Dictionary:
			return "'%s' must be an object" % k
	for k in ["pack", "taken", "killed", "dropped"]:
		if not d.get(k) is Array:
			return "'%s' must be an array" % k
	if not _num(d.get("game_time")) or float(d.game_time) < 0.0:
		return "bad game_time"
	if int(d.version) >= 2:
		var q := Quests.check_save(d.get("quests"))
		if q != "":
			return q
		if not _is_whole(d.get("caps")) or int(d.caps) < 0:
			return "bad caps"
	if int(d.version) >= 3:
		if not d.get("seen") is Array:
			return "'seen' must be an array"
		for x in d.seen:
			if not x is String or str(x) == "":
				return "'seen' must hold enemy ids"
		for k in ["realm", "location"]:
			if d.has(k) and not d[k] is String:
				return "'%s' must be a string" % k
	if d.get("player") != null:
		var p: Variant = d.player
		if not p is Dictionary or not _vec3(p.get("position"), 500.0) or not _num(p.get("yaw")):
			return "bad player position"
	for k in ["health", "water", "food", "radiation"]:
		if not _num(d.vitals.get(k)):
			return "vitals.%s must be a number" % k
	for e in d.pack:
		if not e is Dictionary or not e.get("id") is String or not _is_whole(e.get("slot")) or int(e.slot) < 0 or int(e.slot) >= Game.inventory().SLOTS or not _is_whole(e.get("count")) or int(e.count) < 1:
			return "bad pack entry %s" % str(e)
	for k in ["weapon", "armor"]:
		if not d.equipped.get(k, "") is String:
			return "equipped.%s must be a string" % k
	for k in ["taken", "killed"]:
		for x in d[k]:
			if not x is String:
				return "'%s' must hold strings" % k
	for uid in d.loot_counts:
		if not _is_whole(d.loot_counts[uid]) or int(d.loot_counts[uid]) < 1:
			return "bad loot count for %s" % uid
	for e in d.dropped:
		if not e is Dictionary or not e.get("id") is String or not _is_whole(e.get("count")) or int(e.count) < 1 or not _vec3(e.get("position"), 500.0):
			return "bad dropped entry %s" % str(e)
	return ""

func _num(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))

func _is_whole(v: Variant) -> bool:
	return _num(v) and float(v) == floorf(float(v))

func _vec3(v: Variant, limit: float) -> bool:
	return v is Array and v.size() == 3 and v.all(func(x): return _num(x) and absf(float(x)) <= limit)

func _slot_ok(slot: String) -> bool:
	return slot.is_valid_filename() and not slot.is_empty() and not "." in slot

## Writes JSON to a temp file next to `path`, checks it reads back, then renames it over
## `path`: a crash mid-write leaves the old file whole.
static func write_json_atomic(path: String, data: Variant) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var tmp := path + ".tmp"
	var text := JSON.stringify(data, "\t")
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("GameState: cannot write %s (%s)" % [tmp, error_string(FileAccess.get_open_error())])
		return false
	var ok := f.store_string(text)
	f.flush()
	f.close()
	if not ok or FileAccess.get_file_as_string(tmp) != text:
		push_error("GameState: write to %s failed" % tmp)
		DirAccess.remove_absolute(tmp)
		return false
	var err := DirAccess.rename_absolute(tmp, path)
	if err != OK:
		# some platforms refuse to rename over a file: clear the way and try once more
		DirAccess.remove_absolute(path)
		err = DirAccess.rename_absolute(tmp, path)
	if err != OK:
		push_error("GameState: cannot move %s into place (%s)" % [tmp, error_string(err)])
		return false
	return true

# --- settings ------------------------------------------------------------------------

func load_settings() -> void:
	settings = SETTINGS_DEFAULTS.duplicate()
	var cfg := ConfigFile.new()
	if cfg.load(settings_path) == OK:
		for k in SETTINGS_DEFAULTS:
			settings[k] = _clamp_setting(k, cfg.get_value("settings", k, SETTINGS_DEFAULTS[k]))
	apply_settings()

func save_settings() -> bool:
	var cfg := ConfigFile.new()
	for k in settings:
		cfg.set_value("settings", k, settings[k])
	DirAccess.make_dir_recursive_absolute(settings_path.get_base_dir())
	return cfg.save(settings_path) == OK

## Changes one setting (clamped to its range), applies it, persists it, announces it.
func set_setting(key: String, value: Variant) -> void:
	if not SETTINGS_DEFAULTS.has(key):
		push_warning("GameState: unknown setting '%s'" % key)
		return
	settings[key] = _clamp_setting(key, value)
	apply_settings()
	save_settings()
	settings_changed.emit()

func _clamp_setting(key: String, value: Variant) -> float:
	if not _num(value):
		return SETTINGS_DEFAULTS[key]
	return clampf(float(value), SETTINGS_RANGES[key][0], SETTINGS_RANGES[key][1])

## Volumes onto the audio buses that exist, FOV onto the player's camera. Mouse sensitivity
## is a multiplier for the camera rig to read from `settings`.
func apply_settings() -> void:
	for k in BUSES:
		var bus := AudioServer.get_bus_index(BUSES[k])
		if bus >= 0:
			AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(0.0001, float(settings[k]))))
	if player:
		var cam := player.get_node_or_null("CameraRig/SpringArm3D/Camera3D") as Camera3D
		if cam:
			cam.fov = float(settings.fov)

# --- feedback -------------------------------------------------------------------------

func _toast(text: String) -> void:
	var hands := player.get_node_or_null("Interactor") if player else null
	if hands and hands.has_method("show_toast"):
		hands.call("show_toast", text)

# --- cultivation realms forwarder (Progression) ---------------------------------------

signal realm_changed(info: Dictionary)

func realm_info() -> Dictionary:
	var p := get_node_or_null("/root/Progression")
	if p and p.has_method("realm_info"):
		return p.call("realm_info")
	return {}
