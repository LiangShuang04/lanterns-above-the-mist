extends SceneTree
## tests/test_scan_peaks.gd — the karst peaks and floating mountains must read as rock with
## the CC0 rock scans fetched: world-triplanar scan normal maps at two scales, deeper albedo
## contrast and darker/less uniform tint, vertical streak variation baked into vertex colour,
## and leaf/snow cover that sits in patches on ledges and tops (not a flat wash, not on
## vertical walls). Without CC0 files the old look stays unchanged.
##
## Run: godot --headless --path . --script res://tests/test_scan_peaks.gd

const EMPTY_CC0 := "user://ms_scan_peaks_empty_cc0"
const EMPTY_ROOT := "user://ms_scan_peaks_empty_root"

var failures := 0


func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("test_scan_peaks timed out")
		quit(1)
	)


func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1


func _luma(v: Variant) -> float:
	var c := Vector3.ZERO
	if v is Color:
		c = Vector3((v as Color).r, (v as Color).g, (v as Color).b)
	elif v is Vector3:
		c = v
	var lin := Color(c.x, c.y, c.z).srgb_to_linear()
	return 0.2126 * lin.r + 0.7152 * lin.g + 0.0722 * lin.b


func _peak_mats(s: Node) -> Array:
	var out := []
	var peaks := s.get_node_or_null("Peaks")
	if peaks != null:
		for c in peaks.get_children():
			if c is MeshInstance3D and (c as MeshInstance3D).material_override is ShaderMaterial:
				out.append((c as MeshInstance3D).material_override)
	var floats := s.get_node_or_null("FloatingPeaks")
	if floats != null:
		for c in floats.get_children():
			if c is MeshInstance3D and (c as MeshInstance3D).material_override is ShaderMaterial:
				out.append((c as MeshInstance3D).material_override)
	return out


func _ring_colors(s: Node, ring_name: String) -> PackedColorArray:
	var peaks := s.get_node_or_null("Peaks")
	if peaks == null:
		return PackedColorArray()
	var mi := peaks.get_node_or_null(ring_name) as MeshInstance3D
	if mi == null or mi.mesh == null:
		return PackedColorArray()
	var out := PackedColorArray()
	for si in mi.mesh.get_surface_count():
		var arr := mi.mesh.surface_get_arrays(si)
		var cols: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		if cols != null:
			out.append_array(cols)
	return out


func _distinct_colors(cols: PackedColorArray) -> int:
	var seen := {}
	for c in cols:
		seen["%d,%d,%d" % [roundi(c.r * 100.0), roundi(c.g * 100.0), roundi(c.b * 100.0)]] = true
	return seen.size()


func _run() -> void:
	ScanLibrary.set_root(ScanLibrary.DEFAULT_ROOT)
	ScanLibrary.set_cc0_root(ScanLibrary.CC0_DEFAULT_ROOT)
	Scenery.reset_scan_caches()
	var have_scans := Scenery._peak_scan_normal() != null and ScanLibrary.has_scan("snow") and ScanLibrary.has_scan("red_leaf_ground")
	if not have_scans:
		check(true, "scan peaks: CC0 rock/snow/leaf scans not fetched in this checkout, checks limited to the no-scan fallback")
		_no_scans_only()
		_restore()
		print("Result: %d failure(s)" % failures)
		quit(0 if failures == 0 else 1)
		return

	var s := Scenery.new()
	s._build_peaks()
	var mats := _peak_mats(s)
	check(mats.size() >= 5, "scan peaks: ring and floating peak materials built (%d)" % mats.size())

	# ---- shader and material: scan albedo + normal world-triplanar at two scales
	var shader_ok := true
	var mat_ok := true
	var code := ""
	var old_stone_luma := _luma(Color(0.58, 0.52, 0.42))
	for m in mats:
		var sm := m as ShaderMaterial
		if sm == null or sm.shader == null:
			mat_ok = false
			continue
		code = sm.shader.code
		if not String(sm.shader.resource_path).ends_with("shaders/karst_stone.gdshader"):
			mat_ok = false
		var nor: Variant = sm.get_shader_parameter("normal_tex")
		if not (nor is Texture2D):
			mat_ok = false
		if float(sm.get_shader_parameter("normal_strength")) < 1.0:
			mat_ok = false
		if float(sm.get_shader_parameter("stone_scale")) < 0.06:
			mat_ok = false
		if float(sm.get_shader_parameter("rock_contrast")) <= 1.76:
			mat_ok = false
		if float(sm.get_shader_parameter("strata_gain")) <= 1.0:
			mat_ok = false
		var stone_l := _luma(sm.get_shader_parameter("stone_tint"))
		var grey_l := _luma(sm.get_shader_parameter("grey_tint"))
		var dark_l := _luma(sm.get_shader_parameter("dark_tint"))
		if stone_l >= old_stone_luma or stone_l < 0.18 or grey_l < 0.18 or dark_l >= 0.06:
			mat_ok = false
	check(mat_ok, "scan peaks: every peak material has a scan normal map, normal_strength >= 1, a visible stone tile scale, deeper contrast/strata and a darker tint than before")
	shader_ok = code.find("triplanar_perturb") >= 0 \
		and code.find("normal_tex") >= 0 \
		and code.find("normal_strength > 0.0") >= 0 \
		and code.find("VIEW_MATRIX * vec4(wn2") >= 0 \
		and code.find("stone_scale * 3.2") >= 0 \
		and code.find("EMISSION") < 0
	check(shader_ok, "scan peaks: karst shader maps scan normals world-triplanar at base + 3.2x detail scale, no emission")

	# ---- vertical streak variation baked into vertex colour
	var cols := _ring_colors(s, "KarstNear")
	var lo := 1.0
	var hi := 0.0
	var alpha_max := 0.0
	for c in cols:
		lo = minf(lo, c.r)
		hi = maxf(hi, c.r)
		alpha_max = maxf(alpha_max, c.a)
	var distinct := _distinct_colors(cols)
	check(cols.size() > 1000 and hi - lo > 0.15 and distinct > 100 and alpha_max <= 0.9, "scan peaks: tower vertex colours carry strong vertical streak variation (r %.2f..%.2f, %d distinct tones, max veg alpha %.2f)" % [lo, hi, distinct, alpha_max])
	# streaks vary around the tower far more than with height
	var ring_a := 0.0
	var ring_around := 0.0
	var min_v := 1.0
	var max_v := 0.0
	var prev_v := 0.0
	for i in 48:
		var a := TAU * float(i) / 48.0
		var pa := Vector3(cos(a) * 25.0, 40.0, sin(a) * 25.0)
		var pb := Vector3(pa.x, 40.5, pa.z)
		var ca := Scenery._karst_streaked(Color(1, 1, 1), pa).r
		var cb := Scenery._karst_streaked(Color(1, 1, 1), pb).r
		ring_a += absf(ca - cb)
		min_v = minf(min_v, ca)
		max_v = maxf(max_v, ca)
		if i > 0:
			ring_around += absf(ca - prev_v)
		prev_v = ca
	var vert_step := ring_a / 48.0
	var around_step := ring_around / 47.0
	var around_span := max_v - min_v
	check(around_span > 0.15 and vert_step < around_step * 0.6, "scan peaks: streak tone varies around the tower (span %.2f, step %.3f) and only slowly with height (0.5 m step %.3f)" % [around_span, around_step, vert_step])

	# ---- cover shell: patches on ledges and tops, never a vertical wash, never uniform
	var cover := s.get_node_or_null("PeakCover")
	var cover_ok := cover != null and cover.get_child_count() >= 3
	var per_surface_ok := true
	var top_low := 0
	var top_high := 0
	var top_total := 0
	var steep_max := 0.0
	var steep_total := 0
	var sum_a := 0.0
	var sum_a2 := 0.0
	var top_n := 0
	var surface_names := {}
	if cover != null:
		for c in cover.get_children():
			var cmi := c as MeshInstance3D
			if cmi == null or cmi.mesh == null:
				cover_ok = false
				continue
			for si in cmi.mesh.get_surface_count():
				var cmat := cmi.mesh.surface_get_material(si) as BaseMaterial3D
				if cmat == null or cmat.albedo_texture == null or not cmat.uv1_triplanar or not cmat.uv1_world_triplanar or cmat.transparency != BaseMaterial3D.TRANSPARENCY_ALPHA or not cmat.vertex_color_use_as_albedo:
					cover_ok = false
					continue
				surface_names[String(cmat.resource_name)] = true
				var arr := cmi.mesh.surface_get_arrays(si)
				var vcols: PackedColorArray = arr[Mesh.ARRAY_COLOR]
				var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
				if vcols == null or vcols.is_empty() or verts == null or norms == null:
					per_surface_ok = false
					continue
				var slo := 1.0
				var shi := 0.0
				for vi in vcols.size():
					var a := vcols[vi].a
					slo = minf(slo, a)
					shi = maxf(shi, a)
					var ny := norms[vi].y
					if ny < 0.30:
						steep_total += 1
						steep_max = maxf(steep_max, a)
					elif verts[vi].y >= Scenery.COVER_SNOW_FULL and ny > 0.80:
						top_total += 1
						sum_a += a
						sum_a2 += a * a
						top_n += 1
						if a < 0.25:
							top_low += 1
						if a > 0.90:
							top_high += 1
				if slo > 0.1 or shi < 0.9:
					per_surface_ok = false
	check(cover_ok and surface_names.has("triplanar_snow") and surface_names.has("triplanar_red_leaf_ground"), "scan peaks: PeakCover keeps alpha-blended world-triplanar snow + dry leaf surfaces")
	check(per_surface_ok, "scan peaks: every cover surface blends from bare rock (alpha <= 0.1) to full cover (alpha >= 0.9)")
	var top_mean := sum_a / float(maxi(top_n, 1))
	var top_var := maxf(0.0, sum_a2 / float(maxi(top_n, 1)) - top_mean * top_mean)
	var low_frac := float(top_low) / float(maxi(top_total, 1))
	var high_frac := float(top_high) / float(maxi(top_total, 1))
	check(top_n > 50 and steep_total > 0 and steep_max <= 0.06, "scan peaks: cover never washes vertical cliffs (steep verts %d, max alpha %.3f)" % [steep_total, steep_max])
	check(top_n > 50 and low_frac > 0.08 and high_frac > 0.03 and top_var > 0.02, "scan peaks: high up-facing tops get patchy cover, not a flat wash (top verts %d, bare %.0f%%, full %.0f%%, alpha std %.2f)" % [top_n, low_frac * 100.0, high_frac * 100.0, sqrt(top_var)])

	var scanned_distinct := distinct
	s.free()

	# ---- without CC0 files: old look unchanged (no normals, old tints/scale, flat vertex tint, no cover)
	ScanLibrary.set_cc0_root(EMPTY_CC0)
	ScanLibrary.set_root(EMPTY_ROOT)
	Scenery.reset_scan_caches()
	check(Scenery._peak_scan_normal() == null, "no scans: _peak_scan_normal() is null")
	check(Scenery._cover_material("snow", Color.WHITE, 0) == null, "no scans: no snow cover material")
	var s0 := Scenery.new()
	s0._build_peaks()
	var mats0 := _peak_mats(s0)
	var old_ok := mats0.size() >= 5
	for m in mats0:
		var sm0 := m as ShaderMaterial
		if sm0 == null:
			old_ok = false
			continue
		if float(sm0.get_shader_parameter("normal_strength")) != 0.0:
			old_ok = false
		if absf(float(sm0.get_shader_parameter("stone_scale")) - 0.04) > 0.0001:
			old_ok = false
		if sm0.get_shader_parameter("normal_tex") != null:
			old_ok = false
		var st: Color = sm0.get_shader_parameter("stone_tint")
		if not st.is_equal_approx(Color(0.58, 0.52, 0.42)):
			old_ok = false
		if absf(float(sm0.get_shader_parameter("rock_contrast")) - 1.76) > 0.001 or absf(float(sm0.get_shader_parameter("strata_gain")) - 1.0) > 0.001:
			old_ok = false
	check(old_ok, "no scans: peak materials keep the old scale, tint, contrast and no normal map")
	check(s0.get_node_or_null("PeakCover") == null and s0.get_node_or_null("PeakRocks") == null, "no scans: no PeakCover or PeakRocks nodes")
	var cols0 := _ring_colors(s0, "KarstNear")
	var distinct0 := _distinct_colors(cols0)
	check(cols0.size() > 1000 and distinct0 < scanned_distinct and distinct0 < 90, "no scans: tower vertex colours stay flat per tower (old look: %d distinct tones vs %d scanned)" % [distinct0, scanned_distinct])
	s0.free()

	_restore()
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)


func _no_scans_only() -> void:
	ScanLibrary.set_cc0_root(EMPTY_CC0)
	ScanLibrary.set_root(EMPTY_ROOT)
	Scenery.reset_scan_caches()
	check(Scenery._peak_scan_normal() == null and Scenery._cover_material("snow", Color.WHITE, 0) == null, "no scans: normal and cover materials are null")
	var s0 := Scenery.new()
	s0._build_peaks()
	var mats0 := _peak_mats(s0)
	var old_ok := mats0.size() >= 5
	for m in mats0:
		var sm0 := m as ShaderMaterial
		if sm0 == null or float(sm0.get_shader_parameter("normal_strength")) != 0.0 or absf(float(sm0.get_shader_parameter("stone_scale")) - 0.04) > 0.0001:
			old_ok = false
	check(old_ok, "no scans: peak materials keep the old scale and no normal map")
	check(s0.get_node_or_null("PeakCover") == null and s0.get_node_or_null("PeakRocks") == null, "no scans: no PeakCover or PeakRocks nodes")
	s0.free()


func _restore() -> void:
	ScanLibrary.set_root(ScanLibrary.DEFAULT_ROOT)
	ScanLibrary.set_cc0_root(ScanLibrary.CC0_DEFAULT_ROOT)
	Scenery.reset_scan_caches()
