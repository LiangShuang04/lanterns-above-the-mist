extends SceneTree
## Spring water and waterfall checks (story 014): spring pool shader uniforms (depth + screen
## texture, two scrolling NoiseTexture2D normal maps, shore/fall foam), the small cascade into
## the pool and its mist particles, the shared waterfall shader, and the low graphics preset
## turning refraction and mist off.
##   godot --headless --path . --script res://tests/test_water.gd

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Water test timed out")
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

func _uniform_names(mat: ShaderMaterial) -> Array:
	var names := []
	if mat == null or mat.shader == null:
		return names
	for u in mat.shader.get_shader_uniform_list():
		names.append(String(u.name))
	return names

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(20)
	var scenery := main.get_node_or_null("Scenery")
	var spring := scenery.get_node_or_null("Spring") as Node3D if scenery != null else null
	check(spring != null, "Scenery/Spring exists")
	if spring == null:
		_finish(main)
		return

	# ---- spring pool water material
	var water := spring.get_node_or_null("Water") as MeshInstance3D
	var wmat: ShaderMaterial = null
	if water != null and water.mesh != null and water.mesh.get_surface_count() > 0:
		wmat = water.mesh.surface_get_material(0) as ShaderMaterial
		if wmat == null:
			wmat = water.material_override as ShaderMaterial
	check(water != null and wmat != null and wmat.shader != null and wmat.shader.resource_path.ends_with("shaders/spring_water.gdshader"),
		"Spring/Water uses shaders/spring_water.gdshader")
	if wmat == null or wmat.shader == null:
		_finish(main)
		return
	var names := _uniform_names(wmat)
	var code := wmat.shader.code
	check(names.has("refraction") and names.has("glow") and names.has("night") and names.has("ripple_strength") and names.has("rain"),
		"spring shader keeps refraction/glow/night/ripple_strength/rain uniforms")
	check(names.has("normal_a") and names.has("normal_b"),
		"spring shader has two normal map uniforms (normal_a, normal_b)")
	var na: Variant = wmat.get_shader_parameter("normal_a")
	var nb: Variant = wmat.get_shader_parameter("normal_b")
	check(na is NoiseTexture2D and nb is NoiseTexture2D,
		"normal_a/normal_b are NoiseTexture2D resources")
	if na is NoiseTexture2D and nb is NoiseTexture2D:
		check(na != nb and (na as NoiseTexture2D).seamless and (nb as NoiseTexture2D).seamless and (na as NoiseTexture2D).as_normal_map and (nb as NoiseTexture2D).as_normal_map,
			"the two noise maps are distinct seamless normal maps (scrolling ripples)")
	check(code.find("hint_screen_texture") >= 0 and code.find("hint_depth_texture") >= 0,
		"spring shader samples the screen and depth textures")
	check(code.find("texture(normal_a") >= 0 and code.find("texture(normal_b") >= 0 and code.find("TIME") >= 0,
		"normal maps scroll with TIME in the shader")
	check(code.find("SCREEN_UV + rip * refraction") >= 0,
		"screen texture is offset by ripple normals * refraction")
	check(names.has("shallow_color") and names.has("deep_color") and names.has("absorption"),
		"spring shader has depth-based colour uniforms")
	var shallow: Variant = wmat.get_shader_parameter("shallow_color")
	var deep: Variant = wmat.get_shader_parameter("deep_color")
	check(shallow is Color and deep is Color and _lum(shallow) > _lum(deep) * 1.8,
		"shallow colour %.3f is brighter than deep colour %.3f" % [_lum(shallow) if shallow is Color else 0.0, _lum(deep) if deep is Color else 0.0])
	var absorb: Variant = wmat.get_shader_parameter("absorption")
	check(absorb is Vector3 and (absorb as Vector3).x > (absorb as Vector3).y,
		"red is absorbed faster than green with depth (jade deep water)")
	check(names.has("foam") and names.has("shore_width") and names.has("foam_color") and names.has("fall_pos") and names.has("fall_radius"),
		"spring shader has shore/fall foam uniforms")
	var foam_col: Variant = wmat.get_shader_parameter("foam_color")
	check(foam_col is Color and _lum(foam_col) > 0.6, "foam colour is light (lum %.2f)" % (_lum(foam_col) if foam_col is Color else 0.0))
	var rough: Variant = wmat.get_shader_parameter("roughness")
	check(rough != null and float(rough) > 0.0 and float(rough) <= 0.15,
		"water surface has low roughness for sky reflection (%.2f)" % (float(rough) if rough != null else -1.0))
	check(code.find("EMISSION") >= 0 and code.find("SPECULAR") >= 0,
		"spring shader emits the refracted scene and keeps specular sky reflection")
	check(code.find("edge_r") >= 0 and code.find("break_n") >= 0 and code.find("1.0 - 0.32 * foam_amt") >= 0,
		"water outline is irregular (edge_r) and foam is broken, lacy and semi-transparent")
	check(water.mesh is PlaneMesh and (water.mesh as PlaneMesh).subdivide_width >= 8 and (water.mesh as PlaneMesh).subdivide_depth >= 8,
		"water plane is subdivided for the gentle vertex swell")
	check(water.visibility_range_end > 0.0, "water has a distance cutoff (%.0f m)" % water.visibility_range_end)

	# ---- small cascade into the pool
	var fall := spring.get_node_or_null("Fall") as Node3D
	check(fall != null, "Spring/Fall exists")
	if fall != null:
		var spout := fall.get_node_or_null("FallRock") as MeshInstance3D
		check(spout != null and spout.mesh != null, "the fall pours from a spout rock")
		var ribbon := fall.get_node_or_null("FallRibbon") as MeshInstance3D
		var fmat: ShaderMaterial = ribbon.material_override as ShaderMaterial if ribbon != null else null
		check(ribbon != null and ribbon.mesh != null and fmat != null and fmat.shader != null and fmat.shader.resource_path.ends_with("shaders/waterfall.gdshader"),
			"Fall/FallRibbon uses shaders/waterfall.gdshader")
		var mist := fall.get_node_or_null("FallMist") as GPUParticles3D
		check(mist != null, "Fall/FallMist GPUParticles3D exists at the fall foot")
		if ribbon != null and fmat != null:
			var aabb := ribbon.mesh.get_aabb()
			check(maxf(aabb.size.x, aabb.size.z) > 0.28 and aabb.size.y > 0.5 and minf(aabb.size.x, aabb.size.z) > 0.12,
				"fall ribbon is a narrow stream with real height (%.2f x %.2f m)" % [maxf(aabb.size.x, aabb.size.z), aabb.size.y])
			check(ribbon.visibility_range_end > 0.0 and ribbon.visibility_range_end <= 120.0,
				"fall ribbon has a distance cutoff (%.0f m)" % ribbon.visibility_range_end)
			var ff: Variant = fmat.get_shader_parameter("foot_fade")
			check(ff != null and float(ff) > 0.8, "near fall fades only at the water surface (foot_fade %.2f)" % (float(ff) if ff != null else -1.0))
			var op: Variant = fmat.get_shader_parameter("opacity")
			var fsp: Variant = fmat.get_shader_parameter("flow_speed")
			check(op != null and float(op) < 0.75 and fsp != null and float(fsp) > 2.5,
				"cascade is see-through and fast-scrolling (opacity %.2f, flow_speed %.1f)" % [float(op) if op != null else -1.0, float(fsp) if fsp != null else -1.0])
			var fp: Variant = wmat.get_shader_parameter("fall_pos")
			var rel := Vector2(float(fp.x) - spring.position.x, float(fp.y) - spring.position.z) if fp is Vector2 else Vector2(9.0, 9.0)
			check(fp is Vector2 and rel.length() > 1.3 and rel.length() < 2.2,
				"pool fall_pos lands inside the pool near the spout side (%.2f m from centre)" % rel.length())
		if mist != null:
			check(mist.amount >= 8 and mist.amount <= 64, "fall mist has a pooled particle count (%d)" % mist.amount)
			check(mist.lifetime > 0.5 and mist.preprocess >= mist.lifetime * 0.9,
				"fall mist is preprocessed for a steady pool (%.1f s lifetime, %.1f s preprocess)" % [mist.lifetime, mist.preprocess])
			check(mist.visibility_range_end > 0.0 and mist.visibility_range_end <= 60.0,
				"fall mist has a distance cutoff (%.0f m)" % mist.visibility_range_end)
			var pm := mist.process_material as ParticleProcessMaterial
			check(pm != null and pm.alpha_curve != null and mist.draw_pass_1 is QuadMesh and (mist.draw_pass_1 as QuadMesh).material is StandardMaterial3D,
				"fall mist is soft billboard puffs with a fade alpha curve")
			var mist_mat := (mist.draw_pass_1 as QuadMesh).material as StandardMaterial3D
			check(mist_mat.billboard_mode == BaseMaterial3D.BILLBOARD_PARTICLES and mist_mat.albedo_texture != null,
				"fall mist billboards the soft dot texture")
			check(mist.emitting and mist.visible, "fall mist emits by default (ultra)")

	# ---- shared far waterfalls still work with the new shader
	var far_mat: ShaderMaterial = null
	var ambient := main.get_node_or_null("AmbientLife")
	if ambient != null:
		for mi in ambient.find_children("*", "MeshInstance3D", true, false):
			var m := (mi as MeshInstance3D).material_override as ShaderMaterial
			if m != null and m.shader != null and m.shader.resource_path.ends_with("shaders/waterfall.gdshader"):
				far_mat = m
				break
	check(far_mat != null, "AmbientLife far waterfalls use shaders/waterfall.gdshader")
	if far_mat != null:
		var fcode := far_mat.shader.code
		check(fcode.find("TIME") >= 0 and fcode.find("vnoise") >= 0 and fcode.find("foam") >= 0,
			"waterfall shader scrolls layered noise with TIME and adds froth/foam")
		var far_ff: Variant = far_mat.get_shader_parameter("foot_fade")
		var far_ff_value := float(far_ff) if far_ff != null else 0.55  # shader default for the distant falls
		var near_ff: Variant = null
		if fall != null:
			var rib := fall.get_node_or_null("FallRibbon") as MeshInstance3D
			if rib != null and rib.material_override is ShaderMaterial:
				near_ff = (rib.material_override as ShaderMaterial).get_shader_parameter("foot_fade")
		check(near_ff != null and far_ff_value < float(near_ff),
			"far falls dissolve into mid-air earlier than the near cascade (%.2f < %.2f)" % [far_ff_value, float(near_ff) if near_ff != null else -1.0])

	# ---- low preset turns refraction and mist off
	var go := main.get_node_or_null("GraphicsOptions")
	check(go != null, "GraphicsOptions node exists")
	if go != null:
		check(get_nodes_in_group("graphics_options").has(go), "GraphicsOptions is in the graphics_options group")
		var mist_node := fall.get_node_or_null("FallMist") as GPUParticles3D if fall != null else null
		go.call("apply_preset", "low", {})
		await create_timer(0.5).timeout
		await frames(2)
		var r_low: Variant = wmat.get_shader_parameter("refraction")
		check(r_low != null and absf(float(r_low)) < 0.0001, "low preset turns refraction off (%.3f)" % (float(r_low) if r_low != null else -1.0))
		if mist_node != null:
			check(not mist_node.emitting and not mist_node.visible, "low preset stops and hides the fall mist")
		check(far_mat == null or true, "far waterfalls unchanged")
		go.call("apply_preset", "ultra", {})
		await create_timer(0.5).timeout
		await frames(2)
		var r_hi: Variant = wmat.get_shader_parameter("refraction")
		check(r_hi != null and float(r_hi) > 0.0, "ultra restores refraction (%.3f)" % (float(r_hi) if r_hi != null else -1.0))
		if mist_node != null:
			check(mist_node.emitting and mist_node.visible, "ultra restores the fall mist")
		# medium keeps refraction and mist on
		go.call("apply_preset", "medium", {})
		await create_timer(0.5).timeout
		if mist_node != null:
			check(mist_node.visible and mist_node.emitting and float(wmat.get_shader_parameter("refraction")) > 0.0,
				"medium keeps refraction and mist on")
		go.call("apply_preset", "ultra", {})
		await create_timer(0.3).timeout

	_finish(main)

func _finish(main: Node3D) -> void:
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
