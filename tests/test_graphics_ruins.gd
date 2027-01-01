extends SceneTree
## Graphics: lore-rich ruin shader test. godot [--headless] --path . --script res://tests/test_graphics_ruins.gd

const OLD_UNIFORMS := ["albedo_tex", "normal_tex", "arm_tex", "metres", "rust_metres", "tint", "dust_color", "bump"]
const OLD_INSTANCE_UNIFORMS := ["base_y", "top_y", "shade", "warm"]
const NEW_UNIFORMS := ["moss_strength", "relief_strength", "rain_wetness"]
const NEW_DEFAULTS := {"moss_strength": 1.0, "relief_strength": 1.0, "rain_wetness": 1.0}
const REMOVED_UNIFORMS := ["lightning_scorch", "formation_emission"]

var failures := 0

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _initialize() -> void:
	call_deferred("_run")
	create_timer(60.0).timeout.connect(func():
		push_error("Graphics ruins test timed out")
		quit(1)
	)

func _run() -> void:
	var shader := load("res://shaders/ruin.gdshader") as Shader
	check(shader != null, "shaders/ruin.gdshader loads")
	if shader == null:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	check(shader.get_mode() == Shader.MODE_SPATIAL, "ruin shader is a spatial shader")
	var names := {}
	for u in shader.get_shader_uniform_list():
		names[u["name"]] = true
	var missing_old: Array[String] = []
	for n in OLD_UNIFORMS:
		if not names.has(n):
			missing_old.append(n)
	# instance uniforms are not returned by get_shader_uniform_list: they must stay declared in the code
	var re_inst := RegEx.new()
	for n in OLD_INSTANCE_UNIFORMS:
		re_inst.compile("instance\\s+uniform\\s+\\w+\\s+%s\\b" % n)
		if re_inst.search(shader.code) == null:
			missing_old.append(n)
	check(missing_old.is_empty(), "old uniforms kept, incl. instance uniforms (%s)" % [", ".join(missing_old) if not missing_old.is_empty() else "all 12"])
	var missing_new: Array[String] = []
	for n in NEW_UNIFORMS:
		if not names.has(n):
			missing_new.append(n)
	check(missing_new.is_empty(), "lore uniforms present (%s)" % [", ".join(missing_new) if not missing_new.is_empty() else "all %d" % NEW_UNIFORMS.size()])
	var defaults_ok := true
	for n in NEW_UNIFORMS:
		var re_def := RegEx.new()
		re_def.compile("uniform\\s+float\\s+%s\\s*=\\s*%s" % [n, str(NEW_DEFAULTS[n]).replace(".0", "\\.0")])
		if re_def.search(shader.code) == null:
			defaults_ok = false
	check(defaults_ok, "new lore uniforms declared with their defaults")
	var removed_left: Array[String] = []
	for n in REMOVED_UNIFORMS:
		if names.has(n) or shader.code.contains(n):
			removed_left.append(n)
	check(removed_left.is_empty(), "dead scorch/formation uniforms are deleted (%s)" % (", ".join(removed_left) if not removed_left.is_empty() else "all gone"))
	# compile check: a broken shader yields no usable uniform list and prints SHADER ERROR
	check(names.size() >= OLD_UNIFORMS.size() + NEW_UNIFORMS.size(), "shader exposes %d uniforms (expect >= %d)" % [names.size(), OLD_UNIFORMS.size() + NEW_UNIFORMS.size()])

	var windowed := DisplayServer.get_name() != "headless"
	check(true, "display driver: %s%s" % [DisplayServer.get_name(), "" if windowed else " (headless: shader compile checked, pixels not sampled)"])
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	for i in 5:
		await process_frame
	var ruins := main.get_node_or_null("Ruins")
	check(ruins != null, "world has a Ruins node")
	var ruins_with_material := 0
	var ruin_meshes := 0
	var instance_params_ok := 0
	var wrong_shader: Array[String] = []
	for i in 20:
		var body := ruins.get_node_or_null("Ruin%02d" % i)
		if body == null:
			continue
		for c in body.get_children():
			if not (c is MeshInstance3D):
				continue
			ruin_meshes += 1
			var mi := c as MeshInstance3D
			var mat := mi.material_override as ShaderMaterial
			if mat == null or mat.shader == null or mat.shader.resource_path != "res://shaders/ruin.gdshader":
				wrong_shader.append("Ruin%02d" % i)
				continue
			ruins_with_material += 1
			if mi.get_instance_shader_parameter("top_y") != null and mi.get_instance_shader_parameter("base_y") != null and mi.get_instance_shader_parameter("shade") != null and mi.get_instance_shader_parameter("warm") != null:
				instance_params_ok += 1
	check(ruin_meshes >= 20 and wrong_shader.is_empty(), "all %d ruin meshes use the ruin ShaderMaterial (%s)" % [ruin_meshes, ", ".join(wrong_shader) if not wrong_shader.is_empty() else "ok"])
	check(instance_params_ok == ruin_meshes, "instance uniforms base_y/top_y/shade/warm set on %d/%d ruin meshes" % [instance_params_ok, ruin_meshes])
	var mat0: ShaderMaterial = null
	for i in 20:
		var body := ruins.get_node_or_null("Ruin%02d" % i)
		if body:
			for c in body.get_children():
				if c is MeshInstance3D and c.material_override is ShaderMaterial:
					mat0 = c.material_override
					break
		if mat0:
			break
	# new uniforms stay unset (shader defaults apply; null = shader default)
	if mat0:
		var unset_ok := true
		for n in NEW_UNIFORMS:
			var v = mat0.get_shader_parameter(n)
			if v != null and absf(float(v) - 1.0) > 0.001:
				unset_ok = false
		check(unset_ok, "new lore uniforms left at their shader defaults")
	# render some more frames; any shader compile error shows in the log as SHADER ERROR
	for i in 100:
		await process_frame
	if windowed:
		var img := root.get_viewport().get_texture().get_image()
		var sum := 0.0
		var samples := 0
		var dark := 0
		for y in range(0, img.get_height(), 32):
			for x in range(0, img.get_width(), 32):
				var c := img.get_pixel(x, y)
				var lum := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
				sum += lum
				samples += 1
				if lum > 0.99:
					dark += 1
		var mean := sum / maxf(1.0, float(samples))
		check(mean > 0.05 and mean < 0.9 and dark * 100 / maxi(1, samples) < 5, "rendered frame mean luminance %.2f, near-white %.1f%%" % [mean, 100.0 * dark / maxi(1, samples)])
	main.queue_free()
	await process_frame
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
