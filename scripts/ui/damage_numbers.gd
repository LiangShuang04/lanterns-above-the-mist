class_name DamageNumbers
extends Control
## Floating damage numbers over enemies in group "enemy": each `damaged(enemy, amount)`
## signal pops one rounded gold number that rises and fades. Hits on the same enemy within
## MERGE_TIME add into one growing number; bigger totals draw larger (capped). A fixed pool
## of MAX_NUMBERS slots is drawn in one _draw() call (no nodes created per hit). Numbers
## behind the camera, off-screen or beyond MAX_DIST are not drawn; a freed enemy's number
## finishes where it was. No per-frame work while no number is alive (process is off).
## Respects the GameOptions option "damage_numbers" (default true when absent): when false it
## collects, draws and processes nothing. Attach once with DamageNumbers.attach(hud).

const MAX_NUMBERS := 24
const MERGE_TIME := 0.25
const LIFE := 0.65
const MAX_DIST := 40.0
const BASE_SIZE := 14.0
const MAX_SIZE := 24.0
const SIZE_STEP := 1.0      # sqrt(amount) -> design px
const POP_TIME := 0.12
const POP_SCALE := 0.35
const RISE := 46.0
const FADE_FROM := 0.35     # fraction of LIFE where the fade starts
const HEIGHT := 2.35        # above the enemy's origin (above its health bar and body)
const SIDE := 28.0          # design px to the right, so a number never covers the enemy body
const OPTION := "damage_numbers"
const TEXT_W := 240.0
const OUTLINE := 0.22       # outline width as a fraction of the font size

## One pooled number. `enemy_ref` is a weak reference so a freed enemy ends the follow
## cleanly; `last_world` keeps the last valid point to finish in place.
class Number:
	var alive := false
	var enemy_ref: WeakRef
	var enemy_id := 0
	var last_world := Vector3.ZERO
	var amount := 0.0
	var shown := 0
	var age := 0.0
	var since_hit := 0.0
	var pop := 0.0
	var size := DamageNumbers.BASE_SIZE
	var hidden := true
	var screen := Vector2.ZERO

var numbers: Array[Number] = []
var _conns := {}
var _cb: Callable

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)
	for i in MAX_NUMBERS:
		numbers.append(Number.new())
	_cb = _on_enemy_damaged

func _ready() -> void:
	var opts := GameOptions.instance()
	if opts != null and not opts.options_changed.is_connected(_on_options_changed):
		opts.options_changed.connect(_on_options_changed)
	rescan()
	var tree := get_tree()
	if tree != null and not tree.node_added.is_connected(_on_node_added):
		tree.node_added.connect(_on_node_added)
	set_process(false)

## Off switch: the GameOptions option "damage_numbers" (default true when absent).
## When false nothing is collected, drawn or processed.
static func enabled() -> bool:
	return bool(GameOptions.get_value(OPTION, true))

func _on_options_changed() -> void:
	if not enabled():
		clear()
	else:
		rescan()
		if alive_count() == 0:
			set_process(false)

## Adds a full-rect DamageNumbers under the HUD's scaled root.
static func attach(hud: Node) -> DamageNumbers:
	var dn := DamageNumbers.new()
	dn.set_anchors_preset(Control.PRESET_FULL_RECT)
	var host: Node = hud
	if hud != null:
		var r: Variant = hud.get("root")
		if r is Node:
			host = r as Node
	if host != null:
		host.add_child(dn)
	return dn

## Connects every enemy already in the tree (call after spawning enemies directly).
func rescan() -> void:
	if not is_inside_tree():
		return
	_prune_conns()
	for n in get_tree().get_nodes_in_group("enemy"):
		_connect_enemy(n)

func _prune_conns() -> void:
	for id in _conns.keys():
		if not is_instance_id_valid(int(id)):
			_conns.erase(id)

func _connect_enemy(e: Variant) -> void:
	if not is_instance_valid(e):
		return
	var obj := e as Object
	if obj == null or not obj.has_signal("damaged"):
		return
	var id := obj.get_instance_id()
	if _conns.has(id):
		return
	_conns[id] = true
	obj.connect("damaged", _cb)

func _on_node_added(n: Node) -> void:
	if n == null:
		return
	if n.has_signal("damaged"):
		_connect_enemy(n)

func _on_enemy_damaged(enemy: Variant, amount: Variant) -> void:
	var e := enemy as Node3D
	if e == null or not is_instance_valid(e):
		return
	report_hit(e, float(amount))

## A blow landed: merge into the enemy's active number within MERGE_TIME, else take a pool slot.
func report_hit(enemy: Node3D, amount: float) -> void:
	if not enabled():
		return
	if enemy == null or not is_instance_valid(enemy) or is_nan(amount) or amount <= 0.0:
		return
	var eid := enemy.get_instance_id()
	var slot: Number = null
	for n in numbers:
		if n.alive and n.enemy_id == eid and n.since_hit <= MERGE_TIME:
			slot = n
			break
	if slot != null:
		slot.amount += amount
		slot.shown = round_amount(slot.amount)
		slot.size = size_for(slot.amount)
		slot.since_hit = 0.0
		slot.age = 0.0
		slot.pop = 0.0
	else:
		slot = _take_slot()
		slot.alive = true
		slot.enemy_ref = weakref(enemy)
		slot.enemy_id = eid
		slot.last_world = _anchor(enemy)
		slot.amount = amount
		slot.shown = round_amount(amount)
		slot.size = size_for(amount)
		slot.age = 0.0
		slot.since_hit = 0.0
		slot.pop = 0.0
		slot.hidden = true
		slot.screen = Vector2.ZERO
	_refresh_slot(slot)
	queue_redraw()
	set_process(true)

## Free slot first; when all MAX_NUMBERS are alive, recycle the oldest one.
func _take_slot() -> Number:
	var oldest: Number = null
	for n in numbers:
		if not n.alive:
			return n
		if oldest == null or n.age > oldest.age:
			oldest = n
	return oldest

func _anchor(e: Node3D) -> Vector3:
	var hv: Variant = e.get("bar_height")
	var h := float(hv) if hv != null else HEIGHT
	return e.global_position + Vector3.UP * maxf(h + 0.45, HEIGHT)

static func round_amount(amount: float) -> int:
	return maxi(1, int(round(amount)))

## Bigger hits draw larger; capped at MAX_SIZE.
static func size_for(amount: float) -> float:
	return clampf(BASE_SIZE + sqrt(maxf(amount, 0.0)) * SIZE_STEP, BASE_SIZE, MAX_SIZE)

## Pale-gold fill, hotter for bigger hits; honours the colour-blind marker option.
static func fill_color(size: float) -> Color:
	var t := clampf(inverse_lerp(BASE_SIZE, MAX_SIZE, size), 0.0, 1.0)
	return GameOptions.marker_color(UiTheme.WARM.lerp(Color(1.0, 0.90, 0.62), t))

func _process(delta: float) -> void:
	step(delta)

## Fixed-delta step (also called by _process and by tests): ages, follows, projects, redraws.
func step(delta: float) -> void:
	var cam: Camera3D = null
	var vp := Vector2.ZERO
	var s := 1.0
	if is_inside_tree():
		cam = get_viewport().get_camera_3d()
		vp = get_viewport().get_visible_rect().size
		var gs := get_global_transform().get_scale().x
		if gs > 0.0001:
			s = gs
	var alive := 0
	for n in numbers:
		if not n.alive:
			continue
		n.age += delta
		n.since_hit += delta
		n.pop += delta
		if n.age >= LIFE:
			n.alive = false
			n.hidden = true
			continue
		_project(n, cam, vp, s)
		alive += 1
	queue_redraw()
	if alive == 0:
		set_process(false)

func _refresh_slot(n: Number) -> void:
	if not is_inside_tree():
		n.hidden = true
		return
	var cam := get_viewport().get_camera_3d()
	var vp := get_viewport().get_visible_rect().size
	var gs := get_global_transform().get_scale().x
	_project(n, cam, vp, gs if gs > 0.0001 else 1.0)

func _project(n: Number, cam: Camera3D, vp: Vector2, s: float) -> void:
	var e: Node3D = null
	if n.enemy_ref != null:
		e = n.enemy_ref.get_ref() as Node3D
	if e != null and is_instance_valid(e) and e.is_inside_tree():
		n.last_world = _anchor(e)
	if cam == null or not is_instance_valid(cam):
		n.hidden = true
		return
	var p := n.last_world
	if cam.is_position_behind(p) or cam.global_position.distance_to(p) > MAX_DIST:
		n.hidden = true
		return
	var px := cam.unproject_position(p)
	n.screen = px / s + Vector2(SIDE, 0.0)
	n.hidden = px.x < -80.0 or px.y < -80.0 or px.x > vp.x + 80.0 or px.y > vp.y + 80.0

func alive_count() -> int:
	var c := 0
	for n in numbers:
		if n.alive:
			c += 1
	return c

func visible_count() -> int:
	var c := 0
	for n in numbers:
		if n.alive and not n.hidden:
			c += 1
	return c

func clear() -> void:
	for n in numbers:
		n.alive = false
		n.hidden = true
	queue_redraw()
	set_process(false)

func _draw() -> void:
	var font := UiTheme.heading_font()
	var ink := UiTheme.INK
	for n in numbers:
		if not n.alive or n.hidden:
			continue
		var t := clampf(n.age / LIFE, 0.0, 1.0)
		var alpha := 1.0
		if t > FADE_FROM:
			alpha = clampf((1.0 - t) / (1.0 - FADE_FROM), 0.0, 1.0)
		var rise := -RISE * (1.0 - pow(1.0 - t, 2.0))
		var pop_scale := 1.0 + POP_SCALE * (1.0 - clampf(n.pop / POP_TIME, 0.0, 1.0))
		var fs := maxi(8, int(round(n.size * pop_scale)))
		var text := str(n.shown)
		var center := n.screen + Vector2(0.0, rise)
		var ascent := font.get_ascent(fs)
		var descent := font.get_descent(fs)
		var pos := Vector2(center.x - TEXT_W * 0.5, center.y - (ascent + descent) * 0.5 + ascent)
		var fill := fill_color(n.size)
		fill.a = alpha
		var outline := ink
		outline.a = 0.92 * alpha
		draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_CENTER, TEXT_W, fs, maxi(3, int(round(fs * OUTLINE))), outline)
		draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_CENTER, TEXT_W, fs, fill)
