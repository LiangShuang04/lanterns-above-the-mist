extends SceneTree
## tests/test_stone.gd — story 021: ruin stone v2. The temple's carved columns, drums, steps
## and slabs read as old pale granite/limestone: they use the carved_stone need (CC0 rock_08,
## 2 m tile) with a pale ~0.85 albedo tint (mean albedo 0.35-0.45), the mossy wall scan stays
## for real walls. Joints between drums and slabs are geometry (recessed dark grooves / slab
## gaps over a dark strip), moss grows only at the foot, on up-facing ledges and on the shaded
## north (-Z) side with a noisy edge and covers under 25% of any column, every merged mesh keeps
## a LOD chain through _weather_mesh and the preset re-bake, and the ruin shader keeps rock at
## metallic 0 with stone / dull aged bronze trim and no rust colour.
## godot --headless --path . --script res://tests/test_stone.gd

var failures := 0

func _initialize() -> void:
	call_deferred("_run")
	create_timer(120.0).timeout.connect(func():
		push_error("Stone test timed out")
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

func _green(c: Color) -> float:
	return c.g - c.r

func _stone_mi(temple: Node, mesh_name: String) -> MeshInstance3D:
	var meshes := temple.get_node_or_null("Meshes")
	if meshes == null:
		return null
	return meshes.get_node_or_null(mesh_name) as MeshInstance3D

func _arrays(mi: MeshInstance3D) -> Dictionary:
	var out := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	if mi == null or mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return out
	var arr := mi.mesh.surface_get_arrays(0)
	var vv: Variant = arr[Mesh.ARRAY_VERTEX]
	if vv is PackedVector3Array:
		out["v"] = vv
	var nn: Variant = arr[Mesh.ARRAY_NORMAL]
	if nn is PackedVector3Array:
		out["n"] = nn
	var cc: Variant = arr[Mesh.ARRAY_COLOR]
	if cc is PackedColorArray:
		out["c"] = cc
	return out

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

func _albedo_spread(tex: Texture2D) -> float:
	if tex == null:
		return 0.0
	var img := tex.get_image()
	if img == null or img.is_empty():
		return 0.0
	if img.is_compressed():
		img.decompress()
	img.resize(64, 64, Image.INTERPOLATE_BILINEAR)
	var lumas: Array[float] = []
	for y in range(64):
		for x in range(64):
			lumas.append(_luma(img.get_pixel(x, y).srgb_to_linear()))
	var mean := 0.0
	for l in lumas:
		mean += l
	mean /= float(lumas.size())
	var var_ := 0.0
	for l in lumas:
		var_ += (l - mean) * (l - mean)
	return sqrt(var_ / float(lumas.size()))

## Mean albedo as the eye sees it (sRGB): texture mean multiplied by the albedo tint.
func _albedo_mean_srgb(mat: BaseMaterial3D) -> float:
	if mat == null or mat.albedo_texture == null:
		return 0.0
	var img := mat.albedo_texture.get_image()
	if img == null or img.is_empty():
		return 0.0
	if img.is_compressed():
		img.decompress()
	img.resize(32, 32, Image.INTERPOLATE_BILINEAR)
	var sum := 0.0
	for y in 32:
		for x in 32:
			var c := img.get_pixel(x, y)
			sum += _luma(Color(c.r * mat.albedo_color.r, c.g * mat.albedo_color.g, c.b * mat.albedo_color.b))
	return sum / 1024.0

## Weathering buckets of one stone mesh: foot (near the ground), clean non-north mid sides,
## shaded north (-Z) mid sides and up-facing tops/ledges.
func _weather_stats(mi: MeshInstance3D, terrain: Terrain3D) -> Dictionary:
	var out := {
		"foot_n": 0, "foot_green": 0.0, "foot_lum": 0.0,
		"side_n": 0, "side_green": 0.0, "side_lum": 0.0,
		"north_n": 0, "north_green": 0.0,
		"top_n": 0, "top_green": 0.0,
		"all_green": 0.0, "has_color": false,
	}
	var a := _arrays(mi)
	var verts: PackedVector3Array = a["v"]
	var norms: PackedVector3Array = a["n"]
	var cols: PackedColorArray = a["c"]
	out["has_color"] = verts.size() > 0 and cols.size() == verts.size() and norms.size() == verts.size()
	if not out["has_color"]:
		return out
	for i in verts.size():
		var v := verts[i]
		var n := norms[i]
		var c := cols[i]
		var h := v.y - terrain.data.get_height(Vector3(v.x, 0.0, v.z))
		var green := c.g - c.r
		var lum := _luma(c)
		out["all_green"] = float(out["all_green"]) + green
		if absf(n.y) < 0.3 and h > 1.0 and h < 2.5:
			if n.z < -0.45:
				out["north_n"] = int(out["north_n"]) + 1
				out["north_green"] = float(out["north_green"]) + green
			elif n.z > -0.2:
				out["side_n"] = int(out["side_n"]) + 1
				out["side_green"] = float(out["side_green"]) + green
				out["side_lum"] = float(out["side_lum"]) + lum
		if h < 0.25:
			out["foot_n"] = int(out["foot_n"]) + 1
			out["foot_green"] = float(out["foot_green"]) + green
			out["foot_lum"] = float(out["foot_lum"]) + lum
		if n.y > 0.75:
			out["top_n"] = int(out["top_n"]) + 1
			out["top_green"] = float(out["top_green"]) + green
	return out

func _mean(d: Dictionary, key: String, nkey: String) -> float:
	var n := int(d[nkey])
	return float(d[key]) / float(n) if n > 0 else 0.0

## Position+colour+LOD digest of all three temple stone meshes (for the determinism check).
func _stone_digest(temple: Node) -> String:
	var parts: Array[String] = []
	for mesh_name in ["StoneMesh", "StoneDarkMesh", "StoneMossMesh"]:
		var mi := _stone_mi(temple, mesh_name)
		if mi == null or mi.mesh == null:
			parts.append("%s missing" % mesh_name)
			continue
		var arr := mi.mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var cols: PackedColorArray = arr[Mesh.ARRAY_COLOR]
		var vsum := 0.0
		var csum := 0.0
		for i in verts.size():
			vsum += verts[i].x * 1.1 + verts[i].y * 1.3 + verts[i].z * 1.7
			if cols != null and i < cols.size():
				csum += cols[i].r * 2.3 + cols[i].g * 2.7 + cols[i].b * 3.1
		parts.append("%s %d %.4f %.4f" % [mesh_name, verts.size(), vsum, csum])
	return "\n".join(parts)

## Surface fraction of one column covered by moss: sample the baked weather field over the
## visible lateral shaft surface (angles x heights, radius following the taper).
func _column_moss_fraction(temple: SectTemple, pos: Vector3, h: float) -> float:
	var ang_n := 36
	var h_n := 18
	var moss_n := 0
	var total := 0
	for ai in ang_n:
		var ang := TAU * float(ai) / float(ang_n)
		var nrm := Vector3(cos(ang), 0.0, sin(ang))
		for hi in h_n:
			var frac := (float(hi) + 0.5) / float(h_n)
			var hy := h * frac
			var r := lerpf(0.34, 0.29, frac)
			var pt := pos + Vector3(cos(ang) * r, 0.16 + hy, sin(ang) * r)
			var c := temple._weather_color(pt, nrm)
			if _green(c) > 0.02:
				moss_n += 1
			total += 1
	return float(moss_n) / maxf(1.0, float(total))

func _run() -> void:
	var main := (load("res://scenes/main.tscn") as PackedScene).instantiate() as Node3D
	root.add_child(main)
	current_scene = main
	await frames(20)
	var terrain: Terrain3D = main.get_node("Terrain")
	var temple := main.get_node_or_null("SectTemple") as SectTemple
	check(temple != null, "world has a SectTemple")
	if temple == null:
		_finish(main)
		return

	# ---- materials: carved_stone need for pale carved stone, mossy wall scan for real walls
	var carved_active := Materials.active_scan("stone_carved") != ""
	check(carved_active, "the carved_stone scan (CC0 rock_08, 2 m) is fetched and active")
	if carved_active:
		check(Materials.active_scan("stone_carved") == "carved_stone", "stone_carved resolves to the carved_stone need (%s)" % Materials.active_scan("stone_carved"))
	var wall_scan := Materials.active_scan("stone")
	if wall_scan != "":
		check(wall_scan == "mossy_rock", "the stone kind keeps the mossy wall scan for real walls (%s)" % wall_scan)
	var table: Dictionary = Materials.kind_table()
	check(table.has("stone_carved") and table.has("stone"), "the library has stone (walls) and stone_carved (carved stone) kinds")

	# ---- the temple's carved stone material
	var stone_mi := _stone_mi(temple, "StoneMesh")
	check(stone_mi != null, "StoneMesh exists")
	if stone_mi == null:
		_finish(main)
		return
	var mat := stone_mi.material_override as BaseMaterial3D
	check(mat != null and String(mat.resource_name).begins_with("stone_carved_"), "StoneMesh uses the carved stone library material (%s)" % (mat.resource_name if mat else "none"))
	if mat == null:
		_finish(main)
		return
	check(not String(mat.resource_name).contains("mossy"), "temple carved stone does not use the mossy wall scan")
	check(mat.vertex_color_use_as_albedo, "the temple's carved stone reads vertex colour (baked weathering)")
	check(mat.uv1_triplanar and mat.uv1_world_triplanar, "the temple's carved stone is world-space triplanar")
	var tile_m := 1.0 / maxf(mat.uv1_scale.x, 0.001)
	if carved_active:
		check(tile_m > 1.5 and tile_m < 2.5, "carved stone tiles its 2 m rock_08 scan at real size (%.2f m)" % tile_m)
		check(mat.albedo_texture != null and not (mat.albedo_texture is NoiseTexture2D), "carved stone albedo is the scan, not a noise fallback")
		check(_albedo_spread(mat.albedo_texture) > 0.02, "carved stone albedo has natural variation (stddev %.3f)" % _albedo_spread(mat.albedo_texture))
		check(mat.normal_enabled and mat.normal_texture != null, "carved stone has a normal map")
		check(mat.normal_scale >= 1.8, "carved stone normal map is strong for rough carved edges (scale %.2f)" % mat.normal_scale)
		var has_rough := mat.roughness_texture != null or (mat is ORMMaterial3D and (mat as ORMMaterial3D).orm_texture != null)
		check(has_rough or mat.roughness >= 0.85, "carved stone roughness is map-driven or high (%.2f)" % mat.roughness)
		var tint_avg := (mat.albedo_color.r + mat.albedo_color.g + mat.albedo_color.b) / 3.0
		check(tint_avg > 0.78 and tint_avg < 0.92, "carved stone albedo tint is pale, about 0.85 (%.2f)" % tint_avg)
		var mean_alb := _albedo_mean_srgb(mat)
		check(mean_alb > 0.35 and mean_alb < 0.45, "carved stone mean albedo is 0.35-0.45 (%.3f)" % mean_alb)
		check(mat.metallic <= 0.01, "carved stone is rock: metallic %.2f" % mat.metallic)
	else:
		print("  (no fetched carved_stone scan in this worktree: scan-tile checks skipped)")

	# ---- story 025: matte carved stone: roughness >= 0.8 and specular about 0.3 (no sun blow-out)
	check(mat.roughness >= 0.8, "stone_carved roughness is matte (%.2f >= 0.8)" % mat.roughness)
	check(absf(mat.metallic_specular - 0.3) <= 0.03, "stone_carved specular is about 0.3 (%.2f)" % mat.metallic_specular)
	check(mat.roughness_texture == null, "stone_carved roughness is not pulled down by a scan map")

	for mesh_name in ["StoneMesh", "StoneDarkMesh", "StoneMossMesh"]:
		var mi := _stone_mi(temple, mesh_name)
		var m2: BaseMaterial3D = null
		if mi != null:
			m2 = mi.material_override as BaseMaterial3D
		check(mi != null and m2 != null and String(m2.resource_name).begins_with("stone_carved_") and m2.vertex_color_use_as_albedo and mi.mesh != null, "%s uses carved stone with baked vertex colour" % mesh_name)

	# ---- 7 merged draw calls, every one with a LOD chain
	var meshes := temple.get_node_or_null("Meshes")
	check(meshes != null and meshes.get_child_count() == 7, "still 7 merged draw calls for the compound")
	var lod_ok := true
	var lod_info: Array[String] = []
	if meshes != null:
		for c in meshes.get_children():
			var mi := c as MeshInstance3D
			var lc := _lod_count(mi.mesh) if mi != null else 0
			lod_info.append("%s:%d" % [c.name, lc])
			if lc <= 0:
				lod_ok = false
	check(lod_ok, "every merged temple mesh keeps a LOD chain (%s)" % ", ".join(lod_info))

	# ---- weathering: little moss only at the foot, ledges and north side
	temple.apply_preset("high", {})
	var stats := _weather_stats(stone_mi, terrain)
	check(stats["has_color"], "StoneMesh carries a vertex-colour array")
	var foot_green := _mean(stats, "foot_green", "foot_n")
	var side_green := _mean(stats, "side_green", "side_n")
	var north_green := _mean(stats, "north_green", "north_n")
	var top_green := _mean(stats, "top_green", "top_n")
	var foot_lum := _mean(stats, "foot_lum", "foot_n")
	var side_lum := _mean(stats, "side_lum", "side_n")
	check(int(stats["foot_n"]) > 20 and int(stats["side_n"]) > 20 and int(stats["top_n"]) > 20 and int(stats["north_n"]) > 10,
		"all weathering buckets are populated (foot %d, side %d, north %d, top %d)" % [int(stats["foot_n"]), int(stats["side_n"]), int(stats["north_n"]), int(stats["top_n"])])
	check(side_green < 0.005, "clean non-north stone sides stay neutral (mean green %.4f)" % side_green)
	check(foot_green > 0.02, "moss rises from the ground (mean green %.4f at the foot)" % foot_green)
	check(top_green > 0.008, "moss patches settle on up-facing ledges (mean green %.4f)" % top_green)
	check(north_green > 0.004, "the shaded north side carries some moss (mean green %.4f)" % north_green)
	check(foot_lum < side_lum, "the foot is darker with grime (lum %.3f < %.3f)" % [foot_lum, side_lum])

	# ---- columns: moss under 25% of the surface, north-only mid sides, geometric drum joints
	var sm := _arrays(stone_mi)
	var dark_mi := _stone_mi(temple, "StoneDarkMesh")
	var dm := _arrays(dark_mi)
	var sv: PackedVector3Array = sm["v"]
	var sn: PackedVector3Array = sm["n"]
	var sc: PackedColorArray = sm["c"]
	var dv: PackedVector3Array = dm["v"]
	var columns := temple.get_node_or_null("Columns")
	check(columns != null and columns.get_child_count() >= 3, "a few broken columns exist")
	var col_list: Array[Node3D] = []
	if columns != null:
		for c in columns.get_children():
			if c is Node3D:
				col_list.append(c as Node3D)
	var col_joint_total := 0
	var worst_moss := 0.0
	var col_count := col_list.size()
	var foot_sum := 0.0
	var foot_cnt := 0
	var north_n := 0
	var north_moss := 0
	var clean_violations := 0
	var clean_samples := 0
	var joint_ok := true
	var joint_msg := ""
	var joints_checked := 0
	for marker in col_list:
		var pos := marker.global_position
		var h: float = float(marker.get_meta("height", 0.0))
		for i in sv.size():
			var dx := sv[i].x - pos.x
			var dz := sv[i].z - pos.z
			if dx * dx + dz * dz > 0.55 * 0.55:
				continue
			var hy := sv[i].y - pos.y
			if hy < 0.15 or hy > h + 0.45:
				continue
			var g := _green(sc[i])
			if hy < 0.20:
				foot_sum += g
				foot_cnt += 1
			var ny := sn[i].y
			if absf(ny) < 0.4:
				if sn[i].z < -0.45 and hy > 0.35 and h > 0.9:
					north_n += 1
					if g > 0.02:
						north_moss += 1
				elif sn[i].z > -0.2 and hy > 0.45 and hy < h * 0.8 and h > 0.9:
					clean_samples += 1
					if g > 0.02:
						clean_violations += 1
		var cf := _column_moss_fraction(temple, pos, h)
		if cf > 0.0:
			print("  info: %s h=%.2f moss=%.1f%%" % [marker.name, h, cf * 100.0])
		worst_moss = maxf(worst_moss, cf)
		var joints: Array = marker.get_meta("joints", [])
		col_joint_total += joints.size()
		for j in joints:
			var jw := marker.to_global(j as Vector3)
			var shaft_r := 0.0
			for i in sv.size():
				if absf(sv[i].y - jw.y) <= 0.02:
					var rr := Vector2(sv[i].x - jw.x, sv[i].z - jw.z).length()
					if rr > 0.15 and rr < 0.5:
						shaft_r = maxf(shaft_r, rr)
			var groove_n := 0
			var groove_r := 0.0
			for i in dv.size():
				if absf(dv[i].y - jw.y) <= 0.017:
					var rr2 := Vector2(dv[i].x - jw.x, dv[i].z - jw.z).length()
					if rr2 > 0.1 and rr2 < 0.5:
						groove_n += 1
						groove_r = maxf(groove_r, rr2)
			joints_checked += 1
			if groove_n < 10 or shaft_r <= 0.0 or groove_r > shaft_r - 0.012 or groove_r < shaft_r - 0.06:
				joint_ok = false
				joint_msg = "%s joint %d: groove_n=%d groove_r=%.3f shaft_r=%.3f" % [marker.name, joints_checked, groove_n, groove_r, shaft_r]
	check(col_count >= 3 and worst_moss < 0.25, "moss covers under 25%% of any column's surface (worst %.1f%%)" % (worst_moss * 100.0))
	check(clean_samples > 20 and clean_violations == 0, "no moss on mid-height south/east/west column sides (%d samples, %d violations)" % [clean_samples, clean_violations])
	check(north_n > 10 and north_moss > 0, "some moss grows on the shaded north side of the columns (%d/%d samples)" % [north_moss, north_n])
	check(foot_cnt > 10 and foot_sum / maxf(1.0, float(foot_cnt)) > 0.012, "moss at the column feet (mean green %.4f)" % (foot_sum / maxf(1.0, float(foot_cnt))))
	check(joints_checked >= 3 and joint_ok, "column drums meet at recessed geometric joints (%d joints%s)" % [joints_checked, "" if joint_ok else "; " + joint_msg])

	# ---- story 025: chipped drum joints, turned/shifted drums, broken irregular tops
	var chip_joints := 0
	var chip_ok := true
	var chip_msg := ""
	var chip_spread_min := 1.0
	for marker in col_list:
		var joints: Array = marker.get_meta("joints", [])
		for j in joints:
			var jw := marker.to_global(j as Vector3)
			var r_min := 10.0
			var r_max := 0.0
			var r_n := 0
			for i in sv.size():
				if absf(sv[i].y - jw.y) <= 0.02:
					var rr := Vector2(sv[i].x - jw.x, sv[i].z - jw.z).length()
					if rr > 0.15 and rr < 0.5:
						r_min = minf(r_min, rr)
						r_max = maxf(r_max, rr)
						r_n += 1
			var spread := (r_max - r_min) if r_n > 0 else 0.0
			chip_spread_min = minf(chip_spread_min, spread)
			if r_n >= 20 and spread >= 0.004 and spread <= 0.05:
				chip_joints += 1
			else:
				chip_ok = false
				chip_msg = "%s joint: n=%d spread=%.4f" % [marker.name, r_n, spread]
	check(joints_checked >= 3 and chip_ok and chip_joints == joints_checked, "drum joints have chipped edges (radial spread >= 4 mm at %d joints, min %.4f m%s)" % [chip_joints, chip_spread_min, "" if chip_ok else "; " + chip_msg])
	var shift_ok := true
	var turned_ok := true
	var shift_total := 0
	var shift_msg := ""
	for marker in col_list:
		var drums: Array = marker.get_meta("drums", [])
		var n_shifted := 0
		var any_turned := false
		for d in drums:
			var sh: Vector3 = d.get("shift", Vector3.ZERO)
			var yaw: float = float(d.get("yaw", 0.0))
			if sh.length() >= 0.008 and sh.length() <= 0.03:
				n_shifted += 1
			if yaw > 0.1 and yaw < TAU - 0.1:
				any_turned = true
		shift_total += n_shifted
		if n_shifted < 1 or n_shifted > 2:
			shift_ok = false
			shift_msg = "%s shifted %d" % [marker.name, n_shifted]
		if not any_turned:
			turned_ok = false
	check(shift_ok and shift_total >= col_count, "one or two drums per column are shifted a few cm (%d shifted drums%s)" % [shift_total, "" if shift_ok else "; " + shift_msg])
	check(turned_ok, "column drums are turned (different yaw per drum)")
	var top_ok := true
	var top_msg := ""
	var top_spread_min := 10.0
	for marker in col_list:
		var pos := marker.global_position
		var h: float = float(marker.get_meta("height", 0.0))
		var ys: Array[float] = []
		for i in sv.size():
			var dx := sv[i].x - pos.x
			var dz := sv[i].z - pos.z
			if dx * dx + dz * dz > 0.55 * 0.55:
				continue
			var hy := sv[i].y - pos.y
			if hy >= h + 0.13:
				ys.append(hy)
		var ymin := 99.0
		var ymax := -99.0
		var unique := {}
		for yv in ys:
			ymin = minf(ymin, yv)
			ymax = maxf(ymax, yv)
			unique[int(round(yv * 200.0))] = true
		var spread := (ymax - ymin) if ys.size() > 0 else 0.0
		top_spread_min = minf(top_spread_min, spread)
		if ys.size() < 8 or spread < 0.08 or unique.size() < 4:
			top_ok = false
			top_msg = "%s top n=%d spread=%.3f levels=%d" % [marker.name, ys.size(), spread, unique.size()]
	check(col_count >= 3 and top_ok, "broken column tops are irregular, not flat cuts (min height spread %.3f m%s)" % [top_spread_min, "" if top_ok else "; " + top_msg])

	# ---- noisy moss edge on a tall column, and nothing mossy off the north at mid height
	var edge_flips := 0
	var edge_mid_bad := 0
	if not col_list.is_empty():
		var tall: Node3D = col_list[0]
		var best_h := 0.0
		for m in col_list:
			var hh: float = float(m.get_meta("height", 0.0))
			if hh > best_h:
				best_h = hh
				tall = m
		var tp := tall.global_position
		var ang_n := 48
		var h_steps := 20
		var grid := {}
		for ai in ang_n:
			var ang := TAU * float(ai) / float(ang_n)
			var nrm := Vector3(cos(ang), 0.0, sin(ang))
			for hi in h_steps:
				var hh2 := 0.12 + (best_h - 0.3) * float(hi) / float(h_steps - 1)
				var pt := tp + Vector3(cos(ang) * 0.31, hh2, sin(ang) * 0.31)
				var wc := temple._weather_color(pt, nrm)
				var is_moss := _green(wc) > 0.02
				grid[Vector2i(ai, hi)] = is_moss
				if is_moss and nrm.z > 0.2 and hh2 > 0.45:
					edge_mid_bad += 1
		for ai in ang_n:
			for hi in h_steps:
				var cur := bool(grid[Vector2i(ai, hi)])
				if hi + 1 < h_steps and cur != bool(grid[Vector2i(ai, hi + 1)]):
					edge_flips += 1
				if cur != bool(grid[Vector2i((ai + 1) % ang_n, hi)]):
					edge_flips += 1
	check(edge_flips >= 10, "moss patch edges are noisy/ragged (%d flips on a column grid)" % edge_flips)
	check(edge_mid_bad == 0, "no moss on mid-height non-north column sides (%d samples)" % edge_mid_bad)

	# ---- slab joints (gate paving, front steps) and dais ring joints: real geometry grooves
	var slab_ok := true
	var slab_msg := ""
	var slab_seams := 0
	var ring_joints := 0
	for j in temple.slab_joints:
		var typ := String(j.get("type", ""))
		if typ == "slab":
			slab_seams += 1
			var c: Vector3 = j["center"]
			var axis: Vector3 = j["axis"]
			var half_len: float = float(j["half_len"])
			var gap: float = float(j["gap"])
			var top: float = float(j["top"])
			var ax2 := Vector2(axis.x, axis.z).normalized()
			var light_in_gap := 0
			var dark_count := 0
			for i in sv.size():
				var vy := sv[i].y
				if absf(vy - top) > 0.08:
					continue
				var rel := Vector2(sv[i].x - c.x, sv[i].z - c.z)
				var along := clampf(rel.dot(ax2), -half_len, half_len)
				var perp := (rel - ax2 * along).length()
				if absf(rel.dot(ax2)) <= half_len + 0.02 and perp < gap * 0.45:
					light_in_gap += 1
			for i in dv.size():
				if absf(dv[i].y - (top - 0.04)) > 0.04:
					continue
				var rel2 := Vector2(dv[i].x - c.x, dv[i].z - c.z)
				var along2 := clampf(rel2.dot(ax2), -half_len, half_len)
				var perp2 := (rel2 - ax2 * along2).length()
				if absf(rel2.dot(ax2)) <= half_len + 0.05 and perp2 <= gap * 1.5:
					dark_count += 1
			if light_in_gap > 0 or dark_count < 2:
				slab_ok = false
				slab_msg = "slab seam at %s: light_in_gap=%d dark=%d" % [str(c), light_in_gap, dark_count]
		elif typ == "ring":
			ring_joints += 1
			var c2: Vector3 = j["center"]
			var r: float = float(j["radius"])
			var d: float = float(j["depth"])
			var sides: int = int(j["sides"])
			var ring_n := 0
			for i in dv.size():
				if absf(dv[i].y - c2.y) <= 0.016:
					var rr3 := Vector2(dv[i].x - c2.x, dv[i].z - c2.z).length()
					if absf(rr3 - (r - d)) <= 0.02:
						ring_n += 1
			if ring_n < sides - 1:
				slab_ok = false
				slab_msg = "ring joint at %s: ring_n=%d (sides %d)" % [str(c2), ring_n, sides]
	check(slab_seams >= 6 and ring_joints >= 2 and slab_ok, "slabs and dais steps meet at geometric joints (%d slab seams, %d ring joints%s)" % [slab_seams, ring_joints, "" if slab_ok else "; " + slab_msg])

	# ---- story 025: dais steps split into radial slabs with gaps over dark backing
	var radial: Array = []
	for j in temple.slab_joints:
		if String(j.get("type", "")) == "radial":
			radial.append(j)
	var radial_ok := true
	var radial_msg := ""
	var layer_counts := {}
	for j in radial:
		var c: Vector3 = j["center"]
		var r: float = float(j["radius"])
		var ang: float = float(j["angle"])
		var ga: float = float(j["gap_ang"])
		var top: float = float(j["top"])
		var backing: float = float(j["backing"])
		var layer := int(j["layer"])
		layer_counts[layer] = int(layer_counts.get(layer, 0)) + 1
		if ga < 0.004 or ga > 0.04 or backing >= top - 0.015:
			radial_ok = false
			radial_msg = "layer %d bad gap %.4f / backing %.3f vs top %.3f" % [layer, ga, backing, top]
			continue
		var stone_in_gap := 0
		for i in sv.size():
			if absf(sv[i].y - top) > 0.03:
				continue
			var rel := Vector2(sv[i].x - c.x, sv[i].z - c.z)
			var rr := rel.length()
			if rr < 0.95 * r or rr > r + 0.02:
				continue
			var da := absf(wrapf(rel.angle() - ang, -PI, PI))
			if da < ga * 0.4:
				stone_in_gap += 1
		var dark_near := 0
		for i in dv.size():
			if absf(dv[i].y - backing) > 0.012:
				continue
			var rel2 := Vector2(dv[i].x - c.x, dv[i].z - c.z)
			var rr2 := rel2.length()
			if rr2 < 0.75 * r or rr2 > r + 0.03:
				continue
			var da2 := absf(wrapf(rel2.angle() - ang, -PI, PI))
			if da2 < TAU / 28.0 * 0.6:
				dark_near += 1
		if stone_in_gap > 0 or dark_near < 1:
			radial_ok = false
			radial_msg = "layer %d radial gap: stone_in_gap=%d dark_near=%d" % [layer, stone_in_gap, dark_near]
			break
	check(layer_counts.size() == 3 and int(layer_counts.get(0, 0)) >= 6 and int(layer_counts.get(1, 0)) >= 6 and int(layer_counts.get(2, 0)) >= 6 and radial_ok,
		"dais steps are split into radial slabs with real gaps over dark backing (layers %s%s)" % [str(layer_counts), "" if radial_ok else "; " + radial_msg])
	check(temple.joint_count >= col_joint_total + 2 * col_count + 2 and temple.joint_count >= slab_seams + ring_joints,
		"joints counted for column drums, fallen drums and slabs (%d total)" % temple.joint_count)

	# ---- quality hook: preset soften/restore, re-bake keeps LODs
	check(temple.is_in_group("graphics_options"), "SectTemple joined the graphics_options group")
	check(temple.has_method("apply_preset"), "SectTemple exposes apply_preset(preset, options)")
	var full_green := float(stats["all_green"])
	temple.apply_preset("low", {})
	var low_green := float(_weather_stats(stone_mi, terrain)["all_green"])
	check(low_green < full_green * 0.7, "preset low softens the weathering (%.3f -> %.3f)" % [full_green, low_green])
	check(_lod_count(stone_mi.mesh) > 0, "re-baking the weathering keeps the LOD chain (%d LODs)" % _lod_count(stone_mi.mesh))
	temple.apply_preset("ultra", {"nonsense_key": 42, "shadows": "low"})
	var ultra_green := float(_weather_stats(stone_mi, terrain)["all_green"])
	check(absf(ultra_green - full_green) < full_green * 0.02 + 0.001, "preset ultra restores it and unknown keys are ignored (%.3f)" % ultra_green)
	temple.apply_preset("medium", {})
	var med_green := float(_weather_stats(stone_mi, terrain)["all_green"])
	check(med_green > low_green and med_green < full_green, "preset medium sits between (green %.3f)" % med_green)
	temple.apply_preset("high", {})

	# ---- determinism: a rebuild bakes identical positions, colours and LODs
	var d1 := _stone_digest(temple)
	SectTemple.build(main, terrain, main.ruin_rects)
	await frames(3)
	var temple2 := main.get_node_or_null("SectTemple") as SectTemple
	check(temple2 != null and temple2 != temple, "the temple rebuilt in place")
	if temple2 != null:
		temple2.apply_preset("high", {})
		var d2 := _stone_digest(temple2)
		if d1 != d2:
			print("  digest1: ", d1.replace("\n", " | "))
			print("  digest2: ", d2.replace("\n", " | "))
			var a2: PackedVector3Array = _arrays(_stone_mi(temple2, "StoneMesh"))["v"]
			var c2: PackedColorArray = _arrays(_stone_mi(temple2, "StoneMesh"))["c"]
			var vdiff := 0
			var cdiff := 0
			var c1: PackedColorArray = sc
			for i in mini(sv.size(), a2.size()):
				if sv[i] != a2[i]:
					vdiff += 1
				if c1[i] != c2[i]:
					cdiff += 1
					if cdiff <= 3:
						print("    cdiff %d v=%s: %s vs %s" % [i, str(sv[i]), str(c1[i]), str(c2[i])])
			print("    vdiff=%d cdiff=%d sizes %d/%d %d/%d" % [vdiff, cdiff, sv.size(), a2.size(), c1.size(), c2.size()])
		check(d1.length() > 0 and d1 == d2, "rebuilding bakes identical stone geometry and weathering (%d chars)" % d1.length())
		check(_lod_count(_stone_mi(temple2, "StoneMesh").mesh) > 0, "the rebuilt temple's stone meshes still carry LODs")

	# ---- fallback: a slug with no scan and no file falls back to a plain material.
	Materials._prep("__noise__")
	check(Materials._tex("__noise__", "diff") != null, "a scan-less slug falls back to a plain noise albedo")
	check(Materials._tex("__noise__", "nor_gl") == null, "the plain fallback carries no normal map")
	check(Materials._tex("__noise__", "arm") == null, "the plain fallback carries no ORM map")

	# ---- amendment 1: ruin trim is stone or dull aged bronze, rock stays metallic 0, no rust
	var shader_src := FileAccess.get_file_as_string("res://shaders/ruin.gdshader")
	check(shader_src.length() > 100, "ruin shader is readable")
	check(shader_src.contains("float metal = 0.0;"), "ruin shader: stone base metallic is 0")
	check(shader_src.contains("metal = 0.12 * trim;"), "ruin shader: dark trim is dull aged bronze (metallic 0.12)")
	check(not shader_src.contains("0.3 * trim") and not shader_src.contains("0.55, form"), "ruin shader no longer gives trim/formation metallic 0.3-0.55")
	check(not shader_src.contains("0.5 * smoothstep(0.35, 0.7, tb)"), "ruin shader trim is not rusty metal")
	check(not shader_src.contains("vec3(0.21, 0.145, 0.085)") and not shader_src.contains("vec3(0.33, 0.24, 0.12)"), "ruin shader trim has no rust browns")
	check(shader_src.contains("metal = mix(metal, 0.0, mmask);") and not shader_src.contains("formation_emission") and not shader_src.contains("lightning_scorch") and not shader_src.contains("scar * scorch"), "dead scorch/formation branches are gone, moss on rock stays non-metallic")
	var dressing_src := FileAccess.get_file_as_string("res://scripts/dressing.gd")
	check(not dressing_src.contains("rusty_metal_02") and not dressing_src.contains("vertex colour red = rust"), "dressing no longer puts rusty metal or rust on ruins")
	check(dressing_src.contains("st.set_color(Color(0, 0, 0))") and dressing_src.contains("st.set_color(Color(1, 0, 0))"), "dressing marks stone faces (0) separately from the dark trim (red)")
	var ruin_mat := Dressing.ruin_material()
	check(ruin_mat != null and (ruin_mat is ShaderMaterial or ruin_mat is BaseMaterial3D), "ruin material still builds")

	_finish(main)

func _finish(main: Node3D) -> void:
	main.queue_free()
	await frames(3)
	print("Result: %d failure(s)" % failures)
	quit(0 if failures == 0 else 1)
