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
const FADE_TIME := 0.2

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
			if w.dying and not w.finished:
				w.step_dead(delta)
				if w.finished:
					_release(i)
			else:
				_release(i)
		else:
			w.follow(e, cam, vp, s, delta)
			if w.finished:
				_release(i)
		i -= 1

## Picks up enemies that joined the group and lets go of those that left it.
func rescan() -> void:
	for n in get_tree().get_nodes_in_group("enemy"):
		var e := n as Node3D
		if e and not enemies.has(e):
			var hp_v: Variant = e.get("health")
			if hp_v != null and float(hp_v) <= 0.0:
				continue
			var w: Tag = _pool.pop_back() if not _pool.is_empty() else _new_tag()
			w.attach(e)
			enemies.append(e)
			widgets.append(w)
	for i in range(enemies.size() - 1, -1, -1):
		if is_instance_valid(enemies[i]) and not enemies[i].is_in_group("enemy"):
			if widgets[i].dying and not widgets[i].finished:
				continue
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
	var bar: DamageBar
	var bark: Label
	var enemy: Node3D
	var bark_t := 0.0
	var dying := false
	var finished := false
	var _ratio := -1.0
	var _max_hp := -1.0
	var _fade_t := 0.0
	var _in_view_alive := false
	var _has_died := false
	var _bark_cb: Callable

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size = Vector2(70, 8)
		bar = UiTheme.damage_bar(self, UiTheme.HEALTH, Vector2(70, 7))
		bar.position = Vector2(-35, 0)
		bar.size = Vector2(70, 7)
		bar.add_theme_stylebox_override("background", UiTheme.box(Color(UiTheme.INK, 0.72), Color(UiTheme.BORDER, 0.5), 1, 0.0, 1))
		bar.set_health(1.0, 1.0, true)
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
		else:
			bar.refresh_options()

	func style_bar() -> void:
		var base := UiTheme.WARM if EnemyBars.is_elite(enemy) else UiTheme.HEALTH
		bar.add_theme_stylebox_override("fill", UiTheme.box(GameOptions.marker_color(base), Color(0, 0, 0, 0), 0, 0.0, 1))
		bar.refresh_options()

	func attach(e: Node3D) -> void:
		enemy = e
		style_bar()
		apply_bark_size()
		_ratio = -1.0
		_max_hp = -1.0
		bark_t = 0.0
		bark.visible = false
		dying = false
		finished = false
		_fade_t = 0.0
		_in_view_alive = false
		modulate.a = 1.0
		visible = false
		bar.visible = true
		bar.set_health(1.0, 1.0, true)
		_has_died = e.has_signal("died")
		if e.has_signal("barked"):
			e.connect("barked", _bark_cb)

	func detach() -> void:
		if is_instance_valid(enemy) and enemy.has_signal("barked") and enemy.is_connected("barked", _bark_cb):
			enemy.disconnect("barked", _bark_cb)
		enemy = null
		dying = false
		finished = false
		_fade_t = 0.0
		_in_view_alive = false
		_max_hp = -1.0
		_has_died = false
		modulate.a = 1.0
		visible = false
		bark.visible = false
		bar.set_process(false)

	func _on_bark(_e, text: String) -> void:
		bark.text = text
		bark.visible = true
		bark_t = EnemyBars.BARK_TIME

	func follow(e: Node3D, cam: Camera3D, vp: Vector2, s: float, delta: float) -> void:
		if bark_t > 0.0:
			bark_t -= delta
			if bark_t <= 0.0:
				bark.visible = false
		var hp_v: Variant = e.get("health")
		var hp := float(hp_v) if hp_v != null else 1.0
		var top_v: Variant = e.get("max_health")
		var top := float(top_v) if top_v != null else 1.0
		var ratio := clampf(hp / maxf(top, 0.001), 0.0, 1.0)
		var top_changed := _max_hp >= 0.0 and not is_equal_approx(top, _max_hp)
		_max_hp = top
		var hv: Variant = e.get("bar_height")
		var p := e.global_position + Vector3.UP * (float(hv) if hv != null else EnemyBars.HEIGHT)
		var dist := cam.global_position.distance_to(p) if cam else INF
		var in_view := cam != null and not cam.is_position_behind(p)
		var px := Vector2.ZERO
		if in_view:
			px = cam.unproject_position(p)
			in_view = px.x > -40 and px.y > -40 and px.x < vp.x + 40 and px.y < vp.y + 40
		if hp <= 0.0 and not dying:
			if _has_died and _in_view_alive:
				dying = true
				finished = false
				_fade_t = 0.0
				_in_view_alive = false
				modulate.a = 1.0
				visible = true
				bar.visible = true
				_ratio = ratio
				bar.set_health(ratio, 1.0, false)
				bar.limit_remaining(0.55)
			else:
				_ratio = ratio
				visible = false
				bar.visible = false
				bar.set_health(ratio, 1.0, true)
				_in_view_alive = false
				return
		if dying:
			visible = in_view
			if in_view:
				position = px / s
			if not bar.busy():
				_fade_t += delta
				modulate.a = clampf(1.0 - _fade_t / EnemyBars.FADE_TIME, 0.0, 1.0)
				if _fade_t >= EnemyBars.FADE_TIME:
					modulate.a = 0.0
					visible = false
					finished = true
			else:
				modulate.a = 1.0
			return
		var alive_in_view := hp > 0.0 and in_view and dist < EnemyBars.RANGE
		var show := in_view and hp > 0.0 and dist < EnemyBars.RANGE and (ratio < 0.999 or dist < EnemyBars.CLOSE or bark.visible)
		if visible != show:
			visible = show
		if not show:
			if top_changed:
				_ratio = ratio
				bar.set_health(ratio, 1.0, true)
			elif not is_equal_approx(ratio, _ratio):
				_ratio = ratio
				bar.set_health(ratio, 1.0, true)
			elif bar.busy():
				bar.set_health(ratio, 1.0, true)
			_in_view_alive = alive_in_view
			return
		position = px / s
		bar.visible = ratio < 0.999 or dist < EnemyBars.CLOSE
		if top_changed:
			_ratio = ratio
			bar.set_health(ratio, 1.0, true)
		elif not is_equal_approx(ratio, _ratio):
			_ratio = ratio
			bar.set_health(ratio, 1.0, false)
		elif bar.busy() and not bar.visible:
			bar.set_health(ratio, 1.0, true)
		_in_view_alive = alive_in_view

	## The enemy node is gone (freed or left the tree): finish the drain/fade in place.
	func step_dead(delta: float) -> void:
		if not dying:
			finished = true
			return
		if bar.busy():
			return
		_fade_t += delta
		modulate.a = clampf(1.0 - _fade_t / EnemyBars.FADE_TIME, 0.0, 1.0)
		if _fade_t >= EnemyBars.FADE_TIME:
			modulate.a = 0.0
			visible = false
			finished = true
