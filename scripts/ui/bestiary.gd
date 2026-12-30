class_name Bestiary
extends VBoxContainer
## The Bestiary tab of the journal: one entry per beast in data/bestiary.json
## ([{id, name, habitat, danger, lore}]). An entry is revealed once the beast was met or
## killed; unrevealed entries show an ink silhouette and "???". The file is owned by the
## story team, so a missing or broken file just shows an empty page.
##
## Killed: Game.state().killed holds spawn_uids like "raider#3"; the enemy_id is the part
## before "#". Met: if the state has a seen list ("seen" / "seen_enemies" property, or
## seen_ids() method) that is used; otherwise enemies in group "enemy" (enemy_id) that come
## within MET_RANGE of the player during this run are remembered in `met` (static, so a
## respawn's scene reload keeps them; it clears when game_time goes backwards, i.e. a new run).

const PATH := "res://data/bestiary.json"
const MET_RANGE := 18.0
const SCAN_EVERY := 0.2

static var path := PATH
static var _defs: Array[Dictionary] = []
static var _loaded_path := ""
## enemy_id -> true for beasts that came near the player this run.
static var met: Dictionary = {}
static var _last_time := 0.0

var list: VBoxContainer
var title: Label
var habitat: Label
var danger: Label
var lore: Label
var silhouette: TextureRect
var silhouette_panel: PanelContainer
var empty: Label
var selected := ""
var _buttons := {}
var _scan_t := 0.0
var _sil: Texture2D

func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 16)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(body)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(250, 0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	list = VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 4)
	scroll.add_child(list)
	var rule := ColorRect.new()
	rule.color = Color(UiTheme.BORDER, 0.5)
	rule.custom_minimum_size = Vector2(1, 0)
	body.add_child(rule)
	var detail := VBoxContainer.new()
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.add_theme_constant_override("separation", 8)
	body.add_child(detail)
	silhouette_panel = PanelContainer.new()
	silhouette_panel.add_theme_stylebox_override("panel", UiTheme.box(Color(0.74, 0.71, 0.62, 0.94), UiTheme.BORDER, 1, 10.0, 3))
	silhouette_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	detail.add_child(silhouette_panel)
	silhouette = TextureRect.new()
	silhouette.custom_minimum_size = Vector2(120, 120)
	silhouette.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	silhouette.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	silhouette.texture = silhouette_texture()
	silhouette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	silhouette_panel.add_child(silhouette)
	title = UiTheme.label(detail, 20)
	habitat = UiTheme.label(detail, 12, UiTheme.DIM)
	danger = UiTheme.label(detail, 12, UiTheme.FOOD)
	lore = _wrap(detail, 14)
	empty = _wrap(detail, 14, UiTheme.DIM)
	empty.text = "No bestiary entries yet."

func _wrap(parent: Node, size: int, color := UiTheme.TEXT) -> Label:
	var l := UiTheme.label(parent, size, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 400
	return l

# --- data (static, shared with tests and other screens) ---------------------------------

static func invalidate() -> void:
	_loaded_path = ""
	_defs = []

## The entries from the bestiary file in file order; [] when the file is missing or broken.
static func defs() -> Array[Dictionary]:
	if _loaded_path == path:
		return _defs
	_loaded_path = path
	_defs = []
	if not FileAccess.file_exists(path):
		return _defs
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return _defs
	var data = JSON.parse_string(f.get_as_text())
	if not (data is Array):
		return _defs
	var seen := {}
	for e in data:
		if e is Dictionary and e.get("id") is String and str(e.id) != "" and not seen.has(e.id):
			seen[e.id] = true
			_defs.append(e)
	return _defs

## enemy_id -> true for every killed enemy in the state ("raider#3" -> "raider").
static func killed_ids() -> Dictionary:
	var out := {}
	var st := Game.state()
	if st == null:
		return out
	var k: Variant = st.get("killed") if "killed" in st else null
	if k is Array or k is PackedStringArray:
		for uid in k:
			var id := str(uid).get_slice("#", 0)
			if id != "":
				out[id] = true
	return out

## The state's seen list as a Dictionary, or null when the state has none.
static func state_seen() -> Variant:
	var st := Game.state()
	if st == null:
		return null
	for prop in ["seen", "seen_enemies"]:
		if prop in st:
			var out: Variant = _as_set(st.get(prop))
			if out != null:
				return out
	for method in ["seen_ids", "seen_enemies"]:
		if st.has_method(method):
			var out: Variant = _as_set(st.call(method))
			if out != null:
				return out
	return null

static func _as_set(v: Variant) -> Variant:
	var out := {}
	if v is Dictionary:
		for key in v:
			if bool(v[key]):
				out[str(key)] = true
		return out
	if v is Array or v is PackedStringArray:
		for x in v:
			out[str(x)] = true
		return out
	return null

## The enemies the player has met: the state's seen list when it has one, else this run's.
static func met_ids() -> Dictionary:
	var seen: Variant = state_seen()
	if seen != null:
		return seen
	return met

## enemy_id -> true for every entry that is revealed (met or killed).
static func revealed_set() -> Dictionary:
	var killed := killed_ids()
	var met_now := met_ids()
	var out := {}
	for e in defs():
		var id := str(e.id)
		if killed.has(id) or met_now.has(id):
			out[id] = true
	return out

static func is_revealed(id: String) -> bool:
	return revealed_set().has(id)

static func reset_run() -> void:
	met.clear()
	_last_time = 0.0

## Remembers enemies that came near the player: into the state's seen list through
## GameState.mark_seen when it has one (so it works while the journal is closed and is
## saved), else into this run's `met`.
static func track(node: Node) -> void:
	var st := Game.state()
	if st != null and "game_time" in st:
		var now := float(st.get("game_time"))
		if now + 0.5 < _last_time:
			met.clear()
		_last_time = now
	var seen_state := state_seen() != null
	var can_mark: bool = seen_state and st != null and st.has_method("mark_seen")
	if seen_state and not can_mark:
		return
	var world: Node = node.get_parent()
	while world != null and world.get_node_or_null("Player") == null:
		world = world.get_parent()
	if world == null:
		return
	var player := world.get_node_or_null("Player") as Node3D
	var tree := node.get_tree()
	if player == null or tree == null:
		return
	var at := player.global_position
	for e in tree.get_nodes_in_group("enemy"):
		if not is_instance_valid(e) or not (e is Node3D):
			continue
		var eid: Variant = e.get("enemy_id")
		if not (eid is String) or str(eid) == "":
			continue
		var n := e as Node3D
		if not n.is_visible_in_tree():
			continue
		if "health" in e and float(e.get("health")) <= 0.0:
			continue
		if at.distance_to(n.global_position) <= MET_RANGE:
			if can_mark:
				st.call("mark_seen", str(eid))
			else:
				met[str(eid)] = true

func _process(delta: float) -> void:
	_scan_t -= delta
	if _scan_t > 0.0:
		return
	_scan_t = SCAN_EVERY
	track(self)

# --- the page ---------------------------------------------------------------------------

func refresh() -> void:
	var entries := defs()
	var revealed := revealed_set()
	var had_focus := _list_has_focus()
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	_buttons.clear()
	var ids := []
	for e in entries:
		ids.append(str(e.id))
	if selected == "" or not selected in ids:
		selected = ids[0] if not ids.is_empty() else ""
	for e in entries:
		var id := str(e.id)
		var shown: bool = revealed.has(id)
		var b := Button.new()
		b.text = str(e.get("name", id)) if shown else "???"
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.focus_mode = Control.FOCUS_ALL
		b.toggle_mode = true
		b.button_pressed = id == selected
		b.add_theme_font_size_override("font_size", 14)
		if not shown:
			b.add_theme_color_override("font_color", UiTheme.DIM)
		b.pressed.connect(func():
			Game.sfx("ui_click")
			selected = id
			refresh())
		list.add_child(b)
		_buttons[id] = b
	var entry := {}
	for e in entries:
		if str(e.id) == selected:
			entry = e
			break
	_show(entry)
	if had_focus and _buttons.has(selected):
		(_buttons[selected] as Button).grab_focus()

func _list_has_focus() -> bool:
	if not is_inside_tree():
		return false
	var fo := get_viewport().gui_get_focus_owner()
	if fo == null:
		return false
	for b in _buttons.values():
		if is_instance_valid(b) and fo == b:
			return true
	return false

## Focuses the chosen entry's button (or the first one); false when the list is empty.
func focus_selected() -> bool:
	if _buttons.has(selected) and is_instance_valid(_buttons[selected]):
		(_buttons[selected] as Button).grab_focus()
		return true
	for b in _buttons.values():
		if is_instance_valid(b):
			(b as Button).grab_focus()
			return true
	return false

func _show(entry: Dictionary) -> void:
	var none := entry.is_empty()
	empty.visible = none
	title.visible = not none
	habitat.visible = not none
	danger.visible = not none
	lore.visible = not none
	silhouette_panel.visible = not none
	silhouette.visible = not none
	if none:
		return
	var id := str(entry.get("id", ""))
	if revealed_set().has(id):
		title.text = str(entry.get("name", id))
		habitat.text = "HABITAT   " + _field(entry.get("habitat"))
		danger.text = "DANGER   " + danger_text(entry.get("danger"))
		lore.text = str(entry.get("lore", ""))
		lore.add_theme_color_override("font_color", UiTheme.TEXT)
		silhouette_panel.visible = false
		silhouette.visible = false
	else:
		title.text = "???"
		habitat.text = "???"
		danger.text = "???"
		habitat.visible = false
		danger.visible = false
		lore.text = "Not yet encountered. Meet this creature in the wild or slay it to record its entry."
		lore.add_theme_color_override("font_color", UiTheme.DIM)
		silhouette_panel.visible = true
		silhouette.visible = true

static func _field(v: Variant) -> String:
	var s := str(v).strip_edges() if v != null else ""
	return s if s != "" else "Unknown"

static func danger_text(v: Variant) -> String:
	if v is int or v is float:
		var n := int(round(float(v)))
		if n >= 0 and n <= 5:
			return "%d / 5  %s%s" % [n, "◆".repeat(n), "◇".repeat(5 - n)]
		return str(n)
	var s := _field(v)
	return s if s != "Unknown" else "Unknown"

static func silhouette_texture() -> Texture2D:
	var size := 96
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var ink := Color(0.055, 0.075, 0.065, 1.0)
	for y in size:
		for x in size:
			var px := (float(x) + 0.5) / float(size) * 2.0 - 1.0
			var py := (float(y) + 0.5) / float(size) * 2.0 - 1.0
			if _silhouette_pixel(px, py):
				img.set_pixel(x, y, ink)
	return ImageTexture.create_from_image(img)

static func _silhouette_pixel(px: float, py: float) -> bool:
	# hunched beast: body, shoulders, head, two horns, legs and a tail
	if _ellipse(px, py, 0.0, 0.32, 0.48, 0.40):
		return true
	if _ellipse(px, py, 0.0, 0.02, 0.36, 0.28):
		return true
	if _ellipse(px, py, 0.0, -0.36, 0.25, 0.25):
		return true
	var p := Vector2(px, py)
	if _triangle(p, Vector2(-0.42, -0.74), Vector2(-0.18, -0.40), Vector2(-0.02, -0.54)):
		return true
	if _triangle(p, Vector2(0.42, -0.74), Vector2(0.18, -0.40), Vector2(0.02, -0.54)):
		return true
	if px >= -0.36 and px <= -0.18 and py >= 0.58 and py <= 0.90:
		return true
	if px >= 0.18 and px <= 0.36 and py >= 0.58 and py <= 0.90:
		return true
	if _triangle(p, Vector2(0.36, 0.28), Vector2(0.78, 0.52), Vector2(0.40, 0.46)):
		return true
	return false

static func _ellipse(px: float, py: float, cx: float, cy: float, rx: float, ry: float) -> bool:
	var dx := (px - cx) / rx
	var dy := (py - cy) / ry
	return dx * dx + dy * dy <= 1.0

static func _triangle(p: Vector2, a: Vector2, b: Vector2, c: Vector2) -> bool:
	var d1 := (p.x - b.x) * (a.y - b.y) - (a.x - b.x) * (p.y - b.y)
	var d2 := (p.x - c.x) * (b.y - c.y) - (b.x - c.x) * (p.y - c.y)
	var d3 := (p.x - a.x) * (c.y - a.y) - (c.x - a.x) * (p.y - a.y)
	var has_neg := d1 < 0.0 or d2 < 0.0 or d3 < 0.0
	var has_pos := d1 > 0.0 or d2 > 0.0 or d3 > 0.0
	return not (has_neg and has_pos)
