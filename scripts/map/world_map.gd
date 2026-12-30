class_name WorldMap
extends CanvasLayer
## The full map (M toggles it, Esc closes): a folded paper survey of the Flats filling the
## screen. Drag to pan, the wheel zooms 1-4× round the cursor, right-click sets or clears a
## waypoint. Shows the fog of war, ruins, site and region names, the scribbled notes, a
## legend from marker_types, quest targets, the grave and the player with a view cone.
## The game pauses under it, as under the pause menu; it opens and closes with a short
## unfold. Sounds: map_open, map_close, map_ping.

const MIN_ZOOM := 1.0
const MAX_ZOOM := 4.0
const SHEET_MARGIN := 26.0
const OPEN_TIME := 0.24
const CLOSE_TIME := 0.16

var data: MapData
var root: UiRoot
var dim: ColorRect
var sheet: Control
var paper: ColorRect
var ink: WorldMapInk
var legend: PanelContainer
var title: Label
var hint: Label
var fog_tip: Label
var fog_img: Image
var fog_tex: ImageTexture
var zoom := 1.0
var center := Vector2.ZERO       # world (x, z) at the middle of the sheet
var is_open := false
var _mouse_before := Input.MOUSE_MODE_VISIBLE
var _drag := false
var _tween: Tween
var _fog_dirty := true

func setup(d: MapData, terrain_tex: Texture2D) -> void:
	data = d
	name = "WorldMap"
	layer = 7
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group("ui_screen")
	root = UiRoot.on(self)
	dim = ColorRect.new()
	dim.color = Color(0.02, 0.018, 0.012, 0.78)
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
	paper.material = MapArt.shader(MapArt.PAPER_SHADER)
	fog_img = MapArt.fog_image(data.fog())
	fog_tex = ImageTexture.create_from_image(fog_img)
	paper.material.set_shader_parameter("terrain", terrain_tex)
	paper.material.set_shader_parameter("fog", fog_tex)
	sheet.add_child(paper)
	ink = WorldMapInk.new()
	ink.name = "Ink"
	ink.map = self
	ink.set_anchors_preset(Control.PRESET_FULL_RECT)
	ink.mouse_filter = Control.MOUSE_FILTER_STOP
	ink.mouse_default_cursor_shape = Control.CURSOR_DRAG
	ink.gui_input.connect(_on_gui_input)
	sheet.add_child(ink)
	data.markers_changed.connect(ink.invalidate_labels)
	data.revealed.connect(ink.invalidate_labels)
	_build_title()
	_build_legend()
	hint = Label.new()
	hint.text = "Drag to pan   ·   Wheel to zoom   ·   Right-click: waypoint   ·   M / Esc to close"
	hint.add_theme_font_override("font", MapArt.serif())
	hint.add_theme_font_size_override("font_size", 13)
	hint.add_theme_color_override("font_color", Color(MapArt.INK, 0.75))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.anchor_left = 0.0
	hint.anchor_right = 1.0
	hint.anchor_top = 1.0
	hint.anchor_bottom = 1.0
	hint.offset_top = -30
	hint.offset_bottom = -10
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.add_child(hint)
	fog_tip = Label.new()
	fog_tip.text = str(data.info.get("fog_hint", ""))
	fog_tip.add_theme_font_override("font", MapArt.hand())
	fog_tip.add_theme_font_size_override("font_size", 14)
	fog_tip.add_theme_color_override("font_color", Color(0.93, 0.88, 0.76))
	fog_tip.add_theme_color_override("font_outline_color", Color(0.1, 0.07, 0.04, 0.9))
	fog_tip.add_theme_constant_override("outline_size", 5)
	fog_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fog_tip.modulate.a = 0.0
	sheet.add_child(fog_tip)
	data.revealed.connect(func(): _fog_dirty = true)
	visible = false

func _build_title() -> void:
	title = Label.new()
	title.text = str(data.info.get("map_title", "Map")).to_upper()
	var f := FontVariation.new()
	f.base_font = MapArt.serif()
	f.spacing_glyph = 6
	title.add_theme_font_override("font", f)
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", Color(MapArt.INK, 0.9))
	title.position = Vector2(34, 22)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.add_child(title)

func _build_legend() -> void:
	legend = PanelContainer.new()
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.93, 0.88, 0.75, 0.9)
	box.border_color = Color(MapArt.INK, 0.7)
	box.set_border_width_all(1)
	box.set_content_margin_all(12)
	box.shadow_color = Color(0, 0, 0, 0.18)
	box.shadow_size = 6
	legend.add_theme_stylebox_override("panel", box)
	legend.anchor_left = 1.0
	legend.anchor_right = 1.0
	legend.offset_left = -214
	legend.offset_right = -22
	legend.offset_top = 22
	legend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.add_child(legend)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 3)
	legend.add_child(col)
	var head := Label.new()
	head.text = str(data.info.get("legend_title", "Legend"))
	head.add_theme_font_override("font", MapArt.serif())
	head.add_theme_font_size_override("font_size", 16)
	head.add_theme_color_override("font_color", MapArt.INK)
	col.add_child(head)
	var rule := ColorRect.new()
	rule.color = Color(MapArt.INK, 0.4)
	rule.custom_minimum_size = Vector2(0, 1)
	col.add_child(rule)
	for t in data.type_list:
		_legend_row(col, t, str(data.types[t].label))
	_legend_row(col, "_fog", "Unexplored")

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

# ---------------------------------------------------------------- open / close

func _input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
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
	if is_instance_valid(data.player):
		center = Vector2(data.player.global_position.x, data.player.global_position.z)
	_clamp_center()
	data.refresh()
	visible = true
	get_tree().paused = true
	_refresh_fog()
	_apply_view()
	_animate(true)
	Game.sfx("map_open")

func close() -> void:
	if not is_open:
		return
	is_open = false
	_drag = false
	get_tree().paused = false
	Input.mouse_mode = _mouse_before
	_animate(false)
	Game.sfx("map_close")

func _animate(opening: bool) -> void:
	if _tween:
		_tween.kill()
	sheet.pivot_offset = sheet.size * 0.5
	_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT if opening else Tween.EASE_IN)
	var t := OPEN_TIME if opening else CLOSE_TIME
	if opening:
		root.modulate.a = 0.0
		sheet.scale = Vector2(0.94, 0.94)
		sheet.rotation = -0.012
	_tween.tween_property(root, "modulate:a", 1.0 if opening else 0.0, t)
	_tween.tween_property(sheet, "scale", Vector2.ONE if opening else Vector2(0.96, 0.96), t)
	_tween.tween_property(sheet, "rotation", 0.0 if opening else 0.008, t)
	if not opening:
		_tween.chain().tween_callback(func(): visible = is_open)

# ---------------------------------------------------------------- view

## Design px per metre at zoom 1: the whole 128 m survey fits the sheet's height.
func base_ppm() -> float:
	var s := sheet.size if sheet.size.y > 0.0 else Vector2(1228, 668)
	return (s.y - 40.0) / (MapData.HALF * 2.0)

func ppm() -> float:
	return base_ppm() * zoom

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
	center = pin - (around - sheet.size * 0.5) / ppm()
	_clamp_center()
	_apply_view()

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
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			set_zoom(zoom * 1.15, mb.position)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			set_zoom(zoom / 1.15, mb.position)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			_drag = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			var w := sheet_to_world(mb.position)
			if data.waypoint and data.waypoint.pos.distance_to(w) * ppm() < 14.0:
				data.clear_waypoint()
			else:
				data.set_waypoint(w)
			ink.queue_redraw()
		ink.accept_event()
	elif event is InputEventMouseMotion:
		if _drag:
			pan((event as InputEventMouseMotion).relative)
		ink.accept_event()

func _process(delta: float) -> void:
	if not visible:
		return
	if _fog_dirty:
		_refresh_fog()
	# the fog hint follows the cursor over unexplored ground
	var m := ink.get_local_mouse_position()
	var w := sheet_to_world(m)
	var over_fog := is_open and Rect2(Vector2.ZERO, sheet.size).has_point(m) and absf(w.x) < MapData.HALF and absf(w.y) < MapData.HALF and not data.is_explored(Vector3(w.x, 0, w.y))
	fog_tip.modulate.a = move_toward(fog_tip.modulate.a, 1.0 if over_fog and not _drag else 0.0, delta * 4.0)
	if fog_tip.modulate.a > 0.0:
		fog_tip.position = m + Vector2(16, 12)
	ink.queue_redraw()

func _refresh_fog() -> void:
	_fog_dirty = false
	MapArt.write_fog(fog_img, data.fog())
	fog_tex.update(fog_img)


## Everything inked on the sheet (redrawn while the map is open; the game is paused then).
class WorldMapInk extends Control:
	const K_REGION := 0
	const K_SITE := 1
	const K_NOTE := 2
	const K_RUIN := 3
	const K_MARK := 4

	var map: WorldMap
	var _t := 0.0
	# Cached label placement: rebuilt only when the view or the marker list changes.
	var _place_valid := false
	var _sig_zoom := -1.0
	var _sig_center := Vector2.INF
	var _sig_size := Vector2.ZERO
	var _sig_grave := Vector2.INF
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

	func invalidate_labels() -> void:
		_place_valid = false

	func _ensure_placement() -> void:
		var d := map.data
		if d == null or map.sheet == null:
			return
		var g := d.grave()
		if _place_valid and _sig_zoom == map.zoom and _sig_center == map.center and _sig_size == map.sheet.size and _sig_grave == g:
			return
		_place_valid = true
		_sig_zoom = map.zoom
		_sig_center = map.center
		_sig_size = map.sheet.size
		_sig_grave = g
		_build_placement()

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
		labels_placed = 0
		labels_skipped = 0
		var serif := MapArt.serif()
		var hand := MapArt.hand()
		var caps := MapArt.caps()
		# 1) quest, waypoint and death labels
		var grave := d.grave()
		if grave != Vector2.INF:
			_place_mark_label("death", grave, _glyph_r, str(d.types.get("death", {}).get("label", "Grave")))
		for m in d.dynamic:
			if m.label != "":
				_place_mark_label(m.type, MinimapMarksLive.at(m), _glyph_r * (1.2 if m.type == "quest" else 0.9), m.label)
		for m in d.extra:
			if m.label != "":
				_place_mark_label(m.type, MinimapMarksLive.at(m), _glyph_r * 1.2, m.label)
		# 2) site names
		for m in d.places:
			if m.type != "site" or m.label == "" or not d.is_explored(Vector3(m.pos.x, 0, m.pos.y)):
				continue
			var at := map.world_to_sheet(m.pos)
			var w := serif.get_string_size(m.label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
			_place(serif, m.label, 15, at, at + Vector2(-w * 0.5, -_glyph_r - 8.0), MapArt.INK, 0.0, K_SITE, _glyph_r + 8.0, false)
		# 3) region names
		for r in d.regions:
			if r.label == "":
				continue
			var at := map.world_to_sheet(r.pos)
			var w := caps.get_string_size(r.label, HORIZONTAL_ALIGNMENT_LEFT, -1, _rsize).x
			_place(caps, r.label, _rsize, at, at - Vector2(w * 0.5, 0.0), Color(MapArt.INK, 0.32), 0.0, K_REGION, 6.0, true)
		# 4) notes
		for n in d.notes:
			if n.label == "" or not d.is_explored(Vector3(n.pos.x, 0, n.pos.y)):
				continue
			var at := map.world_to_sheet(n.pos)
			var tilt := (posmod(hash(n.label), 7) - 3) * 0.018
			_place(hand, n.label, 13, at, at, Color(MapArt.RED_INK, 0.85), tilt, K_NOTE, 6.0, false)
		# 5) ruin names
		if map.zoom >= 2.6:
			for i in d.ruins.size():
				if d.ruin_names[i] == "":
					continue
				var rr: Rect2 = d.ruins[i]
				if not d.is_explored(Vector3(rr.get_center().x, 0, rr.get_center().y)):
					continue
				var a := map.world_to_sheet(rr.position)
				_place(serif, d.ruin_names[i], 11, a, a + Vector2(0, -4), Color(MapArt.INK, 0.7), 0.0, K_RUIN, 6.0, false)

	func _place_mark_label(type: String, w: Vector2, r: float, label: String) -> void:
		if label == "":
			return
		var at := map.world_to_sheet(w)
		_place(MapArt.serif(), label, 13, at, at + Vector2(r + 5.0, 5.0), MapArt.INK, 0.0, K_MARK, r + 5.0, false)

	func _place(f: Font, text: String, fsize: int, anchor: Vector2, base: Vector2, col: Color, tilt: float, kind: int, gap: float, faint_allowed: bool) -> void:
		var sz := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize)
		var asc := f.get_ascent(fsize)
		var desc := f.get_descent(fsize)
		var w := sz.x
		var h := asc + desc
		for alt in 4:
			var p := base
			if alt == 1:
				p = Vector2(anchor.x - w * 0.5, anchor.y - gap - desc)
			elif alt == 2:
				p = Vector2(anchor.x - w * 0.5, anchor.y + gap + asc)
			elif alt == 3:
				p = Vector2(anchor.x + gap, anchor.y + (asc - desc) * 0.5)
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
			_f_text.append(text)
			_f_at.append(base)

	func _collides(rect: Rect2) -> bool:
		var probe := rect.grow(3.0)
		for r in _l_rect:
			if probe.intersects(r):
				return true
		return false

	func _draw() -> void:
		var d := map.data
		var ppm := map.ppm()
		_t = fmod(Time.get_ticks_msec() / 1000.0, 1000.0)
		_ensure_placement()
		var glyph_r := _glyph_r
		var caps := MapArt.caps()
		var serif := MapArt.serif()
		var hand := MapArt.hand()
		# region names: wide spaced capitals, faint, under everything else
		for i in _l_text.size():
			if _l_kind[i] == K_REGION:
				draw_string(caps, _l_at[i], _l_text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, _l_size[i], _l_col[i])
		for i in _f_text.size():
			draw_string(caps, _f_at[i], _f_text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, _rsize, Color(MapArt.INK, 0.12))
		# ruins, inked solid where explored
		var ruin_col := Color(0.28, 0.21, 0.14, 0.88)
		for i in d.ruins.size():
			var r: Rect2 = d.ruins[i]
			if not d.is_explored(Vector3(r.get_center().x, 0, r.get_center().y)):
				continue
			var a := map.world_to_sheet(r.position)
			var rect := Rect2(a, r.size * ppm)
			draw_rect(rect.grow(1.0), Color(0.95, 0.9, 0.78, 0.5))
			draw_rect(rect, ruin_col)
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
			if _l_kind[i] == K_NOTE:
				draw_set_transform(_l_at[i], _l_tilt[i])
				draw_string(hand, Vector2.ZERO, _l_text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, _l_size[i], _l_col[i])
		draw_set_transform(Vector2.ZERO)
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
		# what the player can see now: loot and enemies near, enemies on the hunt
		var me := map.data.player
		var me_xz := Vector2(me.global_position.x, me.global_position.z) if is_instance_valid(me) else Vector2.ZERO
		for m in d.loot:
			if m.pos.distance_squared_to(me_xz) < MapData.LOOT_NEAR * MapData.LOOT_NEAR and is_instance_valid(m.node) and m.node.is_inside_tree():
				MapArt.draw_glyph(self, MapArt.glyph_of(d, m.type), map.world_to_sheet(m.pos), glyph_r * 0.55, MapArt.color_of(d, m.type))
		for e in d.enemies:
			if is_instance_valid(e) and d.enemy_shown(e, me_xz):
				var t := "elite" if MapData.is_elite(e) else "enemy"
				MapArt.draw_glyph(self, MapArt.glyph_of(d, t), map.world_to_sheet(Vector2(e.global_position.x, e.global_position.z)), glyph_r * (0.95 if t == "elite" else 0.75), MapArt.color_of(d, t))
		# the grave, backend markers, quest targets and the waypoint: always
		var grave := d.grave()
		if grave != Vector2.INF:
			_mark_glyph("death", grave, glyph_r)
		for m in d.dynamic:
			_mark_glyph(m.type, MinimapMarksLive.at(m), glyph_r * (1.2 if m.type == "quest" else 0.9))
		for m in d.extra:
			_mark_glyph(m.type, MinimapMarksLive.at(m), glyph_r * 1.2)
		for i in _l_text.size():
			if _l_kind[i] == K_MARK:
				draw_string_outline(serif, _l_at[i], _l_text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, _l_size[i], 5, Color(0.93, 0.88, 0.76, 0.85))
				draw_string(serif, _l_at[i], _l_text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, _l_size[i], _l_col[i])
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

	func _mark_glyph(type: String, w: Vector2, r: float) -> void:
		var d := map.data
		var at := map.world_to_sheet(w)
		var col := MapArt.color_of(d, type)
		if type == "quest":
			var p := fmod(_t * 0.8, 1.0)
			draw_arc(at, r + 3.0 + p * 10.0, 0.0, TAU, 28, Color(col.darkened(0.3), 0.7 * (1.0 - p)), 2.0, true)
		MapArt.draw_glyph(self, MapArt.glyph_of(d, type), at, r, col, MapArt.OUTLINE, 1.5)

	## A compass rose in the lower-left corner.
	func _draw_rose() -> void:
		var c := Vector2(64, size.y - 92)
		draw_circle(c, 30.0, Color(MapArt.INK, 0.5), false, 1.0, true)
		draw_circle(c, 24.0, Color(MapArt.INK, 0.3), false, 1.0, true)
		for i in 4:
			var a := i * PI * 0.5
			var tip := Vector2(sin(a), -cos(a))
			var side := Vector2(cos(a), sin(a))
			var long := 34.0 if i == 0 else 26.0
			draw_colored_polygon(PackedVector2Array([c + tip * long, c + side * 5.0, c - side * 5.0]), MapArt.RED_INK if i == 0 else Color(MapArt.INK, 0.75))
		draw_string(MapArt.serif(), c + Vector2(-5, -38), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, MapArt.INK)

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
			draw_rect(Rect2(Vector2(1, 3), Vector2(14, 10)), Color(0.5, 0.43, 0.33))
			draw_rect(Rect2(Vector2(1, 3), Vector2(14, 10)), Color(0.26, 0.16, 0.08, 0.8), false, 1.0)
		elif type == "track":
			draw_line(Vector2(0, c.y - 2), Vector2(16, c.y - 2), MapArt.INK, 1.0)
			draw_line(Vector2(0, c.y + 2), Vector2(16, c.y + 2), MapArt.INK, 1.0)
			for x in [2, 6, 10, 14]:
				draw_line(Vector2(x, c.y - 4), Vector2(x, c.y + 4), MapArt.INK, 1.0)
		else:
			MapArt.draw_glyph(self, MapArt.glyph_of(data, type), c, 6.0, MapArt.color_of(data, type).darkened(0.1 if type != "ruin" else 0.4), MapArt.OUTLINE, 1.2)
