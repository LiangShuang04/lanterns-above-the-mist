extends SceneTree

var failures := 0

const UNIFORMS := [
	"sun_direction", "sun_color", "sun_energy", "night", "storm",
	"belt_glow", "glare_strength", "curtain_strength", "belt_speed",
	"cloud_noise", "belt_axis",
]

func _initialize() -> void:
	call_deferred("_run")
	create_timer(30.0).timeout.connect(func():
		push_error("Sky test timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func lum(c: Color) -> float:
	return c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722

func _run() -> void:
	# create(): shader material with the right shader and every uniform
	var mat := SkyDome.create()
	check(mat != null and mat.shader != null and mat.shader.resource_path.ends_with("shaders/sky_cultivation.gdshader"), "create(): ShaderMaterial uses sky_cultivation.gdshader")
	var names: Array[String] = []
	for u in mat.shader.get_shader_uniform_list():
		names.append(String(u.name))
	var missing := UNIFORMS.filter(func(n): return not names.has(n))
	check(missing.is_empty(), "uniforms: %d present, missing %s" % [names.size(), str(missing)])
	var noise = mat.get_shader_parameter("cloud_noise")
	check(noise is NoiseTexture2D and noise.seamless and noise.width == 512 and noise.height == 512, "create(): cloud_noise is a seamless 512x512 NoiseTexture2D")

	# install(): sets a new incremental Sky, BG_SKY, radiance 256, returns the material
	var env := Environment.new()
	var installed := SkyDome.install(env)
	check(installed != null and env.sky != null and env.sky.sky_material == installed and env.background_mode == Environment.BG_SKY, "install(): env.sky carries the new material, BG_SKY")
	check(env.sky.process_mode == Sky.PROCESS_MODE_INCREMENTAL and env.sky.radiance_size == Sky.RADIANCE_SIZE_256, "install(): incremental process, radiance 256")

	# horizon_color(): warm pale gold by day, dark jade-blue by night, violet-black by storm
	var day := SkyDome.horizon_color(Vector3(0.0, 0.7, -0.7), 0.0)
	var night := SkyDome.horizon_color(Vector3(0.0, -0.5, -0.86), 0.0)
	var storm := SkyDome.horizon_color(Vector3(0.0, 0.7, -0.7), 1.0)
	check(day.r > day.g and day.g > day.b and lum(day) > 0.4 and lum(day) < 1.4, "horizon_color day: warm gold (r %.2f > g %.2f > b %.2f), luminance %.2f" % [day.r, day.g, day.b, lum(day)])
	check(night.b > night.r and lum(night) < lum(day) and lum(night) < 0.2, "horizon_color night: dark-blue (b %.2f > r %.2f), luminance %.2f < day %.2f" % [night.b, night.r, lum(night), lum(day)])
	check(storm.b > storm.r and storm.r > storm.g and lum(storm) < lum(day) and lum(storm) < 0.2 and storm.b / storm.r > day.b / day.r, "horizon_color storm: violet-black, luminance %.2f < day %.2f, b/r %.2f > %.2f" % [lum(storm), lum(day), storm.b / storm.r, day.b / day.r])

	# 1-frame render with the material: a shader compile error prints SHADER ERROR to the log
	var vp := SubViewport.new()
	vp.size = Vector2i(96, 96)
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 1.0, 0.0)
	cam.rotation_degrees = Vector3(5.0, 0.0, 0.0)
	vp.add_child(cam)
	cam.current = true
	var we := WorldEnvironment.new()
	var render_env := Environment.new()
	render_env.sky = env.sky
	render_env.background_mode = Environment.BG_SKY
	we.environment = render_env
	vp.add_child(we)
	await process_frame
	await process_frame
	await process_frame
	await process_frame
	check(vp.get_texture() != null, "render: 1 frame with the sky material in a SubViewport completed")
	vp.queue_free()
	await process_frame

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
