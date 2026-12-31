class_name FastTravel
extends Node
## Spirit-array fast travel, region discovery and the player's map notes for one world.
## Owned by MapData (created in MapData.setup): loads data/map_travel.json, builds the four
## glowing rune circles (shaders/spirit_array.gdshader), senses the player every 0.15 s for
## new attunements and region discoveries, shows a calligraphy banner on the first visit to
## each region, grants duck-typed insight, and persists attuned arrays, discovered regions
## and margin notes in user://map_travel.cfg.
## Travel itself is asked for from the full map (WorldMap.request_travel / confirm_travel).

signal array_attuned(id: String, display_name: String)
signal region_discovered(region_name: String)
signal notes_changed
signal travel_started(id: String)
signal travelled(id: String)

const DATA_PATH := "res://data/map_travel.json"
const LAYOUT_PATH := "res://data/map_layout.json"
const SHADER_PATH := "res://shaders/spirit_array.gdshader"
const TICK := 0.15
const FADE_IN := 0.16
const FADE_OUT := 0.22
const ARRAY_NODE := "SpiritArrays"
const ARRAY_COLORS := [
	Color(0.52, 0.93, 0.82),
	Color(0.78, 0.92, 0.55),
	Color(0.62, 0.80, 1.0),
	Color(0.95, 0.80, 0.55),
]

## Tests point this elsewhere so they never touch the player's own file.
const PROD_CFG := "user://map_travel.cfg"
static var default_cfg_path := PROD_CFG

var cfg_path := ""
var arrays: Array[Dictionary] = []          # {id, name, pos: Vector2, node, light, mat, mark}
var region_names: PackedStringArray = PackedStringArray()
var region_centers: PackedVector2Array = PackedVector2Array()
var attuned: Dictionary = {}                # array id -> true
var discovered: Dictionary = {}             # region name -> true
var notes: Array[Dictionary] = []           # {pos: Vector2, text: String}
var attune_radius := 2.4
var region_radius := 22.0
var safe_radius := 15.0
var insight := 30
var max_notes := 20
var note_max_length := 60
var world: Node3D
var player: Node3D
var data: MapData
var banner: PanelContainer
var banner_top: Label
var banner_label: Label
var fade: ColorRect
var flight: ArrayTravel
var last_toast := ""

var _node_holder: Node3D
var _array_pos := PackedVector2Array()
var _array_r2 := 0.0
var _region_r2 := 0.0
var _safe_r2 := 0.0
var _tick := 0.0
var _travelling := false
var _intensity := 0.0
var _combat_node: Node
var _banner_tween: Tween
var _own_banner_queue: BannerQueue
var _fade_tween: Tween
var _flight_target := -1

func setup(world_node: Node3D, who: Node3D, map_data: MapData) -> void:
	world = world_node
	player = who
	data = map_data
	if cfg_path == "":
		cfg_path = default_cfg_path
	name = "FastTravel"
	_load_data()
	_load_layout()
	_build_visuals()
	_build_ui()
	_build_flight()
	load_cfg()
	_apply_loaded()
	_tick = 0.0

# ---------------------------------------------------------------- data

func _load_data() -> void:
	arrays.clear()
	_array_pos.clear()
	var parsed = _json(DATA_PATH)
	if not (parsed is Dictionary):
		return
	attune_radius = maxf(float(parsed.get("attune_radius", attune_radius)), 0.5)
	region_radius = maxf(float(parsed.get("region_radius", region_radius)), 1.0)
	safe_radius = maxf(float(parsed.get("safe_enemy_radius", safe_radius)), 0.0)
	insight = maxi(int(parsed.get("insight", insight)), 0)
	max_notes = clampi(int(parsed.get("max_notes", max_notes)), 1, 20)
	note_max_length = clampi(int(parsed.get("note_max_length", note_max_length)), 8, 120)
	_array_r2 = attune_radius * attune_radius
	_region_r2 = region_radius * region_radius
	_safe_r2 = safe_radius * safe_radius
	var list = parsed.get("arrays", [])
	if not list is Array:
		return
	for a in list:
		if not (a is Dictionary):
			continue
		var pos: Array = a.get("position", [])
		if pos.size() < 2:
			continue
		var id := str(a.get("id", ""))
		if id == "":
			continue
		var p := Vector2(float(pos[0]), float(pos[1]))
		arrays.append({"id": id, "name": str(a.get("name", id)), "pos": p, "node": null, "light": null, "mat": null, "mark": null})
		_array_pos.append(p)

func _load_layout() -> void:
	region_names.clear()
	region_centers.clear()
	var parsed = _json(LAYOUT_PATH)
	if not (parsed is Dictionary):
		return
	for r in parsed.get("regions", []):
		if not (r is Dictionary):
			continue
		var at: Array = r.get("at", [])
		var nm := str(r.get("name", ""))
		if nm == "" or at.size() < 2:
			continue
		region_names.append(nm)
		region_centers.append(Vector2(float(at[0]), float(at[1])))

static func _json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	return JSON.parse_string(f.get_as_text()) if f else null

func _ground_point(pos: Vector2) -> Vector3:
	var y := 0.0
	var terrain := world.get_node_or_null("Terrain") as Terrain3D if world else null
	if terrain and terrain.data:
		var g := terrain.data.get_height(Vector3(pos.x, 0.0, pos.y))
		if is_finite(g):
			y = g
	return Vector3(pos.x, y + 0.05, pos.y)

func array_by_id(id: String) -> Dictionary:
	for a in arrays:
		if a.id == id:
			return a
	return {}

# ---------------------------------------------------------------- visuals

func _build_visuals() -> void:
	if world == null or arrays.is_empty():
		return
	_node_holder = Node3D.new()
	_node_holder.name = ARRAY_NODE
	world.add_child(_node_holder)
	var sh := load(SHADER_PATH) as Shader
	for i in arrays.size():
		var a: Dictionary = arrays[i]
		var mesh := PlaneMesh.new()
		mesh.size = Vector2(5.4, 5.4)
		var mat := ShaderMaterial.new()
		mat.shader = sh
		var tint: Color = ARRAY_COLORS[i % ARRAY_COLORS.size()]
		mat.set_shader_parameter("tint", tint)
		mat.set_shader_parameter("attuned", 0.0)
		var mi := MeshInstance3D.new()
		mi.name = "Array_" + str(a.id)
		mi.mesh = mesh
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var gp := _ground_point(a.pos)
		mi.position = Vector3(gp.x, gp.y + 0.06, gp.z)
		_node_holder.add_child(mi)
		var light := OmniLight3D.new()
		light.name = "Glow_" + str(a.id)
		light.light_color = tint
		light.light_energy = 0.5
		light.omni_range = 6.0
		light.shadow_enabled = false
		light.position = mi.position + Vector3.UP * 0.7
		_node_holder.add_child(light)
		a.node = mi
		a.light = light
		a.mat = mat

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.name = "TravelBannerLayer"
	layer.layer = 9
	add_child(layer)
	var root := Control.new()
	root.name = "TravelBannerRoot"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)
	banner = PanelContainer.new()
	banner.name = "RegionBanner"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.93, 0.89, 0.80, 0.94)
	sb.border_color = Color(MapArt.INK, 0.85)
	sb.set_border_width_all(1)
	sb.content_margin_left = 34.0
	sb.content_margin_right = 34.0
	sb.content_margin_top = 9.0
	sb.content_margin_bottom = 11.0
	banner.add_theme_stylebox_override("panel", sb)
	banner.anchor_left = 0.5
	banner.anchor_right = 0.5
	banner.anchor_top = 0.0
	banner.anchor_bottom = 0.0
	banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(banner)
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_theme_constant_override("separation", 0)
	banner.add_child(col)
	banner_top = Label.new()
	banner_top.text = "ENTERING"
	banner_top.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var caps := FontVariation.new()
	caps.base_font = MapArt.serif()
	caps.spacing_glyph = 5
	banner_top.add_theme_font_override("font", caps)
	banner_top.add_theme_font_size_override("font_size", 12)
	banner_top.add_theme_color_override("font_color", MapArt.RED_INK)
	col.add_child(banner_top)
	banner_label = Label.new()
	banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner_label.add_theme_font_override("font", MapArt.serif())
	banner_label.add_theme_font_size_override("font_size", 30)
	banner_label.add_theme_color_override("font_color", MapArt.INK)
	col.add_child(banner_label)
	var rule := ColorRect.new()
	rule.color = Color(MapArt.RED_INK, 0.7)
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(rule)
	banner.visible = false
	banner.modulate.a = 0.0

	var fade_layer := CanvasLayer.new()
	fade_layer.name = "TravelFadeLayer"
	fade_layer.layer = 40
	add_child(fade_layer)
	fade = ColorRect.new()
	fade.name = "TravelFade"
	fade.color = Color(0.045, 0.036, 0.028, 1.0)
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fade.modulate.a = 0.0
	fade_layer.add_child(fade)

func _build_flight() -> void:
	flight = ArrayTravel.new()
	flight.name = "ArrayTravel"
	add_child(flight)
	flight.setup(world, player)
	if not flight.finished.is_connected(_on_flight_finished):
		flight.finished.connect(_on_flight_finished)

func _show_banner(region_name: String) -> void:
	if banner == null:
		return
	_banner_queue().request(self, "ENTERING", region_name)

## The map's banners share one FIFO (on the MapData node) so they never show together.
func _banner_queue() -> BannerQueue:
	if data != null and is_instance_valid(data):
		var q = data.get_meta("map_banner_queue") if data.has_meta("map_banner_queue") else null
		if not (q is BannerQueue):
			q = BannerQueue.new()
			data.set_meta("map_banner_queue", q)
		return q as BannerQueue
	if _own_banner_queue == null:
		_own_banner_queue = BannerQueue.new()
	return _own_banner_queue

## Lays the banner out for its text without showing it (queued banners stay measured).
func _prepare_banner(top: String, main_text: String) -> void:
	if banner == null:
		return
	banner_top.text = top
	banner_label.text = main_text
	banner.reset_size()
	var col := banner.get_child(0) if banner.get_child_count() > 0 else null
	if not banner.visible and col is Container:
		col.queue_sort()
		banner_label.position = Vector2(0.0, banner_top.get_minimum_size().y)
	var w := banner.size.x
	var h := banner.size.y
	banner.offset_left = -w * 0.5
	banner.offset_right = w * 0.5
	banner.offset_top = 92.0
	banner.offset_bottom = 92.0 + h

## Called by BannerQueue when it is this banner's turn. Returns the duration Tween.
func _present_banner(top: String, main_text: String) -> Tween:
	if banner == null:
		return null
	_prepare_banner(top, main_text)
	banner.visible = true
	banner.modulate.a = 0.0
	if _banner_tween and _banner_tween.is_valid():
		_banner_tween.kill()
	_banner_tween = create_tween()
	_banner_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_banner_tween.tween_property(banner, "modulate:a", 1.0, 0.45)
	_banner_tween.tween_interval(2.2)
	_banner_tween.tween_property(banner, "modulate:a", 0.0, 0.7)
	return _banner_tween

# ---------------------------------------------------------------- persistence

func load_cfg() -> void:
	attuned.clear()
	discovered.clear()
	notes.clear()
	if data != null and data.uses_slot_store:
		return
	if cfg_path == "" or not FileAccess.file_exists(cfg_path):
		return
	var cfg := ConfigFile.new()
	if cfg.load(cfg_path) != OK:
		return
	for a in arrays:
		if bool(cfg.get_value("attuned", str(a.id), false)):
			attuned[str(a.id)] = true
	for nm in region_names:
		if bool(cfg.get_value("regions", nm, false)):
			discovered[nm] = true
	var count := clampi(int(cfg.get_value("notes", "count", 0)), 0, max_notes)
	for i in count:
		var p = cfg.get_value("notes", "%d_pos" % i, null)
		var text := str(cfg.get_value("notes", "%d_text" % i, "")).strip_edges()
		if p is Vector2 and text != "":
			notes.append({"pos": p, "text": text.substr(0, note_max_length)})

func save_cfg() -> bool:
	if data != null and data.uses_slot_store:
		# Slot state is written with the save (MapData listens to GameState.saved), so
		# changes after loading a slot never clobber that slot's file before it is saved.
		return true
	if cfg_path == "":
		cfg_path = default_cfg_path
	var cfg := ConfigFile.new()
	for id in attuned:
		cfg.set_value("attuned", str(id), true)
	for nm in discovered:
		cfg.set_value("regions", str(nm), true)
	cfg.set_value("notes", "count", notes.size())
	for i in notes.size():
		cfg.set_value("notes", "%d_pos" % i, notes[i].pos)
		cfg.set_value("notes", "%d_text" % i, notes[i].text)
	return cfg.save(cfg_path) == OK

func _apply_loaded() -> void:
	for a in arrays:
		if attuned.has(str(a.id)):
			_light_up(a)
			_add_array_marker(a)
	_push_notes()

## The travel state as plain data, for the save-slot sidecar (MapData).
func to_state() -> Dictionary:
	var att: Array = []
	for id in attuned:
		att.append(str(id))
	var reg: Array = []
	for nm in discovered:
		reg.append(str(nm))
	var pos: Array = []
	var txt: Array = []
	for n in notes:
		pos.append(n.pos)
		txt.append(str(n.text))
	return {"attuned": att, "regions": reg, "note_pos": pos, "note_text": txt}

## Replaces attuned arrays, discovered regions and player notes with saved state.
func apply_state(d: Dictionary) -> void:
	_banner_queue().cancel_all()
	attuned.clear()
	discovered.clear()
	notes.clear()
	for id in d.get("attuned", []):
		if str(id) != "":
			attuned[str(id)] = true
	for nm in d.get("regions", []):
		if str(nm) != "":
			discovered[str(nm)] = true
	var pos: Array = d.get("note_pos", []) if d.get("note_pos", []) is Array else []
	var txt: Array = d.get("note_text", []) if d.get("note_text", []) is Array else []
	for i in mini(pos.size(), txt.size()):
		var t := str(txt[i]).strip_edges()
		if pos[i] is Vector2 and t != "" and notes.size() < max_notes:
			notes.append({"pos": pos[i], "text": t.substr(0, note_max_length)})
	for a in arrays:
		if a.mat is ShaderMaterial:
			(a.mat as ShaderMaterial).set_shader_parameter("attuned", 0.0)
		if a.light is OmniLight3D:
			(a.light as OmniLight3D).light_energy = 0.5
		if a.mark != null and data != null:
			data.remove_marker(a.mark)
			a.mark = null
	_apply_loaded()

func _light_up(a: Dictionary) -> void:
	if a.mat is ShaderMaterial:
		(a.mat as ShaderMaterial).set_shader_parameter("attuned", 1.0)
	if a.light is OmniLight3D:
		(a.light as OmniLight3D).light_energy = 1.15

func _add_array_marker(a: Dictionary) -> void:
	if data == null or a.mark != null:
		return
	var p: Vector2 = a.pos
	a.mark = data.add_marker("travel", Vector3(p.x, 0.0, p.y), str(a.name), "travel:" + str(a.id))

func _push_notes() -> void:
	if data == null:
		return
	data.player_notes.clear()
	for i in notes.size():
		var m := MapData.Mark.new()
		m.type = "note"
		m.pos = notes[i].pos
		m.label = notes[i].text
		m.id = "pnote%d" % i
		data.player_notes.append(m)
	data.markers_changed.emit()

# ---------------------------------------------------------------- sensing

func _process(delta: float) -> void:
	if world == null or not is_instance_valid(player):
		return
	_tick -= delta
	if _tick > 0.0:
		return
	_tick = TICK
	_sense()

func _sense() -> void:
	var p := player.global_position
	var p2 := Vector2(p.x, p.z)
	for i in _array_pos.size():
		var id := str(arrays[i].id)
		if not attuned.has(id) and _array_pos[i].distance_squared_to(p2) <= _array_r2:
			_attune(i)
	for i in region_centers.size():
		var nm := region_names[i]
		if not discovered.has(nm) and region_centers[i].distance_squared_to(p2) <= _region_r2:
			_discover(i)
	if _combat_node == null:
		_try_watch_combat()

func _attune(i: int) -> void:
	var a: Dictionary = arrays[i]
	var id := str(a.id)
	if attuned.has(id):
		return
	attuned[id] = true
	_light_up(a)
	_add_array_marker(a)
	save_cfg()
	array_attuned.emit(id, str(a.name))
	notify("Spirit array attuned: %s" % str(a.name))
	var at := Vector3.INF
	if a.node is Node3D:
		at = (a.node as Node3D).global_position
	Game.sfx("map_ping", at)

func _discover(i: int) -> void:
	var nm := region_names[i]
	if discovered.has(nm):
		return
	discovered[nm] = true
	save_cfg()
	region_discovered.emit(nm)
	_show_banner(nm)
	_grant_insight(nm)
	Game.sfx("map_ping")

## Calls a progression API duck-typed if one is present; never fails when absent.
func _grant_insight(region_name: String) -> bool:
	var loop := Engine.get_main_loop()
	if not (loop is SceneTree):
		return false
	var root := (loop as SceneTree).root
	var at := player.global_position if is_instance_valid(player) else Vector3.INF
	var prog := root.get_node_or_null("Progression")
	if prog and prog.has_method("add_xp"):
		prog.call("add_xp", insight, "discover_region", at)
		return true
	var st := Game.state()
	if st:
		for m in ["grant_insight", "add_insight"]:
			if st.has_method(m):
				st.call(m, insight, region_name)
				return true
		if st.has_method("add_xp"):
			st.call("add_xp", insight, "discover_region", at)
			return true
	return false

func _try_watch_combat() -> void:
	if not is_instance_valid(player):
		return
	var node := player.get_node_or_null("PlayerCombat")
	if node and node.has_signal("combat_intensity"):
		_combat_node = node
		if not node.is_connected("combat_intensity", _on_intensity):
			node.connect("combat_intensity", _on_intensity)

func _on_intensity(v: float) -> void:
	_intensity = v

# ---------------------------------------------------------------- travel

func _in_combat() -> bool:
	if _intensity > 0.05:
		return true
	if is_instance_valid(player) and str(player.get("state")) == "attack":
		return true
	if _combat_node and _combat_node.has_method("is_attack_active") and bool(_combat_node.call("is_attack_active")):
		return true
	return false

func enemy_near() -> bool:
	if not is_instance_valid(player):
		return false
	var p := player.global_position
	for e in get_tree().get_nodes_in_group("enemy"):
		if not (e is Node3D) or not (e as Node3D).is_inside_tree():
			continue
		var h = e.get("health")
		if h != null and float(h) <= 0.0:
			continue
		if str(e.get("state")) == "dead":
			continue
		if (e as Node3D).global_position.distance_squared_to(p) <= _safe_r2:
			return true
	return false

## "" when travel `id` is allowed now, else a reason key.
func can_travel(id: String) -> String:
	if not attuned.has(id):
		return "not_attuned"
	if Game.vitals().dead:
		return "dead"
	if _travelling:
		return "busy"
	if _in_combat():
		return "combat"
	if enemy_near():
		return "enemy"
	return ""

func blocked_text(why: String) -> String:
	match why:
		"not_attuned":
			return "This spirit array is not attuned yet."
		"dead":
			return "The spirit array will not answer the fallen."
		"combat":
			return "The spirit array is sealed while battle rages."
		"enemy":
			return "The spirit array will not answer with enemies near."
	return "The spirit array is silent."

func notify(text: String) -> void:
	last_toast = text
	if not is_instance_valid(player):
		return
	var hands := player.get_node_or_null("Interactor")
	if hands and hands.has_method("show_toast"):
		hands.call("show_toast", text)

## Fades out, moves the player to the array and fades back in. False when blocked.
func travel_to(id: String) -> bool:
	var why := can_travel(id)
	if why != "":
		notify(blocked_text(why))
		return false
	var idx := -1
	for i in arrays.size():
		if str(arrays[i].id) == id:
			idx = i
			break
	if idx < 0:
		return false
	_travelling = true
	travel_started.emit(id)
	Game.sfx("map_ping")
	if _fade_tween and _fade_tween.is_valid():
		_fade_tween.kill()
	if flight and is_instance_valid(player) and flight.start(player.global_position, _ground_point(arrays[idx].pos)):
		_flight_target = idx
		return true
	if fade == null:
		_arrive(idx)
		_travel_done()
		return true
	_fade_tween = create_tween()
	_fade_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_fade_tween.tween_property(fade, "modulate:a", 1.0, FADE_IN)
	_fade_tween.tween_callback(_arrive.bind(idx))
	_fade_tween.tween_property(fade, "modulate:a", 0.0, FADE_OUT)
	_fade_tween.tween_callback(_travel_done)
	return true

func _on_flight_finished(_skipped: bool) -> void:
	var idx := _flight_target
	_flight_target = -1
	if idx >= 0:
		_arrive(idx)
	_travel_done()

## Moves the player at once (tests and the fade's midpoint both come through here).
func _arrive(idx: int) -> void:
	if idx < 0 or idx >= arrays.size():
		return
	var a: Dictionary = arrays[idx]
	var dest := _ground_point(a.pos)
	if is_instance_valid(player):
		player.global_position = dest
		if "velocity" in player:
			player.set("velocity", Vector3.ZERO)
		player.reset_physics_interpolation()
		var rig := player.get_node_or_null("CameraRig") as Node3D
		if rig:
			rig.global_position = dest + Vector3.UP * 1.5
			rig.reset_physics_interpolation()
		if data:
			data.reveal_around(dest, true)
	travelled.emit(str(a.id))
	notify("The array sets you down at %s." % str(a.name))

func _travel_done() -> void:
	_travelling = false
	if fade:
		fade.modulate.a = 0.0

func is_travelling() -> bool:
	return _travelling

# ---------------------------------------------------------------- player notes

func add_note(at: Vector2, text: String) -> bool:
	var t := text.strip_edges()
	if t == "" or notes.size() >= max_notes:
		return false
	if t.length() > note_max_length:
		t = t.substr(0, note_max_length)
	notes.append({"pos": at, "text": t})
	save_cfg()
	_push_notes()
	notes_changed.emit()
	Game.sfx("map_ping")
	return true

func remove_note(i: int) -> bool:
	if i < 0 or i >= notes.size():
		return false
	notes.remove_at(i)
	save_cfg()
	_push_notes()
	notes_changed.emit()
	Game.sfx("map_ping")
	return true

func note_count() -> int:
	return notes.size()
