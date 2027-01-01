extends SceneTree
## Light story checks: golden dusk afterglow, muted moonlit night, readable grey storm,
## day shadow detail and the lighting quality hook. Loads the real main scene.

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

func _sat(c: Color) -> float:
	var hi := maxf(c.r, maxf(c.g, c.b))
	var lo := minf(c.r, minf(c.g, c.b))
	return (hi - lo) / maxf(hi, 0.0001)

func _irradiance(env: Environment, sun: DirectionalLight3D, moon: DirectionalLight3D) -> float:
	## Rough incident light estimate: ambient plus the direct lights weighted by their
	## elevation, times exposure. Used to compare dusk / night / day ordering.
	var total := env.ambient_light_energy * _lum(env.ambient_light_color)
	if sun.visible and sun.light_energy > 0.0:
		var to_sun := sun.global_transform.basis.z
		total += sun.light_energy * _lum(sun.light_color) * maxf(0.0, to_sun.y)
	if moon.visible and moon.light_energy > 0.0:
		var to_moon := moon.global_transform.basis.z
		total += moon.light_energy * _lum(moon.light_color) * maxf(0.0, to_moon.y)
	return env.tonemap_exposure * total

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(30)
	var env: Environment = main.get_node("WorldEnvironment").environment
	var dn: Node = main.get_node_or_null("DayNight")
	var weather: Node = main.get_node_or_null("Weather")
	var sun := main.get_node("Sun") as DirectionalLight3D
	var moon := main.get_node_or_null("MoonLight") as DirectionalLight3D
	var fill := main.get_node_or_null("SkyFillLight") as DirectionalLight3D
	check(dn != null and weather != null and moon != null, "DayNight, Weather and MoonLight exist")
	check(fill != null, "SkyFillLight exists for the night sky fill")
	if dn == null or weather == null or moon == null or fill == null:
		_finish(main)
		return
	dn.paused = true
	weather.set_process(false)
	weather.force(0.0)

	# ---- day 13h: shadows keep detail, no blown whites setup
	dn.set_hour(13.0)
	var day_sun := sun.light_energy
	var day_expo := env.tonemap_exposure
	var day_irr := _irradiance(env, sun, moon)
	check(env.tonemap_agx_contrast <= 1.3, "day: AgX contrast is gentle so shadows keep detail (%.2f)" % env.tonemap_agx_contrast)
	check(env.adjustment_contrast <= 1.05, "day: colour-grade contrast is gentle (%.2f)" % env.adjustment_contrast)
	check(env.ssil_enabled and env.ssil_intensity >= 0.9, "day: SSIL bounce fills the shadows (intensity %.2f)" % env.ssil_intensity)
	check(env.ssao_enabled and env.ssao_intensity <= 2.5 and env.ssao_power <= 1.5, "day: SSAO is soft, not crushing (intensity %.2f, power %.2f)" % [env.ssao_intensity, env.ssao_power])
	check(env.ambient_light_energy >= 0.70, "day: ambient fill keeps shadow detail (%.2f)" % env.ambient_light_energy)
	check(env.tonemap_exposure <= 1.1, "day: exposure stays at the lowered value (%.2f)" % env.tonemap_exposure)
	check(day_sun <= 2.6 and day_sun >= 1.8, "day: sun energy is balanced (%.2f)" % day_sun)
	check(not fill.visible and fill.light_energy <= 0.005, "day: night sky fill is off (%.2f)" % fill.light_energy)

	# ---- dusk 19.2: warm afterglow, cool-but-not-blue ground light
	dn.set_hour(19.2)
	var dusk_sun_energy := sun.light_energy
	var dusk_sun_col := sun.light_color
	var dusk_amb_col := env.ambient_light_color
	var dusk_amb_energy := env.ambient_light_energy
	var dusk_fog_col := env.fog_light_color
	var dusk_irr := _irradiance(env, sun, moon)
	check(dn.period() == "dusk" and not dn.is_night(), "19.2h: period dusk, not night (%s)" % dn.period())
	check(sun.visible and dusk_sun_energy >= 1.0, "19.2h: warm afterglow key light is on (%.2f)" % dusk_sun_energy)
	check(dusk_sun_col.r > dusk_sun_col.g and dusk_sun_col.g > dusk_sun_col.b and dusk_sun_col.r > dusk_sun_col.b * 1.4, "19.2h: afterglow light is warm orange/peach (%.2f %.2f %.2f)" % [dusk_sun_col.r, dusk_sun_col.g, dusk_sun_col.b])
	check(dusk_amb_col.b > dusk_amb_col.r and dusk_amb_col.b < dusk_amb_col.r * 1.7, "19.2h: ground light is cool but not electric blue (r %.2f b %.2f, ratio %.2f)" % [dusk_amb_col.r, dusk_amb_col.b, dusk_amb_col.b / maxf(dusk_amb_col.r, 0.001)])
	check(_sat(dusk_amb_col) < 0.35, "19.2h: dusk ambient is muted (saturation %.2f)" % _sat(dusk_amb_col))
	check(dusk_amb_energy >= 1.0, "19.2h: afterglow fill is strong (%.2f)" % dusk_amb_energy)
	check(dusk_fog_col.r > dusk_fog_col.b, "19.2h: dusk mist carries warm pink haze (%.2f %.2f %.2f)" % [dusk_fog_col.r, dusk_fog_col.g, dusk_fog_col.b])
	var dusk_sky: Material = env.sky.sky_material
	var dusk_tw_ok := true
	if dusk_sky is ShaderMaterial:
		var sm := dusk_sky as ShaderMaterial
		var tw: Variant = sm.get_shader_parameter("twilight")
		dusk_tw_ok = tw != null and float(tw) > 0.9
	check(dusk_tw_ok, "19.2h: sky shader receives the twilight afterglow")
	check(dusk_irr > 0.5 * day_irr and dusk_irr < day_irr, "19.2h: afterglow is lit, darker than day, not a black dusk (%.2f vs day %.2f)" % [dusk_irr, day_irr])

	# ---- night 23.5: muted moonlit blue-grey, readable, clearly darker than day
	dn.set_hour(23.5)
	var night_amb_col := env.ambient_light_color
	var night_amb_energy := env.ambient_light_energy
	var night_moon_col := moon.light_color
	var night_moon_energy := moon.light_energy
	var night_fog_alb := env.volumetric_fog_albedo
	var night_irr := _irradiance(env, sun, moon)
	check(dn.is_night() and dn.period() == "night", "23.5h: is_night true, period night (%s)" % dn.period())
	check(night_amb_col.b > night_amb_col.r * 2.0 and night_amb_col.b <= night_amb_col.r * 2.6, "23.5h: night ambient is blue-grey, not electric blue (b/r %.2f)" % (night_amb_col.b / maxf(night_amb_col.r, 0.001)))
	check(_sat(night_amb_col) < 0.60, "23.5h: night ambient is muted (saturation %.2f)" % _sat(night_amb_col))
	check(night_moon_col.b > night_moon_col.r * 1.5 and night_moon_col.b <= night_moon_col.r * 2.0, "23.5h: moonlight is muted cool grey-blue (b/r %.2f)" % (night_moon_col.b / maxf(night_moon_col.r, 0.001)))
	check(night_moon_energy >= 1.0 and night_moon_energy <= 1.6, "23.5h: moon is readable without flooding the night (%.2f)" % night_moon_energy)
	check(night_amb_energy >= 0.8 and night_amb_col.b > night_amb_col.r * 2.0, "23.5h: ambient fill keeps ground and hero readable (%.2f)" % night_amb_energy)
	check(night_fog_alb.b > night_fog_alb.r * 1.5 and night_fog_alb.b <= night_fog_alb.r * 2.0, "23.5h: night mist is muted grey-blue (b/r %.2f)" % (night_fog_alb.b / maxf(night_fog_alb.r, 0.001)))
	check(night_amb_energy > 0.72 and env.tonemap_exposure > day_expo, "23.5h: night keeps the existing ambient/exposure contract (amb %.2f, expo %.2f > %.2f)" % [night_amb_energy, env.tonemap_exposure, day_expo])
	check(night_irr < day_irr * 0.7, "23.5h: night is clearly darker than day (%.2f vs %.2f)" % [night_irr, day_irr])
	check(night_irr < dusk_irr, "23.5h: night is darker than the dusk afterglow (%.2f vs %.2f)" % [night_irr, dusk_irr])
	# ---- night 23.5: weak cool sky fill from a low side angle so big stones read as shapes
	var fill_to_light := fill.global_transform.basis.z
	var fill_horiz := Vector2(fill_to_light.x, fill_to_light.z).length()
	check(fill.visible and fill.light_energy >= 0.30 and fill.light_energy <= 0.60, "23.5h: sky fill is on (%.2f)" % fill.light_energy)
	check(not fill.shadow_enabled, "23.5h: sky fill casts no shadows (cheap, reaches moon-shadowed flanks)")
	check(fill_to_light.y >= 0.10 and fill_to_light.y <= 0.50 and fill_horiz > fill_to_light.y * 1.5, "23.5h: sky fill is a low side angle that hits vertical faces (dir y %.2f horiz %.2f)" % [fill_to_light.y, fill_horiz])
	check(fill.light_color.b > fill.light_color.r * 1.3 and _sat(fill.light_color) < 0.6, "23.5h: sky fill is muted cool blue-grey (b/r %.2f sat %.2f)" % [fill.light_color.b / maxf(fill.light_color.r, 0.001), _sat(fill.light_color)])
	check(fill.light_specular <= 0.01 and fill.light_volumetric_fog_energy <= 0.25, "23.5h: sky fill adds no hot specular or fog bloom (spec %.2f fog %.2f)" % [fill.light_specular, fill.light_volumetric_fog_energy])
	# the fill turns with the active camera: light-to-camera-backward stays a 30-45 deg side angle
	var original_cam := root.get_viewport().get_camera_3d()
	var probe := Camera3D.new()
	root.add_child(probe)
	probe.global_position = Vector3(0.0, 4.0, 8.0)
	probe.current = true
	for yaw_deg in [0.0, 120.0]:
		probe.global_rotation = Vector3(0.0, deg_to_rad(yaw_deg), 0.0)
		await process_frame
		var to_l := fill.global_transform.basis.z
		var flat_l := Vector2(to_l.x, to_l.z).normalized()
		var cam_back := probe.global_transform.basis.z
		var flat_c := Vector2(cam_back.x, cam_back.z).normalized()
		var side_ang := rad_to_deg(acos(clampf(flat_l.dot(flat_c), -1.0, 1.0)))
		check(to_l.y > 0.1 and side_ang >= 30.0 and side_ang <= 45.0, "23.5h: sky fill follows the camera at yaw %d (side angle %.1f deg, dir y %.2f)" % [int(yaw_deg), side_ang, to_l.y])
	probe.current = false
	if original_cam != null:
		original_cam.current = true
	probe.queue_free()
	await process_frame
	# a night storm turns the fill off
	weather.force(1.0)
	check(not fill.visible and fill.light_energy <= 0.005, "23.5h: night storm turns the sky fill off (%.2f)" % fill.light_energy)
	weather.force(0.0)
	dn.set_hour(23.5)
	check(fill.visible and fill.light_energy > 0.05, "23.5h: sky fill returns after the night storm (%.2f)" % fill.light_energy)
	# dusk and night read as two different looks
	var night_amb_col_saved := night_amb_col
	dn.set_hour(19.2)
	var dusk2_col := env.ambient_light_color
	check(dusk2_col.r > night_amb_col_saved.r * 1.8 and dusk2_col.r / maxf(dusk2_col.b, 0.001) > night_amb_col_saved.r / maxf(night_amb_col_saved.b, 0.001) * 1.5, "19.2h and 23.5h are clearly different looks (dusk r/b %.2f vs night r/b %.2f)" % [dusk2_col.r / maxf(dusk2_col.b, 0.001), night_amb_col_saved.r / maxf(night_amb_col_saved.b, 0.001)])
	if dusk_sky is ShaderMaterial:
		var sm2 := dusk_sky as ShaderMaterial
		dn.set_hour(23.5)
		var ntw: Variant = sm2.get_shader_parameter("twilight")
		var nn: Variant = sm2.get_shader_parameter("night")
		check(ntw != null and float(ntw) < 0.01 and nn != null and float(nn) > 0.99, "23.5h: sky is full night with no twilight glow")

	# ---- storm at 16.5: overcast grey, readable
	dn.set_hour(16.5)
	weather.force(0.0)
	var calm_sun := sun.light_energy
	var calm_fog_light := env.fog_light_color
	var calm_fog_den := env.volumetric_fog_density
	var calm_amb_e := env.ambient_light_energy
	weather.force(1.0)
	var storm_sun_e := sun.light_energy
	var storm_col := env.ambient_light_color
	var storm_fog_col := env.fog_light_color
	var storm_fog_e := env.fog_light_energy
	check(storm_sun_e > calm_sun * 0.15 and storm_sun_e < calm_sun * 0.5, "storm: overcast sun is dimmed but still lights the scene (%.2f of %.2f)" % [storm_sun_e, calm_sun])
	check(not fill.visible and fill.light_energy <= 0.005, "storm: day storm keeps the night sky fill off (%.2f)" % fill.light_energy)
	check(_sat(storm_col) < 0.12 and _lum(storm_col) > 0.40, "storm: ambient is neutral overcast grey (r %.2f g %.2f b %.2f)" % [storm_col.r, storm_col.g, storm_col.b])
	check(env.ambient_light_energy > calm_amb_e * 1.2, "storm: diffuse ambient is lifted so the storm reads grey (%.2f > %.2f)" % [env.ambient_light_energy, calm_amb_e])
	check(_sat(storm_fog_col) < 0.12 and _lum(storm_fog_col) > 0.45, "storm: fog light is overcast grey (r %.2f g %.2f b %.2f)" % [storm_fog_col.r, storm_fog_col.g, storm_fog_col.b])
	check(storm_fog_e > 0.55, "storm: grey haze is lit (fog light energy %.2f)" % storm_fog_e)
	check(env.volumetric_fog_density > calm_fog_den * 1.5 and env.volumetric_fog_density <= 0.025, "storm: mist thickens but does not swallow the scene (%.4f)" % env.volumetric_fog_density)
	check(env.tonemap_exposure > 1.1, "storm: exposure lifts the overcast (%.2f)" % env.tonemap_exposure)
	var storm_sky: Material = env.sky.sky_material
	if storm_sky is ShaderMaterial:
		var ssm := storm_sky as ShaderMaterial
		var stv: Variant = ssm.get_shader_parameter("storm")
		var twv: Variant = ssm.get_shader_parameter("twilight")
		check(stv != null and float(stv) > 0.99 and twv != null and float(twv) < 0.01, "storm: sky shader receives storm=1, twilight=0")
	var storm_irr := _irradiance(env, sun, moon)
	weather.force(0.0)
	dn.set_hour(16.5)
	var day165_irr := _irradiance(env, sun, moon)
	check(storm_irr > day165_irr * 0.35 and storm_irr < day165_irr * 0.75, "storm: grey overcast, between night and day (%.2f vs day %.2f)" % [storm_irr, day165_irr])

	# ---- lighting quality hook (same signature as GraphicsOptions.apply_preset)
	check(dn.has_method("apply_preset"), "DayNight exposes apply_preset(preset, options)")
	if dn.has_method("apply_preset"):
		dn.apply_preset("low", {"unknown_key": 1})
		check(dn.preset == "low", "apply_preset records low")
		dn.apply_preset("auto", {})
		check(dn.preset == "high", "apply_preset resolves auto to high")
		dn.apply_preset("ultra", {})
		check(dn.preset == "ultra", "apply_preset restores ultra")
	var group := get_nodes_in_group("graphics_options")
	var go := main.get_node_or_null("GraphicsOptions")
	check(go != null and go.is_in_group("graphics_options") and go.has_method("apply_preset"), "GraphicsOptions node is in the graphics_options group with apply_preset (group size %d)" % group.size())
	_finish(main)

func _finish(main: Node3D) -> void:
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
