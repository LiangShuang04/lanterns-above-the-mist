class_name ProgressionHud
extends CanvasLayer
## The Signal block under the vitals panel (layer 5): the current Lattice Tier, the thin
## tier-progress bar, a merged "+N" that rises from the bar on gains, a pulsing
## "+N TRACE [K]" tag while trace points are unspent, and the world-space "+N SIGNAL"
## popups over kills. Driven entirely by the Progression autoload's signals; _process only
## runs the tag's slow alpha pulse, so there are no per-frame allocations.

## Re-skin point: every player-facing string the HUD draws lives here (and in trace_screen.gd),
## so a theme pass edits data + these constants in one place. Circuit/trace names, colours and
## blurbs come from data/progression.json via the Progression autoload, not from code.
const FILL := Color("#7fd4ff")          # the Signal bar / +N colour (Arc cyan)
const TOASTED := ["last_light", "clot", "overvolt"]   # trace ids whose firing is worth a toast
const MAX_POPUPS := 6
const TIER_POS := Vector2(0, 1)
const BAR_POS := Vector2(68, 6)
const PLUS_POS := Vector2(222, 2)
const TAG_POS := Vector2(270, 2)
const TIER_LABEL := "TIER %d"           # the small block label
const POPUP_TEXT := "+%d SIGNAL"        # world-space popup over a kill
const PLUS_TEXT := "+%d"                # the merged near-bar gain
const TAG_TEXT := "+%d TRACE%s [K]"     # unspent-points tag
const TAG_PLURAL := "S"
const BANNER_TOP := "LATTICE TIER %d"   # tier_up banner, small line
const BANNER_MAIN := "Trace point ready — press K"   # tier_up banner, big line

var prog: Node
var root: UiRoot
var block: Control
var tier_label: Label
var bar: ProgressBar
var plus_label: Label
var points_tag: Label
var popups: Array[SignalPopup] = []
var _hud: CanvasLayer
var _bar_tween: Tween
var _flash_tween: Tween
var _plus_tween: Tween
var _plus_active := false
var _plus_amount := 0
var _pulse_t := 0.0

func _ready() -> void:
	layer = 5
	prog = get_node_or_null("/root/Progression")
	root = UiRoot.on(self)
	_build_block()
	if prog == null:
		hide()
		return
	if prog.has_signal("xp_gained"):
		prog.connect("xp_gained", _on_xp_gained)
	if prog.has_signal("tier_up"):
		prog.connect("tier_up", _on_tier_up)
	if prog.has_signal("traces_changed"):
		prog.connect("traces_changed", _refresh)
	if prog.has_signal("trace_fired"):
		prog.connect("trace_fired", _on_trace_fired)
	_refresh()

func _process(delta: float) -> void:
	if prog == null or not points_tag.visible:
		return
	_pulse_t += delta
	points_tag.modulate.a = 0.8 + 0.2 * sin(_pulse_t * 2.0)

## The block sits in the strip under the vitals panel (its bottom edge is 20 px above the
## screen bottom), clear of the compass, the toast line, the tracker and the radio.
func _build_block() -> void:
	block = Control.new()
	block.anchor_left = 0.0
	block.anchor_right = 0.0
	block.anchor_top = 1.0
	block.anchor_bottom = 1.0
	block.offset_left = 20.0
	block.offset_right = 410.0
	block.offset_top = -19.0
	block.offset_bottom = -1.0
	block.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(block)
	tier_label = UiTheme.label(block, 13, UiTheme.WARM)
	tier_label.position = TIER_POS
	tier_label.size = Vector2(64, 18)
	tier_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bar = UiTheme.bar(block, FILL, Vector2(150, 6))
	bar.position = BAR_POS
	bar.size = Vector2(150, 6)
	plus_label = UiTheme.label(block, 13, FILL)
	plus_label.position = PLUS_POS
	plus_label.size = Vector2(44, 18)
	plus_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	plus_label.visible = false
	points_tag = UiTheme.label(block, 12, UiTheme.DIM)
	points_tag.position = TAG_POS
	points_tag.size = Vector2(116, 17)
	points_tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	points_tag.visible = false

func _on_xp_gained(amount: int, _source: String, at: Vector3) -> void:
	_plus_merge(amount)
	_set_bar(clampf(float(prog.tier_progress()) * 100.0, 0.0, 100.0), true)
	if at.is_finite():
		_spawn_popup(at, amount)

## Quick gains merge into the one "+N" label, counting up, instead of stacking; the rise
## and fade restart from wherever the label is, so a burst stays visible while it counts.
func _plus_merge(amount: int) -> void:
	if not _plus_active:
		_plus_amount = 0
		plus_label.position = PLUS_POS
		plus_label.modulate.a = 1.0
	_plus_amount += amount
	plus_label.text = PLUS_TEXT % _plus_amount
	plus_label.visible = true
	_plus_active = true
	if _plus_tween and _plus_tween.is_valid():
		_plus_tween.kill()
	_plus_tween = create_tween().set_parallel(true)
	_plus_tween.tween_property(plus_label, "position:y", PLUS_POS.y - 12.0, 0.9)
	_plus_tween.tween_property(plus_label, "modulate:a", 0.0, 0.9)
	_plus_tween.chain().tween_callback(_plus_done)

func _plus_done() -> void:
	_plus_active = false
	plus_label.visible = false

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
		hud.banner_line(BANNER_TOP % int(prog.tier), BANNER_MAIN)
	var fill := bar.get_theme_stylebox("fill") as StyleBoxFlat
	if fill:
		fill.bg_color = Color.WHITE
		if _flash_tween and _flash_tween.is_valid():
			_flash_tween.kill()
		_flash_tween = create_tween()
		_flash_tween.tween_property(fill, "bg_color", FILL, 0.4)
	Game.sfx("ui_open")

func _on_trace_fired(id: String, _at: Vector3) -> void:
	if not TOASTED.has(id):
		return
	var hud := get_tree().get_first_node_in_group("hud")
	if hud and hud.has_method("toast"):
		hud.toast(str(prog.trace(id).get("name", id)))

func _refresh() -> void:
	if prog == null:
		return
	tier_label.text = TIER_LABEL % int(prog.tier)
	_set_bar(clampf(float(prog.tier_progress()) * 100.0, 0.0, 100.0), false)
	var pts := int(prog.points)
	points_tag.visible = pts > 0
	points_tag.text = TAG_TEXT % [pts, TAG_PLURAL if pts > 1 else ""]
	_sync_hud()

## The block stays visible while screens are open, but follows the HUD's own visibility.
func _sync_hud() -> void:
	var hud := get_tree().get_first_node_in_group("hud") as CanvasLayer
	if hud == null:
		return
	if _hud != hud:
		_hud = hud
		if not hud.visibility_changed.is_connected(_on_hud_visible):
			hud.visibility_changed.connect(_on_hud_visible)
	block.visible = hud.visible

func _on_hud_visible() -> void:
	if _hud:
		block.visible = _hud.visible