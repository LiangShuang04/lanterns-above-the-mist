class_name HitDirection
extends Control
## Hit-direction indicator (story 006): when the player is hurt, a short tapered ink brush
## stroke appears around the screen centre pointing at the attacker, so off-screen threats
## are readable. UI shows, never owns: it reads Vitals.hurt / Vitals.died through Game.*()
## and the viewport camera's basis, and holds no game state. At most MAX_ARCS arcs at once;
## a hit within REFRESH_DEG of a live arc refreshes that one instead of adding a new one;
## each arc fades in under 0.05 s and is gone after LIFE seconds. The ring sits well away
## from the screen centre and the stroke's edges are translucent, so it stays readable in a
## fight without covering the player or an enemy; there is no screen shake. No work while
## idle: _process stops when no arc is alive and nothing is drawn. The lead wires it in
## with HitDirection.attach(hud).

const FADE_IN := 0.04           # seconds to full alpha (AC: under 0.05 s)
const LIFE := 1.2               # seconds from hit to gone
const FADE_OUT := 0.5           # the last part of LIFE spent fading out
const MAX_ARCS := 4
const REFRESH_DEG := 20.0       # a hit this close to a live arc refreshes it
const RADIUS_FRACTION := 0.26   # ring radius as a fraction of min(root size): well clear of
                               # the screen centre, so the player and nearby enemies stay visible
const SPAN_DEG := 36.0          # angular width of one stroke
const STEPS := 16               # samples along the stroke
const THICK_MIN := 7.0
const THICK_MAX := 24.0
const THICK_PER_POINT := 0.5    # design px of extra thickness per damage point
const INK_EDGE := 3.0           # dark ink underlay: readable over bright mist, shape not colour alone
const ARC_COLOR := Color(0.80, 0.24, 0.15)
const BASE_ALPHA := 0.92

var _arcs: Array[Arc] = []
var _ref: Node3D


class Arc:
	## One brush stroke: a world direction (reference -> attacker), its damage and its age.
	var dir := Vector3.FORWARD
	var amount := 0.0
	var t := 0.0


## Adds the indicator full-rect under hud.root and connects Vitals.hurt / Vitals.died itself.
## Returns the existing instance when the hud already carries one.
static func attach(hud: Node) -> HitDirection:
	if hud == null:
		return null
	var root: Control = hud.root
	if root == null:
		return null
	var existing: Variant = root.get_node_or_null(^"HitDirection")
	if existing is HitDirection:
		return existing
	var hd := HitDirection.new()
	hd.name = "HitDirection"
	hd.set_anchors_preset(Control.PRESET_FULL_RECT)
	hd.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(hd)
	hd._bind()
	return hd


func _bind() -> void:
	var v := Game.vitals()
	if v != null:
		if v.has_signal("hurt") and not v.is_connected("hurt", _on_hurt):
			v.connect("hurt", _on_hurt)
		if v.has_signal("died") and not v.is_connected("died", _on_died):
			v.connect("died", _on_died)
	set_process(false)  # idle: starts again on the first hit


func _on_hurt(amount: float, from: Vector3) -> void:
	if not from.is_finite():
		return
	var v := Game.vitals()
	if v != null and v.dead:
		return
	var origin := _reference()
	if origin == null:
		return
	var to := from - origin.global_position
	to.y = 0.0
	if to.length_squared() < 1e-4:
		return
	_add(to.normalized(), amount)


func _on_died() -> void:
	clear_all()


## The point directions are measured from: the player (third-person truth), else the camera.
func _reference() -> Node3D:
	if _ref != null and is_instance_valid(_ref):
		return _ref
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		_ref = (loop as SceneTree).root.find_child("Player", true, false) as Node3D
	return _ref if _ref != null else get_viewport().get_camera_3d()


func _add(dir: Vector3, amount: float) -> void:
	for a in _arcs:
		if rad_to_deg(a.dir.angle_to(dir)) <= REFRESH_DEG:
			a.dir = dir
			a.amount = maxf(a.amount, amount)
			a.t = 0.0
			_wake()
			return
	if _arcs.size() >= MAX_ARCS:
		var oldest := 0
		for i in _arcs.size():
			if _arcs[i].t > _arcs[oldest].t:
				oldest = i
		_arcs.remove_at(oldest)
	var arc := Arc.new()
	arc.dir = dir
	arc.amount = amount
	_arcs.append(arc)
	_wake()


func _wake() -> void:
	if not is_processing():
		set_process(true)
	queue_redraw()


func _process(delta: float) -> void:
	var i := _arcs.size() - 1
	while i >= 0:
		_arcs[i].t += delta
		if _arcs[i].t >= LIFE:
			_arcs.remove_at(i)
		i -= 1
	if _arcs.is_empty():
		set_process(false)  # idle again: nothing to advance, nothing to draw
		return
	queue_redraw()


func clear_all() -> void:
	_arcs.clear()
	set_process(false)
	if is_inside_tree():
		queue_redraw()


## Screen angle of arc i in degrees, clockwise from the top of the screen relative to the
## camera: 0 = straight ahead of the camera, 90 = right, 180 = behind, -90 = left.
## Recomputed from the live camera basis, so it keeps pointing at the source as the camera
## turns.
func arc_angle(i: int) -> float:
	if i < 0 or i >= _arcs.size():
		return 0.0
	return rad_to_deg(_angle(_arcs[i].dir, _camera()))


func _angle(dir: Vector3, cam: Camera3D) -> float:
	var fwd := Vector3(0, 0, -1)
	var right := Vector3(1, 0, 0)
	if cam != null:
		fwd = -cam.global_basis.z
		right = cam.global_basis.x
	fwd.y = 0.0
	right.y = 0.0
	if fwd.length_squared() < 1e-6 or right.length_squared() < 1e-6:
		return 0.0
	return atan2(dir.dot(right.normalized()), dir.dot(fwd.normalized()))


func _camera() -> Camera3D:
	return get_viewport().get_camera_3d() if is_inside_tree() else null


func arc_age(i: int) -> float:
	return _arcs[i].t if i >= 0 and i < _arcs.size() else -1.0


func arc_alpha(i: int) -> float:
	if i < 0 or i >= _arcs.size():
		return 0.0
	return _alpha(_arcs[i].t)


func _alpha(t: float) -> float:
	var a := clampf(t / FADE_IN, 0.0, 1.0)
	var fade_start := LIFE - FADE_OUT
	if t > fade_start:
		a *= 1.0 - clampf((t - fade_start) / FADE_OUT, 0.0, 1.0)
	return a


func arc_thickness(i: int) -> float:
	if i < 0 or i >= _arcs.size():
		return 0.0
	return _thickness(_arcs[i].amount)


func _thickness(amount: float) -> float:
	return clampf(THICK_MIN + maxf(amount, 0.0) * THICK_PER_POINT, THICK_MIN, THICK_MAX)


## The stroke colour after GameOptions.marker_color (the colour-blind safe markers option).
func arc_color() -> Color:
	return GameOptions.marker_color(ARC_COLOR)


func active_count() -> int:
	return _arcs.size()


## Ring radius in the root's design pixels.
func ring_radius() -> float:
	return minf(size.x, size.y) * RADIUS_FRACTION


func _draw() -> void:
	if _arcs.is_empty():
		return
	var center := size * 0.5
	var radius := ring_radius()
	var col := arc_color()
	var cam := _camera()
	for a in _arcs:
		var alpha := _alpha(a.t) * BASE_ALPHA
		if alpha <= 0.004:
			continue
		var ang := _angle(a.dir, cam)
		var thick := _thickness(a.amount)
		# dark ink underlay first, then the stroke: reads over bright mist, direction is
		# shape and position, never colour alone. Edges are translucent (see _stroke), so
		# nothing opaque ever covers the player or an enemy; no screen shake anywhere.
		_stroke(center, radius, ang, thick + INK_EDGE, Color(UiTheme.INK, 0.38), alpha)
		_stroke(center, radius, ang, thick, Color(col, 1.0), alpha)


## One tapered brush stroke: an arc segment centred on `ang` (screen angle, clockwise from
## the top), pointed and transparent at both ends, thickest and strongest at its middle.
## Drawn as quads whose alpha follows the taper, so the edges fade out instead of cutting a
## hard shape over the world.
func _stroke(center: Vector2, radius: float, ang: float, thick: float, col: Color, alpha: float) -> void:
	var span := deg_to_rad(SPAN_DEG)
	var outer := PackedVector2Array()
	var inner := PackedVector2Array()
	for i in STEPS + 1:
		var u := float(i) / float(STEPS)
		var a := ang - span * 0.5 + span * u
		var d := Vector2(sin(a), -cos(a))
		var half := 0.5 * thick * pow(sin(PI * u), 0.75) + 0.6
		outer.append(center + d * (radius + half))
		inner.append(center + d * (radius - half))
	for i in STEPS:
		var u := (float(i) + 0.5) / float(STEPS)
		var edge := pow(sin(PI * u), 0.75)
		var quad := PackedVector2Array([outer[i], outer[i + 1], inner[i + 1], inner[i]])
		draw_colored_polygon(quad, Color(col.r, col.g, col.b, col.a * alpha * edge))