class_name Minimap
extends CanvasLayer
## The round minimap, top right under the HUD's tracker line: 180 px, RANGE m across its
## radius, turned with the camera so straight ahead is up, the player's arrow in the middle.
## N grows it to EXPAND_SCALE times its size with a short tween (the tracker slides down with
## it). Ground: the baked terrain through a shader (only uniforms change per frame). Markers:
## drawn at REDRAW_HZ; between redraws the marker layer is turned and slid by what the camera
## and the player did since, so they stay glued to the ground at any frame rate. A circular
## clip mask cuts everything at the rim; markers that matter (quests, the grave, elites,
## enemies on the hunt, the player's pin) clamp to the rim as arrows, and the quest and
## waypoint arrows carry their distance in metres.

const SIZE := 180.0
const MARGIN := Vector2(22, 18)    # from the top-right corner (design px)
const RANGE := 40.0                # metres from the centre to the inner rim
const BEZEL := 6.0
const REDRAW_HZ := 20.0
const EXPAND_SCALE := 1.7          # N: the round minimap grows to this size
const EXPAND_TIME := 0.22
const TURN_RATE := 12.0            # heading smoothing (frame-rate independent)

var data: MapData
var root: UiRoot
var frame: Control       # the 180 px box
var mask: Control        # circle, clips its children
var ground: ColorRect
var marks: MinimapMarks
var bezel: MinimapBezel
var north: Label
var area: Label
var sense_dial: SenseDial
var heading := 0.0       # player heading, clockwise from north (-Z)
var _has_heading := false
var player_xz := Vector2.ZERO
var fog_img: Image
var fog_tex: ImageTexture
var expanded := false    # the larger round minimap (N)
var rim_scale := 1.0     # frame scale: text on the rim is drawn at 1 / rim_scale to keep its size
var _tick := 0.0
var _area_tick := 0.0
var _fog_dirty := false
var _expand_tween: Tween

## Pixels from the centre to the inner rim, and per metre.
var radius_px: float:
	get: return SIZE * 0.5 - BEZEL
var px_per_m: float:
	get: return radius_px / RANGE
var rim_px: float:
	get: return radius_px - 7.0

func setup(d: MapData, terrain_tex: Texture2D) -> void:
	data = d
	name = "Minimap"
	layer = 5
	root = UiRoot.on(self)
	frame = Control.new()
	frame.name = "Frame"
	frame.anchor_left = 1.0
	frame.anchor_right = 1.0
	frame.offset_left = -MARGIN.x - SIZE
	frame.offset_right = -MARGIN.x
	frame.offset_top = MARGIN.y
	frame.offset_bottom = MARGIN.y + SIZE
	frame.pivot_offset = Vector2(SIZE, 0.0)  # grows down-left from the screen corner
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(frame)
	mask = MinimapMask.new()
	mask.name = "Mask"
	mask.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
	mask.position = Vector2(BEZEL, BEZEL)
	mask.size = Vector2(SIZE - BEZEL * 2, SIZE - BEZEL * 2)
	mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(mask)
	ground = ColorRect.new()
	ground.name = "Ground"
	ground.size = mask.size
	ground.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ground.material = MapArt.shader(MapArt.MINI_SHADER)
	fog_img = MapArt.fog_image(data.fog())
	fog_tex = ImageTexture.create_from_image(fog_img)
	ground.material.set_shader_parameter("terrain", terrain_tex)
	ground.material.set_shader_parameter("fog", fog_tex)
	ground.material.set_shader_parameter("range_m", RANGE)
	mask.add_child(ground)
	marks = MinimapMarks.new()
	marks.name = "Marks"
	marks.map = self
	marks.size = mask.size
	marks.pivot_offset = mask.size * 0.5
	marks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mask.add_child(marks)
	bezel = MinimapBezel.new()
	bezel.name = "Bezel"
	bezel.map = self
	bezel.size = Vector2(SIZE, SIZE)
	bezel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(bezel)
	north = UiTheme.label(frame, 12, Color(0.95, 0.42, 0.3))
	north.text = "N"
	north.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	north.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	north.size = Vector2(16, 16)
	north.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	north.add_theme_constant_override("outline_size", 4)
	area = UiTheme.label(frame, 12, UiTheme.DIM)
	area.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	area.position = Vector2(-40, SIZE + 2)
	area.size = Vector2(SIZE + 80, 18)
	area.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	area.add_theme_constant_override("shadow_outline_size", 4)
	sense_dial = SenseDial.new()
	sense_dial.name = "SenseDial"
	sense_dial.position = Vector2(2, SIZE + 2)
	sense_dial.size = Vector2(18, 18)
	sense_dial.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(sense_dial)
	data.revealed.connect(func(): _fog_dirty = true)
	_follow()
	redraw_marks()
	_place_tracker.call_deferred()
	_watch_pack.call_deferred()

## The HUD's quest tracker sits in the same corner: move it under the minimap.
func _place_tracker() -> void:
	var hud := get_tree().get_first_node_in_group("hud")
	if hud == null:
		return
	if hud.get("tracker") is Control:
		var t: Control = hud.get("tracker")
		t.offset_top = MARGIN.y + SIZE + 26
	# the camera's control hint runs along the top: wrap it short of the minimap
	var hud_root = hud.get("root")
	var hint := hud_root.get_node_or_null("Hint") as Label if hud_root is Node else null
	if hint:
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		await get_tree().process_frame  # after the HUD has laid it out
		if is_instance_valid(hint):
			hint.size = Vector2(1280.0 - hint.position.x - MARGIN.x - SIZE - 24.0, 0.0)

func _watch_pack() -> void:
	var pack := get_tree().get_first_node_in_group("pack_ui")
	if pack and pack.has_signal("toggled"):
		pack.connect("toggled", func(open: bool): frame.visible = not open)

## N: the round minimap grows (EXPAND_SCALE) or shrinks back, with a short tween; the HUD's
## quest tracker slides down with it so the two never collide.
func set_expanded(on: bool) -> void:
	if on == expanded:
		return
	expanded = on
	rim_scale = EXPAND_SCALE if on else 1.0
	if _expand_tween:
		_expand_tween.kill()
	_expand_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_expand_tween.tween_property(frame, "scale", Vector2.ONE if not on else Vector2(rim_scale, rim_scale), EXPAND_TIME)
	var hud := get_tree().get_first_node_in_group("hud")
	if hud and hud.get("tracker") is Control:
		var t: Control = hud.get("tracker")
		_expand_tween.tween_property(t, "offset_top", MARGIN.y + SIZE * rim_scale + 26.0, EXPAND_TIME)

func _input(event: InputEvent) -> void:
	if event.is_echo() or not event.is_action_pressed("map_expand"):
		return
	if not UiScreen.any_open(get_tree(), self) and not Game.vitals().dead:
		set_expanded(not expanded)
	get_viewport().set_input_as_handled()

func _process(delta: float) -> void:
	_follow(delta)
	_tick -= delta
	if _tick <= 0.0:
		_tick = 1.0 / REDRAW_HZ
		redraw_marks()
	else:
		# glue the last drawn markers to the ground until the next redraw
		marks.rotation = marks.drawn_heading - heading
		marks.position = -(player_xz - marks.drawn_at).rotated(-heading) * px_per_m
	_area_tick -= delta
	if _area_tick <= 0.0:
		_area_tick = 0.5
		_update_area()
		if _fog_dirty:
			_fog_dirty = false
			MapArt.write_fog(fog_img, data.fog())
			fog_tex.update(fog_img)

## Reads the player's facing and place; turns the ground, the marks and the N.
func _follow(delta := 0.0) -> void:
	if MapData.has_facing(data.player):
		var target := MapData.facing_yaw(data.player, heading)
		if not _has_heading or delta <= 0.0:
			heading = target
			_has_heading = true
		else:
			heading = lerp_angle(heading, target, 1.0 - exp(-TURN_RATE * delta))
	if is_instance_valid(data.player):
		var p := data.player.global_position
		player_xz = Vector2(p.x, p.z)
	ground.material.set_shader_parameter("player", player_xz)
	ground.material.set_shader_parameter("heading", heading)
	var n := Vector2(0, -1).rotated(-heading) * (SIZE * 0.5 - BEZEL * 0.5)
	north.position = Vector2(SIZE, SIZE) * 0.5 + n - north.size * 0.5

func redraw_marks() -> void:
	marks.rotation = 0.0
	marks.position = Vector2.ZERO
	marks.drawn_heading = heading
	marks.drawn_at = player_xz
	marks.queue_redraw()

## Where a world point lands on the minimap now: x, y = px from the centre (up = ahead),
## z = 1 when it is past the rim and would be clamped to it.
func project(at: Vector3) -> Vector3:
	var s := (Vector2(at.x, at.z) - player_xz).rotated(-heading) * px_per_m
	if s.length() > rim_px:
		s = s.normalized() * rim_px
		return Vector3(s.x, s.y, 1.0)
	return Vector3(s.x, s.y, 0.0)

func _update_area() -> void:
	var text := ""
	var hud := get_tree().get_first_node_in_group("hud")
	var lm = hud.get("landmarks") if hud else null
	if lm and str(lm.get("current")) != "":
		text = data.mapped_name(str(lm.get("current"))).to_upper()
	else:
		var best := INF
		for r in data.regions:
			var d := r.pos.distance_squared_to(player_xz)
			if d < best:
				best = d
				text = data.mapped_name(r.label)
	if area.text != text:
		area.text = text


## The Spirit Sense cooldown dial: arc fills as the sense recovers, full jade when ready.
func set_sense_cooldown(remaining: float, total: float) -> void:
	if sense_dial == null:
		return
	var ready := remaining <= 0.0
	var ratio := 1.0 if ready else clampf(1.0 - remaining / maxf(total, 0.001), 0.0, 1.0)
	sense_dial.set_state(ratio, ready)

## Temporary sense herbs are drawn small and without rim arrows so beasts, demons and
## arrays stand out on the minimap.
static func extra_radius(type: String) -> float:
	match type:
		"sense_herb":
			return 2.2
		"sense_beast":
			return 4.2
		"sense_demon":
			return 4.9
		"sense_array":
			return 3.8
		"poi_spring":
			return 4.2
		"poi_cave":
			return 4.2
		"poi_sect":
			return 4.8
		"poi_hint":
			return 3.4
		"rumor":
			return 4.4
	return 4.0

## The circle that clips the ground and the markers.
class MinimapMask extends Control:
	func _draw() -> void:
		draw_circle(size * 0.5, size.x * 0.5, Color.WHITE, true, -1.0, true)


## The small round cooldown dial tucked under the minimap (left of the area label).
class SenseDial extends Control:
	var ratio := 1.0
	var full := true
	var _q := -1

	func set_state(r: float, is_ready: bool) -> void:
		var q := int(round(clampf(r, 0.0, 1.0) * 72.0))
		if q == _q and is_ready == full:
			return
		_q = q
		ratio = clampf(r, 0.0, 1.0)
		full = is_ready
		queue_redraw()

	func _draw() -> void:
		var c := size * 0.5
		var rad := size.x * 0.5 - 1.0
		var jade := Color(0.42, 0.93, 0.78)
		draw_circle(c, rad + 0.5, Color(0.06, 0.05, 0.04, 0.84))
		draw_circle(c, rad + 0.5, Color(0.82, 0.68, 0.45, 0.5), false, 1.0, true)
		if full:
			draw_circle(c, rad - 1.5, Color(jade, 0.2))
			draw_arc(c, rad - 1.5, 0.0, TAU, 20, Color(jade, 0.95), 1.8, true)
		else:
			draw_arc(c, rad - 1.5, 0.0, TAU, 20, Color(jade, 0.24), 1.0, true)
			if ratio > 0.0:
				draw_arc(c, rad - 1.5, -PI * 0.5, -PI * 0.5 + TAU * ratio, 20, jade, 1.8, true)
		MapArt.draw_glyph(self, "drop", c, 4.2, Color(jade, 0.95 if full else 0.55), MapArt.OUTLINE, 1.0)


## The markers, drawn at REDRAW_HZ (no allocations: glyphs are prebuilt polygons).
class MinimapMarks extends Control:
	var map: Minimap
	var drawn_heading := 0.0
	var drawn_at := Vector2.ZERO
	var last_draw_us := 0   # how long the last redraw took (the perf test reads it)
	var _pulse := 0.0

	func _draw() -> void:
		var t0 := Time.get_ticks_usec()
		_draw_marks()
		last_draw_us = Time.get_ticks_usec() - t0

	func _draw_marks() -> void:
		var d := map.data
		var c := size * 0.5
		var k := map.px_per_m
		var h := drawn_heading
		var p0 := drawn_at
		var reach := (Minimap.RANGE + 8.0) * (Minimap.RANGE + 8.0)
		_pulse = fmod(_pulse + 0.05, 1.0)
		# ruins: footprints in world metres around the player, one transform for all
		draw_set_transform(c, -h, Vector2(k, k))
		var rc := MapArt.color_of(d, "ruin")
		var fill := Color(rc.r * 0.55, rc.g * 0.5, rc.b * 0.45, 0.9)
		for r in d.ruins:
			if r.get_center().distance_squared_to(p0) < reach:
				draw_rect(Rect2(r.position - p0, r.size), fill)
				draw_rect(Rect2(r.position - p0, r.size), Color(rc, 0.8), false, 1.0 / k)
		draw_set_transform(Vector2.ZERO)
		for m in d.places:
			_mark(m.type, m.pos, 4.5 if m.type == "site" else 3.5, false)
		var me := p0
		var near2 := MapData.LOOT_NEAR * MapData.LOOT_NEAR
		for m in d.loot:
			# loot lies still: cull on the position read at refresh, then check the node
			if m.pos.distance_squared_to(me) < near2 and is_instance_valid(m.node) and m.node.is_inside_tree():
				_mark(m.type, m.pos, 3.0, false)
		for e in d.enemies:
			if is_instance_valid(e) and d.enemy_shown(e, me):
				var hunting := not (str(e.get("state")) in MapData.CALM)
				var at := Vector2(e.global_position.x, e.global_position.z)
				_mark("elite" if MapData.is_elite(e) else "enemy", at, 5.0 if MapData.is_elite(e) else 4.0, hunting)
		var grave := d.grave()
		if grave != Vector2.INF:
			_mark("death", grave, 4.5, true)
		for m in d.dynamic:
			_mark(m.type, _live(m), 5.5 if m.type == "quest" else 4.0, m.type == "quest" or d.types.get(m.type, {}).get("priority", 0) >= 4, m.id)
		for m in d.extra:
			_mark(m.type, _live(m), Minimap.extra_radius(m.type), m.type != "sense_herb", m.id)

	static func _live(m: MapData.Mark) -> Vector2:
		if is_instance_valid(m.node) and m.node.is_inside_tree():
			return Vector2(m.node.global_position.x, m.node.global_position.z)
		return m.pos

	## One marker: its glyph, or past the rim an arrow on it (when `clamp`), else nothing.
	## The player's own pin (MapData gives it id "waypoint") draws as the waypoint type, so it
	## stays distinct from a quest objective; past the rim, quest and waypoint arrows carry
	## their distance in metres.
	func _mark(type: String, at: Vector2, r: float, clamp: bool, id := "") -> void:
		var d := map.data
		var t := "waypoint" if id == "waypoint" else type
		var s := (at - drawn_at).rotated(-drawn_heading) * map.px_per_m
		var dist := s.length()
		var col := MapArt.color_of(d, t)
		if t == "sense_herb":
			col.a *= 0.82
		if t == "poi_hint":
			col.a *= 0.7
		var c := size * 0.5
		if dist > map.rim_px:
			if not clamp:
				if dist < map.radius_px + r:
					MapArt.draw_glyph(self, MapArt.glyph_of(d, t), c + s, r, col)
				return
			var dir := s / dist
			MapArt.draw_rim_arrow(self, c + dir * map.rim_px, atan2(dir.x, -dir.y), 5.0, col)
			if t == "quest" or t == "waypoint":
				var f := 10.0 / map.rim_scale
				var p := c + dir * (map.rim_px - 13.0) + Vector2(0, f * 0.4)
				var text := "%d m" % int(dist / map.px_per_m + 0.5)
				draw_string_outline(MapArt.serif(), p, text, HORIZONTAL_ALIGNMENT_CENTER, -1, int(f), 3, Color(0.05, 0.04, 0.03, 0.9))
				draw_string(MapArt.serif(), p, text, HORIZONTAL_ALIGNMENT_CENTER, -1, int(f), col)
			return
		if t == "quest":
			# a soft ring pulsing round the objective
			draw_arc(c + s, r + 2.0 + _pulse * 6.0, 0.0, TAU, 20, Color(col, 0.6 * (1.0 - _pulse)), 1.5, true)
		elif t == "rumor":
			# a faint circle: the rumoured area, a few metres across
			draw_circle(c + s, MapData.RUMOR_AREA_M * map.px_per_m, Color(col, 0.12))
			draw_arc(c + s, MapData.RUMOR_AREA_M * map.px_per_m, 0.0, TAU, 20, Color(col, 0.6), 1.2, true)
		if t == "poi_hint":
			MapArt.draw_glyph(self, MapArt.glyph_of(d, t), c + s, r, col, Color(MapArt.OUTLINE, 0.32), 1.0)
		else:
			MapArt.draw_glyph(self, MapArt.glyph_of(d, t), c + s, r, col)


## The rim, the ticks, the view cone and the player's arrow: drawn once.
class MinimapBezel extends Control:
	var map: Minimap

	func _draw() -> void:
		var c := size * 0.5
		var R := size.x * 0.5
		draw_circle(c, R - Minimap.BEZEL * 0.5, Color(0.07, 0.06, 0.05, 0.92), false, Minimap.BEZEL, true)
		draw_circle(c, R - Minimap.BEZEL, Color(0.82, 0.68, 0.45, 0.55), false, 1.2, true)
		draw_circle(c, R - 0.5, Color(0, 0, 0, 0.7), false, 1.0, true)
		for i in 16:
			var a := i * TAU / 16.0
			var dir := Vector2(sin(a), -cos(a))
			var len := 4.0 if i % 4 == 0 else 2.0
			draw_line(c + dir * (R - Minimap.BEZEL - len), c + dir * (R - Minimap.BEZEL), Color(0.9, 0.8, 0.6, 0.45), 1.0, true)
		# the 25 m ring: how close a sleeping enemy shows up
		draw_circle(c, MapData.ENEMY_NEAR * map.px_per_m, Color(0.9, 0.85, 0.7, 0.08), false, 1.0, true)
		# view cone, straight ahead
		var cone := PackedVector2Array([c])
		var half := deg_to_rad(28.0)
		for i in 9:
			var a := -half + i * half * 2.0 / 8.0
			cone.append(c + Vector2(sin(a), -cos(a)) * 46.0)
		draw_colored_polygon(cone, Color(0.31, 0.82, 1.0, 0.13))
		var pc := MapArt.color_of(map.data, "player")
		MapArt.draw_glyph(self, MapArt.glyph_of(map.data, "player"), c, 7.0, pc, MapArt.OUTLINE, 1.6)
