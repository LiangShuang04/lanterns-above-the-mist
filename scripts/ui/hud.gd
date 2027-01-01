class_name Hud
extends CanvasLayer
## The in-game HUD (layer 5): HP + qi bars, realm and cultivation progress (bottom left),
## a compact warning strip that only appears when thirst, hunger or fog run high,
## 6-slot technique hotbar (bottom centre), what is in hand and on the body (bottom right),
## a compass strip (top), a crosshair while the mouse is captured, toasts, a red damage
## vignette on Vitals.hurt (stronger on the side the blow came from), and the enemy health
## bars and barks (EnemyBars).
## Cheap: the bars and labels change only on Vitals.changed / qi_changed / equipped_changed
## and a 4 Hz realm poll; the per-frame work is a few float compares (compass heading, mouse
## mode, hotbar cooldown) and no allocations unless the hotbar actually changed.

const LOW_HEALTH := 25.0
const LOW_WATER := 25.0
const LOW_FOOD := 25.0
const HIGH_RADS := 60.0
const REALM_POLL := 0.25
const TURN_RATE := 12.0   # compass heading smoothing, same as Minimap.TURN_RATE
const HINT_MOVE_TIME := 8.0    # the hint fades after this much actual movement
const HINT_FALLBACK := 45.0    # ... or after this long in the world even if standing still
const HINT_FADE := 1.5
const HINT_MARGIN := 24.0
const HINT_TOP := 18.0
const HINT_W := 400.0          # top-left corner, clear of the compass (starts at x = 440)
const BANNER_MAX_W := 540.0    # keeps the top banner clear of the tracker and minimap
const ROW_W := 240.0
const BAR_INSET := 5.0
const BAR_FRAME_ALPHA := 0.42
const NEED_W := 28.0
const COMPASS_W := 240.0        # 40 % narrower than the old 400 px slab strip
const TOAST_BOTTOM := 168.0     # design px above the bottom edge: clear of the hotbar name
const RADIO_BOTTOM := 108.0     # sits just above the hotbar's spell name
const TRACKER_PAD := Vector2(14.0, 8.0)   # smear overhang beyond the tracker (>= 10 px sides)
const TRACKER_PAD_X := 14.0
const TRACKER_PAD_Y := 6.0
## Story 022: the vitals ink stroke overhangs the panel; the right overhang clears the
## 9-slice dry tail so the HP/QI values never sit on the fading brush end.
const VITALS_PAD_LEFT := 16.0
const VITALS_PAD_RIGHT := 40.0
const VITALS_PAD_Y := 10.0
const SPELL_COST_COLOR := Color(0.82, 0.96, 0.88)
const SPELL_COST_BADGE := Color(0.035, 0.046, 0.041, 0.94)
const SPELL_COOLDOWN_COLOR := Color(1.0, 0.96, 0.86)
const SPELL_OUTLINE_SHADE := Color(0.012, 0.018, 0.016, 0.92)
## Hotbar text geometry in slot-local design px: the cost sits inside the slot's solid
## ink, clear of the brushed selected ring; the cooldown number stays centred above it.
const SPELL_COST_X := Hotbar.SLOT - 32.0
const SPELL_COST_BASELINE := 45.0
const SPELL_COST_W := 18.0
const SPELL_COST_FONT := 11
const SPELL_COOLDOWN_FONT := 13
const SPELL_OUTLINE_OFFSETS: Array[Vector2] = [Vector2(-1.2, 0), Vector2(1.2, 0), Vector2(0, -1.2), Vector2(0, 1.2), Vector2(1.0, 1.2)]
const BANNER_PAD := Vector2(28.0, 8.0)
const HINT_PAD_X := 8.0
const HINT_PAD_Y := 5.0
const QI_COLOR := Color(0.46, 0.76, 0.66)
## Pale jade: keeps a spent-qi trail clearly apart from the orange damage trail in both modes.
const QI_TRAIL := Color(0.82, 0.97, 0.86)
const QI_TRAIL_ALT := Color(0.90, 1.0, 0.92)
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
static var _smear_tex: Texture2D
static var _dense_smear_tex: Texture2D

## The one original ink-wash brush stroke (assets/ui/hud/ink_stroke.png, built by
## tools/recolor_hud_textures.gd), neutral white and tinted dark ink by each caller.
## 9-sliced with UiTheme.HUD_STROKE_MARGIN_X/Y so the dry ends never stretch.
static func smear_texture() -> Texture2D:
	if _smear_tex == null:
		var path := UiTheme.HUD_DIR + "ink_stroke.png"
		if ResourceLoader.exists(path):
			_smear_tex = load(path) as Texture2D
	return _smear_tex

## Story 022: the denser wash of the same brush stroke (ink_stroke_dense.png), same
## 192x48 size and 9-slice margins, behind the vitals block and the weapon panel.
static func dense_smear_texture() -> Texture2D:
	if _dense_smear_tex == null:
		var path := UiTheme.HUD_DIR + "ink_stroke_dense.png"
		if ResourceLoader.exists(path):
			_dense_smear_tex = load(path) as Texture2D
		if _dense_smear_tex == null:
			_dense_smear_tex = smear_texture()
	return _dense_smear_tex

var health_bar: DamageBar
var qi_bar: DamageBar
var water_bar: ProgressBar
var food_bar: ProgressBar
var rads_bar: ProgressBar
var values: Array[Label] = []
var qi_value: Label
var qi_row: HBoxContainer
var needs_panel: PanelContainer
var need_rows: Array[HBoxContainer] = []
var need_values: Array[Label] = []
var realm_box: VBoxContainer
var realm_label: Label
var realm_stage: Label
var progress_bar: ProgressBar
var vitals_panel: PanelContainer
var vitals_smear: NinePatchRect
var hotbar: Hotbar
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
var tracker_smear: NinePatchRect
var tracker_title: Label
var tracker_step: Label
var radio: Control
var radio_line: Label
var save_note: Label
var radio_wait := 0.0
var _radio_tween: Tween
var _save_tween: Tween
var _rng := RandomNumberGenerator.new()
var _compass_player: Node3D
var _has_heading := false
var _spells: Node
var _spell_conns := {}
var _qi := 0.0
var _max_qi := 100.0
var _has_qi := false
var _qi_ready := false
var _shown_max_qi := -1.0
var _realm_t := 0.0
var _realm_sig := ""
var _hint_t := HINT_MOVE_TIME
var _hint_elapsed := 0.0
var _hint_last_pos := Vector3.INF
var _hint_faded := false
var _hint_raw := ""
var _hint_wrapped := ""
var _banner_active := false
var _banner_held := false
var _map_data_node: Node
var _progression_hud: Node

const RADIO_FIRST := Vector2(45, 80)    # seconds before the first broadcast
const RADIO_EVERY := Vector2(110, 210)  # and between broadcasts
var _banner_tween: Tween
var hurt_amount := 0.0
var _hurt_pending := false
var _dead_seen := false
var _shown_health := -1.0
var _was_low := false
var _toast_tween: Tween
var _elite_hold := 0.0
var _pending_elite := ""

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
	_build_hotbar()
	compass = Compass.new()
	compass.anchor_left = 0.5
	compass.anchor_right = 0.5
	compass.offset_left = -COMPASS_W * 0.5
	compass.offset_right = COMPASS_W * 0.5
	compass.offset_top = 14
	compass.offset_bottom = 58
	root.add_child(compass)
	crosshair = Crosshair.new()
	# above the cultivator's head (the third-person aim point), not on its back
	crosshair.anchor_left = 0.5
	crosshair.anchor_right = 0.5
	crosshair.anchor_top = 0.38
	crosshair.anchor_bottom = 0.38
	root.add_child(crosshair)
	toast_label = UiTheme.label(root, 17)
	toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast_label.anchor_right = 1.0
	toast_label.anchor_top = 1.0
	toast_label.anchor_bottom = 1.0
	toast_label.offset_top = -TOAST_BOTTOM
	toast_label.offset_bottom = -TOAST_BOTTOM
	toast_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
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
	enemy_bars.elite_near.connect(_on_elite_near)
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
	_compass_player = player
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
	if Game.vitals().has_signal("died"):
		Game.vitals().connect("died", _on_died)
	var opts := GameOptions.instance()
	if opts != null and not opts.options_changed.is_connected(_on_options_changed):
		opts.options_changed.connect(_on_options_changed)
	if Game.vitals().has_signal("qi_changed"):
		Game.vitals().connect("qi_changed", _on_qi)
	Game.inventory().equipped_changed.connect(_on_equipped)
	_on_vitals()
	_on_equipped()
	_refresh_realm()
	_bind_spells(_find_spells())
	_bind_banner_blockers()
	DamageNumbers.attach(self)
	HitDirection.attach(self)

func _process(delta: float) -> void:
	crosshair.visible = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if _elite_hold > 0.0:
		_elite_hold = maxf(0.0, _elite_hold - delta)
		if _elite_hold <= 0.0 and _pending_elite != "":
			var line := _pending_elite
			_pending_elite = ""
			toast(line)
	_update_compass(delta)
	radio_wait -= delta
	if radio_wait <= 0.0:
		radio_wait = _rng.randf_range(RADIO_EVERY.x, RADIO_EVERY.y)
		if not Game.vitals().dead:
			say_radio()
	if hurt_amount > 0.0:
		hurt_amount = maxf(0.0, hurt_amount - delta * 0.9)
		vignette.material.set_shader_parameter("amount", hurt_amount)
	_update_vignette_visible()
	_realm_t -= delta
	if _realm_t <= 0.0:
		_realm_t = REALM_POLL
		_refresh_realm()
		_bind_spells(_find_spells())
	if _spells != null and is_instance_valid(_spells):
		hotbar.refresh(_spells, _qi, _has_qi)
	elif hotbar.visible:
		_bind_spells(null)
	_update_hint(delta)
	_update_banner()

## The compass follows the player's body (MapData.facing_yaw), eased with the minimap's
## TURN_RATE so both agree. No usable facing (or no player) keeps the last heading.
func _update_compass(delta: float) -> void:
	if not MapData.has_facing(_compass_player):
		return
	var target := MapData.facing_yaw(_compass_player, compass.heading)
	if not _has_heading or delta <= 0.0:
		_has_heading = true
	else:
		target = lerp_angle(compass.heading, target, 1.0 - exp(-TURN_RATE * delta))
	compass.set_heading(target)

func _on_pack_toggled(open: bool) -> void:
	equipment.visible = not open
	if radio:
		radio.self_modulate.a = 0.0 if open else 1.0
		radio_line.visible = not open
		radio.get_child(0).visible = not open

var hint: Label

## The camera's control hint (Player/CameraRig/HUD/Hint) joins the scaled root in the free
## top-left corner, wrapped to HINT_W at the " · " entry separators so a line never breaks
## inside an entry, and clear of the compass, the banners and the minimap.
func _adopt_hint() -> void:
	hint = get_parent().get_node_or_null("Player/CameraRig/HUD/Hint") as Label
	if hint == null:
		return
	hint.reparent(root, false)
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.clip_text = false
	var sb := UiTheme.box(Color(UiTheme.INK, 0.62), Color(UiTheme.WARM, 0.35), 1, 0.0, 3)
	sb.content_margin_left = HINT_PAD_X
	sb.content_margin_right = HINT_PAD_X
	sb.content_margin_top = HINT_PAD_Y
	sb.content_margin_bottom = HINT_PAD_Y
	hint.add_theme_stylebox_override("normal", sb)
	hint.grow_horizontal = Control.GROW_DIRECTION_END
	hint.grow_vertical = Control.GROW_DIRECTION_END
	root.resized.connect(_fit_hint)
	hint.resized.connect(_on_hint_resized)
	_fit_hint()
	hint.visible = true
	if hint.modulate.a < 1.0:
		hint.modulate.a = 1.0
	_hint_last_pos = Vector3.INF

## The minimap also sizes the hint once (to run short of the minimap); keep our corner width
## and our own entry-based line breaks.
func _on_hint_resized() -> void:
	if hint != null and is_instance_valid(hint) and (absf(hint.size.x - HINT_W) > 0.5 or hint.autowrap_mode != TextServer.AUTOWRAP_OFF):
		_fit_hint()

## Fades the hint after HINT_MOVE_TIME of real movement (standing still does not count),
## with HINT_FALLBACK as the long stop for a player who never moves.
func _update_hint(delta: float) -> void:
	if hint == null or not is_instance_valid(hint):
		return
	if hint.autowrap_mode != TextServer.AUTOWRAP_OFF or absf(hint.size.x - HINT_W) > 0.5:
		_fit_hint()
	if _hint_t <= 0.0:
		# the camera re-shows its own label while the mouse is free; keep ours hidden
		if _hint_faded and hint.visible:
			hint.visible = false
		return
	var moved := false
	if _compass_player != null and is_instance_valid(_compass_player):
		var pos := _compass_player.global_position
		if _hint_last_pos.is_finite() and delta > 0.0:
			var d := Vector2(pos.x - _hint_last_pos.x, pos.z - _hint_last_pos.z).length()
			var state = _compass_player.get("state")
			moved = d > 0.5 * delta and state != "fly" and visible
		_hint_last_pos = pos
	_hint_elapsed += delta
	if moved:
		_hint_t = maxf(0.0, _hint_t - delta)
	if _hint_t <= 0.0 or _hint_elapsed >= HINT_FALLBACK:
		_hint_t = 0.0
		_fade_hint()

## After the hint's time it fades away and leaves the top clear.
func _fade_hint() -> void:
	if hint == null or not is_instance_valid(hint):
		return
	var tw := create_tween()
	tw.tween_property(hint, "modulate:a", 0.0, HINT_FADE)
	tw.tween_callback(func():
		_hint_faded = true
		if is_instance_valid(hint):
			hint.visible = false)

func _fit_hint() -> void:
	if hint == null or not is_instance_valid(hint):
		return
	hint.autowrap_mode = TextServer.AUTOWRAP_OFF
	_wrap_hint()
	hint.size = Vector2(HINT_W, 0.0)
	hint.size = Vector2(HINT_W, hint.get_minimum_size().y)
	hint.position = Vector2(HINT_MARGIN, HINT_TOP)

## Greedy wrap of the hint's " · " separated entries: a line only breaks between entries.
## Rewraps from the raw string even if the label now holds our own line-broken text.
func _wrap_hint() -> void:
	var current := hint.text
	if _hint_raw != "" and current == _hint_wrapped:
		current = _hint_raw
	else:
		_hint_raw = current.replace("\n", " · ")
	var f := hint.get_theme_font("font")
	var fs := hint.get_theme_font_size("font_size")
	var wrap_w := HINT_W - HINT_PAD_X * 2.0
	var entries := _hint_raw.split(" · ", false)
	var lines := PackedStringArray()
	var line := ""
	for raw_e in entries:
		var e := str(raw_e).strip_edges()
		if e == "":
			continue
		if line == "":
			line = e
			continue
		var cand := line + " · " + e
		if f.get_string_size(cand, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= wrap_w:
			line = cand
		else:
			lines.append(line)
			line = e
	if line != "":
		lines.append(line)
	var wrapped := "\n".join(lines)
	_hint_wrapped = wrapped
	if hint.text != wrapped:
		hint.text = wrapped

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
	p.add_theme_stylebox_override("panel", UiTheme.panel_style())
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
	vitals_smear = NinePatchRect.new()
	vitals_smear.texture = dense_smear_texture()
	vitals_smear.patch_margin_left = UiTheme.HUD_STROKE_MARGIN_X
	vitals_smear.patch_margin_right = UiTheme.HUD_STROKE_MARGIN_X
	vitals_smear.patch_margin_top = UiTheme.HUD_STROKE_MARGIN_Y
	vitals_smear.patch_margin_bottom = UiTheme.HUD_STROKE_MARGIN_Y
	vitals_smear.modulate = Color(UiTheme.INK, UiTheme.HUD_DENSE_ALPHA)
	vitals_smear.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(vitals_smear)
	var stack := VBoxContainer.new()
	stack.anchor_left = 0.0
	stack.anchor_right = 0.0
	stack.anchor_top = 1.0
	stack.anchor_bottom = 1.0
	stack.grow_horizontal = Control.GROW_DIRECTION_END
	stack.grow_vertical = Control.GROW_DIRECTION_BEGIN
	stack.offset_left = 20
	stack.offset_right = 20
	stack.offset_top = -20
	stack.offset_bottom = -20
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_theme_constant_override("separation", 6)
	root.add_child(stack)
	_build_needs(stack)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_child(panel)
	vitals_panel = panel
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	panel.add_child(col)
	realm_box = VBoxContainer.new()
	realm_box.add_theme_constant_override("separation", 3)
	realm_box.custom_minimum_size.x = ROW_W + 72.0
	col.add_child(realm_box)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	realm_box.add_child(head)
	realm_label = UiTheme.label(head, 14, Color(0.98, 0.90, 0.68))
	realm_label.add_theme_font_override("font", UiTheme.heading_font())
	realm_label.add_theme_color_override("font_outline_color", Color(UiTheme.INK, 0.95))
	realm_label.add_theme_constant_override("outline_size", 5)
	realm_label.add_theme_color_override("font_shadow_color", Color(0.01, 0.02, 0.02, 0.85))
	realm_label.add_theme_constant_override("shadow_outline_size", 2)
	realm_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	realm_stage = UiTheme.label(head, 11, UiTheme.HUD_LABEL)
	realm_stage.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	realm_stage.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	progress_bar = UiTheme.bar(realm_box, UiTheme.WARM, Vector2(ROW_W + 72.0, 4))
	progress_bar.max_value = 1.0
	progress_bar.step = 0.001
	realm_box.visible = false
	health_bar = _row(col, "HP", UiTheme.HEALTH, 12, true) as DamageBar
	_style_health_bar()
	qi_bar = _row(col, "QI", QI_COLOR, 12, true) as DamageBar
	qi_bar.set_trail_color(QI_TRAIL, QI_TRAIL_ALT)
	qi_value = values[1]
	qi_row = qi_value.get_parent() as HBoxContainer
	qi_row.visible = false
	vitals_panel.item_rect_changed.connect(_sync_vitals_smear)
	vitals_panel.visibility_changed.connect(_sync_vitals_smear)
	stack.item_rect_changed.connect(_sync_vitals_smear)
	stack.visibility_changed.connect(_sync_vitals_smear)
	root.resized.connect(_sync_vitals_smear)
	_sync_vitals_smear()

## One soft ink brush stroke behind the whole vitals block (realm, HP, QI). Purely a
## background sibling in the root, so no container above health_bar changes and the
## layout is untouched when it shows or hides.
func _sync_vitals_smear() -> void:
	if vitals_smear == null or vitals_panel == null:
		return
	var on := vitals_panel.is_visible_in_tree()
	vitals_smear.visible = on
	if not on:
		return
	var s := root.scale.x if root.scale.x > 0.0 else 1.0
	var origin := (vitals_panel.get_global_rect().position - root.global_position) / s
	vitals_smear.position = origin - Vector2(VITALS_PAD_LEFT, VITALS_PAD_Y)
	vitals_smear.size = vitals_panel.size + Vector2(VITALS_PAD_LEFT + VITALS_PAD_RIGHT, VITALS_PAD_Y * 2.0)

## A compact strip above the vitals panel: one chip per need, each visible only when low.
func _build_needs(stack: VBoxContainer) -> void:
	needs_panel = PanelContainer.new()
	needs_panel.add_theme_stylebox_override("panel", UiTheme.panel_style())
	needs_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_child(needs_panel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	needs_panel.add_child(row)
	water_bar = _need_chip(row, "THIRST", UiTheme.WATER)
	food_bar = _need_chip(row, "HUNGER", UiTheme.FOOD)
	rads_bar = _need_chip(row, "FOG", UiTheme.RADS)
	needs_panel.visible = false

func _need_chip(row: HBoxContainer, name: String, color: Color) -> ProgressBar:
	var chip := HBoxContainer.new()
	chip.add_theme_constant_override("separation", 4)
	chip.visible = false
	row.add_child(chip)
	need_rows.append(chip)
	var l := UiTheme.label(chip, 10, UiTheme.DIM)
	l.text = name
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var b := UiTheme.bar(chip, color, Vector2(NEED_W, 5))
	var v := UiTheme.label(chip, 10)
	v.custom_minimum_size.x = 16
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	need_values.append(v)
	return b

func _row(col: VBoxContainer, name: String, color: Color, height := 11.0, damage := false) -> ProgressBar:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	col.add_child(row)
	var l := UiTheme.label(row, 11, UiTheme.HUD_LABEL)
	l.text = name
	l.custom_minimum_size.x = 24
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var b: ProgressBar
	if damage:
		# A plain Panel (not a PanelContainer): same faint bar-frame stroke, but the first
		# PanelContainer above health_bar stays vitals_panel (ProgressionHud anchors to it).
		var frame := Panel.new()
		var fs := UiTheme.bar_frame_style()
		fs.modulate_color = Color(1, 1, 1, BAR_FRAME_ALPHA)
		frame.add_theme_stylebox_override("panel", fs)
		frame.custom_minimum_size = Vector2(ROW_W, height + BAR_INSET * 2.0)
		frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(frame)
		b = UiTheme.damage_bar(frame, color, Vector2(ROW_W - BAR_INSET * 2.0, height))
		b.anchor_left = 0.0
		b.anchor_top = 0.0
		b.anchor_right = 1.0
		b.anchor_bottom = 1.0
		b.offset_left = BAR_INSET
		b.offset_top = BAR_INSET
		b.offset_right = -BAR_INSET
		b.offset_bottom = -BAR_INSET
	else:
		b = UiTheme.bar(row, color, Vector2(ROW_W, height))
	var v := UiTheme.label(row, 13)
	v.custom_minimum_size.x = 32
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	v.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	values.append(v)
	return b

func _build_hotbar() -> void:
	hotbar = Hotbar.new()
	hotbar.name = "Hotbar"
	hotbar.anchor_left = 0.5
	hotbar.anchor_right = 0.5
	hotbar.anchor_top = 1.0
	hotbar.anchor_bottom = 1.0
	hotbar.offset_left = -Hotbar.TOTAL_W * 0.5
	hotbar.offset_right = Hotbar.TOTAL_W * 0.5
	hotbar.offset_top = -20.0 - Hotbar.SLOT
	hotbar.offset_bottom = -20.0
	hotbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hotbar.visible = false
	root.add_child(hotbar)
	hotbar.name_label = UiTheme.label(hotbar, 15, UiTheme.WARM)
	hotbar.name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hotbar.name_label.position = Vector2((Hotbar.TOTAL_W - Hotbar.NAME_W) * 0.5, -28.0)
	hotbar.name_label.size = Vector2(Hotbar.NAME_W, 22.0)
	hotbar.name_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	hotbar.name_label.add_theme_constant_override("shadow_outline_size", 5)
	hotbar.name_label.visible = false

func _build_equipment() -> void:
	var col := _panel(1.0)
	equipment = col.get_parent()
	equipment.add_theme_stylebox_override("panel", UiTheme.equipment_style())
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
	var respawned := _dead_seen and not v.dead
	var h := float(v.health)
	var snap := false
	if _shown_health < 0.0:
		snap = true
	elif respawned:
		snap = true
	elif h < _shown_health - 0.0001:
		snap = not _hurt_pending
	_hurt_pending = false
	if not v.dead:
		_dead_seen = false
	_shown_health = h
	health_bar.set_health(h, 100.0, snap)
	values[0].text = str(roundi(h))
	var wv := float(v.water)
	var fv := float(v.food)
	var rv := float(v.radiation)
	water_bar.value = wv
	food_bar.value = fv
	rads_bar.value = rv
	need_values[0].text = str(roundi(wv))
	need_values[1].text = str(roundi(fv))
	need_values[2].text = str(roundi(rv))
	var wl := wv < LOW_WATER
	var fl := fv < LOW_FOOD
	var rl := rv > HIGH_RADS
	need_rows[0].visible = wl
	need_rows[1].visible = fl
	need_rows[2].visible = rl
	needs_panel.visible = wl or fl or rl
	_update_qi(v, respawned)
	var low := v.health < LOW_HEALTH and v.health > 0.0 and not v.dead
	if low and not _was_low:
		toast(UiTheme.pick("low_health", "Health critical."))
	if low != _was_low:
		_was_low = low
		vignette.material.set_shader_parameter("low", 0.28 if low else 0.0)
		_update_vignette_visible()

## Qi is owned by the vitals team; until it exists (or in a stand-in without it) the qi row hides.
func _update_qi(v: Node, respawned := false) -> void:
	var q: Variant = v.get("qi")
	var known := (q is float or q is int)
	_has_qi = known
	if not known:
		qi_row.visible = false
		_qi_ready = false
		return
	_qi = float(q)
	var mq: Variant = v.get("max_qi")
	_max_qi = maxf(float(mq), 1.0) if (mq is float or mq is int) else 100.0
	qi_row.visible = true
	_apply_qi(_qi, _max_qi, respawned)

func _on_qi(qi: float = 0.0, max_qi: float = 0.0) -> void:
	_has_qi = true
	_qi = qi
	_max_qi = maxf(max_qi, 1.0) if max_qi > 0.0 else maxf(_max_qi, 1.0)
	qi_row.visible = true
	var respawned := _dead_seen and not Game.vitals().dead
	_apply_qi(_qi, _max_qi, respawned)
	if hotbar and _spells != null and is_instance_valid(_spells):
		hotbar.refresh(_spells, _qi, _has_qi)

## Feeds the DamageBar: spends leave a pale jade trail, gains (regen, pills, springs) slide up,
## loads/respawns/new max snap at once. A failed cast emits nothing, so nothing moves.
func _apply_qi(q: float, max_qi: float, respawned := false) -> void:
	var qc := clampf(q, 0.0, max_qi)
	var snap := not _qi_ready or respawned or not is_equal_approx(max_qi, _shown_max_qi)
	qi_bar.set_health(qc, max_qi, snap)
	qi_value.text = str(roundi(q))
	_qi_ready = true
	_shown_max_qi = max_qi

func _snap_qi_now() -> void:
	if qi_bar == null:
		return
	var q: Variant = Game.vitals().get("qi")
	if not (q is float or q is int):
		return
	var mq: Variant = Game.vitals().get("max_qi")
	_has_qi = true
	_qi = float(q)
	_max_qi = maxf(float(mq), 1.0) if (mq is float or mq is int) else 100.0
	qi_row.visible = true
	var qc := clampf(_qi, 0.0, _max_qi)
	qi_bar.set_health(qc, _max_qi, true)
	qi_value.text = str(roundi(_qi))
	_qi_ready = true
	_shown_max_qi = _max_qi

func _refresh_realm() -> void:
	var st := Game.state()
	var info: Variant = null
	if st and st.has_method("realm_info"):
		info = st.call("realm_info")
	if not (info is Dictionary) or (info as Dictionary).is_empty():
		realm_box.visible = false
		_realm_sig = ""
		return
	var d: Dictionary = info
	var rname := str(d.get("name", ""))
	var stage_v: Variant = d.get("stage", 1)
	var stage_s := str(stage_v)
	var prog := clampf(float(d.get("progress", 0.0)), 0.0, 1.0)
	var sig := "%s|%s|%.3f" % [rname, stage_s, prog]
	if sig == _realm_sig:
		return
	_realm_sig = sig
	realm_box.visible = rname != ""
	realm_label.text = rname
	realm_stage.text = ("Stage %d" % roundi(float(stage_v))) if (stage_v is int or stage_v is float) else stage_s
	progress_bar.value = prog

func _find_spells() -> Node:
	var n: Variant = null
	var g: Script = load("res://scripts/game.gd")
	if g.has_method("spells"):
		n = g.call("spells")
	if not (n is Node) or not is_instance_valid(n):
		n = get_tree().root.get_node_or_null("Spells")
	if n is Node and is_instance_valid(n):
		return n as Node
	return null

func _bind_spells(sp: Node) -> void:
	if sp == _spells:
		if sp != null and is_instance_valid(sp):
			hotbar.visible = true
		return
	for sig in _spell_conns:
		var old_cb: Callable = _spell_conns[sig]
		if _spells != null and is_instance_valid(_spells) and _spells.is_connected(sig, old_cb):
			_spells.disconnect(sig, old_cb)
	_spell_conns.clear()
	_spells = sp
	hotbar.visible = sp != null
	if sp == null:
		hotbar.clear()
		return
	for sig in ["slots_changed", "selected_changed"]:
		if sp.has_signal(sig):
			var argc := 0
			for d in sp.get_signal_list():
				if d.name == sig:
					argc = d.args.size()
			var cb: Callable = _on_spells_changed
			if argc > 0:
				cb = cb.unbind(argc)
			sp.connect(sig, cb)
			_spell_conns[sig] = cb
	hotbar.refresh(sp, _qi, _has_qi)

func _on_spells_changed(_a: Variant = null) -> void:
	if _spells != null and is_instance_valid(_spells):
		hotbar.refresh(_spells, _qi, _has_qi)

func _style_health_bar() -> void:
	if health_bar == null:
		return
	health_bar.add_theme_stylebox_override("fill", UiTheme.box(GameOptions.marker_color(UiTheme.HEALTH), Color(0, 0, 0, 0), 0, 0.0, 1))
	health_bar.refresh_options()

func _on_options_changed() -> void:
	_style_health_bar()
	if qi_bar != null:
		qi_bar.refresh_options()

func _on_died() -> void:
	_dead_seen = true

func _snap_health_now() -> void:
	var v := Game.vitals()
	_hurt_pending = false
	_dead_seen = false
	_shown_health = float(v.health)
	health_bar.set_health(_shown_health, 100.0, true)
	values[0].text = str(roundi(_shown_health))

func _on_hurt(amount: float, from: Vector3) -> void:
	var v := Game.vitals()
	if _shown_health < 0.0 or not is_equal_approx(float(v.health), _shown_health):
		_hurt_pending = true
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
		l.modulate = Color.WHITE
		icon.texture = null
	else:
		var v := float(item.get("stats", {}).get(stat, 0))
		l.text = "%s   %s %s" % [item.name, short, str(roundi(v)) if is_equal_approx(v, roundf(v)) else str(v)]
		l.modulate = Color.WHITE
		icon.texture = InventoryUI._swatch(item)

func _build_banner() -> void:
	banner = PanelContainer.new()
	var sb := UiTheme.stroke_style(Color(UiTheme.INK, 0.88), BANNER_PAD.x, BANNER_PAD.y)
	banner.add_theme_stylebox_override("panel", sb)
	banner.anchor_left = 0.5
	banner.anchor_right = 0.5
	banner.anchor_top = 0.17
	banner.anchor_bottom = 0.17
	banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(banner)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	banner.add_child(col)
	var top := UiTheme.label(col, 13, UiTheme.DIM)
	top.text = "ENTERING"
	banner_top = top
	top.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var v := FontVariation.new()
	v.base_font = UiTheme.font()
	v.spacing_glyph = 3
	top.add_theme_font_override("font", v)
	banner_site = UiTheme.label(col, 36, UiTheme.WARM)
	banner_site.add_theme_font_override("font", UiTheme.title_font())
	banner_site.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner_site.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	banner_site.add_theme_constant_override("shadow_outline_size", 6)
	var rule := ColorRect.new()
	rule.color = Color(UiTheme.WARM, 0.6)
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(rule)
	banner.modulate.a = 0.0
	banner.visible = false

## "Entering <site>": fades in, holds, fades out.
func show_banner(site: String) -> void:
	banner_line("ENTERING", site)

## A two-line banner under the compass (small caps line, big warm line).
func banner_line(top: String, main: String) -> void:
	banner_top.text = top.to_upper()
	banner_site.text = main
	var f := banner_site.get_theme_font("font")
	var fs := banner_site.get_theme_font_size("font_size")
	var tw := f.get_string_size(main, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	if tw > BANNER_MAX_W:
		var mh := f.get_multiline_string_size(main, HORIZONTAL_ALIGNMENT_CENTER, BANNER_MAX_W, fs).y
		banner_site.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		banner_site.custom_minimum_size = Vector2(BANNER_MAX_W, 0.0)
		banner_site.size = Vector2(BANNER_MAX_W, 0.0)
		banner_site.update_minimum_size()
		banner_site.custom_minimum_size = Vector2(BANNER_MAX_W, mh)
		banner_site.size = Vector2(BANNER_MAX_W, mh)
	else:
		banner_site.autowrap_mode = TextServer.AUTOWRAP_OFF
		banner_site.custom_minimum_size = Vector2.ZERO
	banner.visible = true
	banner.reset_size()
	banner.offset_left = -banner.size.x * 0.5
	banner.offset_right = banner.size.x * 0.5
	_banner_active = true
	_banner_held = false
	if _banner_tween and _banner_tween.is_valid():
		_banner_tween.kill()
	banner.modulate.a = 0.0
	banner.visible = false
	if _banner_blocked():
		_hold_banner()
	else:
		_show_banner_now()
	compass.queue_redraw()

## Map banners (FastTravel, Discoveries) and the breakthrough label live in files we do not
## own: watch their visibility and hold our banner while one of them is on screen.
func _bind_banner_blockers() -> void:
	var world := get_parent()
	if world == null:
		return
	if _map_data_node == null or not is_instance_valid(_map_data_node):
		_map_data_node = world.get_node_or_null("MapData")
	if _progression_hud == null or not is_instance_valid(_progression_hud):
		for c in world.get_children():
			if c is ProgressionHud:
				_progression_hud = c
				break
	for c in _blocker_controls():
		if c != null and is_instance_valid(c) and not c.visibility_changed.is_connected(_on_blocker_visibility):
			c.visibility_changed.connect(_on_blocker_visibility)

func _blocker_controls() -> Array:
	var out: Array = []
	if _map_data_node != null and is_instance_valid(_map_data_node):
		for key in ["travel", "discoveries"]:
			var owner = _map_data_node.get(key)
			if owner != null and is_instance_valid(owner):
				var b = owner.get("banner")
				if b is Control:
					out.append(b)
	if _progression_hud != null and is_instance_valid(_progression_hud):
		var lbl = _progression_hud.get("breakthrough_label")
		if lbl is Control:
			out.append(lbl)
	return out

func _on_blocker_visibility() -> void:
	if not _banner_active:
		return
	if _banner_held:
		if not _banner_blocked():
			_show_banner_now()
	elif not _banner_held and _banner_blocked():
		_hold_banner()

## True while a map banner is on screen, or the breakthrough label would intersect ours.
func _banner_blocked() -> bool:
	if _map_data_node != null and is_instance_valid(_map_data_node):
		for key in ["travel", "discoveries"]:
			var owner = _map_data_node.get(key)
			if owner != null and is_instance_valid(owner):
				var b = owner.get("banner")
				if b is CanvasItem:
					var ci := b as CanvasItem
					if ci.visible and ci.is_visible_in_tree():
						return true
	if _progression_hud != null and is_instance_valid(_progression_hud):
		var lbl = _progression_hud.get("breakthrough_label")
		if lbl is Control:
			var c := lbl as Control
			if c.visible and c.is_visible_in_tree() and banner.get_global_rect().intersects(c.get_global_rect()):
				return true
	return false

func _hold_banner() -> void:
	if _banner_tween and _banner_tween.is_valid():
		_banner_tween.kill()
	banner.visible = false
	banner.modulate.a = 0.0
	_banner_held = true

func _show_banner_now() -> void:
	_banner_held = false
	banner.visible = true
	if _banner_tween and _banner_tween.is_valid():
		_banner_tween.kill()
	_banner_tween = create_tween()
	_banner_tween.tween_property(banner, "modulate:a", 1.0, 0.5)
	_banner_tween.tween_interval(2.8)
	_banner_tween.tween_property(banner, "modulate:a", 0.0, 0.8)
	_banner_tween.tween_callback(_on_banner_finished)

func _on_banner_finished() -> void:
	banner.visible = false
	banner.modulate.a = 0.0
	_banner_active = false
	_banner_held = false

## Runs only while a banner is showing or held: hides it if a blocker appears, shows a
## held banner once the blockers are gone.
func _update_banner() -> void:
	if not _banner_active:
		return
	if _banner_held:
		if not _banner_blocked():
			_show_banner_now()
	elif banner != null and banner.visible and _banner_blocked():
		_hold_banner()

func _build_tracker() -> void:
	tracker_smear = NinePatchRect.new()
	tracker_smear.texture = smear_texture()
	tracker_smear.patch_margin_left = UiTheme.HUD_STROKE_MARGIN_X
	tracker_smear.patch_margin_right = UiTheme.HUD_STROKE_MARGIN_X
	tracker_smear.patch_margin_top = UiTheme.HUD_STROKE_MARGIN_Y
	tracker_smear.patch_margin_bottom = UiTheme.HUD_STROKE_MARGIN_Y
	tracker_smear.modulate = Color(UiTheme.INK, 0.80)
	tracker_smear.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tracker_smear.anchor_left = 1.0
	tracker_smear.anchor_right = 1.0
	tracker_smear.visible = false
	root.add_child(tracker_smear)
	tracker = VBoxContainer.new()
	tracker.anchor_left = 1.0
	tracker.anchor_right = 1.0
	tracker.offset_left = -384
	tracker.offset_right = -22
	tracker.offset_top = 18
	tracker.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	tracker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tracker.add_theme_constant_override("separation", 4)
	root.add_child(tracker)
	var row_style := StyleBoxEmpty.new()
	row_style.content_margin_left = TRACKER_PAD_X
	row_style.content_margin_right = TRACKER_PAD_X
	row_style.content_margin_top = TRACKER_PAD_Y
	row_style.content_margin_bottom = TRACKER_PAD_Y
	var title_row := PanelContainer.new()
	title_row.add_theme_stylebox_override("panel", row_style)
	title_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tracker.add_child(title_row)
	tracker_title = UiTheme.label(title_row, 14, UiTheme.WARM)
	tracker_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	tracker_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var step_row := PanelContainer.new()
	step_row.add_theme_stylebox_override("panel", row_style)
	step_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tracker.add_child(step_row)
	tracker_step = UiTheme.label(step_row, 13)
	tracker_step.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	tracker_step.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for l in [tracker_title, tracker_step]:
		l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
		l.add_theme_constant_override("shadow_outline_size", 4)
	tracker.visibility_changed.connect(_sync_tracker_smear)
	tracker.item_rect_changed.connect(_sync_tracker_smear)
	tracker.visible = false
	_sync_tracker_smear()

## One soft ink smear behind the whole tracker, overhanging it by at least 10 px per side.
func _sync_tracker_smear() -> void:
	if tracker_smear == null or tracker == null:
		return
	var on := tracker.visible
	tracker_smear.visible = on
	if not on:
		return
	tracker_smear.position = tracker.position - TRACKER_PAD
	tracker_smear.size = tracker.size + TRACKER_PAD * 2.0

## The tracker line (top right): the tracked or latest active job and its current step.
func update_tracker() -> void:
	var id := QuestLog.current()
	tracker.visible = id != ""
	if id == "":
		_sync_tracker_smear()
		return
	tracker_title.text = "◆  " + str(QuestLog.get_def(id).get("title", id))
	tracker_step.text = QuestLog.step_line(id)
	_sync_tracker_smear()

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
	radio.offset_top = -RADIO_BOTTOM
	radio.offset_bottom = -RADIO_BOTTOM
	radio.grow_horizontal = Control.GROW_DIRECTION_BOTH
	radio.grow_vertical = Control.GROW_DIRECTION_BEGIN
	radio.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(radio)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	radio.add_child(row)
	var tag := UiTheme.label(row, 11, UiTheme.WARM)
	tag.text = "BOWL"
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
	if key == "loaded":
		# keep the load/continue confirmation visible over a fresh rescan's elite warning
		_elite_hold = 2.2
		_snap_health_now()
		_snap_qi_now()
	save_note.text = "◆  " + UiTheme.pick_in("save_ui", key, key.capitalize())
	save_note.modulate = Color(1, 0.75, 0.7) if key == "failed" else Color.WHITE
	if _save_tween:
		_save_tween.kill()
	_save_tween = create_tween()
	_save_tween.tween_interval(2.5)
	_save_tween.tween_property(save_note, "modulate:a", 0.0, 0.8)

func _on_elite_near(_enemy: Node3D) -> void:
	var line := UiTheme.pick("elite_warnings", "Elite nearby.")
	if _elite_hold > 0.0 or (toast_label.modulate.a > 0.5 and toast_label.text in ["Loaded", "Continued"]):
		_pending_elite = line
	else:
		toast(line)

## A line in the middle of the screen that fades after two seconds.
func toast(text: String) -> void:
	toast_label.text = text
	toast_label.modulate.a = 1.0
	if _toast_tween:
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(1.6)
	_toast_tween.tween_property(toast_label, "modulate:a", 0.0, 0.4)


## The 6-slot technique hotbar: ink plaques in a row, key number, coloured sigil, name,
## qi cost, selected gold edge, dimmed when qi is short, and a radial cooldown sweep.
## Reads the spells node duck-typed (hotbar_slots(), selected, slots_changed).
class Hotbar extends Control:
	const SLOT := 56.0
	const GAP := 8.0
	const COUNT := 6
	const TOTAL_W := COUNT * SLOT + (COUNT - 1) * GAP
	const NAME_W := 576.0
	const DIM_ALPHA := 0.38
	var draw_cost_text := true
	var slots: Array = []
	var selected := 0
	var selected_name := ""
	var name_label: Label
	var qi := 0.0
	var has_qi := false
	var has_spells := false
	var _sig := ""
	var _slot_bg: StyleBoxTexture
	var _slot_empty: StyleBoxTexture
	var _cost_badge: StyleBoxFlat

	func _init() -> void:
		_slot_bg = UiTheme.slot_style("filled")
		_slot_empty = UiTheme.slot_style("empty")
		# Dark ink dab behind each qi cost so it sits inside the slot clear of the icon.
		_cost_badge = UiTheme.box(Hud.SPELL_COST_BADGE, Color(0, 0, 0, 0), 0, 0.0, 3)

	func clear() -> void:
		slots = []
		selected_name = ""
		_sig = ""
		if name_label:
			name_label.text = ""
			name_label.visible = false
		queue_redraw()

	func slot_rect(i: int) -> Rect2:
		return Rect2(i * (SLOT + GAP), 0.0, SLOT, SLOT)

	## True when the slot has a qi cost the cultivator cannot pay right now.
	func is_dimmed(i: int) -> bool:
		if not has_spells or i < 0 or i >= slots.size():
			return false
		if not slots[i] is Dictionary or (slots[i] as Dictionary).is_empty():
			return false
		var cost := float((slots[i] as Dictionary).get("qi_cost", 0.0))
		return has_qi and cost > 0.0 and qi < cost

	## Remaining cooldown as a 0..1 sweep width (0 = ready).
	func cooldown_fraction(i: int) -> float:
		if i < 0 or i >= slots.size() or not slots[i] is Dictionary:
			return 0.0
		var d: Dictionary = slots[i]
		var cd := float(d.get("cooldown", 0.0))
		if cd <= 0.0:
			return 0.0
		return clampf(float(d.get("cooldown_left", 0.0)) / cd, 0.0, 1.0)

	func refresh(spells_node: Node, qi_v: float, qi_known: bool) -> void:
		var raw: Variant = spells_node.call("hotbar_slots") if spells_node.has_method("hotbar_slots") else null
		var arr: Array = []
		for i in COUNT:
			if raw is Array and i < (raw as Array).size() and raw[i] is Dictionary:
				arr.append(raw[i])
			else:
				arr.append({})
		var sel_v: Variant = spells_node.get("selected")
		var sel_i := int(sel_v) if (sel_v is int or sel_v is float) else 0
		var sig := _signature(arr, sel_i, qi_v, qi_known)
		if sig == _sig:
			return
		_sig = sig
		slots = arr
		selected = sel_i
		qi = qi_v
		has_qi = qi_known
		has_spells = true
		var nm := ""
		if sel_i >= 0 and sel_i < arr.size() and arr[sel_i] is Dictionary:
			nm = str((arr[sel_i] as Dictionary).get("name", ""))
		selected_name = nm
		if name_label:
			name_label.text = nm
			name_label.visible = nm != ""
		queue_redraw()

	func _signature(arr: Array, sel_i: int, qi_v: float, qi_known: bool) -> String:
		var parts := PackedStringArray()
		parts.append("%d:%s:%.1f" % [sel_i, "1" if qi_known else "0", qi_v])
		for i in arr.size():
			var d: Dictionary = arr[i]
			if d.is_empty():
				parts.append("-")
				continue
			var c: Color = d.get("icon_color", UiTheme.DIM) if d.get("icon_color") is Color else UiTheme.DIM
			parts.append("%s|%s|%s|%.2f|%.2f|%.1f" % [
				str(d.get("id", "")), str(d.get("name", "")), c.to_html(false),
				float(d.get("cooldown_left", 0.0)), float(d.get("cooldown", 0.0)),
				float(d.get("qi_cost", 0.0))])
		return ";".join(parts)

	func _hash01(v: float) -> float:
		return fposmod(sin(v * 12.9898) * 43758.5453, 1.0)

	## A thin brushed ring arc: short strokes with uneven width and dry gaps, cheap (only
	## drawn on the selected slot and slots on cooldown).
	func _brushed_ring(c: Vector2, rad: float, a0: float, a1: float, col: Color, width: float, seed: float) -> void:
		if absf(a1 - a0) < 0.01:
			return
		var segs := maxi(6, int(ceil(absf(a1 - a0) / 0.11)))
		var prev := c + Vector2(cos(a0), sin(a0)) * rad
		for k in range(1, segs + 1):
			var ang := lerpf(a0, a1, float(k) / float(segs))
			var p := c + Vector2(cos(ang), sin(ang)) * rad
			var w := width * (0.65 + 0.7 * _hash01(seed + float(k) * 0.73))
			var a := col.a * (0.55 + 0.45 * _hash01(seed + float(k) * 1.37 + 3.1))
			draw_line(prev, p, Color(col.r, col.g, col.b, clampf(a, 0.0, 1.0)), w, true)
			prev = p

	func _draw() -> void:
		var f := UiTheme.font()
		for i in COUNT:
			var r := slot_rect(i)
			var d: Dictionary = {}
			if i < slots.size() and slots[i] is Dictionary:
				d = slots[i]
			if d.is_empty():
				draw_style_box(_slot_empty, r)
				var c := r.get_center()
				var dr := 6.0
				var diamond := PackedVector2Array([c + Vector2(0, -dr), c + Vector2(dr, 0), c + Vector2(0, dr), c + Vector2(-dr, 0), c + Vector2(0, -dr)])
				draw_polyline(diamond, Color(UiTheme.DIM, 0.32), 1.0, true)
				draw_string(f, r.position + Vector2(5, 13), str(i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(UiTheme.DIM, 0.7))
				if i == selected and has_spells:
					_draw_selected_ring(r.get_center())
				continue
			var cost := float(d.get("qi_cost", 0.0))
			var dim := has_qi and cost > 0.0 and qi < cost
			var a := DIM_ALPHA if dim else 1.0
			draw_style_box(_slot_bg, r)
			var ic: Variant = d.get("icon_color")
			var col: Color = ic if ic is Color else UiTheme.JADE
			draw_string(f, r.position + Vector2(5, 13), str(i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(UiTheme.DIM, a))
			var ir := Rect2(r.position + Vector2(12.0, 9.0), Vector2(32, 32))
			draw_rect(ir.grow(1.0), Color(0.02, 0.03, 0.03, 0.75 * a))
			var spell_icon := ItemArt.spell_icon(str(d.get("id", "")))
			if spell_icon != null:
				draw_texture_rect(spell_icon, ir, false, Color(1, 1, 1, a))
			else:
				draw_rect(ir, Color(col.darkened(0.2), 0.92 * a))
				draw_rect(ir.grow(-5.0), Color(col.lightened(0.28), 0.95 * a))
			if cost > 0.0:
				draw_style_box(_cost_badge, Rect2(r.position + Vector2(Hud.SPELL_COST_X - 2.0, Hud.SPELL_COST_BASELINE - Hud.SPELL_COST_FONT - 1.0), Vector2(Hud.SPELL_COST_W + 4.0, Hud.SPELL_COST_FONT + 4.0)))
			if cost > 0.0 and draw_cost_text:
				var cc := Color(1.0, 0.62, 0.48) if dim else Hud.SPELL_COST_COLOR
				_draw_outlined(f, r.position + Vector2(Hud.SPELL_COST_X, Hud.SPELL_COST_BASELINE), str(roundi(cost)), HORIZONTAL_ALIGNMENT_RIGHT, Hud.SPELL_COST_W, Hud.SPELL_COST_FONT, cc)
			if i == selected:
				_draw_selected_ring(r.get_center())
			var cd := float(d.get("cooldown", 0.0))
			var left := float(d.get("cooldown_left", 0.0))
			if cd > 0.0 and left > 0.0:
				var frac := clampf(left / cd, 0.0, 1.0)
				var c := r.get_center()
				var rad := SLOT * 0.5 - 4.5
				_draw_cooldown_ring(c, rad, frac)
				var txt := ("%.1f" % left) if left < 10.0 else str(ceili(left))
				var tp := Vector2(r.position.x, r.position.y + SLOT * 0.5 + 5.0)
				_draw_outlined(f, tp, txt, HORIZONTAL_ALIGNMENT_CENTER, SLOT, Hud.SPELL_COOLDOWN_FONT, Hud.SPELL_COOLDOWN_COLOR)

	## Text with a soft dark ink outline (the cooldown number and the qi cost share it)
	## so it stays readable inside a slot over bright ground.
	func _draw_outlined(f: Font, pos: Vector2, txt: String, align: HorizontalAlignment, width: float, fs: int, color: Color) -> void:
		for off in Hud.SPELL_OUTLINE_OFFSETS:
			draw_string(f, pos + off, txt, align, width, fs, Hud.SPELL_OUTLINE_SHADE)
		draw_string(f, pos, txt, align, width, fs, color)

	## A thin brushed ring around the selected slot, not a heavy filled disc.
	func _draw_selected_ring(c: Vector2) -> void:
		var rad := SLOT * 0.5 - 1.5
		_brushed_ring(c, rad, -PI, PI, Color(0.02, 0.03, 0.03, 0.5), 3.2, 2.0)
		_brushed_ring(c, rad, -PI, PI, Color(UiTheme.WARM, 0.95), 1.9, 9.0)

	## Cooldown sweep: a faint thin ink track plus a brushed warm arc for the time left,
	## so the number stays readable instead of a heavy filled disc.
	func _draw_cooldown_ring(c: Vector2, rad: float, frac: float) -> void:
		_brushed_ring(c, rad, -PI * 0.5, -PI * 0.5 + TAU, Color(0.02, 0.03, 0.03, 0.5), 2.2, 4.0)
		_brushed_ring(c, rad, -PI * 0.5, -PI * 0.5 + TAU * frac, Color(1.0, 0.86, 0.55, 0.95), 2.6, 17.0)

	func _fit(f: Font, text: String, width: float, fs: int) -> String:
		if text == "" or f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= width:
			return text
		var s := text
		while s.length() > 1 and f.get_string_size(s + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > width:
			s = s.left(s.length() - 1)
		return s + "…"
## The compass strip: N, E, S, W and the points between, sliding with the camera heading.
## Redrawn only when the heading changes.
class Compass extends Control:
	const SPAN := PI * 0.75   # the strip shows 135 degrees
	const POINTS := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	## Faint ink for the soft smear behind the strip (no opaque slab).
	const BG := Color(0.045, 0.060, 0.055, 0.52)
	var heading := 0.0
	var marks: Array = []   # Landmarks.Mark, kept up to date by Landmarks (same array)
	var _sig := 0.0
	var _smear: Texture2D
	var _smear_box: StyleBoxTexture
	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		clip_contents = true
		_smear = Hud.smear_texture()
		_smear_box = StyleBoxTexture.new()
		_smear_box.texture = _smear
		_smear_box.modulate_color = BG
		_smear_box.texture_margin_left = UiTheme.HUD_STROKE_MARGIN_X
		_smear_box.texture_margin_right = UiTheme.HUD_STROKE_MARGIN_X
		_smear_box.texture_margin_top = UiTheme.HUD_STROKE_MARGIN_Y
		_smear_box.texture_margin_bottom = UiTheme.HUD_STROKE_MARGIN_Y
	## X on the strip of a bearing (radians, clockwise from north); centre is ahead.
	func mark_x(bearing: float) -> float:
		return size.x * 0.5 + angle_difference(heading, bearing) / SPAN * size.x
	func set_heading(h: float) -> void:
		# also redraw when the marks' bearings move (the player walked): a cheap checksum
		var sig := 0.0
		for m in marks:
			sig += m.bearing
		var moved := absf(angle_difference(h, heading)) > 0.002
		heading = h
		if moved or absf(sig - _sig) > 0.002:
			_sig = sig
			queue_redraw()
	func _draw() -> void:
		var w := size.x
		var mid := w * 0.5
		var f := UiTheme.font()
		var row := 22.0   # cardinal points above, landmarks below
		draw_style_box(_smear_box, Rect2(Vector2(0.0, -8.0), Vector2(w, size.y + 16.0)))
		draw_line(Vector2(0, size.y - 0.5), Vector2(w, size.y - 0.5), Color(UiTheme.WARM, 0.65), 1.0)
		# landmarks: every diamond, but a name only where it does not run into another;
		# sites first, then the marks nearest the middle (where the player looks)
		var order: Array = []
		for m in marks:
			var mx := mark_x(m.bearing)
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
			var x := mark_x(a)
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
