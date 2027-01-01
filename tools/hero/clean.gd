extends SceneTree
## hero_high.glb -> low.glb (story 004a-hero-clean).
## Usage: godot --headless --path . --script res://tools/hero/clean.gd -- [input.glb] [output.glb]
## Defaults: res://hero_src/hero_high.glb -> res://hero_src/low.glb.
## Deterministic; pure GDScript; prints what was read, written and skipped.

const TARGET_TRIS := 45000
const MIN_TRIS := 40000
const MAX_TRIS := 50000
const DRAWING_PX := 1536
const FRAME_WORLD := 1.80 * 1.1 / 0.95
const MATERIALS := ["skin", "hair", "cloth", "boots", "eyes"]
const MATERIAL_COLORS := {
	"skin": Color(0.78, 0.60, 0.50),
	"hair": Color(0.13, 0.11, 0.10),
	"cloth": Color(0.18, 0.20, 0.27),
	"boots": Color(0.15, 0.15, 0.14),
	"eyes": Color(0.05, 0.05, 0.05),
}
# Raw-space tuning (see REPORT.md: measured from hero_high cross-sections and drawings).
const GAP_X_MAX := 0.05
const GAP_Z_MAX := -0.03
const GAP_Y_TOP := -0.02
const GAP_Y_FADE := -0.045
const GAP_Y_BOTTOM := -0.215
const GAP_SHIFT := 0.020
const PIN_Y_MIN := 0.415
const PIN_Y_FULL := 0.432
const BOOT_TOP_RAW := -0.205
const ARM_CUT_Y := 0.20
const ARM_X_CUT := 0.095
const ARM_MIN_Y := 0.0
const EYE_LEFT := Vector2(-0.019, 0.387)
const EYE_RIGHT := Vector2(0.017, 0.387)
const EYE_RADII := Vector2(0.0075, 0.0085)

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var input_path := "res://hero_src/hero_high.glb"
	var output_path := "res://hero_src/low.glb"
	if args.size() >= 1 and args[0] != "":
		input_path = args[0]
	if args.size() >= 2 and args[1] != "":
		output_path = args[1]
	if args.size() > 2:
		push_error("usage: clean.gd -- [input.glb] [output.glb]")
		quit(2)
		return
	var result := clean_file(input_path, output_path, true)
	quit(0 if result.get("ok", false) else 1)

static func clean_file(input_path: String, output_path: String, verbose := true) -> Dictionary:
	var log_lines: Array[String] = []
	var stats: Dictionary = {"ok": false}
	var abs_in := ProjectSettings.globalize_path(input_path)
	var abs_out := ProjectSettings.globalize_path(output_path)
	if abs_in == abs_out:
		printerr("clean: refusing to overwrite the source file: ", input_path)
		return stats
	if not FileAccess.file_exists(input_path):
		printerr("clean: input file not found: ", input_path)
		return stats
	var read_mesh := _read_glb(input_path)
	if not read_mesh.get("ok", false):
		printerr("clean: cannot read a mesh from ", input_path, ": ", read_mesh.get("error", "unknown error"))
		return stats
	log_lines.append("clean: read %s (%d verts, %d tris)" % [input_path, read_mesh.verts.size(), read_mesh.tris.size() / 3])
	var drawings := _load_drawings(input_path.get_base_dir())
	if not drawings.get("ok", false):
		printerr("clean: missing drawings next to input: ", drawings.get("error", ""))
		return stats
	var out_dir := output_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(out_dir)):
		printerr("clean: output directory does not exist: ", out_dir)
		return stats

	# --- 1. Weld, drop degenerate / duplicate faces, remove floating bits.
	var src_verts: PackedVector3Array = read_mesh.verts
	var src_tris: PackedInt32Array = read_mesh.tris
	var bounds := _bounds(src_verts)
	var height_raw: float = bounds.size.y
	if height_raw <= 0.0001:
		printerr("clean: degenerate input mesh (zero height)")
		return stats
	var scale: float = 1.80 / height_raw
	var center_x: float = bounds.position.x + bounds.size.x * 0.5
	var center_z: float = bounds.position.z + bounds.size.z * 0.5
	var min_y: float = bounds.position.y
	var raw_bounds_check := _bounds(src_verts)

	var weld := _weld(src_verts)
	var verts: PackedVector3Array = weld.verts
	var remap: PackedInt32Array = weld.remap
	var unique_src_tris := src_tris.size() / 3
	var tris := PackedInt32Array()
	var tri_seen := {}
	var degen_count := 0
	var dup_count := 0
	for t in range(unique_src_tris):
		var a := remap[src_tris[t * 3]]
		var b := remap[src_tris[t * 3 + 1]]
		var c := remap[src_tris[t * 3 + 2]]
		if a == b or b == c or a == c:
			degen_count += 1
			continue
		var sorted := _sort3(a, b, c)
		var key := (int(sorted[0]) << 40) | (int(sorted[1]) << 20) | int(sorted[2])
		if tri_seen.has(key):
			dup_count += 1
			continue
		tri_seen[key] = true
		tris.append(a)
		tris.append(b)
		tris.append(c)
	log_lines.append("clean: welded %d -> %d verts; dropped %d degenerate and %d duplicate tris" % [src_verts.size(), verts.size(), degen_count, dup_count])

	var comps := _components(verts.size(), tris)
	var main_root: int = comps.best
	var kept_tris := PackedInt32Array()
	var removed_tris := 0
	for t in range(tris.size() / 3):
		if comps.root[tris[t * 3]] == main_root:
			kept_tris.append(tris[t * 3])
			kept_tris.append(tris[t * 3 + 1])
			kept_tris.append(tris[t * 3 + 2])
		else:
			removed_tris += 1
	tris = kept_tris
	# compact vertices (drop vertices only in removed components)
	var used_new := PackedInt32Array()
	used_new.resize(verts.size())
	used_new.fill(-1)
	var compact := PackedVector3Array()
	for i in range(tris.size()):
		var v := tris[i]
		if used_new[v] == -1:
			used_new[v] = compact.size()
			compact.append(verts[v])
		tris[i] = used_new[v]
	var floating_comps: int = comps.count - 1
	verts = compact
	log_lines.append("clean: removed %d floating components (%d tris, %d verts skipped)" % [floating_comps, removed_tris, verts.size() - comps.best_size])
	var boundary_cleaned: int = _boundary_count(verts, tris)
	log_lines.append("clean: source open boundary edges: raw=%d, after weld/dedup/degen=%d" % [read_mesh.boundary_raw, boundary_cleaned])

	# --- 1b. Zip hairline cracks left where zero-area / doubled faces were dropped.
	var zip := _zip_boundary_cracks(verts, tris)
	verts = zip.verts
	tris = zip.tris
	log_lines.append("clean: zipped %d boundary vertex pairs (%d passes); open boundary edges %d -> %d" % [zip.pairs, zip.passes, boundary_cleaned, _boundary_count(verts, tris)])

	# --- 2. Close the gap in the back of the robe skirt.
	var gap_before := _back_coverage(verts, tris)
	_close_back_gap(verts)
	var gap_after := _back_coverage(verts, tris)
	log_lines.append("clean: back skirt gap coverage %.1f%% -> %.1f%% (%d/%d grid rays hit the back panel)" % [gap_before * 100.0, gap_after * 100.0, int(gap_after * _GAP_TOTAL), _GAP_TOTAL])

	# --- 3. Smooth the lumpy hair pin.
	var rough_before := _pin_roughness(verts, tris)
	_smooth_pin(verts, tris)
	var rough_after := _pin_roughness(verts, tris)
	log_lines.append("clean: hair pin roughness %.5f -> %.5f (%.0f%% lower)" % [rough_before, rough_after, (1.0 - rough_after / maxf(rough_before, 1e-9)) * 100.0])

	# --- 4. Fill open boundary loops (tiny holes) so the mesh is watertight.
	var boundary_before_fill := _boundary_count(verts, tris)
	var filled := _fill_boundary_loops(verts, tris)
	var boundary_after_fill := _boundary_count(verts, tris)
	log_lines.append("clean: filled %d boundary loop holes (+%d tris); open boundary edges %d -> %d" % [filled.loops, filled.tris, boundary_before_fill, boundary_after_fill])

	# --- 5. Separate arms from the torso below the shoulder line (vertex split, geometry unchanged).
	var arm_reach_before := _arm_flood_reaches_torso(verts, tris, ARM_CUT_Y)
	var arm_cut := _cut_arm_bridges(verts, tris)
	verts = arm_cut.verts
	tris = arm_cut.tris
	var arm_reach_below := _arm_flood_reaches_torso(verts, tris, ARM_CUT_Y)
	var arm_reach_full := _arm_flood_reaches_torso(verts, tris, INF)
	var pre_decimate_tris := tris.size() / 3
	log_lines.append("clean: arm bridges cut: %d spanning tris split, %d seam edges, %d vertices duplicated (below y_raw %.3f); hand->torso below cut: %s -> %s, full connectivity through shoulder: %s" % [arm_cut.bridge_tris, arm_cut.seam_edges, arm_cut.duplicated, ARM_CUT_Y, arm_reach_before, arm_reach_below, arm_reach_full])

	# --- 6. Decimate to 40-50k tris (meshoptimizer LOD via SurfaceTool).
	var lod := _decimate(verts, tris, TARGET_TRIS)
	if not lod.get("ok", false):
		printerr("clean: decimation failed: ", lod.get("error", ""))
		return stats
	verts = lod.verts
	tris = lod.tris
	var decimate_cracks := _close_welded_cracks(verts, tris)
	tris = decimate_cracks.tris
	log_lines.append("clean: decimated %d -> %d tris (target %d); closed %d crack edges left by simplification" % [pre_decimate_tris, tris.size() / 3, TARGET_TRIS, decimate_cracks.added])

	# --- 7. Surfaces from position + drawing colours.
	var materials := _classify(verts, tris, drawings, scale, Vector3(center_x, min_y, center_z))
	log_lines.append("clean: surfaces skin=%d hair=%d cloth=%d boots=%d eyes=%d tris" % [_count_mat(materials.tri_mat, "skin"), _count_mat(materials.tri_mat, "hair"), _count_mat(materials.tri_mat, "cloth"), _count_mat(materials.tri_mat, "boots"), _count_mat(materials.tri_mat, "eyes")])

	# --- 8. World transform: scale 1.80/height, min y = 0, centre x = z = 0.
	var world_verts := PackedVector3Array()
	world_verts.resize(verts.size())
	for i in range(verts.size()):
		var p := verts[i]
		world_verts[i] = Vector3((p.x - center_x) * scale, (p.y - min_y) * scale, (p.z - center_z) * scale)
	# Final fit: simplification / smoothing can move the extreme vertices by a fraction of a
	# millimetre; fit the result back to exactly 1.80 m, feet on y=0 and centred x/z.
	var wb0 := _bounds(world_verts)
	var fit := 1.80 / maxf(wb0.size.y, 1e-6)
	var wcx := wb0.position.x + wb0.size.x * 0.5
	var wcz := wb0.position.z + wb0.size.z * 0.5
	for i in range(world_verts.size()):
		var q := world_verts[i]
		world_verts[i] = Vector3((q.x - wcx) * fit, (q.y - wb0.position.y) * fit, (q.z - wcz) * fit)
	var world_bounds := _bounds(world_verts)
	var feet := _feet_contact(world_verts, tris)
	log_lines.append("clean: world transform scale %.6f, final fit x%.6f; bounds y %.4f..%.4f (height %.4f m), x %.4f..%.4f, z %.4f..%.4f; feet min y left=%.4f right=%.4f" % [scale, fit, world_bounds.position.y, world_bounds.end.y, world_bounds.size.y, world_bounds.position.x, world_bounds.end.x, world_bounds.position.z, world_bounds.end.z, feet.left, feet.right])

	# --- 9. Density check (face and hands denser than the rest).
	var densities := _densities(verts, tris, scale, Vector3(center_x, min_y, center_z))
	log_lines.append("clean: density face=%.1f hands=%.1f rest=%.1f tris/m2 (x%.2f, x%.2f)" % [densities.face, densities.hands, densities.rest, densities.face / maxf(densities.rest, 1e-9), densities.hands / maxf(densities.rest, 1e-9)])

	# --- 10. Build mesh (normals + 5 surfaces), write GLB.
	var baked := _bake_mesh(world_verts, tris, materials.tri_mat)
	var bounds_after := {
		"position": world_bounds.position,
		"size": world_bounds.size,
	}
	var out_ok := _write_glb(output_path, baked)
	if not out_ok:
		printerr("clean: failed to write ", output_path)
		return stats
	# Re-read to verify what was written.
	var check := _read_glb(output_path)
	if not check.get("ok", false):
		printerr("clean: wrote ", output_path, " but cannot read it back")
		return stats
	var welded_check := _weld(check.verts)
	var welded_boundary := _boundary_count(welded_check.verts, _remap_tris(check.tris, welded_check.remap))
	log_lines.append("clean: wrote %s: 1 mesh, %d surfaces [%s], %d tris, %d verts, index-boundary=%d, welded-boundary=%d, uv_arrays=%d" % [output_path, check.surfaces.size(), ", ".join(check.surfaces), check.tris.size() / 3, check.verts.size(), _boundary_count(check.verts, check.tris), welded_boundary, check.uv_layers])

	stats = {
		"ok": true,
		"input": input_path,
		"output": output_path,
		"tris": check.tris.size() / 3,
		"verts": check.verts.size(),
		"surfaces": check.surfaces,
		"height": world_bounds.size.y,
		"min_y": world_bounds.position.y,
		"center_x": world_bounds.get_center().x,
		"center_z": world_bounds.get_center().z,
		"feet_left_min_y": feet.left,
		"feet_right_min_y": feet.right,
		"boundary_raw": read_mesh.boundary_raw,
		"boundary_cleaned": boundary_before_fill,
		"boundary_after_fill": boundary_after_fill,
		"boundary_index_output": _boundary_count(check.verts, check.tris),
		"boundary_welded_output": welded_boundary,
		"floating_components_removed": floating_comps,
		"floating_tris_removed": removed_tris,
		"degenerate_tris_dropped": degen_count,
		"duplicate_tris_dropped": dup_count,
		"holes_filled": filled.loops,
		"gap_coverage_before": gap_before,
		"gap_coverage_after": gap_after,
		"pin_roughness_before": rough_before,
		"pin_roughness_after": rough_after,
		"bridges_cut": arm_cut.bridge_tris,
		"seam_edges_cut": arm_cut.seam_edges,
		"vertices_duplicated": arm_cut.duplicated,
		"arm_reach_below_cut_before": arm_reach_before,
		"arm_reach_below_cut_after": arm_reach_below,
		"arm_reach_full_after": arm_reach_full,
		"decimate_cracks_closed": decimate_cracks.added,
		"world_scale": scale * fit,
		"world_offset": Vector3(-(center_x * scale + wcx) * fit, -(min_y * scale + wb0.position.y) * fit, -(center_z * scale + wcz) * fit),
		"density_face": densities.face,
		"density_hands": densities.hands,
		"density_rest": densities.rest,
		"material_tris": {
			"skin": _count_mat(materials.tri_mat, "skin"),
			"hair": _count_mat(materials.tri_mat, "hair"),
			"cloth": _count_mat(materials.tri_mat, "cloth"),
			"boots": _count_mat(materials.tri_mat, "boots"),
			"eyes": _count_mat(materials.tri_mat, "eyes"),
		},
		"uv_layers": check.uv_layers,
		"bounds": bounds_after,
	}
	if verbose:
		for line in log_lines:
			print(line)
	return stats

static func _count_mat(tri_mat: PackedByteArray, name: String) -> int:
	var idx := MATERIALS.find(name)
	var n := 0
	for m in tri_mat:
		if m == idx:
			n += 1
	return n

# --------------------------------------------------------------------------
# GLB read / write

static func _read_glb(path: String) -> Dictionary:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(path, state)
	if err != OK:
		return {"ok": false, "error": "GLTF append error %d" % err}
	var scene := doc.generate_scene(state)
	if scene == null:
		return {"ok": false, "error": "empty scene"}
	var meshes: Array = []
	_collect_meshes(scene, meshes)
	if meshes.size() == 0:
		return {"ok": false, "error": "no MeshInstance3D"}
	var mi := meshes[0] as MeshInstance3D
	if mi.mesh == null:
		return {"ok": false, "error": "empty mesh"}
	var mesh := mi.mesh
	var verts := PackedVector3Array()
	var tris := PackedInt32Array()
	var tri_mat := PackedByteArray()
	var uv_layers := 0
	var surfaces: Array[String] = []
	for s in range(mesh.get_surface_count()):
		var arrays := mesh.surface_get_arrays(s)
		if arrays[Mesh.ARRAY_VERTEX] == null:
			continue
		var sv: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var base := verts.size()
		verts.append_array(sv)
		if arrays[Mesh.ARRAY_TEX_UV] != null and arrays[Mesh.ARRAY_TEX_UV].size() > 0:
			uv_layers += 1
		var mat := mesh.surface_get_material(s)
		var mname := ""
		if mat != null and mat.resource_name != "":
			mname = mat.resource_name
		else:
			mname = mesh.surface_get_name(s)
		surfaces.append(mname)
		var mat_idx := MATERIALS.find(mname)
		if mat_idx < 0:
			mat_idx = 255
		if arrays[Mesh.ARRAY_INDEX] != null and arrays[Mesh.ARRAY_INDEX].size() > 0:
			var si: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			for i in si:
				tris.append(base + i)
				if tris.size() % 3 == 0:
					tri_mat.append(mat_idx)
		else:
			for i in range(sv.size()):
				tris.append(base + i)
				if tris.size() % 3 == 0:
					tri_mat.append(mat_idx)
	# apply node transform to vertices if any
	var xf := mi.transform
	if not xf.is_equal_approx(Transform3D.IDENTITY):
		for i in range(verts.size()):
			verts[i] = xf * verts[i]
	var boundary_raw := _boundary_count(verts, tris)
	return {
		"ok": true,
		"verts": verts,
		"tris": tris,
		"tri_mat": tri_mat,
		"uv_layers": uv_layers,
		"surfaces": surfaces,
		"boundary_raw": boundary_raw,
	}

static func _collect_meshes(node: Node, out: Array) -> void:
	if node is MeshInstance3D:
		out.append(node)
	for c in node.get_children():
		_collect_meshes(c, out)

static func _write_glb(path: String, baked: Dictionary) -> bool:
	var mesh := ArrayMesh.new()
	mesh.resource_name = "hero_low"
	var world_verts: PackedVector3Array = baked.verts
	var normals: PackedVector3Array = baked.normals
	for m in range(MATERIALS.size()):
		var mname: String = MATERIALS[m]
		var indices: PackedInt32Array = baked.surface_indices[m]
		if indices.size() == 0:
			continue
		var lmap := {}
		var sv := PackedVector3Array()
		var sn := PackedVector3Array()
		var si := PackedInt32Array()
		for idx in indices:
			if not lmap.has(idx):
				lmap[idx] = sv.size()
				sv.append(world_verts[idx])
				sn.append(normals[idx])
			si.append(lmap[idx])
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = sv
		arrays[Mesh.ARRAY_NORMAL] = sn
		arrays[Mesh.ARRAY_INDEX] = si
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var surf := mesh.get_surface_count() - 1
		mesh.surface_set_name(surf, mname)
		var mat := StandardMaterial3D.new()
		mat.resource_name = mname
		mat.albedo_color = MATERIAL_COLORS[mname]
		mat.roughness = 0.75
		mat.metallic = 0.0
		mesh.surface_set_material(surf, mat)
	if mesh.get_surface_count() == 0:
		return false
	var root := Node3D.new()
	root.name = "HeroLow"
	var mi := MeshInstance3D.new()
	mi.name = "Hero"
	mi.mesh = mesh
	root.add_child(mi)
	mi.owner = root
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_scene(root, state)
	if err != OK:
		printerr("clean: GLTF append_from_scene failed: ", err)
		return false
	var abs_path := ProjectSettings.globalize_path(path)
	var werr := doc.write_to_filesystem(state, abs_path)
	if werr != OK:
		printerr("clean: GLTF write failed: ", werr)
		return false
	root.free()
	return true

# --------------------------------------------------------------------------
# Geometry helpers

static func _weld(verts: PackedVector3Array) -> Dictionary:
	var seen := {}
	var remap := PackedInt32Array()
	remap.resize(verts.size())
	var out := PackedVector3Array()
	for i in range(verts.size()):
		var p := verts[i]
		if seen.has(p):
			remap[i] = seen[p]
		else:
			var ni := out.size()
			seen[p] = ni
			out.append(p)
			remap[i] = ni
	return {"verts": out, "remap": remap}

static func _remap_tris(tris: PackedInt32Array, remap: PackedInt32Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(tris.size())
	for i in range(tris.size()):
		out[i] = remap[tris[i]]
	return out

# Hairline cracks left after dropped zero-area / doubled faces come in pairs of boundary
# rails ~0.5-3 mm apart; zipping snaps each paired rail vertex pair together, which welds
# the two sides of the crack shut without moving the surface visibly.
const ZIP_TOL := 0.008

static func _zip_boundary_cracks(verts: PackedVector3Array, tris: PackedInt32Array) -> Dictionary:
	var total_pairs := 0
	var passes := 0
	var cur_verts := verts
	var cur_tris := tris
	for pass_i in range(20):
		var edge_count := {}
		for t in range(cur_tris.size() / 3):
			var a := cur_tris[t * 3]
			var b := cur_tris[t * 3 + 1]
			var c := cur_tris[t * 3 + 2]
			for e in 3:
				var u: int = [a, b, c][e]
				var v: int = [a, b, c][(e + 1) % 3]
				if u == v:
					continue
				var k := (mini(u, v) << 24) | maxi(u, v)
				edge_count[k] = edge_count.get(k, 0) + 1
		var boundary: Array = []
		var bset := {}
		for k in edge_count:
			if edge_count[k] == 1:
				var kk: int = int(k)
				var u: int = kk >> 24
				var v: int = kk & 0xFFFFFF
				boundary.append([u, v])
				bset[u] = true
				bset[v] = true
		if boundary.size() == 0:
			break
		var bverts: Array = bset.keys()
		bverts.sort()
		var badj := {}
		for e in boundary:
			var bu: int = e[0]
			var bv: int = e[1]
			if not badj.has(bu):
				badj[bu] = []
			if not badj.has(bv):
				badj[bv] = []
			badj[bu].append(bv)
			badj[bv].append(bu)
		var nearest := {}
		for i in bverts:
			var pi: Vector3 = cur_verts[i]
			var bd := ZIP_TOL * ZIP_TOL
			var bj := -1
			var adj_i: Array = badj.get(i, [])
			for j in bverts:
				if j == i or adj_i.has(j):
					continue
				var d := pi.distance_squared_to(cur_verts[j])
				if d < bd or (d == bd and j < bj):
					bd = d
					bj = j
			if bj != -1:
				nearest[i] = bj
		var pairs: Array = []
		var used := {}
		# An isolated boundary edge (both ends have degree 1) is a pinch: collapse it.
		for e in boundary:
			var bu: int = e[0]
			var bv: int = e[1]
			if used.has(bu) or used.has(bv):
				continue
			if badj[bu].size() == 1 and badj[bv].size() == 1:
				pairs.append([bu, bv])
				used[bu] = true
				used[bv] = true
		for i in bverts:
			if used.has(i) or not nearest.has(i):
				continue
			var j: int = nearest[i]
			if used.has(j):
				continue
			if nearest.get(j, -1) == i:
				pairs.append([i, j])
				used[i] = true
				used[j] = true
		if pairs.size() == 0:
			# fallback: greedy closest pairing
			var cand: Array = []
			for i in bverts:
				var pi: Vector3 = cur_verts[i]
				var adj_i: Array = badj.get(i, [])
				for j in bverts:
					if j <= i or adj_i.has(j):
						continue
					var d := pi.distance_squared_to(cur_verts[j])
					if d <= ZIP_TOL * ZIP_TOL:
						cand.append([d, i, j])
			cand.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and (a[1] < b[1] or (a[1] == b[1] and a[2] < b[2]))))
			for c in cand:
				var i: int = c[1]
				var j: int = c[2]
				if used.has(i) or used.has(j):
					continue
				pairs.append([i, j])
				used[i] = true
				used[j] = true
		if pairs.size() == 0:
			break
		passes += 1
		total_pairs += pairs.size()
		var moved := {}
		for p in pairs:
			var i: int = p[0]
			var j: int = p[1]
			var mid := (cur_verts[i] + cur_verts[j]) * 0.5
			cur_verts[i] = mid
			cur_verts[j] = mid
			moved[i] = true
			moved[j] = true
		# weld all coincident positions and drop any collapsed triangles
		var weld := _weld(cur_verts)
		var wv: PackedVector3Array = weld.verts
		var rm: PackedInt32Array = weld.remap
		var nt := PackedInt32Array()
		var tri_keys := {}
		for t in range(cur_tris.size() / 3):
			var a := rm[cur_tris[t * 3]]
			var b := rm[cur_tris[t * 3 + 1]]
			var c := rm[cur_tris[t * 3 + 2]]
			if a == b or b == c or a == c:
				continue
			var s := _sort3(a, b, c)
			var tk := (int(s[0]) << 40) | (int(s[1]) << 20) | int(s[2])
			if tri_keys.has(tk):
				continue
			tri_keys[tk] = true
			nt.append(a)
			nt.append(b)
			nt.append(c)
		cur_verts = wv
		cur_tris = nt
	return {"verts": cur_verts, "tris": cur_tris, "pairs": total_pairs, "passes": passes}

static func _bounds(verts: PackedVector3Array) -> AABB:
	if verts.size() == 0:
		return AABB()
	var mn := verts[0]
	var mx := verts[0]
	for p in verts:
		mn = Vector3(minf(mn.x, p.x), minf(mn.y, p.y), minf(mn.z, p.z))
		mx = Vector3(maxf(mx.x, p.x), maxf(mx.y, p.y), maxf(mx.z, p.z))
	return AABB(mn, mx - mn)

static func _sort3(a: int, b: int, c: int) -> PackedInt32Array:
	var x := a
	var y := b
	var z := c
	if x > y:
		var t := x
		x = y
		y = t
	if y > z:
		var t2 := y
		y = z
		z = t2
	if x > y:
		var t3 := x
		x = y
		y = t3
	return PackedInt32Array([x, y, z])

static func _components(nv: int, tris: PackedInt32Array) -> Dictionary:
	var uf := PackedInt32Array()
	uf.resize(nv)
	for i in range(nv):
		uf[i] = i
	for t in range(tris.size() / 3):
		_union(uf, tris[t * 3], tris[t * 3 + 1])
		_union(uf, tris[t * 3], tris[t * 3 + 2])
	var roots := PackedInt32Array()
	roots.resize(nv)
	var sizes := {}
	for i in range(nv):
		var r := _find(uf, i)
		roots[i] = r
		sizes[r] = sizes.get(r, 0) + 1
	var best := 0
	var best_size := -1
	for r in sizes:
		if sizes[r] > best_size or (sizes[r] == best_size and r < best):
			best_size = sizes[r]
			best = r
	return {"root": roots, "best": best, "best_size": best_size, "count": sizes.size()}

static func _find(uf: PackedInt32Array, x: int) -> int:
	var r := x
	while uf[r] != r:
		r = uf[r]
	while uf[x] != r:
		var n := uf[x]
		uf[x] = r
		x = n
	return r

static func _union(uf: PackedInt32Array, a: int, b: int) -> void:
	var ra := _find(uf, a)
	var rb := _find(uf, b)
	if ra != rb:
		uf[rb] = ra

static func _boundary_count(verts: PackedVector3Array, tris: PackedInt32Array) -> int:
	var counts := {}
	for t in range(tris.size() / 3):
		var a := tris[t * 3]
		var b := tris[t * 3 + 1]
		var c := tris[t * 3 + 2]
		for e in 3:
			var u: int = [a, b, c][e]
			var v: int = [a, b, c][(e + 1) % 3]
			if u == v:
				continue
			var k := (mini(u, v) << 24) | maxi(u, v)
			counts[k] = counts.get(k, 0) + 1
	var n := 0
	for k in counts:
		if counts[k] == 1:
			n += 1
	return n

static func _adjacency(nv: int, tris: PackedInt32Array) -> Array:
	var adj: Array = []
	adj.resize(nv)
	for i in range(nv):
		adj[i] = [] as Array[int]
	for t in range(tris.size() / 3):
		var a := tris[t * 3]
		var b := tris[t * 3 + 1]
		var c := tris[t * 3 + 2]
		for e in 3:
			var u: int = [a, b, c][e]
			var v: int = [a, b, c][(e + 1) % 3]
			if u != v:
				var au: Array = adj[u]
				if not au.has(v):
					au.append(v)
				var av: Array = adj[v]
				if not av.has(u):
					av.append(u)
	return adj

# --------------------------------------------------------------------------
# Back skirt gap closing (raw space)

static func _smoothstep(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / (edge1 - edge0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)

static func _close_back_gap(verts: PackedVector3Array) -> void:
	var r_outer := 0.06
	var overlap := -0.006
	for i in range(verts.size()):
		var p := verts[i]
		if p.y > GAP_Y_TOP or p.y < GAP_Y_BOTTOM:
			continue
		if p.z > GAP_Z_MAX or p.z < -0.11:
			continue
		var r := absf(p.x)
		if r >= r_outer or r < 0.0001:
			continue
		# Gap half-width measured from cross-sections: ~23 mm at the hem, ~8 mm near the top.
		var hem := clampf((-0.045 - p.y) / 0.155, 0.0, 1.0)
		var r_in := lerpf(0.008, 0.023, hem)
		var slope := (r_outer - overlap) / (r_outer - r_in)
		var mapped := maxf(overlap, overlap + slope * (r - r_in))
		var wy := _smoothstep(GAP_Y_TOP, GAP_Y_FADE, p.y)
		var wz := _smoothstep(GAP_Z_MAX, GAP_Z_MAX - 0.015, p.z)
		var new_r := lerpf(r, mapped, wy * wz)
		verts[i].x = signf(p.x) * new_r

const _GAP_NX := 25
const _GAP_NY := 41
const _GAP_X0 := -0.012
const _GAP_X1 := 0.012
const _GAP_Y0 := -0.200
const _GAP_Y1 := -0.040
const _GAP_TOTAL := _GAP_NX * _GAP_NY

static func _back_coverage(verts: PackedVector3Array, tris: PackedInt32Array) -> float:
	var best := PackedFloat32Array()
	best.resize(_GAP_TOTAL)
	best.fill(0.0)
	var dx := (_GAP_X1 - _GAP_X0) / _GAP_NX
	var dy := (_GAP_Y1 - _GAP_Y0) / _GAP_NY
	for t in range(tris.size() / 3):
		var a := verts[tris[t * 3]]
		var b := verts[tris[t * 3 + 1]]
		var c := verts[tris[t * 3 + 2]]
		var minx := minf(a.x, minf(b.x, c.x))
		var maxx := maxf(a.x, maxf(b.x, c.x))
		var miny := minf(a.y, minf(b.y, c.y))
		var maxy := maxf(a.y, maxf(b.y, c.y))
		if maxx < _GAP_X0 or minx > _GAP_X1 or maxy < _GAP_Y0 or miny > _GAP_Y1:
			continue
		if minf(a.z, minf(b.z, c.z)) > -0.04:
			continue
		var den := (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
		if absf(den) < 1e-12:
			continue
		var ix0 := clampi(int(floorf((maxf(minx, _GAP_X0) - _GAP_X0) / dx)), 0, _GAP_NX - 1)
		var ix1 := clampi(int(floorf((minf(maxx, _GAP_X1) - _GAP_X0) / dx)), 0, _GAP_NX - 1)
		var iy0 := clampi(int(floorf((maxf(miny, _GAP_Y0) - _GAP_Y0) / dy)), 0, _GAP_NY - 1)
		var iy1 := clampi(int(floorf((minf(maxy, _GAP_Y1) - _GAP_Y0) / dy)), 0, _GAP_NY - 1)
		for iy in range(iy0, iy1 + 1):
			var py := _GAP_Y0 + (iy + 0.5) * dy
			for ix in range(ix0, ix1 + 1):
				var px := _GAP_X0 + (ix + 0.5) * dx
				var w0 := ((b.y - c.y) * (px - c.x) + (c.x - b.x) * (py - c.y)) / den
				var w1 := ((c.y - a.y) * (px - c.x) + (a.x - c.x) * (py - c.y)) / den
				var w2 := 1.0 - w0 - w1
				if w0 < -1e-6 or w1 < -1e-6 or w2 < -1e-6:
					continue
				var z := w0 * a.z + w1 * b.z + w2 * c.z
				if z < -0.04 and z < best[iy * _GAP_NX + ix]:
					best[iy * _GAP_NX + ix] = z
	var hit := 0
	for v in best:
		if v < -0.04:
			hit += 1
	return float(hit) / float(_GAP_TOTAL)

# --------------------------------------------------------------------------
# Hair pin smoothing (raw space, Taubin lambda/mu)

static func _pin_weight(y: float) -> float:
	return _smoothstep(PIN_Y_MIN, PIN_Y_FULL, y)

static func _pin_roughness(verts: PackedVector3Array, tris: PackedInt32Array) -> float:
	var adj := _adjacency(verts.size(), tris)
	var total := 0.0
	var count := 0
	for i in range(verts.size()):
		if verts[i].y <= PIN_Y_FULL:
			continue
		var nb: Array = adj[i]
		if nb.size() == 0:
			continue
		var avg := Vector3.ZERO
		for j in nb:
			avg += verts[j]
		avg /= float(nb.size())
		total += verts[i].distance_to(avg)
		count += 1
	return total / float(maxi(count, 1))

static func _smooth_pin(verts: PackedVector3Array, tris: PackedInt32Array) -> void:
	var adj := _adjacency(verts.size(), tris)
	var nv := verts.size()
	var weights := PackedFloat32Array()
	weights.resize(nv)
	var affected: Array[int] = []
	for i in range(nv):
		var w := _pin_weight(verts[i].y)
		weights[i] = w
		if w > 0.0:
			affected.append(i)
	var delta := PackedVector3Array()
	delta.resize(nv)
	for iter in range(4):
		var lam := 0.5 if iter % 2 == 0 else -0.52
		for i in affected:
			var nb: Array = adj[i]
			if nb.size() == 0:
				delta[i] = Vector3.ZERO
				continue
			var avg := Vector3.ZERO
			for j in nb:
				avg += verts[j]
			avg /= float(nb.size())
			delta[i] = (avg - verts[i]) * (lam * weights[i])
		# Taubin pass needs the opposite sign of mu relative to lambda; applying signed lam above
		# with alternating lambda/mu and updating in place is a stable deterministic filter.
		for i in affected:
			verts[i] += delta[i]

# --------------------------------------------------------------------------
# Hole filling (boundary loops of the cleaned surface)

static func _fill_boundary_loops(verts: PackedVector3Array, tris: PackedInt32Array) -> Dictionary:
	var edge_count := {}
	for t in range(tris.size() / 3):
		var a := tris[t * 3]
		var b := tris[t * 3 + 1]
		var c := tris[t * 3 + 2]
		for e in 3:
			var u: int = [a, b, c][e]
			var v: int = [a, b, c][(e + 1) % 3]
			if u == v:
				continue
			var k := (mini(u, v) << 24) | maxi(u, v)
			edge_count[k] = edge_count.get(k, 0) + 1
	var out_edges := {}
	for t in range(tris.size() / 3):
		var a := tris[t * 3]
		var b := tris[t * 3 + 1]
		var c := tris[t * 3 + 2]
		for e in 3:
			var u: int = [a, b, c][e]
			var v: int = [a, b, c][(e + 1) % 3]
			if u == v:
				continue
			var k := (mini(u, v) << 24) | maxi(u, v)
			if edge_count[k] == 1:
				if not out_edges.has(u):
					out_edges[u] = [] as Array[int]
				var ou: Array = out_edges[u]
				ou.append(v)
	var visited := {}
	var loops := 0
	var added_tris := 0
	for start in out_edges:
		var start_i: int = int(start)
		var nexts: Array = out_edges[start_i]
		for ni in range(nexts.size()):
			var ek: int = (start_i << 32) | int(nexts[ni])
			if visited.has(ek):
				continue
			# trace directed loop
			var loop: Array[int] = []
			var cur := start_i
			var cur_idx := ni
			var guard := 0
			while guard < 100000:
				guard += 1
				var nexts2: Array = out_edges.get(cur, [])
				if cur_idx >= nexts2.size():
					break
				var nxt := int(nexts2[cur_idx])
				var key := (cur << 32) | nxt
				if visited.has(key):
					break
				visited[key] = true
				loop.append(cur)
				# find next unused edge from nxt
				var nn: Array = out_edges.get(nxt, [])
				var next_idx := -1
				for k2 in range(nn.size()):
					if not visited.has((nxt << 32) | int(nn[k2])):
						next_idx = k2
						break
				cur = nxt
				cur_idx = next_idx
				if cur_idx == -1:
					break
				if cur == start_i and cur_idx == ni:
					break
			if loop.size() < 3:
				continue
			loops += 1
			if loop.size() == 3:
				tris.append(loop[1])
				tris.append(loop[0])
				tris.append(loop[2])
				added_tris += 1
			else:
				var c := Vector3.ZERO
				for v in loop:
					c += verts[v]
				c /= float(loop.size())
				var ci := verts.size()
				verts.append(c)
				for i in range(loop.size()):
					var v0 := loop[i]
					var v1 := loop[(i + 1) % loop.size()]
					tris.append(v1)
					tris.append(v0)
					tris.append(ci)
					added_tris += 1
	return {"loops": loops, "tris": added_tris}

# --------------------------------------------------------------------------
# Arm / torso separation below the shoulder line (raw space)

static func _cut_arm_bridges(verts: PackedVector3Array, tris: PackedInt32Array) -> Dictionary:
	var nv := verts.size()
	var base := PackedByteArray()
	base.resize(nv)
	for i in range(nv):
		var p := verts[i]
		if p.y > ARM_CUT_Y:
			base[i] = 2
		elif p.y >= ARM_MIN_Y and absf(p.x) > ARM_X_CUT:
			base[i] = 0
		else:
			base[i] = 1
	var out_verts := PackedVector3Array(verts)
	var map_arm := PackedInt32Array()
	map_arm.resize(nv)
	map_arm.fill(-1)
	var map_torso := PackedInt32Array()
	map_torso.resize(nv)
	map_torso.fill(-1)
	var out_tris := PackedInt32Array()
	out_tris.resize(tris.size())
	var bridge_tris := 0
	var duplicated := 0
	var seam_edges := {}
	for t in range(tris.size() / 3):
		var ids: Array[int] = [tris[t * 3], tris[t * 3 + 1], tris[t * 3 + 2]]
		var c0 := 0
		var c1 := 0
		var c2 := 0
		for v in ids:
			match base[v]:
				0: c0 += 1
				1: c1 += 1
				_: c2 += 1
		var side := -1
		if c0 + c1 > 0:
			if c0 > 0 and c1 > 0:
				bridge_tris += 1
			if c0 > c1:
				side = 0
			elif c1 > c0:
				side = 1
			else:
				# tie: decide by triangle centroid x
				var cx := (verts[ids[0]].x + verts[ids[1]].x + verts[ids[2]].x) / 3.0
				side = 0 if absf(cx) > ARM_X_CUT else 1
		for e in 3:
			var u := tris[t * 3 + e]
			var v := tris[t * 3 + (e + 1) % 3]
			if base[u] == 0 and base[v] == 1 or base[u] == 1 and base[v] == 0:
				var k := (mini(u, v) << 24) | maxi(u, v)
				seam_edges[k] = true
			if base[u] != 2 and base[v] != 2 and base[u] != base[v]:
				var k2 := (mini(u, v) << 24) | maxi(u, v)
				seam_edges[k2] = true
		for e in 3:
			var v := tris[t * 3 + e]
			if base[v] == 2 or side == -1:
				out_tris[t * 3 + e] = v
			elif base[v] == side:
				out_tris[t * 3 + e] = v
			else:
				# mixed triangle: use copy of v on the triangle's side
				var map := map_arm if side == 0 else map_torso
				if map[v] == -1:
					map[v] = out_verts.size()
					out_verts.append(verts[v])
					duplicated += 1
				out_tris[t * 3 + e] = map[v]
	return {
		"verts": out_verts,
		"tris": out_tris,
		"bridge_tris": bridge_tris,
		"seam_edges": seam_edges.size(),
		"duplicated": duplicated,
	}

# Flood fill from the hands along triangle edges. With y_limit < INF the fill cannot use
# vertices above the shoulder cut, so it tests whether the hands still reach the torso
# below the shoulder line.
static func _arm_flood_reaches_torso(verts: PackedVector3Array, tris: PackedInt32Array, y_limit: float) -> bool:
	var adj := _adjacency(verts.size(), tris)
	var torso := {}
	var seeds: Array[int] = []
	for i in range(verts.size()):
		var p := verts[i]
		if absf(p.x) > 0.25 and p.y >= 0.0 and p.y <= 0.14:
			seeds.append(i)
		if absf(p.x) < 0.05 and p.y > -0.1 and p.y < 0.1:
			torso[i] = true
	var vis := PackedByteArray()
	vis.resize(verts.size())
	var stack: Array[int] = []
	for s in seeds:
		if verts[s].y <= y_limit and vis[s] == 0:
			vis[s] = 1
			stack.append(s)
	while stack.size() > 0:
		var cur: int = stack.pop_back()
		if torso.has(cur):
			return true
		var nb: Array = adj[cur]
		for j in nb:
			var v: int = j
			if vis[v] == 0 and verts[v].y <= y_limit:
				vis[v] = 1
				stack.append(v)
	return false

# Simplification can leave a couple of hairline boundary edges; close each by adding the
# reversed copy of its adjacent triangle (the same trick the source mesh uses at pinches),
# honouring the arm seam split (welding only by position for boundary detection).
static func _close_welded_cracks(verts: PackedVector3Array, tris: PackedInt32Array) -> Dictionary:
	var cur := tris
	var added_total := 0
	for pass_i in range(6):
		var weld := _weld(verts)
		var rm: PackedInt32Array = weld.remap
		var counts := {}
		var adj_tri := {}
		for t in range(cur.size() / 3):
			var a := rm[cur[t * 3]]
			var b := rm[cur[t * 3 + 1]]
			var c := rm[cur[t * 3 + 2]]
			for e in 3:
				var u: int = [a, b, c][e]
				var v: int = [a, b, c][(e + 1) % 3]
				if u == v:
					continue
				var k := (mini(u, v) << 24) | maxi(u, v)
				counts[k] = counts.get(k, 0) + 1
				adj_tri[k] = t
		var bnd: Array[int] = []
		for k in counts:
			if counts[k] == 1:
				bnd.append(int(k))
		if bnd.size() == 0:
			break
		var done_tri := {}
		var added := 0
		for k in bnd:
			var t: int = adj_tri[k]
			if done_tri.has(t):
				continue
			done_tri[t] = true
			var a := cur[t * 3]
			var b := cur[t * 3 + 1]
			var c := cur[t * 3 + 2]
			cur.append(c)
			cur.append(b)
			cur.append(a)
			added += 1
		added_total += added
		if added == 0:
			break
	return {"tris": cur, "added": added_total}

# --------------------------------------------------------------------------
# Decimation (meshoptimizer via SurfaceTool.generate_lod)

static func _decimate(verts: PackedVector3Array, tris: PackedInt32Array, target_tris: int) -> Dictionary:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for p in verts:
		st.add_vertex(p)
	for i in tris:
		st.add_index(i)
	var target_index := target_tris * 3
	var lod := PackedInt32Array()
	for attempt in range(4):
		lod = st.generate_lod(0.01, target_index)
		if lod.size() / 3 >= MIN_TRIS and lod.size() / 3 <= MAX_TRIS:
			break
		var got := lod.size() / 3
		if got <= 0:
			return {"ok": false, "error": "generate_lod returned no triangles"}
		target_index += (target_tris - got) * 3
		if target_index < 1000:
			target_index = target_tris * 3
	var got_tris := lod.size() / 3
	if got_tris < MIN_TRIS or got_tris > MAX_TRIS:
		return {"ok": false, "error": "could not hit 40-50k tris (got %d)" % got_tris}
	# compact used vertices and drop degenerate LOD triangles
	var new_index := PackedInt32Array()
	new_index.resize(verts.size())
	new_index.fill(-1)
	var out_verts := PackedVector3Array()
	var out_tris := PackedInt32Array()
	for t in range(got_tris):
		var a := lod[t * 3]
		var b := lod[t * 3 + 1]
		var c := lod[t * 3 + 2]
		if a == b or b == c or a == c:
			continue
		for v in [a, b, c]:
			if new_index[v] == -1:
				new_index[v] = out_verts.size()
				out_verts.append(verts[v])
		out_tris.append(new_index[a])
		out_tris.append(new_index[b])
		out_tris.append(new_index[c])
	return {"ok": true, "verts": out_verts, "tris": out_tris}

# --------------------------------------------------------------------------
# Materials from drawings + position

static func _load_drawings(dir_path: String) -> Dictionary:
	var imgs := {}
	var names := ["front", "back", "left", "right"]
	for n: String in names:
		var p := dir_path.path_join(n + ".png")
		if not FileAccess.file_exists(p):
			return {"ok": false, "error": p}
		var img := Image.load_from_file(p)
		if img == null:
			return {"ok": false, "error": "cannot decode " + p}
		if img.get_format() != Image.FORMAT_RGBA8:
			img.convert(Image.FORMAT_RGBA8)
		if img.get_width() != DRAWING_PX or img.get_height() != DRAWING_PX:
			img.resize(DRAWING_PX, DRAWING_PX, Image.INTERPOLATE_BILINEAR)
		imgs[n] = img
	return {"ok": true, "imgs": imgs}

static func _to_world(p: Vector3, scale: float, origin_offset: Vector3) -> Vector3:
	return Vector3((p.x - origin_offset.x) * scale, (p.y - origin_offset.y) * scale, (p.z - origin_offset.z) * scale)

static func _sample_view(img: Image, view: int, world: Vector3) -> Color:
	var half := FRAME_WORLD * 0.5
	var sx := 0.0
	var sz := 0.0
	match view:
		0: sx = world.x        # front, seen from +Z, image right = +X
		1: sx = -world.x       # back, seen from -Z, image right = -X
		2: sx = -world.z       # left, seen from +X, image right = -Z
		_: sx = world.z        # right, seen from -X, image right = +Z
	var u := (sx + half) / FRAME_WORLD * DRAWING_PX
	var v := (half - (world.y - 0.9)) / FRAME_WORLD * DRAWING_PX
	if u < 0.0 or v < 0.0 or u >= DRAWING_PX or v >= DRAWING_PX:
		return Color(0, 0, 0, 0)
	return img.get_pixel(int(u), int(v))

static func _view_order(n: Vector3) -> Array[int]:
	# Front/back views come first: they distinguish left/right by x, unlike the side views
	# whose screen-x is z (which would project the arm onto the torso side).
	if n.z >= 0.0:
		return [0, 2, 3, 1]
	return [1, 2, 3, 0]

static func _skin_allowed(raw: Vector3) -> bool:
	# Skin only on the hands/forearms and the face; drawing colours alone can pick up
	# arm pixels in the side views.
	if absf(raw.x) > 0.20 and raw.y > -0.03 and raw.y < 0.17:
		return true
	if raw.y > 0.28 and raw.y < 0.45 and absf(raw.x) < 0.12 and raw.z > -0.04:
		return true
	return false

static func _in_eye(raw: Vector3) -> bool:
	if raw.z < 0.02:
		return false
	var ry_l := (raw.y - EYE_LEFT.y) / EYE_RADII.y
	var rx_l := (raw.x - EYE_LEFT.x) / EYE_RADII.x
	if rx_l * rx_l + ry_l * ry_l <= 1.0:
		return true
	var ry_r := (raw.y - EYE_RIGHT.y) / EYE_RADII.y
	var rx_r := (raw.x - EYE_RIGHT.x) / EYE_RADII.x
	return rx_r * rx_r + ry_r * ry_r <= 1.0

static func _material_from_color(c: Color, raw: Vector3) -> String:
	if raw.y < BOOT_TOP_RAW:
		return "boots"
	var mx := maxf(c.r, maxf(c.g, c.b))
	var mn := minf(c.r, minf(c.g, c.b))
	# skin: warm tones from the drawings (face, neck, hands), only where skin belongs
	if c.r - c.b > 0.09 and c.r > 0.28 and _skin_allowed(raw):
		return "skin"
	if raw.y > 0.25:
		if c.b - c.r > 0.015:
			return "cloth"
		if mx <= 0.45 and (mx - mn) < 0.08:
			return "hair"
		if mx <= 0.45 and c.r >= c.b:
			return "hair"
	return "cloth"

static func _fallback_material(raw: Vector3) -> String:
	if raw.y < BOOT_TOP_RAW:
		return "boots"
	if absf(raw.x) > 0.22 and raw.y >= 0.0 and raw.y <= 0.15:
		return "skin"
	if raw.y > 0.30 and absf(raw.x) < 0.08 and raw.z > 0.0:
		return "skin"
	if raw.y > 0.25:
		return "hair"
	return "cloth"

static func _classify(verts: PackedVector3Array, tris: PackedInt32Array, drawings: Dictionary, scale: float, origin_offset: Vector3) -> Dictionary:
	var imgs: Dictionary = drawings.imgs
	var tri_mat := PackedByteArray()
	tri_mat.resize(tris.size() / 3)
	for t in range(tris.size() / 3):
		var a := verts[tris[t * 3]]
		var b := verts[tris[t * 3 + 1]]
		var c := verts[tris[t * 3 + 2]]
		var centroid := (a + b + c) / 3.0
		var n := (b - a).cross(c - a)
		var world := _to_world(centroid, scale, origin_offset)
		var mat_name := ""
		if _in_eye(centroid) and n.z > 0.0:
			mat_name = "eyes"
		else:
			# majority vote over the three vertices + centroid to avoid speckle
			var votes := {"skin": 0, "hair": 0, "cloth": 0, "boots": 0, "eyes": 0}
			var samples: Array[Vector3] = [centroid, a, b, c]
			for si in range(samples.size()):
				var rp := samples[si]
				if _in_eye(rp):
					votes["eyes"] += 1
					continue
				var wp := _to_world(rp, scale, origin_offset)
				var order := _view_order(n)
				var got := Color(0, 0, 0, 0)
				for v in order:
					var img: Image = imgs[["front", "back", "left", "right"][v]]
					var col := _sample_view(img, v, wp)
					if col.a >= 0.5:
						got = col
						break
				var name := ""
				if got.a >= 0.5:
					name = _material_from_color(got, rp)
				else:
					name = _fallback_material(rp)
				votes[name] = votes.get(name, 0) + 1
			var best := "cloth"
			var best_v := -1
			for k in ["skin", "eyes", "hair", "boots", "cloth"]:
				var vv: int = votes.get(k, 0)
				if vv > best_v:
					best_v = vv
					best = k
			mat_name = best
		tri_mat[t] = MATERIALS.find(mat_name)
	return {"tri_mat": tri_mat}

# --------------------------------------------------------------------------
# Density metrics (raw-space regions) and feet

static func _tri_area(a: Vector3, b: Vector3, c: Vector3) -> float:
	return (b - a).cross(c - a).length() * 0.5

static func _densities(verts: PackedVector3Array, tris: PackedInt32Array, scale: float, origin_offset: Vector3) -> Dictionary:
	var face_t := 0
	var face_a := 0.0
	var hand_t := 0
	var hand_a := 0.0
	var rest_t := 0
	var rest_a := 0.0
	for t in range(tris.size() / 3):
		var a := verts[tris[t * 3]]
		var b := verts[tris[t * 3 + 1]]
		var c := verts[tris[t * 3 + 2]]
		var cen := (a + b + c) / 3.0
		var area := _tri_area(a, b, c) * scale * scale
		if cen.y > 0.30 and cen.y < 0.43 and absf(cen.x) < 0.10 and cen.z > -0.02:
			face_t += 1
			face_a += area
		elif cen.y >= 0.0 and cen.y <= 0.15 and absf(cen.x) > 0.22:
			hand_t += 1
			hand_a += area
		else:
			rest_t += 1
			rest_a += area
	return {
		"face": float(face_t) / maxf(face_a, 1e-9),
		"hands": float(hand_t) / maxf(hand_a, 1e-9),
		"rest": float(rest_t) / maxf(rest_a, 1e-9),
	}

static func _feet_contact(world_verts: PackedVector3Array, tris: PackedInt32Array) -> Dictionary:
	var used := {}
	for i in tris:
		used[i] = true
	var left := INF
	var right := INF
	for i in used:
		var p := world_verts[i]
		if p.y < 0.12:
			if p.x > 0.0:
				left = minf(left, p.y)
			else:
				right = minf(right, p.y)
	return {"left": left if left < INF else 0.0, "right": right if right < INF else 0.0}

# --------------------------------------------------------------------------
# Normals + baking surfaces

static func _bake_mesh(world_verts: PackedVector3Array, tris: PackedInt32Array, tri_mat: PackedByteArray) -> Dictionary:
	var nv := world_verts.size()
	var norm_acc := {}
	for t in range(tris.size() / 3):
		var ia := tris[t * 3]
		var ib := tris[t * 3 + 1]
		var ic := tris[t * 3 + 2]
		var a := world_verts[ia]
		var b := world_verts[ib]
		var c := world_verts[ic]
		var fn := (b - a).cross(c - a)
		# weld positions so seam-split vertices share the same smooth normal
		for v: Vector3 in [a, b, c]:
			norm_acc[v] = norm_acc.get(v, Vector3.ZERO) + fn
	var normals := PackedVector3Array()
	normals.resize(nv)
	for i in range(nv):
		var nn: Vector3 = norm_acc.get(world_verts[i], Vector3.UP)
		if nn.length_squared() < 1e-16:
			nn = Vector3.UP
		normals[i] = nn.normalized()
	var surface_indices: Array = []
	for m in range(MATERIALS.size()):
		surface_indices.append(PackedInt32Array())
	for t in range(tris.size() / 3):
		var m := tri_mat[t]
		var arr: PackedInt32Array = surface_indices[m]
		arr.append(tris[t * 3])
		arr.append(tris[t * 3 + 1])
		arr.append(tris[t * 3 + 2])
		surface_indices[m] = arr
	return {"verts": world_verts, "normals": normals, "surface_indices": surface_indices}
