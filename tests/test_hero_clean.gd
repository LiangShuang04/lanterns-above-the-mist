extends SceneTree
## Tests for tools/hero/clean.gd (story 004a-hero-clean).
## SKIPs (exit 0) when hero_src/ is absent; writes only under user://.

const Clean = preload("res://tools/hero/clean.gd")

var failures := 0

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func _bytes(path: String) -> PackedByteArray:
	var f := FileAccess.open(ProjectSettings.globalize_path(path), FileAccess.READ)
	if f == null:
		return PackedByteArray()
	var b := f.get_buffer(f.get_length())
	f.close()
	return b

func _collect_meshes(node: Node, out: Array) -> void:
	if node is MeshInstance3D:
		out.append(node)
	for c in node.get_children():
		_collect_meshes(c, out)

func _raw(p: Vector3, scale: float, offset: Vector3) -> Vector3:
	return (p - offset) / scale

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var src_glb := "res://hero_src/hero_high.glb"
	var drawing_names := ["front", "back", "left", "right"]
	var missing := ""
	if not FileAccess.file_exists(src_glb):
		missing = src_glb
	else:
		for d in drawing_names:
			var dp := "res://hero_src/%s.png" % d
			if not FileAccess.file_exists(dp):
				missing = dp
				break
	if missing != "":
		print("SKIP: hero_src inputs absent (%s)" % missing)
		quit(0)
		return

	var src_before := _bytes(src_glb)
	var out_a := "user://hero_clean_test_a.glb"
	var out_b := "user://hero_clean_test_b.glb"
	var t0 := Time.get_ticks_msec()
	var st: Dictionary = Clean.clean_file(src_glb, out_a, false)
	var ms := Time.get_ticks_msec() - t0
	check(st.get("ok", false), "clean.gd runs on hero_src/hero_high.glb (%d ms, under 10 min)" % ms)
	check(ms < 600000, "runtime %.1f s < 600 s" % (ms / 1000.0))
	if not st.get("ok", false):
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	var st2: Dictionary = Clean.clean_file(src_glb, out_b, false)
	check(st2.get("ok", false), "second clean run succeeds")
	var bytes_a := _bytes(out_a)
	var bytes_b := _bytes(out_b)
	check(bytes_a.size() > 1000 and bytes_a == bytes_b, "deterministic: two runs give byte-identical GLB (%d bytes)" % bytes_a.size())
	check(_bytes(src_glb) == src_before, "source hero_high.glb is not modified")
	check(not Clean.clean_file("res://hero_src/does_not_exist.glb", "user://hero_clean_never.glb", false).get("ok", true), "bad input (missing file) gives a failure, not a crash")
	check(not Clean.clean_file(src_glb, src_glb, false).get("ok", true), "refuses to overwrite the source path")
	check(not FileAccess.file_exists("user://hero_clean_never.glb"), "bad input writes nothing")

	# --- Load the written GLB independently.
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	check(doc.append_from_file(out_a, state) == OK, "output GLB loads with GLTFDocument")
	var scene := doc.generate_scene(state)
	var meshes: Array = []
	_collect_meshes(scene, meshes)
	check(meshes.size() == 1, "one MeshInstance3D in the output (%d)" % meshes.size())
	if meshes.size() != 1:
		print("Result: %d failure(s)" % failures)
		quit(1)
		return
	var mesh: Mesh = (meshes[0] as MeshInstance3D).mesh
	check(mesh != null and mesh.get_surface_count() == 5, "one mesh with 5 surfaces (%d)" % (mesh.get_surface_count() if mesh != null else 0))
	var s_names: Array[String] = []
	for s in range(mesh.get_surface_count()):
		var mat := mesh.surface_get_material(s)
		var nm := mat.resource_name if mat != null else ""
		s_names.append(nm)
	s_names.sort()
	var expected: Array[String] = ["boots", "cloth", "eyes", "hair", "skin"]
	check(s_names == expected, "surfaces named exactly skin, hair, cloth, boots, eyes: %s" % [s_names])

	# --- Read arrays via the tool's reader (also returns per-triangle material).
	var rd: Dictionary = Clean._read_glb(out_a)
	check(rd.get("ok", false), "output re-read by clean.gd")
	var verts: PackedVector3Array = rd.verts
	var tris: PackedInt32Array = rd.tris
	var tri_mat: PackedByteArray = rd.tri_mat
	var tris_n := tris.size() / 3
	check(rd.uv_layers == 0, "no UVs in the output (%d UV layers)" % rd.uv_layers)
	check(tris_n >= 40000 and tris_n <= 50000, "triangle count 40-50k: %d" % tris_n)
	check(tris_n == st.tris, "triangle count matches tool report (%d)" % st.tris)

	# --- World transform: 1.80 m, feet on y=0, symmetric feet, centred x/z.
	var b := Clean._bounds(verts)
	check(absf(b.size.y - 1.80) < 0.001, "height 1.80 m (%.4f)" % b.size.y)
	check(absf(b.position.y) < 0.001, "lowest point on y=0 (%.5f)" % b.position.y)
	check(absf(b.get_center().x) < 0.002 and absf(b.get_center().z) < 0.002, "AABB centre x=z=0 (%.5f, %.5f)" % [b.get_center().x, b.get_center().z])
	var foot_l := INF
	var foot_r := INF
	for p in verts:
		if p.y < 0.12:
			if p.x > 0.0:
				foot_l = minf(foot_l, p.y)
			else:
				foot_r = minf(foot_r, p.y)
	check(foot_l < 0.003 and foot_r < 0.003, "both feet touch the ground (left y=%.4f, right y=%.4f)" % [foot_l, foot_r])
	check(absf(foot_l - foot_r) < 0.002, "feet symmetric on the ground (dy=%.4f)" % absf(foot_l - foot_r))

	# --- Floating bits removed, one connected piece, watertight by position.
	check(int(st.floating_components_removed) >= 25 and int(st.floating_tris_removed) >= 100, "floating bits removed: %d components, %d tris" % [st.floating_components_removed, st.floating_tris_removed])
	var weld: Dictionary = Clean._weld(verts)
	var wv: PackedVector3Array = weld.verts
	var wtris: PackedInt32Array = Clean._remap_tris(tris, weld.remap)
	var comps: Dictionary = Clean._components(wv.size(), wtris)
	check(int(comps.count) == 1, "output is one connected surface (%d welded components)" % comps.count)
	var welded_boundary: int = Clean._boundary_count(wv, wtris)
	check(welded_boundary == 0, "output is watertight by position: 0 open boundary edges (measured %d)" % welded_boundary)
	check(int(st.boundary_raw) == 0 and int(st.boundary_cleaned) > 0, "open boundary edges reported before/after: raw glb=%d (zero-area/doubled faces masked them), cleaned=%d, after fill=%d, output=%d" % [st.boundary_raw, st.boundary_cleaned, st.boundary_after_fill, welded_boundary])

	# --- Back skirt gap closed.
	check(float(st.gap_coverage_before) < 0.2 and float(st.gap_coverage_after) >= 0.98, "back skirt gap coverage %.1f%% -> %.1f%%" % [float(st.gap_coverage_before) * 100.0, float(st.gap_coverage_after) * 100.0])
	var wscale: float = st.world_scale
	var woff: Vector3 = st.world_offset
	var gap_tris := 0
	var gap_non_cloth := 0
	for t in range(tris_n):
		var a := _raw(verts[tris[t * 3]], wscale, woff)
		var b2 := _raw(verts[tris[t * 3 + 1]], wscale, woff)
		var c := _raw(verts[tris[t * 3 + 2]], wscale, woff)
		var cen := (a + b2 + c) / 3.0
		if absf(cen.x) < 0.012 and cen.y > -0.185 and cen.y < -0.055 and cen.z < -0.04:
			gap_tris += 1
			if tri_mat[t] != 2:
				gap_non_cloth += 1
	check(gap_tris >= 20 and gap_non_cloth == 0, "output closes the back panel across the gap: %d cloth tris at |x|<0.012, %d non-cloth" % [gap_tris, gap_non_cloth])

	# --- Hair pin smoothed.
	check(float(st.pin_roughness_after) < float(st.pin_roughness_before) * 0.75, "hair pin roughness %.5f -> %.5f (lower)" % [st.pin_roughness_before, st.pin_roughness_after])

	# --- Arms separated from torso below the shoulder line.
	check(int(st.bridges_cut) > 0 and int(st.seam_edges_cut) > 0, "arm bridges cut below y_raw %.2f: %d spanning tris split, %d seam edges, %d vertex copies" % [Clean.ARM_CUT_Y, st.bridges_cut, st.seam_edges_cut, st.vertices_duplicated])
	check(bool(st.arm_reach_below_cut_before) and not bool(st.arm_reach_below_cut_after), "flood fill from a hand: reaches torso below the shoulder before cut=%s, after=%s" % [st.arm_reach_below_cut_before, st.arm_reach_below_cut_after])
	check(bool(st.arm_reach_full_after), "flood fill from a hand still reaches the torso through the shoulder")
	var seam_dups := 0
	var seen_pos := {}
	for p in verts:
		if seen_pos.has(p):
			seam_dups += 1
		else:
			seen_pos[p] = true
	check(seam_dups > 0 and int(st.vertices_duplicated) > 0, "armpit seam vertices are split copies (%d duplicate positions in output)" % seam_dups)

	# --- Density: face and hands denser than the rest.
	check(float(st.density_face) > float(st.density_rest) * 1.2, "face denser than rest: %.0f vs %.0f tris/m2 (x%.2f)" % [st.density_face, st.density_rest, float(st.density_face) / float(st.density_rest)])
	check(float(st.density_hands) > float(st.density_rest) * 1.2, "hands denser than rest: %.0f vs %.0f tris/m2 (x%.2f)" % [st.density_hands, st.density_rest, float(st.density_hands) / float(st.density_rest)])

	# --- Surfaces by position + drawing colours; eye patch is its own patch.
	var counts := [0, 0, 0, 0, 0]
	var eyes_in_region := 0
	var eyes_left := 0
	var eyes_right := 0
	var boots_low := 0
	var hair_high := 0
	var skin_face_hands := 0
	var mats: Array = Clean.MATERIALS
	for t in range(tris_n):
		var m := int(tri_mat[t])
		if m < 0 or m >= 5:
			continue
		counts[m] += 1
		var a := _raw(verts[tris[t * 3]], wscale, woff)
		var b2 := _raw(verts[tris[t * 3 + 1]], wscale, woff)
		var c := _raw(verts[tris[t * 3 + 2]], wscale, woff)
		var cen := (a + b2 + c) / 3.0
		var mname: String = mats[m]
		if mname == "eyes":
			if cen.y > 0.34 and cen.y < 0.44 and cen.z > 0.0 and absf(cen.x) < 0.06:
				eyes_in_region += 1
			if cen.x < 0.0:
				eyes_left += 1
			else:
				eyes_right += 1
		elif mname == "boots":
			if cen.y < -0.18:
				boots_low += 1
		elif mname == "hair":
			if cen.y > 0.20:
				hair_high += 1
		elif mname == "skin":
			var in_face := cen.y > 0.28 and cen.y < 0.45 and absf(cen.x) < 0.12 and cen.z > -0.02
			var in_hands := absf(cen.x) > 0.20 and cen.y > -0.02 and cen.y < 0.16
			if in_face or in_hands:
				skin_face_hands += 1
	for i in range(5):
		check(counts[i] == int(st.material_tris[mats[i]]) and counts[i] > 0, "surface %s: %d tris" % [mats[i], counts[i]])
	var eyes_n: int = counts[4]
	check(eyes_n >= 10 and eyes_n <= tris_n / 20, "eye patch is small and its own surface (%d tris)" % eyes_n)
	check(eyes_n > 0 and float(eyes_in_region) / float(maxi(eyes_n, 1)) > 0.9, "eye tris sit on the front of the face (%d/%d)" % [eyes_in_region, eyes_n])
	check(eyes_left > 0 and eyes_right > 0, "both eyes covered (left=%d, right=%d)" % [eyes_left, eyes_right])
	check(counts[3] > 0 and float(boots_low) / float(maxi(counts[3], 1)) > 0.9, "boots tris are on the lower legs (%d/%d below the hem)" % [boots_low, counts[3]])
	check(counts[1] > 0 and float(hair_high) / float(maxi(counts[1], 1)) > 0.85, "hair tris are on the head (%d/%d)" % [hair_high, counts[1]])
	check(counts[0] > 0 and float(skin_face_hands) / float(maxi(counts[0], 1)) > 0.85, "skin tris are on face and hands (%d/%d)" % [skin_face_hands, counts[0]])
	check(counts[2] > maxi(counts[0], maxi(counts[1], maxi(counts[3], counts[4]))), "cloth is the largest surface (%d tris)" % counts[2])

	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
