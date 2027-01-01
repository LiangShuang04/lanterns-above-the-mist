extends SceneTree
## tests/test_slabs.gd — story 026: broken ruin slabs and walls read as carved granite, not
## camouflage cloth. They use the temple's carved_stone scan (CC0 rock_08, 2 m real size)
## through ScanLibrary with a pale tint (mean albedo 0.35-0.45), matte roughness >= 0.8 and
## metallic 0 on the stone, crisp hard normals and a chipped silhouette, stepped block
## joints, moss only low at the foot and on north (-Z) faces in dull olive (no green/teal
## colour and no glow in the slab albedo), one draw call per ruin, collisions and LODs kept,
## and a deterministic build.
## godot --headless --path . --script res://tests/test_slabs.gd

const SHADER_PATH := "res://shaders/ruin.gdshader"
const BANNED_TEAL := [
	"0.16, 0.86, 0.72", "0.14, 0.58, 0.86", "0.12, 0.20, 0.085", "0.34, 0.37, 0.19",
	"0.065, 0.11, 0.05", "0.58, 0.63, 0.52", "0.16, 0.20, 0.16", "em_col",
]

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Slabs test timed out")
		quit(1)
	)

func check(condition: bool, message: String) -> void:
	print("%s: %s" % ["PASS" if condition else "FAIL", message])
	if not condition:
		failures += 1

func frames(count: int) -> void:
	for i in range(count):
		await process_frame

func _luma(c: Color) -> float:
	return c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722

## Mean albedo as the eye sees it (sRGB): texture mean multiplied by the tint.
func _albedo_mean_srgb(tex: Texture2D, tint: Color) -> float:
	if tex == null:
		return 0.0
	var img := tex.get_image()
	if img == null or img.is_empty():
		return 0.0
	if img.is_compressed():
		img.decompress()
	img.resize(32, 32, Image.INTERPOLATE_BILINEAR)
	var sum := 0.0
	for y in 32:
		for x in 32:
			var c := img.get_pixel(x, y)
			sum += _luma(Color(c.r * tint.r, c.g * tint.g, c.b * tint.b))
	return sum / 1024.0

## Number of mesh LODs stored on surface 0 (0 when the array mesh carries none).
func _lod_count(mesh: Mesh) -> int:
	if mesh == null:
		return 0
	var surf: Variant = mesh.get("_surfaces")
	if not (surf is Array) or (surf as Array).is_empty():
		return 0
	var s0: Variant = (surf as Array)[0]
	if not (s0 is Dictionary):
		return 0
	var lods: Variant = (s0 as Dictionary).get("lods", null)
	if lods == null:
		return 0
	if lods is Array:
		return (lods as Array).size()
	return 1

func _mesh_digest(mi: MeshInstance3D) -> String:
	if mi == null or mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return "none"
	var arr := mi.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var cols: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	var vsum := 0.0
	var nsum := 0.0
	var csum := 0.0
	for i in verts.size():
		vsum += verts[i].x * 1.1 + verts[i].y * 1.3 + verts[i].z * 1.7
		if norms != null and i < norms.size():
			nsum += norms[i].x * 1.9 + norms[i].y * 2.3 + norms[i].z * 2.9
		if cols != null and i < cols.size():
			csum += cols[i].r * 2.3 + cols[i].g * 2.7 + cols[i].b * 3.1
	return "%d %.4f %.4f %.4f" % [verts.size(), vsum, nsum, csum]

## Flat-normal / silhouette stats of one ruin mesh.
func _shape_stats(mi: MeshInstance3D) -> Dictionary:
	var out := {"ok": false, "tris": 0, "flat_bad": 0, "unique_normals": 0, "side_var": 0.0, "chipped": 0, "top_span": 0.0}
	if mi == null or mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return out
	var arr := mi.mesh.surface_get_arrays(0)
	var vv: Variant = arr[Mesh.ARRAY_VERTEX]
	var nn: Variant = arr[Mesh.ARRAY_NORMAL]
	var ii: Variant = arr[Mesh.ARRAY_INDEX]
	var cc: Variant = arr[Mesh.ARRAY_COLOR]
	if not (vv is PackedVector3Array) or not (nn is PackedVector3Array) or not (ii is PackedInt32Array):
		return out
	var verts: PackedVector3Array = vv
	var norms: PackedVector3Array = nn
	var idx: PackedInt32Array = ii
	var cols := PackedColorArray()
	if cc is PackedColorArray:
		cols = cc
	if verts.size() == 0 or norms.size() != verts.size() or idx.size() < 3:
		return out
	out["ok"] = true
	var seen := {}
	var flat_bad := 0
	var tris := 0
	var side_min := {}
	var side_max := {}
	var ymin := 1e9
	var ymax := -1e9
	for t in range(0, idx.size() - 2, 3):
		var ia := idx[t]
		var ib := idx[t + 1]
		var ic := idx[t + 2]
		tris += 1
		var na := norms[ia]
		var nb := norms[ib]
		var nc := norms[ic]
		# the round rebar rods (vertex colour red) may stay smooth; the stone must be flat
		var trim_tri := cols.size() == verts.size() and (cols[ia].r > 0.5 or cols[ib].r > 0.5 or cols[ic].r > 0.5)
		if not trim_tri:
			if na.dot(nb) < 0.995 or na.dot(nc) < 0.995:
				flat_bad += 1
			var fn := (verts[ib] - verts[ia]).cross(verts[ic] - verts[ia])
			if fn.length_squared() > 0.0000001:
				fn = fn.normalized()
				if absf(fn.dot(na)) < 0.97:
					flat_bad += 1
		seen[Vector3i(roundi(na.x * 40.0), roundi(na.y * 40.0), roundi(na.z * 40.0))] = true
	for i in verts.size():
		var v := verts[i]
		var nrm := norms[i]
		ymin = minf(ymin, v.y)
		ymax = maxf(ymax, v.y)
		if absf(nrm.x) > 0.7:
			var k := 0
			side_min[k] = minf(float(side_min.get(k, 1e9)), absf(v.x))
			side_max[k] = maxf(float(side_max.get(k, -1e9)), absf(v.x))
		elif absf(nrm.z) > 0.7:
			var kz := 1
			side_min[kz] = minf(float(side_min.get(kz, 1e9)), absf(v.z))
			side_max[kz] = maxf(float(side_max.get(kz, -1e9)), absf(v.z))
	var var_ := 0.0
	for k in side_min:
		var span := float(side_max[k]) - float(side_min[k])
		var_ = maxf(var_, span)
	out["tris"] = tris
	out["flat_bad"] = flat_bad
	out["unique_normals"] = seen.size()
	out["side_var"] = var_
	out["top_span"] = ymax - ymin
	return out

func _run() -> void:
	# ---- shader source: carved stone, matte, block joints, dull-olive moss, no teal/glow
	var src := FileAccess.get_file_as_string(SHADER_PATH)
	check(src.length() > 500, "ruin shader is readable")
	check(src.contains("stone_albedo") and src.contains("stone_normal") and src.contains("stone_arm"), "ruin shader samples the carved stone triple (albedo/normal/arm)")
	check(src.contains("float metal = 0.0;") and src.contains("metal = 0.12 * trim;"), "ruin shader: stone metallic is 0, only the dark rebar trim carries the old bronze hint")
	check(src.contains("max(rough, 0.80)"), "ruin shader keeps dry carved stone roughness at least 0.8")
	check(src.contains("groove") and src.contains("block_tone") and src.contains("ch_base = 0.475") and src.contains("ch_var = 0.12"), "ruin shader cuts stepped block joints with varying course heights (0.35-0.60 m) and per-block tone")
	check(src.contains("miss_v") and src.contains("miss_h") and src.contains("crack") and src.contains("intact") and src.contains("top_y - wp.y"), "some joints are missing, a few cracks cross blocks and joints break where the slab splits")
	check(not src.contains("lightning_scorch") and not src.contains("formation_emission") and not src.contains("float scorch") and not src.contains("float form"), "dead scorch and formation uniforms/branches are gone")
	check(src.contains("-n.z") and src.contains("float foot =") and src.contains("float north ="), "moss is restricted to the low foot and the shaded north (-Z) faces")
	check(src.contains("vert * (1.0 - trim)") and src.contains("moss *= clamp(moss_strength, 0.0, 1.0)"), "moss stays off top faces and the trim, limited by moss_strength")
	check(src.contains("EMISSION = vec3(0.0);"), "ruin shader emits no glow (no teal formation at night)")
	var banned_found: Array[String] = []
	for b in BANNED_TEAL:
		if src.contains(b):
			banned_found.append(b)
	check(banned_found.is_empty(), "no old green/teal albedo, moss or glow colour literals remain (%s)" % (", ".join(banned_found) if not banned_found.is_empty() else "none"))
	check(src.contains("vec3(0.085, 0.082, 0.042)") and src.contains("vec3(0.16, 0.155, 0.08)"), "moss colour is dull olive (red >= green, low blue)")
	check(not src.contains("mix(0.85, 1.12, big)") and not src.contains("big = vnoise"), "no broad low-frequency colour blotches in the stone albedo")

	# ---- ruin material: carved_stone scan through ScanLibrary, pale tint, matte
	var scan_alb := ScanLibrary.texture("carved_stone", "albedo")
	var scan_nor := ScanLibrary.texture("carved_stone", "normal")
	check(scan_alb != null and scan_nor != null, "carved_stone scan (CC0 rock_08) is fetched and active")
	var mat := Dressing.ruin_material() as ShaderMaterial
	check(mat != null and mat.shader != null and mat.shader.resource_path == SHADER_PATH, "ruin material is the ruin ShaderMaterial")
	if mat != null:
		check(float(mat.get_shader_parameter("stone_scan")) > 0.5, "ruin material switches the shader to the carved_stone scan")
		check(absf(float(mat.get_shader_parameter("scan_metres")) - 2.0) < 0.001, "carved stone tiles at its 2 m real size (%.2f m)" % float(mat.get_shader_parameter("scan_metres")))
		var alb := mat.get_shader_parameter("stone_albedo") as Texture2D
		var nor := mat.get_shader_parameter("stone_normal") as Texture2D
		var arm := mat.get_shader_parameter("stone_arm") as Texture2D
		check(alb != null and alb.resource_path.contains("rock_08"), "stone albedo is the rock_08 scan (%s)" % (alb.resource_path if alb != null else "none"))
		check(nor != null and nor.resource_path.contains("rock_08"), "stone normal map is the rock_08 scan (%s)" % (nor.resource_path if nor != null else "none"))
		check(arm != null and arm.resource_path.contains("rock_08"), "stone arm map is the rock_08 scan (%s)" % (arm.resource_path if arm != null else "none"))
		check(alb != null and alb != (mat.get_shader_parameter("albedo_tex") as Texture2D), "the trim-sheet albedo is not the slab albedo any more")
		var tint_v: Variant = mat.get_shader_parameter("tint")
		var tint := Color(1, 1, 1)
		if tint_v is Color:
			tint = tint_v
		var mean_alb := _albedo_mean_srgb(alb, tint)
		check(mean_alb > 0.35 and mean_alb < 0.45, "carved granite mean albedo is 0.35-0.45 (%.3f)" % mean_alb)
		check(float(mat.get_shader_parameter("bump")) >= 1.5, "stone normal map is strong for crisp broken edges (bump %.2f)" % float(mat.get_shader_parameter("bump")))

	# ---- world ruins: one draw call, carved material, LODs, collision, hard chipped mesh
	var main := (load("res://scenes/main.tscn") as PackedScene).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(20)
	var terrain: Terrain3D = main.get_node("Terrain")
	var ruins := main.get_node_or_null("Ruins")
	check(ruins != null, "world has a Ruins node")
	if ruins == null:
		_finish(main)
		return
	var ruin_n := 0
	var one_mesh_ok := true
	var mat_ok := true
	var inst_ok := true
	var lod_ok := true
	var coll_ok := true
	var flat_bad := 0
	var tris_total := 0
	var min_unique := 999999
	var min_side_var := 999.0
	var silhouette_span_ok := true
	var lod_info: Array[String] = []
	var first_body: StaticBody3D = null
	var first_size := Vector3.ONE
	for i in 20:
		var body := ruins.get_node_or_null("Ruin%02d" % i) as StaticBody3D
		if body == null:
			continue
		ruin_n += 1
		if first_body == null:
			first_body = body
		var box_size := Vector3.ZERO
		var boxes := 0
		for c in body.get_children():
			if c is CollisionShape3D and (c as CollisionShape3D).shape is BoxShape3D:
				boxes += 1
				box_size = ((c as CollisionShape3D).shape as BoxShape3D).size
		if boxes != 1:
			coll_ok = false
		if box_size == Vector3.ZERO:
			coll_ok = false
		if first_size == Vector3.ONE:
			first_size = box_size
		var mesh_nodes := 0
		for c in body.get_children():
			if c is MeshInstance3D:
				mesh_nodes += 1
				var mi := c as MeshInstance3D
				var m := mi.material_override as ShaderMaterial
				if m == null or m.shader == null or m.shader.resource_path != SHADER_PATH:
					mat_ok = false
				if mi.get_instance_shader_parameter("base_y") == null or mi.get_instance_shader_parameter("top_y") == null or mi.get_instance_shader_parameter("shade") == null or mi.get_instance_shader_parameter("warm") == null:
					inst_ok = false
				var lc := _lod_count(mi.mesh)
				lod_info.append("%d:%d" % [i, lc])
				if lc <= 0:
					lod_ok = false
				if i < 4:
					var st := _shape_stats(mi)
					if not st["ok"]:
						flat_bad += 1
					else:
						flat_bad += int(st["flat_bad"])
						tris_total += int(st["tris"])
						min_unique = mini(min_unique, int(st["unique_normals"]))
						min_side_var = minf(min_side_var, float(st["side_var"]))
						if float(st["top_span"]) < box_size.y * 0.35:
							silhouette_span_ok = false
		if mesh_nodes != 1:
			one_mesh_ok = false
	check(ruin_n >= 20, "the world builds its ruins (%d)" % ruin_n)
	check(one_mesh_ok, "every ruin is one mesh: one draw call (and its built-in LOD chain)")
	check(mat_ok, "every ruin mesh uses the ruin ShaderMaterial")
	check(inst_ok, "every ruin mesh carries its base_y/top_y/shade/warm instance parameters")
	check(lod_ok, "every ruin mesh keeps a LOD chain (%s)" % ", ".join(lod_info.slice(0, 6)))
	check(coll_ok, "every ruin keeps its exact single BoxShape3D collision")
	check(flat_bad == 0, "ruin geometry has hard per-face normals: crisp planes, not a smooth bulge (%d bad tris of %d)" % [flat_bad, tris_total])
	check(min_unique >= 40, "chipped silhouette has many distinct facet normals (min %d per ruin)" % min_unique)
	check(min_side_var >= 0.05, "side faces are chipped inward by corner cuts and top bites (min span %.3f m)" % min_side_var)
	check(silhouette_span_ok, "broken tops keep their full jagged height")

	# ---- determinism: the same ruin built twice gives the same geometry, normals and LODs
	if first_body != null:
		var size := first_size if first_size != Vector3.ONE else Vector3(2.0, 2.0, 0.8)
		var holder := Node3D.new()
		root.add_child(holder)
		var b1 := StaticBody3D.new()
		var b2 := StaticBody3D.new()
		b1.transform = first_body.global_transform
		b2.transform = first_body.global_transform
		holder.add_child(b1)
		holder.add_child(b2)
		var concrete := Dressing.ruin_material()
		Dressing.dress_ruin(b1, size, false, concrete, 7, terrain)
		Dressing.dress_ruin(b2, size, false, concrete, 7, terrain)
		var m1: MeshInstance3D = null
		var m2: MeshInstance3D = null
		for c in b1.get_children():
			if c is MeshInstance3D:
				m1 = c
		for c in b2.get_children():
			if c is MeshInstance3D:
				m2 = c
		var d1 := _mesh_digest(m1)
		var d2 := _mesh_digest(m2)
		check(m1 != null and m2 != null and d1 != "none" and d1 == d2, "dress_ruin is deterministic (%s vs %s)" % [d1, d2])
		check(_lod_count(m1.mesh) > 0 if m1 != null else false, "rebuilt slab keeps its LOD chain (%d LODs)" % (_lod_count(m1.mesh) if m1 != null else 0))
		holder.queue_free()

	_finish(main)

func _finish(main: Node3D) -> void:
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
