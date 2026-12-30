extends SceneTree
## Day/night, mist weather and atmosphere checks. Loads the real main scene and the real
## autoloads; the sky shader branch (SkyDome present or not) must both pass.

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Test suite timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
	await process_frame

func _lum(c: Color) -> float:
	return c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	var env: Environment = main.get_node("WorldEnvironment").environment
	var dn: Node = main.get_node_or_null("DayNight")
	var weather: Node = main.get_node_or_null("Weather")
	check(dn != null and weather != null, "DayNight and Weather nodes exist under the world")
	if dn == null or weather == null:
		_finish(main)
		return
	var sun := main.get_node("Sun") as DirectionalLight3D
	var moon := main.get_node_or_null("MoonLight") as DirectionalLight3D
	check(moon != null, "MoonLight exists for the night")
	# the sun walks its arc
	dn.set_hour(12.0)
	check(dn.sun_direction().y > 0.7, "hour 12: the sun stands high (y=%.3f)" % dn.sun_direction().y)
	check(not dn.is_night(), "hour 12 is not night")
	check(dn.period() == "day", "hour 12 is day (period=%s)" % dn.period())
	var day_level: float = dn.light_level()
	var day_fog_lum := _lum(env.fog_light_color)
	dn.set_hour(0.0)
	check(dn.sun_direction().y < 0.0, "hour 0: the sun is below the horizon (y=%.3f)" % dn.sun_direction().y)
	check(dn.is_night(), "hour 0 is night")
	check(dn.period() == "night", "hour 0 is night (period=%s)" % dn.period())
	check(dn.light_level() < 0.35 and day_level > 0.35, "light_level: night %.3f < day %.3f" % [dn.light_level(), day_level])
	check(moon.visible and moon.light_energy > 0.0, "hour 0: MoonLight is visible with energy %.3f" % moon.light_energy)
	check(sun.light_energy <= 0.0 or not sun.visible, "hour 0: the Sun is dark or hidden (energy %.3f, visible %s)" % [sun.light_energy, sun.visible])
	check(_lum(env.fog_light_color) < day_fog_lum * 0.5, "fog light follows the night: luminance %.3f (night) < %.3f (day)" % [_lum(env.fog_light_color), day_fog_lum])
	check(env.volumetric_fog_enabled, "volumetric fog is on")
	# mist surges
	dn.set_hour(16.5)
	var calm_density: float = env.volumetric_fog_density
	var calm_sun: float = sun.light_energy
	var emitted := {"count": 0, "value": -1.0}
	var on_storm := func(a: float):
		emitted.count += 1
		emitted.value = a
	weather.storm_changed.connect(on_storm)
	weather.force(1.0)
	check(weather.storm == 1.0 and weather.is_storm(), "Weather.force(1.0): storm=1.0, is_storm")
	check(emitted.count >= 1 and is_equal_approx(emitted.value, 1.0), "storm_changed emitted (%d, last %.2f)" % [emitted.count, emitted.value])
	check(env.volumetric_fog_density > calm_density * 1.5, "a surge raises the volumetric mist: %.4f -> %.4f" % [calm_density, env.volumetric_fog_density])
	check(sun.light_energy < calm_sun * 0.5, "a surge dims the sun: %.2f -> %.2f" % [calm_sun, sun.light_energy])
	await frames(2)
	var rain: GPUParticles3D = weather.get_node_or_null("Rain")
	check(rain != null and rain.emitting, "rain falls during the surge")
	check(weather.find_children("*", "FogVolume", true, false).size() == 3, "three mist banks drift in the world")
	weather.force(0.0)
	check(weather.storm == 0.0 and not weather.is_storm(), "Weather.force(0.0) clears the surge")
	check(env.volumetric_fog_density <= calm_density * 1.05, "calm mist density returns (%.4f)" % env.volumetric_fog_density)
	await frames(2)
	check(rain != null and not rain.emitting, "rain stops when the surge clears")
	# the hour advances on its own
	dn.paused = false
	dn.day_length_sec = 6.0  # one in-game hour per 0.25 s
	var h0: float = dn.hour
	await frames(30)
	check(dn.hour != h0, "the hour advances when not paused (%.3f -> %.3f)" % [h0, dn.hour])
	# the four periods are all reachable
	dn.paused = true
	var periods := {}
	for h in [6.0, 13.0, 19.2, 23.0]:
		dn.set_hour(h)
		periods[dn.period()] = true
	check(periods.has("dawn") and periods.has("day") and periods.has("dusk") and periods.has("night"), "period() visits dawn/day/dusk/night: %s" % [periods.keys()])
	# the sky shader (when SkyDome is installed) carries its uniforms
	var sky_mat: Material = env.sky.sky_material
	if sky_mat is ShaderMaterial:
		var names := PackedStringArray()
		for u in sky_mat.shader.get_shader_uniform_list():
			names.append(u.name)
		check(names.has("sun_direction") and names.has("night") and names.has("storm"), "sky shader carries sun_direction/night/storm uniforms")
	else:
		check(true, "no SkyDome shader in this worktree (procedural sky fallback), uniforms checked when it lands")
	_finish(main)

func _finish(main: Node3D) -> void:
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)