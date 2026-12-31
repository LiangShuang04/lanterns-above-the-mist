class_name DamageBar
extends ProgressBar
## A health bar whose lost health shows as a block of `trail_color()` that holds, then slides down
## (ease-out) to meet the fill. Damage sets `value` at once; `trail` is the outer end
## of the block (== value when idle). Heals slide the fill up with no trail.
## All motion runs in `advance(delta)` so it is deterministic and allocates nothing per frame.

const HOLD_TIME := 0.20
const HOLD_EXTEND := 0.35
const HOLD_MAX := 0.30
const SLIDE_MIN := 0.35
const SLIDE_MAX := 0.40
const SLIDE_RESTART_HOLD := 0.06
const FREQUENT_HIT := 0.15
const HEAL_TIME := 0.35
const ACCENT_TIME := 0.18
const TRAIL_COLOR := Color(1.0, 0.50, 0.06)
## Sky blue: contrasts with both the colour-blind orange fill and the pale-gold elite fill.
const TRAIL_ALT := Color(0.45, 0.78, 1.0)
const ACCENT_COLOR := Color(1.0, 0.88, 0.62)
const ACCENT_ALT := Color(1.0, 1.0, 1.0)
const EPS := 0.00001

## Outer end of the damage block, in value units (== value when idle).
var trail := 0.0
## Trail colour in normal and colour-blind modes. Defaults to the orange damage trail.
var trail_normal := TRAIL_COLOR
var trail_alt := TRAIL_ALT

var _health := 0.0
var _max := 100.0
var _ready_value := false
var _hold_t := 0.0
var _hold_age := 0.0
var _sliding := false
var _slide_from := 0.0
var _slide_t := 0.0
var _slide_dur := SLIDE_MIN
var _slide_capped := false
var _healing := false
var _heal_from := 0.0
var _heal_t := 0.0
var _heal_dur := HEAL_TIME
var _accent_t := 0.0
var _since_hit := 999.0
var _alt := false

func _init() -> void:
	show_percentage = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_alt = GameOptions.colorblind_markers()
	set_process(false)

## Re-reads the colour-blind option (the owner styles the fill itself).
func refresh_options() -> void:
	_alt = GameOptions.colorblind_markers()
	queue_redraw()

## Sets the trail colour (and optionally the colour-blind alternative; same when omitted).
func set_trail_color(normal: Color, alt := Color(0, 0, 0, 0)) -> void:
	trail_normal = normal
	trail_alt = alt if alt.a > 0.0 else normal
	queue_redraw()

## The trail colour for the current colour-blind option (orange by default).
func trail_color() -> Color:
	return trail_alt if _alt else trail_normal

## Sets the health. `snap` jumps with no animation (first value, load, respawn, max change).
## A drop starts/extends the orange block; a rise slides the fill up with no orange.
func set_health(health: float, max_health: float, snap := false) -> void:
	max_health = maxf(max_health, EPS)
	health = clampf(health, 0.0, max_health)
	if not _ready_value or snap or not is_equal_approx(max_health, _max):
		_max = max_health
		max_value = _max
		_ready_value = true
		_health = health
		value = health
		trail = health
		_clear()
		queue_redraw()
		return
	_max = max_health
	max_value = _max
	var old_health := _health
	if health < old_health - EPS:
		_health = health
		var shown := value
		if health < shown - EPS:
			# The loss shows below the current fill: orange starts from what is displayed.
			value = health
			if trail < shown:
				trail = shown
			if trail < value:
				trail = value
			_healing = false
			_start_damage()
		else:
			# Hit while healing, but the new health is still above the fill: never jump the
			# fill up and add no orange; keep healing toward the new (lower) target.
			if health > value + EPS:
				_start_heal()
			else:
				_healing = false
	elif health > old_health + EPS:
		_health = health
		_start_heal()

## Advances all animation by `delta` seconds. Tests call this directly with a fixed delta.
func advance(delta: float) -> void:
	if delta <= 0.0:
		return
	_since_hit += delta
	var redraw := false
	if _healing:
		_heal_t += delta
		var p := clampf(_heal_t / maxf(_heal_dur, EPS), 0.0, 1.0)
		var e := 1.0 - (1.0 - p) * (1.0 - p)
		var nv := _health if p >= 1.0 else lerpf(_heal_from, _health, e)
		if not is_equal_approx(nv, value):
			value = nv
			redraw = true
		if value > trail:
			trail = value
			redraw = true
		if p >= 1.0:
			_healing = false
	if _hold_t > 0.0:
		_hold_t = maxf(0.0, _hold_t - delta)
		_hold_age += delta
		if _hold_t <= 0.0:
			var capped := _slide_capped
			var dur := _slide_dur
			_begin_slide()
			if capped:
				_slide_dur = dur
				_slide_capped = true
	elif _sliding:
		_slide_t += delta
		var p := clampf(_slide_t / maxf(_slide_dur, EPS), 0.0, 1.0)
		var e := 1.0 - pow(1.0 - p, 3.0)
		var nt := value + (_slide_from - value) * (1.0 - e)
		if nt > trail:
			nt = trail
		if nt < value or p >= 1.0 or nt <= value + EPS:
			nt = value
			_sliding = false
			_slide_capped = false
		if not is_equal_approx(nt, trail):
			trail = nt
			redraw = true
	if _accent_t > 0.0:
		_accent_t = maxf(0.0, _accent_t - delta)
		redraw = true
	if redraw:
		queue_redraw()
	if not busy():
		set_process(false)

## Caps the remaining orange drain (hold + slide) to `seconds`. Used by killing blows so a
## dying enemy's bar always finishes draining within 0.6 s.
func limit_remaining(seconds: float) -> void:
	seconds = maxf(0.0, seconds)
	var hold := maxf(0.0, _hold_t)
	var slide_left := 0.0
	if _sliding:
		slide_left = maxf(0.0, _slide_dur - _slide_t)
	elif trail > value + EPS:
		slide_left = _slide_duration(trail - value)
	if hold + slide_left <= seconds + EPS:
		return
	_healing = false
	_hold_t = minf(hold, seconds * 0.5)
	_hold_age = 0.0
	_sliding = true
	_slide_from = trail
	_slide_t = 0.0
	_slide_dur = maxf(EPS, seconds - _hold_t)
	_slide_capped = true
	_wake()

## True while the bar is still moving (hold, slide, heal or accent).
func busy() -> bool:
	return _hold_t > 0.0 or _sliding or _healing or _accent_t > 0.0 or not is_equal_approx(trail, value)

func _process(delta: float) -> void:
	advance(delta)

func _start_heal() -> void:
	_healing = true
	_heal_from = value
	_heal_t = 0.0
	_heal_dur = clampf(0.2 + absf(_health - value) / maxf(_max, EPS) * 0.5, 0.2, 0.45)
	_wake()

func _start_damage() -> void:
	var frequent := _since_hit < FREQUENT_HIT
	_since_hit = 0.0
	_accent_t = ACCENT_TIME
	if _hold_t > 0.0:
		var room := maxf(0.0, HOLD_MAX - _hold_age)
		_hold_t = minf(maxf(_hold_t, _hold_t + HOLD_TIME * HOLD_EXTEND), room)
		if _hold_t <= 0.0:
			_begin_slide()
	elif _sliding:
		if frequent:
			_begin_slide()
		else:
			var room := maxf(0.0, HOLD_MAX - _hold_age)
			_hold_t = minf(SLIDE_RESTART_HOLD, room)
			if _hold_t <= 0.0:
				_begin_slide()
	else:
		_hold_t = HOLD_TIME
		_hold_age = 0.0
		_sliding = false
	_wake()

func _begin_slide() -> void:
	_sliding = true
	_hold_t = 0.0
	_hold_age = 0.0
	_slide_from = trail
	_slide_t = 0.0
	_slide_capped = false
	_slide_dur = _slide_duration(trail - value)

func _slide_duration(lost: float) -> float:
	var frac := clampf(lost / maxf(_max, EPS), 0.0, 1.0)
	return lerpf(SLIDE_MIN, SLIDE_MAX, frac)

func _clear() -> void:
	_hold_t = 0.0
	_hold_age = 0.0
	_sliding = false
	_slide_from = 0.0
	_slide_t = 0.0
	_slide_dur = SLIDE_MIN
	_slide_capped = false
	_healing = false
	_heal_from = 0.0
	_heal_t = 0.0
	_accent_t = 0.0
	_since_hit = 999.0
	set_process(false)

func _wake() -> void:
	set_process(true)
	queue_redraw()

func _draw() -> void:
	var w := size.x
	var h := size.y
	if w <= 0.0 or h <= 0.0 or _max <= 0.0:
		return
	var vr := clampf(value / _max, 0.0, 1.0)
	var trail_f := clampf(trail / _max, 0.0, 1.0)
	if trail_f <= vr:
		return
	var x0 := w * vr
	var x1 := w * trail_f
	draw_rect(Rect2(x0, 0.0, x1 - x0, h), trail_color())
	if _accent_t > 0.0:
		var a := clampf(_accent_t / ACCENT_TIME, 0.0, 1.0)
		var bw := minf(x1 - x0, maxf(2.0, w * 0.025))
		var ac := ACCENT_ALT if _alt else ACCENT_COLOR
		ac.a = a
		draw_rect(Rect2(x1 - bw, 0.0, bw, h), ac)
