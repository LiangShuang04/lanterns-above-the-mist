class_name Story
extends Node
## Loads every data/dialogue_*.json (except dialogue_test.json) and places each NPC in the
## world by site + offset, and places story notes from data/notes_story.json as glowing
## tablet props that open the DialogueUI note reader and call GameState.read_note(id).
## The ninth lantern inscription also offers the relight / let-it-rest choice
## (data/dialogue_ninth_lantern.json) once the Unstruck Bell has fallen.

const DIALOGUE_DIR := "res://data"
const DIALOGUE_TEST := "dialogue_test.json"
const RIVAL_DIALOGUE := "dialogue_pei_hanlu.json"
const NINTH_DIALOGUE := "dialogue_ninth_lantern.json"
const LANTERN_DIALOGUE_PATH := "res://data/dialogue_ninth_lantern.json"
const NOTES_PATH := "res://data/notes_story.json"
const QUESTS_PATH := "res://data/quests.json"
const LANTERN_NOTE := "note_ninth_lantern"
const LANTERN_QUEST := "q_main_unstruck_bell"
const LANTERN_CHOICE_FLAGS := ["lantern_choice_relight", "lantern_choice_rest"]
const LANDMARKS_PATH := "res://data/landmarks.json"
const NOTE_REACH := 2.4
const NUDGE_MARGIN := 0.8
const MAP_SYNC_EVERY := 0.25
const NPC_MAP_TYPE := "note"
const CLEAR_RADIUS := 1.0
const CLEAR_FRONT := 3.0
const FRONT_HEIGHTS := [0.9, 1.3, 1.7]
const SEARCH_RADII := [0.0, 1.0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0]
const MOTE_COUNT := 3
const MOTE_PERIOD := 5.0
const MOTE_RADIUS := 0.24
const MOTE_VIEW := 15.0
const MOTE_VIEW_FADE := 3.0
const NOTE_LIFT := 0.5
const NOTE_REST_HEIGHT := 0.52
const NOTE_REST_TOP_RADIUS := 0.13
const NOTE_REST_BOTTOM_RADIUS := 0.19
const NOTE_REST_SIDES := 8
const NOTE_REST_BACK := 0.03
const NOTE_REST_Y := 0.01
const NOTE_REST_COLOR := Color(0.46, 0.45, 0.42)

static var _site_cache := {}
static var _mote_tex: ImageTexture
static var _mote_mesh: QuadMesh
static var _mote_mat: StandardMaterial3D
static var _mote_process: ParticleProcessMaterial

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
var _npcs: Array[Npc] = []
var _map_data: Node
var _map_marks := {}
var _map_t := 0.0
var _pending_lantern_choice := false
var _lantern_data: Dictionary = {}
var _note_quests: Dictionary = {}
var _outcomes: QuestOutcomes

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
	if is_inside_tree():
		# let the physics space pick up the world's ruin/rock colliders before placing NPCs
		await get_tree().physics_frame
	if not is_inside_tree():
		return
	ui = DialogueUI.new()
	ui.name = "DialogueUI"
	add_child(ui)
	ui.closed.connect(_on_ui_closed)
	_lantern_data = Dialogue.load_file(LANTERN_DIALOGUE_PATH)
	_load_sites()
	_load_note_quests()
	_spawn_dialogues()
	_spawn_notes()
	_spawn_outcomes()
	_build_prompt()
	_sync_map_markers()
	Cinematics.install(self)
	NpcBarks.install(self)
	Rival.install(self)
	NpcRoutine.install(self)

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

## Quests whose data entry carries "start_story_note" begin when that world note is read.
func _load_note_quests() -> void:
	_note_quests.clear()
	if not FileAccess.file_exists(QUESTS_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(QUESTS_PATH))
	if not parsed is Array:
		return
	for q in (parsed as Array):
		if not q is Dictionary:
			continue
		var note_id: Variant = (q as Dictionary).get("start_story_note", null)
		if not note_id is String or str(note_id) == "":
			continue
		var qid := str((q as Dictionary).get("id", ""))
		if qid == "":
			continue
		var key := str(note_id)
		if not _note_quests.has(key):
			_note_quests[key] = []
		(_note_quests[key] as Array).append(qid)

func _start_quests_for_note(st: Node, note_id: String) -> void:
	if st == null or not _note_quests.has(note_id):
		return
	var q: Variant = st.get("quests")
	if q == null or not q.has_method("start"):
		return
	for qid in (_note_quests[note_id] as Array):
		q.call("start", str(qid))

func _spawn_outcomes() -> void:
	if _outcomes != null and is_instance_valid(_outcomes):
		return
	_outcomes = QuestOutcomes.new()
	_outcomes.name = "QuestOutcomes"
	add_child(_outcomes)
	_outcomes.setup(world, terrain, rects)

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

static func _is_terrain(w: Node3D, col: Variant) -> bool:
	if col == null:
		return false
	var tn := w.get_node_or_null("Terrain") if w != null else null
	if col == tn:
		return true
	if col is Terrain3D:
		return true
	if col is Node and tn != null and (col as Node).is_ancestor_of(tn):
		return true
	return false

## Real-collision clearance check: nothing (ruin, rock, prop) within `radius` metres of
## the spot, and a clear line `front` metres ahead (-Z, the NPC's default facing) at
## three body heights. Terrain counts only on the front line (rising ground blocks it).
static func clear_spot(w: Node3D, at: Vector3, radius := CLEAR_RADIUS, front := CLEAR_FRONT) -> Dictionary:
	if w == null or not w.is_inside_tree():
		return {"ok": true, "reason": "no world"}
	var world3d := w.get_world_3d()
	if world3d == null:
		return {"ok": true, "reason": "no world"}
	var space := world3d.direct_space_state
	if space == null:
		return {"ok": true, "reason": "no world"}
	var sphere := SphereShape3D.new()
	sphere.radius = radius
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = sphere
	q.transform = Transform3D(Basis.IDENTITY, at + Vector3.UP * maxf(1.0, radius))
	q.collision_mask = 0xFFFFFFFF
	q.collide_with_bodies = true
	q.collide_with_areas = false
	for hit in space.intersect_shape(q, 64):
		var col: Variant = hit.get("collider")
		if _is_terrain(w, col):
			continue
		return {"ok": false, "reason": "near", "collider": col}
	for h in FRONT_HEIGHTS:
		var from := at + Vector3.UP * float(h)
		var to := from + Vector3(0, 0, -1) * front
		var rq := PhysicsRayQueryParameters3D.create(from, to)
		rq.collision_mask = 0xFFFFFFFF
		rq.collide_with_bodies = true
		rq.collide_with_areas = false
		var ray := space.intersect_ray(rq)
		if not ray.is_empty():
			return {"ok": false, "reason": "front", "collider": ray.get("collider")}
	return {"ok": true, "reason": ""}

static func _ground_y(t: Terrain3D, x: float, z: float) -> float:
	if t != null and t.data != null:
		return t.data.get_height(Vector3(x, 0.0, z))
	return 0.0

static func _ground_ok(t: Terrain3D, x: float, z: float) -> bool:
	if t == null or t.data == null:
		return true
	var h0 := _ground_y(t, x, z)
	for d in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		if absf(_ground_y(t, x + d.x, z + d.y) - h0) > 0.7:
			return false
	return true

## The world position for a dialogue's NPC: site's first ruin + offset, on the terrain,
## on clear ground found by real physics checks (nothing within 1 m, clear line 3 m in
## front), searching rings outwards from the preferred spot.
static func placement(w: Node3D, t: Terrain3D, r: Array[Rect2], data: Dictionary) -> Vector3:
	var base := Vector2.ZERO
	var site: Variant = data.get("site", null)
	if site is String and not (site as String).strip_edges().is_empty():
		base = site_base(w, site)
	var off: Variant = data.get("offset", [0.0, 0.0])
	if off is Array and (off as Array).size() >= 2:
		base += Vector2(float(off[0]), float(off[1]))
	var p0 := _nudge(base, r)
	var fallback := Vector3(p0.x, _ground_y(t, p0.x, p0.y), p0.y)
	for radius in SEARCH_RADII:
		var steps := 1 if float(radius) <= 0.0 else maxi(8, int(float(radius) * 8.0))
		for k in steps:
			var ang := float(k) * TAU / float(steps)
			var c := p0 + Vector2(cos(ang), sin(ang)) * float(radius)
			c = _nudge(c, r)
			if not _ground_ok(t, c.x, c.y):
				continue
			var pos := Vector3(c.x, _ground_y(t, c.x, c.y), c.y)
			if bool(clear_spot(w, pos).get("ok", true)):
				return pos
	return fallback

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
		if f.begins_with("dialogue_") and f.ends_with(".json") and f != DIALOGUE_TEST and f != NINTH_DIALOGUE and f != RIVAL_DIALOGUE:
			files.append(f)
	files.sort()
	for f in files:
		var d := Dialogue.load_file("%s/%s" % [DIALOGUE_DIR, f])
		if d.is_empty():
			continue
		var npc := place_npc(world, terrain, rects, d)
		_npcs.append(npc)

static func place_npc(w: Node3D, t: Terrain3D, r: Array[Rect2], data: Dictionary) -> Npc:
	var npc := Npc.new()
	npc.setup(data)
	var pos := placement(w, t, r, data)
	var parent: Node = w.get_node_or_null("Story")
	if parent == null:
		parent = w
	parent.add_child(npc)
	npc.global_position = pos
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
		var prop_data := _make_note_prop(id, id in read_notes)
		var prop: Node3D = prop_data["node"]
		var mats: Array[StandardMaterial3D] = prop_data["mats"]
		prop.position = Vector3(p.x, y + NOTE_LIFT, p.y)
		prop.rotation.y = ang + PI
		add_child(prop)
		_note_props.append({
			"node": prop,
			"mat": mats[0] if not mats.is_empty() else null,
			"mats": mats,
			"id": id,
			"title": str(note.get("title", id)),
			"text": str(note.get("text", "")),
			"read": id in read_notes,
			"base_y": y + NOTE_LIFT,
			"phase": float(index),
		})
		index += 1

## ONE shared note look, used by story notes and rival notes alike: the ItemArt model
## for the note when it has one (its own material copies), else the plain box, a small
## rest stone underneath so the note never floats or sinks, the warm motes when unread,
## and the paper painting. Returns {node, mats}.
static func make_note_prop(id: String, is_read: bool, group := "story_note", name_prefix := "StoryNote_") -> Dictionary:
	var prop := Node3D.new()
	prop.name = "%s%s" % [name_prefix, id.validate_node_name()]
	prop.add_to_group(group)
	var mats: Array[StandardMaterial3D] = []
	var holder := ItemArt.story_note_node(id)
	if holder != null:
		holder.name = "NoteModel"
		prop.add_child(holder)
		mats = ItemArt.story_note_materials(holder)
	else:
		var mi := MeshInstance3D.new()
		mi.name = "NoteBox"
		var box := BoxMesh.new()
		box.size = Vector3(0.36, 0.025, 0.26)
		mi.mesh = box
		mi.rotation = Vector3(-1.05, 0.0, 0.0)
		var mat := StandardMaterial3D.new()
		mat.roughness = 0.7
		mat.set_meta("flat_paint", true)
		mi.material_override = mat
		prop.add_child(mi)
		mats.append(mat)
	prop.add_child(_make_note_rest())
	var motes: GPUParticles3D = null
	if not is_read:
		motes = _make_note_motes()
		prop.add_child(motes)
	for mat in mats:
		mat.set_meta("base_albedo", mat.albedo_color)
		if motes != null:
			mat.set_meta("note_motes", motes)
		paint_note(mat, is_read)
	return {"node": prop, "mats": mats}

## A small rough stone under the note, reaching from the ground up to the note's foot.
static func _make_note_rest() -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = "NoteRest"
	var stone := CylinderMesh.new()
	stone.top_radius = NOTE_REST_TOP_RADIUS
	stone.bottom_radius = NOTE_REST_BOTTOM_RADIUS
	stone.height = NOTE_REST_HEIGHT
	stone.radial_segments = NOTE_REST_SIDES
	stone.rings = 1
	mi.mesh = stone
	mi.position = Vector3(0.0, NOTE_REST_Y - NOTE_REST_HEIGHT * 0.5, NOTE_REST_BACK)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = NOTE_REST_COLOR
	mat.roughness = 0.95
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return mi

func _make_note_prop(id: String, is_read: bool) -> Dictionary:
	return make_note_prop(id, is_read)

static func _mote_dot() -> ImageTexture:
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	for y in 16:
		for x in 16:
			var d := Vector2(x - 7.5, y - 7.5).length() / 8.0
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, clampf(1.0 - d, 0.0, 1.0) ** 2))
	return ImageTexture.create_from_image(img)

## Shared mote resources: one soft quad, one additive unshaded material and one process
## material (slow orbit, period MOTE_PERIOD) reused by every unread story note.
static func _ensure_mote_resources() -> void:
	if _mote_process == null:
		var orbit := TAU / MOTE_PERIOD
		_mote_process = ParticleProcessMaterial.new()
		_mote_process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		_mote_process.emission_sphere_radius = MOTE_RADIUS
		_mote_process.direction = Vector3(0.0, 1.0, 0.0)
		_mote_process.spread = 70.0
		_mote_process.initial_velocity_min = 0.0
		_mote_process.initial_velocity_max = 0.02
		_mote_process.gravity = Vector3(0.0, 0.03, 0.0)
		_mote_process.orbit_velocity_min = orbit
		_mote_process.orbit_velocity_max = orbit
		_mote_process.scale_min = 0.8
		_mote_process.scale_max = 1.2
		_mote_process.color = Color(1.0, 0.86, 0.55, 1.0)
		var fade := Curve.new()
		fade.add_point(Vector2(0.0, 0.0))
		fade.add_point(Vector2(0.25, 1.0))
		fade.add_point(Vector2(0.7, 1.0))
		fade.add_point(Vector2(1.0, 0.0))
		var alpha := CurveTexture.new()
		alpha.curve = fade
		_mote_process.alpha_curve = alpha
	if _mote_mesh == null:
		_mote_mesh = QuadMesh.new()
		_mote_mesh.size = Vector2(0.05, 0.05)
	if _mote_mat == null:
		_mote_tex = _mote_dot()
		_mote_mat = StandardMaterial3D.new()
		_mote_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mote_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mote_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_mote_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		_mote_mat.billboard_keep_scale = true
		_mote_mat.vertex_color_use_as_albedo = true
		_mote_mat.albedo_color = Color(1.0, 0.86, 0.55, 0.9)
		_mote_mat.albedo_texture = _mote_tex
		_mote_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
		_mote_mat.disable_receive_shadows = true
		_mote_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_mote_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_mote_mesh.material = _mote_mat

## One emitter per unread note: MOTE_COUNT warm specks in a single draw pass, no shadow,
## no light, culled beyond MOTE_VIEW.
static func _make_note_motes() -> GPUParticles3D:
	_ensure_mote_resources()
	var motes := GPUParticles3D.new()
	motes.name = "NoteMotes"
	motes.amount = MOTE_COUNT
	motes.lifetime = MOTE_PERIOD
	motes.preprocess = MOTE_PERIOD
	motes.explosiveness = 0.0
	motes.randomness = 0.0
	motes.local_coords = true
	motes.draw_passes = 1
	motes.draw_pass_1 = _mote_mesh
	motes.process_material = _mote_process
	motes.position = Vector3(0.0, 0.12, 0.0)
	motes.visibility_aabb = AABB(Vector3(-0.6, -0.5, -0.6), Vector3(1.2, 1.5, 1.2))
	motes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	motes.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	motes.visibility_range_end = MOTE_VIEW
	motes.visibility_range_end_margin = MOTE_VIEW_FADE
	motes.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	return motes

static func paint_note(mat: StandardMaterial3D, is_read: bool) -> void:
	var motes: Variant = mat.get_meta("note_motes") if mat.has_meta("note_motes") else null
	if motes is GPUParticles3D and is_instance_valid(motes):
		var emitter := motes as GPUParticles3D
		emitter.visible = not is_read
		emitter.emitting = not is_read
	if mat.has_meta("flat_paint"):
		mat.albedo_color = Color(0.42, 0.38, 0.30) if is_read else Color(0.82, 0.72, 0.52)
		mat.emission_enabled = true
		mat.emission = Color(0.75, 0.62, 0.42) if is_read else Color(1.0, 0.78, 0.45)
		mat.emission_energy_multiplier = 0.10 if is_read else 0.9
		return
	var base: Color = mat.get_meta("base_albedo", mat.albedo_color)
	mat.rim_enabled = false
	if is_read:
		mat.albedo_color = Color(base.r * 0.48, base.g * 0.48, base.b * 0.48, base.a)
		mat.emission_enabled = false
		return
	mat.albedo_color = base
	mat.emission_enabled = false
	var paper_stone := mat.albedo_texture == null and base.r <= base.g * 1.25 and not (base.g > base.r * 1.05 and base.g > base.b * 1.1)
	if paper_stone:
		mat.albedo_color = Color(minf(base.r * 1.12, 1.0), base.g, base.b * 0.78, base.a)
		mat.emission_enabled = true
		mat.emission = Color(1.0, 0.85, 0.48)
		mat.emission_energy_multiplier = 0.08

func _paint_note(mat: StandardMaterial3D, is_read: bool) -> void:
	paint_note(mat, is_read)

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

func _flag_set(flag: String) -> bool:
	var st := Game.state()
	if st == null:
		return false
	var q: Variant = st.get("quests")
	if q == null:
		return false
	var rn: Variant = q.get("read_notes")
	return rn is Array and flag in (rn as Array)

## True when the Unstruck Bell has fallen (the inscription step is open or the quest is
## done) and the player has not yet chosen how the ninth lantern ends.
func _can_decide() -> bool:
	for f in LANTERN_CHOICE_FLAGS:
		if _flag_set(f):
			return false
	var st := Game.state()
	if st == null:
		return false
	var q: Variant = st.get("quests")
	if q == null:
		return false
	var done: Variant = q.get("done")
	if done is Array and LANTERN_QUEST in (done as Array):
		return true
	var active: Variant = q.get("active")
	if active is Dictionary and (active as Dictionary).has(LANTERN_QUEST):
		if q is Object and (q as Object).has_method("current_step"):
			var s: Variant = (q as Object).call("current_step", LANTERN_QUEST)
			if s is Dictionary and str(s.get("type", "")) == "read" and str(s.get("target", "")) == LANTERN_NOTE:
				return true
	return false

func _on_ui_closed() -> void:
	if not _pending_lantern_choice:
		return
	_pending_lantern_choice = false
	if ui == null or _lantern_data.is_empty():
		return
	if not _can_decide():
		return
	ui.open(null, _lantern_data)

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

func _map_node() -> Node:
	if world == null or not is_instance_valid(world):
		return null
	return world.get_node_or_null("MapData")

func _clear_map_marks() -> void:
	if _map_data != null and is_instance_valid(_map_data) and _map_data.has_method("remove_marker"):
		for id in _map_marks:
			var m: Variant = _map_marks[id]
			if m != null and is_instance_valid(m):
				_map_data.call("remove_marker", m)
	_map_marks.clear()

## Puts each NPC on the minimap and the full map through MapData's own public marker API
## (data/map_markers.json has no npc type; "note" is the quiet diamond, priority 1, so it
## never steals a waypoint snap from a site marker under the NPC).
func _sync_map_markers() -> void:
	var md := _map_node()
	if md != _map_data:
		_clear_map_marks()
		_map_data = md
	if _map_data == null or not is_instance_valid(_map_data):
		return
	if not _map_data.has_method("add_marker") or not _map_data.has_method("remove_marker"):
		return
	var alive := {}
	for npc in _npcs:
		if npc == null or not is_instance_valid(npc):
			continue
		var id := "npc:%s" % npc.npc_id
		alive[id] = true
		var sym := npc.marker_text()
		var label := npc.display_name if sym == "" else "%s %s" % [npc.display_name, sym]
		var at := npc.global_position
		if _map_marks.has(id) and is_instance_valid(_map_marks[id]):
			var m: Variant = _map_marks[id]
			m.pos = Vector2(at.x, at.z)
			m.label = label
		else:
			_map_marks[id] = _map_data.call("add_marker", NPC_MAP_TYPE, at, label, id)
	for id in _map_marks.keys():
		if alive.has(id):
			continue
		var m: Variant = _map_marks[id]
		if m != null and is_instance_valid(m):
			_map_data.call("remove_marker", m)
		_map_marks.erase(id)

func _exit_tree() -> void:
	_clear_map_marks()

func _process(delta: float) -> void:
	if _player == null or not is_instance_valid(_player):
		_player = _find_player()
	_time += delta
	_map_t += delta
	if _map_t >= MAP_SYNC_EVERY:
		_map_t = 0.0
		_sync_map_markers()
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
	if Game.vitals().dead:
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
		_start_quests_for_note(st, id)
		st.call("read_note", id)
	if id == LANTERN_NOTE and _can_decide():
		_pending_lantern_choice = true
	entry["read"] = true
	var mats: Variant = entry.get("mats", [])
	if mats is Array:
		for mat in mats:
			if mat is StandardMaterial3D:
				_paint_note(mat, true)
	if _prompt != null:
		_prompt_text = ""
		_prompt.text = ""
