class_name DayNight
extends Node
## The living sky. The hour walks the arc: the sun rises in the east and sets in the west,
## and when it is down the moon takes over so night stays a playable moonlit blue. Sun,
## sky, mist and ambient are recomputed at most every REFRESH_SEC or when the hour moves
## by more than REFRESH_HOUR, never per frame.

signal hour_changed(hour: float)          # emitted at most once per in-game minute
signal period_changed(period: String)     # "dawn", "day", "dusk", "night"

@export var day_length_sec := 1200.0      # one full 24 h cycle in real seconds (20 min)
@export var start_hour := 16.5            # the opening view is a golden late afternoon

var hour: float = 16.5                    # 0..24
var paused := false
var rain_factor := 0.0                    # 0..1, dims the sun while weather rains
var preset := "ultra"                     # last quality preset applied to the lighting

## Public hook for the ending cinematic: blends a warm mist/ambient over every computed
## sky refresh, so the warmth persists after the ending while day/night and weather run.
var mist_warmth := 0.0
var mist_warm_color := Color(1.0, 0.76, 0.50)
var mist_warm_energy := 1.5
var mist_ambient_color := Color(0.85, 0.74, 0.58)
var mist_ambient_energy := 0.72

const REFRESH_SEC := 0.1
const REFRESH_HOUR := 0.02
const PEAK_ELEV_DEG := 65.0               # noon elevation
const NOON_HALF_SPAN := 6.5               # hours from noon to sunrise/sunset (5.5 .. 18.5)
const SUN_ENERGY := 2.25
const MOON_ENERGY := 1.20                   # soft moon: readable, clearly darker than day
const AMBIENT_DAY := 0.72
const AMBIENT_NIGHT := 0.84
const DAY_EXPOSURE := 1.05
const NIGHT_EXPOSURE := 1.20
const GOLDEN_BOOST := 2.9                 # warm low sun keeps the 18.3 golden mood lit
const GOLDEN_EXPOSURE := 1.46
const GOLDEN_EL_MAX := 27.0
const RAIN_SUN_DIM := 0.80                # rain leaves the sun at 20 % of its dry energy
const TWILIGHT_ENERGY := 1.55              # warm afterglow key light below the horizon
const TWILIGHT_AMB_ENERGY := 1.20          # dusk is brighter than night, darker than day
const TWILIGHT_EXPOSURE := 1.36
const TWILIGHT_LIGHT_LIFT := 0.26          # lift the afterglow light off the horizon so ground catches it
const TWILIGHT_MOON_HIDE := 0.85           # the moon waits for the afterglow to fade
const AMBIENT_STORM_BOOST := 0.32          # overcast diffuses light: lift fill so the storm reads grey
const EXPOSURE_STORM_BOOST := 0.15
const DAY_AMBIENT_COL := Color(0.60, 0.74, 0.90)
const NIGHT_AMBIENT_COL := Color(0.20, 0.26, 0.42)  # muted moonlit blue-grey (still b > 2r)
const TWILIGHT_AMB_COL := Color(0.56, 0.58, 0.68)   # cool slate ground light, not electric blue
const STORM_AMBIENT_COL := Color(0.54, 0.56, 0.59)  # overcast grey
const TWILIGHT_SUN_COL := Color(1.0, 0.60, 0.42)    # peach-orange afterglow
## Volumetric mist: soft cool blue pooling low, far ridges fade, the 25 m play area
## stays crisp; a mist surge multiplies it.
const FOG_DENSITY := 0.0045
const STORM_FOG_MULT := 4.0
const EXP_FOG_DENSITY := 0.0004           # the old exponential/height fog, lowered
const HEIGHT_FOG_DENSITY := 0.003
const SUN_DAY_COL := Color(1.0, 0.94, 0.85)
const SUN_HORIZON_COL := Color(1.0, 0.70, 0.48)   # warm peach at dawn and dusk
const MOON_COL := Color(0.56, 0.66, 0.90)         # muted blue-grey moon (b > 1.5r)
const MOON_DIR := Vector3(0.3785, 0.7671, -0.5180) # pre-normalised, the moon's direction
## Night sky fill: a shadowless, low cool key from a side angle that follows the active
## camera (camera's flat backward direction turned 35 deg to one side, 15 deg elevation),
## so the vertical stone faces the player is looking at catch a little cool light and read
## as shapes instead of a black mass. Kept modest and paid for by lowering the night
## ambient and exposure so the night image mean stays put; off by day and in storms.
const SKY_FILL_COL := Color(0.50, 0.62, 0.88)     # cool blue-grey (b > 1.5r)
const SKY_FILL_ENERGY := 0.45
const SKY_FILL_SIDE_DEG := 35.0                   # turn off the camera's backward vector
const SKY_FILL_ELEV_DEG := 15.0                   # low side angle, hits vertical faces
const SKY_FILL_DIR := Vector3(0.30, 0.32, 0.90)   # initial aim before a camera is known
const SKY_DAY_TOP := Color(0.30, 0.44, 0.58)
const SKY_DAY_HORIZON := Color(0.74, 0.80, 0.84)
const SKY_DUSK_TOP := Color(0.34, 0.34, 0.46)
const SKY_DUSK_HORIZON := Color(0.96, 0.60, 0.40)
const SKY_NIGHT_TOP := Color(0.018, 0.022, 0.034)
const SKY_NIGHT_HORIZON := Color(0.055, 0.064, 0.086)
const SKY_STORM_TOP := Color(0.50, 0.56, 0.62)
const SKY_STORM_HORIZON := Color(0.60, 0.66, 0.71)
const FOG_DAY_ALBEDO := Color(0.56, 0.64, 0.74)   # cool blue mist, not white
const FOG_STORM_ALBEDO := Color(0.58, 0.60, 0.62)  # overcast grey mist
const FOG_NIGHT_ALBEDO := Color(0.25, 0.29, 0.40) # muted moonlit grey-blue (b > 1.5r)
const FOG_TWILIGHT_ALBEDO := Color(0.54, 0.52, 0.58)  # cool lilac afterglow mist
const FOG_NIGHT_LIGHT := Color(0.20, 0.23, 0.31)  # muted moonlit haze, never bright
const FOG_STORM_LIGHT := Color(0.64, 0.66, 0.69)  # overcast grey haze
const FOG_TWILIGHT_LIGHT := Color(0.72, 0.56, 0.52)  # warm pink afterglow haze

var _env: Environment
var _sun: DirectionalLight3D
var _moon: DirectionalLight3D
var _sky_fill: DirectionalLight3D
var _sky_mat: ShaderMaterial              # gfx-sky's SkyDome material, or null
var _proc_sky: ProceduralSkyMaterial      # fallback sky, or null
var _sky_dome: Variant                    # the SkyDome script, or null
var _storm := 0.0
var _elapsed := 0.0
var _last_hour := -999.0
var _last_emit_min := -1
var _last_period := ""

func _ready() -> void:
	_moon = DirectionalLight3D.new()
	_moon.name = "MoonLight"
	_moon.light_color = MOON_COL
	_moon.light_energy = 0.0
	_moon.shadow_enabled = true
	_moon.directional_shadow_max_distance = 40.0
	_moon.visible = false
	_moon.look_at_from_position(Vector3.ZERO, -MOON_DIR, Vector3.UP)
	get_parent().add_child(_moon)
	_sky_fill = DirectionalLight3D.new()
	_sky_fill.name = "SkyFillLight"
	_sky_fill.light_color = SKY_FILL_COL
	_sky_fill.light_energy = 0.0
	_sky_fill.light_specular = 0.0
	_sky_fill.light_volumetric_fog_energy = 0.15
	_sky_fill.shadow_enabled = false
	_sky_fill.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	_sky_fill.visible = false
	_sky_fill.look_at_from_position(Vector3.ZERO, -SKY_FILL_DIR.normalized(), Vector3.UP)
	get_parent().add_child(_sky_fill)

func _process(delta: float) -> void:
	if _env == null:
		return
	_aim_sky_fill()
	if paused:
		return
	hour += delta * 24.0 / maxf(1.0, day_length_sec)
	if hour >= 24.0:
		hour -= 24.0
		_last_emit_min = -1
	var minute := int(hour * 60.0)
	if minute != _last_emit_min:
		_last_emit_min = minute
		hour_changed.emit(hour)
	_elapsed += delta
	if _elapsed >= REFRESH_SEC or absf(hour - _last_hour) > REFRESH_HOUR:
		_refresh()

func set_hour(h: float) -> void:
	hour = fposmod(h, 24.0)
	hour_changed.emit(hour)
	_last_emit_min = int(hour * 60.0)
	_refresh()

func apply_preset(preset_name: String, options: Dictionary = {}) -> void:
	## Quality hook (same signature as GraphicsOptions.apply_preset). Lighting itself is
	## cheap; the preset is recorded so the settings menu can report the active level.
	var key := preset_name
	if key == "auto" or not ["low", "medium", "high", "ultra"].has(key):
		key = "high"
	preset = key
	_refresh()

func set_mist_warmth(amount: float, fog_color: Color, fog_energy: float, ambient_color: Color, ambient_energy: float) -> void:
	## 0 = normal sky, 1 = fully warm ending mist. Survives _refresh() (day/night, weather).
	mist_warmth = clampf(amount, 0.0, 1.0)
	mist_warm_color = fog_color
	mist_warm_energy = fog_energy
	mist_ambient_color = ambient_color
	mist_ambient_energy = ambient_energy
	_refresh()

func sun_direction() -> Vector3:
	## Unit vector TO the sun. Azimuth turns 15 deg per hour (continuous over 24 h) and is
	## placed so hour 16.5 stands exactly 55 deg left of the start view (yaw 55 in world.gd).
	var el := deg_to_rad(_elevation_deg())
	var th := deg_to_rad(15.0 * hour - 32.5)
	return Vector3(cos(th) * cos(el), sin(el), sin(th) * cos(el))

func is_night() -> bool:
	return _night_factor() > 0.5

func period() -> String:
	var el := _elevation_deg()
	if el >= 10.0:
		return "day"
	if el <= -8.0:
		return "night"
	return "dawn" if hour < 12.0 else "dusk"

func light_level() -> float:
	## 0 (darkest night) .. 1 (noon), for AI/stealth/other teams.
	return clampf(smoothstep(-8.0, 25.0, _elevation_deg()), 0.0, 1.0)

func _bind(world: Node3D, env: Environment, sun: DirectionalLight3D, sky_mat: ShaderMaterial, proc_sky: ProceduralSkyMaterial, sky_dome: Variant) -> void:
	_env = env
	_sun = sun
	_sky_mat = sky_mat
	_proc_sky = proc_sky
	_sky_dome = sky_dome

func _aim_sky_fill() -> void:
	## Turns the fill with the active camera while it is on: direction TO the light is the
	## camera's flat backward vector swung SKY_FILL_SIDE_DEG to one side, at a low elevation.
	if _sky_fill == null or not _sky_fill.visible:
		return
	var back := Vector3(0.0, 0.0, 1.0)
	if is_inside_tree():
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			var b := cam.global_transform.basis.z
			var flat := Vector3(b.x, 0.0, b.z)
			if flat.length_squared() > 0.000001:
				back = flat.normalized()
	var side := back.rotated(Vector3.UP, deg_to_rad(SKY_FILL_SIDE_DEG))
	var elev := deg_to_rad(SKY_FILL_ELEV_DEG)
	var dir := Vector3(side.x * cos(elev), sin(elev), side.z * cos(elev))
	_sky_fill.look_at_from_position(Vector3.ZERO, -dir, Vector3.UP)

func _on_storm(amount: float) -> void:
	_storm = clampf(amount, 0.0, 1.0)
	_refresh()

func set_rain(amount: float) -> void:
	## Rain dimming factor (0..1): 1 leaves the sun at 20 % of dry energy.
	var v := clampf(amount, 0.0, 1.0)
	if absf(v - rain_factor) < 0.001:
		return
	rain_factor = v
	_refresh()

func _elevation_deg() -> float:
	return PEAK_ELEV_DEG * (1.0 - absf(hour - 12.0) / NOON_HALF_SPAN)

func _night_factor() -> float:
	## Cross-fades over about one in-game hour after sunset.
	return 1.0 - smoothstep(-14.0, 0.0, _elevation_deg())

func _twilight_factor(elevation: float) -> float:
	## 0 at the horizon (the golden hour formula owns it), peaking just below the horizon
	## around hour 19-20 (elevation -4..-8) and gone before the deep night (about -13.5).
	return smoothstep(0.0, -6.0, elevation) * (1.0 - smoothstep(-8.0, -13.5, elevation))

func _refresh() -> void:
	if _env == null or _sun == null:
		return
	_elapsed = 0.0
	_last_hour = hour
	var el := _elevation_deg()
	var night := _night_factor()
	var twilight := _twilight_factor(el)
	var dir := sun_direction()
	var sun_fade := smoothstep(0.0, 3.0, el)
	var low_sun := (1.0 - smoothstep(0.0, GOLDEN_EL_MAX, el)) * (1.0 - night)
	var golden := SUN_ENERGY * sun_fade * lerpf(1.0, GOLDEN_BOOST, low_sun)
	var twilight_key := TWILIGHT_ENERGY * twilight
	# overcast storm dimming (1 - 0.65 * storm) applies on top of the full rain dimming, so
	# the direct sun in a tribulation storm stays clearly below plain rain; the grey storm
	# stays readable through the ambient boost, exposure, fog and sky instead.
	var rain_dim := RAIN_SUN_DIM * rain_factor
	var sun_energy := (golden + twilight_key) * (1.0 - 0.65 * _storm) * (1.0 - rain_dim)
	_sun.light_energy = sun_energy
	_sun.light_color = SUN_HORIZON_COL.lerp(SUN_DAY_COL, smoothstep(0.0, 25.0, el)).lerp(TWILIGHT_SUN_COL, twilight)
	_sun.visible = sun_energy > 0.001
	if sun_energy > 0.001:
		var ldir := dir
		if ldir.y < 0.0:
			# afterglow: keep the light's azimuth but lift it off the horizon so the
			# ground and hero catch the warm low light
			ldir = Vector3(ldir.x, lerpf(0.0, TWILIGHT_LIGHT_LIFT, twilight), ldir.z).normalized()
		_sun.look_at_from_position(Vector3.ZERO, -ldir, Vector3.UP)
	var moon_fade := night * (1.0 - TWILIGHT_MOON_HIDE * twilight)
	_moon.light_energy = MOON_ENERGY * moon_fade * (1.0 - 0.5 * _storm)
	_moon.visible = _moon.light_energy > 0.01
	_sky_fill.light_energy = SKY_FILL_ENERGY * night * (1.0 - _storm)
	_sky_fill.visible = _sky_fill.light_energy > 0.005
	_aim_sky_fill()
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_sky_contribution = 0.0
	var amb_col := DAY_AMBIENT_COL.lerp(NIGHT_AMBIENT_COL, night)
	amb_col = amb_col.lerp(TWILIGHT_AMB_COL, twilight)
	amb_col = amb_col.lerp(STORM_AMBIENT_COL, _storm)
	_env.ambient_light_color = amb_col.lerp(mist_ambient_color, mist_warmth)
	var amb_energy := lerpf(AMBIENT_DAY, AMBIENT_NIGHT, night)
	amb_energy = lerpf(amb_energy, TWILIGHT_AMB_ENERGY, twilight)
	amb_energy *= 1.0 + AMBIENT_STORM_BOOST * _storm
	_env.ambient_light_energy = lerpf(amb_energy, mist_ambient_energy, mist_warmth)
	var expo := lerpf(DAY_EXPOSURE, NIGHT_EXPOSURE, night)
	expo = lerpf(expo, maxf(expo, GOLDEN_EXPOSURE), low_sun)
	expo = lerpf(expo, maxf(expo, TWILIGHT_EXPOSURE), twilight)
	expo *= 1.0 + EXPOSURE_STORM_BOOST * _storm
	_env.tonemap_exposure = expo
	_apply_sky(dir, el, night, twilight)
	_apply_fog(el, night, twilight)
	var p := period()
	if p != _last_period:
		_last_period = p
		period_changed.emit(p)

func _apply_sky(dir: Vector3, el: float, night: float, twilight: float) -> void:
	if _sky_mat != null:
		_sky_mat.set_shader_parameter("sun_direction", dir)
		_sky_mat.set_shader_parameter("sun_color", _sun.light_color)
		_sky_mat.set_shader_parameter("sun_energy", clampf(_sun.light_energy / SUN_ENERGY, 0.0, 1.0))
		_sky_mat.set_shader_parameter("night", night)
		_sky_mat.set_shader_parameter("storm", _storm)
		_sky_mat.set_shader_parameter("twilight", twilight)
		_sky_mat.set_shader_parameter("twilight_color", TWILIGHT_SUN_COL)
		_sky_mat.set_shader_parameter("belt_glow", night)  # SkyDome API name; now the moon's glow
		_sky_mat.set_shader_parameter("glare_strength", 1.0)
		_sky_mat.set_shader_parameter("curtain_strength", _storm)
	if _proc_sky != null:
		var dusk := smoothstep(18.0, 2.0, el)
		_proc_sky.sky_horizon_color = _sky_horizon(el)
		_proc_sky.sky_top_color = SKY_DAY_TOP.lerp(SKY_DUSK_TOP, dusk).lerp(SKY_STORM_TOP, _storm).lerp(SKY_NIGHT_TOP, night).lerp(Color(0.10, 0.09, 0.19), twilight)
		_proc_sky.ground_horizon_color = _sky_horizon(el)
		_proc_sky.ground_bottom_color = Color(0.24, 0.20, 0.15).lerp(Color(0.02, 0.03, 0.05), night).lerp(Color(0.14, 0.15, 0.19), twilight)

func _apply_fog(el: float, night: float, twilight: float) -> void:
	# fog light and aerial colour follow the sky horizon, so terrain and far ridges
	# go muted moonlit grey-blue at night and overcast grey in a storm instead of
	# staying bright
	var base := _horizon_color()
	base = base.lerp(FOG_NIGHT_LIGHT, night)
	base = base.lerp(FOG_TWILIGHT_LIGHT, twilight * 0.55)
	base = base.lerp(FOG_STORM_LIGHT, _storm)
	_env.fog_light_color = base.lerp(mist_warm_color, mist_warmth)
	_env.fog_light_energy = lerpf(0.45 * (1.0 + 0.45 * _storm), mist_warm_energy, mist_warmth)
	_env.fog_density = EXP_FOG_DENSITY * (1.0 + 1.5 * _storm)
	_env.fog_height_density = HEIGHT_FOG_DENSITY * (1.0 + 1.5 * _storm)
	_env.volumetric_fog_density = FOG_DENSITY * (1.0 + (STORM_FOG_MULT - 1.0) * _storm)
	var albedo := FOG_DAY_ALBEDO.lerp(FOG_STORM_ALBEDO, _storm)
	albedo = albedo.lerp(FOG_TWILIGHT_ALBEDO, twilight * 0.6)
	_env.volumetric_fog_albedo = albedo.lerp(FOG_NIGHT_ALBEDO, night)

func _sky_horizon(el: float) -> Color:
	var dusk := smoothstep(18.0, 2.0, el)
	var c := SKY_DAY_HORIZON.lerp(SKY_DUSK_HORIZON, dusk)
	c = c.lerp(SKY_STORM_HORIZON, _storm)
	c = c.lerp(SKY_NIGHT_HORIZON, _night_factor())
	return c.lerp(TWILIGHT_SUN_COL.lerp(Color(0.86, 0.44, 0.52), 0.4), _twilight_factor(el))

func _horizon_color() -> Color:
	if _sky_dome != null:
		return _sky_dome.horizon_color(sun_direction(), _storm)
	return _sky_horizon(_elevation_deg())