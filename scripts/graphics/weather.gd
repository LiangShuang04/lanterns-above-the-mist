class_name Weather
extends Node
## Mountain weather on a seeded schedule: calm 6-9 min, a mist surge ramps up over 40 s,
## holds 60-90 s, clears over 40 s, and the first surge never before 8 real minutes so the
## opening stays clear. A surge thickens the volumetric mist (DayNight), brings rain,
## quickens the spirit motes under the player and drifts three FogVolume mist banks
## across the map on the wind.
## Occasional mountain rain runs on its own seeded schedule: a shy drizzle ramps over
## 25 s, holds 45-85 s, clears over 30 s, then stays dry for several minutes. Rain wets
## the ground and stone through RainFX (darkening + puddle gloss) and the wetness fades
## slowly after it stops. Distant soft lightning only lights during a tribulation storm.
## force_state("clear"|"rain"|"storm"|"tribulation") and tick(delta) give tests a
## deterministic weather state and fixed-step timing.

signal storm_changed(amount: float)       # emitted when amount changes by > 0.05
signal rain_changed(amount: float)        # emitted when rain changes by > 0.05

var storm := 0.0                          # current 0..1
var rain := 0.0                           # current 0..1 (mountain rain + surge rain)
var wetness := 0.0                        # 0..1 ground/stone soak, fades after rain

const RAMP_SEC := 40.0
const CLEAR_SEC := 40.0
const FIRST_STORM_SEC := 480.0            # the opening is clear for at least 8 minutes
const STORM_PEAK := 1.0
const RAIN_RAMP_SEC := 25.0
const RAIN_CLEAR_SEC := 30.0
const RAIN_FIRST_SEC := 200.0             # first mountain shower after a few dry minutes
const RAIN_CALM_MIN := 210.0
const RAIN_CALM_MAX := 360.0
const RAIN_HOLD_MIN := 45.0
const RAIN_HOLD_MAX := 85.0
const WET_RAMP_SEC := 10.0                # fully soaked after 10 s of steady rain
const WET_DRY_SEC := 45.0                 # puddles and gloss fade out over 45 s
const RAIN_ACTIVE := 0.06
const WIND := Vector3(0.9439, 0.0, 0.3303)            # pre-normalised drift direction
const BANK_SPEED := 0.7                   # m/s, slow drift
const BANK_SIZE := Vector3(30.0, 6.0, 30.0)
const BANK_DENSITY := 0.35
const BANK_WRAP := 75.0
const SHAPE_BOX := 3  # FogVolume's shape enum has no named constants: 0 Ellipsoid, 1 Cone, 2 Cylinder, 3 Box, 4 World
const DUST_CALM_RATIO := 0.6
const DUST_STORM_SPEED := 2.5
const MOTE_COL := Color(0.80, 0.94, 0.70, 0.55)       # faint jade-gold spirit light
const MOTE_EMISSION := Color(0.55, 0.95, 0.65)
const VEIL_COL := Color(0.78, 0.84, 0.90, 0.10)       # low veils, now drifting mist
const RAIN_COL := Color(0.72, 0.80, 0.88, 0.22)
const RAIN_NEAR_LEAD := 10.0               # camera-space centre of the near rain volume (m ahead)
const RAIN_NEAR_LIFT := 2.0
const RAIN_FAR_LEAD := 24.0
const RAIN_FAR_LIFT := 3.0

var _rng := RandomNumberGenerator.new()
var _rain_rng := RandomNumberGenerator.new()
var _t := 0.0
var _phase := "calm"
var _phase_t := 0.0
var _phase_dur := FIRST_STORM_SEC
var _from := 0.0
var _to := 0.0
var _ramping := false
var _ramp_from := 0.0
var _ramp_to := 0.0
var _ramp_t := 0.0
var _ramp_dur := 1.0
var _last_emitted := 0.0
var _applied_storm := 0.0
var _gusts := 0
var _gust_t := 0.0
var _rain_phase := "calm"
var _rain_phase_t := 0.0
var _rain_phase_dur := RAIN_FIRST_SEC
var _rain_from := 0.0
var _rain_to := 0.0
var _rain_cur := 0.0
var _rain_ramping := false
var _rain_ramp_from := 0.0
var _rain_ramp_to := 0.0
var _rain_ramp_t := 0.0
var _rain_ramp_dur := 1.0
var _last_rain_emitted := 0.0
var _forced_tribulation := false
var _fx: RainFX
var _fx_bound := false

var _env: Environment
var _day_night: DayNight
var _world: Node3D
var _player: Node3D
var _motes: Array[GPUParticles3D] = []
var _air_retry := 0.0
var _air_tries := 0
var _motes_ratio := -1.0
var _banks: Array[FogVolume] = []
var _bank_mats: Array[FogMaterial] = []
var _rain: GPUParticles3D
var _rain_far: GPUParticles3D

func _ready() -> void:
	_rng.seed = 20261231
	_rain_rng.seed = 20261232
	_phase = "calm"
	_phase_dur = FIRST_STORM_SEC + _rng.randf_range(0.0, 120.0)
	_from = 0.0
	_to = 0.0
	_rain_phase = "calm"
	_rain_phase_dur = RAIN_FIRST_SEC + _rain_rng.randf_range(0.0, 120.0)
	_rain_from = 0.0
	_rain_to = 0.0
	_make_banks()
	_make_rain()
	_fx = RainFX.new()
	_fx.name = "RainFX"
	add_child(_fx)

func _process(delta: float) -> void:
	tick(delta)

## One fixed step of weather simulation. Tests pause _process and call tick(dt) for
## deterministic schedule, wetness and lightning timing.
func tick(delta: float) -> void:
	_t += delta
	_advance_schedule(delta)
	_advance_ramp(delta)
	_advance_rain_schedule(delta)
	_advance_rain_ramp(delta)
	_drift_banks(delta)
	_gust_tick(delta)
	if _player != null and not is_instance_valid(_player):
		_player = null
		_motes.clear()
		_air_tries = 0
	if _player == null:
		_air_retry -= delta
		if _air_retry <= 0.0 and _air_tries < 60:
			_air_retry = 0.5
			_air_tries += 1
			_find_air()
	_update_rain()
	if _day_night != null:
		_day_night.set_rain(rain)
	_update_wetness(delta)
	if _fx != null and not _fx_bound and _world != null and _env != null:
		_fx.bind(_world, _env)
		_fx_bound = true
	var focus := _focus_position()
	if _player != null and is_instance_valid(_player):
		_apply_motes()
		_position_rain(focus)
		_apply_rain()
	if _fx != null and _fx_bound:
		_fx.update(delta, wetness, rain, _is_tribulation(), focus, storm)

func force(target: float, seconds := 0.0) -> void:
	## Ramp to target over seconds (0 = instantly); tests and shots use it. A forced
	## storm holds until another force, a ramped one hands back to the schedule after.
	_phase = "manual"
	_ramp_from = storm
	_ramp_to = clampf(target, 0.0, 1.0)
	_ramp_t = 0.0
	if seconds <= 0.0:
		_ramping = false
		_set_storm(_ramp_to)
		_update_rain()
	else:
		_ramp_dur = seconds
		_ramping = true

func force_rain(amount: float, seconds := 0.0) -> void:
	## Force the mountain rain (0..1) instantly or ramp over seconds; independent of the
	## mist surge. A forced rain holds until another force.
	_rain_phase = "manual"
	_rain_ramp_from = _rain_cur
	_rain_ramp_to = clampf(amount, 0.0, 1.0)
	_rain_ramp_t = 0.0
	if seconds <= 0.0:
		_rain_ramping = false
		_rain_cur = _rain_ramp_to
		_update_rain()
		if _rain != null:
			_apply_rain()
	else:
		_rain_ramp_dur = seconds
		_rain_ramping = true

func force_state(state_name: String, seconds := 0.0) -> void:
	## Deterministic weather state for tests and screenshots:
	## "clear", "rain", "storm" (mist surge with rain) or "tribulation" (storm with
	## distant lightning). Unknown names fall back to "clear".
	_forced_tribulation = false
	match state_name:
		"clear":
			force(0.0, seconds)
			force_rain(0.0, seconds)
		"rain":
			force(0.0, seconds)
			force_rain(1.0, seconds)
		"storm":
			force(1.0, seconds)
			force_rain(1.0, seconds)
		"tribulation":
			force(1.0, seconds)
			force_rain(1.0, seconds)
			_forced_tribulation = true
		_:
			push_warning("Weather.force_state: unknown state '%s', using 'clear'" % state_name)
			force(0.0, seconds)
			force_rain(0.0, seconds)

func weather_state() -> String:
	if storm > 0.5 and _is_tribulation():
		return "tribulation"
	if storm > 0.5:
		return "storm"
	if rain > 0.5:
		return "rain"
	return "clear"

func resume_schedule() -> void:
	## Hand weather back to its seeded storm and rain schedules from a calm opening.
	_phase = "calm"
	_phase_t = 0.0
	_phase_dur = FIRST_STORM_SEC
	_from = 0.0
	_to = 0.0
	_ramping = false
	_set_storm(0.0)
	_rain_phase = "calm"
	_rain_phase_t = 0.0
	_rain_phase_dur = RAIN_FIRST_SEC
	_rain_from = 0.0
	_rain_to = 0.0
	_rain_cur = 0.0
	_rain_ramping = false
	_forced_tribulation = false
	_update_rain()
	if _rain != null:
		_apply_rain()

func is_storm() -> bool:
	return storm > 0.5

func is_raining() -> bool:
	return rain > RAIN_ACTIVE

func _bind(env: Environment, day_night: DayNight, world: Node3D) -> void:
	_env = env
	_day_night = day_night
	_world = world

func _focus_position() -> Vector3:
	var vp := get_viewport()
	if vp != null:
		var cam := vp.get_camera_3d()
		if cam != null:
			return cam.global_position
	if _player != null and is_instance_valid(_player):
		return _player.global_position
	return Vector3.ZERO

func _is_tribulation() -> bool:
	if _forced_tribulation:
		return true
	if _world == null or not is_instance_valid(_world):
		return false
	var bt := _world.get_node_or_null("Breakthrough")
	if bt == null:
		return false
	return str(bt.get("phase")) == "tribulation"

func _update_rain() -> void:
	var storm_rain := clampf((storm - 0.25) / 0.75, 0.0, 1.0)
	var target := clampf(maxf(_rain_cur, storm_rain), 0.0, 1.0)
	if absf(target - rain) <= 0.0005:
		return
	rain = target
	if absf(rain - _last_rain_emitted) > 0.05:
		_last_rain_emitted = rain
		rain_changed.emit(rain)

func _update_wetness(delta: float) -> void:
	if rain > 0.02:
		wetness = minf(1.0, wetness + delta * (0.25 + 0.75 * rain) / WET_RAMP_SEC)
	else:
		wetness = maxf(0.0, wetness - delta / WET_DRY_SEC)

func _advance_rain_schedule(delta: float) -> void:
	if _rain_phase == "manual":
		return
	_rain_phase_t += delta
	match _rain_phase:
		"calm":
			if _rain_phase_t >= _rain_phase_dur:
				_start_rain("ramp", RAIN_RAMP_SEC, _rain_cur, 1.0)
		"ramp":
			if _rain_phase_t >= _rain_phase_dur:
				_start_rain("hold", _rain_rng.randf_range(RAIN_HOLD_MIN, RAIN_HOLD_MAX), 1.0, 1.0)
		"hold":
			if _rain_phase_t >= _rain_phase_dur:
				_start_rain("clear", RAIN_CLEAR_SEC, _rain_cur, 0.0)
		"clear":
			if _rain_phase_t >= _rain_phase_dur:
				_start_rain("calm", _rain_rng.randf_range(RAIN_CALM_MIN, RAIN_CALM_MAX), 0.0, 0.0)
	var k := 0.5
	match _rain_phase:
		"calm":
			k = 0.0
		"hold":
			k = 1.0
		_:
			k = clampf(_rain_phase_t / maxf(0.001, _rain_phase_dur), 0.0, 1.0)
	_rain_cur = lerpf(_rain_from, _rain_to, k)

func _advance_rain_ramp(delta: float) -> void:
	if not _rain_ramping:
		return
	_rain_ramp_t += delta
	var k := clampf(_rain_ramp_t / _rain_ramp_dur, 0.0, 1.0)
	_rain_cur = lerpf(_rain_ramp_from, _rain_ramp_to, k)
	if k >= 1.0:
		_rain_ramping = false
		_start_rain("calm", _rain_rng.randf_range(RAIN_CALM_MIN, RAIN_CALM_MAX), 0.0, 0.0)

func _start_rain(phase: String, dur: float, from: float, to: float) -> void:
	_rain_phase = phase
	_rain_phase_t = 0.0
	_rain_phase_dur = dur
	_rain_from = from
	_rain_to = to
	_rain_cur = from

func _advance_schedule(delta: float) -> void:
	if _phase == "manual":
		return
	_phase_t += delta
	match _phase:
		"calm":
			if _phase_t >= _phase_dur:
				_start("ramp", RAMP_SEC, storm, STORM_PEAK)
		"ramp":
			if _phase_t >= _phase_dur:
				_start("hold", _rng.randf_range(60.0, 90.0), STORM_PEAK, STORM_PEAK)
		"hold":
			if _phase_t >= _phase_dur:
				_start("clear", CLEAR_SEC, storm, 0.0)
		"clear":
			if _phase_t >= _phase_dur:
				_start("calm", _rng.randf_range(360.0, 540.0), storm, 0.0)
	var k := 1.0
	match _phase:
		"calm":
			k = 0.0
		"hold":
			k = 1.0
		_:
			k = clampf(_phase_t / maxf(0.001, _phase_dur), 0.0, 1.0)
	_set_storm(lerpf(_from, _to, k))

func _advance_ramp(delta: float) -> void:
	if not _ramping:
		return
	_ramp_t += delta
	var k := clampf(_ramp_t / _ramp_dur, 0.0, 1.0)
	_set_storm(lerpf(_ramp_from, _ramp_to, k))
	if k >= 1.0:
		_ramping = false
		_start("calm", _rng.randf_range(360.0, 540.0), 0.0, 0.0)

func _start(phase: String, dur: float, from: float, to: float) -> void:
	_phase = phase
	_phase_t = 0.0
	_phase_dur = dur
	_from = from
	_to = to
	if phase == "ramp":
		_gusts = 3
		_gust_t = 0.5

func _set_storm(amount: float) -> void:
	storm = clampf(amount, 0.0, 1.0)
	if absf(storm - _last_emitted) > 0.05:
		_last_emitted = storm
		storm_changed.emit(storm)
	if absf(storm - _applied_storm) >= 0.02 or storm == 0.0 or storm == 1.0:
		_applied_storm = storm
		if _day_night != null:
			_day_night._on_storm(storm)
		for m in _bank_mats:
			m.density = BANK_DENSITY * storm
		for b in _banks:
			b.visible = storm > 0.02

func _find_air() -> void:
	if _world == null:
		return
	var player := _world.get_node_or_null("Player")
	if player == null:
		return
	_player = player
	var holder := player.get_node_or_null("Dust")
	if holder == null:
		return
	for c in holder.get_children():
		if c is GPUParticles3D and not _motes.has(c):
			_motes.append(c)
			_retheme(c)

## The air particles were dressed as dust; the theme is spirit light and mountain mist.
func _retheme(p: GPUParticles3D) -> void:
	if p.draw_pass_1 == null:
		return
	var mat: Material = p.draw_pass_1.material
	if mat is not StandardMaterial3D:
		return
	if mat.vertex_color_use_as_albedo:
		mat.vertex_color_use_as_albedo = false
		mat.albedo_color = VEIL_COL
	else:
		mat.albedo_color = MOTE_COL
		mat.emission_enabled = true
		mat.emission = MOTE_EMISSION
		mat.emission_energy_multiplier = 0.35

func _apply_motes() -> void:
	if _motes.is_empty():
		return
	var ratio := lerpf(DUST_CALM_RATIO, 1.0, storm)
	if absf(ratio - _motes_ratio) < 0.01:
		return
	_motes_ratio = ratio
	var speed := lerpf(1.0, DUST_STORM_SPEED, storm)
	for p in _motes:
		p.amount_ratio = ratio
		p.speed_scale = speed

func _position_rain(focus: Vector3) -> void:
	## Keep the rain volumes in front of the camera, world-aligned so streaks stay vertical
	## while the emitter follows the camera (particles are local_coords = true, so the whole
	## volume travels with it and never falls out of its visibility AABB).
	var fwd := Vector3(0.0, 0.0, -1.0)
	var vp := get_viewport()
	if vp != null:
		var cam := vp.get_camera_3d()
		if cam != null:
			fwd = -cam.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		fwd = Vector3(0.0, 0.0, -1.0)
	fwd = fwd.normalized()
	if _rain != null:
		_rain.global_position = focus + fwd * RAIN_NEAR_LEAD + Vector3(0.0, RAIN_NEAR_LIFT, 0.0)
	if _rain_far != null:
		_rain_far.global_position = focus + fwd * RAIN_FAR_LEAD + Vector3(0.0, RAIN_FAR_LIFT, 0.0)

func _apply_rain() -> void:
	if _rain == null:
		return
	var active := rain > RAIN_ACTIVE
	if _rain.emitting != active:
		_rain.emitting = active
	if _rain_far != null and _rain_far.emitting != active:
		_rain_far.emitting = active
	if active:
		var ratio := clampf(rain, 0.05, 1.0)
		_rain.amount_ratio = ratio
		if _rain_far != null:
			_rain_far.amount_ratio = ratio

func _make_banks() -> void:
	var noise := NoiseTexture3D.new()
	noise.width = 24
	noise.height = 12
	noise.depth = 24
	var fn := FastNoiseLite.new()
	fn.seed = 11
	fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fn.frequency = 0.2
	fn.fractal_octaves = 3
	noise.noise = fn
	noise.normalize = true
	var starts := [Vector3(-35.0, 3.5, -25.0), Vector3(30.0, 3.5, 20.0), Vector3(-5.0, 3.5, 45.0)]
	for i in starts.size():
		var bank := FogVolume.new()
		bank.name = "MistBank%d" % i
		bank.shape = SHAPE_BOX
		bank.size = BANK_SIZE
		var mat := FogMaterial.new()
		mat.albedo = Color(0.56, 0.64, 0.74)
		mat.density = 0.0
		mat.density_texture = noise
		bank.material = mat
		bank.position = starts[i]
		bank.visible = false
		add_child(bank)
		_banks.append(bank)
		_bank_mats.append(mat)

func _make_rain() -> void:
	# Several hundred thin streaks fill the 2-25 m cone in front of the camera: the near
	# layer is dense and short-lived (lifetime 0.7 s, preprocessed full), the far layer is
	# sparser, longer and slightly slower to read as a distant veil.
	_rain = _make_rain_layer("Rain", 2600, 0.70, Vector3(11.0, 7.0, 11.0), 13.0, 18.0,
		0.65, 0.045, 0.38, tint_light(), 0.70)
	_rain_far = _make_rain_layer("RainFar", 1100, 1.0, Vector3(17.0, 9.0, 17.0), 16.0, 23.0,
		0.85, 0.060, 0.30, Color(0.72, 0.80, 0.90, 1.0), 1.0)

func tint_light() -> Color:
	return Color(0.82, 0.89, 0.97, 1.0)

func _make_rain_layer(node_name: String, amount: int, lifetime: float, extents: Vector3,
		speed_min: float, speed_max: float, length: float, width: float, opacity: float,
		tint: Color, preprocess: float) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = node_name
	p.amount = amount
	p.lifetime = lifetime
	p.preprocess = preprocess
	p.emitting = false
	p.local_coords = true
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var fall_dist := speed_max * lifetime + 0.5 * 5.0 * lifetime * lifetime
	var drift := fall_dist * 0.45 + 1.5
	p.visibility_aabb = AABB(
		Vector3(-extents.x - drift, -extents.y - fall_dist - 1.5, -extents.z - drift),
		Vector3(2.0 * (extents.x + drift), 2.0 * extents.y + fall_dist + 3.0, 2.0 * (extents.z + drift)))
	var fall := Vector3(WIND.x * 0.36, -1.0, WIND.z * 0.36).normalized()
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = extents
	pm.direction = fall
	pm.spread = 2.0
	pm.initial_velocity_min = speed_min
	pm.initial_velocity_max = speed_max
	pm.gravity = Vector3(0.0, -5.0, 0.0)
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(1.0, 1.0)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/rain_streak.gdshader")
	mat.set_shader_parameter("fall_dir", fall)
	mat.set_shader_parameter("tint", tint)
	mat.set_shader_parameter("width", width)
	mat.set_shader_parameter("px_width", 0.0017)
	mat.set_shader_parameter("min_width", 0.0035)
	mat.set_shader_parameter("length", length)
	mat.set_shader_parameter("opacity", opacity)
	q.material = mat
	p.draw_pass_1 = q
	add_child(p)
	return p

func _drift_banks(delta: float) -> void:
	if _banks.is_empty():
		return
	for b in _banks:
		b.global_position += WIND * BANK_SPEED * delta
		b.rotation.y += delta * 0.02
		if absf(b.global_position.x) > BANK_WRAP:
			b.global_position.x = fposmod(b.global_position.x + BANK_WRAP, 2.0 * BANK_WRAP) - BANK_WRAP
		if absf(b.global_position.z) > BANK_WRAP:
			b.global_position.z = fposmod(b.global_position.z + BANK_WRAP, 2.0 * BANK_WRAP) - BANK_WRAP

func _gust_tick(delta: float) -> void:
	if _gusts <= 0:
		return
	_gust_t -= delta
	if _gust_t <= 0.0:
		_gusts -= 1
		_gust_t = 1.2
		Game.sfx("gust")