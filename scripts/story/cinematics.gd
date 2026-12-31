class_name Cinematics
extends Node
## Opening and ending sequences (in engine, built-ins only):
##   Opening: a slow Camera3D fly-over of the real map along a Curve3D (the sites plus
##   Elder Mu), the game title/subtitle from data/ui_text.json, short narration lines from
##   data/cinematics.json, skippable with Esc / Space, then control returns with a hint.
##   New games only: never on a loaded save, and inert in tests / tool scripts / headless
##   unless started explicitly (play_opening / play_ending).
##   Ending: when q_main_unstruck_bell is done and Elder Mu's ending dialogue closes, the
##   ninth lantern lights at the last site (warm OmniLight3D + GPUParticles3D), the mist
##   light warms, the camera rises, epilogue lines play, "THE END" shows and control
##   returns so the player can keep playing. No screen shake.
##   If the player chose to let the lantern rest (lantern_choice_rest, made at the ninth
##   lantern after the Unstruck Bell falls), the "ending_rest" block plays instead: the
##   lantern stays dark, a cool sea glow rises from the mist, the mist light cools, and
##   its own epilogue lines play.

signal opening_finished(skipped: bool)
signal ending_finished()

const DATA_PATH := "res://data/cinematics.json"
const UI_TEXT_PATH := "res://data/ui_text.json"
const LANDMARKS_PATH := "res://data/landmarks.json"
const NINTH_LANTERN_QUEST := "q_main_unstruck_bell"
const CHOICE_FLAG_REST := "lantern_choice_rest"
const CHOICE_FLAG_RELIGHT := "lantern_choice_relight"
const ENDING_NODES := ["ending", "ending_rest"]

static var _sites := {}
static var _site_order := []

var story: Node
var world: Node3D
var terrain: Terrain3D

## "idle", "opening" or "ending".
var phase := "idle"
## Multiplier on sequence time (tests speed up the timeline; the game keeps 1.0).
var rate := 1.0
## Automatic triggers are off in scripted / headless runs; tests can force them on.
var auto_enabled := true
var force_auto := false
var last_hint := ""
var last_skipped := false
var opening_played := false
var ending_played := false

var _data: Dictionary = {}
var _title := ""
var _subtitle := ""
var _t := 0.0

var _layer: CanvasLayer
var _root: Control
var _title_box: VBoxContainer
var _fade: ColorRect
var _bar_top: ColorRect
var _bar_bottom: ColorRect
var _title_label: Label
var _subtitle_label: Label
var _narration: Label
var _skip_label: Label
var _end_title: Label
var _end_subtitle: Label
var _continue_hint: Label
var _fade_tween: Tween

var _cam: Camera3D
var _prev_camera: Camera3D
var _player: Node = null
var _rig: Node = null
var _player_had_lock := false
var _player_prev_lock: Variant = null
var _player_prev_mode := Node.PROCESS_MODE_INHERIT
var _rig_prev_mode := Node.PROCESS_MODE_INHERIT
var _mouse_before := Input.MOUSE_MODE_VISIBLE

var _pos_curve: Curve3D
var _look_curve: Curve3D

var _lantern: Node3D
var _lantern_base := Vector3.ZERO
var _lantern_light: OmniLight3D
var _lantern_particles: GPUParticles3D
var _lantern_core_mat: StandardMaterial3D
var _sea_light: OmniLight3D
var _sea_particles: GPUParticles3D
var _ending_rest := false
var _ending_data: Dictionary = {}
var _ending_cam_start := Vector3.ZERO
var _ending_cam_look_start := Vector3.ZERO
var _ending_cam_end := Vector3.ZERO
var _ending_cam_look_end := Vector3.ZERO
var _ending_end_start := 20.6

var _env: Environment
var _env_fog_color := Color.WHITE
var _env_fog_energy := 1.0
var _env_ambient_color := Color.WHITE
var _env_ambient_energy := 0.5
var _env_saved := false

var _ui_ref: DialogueUI
var _elder_ending_seen := false
var _hidden_layers: Array = []

## Adds the Cinematics node to a Story node (the one hook story.gd calls).
static func install(owner_story: Node) -> Cinematics:
	var c := Cinematics.new()
	c.name = "Cinematics"
	c.story = owner_story
	if owner_story != null:
		var wv: Variant = owner_story.get("world")
		if wv is Node3D:
			c.world = wv
		var tv: Variant = owner_story.get("terrain")
		if tv is Terrain3D:
			c.terrain = tv
	owner_story.add_child(c)
	return c

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load_data()
	call_deferred("_after_ready")

func _after_ready() -> void:
	_connect_ui()
	if _should_auto_open():
		play_opening()

func _load_data() -> void:
	if FileAccess.file_exists(DATA_PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
		if parsed is Dictionary:
			_data = parsed
		else:
			push_warning("Cinematics: %s is not a JSON object" % DATA_PATH)
	else:
		push_warning("Cinematics: missing %s" % DATA_PATH)
	_title = "Lanterns Above the Mist"
	_subtitle = ""
	if FileAccess.file_exists(UI_TEXT_PATH):
		var ui: Variant = JSON.parse_string(FileAccess.get_file_as_string(UI_TEXT_PATH))
		if ui is Dictionary:
			if ui.get("game_title") is String and str(ui.game_title) != "":
				_title = str(ui.game_title)
			if ui.get("game_subtitle") is String:
				_subtitle = str(ui.game_subtitle)
	if _subtitle == "" and _data.get("opening") is Dictionary:
		_subtitle = str((_data.opening as Dictionary).get("subtitle_fallback", ""))

func _data_ok() -> bool:
	return _data.get("opening") is Dictionary and _data.get("ending") is Dictionary

func _scripted() -> bool:
	var loop := Engine.get_main_loop()
	return loop != null and loop.get_script() != null

func _headless() -> bool:
	return DisplayServer.get_name() == "headless"

func _auto_allowed() -> bool:
	if force_auto:
		return true
	return auto_enabled and not _scripted() and not _headless()

## New game vs loaded save: a loaded save has a pending placement or an auto save on disk
## (New Game deletes the auto save and resets progress before the world is built).
static func _looks_like_new_game(st: Object) -> bool:
	if st == null:
		return false
	var pending: Variant = st.get("_pending")
	if pending is Dictionary and not (pending as Dictionary).is_empty():
		return false
	if st.has_method("has_save"):
		if bool(st.call("has_save", "auto")):
			return false
	return true

func _should_auto_open() -> bool:
	if not _auto_allowed() or opening_played:
		return false
	return _looks_like_new_game(Game.state())

# --- triggers -----------------------------------------------------------------------

func _ui() -> DialogueUI:
	if _ui_ref != null and is_instance_valid(_ui_ref):
		return _ui_ref
	if not is_inside_tree():
		return null
	var n := get_tree().get_first_node_in_group("dialogue_ui")
	if n is DialogueUI:
		_ui_ref = n as DialogueUI
	return _ui_ref

func _connect_ui() -> void:
	var ui := _ui()
	if ui != null and not ui.closed.is_connected(_on_ui_closed):
		ui.closed.connect(_on_ui_closed)

func _quest_done(id: String) -> bool:
	var st := Game.state()
	if st == null:
		return false
	var q: Variant = st.get("quests")
	if q == null:
		return false
	var done: Variant = q.get("done")
	return done is Array and id in (done as Array)

func _flag_set(flag: String) -> bool:
	var st := Game.state()
	if st == null:
		return false
	var q: Variant = st.get("quests")
	if q == null:
		return false
	var rn: Variant = q.get("read_notes")
	return rn is Array and flag in (rn as Array)

## The player's lantern choice: "rest", "relight", or "" when not chosen yet.
func lantern_choice() -> String:
	if _flag_set(CHOICE_FLAG_REST):
		return "rest"
	if _flag_set(CHOICE_FLAG_RELIGHT):
		return "relight"
	return ""

func _process(delta: float) -> void:
	if phase == "idle":
		_idle_watch()
		return
	_t += delta * maxf(0.0001, rate)
	if phase == "opening":
		_update_opening()
	elif phase == "ending":
		_update_ending()

## Watches for Elder Mu's ending node while DialogueUI is open. Cheap, and inert unless the
## ending is allowed to auto-trigger.
func _idle_watch() -> void:
	if not _auto_allowed() or ending_played:
		return
	var ui := _ui()
	if ui == null or not ui.is_open() or ui.npc == null:
		return
	if str(ui.npc.get("npc_id")) != "elder_mu" or ui.runner == null:
		return
	if str(ui.runner.get("_current")) in ENDING_NODES:
		_elder_ending_seen = true

func _on_ui_closed() -> void:
	var seen := _elder_ending_seen
	_elder_ending_seen = false
	if not _auto_allowed():
		return
	if phase != "idle" or not seen:
		return
	if not _quest_done(NINTH_LANTERN_QUEST) or ending_played:
		return
	call_deferred("play_ending")

# --- public controls -----------------------------------------------------------------

func is_active() -> bool:
	return phase != "idle"

func is_overlay_visible() -> bool:
	return _layer != null and _layer.visible

func get_lantern_light() -> OmniLight3D:
	if _lantern_light != null and is_instance_valid(_lantern_light):
		return _lantern_light
	return null

func get_lantern_particles() -> GPUParticles3D:
	if _lantern_particles != null and is_instance_valid(_lantern_particles):
		return _lantern_particles
	return null

## Cool OmniLight3D that stands in for the sea's own light in the rest ending.
func get_sea_light() -> OmniLight3D:
	if _sea_light != null and is_instance_valid(_sea_light):
		return _sea_light
	return null

func get_sea_particles() -> GPUParticles3D:
	if _sea_particles != null and is_instance_valid(_sea_particles):
		return _sea_particles
	return null

func is_rest_ending() -> bool:
	return _ending_rest

func seek(time: float) -> void:
	if phase == "idle":
		return
	_t = maxf(0.0, time)
	if phase == "opening":
		_update_opening()
	elif phase == "ending":
		_update_ending()

func skip() -> void:
	if phase == "opening":
		finish_opening(true)
	elif phase == "ending":
		finish_ending(true)

# --- opening -------------------------------------------------------------------------

func play_opening() -> bool:
	if phase != "idle" or opening_played or not _data_ok():
		return false
	opening_played = true
	last_skipped = false
	last_hint = ""
	var o: Dictionary = _data.opening as Dictionary
	_build_opening_paths(o)
	_take_control()
	_prepare_overlay()
	_hide_other_layers()
	if _layer != null:
		_layer.visible = true
	_title_label.text = _title
	_subtitle_label.text = _subtitle
	_narration.text = ""
	var lines: Array = o.get("narration", [])
	if not lines.is_empty():
		_narration.text = str(lines[0])
	_skip_label.text = str(o.get("skip_hint", "Esc / Space  skip"))
	_skip_label.modulate.a = 0.0
	_end_title.modulate.a = 0.0
	_end_subtitle.modulate.a = 0.0
	_continue_hint.modulate.a = 0.0
	_narration.modulate.a = 0.0
	_title_label.modulate.a = 0.0
	_subtitle_label.modulate.a = 0.0
	if _root != null:
		_root.visible = true
	_ensure_camera()
	_cam.fov = 55.0
	_cam.current = true
	if _pos_curve != null and _look_curve != null:
		_cam.global_position = _sample_path(_pos_curve, 0.0)
		var l := _sample_path(_look_curve, 0.0)
		if _cam.global_position.distance_squared_to(l) > 0.0001:
			_cam.look_at(l, Vector3.UP)
	phase = "opening"
	_t = 0.0
	_update_opening()
	return true

func _build_opening_paths(o: Dictionary) -> void:
	_pos_curve = null
	_look_curve = null
	var shots: Variant = o.get("shots", [])
	if not shots is Array or (shots as Array).size() < 2:
		_pos_curve = null
		_look_curve = null
		return
	var points: Array[Vector3] = []
	var looks: Array[Vector3] = []
	for s in shots:
		if not s is Dictionary:
			continue
		var shot: Dictionary = s
		var site := str(shot.get("site", ""))
		var pos := _resolve_point(site, _vec3(shot.get("offset", [0.0, 0.0, 0.0])))
		var look := pos + Vector3(0.0, -3.0, 0.0)
		if shot.has("look_npc"):
			var npc := _find_npc(str(shot.get("look_npc", "")))
			if npc != null:
				look = npc.global_position + Vector3.UP * 1.4
			else:
				look = _site_center(site) + Vector3.UP * 1.5
		else:
			look = _resolve_point(str(shot.get("look_site", "")), _vec3(shot.get("look_offset", [0.0, 0.0, 0.0])))
		points.append(pos)
		looks.append(look)
	if points.size() < 2:
		return
	_pos_curve = _make_path(points)
	_look_curve = _make_path(looks)

func _make_path(points: Array[Vector3]) -> Curve3D:
	var curve := Curve3D.new()
	curve.bake_interval = 0.25
	var n := points.size()
	for i in n:
		var p: Vector3 = points[i]
		var tangent := Vector3.ZERO
		if i == 0:
			tangent = (points[1] - p) * 0.25
		elif i == n - 1:
			tangent = (p - points[i - 1]) * 0.25
		else:
			tangent = (points[i + 1] - points[i - 1]) * 0.25
		curve.add_point(p, -tangent, tangent)
	return curve

func _sample_path(curve: Curve3D, t: float) -> Vector3:
	var length := curve.get_baked_length()
	if length <= 0.0001:
		return curve.get_point_position(0) if curve.point_count > 0 else Vector3.ZERO
	return curve.sample_baked(clampf(t, 0.0, 1.0) * length, true)

func _update_opening() -> void:
	var o: Dictionary = _data.get("opening", {}) if _data.get("opening") is Dictionary else {}
	var total := maxf(0.1, float(o.get("total", 34.0)))
	var u := clampf(_t / total, 0.0, 1.0)
	var e := u * u * (3.0 - 2.0 * u)
	if _pos_curve != null and _look_curve != null and _cam != null:
		var p := _sample_path(_pos_curve, e)
		var l := _sample_path(_look_curve, e)
		_cam.global_position = p
		if p.distance_squared_to(l) > 0.0001:
			_cam.look_at(l, Vector3.UP)
	var ts := float(o.get("title_start", 0.6))
	var tt := float(o.get("title_time", 3.8))
	var tf := maxf(0.05, float(o.get("title_fade", 0.7)))
	var ta := 0.0
	if _t >= ts and _t <= ts + tt:
		ta = clampf(minf((_t - ts) / tf, (ts + tt - _t) / tf), 0.0, 1.0)
	if _title_label != null:
		_title_label.modulate.a = ta
		_subtitle_label.modulate.a = clampf((ta - 0.2) / 0.8, 0.0, 1.0)
	var lines: Array = o.get("narration", []) if o.get("narration") is Array else []
	_apply_narration(lines, _t, float(o.get("line_start", 2.6)), float(o.get("line_time", 4.5)), float(o.get("line_fade", 0.5)))
	if _skip_label != null:
		_skip_label.modulate.a = clampf((_t - 1.0) / 0.6, 0.0, 1.0) * 0.8
	var fi := maxf(0.01, float(o.get("fade_in", 1.2)))
	var ofade := maxf(0.01, float(o.get("outro_fade", 1.4)))
	var fa := 0.0
	if _t < fi:
		fa = 1.0 - _t / fi
	elif _t > total - ofade:
		fa = clampf((_t - (total - ofade)) / ofade, 0.0, 1.0)
	if _fade != null:
		_fade.color = Color(0.0, 0.0, 0.0, fa)
	if _t >= total:
		finish_opening(false)

func _apply_narration(lines: Array, t: float, start: float, line_time: float, line_fade: float) -> void:
	if _narration == null:
		return
	var lt := maxf(0.1, line_time)
	var lf := maxf(0.05, line_fade)
	var a := 0.0
	if not lines.is_empty() and t >= start:
		var rel := t - start
		var idx := int(floor(rel / lt))
		if idx >= 0 and idx < lines.size():
			var local := rel - float(idx) * lt
			a = clampf(minf(local / lf, (lt - local) / lf), 0.0, 1.0)
			var txt := str(lines[idx])
			if _narration.text != txt:
				_narration.text = txt
	_narration.modulate.a = a

func finish_opening(skipped: bool) -> void:
	if phase != "opening":
		return
	phase = "idle"
	last_skipped = skipped
	_restore_control()
	_restore_other_layers()
	var o: Dictionary = _data.get("opening", {}) if _data.get("opening") is Dictionary else {}
	if skipped:
		_hide_overlay()
	else:
		_fade_to_clear_and_hide(float(o.get("fade_out_after", 0.9)))
	var hint := str(o.get("handoff_hint", ""))
	if hint != "":
		last_hint = hint
		_show_handoff_hint(hint)
	opening_finished.emit(skipped)

func _show_handoff_hint(text: String) -> void:
	if not is_inside_tree():
		return
	var hud := get_tree().get_first_node_in_group("hud")
	if hud != null and hud.has_method("toast"):
		hud.call("toast", text)
		return
	if _player != null and is_instance_valid(_player):
		var hands := _player.get_node_or_null("Interactor")
		if hands != null and hands.has_method("show_toast"):
			hands.call("show_toast", text)

# --- ending --------------------------------------------------------------------------

## Starts the ending. `choice` is "auto" (read the lantern_choice_* save flags),
## "relight" (the warm ending) or "rest" (the dark lantern / cool sea-light ending).
func play_ending(choice := "auto") -> bool:
	if phase != "idle" or ending_played or not _data_ok():
		return false
	var pick := str(choice)
	if pick == "auto" or pick == "":
		pick = "rest" if lantern_choice() == "rest" else "relight"
	var rest := pick == "rest"
	var e: Dictionary = {}
	if rest and _data.get("ending_rest") is Dictionary:
		e = _data.ending_rest as Dictionary
	elif _data.get("ending") is Dictionary:
		e = _data.ending as Dictionary
	if e.is_empty():
		return false
	_ending_rest = rest
	_ending_data = e
	ending_played = true
	_take_control()
	_build_lantern(e)
	_save_env()
	_prepare_overlay()
	_hide_other_layers()
	if _layer != null:
		_layer.visible = true
	_narration.text = ""
	var lines: Array = e.get("lines", []) if e.get("lines") is Array else []
	if not lines.is_empty():
		_narration.text = str(lines[0])
	_narration.modulate.a = 0.0
	_title_label.modulate.a = 0.0
	_subtitle_label.modulate.a = 0.0
	_skip_label.modulate.a = 0.0
	_end_title.text = str(e.get("end_title", "THE END"))
	_end_subtitle.text = str(e.get("end_subtitle", ""))
	_continue_hint.text = str(e.get("continue_hint", ""))
	_end_title.modulate.a = 0.0
	_end_subtitle.modulate.a = 0.0
	_continue_hint.modulate.a = 0.0
	_ending_end_start = float(e.get("end_start", 20.6))
	var cam_data: Dictionary = e.get("camera", {}) if e.get("camera") is Dictionary else {}
	_ending_cam_start = _lantern_base + _vec3(cam_data.get("start", [5.0, 2.4, 9.0]))
	_ending_cam_look_start = _lantern_base + _vec3(cam_data.get("look_start", [0.0, 5.8, 0.0]))
	_ending_cam_end = _lantern_base + _vec3(cam_data.get("end", [13.0, 24.0, 30.0]))
	_ending_cam_look_end = _lantern_base + _vec3(cam_data.get("look_end", [-8.0, 3.0, -6.0]))
	_ensure_camera()
	_cam.fov = 55.0
	_cam.global_position = _ending_cam_start
	if _ending_cam_start.distance_squared_to(_ending_cam_look_start) > 0.0001:
		_cam.look_at(_ending_cam_look_start, Vector3.UP)
	_cam.current = true
	if _lantern_light != null:
		_lantern_light.light_energy = 0.0
	if _lantern_core_mat != null:
		_lantern_core_mat.emission_energy_multiplier = 0.05
	if _lantern_particles != null:
		_lantern_particles.emitting = false
		_lantern_particles.amount_ratio = 0.0
	if _sea_light != null:
		_sea_light.light_energy = 0.0
	if _sea_particles != null:
		_sea_particles.emitting = false
		_sea_particles.amount_ratio = 0.0
	phase = "ending"
	_t = 0.0
	_update_ending()
	return true

func _build_lantern(e: Dictionary) -> void:
	if _lantern != null and is_instance_valid(_lantern):
		return
	var site := str(e.get("site", "The Lantern Stair"))
	_lantern_base = _site_center(site) + _vec3(e.get("lantern_offset", [0.0, 0.0, 0.0]))
	var root := Node3D.new()
	root.name = "NinthLantern"
	add_child(root)
	root.global_position = _lantern_base
	var height := float(e.get("lantern_height", 8.3))
	var sc := clampf(height / 8.3, 0.5, 2.0)
	root.scale = Vector3(sc, sc, sc)
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.36, 0.34, 0.30)
	stone.roughness = 0.92
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.22, 0.21, 0.19)
	dark.roughness = 0.95
	var warm := _color(e.get("lantern_color", [1.0, 0.72, 0.38]))
	_lantern_core_mat = StandardMaterial3D.new()
	_lantern_core_mat.albedo_color = warm
	_lantern_core_mat.roughness = 0.35
	_lantern_core_mat.emission_enabled = true
	_lantern_core_mat.emission = warm
	_lantern_core_mat.emission_energy_multiplier = 0.05
	var base_mesh := CylinderMesh.new()
	base_mesh.top_radius = 1.9
	base_mesh.bottom_radius = 2.2
	base_mesh.height = 1.2
	base_mesh.radial_segments = 12
	_part(root, base_mesh, Vector3(0.0, 0.6, 0.0), stone)
	var post_mesh := BoxMesh.new()
	post_mesh.size = Vector3(0.4, 3.4, 0.4)
	for sx in [-0.95, 0.95]:
		for sz in [-0.95, 0.95]:
			_part(root, post_mesh, Vector3(sx, 2.9, sz), stone)
	var slab := BoxMesh.new()
	slab.size = Vector3(2.8, 0.3, 2.8)
	_part(root, slab, Vector3(0.0, 4.55, 0.0), stone)
	var core := BoxMesh.new()
	core.size = Vector3(1.5, 1.7, 1.5)
	_part(root, core, Vector3(0.0, 5.55, 0.0), _lantern_core_mat)
	var roof := CylinderMesh.new()
	roof.top_radius = 0.12
	roof.bottom_radius = 2.2
	roof.height = 1.5
	roof.radial_segments = 6
	_part(root, roof, Vector3(0.0, 7.2, 0.0), dark)
	var finial := SphereMesh.new()
	finial.radius = 0.25
	finial.height = 0.5
	finial.radial_segments = 10
	finial.rings = 6
	_part(root, finial, Vector3(0.0, 8.15, 0.0), stone)
	_lantern_light = OmniLight3D.new()
	_lantern_light.name = "Light"
	_lantern_light.light_color = warm
	_lantern_light.light_energy = 0.0
	_lantern_light.omni_range = float(e.get("lantern_range", 34.0))
	_lantern_light.omni_attenuation = 1.1
	_lantern_light.shadow_enabled = false
	_lantern_light.position = Vector3(0.0, 5.6, 0.0)
	root.add_child(_lantern_light)
	_lantern_particles = GPUParticles3D.new()
	_lantern_particles.name = "Motes"
	_lantern_particles.amount = maxi(8, int(e.get("particle_count", 96)))
	_lantern_particles.lifetime = float(e.get("particle_lifetime", 4.2))
	_lantern_particles.one_shot = false
	_lantern_particles.emitting = false
	_lantern_particles.explosiveness = 0.05
	_lantern_particles.randomness = 0.6
	_lantern_particles.local_coords = true
	_lantern_particles.visibility_aabb = AABB(Vector3(-6.0, -3.0, -6.0), Vector3(12.0, 16.0, 12.0))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.9
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 26.0
	pm.initial_velocity_min = 0.5
	pm.initial_velocity_max = 1.5
	pm.gravity = Vector3(0.0, 0.45, 0.0)
	pm.scale_min = 0.6
	pm.scale_max = 1.2
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	pm.angular_velocity_min = -30.0
	pm.angular_velocity_max = 30.0
	pm.color = Color(warm.r, warm.g, warm.b, 1.0)
	_lantern_particles.process_material = pm
	var mote := SphereMesh.new()
	mote.radius = 0.07
	mote.height = 0.14
	mote.radial_segments = 6
	mote.rings = 4
	var mote_mat := StandardMaterial3D.new()
	mote_mat.albedo_color = warm
	mote_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mote_mat.emission_enabled = true
	mote_mat.emission = warm
	mote_mat.emission_energy_multiplier = 4.0
	mote.material = mote_mat
	_lantern_particles.draw_pass_1 = mote
	_lantern_particles.position = Vector3(0.0, 5.6, 0.0)
	root.add_child(_lantern_particles)
	_lantern = root
	if _ending_rest:
		_build_sea_light(e)

func _build_sea_light(e: Dictionary) -> void:
	if _sea_light != null and is_instance_valid(_sea_light):
		return
	var glow := Node3D.new()
	glow.name = "SeaGlow"
	add_child(glow)
	glow.global_position = _lantern_base + Vector3(0.0, float(e.get("sea_light_height", 1.6)), 0.0)
	var cool := _color(e.get("sea_light_color", [0.42, 0.74, 0.88]))
	_sea_light = OmniLight3D.new()
	_sea_light.name = "Light"
	_sea_light.light_color = cool
	_sea_light.light_energy = 0.0
	_sea_light.omni_range = float(e.get("sea_light_range", 46.0))
	_sea_light.omni_attenuation = 1.0
	_sea_light.shadow_enabled = false
	glow.add_child(_sea_light)
	_sea_particles = GPUParticles3D.new()
	_sea_particles.name = "SeaMotes"
	_sea_particles.amount = maxi(8, int(e.get("particle_count", 96)))
	_sea_particles.lifetime = float(e.get("particle_lifetime", 4.2)) + 1.2
	_sea_particles.one_shot = false
	_sea_particles.emitting = false
	_sea_particles.explosiveness = 0.05
	_sea_particles.randomness = 0.7
	_sea_particles.local_coords = true
	_sea_particles.visibility_aabb = AABB(Vector3(-9.0, -3.0, -9.0), Vector3(18.0, 14.0, 18.0))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 2.6
	pm.direction = Vector3(0.0, 1.0, 0.0)
	pm.spread = 38.0
	pm.initial_velocity_min = 0.15
	pm.initial_velocity_max = 0.65
	pm.gravity = Vector3(0.0, 0.25, 0.0)
	pm.scale_min = 0.5
	pm.scale_max = 1.1
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	pm.angular_velocity_min = -20.0
	pm.angular_velocity_max = 20.0
	pm.color = Color(cool.r, cool.g, cool.b, 0.85)
	_sea_particles.process_material = pm
	var mote := SphereMesh.new()
	mote.radius = 0.06
	mote.height = 0.12
	mote.radial_segments = 6
	mote.rings = 4
	var mote_mat := StandardMaterial3D.new()
	mote_mat.albedo_color = cool
	mote_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mote_mat.emission_enabled = true
	mote_mat.emission = cool
	mote_mat.emission_energy_multiplier = 3.0
	mote.material = mote_mat
	_sea_particles.draw_pass_1 = mote
	glow.add_child(_sea_particles)

func _part(parent: Node3D, mesh: Mesh, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(mi)
	return mi

func _save_env() -> void:
	if _env_saved:
		return
	if world == null:
		return
	var we := world.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we == null or we.environment == null:
		return
	_env = we.environment
	_env_fog_color = _env.fog_light_color
	_env_fog_energy = _env.fog_light_energy
	_env_ambient_color = _env.ambient_light_color
	_env_ambient_energy = _env.ambient_light_energy
	_env_saved = true

func _day_night() -> Node:
	if world == null or not is_instance_valid(world):
		return null
	return world.get_node_or_null("DayNight")

func _active_ending() -> Dictionary:
	if not _ending_data.is_empty():
		return _ending_data
	if _data.get("ending") is Dictionary:
		return _data.ending as Dictionary
	return {}

func _apply_mist(w: float, e: Dictionary) -> void:
	var mist_col := _color(e.get("mist_color", e.get("mist_warm_color", [1.0, 0.76, 0.50])))
	var mist_energy := float(e.get("mist_energy", e.get("mist_warm_energy", 1.5)))
	var amb_col := _color(e.get("ambient_color", e.get("ambient_warm_color", [0.85, 0.74, 0.58])))
	var amb_energy := float(e.get("ambient_energy", e.get("ambient_warm_energy", 0.72)))
	var k := clampf(w, 0.0, 1.0)
	# DayNight owns the Environment every refresh; use its hook so the ending mist
	# persists after the ending instead of being overwritten on the next sky refresh.
	var dn := _day_night()
	if dn != null and dn.has_method("set_mist_warmth"):
		dn.call("set_mist_warmth", k, mist_col, mist_energy, amb_col, amb_energy)
		return
	if _env == null:
		return
	_env.fog_light_color = _env_fog_color.lerp(mist_col, k)
	_env.fog_light_energy = lerpf(_env_fog_energy, mist_energy, k)
	_env.ambient_light_color = _env_ambient_color.lerp(amb_col, k)
	_env.ambient_light_energy = lerpf(_env_ambient_energy, amb_energy, k)

func _apply_env_warm(w: float) -> void:
	_apply_mist(w, _active_ending())

func _update_ending() -> void:
	var e: Dictionary = _active_ending()
	var total := maxf(0.1, float(e.get("total", 25.8)))
	var light_start := float(e.get("light_start", 0.8))
	var light_time := maxf(0.05, float(e.get("light_time", 2.6)))
	var ramp := smoothstep(0.0, 1.0, clampf((_t - light_start) / light_time, 0.0, 1.0))
	if _ending_rest:
		# The ninth lantern stays dark; the sea's own cool light and motes rise instead.
		if _lantern_light != null:
			_lantern_light.light_energy = 0.0
		if _lantern_core_mat != null:
			_lantern_core_mat.emission_energy_multiplier = 0.05
		if _lantern_particles != null:
			_lantern_particles.emitting = false
			_lantern_particles.amount_ratio = 0.0
		if _sea_light != null:
			var sflick := 1.0 + 0.04 * sin(_t * 1.3) * ramp
			_sea_light.light_energy = float(e.get("sea_light_energy", 3.4)) * ramp * sflick
		if _sea_particles != null:
			_sea_particles.emitting = _t >= light_start
			_sea_particles.amount_ratio = clampf(ramp, 0.0, 1.0) if _t >= light_start else 0.0
	else:
		if _lantern_light != null:
			var flick := 1.0 + 0.035 * sin(_t * 3.1) * ramp
			_lantern_light.light_energy = float(e.get("lantern_energy", 7.0)) * ramp * flick
		if _lantern_core_mat != null:
			_lantern_core_mat.emission_energy_multiplier = 0.05 + 4.8 * ramp * (1.0 + 0.05 * sin(_t * 3.7))
		if _lantern_particles != null:
			_lantern_particles.emitting = _t >= light_start
			_lantern_particles.amount_ratio = clampf(ramp, 0.0, 1.0) if _t >= light_start else 0.0
	_apply_mist(ramp, e)
	var rise_time := maxf(0.1, float(e.get("rise_time", 14.0)))
	var cu := smoothstep(0.0, 1.0, clampf((_t - float(e.get("camera_start", 0.6))) / rise_time, 0.0, 1.0))
	if _cam != null:
		var pos := _ending_cam_start.lerp(_ending_cam_end, cu)
		var look := _ending_cam_look_start.lerp(_ending_cam_look_end, cu)
		_cam.global_position = pos
		if pos.distance_squared_to(look) > 0.0001:
			_cam.look_at(look, Vector3.UP)
	var lines: Array = e.get("lines", []) if e.get("lines") is Array else []
	_apply_narration(lines, _t, float(e.get("lines_start", 3.0)), float(e.get("line_time", 4.2)), float(e.get("line_fade", 0.5)))
	var end_start := float(e.get("end_start", 20.6))
	var ef := maxf(0.05, float(e.get("end_fade", 0.9)))
	var ea := 0.0
	if _t >= end_start:
		ea = clampf((_t - end_start) / ef, 0.0, 1.0)
	if _end_title != null:
		_end_title.modulate.a = ea
		_end_subtitle.modulate.a = clampf((ea - 0.25) / 0.75, 0.0, 1.0)
		_continue_hint.modulate.a = clampf((_t - end_start - 1.0) / 0.8, 0.0, 1.0) * 0.85
	var fi := maxf(0.01, float(e.get("fade_in", 1.0)))
	var ofade := maxf(0.01, float(e.get("outro_fade", 1.1)))
	var fa := 0.0
	if _t < fi:
		fa = 1.0 - _t / fi
	elif _t > total - ofade:
		fa = clampf((_t - (total - ofade)) / ofade, 0.0, 1.0)
	if _fade != null:
		_fade.color = Color(0.0, 0.0, 0.0, fa)
	if _t >= total:
		finish_ending(false)

func _apply_ending_final() -> void:
	var e: Dictionary = _active_ending()
	if _ending_rest:
		if _lantern_light != null:
			_lantern_light.light_energy = 0.0
		if _lantern_core_mat != null:
			_lantern_core_mat.emission_energy_multiplier = 0.05
		if _lantern_particles != null:
			_lantern_particles.emitting = false
			_lantern_particles.amount_ratio = 0.0
		if _sea_light != null:
			_sea_light.light_energy = float(e.get("sea_light_energy", 3.4))
		if _sea_particles != null:
			_sea_particles.emitting = true
			_sea_particles.amount_ratio = 1.0
		_apply_mist(1.0, e)
		return
	if _lantern_light != null:
		_lantern_light.light_energy = float(e.get("lantern_energy", 7.0))
	if _lantern_core_mat != null:
		_lantern_core_mat.emission_energy_multiplier = 5.0
	if _lantern_particles != null:
		_lantern_particles.emitting = true
		_lantern_particles.amount_ratio = 1.0
	_apply_mist(1.0, e)

func finish_ending(skipped: bool = false) -> void:
	if phase != "ending":
		return
	phase = "idle"
	_restore_control()
	_restore_other_layers()
	_apply_ending_final()
	var e: Dictionary = _active_ending()
	if skipped:
		_hide_overlay()
	else:
		_fade_to_clear_and_hide(float(e.get("fade_out_after", 0.9)))
	ending_finished.emit()

# --- camera, player and overlay ------------------------------------------------------

## Hides every other CanvasLayer in the scene (HUD, prompts, minimap, pack, pause, ...) and
## remembers each one's previous visibility so it can be restored exactly.
func _hide_other_layers() -> void:
	if is_inside_tree():
		for n in get_tree().root.find_children("*", "CanvasLayer", true, false):
			var layer := n as CanvasLayer
			if layer == null or layer == _layer:
				continue
			_hidden_layers.append({"node": layer, "visible": layer.visible})
			layer.visible = false

func _restore_other_layers() -> void:
	for entry in _hidden_layers:
		var layer: Variant = entry.get("node")
		if layer != null and is_instance_valid(layer) and layer is CanvasLayer:
			(layer as CanvasLayer).visible = bool(entry.get("visible", true))
	_hidden_layers.clear()

func _take_control() -> void:
	if _player != null and is_instance_valid(_player):
		return
	_prev_camera = get_viewport().get_camera_3d() if is_inside_tree() else null
	_mouse_before = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if is_inside_tree():
		_player = get_tree().get_first_node_in_group("player")
		if _player == null:
			_player = get_tree().root.find_child("Player", true, false)
	if _player == null:
		return
	_player_had_lock = "input_locked" in _player
	if _player_had_lock:
		_player_prev_lock = _player.get("input_locked")
		_player.set("input_locked", true)
	else:
		_player_prev_mode = _player.process_mode
		_player.process_mode = Node.PROCESS_MODE_DISABLED
	_rig = _player.get_node_or_null("CameraRig")
	if _rig != null:
		_rig_prev_mode = _rig.process_mode
		_rig.process_mode = Node.PROCESS_MODE_DISABLED

func _restore_control() -> void:
	if _player != null and is_instance_valid(_player):
		if _player_had_lock:
			_player.set("input_locked", _player_prev_lock)
		else:
			_player.process_mode = _player_prev_mode
	if _rig != null and is_instance_valid(_rig):
		_rig.process_mode = _rig_prev_mode
	if _prev_camera != null and is_instance_valid(_prev_camera):
		_prev_camera.current = true
	elif _cam != null and is_instance_valid(_cam):
		_cam.current = false
	Input.mouse_mode = _mouse_before
	_player = null
	_rig = null
	_prev_camera = null

func _ensure_camera() -> void:
	if _cam != null and is_instance_valid(_cam):
		return
	_cam = Camera3D.new()
	_cam.name = "CinemaCamera"
	_cam.near = 0.05
	_cam.far = 400.0
	_cam.fov = 55.0
	add_child(_cam)

func _build_overlay() -> void:
	if _layer != null and is_instance_valid(_layer):
		return
	_layer = CanvasLayer.new()
	_layer.name = "CinemaOverlay"
	_layer.layer = 12
	add_child(_layer)
	_root = UiRoot.on(_layer)
	_bar_top = ColorRect.new()
	_bar_top.color = Color(0.015, 0.015, 0.02, 0.86)
	_bar_top.anchor_right = 1.0
	_bar_top.anchor_bottom = 0.085
	_bar_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_bar_top)
	_bar_bottom = ColorRect.new()
	_bar_bottom.color = Color(0.015, 0.015, 0.02, 0.86)
	_bar_bottom.anchor_right = 1.0
	_bar_bottom.anchor_top = 0.915
	_bar_bottom.anchor_bottom = 1.0
	_bar_bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_bar_bottom)
	_title_box = VBoxContainer.new()
	_title_box.name = "TitleBox"
	_title_box.anchor_left = 0.0
	_title_box.anchor_right = 1.0
	_title_box.anchor_top = 0.20
	_title_box.anchor_bottom = 0.20
	_title_box.offset_left = 0.0
	_title_box.offset_right = 0.0
	_title_box.offset_top = 0.0
	_title_box.offset_bottom = 0.0
	_title_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_title_box.add_theme_constant_override("separation", 10)
	_title_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_title_box)
	_title_label = _make_label(_title_box, 0.0, 1.0, 0.0, 0.0, 62, Color(0.96, 0.88, 0.66), true)
	_title_label.custom_minimum_size = Vector2(0.0, 80.0)
	_subtitle_label = _make_label(_title_box, 0.0, 1.0, 0.0, 0.0, 24, Color(0.88, 0.83, 0.72), false)
	_subtitle_label.custom_minimum_size = Vector2(0.0, 32.0)
	_narration = _make_label(_root, 0.12, 0.88, 0.74, 0.86, 23, Color(0.93, 0.91, 0.86), false)
	_narration.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_narration.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_skip_label = _make_label(_root, 0.0, 1.0, 0.935, 0.935, 13, Color(0.78, 0.75, 0.68, 0.75), false)
	_skip_label.offset_bottom = 26.0
	_skip_label.offset_right = -36.0
	_skip_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_end_title = _make_label(_root, 0.0, 1.0, 0.34, 0.34, 74, Color(0.98, 0.90, 0.70), true)
	_end_title.offset_bottom = 96.0
	_end_subtitle = _make_label(_root, 0.0, 1.0, 0.50, 0.50, 22, Color(0.90, 0.86, 0.76), false)
	_end_subtitle.offset_bottom = 36.0
	_continue_hint = _make_label(_root, 0.0, 1.0, 0.60, 0.60, 15, Color(0.80, 0.77, 0.70, 0.85), false)
	_continue_hint.offset_bottom = 28.0
	_fade = ColorRect.new()
	_fade.name = "Fade"
	_fade.color = Color(0.0, 0.0, 0.0, 0.0)
	_fade.anchor_left = 0.0
	_fade.anchor_top = 0.0
	_fade.anchor_right = 1.0
	_fade.anchor_bottom = 1.0
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_fade)
	_layer.add_to_group("ui_screen")
	_layer.visible = false

func _make_label(parent: Control, left: float, right: float, top: float, bottom: float, size: int, color: Color, bold: bool) -> Label:
	var l := Label.new()
	l.anchor_left = left
	l.anchor_right = right
	l.anchor_top = top
	l.anchor_bottom = bottom
	l.offset_left = 0.0
	l.offset_right = 0.0
	l.offset_top = 0.0
	l.offset_bottom = 0.0
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", DialogueUI.serif(bold))
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	l.add_theme_constant_override("shadow_offset_x", 2)
	l.add_theme_constant_override("shadow_offset_y", 3)
	parent.add_child(l)
	return l

func _prepare_overlay() -> void:
	_build_overlay()
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = null
	if _layer == null:
		return
	_layer.visible = true
	_root.visible = true
	_bar_top.visible = true
	_bar_bottom.visible = true
	_fade.color = Color(0.0, 0.0, 0.0, 1.0)

func _fade_to_clear_and_hide(dur: float) -> void:
	if _layer == null or not _layer.visible or _fade == null:
		_hide_overlay()
		return
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = create_tween()
	_fade_tween.tween_property(_fade, "color:a", 0.0, maxf(0.01, dur))
	_fade_tween.tween_callback(_hide_overlay)

func _hide_overlay() -> void:
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = null
	if _layer != null and is_instance_valid(_layer):
		_layer.visible = false
	if _fade != null:
		_fade.color = Color(0.0, 0.0, 0.0, 0.0)
	if _title_label != null:
		_title_label.modulate.a = 0.0
		_subtitle_label.modulate.a = 0.0
		_narration.modulate.a = 0.0
		_skip_label.modulate.a = 0.0
		_end_title.modulate.a = 0.0
		_end_subtitle.modulate.a = 0.0
		_continue_hint.modulate.a = 0.0

# --- input ---------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if phase == "idle":
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		var k: Key = ke.physical_keycode if ke.physical_keycode != 0 else ke.keycode
		if phase == "opening" and (k == KEY_ESCAPE or k == KEY_SPACE or ke.is_action_pressed("jump") or ke.is_action_pressed("ui_cancel")):
			get_viewport().set_input_as_handled()
			finish_opening(true)
			return
		if phase == "ending" and _t >= _ending_end_start and (k == KEY_ESCAPE or k == KEY_SPACE or k == KEY_ENTER or k == KEY_KP_ENTER or ke.is_action_pressed("jump")):
			get_viewport().set_input_as_handled()
			finish_ending(true)
			return
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		get_viewport().set_input_as_handled()

# --- world helpers -------------------------------------------------------------------

static func _load_sites() -> void:
	if not _sites.is_empty():
		return
	if not FileAccess.file_exists(LANDMARKS_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(LANDMARKS_PATH))
	if parsed is Dictionary and parsed.get("sites") is Array:
		for s in parsed.sites:
			if s is Dictionary and s.get("name") is String and s.get("ruins") is Array:
				_sites[str(s.name)] = s.ruins
				_site_order.append(str(s.name))

static func site_names() -> Array:
	_load_sites()
	return _site_order.duplicate()

static func last_site_name() -> String:
	_load_sites()
	return str(_site_order[_site_order.size() - 1]) if not _site_order.is_empty() else ""

func _site_center(site: String) -> Vector3:
	if site == "" or world == null:
		return Vector3(0.0, _ground_height(0.0, 0.0), 0.0)
	_load_sites()
	var ruins: Variant = _sites.get(site)
	if not ruins is Array or (ruins as Array).is_empty():
		return Vector3.ZERO
	var sum := Vector3.ZERO
	var n := 0
	for rid in ruins:
		var body := world.get_node_or_null("Ruins/%s" % str(rid)) as Node3D
		if body == null:
			continue
		sum += body.global_position
		n += 1
	if n == 0:
		return Vector3.ZERO
	var c := sum / float(n)
	return Vector3(c.x, _ground_height(c.x, c.z), c.z)

func _resolve_point(site: String, offset: Vector3) -> Vector3:
	if site == "":
		return Vector3(offset.x, _ground_height(offset.x, offset.z) + offset.y, offset.z)
	return _site_center(site) + offset

func _ground_height(x: float, z: float) -> float:
	if terrain != null and terrain.data != null:
		var h := terrain.data.get_height(Vector3(x, 0.0, z))
		if is_finite(h):
			return h
	return 0.0

func _find_npc(npc_id: String) -> Node3D:
	if not is_inside_tree():
		return null
	for n in get_tree().get_nodes_in_group("npc"):
		if str(n.get("npc_id")) == npc_id and n is Node3D:
			return n as Node3D
	return null

func _vec3(v: Variant) -> Vector3:
	if v is Array and (v as Array).size() >= 3:
		return Vector3(float(v[0]), float(v[1]), float(v[2]))
	return Vector3.ZERO

func _color(v: Variant) -> Color:
	if v is Array and (v as Array).size() >= 3:
		return Color(float(v[0]), float(v[1]), float(v[2]), 1.0)
	return Color.WHITE
