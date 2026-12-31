extends SceneTree
## Grass field checks: the GrassField node is installed, joins graphics_options, exposes
## apply_preset, covers only grass / forest floor control layers, excludes paving, ruins,
## the spirit spring and steep slopes, has uneven density and distance fade parameters,
## blade heights of 0.15..0.45 m, and presets low (off) -> medium -> high -> ultra (densest).
## Never writes inside res://.

const GrassFieldScript := preload("res://scripts/graphics/grass_field.gd")

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Grass test timed out")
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

func _run() -> void:
	var main := load("res://scenes/main.tscn").instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(10)
	var terrain := main.get_node_or_null("Terrain") as Terrain3D
	var data: Terrain3DData = terrain.data if terrain != null else null
	var grass := main.get_node_or_null("GrassField") as Node
	check(grass != null, "GrassField node is installed under the world")
	if grass == null or terrain == null or data == null:
		_finish()
		return

	check(grass.is_in_group("graphics_options"), "GrassField joins group graphics_options")
	check(grass.has_method("apply_preset"), "GrassField exposes apply_preset(preset, options)")
	check(main.get_tree().get_nodes_in_group("graphics_options").size() >= 2, "graphics_options group has GrassField and GraphicsOptions")

	var nodes: Array = grass.get("particle_nodes")
	check(nodes != null and nodes.size() == 9, "3x3 particle grid exists (%d nodes)" % (nodes.size() if nodes != null else 0))
	check(nodes != null and nodes.size() > 0 and nodes[0] is GPUParticles3D, "grid nodes are GPUParticles3D")
	var pm := grass.get("process_material") as ShaderMaterial
	check(pm != null and pm.shader != null and pm.shader.resource_path == GrassFieldScript.PROCESS_SHADER, "process material uses shaders/grass_field_particles.gdshader")
	var blade := grass.get("mesh_material_override") as ShaderMaterial
	check(blade != null and blade.shader != null and blade.shader.resource_path == GrassFieldScript.BLADE_SHADER, "blade material uses shaders/grass_field.gdshader")
	var mesh := grass.get("mesh") as Mesh
	check(mesh != null and mesh.get_surface_count() >= 1 and mesh.get_faces().size() > 0, "tuft mesh built with blades")
	check(mesh != null and mesh.get_faces().size() == GrassFieldScript.BLADES_PER_TUFT * 9, "tuft mesh has %d blades x 3 tris (%d verts)" % [GrassFieldScript.BLADES_PER_TUFT, mesh.get_faces().size() if mesh != null else 0])
	check(GrassFieldScript.BLADE_WIDTH <= 0.012, "blades are thin (%.3f m wide)" % GrassFieldScript.BLADE_WIDTH)
	if nodes != null and nodes.size() > 0 and nodes[0] is GPUParticles3D:
		var first := nodes[0] as GPUParticles3D
		check(first.draw_pass_1 == mesh, "particle nodes draw the tuft mesh")
		check(first.cast_shadow == GeometryInstance3D.ShadowCastingSetting.SHADOW_CASTING_SETTING_OFF, "grass casts no shadows")
		check(first.custom_aabb.size.x >= 32.0 and first.custom_aabb.size.z >= 32.0, "custom AABB covers the cell (%.1f x %.1f)" % [first.custom_aabb.size.x, first.custom_aabb.size.z])
	var cam := root.get_viewport().get_camera_3d()
	if cam != null and nodes != null and nodes.size() > 0 and nodes[0] is GPUParticles3D:
		var nearest := INF
		for n in nodes:
			var p: Vector3 = (n as GPUParticles3D).global_position
			nearest = minf(nearest, Vector2(p.x - cam.global_position.x, p.z - cam.global_position.z).length())
		check(nearest < 24.0, "particle grid follows the camera (nearest cell %.1f m)" % nearest)

	var layers := GrassFieldScript.grass_layers(terrain)
	var slots := GroundPaint.layer_slots(terrain)
	var want_g := slots[GroundPaint.LAYER_GRASS]
	var want_f := slots[GroundPaint.LAYER_FOREST]
	check(layers.x == want_g and layers.y == want_f, "grass layers are grass %d and forest floor %d (got %d, %d)" % [want_g, want_f, layers.x, layers.y])
	var spring_r := 0.0
	if pm != null:
		check(int(pm.get_shader_parameter("layer_a")) == want_g and int(pm.get_shader_parameter("layer_b")) == want_f, "shader layer uniforms match terrain texture ids")
		check(float(pm.get_shader_parameter("surface_slope_min")) >= 0.8 and float(pm.get_shader_parameter("surface_slope_min")) <= 1.0, "slope cutoff set (%.2f)" % float(pm.get_shader_parameter("surface_slope_min")))
		var rect_data: Variant = pm.get_shader_parameter("ruin_rects")
		var rcount := int(pm.get_shader_parameter("ruin_count"))
		check(rect_data is PackedFloat32Array and (rect_data as PackedFloat32Array).size() == 80, "ruin rect uniform uploaded (80 floats)")
		check(rcount > 0 and rcount <= 20, "ruin rect count uploaded (%d)" % rcount)
		var min_s: Vector3 = pm.get_shader_parameter("min_scale")
		var max_s: Vector3 = pm.get_shader_parameter("max_scale")
		var boost := float(pm.get_shader_parameter("clod_scale_boost"))
		check(min_s.y >= 0.15 and max_s.y + boost <= 0.4501 and max_s.y + boost >= 0.40, "blade heights 0.15..0.45 m (%.2f .. %.2f m)" % [min_s.y, max_s.y + boost])
		var noise: Variant = pm.get_shader_parameter("main_noise")
		check(noise is Texture2D, "patch / wind noise texture assigned")
		check(float(pm.get_shader_parameter("patch_min_threshold")) < float(pm.get_shader_parameter("patch_max_threshold")), "patch thresholds create thick and thin areas")
		check(float(pm.get_shader_parameter("density_cut")) > 0.0 and float(pm.get_shader_parameter("density_dither")) > 0.0, "density gate creates uneven coverage")
		spring_r = float(pm.get_shader_parameter("spring_radius"))
		check(spring_r > 0.0, "spirit spring exclusion uploaded (radius %.2f)" % spring_r)
	if blade != null:
		check(blade.get_shader_parameter("backlight_amount") != null and float(blade.get_shader_parameter("backlight_amount")) > 0.0, "blade shader has backlight")
		for c in ["col_deep", "col_fresh", "col_dry"]:
			check(blade.get_shader_parameter(c) != null, "blade colour %s set" % c)
		var fresh: Color = blade.get_shader_parameter("col_fresh")
		check(fresh.get_luminance() > 0.35, "blade colours are lighter meadow greens (lum %.2f)" % fresh.get_luminance())
		check(float(blade.get_shader_parameter("bend_scale")) >= 0.9, "blades bend strongly in the wind (bend_scale %.2f)" % float(blade.get_shader_parameter("bend_scale")))

	# Control layer coverage: sample the map and compare with the CPU mirror.
	var rects: Array[Rect2] = main.ruin_rects
	var spring := Vector3.ZERO
	var scenery := main.get_node_or_null("Scenery")
	if scenery != null and "spring_position" in scenery:
		spring = scenery.get("spring_position")
	var area := 0
	var grassy_area := 0
	var paving_ok := 0
	var paving_total := 0
	var rock_ok := 0
	var rock_total := 0
	var mud_ok := 0
	var mud_total := 0
	var grass_ok := 0
	var grass_total := 0
	for x in range(-56, 57, 3):
		for z in range(-56, 57, 3):
			var p := Vector3(x, 0, z)
			var base := data.get_control_base_id(p)
			var over := data.get_control_overlay_id(p)
			var blend := data.get_control_blend(p)
			var ok := GrassFieldScript.is_grassy(data, layers, float(x), float(z), rects, spring, 2.75)
			area += 1
			if ok:
				grassy_area += 1
			var dominated := over == base or blend < 0.3
			if base == slots[GroundPaint.LAYER_PAVING] and dominated:
				paving_total += 1
				if ok:
					paving_ok += 1
			if base == slots[GroundPaint.LAYER_ROCK] and dominated:
				rock_total += 1
				if ok:
					rock_ok += 1
			if base == slots[GroundPaint.LAYER_MUD] and dominated:
				mud_total += 1
				if ok:
					mud_ok += 1
			var grassy_base := base == want_g or base == want_f
			var grassy_over := over == want_g or over == want_f
			var blocked := spring != Vector3.ZERO and Vector2(x, z).distance_to(Vector2(spring.x, spring.z)) < 2.75
			var in_ruin := false
			for r in rects:
				if r.has_point(Vector2(x, z)):
					in_ruin = true
					break
			if grassy_base and grassy_over and not blocked and not in_ruin:
				grass_total += 1
				if ok:
					grass_ok += 1
	check(grassy_area > area / 4, "grass covers a good share of the map (%d of %d samples)" % [grassy_area, area])
	check(grassy_area < area, "grass does not cover the whole map (uneven, %d of %d)" % [grassy_area, area])
	check(paving_total > 0 and paving_ok == 0, "no grass on paving (%d samples, %d accepted)" % [paving_total, paving_ok])
	check(rock_ok == 0, "no grass on rock (%d samples, %d accepted)" % [rock_total, rock_ok])
	check(mud_total > 0 and mud_ok == 0, "no grass on mud (%d samples, %d accepted)" % [mud_total, mud_ok])
	check(grass_total > 0 and grass_ok >= int(grass_total * 0.95), "grass / forest floor samples nearly all allow blades (%d of %d)" % [grass_ok, grass_total])

	# Ruin interiors and the spirit spring reject blades.
	var ruin_rejected := true
	for r in rects:
		var c := r.get_center()
		if GrassFieldScript.is_grassy(data, layers, c.x, c.y, rects, spring, 2.75):
			ruin_rejected = false
			break
	check(rects.size() > 0 and ruin_rejected, "no grass in any of the %d ruin rect interiors" % rects.size())
	if spring != Vector3.ZERO:
		var spring_rejected := not GrassFieldScript.is_grassy(data, layers, spring.x, spring.z, rects, spring, 2.75)
		check(spring_rejected, "no grass in the spirit spring")
		check(spring_r > 2.0, "spring radius covers the water basin")
	else:
		check(false, "spirit spring position found on Scenery")
	var track_rejected := 0
	var track_total := 0
	for x in range(-50, 51, 10):
		var z := Dressing.track_z(float(x))
		if absf(z) > 56.0:
			continue
		track_total += 1
		if not GrassFieldScript.is_grassy(data, layers, float(x), z, rects, spring, 2.75):
			track_rejected += 1
	check(track_total > 0 and track_rejected == track_total, "no grass on the old track paving (%d/%d rejected)" % [track_rejected, track_total])

	# Steep slopes reject blades: find the steepest sample and check the helper rejects it
	# when the slope is below the cutoff.
	var steep_at := Vector2.ZERO
	var steep_ny := 1.0
	for x in range(-60, 61, 3):
		for z in range(-60, 61, 3):
			var hx := (data.get_height(Vector3(x + 1, 0, z)) - data.get_height(Vector3(x - 1, 0, z))) * 0.5
			var hz := (data.get_height(Vector3(x, 0, z + 1)) - data.get_height(Vector3(x, 0, z - 1))) * 0.5
			var ny := 1.0 / sqrt(1.0 + hx * hx + hz * hz)
			if ny < steep_ny:
				steep_ny = ny
				steep_at = Vector2(x, z)
	if steep_ny < GrassFieldScript.SLOPE_MIN:
		check(not GrassFieldScript.is_grassy(data, layers, steep_at.x, steep_at.y, rects, spring, 2.75), "steepest slope rejects blades (normal.y %.2f)" % steep_ny)
	else:
		check(not GrassFieldScript.is_grassy(data, layers, steep_at.x, steep_at.y, rects, spring, 2.75, steep_ny + 0.0001), "slope filter rejects slopes above the cutoff")

	# Presets: low off, medium sparse, high, ultra densest; fade ends 30..45 m.
	var total := func() -> int:
		var n: Array = grass.get("particle_nodes")
		if n == null or n.is_empty():
			return 0
		return int(grass.get("amount")) * n.size()
	var counts := {}
	for p in ["medium", "high", "ultra", "low"]:
		grass.call("apply_preset", p, {})
		await frames(1)
		counts[p] = total.call() if bool(grass.get("enabled")) else 0
		if p == "low":
			check(not bool(grass.get("enabled")) and not bool(grass.get("visible")), "low preset turns grass off")
		else:
			check(bool(grass.get("enabled")) and bool(grass.get("visible")), "%s preset enables grass" % p)
			var md := float(grass.get("max_dist"))
			check(md >= 30.0 and md <= 45.0, "%s fades out by 30..45 m (max_dist %.1f)" % [p, md])
			if pm != null:
				check(absf(float(pm.get_shader_parameter("max_dist")) - md) < 0.01, "%s max_dist pushed to the particle shader" % p)
	check(int(counts["low"]) == 0, "low preset has no grass (%d)" % int(counts["low"]))
	check(int(counts["medium"]) > 0 and int(counts["high"]) > int(counts["medium"]) and int(counts["ultra"]) > int(counts["high"]), "density rises medium < high < ultra (%d < %d < %d)" % [int(counts["medium"]), int(counts["high"]), int(counts["ultra"])])
	check(int(counts["ultra"]) >= 60000, "ultra is dense (%d tufts grid-wide)" % int(counts["ultra"]))

	grass.call("apply_preset", "ultra", {"view_distance": 1.3, "unknown_key": 5})
	check(bool(grass.get("enabled")) and float(grass.get("max_dist")) <= 45.0, "ultra with view_distance 1.3 stays within 45 m")
	grass.call("apply_preset", "auto", {})
	check(bool(grass.get("visible")), "auto preset resolves and enables grass")
	grass.call("apply_preset", "bogus", {})
	check(bool(grass.get("visible")), "unknown preset falls back without crashing")
	grass.call("apply_preset", "high", {})
	await frames(2)
	check(bool(grass.get("enabled")), "high preset restored at the end")

	_finish()

func _finish() -> void:
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
