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
	check(tris_n >= 50000 and tris_n <= 58000, "triangle count up to 58k: %d" % tris_n)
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
	check(int(st.boundary_raw) == 0 and int(st.boundary_cleaned) > 0, "open boundary edges reported before/after: raw glb=%d (zero-area/doubled faces masked them), cleaned=%d, after pin=%d, output=%d" % [st.boundary_raw, st.boundary_cleaned, st.boundary_after_fill, welded_boundary])
	var normals_res := _check_normals(out_a)
	check(bool(normals_res.get("ok", false)), "smooth normals: %s" % str(normals_res.get("msg", "")))
	var outward_res := _check_glb_normals_outward(out_a)
	check(bool(outward_res.get("ok", false)), "exported normals point outward: %s" % str(outward_res.get("msg", "")))

	# --- Back skirt gap closed.
	check(float(st.gap_coverage_before) < 0.2 and float(st.gap_coverage_after) >= 0.98, "back skirt gap coverage %.1f%% -> %.1f%%" % [float(st.gap_coverage_before) * 100.0, float(st.gap_coverage_after) * 100.0])
	var wscale: float = st.world_scale
	var woff: Vector3 = st.world_offset
	var wbal := _winding_report(wtris, wv, wscale, woff)
	check(int(wbal.pin) == 0, "hair pin winding consistent with the bun: %d unbalanced edges near the pin" % int(wbal.pin))
	check(int(wbal.total) <= 80, "winding consistent on the rest: %d unbalanced directed edges out of %d (small non-manifold overlaps inherited from the source at hair/cloth layers)" % [int(wbal.total), int(wbal.edges)])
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

	# --- AC-1: decimation by region (face ears + hands + hair denser, rest as before, total <= 58k).
	var reg: Dictionary = st.region_tris
	var face_r := int(reg.get("face", 0))
	var hand_l_r := int(reg.get("hand_l", 0))
	var hand_r_r := int(reg.get("hand_r", 0))
	var hair_r := int(reg.get("hair", 0))
	var pin_r := int(reg.get("pin", 0))
	var rest_r := int(reg.get("rest", 0))
	check(face_r >= 10000 and face_r <= 12000, "AC-1 face front + ears: %d tris (10-12k)" % face_r)
	check(hand_l_r >= 2700 and hand_l_r <= 3300, "AC-1 left hand: %d tris (~3k)" % hand_l_r)
	check(hand_r_r >= 2700 and hand_r_r <= 3300, "AC-1 right hand: %d tris (~3k)" % hand_r_r)
	check(hair_r + pin_r >= 7400 and hair_r + pin_r <= 8600, "AC-1 hair: %d + pin %d = %d tris (~8k)" % [hair_r, pin_r, hair_r + pin_r])
	check(rest_r >= 30500 and rest_r <= 34500, "AC-1 everything else as before: %d tris" % rest_r)
	check(tris_n <= int(Clean.MAX_TOTAL_TRIS), "AC-1 total %d <= %d tris" % [tris_n, int(Clean.MAX_TOTAL_TRIS)])
	# Independent geometric check of the region counts and face detail (eyelids, lips, nostrils).
	var face_box := 0
	var hand_box_l := 0
	var hand_box_r := 0
	var nose_lip := 0
	var eye_tris := 0
	var face_edge_len := 0.0
	var face_edge_n := 0
	var rest_edge_len := 0.0
	var rest_edge_n := 0
	for t in range(tris_n):
		var fa := _raw(verts[tris[t * 3]], wscale, woff)
		var fb := _raw(verts[tris[t * 3 + 1]], wscale, woff)
		var fc := _raw(verts[tris[t * 3 + 2]], wscale, woff)
		var fcen := (fa + fb + fc) / 3.0
		var fm := int(tri_mat[t])
		var in_face := fm != 1 and fcen.y > 0.29 and fcen.y < 0.45 and absf(fcen.x) < 0.10 and fcen.z > -0.03
		if in_face:
			face_box += 1
			face_edge_len += fa.distance_to(fb) + fb.distance_to(fc) + fc.distance_to(fa)
			face_edge_n += 3
		else:
			rest_edge_len += fa.distance_to(fb) + fb.distance_to(fc) + fc.distance_to(fa)
			rest_edge_n += 3
		if fcen.y > -0.02 and fcen.y < 0.16:
			if fcen.x > 0.22:
				hand_box_l += 1
			elif fcen.x < -0.22:
				hand_box_r += 1
		if fcen.y > 0.315 and fcen.y < 0.365 and absf(fcen.x) < 0.03 and fcen.z > 0.045:
			nose_lip += 1
		if fm == 4:
			eye_tris += 1
	check(face_box >= 9000, "face front + ears triangles in the face box: %d" % face_box)
	check(hand_box_l >= 2500 and hand_box_r >= 2500, "hand box triangles left=%d right=%d" % [hand_box_l, hand_box_r])
	check(nose_lip >= 80, "lips/nostrils zone keeps dense detail: %d tris" % nose_lip)
	check(eye_tris >= 300, "eyelid/eye area detail: %d eye tris" % eye_tris)
	var face_avg := face_edge_len / float(maxi(face_edge_n, 1))
	var rest_avg := rest_edge_len / float(maxi(rest_edge_n, 1))
	check(face_avg < rest_avg * 0.6, "face triangles finer than rest (mean edge %.2f mm vs %.2f mm raw)" % [face_avg * 1000.0, rest_avg * 1000.0])

	# --- AC-2: old lumpy hair stick removed, clean pin = tapered rod + lantern end cap (material hair).
	check(int(st.pin_removed_tris) > 1000 and int(st.pin_attach_loops) == 2 and int(st.pin_built_tris) >= 250, "hair pin: removed %d old stick tris, attached on %d loops, built %d pin tris" % [st.pin_removed_tris, st.pin_attach_loops, st.pin_built_tris])
	var pin_a: Vector3 = Clean.PIN_A
	var pin_b: Vector3 = Clean.PIN_B
	var pin_d: Vector3 = (pin_b - pin_a).normalized()
	var pin_len: float = (pin_b - pin_a).length()
	var left_max_t := 99.0
	var left_near_r := 0.0
	var left_outer_r := 0.0
	var left_max_r := 0.0
	var left_verts := 0
	var right_max_t := -99.0
	var right_max_r := 0.0
	var right_max_r_t := -99.0
	var right_rod_r := 0.0
	var right_tip_r := 0.0
	var right_verts := 0
	for t in range(tris_n):
		if int(tri_mat[t]) != 1:
			continue
		for e in 3:
			var p := _raw(verts[tris[t * 3 + e]], wscale, woff)
			if p.y < 0.41:
				continue
			var rel := p - pin_a
			var tt := rel.dot(pin_d)
			var rad := (rel - pin_d * tt).length()
			if rad > 0.0078 or tt < -0.02 or tt > pin_len + 0.03:
				continue
			if tt < 0.018:
				left_verts += 1
				left_max_t = minf(left_max_t, tt)
				left_max_r = maxf(left_max_r, rad)
				if tt > 0.010:
					left_near_r = maxf(left_near_r, rad)
				elif tt < 0.004:
					left_outer_r = maxf(left_outer_r, rad)
			elif tt > 0.065:
				right_verts += 1
				right_max_t = maxf(right_max_t, tt)
				if rad > right_max_r:
					right_max_r = rad
					right_max_r_t = tt
				if tt > 0.070 and tt < 0.078:
					right_rod_r = maxf(right_rod_r, rad)
				if tt > 0.093:
					right_tip_r = maxf(right_tip_r, rad)
	check(left_verts > 0 and left_max_t < 0.004, "pin left tapered rod present: %d verts, tip at t=%.4f (beyond old end t=0)" % [left_verts, left_max_t])
	check(left_max_r <= 0.0065 and left_near_r > left_outer_r * 1.4, "pin left rod is thin and tapered (max radius %.4f, near %.4f > outer %.4f)" % [left_max_r, left_near_r, left_outer_r])
	check(right_verts > 0 and right_max_t > 0.085, "pin right side present: %d verts, tip at t=%.4f" % [right_verts, right_max_t])
	check(right_max_r >= 0.0062 and right_max_r_t > 0.075 and right_rod_r <= 0.0065, "pin right lantern end cap: bulge radius %.4f at t=%.3f, thin rod %.4f before it (old lumpy stick ~0.010+)" % [right_max_r, right_max_r_t, right_rod_r])
	check(right_tip_r > 0.0 and right_tip_r <= 0.003, "pin right tip closes (radius %.4f)" % right_tip_r)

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
	check(float(st.density_face) > float(st.density_rest) * 3.0, "face denser than rest: %.0f vs %.0f tris/m2 (x%.2f)" % [st.density_face, st.density_rest, float(st.density_face) / float(st.density_rest)])
	check(float(st.density_hands) > float(st.density_rest) * 1.5, "hands denser than rest: %.0f vs %.0f tris/m2 (x%.2f)" % [st.density_hands, st.density_rest, float(st.density_hands) / float(st.density_rest)])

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

func _winding_report(tris: PackedInt32Array, wv: PackedVector3Array, wscale: float, woff: Vector3) -> Dictionary:
	var dir := {}
	for t in range(tris.size() / 3):
		var a := tris[t * 3]
		var b := tris[t * 3 + 1]
		var c := tris[t * 3 + 2]
		for e in 3:
			var u: int = [a, b, c][e]
			var v: int = [a, b, c][(e + 1) % 3]
			if u == v:
				continue
			var k := (u << 24) | v
			dir[k] = int(dir.get(k, 0)) + 1
	var pin_a: Vector3 = Clean.PIN_A
	var pin_d: Vector3 = (Clean.PIN_B - Clean.PIN_A).normalized()
	var total := 0
	var pin_bad := 0
	var edges := 0
	for k in dir:
		edges += 1
		var kk: int = int(k)
		var u2: int = kk >> 24
		var v2: int = kk & 0xFFFFFF
		var rev := (v2 << 24) | u2
		var diff := int(dir[k]) - int(dir.get(rev, 0))
		if diff <= 0:
			continue
		total += diff
		var p := (wv[u2] - woff) / wscale
		var rel := p - pin_a
		var tt := rel.dot(pin_d)
		var rad := (rel - pin_d * tt).length()
		if rad < 0.008 and tt > -0.02 and tt < 0.12:
			pin_bad += diff
	return {"total": total, "pin": pin_bad, "edges": edges}

func _check_glb_normals_outward(path: String) -> Dictionary:
	var bytes := _bytes(path)
	if bytes.size() < 20 or bytes.decode_u32(0) != 0x46546C67:
		return {"ok": false, "msg": "not a GLB file"}
	var json_len := bytes.decode_u32(12)
	if bytes.decode_u32(16) != 0x4E4F534A:
		return {"ok": false, "msg": "first chunk is not JSON"}
	var parsed: Variant = JSON.parse_string(bytes.slice(20, 20 + json_len).get_string_from_utf8())
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"ok": false, "msg": "cannot parse GLB JSON chunk"}
	var gltf: Dictionary = parsed
	var bin_hdr := 20 + json_len
	if bin_hdr + 8 > bytes.size() or bytes.decode_u32(bin_hdr + 4) != 0x004E4942:
		return {"ok": false, "msg": "missing BIN chunk"}
	var bin_off := bin_hdr + 8
	var accessors: Array = gltf.get("accessors", [])
	var views: Array = gltf.get("bufferViews", [])
	var meshes: Array = gltf.get("meshes", [])
	var total := 0
	var outward := 0
	var degenerate := 0
	for mesh_var in meshes:
		var mesh: Dictionary = mesh_var
		for prim_var in mesh.get("primitives", []):
			var prim: Dictionary = prim_var
			var attrs: Dictionary = prim.get("attributes", {})
			if not attrs.has("POSITION") or not attrs.has("NORMAL") or not prim.has("indices"):
				continue
			var pos := _glb_accessor_vec3(bytes, bin_off, accessors, views, int(attrs["POSITION"]))
			var nrm := _glb_accessor_vec3(bytes, bin_off, accessors, views, int(attrs["NORMAL"]))
			var idx := _glb_accessor_indices(bytes, bin_off, accessors, views, int(prim["indices"]))
			if pos.is_empty() or nrm.size() != pos.size() or idx.size() % 3 != 0:
				return {"ok": false, "msg": "malformed POSITION/NORMAL/indices accessors"}
			for t in range(idx.size() / 3):
				var ia := idx[t * 3]
				var ib := idx[t * 3 + 1]
				var ic := idx[t * 3 + 2]
				var a := pos[ia]
				var b := pos[ib]
				var c := pos[ic]
				var fn := (b - a).cross(c - a)
				if fn.length_squared() < 1e-24:
					degenerate += 1
					continue
				total += 1
				if fn.dot(nrm[ia] + nrm[ib] + nrm[ic]) > 0.0:
					outward += 1
	if total == 0:
		return {"ok": false, "msg": "no triangles read from GLB"}
	var ratio := float(outward) / float(total)
	return {
		"ok": ratio >= 0.98,
		"msg": "%.2f%% of triangles (%d/%d, %d degenerate skipped) have dot(face, vertex normals) > 0" % [ratio * 100.0, outward, total, degenerate],
	}

func _glb_accessor_vec3(bytes: PackedByteArray, bin_off: int, accessors: Array, views: Array, acc_idx: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	if acc_idx < 0 or acc_idx >= accessors.size():
		return out
	var acc: Dictionary = accessors[acc_idx]
	if int(acc.get("componentType", 0)) != 5126 or str(acc.get("type", "")) != "VEC3":
		return out
	var view: Dictionary = views[int(acc.get("bufferView", -1))]
	var base := bin_off + int(view.get("byteOffset", 0)) + int(acc.get("byteOffset", 0))
	var stride := int(view.get("byteStride", 12))
	var count := int(acc.get("count", 0))
	for i in range(count):
		var o := base + i * stride
		if o + 12 > bytes.size():
			return PackedVector3Array()
		out.append(Vector3(bytes.decode_float(o), bytes.decode_float(o + 4), bytes.decode_float(o + 8)))
	return out

func _glb_accessor_indices(bytes: PackedByteArray, bin_off: int, accessors: Array, views: Array, acc_idx: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if acc_idx < 0 or acc_idx >= accessors.size():
		return out
	var acc: Dictionary = accessors[acc_idx]
	var comp := int(acc.get("componentType", 0))
	if str(acc.get("type", "")) != "SCALAR" or not (comp in [5121, 5123, 5125]):
		return out
	var view: Dictionary = views[int(acc.get("bufferView", -1))]
	var base := bin_off + int(view.get("byteOffset", 0)) + int(acc.get("byteOffset", 0))
	var elem := 1 if comp == 5121 else (2 if comp == 5123 else 4)
	var stride := int(view.get("byteStride", elem))
	var count := int(acc.get("count", 0))
	for i in range(count):
		var o := base + i * stride
		if o + elem > bytes.size():
			return PackedInt32Array()
		if comp == 5121:
			out.append(bytes[o])
		elif comp == 5123:
			out.append(bytes.decode_u16(o))
		else:
			out.append(bytes.decode_u32(o))
	return out

func _check_normals(path: String) -> Dictionary:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return {"ok": false, "msg": "cannot reload output"}
	var scene := doc.generate_scene(state)
	var meshes: Array = []
	_collect_meshes(scene, meshes)
	if meshes.size() != 1:
		return {"ok": false, "msg": "expected one mesh"}
	var mesh: Mesh = (meshes[0] as MeshInstance3D).mesh
	var pos_normal := {}
	var bad_unit := 0
	var bad_smooth := 0
	var total_v := 0
	for s in range(mesh.get_surface_count()):
		var arr: Array = mesh.surface_get_arrays(s)
		if arr[Mesh.ARRAY_NORMAL] == null:
			return {"ok": false, "msg": "surface %d has no normals" % s}
		var sv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var sn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		if sn.size() != sv.size():
			return {"ok": false, "msg": "surface %d normal count mismatch" % s}
		for i in range(sv.size()):
			total_v += 1
			var n := sn[i]
			if absf(n.length() - 1.0) > 0.002:
				bad_unit += 1
			var pk := sv[i]
			if pos_normal.has(pk):
				var prev: Vector3 = pos_normal[pk]
				if prev.dot(n) < 0.9995:
					bad_smooth += 1
			else:
				pos_normal[pk] = n
	if bad_unit > 0 or bad_smooth > 0:
		return {"ok": false, "msg": "%d non-unit normals, %d seamed normals at shared positions" % [bad_unit, bad_smooth]}
	return {"ok": true, "msg": "%d normals: all unit length, welded positions share one smooth normal" % total_v}
