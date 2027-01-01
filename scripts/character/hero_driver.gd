class_name HeroDriver extends RefCounted
## Maps the player's movement state to HeroBody animation states, once per physics
## frame. Reads the player and the body duck-typed, so tests can hand it a fake player
## and a fake body (HeroBody itself is story 002a). Story 002b2 adds the hook in
## player.gd: create one in _ready (after `body` exists) and call update(delta) at the
## end of _physics_process.
##
## HeroBody interface used here:
##   has_state(name) -> bool, play(name, blend := -1.0) -> bool,
##   play_sword(step: int, heavy := false, blend := 0.1) -> bool,
##   set_ground_speed(m_per_s: float), current_clip() -> String.
## Player fields read (all guarded): state, velocity, attack_kind, stagger,
## is_on_floor(). Death comes from the Vitals autoload (`dead`), via Game.vitals().

## Speed (m/s) at which the run clip becomes the sprint clip; the idle/walk/run/sprint
## blend of HeroBody runs 0 / 2 / 4 / 7 m/s and set_ground_speed carries that speed.
const SPEED_SPRINT := 7.0
## A light combo restarts when this many seconds pass without a swing.
const COMBO_WINDOW := 0.8
## Light-attack clips in combo order; play_sword receives the 1-based step (1..3).
const SWORD_LIGHT := ["sword_1", "sword_2", "sword_3"]
const SWORD_HEAVY := "sword_heavy"

var _player: Node
var _body: Node
var _vitals: Node
var _vitals_checked := false
var _last_state := ""
var _last_clip := ""
var _combo_step := 0
var _since_swing := COMBO_WINDOW
var _last_stagger := 0.0
var _death_played := false

func _init(player: Node, body: Node) -> void:
	_player = player
	_body = body

## Call once per physics frame. Cheap by design: one-shots fire on state entry, held
## clips only fire on change, nothing is allocated per frame beyond small strings.
func update(delta: float) -> void:
	if not is_instance_valid(_player) or not is_instance_valid(_body):
		return
	if _is_dead():
		if not _death_played:
			_play("death")
			_death_played = true
		return
	if _death_played:
		_death_played = false
	var stagger := _stagger()
	_on_hit(stagger)
	var speed := _ground_speed()
	if _body.has_method("set_ground_speed"):
		_body.call("set_ground_speed", speed)
	_since_swing = minf(COMBO_WINDOW, _since_swing + delta)
	var state := str(_player.get("state"))
	var changed := state != _last_state
	_last_state = state
	if stagger > 0.0:
		# Hold the hit clip until the react decays; a held state must not cancel it.
		return
	if changed and state == "attack":
		_swing()
		return
	_handle(state, speed)

func _handle(state: String, speed: float) -> void:
	match state:
		"idle":
			_play("idle")
		"walk":
			_play("walk")
		"run":
			_play("sprint" if speed >= SPEED_SPRINT else "run")
		"jump":
			_play("jump_start")
		"fall":
			_play("air")
		"land":
			_play("land")
		"dodge":
			_play("dodge")
		"cast":
			_play("cast")
		"meditate":
			_play("meditate")
		_:
			# attack (handled on entry), climb, wallrun, emote, ragdoll, fly, plunge:
			# no body state; the ragdoll hides the body and flight drives its own pose.
			pass

## Light attacks step the 3-hit combo (wrapping); heavy uses heavy=true and does not
## advance it. The combo restarts after COMBO_WINDOW without a swing.
func _swing() -> void:
	if _since_swing >= COMBO_WINDOW:
		_combo_step = 0
	_since_swing = 0.0
	var heavy := str(_player.get("attack_kind")) == "heavy"
	var step := _combo_step
	var clip: String = SWORD_HEAVY if heavy else SWORD_LIGHT[step]
	if not heavy:
		_combo_step = (step + 1) % SWORD_LIGHT.size()
	if clip == _last_clip:
		return
	if not _has_state(clip):
		return
	_body.call("play_sword", step + 1, heavy)
	_last_clip = clip

## Hit react: the player has no "hit" state; hit_react() raises `stagger`. Its rising
## edge is the one-shot and the clip is held while stagger > 0 (update returns early),
## so the held state cannot cancel it in the same frame or while it decays.
func _on_hit(stagger: float) -> void:
	if stagger > 0.0 and _last_stagger <= 0.0:
		_play("hit")
	_last_stagger = stagger

func _stagger() -> float:
	var st: Variant = _player.get("stagger")
	if st is float or st is int:
		return float(st)
	return 0.0

## Horizontal speed on the ground (what HeroBody's blend expects), zero in the air.
func _ground_speed() -> float:
	if not _player.has_method("is_on_floor") or not bool(_player.call("is_on_floor")):
		return 0.0
	var vel: Variant = _player.get("velocity")
	if not (vel is Vector3):
		return 0.0
	var v: Vector3 = vel
	return Vector2(v.x, v.z).length()

func _is_dead() -> bool:
	if not _vitals_checked:
		_vitals_checked = true
		_vitals = Game.vitals()
	return _vitals != null and bool(_vitals.get("dead"))

func _has_state(clip: String) -> bool:
	if not _body.has_method("has_state"):
		return true
	return bool(_body.call("has_state", clip))

func _play(clip: String) -> void:
	if clip == _last_clip:
		return
	if not _has_state(clip):
		return
	_body.call("play", clip)
	_last_clip = clip