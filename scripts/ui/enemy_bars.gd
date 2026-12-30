class_name EnemyBars
extends Control
## Health bars and bark text over every node in group "enemy" (duck-typed: `health`,
## `max_health`, signal `barked(enemy, text)` when present). A bar shows when the enemy is
## hurt or close, and hides when it is behind the camera, off-screen, far away or dead.
## Rescans the group four times a second; widgets are pooled; following the enemies each
## frame is projection and float compares only.

const RANGE := 35.0
const CLOSE := 14.0
const HEIGHT := 2.15   # above the enemy's origin; an enemy may set `bar_height`
const BARK_TIME := 3.0
const RESCAN := 0.25
const ELITE_WARN := 30.0

## An elite (duck-typed `elite` / `is_elite` true) came within ELITE_WARN m: once per enemy.
signal elite_near(enemy: Node3D)

var _warned := {}

var enemies: Array[Node3D] = []
var widgets: Array[Tag] = []
var _pool: Array[Tag] = []
var _rescan_t := 0.0

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _ready() -> void:
	var opts := GameOptions.instance()
	if opts != null and not opts.options_changed.is_connected(_on_options_changed):
		opts.options_changed.connect(_on_options_changed)

## Accessibility options changed: re-size every bark and re-colour elite bars.
func _on_options_changed() -> void:
	for w in widgets:
		w.apply_options()
	for w in _pool:
		w.apply_options()

func _process(delta: float) -> void:
	_rescan_t -= delta
	if _rescan_t <= 0.0:
		_rescan_t = RESCAN
		rescan()
	var cam := get_viewport().get_camera_3d()
	var vp := get_viewport().get_visible_rect().size
	var s := get_global_transform().get_scale().x
	var i := enemies.size() - 1
	while i >= 0:
		var e := enemies[i]
		var w := widgets[i]
		if not is_instance_valid(e) or not e.is_inside_tree():
			_release(i)
		else:
			w.follow(e, cam, vp, s, delta)
		i -= 1

## Picks up enemies that joined the group and lets go of those that left it.
func rescan() -> void:
	for n in get_tree().get_nodes_in_group("enemy"):
		var e := n as Node3D
		if e and not enemies.has(e):
			var w: Tag = _pool.pop_back() if not _pool.is_empty() else _new_tag()
			w.attach(e)
			enemies.append(e)
			widgets.append(w)
	for i in range(enemies.size() - 1, -1, -1):
		if is_instance_valid(enemies[i]) and not enemies[i].is_in_group("enemy"):
			_release(i)
	var cam := get_viewport().get_camera_3d()
	for e in enemies:
		if is_instance_valid(e) and is_elite(e) and not _warned.has(e.get_instance_id()) and cam and cam.global_position.distance_to(e.global_position) < ELITE_WARN and float(e.get("health") if e.get("health") != null else 1.0) > 0.0:
			_warned[e.get_instance_id()] = true
			elite_near.emit(e)

static func is_elite(e: Node) -> bool:
	# enemies carry elite as their affix Dictionary ({} = not elite); fakes may use a bool
	var v: Variant = e.get("elite")
	if v == null:
		v = e.get("is_elite")
	if v is Dictionary:
		return not (v as Dictionary).is_empty()
	return v is bool and v

func _new_tag() -> Tag:
	var w := Tag.new()
	add_child(w)
	w.apply_options()
	return w

func _release(i: int) -> void:
	widgets[i].detach()
	_pool.append(widgets[i])
	enemies.remove_at(i)
	widgets.remove_at(i)

## The widget for one enemy: a thin bar and a bark line above it.
class Tag extends Control:
	var bar: ProgressBar
	var bark: Label
	var enemy: Node3D
	var bark_t := 0.0
	var _ratio := -1.0
	var _bark_cb: Callable

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size = Vector2(70, 8)
		bar = UiTheme.bar(self, UiTheme.HEALTH, Vector2(70, 7))
		bar.max_value = 1.0
		bar.position = Vector2(-35, 0)
		bar.size = Vector2(70, 7)
		bar.add_theme_stylebox_override("background", UiTheme.box(Color(UiTheme.INK, 0.72), Color(UiTheme.BORDER, 0.5), 1, 0.0, 1))
		bark = UiTheme.label(self, GameOptions.bark_text_size())
		bark.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		bark.add_theme_color_override("font_color", Color(0.95, 0.91, 0.80))
		bark.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.95))
		bark.add_theme_constant_override("shadow_outline_size", 4)
		bark.visible = false
		visible = false
		_bark_cb = _on_bark
		apply_bark_size()

	## Bark text follows the accessibility text size (GameOptions.bark_text_size()).
	func apply_bark_size() -> void:
		var fs := GameOptions.bark_text_size()
		bark.add_theme_font_size_override("font_size", fs)
		bark.position = Vector2(-200, -4.0 - fs * 1.6)
		bark.size = Vector2(400, fs * 1.6)

	## Options changed while the widget lives: size and (elite) bar colour.
	func apply_options() -> void:
		apply_bark_size()
		if is_instance_valid(enemy):
			style_bar()

	func style_bar() -> void:
		var base := UiTheme.WARM if EnemyBars.is_elite(enemy) else UiTheme.HEALTH
		bar.add_theme_stylebox_override("fill", UiTheme.box(GameOptions.marker_color(base), Color(0, 0, 0, 0), 0, 0.0, 1))

	func attach(e: Node3D) -> void:
		enemy = e
		style_bar()
		apply_bark_size()
		_ratio = -1.0
		bark_t = 0.0
		bark.visible = false
		if e.has_signal("barked"):
			e.connect("barked", _bark_cb)

	func detach() -> void:
		if is_instance_valid(enemy) and enemy.has_signal("barked") and enemy.is_connected("barked", _bark_cb):
			enemy.disconnect("barked", _bark_cb)
		enemy = null
		visible = false

	func _on_bark(_e, text: String) -> void:
		bark.text = text
		bark.visible = true
		bark_t = EnemyBars.BARK_TIME

	func follow(e: Node3D, cam: Camera3D, vp: Vector2, s: float, delta: float) -> void:
		if bark_t > 0.0:
			bark_t -= delta
			if bark_t <= 0.0:
				bark.visible = false
		var hp := float(e.get("health")) if e.get("health") != null else 1.0
		var top := float(e.get("max_health")) if e.get("max_health") != null else 1.0
		var ratio := clampf(hp / maxf(top, 0.001), 0.0, 1.0)
		var h = e.get("bar_height")
		var p := e.global_position + Vector3.UP * (float(h) if h != null else EnemyBars.HEIGHT)
		var show := cam != null and hp > 0.0 and not cam.is_position_behind(p)
		var dist := cam.global_position.distance_to(p) if cam else INF
		show = show and dist < EnemyBars.RANGE and (ratio < 0.999 or dist < EnemyBars.CLOSE or bark.visible)
		var px := Vector2.ZERO
		if show:
			px = cam.unproject_position(p)
			show = px.x > -40 and px.y > -40 and px.x < vp.x + 40 and px.y < vp.y + 40
		if visible != show:
			visible = show
		if not show:
			return
		position = px / s
		bar.visible = ratio < 0.999 or dist < EnemyBars.CLOSE
		if not is_equal_approx(ratio, _ratio):
			_ratio = ratio
			bar.value = ratio
