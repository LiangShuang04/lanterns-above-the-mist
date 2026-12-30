class_name Story
extends Node
## Loads every data/dialogue_*.json (except dialogue_test.json) and places each NPC in the
## world by site + offset, and places story notes from data/notes_story.json as glowing
## tablet props that open the DialogueUI note reader and call GameState.read_note(id).

const DIALOGUE_DIR := "res://data"
const DIALOGUE_TEST := "dialogue_test.json"
const NOTES_PATH := "res://data/notes_story.json"
const LANDMARKS_PATH := "res://data/landmarks.json"
const NOTE_REACH := 2.4
const NUDGE_MARGIN := 0.8

static var _site_cache := {}

var world: Node3D
var terrain: Terrain3D
var rects: Array[Rect2] = []
var ui: DialogueUI
var _note_props: Array[Dictionary] = []
var _prompt_layer: CanvasLayer
var _prompt: Label
var _prompt_text := ""
var _active_note: Dictionary = {}
var _player: Node3D
var _time := 0.0

## Adds a Story node to the world and returns it. Heavy work is deferred so spawn is cheap.
static func spawn(w: Node3D, t: Terrain3D, r: Array[Rect2]) -> Node:
	var story := Story.new()
	story.name = "Story"
	story.world = w
	story.terrain = t
	story.rects = r
	w.add_child(story)
	story.call_deferred("_populate")
	return story

func _populate() -> void:
	ui = DialogueUI.new()
	ui.name = "DialogueUI"
	add_child(ui)
	_load_sites()
	_spawn_dialogues()
	_spawn_notes()
	_build_prompt()
	Cinematics.install(self)

static func _sites() -> Dictionary:
	if not _site_cache.is_empty():
		return _site_cache
	if FileAccess.file_exists(LANDMARKS_PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(LANDMARKS_PATH))
		if parsed is Dictionary and parsed.get("sites") is Array:
			for s in parsed.sites:
				if s is Dictionary and s.get("name") is String and s.get("ruins") is Array and not (s.ruins as Array).is_empty():
					_site_cache[s.name] = str(s.ruins[0])
	return _site_cache

func _load_sites() -> void:
	_sites()

static func site_base(w: Node3D, site: String) -> Vector2:
	if w == null or site == "":
		return Vector2.ZERO
	var ruin_id := str(_sites().get(site, ""))
	if ruin_id == "":
		return Vector2.ZERO
	var ruin := w.get_node_or_null("Ruins/%s" % ruin_id) as Node3D
	if ruin == null:
		return Vector2.ZERO
	var p := ruin.global_position
	return Vector2(p.x, p.z)

## The world position for a dialogue's NPC: site's first ruin + offset, on the terrain,
## nudged out of the ruin footprints.
static func placement(w: Node3D, t: Terrain3D, r: Array[Rect2], data: Dictionary) -> Vector3:
	var base := Vector2.ZERO
	var site: Variant = data.get("site", null)
	if site is String and not (site as String).strip_edges().is_empty():
		base = site_base(w, site)
	var off: Variant = data.get("offset", [0.0, 0.0])
	if off is Array and (off as Array).size() >= 2:
		base += Vector2(float(off[0]), float(off[1]))
	var p := _nudge(base, r)
	var y := 0.0
	if t != null and t.data != null:
		y = t.data.get_height(Vector3(p.x, 0.0, p.y))
	return Vector3(p.x, y, p.y)

static func _nudge(p: Vector2, r: Array[Rect2]) -> Vector2:
	p.x = clampf(p.x, -56.0, 56.0)
	p.y = clampf(p.y, -56.0, 56.0)
	for pass_i in 4:
		var moved := false
		for rect in r:
			var g := rect.grow(NUDGE_MARGIN)
			if not g.has_point(p):
				continue
			var dl := p.x - g.position.x
			var dr := g.end.x - p.x
			var dt := p.y - g.position.y
			var db := g.end.y - p.y
			var m := minf(minf(dl, dr), minf(dt, db))
			if m == dl:
				p.x = g.position.x - 0.01
			elif m == dr:
				p.x = g.end.x + 0.01
			elif m == dt:
				p.y = g.position.y - 0.01
			else:
				p.y = g.end.y + 0.01
			moved = true
		if not moved:
			break
	return p

func _spawn_dialogues() -> void:
	var dir := DirAccess.open(DIALOGUE_DIR)
	if dir == null:
		return
	var files: Array = []
	for f in dir.get_files():
		if f.begins_with("dialogue_") and f.ends_with(".json") and f != DIALOGUE_TEST:
			files.append(f)
	files.sort()
	for f in files:
		var d := Dialogue.load_file("%s/%s" % [DIALOGUE_DIR, f])
		if d.is_empty():
			continue
		place_npc(world, terrain, rects, d)

static func place_npc(w: Node3D, t: Terrain3D, r: Array[Rect2], data: Dictionary) -> Npc:
	var npc := Npc.new()
	npc.setup(data)
	var parent: Node = w.get_node_or_null("Story")
	if parent == null:
		parent = w
	parent.add_child(npc)
	npc.global_position = placement(w, t, r, data)
	return npc

func _spawn_notes() -> void:
	if not FileAccess.file_exists(NOTES_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(NOTES_PATH))
	if not parsed is Array:
		return
	var read_notes: Array = []
	var st := Game.state()
	if st != null:
		var q: Variant = st.get("quests")
		if q != null:
			var rn: Variant = q.get("read_notes")
			if rn is Array:
				read_notes = rn
	var index := 0
	for note in parsed:
		if not note is Dictionary:
			continue
		var id := str(note.get("id", ""))
		if id == "":
			continue
		var site := str(note.get("site", ""))
		var base := site_base(world, site)
		var ang := float(index) * 2.399963 + 0.7
		var p := base + Vector2(cos(ang), sin(ang)) * (2.8 + 0.4 * float(index % 3))
		p = _nudge(p, rects)
		var y := 0.0
		if terrain != null and terrain.data != null:
			y = terrain.data.get_height(Vector3(p.x, 0.0, p.y))
		var prop := Node3D.new()
		prop.name = "StoryNote_%s" % id.validate_node_name()
		prop.add_to_group("story_note")
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.36, 0.025, 0.26)
		mi.mesh = box
		mi.rotation = Vector3(-1.05, 0.0, 0.0)
		var mat := StandardMaterial3D.new()
		mat.roughness = 0.7
		mi.material_override = mat
		prop.add_child(mi)
		var is_read := id in read_notes
		_paint_note(mat, is_read)
		prop.position = Vector3(p.x, y + 0.5, p.y)
		prop.rotation.y = ang + PI
		add_child(prop)
		_note_props.append({
			"node": prop,
			"mat": mat,
			"id": id,
			"title": str(note.get("title", id)),
			"text": str(note.get("text", "")),
			"read": is_read,
			"base_y": y + 0.5,
			"phase": float(index),
		})
		index += 1

func _paint_note(mat: StandardMaterial3D, is_read: bool) -> void:
	if is_read:
		mat.albedo_color = Color(0.42, 0.38, 0.30)
		mat.emission_enabled = true
		mat.emission = Color(0.75, 0.62, 0.42)
		mat.emission_energy_multiplier = 0.10
	else:
		mat.albedo_color = Color(0.82, 0.72, 0.52)
		mat.emission_enabled = true
		mat.emission = Color(1.0, 0.78, 0.45)
		mat.emission_energy_multiplier = 0.9

func _build_prompt() -> void:
	_prompt_layer = CanvasLayer.new()
	_prompt_layer.name = "StoryPrompt"
	_prompt_layer.layer = 5
	add_child(_prompt_layer)
	var root := UiRoot.on(_prompt_layer)
	_prompt = Label.new()
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.anchor_left = 0.0
	_prompt.anchor_right = 1.0
	_prompt.anchor_top = 0.64
	_prompt.anchor_bottom = 0.64
	_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt.add_theme_font_size_override("font_size", 17)
	_prompt.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	_prompt.add_theme_constant_override("shadow_offset_y", 2)
	root.add_child(_prompt)

func _find_player() -> Node3D:
	if not is_inside_tree():
		return null
	var p := get_tree().get_first_node_in_group("player") as Node3D
	if p == null:
		p = get_tree().root.find_child("Player", true, false) as Node3D
	return p

func _ui_open() -> bool:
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

func _note_available(entry: Dictionary) -> bool:
	if _ui_open() or _player_target() or _player == null or not is_instance_valid(_player):
		return false
	var node: Node3D = entry.get("node")
	if node == null or not is_instance_valid(node):
		return false
	var to := _player.global_position - node.global_position
	to.y = 0.0
	if to.length() > NOTE_REACH:
		return false
	return _in_front_of_camera(node.global_position)

func _process(delta: float) -> void:
	if _player == null or not is_instance_valid(_player):
		_player = _find_player()
	_time += delta
	for entry in _note_props:
		var node: Node3D = entry.get("node")
		if node == null or not is_instance_valid(node):
			continue
		node.position.y = float(entry.get("base_y", 0.0)) + sin(_time * 1.6 + float(entry.get("phase", 0.0))) * 0.035
		node.rotation.y += delta * 0.35
	var best: Dictionary = {}
	var best_d := NOTE_REACH + 0.01
	for entry in _note_props:
		if not _note_available(entry):
			continue
		var node: Node3D = entry.get("node")
		var to := _player.global_position - node.global_position
		to.y = 0.0
		var d := to.length()
		if d < best_d:
			best_d = d
			best = entry
	_active_note = best
	var text := ("[E]  Read %s" % str(_active_note.get("title", ""))) if not _active_note.is_empty() else ""
	if text != _prompt_text and _prompt != null:
		_prompt_text = text
		_prompt.text = text

func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("interact"):
		return
	if _active_note.is_empty() or not _note_available(_active_note):
		return
	if ui == null:
		return
	get_viewport().set_input_as_handled()
	var entry := _active_note
	_active_note = {}
	ui.show_note(str(entry.get("title", "")), str(entry.get("text", "")))
	var id := str(entry.get("id", ""))
	var st := Game.state()
	if st != null and st.has_method("read_note"):
		st.call("read_note", id)
	entry["read"] = true
	var mat: Variant = entry.get("mat")
	if mat is StandardMaterial3D:
		_paint_note(mat, true)
	if _prompt != null:
		_prompt_text = ""
		_prompt.text = ""
