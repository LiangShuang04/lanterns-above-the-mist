extends SceneTree
## Spirit spring water checks (story 029): soft depth shoreline with the pool mesh tucked
## under the bank (no polygon edge / hard rim band), wet darkened bank, pebbles and moss at
## the rim, clear shallow / jade deep water, fresnel sky reflection, restrained night glow,
## and the shared uniform names the world team's water shader will use.
##   godot --headless --path . --script res://tests/test_spring_water.gd

const SHARED_UNIFORMS := ["shallow_color", "deep_color", "depth_fade_m", "shore_softness_m",
	"ripple_scale", "ripple_speed", "fresnel_strength", "glow_color", "glow_strength", "wave_offset"]

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Spring water test timed out")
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
	var terrain := main.get_node_or_null("Terrain") as Terrain3D
	check(spring != null and terrain != null, "Scenery/Spring and Terrain3D exist")
	if spring == null or terrain == null:
		_finish(main)
		return

	var water := spring.get_node_or_null("Water") as MeshInstance3D
	var wmat: ShaderMaterial = null
	if water != null and water.mesh != null and water.mesh.get_surface_count() > 0:
		wmat = water.mesh.surface_get_material(0) as ShaderMaterial
		if wmat == null:
			wmat = water.material_override as ShaderMaterial
	check(water != null and wmat != null and wmat.shader != null and wmat.shader.resource_path.ends_with("shaders/spring_water.gdshader"),
		"Spring/Water uses shaders/spring_water.gdshader")
	if wmat == null or wmat.shader == null or water == null or water.mesh == null:
		_finish(main)
		return
	var names := _uniform_names(wmat)
	var code := wmat.shader.code

	# ---- shared uniform names for swapping in the world team's water shader
	var missing: Array[String] = []
	for u in SHARED_UNIFORMS:
		if not names.has(u):
			missing.append(u)
	check(missing.is_empty(), "spring shader has the shared water uniform names (missing: %s)" % str(missing))
	check(names.has("refraction") and names.has("glow") and names.has("night") and names.has("ripple_strength") and names.has("rain"),
		"spring shader keeps refraction/glow/night/ripple_strength/rain uniforms")
	check(names.has("normal_a") and names.has("normal_b"),
		"spring shader has two normal map uniforms (normal_a, normal_b)")
	var na: Variant = wmat.get_shader_parameter("normal_a")
	var nb: Variant = wmat.get_shader_parameter("normal_b")
	check(na is NoiseTexture2D and nb is NoiseTexture2D and na != nb,
		"normal_a/normal_b are distinct NoiseTexture2D resources")

	# ---- soft shoreline by depth, no mesh-edge clip
	check(code.find("hint_screen_texture") >= 0 and code.find("hint_depth_texture") >= 0,
		"spring shader samples the screen and depth textures")
	check(code.find("shore_fade = smoothstep(0.0, max(shore_softness_m") >= 0,
		"shoreline fades by water thickness over shore_softness_m (soft depth shoreline)")
	check(code.find("if (dist > edge_r)") < 0,
		"shader no longer clips the pool on a hard circular outline")
	check(code.find("if (shore_fade <= 0.002)") >= 0 and code.find("ALPHA = clamp(shore_fade") >= 0,
		"water dissolves to alpha 0 at zero thickness (no polygon edge, no hard rim band)")
	var shore_w: Variant = wmat.get_shader_parameter("shore_softness_m")
	var depth_fade: Variant = wmat.get_shader_parameter("depth_fade_m")
	check(shore_w != null and float(shore_w) >= 0.1 and float(shore_w) <= 0.8,
		"shore_softness_m is a soft multi-centimetre fade (%.2f m)" % (float(shore_w) if shore_w != null else -1.0))
	check(depth_fade != null and float(depth_fade) > 0.2 and float(depth_fade) <= 3.0,
		"depth_fade_m is a sensible shallow-to-jade depth (%.2f m)" % (float(depth_fade) if depth_fade != null else -1.0))
	var wave_off: Variant = wmat.get_shader_parameter("wave_offset")
	check(wave_off is Vector2 and code.find("world_pos.xz + wave_offset") >= 0,
		"wave_offset is a vec2 added to world xz (shared with the world water shader)")

	# ---- mesh tucks under the bank: plane reaches every angle's terrain waterline
	var plane := water.mesh as PlaneMesh
	var half := (plane.size.x * 0.5) if plane != null else 0.0
	check(plane != null and plane.subdivide_width >= 8 and plane.subdivide_depth >= 8,
		"water plane is a subdivided PlaneMesh (%d x %d)" % [plane.subdivide_width if plane != null else 0, plane.subdivide_depth if plane != null else 0])
	var pos := spring.position
	var max_water_r := 0.0
	var rim_clear := true
	var under_bank := 0
	for i in 72:
		var a := TAU * float(i) / 72.0
		# connected shoreline: first radius going outward where the ground rises above the water
		var r := 0.5
		while r <= 6.0:
			var h := terrain.data.get_height(Vector3(pos.x + cos(a) * r, 0.0, pos.z + sin(a) * r))
			if h >= pos.y + 0.04:
				break
			r += 0.1
		max_water_r = maxf(max_water_r, r)
		var edge_h := terrain.data.get_height(Vector3(pos.x + cos(a) * half, 0.0, pos.z + sin(a) * half))
		if edge_h <= pos.y + 0.04:
			rim_clear = false
		under_bank += 1
	check(half > SPRING_SAFE_RADIUS and half >= max_water_r + 0.35,
		"pool mesh extends %.2f m half-size, past the %.2f m waterline (tucked under the bank)" % [half, max_water_r])
	check(rim_clear, "terrain is above the waterline along the whole mesh boundary (%d angles), so the plane edge is hidden" % under_bank)
	var bed_h := terrain.data.get_height(Vector3(pos.x, 0.0, pos.z))
	check(bed_h < pos.y - 0.2, "basin floor sits below the water surface (bed %.2f, water %.2f)" % [bed_h, pos.y])
	check(water.visibility_range_end > 0.0, "water has a distance cutoff (%.0f m)" % water.visibility_range_end)

	# ---- colours: shallow clear jade, deep jade, no purple base
	var shallow: Variant = wmat.get_shader_parameter("shallow_color")
	var deep: Variant = wmat.get_shader_parameter("deep_color")
	check(shallow is Color and deep is Color and _lum(shallow) > _lum(deep) * 1.8,
		"shallow colour %.3f is brighter than deep colour %.3f" % [_lum(shallow) if shallow is Color else 0.0, _lum(deep) if deep is Color else 0.0])
	if shallow is Color and deep is Color:
		var sc: Color = shallow
		var dc: Color = deep
		check(sc.g > sc.r and sc.g >= sc.b and dc.g > dc.r and dc.g >= dc.b,
			"shallow and deep water are jade/teal, not purple (shallow %s, deep %s)" % [str(sc), str(dc)])
	var absorb: Variant = wmat.get_shader_parameter("absorption")
	check(absorb is Vector3 and (absorb as Vector3).x > (absorb as Vector3).y,
		"red is absorbed faster than green with depth (jade deep water)")
	check(code.find("behind * trans") >= 0 and code.find("scatter") >= 0,
		"shallow water transmits the stones behind it, deeper water scatters jade")
	check(code.find("EMISSION") >= 0 and code.find("SPECULAR") >= 0 and code.find("fresnel") >= 0,
		"spring shader emits the refracted scene and keeps fresnel/specular sky reflection")
	var fres: Variant = wmat.get_shader_parameter("fresnel_strength")
	check(fres != null and float(fres) > 0.0 and code.find("pow(1.0 - ndv, 5.0) * fresnel_strength") >= 0,
		"fresnel reflection strength is a shader uniform (%.2f)" % (float(fres) if fres != null else -1.0))
	var rough: Variant = wmat.get_shader_parameter("roughness")
	check(rough != null and float(rough) > 0.0 and float(rough) <= 0.15,
		"water surface has low roughness for sky reflection (%.2f)" % (float(rough) if rough != null else -1.0))

	# ---- restrained night glow, nothing purple by day
	var glow_col: Variant = wmat.get_shader_parameter("glow_color")
	var glow_str: Variant = wmat.get_shader_parameter("glow_strength")
	check(glow_col is Color and (glow_col as Color).g > (glow_col as Color).r and (glow_col as Color).g >= (glow_col as Color).b,
		"glow colour is jade, not purple")
	check(glow_str != null and float(glow_str) > 0.0 and float(glow_str) <= 0.65,
		"glow_strength is restrained (%.2f)" % (float(glow_str) if glow_str != null else -1.0))
	check(code.find("glow * glow_strength * (0.03 + 2.2 * night)") >= 0,
		"glow is near zero in daylight and rises only with the night uniform")
	var foam_col: Variant = wmat.get_shader_parameter("foam_color")
	check(foam_col is Color and _lum(foam_col) > 0.6, "foam colour is light (lum %.2f)" % (_lum(foam_col) if foam_col is Color else 0.0))
	var foam_amt: Variant = wmat.get_shader_parameter("foam")
	check(foam_amt != null and float(foam_amt) <= 1.0 and code.find("foam_amt * 0.42") >= 0,
		"shore foam is a thin semi-transparent lace, not an opaque white band")

	# night uniform follows DayNight: dark at night, zero by day
	var dn := main.get_node_or_null("DayNight")
	if dn != null and dn.has_method("set_hour"):
		if "paused" in dn:
			dn.paused = true
		dn.call("set_hour", 23.5)
		await frames(8)
		var night_hi := float(wmat.get_shader_parameter("night"))
		dn.call("set_hour", 16.5)
		await frames(8)
		var night_lo := float(wmat.get_shader_parameter("night"))
		check(night_hi > 0.7 and night_lo < 0.25,
			"spring night uniform follows the day cycle (night %.2f, day %.2f)" % [night_hi, night_lo])

	# ---- wet darkened bank: colour map is darker near the waterline than on dry bank
	var wet_lums := PackedFloat32Array()
	var dry_lums := PackedFloat32Array()
	for wx in range(floori(pos.x - 5.5), ceili(pos.x + 5.5) + 1):
		for wz in range(floori(pos.z - 5.5), ceili(pos.z + 5.5) + 1):
			var d := Vector2(wx, wz).distance_to(Vector2(pos.x, pos.z))
			if d > 5.5:
				continue
			var p3 := Vector3(wx, 0.0, wz)
			var dh := terrain.data.get_height(p3) - pos.y
			var c: Color = terrain.data.get_color(p3)
			if dh >= -0.15 and dh <= 0.25:
				wet_lums.append(_lum(c))
			elif dh >= 0.35 and dh <= 1.0:
				dry_lums.append(_lum(c))
	var wet_mean := _mean(wet_lums)
	var dry_mean := _mean(dry_lums)
	check(wet_lums.size() >= 6 and dry_lums.size() >= 6 and wet_mean < dry_mean * 0.92,
		"bank is wet and darkened at the waterline (wet lum %.2f < dry %.2f; %d/%d samples)" % [wet_mean, dry_mean, wet_lums.size(), dry_lums.size()])

	# ---- pebbles and moss at the rim (one MultiMesh each, distance-cut)
	var pebbles := spring.get_node_or_null("Pebbles") as MultiMeshInstance3D
	var moss := spring.get_node_or_null("Moss") as MultiMeshInstance3D
	check(pebbles != null and pebbles.multimesh != null and pebbles.multimesh.instance_count >= 12,
		"pebbles line the waterline (%d instances)" % (pebbles.multimesh.instance_count if pebbles != null and pebbles.multimesh != null else 0))
	check(moss != null and moss.multimesh != null and moss.multimesh.instance_count >= 8,
		"moss clumps sit on the damp bank (%d instances)" % (moss.multimesh.instance_count if moss != null and moss.multimesh != null else 0))
	if pebbles != null:
		check(pebbles.visibility_range_end > 0.0 and pebbles.visibility_range_end <= 80.0,
			"pebbles have a distance cutoff (%.0f m)" % pebbles.visibility_range_end)
	if moss != null:
		check(moss.visibility_range_end > 0.0 and moss.visibility_range_end <= 80.0,
			"moss has a distance cutoff (%.0f m)" % moss.visibility_range_end)
	check(spring.get_node_or_null("Bed") != null, "pebble bed stays under the water")

	_finish(main)

const SPRING_SAFE_RADIUS := 2.6

func _mean(a: PackedFloat32Array) -> float:
	var t := 0.0
	for v in a:
		t += v
	return t / maxf(1, a.size())

func _finish(main: Node3D) -> void:
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
