class_name WorldMap
extends CanvasLayer
## The full map (M toggles it, Esc closes): an ancient hand scroll of the misty mountains
## unrolled across the screen. Rice paper between silk mounting and wooden rollers, ink-brush
## peaks and spirit springs painted from the terrain, pale mist over unexplored ground, a
## vertical title with a cinnabar seal. Drag to pan (with a light fling), the wheel zooms
## 1-4× smoothly round the cursor, right-click sets, snaps or clears a waypoint (dashed line
## + distance to it). Shows the ruins as temple courtyards, a stone pilgrim road where the
## old rail ran, site and region names, the brushed notes, a collapsible legend (L) from
## marker_types, quest targets, the grave and the player with a view cone. Hovering any
## marker shows its name, type and distance; clustered pickups share one counted icon.
## The game pauses under it, as under the pause menu; it opens and closes by unrolling the
## scroll. Sounds: map_open, map_close, map_ping.

const MIN_ZOOM := 1.0
const MAX_ZOOM := 4.0
const SHEET_MARGIN := 26.0
const OPEN_TIME := 0.3
const CLOSE_TIME := 0.2
const ZOOM_STEP := 1.18
const ZOOM_EASE := 12.0
const DRAG_FRICTION := 5.0
const MAX_FLING := 1400.0
const CLUSTER_PX := 14.0
const SNAP_PX := 16.0
const HOVER_PAD := 5.0
const TIP_OFFSET := Vector2(16, 14)
const CLICK_PX := 6.0
const CLICK_MS := 400
const TRAVEL_PICK_PX := 16.0
const NOTE_PICK_PX := 16.0
const FOG_HINT_H := 36.0
const ROLLER_W := 22.0       # keep in step with shaders/map_scroll.gdshader
const SIDE_SILK := 6.0
const MOUNT_H := 18.0
const TITLE_W := 112.0
const SEAL_SIZE := 54.0
const HINT_TEXT := "Drag to wander the scroll   ·   Wheel to draw near   ·   Left-click a spirit array: travel   ·   T: note   ·   Right-click: waypoint / remove note   ·   L: scroll legend   ·   M / Esc: roll shut   ·   Pad: stick pan, triggers zoom, A travel, Y waypoint, X note, B shut"
const PAD_DEADZONE := 0.18
const PAD_PAN_SPEED := 520.0
const PAD_ZOOM_RATE := 1.5
const PAD_TRAVEL_PICK_PX := 26.0
const LEGEND_HEAD := "Scroll Legend"
const FOG_TEXT := "Mist hides the lands you have not yet walked."

var data: MapData
var root: UiRoot
var dim: ColorRect
var sheet: Control
var paper: ColorRect
var ink: WorldMapInk
var legend: PanelContainer
var legend_tab: Label
var discoveries_label: Label
var title_panel: Panel
var title: Label
var title_text := ""
var seal: SealStamp
var seal_rect := Rect2()
var hint: Label
var fog_tip: Label
var tooltip: PanelContainer
var tooltip_label: Label
var fog_img: Image
var fog_tex: ImageTexture
# Living ink scroll: reveal-time texture (R = bleed start on the map clock, 0 = settled),
# region border rings and their brush-wipe state, and lair seal stamp state.
var reveal_img: Image
var reveal_tex: ImageTexture
var reveal_dur := 1.5
var _shown_fog := PackedByteArray()
var _clock := 1.0
var _reveal_animating := false
var _reveal_end := 0.0
var _region_pts: Array[PackedVector2Array] = []
var _region_shown := PackedByteArray()
var _region_start := PackedFloat32Array()
var _region_prefix: Array[PackedStringArray] = []
var _region_label_to_idx := {}
var _region_wipe_dur := 1.25
var _region_stagger := 0.18
var _seal_dur := 0.45
var _seal_start := {}
var _seal_done := {}
var zoom := 1.0                 # target zoom (1-4×); _vzoom eases towards it
var center := Vector2.ZERO       # world (x, z) at the middle of the sheet
var is_open := false
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _vzoom := 1.0
var _zoom_pin_px := Vector2(-1, -1)
var _zoom_pin_w := Vector2.ZERO
var _inertia := Vector2.ZERO    # drag fling, px/s
var _drag_t := 0
var _drag := false
var _tween: Tween
var _fog_dirty := true
var _legend_collapsed := false
var _hover_idx := -2
var _hover_text := ""
var _pointer_fixed := Vector2.INF
var _left_down_px := Vector2.ZERO
var _left_down_t := 0
var _left_moved := false
var travel_dialog: ConfirmationDialog
var pending_travel := ""
var note_edit: LineEdit
var _note_editing := false
var _note_at := Vector2.ZERO
var _pad_mode := false
var _pad_move := Vector2.ZERO
var _pad_triggers := Vector2.ZERO   # x: LT (zoom out), y: RT (zoom in)

func setup(d: MapData, terrain_tex: Texture2D) -> void:
	data = d
	name = "WorldMap"
	layer = 7
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("ui_screen")
	root = UiRoot.on(self)
	dim = ColorRect.new()
	dim.color = Color(0.045, 0.036, 0.026, 0.84)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(dim)
	sheet = Control.new()
	sheet.name = "Sheet"
	sheet.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in [SIDE_LEFT, SIDE_TOP]:
		sheet.set_offset(side, SHEET_MARGIN)
	for side in [SIDE_RIGHT, SIDE_BOTTOM]:
		sheet.set_offset(side, -SHEET_MARGIN)
	sheet.clip_contents = true
	sheet.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(sheet)
	paper = ColorRect.new()
	paper.name = "Paper"
	paper.set_anchors_preset(Control.PRESET_FULL_RECT)
	paper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	paper.material = ScrollArt.scroll_material()
	fog_img = MapArt.fog_image(data.fog())
	fog_tex = ImageTexture.create_from_image(fog_img)
	paper.material.set_shader_parameter("terrain", terrain_tex)
	paper.material.set_shader_parameter("fog", fog_tex)
	_init_ink()
	sheet.add_child(paper)
	ink = WorldMapInk.new()
	ink.name = "Ink"
	ink.map = self
	ink.set_anchors_preset(Control.PRESET_FULL_RECT)
	ink.mouse_filter = Control.MOUSE_FILTER_STOP
	ink.mouse_default_cursor_shape = Control.CURSOR_DRAG
	ink.gui_input.connect(_on_gui_input)
	sheet.add_child(ink)
	data.markers_changed.connect(_invalidate)
	data.revealed.connect(_invalidate)
	data.revealed.connect(_on_revealed)
	if data.discoveries:
		data.discoveries.poi_discovered.connect(_on_poi_discovered)
	_build_title()
	_build_legend()
	_build_tooltip()
	_build_travel_dialog()
	_build_note_editor()
	hint = Label.new()
	hint.text = HINT_TEXT
	hint.add_theme_font_override("font", MapArt.serif())
	hint.add_theme_font_size_override("font_size", 13)
	hint.add_theme_color_override("font_color", Color(MapArt.INK, 0.78))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.anchor_left = 0.0
	hint.anchor_right = 1.0
	hint.anchor_top = 1.0
	hint.anchor_bottom = 1.0
	hint.offset_top = -40
	hint.offset_bottom = -21
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.add_child(hint)
	fog_tip = Label.new()
	fog_tip.text = FOG_TEXT
	fog_tip.add_theme_font_override("font", MapArt.hand())
	fog_tip.add_theme_font_size_override("font_size", 14)
	fog_tip.add_theme_color_override("font_color", Color(MapArt.INK, 0.95))
	fog_tip.add_theme_color_override("font_outline_color", Color(0.95, 0.93, 0.86, 0.92))
	fog_tip.add_theme_constant_override("outline_size", 5)
	fog_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fog_tip.modulate.a = 0.0
	sheet.add_child(fog_tip)
	if data.travel:
		data.travel.notes_changed.connect(_on_notes_changed)
		data.travel.region_discovered.connect(_on_region_discovered)
	data.lair_revealed.connect(_on_lair_revealed)
	visible = false

## Living ink scroll: reveal texture, region borders/prefixes, tuning from data/map_ink.json.
func _init_ink() -> void:
	var cfg: Dictionary = data.ink if data != null else {}
	reveal_dur = maxf(float(cfg.get("bleed_seconds", 1.5)), 0.05)
	_region_wipe_dur = maxf(float(cfg.get("region_wipe_seconds", 1.25)), 0.05)
	_region_stagger = maxf(float(cfg.get("region_wipe_stagger", 0.18)), 0.0)
	_seal_dur = maxf(float(cfg.get("seal_seconds", 0.45)), 0.05)
	reveal_img = Image.create_empty(MapData.FOG_N, MapData.FOG_N, false, Image.FORMAT_RF)
	reveal_img.fill(Color(0, 0, 0, 1))
	reveal_tex = ImageTexture.create_from_image(reveal_img)
	_shown_fog.resize(MapData.FOG_N * MapData.FOG_N)
	_shown_fog.fill(0)
	paper.material.set_shader_parameter("reveal", reveal_tex)
	paper.material.set_shader_parameter("now", _clock)
	paper.material.set_shader_parameter("reveal_dur", reveal_dur)
	_build_region_borders()

func _build_region_borders() -> void:
	var n := data.regions.size()
	_region_pts.clear()
	_region_shown.resize(n)
	_region_shown.fill(0)
	_region_start.resize(n)
	_region_start.fill(-1.0)
	_region_prefix.clear()
	_region_label_to_idx.clear()
	var segs := 40
	for i in n:
		var c: Vector2 = data.regions[i].pos
		var seedv := float(i) * 1.7 + float(posmod(hash(str(data.regions[i].label)), 1000)) * 0.01
		var pts := PackedVector2Array()
		pts.resize(segs)
		for k in segs:
			var a := TAU * float(k) / float(segs)
			var dirv := Vector2(cos(a), sin(a))
			var max_r := 1.2
			for step in range(1, 31):
				var r := float(step) * 1.2
				var p := c + dirv * r
				if absf(p.x) > 59.0 or absf(p.y) > 59.0:
					break
				var own := p.distance_squared_to(c)
				var closest := true
				for j in n:
					if j != i and p.distance_squared_to(data.regions[j].pos) < own:
						closest = false
						break
				if not closest:
					break
				max_r = r
			var wob := 1.0 + 0.07 * sin(a * 3.0 + seedv) + 0.045 * sin(a * 7.0 + seedv * 2.3)
			pts[k] = c + dirv * max_r * wob
		_region_pts.append(pts)
		var label := str(data.regions[i].label)
		_region_label_to_idx[label] = i
		var prefixes := PackedStringArray()
		prefixes.resize(label.length() + 1)
		for k in label.length() + 1:
			prefixes[k] = label.substr(0, k)
		_region_prefix.append(prefixes)

## The original (layout) name of a region mark; travel.discovered keys use this case.
func region_name_at(i: int) -> String:
	if i < 0 or i >= data.regions.size():
		return ""
	var m: MapData.Mark = data.regions[i]
	return m.id if m.id != "" else str(m.label)

func region_shown(i: int) -> bool:
	return i >= 0 and i < _region_shown.size() and _region_shown[i] != 0

func region_wipe_progress(i: int) -> float:
	if i < 0 or i >= _region_start.size():
		return 0.0
	var st := _region_start[i]
	if st < 0.0:
		return 1.0
	return clampf((_clock - st) / maxf(_region_wipe_dur, 0.05), 0.0, 1.0)

func region_border_world(i: int) -> PackedVector2Array:
	if i < 0 or i >= _region_pts.size():
		return PackedVector2Array()
	return _region_pts[i]

func _is_region_discovered(i: int) -> bool:
	if data.travel != null and data.travel.discovered.has(region_name_at(i)):
		return true
	return false

func _sync_regions() -> void:
	var order := 0
	for i in data.regions.size():
		if _region_shown[i] != 0 or not _is_region_discovered(i):
			continue
		var nm := region_name_at(i)
		_region_shown[i] = 1
		if data.inked_regions.has(nm):
			_region_start[i] = -1.0
		else:
			_region_start[i] = _clock + float(order) * _region_stagger
			order += 1
			data.mark_region_inked(nm)

func _on_region_discovered(region_nm: String) -> void:
	_invalidate()
	if not is_open:
		return
	for i in data.regions.size():
		if region_name_at(i) == region_nm and _region_shown[i] == 0:
			_region_shown[i] = 1
			_region_start[i] = _clock
			data.mark_region_inked(region_nm)
			break

func _on_lair_revealed(beast_id: String) -> void:
	if is_open and not _seal_done.has(beast_id):
		_seal_start[beast_id] = _clock
		_seal_done[beast_id] = true
	_invalidate()

func _sync_lairs() -> void:
	var delay := 0.0
	for id in data.shown_lairs:
		var key := str(id)
		if not _seal_done.has(key):
			_seal_start[key] = _clock + delay
			_seal_done[key] = true
			delay += 0.12

func lair_stamp_state(beast_id: String) -> Dictionary:
	if not data.shown_lairs.has(beast_id) or not _seal_done.has(beast_id):
		return {}
	var st := float(_seal_start.get(beast_id, _clock))
	var p := clampf((_clock - st) / maxf(_seal_dur, 0.05), 0.0, 1.0)
	var e := 1.0 - pow(1.0 - p, 3.0)
	return {"progress": p, "scale": lerpf(1.75, 1.0, e), "alpha": clampf(p * 2.2, 0.0, 1.0) * 0.94}

func _on_revealed() -> void:
	_fog_dirty = true
	if is_open:
		_queue_new_reveals()

func _queue_new_reveals() -> void:
	if not is_open or reveal_img == null:
		return
	var f := data.fog()
	var n := MapData.FOG_N * MapData.FOG_N
	if _shown_fog.size() != n:
		_shown_fog.resize(n)
		_shown_fog.fill(0)
	var changed := false
	var started := false
	for i in n:
		var cur := f[i] != 0
		var was := _shown_fog[i] != 0
		if cur == was:
			continue
		var x := i % MapData.FOG_N
		var y := i / MapData.FOG_N
		if cur:
			reveal_img.set_pixel(x, y, Color(_clock, 0.0, 0.0, 1.0))
			_shown_fog[i] = 1
			started = true
		else:
			reveal_img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 1.0))
			_shown_fog[i] = 0
		changed = true
	if changed:
		reveal_tex.update(reveal_img)
	if started:
		_reveal_animating = true
		_reveal_end = _clock + reveal_dur + 0.05
		paper.material.set_shader_parameter("now", _clock)

## Replays the ink-bleed on opening for ground explored since the map was last open.
func _replay_reveals() -> void:
	if reveal_img == null:
		return
	var f := data.fog()
	var n := MapData.FOG_N * MapData.FOG_N
	if _shown_fog.size() != n:
		_shown_fog.resize(n)
		_shown_fog.fill(0)
	var any := false
	for i in n:
		var x := i % MapData.FOG_N
		var y := i / MapData.FOG_N
		if f[i] != 0 and _shown_fog[i] == 0:
			reveal_img.set_pixel(x, y, Color(_clock, 0.0, 0.0, 1.0))
			_shown_fog[i] = 1
			any = true
		else:
			if f[i] == 0:
				_shown_fog[i] = 0
			reveal_img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 1.0))
	reveal_tex.update(reveal_img)
	paper.material.set_shader_parameter("now", _clock)
	_reveal_animating = any
	_reveal_end = _clock + reveal_dur + 0.05 if any else 0.0

func is_reveal_animating() -> bool:
	return _reveal_animating

func reveal_start_at(cell: Vector2i) -> float:
	if reveal_img == null or cell.x < 0 or cell.y < 0 or cell.x >= MapData.FOG_N or cell.y >= MapData.FOG_N:
		return 0.0
	return reveal_img.get_pixel(cell.x, cell.y).r

func _build_travel_dialog() -> void:
	travel_dialog = ConfirmationDialog.new()
	travel_dialog.name = "TravelConfirm"
	travel_dialog.title = "Spirit Array"
	travel_dialog.ok_button_text = "Step through"
	travel_dialog.cancel_button_text = "Stay"
	travel_dialog.process_mode = Node.PROCESS_MODE_ALWAYS
	travel_dialog.confirmed.connect(_on_travel_confirmed)
	travel_dialog.canceled.connect(cancel_travel)
	add_child(travel_dialog)
	travel_dialog.visible = false

func _build_note_editor() -> void:
	note_edit = LineEdit.new()
	note_edit.name = "NoteEdit"
	note_edit.visible = false
	note_edit.process_mode = Node.PROCESS_MODE_ALWAYS
	note_edit.placeholder_text = "Write a margin note…  (Enter to keep, Esc to cancel)"
	note_edit.add_theme_font_override("font", MapArt.hand())
	note_edit.add_theme_font_size_override("font_size", 16)
	note_edit.add_theme_color_override("font_color", MapArt.INK)
	note_edit.add_theme_color_override("font_placeholder_color", Color(MapArt.INK, 0.45))
	note_edit.add_theme_color_override("caret_color", MapArt.RED_INK)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.94, 0.90, 0.81, 0.96)
	sb.border_color = Color(MapArt.RED_INK, 0.8)
	sb.set_border_width_all(1)
	sb.content_margin_left = 8.0
	sb.content_margin_right = 8.0
	sb.content_margin_top = 4.0
	sb.content_margin_bottom = 4.0
	note_edit.add_theme_stylebox_override("normal", sb)
	note_edit.add_theme_stylebox_override("focus", sb)
	note_edit.text_submitted.connect(_on_note_submitted)
	sheet.add_child(note_edit)

func _build_title() -> void:
	title_text = ScrollArt.map_title()
	title_panel = Panel.new()
	title_panel.name = "TitleSlip"
	var slip := StyleBoxFlat.new()
	slip.bg_color = Color(0.945, 0.895, 0.775, 0.95)
	slip.border_color = Color(MapArt.INK, 0.55)
	slip.set_border_width_all(1)
	slip.set_corner_radius_all(2)
	slip.shadow_color = Color(0.08, 0.05, 0.02, 0.22)
	slip.shadow_size = 4
	title_panel.add_theme_stylebox_override("panel", slip)
	title_panel.position = Vector2(30, 26)
	title_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.add_child(title_panel)
	title = Label.new()
	title.name = "Title"
	title.text = ScrollArt.vertical_text(title_text)
	title.add_theme_font_override("font", MapArt.serif())
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_constant_override("line_spacing", 2)
	title.add_theme_color_override("font_color", Color(MapArt.INK, 0.92))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_panel.add_child(title)
	var lines := title.text.split("\n")
	var f := MapArt.serif()
	var widest := 0.0
	for line in lines:
		widest = maxf(widest, f.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x)
	var min := title.get_minimum_size()
	if min.y <= 1.0:
		min = Vector2(widest, float(lines.size()) * 25.0)
	var title_h := maxf(min.y, float(lines.size()) * 24.0)
	var seal_y := 12.0 + title_h + 12.0
	var panel_h := seal_y + SEAL_SIZE + 12.0
	title_panel.size = Vector2(TITLE_W, panel_h)
	title.custom_minimum_size = Vector2(TITLE_W - 20.0, title_h)
	title.size = Vector2(TITLE_W - 20.0, title_h)
	title.position = Vector2(10.0, 12.0)
	seal = SealStamp.new()
	seal.name = "Seal"
	seal.position = Vector2((TITLE_W - SEAL_SIZE) * 0.5, seal_y)
	seal.size = Vector2(SEAL_SIZE, SEAL_SIZE)
	seal.mouse_filter = Control.MOUSE_FILTER_IGNORE
	seal.custom_minimum_size = seal.size
	title_panel.add_child(seal)
	seal_rect = Rect2(title_panel.position + seal.position, seal.size)

func _build_legend() -> void:
	legend = PanelContainer.new()
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.94, 0.885, 0.765, 0.94)
	box.border_color = Color(MapArt.INK, 0.7)
	box.set_border_width_all(1)
	box.set_content_margin_all(12)
	box.shadow_color = Color(0.08, 0.05, 0.02, 0.22)
	box.shadow_size = 6
	legend.add_theme_stylebox_override("panel", box)
	legend.anchor_left = 1.0
	legend.anchor_right = 1.0
	legend.offset_left = -222
	legend.offset_right = -30
	legend.offset_top = 26
	legend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.add_child(legend)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 3)
	legend.add_child(col)
	var head := Label.new()
	head.text = LEGEND_HEAD + "  ·  L"
	head.add_theme_font_override("font", MapArt.serif())
	head.add_theme_font_size_override("font_size", 16)
	head.add_theme_color_override("font_color", MapArt.INK)
	col.add_child(head)
	var rule := ColorRect.new()
	rule.color = Color(MapArt.INK, 0.4)
	rule.custom_minimum_size = Vector2(0, 1)
	col.add_child(rule)
	for t in data.type_list:
		var row_text := str(data.types[t].label)
		if t == "track":
			row_text = "Pilgrim Road"
		_legend_row(col, t, row_text)
	_legend_row(col, "_fog", "Mist")
	discoveries_label = Label.new()
	discoveries_label.add_theme_font_override("font", MapArt.serif())
	discoveries_label.add_theme_font_size_override("font_size", 13)
	discoveries_label.add_theme_color_override("font_color", Color(MapArt.INK, 0.92))
	col.add_child(discoveries_label)
	update_discoveries_label()
	legend_tab = Label.new()
	legend_tab.text = LEGEND_HEAD + "  ·  L"
	legend_tab.add_theme_font_override("font", MapArt.serif())
	legend_tab.add_theme_font_size_override("font_size", 15)
	legend_tab.add_theme_color_override("font_color", MapArt.INK)
	legend_tab.add_theme_color_override("font_outline_color", Color(0.94, 0.885, 0.765, 0.95))
	legend_tab.add_theme_constant_override("outline_size", 6)
	legend_tab.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	legend_tab.anchor_left = 1.0
	legend_tab.anchor_right = 1.0
	legend_tab.offset_left = -196
	legend_tab.offset_right = -30
	legend_tab.offset_top = 26
	legend_tab.offset_bottom = 50
	legend_tab.mouse_filter = Control.MOUSE_FILTER_IGNORE
	legend_tab.visible = false
	sheet.add_child(legend_tab)

func _build_tooltip() -> void:
	tooltip = PanelContainer.new()
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.93, 0.88, 0.75, 0.96)
	box.border_color = Color(MapArt.INK, 0.75)
	box.set_border_width_all(1)
	box.set_content_margin_all(8)
	box.shadow_color = Color(0, 0, 0, 0.25)
	box.shadow_size = 5
	tooltip.add_theme_stylebox_override("panel", box)
	tooltip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tooltip.visible = false
	sheet.add_child(tooltip)
	tooltip_label = Label.new()
	tooltip_label.add_theme_font_override("font", MapArt.serif())
	tooltip_label.add_theme_font_size_override("font_size", 14)
	tooltip_label.add_theme_color_override("font_color", MapArt.INK)
	tooltip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tooltip.add_child(tooltip_label)

func _legend_row(col: VBoxContainer, type: String, text: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	col.add_child(row)
	var sw := LegendSwatch.new()
	sw.data = data
	sw.type = type
	sw.custom_minimum_size = Vector2(16, 16)
	row.add_child(sw)
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", MapArt.serif())
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", Color(MapArt.INK, 0.92))
	row.add_child(l)

func _invalidate() -> void:
	if ink != null:
		ink.invalidate_labels()
	_hover_idx = -2

## The "Discoveries n/total" line in the scroll legend.
func update_discoveries_label() -> void:
	if discoveries_label == null:
		return
	var d: Discoveries = data.discoveries if data else null
	var n := d.discovery_count() if d else 0
	var total := d.total_count() if d else 0
	discoveries_label.text = "Discoveries %d/%d" % [n, total]

func _on_poi_discovered(_id: String, _display_name: String, _kind: String) -> void:
	update_discoveries_label()

## Rectangles (sheet px) the labels must stay clear of.
func title_rect() -> Rect2:
	if title_panel == null:
		return Rect2()
	if title_panel.size.x > 0.0 and title_panel.size.y > 0.0:
		return Rect2(title_panel.position, title_panel.size).grow(4.0)
	if title == null:
		return Rect2()
	var ms := title.get_minimum_size()
	if ms.x <= 0.0:
		var f := title.get_theme_font("font")
		var fs := title.get_theme_font_size("font_size")
		ms = Vector2(maxf(TITLE_W - 16.0, f.get_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x), f.get_height(fs))
	return Rect2(title_panel.position - Vector2(4, 4), Vector2(maxf(ms.x + 16.0, TITLE_W), ms.y + 16.0))

func legend_rect() -> Rect2:
	if legend == null or _legend_collapsed:
		return Rect2()
	var r := legend.get_rect()
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		r = Rect2(Vector2(sheet.size.x - 222.0, 26.0), Vector2(192.0, 240.0))
	return r.grow(4.0)

func legend_tab_rect() -> Rect2:
	if legend_tab == null or not _legend_collapsed:
		return Rect2()
	var r := legend_tab.get_rect()
	if r.size.x <= 0.0:
		var s := legend_tab.get_minimum_size()
		r = Rect2(Vector2(sheet.size.x - 30.0 - s.x, 26.0), s)
	return r.grow(4.0)

func toggle_legend() -> void:
	_legend_collapsed = not _legend_collapsed
	legend.visible = not _legend_collapsed
	legend_tab.visible = _legend_collapsed
	_invalidate()
	if ink:
		ink.queue_redraw()

# ---------------------------------------------------------------- open / close

func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		if _handle_pad_button(event as InputEventJoypadButton):
			get_viewport().set_input_as_handled()
		return
	if event is InputEventJoypadMotion:
		if _handle_pad_motion(event as InputEventJoypadMotion):
			get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if _note_editing:
		if event.keycode == KEY_ESCAPE:
			cancel_note()
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("map"):
		if is_open:
			close()
		elif not UiScreen.any_open(get_tree(), self) and not Game.vitals().dead:
			open()
		else:
			return
		get_viewport().set_input_as_handled()
	elif is_open and event.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()
	elif is_open and event.keycode == KEY_L:
		toggle_legend()
		get_viewport().set_input_as_handled()
	elif is_open and event.keycode == KEY_T:
		start_note_at_pointer()
		get_viewport().set_input_as_handled()

# ---------------------------------------------------------------- gamepad

## A to travel to / confirm the spirit array under the centre crosshair.
func pad_confirm() -> bool:
	if not is_open or _note_editing:
		return false
	if travel_dialog != null and travel_dialog.visible and pending_travel != "":
		return confirm_travel()
	var target := pad_travel_target()
	if target == "":
		return false
	return request_travel(target)

## Array id of the attuned spirit array under / nearest the centre crosshair.
func pad_travel_target() -> String:
	if data == null or data.travel == null or sheet == null:
		return ""
	var at := sheet.size * 0.5
	var id := travel_target_at_screen(at)
	if id != "":
		return id
	var best := ""
	var best_d := PAD_TRAVEL_PICK_PX
	for a in data.travel.arrays:
		if not data.travel.attuned.has(str(a.id)):
			continue
		var d := world_to_sheet(a.pos).distance_to(at)
		if d <= best_d:
			best_d = d
			best = str(a.id)
	return best

## Y: sets, snaps or clears the waypoint under the centre crosshair.
func pad_waypoint() -> bool:
	if not is_open or _note_editing or sheet == null:
		return false
	set_waypoint_at_screen(sheet.size * 0.5)
	return true

## B: cancels a note or travel prompt, else rolls the map shut.
func pad_close() -> bool:
	if not is_open:
		return false
	if _note_editing:
		cancel_note()
	elif travel_dialog != null and travel_dialog.visible:
		cancel_travel()
	else:
		close()
	return true

func _handle_pad_button(event: InputEventJoypadButton) -> bool:
	if not event.pressed or event.is_echo() or not is_open:
		return false
	if _note_editing:
		if event.button_index == JOY_BUTTON_B:
			cancel_note()
			return true
		return false
	_pad_mode = true
	match event.button_index:
		JOY_BUTTON_A:
			pad_confirm()
		JOY_BUTTON_Y:
			pad_waypoint()
		JOY_BUTTON_B:
			pad_close()
		JOY_BUTTON_X:
			start_note_at_pointer()
		JOY_BUTTON_LEFT_SHOULDER:
			_zoom_by(1.0 / ZOOM_STEP, sheet.size * 0.5)
		JOY_BUTTON_RIGHT_SHOULDER:
			_zoom_by(ZOOM_STEP, sheet.size * 0.5)
		JOY_BUTTON_BACK:
			toggle_legend()
		_:
			return false
	return true

func _handle_pad_motion(event: InputEventJoypadMotion) -> bool:
	var axis := event.axis
	var v := event.axis_value
	match axis:
		JOY_AXIS_LEFT_X:
			_pad_move.x = v
		JOY_AXIS_LEFT_Y:
			_pad_move.y = v
		JOY_AXIS_TRIGGER_LEFT:
			_pad_triggers.x = v
		JOY_AXIS_TRIGGER_RIGHT:
			_pad_triggers.y = v
		_:
			return false
	if not is_open:
		return false
	_pad_mode = true
	return true

## Left stick pans, triggers zoom round the centre crosshair, smoothly while held.
func _step_pad(delta: float) -> void:
	if not is_open or _note_editing or sheet == null:
		return
	if travel_dialog != null and travel_dialog.visible:
		return
	if _pad_move.length() > PAD_DEADZONE:
		var amount := clampf((_pad_move.length() - PAD_DEADZONE) / (1.0 - PAD_DEADZONE), 0.0, 1.0)
		var dir := _pad_move.normalized() * amount
		_pad_mode = true
		pan(Vector2(-dir.x, -dir.y) * PAD_PAN_SPEED * delta)
	var tz := _pad_triggers.y - _pad_triggers.x
	if absf(tz) > 0.12:
		_pad_mode = true
		_zoom_by(exp(PAD_ZOOM_RATE * clampf(tz, -1.0, 1.0) * delta), sheet.size * 0.5)

func toggle() -> void:
	if is_open:
		close()
	else:
		open()

func open() -> void:
	if is_open:
		return
	is_open = true
	_mouse_before = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	zoom = 1.6
	_vzoom = zoom
	_zoom_pin_px = Vector2(-1, -1)
	_inertia = Vector2.ZERO
	_drag = false
	_pad_mode = false
	_pad_move = Vector2.ZERO
	_pad_triggers = Vector2.ZERO
	if is_instance_valid(data.player):
		center = Vector2(data.player.global_position.x, data.player.global_position.z)
	_clamp_center()
	data.refresh()
	update_discoveries_label()
	visible = true
	add_to_group("ui_screen")
	get_tree().paused = true
	_refresh_fog()
	_replay_reveals()
	_sync_regions()
	_sync_lairs()
	_apply_view()
	_invalidate()
	_animate(true)
	Game.sfx("map_open")

func close() -> void:
	if not is_open:
		return
	is_open = false
	remove_from_group("ui_screen")
	_drag = false
	_pad_mode = false
	_pad_move = Vector2.ZERO
	_pad_triggers = Vector2.ZERO
	_inertia = Vector2.ZERO
	_zoom_pin_px = Vector2(-1, -1)
	if _note_editing:
		_finish_note()
	if pending_travel != "":
		cancel_travel()
	if tooltip:
		tooltip.visible = false
	get_tree().paused = false
	Input.mouse_mode = _mouse_before
	_animate(false)
	Game.sfx("map_close")

func _animate(opening: bool) -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	sheet.pivot_offset = sheet.size * 0.5
	sheet.rotation = 0.0
	_tween = create_tween().set_parallel(true)
	_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT if opening else Tween.EASE_IN)
	var t := OPEN_TIME if opening else CLOSE_TIME
	# Unrolling: the scroll opens from a thin rolled strip to the full sheet.
	if opening:
		root.modulate.a = 0.0
		sheet.scale = Vector2(0.035, 0.9)
	_tween.tween_property(root, "modulate:a", 1.0 if opening else 0.0, t)
	_tween.tween_property(sheet, "scale", Vector2.ONE if opening else Vector2(0.035, 0.9), t)
	if not opening:
		_tween.chain().tween_callback(_finish_close)

func _finish_close() -> void:
	if not is_open:
		visible = false

# ---------------------------------------------------------------- view

## Design px per metre at zoom 1: the whole 128 m survey fits the sheet's height.
func base_ppm() -> float:
	var s := sheet.size if sheet.size.y > 0.0 else Vector2(1228, 668)
	return (s.y - 40.0) / (MapData.HALF * 2.0)

func ppm() -> float:
	return base_ppm() * _vzoom

## The eased zoom actually drawn (approaches `zoom` after the wheel turns).
func view_zoom() -> float:
	return _vzoom

## Screen rects of the labels drawn on the last redraw (skipped labels are excluded).
func placed_label_rects() -> Array[Rect2]:
	var out: Array[Rect2] = []
	if ink == null:
		return out
	ink._ensure_placement()
	out.assign(ink._l_rect)
	return out

func world_to_sheet(w: Vector2) -> Vector2:
	return sheet.size * 0.5 + (w - center) * ppm()

func sheet_to_world(s: Vector2) -> Vector2:
	return center + (s - sheet.size * 0.5) / ppm()

## Zooms to `z` (kept within 1-4×) keeping the world point under `around` (sheet px) still.
func set_zoom(z: float, around := Vector2(-1, -1)) -> void:
	if around.x < 0.0:
		around = sheet.size * 0.5
	var pin := sheet_to_world(around)
	zoom = clampf(z, MIN_ZOOM, MAX_ZOOM)
	_vzoom = zoom
	_zoom_pin_px = Vector2(-1, -1)
	center = pin - (around - sheet.size * 0.5) / ppm()
	_clamp_center()
	_apply_view()

func _zoom_by(factor: float, around: Vector2) -> void:
	var nz := clampf(zoom * factor, MIN_ZOOM, MAX_ZOOM)
	if is_equal_approx(nz, zoom):
		return
	if _zoom_pin_px.x < 0.0 or _zoom_pin_px.distance_to(around) > 24.0:
		_zoom_pin_px = around
		_zoom_pin_w = sheet_to_world(around)
	zoom = nz

func pan(by_px: Vector2) -> void:
	center -= by_px / ppm()
	_clamp_center()
	_apply_view()

func _clamp_center() -> void:
	var half_view := sheet.size * 0.5 / ppm() if sheet.size.x > 0.0 else Vector2.ZERO
	for i in 2:
		var room := MapData.HALF + 6.0 - half_view[i]
		center[i] = clampf(center[i], -maxf(room, 0.0), maxf(room, 0.0))

func _apply_view() -> void:
	paper.material.set_shader_parameter("center", center)
	paper.material.set_shader_parameter("ppm", ppm())
	paper.material.set_shader_parameter("size", sheet.size)
	ink.queue_redraw()

func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton or event is InputEventMouseMotion:
		_pad_mode = false
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_by(ZOOM_STEP, mb.position)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_by(1.0 / ZOOM_STEP, mb.position)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			_drag = mb.pressed
			if mb.pressed:
				_inertia = Vector2.ZERO
				_drag_t = Time.get_ticks_usec()
				_left_down_px = mb.position
				_left_down_t = Time.get_ticks_msec()
				_left_moved = false
				_zoom_pin_px = Vector2(-1, -1)
			else:
				if Time.get_ticks_usec() - _drag_t > 90000:
					_inertia = Vector2.ZERO
				if not _left_moved and mb.position.distance_to(_left_down_px) <= CLICK_PX and Time.get_ticks_msec() - _left_down_t <= CLICK_MS:
					var target := travel_target_at_screen(mb.position)
					if target != "":
						request_travel(target)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			if not remove_note_at_screen(mb.position):
				set_waypoint_at_screen(mb.position)
		ink.accept_event()
	elif event is InputEventMouseMotion:
		if _drag:
			var rel := (event as InputEventMouseMotion).relative
			if (event as InputEventMouseMotion).position.distance_to(_left_down_px) > CLICK_PX:
				_left_moved = true
			pan(rel)
			var now := Time.get_ticks_usec()
			var dt := maxf((now - _drag_t) / 1000000.0, 0.001)
			_inertia = _inertia.lerp(rel / dt, 0.5).limit_length(MAX_FLING)
			_drag_t = now
		ink.accept_event()

# ---------------------------------------------------------------- waypoint

## Right-click on the sheet: snaps to a marker/site near `sheet_pos` and names the
## waypoint after it; on empty ground drops a plain waypoint; on the waypoint clears it.
func set_waypoint_at_screen(sheet_pos: Vector2) -> void:
	if data == null or ink == null:
		return
	ink._ensure_placement()
	if data.waypoint:
		var wp_at := world_to_sheet(MinimapMarksLive.at(data.waypoint))
		if wp_at.distance_to(sheet_pos) <= 14.0:
			data.clear_waypoint()
			_invalidate()
			ink.queue_redraw()
			return
	var i := ink.nearest_marker(sheet_pos, SNAP_PX)
	if i >= 0:
		var at := ink._hv_world[i]
		var label := ink._hv_name[i]
		data.set_waypoint(at)
		if data.waypoint and label != "":
			data.waypoint.label = label
	else:
		data.set_waypoint(sheet_to_world(sheet_pos))
	_invalidate()
	ink.queue_redraw()

# ---------------------------------------------------------------- spirit arrays

## Array id of an attuned spirit array under `sheet_pos`, or "".
func travel_target_at_screen(sheet_pos: Vector2) -> String:
	if data == null or data.travel == null:
		return ""
	for a in data.travel.arrays:
		if not data.travel.attuned.has(str(a.id)):
			continue
		var at := world_to_sheet(a.pos)
		if at.distance_to(sheet_pos) <= TRAVEL_PICK_PX:
			return str(a.id)
	return ""

## Opens the confirmation for travelling to array `id`. False when it is not attuned.
func request_travel(id: String) -> bool:
	if data == null or data.travel == null or not data.travel.attuned.has(id):
		return false
	var a: Dictionary = data.travel.array_by_id(id)
	if a.is_empty():
		return false
	pending_travel = id
	if travel_dialog:
		travel_dialog.dialog_text = "Walk the spirit array?\n\nStep through to %s." % str(a.name)
		travel_dialog.popup_centered()
	return true

func _on_travel_confirmed() -> void:
	confirm_travel()

## Confirms the pending trip: closes the map, fades and moves the player. Blocked in combat
## or with an enemy within 15 m (kept open with a notice).
func confirm_travel() -> bool:
	var id := pending_travel
	pending_travel = ""
	if travel_dialog:
		travel_dialog.hide()
	if id == "" or data == null or data.travel == null:
		return false
	var why: String = data.travel.can_travel(id)
	if why != "":
		data.travel.notify(data.travel.blocked_text(why))
		return false
	close()
	return data.travel.travel_to(id)

func cancel_travel() -> void:
	pending_travel = ""
	if travel_dialog:
		travel_dialog.hide()

# ---------------------------------------------------------------- player notes

func _on_notes_changed() -> void:
	_invalidate()
	if ink:
		ink.queue_redraw()

## T on the scroll: opens a small LineEdit at the pointer to write a margin note.
func start_note_at_pointer() -> bool:
	if not is_open or note_edit == null or data == null or data.travel == null or _note_editing:
		return false
	if data.travel.notes.size() >= data.travel.max_notes:
		data.travel.notify("The margin is full (%d notes)." % data.travel.max_notes)
		return false
	var pos := _pointer()
	if not Rect2(Vector2.ZERO, sheet.size).has_point(pos):
		pos = sheet.size * 0.5
	_note_at = sheet_to_world(pos)
	_note_editing = true
	note_edit.max_length = data.travel.note_max_length
	note_edit.text = ""
	note_edit.size = Vector2(280, 34)
	var p := pos + Vector2(10, 10)
	p.x = clampf(p.x, 8.0, maxf(8.0, sheet.size.x - 288.0))
	p.y = clampf(p.y, 8.0, maxf(8.0, sheet.size.y - 42.0))
	note_edit.position = p
	note_edit.visible = true
	note_edit.grab_focus()
	Game.sfx("ui_open")
	return true

func _on_note_submitted(text: String) -> void:
	commit_note(text)

func commit_note(text: String) -> bool:
	if not _note_editing:
		return false
	var ok := false
	if data and data.travel:
		ok = data.travel.add_note(_note_at, text)
		if not ok and text.strip_edges() != "":
			data.travel.notify("The margin is full (%d notes)." % data.travel.max_notes)
	_finish_note()
	if ok:
		_invalidate()
		if ink:
			ink.queue_redraw()
	return ok

func cancel_note() -> void:
	_finish_note()

func _finish_note() -> void:
	_note_editing = false
	if note_edit:
		note_edit.visible = false
		note_edit.text = ""
		note_edit.release_focus()

func is_editing_note() -> bool:
	return _note_editing

## Right-click on a player note removes it; returns true when one was removed.
func remove_note_at_screen(sheet_pos: Vector2) -> bool:
	if data == null or data.travel == null:
		return false
	var best := -1
	var best_d := NOTE_PICK_PX
	for i in data.travel.notes.size():
		var at := world_to_sheet(data.travel.notes[i].pos)
		var d := at.distance_to(sheet_pos)
		if d <= best_d:
			best_d = d
			best = i
	if best < 0:
		return false
	var ok: bool = data.travel.remove_note(best)
	if ok:
		_invalidate()
		if ink:
			ink.queue_redraw()
	return ok

# ---------------------------------------------------------------- hover

## Tooltip text for the marker under the cursor, or "" if none.
func hovered_text() -> String:
	if data == null or ink == null:
		return ""
	ink._ensure_placement()
	var i := ink.hover_index(_pointer())
	return ink.hover_text(i) if i >= 0 else ""

func _hover_at(sheet_pos: Vector2) -> String:
	if data == null or ink == null:
		return ""
	ink._ensure_placement()
	var i := ink.hover_index(sheet_pos)
	return ink.hover_text(i) if i >= 0 else ""

## Test hook: pin the pointer to a sheet position (Vector2.INF releases it).
func _set_pointer_sheet(p: Vector2) -> void:
	_pad_mode = false
	_pointer_fixed = p

## The pad's centre crosshair in sheet px (the mouse uses its own position instead).
func pad_cursor() -> Vector2:
	if sheet == null:
		return Vector2.ZERO
	return sheet.size * 0.5

func _pointer() -> Vector2:
	if _pad_mode and sheet != null:
		return pad_cursor()
	if _pointer_fixed != Vector2.INF:
		return _pointer_fixed
	return ink.get_local_mouse_position()

## Number of loot clusters (groups of 2+ pickups sharing one counted icon) drawn.
func cluster_count() -> int:
	if ink == null:
		return 0
	ink._ensure_placement()
	var n := 0
	for c in ink._c_count:
		if c > 1:
			n += 1
	return n

func _step_motion(delta: float) -> void:
	if not is_open:
		return
	if _vzoom != zoom:
		var k := 1.0 - exp(-ZOOM_EASE * delta)
		_vzoom = lerpf(_vzoom, zoom, k)
		if absf(_vzoom - zoom) < 0.0005:
			_vzoom = zoom
		var anchor := _zoom_pin_px
		if anchor.x < 0.0:
			anchor = sheet.size * 0.5
			_zoom_pin_w = sheet_to_world(anchor)
		center = _zoom_pin_w - (anchor - sheet.size * 0.5) / ppm()
		_clamp_center()
		_apply_view()
	if not _drag and _inertia.length_squared() > 400.0:
		center -= _inertia * delta / ppm()
		_inertia *= exp(-DRAG_FRICTION * delta)
		_clamp_center()
		_apply_view()
	elif not _drag:
		_inertia = Vector2.ZERO

func _process(delta: float) -> void:
	if not visible:
		return
	_clock += delta
	if _reveal_animating:
		if _clock >= _reveal_end:
			_reveal_animating = false
			paper.material.set_shader_parameter("now", _reveal_end)
		else:
			paper.material.set_shader_parameter("now", _clock)
	_step_motion(delta)
	_step_pad(delta)
	if _fog_dirty:
		_refresh_fog()
	var m := _pointer()
	var inside := is_open and Rect2(Vector2.ZERO, sheet.size).has_point(m)
	var over_fog := inside and not _drag and absf(sheet_to_world(m).x) < MapData.HALF and absf(sheet_to_world(m).y) < MapData.HALF and not data.is_explored(Vector3(sheet_to_world(m).x, 0, sheet_to_world(m).y))
	_update_hover(m, inside)
	fog_tip.modulate.a = move_toward(fog_tip.modulate.a, 1.0 if over_fog and not _drag and not tooltip.visible else 0.0, delta * 4.0)
	if fog_tip.modulate.a > 0.0:
		fog_tip.position = m + Vector2(16, 12)
	ink.queue_redraw()

func _update_hover(m: Vector2, inside: bool) -> void:
	var idx := -1
	if inside and not _drag:
		idx = ink.hover_index(m)
	if idx != _hover_idx:
		_hover_idx = idx
		_hover_text = ink.hover_text(idx) if idx >= 0 else ""
	if _hover_text != "" and inside and not _drag:
		if tooltip_label.text != _hover_text:
			tooltip_label.text = _hover_text
			tooltip.reset_size()
		tooltip.visible = true
		var ts := tooltip.get_combined_minimum_size()
		var p := m + TIP_OFFSET
		if p.x + ts.x > sheet.size.x - 6.0:
			p.x = m.x - ts.x - 12.0
		if p.y + ts.y > sheet.size.y - 6.0:
			p.y = m.y - ts.y - 12.0
		tooltip.position = p
	else:
		tooltip.visible = false

func _refresh_fog() -> void:
	_fog_dirty = false
	MapArt.write_fog(fog_img, data.fog())
	fog_tex.update(fog_img)


## The marker type a marker draws as: the player's waypoint is the pin, not the quest "!".
static func marker_type(d: MapData, m: MapData.Mark) -> String:
	return "waypoint" if (m == d.waypoint or m.id == "waypoint") else m.type

## Glyph size multiplier for markers in data.extra: sense herbs are small so beasts, demons
## and arrays stand out; the waypoint pin keeps the full size.
static func extra_scale(type: String) -> float:
	match type:
		"sense_herb":
			return 0.58
		"sense_beast":
			return 1.02
		"sense_demon":
			return 1.18
		"sense_array":
			return 0.92
		"poi_spring":
			return 1.05
		"poi_cave":
			return 1.05
		"poi_sect":
			return 1.18
		"poi_hint":
			return 0.85
	return 1.2


## Everything inked on the sheet (redrawn while the map is open; the game is paused then).
class WorldMapInk extends Control:
	const K_REGION := 0
	const K_SITE := 1
	const K_NOTE := 2
	const K_RUIN := 3
	const K_MARK := 4
	const K_WP := 5
	const K_PNOTE := 6

	var map: WorldMap
	var _t := 0.0
	# Cached label placement: rebuilt only when the view or the marker list changes.
	var _place_valid := false
	var _sig_zoom := -1.0
	var _sig_center := Vector2.INF
	var _sig_size := Vector2.ZERO
	var _sig_grave := Vector2.INF
	var _sig_me := Vector2.INF
	var _sig_legend := false
	var _glyph_r := 6.0
	var _rsize := 20
	var labels_placed := 0
	var labels_skipped := 0
	var _l_text := PackedStringArray()
	var _l_at := PackedVector2Array()
	var _l_rect: Array[Rect2] = []
	var _l_size := PackedInt32Array()
	var _l_kind := PackedInt32Array()
	var _l_tilt := PackedFloat32Array()
	var _l_col: Array[Color] = []
	var _f_text := PackedStringArray()
	var _f_at := PackedVector2Array()
	# Fixed obstacles (title, legend, rose, hint) and marker icon boxes.
	var _hard: Array[Rect2] = []
	var _icons: Array[Rect2] = []
	# Loot clusters: sheet pos, count, glyph type, colour, label ("×N"), hover name/type/world.
	var _c_pos := PackedVector2Array()
	var _c_count := PackedInt32Array()
	var _c_glyph := PackedStringArray()
	var _c_col: Array[Color] = []
	var _c_label := PackedStringArray()
	# Hover entries, parallel arrays (no per-frame allocations).
	var _hv_pos := PackedVector2Array()
	var _hv_r := PackedFloat32Array()
	var _hv_world := PackedVector2Array()
	var _hv_name := PackedStringArray()
	var _hv_type := PackedStringArray()
	var _hv_prio := PackedInt32Array()
	var _hv_wp := PackedByteArray()
	# Waypoint line and its distance label (kept clear of every other label).
	var _wp_on := false
	var _wp_from := Vector2.ZERO
	var _wp_to := Vector2.ZERO
	var _wp_dist := ""
	var _wp_label_rect := Rect2()

	func invalidate_labels() -> void:
		_place_valid = false

	func _ensure_placement() -> void:
		var d := map.data
		if d == null or map.sheet == null:
			return
		var g := d.grave()
		var me := Vector2.ZERO
		if is_instance_valid(d.player):
			me = Vector2(d.player.global_position.x, d.player.global_position.z)
		if _place_valid and _sig_zoom == map._vzoom and _sig_center == map.center and _sig_size == map.sheet.size and _sig_grave == g and _sig_me == me and _sig_legend == map._legend_collapsed:
			return
		_place_valid = true
		_sig_zoom = map._vzoom
		_sig_center = map.center
		_sig_size = map.sheet.size
		_sig_grave = g
		_sig_me = me
		_sig_legend = map._legend_collapsed
		_build_placement()

	func _add_icon(at: Vector2, r: float) -> void:
		_icons.append(Rect2(at - Vector2(r, r), Vector2(r * 2.0, r * 2.0)))

	func _add_hover(nm: String, tp: String, w: Vector2, at: Vector2, r: float, prio: int, is_wp := false) -> void:
		_hv_pos.append(at)
		_hv_r.append(r)
		_hv_world.append(w)
		_hv_name.append(nm)
		_hv_type.append(tp)
		_hv_prio.append(prio)
		_hv_wp.append(1 if is_wp else 0)

	func _type_label(d: MapData, type: String) -> String:
		return str(d.types.get(type, {}).get("label", type))

	func _type_prio(d: MapData, type: String) -> int:
		return int(d.types.get(type, {}).get("priority", 1))

	static func _loot_rank(type: String) -> int:
		if type.ends_with("rare"):
			return 2
		if type.ends_with("uncommon"):
			return 1
		return 0

	func _build_placement() -> void:
		var d := map.data
		var ppm := map.ppm()
		_glyph_r = clampf(3.0 + ppm * 0.6, 5.0, 10.0)
		_rsize = int(clampf(14.0 + map.zoom * 4.0, 16.0, 30.0))
		_l_text.clear()
		_l_at.clear()
		_l_rect.clear()
		_l_size.clear()
		_l_kind.clear()
		_l_tilt.clear()
		_l_col.clear()
		_f_text.clear()
		_f_at.clear()
		_hard.clear()
		_icons.clear()
		_c_pos.clear()
		_c_count.clear()
		_c_glyph.clear()
		_c_col.clear()
		_c_label.clear()
		_hv_pos.clear()
		_hv_r.clear()
		_hv_world.clear()
		_hv_name.clear()
		_hv_type.clear()
		_hv_prio.clear()
		_hv_wp.clear()
		labels_placed = 0
		labels_skipped = 0
		var glyph_r := _glyph_r
		var serif := MapArt.serif()
		var hand := MapArt.hand()
		var caps := MapArt.caps()
		var sw := map.sheet.size
		var me := d.player
		var me_xz := Vector2(me.global_position.x, me.global_position.z) if is_instance_valid(me) else Vector2.ZERO
		# 0) fixed obstacles: title, legend (or its tab), compass rose, scale, hint strip
		_hard.append(map.title_rect())
		_hard.append(map.legend_rect())
		_hard.append(map.legend_tab_rect())
		_hard.append(Rect2(30.0, sw.y - 126.0, 68.0, 72.0))
		_hard.append(Rect2(112.0, sw.y - 70.0, 140.0, 26.0))
		_hard.append(Rect2(0.0, sw.y - WorldMap.FOG_HINT_H, sw.x, WorldMap.FOG_HINT_H))
		# the scroll's silk mounting and wooden rollers frame the painting
		var paper_l := WorldMap.ROLLER_W + WorldMap.SIDE_SILK
		_hard.append(Rect2(0.0, 0.0, paper_l, sw.y))
		_hard.append(Rect2(sw.x - paper_l, 0.0, paper_l, sw.y))
		_hard.append(Rect2(0.0, 0.0, sw.x, WorldMap.MOUNT_H))
		_hard.append(Rect2(0.0, sw.y - WorldMap.MOUNT_H, sw.x, WorldMap.MOUNT_H))
		# 1) loot clusters: pickups within ~14 screen px become one counted icon
		var lp := PackedVector2Array()
		var lw := PackedVector2Array()
		var lt := PackedStringArray()
		for m in d.loot:
			if m.pos.distance_squared_to(me_xz) < MapData.LOOT_NEAR * MapData.LOOT_NEAR and is_instance_valid(m.node) and m.node.is_inside_tree():
				lp.append(map.world_to_sheet(m.pos))
				lw.append(m.pos)
				lt.append(m.type)
		var n := lp.size()
		var used := PackedByteArray()
		used.resize(n)
		var c2 := WorldMap.CLUSTER_PX * WorldMap.CLUSTER_PX
		for i in n:
			if used[i] != 0:
				continue
			used[i] = 1
			var group: Array[int] = [i]
			var changed := true
			while changed:
				changed = false
				for j in n:
					if used[j] != 0:
						continue
					for k in group:
						if lp[j].distance_squared_to(lp[k]) <= c2:
							used[j] = 1
							group.append(j)
							changed = true
							break
			var sum := Vector2.ZERO
			var rep := i
			var rank := -1
			for k in group:
				sum += lp[k]
				var rk := _loot_rank(lt[k])
				if rk > rank:
					rank = rk
					rep = k
			var at := sum / float(group.size())
			var cnt := group.size()
			var rep_type := lt[rep]
			var tl := _type_label(d, rep_type)
			_c_pos.append(at)
			_c_count.append(cnt)
			_c_glyph.append(MapArt.glyph_of(d, rep_type))
			_c_col.append(MapArt.color_of(d, rep_type))
			_c_label.append("×%d" % cnt if cnt > 1 else "")
			var cr := glyph_r * 0.7
			_add_icon(at, cr + 2.5)
			if cnt > 1:
				var ct := "×%d" % cnt
				var cs := serif.get_string_size(ct, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
				var casc := serif.get_ascent(11)
				var cdesc := serif.get_descent(11)
				_icons.append(Rect2(at.x + 5.0, at.y + 12.0 - casc, cs.x, casc + cdesc).grow(1.5))
			var nm := tl if cnt <= 1 else "%s ×%d" % [tl, cnt]
			_add_hover(nm, "Loot", lw[rep], at, cr + 4.0, 2)
		# 2) places: wrecks, barrels and sites
		for m in d.places:
			if not d.is_explored(Vector3(m.pos.x, 0, m.pos.y)):
				continue
			var at := map.world_to_sheet(m.pos)
			var r := glyph_r * (1.15 if m.type == "site" else 0.8)
			_add_icon(at, r)
			var tl := _type_label(d, m.type)
			_add_hover(m.label if m.label != "" else tl, tl, m.pos, at, r + 2.0, _type_prio(d, m.type))
		# 2b) Beast King lairs already found: red seal stamps with a hover name
		for id in d.shown_lairs:
			var l: Dictionary = d.lair_by_id(str(id))
			if l.is_empty():
				continue
			var lpos: Vector2 = l.pos
			var lat := map.world_to_sheet(lpos)
			var lr := clampf(glyph_r * 1.5, 10.0, 18.0)
			_add_icon(lat, lr)
			_add_hover(str(l.get("name", id)), "Beast King Lair", lpos, lat, lr + 4.0, 5)
		# 3) notes
		for n2 in d.notes:
			if not d.is_explored(Vector3(n2.pos.x, 0, n2.pos.y)):
				continue
			var at := map.world_to_sheet(n2.pos) + Vector2(-8, -5)
			_add_icon(at, 4.0)
			if n2.label != "":
				_add_hover(n2.label, _type_label(d, "note"), n2.pos, at, 6.0, _type_prio(d, "note"))
		# 4) the grave, backend markers, quest targets and the waypoint
		var grave := d.grave()
		if grave != Vector2.INF:
			var at := map.world_to_sheet(grave)
			_add_icon(at, glyph_r)
			_add_hover(_type_label(d, "death"), _type_label(d, "death"), grave, at, glyph_r, _type_prio(d, "death"))
		for m in d.dynamic:
			var w := MinimapMarksLive.at(m)
			var at := map.world_to_sheet(w)
			var r := glyph_r * (1.2 if m.type == "quest" else 0.9)
			_add_icon(at, r)
			var tl := _type_label(d, m.type)
			_add_hover(m.label if m.label != "" else tl, tl, w, at, r, _type_prio(d, m.type))
		for m in d.extra:
			var w := MinimapMarksLive.at(m)
			var at := map.world_to_sheet(w)
			var t := WorldMap.marker_type(d, m)
			var r := glyph_r * WorldMap.extra_scale(t)
			_add_icon(at, r)
			var is_wp := t == "waypoint"
			var tl := _type_label(d, t)
			_add_hover(m.label if m.label != "" else tl, tl, w, at, r, _type_prio(d, t), is_wp)
		# 5) enemies shown on the map
		for e in d.enemies:
			if is_instance_valid(e) and d.enemy_shown(e, me_xz):
				var t := "elite" if MapData.is_elite(e) else "enemy"
				var w := Vector2(e.global_position.x, e.global_position.z)
				var at := map.world_to_sheet(w)
				var r := glyph_r * (0.95 if t == "elite" else 0.75)
				_add_icon(at, r)
				var tl := _type_label(d, t)
				_add_hover(tl, tl, w, at, r + 2.0, _type_prio(d, t))
		if is_instance_valid(me):
			_add_icon(map.world_to_sheet(me_xz), 9.0)
		# 6) labels: quest, waypoint and death labels first
		if grave != Vector2.INF:
			_place_mark_label("death", grave, _glyph_r, _type_label(d, "death"))
		for m in d.dynamic:
			if m.label != "":
				_place_mark_label(m.type, MinimapMarksLive.at(m), _glyph_r * (1.2 if m.type == "quest" else 0.9), m.label)
		for m in d.extra:
			if m.label != "":
				_place_mark_label(m.type, MinimapMarksLive.at(m), _glyph_r * WorldMap.extra_scale(WorldMap.marker_type(d, m)), m.label)
		# 7) site names
		for m in d.places:
			if m.type != "site" or m.label == "" or not d.is_explored(Vector3(m.pos.x, 0, m.pos.y)):
				continue
			var at := map.world_to_sheet(m.pos)
			var w := serif.get_string_size(m.label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
			var sr := _glyph_r * 1.15
			_place(serif, m.label, 15, at, at + Vector2(-w * 0.5, -sr - 10.0), MapArt.INK, 0.0, K_SITE, sr + 10.0, false)
		# 8) region names
		for ri in d.regions.size():
			if not map.region_shown(ri):
				continue
			var r: MapData.Mark = d.regions[ri]
			if r.label == "":
				continue
			var at := map.world_to_sheet(r.pos)
			var w := caps.get_string_size(r.label, HORIZONTAL_ALIGNMENT_LEFT, -1, _rsize).x
			_place(caps, r.label, _rsize, at, at - Vector2(w * 0.5, 0.0), Color(MapArt.INK, 0.32), 0.0, K_REGION, 8.0, true)
		# 9) notes
		for n2 in d.notes:
			if n2.label == "" or not d.is_explored(Vector3(n2.pos.x, 0, n2.pos.y)):
				continue
			var at := map.world_to_sheet(n2.pos)
			var tilt := (posmod(hash(n2.label), 7) - 3) * 0.018
			_place(hand, n2.label, 13, at, at, Color(MapArt.RED_INK, 0.85), tilt, K_NOTE, 8.0, false)
		# 9b) the player's own margin notes (always shown, in ink)
		for pn in d.player_notes:
			if pn.label == "":
				continue
			var pat := map.world_to_sheet(pn.pos)
			var pr: Rect2 = Rect2(pat.x - 5.0, pat.y - 5.0, 10.0, 10.0)
			_icons.append(pr)
			_add_hover(pn.label, "Your note", pn.pos, pat, 7.0, 3)
			var ptilt := (posmod(hash(pn.label + str(pn.pos)), 9) - 4) * 0.02
			_place(hand, pn.label, 14, pat, pat + Vector2(5, -4), Color(MapArt.INK, 0.92), ptilt, K_PNOTE, 8.0, false)
		# 10) ruin names
		if map.zoom >= 2.6:
			for i in d.ruins.size():
				if d.ruin_names[i] == "":
					continue
				var rr: Rect2 = d.ruins[i]
				if not d.is_explored(Vector3(rr.get_center().x, 0, rr.get_center().y)):
					continue
				var a := map.world_to_sheet(rr.position)
				_place(serif, d.ruin_names[i], 11, a, a + Vector2(0, -4), Color(MapArt.INK, 0.7), 0.0, K_RUIN, 8.0, false)
		# 11) waypoint line data and its distance label, placed clear of site names
		_wp_on = false
		_wp_label_rect = Rect2()
		if d.waypoint and is_instance_valid(me):
			var ww := MinimapMarksLive.at(d.waypoint)
			_wp_on = true
			_wp_from = map.world_to_sheet(me_xz)
			_wp_to = map.world_to_sheet(ww)
			_wp_dist = "%d m" % roundi(me_xz.distance_to(ww))
			_place_waypoint_distance()

	func _place_mark_label(type: String, w: Vector2, r: float, label: String) -> void:
		if label == "":
			return
		var at := map.world_to_sheet(w)
		_place(MapArt.serif(), label, 13, at, at + Vector2(r + 5.0, 5.0), MapArt.INK, 0.0, K_MARK, r + 6.0, false)

	func _place_waypoint_distance() -> void:
		_wp_label_rect = Rect2()
		var delta := _wp_to - _wp_from
		var total := delta.length()
		if total < 4.0 or _wp_dist == "":
			return
		var dir := delta / total
		var perp := Vector2(-dir.y, dir.x)
		var serif := MapArt.serif()
		var sz := serif.get_string_size(_wp_dist, HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
		var asc := serif.get_ascent(13)
		var desc := serif.get_descent(13)
		var w := sz.x
		var h := asc + desc
		var mid := (_wp_from + _wp_to) * 0.5
		var mid_base := Vector2(mid.x - w * 0.5, mid.y + (asc - desc) * 0.5)
		for i in 48:
			var off := Vector2.ZERO
			var p := mid_base
			if i == 0:
				off = perp * 16.0
			elif i == 1:
				off = -perp * 16.0
			elif i == 2:
				off = perp * 28.0
			elif i == 3:
				off = -perp * 28.0
			elif i < 32:
				var ring := 1 + (i - 4) / 4
				var dist := 40.0 * ring
				var side := (i - 4) % 4
				if side == 0:
					off = perp * dist
				elif side == 1:
					off = -perp * dist
				elif side == 2:
					off = dir * dist
				else:
					off = -dir * dist
			else:
				var k := 0.12 + float(i - 32) * 0.05
				var at := _wp_from + delta * k
				p = Vector2(at.x - w * 0.5, at.y + (asc - desc) * 0.5) + perp * (14.0 if i % 4 < 2 else -14.0)
			var pt := p + off
			var rect := Rect2(pt.x, pt.y - asc, w, h)
			if _collides(rect):
				continue
			_l_text.append(_wp_dist)
			_l_at.append(pt)
			_l_rect.append(rect)
			_l_size.append(13)
			_l_kind.append(K_WP)
			_l_tilt.append(0.0)
			_l_col.append(Color(MapArt.RED_INK, 0.95))
			labels_placed += 1
			_wp_label_rect = rect
			return
		var fallback := Rect2(mid_base.x, mid_base.y - asc, w, h)
		_l_text.append(_wp_dist)
		_l_at.append(mid_base)
		_l_rect.append(fallback)
		_l_size.append(13)
		_l_kind.append(K_WP)
		_l_tilt.append(0.0)
		_l_col.append(Color(MapArt.RED_INK, 0.95))
		labels_placed += 1
		_wp_label_rect = fallback

	func waypoint_label_rect() -> Rect2:
		_ensure_placement()
		return _wp_label_rect

	func site_label_rects() -> Array[Rect2]:
		_ensure_placement()
		var out: Array[Rect2] = []
		for i in _l_rect.size():
			if _l_kind[i] == K_SITE:
				out.append(_l_rect[i])
		return out

	func _place(f: Font, text: String, fsize: int, anchor: Vector2, base: Vector2, col: Color, tilt: float, kind: int, gap: float, faint_allowed: bool) -> void:
		var sz := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize)
		var asc := f.get_ascent(fsize)
		var desc := f.get_descent(fsize)
		var w := sz.x
		var h := asc + desc
		for alt in 5:
			var p := base
			if alt == 1:
				p = Vector2(anchor.x - w * 0.5, anchor.y - gap - desc)
			elif alt == 2:
				p = Vector2(anchor.x - w * 0.5, anchor.y + gap + asc)
			elif alt == 3:
				p = Vector2(anchor.x + gap, anchor.y + (asc - desc) * 0.5)
			elif alt == 4:
				p = Vector2(anchor.x - gap - w, anchor.y + (asc - desc) * 0.5)
			var rect := Rect2(p.x, p.y - asc, w, h)
			if not _collides(rect):
				_l_text.append(text)
				_l_at.append(p)
				_l_rect.append(rect)
				_l_size.append(fsize)
				_l_kind.append(kind)
				_l_tilt.append(tilt)
				_l_col.append(col)
				labels_placed += 1
				return
		labels_skipped += 1
		if faint_allowed:
			var r0 := Rect2(base.x, base.y - asc, w, h)
			if not _hard_collides(r0):
				_f_text.append(text)
				_f_at.append(base)

	func _hard_collides(rect: Rect2) -> bool:
		if rect.position.x < 2.0 or rect.position.y < 2.0 or rect.end.x > size.x - 2.0 or rect.end.y > size.y - 2.0:
			return true
		for r in _hard:
			if rect.intersects(r):
				return true
		return false

	func _collides(rect: Rect2) -> bool:
		if _hard_collides(rect):
			return true
		var probe := rect.grow(3.0)
		for r in _l_rect:
			if probe.intersects(r):
				return true
		for r in _icons:
			if probe.intersects(r):
				return true
		return false

	func hover_index(at: Vector2) -> int:
		var best := -1
		var best_d := INF
		for i in _hv_pos.size():
			var dist := _hv_pos[i].distance_to(at)
			if dist > _hv_r[i] + WorldMap.HOVER_PAD:
				continue
			if best < 0 or dist < best_d - 0.5 or (absf(dist - best_d) <= 0.5 and _hv_prio[i] > _hv_prio[best]):
				best = i
				best_d = dist
		return best

	func nearest_marker(at: Vector2, max_px: float) -> int:
		var best := -1
		var best_d := max_px
		for i in _hv_pos.size():
			if _hv_wp[i] != 0:
				continue
			var d := _hv_pos[i].distance_to(at)
			if d <= max_px and (best < 0 or d < best_d - 0.5 or (absf(d - best_d) <= 0.5 and _hv_prio[i] > _hv_prio[best])):
				best = i
				best_d = d
		return best

	func hover_text(i: int) -> String:
		if i < 0 or i >= _hv_pos.size():
			return ""
		var nm := _hv_name[i]
		var tp := _hv_type[i]
		var d := 0.0
		var me := map.data.player
		if is_instance_valid(me):
			d = _hv_world[i].distance_to(Vector2(me.global_position.x, me.global_position.z))
		var m := "%d m" % roundi(d)
		if nm == "" or nm == tp:
			return "%s · %s" % [tp, m]
		return "%s — %s · %s" % [nm, tp, m]

	func _draw() -> void:
		var d := map.data
		var ppm := map.ppm()
		_t = fmod(Time.get_ticks_msec() / 1000.0, 1000.0)
		_ensure_placement()
		var glyph_r := _glyph_r
		var caps := MapArt.caps()
		var serif := MapArt.serif()
		var hand := MapArt.hand()
		# region borders and names: brush-written in (stroke wipe) the first time a region is inked
		_draw_regions(caps)
		# temple ruins: ink-washed courtyards with painted walls and eaves where explored
		var ruin_wall := Color(MapArt.INK, 0.62)
		var ruin_wash := Color(0.22, 0.17, 0.13, 0.17)
		for i in d.ruins.size():
			var r: Rect2 = d.ruins[i]
			if not d.is_explored(Vector3(r.get_center().x, 0, r.get_center().y)):
				continue
			var a := map.world_to_sheet(r.position)
			var rect := Rect2(a, r.size * ppm)
			draw_rect(rect, ruin_wash)
			draw_rect(rect, ruin_wall, false, 1.25)
			if rect.size.x > 12.0 and rect.size.y > 12.0:
				draw_rect(rect.grow(-3.0), Color(MapArt.INK, 0.32), false, 1.0)
			var eave := minf(rect.size.x * 0.28, 9.0)
			draw_line(Vector2(rect.position.x - 2.5, rect.position.y - 1.2), Vector2(rect.position.x + eave, rect.position.y - 1.2), ruin_wall, 1.5)
			draw_line(Vector2(rect.end.x - eave, rect.position.y - 1.2), Vector2(rect.end.x + 1.5, rect.position.y - 1.2), ruin_wall, 1.5)
			var gate_x := rect.position.x + rect.size.x * 0.5
			draw_line(Vector2(gate_x, rect.end.y), Vector2(gate_x, rect.end.y + minf(rect.size.y * 0.35, 4.0)), ruin_wall, 1.2)
		for i in _l_text.size():
			if _l_kind[i] == K_RUIN:
				draw_string(serif, _l_at[i], _l_text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, _l_size[i], _l_col[i])
		# notes in the margin of the places they talk about
		for n in d.notes:
			if not d.is_explored(Vector3(n.pos.x, 0, n.pos.y)):
				continue
			var at := map.world_to_sheet(n.pos)
			MapArt.draw_glyph(self, "diamond", at + Vector2(-8, -5), 3.0, MapArt.color_of(d, "note"), Color(MapArt.RED_INK, 0.8), 1.0)
		for i in _l_text.size():
			if _l_kind[i] == K_NOTE or _l_kind[i] == K_PNOTE:
				draw_set_transform(_l_at[i], _l_tilt[i])
				draw_string(hand, Vector2.ZERO, _l_text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, _l_size[i], _l_col[i])
		draw_set_transform(Vector2.ZERO)
		for pn in d.player_notes:
			if pn.label == "":
				continue
			var pat := map.world_to_sheet(pn.pos)
			MapArt.draw_glyph(self, "diamond", pat, 3.2, Color(MapArt.RED_INK, 0.9), Color(MapArt.INK, 0.7), 1.0)
			draw_line(pat + Vector2(-6, 7), pat + Vector2(9, 6), Color(MapArt.INK, 0.35), 1.0)
		# wrecks and barrels, then sites with their names
		for m in d.places:
			if not d.is_explored(Vector3(m.pos.x, 0, m.pos.y)):
				continue
			var at := map.world_to_sheet(m.pos)
			var col := MapArt.color_of(d, m.type).darkened(0.25)
			MapArt.draw_glyph(self, MapArt.glyph_of(d, m.type), at, glyph_r * (1.15 if m.type == "site" else 0.8), col, MapArt.OUTLINE, 1.3)
		for i in _l_text.size():
			if _l_kind[i] == K_SITE:
				draw_string_outline(serif, _l_at[i], _l_text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, _l_size[i], 5, Color(0.93, 0.88, 0.76, 0.85))
				draw_string(serif, _l_at[i], _l_text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, _l_size[i], _l_col[i])
		# what the player can see now: clustered loot and enemies near, enemies on the hunt
		var me := map.data.player
		var me_xz := Vector2(me.global_position.x, me.global_position.z) if is_instance_valid(me) else Vector2.ZERO
		for i in _c_pos.size():
			var at := _c_pos[i]
			MapArt.draw_glyph(self, _c_glyph[i], at, glyph_r * 0.7, _c_col[i])
			if _c_count[i] > 1:
				draw_string_outline(serif, at + Vector2(5, 12), _c_label[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, 3, Color(0.93, 0.88, 0.76, 0.9))
				draw_string(serif, at + Vector2(5, 12), _c_label[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, MapArt.INK)
		for e in d.enemies:
			if is_instance_valid(e) and d.enemy_shown(e, me_xz):
				var t := "elite" if MapData.is_elite(e) else "enemy"
				MapArt.draw_glyph(self, MapArt.glyph_of(d, t), map.world_to_sheet(Vector2(e.global_position.x, e.global_position.z)), glyph_r * (0.95 if t == "elite" else 0.75), MapArt.color_of(d, t))
		# dashed line from the player to the waypoint (the distance label is placed above)
		if _wp_on:
			_draw_waypoint()
		# the grave, backend markers, quest targets and the waypoint: always
		var grave := d.grave()
		if grave != Vector2.INF:
			_mark_glyph("death", grave, glyph_r)
		for m in d.dynamic:
			_mark_glyph(m.type, MinimapMarksLive.at(m), glyph_r * (1.2 if m.type == "quest" else 0.9))
		for m in d.extra:
			var t := WorldMap.marker_type(d, m)
			_mark_glyph(t, MinimapMarksLive.at(m), glyph_r * WorldMap.extra_scale(t))
		for i in _l_text.size():
			if _l_kind[i] == K_MARK:
				draw_string_outline(serif, _l_at[i], _l_text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, _l_size[i], 5, Color(0.95, 0.92, 0.84, 0.88))
				draw_string(serif, _l_at[i], _l_text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, _l_size[i], _l_col[i])
		for i in _l_text.size():
			if _l_kind[i] == K_WP:
				draw_string_outline(serif, _l_at[i], _l_text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, _l_size[i], 4, Color(0.95, 0.92, 0.84, 0.95))
				draw_string(serif, _l_at[i], _l_text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, _l_size[i], _l_col[i])
		# Beast King lairs: red seals stamped down once found
		_draw_lair_seals(ppm)
		# the player: view cone and arrow
		if is_instance_valid(me):
			var at := map.world_to_sheet(me_xz)
			var cam := get_viewport().get_camera_3d()
			var h := 0.0
			var fov := 50.0
			if cam:
				var f := -cam.global_basis.z
				h = atan2(f.x, -f.z)
				fov = cam.fov * 1.4
			var cone := PackedVector2Array([at])
			var len := clampf(18.0 * ppm, 40.0, 140.0)
			var half := deg_to_rad(fov * 0.5)
			for i in 9:
				var a := h - half + i * half * 2.0 / 8.0
				cone.append(at + Vector2(sin(a), -cos(a)) * len)
			draw_colored_polygon(cone, Color(0.2, 0.55, 0.75, 0.16))
			draw_polyline(cone, Color(0.15, 0.4, 0.55, 0.35), 1.0, true)
			MapArt.draw_glyph(self, MapArt.glyph_of(d, "player"), at, 9.0, MapArt.color_of(d, "player"), MapArt.OUTLINE, 1.8, h)
		_draw_rose()
		_draw_scale(ppm)
		if map._pad_mode:
			_draw_crosshair()

	## Region borders and names, wipe-animated on the map clock (no allocations).
	func _draw_regions(caps: Font) -> void:
		var d := map.data
		for ri in d.regions.size():
			if not map.region_shown(ri):
				continue
			var p := map.region_wipe_progress(ri)
			if p <= 0.0:
				continue
			var pts: PackedVector2Array = map._region_pts[ri]
			var n := pts.size()
			if n >= 3:
				var drawn := p * float(n)
				var col := Color(MapArt.INK, 0.36)
				var col2 := Color(MapArt.INK, 0.16)
				for k in n:
					var f := clampf(drawn - float(k), 0.0, 1.0)
					if f <= 0.0:
						break
					var sa := map.world_to_sheet(pts[k])
					var sb := map.world_to_sheet(pts[(k + 1) % n])
					if f < 1.0:
						sb = sa.lerp(sb, f)
					draw_line(sa, sb, col, 1.6, true)
					draw_line(sa + Vector2(0.6, -0.4), sb + Vector2(0.6, -0.4), col2, 0.9, true)
		for i in _l_text.size():
			if _l_kind[i] == K_REGION:
				_draw_region_text(caps, _l_text[i], _l_at[i], _l_size[i], _l_col[i])
		for i in _f_text.size():
			var ft := _f_text[i]
			if map._region_label_to_idx.has(ft):
				_draw_region_text(caps, ft, _f_at[i], _rsize, Color(MapArt.INK, 0.12))
			else:
				draw_string(caps, _f_at[i], ft, HORIZONTAL_ALIGNMENT_LEFT, -1, _rsize, Color(MapArt.INK, 0.12))

	func _draw_region_text(caps: Font, text: String, at: Vector2, fsize: int, col: Color) -> void:
		var idx := int(map._region_label_to_idx.get(text, -1))
		if idx < 0:
			draw_string(caps, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, col)
			return
		if not map.region_shown(idx):
			return
		var p := map.region_wipe_progress(idx)
		if p <= 0.0:
			return
		var prefixes: PackedStringArray = map._region_prefix[idx]
		var nlast := prefixes.size() - 1
		var c := clampi(int(ceil(p * float(nlast))), 0, nlast)
		if c <= 0:
			return
		draw_string(caps, at, prefixes[c], HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, col)

	func _draw_lair_seals(ppm: float) -> void:
		var d := map.data
		for id in d.shown_lairs:
			var l: Dictionary = d.lair_by_id(str(id))
			if l.is_empty():
				continue
			var at := map.world_to_sheet(l.pos)
			var p := 1.0
			if map._seal_done.has(str(id)):
				var st := float(map._seal_start.get(str(id), map._clock))
				p = clampf((map._clock - st) / maxf(map._seal_dur, 0.05), 0.0, 1.0)
			var e := 1.0 - pow(1.0 - p, 3.0)
			var sc := lerpf(1.75, 1.0, e)
			var al := clampf(p * 2.2, 0.0, 1.0) * 0.94
			var sz := clampf(18.0 + ppm * 1.6, 20.0, 30.0) * sc
			ScrollArt.draw_lair_seal(self, Rect2(at - Vector2(sz, sz) * 0.5, Vector2(sz, sz)), al, str(l.get("kind", "king")))

	## The pad's centre crosshair: a small cinnabar ring and cross over the sheet centre.
	func _draw_crosshair() -> void:
		var c := size * 0.5
		var col := Color(MapArt.RED_INK, 0.9)
		var glow := Color(0.96, 0.92, 0.82, 0.85)
		draw_circle(c, 13.0, Color(glow, 0.35))
		draw_arc(c, 13.0, 0.0, TAU, 32, col, 1.6, true)
		for a in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
			draw_line(c + a * 7.0, c + a * 19.0, col, 1.8, true)
		draw_circle(c, 2.0, col)

	func _draw_waypoint() -> void:
		var delta := _wp_to - _wp_from
		var total := delta.length()
		if total < 4.0:
			return
		var dir := delta / total
		var dash := 9.0
		var gap := 6.0
		var step := dash + gap
		var phase := fmod(_t * 18.0, step)
		var col := Color(0.68, 0.16, 0.11, 0.85)
		var n := int(total / step) + 2
		for seg in n:
			var s0 := seg * step - phase
			var s1 := s0 + dash
			if s1 > 0.0 and s0 < total:
				draw_line(_wp_from + dir * maxf(s0, 0.0), _wp_from + dir * minf(s1, total), col, 2.0, true)

	func _mark_glyph(type: String, w: Vector2, r: float) -> void:
		var d := map.data
		var at := map.world_to_sheet(w)
		var col := MapArt.color_of(d, type)
		if type == "poi_hint":
			# a faint "?" left by Spirit Sense over a place not yet found
			col.a *= 0.72
			draw_circle(at, r + 2.0, Color(0.86, 0.82, 0.68, 0.07))
			MapArt.draw_glyph(self, MapArt.glyph_of(d, type), at, r, col, Color(MapArt.OUTLINE, 0.32), 1.0)
			return
		if MapData.is_sense_type(type):
			# a soft brushed jade stain under the temporary sense mark (small herbs stay quiet)
			if type == "sense_herb":
				draw_circle(at, r + 0.8, Color(0.27, 0.62, 0.52, 0.10))
			else:
				draw_circle(at, r + 2.0, Color(0.27, 0.62, 0.52, 0.16))
				draw_arc(at, r + 2.6, 0.0, TAU, 20, Color(0.20, 0.52, 0.44, 0.52), 1.0, true)
		if type == "quest":
			var p := fmod(_t * 0.8, 1.0)
			draw_arc(at, r + 3.0 + p * 10.0, 0.0, TAU, 28, Color(col.darkened(0.3), 0.7 * (1.0 - p)), 2.0, true)
		MapArt.draw_glyph(self, MapArt.glyph_of(d, type), at, r, col, MapArt.OUTLINE, 1.5)

	## A simple ink compass in the lower-left corner (no bagua trigrams).
	func _draw_rose() -> void:
		var c := Vector2(64, size.y - 92)
		var ink := MapArt.INK
		draw_circle(c, 30.0, Color(ink, 0.58), false, 1.4, true)
		draw_arc(c, 25.0, 0.0, TAU, 40, Color(ink, 0.27), 1.0, true)
		for i in 8:
			var a := i * PI * 0.25
			var d := Vector2(sin(a), -cos(a))
			var r0 := 25.0 if i % 2 == 0 else 27.0
			draw_line(c + d * r0, c + d * 30.0, Color(ink, 0.62), 1.2)
		# brushed needle: cinnabar north point, ink south tail
		var tip := Vector2(0, -34)
		draw_line(c, c + tip, MapArt.RED_INK, 2.4, true)
		draw_line(c + tip, c + Vector2(4.0, -31.0), MapArt.RED_INK, 1.4, true)
		draw_line(c + tip, c + Vector2(-4.0, -31.0), MapArt.RED_INK, 1.4, true)
		draw_line(c, c - Vector2(0, 22), Color(ink, 0.78), 1.8, true)
		draw_circle(c, 2.2, Color(ink, 0.85))
		draw_string(MapArt.serif(), c + Vector2(-5, -38), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, ink)

	## A scale bar (20 m) beside the rose.
	func _draw_scale(ppm: float) -> void:
		var o := Vector2(118, size.y - 60)
		var len := 20.0 * ppm
		draw_line(o, o + Vector2(len, 0), MapArt.INK, 2.0)
		for i in 3:
			draw_line(o + Vector2(len * i * 0.5, -5), o + Vector2(len * i * 0.5, 2), MapArt.INK, 1.5)
		draw_rect(Rect2(o + Vector2(0, -3), Vector2(len * 0.5, 3)), Color(MapArt.INK, 0.85))
		draw_string(MapArt.serif(), o + Vector2(len + 6, 4), "20 m", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, MapArt.INK)


## Where a marker is now (it follows its node, if it has one).
class MinimapMarksLive:
	static func at(m: MapData.Mark) -> Vector2:
		if is_instance_valid(m.node) and m.node.is_inside_tree():
			return Vector2(m.node.global_position.x, m.node.global_position.z)
		return m.pos


## A glyph in the legend.
class LegendSwatch extends Control:
	var data: MapData
	var type := ""

	func _draw() -> void:
		var c := size * 0.5
		if type == "_fog":
			# pale mist instead of dark fog
			draw_rect(Rect2(Vector2(1, 3), Vector2(14, 10)), Color(0.86, 0.89, 0.86))
			draw_rect(Rect2(Vector2(1, 3), Vector2(14, 10)), Color(MapArt.INK, 0.55), false, 1.0)
			draw_line(Vector2(3, 7), Vector2(13, 7), Color(0.97, 0.97, 0.93), 1.6)
			draw_line(Vector2(4, 10), Vector2(12, 10), Color(0.58, 0.66, 0.67), 1.0)
		elif type == "track":
			# stone pilgrim road: pale slabs with ink kerbs
			draw_rect(Rect2(Vector2(0, 3), Vector2(16, 10)), Color(0.72, 0.65, 0.50))
			draw_line(Vector2(0, 3), Vector2(16, 3), MapArt.INK, 1.2)
			draw_line(Vector2(0, 13), Vector2(16, 13), MapArt.INK, 1.2)
			for x in [4.0, 9.0, 13.0]:
				draw_line(Vector2(x, 3), Vector2(x, 13), Color(MapArt.INK, 0.55), 0.9)
		elif type == "ruin":
			# a little temple courtyard
			draw_rect(Rect2(Vector2(1, 4), Vector2(14, 9)), Color(0.22, 0.17, 0.13, 0.18))
			draw_rect(Rect2(Vector2(1, 4), Vector2(14, 9)), Color(MapArt.INK, 0.7), false, 1.1)
			draw_line(Vector2(-1, 2), Vector2(5, 2), MapArt.INK, 1.2)
			draw_line(Vector2(11, 2), Vector2(17, 2), MapArt.INK, 1.2)
			draw_line(Vector2(8, 13), Vector2(8, 16), MapArt.INK, 1.0)
		else:
			MapArt.draw_glyph(self, MapArt.glyph_of(data, type), c, 6.0, MapArt.color_of(data, type).darkened(0.1 if type != "ruin" else 0.4), MapArt.OUTLINE, 1.2)


## The cinnabar seal stamped on the title slip (drawn once).
class SealStamp extends Control:
	func _draw() -> void:
		ScrollArt.draw_seal(self, Rect2(Vector2.ZERO, size))
