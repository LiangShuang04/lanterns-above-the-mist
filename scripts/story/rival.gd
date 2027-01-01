class_name Rival
extends Node
## Story 004: Pei Hanlu of Cranecliff Pavilion, an optional rival duel.
## Installed under Story (Story._populate). Everything about the enemy node itself is
## duck-typed (enemy_id / spawn_uid in group "enemy", is_waiting / is_fighting /
## is_yielded / start_duel / challenge_radius, signals duel_started / duel_yielded) so
## this node is safe when the enemies branch is absent or a test stub stands in for it.
## Adds:
## - challenge notes at two named sites (data/dialogue_pei_hanlu.json "notes", own
##   "rival_note" group so story note counts and targeting are untouched); they appear
##   only once a Pei Hanlu enemy is in the world (group "enemy", enemy_id "pei_hanlu");
## - every rival note uses Story.make_note_prop (same look as story notes, no glow ring
##   or turning), resting on its small stone;
## - a short talk just beyond challenge_radius while Pei Hanlu waits (accept the duel or
##   walk away), with different words once the player has lost or broken off a bout;
## - a spare / take-the-token choice after they yield, with a planted blade or a forfeit
##   slip left at the duel site and a readable note, all remembered in the saved quest
##   flags (Game.state().read_note), so a yield left unchosen can still be chosen later.

const DATA_PATH := "res://data/dialogue_pei_hanlu.json"
const ENEMY_ID := "pei_hanlu"
const SPAWN_UID := "planned_pei_hanlu#0"
const FLAG_SPARED := "pei_hanlu_spared"
const FLAG_TOKEN := "pei_hanlu_token_taken"
const FLAG_LOST := "pei_hanlu_lost_once"
const FLAG_ACCEPT := "pei_hanlu_duel_accept"
const ITEM_TOKEN := "tarnished_brass_candlestick"
const NOTE_TITLE_SPARED := "A Crane's Farewell"
const NOTE_TITLE_TOKEN := "Pavilion Forfeit Slip"
const NOTE_REACH := 2.2
const TALK_MARGIN := 0.15
const TALK_BAND := 2.6
const YIELD_BAND := 2.4
const FALLBACK_RADIUS := 4.5
const SITE_MARGIN := 4.5
const NOTE_CLEAR := 4.5
const SEARCH_RADII := [4.6, 5.6, 6.6, 3.9, 7.6]
const SEARCH_STEPS := 16
const PROMPT_Y := 0.68
const MARK_OFFSET := Vector3(1.7, 0.0, 1.1)
## Clear-spot search limits: a mark or note stays within 5 m of the duel site.
const MARK_SEARCH_RADIUS := 2.6
const NOTE_SEARCH_RADIUS := 2.5

var story: Node
var world: Node3D
var terrain: Terrain3D
var rects: Array[Rect2] = []
var data: Dictionary = {}
var prompt_label: Label

var _notes: Array[Dictionary] = []
var _outcome_notes: Array[Dictionary] = []
var _challenge_spawned := false
var _enemy: Node3D
var _enemy_connected := false
var _player: Node3D
var _prompt_layer: CanvasLayer
var _prompt_text := ""
var _active_note: Dictionary = {}
var _was_fighting := false
var _pending_duel := false
var _runner: Dialogue
var _marks: Dictionary = {}
var _site_cache := Vector3.ZERO
var _site_known := false
var _local_flags: Dictionary = {}
var _time := 0.0

static func install(story_node: Node) -> Rival:
	if story_node == null:
		return null
	var existing := story_node.get_node_or_null("Rival") as Rival
	if existing != null:
		return existing
	var rival := Rival.new()
	rival.name = "Rival"
	rival.story = story_node
	story_node.add_child(rival)
	return rival

func _ready() -> void:
	if story != null and is_instance_valid(story):
		world = story.get("world") as Node3D
		terrain = story.get("terrain") as Terrain3D
		var rv: Variant = story.get("rects")
		if rv is Array:
			for r in (rv as Array):
				if r is Rect2:
					rects.append(r as Rect2)
	_load_data()
	_build_prompt()

func _load_data() -> void:
	data = {}
	if not FileAccess.file_exists(DATA_PATH):
		push_warning("Rival: missing %s" % DATA_PATH)
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	if not parsed is Dictionary:
		push_warning("Rival: %s is not a JSON object" % DATA_PATH)
		return
	data = parsed
	for entry in _note_entries():
		if entry is Dictionary and not str((entry as Dictionary).get("site", "")).is_empty():
			_outcome_notes.append(entry)

func _note_entries() -> Array:
	var v: Variant = data.get("notes", [])
	return v if v is Array else []

func _note_def(id: String) -> Dictionary:
	for entry in _note_entries():
		if entry is Dictionary and str((entry as Dictionary).get("id", "")) == id:
			return entry
	return {}

func challenge_note_ids() -> Array[String]:
	var out: Array[String] = []
	var defs := {}
	for entry in _note_entries():
		if entry is Dictionary and not str((entry as Dictionary).get("site", "")).is_empty():
			defs[str((entry as Dictionary).get("id", ""))] = true
	for entry in _notes:
		var id := str(entry.get("id", ""))
		if defs.has(id):
			out.append(id)
	return out

func note_ids() -> Array[String]:
	var out: Array[String] = []
	for entry in _notes:
		out.append(str(entry.get("id", "")))
	return out

func note_node(id: String) -> Node3D:
	for entry in _notes:
		if str(entry.get("id", "")) == id:
			var n: Variant = entry.get("node")
			if n is Node3D and is_instance_valid(n):
				return n as Node3D
	return null

func outcome_note_id(flag: String) -> String:
	if flag == FLAG_SPARED:
		return "pei_hanlu_note_spared"
	if flag == FLAG_TOKEN:
		return "pei_hanlu_note_token"
	return ""

func marker_for(flag: String) -> Node3D:
	var m: Variant = _marks.get(flag, null)
	if m is Node3D and is_instance_valid(m):
		return m as Node3D
	return null

func active_note_id() -> String:
	return str(_active_note.get("id", ""))

# ---------------------------------------------------------------- notes

func _is_flag_set(flag: String) -> bool:
	if _local_flags.has(flag):
		return true
	var st := Game.state()
	if st == null:
		return false
	var q: Variant = st.get("quests")
	if q == null:
		return false
	var rn: Variant = q.get("read_notes")
	return rn is Array and flag in (rn as Array)

func _persist_flag(flag: String) -> void:
	_local_flags[flag] = true
	var st := Game.state()
	if st != null and st.has_method("read_note"):
		st.call("read_note", flag)

func _forget_transient_flag(flag: String) -> void:
	_local_flags.erase(flag)
	var st := Game.state()
	if st == null:
		return
	var q: Variant = st.get("quests")
	if q == null:
		return
	var rn: Variant = q.get("read_notes")
	if rn is Array:
		(rn as Array).erase(flag)

func _ground_y(x: float, z: float) -> float:
	if terrain != null and terrain.data != null:
		return terrain.data.get_height(Vector3(x, 0.0, z))
	return 0.0

func _near_other(spot: Vector2, ignore_id: String) -> bool:
	for entry in _notes:
		if str(entry.get("id", "")) == ignore_id:
			continue
		var n: Variant = entry.get("node")
		if n is Node3D and is_instance_valid(n):
			var p := (n as Node3D).global_position
			if Vector2(p.x, p.z).distance_to(spot) < NOTE_CLEAR:
				return true
	if not is_inside_tree():
		return false
	for group in ["npc", "story_note"]:
		for n in get_tree().get_nodes_in_group(group):
			if not n is Node3D:
				continue
			var p := (n as Node3D).global_position
			if Vector2(p.x, p.z).distance_to(spot) < NOTE_CLEAR:
				return true
	return false

func _spot_for_site(site: String, index: int) -> Vector2:
	var base := Story.site_base(world, site)
	var pref := 0.8 + float(index) * 2.1
	for radius in SEARCH_RADII:
		for k in SEARCH_STEPS:
			var ang := pref + float(k) * TAU / float(SEARCH_STEPS)
			var c := base + Vector2(cos(ang), sin(ang)) * float(radius)
			if absf(c.x) > 56.0 or absf(c.y) > 56.0:
				continue
			if _near_other(c, ""):
				continue
			var h0 := _ground_y(c.x, c.y)
			var flat := true
			for d in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
				if absf(_ground_y(c.x + d.x, c.y + d.y) - h0) > 0.7:
					flat = false
					break
			if not flat:
				continue
			var pos := Vector3(c.x, h0, c.y)
			if world != null and bool(Story.clear_spot(world, pos).get("ok", true)):
				return c
	return base + Vector2(cos(pref), sin(pref)) * SITE_MARGIN

func _spawn_challenge_notes() -> void:
	if _challenge_spawned:
		return
	_challenge_spawned = true
	var index := 0
	for entry in _note_entries():
		if not entry is Dictionary:
			continue
		var e := entry as Dictionary
		var site := str(e.get("site", ""))
		if site.is_empty():
			continue
		var id := str(e.get("id", ""))
		if id == "" or note_node(id) != null:
			continue
		var spot := _spot_for_site(site, index)
		var y := _ground_y(spot.x, spot.y)
		_place_note(e, Vector3(spot.x, y, spot.y), Story.NOTE_LIFT, index)
		index += 1

## Challenge notes wait for the rival: Pei Hanlu's enemy must exist in group "enemy".
func _ensure_challenge_notes() -> void:
	if _challenge_spawned:
		return
	if _find_enemy() == null:
		return
	_spawn_challenge_notes()

func _place_note(entry: Dictionary, at: Vector3, lift: float, phase: int) -> Node3D:
	var id := str(entry.get("id", ""))
	var read := _is_flag_set(id)
	var prop_data := Story.make_note_prop(id, read, "rival_note", "RivalNote_")
	var prop: Node3D = prop_data["node"]
	var mats: Array[StandardMaterial3D] = prop_data["mats"]
	var pos := at + Vector3(0.0, lift, 0.0)
	add_child(prop)
	prop.global_position = pos
	prop.rotation.y = phase * 1.3 + 0.4
	_notes.append({
		"node": prop,
		"mats": mats,
		"id": id,
		"title": str(entry.get("title", id)),
		"text": str(entry.get("text", "")),
	})
	return prop

func _mark_note_read(entry: Dictionary) -> void:
	entry["read"] = true
	var mats: Variant = entry.get("mats", [])
	if mats is Array:
		for mat in (mats as Array):
			if mat is StandardMaterial3D:
				Story.paint_note(mat as StandardMaterial3D, true)

func _note_offset(flag: String) -> Vector3:
	return Vector3(-1.3, 0.0, 1.6) if flag == FLAG_SPARED else Vector3(1.9, 0.0, -1.4)

func _place_note_clear(entry: Dictionary, preferred: Vector2, phase: int, extra: Array[AABB]) -> Node3D:
	var id := str(entry.get("id", ""))
	var read := _is_flag_set(id)
	var prop_data := Story.make_note_prop(id, read, "rival_note", "RivalNote_")
	var prop: Node3D = prop_data["node"]
	var mats: Array[StandardMaterial3D] = prop_data["mats"]
	var yaw := float(phase) * 1.3 + 0.4
	var box := QuestOutcomes.local_aabb(prop)
	var xf := QuestOutcomes.place_transform(world, terrain, preferred, box, yaw, NOTE_SEARCH_RADIUS, 0.0, extra)
	var at := Vector3(xf.origin.x, _ground_y(xf.origin.x, xf.origin.z), xf.origin.z)
	add_child(prop)
	prop.global_position = at + Vector3(0.0, Story.NOTE_LIFT, 0.0)
	prop.rotation.y = yaw
	_notes.append({
		"node": prop,
		"mats": mats,
		"id": id,
		"title": str(entry.get("title", id)),
		"text": str(entry.get("text", "")),
	})
	return prop

func _spawn_outcome_note(flag: String, site: Vector3) -> Node3D:
	var id := outcome_note_id(flag)
	if id == "":
		return null
	var existing := note_node(id)
	if existing != null:
		return existing
	var entry := _note_def(id)
	if entry.is_empty():
		return null
	var off := _note_offset(flag)
	var preferred := Vector2(site.x + off.x, site.z + off.z)
	var extra: Array[AABB] = []
	var mark := marker_for(flag)
	if mark != null:
		extra.append(QuestOutcomes.transformed_aabb(QuestOutcomes.local_aabb(mark), mark.global_transform))
	return _place_note_clear(entry, preferred, _notes.size(), extra)

# ---------------------------------------------------------------- outcome marks

func _duel_site() -> Vector3:
	if _site_known:
		return _site_cache
	if _enemy != null and is_instance_valid(_enemy):
		_site_cache = _enemy.global_position
		_site_known = true
		return _site_cache
	return Vector3.ZERO

func _spawn_outcome_mark(flag: String, site: Vector3) -> Node3D:
	var existing := marker_for(flag)
	if existing != null:
		return existing
	if flag != FLAG_SPARED and flag != FLAG_TOKEN:
		return null
	var mark := Node3D.new()
	mark.name = "RivalMarkSpared" if flag == FLAG_SPARED else "RivalMarkToken"
	mark.add_to_group("rival_mark")
	mark.add_to_group("rival_mark_spared" if flag == FLAG_SPARED else "rival_mark_token")
	add_child(mark)
	var kind := "rival_spared" if flag == FLAG_SPARED else "rival_token"
	if not QuestOutcomes.attach_model(mark, kind):
		if flag == FLAG_SPARED:
			_build_spared_mark(mark)
		else:
			_build_token_mark(mark)
	var box := QuestOutcomes.local_aabb(mark)
	var preferred := Vector2(site.x + MARK_OFFSET.x, site.z + MARK_OFFSET.z)
	mark.global_transform = QuestOutcomes.place_transform(world, terrain, preferred, box, 0.0, MARK_SEARCH_RADIUS, 0.0)
	_marks[flag] = mark
	return mark

func _mesh_part(parent: Node3D, mesh: Mesh, pos: Vector3, color: Color, metal := 0.0, rough := 0.8, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation = rot
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = metal
	mat.roughness = rough
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(mi)
	return mi

func _build_spared_mark(mark: Node3D) -> void:
	var steel := Color.html("#c9cfd2")
	var teal := Color.html("#19a59b")
	var ivory := Color.html("#f4eedc")
	var wood := Color.html("#5a4330")
	var blade := BoxMesh.new()
	blade.size = Vector3(0.065, 1.0, 0.018)
	_mesh_part(mark, blade, Vector3(0.0, 0.52, 0.0), steel, 0.85, 0.35, Vector3(0.0, 0.0, 0.10))
	var guard := BoxMesh.new()
	guard.size = Vector3(0.26, 0.04, 0.04)
	_mesh_part(mark, guard, Vector3(-0.055, 1.02, 0.0), wood, 0.0, 0.7)
	var grip := CylinderMesh.new()
	grip.top_radius = 0.02
	grip.bottom_radius = 0.024
	grip.height = 0.24
	_mesh_part(mark, grip, Vector3(-0.10, 1.16, 0.0), wood, 0.0, 0.75, Vector3(0.0, 0.0, 0.10))
	var ribbon := BoxMesh.new()
	ribbon.size = Vector3(0.045, 0.32, 0.012)
	_mesh_part(mark, ribbon, Vector3(0.10, 0.88, 0.04), teal, 0.0, 0.6, Vector3(0.2, 0.0, -0.45))
	var crane := PrismMesh.new()
	crane.size = Vector3(0.18, 0.11, 0.12)
	_mesh_part(mark, crane, Vector3(0.12, 1.05, 0.05), ivory, 0.0, 0.7, Vector3(0.0, 0.4, -0.25))
	var crane_tip := PrismMesh.new()
	crane_tip.size = Vector3(0.10, 0.12, 0.06)
	_mesh_part(mark, crane_tip, Vector3(0.17, 1.14, 0.05), teal, 0.0, 0.6, Vector3(0.0, 0.4, -0.6))

func _build_token_mark(mark: Node3D) -> void:
	var stone := Color.html("#77746c")
	var teal := Color.html("#19a59b")
	var brass := Color.html("#b08d3f")
	var paper := Color.html("#e8dfc6")
	var base := BoxMesh.new()
	base.size = Vector3(0.42, 0.30, 0.36)
	_mesh_part(mark, base, Vector3(0.0, 0.15, 0.0), stone, 0.0, 0.9, Vector3(0.0, 0.35, 0.06))
	var top := BoxMesh.new()
	top.size = Vector3(0.24, 0.14, 0.22)
	_mesh_part(mark, top, Vector3(0.04, 0.36, 0.02), stone.lightened(0.12), 0.0, 0.9, Vector3(0.0, 0.15, -0.08))
	var cord := CylinderMesh.new()
	cord.top_radius = 0.012
	cord.bottom_radius = 0.014
	cord.height = 0.72
	_mesh_part(mark, cord, Vector3(-0.18, 0.33, 0.12), teal, 0.0, 0.65, Vector3(0.0, 0.0, 0.38))
	var ring := TorusMesh.new()
	ring.inner_radius = 0.045
	ring.outer_radius = 0.068
	_mesh_part(mark, ring, Vector3(0.04, 0.45, 0.02), brass, 0.8, 0.4, Vector3(PI * 0.5, 0.0, 0.2))
	var slip := BoxMesh.new()
	slip.size = Vector3(0.16, 0.012, 0.22)
	_mesh_part(mark, slip, Vector3(0.20, 0.445, 0.10), paper, 0.0, 0.85, Vector3(0.05, 0.3, 0.02))

func _apply_outcome(flag: String) -> void:
	if flag != FLAG_SPARED and flag != FLAG_TOKEN:
		return
	var site := _duel_site()
	if site != Vector3.ZERO:
		_spawn_outcome_mark(flag, site)
		_spawn_outcome_note(flag, site)

func _apply_outcome_from_flags() -> void:
	if _is_flag_set(FLAG_SPARED):
		_apply_outcome(FLAG_SPARED)
	elif _is_flag_set(FLAG_TOKEN):
		_apply_outcome(FLAG_TOKEN)

# ---------------------------------------------------------------- enemy

func _find_enemy() -> Node3D:
	if not is_inside_tree():
		return null
	for n in get_tree().get_nodes_in_group("enemy"):
		if not n is Node3D:
			continue
		var eid: Variant = n.get("enemy_id")
		var uid: Variant = n.get("spawn_uid")
		if (eid is String and eid == ENEMY_ID) or (uid is String and uid == SPAWN_UID):
			return n as Node3D
	return null

func _enemy_state() -> String:
	if _enemy == null or not is_instance_valid(_enemy):
		return "none"
	if _enemy.has_method("is_yielded") and bool(_enemy.call("is_yielded")):
		return "yielded"
	if _enemy.has_method("is_fighting") and bool(_enemy.call("is_fighting")):
		return "fighting"
	if _enemy.has_method("is_waiting") and bool(_enemy.call("is_waiting")):
		return "waiting"
	return "none"

func _challenge_radius() -> float:
	if _enemy != null and is_instance_valid(_enemy) and _enemy.has_method("challenge_radius"):
		var r := float(_enemy.call("challenge_radius"))
		if r > 0.1:
			return r
	return FALLBACK_RADIUS

func _connect_enemy(e: Node3D) -> void:
	if _enemy != null and is_instance_valid(_enemy):
		if e == _enemy and _enemy_connected:
			return
		if _enemy.has_signal("duel_started") and _enemy.is_connected("duel_started", _on_duel_started):
			_enemy.disconnect("duel_started", _on_duel_started)
		if _enemy.has_signal("duel_yielded") and _enemy.is_connected("duel_yielded", _on_duel_yielded):
			_enemy.disconnect("duel_yielded", _on_duel_yielded)
	_enemy = e
	_enemy_connected = false
	if e == null:
		return
	if e.has_signal("duel_started") and not e.is_connected("duel_started", _on_duel_started):
		e.connect("duel_started", _on_duel_started)
	if e.has_signal("duel_yielded") and not e.is_connected("duel_yielded", _on_duel_yielded):
		e.connect("duel_yielded", _on_duel_yielded)
	_enemy_connected = true
	if not _site_known:
		_site_cache = e.global_position
		_site_known = true
	var st := _enemy_state()
	_was_fighting = st == "fighting"
	if st == "yielded":
		_apply_outcome_from_flags()

func _sync_enemy() -> void:
	var e := _find_enemy()
	if e != _enemy:
		_connect_enemy(e)
		return
	if _enemy == null or not is_instance_valid(_enemy):
		return
	var st := _enemy_state()
	if _was_fighting and st == "waiting":
		_persist_flag(FLAG_LOST)
	_was_fighting = st == "fighting"
	if st == "yielded":
		_apply_outcome_from_flags()

func _on_duel_started(_enemy_node: Variant = null) -> void:
	_was_fighting = true

func _on_duel_yielded(enemy_node: Variant = null) -> void:
	_was_fighting = false
	if enemy_node is Node3D:
		_site_cache = (enemy_node as Node3D).global_position
		_site_known = true
	if _is_flag_set(FLAG_SPARED) or _is_flag_set(FLAG_TOKEN):
		_apply_outcome_from_flags()

# ---------------------------------------------------------------- talk and prompt

func enemy_state() -> String:
	return _enemy_state()

func talk_node_id() -> String:
	if _enemy_state() == "yielded":
		if _is_flag_set(FLAG_SPARED):
			return "after_spare"
		if _is_flag_set(FLAG_TOKEN):
			return "after_token"
		return "yield_choice"
	if _is_flag_set(FLAG_LOST):
		return "hail_return"
	return "hail"

func _flat_distance(a: Vector3, b: Vector3) -> float:
	var d := a - b
	d.y = 0.0
	return d.length()

func _ui() -> DialogueUI:
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group("dialogue_ui") as DialogueUI

func _ui_open() -> bool:
	var ui := _ui()
	return ui != null and ui.is_open()

func _player_target() -> bool:
	if _player == null or not is_instance_valid(_player):
		return false
	var it := _player.get_node_or_null("Interactor")
	return it != null and it.get("target") != null

func _in_front_of_camera(at: Vector3) -> bool:
	if not is_inside_tree():
		return false
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return true
	var to := (at + Vector3.UP * 1.0) - cam.global_position
	if to.length_squared() < 0.001:
		return true
	return (-cam.global_transform.basis.z).dot(to.normalized()) > 0.05

func _story_note_active() -> bool:
	if story == null or not is_instance_valid(story):
		return false
	var an: Variant = story.get("_active_note")
	return an is Dictionary and not (an as Dictionary).is_empty()

func talk_available() -> bool:
	if data.is_empty() or _enemy == null or not is_instance_valid(_enemy):
		return false
	if _player == null or not is_instance_valid(_player):
		return false
	if _ui_open() or _player_target():
		return false
	var st := _enemy_state()
	var d := _flat_distance(_player.global_position, _enemy.global_position)
	var r := _challenge_radius()
	if st == "waiting":
		return d > r + TALK_MARGIN and d <= r + TALK_BAND
	if st == "yielded":
		return d <= r + YIELD_BAND
	return false

func _note_available(entry: Dictionary) -> bool:
	if _ui_open() or _player_target() or _player == null or not is_instance_valid(_player):
		return false
	if _story_note_active():
		return false
	var node: Variant = entry.get("node")
	if not node is Node3D or not is_instance_valid(node):
		return false
	var to := _player.global_position - (node as Node3D).global_position
	to.y = 0.0
	if to.length() > NOTE_REACH:
		return false
	return _in_front_of_camera((node as Node3D).global_position)

func _build_prompt() -> void:
	_prompt_layer = CanvasLayer.new()
	_prompt_layer.name = "RivalPrompt"
	_prompt_layer.layer = 5
	add_child(_prompt_layer)
	var root := UiRoot.on(_prompt_layer)
	prompt_label = Label.new()
	prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	prompt_label.anchor_left = 0.0
	prompt_label.anchor_right = 1.0
	prompt_label.anchor_top = PROMPT_Y
	prompt_label.anchor_bottom = PROMPT_Y
	prompt_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	prompt_label.add_theme_font_size_override("font_size", 17)
	prompt_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	prompt_label.add_theme_constant_override("shadow_offset_y", 2)
	root.add_child(prompt_label)

func _find_player() -> Node3D:
	if not is_inside_tree():
		return null
	var p := get_tree().get_first_node_in_group("player") as Node3D
	if p == null:
		p = get_tree().root.find_child("Player", true, false) as Node3D
	return p

func _update_prompt() -> void:
	var text := ""
	if not _active_note.is_empty():
		text = "[E]  Read %s" % str(_active_note.get("title", ""))
	elif talk_available():
		if _enemy_state() == "yielded":
			text = "[E]  Speak to Pei Hanlu"
		else:
			text = "[E]  Hail Pei Hanlu"
	if text != _prompt_text:
		_prompt_text = text
		if prompt_label != null:
			prompt_label.text = text

func _process(delta: float) -> void:
	_time += delta
	if _player == null or not is_instance_valid(_player):
		_player = _find_player()
	_sync_enemy()
	_ensure_challenge_notes()
	var best: Dictionary = {}
	var best_d := NOTE_REACH + 0.01
	for entry in _notes:
		if not _note_available(entry):
			continue
		var node: Variant = entry.get("node")
		if not node is Node3D:
			continue
		var d := _flat_distance(_player.global_position, (node as Node3D).global_position)
		if d < best_d:
			best_d = d
			best = entry
	_active_note = best
	_update_prompt()

func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("interact"):
		return
	if Game.vitals().dead:
		return
	if _ui_open():
		return
	if not _active_note.is_empty() and _note_available(_active_note):
		get_viewport().set_input_as_handled()
		var entry := _active_note
		_active_note = {}
		var ui := _ui()
		if ui == null:
			return
		ui.show_note(str(entry.get("title", "")), str(entry.get("text", "")))
		var id := str(entry.get("id", ""))
		var st := Game.state()
		if st != null and st.has_method("read_note"):
			st.call("read_note", id)
		_local_flags[id] = true
		_mark_note_read(entry)
		if _prompt_text != "":
			_prompt_text = ""
			if prompt_label != null:
				prompt_label.text = ""
		return
	if talk_available():
		get_viewport().set_input_as_handled()
		open_talk()

func open_talk() -> void:
	var ui := _ui()
	if ui == null or data.is_empty():
		return
	var node_id := talk_node_id()
	var d: Dictionary = data.duplicate(true)
	d["start"] = [{"node": node_id}]
	_runner = null
	ui.open(null, d)
	if ui.runner != null:
		_runner = ui.runner
		if not _runner.flag_set.is_connected(_on_dialogue_flag):
			_runner.flag_set.connect(_on_dialogue_flag)
	if not ui.closed.is_connected(_on_dialogue_closed):
		ui.closed.connect(_on_dialogue_closed)
	_prompt_text = ""
	if prompt_label != null:
		prompt_label.text = ""

func _on_dialogue_flag(flag: String) -> void:
	_local_flags[flag] = true
	if flag == FLAG_ACCEPT:
		_pending_duel = true
	elif flag == FLAG_SPARED or flag == FLAG_TOKEN:
		_apply_outcome(flag)

func _on_dialogue_closed() -> void:
	_runner = null
	var start_duel := _pending_duel
	_pending_duel = false
	if _is_flag_set(FLAG_ACCEPT):
		_forget_transient_flag(FLAG_ACCEPT)
	if start_duel:
		if _enemy != null and is_instance_valid(_enemy) and _enemy_state() == "waiting":
			if _enemy.has_method("start_duel"):
				_enemy.call("start_duel")
				_was_fighting = true

func open_note(id: String) -> bool:
	var entry: Dictionary = {}
	for e in _notes:
		if str(e.get("id", "")) == id:
			entry = e
			break
	if entry.is_empty():
		return false
	var ui := _ui()
	if ui == null:
		return false
	ui.show_note(str(entry.get("title", "")), str(entry.get("text", "")))
	var st := Game.state()
	if st != null and st.has_method("read_note"):
		st.call("read_note", id)
	_local_flags[id] = true
	_mark_note_read(entry)
	return true
