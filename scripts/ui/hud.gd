class_name Hud
extends CanvasLayer
## The in-game HUD (layer 5): vitals bars (bottom left), what is in hand and on the body
## (bottom right), a compass strip (top), a crosshair while the mouse is captured, toasts,
## a red damage vignette on Vitals.hurt (stronger on the side the blow came from), and the
## enemy health bars and barks (EnemyBars).
## Cheap: the bars and labels change only on Vitals.changed / Inventory.equipped_changed;
## the per-frame work is a few float compares (compass heading, mouse mode) and no allocations.

const LOW_HEALTH := 25.0
const VIGNETTE_SHADER := """
shader_type canvas_item;
uniform float amount = 0.0;
uniform float low = 0.0;
uniform vec2 dir = vec2(0.0);
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float edge = smoothstep(0.6, 1.45, length(p * vec2(1.0, 0.85)));
	float side = 0.55 + 1.0 * max(0.0, dot(normalize(p + 1e-4), dir)) * length(dir);
	float a = clamp((amount * side + low) * edge, 0.0, 0.75);
	COLOR = vec4(0.45, 0.02, 0.01, a);
}
"""

var root: UiRoot
var health_bar: ProgressBar
var water_bar: ProgressBar
var food_bar: ProgressBar
var rads_bar: ProgressBar
var values: Array[Label] = []
var equipment: Control
var weapon_label: Label
var armor_label: Label
var weapon_icon: TextureRect
var armor_icon: TextureRect
var vignette: ColorRect
var compass: Compass
var crosshair: Control
var toast_label: Label
var enemy_bars: EnemyBars
var landmarks: Landmarks
var banner: Control
var banner_site: Label
var banner_top: Label
var tracker: Control
var tracker_title: Label
var tracker_step: Label
var radio: Control
var radio_line: Label
var save_note: Label
var radio_wait := 0.0
var _radio_tween: Tween
var _save_tween: Tween
var _rng := RandomNumberGenerator.new()

const RADIO_FIRST := Vector2(45, 80)    # seconds before the first broadcast
const RADIO_EVERY := Vector2(110, 210)  # and between broadcasts
var _banner_tween: Tween
var hurt_amount := 0.0
var _was_low := false
var _toast_tween: Tween

func _ready() -> void:
	layer = 5
	add_to_group("hud")
	root = UiRoot.on(self)
	_build_vignette()
	enemy_bars = EnemyBars.new()
	enemy_bars.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(enemy_bars)
	_build_vitals()
	_build_equipment()
	compass = Compass.new()
	compass.anchor_left = 0.5
	compass.anchor_right = 0.5
	compass.offset_left = -200
	compass.offset_right = 200
	compass.offset_top = 14
	compass.offset_bottom = 58
	root.add_child(compass)
	crosshair = Crosshair.new()
	# above the scavenger's head (the third-person aim point), not on its back
	crosshair.anchor_left = 0.5
	crosshair.anchor_right = 0.5
	crosshair.anchor_top = 0.38
	crosshair.anchor_bottom = 0.38
	root.add_child(crosshair)
	toast_label = UiTheme.label(root, 17)
	toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast_label.anchor_right = 1.0
	toast_label.anchor_top = 0.70
	toast_label.anchor_bottom = 0.70
	toast_label.add_theme_constant_override("shadow_offset_y", 2)
	toast_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	toast_label.modulate.a = 0.0
	_adopt_hint()
	var pack := get_tree().get_first_node_in_group("pack_ui")
	if pack and pack.has_signal("toggled"):
		pack.connect("toggled", _on_pack_toggled)
	_build_banner()
	_build_tracker()
	_build_radio()
	enemy_bars.elite_near.connect(func(_e): toast(UiTheme.pick("elite_warnings", "Elite nearby.")))
	QuestLog.listen(self, _on_quest)
	var st := Game.state()
	if st:
		for sig in ["saved", "loaded", "load_failed"]:
			if st.has_signal(sig):
				var key: String = {"saved": "saved", "loaded": "loaded", "load_failed": "failed"}[sig]
				var argc := 0
				for d in st.get_signal_list():
					if d.name == sig:
						argc = d.args.size()
				var cb := show_save.bind(key)
				st.connect(sig, cb.unbind(argc) if argc > 0 else cb)
	update_tracker()
	var player := get_parent().get_node_or_null("Player") as Node3D
	landmarks = Landmarks.new()
	add_child(landmarks)
	if player and landmarks.setup(get_parent(), player):
		compass.marks = landmarks.shown
		landmarks.entered.connect(show_banner)
		landmarks.update()
	else:
		landmarks.set_process(false)
	Game.vitals().changed.connect(_on_vitals)
	Game.vitals().hurt.connect(_on_hurt)
	Game.inventory().equipped_changed.connect(_on_equipped)
	_on_vitals()
	_on_equipped()

func _process(delta: float) -> void:
	crosshair.visible = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	var cam := get_viewport().get_camera_3d()
	if cam:
		var f := -cam.global_basis.z
		compass.set_heading(atan2(f.x, -f.z))
	radio_wait -= delta
	if radio_wait <= 0.0:
		radio_wait = _rng.randf_range(RADIO_EVERY.x, RADIO_EVERY.y)
		if not Game.vitals().dead:
			say_radio()
	if hurt_amount > 0.0:
		hurt_amount = maxf(0.0, hurt_amount - delta * 0.9)
		vignette.material.set_shader_parameter("amount", hurt_amount)
	_update_vignette_visible()

func _on_pack_toggled(open: bool) -> void:
	equipment.visible = not open
	if radio:
		radio.self_modulate.a = 0.0 if open else 1.0
		radio_line.visible = not open
		radio.get_child(0).visible = not open

const HINT_MARGIN := 24.0
var hint: Label

## The camera's control hint (Player/CameraRig/HUD/Hint) joins the scaled root, under the
## compass, wrapped inside the 1280×720 design area so it scales with the rest and never
## runs off the side of a 720p window.
func _adopt_hint() -> void:
	hint = get_parent().get_node_or_null("Player/CameraRig/HUD/Hint") as Label
	if hint == null:
		return
	hint.reparent(root, false)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.clip_text = false
	hint.grow_horizontal = Control.GROW_DIRECTION_END
	hint.grow_vertical = Control.GROW_DIRECTION_END
	root.resized.connect(_fit_hint)
	_fit_hint()

func _fit_hint() -> void:
	if hint == null:
		return
	var w := maxf(1.0, root.size.x - HINT_MARGIN * 2.0)
	hint.size = Vector2(w, hint.size.y)
	hint.size = Vector2(w, hint.get_minimum_size().y)
	hint.position = Vector2(HINT_MARGIN, 70)

func _build_vignette() -> void:
	vignette = ColorRect.new()
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := ShaderMaterial.new()
	m.shader = Shader.new()
	m.shader.code = VIGNETTE_SHADER
	vignette.material = m
	vignette.visible = false
	root.add_child(vignette)

func _update_vignette_visible() -> void:
	var on := hurt_amount > 0.0 or _was_low
	if vignette.visible != on:
		vignette.visible = on

func _panel(anchor_x: float) -> VBoxContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", UiTheme.box(Color(0.09, 0.08, 0.07, 0.62), Color(0.45, 0.38, 0.30, 0.55), 1, 10.0))
	p.anchor_left = anchor_x
	p.anchor_right = anchor_x
	p.anchor_top = 1.0
	p.anchor_bottom = 1.0
	p.grow_horizontal = Control.GROW_DIRECTION_BEGIN if anchor_x > 0.5 else Control.GROW_DIRECTION_END
	p.grow_vertical = Control.GROW_DIRECTION_BEGIN
	p.offset_left = -20 if anchor_x > 0.5 else 20
	p.offset_right = p.offset_left
	p.offset_top = -20
	p.offset_bottom = -20
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(p)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 5)
	p.add_child(col)
	return col

func _build_vitals() -> void:
	var col := _panel(0.0)
	health_bar = _row(col, "HP", UiTheme.HEALTH)
	water_bar = _row(col, "H2O", UiTheme.WATER)
	food_bar = _row(col, "FOOD", UiTheme.FOOD)
	rads_bar = _row(col, "RAD", UiTheme.RADS)

func _row(col: VBoxContainer, name: String, color: Color) -> ProgressBar:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	col.add_child(row)
	var l := UiTheme.label(row, 12, UiTheme.DIM)
	l.text = name
	l.custom_minimum_size.x = 38
	var b := UiTheme.bar(row, color, Vector2(170, 9))
	var v := UiTheme.label(row, 13)
	v.custom_minimum_size.x = 30
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	values.append(v)
	return b

func _build_equipment() -> void:
	var col := _panel(1.0)
	equipment = col.get_parent()
	weapon_icon = _equip_row(col)
	weapon_label = col.get_child(0).get_child(1)
	armor_icon = _equip_row(col)
	armor_label = col.get_child(1).get_child(1)

func _equip_row(col: VBoxContainer) -> TextureRect:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	col.add_child(row)
	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(28, 28)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(icon)
	var l := UiTheme.label(row, 14)
	l.custom_minimum_size.x = 190
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return icon

func _on_vitals() -> void:
	var v := Game.vitals()
	health_bar.value = v.health
	water_bar.value = v.water
	food_bar.value = v.food
	rads_bar.value = v.radiation
	values[0].text = str(roundi(v.health))
	values[1].text = str(roundi(v.water))
	values[2].text = str(roundi(v.food))
	values[3].text = str(roundi(v.radiation))
	var low := v.health < LOW_HEALTH and v.health > 0.0 and not v.dead
	if low and not _was_low:
		toast(UiTheme.pick("low_health", "Health critical."))
	if low != _was_low:
		_was_low = low
		vignette.material.set_shader_parameter("low", 0.28 if low else 0.0)
		_update_vignette_visible()

func _on_hurt(amount: float, from: Vector3) -> void:
	hurt_amount = clampf(maxf(hurt_amount, 0.22 + amount / 45.0), 0.0, 0.7)
	var dir := Vector2.ZERO
	var cam := get_viewport().get_camera_3d()
	if cam and from.is_finite():
		var to := from - cam.global_position
		var d := Vector2(to.dot(cam.global_basis.x), to.dot(cam.global_basis.z))  # right, back
		if d.length_squared() > 1e-4:
			dir = d.normalized()
	vignette.material.set_shader_parameter("dir", dir)
	vignette.material.set_shader_parameter("amount", hurt_amount)
	_update_vignette_visible()

func _on_equipped() -> void:
	_show_equipped(Game.inventory().equipped_item("weapon"), weapon_label, weapon_icon, "Fists", "damage", "dmg", 5)
	_show_equipped(Game.inventory().equipped_item("armor"), armor_label, armor_icon, "No armor", "armor", "arm", 0)

func _show_equipped(item: Dictionary, l: Label, icon: TextureRect, none: String, stat: String, short: String, base: float) -> void:
	if item.is_empty():
		l.text = "%s   %s %d" % [none, short, roundi(base)] if base > 0 else none
		l.modulate = UiTheme.DIM
		icon.texture = null
	else:
		var v := float(item.get("stats", {}).get(stat, 0))
		l.text = "%s   %s %s" % [item.name, short, str(roundi(v)) if is_equal_approx(v, roundf(v)) else str(v)]
		l.modulate = Color.WHITE
		icon.texture = InventoryUI._swatch(item)

func _build_banner() -> void:
	banner = VBoxContainer.new()
	banner.anchor_left = 0.5
	banner.anchor_right = 0.5
	banner.anchor_top = 0.17
	banner.anchor_bottom = 0.17
	banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	banner.add_theme_constant_override("separation", 0)
	root.add_child(banner)
	var top := UiTheme.label(banner, 13, UiTheme.DIM)
	top.text = "ENTERING"
	banner_top = top
	top.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var v := FontVariation.new()
	v.base_font = UiTheme.font()
	v.spacing_glyph = 3
	top.add_theme_font_override("font", v)
	banner_site = UiTheme.label(banner, 26, UiTheme.WARM)
	banner_site.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner_site.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	banner_site.add_theme_constant_override("shadow_outline_size", 6)
	var rule := ColorRect.new()
	rule.color = Color(UiTheme.WARM, 0.6)
	rule.custom_minimum_size = Vector2(0, 1)
	banner.add_child(rule)
	banner.modulate.a = 0.0
	banner.visible = false

## "Entering <site>": fades in, holds, fades out.
func show_banner(site: String) -> void:
	banner_line("ENTERING", site)

## A two-line banner under the compass (small caps line, big warm line).
func banner_line(top: String, main: String) -> void:
	banner_top.text = top.to_upper()
	banner_site.text = main
	banner.visible = true
	banner.reset_size()
	banner.offset_left = -banner.size.x * 0.5
	banner.offset_right = banner.size.x * 0.5
	if _banner_tween:
		_banner_tween.kill()
	_banner_tween = create_tween()
	_banner_tween.tween_property(banner, "modulate:a", 1.0, 0.5)
	_banner_tween.tween_interval(2.8)
	_banner_tween.tween_property(banner, "modulate:a", 0.0, 0.8)
	_banner_tween.tween_callback(banner.hide)
	compass.queue_redraw()

func _build_tracker() -> void:
	tracker = VBoxContainer.new()
	tracker.anchor_left = 1.0
	tracker.anchor_right = 1.0
	tracker.offset_left = -320
	tracker.offset_right = -22
	tracker.offset_top = 18
	tracker.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	tracker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tracker.add_theme_constant_override("separation", 1)
	root.add_child(tracker)
	tracker_title = UiTheme.label(tracker, 14, UiTheme.WARM)
	tracker_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	tracker_step = UiTheme.label(tracker, 13)
	tracker_step.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	tracker_step.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for l in [tracker_title, tracker_step]:
		l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
		l.add_theme_constant_override("shadow_outline_size", 4)
	tracker.visible = false

## The tracker line (top right): the tracked or latest active job and its current step.
func update_tracker() -> void:
	var id := QuestLog.current()
	tracker.visible = id != ""
	if id == "":
		return
	tracker_title.text = "◆  " + str(QuestLog.get_def(id).get("title", id))
	tracker_step.text = QuestLog.step_line(id)

func _on_quest(kind: String, id: String) -> void:
	var q := QuestLog.get_def(id)
	var top := UiTheme.pick_in("quest_ui", kind, kind)
	var main := str(q.get("title", id))
	if kind == "updated":
		var line := QuestLog.step_line(id)
		main = line if line != "" else main
	banner_line(top, main)
	Game.sfx("ui_open")
	update_tracker()

func _build_radio() -> void:
	radio = PanelContainer.new()
	radio.add_theme_stylebox_override("panel", UiTheme.box(Color(0.06, 0.055, 0.05, 0.6), Color(0, 0, 0, 0), 0, 8.0))
	radio.anchor_left = 0.5
	radio.anchor_right = 0.5
	radio.anchor_top = 1.0
	radio.anchor_bottom = 1.0
	radio.offset_top = -132
	radio.offset_bottom = -132
	radio.grow_horizontal = Control.GROW_DIRECTION_BOTH
	radio.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(radio)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	radio.add_child(row)
	var tag := UiTheme.label(row, 11, UiTheme.WARM)
	tag.text = "RADIO"
	tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	radio_line = UiTheme.label(row, 14, Color(0.86, 0.84, 0.78))
	radio_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	radio_line.custom_minimum_size.x = 560
	radio.visible = false
	radio.modulate.a = 0.0
	radio_wait = _rng.randf_range(RADIO_FIRST.x, RADIO_FIRST.y)
	save_note = UiTheme.label(root, 12, UiTheme.DIM)
	save_note.anchor_left = 1.0
	save_note.anchor_right = 1.0
	save_note.anchor_top = 1.0
	save_note.anchor_bottom = 1.0
	save_note.offset_left = -420
	save_note.offset_right = -24
	save_note.offset_top = -126
	save_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	save_note.modulate.a = 0.0

## A radio subtitle along the bottom (a random radio_chatter line), held long enough to read.
func say_radio(text := "") -> void:
	if text == "":
		text = UiTheme.pick("radio_chatter")
	if text == "":
		return
	radio_line.text = text
	radio.visible = true
	radio.reset_size()
	radio.offset_left = -radio.size.x * 0.5
	radio.offset_right = radio.size.x * 0.5
	if _radio_tween:
		_radio_tween.kill()
	_radio_tween = create_tween()
	_radio_tween.tween_property(radio, "modulate:a", 1.0, 0.4)
	_radio_tween.tween_interval(2.5 + text.length() / 16.0)
	_radio_tween.tween_property(radio, "modulate:a", 0.0, 0.8)
	_radio_tween.tween_callback(radio.hide)

## A quiet line above the equipment panel when the game saves or loads (save_ui).
func show_save(key: String) -> void:
	save_note.text = "◆  " + UiTheme.pick_in("save_ui", key, key.capitalize())
	save_note.modulate = Color(1, 0.75, 0.7) if key == "failed" else Color.WHITE
	if _save_tween:
		_save_tween.kill()
	_save_tween = create_tween()
	_save_tween.tween_interval(2.5)
	_save_tween.tween_property(save_note, "modulate:a", 0.0, 0.8)

## A line in the middle of the screen that fades after two seconds.
func toast(text: String) -> void:
	toast_label.text = text
	toast_label.modulate.a = 1.0
	if _toast_tween:
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(1.6)
	_toast_tween.tween_property(toast_label, "modulate:a", 0.0, 0.4)


## The compass strip: N, E, S, W and the points between, sliding with the camera heading.
## Redrawn only when the heading changes.
class Compass extends Control:
	const SPAN := PI * 0.75   # the strip shows 135 degrees
	const POINTS := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	var heading := 0.0
	var marks: Array = []   # Landmarks.Mark, kept up to date by Landmarks (same array)
	var _sig := 0.0
	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		clip_contents = true
	func set_heading(h: float) -> void:
		# also redraw when the marks' bearings move (the player walked): a cheap checksum
		var sig := 0.0
		for m in marks:
			sig += m.bearing
		if absf(angle_difference(h, heading)) > 0.002 or absf(sig - _sig) > 0.002:
			heading = h
			_sig = sig
			queue_redraw()
	func _draw() -> void:
		var w := size.x
		var mid := w * 0.5
		var f := UiTheme.font()
		var row := 22.0   # cardinal points above, landmarks below
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.09, 0.08, 0.07, 0.6))
		draw_line(Vector2(0, size.y - 0.5), Vector2(w, size.y - 0.5), Color(0.45, 0.38, 0.30, 0.6), 1.0)
		# landmarks: every diamond, but a name only where it does not run into another;
		# sites first, then the marks nearest the middle (where the player looks)
		var order: Array = []
		for m in marks:
			var mx := mid + angle_difference(heading, m.bearing) / SPAN * w
			if mx > -60 and mx < w + 60:
				order.append([(0.0 if m.site else 1000.0) + absf(mx - mid), mx, m])
		order.sort_custom(func(a, b): return a[0] < b[0])
		var taken: Array[Vector2] = []
		for o in order:
			var mx: float = o[1]
			var m = o[2]
			var fade := clampf((1.0 - absf(mx - mid) / mid) * 1.6, 0.0, 1.0)
			var c: Color = (UiTheme.WARM if m.site else UiTheme.TEXT) * Color(1, 1, 1, fade * (1.0 if m.site else 0.75))
			var r := 3.5 if m.site else 2.5
			draw_colored_polygon(PackedVector2Array([Vector2(mx, row + 4 - r), Vector2(mx + r, row + 4), Vector2(mx, row + 4 + r), Vector2(mx - r, row + 4)]), c)
			var fs := 11 if m.site else 10
			var half := f.get_string_size(m.name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x * 0.5 + 6.0
			var free := mx - half >= -4.0 and mx + half <= w + 4.0
			for t in taken:
				if mx + half > t.x and mx - half < t.y:
					free = false
					break
			if free:
				taken.append(Vector2(mx - half, mx + half))
				draw_string(f, Vector2(mx - 90, row + 21), m.name, HORIZONTAL_ALIGNMENT_CENTER, 180, fs, c)
		for i in 24:
			var a := i * TAU / 24.0
			var x := mid + angle_difference(heading, a) / SPAN * w
			if x < -20 or x > w + 20:
				continue
			var fade := 1.0 - absf(x - mid) / mid
			if i % 3 == 0:
				var p: String = POINTS[i / 3]
				var big := i % 6 == 0
				var fs := 15 if big else 12
				var col := (UiTheme.WARM if p == "N" else UiTheme.TEXT) * Color(1, 1, 1, clampf(fade * 1.5, 0, 1))
				draw_string(f, Vector2(x - 20, row * 0.5 + fs * 0.4), p, HORIZONTAL_ALIGNMENT_CENTER, 40, fs, col)
			else:
				draw_line(Vector2(x, row - 6), Vector2(x, row - 1), Color(0.9, 0.87, 0.82, 0.5 * fade), 1.0)
		draw_line(Vector2(mid, 0), Vector2(mid, 5), UiTheme.WARM, 2.0)

## A small dot with four short ticks.
class Crosshair extends Control:
	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
	func _draw() -> void:
		var c := Color(1, 0.96, 0.9, 0.85)
		var s := Color(0, 0, 0, 0.5)
		for k in [[s, 3.0], [c, 1.5]]:
			draw_circle(Vector2.ZERO, k[1], k[0])
		for d in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
			draw_line(d * 7.0, d * 12.0, s, 3.0)
			draw_line(d * 7.0, d * 12.0, c, 1.5)
