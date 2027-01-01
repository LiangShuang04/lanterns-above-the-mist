extends SceneTree
## hero_high.glb -> low.glb (story 004a-hero-clean).
## Usage: godot --headless --path . --script res://tools/hero/clean.gd -- [input.glb] [output.glb]
## Defaults: res://hero_src/hero_high.glb -> res://hero_src/low.glb.
## Deterministic; pure GDScript; prints what was read, written and skipped.

# Story 004a2: decimation budgets per region (triangles).
const TARGET_REST := 32500
const TARGET_FACE := 11000
const TARGET_HAND := 3000
const TARGET_HAIR := 7450
const TARGET_PIN := 560
const MAX_TOTAL_TRIS := 58000
const REGION_REST := 0
const REGION_FACE := 1
const REGION_HAND_L := 2
const REGION_HAND_R := 3
const REGION_HAIR := 4
const REGION_PIN := 5
const REGION_NAMES := ["rest", "face", "hand_l", "hand_r", "hair", "pin"]
const REGION_TARGETS := [TARGET_REST, TARGET_FACE, TARGET_HAND, TARGET_HAND, TARGET_HAIR, TARGET_PIN]
const FACE_BOX_Y_MIN := 0.29
const FACE_BOX_Y_MAX := 0.45
const FACE_BOX_X := 0.10
const FACE_BOX_Z := -0.03
const HAND_Y_MIN := -0.02
const HAND_Y_MAX := 0.16
const HAND_X := 0.22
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
# Hair pin (story 004a2): axis of the old lumpy hunt stick measured from hero_high (raw space).
const PIN_A := Vector3(-0.045, 0.454, -0.030)
const PIN_B := Vector3(0.046, 0.443, -0.024)
const PIN_REMOVE_R := 0.011
const PIN_ATTACH_DIST := 0.008
const PIN_RING_SIDES := 12
const PIN_RING_R := 0.0055
const PIN_LEFT_PROFILE := [[0.006, 0.0048], [0.013, 0.0039], [0.0195, 0.0029], [0.025, 0.0014]]
const PIN_LEFT_TIP := 0.030
const PIN_RIGHT_PROFILE := [[0.006, 0.0048], [0.0125, 0.0036], [0.018, 0.0030], [0.0205, 0.0058], [0.0235, 0.0075], [0.0265, 0.0071], [0.0295, 0.0050], [0.032, 0.0024]]
const PIN_RIGHT_TIP := 0.034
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

	# --- 3. Replace the lumpy hair stick with a clean pin (tapered rod + lantern end cap),
	#        filling the small open boundary loops at the same time (mesh becomes watertight).
	var boundary_before_pin := _boundary_count(verts, tris)
	var pin := _replace_hair_pin(verts, tris)
	verts = pin.verts
	tris = pin.tris
	var pin_flags: PackedByteArray = pin.pin_flags
	var boundary_after_pin := _boundary_count(verts, tris)
	log_lines.append("clean: hair pin: removed %d old stick tris + %d floating island tris, filled %d small holes (+%d tris), pin attached to %d loops, built %d pin tris; open boundary edges %d -> %d; loops:%s" % [pin.removed_tris, pin.islands_removed, pin.filled_loops, pin.filled_tris, pin.attach_loops, pin.pin_tris, boundary_before_pin, boundary_after_pin, pin.loop_info])

	# --- 4. Separate arms from the torso below the shoulder line (vertex split, geometry unchanged).
	var arm_reach_before := _arm_flood_reaches_torso(verts, tris, ARM_CUT_Y)
	var arm_cut := _cut_arm_bridges(verts, tris)
	verts = arm_cut.verts
	tris = arm_cut.tris
	var arm_reach_below := _arm_flood_reaches_torso(verts, tris, ARM_CUT_Y)
	var arm_reach_full := _arm_flood_reaches_torso(verts, tris, INF)
	var pre_decimate_tris := tris.size() / 3
	log_lines.append("clean: arm bridges cut: %d spanning tris split, %d seam edges, %d vertices duplicated (below y_raw %.3f); hand->torso below cut: %s -> %s, full connectivity through shoulder: %s" % [arm_cut.bridge_tris, arm_cut.seam_edges, arm_cut.duplicated, ARM_CUT_Y, arm_reach_before, arm_reach_below, arm_reach_full])

	# --- 5. Decimate BY REGION (meshoptimizer LOD per region, borders stitched by T-junction repair).
	var offset := Vector3(center_x, min_y, center_z)
	var regions := _assign_regions(verts, tris, drawings, scale, offset, pin_flags)
	var region_lists: Array = []
	for r in REGION_NAMES.size():
		region_lists.append(PackedInt32Array())
	for t in range(pre_decimate_tris):
		var rl: PackedInt32Array = region_lists[int(regions[t])]
		rl.append(t)
		region_lists[int(regions[t])] = rl
	var region_in_counts: Array = []
	for r in REGION_NAMES.size():
		var rl_in: PackedInt32Array = region_lists[r]
		region_in_counts.append(rl_in.size())
	log_lines.append("clean: region input tris: rest %d, face %d, hand_l %d, hand_r %d, hair %d, pin %d" % [region_in_counts[REGION_REST], region_in_counts[REGION_FACE], region_in_counts[REGION_HAND_L], region_in_counts[REGION_HAND_R], region_in_counts[REGION_HAIR], region_in_counts[REGION_PIN]])
	var out_by_region: Array = []
	for r in REGION_NAMES.size():
		out_by_region.append(_decimate_region(verts, tris, region_lists[r], int(REGION_TARGETS[r])))
	var repair := _repair_region_borders(tris, regions, out_by_region)
	var dec_tris := PackedInt32Array()
	var pin_out_start := -1
	var pin_out_count := 0
	var region_out_counts: Array = []
	for r in REGION_NAMES.size():
		var ot: PackedInt32Array = out_by_region[r]
		region_out_counts.append(ot.size() / 3)
		if r == REGION_PIN:
			pin_out_start = dec_tris.size() / 3
			pin_out_count = ot.size() / 3
		dec_tris.append_array(ot)
	tris = dec_tris
	# compact vertices (drop vertices unused after decimation)
	var vmap := PackedInt32Array()
	vmap.resize(verts.size())
	vmap.fill(-1)
	var compact_verts := PackedVector3Array()
	for i in range(tris.size()):
		var v := tris[i]
		if vmap[v] == -1:
			vmap[v] = compact_verts.size()
			compact_verts.append(verts[v])
		tris[i] = vmap[v]
	verts = compact_verts
	var decimate_cracks := _close_welded_cracks(verts, tris)
	tris = decimate_cracks.tris
	log_lines.append("clean: decimated %d -> %d tris by region (face %d, hand_l %d, hand_r %d, hair %d, pin %d, rest %d); stitched %d T-junction border splits; closed %d crack edges left by simplification" % [pre_decimate_tris, tris.size() / 3, region_out_counts[REGION_FACE], region_out_counts[REGION_HAND_L], region_out_counts[REGION_HAND_R], region_out_counts[REGION_HAIR], region_out_counts[REGION_PIN], region_out_counts[REGION_REST], repair.splits, decimate_cracks.added])

	# --- 6. Surfaces from position + drawing colours (pin triangles are material "hair").
	var materials := _classify(verts, tris, drawings, scale, offset)
	var hair_idx := MATERIALS.find("hair")
	for k in range(pin_out_count):
		var ti := pin_out_start + k
		if ti >= 0 and ti < materials.tri_mat.size():
			materials.tri_mat[ti] = hair_idx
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
		"boundary_cleaned": boundary_before_pin,
		"boundary_after_fill": boundary_after_pin,
		"boundary_index_output": _boundary_count(check.verts, check.tris),
		"boundary_welded_output": welded_boundary,
		"floating_components_removed": floating_comps,
		"floating_tris_removed": removed_tris,
		"degenerate_tris_dropped": degen_count,
		"duplicate_tris_dropped": dup_count,
		"holes_filled": pin.filled_loops,
		"gap_coverage_before": gap_before,
		"gap_coverage_after": gap_after,
		"pin_removed_tris": pin.removed_tris,
		"pin_built_tris": pin.pin_tris,
		"pin_attach_loops": pin.attach_loops,
		"region_tris": {
			"rest": region_out_counts[REGION_REST],
			"face": region_out_counts[REGION_FACE],
			"hand_l": region_out_counts[REGION_HAND_L],
			"hand_r": region_out_counts[REGION_HAND_R],
			"hair": region_out_counts[REGION_HAIR],
			"pin": region_out_counts[REGION_PIN],
		},
		"region_targets": {
			"rest": TARGET_REST,
			"face": TARGET_FACE,
			"hand_l": TARGET_HAND,
			"hand_r": TARGET_HAND,
			"hair": TARGET_HAIR,
			"pin": TARGET_PIN,
		},
		"border_splits": repair.splits,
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
# Hair pin replacement (raw space, story 004a2): remove the lumpy stick and attach a
# clean pin (tapered rod + lantern-shaped end cap) to the bun's boundary loops.

static func _add_pin_tri(tris: PackedInt32Array, pin_tris: PackedInt32Array, a: int, b: int, c: int, is_pin: bool) -> void:
	tris.append(a)
	tris.append(b)
	tris.append(c)
	if is_pin:
		pin_tris.append(tris.size() / 3 - 1)

static func _replace_hair_pin(verts: PackedVector3Array, tris: PackedInt32Array) -> Dictionary:
	var d: Vector3 = (PIN_B - PIN_A).normalized()
	var pin_len: float = (PIN_B - PIN_A).length()
	# Drop the old hair stick triangles around its axis.
	var kept := PackedInt32Array()
	var removed := 0
	for t in range(tris.size() / 3):
		var a := verts[tris[t * 3]]
		var b := verts[tris[t * 3 + 1]]
		var c := verts[tris[t * 3 + 2]]
		var cen := (a + b + c) / 3.0
		var rel := cen - PIN_A
		var tt := rel.dot(d)
		var radial := rel - d * tt
		if tt > -0.02 and tt < pin_len + 0.02 and radial.length() < PIN_REMOVE_R:
			removed += 1
			continue
		kept.append(tris[t * 3])
		kept.append(tris[t * 3 + 1])
		kept.append(tris[t * 3 + 2])
	tris.resize(0)
	tris.append_array(kept)
	# Dropping the old stick can isolate a lump of it; drop such floating components too.
	var fl := _drop_floating_components(verts.size(), tris)
	tris.resize(0)
	tris.append_array(fl.tris)
	var dropped_islands := int(fl.dropped_tris)
	# Trace boundary loops: the two around the old stick are the pin attachment loops.
	var loops := _trace_boundary_loops(tris)
	var attach: Array = []
	var other: Array = []
	var loop_info := ""
	for lp_var in loops:
		var lp: PackedInt32Array = lp_var
		var c0 := Vector3.ZERO
		for vi in lp:
			c0 += verts[vi]
		c0 /= float(lp.size())
		var rel2 := c0 - PIN_A
		var tt2 := rel2.dot(d)
		var q := PIN_A + d * tt2
		if (c0 - q).length() < PIN_ATTACH_DIST and tt2 > -0.02 and tt2 < pin_len + 0.02:
			attach.append({"loop": lp, "t": tt2})
			loop_info += " A%d(t=%.3f,d=%.3f)" % [lp.size(), tt2, (c0 - q).length()]
		else:
			other.append(lp)
			loop_info += " o%d" % lp.size()
	var filled_loops := 0
	var filled_tris := 0
	for lp_var in other:
		var lp2: PackedInt32Array = lp_var
		filled_loops += 1
		filled_tris += _fill_loop(verts, tris, lp2)
	attach.sort_custom(func(x, y): return float(x["t"]) < float(y["t"]))
	var pin_tris := PackedInt32Array()
	var built := 0
	var attach_used := 0
	if attach.size() >= 2:
		var left_loop: PackedInt32Array = attach[0]["loop"]
		var right_loop: PackedInt32Array = attach[attach.size() - 1]["loop"]
		built += _attach_pin_half(verts, tris, pin_tris, left_loop, -1.0, PIN_LEFT_PROFILE, PIN_LEFT_TIP)
		built += _attach_pin_half(verts, tris, pin_tris, right_loop, 1.0, PIN_RIGHT_PROFILE, PIN_RIGHT_TIP)
		attach_used = 2
	elif attach.size() == 1:
		var only_loop: PackedInt32Array = attach[0]["loop"]
		filled_loops += 1
		filled_tris += _fill_loop(verts, tris, only_loop)
	# Close small loops left over where the cut grazed the hair/bun surface.
	for pass_i in range(4):
		var rem_loops := _trace_boundary_loops(tris)
		if rem_loops.is_empty():
			break
		var filled_any := false
		for rl_var in rem_loops:
			var rl3: PackedInt32Array = rl_var
			if rl3.size() < 3 or rl3.size() > 400:
				continue
			var rc0 := Vector3.ZERO
			for vi3 in rl3:
				rc0 += verts[vi3]
			rc0 /= float(rl3.size())
			var rrel0 := rc0 - PIN_A
			var rt0 := rrel0.dot(d)
			var rq0 := PIN_A + d * rt0
			if (rc0 - rq0).length() < 0.04:
				filled_loops += 1
				filled_tris += _fill_loop(verts, tris, rl3)
				filled_any = true
		if not filled_any:
			break
	var pin_flags := PackedByteArray()
	pin_flags.resize(tris.size() / 3)
	for ti in pin_tris:
		if ti >= 0 and ti < pin_flags.size():
			pin_flags[ti] = 1
	return {
		"verts": verts,
		"tris": tris,
		"pin_flags": pin_flags,
		"removed_tris": removed,
		"filled_loops": filled_loops,
		"filled_tris": filled_tris,
		"attach_loops": attach_used,
		"pin_tris": built,
		"islands_removed": dropped_islands,
		"loop_info": loop_info,
	}

static func _drop_floating_components(nv: int, tris: PackedInt32Array) -> Dictionary:
	var comps := _components(nv, tris)
	var best: int = comps.best
	var root: PackedInt32Array = comps.root
	var out := PackedInt32Array()
	var dropped := 0
	for t in range(tris.size() / 3):
		if int(root[tris[t * 3]]) == best:
			out.append(tris[t * 3])
			out.append(tris[t * 3 + 1])
			out.append(tris[t * 3 + 2])
		else:
			dropped += 1
	return {"tris": out, "dropped_tris": dropped, "components_dropped": int(comps.count) - 1}

static func _attach_pin_half(verts: PackedVector3Array, tris: PackedInt32Array, pin_tris: PackedInt32Array, loop: PackedInt32Array, side: float, profile: Array, tip_t: float) -> int:
	var d: Vector3 = (PIN_B - PIN_A).normalized()
	var n: int = loop.size()
	var c0 := Vector3.ZERO
	for vi in loop:
		c0 += verts[vi]
	c0 /= float(n)
	var t_c: float = (c0 - PIN_A).dot(d)
	var q: Vector3 = PIN_A + d * t_c
	# Deterministic basis perpendicular to d, with u x v = d.
	var u_axis := Vector3.UP - d * d.y
	if u_axis.length_squared() < 1e-6:
		u_axis = Vector3.RIGHT - d * d.x
	u_axis = u_axis.normalized()
	var v_axis := d.cross(u_axis).normalized()
	# Unwrapped angles of the loop rim around the pin axis.
	var raw_theta := PackedFloat32Array()
	raw_theta.resize(n)
	for i in range(n):
		var rel := verts[loop[i]] - q
		raw_theta[i] = atan2(rel.dot(v_axis), rel.dot(u_axis))
	var alpha := PackedFloat32Array()
	alpha.resize(n)
	alpha[0] = raw_theta[0]
	for i in range(1, n):
		var delta: float = wrapf(raw_theta[i] - raw_theta[i - 1], -PI, PI)
		alpha[i] = alpha[i - 1] + delta
	var last_delta: float = wrapf(raw_theta[0] - raw_theta[n - 1], -PI, PI)
	var total: float = alpha[n - 1] + last_delta - alpha[0]
	var sgn: float = 1.0 if total >= 0.0 else -1.0
	var a_ang := PackedFloat32Array()
	a_ang.resize(n)
	for i in range(n):
		a_ang[i] = sgn * alpha[i]
	var k: int = PIN_RING_SIDES
	# Inner ring on the pin axis at the attachment point.
	var ring_ids := PackedInt32Array()
	ring_ids.resize(k)
	for j in range(k):
		var theta: float = sgn * (a_ang[0] + TAU * float(j) / float(k))
		var pos: Vector3 = q + (u_axis * cos(theta) + v_axis * sin(theta)) * PIN_RING_R
		ring_ids[j] = verts.size()
		verts.append(pos)
	# Annulus from the bun's hole rim to the inner ring.
	var tri_start := tris.size() / 3
	var oi := 0
	var ii := 0
	while oi < n or ii < k:
		var o_cur: int = loop[oi % n]
		var i_cur: int = ring_ids[ii % k]
		var oa: float = INF
		if oi < n:
			oa = a_ang[oi + 1] if oi + 1 < n else a_ang[0] + TAU
		var ia: float = a_ang[0] + TAU * float(ii + 1) / float(k)
		if ii >= k or (oi < n and oa <= ia):
			var o_next: int = loop[(oi + 1) % n]
			_add_pin_tri(tris, pin_tris, i_cur, o_next, o_cur, true)
			oi += 1
		else:
			var i_next: int = ring_ids[(ii + 1) % k]
			_add_pin_tri(tris, pin_tris, i_cur, i_next, o_cur, true)
			ii += 1
	var annulus_end := tris.size() / 3
	# Tapered rod (and lantern cap on the right side) outward, closed by a tip.
	var out_dir: Vector3 = d * side
	var prev: PackedInt32Array = ring_ids
	var built := 0
	for pr_var in profile:
		var pr: Array = pr_var
		var dist: float = float(pr[0])
		var rad: float = float(pr[1])
		var ring := PackedInt32Array()
		ring.resize(k)
		for j in range(k):
			var theta2: float = sgn * (a_ang[0] + TAU * float(j) / float(k))
			var pos2: Vector3 = q + out_dir * dist + (u_axis * cos(theta2) + v_axis * sin(theta2)) * rad
			ring[j] = verts.size()
			verts.append(pos2)
		for j in range(k):
			var j2: int = (j + 1) % k
			_add_pin_tri(tris, pin_tris, prev[j], ring[j], ring[j2], true)
			_add_pin_tri(tris, pin_tris, prev[j], ring[j2], prev[j2], true)
			built += 2
		prev = ring
	var tip_id := verts.size()
	verts.append(q + out_dir * tip_t)
	for j in range(k):
		var j2: int = (j + 1) % k
		_add_pin_tri(tris, pin_tris, prev[j2], prev[j], tip_id, true)
		built += 1
	# Make the winding consistent with the bun automatically: the annulus must traverse the
	# rim's existing boundary edges in reverse, and the rod must oppose the annulus ring edges.
	var outer_dir := {}
	for i in range(n):
		var la := loop[i]
		var lb := loop[(i + 1) % n]
		outer_dir[(mini(la, lb) << 24) | maxi(la, lb)] = 1 if la < lb else -1
	var same_a := 0
	var rev_a := 0
	for ti in range(tri_start, annulus_end):
		for e in 3:
			var a2 := tris[ti * 3 + e]
			var b2 := tris[ti * 3 + (e + 1) % 3]
			if a2 == b2:
				continue
			var k2 := (mini(a2, b2) << 24) | maxi(a2, b2)
			if outer_dir.has(k2):
				var d2: int = 1 if a2 < b2 else -1
				if d2 == int(outer_dir[k2]):
					same_a += 1
				else:
					rev_a += 1
	if same_a > rev_a:
		for ti in range(tri_start, annulus_end):
			var tmp := tris[ti * 3 + 1]
			tris[ti * 3 + 1] = tris[ti * 3 + 2]
			tris[ti * 3 + 2] = tmp
	var ring_keys := {}
	for j in range(k):
		var ra := ring_ids[j]
		var rb := ring_ids[(j + 1) % k]
		ring_keys[(mini(ra, rb) << 24) | maxi(ra, rb)] = true
	var ann_r := {}
	for ti in range(tri_start, annulus_end):
		for e in 3:
			var a4 := tris[ti * 3 + e]
			var b4 := tris[ti * 3 + (e + 1) % 3]
			var k4 := (mini(a4, b4) << 24) | maxi(a4, b4)
			if ring_keys.has(k4):
				ann_r[k4] = int(ann_r.get(k4, 0)) + (1 if a4 < b4 else -1)
	var rod_end := tris.size() / 3
	var rod_r := {}
	for ti in range(annulus_end, rod_end):
		for e in 3:
			var a5 := tris[ti * 3 + e]
			var b5 := tris[ti * 3 + (e + 1) % 3]
			var k5 := (mini(a5, b5) << 24) | maxi(a5, b5)
			if ring_keys.has(k5):
				rod_r[k5] = int(rod_r.get(k5, 0)) + (1 if a5 < b5 else -1)
	var match_r := 0
	var opp_r := 0
	for k6 in ann_r:
		if rod_r.has(k6):
			if int(ann_r[k6]) == -int(rod_r[k6]):
				opp_r += 1
			else:
				match_r += 1
	if match_r > opp_r:
		for ti in range(annulus_end, rod_end):
			var tmp2 := tris[ti * 3 + 1]
			tris[ti * 3 + 1] = tris[ti * 3 + 2]
			tris[ti * 3 + 2] = tmp2
	return built

# --------------------------------------------------------------------------
# Boundary loop tracing and small-hole filling

static func _trace_boundary_loops(tris: PackedInt32Array) -> Array:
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
			edge_count[k] = int(edge_count.get(k, 0)) + 1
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
			if int(edge_count[k]) == 1:
				if not out_edges.has(u):
					out_edges[u] = []
				var ou: Array = out_edges[u]
				ou.append(v)
	var visited := {}
	var loops: Array = []
	for start in out_edges:
		var start_i: int = int(start)
		var nexts: Array = out_edges[start_i]
		for ni in range(nexts.size()):
			var ek: int = (start_i << 32) | int(nexts[ni])
			if visited.has(ek):
				continue
			var loop := PackedInt32Array()
			var cur := start_i
			var cur_idx := ni
			var guard := 0
			while guard < 200000:
				guard += 1
				var nexts2: Array = out_edges.get(cur, [])
				if cur_idx < 0 or cur_idx >= nexts2.size():
					break
				var nxt: int = int(nexts2[cur_idx])
				var key: int = (cur << 32) | nxt
				if visited.has(key):
					break
				visited[key] = true
				loop.append(cur)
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
			if loop.size() >= 3:
				loops.append(loop)
	return loops

static func _fill_loop(verts: PackedVector3Array, tris: PackedInt32Array, loop: PackedInt32Array) -> int:
	if loop.size() == 3:
		tris.append(loop[1])
		tris.append(loop[0])
		tris.append(loop[2])
		return 1
	var c := Vector3.ZERO
	for v in loop:
		c += verts[v]
	c /= float(loop.size())
	var ci := verts.size()
	verts.append(c)
	for i in range(loop.size()):
		var v0: int = loop[i]
		var v1: int = loop[(i + 1) % loop.size()]
		tris.append(v1)
		tris.append(v0)
		tris.append(ci)
	return loop.size()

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
# Region decimation (meshoptimizer per region) + T-junction border repair

static func _decimate_region(verts: PackedVector3Array, tris: PackedInt32Array, tri_list: PackedInt32Array, target_tris: int) -> PackedInt32Array:
	var in_tris: int = tri_list.size()
	if in_tris == 0:
		return PackedInt32Array()
	var remap := {}
	var sv := PackedVector3Array()
	var orig_id := PackedInt32Array()
	var sub_tris := PackedInt32Array()
	sub_tris.resize(in_tris * 3)
	for i in range(in_tris):
		var t1: int = tri_list[i]
		for e in 3:
			var vi: int = tris[t1 * 3 + e]
			if not remap.has(vi):
				remap[vi] = sv.size()
				sv.append(verts[vi])
				orig_id.append(vi)
			sub_tris[i * 3 + e] = int(remap[vi])
	var upsample: bool = in_tris < target_tris and target_tris >= int(float(in_tris) * 1.5)
	if in_tris <= target_tris and not upsample:
		var out0 := PackedInt32Array()
		out0.resize(in_tris * 3)
		for i in range(in_tris):
			for e in 3:
				out0[i * 3 + e] = orig_id[sub_tris[i * 3 + e]]
		return out0
	# Where the source region is coarser than its budget (the face), subdivide 1-to-4
	# (midpoint, shape unchanged) before simplification so the extra triangles go to
	# curved features (eyelids, lips, nostrils).
	var passes := 0
	while sub_tris.size() / 3 < target_tris and passes < 2 and upsample:
		var subd := _subdivide_keep_border(sv, sub_tris)
		sv = subd.verts
		sub_tris = subd.tris
		while orig_id.size() < sv.size():
			orig_id.append(-1)
		passes += 1
	var added_map := {}
	if sub_tris.size() <= target_tris * 3:
		# already at or under budget after upsampling: keep the subdivided surface as is
		var out1 := PackedInt32Array()
		out1.resize(sub_tris.size())
		for i in range(sub_tris.size()):
			out1[i] = _region_vertex_id(verts, sv, orig_id, added_map, sub_tris[i])
		return out1
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for p in sv:
		st.add_vertex(p)
	for i in sub_tris:
		st.add_index(i)
	var target_index := mini(target_tris * 3, sub_tris.size() - 3)
	var lod := PackedInt32Array()
	for attempt in range(8):
		if target_index < 3:
			break
		lod = st.generate_lod(0.01, target_index)
		var got: int = lod.size() / 3
		if got <= 0:
			break
		var diff: int = got - target_tris
		if absi(diff) <= maxi(6, target_tris / 100):
			break
		target_index = clampi(target_index - diff * 3, 3, sub_tris.size() - 3)
	var out := PackedInt32Array()
	for t in range(lod.size() / 3):
		var a := lod[t * 3]
		var b := lod[t * 3 + 1]
		var c := lod[t * 3 + 2]
		if a == b or b == c or a == c:
			continue
		out.append(_region_vertex_id(verts, sv, orig_id, added_map, a))
		out.append(_region_vertex_id(verts, sv, orig_id, added_map, b))
		out.append(_region_vertex_id(verts, sv, orig_id, added_map, c))
	return out

static func _region_vertex_id(verts: PackedVector3Array, sv: PackedVector3Array, orig_id: PackedInt32Array, added_map: Dictionary, local_i: int) -> int:
	var oi: int = orig_id[local_i]
	if oi >= 0:
		return oi
	if added_map.has(local_i):
		return int(added_map[local_i])
	var gid := verts.size()
	verts.append(sv[local_i])
	added_map[local_i] = gid
	return gid

# Midpoint 1-to-4 subdivision of interior edges only: the region border polyline keeps its
# original vertices so neighbouring regions still stitch without T-junctions.
static func _subdivide_keep_border(sv: PackedVector3Array, tris: PackedInt32Array) -> Dictionary:
	var edge_count := {}
	for t in range(tris.size() / 3):
		var a := tris[t * 3]
		var b := tris[t * 3 + 1]
		var c := tris[t * 3 + 2]
		for e in 3:
			var u: int = [a, b, c][e]
			var v: int = [a, b, c][(e + 1) % 3]
			var k := (mini(u, v) << 24) | maxi(u, v)
			edge_count[k] = int(edge_count.get(k, 0)) + 1
	var mids := {}
	var out_v := PackedVector3Array()
	out_v.append_array(sv)
	var out_t := PackedInt32Array()
	for t in range(tris.size() / 3):
		var a := tris[t * 3]
		var b := tris[t * 3 + 1]
		var c := tris[t * 3 + 2]
		var kab := (mini(a, b) << 24) | maxi(a, b)
		var kbc := (mini(b, c) << 24) | maxi(b, c)
		var kca := (mini(c, a) << 24) | maxi(c, a)
		var mab := _midpoint_if_interior(mids, out_v, a, b, int(edge_count[kab]) > 1)
		var mbc := _midpoint_if_interior(mids, out_v, b, c, int(edge_count[kbc]) > 1)
		var mca := _midpoint_if_interior(mids, out_v, c, a, int(edge_count[kca]) > 1)
		var bits: int = (1 if mab >= 0 else 0) | (2 if mbc >= 0 else 0) | (4 if mca >= 0 else 0)
		match bits:
			0:
				out_t.append(a)
				out_t.append(b)
				out_t.append(c)
			1:
				out_t.append(a)
				out_t.append(mab)
				out_t.append(c)
				out_t.append(mab)
				out_t.append(b)
				out_t.append(c)
			2:
				out_t.append(a)
				out_t.append(b)
				out_t.append(mbc)
				out_t.append(a)
				out_t.append(mbc)
				out_t.append(c)
			3:
				out_t.append(mab)
				out_t.append(b)
				out_t.append(mbc)
				out_t.append(a)
				out_t.append(mab)
				out_t.append(mbc)
				out_t.append(a)
				out_t.append(mbc)
				out_t.append(c)
			4:
				out_t.append(a)
				out_t.append(b)
				out_t.append(mca)
				out_t.append(mca)
				out_t.append(b)
				out_t.append(c)
			5:
				out_t.append(a)
				out_t.append(mab)
				out_t.append(mca)
				out_t.append(mab)
				out_t.append(b)
				out_t.append(c)
				out_t.append(mab)
				out_t.append(c)
				out_t.append(mca)
			6:
				out_t.append(a)
				out_t.append(b)
				out_t.append(mbc)
				out_t.append(a)
				out_t.append(mbc)
				out_t.append(mca)
				out_t.append(mca)
				out_t.append(mbc)
				out_t.append(c)
			7:
				out_t.append(a)
				out_t.append(mab)
				out_t.append(mca)
				out_t.append(mab)
				out_t.append(b)
				out_t.append(mbc)
				out_t.append(mca)
				out_t.append(mbc)
				out_t.append(c)
				out_t.append(mab)
				out_t.append(mbc)
				out_t.append(mca)
	return {"verts": out_v, "tris": out_t}

static func _midpoint_if_interior(mids: Dictionary, out_v: PackedVector3Array, a: int, b: int, interior: bool) -> int:
	if not interior:
		return -1
	var key := (mini(a, b) << 24) | maxi(a, b)
	if mids.has(key):
		return int(mids[key])
	var m := out_v.size()
	out_v.append((out_v[a] + out_v[b]) * 0.5)
	mids[key] = m
	return m

static func _repair_region_borders(tris: PackedInt32Array, regions: PackedByteArray, out_by_region: Array) -> Dictionary:
	var nregions: int = out_by_region.size()
	# Original inter-region border graph (edges shared by two triangles of different regions).
	var edge_regions := {}
	for t in range(tris.size() / 3):
		var r: int = int(regions[t])
		var a := tris[t * 3]
		var b := tris[t * 3 + 1]
		var c := tris[t * 3 + 2]
		for e in 3:
			var u: int = [a, b, c][e]
			var v: int = [a, b, c][(e + 1) % 3]
			if u == v:
				continue
			var k := (mini(u, v) << 24) | maxi(u, v)
			if not edge_regions.has(k):
				edge_regions[k] = []
			var er: Array = edge_regions[k]
			er.append(r)
			edge_regions[k] = er
	var adj_r: Array = []
	var bverts_r: Array = []
	for r in range(nregions):
		adj_r.append({})
		bverts_r.append({})
	for k_var in edge_regions:
		var er2: Array = edge_regions[k_var]
		if er2.size() == 2 and int(er2[0]) != int(er2[1]):
			var kk: int = int(k_var)
			var u2: int = kk >> 24
			var v2: int = kk & 0xFFFFFF
			for r_var in [int(er2[0]), int(er2[1])]:
				var r2: int = r_var
				var adj: Dictionary = adj_r[r2]
				if not adj.has(u2):
					adj[u2] = [] as Array[int]
				if not adj.has(v2):
					adj[v2] = [] as Array[int]
				(adj[u2] as Array).append(v2)
				(adj[v2] as Array).append(u2)
				var bv: Dictionary = bverts_r[r2]
				bv[u2] = true
				bv[v2] = true
	var splits := 0
	for round_i in range(8):
		# kept vertices per region and all vertices kept on any inter-region border
		var kept_sets: Array = []
		for r in range(nregions):
			var kw := {}
			var ot: PackedInt32Array = out_by_region[r]
			for i in range(ot.size()):
				kw[int(ot[i])] = true
			kept_sets.append(kw)
		var ball := {}
		var out_borders: Array = []
		for r in range(nregions):
			var ot2: PackedInt32Array = out_by_region[r]
			var cnt := {}
			for t in range(ot2.size() / 3):
				var a := ot2[t * 3]
				var b := ot2[t * 3 + 1]
				var c := ot2[t * 3 + 2]
				for e in 3:
					var u: int = [a, b, c][e]
					var v: int = [a, b, c][(e + 1) % 3]
					if u == v:
						continue
					var k := (mini(u, v) << 24) | maxi(u, v)
					cnt[k] = int(cnt.get(k, 0)) + 1
			var bl: Array = []
			var bv2: Dictionary = bverts_r[r]
			for k_var in cnt:
				if int(cnt[k_var]) == 1:
					var kk: int = int(k_var)
					var u3: int = kk >> 24
					var v3: int = kk & 0xFFFFFF
					if bv2.has(u3) and bv2.has(v3):
						bl.append([u3, v3])
						ball[u3] = true
						ball[v3] = true
			out_borders.append(bl)
		var round_splits := 0
		for r in range(nregions):
			var bl2: Array = out_borders[r]
			if bl2.is_empty():
				continue
			var adj2: Dictionary = adj_r[r]
			var kept2: Dictionary = kept_sets[r]
			var ot3: PackedInt32Array = out_by_region[r]
			var changed := false
			for e_var in bl2:
				var earr: Array = e_var
				var u4: int = int(earr[0])
				var v4: int = int(earr[1])
				var path := _border_arc(adj2, kept2, u4, v4)
				if path.size() < 2:
					continue
				var need := PackedInt32Array()
				for idx in range(1, path.size() - 1):
					var w: int = path[idx]
					if ball.has(w):
						need.append(w)
				if need.is_empty():
					continue
				if _split_region_edge(ot3, u4, v4, need):
					round_splits += need.size()
					changed = true
			if changed:
				out_by_region[r] = ot3
		splits += round_splits
		if round_splits == 0:
			break
	return {"splits": splits}

static func _border_arc(adj: Dictionary, kept: Dictionary, from_v: int, to_v: int) -> PackedInt32Array:
	var prev := {from_v: -1}
	var q: Array[int] = [from_v]
	var qi := 0
	while qi < q.size():
		var cur: int = q[qi]
		qi += 1
		if cur == to_v:
			break
		var nb: Array = adj.get(cur, [])
		for w_var in nb:
			var w: int = int(w_var)
			if prev.has(w):
				continue
			if w != to_v and kept.has(w):
				continue
			prev[w] = cur
			q.append(w)
	var out := PackedInt32Array()
	if not prev.has(to_v):
		return out
	var rev := PackedInt32Array()
	var x: int = to_v
	while x != -1:
		rev.append(x)
		x = int(prev[x])
	for i in range(rev.size() - 1, -1, -1):
		out.append(rev[i])
	return out

static func _split_region_edge(ot: PackedInt32Array, u: int, v: int, need: PackedInt32Array) -> bool:
	for t in range(ot.size() / 3):
		var a := ot[t * 3]
		var b := ot[t * 3 + 1]
		var c := ot[t * 3 + 2]
		var x := -1
		var forward := true
		if a == u and b == v:
			x = c
			forward = true
		elif b == u and c == v:
			x = a
			forward = true
		elif c == u and a == v:
			x = b
			forward = true
		elif b == u and a == v:
			x = c
			forward = false
		elif c == u and b == v:
			x = a
			forward = false
		elif a == u and c == v:
			x = b
			forward = false
		else:
			continue
		var seq := PackedInt32Array()
		if forward:
			seq.append(u)
			for w in need:
				seq.append(w)
			seq.append(v)
		else:
			seq.append(v)
			for i in range(need.size() - 1, -1, -1):
				seq.append(need[i])
			seq.append(u)
		var new_ot := PackedInt32Array()
		for i in range(ot.size() / 3):
			if i == t:
				continue
			new_ot.append(ot[i * 3])
			new_ot.append(ot[i * 3 + 1])
			new_ot.append(ot[i * 3 + 2])
		for i in range(seq.size() - 1):
			new_ot.append(seq[i])
			new_ot.append(seq[i + 1])
			new_ot.append(x)
		ot.resize(0)
		ot.append_array(new_ot)
		return true
	return false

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

static func _classify_one(n: Vector3, rp: Vector3, drawings: Dictionary, scale: float, origin_offset: Vector3) -> String:
	if _in_eye(rp):
		return "eyes"
	var imgs: Dictionary = drawings.imgs
	var wp := _to_world(rp, scale, origin_offset)
	var order := _view_order(n)
	var got := Color(0, 0, 0, 0)
	for v in order:
		var img: Image = imgs[["front", "back", "left", "right"][v]]
		var col := _sample_view(img, v, wp)
		if col.a >= 0.5:
			got = col
			break
	if got.a >= 0.5:
		return _material_from_color(got, rp)
	return _fallback_material(rp)

# Story 004a2: region partition for per-region decimation. Materials are sampled at the
# triangle centroid (cheap) only to route hair vs face vs rest; final materials come from _classify.
static func _assign_regions(verts: PackedVector3Array, tris: PackedInt32Array, drawings: Dictionary, scale: float, origin_offset: Vector3, pin_flags: PackedByteArray) -> PackedByteArray:
	var regions := PackedByteArray()
	var nt: int = tris.size() / 3
	regions.resize(nt)
	var has_pin: bool = pin_flags.size() == nt
	for t in range(nt):
		if has_pin and pin_flags[t] != 0:
			regions[t] = REGION_PIN
			continue
		var a := verts[tris[t * 3]]
		var b := verts[tris[t * 3 + 1]]
		var c := verts[tris[t * 3 + 2]]
		var cen := (a + b + c) / 3.0
		if cen.y >= HAND_Y_MIN and cen.y <= HAND_Y_MAX and absf(cen.x) > HAND_X:
			regions[t] = REGION_HAND_L if cen.x > 0.0 else REGION_HAND_R
			continue
		if cen.y > 0.25:
			var n := (b - a).cross(c - a)
			var mname := _classify_one(n, cen, drawings, scale, origin_offset)
			if mname == "hair":
				regions[t] = REGION_HAIR
				continue
			if cen.y > FACE_BOX_Y_MIN and cen.y < FACE_BOX_Y_MAX and absf(cen.x) < FACE_BOX_X and cen.z > FACE_BOX_Z:
				regions[t] = REGION_FACE
				continue
		regions[t] = REGION_REST
	return regions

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
		# Godot triangles are clockwise: the outward normal is (c - a) x (b - a).
		var fn := (c - a).cross(b - a)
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
