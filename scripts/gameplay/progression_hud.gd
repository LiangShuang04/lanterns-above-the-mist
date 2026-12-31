class_name ProgressionHud
extends CanvasLayer
## The cultivation block just above the vitals panel (layer 5): the current realm and
## stage ("Mist Gatherer · Stage 2"), the stage-progress bar, a merged "+N" near the bar
## on cultivation gains, a pulsing "+N insight point [K]" tag while insight points are
## unspent, world-space "+N CULTIVATION" popups over kills, a breakthrough hint
## ("Hold <key> to meditate", key read live from InputMap) shown once when a realm gate is ready, and the realm-up banner.
## Driven by the Progression autoload's signals; _process only runs the tag's slow pulse.

## Every player-facing string the HUD draws lives here; realm and insight names come from
## data/progression.json via the Progression autoload.
const FILL := Color("#7fd4ff")          # the cultivation bar / +N colour
const TOASTED := ["last_light", "clot", "overvolt"]   # insight ids whose firing is worth a toast
const MAX_POPUPS := 6
const BLOCK_WIDTH := 380.0
const BLOCK_HEIGHT := 64.0
const COMPACT_WIDTH := 240.0
const COMPACT_HEIGHT := 60.0
const GAP_ABOVE_VITALS := 8.0
const DEFAULT_BOTTOM_OFFSET := -135.0
const TIER_LABEL := "Stage %d"          # fallback when realm_info is unavailable
const POPUP_TEXT := "+%d CULTIVATION"   # world-space popup over a kill
const PLUS_TEXT := "+%d"                # the merged near-bar gain
const TAG_TEXT := "+%d insight point%s [K]"   # unspent-points tag
const TAG_PLURAL := "s"
const BANNER_TOP := "%s · %s"           # realm-up banner, small line (realm name, stage name)
const BANNER_TOP_TIER := "STAGE %d"
const BANNER_MAIN := "Insight point ready — press K"   # realm-up banner, big line
const MEDITATE_TOP := "BREAKTHROUGH READY"
const MEDITATE_HINT := "Hold %s to meditate"
const BREAKTHROUGH_SHOW := 5.5

var prog: Node
var root: UiRoot
var block: PanelContainer
var tier_label: Label
var bar: ProgressBar
var plus_label: Label
var points_tag: Label
var breakthrough_label: Label
var popups: Array[SignalPopup] = []
var _hud: CanvasLayer
var _bar_tween: Tween
var _flash_tween: Tween
var _plus_tween: Tween
var _breakthrough_tween: Tween
var _plus_active := false
var _plus_amount := 0
var _pulse_t := 0.0
var _meditate_hint_shown := false
var _compact := false
var _hidden_by_cinema := false
var _hidden_by_screen := false

func _ready() -> void:
	layer = 5
	_hidden_by_cinema = Gameplay.cinematic_active(self)
	if _hidden_by_cinema:
		visible = false
	prog = get_node_or_null("/root/Progression")
	root = UiRoot.on(self)
	_build_block()
	_build_breakthrough_label()
	if prog == null:
		hide()
		return
	if prog.has_signal("xp_gained"):
		prog.connect("xp_gained", _on_xp_gained)
	if prog.has_signal("tier_up"):
		prog.connect("tier_up", _on_tier_up)
	if prog.has_signal("traces_changed"):
		prog.connect("traces_changed", _on_traces_changed)
	if prog.has_signal("trace_fired"):
		prog.connect("trace_fired", _on_trace_fired)
	if prog.has_signal("realm_changed"):
		prog.connect("realm_changed", _on_realm_changed)
	_refresh()
	call_deferred("_sync_hud")

func _process(delta: float) -> void:
	var cine := Gameplay.cinematic_active(self)
	if cine:
		if visible:
			visible = false
			_hidden_by_cinema = true
	elif _hidden_by_cinema:
		visible = true
		_hidden_by_cinema = false
	var screen := ScreenBackdrop.is_open_for(self)
	if screen != _hidden_by_screen:
		_hidden_by_screen = screen
		_update_block_visible()
	if prog == null or not points_tag.visible:
		return
	_pulse_t += delta
	points_tag.modulate.a = 0.8 + 0.2 * sin(_pulse_t * 2.0)

## The block sits just above the vitals panel (it is re-anchored from the real HUD's
## vitals panel when the HUD is present), clear of the compass, toast line and radio.
func _build_block() -> void:
	block = PanelContainer.new()
	block.add_theme_stylebox_override("panel", UiTheme.box(Color(0.09, 0.08, 0.07, 0.62), Color(0.45, 0.38, 0.30, 0.55), 1, 8.0))
	block.anchor_left = 0.0
	block.anchor_right = 0.0
	block.anchor_top = 1.0
	block.anchor_bottom = 1.0
	block.offset_left = 20.0
	block.offset_right = 20.0 + BLOCK_WIDTH
	block.offset_bottom = DEFAULT_BOTTOM_OFFSET
	block.offset_top = DEFAULT_BOTTOM_OFFSET - BLOCK_HEIGHT
	block.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(block)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	block.add_child(col)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(top)
	tier_label = UiTheme.label(top, 15, UiTheme.WARM)
	tier_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tier_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	tier_label.clip_text = false
	points_tag = UiTheme.label(top, 12, UiTheme.WARM)
	points_tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	points_tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	points_tag.visible = false
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(row)
	bar = UiTheme.bar(row, FILL, Vector2(150, 8))
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	plus_label = UiTheme.label(row, 13, FILL)
	plus_label.custom_minimum_size.x = 44
	plus_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	plus_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	plus_label.visible = false

func _on_xp_gained(amount: int, _source: String, at: Vector3) -> void:
	_plus_merge(amount)
	_set_bar(clampf(float(prog.tier_progress()) * 100.0, 0.0, 100.0), true)
	if at.is_finite():
		_spawn_popup(at, amount)
	_maybe_meditate_hint()

## Quick gains merge into the one "+N" label, counting up, instead of stacking; the fade
## restarts from full alpha, so a burst stays visible while it counts.
func _plus_merge(amount: int) -> void:
	if not _plus_active:
		_plus_amount = 0
		plus_label.modulate.a = 1.0
	_plus_amount += amount
	plus_label.text = PLUS_TEXT % _plus_amount
	plus_label.visible = true
	_plus_active = true
	_update_block_visible()
	if _plus_tween and _plus_tween.is_valid():
		_plus_tween.kill()
	_plus_tween = create_tween()
	_plus_tween.tween_interval(0.35)
	_plus_tween.tween_property(plus_label, "modulate:a", 0.0, 0.55)
	_plus_tween.tween_callback(_plus_done)

func _plus_done() -> void:
	_plus_active = false
	plus_label.visible = false
	_update_block_visible()

func _set_bar(v: float, tweened: bool) -> void:
	if _bar_tween and _bar_tween.is_valid():
		_bar_tween.kill()
	if tweened:
		_bar_tween = create_tween()
		_bar_tween.tween_property(bar, "value", v, 0.35)
	else:
		bar.value = v

## At most MAX_POPUPS alive: the oldest is expired when a new one arrives.
func _spawn_popup(at: Vector3, amount: int) -> void:
	popups = popups.filter(func(p): return is_instance_valid(p))
	while popups.size() >= MAX_POPUPS:
		var old: SignalPopup = popups.pop_front()
		if is_instance_valid(old):
			old.expire()
	var p := SignalPopup.new()
	p.popup_text = POPUP_TEXT % amount
	p.popup_at = at + Vector3.UP * 1.8
	var host := get_parent() as Node3D
	if host:
		host.add_child(p)
	else:
		add_child(p)
	popups.append(p)

func _on_tier_up(_tier: int, _points: int) -> void:
	_refresh()
	var hud := get_tree().get_first_node_in_group("hud")
	if hud and hud.has_method("banner_line"):
		hud.banner_line(_banner_top(), BANNER_MAIN)
	var fill := bar.get_theme_stylebox("fill") as StyleBoxFlat
	if fill:
		fill.bg_color = Color.WHITE
		if _flash_tween and _flash_tween.is_valid():
			_flash_tween.kill()
		_flash_tween = create_tween()
		_flash_tween.tween_property(fill, "bg_color", FILL, 0.4)
	Game.sfx("ui_open")
	_maybe_meditate_hint()

func _stage_label(info: Dictionary) -> String:
	var stage_nm := str(info.get("stage_name", ""))
	return stage_nm if stage_nm != "" else "Stage %d" % int(info.get("stage", 1))

func _banner_top() -> String:
	if prog and prog.has_method("realm_info"):
		var info: Variant = prog.call("realm_info")
		if info is Dictionary and str((info as Dictionary).get("name", "")) != "":
			var d: Dictionary = info
			return BANNER_TOP % [str(d.get("name", "")), _stage_label(d)]
	return BANNER_TOP_TIER % int(prog.tier)

func _realm_text() -> String:
	if prog and prog.has_method("realm_info"):
		var info: Variant = prog.call("realm_info")
		if info is Dictionary and str((info as Dictionary).get("name", "")) != "":
			var d: Dictionary = info
			return "%s · %s" % [str(d.get("name", "")), _stage_label(d)]
	return TIER_LABEL % int(prog.tier)

## The story's breakthrough passage shown under the top bar after a realm advance.
func _build_breakthrough_label() -> void:
	breakthrough_label = UiTheme.label(root, 15, UiTheme.WARM)
	breakthrough_label.anchor_left = 0.5
	breakthrough_label.anchor_right = 0.5
	breakthrough_label.anchor_top = 0.30
	breakthrough_label.anchor_bottom = 0.30
	breakthrough_label.offset_left = -330.0
	breakthrough_label.offset_right = 330.0
	breakthrough_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	breakthrough_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	breakthrough_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	breakthrough_label.add_theme_constant_override("shadow_outline_size", 5)
	breakthrough_label.visible = false
	breakthrough_label.modulate.a = 0.0

func show_breakthrough(text: String) -> void:
	if breakthrough_label == null or text == "":
		return
	breakthrough_label.text = text
	breakthrough_label.visible = true
	breakthrough_label.reset_size()
	breakthrough_label.offset_left = -330.0
	breakthrough_label.offset_right = 330.0
	if _breakthrough_tween and _breakthrough_tween.is_valid():
		_breakthrough_tween.kill()
	_breakthrough_tween = create_tween()
	_breakthrough_tween.tween_property(breakthrough_label, "modulate:a", 1.0, 0.5)
	_breakthrough_tween.tween_interval(BREAKTHROUGH_SHOW)
	_breakthrough_tween.tween_property(breakthrough_label, "modulate:a", 0.0, 1.2)
	_breakthrough_tween.tween_callback(breakthrough_label.hide)

func _on_realm_changed(info: Dictionary) -> void:
	_refresh()
	_maybe_meditate_hint()
	show_breakthrough(str(info.get("breakthrough", "")))

func _on_traces_changed() -> void:
	_refresh()
	_maybe_meditate_hint()

func _on_trace_fired(id: String, _at: Vector3) -> void:
	if not TOASTED.has(id):
		return
	var hud := get_tree().get_first_node_in_group("hud")
	if hud and hud.has_method("toast"):
		hud.toast(str(prog.trace(id).get("name", id)))

func _refresh() -> void:
	if prog == null:
		return
	_sync_hud()
	tier_label.text = _realm_text()
	_set_bar(clampf(float(prog.tier_progress()) * 100.0, 0.0, 100.0), false)
	var pts := int(prog.points)
	points_tag.visible = pts > 0
	points_tag.text = TAG_TEXT % [pts, TAG_PLURAL if pts > 1 else ""]
	_apply_mode()

## The breakthrough hint, reading the current meditate binding from InputMap.
static func meditate_hint() -> String:
	var key_name := "?"
	if InputMap.has_action("meditate"):
		for e in InputMap.action_get_events("meditate"):
			if e is InputEventKey:
				var k := e as InputEventKey
				var code := int(k.physical_keycode) if k.physical_keycode != 0 else int(k.keycode)
				var s := OS.get_keycode_string(code)
				if s != "":
					key_name = s
				break
	return MEDITATE_HINT % key_name

## Shows the meditate breakthrough hint once when the gate is ready.
func _maybe_meditate_hint() -> void:
	if _meditate_hint_shown or prog == null or not prog.has_method("ready_to_break"):
		return
	if not bool(prog.call("ready_to_break")):
		return
	if not is_inside_tree():
		return
	var hud := get_tree().get_first_node_in_group("hud")
	if hud == null:
		return
	_meditate_hint_shown = true
	var hint := meditate_hint()
	if hud.has_method("banner_line"):
		hud.banner_line(MEDITATE_TOP, hint)
	if hud.has_method("toast"):
		hud.toast(hint)

## The block stays visible while screens are open, but follows the HUD's own visibility.
func _sync_hud() -> void:
	if not is_inside_tree():
		return
	var hud := get_tree().get_first_node_in_group("hud") as CanvasLayer
	if hud == null:
		return
	if not is_instance_valid(_hud) or _hud != hud:
		_hud = hud
		if not hud.visibility_changed.is_connected(_on_hud_visible):
			hud.visibility_changed.connect(_on_hud_visible)
		call_deferred("_place_above_vitals", hud)
		var hud_root := hud.get("root") as Control
		if hud_root and not hud_root.resized.is_connected(_place_above_vitals.bind(hud)):
			hud_root.resized.connect(_place_above_vitals.bind(hud))
		_maybe_meditate_hint()
	# The release HUD owns realm, stage and the realm progress bar bottom left; when it is
	# there our panel only keeps what it does not show (insight-point tag, +N gain).
	_compact = _hud_owns_realm(hud)
	_apply_mode()

func _hud_owns_realm(hud: Node) -> bool:
	if hud == null or not is_instance_valid(hud):
		return false
	var box_v: Variant = hud.get("realm_box")
	return box_v != null and box_v is CanvasItem

func _block_height() -> float:
	return COMPACT_HEIGHT if _compact else BLOCK_HEIGHT

func _apply_mode() -> void:
	if block == null or tier_label == null or bar == null:
		return
	if tier_label.visible == _compact:
		tier_label.visible = not _compact
	if bar.visible == _compact:
		bar.visible = not _compact
	block.offset_left = 20.0
	block.offset_right = block.offset_left + (COMPACT_WIDTH if _compact else BLOCK_WIDTH)
	var h := maxf(_block_height(), block.get_combined_minimum_size().y)
	block.offset_top = block.offset_bottom - h
	_update_block_visible()

func _update_block_visible() -> void:
	if block == null:
		return
	var hud_visible := true
	if _hud != null and is_instance_valid(_hud):
		hud_visible = _hud.visible
	var has_content := true
	if _compact:
		has_content = (points_tag != null and points_tag.visible) or (plus_label != null and plus_label.visible)
	block.visible = hud_visible and has_content and not _hidden_by_screen and not Gameplay.cinematic_active(self)

## Puts the block just above the HUD's vitals panel so it never squeezes the bottom edge.
func _place_above_vitals(hud: Node) -> void:
	if hud == null or not is_instance_valid(hud) or root == null or not is_instance_valid(root):
		return
	var anchor := hud.get("health_bar") as Control
	if anchor == null or not is_instance_valid(anchor):
		return
	var panel: Control = null
	var n: Node = anchor
	while n != null:
		if not is_instance_valid(n):
			return
		if n is PanelContainer:
			panel = n as Control
			break
		n = n.get_parent()
	if panel == null:
		return
	var stack := panel.get_parent() as Control
	if stack != null and stack is VBoxContainer and not stack.resized.is_connected(_place_above_vitals.bind(hud)):
		stack.resized.connect(_place_above_vitals.bind(hud))
	if panel.get_global_rect().size.y < 5.0:
		await get_tree().process_frame
		if not is_instance_valid(panel) or not is_instance_valid(root):
			return
	var s := root.scale.y if root.scale.y > 0.001 else 1.0
	var top_node: Control = stack if stack != null and stack is VBoxContainer else panel
	var top_design := top_node.get_global_rect().position.y / s
	if top_design < 10.0:
		return
	var bottom := -(root.size.y - top_design) - GAP_ABOVE_VITALS
	var h := maxf(_block_height(), block.get_combined_minimum_size().y)
	if absf(bottom - block.offset_bottom) > 0.5 or absf(block.offset_bottom - block.offset_top - h) > 0.5:
		block.offset_bottom = bottom
		block.offset_top = bottom - h

func _on_hud_visible() -> void:
	_update_block_visible()
